extends "res://tests/terra/framework/test_case.gd"
## WT0: узел TerraOcean в сцене - активное море (current), качество как Main.apply_quality Mariner, карта рельефа
## под морем из мира Terra (знак глубины, уровень моря, край карты), связь с TerraTerrain (water_level), панель
## «Вода» (постоянные подписи, значение справа, пресеты по группам и поиску). Без GPU (headless) - только модель.

const Dock := preload("res://addons/terra_water/editor/water_dock.gd")

var _o: TerraOcean


func before_each() -> void:
	_o = TerraOcean.new()
	add_child(_o)


func after_each() -> void:
	if is_instance_valid(_o):
		_o.free()


func _island_world() -> TerraWorld:
	return TerraWorld.create_memory({"spacing": 1.0, "levels": 6, "generator": {"type": "island_t1", "seed": 42,
		"center_x": 0.0, "center_z": 0.0, "sea_depth": 60.0}})


func test_current_and_defaults() -> void:
	assert_eq(TerraOcean.current(), _o, "the ocean in the tree is current")
	var o2 := TerraOcean.new()
	add_child(o2)
	assert_eq(TerraOcean.current(), o2, "the last one entered")
	o2.free()
	assert_eq(TerraOcean.current(), _o, "back to the first after free")
	assert_eq(_o.water_preset, "atlantic")
	assert_near(_o.wind_speed(), 0.836 * pow(5.0, 1.5), 1e-6, "Beaufort 5 by default")
	assert_null(_o.fft, "headless: no FFT node")
	assert_null(_o.surface, "headless: no surface")
	_o.sample(10.0, 20.0)
	assert_between(_o.out_height, -3.0, 3.0, "Gerstner fallback samples the sea")


func test_wind_speed_and_direction() -> void:
	_o.set_wind_speed(12.0)
	assert_near(_o.wind_speed(), 12.0, 1e-4, "m/s <-> Beaufort")
	_o.paused = true
	_o.wind_from = 90.0                     # с востока: дует на запад (-X)
	_o._physics_process(0.1)
	assert_near(_o.wind_dir.x, -1.0, 1e-3, "wind from the east blows to -X")
	assert_near(_o.wind_from_deg(), 90.0, 0.01)
	assert_near(_o.wind_from_target_deg(), 90.0, 0.01)


func test_quality_mapping() -> void:
	var want := {0: [192, 256, 1.0, 4096, 256, 0], 1: [256, 512, 0.5, 8192, 384, 20], 2: [256, 512, 0.5, 16384, 384, 28],
		3: [384, 512, 0.5, 16384, 512, 40]}
	for q in 4:
		var s := TerraOcean.quality_settings(q)
		var w: Array = want[q]
		assert_eq(int(s["grid"]), q)
		assert_eq(int(s["near_n"]), w[0], "near grid q%d" % q)
		assert_eq(int(s["foam_n"]), w[1], "foam map q%d" % q)
		assert_near(float(s["foam_texel"]), w[2], 1e-6)
		assert_eq(int(s["wp_max"]), w[3])
		assert_eq(int(s["wp_n"]), w[4])
		assert_eq(int(s["ssr_steps"]), w[5])
	_o.apply_quality(1)
	assert_eq(_o.quality, 1)
	_o.apply_quality(7)
	assert_eq(_o.quality, 3, "clamped")


func test_depth_map_from_world() -> void:
	var w := _island_world()
	var d := TerraOceanDepth.new(w, 129)
	d.build_now(0.0, 0.0, 0.0)
	assert_true(d.valid())
	assert_eq(d.level, 3, "8 m level for a 1 m world")
	assert_near(d.texel, 8.0, 1e-6)
	assert_near(d.size_m(), 128.0 * 8.0, 1e-6)
	# точки карты - отсчёты уровня: высоты совпадают с миром
	var worst := 0.0
	for p in [Vector2(0, 0), Vector2(-200, 136), Vector2(312, -96)]:
		var x := snappedf(p.x, 8.0)
		var z := snappedf(p.y, 8.0)
		worst = maxf(worst, absf(d.sample(x, z).x - w.height_at(x, z, 3, 3, true)))
	assert_lt(worst, 1e-3, "map = world heights (%.5f)" % worst)
	assert_near(d.sample(0, 0).y, 1.0, 1e-6, "weight 1 inside")
	assert_near(d.sample(d.x0, d.z0).y, 0.0, 1e-6, "weight 0 at the edge")
	assert_eq(d.sample(d.x0 - 100.0, 0.0), Vector2.ZERO, "outside: nothing")
	# уровень моря выше - рельеф ниже относительно моря
	var d2 := TerraOceanDepth.new(w, 129)
	d2.build_now(0.0, 0.0, 5.0)
	assert_near(d2.sample(0, 0).x, d.sample(0, 0).x - 5.0, 1e-4, "h_i is relative to the sea level")
	assert_false(d.needs_rebuild(10.0, 10.0, 0.0), "small move: same map")
	assert_true(d.needs_rebuild(d.size_m(), 0.0, 0.0), "far move: new map")
	assert_true(d.needs_rebuild(0.0, 0.0, 1.0), "sea level change: new map")


func test_depth_sign_and_sea_level() -> void:
	var w := _island_world()
	var f := w.generator.island()
	var c := f.center_world()
	var land := Vector2.INF
	var sea := Vector2.INF
	# суша и море у берега по лучу от центра острова
	for r in range(200, 4000, 20):
		var p := c + Vector2(float(r), 0.0)
		var h := w.height_at(p.x, p.y, 3, -1, true)
		if h > 3.0:
			land = p
		elif h < -5.0 and sea == Vector2.INF:
			sea = p
	assert_true(land != Vector2.INF and sea != Vector2.INF, "found land and sea")
	_o.depth_world = w
	_o.depth_map = null
	assert_near(_o.depth_at(sea.x, sea.y), _o.depth, 1e-6, "no map yet: global depth")
	assert_true(_o.build_depth_now(Vector3(c.x + 1500.0, 0.0, c.y)))
	assert_gt(_o.depth_at(sea.x, sea.y), 4.0, "sea: positive depth")
	assert_lt(_o.depth_at(land.x, land.y), -2.0, "land: negative depth (height above the sea)")
	var r := _o.land_rect()
	assert_near(r.w, float(TerraOceanDepth.N), 1e-6, "rect: points")
	assert_near(r.z, _o.depth_map.size_m(), 1e-6, "rect: size")
	assert_not_null(_o.land_tex, "texture for the shaders")
	assert_eq(_o.land_tex.get_width(), TerraOceanDepth.N)
	# море выше на 2 м - глубина больше на 2 м
	var d0 := _o.depth_at(sea.x, sea.y)
	_o.sea_level = 2.0
	_o.build_depth_now(Vector3(c.x + 1500.0, 0.0, c.y))
	assert_near(_o.depth_at(sea.x, sea.y), d0 + 2.0, 0.05, "sea level raises the depth")
	# поток: та же карта
	_o.depth_map.start(c.x + 1500.0, c.y, 2.0)
	assert_true(_o.depth_map.busy())
	_o.depth_map.wait()
	assert_false(_o.depth_map.busy())
	assert_near(_o.depth_at(sea.x, sea.y), d0 + 2.0, 0.05, "threaded build gives the same")


func test_terrain_link_water_level() -> void:
	var dir := tmp_path("water_link_world")
	var tw := TerraWorld.create(dir, {"spacing": 1.0, "levels": 6, "generator": {"type": "island_t1", "seed": 42,
		"center_x": 0.0, "center_z": 0.0, "sea_depth": 60.0}})
	assert_not_null(tw)
	var t := TerraTerrain.new()
	t.world_path = dir
	t.collision_in_game = false
	add_child(t)
	_o.sea_level = 1.5
	_o.terrain = _o.get_path_to(t)
	assert_eq(_o.terrain_node(), t)
	assert_near(t.water_level, 1.5, 1e-6, "terrain gets the sea level (wet shore)")
	_o.sea_level = -0.5
	assert_near(t.water_level, -0.5, 1e-6)
	assert_eq(_o.terrain_world(), t.world)
	assert_true(_o.build_depth_now(Vector3(2000.0, 0.0, 0.0)), "depth map from the linked terrain")
	assert_true(_o.depth_map.valid())
	t.free()
	assert_null(_o.terrain_node(), "freed terrain - no link")


func test_save_state_has_sea_level_and_swell() -> void:
	_o.sea_level = 3.0
	_o.swell_scale = 1.7
	var s := _o.save_state()
	_o.reset()
	_o.sea_level = 0.0
	_o.load_state(s)
	assert_near(_o.sea_level, 3.0, 1e-6)
	assert_near(_o.swell_scale, 1.7, 1e-6)
	assert_near(float(_o.swell_params()[1]), (0.12 * _o.target_hs() + 0.15) * 1.7, 1e-4, "swell scaled")


func test_scene_roundtrip() -> void:
	_o.name = "Ocean"
	_o.beaufort = 7.5
	_o.wind_from = 120.0
	_o.water_preset = "baltic"
	_o.quality = 1
	_o.sea_level = 4.0
	_o.foam_scale = 0.6
	var ps := PackedScene.new()
	assert_eq(ps.pack(_o), OK)
	var o2: TerraOcean = ps.instantiate()
	add_child(o2)
	assert_eq(o2.get_child_count(), 0, "internal nodes are not saved")
	assert_near(o2.beaufort, 7.5, 1e-6)
	assert_near(o2.wind_from_deg(), 120.0, 0.01, "wind turned at once on load")
	assert_eq(o2.water_preset, "baltic")
	assert_eq(String(o2.water.get("name", "")), String(TerraOcean.WATER_PRESETS["baltic"]["name"]))
	assert_eq(o2.quality, 1)
	assert_near(o2.sea_level, 4.0, 1e-6)
	assert_near(o2.foam_scale, 0.6, 1e-6)
	assert_eq(o2.swell_boost, 0.0, "no swell from loading the wind direction")
	o2.free()


func test_dock_rows() -> void:
	var d = Dock.new()
	add_child(d)
	d.bind(_o)
	for key in ["sea_level", "beaufort", "wind_from", "swell_scale", "foam_scale", "whitecap_scale", "foam_persistence", "quality"]:
		assert_true(d.rows.has(key), "row " + key)
	# подпись постоянная, значение - в поле справа фиксированной ширины
	assert_eq(d.slider_label("beaufort"), "Ветер, баллы Бофорта")
	var vl: Label = d.slider_value_label("beaufort")
	assert_gt(vl.custom_minimum_size.x, 40.0, "fixed-width value field")
	d.rows["beaufort"].value = 8.0
	assert_near(_o.beaufort, 8.0, 1e-6, "slider -> ocean")
	assert_eq(vl.text, "8.00")
	assert_eq(d.slider_label("beaufort"), "Ветер, баллы Бофорта", "label does not change with the value")
	d.rows["quality"].value = 0.0
	assert_eq(_o.quality, 0)
	d.rows["sea_level"].value = 2.5
	assert_near(_o.sea_level, 2.5, 1e-6)
	d._checks["paused"].button_pressed = true
	assert_true(_o.paused)
	# пресеты: все, группа, поиск, выбор
	TerraOcean._load_presets()
	d._group.select(0)
	d._search.text = ""
	d.fill_presets()
	assert_eq(d._presets.item_count, TerraOcean.WATER_ORDER.size(), "all presets listed")
	var gi := -1
	for i in d._group.item_count:
		if str(d._group.get_item_metadata(i)) == "lake":
			gi = i
	assert_gt(gi, 0, "lake group")
	d._group.select(gi)
	d.fill_presets()
	assert_eq(d._presets.item_count, TerraOcean.presets_in("lake").size(), "group filter")
	d._group.select(0)
	d._search.text = "балт"
	d.fill_presets()
	assert_gt(d._presets.item_count, 0, "search by Russian name")
	var idx := -1
	for i in d._presets.item_count:
		if str(d._presets.get_item_metadata(i)) == "baltic":
			idx = i
	assert_gt(idx, -1, "Baltic found")
	d._presets.select(idx)
	d._presets.item_selected.emit(idx)
	assert_eq(_o.water_preset, "baltic", "preset picked")
	assert_true(d.status_text().contains("м/с"), "status line")
	d.queue_free()
	await frames(1)


## Один тест на обе сборки движка: стоковый Godot (всё выключено) и свою, Mariner (возможности включены).
func test_engine_features() -> void:
	TerraWaterFeatures.ensure()
	var own := OS.has_feature("mariner") or str(Engine.get_version_info().get("build", "")) == "mariner"
	var async := ClassDB.class_has_method("RenderingDevice", "async_compute_begin")
	assert_eq(TerraWaterFeatures.mariner, own, "the engine build is recognised")
	assert_eq(TerraWaterFeatures.async_compute, async)
	assert_eq(TerraWaterFeatures.tex_async_bit != 0, async, "the async flag exists only with the async API")
	assert_eq(TerraWaterFeatures.buf_async_bit != 0, async)
	if not own:
		assert_false(TerraWaterFeatures.opaque_late, "stock Godot has no late opaque pass")
	if RenderingServer.get_rendering_device() == null:
		assert_false(TerraWaterFeatures.async_compute_active(), "no async queue without a rendering device")
	var inc := FileAccess.get_file_as_string(TerraWaterFeatures.INCLUDE)
	for line in inc.split("\n"):
		assert_false(line.strip_edges().begins_with("#define"), "the include on disk stays empty (only comments)")


func test_shaders_have_no_project_globals() -> void:
	for p in ["ocean_fft.gdshaderinc", "ocean.gdshader", "ocean_fft.gdshader", "ocean_fft_clear.gdshader"]:
		var src := FileAccess.get_file_as_string("res://addons/terra_water/shaders/" + p)
		assert_false(src.contains("global uniform"), p + ": no global uniforms")
		assert_false(src.contains("res://shaders/") and not src.contains("// #include \"res://shaders/hull"), p + ": addon paths")
	var sh: Shader = load("res://addons/terra_water/shaders/ocean_fft.gdshader")
	assert_not_null(sh)
