extends "res://tests/terra/framework/test_case.gd"
## T5 (M1): слои материалов земли — список в мире, краска в карте слоёв, сведение краёв запечённой плитки.


func test_layers_list_lives_in_the_world_meta() -> void:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 3})
	var l := TerraLayers.new(w)
	assert_eq(l.list().size(), 0, "no layers at first")
	var a := l.add("res://nowhere/mud.json", "Грязь")
	var b := l.add("res://nowhere/moss.json", "", 2.0)
	assert_eq([a, b], [0, 1], "ids are given in order")
	assert_eq(l.base(), a, "the first layer added is the base one")
	l.set_base(b)
	assert_eq(l.base(), b, "the base layer can be changed")
	l.set_base(a)
	assert_true(w.meta_dirty, "world meta is dirty after adding a layer")
	assert_eq(str(l.find(b).get("name")), "moss", "name from the file name when the file is not there")
	assert_near(float(l.find(b).get("tile")), 2.0, 1e-6, "tile size kept")
	l.remove(a)
	assert_eq(l.base(), b, "the base layer removed — the first of the rest becomes the base")
	var c := l.add("res://nowhere/rock.json")
	assert_eq(c, 0, "a freed id is reused only after removal")
	assert_eq(int(l.find(b).get("id")), 1, "other layers keep their ids")
	# список — в world.json
	var d := w.to_dict()
	assert_eq(((d["meta"] as Dictionary)[TerraLayers.KEY] as Array).size(), 2, "layers are saved with the world meta")
	var full := TerraLayers.new(TerraWorld.create_memory({"spacing": 1.0, "levels": 3}))
	for i in TerraLayers.MAX + 1:
		full.add("res://nowhere/%d.json" % i)
	assert_eq(full.add("res://nowhere/more.json"), -1, "no more than %d layers" % (TerraLayers.MAX + 1))


func test_paint_brush_writes_the_layer_and_eraser_returns_auto() -> void:
	if not ClassDB.class_exists(&"TerraCore"):
		skip("terracore not loaded")
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 3})
	var t := w.editable_tile(0, 0, 0)
	var hh := PackedFloat32Array()
	hh.resize(t.n * t.n)
	hh.fill(10.0)
	t.heights = hh
	w.mark_dirty(t)
	var br := TerraBrush.new()
	br.world = w
	br.op = TerraBrush.Op.PAINT
	br.radius = 6.0
	br.strength = 1.0
	br.hardness = 1.0
	br.surface = 5
	br.begin_stroke(40.0, 40.0)
	br.dab(40.0, 40.0, 1.0 / 30.0)
	br.end_stroke()
	var cw := w.control_at(40.0, 40.0)
	assert_true(TerraControl.base(cw) == 5 or (TerraControl.overlay(cw) == 5 and TerraControl.blend(cw) == 255), "layer 5 under the brush")
	assert_eq(TerraControl.base(w.control_at(60.0, 60.0)), TerraControl.AUTO, "outside the brush — auto")
	br.surface = TerraControl.AUTO
	br.begin_stroke(40.0, 40.0)
	br.dab(40.0, 40.0, 1.0 / 30.0)
	br.end_stroke()
	cw = w.control_at(40.0, 40.0)
	assert_true(TerraControl.base(cw) == TerraControl.AUTO or (TerraControl.overlay(cw) == TerraControl.AUTO and TerraControl.blend(cw) == 255),
		"eraser returns auto")


func test_seamless_tile_has_no_jump_at_the_edges() -> void:
	# картинка-уклон: слева 0, справа 255 — на шве скачок во весь диапазон; после сведения его нет
	var n := 64
	var data := PackedByteArray()
	data.resize(n * n * 4)
	for y in n:
		for x in n:
			var i := (y * n + x) * 4
			data[i] = int(255.0 * x / (n - 1))
			data[i + 1] = int(255.0 * y / (n - 1))
			data[i + 2] = 128
			data[i + 3] = 255
	var img := Image.create_from_data(n, n, false, Image.FORMAT_RGBA8, data)
	var out := TerraLayerBake.seamless(img).get_data()
	var jump_x := 0
	var jump_y := 0
	var inner := 0
	for k in n:
		jump_x = maxi(jump_x, absi(out[(k * n) * 4] - out[(k * n + n - 1) * 4]))
		jump_y = maxi(jump_y, absi(out[k * 4 + 1] - out[((n - 1) * n + k) * 4 + 1]))
	for y in range(1, n):
		for x in range(1, n):
			inner = maxi(inner, absi(out[(y * n + x) * 4] - out[(y * n + x - 1) * 4]))
			inner = maxi(inner, absi(out[(y * n + x) * 4 + 1] - out[((y - 1) * n + x) * 4 + 1]))
	print("    seamless: jump across the edge x %d, y %d (was 255); largest step inside %d" % [jump_x, jump_y, inner])
	assert_lt(jump_x, 12, "no jump across the left / right edge")
	assert_lt(jump_y, 12, "no jump across the top / bottom edge")
	assert_lt(inner, 40, "no new jumps inside")
	# середина плитки не тронута
	var c := (n / 2 * n + n / 2) * 4
	assert_eq(out[c], data[c], "the middle of the tile is the original")


func test_default_base_layer_is_mud_from_the_material_library() -> void:
	# папка данных в тестах — user:// (runner): набор «Грязная дорога» записывается туда, слой «Грязь» — основной
	var dir := BpPaths.dir("materials")
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 3})
	var l := TerraLayers.new(w)
	var id := l.ensure_default()
	assert_eq(id, 0, "a world without layers gets the default layer")
	assert_eq(l.base(), 0, "…and it is the base one")
	var path := str(l.find(0).get("material", ""))
	assert_true(path.begins_with(dir) and FileAccess.file_exists(path), "its material is a project in the material library (%s)" % path)
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	assert_true(d is Dictionary and str(d.get("name", "")) in TerraLayers.DEFAULT_NAMES, "the project is «Mud»")
	assert_eq(str(l.find(0).get("name")), "Грязь", "layer name")
	assert_eq(l.ensure_default(), -1, "not added twice")
	l.remove(0)
	assert_eq(l.ensure_default(), -1, "the user removed all layers — the default does not come back")
	# второй мир берёт тот же проект из библиотеки, а не пишет новый
	var l2 := TerraLayers.new(TerraWorld.create_memory({"spacing": 1.0, "levels": 3}))
	l2.ensure_default()
	assert_eq(str(l2.find(0).get("material", "")), path, "another world uses the same project file")


func _noise_image(n: int, two: bool) -> Image:
	# шум по пикселям; two — левая половина тёмная и гладкая, правая светлая и пёстрая
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var data := PackedByteArray()
	data.resize(n * n * 4)
	for y in n:
		for x in n:
			var right := two and x >= n / 2
			for c in 4:
				data[(y * n + x) * 4 + c] = (170 + rng.randi_range(-40, 40)) if right else (90 + rng.randi_range(-4, 4))
	return Image.create_from_data(n, n, false, Image.FORMAT_RGBA8, data)


func test_detail_level_keeps_only_what_the_coarser_map_lacks() -> void:
	# плавный уклон (он есть в карте крупнее) + шахматка в пиксель (её там нет): остаётся шахматка вокруг 128
	var n := 128
	var data := PackedByteArray()
	data.resize(n * n * 4)
	for y in n:
		for x in n:
			for c in 4:
				data[(y * n + x) * 4 + c] = 40 + x + (20 if (x + y) % 2 == 0 else 0)
	var img := Image.create_from_data(n, n, false, Image.FORMAT_RGBA8, data)
	img.generate_mipmaps()
	var out := TerraLayerBake.residual(img).get_data()
	var worst := 0
	for y in range(16, n - 16):
		for x in range(16, n - 16):
			var want := 128 + (10 if (x + y) % 2 == 0 else -10)
			worst = maxi(worst, absi(out[(y * n + x) * 4] - want))
	print("    residual: largest error %d of 255" % worst)
	assert_lt(worst, 4, "the slope is gone, the checker stays")
	var far := img.get_mipmap_offset(TerraLayerBake.STEP_MIP)
	assert_eq(out.slice(far).count(128), out.size() - far, "from the mip of the coarser map on — exactly nothing")


func test_averaged_normals_turn_into_roughness() -> void:
	# нормали через пиксель наклонены в разные стороны: на первом мип-уровне наклона нет, поверхность стала матовее
	var n := 16
	var data := PackedByteArray()
	data.resize(n * n * 4)
	for y in n:
		for x in n:
			var i := (y * n + x) * 4
			data[i] = 128 + (70 if x % 2 == 0 else -70)
			data[i + 1] = 128
			data[i + 2] = 128
			data[i + 3] = 255
	var img := TerraLayerBake.mips(Image.create_from_data(n, n, false, Image.FORMAT_RGBA8, data), true)
	var o := img.get_mipmap_offset(1)
	var d := img.get_data()
	print("    normals: roughness 0.50 -> %.2f, tilt %d" % [d[o + 2] / 255.0, d[o] - 128])
	assert_true(absi(d[o] - 128) <= 1, "opposite tilts cancel out")
	assert_gt(float(d[o + 2]), 128.0 * 1.2, "…and the surface gets rougher")
	assert_near(TerraLayerBake.toksvig(0.5, 1.0), 0.5, 1e-6, "a full-length normal changes nothing")


func test_two_kinds_of_surface_get_two_detail_windows() -> void:
	var img := _noise_image(256, true)
	var r := TerraLayerBake.classes(img, img)
	assert_eq((r["windows"] as Array).size(), 2, "two kinds: %s" % [r["info"]])
	var a: Vector2 = r["windows"][0]
	var b: Vector2 = r["windows"][1]
	assert_true(minf(a.x, b.x) + 0.125 <= 0.5 and maxf(a.x, b.x) >= 0.5, "each window lies in its own half (%s, %s)" % [a, b])
	var mask: Image = r["mask"]
	assert_true(absf(mask.get_pixel(64, 256).r - mask.get_pixel(448, 256).r) > 0.9, "the mask tells the halves apart")
	var plain := _noise_image(256, false)
	r = TerraLayerBake.classes(plain, plain)
	assert_eq((r["windows"] as Array).size(), 1, "one kind of surface — one window: %s" % [r["info"]])
	assert_true(r["mask"] == null, "…and no mask")


func test_layer_pattern_is_exact_far_from_the_origin() -> void:
	# место в плитке считается в double: сдвиг начала координат узор не двигает, доли — не хуже 1e-6
	var tl := PackedFloat32Array([4.0, 3.0])
	var a := TerraRenderer.layer_origins(tl, 123456.0 + 0.001, 10.0, -98765.0)
	assert_near((a[0][0] as Vector3).x, 0.001 / 4.0, 1e-6, "tile of 4 m at 123 km")
	assert_near((a[0][1] as Vector3).z, fposmod(-98765.0 / 3.0, 1.0), 1e-6, "tile of 3 m at −98 km")
	assert_near((a[1][0] as Vector3).x, fposmod(123456.001 / 4.0 * TerraRenderer.FAR_K, 1.0), 1e-6, "the far copy of the tile")
