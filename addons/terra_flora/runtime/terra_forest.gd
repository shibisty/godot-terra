@tool
class_name TerraForest
extends Node3D
## Лес по правилам (TerraFloraRules, presets/forest.json): деревья, подрост, кусты, травы, валежник, пни и валуны вокруг
## камеры — на рельефе TerraTerrain, если он есть в сцене, иначе на плоскости узла. Ничего не хранит: одно и то же место
## мира всегда даёт те же растения. Растения — те же, что у TerraTree, TerraHerbs и TerraStone: общие сетки вида
## расставлены через MultiMesh, материалы — проекты из редактора.
## Мир поделён на куски двух размеров: древесные BLOCK[0] и травы BLOCK[1], м. Состав куска считает рабочий поток; сетки
## ближних уровней детализации кусок получает, только когда камера подошла. Виды строятся по одному-двум сразу, ближние
## первыми: лес при первом показе вырастает за десятки секунд.

signal grown                            ## всё вокруг камеры посажено и построено

const BLOCK := [32.0, 16.0]
const GRID := [4.0, 2.0]                ## шаг высот куска, м
const WOODY := 0
const HERBS := 1
const LAYERS := [[TerraFloraRules.CANOPY, TerraFloraRules.POLE, TerraFloraRules.UNDER, TerraFloraRules.DEBRIS], [TerraFloraRules.HERB]]
const SUB := [16.0, 4.0]                ## м; клетка ближних уровней: деревья (только уровень 0) и травы (0 и 1)
const BUILDERS := 3                     ## видов строится сразу
const PLANTERS := 2                     ## кусков считается сразу
const FAR := 0.55                       ## четвёртый уровень деревьев — с этой доли высоты, где кончается второй
const FRAME_USEC := 2500                ## времени главного потока на расстановку за кадр
const CHECK := 0.25                     ## как часто сверять кусков с камерой, с
const MOVE := 1.0                       ## м; камера сдвинулась меньше — ближние уровни не пересматриваются

@export_enum("island") var rules_preset := "island":
	set(v):
		rules_preset = v
		replant()
## Дальность деревьев и трав, м.
@export_range(32.0, 1000.0, 1.0) var radius := 220.0:
	set(v):
		radius = v
		_moved = true
@export_range(0.0, 150.0, 1.0) var herb_radius := 45.0:
	set(v):
		herb_radius = v
		_moved = true
## Только внутри прямоугольника (x, z узла), м; нулевой — без границ.
@export var area := Rect2():
	set(v):
		area = v
		replant()
## Высота над морем, если рельефа нет: от неё зависит пояс леса.
@export var altitude := 200.0:
	set(v):
		altitude = v
		replant()
## Густота ярусов × (1 — как в правилах).
@export_group("Густота")
@export_range(0.0, 1.0, 0.01) var trees := 1.0:
	set(v):
		trees = v
		replant()
@export_range(0.0, 1.0, 0.01) var undergrowth := 1.0:
	set(v):
		undergrowth = v
		replant()
@export_range(0.0, 1.0, 0.01) var dead_wood := 1.0:
	set(v):
		dead_wood = v
		replant()
@export_group("Детализация")
## Меньше 1 — подробные сетки только ближе: в лесу за стволами их всё равно не разглядеть.
@export_range(0.3, 3.0, 0.05) var lod_scale := 0.6:
	set(v):
		lod_scale = v
		_vk = 0.0
## Стволы, пни и валуны твёрдые ближе этого, м; 0 — без столкновений.
@export_range(0.0, 100.0, 1.0) var collision_radius := 40.0:
	set(v):
		collision_radius = v
		_moved = true

var rules: TerraFloraRules
var stats := {"plants": 0, "blocks": 0, "species": 0, "waiting": 0}
var problem := ""

var _blocks := {}                       ## Vector3i(вид куска, x, z) → Block
var _order: Array = []                  ## Block, ближние первыми
var _kinds := {}                        ## "вид|вариант" → Kind
var _planted := 0
var _eye := Vector3.INF
var _moved := true
var _check := 0.0
var _vk := 0.0
var _terrain: Node
var _was_busy := true


## Вид × вариант: сетки и то, что нужно для расстановки.
class Kind:
	extends RefCounted
	var id := ""
	var layer_form := ""                ## tree | shrub | herb | debris
	var meshes: Array = []              ## зерно → [сетка уровня 0…2]; пусто — ещё не построен
	var size := 1.0                     ## м; по ней считаются уровни детализации
	var px := PackedFloat32Array()      ## высота на экране, пикселей, где уровень сменяется следующим
	var lay := Transform3D.IDENTITY     ## валежник лежит, сухой валун утоплен
	var trunk := 0.0                    ## радиус ствола, м; 0 — сквозь растение проходят
	var tall := 0.0
	var near := INF                     ## ближайший ждущий кусок — очередь постройки
	var node: Node3D                    ## строится
	var failed := false
	var make := {}


class Block:
	extends RefCounted
	var key := Vector3i.ZERO
	var at := Vector2.ZERO              ## угол, м мира
	var root: Node3D
	var task := -1
	var plants := {}                    ## Kind → Array[Transform3D] в осях куска
	var laid := {}                      ## Kind → {уровень: [[MultiMeshInstance3D, уровень, полразмера, середина], …]}
	var body: StaticBody3D
	var sown := 0
	var out: Array = []
	var gap := 0.0                      ## до камеры, м
	var settled := false                ## сетки — по нынешнему месту камеры
	var fine := 0                       ## уровень рельефа, по которому посажен (0 — самый подробный)
	var stale := false                  ## земля под ним изменилась


func _validate_property(p: Dictionary) -> void:
	if p["name"] == "rules_preset":
		p["hint_string"] = ",".join(PackedStringArray(TerraFloraRules.presets().keys()))


func _enter_tree() -> void:
	TerraFloraHub.shared().enter()
	_moved = true


func _exit_tree() -> void:
	_clear()
	for k: Kind in _kinds.values():
		if k.node != null:
			k.node.free()
			k.node = null
	_kinds.clear()
	_watch(null)
	TerraFloraHub.shared().leave()


## Посадить заново (правила, густота или земля сменились).
func replant() -> void:
	rules = null
	_clear()
	_moved = true


func _clear() -> void:
	for b: Block in _blocks.values():
		_drop(b)
	_blocks.clear()
	_order.clear()


func _drop(b: Block) -> void:
	_planted -= b.sown
	if b.task >= 0:
		WorkerThreadPool.wait_for_task_completion(b.task)
		b.task = -1
	if b.root != null:
		b.root.free()
		b.root = null


func building() -> bool:
	return _was_busy


func _rules() -> TerraFloraRules:
	if rules == null:
		rules = TerraFloraRules.load_preset(rules_preset)
		problem = "" if rules != null else "нет правил леса «%s»" % rules_preset
		if rules != null:
			rules.layer_k = [trees, undergrowth, 1.0, undergrowth, dead_wood]
			rules.pack()
	return rules


func _watch(t: Node) -> void:
	if t == _terrain:
		return
	if is_instance_valid(_terrain) and _terrain.get(&"world") != null and _terrain.world.tile_changed.is_connected(_on_tile):
		_terrain.world.tile_changed.disconnect(_on_tile)
	_terrain = t
	if t != null and t.get(&"world") != null:
		t.world.tile_changed.connect(_on_tile)


## Землю копали: куски на этом тайле пересаживаются.
func _on_tile(t: TerraTile) -> void:
	if t.level != 0:
		return
	var s: float = _terrain.world.tile_size(0)
	var r := Rect2(Vector2(t.coord) * s, Vector2.ONE * s)
	for b: Block in _blocks.values():
		if r.intersects(Rect2(b.at, Vector2.ONE * BLOCK[b.key.x])):
			b.stale = true
	_moved = true


func _process(dt: float) -> void:
	_check -= dt
	if _check > 0.0 and not _was_busy:
		return
	var cam := _camera()
	if cam == null or _rules() == null:
		return
	if _check <= 0.0:
		_check = CHECK
		var t := get_tree().get_first_node_in_group(TerraFloraHub.TERRAIN_GROUP)
		_watch(t if t != null and t.has_method(&"height_local") and t.get(&"world") != null else null)
		var vk := TerraTree.view_k(self)
		if absf(vk / maxf(_vk, 1e-3) - 1.0) > 0.03:
			_vk = vk
			_respread()
			_moved = true
		var eye := _to_world(cam.global_position)
		if _eye.distance_to(eye) > MOVE or not _eye.is_finite():
			_eye = eye
			_moved = true
		_anchor()
		_reseat()
	if _moved:
		_moved = false
		_survey()
	_work()


func _camera() -> Camera3D:
	if Engine.is_editor_hint() and Engine.has_singleton(&"EditorInterface"):
		var vp: Variant = Engine.get_singleton(&"EditorInterface").call(&"get_editor_viewport_3d", 0)
		return vp.get_camera_3d() if vp != null else null
	return get_viewport().get_camera_3d()


## Точка сцены → мир правил: у рельефа — его мировые координаты, без него — оси узла.
func _to_world(p: Vector3) -> Vector3:
	if _terrain != null:
		var w: PackedFloat64Array = _terrain.local_to_world(p)
		return Vector3(w[0], w[1], w[2])
	return to_local(p)


## Куски — на своих местах, даже если начало координат сцены переехало.
func _anchor() -> void:
	for b: Block in _blocks.values():
		if b.root != null:
			_put(b)


func _put(b: Block) -> void:
	if _terrain != null:
		b.root.global_transform = Transform3D(Basis.IDENTITY, _terrain.world_to_local(b.at.x, 0.0, b.at.y))
	else:
		b.root.position = Vector3(b.at.x, 0.0, b.at.y)


func _reach(kind: int) -> float:
	return radius if kind == WOODY else minf(herb_radius, radius)


func _gap(b: Block) -> float:
	var s: float = BLOCK[b.key.x]
	var d := Vector2(_eye.x, _eye.z) - b.at - Vector2.ONE * s * 0.5
	return Vector2(maxf(absf(d.x) - s * 0.5, 0.0), maxf(absf(d.y) - s * 0.5, 0.0)).length()


## Какие куски нужны: новые завести, дальние убрать (с запасом, чтобы на границе не мигали).
func _survey() -> void:
	for k: Vector3i in _blocks.keys():
		var b: Block = _blocks[k]
		if _gap(b) > _reach(k.x) + BLOCK[k.x] or b.stale and b.task < 0:
			_drop(b)
			_blocks.erase(k)
	for kind in 2:
		var s: float = BLOCK[kind]
		var r := _reach(kind)
		if r <= 0.0:
			continue
		for z in range(floori((_eye.z - r) / s), floori((_eye.z + r) / s) + 1):
			for x in range(floori((_eye.x - r) / s), floori((_eye.x + r) / s) + 1):
				var k := Vector3i(kind, x, z)
				if _blocks.has(k):
					continue
				var at := Vector2(x, z) * s
				if area.has_area() and not area.intersects(Rect2(at, Vector2.ONE * s)):
					continue
				var b := Block.new()
				b.key = k
				b.at = at
				if _gap(b) <= r:
					_blocks[k] = b
	_order = _blocks.values()
	for b: Block in _order:
		b.gap = _gap(b)
		b.settled = false
	_order.sort_custom(func(a: Block, b: Block) -> bool: return a.gap < b.gap)
	for k: Kind in _kinds.values():
		k.near = INF
	for b: Block in _order:
		var g := b.gap
		for k: Kind in b.plants:
			k.near = minf(k.near, g)


## Работа этого кадра: посчитанные куски принять, новые отдать потокам, виды построить, сетки расставить.
func _work() -> void:
	var t0 := Time.get_ticks_usec()
	var order := _order
	var busy := 0
	for b: Block in order:
		if b.task >= 0:
			if WorkerThreadPool.is_task_completed(b.task):
				WorkerThreadPool.wait_for_task_completion(b.task)
				b.task = -1
				_accept(b)
			else:
				busy += 1
	var waiting := busy
	for b: Block in order:
		if b.root != null or b.task >= 0:
			continue
		waiting += 1
		if busy < PLANTERS and Time.get_ticks_usec() - t0 < FRAME_USEC and _plan(b):
			busy += 1
	waiting += _raise()
	for b: Block in order:
		if b.root == null or b.settled:
			continue
		if Time.get_ticks_usec() - t0 > FRAME_USEC:
			waiting += 1
			break
		_lay(b)
		b.settled = true
	if _moved:
		waiting += 1                    # построен новый вид: куски ещё без него
	stats["waiting"] = waiting
	stats["plants"] = _planted
	stats["blocks"] = _blocks.size()
	stats["species"] = _kinds.size()
	if _was_busy and waiting == 0:
		_was_busy = false
		grown.emit()
	elif waiting > 0:
		_was_busy = true


## Высоты куска снять здесь (рельеф — главного потока), остальное посчитает рабочий. false — земля ещё не загружена.
func _plan(b: Block) -> bool:
	var s: float = BLOCK[b.key.x]
	var g: float = GRID[b.key.x]
	var n := int(s / g) + 3
	var hs := PackedFloat32Array()
	hs.resize(n * n)
	if _terrain == null:
		hs.fill(0.0)
	else:
		for j in n:
			for i in n:
				var h: float = _terrain.world.height_at(b.at.x + (i - 1) * g, b.at.y + (j - 1) * g)
				if is_nan(h):
					return false
				hs[j * n + i] = h
	var job := {"at": b.at, "size": s, "grid": g, "n": n, "hs": hs, "kind": b.key.x, "base": altitude if _terrain == null else 0.0, "area": area}
	var r := rules
	var out := b.out
	b.task = WorkerThreadPool.add_task(func() -> void: _sow(r, job, out), false, "Terra: лес")
	return true


## Рабочий поток: растения куска по правилам → [[номер вида, вариант, Transform3D], …].
static func _sow(r: TerraFloraRules, job: Dictionary, out: Array) -> void:
	var at: Vector2 = job["at"]
	var g: float = job["grid"]
	var n: int = job["n"]
	var hs: PackedFloat32Array = job["hs"]
	var base: float = job["base"]
	var land := func(x: float, z: float) -> Vector3:
		var u := clampf((x - at.x) / g + 1.0, 0.0, n - 1.001)
		var v := clampf((z - at.y) / g + 1.0, 0.0, n - 1.001)
		var i := int(u)
		var j := int(v)
		var a := hs[j * n + i]
		var b := hs[j * n + i + 1]
		var c := hs[(j + 1) * n + i]
		var d := hs[(j + 1) * n + i + 1]
		var fu := u - i
		var fv := v - j
		return Vector3(lerpf(lerpf(a, b, fu), lerpf(c, d, fu), fv) + base, lerpf(b - a, d - c, fv) / g, lerpf(c - a, d - b, fu) / g)
	var box := Rect2(at, Vector2.ONE * float(job["size"]))
	var only: Rect2 = job["area"]
	for layer: int in LAYERS[job["kind"]]:
		for p: Dictionary in r.points_in_rect(layer, box, land):
			var q: Vector2 = p["p"]
			if only.has_area() and not only.has_point(q):
				continue
			var hg: Vector3 = p["hg"]
			if hg.x < r.sea_level + 0.3:
				continue
			# стебли и стволы тянутся вверх и на склоне, лежащее — по земле
			var n_up := Vector3(-hg.y, 1.0, -hg.z).normalized()
			var up := n_up if layer == TerraFloraRules.DEBRIS else n_up.lerp(Vector3.UP, 0.6 if layer == TerraFloraRules.HERB else 0.92).normalized()
			var turn := Basis(Quaternion(Vector3.UP, up)) * Basis(Vector3.UP, p["rot"])
			out.append([p["sp"], p["var"], Transform3D(turn.scaled(Vector3.ONE * float(p["scale"])), Vector3(q.x - at.x, hg.x - base, q.y - at.y))])


## Самый грубый из уровней рельефа, загруженных под куском.
func _fine(b: Block) -> int:
	var out := 0
	for i in 5:
		var q: Vector2 = b.at + Vector2([0.5, 0.0, 1.0, 0.0, 1.0][i], [0.5, 0.0, 0.0, 1.0, 1.0][i]) * (BLOCK[b.key.x] - 0.01)
		out = maxi(out, _terrain.world.finest_level_at(q.x, q.y))
	return out


## Подъехал рельеф подробнее того, по которому сажали: корни — на него. По куску за сверку, ближние первыми.
func _reseat() -> void:
	if _terrain == null:
		return
	for b: Block in _order:
		if b.fine == 0 or b.root == null:
			continue
		var fine := _fine(b)
		if fine >= b.fine:
			continue
		b.fine = fine
		for k: Kind in b.plants:
			var list: Array = b.plants[k]
			for i in list.size():
				var t: Transform3D = list[i]
				t.origin.y = _ground(b, t.origin)
				list[i] = t
		for c: Node in b.root.get_children(true):
			c.free()
		b.body = null
		b.laid = {}
		_lay(b)
		return


## Высота земли под точкой куска; не загружена — какая была.
func _ground(b: Block, p: Vector3) -> float:
	var h: float = _terrain.world.height_at(b.at.x + p.x, b.at.y + p.z)
	return p.y if is_nan(h) else h


func _accept(b: Block) -> void:
	b.fine = _fine(b) if _terrain != null else 0
	b.root = Node3D.new()
	add_child(b.root, false, Node.INTERNAL_MODE_BACK)
	_put(b)
	var g := _gap(b)
	for e: Array in b.out:
		var k := _kind(e[0], e[1])
		if k.failed:
			continue
		var t: Transform3D = e[2]
		if _terrain != null:
			t.origin.y = _ground(b, t.origin)   # правилам хватило редкой сетки высот, корню нужна точная
		if not b.plants.has(k):
			var list: Array[Transform3D] = []
			b.plants[k] = list
		b.plants[k].append(t)
		k.near = minf(k.near, g)
	_planted += b.out.size()
	b.sown = b.out.size()
	b.out = []


func _kind(si: int, vi: int) -> Kind:
	var sp: Dictionary = rules.species[si]
	if sp["form"] == "herb":
		vi = 0                          # разные пучки у трав — внутри вида
	var key := "%s|%d" % [sp["id"], vi]
	if _kinds.has(key):
		return _kinds[key]
	var k := Kind.new()
	k.id = sp["id"]
	k.layer_form = sp["form"]
	var vs: Array = sp["variants"]
	k.make = vs[vi] if vi < vs.size() else {"age": 0.85, "vitality": 1.0, "seed": 1}
	_kinds[key] = k
	return k


## Построить виды: ближние первыми. → сколько ещё ждёт.
func _raise() -> int:
	var wait: Array = []
	var busy := 0
	for k: Kind in _kinds.values():
		if k.node != null:
			if k.node.call(&"building"):
				busy += 1
			else:
				_ripe(k)
		if k.meshes.is_empty() and not k.failed and k.near < INF:
			wait.append(k)
	wait.sort_custom(func(a: Kind, b: Kind) -> bool: return a.near < b.near)
	for k: Kind in wait:
		if busy >= BUILDERS:
			break
		if k.node == null:
			_seed(k)
			busy += 1
	return wait.size()


## Вид строит обычный узел растения: те же сетки и материалы, что у посаженного руками.
func _seed(k: Kind) -> void:
	var sp := TerraFloraLab.spec(k.id)
	var db: Dictionary = sp.get("debris", {})
	var n: Node3D
	if str(db.get("type", "")) == "rock":
		var st := TerraStone.new()
		var sz: Array = db.get("size", [0.3, 0.8])
		st.species = str(db.get("stone", "granite"))
		st.size = lerpf(float(sz[0]), float(sz[1]), fposmod(float(k.make["seed"]) * 0.37, 1.0))
		st.seed = int(k.make["seed"]) + 5
		st.collision = false
		n = st
	elif k.layer_form == "herb":
		var h := TerraHerbs.new()
		h.species = k.id
		h.size = Vector2.ZERO
		h.lod_scale = lod_scale
		n = h
	else:
		var t := TerraTree.new()
		t.species = k.id
		t.age = k.make["age"]
		t.health = k.make["vitality"]
		t.seed = k.make["seed"]
		t.death = maxi(0, TerraFloraLab.DEATHS.find(str(db.get("death", "dry"))))
		t.far_mesh = true
		t.collision = false
		n = t
	n.visible = false
	k.node = n
	add_child(n, false, Node.INTERNAL_MODE_BACK)


static func _px(v: Vector3) -> PackedFloat32Array:
	return PackedFloat32Array([v.x, v.y, v.z])


## Дальность, на которой уровень lod вида сменяется следующим, м.
func _edge(k: Kind, lod: int) -> float:
	return 0.0 if lod < 0 else k.size * _vk * lod_scale / k.px[lod]


func _span(k: Kind, c: Array) -> void:
	var level: int = c[1]
	TerraTree.cull(c[0], _edge(k, level - 1), _edge(k, 1 if level < 0 else level), k.size, c[2])


func _span_meshes(k: Kind) -> void:
	for ms: Array in k.meshes:
		for lod in ms.size():
			TerraTree.span_mesh(ms[lod], _edge(k, lod - 1), _edge(k, lod))


func _ripe(k: Kind) -> void:
	var n := k.node
	k.node = null
	if n.get(&"problem") != "":
		k.failed = true
	elif n is TerraHerbs:
		k.meshes = n._built.meshes
		k.size = maxf(TerraHerbs.LOW, maxf(n._built.height, n._built.radius))
		k.tall = n._built.height
		k.px = _px(TerraHerbs.LOD_PIXELS)
	elif n is TerraStone:
		k.meshes = [n._lods.map(func(mi: MeshInstance3D) -> Mesh: return mi.mesh)]
		k.size = maxf(0.1, n.height())
		k.tall = k.size
		k.px = _px(TerraStone.LOD_PIXELS)
		k.trunk = n.size * 0.8 if n.size > 0.3 else 0.0
		k.lay = Transform3D(Basis.IDENTITY, Vector3(0.0, n._lods[0].position.y, 0.0))
	else:
		k.meshes = [n._built.meshes]
		k.size = maxf(0.5, n.height())
		k.tall = k.size
		k.px = PackedFloat32Array([TerraTree.LOD_PIXELS.x, TerraTree.LOD_PIXELS.y, TerraTree.LOD_PIXELS.y * FAR, TerraTree.LOD_PIXELS.z])
		if k.layer_form != "shrub":
			k.trunk = float(n.stats.get("trunk_radius", 0.0))
		var db: Dictionary = TerraFloraLab.spec(k.id).get("debris", {})
		if str(db.get("type", "")) in ["log", "branches"]:
			# ствол ложится на землю: ось — вдоль, на радиус выше земли, чуть утоплен
			k.lay = Transform3D(Basis(Vector3.RIGHT, deg_to_rad(float(db.get("tilt", 89.0)))), Vector3(0.0, float(n.stats.get("trunk_radius", 0.1)) * 0.75, -k.size * 0.5))
			k.trunk = 0.0
	n.free()
	if k.failed:
		return
	for ms: Array in k.meshes:
		for m: Mesh in ms:
			TerraTree.share_lod(m)
	_span_meshes(k)
	_moved = true


## Сетки куска по уровням: дальний — сразу, ближние — когда камера подошла, и убираются, когда ушла.
func _lay(b: Block) -> void:
	var gap := _gap(b)
	for k: Kind in b.plants:
		if k.meshes.is_empty():
			continue
		if not b.laid.has(k):
			b.laid[k] = {}
		var have: Dictionary = b.laid[k]
		for lod in k.px.size():
			var far := _edge(k, lod) * (1.0 + TerraTree.BAND) + k.size
			if lod < k.px.size() - 1 and gap > far + 4.0:
				if have.has(lod) and gap > far + 8.0:
					for c: Array in have[lod]:
						(c[0] as Node).free()
					have.erase(lod)
				continue
			if not have.has(lod):
				have[lod] = _spread(b, k, lod)
	var hard := collision_radius > 0.0 and b.key.x == WOODY and gap < collision_radius
	if hard and b.body == null and b.plants.keys().all(func(k: Kind) -> bool: return k.failed or not k.meshes.is_empty()):
		_harden(b)
	elif b.body != null and gap > collision_radius + 8.0:
		b.body.free()
		b.body = null


func _spread(b: Block, k: Kind, lod: int) -> Array:
	var cells := {}
	var side := float(SUB[b.key.x] if lod < 1 + b.key.x else BLOCK[b.key.x])
	var vn := k.meshes.size()
	for t: Transform3D in b.plants[k]:
		# зерно пучка — у места, одно на всех уровнях
		var v := posmod(hash(Vector2i(floori(t.origin.x / SUB[HERBS]), floori(t.origin.z / SUB[HERBS]))), vn)
		var c := Vector3i(floori(t.origin.x / side), floori(t.origin.z / side), v)
		if not cells.has(c):
			cells[c] = []
		cells[c].append(t * k.lay)
	var out := []
	for c: Vector3i in cells:
		var xf: Array = cells[c]
		out.append(_patch(b, k, k.meshes[c.z][lod], xf, lod, lod))
		# тень — от простой сетки за оба ближних уровня; дальше неё тени нет
		if lod == 1:
			out.append(_patch(b, k, k.meshes[c.z][2], xf, 1, -1))
	return out


func _patch(b: Block, k: Kind, mesh: Mesh, xf: Array, lod: int, level: int) -> Array:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xf.size()
	var box := AABB((xf[0] as Transform3D).origin, Vector3.ZERO)
	for i in xf.size():
		mm.set_instance_transform(i, xf[i])
		box = box.expand((xf[i] as Transform3D).origin)
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.extra_cull_margin = 0.5 + k.tall * 0.15
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if level < 0 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	b.root.add_child(mi)
	var c := [mi, level, box.size.length() * 0.5, box.get_center()]
	_span(k, c)
	return c


func _respread() -> void:
	for k: Kind in _kinds.values():
		_span_meshes(k)
	for b: Block in _blocks.values():
		for k: Kind in b.laid:
			for lod: int in b.laid[k]:
				for c: Array in b.laid[k][lod]:
					_span(k, c)


func _harden(b: Block) -> void:
	b.body = StaticBody3D.new()
	for k: Kind in b.plants:
		if k.trunk < 0.04:
			continue
		for t: Transform3D in b.plants[k]:
			var s := t.basis.get_scale().x
			var cs := CollisionShape3D.new()
			var cyl := CylinderShape3D.new()
			cyl.radius = k.trunk * s
			cyl.height = minf(k.tall * s, 6.0)
			cs.shape = cyl
			cs.position = t.origin + Vector3.UP * cyl.height * 0.5
			b.body.add_child(cs)
	b.root.add_child(b.body)


## Растения вокруг точки мира правил (проверки): [[вид, Transform3D в осях куска, угол куска], …].
func plants_near() -> Array:
	var out := []
	for b: Block in _blocks.values():
		for k: Kind in b.plants:
			for t: Transform3D in b.plants[k]:
				out.append([k.id, t, b.at])
	return out
