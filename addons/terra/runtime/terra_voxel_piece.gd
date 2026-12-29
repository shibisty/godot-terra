@tool
@icon("res://addons/terra/icon_terrain.svg")
class_name TerraVoxelPiece
extends Node3D
## V4 (22.12.2026, claude/terra_volume_v4_plan.md): кусок объёма — клетка рельефа, где столбец высот не описывает
## форму (нависание, пещера, тоннель). В такой клетке хозяин — объём: рельеф (карта высот) в ней не рисуется, тайлы
## клетки — производная (верх объёма). Состояние куска — решётка и ГОТОВАЯ плотность (density): значения в полосе
## ±band() на сетке int16, > 0 — грунт. Истории правок и основы нет: правка — операция ядра над готовой плотностью
## (terracore voxel_build с density), после неё сетка. Данные — в мировых м (corner — угол куска); положение узла — тот
## же угол в локальных координатах сцены (мир − начало TerraOrigin), пересчитывается при сдвиге начала.
## Внутренний потомок TerraTerrain (TerraVolumeEdit.add_piece): в дереве сцены не виден, хранится в папке мира.

## На сколько ячеек за край ядра кусок рисует поверхность (перекрытие с соседом), ≤ apron − 1.
const EDGE := 2
## Полоса плотности, ячеек (у ядра та же: правка «верх по разнице высот», сглаживание).
const BAND_CELLS := 4
## Сетка куска собирается блоками по BLOCK ячеек (8 м): после правки пересобираются только блоки, чьи узлы изменились
## (замер 22.12: отпечаток кисти 20 м — 29 мс против 71 мс целиком; у маленькой кисти задето несколько блоков из
## ~175). Решётка растёт вниз целыми блоками — границы блоков остаются на тех же высотах.
const BLOCK := 16

## Угол куска (мировые м).
@export var corner := Vector3.ZERO:
	set(v):
		corner = v
		_place()
## Клетка сетки кусков (TerraVolumeEdit.CHUNK_CELLS) и полоса перекрытия, ячеек: грани рисуются только в ядре
## (и EDGE ячеек за ним) — соседние куски стыкуются без шва; дыра рельефа — ядро.
@export var chunk := Vector2i.ZERO
@export var apron := 0
## Число ячеек по x, y, z.
@export var cells := Vector3i(8, 8, 8)
## Шаг решётки, м (у рельефа — шаг уровня 0 / целое).
@export var cell := 0.5
## Старый вид куска (до V4): основа (высоты земли до правок) и история правок. Только для перевода кусков, сохранённых
## со сценой или в volume.bin версии 1: при первом подключении плотность считается из них один раз (convert_legacy).
@export var base := PackedFloat32Array()
@export var ops: Array[Dictionary] = []

## Готовая плотность: узлы ((j·(nz+1)) + k)·(nx+1) + i, j — по y.
var density := PackedFloat32Array()
## Номер содержимого плотности: меняется с каждой правкой; равные номера — одна и та же плотность (отмена, сравнение).
var rev := 0
static var _rev_next := 1
## Правки ядра, ждущие сборки (build_batch).
var pending: Array = []
## Высоты тайлов уровня 0 в узлах куска после последней сверки — от них считается разница, когда тайлы меняет кисть
## рельефа (TerraVolumeEdit.absorb).
var seen := PackedFloat32Array()
var _tiles_moved := false
var _resync := false
var _blocks := {}                 ## номер блока → [номер, вершины, нормали, индексы] (мировые координаты)
var _mesh_all := true             ## сетку собрать целиком (новый кусок, отмена, загрузка)
var _mesh_ids := {}               ## номера блоков сетки, чьи узлы изменились с прошлой сборки сетки (номер → true)
var _col_all := true              ## столбцы (columns) посчитать заново целиком
var _col_lo := Vector2i(1, 1)     ## рамка столбцов (узлы x, z), изменённых с прошлого подсчёта (lo > hi — нет)
var _col_hi := Vector2i(0, 0)
var _block_mi := {}               ## номер блока → MeshInstance3D (каждый блок сетки — своя сетка: после правки в
                                  ## движок уходят только изменённые блоки; блоки вне кадра не рисуются)
var body: StaticBody3D
var columns := {}                 ## voxel_columns: top, ceil, floor, gap (узлы столбцов)
var last_ms := 0.0
var build_ms := 0.0
var tri_count := 0

static var _material: ShaderMaterial = null
static var threads := true          ## build_batch: считать куски в потоках (false — подряд; для сравнения в тестах)
## Замер последней сборки (build_batch + mesh_batch), мс: правка плотности, сверка полос, сетка, остальное (столбцы,
## сетка в движок, дыры); кусков.
static var prof := {"ops": 0.0, "sync": 0.0, "mesh": 0.0, "finish": 0.0, "pieces": 0}


## Новый номер плотности. Растёт и не повторяется в пределах процесса даже после перезагрузки скрипта (тогда
## статические переменные обнуляются, а история отмены с прежними номерами остаётся): не меньше счётчика времени.
static func next_rev() -> int:
	_rev_next = maxi(_rev_next + 1, Time.get_ticks_usec())
	return _rev_next


func band() -> float:
	return BAND_CELLS * cell


func _ready() -> void:
	set_meta(&"_edit_lock_", true)
	var o := TerraOrigin.current
	if o != null and not o.shifted.is_connected(_on_shift):
		o.shifted.connect(_on_shift)
	_place()
	_attach()
	set_process(true)


## Мир рельефа, к которому кусок подключён (сигнал правки тайлов, дыры). Кусок, загруженный со сценой, готов раньше
## рельефа-родителя (у того ещё нет мира) — подключение повторяется в _process, пока мир не появится, и заново, если
## рельеф открыл другой мир.
var _attached: TerraWorld = null


func _attach() -> bool:
	var w := _world()
	if w == _attached:
		return w != null
	_detach()
	if w == null:
		return false
	_attached = w
	if not w.tile_changed.is_connected(_on_tile):
		w.tile_changed.connect(_on_tile)
	seen = TerraVolumeEdit.tile_heights(w, self)
	var o := TerraOrigin.current
	if o != null and not o.shifted.is_connected(_on_shift):
		o.shifted.connect(_on_shift)
	_place()
	_dirty = true
	_resync = true                # тайлы клетки = верх объёма (после загрузки)
	return true


func _detach() -> void:
	_holes_key = []
	if _attached != null and is_instance_valid(_attached):
		_attached.set_holes(get_instance_id(), {})
		if _attached.tile_changed.is_connected(_on_tile):
			_attached.tile_changed.disconnect(_on_tile)
	_attached = null


func _exit_tree() -> void:
	_detach()
	var o := TerraOrigin.current
	if o != null and o.shifted.is_connected(_on_shift):
		o.shifted.disconnect(_on_shift)


var _dirty := false
var _body_ids := {}               ## номера блоков сетки, чью коллизию пересобрать в _process (в игре)
var _block_cs := {}               ## номер блока → CollisionShape3D (23.12: коллизия по блокам сетки — после правки
                                  ## пересобираются формы изменившихся блоков, а не весь кусок: было ≈ 100 мс на кусок)


## Пересобрать сетку в начале следующего кадра.
func request_rebuild() -> void:
	_dirty = true
	set_process(true)


## Тайл уровня 0 под куском изменён не объёмом (кисть рельефа, область, отмена) — в конце кадра TerraVolumeEdit.absorb
## переносит разницу высот в плотность (или возвращает тайлы к верху объёма — см. TerraVolumeEdit.tile_mode).
func _on_tile(t: TerraTile) -> void:
	if TerraVolumeEdit.writing or t.level != 0 or seen.is_empty():
		return
	var w := _world()
	var ts := w.tile_size(0)
	var r := Rect2(t.coord.x * ts, t.coord.y * ts, ts, ts)
	if not r.intersects(Rect2(corner.x, corner.z, cells.x * cell, cells.z * cell)):
		return
	_tiles_moved = true
	set_process(true)


func _process(_d: float) -> void:
	if not _attach():
		return                       # мира ещё нет — ждать
	if is_legacy():
		TerraVolumeEdit.convert_all(terrain())      # все куски старого вида разом (и их полосы перекрытия — сверить)
	if _tiles_moved:
		var t := terrain()
		if t != null:
			TerraVolumeEdit.absorb(t)
		_tiles_moved = false
	if _dirty:
		_dirty = false
		if not density.is_empty():
			rebuild()
	if not _body_ids.is_empty():
		_update_body()
	set_process(false)


func _on_shift(_d: Vector3) -> void:
	_place()


## Положение узла: угол в локальных координатах сцены (узел рельефа не сдвигается вместе с началом).
func _place() -> void:
	var o := TerraOrigin.current
	position = corner - (Vector3(o.origin_x, o.origin_y, o.origin_z) if o != null else Vector3.ZERO)


func terrain() -> Node:
	var p := get_parent()
	while p != null and not p.has_method(&"areas"):
		p = p.get_parent()
	return p


func _world() -> TerraWorld:
	var t := terrain()
	return t.world if t != null else null


func box() -> AABB:
	return AABB(corner, Vector3(cells) * cell)


static func core() -> Object:
	return ClassDB.instantiate(&"TerraCore") if ClassDB.class_exists(&"TerraCore") else null


## Номер узла угла куска в мировой решётке шага cell (x, y, z).
func node0() -> Vector3i:
	return Vector3i(roundi(corner.x / cell), roundi(corner.y / cell), roundi(corner.z / cell))


## Кусок старого вида (основа + история правок: сцены и volume.bin до V4) → готовая плотность.
func is_legacy() -> bool:
	return density.is_empty() and not base.is_empty() and base.size() == (cells.x + 1) * (cells.z + 1)


func convert_legacy() -> bool:
	if not is_legacy():
		return false
	var me: Array[TerraVoxelPiece] = [self]
	convert_batch(me)
	return not density.is_empty()


## Куски старого вида → готовая плотность: история правок каждого применяется последний раз (ядро — в потоках; у
## кусков пользователя — по 70–135 правок на кусок, секунды), дальше её нет. Объём рельефа после этого помечается
## несохранённым (в папку мира уйдёт уже плотность). Сверку полос и сетку делает вызывающий (build_batch).
static func convert_batch(ps: Array[TerraVoxelPiece]) -> void:
	var todo: Array[TerraVoxelPiece] = []
	for p in ps:
		if p.is_legacy():
			todo.append(p)
	if todo.is_empty() or core() == null:
		return
	var n := todo.size()
	var qs := []
	var rs := []
	rs.resize(n)
	for p in todo:
		var use := []
		for o in p.ops:
			use.append(o)
		var q := p._grid()
		q["heights"] = p.base
		q["ops"] = use
		q["min_lip"] = TerraVolumeEdit.MIN_LIP_CELLS * p.cell
		q["band"] = p.band()
		q["return_density"] = true
		q["no_mesh"] = true
		qs.append(q)
	var job := func(i: int) -> void:
		var c := core()
		rs[i] = c.call("voxel_build", qs[i])
	_run(job, n)
	var c0 := core()
	for i in n:
		var p := todo[i]
		var d: PackedFloat32Array = (rs[i] as Dictionary).get("density", PackedFloat32Array()) if rs[i] != null else PackedFloat32Array()
		if d.is_empty():
			continue
		p.density = d
		p.rev = next_rev()
		p.base = PackedFloat32Array()
		var none: Array[Dictionary] = []
		p.ops = none
		p.columns = c0.call("voxel_columns", p.density, p.cells, p.cell, p.corner.y)
		p._sm = {}
		# запас по высоте — как у новых кусков (у старых был 2 ячейки: полоса плотности упиралась в край решётки)
		p._grow_to_margin()
		p._dirty = true
		var t := p.terrain()
		if t != null:
			TerraVolumeEdit.mark_changed(t)


## Решётка по высоте: от низа самого глубокого воздуха и до верха самого высокого грунта — запас TerraVolumeEdit.
## MARGIN_CELLS ячеек (больше полосы плотности: крайние слои решётки — всегда ±band).
func _grow_to_margin() -> void:
	if columns.is_empty():
		return
	var r := surface_range()
	if r.x == INF or r.y == -INF:
		return
	ensure_y(r.x - TerraVolumeEdit.MARGIN_CELLS * cell, r.y + TerraVolumeEdit.MARGIN_CELLS * cell)


## Низ самого глубокого воздуха и верх самого высокого грунта куска (мировые м; столбцы, залитые до верха решётки,
## не считаются — top_range). Считается раз на состояние столбцов.
func surface_range() -> Vector2:
	if _sm.has("sr"):
		return _sm["sr"]
	var tr := top_range()
	var lo := tr.x
	var fl: PackedFloat32Array = columns.get("floor", PackedFloat32Array())
	for v in fl:
		if not is_nan(v):
			lo = minf(lo, v)
	var r := Vector2(lo, tr.y)
	if not columns.is_empty():
		_sm["sr"] = r
	return r


## Лишние слои решётки сверху и снизу — убрать (целыми блоками сетки; остаётся запас MARGIN_CELLS, как у нового
## куска). Решётка только растёт: под шар объёмного сглаживания, под мазок «Поднять», а до 23.12 — и без нужды (см.
## top_range); лишние слои — это память и время каждой правки. Вызывается при загрузке мира, затем нужна сборка
## (build_batch). Плотность по сути та же — номер содержимого rev прежний. min_layers — меньше этого не убирать.
## → true, если решётка стала меньше.
func trim_y(min_layers := BLOCK) -> bool:
	if density.is_empty() or columns.is_empty():
		return false
	var sr := surface_range()
	if sr.x == INF or sr.y == -INF:
		return false
	var m := TerraVolumeEdit.MARGIN_CELLS * cell
	var keep_lo := floori((sr.x - m - corner.y) / cell + 1e-4)     # нижний нужный узел
	var keep_hi := ceili((sr.y + m - corner.y) / cell - 1e-4)      # верхний нужный узел
	var cut_lo := (maxi(0, keep_lo) / BLOCK) * BLOCK
	var cut_hi := (maxi(0, cells.y - keep_hi) / BLOCK) * BLOCK
	if cut_lo + cut_hi < maxi(min_layers, 1) or cells.y - cut_lo - cut_hi < BLOCK:
		return false
	var layer := (cells.x + 1) * (cells.z + 1)
	if density.size() != layer * (cells.y + 1):
		return false
	density = density.slice(cut_lo * layer, (cells.y + 1 - cut_hi) * layer)
	cells = Vector3i(cells.x, cells.y - cut_lo - cut_hi, cells.z)
	corner = corner + Vector3(0.0, cut_lo * cell, 0.0)
	_mesh_all = true              # номера блоков сменились — сетка целиком (прежние блоки убирает mesh_batch)
	_mesh_ids = {}
	_col_all = true
	_dirty = true
	return true


## Самый низкий и самый высокий верх столбцов (мировые м) — по столбцам, у которых верх внутри решётки. Столбец,
## залитый грунтом до верхнего слоя решётки (его настоящий верх выше неё: в полосе за краем клетки рядом круче
## обрыв или выброс высоты в тайлах), не считается: решётка его всё равно не вмещает, а с ним она росла бы на блок
## при каждой правке «вверх» (23.12: такой столбец есть в кусках пользователя — 6 столбцов в полосе куска
## (−12, −2); мазок «Поднять» рядом растил решётку на 8 м за кадр). Нет таких столбцов — (INF, −INF).
func top_range() -> Vector2:
	if _sm.has("tr"):
		return _sm["tr"]
	var top: PackedFloat32Array = columns.get("top", PackedFloat32Array())
	# верх решётки — тот, при котором считаны столбцы (решётка могла вырасти после них)
	var lim := float(columns.get("ltop", corner.y + cells.y * cell)) - 0.5 * cell
	var lo := INF
	var hi := -INF
	for v in top:
		if not is_nan(v) and v < lim:
			lo = minf(lo, v)
			hi = maxf(hi, v)
	var r := Vector2(lo, hi)
	if not top.is_empty():
		_sm["tr"] = r
	return r


## Блоков сетки по осям.
func block_n() -> Vector3i:
	return Vector3i(maxi(1, ceili(float(cells.x) / BLOCK)), maxi(1, ceili(float(cells.y) / BLOCK)), maxi(1, ceili(float(cells.z) / BLOCK)))


## Узлы lo…hi изменились — столбцы в этой рамке пересчитать, блоки сетки пересобрать при следующей сборке: ids —
## номера блоков от ядра (dirty_blocks: блоки, где узлы на самом деле менялись); без них — все блоки у рамки ± узел.
func _touch(lo: Vector3i, hi: Vector3i, ids := PackedInt32Array(), by_ids := false) -> void:
	if lo.x > hi.x:
		return
	if _col_lo.x > _col_hi.x:
		_col_lo = Vector2i(lo.x, lo.z)
		_col_hi = Vector2i(hi.x, hi.z)
	else:
		_col_lo = Vector2i(mini(_col_lo.x, lo.x), mini(_col_lo.y, lo.z))
		_col_hi = Vector2i(maxi(_col_hi.x, hi.x), maxi(_col_hi.y, hi.z))
	if by_ids:
		for id in ids:
			_mesh_ids[id] = true
		return
	var nb := block_n()
	# ± 2 узла: вершина сетки считается по градиентам плотности в узлах своей ячейки (ядро 0.69)
	var b0 := Vector3i(mini(nb.x - 1, maxi(0, lo.x - 2) / BLOCK), mini(nb.y - 1, maxi(0, lo.y - 2) / BLOCK), mini(nb.z - 1, maxi(0, lo.z - 2) / BLOCK))
	var b1 := Vector3i(mini(nb.x - 1, mini(cells.x, hi.x + 2) / BLOCK), mini(nb.y - 1, mini(cells.y, hi.y + 2) / BLOCK),
		mini(nb.z - 1, mini(cells.z, hi.z + 2) / BLOCK))
	for bj in range(b0.y, b1.y + 1):
		for bk in range(b0.z, b1.z + 1):
			for bi in range(b0.x, b1.x + 1):
				_mesh_ids[(bj * nb.z + bk) * nb.x + bi] = true


## Решётка должна покрывать высоты lo…hi (мировые м): недостающие слои добавляются снизу и сверху (столбцы
## продолжаются до полосы ±band — ядро voxel_grow). Плотность по сути не меняется (rev прежний). Целыми блоками
## сетки (8 м): вниз — чтобы блоки остались на своих высотах (сдвигаются только их номера), вверх — чтобы рост был
## редким (замер 22.12: при росте по слою на кадр мазка «Поднять» половина кадра уходила на него).
func ensure_y(lo: float, hi: float) -> void:
	var add_lo := maxi(0, ceili((corner.y - lo) / cell - 1e-4))
	var add_hi := maxi(0, ceili((hi - (corner.y + cells.y * cell)) / cell - 1e-4))
	if add_lo == 0 and add_hi == 0:
		return
	add_lo = ceili(float(add_lo) / BLOCK) * BLOCK
	add_hi = ceili(float(add_hi) / BLOCK) * BLOCK      # и вверх — с запасом: кисть «Поднять» растит верх каждый кадр
	if not density.is_empty():
		var c := core()
		if c == null:
			return
		var d: PackedFloat32Array = c.call("voxel_grow", density, cells, add_lo, add_hi, cell, band())
		if d.is_empty():
			return
		density = d
	var old_ny := cells.y
	cells = Vector3i(cells.x, cells.y + add_lo + add_hi, cells.z)
	if add_lo > 0:
		corner = corner - Vector3(0.0, add_lo * cell, 0.0)
		# блоки сетки: слой блока по высоте — на add_lo / BLOCK больше
		var per := maxi(1, ceili(float(cells.x) / BLOCK)) * maxi(1, ceili(float(cells.z) / BLOCK))
		var moved := {}
		var moved_mi := {}
		for id: int in _blocks:
			var b: Array = _blocks[id]
			b[0] = id + (add_lo / BLOCK) * per
			moved[b[0]] = b
		for id: int in _block_mi:
			moved_mi[id + (add_lo / BLOCK) * per] = _block_mi[id]
		_blocks = moved
		_block_mi = moved_mi
		var moved_ids := {}
		for id: int in _mesh_ids:
			moved_ids[id + (add_lo / BLOCK) * per] = true
		_mesh_ids = moved_ids
		var moved_cs := {}
		for id: int in _block_cs:
			moved_cs[id + (add_lo / BLOCK) * per] = _block_cs[id]
		_block_cs = moved_cs
		var moved_b := {}
		for id: int in _body_ids:
			moved_b[id + (add_lo / BLOCK) * per] = true
		_body_ids = moved_b
	# у прежнего края решётки последний блок сетки был неполным — слои у этого края пересобрать
	if add_lo > 0:
		_touch(Vector3i(0, add_lo - 1, 0), Vector3i(cells.x, add_lo + 1, cells.z))
	if add_hi > 0:
		_touch(Vector3i(0, add_lo + old_ny - 1, 0), Vector3i(cells.x, add_lo + old_ny + 1, cells.z))
	_dirty = true
	set_process(true)


## Параметры решётки для ядра.
func _grid() -> Dictionary:
	return {"nx": cells.x, "ny": cells.y, "nz": cells.z, "cell": cell, "origin": corner}


## Сборка нескольких кусков разом (одна правка задевает соседние клетки — у шара 20 м их 4–6):
##  1) ядро применяет ждущие правки (pending) к готовой плотности — куски независимы, каждый в своём потоке;
##  2) полоса перекрытия каждого куска — из ядра соседа (voxel_sync): операции, которые смотрят на соседние узлы
##     (сглаживание, чистка козырьков), у края решётки дают немного разное — без сверки вдоль границы клетки
##     оставалась тонкая ступенька; full — куски, только что созданные: им от соседей вся общая область;
##  3) сетка — снова в потоках; 4) сетка, столбцы, дыры рельефа — в главном потоке.
## by_chunk — все куски рельефа по клеткам (соседи). Кусок без ждущих правок получает только сверку и сетку.
## do_mesh = false — без шагов 3–4 (сетку потом строит mesh_batch).
static func build_batch(ps: Array[TerraVoxelPiece], by_chunk: Dictionary = {}, full: Array = [], do_mesh := true) -> void:
	if ps.is_empty():
		return
	var t0 := Time.get_ticks_usec()
	var n := ps.size()
	var qs := []
	var rs := []
	rs.resize(n)
	for p in ps:
		if p.pending.is_empty() or p.density.is_empty():
			qs.append({})
		else:
			var q := p._grid()
			q["density"] = p.density
			q["ops"] = p.pending
			q["min_lip"] = TerraVolumeEdit.MIN_LIP_CELLS * p.cell
			q["band"] = p.band()
			q["no_mesh"] = true
			q["block"] = BLOCK             # для dirty_blocks — блоки, где правка изменила узлы
			q["return_density"] = true
			qs.append(q)
	var job := func(i: int) -> void:
		var q: Dictionary = qs[i]
		if not q.is_empty():
			var c := core()             # свой объект ядра у потока
			rs[i] = c.call("voxel_build", q)
	_run(job, n)
	var t1 := Time.get_ticks_usec()
	prof = {"ops": (t1 - t0) / 1000.0, "sync": 0.0, "mesh": 0.0, "finish": 0.0, "pieces": n}
	var chg := {}                  # кусок → [lo, hi] узлов, изменённых правкой этой сборки
	for i in n:
		var p := ps[i]
		if rs[i] != null:
			var r: Dictionary = rs[i]
			var d: PackedFloat32Array = r.get("density", PackedFloat32Array())
			var lo: Vector3i = r.get("lo", Vector3i(1, 1, 1))
			var hi: Vector3i = r.get("hi", Vector3i(0, 0, 0))
			if not d.is_empty() and lo.x <= hi.x:       # правка мимо куска — плотность и её номер прежние
				p.density = d
				p.rev = next_rev()
				p._touch(lo, hi, r.get("dirty_blocks", PackedInt32Array()), r.has("dirty_blocks"))
				chg[p] = [lo, hi]
		p.pending = []
	# полоса — из ядра соседа
	var c0 := core()
	if c0 != null and not by_chunk.is_empty():
		for p in ps:
			if p.density.is_empty():
				continue
			var all := full.has(p)
			for dz in [-1, 0, 1]:
				for dx in [-1, 0, 1]:
					if dx == 0 and dz == 0:
						continue
					var q: TerraVoxelPiece = by_chunk.get(p.chunk + Vector2i(dx, dz))
					if q == null or q == p or q.density.is_empty() or not is_equal_approx(q.cell, p.cell):
						continue
					var qn := q.node0()
					var lo := Vector2i(qn.x + q.apron, qn.z + q.apron)
					var hi := Vector2i(qn.x + q.cells.x - q.apron, qn.z + q.cells.z - q.apron)
					if all:
						lo = Vector2i(qn.x, qn.z)
						hi = Vector2i(qn.x + q.cells.x + 1, qn.z + q.cells.z + 1)
					else:
						# ядро соседа уже в полосе этого куска — кроме столбцов, которые в этой сборке изменила
						# правка соседа или правка самого куска: сверяются только они
						var u_lo := Vector2i(1 << 30, 1 << 30)
						var u_hi := Vector2i(-(1 << 30), -(1 << 30))
						for e in [[q, qn], [p, p.node0()]]:
							if chg.has(e[0]):
								var cl: Vector3i = chg[e[0]][0]
								var ch: Vector3i = chg[e[0]][1]
								var en: Vector3i = e[1]
								u_lo = Vector2i(mini(u_lo.x, en.x + cl.x), mini(u_lo.y, en.z + cl.z))
								u_hi = Vector2i(maxi(u_hi.x, en.x + ch.x + 1), maxi(u_hi.y, en.z + ch.z + 1))
						lo = Vector2i(maxi(lo.x, u_lo.x), maxi(lo.y, u_lo.y))
						hi = Vector2i(mini(hi.x, u_hi.x), mini(hi.y, u_hi.y))
						if lo.x >= hi.x or lo.y >= hi.y:
							continue
					var sr: Dictionary = c0.call("voxel_sync", {"dst": p.density, "dst_node": p.node0(), "dst_cells": p.cells,
						"src": q.density, "src_node": qn, "src_cells": q.cells, "lo": lo, "hi": hi, "band": p.band()})
					if int(sr.get("changed", 0)) > 0:
						p.density = sr["density"]
						p.rev = next_rev()
						p._touch(sr["lo"], sr["hi"])
	prof["sync"] = (Time.get_ticks_usec() - t1) / 1000.0
	var spent := (Time.get_ticks_usec() - t0) / 1000.0 / n
	for p in ps:
		p.build_ms = spent
	if do_mesh:
		mesh_batch(ps)


## Сетка кусков по их готовой плотности: блоки, чьи узлы изменились (ядро — в потоках), склейка блоков в одну сетку;
## затем столбцы, дыры рельефа, сетка в движок — в главном потоке. Кусок, у которого с прошлой сборки ничего не
## изменилось, сетку не трогает.
static func mesh_batch(ps: Array[TerraVoxelPiece]) -> void:
	if ps.is_empty():
		return
	var t0 := Time.get_ticks_usec()
	var n := ps.size()
	var ms := []
	ms.resize(n)
	var mjob := func(i: int) -> void:
		var p: TerraVoxelPiece = ps[i]
		if p.density.is_empty():
			return
		if not p._mesh_all and p._mesh_ids.is_empty():
			ms[i] = []                   # сетка прежняя
			return
		var q := p._grid()
		q["density"] = p.density
		q["ops"] = []
		q["min_lip"] = 0.0
		q["block"] = BLOCK
		if p._mesh_all:
			q["block_all"] = true
		else:
			q["dirty_ids"] = PackedInt32Array(p._mesh_ids.keys())
		var c := core()
		var r: Dictionary = c.call("voxel_build", q)
		var ids := []
		if p._mesh_all:
			ids = p._blocks.keys()       # прежние блоки — убрать, если их больше нет
			p._blocks = {}
		# вершины блока — от (corner.x, 0, corner.z): по высоте мировые (рост решётки вниз их не меняет)
		var to_local := Transform3D(Basis.IDENTITY, Vector3(-p.corner.x, 0.0, -p.corner.z))
		for b: Array in r.get("blocks", []):
			if not ids.has(b[0]):
				ids.append(b[0])
			if (b[3] as PackedInt32Array).is_empty():
				p._blocks.erase(b[0])
			else:
				b[1] = to_local * (b[1] as PackedVector3Array)
				p._blocks[b[0]] = b
		ms[i] = ids
	_run(mjob, n)
	var t1 := Time.get_ticks_usec()
	var spent := (t1 - t0) / 1000.0 / n
	for i in n:
		if ms[i] != null:
			ps[i]._mesh_all = false
			ps[i]._mesh_ids = {}
			ps[i]._finish(ms[i], ps[i].build_ms + spent)
	prof["mesh"] = (t1 - t0) / 1000.0
	prof["finish"] = (Time.get_ticks_usec() - t1) / 1000.0


## Задачи 0…n−1 — в потоках (по числу ядер), одна доля — в вызывающем.
static func _run(job: Callable, n: int) -> void:
	var nthr := mini(n, maxi(1, OS.get_processor_count()))
	if not threads:
		nthr = 1
	var ths: Array[Thread] = []
	for ti in range(1, nthr):
		var th := Thread.new()
		th.start(func() -> void:
			for i in range(ti, n, nthr):
				job.call(i))
		ths.append(th)
	for i in range(0, n, nthr):
		job.call(i)
	for th in ths:
		th.wait_to_finish()


## Применить правки ядра к этому куску сейчас (с соседями — сверка полосы).
func apply_ops(new_ops: Array) -> void:
	pending.append_array(new_ops)
	rebuild()


func rebuild() -> void:
	var t := terrain()
	var me: Array[TerraVoxelPiece] = [self]
	build_batch(me, TerraVolumeEdit.by_chunk(t) if t != null else {})


## Конец сборки (главный поток): столбцы, дыры рельефа, тайлы; changed — номера блоков сетки, которые изменились
## (их сетки уходят в движок; пусто — сетка прежняя).
func _finish(changed: Array, spent_ms := 0.0) -> void:
	var t0 := Time.get_ticks_usec()
	if density.is_empty():
		return
	# столбцы: целиком — у нового куска и после возврата состояния, иначе — только там, где менялась плотность
	var c := core()
	if c != null and (_col_all or columns.is_empty()):
		columns = c.call("voxel_columns", density, cells, cell, corner.y)
	elif c != null and _col_lo.x <= _col_hi.x:
		columns = c.call("voxel_columns", density, cells, cell, corner.y, columns, _col_lo, _col_hi)
	_col_all = false
	_col_lo = Vector2i(1, 1)
	_col_hi = Vector2i(0, 0)
	_sm = {}
	_dirty = false
	if _resync:
		_resync = false
		_sync_tiles()
	_update_holes()
	for id: int in changed:
		var mi: MeshInstance3D = _block_mi.get(id)
		if not _blocks.has(id):
			if mi != null:
				remove_child(mi)
				mi.queue_free()
				_block_mi.erase(id)
			continue
		var b: Array = _blocks[id]
		if mi == null:
			mi = MeshInstance3D.new()
			add_child(mi, false, Node.INTERNAL_MODE_FRONT)
			_block_mi[id] = mi
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = b[1]
		arr[Mesh.ARRAY_NORMAL] = b[2]
		arr[Mesh.ARRAY_INDEX] = b[3]
		var m := ArrayMesh.new()
		m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		m.surface_set_material(0, material())
		mi.mesh = m
	_place_blocks()
	if not changed.is_empty():
		tri_count = 0
		for b: Array in _blocks.values():
			tri_count += (b[3] as PackedInt32Array).size() / 3
		if not Engine.is_editor_hint():
			# коллизия (в игре) — раз за кадр, в _process: отбор граней и форма — десятки мс на кусок, а правок за кадр
			# бывает несколько
			for id: int in changed:
				_body_ids[id] = true
			set_process(true)
	last_ms = (Time.get_ticks_usec() - t0) / 1000.0 + spent_ms


## Блоки сетки на месте: вершины блока — от (corner.x, 0, corner.z), узел куска стоит в его углу. Что рисовать —
## ядро клетки + EDGE ячеек за край (перекрытие с соседом — без щели на границе клетки); остальное (полоса, грани,
## замыкающие решётку) отбрасывает шейдер.
var _placed := []


func _place_blocks() -> void:
	var key := [corner.y, cells.y, _block_mi.size()]
	if key == _placed and not _block_mi.is_empty():
		var fresh := false
		for mi: MeshInstance3D in _block_mi.values():
			if not mi.has_meta(&"placed"):
				fresh = true
				break
		if not fresh:
			return
	_placed = key
	var lo := (maxf(apron, 1) - EDGE) * cell
	var clip_lo := Vector3(lo, corner.y + cell, lo)
	var clip_hi := Vector3((cells.x - maxf(apron, 1) + EDGE) * cell, corner.y + (cells.y - 1) * cell,
		(cells.z - maxf(apron, 1) + EDGE) * cell)
	if body != null:
		body.position = Vector3(0.0, -corner.y, 0.0)
	for mi: MeshInstance3D in _block_mi.values():
		mi.position = Vector3(0.0, -corner.y, 0.0)
		mi.set_instance_shader_parameter(&"clip_lo", clip_lo)
		mi.set_instance_shader_parameter(&"clip_hi", clip_hi)
		mi.set_meta(&"placed", true)


## Высоты тайлов в ядре куска — к верху объёма (после загрузки, отмены).
func _sync_tiles() -> void:
	var w := _world()
	if w == null or columns.is_empty():
		return
	if TerraVolumeEdit._tiles_to_top(w, self, {}, true):
		TerraVolumeEdit.flush_parents(w)
		var t := terrain()
		if t != null:
			TerraVolumeEdit.reseen(t, box())
	elif seen.is_empty():
		seen = TerraVolumeEdit.tile_heights(w, self)


## Маски поверхности куска (ядро voxel_surface_mask), по столбцам-узлам; считаются раз на состояние столбцов.
##  detail = false — «полости»: столбцы, под верхом которых воздух;
##  detail = true  — «чего нет в тайлах»: полости и столбцы, чей верх между отсчётами тайлов уходит от их билинейной
##                   поверхности больше чем на 0.25 м (отвесная стенка, уступ; при sub = 1 — перепад верха между
##                   соседними узлами больше 3 ячеек). sub — узлов решётки на шаг отсчётов тайла.
## → {vol: байты 0/1, mask: вес 0…1 (0 ближе 2 узлов к такому столбцу, 1 дальше 6), count: таких столбцов в ядре}.
var _sm := {}


func _surface_mask(sub: int, detail: bool) -> Dictionary:
	var key := ("d%d" % sub) if detail else "g"
	if _sm.has(key):
		return _sm[key]
	var c := core()
	var top: PackedFloat32Array = columns.get("top", PackedFloat32Array())
	var gap: PackedByteArray = columns.get("gap", PackedByteArray())
	if c == null or top.is_empty() or top.size() != (cells.x + 1) * (cells.z + 1) or gap.size() != top.size():
		return {}
	var n0 := node0()
	var tol := -1.0
	if detail:
		tol = 0.25 if sub > 1 else 3.0 * cell
	var s1 := maxi(sub, 1)
	var first := Vector2i(posmod(-n0.x, s1), posmod(-n0.z, s1))
	var r: Dictionary = c.call("voxel_surface_mask", top, gap, cells.x + 1, cells.z + 1, s1, first, tol, 2.0, 6.0,
		Vector2i(apron, apron), Vector2i(cells.x - apron, cells.z - apron))
	_sm[key] = r
	return r


## Отсчёты тайлов, у которых верх объёма между ними уходит от билинейной поверхности тайлов больше чем на tol
## (ядро voxel_top_dev, voxel_tile_lock): отсчёт отмечен, если такой столбец есть в одном из четырёх его квадратов
## отсчётов. Что под верхом (полость), не важно — над тоннелем верх земли такой же рельеф, как рядом.
##  → {tl: байты tn.x × tn.y (1 — отмечен), tn, g0: номер первого отсчёта в мире (уровень 0), count: отмеченных,
##     mask: по узлам 0…1 (0 у отмеченных отсчётов, 1 — где все отсчёты вокруг чистые, между ними билинейно),
##     inv: 1 − mask} или {}.
func _tile_dev(sub: int, tol: float, key: String) -> Dictionary:
	if _sm.has(key):
		return _sm[key]
	var c := core()
	var top: PackedFloat32Array = columns.get("top", PackedFloat32Array())
	if c == null or top.is_empty() or top.size() != (cells.x + 1) * (cells.z + 1):
		return {}
	var n0 := node0()
	var s1 := maxi(sub, 1)
	var first := Vector2i(posmod(-n0.x, s1), posmod(-n0.z, s1))
	var dev: PackedByteArray = c.call("voxel_top_dev", top, cells.x + 1, cells.z + 1, s1, first, tol)
	var l: Dictionary = c.call("voxel_tile_lock", dev, cells.x + 1, cells.z + 1, s1, first)
	if l.is_empty():
		return {}
	l["g0"] = Vector2i((n0.x + first.x) / s1, (n0.z + first.y) / s1)
	_sm[key] = l
	return l


## Вес 0…1 для кистей, которые считают сток по карте высот (эрозия, реки, хребты): карта высот не знает, что под ней
## пусто. 23.12: над полостью с толстой крышей (от ROOF_OK м) это обычная земля — вес 1 (раньше над любой полостью
## было 0: над тоннелем эрозия не действовала совсем). 0 — где крыша тоньше ROOF_OK и ближе 1 м к такому месту
## (дальше 3 м — 1; ДОПУЩЕНИЕ: те же 1…3 м, что были у края полости), и у отвесных стенок верха — кромка ямы, вход в
## тоннель (отсчёты tile_lock: по ту сторону стенки другая высота, сток через неё — не рельеф).
const ROOF_OK := 3.0


func plain_mask(sub := 1) -> PackedFloat32Array:
	var key := "pm%d" % sub
	if _sm.has(key):
		return _sm[key]["mask"]
	var c := core()
	var top: PackedFloat32Array = columns.get("top", PackedFloat32Array())
	var gap: PackedByteArray = columns.get("gap", PackedByteArray())
	var cl: PackedFloat32Array = columns.get("ceil", PackedFloat32Array())
	var n := (cells.x + 1) * (cells.z + 1)
	if c == null or top.size() != n or gap.size() != n or cl.size() != n:
		return _surface_mask(1, false).get("mask", PackedFloat32Array())
	var thin := PackedByteArray()
	thin.resize(n)
	for i in n:
		if gap[i] != 0 and not (top[i] - cl[i] >= ROOF_OK):      # NaN у потолка — считать тонкой
			thin[i] = 1
	var r: Dictionary = c.call("voxel_surface_mask", top, thin, cells.x + 1, cells.z + 1, 1, Vector2i.ZERO, -1.0, 2.0, 6.0,
		Vector2i(apron, apron), Vector2i(cells.x - apron, cells.z - apron))
	var m: PackedFloat32Array = r.get("mask", PackedFloat32Array())
	if m.size() != n:
		return _surface_mask(1, false).get("mask", PackedFloat32Array())
	var lk: PackedFloat32Array = tile_lock(sub).get("mask", PackedFloat32Array())
	if lk.size() == n:
		for i in n:
			m[i] = minf(m[i], lk[i])
	_sm[key] = {"mask": m}
	return m


## Отсчёты тайлов, которые кисть «Сгладить» не меняет: между таким отсчётом и соседним верх объёма — отвесная
## стенка или уступ (уходит от билинейной поверхности тайлов больше чем на 0.25 м; при sub = 1 — перепад между
## соседними узлами больше 3 ячеек). По ту сторону стенки высота другая: среднее 3×3 через неё тянуло бы дно ямы
## вверх, а край вниз — это не сглаживание. Открытый отсчёт стенкой от своих восьми соседей не отделён (по
## определению), поэтому закрытые соседи входят в его среднее как есть. У стенки работает объёмное сглаживание.
## → см. _tile_dev (tl, tn, g0, count, mask).
func tile_lock(sub: int) -> Dictionary:
	return _tile_dev(sub, 0.25 if sub > 1 else 3.0 * cell, "l%d" % sub)


## Вес 0…1 разницы высот от «Сгладить» по узлам: 0 у закрытых отсчётов (tile_lock), 1 — где все отсчёты вокруг открыты.
func detail_mask(sub: int) -> PackedFloat32Array:
	return tile_lock(sub).get("mask", PackedFloat32Array())


## Где объёмному сглаживанию из мазка «Сгладить» по земле есть что делать: верх объёма между отсчётами тайлов
## отличается от их билинейной поверхности больше чем на 3 см — мелкий рельеф, которого в тайлах нет (следы фигуры,
## ступеньки, стенки); счёт тайлов (шаг отсчётов) его не видит. 3 см — ДОПУЩЕНИЕ: на порядок больше ошибки записи
## плотности, меньше видимой ступеньки. → см. _tile_dev (count — отмеченных отсчётов, inv — вес по узлам: 1 у
## отмеченных отсчётов, 0 — где все отсчёты вокруг чистые).
func rough(sub: int) -> Dictionary:
	return _tile_dev(sub, 0.03 if sub > 1 else 3.0 * cell, "r%d" % sub)


## Сколько столбцов ядра нельзя передать высотами тайлов: под верхом воздух (полость, нависание) или отвесная
## стенка, уступ (тайл нарисовал бы её уклоном в целый шаг отсчётов — «пила» по краю).
func volume_columns(sub: int) -> int:
	return int(_surface_mask(sub, true).get("count", 0))


## Грани для коллизии — те же, что рисует кусок: ядро + EDGE ячеек за его край; грани в крайней ячейке решётки
## (там она замыкается) не берутся.
## Коллизия (в игре): тело куска, форма на блок сетки; пересобираются формы блоков из _body_ids. Грани — те, что
## рисуются: без полосы перекрытия дальше EDGE ячеек и без граней, замыкающих решётку снизу и сверху. Вершины блоков —
## от (corner.x, 0, corner.z), по высоте мировые: тело стоит на −corner.y от узла куска.
func _update_body() -> void:
	var ids := _body_ids
	_body_ids = {}
	if Engine.is_editor_hint():
		return           # в редакторе коллизия не нужна (луч кисти — по плотности)
	if body == null:
		body = StaticBody3D.new()
		add_child(body, false, Node.INTERNAL_MODE_FRONT)
	body.position = Vector3(0.0, -corner.y, 0.0)
	var lo := (maxf(apron, 1) - EDGE) * cell
	var hx := (cells.x - maxf(apron, 1) + EDGE) * cell
	var hz := (cells.z - maxf(apron, 1) + EDGE) * cell
	var y0 := corner.y + cell
	var y1 := corner.y + (cells.y - 1) * cell
	for id: int in ids:
		var cs: CollisionShape3D = _block_cs.get(id)
		var faces := PackedVector3Array()
		if _blocks.has(id):
			var pos: PackedVector3Array = _blocks[id][1]
			var idx: PackedInt32Array = _blocks[id][3]
			faces.resize(idx.size())
			var n := 0
			for f in range(0, idx.size(), 3):
				var a := pos[idx[f]]
				var b := pos[idx[f + 1]]
				var d := pos[idx[f + 2]]
				var c := (a + b + d) / 3.0
				if c.x < lo or c.z < lo or c.y < y0 or c.y > y1 or c.x >= hx or c.z >= hz:
					continue
				faces[n] = a
				faces[n + 1] = b
				faces[n + 2] = d
				n += 3
			faces.resize(n)
		if faces.is_empty():
			if cs != null:
				body.remove_child(cs)
				cs.queue_free()
				_block_cs.erase(id)
			continue
		if cs == null:
			cs = CollisionShape3D.new()
			var sh := ConcavePolygonShape3D.new()
			sh.backface_collision = true
			cs.shape = sh
			body.add_child(cs)
			_block_cs[id] = cs
		(cs.shape as ConcavePolygonShape3D).set_faces(faces)
	if _block_cs.is_empty():
		body.queue_free()
		body = null


## Дыры в тайлах уровня 0: всё ядро клетки (в клетке с объёмом рельеф не рисуется совсем — решение 22.12 05:17).
var _holes_key := []


func _update_holes() -> void:
	var w := _world()
	if w == null:
		return
	var key := [corner.x, corner.z, cells.x, cells.z, apron, w.get_instance_id()]
	if key == _holes_key:
		return                    # вся клетка — дыра: меняется только с положением куска
	_holes_key = key
	var sp := w.spacing
	var sub := roundi(sp / cell)
	var masks := {}
	if sub < 1 or absf(sub * cell - sp) > 1e-4:
		w.set_holes(get_instance_id(), masks)
		return
	var gx0 := roundi(corner.x / sp)
	var gz0 := roundi(corner.z / sp)
	var m := w.n - 1
	for kz in range(0, cells.z / sub + 1):
		for kx in range(0, cells.x / sub + 1):
			var i := kx * sub
			var k := kz * sub
			if i < apron or k < apron or i > cells.x - apron or k > cells.z - apron:
				continue
			var gx := gx0 + kx
			var gz := gz0 + kz
			# отсчёт на краю тайла — у обоих (у всех) соседей
			for tz in [floori(float(gz) / m), floori(float(gz - 1) / m)]:
				for tx in [floori(float(gx) / m), floori(float(gx - 1) / m)]:
					var lx: int = gx - tx * m
					var lz: int = gz - tz * m
					if lx < 0 or lz < 0 or lx > m or lz > m:
						continue
					var tk := TerraWorld.make_key(0, tx, tz)
					if not masks.has(tk):
						var b := PackedByteArray()
						b.resize(w.n * w.n)
						masks[tk] = b
					masks[tk][lz * w.n + lx] = 1
	w.set_holes(get_instance_id(), masks)


## Точка поверхности куска (мировые м) — внутренняя: над ней есть грунт (крыша тоннеля, нависание), то есть она ниже
## верха всех четырёх столбцов вокруг больше чем на 1.5 ячейки. Верх земли и открытые склоны ямы — не внутренние.
func is_inner(wp: Vector3) -> bool:
	var top: PackedFloat32Array = columns.get("top", PackedFloat32Array())
	var sx := cells.x + 1
	if top.size() != sx * (cells.z + 1):
		return false
	var i := clampi(floori((wp.x - corner.x) / cell), 0, cells.x - 1)
	var k := clampi(floori((wp.z - corner.z) / cell), 0, cells.z - 1)
	var lo := INF
	for c: int in [k * sx + i, k * sx + i + 1, (k + 1) * sx + i, (k + 1) * sx + i + 1]:
		if not is_nan(top[c]):
			lo = minf(lo, top[c])
	return lo < INF and wp.y < lo - 1.5 * cell


## Луч по плотности куска (мировые м; точность float32 — у куска это метры от угла): {t, point, normal} или пусто.
func raycast(from: Vector3, dir: Vector3, max_t: float) -> Dictionary:
	var c := core()
	if c == null or density.is_empty():
		return {}
	var r: Dictionary = c.call("voxel_raycast", density, cells, cell, from - corner, dir, max_t)
	if r.is_empty():
		return r
	r["point"] = (r["point"] as Vector3) + corner
	return r


## Состояние куска для отмены и сравнения: решётка, номер плотности и сама плотность (ссылка, без копии). Перед
## записью в историю отмены плотность сжимается (TerraVolumeEdit.pack_states).
func to_state() -> Dictionary:
	return {"chunk": chunk, "corner": corner, "cells": cells, "cell": cell, "apron": apron, "rev": rev, "d": density}


## Сжатая плотность: int16 в полосе ±band, разностью вдоль столбца (ядро voxel_pack), + ZSTD. Без потерь: плотность
## куска всегда лежит на этой сетке int16 (ядро приводит к ней после каждой правки). Замер на кусках пользователя
## (22.12): 91–367 КБ на кусок, 1.6 МБ на 8 (как есть, float32, — 19.6 МБ); сжатие ~19 мс, распаковка ~6 мс на кусок.
static func pack(d: PackedFloat32Array, band_m: float, cs: Vector3i) -> PackedByteArray:
	var c := core()
	if c == null or d.is_empty():
		return PackedByteArray()
	var raw: PackedByteArray = c.call("voxel_pack", d, band_m, (cs.x + 1) * (cs.z + 1), 1)
	return raw.compress(FileAccess.COMPRESSION_ZSTD)


static func unpack(z: PackedByteArray, cs: Vector3i, band_m: float) -> PackedFloat32Array:
	var c := core()
	var nodes := (cs.x + 1) * (cs.y + 1) * (cs.z + 1)
	if c == null or z.is_empty():
		return PackedFloat32Array()
	var raw := z.decompress(nodes * 2, FileAccess.COMPRESSION_ZSTD)
	if raw.size() != nodes * 2:
		return PackedFloat32Array()
	return c.call("voxel_unpack", raw, band_m, (cs.x + 1) * (cs.z + 1), 1)


## Распаковка, когда число слоёв решётки в записи может не совпасть со сжатой плотностью (TerraVolumeEdit.
## _recover_record): → плотность на столько слоёв, сколько в сжатых данных (кратно слою (cs.x + 1)·(cs.z + 1)), или
## пусто. Буфер — на 2 км слоёв сверх записанного.
static func unpack_layers(z: PackedByteArray, cs: Vector3i, band_m: float) -> PackedFloat32Array:
	var c := core()
	var layer := (cs.x + 1) * (cs.z + 1)
	if c == null or z.is_empty() or layer <= 0:
		return PackedFloat32Array()
	var raw := z.decompress(layer * 2 * (cs.y + 1 + 4096), FileAccess.COMPRESSION_ZSTD)
	if raw.is_empty() or raw.size() % (layer * 2) != 0:
		return PackedFloat32Array()
	return c.call("voxel_unpack", raw, band_m, layer, 1)


## Кусок по состоянию ({chunk, corner, cells, cell, apron, rev} и плотность: "d" — как есть или "z" — сжатая).
static func from_state(s: Dictionary) -> TerraVoxelPiece:
	var p := TerraVoxelPiece.new()
	p.chunk = s.get("chunk", Vector2i.ZERO)
	p.apron = s.get("apron", 0)
	p.cell = s["cell"]
	p.cells = s["cells"]
	p.corner = s["corner"]
	p.set_state(s)
	return p


## Вернуть кусок к состоянию s (плотность есть в s). → удалось ли. Сетка — следующей сборкой (вызывающий).
func set_state(s: Dictionary) -> bool:
	var cs: Vector3i = s["cells"]
	var nodes := (cs.x + 1) * (cs.y + 1) * (cs.z + 1)
	var d := PackedFloat32Array()
	if s.has("d"):
		d = s["d"]
	elif s.has("z"):
		d = unpack(s["z"], cs, BAND_CELLS * float(s["cell"]))
	if d.size() != nodes:
		return false
	cell = s["cell"]
	cells = cs
	corner = s["corner"]
	apron = s.get("apron", apron)
	density = d
	rev = int(s.get("rev", 0))
	if rev <= 0:
		rev = next_rev()
	pending = []
	_mesh_all = true
	_col_all = true
	_dirty = true
	return true


## Курсор кисти на поверхности объёма: point — локальные м сцены (как у рельефа), radius ≤ 0 — нет; on_piece — курсор
## на самом объёме (кольцо — по расстоянию в пространстве: внутри тоннеля), иначе — по xz, как у рельефа.
static func set_cursor(point: Vector3, radius: float, color: Color, inner: float, on_piece: bool) -> void:
	var m := material()
	m.set_shader_parameter(&"brush_pos", Vector4(point.x, point.y, point.z, radius))
	m.set_shader_parameter(&"brush_color", color)
	m.set_shader_parameter(&"brush_inner", inner)
	m.set_shader_parameter(&"brush_3d", on_piece)


## Временный материал земли (как у рельефа: трава сверху, порода на крутом и снизу); слои BpMaterial — T5.
static func material() -> ShaderMaterial:
	if _material == null:
		_material = ShaderMaterial.new()
		_material.shader = load("res://addons/terra/shaders/terra_voxel.gdshader")
	return _material
