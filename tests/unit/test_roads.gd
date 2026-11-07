extends "res://tests/framework/test_case.gd"
## TS11: дороги (TerraRoad): старение рецепта (aged), пресеты видов, лента вдоль кривой, подгонка рельефа (полотно
## ровное поперёк, откос к прежнему рельефу, отмена), зарастание по поверхностям рельефа.


func test_aged_recipe() -> void:
	var r := TerraMaterialLab.recipe("road_asphalt")
	assert_false(r.is_empty(), "road_asphalt")
	var r0 := TerraMaterialLab.aged(r, 0.0)
	var r1 := TerraMaterialLab.aged(r, 1.0)
	var rh := TerraMaterialLab.aged(r, 0.5)
	assert_false(r0.has("aging"), "aging table consumed")
	var lay := func(rec: Dictionary, id: String) -> Dictionary:
		for L in rec["layers"]:
			if L["id"] == id:
				return L
		return {}
	# выбоины появляются только со старением (порог 0.55)
	assert_eq(lay.call(r0, "potholes").get("enabled", true), false, "no potholes when new")
	assert_eq(lay.call(rh, "potholes").get("enabled", true), false, "no potholes at 0.5")
	assert_true(lay.call(r1, "potholes").get("enabled", true), "potholes when ruined")
	assert_gt(float(lay.call(r1, "alligator")["amp"]), float(lay.call(TerraMaterialLab.aged(r, 0.3), "alligator")["amp"]),
		"cracks deepen")
	# цвет светлеет (выгорание), шероховатость растёт
	var g0 := Color.html(str(r0["gradient"][1][1]))
	var g1 := Color.html(str(r1["gradient"][1][1]))
	assert_gt(g1.get_luminance(), g0.get_luminance() + 0.1, "faded")
	assert_gt(float(r1["roughness"]), float(r0["roughness"]))
	# рецепт без таблицы — как есть
	assert_eq(TerraMaterialLab.aged(TerraMaterialLab.recipe("granite"), 0.7)["layers"].size(),
		TerraMaterialLab.recipe("granite")["layers"].size())


func test_road_presets() -> void:
	var P := TerraPresets.shared()
	var ids := []
	for it in P.road_list():
		ids.append(it[0])
	assert_has(ids, "asphalt")
	assert_has(ids, "dirt")
	for id in ids:
		var d := P.resolved("roads", id)
		assert_false(TerraMaterialLab.recipe(str(d["material"])).is_empty(), id + ": material exists")
		assert_gt(float(d["width"]), 1.0)
	assert_near(TerraRoad.at_age([0.2, 0.8], 0.5), 0.5, 1e-6)
	assert_near(TerraRoad.at_age(0.3, 0.9), 0.3, 1e-6)
	# зарастание поверхностей: трава > земля > песок > камень
	var veg := func(id: String) -> float: return P.surface_type(id).vegetation_k()
	assert_gt(veg.call("turf"), veg.call("soil"))
	assert_gt(veg.call("soil"), veg.call("beach_sand"))
	assert_gt(veg.call("beach_sand"), veg.call("granite"))


func test_road_mesh_and_conform() -> void:
	if not TerraAreaOps.available() or not TerraMaterialLab.available():
		skip("terracore not loaded")
		return
	var root := Node3D.new()
	add_child(root)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.position = Vector3(0, 200, 0)
	cam.make_current()
	var t := TerraTerrain.new()
	t.world_path = tmp_path("road_world")
	t.use_zones = false
	root.add_child(t)
	await frames(2)
	var road := TerraRoad.new()
	road.preset = "dirt"
	road.aging = 0.7
	var c := Curve3D.new()
	c.add_point(Vector3(-40, 0, 10))
	c.add_point(Vector3(0, 0, -5), Vector3(-15, 0, 0), Vector3(15, 0, 0))
	c.add_point(Vector3(45, 0, 20))
	road.curve = c
	t.add_child(road)
	await frames(2)
	var n := road.rebuild()
	assert_gt(n, 100, "stations along ~90 m every 0.5 m")
	assert_gt(float(road.last_stats.get("length", 0.0)), 80.0)
	var mi := road.get_node_or_null("RoadMesh") as MeshInstance3D
	assert_not_null(mi, "mesh")
	assert_gt(mi.mesh.get_faces().size(), 1000)
	# лицом вверх (нормали и обход: сверху видно, не отсекается)
	var arr := mi.mesh.surface_get_arrays(0)
	var nrm: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var up := 0
	for nv in nrm:
		if nv.y > 0.5:
			up += 1
	assert_gt(float(up) / nrm.size(), 0.95, "normals up")
	var f := mi.mesh.get_faces()
	var fn := (f[1] - f[0]).cross(f[2] - f[0])
	assert_lt(fn.y, 0.0, "clockwise from above (Godot front face): cross of edges points down")
	# подгонка: поперёк полотна ровно (проселок без уклона), обочина вровень, далеко — прежний рельеф
	var w := t.world
	var st := road.stations(1.0)
	var mid: Dictionary = st[st.size() / 2]
	var p: Vector3 = mid["p"]
	var s: Vector3 = mid["s"]
	var far_before := w.height_at(p.x + s.x * 30.0, p.z + s.z * 30.0, 0, -1, true)
	var snap := road.conform_terrain()
	assert_false(snap.has("error"), str(snap.get("error", "")))
	assert_gt(int(snap.get("samples", 0)), 300, "samples changed")
	var hw := road.half_width()
	var e1 := w.height_at(p.x - s.x * (hw + 0.2), p.z - s.z * (hw + 0.2), 0, -1, true)
	var e2 := w.height_at(p.x + s.x * (hw + 0.2), p.z + s.z * (hw + 0.2), 0, -1, true)
	assert_lt(absf(e1 - e2), 0.08, "road level across (edges)")
	var hr := road.road_heights([mid])
	assert_lt(absf(e1 - hr[0]), 0.08, "edge at road height")
	# под колеями — ниже (лента не уходит под землю)
	var cen := w.height_at(p.x, p.z, 0, -1, true)
	assert_lt(cen, e1 - 0.05, "terrain dips under the ruts")
	assert_near(w.height_at(p.x + s.x * 30.0, p.z + s.z * 30.0, 0, -1, true), far_before, 0.01, "far terrain untouched")
	# повторная подгонка — то же (высота полотна по краям, не «проседает»)
	var hr2 := road.road_heights([mid])
	road.conform_terrain()
	assert_near(road.road_heights([mid])[0], hr2[0], 0.03, "stable re-conform")
	# снять — как было до последней подгонки
	road.unconform_terrain()
	assert_near(w.height_at(p.x - s.x * (hw + 0.2), p.z - s.z * (hw + 0.2), 0, -1, true), e1, 0.02, "unconform → state before 2nd")
	root.queue_free()
	await frames(2)


func test_material_by_age_cached() -> void:
	if not TerraMaterialLab.available():
		skip("terracore not loaded")
		return
	var a := TerraRoad.road_material("road_dirt", 0.31, 96)
	var b := TerraRoad.road_material("road_dirt", 0.29, 96)
	assert_false(a.is_empty())
	assert_eq(a, b, "same 0.05 step → cached")
	var c2 := TerraRoad.road_material("road_dirt", 0.9, 96)
	assert_ne(a["alb"], c2["alb"], "another age → another bake")
	assert_gt(float(a["hrange"]), 0.001)


func test_aged_materials_seamless() -> void:
	if not TerraMaterialLab.available():
		skip("terracore not loaded")
		return
	var M = load("res://tests/unit/test_materials.gd").new()
	for id in ["road_asphalt", "road_dirt"]:
		for age in [0.3, 0.7, 1.0]:
			var lab := TerraMaterialLab.new()
			assert_true(lab.bake(TerraMaterialLab.aged(TerraMaterialLab.recipe(id), age), 96))
			assert_lt(M._seam(lab), 3e-5, "%s @ %.1f: x seam" % [id, age])
			assert_lt(M._seam_z(lab), 3e-5, "%s @ %.1f: z seam" % [id, age])
	M.free()


func test_root_heave() -> void:
	if not TerraPlantLab.available():
		skip("terracore 0.13+ not loaded")
		return
	var road := TerraRoad.new()
	road.preset = "asphalt"
	road.aging = 0.9
	road.step_along = 0.25
	var c := Curve3D.new()
	c.add_point(Vector3(-15, 0, 0))
	c.add_point(Vector3(15, 0, 0))
	road.curve = c
	add_child(road)
	await frames(2)
	road.rebuild()
	assert_eq(float(road.last_stats.get("root_heave", 0.0)), 0.0, "no trees — no heave")
	var sp := TerraPlantLab.spec("oak")
	sp["roots"]["surface"] = 1.0
	var p := TerraPlant.new()
	p.species = "oak"
	p.spec_override = sp
	p.age = 0.95
	p.force_lod = 1
	p.position = Vector3(0, 0, 4.0)
	add_child(p)
	await frames(2)
	p.rebuild()
	assert_true(road.is_in_group(&"terra_road"))
	assert_true(road.roots_near(p), "tree near road")
	road.rebuild()
	var h := float(road.last_stats.get("root_heave", 0.0))
	assert_gt(h, 0.02, "roots lift asphalt (%.3f)" % h)
	assert_lt(h, 0.16, "heave stays plausible")
	assert_gt(int(road.last_stats.get("root_verts", 0)), 20, "crack mask along roots")
	p.queue_free()
	road.queue_free()
	await frames(1)
