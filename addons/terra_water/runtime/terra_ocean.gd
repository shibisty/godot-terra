@tool
@icon("res://addons/terra_water/icon_water.svg")
class_name TerraOcean
extends Node3D
## WT0 (план воды): «Мировой океан» Terra - узел сцены вместо автозагрузки Ocean Mariner (scripts/ocean/ocean.gd).
## Одна функция высоты воды для GPU (шейдеры моря) и CPU (sample / get_height - плавучесть, запросы игры):
## FFT-море (OceanFFT, 4 каскада на RenderingDevice), запасной Герстнер (банк WAVE_COUNT волн, без GPU),
## сетка до горизонта по экрану (OceanSurface + OceanGrid, W8/W9), мировая карта пены (FoamMap/FoamModel, W21),
## процедурная пена (FoamWang, W30), вид воды по пресетам (WaterOptics, W28), температура (WaterHeat, W26),
## дальние кольца и длинная волна (WaveEvents, W21-2).
## Рельеф (terrain - TerraTerrain): вместо острова T1 - карта высот вокруг камеры (TerraOceanDepth, поток):
## обмеление и предел обрушения у берега (вершины моря), обрушение по глубине (карта пены), дно сквозь толщу;
## TerraTerrain.water_level = sea_level (мокрый берег). Где рельеф выше воды - он закрывает море по глубине.
## Служебные узлы (FFT, поверхность, карта пены) создаются при запуске и в сцену не сохраняются.
## Имена методов и полей - как у Ocean Mariner (sea_level, beaufort, wind_dir, set_water_preset, sample, depth_at,
## time, paused, apply_quality ...): обратное слияние с Mariner - замена автозагрузки этим узлом.
## Ветер: Бофорт (wind_speed() - м/с по шкале) и пеленг «откуда» (0 - с севера, -Z; 90 - с востока, +X).
## Узел выровнен по миру (поворот и масштаб узла не влияют); уровень моря - sea_level в координатах сцены.

const WAVE_COUNT := 12          ## волны, которые видит физика
const TOTAL_WAVES := 20         ## + 8 коротких (2-12 м) только для картинки: рвут ровные гребни
const G := 9.81
const PRESETS_PATH := "res://addons/terra_water/data/water/presets.json"

signal beaufort_changed(value: float)
signal water_changed
## W21: удар о воду (для звука, брызг) и всплеск для эффектов - как у Ocean.
signal splashed(pos: Vector3, radius: float, energy: float)
signal splash_effects(pos: Vector3, radius: float, energy: float)
## WT0: карта рельефа под морем обновилась.
signal depth_map_updated
## WT9: плавающее начало сдвинулось на d (м; локальные координаты сцены уменьшились на d) - рисунок волн, карта
## пены, кольца и пакеты уже перенесены; подписчики (прибой, ближняя сетка, частицы) переносят своё.
signal origin_shifted(d: Vector2)

# ---------------- настройки, сохраняемые со сценой ----------------

## Уровень моря, м (координаты сцены). Связанный рельеф получает тот же water_level (мокрый берег).
@export var sea_level := 0.0:
	set(v):
		sea_level = v
		_link_terrain_level()
## Сила ветра, баллы Бофорта (0..12; выше - ураган до 20, волны дальше не растут).
@export_range(0.0, 12.0, 0.1, "or_greater") var beaufort := 5.0:
	set(v):
		beaufort = clampf(v, 0.0, 20.0)
		if _bank_ready:
			_update_targets()
			beaufort_changed.emit(beaufort)
## Ветер «с пеленга», ° (метео): 0 - с севера (-Z), 90 - с востока (+X). Поворот - плавно (2°/с), в редакторе и на
## паузе - сразу.
@export_range(0.0, 360.0, 1.0) var wind_from := 225.0:
	set(v):
		wind_from = fposmod(v, 360.0)
		if _bank_ready:
			set_wind_from(wind_from)
## Пресет воды (id из data/water/presets.json или своих res://presets/my_water.json; «custom» - правки set_water).
@export var water_preset := "atlantic":
	set(v):
		water_preset = v
		if _bank_ready and not _setting_water:
			set_water_preset(v)
## WT11: ручные правки воды (пресет «custom») - вся вода целиком, сохраняется со сценой (раньше - только id пресета).
@export var water_custom: Dictionary = {}:
	set(v):
		water_custom = v
		if _bank_ready and not _setting_water and water_preset == "custom" and not v.is_empty():
			_apply_custom()
## WT11: от какого пресета начаты ручные правки (для панели).
@export var water_base := ""
## Значительная высота волн вручную, м (< 0 - по ветру).
@export var wave_height_override := -1.0:
	set(v):
		wave_height_override = v
		if _bank_ready:
			_update_targets()
## Глубина моря, м (спектр TMA и дисперсия на мелководье; у рельефа глубина по месту - из карты).
@export_range(0.5, 10000.0, 0.5, "exp") var depth := 4000.0:
	set(v):
		depth = maxf(v, 0.5)
		if _bank_ready:
			_update_targets()
## W24: разгон, км (0 - открытый океан).
@export_range(0.0, 2000.0, 1.0, "or_greater") var fetch_km := 0.0:
	set(v):
		fetch_km = maxf(v, 0.0)
		if _bank_ready:
			_update_targets()
## Мир на паузе: волны стоят, настройки применяются сразу.
@export var paused := false
## Качество 0..3 (Low..Ultra): сетка моря, карта пены, отражения (apply_quality).
@export_range(0, 3) var quality := 2:
	set(v):
		quality = clampi(v, 0, 3)
		if is_inside_tree():
			apply_quality(quality)
## Море в редакторе (облегчённо: сетка и карта пены не выше среднего качества). Выкл. - в редакторе море не
## рисуется и не считается (игра - как обычно).
@export var editor_preview := true:
	set(v):
		editor_preview = v
		if is_inside_tree() and Engine.is_editor_hint():
			_rebuild_nodes()
## 24.11: море в редакторе - ровная гладь на уровне моря (одна плоскость цвета воды пресета, без FFT, пены, прибоя
## и дна): видно уровень и цвет, видеокарта не считает волны. Выкл. - полный предпросмотр (как раньше). Игра - как обычно.
@export var editor_flat := true:
	set(v):
		editor_flat = v
		if is_inside_tree() and Engine.is_editor_hint():
			_rebuild_nodes()
var _flat: MeshInstance3D
var _flat_wv := -1
## WT3: рисовать море (поверхность до горизонта, карта пены, карта глубины). Выкл. - узел только считает ветер и
## FFT-волны (для будущих озёр и рек), моря в сцене нет (и в запросе TerraWater.query его нет).
@export var draw_sea := true:
	set(v):
		draw_sea = v
		if is_inside_tree() and _ready_done:
			_rebuild_nodes()
			_link_terrain_level()
## Рельеф Terra (необязательно): карта глубины у берега, water_level рельефа.
@export_node_path("Node3D") var terrain: NodePath:
	set(v):
		terrain = v
		_terrain_ref = null
		_terrain_world = null
		if is_inside_tree():
			_link_terrain_level()
## Солнце (необязательно; пусто - первый DirectionalLight3D сцены).
@export_node_path("DirectionalLight3D") var sun: NodePath:
	set(v):
		sun = v
		_sun_ref = null

@export_group("Волны")
## Зыбь: множитель высоты (1 - как в Mariner: 0.12 Hs + 0.15 м, старое море после смены ветра).
@export_range(0.0, 3.0, 0.05) var swell_scale := 1.0
## W10: угловое распределение - степень cos по ветру (2 - веер, крест; 8 - длинные гребни).
@export_range(0.5, 16.0, 0.1) var wave_spread := 2.0
## W10: доля встречных волн (толчея).
@export_range(0.0, 1.0, 0.01) var wave_cross := 0.1
## Острота гребней (горизонтальное сжатие FFT), множитель.
@export_range(0.0, 2.0, 0.01) var chop_scale := 1.0
## W20: штормовая угловатость, множитель.
@export_range(0.0, 2.0, 0.01) var wave_facets := 1.0
## W20: наклон гребня вперёд по ветру в шторм, множитель.
@export_range(0.0, 2.0, 0.01) var wave_lean := 1.0
@export_group("Пена")
## Количество пены, множитель.
@export_range(0.0, 3.0, 0.01) var foam_scale := 1.0
## W17: порог барашков, множитель (больше - пена на более пологих гребнях).
@export_range(0.2, 3.0, 0.01) var whitecap_scale := 1.0
## W21: время жизни пены в мировой карте, множитель.
@export_range(0.1, 5.0, 0.01) var foam_persistence := 1.0
## W19: насколько рисунок пены задают мелкие волны.
@export_range(0.0, 2.0, 0.01) var foam_detail := 0.8
@export_group("Вода")
## W19: яркость толщи (свет, рассеянный в воде).
@export_range(0.0, 6.0, 0.01) var body_gain := 2.0
## W19: доля освещения толщи по наклону к солнцу.
@export_range(0.0, 1.0, 0.01) var body_form := 0.5
## Вариант с толщей (ocean_fft_clear): дно и предметы под водой видны (прозрачный проход; рельеф у берега).
## Выкл. - непрозрачная вода (дно мелководья - цветом песка сквозь толщу, SSR Godot).
@export var clear_water := true
@export_group("Вид")
## WT9: подводный вид (камера под водой - толща, лучи, взвесь; линия воды по волне). Только в игре.
@export var underwater_view := true:
	set(v):
		underwater_view = v
		if underwater != null:
			underwater.enabled = v
## WT9 (W26): туман над водой по температуре воды и воздуха (парение, адвективный). Только в игре.
@export var sea_fog := true
## WT9: дно до горизонта там, где нет рельефа Terra: «Авто» - без рельефа или за краем мира без генератора.
@export_enum("Выкл", "Авто", "Вкл") var sea_floor_mode := 1
## WT9: прибой у берега (линия обрушения по карте рельефа; ныряющие волны - язык, обливные - пенный вал).
@export var surf_on := true:
	set(v):
		surf_on = v
		if surf_zone != null:
			surf_zone.enabled = v
## WT10: ближние волны (сетка у камеры: всплески, тела групп wave_sources), волновые частицы (кильватер источников,
## кольца вне сетки), волна-убийца и её гребень. Только в игре.
@export var near_waves := true:
	set(v):
		near_waves = v
		if _ready_done and not Engine.is_editor_hint() and surface != null:
			_set_near_grid(v)
## WT10: брызги (всплески, срыв гребней ветром, прибой, волна-убийца) - GPU-частицы и листы. Только в игре.
@export var spray := true:
	set(v):
		spray = v
		if spray_fx != null:
			spray_fx.enabled = v
## Объёмная воксельная взвесь у закрученных гребней (CrestSpray): волна-убийца и прибой. Качество >= 2, только в игре.
@export var dense_spray := true:
	set(v):
		dense_spray = v
		if crest_spray != null:
			crest_spray.enabled = v
## Густота этой взвеси.
@export_range(0.0, 3.0, 0.05) var dense_spray_amount := 1.0:
	set(v):
		dense_spray_amount = v
		if crest_spray != null:
			crest_spray.amount = v
## WT10: волна-убийца сама в шторм (от 9 баллов раз в 8-15 мин), к камере (или RogueWave.target).
@export var rogue_auto := false:
	set(v):
		rogue_auto = v
		if rogue != null:
			rogue.auto = v
## Ветер по погоде: есть в сцене узел погоды (группа terra_weather) - в игре баллы и направление ветра берутся из его
## state (beaufort, wind, wind_dir), свои beaufort / wind_from сцены - без погоды. В редакторе море стоит на своих
## настройках (иначе погода записалась бы в сцену).
@export var wind_from_weather := true
## Воздух над водой для тумана: «по погоде» (узел погоды; без него - воздух в равновесии с водой, тумана нет) или
## вручную (значения ниже).
@export var air_from_weather := true
## Температура воздуха, °C (туман над водой).
@export_range(-50.0, 50.0, 0.5) var air_temp := 15.0
## Относительная влажность воздуха, 0..1.
@export_range(0.0, 1.0, 0.01) var air_humidity := 0.8
@export_group("")

# ---------------- состояние моря (как Ocean) ----------------

## Направление ветра (куда дует) в плоскости XZ. Меняется плавно (wind_turn_rate) к цели.
var wind_dir := Vector2(0.0, 1.0)
var wind_angle := PI * 0.5            ## atan2(wind_dir.y, wind_dir.x)
var wind_angle_target := PI * 0.5
var wind_turn_rate := deg_to_rad(2.0) ## рад/с
var _bank_angle := PI * 0.5

## Зыбь: базовая (от текущего ветра, под 25°) + «старое море» после смены ветра - уходит в зыбь и гаснет.
var swell_dir := Vector2(0.0, 1.0).rotated(deg_to_rad(25.0))
var swell_boost := 0.0
var swell_boost_dir := Vector2(0.0, 1.0)
var swell_lam := 230.0

## Волна-убийца (RogueWave Mariner - порт позже): поля пакета для шейдеров и выборки, по умолчанию выключено.
var rogue_active := false
var rogue_dir := Vector2(0.0, 1.0)
var rogue_origin := Vector2.ZERO
var rogue_t0 := 0.0
var rogue_k := 0.03
var rogue_omega := 0.5
var rogue_cg := 8.0
var rogue_amp_max := 12.0
var rogue_focus := Vector2.ZERO
var rogue_phase := 0.0
var rogue_sigma_l := 260.0
var rogue_sigma_c := 700.0
var rogue_q := 0.85
var rogue_focus_len := 1.0
const ROGUE_LEAN := 2.8
var _r_d := Vector3.ZERO
var _r_v := Vector3.ZERO
var _r_j := 1.0

## WT0: карта рельефа под морем (вместо land / land_tex острова) - текстура RGF (h_i, w) и прямоугольник.
var land_tex: ImageTexture = null
var depth_map: TerraOceanDepth = null

## Огибающая шторма вокруг камеры (Mariner - вокруг игрока).
var storm_center := Vector2.ZERO
var storm_radius := 2500.0
var storm_far := 0.55
## Центр огибающей ходит за камерой.
var storm_follow_camera := true

## Время моря (физическое) - общее для физики и рендера.
var time := 0.0

# Банк волн Герстнера
var dir := PackedVector2Array()
var k := PackedFloat32Array()
var omega := PackedFloat32Array()
var phase := PackedFloat32Array()
var amp := PackedFloat32Array()
var amp_target := PackedFloat32Array()
var q := PackedFloat32Array()
var lambda_m := PackedFloat32Array()
var steepness := 0.7

# Результат последнего sample()
var out_height := 0.0
var out_velocity := Vector3.ZERO

var _rng := RandomNumberGenerator.new()
var _bank_ready := false
var _ready_done := false
var _setting_water := false

## FFT-море (если есть RenderingDevice). Пока данных с GPU нет или use_fft = false - Герстнер.
var fft: OceanFFT
var use_fft := true
var _fo := PackedFloat32Array([0, 0, 0, 0, 0, 0])
var surface: OceanSurface
var foam_map: FoamMap
## WT9: подводный вид, дно до горизонта, прибой (служебные узлы).
var underwater: Underwater
## Объёмная взвесь закрученных волн (служебный узел).
var crest_spray: CrestSpray = null
var sea_floor: SeaFloor
var surf_zone = null                  ## SurfZone (ставит себя сам)
var surf_strip: SurfStrip = null      ## SB3m: густая полоса прибоя
## WT9: туман над водой (SeaFog: состояние с запаздыванием) и воздух от погоды (set_air).
var fog_state := {}
var _air_w := {}
var _fog_env: Environment = null
var _fog_base := {}

## C++ ядро (GDExtension shipcore, addons/terra_water/bin): выборка воды пачкой. Нет библиотеки - GDScript.
var core = null
var use_core := true
var _core_fft_t := [-1.0, -1.0]

## W21: ближняя сетка (NearWater) и волновые частицы (WaveParticles) - крючки: порт - следующий шаг (WT0 их не
## создаёт; FoamMap и OceanSurface принимают их, если появятся).
var near: NearWater = null
## W21: ближняя сетка в физике (её поток - к выборке воды); «Ship wake» - сила волн от тел, множитель.
var near_physics := true
var wake_scale := 1.0
var _core_near_v := -1
var wave_particles: WaveParticles = null
var wave_physics := true
var _core_wp_v := -1
## W21-2: источники волновых частиц, заданные словарём (add_wave_emitter): id -> словарь состояния.
var _wave_emitters := {}
var _wave_emitter_next := 1
## WT10: волна-убийца, гребень (язык, частицы записи), брызги.
var rogue: RogueWave = null
var crest_lip: CrestLip = null
var crest_splash: CrestSplash = null
var particles: WaterParticles = null
var sheets: SpraySheets = null
var spray_fx: TerraSpray = null
## W13: заворачивание гребня пакета (запись data/ocean/crest_curl.bin): начало записи, номер гребня, вкл.
var rogue_curl_t0 := 0.0
var rogue_curl_n := 0.0
var rogue_curl_on := false
var _curl: Dictionary = {}
## W21: всплески (splash): копятся за тики физики, в начале кадра уходят в frame_splashes (карта пены).
var frame_splashes: Array[Vector4] = []
var _splash_q: Array[Vector4] = []
const SPLASH_WAVE_SHARE := 0.08
## W21-2: дальние кольца (Коши-Пуассон) и длинная волна - не сохраняются.
var ring_events: Array = []
var long_wave := {}
var _events_t := 0.0

## Мир рельефа для карты глубины без узла TerraTerrain (тесты, своя суша из TerraWorld); есть - важнее terrain.
## Координаты мира = координаты сцены (без плавающего начала).
var depth_world: TerraWorld = null

## Ссылки на рельеф и солнце (по NodePath, ищутся лениво).
var _terrain_ref: Node3D = null
var _terrain_world: TerraWorld = null
var _sun_ref: DirectionalLight3D = null
var _sun_search_t := 0
var _depth_dirty_t := -1.0

## WT9: смещение мира (мир = сцена + смещение, м, float64), по которому сейчас привязаны волны и карта пены.
var _world_off := Vector2.ZERO
var _world_off_ready := false

## Отладка: время последнего кадра моря (CPU, мс).
var frame_ms := 0.0

static var _all: Array = []

## Видны ли визуальные узлы без экрана (тесты): по умолчанию в headless поверхности и GPU нет.
static var force_visuals := false

## WT3: служебный источник волн для водоёмов (TerraWater.wave_source - моря в сцене нет): не «текущее море»
## (current() его не видит), моря не рисует.
var hidden_source := false


## Активное море (последнее вошедшее в дерево): для кода, которому нужно «море вообще» (как Ocean Mariner).
## Служебные источники волн водоёмов (hidden_source) сюда не входят; узел с draw_sea = false - входит (погода).
static func current() -> TerraOcean:
	for i in range(_all.size() - 1, -1, -1):
		var o: TerraOcean = _all[i]
		if is_instance_valid(o) and o.is_inside_tree():
			return o
	return null


func core_active() -> bool:
	return use_core and core != null


func fft_active() -> bool:
	return use_fft and fft != null and fft.gpu_ready and fft.phys_ready


const TUNING_KEYS := ["wave_spread", "wave_cross", "chop_scale", "foam_scale", "body_gain", "body_form", "foam_detail",
	"wave_facets", "wave_lean", "whitecap_scale", "foam_persistence"]
var _tuning_defaults := {}


func _init() -> void:
	_build_bank(1234)
	_bank_ready = true
	_apply_wind_from(wind_from)
	_update_targets()
	for i in TOTAL_WAVES:
		amp[i] = amp_target[i]
	_update_q()
	set_water_preset(water_preset)


func _enter_tree() -> void:
	_all.erase(self)
	if not hidden_source:
		_all.append(self)


func _exit_tree() -> void:
	if _shore_to != null and is_instance_valid(_shore_to):
		_shore_to.set_shore({})
	_shore_to = null
	_all.erase(self)
	_fog_restore()
	if depth_map != null:
		depth_map.wait()


func _ready() -> void:
	for key in TUNING_KEYS:
		_tuning_defaults[key] = get(key)
	process_physics_priority = -100   # море шагает раньше тел
	process_priority = -100           # всплески тиков -> frame_splashes раньше карты пены
	if ClassDB.class_exists("OceanCore") and core == null:
		core = ClassDB.instantiate("OceanCore")
	# значения сцены (сеттеры до готовности банка не применялись): ветер сразу по цели, волны набраны
	_apply_wind_from(wind_from)
	snap_waves()
	TerraWaterFeatures.ensure()
	_ready_done = true
	_rebuild_nodes()
	_link_terrain_level()


## Служебные узлы: FFT, поверхность, карта пены (заново - при смене режима редактора).
func _rebuild_nodes() -> void:
	for ch in get_children(true):
		if ch.has_meta(&"terra_internal"):
			remove_child(ch)
			ch.queue_free()
	fft = null
	surface = null
	foam_map = null
	underwater = null
	sea_floor = null
	surf_zone = null
	surf_strip = null
	near = null
	wave_particles = null
	rogue = null
	crest_lip = null
	crest_splash = null
	crest_spray = null
	particles = null
	sheets = null
	spray_fx = null
	_flat = null
	_flat_wv = -1
	if Engine.is_editor_hint() and editor_preview and editor_flat:
		if draw_sea:
			_make_flat()
		return
	if Engine.is_editor_hint() and not editor_preview:
		return
	if DisplayServer.get_name() == "headless" and not force_visuals:
		return          # без экрана: только модель (выборка, глубина) - тесты, сервер
	var q_eff := _effective_quality()
	var qs := quality_settings(q_eff)
	if not draw_sea:
		# WT3: только волны для водоёмов - FFT без поверхности и карты пены; WT9: подводный вид у водоёмов
		if RenderingServer.get_rendering_device() != null:
			fft = OceanFFT.new()
			fft.ocean = self
			_internal(fft, "FFT")
			_make_underwater()
		return
	if RenderingServer.get_rendering_device() != null:
		fft = OceanFFT.new()
		fft.ocean = self
		_internal(fft, "FFT")
		foam_map = FoamMap.new()
		foam_map.ocean = self
		foam_map.set_quality(int(qs["foam_n"]), float(qs["foam_texel"]))
		_internal(foam_map, "FoamMap")
	surface = OceanSurface.new()
	surface.ocean = self
	surface.quality = int(qs["grid"])
	surface.foam = foam_map
	surface.clear_water = clear_water
	_internal(surface, "Surface")
	surface.set_ssr_steps(int(qs["ssr_steps"]))
	_water_v_surface = -1
	# WT9: дно до горизонта (где нет рельефа), прибой у берега, подводный вид
	sea_floor = SeaFloor.new()
	sea_floor.ocean = self
	_internal(sea_floor, "SeaFloor")
	var sz := SurfZone.new()
	sz.ocean = self
	sz.ocean_surface = surface
	sz.enabled = surf_on
	surface.surf = sz
	_internal(sz, "SurfZone")
	# SB3m: густая полоса прибоя (сетка вдоль линии прибоя у камеры)
	var sst := SurfStrip.new()
	sst.ocean = self
	sst.surface = surface
	sst.zone = sz
	sst.quality = int(qs["grid"])
	sz.strip = sst
	surf_strip = sst
	_internal(sst, "SurfStrip")
	if RenderingServer.get_rendering_device() != null:
		_make_underwater()
		_make_near(qs)


## 24.11: ровное море редактора. Цвет - scatter_color пресета (water_look()["glow"]: цвет толщи, который видно), блик
## и отражение неба - обычный PBR Godot (не шейдер моря); это приближение, только чтобы видеть уровень и цвет.
func _make_flat() -> void:
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(FLAT_SIZE, FLAT_SIZE)
	mi.mesh = pm
	var m := StandardMaterial3D.new()
	m.roughness = 0.08
	m.metallic_specular = 0.5
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.top_level = true
	_internal(mi, "FlatSea")
	_flat = mi
	_flat_tick()


const FLAT_SIZE := 100000.0     ## м: плоскость до горизонта (одна клетка - точность не важна, она ровная)


func _flat_tick() -> void:
	if _flat == null:
		return
	if _flat_wv != water_version:
		_flat_wv = water_version
		var g: Color = water_look()["glow"]
		(_flat.material_override as StandardMaterial3D).albedo_color = Color(g.r, g.g, g.b)
	var cam := camera()
	var cp := cam.global_position if cam != null else global_position
	var np := Vector3(snappedf(cp.x, 1000.0), sea_level, snappedf(cp.z, 1000.0))
	if not np.is_equal_approx(_flat.global_position):
		_flat.global_position = np


## WT10: ближняя сетка, волновые частицы, волна-убийца и её гребень, брызги - только в игре (в редакторе облегчённо).
func _make_near(qs: Dictionary) -> void:
	if Engine.is_editor_hint():
		return
	_set_near_grid(near_waves, qs)
	_make_spray()


## Ближняя сетка и волновые частицы: создать (on) или убрать - без пересборки остального моря.
func _set_near_grid(on: bool, qs := {}) -> void:
	if qs.is_empty():
		qs = quality_settings(_effective_quality())
	for nd in [near, wave_particles]:
		if nd != null and is_instance_valid(nd):
			remove_child(nd)
			nd.queue_free()
	near = null
	wave_particles = null
	if surface != null:
		surface.near = null
		surface.waves = null
	if foam_map != null:
		foam_map.near = null
		foam_map.waves = null
	_core_near_v = -1
	_core_wp_v = -1
	if on and RenderingServer.get_rendering_device() != null:
		near = NearWater.new()
		near.ocean = self
		near.n = int(qs["near_n"])
		_internal(near, "NearWater")
		wave_particles = WaveParticles.new()
		wave_particles.ocean = self
		wave_particles.near = near
		wave_particles.capacity = int(qs["wp_max"])
		wave_particles.n = int(qs["wp_n"])
		_internal(wave_particles, "WaveParticles")
		if surface != null:
			surface.near = near
			surface.waves = wave_particles
		if foam_map != null:
			foam_map.near = near
			foam_map.waves = wave_particles


## Брызги, волна-убийца и её гребень.
func _make_spray() -> void:
	particles = WaterParticles.new()
	particles.ocean = self
	_internal(particles, "WaterParticles")
	sheets = SpraySheets.new()
	sheets.ocean = self
	_internal(sheets, "SpraySheets")
	spray_fx = TerraSpray.new()
	spray_fx.ocean = self
	spray_fx.particles = particles
	spray_fx.sheets = sheets
	spray_fx.enabled = spray
	_internal(spray_fx, "Spray")
	rogue = RogueWave.new()
	rogue.ocean = self
	rogue.spray = spray_fx
	rogue.auto = rogue_auto
	_internal(rogue, "RogueWave")
	crest_lip = CrestLip.new()
	crest_lip.ocean = self
	_internal(crest_lip, "CrestLip")
	crest_splash = CrestSplash.new()
	crest_splash.ocean = self
	_internal(crest_splash, "CrestSplash")
	crest_spray = CrestSpray.new()
	crest_spray.ocean = self
	crest_spray.enabled = dense_spray
	crest_spray.amount = dense_spray_amount
	_internal(crest_spray, "CrestSpray")
	spray_fx.dense = crest_spray


## WT10: свет сцены - в униформы fx_sun_col, fx_sun_dir, fx_amb_col материала (у Mariner - глобальные униформы).
func apply_light(m: ShaderMaterial) -> void:
	if m == null or not is_inside_tree():
		return
	var lp := light_params()
	var c: Color = lp[1]
	var a: Color = lp[2]
	m.set_shader_parameter("fx_sun_dir", lp[0])
	m.set_shader_parameter("fx_sun_col", Vector3(c.r, c.g, c.b))
	m.set_shader_parameter("fx_amb_col", Vector3(a.r, a.g, a.b))


func _make_underwater() -> void:
	if Engine.is_editor_hint():
		return
	underwater = Underwater.new()
	underwater.ocean = self
	underwater.enabled = underwater_view
	_internal(underwater, "Underwater")


var _water_v_surface := -1


func _internal(n: Node, nm: String) -> Node:
	n.name = nm
	n.set_meta(&"terra_internal", true)
	add_child(n, false, Node.INTERNAL_MODE_BACK)
	return n


# ---------------- качество ----------------

## Настройки качества q (как Main.apply_quality Mariner): сетка моря (OceanGrid.QUALITY), карта пены (сторона,
## тексель уровня 0), шагов SSR; ближняя сетка и волновые частицы - для их порта (крючки).
static func quality_settings(q: int) -> Dictionary:
	q = clampi(q, 0, 3)
	return {"grid": q, "near_n": [192, 256, 256, 384][q], "foam_n": [256, 512, 512, 512][q],
		"foam_texel": [1.0, 0.5, 0.5, 0.5][q], "wp_max": [4096, 8192, 16384, 16384][q],
		"wp_n": [256, 384, 384, 512][q], "ssr_steps": [0, 20, 28, 40][q]}


## Качество в редакторе - облегчённое (не выше 1).
func _effective_quality() -> int:
	return mini(quality, 1) if Engine.is_editor_hint() else quality


## Применить качество 0..3 (Low..Ultra): сетка моря строится заново, карта пены - с нуля.
func apply_quality(q: int) -> void:
	if quality != clampi(q, 0, 3):
		quality = q          # сеттер позовёт снова
		return
	var qs := quality_settings(_effective_quality())
	if surface:
		surface.set_grid_quality(int(qs["grid"]))
		surface.set_ssr_steps(int(qs["ssr_steps"]))
	if foam_map:
		foam_map.set_quality(int(qs["foam_n"]), float(qs["foam_texel"]))
	if near:
		near.set_grid_size(int(qs["near_n"]))
	if surf_strip:
		surf_strip.set_quality(int(qs["grid"]))
	if wave_particles:
		wave_particles.set_quality(int(qs["wp_max"]), int(qs["wp_n"]))


# ---------------- вода: цвет, свет, прозрачность (пресеты, как Ocean) ----------------
# deep - цвет толщи с поверхности (sRGB), glow - свечение гребней на просвет, under - цвет толщи под водой, foam -
# пена и брызги; absorb / scatter - поглощение и рассеяние по каналам (1/м); clarity - множитель прозрачности.
# Взвесь (мутность) 0..1: sand, plankton, algae, tannin; turbidity - общий множитель, patch - неоднородность.
static var WATER_PRESETS := {}
static var WATER_ORDER: Array = []
static var WATER_GROUPS: Array = []          ## [id, en, ru, uk]


static func _load_presets() -> void:
	if not WATER_PRESETS.is_empty():
		return
	var f := FileAccess.open(PRESETS_PATH, FileAccess.READ)
	var j = JSON.parse_string(f.get_as_text()) if f else null
	if not (j is Dictionary):
		push_warning("TerraOcean: нет " + PRESETS_PATH)
		j = {"groups": [["ocean", "Oceans", "Океаны", "Океани"]], "presets": [{"id": "atlantic", "group": "ocean",
			"name": "Atlantic Ocean", "ru": "Атлантический океан", "uk": "Атлантичний океан", "salinity": 35.4, "temp": 16,
			"deep": [0.035, 0.085, 0.1], "glow": [0.06, 0.25, 0.29], "under": [0.05, 0.3, 0.33], "foam": [0.86, 0.84, 0.8],
			"absorb": [0.34, 0.05, 0.012], "scatter": [0.005, 0.007, 0.009], "plankton": 0.14, "algae": 0.1}]}
	WATER_GROUPS = j.get("groups", [])
	# WT11: свои пресеты (res://presets/my_water.json) - группа «Свои» в конце
	var user := _read_user_file()
	var plist: Array = (j["presets"] as Array).duplicate()
	if not (user.get("presets", []) as Array).is_empty():
		WATER_GROUPS = WATER_GROUPS.duplicate()
		WATER_GROUPS.append(USER_GROUP)
		plist.append_array(user["presets"])
	for d in plist:
		var p := {}
		for kk in d:
			var v = d[kk]
			if kk in ["deep", "glow", "under", "foam"]:
				p[kk] = Color(v[0], v[1], v[2])
			elif kk in ["absorb", "scatter"]:
				p[kk] = Vector3(v[0], v[1], v[2])
			else:
				p[kk] = v
		if not WATER_PRESETS.has(d["id"]):
			WATER_ORDER.append(d["id"])
		WATER_PRESETS[d["id"]] = p


## Название пресета на языке (ru, uk; иначе английское). lang пусто - язык интерфейса.
static func preset_name(id: String, lang := "") -> String:
	_load_presets()
	var p: Dictionary = WATER_PRESETS.get(id, {})
	if lang == "":
		lang = TranslationServer.get_locale().substr(0, 2)
	return str(p.get(lang, p.get("name", id))) if lang in ["ru", "uk"] else str(p.get("name", id))


## Пресеты группы (ocean, sea, lake, river, wetland, special, historical, hazard) по порядку.
static func presets_in(group: String) -> Array:
	_load_presets()
	return WATER_ORDER.filter(func(id): return str(WATER_PRESETS[id].get("group", "")) == group)


## Группы пресетов: [[id, en, ru, uk], ...].
static func preset_groups() -> Array:
	_load_presets()
	return WATER_GROUPS


const SUSPENDED := {
	"sand": {"a": Vector3(0.05, 0.45, 1.1), "b": Vector3(1.6, 1.45, 1.3), "g": 0.5, "deep": Color(0.42, 0.32, 0.18),
		"under": Color(0.5, 0.4, 0.22), "speck": Color(1.0, 0.86, 0.62), "size": 0.0012, "sink": 0.03},
	"plankton": {"a": Vector3(0.12, 0.06, 0.35), "b": Vector3(0.25, 0.3, 0.32), "g": 0.92, "deep": Color(0.03, 0.16, 0.1),
		"under": Color(0.07, 0.32, 0.19), "speck": Color(0.75, 1.0, 0.82), "size": 0.0008, "sink": 0.002},
	"algae": {"a": Vector3(0.05, 0.08, 0.15), "b": Vector3(0.35, 0.35, 0.35), "g": 0.9, "deep": Color(0.08, 0.13, 0.08),
		"under": Color(0.16, 0.26, 0.17), "speck": Color(0.92, 0.96, 0.86), "size": 0.004, "sink": 0.006},
	"tannin": {"a": Vector3(0.37, 1.9, 10.0), "b": Vector3.ZERO, "deep": Color(0.09, 0.05, 0.015),
		"under": Color(0.25, 0.14, 0.04)},
}
const WATER_BLEND := 4.0          ## с: плавный переход к новой воде
var water := {}                   ## настройки (цель): пресет + правки
var water_version := 0            ## растёт при каждом изменении вида воды
var _look := {}
var _look_from := {}
var _look_to := {}
var _look_t := 1.0
## W26: температура воды (авто - тепловой баланс WaterHeat по heat_forcing; вручную - держится).
var water_temp_auto := true
var heat_forcing: Callable
var water_temp_rate := 0.0
var bloom := 1.0

const PRESET_ALIASES := {"aral": "aral_1960"}


func set_water_preset(id: String) -> void:
	_load_presets()
	id = PRESET_ALIASES.get(id, id)
	if not WATER_PRESETS.has(id):
		return
	_setting_water = true
	water_preset = id
	water_custom = {}
	water_base = id
	_setting_water = false
	water = (WATER_PRESETS[id] as Dictionary).duplicate(true)
	# WT11: свой пресет с настройками волн и пены - и их
	var tun: Dictionary = water.get("tuning", {})
	water.erase("tuning")
	for key in tun:
		if key in TUNING_KEYS:
			set(key, float(tun[key]))
	var user := str(water.get("group", "")) == "user"     # WT11: свой пресет - со своей прозрачностью и взвесью
	water["clarity"] = float(water.get("clarity", 1.0)) if user else 1.0
	water["turbidity"] = float(water.get("turbidity", 1.0)) if user else 1.0
	water["temp"] = WaterHeat.clamp_temp(float(water.get("temp", 15.0)), float(water.get("salinity", 35.0)))
	water["temp_ref"] = float(water["temp"])
	bloom = 1.0
	_water_bump()


## Ручная правка одного параметра (пресет становится «custom»).
func set_water(key: String, value: Variant) -> void:
	_load_presets()
	if water.is_empty():
		set_water_preset("atlantic")
	water[key] = value
	if key == "deep" or key == "glow":
		water["art"] = 1.0
	if key == "salinity" or key == "temp":
		water["temp"] = WaterHeat.clamp_temp(float(water.get("temp", 15.0)), float(water.get("salinity", 35.0)))
	if key == "temp" or key == "plankton":
		bloom = bloom_target()
	_setting_water = true
	if water_preset != "custom":
		water_base = water_preset
	water_preset = "custom"
	water_custom = water.duplicate(true)
	_setting_water = false
	_water_bump()


## WT11: применить сохранённые со сценой ручные правки (water_custom).
func _apply_custom() -> void:
	_load_presets()
	water = water_custom.duplicate(true)
	water["temp"] = WaterHeat.clamp_temp(float(water.get("temp", 15.0)), float(water.get("salinity", 35.0)))
	if not water.has("temp_ref"):
		water["temp_ref"] = float(water["temp"])
	bloom = bloom_target()
	_water_bump()


# ---------------- WT11: свои пресеты ----------------

const USER_PRESETS_PATH := "res://presets/my_water.json"
const USER_GROUP := ["user", "My presets", "Свои", "Власні"]


## Сохранить текущую воду как свой пресет id (название name_ru) в res://presets/my_water.json - с настройками
## волн и пены (tuning); виден в списке пресетов (группа «Свои») у моря и водоёмов. Тот же id - заменить.
func save_user_preset(id: String, name_ru: String) -> Error:
	_load_presets()
	id = id.strip_edges().to_lower().replace(" ", "_")
	if id == "" or id == "custom" or (WATER_PRESETS.has(id) and str((WATER_PRESETS[id] as Dictionary).get("group", "")) != "user"):
		return ERR_INVALID_PARAMETER
	if water.is_empty():
		set_water_preset(water_preset)
	var d := {"id": id, "group": "user", "name": name_ru if name_ru != "" else id, "ru": name_ru if name_ru != "" else id,
		"uk": name_ru if name_ru != "" else id}
	for key in water:
		if key in ["id", "group", "name", "ru", "uk", "temp_ref", "tuning"]:
			continue
		d[key] = _json_value(water[key])
	var tun := {}
	for key in TUNING_KEYS:
		tun[key] = float(get(key))
	d["tuning"] = tun
	var j := _read_user_file()
	var arr: Array = j.get("presets", [])
	var replaced := false
	for i in arr.size():
		if str((arr[i] as Dictionary).get("id", "")) == id:
			arr[i] = d
			replaced = true
	if not replaced:
		arr.append(d)
	j["presets"] = arr
	if not DirAccess.dir_exists_absolute(USER_PRESETS_PATH.get_base_dir()):
		DirAccess.make_dir_recursive_absolute(USER_PRESETS_PATH.get_base_dir())
	var f := FileAccess.open(USER_PRESETS_PATH, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify(j, "\t"))
	f.close()
	reload_presets()
	TerraWater.forget_look(id)
	set_water_preset(id)
	return OK


## Удалить свой пресет id.
func delete_user_preset(id: String) -> Error:
	var j := _read_user_file()
	var arr: Array = j.get("presets", [])
	var keep := []
	for d in arr:
		if str((d as Dictionary).get("id", "")) != id:
			keep.append(d)
	if keep.size() == arr.size():
		return ERR_DOES_NOT_EXIST
	j["presets"] = keep
	var f := FileAccess.open(USER_PRESETS_PATH, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify(j, "\t"))
	f.close()
	reload_presets()
	TerraWater.forget_look(id)
	return OK


## Свои пресеты (id по порядку).
static func user_presets() -> Array:
	_load_presets()
	var out := []
	for id in WATER_ORDER:
		if str((WATER_PRESETS[id] as Dictionary).get("group", "")) == "user":
			out.append(id)
	return out


## Перечитать пресеты (встроенные + свои).
static func reload_presets() -> void:
	WATER_PRESETS.clear()
	WATER_ORDER.clear()
	WATER_GROUPS.clear()
	_load_presets()


static func _read_user_file() -> Dictionary:
	if not FileAccess.file_exists(USER_PRESETS_PATH):
		return {"presets": []}
	var j = JSON.parse_string(FileAccess.get_file_as_string(USER_PRESETS_PATH))
	return j if j is Dictionary else {"presets": []}


static func _json_value(v: Variant) -> Variant:
	if v is Color:
		return [v.r, v.g, v.b]
	if v is Vector3:
		return [v.x, v.y, v.z]
	if v is Dictionary:
		var o := {}
		for k in v:
			o[k] = _json_value(v[k])
		return o
	return v


func set_water_temp(t: float) -> void:
	water_temp_auto = false
	water_temp_rate = 0.0
	set_water("temp", t)


func water_temp() -> float:
	return float(water.get("temp", 15.0))


func freezing_point() -> float:
	return WaterHeat.freezing_point(float(water.get("salinity", 35.0)))


func bloom_target() -> float:
	return WaterHeat.bloom_factor(water_temp(), float(water.get("plankton", 0.0)),
		float(water.get("temp_ref", water.get("temp", 15.0))))


## W26: шаг теплового баланса на dt секунд игрового времени с погодой f.
func water_heat_step(dt: float, f: Dictionary) -> void:
	if water.is_empty() or dt <= 0.0:
		return
	var s := float(water.get("salinity", 35.0))
	var t0 := water_temp()
	var geo := clampf(float(water.get("geo", 0.0)), 0.0, 1.0)
	if geo > 0.0:
		var t_ref := float(water.get("temp_ref", t0))
		f = f.duplicate()
		f["geo"] = 0.0
		f["geo"] = geo * maxf(-float(WaterHeat.fluxes(t_ref, f)["net"]), 0.0)
	var t1 := WaterHeat.step(t0, s, depth, f, dt, water_density())
	water["temp"] = t1
	water_temp_rate = WaterHeat.rate(t1, s, depth, f, water_density()) * 3600.0
	if t1 <= WaterHeat.freezing_point(s) + 1e-4 and water_temp_rate < 0.0:
		water_temp_rate = 0.0
	bloom = WaterHeat.bloom_step(bloom, bloom_target(), dt)


func _heat_tick(delta: float) -> void:
	if paused or not water_temp_auto:
		water_temp_rate = 0.0
		return
	var f = heat_forcing.call() if heat_forcing.is_valid() else weather_forcing()
	if not (f is Dictionary) or (f as Dictionary).is_empty():
		water_temp_rate = 0.0
		return
	water_heat_step(delta * maxf(float(f.get("time_scale", 1.0)), 0.0), f)


func plankton_eff() -> float:
	return float(water.get("plankton", 0.0)) * bloom


func algae_eff() -> float:
	return float(water.get("algae", 0.0)) * WaterHeat.algae_factor(bloom)


func _water_bump() -> void:
	_look_to = _water_target()
	if _look.is_empty() or not is_inside_tree():
		_look = _look_to.duplicate()
		_look_t = 1.0
	else:
		_look_from = _look.duplicate()
		_look_t = 0.0
	water_version += 1
	water_changed.emit()


## Вид воды из настроек: смешение цветов со взвесью, коэффициенты, частицы (как Ocean._water_target).
func _water_target() -> Dictionary:
	var w := water
	var tb := float(w.get("turbidity", 1.0))
	var cl := maxf(float(w.get("clarity", 1.0)), 0.02)
	var stir := storm() * clampf(1.0 - depth / 60.0, 0.0, 1.0) * 0.5
	var conc := {"sand": (float(w.get("sand", 0.0)) + stir) * tb, "plankton": plankton_eff() * tb,
		"algae": algae_eff() * tb, "tannin": float(w.get("tannin", 0.0))}
	var pa := Vector3.ZERO
	var pb := Vector3.ZERO
	var pbr := Vector3.ZERO
	var ta := Vector3.ZERO
	var deep_c := Color(0, 0, 0, 0)
	var under_c := Color(0, 0, 0, 0)
	var speck := Color(0, 0, 0, 0)
	var size := 0.0
	var sink := 0.0
	var str_sum := 0.0
	var wts := Vector3.ZERO
	var keys := ["sand", "plankton", "algae", "tannin"]
	for i in keys.size():
		var key: String = keys[i]
		var c: float = conc[key]
		if c <= 0.0:
			continue
		var d: Dictionary = SUSPENDED[key]
		var bv: Vector3 = d["b"]
		if key == "tannin":
			ta += (d["a"] as Vector3) * c
		else:
			pa += (d["a"] as Vector3) * c
			pb += bv * c
			pbr += bv * (c * (1.0 - float(d["g"])))
			var sb := c * (bv.x + bv.y + bv.z) / 3.0
			speck += (d["speck"] as Color) * sb
			size += float(d["size"]) * sb
			sink += float(d["sink"]) * sb
			wts[i] = sb
		var strength := c * maxf((bv.x + bv.y + bv.z) / 3.0, 0.0) + (c * 0.9 if key == "tannin" else 0.0)
		deep_c += (d["deep"] as Color) * strength
		under_c += (d["under"] as Color) * strength
		str_sum += strength
	var kk := 1.0 - exp(-str_sum * 1.5)
	var deep: Color = w["deep"]
	var under: Color = w["under"]
	var glow: Color = w["glow"]
	var foam: Color = w["foam"]
	if str_sum > 1e-5:
		var dc := deep_c / str_sum
		var uc := under_c / str_sum
		deep = deep.lerp(Color(dc.r, dc.g, dc.b), kk)
		under = under.lerp(Color(uc.r, uc.g, uc.b), kk)
		glow = glow.lerp(Color(uc.r, uc.g, uc.b) * 1.3, kk * 0.8)
		foam = foam.lerp(Color(0.8, 0.72, 0.58), clampf(1.0 - exp(-conc["sand"] * 1.5), 0.0, 1.0) * 0.8)
	foam = FoamModel.foam_tint(foam, float(w.get("salinity", 35.0)), conc["tannin"])
	var ps := wts.x + wts.y + wts.z
	if ps > 0.0:
		speck /= ps
		size /= ps
		sink /= ps
		wts /= ps
	var a_all: Vector3 = ((w["absorb"] as Vector3) + ta + pa) / cl
	var br_all: Vector3 = ((w["scatter"] as Vector3) + pbr) / cl
	var pw := WaterOptics.phys_weight(str_sum, float(w.get("art", 0.0)))
	if pw > 0.0:
		var dl := WaterOptics.from_srgb(deep).lerp(WaterOptics.body_phys(a_all, br_all), pw)
		deep = WaterOptics.to_srgb(dl)
	deep.a = 1.0
	under.a = 1.0
	glow.a = 1.0
	foam.a = 1.0
	speck.a = 1.0
	return {"deep": deep, "under": under, "glow": glow, "foam": foam,
		"absorb": ((w["absorb"] as Vector3) + ta) / cl, "scatter": (w["scatter"] as Vector3) / cl,
		"pabs": pa / cl, "pscat": pb / cl, "wts": wts, "speck": speck,
		"pscat_r": pbr / cl, "wext": ((w["absorb"] as Vector3) + (w["scatter"] as Vector3)) / cl, "phys_w": pw,
		"speck_n": clampf(0.12 + ps * 0.5, 0.0, 0.85), "speck_size": maxf(size, 0.001), "sink": sink,
		"patch": float(w.get("patch", 0.5))}


## Текущий вид воды (с плавным переходом) - как Ocean.water_look.
func water_look() -> Dictionary:
	if _look.is_empty():
		if water.is_empty():
			set_water_preset("atlantic")
		_look = _water_target()
	return _look


func _water_step(delta: float) -> void:
	if _look_t >= 1.0 and not water.is_empty() and Engine.get_physics_frames() % 30 == 0:
		var t := _water_target()
		if absf(float(t["pscat"].x) - float(_look["pscat"].x)) > 0.002 or absf(float(t["pabs"].z) - float(_look["pabs"].z)) > 0.002:
			_look_from = _look.duplicate()
			_look_to = t
			_look_t = 0.0
	if _look_t >= 1.0:
		return
	_look_t = minf(_look_t + delta / WATER_BLEND, 1.0)
	var e := smoothstep(0.0, 1.0, _look_t)
	for key in _look_to:
		var a = _look_from.get(key, _look_to[key])
		var b = _look_to[key]
		if a is float or a is Vector3 or a is Color:
			_look[key] = lerp(a, b, e)
		else:
			_look[key] = b
	water_version += 1


func water_absorb() -> Vector3:
	var l := water_look()
	return (l["absorb"] as Vector3) + (l["pabs"] as Vector3)


func water_scatter() -> Vector3:
	var l := water_look()
	return (l["scatter"] as Vector3) + (l["pscat"] as Vector3)


func water_scatter_r() -> Vector3:
	return WaterOptics.coef_br(water_look())


## Плотность воды, кг/м3, по солёности и температуре (как Ocean.water_density).
func water_density() -> float:
	if water.is_empty():
		return 1025.0
	var s := float(water.get("salinity", 35.0))
	var t := clampf(float(water.get("temp", 15.0)), -20.0, 100.0)
	return fresh_density(t) + 0.78 * s - 0.00012 * s * s


## Плотность чистой воды, кг/м3, при t °C (Kell 1975).
static func fresh_density(t: float) -> float:
	var t2 := t * t
	var t3 := t2 * t
	return (999.83952 + 16.945176 * t - 7.9870401e-3 * t2 - 46.170461e-6 * t3 + 105.56302e-9 * t2 * t2
		- 280.54253e-12 * t2 * t3) / (1.0 + 16.879850e-3 * t)


## W24: пена по воде (FoamModel.water_foam): солёность и ПАВ.
func foam_water() -> Dictionary:
	var w := water
	var tb := float(w.get("turbidity", 1.0))
	var surf := FoamModel.surfactant_index(plankton_eff() * tb, algae_eff() * tb, float(w.get("tannin", 0.0)), depth)
	if w.has("surfactant"):
		surf = clampf(float(w["surfactant"]), 0.0, 1.0)
	return FoamModel.water_foam(float(w.get("salinity", 35.0)), surf, water_temp())


## Видимость под водой, м.
func water_visibility() -> float:
	var t := _water_target() if not water.is_empty() else water_look()
	var e := (t["absorb"] as Vector3) + (t["pabs"] as Vector3) + (t["scatter"] as Vector3) + (t["pscat"] as Vector3)
	return 3.0 / maxf(minf(e.x, minf(e.y, e.z)), 1e-3)


func set_water_visibility(m: float) -> void:
	var c := float(water["clarity"])
	var v1 := water_visibility() / maxf(c, 0.02)
	set_water("clarity", clampf(m / maxf(v1, 1e-3), 0.02, 50.0))


# ---------------- сохранение (как Ocean.save_state / load_state) ----------------

func save_state() -> Dictionary:
	return {"beaufort": beaufort, "wind_from": wind_from_target_deg(), "wave_height_override": wave_height_override,
		"depth": depth, "paused": paused, "time": time, "swell_boost": swell_boost, "swell_boost_dir": swell_boost_dir,
		"swell_dir": swell_dir, "wave_spread": wave_spread, "wave_cross": wave_cross, "chop_scale": chop_scale,
		"foam_scale": foam_scale, "body_gain": body_gain, "body_form": body_form, "foam_detail": foam_detail,
		"wave_facets": wave_facets, "wave_lean": wave_lean, "whitecap_scale": whitecap_scale, "water_preset": water_preset,
		"water": water.duplicate(true), "use_fft": use_fft, "foam_persistence": foam_persistence, "fetch_km": fetch_km,
		"water_temp_auto": water_temp_auto, "bloom": bloom, "sea_level": sea_level, "swell_scale": swell_scale}


func load_state(d: Dictionary) -> void:
	clear_wave_events()
	for key in ["wave_spread", "wave_cross", "chop_scale", "foam_scale", "body_gain", "body_form", "foam_detail", "wave_facets",
			"wave_lean", "whitecap_scale", "swell_boost", "swell_boost_dir", "swell_dir", "use_fft", "foam_persistence",
			"swell_scale"]:
		if d.has(key):
			set(key, d[key])
	if d.has("sea_level"):
		sea_level = float(d["sea_level"])
	_bank_ready = false            # сеттеры ниже - без пересчёта по одному
	depth = maxf(float(d.get("depth", depth)), 0.5)
	fetch_km = maxf(float(d.get("fetch_km", 0.0)), 0.0)
	wave_height_override = float(d.get("wave_height_override", -1.0))
	beaufort = clampf(float(d.get("beaufort", beaufort)), 0.0, 20.0)
	wind_from = float(d.get("wind_from", wind_from_target_deg()))
	_bank_ready = true
	time = float(d.get("time", time))
	_apply_wind_from(wind_from)
	snap_waves()
	beaufort_changed.emit(beaufort)
	_load_presets()
	if d.get("water") is Dictionary and not (d["water"] as Dictionary).is_empty():
		water = (d["water"] as Dictionary).duplicate(true)
		_setting_water = true
		water_preset = str(d.get("water_preset", "custom"))
		_setting_water = false
		if not water.has("temp_ref"):
			water["temp_ref"] = float(WATER_PRESETS.get(PRESET_ALIASES.get(water_preset, water_preset), water).get("temp", water.get("temp", 15.0)))
		water["temp"] = WaterHeat.clamp_temp(float(water.get("temp", 15.0)), float(water.get("salinity", 35.0)))
		bloom = float(d["bloom"]) if d.has("bloom") else bloom_target()
		_look = {}
		_water_bump()
	water_temp_auto = bool(d.get("water_temp_auto", true))
	water_temp_rate = 0.0
	paused = bool(d.get("paused", false))


## К начальному состоянию: ветер, волны, зыбь, глубина, пауза, настройки формы волн и пены.
func reset() -> void:
	paused = false
	_splash_q.clear()
	frame_splashes.clear()
	clear_wave_events()
	_bank_ready = false
	wave_height_override = -1.0
	depth = 4000.0
	fetch_km = 0.0
	beaufort = 5.0
	wind_from = 225.0
	_bank_ready = true
	rogue_active = false
	swell_boost = 0.0
	swell_scale = 1.0
	swell_dir = Vector2(0.0, 1.0).rotated(deg_to_rad(25.0))
	_build_bank(1234)
	_bank_angle = PI * 0.5
	wind_angle = PI * 0.5
	wind_dir = Vector2(0.0, 1.0)
	for key in _tuning_defaults:
		set(key, _tuning_defaults[key])
	_apply_wind_from(wind_from)
	snap_waves()
	beaufort_changed.emit(beaufort)
	water_temp_auto = true
	water_temp_rate = 0.0
	set_water_preset("atlantic")


## Волны сразу по цели (без набора за минуты): загрузка, редактор.
func snap_waves() -> void:
	wind_angle = wind_angle_target
	wind_dir = Vector2(cos(wind_angle), sin(wind_angle))
	_rotate_bank()
	_update_targets()
	for i in TOTAL_WAVES:
		amp[i] = amp_target[i]
	_update_q()
	_push_core()


# ---------------- W21: всплески и дальние события ----------------

static func splash_amplitude(radius: float, energy: float, rho := 1025.0) -> float:
	var r := maxf(radius, 0.1)
	var a := sqrt(maxf(2.0 * SPLASH_WAVE_SHARE * energy, 0.0) / (rho * 9.81 * PI * r * r))
	return minf(a, minf(4.0, 0.8 * r))


## Удар о воду: pos - точка, radius - размер пятна, м, energy - Дж. Пена (карта пены) - в следующем кадре;
## сильный (WaveEvents.RING_MIN_ENERGY) - дальнее кольцо волн; сигналы splashed / splash_effects.
func splash(pos: Vector3, radius: float, energy: float, fx := true) -> void:
	var a := splash_amplitude(radius, energy, water_density())
	if a < 0.005:
		return
	if _splash_q.size() >= 32:
		_splash_q.pop_front()
	_splash_q.append(Vector4(pos.x, pos.z, maxf(radius, 0.3), a))
	# W21-2: вне ближней сетки - кольцо волновых частиц, сильный удар - дальнее кольцо (как Ocean)
	if not near_contains(pos, radius):
		if energy >= WaveEvents.RING_MIN_ENERGY:
			ring_event(pos, energy)
		elif wave_particles != null and is_instance_valid(wave_particles):
			wave_particles.queue_ring(pos, maxf(radius, 0.3), a)
	splashed.emit(pos, radius, energy)
	if fx:
		splash_effects.emit(pos, radius, energy)


## Точка (с запасом margin) внутри работающей ближней сетки - её волны считает сетка.
func near_contains(pos: Vector3, margin := 0.0) -> bool:
	if near == null or not is_instance_valid(near) or not near.gpu_ready:
		return false
	var sp: Vector4 = near.shader_params()
	if sp.w < 0.5:
		return false
	var m := 20.0 + margin * 3.0
	return pos.x > sp.x + m and pos.z > sp.y + m and pos.x < sp.x + sp.z - m and pos.z < sp.y + sp.z - m


## Источник волновых частиц (кильватер Кельвина и носовая волна): узел (входит в группу wave_emitters, у него
## метод wave_emitter_state() -> словарь) или словарь состояния: pos (Vector3/Vector2, сцена), vel (Vector3) или fwd
## (Vector2) + speed (м/с), length, beam (м), draft (м) или displacement (т), необязательно foam (0..1). Возвращает id.
func add_wave_emitter(e: Variant) -> int:
	if e is Node:
		var nd := e as Node
		if not nd.is_in_group(&"wave_emitters"):
			nd.add_to_group(&"wave_emitters")
		return nd.get_instance_id()
	if e is Dictionary:
		var id := _wave_emitter_next
		_wave_emitter_next += 1
		_wave_emitters[id] = (e as Dictionary).duplicate()
		return id
	push_warning("TerraOcean.add_wave_emitter: нужен узел или словарь")
	return 0


## Обновить словарь источника (слиянием: можно передавать только pos/vel).
func update_wave_emitter(id: int, d: Dictionary) -> void:
	if _wave_emitters.has(id):
		(_wave_emitters[id] as Dictionary).merge(d, true)


func remove_wave_emitter(e: Variant) -> void:
	if e is Node:
		(e as Node).remove_from_group(&"wave_emitters")
	elif _wave_emitters.has(int(e)):
		_wave_emitters.erase(int(e))


## Все источники сейчас: [{id, ...словарь состояния}] - узлы группы wave_emitters и словари.
func wave_emitters() -> Array:
	var out: Array = []
	var tree := get_tree() if is_inside_tree() else null
	if tree:
		for nd in tree.get_nodes_in_group(&"wave_emitters"):
			if nd.has_method(&"wave_emitter_state"):
				var d: Dictionary = nd.wave_emitter_state()
				if not d.is_empty():
					d = d.duplicate()
					d["id"] = nd.get_instance_id()
					out.append(d)
	for id in _wave_emitters:
		var d: Dictionary = (_wave_emitters[id] as Dictionary).duplicate()
		d["id"] = id
		out.append(d)
	return out


## Физика видит ближнюю сетку (поток прочитан с GPU).
func near_active() -> bool:
	return near_physics and near != null and is_instance_valid(near) and near.phys_ready()


## W21-2: физика видит поле волновых частиц (прочитано с GPU).
func wp_active() -> bool:
	return wave_physics and wave_particles != null and is_instance_valid(wave_particles) and wave_particles.phys_ready()


## Дальнее кольцо (Коши-Пуассон) в точке pos, энергия Дж.
func ring_event(pos: Vector3, energy: float, t0 := NAN, radius := -1.0) -> void:
	var r := radius if radius > 0.0 else WaveEvents.ring_radius(energy)
	var a := WaveEvents.ring_amplitude(energy, r, water_density())
	if a < 0.005:
		return
	if ring_events.size() >= WaveEvents.MAX_RINGS:
		ring_events.pop_front()
	ring_events.append([Vector4(pos.x, pos.z, time if is_nan(t0) else t0, -a), Vector4(r, 0.0, 0.0, 0.0)])


## Длинная волна (крючок цунами): высота amp, длина wavelength, по dir из точки origin.
func trigger_long_wave(p_amp: float, wavelength: float, p_dir: Vector2, origin: Vector2, sigma := -1.0) -> void:
	long_wave = WaveEvents.make_long_wave(p_amp, wavelength, p_dir, origin, time, sigma if sigma > 0.0 else wavelength, maxf(depth, 0.5))


func clear_wave_events() -> void:
	ring_events.clear()
	long_wave = {}


## Кольца для шейдеров: [a (4), b (4), число] (как Ocean.ring_uniforms).
func ring_uniforms(foam_only := false) -> Array:
	var a := PackedVector4Array()
	var b := PackedVector4Array()
	a.resize(WaveEvents.MAX_RINGS)
	b.resize(WaveEvents.MAX_RINGS)
	var t := render_time()
	var h := maxf(depth, 0.5)
	var n := 0
	for ev in ring_events:
		var ea: Vector4 = ev[0]
		var eb: Vector4 = ev[1]
		var tau := t - ea.z
		if tau <= 0.0:
			continue
		if foam_only and WaveEvents.ring_peak_bound(tau, ea.w, eb.x, h) * sqrt(3.0) / eb.x < 0.1:
			continue
		var r_lim := WaveEvents.ring_reach(tau, eb.x, h)
		a[n] = ea
		b[n] = Vector4(eb.x, r_lim.x, r_lim.y, 0.0)
		n += 1
	return [a, b, n]


func long_wave_uniforms() -> Array:
	return WaveEvents.long_wave_uniforms(long_wave)


func _events_step(delta: float) -> void:
	_events_t += delta
	if _events_t < 1.0:
		return
	_events_t = 0.0
	var keep: Array = []
	for ev in ring_events:
		var ea: Vector4 = ev[0]
		var eb: Vector4 = ev[1]
		var tau := time - ea.z
		if tau < WaveEvents.RING_LIFE and WaveEvents.ring_peak_bound(tau, ea.w, eb.x, maxf(depth, 0.5)) >= WaveEvents.RING_A_MIN:
			keep.append(ev)
	ring_events = keep
	if not long_wave.is_empty():
		var o: Vector2 = long_wave["origin"]
		var d: Vector2 = long_wave["dir"]
		var front := o + d * float(long_wave["c"]) * (time - float(long_wave["t0"]))
		if (storm_center - front).dot(d) < -(20000.0 + 6.0 * float(long_wave["sigma"])):
			long_wave = {}


# ---------------- ветер и высота волн (как Ocean) ----------------

## м/с на высоте 10 м по шкале Бофорта.
func wind_speed() -> float:
	return 0.836 * pow(maxf(beaufort, 0.0), 1.5)


## SB4.2 (06.11): состояние моря - не выше SEA_BF_MAX баллов (ветер панели до 75 м/с давал Hs 20 м при длине 185 м -
## крутизна 0.11, петли по всему морю; у настоящего урагана Hs 12-16 м при длине 300-500 м). Ветер выше - тот же
## 12-балльный шторм (Mariner: его верх), брызги, дрейф и срыв пены - по настоящему ветру.
const SEA_BF_MAX := 12.0


func sea_beaufort() -> float:
	return minf(maxf(beaufort, 0.0), SEA_BF_MAX)


## Ветер для спектра волн, м/с (не выше SEA_BF_MAX баллов).
func sea_wind_speed() -> float:
	return 0.836 * pow(sea_beaufort(), 1.5)


## Бофорт по скорости ветра, м/с (обратная к wind_speed).
static func beaufort_for_speed(mps: float) -> float:
	return pow(maxf(mps, 0.0) / 0.836, 2.0 / 3.0)


## Ветер в м/с (пересчёт в баллы Бофорта).
func set_wind_speed(mps: float) -> void:
	beaufort = beaufort_for_speed(mps)


## «Сила шторма» 0..1 (пена, острота).
func storm() -> float:
	return clampf((current_beaufort() - 3.0) / 8.0, 0.0, 1.0)


## Бофорт по текущим волнам (визуал растёт вместе с морем).
func current_beaufort() -> float:
	var hs := significant_height() / sea_limit_ratio()
	var b := 0.0
	for i in 25:
		var bb := i * 0.5
		if hs_for_beaufort(bb) <= hs:
			b = bb
	return b


func set_beaufort(b: float) -> void:
	beaufort = b


## Ветер «с пеленга» (метео): 0 - с севера (-Z), 90 - с востока (+X). Старое ветровое море уходит в зыбь.
func set_wind_from(bearing_deg: float) -> void:
	var to := deg_to_rad(bearing_deg + 180.0)
	var v := Vector2(sin(to), -cos(to))
	var new_angle := atan2(v.y, v.x)
	var diff := absf(wrapf(new_angle - wind_angle, -PI, PI))
	if diff > deg_to_rad(25.0) and not _instant():
		var hs_old := significant_height()
		if hs_old * 0.7 > swell_boost:
			swell_boost = hs_old * 0.7
			swell_boost_dir = wind_dir
			swell_lam = clampf(sea_peak_wavelength() * 1.6, 120.0, 320.0)
	wind_angle_target = wind_angle + wrapf(new_angle - wind_angle, -PI, PI)
	if wind_from != fposmod(bearing_deg, 360.0):
		_bank_ready = false
		wind_from = bearing_deg
		_bank_ready = true


## Цель ветра без зыби (загрузка, сцена).
func _apply_wind_from(bearing_deg: float) -> void:
	var to := deg_to_rad(bearing_deg + 180.0)
	var v := Vector2(sin(to), -cos(to))
	wind_angle_target = atan2(v.y, v.x)


## В редакторе, на паузе и до готовности (загрузка сцены) ветер и волны - сразу по цели.
func _instant() -> bool:
	return paused or Engine.is_editor_hint() or not _ready_done


func wind_from_deg() -> float:
	return fposmod(rad_to_deg(atan2(wind_dir.x, -wind_dir.y)) + 180.0, 360.0)


func wind_from_target_deg() -> float:
	var v := Vector2(cos(wind_angle_target), sin(wind_angle_target))
	return fposmod(rad_to_deg(atan2(v.x, -v.y)) + 180.0, 360.0)


## Параметры зыби для FFT: направление, Hs, длина волны пика (× swell_scale).
func swell_params() -> Array:
	var hs := target_hs()
	var base := 0.12 * hs + 0.15
	if swell_boost > base:
		return [swell_boost_dir, swell_boost * swell_scale, swell_lam]
	return [swell_dir, base * swell_scale, 230.0]


func significant_height() -> float:
	var s := 0.0
	for i in WAVE_COUNT:
		s += amp[i] * amp[i]
	return 4.0 * sqrt(s * 0.5)


func amp_sum() -> float:
	var s := 0.0
	for i in WAVE_COUNT:
		s += amp[i]
	return s


func peak_wavelength_for(u: float) -> float:
	return 5.0 + 2.4 * u


# W24 (WX1): разгон - JONSWAP (Hasselmann et al. 1973; CEM)
const FETCH_HS_K := 1.6e-3
const FETCH_FP_K := 3.5
const FETCH_FP_PM := 0.13


static func fetch_hs(u: float, x_km: float) -> float:
	if x_km <= 0.0:
		return INF
	var uu := maxf(u, 0.5)
	var x := x_km * 1000.0
	return minf(FETCH_HS_K * uu * sqrt(x / G), 0.243 * uu * uu / G)


static func fetch_peak_wavelength(u: float, x_km: float) -> float:
	if x_km <= 0.0:
		return INF
	var uu := maxf(u, 0.5)
	var xd := G * x_km * 1000.0 / (uu * uu)
	var fp := maxf(FETCH_FP_K * G / uu * pow(xd, -0.33), FETCH_FP_PM * G / uu)
	return maxf(G / (TAU * fp * fp), 2.0)


func sea_peak_wavelength() -> float:
	var u := maxf(sea_wind_speed(), 0.5)
	return minf(peak_wavelength_for(u), fetch_peak_wavelength(u, fetch_km))


func sea_hs_deep() -> float:
	return minf(hs_for_beaufort(sea_beaufort()), fetch_hs(sea_wind_speed(), fetch_km))


func sea_limit_ratio() -> float:
	if wave_height_override >= 0.0:
		return 1.0
	var h0 := hs_for_beaufort(beaufort)
	if h0 <= 1e-3:
		return 1.0
	return clampf(target_hs() / h0, 0.05, 1.0)


func set_fetch(km: float) -> void:
	fetch_km = km


func hs_for_beaufort(b: float) -> float:
	var u := 0.836 * pow(maxf(b, 0.0), 1.5)
	var hs := 0.016 * u * u
	return minf(minf(hs, peak_wavelength_for(u) / 8.0), 20.0)


func _build_bank(seed_value: int) -> void:
	_rng.seed = seed_value
	dir.resize(TOTAL_WAVES)
	k.resize(TOTAL_WAVES)
	omega.resize(TOTAL_WAVES)
	phase.resize(TOTAL_WAVES)
	amp.resize(TOTAL_WAVES)
	amp_target.resize(TOTAL_WAVES)
	q.resize(TOTAL_WAVES)
	lambda_m.resize(TOTAL_WAVES)
	var base_angle := atan2(wind_dir.y, wind_dir.x)
	for i in TOTAL_WAVES:
		var lam: float
		var spread: float
		if i >= WAVE_COUNT:
			lam = 2.2 * pow(12.0 / 2.2, float(i - WAVE_COUNT) / float(TOTAL_WAVES - WAVE_COUNT - 1))
			lam *= _rng.randf_range(0.9, 1.1)
			spread = deg_to_rad(85.0)
		elif i < 10:
			lam = 8.0 * pow(130.0 / 8.0, float(i) / 9.0)
			lam *= _rng.randf_range(0.93, 1.07)
			spread = deg_to_rad(lerpf(70.0, 30.0, float(i) / 9.0))
		else:
			lam = 165.0 if i == 10 else 230.0
			spread = 0.0
		var a := base_angle + _rng.randf_range(-spread, spread)
		if i == 10:
			a = base_angle + deg_to_rad(28.0)
		elif i == 11:
			a = base_angle - deg_to_rad(17.0)
		dir[i] = Vector2(cos(a), sin(a))
		lambda_m[i] = lam
		k[i] = TAU / lam
		omega[i] = sqrt(G * k[i])
		phase[i] = _rng.randf_range(0.0, TAU)
		amp[i] = 0.0


## Целевая значительная высота: по ветру (разгон, TMA на мелководье) или вручную, не выше предела обрушения.
func target_hs() -> float:
	if wave_height_override >= 0.0:
		return minf(wave_height_override, OceanFFT.BREAK_HS * maxf(depth, 0.5))
	var wp := sqrt(G * TAU / sea_peak_wavelength())
	return OceanFFT.depth_limited_hs(sea_hs_deep(), wp, 3.3, depth)


func set_wave_height(hs: float) -> void:
	wave_height_override = hs


func set_depth(d: float) -> void:
	depth = d


## Глубина воды по месту, м (координаты сцены; на суше < 0 - минус высота над уровнем моря); без рельефа -
## глобальная depth.
func depth_at(x: float, z: float) -> float:
	if depth_map != null and depth_map.valid():
		var o := _origin_offset()
		return -depth_map.height_at(x + o.x, z + o.y, maxf(depth, 0.5))
	return depth


## Прямоугольник карты рельефа для шейдеров (координаты сцены): (начало x, z, размер м, N точек); нет - нули.
func land_rect() -> Vector4:
	if depth_map == null or not depth_map.valid() or land_tex == null:
		return Vector4.ZERO
	var o := _origin_offset()
	return Vector4(depth_map.x0 - o.x, depth_map.z0 - o.y, depth_map.size_m(), float(depth_map.n))


## WT9: снимок карты рельефа для потока (прибой), координаты сцены; пусто - карты нет.
func depth_snapshot() -> Dictionary:
	if depth_map == null or not depth_map.valid():
		return {}
	return depth_map.snapshot(world_offset())


func _update_targets() -> void:
	var u := maxf(sea_wind_speed(), 0.5)
	var lam_p := sea_peak_wavelength()
	var wp := sqrt(G * TAU / lam_p)
	var hs := target_hs()
	var weights := PackedFloat32Array()
	weights.resize(10)
	var wsum := 0.0
	for i in 10:
		var w := omega[i]
		var r := wp / w
		var s := pow(w / wp, -5.0) * exp(-1.25 * pow(r, 4.0))
		var sigma := 0.07 if w <= wp else 0.09
		var gamma := pow(3.3, exp(-pow(w - wp, 2.0) / (2.0 * sigma * sigma * wp * wp)))
		weights[i] = s * gamma * w
	var wmax := 0.0
	for i in 10:
		wmax = maxf(wmax, weights[i])
	for i in 10:
		weights[i] = maxf(weights[i], wmax * 0.07)
		wsum += weights[i]
	var sea_energy := hs * hs / 8.0 * 0.92
	for i in 10:
		amp_target[i] = sqrt(maxf(sea_energy * weights[i] / maxf(wsum, 1e-6), 0.0)) if wsum > 0.0 else 0.0
	var swell := (0.12 * hs + 0.15) * swell_scale
	amp_target[10] = swell
	amp_target[11] = swell * 0.8
	var chop := clampf(u / 25.0, 0.1, 1.2)
	for i in range(WAVE_COUNT, TOTAL_WAVES):
		amp_target[i] = lambda_m[i] / 45.0 * chop
	steepness = lerpf(0.35, 0.85, clampf((sea_beaufort() - 3.0) / 8.0, 0.0, 1.0))


func _update_q() -> void:
	for i in TOTAL_WAVES:
		var ka := k[i] * amp[i]
		q[i] = clampf(steepness / maxf(ka * TOTAL_WAVES, 1e-4), 0.0, 1.0)


# ---------------- шаг моря ----------------

func _physics_process(delta: float) -> void:
	if Engine.is_editor_hint() and (not editor_preview or editor_flat):
		return
	check_origin()
	_weather_tick()
	_heat_tick(delta)
	_water_step(delta)
	if not paused:
		_events_step(delta)
	if _instant():
		# настройки применяются сразу: ветер повёрнут, волны по цели; в редакторе время идёт (просмотр), на паузе - нет
		if absf(wind_angle_target - wind_angle) > 1e-4 or _amps_differ():
			wind_angle = wind_angle_target
			wind_dir = Vector2(cos(wind_angle), sin(wind_angle))
			_rotate_bank()
			for i in TOTAL_WAVES:
				amp[i] = amp_target[i]
			_update_q()
		if paused:
			_push_core()
			return
		time += delta
		_push_core()
		return
	time += delta
	var dw := wind_angle_target - wind_angle
	if absf(dw) > 1e-4:
		wind_angle += clampf(dw, -wind_turn_rate * delta, wind_turn_rate * delta)
		wind_dir = Vector2(cos(wind_angle), sin(wind_angle))
	_rotate_bank()
	swell_dir = swell_dir.slerp(wind_dir.rotated(deg_to_rad(25.0)), 1.0 - exp(-delta / 1200.0))
	swell_boost *= exp(-delta / 900.0)
	for i in TOTAL_WAVES:
		var tau := 3.0 + lambda_m[i] * 0.18
		amp[i] = lerpf(amp[i], amp_target[i], 1.0 - exp(-delta / tau))
	_update_q()
	_push_core()


func _rotate_bank() -> void:
	if absf(wind_angle - _bank_angle) > 1e-3:
		var da := wind_angle - _bank_angle
		for i in TOTAL_WAVES:
			dir[i] = dir[i].rotated(da)
		_bank_angle = wind_angle


func _amps_differ() -> bool:
	for i in TOTAL_WAVES:
		if absf(amp[i] - amp_target[i]) > 1e-4:
			return true
	return false


## Параметры моря -> C++ ядро (раз в тик, до тел).
func _push_core() -> void:
	if core == null:
		return
	var fa := fft_active()
	core.set_state(time, sea_level, storm_center, storm_radius, storm_far, fa)
	core.set_gerstner(shader_waves(), shader_waves2(), WAVE_COUNT)
	core.set_rogue(rogue_active, Vector4(rogue_dir.x, rogue_dir.y, rogue_k, rogue_omega),
		Vector4(rogue_origin.x, rogue_origin.y, rogue_t0, rogue_cg),
		Vector4(rogue_amp_max, rogue_phase, rogue_sigma_l, rogue_sigma_c),
		Vector4(rogue_q, rogue_focus.x, rogue_focus.y, 0.0 if rogue_curl_on else ROGUE_LEAN))
	if fa:
		for c in 2:
			var t: float = fft.phys_time[c]
			if t != _core_fft_t[c]:
				_core_fft_t[c] = t
				core.set_fft(c, fft.phys_data[c], OceanFFT.P, OceanFFT.TILE[c], t)
	if core.has_method(&"set_near"):
		if near_active():
			if near.phys_version != _core_near_v:
				_core_near_v = near.phys_version
				near._mutex.lock()
				core.set_near(near.phys_bytes, near.phys_n, near.phys_cell, near.phys_origin, near.phys_time)
				near._mutex.unlock()
		elif _core_near_v != -2:
			_core_near_v = -2
			core.set_near(PackedByteArray(), 0, 1.0, Vector2.ZERO, 0.0)
	if core.has_method(&"set_wave_field"):
		if wp_active():
			if wave_particles.phys_version != _core_wp_v:
				_core_wp_v = wave_particles.phys_version
				wave_particles._mutex.lock()
				for l in 2:
					core.set_wave_field(l, wave_particles.phys_bytes[l], wave_particles.phys_n[l], wave_particles.phys_texel[l],
						wave_particles.phys_origin[l], wave_particles.phys_time[l])
				wave_particles._mutex.unlock()
		elif _core_wp_v != -2:
			_core_wp_v = -2
			for l in 2:
				core.set_wave_field(l, PackedByteArray(), 0, 1.0, Vector2.ZERO, 0.0)
	if core.has_method(&"set_rogue_focus"):
		core.set_rogue_focus(rogue_focus_len)
	if core.has_method(&"set_events"):
		var rv := PackedVector4Array()
		for ev in ring_events:
			rv.append(ev[0])
			rv.append(ev[1])
		var lw := long_wave_uniforms()
		core.set_events(rv, maxf(depth, 0.5), lw[0], lw[1], lw[2])


## Время для рендера: интерполяция между тиками физики (как тела).
func render_time() -> float:
	if paused:
		return time
	var dt := 1.0 / float(Engine.physics_ticks_per_second)
	return time - dt + Engine.get_physics_interpolation_fraction() * dt


func envelope(px: float, pz: float) -> float:
	var d := Vector2(px, pz).distance_to(storm_center)
	var t := clampf((d - storm_radius * 0.5) / (storm_radius * 0.5), 0.0, 1.0)
	t = t * t * (3.0 - 2.0 * t)
	return lerpf(1.0, storm_far, t)


## Смещение точки невозмущённой поверхности p (Герстнер). Возвращает (dx, dy, dz).
func displacement(px: float, pz: float, t: float) -> Vector3:
	var env := envelope(px, pz)
	var dx := 0.0
	var dy := 0.0
	var dz := 0.0
	for i in WAVE_COUNT:
		var a := amp[i] * env
		if a < 0.002:
			continue
		var d := dir[i]
		var th := k[i] * (d.x * px + d.y * pz) - omega[i] * t + phase[i]
		var c := cos(th)
		var qa := q[i] * a
		dx += qa * d.x * c
		dz += qa * d.y * c
		dy += a * sin(th)
	return Vector3(dx, dy, dz)


func rogue_center(t: float) -> Vector2:
	return rogue_origin + rogue_dir * rogue_cg * (t - rogue_t0)


func rogue_gain(t: float) -> float:
	var fade := clampf((t - rogue_t0) / 25.0, 0.0, 1.0)
	var c := rogue_center(t)
	var dist := (rogue_focus - c).dot(rogue_dir)
	var fl := maxf(rogue_focus_len, 0.05)
	var raw := lerpf(0.3, 1.0, exp(-pow(dist / (900.0 * fl), 2.0))) if dist >= 0.0 else exp(-pow(dist / (1500.0 * fl), 2.0))
	return raw * fade * fade * (3.0 - 2.0 * fade)


func rogue_spill(t: float) -> float:
	# гребень с записью языка (rogue_curl_on) ломается по записи: наклон и осыпь обливной волны уводили бы гребень
	# вперёд из-под языка (LEAN * a, десятки метров)
	if not rogue_active or rogue_curl_on:
		return 0.0
	return smoothstep(0.8, 1.0, rogue_gain(t))


func rogue_lean(t: float) -> float:
	return ROGUE_LEAN * rogue_spill(t)


## Пакет волны-убийцы: смещение -> _r_d, скорость -> _r_v (как Ocean._rogue_eval).
func _rogue_eval(px: float, pz: float, t: float) -> void:
	_r_d = Vector3.ZERO
	_r_v = Vector3.ZERO
	_r_j = 1.0
	if not rogue_active:
		return
	var c := rogue_center(t)
	var rel := Vector2(px, pz) - c
	var s_l := rel.dot(rogue_dir)
	var s_c := rel.dot(Vector2(-rogue_dir.y, rogue_dir.x))
	var env := exp(-0.5 * (s_l * s_l / (rogue_sigma_l * rogue_sigma_l) + s_c * s_c / (rogue_sigma_c * rogue_sigma_c)))
	if env < 1e-3:
		return
	var a := rogue_amp_max * rogue_gain(t) * env
	var th := rogue_k * (rogue_dir.x * px + rogue_dir.y * pz) - rogue_omega * t + rogue_phase
	var co := cos(th)
	var si := sin(th)
	var qa := rogue_q * a
	var s2 := 0.5 * rogue_k * a * a
	var lean := rogue_lean(t) * a * 0.5
	var dx := qa * co + lean * (1.0 + si)
	_r_d = Vector3(dx * rogue_dir.x, a * si - s2 * cos(2.0 * th), dx * rogue_dir.y)
	var aw := a * rogue_omega
	var vh := rogue_q * aw * si - lean * rogue_omega * co
	_r_v = Vector3(vh * rogue_dir.x, -aw * co - 2.0 * s2 * rogue_omega * sin(2.0 * th), vh * rogue_dir.y)
	_r_j = 1.0 - rogue_k * qa * si + rogue_k * lean * co


var _inv_x := 0.0
var _inv_z := 0.0


func _invert_step(px: float, pz: float, x: float, z: float, ox: float, oz: float) -> void:
	var rx := px + ox + _r_d.x - x
	var rz := pz + oz + _r_d.z - z
	if not rogue_active:
		_inv_x = px - rx
		_inv_z = pz - rz
		return
	var dx := float(rogue_dir.x)
	var dz := float(rogue_dir.y)
	var along := rx * dx + rz * dz
	var j := maxf(_r_j, 0.2)
	_inv_x = px - (rx - along * dx) - along * dx / j
	_inv_z = pz - (rz - along * dz) - along * dz / j


var sample_count := 0


## Высота воды и скорость частиц в точке (x, z) сцены: out_height, out_velocity (как Ocean.sample). Горизонтальное
## смещение волн обращается итерациями (p = q - D(p)). near_k - доля ближней сетки (крючок W21).
func sample(x: float, z: float, _near_k := 1.0) -> void:
	sample_count += 1
	if use_core and core != null and not _core_stale():
		var v: Vector4 = core.sample(x, z) if _near_k == 1.0 or not core.has_method(&"sample_k") else core.sample_k(x, z, _near_k)
		out_height = v.x
		out_velocity = Vector3(v.y, v.z, v.w)
		return
	if fft_active():
		_sample_fft(x, z)
		_near_add(_near_p.x, _near_p.y, _near_k)
		_far_add(_near_p.x, _near_p.y, _near_k)
		_surf_add(_near_p.x, _near_p.y)
		return
	var t := time
	var px := x
	var pz := z
	for it in 4:
		var d := displacement(px, pz, t)
		_rogue_eval(px, pz, t)
		_invert_step(px, pz, x, z, d.x, d.z)
		px = _inv_x
		pz = _inv_z
	_rogue_eval(px, pz, t)
	_near_p = Vector2(px, pz)
	var env := envelope(px, pz)
	var h := 0.0
	var vx := 0.0
	var vy := 0.0
	var vz := 0.0
	for i in WAVE_COUNT:
		var a := amp[i] * env
		if a < 0.002:
			continue
		var d := dir[i]
		var th := k[i] * (d.x * px + d.y * pz) - omega[i] * t + phase[i]
		var c := cos(th)
		var s := sin(th)
		var aw := a * omega[i]
		h += a * s
		vy -= aw * c
		var qaw := q[i] * aw * s
		vx += qaw * d.x
		vz += qaw * d.y
	out_height = sea_level + h + _r_d.y
	out_velocity = Vector3(vx, vy, vz) + _r_v
	_near_add(px, pz, _near_k)
	_far_add(px, pz, _near_k)
	_surf_add(px, pz)


var _near_p := Vector2.ZERO


## WT9: каскады в ядре сняты до сдвига начала (чтение с GPU в пути) - выборка GDScript (учитывает смещение).
func _core_stale() -> bool:
	if not fft_active():
		return false
	return fft.phys_off[0] != _world_off or fft.phys_off[1] != _world_off


## W21: ближняя сетка в невозмущённой точке (px, pz) - к out_height / out_velocity с множителем k (тело в своём
## следе). Высота досчитывается на возраст данных по vy. Повторяет OceanModel::near_raw (C++).
func _near_add(px: float, pz: float, k: float) -> void:
	if k <= 0.0 or not near_active():
		return
	var r := near_raw(near.phys_bytes, near.phys_n, near.phys_cell, near.phys_origin, px, pz)
	if r.w <= 0.0:
		return
	var age := clampf(time - near.phys_time, -0.1, 0.25)
	var w := k * r.w
	out_height += (r.x + _near_vy * age) * w
	out_velocity += Vector3(_near_vx, _near_vy, _near_vz) * w


## Прибой (запасной путь без C++): высота и скорость воды прибоя в невозмущённой точке (SurfZone.surf_phys).
func _surf_add(px: float, pz: float) -> void:
	if surf_zone == null or not is_instance_valid(surf_zone) or not surf_zone.active():
		return
	var s4: Vector4 = surf_zone.surf_phys(Vector2(px, pz), time)
	out_height += s4.x
	out_velocity += Vector3(s4.y, s4.z, s4.w)


var _near_vx := 0.0
var _near_vy := 0.0
var _near_vz := 0.0


## W21-2: билинейная выборка уровня поля частиц (half float RG: h, vy; как текстура с clamp): (h, vy); вне окна - 0.
static func wp_raw(b: PackedByteArray, nn: int, tx: float, o: Vector2, px: float, pz: float) -> Vector2:
	if nn <= 0 or b.size() < nn * nn * 4:
		return Vector2.ZERO
	var size := nn * tx
	var ux := (px - o.x) / size
	var uz := (pz - o.y) / size
	if ux <= 0.0 or uz <= 0.0 or ux >= 1.0 or uz >= 1.0:
		return Vector2.ZERO
	var fx := (px - o.x) / tx - 0.5
	var fz := (pz - o.y) / tx - 0.5
	var x0 := floori(fx)
	var z0 := floori(fz)
	var wx := fx - x0
	var wz := fz - z0
	var xa := clampi(x0, 0, nn - 1)
	var xb := clampi(x0 + 1, 0, nn - 1)
	var za := clampi(z0, 0, nn - 1)
	var zb := clampi(z0 + 1, 0, nn - 1)
	var r := Vector2.ZERO
	for ch in 2:
		var a00 := b.decode_half((za * nn + xa) * 4 + ch * 2)
		var a10 := b.decode_half((za * nn + xb) * 4 + ch * 2)
		var a01 := b.decode_half((zb * nn + xa) * 4 + ch * 2)
		var a11 := b.decode_half((zb * nn + xb) * 4 + ch * 2)
		r[ch] = lerpf(lerpf(a00, a10, wx), lerpf(a01, a11, wx), wz)
	return r


## Билинейная выборка потока ближней сетки (half float RGBA: h, vy, vx, vz): (h, -, -, вес края 0..1), скорости -
## в _near_vx/vy/vz. Вне сетки вес 0.
func near_raw(b: PackedByteArray, nn: int, c: float, o: Vector2, px: float, pz: float) -> Vector4:
	_near_vx = 0.0
	_near_vy = 0.0
	_near_vz = 0.0
	if nn <= 0 or b.size() < nn * nn * 8:
		return Vector4.ZERO
	var size := nn * c
	var ux := (px - o.x) / size
	var uz := (pz - o.y) / size
	if ux <= 0.0 or uz <= 0.0 or ux >= 1.0 or uz >= 1.0:
		return Vector4.ZERO
	var edge := smoothstep(0.0, 0.08, minf(minf(ux, 1.0 - ux), minf(uz, 1.0 - uz)))
	var fx := (px - o.x) / c - 0.5
	var fz := (pz - o.y) / c - 0.5
	var x0 := floori(fx)
	var z0 := floori(fz)
	var tx := fx - x0
	var tz := fz - z0
	var xa := clampi(x0, 0, nn - 1)
	var xb := clampi(x0 + 1, 0, nn - 1)
	var za := clampi(z0, 0, nn - 1)
	var zb := clampi(z0 + 1, 0, nn - 1)
	var r := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	for ch in 4:
		var a00 := b.decode_half((za * nn + xa) * 8 + ch * 2)
		var a10 := b.decode_half((za * nn + xb) * 8 + ch * 2)
		var a01 := b.decode_half((zb * nn + xa) * 8 + ch * 2)
		var a11 := b.decode_half((zb * nn + xb) * 8 + ch * 2)
		r[ch] = lerpf(lerpf(a00, a10, tx), lerpf(a01, a11, tx), tz)
	_near_vy = r[1]
	_near_vx = r[2]
	_near_vz = r[3]
	return Vector4(r[0], 0.0, 0.0, edge)


## W21-2: волновые частицы (уровни 0-1 поля с GPU; доля wave_k) и дальние события (кольца, длинная волна) в
## невозмущённой точке - к out_height / out_velocity. Повторяет OceanModel::add_far (C++).
func _far_add(px: float, pz: float, wave_k := 1.0) -> void:
	if wave_k > 0.0 and wp_active():
		for l in 2:
			var nn: int = wave_particles.phys_n[l]
			if nn <= 0:
				continue
			var r := wp_raw(wave_particles.phys_bytes[l], nn, wave_particles.phys_texel[l], wave_particles.phys_origin[l], px, pz)
			var age := clampf(time - float(wave_particles.phys_time[l]), -0.1, 0.25)
			out_height += (r.x + r.y * age) * wave_k
			out_velocity.y += r.y * wave_k
	var h := maxf(depth, 0.5)
	for ev in ring_events:
		var e := WaveEvents.ring_at(px, pz, time, ev[0], ev[1], h)
		out_height += e.x
		out_velocity.y += e.w
	if not long_wave.is_empty():
		var u := long_wave_uniforms()
		var a: Vector4 = u[0]
		var c: Vector4 = u[2]
		var e := WaveEvents.long_wave_at(px, pz, time, a, u[1], c)
		out_height += e.x
		out_velocity += Vector3(a.x * e.x * c.z, e.w, a.y * e.x * c.z)


func _sample_fft(x: float, z: float) -> void:
	var px := x
	var pz := z
	for it in 4:
		fft.sample_raw(px, pz, _fo)
		_rogue_eval(px, pz, time)
		var e := envelope(px, pz)
		_invert_step(px, pz, x, z, _fo[0] * e, _fo[2] * e)
		px = _inv_x
		pz = _inv_z
	fft.sample_raw(px, pz, _fo)
	_rogue_eval(px, pz, time)
	var env := envelope(px, pz)
	var age := clampf(time - float(fft.phys_time[0]), -0.1, 0.25)
	out_height = sea_level + (_fo[1] + _fo[4] * age) * env + _r_d.y
	out_velocity = Vector3(_fo[3], _fo[4], _fo[5]) * env + _r_v
	_near_p = Vector2(px, pz)


func get_height(x: float, z: float) -> float:
	sample(x, z)
	return out_height


## Над водой ли точка (координаты сцены): выше поверхности волн.
func is_above_water(p: Vector3) -> bool:
	return p.y > get_height(p.x, p.z)


## Пакет волны-убийцы для шейдера (выключен, пока нет RogueWave).
func shader_rogue() -> Array:
	var t := render_time()
	if not rogue_active:
		return [Vector4.ZERO, Vector4.ZERO, Vector4(1, 1, 0, 0)]
	var c := rogue_center(t)
	return [Vector4(rogue_dir.x, rogue_dir.y, rogue_k, rogue_omega),
		Vector4(c.x, c.y, rogue_amp_max * rogue_gain(t), rogue_phase),
		Vector4(rogue_sigma_l, rogue_sigma_c, rogue_q, 1.0 + rogue_lean(t))]


## W13: запись заворачивания гребня (tools/ocean/bake_crest_curl.py, формат CUR2): вода - текстура RGBAF M x F,
## язык - K x F для CrestLip. Пусто - нет файла (пакет без языка).
func crest_curl() -> Dictionary:
	if not _curl.is_empty():
		return _curl
	var f := FileAccess.open("res://addons/terra_water/data/ocean/crest_curl.bin", FileAccess.READ)
	if f == null or f.get_buffer(4).get_string_from_ascii() != "CUR2":
		_curl = {"ok": false}
		return _curl
	var m := f.get_32()
	var n := f.get_32()
	var kk := f.get_32()
	var hdr := f.get_buffer(20).to_float32_array()
	var data := f.get_buffer(m * n * 16)
	var lip := f.get_buffer(kk * n * 16)
	_curl = {"ok": data.size() == m * n * 16 and lip.size() == kk * n * 16, "M": m, "F": n, "K": kk, "lam": hdr[0],
		"period": hdr[1], "frame_dt": hdr[2], "t_over": hdr[3], "t_touch": hdr[4], "data": data, "lip": lip}
	if _curl["ok"] and DisplayServer.get_name() != "headless":
		_curl["tex"] = ImageTexture.create_from_image(Image.create_from_data(m, n, false, Image.FORMAT_RGBAF, data))
		_curl["lip_tex"] = ImageTexture.create_from_image(Image.create_from_data(kk, n, false, Image.FORMAT_RGBAF, lip))
	return _curl


## W13: точка языка k (0..K-1) на время записи t_rec: (x / lambda от гребня, y / lambda, пена, есть ли язык).
func rogue_lip_sample(kk: int, t_rec: float) -> Vector4:
	var c := crest_curl()
	if not c.get("ok", false):
		return Vector4.ZERO
	var nk: int = c["K"]
	var ff: int = c["F"]
	var v := clampf(t_rec / float(c["frame_dt"]), 0.0, ff - 1.0)
	var j0 := clampi(floori(v), 0, ff - 1)
	var j1 := mini(j0 + 1, ff - 1)
	var fv := v - j0
	var d: PackedByteArray = c["lip"]
	var out := Vector4.ZERO
	for ch in 4:
		out[ch] = lerpf(d.decode_float((j0 * nk + kk) * 16 + ch * 4), d.decode_float((j1 * nk + kk) * 16 + ch * 4), fv)
	return out


## W13: запись -> игра: длина волны пакета lambda = 2 pi / k, подобие по Фруду (время записи на секунду игры).
func rogue_curl_time_scale() -> float:
	var c := crest_curl()
	if not c.get("ok", false):
		return 0.0
	return sqrt(c["lam"] / (TAU / maxf(rogue_k, 1e-5)))


## W13: подъём воды (м) и пена для метки профиля xi (м от гребня) на время записи t_rec - как rogue.gdshaderinc.
func rogue_curl_sample(xi: float, t_rec: float) -> Vector4:
	var c := crest_curl()
	if not c.get("ok", false):
		return Vector4.ZERO
	var lam := TAU / maxf(rogue_k, 1e-5)
	var mm: int = c["M"]
	var ff: int = c["F"]
	var fdt: float = c["frame_dt"]
	var u := clampf(xi / lam + 0.5, 0.0, 1.0) * mm - 0.5
	var v := clampf(t_rec / fdt, 0.0, ff - 1.0)
	var i0 := clampi(floori(u), 0, mm - 1)
	var i1 := mini(i0 + 1, mm - 1)
	var j0 := clampi(floori(v), 0, ff - 1)
	var j1 := mini(j0 + 1, ff - 1)
	var fu := clampf(u - i0, 0.0, 1.0)
	var fv := v - j0
	var d: PackedByteArray = c["data"]
	var out := Vector4.ZERO
	for ch in 4:
		var a := lerpf(d.decode_float((j0 * mm + i0) * 16 + ch * 4), d.decode_float((j0 * mm + i1) * 16 + ch * 4), fu)
		var b := lerpf(d.decode_float((j1 * mm + i0) * 16 + ch * 4), d.decode_float((j1 * mm + i1) * 16 + ch * 4), fu)
		out[ch] = lerpf(a, b, fv)
	return Vector4(out.x * lam, out.y * lam, out.z, out.w)


## W13: параметры заворачивания для шейдеров (rogue.gdshaderinc, crest_lip.gdshader: rogue_d, rogue_e) и текстура.
func shader_rogue_curl() -> Array:
	var c := crest_curl()
	if not rogue_active or not rogue_curl_on or not c.get("ok", false):
		return [Vector4.ZERO, Vector4(1, 1, 1, 0), null]
	var lam := TAU / maxf(rogue_k, 1e-5)
	var cph := rogue_omega / maxf(rogue_k, 1e-5)
	var strength := clampf(rogue_gain(render_time()) / 0.8, 0.0, 1.0)
	return [Vector4(rogue_curl_t0, rogue_curl_time_scale(), cph * 0.6, strength),
		Vector4(lam, c["F"], c["frame_dt"], rogue_curl_n), c.get("tex")]


## Параметры для шейдера: (dir.x, dir.y, k, amp) и (omega, phase, q, lambda). Только PackedVector4Array.
func shader_waves() -> PackedVector4Array:
	var arr := PackedVector4Array()
	arr.resize(TOTAL_WAVES)
	for i in TOTAL_WAVES:
		arr[i] = Vector4(dir[i].x, dir[i].y, k[i], amp[i])
	return arr


func shader_waves2() -> PackedVector4Array:
	var arr := PackedVector4Array()
	arr.resize(TOTAL_WAVES)
	for i in TOTAL_WAVES:
		arr[i] = Vector4(omega[i], phase[i], q[i], lambda_m[i])
	return arr


# ---------------- сцена: камера, солнце, рельеф ----------------

## Камера, вокруг которой море (в редакторе - камера вьюпорта 3D).
func camera() -> Camera3D:
	if not is_inside_tree():
		return null
	if Engine.is_editor_hint():
		var ei = Engine.get_singleton(&"EditorInterface")
		if ei != null:
			var vp = ei.get_editor_viewport_3d(0)
			return vp.get_camera_3d() if vp != null else null
		return null
	return get_viewport().get_camera_3d()


## Связанный рельеф (TerraTerrain) или null.
func terrain_node() -> Node3D:
	if _terrain_ref != null and is_instance_valid(_terrain_ref) and _terrain_ref.is_inside_tree():
		return _terrain_ref
	_terrain_ref = null
	if terrain.is_empty() or not is_inside_tree():
		return null
	var n := get_node_or_null(terrain)
	if n is TerraTerrain:
		_terrain_ref = n
	return _terrain_ref


## Мир связанного рельефа (или depth_world).
func terrain_world() -> TerraWorld:
	if depth_world != null:
		return depth_world
	var t := terrain_node() as TerraTerrain
	return t.world if t != null else null


## Сдвиг плавающего начала рельефа (мир = сцена + сдвиг), м.
func _origin_offset() -> Vector2:
	return world_offset()


## WT9: смещение мира по xz (мир = сцена + смещение): начало связанного рельефа, иначе общее TerraOrigin.current.
func world_offset() -> Vector2:
	var t := terrain_node() as TerraTerrain
	if t != null and t.origin != null:
		return Vector2(t.origin.origin_x, t.origin.origin_z)
	var o := TerraOrigin.current
	if o != null and is_instance_valid(o) and o.is_inside_tree():
		return Vector2(o.origin_x, o.origin_z)
	return Vector2.ZERO


## WT9: проверка сдвига начала (каждый тик и кадр, до шага волн): волны и карта пены остаются на местах мира.
func check_origin() -> void:
	var o := world_offset()
	if not _world_off_ready:
		_world_off_ready = true
		_world_off = Vector2.ZERO
	if o == _world_off:
		return
	var d := o - _world_off
	_world_off = o
	_shift_origin(d)


## Начало сдвинулось на d: фазы Герстнера (рисунок в мире), кольца, пакет волны-убийцы, всплески в очереди, FFT
## (фаза спектра - OceanFFT.world_offset), карта пены (адресация уровней); подписчикам - origin_shifted.
func _shift_origin(d: Vector2) -> void:
	for i in TOTAL_WAVES:
		phase[i] = fposmod(phase[i] + k[i] * (dir[i].x * d.x + dir[i].y * d.y), TAU)
	for ev in ring_events:
		var a: Vector4 = ev[0]
		ev[0] = Vector4(a.x - d.x, a.y - d.y, a.z, a.w)
	if not long_wave.is_empty() and long_wave.has("origin"):
		long_wave["origin"] = (long_wave["origin"] as Vector2) - d
	rogue_origin -= d
	rogue_focus -= d
	storm_center -= d
	for i in _splash_q.size():
		var s4: Vector4 = _splash_q[i]
		_splash_q[i] = Vector4(s4.x - d.x, s4.y - d.y, s4.z, s4.w)
	if fft != null:
		fft.world_offset = _world_off
	if foam_map != null:
		foam_map.shift_origin(d)
	for m in [near, wave_particles, particles, sheets, crest_spray]:
		if m != null and is_instance_valid(m):
			m.shift_origin(d)
	for ew in _wave_emitters.values():
		var e: Dictionary = ew
		if e.get("pos") is Vector3:
			e["pos"] = (e["pos"] as Vector3) - Vector3(d.x, 0.0, d.y)
		elif e.get("pos") is Vector2:
			e["pos"] = (e["pos"] as Vector2) - d
	_core_near_v = -1
	_core_wp_v = -1
	_push_core()
	origin_shifted.emit(d)


## WT9: смещение для процедурных рисунков шейдера (pat_off): мир по модулю 8192 м.
func pattern_offset() -> Vector2:
	return Vector2(fposmod(_world_off.x, 8192.0), fposmod(_world_off.y, 8192.0))


func _origin_y() -> float:
	var t := terrain_node() as TerraTerrain
	return t.origin.origin_y if t != null and t.origin != null else 0.0


func _link_terrain_level() -> void:
	var t := terrain_node() as TerraTerrain if draw_sea else null
	if t != null and not is_equal_approx(t.water_level, sea_level + _origin_y()):
		t.water_level = sea_level + _origin_y()
	if depth_map != null:
		_depth_dirty_t = 0.0


## WT0: карта рельефа под морем - мир рельефа сменился / камера ушла / рельеф правили: собрать заново (поток).
func _depth_tick(cam_pos: Vector3) -> void:
	var w := terrain_world()
	if w != _terrain_world:
		if _terrain_world != null and _terrain_world.tile_changed.is_connected(_on_tile_changed):
			_terrain_world.tile_changed.disconnect(_on_tile_changed)
		_terrain_world = w
		if depth_map != null:
			depth_map.wait()
		depth_map = TerraOceanDepth.new(w) if w != null else null
		land_tex = null
		if w != null:
			w.tile_changed.connect(_on_tile_changed)
	if depth_map == null:
		return
	if depth_map.poll():
		_apply_depth_texture()
	if depth_map.busy():
		return
	var o := _origin_offset()
	var cx := cam_pos.x + o.x
	var cz := cam_pos.z + o.y
	var sw := sea_level + _origin_y()
	var dirty := _depth_dirty_t >= 0.0 and Time.get_ticks_msec() * 0.001 - _depth_dirty_t > 0.5
	if dirty or depth_map.needs_rebuild(cx, cz, sw):
		_depth_dirty_t = -1.0
		depth_map.start(cx, cz, sw)


func _on_tile_changed(_t: TerraTile) -> void:
	if _depth_dirty_t < 0.0:
		_depth_dirty_t = Time.get_ticks_msec() * 0.001


## Собрать карту рельефа сразу (тесты, игра: перед первым кадром у берега). Позиция - сцены.
func build_depth_now(center: Vector3) -> bool:
	_depth_tick(center)
	if depth_map == null:
		return false
	var o := _origin_offset()
	depth_map.build_now(center.x + o.x, center.z + o.y, sea_level + _origin_y())
	_apply_depth_texture()
	return true


func _apply_depth_texture() -> void:
	if depth_map.image == null:
		return
	if land_tex != null and land_tex.get_width() == depth_map.image.get_width():
		land_tex.update(depth_map.image)
	else:
		land_tex = ImageTexture.create_from_image(depth_map.image)
	depth_map_updated.emit()


## Небо «Облака» (TerraSky) в дереве или null - без ссылки на класс (аддон terra_sky может быть выключен).
func sky_node() -> Node3D:
	if not is_inside_tree():
		return null
	var n := get_tree().get_first_node_in_group(&"terra_sky") as Node3D
	return n if n != null and n.has_method("sun_color_linear") else null


## Угловой радиус диска светила для блика (рад): от неба «Облака» или как у солнца Mariner (2 диска).
func light_radius() -> float:
	var sky := sky_node()
	return float(sky.call("light_radius")) if sky != null else 0.0093


## Солнце сцены: по пути sun или первый DirectionalLight3D (поиск раз в секунду, пока нет).
func sun_node() -> DirectionalLight3D:
	if _sun_ref != null and is_instance_valid(_sun_ref) and _sun_ref.is_inside_tree():
		return _sun_ref
	_sun_ref = null
	if not sun.is_empty() and is_inside_tree():
		_sun_ref = get_node_or_null(sun) as DirectionalLight3D
		return _sun_ref
	if Time.get_ticks_msec() - _sun_search_t < 1000:
		return null
	_sun_search_t = Time.get_ticks_msec()
	var root: Node = get_tree().edited_scene_root if Engine.is_editor_hint() else get_tree().current_scene
	if root == null:
		root = get_tree().root
	_sun_ref = _find_sun(root)
	return _sun_ref


static func _find_sun(n: Node) -> DirectionalLight3D:
	if n is DirectionalLight3D and (n as DirectionalLight3D).visible:
		return n
	for ch in n.get_children():
		var r := _find_sun(ch)
		if r != null:
			return r
	return null


## Свет для шейдера (в Mariner - StormFX и глобальные униформы): направление на солнце, цвет, рассеянный свет неба.
func _apply_light() -> void:
	if surface == null:
		return
	var lp := light_params()
	surface.set_light(lp[0], lp[1], lp[1], lp[2], light_radius())


## Свет сцены для шейдеров воды: [на солнце (Vector3), цвет солнца (Color), рассеянный свет неба (Color)] - море и
## водоёмы (TerraWater). Есть в сцене небо «Облака» (TerraSky, группа terra_sky) - свет от него (fx_sun_dir,
## fx_sun_col, fx_amb_col Mariner: солнце днём, луна ночью, облачность); аддон «Облака» необязателен.
func light_params() -> Array:
	var sky := sky_node()
	if sky != null:
		var c: Vector3 = sky.call("sun_color_linear")
		var a: Vector3 = sky.call("ambient_color_linear")
		return [sky.call("light_direction"), Color(c.x, c.y, c.z), Color(a.x, a.y, a.z)]
	var s := sun_node()
	var d := Vector3(0.3, 0.6, -0.75).normalized()
	var col := Color(1.0, 0.96, 0.9) * 2.5
	if s != null:
		d = s.global_transform.basis.z.normalized()
		col = s.light_color * s.light_energy
	var day := clampf(smoothstep(-0.08, 0.35, d.y), 0.03, 1.0)
	var amb := Color(0.5, 0.55, 0.6) * day
	var env := _environment()
	if env != null:
		if env.ambient_light_source == Environment.AMBIENT_SOURCE_COLOR:
			amb = env.ambient_light_color * env.ambient_light_energy
		elif env.sky != null and env.sky.sky_material is ProceduralSkyMaterial:
			var pm := env.sky.sky_material as ProceduralSkyMaterial
			amb = pm.sky_top_color.lerp(pm.sky_horizon_color, 0.5) * pm.energy_multiplier * env.ambient_light_sky_contribution * day
	return [d, col, amb]


func _environment() -> Environment:
	var cam := camera()
	if cam != null and cam.environment != null:
		return cam.environment
	var w := get_world_3d()
	if w == null:
		return null
	return w.environment if w.environment != null else w.fallback_environment


func _process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	check_origin()
	frame_splashes = _splash_q.duplicate()
	_splash_q.clear()
	var cam := camera()
	var cp := cam.global_position if cam != null else global_position
	if storm_follow_camera:
		storm_center = Vector2(cp.x, cp.z)
	if draw_sea and not (Engine.is_editor_hint() and (not editor_preview or editor_flat)):
		_depth_tick(cp)
	_flat_tick()
	if surface != null:
		surface.clear_water = clear_water
		_apply_light()
	_link_terrain_level_lazy()
	_shore_tick()
	_fog_tick(delta, cam)
	frame_ms = (Time.get_ticks_usec() - t0) * 0.001


# ---------------- WT9 (W26): туман над водой ----------------

## Узел погоды сцены (группа terra_weather, поле state) или null - без ссылки на класс (аддон погоды может быть выключен).
func weather_node() -> Node:
	if not is_inside_tree():
		return null
	var n := get_tree().get_first_node_in_group(&"terra_weather")
	return n if n != null and n.get("state") is Dictionary else null


## Состояние погоды: wind, beaufort, wind_dir (ОТКУДА, °: 0 - с севера, -Z; 90 - с востока, +X), temp (°C), rh (0..1),
## cover, sun_elev ... Пусто - погоды в сцене нет.
func weather_state() -> Dictionary:
	var n := weather_node()
	return n.get("state") if n != null else {}


## Ветер моря - по погоде (каждый тик; порог - чтобы цели волн не пересчитывались без нужды).
func _weather_tick() -> void:
	if not wind_from_weather or hidden_source or Engine.is_editor_hint():
		return
	var s := weather_state()
	var bf := float(s["beaufort"]) if s.has("beaufort") else (beaufort_for_speed(float(s["wind"])) if s.has("wind") else NAN)
	if not is_nan(bf) and absf(bf - beaufort) > 0.05:
		set_beaufort(bf)
	if s.has("wind_dir"):
		var wd := float(s["wind_dir"])
		if not is_nan(wd) and absf(angle_difference(deg_to_rad(wd), deg_to_rad(wind_from))) > deg_to_rad(1.0):
			set_wind_from(wd)


## Погода для теплового баланса воды (WaterHeat): воздух, влажность, ветер у воды, синус высоты солнца, облачность,
## игровых секунд на реальную (погода на паузе - 0). Пусто - погоды нет или данных не хватает.
func weather_forcing() -> Dictionary:
	var s := weather_state()
	if not (s.has("temp") and s.has("rh") and s.has("sun_elev")):
		return {}
	var n := weather_node()
	var ts := 0.0 if n.get("paused") == true else float(n.get("time_scale")) if n.get("time_scale") != null else 1.0
	return {"t_air": float(s["temp"]), "rh": float(s["rh"]), "wind": wind_speed(),
		"sun": maxf(sin(deg_to_rad(float(s["sun_elev"]))), 0.0), "cloud": float(s.get("cover", 0.0)), "time_scale": ts}


## Воздух над водой напрямую (игра): температура, °C, влажность 0..1; важнее узла погоды 10 с.
func set_air(t_air: float, rh: float) -> void:
	_air_w = {"t": t_air, "rh": rh, "ms": Time.get_ticks_msec()}


## Воздух для тумана: [°C, влажность] - от погоды (свежие данные), без неё - в равновесии с водой (на 1 °C
## холоднее, 75 %: тумана нет); вручную - из настроек.
func air() -> Array:
	if air_from_weather:
		if not _air_w.is_empty() and Time.get_ticks_msec() - int(_air_w["ms"]) < 10000:
			return [float(_air_w["t"]), float(_air_w["rh"])]
		var s := weather_state()
		if s.has("temp") and s.has("rh"):
			return [float(s["temp"]), float(s["rh"])]
		return [water_temp() - 1.0, 0.75]
	return [air_temp, air_humidity]


## Сухо ли в точке p, хотя волны вокруг могут быть выше неё: помещение судна, батискаф, кессон. Отвечают узлы группы
## water_dry методом dry_at(p: Vector3) -> bool (координаты сцены).
func dry_at(p: Vector3) -> bool:
	if not is_inside_tree():
		return false
	for n in get_tree().get_nodes_in_group(&"water_dry"):
		if n.has_method(&"dry_at") and n.call(&"dry_at", p) == true:
			return true
	return false


## Слой тумана над водой для окружения: {density (1/м), top (y сцены верха слоя), inside 0..1 (камера в слое)}.
## Узел погоды, который сам ведёт туман окружения (метод blends_sea_fog() -> true), смешивает его со своим; иначе -
## туман ставит море.
func sea_fog_layer() -> Dictionary:
	if not sea_fog or not draw_sea or fog_state.is_empty():
		return {"density": 0.0, "top": sea_level, "inside": 0.0}
	var cam := camera()
	var ins := SeaFog.inside(fog_state, cam.global_position.y - sea_level) if cam != null else 1.0
	return {"density": SeaFog.density(fog_state), "top": sea_level + float(fog_state.get("height", 0.0)), "inside": ins}


func _weather_blends_fog() -> bool:
	var n := weather_node()
	return n != null and n.has_method(&"blends_sea_fog") and n.call(&"blends_sea_fog") == true


func _fog_tick(delta: float, cam: Camera3D) -> void:
	if Engine.is_editor_hint() or hidden_source or not draw_sea:
		return
	var a := air()
	var tgt := SeaFog.target(water_temp(), float(a[0]), float(a[1]), wind_speed())
	if fog_state.is_empty():
		fog_state = tgt.duplicate()        # мир только что построен (или загружен) - туман сразу как есть
	else:
		fog_state = SeaFog.step(fog_state, tgt, 0.0 if paused else delta)
	if _weather_blends_fog():
		_fog_restore()                     # туман окружения ведёт «Погода» (берёт sea_fog_layer)
		return
	var env := _environment()
	if env != _fog_env:
		_fog_restore()
		_fog_env = env
		if env != null:
			_fog_base = {"on": env.fog_enabled, "d": env.fog_density, "h": env.fog_height, "hd": env.fog_height_density}
	if env == null:
		return
	var l := sea_fog_layer()
	var fd: float = l["density"]
	var ins: float = l["inside"]
	if fd < 1e-6:
		if bool(_fog_base.get("touched", false)):
			_fog_restore()
			_fog_env = env
			_fog_base = {"on": env.fog_enabled, "d": env.fog_density, "h": env.fog_height, "hd": env.fog_height_density}
		return
	# внутри слоя - туман по дальности (видимость слоя); над слоем - горизонт сквозь слой косо и дымка на воде
	# снизу - высотный туман Godot (как StormFX Mariner)
	if not (underwater != null and underwater.under):
		env.fog_enabled = true
	env.fog_density = maxf(float(_fog_base["d"]), fd * lerpf(0.15, 1.0, ins))
	env.fog_height = float(l["top"])
	# внутри слоя высотный туман выключен: от дальности он не зависит и белил бы предметы в метре от камеры
	env.fog_height_density = fd * (1.0 - ins)
	_fog_base["touched"] = true


func _fog_restore() -> void:
	if _fog_env != null and is_instance_valid(_fog_env) and bool(_fog_base.get("touched", false)):
		_fog_env.fog_enabled = bool(_fog_base["on"])
		_fog_env.fog_density = float(_fog_base["d"])
		_fog_env.fog_height = float(_fog_base["h"])
		_fog_env.fog_height_density = float(_fog_base["hd"])
	_fog_env = null
	_fog_base = {}


var _lvl_t := 0
var _shore: TerraShoreLink = null
var _shore_to: TerraTerrain = null


## Берег: накат, плёнку и мокрый песок рисует земля - по часам и волнам моря (terra_shore.gdshaderinc). Море не
## рисуется или рельеф отвязан - земля возвращается к простой мокрой полосе.
func _shore_tick() -> void:
	var t := terrain_node() as TerraTerrain if draw_sea and not hidden_source else null
	if t != null and Engine.is_editor_hint() and (not editor_preview or editor_flat):
		t = null
	if _shore_to != null and is_instance_valid(_shore_to) and _shore_to != t:
		_shore_to.set_shore({})
	_shore_to = t
	if t == null:
		return
	if _shore == null:
		_shore = TerraShoreLink.new()
	t.set_shore(_shore.params(self))


## Толщина воды, м, на которой море у уреза видно полностью: широкая, если под ним накат рисует земля.
func shore_thin() -> float:
	return TerraShoreLink.THIN if _shore_to != null and is_instance_valid(_shore_to) else 0.04


## Рельеф появился позже моря (загрузка сцены) - water_level раз в секунду.
func _link_terrain_level_lazy() -> void:
	if Time.get_ticks_msec() - _lvl_t < 1000:
		return
	_lvl_t = Time.get_ticks_msec()
	var t := terrain_node() as TerraTerrain if draw_sea else null
	if t != null and not is_equal_approx(t.water_level, sea_level + _origin_y()):
		t.water_level = sea_level + _origin_y()
