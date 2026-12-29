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
