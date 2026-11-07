extends "res://tests/framework/test_case.gd"
## CL (переработка облаков): свет облаков CloudLight - атмосфера по функции Чепмена против интеграла, солнце на
## высоте облаков на закате (тёплое, облака на высоте освещены после захода у земли), тёплый оттенок облака на
## закате и нейтральный днём, потолок темноты (толстая сплошная облачность - не ночь: облако и свет сцены выше
## порога), отсутствие скачков при смене покрытия и времени (в том числе через переход солнце -> луна), новые
## настройки TerraSky (униформы cl_lit, параметры кадра CloudRenderer), шейдер марша собирается.

const LUM := Vector3(0.2126, 0.7152, 0.0722)


static func _sun(el_deg: float, az_deg := 180.0) -> Vector3:
	var e := deg_to_rad(el_deg)
	var a := deg_to_rad(az_deg)
	return Vector3(sin(a) * cos(e), sin(e), -cos(a) * cos(e)).normalized()


static func _lit(el: float, over := {}) -> PackedVector4Array:
	var sd := _sun(el)
	var s := {"sun_dir": sd, "moon_dir": Vector3(0, -1, 0), "light_dir": sd if sd.y > -0.08 else Vector3(0, -1, 0)}
	s.merge(over, true)
	return CloudLight.pack(s)


static func _v3(v: Vector4) -> Vector3:
	return Vector3(v.x, v.y, v.z)


## Свет точки облака на CPU (как cl_march): солнце на высоте h с толщей od к нему + окружающий (доля up сверху).
static func _cloud(lit: PackedVector4Array, sd: Vector3, h: float, od: float, cos_t: float, up: float, ak := 1.0) -> Vector3:
	var sunc := _v3(lit[0]) * CloudLight.transmittance(h, sd.y)
	var f := CloudLight.sun_factor(od, cos_t, 0.03, lit)
	var amb := (_v3(lit[2]) + _v3(lit[1]) * 0.1).lerp(_v3(lit[1]), up * up * (3.0 - 2.0 * up))
	amb *= lit[4].w * ak
	return CloudLight.apply_floor(sunc * f + amb, CloudLight.floor_color(lit, sunc))


## Толща к светилу численно (сфера, 4000 шагов) - для проверки приближения Чепмена.
static func _od_num(h: float, mu: float, hs: float) -> float:
	var o := Vector2(0.0, CloudLight.R_E + h)
	var d := Vector2(sqrt(maxf(1.0 - mu * mu, 0.0)), mu)
	var dt := 400.0
	var s := 0.0
	for i in 4000:
		var p := o + d * (dt * (float(i) + 0.5))
		var r := p.length()
		if r < CloudLight.R_E:
			return INF
		s += exp(-(r - CloudLight.R_E) / hs) * dt
	return s


func test_chapman_matches_integral() -> void:
	for hs in [CloudLight.H_R, CloudLight.H_M]:
		for h in [0.0, 1500.0, 5000.0]:
			for mu in [1.0, 0.3, 0.05, 0.0, -0.01]:
				var n := _od_num(h, mu, hs)
				if not is_finite(n) or n < hs * 0.01:
					continue
				var a: float = hs * CloudLight.chapman(CloudLight.R_E / hs, h / hs, mu)
				assert_between(a / n, 0.78, 1.12, "Chapman H=%d h=%d mu=%.2f: %.0f vs %.0f" % [hs, h, mu, a, n])
	# под горизонтом луч упирается в Землю - толща огромна (земная тень), но конечна
	var deep := CloudLight.light_tau(1000.0, -0.3)
	assert_true(is_finite(deep.x) and deep.x > 50.0, "earth shadow")


func test_sun_at_cloud_height_on_sunset() -> void:
	# солнце 2°: у облака на 1.3 км свет оранжевый (r > g > b), на 9 км - ярче и белее
	var mu := sin(deg_to_rad(2.0))
	var t13 := CloudLight.transmittance(1300.0, mu)
	var t9 := CloudLight.transmittance(9000.0, mu)
	assert_gt(t13.x, t13.y * 2.0, "orange at 1.3 km")
	assert_gt(t13.y, t13.z * 3.0, "and not purple")
	assert_gt(t9.dot(LUM), t13.dot(LUM) * 1.5, "higher - brighter")
	# солнце -2°: у земли село, Ci на 9 км ещё освещены (красные), облака на 1.3 км - в тени Земли
	var mu2 := sin(deg_to_rad(-2.0))
	assert_lt(CloudLight.transmittance(0.0, mu2).x, 1e-4, "set at the ground")
	assert_lt(CloudLight.transmittance(1300.0, mu2).x, 0.01, "low clouds in the earth shadow")
	var hi := CloudLight.transmittance(9000.0, mu2)
	assert_gt(hi.x, 0.1, "cirrus still lit after sunset")
	assert_gt(hi.x, hi.z * 20.0, "and red")


func test_cloud_hue_warm_on_sunset_neutral_at_noon() -> void:
	# закат 3°: и освещённая сторона, и тень облака на 1.5 км - тёплые; растекается и вдали от солнца (90°)
	var sd := _sun(3.0)
	var lit := _lit(3.0)
	for cos_t in [0.95, 0.5, 0.0, -0.7]:
		var lit_side := _cloud(lit, sd, 1500.0, 0.5, cos_t, 0.7)
		assert_gt(lit_side.x, lit_side.z * 2.0, "warm at cos %.2f: %s" % [cos_t, str(lit_side)])
		assert_gt(lit_side.x, lit_side.y * 1.25, "orange, not yellow-white at cos %.2f" % cos_t)
	var shade := _cloud(lit, sd, 1500.0, 40.0, 0.0, 0.2, 0.5)
	assert_gt(shade.x, shade.z * 1.3, "shadow side warm too: %s" % str(shade))
	# днём - почти белое (оттенок не больше 25 %)
	var noon := _cloud(_lit(55.0), _sun(55.0), 1500.0, 0.5, 0.0, 0.7)
	assert_between(noon.x / noon.z, 0.75, 1.25, "neutral at noon: %s" % str(noon))
	# ручка «тёплый закат» насыщает: при 0 - менее оранжево
	var cold := _cloud(_lit(3.0, {"opts": {"warm": 0.0}}), sd, 1500.0, 0.5, 0.5, 0.7)
	var warm := _cloud(lit, sd, 1500.0, 0.5, 0.5, 0.7)
	assert_gt(warm.x / warm.z, cold.x / cold.z * 0.999, "warm knob does not make it colder")


func test_dark_ceiling_overcast_not_night() -> void:
	# сплошная тяжёлая облачность днём: толщина без предела - облако не темнее порога (CL2: порог на весь свет точки)
	var sd := _sun(40.0)
	var clear := _lit(40.0)
	var zen := CloudLight.sky_radiance(Vector3.UP, sd, 18.0, 9.0).dot(LUM)
	var lit := _lit(40.0, {"cover": 1.0, "storm": 0.85, "sun_k": 0.15})
	var fc := CloudLight.floor_color(lit, _v3(lit[0]) * CloudLight.transmittance(700.0, sd.y))
	var thick := _cloud(lit, sd, 700.0, 1e5, 0.0, 0.0, 0.0).dot(LUM)
	var mid := _cloud(lit, sd, 700.0, 300.0, 0.0, 0.0, 0.0).dot(LUM)
	assert_gt(thick, fc.dot(LUM) * 0.999, "not below the floor at any thickness")
	assert_near(thick, _cloud(lit, sd, 700.0, 1e7, 0.0, 0.0, 0.0).dot(LUM), 1e-4, "thickness-independent floor")
	assert_gt(_cloud(lit, sd, 700.0, 30.0, 0.0, 0.0, 0.0).dot(LUM), mid * 0.999, "thinner - not darker")
	var base := _cloud(lit, sd, 700.0, 1e5, 0.0, 0.0, 1.0 / (1.0 + 2.4))
	assert_gt(base.dot(LUM), zen * 0.3, "Ns base vs clear zenith (%.3f vs %.3f) - grey, not night" % [base.dot(LUM), zen])
	# окружающий облака - не провал в ночь (от неба, при сплошной - серее)
	assert_gt(_v3(lit[1]).dot(LUM), _v3(clear[1]).dot(LUM) * 0.5, "ambient above kept")
	# потолок управляем: 0 - темнее, больше - светлее
	var l0 := _lit(40.0, {"cover": 1.0, "opts": {"floor": 0.0}})
	var l5 := _lit(40.0, {"cover": 1.0, "opts": {"floor": 0.5}})
	var l1 := _lit(40.0, {"cover": 1.0})
	var b0 := _cloud(l0, sd, 700.0, 1e5, 0.0, 0.0, 0.3).dot(LUM)
	var b1 := _cloud(l1, sd, 700.0, 1e5, 0.0, 0.0, 0.3).dot(LUM)
	var b5 := _cloud(l5, sd, 700.0, 1e5, 0.0, 0.0, 0.3).dot(LUM)
	assert_lt(b0, b1, "floor 0 - darker")
	assert_gt(b5, b1, "floor 0.5 - lighter")


func test_relief_shadow_contrast_kept() -> void:
	# CL2: тень клубов (толща к солнцу 15-40) заметно темнее освещённой вершины (0.5) - потолок темноты и диффузия не
	# сглаживают её в один тон; предел подтягивает только самое тёмное, светлее порога - почти без изменений
	var sd := _sun(55.0)
	var lit := _lit(55.0, {"cover": 0.4})
	var dome := _cloud(lit, sd, 1800.0, 0.5, 0.0, 1.0, 1.0).dot(LUM)
	var crev := _cloud(lit, sd, 1800.0, 15.0, 0.0, 0.8, 0.5).dot(LUM)
	var base := _cloud(lit, sd, 1300.0, 40.0, 0.0, 0.0, 0.5).dot(LUM)
	assert_gt(dome / crev, 2.5, "dome vs crevice %.2f / %.2f" % [dome, crev])
	assert_gt(dome / base, 4.0, "dome vs shaded base %.2f / %.2f" % [dome, base])
	var sunc := _v3(lit[0]) * CloudLight.transmittance(1300.0, sd.y)
	var fc := CloudLight.floor_color(lit, sunc)
	var bright := fc * 3.0
	assert_lt((CloudLight.apply_floor(bright, fc) - bright).dot(LUM), fc.dot(LUM) * 0.05, "floor soft above it")
	# сплошные Sc: тоньше вдвое - заметно светлее снизу (рисунок толщи, а не один тон)
	var lo := _lit(55.0, {"cover": 1.0})
	var thin := _cloud(lo, sd, 1300.0, 10.0, 0.0, 0.0, 0.4).dot(LUM)
	var thick := _cloud(lo, sd, 1300.0, 25.0, 0.0, 0.0, 0.4).dot(LUM)
	assert_gt(thin / thick, 1.4, "Sc thin vs thick from below %.2f / %.2f" % [thin, thick])


func test_no_jump_on_cover_change() -> void:
	var prev := PackedVector4Array()
	var worst := 0.0
	for i in 101:
		var c := i / 100.0
		var lit := _lit(30.0, {"cover": c, "storm": c * 0.5, "sun_k": lerpf(1.0, 0.15, c * c)})
		if not prev.is_empty():
			for k in 6:
				var a := _v3(prev[k]).length()
				var b := _v3(lit[k]).length()
				worst = maxf(worst, absf(b - a) / maxf(maxf(a, b), 0.05))
		prev = lit
	assert_lt(worst, 0.04, "1 %% of cover changes cloud light by < 4 %% (worst %.3f)" % worst)


func test_no_jump_over_twilight_and_moon_switch() -> void:
	# солнце от 10° до -10° по 0.1°: свет облака на 9 км и окружающий - без скачков (переход к луне на -4.6°)
	var prev_e := -1.0
	var prev_a := -1.0
	var worst_e := 0.0
	var worst_a := 0.0
	var e_day := _v3(_lit(10.0)[0]).dot(LUM) * CloudLight.transmittance(9000.0, _sun(10.0).y).dot(LUM)
	for i in 201:
		var el := 10.0 - i * 0.1
		var sd := _sun(el)
		var lit := _lit(el)
		var e := _v3(lit[0]).dot(LUM) * (CloudLight.transmittance(9000.0, sd.y).dot(LUM) if lit[0].w > 0.5 else 1.0)
		var a := _v3(lit[1]).dot(LUM)
		if prev_e >= 0.0:
			worst_e = maxf(worst_e, absf(e - prev_e) / e_day)
			worst_a = maxf(worst_a, absf(a - prev_a) / maxf(maxf(a, prev_a), 0.02))
		prev_e = e
		prev_a = a
	assert_lt(worst_e, 0.05, "sun on cirrus: < 5 %% of the day level per 0.1° (worst %.3f)" % worst_e)
	assert_lt(worst_a, 0.12, "ambient: no jump (worst %.3f)" % worst_a)


func test_sky_params_and_uniforms() -> void:
	var root := Node3D.new()
	add_child(root)
	var we := WorldEnvironment.new()
	we.environment = Environment.new()
	root.add_child(we)
	var sky := TerraSky.new()
	sky.time_of_day = 12.0
	sky.paused = true
	sky.world_environment = NodePath("../" + str(we.name))
	root.add_child(sky)
	sky.apply_preset("fair")
	sky.update_now()
	var lit: PackedVector4Array = sky.sky_mat.get_shader_parameter("cl_lit")
	assert_eq(lit.size(), CloudLight.LIT_VEC4, "cl_lit uniform")
	assert_eq((sky.cloud_params()["lit"] as PackedVector4Array).size(), CloudLight.LIT_VEC4, "and for CloudRenderer")
	assert_near(lit[1].w, sky.cloud_floor, 1e-5, "floor in uniforms")
	for k in CloudLight.DEFAULTS:
		assert_true(sky.cloud_look().has(k), "look key " + k)
	sky.cloud_floor = 0.4
	sky.cloud_relief = 1.5
	sky.cloud_powder = 0.0
	sky.update_now()
	lit = sky.sky_mat.get_shader_parameter("cl_lit")
	assert_near(lit[1].w, 0.4, 1e-5, "floor changed")
	assert_near(lit[6].z, 1.5, 1e-5, "relief")
	assert_near(lit[2].w, 0.0, 1e-5, "powder")
	# сплошная облачность днём: свет сцены не проваливается в ночь
	var e_clear := sky.sun_light().light_energy
	var a_clear := sky.ambient_color_linear().dot(LUM)
	sky.apply_preset("rain_ns")
	sky.update_now()
	assert_gt(sky.sun_light().light_energy, e_clear * 0.08, "overcast sun light kept above the floor")
	assert_gt(sky.ambient_color_linear().dot(LUM), a_clear * 0.5, "ambient not night")
	var lo: PackedVector4Array = sky.sky_mat.get_shader_parameter("cl_lit")
	assert_gt(_v3(lo[2]).dot(LUM), 0.05, "cloud underside ambient under overcast")
	root.free()


func test_march_shader_compiles_and_layout() -> void:
	var f: RDShaderFile = load("res://addons/terra_sky/shaders/clouds/clouds_march.glsl")
	assert_not_null(f, "march shader")
	if f != null:
		assert_eq(f.get_spirv().compile_error_compute, "", "march compiles")
	var src := FileAccess.get_file_as_string("res://addons/terra_sky/shaders/clouds/clouds_march.glsl")
	assert_true(("vec4 lit[%d];" % CloudLight.LIT_VEC4) in src, "Params.lit size = LIT_VEC4")
	var sky := FileAccess.get_file_as_string("res://addons/terra_sky/shaders/terra_sky.gdshader")
	assert_true(("uniform vec4 cl_lit[%d];" % CloudLight.LIT_VEC4) in sky, "sky cl_lit size = LIT_VEC4")
	assert_eq(CloudRenderer.PARAM_FLOATS, 32 + 8 * 4 + 36 * 4 + CloudLight.LIT_VEC4 * 4, "uniform buffer size")
