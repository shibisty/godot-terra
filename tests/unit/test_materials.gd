extends "res://tests/framework/test_case.gd"
## TS6c: «Лаборатория материалов» — все рецепты читаются (наследование), 16 тайлов Ванга без стыков (поля соседей
## совпадают), середины разные, раскладка по хешу использует все тайлы, каналы осмысленны (вода в следах, блёстки
## у песка, трещины — углубления), экспорт атласов, панель: слои добавить / переставить / удалить, пересчёт в фоне.

const MatPanel := preload("res://addons/terra/editor/terra_material_panel.gd")


func before_each() -> void:
	if not TerraMaterialLab.available():
		skip("terracore 0.8 not loaded")


func test_recipes_resolve() -> void:
	if _res["skip"] != "":
		return
	var list := TerraPresets.shared().material_list()
	assert_gt(list.size(), 7, "8+ recipes")
	for it in list:
		var r := TerraMaterialLab.recipe(it[0])
		assert_false(r.is_empty(), it[0])
		var nd := TerraMaterialLab.to_native(r, 64)
		assert_gt((nd["ops"] as Array).size(), 0, "%s has layers" % it[0])
		assert_eq(nd["res"], 64)
	var dry := TerraMaterialLab.recipe("mud_dry")
	var base := TerraMaterialLab.recipe("mud_natural")
	# наследование: слои сливаются по id (свои новые — добавляются)
	assert_eq((dry["layers"] as Array).size(), (base["layers"] as Array).size() + 1, "layers merged by id + dry_cracks")
	for L in dry["layers"]:
		if L["id"] == "water":
			assert_near(float(L["level"]), -0.09, 1e-6, "override")
		if L["id"] == "boots":
			assert_eq(str(L["shape"]), "boot", "inherited field")


func _seam(lab: TerraMaterialLab) -> float:
	var g := TerraMaterialLab.GUTTER
	var S := lab.tile_size()
	var res := lab.res
	var worst := 0.0
	for a in 16:
		for b in 16:
			if ((a >> 1) & 1) == (b & 1) and ((a >> 3) & 1) == ((b >> 2) & 1):
				var ha: PackedFloat32Array = lab.tiles[a]["height"]
				var hb: PackedFloat32Array = lab.tiles[b]["height"]
				for j in range(0, S, 3):
					for k in range(-g, g):
						worst = maxf(worst, absf(ha[j * S + g + res + k] - hb[j * S + g + k]))
	return worst


func _seam_z(lab: TerraMaterialLab) -> float:
	var g := TerraMaterialLab.GUTTER
	var S := lab.tile_size()
	var res := lab.res
	var worst := 0.0
	for a in 16:
		for b in 16:
			if ((a >> 2) & 1) == (b & 1) and ((a >> 3) & 1) == ((b >> 1) & 1):
				var ha: PackedFloat32Array = lab.tiles[a]["height"]
				var hb: PackedFloat32Array = lab.tiles[b]["height"]
				for i in range(0, S, 3):
					for k in range(-g, g):
						worst = maxf(worst, absf(ha[(g + res + k) * S + i] - hb[(g + k) * S + i]))
	return worst


func test_all_presets_seamless() -> void:
	if _res["skip"] != "":
		return
	# все рецепты (многослойные: пятна, консистенция, мокрость, цепочки следов, слои грунта, конструктор) — без швов
	for it in TerraPresets.shared().material_list():
		var lab := TerraMaterialLab.new()
		assert_true(lab.bake(TerraMaterialLab.recipe(it[0]), 96), it[0])
		assert_lt(_seam(lab), 1e-5, "%s: x seam" % it[0])
		assert_lt(_seam_z(lab), 1e-5, "%s: z seam" % it[0])


func test_bake_seamless_and_channels() -> void:
	if _res["skip"] != "":
		return
	var lab := TerraMaterialLab.new()
	assert_true(lab.bake(TerraMaterialLab.recipe("mud_tracks"), 128))
	assert_eq(lab.tiles.size(), 16)
	assert_eq(lab.tile_size(), 128 + 2 * TerraMaterialLab.GUTTER)
	assert_lt(_seam(lab), 1e-5, "neighbours match in the gutter")
	# вода есть (в следах ниже уровня), середины разные
	var water := 0
	for t in lab.tiles:
		var ex: PackedByteArray = t["extra"]
		for i in range(0, ex.size(), 4):
			if ex[i] > 0:
				water += 1
	assert_gt(water, 10, "puddles in prints")
	var a: PackedFloat32Array = lab.tiles[1]["height"]
	var b: PackedFloat32Array = lab.tiles[14]["height"]
	var d := 0.0
	for i in range(0, a.size(), 7):
		d += absf(a[i] - b[i])
	assert_gt(d, 0.1, "tiles differ")
	var img := lab.compose(3, 2, 2, 0)
	assert_eq(img.get_width(), 3 * 128 / 2)
	assert_eq(img.get_height(), 2 * 128 / 2)
	# все 16 тайлов в раскладке
	var used := {}
	for z in 12:
		for x in 12:
			used[TerraNative.core().call("material_tile_index", x, z, 3)] = true
	assert_eq(used.size(), 16)
	# песок искрится, глина — трещины (углубления)
	var sand := TerraMaterialLab.new()
	sand.bake(TerraMaterialLab.recipe("sand_ripples"), 128)
	var gl := 0
	var se: PackedByteArray = sand.tiles[0]["extra"]
	for i in range(1, se.size(), 4):
		if se[i] > 0:
			gl += 1
	assert_gt(gl, 20, "sand glints")
	var clay := TerraMaterialLab.new()
	clay.bake(TerraMaterialLab.recipe("clay_cracked"), 128)
	var hc: PackedFloat32Array = clay.tiles[0]["height"]
	var lo := 1.0
	for v in hc:
		lo = minf(lo, v)
	assert_lt(lo, -0.004, "cracks are deep")
	assert_lt(_seam(clay), 1e-5, "cracks seamless")


func test_export() -> void:
	if _res["skip"] != "":
		return
	var lab := TerraMaterialLab.new()
	lab.bake(TerraMaterialLab.recipe("pebbles"), 64)
	var dir := tmp_path("mat_export")
	assert_eq(lab.export(dir), OK)
	for f in ["albedo.png", "normal.png", "extra.png", "height.exr", "material.json"]:
		assert_true(FileAccess.file_exists(dir.path_join(f)), f)
	var im := Image.load_from_file(dir.path_join("albedo.png"))
	assert_eq(im.get_width(), 4 * (64 + 2 * TerraMaterialLab.GUTTER))
	var info = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("material.json")))
	assert_eq(int(info["res"]), 64)
	assert_eq(str(info["layout"]), "corner_wang_2x2_4x4")


func test_panel_layers_and_rebake() -> void:
	if _res["skip"] != "":
		return
	var p = MatPanel.new()
	add_child(p)
	p.load_recipe("forest_litter")
	var n: int = (p.rec["layers"] as Array).size()
	p.add_layer("cracks")
	assert_eq((p.rec["layers"] as Array).size(), n + 1)
	assert_eq(str(p.rec["layers"][n]["op"]), "cracks")
	assert_eq(str(p.rec["layers"][n]["id"]), "cracks1")
	p.move_layer(n, -1)
	assert_eq(str(p.rec["layers"][n - 1]["op"]), "cracks", "moved up")
	p.remove_layer(n - 1)
	assert_eq((p.rec["layers"] as Array).size(), n)
	p.schedule(false, 0.0)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 60000:   # по времени: число кадров без vsync ничего не говорит
		await frames(1)
		if p.last_image != null and p._task < 0 and p._dirty_t < 0.0:
			break
	assert_not_null(p.last_image, "preview baked in background")
	assert_eq(MatPanel.slug("Грязь со следами 2"), "gryaz_so_sledami_2")
	# пипетка: цвет материала (без света) под пикселем превью → в точку градиента
	var cp := ColorPickerButton.new()
	add_child(cp)
	var got := []
	cp.color_changed.connect(func(c: Color): got.append(c))
	p.arm(cp, "тест")
	assert_true(p._view.armed)
	p._on_view_picked(Vector2i(100, 120), Color.RED, false)
	assert_eq(got.size(), 1)
	assert_true(cp.color.is_equal_approx(p.albedo_at_pixel(Vector2i(100, 120))), "albedo under the pixel")
	assert_false(cp.color.is_equal_approx(Color.RED))
	p._on_view_picked(Vector2i(5, 5), Color.RED, true)
	assert_true(cp.color.is_equal_approx(Color.RED), "Shift — as shown")
	p.disarm()
	assert_false(p._view.armed)
	cp.queue_free()
	# приближение колесом: точка под курсором остаётся на месте, кадр меньше
	p.set_view(4.0, Vector2(1, 1))
	var at := Vector2(0.75, 0.25)
	var wp: Vector2 = p.view_c + (at - Vector2(0.5, 0.5)) * p.view_w
	p._on_nav_zoom(0.5, at)
	assert_near(p.view_w, 2.0, 1e-6)
	assert_true((p.view_c + (at - Vector2(0.5, 0.5)) * p.view_w).is_equal_approx(wp), "point under cursor stays")
	p._render_view(64)
	assert_eq(p.last_image.get_width(), 64)
	assert_near(float(p._view_meta["width"]), 2.0, 1e-6)
	p.queue_free()
	await frames(1)


func test_micro_level_and_view() -> void:
	if _res["skip"] != "":
		return
	var rec := TerraMaterialLab.recipe("mud_tracks")
	var mr := TerraMaterialLab.micro_recipe(rec)
	assert_near(float(mr["tile_m"]), 0.1, 1e-6)
	var has_grain := false
	for L in mr["layers"]:
		if L["op"] == "grain":
			has_grain = true
	assert_true(has_grain, "micro takes the recipe's grain")
	var lab := TerraMaterialLab.new()
	lab.bake(rec, 128)
	assert_true(lab.bake_micro(rec, 128))
	assert_lt(_seam(lab.micro), 1e-5, "micro tiles seamless too")
	# средняя яркость микро = 0.5 (модуляция не темнит)
	var s := 0.0
	var n := 0
	for t in lab.micro.tiles:
		var a: PackedByteArray = t["albedo"]
		for i in range(0, a.size(), 4 * 13):
			s += a[i]
			n += 1
	assert_near(s / n / 255.0, 0.5, 0.03, "micro albedo normalized")
	# вид с камеры: вблизи микро меняет картинку, издали — нет
	var near_on := lab.view(0.15, 96, true)
	var near_off := lab.view(0.15, 96, false)
	var far_on := lab.view(12.0, 96, true)
	var far_off := lab.view(12.0, 96, false)
	assert_gt(_img_diff(near_on, near_off), 0.01, "micro visible close")
	assert_lt(_img_diff(far_on, far_off), 0.002, "micro gone far")


func test_zoom_view() -> void:
	var v = preload("res://addons/terra/editor/terra_zoom_view.gd").new()
	add_child(v)
	v.size = Vector2(400, 300)
	var img := Image.create(200, 100, false, Image.FORMAT_RGBA8)
	img.fill(Color.BLUE)
	img.set_pixel(150, 20, Color.RED)
	v.set_image(img, false)
	assert_near(v.base_scale(), 2.0, 1e-6)
	var s: Vector2 = v.image_to_screen(Vector2(150.5, 20.5))
	assert_eq(v.pixel_at(s), Vector2i(150, 20))
	var w0: Vector2 = v.screen_to_image(Vector2(300, 100))
	v.zoom_at(Vector2(300, 100), 4.0)
	assert_near(v.zoom, 4.0, 1e-6)
	assert_true((v.screen_to_image(Vector2(300, 100)) as Vector2).is_equal_approx(w0), "point under cursor stays")
	var got := []
	v.picked.connect(func(px, col, sh): got.append([px, col]))
	v.armed = true
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = true
	e.position = v.image_to_screen(Vector2(150.5, 20.5))
	v._gui_input(e)
	e = e.duplicate()
	e.pressed = false
	v._gui_input(e)
	assert_eq(got.size(), 1)
	assert_true((got[0][1] as Color).is_equal_approx(Color.RED))
	v.fit()
	assert_near(v.zoom, 1.0, 1e-6)
	v.queue_free()


func _img_diff(a: Image, b: Image) -> float:
	var d := 0.0
	for y in a.get_height():
		for x in a.get_width():
			var p := a.get_pixel(x, y)
			var q := b.get_pixel(x, y)
			d += absf(p.r - q.r) + absf(p.g - q.g) + absf(p.b - q.b)
	return d / (a.get_width() * a.get_height() * 3.0)


func test_library_wang_and_micro_params() -> void:
	if _res["skip"] != "":
		return
	var lib := TerraSurfaceLibrary.default_library()
	lib.wang_size = 512
	lib.micro_size = 512
	lib.surfaces[1].material_id = "pebbles"
	lib.build()
	assert_not_null(lib.wang_albedo)
	assert_not_null(lib.micro_albedo)
	assert_eq(lib.wang_albedo.get_layers(), 1)
	var sp := lib.shader_params()
	var d: Vector4 = sp["d"][1]
	var e: Vector4 = sp["e"][1]
	var f: Vector4 = sp["f"][1]
	assert_eq(d.x, 0.0, "wang layer")
	assert_eq(e.x, 0.0, "micro layer")
	assert_near(f.x, 10.0, 1e-3, "1 / micro tile")
	assert_gt(f.z, 0.0, "POM depth")
	assert_near((sp["a"][1] as Vector4).x, 0.5, 1e-6, "scale = recipe tile 2 m")
	assert_eq((sp["d"][0] as Vector4).x, -1.0, "plain surface")
	# дисковый кэш: новая библиотека того же размера — без запекания (из user://terra_cache), формат сжатый
	TerraSurfaceLibrary._cache.clear()
	var lib2 := TerraSurfaceLibrary.default_library()
	lib2.wang_size = 512
	lib2.micro_size = 512
	lib2.surfaces[1].material_id = "pebbles"
	var t0 := Time.get_ticks_msec()
	lib2.build()
	assert_lt(Time.get_ticks_msec() - t0, 3000, "loaded from disk cache")
	assert_not_null(lib2.wang_albedo)
	assert_true(lib2.wang_albedo.get_format() != Image.FORMAT_RGBA8, "compressed (DXT)")


## M1a: слой «Объём» (крошки плотностью у поверхности) — бесшовный, меняет рельеф, поры ниже, наросты выше.
func test_volume_layer_seamless() -> void:
	var base := TerraMaterialLab.recipe("mud_natural")
	base["res"] = 128
	var rec := base.duplicate(true)
	(rec["layers"] as Array).append({"op": "volume", "id": "vol1", "amp": 0.006, "scale": 0.05, "patchiness": 0.5})
	var lab := TerraMaterialLab.new()
	assert_true(lab.bake(rec))
	assert_lt(_seam(lab), 1e-5, "volume: x seam")
	assert_lt(_seam_z(lab), 1e-5, "volume: z seam")
	var lab0 := TerraMaterialLab.new()
	lab0.bake(base)
	var h0: PackedFloat32Array = lab0.tiles[0]["height"]
	var h1: PackedFloat32Array = lab.tiles[0]["height"]
	var up := 0
	var down := 0
	for i in h0.size():
		up += 1 if h1[i] > h0[i] + 0.0005 else 0
		down += 1 if h1[i] < h0[i] - 0.0005 else 0
	assert_gt(up, h0.size() / 50, "lumps raise the surface")
	assert_gt(down, h0.size() / 50, "pores lower it")


## F1: сток — сети промоин бесшовны (объекты зон Ванга), прорезают рельеф и красят русла.
func test_flow_layer_seamless() -> void:
	var base := TerraMaterialLab.recipe("mud_natural")
	base["res"] = 128
	var rec := base.duplicate(true)
	(rec["layers"] as Array).append({"op": "flow", "id": "flow", "scale": 0.4, "density": 6.0, "amp": 0.03, "width": 0.02,
		"color": "#2e2116"})
	var lab := TerraMaterialLab.new()
	assert_true(lab.bake(rec))
	assert_lt(_seam(lab), 1e-5, "flow: x seam")
	assert_lt(_seam_z(lab), 1e-5, "flow: z seam")
	var lab0 := TerraMaterialLab.new()
	lab0.bake(base)
	var h0: PackedFloat32Array = lab0.tiles[0]["height"]
	var h1: PackedFloat32Array = lab.tiles[0]["height"]
	var down := 0
	for i in h0.size():
		down += 1 if h1[i] < h0[i] - 0.003 else 0
	assert_gt(down, h0.size() / 100, "rills cut the surface (%d px)" % down)
	assert_lt(down, h0.size() / 3, "… but only along channels")
	for id in ["mud_rills", "clay_rills", "sand_rills", "limestone_karren", "soil_rills", "ice_melt"]:
		var has := false
		for L in TerraMaterialLab.recipe(id).get("layers", []):
			has = has or str(L.get("op", "")) == "flow"
		assert_true(has, id + ": flow layer")


## Складки и поры (кожа): бесшовно по тайлам Ванга; складки режут поверхность по границам ячеек; пресеты кожи.
func test_creases_layer_seamless() -> void:
	var base := TerraMaterialLab.recipe("leather_pebble")
	base["res"] = 128
	var lab := TerraMaterialLab.new()
	assert_true(lab.bake(base))
	assert_lt(_seam(lab), 1e-5, "creases: x seam")
	assert_lt(_seam_z(lab), 1e-5, "creases: z seam")
	var rec := base.duplicate(true)
	rec["layers"] = (rec["layers"] as Array).filter(func(L): return str(L.get("op", "")) != "creases")
	var lab0 := TerraMaterialLab.new()
	lab0.bake(rec)
	assert_ne(lab0.tiles[0]["height"], lab.tiles[0]["height"], "creases change the relief")
	for id in ["skin_hand", "skin_elephant", "leather_pebble", "leather_old"]:
		var has := false
		for L in TerraMaterialLab.recipe(id).get("layers", []):
			has = has or str(L.get("op", "")) == "creases"
		assert_true(has, id + ": creases layer")
	assert_eq(TerraMaterialLab.OPS.find("creases"), 15, "op index matches terracore MOP_CREASES")
