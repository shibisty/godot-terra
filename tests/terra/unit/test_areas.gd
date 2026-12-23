extends "res://tests/terra/framework/test_case.gd"
## Раздел 22: области (перо) — контур Безье, маска с мягким краем, зона / влажность по области в правилах (и
## частичный пересчёт только задетых тайлов), операции с рельефом (поднять, выровнять, сгладить), заплатка
## (гармоническая — плоскость восстанавливается), захват → перенос / копия с поворотом и масштабом высот, разрезы.

const N := 257


func before_each() -> void:
	if not TerraAreaOps.available():
		skip("terracore 0.6 not loaded")


func _flat(h := 10.0) -> TerraWorld:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 3})
	for z in range(-1, 2):
		for x in range(-1, 2):
			w.mark_dirty(TerraTile.create(0, Vector2i(x, z), N, h))
	return w


func _square(cx: float, cz: float, half: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(cx - half, cz - half), Vector2(cx + half, cz - half),
		Vector2(cx + half, cz + half), Vector2(cx - half, cz + half)])


func _area_of(p: PackedVector2Array) -> float:
	var s := 0.0
	for i in p.size():
		var a := p[i]
		var b := p[(i + 1) % p.size()]
		s += a.x * b.y - b.x * a.y
	return absf(s) * 0.5


func test_outline_bezier() -> void:
	var a := TerraArea.new()
	for p in _square(0, 0, 10):
		a.add_point(p)
	var o := a.outline(0.1)
	assert_eq(o.size(), 4, "corners only — 4 points")
	assert_near(_area_of(o), 400.0, 1e-3)
	# ручки на всех точках — контур выпуклее (ближе к кругу, но шире квадрата по серединам сторон)
	for i in 4:
		var d := a.anchors[i].normalized().orthogonal() * 8.0
		a.set_point_handles(i, -d)
	var o2 := a.outline(0.1)
	assert_gt(o2.size(), 20, "curves subdivided")
	var mx := 0.0
	for p in o2:
		mx = maxf(mx, absf(p.x))
	assert_gt(mx, 10.0, "bulges past the square on the sides")
	a.remove_last_point()
	assert_eq(a.point_count(), 3)
	assert_eq(a.handles_in.size(), 3)
	a.free()


func test_area_node_world_polygon() -> void:
	var a := TerraArea.new()
	for p in _square(0, 0, 10):
		a.add_point(p)
	a.transform = Transform3D(Basis(Vector3.UP, PI * 0.25).scaled(Vector3(2, 1, 2)), Vector3(100, 5, 50))
	var wp := a.world_polygon()
	assert_near(_area_of(wp), 1600.0, 0.5, "scaled ×2 → area ×4")
	var c := TerraAreaOps.poly_rect(wp).get_center()
	assert_near(c.x, 100.0, 1e-3)
	assert_near(c.y, 50.0, 1e-3)
	# правило зоны (TerraZoneSet) — с материалами (T5); здесь только «выделение — без правила»
	a.kind = TerraArea.Kind.SELECTION
	assert_true(a.rule_dict(null).is_empty(), "selection → no rule")
	a.free()


func _ramp_world() -> TerraWorld:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 3})
	for z in range(-1, 2):
		for x in range(-1, 2):
			var t := TerraTile.create(0, Vector2i(x, z), N, 0.0)
			for j in N:
				for i in N:
					var gx := x * 256 + i
					var d := maxf(0.0, float(gx - 128))
					t.heights[j * N + i] = 10.0 + (0.004 * d * d if d < 125.0 else 62.5 + (d - 125.0))
			w.mark_dirty(t)
	return w


func test_raise_flatten_smooth_undo() -> void:
	if _res["skip"] != "":
		return
	var w := _flat(10.0)
	var poly := _square(100, 100, 40)
	var snap := TerraAreaOps.raise(w, 0, poly, 10.0, 5.0)
	assert_false(snap.has("error"))
	assert_near(w.height_at(100.0, 100.0), 15.0, 1e-3, "inside raised")
	assert_near(w.height_at(55.0, 100.0), 10.0, 1e-4, "outside untouched")
	var hm := w.height_at(65.0, 100.0)
	assert_gt(hm, 10.0, "feather: partial")
	assert_lt(hm, 15.0, "feather: partial")
	# выровнять к 12 м
	var s2 := TerraAreaOps.flatten(w, 0, poly, 0.0, 12.0)
	assert_near(w.height_at(100.0, 100.0), 12.0, 1e-3)
	# отмена — исходная высота
	TerraBrush.apply_snapshot(w, s2["before"])
	TerraBrush.apply_snapshot(w, snap["before"])
	assert_near(w.height_at(100.0, 100.0), 10.0, 1e-4, "undo restores")
	# сглаживание: ступенька становится пологой внутри области
	TerraAreaOps.raise(w, 0, _square(100, 100, 10), 0.0, 10.0)
	var before := w.height_at(111.0, 100.0) - w.height_at(109.0, 100.0)
	TerraAreaOps.smooth(w, 0, _square(100, 100, 30), 5.0, 4.0)
	var after := w.height_at(111.0, 100.0) - w.height_at(109.0, 100.0)
	assert_lt(absf(after), absf(before) * 0.6, "step softened")
	# шов тайлов: отсчёт на общем крае совпадает у соседей
	TerraAreaOps.raise(w, 0, _square(256, 100, 20), 0.0, 3.0)
	var a := w.cached(0, 0, 0).heights[100 * N + 256]
	var b := w.cached(0, 1, 0).heights[100 * N + 0]
	assert_near(a, b, 1e-5, "tile border consistent")


func test_inpaint_plane() -> void:
	if _res["skip"] != "":
		return
	var W := 120
	var h := PackedFloat32Array()
	var m := PackedFloat32Array()
	h.resize(W * W)
	m.resize(W * W)
	for j in W:
		for i in W:
			var inside := Vector2(i - 60, j - 60).length() < 40.0
			h[j * W + i] = 100.0 if inside else 3.0 + 0.2 * i - 0.1 * j
			m[j * W + i] = 1.0 if inside else 0.0
	var o: PackedFloat32Array = TerraNative.core().call("inpaint_laplace", h, m, W, W, 40)
	var err := 0.0
	for j in W:
		for i in W:
			err = maxf(err, absf(o[j * W + i] - (3.0 + 0.2 * i - 0.1 * j)))
	assert_lt(err, 0.05, "plane restored under the patch (multigrid)")


func _bump_world() -> TerraWorld:
	var w := _flat(10.0)
	for z in range(-1, 2):
		for x in range(-1, 2):
			var t := w.cached(0, x, z)
			for j in N:
				for i in N:
					var gx := x * 256 + i
					var gz := z * 256 + j
					# вытянутый вдоль x бугор в (60, 60)
					var d := Vector2((gx - 60) / 12.0, (gz - 60) / 4.0)
					t.heights[j * N + i] += 8.0 * exp(-d.length_squared())
			w.mark_dirty(t)
	return w


func test_capture_move_paste() -> void:
	if _res["skip"] != "":
		return
	var w := _bump_world()
	var poly := _square(60, 60, 30)
	var t0 := Transform3D(Basis(), Vector3(60, 0, 60))
	var clip := TerraAreaOps.capture(w, 0, poly, 4.0, t0)
	assert_false(clip.has("error"))
	assert_near(w.height_at(60.0, 60.0), 18.0, 0.01)
	# перенос на +120 по x, масштаб высот ×1.5 (относительно высоты узла 0)
	var t1 := Transform3D(Basis().scaled(Vector3(1, 1.5, 1)), Vector3(180, 0, 60))
	var snap := TerraAreaOps.move(w, clip, t1)
	assert_false(snap.has("error"), str(snap.get("error", "")))
	assert_near(w.height_at(60.0, 60.0), 10.0, 0.3, "old place patched flat")
	assert_near(w.height_at(180.0, 60.0), 27.0, 0.05, "moved, heights ×1.5 (18·1.5)")
	# копия с поворотом на 90°: вытянутость теперь вдоль z
	var t2 := Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(60, 0, 180))
	TerraAreaOps.paste(w, clip, t2, TerraAreaOps.Mode.REPLACE)
	var along_z := w.height_at(60.0, 192.0) - 10.0
	var along_x := w.height_at(72.0, 180.0) - 10.0
	assert_gt(along_z, along_x * 5.0, "rotated: long axis now z")
	# «добавить рельеф» к ровному месту с подъёмом узла на 2 м: бугор + 2
	var t3 := Transform3D(Basis(), Vector3(180, 2, 180))
	TerraAreaOps.paste(w, clip, t3, TerraAreaOps.Mode.ADD)
	assert_near(w.height_at(180.0, 180.0), 10.0 + 8.0 + 2.0, 0.1, "add detail + offset")
	assert_near(w.height_at(180.0 + 29.0, 180.0 + 29.0), 10.0, 0.5, "add: edge stays near base")
	# отмена переноса
	TerraBrush.apply_snapshot(w, snap["before"])
	assert_near(w.height_at(60.0, 60.0), 18.0, 0.01, "undo move")


func test_erode_in_area() -> void:
	if _res["skip"] != "":
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 3})
	for z in range(-1, 2):
		for x in range(-1, 2):
			var t := TerraTile.create(0, Vector2i(x, z), N, 0.0)
			for j in N:
				for i in N:
					var gx := x * 256 + i
					var gz := z * 256 + j
					t.heights[j * N + i] = 60.0 - 0.25 * gx + 0.6 * sin(gz * 0.37) * sin(gx * 0.23)
			w.mark_dirty(t)
	var poly := _square(100, 100, 40)
	var hb := w.height_at(20.0, 100.0)
	var snap := TerraAreaOps.erode(w, 0, poly, 5.0, 2.0, 24)
	assert_false(snap.has("error"), str(snap.get("error", "")))
	var changed := 0
	for i in range(64, 136, 2):
		if absf(w.cached(0, 0, 0).heights[100 * N + i] - (snap["before"][TerraWorld.make_key(0, 0, 0)]["h"] as PackedFloat32Array)[100 * N + i]) > 1e-3:
			changed += 1
	assert_gt(changed, 3, "channels cut inside")
	assert_near(w.height_at(20.0, 100.0), hb, 1e-5, "outside untouched")


func test_split() -> void:
	if _res["skip"] != "":
		return
	var poly := _square(0, 0, 10)
	var parts := TerraAreaOps.split_line(poly, Vector2(-20, -5), Vector2(20, 5))
	assert_eq(parts.size(), 2)
	assert_near(_area_of(parts[0]) + _area_of(parts[1]), 400.0, 1e-2, "line split keeps area")
	var cells := TerraAreaOps.split_voronoi(poly, 5, 3)
	assert_eq(cells.size(), 5)
	var s := 0.0
	for c in cells:
		s += _area_of(c)
	assert_near(s, 400.0, 0.5, "voronoi cells tile the area")


func test_terrain_collects_areas() -> void:
	if _res["skip"] != "":
		return
	var root := Node3D.new()
	add_child(root)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.position = Vector3(0, 300, 0)
	cam.make_current()
	var t := TerraTerrain.new()
	t.world_path = tmp_path("terrain_area_world")
	root.add_child(t)
	await frames(2)
	var a := TerraArea.new()
	for p in _square(0, 0, 50):
		a.add_point(p)
	a.kind = TerraArea.Kind.WET
	t.add_child(a)
	await frames(1)
	# правила областей в рендере (renderer.areas) — с материалами (T5); здесь — сбор областей узлом
	assert_eq(t.areas().size(), 1, "terrain collects its areas")
	assert_true(t.areas_dirty, "adding an area marks rules dirty")
	# перенос узла — мировой контур сдвинут
	a.position = Vector3(100, 0, 0)
	assert_near(TerraAreaOps.poly_rect(t.areas()[0].world_polygon()).get_center().x, 100.0, 0.5, "moved")
	a.queue_free()
	await frames(2)
	assert_true(t.areas().is_empty(), "removed")
	root.queue_free()
	await frames(2)


func _poly2(f: PackedFloat64Array) -> PackedVector2Array:
	var o := PackedVector2Array()
	for i in range(0, f.size() - 1, 2):
		o.append(Vector2(f[i], f[i + 1]))
	return o
