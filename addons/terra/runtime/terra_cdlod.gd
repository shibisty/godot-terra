@tool
class_name TerraCDLOD
extends RefCounted
## TS2: выбор узлов сетки рельефа по CDLOD (Strugar 2009, «Continuous Distance-Dependent Level of Detail»).
## Узел уровня q — квадрат G×G ячеек с шагом spacing·2^q (шаг совпадает с шагом данных уровня q пирамиды),
## узлы выровнены по сетке мира (float64). Дальность уровня R_q = lod_k · (размер узла q). Узел рисуется на своём
## уровне, если ближе R_{q−1} нет его частей; четверти, которые дальше R_{q−1}, рисуются «детьми» с морфингом 1
## (= геометрия уровня q) — так переходы без трещин: вершины в зоне морфинга [morph_frac·R_q, R_q] плавно
## съезжают на сетку уровня q+1, а высоты уровня q в чётных узлах — это и есть высоты q+1 (децимация).
## Расстояние — по горизонтали и по высоте камеры над землёй под ней (cam_h) — одинаково здесь и в шейдере.

var grid := 32                 ## ячеек на стороне узла (сетка вершин (G+1)²)
var lod_k := 3.0               ## R_q = lod_k · G · шаг_q (≥ 3 при morph_frac 0.75 — без трещин, см. test_cdlod)
var morph_frac := 0.75         ## морфинг начинается с этой доли R_q
var min_level := 0
var max_level := 11
var spacing := 1.0             ## шаг уровня 0, м
var max_nodes := 4096

## Результат: массив [x0, z0 (мир, м, float64), размер, уровень данных, начало морфинга, конец морфинга, ячеек].
## Четверть родителя (ребёнок дальше своей дальности) рисуется на уровне РОДИТЕЛЯ: размер ребёнка, данные,
## дальности и шаг сетки родителя (ячеек G/2) — как в CDLOD; иначе на кромке с соседом того же уровня трещина.
var nodes: Array = []
var visited := 0


func node_size(q: int) -> float:
	return float(grid) * spacing * float(1 << q)


func range_of(q: int) -> float:
	return lod_k * node_size(q)


## cam_x/cam_z — мир (м, float64), cam_h — высота камеры над землёй (м). frustum — Array[Plane] в локальных
## координатах (как Camera3D.get_frustum()), origin_x/z — начало (локальные = мир − начало); пусто — без отсечения.
## h_lo/h_hi — диапазон высот для отсечения.
func select(cam_x: float, cam_z: float, cam_h: float, frustum: Array = [], origin_x := 0.0, origin_z := 0.0,
		h_lo := -12000.0, h_hi := 12000.0) -> Array:
	nodes.clear()
	visited = 0
	var top := max_level
	var s := node_size(top)
	var r := range_of(top)
	var ix0 := floori((cam_x - r) / s)
	var ix1 := floori((cam_x + r) / s)
	var iz0 := floori((cam_z - r) / s)
	var iz1 := floori((cam_z + r) / s)
	for iz in range(iz0, iz1 + 1):
		for ix in range(ix0, ix1 + 1):
			if not _select(top, ix, iz, cam_x, cam_z, cam_h, frustum, origin_x, origin_z, h_lo, h_hi):
				pass   # самый верхний уровень дальше своей дальности — не рисуется (горизонт)
	return nodes


func _dist(q: int, ix: int, iz: int, cx: float, cz: float, ch: float) -> float:
	var s := node_size(q)
	var x0 := float(ix) * s
	var z0 := float(iz) * s
	var dx := maxf(maxf(x0 - cx, cx - (x0 + s)), 0.0)
	var dz := maxf(maxf(z0 - cz, cz - (z0 + s)), 0.0)
	return sqrt(dx * dx + dz * dz + ch * ch)


func _visible(q: int, ix: int, iz: int, frustum: Array, ox: float, oz: float, lo: float, hi: float) -> bool:
	if frustum.is_empty():
		return true
	var s := node_size(q)
	var x0 := float(ix) * s - ox
	var z0 := float(iz) * s - oz
	for p in frustum:
		var pl: Plane = p
		# ближайший к «внутренней» стороне угол коробки: если и он снаружи — коробка снаружи
		var vx := x0 if pl.normal.x > 0.0 else x0 + s
		var vy := lo if pl.normal.y > 0.0 else hi
		var vz := z0 if pl.normal.z > 0.0 else z0 + s
		if pl.distance_to(Vector3(vx, vy, vz)) > 0.0:
			return false
	return true


func _add(q_data: int, x0: float, z0: float, size: float, cells: int) -> void:
	if nodes.size() >= max_nodes:
		return
	var r := range_of(q_data)
	nodes.append([x0, z0, size, q_data, r * morph_frac, r, cells])


## false — узел дальше своей дальности (его рисует родитель).
func _select(q: int, ix: int, iz: int, cx: float, cz: float, ch: float, fr: Array, ox: float, oz: float,
		lo: float, hi: float) -> bool:
	visited += 1
	if _dist(q, ix, iz, cx, cz, ch) > range_of(q):
		return false
	if not _visible(q, ix, iz, fr, ox, oz, lo, hi):
		return true
	var s := node_size(q)
	if q <= min_level or _dist(q, ix, iz, cx, cz, ch) > range_of(q - 1):
		_add(q, float(ix) * s, float(iz) * s, s, grid)
		return true
	for j in 2:
		for i in 2:
			var cix := ix * 2 + i
			var ciz := iz * 2 + j
			if not _select(q - 1, cix, ciz, cx, cz, ch, fr, ox, oz, lo, hi):
				# четверть дальше R_{q−1}: рисуется на уровне q (данные, дальности, шаг сетки q — ячеек G/2)
				var cs := node_size(q - 1)
				_add(q, float(cix) * cs, float(ciz) * cs, cs, grid / 2)
	return true


## Буфер экземпляров MultiMesh (16 float на узел, локальные координаты: мир − начало) — C++ (terracore), если
## есть, иначе select() на GDScript. Возвращает буфер ровно на число узлов.
func select_buffer(cam_x: float, cam_z: float, cam_h: float, frustum: Array, origin_x: float, origin_z: float,
		h_lo: float, h_hi: float) -> PackedFloat32Array:
	var c := TerraNative.core()
	if c != null:
		var fr := PackedFloat32Array()
		for p in frustum:
			var pl: Plane = p
			fr.append_array([pl.normal.x, pl.normal.y, pl.normal.z, pl.d])
		var a := PackedFloat64Array([cam_x, cam_z, cam_h, origin_x, origin_z, h_lo, h_hi, grid, lod_k, morph_frac,
			spacing, min_level, max_level, max_nodes])
		return c.call("cdlod_select", a, fr)
	select(cam_x, cam_z, cam_h, frustum, origin_x, origin_z, h_lo, h_hi)
	return to_buffer(origin_x, origin_z)


func to_buffer(origin_x: float, origin_z: float) -> PackedFloat32Array:
	var buf := PackedFloat32Array()
	buf.resize(nodes.size() * 16)
	for i in nodes.size():
		var nd: Array = nodes[i]
		var o := i * 16
		buf[o] = nd[2]
		buf[o + 3] = float(nd[0]) - origin_x
		buf[o + 5] = 1.0
		buf[o + 10] = nd[2]
		buf[o + 11] = float(nd[1]) - origin_z
		buf[o + 12] = float(nd[3])
		buf[o + 13] = nd[4]
		buf[o + 14] = nd[5]
		buf[o + 15] = float(nd[6])
	return buf
