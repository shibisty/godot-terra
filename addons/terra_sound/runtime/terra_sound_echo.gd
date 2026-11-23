@tool
extends Node
## 20.11: эхо от склонов для громких звуков — AudioStreamPlayer3D из группы «terra_sound_echo». Когда такой звук
## начинает играть, от слушателя расходятся лучи по рельефу (на высоте слушателя, шаг rays_deg): первый склон, в
## который упёрся луч, — отражатель. Каждый — диффузный (закон Ламберта: яркость ρ·E/π): отношение энергии эха к
## прямому звуку у слушателя = ρ·cos θ₁·cos θ₂·A·d² / (π·r₁²·r₂²), где A — площадь склона, которую луч видит в телесном
## угле Δφ² (A = r₂²·Δφ²/cos θ₂), значит = ρ·cos θ₁·Δφ²·d² / (π·r₁²); θ₁, θ₂ — углы к нормали склона на источник и
## на слушателя, r₁, r₂ — пути источник → склон → слушатель, d — прямой путь.
## ρ = 1 − α по октавам: поглощение склона по модели Delany–Bazley (нормированный импеданс
## Z = 1 + 0,0571·X^−0,754 − j·0,087·X^−0,732, X = ρ₀·f/σ), отражение R = (Z·cos θ₁ − 1)/(Z·cos θ₁ + 1), α = 1 − |R|²;
## (для грунта X меньше области, на которой модель выведена, 0,01…1 — как и в работах по наземному распространению,
## модель продолжена; это источник неточности). σ — эффективное сопротивление продуванию: суша flow_resistivity (200 кПа·с/м² — класс D HARMONOISE, обычный
## неуплотнённый грунт), вода — 200 000 (класс H). На путях источник → склон → слушатель — экран рельефом и листва
## (TerraSoundPaths.path_loss); воздух и задержку по пути r₁ + r₂ считает движок (AU1) у голоса эха.
## Зеркальная часть (ISO 9613-2, 7.5, мнимый источник): если нормаль склона делит угол «на источник — на слушателя»
## пополам с точностью до половины шага лучей (зеркальную точку можно построить на этом участке), |R| > 0,2 и участок
## достаточно велик для октавы — 1/λ > 2/(l_min·cos β)²·r₁·r₂/(r₁ + r₂), l_min = r₂·Δφ (ширина, которую видит луч) —
## к энергии добавляется |R|²·(d/(r₁ + r₂))². Лучи с задержкой в пределах merge_s сливаются (энергии складываются,
## направление — сильнейшего).
## Эхо — копия звука: громкость = прямой звук у слушателя + отношение (свёрнутое к громкости, срезу и провалу голоса,
## как у TerraSoundPaths), направление — на склон, расстояние для воздуха и задержки — r₁ + r₂. Берутся до
## max_echoes сильнейших, позже прямого на min_delay и не тише min_db (на 1 кГц).

const GROUP := &"terra_sound_echo"
const PATHS := preload("res://addons/terra_sound/runtime/terra_sound_paths.gd")
const OCT := [63.0, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0]
const RHO_AIR := 1.2                       ## кг/м³ — плотность воздуха для X = ρ₀·f/σ

@export var terrain: Node
@export var paths: Node                    ## TerraSoundPaths — высоты, покрытие кронами, вода, лужи
@export var rays_deg := 10.0               ## шаг лучей по азимуту, °
@export var max_range := 800.0             ## м — дальше склонов не ищем
@export var step := 4.0                    ## м — шаг луча
@export var flow_resistivity := 200.0      ## кПа·с/м² — суша (класс D)
@export var water_resistivity := 200000.0  ## кПа·с/м² — вода (класс H)
@export var max_echoes := 4
@export var min_delay := 0.05              ## с — раньше эхо сливается с прямым звуком (настройка)
@export var min_db := -40.0                ## дБ к прямому на 1 кГц
@export var merge_s := 0.02                ## с — лучи ближе по задержке сливаются в одно эхо
@export var face_len := 30.0               ## м — за точкой упора луча ищется крутая часть склона
@export var forest_edge := true            ## 21.11: эхо кромки леса (полог по карте покрытия — cover_fn)
@export var edge_trunk_r := 0.2            ## м — радиус ствола у земли (допущение, как стволы стенда; лес за кромкой не виден)
@export var edge_trunk_h := 20.0           ## м — высота (длина рассеяния)
@export var edge_density := 0.04           ## стволов на м² (≈ 400 на га)
@export var edge_depth_max := 200.0        ## м — глубже не смотрим
var cover_override := Callable()           ## стенд: своя карта полога (x, z) → 1 / 0
var flora: Node                            ## 21.11: TerraFloraTrees — древостой за кромкой (cpu_trees); нет — edge_*
var _edge_cache := {}                      ## клетка мира 30 м → {"trees": [[a0, H]], "area": м², "real"}
@export var geometry := true               ## X4: отражения от тел физики (стены, навесы, камни, стволы) — лучи физики
@export var geometry_range := 400.0        ## м (как у xrSound net210)
@export var geometry_elev := [0.0, 10.0]   ## ° — углы лучей над горизонтом (на 0° у ровной земли — только тела)
@export_flags_3d_physics var geometry_mask := 0xFFFFFFFF

var _was := {}                             ## id источника → играл ли в прошлый кадр
var _has_lp := false
var _has_eq := false
var last := []                             ## последние найденные отражения (для отчётов)
var stats := {}                            ## счётчики последнего поиска: лучей, упёрлось, пологих, не видят, рано, слабых


func _ready() -> void:
	var p := AudioStreamPlayer3D.new()
	_has_lp = "lowpass_cutoff_hz" in p
	_has_eq = "peak_eq_db" in p
	p.free()


func _process(_dt: float) -> void:
	if Engine.is_editor_hint():
		return
	for s in get_tree().get_nodes_in_group(GROUP):
		if not (s is AudioStreamPlayer3D) or not s.is_inside_tree():
			continue
		var id := s.get_instance_id()
		var now: bool = s.playing
		if now and not bool(_was.get(id, false)):
			trigger(s)
		_was[id] = now


## Найти отражения для звука src и запустить эхо; возвращает их список (для отчётов).
func trigger(src: AudioStreamPlayer3D) -> Array:
	var cam := get_viewport().get_camera_3d() if get_viewport() else null
	if cam == null or terrain == null or paths == null:
		return []
	var lst := cam.global_position
	var l3 := get_viewport().get_audio_listener_3d()
	if l3 != null:
		lst = l3.global_position
	var found := find(src.global_position, lst)
	last = found
	for e in found:
		_spawn(src, lst, e)
	return found


## Отражения: [{"p": точка склона, "dir": направление на него от слушателя, "r1", "r2", "d", "delay", "bands": [дБ
## потерь относительно прямого по октавам], "fit": свёртка к голосу}], по убыванию силы.
func find(s: Vector3, lst: Vector3) -> Array:
	return find_with(s, lst, paths.call("_height_fn"), paths.call("_cover_fn"), paths.call("_g_fn"))


func find_with(s: Vector3, lst: Vector3, hf: Callable, cf: Callable, gf: Callable) -> Array:
	if not hf.is_valid():
		return []
	var c := float(AudioServer.call("get_speed_of_sound")) if AudioServer.has_method("get_speed_of_sound") else 343.2
	var d := maxf(s.distance_to(lst), 1.0)
	var dphi := deg_to_rad(rays_deg)
	var out := []
	stats = {"rays": 0, "hit": 0, "flat": 0, "unseen": 0, "early": 0, "weak": 0, "max_rise": -INF, "ground": float(hf.call(lst.x, lst.z))}
	var az := 0.0
	while az < 360.0 - 1e-3:
		var dv := Vector3(sin(deg_to_rad(az)), 0.0, cos(deg_to_rad(az)))
		az += rays_deg
		stats["rays"] += 1
		var r := 20.0
		var hit := Vector3.INF
		while r <= max_range:
			var q := lst + dv * r
			var g := float(hf.call(q.x, q.z))
			if not is_nan(g):
				stats["max_rise"] = maxf(float(stats["max_rise"]), g - q.y)
			if not is_nan(g) and g > q.y:
				hit = Vector3(q.x, q.y, q.z)
				break
			r += step
		if hit == Vector3.INF:
			continue
		stats["hit"] += 1
		# отражает не подножие, в которое упёрся луч, а крутая часть склона за ним: самое крутое место в пределах
		# face_len по лучу (нормаль по высотам ±2 м); точка отражения — на поверхности там
		var n := Vector3.UP
		var t := 0.0
		while t <= face_len:
			var q2 := hit + dv * t
			var hx := float(hf.call(q2.x + 2.0, q2.z)) - float(hf.call(q2.x - 2.0, q2.z))
			var hz := float(hf.call(q2.x, q2.z + 2.0)) - float(hf.call(q2.x, q2.z - 2.0))
			if not is_nan(hx) and not is_nan(hz):
				var nn := Vector3(-hx / 4.0, 1.0, -hz / 4.0).normalized()
				if nn.y < n.y:
					n = nn
					hit = Vector3(q2.x, float(hf.call(q2.x, q2.z)), q2.z)
			t += 2.0
		if n.y > 0.995:
			stats["flat"] += 1
			continue
		var to_s := s - hit
		var to_l := lst - hit
		var r1 := to_s.length()
		var r2 := to_l.length()
		var c1 := n.dot(to_s / r1)
		var c2 := n.dot(to_l / r2)
		if c1 <= 0.02 or c2 <= 0.02:
			stats["unseen"] += 1
			continue
		var delay := (r1 + r2 - d) / c
		if delay < min_delay:
			stats["early"] += 1
			continue
		# поглощение склона: Delany–Bazley при угле падения со стороны источника
		var gnd := float(hf.call(hit.x, hit.z))
		var sigma := flow_resistivity
		if gf.is_valid() and float(gf.call(hit.x, hit.z, gnd)) < 0.5:
			sigma = water_resistivity
		var geo := c1 * dphi * dphi * d * d / (PI * r1 * r1)        # Ламберт без ρ
		var bis := (to_s / r1 + to_l / r2).normalized()
		var specular := acos(clampf(n.dot(bis), -1.0, 1.0)) <= dphi * 0.5
		var spec_geo := pow(d / (r1 + r2), 2.0)
		var lmin := r2 * dphi
		var leg1: Dictionary = PATHS.path_loss(s, hit + n * 0.5, hf, cf, c)
		var leg2: Dictionary = PATHS.path_loss(hit + n * 0.5, lst, hf, cf, c)
		var bands := []
		var lins := []
		for k in OCT.size():
			var f := float(OCT[k])
			var r2abs := reflection_sq(f, sigma * 1000.0, c1)
			var lin := (1.0 - absorption(f, sigma * 1000.0, c1)) * geo
			if specular and sqrt(r2abs) > 0.2 and f / c > 2.0 / pow(lmin * c1, 2.0) * r1 * r2 / (r1 + r2):
				lin += r2abs * spec_geo
			var leg := float(leg1["dz"][k]) + float(leg1["fol"][k]) + float(leg2["dz"][k]) + float(leg2["fol"][k])
			lin *= pow(10.0, -leg / 10.0)
			lins.append(lin)
			bands.append(-10.0 * log(maxf(lin, 1e-12)) / log(10.0))   # потери относительно прямого, дБ
		out.append({"p": hit, "dir": dv, "r1": r1, "r2": r2, "d": d, "delay": delay, "bands": bands, "lin": lins, "c1": c1,
			"c2": c2, "sigma": sigma, "specular": specular, "rays": 1})
	if geometry:
		out.append_array(_geometry_hits(s, lst, d, c, dphi, hf, cf))
	var cfe := cover_override if cover_override.is_valid() else cf
	if forest_edge and cfe.is_valid():
		out.append_array(_edge_hits(s, lst, d, c, dphi, hf, cfe))
	# слить близкие по задержке
	out.sort_custom(func(a, b): return float(a["delay"]) < float(b["delay"]))
	var merged := []
	for e in out:
		if not merged.is_empty() and float(e["delay"]) - float(merged[-1]["delay0"]) < merge_s:
			var m: Dictionary = merged[-1]
			for k in OCT.size():
				m["lin"][k] = float(m["lin"][k]) + float(e["lin"][k])
			if float(e["lin"][4]) > float(m["best"]):
				m["best"] = float(e["lin"][4])
				m["dir"] = e["dir"]
				m["p"] = e["p"]
			m["rays"] = int(m["rays"]) + 1
			m["specular"] = bool(m["specular"]) or bool(e["specular"])
		else:
			var m2: Dictionary = e.duplicate(true)
			m2["delay0"] = e["delay"]
			m2["best"] = float(e["lin"][4])
			merged.append(m2)
	var res := []
	for m in merged:
		var b := []
		for k in OCT.size():
			b.append(-10.0 * log(maxf(float(m["lin"][k]), 1e-12)) / log(10.0))
		m["bands"] = b
		if -float(b[4]) < min_db:
			stats["weak"] += 1
			continue
		m["fit"] = PATHS.fit_voice(b, _has_lp, _has_eq)
		res.append(m)
	res.sort_custom(func(a, b): return float(a["bands"][4]) < float(b["bands"][4]))
	return res.slice(0, max_echoes)


## |R|² плоской волны при падении под углом с косинусом cos_t (Delany–Bazley, местная реакция).
static func reflection_sq(f: float, sigma_pa: float, cos_t: float) -> float:
	return 1.0 - absorption(f, sigma_pa, cos_t)


## Доля поглощённой энергии при падении под углом к нормали с косинусом cos_t (Delany–Bazley, местная реакция).
static func absorption(f: float, sigma_pa: float, cos_t: float) -> float:
	var x := RHO_AIR * f / sigma_pa
	var zr := 1.0 + 0.0571 * pow(x, -0.754)
	var zi := -0.087 * pow(x, -0.732)
	# R = (Z cos − 1) / (Z cos + 1)
	var ar := zr * cos_t - 1.0
	var ai := zi * cos_t
	var br := zr * cos_t + 1.0
	var bi := zi * cos_t
	var r2 := (ar * ar + ai * ai) / (br * br + bi * bi)
	return clampf(1.0 - r2, 0.0, 1.0)


func _spawn(src: AudioStreamPlayer3D, lst: Vector3, e: Dictionary) -> void:
	var p := AudioStreamPlayer3D.new()
	p.stream = src.stream
	p.bus = src.bus
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
	p.max_db = src.max_db
	p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	# штатная полка ВЧ Godot (attenuation_filter_*) глубже с тишиной самого голоса (идёт от volume_db, не от расстояния) —
	# у тихой копии эха она съедала 2 кГц (стенд 21.11: −4 дБ); воздух эха считает AU1 — полка выключена
	p.attenuation_filter_db = 0.0
	p.pitch_scale = src.pitch_scale
	var f: Dictionary = e["fit"]
	p.volume_db = src.volume_db + _direct_att_db(src, float(e["d"])) - float(f["gain_db"])
	if _has_lp:
		p.set("lowpass_cutoff_hz", float(f["cutoff"]))
	if _has_eq:
		p.set("peak_eq_hz", float(f["peak_hz"]))
		p.set("peak_eq_db", float(f["peak_db"]))
		p.set("peak_eq_q", float(f["peak_q"]))
	if "air_absorption" in src:
		p.set("air_absorption", src.get("air_absorption"))
	var path := float(e["r1"]) + float(e["r2"])
	add_child(p)
	p.global_position = lst + (e["dir"] as Vector3) * path
	p.finished.connect(p.queue_free)
	var src_delay := bool(src.get("propagation_delay")) if "propagation_delay" in src else false
	if src_delay:
		p.set("propagation_delay", true)              # движок задержит на (r₁ + r₂)/c, прямой — на d/c
		p.play()
	else:
		get_tree().create_timer(float(e["delay"])).timeout.connect(func():
			if is_instance_valid(p):
				p.play())


## Затухание прямого звука у слушателя по модели самого источника (как AudioStreamPlayer3D, без volume_db).
static func _direct_att_db(src: AudioStreamPlayer3D, d: float) -> float:
	var u := maxf(src.unit_size, 1e-3)
	match src.attenuation_model:
		AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE:
			return 20.0 * log(1.0 / (d / u + 1e-6)) / log(10.0)
		AudioStreamPlayer3D.ATTENUATION_INVERSE_SQUARE_DISTANCE:
			return 20.0 * log(1.0 / pow(d / u, 2.0) + 1e-12) / log(10.0)
		AudioStreamPlayer3D.ATTENUATION_LOGARITHMIC:
			return -20.0 * log(d / u + 1e-6)
	return 0.0


# --- X4: отражения от геометрии (то, что в xrSound было эхом по CFORM, net210–212) ---
## Лучи физики от слушателя (тот же шаг rays_deg, углы geometry_elev, до geometry_range); тела рельефа (TerraCollider —
## их отражения ищет карта высот выше) и персонажи пропускаются. Попадание — точка, нормаль, тело. Отражение — те же
## Ламберт и ISO 9613-2 7.5, что у склонов, но:
##  * площадь, которую видит луч, не больше видимой площади тела (ширина × высота его коробки поперёк луча): ствол
##    или столб отражают по своей площади, а не по телесному углу луча: энергия = ρ·c₁·c₂·A·d² / (π·r₁²·r₂²);
##  * ρ = 1 − α материала тела (TerraSoundEnv.MATERIALS по метаданным «terra_snd_alpha» / «terra_snd_material», иначе
##    кирпич; октавы 63 и 8000 Гц — как 125 и 4000), зеркальная часть — |R|² = ρ (ISO 7.5: ρ = 1 − α), условие размера
##    7.5 — по меньшему из ширины тела и r₂·Δφ.
func _geometry_hits(s: Vector3, lst: Vector3, d: float, c: float, dphi: float, hf: Callable, cf: Callable) -> Array:
	var out := []
	var vp := get_viewport()
	var w := vp.find_world_3d() if vp != null else null
	if w == null:
		return out
	var sp := w.direct_space_state
	stats["geo_rays"] = 0
	stats["geo_hit"] = 0
	for el in geometry_elev:
		var az := 0.0
		while az < 360.0 - 1e-3:
			var e := deg_to_rad(float(el))
			var dv := Vector3(sin(deg_to_rad(az)) * cos(e), sin(e), cos(deg_to_rad(az)) * cos(e))
			az += rays_deg
			stats["geo_rays"] += 1
			var h := _geo_ray(sp, lst, dv)
			if h.is_empty():
				continue
			stats["geo_hit"] += 1
			var hit: Vector3 = h["position"]
			var n: Vector3 = (h["normal"] as Vector3).normalized()
			var o: Object = h["collider"]
			var part: Dictionary = h["part"]
			var to_s := s - hit
			var to_l := lst - hit
			var r1 := to_s.length()
			var r2 := to_l.length()
			if r1 < 0.5 or r2 < 0.5:
				continue
			var c1 := n.dot(to_s / r1)
			var c2 := n.dot(to_l / r2)
			if c1 <= 0.02 or c2 <= 0.02:
				stats["unseen"] += 1
				continue
			var delay := (r1 + r2 - d) / c
			if delay < min_delay:
				stats["early"] += 1
				continue
			# видимая площадь тела поперёк луча и его ширина
			var side := Vector3.UP.cross(dv).normalized() if absf(dv.y) < 0.99 else Vector3.RIGHT
			var up := dv.cross(side).normalized()
			var pts: PackedVector3Array = part["pts"]
			var b0 := INF
			var b1 := -INF
			var u0 := INF
			var u1 := -INF
			for p in pts:
				var v := p - hit
				b0 = minf(b0, v.dot(side))
				b1 = maxf(b1, v.dot(side))
				u0 = minf(u0, v.dot(up))
				u1 = maxf(u1, v.dot(up))
			var width := b1 - b0 if b1 > b0 else 1.0
			var height := u1 - u0 if u1 > u0 else 1.0
			var a_ray := r2 * r2 * dphi * dphi / maxf(c2, 0.05)
			var area := minf(a_ray, width * height / maxf(c2, 0.05))
			var geo := c1 * c2 * area * d * d / (PI * r1 * r1 * r2 * r2)       # Ламберт без ρ
			var bis := (to_s / r1 + to_l / r2).normalized()
			var specular := acos(clampf(n.dot(bis), -1.0, 1.0)) <= dphi * 0.5
			var spec_geo := pow(d / (r1 + r2), 2.0)
			var lmin := minf(r2 * dphi, minf(width, height))
			var alpha := _geo_alpha(part["meta"])
			var leg1: Dictionary = PATHS.path_loss(s, hit + n * 0.5, hf, cf, c)
			var leg2: Dictionary = PATHS.path_loss(hit + n * 0.5, lst, hf, cf, c)
			var bands := []
			var lins := []
			for k in OCT.size():
				var f := float(OCT[k])
				var ak := float(alpha[clampi(k - 1, 0, 5)])
				var rho := 1.0 - ak
				var lin := rho * geo
				if specular and sqrt(rho) > 0.2 and f / c > 2.0 / pow(lmin * c1, 2.0) * r1 * r2 / (r1 + r2):
					lin += rho * spec_geo
				var leg := float(leg1["dz"][k]) + float(leg1["fol"][k]) + float(leg2["dz"][k]) + float(leg2["fol"][k])
				lin *= pow(10.0, -leg / 10.0)
				lins.append(lin)
				bands.append(-10.0 * log(maxf(lin, 1e-12)) / log(10.0))
			out.append({"p": hit, "dir": (hit - lst).normalized(), "r1": r1, "r2": r2, "d": d, "delay": delay, "bands": bands,
				"lin": lins, "c1": c1, "c2": c2, "sigma": 0.0, "specular": specular, "rays": 1,
				"body": str(part["name"]), "area": area})
	return out


func _geo_ray(sp: PhysicsDirectSpaceState3D, from: Vector3, dv: Vector3) -> Dictionary:
	var ex: Array[RID] = []
	var o0 := from
	var to := from + dv * geometry_range
	for i in 24:
		var q := PhysicsRayQueryParameters3D.create(o0, to, geometry_mask, ex)
		q.hit_from_inside = false
		var h := sp.intersect_ray(q)
		if h.is_empty():
			return {}
		var o: Object = h["collider"]
		if PATHS._is_terrain_body(o) or o is CharacterBody3D:
			ex.append(h["rid"])
			continue
		var part: Dictionary = PATHS.hit_part(h)
		if part.is_empty():
			# 22.11: ствол или валежник клетки флоры — не отражатель (это хвост леса и кромка); луч дальше
			o0 = (h["position"] as Vector3) + dv * 0.05
			continue
		h["part"] = part
		return h
	return {}


func _geo_alpha(o: Object) -> Array:
	if o.has_meta("terra_snd_alpha"):
		return o.get_meta("terra_snd_alpha")
	if _mats.is_empty():
		_mats = (load("res://addons/terra_sound/runtime/terra_sound_env.gd") as Script).get_script_constant_map()["MATERIALS"]
	var mats: Dictionary = _mats
	if o.has_meta("terra_snd_material") and mats.has(str(o.get_meta("terra_snd_material"))):
		return mats[str(o.get_meta("terra_snd_material"))]
	return mats["brick"]


var _mats := {}                            ## TerraSoundEnv.MATERIALS (load, не preload: env сам грузит этот файл)


# --- 21.11: эхо кромки леса ---
## Лучи от слушателя (шаг rays_deg) по карте полога: первая точка с пологом — кромка (r₂), дальше — глубина леса D до
## конца полога (не больше edge_depth_max). Слушатель сам под пологом — эха кромки нет (его хвост — TerraSoundEnv).
## За кромкой — однократное рассеяние на стволах (как в TerraSoundEnv.forest_tail: жёсткий цилиндр, во все стороны
## поровну), с ослаблением по глубине x туда и обратно e^(−2κx), κ = n·σ (ширина ослабления = ширине рассеяния — жёсткий
## ствол не поглощает). Сектор луча Δφ на расстоянии r₂, по глубине:
##   E = ∫ n·σ·L·r₂·Δφ·e^(−2κx)·d² / (4π·r₁²·r₂²) dx = L·Δφ·d²·(1 − e^(−2κD)) / (8π·r₁²·r₂)
## — плотность сокращается (густой лес отражает с меньшей глубины), остаётся в (1 − e^(−2κD)): на низких частотах
## (малое ka) звук проходит лес насквозь и почти не возвращается. Плечи — экран рельефом и листва (path_loss).
func _edge_hits(s: Vector3, lst: Vector3, d: float, c: float, dphi: float, hf: Callable, cfe: Callable) -> Array:
	var out := []
	stats["edge_rays"] = 0
	stats["edge_hit"] = 0
	if float(cfe.call(lst.x, lst.z)) >= 0.5:
		return out
	var env_s: Script = load("res://addons/terra_sound/runtime/terra_sound_env.gd")
	var az := 0.0
	while az < 360.0 - 1e-3:
		var dv := Vector3(sin(deg_to_rad(az)), 0.0, cos(deg_to_rad(az)))
		az += rays_deg
		stats["edge_rays"] += 1
		var r := 20.0
		var r_edge := -1.0
		while r <= max_range:
			var q := lst + dv * r
			if float(cfe.call(q.x, q.z)) >= 0.5:
				r_edge = r
				break
			r += step
		if r_edge < 0.0:
			continue
		var depth := 0.0
		while depth < edge_depth_max:
			var q3 := lst + dv * (r_edge + depth + step)
			if float(cfe.call(q3.x, q3.z)) < 0.5:
				break
			depth += step
		var qe := lst + dv * r_edge
		var ge := float(hf.call(qe.x, qe.z))
		var hit := Vector3(qe.x, maxf(lst.y, ge + 1.5) if not is_nan(ge) else lst.y, qe.z)
		var r1 := s.distance_to(hit)
		var r2 := lst.distance_to(hit)
		var delay := (r1 + r2 - d) / c
		if delay < min_delay:
			stats["early"] += 1
			continue
		stats["edge_hit"] += 1
		var stand := _edge_stand(qe, dv)
		var trees: Array = stand["trees"]
		if trees.is_empty():
			stats["edge_empty"] = int(stats.get("edge_empty", 0)) + 1
			continue
		var area := float(stand["area"])
		var hmax := 0.0
		var asum := 0.0
		for tr in trees:
			hmax = maxf(hmax, float(tr[1]))
			asum += float(tr[0])
		var leg1: Dictionary = PATHS.path_loss(s, hit, hf, Callable(), c)
		var leg2: Dictionary = PATHS.path_loss(hit, lst, hf, Callable(), c)
		# 21.11: слои по высоте: κ(z) = Σ σ(a(z)) / площадь, ствол — конус a₀·(1 − z/H). В каждом слое n·σ рассеяния и
		# ослабления сокращаются: E = Δφ·d²·Σ dz·(1 − e^(−2κ(z)·D)) / (8π·r₁²·r₂). Один вид цилиндров — прежняя формула
		# с L = H. Допущение: путь в лесу — горизонтально на высоте рассеяния.
		var nl := 10
		var dzl := hmax / float(nl)
		var bands := []
		var lins := []
		for k in OCT.size():
			var f := float(OCT[k])
			var kw := TAU * f / c
			var acc := 0.0
			for li in nl:
				var zc := (float(li) + 0.5) * dzl
				var kap := 0.0
				for tr in trees:
					var hh := float(tr[1])
					if zc >= hh:
						continue
					var a := float(tr[0]) * (1.0 - zc / hh)
					kap += 4.0 * a * float(env_s.call("_cyl", kw * a))
				kap /= area
				acc += dzl * (1.0 - exp(-2.0 * kap * depth))
			var lin := dphi * d * d * acc / (8.0 * PI * r1 * r1 * r2)
			var leg := float(leg1["dz"][k]) + float(leg2["dz"][k])
			lin *= pow(10.0, -leg / 10.0)
			lins.append(lin)
			bands.append(-10.0 * log(maxf(lin, 1e-12)) / log(10.0))
		var info := "стволов %.0f на га, r̄ %.2f м, H до %.0f м, глубина %.0f м%s" % [trees.size() * 10000.0 / area,
			asum / trees.size(), hmax, depth, "" if bool(stand.get("real", false)) else " (параметры edge_*)"]
		out.append({"p": hit, "dir": dv, "r1": r1, "r2": r2, "d": d, "delay": delay, "bands": bands, "lin": lins,
			"c1": 1.0, "c2": 1.0, "sigma": 0.0, "specular": false, "rays": 1, "body": "кромка леса", "depth": depth,
			"edge_info": info})
	return out


## 21.11: древостой за кромкой — деревья флоры (cpu_trees: по правилам, без клеток коллизии) в квадрате 30 × 30 м
## (клетка мира) в 15 м за кромкой по лучу; без кустов, валежника и деревьев тоньше 2 см. Нет флоры — стволы
## edge_trunk_r × edge_trunk_h с плотностью edge_density.
func _edge_stand(qe: Vector3, dv: Vector3) -> Dictionary:
	if flora == null and get_parent() != null and "forest" in get_parent():
		var fo = get_parent().get("forest")                 # стенд: TerraForest.trees (лес строится позже узла)
		if fo != null and is_instance_valid(fo) and "trees" in fo and fo.get("trees") != null:
			flora = fo.get("trees")
	if flora == null or not is_instance_valid(flora) or not flora.has_method("cpu_trees"):
		return {"trees": [[edge_trunk_r, edge_trunk_h]], "area": 1.0 / maxf(edge_density, 1e-6), "real": false}
	var org: Vector3 = flora.call("_origin")
	var cw := Vector2(qe.x + org.x + dv.x * 15.0, qe.z + org.z + dv.z * 15.0)
	var key := Vector2i(floori(cw.x / 30.0), floori(cw.y / 30.0))
	if _edge_cache.has(key):
		return _edge_cache[key]
	var cc := (Vector2(key) + Vector2(0.5, 0.5)) * 30.0
	var trees := []
	for t in flora.call("cpu_trees", Rect2(cc - Vector2(15.0, 15.0), Vector2(30.0, 30.0))):
		var v: Dictionary = flora.call("variant", int(t["sv"]))
		if v.is_empty() or int(v.get("kind", 0)) == 2 or str(v.get("debris", "")) != "":
			continue
		var sc := float(t.get("s", 1.0))
		var a0 := float(v.get("trunk_r", 0.0)) * sc
		var hh := float(v.get("H", 0.0)) * sc
		if a0 < 0.02 or hh < 1.0:
			continue
		trees.append([a0, hh])
	var res := {"trees": trees, "area": 900.0, "real": true}
	if _edge_cache.size() > 256:
		_edge_cache.clear()
	_edge_cache[key] = res
	return res
