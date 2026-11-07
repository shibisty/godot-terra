@tool
@icon("res://addons/terra_water/icon_water.svg")
class_name TerraWaterBody
extends Node3D
## WT3-WT5: водоём - узел внутри TerraTerrain (как TerraArea / TerraRoad): озеро (TerraLake), река (TerraRiver),
## лужи (TerraPuddles). Общее: пресет воды (вид - TerraWater.look), укрытость от ветра, дождь (рябь капель), меш воды
## (служебный узел, в сцену не сохраняется - строится заново при загрузке из настроек узла и рельефа), материал -
## шейдер моря в режиме водоёма (TerraWater.make_material), волны - тот же банк FFT (TerraWater.wave_source).
## Данные считаются в своём потоке (Thread, не пул: пул занят запеканием Terra, а главный поток, ждущий пул, мог
## держать блокировку скриптов - взаимная блокировка на двух ядрах): задание собирает главный поток (_make_job: снимок кэша мира),
## поток считает (_compute), главный поток применяет (_apply). Правка рельефа (tile_changed) - пересборка через 0.5 с.
## Координаты данных - оси рельефа (TerraTerrain: его локальные м; мир = они + плавающее начало); без рельефа -
## координаты сцены и world_override (тесты).

signal water_changed

## Скрипты, которые зовёт поток сборки, - загружены заранее (загрузка класса в потоке, пока главный поток грузит
## ресурс и ждёт пул потоков, - взаимная блокировка на двух ядрах).
const _THREAD_DEPS := [preload("res://addons/terra_water/core/water_grid.gd"),
	preload("res://addons/terra_water/core/water_flood.gd"), preload("res://addons/terra_water/core/water_channel.gd")]

## Пресет воды (id из data/water/presets.json).
@export var preset := "svitiaz":
	set(v):
		preset = v
		if _mat != null:
			TerraWater.apply_look(_mat, v)
		water_changed.emit()
## Укрытость от ветра: множитель ветра над водой (лес, обрывы - меньше; 1 - открыто).
@export_range(0.0, 1.5, 0.01) var wind_k := 1.0
## Дождь 0..1: рябь от капель на воде.
@export_range(0.0, 1.0, 0.01) var rain := 0.0
@export_tool_button("Перестроить") var rebuild_button = request_rebuild

## Мир рельефа без узла TerraTerrain (тесты, синтетика): координаты мира = координаты сцены.
var world_override: TerraWorld = null
## Статистика последней сборки (площадь, глубины, время ...).
var stats := {}
var build_ms := 0.0
var version := 0

var _mi: MeshInstance3D
var _mat: ShaderMaterial
var _thread: Thread = null
var _job := {}
var _queued := false
var _dirty_t := -1.0
var _world_ref: TerraWorld = null
var _src: TerraOcean = null
var _w_t := -1000.0
var _casc := Vector4.ZERO


func _enter_tree() -> void:
	TerraWater.register(self)


func _exit_tree() -> void:
	TerraWater.unregister(self)
	wait()
	if _world_ref != null and _world_ref.tile_changed.is_connected(_on_tile_changed):
		_world_ref.tile_changed.disconnect(_on_tile_changed)
	_world_ref = null


func _ready() -> void:
	set_notify_transform(true)
	request_rebuild()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSFORM_CHANGED:
		_on_moved()


## Узел сдвинули (гизмо): по умолчанию - пересобрать.
func _on_moved() -> void:
	request_rebuild()


# ---------------- рельеф ----------------

## Рельеф (ближайший предок TerraTerrain) или null.
func terrain() -> TerraTerrain:
	var n := get_parent()
	while n != null:
		if n is TerraTerrain:
			return n
		n = n.get_parent()
	return null


## Мир рельефа (world_override важнее).
func world() -> TerraWorld:
	if world_override != null:
		return world_override
	var t := terrain()
	return t.world if t != null else null


## Преобразование осей рельефа в сцену.
func frame() -> Transform3D:
	var t := terrain()
	if t != null and t.is_inside_tree():
		return t.global_transform
	return Transform3D.IDENTITY


## Точка сцены -> оси рельефа.
func to_frame(p: Vector3) -> Vector3:
	return frame().affine_inverse() * p


## Сдвиг мира относительно осей рельефа (плавающее начало): мир = оси рельефа + сдвиг.
func origin_offset() -> Vector3:
	var t := terrain()
	if world_override == null and t != null and t.origin != null:
		return Vector3(t.origin.origin_x, t.origin.origin_y, t.origin.origin_z)
	return Vector3.ZERO


## Высота рельефа в осях рельефа (x, z) (NaN - нет данных; load - догрузить тайлы).
func ground_at(x: float, z: float, load := true) -> float:
	var w := world()
	if w == null:
		return NAN
	var o := origin_offset()
	var h := w.height_at(x + o.x, z + o.z, 0, -1, load)
	return h - o.y if not is_nan(h) else NAN


## Положение узла в осях рельефа.
func frame_position() -> Vector3:
	return to_frame(global_position) if is_inside_tree() else position


# ---------------- сборка ----------------

## Пересобрать (отложенно, раз за кадр).
func request_rebuild() -> void:
	if _queued or not is_inside_tree():
		return
	_queued = true
	_start.call_deferred()


func _start() -> void:
	_queued = false
	if not is_inside_tree():
		return
	_link_world()
	if _thread != null:
		_dirty_t = 0.0          # идёт сборка - после неё ещё раз
		return
	var job := _make_job()
	if job.is_empty():
		_apply({})
		return
	job["t0"] = Time.get_ticks_usec()
	job["version"] = version + 1
	_job = job
	_thread = Thread.new()
	_thread.start(_run_job, Thread.PRIORITY_LOW)


func _run_job() -> void:
	_compute(_job)


## Собрать сразу (тесты, инструменты редактора).
func rebuild_now() -> void:
	wait()
	_link_world()
	var job := _make_job()
	if not job.is_empty():
		job["t0"] = Time.get_ticks_usec()
		_compute(job)
	_apply(job)


## Дождаться потока.
func wait() -> void:
	if _thread != null:
		_thread.wait_to_finish()
		_thread = null
		_finish(_job)
		_job = {}


func busy() -> bool:
	return _thread != null or _queued


func _poll() -> void:
	if _thread != null and not _thread.is_alive():
		_thread.wait_to_finish()
		_thread = null
		_finish(_job)
		_job = {}
	if _dirty_t >= 0.0 and _thread == null and Time.get_ticks_msec() * 0.001 - _dirty_t > 0.5:
		_dirty_t = -1.0
		request_rebuild()


func _finish(job: Dictionary) -> void:
	if not is_inside_tree():
		return
	_apply(job)


## Задание сборки (главный поток): пусто - воды нет. Переопределяют наследники.
func _make_job() -> Dictionary:
	return {}


## Расчёт (поток). Переопределяют наследники.
func _compute(_j: Dictionary) -> void:
	pass


## Применить результат (главный поток): меш, данные. Наследники зовут _set_mesh и заполняют stats.
func _apply(job: Dictionary) -> void:
	raster = job.get("raster", {})
	if not raster.is_empty():
		raster["body"] = self
	if job.has("t0"):
		build_ms = (Time.get_ticks_usec() - int(job["t0"])) * 0.001
	version += 1
	update_gizmos()
	water_changed.emit()


func _link_world() -> void:
	var w := world()
	if w == _world_ref:
		return
	if _world_ref != null and _world_ref.tile_changed.is_connected(_on_tile_changed):
		_world_ref.tile_changed.disconnect(_on_tile_changed)
	_world_ref = w
	if w != null:
		w.tile_changed.connect(_on_tile_changed)


func _on_tile_changed(_t: TerraTile) -> void:
	if _dirty_t < 0.0:
		_dirty_t = Time.get_ticks_msec() * 0.001


# ---------------- меш и материал ----------------

## Меш воды из массивов (оси рельефа); пусто - убрать.
func _set_mesh(arrays: Array, aabb_pad := 1.0) -> void:
	if arrays.is_empty() or (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).is_empty():
		if _mi != null:
			_mi.mesh = null
		return
	if _mi == null or not is_instance_valid(_mi):
		_mi = MeshInstance3D.new()
		_mi.name = "WaterMesh"
		_mi.set_meta(&"terra_internal", true)
		_mi.top_level = true
		_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_mi, false, Node.INTERNAL_MODE_BACK)
	if _mat == null:
		_mat = TerraWater.make_material(preset)
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_mi.mesh = am
	_mi.material_override = _mat
	_mi.global_transform = frame()
	var ab := am.get_aabb()
	_mi.custom_aabb = ab.grow(aabb_pad)


## Меш воды (служебный узел) или null.
func mesh_instance() -> MeshInstance3D:
	return _mi if _mi != null and is_instance_valid(_mi) else null


func material() -> ShaderMaterial:
	return _mat


# ---------------- кадр ----------------

func _process(_delta: float) -> void:
	_poll()
	TerraWater.update_map(terrain())      # WT1: карта воды мира (раз в 0.25 с - проверка, сборка в потоке)
	if _mi == null or not is_instance_valid(_mi) or _mi.mesh == null or _mat == null:
		return
	var fr := frame()
	if not _mi.global_transform.is_equal_approx(fr):
		_mi.global_transform = fr
	if not TerraWater.visuals_enabled():
		return
	_src = TerraWater.wave_source(self)
	TerraWater.apply_frame(_mat, _src)
	var now := Time.get_ticks_msec() * 0.001
	if now - _w_t > 0.5:
		_w_t = now
		_casc = cascade_weights()
	_mat.set_shader_parameter("inland_casc", _casc)
	_mat.set_shader_parameter("rain", rain)
	_frame_uniforms(_mat)


## Веса каскадов FFT для этого водоёма (наследники: разгон, глубина).
func cascade_weights() -> Vector4:
	return Vector4.ZERO


## Униформы своего вида (режим, шаг сетки, Hs ...).
func _frame_uniforms(_m: ShaderMaterial) -> void:
	pass


# ---------------- запрос ----------------

## Вода в точке сцены pos: {level (сцены), depth, flow (сцены, м/с), kind, preset, body} или пусто.
func water_at(_pos: Vector3) -> Dictionary:
	return {}


## WT1: растр воды водоёма для карты воды (TerraWaterMap): уровень и течение на своей сетке в мировых координатах
## ({level (мир, м; NaN - сухо), nx, nz, step, x0, z0, fx, fz, body}); пусто - воды нет. Считается в потоке сборки
## (_compute кладёт job["raster"]), отдаётся готовым.
var raster := {}


func water_raster() -> Dictionary:
	return raster


## Тип для запроса и панели.
func kind() -> String:
	return "none"


## Строка для списка панели.
func summary() -> String:
	return "%s (%s)" % [name, kind()]


## Ответ запроса: уровень и течение - из осей рельефа в сцену.
func _answer(level_f: float, depth: float, flow_f: Vector3, at_f: Vector2) -> Dictionary:
	var fr := frame()
	var lv := (fr * Vector3(at_f.x, level_f, at_f.y)).y
	return {"level": lv, "depth": depth, "flow": fr.basis * flow_f, "kind": kind(), "preset": preset, "body": self}
