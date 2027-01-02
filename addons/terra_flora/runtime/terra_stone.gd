@tool
class_name TerraStone
extends Node3D
## Камень: порода, размер, зерно. Форму строит генератор в фоне (три уровня детализации), поверхность — потребитель проекта
## из редактора материалов; мокнет, леденеет и заносится снегом вместе с землёй (TerraFloraHub ← TerraWeather).
## Перенесено из старой Terra (TerraRockLab). Начало координат — на земле под камнем.

signal built

const LOD_PIXELS := Vector3(260.0, 90.0, 4.0)

@export_enum("granite") var species := "granite":
	set(v):
		species = v
		_queue()
## Радиус, м.
@export_range(0.03, 5.0, 0.01, "or_greater") var size := 0.8:
	set(v):
		size = v
		_queue()
@export var seed := 1:
	set(v):
		seed = v
		_queue()
## Какая доля высоты — в земле.
@export_range(0.0, 0.8, 0.01) var sink := 0.18:
	set(v):
		sink = v
		_place()
## Мох и окисная корка: −1 — как у породы.
@export_range(-1.0, 1.0, 0.01) var moss := -1.0:
	set(v):
		moss = v
		_queue()
@export_range(-1.0, 1.0, 0.01) var oxide := -1.0:
	set(v):
		oxide = v
		_queue()
## Проект из редактора материалов вместо породного: имя из библиотеки или пакета, либо путь.
@export var material := "":
	set(v):
		material = v
		_queue()
@export var collision := true:
	set(v):
		collision = v
		_setup_collision()
@export_range(-1, 2) var force_lod := -1:
	set(v):
		force_lod = v
		_ranges()

var stats := {}                         ## tris по уровням, height, bottom
var problem := ""

var _lods: Array[MeshInstance3D] = []
var _body: StaticBody3D
var _dirty := false
var _task := -1
var _result: Array = []
var _vk := 0.0
var _check := 0.0


func _validate_property(p: Dictionary) -> void:
	if p["name"] == "species":
		p["hint_string"] = TerraFloraPresets.hint(TerraStoneLab.presets())
	elif p["name"] == "material":
		p["hint"] = PROPERTY_HINT_ENUM_SUGGESTION
		p["hint_string"] = ",".join(TerraFloraProjects.names())


func _enter_tree() -> void:
	TerraFloraHub.shared().enter()
	_queue()


func _exit_tree() -> void:
	_wait_task()
	TerraFloraHub.shared().leave()


func _queue() -> void:
	if _dirty or not is_inside_tree():
		return
	_dirty = true
	_start.call_deferred()


func building() -> bool:
	return _dirty or _task >= 0


func _start() -> void:
	if not _dirty or not is_inside_tree() or _task >= 0:
		return
	_dirty = false
	var sp := TerraStoneLab.spec(species)
	problem = ""
	if not TerraFloraLab.available():
		problem = "нет генератора камней: соберите библиотеку (particles_native.bat)"
	elif sp.is_empty():
		problem = "нет породы «%s»" % species
	if problem != "":
		push_warning("TerraStone: " + problem)
		return
	_result = []
	var out := _result
	var s := seed
	var r := size
	_task = WorkerThreadPool.add_task(func() -> void:
		for lod in 3:
			out.append(TerraStoneLab.generate_raw(sp, s, r, lod)), false, "Terra: камень")


func _wait_task() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


## Дождаться сборки (тесты, запекание сцен).
func build_now() -> void:
	_start()
	_finish()
	if _dirty:
		_start()
		_finish()


func _finish() -> void:
	if _task < 0:
		return
	_wait_task()
	if _dirty:
		_start.call_deferred()
		return
	stats = {}
	var counts := PackedInt32Array()
	for lod in 3:
		var raw: Dictionary = _result[lod]
		if raw.is_empty():
			problem = "генератор не построил камень"
			push_warning("TerraStone: " + problem)
			return
		if _lods.size() <= lod:
			var mi := MeshInstance3D.new()
			mi.name = "Lod%d" % lod
			add_child(mi, false, Node.INTERNAL_MODE_BACK)
			_lods.append(mi)
		# материал у каждого уровня свой: лес держит в нём дальности (TerraTree.share_lod)
		_lods[lod].mesh = TerraStoneLab.build_mesh(raw, TerraStoneLab.material(TerraStoneLab.spec(species), seed, {"moss": moss, "oxide": oxide, "material": material}))
		counts.append((raw["idx"] as PackedInt32Array).size() / 3)
		if lod == 0:
			stats["bottom"] = (raw["bmin"] as Vector3).y
			stats["height"] = (raw["bmax"] as Vector3).y - (raw["bmin"] as Vector3).y
	stats["tris"] = counts
	_result = []
	_place()
	_vk = 0.0
	_ranges()
	_setup_collision()
	built.emit()


func height() -> float:
	return float(stats.get("height", 0.0))


## Поставить на землю с учётом sink.
func _place() -> void:
	var y := -float(stats.get("bottom", 0.0)) - height() * sink
	for mi in _lods:
		mi.position.y = y
	if _body != null:
		_body.position.y = y


func _process(dt: float) -> void:
	if _task >= 0:
		if WorkerThreadPool.is_task_completed(_task):
			_finish()
		return
	_check -= dt
	if _check <= 0.0:
		_check = TerraTree.CHECK
		if absf(TerraTree.view_k(self) / maxf(_vk, 1e-3) - 1.0) > 0.03:
			_ranges()


func _ranges() -> void:
	if _lods.size() < 3 or not is_inside_tree():
		return
	_vk = TerraTree.view_k(self)
	TerraTree.spread(_lods, maxf(0.05, height()), _vk, LOD_PIXELS, force_lod)


## Столкновения — выпуклая оболочка грубой сетки.
func _setup_collision() -> void:
	if _body != null:
		_body.queue_free()
		_body = null
	if not collision or _lods.size() < 3 or not is_inside_tree():
		return
	_body = StaticBody3D.new()
	_body.name = "Collision"
	var cs := CollisionShape3D.new()
	cs.shape = _lods[2].mesh.create_convex_shape(true, true)
	_body.add_child(cs)
	_body.position = _lods[0].position
	add_child(_body, false, Node.INTERNAL_MODE_BACK)
