extends "res://tests/terra/framework/test_case.gd"
## T5: слои материалов на видеокарте — каскад запечённых карт (TerraLayerBake) и общий материал рельефа и объёма
## (terra_layers.gdshaderinc). Нужен рендерер (с окном).


func _write_pack(pack: String) -> Dictionary:
	var dir := tmp_path("gpu_layers_" + pack)
	DirAccess.make_dir_recursive_absolute(dir)
	var out := {}
	for pr: Dictionary in JSON.parse_string(FileAccess.get_file_as_string("res://addons/blueprints/material/packs/%s.json" % pack)):
		var bp: Dictionary = pr["blueprint"]
		bp["name"] = pr["name"]
		var path := dir.path_join(BpGlsl.ident(str(bp.get("id", pr["name"]))) + ".json")
		var f := FileAccess.open(path, FileAccess.WRITE)
		f.store_string(BpSchema.stringify(bp, " "))
		f.close()
		out[pr["name"]] = path
	return out


## Резкость кадра: средняя разница соседних пикселей по яркости, 0…255.
static func _sharp(img: Image) -> float:
	img.convert(Image.FORMAT_L8)
	var d := img.get_data()
	var w := img.get_width()
	var s := 0.0
	for i in range(1, d.size()):
		if i % w != 0:
			s += absi(d[i] - d[i - 1])
	return s / d.size()


func test_gpu_detail_cascade_and_volume_material() -> void:
	if DisplayServer.get_name() == "headless":
		skip("no renderer (headless)")
		return
	if not ClassDB.class_exists(&"TerraCore"):
		skip("terracore not loaded")
		return
	var vp := SubViewport.new()
	vp.size = Vector2i(320, 240)
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(vp)
	var t := TerraTerrain.new()
	t.world_path = tmp_path("gpu_layers_world")
	t.collision_in_game = false
	vp.add_child(t)
	var cam := Camera3D.new()
	cam.near = 0.01
	vp.add_child(cam)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, 40, 0)
	vp.add_child(sun)
	cam.position = Vector3(0, 30, 0)
	cam.make_current()
	await frames(40)
	var b: TerraLayerBake = t.renderer.layer_bake
	b.size = 256                # тесту хватает, а программному рендеру быстрее
	t.world.meta[TerraLayers.KEY_INIT] = true
	for l: Dictionary in t.layers.list().duplicate():
		t.layers.remove(int(l["id"]))
	var mats := _write_pack("moss")
	t.layers.add(mats["Moss carpet"], "moss", 4.0)
	t.layers.add(mats["Mud"], "mud", 4.0)
	var guard := 0
	await frames(3)
	while b.busy and guard < 3000:
		await frames(1)
		guard += 1
	assert_eq(b.problems.size(), 0, "no problems: %s" % [b.problems])
	# мох и земля под ним — два вида поверхности, грязь — один
	assert_eq(Array(b.det_first), [0, 2 * TerraLayerBake.LEVELS], "detail levels of the layers follow one another")
	assert_eq(Array(b.det_masks), [0, -1], "moss carpet has two kinds of surface, mud has one")
	assert_eq(b.det_a.get_layers(), 3 * TerraLayerBake.LEVELS, "three detail sets in all")
	assert_eq(Array(b.state_slot), [0, 1, 2, 3, -1, -1, -1, -1], "moss brings its own wet, dry, ice and snow; mud has none")
	assert_true(b.state_a != null and b.state_a.get_layers() == 4 and b.state_k.size() == 4, "maps of the own states")
	assert_true(b.poro.size() == 2 and b.poro[0] > 0.05 and b.poro[0] <= 1.0, "porosity of the materials: %s" % [b.poro])
	# вблизи каскад даёт деталь, которой нет в основной карте
	var h := t.world.height_at(0.0, 0.0)
	cam.position = Vector3(0, h + 0.15, 0)
	cam.look_at(cam.position + Vector3(0.05, -0.15, -0.05))
	await frames(4)
	var with_det := _sharp(vp.get_texture().get_image())
	var none := PackedInt32Array()
	none.resize(64)
	none.fill(-1)
	t.renderer.material.set_shader_parameter("terra_det_first", none)
	await frames(4)
	var without := _sharp(vp.get_texture().get_image())
	print("    layers: sharpness at 15 cm — %.2f with the detail levels, %.2f without" % [with_det, without])
	assert_gt(with_det, without * 1.5, "the detail levels show at 15 cm")
	# объём рисуется теми же слоями
	var vm := TerraVoxelPiece.material()
	for k in ["terra_layer_a", "terra_det_a", "terra_layer_slot", "terra_layer_org", "terra_control", "terra_lv_a", "terra_ctl_b", "terra_cam"]:
		assert_true(vm.get_shader_parameter(k) != null and vm.get_shader_parameter(k) == t.renderer.material.get_shader_parameter(k), "volume pieces have the same " + k)
	assert_true(vm.get_shader_parameter("terra_layers_on"), "layers are on for volume pieces")
	# состояния: мокрая земля темнее, снег белый, под сводом (объём ниже верха рельефа) их нет — это видно по кадрам
	t.renderer._pcache.erase(t.renderer.material)
	t.renderer._push_layers()
	cam.position = Vector3(0, h + 3.0, 0)
	cam.look_at(cam.position + Vector3(0.05, -1.0, -0.05))
	sun.visible = false                  # без блика: сравнивается цвет
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color.WHITE
	env.environment.ambient_light_energy = 20.0      # Compatibility гасит тёмное (любой материал с цветом ниже 0.03 — чёрный)
	env.environment.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	vp.add_child(env)
	var lum := {}
	var px := {}
	for s: Array in [["dry", 0.0, 0.0, 0.0], ["dusty", 0.0, 0.0, 1.0], ["wet", 1.0, 0.0, 0.0], ["snow", 0.0, 1.0, 0.0]]:
		t.wetness = s[1]
		t.snow = s[2]
		t.dry = s[3]
		await frames(4)
		var img := vp.get_texture().get_image()
		img.resize(1, 1, Image.INTERPOLATE_TRILINEAR)
		px[s[0]] = img.get_pixel(0, 0).srgb_to_linear()
		if s[0] == "dusty":
			# то же самое по общим формулам, без своих состояний
			var slot := PackedInt32Array()
			slot.resize(256)
			slot.fill(-1)
			t.renderer.material.set_shader_parameter("terra_st_slot", slot)
			await frames(3)
			var com := vp.get_texture().get_image()
			com.resize(1, 1, Image.INTERPOLATE_TRILINEAR)
			px["common"] = com.get_pixel(0, 0).srgb_to_linear()
			t.renderer._pcache.erase(t.renderer.material)
			t.renderer._push_layers()
		lum[s[0]] = img.get_pixel(0, 0).get_luminance()
	print("    layers: brightness dry %.3f, wet %.3f, snow %.3f" % [lum["dry"], lum["wet"], lum["snow"]])
	assert_true(lum["wet"] < lum["dry"] * 0.9, "wet ground is darker")
	assert_true(lum["snow"] > lum["dry"] * 2.0 and lum["snow"] > 0.5, "snow is white")
	print("    layers: plain %s, dried its own way %s, by the common formula %s" % [px["dry"], px["dusty"], px["common"]])
	var own: float = absf(px["dusty"].r - px["common"].r) + absf(px["dusty"].g - px["common"].g) + absf(px["dusty"].b - px["common"].b)
	assert_gt(own, 0.1 * (px["dusty"].r + px["dusty"].g + px["dusty"].b), "the material dries its own way")
	assert_near((vm.get_shader_parameter("terra_wx") as PackedVector4Array)[0].w, 1.0, 1e-6, "volume pieces get the same states")
	# глубокий снег закрывает мох целиком: проплешин нет нигде в кадре (снято при снеге 1)
	var deepest := vp.get_texture().get_image()
	deepest.resize(48, 48, Image.INTERPOLATE_TRILINEAR)
	var darkest := 1.0
	for y in 48:
		for x in 48:
			darkest = minf(darkest, deepest.get_pixel(x, y).get_luminance())
	print("    layers: darkest spot under full snow %.3f" % darkest)
	assert_gt(darkest, 0.6, "deep snow hides the material")
	# ниже уровня моря снега нет — земля просто мокрая
	t.water_level = h + 1000.0
	await frames(4)
	var deep := vp.get_texture().get_image()
	deep.resize(1, 1, Image.INTERPOLATE_TRILINEAR)
	assert_lt(deep.get_pixel(0, 0).get_luminance(), lum["dry"], "no snow under the sea: wet ground")
	t.water_level = -100000.0
	# правило: слой, которому подходит вся земля, рисуется точно так же, как если бы он был основным
	t.wetness = 0.0
	t.snow = 0.0
	var shot := func() -> PackedByteArray:
		await frames(4)
		return vp.get_texture().get_image().get_data()
	# пока грузятся подробные тайлы, рельеф меняется — кадры сравниваются после
	guard = 0
	while (t.streamer.pending_count() > 0 or t.renderer.gpu.valid_mask(0) != 511) and guard < 3000:
		await frames(1)
		guard += 1
	var moss_px: PackedByteArray = await shot.call()
	t.layers.set_rule(1, {"on": true, "edge": 0.0, "scale": 12.0, "when": [{"field": "height", "min": -9000.0, "max": null, "soft": 1.0}]})
	guard = 0
	await frames(2)
	while t.renderer.rules.busy() and guard < 3000:
		await frames(1)
		guard += 1
	var ruled_px: PackedByteArray = await shot.call()
	assert_true(vm.get_shader_parameter("terra_rules") != null and vm.get_shader_parameter("rules_min_level") == TerraRules.MIN_LEVEL, "volume pieces get the rules")
	# краска сильнее правил: основной слой, покрашенный поверх, закрывает слой правила
	for z in range(-1, 1):
		for x in range(-1, 1):
			var pt := t.world.editable_tile(0, x, z)
			pt.control.resize(pt.n * pt.n)
			pt.control.fill(TerraControl.encode(0))
			t.world.tile_layers_changed.emit(pt)
	var painted_px: PackedByteArray = await shot.call()
	assert_true(painted_px == moss_px, "paint wins over the rule")
	for z in range(-1, 1):
		for x in range(-1, 1):
			var pt := t.world.editable_tile(0, x, z)
			pt.control.fill(TerraControl.DEFAULT)
			t.world.tile_layers_changed.emit(pt)
	var none_rule := {}
	t.layers.set_rule(1, none_rule)
	var off_px: PackedByteArray = await shot.call()
	t.renderer.layer_bake.base_slot = 1
	t.renderer._push_layers()
	var mud_px: PackedByteArray = await shot.call()
	assert_true(ruled_px == mud_px and ruled_px != moss_px, "a rule that fits everywhere draws its layer")
	assert_true(off_px == moss_px, "rule removed — the base layer is back")
	vp.queue_free()
	await frames(2)
	assert_true(vm.get_shader_parameter("terra_layer_a") == null, "the maps are let go with the terrain")
	assert_true(not vm.get_shader_parameter("terra_layers_on"), "…and the layers are off")
