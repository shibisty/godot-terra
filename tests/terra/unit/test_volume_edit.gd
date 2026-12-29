extends "res://tests/terra/framework/test_case.gd"
## V3–V4: правка объёмом (TerraVolumeEdit, TerraVoxelPiece): яма — только высоты; тоннель под землёй — кусок, верх
## прежний; ниша в обрыве — кусок и дыра в рельефе; второй отпечаток — в тот же кусок; отмена — побитово.
## V4 (claude/terra_volume_v4_plan.md): кусок — готовая плотность без истории правок; кисти рельефа над объёмом —
## разницей высот (ядро op 5); хранение и отмена — сжатая плотность.

const N := 257


class FakeTerrain extends Node3D:
	var world: TerraWorld

	func areas() -> Array:
		return []


var _free_later: Array[Node] = []


func before_each() -> void:
	if not ClassDB.class_exists(&"TerraCore"):
		skip("terracore not loaded")


func after_each() -> void:
	for n in _free_later:
		if is_instance_valid(n):
			n.queue_free()
	_free_later.clear()


func _terrain(hfun: Callable) -> FakeTerrain:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 3})
	for tz: int in [-1, 0]:
		for tx: int in [-1, 0]:
			var t := w.editable_tile(0, tx, tz)
			var hh := PackedFloat32Array()
			hh.resize(N * N)
			for j in N:
				for i in N:
					hh[j * N + i] = hfun.call(float(tx * (N - 1) + i), float(tz * (N - 1) + j))
			t.heights = hh
			w.mark_dirty(t)
	var ft := FakeTerrain.new()
	ft.world = w
	add_child(ft)
	_free_later.append(ft)
	return ft


func _h(t: FakeTerrain, x: float, z: float) -> float:
	return t.world.height_at(x, z, 0)


func _sphere(op: int, c: Vector3, r: float) -> Dictionary:
	return {"op": op, "shape": 0, "a": c, "r": r, "smooth": 0.2}


## Верх объёма (луч сверху по кускам) в точке (x, z).
func _vol_top(t: FakeTerrain, x: float, z: float) -> float:
	for p in TerraVolumeEdit.pieces_of(t):
		if p.box().has_point(Vector3(x, p.corner.y + 0.5, z)):
			var r: Dictionary = p.raycast(Vector3(x, p.corner.y + p.cells.y * p.cell - 0.01, z), Vector3.DOWN, 1000.0)
			if not r.is_empty():
				return (r["point"] as Vector3).y
	return NAN


func _unique_chunks(ps: Array) -> void:
	var seen := {}
	for p in ps:
		assert_false(seen.has(p.chunk), "one piece per chunk cell %s" % p.chunk)
		seen[p.chunk] = true


## Плотность куска из состояния (как есть или сжатая).
func _dens(s: Dictionary) -> PackedFloat32Array:
	if s.has("d"):
		return s["d"]
	return TerraVoxelPiece.unpack(s["z"], s["cells"], TerraVoxelPiece.BAND_CELLS * float(s["cell"]))


## Те же клетки, решётки и плотности (побитово) — номера плотности (rev) могут быть разными.
func _same_content(a: Array, b: Array) -> bool:
	if a.size() != b.size():
		return false
	for i in a.size():
		var x: Dictionary = a[i]
		var y: Dictionary = b[i]
		if x["chunk"] != y["chunk"] or x["cells"] != y["cells"] or x["corner"] != y["corner"]:
			return false
		if _dens(x) != _dens(y):
			return false
	return true


## Столбцы, чей верх на lim м выше или ниже всех четырёх соседей (в ядрах кусков).
func _lone_columns(t: FakeTerrain, lim: float) -> int:
	var n := 0
	for p in TerraVolumeEdit.pieces_of(t):
		if p.columns.is_empty():
			continue
		var top: PackedFloat32Array = p.columns["top"]
		var sx := p.cells.x + 1
		for k in range(p.apron, p.cells.z - p.apron):
			for i in range(p.apron, p.cells.x - p.apron):
				var c := k * sx + i
				var mx := maxf(maxf(top[c - 1], top[c + 1]), maxf(top[c - sx], top[c + sx]))
				var mn := minf(minf(top[c - 1], top[c + 1]), minf(top[c - sx], top[c + sx]))
				if top[c] > mx + lim or top[c] < mn - lim:
					n += 1
	return n


func test_pit_only_heights() -> void:
	if _res["skip"] != "":
		return
	# пологая чаша (шар r = 6 м на 1.2 м в землю): высоты тайлов передают её точно — куска не остаётся
	var t := _terrain(func(_x, _z): return 5.0)
	var ed := TerraVolumeEdit.new()
	var snap := {}
	var r := ed.apply(t, [_sphere(0, Vector3(3, 9.8, 3), 6.0)], snap)
	print("    shallow pit: %.1f ms, window %s, volume columns %d" % [ed.last["ms"], ed.last["window"], ed.last["gap_columns"]])
	assert_true(r["changed"], "heights changed")
	assert_lt(_h(t, 3, 3), 4.2, "pit dug in the heights")
	assert_near(_h(t, 12, 12), 5.0, 1e-4, "far ground unchanged")
	assert_eq(TerraVolumeEdit.pieces_of(t).size(), 0, "no volume piece for a shallow pit")
	# яма полушаром: у края стенка отвесная — тайлы нарисовали бы её уклоном в целый отсчёт; клетка остаётся объёмом
	# (V4, 22.12: то, чего высоты тайлов не передают, — полость, нависание, отвесная стенка)
	ed.apply(t, [_sphere(0, Vector3(40, 5, 40), 2.5)], snap)
	await frames(2)
	assert_eq(TerraVolumeEdit.pieces_of(t).size(), 1, "pit with a vertical rim stays a volume piece")
	assert_near(_h(t, 40, 40), 2.5, 0.1, "tiles hold the volume top (pit bottom)")
	assert_near(_vol_top(t, 40, 40), 2.5, 0.1, "pit bottom in the volume")
	assert_near(_vol_top(t, 37.3, 40), 5.0, 0.1, "ground right at the rim is intact (crisp rim)")
	# яму выровняли областью до уровня земли (кисть рельефа по объёму) — отвесных стенок не осталось: после merge
	# клетка снова обычная
	TerraVolumeEdit.tile_contract = true           # «Выровнять» тянет к цели (plugin.commit_snapshot ставит это сам)
	TerraAreaOps.flatten(t.world, 0, PackedVector2Array([Vector2(34, 34), Vector2(46, 34), Vector2(46, 46), Vector2(34, 46)]), 0.0, 5.0)
	await frames(3)
	TerraVolumeEdit.tile_contract = false
	assert_near(_vol_top(t, 40, 40), 5.0, 0.02, "pit flattened in the volume")
	assert_eq(_lone_columns(t, 0.5), 0, "no lone columns after flattening the pit")
	var mr := TerraVolumeEdit.merge(t, snap)
	print("    pit flattened: merged %d, kept %d" % [mr["merged"], mr["kept"]])
	assert_eq(TerraVolumeEdit.pieces_of(t).size(), 0, "flattened pit: the cell is plain terrain again")
	assert_near(_h(t, 40, 40), 5.0, 0.02, "…and the tiles hold the flat ground")


func test_tunnel_piece_no_holes() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(_x, _z): return 10.0)
	var ed := TerraVolumeEdit.new()
	ed.apply(t, [{"op": 0, "shape": 1, "a": Vector3(-6, 4, 0), "b": Vector3(6, 4, 0), "r": 1.5, "smooth": 0.2}])
	var ps := TerraVolumeEdit.pieces_of(t)
	assert_gt(ps.size(), 0, "tunnel pieces (%d — by chunk cells)" % ps.size())
	_unique_chunks(ps)
	assert_near(_h(t, 0, 0), 10.0, 1e-3, "top over the tunnel unchanged")
	await frames(2)
	var tris := 0
	for p in ps:
		tris += p.tri_count
	assert_gt(tris, 50, "tunnel walls meshed (%d tris)" % tris)
	# 22.12 05:17: в клетке с объёмом рельеф не рисуется совсем — поверхность (и верх над тоннелем) рисует кусок
	assert_true(t.world.is_hole(0, 0), "cell with the volume: terrain not drawn, the piece draws the whole surface")
	assert_false(t.world.is_hole(100, 100), "terrain drawn in cells without the volume")
	assert_near(_vol_top(t, 0, 0), 10.0, 0.1, "ground over the tunnel is in the piece")
	var hit := {}
	for p in ps:
		if p.box().has_point(Vector3(1, 4, 0)):
			hit = p.raycast(Vector3(1, 4, -0.2), Vector3(0, 0, 1), 10.0)
	assert_false(hit.is_empty(), "ray inside the tunnel hits a wall")


func test_niche_in_cliff_holes_and_undo() -> void:
	if _res["skip"] != "":
		return
	var cliff := func(x, _z): return 14.0 if x < 0.0 else 4.0
	var t := _terrain(cliff)
	var before := {}
	for k in t.world.cached_keys():
		before[k] = t.world.cached_by_key(k).heights.duplicate()
	var st0 := TerraVolumeEdit.pieces_state(t)
	var ed := TerraVolumeEdit.new()
	var snap := {}
	ed.apply(t, [_sphere(0, Vector3(-1.5, 7, 0), 2.5)], snap)
	var n1 := TerraVolumeEdit.pieces_of(t).size()
	ed.apply(t, [_sphere(0, Vector3(-3.5, 7, 0), 2.5)], snap)
	var ps := TerraVolumeEdit.pieces_of(t)
	print("    niche: %.1f ms, window %s, merged %d" % [ed.last["ms"], ed.last["window"], ed.last["merged"]])
	assert_eq(ps.size(), n1, "second dab replaced the pieces of the same cells")
	_unique_chunks(ps)
	await frames(2)
	assert_false(t.world.holes.is_empty(), "niche opens to the side — hole in the terrain")
	assert_true(t.world.is_hole(-2, 0), "hole over the niche")
	assert_false(t.world.is_hole(-100, 0), "no hole in cells without the volume")
	assert_near(_vol_top(t, -2, 0), 14.0, 0.1, "cliff top over the niche kept in the volume")
	# отмена
	if snap.has("before"):
		TerraBrush.apply_snapshot(t.world, snap["before"])
	TerraVolumeEdit.restore_pieces(t, st0)
	await frames(2)
	var same := true
	for k in before:
		same = same and t.world.cached_by_key(k).heights == before[k]
	assert_true(same, "undo restores the tiles exactly")
	assert_eq(TerraVolumeEdit.pieces_of(t).size(), 0, "undo removes the piece")
	assert_true(t.world.holes.is_empty(), "undo removes the holes")


## Копать «столбом» мазком по склону туда и обратно (как кисть: центр — по рельефу до мазка): только высоты, кусков
## и дыр нет, глубина не больше радиуса (второй проход не углубляет), край плавный.
func test_column_dig_stroke() -> void:
	if _res["skip"] != "":
		return
	var slope := func(x, _z): return 20.0 + 0.4 * x
	var t := _terrain(slope)
	var ed := TerraVolumeEdit.new()
	var snap := {}
	var r := 6.0
	var last := Vector3.INF
	var path := []
	for i in 41:
		path.append(Vector3(-20.0 + i, 0, 0))
	for i in 41:
		path.append(Vector3(20.0 - i, 0, 1.0))          # обратно
	var ms := 0.0
	for q in path:
		var c := Vector3(q.x, TerraVolumeEdit.height_before(t.world, snap, q.x, q.z), q.z)
		var op := {"op": 0, "column": 1, "shape": 0, "a": c, "r": r, "smooth": 1.5}
		if last != Vector3.INF:
			op["shape"] = 1
			op["a"] = last
			op["b"] = c
		last = c
		ed.apply(t, [op], snap)
		ms = maxf(ms, ed.last["ms"])
	assert_eq(TerraVolumeEdit.pieces_of(t).size(), 0, "no volume pieces")
	assert_true(t.world.holes.is_empty(), "no holes")
	var deepest := 0.0
	var steep := 0.0
	for x in range(-18, 19):
		var d: float = slope.call(float(x), 0.0) - _h(t, x, 0)
		deepest = maxf(deepest, d)
		steep = maxf(steep, absf(_h(t, x + 1, 0) - _h(t, x, 0)))
	print("    column dig stroke: deepest %.2f m (r %.1f), max step along %.2f m, dab up to %.1f ms" % [deepest, r, steep, ms])
	assert_between(deepest, r - 0.5, r + 1.0, "trench depth ≈ radius (on a 0.4 slope the swept ball reaches ~0.5 m deeper; back pass does not deepen)")
	assert_lt(steep, 1.0, "trench floor smooth along the stroke")


## Фигура объёма: цилиндр r = 2 м, длина 3 м, ось по −X, проходит сквозь обрыв (x < 0 — 14 м, дальше 4 м) на высоте
## 7 м — тоннель: верх обрыва над ним цел, кусок, дыра у входа; конус — сужается.
func test_cutter_cylinder_through_cliff() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(x, _z): return 14.0 if x < 0.0 else 4.0)
	var c := TerraVolumeCutter.new()
	t.add_child(c)
	_free_later.append(c)
	c.shape = TerraVolumeCutter.Shape.CYLINDER
	c.radius = 2.0
	c.length = 3.0
	c.rough = 0.0
	# ось −Z узла → −X мира: поворот на +90° вокруг Y
	var a := Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(4.0, 7.0, 0.0))
	var b := Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(-10.0, 7.0, 0.0))
	var ops := c.sweep_ops(a, b)
	assert_gt(ops.size(), 5, "sweep makes several stamps (%d)" % ops.size())
	assert_eq(int(ops[0]["shape"]), 4, "cylinder = capped cone op")
	var ed := TerraVolumeEdit.new()
	var t0 := Time.get_ticks_msec()
	ed.apply(t, ops, {})
	print("    cutter: %d stamps, %d ms, window %s" % [ops.size(), Time.get_ticks_msec() - t0, ed.last["window"]])
	await frames(2)
	assert_gt(TerraVolumeEdit.pieces_of(t).size(), 0, "tunnel piece")
	assert_near(_vol_top(t, -6, 0), 14.0, 0.1, "cliff top over the tunnel kept in the volume")
	assert_near(_h(t, -6, 0), 14.0, 0.1, "terrain height over the tunnel = its roof (other brushes edit the roof)")
	# крышу поднимает обычная правка рельефа (область +3 м) — основа куска сдвигается, тоннель цел
	var poly := PackedVector2Array([Vector2(-9, -5), Vector2(-3, -5), Vector2(-3, 5), Vector2(-9, 5)])
	TerraAreaOps.raise(t.world, 0, poly, 1.0, 3.0)
	await frames(3)
	assert_near(_vol_top(t, -6, 0), 17.0, 0.2, "roof raised by a terrain edit follows in the volume")
	var hit2 := {}
	for p in TerraVolumeEdit.pieces_of(t):
		if p.box().has_point(Vector3(-6, 7, 0)):
			hit2 = p.raycast(Vector3(-6, 7, 0), Vector3(0, 0, 1), 10.0)
	assert_false(hit2.is_empty(), "the tunnel is still there after the roof edit")
	assert_true(t.world.is_hole(-1, 0) or t.world.is_hole(-2, 0), "hole at the tunnel mouth")
	var hit := {}
	for p in TerraVolumeEdit.pieces_of(t):
		if p.box().has_point(Vector3(-6, 7, 0)):
			hit = p.raycast(Vector3(-6, 7, 0), Vector3(0, 0, 1), 10.0)
	assert_false(hit.is_empty(), "inside the tunnel a ray hits the wall")
	if not hit.is_empty():
		assert_near(float(hit["t"]), 2.0, 0.35, "tunnel radius ≈ 2 m")


## Кисть рельефа поверх объёма (проба 21.12 03:55 — шипы от «сгладить»): траншея фигурой (воздуха под верхом нет) и
## тоннель в обрыве рядом; сглаживание области поверх — верх объёма = высоты тайлов (без шипов), тоннель цел, следующая
## правка объёмом не возвращает сглаженное.
func test_terrain_brush_over_volume() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(x, _z): return 14.0 if x < 0.0 else 4.0)
	var c := TerraVolumeCutter.new()
	t.add_child(c)
	_free_later.append(c)
	c.shape = TerraVolumeCutter.Shape.CYLINDER
	c.radius = 2.0
	c.length = 3.0
	c.rough = 0.0
	var rot := Basis(Vector3.UP, PI * 0.5)
	var ed := TerraVolumeEdit.new()
	ed.apply(t, c.sweep_ops(Transform3D(rot, Vector3(4.0, 7.0, 0.0)), Transform3D(rot, Vector3(-10.0, 7.0, 0.0))), {})
	await frames(2)
	var poly := PackedVector2Array([Vector2(-12, -8), Vector2(6, -8), Vector2(6, 8), Vector2(-12, 8)])
	TerraAreaOps.smooth(t.world, 0, poly, 2.0, 3.0, 1.0)
	await frames(3)
	var worst := 0.0
	var n := 0
	for z in range(-7, 8):
		for x in range(-11, 6):
			var vt := _vol_top(t, x, z)
			if is_nan(vt):
				continue
			n += 1
			worst = maxf(worst, absf(vt - _h(t, x, z)))
	print("    brush over volume: %d columns, volume top vs tile height max %.2f m" % [n, worst])
	assert_gt(n, 50, "columns checked")
	assert_lt(worst, 0.6, "volume top = tile heights after smoothing (no spikes)")
	var hit := {}
	for p in TerraVolumeEdit.pieces_of(t):
		if p.box().has_point(Vector3(-6, 7, 0)):
			hit = p.raycast(Vector3(-6, 7, 0), Vector3(0, 0, 1), 10.0)
	assert_false(hit.is_empty(), "tunnel still there")
	# следующая правка объёмом рядом не возвращает сглаженное
	var h_before := _h(t, 3, 5)
	ed.apply(t, [_sphere(0, Vector3(-4, 14, -6), 1.5)], {})
	await frames(2)
	assert_near(_h(t, 3, 5), h_before, 0.05, "later volume edit keeps the smoothed ground")


## Пробы 21.12 04:17, 05:06: яма шаром с нависающим краем (отвесные стенки внутри куска); «сгладить» по половине ямы:
## под кистью верх объёма (где под ним нет воздуха) = рельеф после кисти (нет зубьев со стенку), вдали от кисти —
## прежний.
func test_brush_acts_on_volume() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(_x, _z): return 10.0)
	var ed := TerraVolumeEdit.new()
	ed.apply(t, [_sphere(0, Vector3(0, 8, 0), 6.0)], {})
	await frames(2)
	var ps := TerraVolumeEdit.pieces_of(t)
	assert_gt(ps.size(), 0, "pit with an overhanging rim keeps volume pieces")
	var tops := {}
	for p in ps:
		tops[p.chunk] = (p.columns["top"] as PackedFloat32Array).duplicate()
	var poly := PackedVector2Array([Vector2(-20, -20), Vector2(20, -20), Vector2(20, 0), Vector2(-20, 0)])
	TerraAreaOps.smooth(t.world, 0, poly, 0.0, 3.0, 1.0)
	await frames(3)
	var under := 0.0
	var between := 0.0
	var far := 0.0
	var nu := 0
	for p in TerraVolumeEdit.pieces_of(t):
		if not tops.has(p.chunk):
			continue
		var a: PackedFloat32Array = tops[p.chunk]
		var b: PackedFloat32Array = p.columns["top"]
		var gap: PackedByteArray = p.columns["gap"]
		if a.size() != b.size():
			continue
		var pn := p.node0()
		var sub := roundi(t.world.spacing / p.cell)
		var sx := p.cells.x + 1
		for i in b.size():
			if is_nan(a[i]) or is_nan(b[i]):
				continue
			var x := p.corner.x + (i % sx) * p.cell
			var z := p.corner.z + (i / sx) * p.cell
			if absf(x) > 9.0 or absf(z) > 9.0:
				continue
			if z < -2.0 and gap[i] == 0:
				# V4: тайл — верх объёма в отсчётах тайла (каждый sub-й узел); между отсчётами тайл — интерполяция,
				# а объём хранит настоящую поверхность (у отвесной стенки они и должны расходиться)
				if (pn.x + i % sx) % sub == 0 and (pn.z + i / sx) % sub == 0:
					under = maxf(under, absf(b[i] - _h(t, x, z)))
					nu += 1
				else:
					between = maxf(between, absf(b[i] - _h(t, x, z)))
			elif z > 4.0:
				var ci := i % sx
				var ck := i / sx
				if ci < p.apron or ck < p.apron or ci > p.cells.x - p.apron or ck > p.cells.z - p.apron:
					continue             # полоса перекрытия — данные соседа, кусок её не рисует
				if absf(b[i] - a[i]) > 0.5 and far < 0.5:
					print("    DBG far column (%.1f, %.1f) chunk %s node (%d,%d): top %.2f -> %.2f gap %d tile %.2f cells %s corner %s" % [x, z, p.chunk, i % sx, i / sx, a[i], b[i], gap[i], _h(t, x, z), p.cells, p.corner])
				far = maxf(far, absf(b[i] - a[i]))
	print("    brush on the volume: under the brush %d tile samples, top vs terrain max %.2f m (between samples %.2f m); away from it change max %.2f m, lone columns %d" % [
		nu, under, between, far, _lone_columns(t, 1.5)])
	assert_gt(nu, 100, "columns under the brush")
	assert_lt(under, 0.5, "under the brush the volume top = the brushed terrain (no teeth)")
	assert_lt(far, 0.05, "away from the brush the volume keeps its shape")


## Проба 21.12 05:29 (воспроизведена на стенде, TERRA_VOLUME=3): яма шаром r = 15 м с нависающим краем, затем кисть
## «Сгладить» r = 20 м по краю, отпечатки по кадрам. Узлов-«зубьев» (верх на 2 м выше или ниже всех 4 соседей) в кусках
## почти нет (до исправления — 12 и больше: основа узкого кольца нависания уходила на метры выше рельефа).
func test_smooth_brush_over_pit_rim_no_teeth() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(x, z): return 20.0 + 1.5 * sin(x * 0.05) * cos(z * 0.04))
	var cu := TerraVolumeCutter.new()
	t.add_child(cu)
	_free_later.append(cu)
	cu.shape = TerraVolumeCutter.Shape.SPHERE
	cu.radius = 15.0
	var ed := TerraVolumeEdit.new()
	var snap := {}
	var a := Vector3(-15, 15, 5)
	var b := Vector3(15, 15, 5)
	for i in 10:
		ed.apply(t, cu.sweep_ops(Transform3D(Basis(), a.lerp(b, i / 10.0)), Transform3D(Basis(), a.lerp(b, (i + 1) / 10.0))), snap)
		await frames(1)
	await frames(1)
	var br := TerraBrush.new()
	br.world = t.world
	br.op = TerraBrush.Op.SMOOTH
	br.radius = 20.0
	br.strength = 0.5
	# как в редакторе (plugin, 22.12): где поверхность объёма передаётся высотами тайлов, кисть сглаживает счётом
	# тайлов (объём принимает разницу высот); у полостей и отвесных стенок в той же точке — объёмное сглаживание
	TerraVolumeEdit.begin_tile_stroke(t, br, TerraVolumeEdit.TileMode.DETAIL, true)
	var lastp := Vector3.INF
	br.begin_stroke(-15.0, 19.0)
	for i in 45:
		var x := -15.0 + i / 1.5
		br.stroke_to(x, 19.0, 1.0 / 30.0)
		br.dab(x, 19.0, 1.0 / 30.0)
		var pp := Vector3(x, t.world.height_at(x, 19.0, 0), 19.0)
		if lastp == Vector3.INF or lastp.distance_to(pp) >= 5.0:
			lastp = pp
			ed.apply(t, [{"op": 2, "shape": 0, "a": pp, "r": 20.0, "smooth": 0.5, "fill": 0.5, "detail_only": true}], snap, null, true)
		await frames(1)
	TerraVolumeEdit.flush_follow(t)         # как plugin._end_finish: куски принимают последний кадр до снимка «после»
	br.end_stroke()
	TerraVolumeEdit.end_tile_stroke(br)
	await frames(4)
	# тайлы клеток с объёмом = верх объёма (кисть рельефа их не увела)
	var off := 0.0
	for p in TerraVolumeEdit.pieces_of(t):
		var tp: PackedFloat32Array = p.columns["top"]
		var sxp := p.cells.x + 1
		for k in range(p.apron, p.cells.z - p.apron + 1, 2):
			for i in range(p.apron, p.cells.x - p.apron + 1, 2):
				var tv := tp[k * sxp + i]
				if not is_nan(tv):
					off = maxf(off, absf(tv - _h(t, p.corner.x + i * p.cell, p.corner.z + k * p.cell)))
	assert_lt(off, 0.05, "tiles in the volume cells = volume top after the stroke")
	var teeth := 0
	var nodes := 0
	for p in TerraVolumeEdit.pieces_of(t):
		var top: PackedFloat32Array = p.columns["top"]
		var sx := p.cells.x + 1
		for k in range(p.apron, p.cells.z - p.apron):
			for i in range(p.apron, p.cells.x - p.apron):
				var c := k * sx + i
				var mx := maxf(maxf(top[c - 1], top[c + 1]), maxf(top[c - sx], top[c + sx]))
				var mn := minf(minf(top[c - 1], top[c + 1]), minf(top[c - sx], top[c + sx]))
				nodes += 1
				if top[c] > mx + 2.0 or top[c] < mn - 2.0:
					teeth += 1
	print("    smooth brush over the pit rim: %d nodes, teeth %d" % [nodes, teeth])
	assert_gt(nodes, 1000, "piece nodes checked")
	assert_lt(teeth, 4, "no teeth after smoothing the rim")


## Проба 22.12 01:35: куски, загруженные со сценой, готовы раньше рельефа (мира ещё нет). Когда мир появляется, кусок
## подключается: вырезает рельеф (дыры) и следит за кистями (правка рельефа меняет его верх).
func test_piece_loaded_before_world_attaches() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(_x, _z): return 10.0)
	var ed := TerraVolumeEdit.new()
	ed.apply(t, [_sphere(0, Vector3(0, 8, 0), 6.0)], {})
	await frames(2)
	var state := TerraVolumeEdit.pieces_state(t)
	assert_gt(state.size(), 0, "pieces to save")
	var w := t.world
	TerraVolumeEdit.restore_pieces(t, [])
	await frames(2)
	assert_true(w.holes.is_empty(), "holes gone with the pieces")
	# «загрузка сцены»: рельеф без мира, куски уже в дереве
	var t2 := FakeTerrain.new()
	add_child(t2)
	_free_later.append(t2)
	TerraVolumeEdit.restore_pieces(t2, state)
	await frames(3)
	t2.world = w
	await frames(3)
	assert_false(w.holes.is_empty(), "piece attached to the world: terrain cut out")
	var p0: TerraVoxelPiece = TerraVolumeEdit.pieces_of(t2)[0]
	var top0: PackedFloat32Array = (p0.columns["top"] as PackedFloat32Array).duplicate()
	var poly := PackedVector2Array([Vector2(-20, -20), Vector2(20, -20), Vector2(20, 20), Vector2(-20, 20)])
	TerraAreaOps.raise(w, 0, poly, 0.0, 2.0)
	await frames(3)
	var top1: PackedFloat32Array = p0.columns["top"]
	var moved := 0
	var inside := 0
	var sx0 := p0.cells.x + 1
	for i in top1.size():
		var x := p0.corner.x + (i % sx0) * p0.cell
		var z := p0.corner.z + (i / sx0) * p0.cell
		if absf(x) > 18.0 or absf(z) > 18.0 or is_nan(top0[i]) or is_nan(top1[i]):
			continue
		inside += 1
		if absf(top1[i] - top0[i] - 2.0) < 0.3:
			moved += 1
	print("    piece loaded before the world: %d of %d columns under the edit followed +2 m" % [moved, inside])
	assert_gt(inside, 500, "columns under the edit")
	assert_gt(moved, inside * 9 / 10, "the piece follows terrain brushes after attaching")


## 22.12 05:17 («переделка»): объём остаётся объёмом — merge не трогает ни подрез ямы, ни тоннель (проба 02:42: «во
## время merge закрывается тоннель»); убирает только кусок, в котором полостей не осталось (тоннель засыпан), и всё —
## с force.
func test_merge_keeps_cavities() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(_x, _z): return 30.0)
	var ed := TerraVolumeEdit.new()
	var c := TerraVolumeCutter.new()
	t.add_child(c)
	_free_later.append(c)
	c.shape = TerraVolumeCutter.Shape.SPHERE
	c.radius = 10.0
	c.rough = 0.0
	ed.apply(t, c.sweep_ops(Transform3D(Basis(), Vector3(40, 24, 40)), Transform3D(Basis(), Vector3(40.5, 24, 40))), {})
	c.shape = TerraVolumeCutter.Shape.CYLINDER
	c.radius = 2.0
	c.length = 3.0
	var rot := Basis(Vector3.UP, PI * 0.5)
	ed.apply(t, c.sweep_ops(Transform3D(rot, Vector3(44.0, 20.0, 40.0)), Transform3D(rot, Vector3(58.0, 20.0, 40.0))), {})
	# отдельный короткий закрытый тоннель далеко в стороне — потом засыплем
	ed.apply(t, [{"op": 0, "shape": 1, "a": Vector3(-80, 20, -80), "b": Vector3(-76, 20, -80), "r": 1.5, "smooth": 0.2}], {})
	await frames(2)
	var st := TerraVolumeEdit.pieces_state(t)
	var r := TerraVolumeEdit.merge(t, {})
	await frames(2)
	print("    merge: pieces %d, removed %d, kept %d" % [st.size(), r["merged"], r["kept"]])
	assert_eq(int(r["merged"]), 0, "merge removes nothing while there are cavities")
	assert_true(TerraVolumeEdit.same_state(TerraVolumeEdit.pieces_state(t), st), "pit undercut and tunnels untouched")
	var through := false
	for p in TerraVolumeEdit.pieces_of(t):
		if p.box().has_point(Vector3(52, 20, 40)):
			through = p.raycast(Vector3(41, 20, 40), Vector3(1, 0, 0), 15.0).is_empty()
	assert_true(through, "tunnel open from the pit: a ray along it passes 15 m")
	# засыпать дальний тоннель целиком — его кусок уходит (сам, при правке, или при merge), остальные на месте
	var n0 := TerraVolumeEdit.pieces_of(t).size()
	ed.apply(t, [{"op": 1, "shape": 1, "a": Vector3(-82, 20, -80), "b": Vector3(-74, 20, -80), "r": 4.0, "smooth": 0.2}], {})
	await frames(2)
	TerraVolumeEdit.merge(t, {})
	await frames(2)
	assert_lt(TerraVolumeEdit.pieces_of(t).size(), n0, "filled tunnel: its piece removed")
	for p in TerraVolumeEdit.pieces_of(t):
		assert_false(p.box().has_point(Vector3(-78, 20, -80)), "no piece left at the filled tunnel")
	assert_false(t.world.is_hole(-78, -80), "terrain drawn again where the tunnel was filled")
	assert_near(_h(t, -78, -80), 30.0, 0.05, "ground there as before")
	var r2 := TerraVolumeEdit.merge(t, {}, true)
	await frames(2)
	assert_eq(TerraVolumeEdit.pieces_of(t).size(), 0, "force merge leaves no pieces")
	assert_gt(int(r2["merged"]), 0, "pieces removed by force")
	assert_true(t.world.holes.is_empty(), "no holes left")
	assert_near(_h(t, 55, 40), 30.0, 0.05, "tunnel closed: roof stays")


## Решение 22.12 03:26: кисти рельефа применяются к тоннелю. Тоннель сквозь обрыв; «сгладить» шаром внутри меняет
## стенки (объём куска), тоннель остаётся проходимым, земля сверху не меняется; «насыпать» шаром на пути перекрывает
## проход; «выкопать» там же открывает снова.
func test_brush_ops_inside_tunnel() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(x, _z): return 30.0 if x < 0.0 else 10.0)
	var c := TerraVolumeCutter.new()
	t.add_child(c)
	_free_later.append(c)
	c.shape = TerraVolumeCutter.Shape.CYLINDER
	c.radius = 3.0
	c.length = 3.0
	c.rough = 0.0
	var rot := Basis(Vector3.UP, PI * 0.5)
	var ed := TerraVolumeEdit.new()
	ed.apply(t, c.sweep_ops(Transform3D(rot, Vector3(4.0, 14.0, 0.0)), Transform3D(rot, Vector3(-26.0, 14.0, 0.0))), {})
	await frames(2)
	TerraVolumeEdit.merge(t, {})
	await frames(2)
	var ray := func(from: Vector3, dir: Vector3, dist: float) -> float:
		var best := INF
		for p in TerraVolumeEdit.pieces_of(t):
			var r: Dictionary = p.raycast(from, dir, dist)
			if not r.is_empty():
				best = minf(best, float(r["t"]))
		return best
	assert_true(is_inf(ray.call(Vector3(-2, 14, 0), Vector3(-1, 0, 0), 20.0)), "tunnel passable after the merge")
	var wall0: float = ray.call(Vector3(-12, 14, 0), Vector3(0, 0, 1), 8.0)
	var top0 := _h(t, -12, 0)
	# сгладить: шар r = 4 у стенки
	ed.apply(t, [{"op": 2, "shape": 0, "a": Vector3(-12, 14, 3), "r": 4.0, "smooth": 1.0}], {})
	await frames(2)
	var wall1: float = ray.call(Vector3(-12, 14, 0), Vector3(0, 0, 1), 8.0)
	print("    brushes in the tunnel: wall at %.2f m -> %.2f m after smoothing; ground above %.2f -> %.2f m" % [
		wall0, wall1, top0, _h(t, -12, 0)])
	assert_near(wall0, 3.0, 0.4, "tunnel wall 3 m from the axis")
	assert_true(absf(wall1 - wall0) > 0.02, "smoothing changed the wall")
	assert_near(_h(t, -12, 0), top0, 0.05, "ground above the tunnel untouched")
	assert_true(is_inf(ray.call(Vector3(-2, 14, 0), Vector3(-1, 0, 0), 20.0)), "tunnel passable after smoothing")
	# насыпать: шар r = 4 на оси — проход перекрыт
	ed.apply(t, [_sphere(1, Vector3(-16, 14, 0), 4.0)], {})
	await frames(2)
	var plug: float = ray.call(Vector3(-2, 14, 0), Vector3(-1, 0, 0), 20.0)
	assert_true(plug < 14.0, "fill inside the tunnel blocks it (hit at %.1f m)" % plug)
	assert_near(_h(t, -16, 0), 30.0, 0.05, "ground above the plug untouched")
	# выкопать там же — проход открыт
	ed.apply(t, [_sphere(0, Vector3(-18.5, 14, 0), 3.0), _sphere(0, Vector3(-16, 14, 0), 3.0), _sphere(0, Vector3(-13.5, 14, 0), 3.0)], {})
	await frames(2)
	assert_true(is_inf(ray.call(Vector3(-2, 14, 0), Vector3(-1, 0, 0), 20.0)), "digging the plug out reopens the tunnel")


## 22.12 05:17: куски объёма — внутренние части рельефа (в дереве сцены не видны, владельца нет) и хранятся в папке
## мира: сохранить → новый рельеф на том же мире загружает те же куски. Куски старого вида (обычные потомки, из
## сцены) переводятся во внутренние.
func test_pieces_internal_and_saved_with_world() -> void:
	if _res["skip"] != "":
		return
	var dir := "user://terra_test_volume_%d" % (randi() % 1000000)
	var w := TerraWorld.create(dir, {"name": "vol", "spacing": 1.0, "levels": 3})
	assert_not_null(w, "world on disk")
	if w == null:
		return
	var t0 := w.editable_tile(0, 0, 0)
	var hh := PackedFloat32Array()
	hh.resize(w.n * w.n)
	hh.fill(10.0)
	t0.heights = hh
	w.mark_dirty(t0)
	var t := FakeTerrain.new()
	t.world = w
	add_child(t)
	_free_later.append(t)
	var ed := TerraVolumeEdit.new()
	ed.apply(t, [{"op": 0, "shape": 1, "a": Vector3(40, 4, 40), "b": Vector3(52, 4, 40), "r": 1.5, "smooth": 0.2}])
	var ps := TerraVolumeEdit.pieces_of(t)
	assert_gt(ps.size(), 0, "tunnel pieces")
	for p in ps:
		assert_true(p.owner == null and p.has_meta(&"terra_internal"), "piece is internal (no owner)")
	assert_eq(t.get_children().size(), 0, "no piece nodes among ordinary children (scene tree)")
	assert_true(t.get_meta(&"terra_volume_dirty", false), "volume marked unsaved")
	var st := TerraVolumeEdit.pieces_state(t)
	assert_eq(TerraVolumeEdit.save_pieces(t), OK, "volume saved to the world folder")
	assert_true(FileAccess.file_exists(dir.path_join(TerraVolumeEdit.VOLUME_FILE)), "volume file exists")
	assert_false(t.get_meta(&"terra_volume_dirty", false), "volume clean after saving")
	var t2 := FakeTerrain.new()
	t2.world = w
	add_child(t2)
	_free_later.append(t2)
	TerraVolumeEdit.load_pieces(t2)
	await frames(2)
	assert_true(_same_content(TerraVolumeEdit.pieces_state(t2), st), "pieces loaded from the world folder: the same density, bit for bit")
	assert_false(t2.get_meta(&"terra_volume_dirty", false), "loaded volume is clean")
	var fz := FileAccess.get_file_as_bytes(dir.path_join(TerraVolumeEdit.VOLUME_FILE)).size()
	print("    volume file: %d pieces, %d KB" % [st.size(), fz / 1024])
	# решётка, выросшая больше нужного (23.12), при загрузке обрезается: поверхность та же, мир несохранённым не считается
	var pg: TerraVoxelPiece = TerraVolumeEdit.pieces_of(t)[0]
	var ny_ok := pg.cells.y
	var y_first := pg.corner.y
	var top_ok: PackedFloat32Array = pg.columns["top"].duplicate()
	pg.ensure_y(pg.corner.y - 20.0, pg.corner.y + pg.cells.y * pg.cell + 70.0)
	pg.rebuild()
	await frames(2)
	var ny_big := pg.cells.y
	TerraVolumeEdit.mark_changed(t)
	assert_eq(TerraVolumeEdit.save_pieces(t), OK, "volume with an overgrown lattice saved")
	var t4 := FakeTerrain.new()
	t4.world = w
	add_child(t4)
	_free_later.append(t4)
	TerraVolumeEdit.load_pieces(t4)
	await frames(2)
	var pl: TerraVoxelPiece = null
	for q in TerraVolumeEdit.pieces_of(t4):
		if q.chunk == pg.chunk:
			pl = q
	assert_not_null(pl, "overgrown piece loaded (%s; want %s)" % [TerraVolumeEdit.pieces_of(t4).map(func(q): return q.chunk), pg.chunk])
	if pl != null:
		var dmax := 0.0
		var tl: PackedFloat32Array = pl.columns["top"]
		for q in mini(tl.size(), top_ok.size()):
			dmax = maxf(dmax, absf(tl[q] - top_ok[q]))
		print("    overgrown lattice: %d -> %d layers saved, %d after loading; surface differs by %.5f m" % [ny_ok, ny_big, pl.cells.y, dmax])
		assert_gt(ny_big, ny_ok + 150, "lattice grown before saving")
		assert_lt(pl.cells.y, ny_ok + TerraVoxelPiece.BLOCK + 1, "spare layers removed when loading")
		assert_true(tl.size() == top_ok.size() and dmax < 1e-4, "the surface is the same")
		assert_false(t4.get_meta(&"terra_volume_dirty", false), "trimming does not make the world unsaved")
	TerraVolumeEdit.restore_pieces(t4, [])
	# запись с ошибкой сохранения до 23.12: решётка — после роста (ещё на 2 блока вниз и 3 вверх), сжатая плотность —
	# до него. Раньше такой кусок при загрузке пропадал; теперь решётка находится по высотам тайлов клетки (и лишние
	# слои, как выше, обрезаются).
	var vpath := dir.path_join(TerraVolumeEdit.VOLUME_FILE)
	var fr := FileAccess.open_compressed(vpath, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	var doc: Dictionary = fr.get_var()
	fr.close()
	var rec: Dictionary = (doc["pieces"] as Array)[0]
	var cs_ok: Vector3i = rec["cells"]
	var y_ok: float = (rec["corner"] as Vector3).y
	var B := TerraVoxelPiece.BLOCK
	rec["cells"] = Vector3i(cs_ok.x, cs_ok.y + 5 * B, cs_ok.z)
	rec["corner"] = (rec["corner"] as Vector3) - Vector3(0.0, 2 * B * float(rec["cell"]), 0.0)
	var fw := FileAccess.open_compressed(vpath, FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	fw.store_var(doc)
	fw.close()
	var t5 := FakeTerrain.new()
	t5.world = w
	add_child(t5)
	_free_later.append(t5)
	TerraVolumeEdit.load_pieces(t5)
	await frames(2)
	var p5 := TerraVolumeEdit.pieces_of(t5)
	assert_eq(p5.size(), st.size(), "piece with a mismatched lattice record is recovered, not lost")
	if p5.size() == st.size() and not p5.is_empty():
		var pr: TerraVoxelPiece = null
		for q in p5:
			if q.chunk == rec["chunk"]:
				pr = q
		assert_not_null(pr, "the recovered piece is the one from the broken record")
		if pr != null:
			assert_eq(pr.cells.y, ny_ok, "lattice found (%d layers in the density, bottom %.1f m) and trimmed to the size of the piece" % [cs_ok.y, y_ok])
			assert_near(pr.corner.y, y_first, 1e-4, "lattice bottom found by the tile heights")
			var d5 := 0.0
			var t5t: PackedFloat32Array = pr.columns["top"]
			for q in mini(t5t.size(), top_ok.size()):
				d5 = maxf(d5, absf(t5t[q] - top_ok[q]))
			assert_true(t5t.size() == top_ok.size() and d5 < 1e-4, "the surface is the same (%.5f m)" % d5)
			assert_true(_same_content(TerraVolumeEdit.pieces_state(t5), st), "recovered density is the saved one, bit for bit")
			assert_true(t5.get_meta(&"terra_volume_dirty", false), "the world is marked unsaved: the file should be rewritten")
	TerraVolumeEdit.restore_pieces(t5, [])
	# старый вид: обычный потомок (из сцены) без файла → внутренний
	DirAccess.remove_absolute(ProjectSettings.globalize_path(dir.path_join(TerraVolumeEdit.VOLUME_FILE)))
	var t3 := FakeTerrain.new()
	t3.world = w
	add_child(t3)
	_free_later.append(t3)
	# (до V4 кусок хранил основу и историю правок — такой же собираем руками)
	var s0: Dictionary = st[0]
	var old := TerraVoxelPiece.new()
	old.chunk = s0["chunk"]
	old.apron = s0["apron"]
	old.cell = s0["cell"]
	old.cells = s0["cells"]
	old.corner = s0["corner"]
	var ob := PackedFloat32Array()
	ob.resize((old.cells.x + 1) * (old.cells.z + 1))
	ob.fill(10.0)
	old.base = ob
	var oo: Array[Dictionary] = [{"op": 0, "shape": 1, "a": Vector3(40, 4, 40), "b": Vector3(52, 4, 40), "r": 1.5, "smooth": 0.2, "n": 1}]
	old.ops = oo
	t3.add_child(old)
	TerraVolumeEdit.load_pieces(t3)
	await frames(3)
	assert_eq(t3.get_children().size(), 0, "scene piece converted: not an ordinary child any more")
	assert_eq(TerraVolumeEdit.pieces_of(t3).size(), 1, "scene piece kept as an internal one")
	assert_true(t3.get_meta(&"terra_volume_dirty", false), "converted volume needs saving")
	var conv: TerraVoxelPiece = TerraVolumeEdit.pieces_of(t3)[0]
	assert_true(not conv.density.is_empty() and conv.ops.is_empty() and conv.base.is_empty(), "old piece (base + edit history) turned into a baked density")
	var hitc := conv.raycast(Vector3(46, 4, 40), Vector3.DOWN, 10.0)
	assert_true(not hitc.is_empty() and absf((hitc["point"] as Vector3).y - 2.5) < 0.3, "the tunnel of the old piece is there (floor at 2.5 m)")
	TerraVolumeEdit.restore_pieces(t, [])
	TerraVolumeEdit.restore_pieces(t2, [])
	TerraVolumeEdit.restore_pieces(t3, [])


## Проба 22.12 07:07: «Сгладить» внутри тоннеля протирала стенку насквозь (дыры и зубья). Два закрытых тоннеля r = 4 м,
## между ними стенка 2.5 м; 12 отпечатков сглаживания r = 20 м (как из редактора: сила 0.5, fill 0.25) — стенка на
## месте (не тоньше 2 м), оба тоннеля проходимы.
func test_volume_smooth_keeps_thin_wall() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(_x, _z): return 40.0)
	var ed := TerraVolumeEdit.new()
	ed.apply(t, [{"op": 0, "shape": 1, "a": Vector3(40, 20, 40), "b": Vector3(70, 20, 40), "r": 4.0, "smooth": 0.2}], {})
	ed.apply(t, [{"op": 0, "shape": 1, "a": Vector3(40, 20, 50.5), "b": Vector3(70, 20, 50.5), "r": 4.0, "smooth": 0.2}], {})
	await frames(1)
	var ray := func(from: Vector3, dir: Vector3, dist: float) -> float:
		var best := INF
		for p in TerraVolumeEdit.pieces_of(t):
			var r: Dictionary = p.raycast(from, dir, dist)
			if not r.is_empty():
				best = minf(best, float(r["t"]))
		return best
	var ms := 0.0
	for dab in 12:
		ed.apply(t, [{"op": 2, "shape": 0, "a": Vector3(52 + dab * 0.5, 20, 44), "r": 20.0, "smooth": 0.5, "fill": 0.25}], {})
		ms = maxf(ms, ed.last["ms"])
	await frames(1)
	var a: float = ray.call(Vector3(55, 20, 40), Vector3(0, 0, 1), 12.0)
	var b: float = ray.call(Vector3(55, 20, 50.5), Vector3(0, 0, -1), 12.0)
	var thick := 10.5 - a - b
	print("    volume smoothing next to a 2.5 m wall: after 12 dabs the wall is %.2f m, dab up to %.0f ms" % [thick, ms])
	assert_true(a < 9.0 and b < 9.0, "wall between the tunnels still there")
	assert_gt(thick, 2.0, "wall not eaten through")
	assert_true(is_inf(ray.call(Vector3(42, 20, 40), Vector3(1, 0, 0), 24.0)), "first tunnel passable")
	assert_true(is_inf(ray.call(Vector3(42, 20, 50.5), Vector3(1, 0, 0), 24.0)), "second tunnel passable")


## Проба 22.12 07:20 («всё так же»: щели и зубья в тонкой стенке при «Сгладить» изнутри). Два тоннеля r = 10 м со
## стенкой 1 м; 30 отпечатков сглаживания r = 20 м в полную силу (fill 1, сила 1 — без поблажек) — в стенке нет ни
## одной дыры (лучи из первого тоннеля во второй, сетка 0.5 м), тоннели не засыпаны.
func test_volume_smooth_no_holes_in_thin_wall() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(_x, _z): return 60.0)
	var ed := TerraVolumeEdit.new()
	ed.apply(t, [{"op": 0, "shape": 1, "a": Vector3(30, 30, 40), "b": Vector3(80, 30, 40), "r": 10.0, "smooth": 0.2}], {})
	ed.apply(t, [{"op": 0, "shape": 1, "a": Vector3(30, 30, 61), "b": Vector3(80, 30, 61), "r": 10.0, "smooth": 0.2}], {})
	await frames(1)
	for dab in 30:
		ed.apply(t, [{"op": 2, "shape": 0, "a": Vector3(50 + (dab % 10), 30, 50), "r": 20.0, "smooth": 1.0, "fill": 1.0}], {})
	await frames(1)
	var holes := 0
	var filled := 0
	var rays := 0
	for xi in 21:
		for yi in 9:
			var from := Vector3(50.0 + xi * 0.5, 28.0 + yi * 0.5, 40.0)
			var hit := false
			var inside := false
			for p in TerraVolumeEdit.pieces_of(t):
				if p.box().has_point(from):
					var r: Dictionary = p.raycast(from, Vector3(0, 0, 1), 21.0)
					if not r.is_empty():
						hit = true
						inside = inside or float(r["t"]) < 0.3
			rays += 1
			if inside:
				filled += 1
			elif not hit:
				holes += 1
	print("    volume smoothing at a 1 m wall, 30 full-strength dabs: %d rays, through the wall %d, tunnel filled at %d" % [
		rays, holes, filled])
	assert_eq(holes, 0, "no holes in the thin wall")
	assert_eq(filled, 0, "tunnel not filled")


## Мазок кистью рельефа в режиме REVERT («Сгладить») рядом с клеткой объёма. Тоннель у края клетки; рельеф меняется по
## обе стороны границы клетки (+2 м областью): в клетке с объёмом тайлы возвращаются к верху объёма (кусок не
## меняется), снаружи — остаются изменёнными; flush_tiles — полоса куска за краем ядра (там обычный рельеф) = высоты
## тайлов; после возврата режима кусок правку не «догоняет» (точка отсчёта обновлена).
func test_tile_stroke_without_follow_and_flush() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(_x, _z): return 20.0)
	var ed := TerraVolumeEdit.new()
	# закрытый тоннель вдоль z у правого края клетки (0, 0): ядро клетки — x 0…32
	ed.apply(t, [{"op": 0, "shape": 1, "a": Vector3(26, 10, 6), "b": Vector3(26, 10, 26), "r": 3.0, "smooth": 0.2}], {})
	await frames(2)
	var ps := TerraVolumeEdit.pieces_of(t)
	assert_eq(ps.size(), 1, "one piece (cell 0, 0)")
	if ps.size() != 1:
		return
	var p: TerraVoxelPiece = ps[0]
	assert_eq(p.chunk, Vector2i(0, 0), "piece of the cell (0, 0)")
	var rev0 := p.rev
	TerraVolumeEdit.tile_mode = TerraVolumeEdit.TileMode.REVERT
	TerraVolumeEdit.in_stroke = true
	var poly := PackedVector2Array([Vector2(24, 4), Vector2(44, 4), Vector2(44, 28), Vector2(24, 28)])
	TerraAreaOps.raise(t.world, 0, poly, 0.0, 2.0)
	await frames(3)
	assert_near(_h(t, 28, 16), 20.0, 0.03, "inside the volume cell the tiles are back at the volume top")
	assert_near(_h(t, 38, 16), 22.0, 0.03, "outside the cell the terrain keeps the edit")
	assert_eq(p.rev, rev0, "piece untouched while the tiles are reverted")
	TerraVolumeEdit.flush_tiles(t)
	TerraVolumeEdit.tile_mode = TerraVolumeEdit.TileMode.FOLLOW
	TerraVolumeEdit.in_stroke = false
	await frames(3)
	assert_true(p.rev != rev0, "the band outside the core is brought to the terrain")
	var top: PackedFloat32Array = p.columns["top"]
	var sx := p.cells.x + 1
	var worst := 0.0
	var n := 0
	for k in range(p.apron + 8, p.cells.z - p.apron - 8):
		for i in range(p.cells.x - p.apron + 1, p.cells.x + 1):         # полоса за правым краем ядра (x > 32)
			var x := p.corner.x + i * p.cell
			var z := p.corner.z + k * p.cell
			worst = maxf(worst, absf(top[k * sx + i] - _h(t, x, z)))
			n += 1
	print("    tile stroke, volume not following: band outside the core, %d nodes, top vs terrain max %.3f m" % [n, worst])
	assert_gt(n, 100, "band nodes checked")
	assert_lt(worst, 0.05, "band outside the core follows the terrain after the flush")
	assert_near(_vol_top(t, 28, 16), 20.0, 0.05, "ground over the tunnel unchanged")
	var hit := p.raycast(Vector3(26, 10, 8), Vector3(0, 0, 1), 16.0)
	assert_true(hit.is_empty(), "tunnel intact")
	var rev1 := p.rev
	await frames(3)
	assert_eq(p.rev, rev1, "nothing to catch up after the flush")


## Объёмное сглаживание с only_pieces (мазок «Сгладить» кистью рельефа): клетки без куска не трогаются — ни тайлы, ни
## новые куски; кусок рядом сглаживается.
func test_volume_smooth_only_pieces() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(x, _z): return 20.0 + 3.0 * sin(x * 0.7))
	var ed := TerraVolumeEdit.new()
	ed.apply(t, [{"op": 0, "shape": 1, "a": Vector3(26, 8, 6), "b": Vector3(26, 8, 26), "r": 3.0, "smooth": 0.2}], {})
	await frames(2)
	var ps := TerraVolumeEdit.pieces_of(t)
	assert_eq(ps.size(), 1, "one piece")
	var before := {}
	for k in t.world.cached_keys():
		before[k] = t.world.cached_by_key(k).heights.duplicate()
	var st0 := TerraVolumeEdit.pieces_state(t)
	ed.apply(t, [{"op": 2, "shape": 0, "a": Vector3(36, 20, 16), "r": 12.0, "smooth": 1.0, "fill": 1.0}], {}, null, true)
	await frames(2)
	assert_eq(TerraVolumeEdit.pieces_of(t).size(), 1, "no new pieces")
	assert_false(TerraVolumeEdit.same_state(TerraVolumeEdit.pieces_state(t), st0), "the piece is smoothed")
	var out := 0.0
	var ins := 0.0
	for z in range(6, 27):
		for x in range(34, 48):
			out = maxf(out, absf(_h(t, x, z) - (20.0 + 3.0 * sin(x * 0.7))))
		for x in range(26, 31):
			ins = maxf(ins, absf(_h(t, x, z) - (20.0 + 3.0 * sin(x * 0.7))))
	print("    volume smoothing, pieces only: terrain change outside the cell %.3f m, inside %.2f m" % [out, ins])
	assert_lt(out, 1e-3, "terrain outside the volume cell untouched")
	assert_gt(ins, 0.1, "wavy ground inside the cell smoothed")


## 22.12 08:51 (проверка перед запуском): у куска вдали от начала мира есть коллизия — пол и стены тоннеля. Отбор
## граней для коллизии дважды вычитал угол куска: у кусков пользователя (угол −386, −83, −130) граней не оставалось —
## в игре в клетке с объёмом не было бы земли под ногами (рельеф там вырезан целиком). У начала мира ошибка не видна.
func test_piece_collision_far_from_origin() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(_x, _z): return 20.0)
	var ed := TerraVolumeEdit.new()
	ed.apply(t, [{"op": 0, "shape": 1, "a": Vector3(-210, 9, -150), "b": Vector3(-196, 9, -150), "r": 3.0, "smooth": 0.2}], {})
	await frames(3)
	var ps := TerraVolumeEdit.pieces_of(t)
	assert_eq(ps.size(), 1, "one piece")
	if ps.size() != 1:
		return
	var p: TerraVoxelPiece = ps[0]
	assert_true(p.body != null, "the piece has a collision body")
	if p.body == null:
		return
	# форма на блок сетки (23.12); вершины — от (corner.x, 0, corner.z), по высоте мировые (тело — на −corner.y)
	var faces := PackedVector3Array()
	var shapes0 := {}
	for ch in p.body.get_children():
		if ch is CollisionShape3D and ch.shape is ConcavePolygonShape3D:
			shapes0[ch.get_instance_id()] = (ch.shape as ConcavePolygonShape3D).get_faces()
			faces.append_array(Transform3D(Basis.IDENTITY, p.body.position + Vector3(0.0, 0.0, 0.0)) * (ch.shape as ConcavePolygonShape3D).get_faces())
	assert_eq(shapes0.size(), p._blocks.size(), "one collision shape per block of the mesh")
	# пол тоннеля (y = 6) и потолок (y = 12) под серединой; верх земли над тоннелем (y = 20) — тоже у куска
	var floor_n := 0
	var roof_n := 0
	var top_n := 0
	for v in faces:
		var wp := v + p.corner       # тело стоит на −corner.y: высота вершины с ним — мировая минус corner.y
		if absf(wp.x + 203.0) < 2.0 and absf(wp.z + 150.0) < 1.0:
			if absf(wp.y - 6.0) < 0.5:
				floor_n += 1
			elif absf(wp.y - 12.0) < 0.5:
				roof_n += 1
			elif absf(wp.y - 20.0) < 0.3:
				top_n += 1
	print("    collision of a piece at %s: %d faces of %d drawn; near the tunnel middle — floor %d, roof %d, ground top %d vertices" % [
		p.corner, faces.size() / 3, p.tri_count, floor_n, roof_n, top_n])
	assert_gt(faces.size() / 3, p.tri_count / 2, "most of the drawn faces are in the collision")
	assert_gt(floor_n, 0, "tunnel floor in the collision")
	assert_gt(roof_n, 0, "tunnel roof in the collision")
	assert_gt(top_n, 0, "ground top above the tunnel in the collision")
	# малая правка: пересобираются формы только изменившихся блоков
	ed.apply(t, [{"op": 0, "shape": 0, "a": Vector3(-203, 6, -150), "r": 1.5, "smooth": 0.2}], {})
	await frames(3)
	var kept := 0
	var changed_n := 0
	var total := 0
	var pit := 0
	for ch in p.body.get_children():
		if ch is CollisionShape3D and ch.shape is ConcavePolygonShape3D:
			total += 1
			var fc := (ch.shape as ConcavePolygonShape3D).get_faces()
			if shapes0.has(ch.get_instance_id()) and shapes0[ch.get_instance_id()] == fc:
				kept += 1
			else:
				changed_n += 1
			for v in fc:
				if absf(v.x + p.corner.x + 203.0) < 0.6 and absf(v.z + p.corner.z + 150.0) < 0.6 and v.y + p.body.position.y + p.corner.y < 5.2:
					pit += 1
	print("    collision by blocks: after a small dig %d of %d shapes rebuilt, %d kept; vertices of the new pit in the collision %d" % [changed_n, total, kept, pit])
	assert_gt(kept, 0, "shapes of untouched blocks are kept")
	assert_gt(changed_n, 0, "shapes of the changed blocks are rebuilt")
	assert_lt(changed_n, total, "not the whole piece")
	assert_gt(pit, 0, "the dug pit is in the collision")


## 22.12 08:51 (проверка перед запуском): «Сгладить» убирает зубья — тонкие выступы грунта в тоннеле (шип от пола,
## шип с потолка; такие оставались у пользователя после прежних проб, «сгладить их я не могу»). Защита тонкой стенки
## (terracore 0.64) берегла и их: узел грунта с воздухом по обе стороны не убывал — шип оставался навсегда. Стенку
## (лист грунта: по двум и больше направлениям грунт продолжается) защита бережёт по-прежнему, шип (стержень) — нет.
func test_volume_smooth_removes_teeth() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(_x, _z): return 30.0)
	var ed := TerraVolumeEdit.new()
	ed.apply(t, [{"op": 0, "shape": 1, "a": Vector3(8, 12, 16), "b": Vector3(26, 12, 16), "r": 4.0, "smooth": 0.2}], {})
	ed.apply(t, [{"op": 1, "shape": 1, "a": Vector3(14, 8, 16), "b": Vector3(14, 11.5, 16), "r": 0.4, "smooth": 0.1}], {})
	ed.apply(t, [{"op": 1, "shape": 1, "a": Vector3(20, 16, 16), "b": Vector3(20, 13, 16), "r": 0.4, "smooth": 0.1}], {})
	await frames(2)
	var ps := TerraVolumeEdit.pieces_of(t)
	assert_eq(ps.size(), 1, "one piece")
	if ps.size() != 1:
		return
	var p: TerraVoxelPiece = ps[0]
	# лучи — от оси тоннеля (y = 12): верх шипа от пола — 11.9 м, низ шипа с потолка — 12.6 м
	var up := func() -> float:            # верх шипа от пола (луч вниз)
		var r: Dictionary = p.raycast(Vector3(14, 12, 16), Vector3.DOWN, 20.0)
		return (r["point"] as Vector3).y if not r.is_empty() else NAN
	var down := func() -> float:          # низ шипа с потолка (луч вверх)
		var r: Dictionary = p.raycast(Vector3(20, 12, 16), Vector3.UP, 20.0)
		return (r["point"] as Vector3).y if not r.is_empty() else NAN
	var floor_y := func() -> float:
		var r: Dictionary = p.raycast(Vector3(17, 12, 16), Vector3.DOWN, 20.0)
		return (r["point"] as Vector3).y if not r.is_empty() else NAN
	var roof_y := func() -> float:
		var r: Dictionary = p.raycast(Vector3(17, 12, 16), Vector3.UP, 20.0)
		return (r["point"] as Vector3).y if not r.is_empty() else NAN
	var u0: float = up.call()
	var d0: float = down.call()
	assert_gt(u0, 11.0, "the floor spike is there (top %.2f m, floor 8 m)" % u0)
	assert_lt(d0, 13.5, "the roof spike is there (bottom %.2f m, roof 16 m)" % d0)
	var hist := []
	var gone_at := -1
	for i in 6:
		# как кисть «Сгладить» в редакторе: сила 5 → 0.5 за отпечаток, убыль грунта вдвое медленнее заполнения
		ed.apply(t, [{"op": 2, "shape": 0, "a": Vector3(17, 12, 16), "r": 10.0, "smooth": 0.5, "fill": 0.5}], {}, null, true)
		hist.append("%.1f/%.1f" % [up.call() - floor_y.call(), roof_y.call() - down.call()])
		if gone_at < 0 and up.call() - floor_y.call() < 0.6 and roof_y.call() - down.call() < 0.6:
			gone_at = i + 1
	await frames(2)
	print("    spike height above the floor / below the roof after each dab, m: ", ", ".join(hist))
	print("    smoothing teeth: floor spike top %.2f -> %.2f m (floor %.2f), roof spike bottom %.2f -> %.2f m (roof %.2f); gone after %d dabs" % [
		u0, up.call(), floor_y.call(), d0, down.call(), roof_y.call(), gone_at])
	assert_true(gone_at > 0 and gone_at <= 6, "both spikes are smoothed away within 6 dabs (after %d)" % gone_at)
	assert_true(up.call() - floor_y.call() < 0.6 and roof_y.call() - down.call() < 0.6, "and do not grow back")
	assert_gt(roof_y.call() - floor_y.call(), 6.0, "the tunnel itself is still there (8 m high before)")


## Решётка куска растёт по высоте, когда правка выходит за неё (шар «Сгладить» у дна тоннеля — ниже решётки, насыпь —
## выше): слои добавляются (ядро voxel_grow), поверхность не меняется, пересчёта нет (истории правок у куска нет).
func test_grid_growth_keeps_density_incremental() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(x, z): return 20.0 + 2.0 * sin(x * 0.3) + 1.5 * cos(z * 0.4))
	var ed := TerraVolumeEdit.new()
	ed.apply(t, [{"op": 0, "shape": 1, "a": Vector3(8, 9, 16), "b": Vector3(24, 9, 16), "r": 3.0, "smooth": 0.2}], {})
	await frames(2)
	var ps := TerraVolumeEdit.pieces_of(t)
	assert_eq(ps.size(), 1, "one piece")
	if ps.size() != 1:
		return
	var p: TerraVoxelPiece = ps[0]
	var top0: PackedFloat32Array = (p.columns["top"] as PackedFloat32Array).duplicate()
	var fl0: PackedFloat32Array = (p.columns["floor"] as PackedFloat32Array).duplicate()
	var ny0 := p.cells.y
	var y00 := p.corner.y
	var rev0 := p.rev
	p.ensure_y(p.corner.y - 12.0, p.corner.y + p.cells.y * p.cell + 9.0)
	p.rebuild()
	# решётка растёт целыми блоками сетки (16 ячеек): 24 слоя вниз → 32, 18 вверх → 32
	assert_eq(p.cells.y, ny0 + 32 + 32, "32 layers below and above (whole mesh blocks)")
	assert_near(p.corner.y, y00 - 16.0, 1e-4, "corner moved down")
	assert_eq(p.rev, rev0, "the density is the same content")
	var top1: PackedFloat32Array = p.columns["top"]
	var fl1: PackedFloat32Array = p.columns["floor"]
	var worst := 0.0
	for i in top0.size():
		if not is_nan(top0[i]):
			worst = maxf(worst, absf(top1[i] - top0[i]))
		if not is_nan(fl0[i]):
			worst = maxf(worst, absf(fl1[i] - fl0[i]))
	assert_lt(worst, 1e-4, "surface unchanged by the growth (max %s)" % worst)
	# крайние слои — в полосе: низ грунт, верх воздух
	var layer := (p.cells.x + 1) * (p.cells.z + 1)
	var ok := true
	for i in layer:
		ok = ok and is_equal_approx(p.density[i], p.band()) and is_equal_approx(p.density[p.cells.y * layer + i], -p.band())
	assert_true(ok, "outermost layers are at the band limits")
	# правка, выходящая за решётку: решётка растёт сама
	var ny1 := p.cells.y
	ed.apply(t, [{"op": 0, "shape": 0, "a": Vector3(14, p.corner.y - 3.0, 14), "r": 4.0, "smooth": 0.3}], {})
	await frames(2)
	assert_gt(p.cells.y, ny1, "the grid has grown for a dig below it")
	assert_lt(_vol_top(t, 14, 14), 21.0, "…and the ground above is still there")


## Отмена и повтор: состояние кусков — плотность. В историю она идёт сжатой (int16 в полосе + ZSTD), только у
## изменившихся кусков; возврат — распаковка и сетка, без пересчёта; плотность после возврата — побитово та же.
func test_undo_redo_by_packed_density() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(x, _z): return 20.0 + 2.0 * sin(x * 0.3))
	var ed := TerraVolumeEdit.new()
	ed.apply(t, [{"op": 0, "shape": 1, "a": Vector3(8, 9, 16), "b": Vector3(24, 9, 16), "r": 3.0, "smooth": 0.2}], {})
	ed.apply(t, [{"op": 0, "shape": 1, "a": Vector3(74, 9, 6), "b": Vector3(74, 9, 26), "r": 3.0, "smooth": 0.2}], {})
	await frames(2)
	var ps := TerraVolumeEdit.pieces_of(t)
	assert_eq(ps.size(), 2, "two pieces")
	if ps.size() != 2:
		return
	var a: TerraVoxelPiece = ps[0] if ps[0].chunk == Vector2i(0, 0) else ps[1]
	var b: TerraVoxelPiece = ps[1] if ps[0].chunk == Vector2i(0, 0) else ps[0]
	var s0 := TerraVolumeEdit.pieces_state(t)
	var d0 := a.density
	ed.apply(t, [{"op": 2, "shape": 0, "a": Vector3(16, 6, 16), "r": 10.0, "smooth": 0.5, "fill": 0.5}], {})
	ed.apply(t, [{"op": 0, "shape": 0, "a": Vector3(20, 14, 20), "r": 3.0, "smooth": 0.3}], {})
	await frames(2)
	var s1 := TerraVolumeEdit.pieces_state(t)
	var d1 := a.density
	assert_false(TerraVolumeEdit.same_state(s0, s1), "the first piece has changed")
	TerraVolumeEdit.pack_states(s0, s1)
	var packed := 0
	var bytes := 0
	for s: Dictionary in s0 + s1:
		assert_false(s.has("d"), "no raw density in the undo history")
		if s.has("z"):
			packed += 1
			bytes += (s["z"] as PackedByteArray).size()
	assert_eq(packed, 2, "only the changed piece is stored (before and after)")
	print("    undo state: %d KB for the changed piece, before + after (raw %d KB each)" % [bytes / 1024, d0.size() * 4 / 1024])
	var brev := b.rev
	for step in [[s0, d0, "undo"], [s1, d1, "redo"], [s0, d0, "undo again"]]:
		var t0 := Time.get_ticks_usec()
		TerraVolumeEdit.restore_pieces(t, step[0])
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		await frames(2)
		var now := TerraVolumeEdit.pieces_of(t)
		assert_true(now.size() == 2 and now.has(a) and now.has(b), "%s: the piece objects are kept" % step[2])
		assert_true(TerraVolumeEdit.same_state(TerraVolumeEdit.pieces_state(t), step[0]), "%s: the state is restored" % step[2])
		assert_true(a.density == step[1], "%s: the density is the same, bit for bit" % step[2])
		assert_eq(b.rev, brev, "%s: the untouched piece is left alone" % step[2])
		print("    %s: %.1f ms" % [step[2], ms])


## Отмена. restore_pieces оставляет кусок, чей номер плотности тот же (без пересборки), изменённому возвращает
## плотность на месте; состояние отмены не меняется от дальнейших правок куска.
func test_restore_keeps_unchanged_pieces() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(_x, _z): return 20.0)
	var ed := TerraVolumeEdit.new()
	ed.apply(t, [{"op": 0, "shape": 1, "a": Vector3(10, 10, 6), "b": Vector3(10, 10, 26), "r": 3.0, "smooth": 0.2}], {})
	ed.apply(t, [{"op": 0, "shape": 1, "a": Vector3(74, 10, 6), "b": Vector3(74, 10, 26), "r": 3.0, "smooth": 0.2}], {})
	await frames(2)
	var ps := TerraVolumeEdit.pieces_of(t)
	assert_eq(ps.size(), 2, "two pieces in two cells")
	if ps.size() != 2:
		return
	# рельеф над первым куском +1 м (кисть рельефа над объёмом)
	TerraAreaOps.raise(t.world, 0, PackedVector2Array([Vector2(4, 4), Vector2(16, 4), Vector2(16, 28), Vector2(4, 28)]), 0.0, 1.0)
	await frames(3)
	var st := TerraVolumeEdit.pieces_state(t)
	assert_true(TerraVolumeEdit.same_state(st, TerraVolumeEdit.pieces_state(t)), "same_state: equal states are equal")
	var a: TerraVoxelPiece = null
	var b: TerraVoxelPiece = null
	for p in ps:
		if p.chunk == Vector2i(0, 0):
			a = p
		else:
			b = p
	assert_not_null(a, "piece of the cell (0, 0)")
	assert_not_null(b, "the other piece")
	if a == null or b == null:
		return
	var da := a.density
	var db := b.density
	# второй кусок меняется (ещё яма рядом), первый — нет
	ed.apply(t, [{"op": 0, "shape": 0, "a": Vector3(74, 10, 16), "r": 5.0, "smooth": 0.2}], {})
	await frames(2)
	var st2 := TerraVolumeEdit.pieces_state(t)
	TerraVolumeEdit.pack_states(st, st2)
	var mi_a: MeshInstance3D = a._block_mi.values()[0]
	var mesh_a := mi_a.mesh
	TerraVolumeEdit.restore_pieces(t, st)
	await frames(3)
	var ps2 := TerraVolumeEdit.pieces_of(t)
	assert_eq(ps2.size(), 2, "two pieces after the restore")
	assert_true(ps2.has(a) and is_instance_valid(mi_a) and mi_a.mesh == mesh_a, "unchanged piece kept (not rebuilt)")
	assert_true(ps2.has(b), "changed piece restored in place")
	assert_true(TerraVolumeEdit.same_state(TerraVolumeEdit.pieces_state(t), st), "state restored")
	assert_true(a.density == da and b.density == db, "densities are the same, bit for bit")
	assert_near(_vol_top(t, 74, 16), 20.0, 0.1, "ground over the second tunnel as before the extra dig")
	assert_near(_vol_top(t, 10, 16), 21.0, 0.1, "raised ground over the first tunnel still in the volume")
	# куски меняются дальше — состояние в истории отмены остаётся прежним
	var z0: PackedByteArray = PackedByteArray()
	for s: Dictionary in st:
		if s.has("z"):
			z0 = (s["z"] as PackedByteArray).duplicate()
	TerraAreaOps.raise(t.world, 0, PackedVector2Array([Vector2(68, 4), Vector2(80, 4), Vector2(80, 28), Vector2(68, 28)]), 0.0, 1.0)
	await frames(3)
	var same := true
	for s: Dictionary in st:
		if s.has("z"):
			same = same and (s["z"] as PackedByteArray) == z0
	assert_true(same, "undo state is not changed by later edits of the piece")


## ---- V4, приёмка (claude/terra_volume_v4_plan.md) ----

## Мазок кистью рельефа по рельефу t, как в редакторе: кисть меняет тайлы, куски объёма раз в кадр принимают разницу
## высот (TerraVolumeEdit.absorb из _process куска), в конце — flush_follow до конца мазка кисти.
func _tile_stroke(t: FakeTerrain, setup: Callable, pts: Array) -> void:
	var br := TerraBrush.new()
	br.world = t.world
	setup.call(br)
	# режим — как ставит плагин по виду кисти
	TerraVolumeEdit.begin_tile_stroke(t, br,
		TerraVolumeEdit.TileMode.DETAIL if br.op == TerraBrush.Op.SMOOTH else TerraVolumeEdit.TileMode.FOLLOW,
		br.op in [TerraBrush.Op.SMOOTH, TerraBrush.Op.FLATTEN, TerraBrush.Op.SET, TerraBrush.Op.TERRACE])
	br.begin_stroke(pts[0].x, pts[0].y)
	for q: Vector2 in pts:
		br.stroke_to(q.x, q.y, 1.0 / 30.0)
		br.dab(q.x, q.y, 1.0 / 30.0)
		await frames(1)
	TerraVolumeEdit.flush_follow(t)
	br.end_stroke()
	TerraVolumeEdit.end_tile_stroke(br)
	await frames(2)


## Приёмка 1: кисть рельефа над клеткой с объёмом (там, где под верхом нет близкой полости) даёт то же, что над обычным
## рельефом, — для каждой кисти, меняющей высоту столбца независимо от соседей. Два одинаковых рельефа; во втором —
## глубокий тоннель (до верха 5–8 м) в той же клетке. Мазок идёт поперёк клетки и над тоннелем.
func test_tile_brushes_over_volume_like_plain_terrain() -> void:
	if _res["skip"] != "":
		return
	var hf := func(x, z): return 20.0 + 2.0 * sin(x * 0.3) + 1.5 * cos(z * 0.4)
	var kinds := [
		["raise", func(br: TerraBrush) -> void:
			br.op = TerraBrush.Op.RAISE
			br.radius = 6.0
			br.strength = 12.0],
		["lower", func(br: TerraBrush) -> void:
			br.op = TerraBrush.Op.RAISE
			br.radius = 6.0
			br.strength = 12.0
			br.direction = -1],
		["flatten", func(br: TerraBrush) -> void:
			br.op = TerraBrush.Op.FLATTEN
			br.radius = 6.0
			br.strength = 0.6],
		["noise", func(br: TerraBrush) -> void:
			br.op = TerraBrush.Op.NOISE
			br.radius = 6.0
			br.strength = 20.0
			br.noise_freq = 0.2],
		["stamp", func(br: TerraBrush) -> void:
			br.op = TerraBrush.Op.STAMP
			br.radius = 6.0
			br.make_stamp("cone")
			br.stamp_height = 2.0],
		["set height", func(br: TerraBrush) -> void:
			br.op = TerraBrush.Op.SET
			br.radius = 5.0
			br.strength = 0.8
			br.target = 22.5],
		["terrace", func(br: TerraBrush) -> void:
			br.op = TerraBrush.Op.TERRACE
			br.radius = 6.0
			br.strength = 0.8
			br.terrace_step = 1.5],
		# «Сгладить» (23.12): верх земли — и над тоннелем тоже — сглаживается тем же счётом, что обычный рельеф
		# (кисть не меняет только отсчёты у отвесных стенок верха; здесь таких нет)
		["smooth", func(br: TerraBrush) -> void:
			br.op = TerraBrush.Op.SMOOTH
			br.radius = 6.0
			br.strength = 0.5],
	]
	var pts := []
	for i in 14:
		pts.append(Vector2(6.0 + i * 1.5, 16.0))
	for kd in kinds:
		var plain := _terrain(hf)
		var vol := _terrain(hf)
		var ed := TerraVolumeEdit.new()
		ed.apply(vol, [{"op": 0, "shape": 1, "a": Vector3(22, 9, 6), "b": Vector3(22, 9, 26), "r": 3.0, "smooth": 0.2}], {})
		await frames(2)
		assert_eq(TerraVolumeEdit.pieces_of(vol).size(), 1, "%s: one piece" % kd[0])
		if TerraVolumeEdit.pieces_of(vol).size() != 1:
			return
		var p: TerraVoxelPiece = TerraVolumeEdit.pieces_of(vol)[0]
		var h0 := _h(vol, 12, 16)
		await _tile_stroke(plain, kd[1], pts)
		await _tile_stroke(vol, kd[1], pts)
		var diff := 0.0
		var moved := 0.0
		var offtop := 0.0
		var top: PackedFloat32Array = p.columns["top"]
		var sx := p.cells.x + 1
		for z in range(4, 29):
			for x in range(1, 32):
				diff = maxf(diff, absf(_h(vol, x, z) - _h(plain, x, z)))
				moved = maxf(moved, absf(_h(plain, x, z) - float(hf.call(float(x), float(z)))))
				var i := roundi((x - p.corner.x) / p.cell)
				var k := roundi((z - p.corner.z) / p.cell)
				offtop = maxf(offtop, absf(top[k * sx + i] - _h(vol, x, z)))
		print("    %s: stroke moved the ground up to %.2f m; over the volume vs plain terrain %.4f m, volume top vs tiles %.4f m, lone columns %d" % [
			kd[0], moved, diff, offtop, _lone_columns(vol, 1.5)])
		assert_gt(moved, 0.3, "%s: the brush has changed the ground" % kd[0])
		assert_lt(diff, 0.01, "%s: same result as on plain terrain" % kd[0])
		assert_lt(offtop, 0.01, "%s: volume top = tiles" % kd[0])
		assert_true(p.raycast(Vector3(22, 9, 8), Vector3(0, 0, 1), 16.0).is_empty(), "%s: tunnel intact" % kd[0])
		assert_true(absf(_h(vol, 12, 16) - h0) > 0.05, "%s: ground changed in the volume cell" % kd[0])
		TerraVolumeEdit.restore_pieces(vol, [])
		plain.queue_free()
		vol.queue_free()
		await frames(1)


## Приёмка 2: «Опустить» над тоннелем прорезает крышу — без одиноких столбцов и осколков. Земля 20 м, закрытый
## тоннель r = 3 м на высоте 12 (крыша 5 м); кисть «Опустить» r = 7 м стоит над тоннелем, пока не снимет ~9 м.
func test_lowering_over_tunnel_cuts_the_roof() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(_x, _z): return 20.0)
	var ed := TerraVolumeEdit.new()
	ed.apply(t, [{"op": 0, "shape": 1, "a": Vector3(16, 12, 4), "b": Vector3(16, 12, 28), "r": 3.0, "smooth": 0.2}], {})
	await frames(2)
	assert_eq(TerraVolumeEdit.pieces_of(t).size(), 1, "one piece")
	if TerraVolumeEdit.pieces_of(t).size() != 1:
		return
	var p: TerraVoxelPiece = TerraVolumeEdit.pieces_of(t)[0]
	assert_near(_vol_top(t, 16, 16), 20.0, 0.05, "roof over the tunnel")
	var pts := []
	for i in 40:
		pts.append(Vector2(16.0, 16.0))
	var worst_lone := 0
	var br := TerraBrush.new()
	br.world = t.world
	br.op = TerraBrush.Op.RAISE
	br.radius = 7.0
	br.strength = 9.0
	br.direction = -1
	br.falloff = TerraBrush.Falloff.SMOOTH
	TerraVolumeEdit.tile_mode = TerraVolumeEdit.TileMode.FOLLOW
	TerraVolumeEdit.in_stroke = true
	br.begin_stroke(16.0, 16.0)
	var opened := -1
	var ms := 0.0
	for i in 40:
		br.dab(16.0, 16.0, 1.0 / 30.0)
		var t0 := Time.get_ticks_usec()
		await frames(1)
		ms = maxf(ms, (Time.get_ticks_usec() - t0) / 1000.0)
		worst_lone = maxi(worst_lone, _lone_columns(t, 1.5))
		if opened < 0 and _vol_top(t, 16, 16) < 12.0:
			opened = i
	TerraVolumeEdit.flush_follow(t)
	br.end_stroke()
	TerraVolumeEdit.in_stroke = false
	await frames(2)
	var top: PackedFloat32Array = p.columns["top"]
	var gap: PackedByteArray = p.columns["gap"]
	var sx := p.cells.x + 1
	# осколки: столбец с воздухом под верхом, у которого ни одного такого соседа
	var shards := 0
	for k in range(p.apron, p.cells.z - p.apron):
		for i in range(p.apron, p.cells.x - p.apron):
			var c := k * sx + i
			if gap[c] != 0 and gap[c - 1] == 0 and gap[c + 1] == 0 and gap[c - sx] == 0 and gap[c + sx] == 0:
				shards += 1
	var off := 0.0
	for z in range(4, 29):
		for x in range(4, 29):
			var i := roundi((x - p.corner.x) / p.cell)
			var k := roundi((z - p.corner.z) / p.cell)
			off = maxf(off, absf(top[k * sx + i] - _h(t, x, z)))
	var line := ""
	for x in range(6, 27, 2):
		line += "%.1f " % _vol_top(t, x, 16)
	print("    lowering over the tunnel: roof opened at dab %d; top across the tunnel, m: %s; lone columns up to %d, shards %d, top vs tiles %.3f m, frame up to %.0f ms" % [
		opened, line, worst_lone, shards, off, ms])
	assert_gt(opened, 0, "the roof is cut through")
	assert_lt(_vol_top(t, 16, 16), 10.0, "the brush works on the tunnel floor after the roof is gone")
	assert_eq(worst_lone, 0, "no lone columns at any moment of the stroke")
	assert_eq(shards, 0, "no shards of the roof")
	assert_lt(off, 0.03, "tiles = volume top after the stroke")
	assert_true(p.raycast(Vector3(16, 12, 5), Vector3(0, 0, 1), 4.0).is_empty(), "tunnel away from the brush still open")
	assert_near(_vol_top(t, 16, 5), 20.0, 0.1, "roof away from the brush untouched")


## Приёмка 3: «Поднять» и «Опустить» у отвесной стенки ямы продолжают стенку — без ступенек. Яма — отвесный цилиндр
## r = 6 м глубиной 8 м с нишей в стенке (чтобы клетка осталась объёмом); область +2 м накрывает край ямы и часть дна,
## потом −3 м — там же. Стенка после правки — на том же расстоянии от оси по всей высоте (разброс < 5 см на луче).
func test_raise_next_to_pit_wall_continues_the_wall() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(_x, _z): return 20.0)
	var ed := TerraVolumeEdit.new()
	# отвесный цилиндр: ось вверх (капсула с плоскими торцами нет — цилиндр фигуры)
	var cu := TerraVolumeCutter.new()
	t.add_child(cu)
	_free_later.append(cu)
	cu.shape = TerraVolumeCutter.Shape.CYLINDER
	cu.radius = 6.0
	cu.length = 14.0
	cu.rough = 0.0
	cu.smooth = 0.2
	var xf := Transform3D(Basis(Vector3(1, 0, 0), PI / 2.0), Vector3(16, 19, 16))
	# сначала ниша (клетка становится объёмом), потом яма: её стенка хранится в объёме как есть — отвесной. (Яма
	# без ниши ушла бы в высоты тайлов: там стенка — уклон между соседними отсчётами.)
	ed.apply(t, [_sphere(0, Vector3(16, 14, 9), 2.5)], {})          # ниша на −z
	ed.apply(t, cu.sweep_ops(xf, xf), {})
	await frames(2)
	assert_eq(TerraVolumeEdit.pieces_of(t).size(), 1, "pit with a niche keeps a volume piece")
	if TerraVolumeEdit.pieces_of(t).size() != 1:
		return
	var p: TerraVoxelPiece = TerraVolumeEdit.pieces_of(t)[0]
	var floor0 := _vol_top(t, 16, 16)
	var wall := func(ang: float, y: float) -> float:
		var d := Vector3(cos(ang), 0.0, sin(ang))
		var r: Dictionary = p.raycast(Vector3(16, y, 16), d, 12.0)
		return float(r["t"]) if not r.is_empty() else NAN
	var before := []
	for a in [0.0, 0.5, 1.0, 1.5, 2.0, 2.6]:           # лучи в сторону +z и ±x (ниша — на −z)
		before.append(wall.call(a, 17.0))
	# +2 м: полоса вдоль +z края ямы — половина над дном, половина над землёй
	var poly := PackedVector2Array([Vector2(4, 16), Vector2(28, 16), Vector2(28, 30), Vector2(4, 30)])
	TerraAreaOps.raise(t.world, 0, poly, 0.0, 2.0)
	await frames(3)
	var worst := 0.0
	var shift := 0.0
	var k := 0
	var info := ""
	for a in [0.0, 0.5, 1.0, 1.5, 2.0, 2.6]:
		if sin(a) < 0.3:
			k += 1
			continue                     # луч вдоль края области: там подъём сходит на нет
		var lo := INF
		var hi := -INF
		for y in [15.5, 16.5, 17.5, 18.5, 19.5, 20.5, 21.5]:
			var d: float = wall.call(a, y)
			if is_nan(d):
				lo = -INF
				break
			lo = minf(lo, d)
			hi = maxf(hi, d)
		worst = maxf(worst, hi - lo)
		shift = maxf(shift, absf((lo + hi) * 0.5 - float(before[k])))
		info += "%.2f…%.2f " % [lo, hi]
		k += 1
	print("    raise next to the pit wall: wall distance by ray (min…max over the height), m: %s; spread %.3f m, shift from the old wall %.3f m; floor %.2f -> %.2f, rim -> %.2f" % [
		info, worst, shift, floor0, _vol_top(t, 16, 19), _vol_top(t, 16, 24)])
	assert_lt(worst, 0.05, "the raised wall continues the old one without steps")
	assert_lt(shift, 0.1, "the wall stays where it was")
	assert_near(_vol_top(t, 16, 24), 22.0, 0.05, "ground next to the pit raised by 2 m")
	assert_near(_vol_top(t, 16, 19), floor0 + 2.0, 0.05, "pit floor under the area raised by 2 m")
	# теперь вниз на 3 м: дно под областью уходит ниже прежнего — открывается новая часть стенки
	TerraAreaOps.raise(t.world, 0, poly, 0.0, -3.0)
	await frames(3)
	var worst2 := 0.0
	var info2 := ""
	for a in [0.5, 1.0, 1.5, 2.0, 2.6]:
		var lo := INF
		var hi := -INF
		for y in [12.5, 13.5, 14.5, 15.5, 16.5, 17.5, 18.5]:      # дно вне области — 12 м: лучи выше него
			var d: float = wall.call(a, y)
			if is_nan(d):
				lo = -INF
				break
			lo = minf(lo, d)
			hi = maxf(hi, d)
		worst2 = maxf(worst2, hi - lo)
		info2 += "%.2f…%.2f " % [lo, hi]
	print("    lower next to the pit wall: wall distance by ray, m: %s; spread %.3f m; floor -> %.2f, rim -> %.2f" % [
		info2, worst2, _vol_top(t, 16, 19), _vol_top(t, 16, 24)])
	assert_lt(worst2, 0.05, "the re-opened part of the wall continues the old one without steps")
	# часть стенки ниже прежнего дна (11…12 м) — совсем новая: лучи вдоль +z из точек над новым дном
	var lo3 := INF
	var hi3 := -INF
	for x in [13.0, 16.0, 19.0]:
		var want := sqrt(36.0 - (x - 16.0) * (x - 16.0)) - 3.0       # до цилиндра r = 6 от z = 19
		for y in [11.25, 11.5, 11.75, 12.5, 13.5]:
			var r3: Dictionary = p.raycast(Vector3(x, y, 19), Vector3(0, 0, 1), 12.0)
			var d3 := (float(r3["t"]) - want) if not r3.is_empty() else INF
			lo3 = minf(lo3, d3)
			hi3 = maxf(hi3, d3)
	print("    …the wall below the old floor: offset from the cylinder %.3f…%.3f m" % [lo3, hi3])
	assert_true(lo3 > -0.08 and hi3 < 0.08, "the wall below the old floor is on the same cylinder")
	assert_near(_vol_top(t, 16, 24), 19.0, 0.05, "ground next to the pit lowered by 3 m")
	assert_near(_vol_top(t, 16, 19), floor0 - 1.0, 0.05, "pit floor under the area lowered by 3 m")
	assert_eq(_lone_columns(t, 2.5), 0, "no lone columns")


## Кисти со стоком по карте высот (эрозия, реки) — tile_mode MASKED. 23.12: над тоннелем с толстой крышей (от 3 м)
## правка тайлов принимается как на обычной земле; над тонкой крышей и рядом с ней — нет (тайлы возвращаются к верху
## объёма); тоннели целы.
func test_masked_tile_edit_skips_cavities() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(_x, _z): return 20.0)
	var ed := TerraVolumeEdit.new()
	# два тоннеля вдоль z: у x = 24 — глубокий (потолок 15 м, крыша 5 м), у x = 8 — под самой землёй (потолок 19 м, крыша 1 м)
	ed.apply(t, [{"op": 0, "shape": 1, "a": Vector3(24, 12, 4), "b": Vector3(24, 12, 28), "r": 3.0, "smooth": 0.2},
		{"op": 0, "shape": 1, "a": Vector3(8, 16, 4), "b": Vector3(8, 16, 28), "r": 3.0, "smooth": 0.2}], {})
	await frames(2)
	assert_eq(TerraVolumeEdit.pieces_of(t).size(), 1, "one piece")
	if TerraVolumeEdit.pieces_of(t).size() != 1:
		return
	var p: TerraVoxelPiece = TerraVolumeEdit.pieces_of(t)[0]
	var ce_deep := _sheet_at(t, 24, 16, 1, 15.0)
	var ce_thin := _sheet_at(t, 8, 16, 1, 19.0)
	TerraVolumeEdit.tile_mode = TerraVolumeEdit.TileMode.MASKED
	TerraAreaOps.raise(t.world, 0, PackedVector2Array([Vector2(1, 6), Vector2(31, 6), Vector2(31, 26), Vector2(1, 26)]), 0.0, -1.5)
	await frames(3)
	TerraVolumeEdit.tile_mode = TerraVolumeEdit.TileMode.FOLLOW
	await frames(2)
	print("    masked edit (−1.5 m): over the deep tunnel (roof 5 m) %.2f m, over the shallow one (roof 1 m) %.2f, 1 m from its edge %.2f, between them %.2f (tiles %.2f / %.2f / %.2f / %.2f)" % [
		_vol_top(t, 24, 16), _vol_top(t, 8, 16), _vol_top(t, 12, 16), _vol_top(t, 17, 16), _h(t, 24, 16), _h(t, 8, 16), _h(t, 12, 16), _h(t, 17, 16)])
	assert_near(_vol_top(t, 24, 16), 18.5, 0.02, "over a cavity with a thick roof the edit is taken as on plain ground")
	assert_near(_h(t, 24, 16), 18.5, 0.02, "…tiles there keep it")
	assert_near(_vol_top(t, 8, 16), 20.0, 0.02, "over a thin roof the edit is not taken")
	assert_near(_h(t, 8, 16), 20.0, 0.02, "…and the tiles are back at the volume top")
	assert_true(_vol_top(t, 12, 16) > 19.6 and _vol_top(t, 12, 16) <= 20.0, "1 m from the thin roof — almost not taken (ramp 1…3 m)")
	assert_near(_h(t, 12, 16), _vol_top(t, 12, 16), 0.02, "…tiles = volume top on the ramp")
	assert_near(_vol_top(t, 17, 16), 18.5, 0.02, "far from the thin roof the edit is taken in full")
	assert_near(_sheet_at(t, 24, 16, 1, 15.0), ce_deep, 0.02, "ceiling of the deep tunnel untouched")
	assert_near(_sheet_at(t, 8, 16, 1, 19.0), ce_thin, 0.02, "ceiling of the shallow tunnel untouched")
	assert_true(p.raycast(Vector3(24, 12, 6), Vector3(0, 0, 1), 20.0).is_empty(), "deep tunnel intact")
	assert_true(p.raycast(Vector3(8, 16, 6), Vector3(0, 0, 1), 20.0).is_empty(), "shallow tunnel intact")
	# сильная правка над толстой крышей: крыша не тоньше 1 м
	TerraVolumeEdit.tile_mode = TerraVolumeEdit.TileMode.MASKED
	TerraAreaOps.raise(t.world, 0, PackedVector2Array([Vector2(21, 12), Vector2(27, 12), Vector2(27, 20), Vector2(21, 20)]), 0.0, -6.0)
	await frames(3)
	TerraVolumeEdit.tile_mode = TerraVolumeEdit.TileMode.FOLLOW
	await frames(2)
	var roof := _vol_top(t, 24, 16) - _sheet_at(t, 24, 16, 1, 15.0)
	print("    masked edit −6 m over the deep tunnel: roof left %.2f m (top %.2f, tile %.2f)" % [roof, _vol_top(t, 24, 16), _h(t, 24, 16)])
	assert_gt(roof, 0.9, "the roof is not cut through")
	assert_near(_h(t, 24, 16), _vol_top(t, 24, 16), 0.05, "tiles = volume top there")
	assert_eq(_lone_columns(t, 2.5), 0, "no lone columns")


## Файл объёма версии 1 (до V4: основа + история правок) читается и переводится в плотность; после сохранения файл —
## версии 2 и загружается без пересчёта (та же плотность побитово, объём «чистый»).
func test_volume_file_v1_converts_to_v2() -> void:
	if _res["skip"] != "":
		return
	var dir := "user://terra_test_volume_v1_%d" % (randi() % 1000000)
	var w := TerraWorld.create(dir, {"name": "vol1", "spacing": 1.0, "levels": 3})
	assert_not_null(w, "world on disk")
	if w == null:
		return
	var t0 := w.editable_tile(0, 0, 0)
	var hh := PackedFloat32Array()
	hh.resize(w.n * w.n)
	hh.fill(10.0)
	t0.heights = hh
	w.mark_dirty(t0)
	# файл версии 1, как его писал V3: массив состояний {chunk, corner, cells, cell, apron, base, ops}
	var n2 := TerraVolumeEdit.CHUNK_CELLS + 2 * TerraVolumeEdit.APRON
	var base := PackedFloat32Array()
	base.resize((n2 + 1) * (n2 + 1))
	base.fill(10.0)
	var v1 := [{"chunk": Vector2i(1, 1), "corner": Vector3(30, 0, 30), "cells": Vector3i(n2, 24, n2), "cell": 0.5, "apron": 4,
		"base": base, "ops": [
			{"op": 0, "shape": 1, "a": Vector3(40, 4, 40), "b": Vector3(52, 4, 40), "r": 1.5, "smooth": 0.2, "n": 1},
			{"op": 2, "shape": 0, "a": Vector3(46, 4, 40), "r": 4.0, "smooth": 0.5, "fill": 0.5, "n": 2}]}]
	var f := FileAccess.open_compressed(dir.path_join(TerraVolumeEdit.VOLUME_FILE), FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	f.store_var(v1)
	f.close()
	var t := FakeTerrain.new()
	t.world = w
	add_child(t)
	_free_later.append(t)
	TerraVolumeEdit.load_pieces(t)
	await frames(3)
	var ps := TerraVolumeEdit.pieces_of(t)
	assert_eq(ps.size(), 1, "piece from the version 1 file")
	if ps.size() != 1:
		return
	var p: TerraVoxelPiece = ps[0]
	assert_true(not p.density.is_empty() and p.ops.is_empty() and p.base.is_empty(), "edit history turned into a density")
	assert_true(t.get_meta(&"terra_volume_dirty", false), "converted volume needs saving")
	assert_true(p.raycast(Vector3(41, 4, 40), Vector3(1, 0, 0), 10.0).is_empty(), "the tunnel is there")
	assert_near(_vol_top(t, 46, 40), 10.0, 0.05, "ground over it too")
	var st := TerraVolumeEdit.pieces_state(t)
	assert_eq(TerraVolumeEdit.save_pieces(t), OK, "saved")
	var f2 := FileAccess.open_compressed(dir.path_join(TerraVolumeEdit.VOLUME_FILE), FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	var v2 = f2.get_var()
	f2.close()
	assert_true(v2 is Dictionary and int((v2 as Dictionary).get("v", 0)) == 2, "the file is version 2 now")
	assert_true(FileAccess.file_exists(dir.path_join("volume_v1.bin")), "the version 1 file is kept next to it")
	# рельеф открыл другой мир (так делает проверка редактора): куски прежнего мира уходят, новый мир не тронут
	var w3 := TerraWorld.create_memory({"spacing": 1.0, "levels": 3})
	t.world = w3
	TerraVolumeEdit.load_pieces(t)
	await frames(2)
	assert_eq(TerraVolumeEdit.pieces_of(t).size(), 0, "pieces of the previous world are dropped when another world opens")
	assert_true(w3.holes.is_empty(), "…and cut nothing in the new world")
	t.world = w
	var t2 := FakeTerrain.new()
	t2.world = w
	add_child(t2)
	_free_later.append(t2)
	var ms0 := Time.get_ticks_usec()
	TerraVolumeEdit.load_pieces(t2)
	var ms := (Time.get_ticks_usec() - ms0) / 1000.0
	await frames(2)
	assert_true(_same_content(TerraVolumeEdit.pieces_state(t2), st), "version 2 loads the same density, bit for bit")
	assert_false(t2.get_meta(&"terra_volume_dirty", false), "loaded volume is clean")
	print("    volume file v1 -> v2: load of the baked density %.1f ms" % ms)
	TerraVolumeEdit.restore_pieces(t, [])
	TerraVolumeEdit.restore_pieces(t2, [])


## Отвесная яма фигурой (цилиндр r = 6.3 м, глубина 8 м) в земле 20 м. Яма остаётся объёмом сама по себе (отвесную
## стенку высоты тайлов не передают).
func _cylinder_pit(t: FakeTerrain) -> TerraVoxelPiece:
	var ed := TerraVolumeEdit.new()
	var cu := TerraVolumeCutter.new()
	t.add_child(cu)
	_free_later.append(cu)
	cu.shape = TerraVolumeCutter.Shape.CYLINDER
	cu.radius = 6.3
	cu.length = 14.0
	cu.rough = 0.0
	cu.smooth = 0.2
	var xf := Transform3D(Basis(Vector3(1, 0, 0), PI / 2.0), Vector3(16.2, 19, 16.3))
	ed.apply(t, cu.sweep_ops(xf, xf), {})
	await frames(2)
	var ps := TerraVolumeEdit.pieces_of(t)
	return ps[0] if ps.size() == 1 else null


## «Зубья» шире одного столбца: столбец или пара соседних, чей верх выше (гребень) или ниже (щель) обоих соседей по
## одной из осей больше чем на lim м (в ядрах кусков).
func _ridges(t: FakeTerrain, lim: float) -> int:
	var n := 0
	for p in TerraVolumeEdit.pieces_of(t):
		if p.columns.is_empty():
			continue
		var top: PackedFloat32Array = p.columns["top"]
		var sx := p.cells.x + 1
		for k in range(p.apron, p.cells.z - p.apron):
			for i in range(p.apron, p.cells.x - p.apron):
				var c := k * sx + i
				for ax: int in [1, sx]:
					var v := top[c]
					var a := top[c - ax]
					var b1 := top[c + ax]
					var b2 := top[c + 2 * ax]
					if v > maxf(a, b1) + lim or v < minf(a, b1) - lim:
						n += 1
					elif absf(v - b1) < 0.5 * lim and (minf(v, b1) > maxf(a, b2) + lim or maxf(v, b1) < minf(a, b2) - lim):
						n += 1
	return n


## Проба 23.12 (куски пользователя, «Сгладить» по дну ямы у входа в тоннель): на дне в 1–3 м от отвесной стенки
## вырастало кольцо «зубьев» до 2 м. Причина: среднее 3×3 отсчётов тайлов у стенки берёт отсчёты с её верха (на 8 м
## выше дна) — это не сглаживание, а перенос высоты через стенку; за кадр кисть ставит несколько отпечатков, и
## поднятый отсчёт успевает утянуть соседей. Теперь отсчёты у стенки закрыты для кисти (TerraVoxelPiece.tile_lock):
## она их не меняет, там работает объёмное сглаживание. Ровное дно остаётся ровным.
func test_smooth_brush_on_pit_floor_keeps_the_floor() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(_x, _z): return 20.0)
	var p: TerraVoxelPiece = await _cylinder_pit(t)
	assert_not_null(p, "pit with a vertical wall is a volume piece")
	if p == null:
		return
	var ctr := Vector2(16.2, 16.3)         # ось ямы; радиус 6.3 м, дно на 12 м
	var top0: PackedFloat32Array = p.columns["top"].duplicate()
	var ridges0 := _ridges(t, 1.0)
	var lk := p.tile_lock(2)
	var tn: Vector2i = lk["tn"]
	var g0: Vector2i = lk["g0"]
	var tl: PackedByteArray = lk["tl"]
	# закрыты отсчёты у стенки и только они: на оси ямы и в 12 м от неё — открыты
	var lock_at := func(x: int, z: int) -> int:
		return tl[(z - g0.y) * tn.x + (x - g0.x)]
	assert_eq(lock_at.call(16, 16), 0, "tile sample at the pit centre is open for the smoothing brush")
	assert_eq(lock_at.call(4, 16), 0, "tile sample 12 m from the pit is open")
	assert_eq(lock_at.call(10, 16), 1, "tile sample at the wall is locked")
	assert_eq(lock_at.call(22, 16), 1, "tile sample at the opposite wall is locked")
	var ed := TerraVolumeEdit.new()
	var snap := {}
	var br := TerraBrush.new()
	br.world = t.world
	br.op = TerraBrush.Op.SMOOTH
	br.radius = 5.0
	br.strength = 0.5
	TerraVolumeEdit.begin_tile_stroke(t, br, TerraVolumeEdit.TileMode.DETAIL, true)
	if OS.get_environment("TEST_NO_LOCK") == "1":
		br.locks = {}                    # проверка самой пробы: без закрытых отсчётов кольцо растёт
	var lastp := Vector3.INF
	br.begin_stroke(ctr.x + 3.0, ctr.y)
	for i in 24:
		# три отпечатка за кадр — как при быстром движении мыши
		for q in 3:
			var ang := TAU * (i * 3 + q) / 72.0 * 2.0
			var x := ctr.x + 3.0 * cos(ang)
			var z := ctr.y + 3.0 * sin(ang)
			br.stroke_to(x, z, 1.0 / 90.0)
			br.dab(x, z, 1.0 / 90.0)
			var pp := Vector3(x, t.world.height_at(x, z, 0), z)
			if lastp == Vector3.INF or lastp.distance_to(pp) >= 0.25 * br.radius:
				lastp = pp
				ed.apply(t, [{"op": 2, "shape": 0, "a": pp, "r": br.radius, "smooth": 0.05, "fill": 0.5, "detail_only": true}], snap, null, true)
		await frames(1)
	TerraVolumeEdit.flush_follow(t)
	br.end_stroke()
	TerraVolumeEdit.end_tile_stroke(br)
	await frames(3)
	var ps := TerraVolumeEdit.pieces_of(t)
	assert_eq(ps.size(), 1, "the pit piece is still there")
	if ps.size() != 1:
		return
	p = ps[0]
	var top: PackedFloat32Array = p.columns["top"]
	var sx := p.cells.x + 1
	var far := 0.0        # дно дальше 2.5 м от стенки
	var near := 0.0       # дно в 1…2.5 м от стенки
	var rim := 0.0        # земля дальше 2.5 м от края ямы
	var nfar := 0
	for k in range(p.apron, p.cells.z - p.apron + 1):
		for i in range(p.apron, p.cells.x - p.apron + 1):
			var c := k * sx + i
			var d := Vector2(p.corner.x + i * p.cell, p.corner.z + k * p.cell).distance_to(ctr)
			var dv := absf(top[c] - top0[c])
			if d < 6.3 - 2.5:
				far = maxf(far, dv)
				nfar += 1
			elif d < 6.3 - 1.0:
				near = maxf(near, dv)
			elif d > 6.3 + 2.5:
				rim = maxf(rim, dv)
	var ridges := _ridges(t, 1.0)
	print("    smooth brush on the pit floor: floor moved up to %.3f m (%d columns 2.5 m and more from the wall), %.3f m at 1…2.5 m from it; ground around %.3f m; ridges %d -> %d; pit depth at the centre %.2f m" % [
		far, nfar, near, rim, ridges0, ridges, 20.0 - _vol_top(t, ctr.x, ctr.y)])
	assert_gt(nfar, 100, "floor columns checked")
	assert_lt(far, 0.05, "flat floor away from the wall stays flat")
	assert_lt(near, 0.5, "floor near the wall: no ring pulled up by the wall top")
	assert_lt(rim, 0.05, "flat ground around the pit stays flat")
	assert_eq(ridges, ridges0, "no ridges or slits after the stroke")
	assert_near(_vol_top(t, ctr.x, ctr.y), 12.0, 0.05, "the pit is still 8 m deep")


## «Сгладить» вокруг ямы на ровном склоне: склон — плоскость, среднее 3×3 её не меняет, и рядом с ямой тоже (отсчёты
## у стенки кисть не меняет, но в среднее соседей они входят; если бы не входили, склон у края ямы полз бы вверх:
## проба 23.12 на кусках пользователя — до 4.5 м).
func test_smooth_brush_around_pit_keeps_the_slope() -> void:
	if _res["skip"] != "":
		return
	var slope := func(x, _z): return 20.0 + 0.2 * (x - 16.2)
	var t := _terrain(slope)
	var p: TerraVoxelPiece = await _cylinder_pit(t)
	assert_not_null(p, "pit with a vertical wall on a slope is a volume piece")
	if p == null:
		return
	var ctr := Vector2(16.2, 16.3)
	var ed := TerraVolumeEdit.new()
	var snap := {}
	var br := TerraBrush.new()
	br.world = t.world
	br.op = TerraBrush.Op.SMOOTH
	br.radius = 5.0
	br.strength = 0.5
	TerraVolumeEdit.begin_tile_stroke(t, br, TerraVolumeEdit.TileMode.DETAIL, true)
	var lastp := Vector3.INF
	br.begin_stroke(ctr.x + 8.5, ctr.y)
	for i in 30:
		for q in 3:
			var ang := TAU * (i * 3 + q) / 90.0 * 2.0
			var x := ctr.x + 8.5 * cos(ang)
			var z := ctr.y + 8.5 * sin(ang)
			br.stroke_to(x, z, 1.0 / 90.0)
			br.dab(x, z, 1.0 / 90.0)
			var pp := Vector3(x, t.world.height_at(x, z, 0), z)
			if lastp == Vector3.INF or lastp.distance_to(pp) >= 0.25 * br.radius:
				lastp = pp
				ed.apply(t, [{"op": 2, "shape": 0, "a": pp, "r": br.radius, "smooth": 0.05, "fill": 0.5, "detail_only": true}], snap, null, true)
		await frames(1)
	TerraVolumeEdit.flush_follow(t)
	br.end_stroke()
	TerraVolumeEdit.end_tile_stroke(br)
	await frames(3)
	var ps := TerraVolumeEdit.pieces_of(t)
	assert_eq(ps.size(), 1, "the pit piece is still there")
	if ps.size() != 1:
		return
	p = ps[0]
	var top: PackedFloat32Array = p.columns["top"]
	var sx := p.cells.x + 1
	var far := 0.0        # склон дальше 2.5 м от края ямы
	var near := 0.0       # склон в 1…2.5 м от края
	var nfar := 0
	for k in range(p.apron, p.cells.z - p.apron + 1):
		for i in range(p.apron, p.cells.x - p.apron + 1):
			var x := p.corner.x + i * p.cell
			var z := p.corner.z + k * p.cell
			var d := Vector2(x, z).distance_to(ctr)
			var dv := absf(top[k * sx + i] - float(slope.call(x, z)))
			if d > 6.3 + 2.5:
				far = maxf(far, dv)
				nfar += 1
			elif d > 6.3 + 1.0:
				near = maxf(near, dv)
	var tiles := 0.0      # тайлы вокруг клетки с объёмом (обычный рельеф) — тот же склон
	for z in range(-6, 39, 3):
		for x in range(-6, 39, 3):
			if x < 0 or x > 32 or z < 0 or z > 32:
				tiles = maxf(tiles, absf(_h(t, x, z) - float(slope.call(x, z))))
	print("    smooth brush around the pit on a slope: slope moved up to %.3f m (%d columns 2.5 m and more from the pit), %.3f m at 1…2.5 m; tiles around the cell %.3f m; ridges %d" % [
		far, nfar, near, tiles, _ridges(t, 1.0)])
	assert_gt(nfar, 1000, "slope columns checked")
	assert_lt(far, 0.03, "plane slope away from the pit stays a plane")
	assert_lt(near, 0.3, "slope near the pit: not pulled up or down by the pit")
	assert_lt(tiles, 0.01, "ordinary terrain around the cell: the same plane")
	assert_eq(_ridges(t, 1.0), 0, "no ridges or slits after the stroke")


## Проба 23.12 (куски пользователя): в полосе куска за краем клетки есть столбцы, залитые грунтом до верхнего слоя
## решётки (настоящий верх выше неё). Их «верх» = верх решётки, и подгонка решётки под мазок «Поднять» растила её
## на блок (8 м) за кадр — пока идёт мазок. Теперь такие столбцы в подгонке не участвуют.
func test_raise_brush_does_not_grow_the_lattice_without_need() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(_x, _z): return 20.0)
	var p: TerraVoxelPiece = await _cylinder_pit(t)
	assert_not_null(p, "pit piece")
	if p == null:
		return
	# три столбца в полосе (за краем клетки) — грунт до верха решётки
	var d := p.density
	var nx := p.cells.x + 1
	var nz := p.cells.z + 1
	for k in [30, 31, 32]:
		for j in p.cells.y + 1:
			d[(j * nz + k) * nx + 0] = p.band()
	p.density = d
	p.rev = TerraVoxelPiece.next_rev()
	p._mesh_all = true
	p._col_all = true
	p.rebuild()
	await frames(2)
	var ltop := p.corner.y + p.cells.y * p.cell
	assert_near((p.columns["top"] as PackedFloat32Array)[30 * nx], ltop, 0.01, "column filled to the lattice top: its top is the lattice top")
	assert_near(p.top_range().y, 20.0, 0.05, "top range of the piece ignores such columns")
	var ny0 := p.cells.y
	await _tile_stroke(t, func(br: TerraBrush) -> void:
		br.op = TerraBrush.Op.RAISE
		br.radius = 8.0
		br.strength = 1.5,
		[Vector2(8, 8), Vector2(10, 9), Vector2(12, 10), Vector2(14, 11), Vector2(16, 12), Vector2(18, 13), Vector2(20, 14),
		Vector2(22, 15), Vector2(22, 17), Vector2(20, 19), Vector2(18, 21), Vector2(16, 23)])
	var ps := TerraVolumeEdit.pieces_of(t)
	assert_eq(ps.size(), 1, "the pit piece is still there")
	if ps.size() != 1:
		return
	p = ps[0]
	var rise := _h(t, 9, 8) - 20.0          # рядом с ямой, под началом мазка
	print("    raise next to a column filled to the lattice top: ground +%.2f m, lattice %d -> %d layers" % [rise, ny0, p.cells.y])
	assert_gt(rise, 0.02, "the stroke raised the ground")
	assert_lt(p.cells.y - ny0, 2 * TerraVoxelPiece.BLOCK + 1, "lattice grows only as far as the ground needs")


## Лишние слои решётки (выросла под шар сглаживания или без нужды) убираются при загрузке мира: поверхность та же.
func test_trim_removes_spare_lattice_layers() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(_x, _z): return 20.0)
	var p: TerraVoxelPiece = await _cylinder_pit(t)
	assert_not_null(p, "pit piece")
	if p == null:
		return
	var tdiff := func(a: PackedFloat32Array, b: PackedFloat32Array) -> float:
		if a.size() != b.size():
			return INF
		var m := 0.0
		for q in a.size():
			m = maxf(m, absf(a[q] - b[q]))
		return m
	# решётка нового куска — по рамке фигуры (цилиндр торчал над землёй): сначала к запасу нового куска
	if p.trim_y():
		p.rebuild()
		await frames(2)
	assert_false(p.trim_y(), "nothing to trim twice")
	var ny0 := p.cells.y
	var y0 := p.corner.y
	var top0: PackedFloat32Array = p.columns["top"].duplicate()
	var tris0 := p.tri_count
	var rev0 := p.rev
	p.ensure_y(p.corner.y - 37.0, p.corner.y + p.cells.y * p.cell + 61.0)
	p.rebuild()
	await frames(2)
	var ny1 := p.cells.y
	assert_gt(ny1, ny0 + 180, "lattice grown by 98 m")
	assert_lt(tdiff.call(p.columns["top"], top0), 1e-4, "growth keeps the surface")
	assert_true(p.trim_y(), "grown lattice is trimmed")
	p.rebuild()
	await frames(2)
	print("    trim: lattice %d -> %d -> %d layers, bottom %.1f -> %.1f m, triangles %d -> %d" % [ny0, ny1, p.cells.y, y0, p.corner.y,
		tris0, p.tri_count])
	assert_eq(p.cells.y, ny0, "back to the size before the growth")
	assert_near(p.corner.y, y0, 1e-4, "bottom where it was")
	assert_lt(tdiff.call(p.columns["top"], top0), 1e-4, "trim keeps the surface")
	assert_eq(p.tri_count, tris0, "the mesh is the same")
	assert_eq(p.rev, rev0, "content number is the same")
	assert_eq(p._block_mi.size(), p._blocks.size(), "one mesh instance per block, none left from the bigger lattice")
	assert_false(p.trim_y(), "nothing more to trim")
	var hit: Dictionary = p.raycast(Vector3(16.2, 30.0, 16.3), Vector3.DOWN, 100.0)
	assert_false(hit.is_empty(), "ray from above hits the pit floor")
	if not hit.is_empty():
		assert_near((hit["point"] as Vector3).y, 12.0, 0.05, "pit floor where it was")


## Высота листа полости (kind 0 — пол, 1 — потолок) в точке (x, z) у высоты ref; NaN — нет.
func _sheet_at(t: FakeTerrain, x: float, z: float, kind: int, ref: float) -> float:
	for p in TerraVolumeEdit.pieces_of(t):
		var i := roundi((x - p.corner.x) / p.cell)
		var k := roundi((z - p.corner.z) / p.cell)
		if i < p.apron or k < p.apron or i > p.cells.x - p.apron or k > p.cells.z - p.apron:
			continue
		var r: Dictionary = p.core().call("voxel_sheet", p.density, p.cells, p.cell, p.corner.y, kind, ref, 6.0, p.apron)
		var v: float = (r["sheet"] as PackedFloat32Array)[k * (p.cells.x + 1) + i]
		if not is_nan(v):
			return v
	return NAN


## Кисти рельефа внутри тоннеля «по листу» (23.12, пункт 4): пол и потолок меняются той же кистью, что рельеф.
## Тоннель — цилиндр радиуса 3 м на глубине 12 м (ось y = 8, вдоль x), через две клетки.
func test_sheet_brushes_on_tunnel_floor_and_ceiling() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(_x, _z): return 20.0)
	var ed := TerraVolumeEdit.new()
	ed.apply(t, [{"op": 0, "shape": 1, "a": Vector3(8, 8, 16), "b": Vector3(56, 8, 16), "r": 3.0, "smooth": 0.2}])
	await frames(2)
	assert_eq(TerraVolumeEdit.pieces_of(t).size(), 2, "tunnel through two cells")
	var fl0 := _sheet_at(t, 20, 16, 0, 5.0)
	var ce0 := _sheet_at(t, 20, 16, 1, 11.0)
	assert_near(fl0, 5.0, 0.15, "tunnel floor on the axis")
	assert_near(ce0, 11.0, 0.15, "tunnel ceiling on the axis")
	assert_eq(TerraVolumeEdit.sheet_kind(t, Vector3(20, fl0, 16)), 0, "point on the floor: floor sheet")
	assert_eq(TerraVolumeEdit.sheet_kind(t, Vector3(20, ce0, 16)), 1, "point on the ceiling: ceiling sheet")
	assert_eq(TerraVolumeEdit.sheet_kind(t, Vector3(20, 8.0, 20.5)), -1, "point beside the tunnel: no sheet")
	var tiles0 := {}
	for x in range(10, 55, 4):
		tiles0[x] = _h(t, x, 16)
	var br := TerraBrush.new()
	br.world = t.world
	br.radius = 5.0
	# «Задать высоту»: пол — на 6 м (на метр выше), мазок вдоль тоннеля через границу клеток (x = 32)
	br.op = TerraBrush.Op.SET
	br.target = 6.0
	br.strength = 1.0
	TerraVolumeEdit.in_stroke = true
	for i in 17:
		ed.sheet_dab(t, br, Vector3(24.0 + i, fl0, 16.0), 0, 1.0 / 30.0)
		await frames(1)
	var fmax := 0.0
	for x in range(26, 39):
		for dz in [-1.0, 0.0, 1.0]:
			fmax = maxf(fmax, absf(_sheet_at(t, x, 16.0 + dz, 0, 6.0) - 6.0))
	var ce1 := _sheet_at(t, 32, 16, 1, 11.0)
	print("    set height on the tunnel floor: floor 5.0 -> 6.0 m within %.3f m (26…38 m along the tunnel, across the cell border); ceiling %.3f -> %.3f" % [
		fmax, ce0, ce1])
	var row := []
	for q in range(-7, 8):
		row.append(snappedf(_sheet_at(t, 32, 16.0 + q * 0.5, 0, 6.0), 0.01))
	print("    floor across the tunnel at x = 32 (z = 12.5…19.5, step 0.5): ", row)
	assert_lt(fmax, 0.05, "floor under the brush is at the set height, also across the cell border")
	assert_near(ce1, ce0, 0.02, "ceiling untouched by the floor brush")
	# «Выровнять» с половинной силой к 4 м: пол опускается (не ниже цели)
	br.op = TerraBrush.Op.FLATTEN
	br.target = 4.0
	br.strength = 0.5
	for i in 6:
		ed.sheet_dab(t, br, Vector3(32.0, 6.0, 16.0), 0, 1.0 / 30.0)
		await frames(1)
	var row2 := []
	for q in range(-7, 8):
		row2.append(snappedf(_sheet_at(t, 32, 16.0 + q * 0.5, 0, 5.0), 0.01))
	print("    after flatten to 4 m: ", row2)
	var f2 := _sheet_at(t, 32, 16, 0, 5.0)
	assert_true(f2 < 4.3 and f2 > 3.95, "flatten lowers the floor toward the target (%.2f m, target 4)" % f2)
	# «Шум» по потолку: потолок меняется, пол — нет
	var fl_before := _sheet_at(t, 44, 16, 0, 5.0)
	br.op = TerraBrush.Op.NOISE
	br.strength = 3.0
	br.noise_freq = 0.3
	for i in 10:
		ed.sheet_dab(t, br, Vector3(44.0, ce0, 16.0), 1, 1.0 / 30.0)
		await frames(1)
	var cmin := INF
	var cmax := -INF
	for x in range(41, 48):
		var cv := _sheet_at(t, x, 16, 1, 11.0)
		if not is_nan(cv):
			cmin = minf(cmin, cv)
			cmax = maxf(cmax, cv)
	TerraVolumeEdit.in_stroke = false
	print("    noise on the tunnel ceiling: %.2f…%.2f m (was %.2f); floor there %.3f -> %.3f; lone columns %d, ridges %d" % [
		cmin, cmax, ce0, fl_before, _sheet_at(t, 44, 16, 0, 5.0), _lone_columns(t, 2.0), _ridges(t, 1.0)])
	assert_gt(cmax - cmin, 0.15, "noise made the ceiling uneven")
	assert_near(_sheet_at(t, 44, 16, 0, 5.0), fl_before, 0.02, "floor untouched by the ceiling brush")
	# земля над тоннелем не менялась, тоннель проходим
	var dt := 0.0
	for x: int in tiles0:
		dt = maxf(dt, absf(_h(t, x, 16) - float(tiles0[x])))
	assert_lt(dt, 0.001, "ground above the tunnel untouched")
	var hit := {}
	for p in TerraVolumeEdit.pieces_of(t):
		var r: Dictionary = p.raycast(Vector3(12, 8.5, 16), Vector3(1, 0, 0), 40.0)
		if not r.is_empty():
			hit = r
	assert_true(hit.is_empty(), "ray along the tunnel above the raised floor passes 40 m")


## Приёмка 4: «Поднять» кистью с центром в яме с отвесной стенкой — у стенки нет ни горбов, ни провалов: каждый узел
## объёма (и между отсчётами тайлов) поднят ровно на то, на что кисть подняла бы его на обычном рельефе. Сравнение —
## с тем же мазком по ровному рельефу.
## «Сгладить» по листу (23.12): шум по полу тоннеля, затем сглаживание тем же счётом, что по тайлам — неровность пола
## падает, потолок и ширина тоннеля не меняются (объёмное сглаживание съедало стенки).
func test_smooth_on_tunnel_floor_uses_the_sheet() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(_x, _z): return 20.0)
	var ed := TerraVolumeEdit.new()
	ed.apply(t, [{"op": 0, "shape": 1, "a": Vector3(8, 8, 16), "b": Vector3(56, 8, 16), "r": 3.0, "smooth": 0.2}])
	await frames(2)
	var br := TerraBrush.new()
	br.world = t.world
	br.radius = 5.0
	br.op = TerraBrush.Op.NOISE
	br.strength = 6.0
	br.noise_freq = 0.3
	TerraVolumeEdit.in_stroke = true
	for i in 12:
		ed.sheet_dab(t, br, Vector3(26.0 + i, 5.0, 16.0), 0, 1.0 / 30.0)
		await frames(1)
	var rough := func() -> float:
		var sum := 0.0
		var c := 0
		for xi in range(0, 21):
			var x := 27.0 + xi * 0.5
			var h := _sheet_at(t, x, 16.0, 0, 5.0)
			var a := _sheet_at(t, x - 0.5, 16.0, 0, 5.0)
			var b := _sheet_at(t, x + 0.5, 16.0, 0, 5.0)
			if not (is_nan(h) or is_nan(a) or is_nan(b)):
				sum += absf(h - 0.5 * (a + b))
				c += 1
		return sum / maxf(1.0, c)
	var width := func() -> int:
		var c := 0
		for q in range(-12, 13):
			if not is_nan(_sheet_at(t, 32.0, 16.0 + q * 0.5, 0, 5.0)):
				c += 1
		return c
	var r0: float = rough.call()
	var w0: int = width.call()
	var ce0 := _sheet_at(t, 32, 16, 1, 11.0)
	br.op = TerraBrush.Op.SMOOTH
	br.strength = 1.0
	var passes := TerraVolumeEdit.sheet_smooth_passes(t)
	for i in 12:
		ed.sheet_dab(t, br, Vector3(26.0 + i, 5.0, 16.0), 0, 1.0 / 30.0, passes)
		await frames(1)
	TerraVolumeEdit.in_stroke = false
	var r1: float = rough.call()
	var w1: int = width.call()
	var ce1 := _sheet_at(t, 32, 16, 1, 11.0)
	print("    smooth on the tunnel floor (%d passes per dab): roughness %.4f -> %.4f m; floor columns across %d -> %d; ceiling %.3f -> %.3f; lone columns %d" % [
		passes, r0, r1, w0, w1, ce0, ce1, _lone_columns(t, 2.0)])
	assert_gt(r0, 0.01, "noise made the floor rough")
	assert_lt(r1, 0.25 * r0, "smoothing removes the roughness of the floor")
	assert_eq(w1, w0, "tunnel width at the floor unchanged")
	assert_near(ce1, ce0, 0.02, "ceiling untouched by smoothing the floor")
	assert_eq(_lone_columns(t, 2.0), 0, "no lone columns")


func test_raise_in_pit_follows_the_brush_at_every_node() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(_x, _z): return 20.0)
	var p: TerraVoxelPiece = await _cylinder_pit(t)
	assert_not_null(p, "pit with a vertical wall is a volume piece (no cavity needed)")
	if p == null:
		return
	var plain := _terrain(func(_x, _z): return 20.0)
	var setup := func(br: TerraBrush) -> void:
		br.op = TerraBrush.Op.RAISE
		br.radius = 10.0
		br.strength = 6.0
	var pts := []
	for i in 30:
		pts.append(Vector2(16.0 + 0.1 * i, 16.0))
	await _tile_stroke(plain, setup, pts)
	await _tile_stroke(t, setup, pts)
	var top: PackedFloat32Array = p.columns["top"]
	var sx := p.cells.x + 1
	var e_out := 0.0
	var e_in := 0.0
	for k in range(p.apron, p.cells.z - p.apron + 1):
		for i in range(p.apron, p.cells.x - p.apron + 1):
			var x := p.corner.x + i * p.cell
			var z := p.corner.z + k * p.cell
			var rho := Vector2(x - 16.2, z - 16.3).length()
			var d := _h(plain, x, z) - 20.0
			if rho > 6.55:
				e_out = maxf(e_out, absf(top[k * sx + i] - 20.0 - d))
			elif rho < 6.05:
				e_in = maxf(e_in, absf(top[k * sx + i] - 12.0 - d))
	var lo := INF
	var hi := -INF
	for a in [0.3, 1.2, 2.1, 3.0, 4.0, 5.2]:
		for y in [19.0, 20.0, 21.0, 22.0]:
			var r: Dictionary = p.raycast(Vector3(16.2, y, 16.3), Vector3(cos(a), 0.0, sin(a)), 12.0)
			if not r.is_empty():
				lo = minf(lo, float(r["t"]))
				hi = maxf(hi, float(r["t"]))
	print("    raise r 10 with the centre in the pit (floor +%.2f m, rim +%.2f m): nodes outside the wall vs the brush %.3f m, on the floor %.3f m; wall at %.2f…%.2f m from the axis (was 6.30)" % [
		_h(plain, 16, 16) - 20.0, _h(plain, 16, 23) - 20.0, e_out, e_in, lo, hi])
	assert_gt(_h(plain, 16, 16) - _h(plain, 16, 23), 1.0, "the brush raises the floor more than the rim")
	assert_lt(e_out, 0.02, "ground outside the wall: every node raised as on plain terrain (no humps at the rim)")
	assert_lt(e_in, 0.02, "pit floor: every node raised as on plain terrain (no dips under the wall)")
	assert_true(lo > 6.2 and hi < 6.4, "the wall stays where it was")


## Приёмка 5: «Выровнять» над ямой с отвесной стенкой — ровно во всех узлах объёма, а не только в отсчётах тайлов
## (проба 22.12: между отсчётами оставалось ±4 м). Наполовину (сила 0.5) — дно поднимается наполовину, край остаётся;
## после полного выравнивания клетка снова обычный рельеф.
func test_flatten_over_pit_is_flat_at_every_node() -> void:
	if _res["skip"] != "":
		return
	var poly := PackedVector2Array([Vector2(6, 6), Vector2(27, 6), Vector2(27, 27), Vector2(6, 27)])
	var span := func(p: TerraVoxelPiece) -> Vector2:
		var top: PackedFloat32Array = p.columns["top"]
		var sx := p.cells.x + 1
		var lo := INF
		var hi := -INF
		for k in range(p.apron + 8, p.cells.z - p.apron - 12):
			for i in range(p.apron + 8, p.cells.x - p.apron - 12):
				lo = minf(lo, top[k * sx + i])
				hi = maxf(hi, top[k * sx + i])
		return Vector2(lo, hi)
	var t := _terrain(func(_x, _z): return 20.0)
	var p: TerraVoxelPiece = await _cylinder_pit(t)
	assert_not_null(p, "pit piece")
	if p == null:
		return
	TerraVolumeEdit.tile_contract = true
	TerraAreaOps.flatten(t.world, 0, poly, 0.0, 20.0, 0.5)
	await frames(3)
	var s1: Vector2 = span.call(p)
	var c1 := _vol_top(t, 16, 16)
	TerraAreaOps.flatten(t.world, 0, poly, 0.0, 20.0)
	await frames(3)
	TerraVolumeEdit.tile_contract = false
	var s2: Vector2 = span.call(p)
	print("    flatten over the pit: by half — volume top %.2f…%.2f m (floor 12 -> %.2f); in full — %.3f…%.3f m, volume columns left %d" % [
		s1.x, s1.y, c1, s2.x, s2.y, p.volume_columns(2)])
	assert_near(c1, 16.0, 0.05, "half strength: the floor is half way up")
	assert_true(s1.x > 15.9 and s1.y < 20.1, "half strength: nothing below the floor or above the ground")
	assert_true(s2.x > 19.97 and s2.y < 20.03, "full strength: flat at every node")
	var mr := TerraVolumeEdit.merge(t, {})
	assert_eq(int(mr["merged"]), 1, "flattened pit: the cell is plain terrain again")




## Сетка по блокам (22.12): после правки пересобираются только задетые блоки — итоговая сетка та же, что при сборке
## всех блоков заново (те же грани, вершины до 0.1 мм); решётка, выросшая вниз, блоков не теряет.
func test_block_mesh_equals_full_mesh() -> void:
	if _res["skip"] != "":
		return
	var t := _terrain(func(x, z): return 20.0 + 2.0 * sin(x * 0.3) + 1.5 * cos(z * 0.4))
	var ed := TerraVolumeEdit.new()
	ed.apply(t, [{"op": 0, "shape": 1, "a": Vector3(8, 9, 16), "b": Vector3(24, 9, 16), "r": 3.0, "smooth": 0.2}], {})
	await frames(2)
	var ps := TerraVolumeEdit.pieces_of(t)
	assert_eq(ps.size(), 1, "one piece")
	if ps.size() != 1:
		return
	var p: TerraVoxelPiece = ps[0]
	var c := TerraVoxelPiece.core()
	var full := func() -> Array:
		var q := p._grid()
		q["density"] = p.density
		q["ops"] = []
		q["block"] = TerraVoxelPiece.BLOCK
		q["block_all"] = true
		var r: Dictionary = c.call("voxel_build", q)
		var keep := []
		var to_local := Transform3D(Basis.IDENTITY, Vector3(-p.corner.x, 0.0, -p.corner.z))
		for b: Array in r["blocks"]:
			if not (b[3] as PackedInt32Array).is_empty():
				b[1] = to_local * (b[1] as PackedVector3Array)       # как хранит кусок: от (corner.x, 0, corner.z)
				keep.append(b)
		keep.sort_custom(func(a, b): return int(a[0]) < int(b[0]))
		return keep
	var mine := func() -> Array:
		var keep: Array = p._blocks.values()
		keep.sort_custom(func(a, b): return int(a[0]) < int(b[0]))
		return keep
	# те же блоки, те же грани; вершины — с точностью 0.1 мм (после роста решётки вниз высота вершины считается от
	# другого угла — отличие в последнем знаке float)
	var same := func(a: Array, b: Array) -> bool:
		if a.size() != b.size():
			return false
		for i in a.size():
			if int(a[i][0]) != int(b[i][0]) or a[i][3] != b[i][3]:
				return false
			var pa: PackedVector3Array = a[i][1]
			var pb: PackedVector3Array = b[i][1]
			if pa.size() != pb.size():
				return false
			for v in pa.size():
				if pa[v].distance_squared_to(pb[v]) > 1.0e-8:
					return false
		return true
	assert_true(same.call(mine.call(), full.call()), "fresh piece: blocks = full mesh")
	var nb0 := p._blocks.size()
	# правки разного вида: шар, сглаживание, кисть рельефа сверху, рост решётки вниз
	ed.apply(t, [{"op": 0, "shape": 0, "a": Vector3(20, 14, 20), "r": 3.0, "smooth": 0.3}], {})
	await frames(2)
	assert_true(same.call(mine.call(), full.call()), "after a dig: blocks = full mesh")
	ed.apply(t, [{"op": 2, "shape": 0, "a": Vector3(16, 8, 16), "r": 8.0, "smooth": 0.5, "fill": 0.5}], {})
	await frames(2)
	assert_true(same.call(mine.call(), full.call()), "after smoothing: blocks = full mesh")
	TerraAreaOps.raise(t.world, 0, PackedVector2Array([Vector2(4, 4), Vector2(14, 4), Vector2(14, 14), Vector2(4, 14)]), 0.0, 1.5)
	await frames(3)
	assert_true(same.call(mine.call(), full.call()), "after a terrain brush: blocks = full mesh")
	ed.apply(t, [{"op": 0, "shape": 0, "a": Vector3(14, p.corner.y - 3.0, 14), "r": 4.0, "smooth": 0.3}], {})
	await frames(2)
	assert_true(same.call(mine.call(), full.call()), "after the grid has grown down: blocks = full mesh")
	assert_eq(p._block_mi.size(), p._blocks.size(), "one mesh instance per block with surface")
	var tris := 0
	for mi: MeshInstance3D in p._block_mi.values():
		tris += mi.mesh.surface_get_array_index_len(0) / 3
	assert_eq(tris, p.tri_count, "triangles in the scene = triangles of the blocks")
	print("    block mesh: %d blocks with surface at first, %d now; piece %s cells, %d triangles" % [nb0, p._blocks.size(), p.cells, tris])

