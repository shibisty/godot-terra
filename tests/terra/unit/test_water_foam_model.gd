extends "res://tests/terra/framework/test_case.gd"
## WT0: порт тестов Mariner (FoamModel).
## W21: математика мировой карты пены (FoamModel - CPU-зеркало shaders/foam/foam_map.glsl): время жизни по
## Бофорту и «Foam persistence», дрейф поверхности, тороидальная адресация уровней, полулагранжев перенос
## (центр пятна уходит с дрейфом, масса сохраняется), таяние и источники.


func test_lifetime_grows_with_wind() -> void:
	assert_near(FoamModel.lifetime(0.0), FoamModel.TAU_CALM, 1e-4, "calm: seconds")
	assert_near(FoamModel.lifetime(3.0), FoamModel.TAU_CALM, 1e-4)
	assert_near(FoamModel.lifetime(10.0), FoamModel.TAU_STORM, 1e-3, "force 10: minutes")
	assert_near(FoamModel.lifetime(12.0), FoamModel.TAU_STORM, 1e-3, "capped above 10")
	var prev := 0.0
	for b in range(0, 13):
		var t := FoamModel.lifetime(float(b))
		assert_true(t >= prev, "monotonic at %d" % b)
		prev = t
	assert_near(FoamModel.lifetime(10.0, 2.0), FoamModel.TAU_STORM * 2.0, 1e-3, "persistence scales")
	assert_near(FoamModel.lifetime(10.0, 0.5), FoamModel.TAU_STORM * 0.5, 1e-3)
	assert_gt(FoamModel.lifetime(8.0, 0.0), 0.0, "zero persistence still finite (no division by zero)")


func test_drift_follows_wind_with_stokes() -> void:
	var u := 20.0
	var wd := Vector2(0.6, 0.8)
	var lam := _pw(u)
	var d := FoamModel.drift(u, wd * 3.0, 6.0, lam)
	assert_near(d.normalized(), wd, 1e-5, "along the wind")
	assert_gt(d.length(), 0.03 * u, "wind drift 3 % plus Stokes drift")
	assert_lt(d.length(), FoamModel.DRIFT_MAX + 1e-5)
	var w := sqrt(9.81 * TAU / lam)
	assert_near(d.length(), minf(0.03 * u + w * w * w * 1.5 * 1.5 / 9.81, FoamModel.DRIFT_MAX), 1e-4)
	var calm := FoamModel.drift(1.0, wd, 0.05, _pw(1.0))
	assert_lt(calm.length(), 0.05, "calm: almost still")
	assert_eq(FoamModel.drift(10.0, Vector2.ZERO, 2.0, 30.0), Vector2.ZERO, "no wind direction - no drift")
	assert_near(FoamModel.drift(80.0, wd, 20.0, 200.0).length(), FoamModel.DRIFT_MAX, 1e-5, "capped")


func test_toroidal_addressing_covers_window_once() -> void:
	var n := 16
	for origin in [-37, -16, -1, 0, 5, 1000]:
		var seen := {}
		for t in n:
			var c := FoamModel.texel_cell(t, origin, n)
			assert_true(c >= origin and c < origin + n, "cell in window (origin %d)" % origin)
			assert_eq(posmod(c, n), posmod(t, n), "texel stores its cell modulo n")
			seen[c] = true
		assert_eq(seen.size(), n, "every cell of the window exactly once")
	# сдвиг окна на 3 клетки: новые - ровно 3 столбца, остальные текселя хранят те же клетки
	var o0 := -8
	var o1 := -5
	var fresh := 0
	for t in n:
		var c1 := FoamModel.texel_cell(t, o1, n)
		if FoamModel.is_new_cell(c1, o0, n):
			fresh += 1
		else:
			assert_eq(FoamModel.texel_cell(t, o0, n), c1, "kept texel keeps its world cell (no copy on scroll)")
	assert_eq(fresh, 3)


func test_origin_and_level_texels() -> void:
	assert_eq(FoamModel.origin_for(0.0, 0.5, 512), -256)
	assert_eq(FoamModel.origin_for(100.2, 0.5, 512), 200 - 256)
	assert_eq(FoamModel.origin_for(-0.1, 2.0, 512), -1 - 256)
	assert_near(FoamModel.texel(0, 0.5), 0.5)
	assert_near(FoamModel.texel(1, 0.5), 2.0)
	assert_near(FoamModel.texel(2, 0.5), 8.0)
	assert_near(512 * FoamModel.texel(2, 0.5), 4096.0, 1e-3, "outer window ~4 km")


func _blob(n: int, texel: float, c: Vector2, r: float) -> PackedFloat32Array:
	var g := PackedFloat32Array()
	g.resize(n * n)
	for z in n:
		for x in n:
			var p := Vector2((x + 0.5) * texel, (z + 0.5) * texel)
			g[z * n + x] = exp(-p.distance_squared_to(c) / (r * r))
	return g


func _moments(g: PackedFloat32Array, n: int, texel: float) -> Array:
	var m := 0.0
	var cx := 0.0
	var cz := 0.0
	for z in n:
		for x in n:
			var v := g[z * n + x]
			m += v
			cx += v * (x + 0.5) * texel
			cz += v * (z + 0.5) * texel
	return [m, Vector2(cx, cz) / maxf(m, 1e-9)]


func test_advection_moves_blob_and_conserves_mass() -> void:
	var n := 48
	var texel := 0.5
	var g := _blob(n, texel, Vector2(10.0, 14.0), 2.0)
	var m0: Array = _moments(g, n, texel)
	var vel := Vector2(0.3, -0.2)
	var dt := 1.0 / 30.0
	var steps := 60
	for i in steps:
		g = FoamModel.advect_cpu(g, n, texel, vel, dt, 1e9)
	var m1: Array = _moments(g, n, texel)
	assert_near(float(m1[0]), float(m0[0]), float(m0[0]) * 1e-3, "bilinear transport on the torus keeps the mass")
	assert_near(m1[1], (m0[1] as Vector2) + vel * dt * steps, texel * 0.25, "centre drifts with the surface current")


func test_advection_decays_with_lifetime() -> void:
	var n := 24
	var g := _blob(n, 1.0, Vector2(12, 12), 3.0)
	var m0: float = _moments(g, n, 1.0)[0]
	var tau := 2.0
	for i in 30:
		g = FoamModel.advect_cpu(g, n, 1.0, Vector2.ZERO, 0.1, tau)
	var m1: float = _moments(g, n, 1.0)[0]
	assert_near(m1 / m0, exp(-3.0 / tau), 1e-4, "foam melts as exp(-t / tau)")


func test_step_texel_sources_and_caps() -> void:
	var s := FoamModel.step_texel(0.0, 0.0, 2.0, 1.0, 0.1, 10.0)
	assert_near(s, Vector2(0.2, 0.1), 1e-6, "sources per second")
	s = FoamModel.step_texel(1.0, 1.0, 0.0, 0.0, FoamModel.FRESH_TAU, 1e9)
	assert_near(s.x, 1.0, 1e-6, "coverage keeps with a long lifetime")
	assert_near(s.y, exp(-1.0), 1e-6, "freshness fades in seconds")
	s = FoamModel.step_texel(1.4, 0.9, 100.0, 100.0, 1.0, 100.0)
	assert_near(s, Vector2(FoamModel.COV_MAX, 1.0), 1e-6, "capped")
	assert_eq(FoamModel.breaking_rate(0.5, 0.35, 10.0), 0.0, "not compressed enough - no foam")
	assert_near(FoamModel.breaking_rate(0.15, 0.35, 10.0), 2.0, 1e-6)


func test_beaufort_floor_table() -> void:
	# W18: до 7 баллов пены «по таблице» нет, дальше растёт монотонно до 0.75 (море покрыто пеной)
	assert_eq(FoamModel.beaufort_floor(5.0), 0.0)
	assert_eq(FoamModel.beaufort_floor(7.0), 0.0)
	assert_near(FoamModel.beaufort_floor(10.0), 0.3, 1e-6)
	assert_near(FoamModel.beaufort_floor(20.0), 0.75, 1e-6)
	var last := -1.0
	for i in 60:
		var v := FoamModel.beaufort_floor(5.0 + i * 0.2)
		assert_true(v >= last - 1e-9, "floor must not decrease")
		last = v


func test_spindrift_grows_from_force_8() -> void:
	assert_lt(FoamModel.spindrift(6.0, 0.375), 0.1)
	assert_gt(FoamModel.spindrift(11.0, 1.0), 2.5)
	assert_gt(FoamModel.spindrift(9.0, 0.75), FoamModel.spindrift(8.0, 0.625))


func test_near_source_saturates_and_diffusion_spreads() -> void:
	assert_eq(FoamModel.near_source(0.0), 0.0, "no near foam - no source")
	assert_true(FoamModel.near_source(1.0) < 2.0 and FoamModel.near_source(1.0) > 1.8, "saturates near 2/s")
	assert_true(FoamModel.near_source(0.1) < 0.6, "fringe gives a weak source")
	# пятно 1 в одном текселе за 10 с расплывается, сумма сохраняется
	var n := 21
	var a := PackedFloat32Array()
	a.resize(n * n)
	a[10 * n + 10] = 1.0
	for step in 100:
		var b := a.duplicate()
		for y in range(1, n - 1):
			for x in range(1, n - 1):
				var nb := a[y * n + x - 1] + a[y * n + x + 1] + a[(y - 1) * n + x] + a[(y + 1) * n + x]
				b[y * n + x] = FoamModel.diffuse(a[y * n + x], nb, 0.1, 0.5)
		a = b
	var tot := 0.0
	for v in a:
		tot += v
	assert_near(tot, 1.0, 1e-3, "diffusion conserves foam")
	assert_true(a[10 * n + 10] < 0.2 and a[10 * n + 12] > 0.01, "edge softened in 10 s")
	var kd := FoamModel.FOAM_DIFF * 0.1 / 0.25
	assert_true(kd < 0.25, "explicit step stable")

func test_shader_mirrors_near_source() -> void:
	var src := FileAccess.get_file_as_string("res://addons/terra_water/shaders/foam/foam_map.glsl")
	assert_true(src.contains("const float FOAM_DIFF = %s;" % str(FoamModel.FOAM_DIFF)), "FOAM_DIFF in sync")
	assert_true(src.contains("return 2.0 * (1.0 - exp(-3.0 * max(nf, 0.0)));"), "near_source in sync")
	assert_false(src.contains("near_foam * 6.0"), "no saturating x6 near source")


## Художественный пик ветрового моря (TerraOcean.peak_wavelength_for).
func _pw(u: float) -> float:
	return 5.0 + 2.4 * u
