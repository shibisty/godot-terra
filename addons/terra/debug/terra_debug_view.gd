class_name TerraDebugView
extends Node3D
## TS1: отладочный вид загруженных тайлов (до настоящего рендера TS2). Каждый тайл — 4 четверти-меша с цветом по
## уровню; четверть прячется, если на уровень ниже загружен её тайл-ребёнок (виден самый подробный уровень,
## как у квадродерева). Юбки по краям закрывают щели между уровнями.
## Меши строятся в рабочих потоках, на главном — только создание ArrayMesh (бюджет budget_ms за кадр).
## Позиции тайлов — локальные (мир − начало TerraOrigin); при сдвиге начала узлы переносятся (сигнал shifted),
## сам этот узел остаётся в нуле (в группу сдвига его не добавлять: иначе копится большое смещение родителя).

const LEVEL_COLORS := [
	Color(0.85, 0.85, 0.80), Color(0.55, 0.80, 0.45), Color(0.40, 0.70, 0.85), Color(0.85, 0.65, 0.35),
	Color(0.75, 0.45, 0.75), Color(0.45, 0.55, 0.85), Color(0.85, 0.45, 0.40), Color(0.50, 0.80, 0.70),
	Color(0.80, 0.80, 0.40), Color(0.60, 0.50, 0.40), Color(0.70, 0.70, 0.90), Color(0.40, 0.40, 0.40),
]

@export var res := 33                ## вершин по стороне тайла (2^k + 1, ≤ n)
@export var budget_ms := 1.0
@export var color_by_level := true

var streamer: TerraStreamer = null:
	set = set_streamer
var origin: TerraOrigin = null:
	set = set_origin

var _world: TerraWorld = null
var _entries := {}                   ## ключ → {"node": Node3D, "quads": [MeshInstance3D ×4], "ox": f64, "oz": f64}
var _jobs := {}                      ## ключ → номер задания (свой счётчик)
var _task := {}                      ## номер задания → id задачи WorkerThreadPool
var _done: Array = []                ## [ключ, массивы четвертей, номер задания]
var _seq := 0
var _mutex := Mutex.new()
var _mat: StandardMaterial3D
var frame_us := 0


func _init() -> void:
	_mat = StandardMaterial3D.new()
	_mat.vertex_color_use_as_albedo = true
	_mat.roughness = 0.95
	_mat.cull_mode = BaseMaterial3D.CULL_DISABLED


func set_streamer(s: TerraStreamer) -> void:
	if streamer != null:
		streamer.tile_loaded.disconnect(_on_loaded)
		streamer.tile_unloaded.disconnect(_on_unloaded)
	streamer = s
	if s != null:
		s.tile_loaded.connect(_on_loaded)
		s.tile_unloaded.connect(_on_unloaded)
		_world = s.world


func set_origin(o: TerraOrigin) -> void:
	if origin != null and origin.shifted.is_connected(_on_shifted):
		origin.shifted.disconnect(_on_shifted)
	origin = o
	if o != null:
		o.shifted.connect(_on_shifted)


func _exit_tree() -> void:
	for tok in _task:
		WorkerThreadPool.wait_for_task_completion(_task[tok])
	_task.clear()
	_jobs.clear()


func entry_count() -> int:
	return _entries.size()


func is_quad_visible(key: int, q: int) -> bool:
	var e = _entries.get(key)
	return e != null and (e["quads"][q] as MeshInstance3D).visible


func _on_loaded(t: TerraTile) -> void:
	if not t.has_data or _world == null:
		return
	var k := t.key()
	if _jobs.has(k) or _entries.has(k):
		return
	_seq += 1
	_jobs[k] = _seq
	_task[_seq] = WorkerThreadPool.add_task(_build.bind(k, t, _seq), false, "terra debug mesh")


func _on_unloaded(k: int) -> void:
	# идущее задание не ждать (см. TerraStreamer._apply): его результат _process выбросит — номер уже не в _jobs
	_jobs.erase(k)
	var e = _entries.get(k)
	if e == null:
		return
	(e["node"] as Node).queue_free()
	_entries.erase(k)
	_update_parent_quad(k)


func _on_shifted(d: Vector3) -> void:
	for e in _entries.values():
		(e["node"] as Node3D).position -= d


func _process(_delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	while Time.get_ticks_usec() - t0 < int(budget_ms * 1000.0):
		_mutex.lock()
		var r = _done.pop_front() if not _done.is_empty() else null
		_mutex.unlock()
		if r == null:
			break
		var k: int = r[0]
		var tok: int = r[2]
		var id: int = _task[tok]
		if not WorkerThreadPool.is_task_completed(id):
			_mutex.lock()
			_done.push_back(r)
			_mutex.unlock()
			break
		WorkerThreadPool.wait_for_task_completion(id)
		_task.erase(tok)
		if _jobs.get(k, -1) != tok:
			continue           # выгружен (или перезапрошен), пока строился
		_jobs.erase(k)
		if _world.cached_by_key(k) == null:
			continue
		_create(k, r[1])
	frame_us = Time.get_ticks_usec() - t0


func _create(k: int, arrays_list: Array) -> void:
	var lv := TerraWorld.key_level(k)
	var tx := TerraWorld.key_x(k)
	var tz := TerraWorld.key_z(k)
	var node := Node3D.new()
	node.name = "L%d_%d_%d" % [lv, tx, tz]
	var ox := _world.tile_origin_x(lv, tx)
	var oz := _world.tile_origin_x(lv, tz)
	node.position = Vector3(ox - (origin.origin_x if origin else 0.0), -(origin.origin_y if origin else 0.0),
		oz - (origin.origin_z if origin else 0.0))
	var quads := []
	for q in 4:
		var mi := MeshInstance3D.new()
		var arr = arrays_list[q]
		if arr != null:
			var m := ArrayMesh.new()
			m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
			m.surface_set_material(0, _mat)
			mi.mesh = m
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if lv > 3 else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		node.add_child(mi)
		quads.append(mi)
	add_child(node)
	_entries[k] = {"node": node, "quads": quads}
	# свои четверти: спрятать там, где уже есть дети
	if lv > 0:
		for q in 4:
			var ck := TerraWorld.make_key(lv - 1, tx * 2 + q % 2, tz * 2 + q / 2)
			(quads[q] as MeshInstance3D).visible = not _entries.has(ck)
	_update_parent_quad(k)


## Четверть родителя над тайлом k: видна, только если сам тайл не показан.
func _update_parent_quad(k: int) -> void:
	var lv := TerraWorld.key_level(k)
	if lv + 1 >= _world.levels:
		return
	var tx := TerraWorld.key_x(k)
	var tz := TerraWorld.key_z(k)
	var pk := TerraWorld.make_key(lv + 1, floori(tx / 2.0), floori(tz / 2.0))
	var pe = _entries.get(pk)
	if pe == null:
		return
	var q := posmod(tx, 2) + posmod(tz, 2) * 2
	(pe["quads"][q] as MeshInstance3D).visible = not _entries.has(k)


## Рабочий поток: 4 четверти тайла → массивы меша (null — четверть пустая).
func _build(k: int, t: TerraTile, tok: int) -> void:
	var out := []
	for q in 4:
		out.append(_quad_arrays(t, q % 2, q / 2))
	_mutex.lock()
	_done.append([k, out, tok])
	_mutex.unlock()


func _quad_arrays(t: TerraTile, qi: int, qj: int) -> Variant:
	var n := t.n
	var step := maxi(1, (n - 1) / (res - 1))
	var half := (n - 1) / 2
	var m := half / step + 1                     # вершин по стороне четверти
	var sp := _world.spacing_at(t.level)
	var col: Color = LEVEL_COLORS[t.level % LEVEL_COLORS.size()] if color_by_level else Color(0.7, 0.7, 0.65)
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	var valid := PackedByteArray()
	verts.resize(m * m)
	norms.resize(m * m)
	cols.resize(m * m)
	valid.resize(m * m)
	var hs := t.heights
	var any := false
	for j in m:
		var sj := qj * half + j * step
		for i in m:
			var si := qi * half + i * step
			var h := hs[sj * n + si]
			var vi := j * m + i
			if is_nan(h):
				valid[vi] = 0
				verts[vi] = Vector3(si * sp, 0.0, sj * sp)
				norms[vi] = Vector3.UP
				cols[vi] = col
				continue
			valid[vi] = 1
			any = true
			verts[vi] = Vector3(si * sp, h, sj * sp)
			var hl := _h(hs, n, si - step, sj, h)
			var hr := _h(hs, n, si + step, sj, h)
			var hd := _h(hs, n, si, sj - step, h)
			var hu := _h(hs, n, si, sj + step, h)
			norms[vi] = Vector3(hl - hr, 2.0 * step * sp, hd - hu).normalized()
			var shade := clampf(0.7 + 0.3 * (h / 2500.0), 0.5, 1.0)
			cols[vi] = Color(col.r * shade, col.g * shade, col.b * shade)
	if not any:
		return null
	for j in m - 1:
		for i in m - 1:
			var a := j * m + i
			if valid[a] and valid[a + 1] and valid[a + m] and valid[a + m + 1]:
				idx.append_array([a, a + 1, a + m, a + 1, a + m + 1, a + m])
	# юбки по краю четверти: копия края, опущенная вниз
	var skirt := step * sp * 0.6 + 2.0
	for side in 4:
		var base := verts.size()
		var cnt := 0
		for s in m:
			var vi: int
			match side:
				0: vi = s                     # z = 0
				1: vi = (m - 1) * m + s       # z = max
				2: vi = s * m                 # x = 0
				_: vi = s * m + m - 1         # x = max
			verts.append(verts[vi] - Vector3(0.0, skirt, 0.0))
			norms.append(norms[vi])
			cols.append(cols[vi] * 0.8)
			cnt += 1
		for s in m - 1:
			var e0: int
			var e1: int
			match side:
				0: e0 = s; e1 = s + 1
				1: e0 = (m - 1) * m + s; e1 = e0 + 1
				2: e0 = s * m; e1 = (s + 1) * m
				_: e0 = s * m + m - 1; e1 = (s + 1) * m + m - 1
			if valid[e0] and valid[e1]:
				idx.append_array([e0, e1, base + s, e1, base + s + 1, base + s])
	if idx.is_empty():
		return null
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_INDEX] = idx
	return arr


static func _h(hs: PackedFloat32Array, n: int, i: int, j: int, fallback: float) -> float:
	if i < 0 or j < 0 or i >= n or j >= n:
		return fallback
	var v := hs[j * n + i]
	return fallback if is_nan(v) else v
