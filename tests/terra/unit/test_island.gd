extends "res://tests/terra/framework/test_case.gd"
## TS4: остров T1 — перенос генератора ship-simulator даёт тот же остров по зерну (эталон — высоты оригинала,
## tests/data/island_t1_ref.json, снятые с scripts/land/island_gen.gd), мир с генератором island_t1 — те же высоты
## на всех уровнях (без деталей), детали — только на суше и в пределах detail_amp.

func test_port_matches_ship_simulator() -> void:
	var fa := FileAccess.open("res://tests/terra/data/island_t1_ref.json", FileAccess.READ)
	assert_not_null(fa, "reference")
	var ref: Dictionary = JSON.parse_string(fa.get_as_text())
	for s in ref:
		var f := TerraIslandGen.generate(int(s))
		var r: Dictionary = ref[s]
		assert_near(f.radius, float(r["radius"]), 1e-6, "seed %s radius" % s)
		assert_near(f.peak, float(r["peak"]), 1e-3, "seed %s peak" % s)
		var sum := 0.0
		for v in f.heights:
			sum += v
		assert_near(sum, float(r["sum"]), absf(float(r["sum"])) * 1e-9 + 1e-3, "seed %s sum of heights" % s)
		var worst := 0.0
		for p in r["points"]:
			worst = maxf(worst, absf(f.raw_at_local(Vector2(p[0], p[1])) - float(p[2])))
			worst = maxf(worst, absf(f.height_at(p[0], p[1], 60.0) - float(p[3])))
		assert_lt(worst, 1e-4, "seed %s: 200 points equal (max %.6f)" % [s, worst])


func test_world_generator_island() -> void:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 8, "generator": {"type": "island_t1", "seed": 42,
		"center_x": 3000.0, "center_z": -2000.0, "sea_depth": 60.0, "detail_amp": 0.0}})
	assert_true(w.generator.is_island())
	var f := w.generator.island()
	assert_near(f.center_world().x, 3000.0, 1e-6, "island centred where asked")
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var worst := 0.0
	for lv in [0, 2, 3, 5]:
		for i in 40:
			var x := rng.randf_range(f.origin.x, f.origin.x + TerraIslandField.SIZE)
			var z := rng.randf_range(f.origin.y, f.origin.y + TerraIslandField.SIZE)
			var c := w.tile_coord(lv, x, z)
			var t := w.get_tile(lv, c.x, c.y)
			# в узле сетки уровня — точно как IslandField.height_at
			var sp := w.spacing_at(lv)
			var gx := roundf(x / sp) * sp
			var gz := roundf(z / sp) * sp
			worst = maxf(worst, absf(w.height_at(gx, gz, lv, lv) - f.height_at(gx, gz, 60.0)))
	assert_lt(worst, 0.01, "world heights = ship-simulator island (max %.4f m)" % worst)
	assert_near(w.height_at(f.origin.x - 5000.0, 0.0), -60.0, 1e-4, "outside the map: sea depth")
	# детали: только на суше, в пределах амплитуды
	var wd := TerraWorld.create_memory({"spacing": 1.0, "levels": 8, "generator": {"type": "island_t1", "seed": 42,
		"center_x": 3000.0, "center_z": -2000.0, "detail_amp": 1.0}})
	var c0 := wd.tile_coord(0, 3000.0, -2000.0)
	var a := wd.get_tile(0, c0.x, c0.y)
	var b := w.get_tile(0, c0.x, c0.y)
	var mx := 0.0
	var sea_same := true
	for k in range(0, a.heights.size(), 13):
		mx = maxf(mx, absf(a.heights[k] - b.heights[k]))
		if b.heights[k] <= 0.0 and a.heights[k] != b.heights[k]:
			sea_same = false
	assert_lt(mx, 1.05, "detail within amplitude (%.3f)" % mx)
	assert_true(sea_same, "no detail under the sea")
