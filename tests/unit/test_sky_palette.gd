extends "res://tests/framework/test_case.gd"
## SkyPalette: доли состояний (в сумме 1), evaluate, встроенные палитры, файл и слияние неполных файлов.
## Файл палитры (user://sky_palette.json) защищён раннером.

func before_each() -> void:
	# каждый тест - без файла палитры (файл игрока защищён раннером)
	if FileAccess.file_exists(SkyPalette.PATH):
		DirAccess.remove_absolute(SkyPalette.PATH)


func _palette() -> SkyPalette:
	var p := SkyPalette.new()
	p.states = SkyPalette.builtin("physics")
	p.user_palettes = {}
	p.current = "physics"
	return p


func test_weights_sum_to_one_everywhere() -> void:
	var p := _palette()
	var bad := 0
	for alt in range(-40, 91, 1):
		for cov in [0.0, 0.3, 0.6, 0.75, 0.9, 1.0, 1.3, -0.2]:
			for st in [0.0, 0.25, 0.5, 1.0, 1.7, -0.3]:
				var w := p.weights(float(alt) + 0.5, cov, st)
				var s := 0.0
				for k in w:
					s += float(w[k])
					if float(w[k]) < -1e-6:
						bad += 1
				if absf(s - 1.0) > 1e-5:
					bad += 1
					if bad < 5:
						fail("sum %f at alt %d cov %f st %f" % [s, alt, cov, st])
	assert_eq(bad, 0, "weights must be >= 0 and sum to 1")


func test_weights_cover_all_states() -> void:
	var p := _palette()
	assert_eq(p.weights(30.0, 0.0, 0.0).keys().size(), SkyPalette.STATES.size())
	assert_near(float(p.weights(60.0, 0.0, 0.0)["day"]), 1.0)
	assert_near(float(p.weights(-30.0, 0.0, 0.0)["night"]), 1.0)
	assert_near(float(p.weights(30.0, 0.0, 1.0)["storm"]), 1.0)
	assert_near(float(p.weights(30.0, 1.0, 0.0)["overcast"]), 1.0)
	assert_gt(float(p.weights(0.0, 0.0, 0.0)["golden"]), 0.2)


func test_preview_weights() -> void:
	var p := _palette()
	p.preview = true
	p.edit = "civil"
	assert_eq(p.weights(50.0, 0.2, 0.0), {"civil": 1.0})


func test_evaluate_physics_has_no_tint() -> void:
	var p := _palette()
	for alt in [-20.0, -6.0, 0.0, 10.0, 45.0]:
		var e := p.evaluate(alt, 0.4, 0.2)
		assert_near(float(e["mix"]), 0.0)
		assert_near(float(e["sat"]), 1.0)
		assert_near(float(e["val"]), 1.0)
		assert_eq(e["zen"], Vector3.ONE)


func test_evaluate_ranges_all_builtins() -> void:
	var p := _palette()
	for id in SkyPalette.BUILTIN:
		p.apply_palette(id)
		for alt in range(-30, 70, 3):
			for st in [0.0, 0.5, 1.0]:
				var e := p.evaluate(float(alt), 0.7, st)
				if not assert_between(float(e["mix"]), 0.0, 1.0 + 1e-6, "%s mix" % id):
					return
				assert_between(float(e["sat"]), 0.0, 2.0)
				assert_between(float(e["val"]), 0.2, 3.0)
				for c in ["zen", "hor", "sea", "sun"]:
					var v: Vector3 = e[c]
					assert_true(v.x >= 0.0 and v.y >= 0.0 and v.z >= 0.0 and v.x <= 1.0001 and v.y <= 1.0001 and v.z <= 1.0001,
						"%s %s out of 0..1: %s" % [id, c, v])


func test_evaluate_replace_mode_mix_one() -> void:
	var p := _palette()
	p.apply_palette("grey_day")
	var e := p.evaluate(60.0, 0.0, 0.0)          # чистый день: mode 2 - заменить
	assert_near(float(e["mix"]), 1.0)
	assert_near(float(e["sat"]), 0.7)
	assert_near(e["zen"], SkyPalette.rgb([210, 0.03]), 1e-5)


func test_builtins_complete() -> void:
	for id in SkyPalette.BUILTIN:
		var s := SkyPalette.builtin(id)
		assert_eq(s.keys().size(), SkyPalette.STATES.size(), id)
		for st in SkyPalette.STATES:
			for f in ["mode", "amt", "zen", "hor", "sea", "sun", "sat", "val"]:
				assert_has(s[st], f, "%s.%s" % [id, st])
	for st in SkyPalette.STATES:
		assert_eq(float(SkyPalette.builtin("noir")[st]["sat"]), 0.0)
	# встроенные не делят массивы с DEFAULTS (правка палитры не портит умолчания)
	var a := SkyPalette.builtin("physics")
	(a["day"]["zen"] as Array)[0] = 1.0
	assert_eq(SkyPalette.DEFAULTS["day"]["zen"][0], 215)


func test_palette_list_and_user_palettes() -> void:
	var p := _palette()
	assert_eq(p.save_as("  "), "")
	assert_eq(p.save_as("noir"), "", "builtin names are reserved")
	assert_eq(p.save_as(" Zeta "), "Zeta")
	p.save_as("Alpha")
	assert_eq(p.current, "Alpha")
	var ids := p.palette_list().map(func(x): return x[0])
	assert_eq(ids, SkyPalette.BUILTIN + ["Alpha", "Zeta"])
	p.set_param("sat", 0.3)
	p.apply_palette("Zeta")
	assert_near(float(p.states["day"]["sat"]), 1.0, 1e-6, "saved copy must not alias live states")
	p.delete("Zeta")
	assert_eq(p.current, "physics")
	assert_false(p.user_palettes.has("Zeta"))
	p.apply_palette("no such")
	assert_eq(p.current, "physics")


func test_set_param_and_reset() -> void:
	var p := _palette()
	p.edit = "golden"
	p.set_param("hor_h", 99.0)
	p.set_param("hor_s", 0.25)
	p.set_param("mode", 2.0)
	assert_eq(p.states["golden"]["hor"], [99.0, 0.25])
	assert_eq(float(p.states["golden"]["mode"]), 2.0)
	assert_true(p.dirty)
	p.reset_state("golden")
	assert_deep_eq(p.states["golden"], SkyPalette.default_state("golden"))


func test_rgb_and_tint() -> void:
	assert_near(SkyPalette.rgb([480, 1.0]), SkyPalette.rgb([120, 1.0]), 1e-5)
	assert_near(SkyPalette.rgb([-240, 1.0]), SkyPalette.rgb([120, 1.0]), 1e-5)
	assert_near(SkyPalette.rgb([0, 5.0]), Vector3(1, 0, 0), 1e-5)
	assert_near(SkyPalette.rgb([0, 0.0]), Vector3.ONE, 1e-5)
	var c := Color(0.2, 0.4, 0.6)
	assert_eq(SkyPalette.tint(c, Vector3(1, 0, 0), 0.0), c)
	var t := SkyPalette.tint(c, Vector3(1, 0.5, 0.2), 1.0)
	var luma := func(k: Color): return 0.2126 * k.r + 0.7152 * k.g + 0.0722 * k.b
	assert_near(luma.call(t), luma.call(c), 1e-4, "tint keeps luminance")


func test_save_and_load_file_roundtrip() -> void:
	var p := _palette()
	p.apply_palette("green_sunset")
	p.edit = "night"
	p.set_param("val", 1.4)
	p.save_as("Mine")
	p.save_file()
	assert_false(p.dirty)
	var q := SkyPalette.new()           # _init читает файл
	assert_eq(q.current, "Mine")
	assert_deep_eq(q.states, p.states)
	assert_deep_eq(q.user_palettes, p.user_palettes)


func test_load_partial_file_merges_defaults() -> void:
	var f := FileAccess.open(SkyPalette.PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify({"current": "pastel", "states": {"golden": {"amt": 0.9, "bogus": 1}, "night": 7, "zzz": {}},
		"palettes": {"mine": {"day": {"sat": 0.5}}, "bad": 5}}))
	f.close()
	var q := SkyPalette.new()
	assert_eq(q.current, "pastel")
	assert_eq(q.states.keys().size(), SkyPalette.STATES.size())
	assert_near(float(q.states["golden"]["amt"]), 0.9)
	assert_false(q.states["golden"].has("bogus"))
	assert_deep_eq(q.states["night"], SkyPalette.default_state("night"))
	assert_false(q.states.has("zzz"))
	assert_eq(q.user_palettes.keys(), ["mine"])
	assert_near(float(q.user_palettes["mine"]["day"]["sat"]), 0.5)
	assert_deep_eq(q.user_palettes["mine"]["storm"], SkyPalette.default_state("storm"))


func test_load_garbage_file_keeps_physics() -> void:
	var f := FileAccess.open(SkyPalette.PATH, FileAccess.WRITE)
	f.store_string("{not json")
	f.close()
	allow_errors("JSON")       # JSON.parse_string сообщает об ошибке разбора
	var q := SkyPalette.new()
	assert_eq(q.current, "physics")
	assert_deep_eq(q.states, SkyPalette.builtin("physics"))


func test_merge_static_safe() -> void:
	var p := _palette()
	var m := p._merge({})
	assert_deep_eq(m, SkyPalette.builtin("physics"))
