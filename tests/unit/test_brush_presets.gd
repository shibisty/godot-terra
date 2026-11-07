extends "res://tests/framework/test_case.gd"
## Кисти: спад к краю (конус, игла, плато — разный профиль), террасы, процедурный штамп, эрозия кистью (каналы:
## размыв и наносы, вне радиуса — без изменений, отмена), пресеты кисти (все читаются и применяются, сохранение).

const N := 257


func before_each() -> void:
	if not TerraBrush.available():
		skip("terracore not loaded")


func _flat(h := 10.0) -> TerraWorld:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 3})
	for z in range(-1, 2):
		for x in range(-1, 2):
			w.mark_dirty(TerraTile.create(0, Vector2i(x, z), N, h))
	return w


func _profile(fo: int, pw := 2.0) -> Array:
	var w := _flat()
	var b := TerraBrush.new(w)
	b.op = TerraBrush.Op.RAISE
	b.radius = 40.0
	b.strength = 10.0
	b.hardness = 0.5
	b.falloff = fo
	b.power = pw
	b.dab(128.0, 128.0, 1.0)
	var out := []
	for r in [0.0, 10.0, 20.0, 30.0, 39.0, 45.0]:
		out.append(w.height_at(128.0 + r, 128.0) - 10.0)
	return out


func test_falloff_shapes() -> void:
	if _res["skip"] != "":
		return
	var lin := _profile(TerraBrush.Falloff.LINEAR)
	var ndl := _profile(TerraBrush.Falloff.NEEDLE, 3.0)
	var flat := _profile(TerraBrush.Falloff.FLAT)
	var sph := _profile(TerraBrush.Falloff.SPHERE)
	assert_near(lin[0], 10.0, 1e-3, "centre full")
	assert_near(lin[2], 5.0, 0.05, "linear: half at R/2")
	assert_lt(ndl[1], lin[1] * 0.6, "needle falls off faster (peak)")
	assert_near(flat[1], 10.0, 1e-3, "flat: full inside hardness")
	assert_gt(sph[2], lin[2], "sphere fuller than cone")
	for p in [lin, ndl, flat, sph]:
		assert_near(p[5], 0.0, 1e-6, "outside radius untouched")


func test_terrace_and_stamp() -> void:
	if _res["skip"] != "":
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 3})
	for z in range(-1, 2):
		for x in range(-1, 2):
			var t := TerraTile.create(0, Vector2i(x, z), N, 0.0)
			for j in N:
				for i in N:
					t.heights[j * N + i] = float(x * 256 + i) * 0.2      # склон 0.2
			w.mark_dirty(t)
	var b := TerraBrush.new(w)
	b.op = TerraBrush.Op.TERRACE
	b.radius = 60.0
	b.strength = 1.0
	b.falloff = TerraBrush.Falloff.FLAT
	b.hardness = 0.9
	b.terrace_step = 5.0
	b.target = 0.0
	b.dab(128.0, 128.0, 0.1)
	# внутри ступени — ровно
	var a := w.height_at(103.0, 128.0)
	var c := w.height_at(108.0, 128.0)
	assert_near(a, c, 0.05, "flat tread (%.2f %.2f)" % [a, c])
	assert_near(fmod(a, 5.0), 0.0, 0.05, "on a 5 m step")
	# штамп «кратер»: вал выше, центр ниже
	var w2 := _flat()
	var s := TerraBrush.new(w2)
	s.apply_preset(TerraPresets.shared(true).resolved("brushes", "crater"))
	s.dab(128.0, 128.0, 0.1)
	assert_gt(w2.height_at(128.0 + 0.62 * 60.0, 128.0), 10.0 + 10.0, "rim raised")
	assert_lt(w2.height_at(128.0, 128.0), 10.0 + 1.0, "bowl low")


func test_erosion_brush() -> void:
	if _res["skip"] != "" or not TerraErosionJob.available():
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 4, "generator": {"seed": 7, "mountain_amp": 900.0}})
	var b := TerraBrush.new(w)
	b.apply_preset(TerraPresets.shared().resolved("brushes", "erode_channels"))
	b.radius = 30.0
	var far0 := w.height_at(128.0 + 80.0, 128.0, 0, 0, true)
	b.begin_stroke(128.0, 128.0)
	var t0 := Time.get_ticks_msec()
	b.dab(128.0, 128.0, 0.1)
	b.dab(140.0, 128.0, 0.1)
	print("erosion brush: 2 dabs in %d ms (last %.0f ms)" % [Time.get_ticks_msec() - t0, b.last_erode_ms])
	var snap := b.end_stroke()
	assert_false((snap["before"] as Dictionary).is_empty())
	var t := w.cached(0, 0, 0)
	assert_eq(t.sediment.size(), N * N, "sediment recorded")
	var ero := 0
	var dep := 0
	for k in t.sediment.size():
		if t.sediment[k] < -0.05:
			ero += 1
		elif t.sediment[k] > 0.05:
			dep += 1
	print("erosion brush: eroded %d, deposited %d samples" % [ero, dep])
	assert_gt(ero, 20, "channels cut")
	assert_near(w.height_at(128.0 + 80.0, 128.0), far0, 1e-4, "outside the brush unchanged")
	TerraBrush.apply_snapshot(w, snap["before"])
	assert_eq(w.cached(0, 0, 0).sediment.size(), 0, "undo")


func test_all_brush_presets() -> void:
	if _res["skip"] != "":
		return
	var pr := TerraPresets.shared(true)
	assert_gt(pr.brushes.size(), 14, "≥ 15 brush presets")
	for e in pr.brush_list():
		var w := _flat()
		var b := TerraBrush.new(w)
		b.apply_preset(pr.resolved("brushes", e[0]))
		b.begin_stroke(128.0, 128.0)
		b.stroke_to(128.0, 128.0, 0.2)
		b.stroke_to(150.0, 128.0, 0.2)
		b.end_stroke()
		assert_true(true, e[1])
	# словарь пресета — обратно тот же
	var b2 := TerraBrush.new(_flat())
	b2.apply_preset(pr.resolved("brushes", "peak"))
	var d := b2.preset_dict("x")
	assert_eq(d["falloff"], "needle")
	assert_near(float(d["power"]), 3.0, 1e-6)
