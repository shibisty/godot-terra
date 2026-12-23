extends "res://tests/terra/framework/test_case.gd"
## V2: горы по стоку на видеокарте (TerraGpuStreamPower, shaders/terra_stream_power.glsl — шейдер Schott et al. 2023):
## на купле с шумом в области пера вырастает сеть долин (водосбор копится по шагам), вне контура рельеф не меняется,
## отмена побитово. Без видеокарты (--headless) — пропуск.

const N := 257


func before_each() -> void:
	if not TerraGpuStreamPower.available():
		skip("no RenderingDevice (headless)")


func _dome_world(cell := 4.0) -> TerraWorld:
	var w := TerraWorld.create_memory({"spacing": cell, "levels": 3})
	var nz := FastNoiseLite.new()
	nz.seed = 3
	nz.frequency = 0.02
	for tz: int in [-1, 0]:
		for tx: int in [-1, 0]:
			var t := w.editable_tile(0, tx, tz)
			var hh := PackedFloat32Array()
			hh.resize(N * N)
			for j in N:
				for i in N:
					var x: float = (tx * (N - 1) + i) * cell
					var z: float = (tz * (N - 1) + j) * cell
					hh[j * N + i] = maxf(0.0, 200.0 - Vector2(x, z).length() * 0.5) + 20.0 * nz.get_noise_2d(x / cell, z / cell)
			t.heights = hh
			w.mark_dirty(t)
	return w


func test_valleys_in_area_and_undo() -> void:
	if _res["skip"] != "":
		return
	var w := _dome_world()
	var before := {}
	for k in w.cached_keys():
		before[k] = w.cached_by_key(k).heights.duplicate()
	var poly := PackedVector2Array([Vector2(-240, -240), Vector2(240, -240), Vector2(240, 240), Vector2(-240, 240)])
	var rect := TerraAreaOps.poly_rect(poly).grow(40.0)
	var reg := TerraAreaOps.region_of(w, 0, rect)
	var mk := TerraAreaOps.mask_of(poly, 16.0, reg)
	var g := TerraGpuStreamPower.new(w, 0, rect, mk)
	assert_true(g.ok(), "gpu window")
	var t0 := Time.get_ticks_msec()
	g.step(400)
	var ms := Time.get_ticks_msec() - t0
	var stream := g._k.read(1).to_float32_array()
	var area0 := stream[0]
	var smax := 0.0
	for v in stream:
		smax = maxf(smax, v)
	g.apply()
	var h := g.heights()
	var hv: PackedFloat32Array = g.ctx["hv"]
	var inside := 0.0
	var outside := 0.0
	for k in h.size():
		if mk[k] > 0.0:
			inside = maxf(inside, absf(h[k] - hv[k]))
		else:
			outside = maxf(outside, absf(h[k] - hv[k]))
	print("    stream power: %d×%d cells, 400 steps %d ms; drainage max %.0f × cell; inside max %.2f m, outside max %.6f m" % [
		g.ctx["w"], g.ctx["h"], ms, smax / area0, inside, outside])
	assert_gt(smax / area0, 50.0, "drainage accumulates along valleys")
	assert_gt(inside, 1.0, "relief changed inside the area")
	assert_lt(outside, 1e-6, "outside the area unchanged")
	TerraBrush.apply_snapshot(w, g.snap["before"])
	var same := true
	for k in before:
		same = same and w.cached_by_key(k).heights == before[k]
	assert_true(same, "undo restores the tiles exactly")
	g.free_gpu()
