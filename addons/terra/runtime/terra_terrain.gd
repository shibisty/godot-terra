@tool
@icon("res://addons/terra/icon_terrain.svg")
class_name TerraTerrain
extends Node3D
## TS3: узел «рельеф Terra» для сцены — мир по пути world_path, подгрузка, рендер CDLOD, коллизия, плавающее
## начало. В редакторе — тот же рендер вокруг камеры редактора (кисти — панель Terra, когда узел выделен);
## в игре — вокруг текущей камеры (её корень добавляется в группу сдвига начала, если auto_shift_camera).
## Служебные узлы создаются при запуске и в сцену не сохраняются.
## Изменённый кистями мир сохраняется вместе со сценой (Ctrl+S — EditorPlugin._save_external_data) или save().

@export_dir var world_path := "res://worlds/synthetic":
	set(v):
		world_path = v
		if is_inside_tree():
			_reload()
@export var create_if_missing := true          ## нет мира — создать синтетический (генератор, зерно 7)
@export var stream_radius := 2
@export var show_lod := false:
	set(v):
		show_lod = v
		if renderer:
			renderer.show_lod = v
@export var collision_in_game := true
## TS6c+: параллакс (POM) по высоте тайлов материалов лаборатории ближе этого расстояния, м (0 — выкл.; глубина — "relief" рецепта).
@export_range(0.0, 20.0, 0.1) var parallax_distance := 5.0:
	set(v):
		parallax_distance = v
		if renderer:
			renderer.parallax_distance = v
## 15.11: затенение рассеянного света рельефом материала (щели, подножия камней), 0..1; нужен параллакс (parallax_distance).
@export_range(0.0, 1.0, 0.05) var parallax_ao := 0.0:
	set(v):
		parallax_ao = v
		if renderer != null:
			renderer.parallax_ao = v
## VP11: самозатенение параллакса от солнца 0..1 (0 — нет): щели материала темнеют с теневой стороны (на сборке
## Mariner — точно, через тень солнца E16; на стоковом Godot — приближение по доле солнца).
@export_range(0.0, 1.0, 0.05) var parallax_shadow := 0.0:
	set(v):
		parallax_shadow = v
		if renderer:
			renderer.parallax_shadow = v
## Кривизна планеты относительно Земли: 0 — плоско, 1 — Земля (R 6371 км), больше — меньше планета (100 — R 64 км).
## Дальнее уходит за горизонт и «вырастает» при приближении. Только вид (данные, коллизия, кисти — плоские).
@export_range(0.0, 10000.0, 0.01, "exp", "or_greater") var planet_curvature := 1.0:
	set(v):
		planet_curvature = maxf(0.0, v)
		if renderer:
			renderer.planet_radius = planet_radius()
		if proxy:
			proxy.planet_radius = planet_radius()
			proxy.clear()
## Заместитель рельефа только для лучей (TerraRtProxy, движок Mariner): RT-тени гор (E20b/E20d), DDGI (E12).
## Только в игре; включает стенд вместе с трассировкой.
@export var rt_proxy := false:
	set(v):
		rt_proxy = v
		_apply_rt_proxy()
@export var auto_shift_camera := true
@export var floating_origin_in_game := true
@export_group("Поверхности (TS6)")
## Библиотека типов поверхностей (id в control map = индекс). Пусто — встроенная (9 процедурных).
@export var surface_library: TerraSurfaceLibrary:
	set(v):
		if surface_library != null and surface_library != v:
			surface_library.retire()
		surface_library = v
		if v != null:
			v.retired = false
		if renderer:
			renderer.surfaces = v if v != null else TerraSurfaceLibrary.default_library()
## Влажность после дождя 0..1 (темнеет по пористости, блеск, лужи).
## Движок Mariner (G4): то же значение — в Environment.wetness (WETNESS в шейдерах): мокнет всё под открытым небом —
## рельеф, растения, BaseMaterial3D судна и построек; под укрытием сверху (G1) сухо (terra_weather_in.gdshaderinc).
@export_range(0.0, 1.0, 0.01) var wetness := 0.0:
	set(v):
		wetness = v
		if renderer:
			renderer.wetness = v
		_env_weather()
## 15.11: вода в низинах (лужи) 0..1: заполняет низины материала на ровном, зеркальная, с кругами от капель (погода копит
## её от ливней, уходит медленнее плёнки мокрости).
@export_range(0.0, 1.0, 0.01) var puddle := 0.0:
	set(v):
		puddle = v
		if renderer:
			renderer.puddle = v
## 15.11: лужи рисует шейдер рельефа (по высоте материала, мелкие, между камнями) — вместе с водой аддона (TerraPuddles) или вместо неё.
@export var puddle_shader := false:
	set(v):
		puddle_shader = v
		if renderer:
			renderer.puddle_shader = 1.0 if v else 0.0
## 15.11: карта влаги окрестности (TerraPuddles её строит: R сток, G вода аддона, B мокрый край, A ложбина) и её участок в осях
## рельефа (x0, z0, ширина, глубина): шейдерные лужи копятся там, где вода сходится, и не рисуются под водой аддона.
## 15.11: вода на земле по трём классам грунта (плотный, средний, пористый): Vector3(слой 0..1, возраст ч, цветение 0..1) —
## из модели погоды (TerraWeather); вода аддона (TerraPuddles) берёт класс по porosity_at.
var puddle_k: Array = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]


## Пористость грунта в точке _p = (x, z) (оси рельефа) 0..1: 0 — плотный (глина, скала: вода стоит), 1 — пористый (песок, пепел: уходит).
## Пока — среднее по поверхностям библиотеки (грунт Фудзи 2 — один материал); по зонам и материалу под лужей — с G-буфером
## класса поверхности (в очереди).
func porosity_at(_p: Vector2) -> float:
	var lib := surface_library
	if lib == null or lib.surfaces.is_empty():
		return 0.5
	var sum := 0.0
	for sf in lib.surfaces:
		sum += float(sf.porosity)
	return clampf(sum / lib.surfaces.size(), 0.0, 1.0)


var wet_map: Texture2D = null
var wet_map_rect := Vector4.ZERO


func set_wet_map(tex: Texture2D, rect: Vector4) -> void:
	wet_map = tex
	wet_map_rect = rect
	if renderer:
		renderer.wet_map = tex
		renderer.wet_map_rect = rect


## 15.11: сила дождя сейчас 0..1 (круги на лужах, струйки по наклону); после дождя спадает вместе со стеканием.
@export_range(0.0, 1.0, 0.01) var rain_rate := 0.0:
	set(v):
		rain_rate = v
		if renderer:
			renderer.rain_rate = v
## Снег-погода 0..1 — слоем поверх всех материалов (рельеф, деревья, дороги; TerraSnow): 0 — нет, 1 — сплошной покров
## (на крутом материал всё равно проступает). Снег из правил (снеговая линия), зон и задачи «снег» — сверх этого.
@export_range(0.0, 1.0, 0.01) var snow := 0.0:
	set(v):
		snow = v
		TerraSnow.set_weather(v, snow_wind)
		_env_weather()
## Ветер для снега, ° (рябь, заструги — поперёк).
@export_range(-180.0, 180.0, 1.0) var snow_wind := 0.0:
	set(v):
		snow_wind = v
		TerraSnow.set_weather(snow, v)
## Способ укладки снега (TerraSnow.STYLES): settled — осевший, fresh_calm — свежий в штиль (шапками), patchy — пятнами,
## wind — ветер (надувы в ложбинах), wet — мокрый, тает. Тонко — snow_tune (части способа поверх пресета).
@export_enum("settled", "fresh_calm", "patchy", "wind", "wet") var snow_style := "settled":
	set(v):
		snow_style = v
		TerraSnow.set_style(v, snow_tune)
## Свои значения частей способа поверх пресета (ключи TerraSnow.KEYS: h_dir, dust_w, edge, shed_deg, nmode, curv …).
@export var snow_tune := {}:
	set(v):
		snow_tune = v
		TerraSnow.set_style(snow_style, v)
@export_group("Переходы поверхностей")
## Смешивание в переходах: 0 — по высоте материала (камень из щелей почвы), 1 — линейно по весам (мягко),
## 2 — резко (сильнейший слой, без смешивания).
@export_enum("по высоте", "линейно", "резко") var blend_mode := 0:
	set(v):
		blend_mode = v
		_blend_push()
## Резкость смешивания по высоте (×вклад высоты материала и ×узость порога).
@export_range(0.25, 4.0, 0.05) var blend_contrast := 1.0:
	set(v):
		blend_contrast = v
		_blend_push()
## Рваность края шумом (0 — нет) и крупность шума, м.
@export_range(0.0, 1.0, 0.01) var blend_noise := 0.0:
	set(v):
		blend_noise = v
		_blend_push()
@export_range(0.05, 10.0, 0.05) var blend_noise_m := 0.8:
	set(v):
		blend_noise_m = v
		_blend_push()
## Широкие переходы (лес ↔ грязь) — рваные на метры (веса из смещённой шумом точки).
@export var blend_ragged := true:
	set(v):
		blend_ragged = v
		_blend_push()
@export_group("")
## Уровень воды, м (мокрый берег, песок «авто»). Очень низко — воды нет.
@export var water_level := -100000.0:
	set(v):
		water_level = v
		if renderer:
			renderer.water_level = v
		if fields:
			fields.set_params({"water_level": v})
## WT1 (вода): карта воды аддона «Вода» - местный уровень озёр, рек, луж по тайлам (мокрый берег и дно под водой в
## шейдере, зоны «берег» / «дно водоёма», места обитания растений); не сохраняется (ставит аддон: set_water_map).
var water_map_tile := Callable()      ## TerraTile -> PackedFloat32Array n×n (мир м, NaN - нет воды)
var water_map_key := Callable()       ## ключ тайла -> то же (зоны)
var water_map_point := Callable()     ## (x, z мира) -> уровень «с берегом» (NaN - воды рядом нет)
## 0 — цвета, 1 — текстуры, 2 — + анти-тайлинг и бипланар на склонах.
@export_range(0, 2) var material_quality := 2:
	set(v):
		material_quality = v
		if renderer:
			renderer.material_quality = v
@export_group("Ландшафт (TS6b)")
## Пресет ландшафта (addons/terra/presets/landscapes.json, свои — res://presets/), из которого сделаны набор зон и
## библиотека поверхностей. Применить — панель Terra → «Ландшафт» (или apply_landscape()).
@export var landscape := "temperate"
@export_group("Зоны и слои (TS6a)")
## Поверхности по правилам (зоны по полям признаков, стопка слоёв): «авто» в краске = правила.
@export var use_zones := true:
	set(v):
		use_zones = v
		_apply_zones()
## Набор зон и слоёв; пусто — встроенный (луг, лес, болото, скалы, высокогорье, берег, сухой склон).
@export var zone_set: TerraZoneSet:
	set(v):
		zone_set = v
		_apply_zones()
@export_group("Поля признаков (TS5)")
## Раскраска рельефа по полю признака (то же — панель Terra → «Поля признаков», там же инспектор значений).
@export_enum("Нет", "Уклон", "Экспозиция", "Кривизна", "Кривизна профильная", "Кривизна плановая", "Водосбор",
	"Влажность TWI", "Глубина низины", "До воды", "Инсоляция", "Температура", "Уровень воды во впадине",
	"Зоны (TS6a)", "Наносы и размыв (TS4)")
var debug_field := 0:
	set(v):
		debug_field = v
		_apply_debug_field()
## Уровень, на котором считаются поля (шаг 2^уровень м при шаге мира 1 м; окно раскраски — 3×3 тайла уровня).
@export_range(0, 12) var field_level := 1:
	set(v):
		field_level = v
		_apply_debug_field()

var world: TerraWorld = null
var origin: TerraOrigin = null
var streamer: TerraStreamer = null
var renderer: TerraRenderer = null
var collider: TerraCollider = null
var proxy: TerraRtProxy = null           ## заместитель рельефа для лучей (rt_proxy)
var fields: TerraFields = null          ## TS5: поля признаков (раскраска, инспектор, зоны TS6)
var _cam: Camera3D = null
var areas_dirty := true                 ## области (TerraArea) изменились — собрать правила заново
var _areas_t := 0


func _ready() -> void:
	TerraSnow.set_weather(snow, snow_wind)     # погода сцены — всем материалам (и сбросить чужую)
	TerraSnow.set_style(snow_style, snow_tune)
	_reload()


func _exit_tree() -> void:
	if streamer:
		streamer.stop_threads()
	if fields:
		fields.stop(false)      # не ждать блок полей, что считается сейчас (выход из сцены не замирает на секунды)
	if renderer and renderer.zones:
		renderer.zones.stop()


func _reload() -> void:
	for ch in get_children(true):
		if ch.has_meta(&"terra_internal"):
			if ch is TerraStreamer:
				(ch as TerraStreamer).stop_threads()
			remove_child(ch)
			ch.queue_free()
	world = TerraWorld.open(world_path)
	if world == null and create_if_missing and world_path != "":
		world = TerraWorld.create(world_path, {"name": world_path.get_file(), "spacing": 1.0, "levels": 12,
			"generator": {"seed": 7}})
	if world == null:
		push_warning("TerraTerrain: нет мира " + world_path)
		return
	origin = _internal(TerraOrigin.new(), "Origin")
	origin.enabled = floating_origin_in_game and not Engine.is_editor_hint()
	streamer = _internal(TerraStreamer.new(), "Streamer")
	streamer.radius = stream_radius
	streamer.world = world
	streamer.origin = origin
	if fields:
		fields.stop()
	fields = TerraFields.new(world)
	if water_level > -10000.0:
		fields.set_params({"water_level": water_level})
	renderer = _internal(TerraRenderer.new(), "Renderer")
	renderer.world = world
	renderer.origin = origin
	renderer.fields = fields
	renderer.show_lod = show_lod
	renderer.surfaces = surface_library if surface_library != null else TerraSurfaceLibrary.default_library()
	renderer.wetness = wetness
	renderer.puddle = puddle
	renderer.rain_rate = rain_rate
	renderer.puddle_shader = 1.0 if puddle_shader else 0.0
	renderer.wet_map = wet_map
	renderer.wet_map_rect = wet_map_rect
	_env_weather()
	_blend_push()
	renderer.water_level = water_level
	if water_map_tile.is_valid():
		renderer.set_water_source(water_map_tile, water_map_key)
	renderer.material_quality = material_quality
	renderer.planet_radius = planet_radius()
	renderer.parallax_distance = parallax_distance
	renderer.parallax_shadow = parallax_shadow
	renderer.parallax_ao = parallax_ao
	_apply_zones()
	_apply_debug_field()
	if collision_in_game and not Engine.is_editor_hint():
		collider = _internal(TerraCollider.new(), "Collision")
		collider.world = world
		collider.origin = origin
	proxy = null
	_apply_rt_proxy()


func _apply_rt_proxy() -> void:
	if not is_inside_tree() or world == null:
		return
	if rt_proxy and proxy == null and not Engine.is_editor_hint():
		proxy = _internal(TerraRtProxy.new(), "RtProxy")
		proxy.world = world
		proxy.origin = origin
		proxy.planet_radius = planet_radius()
		proxy.target = _cam
	elif not rt_proxy and proxy != null:
		proxy.clear()
		remove_child(proxy)
		proxy.queue_free()
		proxy = null


## 19.11: цвет заместителя рельефа для лучей — средний цвет поверхностей библиотеки, а не постоянный серо-зелёный
## (0.32, 0.33, 0.27). От него сетка DDGI считает свет, отражённый рельефом: на тёмном вулканическом грунте
## (альбедо ~0.1) постоянный цвет давал отскок втрое ярче и другого оттенка, чем экранные зонды, которые берут
## настоящий цвет кадра, — вблизи (зонды) и вдали (сетка) грунт был освещён по-разному.
func _proxy_albedo() -> void:
	if proxy == null or proxy.material == null:
		return
	var lib: TerraSurfaceLibrary = renderer.surfaces if renderer else null
	if lib == null or lib.mean_colors.is_empty():
		return
	var sum := Vector3.ZERO
	var n := 0
	for i in mini(lib.mean_colors.size(), lib.surfaces.size()):
		var c: Color = lib.mean_colors[i]
		sum += Vector3(c.r, c.g, c.b)
		n += 1
	if n == 0:
		return
	var a := Color(sum.x / n, sum.y / n, sum.z / n)
	if not proxy.material.albedo_color.is_equal_approx(a):
		proxy.material.albedo_color = a


func _apply_debug_field() -> void:
	if renderer == null:
		return
	if debug_field == 13:
		renderer.set_overlay("zones")
		return
	if debug_field == 14:
		renderer.set_overlay("sediment", field_level)
		return
	renderer.set_overlay(TerraFields.NAMES[debug_field - 1] if debug_field > 0 else "", field_level)


func _apply_zones() -> void:
	if renderer == null:
		return
	if not use_zones:
		renderer.zone_set = null
		return
	if zone_set == null:
		# новый рельеф: набор зон и поверхности из пресета ландшафта (нет пресетов — встроенный набор)
		if not apply_landscape(landscape, false):
			zone_set = TerraZoneSet.default_set()    # виден и правится в инспекторе (сохранится в сцене)
		return
	renderer.zone_set = zone_set


func _internal(n: Node, nm: String) -> Node:
	n.name = nm
	n.set_meta(&"terra_internal", true)
	add_child(n, false, Node.INTERNAL_MODE_BACK)
	return n


func _process(_d: float) -> void:
	if world == null:
		return
	if renderer != null and (areas_dirty or Time.get_ticks_msec() - _areas_t > 1000):
		_areas_t = Time.get_ticks_msec()
		areas_dirty = false
		var rd := area_rules()
		if not TerraZones._areas_equal(rd, renderer.areas):
			renderer.set_areas(rd)
		_env_weather()          # окружение могло появиться (или смениться) после рельефа
		_proxy_albedo()
	var cam := renderer._find_camera() if renderer else null
	if cam != _cam:
		_cam = cam
		renderer.camera = cam
		streamer.target = cam
		if collider:
			collider.target = cam
		if proxy:
			proxy.target = cam
		if not Engine.is_editor_hint() and cam != null:
			origin.follow = cam
			if auto_shift_camera and not cam.is_in_group(TerraOrigin.GROUP):
				cam.add_to_group(TerraOrigin.GROUP)


## TS6b: применить пресет ландшафта: библиотека поверхностей, набор зон и слоёв, климат (поля признаков), уровень
## воды и влажность. climate = false — только зоны и поверхности. false — нет такого пресета.
func apply_landscape(id: String, climate := true) -> bool:
	var r := TerraPresets.shared().build(id)
	if r.is_empty():
		return false
	landscape = id
	surface_library = r["library"]
	zone_set = r["zone_set"]
	if climate:
		var cl: Dictionary = r["climate"]
		if fields != null and not cl.is_empty():
			var fp := {}
			for k in ["t0", "lapse", "latitude"]:
				if cl.has(k):
					fp[k] = float(cl[k])
			fields.set_params(fp)
		if r["water_level"] != null:
			water_level = float(r["water_level"])
		var rd: Dictionary = r["render"]
		if rd.has("wetness"):
			wetness = float(rd["wetness"])
		if rd.has("snow"):
			snow = float(rd["snow"])
		if rd.has("snow_wind"):
			snow_wind = float(rd["snow_wind"])
		if rd.has("snow_style"):
			snow_tune = rd.get("snow_tune", {})
			snow_style = str(rd["snow_style"])
		for k in BLEND_KEYS:
			if rd.has(k):
				set(k, rd[k])
		if renderer != null and rd.has("soil_wetness"):
			renderer.soil_wetness = float(rd["soil_wetness"])
	_apply_tone(r["render"])
	return true


## 14.11: вариация тона по масштабам из «render» ландшафта (tone_scales [600 м, 77 м, 9 м, 1 м], tone_hue, tone_rough).
func _apply_tone(rd: Dictionary) -> void:
	if renderer == null:
		return
	var ts: Array = rd.get("tone_scales", [0.0, 1.0, 0.0, 0.0])
	if ts.size() >= 4:
		renderer.tone_scales = Vector4(float(ts[0]), float(ts[1]), float(ts[2]), float(ts[3]))
	renderer.tone_hue = float(rd.get("tone_hue", 0.0))
	renderer.tone_rough = float(rd.get("tone_rough", 0.0))
	var rl: Array = rd.get("rills", [0.0, 0.35, 0.06, 70.0])
	if rl.size() >= 4:
		renderer.rills = Vector4(float(rl[0]), float(rl[1]), float(rl[2]), float(rl[3]))
	var rsl: Array = rd.get("rill_slope", [0.04, 0.2])
	if rsl.size() >= 2:
		renderer.rill_slope = Vector2(float(rsl[0]), float(rsl[1]))
	var gg: Array = rd.get("ground_grade", [1.0, 1.0, 0.0, 0.0])
	if gg.size() >= 3:
		renderer.ground_grade = Vector4(float(gg[0]), float(gg[1]), float(gg[2]), 0.0)


## Текущие настройки → словарь «климат / вода / отрисовка» (для сохранения ландшафта).
func landscape_extra() -> Dictionary:
	var e := {}
	if fields != null:
		e["climate"] = {"t0": fields.params["t0"], "lapse": fields.params["lapse"], "latitude": fields.params["latitude"]}
	e["water_level"] = water_level if water_level > -10000.0 else null
	e["render"] = {"wetness": wetness, "soil_wetness": renderer.soil_wetness if renderer != null else 0.6,
		"snow": snow, "snow_wind": snow_wind, "snow_style": snow_style, "snow_tune": snow_tune.duplicate()}
	if renderer != null and renderer.rills.x > 0.0:
		e["render"]["rills"] = [renderer.rills.x, renderer.rills.y, renderer.rills.z, renderer.rills.w]
		e["render"]["rill_slope"] = [renderer.rill_slope.x, renderer.rill_slope.y]
	if renderer != null and renderer.ground_grade != Vector4(1.0, 1.0, 0.0, 0.0):
		e["render"]["ground_grade"] = [renderer.ground_grade.x, renderer.ground_grade.y, renderer.ground_grade.z]
	for k in BLEND_KEYS:
		e["render"][k] = get(k)
	return e


const BLEND_KEYS := ["blend_mode", "blend_contrast", "blend_noise", "blend_noise_m", "blend_ragged"]


func _blend_push() -> void:
	if renderer == null:
		return
	for k in BLEND_KEYS:
		renderer.set(k, get(k))


## Области (TerraArea) — потомки узла.
func areas() -> Array[TerraArea]:
	var out: Array[TerraArea] = []
	_collect_areas(self, out)
	return out


func _collect_areas(n: Node, out: Array[TerraArea]) -> void:
	for c in n.get_children():
		if c is TerraArea:
			out.append(c)
		if not c.has_meta(&"terra_internal"):
			_collect_areas(c, out)


## Правила областей для зон (TerraArea.rule_dict, только действующие).
func area_rules() -> Array:
	var out := []
	for a in areas():
		var d := a.rule_dict(zone_set if use_zones else null)
		if not d.is_empty():
			out.append(d)
	return out


const EARTH_RADIUS := 6371000.0


## Радиус планеты, м (0 — плоско).
func planet_radius() -> float:
	return EARTH_RADIUS / planet_curvature if planet_curvature > 1e-6 else 0.0


## Высота рельефа в ЛОКАЛЬНОЙ точке сцены (плавающее начало учтено); параметры — как у TerraWorld.height_at.
func height_local(x: float, z: float, finest := 0, coarsest := -1, load := false) -> float:
	if world == null:
		return NAN
	if origin:
		return world.height_at(origin.world_x(x), origin.world_z(z), finest, coarsest, load) - origin.origin_y
	return world.height_at(x, z, finest, coarsest, load)


## Локальная точка сцены для мировых координат.
func world_to_local(wx: float, wy: float, wz: float) -> Vector3:
	return origin.to_local_pos(wx, wy, wz) if origin else Vector3(wx, wy, wz)


## Мировые координаты (float64) локальной точки сцены.
func local_to_world(p: Vector3) -> PackedFloat64Array:
	if origin:
		return PackedFloat64Array([origin.world_x(p.x), origin.world_y(p.y), origin.world_z(p.z)])
	return PackedFloat64Array([p.x, p.y, p.z])


## Пересечение луча (локальные координаты сцены) с рельефом; пусто — мимо. Результат — локальные координаты.
func raycast_local(from: Vector3, dir: Vector3, max_dist := 100000.0) -> Variant:
	if world == null:
		return null
	var o := local_to_world(from)
	var hit := world.raycast(o[0], o[1], o[2], dir.normalized(), max_dist, planet_radius())
	if hit.is_empty():
		return null
	var ox := origin.origin_x if origin else 0.0
	var oy := origin.origin_y if origin else 0.0
	var oz := origin.origin_z if origin else 0.0
	return Vector3(hit[0] - ox, hit[1] - oy, hit[2] - oz)


func save() -> Error:
	return world.save() if world else OK


## Есть ли несохранённые изменения рельефа.
func is_dirty() -> bool:
	if world == null:
		return false
	for k in world.cached_keys():
		if world.cached_by_key(k).dirty:
			return true
	return false


# ---------------- WT1: карта воды ----------------

## Подключить карту воды (аддон «Вода»): источники по тайлу, по ключу и в точке; пустые Callable - отключить.
func set_water_map(tile_src: Callable, key_src: Callable, point_src: Callable) -> void:
	water_map_tile = tile_src
	water_map_key = key_src
	water_map_point = point_src
	if renderer:
		renderer.set_water_source(tile_src, key_src)


## Карта воды изменилась в тайлах keys: перезалить уровень на GPU, пересчитать зоны.
func water_map_changed(keys: Array) -> void:
	if renderer:
		renderer.invalidate_water(keys)


## Уровень воды в точке мира (x, z), м: общий (море) или местный (водоём рядом), что выше - места обитания растений.
func water_level_at(wx: float, wz: float) -> float:
	if water_map_point.is_valid():
		var v: float = water_map_point.call(wx, wz)
		if not is_nan(v):
			return maxf(water_level, v)
	return water_level


var _wet_pushed := -1.0


## 13.11: мокрость и снег погоды — и в окружение (движок Mariner G4 / G4b: Environment.wetness / snow → WETNESS / SNOW
## во всех материалах сцены). Рельеф с движком берёт их оттуда (вариант шейдера TERRA_G4), без движка — свои униформы.
func _env_weather() -> void:
	# 14.11: мокрость растений — глобальный параметр шейдеров (на любой сборке; terra_plant.gdshaderinc, terra_wet.x)
	if ProjectSettings.has_setting("shader_globals/terra_wet") and absf(_wet_pushed - wetness) > 0.001:
		_wet_pushed = wetness
		RenderingServer.global_shader_parameter_set(&"terra_wet", Vector4(wetness, 1.0, 0.0, 0.0))
	if not is_inside_tree() or not (TerraEngine.has("g4") or TerraEngine.has("g4b")):
		return
	var w3 := get_world_3d()
	var env: Environment = w3.environment if w3 != null else null
	if env == null:
		return
	if TerraEngine.has("g4") and absf(float(env.get("wetness")) - wetness) > 0.001:
		env.set("wetness", wetness)
	if TerraEngine.has("g4b") and absf(float(env.get("snow")) - snow) > 0.001:
		env.set("snow", snow)
