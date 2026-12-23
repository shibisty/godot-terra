extends "res://tests/terra/framework/test_case.gd"
## TS2: выбор узлов CDLOD — C++ = GDScript; узлы не перекрываются и покрывают круг видимости; соседние узлы
## отличаются не больше чем на уровень, и на общей кромке тонкий узел полностью сморфирован (m = 1), а грубый —
## нет (m = 0): вершины совпадают — трещин нет. Отсечение по пирамиде видимости убирает узлы позади.


func after_each() -> void:
	TerraNative.force_gdscript = false


func _morph(nd: Array, x: float, z: float, cx: float, cz: float, ch: float) -> float:
	var d := sqrt(Vector2(x - cx, z - cz).length_squared() + ch * ch)
	return clampf((d - nd[4]) / maxf(nd[5] - nd[4], 1e-3), 0.0, 1.0)


func _nodes_from_buffer(b: PackedFloat32Array) -> Array:
	var out := []
	for i in b.size() / 16:
		var o := i * 16
		out.append([snappedf(b[o + 3], 0.01), snappedf(b[o + 11], 0.01), b[o], int(b[o + 12]), int(b[o + 15])])
	out.sort()
	return out


func test_native_matches_gdscript() -> void:
	if not TerraNative.has_native():
		skip("terracore not loaded")
		return
	var c := TerraCDLOD.new()
	for cam in [[40000.0, -25000.0, 300.0], [-123.4, 77.7, 2.0], [1.0e6, 2.0e5, 9000.0]]:
		var a := c.select_buffer(cam[0], cam[1], cam[2], [], cam[0], cam[1], -1e4, 1e4)
		TerraNative.force_gdscript = true
		var b := c.select_buffer(cam[0], cam[1], cam[2], [], cam[0], cam[1], -1e4, 1e4)
		TerraNative.force_gdscript = false
		assert_eq(a.size(), b.size(), "same node count at %s" % str(cam))
		assert_eq(_nodes_from_buffer(a), _nodes_from_buffer(b), "same nodes")


func test_cover_without_overlap_and_no_cracks() -> void:
	var c := TerraCDLOD.new()
	c.max_level = 9
	var cx := 1234.5
	var cz := -987.6
	for ch in [1.7, 150.0]:
		var nodes := c.select(cx, cz, ch)
		assert_gt(nodes.size(), 20)
		# покрытие: точки на разных расстояниях попадают ровно в один узел
		var rng := RandomNumberGenerator.new()
		rng.seed = 3
		var bad := 0
		for k in 2000:
			var r := rng.randf_range(0.0, c.range_of(9) * 0.9)
			var a := rng.randf_range(0.0, TAU)
			var x := cx + cos(a) * r
			var z := cz + sin(a) * r
			var cnt := 0
			for nd in nodes:
				if x >= nd[0] and x < nd[0] + nd[2] and z >= nd[1] and z < nd[1] + nd[2]:
					cnt += 1
			if cnt != 1:
				bad += 1
		assert_eq(bad, 0, "every point covered exactly once (cam_h %s)" % ch)
		# кромки: соседи различаются ≤ 1 уровнем, тонкий m = 1, грубый m = 0 — вершины совпадают
		var lvl_bad := 0
		var crack := 0
		var by_cell := {}
		for nd in nodes:
			by_cell[Vector3(nd[0], nd[1], nd[2])] = nd
		for a in nodes:
			for b in nodes:
				if b[2] <= a[2]:
					continue
				# a тоньше b; общая вертикальная/горизонтальная кромка?
				var touch_x: bool = is_equal_approx(a[0] + a[2], b[0]) or is_equal_approx(b[0] + b[2], a[0])
				var touch_z: bool = is_equal_approx(a[1] + a[2], b[1]) or is_equal_approx(b[1] + b[2], a[1])
				var over_z: bool = a[1] < b[1] + b[2] and b[1] < a[1] + a[2]
				var over_x: bool = a[0] < b[0] + b[2] and b[0] < a[0] + a[2]
				if not ((touch_x and over_z) or (touch_z and over_x)):
					continue
				if absi(int(b[3]) - int(a[3])) > 1:
					lvl_bad += 1
					continue
				if int(b[3]) == int(a[3]):
					continue
				var cell: float = a[2] / float(a[6])
				for t in int(a[6]) + 1:
					var x: float
					var z: float
					if touch_x and over_z:
						x = a[0] + a[2] if is_equal_approx(a[0] + a[2], b[0]) else a[0]
						z = a[1] + t * cell
					else:
						z = a[1] + a[2] if is_equal_approx(a[1] + a[2], b[1]) else a[1]
						x = a[0] + t * cell
					if _morph(a, x, z, cx, cz, ch) < 0.999 or _morph(b, x, z, cx, cz, ch) > 0.001:
						crack += 1
		assert_eq(lvl_bad, 0, "neighbours differ by at most one level")
		assert_eq(crack, 0, "edge vertices match (no cracks), cam_h %s" % ch)


func test_frustum_culls_behind() -> void:
	var cam := Camera3D.new()
	add_child(cam)
	cam.far = 200000.0
	cam.position = Vector3(0, 500, 0)
	cam.rotation_degrees = Vector3(-10, 0, 0)        # смотрит на −z
	await frames(1)
	var c := TerraCDLOD.new()
	var all := c.select(0.0, 0.0, 500.0).size()
	var vis := c.select(0.0, 0.0, 500.0, cam.get_frustum(), 0.0, 0.0, -2000.0, 4000.0)
	assert_lt(vis.size(), all * 0.75, "a good part is culled")
	var behind := 0
	for nd in vis:
		if nd[1] > 5000.0:                            # далеко позади камеры (+z)
			behind += 1
	assert_eq(behind, 0, "nothing far behind the camera")
	cam.queue_free()
