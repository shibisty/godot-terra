@tool
class_name TerraVoxelChunk
extends Node3D
## T1 (claude/voxel_detail_plan.md): воксельный кусок рельефа — пещеры, гроты, арки, подмытые берега. Плотность
## на решётке (карта высот рельефа + правки ops), сетка surface nets (terracore voxel_build), шейдер — тот же, что у
## рельефа (voxel_mode: цвета совпадают на стыке; под картой высот — почва, глубже скала). В рельефе — дыра по маске
## «верх изменён» (TerraRenderer.voxel_register); тоннели под нетронутым верхом рельеф не трогают.
## Узел — потомок TerraTerrain (или terrain_path); положение узла — угол куска (локальные м сцены, без поворота).
## Правки ops — в локальных координатах куска: {op: "dig" | "add" | "smooth", shape: "sphere" | "capsule" | "box" |
## "fill" (наносы на дне хода a → b: насыпать ниже «низ хода + fill»),
## a, b: Vector3, r, smooth (у «smooth» — сила 0..1), rough, rough_scale, seed}. Правки сохраняются со сценой; плотность
## — кэш: мазок кисти добавляет правку к готовой плотности (apply_ops — миллисекунды), отмена и загрузка — пересчёт
## всех правок (каждая — только в своих границах). Рельеф под куском изменили — кусок пересобирается сам.
##   var ch := TerraVoxelChunk.new(); terrain.add_child(ch); ch.position = Vector3(100, 0, 40); ch.fit_to_terrain()
##   ch.dig_tunnel(Vector3(2, 0, 8), Vector3(14, -3, 8), 2.0)

const SHAPES := ["sphere", "capsule", "box", "fill"]
const OPS := ["dig", "add", "smooth"]

@export var terrain_path: NodePath
## Размер куска, м (x — ширина, y — высота, z — длина).
@export var size := Vector3(16, 12, 16):
	set(v):
		size = v
		if not _silent:
			_queue()
@export_range(0.1, 2.0, 0.05) var cell := 0.25:
	set(v):
		cell = v
		_queue()
@export var ops: Array[Dictionary] = []:
	set(v):
		ops = v
		if not _silent:
			_queue()
## Натёки (сталактиты, сталагмиты, колонны) по своду и полу пустот: кандидатов на м², 0 — нет (terracore speleothems).
@export_range(0.0, 4.0, 0.05) var speleothems := 0.0:
	set(v):
		speleothems = v
		if not _silent:
			_queue()
## Лавовая трубка: вместо натёков — короткие лавовые «сосульки».
@export var speleo_lava := false
## Подгрузка по расстоянию (пещеры): > 0 — кусок собирается в фоне, когда камера ближе stream_dist м (до коробки
## куска), и выгружается дальше stream_dist·1.3 (плотность, сетки, коллизия; правки и высоты остаются). Ведёт
## рендер рельефа (TerraRenderer: ближние первыми, не больше 3 сборок сразу). 0 — собран всегда.
@export var stream_dist := 0.0
@export var collision := true:
	set(v):
		collision = v
		_queue()

@export_tool_button("Подогнать по рельефу") var _b_fit = func(): fit_to_terrain()
@export_tool_button("Пример: вход в пещеру") var _b_demo = func(): demo_cave()
@export_tool_button("Убрать правки") var _b_clear = func(): ops = []

var mesh_instance: MeshInstance3D
## O6: тень куска — та же сетка с лёгким шейдером (только тень); mesh_instance тень не отбрасывает.
var shadow_instance: MeshInstance3D
static var _shadow_mat: ShaderMaterial = null
var body: StaticBody3D
var last_ms := 0.0
var _mask_img: Image = null
var _heights := PackedFloat32Array()
var _queued := false
var _terrain: Node = null
var _density := PackedFloat32Array()
var _pos := PackedVector3Array()
var _idx := PackedInt32Array()
var _silent := false
var _tiles_dirty := false
var _world_conn: TerraWorld = null
## Подгрузка: собран ли (есть плотность и сетка), хочет ли рендер его видеть, устарел ли (правки / рельеф).
var loaded := false
var _stream_on := false
var _stream_reg := false
var _stale := true
var _heights_stale := true
var _task := -1
var _task_box := {}


func _ready() -> void:
	set_process(false)
	if stream_dist > 0.0:
		_stream_register.call_deferred()
	else:
		_queue()


func _stream_register() -> void:
	var r := _renderer()
	if r != null and r.has_method("voxel_stream_register"):
		r.voxel_stream_register(self)
		_stream_reg = true
	else:
		_queue()        # без рельефа — как обычный кусок


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	var r := _renderer()
	if r:
		r.voxel_unregister(self)
		if r.has_method("voxel_stream_unregister"):
			r.voxel_stream_unregister(self)
	_stream_reg = false
	if _world_conn and is_instance_valid(_world_conn) and _world_conn.tile_changed.is_connected(_on_tile_changed):
		_world_conn.tile_changed.disconnect(_on_tile_changed)
	_world_conn = null


## Рельеф под куском изменили (кисть рельефа) — пересобрать, когда правки затихнут.
func _on_tile_changed(t: TerraTile) -> void:
	var w := _world()
	if w == null or t.level > 0:
		return
	var tt := terrain()
	var a: PackedFloat64Array = tt.local_to_world(position)
	var ts := w.tile_size(t.level)
	var r := Rect2(t.coord.x * ts, t.coord.y * ts, ts, ts)
	if not r.intersects(Rect2(a[0] - 1.0, a[2] - 1.0, size.x + 2.0, size.z + 2.0)):
		return
	if _tiles_dirty:
		return
	_tiles_dirty = true
	get_tree().create_timer(0.4).timeout.connect(func():
		_tiles_dirty = false
		_heights_stale = true
		_queue())


func _queue() -> void:
	if _stream_reg and not _stream_on:
		_stale = true            # далеко — соберётся при приближении
		return
	if _stream_reg and _stream_on:
		_stale = true
		if _task < 0:
			build_async()
		return
	if _queued or not is_inside_tree():
		return
	_queued = true
	rebuild.call_deferred()


func terrain() -> Node:
	if _terrain and is_instance_valid(_terrain):
		return _terrain
	var t: Node = get_node_or_null(terrain_path) if terrain_path != NodePath() else null
	var n: Node = get_parent()
	while t == null and n != null:
		if n is TerraTerrain:
			t = n
		n = n.get_parent()
	_terrain = t
	return t


func _renderer() -> Node:
	var t := terrain()
	return t.renderer if t and t.get("renderer") else null


func _world() -> TerraWorld:
	var t := terrain()
	return t.world if t else null


func dims() -> Vector3i:
	return Vector3i(maxi(2, int(round(size.x / cell))), maxi(2, int(round(size.y / cell))), maxi(2, int(round(size.z / cell))))


## Высота рельефа в точке (локальные м сцены); нет данных — NaN.
func terrain_height(lx: float, lz: float) -> float:
	var w := _world()
	if w == null:
		return NAN
	var t := terrain()
	var wp: PackedFloat64Array = t.local_to_world(Vector3(lx, 0, lz))
	var h := w.height_at(wp[0], wp[2], 0, -1, true)
	if is_nan(h):
		return NAN
	var oy: float = t.origin.origin_y if t.origin else 0.0
	return h - oy


## Положение по высоте под рельеф: низ — на depth м ниже наименьшей высоты, верх — на above м выше наибольшей.
func fit_to_terrain(depth := 6.0, above := 4.0) -> void:
	var d := dims()
	var lo := INF
	var hi := -INF
	for k in range(0, d.z + 1, 2):
		for i in range(0, d.x + 1, 2):
			var h := terrain_height(position.x + i * cell, position.z + k * cell)
			if not is_nan(h):
				lo = minf(lo, h)
				hi = maxf(hi, h)
	if lo == INF:
		return
	# по высоте — на сетке ячеек (у соседних кусков узлы совпадают — без щелей)
	position.y = floor((lo - depth) / cell) * cell
	size.y = ceil(((hi + above) - position.y) / cell) * cell


func _sample_heights() -> bool:
	var d := dims()
	_heights.resize((d.x + 1) * (d.z + 1))
	# глубокий кусок (рельеф по грубой сетке 5×5 выше верха куска на 10 м и больше): высоты — одним числом, без
	# тысяч выборок рельефа (у пещеры таких кусков большинство)
	var lo := INF
	for q in 25:
		var h := terrain_height(position.x + size.x * (q % 5) / 4.0, position.z + size.z * (q / 5) / 4.0)
		if is_nan(h):
			lo = -INF
			break
		lo = minf(lo, h)
	if lo > position.y + size.y + 10.0:
		_heights.fill(lo - position.y)
		return true
	var ok := true
	for k in d.z + 1:
		for i in d.x + 1:
			var h := terrain_height(position.x + i * cell, position.z + k * cell)
			if is_nan(h):
				ok = false
				h = position.y + size.y * 0.5
			_heights[k * (d.x + 1) + i] = h - position.y   # в координатах куска
	return ok


func native_ops(list: Array = []) -> Array:
	var out := []
	for o in (list if not list.is_empty() else ops):
		out.append({"op": maxi(0, OPS.find(str(o.get("op", "dig")))), "shape": maxi(0, SHAPES.find(str(o.get("shape", "sphere")))),
			"a": o.get("a", Vector3()), "b": o.get("b", Vector3()), "r": float(o.get("r", 1.0)),
			"smooth": float(o.get("smooth", 0.4)), "rough": float(o.get("rough", 0.0)), "fill": float(o.get("fill", 0.0)),
			"rough_scale": float(o.get("rough_scale", 1.2)), "seed": int(o.get("seed", 1))})
	return out


func rebuild() -> void:
	_queued = false
	var core := TerraNative.core()
	if core == null or not core.has_method("voxel_build"):
		return
	if not _sample_heights():
		# рельеф ещё не загружен — позже
		get_tree().create_timer(0.5).timeout.connect(_queue)
	else:
		_heights_stale = false
	_connect_world()
	var d := dims()
	var r: Dictionary = core.call("voxel_build", {"nx": d.x, "ny": d.y, "nz": d.z, "cell": cell, "origin": Vector3.ZERO,
		"heights": _heights, "ops": native_ops() if not ops.is_empty() else [], "mask_tol": cell * 0.4, "mask_dilate": 1,
		"return_density": true, "noise_origin": position})
	_apply_result(r, true)


func _connect_world() -> void:
	var w := _world()
	if w != _world_conn:
		if _world_conn and is_instance_valid(_world_conn) and _world_conn.tile_changed.is_connected(_on_tile_changed):
			_world_conn.tile_changed.disconnect(_on_tile_changed)
		_world_conn = w
		if w:
			w.tile_changed.connect(_on_tile_changed)


# ---------------- подгрузка по расстоянию ----------------

## Рендер: камера рядом (true) — собрать в фоне, далеко (false) — выгрузить.
func stream_set(on: bool) -> void:
	_stream_on = on
	if on:
		if (not loaded or _stale) and _task < 0:
			build_async()
	else:
		unload()


func is_building() -> bool:
	return _task >= 0


## Сборка в рабочем потоке: высоты — здесь (если устарели), плотность, сетка, натёки — в потоке; применить — в _process.
func build_async() -> void:
	var core := TerraNative.core()
	if core == null or not core.has_method("voxel_build") or _task >= 0:
		return
	var d := dims()
	if _heights_stale or _heights.size() != (d.x + 1) * (d.z + 1):
		_heights_stale = not _sample_heights()
	_connect_world()
	_stale = false
	var q := {"nx": d.x, "ny": d.y, "nz": d.z, "cell": cell, "origin": Vector3.ZERO, "heights": _heights.duplicate(),
		"ops": native_ops() if not ops.is_empty() else [], "mask_tol": cell * 0.4, "mask_dilate": 1,
		"return_density": true, "noise_origin": position}
	var sp := {}
	if speleothems > 0.0 and core.has_method("speleothems"):
		sp = {"world": position, "density": speleothems, "own": Vector2(size.x - cell, size.z - cell),
			"lava": speleo_lava, "seed": 7}
	var box := {}
	_task_box = box
	var cells := d
	var c := cell
	_task = WorkerThreadPool.add_task(func() -> void:
		var r: Dictionary = core.call("voxel_build", q)
		if not sp.is_empty() and r.has("density"):
			r["speleo"] = core.call("speleothems", r["density"], cells, c, sp)
		box["r"] = r, false, "terra voxel chunk")
	set_process(true)


func _process(_delta: float) -> void:
	if _task < 0:
		set_process(false)
		return
	if not WorkerThreadPool.is_task_completed(_task):
		return
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	set_process(false)
	var r: Dictionary = _task_box.get("r", {})
	_task_box = {}
	if _stream_on or not _stream_reg:
		_apply_result(r, true)
		if _stale and _stream_on:
			build_async()
		elif _heights_stale and _stream_on:
			# рельеф ещё не был загружен — повторить позже
			get_tree().create_timer(0.5).timeout.connect(_retry_build)


func _retry_build() -> void:
	if _stream_on and _task < 0:
		build_async()


## Выгрузить: освободить плотность, сетки, коллизию, натёки, дыру в рельефе (правки и высоты остаются).
func unload() -> void:
	if not loaded:
		return
	loaded = false
	_density = PackedFloat32Array()
	_pos = PackedVector3Array()
	_idx = PackedInt32Array()
	_mask_img = null
	if mesh_instance:
		mesh_instance.mesh = null
	if shadow_instance:
		shadow_instance.mesh = null
	if speleo_instance:
		speleo_instance.mesh = null
	speleo_count = 0
	if body:
		body.queue_free()
		body = null
	var rn := _renderer()
	if rn:
		rn.voxel_unregister(self)


## Мазок: правки добавляются к готовой плотности (без пересчёта прежних). final — пересобрать и коллизию.
func apply_ops(new_ops: Array, final := true) -> void:
	var tn: Array[Dictionary] = []
	tn.assign(new_ops)
	if new_ops.is_empty():
		return
	var core := TerraNative.core()
	var d := dims()
	if core == null or _density.size() != (d.x + 1) * (d.y + 1) * (d.z + 1) or _heights.size() != (d.x + 1) * (d.z + 1):
		var a := ops.duplicate()
		a.append_array(tn)
		ops = a
		return
	_silent = true
	var a2 := ops.duplicate()
	a2.append_array(tn)
	ops = a2
	_silent = false
	var r: Dictionary = core.call("voxel_build", {"nx": d.x, "ny": d.y, "nz": d.z, "cell": cell, "origin": Vector3.ZERO,
		"heights": _heights, "density": _density, "ops": native_ops(new_ops), "mask_tol": cell * 0.4, "mask_dilate": 1,
		"return_density": true, "noise_origin": position})
	_apply_result(r, final)


## Опустить низ куска до высоты lo (локальные м сцены): правки сдвигаются — остаются на своих местах.
func extend_down(lo: float) -> void:
	lo = floorf(lo / cell) * cell
	var dy := position.y - lo
	if dy <= 0.0:
		return
	var a: Array[Dictionary] = []
	for o in ops:
		var q: Dictionary = o.duplicate()
		q["a"] = (q.get("a", Vector3()) as Vector3) + Vector3(0, dy, 0)
		if str(q.get("shape", "sphere")) in ["capsule", "fill"]:
			q["b"] = (q.get("b", Vector3()) as Vector3) + Vector3(0, dy, 0)
		a.append(q)
	_silent = true
	ops = a
	position.y = lo
	size.y += dy
	_silent = false
	rebuild()


## Правки целиком (отмена / повтор): пересчёт сразу.
func set_ops_now(list: Array) -> void:
	var typed: Array[Dictionary] = []
	typed.assign(list)
	_silent = true
	ops = typed
	_silent = false
	rebuild()


func _apply_result(r: Dictionary, with_collision: bool) -> void:
	if r.is_empty():
		return
	var d := dims()
	loaded = true
	last_ms = float(r["ms"])
	_density = r.get("density", PackedFloat32Array())
	_pos = r["pos"]
	_idx = r["idx"]
	var pos: PackedVector3Array = r["pos"]
	var am := ArrayMesh.new()
	if pos.size() > 0 and (r["idx"] as PackedInt32Array).size() > 0:
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = pos
		arr[Mesh.ARRAY_NORMAL] = r["nrm"]
		arr[Mesh.ARRAY_INDEX] = r["idx"]
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	if mesh_instance == null:
		mesh_instance = MeshInstance3D.new()
		mesh_instance.name = "VoxelMesh"
		add_child(mesh_instance, false, Node.INTERNAL_MODE_FRONT)
	mesh_instance.mesh = am
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if shadow_instance == null:
		shadow_instance = MeshInstance3D.new()
		shadow_instance.name = "VoxelShadow"
		add_child(shadow_instance, false, Node.INTERNAL_MODE_FRONT)
	if _shadow_mat == null:
		_shadow_mat = ShaderMaterial.new()
		_shadow_mat.shader = load("res://addons/terra/shaders/terra_voxel_shadow.gdshader")
	shadow_instance.mesh = am
	shadow_instance.material_override = _shadow_mat
	shadow_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	var rn0 := _renderer()
	shadow_instance.visible = rn0 == null or bool(rn0.get(&"cast_shadows"))
	var rn := _renderer()
	if rn:
		mesh_instance.material_override = rn.material
	mesh_instance.set_instance_shader_parameter("voxel_mode", true)
	# маска «верх изменён» → дыра в рельефе
	var mk: PackedFloat32Array = r["mask"]
	var bytes := PackedByteArray()
	bytes.resize(mk.size())
	var any := false
	for q in mk.size():
		bytes[q] = int(clampf(mk[q], 0.0, 1.0) * 255.0)
		any = any or bytes[q] > 0
	_mask_img = Image.create_from_data(d.x, d.z, false, Image.FORMAT_R8, bytes)
	# дыра в рельефе — только у кусков, где верх изменён (пещера под нетронутым верхом слот не занимает)
	if rn:
		if any:
			rn.voxel_register(self)
		else:
			rn.voxel_unregister(self)
	if with_collision:
		_update_collision(am)
		_update_speleothems(r.get("speleo", {}))


## Натёки по готовой плотности (после мазка / сборки): своя сетка, свой материал, видны до ~150 м.
var speleo_instance: MeshInstance3D
var speleo_count := 0
static var _speleo_mat: StandardMaterial3D = null
static var _lava_mat: StandardMaterial3D = null


func _update_speleothems(pre: Dictionary = {}) -> void:
	var core := TerraNative.core()
	var d := dims()
	if speleothems <= 0.0 or core == null or not core.has_method("speleothems") \
			or _density.size() != (d.x + 1) * (d.y + 1) * (d.z + 1):
		if speleo_instance:
			speleo_instance.mesh = null
		speleo_count = 0
		return
	var r: Dictionary = pre if pre.has("pos") else core.call("speleothems", _density, d, cell, {"world": position,
		"density": speleothems, "own": Vector2(size.x - cell, size.z - cell), "lava": speleo_lava, "seed": 7})
	speleo_count = int(r.get("count", 0))
	if speleo_instance == null:
		speleo_instance = MeshInstance3D.new()
		speleo_instance.name = "Speleothems"
		add_child(speleo_instance, false, Node.INTERNAL_MODE_FRONT)
		speleo_instance.visibility_range_end = 150.0
		speleo_instance.visibility_range_end_margin = 20.0
		speleo_instance.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	var am := ArrayMesh.new()
	if speleo_count > 0:
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = r["pos"]
		arr[Mesh.ARRAY_NORMAL] = r["nrm"]
		arr[Mesh.ARRAY_INDEX] = r["idx"]
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	speleo_instance.mesh = am
	speleo_instance.material_override = speleo_material(speleo_lava)


## Материал натёков: влажный кальцит (светлый, с бликом) / застывшая лава (тёмная, матовая).
static func speleo_material(lava := false) -> StandardMaterial3D:
	if lava:
		if _lava_mat == null:
			_lava_mat = StandardMaterial3D.new()
			_lava_mat.albedo_color = Color(0.13, 0.11, 0.1)
			_lava_mat.roughness = 0.7
		return _lava_mat
	if _speleo_mat == null:
		_speleo_mat = StandardMaterial3D.new()
		_speleo_mat.albedo_color = Color(0.82, 0.74, 0.6)
		_speleo_mat.roughness = 0.32
		_speleo_mat.metallic_specular = 0.6
	return _speleo_mat


## Коллизия по готовой сетке (после мазка).
func finish_stroke() -> void:
	if mesh_instance and mesh_instance.mesh is ArrayMesh:
		_update_collision(mesh_instance.mesh)


## Луч по сетке куска (локальные м сцены) → {point, normal, t} или пусто.
func raycast_local(from: Vector3, dir: Vector3, max_t := 10000.0) -> Dictionary:
	var core := TerraNative.core()
	if core == null or _idx.is_empty():
		return {}
	var o := from - position
	# быстрый отказ: луч мимо коробки куска
	var box := AABB(Vector3.ZERO, size)
	if box.intersects_ray(o, dir) == null and not box.has_point(o):
		return {}
	var h: Dictionary
	var d := dims()
	if core.has_method("voxel_raycast") and _density.size() == (d.x + 1) * (d.y + 1) * (d.z + 1):
		# O6: по полю плотности (без копии сетки и перебора треугольников)
		h = core.call("voxel_raycast", _density, d, cell, o, dir, max_t)
	else:
		h = core.call("mesh_raycast", _pos, _idx, o, dir, max_t)
	if h.is_empty():
		return {}
	h["point"] = (h["point"] as Vector3) + position
	return h


## Точка (локальные м сцены) внутри коробки куска с запасом margin (по x, z — от края, по y — целиком).
func contains_local(p: Vector3, margin := 0.0) -> bool:
	var q := p - position
	return q.x >= margin and q.z >= margin and q.x <= size.x - margin and q.z <= size.z - margin and q.y >= 0.0 and q.y <= size.y


## Сфера задевает коробку куска.
func touches_sphere(p: Vector3, r: float) -> bool:
	var q := p - position
	var c := q.clamp(Vector3.ZERO, size)
	return c.distance_to(q) <= r


func _update_collision(am: ArrayMesh) -> void:
	if not collision or am.get_surface_count() == 0:
		if body:
			body.queue_free()
			body = null
		return
	if body == null:
		body = StaticBody3D.new()
		body.name = "VoxelBody"
		add_child(body, false, Node.INTERNAL_MODE_FRONT)
	for c in body.get_children():
		c.queue_free()
	var cs := CollisionShape3D.new()
	cs.shape = am.create_trimesh_shape()
	body.add_child(cs)


## Для рендера рельефа: маска (по ячейкам), прямоугольник (локальные м x, z), допуск по высоте.
func hole_info() -> Dictionary:
	if _mask_img == null:
		return {}
	return {"mask": _mask_img.duplicate(), "rect": Rect2(position.x, position.z, size.x, size.z), "tol": cell * 0.6}


## Доля столбцов, где верх изменён (0 — правки только под землёй).
func hole_fraction() -> float:
	if _mask_img == null:
		return 0.0
	var s := 0.0
	for j in _mask_img.get_height():
		for i in _mask_img.get_width():
			s += _mask_img.get_pixel(i, j).r
	return s / float(_mask_img.get_width() * _mask_img.get_height())


# ---------------- F5: подмывы по руслам ----------------

## Правки по признакам рек (TerraBrush.river_features, переведённым в локальные м сцены рельефа): undercut / lip —
## capsule, pool — sphere; копать с неровными стенками. Куски — в сетке chunk м (как у кисти «Объём»): нет — создаётся
## (не больше max_new на вызов; признак, которому не хватило кусков, пропускается). Без отмены — её собирает вызывающий
## по результату: {"new": [куски], "before": {кусок: ops до}, "placed": число признаков}.
static func place_features(t: Node3D, feats: Array, chunk := 24.0, p_cell := 0.25, max_new := 8, owner_root: Node = null) -> Dictionary:
	var have := {}
	var list := []
	_collect_chunks(t, list)
	for ch in list:
		have[Vector2i(roundi(ch.position.x / chunk), roundi(ch.position.z / chunk))] = ch
	var res := {"new": [], "before": {}, "placed": 0}
	var sd := 7001
	for f in feats:
		var a: Vector3 = f["a"]
		var b: Vector3 = f["b"] if f["b"] != Vector3.INF else a
		var r: float = f["r"]
		var lo := Vector3(minf(a.x, b.x), minf(a.y, b.y), minf(a.z, b.z)) - Vector3.ONE * (r + 1.0)
		var hi := Vector3(maxf(a.x, b.x), maxf(a.y, b.y), maxf(a.z, b.z)) + Vector3.ONE * (r + 1.0)
		var need := []
		for iz in range(floori(lo.z / chunk), floori(hi.z / chunk) + 1):
			for ix in range(floori(lo.x / chunk), floori(hi.x / chunk) + 1):
				if not have.has(Vector2i(ix, iz)):
					need.append(Vector2i(ix, iz))
		if (res["new"] as Array).size() + need.size() > max_new:
			continue
		for c in need:
			var ch := TerraVoxelChunk.new()
			ch.name = "Voxel_%d_%d" % [c.x, c.y]
			ch.cell = p_cell
			ch.size = Vector3(chunk + p_cell, 12.0, chunk + p_cell)
			ch.position = Vector3(c.x * chunk, 0.0, c.y * chunk)
			t.add_child(ch, true)
			if owner_root != null:
				ch.owner = owner_root
			ch._terrain = t
			ch.fit_to_terrain(8.0, 4.0)
			have[c] = ch
			res["new"].append(ch)
		var kind := str(f.get("kind", "undercut"))
		sd += 1
		for iz in range(floori(lo.z / chunk), floori(hi.z / chunk) + 1):
			for ix in range(floori(lo.x / chunk), floori(hi.x / chunk) + 1):
				var ch: TerraVoxelChunk = have[Vector2i(ix, iz)]
				if ch.position.y > lo.y - 2.0:
					if not res["before"].has(ch) and not (res["new"] as Array).has(ch):
						res["before"][ch] = ch.ops.duplicate(true)
					ch.extend_down(lo.y - 2.0)
				if not res["before"].has(ch) and not (res["new"] as Array).has(ch):
					res["before"][ch] = ch.ops.duplicate(true)
				var o := {"op": "dig", "shape": "sphere" if kind == "pool" else "capsule", "a": a - ch.position,
					"b": b - ch.position, "r": r, "smooth": clampf(r * 0.3, 0.2, 0.8),
					"rough": 0.3 if kind == "undercut" else 0.4, "rough_scale": maxf(0.5, r * 0.6), "seed": sd}
				ch.apply_ops([o], false)
		res["placed"] += 1
	for ch in res["new"]:
		(ch as TerraVoxelChunk).finish_stroke()
	for ch in res["before"]:
		(ch as TerraVoxelChunk).finish_stroke()
	return res


static func _collect_chunks(n: Node, out: Array) -> void:
	for c in n.get_children():
		if c is TerraVoxelChunk:
			out.append(c)
		_collect_chunks(c, out)


# ---------------- правки ----------------

func smooth_sphere(c: Vector3, r: float, strength := 0.5) -> void:
	_add_op({"op": "smooth", "shape": "sphere", "a": c, "r": r, "smooth": strength, "seed": ops.size() + 1})


func dig_sphere(c: Vector3, r: float, rough := 0.3, smooth := 0.4) -> void:
	_add_op({"op": "dig", "shape": "sphere", "a": c, "r": r, "rough": rough, "smooth": smooth, "seed": ops.size() + 1})


func add_sphere(c: Vector3, r: float, rough := 0.2, smooth := 0.4) -> void:
	_add_op({"op": "add", "shape": "sphere", "a": c, "r": r, "rough": rough, "smooth": smooth, "seed": ops.size() + 1})


## Тоннель (пещера) от a до b радиусом r, неровные стенки.
func dig_tunnel(a: Vector3, b: Vector3, r: float, rough := 0.35, smooth := 0.5) -> void:
	_add_op({"op": "dig", "shape": "capsule", "a": a, "b": b, "r": r, "rough": rough, "rough_scale": maxf(0.6, r * 0.6),
		"smooth": smooth, "seed": ops.size() + 1})


func _add_op(o: Dictionary) -> void:
	var a := ops.duplicate()
	a.append(o)
	ops = a


## Пример: вход в пещеру на самом крутом склоне куска, тоннель вглубь вниз, в конце грот.
func demo_cave() -> void:
	var c := Vector3(size.x * 0.5, 0, size.z * 0.5)
	var best := Vector3.RIGHT
	var bh := -INF
	for k in 16:
		var an := k * TAU / 16.0
		var d := Vector3(cos(an), 0, sin(an))
		var hh := terrain_height(position.x + c.x + d.x * size.x * 0.4, position.z + c.z + d.z * size.z * 0.4)
		if not is_nan(hh) and hh > bh:
			bh = hh
			best = d
	var h0 := terrain_height(position.x + c.x, position.z + c.z) - position.y
	if is_nan(h0):
		return
	var a0 := c - best * size.x * 0.15 + Vector3(0, h0 + 0.6, 0)
	var b0 := c + best * size.x * 0.3 + Vector3(0, h0 - 2.5, 0)
	var o := ops.duplicate()
	o.append({"op": "dig", "shape": "capsule", "a": a0, "b": b0, "r": 1.6, "rough": 0.35, "rough_scale": 1.0, "smooth": 0.5, "seed": o.size() + 1})
	o.append({"op": "dig", "shape": "sphere", "a": b0 + best * 1.5, "r": 2.6, "rough": 0.5, "smooth": 0.5, "seed": o.size() + 2})
	ops = o
