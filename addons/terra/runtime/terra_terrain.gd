@tool
class_name TerraTerrain
extends Node3D
## Узел «рельеф Terra» для сцены — мир по пути world_path, подгрузка, рендер CDLOD, коллизия, плавающее начало.
## В редакторе — тот же рендер вокруг камеры редактора (кисти — панель Terra, когда узел выделен); в игре — вокруг
## текущей камеры (её корень добавляется в группу сдвига начала, если auto_shift_camera). Служебные узлы создаются при
## запуске и в сцену не сохраняются. Изменённый мир сохраняется вместе со сценой (Ctrl+S) или save().
##
## Перенесено из старой Terra (ветка old, runtime/terra_terrain.gd, TS3) без материала TS6, погоды, воды, зон и
## заместителя для лучей — они вернутся своими этапами.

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
## Кривизна планеты: 1 — Земля, больше — планета меньше, 0 — плоско.
@export_range(0.0, 10000.0, 0.01, "exp", "or_greater") var planet_curvature := 1.0:
	set(v):
		planet_curvature = v
		if renderer:
			renderer.planet_radius = planet_radius()
@export var auto_shift_camera := true
@export var floating_origin_in_game := true
## Уровень моря, м: поля признаков (вода, расстояние до воды); ниже него земля просто мокрая — без снега, льда и луж.
@export var water_level := -100000.0
## Когда в сцене есть «Погода» (TerraWeather), состояния задаёт она, а ползунки ждут.
@export_group("Состояния земли")
## Мокрая земля: темнеет и блестит, первыми — низкие места.
@export_range(0.0, 1.0, 0.01) var wetness := 0.0:
	set(v):
		wetness = v
		_apply_states()
## Уровень воды в лужах: стоит на ровном, до ~8°.
@export_range(0.0, 1.0, 0.01) var puddles := 0.0:
	set(v):
		puddles = v
		_apply_states()
## Дождь: круги от капель на лужах.
@export_range(0.0, 1.0, 0.01) var rain := 0.0:
	set(v):
		rain = v
		_apply_states()
## Сухая земля: светлее и пыльнее; у материалов со своим состоянием — корка и трещины.
@export_range(0.0, 1.0, 0.01) var dry := 0.0:
	set(v):
		dry = v
		_apply_states()
## Мороз: иней, промёрзшая земля, лёд на лужах.
@export_range(0.0, 1.0, 0.01) var ice := 0.0:
	set(v):
		ice = v
		_apply_states()
## Снег: сначала пудра в низких местах, к 1 — сплошной; на крутом и под сводами не лежит.
@export_range(0.0, 1.0, 0.01) var snow := 0.0:
	set(v):
		snow = v
		_apply_states()
@export_group("Поля признаков")
## Раскраска по полю (0 — нет, далее TerraFields.NAMES по порядку).
@export_enum("Нет", "Уклон", "Экспозиция", "Кривизна", "Кривизна профильная", "Кривизна плановая", "Водосбор",
		"TWI", "Глубина низины", "Расстояние до воды", "Инсоляция", "Температура", "Уровень озера")
var debug_field := 0:
	set(v):
		debug_field = v
		_apply_debug_field()
@export_range(0, 12) var field_level := 1:
	set(v):
		field_level = v
		_apply_debug_field()

var world: TerraWorld = null
var origin: TerraOrigin = null
var streamer: TerraStreamer = null
var renderer: TerraRenderer = null
var layers: TerraLayers = null          ## T5: слои материалов земли (список — в мире)
var collider: TerraCollider = null
var fields: TerraFields = null
## Области (TerraArea) менялись — правила по областям пересчитать (правила — с материалами, T5).
var areas_dirty := false
var _cam: Camera3D = null
var _shore := {}                        ## берег от моря (set_shore); в сцену не сохраняется
var _weather := {}                      ## земля от погоды (set_weather_ground); в сцену не сохраняется

const GROUP := &"terra_terrain"

const EARTH_RADIUS := 6371000.0


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	_reload()


func _exit_tree() -> void:
	if streamer:
		streamer.stop_threads()
	if fields:
		fields.stop(false)


## Остановить потоки и дождаться их — перед выходом из игры. Иначе поток полей (stop(false) в _exit_tree) может
## пережить выгрузку библиотеки terracore: падение 0xC0000005 при выходе (ПК 20.12, стенд с полем уклона; то же было
## в старой Terra при закрытии редактора, 24.11). Закрытие окна вызывает это само; get_tree().quit() — вызвать до него.
func shutdown() -> void:
	if streamer:
		streamer.stop_threads()
	if fields:
		fields.stop(true)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		shutdown()


func _reload() -> void:
	for ch in get_children(true):
		if ch.has_meta(&"terra_internal"):
			if ch is TerraStreamer:
				(ch as TerraStreamer).stop_threads()
			remove_child(ch)
			ch.queue_free()
	_cam = null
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
	renderer.set_world(world)
	layers = TerraLayers.new(world)
	# в редакторе мир без слоёв получает основной слой «Грязь» из библиотеки материалов (один раз на мир);
	# самопроверка редактора делает это сама — её мир должен оставаться как был
	if Engine.is_editor_hint() and OS.get_environment("TERRA_SELFTEST") == "":
		layers.ensure_default()
	renderer.set_layers(layers)
	renderer.origin = origin
	renderer.fields = fields
	renderer.show_lod = show_lod
	renderer.planet_radius = planet_radius()
	_apply_debug_field()
	_apply_states()
	if collision_in_game and not Engine.is_editor_hint():
		collider = _internal(TerraCollider.new(), "Collision")
		collider.world = world
		collider.origin = origin
	TerraVolumeEdit.load_pieces(self)


func _apply_states() -> void:
	if renderer == null:
		return
	renderer.wetness = wetness
	renderer.puddles = puddles
	renderer.rain = rain
	renderer.snow = snow
	renderer.ice = ice
	renderer.dry = dry
	renderer.weather = _weather
	renderer.shore = _shore


## Земля от погоды (узел TerraWeather, WeatherGround): {step — высота пояса, м; s — по поясам Vector4(мокро, сухо, лёд,
## снег); p — по поясам вода в лужах на плотном, среднем, пористом грунте; trend — Vector4 −1…1; rain 0…1}. Пусто —
## снова действуют ползунки «Состояния земли».
func set_weather_ground(g: Dictionary) -> void:
	_weather = g
	if renderer != null:
		renderer.weather = g


## Берег от моря (TerraOcean, каждый кадр): накат волн, плёнка и мокрая земля — параметры terra_shore.gdshaderinc по
## именам. Пусто — у уровня воды просто мокрая полоса.
func set_shore(params: Dictionary) -> void:
	_shore = params
	if renderer != null:
		renderer.shore = params


func _apply_debug_field() -> void:
	if renderer == null:
		return
	renderer.set_overlay(TerraFields.NAMES[debug_field - 1] if debug_field > 0 else "", field_level)


func _internal(n: Node, nm: String) -> Node:
	n.name = nm
	n.set_meta(&"terra_internal", true)
	add_child(n, false, Node.INTERNAL_MODE_BACK)
	return n


func _process(_d: float) -> void:
	if world == null or renderer == null:
		return
	renderer.sea_level = water_level
	var cam := renderer._find_camera()
	if cam != _cam:
		_cam = cam
		renderer.camera = cam
		streamer.target = cam
		if collider:
			collider.target = cam
		if not Engine.is_editor_hint() and cam != null:
			origin.follow = cam
			if auto_shift_camera and not cam.is_in_group(TerraOrigin.GROUP):
				cam.add_to_group(TerraOrigin.GROUP)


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
	if world == null:
		return OK
	var e := world.save()
	var e2 := TerraVolumeEdit.save_pieces(self)       # объём (тоннели) — в папке мира, рядом с тайлами
	return e if e != OK else e2


## Есть ли несохранённые изменения рельефа.
func is_dirty() -> bool:
	if world == null:
		return false
	if get_meta(&"terra_volume_dirty", false) or world.meta_dirty:
		return true
	for k in world.cached_keys():
		if world.cached_by_key(k).dirty:
			return true
	return false


## Области (TerraArea) — потомки узла (T4).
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
