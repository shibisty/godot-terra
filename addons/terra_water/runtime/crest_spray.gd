@tool
class_name CrestSpray
extends Node
## Объёмная взвесь закрученных волн: воксельные окна DenseSpray у обрушения гребня. Идея - план ship-simulator
## (docs/bow_slam_plan.md §7 «тот же слой для гребней» и §8 «прибой»), там же сделан сам слой; здесь - источники:
##   - волна-убийца (окно rogue): обычная, обливная - с осыпающейся вершины; с записью языка (RogueWave.plunge) - из
##     языка (rogue_lip_sample) и частиц записи его падения (CrestSplash.world_pos: место и скорость);
##   - прибой (окно surf): кончик струи ныряющей волны (запись SUR2, SurfZone) - пока летит; удар струи о воду - столб
##     вверх и к берегу; дальше - низкая взвесь над валом белой воды, пока он свежий; у обливной волны - с гребня.
## Ветер сносит взвесь (DenseSpray.drag): встречный бросает её назад за гребень, шлейфом.
## Окно идёт за гребнем у камеры на целые клетки, взвесь остаётся в мире - за волной тянется шлейф. Окна создаются,
## когда понадобились; эффект в кадре - только пока взвесь есть. Качество «Высокое» и выше (quality >= 2), в игре.
## Размер клетки - по волне, клубы и цвет моря у воды - по клетке.
## ДОПУЩЕНИЕ: густота и радиусы носителей (доли высоты волны) подобраны по виду, измерений для них нет.

const SRC_DT := 0.05            ## с: шаг источников
const SURF_MIN_HB := 0.6        ## м: ниже - взвеси нет, хватает брызг частицами
const SURF_FAR := 260.0         ## м: прибой дальше - без объёма
const ROGUE_FAR := 900.0        ## м: гребень волны-убийцы дальше - без объёма
const LIP_V := 1.7             ## скорость кончика струи / sqrt(g H): по записи SUR2 (сдвиг кончика между кадрами 64 и 80)
const SPLASH_UP := 1.4          ## всплеск от удара струи - выше самой волны (Peregrine 1983: splash-up); число - ДОПУЩЕНИЕ
const MELT := 0.45              ## 1/с (при клетке 0.5 м): капли всплеска выпадают быстрее тумана удара о судно; ДОПУЩЕНИЕ
const SPLASH_T := 0.55          ## с x sqrt(H): сколько длится выброс после удара струи

var ocean: TerraOcean
var enabled := true
var amount := 1.0                ## густота источников (TerraOcean.dense_spray_amount)
var rogue_win: DenseSpray
var surf_win: DenseSpray
var stats := {"rogue": 0, "surf_lip": 0, "surf_hit": 0, "surf_bore": 0}
var _fx := {}                   ## окно -> [DenseSprayEffect, TerraCompositorLink]
var _anchors := {}              ## окно -> Node3D
var _acc := 0.0
var _rng := RandomNumberGenerator.new()
var _near: PackedInt32Array = PackedInt32Array()
var _near_t := 0.0


func _init() -> void:
	if ocean == null:
		ocean = TerraOcean.current()


func _exit_tree() -> void:
	for w in _fx:
		(_fx[w][1] as TerraCompositorLink).detach()


func on() -> bool:
	return enabled and amount > 0.0 and ocean != null and ocean.quality >= 2 and not Engine.is_editor_hint() \
		and RenderingServer.get_rendering_device() != null


## Клетка окна (м) по высоте волны.
static func cell_for(h: float) -> float:
	return clampf(h * 0.16, 0.2, 1.4)


func _window(nm: String, dim: Vector3i, cell: float) -> DenseSpray:
	var a := Node3D.new()
	a.name = nm + "Anchor"
	add_child(a)
	var w := DenseSpray.new()
	w.name = nm
	w.dim = dim
	w.cell = cell
	w.follow = a
	_scale(w)
	add_child(w)
	var e := DenseSprayEffect.new()
	e.spray = w
	_fx[w] = [e, TerraCompositorLink.new(e, true)]
	_anchors[w] = a
	return w


## Окно под волну высотой h: клетка другая больше чем на треть - поставить (только пока взвеси нет).
func _fit(w: DenseSpray, h: float) -> void:
	var c := cell_for(h)
	if not w.active and absf(log(c / w.cell)) > 0.3:
		w.cell = c
		_scale(w)
		w.reset_window()


## Воздух в окне - подобием по Фруду от стенда ship-simulator (клетка 0.5 м): размер вихрей ~ клетке, скорости ~
## корню, времена ~ корню. Иначе вихри 3 м/с в четыре метра рвали взвесь метровой волны за доли секунды.
static func _scale(w: DenseSpray) -> void:
	var k := w.cell / 0.5
	w.turb_scale = 1.0 / (4.0 * k)
	w.turbulence = 3.0 * sqrt(k)
	w.settle = 0.25 * sqrt(k)
	w.drag = 0.8 / sqrt(k)
	w.melt = MELT / sqrt(k)


func _place(w: DenseSpray, p: Vector2) -> void:
	(_anchors[w] as Node3D).global_position = Vector3(p.x, ocean.sea_level - w.cell * 6.0, p.y)
	if not w.active:
		w.reset_window()


func shift_origin(d: Vector2) -> void:
	for w in _fx:
		(w as DenseSpray).shift_origin(d)
		(_anchors[w] as Node3D).global_position -= Vector3(d.x, 0.0, d.y)


## Точка внутри рабочего окна взвеси - облачка-спрайты пыли там не нужны (TerraSpray).
func covers(p: Vector3) -> bool:
	for w in _fx:
		if (w as DenseSpray).active and (w as DenseSpray).holds(p):
			return true
	return false


func _process(delta: float) -> void:
	if ocean == null:
		return
	var cam := ocean.camera()
	var run := on() and cam != null
	for w in _fx:
		(w as DenseSpray).paused = ocean.paused or not run
	if run and not ocean.paused:
		_acc += delta
		if _acc >= SRC_DT:
			var dt := minf(_acc, 0.2)
			_acc = 0.0
			_rogue_tick(cam, dt)
			_surf_tick(cam, dt)
	for w in _fx:
		_update_fx(w, cam, run)


const SUN_K := 0.26                    ## доля прямого света во взвеси
const SKY_K := 0.5                    ## доля света неба


func _update_fx(w: DenseSpray, cam: Camera3D, run: bool) -> void:
	var e: DenseSprayEffect = _fx[w][0]
	var link: TerraCompositorLink = _fx[w][1]
	if not run or not w.active or not w.gpu_ready:
		link.detach()
		return
	var u := ocean.wind_speed()
	w.wind = Vector3(ocean.wind_dir.x, 0.0, ocean.wind_dir.y) * u
	var lp := ocean.light_params()
	e.sun_dir = (lp[0] as Vector3).normalized()
	# Свет: рассеяние в толще (октавы) складывается к ~1.9 света солнца, а белая матовая поверхность под тем же
	# солнцем даёт в среднем ~0.7: стена брызг выходила сплошным белым пятном без складок (кадр ПК 31.12). Доли
	# подобраны, чтобы густая взвесь была не ярче пены моря рядом (ДОПУЩЕНИЕ); 01.01 - ниже: упор в белое съедал складки
	e.sun_col = (lp[1] as Color) * SUN_K
	var am: Color = lp[2]
	e.sky_top = am * SKY_K
	e.sky_bottom = am * SKY_K * 0.35
	e.sea_level = ocean.sea_level
	var k := w.cell / 0.5                        # клубы, цвет моря, непрозрачность - стенд сделан при клетке 0.5 м
	e.noise_scale = 1.0 / (4.5 * k)              # клубы мельче, чем у судна: облако волны - из многих клубов
	e.relief = 1.0
	e.detail = 0.6
	e.sigma = 2.5 / k
	e.sea_height = 3.0 * k
	e.sea_mass_r = 3.0 * k
	if not ocean.water.is_empty():
		e.water_glow = ocean.water_look().get("glow", e.water_glow)
	link.attach(cam)


# ---------------- волна-убийца ----------------

func _rogue_tick(cam: Camera3D, _dt: float) -> void:
	if not ocean.rogue_active:
		return
	var t := ocean.render_time()
	var curl: bool = ocean.rogue_curl_on and CrestSplash.record().get("ok", false)
	if curl and t < ocean.rogue_curl_t0:
		return
	var spill := ocean.rogue_spill(t)
	if not curl and spill < 0.15:
		return
	var lam := TAU / maxf(ocean.rogue_k, 1e-5)
	var dir := ocean.rogue_dir
	var perp := Vector2(-dir.y, dir.x)
	var c := ocean.rogue_center(t)
	# гребень: с записью - её (rogue_curl_n), иначе ближайший к центру пакета
	var n := ocean.rogue_curl_n
	var s0 := (PI * 0.5 + ocean.rogue_omega * t - ocean.rogue_phase) / ocean.rogue_k
	if not curl:
		n = roundf((c.dot(dir) - s0) / lam)
	var s_crest := s0 + n * lam
	var cp := Vector2(cam.global_position.x, cam.global_position.z)
	var half := 0.9 * ocean.rogue_sigma_c
	var sc0 := clampf((cp - c).dot(perp), -half, half)      # участок гребня напротив камеры
	var hgt := lam / 8.0                         # волна H = lambda / 8 (и запись, и RogueWave)
	var at := dir * (s_crest + 0.15 * lam) + perp * (c.dot(perp) + sc0)
	if at.distance_to(cp) > ROGUE_FAR:
		return
	if rogue_win == null:
		rogue_win = _window("RogueSpray", Vector3i(128, 48, 128), cell_for(hgt))
	_fit(rogue_win, hgt)
	_place(rogue_win, at)
	if not rogue_win.gpu_ready:
		return
	var reach := rogue_win.size_m().x * 0.42
	for i in 14:
		var sc := sc0 + _rng.randf_range(-reach, reach)
		if absf(sc) > half:
			continue
		if curl:
			_rogue_curl_source(i < 9, sc, s_crest, c, lam, t)
		else:
			_rogue_spill_source(sc, s_crest, c, hgt, spill, t)


## Обливная волна-убийца (обычный вид): вода осыпается с вершины вперёд - взвесь с гребня по ходу, чуть вверх;
## ветер, который быстрее волны, несёт её вперёд, медленнее - оставляет шлейф за гребнем.
func _rogue_spill_source(sc: float, s_crest: float, c: Vector2, hgt: float, spill: float, t: float) -> void:
	var dir := ocean.rogue_dir
	var a := ocean.rogue_amp_max * ocean.rogue_gain(t) * exp(-0.5 * sc * sc / (ocean.rogue_sigma_c * ocean.rogue_sigma_c))
	var s := s_crest + ocean.rogue_lean(t) * a + _rng.randf_range(0.0, 0.03) * hgt * 8.0
	var q := dir * s + Vector2(-dir.y, dir.x) * (c.dot(Vector2(-dir.y, dir.x)) + sc)
	var cph := ocean.rogue_omega / ocean.rogue_k
	var w := spill * a / maxf(ocean.rogue_amp_max, 0.1)
	if w < 0.1:
		return
	_launch(rogue_win, Vector3(q.x, ocean.get_height(q.x, q.y), q.y),
		Vector3(dir.x, 0.0, dir.y) * cph * _rng.randf_range(0.8, 1.05) + Vector3(0.0, _rng.randf_range(0.1, 0.3) * cph, 0.0),
		maxf(0.05 * hgt, rogue_win.cell * 1.4) * _rng.randf_range(0.8, 1.3), 2.5 * w, 0.9, 0.08 * hgt)
	stats["rogue"] += 1


## Волна-убийца с записью языка (RogueWave.plunge): частицы записи падения или сам язык, пока он есть.
func _rogue_curl_source(splash: bool, sc: float, s_crest: float, c: Vector2, lam: float, t: float) -> void:
	var dir := ocean.rogue_dir
	var perp := Vector2(-dir.y, dir.x)
	var hgt := lam / 8.0
	var cph := ocean.rogue_omega / ocean.rogue_k
	var rec := CrestSplash.record()
	var r0 := maxf(0.05 * hgt, rogue_win.cell * 1.5)
	if splash:
		# место и скорость частицы записи - разностью по времени
		# в каждый миг живая малая часть записи - несколько попыток найти такую частицу
		var cu := Vector4(0.0, sc, 0.0, 1.0)
		var a := Vector4.ZERO
		for i in 8:
			cu.x = _rng.randi_range(0, int(rec["N"]) - 1)
			a = CrestSplash.world_pos(cu, t)
			if a.w >= 0.25:
				break
		var b := CrestSplash.world_pos(cu, t + 0.05)
		if a.w < 0.25 or b.w < 0.05:
			return
		var v := (Vector3(b.x, b.y, b.z) - Vector3(a.x, a.y, a.z)) / 0.05
		_launch(rogue_win, Vector3(a.x, a.y, a.z), v, r0 * _rng.randf_range(0.85, 1.35), 5.0 * a.w, 1.1, 0.12 * hgt)
		stats["rogue"] += 1
		return
	var tr := (t - ocean.rogue_curl_t0 - absf(sc) / maxf(cph * 0.6, 0.1)) * ocean.rogue_curl_time_scale()
	if tr <= 0.0 or tr > float(rec["t0"]) + 0.4:
		return
	var l := ocean.rogue_lip_sample(_rng.randi_range(0, int(ocean.crest_curl()["K"]) - 1), tr)
	var w := clampf(ocean.rogue_gain(t) / 0.8, 0.0, 1.0) * exp(-0.5 * sc * sc / (ocean.rogue_sigma_c * ocean.rogue_sigma_c * 0.36))
	if l.w < 0.5 or l.z < 0.25 or w < 0.2:
		return
	var q := dir * (s_crest + l.x * lam) + perp * (c.dot(perp) + sc)
	_launch(rogue_win, Vector3(q.x, ocean.sea_level + l.y * lam * w, q.y), Vector3(dir.x, 0.0, dir.y) * cph * 0.8,
		r0 * 0.7, 5.0 * w * l.z, 0.8, 0.08 * hgt)
	stats["rogue"] += 1


# ---------------- прибой ----------------

## Струя ныряющей волны в срезе sc на время t: {} - струи нет; иначе {phase: "lip" - летит, "hit" - упала (выброс),
## d - м от линии к берегу, y - м над морем, ls - высота волны, k - сила 0..1}.
static func surf_jet(sc: Dictionary, t: float) -> Dictionary:
	if float(sc["rec"]) < 0.0 or float(sc["edge"]) < 0.1:
		return {}
	var rec := SurfZone.record()
	if not rec.get("ok", false):
		return {}
	var psi := SurfZone.sec_psi(sc, t)
	var n := floorf(psi)
	var tau: float = (psi - n) * float(sc["T"])
	var ls: float = float(sc["hb"]) * SurfZone.amp(n, sc["pw"], sc["T"], SurfZone.peak(sc, t)) * lerpf(0.15, 1.0, sc["edge"])
	var li := int(float(sc["rec"]) + 0.5)
	var rc: Dictionary = rec["recs"][li]
	var ts := sqrt(ls / SurfZone.SURF_G)
	var fmax := float(rc["frames"]) - 1.0
	var f: float = tau / (float(rc["dt"]) * ts)
	var k: float = (1.0 - float(sc["chaos"])) * smoothstep(0.1, 0.6, float(sc["edge"]))
	if k < 0.05 or f < 0.7 * fmax:
		return {}
	if f <= fmax:
		var kk: int = rec["K"]
		var lip: PackedFloat32Array = rec["lip"]
		var o := (li * int(rec["F"]) + int(f)) * kk * 4
		var best := -INF
		var y := 0.0
		for j in kk:
			if lip[o + j * 4 + 3] > 0.5 and lip[o + j * 4] > best:
				best = lip[o + j * 4]
				y = lip[o + j * 4 + 1]
		if best == -INF:
			return {}
		return {"phase": "lip", "d": best * ls, "y": y * ls, "ls": ls, "k": k * smoothstep(0.7, 1.0, f / fmax)}
	var after: float = tau - fmax * float(rc["dt"]) * ts
	var dur := SPLASH_T * sqrt(ls)
	if after > dur:
		return {}
	return {"phase": "hit", "d": float(rc["x_tip"]) * ls + after * sqrt(SurfZone.SURF_G * ls) * 0.6, "y": 0.25 * ls, "ls": ls,
		"k": k * (1.0 - after / dur)}


func _surf_tick(cam: Camera3D, dt: float) -> void:
	var sz: SurfZone = ocean.surf_zone
	if sz == null or not is_instance_valid(sz) or not sz.active() or sz.section_count == 0:
		return
	var top := 0.0                               # самая большая волна прибоя (height_b - только одна из систем)
	for y in sz.systems:
		top = maxf(top, y["hb"])
	if top < SURF_MIN_HB:
		return
	var st := SurfZone.STRIDE
	var cp := Vector2(cam.global_position.x, cam.global_position.z)
	var f3 := -cam.global_transform.basis.z
	var fw := Vector2(f3.x, f3.z).normalized() if Vector2(f3.x, f3.z).length() > 0.05 else Vector2.ZERO
	_near_t -= dt
	if _near_t <= 0.0 or _near.is_empty():
		_near_t = 0.4
		var size := 128.0 * cell_for(top)
		var aim := cp + fw * size * 0.4
		var best := -1
		var bd := INF
		for s in sz.section_count:
			if sz.sections[s * st + 12] < SURF_MIN_HB:
				continue
			var d2 := aim.distance_squared_to(Vector2(sz.sections[s * st], sz.sections[s * st + 1]))
			if d2 < bd:
				bd = d2
				best = s
		_near = PackedInt32Array()
		if best < 0:
			return
		var p0 := Vector2(sz.sections[best * st], sz.sections[best * st + 1])
		if p0.distance_to(cp) > SURF_FAR:
			return
		var hb: float = sz.sections[best * st + 12]
		if surf_win == null:
			surf_win = _window("SurfSpray", Vector3i(128, 32, 128), cell_for(hb))
		_fit(surf_win, hb)
		# бор уходит к берегу - окно сдвинуто туда
		_place(surf_win, p0 + Vector2(sz.sections[best * st + 2], sz.sections[best * st + 3]) * surf_win.size_m().x * 0.12)
		var r := surf_win.size_m().x * 0.5
		var mid := Vector2((_anchors[surf_win] as Node3D).global_position.x, (_anchors[surf_win] as Node3D).global_position.z)
		for s in sz.section_count:
			if mid.distance_to(Vector2(sz.sections[s * st], sz.sections[s * st + 1])) < r:
				_near.append(s)
	if surf_win == null or not surf_win.gpu_ready or _near.is_empty():
		return
	var t := ocean.render_time()
	for i in 24:
		var s := _near[_rng.randi_range(0, _near.size() - 1)]
		if s >= sz.section_count:
			continue
		_surf_section(sz, sz._sec_u(float(s) + 1.0 + _rng.randf()), t)


func _surf_section(sz: SurfZone, sc: Dictionary, t: float) -> void:
	var p: Vector2 = sc["p"]
	var sh: Vector2 = sc["sh"]
	var to := Vector3(sh.x, 0.0, sh.y)
	var j := surf_jet(sc, t)
	if not j.is_empty():
		var ls: float = j["ls"]
		var k: float = j["k"]
		var q := p + sh * float(j["d"])
		var c := sqrt(SurfZone.SURF_G * ls)
		var pos := Vector3(q.x, ocean.sea_level + float(j["y"]), q.y)
		var r0 := maxf(0.16 * ls, surf_win.cell * 1.3)
		if j["phase"] == "lip":
			_launch(surf_win, pos, to * c * LIP_V, r0 * 0.6, 3.0 * k, 0.25 * sqrt(ls), 0.15 * ls)
			stats["surf_lip"] += 1
		else:
			var up := sqrt(2.0 * SurfZone.SURF_G * ls * SPLASH_UP) * _rng.randf_range(0.55, 1.0) * lerpf(0.6, 1.0, k)
			var side := Vector3(-to.z, 0.0, to.x) * _rng.randf_range(-0.3, 0.3) * c
			pos.y = ocean.sea_level + maxf(float(j["y"]), sz.surf_eval(q, t).x)      # с верха вала, не изнутри него
			_launch(surf_win, pos, to * c * _rng.randf_range(0.3, 0.8) + side + Vector3(0.0, up, 0.0), r0 * _rng.randf_range(0.8, 1.5),
				9.0 * k, clampf(1.4 * up / SurfZone.SURF_G, 0.3, 1.6), 0.5 * ls)
			stats["surf_hit"] += 1
		return
	# вал белой воды (или гребень обливной волны): низкая взвесь там, где пена вала свежая
	var hb: float = sc["hb"]
	var d := _rng.randf_range(0.0, minf(float(sc["xsh"]), 14.0 * hb))
	var b := p + sh * d
	var e := sz.surf_eval(b, t)
	if e.y < 0.6 or e.x < 0.15 * hb:
		return
	_launch(surf_win, Vector3(b.x, ocean.sea_level + e.x + 0.1 * hb, b.y), to * sqrt(SurfZone.SURF_G * hb) * 0.6
		+ Vector3(0.0, _rng.randf_range(0.3, 0.8) * sqrt(SurfZone.SURF_G * hb), 0.0), maxf(0.14 * hb, surf_win.cell * 1.3), 4.0 * e.y, 0.5, 0.2 * hb)
	stats["surf_bore"] += 1


func _launch(w: DenseSpray, p: Vector3, v: Vector3, r: float, rate: float, life: float, grow: float) -> void:
	if w.holds(p, 0.0, 4.0):
		w.launch(p, v, r, rate * amount, life, grow, w.drag)
