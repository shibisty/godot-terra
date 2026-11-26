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
## 23.11: все куски в дереве (кисть «Объём» искала их обходом всего дерева рельефа на каждое движение мыши).
static var all: Array = []
var _hole_frac := 0.0
## 23.11: мазок кисти «Объём» — сборка в рабочем потоке (замер: кусок 24 м — 16–25 мс C++ на отпечаток, отпечаток задевает
## до 6 кусков — кадр до 1,5 с). Правки копятся в _pend, пока идёт сборка, и уходят следующей одной сборкой.
var _pend: Array = []                    ## правки (native_ops), ждущие сборки
var _stroke_task := false                ## _task — сборка мазка (не потоковая)
var _coll_wait := false                  ## коллизия — после сборки (по одному куску за кадр)
## 23.11: кисть «Объём» — и полные пересборки (новый кусок, расширение вниз) в рабочем потоке (замер: 0,16–0,18 с каждая,
## при копании вглубь — 9 расширений за мазок). async_edit ставит кисть.
var async_edit := false
var _coll_stale := false                 ## в редакторе коллизия кисти не строилась (устарела)
var _tool_full := false                  ## _task — полная сборка для кисти
var _full_again := false                 ## за время полной сборки кусок снова изменился (размер, рельеф) — ещё одна
static var _coll_frame := -1
## 23.11 (T1b, terracore 0.53): сетка по блокам 16³ ячеек (4 м при 0,25 м) — отпечаток пересобирает только задетые блоки
## (замер на Python-копии: сетка куска 24 м — 13,6 мс, задетые блоки — 1,7 мс); блоки — здесь, склейка — voxel_merge.
const VOX_BLOCK := 16
## 24.11 (T1c, terracore 0.54): skip_top — сетка без верха, совпадающего с картой высот (его рисует рельеф; шейдер куска
## отбрасывал его discard'ом: замер — 6 кусков на экране +38 мс кадра). Старое ядро ключ не знает — рисует как раньше.
var _blocks := {}                        ## id блока → [id, pos, nrm, idx]
var last_apply_us := 0                   ## 23.11: замер мазка (test/brush_profile.gd): весь apply_ops, разбор результата, дыра
var last_result_us := 0
var last_hole_us := 0
var last_coll_us := 0                    ## 23.11: замер — коллизия по сетке (create_trimesh_shape)
static var coll_us_max := 0
var _mask_img: Image = null
var _heights := PackedFloat32Array()
var _queued := false
var _terrain: Node = null
var _density := PackedFloat32Array()
var _pos := PackedVector3Array()
var _idx := PackedInt32Array()
var _silent := false
var _tiles_dirty := false
var _tiles_t := 0                        ## мс — последняя правка рельефа под куском
var _tile_rebuild := false               ## пересборка из-за правки рельефа: высоты под куском не изменились — не нужна
var _world_conn: TerraWorld = null
## Подгрузка: собран ли (есть плотность и сетка), хочет ли рендер его видеть, устарел ли (правки / рельеф).
var loaded := false
var _stream_on := false
var _stream_reg := false
var _stale := true
var _heights_stale := true
var _heights_pos := Vector3.INF          ## где куска брались высоты (сдвинули — взять заново)
var _task := -1
var _task_box := {}


func _enter_tree() -> void:
	if not all.has(self):
		all.append(self)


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
	all.erase(self)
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
	# 24.11: пересборка — когда правки рельефа затихнут на 0,4 с (было — через 0,4 с после первой: при рисовании в
	# сцене стенда куски пересобирались каждые 0,4 с синхронно — кадр ~0,9 с, кисть прыгала «как в 1 fps»)
	_tiles_t = Time.get_ticks_msec()
	if _tiles_dirty:
		return
	_tiles_dirty = true
	get_tree().create_timer(0.4).timeout.connect(_tiles_quiet)


func _tiles_quiet() -> void:
	if not is_inside_tree():
		_tiles_dirty = false
		return
	var left := 400 - (Time.get_ticks_msec() - _tiles_t)
	if left > 10:
		get_tree().create_timer(left / 1000.0).timeout.connect(_tiles_quiet)
		return
	_tiles_dirty = false
	if _task >= 0:
		# идёт сборка со старой рамкой — рамку менять после неё
		_tiles_dirty = true
		get_tree().create_timer(0.2).timeout.connect(_tiles_quiet)
		return
	_refit_height()
	_heights_stale = true
	_tile_rebuild = true
	_queue()


## 24.11: рельеф под куском ушёл за рамку по высоте (каньон реки глубже низа, подъём выше верха) — кусок висел в
## воздухе или торчал стеной (видео 24.11). Рамка куска у поверхности (Voxel_*: подмывы реки, кисть «Объём»; пещеры
## Cave_* не трогаем) — по новому рельефу, как при создании (place_features: низ на 8 м ниже, верх на 4 м выше), и не
## меньше правок: добавленный объём целиком, выкопанное — вниз (ход под землёй); выкопанное выше рельефа — воздух,
## его не держим. Правки остаются на месте в мире (сдвиг, как в extend_down).
const REFIT_DEPTH := 8.0
const REFIT_ABOVE := 4.0


func _refit_height() -> void:
	if not str(name).begins_with("Voxel_"):
		return
	var grid := _terrain_grid()
	if grid.is_empty():
		return
	var lo := INF
	var hi := -INF
	for h in grid:
		lo = minf(lo, h)
		hi = maxf(hi, h)
	lo -= REFIT_DEPTH
	hi += REFIT_ABOVE
	for o in ops:
		var r := float(o.get("r", 0.0)) + cell
		var shp := str(o.get("shape", "sphere"))
		var ys := [(o.get("a", Vector3()) as Vector3).y + position.y]
		if shp in ["capsule", "fill"] and o.has("b"):
			ys.append((o["b"] as Vector3).y + position.y)
		elif shp == "box" and o.has("b"):
			r += absf((o["b"] as Vector3).y)          # у коробки b — половина размера (как в extend_down: не точка)
		for y in ys:
			lo = minf(lo, y - r)
			if str(o.get("op", "")) != "dig":
				hi = maxf(hi, y + r)
	var y0 := floorf(lo / cell) * cell
	var y1 := ceilf(hi / cell) * cell
	if absf(y0 - position.y) < 0.5 * cell and absf(y1 - (position.y + size.y)) < 0.5 * cell:
		return
	var dy := position.y - y0
	var moved: Array[Dictionary] = []
	for o in ops:
		var q: Dictionary = o.duplicate()
		q["a"] = (q.get("a", Vector3()) as Vector3) + Vector3(0, dy, 0)
		if str(q.get("shape", "sphere")) in ["capsule", "fill"] and q.has("b"):
			q["b"] = (q["b"] as Vector3) + Vector3(0, dy, 0)
		moved.append(q)
	_silent = true
	ops = moved
	position.y = y0
	size.y = y1 - y0
	_silent = false


func _queue() -> void:
	if _stream_reg and not _stream_on:
		_stale = true            # далеко — соберётся при приближении
		return
	if _stream_reg and _stream_on:
		_stale = true
		if _task < 0:
			build_async()
		return
	# 24.11: в редакторе — всегда в рабочем потоке (правка рельефа под 34 кусками стенда — секунды синхронно)
	if (async_edit or Engine.is_editor_hint()) and is_inside_tree():
		if not _queued:
			_queued = true
			_full_queued.call_deferred()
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


## 23.11: высоты рельефа во всех узлах куска (локальные м сцены, как terrain_height) — одним сбором тайлов уровня 0
## (terracore region_gather) и билинейно, как TerraTile.sample; пусто — нельзя (нет ядра / тайла / пустоты), тогда —
## по точке. Замер: 9,4 тыс. вызовов terrain_height — 0,15–0,3 с на новый кусок.
func _terrain_grid() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var w := _world()
	var t := terrain()
	var core := TerraNative.core()
	if w == null or t == null or core == null or not core.has_method("region_gather"):
		return out
	var d := dims()
	var wp: PackedFloat64Array = t.local_to_world(Vector3(position.x, 0.0, position.z))
	var sp := w.spacing_at(0)
	var n := w.n
	var m := n - 1
	var gx0 := floori(wp[0] / sp)
	var gz0 := floori(wp[2] / sp)
	var gx1 := floori((wp[0] + d.x * cell) / sp) + 1
	var gz1 := floori((wp[2] + d.z * cell) / sp) + 1
	var arrays := []
	var coords := PackedInt64Array()
	for tz in range(floori(float(gz0) / m), floori(float(gz1) / m) + 1):
		for tx in range(floori(float(gx0) / m), floori(float(gx1) / m) + 1):
			var tl := w.get_tile(0, tx, tz)
			if tl == null or not tl.has_data:
				return out
			arrays.append(tl.heights)
			coords.append(tx)
			coords.append(tz)
	var rw := gx1 - gx0 + 1
	var rh := gz1 - gz0 + 1
	var reg: PackedFloat32Array = core.call("region_gather", arrays, coords, n, gx0, gz0, rw, rh)
	if reg.size() != rw * rh:
		return out
	var oy: float = t.origin.origin_y if t.origin else 0.0
	out.resize((d.x + 1) * (d.z + 1))
	for k in d.z + 1:
		var fz := (wp[2] + k * cell) / sp - gz0
		var iz := clampi(floori(fz), 0, rh - 2)
		var az := fz - iz
		for i in d.x + 1:
			var fx := (wp[0] + i * cell) / sp - gx0
			var ix := clampi(floori(fx), 0, rw - 2)
			var ax := fx - ix
			var q := iz * rw + ix
			var h := lerpf(lerpf(reg[q], reg[q + 1], ax), lerpf(reg[q + rw], reg[q + rw + 1], ax), az)
			if is_nan(h):
				return PackedFloat32Array()
			out[k * (d.x + 1) + i] = h - oy
	return out


## Положение по высоте под рельеф: низ — на depth м ниже наименьшей высоты, верх — на above м выше наибольшей.
func fit_to_terrain(depth := 6.0, above := 4.0) -> void:
	var d := dims()
	var lo := INF
	var hi := -INF
	var grid := _terrain_grid()
	if not grid.is_empty():
		for h in grid:
			lo = minf(lo, h)
			hi = maxf(hi, h)
	else:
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
	_heights_stale = true


func _sample_heights() -> bool:
	_heights_pos = position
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
	var grid := _terrain_grid()
	if grid.size() == _heights.size():
		for q in grid.size():
			_heights[q] = grid[q] - position.y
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
	_drop_stroke()
	_queued = false
	var core := TerraNative.core()
	if core == null or not core.has_method("voxel_build"):
		return
	# 23.11: высоты рельефа — только если устарели (кусок сдвинут, рельеф правили, размер другой): выборка — 9 тыс.
	# вызовов terrain_height в GDScript, замер — 0,2–0,3 с на каждое расширение куска вниз при копании
	var d0 := dims()
	if _heights_stale or _heights.size() != (d0.x + 1) * (d0.z + 1) or not position.is_equal_approx(_heights_pos):
		if not _sample_heights():
			# рельеф ещё не загружен — позже
			get_tree().create_timer(0.5).timeout.connect(_queue)
		else:
			_heights_stale = false
	_connect_world()
	var d := dims()
	var r: Dictionary = core.call("voxel_build", {"nx": d.x, "ny": d.y, "nz": d.z, "cell": cell, "origin": Vector3.ZERO,
		"heights": _heights, "ops": native_ops() if not ops.is_empty() else [], "mask_tol": cell * 0.4, "mask_dilate": 1,
		"return_density": true, "noise_origin": position, "block": _vox_block(), "skip_top": true})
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
	var hs_old := _heights
	if _heights_stale or _heights.size() != (d.x + 1) * (d.z + 1) or not position.is_equal_approx(_heights_pos):
		_heights_stale = not _sample_heights()
	if _tile_rebuild:
		# правили рельеф где-то в тайле (256 м), а под этим куском высоты те же — сетка не меняется
		_tile_rebuild = false
		if _density.size() == (d.x + 1) * (d.y + 1) * (d.z + 1) and hs_old.size() == _heights.size():
			var same := true
			for i in _heights.size():
				if absf(_heights[i] - hs_old[i]) > 1e-3:
					same = false
					break
			if same:
				_stale = false
				return
	_connect_world()
	_stale = false
	var q := {"nx": d.x, "ny": d.y, "nz": d.z, "cell": cell, "origin": Vector3.ZERO, "heights": _heights.duplicate(),
		"ops": native_ops() if not ops.is_empty() else [], "mask_tol": cell * 0.4, "mask_dilate": 1,
		"return_density": true, "noise_origin": position, "block": _vox_block(), "skip_top": true}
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
		if _coll_wait:
			_collision_step()
			return
		set_process(false)
		return
	if not WorkerThreadPool.is_task_completed(_task):
		return
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	var r: Dictionary = _task_box.get("r", {})
	_task_box = {}
	if _stroke_task:
		_stroke_task = false
		_apply_result(r, false)
		if not _pend.is_empty():
			_stroke_build()
		return
	if _tool_full:
		_tool_full = false
		if _full_again:
			_full_again = false
			_full_async()
			return
		_apply_result(r, false)
		if speleothems > 0.0:
			_update_speleothems()
		if _heights_stale and is_inside_tree():
			get_tree().create_timer(0.5).timeout.connect(_queue)    # рельеф под куском ещё не загружен — позже
		# коллизия — в конце мазка (finish_stroke кисти); прогон 00:03 — новые куски строили её посреди мазка
		if not _pend.is_empty():
			_stroke_build()
		return
	set_process(_coll_wait)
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
	_blocks = {}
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
## async (кисть «Объём») — сборка в рабочем потоке, сетка обновится через кадр-другой; finish_stroke — коллизия потом.
func apply_ops(new_ops: Array, final := true, async := false) -> void:
	var tn: Array[Dictionary] = []
	tn.assign(new_ops)
	if new_ops.is_empty():
		return
	var core := TerraNative.core()
	var d := dims()
	if async and not final and core != null and not _stream_reg:
		var ta := Time.get_ticks_usec()
		async_edit = true
		_silent = true
		var aa := ops.duplicate()
		aa.append_array(tn)
		ops = aa
		_silent = false
		var dens_ok := _density.size() == (d.x + 1) * (d.y + 1) * (d.z + 1) and _heights.size() == (d.x + 1) * (d.z + 1)
		if _task >= 0 and not _stroke_task:
			_pend.append_array(native_ops(tn))      # идёт полная сборка (без этих правок) — после неё
		elif not dens_ok:
			_full_async()                           # плотности нет — полная сборка (с этими правками)
		else:
			_pend.append_array(native_ops(tn))
			if _task < 0:
				_stroke_build()
		last_apply_us = Time.get_ticks_usec() - ta
		return
	if core == null or _density.size() != (d.x + 1) * (d.y + 1) * (d.z + 1) or _heights.size() != (d.x + 1) * (d.z + 1):
		var a := ops.duplicate()
		a.append_array(tn)
		ops = a
		return
	var ta0 := Time.get_ticks_usec()
	_silent = true
	var a2 := ops.duplicate()
	a2.append_array(tn)
	ops = a2
	_silent = false
	if async and not final and (_task < 0 or _stroke_task):
		_pend.append_array(native_ops(tn))
		if _task < 0:
			_stroke_build()
		last_apply_us = Time.get_ticks_usec() - ta0
		return
	if _stroke_task or not _pend.is_empty():
		flush()
	var r: Dictionary = core.call("voxel_build", {"nx": d.x, "ny": d.y, "nz": d.z, "cell": cell, "origin": Vector3.ZERO,
		"heights": _heights, "density": _density, "ops": native_ops(new_ops), "mask_tol": cell * 0.4, "mask_dilate": 1,
		"return_density": true, "noise_origin": position, "block": _vox_block(), "skip_top": true})
	_apply_result(r, final)
	last_apply_us = Time.get_ticks_usec() - ta0


func _full_queued() -> void:
	if _queued:                        # не запустил ли её уже кто-то (расширение вниз)
		_full_async()


## Полная сборка в рабочем потоке (кисть «Объём»): все правки ops; идёт другая — ещё одна после неё.
func _full_async() -> void:
	if _task >= 0:
		if _stroke_task:
			_drop_stroke()
		else:
			_full_again = true
			return
	_pend = []                         # всё уже в ops
	_tool_full = true
	_queued = false
	build_async()
	if _task < 0:
		_tool_full = false


## Опустить низ куска до высоты lo (локальные м сцены): правки сдвигаются — остаются на своих местах.
## async — пересборка в рабочем потоке (кисть «Объём»).
func extend_down(lo: float, async := false) -> void:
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
	# высоты в координатах куска: низ ниже на dy — те же высоты + dy (без новой выборки рельефа)
	if _heights_pos.is_finite() and not _heights_stale:
		for i in _heights.size():
			_heights[i] += dy
		_heights_pos = position
	if async:
		async_edit = true
		_drop_stroke()
		if _task >= 0 and _tool_full:
			# полная сборка старого размера — не нужна
			WorkerThreadPool.wait_for_task_completion(_task)
			_task = -1
			_task_box = {}
			_tool_full = false
			_full_again = false
		_full_async()
		return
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
	var tr0 := Time.get_ticks_usec()
	if r.has("blocks"):
		if bool(r.get("block_full", false)):
			_blocks = {}
		for e in r["blocks"]:
			if (e[3] as PackedInt32Array).is_empty():
				_blocks.erase(int(e[0]))
			else:
				_blocks[int(e[0])] = e
		var mg: Dictionary = TerraNative.core().call("voxel_merge", _blocks.values())
		r["pos"] = mg["pos"]
		r["nrm"] = mg["nrm"]
		r["idx"] = mg["idx"]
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
	var hs := 0.0
	for q in mk.size():
		var mv := clampf(mk[q], 0.0, 1.0)
		bytes[q] = int(mv * 255.0)
		hs += mv
		any = any or bytes[q] > 0
	_hole_frac = hs / float(maxi(mk.size(), 1))
	_mask_img = Image.create_from_data(d.x, d.z, false, Image.FORMAT_R8, bytes)
	# дыра в рельефе — только у кусков, где верх изменён (пещера под нетронутым верхом слот не занимает)
	var th0 := Time.get_ticks_usec()
	if rn:
		if any:
			rn.voxel_register(self)
		else:
			rn.voxel_unregister(self)
	last_hole_us = Time.get_ticks_usec() - th0
	last_result_us = Time.get_ticks_usec() - tr0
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
	# 23.11: в редакторе коллизия кускам кисти не нужна (физикой в редакторе их никто не трогает; в игре кусок собирается
	# с коллизией при загрузке), а стоит 70–120 мс на кусок. Опыт с коллизией по блокам (прогоны 00:20, 00:30): формы
	# в одном теле — Jolt пересобирает составную форму на каждое добавление, отдельные тела на блок — кадр ~100 мс всё
	# время; вернул форму куска целиком.
	if Engine.is_editor_hint() and async_edit:
		_coll_stale = true
		return
	# коллизия — когда сборки мазка закончатся, по одному куску за кадр (пересборка 6 кусков сразу — 0,3 с)
	_coll_wait = true
	set_process(true)


## Сборка мазка: готовая плотность + накопленные правки — в рабочем потоке.
func _stroke_build() -> void:
	var core := TerraNative.core()
	var d := dims()
	var q := {"nx": d.x, "ny": d.y, "nz": d.z, "cell": cell, "origin": Vector3.ZERO, "heights": _heights,
		"density": _density, "ops": _pend, "mask_tol": cell * 0.4, "mask_dilate": 1, "return_density": true,
		"noise_origin": position, "block": _vox_block(), "skip_top": true}
	_pend = []
	var box := {}
	_task_box = box
	_stroke_task = true
	_task = WorkerThreadPool.add_task(func() -> void: box["r"] = core.call("voxel_build", q), false, "terra voxel stroke")
	set_process(true)


## Дождаться сборок мазка (сейчас): отмена, тесты, синхронные правки.
func flush() -> void:
	var guard := 0
	while (_task >= 0 and (_stroke_task or _tool_full)) or not _pend.is_empty() or _full_again:
		guard += 1
		if guard > 64:
			break
		if _task >= 0 and (_stroke_task or _tool_full):
			WorkerThreadPool.wait_for_task_completion(_task)
			_task = -1
			var r: Dictionary = _task_box.get("r", {})
			_task_box = {}
			var was_full := _tool_full
			_stroke_task = false
			_tool_full = false
			if was_full and _full_again:
				rebuild()                    # размер / рельеф менялись за время сборки — заново, сейчас
				continue
			_apply_result(r, false)
		elif _full_again:
			rebuild()
			continue
		if not _pend.is_empty():
			_stroke_build()
	if _coll_wait:
		_coll_wait = false
		if mesh_instance and mesh_instance.mesh is ArrayMesh:
			_update_collision(mesh_instance.mesh)


## Сборка мазка больше не нужна (пересборка целиком: отмена, расширение вниз) — её правки уже в ops.
## Блоки сетки, если ядро умеет их склеивать (terracore 0.53+), иначе 0 — сетка целиком.
static func _vox_block() -> int:
	var core := TerraNative.core()
	return VOX_BLOCK if core != null and core.has_method("voxel_merge") else 0


func _drop_stroke() -> void:
	# и полная сборка кисти: её результат (прежние правки / размер) поверх отмены или пересборки — неверен
	if (_stroke_task or _tool_full) and _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_task_box = {}
	_stroke_task = false
	_tool_full = false
	_full_again = false
	_pend = []


func _collision_step() -> void:
	if Engine.get_process_frames() == _coll_frame:
		return                          # в этом кадре коллизию уже строил другой кусок
	_coll_frame = Engine.get_process_frames()
	_coll_wait = false
	set_process(false)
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
	var tc0 := Time.get_ticks_usec()
	var cs := CollisionShape3D.new()
	cs.shape = am.create_trimesh_shape()
	body.add_child(cs)
	last_coll_us = Time.get_ticks_usec() - tc0
	coll_us_max = maxi(coll_us_max, last_coll_us)


## Для рендера рельефа: маска (по ячейкам), прямоугольник (локальные м x, z), допуск по высоте.
func hole_info() -> Dictionary:
	if _mask_img == null:
		return {}
	return {"mask": _mask_img.duplicate(), "rect": Rect2(position.x, position.z, size.x, size.z), "tol": cell * 0.6}


## Доля столбцов, где верх изменён (0 — правки только под землёй).
func hole_fraction() -> float:
	# 23.11: доля считается при разборе результата (было — 9 тыс. get_pixel на каждый вызов, а зовёт его наведение кисти)
	return _hole_frac if _mask_img != null else 0.0


# ---------------- F5: подмывы по руслам ----------------

## Правки по признакам рек (TerraBrush.river_features, переведённым в локальные м сцены рельефа): undercut / lip —
## capsule, pool — sphere; копать с неровными стенками. Куски — в сетке chunk м (как у кисти «Объём»): нет — создаётся
## (не больше max_new на вызов; признак, которому не хватило кусков, пропускается). Без отмены — её собирает вызывающий
## по результату: {"new": [куски], "before": {кусок: ops до}, "placed": число признаков}.
static func place_features(t: Node3D, feats: Array, chunk := 24.0, p_cell := 0.25, max_new := 8, owner_root: Node = null,
		async := false) -> Dictionary:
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
			ch.async_edit = async          # 24.11: подмывы реки после мазка — сборки в рабочем потоке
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
					ch.extend_down(lo.y - 2.0, async)
				if not res["before"].has(ch) and not (res["new"] as Array).has(ch):
					res["before"][ch] = ch.ops.duplicate(true)
				var o := {"op": "dig", "shape": "sphere" if kind == "pool" else "capsule", "a": a - ch.position,
					"b": b - ch.position, "r": r, "smooth": clampf(r * 0.3, 0.2, 0.8),
					"rough": 0.3 if kind == "undercut" else 0.4, "rough_scale": maxf(0.5, r * 0.6), "seed": sd}
				ch.apply_ops([o], false, async)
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
