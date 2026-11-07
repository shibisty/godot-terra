extends "res://tests/framework/test_case.gd"
## WS3-WS4: узел TerraWeather в сцене - часы от неба (или свои), сценарии и сигналы, раздача: «Облака» (слои на
## постоянных местах - снос не прыгает, без лишних загрузок), «Вода» (TerraOcean - Бофорт и ветер, водоёмы - дождь,
## без моря - служебный ветер), рельеф (wetness, snow, snow_wind), растения (wind), туман окружения (и возврат);
## «смотреть на» (небо - тот момент и назад), закрепления, крючок ливней; панель «Погода» и панель для игры.

const Dock := preload("res://addons/terra_weather/editor/weather_dock.gd")

## Водоём-заглушка: те же поля, что у TerraWaterBody (дождь, укрытость).
const BodyStub := preload("res://tests/data/weather_body_stub.gd")

var _root: Node3D
var _we: WorldEnvironment
var _sky: TerraSky
var _w: TerraWeather


func before_each() -> void:
	_root = Node3D.new()
	add_child(_root)
	_we = WorldEnvironment.new()
	_we.name = "Env"
	_we.environment = Environment.new()
	_we.environment.fog_enabled = true
	_we.environment.fog_density = 0.00003
	_we.environment.volumetric_fog_density = 0.0005
	_we.environment.fog_sky_affect = 0.0            # как у стенда
	_root.add_child(_we)
	_sky = TerraSky.new()
	_sky.name = "Sky"
	_sky.latitude = 35.36
	_sky.longitude = 138.73
	_sky.day_of_year = 95
	_sky.year = 2026
	_sky.time_of_day = 15.33
	_sky.paused = true
	_sky.world_environment = NodePath("../Env")
	_root.add_child(_sky)
	_w = TerraWeather.new()
	_w.name = "Weather"
	_w.sky = NodePath("../Sky")
	_w.world_environment = NodePath("../Env")
	_root.add_child(_w)


func after_each() -> void:
	if is_instance_valid(_root):
		_root.free()
	TerraWater.default_beaufort = 3.0
	TerraWater.default_wind_from = 225.0
	TerraSnow.set_weather(0.0, 0.0)


## Время неба на абсолютные часы t.
func _sky_to(t: float) -> void:
	var d := WeatherClock.date_from_hours(t)
	_sky.year = d[0]
	_sky.day_of_year = d[1]
	_sky.time_of_day = d[2]


func test_clock_from_sky_and_own() -> void:
	assert_true(_w.is_in_group(TerraWeather.GROUP))
	assert_eq(_w.sky_node(), _sky, "sky by path")
	assert_near(_w.now(), WeatherClock.hours_from_date(2026, 95, 15.33), 1e-6, "weather time = sky time")
	_sky.time_of_day = 18.0
	assert_near(_w.now(), WeatherClock.hours_from_date(2026, 95, 18.0), 1e-6, "follows the sky clock")
	assert_eq(_w.place(), Vector2(35.36, 138.73), "place from the sky")
	assert_eq(_w.scenario, "fair", "fair weather by default")
	assert_near(_w.scenario_t0, WeatherClock.hours_from_date(2026, 95, 15.33), 1e-6, "scenario from 'now' at ready")
	# свои часы
	var w2 := TerraWeather.new()
	w2.use_sky_clock = false
	w2.year = 2026
	w2.day_of_year = 365
	w2.time_of_day = 23.5
	_root.add_child(w2)
	assert_near(w2.now(), WeatherClock.hours_from_date(2026, 365, 23.5), 1e-6, "own clock")
	w2.time_scale = 3600.0
	w2.advance(1.0)
	assert_eq([w2.year, w2.day_of_year], [2027, 1], "own clock past new year")
	assert_near(w2.time_of_day, 0.5, 1e-6)
	w2.paused = true
	w2.advance(1.0)
	assert_near(w2.time_of_day, 0.5, 1e-6, "paused")


func test_scenario_and_signals() -> void:
	var got := []
	var n_state := [0]
	_w.scenario_changed.connect(func(id): got.append(id))
	_w.state_changed.connect(func(_s): n_state[0] += 1)
	assert_true(_w.apply_scenario("cold_front_6h"))
	assert_eq(got, ["cold_front_6h"], "scenario_changed")
	assert_gt(n_state[0], 0, "state_changed")
	assert_eq(_w.scenario, "cold_front_6h")
	var cf: Array = _w.events.filter(func(e): return str(e["type"]) == "cold_front")
	assert_eq(cf.size(), 1)
	assert_near(float(cf[0]["t"]) - _w.now(), 6.0, 1e-6, "front in 6 h, absolute time")
	assert_false(_w.apply_scenario("no_such"), "unknown scenario")
	assert_true(_w.coming_text().contains("холодный фронт"), "coming: " + _w.coming_text())
	_w.scenario = "storm"
	assert_eq(got.back(), "storm", "inspector change applies the scenario")
	assert_eq(TerraWeather.scenario_list().size(), 10, "10 scenarios")
	assert_true(_w.status_text().contains("Шторм"), "status")
	assert_deep_eq(_w.state_at(_w.now() + 3.0), _w.state_in(3.0), 1e-9, "state_in")


func test_sky_gets_layers_on_stable_slots() -> void:
	_w.apply_scenario("warm_front_24h")
	_w.update(0.0, true)
	var lays: Array = _w.state["cloud_layers"]
	assert_eq(_sky.cloud_layers.size(), lays.size(), "sky has the weather's layers")
	var g1 := []
	var g2 := []
	for l in lays:
		g1.append(str(l["genus"]) + str(l["species"]))
	for l in _sky.cloud_layers:
		g2.append(str(l["genus"]) + str(l["species"]))
	g1.sort()
	g2.sort()
	assert_eq(g2, g1, "same genera")
	assert_eq(_sky.preset, "", "driven, not a preset")
	assert_lt(_sky.cloud_haze, 120001.0, "haze from visibility")
	# малые перемены - без новой загрузки слоёв
	var n := [0]
	_sky.layers_changed.connect(func(): n[0] += 1)
	_sky.time_of_day += 1.0 / 60.0
	_w.update(0.0, true)
	assert_eq(n[0], 0, "a minute later - nothing to upload")
	# места слоёв постоянные: уходит слой - снос остальных на месте
	var ta := float(_w.events.filter(func(e): return str(e["type"]) == "warm_front")[0]["t"])
	_sky_to(ta - 17.0)
	_w.update(0.0, true)
	for i in _sky.cloud_layers.size():
		_sky._drift[i] = Vector2(1000.0 * (i + 1), -77.0 * (i + 1))
	var drift_by_key := {}
	for i in _w._sky_keys.size():
		drift_by_key[_w._sky_keys[i]] = _sky.layer_drift(i)
	var t := ta - 17.0
	var gone := false
	while t < ta - 8.0:
		t += 1.0 / 6.0
		_sky_to(t)
		_w.update(0.0, true)
		for k in drift_by_key:
			var i := _w._sky_keys.find(k)
			if i < 0:
				gone = true
				continue
			if not assert_near(_sky.layer_drift(i), drift_by_key[k], 1e-3, "drift of %s kept at %+.1f h" % [k, t - ta]):
				return
	assert_true(gone, "a layer left on the way (Ci uncinus)")
	assert_eq(_sky.cloud_layers.size(), _w._sky_keys.size())
	assert_true(_w._sky_keys.has("As"), "As came")


func test_preview_moves_sky_and_back() -> void:
	_sky.time_of_day = 12.0
	_w.update(0.0, true)
	var n0 := _w.now()
	_w.set_preview(6.0)
	assert_true(_w.is_previewing())
	assert_near(_w.now(), n0, 1e-6, "'now' stays")
	assert_near(_w.display_time(), n0 + 6.0, 1e-6)
	assert_near(_sky.time_of_day, 18.0, 1e-6, "the sky shows that moment (sun too)")
	assert_true(_sky.paused, "sky clock holds while previewing")
	assert_near(float(_w.state["t"]), n0 + 6.0, 1e-6, "state of that moment")
	_w.set_preview(-30.0)
	assert_eq(_sky.day_of_year, 94, "yesterday")
	_w.clear_preview()
	assert_false(_w.is_previewing())
	assert_near(_sky.time_of_day, 12.0, 1e-6, "back to now")
	assert_eq(_sky.day_of_year, 95)
	assert_true(_sky.paused, "paused flag restored (it was paused)")
	assert_near(float(_w.state["t"]), n0, 1e-6)


func test_ocean_and_water_bodies() -> void:
	var o := TerraOcean.new()
	o.name = "Ocean"
	o.beaufort = 1.0
	_root.add_child(o)
	var body := BodyStub.new()
	_root.add_child(body)
	TerraWater.register(body)
	_w.ocean = NodePath("../Ocean")
	_w.apply_scenario("storm")
	_w.update(0.0, true)
	var s := _w.state
	assert_eq(_w.ocean_node(), o)
	assert_near(o.beaufort, float(s["beaufort"]), 0.06, "ocean Beaufort from the weather")
	assert_gt(o.beaufort, 6.0, "storm")
	assert_near(absf(wrapf(o.wind_from_target_deg() - float(s["wind_dir"]), -180.0, 180.0)), 0.0, 1.5, "wind direction")
	assert_gt(body.rain, 0.3, "rain ripples on water bodies")
	# без моря - ветер служебного источника волн водоёмов
	_w.ocean = NodePath("")
	o.free()
	_w._rescan()
	_w._pushed.clear()
	_w.update(0.0, true)
	assert_null(_w.ocean_node())
	assert_near(TerraWater.default_beaufort, float(_w.state["beaufort"]), 1e-6, "inland wind without a sea")
	assert_near(TerraWater.default_wind_from, float(_w.state["wind_dir"]), 1e-6)
	_w.apply_scenario("clear")
	_w.update(0.0, true)
	assert_near(body.rain, 0.0, 1e-6, "dry")
	TerraWater.unregister(body)


func test_terrain_forest_and_fog() -> void:
	if TerraNative.core() == null:
		skip("no terracore")
		return
	var cam := Camera3D.new()
	cam.position = Vector3(0, 20, 0)
	_root.add_child(cam)
	cam.make_current()
	var t := TerraTerrain.new()
	t.name = "Terrain"
	t.world_path = tmp_path("weather_world")
	_root.add_child(t)
	var f := TerraForest.new()
	f.name = "Forest"
	f.build_plants = false
	_root.add_child(f)
	await frames(2)
	_w._rescan_t = 0.0
	_w._rescan()
	assert_eq(_w.terrain_node(), t, "terrain found in the scene")
	assert_eq(_w.forest_nodes(), [f], "forest found")
	var e := _we.environment
	_w.apply_scenario("rain_3h")
	_w.set_preview(5.0)
	var s := _w.state
	assert_gt(float(s["precip"]), 1.0, "raining then")
	assert_near(t.wetness, float(s["wetness"]), 0.011, "terrain wetness")
	assert_gt(t.wetness, 0.5, "wet")
	assert_near(f.wind, clampf((float(s["wind"]) + 0.35 * (float(s["gust"]) - float(s["wind"]))) / 22.0, 0.0, 1.0), 0.021, "forest wind")
	assert_gt(e.fog_density, 0.00003 * 2.0, "rain haze thickens the fog")
	assert_gt(e.volumetric_fog_density, 0.0005, "and the volumetric fog")
	assert_gt(e.fog_sky_affect, 0.1, "the horizon sinks into the murk")
	_w.clear_preview()
	assert_lt(e.fog_density, 0.0003, "back to fair - fog thin again")
	# снег
	_w.apply_scenario("snowfall")
	_w.set_preview(10.0)
	assert_gt(t.snow, 0.4, "snow on the terrain")
	assert_between(t.snow_wind, -180.0, 180.0, "snow wind")
	var to := deg_to_rad(float(_w.state["wind_dir"]) + 180.0)
	assert_near(Vector2(cos(deg_to_rad(t.snow_wind)), sin(deg_to_rad(t.snow_wind))), Vector2(sin(to), -cos(to)), 0.1, "snow wind - where it blows")
	_w.drive_terrain = false
	_w.set_preview(-10.0)
	assert_gt(t.snow, 0.4, "drive_terrain off - left alone")
	_w.drive_terrain = true
	_w.clear_preview()
	# приземный туман - слоем
	_w.apply_scenario("fog_morning")
	var fe: Array = _w.events.filter(func(x): return str(x["type"]) == "fog")
	_w.set_preview(float(fe[0]["t"]) - _w.now())
	assert_gt(float(_w.state["fog"]), 0.5, "fog")
	assert_gt(e.fog_height_density, 0.001, "height fog layer")
	assert_near(e.fog_height, _w.fog_level + float(_w.state["fog_top"]), 1e-3, "fog top")
	_w.clear_preview()
	_w.free()
	assert_near(e.fog_density, 0.00003, 1e-9, "fog restored when the weather leaves")
	assert_near(e.volumetric_fog_density, 0.0005, 1e-9)
	assert_near(e.fog_height_density, 0.0, 1e-9)
	assert_near(e.fog_sky_affect, 0.0, 1e-9, "sky fog back")


func test_pins_and_hooks() -> void:
	_w.pin("wind", 15.0)
	_w.update(0.0, true)
	assert_true(_w.is_pinned("wind"))
	assert_near(float(_w.state["wind"]), 15.0, 1e-6, "pinned")
	_w.unpin("wind")
	_w.update(0.0, true)
	assert_lt(float(_w.state["wind"]), 12.0, "unpinned")
	assert_eq(_w.precip_cells(Vector2.ZERO, 30000.0), [], "no showers in fair weather")
	_w.apply_scenario("storm_evening")
	var ts: Array = _w.events.filter(func(x): return str(x["type"]) == "thunderstorm")
	_w.set_preview(float(ts[0]["t"]) - _w.now())
	var cells := _w.precip_cells(Vector2.ZERO, 60000.0)
	assert_gt(cells.size(), 0, "storm cells for rain shafts and lightning (WS5)")
	var cb: Array = cells.filter(func(c): return str(c["genus"]) == "Cb")
	assert_gt(cb.size(), 0, "Cb towers among them")
	if not cb.is_empty():
		assert_gt(float(cb[0]["rate"]), 1.0, "shower rate")
	assert_gt(float(_w.state["lightning"]), 1.0, "lightning rate")
	_w.clear_preview()


func test_without_sky() -> void:
	_root.free()                    # без неба в сцене
	var r := Node3D.new()
	add_child(r)
	var w := TerraWeather.new()
	w.use_sky_clock = true          # неба нет - свои часы
	w.time_of_day = 13.0
	r.add_child(w)
	assert_null(w.sky_node())
	assert_near(w.now(), WeatherClock.hours_from_date(w.year, w.day_of_year, 13.0), 1e-6, "own clock without a sky")
	w.update(0.0, true)
	assert_false(w.state.is_empty(), "state without consumers")
	assert_gt((w.state["cloud_layers"] as Array).size(), 0, "fair-weather clouds")
	r.free()


func test_dock_rows() -> void:
	var d = Dock.new()
	add_child(d)
	d.bind(_w)
	for key in ["seed", "fog_strength", "altitude"]:
		assert_true(d.rows.has(key), "row " + key)
	for key in ["pressure", "temp", "wind", "wind_dir", "precip", "visibility", "fog", "wetness", "snow"]:
		assert_true(d.pin_rows.has(key), "pin row " + key)
	assert_eq(d.scenario_buttons.size(), 10, "scenario buttons")
	assert_true(d.scenario_buttons["fair"].button_pressed, "current scenario highlighted")
	# подпись постоянная, значение - в поле фиксированной ширины справа
	assert_eq(d.slider_label("fog_strength"), "Сила тумана")
	assert_gt(d.slider_value_label("fog_strength").custom_minimum_size.x, 40.0, "fixed-width value field")
	assert_eq(d._label_of(d.offset_slider), "Смотреть на")
	d.offset_slider.value = 6.0
	assert_near(_w.preview_offset, 6.0, 1e-6, "slider -> preview")
	assert_eq(d.offset_value_label().text, "+6 ч")
	assert_eq(d._label_of(d.offset_slider), "Смотреть на", "label does not change with the value")
	assert_true(d.readout["time"].text.contains("смотрим"), "readout shows the preview")
	d._b_now.pressed.emit()
	assert_false(_w.is_previewing(), "«Сейчас»")
	d.scenario_buttons["cold_front_6h"].pressed.emit()
	assert_eq(_w.scenario, "cold_front_6h", "scenario button")
	assert_true(d.scenario_buttons["cold_front_6h"].button_pressed)
	assert_false(d.scenario_buttons["fair"].button_pressed)
	d.pin_checks["wind"].button_pressed = true
	assert_true(_w.is_pinned("wind"), "pin check")
	d.pin_rows["wind"].value = 12.0
	assert_near(float(_w.overrides["wind"]), 12.0, 1e-6, "pinned value from the slider")
	assert_eq(d.pin_label("wind"), "Ветер, м/с", "pin label constant")
	assert_eq(d.pin_value_label("wind").text, "12.0")
	d.pin_checks["wind"].button_pressed = false
	assert_false(_w.is_pinned("wind"))
	d._checks["drive_fog"].button_pressed = false
	assert_false(_w.drive_fog)
	for k in d.readout:
		assert_ne(d.readout[k].text, "", "readout " + k)
	d.timeline.refresh()
	assert_eq(d.timeline.samples.size(), 97, "±48 h hourly")
	assert_near(d.timeline.hours_at(d.timeline.x_of(12.0)), 12.0, 1e-3, "timeline x <-> hours")
	assert_true(d.status_text().contains("Холодный фронт"), "status")
	d.free()


func test_panel_smoke() -> void:
	var p := TerraWeatherPanel.new()
	add_child(p)
	p.bind(_w)
	assert_eq(p.scenario_buttons.size(), 10)
	p.scenario_buttons["storm"].pressed.emit()
	assert_eq(_w.scenario, "storm", "scenario from the game panel")
	p.offset_slider.value = -12.0
	assert_near(_w.preview_offset, -12.0, 1e-6, "look 12 h back")
	assert_eq(p.offset_value.text, "−12 ч")
	assert_gt(p.offset_value.custom_minimum_size.x, 40.0, "fixed-width value")
	assert_eq(p.forecast_label.text.split("\n").size(), 5, "forecast: now, +3, +6, +12, +24 h")
	p.now_button.pressed.emit()
	assert_false(_w.is_previewing(), "«Сейчас»")
	assert_gt(p.timeline.samples.size(), 0, "timeline drawn")
	p.timeline.offset_picked.emit(3.0)
	assert_near(_w.preview_offset, 3.0, 1e-6, "click on the timeline")
	var n := [0]
	p.closed.connect(func(): n[0] += 1)
	(p.get_child(0).get_child(0).get_child(1) as Button).pressed.emit()
	assert_eq(n[0], 1, "close button")
	p.free()
