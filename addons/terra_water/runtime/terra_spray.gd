@tool
class_name TerraSpray
extends Node
## WT10: брызги моря без судна - то, что в Mariner выпускает StormFX (scripts/fx/storm_fx.gd: ocean_splash,
## crest_spray, срыв пены с гребней ветром) и удары о корпус (HullSpray - крючок WATER_SHIP), здесь источники - вода:
##   - всплески TerraOcean.splash (сигнал splash_effects): столб капель, корона-лист (SpraySheets), пыль;
##   - срыв гребней ветром вокруг камеры (WaterParticles.crest_rate от ~7 баллов) и водяная пыль в шторм
##     (spray_height от ~9 баллов) - как StormFX;
##   - волна-убийца: брызги срыва гребня (RogueWave -> crest_spray);
##   - прибой: где у линии прибоя (SurfZone) гребень рушится (свежая пена вала растёт - та же формула, что шейдер
##     моря, SurfZone.surf_eval) - брызги вверх и к берегу, высота по высоте обрушения, рядом с камерой.
## Служебный ребёнок TerraOcean; сами частицы и листы - WaterParticles и SpraySheets (тоже его дети).

const SURF_RADIUS := 260.0      ## м: прибой брызгает только рядом с камерой
const SURF_PROBES := 24         ## срезов прибоя на проверку за кадр
const SURF_FOAM_ON := 0.55      ## свежая пена вала, с которой гребень считается рухнувшим

var ocean: TerraOcean
var particles: WaterParticles
var sheets: SpraySheets
var dense: CrestSpray = null         ## объёмная взвесь: в её окне облачка пыли не нужны
var enabled := true
var surf_spray := true
var stats := {"splash": 0, "crest": 0, "surf": 0}
var _surf_last := {}            ## срез прибоя -> пена вала на прошлой проверке
var _rng := RandomNumberGenerator.new()
var _probe := 0



func _init() -> void:
	if ocean == null:
		ocean = TerraOcean.current()  # WT10: созданный вне моря (тесты, игра) - море сцены

func _ready() -> void:
	_rng.randomize()
	if ocean != null and not ocean.splash_effects.is_connected(ocean_splash):
		ocean.splash_effects.connect(ocean_splash)


func _exit_tree() -> void:
	if ocean != null and ocean.splash_effects.is_connected(ocean_splash):
		ocean.splash_effects.disconnect(ocean_splash)


func particles_on() -> bool:
	return enabled and particles != null and is_instance_valid(particles) and particles.gpu_ready


func wind_vector() -> Vector3:
	var u := ocean.wind_speed()
	return Vector3(ocean.wind_dir.x, 0, ocean.wind_dir.y) * u


func _process(delta: float) -> void:
	if ocean == null or not particles_on():
		return
	# срыв пены с гребней ветром; в шторм (от ~9) воздух полон водяной пыли - выше (как StormFX)
	# SB5 (видео Horizon 06.11): брызги на сжатых гребнях вокруг камеры - раньше (от ~5 баллов) и гуще
	particles.crest_rate = pow(clampf((ocean.wind_speed() - 8.0) / 16.0, 0.0, 1.0), 0.8) * 600.0
	particles.spray_height = clampf((ocean.current_beaufort() - 7.5) / 4.0, 0.0, 1.0) * 12.0
	if surf_spray and not ocean.paused:
		_surf_tick(delta)


## Брызги всплеска (TerraOcean.splash_effects: падение предмета, взрыв): столб капель высотой ~0.25·E^¼ м веером из
## пятна, корона-лист, пыль; дальше 2 км - нет (StormFX.ocean_splash, без изменений).
func ocean_splash(pos: Vector3, radius: float, energy: float) -> void:
	if not particles_on() or energy <= 0.0:
		return
	var cam := ocean.camera()
	if cam and cam.global_position.distance_to(pos) > 2000.0:
		return
	stats["splash"] = int(stats["splash"]) + 1
	var h := clampf(0.25 * pow(energy, 0.25), 0.5, 60.0)
	var v0 := sqrt(2.0 * 9.81 * h)
	var nd := clampi(int(40.0 * pow(energy, 0.3)), 20, 5000)
	var w := wind_vector()
	var r := clampf(radius, 0.3, 30.0)
	for k in 6:
		var a := TAU * (float(k) + _rng.randf()) / 6.0
		var d := Vector3(cos(a), 0.0, sin(a))
		var v := Vector3(0.0, v0 * _rng.randf_range(0.75, 1.1), 0.0) + d * v0 * 0.25 + w * 0.1
		particles.emit(pos + d * r * 0.6 + Vector3(0, 0.2, 0), v, nd / 6, 0, clampf(0.08 + r * 0.02, 0.08, 0.4), 0.5, 0.5)
	if sheets and (cam == null or cam.global_position.distance_to(pos) < 600.0):
		sheets.spawn_ring(pos + Vector3(0, 0.1, 0), r * 0.8, v0 * 0.7, v0 * 0.3, clampf(0.08 + 0.01 * h, 0.08, 0.35), r * r * 0.05, w)
	for f in [0.2, 0.5]:
		particles.emit(pos + Vector3(0, h * f, 0), Vector3(0, 1.0, 0) + w * 0.2, clampi(nd / 40, 2, 120), 2, clampf(0.3 + h * 0.02, 0.3, 1.2), 0.8, 0.5)


const CREST_FAR := 1500.0
const CREST_THIN := 500.0


## Что выпускать при срыве гребня на расстоянии dist от камеры при высоте волны height (StormFX.crest_spray_plan).
static func crest_spray_plan(dist: float, height: float) -> Dictionary:
	if dist > CREST_FAR or height <= 0.5:
		return {}
	var thin := 1.0 - 0.75 * smoothstep(CREST_THIN, CREST_FAR, dist)
	var apex := clampf(height * 0.35, 2.0, 9.0)
	return {"apex": apex, "v_up": sqrt(2.0 * 9.81 * apex), "drops": int(round(160.0 * thin)), "mist": int(round(10.0 * thin)),
		"mist_kind": 2, "mist_size": clampf(apex * 0.12, 0.5, 1.2), "mist_h": apex * 0.4}


## Брызги срыва гребня в точке pos: волна идёт по dir (xz) с фазовой скоростью celerity, высота волны height.
func crest_spray(pos: Vector3, dir: Vector2, celerity: float, height: float) -> void:
	if not particles_on():
		return
	var cam := ocean.camera()
	var dist := cam.global_position.distance_to(pos) if cam else 0.0
	var plan := crest_spray_plan(dist, height)
	if plan.is_empty():
		return
	stats["crest"] = int(stats["crest"]) + 1
	var w := wind_vector()
	var fwd := Vector3(dir.x, 0.0, dir.y) * celerity * 0.35
	var v := Vector3(0.0, float(plan["v_up"]), 0.0) + fwd + w * 0.1
	particles.emit(pos, v, int(plan["drops"]), 0, 0.18, 0.45, 0.5)
	if int(plan["mist"]) > 0 and not (dense != null and dense.covers(pos)):
		particles.emit(pos + Vector3(0.0, float(plan["mist_h"]), 0.0), fwd * 0.5 + w * 0.3 + Vector3(0, 0.5, 0),
			int(plan["mist"]), int(plan["mist_kind"]), float(plan["mist_size"]), 0.7, 0.5)


## План брызг рухнувшего гребня прибоя высоты обрушения hb (м) на расстоянии dist от камеры: {} - нет.
static func surf_spray_plan(dist: float, hb: float) -> Dictionary:
	if dist > SURF_RADIUS or hb < 0.3:
		return {}
	var thin := 1.0 - 0.7 * smoothstep(SURF_RADIUS * 0.4, SURF_RADIUS, dist)
	var apex := clampf(hb * 0.6, 0.4, 4.0)
	return {"apex": apex, "v_up": sqrt(2.0 * 9.81 * apex), "drops": int(round((20.0 + 30.0 * minf(hb, 3.0)) * thin)),
		"mist": int(round(4.0 * thin * minf(hb, 2.0))), "mist_size": clampf(hb * 0.3, 0.3, 0.9)}


## Прибой: несколько срезов у камеры за кадр - где свежая пена вала только что выросла выше порога, гребень рухнул:
## брызги вверх и к берегу (с ветром).
func _surf_tick(_delta: float) -> void:
	var sz = ocean.surf_zone
	if sz == null or not is_instance_valid(sz) or not sz.active():
		return
	var cam := ocean.camera()
	if cam == null:
		return
	var cp := Vector2(cam.global_position.x, cam.global_position.z)
	var n: int = sz.section_count
	var st := SurfZone.STRIDE
	var t := ocean.render_time()
	var w := wind_vector()
	for i in mini(SURF_PROBES, n):
		_probe = (_probe + 7919) % n         # обход срезов вразброс
		var s := _probe
		var b := s * st
		var p := Vector2(sz.sections[b], sz.sections[b + 1])
		var dist := p.distance_to(cp)
		if dist > SURF_RADIUS:
			continue
		var sh := Vector2(sz.sections[b + 2], sz.sections[b + 3])
		var hb: float = sz.sections[b + 12]
		# пена вала у линии и на 1.5-3 H_b к берегу (там падает язык ныряющей волны)
		var fr := 0.0
		var at := p
		for k in 3:
			var q := p + sh * (hb * 1.5 * k)
			var f: float = sz.surf_eval(q, t).y
			if f > fr:
				fr = f
				at = q
		var last := float(_surf_last.get(s, 0.0))
		_surf_last[s] = fr
		if fr < SURF_FOAM_ON or last >= SURF_FOAM_ON:
			continue
		var plan := surf_spray_plan(dist, hb)
		if plan.is_empty():
			continue
		stats["surf"] = int(stats["surf"]) + 1
		var y := ocean.sea_level + hb * 0.5
		var v := Vector3(sh.x, 0.0, sh.y) * sqrt(9.81 * maxf(hb, 0.3)) * 0.6 + Vector3(0.0, float(plan["v_up"]), 0.0) + w * 0.08
		particles.emit(Vector3(at.x, y, at.y), v, int(plan["drops"]), 0, 0.12, 0.5, 0.6)
		if int(plan["mist"]) > 0 and not (dense != null and dense.covers(Vector3(at.x, y, at.y))):
			particles.emit(Vector3(at.x, y + float(plan["apex"]) * 0.4, at.y), w * 0.25 + Vector3(0, 0.4, 0),
				int(plan["mist"]), 2, float(plan["mist_size"]), 0.7, 0.5)
	if _surf_last.size() > 4096:
		_surf_last.clear()
