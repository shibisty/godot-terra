@tool
extends Node
## 20.11 (A5): рельеф и лес на пути звука — для AudioStreamPlayer3D из группы «terra_sound_path».
## Раз в update_interval для каждого источника — луч слушатель → источник по высотам рельефа и карте полога:
##  * экранирование рельефом (ISO 9613-2, 7.4, одно ребро): верх препятствия — точка рельефа выше всего над лучом;
##    z — разность путей через ребро и напрямую (отрицательная, если луч проходит над ребром);
##    Dz = 10·lg(3 + (C2/λ)·C3·z·Kmet), C2 = 20, C3 = 1, Kmet = exp(−√(dss·dsr·d / (2z)) / 2000) при z > 0, иначе 1;
##    Dz до 20 дБ; Abar = Dz − Agr, не меньше 0 (через верх ребра, 7.4). Ребро — только если рельеф выступает над
##    прямой «земля под источником — земля под слушателем»: вес Abar плавно 0…1 при выступе 0…1 м (склейка, не
##    стандарт: иначе ровная земля сама становилась «ребром» и гасила эффект земли);
##  * земля (ISO 9613-2, 7.3.1, общий метод): Agr = As + Ar + Am по таблице 3 — области у источника (30·hs), у
##    слушателя (30·hr) и между; G каждой области — доля пористой земли по точкам луча в ней: вода (море, водоёмы
##    TerraTerrain.water_level_at) и лужи (TerraPuddles.water_at) — 0, остальное — ground_g (1 — грунт, трава,
##    подстилка; камня и асфальта рельеф не различает). Над пористой землёй это провал 125 Гц…1 кГц (интерференция с
##    отражением), над твёрдой — −1,5 дБ на область (отражение прибавляет);
##  * листва (ISO 9613-2, прил. A): путь через густой полог df — часть луча, изогнутого вниз (радиус 5 км), что идёт
##    ниже верха крон там, где покрытие кронами не меньше dense_cover; 10–20 м — таблица дБ, 20–200 м — дБ/м,
##    дальше — как 200 м.
##  * зона тени против ветра (A4): ветер растёт с высотой (степенной профиль, показатель wind_beta), против ветра
##    скорость звука падает с высотой — лучи уходят вверх. Профиль сводится к линейному градиенту
##    g = 6β/((1+β)(2+β))·V(h)·(−cos α)/h (arxiv 1306.2753, ур. 9), предельный луч — радиус R = c/g; граница тени
##    x_s = √(2R)·(√h_ист + √h_сл) (лучи-дуги, касающиеся земли). Глубже — первая мода ряда вычетов (жёсткая земля):
##    спад 8,686·0,882·(k/(2R²))^(1/3) дБ/м (0,882 = |a₁′|·sin 60°, a₁′ — первый корень Ai′), не больше
##    shadow_cap_db — турбулентность рассеивает звук в тень, замеры дают 20–30 дБ (Wiener & Keast 1959, Delany).
##    По ветру и поперёк — 0 (ISO 9613-2 считает по ветру опорным случаем).
##  * температура (21.11): класс устойчивости Пасквилла из погоды — ветер (м/с, считается на 10 м), высота солнца и
##    облачность (Pasquill 1961 по NOAA READY: днём — сила инсоляции, ночью — облачность больше / не больше 4/8;
##    инсоляция по высоте солнца > 60° / 35–60° / 15–35° и облачности ≤ 4/8 или 5/8–7/8; сплошная облачность — D);
##    градиент температуры класса (°C на 100 м, середина диапазона: A < −1,9 → −2,0, B −1,8, C −1,6, D −1,0, E +0,5,
##    F 1,5…4,0 → +2,75, G ≥ 4 → +4,0; промежуточные A–B и т. п. — среднее) → dc/dz = (dc/dT)·dT/dz (dc/dT ≈ 0,6 м/с/K).
##    Складывается с ветровым градиентом: тень, если скорость звука падает с высотой. Солнце ниже 15° днём — «слабая»
##    инсоляция, ниже горизонта — ночь (допущения: таблица ниже 15° не задаёт, ночь у Пасквилла — от часа до заката до
##    часа после восхода).
## Потери по октавам 63 Гц … 8 кГц сводятся к громкости, срезу ФНЧ голоса (lowpass_cutoff_hz патча движка AU1,
## 12 дБ/окт) и одной полосе-провалу (peak_eq_* патча AU1b — провал земли 125 Гц … 1 кГц): подбор наименьших
## квадратов по 125 Гц … 8 кГц. На движке без AU1 — только громкость, без AU1b — без провала.
##  * препятствия-геометрия (21.11, X1 — то, что в xrSound было окклюзией net209: ФНЧ 700 Гц и −6 дБ за стеной;
##    здесь — та же ISO 9613-2, 7.4): луч физики слушатель → источник; тела рельефа (TerraCollider) пропускаются — их
##    считает экран рельефом выше. Попавшие тела — один экран: их коробки (формы столкновений) в осях пути — вдоль,
##    вбок, вверх. Пути: через верх и в обход слева и справа (боковая дифракция, 7.4: Kmet = 1, Agr остаётся). Толщина
##    вдоль пути e > 0 — двойная дифракция: C3 = (1 + (5λ/e)²) / (1/3 + (5λ/e)²), Dz до 25 дБ (иначе C3 = 1, до 20).
##    Условие 7.4 — ширина поперёк пути больше λ: на октавах, где препятствие уже λ, экрана нет (столб глушит только
##    высокие). Сквозь препятствие — только если у тела задана поверхностная масса (метаданные «terra_snd_mass»,
##    кг/м²): закон массы R = 20·lg(m·f) − 47 дБ (падение со всех сторон). Пути складываются по энергии (допущение:
##    стандарт для одного экрана берёт путь через верх, боковые — отдельно).
## Своя громкость источника — метаданные «terra_path_base_db» (при первой встрече — его volume_db).
## Внимание: штатная полка ВЧ Godot (attenuation_filter_db, по умолчанию −24 дБ) углубляется, когда узел снижает
## volume_db (она идёт от громкости, не от расстояния) — у источников этой группы её лучше выключить (0), воздух
## считает AU1 (air_absorption).

const GROUP := &"terra_sound_path"
const OCT := [63.0, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0]
const FOL_SHORT := [0.0, 0.0, 1.0, 1.0, 1.0, 1.0, 2.0, 3.0]                ## дБ при 10 ≤ df ≤ 20 м (ISO 9613-2, табл. A.1)
const FOL_PER_M := [0.02, 0.03, 0.04, 0.05, 0.06, 0.08, 0.09, 0.12]       ## дБ/м при 20 ≤ df ≤ 200 м (там же)
const CURVE_R := 5000.0                                                    ## радиус луча для df (там же)
const DZ_MAX := 20.0                                                       ## предел Dz для одного ребра (7.4)
const LP_STAGES := 2                                                       ## как AudioAir::LOWPASS_STAGES
const GAIN_MIN := -6.0                                                     ## над твёрдой землёй Agr до −6 дБ (As, Ar по −1,5, Am до −3)
const AIRY_IM := 0.8823                                                    ## |a₁′|·sin 60° = 1.0188·0.8660

@export var terrain: Node                  ## TerraTerrain (height_local)
@export var weather: Node                  ## TerraWeather: local_fog → покрытие кронами
@export var update_interval := 0.1         ## с, на источник
@export var max_per_frame := 8
@export var smooth_time := 0.25            ## с — сглаживание громкости и среза (движение не щёлкает)
@export var canopy_top := 20.0             ## м над землёй — верх крон для df (карта полога высоты не знает; настройка)
@export var dense_cover := 0.5             ## покрытие, с которого полог считается сплошным («закрывает вид»)
@export var step_m := 2.0                  ## шаг луча, м (не больше 96 точек)
@export var rain_fx: Node                  ## TerraRain: ветер у земли с порывами (иначе — ветер погоды)
@export var wind_ref_h := 10.0             ## м — высота, к которой относится ветер погоды (принято 10 м; допущение)
@export var wind_beta := 0.143             ## показатель степенного профиля ветра (≈1/7 — ровная открытая местность)
@export var shadow_cap_db := 25.0          ## предел потерь в зоне тени (замеры: 20–30 дБ)
@export var use_stability := true          ## температурная рефракция по классу устойчивости погоды
@export_range(0.0, 1.0) var ground_g := 1.0 ## G суши (ISO 9613-2): 1 — грунт, трава; 0 — камень, асфальт
@export var puddles: Node                  ## TerraPuddles — лужи как твёрдая поверхность (G = 0)
@export var occlusion := true              ## препятствия-геометрия по физике (X1)
@export_flags_3d_physics var occlusion_mask := 0xFFFFFFFF

var _queue: Array = []
var _qi := 0
var _has_lp := false
var _has_eq := false


func _ready() -> void:
	var p := AudioStreamPlayer3D.new()
	_has_lp = "lowpass_cutoff_hz" in p
	_has_eq = "peak_eq_db" in p
	p.free()


func _process(dt: float) -> void:
	if Engine.is_editor_hint():
		return
	var cam := get_viewport().get_camera_3d() if get_viewport() else null
	if cam == null:
		return
	var lst := cam.global_position
	var l3 := get_viewport().get_audio_listener_3d()
	if l3 != null:
		lst = l3.global_position
	if _qi >= _queue.size():
		_queue = get_tree().get_nodes_in_group(GROUP)
		_qi = 0
	var now := Time.get_ticks_msec() * 0.001
	var n := 0
	while _qi < _queue.size() and n < max_per_frame:
		var s = _queue[_qi]
		_qi += 1
		if not (s is AudioStreamPlayer3D) or not is_instance_valid(s) or not s.is_inside_tree():
			continue
		if now - float(s.get_meta("terra_path_t", -1e9)) < update_interval:
			continue
		s.set_meta("terra_path_t", now)
		n += 1
		var r := path_loss(s.global_position, lst, _height_fn(), _cover_fn(), _speed(), canopy_top, step_m,
			_wind(), wind_beta, wind_ref_h, shadow_cap_db, ground_g, _g_fn(), _temp_dcdz())
		if occlusion:
			add_obstacles(r, s.global_position, lst)
		s.set_meta("terra_path", r)
		_apply(s, r, dt)
	# сглаживание — каждый кадр у всех
	var k := 1.0 - exp(-dt / maxf(smooth_time, 1e-3))
	for s in get_tree().get_nodes_in_group(GROUP):
		if s is AudioStreamPlayer3D and s.has_meta("terra_path_want"):
			var w: Vector2 = s.get_meta("terra_path_want")           # x — ослабление дБ, y — log2 среза (0 — выкл.)
			var cur: Vector2 = s.get_meta("terra_path_cur", w)
			cur = cur.lerp(w, k)
			s.set_meta("terra_path_cur", cur)
			s.volume_db = float(s.get_meta("terra_path_base_db")) - cur.x
			if _has_lp:
				s.set("lowpass_cutoff_hz", pow(2.0, cur.y) if cur.y > 0.0 and cur.y < 14.3 else 0.0)
			if _has_eq and s.has_meta("terra_path_want_eq"):
				var we: Vector3 = s.get_meta("terra_path_want_eq")    # x — log2 частоты, y — дБ, z — Q
				var ce: Vector3 = s.get_meta("terra_path_cur_eq", Vector3(we.x, 0.0, we.z))
				ce = ce.lerp(we, k)
				s.set_meta("terra_path_cur_eq", ce)
				s.set("peak_eq_hz", pow(2.0, ce.x))
				s.set("peak_eq_db", ce.y)
				s.set("peak_eq_q", ce.z)


func _apply(s: AudioStreamPlayer3D, r: Dictionary, _dt: float) -> void:
	if not s.has_meta("terra_path_base_db"):
		s.set_meta("terra_path_base_db", s.volume_db)
	var f: Dictionary = fit_voice(r["bands"], _has_lp, _has_eq)
	var lc := log(float(f["cutoff"])) / log(2.0) if float(f["cutoff"]) > 0.0 else 14.4    # 14.4 ≈ 21.6 кГц — выкл.
	s.set_meta("terra_path_want", Vector2(float(f["gain_db"]), lc))
	if _has_eq:
		var cur_eq: Vector3 = s.get_meta("terra_path_want_eq", Vector3(log(500.0) / log(2.0), 0.0, 1.4))
		# без провала частоту и Q не трогаем — глубина уйдёт в 0 плавно
		var hz := float(f["peak_hz"]) if float(f["peak_db"]) < 0.0 else pow(2.0, cur_eq.x)
		var q := float(f["peak_q"]) if float(f["peak_db"]) < 0.0 else cur_eq.z
		s.set_meta("terra_path_want_eq", Vector3(log(hz) / log(2.0), float(f["peak_db"]), q))


func _speed() -> float:
	return float(AudioServer.call("get_speed_of_sound")) if AudioServer.has_method("get_speed_of_sound") else 343.2


## Ветер у земли, куда дует, м/с (y = 0).
func _wind() -> Vector3:
	if rain_fx != null and is_instance_valid(rain_fx) and "wind" in rain_fx:
		return rain_fx.get("wind") as Vector3
	var st = weather.get("state") if weather != null else null
	if st is Dictionary and st.has("wind"):
		var to := deg_to_rad(float(st.get("wind_dir", 0.0)) + 180.0)
		return Vector3(sin(to), 0.0, -cos(to)) * float(st["wind"])
	return Vector3.ZERO


## G поверхности в точке сцены: 0 — вода или лужа, иначе ground_g.
func _g_fn() -> Callable:
	var tr := terrain
	var pd := puddles
	var g_land := ground_g
	if tr == null or not tr.has_method("water_level_at"):
		return Callable()
	return func(x: float, z: float, ground: float) -> float:
		var org = tr.get("origin")
		var wl: float
		if org != null:
			wl = float(tr.call("water_level_at", org.call("world_x", x), org.call("world_z", z))) - float(org.get("origin_y"))
		else:
			wl = float(tr.call("water_level_at", x, z))
		if not is_nan(wl) and wl > ground + 0.02:
			return 0.0
		if pd != null and is_instance_valid(pd) and pd.has_method("water_at"):
			if not (pd.call("water_at", Vector3(x, ground, z)) as Dictionary).is_empty():
				return 0.0
		return g_land


## Класс устойчивости Пасквилла (A…G, промежуточные «A-B» и т. п.) по ветру 10 м, высоте солнца, облачности 0…1.
static func stability_class(wind: float, sun_elev: float, cover: float) -> String:
	var wi := 0 if wind < 2.0 else (1 if wind < 3.0 else (2 if wind < 5.0 else (3 if wind < 6.0 else 4)))
	if cover >= 0.999:
		return "D"                                     # сплошная облачность днём и ночью
	if sun_elev <= 0.0:
		var many := cover > 0.5
		return (["E", "E", "D", "D", "D"] if many else ["F", "F", "E", "D", "D"])[wi]
	var ins := 2                                       # 0 сильная, 1 умеренная, 2 слабая
	if cover <= 0.5:
		ins = 0 if sun_elev > 60.0 else (1 if sun_elev > 35.0 else 2)
	else:
		ins = 1 if sun_elev > 60.0 else 2
	var tab := [["A", "A-B", "B"], ["A-B", "B", "C"], ["B", "B-C", "C"], ["C", "C-D", "D"], ["C", "D", "D"]]
	return tab[wi][ins]


## Градиент температуры класса, К/м (середина диапазона; составной — среднее).
static func class_dtdz(cls: String) -> float:
	var mid := {"A": -2.0, "B": -1.8, "C": -1.6, "D": -1.0, "E": 0.5, "F": 2.75, "G": 4.0}
	var sum := 0.0
	var n := 0
	for part in cls.split("-"):
		if mid.has(part):
			sum += float(mid[part])
			n += 1
	return (sum / n if n > 0 else -1.0) / 100.0


var last_class := ""
var stability_override := ""               ## класс вручную (стенды): "" — из погоды

## dc/dz от температуры по погоде, с⁻¹ (> 0 — скорость звука растёт с высотой, звук прижимается).
func _temp_dcdz() -> float:
	if not use_stability:
		return 0.0
	var st = weather.get("state") if weather != null else null
	if not (st is Dictionary):
		st = {}
	if stability_override == "" and st.is_empty():
		return 0.0
	var cls := stability_override if stability_override != "" else \
		stability_class(float(st.get("wind", 0.0)), float(st.get("sun_elev", 30.0)), float(st.get("cover", 0.0)))
	last_class = cls
	var t := float(st.get("temp", 15.0))
	var dcdt := 331.3 / (2.0 * 273.15 * sqrt(maxf(1.0 + t / 273.15, 0.1)))
	return dcdt * class_dtdz(cls)


func _height_fn() -> Callable:
	if terrain != null and terrain.has_method("height_local"):
		return func(x: float, z: float) -> float: return float(terrain.call("height_local", x, z))
	return Callable()


func _cover_fn() -> Callable:
	var lf = weather.get("local_fog") if weather != null and "local_fog" in weather else null
	if lf != null and is_instance_valid(lf) and lf.has_method("_cov"):
		var dc := dense_cover
		return func(x: float, z: float) -> float: return 1.0 if float(lf.call("_cov", x, z)) >= dc else 0.0
	return Callable()


## Потери на пути src → lst по октавам OCT, дБ. height: (x, z) → высота земли (NAN — нет); cover: (x, z) → 1 полог / 0.
## Возвращает {"bands": [8 дБ], "dz": [8 дБ], "fol": [8 дБ], "z": м, "df": м, "top": Vector3, "d": м}.
static func path_loss(src: Vector3, lst: Vector3, height: Callable, cover: Callable, c: float,
		canopy_top_m := 20.0, step := 2.0, wind := Vector3.ZERO, beta := 0.143, ref_h := 10.0, cap := 25.0,
		g_ground := 1.0, g_fn := Callable(), dcdz_temp := 0.0) -> Dictionary:
	var d := src.distance_to(lst)
	var out := {"bands": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], "dz": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
		"fol": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], "sh": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
		"gr": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], "hump": 0.0,
		"z": 0.0, "df": 0.0, "top": Vector3.INF, "d": d, "xs": INF, "wind_up": 0.0}
	if d < 2.0 or not height.is_valid():
		return out
	var n := clampi(int(d / maxf(step, 0.5)), 8, 96)
	var best_e := -INF
	var best_p := Vector3.INF
	var g_lst := float(height.call(lst.x, lst.z))
	var g_src := float(height.call(src.x, src.z))
	var hump := 0.0                        # выступ рельефа над прямой между землёй под концами, м
	var hs := maxf(src.y - (g_src if not is_nan(g_src) else src.y - 1.0), 0.1)
	var hr := maxf(lst.y - (g_lst if not is_nan(g_lst) else lst.y - 1.7), 0.1)
	var greg := [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO]   # G источника / середины / слушателя: (сумма, точек)
	var df := 0.0
	var seg := d / float(n)
	for i in range(1, n):
		var t := float(i) / float(n)
		var p := lst.lerp(src, t)
		# у самих концов земля под источником и слушателем — не препятствие
		if t * d < 1.0 or (1.0 - t) * d < 1.0:
			continue
		var g := float(height.call(p.x, p.z))
		if is_nan(g):
			continue
		var e := g - p.y
		if g_fn.is_valid():
			var gv := float(g_fn.call(p.x, p.z, g))
			var from_src := (1.0 - t) * d
			var from_lst := t * d
			if from_src <= 30.0 * hs:
				greg[0] += Vector2(gv, 1.0)
			if from_lst <= 30.0 * hr:
				greg[2] += Vector2(gv, 1.0)
			if from_src > 30.0 * hs and from_lst > 30.0 * hr:
				greg[1] += Vector2(gv, 1.0)
		if not is_nan(g_lst) and not is_nan(g_src):
			hump = maxf(hump, g - lerpf(g_lst, g_src, t))
		if e > best_e:
			best_e = e
			best_p = Vector3(p.x, g, p.z)
		if cover.is_valid():
			var sag := (t * d) * ((1.0 - t) * d) / (2.0 * CURVE_R)    # луч, изогнутый вниз: ниже прямой на sag
			var hy := p.y - sag - g
			if hy < canopy_top_m and hy > -1.0 and float(cover.call(p.x, p.z)) > 0.5:
				df += seg
	# земля: G областей (нет точек — g_ground)
	var dp := Vector2(lst.x - src.x, lst.z - src.z).length()
	var gg := []
	for v in greg:
		gg.append((v as Vector2).x / (v as Vector2).y if (v as Vector2).y > 0.0 else g_ground)
	out["g"] = gg
	out["gr"] = ground_agr(hs, hr, dp, gg[0], gg[1], gg[2])
	out["hump"] = hump
	# экран рельефом: Abar = Dz − Agr ≥ 0
	if best_p != Vector3.INF:
		var dss := src.distance_to(best_p)
		var dsr := best_p.distance_to(lst)
		var z := (dss + dsr - d) * (1.0 if best_e > 0.0 else -1.0)
		out["z"] = z
		out["top"] = best_p
		out["top_e"] = best_e          # насколько вершина выше луча, м (< 0 — ниже)
		var kmet := exp(-sqrt(dss * dsr * d / (2.0 * z)) / 2000.0) if z > 0.0 else 1.0
		for k in OCT.size():
			var lam := c / float(OCT[k])
			var arg := 3.0 + (20.0 / lam) * z * kmet
			var dz := clampf(10.0 * log(arg) / log(10.0), 0.0, DZ_MAX) if arg > 1.0 else 0.0
			out["dz"][k] = maxf(dz - float(out["gr"][k]), 0.0) * smoothstep(0.0, 1.0, hump)
	# зона тени против ветра
	var hor := Vector3(lst.x - src.x, 0.0, lst.z - src.z)
	var x := hor.length()
	var wh := Vector3(wind.x, 0.0, wind.z)
	var up := -wh.dot(hor / x) if x > 1e-3 else 0.0            # > 0: звук идёт против ветра
	out["wind_up"] = up
	# градиент «падения» скорости звука с высотой: ветер против звука + температура (dc/dz < 0 — падает)
	var gr := (6.0 * beta / ((1.0 + beta) * (2.0 + beta)) * up / ref_h if ref_h > 0.0 else 0.0) - dcdz_temp
	out["g_wind"] = gr + dcdz_temp
	out["g_temp"] = -dcdz_temp
	if gr > 1e-4:
		var rr := c / gr
		var xs := sqrt(2.0 * rr) * (sqrt(hs) + sqrt(hr))
		out["xs"] = xs
		if x > xs:
			for k in OCT.size():
				var kw := TAU * float(OCT[k]) / c
				var rate := 8.686 * AIRY_IM * pow(kw / (2.0 * rr * rr), 1.0 / 3.0)     # дБ/м
				out["sh"][k] = minf(rate * (x - xs), cap)
	# листва
	out["df"] = df
	for k in OCT.size():
		var fol := 0.0
		if df >= 20.0:
			fol = float(FOL_PER_M[k]) * minf(df, 200.0)
		elif df >= 10.0:
			fol = float(FOL_SHORT[k])
		out["fol"][k] = fol
		out["bands"][k] = float(out["gr"][k]) + float(out["dz"][k]) + fol + float(out["sh"][k])
	return out


## ISO 9613-2, 7.3.1, таблица 3: Agr = As + Ar + Am по октавам 63 Гц … 8 кГц, дБ (может быть < 0 — над твёрдой землёй).
## G источника, середины, слушателя (gm, gr < 0 — как gs).
static func ground_agr(hs: float, hr: float, dp: float, g: float, gm := -1.0, gr := -1.0) -> Array:
	if gm < 0.0:
		gm = g
	if gr < 0.0:
		gr = g
	var e50 := 1.0 - exp(-dp / 50.0)
	var q := 0.0 if dp <= 30.0 * (hs + hr) else 1.0 - 30.0 * (hs + hr) / dp
	var am := [-3.0 * q]
	for k in range(1, 8):
		am.append(-3.0 * q * (1.0 - gm))
	var out := []
	for k in OCT.size():
		out.append(_agr_end(k, hs, dp, e50, g) + _agr_end(k, hr, dp, e50, gr) + float(am[k]))
	return out


static func _agr_end(k: int, h: float, dp: float, e50: float, g: float) -> float:
	match k:
		0:
			return -1.5
		1:
			var a := 1.5 + 3.0 * exp(-0.12 * (h - 5.0) * (h - 5.0)) * e50 + 5.7 * exp(-0.09 * h * h) * (1.0 - exp(-2.8e-6 * dp * dp))
			return -1.5 + g * a
		2:
			return -1.5 + g * (1.5 + 8.6 * exp(-0.09 * h * h) * e50)
		3:
			return -1.5 + g * (1.5 + 14.0 * exp(-0.46 * h * h) * e50)
		4:
			return -1.5 + g * (1.5 + 5.0 * exp(-0.9 * h * h) * e50)
		_:
			return -1.5 * (1.0 - g)


## Сведение потерь по октавам к голосу: ослабление gain_db (может быть < 0 — над твёрдой землёй громче), срез ФНЧ
## cutoff (0 — без ФНЧ) и провал peak_hz / peak_db (≤ 0) / peak_q — наименьшие квадраты по 125 Гц … 8 кГц, по очереди
## (ослабление и ФНЧ при текущем провале, провал по остатку), 3 прохода. Без ФНЧ — ослабление по 125 Гц … 2 кГц.
static func fit_voice(bands: Array, with_lp := true, with_eq := false) -> Dictionary:
	var out := {"gain_db": 0.0, "cutoff": 0.0, "rms": 0.0, "peak_hz": 500.0, "peak_db": 0.0, "peak_q": 1.4}
	if not with_lp:
		var sum := 0.0
		for k in range(1, 6):
			sum += float(bands[k])
		out["gain_db"] = maxf(sum / 5.0, GAIN_MIN)
		return out
	var pk := [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]      # потери провала по октавам (≥ 0)
	for it in (3 if with_eq else 1):
		var rest := []
		for k in OCT.size():
			rest.append(float(bands[k]) - float(pk[k]))
		var lpf: Dictionary = _fit_lp(rest)
		out["gain_db"] = lpf["gain_db"]
		out["cutoff"] = lpf["cutoff"]
		if not with_eq:
			out["rms"] = lpf["rms"]
			break
		# остаток после ослабления и ФНЧ — провал: частота 125 Гц … 2 кГц, Q 0.7 / 1.4 / 2.8, глубина — МНК по форме
		var res := []
		for k in OCT.size():
			res.append(float(bands[k]) - float(lpf["gain_db"]) - _lp_db(float(lpf["cutoff"]), float(OCT[k])))
		var best := [INF, 0.0, 500.0, 1.4, null]
		for fi in range(1, 6):
			for q in [0.7, 1.4, 2.8]:
				var shp := []
				var num := 0.0
				var den := 0.0
				for k in range(1, 8):
					var sv := -peak_db(float(OCT[fi]), -12.0, q, float(OCT[k])) / 12.0
					shp.append(sv)
					num += float(res[k]) * sv
					den += sv * sv
				var depth := clampf(num / den, 0.0, 30.0) if den > 0.0 else 0.0
				var e := 0.0
				for k in range(1, 8):
					e += pow(float(res[k]) - depth * float(shp[k - 1]), 2.0)
				if e < float(best[0]):
					best = [e, depth, float(OCT[fi]), q, null]
		var depth: float = best[1]
		if depth < 1.0:
			depth = 0.0
		out["peak_db"] = -depth
		out["peak_hz"] = best[2]
		out["peak_q"] = best[3]
		for k in OCT.size():
			pk[k] = -peak_db(float(best[2]), -depth, float(best[3]), float(OCT[k])) if depth > 0.0 else 0.0
	# итоговая ошибка
	var e2 := 0.0
	for k in range(1, 8):
		var m := float(out["gain_db"]) + _lp_db(float(out["cutoff"]), float(OCT[k])) + float(pk[k])
		e2 += pow(m - float(bands[k]), 2.0)
	out["rms"] = sqrt(e2 / 7.0)
	return out


static func _lp_db(fc: float, f: float) -> float:
	if fc <= 0.0:
		return 0.0
	return 10.0 * LP_STAGES * log(1.0 + (f / fc) * (f / fc)) / log(10.0)


## Полоса-провал (как AudioAir::peak_db движка, Audio EQ Cookbook) на частоте f, дБ.
static func peak_db(f0: float, gain_db: float, q: float, f: float, rate := 48000.0) -> float:
	if f0 <= 20.0 or absf(gain_db) < 0.05:
		return 0.0
	var A := pow(10.0, gain_db / 40.0)
	var w0 := TAU * f0 / rate
	var alpha := sin(w0) / (2.0 * maxf(q, 0.1))
	var c := cos(w0)
	var a0 := 1.0 + alpha / A
	var b0 := (1.0 + alpha * A) / a0
	var b1 := -2.0 * c / a0
	var b2 := (1.0 - alpha * A) / a0
	var a1 := -2.0 * c / a0
	var a2 := (1.0 - alpha / A) / a0
	var w := TAU * f / rate
	var nr := b0 + b1 * cos(w) + b2 * cos(2.0 * w)
	var ni := -(b1 * sin(w) + b2 * sin(2.0 * w))
	var dr := 1.0 + a1 * cos(w) + a2 * cos(2.0 * w)
	var di := -(a1 * sin(w) + a2 * sin(2.0 * w))
	return 10.0 * log((nr * nr + ni * ni) / (dr * dr + di * di)) / log(10.0)


## Ослабление и ФНЧ (прежний подбор): золотое сечение по срезу.
static func _fit_lp(bands: Array) -> Dictionary:
	var sum := 0.0
	for k in range(1, 6):
		sum += float(bands[k])
	var spread := float(bands[7]) - float(bands[1])
	if spread < 0.5:
		return {"gain_db": maxf(sum / 5.0, GAIN_MIN), "cutoff": 0.0, "rms": 0.0}
	var lo := log(150.0)
	var hi := log(20000.0)
	var g := 0.6180339887498949
	var a := hi - g * (hi - lo)
	var b := lo + g * (hi - lo)
	var ea: float = _fit_err(bands, exp(a))[0]
	var eb: float = _fit_err(bands, exp(b))[0]
	for it in 28:
		if ea < eb:
			hi = b
			b = a
			eb = ea
			a = hi - g * (hi - lo)
			ea = _fit_err(bands, exp(a))[0]
		else:
			lo = a
			a = b
			ea = eb
			b = lo + g * (hi - lo)
			eb = _fit_err(bands, exp(b))[0]
	var fc := exp(0.5 * (lo + hi))
	var r: Array = _fit_err(bands, fc)
	return {"gain_db": r[1], "cutoff": fc, "rms": r[0]}


static func _fit_err(bands: Array, fc: float) -> Array:
	var res := []
	var mean := 0.0
	for k in range(1, 8):
		var f := float(OCT[k])
		var lp := 10.0 * LP_STAGES * log(1.0 + (f / fc) * (f / fc)) / log(10.0)
		res.append(float(bands[k]) - lp)
		mean += float(bands[k]) - lp
	mean = maxf(mean / 7.0, GAIN_MIN)
	var e := 0.0
	for k in range(1, 8):
		var f := float(OCT[k])
		var lp := 10.0 * LP_STAGES * log(1.0 + (f / fc) * (f / fc)) / log(10.0)
		e += pow(mean + lp - float(bands[k]), 2.0)
	return [sqrt(e / 7.0), mean]


# --- X1: препятствия-геометрия (ISO 9613-2, 7.4) ---

## Прибавить к r["bands"] экран препятствий-геометрии на пути src → lst; r["ob"] — по октавам, r["ob_info"] — что
## нашлось. Нужен r["gr"] (Agr) из path_loss.
func add_obstacles(r: Dictionary, src: Vector3, lst: Vector3) -> void:
	var ob := obstacle_loss(src, lst, r.get("gr", []) as Array)
	r["ob"] = ob["bands"]
	r["ob_info"] = ob
	for k in OCT.size():
		r["bands"][k] = float(r["bands"][k]) + float(ob["bands"][k])


func _space() -> PhysicsDirectSpaceState3D:
	var vp := get_viewport()
	if vp == null:
		return null
	var w := vp.find_world_3d()
	return w.direct_space_state if w != null else null


static func _is_terrain_body(o: Object) -> bool:
	if o == null or not (o is Node):
		return false
	var p := (o as Node).get_parent()
	if p == null or p.get_script() == null:
		return false
	return str((p.get_script() as Script).resource_path).ends_with("terra_collider.gd")


## Препятствия на прямой lst → src (без рельефа), до 4: части {"o", "pts" — углы в мире, "meta" — у кого метаданные
## звука, "name"}.
func _blockers(src: Vector3, lst: Vector3) -> Array:
	var sp := _space()
	var out: Array = []
	if sp == null:
		return out
	var ex: Array[RID] = []
	var from := lst
	var dir := (src - lst).normalized()
	for i in 16:
		var q := PhysicsRayQueryParameters3D.create(from, src, occlusion_mask, ex)
		q.hit_from_inside = false
		var h := sp.intersect_ray(q)
		if h.is_empty():
			break
		var o: Object = h["collider"]
		if _is_terrain_body(o) or o is CharacterBody3D:
			ex.append(h["rid"])
			continue                                   # рельеф считает экран рельефом; игрок и персонажи — не стены
		var part := hit_part(h)
		if is_flora_body(o):
			from = (h["position"] as Vector3) + dir * 0.05      # клетка флоры — одно тело: дальше по лучу, не исключая
			if part.is_empty():
				continue
		else:
			ex.append(h["rid"])
		out.append(part)
		if out.size() >= 4:
			break
	return out


## 22.11: тело клетки деревьев флоры (TerraFloraTrees: одно StaticBody3D на клетку, формы — стволы, валежник, валуны,
## пни).
static func is_flora_body(o: Object) -> bool:
	if not (o is Node):
		return false
	var p := (o as Node).get_parent()
	return p != null and p.get_script() != null and str((p.get_script() as Script).resource_path).ends_with("terra_flora_trees.gd")


## 22.11: часть тела, в которую попал луч: у клетки флоры — одна форма (стволы и валежник — {}: не стены и не
## отражатели, их считают лес и листва; валун и пень — своя форма с метаданными CollisionShape3D), иначе — всё тело.
static func hit_part(h: Dictionary) -> Dictionary:
	var o: Object = h["collider"]
	if is_flora_body(o) and o is CollisionObject3D:
		var co := o as CollisionObject3D
		var owner_id := co.shape_find_owner(int(h.get("shape", 0)))
		var cs = co.shape_owner_get_owner(owner_id)
		var kind := str((cs as Object).get_meta(&"terra_snd_kind", "trunk")) if cs != null else "trunk"
		if kind == "trunk" or kind == "log":
			return {}
		var pts := PackedVector3Array()
		var tr: Transform3D = co.global_transform * co.shape_owner_get_transform(owner_id)
		for si in co.shape_owner_get_shape_count(owner_id):
			var sh: Shape3D = co.shape_owner_get_shape(owner_id, si)
			if sh != null:
				var bb := sh.get_debug_mesh().get_aabb()
				for c in 8:
					pts.append(tr * bb.get_endpoint(c))
		return {"o": o, "pts": pts, "meta": cs, "name": ("валун" if kind == "rock" else "пень")}
	return {"o": o, "pts": _body_corners(o), "meta": o, "name": str((o as Node).name) if o is Node else "?"}


## Углы форм столкновений тела в мире.
static func _body_corners(o: Object) -> PackedVector3Array:
	var pts := PackedVector3Array()
	if not (o is CollisionObject3D):
		return pts
	var co := o as CollisionObject3D
	for owner_id in co.get_shape_owners():
		var tr: Transform3D = co.global_transform * co.shape_owner_get_transform(owner_id)
		for si in co.shape_owner_get_shape_count(owner_id):
			var sh: Shape3D = co.shape_owner_get_shape(owner_id, si)
			if sh == null:
				continue
			var bb := sh.get_debug_mesh().get_aabb()
			for c in 8:
				pts.append(tr * bb.get_endpoint(c))
	return pts


## Потери на препятствиях-геометрии, дБ по октавам OCT, сверх Agr. gr — Agr по октавам (пусто — 0).
func obstacle_loss(src: Vector3, lst: Vector3, gr: Array) -> Dictionary:
	var res := {"bands": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], "n": 0}
	var bl := _blockers(src, lst)
	if bl.is_empty():
		return res
	var pts := PackedVector3Array()
	var mass := INF                                    # сквозь — по самому лёгкому; хоть одно без массы — непроницаемо
	var names := PackedStringArray()
	for part in bl:
		pts.append_array(part["pts"])
		names.append(str(part["name"]))
		var m := float((part["meta"] as Object).get_meta("terra_snd_mass", 0.0))
		if m <= 0.0 or mass == 0.0:
			mass = 0.0
		else:
			mass = minf(mass, m)
	if is_inf(mass):
		mass = 0.0
	res["n"] = bl.size()
	res["names"] = ", ".join(names)
	if pts.is_empty():
		return res
	return _obstacle_paths(src, lst, pts, gr, _speed(), mass, res)


## Чистый расчёт (стенд и тесты): углы препятствия pts, Agr gr, скорость звука c, масса кг/м² (0 — непроницаемо).
static func _obstacle_paths(src: Vector3, lst: Vector3, pts: PackedVector3Array, gr: Array, c: float, mass: float,
		res: Dictionary) -> Dictionary:
	var d := src.distance_to(lst)
	var u := Vector3(src.x - lst.x, 0.0, src.z - lst.z)
	if u.length() < 1e-3:
		return res
	u = u.normalized()
	var side := Vector3.UP.cross(u).normalized()
	# в осях пути: a — вдоль от слушателя, b — вбок, y — высота над прямой лучом
	var a0 := INF
	var a1 := -INF
	var b0 := INF
	var b1 := -INF
	var top := -INF
	var dh := Vector3(src.x - lst.x, 0.0, src.z - lst.z).length()
	for p in pts:
		var v := p - lst
		var a := v.dot(u)
		var t := clampf(a / maxf(dh, 1e-3), 0.0, 1.0)
		var ly := lerpf(lst.y, src.y, t)
		a0 = minf(a0, a)
		a1 = maxf(a1, a)
		b0 = minf(b0, v.dot(side))
		b1 = maxf(b1, v.dot(side))
		top = maxf(top, p.y - ly)
	a0 = clampf(a0, 0.0, dh)
	a1 = clampf(a1, 0.0, dh)
	var e := a1 - a0                                   # толщина вдоль пути
	var width := b1 - b0
	res["e"] = e
	res["width"] = width
	res["top"] = top
	res["side"] = [b0, b1]
	# рёбра: ближнее к слушателю (a0) и ближнее к источнику (a1)
	var p_l0 := lst + u * a0
	var p_l1 := lst + u * a1
	var y0 := lerpf(lst.y, src.y, a0 / maxf(dh, 1e-3))
	var y1 := lerpf(lst.y, src.y, a1 / maxf(dh, 1e-3))
	var paths := []
	# через верх
	var t0 := Vector3(p_l0.x, y0 + top, p_l0.z)
	var t1 := Vector3(p_l1.x, y1 + top, p_l1.z)
	paths.append({"kind": "top", "z": lst.distance_to(t0) + t0.distance_to(t1) + t1.distance_to(src) - d, "lat": false})
	# в обход: слева и справа (на высоте луча)
	for bb in [b0, b1]:
		var s0 := Vector3(p_l0.x, y0, p_l0.z) + side * float(bb)
		var s1 := Vector3(p_l1.x, y1, p_l1.z) + side * float(bb)
		paths.append({"kind": "side", "z": lst.distance_to(s0) + s0.distance_to(s1) + s1.distance_to(src) - d, "lat": true})
	res["z"] = [float(paths[0]["z"]), float(paths[1]["z"]), float(paths[2]["z"])]
	var dss := lst.distance_to(t0)
	var dsr := t1.distance_to(src)
	for k in OCT.size():
		var f := float(OCT[k])
		var lam := c / f
		var agr := float(gr[k]) if k < gr.size() else 0.0
		if width <= lam:
			continue                                   # уже длины волны — не экран (7.4)
		var c3 := 1.0
		var cap := DZ_MAX
		if e > 0.01:
			var q := pow(5.0 * lam / e, 2.0)
			c3 = (1.0 + q) / (1.0 / 3.0 + q)
			cap = 25.0
		var en := 0.0
		for pth in paths:
			var z := float(pth["z"])
			var kmet := 1.0
			if not bool(pth["lat"]) and z > 0.0:
				kmet = exp(-sqrt(dss * dsr * d / (2.0 * z)) / 2000.0)
			var arg := 3.0 + (20.0 / lam) * c3 * z * kmet
			var dz := clampf(10.0 * log(arg) / log(10.0), 0.0, cap) if arg > 1.0 else 0.0
			var att := agr + (maxf(dz - agr, 0.0) if not bool(pth["lat"]) else dz)
			en += pow(10.0, -att / 10.0)
		if mass > 0.0:
			var tl := maxf(20.0 * log(mass * f) / log(10.0) - 47.0, 0.0)
			en += pow(10.0, -(agr + tl) / 10.0)
		res["bands"][k] = maxf(-10.0 * log(en) / log(10.0) - agr, 0.0)
	return res
