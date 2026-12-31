extends "res://tests/terra/framework/test_case.gd"
## Основа погоды: сезоны, что погода делает с землёй (WeatherGround), узел TerraWeather и раздача рельефу и материалам,
## состояния материалов для земли (TerraLayerStates, без запекания), уровень моря.


func _climate(lat := 50.0, sd := 1) -> WeatherModel:
	var m := WeatherModel.new()
	m.seed = sd
	m.latitude = lat
	m.longitude = 30.0
	m.climate = true
	return m


func _t(doy: float, hour := 13.0, year := 2026) -> float:
	return WeatherClock.hours_from_date(year, 1, hour) + (doy - 1.0) * 24.0


## Среднее ключа за дни d0…d1.
func _mean(m: WeatherModel, key: String, d0: int, d1: int) -> float:
	var s := 0.0
	for d in range(d0, d1, 3):
		s += float(m.state_at(_t(d))[key])
	return s / ceilf((d1 - d0) / 3.0)


func test_seasons() -> void:
	var m := _climate()
	assert_gt(_mean(m, "temp", 182, 212), _mean(m, "temp", 15, 45) + 15.0, "July is much warmer than January")
	assert_gt(_mean(m, "snow", 15, 45), 0.6, "snow lies in January at 50°")
	assert_near(_mean(m, "snow", 160, 240), 0.0, 1e-3, "no snow in summer")
	assert_gt(_mean(m, "dry", 182, 230), _mean(m, "dry", 290, 320), "summer ground is drier than in autumn")
	assert_gt(_mean(m, "ice", 15, 45), 0.3, "the ground is frozen in January")
	var s := _climate(-50.0)
	assert_gt(float(s.state_at(_t(20))["temp"]), float(s.state_at(_t(200))["temp"]) + 5.0, "south: January is summer")
	# осадков за год — как в умеренном климате (проба раз в 7 ч: сутки в шаг не укладываются)
	var sum := 0.0
	for h in range(0, 365 * 24, 7):
		sum += float(m._eval(_t(1, 0.0) + h, -1.0, true)["precip"]) * 7.0
	assert_between(sum, 450.0, 1000.0, "yearly precipitation, mm")


func test_order_does_not_matter() -> void:
	var a := _climate()
	var b := _climate()
	var ts := [_t(40), _t(200), _t(41.5), _t(330), _t(39.9)]
	var ra := ts.map(func(t: float) -> Dictionary: return a.state_at(t))
	ts.reverse()
	var rb := ts.map(func(t: float) -> Dictionary: return b.state_at(t))
	rb.reverse()
	for i in ra.size():
		for k in ["wetness", "puddle", "dry", "ice", "snow", "swe", "temp"]:
			assert_near(float(ra[i][k]), float(rb[i][k]), 1e-9, "%s does not depend on the order of questions" % k)


func test_snowline() -> void:
	var m := _climate()
	for d in [60, 100, 130, 320]:
		var s: PackedVector4Array = m.state_at(_t(d))["ground"]["s"]
		assert_eq(s.size(), WeatherGround.BANDS)
		for i in range(1, s.size()):
			assert_true(s[i].w >= s[i - 1].w - 0.12, "day %d: higher ground has no less snow (%.2f, %.2f)" % [d, s[i - 1].w, s[i].w])
	var spring: PackedVector4Array = m.state_at(_t(125))["ground"]["s"]
	assert_true(spring[0].w < 0.1 and spring[-1].w > 0.8, "May: bare below, snow at 3000 m (%.2f, %.2f)" % [spring[0].w, spring[-1].w])


func test_rain_soaks_then_dries() -> void:
	var m := WeatherModel.new()
	m.latitude = 50.0
	var t0 := _t(190, 8.0)
	var sc := WeatherScenarios.find("rain_3h")
	m.airmass = sc.get("airmass", {})
	m.events = WeatherScenarios.build_events(sc, t0)
	m.anchor = t0 - 72.0
	assert_gt(float(m.state_at(t0)["dry"]), 0.0, "dry before the rain")
	var peak := 0.0
	var kinds := {}
	for h in range(0, 24):
		var s := m.state_at(t0 + h)
		peak = maxf(peak, float(s["wetness"]))
		kinds[s["precip_kind"]] = true
	assert_gt(peak, 0.6, "rain wets the ground")
	assert_true(kinds.has("rain") and not kinds.has("snow"), "it rains in July")
	assert_lt(float(m.state_at(t0 + 96.0)["wetness"]), peak * 0.5, "and it dries later")


func test_pins() -> void:
	var m := _climate()
	m.overrides = {"snow": 0.4, "puddle": 0.7, "ice": 0.0}
	var s := m.state_at(_t(20))
	assert_near(float(s["snow"]), 0.4, 1e-6)
	assert_near(float(s["puddle"]), 0.7, 1e-6)
	assert_near((s["ground"]["s"] as PackedVector4Array)[3].w, 0.4, 1e-6, "a pin holds at every height")


class Ground extends Node:
	var got := {}

	func set_weather_ground(g: Dictionary) -> void:
		got = g


func test_node() -> void:
	var g := Ground.new()
	g.add_to_group("terra_terrain")
	add_child(g)
	var w := TerraWeather.new()
	w.day_of_year = 20
	add_child(w)
	assert_true(w.is_in_group("terra_weather"), "found by group")
	for k in ["temp", "rh", "wind", "gust", "wind_dir", "beaufort", "wind_aloft", "wind_aloft_dir", "pressure", "cover",
			"sun_elev", "precip", "precip_kind", "visibility", "wetness", "puddle", "dry", "ice", "snow", "season"]:
		assert_true(w.state.has(k), "state has " + k)
	assert_true(g.got.has("s") and g.got.has("p") and g.got.has("trend") and g.got.has("rain"), "the terrain got its ground")
	var signals := [0]
	w.state_changed.connect(func(_s: Dictionary) -> void: signals[0] += 1)
	w.day_of_year = 200
	w.update()
	assert_eq(signals[0], 1, "a new date - a new state")
	assert_near((g.got["s"] as PackedVector4Array)[0].w, 0.0, 1e-3, "July: no snow for the terrain")
	# часы: сутки за минуту
	w.time_scale = 1440.0
	var t0 := w.now()
	w.advance(60.0)
	assert_near(w.now() - t0, 24.0, 1e-3, "a day in a minute")
	w.paused = true
	w.advance(60.0)
	assert_near(w.now() - t0, 24.0, 1e-3, "paused")
	# ветер: откуда → куда
	w.pin("wind_dir", 270.0)
	w.pin("wind", 5.0)
	w.update()
	assert_near(w.wind_vector().x, 5.0, 1e-3, "west wind blows to the east, +X")
	assert_near(w.wind_vector().y, 0.0, 1e-3)
	assert_eq(TerraWeather.dir_name(225.0), "ЮЗ")
	# материал из редактора: каналы по именам
	var m := ShaderMaterial.new()
	m.shader = Shader.new()
	m.shader.code = "shader_type spatial;\nuniform float uState_snow; uniform float uTrend_snow; uniform float uState_dead;"
	w.pin("snow", 0.7)
	w.update()
	assert_eq(w.bind_material(m, [{"name": "Snow on bark", "id": "snow"}, {"name": "Dead bark", "id": "dead"}]), 1, "one channel is the weather's")
	assert_near(float(m.get_shader_parameter("uState_snow")), 0.7, 1e-6)
	assert_true(m.get_shader_parameter("uState_dead") == null, "a dead tree is not the weather's business")
	w.drive_terrain = false
	assert_true(g.got.is_empty(), "the terrain is released")
	remove_child(w)
	w.free()
	g.free()


func test_scene_keeps_no_state() -> void:
	var t := TerraTerrain.new()
	t.set_weather_ground({"step": 600.0})
	var ps := PackedScene.new()
	ps.pack(t)
	assert_false(var_to_str(ps._bundled).contains("600"), "the weather's ground is not saved with the scene")
	t.free()


func test_channel_roles() -> void:
	for p: Array in [["Wet", &"wet"], ["Wet bark", &"wet"], ["Moss dry", &"dry"], ["Dry", &"dry"], ["Frozen", &"ice"], ["Snow on bark", &"snow"],
			["Puddles", &"puddles"], ["Мокрый мох", &"wet"], ["Снег", &"snow"], ["Лёд", &"ice"], ["Замёрзшая земля", &"ice"], ["Сухая трава", &"dry"],
			["Калюжі", &"puddles"], ["Dead bark", &""], ["Burnt bark", &""], ["Laundry", &""], ["Следы", &""]]:
		assert_eq(BpStateChannels.role(p[0]), p[1], p[0])


## Набор «Мох»: состояния собираются, стоячая вода из них убрана.
func test_own_states_compile() -> void:
	var by_name := {}
	for pr: Dictionary in JSON.parse_string(FileAccess.get_file_as_string("res://addons/blueprints/material/packs/moss.json")):
		var bp: Dictionary = BpSchema.normalize_blueprint(pr["blueprint"], BpMaterial.registry())
		bp["name"] = pr["name"]
		by_name[pr["name"]] = bp
	assert_true(JSON.stringify(by_name["Wet"]).contains("state.puddle"), "the pack's wet state has standing water")
	var dry := TerraLayerStates.dry_graph(by_name["Wet"])
	assert_false(JSON.stringify(dry).contains("state.puddle"), "removed")
	assert_true(JSON.stringify(by_name["Wet"]).contains("state.puddle"), "the project itself is intact")
	var c := TerraLayerStates.compile(by_name["Moss carpet"], by_name, BpMaterial.registry())
	assert_eq((c.get("ids", {}) as Dictionary).size(), 4, "wet, dry, ice and snow: %s" % [c.get("ids")])
	if not c.is_empty():
		assert_false(str(c["res"]["code"]).contains("= bp_st_puddle("), "no standing water in the baked code")
		assert_true(str(c["res"]["code"]).contains("= bp_st_wet("), "but wetness is there")
	assert_true(TerraLayerStates.compile(by_name["Mud"], by_name, BpMaterial.registry()).is_empty(), "mud has no states of its own")


## Порог места и разложение «сухая × k + прибавка» на искусственных картинках: слева меняется при 0.25, справа — при 0.75.
func test_own_states_measure() -> void:
	const W := 16
	var ups: Array[Dictionary] = []
	for i in TerraLayerStates.STEPS + 1:
		var a := float(i) / TerraLayerStates.STEPS
		var al := Image.create(W, W, false, Image.FORMAT_RGB8)
		var orm := Image.create(W, W, false, Image.FORMAT_RGB8)
		var nr := Image.create(W, W, false, Image.FORMAT_RGB8)
		nr.fill(Color(0.5, 0.5, 1.0))
		for y in W:
			for x in W:
				var th := 0.25 if x < W / 2 else 0.75
				var k := smoothstep(th - 0.2, th + 0.2, a)
				var base := 0.4 + 0.2 * float(y % 2)
				var v := lerpf(base, base * 0.5, k)
				al.set_pixel(x, y, Color(v, v, v))
				orm.set_pixel(x, y, Color(1.0, lerpf(0.9, 0.3, k), 0.0))
		ups.append({"albedo": al, "orm": orm, "normal": nr})
	var t := TerraLayerStates.thresholds(ups)
	assert_near(t["at"][0] / 255.0, 0.25, 0.04, "left changes at 0.25")
	assert_near(t["at"][W - 1] / 255.0, 0.75, 0.04, "right changes at 0.75")
	assert_near(t["mean"], 0.5, 0.03)
	assert_between(t["width"], 0.12, 0.28, "half width of the change")
	var same: Array[Dictionary] = [ups[0], ups[0], ups[0]]
	assert_true(TerraLayerStates.thresholds(same).is_empty(), "nothing changes - no state")


## Полосы одинаковые от ползунков, свои — от погоды; уровень моря — в локальных метрах.
func test_renderer_states() -> void:
	var t := TerraTerrain.new()
	t.world_path = ""
	add_child(t)
	assert_true(t.is_in_group("terra_terrain"), "the weather finds the terrain")
	var r := TerraRenderer.new()
	r._push_states(0.0, 0.0, 0.0)
	assert_false(r.material.get_shader_parameter("terra_wx_on"), "nothing to draw - off")
	r.snow = 0.5
	r.dry = 0.25
	r._push_states(0.0, 0.0, 0.0)
	assert_true(r.material.get_shader_parameter("terra_wx_on"))
	var s: PackedVector4Array = r.material.get_shader_parameter("terra_wx")
	assert_true(s.size() == 6 and s[0] == Vector4(0.0, 0.25, 0.0, 0.5) and s[5] == s[0], "sliders: the same at every height")
	var m := _climate()
	r.weather = m.state_at(_t(125))["ground"]
	r.sea_level = 100.0
	r._push_states(0.0, 0.0, 30.0)
	s = r.material.get_shader_parameter("terra_wx")
	assert_gt(s[5].w, s[0].w, "weather: snow up there")
	assert_near(float(r.material.get_shader_parameter("terra_sea")), 70.0, 1e-3, "sea level, local metres")
	r.free()
	t.free()


func test_dock() -> void:
	var w := TerraWeather.new()
	add_child(w)
	var d: Control = load("res://addons/terra_weather/editor/weather_dock.gd").new()
	d.bind(w)
	add_child(d)
	assert_true(d.scenario_buttons.has("climate") and d.scenario_buttons["climate"].button_pressed, "the current scenario is pressed")
	(d.rows["day_of_year"] as HSlider).value = 15
	assert_eq(w.day_of_year, 15, "the season slider moves the date")
	assert_eq(d.day_text(15), "15 января")
	assert_eq(d.day_text(365), "31 декабря")
	assert_true(str(d.readout["time"].text).begins_with("15 января"), d.readout["time"].text)
	d.set_look(24.0)
	assert_true(w.preview_offset == 24.0 and w.day_of_year == 15, "looking ahead does not move the clock")
	d.set_look(0.0)
	(d.pin_checks["snow"] as CheckBox).button_pressed = true
	(d.pin_rows["snow"] as HSlider).value = 0.3
	assert_near(float(w.state["snow"]), 0.3, 1e-6, "pinned by hand")
	(d.pin_checks["snow"] as CheckBox).button_pressed = false
	assert_false(w.is_pinned("snow"))
	d.apply_scenario("snowfall")
	assert_eq(w.scenario, "snowfall")
	d.timeline.refresh()
	assert_eq(d.timeline.samples.size(), 97, "±48 h by the hour")
	d.free()
	w.free()
