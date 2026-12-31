extends "res://tests/terra/framework/test_case.gd"
## WT0 (порт Mariner) W8: сетка моря по экрану (OceanGrid - раскладка колец, меш и копия вершинного шейдера grid_place).
## Проверяется: бюджет вершин по качеству, раскладка колец, снап центра, нет дыр (T-стыки закрыты схлопыванием -
## площадь треугольников = площадь области), нет перехлёстов, плотность без скачков на границах уровней,
## смена октавы масштаба и сдвиг центра меша невидимы (те же треугольники), непрерывность при движении камеры,
## размер клетки на экране не больше заданного при разных высотах и углах обзора.

const BUDGET := [160000, 300000, 450000, 700000]   ## вершин на качество (Low..Ultra)

## Меш поменьше для полных проверок (тот же алгоритм; клетка 12 пикселей - ~48 тыс. вершин).
const TEST_PX := 12.0
const TEST_S_MIN := 0.2


func _test_grid() -> Dictionary:
	var c := OceanGrid.coef(TEST_PX, OceanGrid.REF_FOV, OceanGrid.REF_H)
	var w := OceanGrid.layout(c)
	var cnt := OceanGrid.count(w)
	return {"quality": -1, "px": TEST_PX, "s_min": TEST_S_MIN, "c": c, "widths": w, "verts": cnt.x, "tris": cnt.y,
		"arrays": OceanGrid.build_arrays(w)}


var _tg: Dictionary


func before_all() -> void:
	_tg = _test_grid()


## Места всех вершин (q) и шаг.
func _place_all(verts: PackedVector3Array, st: Dictionary, center: Vector2) -> Array:
	var pq := PackedVector2Array()
	pq.resize(verts.size())
	var se := PackedFloat32Array()
	se.resize(verts.size())
	for i in verts.size():
		var r := OceanGrid.place_core(verts[i], st, center)
		pq[i] = Vector2(r.x, r.y)
		se[i] = r.z
	return [pq, se]


func _area2(a: Vector2, b: Vector2, d: Vector2) -> float:
	return (b.x - a.x) * (d.y - a.y) - (b.y - a.y) * (d.x - a.x)


## Невырожденные треугольники колец (без юбки) в квадрате |x - cam|∞ < r (базовые шаги): центр -> удвоенная площадь.
func _tri_set(pq: PackedVector2Array, idx: PackedInt32Array, n_ring_tris: int, cam: Vector2, r: float) -> Dictionary:
	var out := {}
	for t in n_ring_tris:
		var a := pq[idx[3 * t]]
		var b := pq[idx[3 * t + 1]]
		var d := pq[idx[3 * t + 2]]
		var ar := _area2(a, b, d)
		if absf(ar) < 1e-9:
			continue
		var m := maxf(maxf(absf(a.x - cam.x), absf(a.y - cam.y)), maxf(maxf(absf(b.x - cam.x), absf(b.y - cam.y)), maxf(absf(d.x - cam.x), absf(d.y - cam.y))))
		if m >= r:
			continue
		# центр - по упорядоченным вершинам (одинаковые треугольники дают бит в бит тот же ключ)
		var p := [a, b, d]
		p.sort()
		out[(p[0] + p[1] + p[2]) / 3.0] = absf(ar)
	return out


func _ring_tris(g: Dictionary) -> int:
	var w: PackedInt32Array = g["widths"]
	var jl := w.size() - 1
	return int(g["tris"]) - 2 * 8 * w[jl] / (1 << jl)


func test_budget_per_quality() -> void:
	var line := ""
	for q in 4:
		var g := OceanGrid.make(q, false)
		var w: PackedInt32Array = g["widths"]
		line += " %s: %d px, %d rings, %d verts, %d tris;" % [["Low", "Medium", "High", "Ultra"][q], int(g["px"]), w.size(), g["verts"], g["tris"]]
		assert_lt(float(g["verts"]), float(BUDGET[q]), "quality %d over vertex budget" % q)
		if q > 0:
			assert_gt(float(g["verts"]), float(OceanGrid.make(q - 1, false)["verts"]), "denser with quality")
	print("  ocean grid:" + line)
	# прежняя сетка - 385² = 148 тыс. вершин: High - в 2-4 раза больше
	var hi := float(OceanGrid.make(2, false)["verts"])
	assert_between(hi / 148225.0, 2.0, 4.0)


func test_layout_rings() -> void:
	for q in 4:
		var c := OceanGrid.mesh_coef(q)
		var w := OceanGrid.layout(c)
		for j in w.size():
			assert_eq(w[j] % (1 << (j + 1)), 0, "ring %d edge on the next lattice" % j)
			if j > 0:
				assert_true(w[j] >= w[j - 1] + 2 * (1 << j), "ring %d at least 2 cells wide" % j)
				# у внутреннего края (с запасом снапа) λ >= j на любой высоте октавы
				assert_true(OceanGrid.lam_min_units(float(w[j - 1] - 1 - (1 << j)), c, OceanGrid.ANISO) >= float(j) - 1e-9)
		assert_true(float(w[w.size() - 1]) * c >= OceanGrid.REACH, "rings reach 512 h")


func test_mesh_arrays() -> void:
	var a: Array = _tg["arrays"]
	var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX]
	assert_eq(v.size(), int(_tg["verts"]))
	assert_eq(idx.size(), int(_tg["tris"]) * 3)
	var bad := 0
	var bad_col := 0
	var nr := _ring_tris(_tg)
	for t in idx.size() / 3:
		var i0 := idx[3 * t]
		var i1 := idx[3 * t + 1]
		var i2 := idx[3 * t + 2]
		if i0 == i1 or i1 == i2 or i0 == i2 or maxi(i0, maxi(i1, i2)) >= v.size():
			bad += 1
		if t < nr:
			var c0 := OceanGrid.corner(v[i0])
			var c1 := OceanGrid.corner(v[i1])
			var c2 := OceanGrid.corner(v[i2])
			if c0 == c1 or c1 == c2 or c0 == c2:
				bad_col += 1
	assert_eq(bad, 0, "valid triangles")
	assert_eq(bad_col, 0, "wireframe 3-colouring valid in every ring triangle")


func test_center_snap_margin() -> void:
	var g := OceanGrid.make(2, false)
	for cam in [Vector3(12.345, 30.0, -77.7), Vector3(-5.0e4, 300.0, 9.0e4), Vector3(0.0, 2.0, 0.0)]:
		var st := OceanGrid.frame_state(g, cam, 0.0, g["c"])
		var b := float(1 << int(st["k"]))
		var ctr: Vector2 = st["center"]
		assert_near(fposmod(ctr.x / b, 1.0), 0.5, 1e-9, "center on half a mesh unit")
		assert_near(fposmod(ctr.y / b, 1.0), 0.5, 1e-9)
		assert_true(absf(ctr.x - (st["cam"] as Vector2).x) <= b and absf(ctr.y - (st["cam"] as Vector2).y) <= b)


## Нет дыр и перехлёстов: сумма площадей треугольников колец = площади многоугольника внешней границы (T-стыки
## между кольцами закрыты схлопыванием); ни одного вывернутого треугольника; плотность в треугольнике без скачков.
func test_no_gaps_no_folds() -> void:
	var a: Array = _tg["arrays"]
	var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX]
	var nr := _ring_tris(_tg)
	var w: PackedInt32Array = _tg["widths"]
	var jl := w.size() - 1
	var per := 8 * w[jl] / (1 << jl)
	var loop0 := v.size() - 2 * per             # копии внешней границы (юбка) - по порядку
	var h0: float = _tg["s_min"] / _tg["c"]
	for cam in [Vector3(1234.5, 2.0, -876.25), Vector3(-3.1e4, h0 * 1.37, 2.2e4), Vector3(77.0, -h0 * 3.3, 5.0),
			Vector3(9.0e4, h0 * 21.0, -1.3e5)]:
		var st := OceanGrid.frame_state(_tg, cam, 0.0, _tg["c"])
		var r := _place_all(v, st, st["center"])
		var pq: PackedVector2Array = r[0]
		var se: PackedFloat32Array = r[1]
		var tot := 0.0
		var folds := 0
		var jump := 1.0
		for t in nr:
			var i0 := idx[3 * t]
			var i1 := idx[3 * t + 1]
			var i2 := idx[3 * t + 2]
			var ar := _area2(pq[i0], pq[i1], pq[i2])
			if ar < -1e-9:
				folds += 1
			tot += ar
			if ar > 1e-9:
				jump = maxf(jump, maxf(se[i0], maxf(se[i1], se[i2])) / minf(se[i0], minf(se[i1], se[i2])))
		var poly := 0.0
		for i in per:
			var p0 := pq[loop0 + i]
			var p1 := pq[loop0 + (i + 1) % per]
			poly += p0.x * p1.y - p1.x * p0.y
		assert_eq(folds, 0, "no folded triangles at h=%.1f" % cam.y)
		assert_near(tot / poly, 1.0, 1e-9, "no gaps/overlaps at h=%.1f" % cam.y)
		# геоморф: в одном треугольнике шаг не меняется вдвое (границы уровней не видны; у настоящих пресетов
		# отношение меньше: Low <= 1.55, High <= 1.31 - у тестовой сетки клетка 12 пикселей, переходы резче)
		assert_lt(jump, 1.95, "spacing ratio inside a triangle at h=%.1f" % cam.y)


## Смена октавы масштаба меша K (камера проходит высоту h0·2^(K+1)) и сдвиг центра меша на шаг - видимая
## поверхность та же: одинаковые наборы треугольников (меш не грубее λ ни на одной высоте октавы).
func test_octave_switch_and_recenter_invisible() -> void:
	var a: Array = _tg["arrays"]
	var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX]
	var nr := _ring_tris(_tg)
	var w: PackedInt32Array = _tg["widths"]
	var h0: float = _tg["s_min"] / _tg["c"]
	for k in [0, 2]:
		var cam := Vector3(321.7, h0 * float(1 << (k + 1)), -4567.8)
		var s0 := OceanGrid.frame_state(_tg, cam, 0.0, _tg["c"], k)
		var s1 := OceanGrid.frame_state(_tg, cam, 0.0, _tg["c"], k + 1)
		var rad := float(w[w.size() - 1]) * float(1 << k) * 0.4
		var t0 := _tri_set(_place_all(v, s0, s0["center"])[0], idx, nr, s0["cam"], rad)
		var t1 := _tri_set(_place_all(v, s1, s1["center"])[0], idx, nr, s1["cam"], rad)
		var diff := 0
		for key in t0:
			if not t1.has(key):
				diff += 1
		assert_gt(float(t0.size()), 1000.0)
		assert_eq(t0.size(), t1.size(), "K %d -> %d: same triangle count" % [k, k + 1])
		assert_eq(diff, 0, "K %d -> %d: same triangles" % [k, k + 1])
	# сдвиг центра меша на шаг (камера перешла клетку меша)
	var camr := Vector3(55.5, h0 * 2.7, 66.6)
	var st := OceanGrid.frame_state(_tg, camr, 0.0, _tg["c"])
	var b := float(1 << int(st["k"]))
	var rad2 := float(w[w.size() - 1]) * b * 0.4
	var ta := _tri_set(_place_all(v, st, st["center"])[0], idx, nr, st["cam"], rad2)
	var tb := _tri_set(_place_all(v, st, (st["center"] as Vector2) + Vector2(b, -b))[0], idx, nr, st["cam"], rad2)
	var dd := 0
	for key in ta:
		if not tb.has(key):
			dd += 1
	assert_eq(ta.size(), tb.size())
	assert_eq(dd, 0, "recentred mesh gives the same surface")


## Непрерывность: камера сдвигается на 5 см (вверх/вниз и вбок) - вершины сдвигаются на доли шага (геоморф), без
## скачков; прошлый кадр (E1) берёт ту же точку - место вершины не зависит от времени.
func test_continuity_small_moves() -> void:
	var g := OceanGrid.make(0)       # настоящий меш Low (самый крупный c - самые резкие переходы)
	var v: PackedVector3Array = g["arrays"][Mesh.ARRAY_VERTEX]
	var h0: float = g["s_min"] / g["c"]
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	for hb in [3.0, h0 * 1.6, h0 * 9.0]:
		var cam := Vector3(500.3, hb, 200.1)
		var st := OceanGrid.frame_state(g, cam, 0.0, g["c"])
		var base := []
		for i in range(0, v.size(), 37):
			base.append(OceanGrid.place_core(v[i], st, st["center"]))
		var worst := 0.0
		for t in 4:
			var cam2 := cam + Vector3(rng.randfn(0.0, 0.05), rng.randfn(0.0, 0.05), rng.randfn(0.0, 0.05))
			var st2 := OceanGrid.frame_state(g, cam2, 0.0, g["c"])
			st2["center"] = st["center"]
			st2["k"] = st["k"]
			var n := 0
			for i in range(0, v.size(), 37):
				var r0: Vector4 = base[n]
				n += 1
				var r1 := OceanGrid.place_core(v[i], st2, st["center"])
				var mv := maxf(absf(r1.x - r0.x), absf(r1.y - r0.y)) * float(g["s_min"])
				worst = maxf(worst, mv / r0.z)
		assert_lt(worst, 0.1, "5 cm camera move moves vertices < 10%% of a cell (h=%.1f)" % hb)


## Размер клетки на экране: шаг вершины не больше желаемого s*(d) (вертикаль <= P пикселей, ширина <= A·P) при
## высотах 2-400 м и углах обзора 40-90°; при узком угле (бинокль) - по c меша (клетки крупнее P - бюджет).
func test_projected_cell_size() -> void:
	var g := OceanGrid.make(2)
	var v: PackedVector3Array = g["arrays"][Mesh.ARRAY_VERTEX]
	var px: float = g["px"]
	var s_min: float = g["s_min"]
	var lines := ""
	for fov in [40.0, 72.0, 90.0]:
		var c_fov := OceanGrid.coef(px, fov, 1080.0)
		for h in [2.0, 10.0, 30.0, 100.0, 400.0]:
			var cam := Vector3(17.0, h, -3.0)
			var st := OceanGrid.frame_state(g, cam, 0.0, c_fov)
			var c_used: float = st["c"]
			var he: float = st["h"]
			var worst := 0.0
			var worst_v := 0.0
			var worst_l := 0.0
			for i in range(0, v.size(), 61):
				var r := OceanGrid.place_core(v[i], st, st["center"])
				if r.w < 0.0:
					continue
				var wv: Vector2 = (Vector2(r.x, r.y) - (st["cam"] as Vector2)) * s_min
				var rr := wv.length()
				var tgt := maxf(OceanGrid.target_spacing(rr, he, c_used), s_min)
				worst = maxf(worst, r.z / tgt)
				if tgt > s_min * 1.5:
					# на экране, в долях P пикселей: по вертикали (ракурс; высота не ниже h0 - ниже плотность как с
					# h0, гуще нужного) и по ширине (не больше A·P)
					var de := sqrt(rr * rr + he * he)
					worst_v = maxf(worst_v, r.z * (he / de) / de / c_used)
					var d := sqrt(rr * rr + h * h)
					worst_l = maxf(worst_l, r.z / d / c_used / OceanGrid.ANISO)
			assert_lt(worst, 1.3, "spacing <= target (fov %d, h %d)" % [int(fov), int(h)])
			assert_lt(worst_v, 1.3, "vertical cell size <= P px (fov %d, h %d)" % [int(fov), int(h)])
			assert_lt(worst_l, 1.3, "cell width <= A*P px (fov %d, h %d)" % [int(fov), int(h)])
			lines += " %d°/%dm:%.2f" % [int(fov), int(h), worst]
	print("  ocean grid spacing/target (worst):" + lines)


## Шаг на расстояниях для документации (High, 72°, 1080p).
func test_print_spacing_table() -> void:
	var g := OceanGrid.make(2, false)
	var c := OceanGrid.coef(float(g["px"]), 72.0, 1080.0)
	var h0: float = g["s_min"] / g["c"]
	for h in [2.0, 10.0, 30.0, 100.0, 400.0]:
		var line := "  h %3d m:" % int(h)
		for r in [0.0, 10.0, 30.0, 100.0, 300.0, 1000.0, 3000.0]:
			line += " %d m %.2f;" % [int(r), maxf(OceanGrid.target_spacing(r, maxf(h, h0), maxf(c, g["c"])), g["s_min"])]
		print(line)
	assert_true(true)
