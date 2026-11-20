extends "res://tests/framework/test_case.gd"
## FL: «Лаборатория растений» — пресеты видов и пород (наследование), генератор (детерминизм, возраст, жизненность,
## бюджет LOD), атрибуты ветра / роста / слома, сетка (лицом наружу), карточки листвы, узел TerraPlant, запекание,
## разница пород для сохранения.


func before_each() -> void:
	if not TerraPlantLab.available():
		skip("terracore 0.12+ not loaded")


func test_presets_and_breeds() -> void:
	var ids := []
	for it in TerraPresets.shared().plant_list():
		ids.append(it[0])
	for id in ["pine", "pine_bog", "spruce", "birch", "birch_downy", "willow", "willow_weeping"]:
		assert_has(ids, id)
	var bog := TerraPlantLab.spec("pine_bog")
	var pine := TerraPlantLab.spec("pine")
	assert_eq(float(bog["growth"]["height"]), 6.0, "breed overrides")
	assert_eq(bog["foliage"]["type"], "needle", "breed inherits")
	var l1: Dictionary = bog["branches"][0]
	assert_eq(float(l1["whorl"]), float(pine["branches"][0]["whorl"]), "branch level merged by id")
	assert_eq(float(l1["whorl_step"]), 0.25, "branch override")
	for id in ["cherry", "sakura", "palm", "bamboo", "hazel", "dogrose", "juniper_shrub", "grass_meadow", "sedge", "reed",
			"cattail", "water_weed"]:
		assert_has(ids, id)
	for id in ids:
		var sp := TerraPlantLab.spec(id)
		if str(sp.get("form", "tree")) == "herb":
			continue      # травы: стебли без коры (молодой цвет)
		assert_false(TerraMaterialLab.recipe(str(sp["bark"]["material"])).is_empty(), id + ": bark recipe")
		var vol := str(sp["bark"].get("volume", ""))
		if vol != "":
			assert_true(TerraVolume.PRESETS.has(vol) or TerraVolume.user_presets().has(vol), id + ": volume bark preset " + vol)


## FL5: трава — пучок лент (+ стебли с узлами и соцветием); пальма — листочки в два ряда; бамбук — узлы стебля.
func test_herbs_palm_bamboo() -> void:
	if _res["skip"] != "":
		return
	var g := TerraPlantLab.generate_raw(TerraPlantLab.spec("grass_meadow"), 0.9, 1.0, 3)
	assert_gt(int(g["stats"]["leaves"]), 15, "grass blades")
	assert_between(float(g["stats"]["height"]), 0.2, 1.2, "grass height")
	assert_gt(int(g["flowers"].get("verts", 0)), 0, "grass panicles")
	var r := TerraPlantLab.generate_raw(TerraPlantLab.spec("reed"), 0.9, 1.0, 3)
	assert_between(float(r["stats"]["height"]), 1.5, 3.5, "reed height")
	assert_gt(int(r["bark"].get("verts", 0)), 0, "reed stems")
	var p0 := TerraPlantLab.generate_raw(TerraPlantLab.spec("palm"), 0.8, 1.0, 3)
	assert_gt(float(p0["stats"]["crown_radius"]), 2.5, "palm fronds spread")
	var sb := TerraPlantLab.spec("bamboo")
	var b1 := TerraPlantLab.generate_raw(sb, 0.8, 1.0, 3, 0, {"no_budget": true})
	sb["trunk"]["node_step"] = 0.0
	var b0 := TerraPlantLab.generate_raw(sb, 0.8, 1.0, 3, 0, {"no_budget": true})
	assert_gt(int(b1["bark"]["verts"]), int(b0["bark"]["verts"]), "bamboo nodes: denser rings")
	assert_lt(int(b1["bark"]["verts"]), int(b0["bark"]["verts"]) * 3 / 2, "nodes on culms only (cheap)")


## Цветы: 3D-головки (лепестки вокруг диска), боковые цветоножки, головки на кусте (роза); группы видов.
func test_flower_heads_and_groups() -> void:
	if _res["skip"] != "":
		return
	var d := TerraPlantLab.generate_raw(TerraPlantLab.spec("daisy"), 0.9, 1.0, 3)
	assert_gt(int(d["stats"]["flowers"]), 1, "daisy heads (%d)" % int(d["stats"]["flowers"]))
	assert_gt(int(d["flowers"]["verts"]), 21 * 8, "daisy: petals as geometry")
	var single := TerraPlantLab.spec("daisy")
	single["flowers"]["heads"] = 1
	var d1 := TerraPlantLab.generate_raw(single, 0.9, 1.0, 3)
	assert_lt(int(d1["stats"]["flowers"]), int(d["stats"]["flowers"]), "side pedicels add heads")
	var r := TerraPlantLab.generate_raw(TerraPlantLab.spec("rose"), 0.8, 1.0, 3)
	assert_gt(int(r["stats"]["flowers"]), 3, "rose bush blooms (%d)" % int(r["stats"]["flowers"]))
	var tex := TerraPlantLab.flower_atlas(TerraPlantLab.spec("poppy"))
	assert_not_null(tex, "head atlas")
	var img := tex.get_image()
	img.decompress()
	# лепесток мака: у основания — тёмное пятно, выше — красный
	var c = img.get_pixel(64, 112)
	var top = img.get_pixel(64, 50)
	assert_lt(c.r, 0.3, "poppy eye at the petal base")
	assert_gt(top.r, 0.6, "red petal")
	var keys := []
	for g in TerraPlantLab.GROUPS:
		keys.append(g[0])
	for it in TerraPresets.shared().plant_list():
		assert_has(keys, str(it[2]), str(it[0]) + ": group")
	var ob := OptionButton.new()
	var sel := TerraPlantLab.fill_species_option(ob, "poppy")
	assert_true(sel >= 0 and str(ob.get_item_metadata(sel)) == "poppy", "picker selects by id")
	assert_true(ob.is_item_separator(0), "group headers")
	ob.free()


## Одуванчик: после цветения — пушистый шар (плод «пух»); кувшинка: листья лежат на воде.
func test_dandelion_puff_and_lily() -> void:
	if _res["skip"] != "":
		return
	var d := TerraPlantLab.generate_raw(TerraPlantLab.spec("dandelion"), 0.9, 1.0, 3)
	assert_gt(int(d["stats"]["fruits"]), 0, "puff balls")
	assert_gt(int(d["fruits"]["verts"]), 200, "puff: many rays")
	var l := TerraPlantLab.generate_raw(TerraPlantLab.spec("water_lily"), 0.9, 1.0, 3)
	var nrm: PackedFloat32Array = l["leaves"]["nrm"]
	var pos: PackedFloat32Array = l["leaves"]["pos"]
	var flat := 0
	var hi := 0.0
	for i in range(0, nrm.size(), 3):
		if absf(nrm[i + 1]) > 0.9:
			flat += 1
		hi = maxf(hi, absf(pos[i + 1]))
	assert_gt(flat, nrm.size() / 3 * 9 / 10, "pads lie flat")
	assert_lt(hi, 0.05, "pads at the surface")


func test_generator_age_state_seed() -> void:
	if _res["skip"] != "":
		return
	# 14.11: одиночная форма (как береза до лесной формы: крона с 0.42, ветви 0.44) — меры теста от неё
	var sp := TerraPlantLab.spec("birch_open")
	var a := TerraPlantLab.generate_raw(sp, 0.7, 1.0, 3)
	var b := TerraPlantLab.generate_raw(sp, 0.7, 1.0, 3)
	var c := TerraPlantLab.generate_raw(sp, 0.7, 1.0, 4)
	assert_eq((a["bark"]["pos"] as PackedFloat32Array).size(), (b["bark"]["pos"] as PackedFloat32Array).size(), "deterministic")
	assert_eq(a["bark"]["pos"], b["bark"]["pos"], "same seed — same tree")
	assert_ne(a["bark"]["pos"], c["bark"]["pos"], "other seed — other tree")
	var young := TerraPlantLab.generate_raw(sp, 0.1, 1.0, 3)
	assert_lt(float(young["stats"]["height"]), float(a["stats"]["height"]) * 0.6, "young is lower")
	assert_lt(int(young["stats"]["stems"][2]), int(a["stats"]["stems"][2]), "young has fewer shoots")
	var dry := TerraPlantLab.generate_raw(sp, 0.7, 0.35, 3)
	var dead := TerraPlantLab.generate_raw(sp, 0.7, 0.0, 3)
	# листьев всего = карточек × листьев на карточке (бюджет LOD укрупняет карточки)
	var amount := func(r: Dictionary) -> float:
		return float(r["stats"]["leaves"]) * float(r["params"].get("leaf_cluster", 1.0))
	assert_lt(amount.call(dry), amount.call(a) * 0.6, "dry — sparse foliage")
	assert_eq(int(dead["stats"]["leaves"]), 0, "dead — no leaves")
	assert_gt(int(dead["stats"]["dead"]), int(a["stats"]["dead"]), "dead branches")
	# здоровье листа (COLOR.b) у сухого ниже
	var hl := func(r: Dictionary) -> float:
		var col: PackedFloat32Array = r["leaves"]["col"]
		var s := 0.0
		var n := 0
		for i in range(2, col.size(), 16):
			s += col[i]
			n += 1
		return s / maxf(1.0, n)
	assert_lt(hl.call(dry), hl.call(a) - 0.2, "dry leaves less healthy")


func test_lod_budget_and_attributes() -> void:
	if _res["skip"] != "":
		return
	var sp := TerraPlantLab.spec("willow")
	var tris := []
	for lod in 3:
		var r := TerraPlantLab.generate_raw(sp, 0.7, 1.0, 9, lod)
		tris.append(((r["bark"]["idx"] as PackedInt32Array).size() + (r["leaves"]["idx"] as PackedInt32Array).size()) / 3)
		var all := 0
		for k in ["bark", "leaves", "flowers", "fruits"]:
			all += (r[k].get("idx", PackedInt32Array()) as PackedInt32Array).size() / 3
		var T := TerraPlantLab.tris_budget(lod, float(r["stats"]["height"]))
		assert_lt(float(all), T * 1.2, "LOD %d triangle budget (%d / %d)" % [lod, all, T])
		if lod == 0:
			# атрибуты: опоры главных ветвей и время появления
			var c0: PackedFloat32Array = r["bark"]["c0"]
			var c1: PackedFloat32Array = r["leaves"]["c1"]
			assert_eq(c0.size(), int(r["bark"]["verts"]) * 4)
			var births := 0
			for i in range(3, c1.size(), 4):
				if c1[i] > 0.05 and c1[i] < 1.0:
					births += 1
			assert_gt(births, c1.size() / 8, "leaves have birth times")
	assert_gt(tris[0], tris[1], "LOD1 lighter")
	assert_gt(tris[1], tris[2], "LOD2 lighter")


func test_bark_faces_outward() -> void:
	if _res["skip"] != "":
		return
	var r := TerraPlantLab.generate_raw(TerraPlantLab.spec("pine"), 0.5, 1.0, 2, 1)
	var pos: PackedFloat32Array = r["bark"]["pos"]
	var nrm: PackedFloat32Array = r["bark"]["nrm"]
	var idx: PackedInt32Array = r["bark"]["idx"]
	var good := 0
	var n := 0
	for t in range(0, mini(idx.size(), 3000), 3):
		var v := []
		for q in 3:
			var k := idx[t + q] * 3
			v.append(Vector3(pos[k], pos[k + 1], pos[k + 2]))
		var nv := Vector3.ZERO
		for q in 3:
			var kq := idx[t + q] * 3
			nv += Vector3(nrm[kq], nrm[kq + 1], nrm[kq + 2])
		var fn: Vector3 = (v[1] - v[0]).cross(v[2] - v[0])
		if fn.length() < 1e-9:
			continue
		n += 1
		# Godot: лицевая — по часовой, произведение рёбер — против нормали
		if fn.dot(nv) < 0.0:
			good += 1
	assert_gt(float(good) / maxf(1, n), 0.95, "bark winding outward")


func test_cards_and_atlas() -> void:
	if _res["skip"] != "":
		return
	var core := TerraNative.core()
	for args in [[128, 128, 40, 40.0, 0], [128, 128, 60, 60.0, 5]]:
		var d: PackedByteArray = core.call("plant_needle_card", args[0], args[1], args[2], args[3], args[4], Color(0.5, 0.6, 0.4), 3)
		assert_eq(d.size(), 128 * 128 * 4)
		var cov := 0
		for k in range(3, d.size(), 4):
			if d[k] > 128:
				cov += 1
		assert_gt(cov, 300, "needle card has needles")
	var lc: PackedByteArray = core.call("plant_leaf_card", 128, 128, 30, 0.6, 0.6, 0.4, Color(0.5, 0.6, 0.4), 3)
	var cov2 := 0
	for k in range(3, lc.size(), 4):
		if lc[k] > 128:
			cov2 += 1
	assert_gt(cov2, 128 * 128 / 10, "leaf spray covers the card")
	# покрытие по порогу на мип-уровнях сохраняется
	var tex := TerraPlantLab.leaf_atlas(TerraPlantLab.spec("willow"), 128, 8.0)
	var img := tex.get_image()
	assert_true(img.has_mipmaps())
	var c0 := _cover(img, 0)
	var c3 := _cover(img, 3)
	assert_gt(c3, c0 * 0.75, "coverage kept on mip 3 (%.3f vs %.3f)" % [c3, c0])


func _cover(img: Image, level: int) -> float:
	var off := img.get_mipmap_offset(level)
	var w := maxi(1, img.get_width() >> level)
	var h := maxi(1, img.get_height() >> level)
	var d := img.get_data()
	var c := 0
	for k in range(off + 3, off + w * h * 4, 4):
		if d[k] > 127:
			c += 1
	return float(c) / (w * h)


func test_node_lods_state_and_bake() -> void:
	if _res["skip"] != "":
		return
	var p := TerraPlant.new()
	p.species = "pine_bog"
	p.age = 0.6
	add_child(p)
	await frames(2)
	p.rebuild()
	var lods := 0
	for c in p.get_children(true):
		if c is MeshInstance3D and c.has_meta(&"terra_plant_lod"):
			lods += 1
	assert_eq(lods, 3, "LOD 0..2")
	assert_gt(p.height(), 2.0)
	p.wind = 0.8
	p.break_height = 2.0
	p.break_angle = 1.0
	var mi: MeshInstance3D = p._lods[0]
	assert_near(float(TerraPlant.get_instance_state(mi, "wind")), 0.8, 1e-5, "instance wind")
	assert_near(float(TerraPlant.get_instance_state(mi, "break_h")), 2.0, 1e-5, "instance break")
	var dir := tmp_path("baked_pine_bog")
	var e := TerraPlant.bake("pine_bog", 0.6, 1.0, 1, dir)
	assert_eq(e, OK, "bake")
	for f in ["lod0.res", "lod1.res", "lod2.res", "plant.json", "plant.tscn"]:
		assert_true(FileAccess.file_exists(dir.path_join(f)), f)
	var q := TerraPlant.new()
	q.baked_dir = dir
	add_child(q)
	await frames(2)
	q.rebuild()
	assert_eq(q._lods.size(), 3, "baked LODs loaded")
	assert_near(q.height(), float(JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("plant.json")))["stats"]["height"]), 0.01)
	p.queue_free()
	q.queue_free()
	await frames(1)


func test_breed_diff() -> void:
	var Panel = load("res://addons/terra/editor/terra_plant_panel.gd")
	var base := TerraPlantLab.spec("birch")
	var cur := base.duplicate(true)
	cur["growth"]["height"] = 9.0
	cur["branches"][2]["droop"] = 0.1
	cur["foliage"]["color"] = "#112233"
	var d: Dictionary = Panel.diff(base, cur)
	assert_eq(d.keys().size(), 3, "only changed groups: %s" % str(d.keys()))
	assert_eq(float(d["growth"]["height"]), 9.0)
	assert_eq(d["growth"].size(), 1)
	assert_eq((d["branches"] as Array).size(), 1, "only changed branch level")
	assert_eq(d["branches"][0]["id"], "l3")
	assert_eq(Panel.diff(base, base.duplicate(true)), null, "no changes")


func test_flowers_fruits_and_season_presets() -> void:
	if _res["skip"] != "":
		return
	for id in ["apple", "oak", "chestnut"]:
		var sp := TerraPlantLab.spec(id)
		assert_false(TerraMaterialLab.recipe(str(sp["bark"]["material"])).is_empty(), id + ": bark recipe")
		assert_false(bool(sp["season"]["evergreen"]), id + ": deciduous")
		var r := TerraPlantLab.generate_raw(sp, 0.8, 1.0, 5)
		assert_gt(int(r["stats"]["flowers"]), 20, id + ": flowers")
		assert_gt(int(r["stats"]["fruits"]), 10, id + ": fruits")
		assert_eq((r["fruits"]["c1"] as PackedFloat32Array).size(), int(r["fruits"]["verts"]) * 4, id + ": fruit attrs")
		# молодое не цветёт, мёртвое — без цветов и плодов
		var young := TerraPlantLab.generate_raw(sp, 0.15, 1.0, 5)
		assert_eq(int(young["stats"]["fruits"]), 0, id + ": young has no fruit")
		var dead := TerraPlantLab.generate_raw(sp, 0.8, 0.0, 5)
		assert_eq(int(dead["stats"]["flowers"]) + int(dead["stats"]["fruits"]), 0, id + ": dead has no flowers")
		for lod in 3:
			var rl := TerraPlantLab.generate_raw(sp, 0.8, 1.0, 5, lod)
			var T := TerraPlantLab.tris_budget(lod, float(rl["stats"]["height"]))
			var tf := (rl["flowers"]["idx"] as PackedInt32Array).size() / 3
			var tr := (rl["fruits"].get("idx", PackedInt32Array()) as PackedInt32Array).size() / 3
			assert_lt(float(tf), T * float(TerraPlantLab.SHARE_FLOWERS[lod]) * 1.4 + 200.0, "%s LOD %d flower budget (%d)" % [id, lod, tf])
			assert_lt(float(tr), T * TerraPlantLab.SHARE_FRUITS[lod] * 1.4 + 100.0, "%s LOD %d fruit budget (%d)" % [id, lod, tr])
			assert_gt(int(rl["stats"]["flowers"]), 0, "%s LOD %d keeps flowers" % [id, lod])
			if lod == 2:
				assert_eq(int(rl["stats"]["fruits"]), 0, "%s: no fruits on LOD 2" % id)
			else:
				assert_gt(int(rl["stats"]["fruits"]), 0, "%s LOD %d keeps fruits" % [id, lod])
	var m := TerraPlantLab.make("apple", 0.8, 1.0, 2, 1)
	var mesh: ArrayMesh = m["mesh"]
	var names := []
	for i in mesh.get_surface_count():
		names.append(mesh.surface_get_name(i))
	assert_eq(names, ["bark", "leaves", "flowers", "fruits"], "apple surfaces")
	var fm := mesh.surface_get_material(2) as ShaderMaterial
	assert_true(fm.get_shader_parameter("flower_tex") is Texture2D, "flower atlas")
	assert_near((fm.get_shader_parameter("bloom") as Vector4).x, 0.3, 1e-4, "bloom window")
	var lm := mesh.surface_get_material(1) as ShaderMaterial
	assert_false(bool(lm.get_shader_parameter("evergreen")), "apple leaves deciduous")
	var pm := TerraPlantLab.make("pine", 0.7, 1.0, 2, 1)
	assert_true(bool((pm["mesh"] as ArrayMesh).surface_get_material(1).get_shader_parameter("evergreen")), "pine evergreen")
	assert_gt(int(pm["stats"]["fruits"]), 0, "pine cones")


func test_fruit_mesh_outward() -> void:
	if _res["skip"] != "":
		return
	var r := TerraPlantLab.generate_raw(TerraPlantLab.spec("apple"), 0.8, 1.0, 3, 1)
	var pos: PackedFloat32Array = r["fruits"]["pos"]
	var nrm: PackedFloat32Array = r["fruits"]["nrm"]
	var idx: PackedInt32Array = r["fruits"]["idx"]
	var good := 0
	var n := 0
	for t in range(0, mini(idx.size(), 3000), 3):
		var v := []
		for q in 3:
			var k := idx[t + q] * 3
			v.append(Vector3(pos[k], pos[k + 1], pos[k + 2]))
		var k0 := idx[t] * 3
		var fn: Vector3 = (v[1] - v[0]).cross(v[2] - v[0])
		if fn.length() < 1e-12:
			continue
		n += 1
		if fn.dot(Vector3(nrm[k0], nrm[k0 + 1], nrm[k0 + 2])) < 0.0:
			good += 1
	assert_gt(n, 50)
	assert_gt(float(good) / maxf(1, n), 0.9, "fruit winding outward (%d / %d)" % [good, n])


func test_leaf_shapes_flower_and_sprite_cards() -> void:
	if _res["skip"] != "":
		return
	var core := TerraNative.core()
	var cov := func(d: PackedByteArray) -> float:
		var c := 0
		for k in range(3, d.size(), 4):
			if d[k] > 128:
				c += 1
		return float(c) / (d.size() / 4)
	var plain: PackedByteArray = core.call("plant_leaf_card_ex", 128, 128, {"cluster": 1, "aspect": 0.55, "tip": 0.2, "seed": 3})
	var oak: PackedByteArray = core.call("plant_leaf_card_ex", 128, 128, {"cluster": 1, "aspect": 0.55, "tip": 0.2, "lobes": 5,
		"lobe_depth": 0.7, "seed": 3})
	assert_lt(cov.call(oak), cov.call(plain) * 0.92, "lobes cut the leaf")
	assert_gt(cov.call(oak), 0.05)
	var palm: PackedByteArray = core.call("plant_leaf_card_ex", 128, 128, {"cluster": 1, "aspect": 0.35, "leaflets": 7, "seed": 3})
	assert_gt(cov.call(palm), 0.08, "palmate leaf")
	for t in 3:
		var f: PackedByteArray = core.call("plant_flower_card", 96, 96, {"type": t, "petals": 5, "cluster": 5,
			"petal": Color(1, 0.9, 0.95), "center": Color(0.9, 0.8, 0.3), "seed": 2})
		assert_eq(f.size(), 96 * 96 * 4)
		assert_gt(cov.call(f), 0.03, "flower card type %d" % t)
	# свои картинки: красный кружок → карточка из них с цветом картинки
	var img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	for y in 32:
		for x in 32:
			var inside := Vector2(x - 15.5, y - 15.5).length() < 14.0
			img.set_pixel(x, y, Color(0.9, 0.1, 0.1, 1.0 if inside else 0.0))
	var spr := [{"w": 32, "h": 32, "rgba": img.get_data(), "weight": 1.0}]
	for layout in 3:
		var sc: PackedByteArray = core.call("plant_sprite_card", 64, 64, spr, 6, layout, 1)
		assert_gt(cov.call(sc), 0.05, "sprite layout %d" % layout)
		var red := 0
		for k in range(0, sc.size(), 4):
			if sc[k + 3] > 200 and sc[k] > 180 and sc[k + 1] < 60:
				red += 1
		assert_gt(red, 20, "sprite colour kept, layout %d" % layout)
	# через пресет: картинка на диске → атлас листвы из картинок
	var path := tmp_path("leaf_sprite.png")
	img.save_png(path)
	var sp := TerraPlantLab.spec("apple")
	sp["foliage"]["sprites"] = [{"path": path, "weight": 1.0}]
	var tex := TerraPlantLab.leaf_atlas(sp, 64, 1.0)
	var ai := tex.get_image()
	var reds := 0
	for y in ai.get_height():
		for x in ai.get_width():
			var c := ai.get_pixel(x, y)
			if c.a > 0.8 and c.r > 0.7 and c.g < 0.3:
				reds += 1
	assert_gt(reds, 50, "leaf atlas from sprites")
	var mats := TerraPlantLab.materials(sp, 7.0)
	assert_near(float((mats[1] as ShaderMaterial).get_shader_parameter("tex_color")), 1.0, 1e-5, "own colour for sprites")
	sp["fruits"]["sprites"] = [{"path": path}]
	assert_eq(TerraPlantLab.fruit_type(sp["fruits"]), 5, "fruit sprites → card")
	var r := TerraPlantLab.generate_raw(sp, 0.8, 1.0, 5, 1)
	assert_gt(int(r["stats"]["fruits"]), 0, "card fruits")


func test_season_state() -> void:
	if _res["skip"] != "":
		return
	var p := TerraPlant.new()
	p.species = "apple"
	add_child(p)
	await frames(2)
	p.rebuild()
	p.season = 0.33
	var mi: MeshInstance3D = p._lods[0]
	assert_near(float(TerraPlant.get_instance_state(mi, "season")), 0.33, 1e-5, "instance season")
	assert_eq(TerraPlantLab.season_name(0.33), "апрель, конец")
	assert_eq(TerraPlantLab.season_name(0.55), "июль, середина")
	var dir := tmp_path("baked_apple")
	assert_eq(TerraPlant.bake("apple", 0.8, 1.0, 1, dir), OK, "bake apple")
	var found := false
	for f in DirAccess.get_files_at(dir):
		if f.begins_with("flower_tex"):
			found = true
	assert_true(found, "flower atlas baked")
	p.queue_free()
	await frames(1)


func test_death_kinds_and_hollows() -> void:
	if _res["skip"] != "":
		return
	var sp := TerraPlantLab.spec("oak_open")      # 14.11: одиночная форма (дуб до лесной формы)
	var dry := TerraPlantLab.generate_raw(sp, 0.95, 0.0, 4, 1, {"death": "dry"})
	var burnt := TerraPlantLab.generate_raw(sp, 0.95, 0.0, 4, 1, {"death": "burnt"})
	var rotten := TerraPlantLab.generate_raw(sp, 0.95, 0.0, 4, 1, {"death": "rotten"})
	var ds: Array = dry["stats"]["stems"]
	var bs: Array = burnt["stats"]["stems"]
	var rs: Array = rotten["stats"]["stems"]
	assert_lt(int(bs[2]) + int(bs[3]), (int(ds[2]) + int(ds[3])) * 0.7, "burnt: thin branches burnt away")
	assert_lt(int(rs[2]) + int(rs[3]), (int(ds[2]) + int(ds[3])) * 0.7, "rotten: branches fallen")
	assert_gt(int(rotten["stats"]["fungi"]), 3, "rotten: bracket fungi")
	assert_eq(int(burnt["stats"]["fungi"]), 0, "burnt: no fungi")
	assert_eq(int(burnt["stats"]["leaves"]), 0)
	# сгоревшее у ослабленного: листва ниже нагара обожжена (здоровье ниже у нижних листьев)
	# (нижние 10 % листвы против верхней половины: крона может начинаться выше линии нагара)
	var half := TerraPlantLab.generate_raw(sp, 0.95, 0.4, 4, 1, {"death": 1})
	var pos: PackedFloat32Array = half["leaves"]["pos"]
	var col: PackedFloat32Array = half["leaves"]["col"]
	var ys := []
	for i in pos.size() / 3:
		ys.append([pos[i * 3 + 1], col[i * 4 + 2]])
	ys.sort_custom(func(a, b): return a[0] < b[0])
	var nl: int = ys.size()
	var lo := 0.0
	for i in nl / 10:
		lo += ys[i][1]
	lo /= maxf(1, nl / 10)
	var hi := 0.0
	for i in range(nl / 2, nl):
		hi += ys[i][1]
	hi /= maxf(1, nl - nl / 2)
	assert_lt(lo, hi - 0.05, "scorched below the char line (%.2f / %.2f)" % [lo, hi])
	# материалы: нагар и труха
	var mb := TerraPlantLab.materials(sp, 20.0, 1.0, {"death": 1, "vitality": 0.0})
	assert_near(float(mb[0].get_shader_parameter("char_k")), 1.0, 1e-4, "char")
	var mr := TerraPlantLab.materials(sp, 20.0, 1.0, {"death": 2, "vitality": 0.0})
	assert_near(float(mr[0].get_shader_parameter("rot_k")), 1.0, 1e-4, "rot")
	assert_near(float(mr[0].get_shader_parameter("char_k")), 0.0, 1e-4)
	# дупло: вероятность 1 — есть, 0 — нет; внутри — тёмные вершины ствола
	var s1 := sp.duplicate(true)
	s1["aging"]["hollow"] = 1.0
	var h1 := TerraPlantLab.generate_raw(s1, 1.0, 1.0, 4, 0)
	assert_eq(int(h1["stats"]["hollows"]), 1, "hollow")
	var c1: PackedFloat32Array = h1["bark"]["col"]
	var dark := 0
	for i in range(0, c1.size(), 4):
		if c1[i] < 0.01 and c1[i + 3] < 0.1:
			dark += 1
	assert_gt(dark, 20, "hollow interior is dark")
	s1["aging"]["hollow"] = 0.0
	assert_eq(int(TerraPlantLab.generate_raw(s1, 1.0, 1.0, 4, 0)["stats"]["hollows"]), 0, "no hollow")
	# трухлявое мёртвое: обломанная вершина
	assert_true(bool(rotten["stats"]["snag"]), "rotten snag")


func test_roots_ground_and_exposure() -> void:
	if _res["skip"] != "":
		return
	var Panel = load("res://addons/terra/editor/terra_plant_panel.gd")
	var sp := TerraPlantLab.spec("oak")
	var flat := TerraPlantLab.generate_raw(sp, 0.9, 1.0, 2, 1, {"no_budget": true})
	assert_eq(int(flat["stats"]["roots"]), 7, "main roots")
	assert_gt((flat["root_lines"] as Array).size(), 7, "root lines (+ lateral)")
	var ravine := TerraPlantLab.generate_raw(sp, 0.9, 1.0, 2, 1, {"ground": Panel.preview_ground(2, 25.0), "no_budget": true})
	assert_gt(float(ravine["stats"]["roots_exposed"]), float(flat["stats"]["roots_exposed"]) + 3.0, "ravine: roots exposed")
	assert_gt((ravine["bark"]["pos"] as PackedFloat32Array).size(), (flat["bark"]["pos"] as PackedFloat32Array).size(),
		"ravine: more visible root geometry")
	# свисают: есть точки корней ниже края обрыва (−1.5 м)
	var low := 0
	for l in ravine["root_lines"]:
		var a: PackedFloat32Array = l
		for i in range(1, a.size(), 5):
			if a[i] < -1.5 and a[i + 3] < -0.05:
				low += 1
	assert_gt(low, 5, "roots hang down the wall in the air")
	var sx := sp.duplicate(true)
	sx["roots"]["exposure"] = 1.0
	var ex := TerraPlantLab.generate_raw(sx, 0.9, 1.0, 2, 1, {"no_budget": true})
	assert_gt(float(ex["stats"]["roots_exposed"]), float(flat["stats"]["roots_exposed"]) + 2.0, "erosion lifts roots")
	# корни не меняют дерево: кора до корней — та же
	var s0 := sp.duplicate(true)
	s0["roots"]["count"] = 0
	var nr := TerraPlantLab.generate_raw(s0, 0.9, 1.0, 2, 1, {"no_budget": true})
	var a0: PackedFloat32Array = nr["bark"]["pos"]
	var a1: PackedFloat32Array = flat["bark"]["pos"]
	assert_eq(a1.slice(0, a0.size()), a0, "tree unchanged by roots")
	# корни — без ветра ветвей: CUSTOM0.w = 0, землистость в CUSTOM0.x
	var c0: PackedFloat32Array = flat["bark"]["c0"]
	var soil := 0
	for i in range(a0.size() / 3 * 4, c0.size(), 4):
		if c0[i + 3] == 0.0 and c0[i] > 0.3:
			soil += 1
	assert_gt(soil, 10, "root soil attribute")
	# узел: своя земля → другой ключ кэша, оси корней в осях узла
	var p := TerraPlant.new()
	p.species = "oak"
	p.age = 0.9
	add_child(p)
	await frames(2)
	p.force_lod = 2
	p.rebuild()
	assert_gt(p.root_lines.size(), 0, "node keeps root lines")
	assert_gt((p.root_lines_in(p) as Array).size(), 0)
	assert_ne(TerraPlant.cache_key("oak", 0.9, 1.0, 1, 0, {"ground": Panel.preview_ground(2, 25.0)}),
		TerraPlant.cache_key("oak", 0.9, 1.0, 1, 0), "ground in cache key")
	assert_ne(TerraPlant.cache_key("oak", 0.9, 0.0, 1, 0, {"death": 2}), TerraPlant.cache_key("oak", 0.9, 0.0, 1, 0))
	p.queue_free()
	await frames(1)


func test_wind_response_and_attachments() -> void:
	if _res["skip"] != "":
		return
	var sp := TerraPlantLab.spec("birch")
	var live := TerraPlantLab.make(sp, 0.7, 1.0, 3, 2)
	var bare := TerraPlantLab.make(sp, 0.7, 0.0, 3, 2)
	assert_gt(float(live["stats"]["wind_resp"]), float(bare["stats"]["wind_resp"]) * 1.8, "leafy crown catches more wind")
	var oak := TerraPlantLab.make("oak", 0.95, 1.0, 3, 2)
	assert_lt(float(oak["stats"]["wind_resp"]), float(live["stats"]["wind_resp"]), "thick oak bends less than slender birch")
	var bm: ShaderMaterial = (live["mesh"] as ArrayMesh).surface_get_material(0)
	assert_near(float(bm.get_shader_parameter("wind_resp")), float(live["stats"]["wind_resp"]), 1e-4)
	assert_false(bool(bm.get_shader_parameter("evergreen")), "season reaches bark (bare winter crown)")
	# листья и цветы — жёстко за место крепления: шейдеры зовут plant_deform_rigid
	for path in ["res://addons/terra/shaders/terra_plant_leaf.gdshader", "res://addons/terra/shaders/terra_plant_flower.gdshader",
			"res://addons/terra/shaders/terra_plant_fruit.gdshader"]:
		assert_true(FileAccess.get_file_as_string(path).contains("plant_deform_rigid"), path)
	# корни у оврага: свободно висящая длина в UV2.x
	var Panel = load("res://addons/terra/editor/terra_plant_panel.gd")
	var r := TerraPlantLab.generate_raw(TerraPlantLab.spec("oak"), 0.9, 1.0, 2, 1, {"ground": Panel.preview_ground(2, 25.0)})
	var c0: PackedFloat32Array = r["bark"]["c0"]
	var uv2: PackedFloat32Array = r["bark"]["uv2"]
	var col: PackedFloat32Array = r["bark"]["col"]
	var hang := 0
	for i in uv2.size() / 2:
		if c0[i * 4 + 3] == 0.0 and col[i * 4] > 0.01 and uv2[i * 2] > 0.5:
			hang += 1
	assert_gt(hang, 20, "hanging roots carry free length for wind")


func test_thin_twigs_and_bark_layers() -> void:
	if _res["skip"] != "":
		return
	var sp := TerraPlantLab.spec("oak")
	for lod in 3:
		var r := TerraPlantLab.generate_raw(sp, 0.95, 0.0, 3, lod)
		var uv: PackedFloat32Array = r["bark"]["uv"]
		var col: PackedFloat32Array = r["bark"]["col"]
		var c0: PackedFloat32Array = r["bark"]["c0"]
		var mn := 9.0
		for i in uv.size() / 2:
			# ветви (не грибы, не корни); вершина-конус — полрадиуса
			if col[i * 4 + 2] > 1.5 or (c0[i * 4 + 3] == 0.0 and col[i * 4] > 0.01):
				continue
			mn = minf(mn, uv[i * 2])
		assert_gt(mn, [0.0022, 0.004, 0.007][lod] * 0.45, "LOD %d: no hair-thin twigs (%.4f)" % [lod, mn])
	# сухие побеги не свисают нитями: доля вертикальных тонких побегов мала
	var dead := TerraPlantLab.generate_raw(sp, 0.95, 0.0, 3, 0)
	var live := TerraPlantLab.generate_raw(sp, 0.95, 1.0, 3, 0)
	assert_lt(_hanging(dead), maxf(5.0, _hanging(live) * 0.5), "dead twigs do not hang")
	var m := TerraPlantLab.materials(sp, 20.0, 1.0, {"death": 0, "vitality": 0.0, "age": 0.3})
	var bm: ShaderMaterial = m[0]
	assert_gt(float(bm.get_shader_parameter("peel_k")), 0.3, "dry: bark peels")
	assert_near(float(bm.get_shader_parameter("tree_age")), 0.3, 1e-4)
	assert_true(bm.get_shader_parameter("wood_color") is Color)
	assert_true(bm.get_shader_parameter("young_r") is Vector2)


func _hanging(r: Dictionary) -> float:
	var n := 0.0
	for l in r["limb_lines"]:
		var a: PackedFloat32Array = l
		if a.size() < 8:
			continue
		var d := Vector3(a[a.size() - 4] - a[0], a[a.size() - 3] - a[1], a[a.size() - 2] - a[2])
		if d.length() > 1.0 and d.normalized().y < -0.85:
			n += 1.0
	return n


func test_obstacles_stems_mutations() -> void:
	if _res["skip"] != "":
		return
	var Panel = load("res://addons/terra/editor/terra_plant_panel.gd")
	var sp := TerraPlantLab.spec("birch")
	sp["trunk"]["stems"] = 2
	var free := TerraPlantLab.generate_raw(sp, 0.55, 1.0, 4, 1, {"mutation": 0})
	assert_eq((free["stats"]["stems"] as Array)[0], 3, "two stems from the ground (+ base)")
	var arch: Array = Panel.preview_obstacles(1)
	var r := TerraPlantLab.generate_raw(sp, 0.55, 1.0, 4, 1, {"obstacles": arch, "mutation": 0})
	assert_gt(int(r["stats"]["deflected"]), 3, "stem deflected by the arch")
	# ни одна ось ствола не проходит сквозь потолок арки
	var inside := 0
	for l in r["limb_lines"]:
		var a: PackedFloat32Array = l
		for i in range(0, a.size(), 4):
			if a[i + 1] > 2.3 and a[i + 1] < 2.5 and a[i] > -1.25 and a[i] < 3.05 and absf(a[i + 2]) < 1.95:
				inside += 1
	assert_eq(inside, 0, "no limb inside the ceiling")
	# у кого-то из стволов есть точка выше потолка (вышел сбоку и пошёл вверх)
	var top := 0.0
	for l in r["limb_lines"]:
		var a: PackedFloat32Array = l
		top = maxf(top, a[a.size() - 3])
	assert_gt(top, 5.0, "grows up after the arch")
	# тонкое врастает
	var big := TerraPlantLab.generate_raw(TerraPlantLab.spec("oak"), 0.95, 1.0, 4, 1)
	var fence: Array = Panel.preview_obstacles(2, float(big["stats"]["trunk_radius"]))
	var e := TerraPlantLab.generate_raw(TerraPlantLab.spec("oak"), 0.95, 1.0, 4, 1, {"obstacles": fence})
	assert_gt(int(e["stats"]["engulfed"]), 3, "fence bars engulfed")
	assert_gt((e["bark"]["pos"] as PackedFloat32Array).size(), (big["bark"]["pos"] as PackedFloat32Array).size(), "bark lips around bars")
	# мутации: принудительная — у дерева; по зерну — детерминированно и редко
	var dw := TerraPlantLab.generate_raw("birch" if false else TerraPlantLab.spec("birch"), 0.85, 1.0, 21, 2, {"mutation": 6})
	var nm := TerraPlantLab.generate_raw(TerraPlantLab.spec("birch"), 0.85, 1.0, 21, 2, {"mutation": 0})
	assert_eq(int(dw["stats"]["mutation"]), 6)
	assert_lt(float(dw["stats"]["height"]), float(nm["stats"]["height"]) * 0.7, "dwarf")
	var cnt := 0
	for s in 200:
		var q := TerraPlantLab.to_native(TerraPlantLab.spec("birch"), 0.85, 1.0, s, 2)
		q["leaf_type"] = 0
		var rr: Dictionary = TerraNative.core().call("plant_generate", q)
		if int(rr["stats"]["mutation"]) > 0:
			cnt += 1
	assert_gt(cnt, 0, "mutations happen")
	assert_lt(cnt, 20, "mutations are rare (%d / 200)" % cnt)
	var mc := TerraPlantLab.materials(TerraPlantLab.spec("birch"), 20.0, 1.0, {"mutation": 7, "seed": 2})
	assert_ne((mc[1] as ShaderMaterial).get_shader_parameter("color_live"), TerraPlantLab._c("#5f8031"), "leaf colour mutation")


func test_collision_and_contacts() -> void:
	if _res["skip"] != "":
		return
	var p := TerraPlant.new()
	p.species = "oak"
	p.age = 0.9
	p.force_lod = 2
	add_child(p)
	await frames(2)
	p.rebuild()
	assert_gt(p.limb_lines.size(), 3, "limb axes")
	var caps := p.collision_capsules()
	assert_gt(caps.size(), 5, "collision capsules")
	p.collision = true
	var body := p.get_node_or_null("Collision")
	assert_true(body is StaticBody3D, "static body")
	assert_eq(body.get_child_count(), caps.size())
	p.set_contacts([Vector4(1, 2, 0, 1.5), Vector4(-1, 1, 0, 1.0)])
	var mi: MeshInstance3D = p._lods[0]
	assert_eq(TerraPlant.get_instance_state(mi, "push1"), Vector4(-1, 1, 0, 1.0), "second contact")
	assert_gt(float(TerraPlant.get_instance_state(mi, "push_k")), 0.5)
	p.set_contacts([])
	assert_near(float(TerraPlant.get_instance_state(mi, "push_k")), 0.0, 1e-5)
	p.interactive = true
	assert_true(p.get_node_or_null("ContactArea") is Area3D, "contact area")
	p.queue_free()
	await frames(1)


func test_growth_order_and_junctions() -> void:
	if _res["skip"] != "":
		return
	var r := TerraPlantLab.generate_raw(TerraPlantLab.spec("oak"), 0.9, 1.0, 6, 1)
	# у каждой вершины ветви время появления не раньше, чем ствол дорос до её основания: c1.w ≥ 0.12·(доля высоты)
	var c1: PackedFloat32Array = r["bark"]["c1"]
	var col: PackedFloat32Array = r["bark"]["col"]
	var c0: PackedFloat32Array = r["bark"]["c0"]
	var H := float(r["stats"]["height"])
	var bad := 0
	for i in col.size() / 4:
		var lvl := roundi(col[i * 4] * 3.0)
		if lvl == 1 and c0[i * 4 + 3] > 0.0:
			var t := clampf(c1[i * 4 + 1] / maxf(0.1, H), 0.0, 1.0)
			if c1[i * 4 + 3] < 0.12 * t + 0.02:
				bad += 1
	assert_eq(bad, 0, "branches appear after the trunk reached them")
	# воротник: у основания главной ветви радиус коры (UV.x) — как у родителя, дальше — свой
	var uv: PackedFloat32Array = r["bark"]["uv"]
	var thick := 0
	for i in uv.size() / 2:
		var lvl := roundi(col[i * 4] * 3.0)
		if lvl == 2 and uv[i * 2] > 0.08 and uv[i * 2 + 1] < 0.1:
			thick += 1
	assert_gt(thick, 10, "branch base takes parent bark radius")
	# шейдер: опора ветра и слома — в масштабе роста
	var inc := FileAccess.get_file_as_string("res://addons/terra/shaders/terra_plant.gdshaderinc")
	assert_true(inc.contains("vec3 piv = c0.xyz * gs"), "pivot scales with growth")


func test_tortuosity_and_self_avoidance() -> void:
	if _res["skip"] != "":
		return
	var sp := TerraPlantLab.spec("oak")
	sp["foliage"]["type"] = "none"
	sp.erase("flowers")
	sp.erase("fruits")
	var straight := sp.duplicate(true)
	for b in straight["branches"]:
		b["tortuosity"] = 0.0
	var tw := func(r: Dictionary) -> float:
		# средний излом соседних отрезков осей ветвей (рад)
		var s := 0.0
		var n := 0
		for li in range(1, (r["limb_lines"] as Array).size()):
			var a: PackedFloat32Array = r["limb_lines"][li]
			for i in range(4, a.size() - 4, 4):
				var d0 := Vector3(a[i] - a[i - 4], a[i + 1] - a[i - 3], a[i + 2] - a[i - 2])
				var d1 := Vector3(a[i + 4] - a[i], a[i + 5] - a[i + 1], a[i + 6] - a[i + 2])
				if d0.length() > 1e-4 and d1.length() > 1e-4:
					s += d0.angle_to(d1)
					n += 1
		return s / maxf(1, n)
	var rt := TerraPlantLab.generate_raw(sp, 0.9, 1.0, 6, 0, {"no_budget": true})
	var rs := TerraPlantLab.generate_raw(straight, 0.9, 1.0, 6, 0, {"no_budget": true})
	assert_gt(tw.call(rt), tw.call(rs) * 1.5, "tortuous oak limbs (%.3f vs %.3f)" % [tw.call(rt), tw.call(rs)])
	assert_gt(int(rt["stats"]["avoided"]), 10, "branches steer away from other branches")
	# толстые ветви не проходят друг сквозь друга: оси разных ветвей (кроме родителя) не ближе суммы радиусов
	var lines: Array = rt["limb_lines"]
	var hits := 0
	for a_i in range(1, mini(lines.size(), 40)):
		var A: PackedFloat32Array = lines[a_i]
		for b_i in range(a_i + 1, mini(lines.size(), 40)):
			var B: PackedFloat32Array = lines[b_i]
			for i in range(8, A.size(), 8):
				for j in range(8, B.size(), 8):
					var pa := Vector3(A[i], A[i + 1], A[i + 2])
					var pb := Vector3(B[j], B[j + 1], B[j + 2])
					if pa.distance_to(pb) < (A[i + 3] + B[j + 3]) * 0.7:
						hits += 1
	assert_lt(hits, 6, "thick limbs do not interpenetrate (%d)" % hits)
	# листья внутри толстых ветвей не ставятся
	var leafy := TerraPlantLab.generate_raw(TerraPlantLab.spec("oak"), 0.9, 1.0, 6, 0)
	assert_gt(int(leafy["stats"]["culled"]), 0, "leaves inside branches culled")


func test_instance_state_packing_and_bark_fx() -> void:
	var mi := MeshInstance3D.new()
	add_child(mi)
	TerraPlant.set_instance_state(mi, {"wind": 0.7, "season": 0.3, "grow": 0.5, "break_h": 2.0, "lichen": 0.4,
		"resin_fresh": 0.6, "damage_old": 0.8, "push2": Vector4(1, 2, 3, 0.5)})
	assert_near(float(TerraPlant.get_instance_state(mi, "wind")), 0.7, 1e-5)
	assert_near(float(TerraPlant.get_instance_state(mi, "season")), 0.3, 1e-5)
	assert_near(float(TerraPlant.get_instance_state(mi, "grow")), 0.5, 1e-5)
	assert_near(float(TerraPlant.get_instance_state(mi, "gust")), 0.4, 1e-5, "untouched — default")
	assert_near(float(TerraPlant.get_instance_state(mi, "lichen")), 0.4, 1e-5)
	assert_near(float(TerraPlant.get_instance_state(mi, "moss")), 1.0, 1e-5)
	assert_near(float(TerraPlant.get_instance_state(mi, "damage_old")), 0.8, 1e-5)
	assert_eq(TerraPlant.get_instance_state(mi, "push2"), Vector4(1, 2, 3, 0.5))
	TerraPlant.set_instance_state(mi, {"gust": 0.9})
	assert_near(float(TerraPlant.get_instance_state(mi, "wind")), 0.7, 1e-5, "keeps others")
	mi.queue_free()
	# не больше 16 instance uniform у любого шейдера растения
	var inc := FileAccess.get_file_as_string("res://addons/terra/shaders/terra_plant.gdshaderinc")
	for path in ["terra_plant_bark", "terra_plant_leaf", "terra_plant_flower", "terra_plant_fruit"]:
		var src := FileAccess.get_file_as_string("res://addons/terra/shaders/%s.gdshader" % path) + inc
		assert_lt(src.count("instance uniform"), 17, path)
	var p := TerraPlant.new()
	p.species = "pine"
	p.force_lod = 2
	add_child(p)
	await frames(2)
	p.rebuild()
	p.resin_fresh = 0.7
	p.damage_fresh = 0.3
	assert_near(float(TerraPlant.get_instance_state(p._lods[0], "resin_fresh")), 0.7, 1e-5, "slider → instance")
	assert_near(float(TerraPlant.get_instance_state(p._lods[0], "damage_fresh")), 0.3, 1e-5)
	p.queue_free()
	await frames(1)


func test_contact_spheres_from_bodies() -> void:
	if _res["skip"] != "":
		return
	var p := TerraPlant.new()
	p.species = "apple"
	p.force_lod = 2
	add_child(p)
	await frames(2)
	p.rebuild()
	var b := RigidBody3D.new()
	var cs := CollisionShape3D.new()
	var sh := CapsuleShape3D.new()
	sh.radius = 0.3
	sh.height = 1.8
	cs.shape = sh
	b.add_child(cs)
	add_child(b)
	b.global_position = p.global_position + Vector3(1, 2, 0)
	var sp: Array = p.body_spheres(b)
	assert_eq(sp.size(), 3, "capsule → 3 spheres")
	assert_near((sp[1] as Vector4).w, 0.36, 1e-4, "radius + margin")
	assert_true(FileAccess.get_file_as_string("res://addons/terra/shaders/terra_plant.gdshaderinc").contains(
		"v = plant_contacts(mb + rel2, 1.0)"), "leaves pushed out of bodies vertex by vertex")
	b.queue_free()
	p.queue_free()
	await frames(1)
	var scene: Node = load("res://scenes/plant_physics.tscn").instantiate()
	assert_true(scene.has_node("Swing") and scene.has_node("Player") and scene.has_node("Apple"), "physics test scene")
	scene.free()


func test_junction_blend_attributes() -> void:
	if _res["skip"] != "":
		return
	var sp := TerraPlantLab.spec("apple")
	sp["foliage"]["type"] = "none"
	sp.erase("flowers")
	sp.erase("fruits")
	var r := TerraPlantLab.generate_raw(sp, 0.9, 1.0, 2, 0)
	var u2: PackedFloat32Array = r["bark"]["uv2"]
	var uv: PackedFloat32Array = r["bark"]["uv"]
	var col: PackedFloat32Array = r["bark"]["col"]
	var tan: PackedFloat32Array = r["bark"]["tan"]
	var near := 0
	var far := 0
	for i in u2.size() / 2:
		if roundi(col[i * 4] * 3.0) != 1:
			continue
		if uv[i * 2 + 1] < 0.02 and u2[i * 2] > 0.6:
			near += 1
			# касательная у стыка — ось родителя (ствол — почти вертикально)
			assert_gt(absf(tan[i * 4 + 1]), 0.5, "junction tangent = parent axis")
			if near > 20:
				break
		if uv[i * 2 + 1] > 1.5 and u2[i * 2] > 0.05:
			far += 1
	assert_gt(near, 5, "branch base blends into parent bark")
	assert_eq(far, 0, "far from the junction — own bark")
	var sh := FileAccess.get_file_as_string("res://addons/terra/shaders/terra_plant_bark.gdshader")
	assert_true(sh.contains("np / npl : rn, ja"), "second bark sample along parent fibres, with the parent's normal")
	# ветви и корни — развёртка трубки (CUSTOM2/3), ствол — трипланарно; у корней у комля — доля стыка
	var c2: PackedFloat32Array = r["bark"].get("c2", PackedFloat32Array())
	var c3: PackedFloat32Array = r["bark"].get("c3", PackedFloat32Array())
	assert_eq(c2.size(), u2.size() * 2, "tube coords per vertex")
	var br_tube := 0
	var br_n := 0
	for i in c2.size() / 4:
		var lv := roundi(col[i * 4] * 3.0)
		if lv == 1:
			br_n += 1
			if c3[i * 4 + 3] > 0.5 and c2[i * 4 + 3] > 0.0:
				br_tube += 1
	assert_gt(float(br_tube) / maxf(1, br_n), 0.95, "branches use the tube mapping (%d / %d; ends — triplanar)" % [br_tube, br_n])
	assert_true(sh.contains("bark_tube(v_rn"), "tube mapping in the shader")


## V3: объёмная кора вида (пресет вкладки «Кора») — на дереве; сохранили пресет — карты в сцене подменяются.
func test_volume_bark_on_tree() -> void:
	if not TerraPlantLab.available() or not TerraVolume.available():
		skip("terracore not loaded")
		return
	var sp := TerraPlantLab.spec("oak")
	assert_eq(str(sp["bark"].get("volume", "")), "oak_grown", "oak uses the volume preset")
	var im := TerraPlantLab.bark_volume_images("oak_grown")
	assert_false(im.is_empty(), "baked")
	var t: Vector2 = im["tile"]
	assert_gt(t.x, t.y, "tile: along the fibres longer than across")
	assert_eq((im["albedo"] as Image).get_width(), (im["albedo"] as Image).get_height() * 2, "transposed: x — along")
	var mats := TerraPlantLab.materials(sp, 12.0)
	var bm: ShaderMaterial = mats[0]
	assert_eq(bm.get_shader_parameter("bark_tile2"), t, "tree bark tile from the preset")
	assert_eq(str(bm.get_meta(&"bark_volume", "")), "oak_grown")
	# без объёма — тайл лаборатории, как раньше
	var sp2 := sp.duplicate(true)
	sp2["bark"].erase("volume")
	var bm2: ShaderMaterial = TerraPlantLab.materials(sp2, 12.0)[0]
	assert_true(bm2.get_shader_parameter("bark_tile2") == null or bm2.get_shader_parameter("bark_tile2") == Vector2.ZERO,
		"no volume — lab tile")
	# подмена в сцене
	var root := Node3D.new()
	add_child(root)
	var mi := MeshInstance3D.new()
	var bx := BoxMesh.new()
	bx.material = bm
	mi.mesh = bx
	root.add_child(mi)
	bm.set_shader_parameter("bark_alb", null)
	assert_eq(TerraPlantLab.refresh_bark(root, "oak_grown"), 1, "one material refreshed")
	assert_not_null(bm.get_shader_parameter("bark_alb"), "maps put back")
	root.queue_free()


## F4: скелет — ключи побегов одни на всех LOD (ствол, главные ветви на месте); правка точки изгиба двигает её
## ровно на сдвиг (в рамке основания), дочерние ветви — следом, чужие — нет; убрать / добавить точку; правки —
## своя сетка у TerraPlant.
func test_skeleton_edits() -> void:
	if not TerraPlantLab.available():
		skip("terracore not loaded")
		return
	var sp := TerraPlantLab.spec("oak")
	var sk := []
	for lod in 2:
		var d := TerraPlantLab.to_native(sp, 0.8, 1.0, 3, lod, {"skeleton": true})
		var r: Dictionary = TerraNative.core().call("plant_generate", d)
		var by := {}
		for s in r["skeleton"]:
			by[int(s["key"])] = s
		sk.append(by)
	var n1 := 0
	var same := 0
	var close := 0
	for k in sk[0]:
		var s: Dictionary = sk[0][k]
		if s["root"] or int(s["level"]) != 1:
			continue
		n1 += 1
		if sk[1].has(k):
			same += 1
			var a: PackedFloat32Array = s["ctrl"]
			var b: PackedFloat32Array = sk[1][k]["ctrl"]
			var ea := Vector3(a[a.size() - 4], a[a.size() - 3], a[a.size() - 2])
			var eb := Vector3(b[b.size() - 4], b[b.size() - 3], b[b.size() - 2])
			if ea.distance_to(eb) < 0.25 * Vector3(a[1], a[2], a[3]).distance_to(ea):
				close += 1
	assert_eq(same, n1, "all main branches keep their keys on LOD 1 (%d / %d)" % [same, n1])
	assert_gt(float(close) / n1, 0.8, "main branches in place on LOD 1 (%d / %d)" % [close, n1])
	# правка средней точки ветви 1-го уровня
	var k1 := 0
	for k in sk[0]:
		if int(sk[0][k]["level"]) == 1 and not sk[0][k]["root"]:
			k1 = k
			break
	var c0: PackedFloat32Array = sk[0][k1]["ctrl"]
	var mid := (c0.size() / 5) / 2
	var tm := c0[mid * 5]
	var d1 := TerraPlantLab.to_native(sp, 0.8, 1.0, 3, 0, {"skeleton": true,
		"edits": [{"key": k1, "t": tm, "kind": 0, "d": Vector3(0, 1, 0)}]})
	var r1: Dictionary = TerraNative.core().call("plant_generate", d1)
	var by1 := {}
	for s in r1["skeleton"]:
		by1[int(s["key"])] = s
	var c1: PackedFloat32Array = by1[k1]["ctrl"]
	var p0 := Vector3(c0[mid * 5 + 1], c0[mid * 5 + 2], c0[mid * 5 + 3])
	var p1 := Vector3(c1[mid * 5 + 1], c1[mid * 5 + 2], c1[mid * 5 + 3])
	assert_near(p0.distance_to(p1), 1.0, 0.01, "point moved by the edit")
	assert_near(p1 - p0, (sk[0][k1]["frame"] as Basis) * Vector3(0, 1, 0), 0.01, "in the base frame")
	assert_eq(int(c1[mid * 5 + 4]), 1, "flag: moved")
	var child_moved := 0
	var other_moved := 0
	for k in sk[0]:
		var s: Dictionary = sk[0][k]
		if s["root"] or not by1.has(k):
			continue
		var a: PackedFloat32Array = s["ctrl"]
		var b: PackedFloat32Array = by1[k]["ctrl"]
		var dd := Vector3(a[1], a[2], a[3]).distance_to(Vector3(b[1], b[2], b[3]))
		if int(s["parent"]) == k1 and dd > 0.05:
			child_moved += 1
		elif k != k1 and int(s["level"]) <= 1 and dd > 1e-3:
			other_moved += 1
	assert_gt(child_moved, 0, "child branches follow (%d)" % child_moved)
	assert_eq(other_moved, 0, "other main branches unchanged")
	# убрать + добавить
	var d2 := TerraPlantLab.to_native(sp, 0.8, 1.0, 3, 0, {"skeleton": true, "edits": [{"key": k1, "t": tm, "kind": 2},
		{"key": k1, "t": tm * 0.5, "kind": 1, "d": Vector3(0.4, 0, 0)}]})
	var r2: Dictionary = TerraNative.core().call("plant_generate", d2)
	for s in r2["skeleton"]:
		if int(s["key"]) == k1:
			var c2: PackedFloat32Array = s["ctrl"]
			var ts := []
			var flags := []
			for i in range(0, c2.size(), 5):
				ts.append(snappedf(c2[i], 0.001))
				flags.append(int(c2[i + 4]))
			assert_false(snappedf(tm, 0.001) in ts, "point removed")
			assert_true(2 in flags, "point added")
	# своя сетка и ключ кэша у растения с правками
	var opts := {"edits": [{"key": k1, "t": tm, "kind": 0, "d": Vector3(0, 1, 0)}]}
	assert_ne(TerraPlant.cache_key("oak", 0.8, 1.0, 3, 0, opts), TerraPlant.cache_key("oak", 0.8, 1.0, 3, 0, {}),
		"edited plant does not share the species mesh")


## F3: жилки по стоку — у крупного листа на карточке сеть жилок (светлее пластинки): средняя — по оси, боковые — к
## краю; veins = 0 — прежний рисунок; у мелких листьев (веточка на карточке) — как было.
func test_leaf_veins_by_flow() -> void:
	if not TerraPlantLab.available():
		skip("terracore not loaded")
		return
	var core := TerraNative.core()
	var q := {"cluster": 1, "aspect": 0.65, "tip": 0.6, "serration": 0.3, "color": Color(0.4, 0.6, 0.25), "seed": 5,
		"vein_pairs": 8}
	var px := 256
	var a: PackedByteArray = core.call("plant_leaf_card_ex", px, px, q)
	var q0 := q.duplicate()
	q0["veins"] = 0.0
	var b: PackedByteArray = core.call("plant_leaf_card_ex", px, px, q0)
	assert_ne(a, b, "veins change the card")
	assert_eq(a.size(), b.size())
	# силуэт тот же
	var same_a := true
	for i in range(3, a.size(), 4):
		if absi(a[i] - b[i]) > 2:
			same_a = false
			break
	assert_true(same_a, "same silhouette")
	# средняя жилка: по оси листа (x = середина) светлее, чем в стороне на той же высоте
	var mid := 0.0
	var side := 0.0
	var n := 0
	# (лист на карточке чуть повёрнут — ось ищется в полосе ±12 px; в стороне — медиана по полу-ряду)
	for y in range(int(px * 0.3), int(px * 0.7), 4):
		var best := 0.0
		for dx in range(-12, 13):
			best = maxf(best, a[(y * px + px / 2 + dx) * 4 + 1])
		mid += best
		var row := []
		for x in range(px / 2 + 16, int(px * 0.75)):
			if a[(y * px + x) * 4 + 3] > 200:
				row.append(float(a[(y * px + x) * 4 + 1]))
		row.sort()
		side += row[row.size() / 2] if not row.is_empty() else 0.0
		n += 1
	assert_gt(mid / n, side / n + 3.0, "midrib lighter (%.1f vs %.1f)" % [mid / n, side / n])
	# боковые жилки: по горизонтали через половину листа — несколько светлых пиков
	var y0 := int(px * 0.5)
	var peaks := 0
	var prev := 0.0
	var up := false
	for x in range(px / 2 + 6, int(px * 0.82)):
		var v := float(a[(y0 * px + x) * 4 + 1])
		if a[(y0 * px + x) * 4 + 3] < 200:
			break
		if v > prev + 1.0 and not up:
			up = true
		elif v < prev - 1.0 and up:
			peaks += 1
			up = false
		prev = v
	assert_gt(peaks, 0, "side veins cross the half-leaf (%d)" % peaks)


## Хвоя вблизи: кисти LOD 0 → MultiMesh по вариантам; ближние к камере — в пределах бюджета; граница с карточками
## (near_cut) — в слоте экземпляра, без столкновений с другими instance uniform.
func test_near_needles() -> void:
	if _res["skip"] != "":
		return
	var p := TerraPlant.new()
	p.species = "pine_bog"
	p.age = 0.6
	add_child(p)
	await frames(2)
	p.rebuild()
	assert_false(p.near_data.is_empty(), "conifer has near needles")
	var mms: Array = p.near_data["multimeshes"]
	assert_eq(mms.size(), 4, "a MultiMesh per atlas variant")
	var n := 0
	var bb := AABB()
	for vd in mms:
		var pos: PackedVector3Array = vd["pos"]
		assert_eq((vd["buffer"] as PackedFloat32Array).size(), pos.size() * 20, "20 floats per tuft")
		n += pos.size()
		for q in pos:
			bb = bb.expand(q)
	assert_gt(n, 100, "tufts (%d)" % n)
	assert_gt(TerraPlantLab.tuft_verts(mms[0]["mesh"]), 30, "tuft geometry")
	assert_gt(p._near.size(), 0, "near nodes")
	for mi in p._near:
		assert_eq(mi.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "shadow from cards")
	var mat: ShaderMaterial = p.near_data["material"]
	assert_gt(float(mat.get_shader_parameter("albedo_k")), 0.05, "brightness like the cards")
	# камера в кроне — кисти рядом; далеко — ни одной
	p.update_near(bb.get_center())
	assert_gt(p.last_near_tufts, 0, "near tufts in the crown (%d)" % p.last_near_tufts)
	assert_lt(p.last_near_tufts, TerraPlantLab.NEAR_VERT_BUDGET / TerraPlantLab.tuft_verts(mms[0]["mesh"]) + 4, "under budget")
	var shown := 0
	for mi in p._near:
		shown += mi.multimesh.instance_count
	assert_eq(shown, p.last_near_tufts, "instances = selected tufts")
	p.update_near(bb.get_center() + Vector3(500, 0, 0))
	assert_eq(p.last_near_tufts, 0, "none far away")
	# граница: карточки LOD 0 не рисуются ближе near_cut; 0 — выключено
	var lod0: MeshInstance3D = p._lods[0]
	assert_near(float(lod0.get_instance_shader_parameter(&"near_cut")), p.near_distance, 1e-5, "cards cut")
	p.near_distance = 0.0
	assert_near(float(lod0.get_instance_shader_parameter(&"near_cut")), 0.0, 1e-5, "cards everywhere")
	assert_false(p._near[0].visible, "needles off")
	# лиственные — без хвоинок
	var b := TerraPlant.new()
	b.species = "birch"
	b.age = 0.3
	add_child(b)
	await frames(2)
	b.rebuild()
	assert_true(b.near_data.is_empty(), "broadleaf: no near needles")
	p.queue_free()
	b.queue_free()
	await frames(1)


## instance uniform растений: явные слоты, в каждом шейдере (с общим include) — без повторов.
func test_instance_uniform_slots() -> void:
	var inc := FileAccess.get_file_as_string("res://addons/terra/shaders/terra_plant.gdshaderinc")
	var re := RegEx.create_from_string("instance uniform\\s+\\w+\\s+(\\w+)\\s*(?::\\s*instance_index\\((\\d+)\\))?")
	for f in ["bark", "leaf", "needle", "flower", "fruit"]:
		var src := FileAccess.get_file_as_string("res://addons/terra/shaders/terra_plant_%s.gdshader" % f)
		if src.contains("terra_plant.gdshaderinc"):
			src = inc + "\n" + src
		var used := {}
		for m in re.search_all(src):
			assert_ne(m.get_string(2), "", "%s: %s has an explicit slot" % [f, m.get_string(1)])
			var k := m.get_string(2)
			assert_false(used.has(k), "%s: slot %s of %s also used by %s" % [f, k, m.get_string(1), used.get(k, "")])
			used[k] = m.get_string(1)


## VP1: бюджет треугольников по LOD у каждого вида-дерева и куста (с запасом): LOD 0 — до ~40 тыс. (меньше у невысоких),
## LOD 1 — ~6 тыс., LOD 2 — ~1.5 тыс. (без плодов); LOD легче предыдущего; травы — без бюджета (сетки как были).
func test_tris_budget_all_species() -> void:
	if _res["skip"] != "":
		return
	var caps := [48000, 9000, 3000]
	var n := 0
	for it in TerraPresets.shared().plant_list():
		var id := str(it[0])
		var sp := TerraPlantLab.spec(id)
		if str(sp.get("form", "tree")) == "herb":
			continue
		n += 1
		var prev := 1 << 30
		for lod in 3:
			var r := TerraPlantLab.generate_raw(sp, 0.8, 1.0, 1, lod, {"no_near_needles": true})
			var all := 0
			for k in ["bark", "leaves", "flowers", "fruits"]:
				all += (r[k].get("idx", PackedInt32Array()) as PackedInt32Array).size() / 3
			assert_lt(all, caps[lod], "%s LOD %d: %d triangles" % [id, lod, all])
			assert_lt(all, prev, "%s LOD %d lighter than LOD %d" % [id, lod, lod - 1])
			prev = all
			assert_gt(int(r["stats"]["tris_leaves"]) if str(sp.get("foliage", {}).get("type", "leaf")) != "none" else 1, 0,
				"%s LOD %d has foliage" % [id, lod])
			if lod == 2:
				assert_eq((r["fruits"].get("idx", PackedInt32Array()) as PackedInt32Array).size(), 0, "%s: no fruits on LOD 2" % id)
	assert_gt(n, 12, "trees and shrubs checked (%d)" % n)
	# травы — как были (без бюджета)
	var g := TerraPlantLab.generate_raw(TerraPlantLab.spec("grass_meadow"), 0.8, 1.0, 1, 0)
	assert_lt(int(g["stats"]["tris_leaves"]) + int(g["stats"]["tris_bark"]), 1200, "grass stays light")
	assert_false(g["params"].has("bark_budget"), "grass: no budget")


## VP1: кора под бюджет — тонкие побеги без трубки (листва на месте), толстые — проще; карточки листвы крупнее не
## CARD_MAX высоты (густая крона — реже, атлас гуще); хвоя — крестом на всех LOD.
func test_bark_tiers_and_cards() -> void:
	if _res["skip"] != "":
		return
	var sp := _spruce_dense()
	var r0 := TerraPlantLab.generate_raw(sp, 0.8, 1.0, 1, 1, {"no_near_needles": true})
	var st: Dictionary = r0["stats"]
	assert_gt(int(st["ghosts"]), 100, "thin shoots without tubes (%d)" % int(st["ghosts"]))
	var br: PackedFloat32Array = st["bark_r"]
	assert_true(br[0] >= br[1] and br[1] >= br[2] and br[2] > 0.0, "tier radii ordered %s" % str(br))
	assert_lt(int(st["tris_bark"]), int(st["tris_bark_full"]) / 5, "bark much lighter than full")
	# побегов столько же, листва та же по месту (призраки — с листвой)
	var d: Dictionary = r0["params"].duplicate()
	d.erase("bark_r")
	d.erase("bark_budget")
	d["count_only"] = true
	var full: Dictionary = TerraNative.core().call("plant_generate", d)
	assert_eq(full["stats"]["stems"], st["stems"], "same shoots with and without tubes")
	assert_near(float(full["stats"]["leaves"]), float(st["leaves"]), float(st["leaves"]) * 0.12, "same cards (count: without culling)")
	# карточка не длиннее CARD_MAX высоты; атлас — гуще (листьев на карточке больше, чем по её размеру)
	var H := float(st["height"])
	var k := float(r0["params"]["leaf_cluster"])
	assert_lt(float(r0["params"]["leaf_size"]) * sqrt(k), TerraPlantLab.CARD_MAX_NEEDLE[1] * H * 1.01, "card size capped")
	assert_gt(float(r0["params"].get("atlas_k", 0.0)), k, "denser atlas on capped cards")
	# хвоя — крестом (4 треугольника на карточку)
	assert_eq(int(st["tris_leaves"]), int(st["leaves"]) * 4, "crossed needle cards")
	# кора без трубок у тонких: в сетке нет колец тоньше порога ступени 2 (кроме конусов и корней)
	var r2 := TerraPlantLab.generate_raw(TerraPlantLab.spec("oak"), 0.8, 1.0, 1, 2)
	assert_eq((r2["fruits"].get("idx", PackedInt32Array()) as PackedInt32Array).size(), 0, "oak LOD 2: no acorns")
	assert_lt(int(r2["stats"]["tris_bark"]), int(r2["stats"]["tris_bark_full"]) / 5, "oak LOD 2 bark light")


## 13.11: ель прежней формы (крона от 7 % высоты, нижние ветви 0.27 высоты) — густая крона сверх бюджета
## треугольников: на ней проверяются укрупнение карточек и кисти вблизи (у нынешней ели крона уже — бюджет не нужен).
func _spruce_dense() -> Dictionary:
	var sp := TerraPlantLab.spec("spruce").duplicate(true)
	sp["crown"]["crown_base"] = 0.07
	sp["crown"]["prune"] = 0.2
	for b in sp["branches"]:
		if str(b.get("id", "")) == "l1":
			b["length"] = 0.27
	return sp


## VP1: хвоя вблизи — кистей и их размер как до бюджета треугольников (карточки LOD 0 крупнее и реже, кисти — нет).
func test_near_tufts_kept() -> void:
	if _res["skip"] != "":
		return
	var sp := _spruce_dense()
	var r := TerraPlantLab.generate_raw(sp, 0.8, 1.0, 1, 0)
	var tf: PackedFloat32Array = r["tufts"]
	var n := tf.size() / 21
	var cards := int(r["stats"]["leaves"])
	assert_gt(n, cards * 2, "more tufts than cards (%d / %d)" % [n, cards])
	assert_between(float(n), TerraPlantLab.NEAR_TUFT_CARDS * 0.75, TerraPlantLab.NEAR_TUFT_CARDS * 1.25, "tufts as before")
	var s := 0.0
	for i in n:
		s += tf[i * 21 + 9]
	# кисть прежнего размера: длина хвои × √(листьев на кисть прежнего бюджета) ~ 1.2–1.8 м у ели
	assert_between(s / n, 0.8, 2.2, "tuft size as before (%.2f m)" % (s / n))


## VP1: LOD по размеру на экране — дальности по углу обзора и высоте вида, пропорциональны высоте растения, по
## порядку; запас переходов (гистерезис) и растворение; одиночное растение пересчитывает дальности, когда угол обзора
## поменялся.
func test_lod_screen_size() -> void:
	if _res["skip"] != "":
		return
	var ld := TerraPlant.lod_distances(25.0, TerraPlant.VIEW_K_DEFAULT)
	assert_between(ld.x, 30.0, 40.0, "1080p, 75°: spruce LOD 0 to ~35 m (%.0f)" % ld.x)
	assert_between(ld.y, 90.0, 115.0, "LOD 1 to ~100 m (%.0f)" % ld.y)
	assert_gt(ld.z, 1000.0, "LOD 2 far (%.0f)" % ld.z)
	assert_true(ld.x < ld.y and ld.y < ld.z, "ordered")
	assert_near(TerraPlant.lod_distances(12.5, TerraPlant.VIEW_K_DEFAULT).x, ld.x * 0.5, 1e-3, "∝ height")
	assert_near(TerraPlant.lod_distances(25.0, TerraPlant.VIEW_K_DEFAULT, TerraPlant.LOD_PIXELS, 1.5).x, ld.x * 1.5, 1e-3,
		"lod_scale multiplies")
	var hi := TerraPlant.lod_distances(25.0, TerraPlant.VIEW_K_DEFAULT, Vector3(800.0, 280.0, 18.0))
	assert_lt(hi.x, ld.x, "higher pixel threshold — nearer")
	# камера: угол обзора и высота вида
	var sv := SubViewport.new()
	sv.size = Vector2i(1920, 1080)
	add_child(sv)
	var cam := Camera3D.new()
	cam.fov = 75.0
	sv.add_child(cam)
	await frames(1)
	assert_near(TerraPlant.camera_view_k(cam), TerraPlant.VIEW_K_DEFAULT, 1.0, "1080p, 75°")
	cam.fov = 50.0
	assert_gt(TerraPlant.camera_view_k(cam), TerraPlant.VIEW_K_DEFAULT * 1.5, "narrower — farther")
	cam.fov = 75.0
	sv.size = Vector2i(1280, 720)
	assert_near(TerraPlant.camera_view_k(cam), TerraPlant.VIEW_K_DEFAULT * 720.0 / 1080.0, 1.0, "720p — nearer")
	cam.keep_aspect = Camera3D.KEEP_WIDTH
	assert_near(TerraPlant.camera_view_k(cam), 720.0 / (2.0 * tan(deg_to_rad(37.5)) * 720.0 / 1280.0), 1.0, "horizontal FOV")
	sv.queue_free()
	# узел: запасы переходов и растворение; стыки LOD совпадают
	var c2 := Camera3D.new()
	c2.fov = 75.0
	add_child(c2)
	c2.make_current()
	var p := TerraPlant.new()
	p.species = "birch"
	p.age = 0.4
	add_child(p)
	await frames(2)
	p.rebuild()
	var by := {}
	for mi in p._lods:
		by[int(mi.get_meta(&"lod"))] = mi
	for i in 3:
		var mi: MeshInstance3D = by[i]
		assert_eq(mi.visibility_range_fade_mode, GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF, "LOD %d dithered fade" % i)
		assert_gt(mi.visibility_range_end_margin, 0.5, "LOD %d hysteresis margin" % i)
		if i < 2:
			assert_near((by[i + 1] as MeshInstance3D).visibility_range_begin, mi.visibility_range_end, 1e-3, "LOD %d → %d seam" % [i, i + 1])
	var e0: float = (by[0] as MeshInstance3D).visibility_range_end
	var want := TerraPlant.lod_distances(p.height(), TerraPlant.camera_view_k(c2)).x
	assert_near(e0, want, want * 0.02, "from the current camera")
	# угол обзора уже — LOD 0 дальше (одиночное растение — само, раз в 0.5 с)
	c2.fov = 40.0
	await get_tree().create_timer(0.8).timeout
	assert_gt((by[0] as MeshInstance3D).visibility_range_end, e0 * 1.5, "FOV change re-applies ranges")
	p.queue_free()
	c2.queue_free()
	await frames(1)


## VP1: крона дальних LOD — как у LOD 0 там, где они включаются (растр сбоку со сглаживанием, plant_raster.gd): летом
## силуэт кроны (IoU) и покрытие листвой в её рамке, кора насквозь не видна; зимой у листопадных — голые ветви (кора и
## атлас веточек на карточках) не реже и не гуще, чем на LOD 0. У каждого вида-дерева и куста.
func test_lod_crown_coverage() -> void:
	if _res["skip"] != "":
		return
	const R := preload("res://tests/unit/plant_raster.gd")
	# силуэт: у редкой кроны (пучки сосны болотной, вайи пальмы, шиповник: силуэт эталона в рамке < 0.5) IoU растра —
	# в основном шум, там — только грубо; покрытие — у всех
	const IOU_MIN := [0.0, 0.72, 0.7]
	const IOU_MIN_SPARSE := 0.35
	const COV := [Vector2(), Vector2(0.75, 1.25), Vector2(0.72, 1.25)]
	# зима (кора и веточки; на 96 пикс. тонкие веточки — шум растра): сторож от пустой или сплошной кроны
	const IOU_MIN_WINTER := 0.33
	const COV_WINTER := Vector2(0.75, 1.65)
	var bad := []
	var n := 0
	var nw := 0
	for it in TerraPresets.shared().plant_list():
		var id := str(it[0])
		var sp := TerraPlantLab.spec(id)
		if str(sp.get("form", "tree")) == "herb" or str(sp.get("foliage", {}).get("type", "leaf")) == "none":
			continue
		n += 1
		var raws := []
		for lod in 3:
			raws.append(TerraPlantLab.generate_raw(sp, 0.8, 1.0, 1, lod, {"no_near_needles": true}))
		var fr := R.frame_of(raws[0])
		var ref := R.raster(raws[0], sp, fr)
		for lod in [1, 2]:
			var m := R.compare(ref, R.raster(raws[lod], sp, fr))
			var imin: float = IOU_MIN[lod] if m["fill"] >= 0.5 else IOU_MIN_SPARSE
			if m["iou"] < imin or m["cov"] < COV[lod].x or m["cov"] > COV[lod].y or m["through"] > 0.06:
				bad.append("%s L%d iou %.2f cov %.2f through %.2f" % [id, lod, m["iou"], m["cov"], m["through"]])
		var deciduous := not bool(sp.get("season", {}).get("evergreen", true)) and str(sp.get("foliage", {}).get("type", "leaf")) != "needle"
		if not deciduous:
			continue
		nw += 1
		var refw := R.raster(raws[0], sp, fr, 96, 2, ["twigs"])
		for lod in [1, 2]:
			var m := R.compare(refw, R.raster(raws[lod], sp, fr, 96, 2, ["twigs"]), "b")
			if m["iou"] < IOU_MIN_WINTER or m["cov"] < COV_WINTER.x or m["cov"] > COV_WINTER.y:
				bad.append("%s winter L%d iou %.2f cov %.2f" % [id, lod, m["iou"], m["cov"]])
	assert_gt(n, 12, "trees and shrubs checked (%d)" % n)
	assert_gt(nw, 5, "deciduous checked in winter (%d)" % nw)
	assert_eq(bad, [], "crown kept on LOD 1, 2")
	# материал: у листопадных зимой — веточки на части карточек (доля по площади побегов без трубки), у хвойных — нет
	for lod in 3:
		var b := TerraPlantLab.make("oak", 0.8, 1.0, 1, lod, {"no_near_needles": true})
		var lm: ShaderMaterial = b["materials"][1]
		assert_true(lm.get_shader_parameter("winter_twigs") == true, "oak L%d: winter twigs" % lod)
		assert_not_null(lm.get_shader_parameter("twig_tex"), "oak L%d: twig atlas" % lod)
		assert_between(float(lm.get_shader_parameter("twig_keep")), 0.01, 1.0, "oak L%d: share of twig cards" % lod)
	var pm := TerraPlantLab.make("pine", 0.8, 1.0, 1, 1, {"no_near_needles": true})
	assert_true((pm["materials"][1] as ShaderMaterial).get_shader_parameter("winter_twigs") != true, "pine: no winter twigs")


## VP2v: воксели дальнего дерева (TerraPlantVoxels, terracore plant_voxelize) — детерминизм, уровни (клетка ×2),
## покрытие проекции сохраняется при сложении уровней, цвет и нормали в разумных пределах, память ограничена, ресурсы
## отрисовки (текстура данных, материал, общая сетка четырёхугольников).
func test_voxels_levels_coverage_memory() -> void:
	if _res["skip"] != "":
		return
	if not TerraPlantVoxels.available():
		skip("terracore without plant_voxelize")
		return
	for sp_id in ["pine", "apple"]:
		var sp := TerraPlantLab.spec(sp_id)
		var raw0 := TerraPlantLab.generate_raw(sp, 0.6, 1.0, 3, 0, {"no_near_needles": true})
		var f0 := TerraPlantLab.finish(sp, raw0, 0.6, 1.0, 3, {})
		var inp := TerraPlantVoxels.surfaces_input(raw0, TerraPlantVoxels.atlas_inputs(f0["materials"]))
		var a := TerraPlantVoxels.voxelize(inp)
		var b := TerraPlantVoxels.voxelize(inp)
		var lv: Array = a["levels"]
		assert_eq(lv.size(), TerraPlantVoxels.LEVELS, "%s: levels" % sp_id)
		for i in lv.size():
			assert_eq(lv[i]["data"], b["levels"][i]["data"], "%s L%d: deterministic" % [sp_id, i])
		var d0: Vector3i = lv[0]["dims"]
		assert_eq(maxi(d0.x, maxi(d0.y, d0.z)), TerraPlantVoxels.RES, "%s: finest grid %s" % [sp_id, str(d0)])
		var H := float(f0["stats"]["height"])
		assert_between(float(lv[0]["cell"]) * TerraPlantVoxels.RES, H * 0.6, H * 2.5, "%s: grid fits the tree" % sp_id)
		var c0: Vector3 = lv[0]["cover"]
		assert_gt(c0.x, 0.0, "%s: crown covers something" % sp_id)
		for i in range(1, lv.size()):
			var d: Vector3i = lv[i]["dims"]
			var dp: Vector3i = lv[i - 1]["dims"]
			assert_eq(d, Vector3i((dp.x + 1) / 2, (dp.y + 1) / 2, (dp.z + 1) / 2), "%s L%d: dims halve" % [sp_id, i])
			assert_near(float(lv[i]["cell"]), float(lv[i - 1]["cell"]) * 2.0, 1e-4, "%s L%d: cell doubles" % [sp_id, i])
			assert_lt(int(lv[i]["count"]), int(lv[i - 1]["count"]), "%s L%d: fewer voxels" % [sp_id, i])
			# покрытие проекции вдоль осей: сложение столбиков его сохраняет (грубые уровни — немного «шире» из-за
			# совпадающих сгустков в соседних клетках)
			var c: Vector3 = lv[i]["cover"]
			for ax in 3:
				var k := c[ax] / maxf(1e-6, c0[ax])
				assert_between(k, 0.97, 1.0 + 0.08 * i, "%s L%d axis %d: coverage kept (%.3f)" % [sp_id, i, ax, k])
		# покрытие сбоку не больше площади карточек с альфой (одна сторона) и не крошечное
		var area: PackedFloat32Array = a["area"]
		assert_between(c0.x, 0.02 * (area[1] + area[0]), area[0] + area[1] + area[2] + area[3], "%s: cover vs area" % sp_id)
		# содержимое вокселей (уровень 1): нормали, здоровье, яркость, непрозрачность, кора у комля
		var data: PackedByteArray = lv[1]["data"]
		var n := int(lv[1]["count"])
		assert_eq(data.size(), n * TerraPlantVoxels.BYTES, "%s: %d bytes per voxel" % [sp_id, TerraPlantVoxels.BYTES])
		var leafy := 0
		var hsum := 0.0
		var lsum := 0.0
		var wood_low := 0
		var dims: Vector3i = lv[1]["dims"]
		for v in n:
			var o := v * TerraPlantVoxels.BYTES
			assert_true(data[o] < dims.x and data[o + 1] < dims.y and data[o + 2] < dims.z, "voxel inside grid")
			if data[o + 5] > 0:
				leafy += 1
				hsum += data[o + 11] / 255.0
				lsum += data[o + 12] / 255.0
			if data[o + 4] > 40 and data[o + 1] <= dims.y * 0.3:
				wood_low += 1
		assert_gt(leafy, n / 3, "%s: most voxels have foliage (%d / %d)" % [sp_id, leafy, n])
		assert_between(hsum / maxi(1, leafy), 0.6, 1.0, "%s: live foliage" % sp_id)
		assert_between(lsum / maxi(1, leafy), 0.05, 0.9, "%s: atlas brightness" % sp_id)
		assert_gt(wood_low, 0, "%s: trunk low in the grid is wood" % sp_id)
		# память: список вокселей всех уровней — не больше ~1.5 МБ (видеопамять — без уровней, где вокселей больше
		# 4 × треугольников LOD 2)
		var mem := TerraPlantVoxels.memory(a)
		assert_lt(int(mem["list"]), 1500000, "%s: voxel memory %d B" % [sp_id, int(mem["list"])])
		var built := TerraPlantVoxels.build(a, f0["materials"], 4000)
		assert_gt(int(built["bytes"]), 0, "%s: uploaded" % sp_id)
		assert_lt(int(built["bytes"]), int(mem["list"]) + 40000, "%s: dense level skipped" % sp_id)
		for L in built["levels"]:
			if L["material"] == null:
				assert_gt(int(L["count"]), 4000, "only too dense levels skipped")
				continue
			var m: ShaderMaterial = L["material"]
			assert_eq(int(m.get_shader_parameter("vox_count")), int(L["count"]), "count in material")
			var tex: Texture2D = m.get_shader_parameter("vox_data")
			assert_eq(tex.get_width(), TerraPlantVoxels.ROW * TerraPlantVoxels.BYTES / 4, "data texture row")
			assert_eq(tex.get_height(), (int(L["count"]) + TerraPlantVoxels.ROW - 1) / TerraPlantVoxels.ROW, "data texture rows")
			assert_true(int((L["mesh"] as Mesh).get_meta(&"quads")) >= int(L["count"]), "quad mesh fits the voxels")
		# уровень по размеру на экране: дальше — грубее, воксель не мельче voxel_px
		var lv_b: Array = built["levels"]
		var prev := -1
		for hp in [400.0, 140.0, 70.0, 35.0, 16.0, 8.0]:
			var li := TerraPlantVoxels.level_for(lv_b, H, hp)
			assert_true(li >= prev, "%s: coarser when smaller (%d px → L%d)" % [sp_id, hp, li])
			prev = li
			if li < lv_b.size() - 1:
				assert_true(float(lv_b[li]["cell"]) / H * hp >= TerraPlantVoxels.VOXEL_PX * 0.999, "voxel not below voxel_px")
	# цвет листвы — из материала вида (живой цвет, время года — instance-параметры)
	var sp2 := TerraPlantLab.spec("birch")
	var mats := TerraPlantLab.materials(sp2, 15.0, 1.0, {})
	var bm := TerraPlantVoxels.build({"origin": Vector3.ZERO, "levels": [{"dims": Vector3i(1, 1, 1), "cell": 1.0,
		"count": 1, "data": PackedByteArray([0, 0, 0, 255, 0, 200, 0, 0, 128, 128, 255, 255, 90, 0, 64, 64, 128, 128, 128, 64, 85, 85, 85, 0]),
		"cover": Vector3.ONE, "bricks": 1, "culled": 0}]}, mats)
	var vm: ShaderMaterial = bm["levels"][0]["material"]
	assert_eq(vm.get_shader_parameter("color_live"), mats[1].get_shader_parameter("color_live"), "leaf colour from species")
	assert_eq(vm.get_shader_parameter("evergreen"), false, "birch: deciduous (leaves fall by season)")
	var bc: Vector3 = vm.get_shader_parameter("bark_color")
	assert_gt(bc.x, 0.3, "birch bark is light (mean of the bark texture)")


## mean_color (bark_mean) — среднее линейных по всей текстуре (было resize(1, 1): выборка середины картинки).
func test_mean_color_is_linear_average() -> void:
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0))
	img.fill_rect(Rect2i(0, 0, 16, 64), Color(1, 1, 1))     # белая четверть слева, середина — чёрная
	var c := TerraPlantLab.mean_color(ImageTexture.create_from_image(img))
	assert_near(c.r, 0.25, 0.02, "quarter white → 0.25 (not the centre pixel)")
	var g := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	g.fill(Color8(188, 188, 188))
	assert_near(TerraPlantLab.mean_color(ImageTexture.create_from_image(g)).g, 0.5027, 0.005, "sRGB 188 → linear 0.50")


func test_ground_cover_groups() -> void:
	# DC1.1: покров у земли (ярус трав): щебень — группа камней одной сеткой, утоплены; проще с LOD; подушки мха
	for id in ["stones_small", "moss_cushion"]:
		var sp := TerraPlantLab.spec(id)
		assert_eq(str(sp.get("form")), "herb", id + ": in the herb layer")
		assert_false(TerraPlantLab.debris_of(sp).is_empty(), id + ": cover")
		var tris := []
		for lod in 3:
			var r := TerraPlantLab.generate_raw(sp, 0.8, 0.9, 5, lod, {})
			assert_false(r.is_empty(), id + " lod %d" % lod)
			var bk: Dictionary = r["bark"]
			tris.append((bk["idx"] as PackedInt32Array).size() / 3)
			var pos: PackedFloat32Array = bk["pos"]
			var lo := INF
			var hi := -INF
			for i in range(1, pos.size(), 3):
				lo = minf(lo, pos[i])
				hi = maxf(hi, pos[i])
			assert_lt(lo, 0.0, id + ": sunk into the ground")
			assert_lt(hi, 0.6, id + ": low (%.2f m)" % hi)
		assert_gt(tris[0], tris[1], id + ": LOD 1 simpler")
		assert_true(tris[1] >= tris[2], id + ": LOD 2 not heavier")
	var cr := TerraPlantLab._count_range(TerraPlantLab.debris_of(TerraPlantLab.spec("stones_small")))
	assert_gt(cr.y, 1, "stones come in groups")
	var g := TerraPlantLab.generate_raw(TerraPlantLab.spec("stones_small"), 0.8, 0.9, 5, 2, {})
	assert_gt((g["bark"]["idx"] as PackedInt32Array).size() / 3, 20 * cr.x - 1, "a group of at least %d stones" % cr.x)
	assert_eq(str(TerraPlantLab.spec("tussock").get("form")), "herb")
