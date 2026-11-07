extends "res://tests/framework/test_case.gd"
## FL: зоны растительности (TerraForest) — окраска, раскладка (расстояния, вероятности, поляны, дороги), варианты
## (разброс возраста и состояния, мутации), отмена, построение деревьев в фоне.


func _forest(zone := {}) -> TerraForest:
	var f := TerraForest.new()
	var z := TerraForest.default_zone(0)
	for k in zone:
		z[k] = zone[k]
	f.zones = [z]
	f.build_plants = false
	add_child(f)
	return f


func test_paint_and_snapshot() -> void:
	var f := _forest()
	await frames(1)
	var z: TerraPlantZone = f.zone_nodes()[0]
	var b := {}
	z.paint(10.0, 10.0, 8.0, true, b)
	assert_eq(f.zone_at(10.0, 10.0), 0, "painted")
	assert_eq(f.zone_at(30.0, 30.0), -1, "outside")
	var snap := z.snapshot(z.raster.keys())
	var b2 := {}
	z.paint(10.0, 10.0, 3.0, false, b2)
	assert_eq(f.zone_at(10.0, 10.0), -1, "erased centre")
	assert_eq(f.zone_at(16.0, 10.0), 0, "ring stays")
	z.apply_snapshot(snap)
	assert_eq(f.zone_at(10.0, 10.0), 0, "undo restores")
	assert_true(b.size() >= 1 and b.values()[0] == null, "before: chunk did not exist")
	# по ту сторону нуля (отрицательные координаты, несколько кусков)
	f.paint_circle(-70.0, -5.0, 6.0, 0)
	assert_eq(f.zone_at(-70.0, -5.0), 0)
	f.queue_free()


func test_zone_transform() -> void:
	var f := _forest({"min_dist": 4.0, "max_dist": 6.0})
	await frames(1)
	var z: TerraPlantZone = f.zone_nodes()[0]
	z.paint(10.0, 10.0, 12.0, true)
	var pts0 := f.zone_points(z)
	assert_gt(pts0.size(), 5)
	z.position = Vector3(100.0, 0.0, -20.0)
	assert_eq(f.zone_at(110.0, -10.0), 0, "moved")
	assert_eq(f.zone_at(10.0, 10.0), -1, "old place free")
	var pts1 := f.zone_points(z)
	assert_eq(pts1.size(), pts0.size(), "same trees after move")
	assert_true(((pts1[0]["f"] as Vector2) - (pts0[0]["f"] as Vector2)).is_equal_approx(Vector2(100.0, -20.0)), "trees move with zone")
	z.rotation.y = PI * 0.5
	var g := z.frame() * Vector3(10.0, 0.0, 10.0)
	assert_eq(f.zone_at(g.x, g.z), 0, "rotated")
	z.rotation.y = 0.0
	z.scale = Vector3(2.0, 1.0, 1.0)
	assert_eq(f.zone_at(100.0 + 20.0 + 20.0, -10.0), 0, "stretched along x")
	assert_eq(f.zone_at(100.0 + 10.0, -10.0 + 18.0), -1, "not along z")
	assert_gt(f.zone_points(z).size(), pts0.size() * 1.4, "stretched — more trees, same spacing")
	assert_near(z.area_m2(), 2.0 * PI * 144.0, 2.0 * PI * 144.0 * 0.15, "area")
	f.queue_free()


func test_layout_distances_probability_roads() -> void:
	var f := _forest({"min_dist": 5.0, "max_dist": 9.0, "species": [{"id": "pine", "p": 0.5}, {"id": "birch", "p": 0.25}]})
	await frames(1)
	var z: TerraPlantZone = f.zone_nodes()[0]
	z.paint(32.0, 32.0, 40.0, true)
	var pts := f.zone_points(z)
	assert_gt(pts.size(), 40, "many points (%d)" % pts.size())
	var per := {"pine": 0, "birch": 0, "": 0}
	for q in pts:
		per[q["species"]] = int(per.get(q["species"], 0)) + 1
	# расстояния — не ближе радиусов и через швы кусков
	var bad := 0
	for i in pts.size():
		for j in range(i + 1, pts.size()):
			if (pts[i]["f"] as Vector2).distance_to(pts[j]["f"]) < maxf(pts[i]["r"], pts[j]["r"]) - 1e-3:
				bad += 1
	assert_eq(bad, 0, "spacing respected across chunk seams")
	var n := float(pts.size())
	assert_near(per["pine"] / n, 0.5, 0.12, "pine share")
	assert_near(per["birch"] / n, 0.25, 0.1, "birch share")
	assert_near(per[""] / n, 0.25, 0.1, "clearings share")
	# реже при большем «до»
	var f2 := _forest({"min_dist": 5.0, "max_dist": 20.0})
	await frames(1)
	f2.paint_circle(32.0, 32.0, 40.0, 0)
	assert_lt(f2.zone_points(f2.zone_nodes()[0]).size(), pts.size(), "sparser with larger max distance")
	# детерминизм
	(f._zs[z]["raw"] as Dictionary).clear()
	assert_eq(f.zone_points(z).size(), pts.size(), "deterministic")
	# дорога вырезает деревья
	var road := TerraRoad.new()
	var c := Curve3D.new()
	c.add_point(Vector3(-20, 0, 32))
	c.add_point(Vector3(90, 0, 32))
	road.curve = c
	add_child(road)
	await frames(2)
	f._gather_roads()
	var near_road := 0
	for q in f.zone_points(z):
		if q["species"] != "" and absf((q["f"] as Vector2).y - 32.0) < road.half_width() + 1.0:
			near_road += 1
	assert_eq(near_road, 0, "no trees on the road")
	road.queue_free()
	f.queue_free()
	f2.queue_free()


func test_zone_priority() -> void:
	var f := _forest({"min_dist": 4.0, "max_dist": 6.0})
	await frames(1)
	var hi := f.add_zone(TerraForest.default_zone(1))
	hi.data["min_dist"] = 8.0
	hi.data["max_dist"] = 10.0
	var lo: TerraPlantZone = f.zone_nodes()[0]
	lo.paint(0.0, 0.0, 40.0, true)
	hi.paint(30.0, 0.0, 25.0, true)
	assert_eq(f.zone_at(30.0, 0.0), 1, "lower in tree wins")
	assert_eq(f.zone_at(-20.0, 0.0), 0)
	var a := f.zone_points(lo)
	var b := f.zone_points(hi)
	var inside := 0
	var close := 0
	for q in a:
		if hi.covers((q["f"] as Vector2).x, (q["f"] as Vector2).y):
			inside += 1
		for o in b:
			if (q["f"] as Vector2).distance_to(o["f"]) < maxf(q["r"], o["r"]) - 1e-3:
				close += 1
	assert_eq(inside, 0, "no lower-zone trees inside upper zone")
	assert_eq(close, 0, "spacing kept across zones")
	f.move_child(hi, 0)
	await frames(1)
	assert_eq(f.zone_node_at(30.0, 0.0), lo, "reorder changes priority")
	f.queue_free()


func test_legacy_scene_migrates() -> void:
	var f := TerraForest.new()
	f.zones = [TerraForest.default_zone(0), TerraForest.default_zone(1)]
	var a := PackedByteArray()
	a.resize(TerraForest.CHUNK * TerraForest.CHUNK)
	a[0] = 1
	a[5] = 2
	f.set("paint", {"0,0": a})
	f.build_plants = false
	add_child(f)
	await frames(1)
	assert_eq(f.zone_nodes().size(), 2, "zones became nodes")
	assert_eq(f.zone_at(1.0, 1.0), 0)
	assert_eq(f.zone_at(11.0, 1.0), 1)
	f.queue_free()


func test_variants_ranges() -> void:
	var f := _forest({"age": [0.3, 0.5], "vitality": [0.6, 0.8], "dead": 0.0, "mutation": 0.0})
	await frames(1)
	for vi in 12:
		var v := f.variant_params(0, "pine", vi)
		assert_true(v["age"] >= 0.3 - 1e-6 and v["age"] <= 0.5 + 1e-6, "age in range")
		assert_true(v["vitality"] >= 0.6 - 1e-6 and v["vitality"] <= 0.8 + 1e-6, "vitality in range")
		assert_eq(v["mutation"], 0, "mutations off")
	var zs := f.zones.duplicate(true)
	zs[0]["dead"] = 1.0
	zs[0]["death"] = [0.0, 1.0, 0.0]
	zs[0]["mutation"] = 30.0
	f.zones = zs
	var burnt := 0
	var mut := 0
	for vi in 12:
		var v := f.variant_params(0, "pine", vi)
		assert_lt(v["vitality"], 0.16, "dead")
		if v["death"] == 1:
			burnt += 1
		if v["mutation"] > 0:
			mut += 1
	assert_eq(burnt, 12, "burnt by weights")
	assert_gt(mut, 6, "mutation multiplier")
	assert_eq(f.variant_params(0, "pine", 3), f.variant_params(0, "pine", 3), "deterministic variants")
	f.queue_free()


func test_build_trees_in_background() -> void:
	if not TerraPlantLab.available():
		skip("terracore not loaded")
		return
	var f := _forest({"species": [{"id": "apple", "p": 1.0}], "min_dist": 6.0, "max_dist": 8.0, "variants": 2,
		"age": [0.3, 0.4]})
	f.build_plants = true
	f.batched = false       # деревья-узлы (пачки — test_batched_trees)
	await frames(1)
	f.paint_circle(10.0, 10.0, 9.0, 0)
	var t0 := Time.get_ticks_msec()
	while not f.is_idle() and Time.get_ticks_msec() - t0 < 120000:
		await frames(5)
	assert_true(f.is_idle(), "built")
	var pl := f.plants()
	assert_gt(pl.size(), 2, "trees spawned (%d)" % pl.size())
	assert_lt(int(f.stats["variants_total"]), 3, "variants pooled")
	var p: TerraPlant = pl[0]
	assert_true(p.age >= 0.3 and p.age <= 0.41)
	assert_eq(p._lods.size(), 4, "LODs from shared cache (+ shadow mesh, tree_shadow_lod)")
	# зону сдвинули — деревья сразу едут с ней, после покоя — раскладка заново (те же деревья)
	var z: TerraPlantZone = f.zone_nodes()[0]
	var g0 := p.global_position
	z.position = Vector3(40.0, 0.0, 0.0)
	assert_true(p.global_position.is_equal_approx(g0 + Vector3(40.0, 0.0, 0.0)), "trees follow zone live")
	t0 = Time.get_ticks_msec()
	await frames(2)
	while not f.is_idle() and Time.get_ticks_msec() - t0 < 60000:
		await frames(5)
	assert_eq(f.plants().size(), pl.size(), "same tree count after move")
	f.queue_free()
	await frames(1)



## O5: деревья пачками — по MultiMesh на вариант × LOD в куске, деревьев столько же, едут с зоной.
func test_batched_trees() -> void:
	if not TerraPlantLab.available():
		skip("terracore not loaded")
		return
	var f := _forest({"species": [{"id": "apple", "p": 1.0}], "min_dist": 6.0, "max_dist": 8.0, "variants": 2,
		"age": [0.3, 0.4]})
	f.build_plants = true
	f.batched = true
	await frames(1)
	f.paint_circle(10.0, 10.0, 9.0, 0)
	var t0 := Time.get_ticks_msec()
	while not f.is_idle() and Time.get_ticks_msec() - t0 < 120000:
		await frames(5)
	assert_true(f.is_idle(), "built")
	assert_eq(f.plants().size(), 0, "no per-tree nodes")
	var mms := f.find_children("*", "MultiMeshInstance3D", true, false)
	var per_lod := [0, 0, 0]
	var by_lod := [0, 0, 0]
	for m in mms:
		var lod := int(m.get_meta(&"lod", 0))
		if lod < 0:
			continue      # тень — отдельно (test_batched_shadows)
		per_lod[lod] += (m as MultiMeshInstance3D).multimesh.instance_count
		by_lod[lod] += 1
	assert_gt(per_lod[0], 2, "trees in batches (%d)" % per_lod[0])
	assert_eq(per_lod[0], per_lod[2], "every tree has all LODs")
	assert_eq(per_lod[1], per_lod[2], "every tree has all LODs (1)")
	assert_eq(int(f.stats["trees"]), per_lod[0], "stats count batched trees")
	assert_lt(by_lod[2], 3, "LOD 2: one batch per variant, not per tree (%d)" % by_lod[2])
	assert_lt(by_lod[0], per_lod[0], "LOD 0: by 16 m cells, not per tree (%d)" % by_lod[0])
	var mi: MultiMeshInstance3D = mms[0]
	assert_gt(mi.visibility_range_end, 0.0, "LOD ranges set")
	# зону сдвинули — пачки едут с ней
	var z: TerraPlantZone = f.zone_nodes()[0]
	var g0 := mi.global_position
	z.position = Vector3(40.0, 0.0, 0.0)
	assert_true(mi.global_position.is_equal_approx(g0 + Vector3(40.0, 0.0, 0.0)), "batches follow zone live")
	f.queue_free()
	await frames(1)


## O5: тень деревьев — одной сеткой (tree_shadow_lod) на всех дальностях; −1 — каждый LOD свою (как было).
func test_tree_shadow_lod() -> void:
	if not TerraPlantLab.available():
		skip("terracore not loaded")
		return
	var f := _forest({"species": [{"id": "apple", "p": 1.0}], "min_dist": 6.0, "max_dist": 8.0, "variants": 1,
		"age": [0.3, 0.4]})
	f.build_plants = true
	f.batched = false
	await frames(1)
	f.paint_circle(10.0, 10.0, 6.0, 0)
	var t0 := Time.get_ticks_msec()
	while not f.is_idle() and Time.get_ticks_msec() - t0 < 120000:
		await frames(5)
	assert_gt(f.plants().size(), 0, "trees built")
	var pl: TerraPlant = f.plants()[0]
	assert_eq(pl.shadow_lod, 1, "default from forest")
	var shadow_only := 0
	var casting := 0
	var sm: MeshInstance3D = null
	for c in pl.get_children(true):
		if c is MeshInstance3D and c.has_meta(&"terra_plant_lod"):
			var cs := (c as MeshInstance3D).cast_shadow
			if cs == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
				shadow_only += 1
				sm = c
			elif cs != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
				casting += 1
	assert_eq(shadow_only, 1, "one shadow mesh")
	assert_eq(casting, 0, "visible LODs cast no shadow")
	assert_eq(sm.visibility_range_begin, 0.0, "shadow from 0 m")
	var ld := TerraPlant.lod_distances(pl.height(), TerraPlant.view_k(pl), pl.lod_pixels, pl.lod_scale)
	assert_gt(sm.visibility_range_end, ld.y, "shadow to the last LOD")
	assert_eq(sm.get_instance_shader_parameter(&"plant_state"), pl.get_node(^"LOD0").get_instance_shader_parameter(&"plant_state"),
		"shadow mesh gets instance state (wind, growth)")
	f.tree_shadow_lod = -1
	await frames(3)
	shadow_only = 0
	casting = 0
	for c in pl.get_children(true):
		if c is MeshInstance3D and c.has_meta(&"terra_plant_lod"):
			var cs := (c as MeshInstance3D).cast_shadow
			shadow_only += int(cs == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
			casting += int(cs == GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
	assert_eq(shadow_only, 0, "−1: no shadow mesh")
	assert_eq(casting, 3, "−1: every LOD casts")
	f.queue_free()
	await frames(1)


## FL5: трава ковром — зона «Ковёр» деревьями-узлами не строится, TerraGrass ставит клетки вокруг точки, дальние
## клетки реже; ушли — клетки убираются.
func test_grass_carpet() -> void:
	if not TerraPlantLab.available():
		skip("terracore not loaded")
		return
	var f := _forest({"species": [{"id": "grass_meadow", "p": 1.0}], "min_dist": 0.5, "max_dist": 1.0, "carpet": true,
		"variants": 2, "age": [0.8, 1.0]})
	f.build_plants = true
	await frames(1)
	f.paint_circle(0.0, 0.0, 30.0, 0)
	var t0 := Time.get_ticks_msec()
	while not f.is_idle() and Time.get_ticks_msec() - t0 < 30000:
		await frames(5)
	assert_eq(f.plants().size(), 0, "carpet zone: no tree nodes")
	var g: TerraGrass = f.grass
	assert_not_null(g, "grass node")
	var zs := g.carpet_zones()
	assert_eq(zs.size(), 1, "carpet zone found")
	var tb := Time.get_ticks_usec()
	g.update_around(Vector3(0, 0, 0), zs, 0)
	var ms := (Time.get_ticks_usec() - tb) / 1000.0
	assert_gt(g.instances, 1000, "grass placed (%d)" % g.instances)
	assert_gt(g._cells.size(), 20, "cells around")
	print("grass: %d plants, %d cells, %.0f ms" % [g.instances, g._cells.size(), ms])
	# густота: ближняя клетка — плотнее дальней
	var near_c := 0
	var far_c := 0
	for k in g._cells:
		var c: Dictionary = g._cells[k]
		if int(c["band"]) == 0:
			near_c = maxi(near_c, int(c["count"]))
		elif int(c["band"]) == 2:
			far_c = maxi(far_c, int(c["count"]))
	assert_gt(near_c, far_c, "far cells sparser (%d vs %d)" % [near_c, far_c])
	# время года и ветер леса — у травы тоже
	f.season = 0.31
	var mi: MultiMeshInstance3D = null
	for k in g._cells:
		var n: Node = g._cells[k]["node"]
		if n.get_child_count() > 0:
			mi = n.get_child(0)
			break
	assert_not_null(mi, "grass multimesh")
	assert_near(float(TerraPlant.get_instance_state(mi, "season")), 0.31, 1e-4, "forest season → grass")
	# ушли далеко — клетки убраны
	g.update_around(Vector3(500, 0, 500), zs, 0)
	assert_eq(g.instances, 0, "moved away — nothing left")
	f.queue_free()
	await frames(1)


## VP4: трава на GPU — без RenderingDevice (тесты без окна) клетки ЦП, и при «GPU» тоже (как раньше); сама трава на
## GPU проверяется под xvfb: test/grass_gpu_check.gd.
func test_grass_gpu_fallback() -> void:
	if not TerraPlantLab.available():
		skip("terracore not loaded")
		return
	if RenderingServer.get_rendering_device() != null:
		skip("есть RenderingDevice — трава на GPU: test/grass_gpu_check.gd под xvfb")
		return
	var f := _forest({"species": [{"id": "grass_meadow", "p": 1.0}], "min_dist": 0.6, "max_dist": 1.2, "carpet": true,
		"variants": 1, "age": [0.8, 1.0]})
	var cam := Camera3D.new()
	add_child(cam)
	cam.make_current()
	await frames(1)
	f.paint_circle(0.0, 0.0, 12.0, 0)
	var g: TerraGrass = f.grass
	g.mode = 2
	g.radius = 10.0
	g.near = 4.0
	g.mid = 7.0
	g.cells_per_frame = 50
	await frames(4)
	assert_false(g.gpu_active(), "no RenderingDevice — CPU cells")
	assert_gt(g.cells_built, 0, "cells built on the CPU")
	assert_gt(g.instances, 50, "grass placed (%d)" % g.instances)
	assert_true(g._groups.is_empty(), "no GPU groups")
	cam.queue_free()
	f.queue_free()
	await frames(1)


## VP4.1: тень травы на GPU — сетка группы «только тень» (только листва: стебли и метёлки тоньше текселя каскада) и
## ожидаемое число растений тени (круг shadow_dist с разбросом границы, доля shadow_density). Сама тень —
## test/grass_gpu_check.gd.
func test_grass_shadow_mesh() -> void:
	if not TerraPlantLab.available():
		skip("terracore not loaded")
		return
	var f := _forest({"species": [{"id": "grass_meadow", "p": 1.0}], "min_dist": 0.5, "max_dist": 1.0, "carpet": true,
		"variants": 1, "age": [0.8, 1.0]})
	await frames(1)
	var g: TerraGrass = f.grass
	var z: TerraPlantZone = f.zone_nodes()[0]
	for lod in 3:
		var m := g._mesh("grass_meadow", z, 0, lod)
		var s := g._shadow_mesh("grass_meadow", z, 0, lod)
		assert_eq(s.get_surface_count(), 1, "LOD %d: shadow mesh — leaves only" % lod)
		var mat := s.surface_get_material(0) as ShaderMaterial
		assert_true(mat != null and mat.shader.resource_path.ends_with("terra_plant_leaf.gdshader"), "LOD %d: leaf material" % lod)
		assert_lt(s.get_surface_count(), m.get_surface_count(), "LOD %d: fewer surfaces than the full mesh" % lod)
		assert_eq(s.surface_get_format(0), m.surface_get_format(_leaf_surface(m)), "LOD %d: same vertex format" % lod)
	g.shadow_dist = 14.0
	g.shadow_density = 1.0
	# граница с разбросом ±40 % (как у LOD 0): ∫ доля(d) · 2πd, доля линейна от 0.6 до 1.4 sd — ровно
	# π · sd² · (1 + 0.4² / 3) (≈ 649 м² при sd 14 — полоса LOD 0, как у прежней тени)
	var e := g._shadow_e()
	assert_near(e, PI * 14.0 * 14.0 * (1.0 + 0.16 / 3.0), 3.0, "shadow plants — the LOD 0 band (%.0f m²)" % e)
	g.shadow_density = 0.5
	assert_near(g._shadow_e(), 0.5 * e, 1.0, "shadow density ½ — half as many")
	f.queue_free()
	await frames(1)


func _leaf_surface(m: Mesh) -> int:
	for i in m.get_surface_count():
		var mat := m.surface_get_material(i) as ShaderMaterial
		if mat != null and mat.shader.resource_path.ends_with("terra_plant_leaf.gdshader"):
			return i
	return 0


## FL9: место обитания у воды — суша, берег, под водой, на воде; воды нет — везде.
func test_habitat_water() -> void:
	var W := 10.0
	assert_eq(TerraForest.habitat_place("land", 11.0, W).x, 11.0, "land above water")
	assert_true(is_nan(TerraForest.habitat_place("land", 9.0, W).x), "no grass under water")
	assert_eq(TerraForest.habitat_place("shore", 9.5, W).x, 9.5, "reed in shallow water")
	assert_true(is_nan(TerraForest.habitat_place("shore", 8.0, W).x), "reed not in deep water")
	assert_true(is_nan(TerraForest.habitat_place("shore", 11.0, W).x), "reed not far from water")
	var sub := TerraForest.habitat_place("submerged", 8.0, W)
	assert_eq(sub.x, 8.0, "water weed on the bottom")
	assert_near(sub.y, 1.9, 1e-4, "… not higher than the surface")
	assert_true(is_nan(TerraForest.habitat_place("submerged", 10.5, W).x), "water weed not on land")
	assert_near(TerraForest.habitat_place("float", 8.5, W).x, W, 0.02, "lily floats on the surface")
	assert_true(is_nan(TerraForest.habitat_place("float", 5.0, W).x), "lily not in deep water")
	assert_eq(TerraForest.habitat_place("float", 3.0, -100000.0).x, 3.0, "no water — anywhere")
	assert_eq(TerraForest.habitat("water_lily"), "float")
	assert_eq(TerraForest.habitat("oak"), "land")


## F4: дерево леса с правками скелета (TerraPlantZone.tree_edits) — отдельным узлом со своими правками, не в пачке;
## правки — сразу на живом дереве; убрать — снова пачкой.
func test_tree_edits_override() -> void:
	if not TerraPlantLab.available():
		skip("terracore not loaded")
		return
	var f := _forest({"species": [{"id": "apple", "p": 1.0}], "min_dist": 6.0, "max_dist": 8.0, "variants": 2,
		"age": [0.3, 0.4]})
	f.build_plants = true
	f.batched = true
	await frames(1)
	f.paint_circle(10.0, 10.0, 9.0, 0)
	var t0 := Time.get_ticks_msec()
	while not f.is_idle() and Time.get_ticks_msec() - t0 < 120000:
		await frames(5)
	var n_batch := int(f.stats["trees"])
	var z: TerraPlantZone = f.zone_nodes()[0]
	var r := f.tree_near(f.to_global(Vector3(10.0, 0.0, 10.0)), 10.0)
	assert_false(r.is_empty(), "tree near the point")
	f.set_tree_edits(z, r["key"], [])
	var pl := f.tree_node(z, r["key"])
	assert_not_null(pl, "edited tree is its own node")
	await frames(3)
	var sk := pl.skeleton()
	assert_gt(sk.size(), 3, "skeleton of the tree")
	var trunk: Dictionary = sk[0]
	var c: PackedFloat32Array = trunk["ctrl"]
	var tip := Vector3(c[c.size() - 4], c[c.size() - 3], c[c.size() - 2])
	f.set_tree_edits(z, r["key"], [{"key": int(trunk["key"]), "t": 1.0, "kind": 0, "d": Vector3(0.8, 0, 0)}])
	assert_eq(f.tree_node(z, r["key"]), pl, "same node, edits applied live")
	assert_eq(pl.bend_edits.size(), 1, "edits on the node")
	await frames(3)
	var c2: PackedFloat32Array = pl.skeleton()[0]["ctrl"]
	var tip2 := Vector3(c2[c2.size() - 4], c2[c2.size() - 3], c2[c2.size() - 2])
	assert_near(tip.distance_to(tip2), 0.8, 0.01, "trunk tip moved")
	f.set_tree_edits(z, r["key"], null)
	assert_null(f.tree_node(z, r["key"]), "back into the batch")
	assert_false(z.tree_edits.has(r["key"]), "override removed")
	f.queue_free()
	await frames(1)


## VP1: пачки — видимые LOD тень не отбрасывают, тень — MultiMesh «только тень» на кусок (сетка tree_shadow_lod, листья
## крупнее), до дальности теней солнца; −1 — каждый LOD свою тень (как было). Дальности LOD — по размеру на экране:
## клетка LOD 0 — не дальше своей дальности + полклетки. Сводка по LOD и в кадре — view_stats.
func test_batched_shadows_and_ranges() -> void:
	if not TerraPlantLab.available():
		skip("terracore not loaded")
		return
	var sun := DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 150.0
	add_child(sun)
	var f := _forest({"species": [{"id": "apple", "p": 1.0}], "min_dist": 6.0, "max_dist": 8.0, "variants": 1,
		"age": [0.3, 0.4]})
	f.build_plants = true
	f.batched = true
	f.tree_shadow_lod = 2
	await frames(1)
	f.paint_circle(10.0, 10.0, 12.0, 0)
	var t0 := Time.get_ticks_msec()
	while not f.is_idle() and Time.get_ticks_msec() - t0 < 120000:
		await frames(5)
	var shadows := []
	var casting := 0
	var n0 := 0
	for m in f.batch_instances():
		var mi: MultiMeshInstance3D = m
		if int(mi.get_meta(&"lod")) < 0:
			shadows.append(mi)
		else:
			casting += int(mi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
			if int(mi.get_meta(&"lod")) == 0:
				n0 += mi.multimesh.instance_count
				var ld := TerraPlant.lod_distances(float(mi.get_meta(&"H")), f._vk, f.lod_pixels, f.lod_scale)
				assert_lt(mi.visibility_range_end, ld.x + TerraForest.BATCH_CELL[0] * 0.75 + 1.5, "LOD 0 cell: no far LOD 0")
				assert_eq(mi.visibility_range_fade_mode, GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF, "dithered fade")
	assert_eq(casting, 0, "visible LODs cast no shadow")
	assert_gt(shadows.size(), 0, "shadow-only batches")
	var ns := 0
	for sm in shadows:
		ns += (sm as MultiMeshInstance3D).multimesh.instance_count
		assert_eq((sm as MultiMeshInstance3D).cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY, "shadow only")
		assert_eq((sm as MultiMeshInstance3D).multimesh.mesh, TerraPlant._mesh_cache.values().filter(
			func(c): return c["mesh"] == (sm as MultiMeshInstance3D).multimesh.mesh).front()["mesh"], "cached mesh")
		assert_lt((sm as MultiMeshInstance3D).visibility_range_end, 150.0 + TerraForest.CHUNK_M, "within the sun's shadow range")
		assert_near(float((sm as MultiMeshInstance3D).get_instance_shader_parameter(&"leaf_scale")),
			TerraPlant.SHADOW_LEAF_SCALE[2], 1e-5, "canopy shadow keeps density")
	assert_eq(ns, n0, "every tree casts once")
	# каждый LOD свою тень — без пачек тени
	f.tree_shadow_lod = -1
	await frames(2)
	var s2 := 0
	var c2 := 0
	for m in f.batch_instances():
		s2 += int(int(m.get_meta(&"lod")) < 0)
		c2 += int((m as MultiMeshInstance3D).cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
	assert_eq(s2, 0, "−1: no shadow batches")
	assert_gt(c2, 0, "−1: LODs cast")
	# сводка: камера у края — деревья по LOD, в кадре
	var cam := Camera3D.new()
	add_child(cam)
	cam.global_position = Vector3(10.0, 2.0, 40.0)
	cam.look_at(Vector3(10.0, 2.0, 10.0))
	cam.make_current()
	var vs := f.view_stats(cam)
	var l: Array = vs["lod"]
	assert_eq(l[0] + l[1] + l[2] + int(vs["far"]), int(f.stats["trees"]), "every tree in a LOD band")
	assert_gt(int(vs["in_view"]), 0, "trees in view")
	assert_gt(int(vs["tris_view"]), 0, "triangles in view")
	cam.global_position = Vector3(10.0, 2.0, 5000.0)
	vs = f.view_stats(cam)
	assert_eq(int(vs["far"]), int(f.stats["trees"]), "all beyond LOD 2 from 5 km")
	cam.queue_free()
	sun.queue_free()
	f.queue_free()
	await frames(1)


## VP2v: дальние деревья пачек вокселями (voxel_far) — MultiMesh на кусок × вариант × уровень (материал с текстурой
## данных, рамка по клеткам дерева, тень — сами воксели), полосы дальностей стыкуются (LOD 2 → первый уровень →
## следующие → конец леса), тень сетки LOD 2 — до вокселей, сводка видит деревья вокселями; выкл. — как было.
func test_batched_voxel_far() -> void:
	if not TerraPlantLab.available() or not TerraPlantVoxels.available():
		skip("terracore without plant_voxelize")
		return
	var sun := DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 3000.0
	add_child(sun)
	var f := _forest({"species": [{"id": "apple", "p": 1.0}], "min_dist": 6.0, "max_dist": 8.0, "variants": 1,
		"age": [0.3, 0.4]})
	f.build_plants = true
	f.batched = true
	f.tree_shadow_lod = 2
	f.voxel_far = true
	await frames(1)
	f.paint_circle(10.0, 10.0, 12.0, 0)
	var t0 := Time.get_ticks_msec()
	while not f.is_idle() and Time.get_ticks_msec() - t0 < 120000:
		await frames(5)
	assert_true(f.is_idle(), "built (with voxels)")
	# по кускам: пачки LOD 2, тени и уровней вокселей
	var chunks := {}
	for m in f.batch_instances():
		var node: Node = (m as Node).get_parent()
		if not chunks.has(node):
			chunks[node] = {"vox": {}, "l2": null, "shadow": null}
		var lod := int(m.get_meta(&"lod"))
		if lod >= 3:
			chunks[node]["vox"][int(m.get_meta(&"vox_level"))] = m
		elif lod == 2:
			chunks[node]["l2"] = m
		elif lod < 0:
			chunks[node]["shadow"] = m
	assert_gt(chunks.size(), 0, "chunks")
	var ntrees := 0
	var vb := 0.0
	var half := 0.0
	var ld := Vector3.ZERO
	var l2m: MultiMeshInstance3D = null
	var first: MultiMeshInstance3D = null
	for node in chunks:
		var ch: Dictionary = chunks[node]
		l2m = ch["l2"]
		assert_not_null(l2m, "LOD 2 batch in chunk")
		var levels: Dictionary = ch["vox"]
		assert_gt(levels.size(), 0, "voxel batches in chunk")
		var n2: int = l2m.multimesh.instance_count
		ntrees += n2
		for li in levels:
			var mi: MultiMeshInstance3D = levels[li]
			assert_eq(mi.multimesh.instance_count, n2, "every tree in each voxel level")
			assert_eq(mi.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_ON, "voxels cast their own shadow")
			assert_true(mi.material_override is ShaderMaterial and (mi.material_override as ShaderMaterial).get_shader_parameter("vox_data") != null,
				"voxel material with data texture")
			assert_true(mi.custom_aabb.has_volume(), "batch box from the voxel grid")
			assert_true(mi.multimesh.mesh.get_meta(&"quads", 0) >= int((mi.material_override as ShaderMaterial).get_shader_parameter("vox_count")), "quads cover voxels")
		var keys := levels.keys()
		keys.sort()
		first = levels[keys[0]]
		var H: float = first.get_meta(&"H")
		ld = TerraPlant.lod_distances(H, f._vk, f.lod_pixels, f.lod_scale)
		assert_true(bool(first.get_meta(&"vox_first")) and bool(levels[keys[-1]].get_meta(&"vox_last")), "first and last level marked")
		# уровни дальше конца леса не рисуются (visible = false)
		var vis := keys.filter(func(k): return (levels[k] as MultiMeshInstance3D).visible)
		for k in keys:
			if not k in vis:
				assert_gt(float(levels[k].get_meta(&"vox_cell")) * f._vk / (2.0 * f.voxel_px), ld.z - 0.01, "hidden level starts beyond the forest end")
		keys = vis
		var last: MultiMeshInstance3D = levels[keys[-1]]
		half = first.get_meta(&"half")
		assert_near(float(l2m.get_meta(&"half")), half, 1e-4, "same batch extent")
		# стыки полос: LOD 2 кончается там, где начинаются воксели; уровни — друг за другом; последний — до конца леса
		vb = l2m.visibility_range_end - half
		assert_between(vb, ld.y - 0.01, ld.z + 0.01, "voxels start between LOD 1 end and forest end")
		assert_near(first.visibility_range_begin + half, vb, 0.01, "LOD 2 → voxels")
		for i in range(1, keys.size()):
			var a: MultiMeshInstance3D = levels[keys[i - 1]]
			var b: MultiMeshInstance3D = levels[keys[i]]
			if b.visibility_range_begin > 0.0:
				assert_near(a.visibility_range_end - half, b.visibility_range_begin + half, 0.01, "levels contiguous %d → %d" % [keys[i - 1], keys[i]])
			assert_near(float(b.get_meta(&"vox_cell")) / float(a.get_meta(&"vox_cell")), 2.0, 0.01, "next level — cell ×2")
		assert_near(last.visibility_range_end - half, ld.z, 0.01, "last level to the forest end")
		assert_eq(first.visibility_range_fade_mode, GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF, "dithered fade")
		# уровень: четырёхугольников не больше треугольников LOD 2
		var q := int((first.material_override as ShaderMaterial).get_shader_parameter("vox_count"))
		assert_lt(q, int(l2m.get_meta(&"tris")) * f.voxel_tri_k + 1, "first level: quads ≤ LOD 2 triangles")
		var shadow: MultiMeshInstance3D = ch["shadow"]
		assert_not_null(shadow, "shadow batch")
		assert_lt(shadow.visibility_range_end, vb + half + 0.01, "LOD 2 shadow only up to the voxels")
	# сводка: издали — вокселями
	var cam := Camera3D.new()
	add_child(cam)
	cam.global_position = Vector3(10.0, 2.0, 10.0 + (vb + ld.z) * 0.5)
	cam.look_at(Vector3(10.0, 2.0, 10.0))
	cam.make_current()
	var vs := f.view_stats(cam)
	assert_eq(int(vs["vox"]), ntrees, "trees in the voxel band (%s)" % str(vs))
	assert_gt(int(vs["tris_view"]), 0, "voxel triangles counted")
	assert_lt(int(vs["tris_view"]), ntrees * int(l2m.get_meta(&"tris")), "cheaper than LOD 2")
	# воксель на экране крупнее — воксели начинаются раньше (ближе), полосы стыкуются
	f.voxel_px = 3.0
	await frames(1)
	assert_near(l2m.visibility_range_end - float(l2m.get_meta(&"half")), first.visibility_range_begin + half, 0.01, "voxel_px: still contiguous")
	# выкл. — без вокселей, LOD 2 до конца леса
	f.voxel_far = false
	await frames(2)
	var nv := 0
	for m in f.batch_instances():
		nv += int(int(m.get_meta(&"lod")) >= 3)
		if int(m.get_meta(&"lod")) == 2:
			var ldm := TerraPlant.lod_distances(float(m.get_meta(&"H")), f._vk, f.lod_pixels, f.lod_scale)
			assert_near((m as MultiMeshInstance3D).visibility_range_end - float(m.get_meta(&"half")), ldm.z, 0.01, "off: LOD 2 to the forest end")
	assert_eq(nv, 0, "off: no voxel batches")
	cam.queue_free()
	sun.queue_free()
	f.queue_free()
	await frames(1)
