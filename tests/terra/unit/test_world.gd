extends "res://tests/terra/framework/test_case.gd"
## TS1: мир — ключи, координаты тайлов, высота в точке (билинейно, через границы тайлов, разреженность:
## самый подробный уровень), пирамида (точная децимация, слияние с грубым импортом), сохранение/открытие,
## импорт Image / raw R16 / R32, экспорт R32 / R16 / EXR.

const N := 257


func test_keys() -> void:
	for c in [[0, 0, 0], [5, -1, -1], [23, 123456, -98765], [11, -(1 << 28), (1 << 28) - 1], [3, 7, 0]]:
		var k := TerraWorld.make_key(c[0], c[1], c[2])
		assert_eq([TerraWorld.key_level(k), TerraWorld.key_x(k), TerraWorld.key_z(k)], c)
	assert_ne(TerraWorld.make_key(0, 1, 0), TerraWorld.make_key(0, 0, 1))
	assert_ne(TerraWorld.make_key(1, 0, 0), TerraWorld.make_key(0, 0, 0))


func test_tile_coords() -> void:
	var w := TerraWorld.create_memory({"spacing": 2.0, "levels": 8})
	assert_near(w.tile_size(0), 512.0)
	assert_near(w.tile_size(3), 4096.0)
	assert_eq(w.tile_coord(0, -0.001, 0.0), Vector2i(-1, 0))
	assert_eq(w.tile_coord(0, 511.999, 512.0), Vector2i(0, 1))
	assert_eq(w.tile_coord(2, 150000.0, -150000.0), Vector2i(73, -74))
	assert_near(w.tile_origin_x(2, -3), -6144.0)


func test_height_continuous_across_tiles() -> void:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 6, "generator": {"seed": 3}})
	# точно в отсчётах — значение генератора; между отсчётами — без скачков через границу тайла
	for x in [-256.0, 0.0, 255.0, 256.0, 1000.0]:
		var h := w.height_at(x, 100.0, 0, 0, true)
		assert_near(h, w.generator.height(x, 100.0), 0.05, "sample at x=%s" % x)
	var prev := w.height_at(255.9, 37.3, 0, 0, true)
	var nxt := w.height_at(256.1, 37.3, 0, 0, true)
	assert_lt(absf(prev - nxt), 2.0, "no jump across the tile border")
	# далеко от нуля (200 км) — float64 мира, тот же отсчёт
	var far := 200000.0
	assert_near(w.height_at(far, -far, 0, 0, true), w.generator.height(far, -far), 0.05, "200 km")


func test_sparse_finest_level() -> void:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 6})
	# грубый уровень 3 (шаг 8 м) — ровно 100 м; подробный уровень 0 на одном тайле — 120 м
	var coarse := TerraTile.create(3, Vector2i(0, 0), N, 100.0)
	w.mark_dirty(coarse)
	var fine := TerraTile.create(0, Vector2i(1, 1), N, 120.0)
	w.mark_dirty(fine)
	assert_near(w.height_at(300.0, 300.0), 120.0, 1e-4, "inside the fine tile")
	assert_eq(w.finest_level_at(300.0, 300.0), 0)
	assert_near(w.height_at(1000.0, 50.0), 100.0, 1e-4, "outside - coarse")
	assert_eq(w.finest_level_at(1000.0, 50.0), 3)
	assert_true(is_nan(w.height_at(-5.0, 10.0)), "no data")
	assert_eq(w.finest_level_at(-5.0, 10.0), -1)


func test_pyramid_exact_and_merge() -> void:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 6})
	var g := TerraGenerator.from_dict({"seed": 9})
	for c in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1), Vector2i(2, 0)]:
		var t := TerraTile.create(0, c, N)
		t.heights = g.heights(c.x * 256, c.y * 256, N, 1.0)
		w.mark_dirty(t)
	# грубый «импорт» на уровне 1 под всем — 5 м, его должно остаться там, где детей нет
	var base := TerraTile.create(1, Vector2i(1, 0), N, 5.0)
	w.mark_dirty(base)
	var cnt := w.build_pyramid(0, [], 3)
	assert_gt(cnt, 2)
	var p := w.cached(1, 0, 0)
	if not assert_not_null(p):
		return
	# отсчёт родителя = отсчёт ребёнка (децимация)
	assert_eq(p.heights[10 * N + 20], w.cached(0, 0, 0).heights[20 * N + 40])
	assert_eq(p.heights[200 * N + 150], w.cached(0, 1, 1).heights[(200 - 128) * 2 * N + (150 - 128) * 2])
	# уровень 1 тайл (1,0): дети (2,0) есть, (3,0) нет — там прежние 5 м
	var q := w.cached(1, 1, 0)
	assert_eq(q.heights[10 * N + 10], w.cached(0, 2, 0).heights[20 * N + 20])
	assert_near(q.heights[10 * N + 200], 5.0, 1e-6, "coarse data kept where no children")
	# уровень 2 есть и согласован
	var r := w.cached(2, 0, 0)
	assert_eq(r.heights[3 * N + 5], w.cached(0, 0, 0).heights[12 * N + 20])


func test_save_open_roundtrip() -> void:
	var dir := tmp_path("world_rt")
	var w := TerraWorld.create(dir, {"name": "rt", "spacing": 0.5, "levels": 7, "quantum": 0.002,
		"generator": {"seed": 4, "mountain_amp": 900.0}, "meta": {"crs": "EPSG:32636"}})
	var t := TerraTile.create(0, Vector2i(-3, 2), N, 42.0)
	t.heights[5] = NAN
	w.mark_dirty(t)
	var gen_tile := w.get_tile(0, 10, 10)        # от генератора, не изменён — не сохраняется
	assert_true(gen_tile.generated)
	assert_eq(w.save(), OK)
	var w2 := TerraWorld.open(dir)
	if not assert_not_null(w2):
		return
	assert_eq(w2.name, "rt")
	assert_near(w2.spacing, 0.5)
	assert_eq(w2.levels, 7)
	assert_near(w2.generator.params["mountain_amp"], 900.0)
	assert_eq(w2.meta.get("crs"), "EPSG:32636")
	assert_true(w2.store.has_tile(0, -3, 2))
	assert_false(w2.store.has_tile(0, 10, 10), "generated tile not saved")
	var u := w2.get_tile(0, -3, 2)
	assert_near(u.heights[6], 42.0, 0.001)
	assert_true(is_nan(u.heights[5]))
	assert_null(TerraWorld.open(tmp_path("nope")))


func test_import_export() -> void:
	var dir := tmp_path("world_io")
	var w := TerraWorld.create(dir, {"spacing": 1.0, "levels": 8})
	# источник 600×400, начало в отсчёте (-300, 100) уровня 2
	var W := 600
	var H := 400
	var src := PackedFloat32Array()
	src.resize(W * H)
	for j in H:
		for i in W:
			src[j * W + i] = 10.0 + i * 0.5 + j * 0.25
	var img := Image.create_from_data(W, H, false, Image.FORMAT_RF, src.to_byte_array())
	var res := TerraIO.import_image(w, img, 2, -300, 100, 2.0, 1.0)
	assert_false(res.has("error"), str(res))
	assert_gt(res["tiles"], 3)
	assert_eq(w.cached_count(), 0, "bands saved and evicted")
	var back := TerraIO.read_region(w, 2, -300, 100, W, H)
	var worst := 0.0
	for k in [0, 1, W - 1, W * H / 2 + 17, W * H - 1]:
		worst = maxf(worst, absf(back[k] - (src[k] * 2.0 + 1.0)))
	assert_lt(worst, 0.002, "import h = v*scale + offset")
	# в точке мира
	var x := (-300 + 7) * 4.0
	var z := (100 + 9) * 4.0
	assert_near(w.height_at(x, z, 2, 2, true), (10.0 + 7 * 0.5 + 9 * 0.25) * 2.0 + 1.0, 0.002)
	# вне источника — пусто
	assert_true(is_nan(TerraIO.read_region(w, 2, -301, 100, 1, 1)[0]))
	# raw R32 и R16 экспорт → импорт в другой мир
	var r32 := tmp_path("io.r32")
	assert_eq(TerraIO.export_raw(w, 2, -300, 100, W, H, r32, "r32"), OK)
	var r16 := tmp_path("io.r16")
	assert_eq(TerraIO.export_raw(w, 2, -300, 100, W, H, r16, "r16", 0.05, 0.0), OK)
	var w2 := TerraWorld.create_memory({"spacing": 1.0, "levels": 8})
	var a := TerraIO.import_raw(w2, r32, W, H, "r32", 0, 0, 0)
	assert_false(a.has("error"), str(a))
	assert_near(w2.height_at(5.0, 3.0, 0, 0), back[3 * W + 5], 0.002)
	var w3 := TerraWorld.create_memory({"spacing": 1.0, "levels": 8})
	var b := TerraIO.import_raw(w3, r16, W, H, "r16", 0, 0, 0, 0.05, 0.0)
	assert_false(b.has("error"), str(b))
	assert_near(w3.height_at(5.0, 3.0, 0, 0), back[3 * W + 5], 0.026, "r16 within half a step")
	# EXR
	var exr := tmp_path("io.exr")
	assert_eq(TerraIO.export_exr(w, 2, -300, 100, 64, 32, exr), OK)
	var im := Image.load_from_file(exr)
	if assert_not_null(im):
		assert_eq(im.get_width(), 64)
		im.convert(Image.FORMAT_RF)
		assert_near(im.get_pixel(5, 3).r, back[3 * W + 5], 0.002)
	assert_eq(TerraIO.level_for_spacing(w, 30.0), 5)
	assert_eq(TerraIO.level_for_spacing(w, 0.4), 0)
