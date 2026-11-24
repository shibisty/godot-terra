@tool
@icon("res://addons/terra_sky/icon_sky.svg")
class_name TerraSky
extends Node3D
## WS0 (план погоды и облаков Terra): «Облака» - небо, светила, звёзды и облака сцены одним узлом (видно и в
## редакторе). Перенос неба и облаков Mariner Simulator: шейдер неба (terra_sky.gdshader из sky_storm.gdshader),
## объёмные облака вычислительным проходом (CloudRenderer, Hi-Z - HiZEffect), солнце и луна по дате, месту и
## времени (Celestial), звёзды и Млечный Путь (SkyCatalog), подписи созвездий (StarChart), палитра неба (SkyPalette),
## свет солнца и луны (DirectionalLight3D: цвет и сила по атмосфере и облачности - как StormFX._update_sky).
## WS1: облака - слоями (до CloudLayers.MAX_LAYERS) по 10 родам ВМО с видами и фазой жизни (CloudLayers);
## пресеты погоды облаков - apply_preset(id). Погода (инструмент «Погода», WS3) задаёт слои set_cloud_layers().
## Окружение: своё (WorldEnvironment внутри узла) или чужое по пути world_environment (небо ставится в его
## Environment, остальное - эффекты компоновщика, туман - не трогается); солнце и луна - по путям или свои.
## Без RenderingDevice (headless, Compatibility) облака считает шейдер неба (меньше шагов), без падений.
## Свет для воды и своих эффектов: sun_color_linear(), ambient_color_linear(), light_direction() - как fx_sun_col,
## fx_amb_col, fx_sun_dir Mariner (TerraOcean берёт их, если в сцене есть TerraSky). Без автозагрузок и глобальных
## униформ.

signal time_changed(hours: float)
signal layers_changed

const GROUP := &"terra_sky"
const SHADER := "res://addons/terra_sky/shaders/terra_sky.gdshader"
const MOON_TEX := "res://addons/terra_sky/data/moon.png"
const QUALITY_RES_DIV := [4, 3, 2, 2]       ## как Main.apply_quality Mariner
const QUALITY_STEPS := [32, 48, 64, 80]

# ---------------- время и место ----------------

@export_group("Время и место")
## Поясное время, часы (пояс = округлённая долгота / 15°, как время судна Mariner).
@export_range(0.0, 24.0, 0.01) var time_of_day := 13.5:
	set(v):
		var nv := fposmod(v, 24.0)
		if is_equal_approx(nv, time_of_day):
			return
		time_of_day = nv
		_dirty = true
		time_changed.emit(time_of_day)
## День года (1 = 1 января).
@export_range(1, 366) var day_of_year := 95:
	set(v):
		day_of_year = clampi(v, 1, 366)
		_dirty = true
@export var year := 2026:
	set(v):
		year = v
		_dirty = true
## Широта, ° (север +).
@export_range(-90.0, 90.0, 0.01) var latitude := 35.36:
	set(v):
		latitude = clampf(v, -90.0, 90.0)
		_dirty = true
## Долгота, ° (восток +).
@export_range(-180.0, 180.0, 0.01) var longitude := 138.73:
	set(v):
		longitude = clampf(v, -180.0, 180.0)
		_dirty = true
## Игровых секунд на реальную (в игре; в редакторе время стоит - его правят в панели).
@export_range(0.0, 3600.0, 0.1, "or_greater") var time_scale := 1.0
## Время и снос облаков стоят.
@export var paused := false

# ---------------- облака ----------------

@export_group("Облака")
## Слои облаков (CloudLayers: genus, species, coverage, base, thickness, density, wind_dir, wind_speed, seed, life,
## mammatus). Правка - set_cloud_layers / set_layer / apply_preset.
@export var cloud_layers: Array[Dictionary] = []:
	set(v):
		var out: Array[Dictionary] = []
		for l in v:
			if out.size() >= CloudLayers.MAX_LAYERS:
				break
			out.append(CloudLayers.normalize(l if l is Dictionary else {}))
		cloud_layers = out
		_drift.resize(out.size())
		for i in _drift.size():
			if _drift[i] == null:
				_drift[i] = Vector2.ZERO
		_dirty = true
		layers_changed.emit()
## Снос облаков ветром: множитель скорости (панель погоды - «Снос»; 0 - облака стоят, рисунок живёт).
@export_range(0.0, 4.0, 0.05) var cloud_drift_scale := 1.0
## Дымка облаков, м: облако на высоте 1 км на таком расстоянии уходит в свет воздуха на 63 % (выше - яснее:
## воздух реже). Погода ставит по видимости.
@export_range(5000.0, 200000.0, 1000.0) var cloud_haze := 60000.0
## Последний применённый пресет (id из data/cloud_presets.json; "" - слои правлены вручную).
@export var preset := ""
## CL: вид облаков (CloudLight.pack; панель F2 «Время и небо» - «Облака: вид»).
## Потолок темноты: свет любой части облака (солнце + небо) не ниже этой доли изотропно освещённого облака и неба
## (мягкий максимум: тени светлее порога сохраняют рельеф; 0 - без границы).
@export_range(0.0, 1.0, 0.01) var cloud_floor := 0.15
## «Порошок»: края облаков со стороны солнца светлее, впадины между клубами темнее.
@export_range(0.0, 1.0, 0.01) var cloud_powder := 0.6
## Многократное рассеяние (октавы + диффузия) - светлые тени внутри облака.
@export_range(0.0, 2.0, 0.01) var cloud_ms := 1.0
## Окружающий свет облаков (небо сверху, земля снизу) - тонкие части под цвет неба.
@export_range(0.0, 2.0, 0.01) var cloud_ambient := 1.0
## Рассеяние вперёд вширь: свет солнца (закат) растекается по полотну облаков у солнца.
@export_range(0.0, 1.5, 0.01) var cloud_forward := 1.0
## Рельеф: сила клубов и эрозии краёв деталью.
@export_range(0.0, 2.0, 0.01) var cloud_relief := 1.0
## Подсветка снизу светом горизонта (закат, рассвет).
@export_range(0.0, 2.0, 0.01) var cloud_warm := 1.0
## CL3: тени облаков на земле (карта сверху: рельеф, растения, вода; global uniform terra_cloud_shadow*).
@export var cloud_shadows := true
## Сила теней облаков (0 - как раньше: солнце ослаблено облачностью равномерно).
@export_range(0.0, 1.0, 0.01) var cloud_shadow_strength := 1.0

@export_group("Вид: объём и контраст")
## VOL: тень внутри кроны (глубже в кроне - темнее окружающий свет), 0 - как раньше.
@export_range(0.0, 1.0, 0.01) var look_crown := 1.0
## VOL: свет неба сверху - низ кроны и листья, смотрящие вниз, темнее (окружающий), 0 - как раньше.
@export_range(0.0, 1.0, 0.01) var look_sky_top := 1.0
## VOL: блеск листвы в пасмурно приглушён (сплошная облачность белила кроны отражением неба), 0 - как раньше.
@export_range(0.0, 1.0, 0.01) var look_leaf_gloss := 1.0
## VOL: экспозиция в пасмурно, ступеней (EV): авто-экспозиция вытягивала серый день до ясного - всё блёклое.
## Сцена (стенд) прибавляет к поправке экспозиции -look_overcast_ev x пасмурность.
@export_range(0.0, 2.0, 0.05) var look_overcast_ev := 0.5
## VOL2: мягкое солнце сквозь пелену - в пасмурно у солнца остаётся до 20 % силы, тени шире и мягче (видно, откуда
## свет), 0 - как раньше (солнце гаснет по облачности).
@export_range(0.0, 1.0, 0.01) var look_overcast_sun := 1.0
## LEAF3: просвет листьев рассеянным светом неба (снизу лист светится), 0 - выкл.
@export_range(0.0, 2.0, 0.01) var look_leaf_light := 1.0
## VOL2: затенение щелей большим радиусом (GTAO стенда: радиус 1 -> 3 м) - основания деревьев, складки рельефа.
@export_range(0.0, 1.0, 0.01) var look_ao := 1.0
## VOL2: кривая контраста после тонмаппера (контраст до +18 %, насыщенность до +6 %), 0 - выкл.
@export_range(0.0, 1.0, 0.01) var look_contrast := 0.5
## Качество 0..3 (Low..Ultra): разрешение и шаги марша (как Mariner).
@export_range(0, 3) var quality := 2:
	set(v):
		quality = clampi(v, 0, 3)
		if is_inside_tree():
			apply_quality(quality)

# ---------------- свет ----------------

@export_group("Свет и экспозиция")
## Яркость солнца для атмосферы неба (как sun_intensity Mariner).
@export_range(0.0, 100.0, 0.1) var sun_intensity := 18.0
## Множитель неба (рассеяние атмосферы).
@export_range(0.0, 50.0, 0.1) var sky_gain := 9.0
## Свет светила в облаках.
@export_range(0.0, 50.0, 0.1) var cloud_sun_gain := 9.0
## Окружающий свет в облаках.
@export_range(0.0, 50.0, 0.1) var cloud_amb_gain := 9.0
## Экспозиция неба (множитель цвета шейдера).
@export_range(0.0, 8.0, 0.01) var exposure := 1.0
## Сила солнечного света днём (DirectionalLight3D, как 1.9 в StormFX).
@export_range(0.0, 16.0, 0.01) var sun_energy := 1.9
## Сила лунного света в полнолуние.
@export_range(0.0, 1.0, 0.001) var moon_energy := 0.012
## 12.11: ночь видна (как глаз, привыкший к темноте): множитель лунного света, лунного неба и ночного рассеянного света
## (1 — как было: ночью не видно ничего, кроме звёзд)
@export_range(0.0, 20.0, 0.1) var night_gain := 8.0   # 13.11: 4 → 8 (с поляны в полнолуние земля всё ещё чёрная)
## 15.11: ночное небо светится (звёзды, воздушное свечение): общий свет неба без луны; он же — рассеянный свет на земле (куб окружения).
## 0 — как раньше: в новолуние земля чёрная.
@export_range(0.0, 0.1, 0.001) var night_glow := 0.005
## 15.11: то же свечение, но только для освещения земли (куб окружения; небо от него не светлеет): ночью земля читается, как у глаза в темноте.
@export_range(0.0, 2.0, 0.005) var night_ambient := 0.1
## 15.11: яркость неба от луны (рассеяние), доля от прежней: небо тёмно-синее, а не светлее земли (иначе автоэкспозиция по небу душит землю).
@export_range(0.0, 1.0, 0.01) var moon_sky_k := 0.4
## 15.11: объёмный лунный свет — плотность местной ночной дымки (FogVolume вокруг камеры: слой у земли, а не туман до горизонта —
## иначе дальний рельеф светлеет «молоком»). Свет луны с тенями рисует в нём столбы. Экранных лучей у луны нет. 0 — без дымки.
@export_range(0.0, 0.05, 0.0005) var moon_vol_density := 0.003
## 15.11: размеры дымки вокруг камеры (м): сторона квадрата и высота слоя над глазом.
@export_range(20.0, 1000.0, 10.0) var moon_fog_extent := 200.0
@export_range(4.0, 200.0, 1.0) var moon_fog_height := 24.0
## 15.11: сила лунного света в объёмном тумане Godot (light_volumetric_fog_energy луны).
@export_range(0.0, 16.0, 0.1) var moon_fog_energy := 1.5
## 15.11: ореол вокруг луны (рассеяние в воздухе), доля от фазы; 0 — только диск.
@export_range(0.0, 4.0, 0.05) var moon_halo := 0.5
## 15.11: прямой лунный свет на землю — множитель к moon_energy * night_gain (небо и облака не светлеют; только свет и тени).
@export_range(1.0, 20.0, 0.1) var moon_ground_gain := 4.0
## Ночью экспозиция окружения выше (как Mariner без автоэкспозиции; с ExposureEffect - выкл.).
@export var drive_exposure := false
## Цвет тумана окружения - по свету неба (днём fog_day_color, ночью темно, облачность - серее; как StormFX).
@export var drive_fog := false
@export var fog_day_color := Color(0.55, 0.6, 0.66)
@export_range(0.0, 4.0, 0.01) var star_gain := 1.0
@export_range(0.0, 4.0, 0.01) var mw_gain := 1.0
## Диск солнца в настоящих (0.53°): небо и блик на воде одним числом.
## 15.11: тепло света по температуре воздуха (погода отдаёт air_temp): 12 °C — нейтрально, жарче — к красному, холоднее — к синему
## (доля сдвига цвета на 25 °C; 0 — выключено). Касается солнца и рассеянного света днём; луна и ночь не трогаются.
@export_range(0.0, 0.3, 0.005) var temp_warmth := 0.12
var air_temp := 12.0
## Объёмный лунный свет сейчас (добавка к плотности объёмного тумана; считает _update_light, читает погода).
var _ap0 := -1.0
var _vai0 := -1.0
## 15.11: доля ambient-подмеса объёмного тумана, остающаяся ночью.
@export_range(0.0, 1.0, 0.01) var night_fog_ambient := 0.2
## 15.11: доля воздушной перспективы, остающаяся ночью (0 - выкл).
@export_range(0.0, 1.0, 0.01) var night_aerial := 0.1
var moon_vol := 0.0
@export_range(0.5, 6.0, 0.1) var sun_size := 2.0
@export_range(0.5, 6.0, 0.1) var moon_size := 2.0
## Метеоры (13.11): спорадические — столько за тёмную ночь (игровое время); потоки (Персеиды, Геминиды, Квадрантиды) —
## по календарю и высоте радианта, в той же доле от своего ZHR (пик Персеид — около 15 за ночь при 2).
@export var meteors := true
@export_range(0.0, 50.0, 0.1) var meteors_per_night := 2.0
@export_range(0.0, 4.0, 0.01) var shower_gain := 1.0
## Линии созвездий и имена ярких звёзд (StarChart).
@export var show_constellations := false
@export var show_star_names := false

# ---------------- узлы ----------------

@export_group("Узлы")
## Солнце (пусто - своё внутри узла).
@export_node_path("DirectionalLight3D") var sun: NodePath:
	set(v):
		sun = v
		if is_inside_tree():
			_link_lights()
## Луна (пусто - своя внутри узла).
@export_node_path("DirectionalLight3D") var moon: NodePath:
	set(v):
		moon = v
		if is_inside_tree():
			_link_lights()
## Окружение (пусто - первое WorldEnvironment сцены, нет - своё внутри узла). Небо ставится в его Environment.
@export_node_path("WorldEnvironment") var world_environment: NodePath:
	set(v):
		world_environment = v
		if is_inside_tree():
			_detach_env()
			_attach_env()
## Облака в редакторе (марш и снос). Выкл. - в редакторе небо без облаков (игра - как обычно).
@export var editor_preview := true:
	set(v):
		editor_preview = v
		_dirty = true

# ---------------- состояние ----------------

var sky_mat: ShaderMaterial
var clouds: CloudRenderer
var star_chart: StarChart
var palette := SkyPalette.new()
var sun_col_lin := Vector3.ONE             ## прямой свет (цвет x сила) - fx_sun_col Mariner
var amb_col_lin := Vector3(0.5, 0.55, 0.6) ## рассеянный свет неба - fx_amb_col Mariner
var sky_summary := {"cover": 0.0, "sun_k": 1.0, "storm": 0.0}
var frame_ms := 0.0

const SkyMeteors := preload("res://addons/terra_sky/core/sky_meteors.gd")
var _meteors: Array = []                   ## летящие метеоры (SkyMeteors.spawn)
var _met_rng := RandomNumberGenerator.new()
var _drift: Array = []                     ## снос слоёв ветром, м (по индексу слоя)
var _time_s := 0.0                         ## часы облаков (деталь, мерцание звёзд)
var _dirty := true
var _sun_light: DirectionalLight3D
var _moon_light: DirectionalLight3D
## Не меньше этого углового размера солнца, ° (0 — как задано у света). Стенд ставит диск солнца 0.53° при
## трассированных тенях (E20b): их полутень — по угловому размеру светила.
var sun_angular_min := 0.0
var _own_sun: DirectionalLight3D
var _own_moon: DirectionalLight3D
var _we: WorldEnvironment
var _own_we: WorldEnvironment
var _env: Environment
var _sky: Sky
var _prev_sky: Sky = null
var _prev_bg := -1
var _prev_amb := -1
var _prev_refl := -1
var _hiz: HiZEffect
var _hiz_comp: Compositor
var _ready_done := false
var _light_is_sun := true

static var _shape_tex: ImageTexture3D
static var _detail_tex: ImageTexture3D
static var _noise_tried := false


func _enter_tree() -> void:
	add_to_group(GROUP)
	if _ready_done:
		_attach_env()
		_link_lights()


func _ready() -> void:
	_build()
	_ready_done = true
	_attach_env()
	_link_lights()
	apply_quality(quality)
	update_now()


func _exit_tree() -> void:
	remove_from_group(GROUP)
	_detach_env()


func _notification(what: int) -> void:
	# небо в чужом окружении в файл сцены не пишем (шум облаков - мегабайты): снять до сохранения, вернуть после
	if what == NOTIFICATION_EDITOR_PRE_SAVE:
		_detach_env()
	elif what == NOTIFICATION_EDITOR_POST_SAVE:
		_attach_env()


func _build() -> void:
	sky_mat = ShaderMaterial.new()
	sky_mat.shader = load(SHADER)
	var tx := noise_textures()
	if not tx.is_empty():
		sky_mat.set_shader_parameter("shape_noise", tx[0])
		sky_mat.set_shader_parameter("detail_noise", tx[1])
	if ResourceLoader.exists(MOON_TEX):
		sky_mat.set_shader_parameter("moon_tex", load(MOON_TEX))
	SkyCatalog.apply(sky_mat)              # звёзды Hipparcos, Млечный Путь
	_sky = Sky.new()
	_sky.sky_material = sky_mat
	_sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	_sky.radiance_size = Sky.RADIANCE_SIZE_128
	# объёмные облака - вычислительный проход (если есть RenderingDevice), иначе - марш в шейдере неба
	if RenderingServer.get_rendering_device() != null and not tx.is_empty():
		clouds = CloudRenderer.new()
		clouds.name = "Clouds"
		clouds.sky = self
		clouds.shape_tex = tx[0]
		clouds.detail_tex = tx[1]
		add_child(clouds, false, Node.INTERNAL_MODE_FRONT)


## Шум облаков (форма 128^3, деталь 32^3) - ImageTexture3D, общие для всех TerraSky; [] - нет файлов.
static func noise_textures() -> Array:
	if _shape_tex != null and _detail_tex != null:
		return [_shape_tex, _detail_tex]
	if _noise_tried:
		return []
	_noise_tried = true
	var shape := CloudLayers.load_noise(CloudLayers.SHAPE_PATH)
	var detail := CloudLayers.load_noise(CloudLayers.DETAIL_PATH)
	if shape.is_empty() or detail.is_empty():
		push_warning("TerraSky: нет шума облаков (data/clouds) - облаков не будет")
		return []
	CloudLayers.set_noise(shape)
	_shape_tex = _tex3d(shape)
	_detail_tex = _tex3d(detail)
	return [_shape_tex, _detail_tex]


static func _tex3d(d: Dictionary) -> ImageTexture3D:
	var n: int = d["n"]
	var data: PackedByteArray = d["data"]
	var imgs: Array[Image] = []
	var sl := n * n * 4
	for z in n:
		imgs.append(Image.create_from_data(n, n, false, Image.FORMAT_RGBA8, data.slice(z * sl, (z + 1) * sl)))
	var t := ImageTexture3D.new()
	t.create(Image.FORMAT_RGBA8, n, n, n, false, imgs)
	return t


# ---------------- окружение и светила ----------------

## Окружение, в которое поставлено небо (своё или чужое).
func environment() -> Environment:
	return _env


func world_env() -> WorldEnvironment:
	return _we


func _scene_root() -> Node:
	if not is_inside_tree():
		return null
	if Engine.is_editor_hint():
		return get_tree().edited_scene_root
	return get_tree().current_scene if get_tree().current_scene != null else get_tree().root


func _find_we(n: Node) -> WorldEnvironment:
	if n == null:
		return null
	if n is WorldEnvironment and n != _own_we:
		return n
	for ch in n.get_children():
		var r := _find_we(ch)
		if r != null:
			return r
	return null


func _attach_env() -> void:
	if sky_mat == null or not is_inside_tree():
		return
	var we: WorldEnvironment = null
	if not world_environment.is_empty():
		we = get_node_or_null(world_environment) as WorldEnvironment
	if we == null and world_environment.is_empty():
		var root := _scene_root()
		# свой WorldEnvironment сцены ищем только среди узлов сцены (не в редакторе вне сцены)
		if root != null and (root == self or root.is_ancestor_of(self)):
			we = _find_we(root)
	if we == null:
		if _own_we == null:
			_own_we = WorldEnvironment.new()
			_own_we.name = "SkyEnvironment"
			_own_we.environment = _default_environment()
			add_child(_own_we, false, Node.INTERNAL_MODE_FRONT)
		we = _own_we
	elif _own_we != null:
		_own_we.queue_free()
		_own_we = null
	if we.environment == null:
		we.environment = _default_environment()
	_we = we
	_env = we.environment
	if _env.sky != _sky:
		_prev_sky = _env.sky
		_prev_bg = _env.background_mode
		_prev_amb = _env.ambient_light_source
		_prev_refl = _env.reflected_light_source
	_env.background_mode = Environment.BG_SKY
	_env.sky = _sky
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	_env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	_attach_hiz()


## Вернуть чужому окружению его небо (уход узла из сцены, сохранение сцены в редакторе).
func _detach_env() -> void:
	if _env != null and _we != _own_we and _env.sky == _sky:
		_env.sky = _prev_sky
		if _prev_bg >= 0:
			_env.background_mode = _prev_bg
			_env.ambient_light_source = _prev_amb
			_env.reflected_light_source = _prev_refl
	_detach_hiz()
	_env = null
	_we = null


## Окружение по умолчанию (как StormFX Mariner): AgX, свечение, дымка.
static func _default_environment() -> Environment:
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_AGX
	e.glow_enabled = true
	e.glow_intensity = 0.4
	return e


## Hi-Z (облака не маршатся под геометрией) - в компоновщик окружения, только в игре и с RenderingDevice.
func _attach_hiz() -> void:
	if Engine.is_editor_hint() or clouds == null or _we == null:
		return
	if _we.compositor == null:
		_we.compositor = Compositor.new()
	var list := _we.compositor.compositor_effects
	for e in list:
		if e is HiZEffect:
			return
	if _hiz == null:
		_hiz = HiZEffect.new()
	list.append(_hiz)
	_we.compositor.compositor_effects = list
	_hiz_comp = _we.compositor


func _detach_hiz() -> void:
	if _hiz == null or _hiz_comp == null:
		return
	var list := _hiz_comp.compositor_effects
	var i := list.find(_hiz)
	if i >= 0:
		list.remove_at(i)
		_hiz_comp.compositor_effects = list
	_hiz_comp = null


func _link_lights() -> void:
	_sun_light = get_node_or_null(sun) as DirectionalLight3D if not sun.is_empty() else null
	_moon_light = get_node_or_null(moon) as DirectionalLight3D if not moon.is_empty() else null
	if _sun_light == null:
		if _own_sun == null:
			_own_sun = _make_light("Sun", true)
		_sun_light = _own_sun
	elif _own_sun != null:
		_own_sun.queue_free()
		_own_sun = null
	if _moon_light == null:
		if _own_moon == null:
			_own_moon = _make_light("Moon", false)
		_moon_light = _own_moon
	elif _own_moon != null:
		_own_moon.queue_free()
		_own_moon = null
	_dirty = true


## Свет солнца и луны (направленные): [солнце, луна] (луна может быть тем же светом или null).
func lights() -> Array:
	return [_sun_light, _moon_light if _moon_light != _sun_light else null]


func _make_light(nm: String, shadows: bool) -> DirectionalLight3D:
	var l := DirectionalLight3D.new()
	l.name = nm
	l.light_specular = 1.0        # физический блик (у Godot по умолчанию 0.5)
	l.shadow_enabled = true
	l.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	l.directional_shadow_blend_splits = true
	l.shadow_bias = 0.03
	l.shadow_normal_bias = 1.0
	l.shadow_blur = 1.5
	l.visible = shadows
	add_child(l, false, Node.INTERNAL_MODE_FRONT)
	return l


## Солнце (DirectionalLight3D: по пути sun или своё).
func sun_light() -> DirectionalLight3D:
	return _sun_light


func moon_light() -> DirectionalLight3D:
	return _moon_light


## Камера, для которой считаются облака: в редакторе - камера вьюпорта 3D, в игре - текущая.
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


# ---------------- время, солнце, луна ----------------

## Юлианская дата для часов поясного времени (сегодня).
func julian(hours: float) -> float:
	return Celestial.julian(year, day_of_year, hours - Celestial.zone_of(longitude))


## Направление на солнце (мир: север -Z, восток +X) по часам поясного времени (по умолчанию - сейчас; часы
## могут выходить за 0..24 - соседние сутки).
func sun_direction(hours := NAN) -> Vector3:
	var jd := julian(time_of_day if is_nan(hours) else hours)
	var b := Celestial.eq_to_world(latitude, Celestial.lst(jd, longitude))
	return (b * (Celestial.sun_eq(jd)[0] as Vector3)).normalized()


## Направление на луну с места наблюдателя (с параллаксом).
func moon_direction(hours := NAN) -> Vector3:
	var jd := julian(time_of_day if is_nan(hours) else hours)
	var ls := Celestial.lst(jd, longitude)
	return (Celestial.eq_to_world(latitude, ls) * Celestial.moon_topo(jd, latitude, ls)).normalized()


## Высота солнца над горизонтом, ° (сейчас или в часы hours).
func sun_elevation(hours := NAN) -> float:
	return rad_to_deg(asin(clampf(sun_direction(hours).y, -1.0, 1.0)))


## Поворот звёздного неба (экваториальные J2000 -> мир) сейчас.
func star_basis() -> Basis:
	var jd := julian(time_of_day)
	return Celestial.eq_to_world(latitude, Celestial.lst(jd, longitude), jd)


## Метеоры: новые — по часовому числу (спорадические и потоки) за игровое время шага, только в темноте (солнце ниже
## -10°); летящие — в реальном времени (след длится доли секунды при любой скорости часов).
func _meteors_step(delta: float) -> void:
	for i in range(_meteors.size() - 1, -1, -1):
		if not SkyMeteors.step(_meteors[i], delta):
			_meteors.remove_at(i)
	if not meteors or paused or _meteors.size() >= SkyMeteors.MAX:
		return
	var dh := delta * time_scale / 3600.0
	if dh <= 0.0 or sun_direction().y > sin(deg_to_rad(-10.0)):
		return
	var rates := SkyMeteors.hourly(meteors_per_night, float(day_of_year) + time_of_day / 24.0, star_basis(), shower_gain)
	for id in rates:
		if _met_rng.randf() < float(rates[id]) * dh:
			spawn_meteor(id)


## Метеор сейчас (стенд, снимки, тесты): shower — "" (спорадический) или id потока (SkyMeteors.SHOWERS). {} — радиант
## потока под горизонтом.
func spawn_meteor(shower := "") -> Dictionary:
	var rad := Vector3.ZERO
	if shower != "":
		var sh: Dictionary = SkyMeteors.SHOWERS.get(shower, {})
		if sh.is_empty():
			return {}
		rad = (star_basis() * SkyMeteors.radiant_eq(sh, float(day_of_year) + time_of_day / 24.0)).normalized()
	var m := SkyMeteors.spawn(_met_rng, shower, rad)
	if not m.is_empty():
		if _meteors.size() >= SkyMeteors.MAX:
			_meteors.pop_front()
		_meteors.append(m)
	return m


## Летящие метеоры (копия списка).
func active_meteors() -> Array:
	return _meteors.duplicate()


## Направление на радиант потока сейчас (мир).
func radiant_direction(shower: String) -> Vector3:
	var sh: Dictionary = SkyMeteors.SHOWERS.get(shower, {})
	if sh.is_empty():
		return Vector3.ZERO
	return (star_basis() * SkyMeteors.radiant_eq(sh, float(day_of_year) + time_of_day / 24.0)).normalized()


## Возраст луны, доли синодического месяца (0 - новолуние, 0.5 - полнолуние).
func moon_phase() -> float:
	return Celestial.moon_age(julian(time_of_day))


## Истинный полдень (ч поясного времени): солнце выше всего.
func solar_noon() -> float:
	var noon := 12.0
	var best := -INF
	for i in 97:
		var h := i * 0.25
		var e := sun_elevation(h)
		if e > best:
			best = e
			noon = h
	# уточнить золотым сечением в ±15 мин
	var a := noon - 0.25
	var b := noon + 0.25
	for _i in 24:
		var m1 := b - (b - a) * 0.618
		var m2 := a + (b - a) * 0.618
		if sun_elevation(m1) > sun_elevation(m2):
			b = m2
		else:
			a = m1
	return (a + b) * 0.5


## Часы, когда солнце на высоте elev_deg (°): после полудня (afternoon) или до; -1 - не бывает в этот день.
func time_for_elevation(elev_deg: float, afternoon := true) -> float:
	var noon := solar_noon()
	var best := sun_elevation(noon)
	var a := noon
	var b := noon + 12.0 if afternoon else noon - 12.0
	if elev_deg > best or elev_deg < sun_elevation(b):
		return -1.0
	for _i in 40:
		var m := (a + b) * 0.5
		if sun_elevation(m) > elev_deg:
			a = m
		else:
			b = m
	return fposmod((a + b) * 0.5, 24.0)


## Ход времени (игра; в редакторе не идёт): часы, сутки и год вперёд.
func advance(delta: float) -> void:
	if paused or delta <= 0.0:
		return
	var tnew := time_of_day + delta * time_scale / 3600.0
	if tnew >= 24.0:
		# полночь: следующий день (и год) - звёзды, луна и сезон идут дальше
		day_of_year += 1
		if day_of_year > (366 if _leap(year) else 365):
			day_of_year = 1
			year += 1
	time_of_day = tnew


static func _leap(y: int) -> bool:
	return (y % 4 == 0 and y % 100 != 0) or y % 400 == 0


# ---------------- облака ----------------

## Слои облаков (копии, полные ключи).
func get_cloud_layers() -> Array:
	return cloud_layers.duplicate(true)


## Задать слои (погода, панель, сценарий): до CloudLayers.MAX_LAYERS, ключи проверяются (normalize).
func set_cloud_layers(layers: Array) -> void:
	var keep := _drift.duplicate()
	cloud_layers = _typed(layers)
	for i in mini(keep.size(), _drift.size()):
		_drift[i] = keep[i]          # снос - на месте: облака не прыгают при правке слоя
	preset = ""


static func _typed(layers: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for l in layers:
		out.append(l if l is Dictionary else {})
	return out


## Правка одного слоя (панель): поверх - ключи l.
func set_layer(i: int, l: Dictionary) -> void:
	if i < 0 or i >= cloud_layers.size():
		return
	var all := get_cloud_layers()
	var cur: Dictionary = all[i]
	cur.merge(l, true)
	all[i] = cur
	set_cloud_layers(all)


func add_layer(genus: String, over := {}) -> int:
	if cloud_layers.size() >= CloudLayers.MAX_LAYERS:
		return -1
	var all := get_cloud_layers()
	all.append(CloudLayers.make(genus, over))
	set_cloud_layers(all)
	return all.size() - 1


func remove_layer(i: int) -> void:
	if i < 0 or i >= cloud_layers.size():
		return
	var all := get_cloud_layers()
	all.remove_at(i)
	var keep := _drift.duplicate()
	keep.remove_at(i)
	cloud_layers = _typed(all)
	for k in mini(keep.size(), _drift.size()):
		_drift[k] = keep[k]
	preset = ""


## Пресет облаков (data/cloud_presets.json): слои пресета. false - нет такого.
func apply_preset(id: String) -> bool:
	var p := CloudLayers.preset(id)
	if p.is_empty():
		return false
	cloud_layers = _typed(CloudLayers.preset_layers(id))
	for i in _drift.size():
		_drift[i] = Vector2.ZERO
	preset = id
	return true


## Пресеты для списка: [[id, название]].
static func preset_list() -> Array:
	var out := []
	for p in CloudLayers.load_presets():
		out.append([str(p.get("id", "")), str(p.get("ru", p.get("id", "")))])
	return out


## Снос слоя i ветром, м.
func layer_drift(i: int) -> Vector2:
	return _drift[i] if i >= 0 and i < _drift.size() else Vector2.ZERO


## Доля закрытого облаками неба над точкой мира (0..1) - оценка на CPU (тени, свет, погода).
func cloud_cover_at(world_pos: Vector3) -> float:
	return CloudLayers.cover_at(cloud_layers, _drift, world_pos.x, world_pos.z)


## Параметры кадра для CloudRenderer.
func cloud_params() -> Dictionary:
	var lay: Array = _packed_march
	var sd := sun_direction()
	var md := moon_direction()
	return {"layers": lay[0], "count": lay[1] if _clouds_shown() else 0, "light_dir": sd if sd.y > -0.08 else md,
		"light": 1.0, "haze": cloud_haze, "time": _time_s, "light_steps": 6, "max_dist": 90000.0, "lit": _packed_lit}


## Настройки вида облаков (CloudLight.DEFAULTS) - для CloudLight.pack.
func cloud_look() -> Dictionary:
	return {"floor": cloud_floor, "powder": cloud_powder, "ms": cloud_ms, "ambient": cloud_ambient,
		"forward": cloud_forward, "relief": cloud_relief, "warm": cloud_warm}


## Свет облаков (CloudLight.pack) по светилам и облачности; пересчёт - если что-то заметно сдвинулось (атмосфера на
## CPU - доли мс), иначе прежний.
func _update_cloud_light(sd: Vector3, md: Vector3, cov: float, st: float) -> void:
	var ld := sd if sd.y > -0.08 else md
	var illum := 0.5 * (1.0 - cos(TAU * moon_phase()))
	var key := [sd, md, cov, st, float(sky_summary["sun_k"]), sun_intensity, sky_gain, cloud_sun_gain, cloud_amb_gain,
		illum, cloud_look()]
	if not _lit_key.is_empty() and _lit_same(key, _lit_key):
		return
	_lit_key = key
	_packed_lit = CloudLight.pack({"sun_dir": sd, "moon_dir": md, "light_dir": ld, "sun_intensity": sun_intensity,
		"sky_gain": sky_gain, "moon_light": 0.02 * maxf(illum, 0.04), "cloud_sun_gain": cloud_sun_gain,
		"cloud_amb_gain": cloud_amb_gain, "cover": cov, "storm": st, "sun_k": sky_summary["sun_k"], "opts": cloud_look()})


static func _lit_same(a: Array, b: Array) -> bool:
	if (a[0] as Vector3).dot(b[0]) < 0.9999995 or (a[1] as Vector3).dot(b[1]) < 0.99999:
		return false
	for i in range(2, 10):
		if absf(float(a[i]) - float(b[i])) > 0.001:
			return false
	return a[10] == b[10]


func _clouds_shown() -> bool:
	return editor_preview or not Engine.is_editor_hint()


## Качество 0..3: разрешение и шаги марша, шаги запасного марша в небе.
func apply_quality(q: int) -> void:
	q = clampi(q, 0, 3)
	if quality != q:
		quality = q
		return
	if clouds:
		clouds.res_div = QUALITY_RES_DIV[q]
		clouds.steps = QUALITY_STEPS[q]
	if sky_mat:
		sky_mat.set_shader_parameter("fallback_steps", [16, 24, 32, 40][q])


## Облака считаются вычислительным проходом (иначе - в шейдере неба).
func gpu_clouds() -> bool:
	return clouds != null and clouds.gpu_ready


# ---------------- свет для других систем ----------------

## Прямой свет светила (солнце днём, луна ночью): цвет x сила, линейный (fx_sun_col Mariner).
func sun_color_linear() -> Vector3:
	return sun_col_lin


## Рассеянный свет неба, линейный (fx_amb_col Mariner).
func ambient_color_linear() -> Vector3:
	return amb_col_lin


## К светилу, которое сейчас светит (солнце или луна) - fx_sun_dir Mariner.
func light_direction() -> Vector3:
	var l := _sun_light if _light_is_sun else _moon_light
	if l != null and l.is_inside_tree():
		return l.global_transform.basis.z.normalized()
	return sun_direction() if _light_is_sun else moon_direction()


## Угловой радиус диска светила (рад) - для блика на воде.
func light_radius() -> float:
	return 0.00465 * sun_size if _light_is_sun else 0.0045 * moon_size


## Светит солнце (иначе луна).
func light_is_sun() -> bool:
	return _light_is_sun


# ---------------- кадр ----------------

var _packed_march := [PackedVector4Array(), 0]
var _packed_high := [PackedVector4Array(), 0]
var _packed_lit := PackedVector4Array()
var _lit_key: Array = []


func _process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	var ed := Engine.is_editor_hint()
	if not ed:
		advance(delta)
		_meteors_step(delta)
	var still := ed and _editor_still()
	if not paused and _clouds_shown() and not still:
		_time_s += delta
		for i in cloud_layers.size():
			_drift[i] = (_drift[i] as Vector2) + CloudLayers.drift_step(cloud_layers[i], delta * cloud_drift_scale)
	if still:
		var sig := _still_sig()
		_still_n = _still_n + 1 if (sig == _still_last and not _dirty) else 0
		_still_last = sig
	else:
		_still_n = 0
	still_idle = still and _still_n > STILL_FRAMES
	if not still_idle:
		update_now()
	if clouds:
		clouds.set_process(_clouds_shown())
	frame_ms = (Time.get_ticks_usec() - t0) * 0.001


# ---- 24.11: «Простой вид» в редакторе (EditorSetting terra/editor/simple_view, панель Terra) ----
## Облака не плывут, небо не пересчитывается, пока не меняются камера и настройки узла (подпись ниже): иначе
## каждый кадр - новые параметры материала и расчёт облаков, и редактор перерисовывает вид без остановки
## (замер стенда 24.11: в простое 10-60 кадр/с, без узла неба - 2.5). После изменения - ещё STILL_FRAMES кадров
## как обычно (облака на видеокарте копят историю кадров).
const STILL_FRAMES := 24
var still_idle := false
var _still_n := 0
var _still_last := 0
var _still_props: Array = []
var _still_chk_ms := -100000
var _still_on := false


func _editor_still() -> bool:
	var now := Time.get_ticks_msec()
	if now - _still_chk_ms > 1000:
		_still_chk_ms = now
		var ei = Engine.get_singleton(&"EditorInterface")
		var es = ei.get_editor_settings() if ei != null else null
		_still_on = es != null and es.has_setting("terra/editor/simple_view") and bool(es.get_setting("terra/editor/simple_view"))
	return _still_on


## Подпись состояния: сохраняемые переменные узла (настройки, слои облаков, время суток) + камера.
func _still_sig() -> int:
	if _still_props.is_empty():
		for pr in get_property_list():
			var u: int = pr["usage"]
			if (u & PROPERTY_USAGE_SCRIPT_VARIABLE) != 0 and (u & PROPERTY_USAGE_STORAGE) != 0:
				_still_props.append(pr["name"])
	var a := []
	for n in _still_props:
		a.append(get(n))
	var cam := camera()
	if cam != null:
		a.append(cam.global_transform)
		a.append(cam.fov)
		a.append(cam.get_viewport().get_visible_rect().size)
	return hash(a)


## Небо, облака и свет - по текущим времени, месту и слоям (каждый кадр; тесты и стенд - сразу).
func update_now() -> void:
	if sky_mat == null:
		return
	var shown := _clouds_shown()
	_packed_march = CloudLayers.pack_march(cloud_layers, _drift)
	_packed_high = CloudLayers.pack_high(cloud_layers, _drift)
	sky_summary = CloudLayers.summary(cloud_layers) if shown else {"cover": 0.0, "sun_k": 1.0, "storm": 0.0}
	# 19.11: камера выше облаков — солнце облаками не ослаблено (доля слоя над камерой: на верхней границе и выше — 0).
	# Раньше свет сцены на вершине над облаками был приглушён так же, как под ними.
	var span := cloud_span()
	if span.y > span.x:
		var cam := camera()
		if cam != null:
			var above := clampf((span.y - cam.global_position.y) / (span.y - span.x), 0.0, 1.0)
			above = snappedf(above, 0.02)          # небо пересчитывается при смене — шагами
			sky_summary["sun_k"] = lerpf(1.0, float(sky_summary["sun_k"]), above)
	var cov: float = sky_summary["cover"]
	var st: float = sky_summary["storm"]
	var sd := sun_direction()
	var md := moon_direction()
	var m := sky_mat
	m.set_shader_parameter("sun_dir", sd)
	m.set_shader_parameter("moon_dir", md)
	m.set_shader_parameter("storm", st)
	m.set_shader_parameter("cloud_base", _lowest_base())
	m.set_shader_parameter("cl_lay", _packed_march[0])
	m.set_shader_parameter("cl_count", _packed_march[1] if shown else 0)
	m.set_shader_parameter("hi_lay", _packed_high[0])
	m.set_shader_parameter("hi_count", _packed_high[1] if shown else 0)
	m.set_shader_parameter("halo", CloudLayers.halo_strength(cloud_layers) if shown else 0.0)
	m.set_shader_parameter("time_s", _time_s)
	m.set_shader_parameter("cloud_haze", cloud_haze)
	m.set_shader_parameter("sun_intensity", sun_intensity)
	m.set_shader_parameter("sky_gain", sky_gain)
	m.set_shader_parameter("cloud_sun_gain", cloud_sun_gain)
	m.set_shader_parameter("cloud_amb_gain", cloud_amb_gain)
	m.set_shader_parameter("exposure", exposure)
	var gpu := gpu_clouds() and clouds.texture != null and shown
	m.set_shader_parameter("use_cloud_tex", gpu)
	if gpu:
		m.set_shader_parameter("clouds_tex", clouds.texture)
	# звёзды и Млечный Путь: мир -> экваториальные (обратный поворот к star_basis)
	m.set_shader_parameter("world_to_eq", star_basis().inverse())
	m.set_shader_parameter("star_gain", star_gain)
	var mp := SkyMeteors.pack(_meteors)
	m.set_shader_parameter("met_a", mp[0])
	m.set_shader_parameter("met_b", mp[1])
	m.set_shader_parameter("met_c", mp[2])
	m.set_shader_parameter("met_count", mp[3])
	m.set_shader_parameter("mw_gain", mw_gain)
	m.set_shader_parameter("sun_radius", 0.00465 * sun_size)
	m.set_shader_parameter("moon_radius", 0.0045 * moon_size)
	var cam := camera()
	if cam:
		var vh := maxf(cam.get_viewport().get_visible_rect().size.y, 1.0)
		m.set_shader_parameter("px_ang", deg_to_rad(cam.fov) / vh)
	_update_light(sd, md, cov, st)
	_update_cloud_light(sd, md, cov, st)
	_update_cloud_shadow(sd, shown)
	_update_canopy_sun(sd)
	_update_look()
	m.set_shader_parameter("cl_lit", _packed_lit)
	_update_star_chart()
	_dirty = false


static var _cs_globals := -1
static var _canopy_global := -1
static var _look_global := -1
var _sun_ang0 := -1.0
var _adj_on := false


## VOL: пасмурность сейчас 0..1 (для экспозиции и блеска листвы): сплошная облачность и мало прямого солнца.
func overcast() -> float:
	return smoothstep(0.55, 0.95, float(sky_summary["cover"])) * (1.0 - smoothstep(0.3, 0.8, float(sky_summary["sun_k"])))


func _update_look() -> void:
	# VOL2: кривая контраста после тонмаппера (свойство окружения)
	if _env != null:
		if look_contrast > 0.001:
			_env.adjustment_enabled = true
			_env.adjustment_contrast = 1.0 + 0.18 * look_contrast
			_env.adjustment_saturation = 1.0 + 0.06 * look_contrast
			_env.adjustment_brightness = 1.0
			_adj_on = true
		elif _adj_on:
			_env.adjustment_enabled = false
			_adj_on = false
	if _look_global < 0:
		_look_global = 1 if ProjectSettings.has_setting("shader_globals/terra_look") else 0
	if _look_global == 1:
		RenderingServer.global_shader_parameter_set(&"terra_look", Vector4(look_crown, look_sky_top, look_leaf_gloss, overcast()))
		if ProjectSettings.has_setting("shader_globals/terra_look_amb"):
			RenderingServer.global_shader_parameter_set(&"terra_look_amb", Vector4(amb_col_lin.x, amb_col_lin.y, amb_col_lin.z, 0.0) * look_leaf_light)


## CL3: тени облаков - глобальные униформы (project.godot [shader_globals]): карта (CloudRenderer), её место,
## солнце и масштаб. Средний свет сцены не меняется: солнце уже ослаблено облачностью (sun_k), карта - местное
## отклонение T / sun_k (под облаком темнее, в разрывах светлее). Сплошная облачность (sun_k ~ 0), солнце у
## горизонта, луна - тени гаснут.
## GR3: то же для своих проходов RenderingDevice (лучи леса): {"tex": RID карты, "rect", "sun", "cap"}; {} - теней нет.
var cloud_shadow_gpu := {}


func _update_cloud_shadow(sd: Vector3, shown: bool) -> void:
	if _cs_globals < 0:
		_cs_globals = 1 if ProjectSettings.has_setting("shader_globals/terra_cloud_shadow_rect") else 0
	if _cs_globals == 0:
		return
	var on := cloud_shadows and shown and gpu_clouds() and clouds.shadow_texture != null and clouds.shadow_rect.w > 0.0
	if clouds:
		clouds.shadows = cloud_shadows and shown
	if not on:
		RenderingServer.global_shader_parameter_set(&"terra_cloud_shadow_rect", Vector4(0, 0, 1, 0))
		cloud_shadow_gpu = {}
		return
	var sun_k: float = float(sky_summary["sun_k"])
	var w := cloud_shadow_strength * smoothstep(0.03, 0.12, sun_k) * smoothstep(0.05, 0.2, sd.y) * (1.0 if _light_is_sun else 0.0)
	RenderingServer.global_shader_parameter_set(&"terra_cloud_shadow", clouds.shadow_texture)
	RenderingServer.global_shader_parameter_set(&"terra_cloud_shadow_rect", clouds.shadow_rect)
	var ly := maxf(sd.y, 0.02)
	RenderingServer.global_shader_parameter_set(&"terra_cloud_shadow_sun", Vector4(sd.x / ly, sd.z / ly, 1.0 / maxf(sun_k, 0.05), w))
	var dl := sun_col_lin.dot(Vector3(0.2126, 0.7152, 0.0722))
	var al := amb_col_lin.dot(Vector3(0.2126, 0.7152, 0.0722))
	RenderingServer.global_shader_parameter_set(&"terra_cloud_shadow_k", Vector4(dl, al, sd.y, minf(1.0 / maxf(sun_k, 0.05), 3.0)))
	# 19.11: высоты облаков, дающих тень: точка выше их верха тени не получает
	var span := cloud_span()
	if ProjectSettings.has_setting("shader_globals/terra_cloud_shadow_alt"):
		RenderingServer.global_shader_parameter_set(&"terra_cloud_shadow_alt", Vector4(span.x, span.y, 0, 0) if span.y > span.x else Vector4.ZERO)
	cloud_shadow_gpu = {"tex": clouds.shadow_texture.texture_rd_rid, "rect": clouds.shadow_rect,
		"sun": Vector4(sd.x / ly, sd.z / ly, 1.0 / maxf(sun_k, 0.05), w), "cap": minf(1.0 / maxf(sun_k, 0.05), 3.0)}


## FL2 (forest_light_plan.md): солнце для тени сквозь полог (terra_canopy.gdshaderinc) — глобальная terra_canopy_sun:
## направление к солнцу (L.x / L.y, L.z / L.y), доля прямого света в освещении (по яркости; луна, солнце у горизонта —
## 0), начало перехода от карт теней (0.8 дальности теней солнца).
func _update_canopy_sun(sd: Vector3) -> void:
	if _canopy_global < 0:
		_canopy_global = 1 if ProjectSettings.has_setting("shader_globals/terra_canopy_sun") else 0
	if _canopy_global == 0:
		return
	var ly := maxf(sd.y, 0.02)
	var dl := sun_col_lin.dot(Vector3(0.2126, 0.7152, 0.0722))
	var al := amb_col_lin.dot(Vector3(0.2126, 0.7152, 0.0722))
	var r := dl / maxf(dl + al, 1e-4) * smoothstep(0.02, 0.1, sd.y) * (1.0 if _light_is_sun else 0.0)
	var dist := 100.0
	if _sun_light != null:
		dist = _sun_light.directional_shadow_max_distance
	RenderingServer.global_shader_parameter_set(&"terra_canopy_sun", Vector4(sd.x / ly, sd.z / ly, r, 0.8 * dist))


## Высоты облаков, которые рисуются объёмом и дают тень: (нижнее основание, верхний верх), м; нет таких — (0, 0).
func cloud_span() -> Vector2:
	var cb := INF
	var ct := -INF
	for l in cloud_layers:
		if CloudLayers.is_high(str(l.get("genus", ""))) or float(l.get("coverage", 0.0)) <= 0.001 or float(l.get("density", 1.0)) <= 0.0:
			continue
		cb = minf(cb, float(l["base"]))
		ct = maxf(ct, float(CloudLayers.render_params(l)["top"]))
	return Vector2(cb, ct) if ct > cb else Vector2.ZERO


func _lowest_base() -> float:
	var b := 1500.0
	for l in cloud_layers:
		if not CloudLayers.is_high(str(l["genus"])) and float(l["coverage"]) > 0.05:
			b = minf(b, float(l["base"]))
	return b


## Свет солнца и луны (как StormFX._update_sky): солнце через атмосферу и облака; ночью - луна.
func _update_light(sd: Vector3, md: Vector3, cov: float, st: float) -> void:
	var alt := sd.y
	var air := 1.0 / maxf(alt + 0.15 * pow(maxf(93.885 - rad_to_deg(acos(clampf(alt, -1, 1))), 0.01), -1.253), 0.02)
	var tr := Vector3(exp(-0.06 * air), exp(-0.11 * air), exp(-0.25 * air))
	var day := smoothstep(-0.05, 0.08, alt)
	var cloud_k: float = float(sky_summary["sun_k"]) * lerpf(1.0, 0.75, st)
	# VOL2: мягкое солнце сквозь пелену (в пасмурно - не ноль: видно направление света)
	var oc_sun := look_overcast_sun * overcast()
	cloud_k = maxf(cloud_k, 0.2 * oc_sun * lerpf(1.0, 0.5, st))
	var sun_e := sun_energy * day * cloud_k
	# луна: в ~400 тыс. раз слабее солнца; освещённая доля диска - по фазе
	var illum := 0.5 * (1.0 - cos(TAU * moon_phase()))
	sky_mat.set_shader_parameter("moon_light", 0.02 * maxf(illum, 0.04) * night_gain * moon_sky_k)
	var moon_e := moon_energy * night_gain * illum * (1.0 - day) * smoothstep(-0.05, 0.1, md.y) * lerpf(1.0, 0.2, cov)
	_light_is_sun = sun_e >= moon_e
	moon_vol = moon_vol_density * illum * (1.0 - day) * smoothstep(-0.05, 0.1, md.y) * lerpf(1.0, 0.3, cov)
	_update_moon_fog()
	sky_mat.set_shader_parameter("night_amb", Vector3(0.55, 0.75, 1.0) * night_ambient * (1.0 - day) * lerpf(1.0, 0.5, cov))
	sky_mat.set_shader_parameter("night_glow", Vector3(0.55, 0.75, 1.0) * night_glow * (1.0 - day) * lerpf(1.0, 0.5, cov))
	sky_mat.set_shader_parameter("moon_halo", moon_halo * illum * (1.0 - day) * smoothstep(-0.05, 0.1, md.y) * lerpf(1.0, 0.3, cov))
	var pal := palette.evaluate(rad_to_deg(asin(clampf(alt, -1.0, 1.0))), cov, st)
	var pmix: float = pal["mix"]
	sky_mat.set_shader_parameter("sky_mix", pmix)
	sky_mat.set_shader_parameter("sky_zen", pal["zen"])
	sky_mat.set_shader_parameter("sky_hor", pal["hor"])
	sky_mat.set_shader_parameter("sky_sea", pal["sea"])
	sky_mat.set_shader_parameter("sky_sat", pal["sat"])
	sky_mat.set_shader_parameter("sky_val", pal["val"])
	var col := Color(1, 1, 1)
	var energy := 0.0
	if _light_is_sun:
		col = Color(tr.x, tr.y, tr.z).lerp(Color(0.85, 0.88, 0.92), clampf(cov * 0.8, 0.0, 1.0))
		energy = sun_e
	else:
		col = Color(0.6, 0.68, 0.85)
		energy = moon_e * moon_ground_gain
	col = SkyPalette.tint(col, pal["sun"], pmix)
	var warm := clampf((air_temp - 12.0) / 25.0, -1.0, 1.0) * temp_warmth * day
	var warm_k := Color(1.0 + warm, 1.0, 1.0 - warm * 1.2)
	col = Color(col.r * warm_k.r, col.g, col.b * warm_k.b)
	if _sun_light != null:
		# VOL2: в пасмурно тени шире и мягче (угловой размер источника - до 6 градусов: свет от яркой части пелены)
		if _sun_ang0 < 0.0:
			_sun_ang0 = _sun_light.light_angular_distance
		var ang0 := maxf(_sun_ang0, sun_angular_min)
		_sun_light.light_angular_distance = lerpf(ang0, maxf(ang0, 6.0), oc_sun)
		_orient(_sun_light, sd)
		_sun_light.visible = _light_is_sun
		if _light_is_sun:
			_sun_light.light_color = col
			_sun_light.light_energy = energy
	if _moon_light != null and _moon_light != _sun_light:
		_orient(_moon_light, md)
		_moon_light.visible = not _light_is_sun
		_moon_light.light_volumetric_fog_energy = moon_fog_energy
		if not _light_is_sun:
			_moon_light.light_color = col
			_moon_light.light_energy = energy
	if _env != null:
		if drive_exposure:
			_env.tonemap_exposure = lerpf(1.7, 1.0, day)
		if drive_fog:
			var fc := fog_day_color.lerp(Color(0.42, 0.46, 0.5), maxf(st, cov * 0.5)) * lerpf(0.002 + 0.004 * illum, 1.0, day)
			_env.fog_light_color = SkyPalette.tint(fc, pal["hor"], pmix) * float(pal["val"])
			# 15.11: воздушная перспектива Godot берёт радиацию кубкарты (там ночной ambient в разы ярче видимого неба) -
			# ночью гасим её, иначе дальний хребет светлее неба и «как снег»
			if _ap0 < 0.0:
				_ap0 = _env.fog_aerial_perspective
			_env.fog_aerial_perspective = _ap0 * lerpf(night_aerial, 1.0, day)
			# 15.11: объёмный туман ночью — подмешанный ambient (кубкарта) тоже светит дальний рельеф «молоком»
			if _vai0 < 0.0:
				_vai0 = _env.volumetric_fog_ambient_inject
			_env.volumetric_fog_ambient_inject = _vai0 * lerpf(night_fog_ambient, 1.0, day)
	var sc := col * energy
	sun_col_lin = Vector3(sc.r, sc.g, sc.b)
	var amb := Color(0.5, 0.58, 0.68).lerp(Color(0.46, 0.49, 0.53), cov) * lerpf((0.006 + 0.012 * illum) * night_gain, 0.75, day) * lerpf(1.0, 0.7, st)
	amb = SkyPalette.tint(amb, (pal["zen"] + pal["hor"]) * 0.5, pmix) * float(pal["val"])
	amb = Color(amb.r * warm_k.r, amb.g, amb.b * warm_k.b)
	amb_col_lin = Vector3(amb.r, amb.g, amb.b)



var _moon_fog: FogVolume
var _moon_fog_mat: FogMaterial


## 15.11: местная лунная дымка - FogVolume (коробка) вокруг камеры с плотностью moon_vol; без глобальной добавки к туману окружения.
func _update_moon_fog() -> void:
	if not is_inside_tree() or Engine.is_editor_hint():
		return
	if _moon_fog == null:
		_moon_fog = FogVolume.new()
		_moon_fog.name = "MoonFog"
		_moon_fog.shape = RenderingServer.FOG_VOLUME_SHAPE_BOX
		_moon_fog_mat = FogMaterial.new()
		_moon_fog_mat.albedo = Color(0.8, 0.88, 1.0)
		_moon_fog_mat.edge_fade = 0.25
		_moon_fog.material = _moon_fog_mat
		add_child(_moon_fog, false, Node.INTERNAL_MODE_FRONT)
	_moon_fog.visible = moon_vol > 1e-5
	if not _moon_fog.visible:
		return
	_moon_fog_mat.density = moon_vol
	_moon_fog.size = Vector3(moon_fog_extent, moon_fog_height, moon_fog_extent)
	var cam := camera()
	if cam != null:
		_moon_fog.global_transform = Transform3D(Basis.IDENTITY, cam.global_position + Vector3(0.0, moon_fog_height * 0.5 - 1.7, 0.0))


static func _orient(l: DirectionalLight3D, to_light: Vector3) -> void:
	if not l.is_inside_tree():
		return
	l.global_basis = Basis.looking_at(-to_light, Vector3.UP if absf(to_light.y) < 0.99 else Vector3.FORWARD)


func _update_star_chart() -> void:
	if not (show_constellations or show_star_names):
		if star_chart:
			star_chart.show_lines = false
			star_chart.show_names = false
		return
	if star_chart == null:
		star_chart = StarChart.new()
		star_chart.name = "StarChart"
		star_chart.fx = self
		add_child(star_chart, false, Node.INTERNAL_MODE_FRONT)
	star_chart.show_lines = show_constellations
	star_chart.show_names = show_star_names


## Строка состояния (панель): время, высота солнца, слои, облака на GPU или в небе.
func status_text() -> String:
	var s := "%02d:%02d, день %d · солнце %.1f°" % [int(time_of_day), int(fposmod(time_of_day, 1.0) * 60.0), day_of_year, sun_elevation()]
	s += " · слоёв %d, облачность %d %%" % [cloud_layers.size(), roundi(float(sky_summary["cover"]) * 100.0)]
	s += " · облака: " + ("GPU" if gpu_clouds() else "шейдер неба")
	return s
