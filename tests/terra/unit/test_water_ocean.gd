extends "res://tests/terra/framework/test_case.gd"
## WT0: TerraOcean (порт тестов Ocean Mariner): пресеты воды, плотность, ветер, сохранение состояния, выборка высоты (C++ и GDScript).
## Состояние Ocean раннер возвращает после набора; каждый тест начинает с Ocean.reset().

## WT0: модель моря - узел TerraOcean (в Mariner - автозагрузка Ocean): свой на каждый тест.
var Ocean: TerraOcean


func _make_ocean() -> void:
	if Ocean != null and is_instance_valid(Ocean):
		Ocean.free()
	Ocean = TerraOcean.new()
	add_child(Ocean)

var _json: Dictionary


func before_all() -> void:
	_json = JSON.parse_string(FileAccess.get_file_as_string(TerraOcean.PRESETS_PATH))


func before_each() -> void:
	_make_ocean()
	Ocean.reset()
	Ocean.paused = false


# ---------------- пресеты воды ----------------

func test_presets_loaded_from_json() -> void:
	Ocean._load_presets()
	var arr: Array = _json["presets"]
	var nu := TerraOcean.user_presets().size()     # WT11: свои пресеты (res://presets/my_water.json) - сверх встроенных
	assert_eq(Ocean.WATER_ORDER.size(), arr.size() + nu)
	assert_eq(Ocean.WATER_PRESETS.size(), arr.size() + nu, "preset ids must be unique")
	assert_eq(Ocean.WATER_ORDER[0], arr[0]["id"])
	assert_eq(Ocean.WATER_GROUPS.size(), (_json["groups"] as Array).size() + (1 if nu > 0 else 0))
	var p: Dictionary = Ocean.WATER_PRESETS["atlantic"]
	assert_true(p["deep"] is Color)
	assert_true(p["absorb"] is Vector3)


func test_groups_partition_presets() -> void:
	var n := 0
	for g in Ocean.WATER_GROUPS:
		var lst := Ocean.presets_in(str(g[0]))
		assert_gt(lst.size(), 0, "group %s is empty" % g[0])
		n += lst.size()
	assert_eq(n, Ocean.WATER_ORDER.size(), "every preset belongs to exactly one known group")
	assert_eq(Ocean.presets_in("nope"), [])


func test_set_water_preset() -> void:
	var v0 := Ocean.water_version
	var fired := [0]
	var cb := func(): fired[0] += 1
	Ocean.water_changed.connect(cb)
	Ocean.set_water_preset("baltic")
	assert_eq(Ocean.water_preset, "baltic")
	assert_eq(float(Ocean.water["clarity"]), 1.0)
	assert_eq(float(Ocean.water["turbidity"]), 1.0)
	assert_gt(Ocean.water_version, v0)
	assert_eq(fired[0], 1)
	Ocean.set_water_preset("no_such_preset")
	assert_eq(Ocean.water_preset, "baltic", "unknown id is ignored")
	Ocean.set_water("sand", 0.5)
	assert_eq(Ocean.water_preset, "custom")
	assert_eq(float(Ocean.water["sand"]), 0.5)
	assert_eq(float(Ocean.WATER_PRESETS["baltic"].get("sand", 0.0)) != 0.5, true, "preset table is not modified")
	Ocean.water_changed.disconnect(cb)


func test_preset_names_by_language() -> void:
	TranslationServer.set_locale("en")
	assert_eq(Ocean.preset_name("atlantic"), "Atlantic Ocean")
	TranslationServer.set_locale("ru")
	assert_eq(Ocean.preset_name("atlantic"), "Атлантический океан")
	TranslationServer.set_locale("uk")
	assert_eq(Ocean.preset_name("atlantic"), "Атлантичний океан")
	assert_eq(Ocean.preset_name("zzz"), "zzz")
	TranslationServer.set_locale("en")


# ---------------- плотность ----------------

func test_water_density_values() -> void:
	Ocean.set_water_preset("atlantic")
	assert_between(Ocean.water_density(), 1022.0, 1030.0, "ocean ~1025-1027")
	var fresh := ""
	for id in Ocean.WATER_ORDER:
		if float(Ocean.WATER_PRESETS[id]["salinity"]) < 0.5:
			fresh = id
			break
	assert_ne(fresh, "", "there is a fresh-water preset")
	Ocean.set_water_preset(fresh)
	assert_between(Ocean.water_density(), 995.0, 1001.0, "fresh water ~999 (%s)" % fresh)
	Ocean.set_water_preset("lemurian")
	assert_between(Ocean.water_density(), 1150.0, 1230.0, "brine 250 ppt ~1200")


func test_water_density_monotonic() -> void:
	var last := 0.0
	for s in [0.0, 5.0, 10.0, 35.0, 100.0, 250.0]:
		Ocean.set_water("salinity", s)
		assert_gt(Ocean.water_density(), last, "density grows with salinity")
		last = Ocean.water_density()
	Ocean.set_water("salinity", 35.0)
	Ocean.set_water("temp", 4.0)
	var cold := Ocean.water_density()
	Ocean.set_water("temp", 30.0)
	assert_lt(Ocean.water_density(), cold, "warm water is lighter")


func test_all_presets_sane_density_visibility() -> void:
	for id in Ocean.WATER_ORDER:
		Ocean.set_water_preset(id)
		assert_between(Ocean.water_density(), 955.0, 1260.0, id)     # горячие озёра (90 °C) ~965, Мёртвое море ~1250
		var vis := Ocean.water_visibility()
		assert_between(vis, 0.05, 200.0, "%s visibility" % id)


func test_set_water_visibility() -> void:
	Ocean.set_water_preset("atlantic")
	for m in [5.0, 20.0]:
		Ocean.set_water_visibility(m)
		assert_near(Ocean.water_visibility(), m, m * 0.02, "visibility %s m" % m)
	assert_eq(Ocean.water_preset, "custom")


func test_water_look_blends_to_target() -> void:
	Ocean.water_look()
	Ocean.set_water_preset("huanghe")
	assert_lt(Ocean._look_t, 1.0, "change starts a blend")
	for i in 300:
		Ocean._water_step(1.0 / 60.0)
	assert_near(Ocean._look_t, 1.0)
	assert_deep_eq(Ocean.water_look(), Ocean._water_target(), 1e-4)


# ---------------- ветер и волны ----------------

func test_set_beaufort_clamps_and_signals() -> void:
	var got := [-1.0]
	var cb := func(v: float): got[0] = v
	Ocean.beaufort_changed.connect(cb)
	Ocean.set_beaufort(25.0)
	assert_eq(Ocean.beaufort, 20.0)
	assert_eq(got[0], 20.0)
	Ocean.set_beaufort(-3.0)
	assert_eq(Ocean.beaufort, 0.0)
	Ocean.beaufort_changed.disconnect(cb)


func test_wave_height_grows_with_wind() -> void:
	var last := -1.0
	for b in range(0, 13):
		Ocean.set_beaufort(b)
		var hs := Ocean.target_hs()
		assert_true(hs >= last - 1e-6, "Hs must not drop as wind grows (B%d)" % b)
		assert_true(hs <= 20.0)
		last = hs
	Ocean.set_depth(4.0)
	assert_true(Ocean.target_hs() <= 0.55 * 4.0 + 1e-6, "shallow water limits Hs")
	Ocean.set_wave_height(3.0)
	assert_eq(Ocean.target_hs(), 2.2)


func test_wind_from_roundtrip() -> void:
	for b in [0.0, 45.0, 90.0, 135.0, 180.0, 225.0, 270.0, 359.0]:
		Ocean.set_wind_from(b)
		assert_near(Ocean.wind_from_target_deg(), b, 0.01, "bearing %s" % b)


func test_wind_shift_turns_old_sea_into_swell() -> void:
	Ocean.set_beaufort(8.0)
	assert_eq(Ocean.swell_boost, 0.0)
	var hs := Ocean.significant_height()
	Ocean.set_wind_from(fposmod(Ocean.wind_from_deg() + 90.0, 360.0))
	assert_near(Ocean.swell_boost, hs * 0.7, 1e-3)
	# малый поворот зыбь не создаёт
	Ocean.reset()
	Ocean.set_wind_from(fposmod(Ocean.wind_from_deg() + 10.0, 360.0))
	assert_eq(Ocean.swell_boost, 0.0)


func test_wind_turns_gradually() -> void:
	var from0 := Ocean.wind_from_deg()
	Ocean.set_wind_from(fposmod(from0 + 60.0, 360.0))
	Ocean._physics_process(1.0)
	var turned := absf(wrapf(Ocean.wind_from_deg() - from0, -180.0, 180.0))
	assert_near(turned, rad_to_deg(Ocean.wind_turn_rate), 0.05, "turn rate 2 deg/s")


func test_save_load_state_roundtrip() -> void:
	Ocean.set_beaufort(10.5)
	Ocean.set_wind_from(200.0)
	Ocean.set_depth(35.0)
	Ocean.set_wave_height(6.0)
	Ocean.set_water_preset("black_sea" if Ocean.WATER_PRESETS.has("black_sea") else "baltic")
	Ocean.set_water("sand", 0.3)
	Ocean.wave_spread = 6.0
	Ocean.chop_scale = 1.7
	Ocean.foam_scale = 0.4
	Ocean.foam_persistence = 1.8
	Ocean.time = 1234.5
	Ocean.paused = true
	var s := Ocean.save_state()
	# как SaveGame: через JSON.from_native / to_native
	var txt := JSON.stringify(JSON.from_native(s))
	var back = JSON.to_native(JSON.parse_string(txt))
	Ocean.reset()
	Ocean.foam_persistence = 1.0
	Ocean.load_state(back)
	assert_deep_eq(Ocean.save_state(), s, 1e-4)
	assert_near(Ocean.foam_persistence, 1.8)
	assert_near(Ocean.wind_from_deg(), 200.0, 0.01, "wind is turned at once")
	assert_true(Ocean.paused)
	assert_false(Ocean._amps_differ(), "waves are built up at once")
	assert_eq(Ocean._look_t, 1.0, "water has no blend after load")


func test_load_state_tolerates_partial() -> void:
	Ocean.load_state({})
	assert_eq(Ocean.beaufort, 5.0)
	assert_eq(Ocean.water_preset, "atlantic")
	Ocean.load_state({"beaufort": 99, "depth": -5})
	assert_eq(Ocean.beaufort, 20.0)
	assert_eq(Ocean.depth, 0.5)


func test_reset_restores_defaults() -> void:
	Ocean.set_beaufort(2.0)
	Ocean.set_water_preset("baltic")
	Ocean.paused = true
	Ocean.set_depth(10.0)
	Ocean.reset()
	assert_eq(Ocean.beaufort, 5.0)
	assert_eq(Ocean.water_preset, "atlantic")
	assert_false(Ocean.paused)
	assert_eq(Ocean.depth, 4000.0)


func test_storm_and_current_beaufort() -> void:
	Ocean.set_beaufort(0.0)
	for i in Ocean.TOTAL_WAVES:
		Ocean.amp[i] = Ocean.amp_target[i]
	assert_lt(Ocean.storm(), 0.1, "calm (only the base swell left)")
	Ocean.set_beaufort(12.0)
	for i in Ocean.TOTAL_WAVES:
		Ocean.amp[i] = Ocean.amp_target[i]
	assert_gt(Ocean.current_beaufort(), 9.0)
	assert_near(Ocean.storm(), 1.0, 0.15)


func test_core_and_gdscript_sampling_agree() -> void:
	if Ocean.core == null:
		return skip("no shipcore GDExtension - GDScript path only")
	if Ocean.fft_active():
		return skip("FFT sea is active (needs RenderingDevice) - compares Gerstner only")
	Ocean.set_beaufort(9.0)
	Ocean.time = 77.0
	Ocean._push_core()
	var worst := 0.0
	for p in [Vector2(0, 0), Vector2(13.7, -42.1), Vector2(-250, 380), Vector2(900, 15), Vector2(3000, -2000)]:
		Ocean.use_core = true
		Ocean.sample(p.x, p.y)
		var hc := Ocean.out_height
		var vc := Ocean.out_velocity
		Ocean.use_core = false
		Ocean.sample(p.x, p.y)
		worst = maxf(worst, absf(hc - Ocean.out_height))
		assert_near(vc, Ocean.out_velocity, 0.02, "particle velocity at %s" % p)
	Ocean.use_core = true
	assert_lt(worst, 0.01, "C++ and GDScript heights differ by %f m" % worst)


func test_calm_sea_is_flat() -> void:
	Ocean.set_beaufort(0.0)
	for i in Ocean.TOTAL_WAVES:
		Ocean.amp[i] = 0.0
		Ocean.amp_target[i] = 0.0
	Ocean._update_q()
	Ocean._push_core()
	for p in [Vector2(0, 0), Vector2(100, 50)]:
		assert_near(Ocean.get_height(p.x, p.y), Ocean.sea_level, 1e-4)

