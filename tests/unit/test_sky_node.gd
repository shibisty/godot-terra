extends "res://tests/framework/test_case.gd"
## WS0-WS1: узел TerraSky в сцене (headless: без RenderingDevice облака - в шейдере неба, без падений) - небо в
## окружении сцены (и возврат чужого неба при уходе), свои или чужие солнце и луна, время двигает солнце, ход
## времени и полночь, слои (set / get / правка / удаление / пресет / предел), качество, свет для воды (TerraOcean
## берёт его у неба), панель «Облака» (постоянные подписи, значение справа, пресет, слои, род и вид).

const Dock := preload("res://addons/terra_sky/editor/sky_dock.gd")

var _root: Node3D
var _we: WorldEnvironment
var _sky: TerraSky


func before_each() -> void:
	_root = Node3D.new()
	add_child(_root)
	_we = WorldEnvironment.new()
	_we.environment = Environment.new()
	_root.add_child(_we)
	_sky = TerraSky.new()
	_sky.latitude = 35.36
	_sky.longitude = 138.73
	_sky.day_of_year = 95
	_sky.time_of_day = 12.0
	_sky.world_environment = NodePath("../" + str(_we.name))
	_root.add_child(_sky)


func after_each() -> void:
	if is_instance_valid(_root):
		_root.free()


func test_headless_sky_in_environment() -> void:
	assert_eq(_sky.world_env(), _we, "attached to the scene's WorldEnvironment")
	var env := _we.environment
	assert_eq(env.background_mode, Environment.BG_SKY)
	assert_not_null(env.sky, "sky set")
	assert_true(env.sky.sky_material is ShaderMaterial, "TerraSky shader")
	assert_eq((env.sky.sky_material as ShaderMaterial).shader.resource_path, TerraSky.SHADER)
	assert_false(_sky.gpu_clouds(), "headless: no compute clouds")
	assert_null(_sky.clouds, "no CloudRenderer without RenderingDevice")
	assert_not_null(_sky.sun_light(), "own sun created")
	assert_not_null(_sky.moon_light(), "own moon created")
	assert_eq(_sky.sun_light().get_parent(), _sky, "own lights are internal children")
	assert_true(_sky.is_in_group(TerraSky.GROUP))
	var tx := TerraSky.noise_textures()
	assert_eq(tx.size(), 2, "cloud noise loaded")
	assert_eq((tx[0] as ImageTexture3D).get_width(), 128, "shape 128^3")
	assert_eq((tx[1] as ImageTexture3D).get_depth(), 32, "detail 32^3")
	_sky.apply_preset("thunderstorm")
	for i in 3:
		_sky._process(0.1)
		await frames(1)
	assert_true(true, "no crash with layers headless")


func test_detach_restores_foreign_sky() -> void:
	var r := Node3D.new()
	add_child(r)
	var we := WorldEnvironment.new()
	we.environment = Environment.new()
	var own_sky := Sky.new()
	we.environment.sky = own_sky
	we.environment.background_mode = Environment.BG_COLOR
	r.add_child(we)
	var s := TerraSky.new()
	r.add_child(s)            # путь пуст - первое WorldEnvironment сцены
	if s.world_env() != we:
		# вне редактора корень сцены - текущая сцена; в тестах ищем по пути
		s.world_environment = s.get_path_to(we)
	assert_eq(s.world_env(), we)
	assert_ne(we.environment.sky, own_sky, "our sky")
	r.remove_child(s)
	assert_eq(we.environment.sky, own_sky, "foreign sky back after leaving the tree")
	assert_eq(we.environment.background_mode, Environment.BG_COLOR, "background mode back")
	r.add_child(s)
	assert_ne(we.environment.sky, own_sky, "re-attached on re-entry")
	r.free()


func test_time_moves_sun_and_lights() -> void:
	var got := []
	_sky.time_changed.connect(func(h): got.append(h))
	_sky.time_of_day = 7.0
	_sky.update_now()
	var morning := _sky.sun_direction()
	var sl := _sky.sun_light()
	assert_near(sl.global_transform.basis.z.normalized().dot(morning), 1.0, 1e-4, "sun light follows the sun")
	_sky.time_of_day = 12.0
	_sky.update_now()
	var noon := _sky.sun_direction()
	assert_gt(noon.y, morning.y, "higher at noon")
	assert_gt(morning.x, 0.3, "morning sun in the east")
	assert_eq(got, [7.0, 12.0], "time_changed")
	var e_day := sl.light_energy
	assert_true(sl.visible, "sun shines by day")
	assert_true(_sky.light_is_sun())
	assert_near(_sky.light_direction().dot(noon), 1.0, 1e-4)
	var c_day := _sky.sun_color_linear()
	_sky.time_of_day = 23.0
	_sky.update_now()
	assert_false(_sky.light_is_sun(), "night: the moon (or nothing) lights")
	assert_false(sl.visible, "sun light off at night")
	assert_lt(_sky.sun_color_linear().length(), c_day.length() * 0.25, "night light much weaker (15.11: луна на землю x5)")
	assert_lt(_sky.ambient_color_linear().length(), 0.2, "dark ambient")
	assert_gt(e_day, 1.0, "full sun by day")


func test_air_temp_warms_daylight() -> void:
	_sky.time_of_day = 12.0
	_sky.air_temp = 12.0
	_sky.update_now()
	var neutral := _sky.sun_color_linear()
	var amb_n := _sky.ambient_color_linear()
	_sky.air_temp = 37.0
	_sky.update_now()
	var hot := _sky.sun_color_linear()
	assert_gt(hot.x / hot.z, neutral.x / neutral.z * 1.05, "heat: sun redder")
	assert_gt(_sky.ambient_color_linear().x / _sky.ambient_color_linear().z, amb_n.x / amb_n.z * 1.05, "heat: ambient redder")
	_sky.air_temp = -13.0
	_sky.update_now()
	assert_lt(_sky.sun_color_linear().x / _sky.sun_color_linear().z, neutral.x / neutral.z * 0.95, "cold: sun bluer")
	_sky.temp_warmth = 0.0
	_sky.update_now()
	assert_near(_sky.sun_color_linear().x / _sky.sun_color_linear().z, neutral.x / neutral.z, 1e-3, "off: no shift")
	# ночью (нет солнца) температура свет не красит
	_sky.temp_warmth = 0.12
	_sky.time_of_day = 23.0
	_sky.air_temp = 12.0
	_sky.update_now()
	var night_n := _sky.ambient_color_linear()
	_sky.air_temp = 37.0
	_sky.update_now()
	assert_near(_sky.ambient_color_linear().x / _sky.ambient_color_linear().z, night_n.x / night_n.z, 1e-3, "night: moonlight stays cold")


func test_advance_and_midnight() -> void:
	_sky.time_scale = 3600.0
	_sky.time_of_day = 23.5
	_sky.advance(1.0)
	assert_near(_sky.time_of_day, 0.5, 1e-6, "an hour later, past midnight")
	assert_eq(_sky.day_of_year, 96, "next day")
	_sky.day_of_year = 365
	_sky.year = 2026
	_sky.time_of_day = 23.9
	_sky.advance(0.5)
	assert_eq(_sky.day_of_year, 1)
	assert_eq(_sky.year, 2027, "new year")
	_sky.paused = true
	var t := _sky.time_of_day
	_sky.advance(10.0)
	assert_eq(_sky.time_of_day, t, "paused")


func test_layers_api() -> void:
	var changed := [0]
	_sky.layers_changed.connect(func(): changed[0] += 1)
	_sky.set_cloud_layers([{"genus": "Cu", "coverage": 0.4}, {"genus": "Ci"}])
	assert_eq(changed[0], 1, "layers_changed")
	var got := _sky.get_cloud_layers()
	assert_eq(got.size(), 2)
	assert_eq(got[0]["genus"], "Cu")
	assert_true(got[1].has("wind_speed"), "normalized")
	got[0]["coverage"] = 0.99
	assert_near(float(_sky.cloud_layers[0]["coverage"]), 0.4, 1e-6, "get returns a copy")
	_sky.set_layer(0, {"coverage": 0.7, "life": 0.8})
	assert_near(float(_sky.cloud_layers[0]["coverage"]), 0.7, 1e-6, "set_layer merges")
	assert_eq(_sky.cloud_layers[1]["genus"], "Ci", "other layers kept")
	assert_eq(_sky.add_layer("St"), 2)
	_sky.remove_layer(0)
	assert_eq(_sky.cloud_layers.size(), 2)
	assert_eq(_sky.cloud_layers[0]["genus"], "Ci")
	var many := []
	for i in 10:
		many.append({"genus": "Sc", "seed": i})
	_sky.set_cloud_layers(many)
	assert_eq(_sky.cloud_layers.size(), CloudLayers.MAX_LAYERS, "capped")
	assert_eq(_sky.add_layer("Cu"), -1, "no room")
	assert_true(_sky.apply_preset("cs_halo"))
	assert_eq(_sky.preset, "cs_halo")
	assert_false(_sky.apply_preset("nope"))
	assert_eq(_sky.preset, "cs_halo", "unknown preset changes nothing")
	_sky.set_layer(0, {"coverage": 0.5})
	assert_eq(_sky.preset, "", "edited - no longer the preset")
	# снос: ветер сносит слои, лентикулярные стоят
	_sky.set_cloud_layers([{"genus": "Cu", "wind_dir": 270.0, "wind_speed": 10.0},
		{"genus": "Ac", "species": "lenticularis", "wind_speed": 30.0}])
	_sky.paused = false
	_sky._process(2.0)
	assert_near(_sky.layer_drift(0), Vector2(20.0, 0.0), 1e-3, "Cu drift east")
	assert_eq(_sky.layer_drift(1), Vector2.ZERO, "lenticular stays")


func test_cover_quality_and_shader_params() -> void:
	_sky.apply_preset("overcast_st")
	_sky.update_now()
	assert_gt(_sky.cloud_cover_at(Vector3(100.0, 0.0, -300.0)), 0.85, "overcast")
	assert_gt(float(_sky.sky_summary["cover"]), 0.9)
	var m := _sky.sky_mat
	assert_eq(int(m.get_shader_parameter("cl_count")), 1, "one marched layer")
	assert_eq(int(m.get_shader_parameter("hi_count")), 0)
	_sky.apply_preset("cs_halo")
	_sky.update_now()
	assert_eq(int(m.get_shader_parameter("hi_count")), 2, "Cs + Ci as 2D layers")
	assert_gt(float(m.get_shader_parameter("halo")), 0.5, "halo on")
	_sky.apply_preset("clear")
	_sky.update_now()
	assert_eq(_sky.cloud_cover_at(Vector3.ZERO), 0.0)
	var e_clear := _sky.sun_light().light_energy
	_sky.apply_preset("rain_ns")
	_sky.update_now()
	assert_lt(_sky.sun_light().light_energy, e_clear * 0.4, "overcast dims the sun")
	_sky.apply_quality(0)
	assert_eq(_sky.quality, 0)
	assert_eq(int(m.get_shader_parameter("fallback_steps")), 16)
	_sky.apply_quality(9)
	assert_eq(_sky.quality, 3, "clamped")


func test_external_lights() -> void:
	var sun := DirectionalLight3D.new()
	sun.name = "MySun"
	_root.add_child(sun)
	_sky.sun = _sky.get_path_to(sun)
	assert_eq(_sky.sun_light(), sun, "uses the scene's sun")
	_sky.time_of_day = 13.0
	_sky.update_now()
	assert_near(sun.global_transform.basis.z.normalized().dot(_sky.sun_direction()), 1.0, 1e-4, "and drives it")
	assert_gt(sun.light_energy, 1.0)


func test_ocean_takes_light_from_sky() -> void:
	var o := TerraOcean.new()
	_root.add_child(o)
	_sky.time_of_day = 14.0
	_sky.apply_preset("fair")
	_sky.update_now()
	var lp := o.light_params()
	var c := _sky.sun_color_linear()
	assert_near((lp[0] as Vector3).dot(_sky.light_direction()), 1.0, 1e-4, "sun direction from the sky")
	assert_near(Vector3((lp[1] as Color).r, (lp[1] as Color).g, (lp[1] as Color).b), c, 1e-4, "fx_sun_col")
	var a := _sky.ambient_color_linear()
	assert_near(Vector3((lp[2] as Color).r, (lp[2] as Color).g, (lp[2] as Color).b), a, 1e-4, "fx_amb_col")
	assert_near(o.light_radius(), _sky.light_radius(), 1e-6, "sun disc")
	_sky.free()
	await frames(1)
	assert_null(o.sky_node(), "no sky - back to the scene light")
	assert_eq(o.light_params().size(), 3)


func test_dock_rows() -> void:
	var d = Dock.new()
	add_child(d)
	d.bind(_sky)
	for key in ["time_of_day", "day_of_year", "year", "latitude", "longitude", "time_scale", "quality"]:
		assert_true(d.rows.has(key), "row " + key)
	for key in ["coverage", "base", "thickness", "density", "wind_dir", "wind_speed", "life", "seed"]:
		assert_true(d.layer_rows.has(key), "layer row " + key)
	# подпись постоянная, значение - в поле справа фиксированной ширины
	assert_eq(d.slider_label("time_of_day"), "Время суток, ч")
	var vl: Label = d.slider_value_label("time_of_day")
	assert_gt(vl.custom_minimum_size.x, 40.0, "fixed-width value field")
	d.rows["time_of_day"].value = 18.5
	assert_near(_sky.time_of_day, 18.5, 1e-6, "slider -> sky")
	assert_eq(vl.text, "18:30", "time as hh:mm")
	assert_eq(d.slider_label("time_of_day"), "Время суток, ч", "label does not change with the value")
	d.rows["latitude"].value = -20.0
	assert_near(_sky.latitude, -20.0, 1e-6)
	d.rows["quality"].value = 1.0
	assert_eq(_sky.quality, 1)
	d._checks["paused"].button_pressed = true
	assert_true(_sky.paused)
	# пресет из списка
	var pi := -1
	for i in d._preset.item_count:
		if str(d._preset.get_item_metadata(i)) == "thunderstorm":
			pi = i
	assert_gt(pi, 0, "preset listed")
	d._preset.select(pi)
	d._preset.item_selected.emit(pi)
	assert_eq(_sky.preset, "thunderstorm")
	assert_eq(d._layers.item_count, _sky.cloud_layers.size(), "layers listed")
	assert_eq(d.layer_index, 0)
	assert_true(d._mammatus.visible, "mammatus for Cb")
	# ползунок слоя
	d.layer_rows["coverage"].value = 0.25
	assert_near(float(_sky.cloud_layers[0]["coverage"]), 0.25, 1e-6, "layer slider -> layer")
	assert_eq(d.layer_slider_label("coverage"), "Покрытие")
	assert_eq(d.layer_value_label("coverage").text, "0.25")
	assert_eq(_sky.preset, "", "edited")
	# род и вид: Cu - вид по фазе жизни
	d.select_layer(1)
	d.set_layer_genus("Cu")
	assert_eq(_sky.cloud_layers[1]["genus"], "Cu")
	assert_eq(d._species.item_count, 3, "humilis, mediocris, congestus")
	d.layer_rows["life"].value = 0.8
	assert_eq(_sky.cloud_layers[1]["species"], "congestus", "life drives Cu species")
	d.set_layer_species("humilis")
	assert_near(float(_sky.cloud_layers[1]["life"]), CloudLayers.CU_SPECIES_LIFE["humilis"], 1e-6, "species sets life")
	d.set_layer_genus("Ns")
	assert_true(d._species.disabled, "Ns has no species")
	var n := _sky.cloud_layers.size()
	assert_eq(d.add_layer("Ac"), n)
	assert_eq(d.layer_index, n)
	d.remove_layer(d.layer_index)
	assert_eq(_sky.cloud_layers.size(), n)
	assert_true(d.status_text().contains("солнце"), "status")
	d.free()
