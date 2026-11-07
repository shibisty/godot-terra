extends "res://tests/framework/test_case.gd"
## TS6c: подбор по образцу — статистика текстуры (полосы масштаба, направленность), пробы рецепта (пачкой),
## «рыхлая земля», подгонка цвета, восстановление параметра рецепта по его же картинке, 3D-просмотр (карты, рельеф),
## панель: 2D / 3D, подбор в фоне и «Применить».

const MatPanel := preload("res://addons/terra/editor/terra_material_panel.gd")
const Material3D := preload("res://addons/terra/editor/terra_material_3d.gd")


func before_each() -> void:
	if not TerraMaterialLab.available() or not TerraNative.core().has_method("material_probe_batch"):
		skip("terracore 0.10 not loaded")


func test_classify() -> void:
	if _res["skip"] != "":
		return
	assert_eq(TerraMaterialFit.classify("Ground054_2K_Color.jpg"), "color")
	assert_eq(TerraMaterialFit.classify("Ground054_2K_NormalGL.png"), "normal")
	assert_eq(TerraMaterialFit.classify("mud_disp_4k.png"), "height")
	assert_eq(TerraMaterialFit.classify("mud_rough.png"), "rough")
	assert_eq(TerraMaterialFit.classify("mud_ao.png"), "ao")
	assert_eq(TerraMaterialFit.classify("IMG_2034.jpg"), "")


func _stripes(period_px: float, n := 256) -> Image:
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var v := 0.5 + 0.3 * sin(TAU * x / period_px)
			img.set_pixel(x, y, Color(v, v, v))
	return img


func test_texture_stats_bands() -> void:
	if _res["skip"] != "":
		return
	var c := TerraNative.core()
	var bands := PackedFloat32Array(TerraMaterialFit.BANDS)
	# полосы с периодом 16 пикселей при 4 мм / пиксель = 64 мм: энергия наибольшая около полосы 0.064, направленность ~1
	var img := _stripes(16.0)
	var st: Dictionary = c.call("texture_stats", img.get_data(), 256, 256, {"mpp": 0.004, "bands": bands})
	var e: PackedFloat32Array = st["e"]
	var best := 0
	for i in e.size():
		if e[i] > e[best]:
			best = i
	assert_true(absf(TerraMaterialFit.BANDS[best] - 0.064) < 0.04, "peak near 64 mm, got %s" % TerraMaterialFit.BANDS[best])
	assert_gt(float(st["c"][best]), 0.9, "stripes are directional")
	assert_gt(float(st["lc"][best]), 0.9, "locally directional")
	# шум — без направления
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var nimg := Image.create(256, 256, false, Image.FORMAT_RGBA8)
	for y in 256:
		for x in 256:
			var v := rng.randf_range(0.3, 0.7)
			nimg.set_pixel(x, y, Color(v, v, v))
	var sn: Dictionary = c.call("texture_stats", nimg.get_data(), 256, 256, {"mpp": 0.004, "bands": bands})
	assert_lt(float(sn["c"][2]), 0.2, "noise not directional")
	assert_eq((st["bins"] as PackedFloat32Array).size(), 24, "8 color bins")
	# поле float
	var f := PackedFloat32Array()
	f.resize(64 * 64)
	var sf: Dictionary = c.call("texture_stats", f, 64, 64, {"mpp": 0.004, "bands": bands, "delight": false})
	assert_true(sf.has("e"))


func test_probe_and_crumble() -> void:
	if _res["skip"] != "":
		return
	var rec := TerraMaterialLab.recipe("clay_cracked")
	var a := rec.duplicate(true)
	var b := rec.duplicate(true)
	var cr := rec.duplicate(true)
	(cr["layers"] as Array).append({"id": "crumble", "op": "crumble", "scale": 0.04, "amp": 0.01})
	(b["layers"] as Array).append({"id": "crumble", "op": "crumble", "scale": 0.04, "amp": 0.01, "patchiness": 1.0,
		"cluster": 1.0, "clump": 0.5, "edge": 0.8, "soft_var": 1.0})
	(b["layers"] as Array).append({"id": "dots", "op": "scatter", "shape": "pebble", "scale": 0.01, "amp": 0.005,
		"density": 300, "patchiness": 1.0, "patch_scale": 0.5})
	(b["layers"] as Array)[0]["patchiness"] = 1.0
	(b["layers"] as Array).append({"id": "boots", "op": "stamp", "shape": "boot", "density": 3.0, "amp": 0.02,
		"sparse": false})
	(b["layers"] as Array).append({"id": "slump", "op": "smooth", "radius": 0.01, "strength": 0.5})
	b["wet_patch"] = 1.0       # консистенция: следы, оплывание, мелочь — тоже без стыков
	b["wetness"] = 0.7         # мокрость: текучесть, высота мелочи по размеру
	var pr: Array = TerraNative.core().call("material_probe_batch", [TerraMaterialLab.to_native(a, 128),
		TerraMaterialLab.to_native(cr, 128)], {"bands": PackedFloat32Array(TerraMaterialFit.BANDS), "image": true,
		"slopes": true})
	assert_eq(pr.size(), 2)
	assert_eq(int(pr[0]["w"]), 128)
	assert_eq((pr[0]["image"] as PackedByteArray).size(), 128 * 128 * 4)
	assert_true(pr[1].has("slope"))
	# комья добавляют энергию высот на средних масштабах
	assert_gt(float(pr[1]["height"]["e"][3]), float(pr[0]["height"]["e"][3]) * 1.2, "crumble adds relief")
	# бесшовность тайлов с комьями
	var lab := TerraMaterialLab.new()
	assert_true(lab.bake(b, 96))
	var g := TerraMaterialLab.GUTTER
	var S := lab.tile_size()
	var worst := 0.0
	for t0 in 16:
		for t1 in 16:
			# правое ребро t0 и левое ребро t1 совпадают по цвету углов
			if ((t0 >> 1) & 1) != (t1 & 1) or ((t0 >> 3) & 1) != ((t1 >> 2) & 1):
				continue
			var h0: PackedFloat32Array = lab.tiles[t0]["height"]
			var h1: PackedFloat32Array = lab.tiles[t1]["height"]
			for j in range(g, S - g):
				for k in range(-g, g):
					worst = maxf(worst, absf(h0[j * S + g + lab.res + k] - h1[j * S + g + k]))
	assert_lt(worst, 1e-6, "crumble, patches and clusters seamless")


func test_wetness() -> void:
	if _res["skip"] != "":
		return
	# мокро: мелочь ниже (энергия мелких полос высот меньше), глаже (шероховатость ниже), темнее
	var out := []
	for w in [0.0, 1.0]:
		var rec := TerraMaterialLab.recipe("mud_natural")
		rec["wetness"] = w
		rec["wet_patch"] = 0.0
		var pr: Dictionary = TerraNative.core().call("material_probe", TerraMaterialLab.to_native(rec, 256),
			{"bands": PackedFloat32Array(TerraMaterialFit.BANDS), "mode": 1})
		var lab := TerraMaterialLab.new()
		lab.bake(rec, 64)
		out.append([float(pr["height"]["e"][2]), lab.mean_color().v, (lab.tiles[0]["normal"] as PackedByteArray)[3]])
	assert_lt(out[1][0], out[0][0] * 0.6, "wet: small details lower")
	assert_lt(out[1][1], out[0][1], "wet: darker")
	assert_lt(out[1][2], out[0][2], "wet: smoother (lower roughness)")


func test_patchiness_measured() -> void:
	if _res["skip"] != "":
		return
	# пятна гуще / реже — заметны по разбросу местной энергии (ve)
	var ve := []
	for pv in [0.0, 1.0]:
		var rec := {"tile_m": 2.0, "res": 256, "seed": 1, "height_range": [0.0, 0.02],
			"gradient": [[0, "#202020"], [1, "#e0e0e0"]], "layers": [{"id": "p", "op": "scatter", "shape": "pebble",
			"scale": 0.012, "amp": 0.01, "density": 800, "patchiness": pv, "patch_scale": 0.3}]}
		var pr: Dictionary = TerraNative.core().call("material_probe", TerraMaterialLab.to_native(rec, 256),
			{"bands": PackedFloat32Array(TerraMaterialFit.BANDS), "mode": 1})
		ve.append(float(pr["lum"]["ve"][2]))
	assert_gt(ve[1], ve[0] * 1.5, "patchy scatter is less uniform")


func test_fit_colors() -> void:
	if _res["skip"] != "":
		return
	var rec := {"gradient": [[0.0, "#402010"], [1.0, "#806040"]], "layers": [{"op": "scatter", "color": "#204060"}]}
	var cand := PackedFloat32Array()
	var tgt := PackedFloat32Array()
	for b in 8:
		var v := 0.05 + b * 0.05
		cand.append_array([v, v * 0.8, v * 0.6])
		tgt.append_array([v * 1.5, v * 0.8 * 1.5, v * 0.6 * 1.5])
	var r := TerraMaterialFit.fit_colors(rec, cand, tgt)
	var c0 := Color.html(str(r["gradient"][0][1]))
	assert_gt(c0.r, 0x40 / 255.0 * 1.3, "brighter")
	assert_lt(c0.b, c0.r, "hue kept")
	var lc := Color.html(str(r["layers"][0]["color"]))
	assert_gt(lc.b, 0x60 / 255.0 * 1.2, "layer colors too")
	assert_gt(lc.b, lc.r, "layer hue kept")
	var tint := TerraMaterialFit.ambient_tint(PackedFloat32Array([0.1, 0.1, 0.15, 0.12, 0.12, 0.17, 0.2, 0.2, 0.2,
		0.5, 0.45, 0.4, 0.6, 0.55, 0.5]))
	assert_gt(tint.b, tint.r, "blue shadows → bluish sky light")


func test_fit_recovers_parameter() -> void:
	if _res["skip"] != "":
		return
	# образец — проба рецепта с комьями высотой 6 мм; начало — 1.5 мм; подбор должен поднять высоту
	var rec := TerraMaterialLab.recipe("clay_cracked")
	rec["layers"] = [{"id": "base", "op": "noise", "scale": 0.2, "amp": 0.002, "octaves": 3},
		{"id": "crumble", "op": "crumble", "scale": 0.05, "amp": 0.006, "octaves": 3}]
	var pr: Dictionary = TerraNative.core().call("material_probe", TerraMaterialLab.to_native(rec, 128),
		{"bands": PackedFloat32Array(TerraMaterialFit.BANDS), "image": true, "sun_el": 40.0})
	var img := Image.create_from_data(128, 128, false, Image.FORMAT_RGBA8, pr["image"])
	var t := TerraMaterialFit.target_from_image(img, float(rec["tile_m"]))
	var start := rec.duplicate(true)
	start["layers"][1]["amp"] = 0.0015
	start["wet_patch"] = 0.0
	var F := TerraMaterialFit.new()
	var s0 := TerraMaterialFit.score(TerraNative.core().call("material_probe", TerraMaterialLab.to_native(start, 128),
		{"bands": PackedFloat32Array(TerraMaterialFit.BANDS), "sun_el": 40.0}), TerraMaterialFit.analyze(t, float(rec["tile_m"]) / 128.0))
	var r := F.run(start, t, {"stages": [[128, 0.25, 8]], "add_crumble": false})
	assert_lt(float(r["score"]), s0, "closer than the start")
	# рельеф (энергия высот на средних масштабах) — ближе к образцу, чем у начала (точное число не обязательно:
	# мельче и выше / крупнее и ниже дают похожую картинку)
	var bands := PackedFloat32Array(TerraMaterialFit.BANDS)
	var e_t := float(pr["height"]["e"][3])
	var e_0 := float(TerraNative.core().call("material_probe", TerraMaterialLab.to_native(start, 128), {"bands": bands})["height"]["e"][3])
	var e_f := float(TerraNative.core().call("material_probe", TerraMaterialLab.to_native(r["recipe"], 128), {"bands": bands})["height"]["e"][3])
	assert_lt(absf(log(e_f / e_t)), absf(log(e_0 / e_t)), "relief energy closer to the sample")
	assert_gt(F.evals, 20)
	assert_not_null(r["image"])


func test_raw_maps_and_3d_view() -> void:
	if _res["skip"] != "":
		return
	var lab := TerraMaterialLab.new()
	var rec := TerraMaterialLab.recipe("pebbles")
	rec["relief"] = {"scale": 1.5, "bump": 1.5}
	assert_true(lab.bake(rec, 64))
	var m := lab.raw_maps(2)
	assert_eq((m["albedo"] as Image).get_width(), 128)
	assert_eq((m["height"] as Image).get_format(), Image.FORMAT_RF)
	var hv := (m["height"] as Image).get_pixel(10, 10).r
	assert_true(hv > -0.1 and hv < 0.1, "height in meters")
	assert_near(float(TerraMaterialLab.relief_of(rec)["scale"]), 1.5, 1e-6)
	assert_near(float(TerraMaterialLab.relief_of({})["scale"]), 1.0, 1e-6, "default — as baked")
	# высота в A — по настоящему размаху всех тайлов (без среза на диапазоне цвета)
	var rr := lab.relief_range()
	var hmax := -1.0
	for t in lab.tiles:
		for v in (t["height"] as PackedFloat32Array):
			hmax = maxf(hmax, v)
	assert_near(rr.y, hmax, 1e-6, "relief range = real max")
	var v = Material3D.new()
	add_child(v)
	v.set_lab(lab, rec)
	assert_near(v._depth.value, 1.5, 1e-6, "height scale from recipe")
	assert_near(float(v.mat.get_shader_parameter("pom_depth")), (rr.y - rr.x) * 1.5, 1e-6, "POM depth = real range × scale")
	assert_near(v._bump.value, 1.5, 1e-6)
	assert_not_null(v.mat.get_shader_parameter("hgt_tex"))
	var got := []
	v.relief_changed.connect(func(d: float, b: float): got.append([d, b]))
	v._depth.value = 2.0
	assert_eq(got.size(), 1)
	assert_near(float(got[0][0]), 2.0, 1e-6)
	v._relief.select(1)
	v._apply_relief_mode()
	assert_true(v.mat.get_shader_parameter("displace"))
	assert_gt(v._plane.subdivide_width, 60, "displaced mesh subdivided")
	v.queue_free()
	await frames(1)


func test_panel_3d_and_fit() -> void:
	if _res["skip"] != "":
		return
	var p = MatPanel.new()
	add_child(p)
	p.load_recipe("clay_cracked")
	p.schedule(false, 0.0)
	for i in 600:
		await frames(1)
		if p.lab.tiles.size() == 16 and p._task < 0:
			break
	p.set_3d(true)
	assert_true(p._view3d.visible)
	assert_false(p._view.visible)
	p._view3d.relief_changed.emit(0.02, 1.2)
	assert_near(float(p.rec["relief"]["scale"]), 0.02, 1e-6, "relief saved into recipe")
	p.set_3d(false)
	assert_true(p._view.visible)
	# подбор в фоне по картинке (быстрый тест-режим)
	var img := Image.create(128, 128, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.4, 0.35, 0.3))
	for k in 400:
		img.set_pixel(randi() % 128, randi() % 128, Color(0.1, 0.1, 0.1))
	p.start_fit_with(TerraMaterialFit.target_from_image(img, 2.0), "", "test", false)
	var t0 := Time.get_ticks_msec()
	while not p.fit_done() and Time.get_ticks_msec() - t0 < 180000:
		await frames(1)
	assert_true(p.fit_done(), "fit finished (%d ms)" % (Time.get_ticks_msec() - t0))
	p.apply_fit()
	assert_true(str(p.rec["name"]).ends_with("(по образцу)"))
	p.queue_free()
	await frames(1)
