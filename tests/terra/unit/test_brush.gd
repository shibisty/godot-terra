extends "res://tests/terra/framework/test_case.gd"
## TS3: кисти — поднять / сгладить / выровнять / шум / штамп / задать; края соседних тайлов совпадают;
## предки пересчитаны (децимация); отмена мазка восстанавливает тайлы и предков побитово; тайл из грубого
## предка (мир только с DEM); луч до рельефа; большая кисть (16 км²) — время отпечатка; GPU-копия после правки.

const N := 257


func before_each() -> void:
	if not TerraBrush.available():
		skip("terracore not loaded")


func _flat(h := 10.0, levels := 4) -> TerraWorld:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": levels})
	for z in range(-1, 2):
		for x in range(-1, 2):
			w.mark_dirty(TerraTile.create(0, Vector2i(x, z), N, h))
	w.build_pyramid(0)
	return w


func test_raise_radius_and_seams() -> void:
	if _res["skip"] != "":
		return
	var w := _flat()
	var b := TerraBrush.new(w)
	b.op = TerraBrush.Op.RAISE
	b.radius = 30.0
	b.strength = 6.0
	b.hardness = 0.0
	b.dab(256.0, 256.0, 0.5)                   # угол 4 тайлов
	assert_near(w.height_at(256.0, 256.0), 13.0, 1e-3, "centre +strength·dt")
	assert_near(w.height_at(256.0 + 31.0, 256.0), 10.0, 1e-6, "outside radius untouched")
	assert_near(w.height_at(256.0 - 10.0, 256.0), w.height_at(256.0 + 10.0, 256.0), 1e-4, "symmetric")
	# общий край тайлов (0,0) и (1,0): x = 256 — одинаково в обоих
	var a := w.cached(0, 0, 0)
	var c := w.cached(0, 1, 0)
	var same := true
	for j in N:
		if a.heights[j * N + N - 1] != c.heights[j * N]:
			same = false
	assert_true(same, "shared edge identical after the dab")
	assert_true(a.dirty and c.dirty)


func test_smooth_flatten_noise_set_stamp() -> void:
	if _res["skip"] != "":
		return
	# шероховатый участок: случайные высоты ±1 м вокруг 50 м
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 3})
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for z in range(0, 2):
		for x in range(0, 2):
			var t := TerraTile.create(0, Vector2i(x, z), N, 50.0)
			for i in N * N:
				t.heights[i] = 50.0 + rng.randf_range(-1.0, 1.0)
			w.mark_dirty(t)
	# общие края одинаковые (как у настоящих данных)
	for z in range(0, 2):
		for x in range(0, 2):
			var t := w.cached(0, x, z)
			var r := w.cached(0, x + 1, z)
			if r:
				for j in N:
					r.heights[j * N] = t.heights[j * N + N - 1]
			var d := w.cached(0, x, z + 1)
			if d:
				for i in N:
					d.heights[i] = t.heights[(N - 1) * N + i]
	var b := TerraBrush.new(w)
	b.radius = 40.0
	b.hardness = 0.3
	var rough := func() -> float:
		var s := 0.0
		for i in range(-20, 21):
			var h0 := w.height_at(100.0 + i, 100.0, 0, 0, true)
			var hl := w.height_at(99.0 + i, 100.0, 0, 0, true)
			var hr := w.height_at(101.0 + i, 100.0, 0, 0, true)
			s += absf(hl + hr - 2.0 * h0)
		return s
	var r0: float = rough.call()
	b.op = TerraBrush.Op.SMOOTH
	b.strength = 1.0
	for k in 10:
		b.dab(100.0, 100.0, 0.016)
	assert_lt(rough.call(), r0 * 0.5, "smooth reduces curvature")
	b.op = TerraBrush.Op.FLATTEN
	b.target = 55.0
	b.strength = 0.5
	for k in 20:
		b.dab(100.0, 100.0, 0.016)
	assert_near(w.height_at(100.0, 100.0), 55.0, 0.01, "flatten converges")
	b.op = TerraBrush.Op.NOISE
	b.strength = 50.0
	var before := w.height_at(110.0, 95.0)
	b.dab(100.0, 100.0, 0.1)
	assert_ne(snappedf(w.height_at(110.0, 95.0), 0.001), snappedf(before, 0.001), "noise changes inside")
	b.op = TerraBrush.Op.SET
	b.target = -3.0
	b.dab(400.0, 400.0, 0.0)
	assert_near(w.height_at(400.0, 400.0), -3.0, 1e-6, "set")
	# штамп «не ниже цели + штамп»: пирамида 0..1 высотой 30 над целью 10
	var img := Image.create(64, 64, false, Image.FORMAT_L8)
	for y in 64:
		for x in 64:
			img.set_pixel(x, y, Color.from_hsv(0, 0, 1.0 - maxf(absf(x - 31.5), absf(y - 31.5)) / 32.0))
	b.set_stamp_image(img)
	b.op = TerraBrush.Op.STAMP
	b.stamp_mode = 1
	b.target = -3.0
	b.stamp_height = 30.0
	b.hardness = 0.99
	b.radius = 50.0
	b.dab(400.0, 400.0, 0.0)
	assert_gt(w.height_at(400.0, 400.0), 20.0, "stamp peak")


func test_undo_bit_exact_and_pyramid() -> void:
	if _res["skip"] != "":
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 5, "generator": {"seed": 9}})
	# всё, что тронет мазок, загрузить заранее и запомнить
	for lv in w.levels:
		for z in range(-1, 2):
			for x in range(-1, 2):
				w.get_tile(lv, x, z)
	var orig := {}
	for k in w.cached_keys():
		orig[k] = w.cached_by_key(k).heights.duplicate()
	var b := TerraBrush.new(w)
	b.op = TerraBrush.Op.RAISE
	b.radius = 60.0
	b.strength = 20.0
	b.begin_stroke(0.0, 0.0)
	for i in 12:
		b.stroke_to(i * 15.0, i * 7.0, 0.05)
		b.dab(i * 15.0, i * 7.0, 0.05)
	var snap := b.end_stroke()
	assert_gt((snap["before"] as Dictionary).size(), 1, "several tiles touched")
	# пирамида: отсчёт уровня 1 = отсчёт уровня 0 через один
	var t0 := w.cached(0, 0, 0)
	var t1 := w.cached(1, 0, 0)
	assert_eq(t1.heights[10 * N + 20], t0.heights[20 * N + 40], "parent = decimated child")
	var raised := w.height_at(30.0, 14.0)
	TerraBrush.apply_snapshot(w, snap["before"])
	var diff := 0
	for k in orig:
		var t := w.cached_by_key(k)
		if t.heights.to_byte_array() != (orig[k] as PackedFloat32Array).to_byte_array():
			diff += 1
	assert_eq(diff, 0, "undo restores every tile and parent bit-exactly")
	TerraBrush.apply_snapshot(w, snap["after"])
	assert_near(w.height_at(30.0, 14.0), raised, 1e-6, "redo")


func test_edit_coarse_only_world() -> void:
	if _res["skip"] != "":
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 6})
	var t := TerraTile.create(3, Vector2i(0, 0), N, 0.0)
	for j in N:
		for i in N:
			t.heights[j * N + i] = 100.0 + i * 0.25
	w.mark_dirty(t)
	var b := TerraBrush.new(w)
	b.op = TerraBrush.Op.RAISE
	b.radius = 10.0
	b.strength = 10.0
	b.dab(500.0, 500.0, 1.0)
	var fine := w.cached(0, 1, 1)
	assert_not_null(fine, "level-0 tile created from the coarse ancestor")
	assert_near(w.height_at(511.0, 500.0, 0, 0), 100.0 + 511.0 / 8.0 * 0.25, 0.01, "ancestor values outside the brush")
	assert_gt(w.height_at(500.0, 500.0, 0, 0), 100.0 + 500.0 / 8.0 * 0.25 + 9.0, "raised")
	assert_gt(w.height_at(500.0, 500.0, 3, 3), 100.0 + 500.0 / 8.0 * 0.25 + 5.0, "coarse level updated too")


func test_raycast() -> void:
	if _res["skip"] != "":
		return
	var w := _flat(25.0)
	var hit := w.raycast(10.0, 500.0, 20.0, Vector3(0.3, -1.0, 0.2).normalized())
	if not assert_eq(hit.size(), 3, "hit"):
		return
	assert_near(hit[1], 25.0, 0.05)
	var s := (500.0 - 25.0) / 1.0
	assert_near(hit[0], 10.0 + 0.3 * s, 0.2)
	assert_eq(w.raycast(0.0, 500.0, 0.0, Vector3.UP).size(), 0, "miss upwards")


func test_big_brush_time() -> void:
	if _res["skip"] != "":
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 12, "generator": {"seed": 1}})
	var b := TerraBrush.new(w)
	b.op = TerraBrush.Op.RAISE
	b.radius = 2000.0              # круг 4 км — 12.6 км², квадрат 16 км² тайлов
	b.strength = 10.0
	b.dab(0.0, 0.0, 0.1)           # первый — с генерацией тайлов (холодный)
	var cold := b.last_dab_us / 1000.0
	var tiles := b.last_dab_tiles
	b.dab(30.0, 0.0, 0.1)
	var warm := b.last_dab_us / 1000.0
	b.op = TerraBrush.Op.SMOOTH
	b.strength = 0.5
	b.dab(60.0, 0.0, 0.1)
	var sm := b.last_dab_us / 1000.0
	b.op = TerraBrush.Op.RAISE
	b.radius = 200.0
	b.dab(500.0, 300.0, 0.1)
	b.dab(520.0, 300.0, 0.1)
	var mid := b.last_dab_us / 1000.0
	print("    radius 2 km: %d tiles, first dab (with generation) %.0f ms, raise %.0f ms, smooth %.0f ms; radius 200 m: %.1f ms" % [
		tiles, cold, warm, sm, mid])
	assert_gt(tiles, 60)
	assert_lt(warm, 400.0, "warm dab on 16 km² (2 cores of the test server)")
	assert_lt(mid, 40.0, "ordinary brush (r = 200 m) is instant")


func test_gpu_after_edit() -> void:
	if _res["skip"] != "":
		return
	var w := _flat(10.0)
	var g := TerraGpuHeights.new(w, true)
	g.max_blits_per_frame = 100
	g.max_layers_per_frame = 100
	w.tile_changed.connect(func(t): g.invalidate(t.key()))
	g.update(128.0, 128.0)
	var b := TerraBrush.new(w)
	b.radius = 20.0
	b.strength = 10.0
	b.dab(128.0, 128.0, 1.0)
	g.update(128.0, 128.0)
	var u := g.uniforms(0.0, 0.0)
	assert_near(g.sample_like_shader(u, 128.0, 128.0, 0), w.height_at(128.0, 128.0), 1e-3, "GPU copy updated")
	assert_near(g.sample_like_shader(u, 128.0, 128.0, 2), w.height_at(128.0, 128.0, 2), 1e-3, "coarse layer updated")


func test_terrain_node() -> void:
	if _res["skip"] != "":
		return
	var root := Node3D.new()
	add_child(root)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.position = Vector3(0, 300, 0)
	cam.make_current()
	var t := TerraTerrain.new()
	t.world_path = tmp_path("terrain_node_world")
	root.add_child(t)
	for i in 300:
		await frames(1)
		if t.streamer.owned_count() > 20 and t.streamer.coverage(0) >= 1.0 and t.renderer.node_count > 0:
			break
	assert_not_null(t.world)
	assert_not_null(t.renderer)
	assert_gt(t.renderer.node_count, 5)
	var hit = t.raycast_local(cam.position, Vector3.DOWN)
	assert_not_null(hit, "raycast_local hits")
	assert_false(t.is_dirty())
	var b := TerraBrush.new(t.world)
	b.dab(0.0, 0.0, 1.0)
	assert_true(t.is_dirty())
	assert_eq(t.save(), OK)
	assert_false(t.is_dirty())
	assert_true(TerraWorld.open(t.world_path).store.has_tile(0, 0, 0), "edited tile saved")
	root.queue_free()
	await frames(2)


## Эрозия кистью отзывчива: малая кисть тоже режет русла, крупная считается на ограниченной сетке (быстро).
func test_erode_brush_responsive() -> void:
	if _res["skip"] != "" or TerraBrush._erosion_job() == null:
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 4})
	for tz in range(-1, 2):
		for tx in range(-1, 2):
			var t := TerraTile.create(0, Vector2i(tx, tz), N, 0.0)
			var h := t.heights
			for j in N:
				for i in N:
					var x := tx * 256 + i
					var z := tz * 256 + j
					h[j * N + i] = 0.25 * x + 6.0 * sin(x * 0.05) * cos(z * 0.043) + 2.0 * sin(z * 0.11 + x * 0.07)
			t.heights = h
			w.mark_dirty(t)
	w.build_pyramid(0)
	var b := TerraBrush.new(w)
	b.op = TerraBrush.Op.ERODE
	b.radius = 8.0
	b.strength = 1.0
	b.begin_stroke(128.0, 128.0)
	b.dab(128.0, 128.0, 0.1)
	b.end_stroke()
	assert_gt(b.last_erode_delta, 0.05, "small brush carves (%.3f m)" % b.last_erode_delta)
	b.radius = 90.0
	b.begin_stroke(128.0, 128.0)
	var t0 := Time.get_ticks_usec()
	b.dab(128.0, 128.0, 0.1)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	var snap := b.end_stroke()
	assert_lt(ms, 250.0, "large brush is fast (%.0f ms)" % ms)
	assert_gt(b.last_erode_delta, 0.1, "large brush carves")
	TerraBrush.apply_snapshot(w, snap["before"])
	var ok := true
	for k in snap["before"]:
		var tl := w.cached_by_key(k)
		if tl != null and tl.heights != (snap["before"][k]["h"] as PackedFloat32Array):
			ok = false
	assert_true(ok, "undo restores")
