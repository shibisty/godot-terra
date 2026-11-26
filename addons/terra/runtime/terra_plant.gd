@tool
@icon("res://addons/terra/icon_terrain.svg")
class_name TerraPlant
extends Node3D
## FL: растение в сцене — вид / порода (presets/plants.json), возраст, жизненность, зерно; время года (листва,
## цветение, плоды — без пересборки). Сетки LOD 0–2 строятся
## генератором (кэш процесса) или берутся из запечённого (baked_dir: «Лаборатория растений» → «Запечь»).
## Состояние экземпляра — без новых сеток: ветер, рост (0 — росток … 1 — как есть), приминание дугой (снег,
## машина), давление в точке (push), слом ствола на высоте (break). Всё — instance-параметры шейдера.

## Пороги LOD по высоте растения на экране, пикселей (LOD 0 → 1, 1 → 2, дальше — не рисуется): «Высокое» при 1080p и
## угле обзора 75° — ель 25 м: LOD 0 до ~36 м, LOD 1 до ~100 м, LOD 2 до ~1.5 км.
const LOD_PIXELS := Vector3(500.0, 176.0, 11.7)
## Пикселей на «метр высоты / метр дальности» без камеры: 1080 / (2 · tan(75° / 2)).
const VIEW_K_DEFAULT := 703.8
## Листья сетки тени крупнее (по LOD сетки тени 0 / 1 / 2) — если тень кроны дальнего LOD реже, чем у LOD 0
## (VP1: подбор по доле земли в тени одиночного дерева — ель, сосна, берёза, дуб, сакура; покрытие кроны LOD 1, 2 —
## как у LOD 0, поэтому почти ×1: доля тени LOD 2 / LOD 0 при ×1 — 0.91…1.05).
const SHADOW_LEAF_SCALE := Vector3(1.0, 1.0, 1.05)

const STATE_PARAMS := ["grow", "bend", "bend_dir", "push0", "push1", "push2", "push3", "push_k", "break_h", "break_angle",
	"break_dir", "wind", "wind_dir", "gust", "season", "moss", "lichen", "resin_fresh", "resin_old", "damage_fresh",
	"damage_old"]

@export var species := "pine":
	set(v):
		species = v
		_queue()
## 0 — росток, 0.3 — молодое, 0.6 — средневозрастное, 0.85 — взрослое, 1 — старое.
@export_range(0.0, 1.0, 0.01) var age := 0.7:
	set(v):
		age = v
		_queue()
## 1 — живое, 0.6 — ослабленное, 0.35 — сухое, 0 — мёртвое.
@export_range(0.0, 1.0, 0.01) var vitality := 1.0:
	set(v):
		vitality = v
		_queue()
@export var seed := 1:
	set(v):
		seed = v
		_queue()
## Как умирает / умерло: сухое, сгоревшее (нагар, сгоревшие ветви, у комля — выгоревшая полость), трухлявое
## (опавшие ветви, обломки, отслоившаяся кора, трутовики, полая обломанная вершина). Сила — по жизненности.
@export_enum("Сухое", "Сгоревшее", "Трухлявое") var death := 0:
	set(v):
		death = v
		_queue()
## Мутация: −1 — по зерну (редко, вероятность вида), 0 — нет, 1… — принудительно (TerraPlantLab.MUTATIONS).
@export_enum("по зерну:-1", "нет:0", "вилка:1", "извитой ствол:2", "сабля:3", "ведьмина метла:4", "кап:5", "карлик:6",
	"цвет листвы:7") var mutation := -1:
	set(v):
		mutation = v
		_queue()
## Рост вокруг статики: StaticBody3D и узлы группы terra_obstacle рядом — крупное ствол и корни обходят
## (под аркой — по потолку), тонкое (< 6 см: прутья, рама) врастает с наплывом коры.
@export var grow_around := true:
	set(v):
		grow_around = v
		_queue()
## Корни — по рельефу вокруг (внутри TerraTerrain): ложатся по склону, у обрыва (овраг, берег) — свисают.
## Ровная земля — общий кэш сеток; неровная — своя сетка у растения.
@export var conform_ground := true:
	set(v):
		conform_ground = v
		_queue()
## F4: правки скелета (инструмент «Скелет»): [{key, t, kind (0 — сдвиг точки изгиба, 1 — новая, 2 — убрать), d}];
## сдвиг d — в рамке основания побега. Своя сетка (не общий кэш вида). Пусто — как вырастило.
@export var bend_edits: Array[Dictionary] = []:
	set(v):
		bend_edits = v
		_skeleton = []
		_queue()
## Запечённое растение (папка с lod0.res …); пусто — генерировать.
@export_dir var baked_dir := "":
	set(v):
		baked_dir = v
		_queue()
## Тень — от одного LOD на всех дальностях (−1 — каждый LOD отбрасывает свою): тень проще видимой сетки, проход
## теней дешевле (у леса — TerraForest.tree_shadow_lod). O5 в claude/terra_perf_plan.md.
@export_range(-1, 2) var shadow_lod := -1:
	set(v):
		shadow_lod = v
		_queue()
## Листья сетки тени крупнее во столько раз (по LOD 0/1/2): у дальних LOD листьев меньше, тень кроны была бы реже.
@export var shadow_leaf_scale := SHADOW_LEAF_SCALE:
	set(v):
		shadow_leaf_scale = v
		_queue()
## Хвоя вблизи: ближе near_distance (м, от камеры до хвоинки) — настоящие хвоинки геометрией (MultiMesh кистей
## LOD 0), дальше — карточки; граница размыта. Только у хвойных; 0 — выключено.
@export_range(0.0, 20.0, 0.1) var near_distance := 4.0:
	set(v):
		near_distance = v
		_apply_near()
## VP1: LOD по размеру на экране. Растение на экране ниже lod_pixels.x пикселей (высота в пикселях вида камеры, по её
## углу обзора) — LOD 1, ниже .y — LOD 2, ниже .z — не рисуется (VP2: импосторы). Дальности пересчитываются, когда
## меняется угол обзора или высота вида. lod_scale — множитель дальностей (детализация: 2 — LOD вдвое дальше).
@export var lod_pixels := LOD_PIXELS:
	set(v):
		lod_pixels = v
		_apply_ranges()
@export_range(0.3, 3.0, 0.05) var lod_scale := 1.0:
	set(v):
		lod_scale = v
		_apply_ranges()
@export_group("Состояние (без пересборки)")
## Время года 0..1 (0 — 1 января, 0.55 — середина июля): листва, цветение, плоды.
@export_range(0.0, 1.0, 0.005) var season := 0.55:
	set(v):
		season = v
		_apply_state()
@export_range(0.0, 1.0, 0.01) var grow := 1.0:
	set(v):
		grow = v
		_apply_state()
## Приминание дугой, рад (снег, машина, ветровал у молодых).
@export_range(0.0, 1.6, 0.01) var bend := 0.0:
	set(v):
		bend = v
		_apply_state()
@export_range(-180.0, 180.0, 1.0) var bend_dir_deg := 0.0:
	set(v):
		bend_dir_deg = v
		_apply_state()
## Слом ствола: высота, м (≤ 0 — нет) и угол падения, рад.
@export_range(0.0, 40.0, 0.1) var break_height := 0.0:
	set(v):
		break_height = v
		_apply_state()
@export_range(0.0, 1.8, 0.01) var break_angle := 0.0:
	set(v):
		break_angle = v
		_apply_state()
@export_range(-180.0, 180.0, 1.0) var break_dir_deg := 0.0:
	set(v):
		break_dir_deg = v
		_apply_state()
## Давление в точке (в осях растения) — радиус w, м; сила push_k 0..1.
@export var push := Vector4.ZERO:
	set(v):
		push = v
		_apply_state()
@export_range(0.0, 1.0, 0.01) var push_k := 0.0:
	set(v):
		push_k = v
		_apply_state()
@export_group("Ветер")
@export_range(0.0, 1.0, 0.01) var wind := 0.25:
	set(v):
		wind = v
		_apply_state()
@export_range(0.0, 1.0, 0.01) var gust := 0.4:
	set(v):
		gust = v
		_apply_state()
@export_range(-180.0, 180.0, 1.0) var wind_dir_deg := 30.0:
	set(v):
		wind_dir_deg = v
		_apply_state()
@export_group("Кора (без пересборки)")
## Мох — множитель к виду (0 — нет, 1 — как у вида, 3 — зарос).
@export_range(0.0, 3.0, 0.01) var moss := 1.0:
	set(v):
		moss = v
		_apply_state()
## Лишайник: серо-зелёные корочки и листоватые пятна.
@export_range(0.0, 1.0, 0.01) var lichen := 0.0:
	set(v):
		lichen = v
		_apply_state()
## Смола свежая (блестящие янтарные потёки) и засохшая (матовая светлая корка).
@export_range(0.0, 1.0, 0.01) var resin_fresh := 0.0:
	set(v):
		resin_fresh = v
		_apply_state()
@export_range(0.0, 1.0, 0.01) var resin_old := 0.0:
	set(v):
		resin_old = v
		_apply_state()
## Повреждения свежие (содранная кора, светлая влажная древесина, задиры) и старые (тёмные раны с наплывом).
@export_range(0.0, 1.0, 0.01) var damage_fresh := 0.0:
	set(v):
		damage_fresh = v
		_apply_state()
@export_range(0.0, 1.0, 0.01) var damage_old := 0.0:
	set(v):
		damage_old = v
		_apply_state()
@export_group("Физика")
## Тела рядом (PhysicsBody3D) отжимают ветви и корни (до 4 точек одновременно).
@export var interactive := false:
	set(v):
		interactive = v
		_setup_physics()
## Коллизия ствола, толстых ветвей и обнажённых корней (капсулы, StaticBody3D).
@export var collision := false:
	set(v):
		collision = v
		_setup_physics()
## Как сильно тела отжимают ветви (0..1).
@export_range(0.0, 1.0, 0.01) var contact_strength := 0.8
@export_group("")
@export_tool_button("Пересобрать") var rebuild_button = rebuild

var stats := {}
## Свои признаки вместо пресета (правка в «Лаборатории растений», ещё не сохранена).
var spec_override := {}:
	set(v):
		spec_override = v
		_queue()
## Показывать только этот LOD (−1 — по расстоянию).
var force_lod := -1:
	set(v):
		force_lod = v
		_apply_ranges()
## Своя земля вместо рельефа ({"n", "size", "h"} в осях растения) — просмотр в лаборатории.
var ground_override := {}:
	set(v):
		ground_override = v
		_queue()
## Оси корней последней сборки (в осях растения): [PackedFloat32Array x, y, z, r, глубина …] — для дорог.
var root_lines := []
## Оси ствола и толстых ветвей (в осях растения): [PackedFloat32Array x, y, z, r …] — коллизия.
var limb_lines := []
## Точки давления (в осях растения, w — радиус); задаются сами (interactive) или вручную — set_contacts.
var contacts: Array[Vector4] = []
var near_data := {}        ## хвоя вблизи: {multimeshes, material} (кэш сеток LOD 0)
var _near: Array[MultiMeshInstance3D] = []
var _params := {}          ## F4: параметры генератора сетки LOD 0 (для скелета)
var _skeleton := []
var _area: Area3D
var _body: StaticBody3D
var _lods: Array[MeshInstance3D] = []
var _queued := false
static var _mesh_cache := {}


func _ready() -> void:
	add_to_group(&"terra_plant")
	_queue()


func _validate_property(p: Dictionary) -> void:
	if p.name == "species":
		var names := PackedStringArray()
		for it in TerraPresets.shared().plant_list():
			names.append("%s" % it[0])
		p.hint = PROPERTY_HINT_ENUM_SUGGESTION
		p.hint_string = ",".join(names)


func _queue() -> void:
	if _queued or not is_inside_tree():
		return
	_queued = true
	call_deferred("_do_rebuild")


func _do_rebuild() -> void:
	_queued = false
	rebuild(true)


## 24.11: сборка отдельного растения в фоне (правка скелета, новое дерево в сцене): генератор и атласы листвы — в
## рабочем потоке, в главном — только сетки (finish) и узлы. Было: всё в главном потоке, замер — до 0,7 с на
## атласы при первой сборке варианта, и так на каждую правку скелета. Пока считается — видна прежняя сетка.
var _btask := -1
var _bbox := {}                 ## {"sp", "opts", "lods": {lod: [ключ кэша, raw]}} — пишет задача, читает главный поток
var _bstate := []               ## [sp, opts] запуска


func building() -> bool:
	return _queued or _btask >= 0


func _lod_key(i: int, sp_over: Dictionary, opts: Dictionary) -> String:
	var k := cache_key(species, age, vitality, seed, i, opts)
	if not sp_over.is_empty():
		k += "|%08x" % absi(JSON.stringify(sp_over).hash())
	return k


## Нужные LOD не в кэше сеток — посчитать в фоне и вернуть true (rebuild закончит сам по готовности).
func _start_async(opts: Dictionary) -> bool:
	if _btask >= 0:
		_bagain = true
		return true
	var need := []
	for i in 3:
		if force_lod >= 0 and i != force_lod:
			continue
		var k := _lod_key(i, spec_override, opts)
		if not _mesh_cache.has(k):
			need.append([i, k])
	if need.is_empty():
		return false
	var sp: Dictionary = spec_override if not spec_override.is_empty() else TerraPlantLab.spec(species)
	if sp.is_empty():
		return false
	var a := age
	var v := vitality
	var s := seed
	var box := {"lods": {}}
	_bbox = box
	_bstate = [sp, opts, a, v, s]
	_btask = WorkerThreadPool.add_task(func() -> void:
		for e in need:
			var raw := TerraPlantLab.generate_raw(sp, a, v, s, e[0], opts)
			TerraPlantLab.prewarm_textures(sp, raw)
			box["lods"][e[0]] = [e[1], raw], false, "TerraPlant " + str(species))
	set_process(true)
	return true


var _bagain := false


## Фоновая сборка готова — сетки в кэш (как plant_lod) и rebuild (теперь из кэша).
func _poll_build() -> void:
	if _btask < 0 or not WorkerThreadPool.is_task_completed(_btask):
		return
	WorkerThreadPool.wait_for_task_completion(_btask)
	_btask = -1
	var sp: Dictionary = _bstate[0]
	var opts: Dictionary = _bstate[1]
	for i in _bbox["lods"]:
		var e: Array = _bbox["lods"][i]
		var raw: Dictionary = e[1]
		if raw.is_empty():
			continue
		var r := TerraPlantLab.finish(sp, raw, _bstate[2], _bstate[3], _bstate[4], opts)
		_mesh_cache[e[0]] = {"mesh": r["mesh"], "stats": r["stats"], "root_lines": r.get("root_lines", []),
			"limb_lines": r.get("limb_lines", []), "params": r.get("params", {}), "near": r.get("near", {})}
	if _mesh_cache.size() > 600:
		_mesh_cache.erase(_mesh_cache.keys()[0])
	_bbox = {}
	_bstate = []
	_bagain = false
	if is_inside_tree():
		rebuild(true)       # из кэша; параметры успели смениться — следующая фоновая сборка




static func cache_key(sp_id: String, a: float, v: float, s: int, lod: int, opts := {}) -> String:
	var k := "%s|%.2f|%.2f|%d|%d" % [sp_id, snappedf(a, 0.01), snappedf(v, 0.01), s, lod]
	if int(opts.get("death", 0)) != 0:
		k += "|d%d" % int(opts["death"])
	if int(opts.get("mutation", -1)) != -1:
		k += "|m%d" % int(opts["mutation"])
	if not (opts.get("obstacles", []) as Array).is_empty():
		k += "|o%08x" % absi(JSON.stringify(opts["obstacles"]).hash())
	if not (opts.get("edits", []) as Array).is_empty():
		k += "|e%08x" % absi(JSON.stringify(opts["edits"]).hash())
	var g: Dictionary = opts.get("ground", {})
	if not g.is_empty():
		k += "|g%08x" % absi(hash([g.get("n"), g.get("size"), g.get("h")]))
	return k


## Сетка LOD (кэш процесса): {"mesh", "stats"}. sp — свои признаки ({} — пресет sp_id).
static func plant_lod(sp_id: String, a: float, v: float, s: int, lod: int, sp := {}, opts := {}) -> Dictionary:
	var k := cache_key(sp_id, a, v, s, lod, opts)
	if not sp.is_empty():
		k += "|%08x" % absi(JSON.stringify(sp).hash())
	if _mesh_cache.has(k):
		return _mesh_cache[k]
	var r := TerraPlantLab.make(sp if not sp.is_empty() else sp_id, a, v, s, lod, opts)
	if r.is_empty():
		return {}
	var out := {"mesh": r["mesh"], "stats": r["stats"], "root_lines": r.get("root_lines", []),
		"limb_lines": r.get("limb_lines", []), "params": r.get("params", {}), "near": r.get("near", {})}
	_mesh_cache[k] = out
	if _mesh_cache.size() > 600:
		_mesh_cache.erase(_mesh_cache.keys()[0])
	return out


func rebuild(async := false) -> void:
	if not is_inside_tree():
		return
	var meshes := []
	if baked_dir != "" and FileAccess.file_exists(baked_dir.path_join("lod0.res")):
		for i in 3:
			var p := baked_dir.path_join("lod%d.res" % i)
			meshes.append(load(p) if FileAccess.file_exists(p) else null)
		var meta = JSON.parse_string(FileAccess.get_file_as_string(baked_dir.path_join("plant.json"))) \
			if FileAccess.file_exists(baked_dir.path_join("plant.json")) else {}
		stats = meta.get("stats", {}) if meta is Dictionary else {}
	else:
		if not TerraPlantLab.available():
			return
		var opts := {"death": death, "mutation": mutation}
		var gr := ground()
		if not gr.is_empty():
			opts["ground"] = gr
		var ob := obstacles()
		if not ob.is_empty():
			opts["obstacles"] = ob
		if not bend_edits.is_empty():
			opts["edits"] = bend_edits
		if async and _start_async(opts):
			return
		for i in 3:
			if force_lod >= 0 and i != force_lod:
				meshes.append(null)
				continue
			var r := plant_lod(species, age, vitality, seed, i, spec_override, opts)
			meshes.append(r.get("mesh"))
			if i == 0 or force_lod == i:
				stats = r.get("stats", {})
			if i == 0 or force_lod == i:
				root_lines = r.get("root_lines", [])
				limb_lines = r.get("limb_lines", [])
			if i == 0:
				near_data = r.get("near", {})
				_params = r.get("params", {})
				_skeleton = []
	_lods.clear()
	for c in get_children(true):
		if c.has_meta(&"terra_plant_lod"):
			remove_child(c)
			c.queue_free()
	for i in 3:
		if meshes[i] == null:
			continue
		var mi := MeshInstance3D.new()
		mi.name = "LOD%d" % i
		mi.set_meta(&"lod", i)
		mi.mesh = meshes[i]
		mi.set_meta(&"terra_plant_lod", true)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow_lod < 0 or force_lod >= 0 \
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi, false, Node.INTERNAL_MODE_BACK)
		_lods.append(mi)
	# тень — одной сеткой (shadow_lod) на всех дальностях
	if shadow_lod >= 0 and force_lod < 0 and shadow_lod < meshes.size() and meshes[shadow_lod] != null:
		var sm := MeshInstance3D.new()
		sm.name = "ShadowLOD"
		sm.set_meta(&"lod", -1)
		sm.mesh = meshes[shadow_lod]
		sm.set_meta(&"terra_plant_lod", true)
		sm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		add_child(sm, false, Node.INTERNAL_MODE_BACK)
		_lods.append(sm)
	_build_near()
	_apply_ranges()
	_apply_state()
	for mi in _lods:
		if int(mi.get_meta(&"lod", 0)) < 0:
			mi.set_instance_shader_parameter(&"leaf_scale", shadow_leaf_scale[shadow_lod])
	_notify_roads()
	_setup_physics()


## Земля вокруг (в осях растения) для корней: своя (ground_override) или по рельефу родителя TerraTerrain;
## почти ровная — пусто (общий кэш).
func ground() -> Dictionary:
	if not ground_override.is_empty():
		return ground_override
	if not conform_ground or not is_inside_tree():
		return {}
	var sp: Dictionary = spec_override if not spec_override.is_empty() else TerraPlantLab.spec(species)
	if int(sp.get("roots", {}).get("count", 0)) <= 0:
		return {}
	var t: TerraTerrain = null
	var n := get_parent()
	while n != null:
		if n is TerraTerrain:
			t = n
			break
		n = n.get_parent()
	if t == null or t.world == null:
		return {}
	var H := float(sp.get("growth", {}).get("height", 15.0))
	var size := clampf(2.0 * (float(sp["roots"].get("length", 0.35)) * H * 1.3 + 1.5), 4.0, 40.0)
	var N := 17
	var to_t := t.global_transform.affine_inverse() * global_transform
	var from_t := to_t.affine_inverse()
	var oy := float(t.local_to_world(Vector3.ZERO)[1])
	var h := PackedFloat32Array()
	h.resize(N * N)
	var mx := 0.0
	for iz in N:
		for ix in N:
			var lx := (float(ix) / (N - 1) - 0.5) * size
			var lz := (float(iz) / (N - 1) - 0.5) * size
			var tp := to_t * Vector3(lx, 0.0, lz)
			var g := t.local_to_world(tp)
			var hw := float(t.world.height_at(g[0], g[2], 0, -1, true))
			var y := 0.0
			if not is_nan(hw):
				y = (from_t * Vector3(tp.x, hw - oy, tp.z)).y
			h[iz * N + ix] = y
			mx = maxf(mx, absf(y))
	if mx < 0.08:
		return {}
	return {"n": N, "size": size, "h": h}


static var _boxes_frame := -1
static var _boxes := []


## Статика сцены (коробки: [Transform3D глобально, AABB локально, mode, узел-тело]) — один обход на кадр (лес из
## тысяч деревьев не обходит сцену для каждого). Тела коллизии растений — не препятствия.
static func scene_boxes(tree: SceneTree, me: Node = null) -> Array:
	var f := Engine.get_process_frames()
	if f != _boxes_frame:
		_boxes_frame = f
		_boxes = []
		for n in tree.get_nodes_in_group(&"terra_obstacle"):
			if n is VisualInstance3D:
				_boxes.append([(n as Node3D).global_transform, (n as VisualInstance3D).get_aabb(), int(n.get_meta(&"terra_obstacle_mode", 0)), n])
			elif n is CollisionShape3D and (n as CollisionShape3D).shape != null:
				_boxes.append([(n as Node3D).global_transform, (n as CollisionShape3D).shape.get_debug_mesh().get_aabb(), int(n.get_meta(&"terra_obstacle_mode", 0)), n])
		for b in tree.root.find_children("*", "StaticBody3D", true, false):
			if b.get_parent() is TerraPlant:
				continue
			for c in b.get_children():
				if c is CollisionShape3D and (c as CollisionShape3D).shape != null and not (c as CollisionShape3D).disabled:
					_boxes.append([(c as Node3D).global_transform, (c as CollisionShape3D).shape.get_debug_mesh().get_aabb(), int(b.get_meta(&"terra_obstacle_mode", 0)), b])
	if me == null:
		return _boxes
	var out := []
	for bx in _boxes:
		if is_instance_valid(bx[3]) and not me.is_ancestor_of(bx[3]):
			out.append(bx)
	return out


## Препятствия рядом (в осях растения) для роста: [{center, axes, half, mode}]. Свои узлы, растения, рельеф,
## дороги — не препятствия; так же то, внутри чего растение стоит (земля, пол).
var obstacle_override := []
func obstacles() -> Array:
	if not obstacle_override.is_empty():
		return obstacle_override
	if not grow_around or not is_inside_tree():
		return []
	var sp: Dictionary = spec_override if not spec_override.is_empty() else TerraPlantLab.spec(species)
	var H := float(sp.get("growth", {}).get("height", 15.0))
	var reach := maxf(3.0, H * 0.6)
	var inv := global_transform.affine_inverse()
	var out := []
	var boxes := scene_boxes(get_tree(), self)
	for bx in boxes:
		var xf: Transform3D = inv * (bx[0] as Transform3D)
		var ab: AABB = bx[1]
		var c := xf * ab.get_center()
		var axes := []
		var half := Vector3.ZERO
		for k in 3:
			var col := xf.basis[k]
			axes.append(col.normalized())
			half[k] = ab.size[k] * 0.5 * col.length()
		if half.x > 60.0 or half.y > 60.0 or half.z > 60.0:
			continue
		# далеко — не мешает
		if Vector2(c.x, c.z).length() - half.length() > reach or c.y - half.length() > H * 1.2:
			continue
		# растение стоит внутри (земля, пол) — не препятствие
		var q := Vector3((-c).dot(axes[0]), (-c).dot(axes[1]), (-c).dot(axes[2]))
		if absf(q.x) < half.x + 0.05 and absf(q.y) < half.y + 0.05 and absf(q.z) < half.z + 0.05:
			continue
		out.append({"center": c, "axes": axes, "half": half, "mode": bx[2]})
	return out


## Оси корней в осях узла node (для дорог): [[Vector3 центр, радиус, глубина], …] по корням.
## F4: скелет (оси растения): [{key, parent, level, root, t_par, r0, frame: Basis, ctrl: (t, x, y, z, флаг) × n}] —
## точки изгиба в осях растения, после правок bend_edits.
func skeleton() -> Array:
	if _skeleton.is_empty() and not _params.is_empty():
		_skeleton = TerraPlantLab.skeleton_of(_params)
	return _skeleton


func root_lines_in(node: Node3D) -> Array:
	var xf := node.global_transform.affine_inverse() * global_transform
	var out := []
	for l in root_lines:
		var pts := []
		var a: PackedFloat32Array = l
		for i in range(0, a.size() - 4, 5):
			pts.append([xf * Vector3(a[i], a[i + 1], a[i + 2]), a[i + 3], a[i + 4]])
		out.append(pts)
	return out


func _notify_roads() -> void:
	if root_lines.is_empty() or not is_inside_tree():
		return
	for r in get_tree().get_nodes_in_group(&"terra_road"):
		if r.has_method("roots_near") and r.roots_near(self):
			r._queue()


## Точки давления в осях растения (w — радиус, м); пусто — снять.
func set_contacts(pts: Array) -> void:
	contacts.clear()
	for q in pts:
		if q is Vector4:
			contacts.append(q)
	_apply_state()


func _setup_physics() -> void:
	if not is_inside_tree():
		return
	set_physics_process(interactive)
	if interactive and _area == null:
		_area = Area3D.new()
		_area.name = "ContactArea"
		_area.monitorable = false
		var cs := CollisionShape3D.new()
		cs.shape = CylinderShape3D.new()
		_area.add_child(cs)
		add_child(_area, false, Node.INTERNAL_MODE_BACK)
	if _area != null:
		_area.monitoring = interactive
		var H := maxf(1.0, height())
		var cyl := (_area.get_child(0) as CollisionShape3D).shape as CylinderShape3D
		cyl.radius = maxf(1.0, float(stats.get("crown_radius", 2.0)) + 0.5)
		cyl.height = H + 1.0
		(_area.get_child(0) as Node3D).position.y = H * 0.5
	if not interactive and not contacts.is_empty():
		set_contacts([])
	if _body != null:
		_body.queue_free()
		_body = null
	if collision:
		_body = StaticBody3D.new()
		_body.name = "Collision"
		for cap in collision_capsules():
			var cs := CollisionShape3D.new()
			var sh := CapsuleShape3D.new()
			sh.radius = cap["r"]
			sh.height = maxf(cap["r"] * 2.0 + 0.01, cap["len"] + cap["r"] * 2.0)
			cs.shape = sh
			cs.transform = cap["xf"]
			_body.add_child(cs)
		add_child(_body, false, Node.INTERNAL_MODE_BACK)


## Капсулы коллизии: ствол и ветви толще 5 см, корни над землёй (куски до ~1.5 м) — [{xf, r, len}].
func collision_capsules(min_r := 0.05) -> Array:
	var out := []
	var add_line := func(a: PackedFloat32Array, stride: int, mr: float, roots: bool) -> void:
		var i := 0
		var n := a.size() / stride
		while i < n - 1:
			var p0 := Vector3(a[i * stride], a[i * stride + 1], a[i * stride + 2])
			var r := a[i * stride + 3]
			if r < mr or (roots and a[i * stride + 4] > -r * 0.5):
				i += 1
				continue
			var j := i + 1
			while j < n - 1 and Vector3(a[j * stride], a[j * stride + 1], a[j * stride + 2]).distance_to(p0) < 1.5:
				j += 1
			var p1 := Vector3(a[j * stride], a[j * stride + 1], a[j * stride + 2])
			var r1 := a[j * stride + 3]
			var L := p0.distance_to(p1)
			if L > 0.02:
				var y := (p1 - p0) / L
				var x := y.cross(Vector3.UP if absf(y.y) < 0.95 else Vector3.RIGHT).normalized()
				var z := x.cross(y)
				out.append({"xf": Transform3D(Basis(x, y, z), (p0 + p1) * 0.5), "r": (r + r1) * 0.5, "len": L})
			i = j
	for l in limb_lines:
		add_line.call(l, 4, min_r, false)
	for l in root_lines:
		add_line.call(l, 5, 0.05, true)
	return out


func _physics_process(_dt: float) -> void:
	if not interactive or _area == null:
		return
	var pts := []
	for b in _area.get_overlapping_bodies():
		if b == _body or not (b is Node3D):
			continue
		for q in body_spheres(b as Node3D):
			# земля, стены, огромные коробки — не «тело рядом»
			if q.w <= 4.0:
				pts.append(q)
	pts.sort_custom(func(a, b): return Vector2(a.x, a.z).length() - a.w < Vector2(b.x, b.z).length() - b.w)
	pts = pts.slice(0, 4)
	if pts.is_empty() and contacts.is_empty():
		return
	set_contacts(pts)


## Сферы тела в осях растения (для выдавливания ветвей и листьев): сфера — одна, капсула — по концам и середине,
## коробка и прочее — описанная сфера; с запасом 6 см (листья не касаются).
func body_spheres(b: Node3D) -> Array:
	var inv := global_transform.affine_inverse()
	var out := []
	for c in b.get_children():
		if not (c is CollisionShape3D) or (c as CollisionShape3D).shape == null or (c as CollisionShape3D).disabled:
			continue
		var cs := c as CollisionShape3D
		var xf := inv * cs.global_transform
		var sh := cs.shape
		var sc := xf.basis.get_scale()
		var k := maxf(sc.x, maxf(sc.y, sc.z))
		if sh is SphereShape3D:
			out.append(_sph(xf.origin, (sh as SphereShape3D).radius * k))
		elif sh is CapsuleShape3D:
			var cap := sh as CapsuleShape3D
			var half := maxf(0.0, cap.height * 0.5 - cap.radius)
			var up := xf.basis.y.normalized()
			var n := 1 if half < cap.radius * 0.5 else 3
			for i in n:
				var t := 0.0 if n == 1 else lerpf(-1.0, 1.0, float(i) / (n - 1))
				out.append(_sph(xf.origin + up * half * t * sc.y, cap.radius * k))
		else:
			var ab := sh.get_debug_mesh().get_aabb()
			out.append(_sph(xf * ab.get_center(), ab.size.length() * 0.5 * k))
	return out


static func _sph(c: Vector3, r: float) -> Vector4:
	return Vector4(c.x, c.y, c.z, r + 0.06)


func height() -> float:
	return float(stats.get("height", 10.0))


## Радиус кроны, м (0 — ещё не построено).
func crown_radius() -> float:
	return float(stats.get("crown_radius", 0.0))


## Хвоя вблизи: по MultiMesh на вариант кисти; кисти — только ближние к камере (выбор раз в 0,2 с, когда камера
## сдвинулась), в пределах бюджета вершин; оси растения — в шейдер.
func _build_near() -> void:
	for n in _near:
		if is_instance_valid(n):
			n.queue_free()
	_near.clear()
	_near_cam = Vector3.INF
	if near_data.is_empty() or force_lod > 0 or baked_dir != "":
		set_process(not managed_ranges)
		return
	var mat: ShaderMaterial = near_data.get("material")
	for vd in near_data.get("multimeshes", []):
		if (vd["pos"] as PackedVector3Array).is_empty():
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = vd["mesh"]
		var mi := MultiMeshInstance3D.new()
		mi.name = "NearNeedles"
		mi.multimesh = mm
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.set_meta(&"terra_plant_lod", true)
		mi.set_meta(&"near", vd)
		add_child(mi, false, Node.INTERNAL_MODE_BACK)
		_near.append(mi)
	set_notify_transform(not _near.is_empty())
	set_process(not _near.is_empty() or not managed_ranges)
	_apply_near()


var _near_cam := Vector3.INF
var _near_t := 0.0


var _vk_t := 0.0


func _process(dt: float) -> void:
	TerraTime.tick()               # 24.11: ветер — terra_time (не TIME)
	_poll_build()
	if not managed_ranges and not _lods.is_empty():
		# угол обзора или высота вида поменялись — дальности LOD заново
		_vk_t += dt
		if _vk_t > 0.5:
			_vk_t = 0.0
			var vk := view_k(self)
			if absf(vk - _vk_applied) > _vk_applied * 0.03:
				_apply_ranges()
	if _near.is_empty() or near_distance <= 0.0:
		return
	_near_t += dt
	if _near_t < 0.2:
		return
	_near_t = 0.0
	var cam: Camera3D = null
	if Engine.is_editor_hint() and Engine.has_singleton(&"EditorInterface"):
		var ei = Engine.get_singleton(&"EditorInterface")
		var vp = ei.call("get_editor_viewport_3d", 0)
		cam = vp.get_camera_3d() if vp != null else null
	else:
		cam = get_viewport().get_camera_3d()
	if cam == null:
		return
	var cp := global_transform.affine_inverse() * cam.global_position
	if cp.distance_to(_near_cam) < 0.3:
		return
	_near_cam = cp
	update_near(cp)


## Кисти ближе near_distance (+ полкисти) к точке cp (оси растения) — в MultiMesh, ближние первыми, в пределах
## бюджета вершин.
func update_near(cp: Vector3) -> void:
	var sc := maxf(0.01, global_transform.basis.get_scale().x)
	var R := (near_distance + 0.6) / sc
	var R2 := R * R
	var sel := []
	var total := 0
	for mi in _near:
		var vd: Dictionary = mi.get_meta(&"near")
		var pos: PackedVector3Array = vd["pos"]
		var ids := []
		# камера далеко от кистей варианта — без перебора
		if not vd.has("aabb"):
			var bb := AABB(pos[0], Vector3.ZERO)
			for p in pos:
				bb = bb.expand(p)
			vd["aabb"] = bb
		if (vd["aabb"] as AABB).grow(R).has_point(cp) == false:
			sel.append(ids)
			continue
		for q in pos.size():
			var d2 := pos[q].distance_squared_to(cp)
			if d2 <= R2:
				ids.append([d2, q])
		sel.append(ids)
		total += ids.size()
	# бюджет вершин: у всех вариантов — одна доля ближних
	var vpt := 1
	for mi in _near:
		vpt = maxi(vpt, TerraPlantLab.tuft_verts((mi.get_meta(&"near") as Dictionary)["mesh"]))
	var cap := maxi(1, TerraPlantLab.NEAR_VERT_BUDGET / vpt)
	for k in _near.size():
		var mi: MultiMeshInstance3D = _near[k]
		var ids: Array = sel[k]
		var lim := ids.size() if total <= cap else int(float(ids.size()) * cap / total)
		if ids.size() > lim:
			ids.sort_custom(func(a, b): return a[0] < b[0])
			ids.resize(lim)
		var vd: Dictionary = mi.get_meta(&"near")
		var src: PackedFloat32Array = vd["buffer"]
		var buf := PackedFloat32Array()
		buf.resize(ids.size() * 20)
		for j in ids.size():
			var o: int = ids[j][1] * 20
			for c in 20:
				buf[j * 20 + c] = src[o + c]
		mi.multimesh.instance_count = ids.size()
		if not ids.is_empty():
			mi.multimesh.buffer = buf
	last_near_tufts = mini(total, cap)


var last_near_tufts := 0


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSFORM_CHANGED:
		_near_axes()
	elif what == NOTIFICATION_PREDELETE and _btask >= 0:
		WorkerThreadPool.wait_for_task_completion(_btask)      # 24.11: фоновая сборка ещё пишет в _bbox
		_btask = -1


## Оси растения → шейдер хвоинок (MultiMesh: вершины — в мире, ветер и рост — в осях растения).
func _near_axes() -> void:
	if _near.is_empty() or not is_inside_tree():
		return
	var m := global_transform
	var inv := m.affine_inverse()
	for mi in _near:
		if not is_instance_valid(mi):
			continue
		for r in 3:
			mi.set_instance_shader_parameter(&"plant_m%d" % r, Vector4(m.basis[0][r], m.basis[1][r], m.basis[2][r], m.origin[r]))
			mi.set_instance_shader_parameter(&"plant_i%d" % r, Vector4(inv.basis[0][r], inv.basis[1][r], inv.basis[2][r], inv.origin[r]))


## Граница «хвоинки / карточки»: хвоинки — до near_distance, карточки LOD — ближе не рисуются (тень — рисуется).
func _apply_near() -> void:
	var on := not _near.is_empty() and near_distance > 0.0
	var H := maxf(1.0, height())
	for mi in _lods:
		if is_instance_valid(mi) and int(mi.get_meta(&"lod", 0)) >= 0:
			mi.set_instance_shader_parameter(&"near_cut", near_distance if on else 0.0)
	for mi in _near:
		if not is_instance_valid(mi):
			continue
		mi.visible = on
		mi.set_instance_shader_parameter(&"near_cut", near_distance)
		# дальность — до узла (у дерева — комель): с запасом на высоту и крону
		mi.visibility_range_end = near_distance + H + float(stats.get("crown_radius", 2.0))
	_near_cam = Vector3.INF
	_near_axes()


## Пикселей на «метр высоты / метр дальности» у камеры вида: высота вида / (2 · tan(вертикальный угол / 2)); без
## камеры (и у ортогональной) — как 1080p при 75°. Раз в кадр (общее для всех растений); в редакторе — камера вида 3D.
static var _vk := VIEW_K_DEFAULT
static var _vk_frame := -1


static func view_k(n: Node = null) -> float:
	var f := Engine.get_process_frames()
	if f == _vk_frame:
		return _vk
	_vk_frame = f
	var cam: Camera3D = null
	if Engine.is_editor_hint() and Engine.has_singleton(&"EditorInterface"):
		var vp = Engine.get_singleton(&"EditorInterface").call("get_editor_viewport_3d", 0)
		cam = vp.get_camera_3d() if vp != null else null
	elif n != null and n.is_inside_tree():
		cam = n.get_viewport().get_camera_3d()
	_vk = camera_view_k(cam)
	return _vk


static func camera_view_k(cam: Camera3D) -> float:
	if cam == null or not cam.is_inside_tree() or cam.projection != Camera3D.PROJECTION_PERSPECTIVE:
		return VIEW_K_DEFAULT
	var vs := cam.get_viewport().get_visible_rect().size
	if vs.y < 2.0:
		return VIEW_K_DEFAULT
	var t := tan(deg_to_rad(clampf(cam.fov, 1.0, 179.0)) * 0.5)
	if cam.keep_aspect == Camera3D.KEEP_WIDTH:
		t *= vs.y / maxf(1.0, vs.x)       # угол обзора — по ширине
	return vs.y / (2.0 * t)


## Дальности LOD растения высотой H, м: (конец LOD 0, конец LOD 1, конец LOD 2) — где высота на экране опускается ниже
## порогов px при vk (view_k) и множителе scale.
static func lod_distances(H: float, vk: float, px := LOD_PIXELS, scale := 1.0) -> Vector3:
	var k := maxf(0.1, H) * vk * scale
	return Vector3(k / maxf(1.0, px.x), k / maxf(1.0, px.y), k / maxf(0.5, px.z))


## Запас переходов LOD (гистерезис и растворение), м — доля дальности, не больше полувысоты.
static func lod_margin(dist: float, H: float) -> float:
	return clampf(dist * 0.12, 1.0, maxf(1.0, H * 0.5))


var _vk_applied := 0.0
## Дальности задаёт лес (TerraForest следит за камерой сам; одиночное растение — само, раз в 0.5 с).
var managed_ranges := false


func _apply_ranges() -> void:
	var H := maxf(1.0, height())
	_vk_applied = view_k(self)
	var ld := lod_distances(H, _vk_applied, lod_pixels, lod_scale)
	var edges := [0.0, ld.x, ld.y, ld.z]
	for mi in _lods:
		var i: int = mi.get_meta(&"lod", 0)
		if i < 0:
			# сетка тени — на всех дальностях
			mi.visibility_range_begin = 0.0
			mi.visibility_range_end = edges[3]
			mi.visibility_range_end_margin = lod_margin(edges[3], H)
			continue
		if force_lod >= 0:
			mi.visibility_range_begin = 0.0
			mi.visibility_range_end = 0.0
			mi.visible = i == force_lod
			continue
		mi.visible = true
		mi.visibility_range_begin = edges[i]
		mi.visibility_range_end = edges[i + 1] if i < 2 else edges[3]
		mi.visibility_range_begin_margin = 0.0 if i == 0 else lod_margin(edges[i], H)
		mi.visibility_range_end_margin = lod_margin(edges[i + 1], H)
		mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF


func _dir(deg: float) -> Vector2:
	return Vector2.from_angle(deg_to_rad(deg))


func _apply_state() -> void:
	var pts: Array[Vector4] = [push, Vector4.ZERO, Vector4.ZERO, Vector4.ZERO]
	var k := push_k
	if not contacts.is_empty():
		for j in mini(4, contacts.size()):
			pts[j] = contacts[j]
		k = maxf(k, contact_strength)
	var st := {"grow": grow, "season": season, "push_k": k, "wind": wind, "gust": gust, "wind_dir": _dir(wind_dir_deg),
		"bend": bend, "bend_dir": _dir(bend_dir_deg), "break_h": break_height if break_height > 0.0 else -1.0,
		"break_angle": break_angle, "break_dir": _dir(break_dir_deg), "push0": pts[0], "push1": pts[1],
		"push2": pts[2], "push3": pts[3], "moss": moss, "lichen": lichen, "resin_fresh": resin_fresh,
		"resin_old": resin_old, "damage_fresh": damage_fresh, "damage_old": damage_old}
	for mi in _lods:
		if is_instance_valid(mi):
			set_instance_state(mi, st)
	for mi in _near:
		if is_instance_valid(mi):
			set_instance_state(mi, st)


## Состояние экземпляра в шейдер (упаковка в vec4: у шейдера не больше 16 instance uniform). Ключи — как у свойств
## TerraPlant (grow, season, wind, gust, wind_dir, bend, bend_dir, break_h, break_angle, break_dir, push_k,
## push0..push3, moss, lichen, resin_fresh, resin_old, damage_fresh, damage_old); отсутствующие — как были.
static func set_instance_state(gi: GeometryInstance3D, d: Dictionary) -> void:
	var ps: Vector4 = _iget(gi, &"plant_state", Vector4(1.0, 0.55, 0.0, 0.0))
	var pw: Vector4 = _iget(gi, &"plant_wind", Vector4(1.0, 0.0, 0.25, 0.4))
	var pb: Vector4 = _iget(gi, &"plant_bend", Vector4(1.0, 0.0, 0.0, 0.0))
	var pk: Vector4 = _iget(gi, &"plant_break", Vector4(0.0, 1.0, -1.0, 0.0))
	var f1: Vector4 = _iget(gi, &"bark_fx", Vector4(1.0, 0.0, 0.0, 0.0))
	var f2: Vector4 = _iget(gi, &"bark_fx2", Vector4.ZERO)
	ps.x = float(d.get("grow", ps.x))
	ps.y = float(d.get("season", ps.y))
	ps.z = float(d.get("push_k", ps.z))
	var wd: Vector2 = d.get("wind_dir", Vector2(pw.x, pw.y))
	pw = Vector4(wd.x, wd.y, float(d.get("wind", pw.z)), float(d.get("gust", pw.w)))
	var bd: Vector2 = d.get("bend_dir", Vector2(pb.x, pb.y))
	pb = Vector4(bd.x, bd.y, float(d.get("bend", pb.z)), 0.0)
	var kd: Vector2 = d.get("break_dir", Vector2(pk.x, pk.y))
	pk = Vector4(kd.x, kd.y, float(d.get("break_h", pk.z)), float(d.get("break_angle", pk.w)))
	f1 = Vector4(float(d.get("moss", f1.x)), float(d.get("lichen", f1.y)), float(d.get("resin_fresh", f1.z)),
		float(d.get("resin_old", f1.w)))
	f2 = Vector4(float(d.get("damage_fresh", f2.x)), float(d.get("damage_old", f2.y)), 0.0, 0.0)
	gi.set_instance_shader_parameter(&"plant_state", ps)
	gi.set_instance_shader_parameter(&"plant_wind", pw)
	gi.set_instance_shader_parameter(&"plant_bend", pb)
	gi.set_instance_shader_parameter(&"plant_break", pk)
	gi.set_instance_shader_parameter(&"bark_fx", f1)
	gi.set_instance_shader_parameter(&"bark_fx2", f2)
	for i in 4:
		var key := "push%d" % i
		if d.has(key):
			gi.set_instance_shader_parameter(StringName(key), d[key])


## Значение состояния экземпляра по имени (как в set_instance_state).
static func get_instance_state(gi: GeometryInstance3D, key: String) -> Variant:
	var ps: Vector4 = _iget(gi, &"plant_state", Vector4(1.0, 0.55, 0.0, 0.0))
	var pw: Vector4 = _iget(gi, &"plant_wind", Vector4(1.0, 0.0, 0.25, 0.4))
	var pb: Vector4 = _iget(gi, &"plant_bend", Vector4(1.0, 0.0, 0.0, 0.0))
	var pk: Vector4 = _iget(gi, &"plant_break", Vector4(0.0, 1.0, -1.0, 0.0))
	var f1: Vector4 = _iget(gi, &"bark_fx", Vector4(1.0, 0.0, 0.0, 0.0))
	var f2: Vector4 = _iget(gi, &"bark_fx2", Vector4.ZERO)
	match key:
		"grow": return ps.x
		"season": return ps.y
		"push_k": return ps.z
		"wind": return pw.z
		"gust": return pw.w
		"wind_dir": return Vector2(pw.x, pw.y)
		"bend": return pb.z
		"break_h": return pk.z
		"break_angle": return pk.w
		"moss": return f1.x
		"lichen": return f1.y
		"resin_fresh": return f1.z
		"resin_old": return f1.w
		"damage_fresh": return f2.x
		"damage_old": return f2.y
	if key.begins_with("push"):
		return _iget(gi, StringName(key), Vector4.ZERO)
	return null


static func _iget(gi: GeometryInstance3D, n: StringName, def: Variant) -> Variant:
	var v = gi.get_instance_shader_parameter(n)
	return def if v == null else v


## Запечь в папку dir (res://plants/<вид>/<имя>): lod0..2.res (сетки), материалы и текстуры отдельными файлами,
## plant.json (вид, возраст, жизненность, зерно, признаки, статистика), plant.tscn (TerraPlant с baked_dir).
static func bake(sp_id: String, a: float, v: float, s: int, dir: String, sp_override := {}, death_i := 0) -> Error:
	DirAccess.make_dir_recursive_absolute(dir)
	var spec: Dictionary = sp_override if not sp_override.is_empty() else TerraPlantLab.spec(sp_id)
	var st0 := {}
	var saved := {}
	for i in 3:
		var r := TerraPlantLab.make(spec, a, v, s, i, {"death": death_i})
		if r.is_empty():
			return ERR_CANT_CREATE
		if i == 0:
			st0 = r["stats"]
		var mesh: ArrayMesh = r["mesh"]
		for si in mesh.get_surface_count():
			var mat := mesh.surface_get_material(si) as ShaderMaterial
			var nm := mesh.surface_get_name(si)
			# текстуры и материалы — файлами (общие для LOD, если совпали)
			for pname in ["bark_alb", "bark_nrm", "leaf_tex", "flower_tex", "fruit_tex"]:
				var tex = mat.get_shader_parameter(pname)
				if tex is Texture2D:
					var tk := "%s:%d" % [pname, tex.get_instance_id()]
					if not saved.has(tk):
						var tp := dir.path_join("%s_lod%d.res" % [pname, i])
						var e := ResourceSaver.save(tex, tp)
						if e != OK:
							return e
						tex.take_over_path(tp)
						saved[tk] = tp
			var mp := dir.path_join("%s_lod%d.tres" % [nm, i])
			var em := ResourceSaver.save(mat, mp)
			if em != OK:
				return em
			mat.take_over_path(mp)
		var e2 := ResourceSaver.save(mesh, dir.path_join("lod%d.res" % i))
		if e2 != OK:
			return e2
	var meta := {"species": sp_id, "age": a, "vitality": v, "seed": s, "death": TerraPlantLab.DEATHS[death_i], "stats": st0, "spec": spec,
		"state": TerraPlantLab.state_name(v), "age_name": TerraPlantLab.age_name(a)}
	var f := FileAccess.open(dir.path_join("plant.json"), FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify(meta, "\t"))
	f.close()
	var node := TerraPlant.new()
	node.name = str(spec.get("name", sp_id)).replace(" ", "_")
	node.species = sp_id
	node.age = a
	node.vitality = v
	node.seed = s
	node.death = death_i
	node.baked_dir = dir
	var ps := PackedScene.new()
	ps.pack(node)
	node.free()
	return ResourceSaver.save(ps, dir.path_join("plant.tscn"))
