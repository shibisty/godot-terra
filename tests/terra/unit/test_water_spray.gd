extends "res://tests/terra/framework/test_case.gd"
## WT10: перенос Mariner tests/unit/test_spray.gd (брызги без судна - TerraSpray).
## W25: брызги вместо «клубов дыма» (SprayModel - копия формул update.glsl / water_particles.gdshader).
## Капли: диаметр 0.5-4 мм, установившаяся скорость падения 3-9 м/с, штрих = скорость x выдержка; пыль: облачко
## расплывается и редеет (оптическая толщина ~ 1/площадь), сильнее в ветер, к концу жизни - 0; короткая пыль и срыв
## с гребней живут 2.5 и 1.4 с; выпускающие - мелкие облачка; шейдеры - те же числа.


## Terra (WT10): море - узел TerraOcean (в Mariner - автозагрузка Ocean), свой на каждый тест; тесты с судном,
## жидкостью, грузом и сценой игры Mariner не перенесены (их нет в Terra).
var Ocean: TerraOcean


func _new_ocean() -> void:
	if Ocean != null and is_instance_valid(Ocean):
		Ocean.free()
	Ocean = TerraOcean.new()
	add_child(Ocean)



func test_drops_fall_like_drops() -> void:
	var lo := SprayModel.drop_diam(0.0)
	var hi := SprayModel.drop_diam(1.0)
	assert_near(lo, 0.5, 1e-6)
	assert_near(hi, 4.0, 1e-6)
	assert_between(SprayModel.terminal_speed(1.0), 3.8, 4.4, "1 mm - ~4 m/s")
	assert_between(SprayModel.terminal_speed(4.0), 8.5, 9.3, "4 mm - ~9 m/s")
	# линейное сопротивление: в штиль капля падает с установившейся скоростью
	for d in [0.5, 1.0, 2.0, 4.0]:
		var k := SprayModel.drag(0, d)
		var v := 0.0
		for i in 600:
			v += (-SprayModel.G * SprayModel.gravity_k(0) - v * k) * 0.01
		assert_near(-v, SprayModel.terminal_speed(d), 0.05, "%.1f mm" % d)
	# штрих: длина - скорость x выдержка (20 м/с - 0.4 м + доля горсти), не короче 1.5 px
	var st := SprayModel.drop_streak(20.0, 0.2, 0.001)
	assert_near(st.x, 20.0 * SprayModel.SHUTTER + 0.03, 1e-4)
	assert_near(SprayModel.drop_streak(0.0, 0.0, 0.01).x, 0.015, 1e-5, "min 1.5 px")


func test_mist_thins_instead_of_hanging() -> void:
	var a0 := SprayModel.mist_alpha(1, 1.0, 0.3, 20.0)
	var a3 := SprayModel.mist_alpha(1, 1.0, 3.0, 20.0)
	var a3_calm := SprayModel.mist_alpha(1, 1.0, 3.0, 2.0)
	print("    mist cloud 1 m: alpha %.3f at 0.3 s, %.3f at 3 s in 20 m/s wind, %.3f at 3 s in 2 m/s" % [a0, a3, a3_calm])
	assert_lt(a0, 0.3, "one particle is a thin part of the cloud, not an opaque ball")
	assert_lt(a3, 0.2 * a0, "spreads and thins in the wind")
	assert_gt(a3_calm, a3, "in a calm it lingers longer")
	var prev := INF
	for i in 90:
		var a := SprayModel.mist_alpha(1, 1.0, 0.3 + i * 0.1, 10.0)
		assert_lt(a, prev + 1e-6, "monotonic after birth")
		prev = a
	assert_near(SprayModel.mist_alpha(1, 1.0, 9.0, 10.0), 0.0, 1e-4, "gone at the end of life")
	assert_near(SprayModel.mist_alpha(2, 1.0, 2.5, 10.0), 0.0, 1e-4)
	assert_lt(SprayModel.mist_size(1.0, 100.0, 30.0), SprayModel.MIST_MAX + 1e-4)
	assert_eq(SprayModel.life(3), 1.4)


func test_emitters_make_small_clouds() -> void:
	var near := TerraSpray.crest_spray_plan(100.0, 24.0)
	assert_lt(float(near["mist_size"]), 1.21)
	var sf := FileAccess.get_file_as_string("res://addons/terra_water/runtime/terra_spray.gd")
	assert_has(sf, "2, clampf(0.3 + h * 0.02, 0.3, 1.2)", "splash: small short-lived mist")


func test_shaders_use_the_model() -> void:
	var cm := FileAccess.get_file_as_string("res://addons/terra_water/shaders/particles/common.glsl.inc")
	assert_has(cm, "return kind > 2.5 ? 1.4 : (kind > 1.5 ? 2.5 : (kind > 0.5 ? 9.0 : 5.0));")
	assert_has(cm, "return 0.5 + 3.5 * seed * seed;")
	assert_has(cm, "return min(4.0 * pow(max(d_mm, 0.05), 0.6), 9.2);")
	var up := FileAccess.get_file_as_string("res://addons/terra_water/shaders/particles/update.glsl")
	assert_has(up, "k = P.wind.w / terminal_speed(drop_diam(rnd(uvec3(idx, 0u, 77u))));", "drops: drag by diameter")
	assert_has(up, "vw = vec4(v, 3000.0 + 0.15", "crest ring: spindrift kind 3")
	assert_has(up, "vw = vec4(v, 2000.0 + 0.6", "lifted dust: short kind 2")
	var dr := FileAccess.get_file_as_string("res://addons/terra_water/shaders/water_particles.gdshader")
	assert_has(dr, "const float SHUTTER = %s;" % str(SprayModel.SHUTTER))
	assert_has(dr, "const float LANES = %s.0;" % SprayModel.LANES)
	assert_has(dr, "const float MIST_TAU0 = %s;" % str(SprayModel.MIST_TAU0))
	assert_has(dr, "float kd = 0.08 + 0.004 * wind_speed * wind_speed;", "diffusion as SprayModel.mist_diffusion")
	assert_has(dr, "v_alpha = (1.0 - exp(-tau))", "mist opacity by optical depth")
	assert_has(dr, "hg(cth, 0.7)", "mist: forward scattering")
	assert_near(SprayModel.mist_diffusion(10.0), 0.08 + 0.004 * 100.0, 1e-6)
	var wp := FileAccess.get_file_as_string("res://addons/terra_water/runtime/water_particles.gd")
	assert_has(wp, "_mat.set_shader_parameter(\"wind_speed\", ocean.wind_speed())")


## W25.1: пелена - лист растёт из линии контакта, кромка взлетает на ~v²/2g, корона - кольцом наружу; рвётся к
## концу и исчезает; больше MAX - вытесняется самый старый; шейдер - те же формулы.
func test_sheet_grows_flies_and_tears() -> void:
	var d := {"c": Vector3(0, 0, 0), "x": Vector3(0, 0, 1), "n": Vector3(1, 0, 0), "len": 4.0, "v_up": 10.0, "v_out": 2.0,
		"dur": 0.2, "ring": false, "vol": 5.0, "wind": Vector3.ZERO}
	for u in [0.0, 0.5, 1.0]:
		assert_eq(SpraySheets.sheet_point(d, u, 0.0, 0.0).w, 0.0, "nothing thrown yet")
	var mid := SpraySheets.sheet_point(d, 0.5, 0.8, 0.1)
	assert_eq(mid.w, 0.0, "late water is not thrown yet")
	assert_eq(SpraySheets.sheet_point(d, 0.5, 0.2, 0.1).w, 1.0)
	var top := 0.0
	for i in 200:
		top = maxf(top, SpraySheets.sheet_point(d, 0.5, 0.0, i * 0.01).y)
	print("    sheet: rim up to %.2f m (v²/2g %.2f)" % [top, 100.0 / 19.62])
	assert_near(top, 100.0 / 19.62, 0.05, "the rim flies ballistically")
	var p := SpraySheets.sheet_point(d, 0.5, 0.0, 0.5)
	assert_gt(p.x, 0.9, "thrown outward from the hull")
	assert_lt(SpraySheets.sheet_point(d, 0.0, 0.0, 0.5).y, p.y, "weaker at the ends of the line")
	assert_eq(SpraySheets.torn(d, 0.0), 0.0)
	assert_eq(SpraySheets.torn(d, SpraySheets.life(d)), 1.0, "torn into drops")
	# корона
	var rg := {"c": Vector3(10, 0, 0), "x": Vector3.RIGHT, "n": Vector3.FORWARD, "len": 2.0, "v_up": 6.0, "v_out": 2.0,
		"dur": 0.1, "ring": true, "vol": 1.0, "wind": Vector3.ZERO}
	for k in 8:
		var q := SpraySheets.sheet_point(rg, k / 8.0, 0.0, 0.3)
		assert_near(Vector2(q.x - 10.0, q.z).length(), 2.0 + 2.0 * 0.3, 1e-3, "crown spreads outward")
	# узел: срок жизни, вытеснение старого
	var ss := SpraySheets.new()
	add_child(ss)
	for i in SpraySheets.MAX + 3:
		ss.time = i * 0.01
		ss.spawn_line(Vector3.ZERO, Vector3.FORWARD, 2.0, Vector3.RIGHT, 5.0, 1.0, 0.2, 1.0)
	assert_eq(ss.sheets.size(), SpraySheets.MAX)
	assert_near(float(ss.sheets[0]["t0"]), 0.03, 1e-6, "the oldest went first")
	ss._process(0.016)
	assert_true(ss.visible)
	ss._process(SpraySheets.TEAR + 0.3)
	assert_eq(ss.sheets.size(), 0, "gone after tearing")
	assert_false(ss.visible)
	ss.queue_free()
	var sh := FileAccess.get_file_as_string("res://addons/terra_water/shaders/spray_sheet.gdshader")
	assert_has(sh, "const float TEAR = %s;" % str(SpraySheets.TEAR))
	assert_has(sh, "vec3 v0 = vec3(0.0, 1.0, 0.0) * d.x * (1.0 - 0.35 * v) * mix(0.35, 1.0, shape) + o * d.y * mix(0.5, 1.0, shape);")
	assert_has(sh, "v_torn = clamp((t - d.z * 0.6) / (TEAR + d.z * 0.4), 0.0, 1.0);")
	var sf := FileAccess.get_file_as_string("res://addons/terra_water/runtime/terra_spray.gd")
	assert_has(sf, "sheets.spawn_ring(", "splash crown")


## W25.5: сортировка частиц по дальности (дальние первыми, мёртвые в конце) - копия шейдера на CPU даёт тот же
## порядок, что обычная сортировка; шагов немного (общая память для j < 1024).
func test_w25_5_sort_back_to_front() -> void:
	var n := 4096
	var ps: Array = ParticleSort.passes(n)
	assert_eq(ps[0][0], 0)
	assert_eq(ps[ps.size() - 1][0], 4)
	assert_lt(ps.size(), 12, "few dispatches for 4096")
	assert_lt(ParticleSort.passes(65536).size(), 40, "few dispatches for 65536")
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var keys := PackedInt64Array()
	for i in n:
		keys.append(0 if rng.randf() < 0.3 else rng.randi_range(1, 50000))
	var order := ParticleSort.sort(keys)
	assert_eq(order.size(), n)
	var ref := []
	for i in n:
		ref.append(Vector2i(keys[i], i))
	ref.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.x > b.x or (a.x == b.x and a.y < b.y))
	var same := true
	for i in n:
		if order[i] != (ref[i] as Vector2i).y:
			same = false
			break
	assert_true(same, "bitonic order == reference order (far first, dead last, ties by index)")
	var sh := FileAccess.get_file_as_string("res://addons/terra_water/shaders/particles/sort.glsl")
	assert_has(sh, "return a.x > b.x || (a.x == b.x && a.y < b.y);")
	assert_has(sh, "uint i = 2u * t - (t & (j - 1u));")
	var wp := FileAccess.get_file_as_string("res://addons/terra_water/shaders/water_particles.gdshader")
	assert_has(wp, "id = int(texelFetch(order_tex, ivec2(id % 256, id / 256), 0).r + 0.5);", "instances drawn in sorted order")
	assert_has(wp, "DIFFUSE_LIGHT += LIGHT_COLOR / PI * ATTENUATION * k;", "sun with shadow")
	assert_has(wp, "pa.xyz -= va.xyz * frame_dt;", "E1 motion vectors")
	assert_false(wp.contains("shadows_disabled"), "particles receive shadows")


## W25.5: капли, упавшие в воду, - кольца: собраны по клеткам, энергия 1/2 m v^2 с поправкой на незаписанные.
func test_w25_5_drop_rings() -> void:
	var d := PackedFloat32Array()
	for i in 20:
		d.append_array([10.0 + 0.1 * i, 5.0, 0.3, 8.0])
	for i in 5:
		d.append_array([100.0, 100.0 + 0.2 * i, 0.3, 4.0])
	var r: Array = SprayModel.drop_rings(d, 50)
	assert_eq(r.size(), 2)
	var a: Vector4 = r[0]
	assert_between(a.x, 10.0, 12.0)
	assert_near(a.y, 5.0, 1e-3)
	var e1 := 0.5 * SprayModel.parcel_mass(0.3) * 64.0 * 20.0 * 2.0
	assert_near(a.w, e1, e1 * 1e-3, "energy scaled by total / recorded")
	assert_gt(a.z, 0.3, "radius from spread")
	assert_gt(Ocean.splash_amplitude(a.z, a.w), 0.005, "a visible ripple")
	assert_eq(SprayModel.drop_rings(PackedFloat32Array(), 0).size(), 0)
	var many := PackedFloat32Array()
	for i in 40:
		many.append_array([i * 10.0, 0.0, 0.3, 6.0])
	assert_eq(SprayModel.drop_rings(many, 40).size(), 8, "max rings per frame")


func before_each() -> void:
	_new_ocean()


func after_each() -> void:
	if Ocean != null and is_instance_valid(Ocean):
		Ocean.free()
