extends "res://tests/framework/test_case.gd"
## Панель «Погода и вода» (TerraWeatherSimPanel - перенос панели Weather Simulation Mariner, test_weather_panel.gd):
## set_value (вызовы из JS) -> мир -> get_state (обратно в JS) на малой сцене: TerraOcean + TerraWeather + TerraSky
## (без мира Фудзи). RmlUi-документ грузится (JS работает), но не рисуется (headless).



var _root: Node3D
var _sky: TerraSky
var _ocean: TerraOcean
var _w: TerraWeather
var wp: TerraWeatherSimPanel


func before_each() -> void:
	_root = Node3D.new()
	add_child(_root)
	var we := WorldEnvironment.new()
	we.name = "Env"
	we.environment = Environment.new()
	we.environment.fog_enabled = true
	_root.add_child(we)
	_sky = TerraSky.new()
	_sky.name = "Sky"
	_sky.latitude = 35.36
	_sky.longitude = 138.73
	_sky.day_of_year = 95
	_sky.year = 2026
	_sky.time_of_day = 13.0
	_sky.paused = true
	_sky.world_environment = NodePath("../Env")
	_root.add_child(_sky)
	_ocean = TerraOcean.new()
	_ocean.name = "Ocean"
	_ocean.water_preset = "japan"
	_root.add_child(_ocean)
	_w = TerraWeather.new()
	_w.name = "Weather"
	_w.sky = NodePath("../Sky")
	_w.ocean = NodePath("../Ocean")
	_w.world_environment = NodePath("../Env")
	_root.add_child(_w)
	_w.update(0.0, true)
	wp = TerraWeatherSimPanel.new()
	wp.save_palette = false
	_root.add_child(wp)
	wp.bind(_w, _ocean, _sky)


func after_each() -> void:
	if is_instance_valid(wp):
		wp.close()
	if _sky:
		_sky.palette.apply_palette("physics")
		_sky.palette.dirty = false
	if is_instance_valid(_root):
		_root.free()
	TerraWater.default_beaufort = 3.0
	TerraWater.default_wind_from = 225.0
	TerraSnow.set_weather(0.0, 0.0)


func _st() -> Dictionary:
	return wp.get_state()


func test_panel_created() -> void:
	if not TerraWeatherSimPanel.available():
		skip("no RmlView (shipcore)")
		return
	assert_not_null(wp.view, "RmlView in the panel")
	assert_true(bool(wp.view.call("eval_js", "ready")), "document loaded, JS ready")
	assert_true(bool(_st()["has_ocean"]) and bool(_st()["has_weather"]) and bool(_st()["has_sky"]))


func test_state_has_all_keys_js_reads() -> void:
	# все ключи, которые weather_sim.js берёт из refresh(state)
	var js := FileAccess.get_file_as_string("res://addons/terra_weather/ui/weather_sim.js")
	var i0 := js.find("function refreshInner(s)")
	if not assert_true(i0 >= 0, "weather_sim.js: refreshInner(s) not found"):
		return
	var i1 := js.find("\nfunction ", i0 + 10)
	js = js.substr(i0, i1 - i0 if i1 > 0 else -1)
	var st := _st()
	var re := RegEx.create_from_string("\\bs\\.([a-z_]+)\\b")
	var missing := []
	for m in re.search_all(js):
		var k := m.get_string(1)
		if not st.has(k) and not k in missing:
			missing.append(k)
	assert_eq(missing, [], "keys read by weather_sim.js but absent in get_state()")


func test_rml_has_every_js_label() -> void:
	# у каждого ползунка из LABELS - элемент и подпись значения фиксированной ширины (<span class="wval" id="..._val">)
	var rml := FileAccess.get_file_as_string("res://addons/terra_weather/ui/weather_sim.rml")
	var js := FileAccess.get_file_as_string("res://addons/terra_weather/ui/weather_sim.js")
	var i0 := js.find("const LABELS = {")
	var i1 := js.find("\n};", i0)
	var re := RegEx.create_from_string("\\b([a-z_]+):")
	for m in re.search_all(js.substr(i0 + 16, i1 - i0 - 16)):
		var id := m.get_string(1)
		assert_true(rml.contains('id="%s"' % id), "element %s" % id)
		if not (id.begins_with("sk_") and id.length() == 5):
			assert_true(rml.contains('id="%s_val"' % id), "value label %s_val" % id)
	assert_false(rml.contains("isl_"), "no island generator (Mariner ship mode)")
	assert_false(rml.contains("wv_wake"), "no ship wake")


func test_state_json_safe() -> void:
	# состояние уходит в JS - только простые типы
	var st := _st()
	for k in st:
		var t := typeof(st[k])
		assert_true(t in [TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING, TYPE_STRING_NAME], "%s has type %s" % [k, type_string(t)])


func test_time_and_place() -> void:
	wp.set_value("tod", 30.0)
	assert_near(float(_st()["tod"]), 23.999)
	wp.set_value("tod", 6.5)
	assert_near(float(_st()["tod"]), 6.5)
	assert_near(_sky.time_of_day, 6.5, 1e-6, "sky clock")
	wp.set_value("doy", 400)
	assert_eq(int(_st()["doy"]), 365)
	wp.set_value("lat", 95.0)
	assert_near(float(_st()["lat"]), 89.5)
	wp.set_value("lon", -33.0)
	assert_near(float(_st()["lon"]), -33.0)
	assert_eq(int(_st()["zone"]), -2)
	assert_near(_w.place().y, -33.0, 1e-6, "weather place follows the sky")
	wp.set_value("tscale", 600)
	assert_eq(int(_st()["tscale"]), 600)
	for k in [["st_gain", 150.0], ["mw_gain", 50.0]]:
		wp.set_value(k[0], k[1])
		assert_near(float(_st()[k[0]]), k[1], 1e-3, k[0])
	wp.set_value("sun_size", 3.5)
	assert_near(_sky.sun_size, 3.5, 1e-6)
	wp.set_value("st_lines", true)
	assert_true(_sky.show_constellations)
	assert_between(float(_st()["moon"]), 0.0, 1.0)


func test_temperature_and_humidity_auto() -> void:
	wp.set_value("temp", 12.0)
	var st := _st()
	assert_near(float(st["temp"]), 12.0, 1e-3)
	assert_false(st["temp_auto"])
	assert_true(_w.is_pinned("temp"), "manual = weather pin")
	wp.set_value("temp_auto", true)
	assert_true(_st()["temp_auto"])
	assert_false(_w.is_pinned("temp"))
	wp.set_value("hum", 55)
	assert_near(float(_st()["hum"]), 55.0, 1.0, "rh pin (dew point from it)")
	assert_false(_st()["hum_auto"])
	wp.set_value("temp", 25.0)
	assert_near(float(_st()["hum"]), 55.0, 1.0, "humidity holds when temperature changes")
	wp.set_value("hum_auto", true)
	assert_true(_st()["hum_auto"])
	assert_false(_w.is_pinned("rh"))


func test_wind_mapping() -> void:
	for ms in [0.0, 5.0, 17.2, 32.7]:
		wp.set_value("wind", ms)
		assert_near(float(_st()["wind"]), ms, 0.01, "wind %s m/s" % ms)
		assert_near(_ocean.wind_speed(), ms, 0.2, "sea wind from the weather pin")
	assert_false(_st()["wind_auto"])
	wp.set_value("wdir", 135.0)
	assert_near(float(_st()["wdir"]), 135.0, 0.01)
	assert_near(_ocean.wind_from_target_deg(), 135.0, 0.5, "sea turns")
	wp.set_value("wind_auto", true)
	assert_true(_st()["wind_auto"])
	assert_false(_w.is_pinned("wind") or _w.is_pinned("wind_dir"))


func test_wind_without_weather() -> void:
	wp.bind(null, _ocean, _sky)
	wp.set_value("wind", 17.2)
	assert_near(_ocean.wind_speed(), 17.2, 0.01, "no weather - straight to the sea")
	assert_false(_st()["wind_auto"])
	wp.set_value("temp", -14.0)
	assert_false(_ocean.air_from_weather)
	assert_near(float(_ocean.air()[0]), -14.0, 1e-6, "no weather - sea air by hand")
	assert_eq(str(_st()["pkind_now"]), "")


func test_water_temperature_slider() -> void:
	wp.set_value("w_preset", "atlantic")
	var st := _st()
	assert_near(float(st["w_temp"]), 16.0, 1e-6)
	assert_true(st["w_temp_auto"])
	assert_near(float(st["w_tf"]), -1.91, 0.01)
	for k in ["w_trend", "w_bloom", "fog_regime", "fog_amt", "fog_h", "fog_vis"]:
		assert_true(st.has(k), k)
	wp.set_value("w_temp", 27.3)
	st = _st()
	assert_near(float(st["w_temp"]), 27.3, 1e-6)
	assert_false(st["w_temp_auto"])
	assert_eq(str(st["w_preset"]), "custom")
	assert_lt(float(st["w_rho"]), 1025.0, "warm water is lighter")
	wp.set_value("w_temp", -10.0)
	assert_near(float(_st()["w_temp"]), -1.9, 0.051, "clamped at the freezing point")
	wp.set_value("w_temp_auto", true)
	assert_true(_ocean.water_temp_auto)


func test_water_heat_from_weather() -> void:
	# температура воды «авто»: погода - источник притока тепла моря (как StormFX.water_forcing Mariner)
	assert_true(_ocean.heat_forcing.is_valid(), "weather set the sea's heat forcing")
	var f: Dictionary = _ocean.heat_forcing.call()
	for k in ["t_air", "rh", "wind", "sun", "cloud", "time_scale"]:
		assert_true(f.has(k), k)
	assert_eq(float(f["time_scale"]), 0.0, "sky clock paused - water does not warm")
	_sky.paused = false
	assert_eq(float(_ocean.heat_forcing.call()["time_scale"]), 1.0)


func test_waves_and_depth() -> void:
	wp.set_value("wave", 4.5)
	var st := _st()
	assert_near(float(st["wave"]), 4.5)
	assert_false(st["wave_auto"])
	wp.set_value("wave", 50.0)
	assert_near(float(_st()["wave"]), 20.0)
	wp.set_value("wave_auto", true)
	assert_true(_st()["wave_auto"])
	wp.set_value("depth", 0.0)
	assert_near(float(_st()["depth"]), 1.0)
	wp.set_value("depth", 120.0)
	assert_near(float(_st()["depth"]), 120.0)
	wp.set_value("fetch", 25.0)
	assert_near(float(_st()["fetch"]), 25.0)
	wp.set_value("fetch", -3.0)
	assert_eq(float(_st()["fetch"]), 0.0)


func test_wave_shape_percent_sliders() -> void:
	var cases := {"wv_cross": [30, 30.0], "wv_chop": [150, 150.0], "wv_foam": [500, 300.0], "wv_wcap": [80, 80.0],
		"wv_fdet": [120, 120.0], "wv_body": [250, 250.0], "wv_form": [200, 100.0], "wv_fpers": [150, 150.0],
		"wv_swell": [200, 200.0], "wv_facet": [50, 50.0], "wv_lean": [150, 150.0]}
	for k in cases:
		wp.set_value(k, cases[k][0])
		assert_near(float(_st()[k]), cases[k][1], 1e-3, k)
	wp.set_value("wv_spread", 7.0)
	assert_near(float(_st()["wv_spread"]), 7.0)
	wp.set_value("rg_auto", true)
	assert_true(_ocean.rogue_auto)


func test_water_preset_and_group() -> void:
	wp.set_value("w_preset", "baltic")
	var st := _st()
	assert_eq(st["w_preset"], "baltic")
	assert_eq(st["w_group"], str(TerraOcean.WATER_PRESETS["baltic"]["group"]))
	assert_near(float(st["w_rho"]), _ocean.water_density())
	assert_near(float(st["w_sal"]), float(TerraOcean.WATER_PRESETS["baltic"]["salinity"]))
	wp.set_value("w_sal", 12.0)
	assert_eq(str(_st()["w_group"]), str(TerraOcean.WATER_PRESETS["baltic"]["group"]), "custom keeps the base group")


func test_water_sliders() -> void:
	wp.set_value("w_preset", "atlantic")
	wp.set_value("w_sal", 12.0)
	var st := _st()
	assert_eq(st["w_preset"], "custom")
	assert_near(float(st["w_sal"]), 12.0)
	for k in ["w_turb", "w_sand", "w_plank", "w_algae", "w_tannin", "w_patch"]:
		wp.set_value(k, 40)
		assert_near(float(_st()[k]), 40.0, 1e-3, k)
	wp.set_value("w_vis", 8.0)
	assert_near(float(_st()["w_vis"]), 8.0, 0.2)


func test_water_color_hsv() -> void:
	wp.set_value("w_preset", "atlantic")
	wp.set_value("w_sh", 120)
	wp.set_value("w_ss", 60)
	wp.set_value("w_sv", 30)
	var st := _st()
	assert_near(float(st["w_sh"]), 120.0, 1.0)
	assert_near(float(st["w_ss"]), 60.0, 1.0)
	assert_near(float(st["w_sv"]), 30.0, 1.0)
	assert_true(str(st["w_sw_surf"]).begins_with("#"))
	wp.set_value("w_uh", 200)
	assert_near(float(_st()["w_uh"]), 200.0, 1.0)


func test_water_presets_for_js() -> void:
	var d := wp.water_presets()
	assert_eq((d["groups"] as Array).size(), TerraOcean.WATER_GROUPS.size())
	var n := 0
	for g in d["presets"]:
		var lst: Array = d["presets"][g]
		n += lst.size()
		for i in range(1, lst.size()):
			assert_true(str(lst[i - 1][1]).naturalnocasecmp_to(str(lst[i][1])) <= 0, "%s sorted at %d" % [g, i])
	assert_eq(n, TerraOcean.WATER_ORDER.size())
	assert_eq(str(d["groups"][0][1]), str(TerraOcean.WATER_GROUPS[0][2]), "group names in Russian")


func test_rain_modes() -> void:
	wp.set_value("rain", 7.0)
	assert_true(_w.is_pinned("precip"))
	assert_near(float(_w.state["precip"]), 7.0, 1e-6, "rain pinned in the weather")
	var st := _st()
	assert_eq(st["rain_mode"], "on")
	assert_near(float(st["rain"]), 7.0)
	wp.set_value("rain_mode", "off")
	assert_eq(float(_w.state["precip"]), 0.0)
	assert_eq(_st()["rain_mode"], "off")
	wp.set_value("rain_mode", "on")
	assert_near(float(_w.state["precip"]), 7.0, 1e-6, "on - the last level")
	wp.set_value("pkind", "snow")
	assert_eq(str(_w.state["precip_kind"]), "snow")
	assert_eq(_st()["pkind"], "snow")
	assert_true(str(_st()["pkind_now"]).contains("снег"))
	wp.set_value("pkind", "auto")
	assert_false(_w.is_pinned("precip_kind"))
	wp.set_value("rain_mode", "auto")
	assert_false(_w.is_pinned("precip"))
	assert_eq(_st()["rain_mode"], "auto")


func test_clouds_manual_and_auto() -> void:
	assert_true(_st()["cl_auto"], "clouds from the weather")
	var n0 := _sky.cloud_layers.size()
	assert_gt(n0, 0, "fair weather has clouds")
	wp.set_value("cl_layer", 0)
	wp.set_value("cl_cov", 85)
	var st := _st()
	assert_false(st["cl_auto"])
	assert_false(_w.drive_sky, "weather no longer drives the layers")
	assert_near(float(st["cl_cov"]), 85.0)
	assert_near(float(_sky.cloud_layers[0]["coverage"]), 0.85, 1e-6)
	_w.update(0.0, true)
	assert_near(float(_sky.cloud_layers[0]["coverage"]), 0.85, 1e-6, "manual layers survive weather updates")
	wp.set_value("cl_base", 2000)
	wp.set_value("cl_thick", 900)
	wp.set_value("cl_dens", 150)
	assert_near(float(_sky.cloud_layers[0]["base"]), 2000.0, 1e-3)
	assert_near(float(_sky.cloud_layers[0]["thickness"]), 900.0, 1e-3)
	assert_near(float(_sky.cloud_layers[0]["density"]), 1.5, 1e-6)
	wp.set_value("cl_speed", 150)
	assert_near(_sky.cloud_drift_scale, 1.5, 1e-6)
	wp.set_value("cl_auto", true)
	assert_true(_st()["cl_auto"])
	assert_eq(_sky.cloud_layers.size(), (_w.state["cloud_layers"] as Array).size(), "weather layers back")
	assert_ne(float(_sky.cloud_layers[0]["coverage"]), 0.85, "manual coverage gone")
	assert_near(_sky.cloud_drift_scale, 1.5, 1e-6, "drift survives auto")


func test_cloud_preset_genus_add_remove() -> void:
	wp.set_value("cl_preset", "rain_ns")
	assert_false(_w.drive_sky)
	assert_eq(_sky.preset, "rain_ns")
	var l := wp.cloud_lists()
	assert_eq((l["layers"] as Array).size(), _sky.cloud_layers.size())
	assert_gt((l["presets"] as Array).size(), 10)
	assert_eq((l["genera"] as Array).size(), 10)
	var n := _sky.cloud_layers.size()
	wp.cloud_add("Ci")
	assert_eq(_sky.cloud_layers.size(), n + 1)
	assert_eq(wp.cloud_edit, n, "new layer selected")
	wp.set_value("cl_genus", "Cb")
	assert_eq(str(_sky.cloud_layers[n]["genus"]), "Cb")
	assert_gt(float(_sky.cloud_layers[n]["thickness"]), 5000.0, "genus defaults")
	wp.cloud_remove()
	assert_eq(_sky.cloud_layers.size(), n)


func test_sky_palette_controls() -> void:
	var p: SkyPalette = _sky.palette
	wp.set_value("sk_state", "golden")
	assert_eq(p.edit, "golden")
	wp.set_value("sk_state", "bogus")
	assert_eq(p.edit, "golden")
	wp.set_value("sk_mode", 2)
	wp.set_value("sk_amt", 40)
	wp.set_value("sk_zh", 123)
	wp.set_value("sk_zs", 55)
	wp.set_value("sk_val", 10)
	var st := _st()
	assert_eq(st["sk_state"], "golden")
	assert_eq(int(st["sk_mode"]), 2)
	assert_near(float(st["sk_amt"]), 40.0)
	assert_near(float(st["sk_zh"]), 123.0)
	assert_near(float(st["sk_zs"]), 55.0)
	assert_near(float(st["sk_val"]), 20.0, 1e-3, "val clamps to 0.2")
	wp.set_value("sk_prev", true)
	assert_true(p.preview)
	wp.close()
	assert_false(p.preview, "closing the panel stops preview")
	wp.sky_reset_state()
	assert_deep_eq(p.states["golden"], SkyPalette.default_state("golden"))
	var l := wp.sky_lists()
	assert_eq((l["states"] as Array).size(), SkyPalette.STATES.size())
	assert_eq(str(l["states"][0][1]), "Ясный день", "state names in Russian")
	assert_eq(str(l["palettes"][0][1]), "Физика")


func test_scenario_tab() -> void:
	# вкладка «Сценарий» - то, что было в TerraWeatherPanel: сценарии, «смотреть на», прогноз, шкала ±48 ч
	assert_eq(wp.scenario_list().size(), WeatherScenarios.list().size())
	wp.select_scenario("storm")
	assert_eq(_w.scenario, "storm")
	var s := wp.scenario_state()
	assert_eq(s["scenario"], "storm")
	assert_true(str(s["status"]).contains("Шторм"))
	assert_eq(str(s["forecast"]).split("\n").size(), 5, "forecast: now, +3, +6, +12, +24 h")
	wp.set_look(-12.0)
	assert_near(_w.preview_offset, -12.0, 1e-6, "look 12 h back")
	assert_near(float(wp.scenario_state()["off"]), -12.0, 1e-6)
	var t := wp.timeline_data()
	assert_eq((t["samples"] as Array).size(), 97, "±48 h hourly")
	assert_eq((t["samples"][0] as Array).size(), 11)
	assert_lt(float(t["p_lo"]), float(t["p_hi"]))
	wp.set_look(0.0)
	assert_false(_w.is_previewing(), "«Сейчас»")
	wp.select_scenario("fair")


func test_toggle_pause() -> void:
	_sky.paused = false
	var got := []
	var cb := func(p: bool): got.append(p)
	wp.pause_changed.connect(cb)
	wp.toggle_pause()
	assert_true(_ocean.paused and _sky.paused and _w.paused, "sea, sky clock and weather clock stop")
	assert_true(_st()["paused"])
	wp.toggle_pause()
	assert_false(_ocean.paused or _sky.paused or _w.paused)
	wp.pause_changed.disconnect(cb)
	assert_eq(got, [true, false])


func test_rogue_without_screen() -> void:
	# headless: море без визуала (брызги и волна-убийца - только с экраном) - запуск честно отказывает
	if _ocean.rogue != null:
		assert_true(wp.spawn_rogue(20.0, 650.0, 0.0, "view", 0))
		assert_true(_ocean.rogue_active)
	else:
		assert_false(wp.spawn_rogue(20.0, 650.0, 0.0, "view", 0))
		assert_true(str(_st()["rg_text"]).begins_with("нет"))


func test_reset_and_export_import() -> void:
	wp.set_value("w_preset", "baltic")
	wp.set_value("w_sh", 120)
	wp.set_value("wv_chop", 150)
	wp.set_value("wave", 4.0)
	wp.set_value("temp", 3.0)
	wp.set_value("wind", 12.0)
	wp.set_value("rain", 5.0)
	wp.set_value("cl_cov", 70)
	wp.set_value("st_gain", 200)
	var d := wp.export_state()
	assert_eq(str(d["water"]["preset"]), "custom")
	assert_eq(str(d["water"]["base"]), "baltic")
	assert_true((d["pins"] as Dictionary).has("temp") and (d["pins"] as Dictionary).has("precip"))
	assert_true(bool(d["clouds_manual"]))
	var cf := ConfigFile.new()
	cf.set_value("panel", "state", d)
	var path := tmp_path("wx_state.cfg")
	assert_eq(cf.save(path), OK)
	wp.reset_world()
	assert_eq(_ocean.water_preset, "japan", "reset - the scene's water")
	assert_near(_ocean.chop_scale, 1.0, 1e-6)
	assert_true(_ocean.wave_height_override < 0.0)
	assert_false(_w.is_pinned("temp") or _w.is_pinned("wind") or _w.is_pinned("precip"), "weather auto")
	assert_true(_w.drive_sky, "clouds auto")
	assert_near(_sky.star_gain, 1.0, 1e-6)
	var cf2 := ConfigFile.new()
	assert_eq(cf2.load(path), OK)
	wp.import_state(cf2.get_value("panel", "state", {}))
	assert_eq(_ocean.water_preset, "custom", "custom water back")
	assert_near(_ocean.water["deep"].h * 360.0, 120.0, 1.0, "with its colour")
	assert_near(_ocean.chop_scale, 1.5, 1e-6)
	assert_near(_ocean.wave_height_override, 4.0, 1e-6)
	assert_near(float(_w.state["temp"]), 3.0, 1e-6, "weather pins back")
	assert_near(float(_w.state["precip"]), 5.0, 1e-6)
	assert_false(_w.drive_sky, "manual clouds back")
	assert_near(float(_sky.cloud_layers[0]["coverage"]), 0.7, 1e-6)
	assert_near(_sky.star_gain, 2.0, 1e-6)


func test_open_close_and_tabs() -> void:
	if not TerraWeatherSimPanel.available():
		skip("no RmlView (shipcore)")
		return
	wp.open()
	assert_true(wp.is_open)
	assert_true(wp.visible)
	await frames(2)
	wp.view.call("eval_js", "showTab('sea')")
	assert_eq(wp.tab, "sea", "tab remembered by the panel")
	assert_true(bool(wp.view.call("eval_js", "$('pane_wx').hasClass('off')")), "other panes hidden")
	wp.view.call("eval_js", "showTab('sc')")
	await frames(1)
	assert_gt(int(wp.view.call("eval_js", "tlN")), 0, "timeline drawn in the scenario tab")
	wp.close()
	assert_false(wp.is_open)
	assert_false(wp.visible)


func test_js_scales_and_search() -> void:
	if not TerraWeatherSimPanel.available():
		skip("no RmlView (shipcore)")
		return
	wp.open()
	await frames(2)
	var v: Control = wp.view
	assert_near(float(v.call("eval_js", "wtFromSlider(55)")), 100.0, 1e-6, "slider top = 100 C")
	assert_near(float(v.call("eval_js", "wtToSlider(90)")), 52.5, 1e-6)
	assert_near(float(v.call("eval_js", "depthFromSlider(depthToSlider(120))")), 120.0, 1e-3)
	v.call("eval_js", "wpSetOpen(true)")
	await frames(1)
	assert_true(wp.typing, "search field focused -> typing")
	v.call("eval_js", "$('wp_q').value = 'арал'; wpRender();")
	assert_eq(int(v.call("eval_js", "wpShown.length")), 3, "three Aral presets found")
	v.call("eval_js", "onEnter()")
	await frames(1)
	assert_true(str(_ocean.water_preset).begins_with("aral"), "Enter picks the first match")
	assert_false(wp.typing, "list closed -> typing off")
	# ползунок из JS: событие change -> set_value -> мир (флажок «авто» снимается)
	v.call("eval_js", "showTab('wx'); $('temp').value = '7';")
	await frames(1)
	assert_true(_w.is_pinned("temp"), "slider moved in JS pins the weather")
	assert_near(float(_w.overrides["temp"]), 7.0, 1e-6)
	assert_false(bool(v.call("eval_js", "$('temp_auto').checked")), "auto box cleared")
	wp.close()


func test_model_rh_pin() -> void:
	assert_has(WeatherModel.PINNABLE, "rh")
	for t in [-10.0, 5.0, 25.0]:
		for rh in [0.3, 0.7, 1.0]:
			var d := WeatherModel.dew_for_rh(t, rh)
			assert_near(WeatherModel._es(d) / WeatherModel._es(t), rh, 1e-4, "rh %.1f at %.0f C" % [rh, t])


func test_cloud_look_sliders() -> void:
	# CL: «Облака: вид» (вкладка «Время и небо») - ползунки в %, в свойства TerraSky, в сохранение и обратно
	var st := wp.get_state()
	for id in TerraWeatherSimPanel.CLOUD_LOOK:
		assert_true(st.has(id), "state has " + id)
		var prop: String = TerraWeatherSimPanel.CLOUD_LOOK[id][0]
		assert_near(float(st[id]), roundf(float(_sky.get(prop)) * 100.0), 0.01, id)
	wp.set_value("cv_floor", 45.0)
	assert_near(_sky.cloud_floor, 0.45, 1e-5, "floor from the panel")
	wp.set_value("cv_relief", 500.0)
	assert_near(_sky.cloud_relief, 2.0, 1e-5, "clamped")
	assert_near(float((_sky.sky_mat.get_shader_parameter("cl_lit") as PackedVector4Array)[1].w), 0.45, 1e-5, "uniforms at once")
	assert_near(float(wp.get_state()["cv_floor"]), 45.0, 0.01, "back to the panel")
	var d := wp.export_state()
	assert_near(float(d["sky"]["cloud_floor"]), 0.45, 1e-5, "saved")
	_sky.cloud_floor = 0.1
	wp.import_state(d)
	assert_near(_sky.cloud_floor, 0.45, 1e-5, "restored")
	var rml := FileAccess.get_file_as_string("res://addons/terra_weather/ui/weather_sim.rml")
	for id in TerraWeatherSimPanel.CLOUD_LOOK:
		assert_true(('id="%s"' % id) in rml and ('<span class="wval" id="%s_val">' % id) in rml, "slider + fixed value " + id)


func test_parse_datetime_and_day_of_year() -> void:
	var P = load("res://addons/terra_weather/runtime/weather_sim_panel.gd")
	var a: Dictionary = P.parse_datetime("05.04.2026 06:30", 2000)
	assert_eq(a["day"], 5)
	assert_eq(a["month"], 4)
	assert_eq(a["year"], 2026)
	assert_eq(a["h"], 6)
	assert_eq(a["m"], 30)
	var b: Dictionary = P.parse_datetime(" 18:05 ", 2031)
	assert_false(b.has("day"), "only time")
	assert_eq(b["year"], 2031)
	assert_eq(P.parse_datetime("1/12/25 7.15", 2000)["year"], 2025)
	assert_true(P.parse_datetime("25:00", 2026).is_empty(), "bad hour")
	assert_true(P.parse_datetime("завтра", 2026).is_empty(), "garbage")
	assert_eq(P.day_of_year(1, 1, 2026), 1)
	assert_eq(P.day_of_year(5, 4, 2026), 95)
	assert_eq(P.day_of_year(1, 3, 2024), 61, "leap year")
