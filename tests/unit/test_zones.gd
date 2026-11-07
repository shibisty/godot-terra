extends "res://tests/framework/test_case.gd"
## TS6a: зоны и слои — кривая отклика (C++ = GDScript), правило «склон → скала, ровно → почва» на рампе, слои
## (снег по температуре, наносы у воды), края соседних тайлов совпадают при рваности / извилистости / мин. пятне,
## встроенный набор на синтетическом мире даёт несколько зон, инспектор, пачка 9 тайлов (время «ползунка»),
## пересчёт после правки рельефа (фон), control правил на GPU — точное слово.

const N := 257


func before_each() -> void:
	if not TerraZones.available():
		skip("terracore 0.3 not loaded")


## Рампа: x < 128 — ровно (h = 10), дальше — парабола (уклон растёт до 45° к x = 253), потом 45°; тайлы 3×3 вокруг (0,0) на уровне 0.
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


func _simple_set() -> TerraZoneSet:
	var s := TerraZoneSet.new()
	s.level = 0
	s.extra_levels = 0
	s.ragged = 0.0
	s.sinuosity = 0.0
	s.min_patch = 0.0
	s.sharpness = 6.0
	s.layers = [
		TerraLayer.make("Порода", 4, 100.0, 0.1, 0.0, 50.0, []),
		TerraLayer.make("Почва", 0, 1.0, 0.6, 0.0, 50.0, [TerraFieldCurve.below(0, 20.0, 30.0)]),
	]
	s.zones = [
		TerraZone.make("Равнина", Color.GREEN, 0.0, [TerraFieldCurve.below(0, 15.0, 25.0)]),
		TerraZone.make("Склон", Color.GRAY, 0.0, [TerraFieldCurve.above(0, 20.0, 30.0)]),
	]
	return s


func _zones(w: TerraWorld, s: TerraZoneSet, water := -100000.0) -> TerraZones:
	var f := TerraFields.new(w)
	f._margin_override = 1
	var z := TerraZones.new(w, f)
	z.set_rules(s, water)
	return z


func test_curve_matches_native() -> void:
	if _res["skip"] != "":
		return
	var c := TerraFieldCurve.make(0, 10.0, 20.0, 30.0, 40.0)
	assert_near(c.eval(5.0), 0.0, 1e-6)
	assert_near(c.eval(25.0), 1.0, 1e-6)
	assert_near(c.eval(15.0), 0.5, 1e-6)
	assert_near(c.eval(45.0), 0.0, 1e-6)
	assert_near(TerraFieldCurve.below(0, 10.0, 20.0).eval(0.0), 1.0, 1e-6, "no lower side")
	# точка через C++: одна зона, одна кривая по уклону — вес 1, поверхность по слою
	var s := _simple_set()
	var p := s.pack(1.0, 0.0)
	var vals := PackedFloat32Array()
	vals.resize(14)
	vals.fill(NAN)
	vals[0] = 5.0
	var r: Dictionary = TerraNative.core().call("zones_point", vals, 0.0, 0.0, p)
	assert_near((r["zones"] as PackedFloat32Array)[0], 1.0, 0.01, "flat → plain")
	assert_eq(TerraControl.base(r["word"]), 0, "plain: soil visible")
	vals[0] = 40.0
	r = TerraNative.core().call("zones_point", vals, 0.0, 0.0, p)
	assert_near((r["zones"] as PackedFloat32Array)[1], 1.0, 0.01, "steep → slope zone")
	assert_eq(TerraControl.base(r["word"]), 4, "steep: soil gone, rock")
	assert_near((r["layers"] as PackedFloat32Array)[1], 0.0, 1e-6, "soil thickness 0 on 40°")


func test_ramp_rules() -> void:
	if _res["skip"] != "":
		return
	var w := _ramp_world()
	var s := _simple_set()
	s.min_patch = 12.0          # размытие баллов — плавный переход у излома
	var z := _zones(w, s)
	var e = z.compute_now(0, 0, 0)
	assert_not_null(e)
	var ctl: PackedInt32Array = e[0]
	var info: PackedInt32Array = e[1]
	assert_eq(ctl.size(), N * N)
	var flat := ctl[128 * N + 40]
	var steep := ctl[128 * N + 220]
	assert_eq(TerraControl.base(flat), 0, "flat → soil")
	assert_eq(TerraControl.base(steep), 4, "45° → rock")
	assert_eq(info[128 * N + 40] & 255, 0, "dominant zone plain")
	assert_eq(info[128 * N + 220] & 255, 1, "dominant zone slope")
	# переход на склоне 20–30° — смешанные слова (две поверхности)
	var mixed := 0
	for i in range(128, N):
		var c := ctl[128 * N + i]
		if TerraControl.blend(c) > 0:
			mixed += 1
	assert_gt(mixed, 0, "blend near the break")
	z.fields.stop()


func test_layers_snow_and_sediment() -> void:
	if _res["skip"] != "":
		return
	var s := TerraZoneSet.default_set()
	var p := s.pack(2.0, 0.0)
	var vals := PackedFloat32Array()
	vals.resize(14)
	vals.fill(NAN)
	# луг: ровно, тепло, TWI 8, далеко от воды
	vals[0] = 5.0
	vals[6] = 8.0
	vals[8] = 500.0
	vals[9] = 0.5
	vals[10] = 10.0
	vals[12] = 300.0
	var r: Dictionary = TerraNative.core().call("zones_point", vals, 0.0, 0.0, p)
	var sw := TerraControl.weights(r["word"])
	assert_true(sw.has(3) or sw.has(2), "meadow / forest cover (grass or litter) on warm flat ground: %s" % [sw])
	# холодно (−6 °C) — снег
	vals[10] = -6.0
	r = TerraNative.core().call("zones_point", vals, 0.0, 0.0, p)
	assert_eq(TerraControl.base(r["word"]), 8, "snow below 0 °C")
	# у воды (1 м над уровнем), ровно — песок
	vals[10] = 12.0
	vals[12] = 1.0
	vals[8] = 5.0
	r = TerraNative.core().call("zones_point", vals, 0.0, 0.0, p)
	assert_eq(TerraControl.base(r["word"]), 6, "beach sand at the shore")
	# влажность почвы: TWI 16 → флаги влажности
	vals[12] = 300.0
	vals[8] = 500.0
	vals[6] = 16.0
	r = TerraNative.core().call("zones_point", vals, 0.0, 0.0, p)
	assert_eq((int(r["word"]) >> 20) & 15, 15, "wet soil at high TWI")


func test_tile_edges_match_and_variety() -> void:
	if _res["skip"] != "":
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 6, "generator": {"seed": 7, "mountain_amp": 600.0}})
	var s := TerraZoneSet.default_set()
	s.level = 1
	s.extra_levels = 0
	var z := _zones(w, s)
	var a = z.compute_now(1, 2, 0)
	var b = z.compute_now(1, 3, 0)
	var ca: PackedInt32Array = a[0]
	var cb: PackedInt32Array = b[0]
	var same := 0
	var base_same := 0
	for j in N:
		var x := ca[j * N + N - 1]
		var y := cb[j * N]
		if x == y:
			same += 1
		if TerraControl.base(x) == TerraControl.base(y) or TerraControl.blend(x) > 100 or TerraControl.blend(y) > 100:
			base_same += 1
	print("edge: words equal %d / %d, base equal %d / %d" % [same, N, base_same, N])
	assert_gt(same, int(N * 0.9), "shared edge words (blur, warp, ragged noise aligned)")
	assert_gt(base_same, int(N * 0.97), "shared edge surfaces")
	# встроенный набор на синтетическом рельефе: несколько зон и поверхностей
	var zc := {}
	var sc := {}
	var ia: PackedInt32Array = a[1]
	for k in range(0, N * N, 7):
		zc[ia[k] & 255] = true
		sc[TerraControl.base(ca[k])] = true
	print("zones present: %s, surfaces: %s" % [zc.keys(), sc.keys()])
	assert_gt(zc.size(), 2, "several zones")
	assert_gt(sc.size(), 2, "several surfaces")
	z.fields.stop()


func test_batch_time_and_inspect() -> void:
	if _res["skip"] != "":
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 6, "generator": {"seed": 7, "mountain_amp": 600.0}})
	var s := TerraZoneSet.default_set()
	var z := _zones(w, s)
	# поля 3×3 тайла вокруг (0,0) уровня 1 (+ соседи)
	for dz in range(-2, 3):
		for dx in range(-2, 3):
			if z.fields.get_fields(1, dx, dz) == null:
				z.fields.compute_now(1, dx, dz)
	var jobs := []
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var f9 := []
			var h9 := []
			for j in range(-1, 2):
				for i in range(-1, 2):
					f9.append(z.fields.get_fields(1, dx + i, dz + j))
					var t := w.get_tile(1, dx + i, dz + j)
					h9.append(t.heights if t != null else PackedFloat32Array())
			jobs.append([f9, h9, dx, dz])
	var t0 := Time.get_ticks_usec()
	var out: Array = TerraNative.core().call("compute_zones", jobs, N, z.params_for(1))
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	print("zones: 9 tiles (level 1, 3×3 = 1.5 km) in %.1f ms (slider update)" % ms)
	assert_eq(out.size(), 9)
	assert_lt(ms, 3000.0, "batch time")
	# инспектор: веса зон ≈ 1 в сумме, толщины слоёв
	var r := z.inspect(100.0, 100.0)
	assert_false(r.is_empty(), "inspect ready (fields computed)")
	var sum := 0.0
	for k in r["zones"]:
		sum += r["zones"][k]
	assert_near(sum, 1.0, 0.05, "zone weights sum")
	assert_true((r["layers"] as Dictionary).has("Почва"))
	z.fields.stop()


func test_background_and_edit() -> void:
	if _res["skip"] != "":
		return
	var w := _ramp_world()
	var s := _simple_set()
	var z := _zones(w, s)
	var got := []
	z.zones_ready.connect(func(keys): got.append_array(keys))
	assert_null(z.get_control(0, 0, 0), "first request — not ready")
	var k := TerraWorld.make_key(0, 0, 0)
	for i in 600:
		z.fields.poll()
		z.poll()
		if k in got:
			break
		OS.delay_msec(10)
	assert_true(k in got, "computed in background")
	var c0: PackedInt32Array = z.get_control(0, 0, 0)
	assert_eq(TerraControl.base(c0[128 * N + 40]), 0)
	# правка: ровный участок поднять в стену — после пересчёта там скала
	var t := w.cached(0, 0, 0)
	for j in range(100, 160):
		for i in range(20, 60):
			t.heights[j * N + i] = 10.0 + float(i - 20) * 2.0
	w.mark_dirty(t)
	got.clear()
	for i in 900:
		z.fields.poll()
		z.poll()
		if k in got:
			break
		OS.delay_msec(10)
	assert_true(k in got, "recomputed after the edit")
	var c1: PackedInt32Array = z.get_control(0, 0, 0)
	assert_eq(TerraControl.base(c1[128 * N + 40]), 4, "edited wall → rock")
	# смена правил: отключить зону склона — прежнее отдаётся, пока не пересчитано
	s.zones[1].enabled = false
	assert_true(z.set_rules(s, -100000.0), "rules changed")
	assert_not_null(z.get_control(0, 0, 0), "stale result served meanwhile")
	got.clear()
	for i in 600:
		z.fields.poll()
		z.poll()
		if k in got:
			break
		OS.delay_msec(10)
	var c2: PackedInt32Array = z.get_control(0, 0, 0)
	assert_eq(TerraControl.base(c2[128 * N + 220]), 4, "no slope zone: plain zone, soil layer still gone on 45°")
	z.stop()
	z.fields.stop()


func test_rules_on_gpu_exact() -> void:
	if _res["skip"] != "":
		return
	var w := _ramp_world()
	var z := _zones(w, _simple_set())
	var e = z.compute_now(0, 0, 0)
	var g := TerraGpuHeights.new(w, true)
	g.source = func(t: TerraTile) -> PackedFloat32Array:
		var c = z.get_control(t.level, t.coord.x, t.coord.y)
		return TerraControl.to_float(c) if c != null else PackedFloat32Array()
	g.update(10.0, 10.0)
	var u := g.uniforms(0.0, 0.0)
	var want: int = (e[0] as PackedInt32Array)[17 * N + 33]
	assert_eq(int(g.sample_like_shader(u, 33.0, 17.0, 0)), want, "exact rules word on GPU")
	z.fields.stop()
