extends "res://tests/terra/framework/test_case.gd"
## TS5: поля признаков — набор и размеры, плоскость (уклон/экспозиция), края соседних блоков совпадают,
## озеро больше запаса блока не обрезается (иерархия впадин), правка сбрасывает поля, фоновый расчёт и инспектор,
## раскраска на GPU = CPU-поле, время блока.

const N := 257


func before_each() -> void:
	if not TerraNative.has_native():
		skip("terracore not loaded")


func _plane_world() -> TerraWorld:
	# плоскость поднимается на север (−z) 10 %
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 4})
	for z in range(-2, 3):
		for x in range(-2, 3):
			var t := TerraTile.create(0, Vector2i(x, z), N, 0.0)
			for j in N:
				for i in N:
					t.heights[j * N + i] = 100.0 - 0.1 * float(z * 256 + j)
			w.mark_dirty(t)
	w.build_pyramid(0)
	return w


func test_plane() -> void:
	if _res["skip"] != "":
		return
	var w := _plane_world()
	var f := TerraFields.new(w)
	var fl: Array = f.compute_now(0, 0, 0)
	assert_eq(fl.size(), TerraFields.F_COUNT)
	assert_eq((fl[0] as PackedFloat32Array).size(), N * N)
	assert_near(f.sample(0, 0, 100.0, 100.0), rad_to_deg(atan(0.1)), 1e-3, "slope")
	assert_near(f.sample(1, 0, 100.0, 100.0), 180.0, 1e-3, "aspect: downhill to the south")
	assert_near(f.sample(2, 0, 100.0, 100.0), 0.0, 1e-5, "no curvature")
	assert_near(f.sample(7, 0, 100.0, 100.0), 0.0, 1e-6, "no depression")
	# южный склон (на юг) теплее при той же высоте, чем ровное место? — инсоляция выше ровного
	assert_gt(f.sample(9, 0, 100.0, 100.0), 0.0)
	f.stop()


func test_block_edges_match() -> void:
	if _res["skip"] != "":
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 5, "generator": {"seed": 7, "mountain_amp": 400.0}})
	var f := TerraFields.new(w)
	var a: Array = f.compute_now(1, 2, 0)      # блок x 0..2
	var b: Array = f.compute_now(1, 3, 0)      # блок x 3..5
	var worst := {}
	var mean_flow := 0.0
	for fi in [0, 1, 2, 5, 6, 7, 9, 10]:
		var mx := 0.0
		for j in N:
			var va: float = a[fi][j * N + N - 1]
			var vb: float = b[fi][j * N]
			if fi == 5:
				va = log(maxf(va, 1e-3))
				vb = log(maxf(vb, 1e-3))
				mean_flow += absf(va - vb) / N
			mx = maxf(mx, absf(va - vb))
		worst[TerraFields.NAMES[fi]] = snappedf(mx, 0.001)
	print("    max |Δ| on the block edge: %s; mean |Δ ln flow| %.3f" % [str(worst), mean_flow])
	for k in ["slope", "aspect", "curv", "insolation", "temperature"]:
		assert_lt(worst[k], 0.01, "%s continuous across blocks" % k)
	assert_lt(worst["depression"], 0.05, "depression continuous across blocks (floor is interpolated)")
	# сток зависит от водосбора за краем области — на краю блока заметные расхождения (известное ограничение:
	# запас 1 тайл; сочетание с грубым уровнем — TS6a)
	assert_lt(mean_flow, 0.5, "ln(flow) on the block edge differs by < 0.5 on average")
	f.stop()


func test_lake_bigger_than_margin() -> void:
	if _res["skip"] != "":
		return
	# чаша радиусом 1.2 км с центром (1536, 1536) — на границе блоков уровня 0 (768 м), но внутри области
	# одного блока уровня 2 (тайлы 0..2 + запас: −1024..4096 м); блок уровня 0 с запасом видит лишь 1.28 км
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 5})
	for z in range(0, 12):
		for x in range(0, 12):
			var t := TerraTile.create(0, Vector2i(x, z), N, 0.0)
			for j in N:
				for i in N:
					var px := float(x * 256 + i) - 1536.0
					var pz := float(z * 256 + j) - 1536.0
					var r := sqrt(px * px + pz * pz)
					t.heights[j * N + i] = 100.0 + (-50.0 * (1.0 - r / 1200.0) if r < 1200.0 else 0.0)
			w.mark_dirty(t)
	w.build_pyramid(0)
	var f := TerraFields.new(w)
	f.set_params({"water_level": -1000.0})
	# блоки уровня 0: x 768..1535 и 1536..2303 — точка у их общего края, внутри чаши
	var d_in := f.sample(7, 0, 1536.0, 1836.0, true)
	var d_left := f.sample(7, 0, 1535.5, 1836.0, true)
	var d_far := f.sample(7, 0, 1536.0 + 900.0, 1536.0, true)
	print("    depression: at the block edge %.2f / %.2f, 900 m from the centre %.2f" % [d_in, d_left, d_far])
	assert_gt(d_in, 30.0, "deep inside the bowl")
	assert_near(d_in, d_left, 0.5, "same water on both sides of the block edge")
	assert_gt(d_far, 5.0, "lake reaches far beyond one block's margin")
	assert_near(f.sample(11, 0, 1536.0, 1836.0), 100.0, 0.5, "lake level = rim height")
	f.stop()


func test_edit_invalidates_and_async() -> void:
	if _res["skip"] != "":
		return
	var w := _plane_world()
	var f := TerraFields.new(w)
	f.compute_now(0, 0, 0)
	assert_not_null(f.get_fields(0, 0, 0))
	var b := TerraBrush.new(w)
	b.op = TerraBrush.Op.RAISE
	b.radius = 20.0
	b.strength = 30.0
	b.dab(128.0, 128.0, 1.0)
	assert_null(f.get_fields(0, 0, 0), "edit drops fields of the tile")
	assert_null(f.get_fields(0, 1, 1), "and of neighbours within the margin")
	# фоновый расчёт: инспектор сначала NaN, после готовности — значения
	var v := f.inspect(0, 128.0, 128.0)
	assert_true(is_nan(v["slope"]), "not ready yet")
	var got := []
	f.fields_ready.connect(func(keys): got.append_array(keys))
	for i in 600:
		await frames(1)
		f.poll()
		if not got.is_empty():
			break
	assert_false(got.is_empty(), "fields_ready came")
	assert_gt(f.sample(0, 0, 140.0, 128.0), 5.62, "slope of the new bump > plane slope")
	f.stop()


func test_overlay_on_gpu() -> void:
	if _res["skip"] != "":
		return
	var w := _plane_world()
	var f := TerraFields.new(w)
	for z in range(-1, 2):
		for x in range(-1, 2):
			f.compute_now(0, x, z)
	var ov := TerraGpuHeights.new(w, true)
	ov.max_blits_per_frame = 100
	ov.max_layers_per_frame = 100
	ov.source = func(t: TerraTile) -> PackedFloat32Array:
		if t.level != 0:
			return PackedFloat32Array()
		var fl = f.get_fields(0, t.coord.x, t.coord.y)
		return fl[0] if fl != null else PackedFloat32Array()
	ov.update(10.0, 10.0)
	assert_eq(ov.valid_mask(0), 511)
	var u := ov.uniforms(0.0, 0.0)
	assert_near(ov.sample_like_shader(u, 50.0, -70.0, 0), f.sample(0, 0, 50.0, -70.0), 1e-3, "overlay = field")
	f.stop()


func test_block_time() -> void:
	if _res["skip"] != "":
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 6, "generator": {"seed": 3}})
	# тайлы заранее (время генерации не считаем)
	for lv in [1, 3]:
		for z in range(-3, 6):
			for x in range(-3, 6):
				w.get_tile(lv, x, z)
	var f := TerraFields.new(w)
	f.compute_now(1, 0, 0)
	print("    block 3×3 tiles (+ margin, region 1281²) at level 1 with the level-3 floor: %.0f ms" % f.last_block_ms)
	assert_lt(f.last_block_ms, 12000.0, "two regions (level 1 and its level-3 floor) on the 2-core test server")
	f.stop()


## 13.11: кэш полей вытесняет давно не спрошенные тайлы сверх max_tiles (рос без предела: 3.2 МБ на тайл, +30–90 тайлов
## на каждое новое место); свежие — остаются, даже сверх предела.
func test_cache_trim() -> void:
	var f := TerraFields.new()
	f.max_tiles = 10
	f.idle_ms = 1000
	var now := Time.get_ticks_msec()
	for i in 30:
		var k := TerraWorld.make_key(0, i, 0)
		f._cache[k] = [PackedFloat32Array([1.0])]
		f._touch[k] = now - 60000 + i          # старые; последние — свежее
	for i in 5:
		f._touch[TerraWorld.make_key(0, 25 + i, 0)] = now        # 5 спрошены только что
	f.trim(false)
	assert_eq(f._cache.size(), 10, "вытеснены старые сверх предела")
	for i in 5:
		assert_true(f._cache.has(TerraWorld.make_key(0, 25 + i, 0)), "свежие — на месте")
	assert_eq(f.evicted, 20)
	f.max_tiles = 2
	f._trim_t = 0
	f.trim(false)
	assert_eq(f._cache.size(), 5, "свежие сверх предела не вытесняются")
	assert_not_null(f.get_fields(0, 27, 0))
