@tool
class_name TerraVolumeEdit
extends RefCounted
## V4 (22.12.2026, claude/terra_volume_v4_plan.md): правка рельефа объёмом. Клетка рельефа (CHUNK_CELLS ячеек, 32 м)
## либо обычная — хозяин тайлы, либо объёмная — хозяин кусок TerraVoxelPiece с готовой плотностью; в объёмной клетке
## тайлы — производная (верх объёма). Здесь:
##  • apply — правки объёма (копать / насыпать формой, сгладить шаром): у клетки с куском — операция над его готовой
##    плотностью; у клетки без куска — решётка от высот тайлов + правки; где получилась полость, нависание или
##    отвесная стенка (то, чего высоты тайлов не передают), остаётся кусок, иначе результат целиком уходит в тайлы;
##  • absorb — тайлы под куском изменила кисть рельефа: разница высот ложится в плотность правкой ядра «верх по
##    разнице высот» (tile_mode FOLLOW), с правилом у полостей (MASKED) или не принимается совсем (REVERT);
##  • состояние кусков для отмены (плотность, сжатая), хранение в папке мира (volume.bin), луч.
##
## Решётка мировая: узел i ↔ x = i · cell, отсчёты уровня 0 — каждый sub-й узел. Правки — словари VoxOp terracore
## (мировые м, не локальные координаты сцены — см. TerraOrigin). Истории правок у кусков нет.

const CELL_TARGET := 0.5           ## м: шаг решётки по умолчанию — шаг уровня 0, делённый до ≤ 0.5 м
## Запас решётки куска по высоте, ячеек: больше полосы плотности (TerraVoxelPiece.BAND_CELLS) — крайние слои решётки
## всегда ±полоса.
const MARGIN_CELLS := 5
const MIN_LIP_CELLS := 2.0         ## козырёк грунта над воздухом тоньше 2 ячеек убирается (сетка рисует его дырявым)
const CHUNK_CELLS := 64            ## ячеек на клетку куска по x и z (32 м при шаге 0.5 м); кратно sub
const APRON := 4                   ## ячеек полосы перекрытия вокруг клетки (кратно sub — до sub = 4)
const VOLUME_FILE := "volume.bin"
## Клетка остаётся объёмом, если столбцов, которые нельзя передать высотами тайлов (полость, нависание, отвесная
## стенка — TerraVoxelPiece.volume_columns), не меньше этого числа; иначе её результат целиком уходит в тайлы.
const KEEP_COLUMNS := 6

## Что делают куски, когда тайлы под ними меняет кисть рельефа:
##  FOLLOW — разница высот ложится в плотность (кисти, меняющие высоту столбца независимо от соседей: поднять,
##           выровнять, шум, штамп, задать высоту, террасы);
##  REVERT — тайлы клеток с объёмом возвращаются к его верху («Сгладить»: там сглаживается сам объём);
##  MASKED — как FOLLOW, но над полостью и у её края разница не принимается (кисти, считающие сток по карте высот:
##           эрозия, реки, хребты — карта высот не знает, что под ней пусто);
##  DETAIL — «Сгладить»: как FOLLOW, но у отвесной стенки (уступа) верха разница не принимается — такие отсчёты
##           кисть и не меняет (locks, TerraVoxelPiece.tile_lock); на остальной поверхности, и над тоннелем тоже,
##           кисть сглаживает тем же счётом, что и обычный рельеф. Мелкий рельеф объёма между отсчётами тайлов и
##           стенки сглаживает объёмное сглаживание — правка с "detail_only" в той же точке.
## (Скрипт — @tool: без этого в редакторе статические переменные не получают начальных значений, только нули.)
enum TileMode { FOLLOW, REVERT, MASKED, DETAIL }
static var tile_mode := TileMode.FOLLOW
## Правка тайлов тянет высоты к цели («Выровнять», «Задать высоту», «Террасы», сглаживание, вставка): рельеф объёма
## между отсчётами тайлов сжимается вместе с перепадами между отсчётами (иначе под «Выровнять» между отсчётами оставался
## бы прежний рельеф — у ямы с отвесной стенкой это метры). У кистей, которые прибавляют, — false: мелкий рельеф
## объёма сохраняется как есть.
static var tile_contract := false
static var in_stroke := false      ## идёт мазок кистью (грубые уровни пирамиды после записей кусков — в конце мазка)
static var writing := false        ## идёт запись верха объёма в тайлы (куски её не учитывают как правку кистью)
static var last_hit_piece := false     ## последний raycast попал в поверхность куска объёма, а не в обычный рельеф
## …и эта поверхность — внутренняя: под крышей или нависанием (стенка, пол, потолок тоннеля). Верх земли в клетке с
## объёмом — не внутренняя: там кисть рельефа работает как на обычном рельефе.
static var last_hit_inner := false
var last := {}                     ## замер последнего apply: ms, window (узлы), pieces, gap_columns (столбцов объёма)
static var last_absorb := {}       ## замер последнего приёма правки тайлов кусками: ms, pieces, frame (номер кадра)


static func sub_for(spacing: float) -> int:
	return maxi(1, ceili(spacing / CELL_TARGET - 1e-6))


## Границы влияния правки (мировые м).
static func op_aabb(o: Dictionary) -> AABB:
	if int(o.get("op", 0)) == 3:
		# «рельеф сверху»: рамка поля, по высоте — вся
		var fo: Vector3 = o.get("fo", Vector3.ZERO)
		var fc: float = o.get("fcell", 0.5)
		return AABB(Vector3(fo.x, -1.0e6, fo.z), Vector3((int(o.get("fnx", 1)) - 1) * fc, 2.0e6, (int(o.get("fnz", 1)) - 1) * fc))
	var a: Vector3 = o.get("a", Vector3.ZERO)
	var b: Vector3 = o.get("b", Vector3.ZERO)
	var r: float = o.get("r", 1.0)
	var e: float = float(o.get("smooth", 0.3)) + float(o.get("rough", 0.0))
	var box := AABB(a, Vector3.ZERO)
	match int(o.get("shape", 0)):
		1:
			box = box.expand(b)
			box = box.grow(r + e)
		4:
			box = box.expand(b)
			box = box.grow(maxf(r, float(o.get("r2", r))) + e)
		2:
			box = AABB(a - b, 2.0 * b).grow(r + e)
		_:
			box = box.grow(r + e)
	return box


## Куски объёма рельефа t (потомки).
static func pieces_of(t: Node) -> Array[TerraVoxelPiece]:
	var out: Array[TerraVoxelPiece] = []
	_collect(t, out)
	return out


static func _collect(n: Node, out: Array[TerraVoxelPiece]) -> void:
	for c in n.get_children(true):
		if c is TerraVoxelPiece:
			out.append(c)
		elif not c.has_meta(&"terra_internal"):
			_collect(c, out)


## Куски по клеткам (без удаляемых).
static func by_chunk(t: Node) -> Dictionary:
	var out := {}
	if t == null:
		return out
	for p in pieces_of(t):
		if not p.is_queued_for_deletion() and not out.has(p.chunk):
			out[p.chunk] = p
	return out


## Библиотека ядра годится для V4 (terracore 0.67+: voxel_sync, voxel_grow, сетка по блокам, voxel_tile_lock)? Со
## старой библиотекой объём не загружается, не правится и не сохраняется (файл объёма мира не трогается) — один раз
## пишется, что сделать.
static var _core_state := -1


static func core_ok() -> bool:
	if _core_state < 0:
		_core_state = 1 if ClassDB.class_exists(&"TerraCore") and ClassDB.class_has_method(&"TerraCore", &"voxel_sync") \
			and ClassDB.class_has_method(&"TerraCore", &"voxel_grow") \
			and ClassDB.class_has_method(&"TerraCore", &"voxel_tile_lock") else 0
		if _core_state == 0:
			push_error("Terra: для объёма (тоннели, ямы) нужна библиотека terracore 0.67 — закройте редактор и запустите particles_native.bat. До этого объём не показывается и не сохраняется; файл объёма мира не трогается.")
	return _core_state == 1


## Куски старого вида (основа + история правок — до V4) → готовая плотность, все разом; затем сверка полос
## перекрытия и сетка. → сколько переведено.
static func convert_all(t: Node) -> int:
	if t == null or not core_ok():
		return 0
	var old: Array[TerraVoxelPiece] = []
	for p in pieces_of(t):
		if not p.is_queued_for_deletion() and p.is_legacy():
			old.append(p)
	if old.is_empty():
		return 0
	var t0 := Time.get_ticks_msec()
	TerraVoxelPiece.convert_batch(old)
	var done: Array[TerraVoxelPiece] = []
	for p in old:
		if not p.density.is_empty():
			done.append(p)
	TerraVoxelPiece.build_batch(done, by_chunk(t))
	print("Terra: объём старого вида переведён в готовую плотность — кусков %d, %d мс" % [done.size(), Time.get_ticks_msec() - t0])
	return done.size()


## Применить правки объёма new_ops к рельефу t. snap — копится снимок отмены тайлов. only_pieces — править только
## клетки, где кусок уже есть (объёмное сглаживание из мазка кистью рельефа: клетки без объёма сглаживает сама кисть).
## → {"changed": изменились ли тайлы, "pieces": кусков задето}.
##
## Куски — клетки сетки CHUNK_CELLS × CHUNK_CELLS ячеек по xz (мировая сетка) с полосой перекрытия APRON ячеек.
## Правка идёт во все куски, чью решётку задевает; после неё полосы перекрытия сверяются (TerraVoxelPiece.build_batch).
func apply(t: Node, new_ops: Array, snap: Dictionary = {}, _owner: Node = null, only_pieces := false) -> Dictionary:
	mark_changed(t)
	var t0 := Time.get_ticks_usec()
	var w: TerraWorld = t.world
	var core := TerraVoxelPiece.core()
	if w == null or core == null or new_ops.is_empty() or not core_ok():
		return {}
	var sp := w.spacing
	var sub := sub_for(sp)
	var cell := sp / sub
	var csz := CHUNK_CELLS * cell
	var box := op_aabb(new_ops[0])
	var all_column := true
	for o in new_ops:
		box = box.merge(op_aabb(o))
		all_column = all_column and int(o.get("column", 0)) != 0
	# копать / насыпать «столбом» там, где кусков нет, — сразу высоты (такая форма нависаний не даёт)
	if all_column:
		var near := false
		var probe := AABB(Vector3(box.position.x, -1.0e9, box.position.z), Vector3(box.size.x, 2.0e9, box.size.z)) \
			.grow(APRON * cell)
		for p in pieces_of(t):
			if not p.is_queued_for_deletion() and p.box().intersects(probe):
				near = true
				break
		if not near:
			return _apply_columns(w, new_ops, snap, t0)
		new_ops = _columns_to_3d(new_ops, w)
		box = op_aabb(new_ops[0])
		for o in new_ops:
			box = box.merge(op_aabb(o))
	var ap := APRON * cell
	var cx0 := floori((box.position.x - ap) / csz)
	var cz0 := floori((box.position.z - ap) / csz)
	var cx1 := floori((box.end.x + ap) / csz)
	var cz1 := floori((box.end.z + ap) / csz)
	convert_all(t)
	var chunks := by_chunk(t)
	var n2 := CHUNK_CELLS + 2 * APRON
	# клетки, которых касаются правки: [клетка, угол xz, правки клетки, их общая рамка]
	var cl := []
	for cz in range(cz0, cz1 + 1):
		for cx in range(cx0, cx1 + 1):
			var cxz := Vector2((cx * CHUNK_CELLS - APRON) * cell, (cz * CHUNK_CELLS - APRON) * cell)
			var cbox := AABB(Vector3(cxz.x, -1.0e9, cxz.y), Vector3(n2 * cell, 2.0e9, n2 * cell))
			var here := []
			var ob := AABB()
			for o in new_ops:
				var a := op_aabb(o)
				if a.intersects(cbox):
					ob = a if here.is_empty() else ob.merge(a)
					here.append(o)
			if not here.is_empty():
				cl.append([Vector2i(cx, cz), cxz, here, ob])
	# клетки с куском: правка ждёт сборки, решётка по высоте — под неё
	var olds: Array[TerraVoxelPiece] = []
	for e in cl:
		var old: TerraVoxelPiece = chunks.get(e[0])
		if old == null:
			continue
		if old.density.is_empty():
			continue
		var ob0: AABB = e[3]
		# правка с "detail_only" (объёмное сглаживание из мазка «Сгладить» по земле): только там, где у верха объёма
		# есть мелкий рельеф, которого нет в тайлах, — вес столбцов TerraVoxelPiece.rough; кусок без таких мест её
		# не получает
		var mine := []
		for o: Dictionary in e[2]:
			if not o.get("detail_only", false):
				mine.append(o)
			elif int(old.rough(sub).get("count", 0)) > 0:
				var oc := o.duplicate()
				oc["field"] = old.rough(sub)["inv"]
				oc["fo"] = Vector3(old.corner.x, 0.0, old.corner.z)
				oc["fnx"] = old.cells.x + 1
				oc["fnz"] = old.cells.z + 1
				mine.append(oc)
		if mine.is_empty():
			continue
		# решётка по высоте — под правку: «копать» нужна решётка вниз до низа формы (выше решётки и так воздух),
		# «насыпать» — вверх до верха формы (ниже и так грунт), сглаживанию хватает запаса у нынешней поверхности.
		# До 23.12 решётка росла под всю рамку любой правки: шар сглаживания 20 м по земле добавлял куску 20 м
		# пустых слоёв сверху, и они оставались.
		old._grow_to_margin()
		var need_lo := INF
		var need_hi := -INF
		for o: Dictionary in mine:
			var ab := op_aabb(o)
			match int(o.get("op", 0)):
				0:
					need_lo = minf(need_lo, ab.position.y)
				1:
					need_hi = maxf(need_hi, ab.end.y)
				2:
					pass
				_:
					need_lo = minf(need_lo, ab.position.y)
					need_hi = maxf(need_hi, ab.end.y)
		if need_lo != INF or need_hi != -INF:
			old.ensure_y(old.corner.y if need_lo == INF else floorf(need_lo / cell - MARGIN_CELLS) * cell,
				old.corner.y + old.cells.y * old.cell if need_hi == -INF else need_hi + MARGIN_CELLS * cell)
		old.pending.append_array(mine)
		olds.append(old)
	# клетки без куска: решётка от высот тайлов (до записи этой правки) + правки
	var news: Array[TerraVoxelPiece] = []
	if not only_pieces:
		for e in cl:
			if chunks.has(e[0]):
				continue
			var cxz1: Vector2 = e[1]
			var ob1: AABB = e[3]
			var pb := sample_nodes(w, Vector3(cxz1.x, 0.0, cxz1.y), Vector3i(n2, 2, n2), cell)
			var ylo := ob1.position.y
			var yhi := ob1.end.y
			var bad := false
			for v in pb:
				if is_nan(v):
					bad = true
					break
				ylo = minf(ylo, v)
				yhi = maxf(yhi, v)
			if bad:
				continue                # нет данных уровня 0 (край мира, DEM без подробного участка)
			var y0 := floorf(ylo / cell - MARGIN_CELLS) * cell
			var ny := maxi(2, ceili((yhi + MARGIN_CELLS * cell - y0) / cell - 1e-4))
			var p := TerraVoxelPiece.new()
			p.chunk = e[0]
			p.apron = APRON
			p.cell = cell
			p.cells = Vector3i(n2, ny, n2)
			p.corner = Vector3(cxz1.x, y0, cxz1.y)
			var r: Dictionary = core.call("voxel_build", {"nx": n2, "ny": ny, "nz": n2, "cell": cell, "origin": p.corner,
				"heights": pb, "ops": e[2], "min_lip": MIN_LIP_CELLS * cell, "band": p.band(), "no_mesh": true,
				"return_density": true})
			p.density = r.get("density", PackedFloat32Array())
			if p.density.is_empty():
				p.free()
				continue
			p.rev = TerraVoxelPiece.next_rev()
			news.append(p)
	var both: Array[TerraVoxelPiece] = []
	both.append_array(olds)
	both.append_array(news)
	var all := chunks.duplicate()
	for p in news:
		all[p.chunk] = p
	# правки → плотность (в потоках), сверка полос перекрытия; сетка — после решения, остаётся ли новый кусок
	TerraVoxelPiece.build_batch(both, all, news, false)
	var npieces := 0
	var ngap := 0
	var changed := false
	var win := Vector3i.ZERO
	var touched: Array[TerraVoxelPiece] = []
	var keep: Array[TerraVoxelPiece] = []
	keep.append_array(olds)
	for p in news:
		p.columns = core.call("voxel_columns", p.density, p.cells, p.cell, p.corner.y)
		p._sm = {}
		var g := p.volume_columns(sub)
		ngap += g
		p.set_meta(&"_gap", g)
		if g >= KEEP_COLUMNS:
			keep.append(p)
	TerraVoxelPiece.mesh_batch(keep)
	# запись верха в тайлы — в порядке клеток (на общей границе клеток пишут обе)
	for e in cl:
		var q: TerraVoxelPiece = all.get(e[0])
		if q == null or not both.has(q):
			continue
		win = q.cells
		if _tiles_to_top(w, q, snap):
			changed = true
		if news.has(q):
			if int(q.get_meta(&"_gap", 0)) < KEEP_COLUMNS:
				q.free()                # ни полостей, ни отвесных стенок — результат целиком в высотах тайлов
				continue
			q.remove_meta(&"_gap")
			add_piece(t, q)
			q._dirty = false           # сетка уже собрана, тайлы записаны — осталось вырезать рельеф клетки
			q._resync = false
			q._update_holes()
		touched.append(q)
		npieces += 1
	# высоты тайлов в узлах кусков после записи — точка отсчёта для правок кистью (и у соседей: полоса перекрытия)
	if changed:
		reseen(t, AABB(Vector3(box.position.x - 2.0 * ap, -1.0e9, box.position.z - 2.0 * ap),
			Vector3(box.size.x + 4.0 * ap, 2.0e9, box.size.z + 4.0 * ap)))
	for p in touched:
		if p.seen.is_empty():
			p.seen = tile_heights(w, p)
	flush_parents(w)
	if tile_mode == TileMode.DETAIL and in_stroke:
		update_locks(t)
	last = {"ms": (Time.get_ticks_usec() - t0) / 1000.0, "window": win, "pieces": npieces,
		"gap_columns": ngap, "merged": 0}
	return {"changed": changed, "pieces": npieces}


## Кисти по листу (пол и потолок тоннеля) есть в библиотеке ядра с 0.68 (voxel_sheet, правка op 6).
static func sheet_ok() -> bool:
	return core_ok() and ClassDB.class_has_method(&"TerraCore", &"voxel_sheet")


## Какой лист полости под точкой wp (мировые м, попадание луча в поверхность внутри тоннеля): 0 — пол, 1 — потолок,
## −1 — ни то ни другое ближе 1 м по высоте (стенка).
static func sheet_kind(t: Node, wp: Vector3) -> int:
	if not sheet_ok():
		return -1
	var best := -1
	var bd := 1.0
	for p in pieces_of(t):
		if p.is_queued_for_deletion() or p.density.is_empty():
			continue
		var i := roundi((wp.x - p.corner.x) / p.cell)
		var k := roundi((wp.z - p.corner.z) / p.cell)
		if i < p.apron or k < p.apron or i > p.cells.x - p.apron or k > p.cells.z - p.apron:
			continue
		for kind in 2:
			var r: Dictionary = p.core().call("voxel_sheet", p.density, p.cells, p.cell, p.corner.y, kind, wp.y, 1.0, p.apron)
			var sh: PackedFloat32Array = r.get("sheet", PackedFloat32Array())
			if sh.is_empty():
				continue
			var v := sh[k * (p.cells.x + 1) + i]
			if not is_nan(v) and absf(v - wp.y) < bd:
				bd = absf(v - wp.y)
				best = kind
	return best


## Отпечаток кисти рельефа br по листу полости — полу (kind 0) или потолку (kind 1) тоннеля — у точки wp (мировые м).
## Лист — на столбец переход «грунт / воздух» нужного вида, ближайший по высоте к wp.y и не дальше радиуса кисти
## (ядро voxel_sheet; стенки, где такого перехода нет, кисть не трогает). Высоты листа в узлах ядер клеток идут кисти
## как тайлы (клетка = «тайл» 65 × 65 отсчётов с шагом ячейки: счёт тот же, что по рельефу, шум и террасы сходятся на
## границах клеток); разница высот — правкой ядра «лист по разнице» (op 6); полосы перекрытия — сверкой с соседом.
## Для кистей, считающих высоту столбца сами: выровнять (цель — br.target), шум, задать высоту, террасы, штамп.
## → сколько столбцов изменилось.
## «Сгладить» (23.12): тот же счёт, что у кисти по тайлам (среднее 3 × 3 отсчётов; столбцы без листа — стенки — в
## среднее не входят). Шаг листа — ячейка объёма, она мельче шага тайлов, поэтому за отпечаток — passes проходов
## (sheet_smooth_passes: квадрат отношения шагов — столько проходов среднего 3 × 3 расплывают неровность на ту же
## длину в метрах, что один проход по тайлам; ДОПУЩЕНИЕ — свойство диффузии, не замер).
func sheet_dab(t: Node, br: TerraBrush, wp: Vector3, kind: int, dt: float, passes := 1) -> int:
	var t0 := Time.get_ticks_usec()
	var w: TerraWorld = t.world
	if w == null or not core_ok() or not sheet_ok() or kind < 0:
		return 0
	var chunks := by_chunk(t)
	var arrays := []
	var coords := PackedInt64Array()
	var ps: Array[TerraVoxelPiece] = []
	var sheets := []
	var n := CHUNK_CELLS + 1
	var cell := 0.0
	for p: TerraVoxelPiece in chunks.values():
		if p.is_queued_for_deletion() or p.density.is_empty() or p.cells.x - 2 * p.apron != CHUNK_CELLS:
			continue
		var a := p.apron * p.cell
		if wp.x + br.radius < p.corner.x + a or wp.x - br.radius > p.corner.x + a + CHUNK_CELLS * p.cell \
				or wp.z + br.radius < p.corner.z + a or wp.z - br.radius > p.corner.z + a + CHUNK_CELLS * p.cell:
			continue
		p._grow_to_margin()          # запас решётки под нынешним полом: правка «вниз» упирается в край решётки
		var r: Dictionary = p.core().call("voxel_sheet", p.density, p.cells, p.cell, p.corner.y, kind, wp.y, br.radius, p.apron)
		if int(r.get("count", 0)) == 0:
			continue
		cell = p.cell
		ps.append(p)
		sheets.append(r["sheet"])
		arrays.append(r["core"])
		coords.append(p.chunk.x)
		coords.append(p.chunk.y)
	if ps.is_empty():
		return 0
	var hit := {}                # номер куска в ps → true: его лист изменился
	var total := 0
	for pass_i in maxi(1, passes):
		var res := br.dab_arrays(arrays, coords, n, cell, wp.x, wp.z, dt)
		if res.size() < 2 or int(res[0]) == 0:
			break
		total = maxi(total, int(res[0]))
		var which: PackedInt32Array = res[1]
		for wi in which.size():
			arrays[which[wi]] = res[wi + 2]
			hit[which[wi]] = true
	if hit.is_empty():
		return 0
	var todo: Array[TerraVoxelPiece] = []
	for idx: int in hit:
		var p := ps[idx]
		var f: PackedFloat32Array = p.core().call("voxel_sheet_delta", sheets[idx], p.cells, p.apron, arrays[idx])
		if f.is_empty():
			continue
		p.pending.append({"op": 6, "shape": kind, "field": f, "base": sheets[idx],
			"fo": Vector3(p.corner.x, 0.0, p.corner.z), "fnx": p.cells.x + 1, "fnz": p.cells.z + 1})
		todo.append(p)
	if todo.is_empty():
		return 0
	TerraVoxelPiece.build_batch(todo, chunks)
	mark_changed(t)
	last = {"ms": (Time.get_ticks_usec() - t0) / 1000.0, "window": todo[0].cells, "pieces": todo.size(), "gap_columns": 0, "merged": 0}
	return total


## Сколько проходов «Сгладить» по листу за отпечаток (см. sheet_dab): (шаг тайлов / ячейка объёма)², от 1 до 16.
static func sheet_smooth_passes(t: Node) -> int:
	var w: TerraWorld = t.world if t != null else null
	if w == null:
		return 1
	for p in pieces_of(t):
		if p.cell > 0.0:
			var k: float = w.spacing / p.cell
			return clampi(roundi(k * k), 1, 16)
	return 1


## Отсчёты тайлов уровня 0, закрытые для кисти «Сгладить» (TerraVoxelPiece.tile_lock): тайл (Vector2i) →
## PackedByteArray n×n. Кисть получает этот словарь на время мазка (TerraBrush.locks); пересчёт — когда сменилось
## состояние кусков (начало мазка, после приёма правки тайлов, после объёмной правки).
static var locks := {}
static var _locks_key := 0


## Начало мазка кистью рельефа br: как куски принимают правку тайлов (mode, contract — tile_mode, tile_contract);
## у «Сгладить» (DETAIL) кисть получает закрытые отсчёты. Конец мазка — end_tile_stroke.
static func begin_tile_stroke(t: Node, br: RefCounted, mode: TileMode, contract: bool) -> void:
	tile_mode = mode
	tile_contract = contract
	in_stroke = true
	if br != null:
		if mode == TileMode.DETAIL:
			update_locks(t)
			br.set("locks", locks)
		else:
			br.set("locks", {})


static func end_tile_stroke(br: RefCounted) -> void:
	tile_mode = TileMode.FOLLOW
	tile_contract = false
	in_stroke = false
	if br != null:
		br.set("locks", {})


static func update_locks(t: Node) -> void:
	var w: TerraWorld = t.world if t != null else null
	if w == null:
		locks.clear()
		_locks_key = 0
		return
	var ps := pieces_of(t)
	var key := hash([w.get_instance_id(), ps.size()])
	for p in ps:
		key = hash([key, p.chunk, p.rev])
	if key == _locks_key:
		return
	_locks_key = key
	locks.clear()
	var n := w.n
	var m := n - 1
	for p in ps:
		var r := p.tile_lock(roundi(w.spacing / p.cell))
		if int(r.get("count", 0)) == 0:
			continue
		var c := p.core()
		var tn: Vector2i = r["tn"]
		var g0: Vector2i = r["g0"]
		for tz in range(floori(float(g0.y - 1) / m), floori(float(g0.y + tn.y - 1) / m) + 1):
			for tx in range(floori(float(g0.x - 1) / m), floori(float(g0.x + tn.x - 1) / m) + 1):
				var k := Vector2i(tx, tz)
				var arr: PackedByteArray = c.call("voxel_lock_write", locks.get(k, PackedByteArray()), n, Vector2i(tx * m, tz * m),
					r["tl"], tn, g0)
				if not arr.is_empty():
					locks[k] = arr


## «Столб» (V3, 21.12): копать — шар (или отрезок-капсула между центрами), продолженный вверх; насыпать — вниз.
## Такая форма не даёт воздуха под верхом — результат всегда рельеф (яма, траншея, насыпь, вал), без кусков.
## Правка: {"op": 0 копать / 1 насыпать, "column": 1, "a", "b" (необязательно — отрезок), "r", "smooth"}.
## Высота в отсчёте: копать — h' = smin(h, низ), низ = y центра − √(r² − ρ²) внутри радиуса и круто вверх снаружи
## (y центра + 4·(ρ − r)); насыпать — smax(h, верх) так же. smin — полиномиальный (k = smooth): мягкий край.
## ρ, y центра — до ближайшей точки отрезка в плане. smin не повторяем (каждое применение углубляет на k/4), поэтому
## _apply_columns берёт его от высоты до мазка, а с текущей — min / max.
static func column_height(h: float, o: Dictionary, x: float, z: float) -> float:
	var a: Vector3 = o["a"]
	var b: Vector3 = o.get("b", a)
	var r: float = o.get("r", 1.0)
	var k: float = maxf(1e-4, float(o.get("smooth", 0.3)))
	var ab := Vector2(b.x - a.x, b.z - a.z)
	var ap := Vector2(x - a.x, z - a.z)
	var tt := 0.0
	var l2 := ab.length_squared()
	if l2 > 1e-8:
		tt = clampf(ap.dot(ab) / l2, 0.0, 1.0)
	var rho := (ap - ab * tt).length()
	var cy := lerpf(a.y, b.y, tt)
	if int(o.get("op", 0)) == 0:
		var lo := cy - sqrt(r * r - rho * rho) if rho < r else cy + 4.0 * (rho - r)
		return _smin(h, lo, k)
	var hi := cy + sqrt(r * r - rho * rho) if rho < r else cy - 4.0 * (rho - r)
	return -_smin(-h, -hi, k)


static func _smin(a: float, b: float, k: float) -> float:
	var hh := maxf(k - absf(a - b), 0.0) / k
	return minf(a, b) - hh * hh * k * 0.25


func _apply_columns(w: TerraWorld, ops: Array, snap: Dictionary, t0: int) -> Dictionary:
	var box := op_aabb(ops[0])
	for o in ops:
		box = box.merge(op_aabb(o))
	# снаружи радиуса край столба уходит конусом 4:1 — на склоне он срезает и за радиусом (до перепада 3r)
	var rmax := 0.0
	for o in ops:
		rmax = maxf(rmax, float(o.get("r", 1.0)))
	box = box.grow(0.75 * rmax)
	var reg := TerraAreaOps.region_of(w, 0, Rect2(box.position.x, box.position.z, box.size.x, box.size.z))
	var ctx := TerraAreaOps.gather(w, reg)
	var hv: PackedFloat32Array = ctx["hv"]
	var gw: int = reg["w"]
	var sp: float = reg["sp"]
	var dh := PackedFloat32Array()
	dh.resize(hv.size())
	var changed := false
	for kz in int(reg["h"]):
		var z := (int(reg["rgz0"]) + kz) * sp
		for kx in gw:
			var h0 := hv[kz * gw + kx]
			if is_nan(h0):
				continue
			var x := (int(reg["rgx0"]) + kx) * sp
			# мягкий край (smin) — от рельефа до мазка, с текущим — min / max: повторный отпечаток не углубляет
			var hb := height_before(w, snap, x, z) if snap.has("before") else h0
			var h := h0
			for o in ops:
				var f := column_height(hb, o, x, z)
				h = minf(h, f) if int(o.get("op", 0)) == 0 else maxf(h, f)
			if absf(h - h0) > 1e-4:
				dh[kz * gw + kx] = h - h0
				changed = true
	if changed:
		TerraAreaOps.commit(w, ctx, dh, PackedFloat32Array(), snap)
	last = {"ms": (Time.get_ticks_usec() - t0) / 1000.0, "window": Vector3i(gw, 0, int(reg["h"])), "pieces": 0,
		"gap_columns": 0, "merged": 0}
	return {"changed": changed, "pieces": 0}


## «Столб» рядом с кусками объёма — в правки объёма: вертикальные капсулы (центр → выше земли / ниже центра на
## радиус) с шагом ≤ r/4 вдоль отрезка. Земля — наибольшая (копать) по 9 точкам в круге радиуса.
static func _columns_to_3d(ops: Array, w: TerraWorld) -> Array:
	var out := []
	for o in ops:
		var a: Vector3 = o["a"]
		var b: Vector3 = o.get("b", a)
		var r: float = o.get("r", 1.0)
		var dig := int(o.get("op", 0)) == 0
		var n := maxi(1, ceili(a.distance_to(b) / maxf(0.25 * r, 0.1)))
		for i in n + 1:
			var c := a.lerp(b, float(i) / n)
			var ext := r
			if dig:
				for dz in [-1, 0, 1]:
					for dx in [-1, 0, 1]:
						var g := w.height_at(c.x + dx * r, c.z + dz * r, 0)
						if not is_nan(g):
							ext = maxf(ext, g - c.y + r)
			out.append({"op": o.get("op", 0), "shape": 1, "a": c, "b": c + Vector3(0.0, ext if dig else -ext, 0.0),
				"r": r, "smooth": o.get("smooth", 0.3)})
	return out


## Высоты уровня 0 в узлах решётки (билинейно между отсчётами тайлов).
static func sample_nodes(w: TerraWorld, corner: Vector3, cells: Vector3i, cell: float) -> PackedFloat32Array:
	var sp := w.spacing
	var reg := TerraAreaOps.region_of(w, 0, Rect2(corner.x, corner.z, cells.x * cell, cells.z * cell))
	var ctx := TerraAreaOps.gather(w, reg)
	var hv: PackedFloat32Array = ctx["hv"]
	var gw: int = reg["w"]
	var gh: int = reg["h"]
	var out := PackedFloat32Array()
	out.resize((cells.x + 1) * (cells.z + 1))
	for k in cells.z + 1:
		var fz := (corner.z + k * cell) / sp - int(reg["rgz0"])
		var kz := clampi(int(fz), 0, gh - 2)
		var tz := fz - kz
		for i in cells.x + 1:
			var fx := (corner.x + i * cell) / sp - int(reg["rgx0"])
			var kx := clampi(int(fx), 0, gw - 2)
			var tx := fx - kx
			out[k * (cells.x + 1) + i] = lerpf(lerpf(hv[kz * gw + kx], hv[kz * gw + kx + 1], tx),
				lerpf(hv[(kz + 1) * gw + kx], hv[(kz + 1) * gw + kx + 1], tx), tz)
	return out


## Окно отсчётов тайлов уровня 0 под куском (с запасом в отсчёт) и высоты в нём — точка отсчёта куска для правок
## кистью рельефа (TerraVoxelPiece.seen). Один вызов ядра; сравнение двух таких массивов — «менялись ли тайлы под
## куском» (тайл 256 м общий у многих кусков: сигнал правки тайла получают все, а кисть задела не всех).
static func tile_window(w: TerraWorld, p: TerraVoxelPiece) -> Dictionary:
	return TerraAreaOps.region_of(w, 0, Rect2(p.corner.x, p.corner.z, p.cells.x * p.cell, p.cells.z * p.cell))


static func tile_heights(w: TerraWorld, p: TerraVoxelPiece) -> PackedFloat32Array:
	return TerraAreaOps.gather(w, tile_window(w, p))["hv"]


## Высота уровня 0 в мировой точке (x, z) до правок мазка: тайлы из снимка отмены (before), иначе из мира.
static func height_before(w: TerraWorld, snap: Dictionary, x: float, z: float) -> float:
	var before: Dictionary = snap.get("before", {})
	if before.is_empty():
		return w.height_at(x, z, 0)
	var sp := w.spacing
	var m := w.n - 1
	var gx := x / sp
	var gz := z / sp
	var tx := floori(gx / m)
	var tz := floori(gz / m)
	var key := TerraWorld.make_key(0, tx, tz)
	if not before.has(key):
		return w.height_at(x, z, 0)
	var hh: PackedFloat32Array = before[key]["h"]
	var lx := clampf(gx - tx * m, 0.0, m - 1e-4)
	var lz := clampf(gz - tz * m, 0.0, m - 1e-4)
	var i := int(lx)
	var k := int(lz)
	var fx := lx - i
	var fz := lz - k
	var n := w.n
	return lerpf(lerpf(hh[k * n + i], hh[k * n + i + 1], fx), lerpf(hh[(k + 1) * n + i], hh[(k + 1) * n + i + 1], fx), fz)


## Точка отсчёта высот тайлов — заново у кусков, задевающих рамку (после записи верха объёма в тайлы).
static func reseen(t: Node, box: AABB) -> void:
	var w: TerraWorld = t.world
	if w == null:
		return
	var b := AABB(Vector3(box.position.x, -1.0e9, box.position.z), Vector3(box.size.x, 2.0e9, box.size.z))
	for p in pieces_of(t):
		if not p.is_queued_for_deletion() and p.box().intersects(b):
			p.seen = tile_heights(w, p)


## Тайлы под кусками изменила кисть рельефа (или область, или отмена тайлов) — раз за кадр, по всем кускам сразу.
## FOLLOW / MASKED: разница высот «сейчас − при последней сверке» в узлах столбцов → правка ядра «верх по разнице
## высот» (op 5: опустить — точное пересечение, крыша над полостью прорезается; поднять — заполнение с продолжением
## стенок); после сборки тайлы клеток — к верху объёма (там, где он разошёлся с тайлом: прорезанная крыша).
## REVERT: тайлы клеток с объёмом возвращаются к его верху.
static func absorb(t: Node) -> void:
	var w: TerraWorld = t.world
	if w == null or not core_ok():
		return
	var ps := pieces_of(t)
	# куски, под которыми тайлы на самом деле изменились: [кусок, высоты в окне сейчас]
	var moved := []
	for p in ps:
		if p._tiles_moved and not p.is_queued_for_deletion():
			p._tiles_moved = false
			if p.density.is_empty() or p.columns.is_empty():
				continue
			var hv := tile_heights(w, p)
			if hv.size() != p.seen.size():
				p.seen = hv
			elif hv != p.seen:
				moved.append([p, hv])
	if moved.is_empty():
		return
	if tile_mode == TileMode.REVERT:
		for e in moved:
			_tiles_to_top(w, e[0], {}, true)
		if not in_stroke:
			flush_parents(w)
		return
	var t0 := Time.get_ticks_usec()
	var chunks := by_chunk(t)
	var todo: Array[TerraVoxelPiece] = []
	var all: Array[TerraVoxelPiece] = []
	for e in moved:
		all.append(e[0])
		if _delta_op(w, e[0], e[1], chunks):
			todo.append(e[0])
	if not todo.is_empty():
		TerraVoxelPiece.build_batch(todo, chunks)
		mark_changed(t)
	# тайлы клеток — к верху объёма там, где они разошлись (прорезанная крыша; правка, не принятая над полостью)
	var wrote := false
	for p in all:
		if _tiles_to_top(w, p, {}, true):
			wrote = true
	for p in ps:
		if p.is_queued_for_deletion() or p.density.is_empty():
			continue
		var near := all.has(p)
		if not near and wrote:
			for q in all:
				if q.box().grow(q.cell).intersects(p.box()):
					near = true
					break
		if near:
			p.seen = tile_heights(w, p)
	if wrote and not in_stroke:
		flush_parents(w)
	if tile_mode == TileMode.DETAIL:
		update_locks(t)
	if not todo.is_empty():
		last_absorb = {"ms": (Time.get_ticks_usec() - t0) / 1000.0, "pieces": todo.size(), "frame": Engine.get_process_frames()}


## Разница высот тайлов в окне куска (hv − p.seen, отсчёты тайлов) → ждущая правка «верх по разнице» у куска: поле
## с шагом отсчётов тайлов, между ними ядро берёт разницу билинейно; с tile_contract — ещё и высоты до правки
## (ядро сжимает рельеф между отсчётами, op5_shift).
## MASKED — разница умножается на вес столбца (0 над полостью и у её края); столбцы полосы перекрытия, чья клетка —
## обычный рельеф, принимают правку целиком (там хозяин — тайлы). → есть ли что применять.
static func _delta_op(w: TerraWorld, p: TerraVoxelPiece, hv: PackedFloat32Array, chunks: Dictionary) -> bool:
	var n := hv.size()
	var reg := tile_window(w, p)
	var gw: int = reg["w"]
	var gh: int = reg["h"]
	if n != gw * gh or p.seen.size() != n:
		return false
	var sub := roundi(w.spacing / p.cell)
	var f := PackedFloat32Array()
	f.resize(n)
	var masked := tile_mode == TileMode.MASKED
	var mask := PackedFloat32Array()
	if masked:
		mask = p.plain_mask(sub)
		masked = mask.size() == (p.cells.x + 1) * (p.cells.z + 1)
	if tile_mode == TileMode.DETAIL:
		# «Сгладить»: закрытые отсчёты (у отвесной стенки верха) кисть не меняла — их разница высот не ноль, а
		# гармоническое продолжение разницы соседних открытых отсчётов (ядро inpaint_laplace; ДОПУЩЕНИЕ). С нулём
		# полоса у стенки оставалась на месте, а земля рядом уходила: вдоль кромки ямы выходили зубцы с шагом
		# отсчётов (проба 23.12, стенд 3). Со стенкой объём сдвигается как у любой кисти (op 5). Отсчёты обычных
		# клеток в полосе куска не продолжаются: их тайлы кисть оставила как есть.
		var lk := p.tile_lock(sub)
		if int(lk.get("count", 0)) > 0:
			var tl: PackedByteArray = lk["tl"]
			var tn: Vector2i = lk["tn"]
			var g0: Vector2i = lk["g0"]
			var dd := PackedFloat32Array()
			dd.resize(n)
			var mk := PackedFloat32Array()
			mk.resize(n)
			var any_d := false
			var any_m := false
			for kz in gh:
				var tz := int(reg["rgz0"]) + kz - g0.y
				for kx in gw:
					var c := kz * gw + kx
					var d0 := hv[c] - p.seen[c]
					if is_nan(d0):
						d0 = 0.0
					dd[c] = d0
					if absf(d0) > 1.0e-4:
						any_d = true
					var tx := int(reg["rgx0"]) + kx - g0.x
					if tx >= 0 and tz >= 0 and tx < tn.x and tz < tn.y and tl[tz * tn.x + tx] != 0:
						var owner := Vector2i(floori(float((int(reg["rgx0"]) + kx) * sub) / CHUNK_CELLS),
							floori(float((int(reg["rgz0"]) + kz) * sub) / CHUNK_CELLS))
						if owner == p.chunk or chunks.has(owner):
							mk[c] = 1.0
							any_m = true
			if any_d and any_m:
				var filled: PackedFloat32Array = p.core().call("inpaint_laplace", dd, mk, gw, gh, 60)
				if filled.size() == n:
					hv = hv.duplicate()
					for c in n:
						if mk[c] > 0.5 and not is_nan(p.seen[c]):
							hv[c] = p.seen[c] + filled[c]
	var n0 := p.node0()
	var sx := p.cells.x + 1
	var any := false
	var dmin := 0.0
	var dmax := 0.0
	var seen := p.seen
	for kz in gh:
		for kx in gw:
			var c := kz * gw + kx
			var d := hv[c] - seen[c]
			if is_nan(d) or absf(d) <= 1.0e-4:
				continue
			if masked:
				var gi := (int(reg["rgx0"]) + kx) * sub
				var gk := (int(reg["rgz0"]) + kz) * sub
				var owner := Vector2i(floori(float(gi) / CHUNK_CELLS), floori(float(gk) / CHUNK_CELLS))
				if owner == p.chunk or chunks.has(owner):
					d *= mask[clampi(gk - n0.z, 0, p.cells.z) * sx + clampi(gi - n0.x, 0, p.cells.x)]
					if absf(d) <= 1.0e-4:
						continue
			f[c] = d
			any = true
			dmin = minf(dmin, d)
			dmax = maxf(dmax, d)
	if not any:
		return false
	_fit_top(p, dmin, dmax)
	var op := {"op": 5, "field": f, "fo": Vector3(int(reg["rgx0"]) * w.spacing, 0.0, int(reg["rgz0"]) * w.spacing),
		"fnx": gw, "fnz": gh, "fstep": sub}
	if tile_contract:
		op["base"] = seen
	if tile_mode == TileMode.DETAIL:
		op["fill"] = (MIN_LIP_CELLS + 1.0) * p.cell      # «Сгладить» крышу над полостью не прорезает (ядро, op 5)
	elif masked:
		op["fill"] = maxf(1.0, (MIN_LIP_CELLS + 1.0) * p.cell)      # эрозия над тоннелем: крыша не тоньше 1 м
	p.pending.append(op)
	return true


## Решётка куска по высоте — под верх, сдвинутый на dmin…dmax.
static func _fit_top(p: TerraVoxelPiece, dmin: float, dmax: float) -> void:
	var tr := p.top_range()        # без столбцов, залитых до верха решётки (TerraVoxelPiece.top_range)
	if tr.x == INF:
		return
	p.ensure_y(tr.x + dmin - MARGIN_CELLS * p.cell, tr.y + dmax + MARGIN_CELLS * p.cell)


## Конец мазка кистью рельефа: куски принимают последнюю правку тайлов сейчас (до снимка состояния для отмены),
## грубые уровни пирамиды после записей кусков — один раз.
static func flush_follow(t: Node) -> void:
	absorb(t)
	flush_parents(t.world)


## Конец мазка «Сгладить» (tile_mode REVERT), до снимка «после»: тайлы клеток с объёмом — к его верху (и то, что
## кисть успела изменить в последнем кадре); полоса куска за краем ядра, где соседняя клетка — обычный рельеф, — к
## высотам её тайлов (иначе вдоль границы клетки осталась бы лента прежней поверхности); точка отсчёта высот —
## заново; грубые уровни пирамиды — один раз.
static func flush_tiles(t: Node) -> void:
	var w: TerraWorld = t.world
	if w == null or not core_ok():
		return
	var chunks := by_chunk(t)
	var ps: Array[TerraVoxelPiece] = []
	for p: TerraVoxelPiece in chunks.values():
		p._tiles_moved = false
		if not p.density.is_empty() and not p.columns.is_empty():
			ps.append(p)
			_tiles_to_top(w, p, {}, true)
	var todo: Array[TerraVoxelPiece] = []
	for p in ps:
		var now := sample_nodes(w, p.corner, p.cells, p.cell)
		var top: PackedFloat32Array = p.columns["top"]
		var gap: PackedByteArray = p.columns["gap"]
		var sx := p.cells.x + 1
		var n0 := p.node0()
		var f := PackedFloat32Array()
		f.resize(now.size())
		f.fill(NAN)
		var any := false
		var dmin := 0.0
		var dmax := 0.0
		for k in p.cells.z + 1:
			var oz := floori(float(n0.z + k) / CHUNK_CELLS)
			for i in sx:
				var owner := Vector2i(floori(float(n0.x + i) / CHUNK_CELLS), oz)
				if owner == p.chunk or chunks.has(owner):
					continue             # столбец своей клетки или клетки с куском — там хозяин объём
				var c := k * sx + i
				if gap[c] != 0 or is_nan(top[c]) or is_nan(now[c]):
					continue
				var d := now[c] - top[c]
				if absf(d) > 0.02:
					f[c] = d
					any = true
					dmin = minf(dmin, d)
					dmax = maxf(dmax, d)
		if any:
			_fit_top(p, dmin, dmax)
			p.pending.append({"op": 5, "field": f, "fo": Vector3(p.corner.x, 0.0, p.corner.z), "fnx": sx, "fnz": p.cells.z + 1})
			todo.append(p)
	if not todo.is_empty():
		TerraVoxelPiece.build_batch(todo, chunks)
		mark_changed(t)
	for p in ps:
		p.seen = tile_heights(w, p)
	flush_parents(w)


## Состояние кусков: по клеткам, у каждого — решётка, номер плотности и сама плотность (ссылка). Дёшево: берётся в
## начале каждого мазка. В историю отмены — после pack_states.
static func pieces_state(t: Node) -> Array:
	convert_all(t)
	var ps := pieces_of(t)
	ps.sort_custom(func(a: TerraVoxelPiece, b: TerraVoxelPiece) -> bool:
		return a.chunk.x < b.chunk.x or (a.chunk.x == b.chunk.x and a.chunk.y < b.chunk.y))
	var out := []
	for p in ps:
		if p.is_queued_for_deletion() or p.density.is_empty():
			continue
		out.append(p.to_state())
	return out


## Одинаковы ли состояния: те же клетки с теми же номерами плотности.
static func same_state(a: Variant, b: Variant) -> bool:
	if not (a is Array and b is Array) or (a as Array).size() != (b as Array).size():
		return false
	for i in (a as Array).size():
		var x: Dictionary = a[i]
		var y: Dictionary = b[i]
		if x.get("chunk") != y.get("chunk") or int(x.get("rev", -1)) != int(y.get("rev", -2)):
			return false
	return true


## Сжатые плотности по номеру (последние): «после» одного мазка — это «до» следующего.
static var _packed := {}
static var _packed_order: Array = []


static func _pack_of(s: Dictionary) -> PackedByteArray:
	# ключ — номер содержимого И решётка: решётка растёт (ensure_y) и обрезается (trim_y) без смены номера. До 23.12
	# ключом был один номер: «сохранить → решётка куска выросла без правки его плотности (рамка шара сглаживания
	# задела клетку) → сохранить» писало в файл новую решётку с прежней сжатой плотностью — при загрузке такой кусок
	# не читался и пропадал (теперь такие записи восстанавливает _recover_record)
	var key := [int(s.get("rev", 0)), s.get("cells"), (s.get("corner", Vector3.ZERO) as Vector3).y]
	if _packed.has(key):
		return _packed[key]
	var z := TerraVoxelPiece.pack(s["d"], TerraVoxelPiece.BAND_CELLS * float(s["cell"]), s["cells"])
	_packed[key] = z
	_packed_order.append(key)
	while _packed_order.size() > 64:
		_packed.erase(_packed_order.pop_front())
	return z


## Состояния «до» и «после» действия — для истории отмены: у кусков, изменившихся между ними (другой номер, появился,
## исчез), плотность сжимается (int16 + ZSTD); у остальных убирается — при возврате такой кусок остаётся как есть.
static func pack_states(before: Array, after: Array) -> void:
	for pair in [[before, after], [after, before]]:
		var other := {}
		for s: Dictionary in pair[1]:
			other[s.get("chunk")] = int(s.get("rev", -1))
		for s: Dictionary in pair[0]:
			if not s.has("d"):
				continue
			if int(other.get(s.get("chunk"), -2)) != int(s.get("rev", -1)):
				s["z"] = _pack_of(s)
			s.erase("d")


## Вернуть куски к состоянию (отмена / повтор, загрузка). Кусок с тем же номером плотности остаётся как есть; с
## другим — получает плотность из состояния (без пересчёта: распаковка и сетка); кусков, которых в состоянии нет, не
## станет. Тайлы клеток — к верху объёма (их мог перезаписать снимок отмены), точка отсчёта высот — заново.
## Состояние старого вида (основа + правки: сцена до V4, volume.bin версии 1) — кусок переводится при подключении.
static func restore_pieces(t: Node, state: Array, _owner: Node = null) -> void:
	if not core_ok():
		return
	var w: TerraWorld = t.world
	var have := {}
	for p in pieces_of(t):
		if p.is_queued_for_deletion():
			continue
		if have.has(p.chunk):
			_drop(p)
		else:
			have[p.chunk] = p
	var changed: Array[TerraVoxelPiece] = []
	for s: Dictionary in state:
		var ch: Vector2i = s.get("chunk", Vector2i.ZERO)
		var old: TerraVoxelPiece = have.get(ch)
		var has_dens := s.has("d") or s.has("z")
		if old != null:
			have.erase(ch)
			if not old.density.is_empty() and old.rev == int(s.get("rev", -1)):
				continue
			if has_dens:
				if old.set_state(s):
					changed.append(old)
				continue
			if not s.has("base"):
				continue                 # кусок в этом действии не менялся, а плотности в состоянии нет — оставить
			_drop(old)
		if has_dens:
			var p := TerraVoxelPiece.from_state(s)
			if p.density.is_empty():
				p.free()
				continue
			add_piece(t, p)
			changed.append(p)
		elif s.has("base"):
			var lp := TerraVoxelPiece.new()
			lp.chunk = ch
			lp.apron = s.get("apron", 0)
			lp.cell = s["cell"]
			lp.cells = s["cells"]
			lp.corner = s["corner"]
			lp.base = (s["base"] as PackedFloat32Array).duplicate()
			var lo: Array[Dictionary] = []
			for x in s.get("ops", []):
				lo.append((x as Dictionary).duplicate(true))
			lp.ops = lo
			add_piece(t, lp)             # плотность — при подключении (convert_legacy)
	for p: TerraVoxelPiece in have.values():
		_drop(p)
	# сетка — без сверки полос: плотности в состоянии уже согласованы, номера должны остаться прежними
	TerraVoxelPiece.build_batch(changed, {})
	if w != null:
		var ps := pieces_of(t)
		for p in ps:
			p._tiles_moved = false
		for p in changed:
			if not p.columns.is_empty():
				_tiles_to_top(w, p, {}, true)
		for p in ps:
			if not p.is_queued_for_deletion():
				p.seen = tile_heights(w, p)
		flush_parents(w)
	mark_changed(t)


static func _drop(p: TerraVoxelPiece) -> void:
	var par := p.get_parent()
	if par != null:
		par.remove_child(p)
	p.queue_free()


## Кусок объёма — внутренняя часть рельефа (решение 22.12 05:17: один террейн): в дереве сцены не виден, в сцену не
## сохраняется; данные — в папке мира (save_pieces / load_pieces).
static func add_piece(t: Node, p: TerraVoxelPiece) -> void:
	p.name = "Volume_%d_%d" % [p.chunk.x, p.chunk.y]
	p.set_meta(&"terra_internal", true)
	t.add_child(p, true, Node.INTERNAL_MODE_BACK)
	p.owner = null


## Объём рельефа изменён и не сохранён (TerraTerrain.is_dirty).
static func mark_changed(t: Node) -> void:
	t.set_meta(&"terra_volume_dirty", true)


## Сохранить куски объёма в папку мира (мир в памяти — нечего). Файл версии 2: {v: 2, pieces: [{chunk, corner, cells,
## cell, apron, z}]}, z — плотность int16 разностями + ZSTD (TerraVoxelPiece.pack). Замер на кусках пользователя: 1.6 МБ
## на 8 клеток.
static func save_pieces(t: Node) -> Error:
	var w: TerraWorld = t.world
	if w == null or w.dir == "" or not core_ok():
		return OK
	var path := w.dir.path_join(VOLUME_FILE)
	var st := []
	for s: Dictionary in pieces_state(t):
		if not s.has("d") or (s["d"] as PackedFloat32Array).is_empty():
			continue
		st.append({"chunk": s["chunk"], "corner": s["corner"], "cells": s["cells"], "cell": s["cell"], "apron": s["apron"],
			"z": _pack_of(s)})
	var nodes := 0
	for p in pieces_of(t):
		if not p.is_queued_for_deletion():
			nodes += 1
	if st.size() != nodes:
		# у части кусков нет плотности (не переведены, сбой ядра) — файл объёма не трогаем: в нём то, что было
		push_warning("Terra: объём не сохранён — плотность есть у %d кусков из %d" % [st.size(), nodes])
		return OK
	# файл, из которого часть кусков не прочиталась (load_pieces), остаётся рядом — volume_unread.bin
	if t.get_meta(&"terra_volume_unread", false) and FileAccess.file_exists(path):
		var keep_u := w.dir.path_join("volume_unread.bin")
		if not FileAccess.file_exists(keep_u):
			DirAccess.rename_absolute(ProjectSettings.globalize_path(path), ProjectSettings.globalize_path(keep_u))
		t.set_meta(&"terra_volume_unread", false)
	# файл прежнего вида (версия 1: основа и история правок) остаётся рядом — volume_v1.bin
	if t.get_meta(&"terra_volume_v1", false) and FileAccess.file_exists(path):
		var keep := w.dir.path_join("volume_v1.bin")
		if not FileAccess.file_exists(keep):
			DirAccess.rename_absolute(ProjectSettings.globalize_path(path), ProjectSettings.globalize_path(keep))
		t.set_meta(&"terra_volume_v1", false)
	if st.is_empty():
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
		t.set_meta(&"terra_volume_dirty", false)
		return OK
	var f := FileAccess.open_compressed(path, FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return FileAccess.get_open_error()
	f.store_var({"v": 2, "band_cells": TerraVoxelPiece.BAND_CELLS, "pieces": st})
	f.close()
	t.set_meta(&"terra_volume_dirty", false)
	return OK


## Загрузить куски объёма из папки мира (рельеф открыл мир): версия 2 — готовая плотность (без пересчёта правок);
## версия 1 (до V4: основа и история правок) и куски, сохранённые со сценой (обычные потомки рельефа), переводятся в
## плотность один раз — объём после этого помечается несохранённым (файл версии 1 при сохранении остаётся рядом как
## volume_v1.bin). Файл в мире новее сцены: если он есть, узлы сцены убираются. Куски прежнего мира (рельеф открыл
## другой мир) убираются.
static func load_pieces(t: Node) -> void:
	var w: TerraWorld = t.world
	if w == null or not core_ok():
		return
	var legacy: Array = []
	for p in pieces_of(t):
		if p.is_queued_for_deletion():
			continue
		if p.has_meta(&"terra_internal"):
			_drop(p)                     # внутренний кусок — от мира, который был открыт до этого
		else:
			legacy.append(p)
	t.set_meta(&"terra_volume_dirty", false)
	t.set_meta(&"terra_volume_v1", false)
	var st: Array = []
	var have_file := false
	var old_kind := false
	if w.dir != "":
		var path := w.dir.path_join(VOLUME_FILE)
		if FileAccess.file_exists(path):
			var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
			if f != null:
				var v = f.get_var()
				f.close()
				if v is Dictionary and int((v as Dictionary).get("v", 0)) == 2:
					st = (v as Dictionary).get("pieces", [])
					have_file = true
				elif v is Array:
					st = v
					have_file = true
					old_kind = true
					t.set_meta(&"terra_volume_v1", true)
	if not have_file and not legacy.is_empty():
		for p: TerraVoxelPiece in legacy:
			st.append({"chunk": p.chunk, "corner": p.corner, "cells": p.cells, "cell": p.cell, "apron": p.apron,
				"base": p.base, "ops": p.ops})
		old_kind = true
	if st.is_empty() and legacy.is_empty():
		return
	t.set_meta(&"terra_volume_unread", false)
	if have_file and not old_kind:
		# плотность — сразу (restore_pieces её не распаковывает второй раз); запись, у которой решётка не совпала
		# с плотностью (ошибка сохранения до 23.12, см. _pack_of), — восстановить по высотам рельефа
		var good := []
		for s0: Dictionary in st:
			if not s0.has("z"):
				good.append(s0)
				continue
			var d := TerraVoxelPiece.unpack(s0["z"], s0["cells"], TerraVoxelPiece.BAND_CELLS * float(s0["cell"]))
			var s1 := s0.duplicate()
			if d.is_empty():
				s1 = _recover_record(w, s0)
				if s1.is_empty():
					t.set_meta(&"terra_volume_unread", true)
					push_error("Terra: объём — кусок клетки %s в файле %s не читается (решётка не совпала с плотностью) и по высотам рельефа не восстановлен. Файл при следующем сохранении останется рядом как volume_unread.bin." % [
						s0.get("chunk"), path_of_volume(w)])
					continue
				print("Terra: объём — кусок клетки %s: запись решётки в файле не совпала с плотностью (ошибка сохранения до 23.12), восстановлен по высотам рельефа: слоёв %d (в записи было %d), низ %.1f м" % [
					s0.get("chunk"), (s1["cells"] as Vector3i).y, (s0["cells"] as Vector3i).y, (s1["corner"] as Vector3).y])
				old_kind = true          # файл стоит переписать — мир считается несохранённым
			else:
				s1["d"] = d
				s1.erase("z")
			good.append(s1)
		st = good
	for p: TerraVoxelPiece in legacy:
		_drop(p)                         # узлы сцены — прочь: куски — внутренние части рельефа
	restore_pieces(t, st)
	# решётки, выросшие больше нужного (до 23.12 — на блок за кадр мазка «Поднять» рядом со столбцом, залитым до верха
	# решётки; шар объёмного сглаживания), — обрезать: лишние слои — время каждой правки. От двух блоков (16 м);
	# мир от этого несохранённым не считается (сохранится обрезанным при следующей записи объёма)
	var trimmed: Array[TerraVoxelPiece] = []
	var layers := 0
	for p in pieces_of(t):
		if p.is_queued_for_deletion() or p.density.is_empty():
			continue
		var ny := p.cells.y
		if p.trim_y(2 * TerraVoxelPiece.BLOCK):
			trimmed.append(p)
			layers += ny - p.cells.y
	if not trimmed.is_empty():
		TerraVoxelPiece.build_batch(trimmed, {})
		print("Terra: объём — у %d кусков убраны лишние слои решётки (%d слоёв по %.1f м)" % [trimmed.size(), layers,
			trimmed[0].cell])
	t.set_meta(&"terra_volume_dirty", old_kind)


static func path_of_volume(w: TerraWorld) -> String:
	return w.dir.path_join(VOLUME_FILE) if w != null else ""


## Запись файла объёма, у которой число слоёв решётки не совпало со сжатой плотностью (ошибка сохранения до 23.12:
## решётка в записи — после роста, плотность — до него; см. _pack_of). Плотность цела; неизвестно, сколько слоёв
## добавилось снизу. Решётка растёт и обрезается целыми блоками (TerraVoxelPiece.BLOCK), поэтому вариантов немного:
## берётся тот, при котором верх объёма совпадает с высотами тайлов клетки (в клетке с объёмом тайлы — его верх).
## → исправленная запись с плотностью ("d") или {} (не совпал ни один вариант).
static func _recover_record(w: TerraWorld, s: Dictionary) -> Dictionary:
	var c := TerraVoxelPiece.core()
	if c == null or w == null or not s.has("z"):
		return {}
	var cs: Vector3i = s["cells"]
	var cell: float = s["cell"]
	var corner: Vector3 = s["corner"]
	var ap: int = s.get("apron", 0)
	var d := TerraVoxelPiece.unpack_layers(s["z"], cs, TerraVoxelPiece.BAND_CELLS * cell)
	var layer := (cs.x + 1) * (cs.z + 1)
	if d.is_empty() or layer <= 0:
		return {}
	var ny := d.size() / layer - 1
	var diff := cs.y - ny                # > 0 — решётка в записи больше плотности (выросла), < 0 — меньше (обрезана)
	if ny < 1 or diff == 0:
		return {}
	# высоты тайлов в узлах ядра клетки (каждый четвёртый)
	var pts := []
	for k in range(ap, cs.z - ap + 1, 4):
		for i in range(ap, cs.x - ap + 1, 4):
			pts.append([k * (cs.x + 1) + i, w.height_at(corner.x + i * cell, corner.z + k * cell, 0)])
	var step := TerraVoxelPiece.BLOCK if absi(diff) % TerraVoxelPiece.BLOCK == 0 else 1
	var best := INF
	var second := INF
	var best_y := corner.y
	for a in range(0, absi(diff) + 1, step):
		var y0 := corner.y + signf(diff) * a * cell
		var col: Dictionary = c.call("voxel_columns", d, Vector3i(cs.x, ny, cs.z), cell, y0)
		var top: PackedFloat32Array = col.get("top", PackedFloat32Array())
		if top.size() != layer:
			continue
		var ltop := y0 + ny * cell
		var sum := 0.0
		var n := 0
		for e in pts:
			var v := top[e[0]]
			if is_nan(v) or is_nan(e[1]) or v > ltop - 0.5 * cell:
				continue
			sum += absf(v - float(e[1]))
			n += 1
		if n < 16:
			continue
		var err := sum / n
		if err < best:
			second = best
			best = err
			best_y = y0
		elif err < second:
			second = err
	# совпадение: в среднем ближе 0.5 м, и следующий вариант заметно хуже (варианты отличаются на блок — 8 м)
	if best > 0.5 or second - best < 1.0:
		return {}
	var out := s.duplicate()
	out["cells"] = Vector3i(cs.x, ny, cs.z)
	out["corner"] = Vector3(corner.x, best_y, corner.z)
	out["d"] = d
	out.erase("z")
	return out


## Убрать куски, в ядре которых не осталось ни воздуха под верхом (полость засыпана), ни отвесных стенок: клетка снова
## обычная, результат — в высотах тайлов (их поверхность та же с точностью 0.25 м). force — убрать все. Вызывается
## после прохода фигурой и после мазка, который мог закрыть полость.
static func merge(t: Node, snap: Dictionary = {}, force := false) -> Dictionary:
	var w: TerraWorld = t.world
	if w == null:
		return {"merged": 0, "kept": 0}
	var merged := 0
	var kept := 0
	var gone := AABB()
	for p: TerraVoxelPiece in pieces_of(t):
		if p.is_queued_for_deletion():
			continue
		var remove := force
		if not force:
			if p.density.is_empty() or p.columns.is_empty():
				kept += 1
				continue
			if p.volume_columns(roundi(w.spacing / p.cell)) >= KEEP_COLUMNS:
				kept += 1
				continue
			remove = true
		if remove:
			if not p.columns.is_empty():
				_tiles_to_top(w, p, snap)
			gone = p.box() if merged == 0 else gone.merge(p.box())
			_drop(p)
			merged += 1
	if merged > 0:
		mark_changed(t)
		reseen(t, gone.grow(APRON))
	flush_parents(w)
	return {"merged": merged, "kept": kept}


## Высоты тайлов в ядре куска = верх его объёма. light — без снимка отмены. → была ли запись.
static func _tiles_to_top(w: TerraWorld, p: TerraVoxelPiece, snap: Dictionary, light := false) -> bool:
	if p.columns.is_empty():
		return false
	var sub := roundi(w.spacing / p.cell)
	if sub < 1 or absf(sub * p.cell - w.spacing) > 1e-4:
		return false
	var a := p.apron
	var sx := p.cells.x + 1
	var top: PackedFloat32Array = p.columns["top"]
	var ytop := p.corner.y + (p.cells.y - 0.5) * p.cell
	var reg := TerraAreaOps.region_of(w, 0, Rect2(p.corner.x, p.corner.z, p.cells.x * p.cell, p.cells.z * p.cell))
	var ctx := TerraAreaOps.gather(w, reg)
	var hv: PackedFloat32Array = ctx["hv"]
	var gw: int = reg["w"]
	var gh: int = reg["h"]
	var dh := PackedFloat32Array()
	dh.resize(hv.size())
	var gi0 := roundi(p.corner.x / p.cell)
	var gk0 := roundi(p.corner.z / p.cell)
	var any := false
	for kz in gh:
		for kx in gw:
			var i := (int(reg["rgx0"]) + kx) * sub - gi0
			var k := (int(reg["rgz0"]) + kz) * sub - gk0
			if i < a or k < a or i > p.cells.x - a or k > p.cells.z - a:
				continue
			var tv := top[k * sx + i]
			if is_nan(tv) or tv >= ytop or is_nan(hv[kz * gw + kx]):
				continue
			if absf(tv - hv[kz * gw + kx]) > 0.02:
				dh[kz * gw + kx] = tv - hv[kz * gw + kx]
				any = true
	if not any:
		return false
	# запись — своя (не TerraAreaOps.commit): тот пересчитывает грубые уровни пирамиды на каждую запись (десятки мс),
	# а куски пишут свои клетки по нескольку раз за кадр мазка — «жуткие тормоза» (проба 22.12 07:07; замер на
	# сервере — 0.8 с на кадр). Грубые уровни — один раз, flush_parents. light — без снимка отмены.
	var core := TerraVoxelPiece.core()
	var m := w.n - 1
	var tiles: Array = ctx["tiles"]
	var coords: PackedInt64Array = ctx["coords"]
	if not light and not snap.has("before"):
		snap["before"] = {}
		snap["after"] = {}
	writing = true
	for q in tiles.size():
		var tl: TerraTile = tiles[q]
		var key := tl.key()
		if not light and not (snap["before"] as Dictionary).has(key):
			snap["before"][key] = {"h": tl.heights.duplicate(), "s": tl.sediment.duplicate()}
		tl.heights = core.call("region_add", tl.heights, w.n, coords[q * 2] * m, coords[q * 2 + 1] * m, 1, dh, gw, gh,
			reg["rgx0"], reg["rgz0"])
		w.mark_dirty(tl)
		_parents[tl.coord] = true
		if not light:
			snap["after"][key] = {"h": tl.heights.duplicate(), "s": tl.sediment.duplicate()}
	writing = false
	return true


## Тайлы уровня 0, у которых после записей кусков не пересчитаны грубые уровни пирамиды.
static var _parents := {}


static func flush_parents(w: TerraWorld) -> void:
	if _parents.is_empty() or w == null:
		return
	var coords := _parents.keys()
	_parents = {}
	w.update_parents(0, coords)


## Луч из локальной точки сцены: рельеф (t.raycast_local) и куски объёма — ближайшее; попадание в рельеф там, где он
## вырезан (клетка с объёмом — рисует кусок), не считается. → локальная точка (Vector3) или null.
static func raycast(t: Node, from: Vector3, dir: Vector3, max_dist: float) -> Variant:
	last_hit_piece = false
	last_hit_inner = false
	var hit = t.raycast_local(from, dir, max_dist)
	var ps := pieces_of(t)
	if ps.is_empty():
		return hit
	var wf: PackedFloat64Array = t.local_to_world(from)
	var wfrom := Vector3(wf[0], wf[1], wf[2])
	var best := INF
	var best_p := Vector3.ZERO
	if hit != null:
		var wh: PackedFloat64Array = t.local_to_world(hit)
		var sp: float = t.world.spacing
		if not t.world.is_hole(roundi(wh[0] / sp), roundi(wh[2] / sp)):
			best = from.distance_to(hit)
			best_p = hit
	var dn := dir.normalized()
	for p in ps:
		var bx := p.box()
		# луч рядом с коробкой куска?
		var seg := bx.intersects_segment(wfrom, wfrom + dn * minf(max_dist, best if best < INF else max_dist))
		if seg == null and not bx.has_point(wfrom):
			continue
		var r := p.raycast(wfrom, dn, minf(max_dist, best + 1.0))
		if not r.is_empty() and float(r["t"]) < best:
			best = r["t"]
			best_p = from + dn * best
			last_hit_piece = true
			last_hit_inner = p.is_inner(wfrom + dn * best)
	return best_p if best < INF else null
