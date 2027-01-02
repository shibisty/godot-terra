@tool
class_name TerraTree
extends Node3D
## Дерево или куст: порода, возраст, здоровье, зерно. Форма строится генератором в фоне (три уровня детализации, одинаковые
## деревья делят сетки), поверхности — потребители проектов из редактора материалов: кора и листва. Время года, погоду и
## ветер дерево берёт у мира (TerraFloraHub ← TerraWeather), своих настроек погоды у него нет.
## Перенесено из старой Terra (TerraPlant). Оси: корень — начало координат, вверх — y.

signal built

## Высота дерева на экране, пикселей, ниже которой — следующий уровень детализации; ниже последнего — не рисуется.
const LOD_PIXELS := Vector3(500.0, 176.0, 11.7)
const CHECK := 0.5                      ## как часто сверять угол обзора камеры, с

@export_enum("pine") var species := "pine":
	set(v):
		species = v
		_queue()
## 0 — росток, 0,3 — молодое, 0,6 — средних лет, 0,85 — взрослое, 1 — старое.
@export_range(0.0, 1.0, 0.01) var age := 0.7:
	set(v):
		age = v
		_queue()
## 1 — здоровое, 0,6 — ослабленное, 0,35 — сохнет, 0 — мёртвое.
@export_range(0.0, 1.0, 0.01) var health := 1.0:
	set(v):
		health = v
		_queue()
## От чего слабеет: засохло, обгорело, сгнило.
@export_enum("Сухое", "Сгоревшее", "Трухлявое") var death := 0:
	set(v):
		death = v
		_queue()
@export var seed := 1:
	set(v):
		seed = v
		_queue()
## Отклонение роста: −1 — по зерну (редко), 0 — нет.
@export_enum("по зерну:-1", "нет:0", "вилка:1", "извитой ствол:2", "сабля:3", "ведьмина метла:4", "кап:5", "карлик:6",
	"цвет листвы:7") var mutation := -1:
	set(v):
		mutation = v
		_queue()
## Мох на коре: 0 — нет, 1 — как у породы.
@export_range(0.0, 3.0, 0.01) var moss := 1.0:
	set(v):
		moss = v
		_queue()
@export var collision := true:
	set(v):
		collision = v
		_setup_collision()
@export_group("Материалы")
## Проект из редактора материалов вместо породного: имя из библиотеки или пакета, либо путь.
@export var bark_material := "":
	set(v):
		bark_material = v
		_queue()
@export var leaf_material := "":
	set(v):
		leaf_material = v
		_queue()
@export_group("Детализация")
@export_range(0.3, 3.0, 0.05) var lod_scale := 1.0:
	set(v):
		lod_scale = v
		_ranges()
## −1 — по размеру на экране, 0…2 — всегда этот уровень.
@export_range(-1, 2) var force_lod := -1:
	set(v):
		force_lod = v
		_ranges()

var stats := {}                         ## итоги генератора: height, crown_radius, trunk_radius, tris, …
var problem := ""

static var _shared := {}                ## ключ → WeakRef(Built): одинаковые деревья — одни сетки

var _lods: Array[MeshInstance3D] = []
var _built: Built
var _body: StaticBody3D
var _dirty := false
var _task := -1
var _result: Array = []
var _task_key := ""
var _vk := 0.0
var _check := 0.0


## Готовые сетки одного вида дерева.
class Built:
	extends RefCounted
	var meshes: Array[ArrayMesh] = []
	var stats := {}
	var limbs: Array = []
	var roots: Array = []


func _validate_property(p: Dictionary) -> void:
	if p["name"] == "species":
		p["hint_string"] = ",".join(TerraFloraLab.names(false))
	elif p["name"] in ["bark_material", "leaf_material"]:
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


func _key() -> String:
	return str([species, snappedf(age, 0.001), snappedf(health, 0.001), death if health < 0.7 else 0, seed, mutation, snappedf(moss, 0.01), bark_material, leaf_material])


func _start() -> void:
	if not _dirty or not is_inside_tree() or _task >= 0:
		return                              # идёт прошлая сборка — новая начнётся после неё
	_dirty = false
	var key := _key()
	var w: WeakRef = _shared.get(key)
	if w != null and w.get_ref() != null:
		_show(w.get_ref())
		return
	var sp := TerraFloraLab.spec(species)
	problem = ""
	if not TerraFloraLab.available():
		problem = "нет генератора растений: соберите библиотеку (particles_native.bat)"
	elif sp.is_empty():
		problem = "нет породы «%s»" % species
	if problem != "":
		push_warning("TerraTree: " + problem)
		return
	_task_key = key
	_result = []
	var out := _result
	var args := [age, health, seed, {"death": death, "mutation": mutation}]
	_task = WorkerThreadPool.add_task(func() -> void: _generate(sp, args, out), false, "Terra: дерево")


## Рабочий поток: формы трёх уровней и атласы листвы.
static func _generate(sp: Dictionary, a: Array, out: Array) -> void:
	for lod in 3:
		var raw := TerraFloraLab.generate_raw(sp, a[0], a[1], a[2], lod, a[3])
		TerraFloraLab.prewarm_textures(sp, raw)
		out.append(raw)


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
	if _dirty:                               # признаки уже поменяли
		_start.call_deferred()
		return
	var sp := TerraFloraLab.spec(species)
	var b := Built.new()
	var counts := PackedInt32Array()
	for lod in _result.size():
		var raw: Dictionary = _result[lod]
		if raw.is_empty():
			problem = "генератор не построил дерево"
			push_warning("TerraTree: " + problem)
			return
		b.meshes.append(TerraFloraLab.build_mesh(raw, materials(sp, raw, lod, {"age": age, "vitality": health, "death": death,
			"seed": seed, "moss": moss, "bark": bark_material, "leaf": leaf_material})))
		if lod == 0:
			b.stats = raw["stats"]
			b.limbs = raw.get("limb_lines", [])
			b.roots = raw.get("root_lines", [])
		var tris := 0
		for s: String in TerraFloraLab.SURFACES:
			tris += (raw.get(s, {}).get("idx", PackedInt32Array()) as PackedInt32Array).size() / 3
		counts.append(tris)
	b.stats["tris"] = counts
	_result = []
	_shared[_task_key] = weakref(b)
	_show(b)


## Материалы сетки raw уровня lod; o — age, vitality, death, seed, moss, bark и leaf (проекты вместо породных).
static func materials(sp: Dictionary, raw: Dictionary, lod: int, o: Dictionary) -> Array:
	var st: Dictionary = raw["stats"]
	var prm: Dictionary = raw["params"]
	var fsc := float(prm.get("flower_scale", 1.0))
	var leaf_k := float(prm.get("atlas_k", prm.get("leaf_cluster", 1.0))) / maxf(1.0, float((sp.get("foliage", {}) as Dictionary).get("cluster", 1.0)))
	var s := st.duplicate()
	s.merge({"lod": lod, "leaf_k": leaf_k, "flower_k": fsc * fsc,
		"card": float(prm.get("leaf_size", 0.2)) * sqrt(float(prm.get("leaf_cluster", 1.0))),
		"wind_resp": 1.0 if TerraFloraLab.is_herb(sp) else TerraFloraLab.wind_response(sp, st, o["vitality"])}, true)
	s.merge(o, true)
	return TerraFloraMaterials.make(sp, s)


func _show(b: Built) -> void:
	_built = b
	stats = b.stats
	while _lods.size() < 3:
		var mi := MeshInstance3D.new()
		mi.name = "Lod%d" % _lods.size()
		add_child(mi, false, Node.INTERNAL_MODE_BACK)
		_lods.append(mi)
	for i in 3:
		_lods[i].mesh = b.meshes[i]
		_lods[i].extra_cull_margin = 0.5 + height() * 0.15      # крона качается
	_vk = 0.0
	_ranges()
	_setup_collision()
	built.emit()


func height() -> float:
	return float(stats.get("height", 0.0))


func crown_radius() -> float:
	return float(stats.get("crown_radius", 0.0))


func _process(dt: float) -> void:
	if _task >= 0:
		if WorkerThreadPool.is_task_completed(_task):
			_finish()
		return
	_check -= dt
	if _check <= 0.0:
		_check = CHECK
		if absf(view_k(self) / maxf(_vk, 1e-3) - 1.0) > 0.03:
			_ranges()


## Дальности уровней детализации: где высота дерева на экране опускается ниже LOD_PIXELS.
func _ranges() -> void:
	if _lods.size() < 3 or not is_inside_tree():
		return
	_vk = view_k(self)
	spread(_lods, maxf(0.5, height()), _vk, LOD_PIXELS / lod_scale, force_lod)


## Разложить уровни mis предмета размером H, м, по дальности. Границу и плавный переход ведёт шейдер
## (flora_lod.gdshaderinc), движок лишь отсекает то, что заведомо не видно.
static func spread(mis: Array, H: float, vk: float, px: Vector3, only := -1, size := 0.0) -> void:
	var k := H * vk
	var e := [0.0, k / px.x, k / px.y, k / px.z]
	for i in 3:
		var mi: GeometryInstance3D = mis[i]
		mi.visible = only < 0 or only == i
		var b0 := _band(e[i])
		var b1 := _band(e[i + 1])
		# запас: движок меряет дальность до середины коробки, шейдер — до корня (size — полразмера куртины)
		mi.visibility_range_begin = 0.0 if only >= 0 or i == 0 else maxf(0.0, e[i] - b0 - H - size)
		mi.visibility_range_end = 0.0 if only >= 0 else e[i + 1] + b1 + H + size
		mi.set_instance_shader_parameter(&"lod_range", Vector4.ZERO if only >= 0 else Vector4(e[i], e[i + 1], b0, b1))


## Полуширина полосы перехода на дальности d, м (доля — как в старой Terra).
const BAND := 0.18


static func _band(d: float) -> float:
	return d * BAND


## Пикселей экрана на «метр высоты на метре дальности» у камеры вида; без камеры — как 1080p при 75°.
static func view_k(n: Node3D) -> float:
	var cam: Camera3D = null
	if Engine.is_editor_hint() and Engine.has_singleton(&"EditorInterface"):
		var vp: Variant = Engine.get_singleton(&"EditorInterface").call(&"get_editor_viewport_3d", 0)
		cam = vp.get_camera_3d() if vp != null else null
	elif n.is_inside_tree():
		cam = n.get_viewport().get_camera_3d()
	if cam == null or cam.projection != Camera3D.PROJECTION_PERSPECTIVE:
		return 703.8
	var vs := cam.get_viewport().get_visible_rect().size
	if vs.y < 2.0:
		return 703.8
	var t := tan(deg_to_rad(clampf(cam.fov, 1.0, 179.0)) * 0.5)
	if cam.keep_aspect == Camera3D.KEEP_WIDTH:
		t *= vs.y / maxf(1.0, vs.x)
	return vs.y / (2.0 * t)


func _setup_collision() -> void:
	if _body != null:
		_body.queue_free()
		_body = null
	if not collision or _built == null or not is_inside_tree():
		return
	_body = StaticBody3D.new()
	_body.name = "Collision"
	for c: Dictionary in capsules():
		var cs := CollisionShape3D.new()
		var sh := CapsuleShape3D.new()
		sh.radius = c["r"]
		sh.height = c["len"] + c["r"] * 2.0
		cs.shape = sh
		cs.transform = c["xf"]
		_body.add_child(cs)
	add_child(_body, false, Node.INTERNAL_MODE_BACK)


## Капсулы столкновений: ствол и ветви толще min_r, корни над землёй — куски около 1,5 м: [{xf, r, len}].
func capsules(min_r := 0.05) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if _built == null:
		return out
	for l: PackedFloat32Array in _built.limbs:
		_line(out, l, 4, min_r)
	for l: PackedFloat32Array in _built.roots:
		_line(out, l, 5, 0.05)
	return out


## Осевая линия побега: по stride чисел на точку — x, y, z, радиус (у корней ещё глубина под землёй).
static func _line(out: Array[Dictionary], a: PackedFloat32Array, stride: int, min_r: float) -> void:
	var n := a.size() / stride
	var i := 0
	while i < n - 1:
		var p := Vector3(a[i * stride], a[i * stride + 1], a[i * stride + 2])
		var r := a[i * stride + 3]
		if r < min_r or (stride == 5 and a[i * stride + 4] > -r * 0.5):
			i += 1
			continue
		var j := i + 1
		var q := Vector3(a[j * stride], a[j * stride + 1], a[j * stride + 2])
		while j < n - 1 and q.distance_to(p) < 1.5:
			j += 1
			q = Vector3(a[j * stride], a[j * stride + 1], a[j * stride + 2])
		var L := p.distance_to(q)
		if L > 0.02:
			var y := (q - p) / L
			var x := y.cross(Vector3.UP if absf(y.y) < 0.95 else Vector3.RIGHT).normalized()
			out.append({"xf": Transform3D(Basis(x, y, x.cross(y)), (p + q) * 0.5), "r": (r + a[j * stride + 3]) * 0.5, "len": L})
		i = j
