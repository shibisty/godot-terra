extends "res://tests/terra/framework/test_case.gd"
## Растения и камни (addons/terra_flora): породы, проекты материалов, состояния, генератор, узлы, связь с погодой.


func _no_core() -> bool:
	if TerraFloraLab.available():
		return false
	skip("TerraFlora is not in the native library")
	return true


func test_every_species_names_a_material_that_exists() -> void:
	for id: String in TerraFloraLab.presets():
		var sp := TerraFloraLab.spec(id)
		for part: String in ["bark", "foliage"]:
			var d: Dictionary = sp.get(part, {})
			if d.has("material"):
				assert_true(TerraFloraProjects.packs().has(d["material"]), "%s: %s material %s" % [id, part, d["material"]])
		assert_true(_rock(sp) or (sp.get("bark", {}) as Dictionary).has("material"), "%s has a bark material" % id)
	for id: String in TerraStoneLab.presets():
		assert_true(TerraFloraProjects.packs().has(TerraStoneLab.spec(id).get("material")), "%s: stone material" % id)


func test_materials_carry_the_states_plants_use() -> void:
	var want := {
		"Furrowed bark": [&"old", &"young", &"dead", &"burnt", &"moss", &"wet", &"ice", &"snow"],
		"Birch bark": [&"old", &"young", &"dead", &"burnt", &"moss", &"wet", &"ice", &"snow"],
		"Smooth bark": [&"old", &"young", &"dead", &"burnt", &"moss", &"wet", &"ice", &"snow"],
		"Grass blade": [&"young", &"autumn", &"dead", &"wet", &"ice", &"snow"],
		"Leaf": [&"young", &"autumn", &"dead", &"wet", &"ice", &"snow"],
		"Granite": [&"chip", &"oxide", &"moss", &"wet", &"ice", &"snow"],
		"Lava rock": [&"chip", &"oxide", &"moss", &"wet", &"ice", &"snow"],
	}
	for n: String in want:
		var c := TerraFloraProjects.collect(n)
		assert_true(not c.is_empty(), "%s is found" % n)
		if c.is_empty():
			continue
		var r := TerraFloraBake.compile(c["graphs"][c["name"]], c["graphs"])
		assert_true(not r.is_empty(), "%s compiles" % n)
		for role: StringName in want[n]:
			assert_true((r.get("ids", {}) as Dictionary).has(role), "%s has the state %s" % [n, role])


func test_state_names_are_understood_in_any_language() -> void:
	for e: Array in [["Snow on bark", &"snow"], ["Снег на коре", &"snow"], ["Осенний лист", &"autumn"], ["Autumn leaf", &"autumn"],
			["Мох на камне", &"moss"], ["Burnt bark", &"burnt"], ["Старая кора", &"old"], ["Просто слой", &""]]:
		assert_eq(TerraFloraRoles.of(e[0]), e[1], e[0])


func test_staged_project_is_keyed_by_content() -> void:
	var a := TerraFloraProjects.stage("Leaf")
	assert_true(a != "" and FileAccess.file_exists(a), "the project is staged with its states")
	assert_eq(TerraFloraProjects.stage("Leaf"), a, "same content, same place")
	assert_true(TerraFloraProjects.stage("Granite").get_base_dir() != a.get_base_dir(), "another project — another folder")
	assert_eq(TerraFloraProjects.stage("no such material"), "", "unknown project")


func test_tree_grows_with_age_and_is_repeatable() -> void:
	if _no_core():
		return
	var sp := TerraFloraLab.spec("birch_open")
	var young := TerraFloraLab.generate_raw(sp, 0.25, 1.0, 7, 2)
	var old := TerraFloraLab.generate_raw(sp, 0.9, 1.0, 7, 2)
	assert_true(float(old["stats"]["height"]) > float(young["stats"]["height"]) * 1.5, "older is taller")
	var again := TerraFloraLab.generate_raw(sp, 0.9, 1.0, 7, 2)
	assert_eq(again["bark"]["pos"], old["bark"]["pos"], "the same seed grows the same tree")
	var dry := TerraFloraLab.generate_raw(sp, 0.9, 0.0, 7, 2, {"death": 0})
	assert_true(int(dry["stats"]["leaves"]) < int(old["stats"]["leaves"]) / 4, "a dead tree has lost its leaves")


func test_tree_node_builds_three_levels_and_trunk_collision() -> void:
	if _no_core():
		return
	var t := TerraTree.new()
	t.species = "apple"
	Engine.get_main_loop().root.add_child(t)
	t.build_now()
	var tris: PackedInt32Array = t.stats.get("tris", PackedInt32Array())
	assert_eq(tris.size(), 3, "three levels of detail")
	if tris.size() == 3:
		assert_true(tris[0] > tris[1] and tris[1] > tris[2] and tris[2] > 0, "each level is lighter: %s" % tris)
	assert_true(t.capsules().size() > 0, "the trunk can be bumped into")
	var twin := TerraTree.new()
	twin.species = "apple"
	Engine.get_main_loop().root.add_child(twin)
	twin.build_now()
	assert_true(twin._built == t._built, "equal trees share their meshes")
	twin.free()
	t.free()


func test_stone_stands_on_the_ground() -> void:
	if _no_core():
		return
	var s := TerraStone.new()
	s.species = "scoria"
	s.size = 0.3
	s.sink = 0.0
	Engine.get_main_loop().root.add_child(s)
	s.build_now()
	assert_true(s.height() > 0.2, "the stone has a size")
	assert_near(s._lods[0].position.y + float(s.stats["bottom"]), 0.0, 1e-4, "its lowest point is on the ground")
	s.free()


func test_weather_reaches_the_plants() -> void:
	var tree: SceneTree = Engine.get_main_loop()
	var hub := TerraFloraHub.shared()
	hub.manual = {"season": 0.05, "wind": Vector2(0.0, 12.5), "snow": 0.7}
	var v := hub.gather(tree)
	hub.manual = {}
	assert_near(v[&"season"], 0.05, 1e-6, "season")
	assert_true(v[&"terra_wx_on"], "weather is on")
	assert_near((v[&"terra_wx"] as PackedVector4Array)[0].w, 0.7, 1e-6, "snow in the first belt")
	assert_near((v[&"flora_wind"] as Vector4).z, 0.5, 1e-6, "half a storm")
	assert_near(TerraFloraHub.season_of(1), 0.0, 1e-6, "January the first")


func test_tint_brings_the_material_to_the_colour_of_the_species() -> void:
	var m := TerraFloraMap.new()
	m.mean = Color(0.2, 0.1, 0.05)
	var t := m.tint_to(Color(0.2, 0.1, 0.05).linear_to_srgb())
	assert_near(t.r, 1.0, 0.01, "same colour — no tint")
	assert_near(m.tint_to(Color(0.4, 0.1, 0.05).linear_to_srgb()).r, 2.0, 0.02, "twice as red")


func test_detail_levels_hand_over_without_gaps() -> void:
	var mis: Array[MeshInstance3D] = [MeshInstance3D.new(), MeshInstance3D.new(), MeshInstance3D.new()]
	var H := 20.0
	TerraTree.spread(mis, H, 700.0, TerraTree.LOD_PIXELS)
	var r: Array[Vector4] = []
	for mi in mis:
		r.append(mi.get_instance_shader_parameter(&"lod_range"))
	assert_near(r[0].y, 700.0 * H / TerraTree.LOD_PIXELS.x, 1e-3, "the first border is set by the size on the screen")
	for i in 2:
		assert_near(r[i].y, r[i + 1].x, 1e-4, "level %d ends where the next one begins" % i)
		assert_near(r[i].w, r[i + 1].z, 1e-4, "both share the same blending band")
		assert_true(mis[i].visibility_range_end >= r[i].y + r[i].w + H * 0.5, "the engine does not cut level %d inside the band" % i)
		assert_true(mis[i + 1].visibility_range_begin <= r[i + 1].x - r[i + 1].z - H * 0.5, "nor level %d" % (i + 1))
	TerraTree.spread(mis, H, 700.0, TerraTree.LOD_PIXELS, 1)
	assert_true(mis[1].visible and not mis[0].visible and not mis[2].visible, "a forced level is alone")
	assert_eq(mis[1].get_instance_shader_parameter(&"lod_range"), Vector4.ZERO, "and always visible")
	for mi in mis:
		mi.free()


func test_larch_has_winter_twigs() -> void:
	if _no_core():
		return
	var img := TerraFloraLab._leaf_atlas_image(TerraFloraLab._leaf_atlas_fo(TerraFloraLab.spec("larch"), 1.0, true), 64, true)
	var on := 0
	var d := img.get_data()
	for i in range(3, d.size(), 4):
		on += int(d[i] > 127)
	assert_true(on > 0 and on < d.size() / 8, "thin twigs, not a plate: %d" % on)


func test_herbs_and_trees_are_listed_apart() -> void:
	var herbs := TerraFloraLab.names(true)
	var trees := TerraFloraLab.names(false)
	assert_true("grass_meadow" in herbs and "bracken" in herbs, "herbs")
	assert_true("hazel" in trees and "oak" in trees and not "daisy" in trees, "trees and shrubs")
	var rocks := TerraFloraLab.presets().keys().filter(func(id: String) -> bool: return _rock(TerraFloraLab.spec(id)))
	assert_eq(herbs.size() + trees.size() + rocks.size(), TerraFloraLab.presets().size(), "every species is in one of the lists")


## Валуны и мелкие камни леса: форма — у TerraStone.
func _rock(sp: Dictionary) -> bool:
	return str((sp.get("debris", {}) as Dictionary).get("type", "")) == "rock"


func test_every_herb_and_shrub_grows() -> void:
	if _no_core():
		return
	for id: String in TerraFloraLab.presets():
		var sp := TerraFloraLab.spec(id)
		if str(sp.get("form", "tree")) in ["tree", "debris"] or _rock(sp):
			continue
		var raw := TerraFloraLab.generate_raw(sp, 0.9, 1.0, 3, 2)
		assert_true(int((raw.get("leaves", {}) as Dictionary).get("verts", 0)) > 0, "%s has leaves" % id)
		assert_between(float(raw["stats"]["height"]), 0.005, 7.0, "%s: height" % id)
		if str((sp.get("flowers", {}) as Dictionary).get("type", "none")) != "none":
			assert_true(int((raw.get("flowers", {}) as Dictionary).get("verts", 0)) > 0, "%s blooms" % id)


func test_herbs_cover_their_patch() -> void:
	if _no_core():
		return
	var h := TerraHerbs.new()
	h.species = "clover"
	h.size = Vector2(8.0, 4.0)
	h.density = 5.0
	Engine.get_main_loop().root.add_child(h)
	h.build_now()
	assert_false(h.building(), "the patch is ready")
	var n := int(h.stats.get("plants", 0))
	assert_between(float(n), 60.0, 160.0, "an ellipse of 25 m² at five a metre: %d" % n)
	var tris: PackedInt32Array = h.stats["tris"]
	assert_true(tris[0] > tris[1] and tris[1] > tris[2] and tris[2] > 0, "each level is lighter: %s" % tris)
	var drawn := {-1: 0, 0: 0, 1: 0, 2: 0}
	var ends := {}
	for c: Array in h._cells:
		drawn[c[1]] += (c[0] as MultiMeshInstance3D).multimesh.instance_count
		if c[1] >= 0:
			ends[c[1]] = ((c[0] as MultiMeshInstance3D).multimesh.mesh.surface_get_material(0) as ShaderMaterial).get_shader_parameter(&"lod_range")
		assert_eq((c[0] as GeometryInstance3D).cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY, c[1] == -1, "only the light mesh casts a shadow")
	assert_eq(drawn, {-1: n, 0: n, 1: n, 2: n}, "every plant is drawn once per level")
	assert_true(is_equal_approx(ends[0].y, ends[1].x) and is_equal_approx(ends[1].y, ends[2].x), "levels meet")
	for t in h.places():
		assert_true(absf(t.origin.x) <= 4.0 and absf(t.origin.z) <= 2.0, "inside the patch")
	assert_eq(h.places().size(), n, "the same seed — the same places")
	h.size = Vector2.ZERO
	h.build_now()
	assert_eq(int(h.stats["plants"]), 1, "no patch — a single plant")
	h.free()


func test_lying_snow_reaches_the_grass() -> void:
	var hub := TerraFloraHub.shared()
	hub.manual = {"snow": 0.6}
	var v := hub.gather(Engine.get_main_loop())
	hub.manual = {}
	assert_near((v[&"flora_snow"] as PackedFloat32Array)[2], 0.6, 1e-6, "grass bends under the same snow")


class Slope:
	extends Node3D
	var wetness := 0.0
	var dry := 0.0
	var ice := 0.0
	var snow := 0.0
	var steep := 0.2

	func height_local(x: float, _z: float, _finest := 0, _coarsest := -1, _load := false) -> float:
		return 5.0 + x * steep


func test_herbs_root_in_the_terrain() -> void:
	if _no_core():
		return
	var root: Node = Engine.get_main_loop().root
	var g := Slope.new()
	g.add_to_group(TerraFloraHub.TERRAIN_GROUP)
	root.add_child(g)
	var h := TerraHerbs.new()
	h.species = "timothy"
	h.size = Vector2(6.0, 6.0)
	h.position = Vector3(10.0, 1.0, 0.0)
	root.add_child(h)
	h.build_now()
	var at := h.places()
	assert_true(at.size() > 5, "it grows on a gentle slope")
	for t in at:
		assert_near(t.origin.y + 1.0, 5.0 + (t.origin.x + 10.0) * 0.2, 1e-3, "the root is on the ground")
	g.steep = 3.0
	assert_eq(h.places().size(), 0, "nothing grows on a cliff")
	h.free()
	g.free()


func test_forest_rules_are_the_same_for_the_same_place() -> void:
	var r := TerraFloraRules.load_preset("island")
	assert_true(r != null, "rules are there")
	r.pack()
	var land := func(_x: float, _z: float) -> Vector3: return Vector3(200.0, 0.0, 0.0)
	var whole := r.points_in_rect(TerraFloraRules.CANOPY, Rect2(200, -430, 64, 64), land)
	var halves := r.points_in_rect(TerraFloraRules.CANOPY, Rect2(200, -430, 32, 64), land) + r.points_in_rect(TerraFloraRules.CANOPY, Rect2(232, -430, 32, 64), land)
	assert_true(whole.size() > 10, "a broadleaf wood: %d" % whole.size())
	assert_eq(halves.size(), whole.size(), "blocks meet without gaps and doubles")
	for a: Dictionary in whole:
		for b: Dictionary in r.points_in_rect(TerraFloraRules.UNDER, Rect2(a["p"] - Vector2.ONE, Vector2.ONE * 2.0), land):
			assert_true((a["p"] as Vector2).distance_to(b["p"]) >= 1.5, "bushes keep off the trunks")


func test_forest_knows_every_species() -> void:
	var r := TerraFloraRules.load_preset("island")
	for b: Dictionary in TerraFloraRules.presets()["island"]["biomes"]:
		for l: String in TerraFloraRules.LAYERS:
			for e: Dictionary in b.get(l, {}).get("species", []):
				assert_true(r.species_index.has(e["id"]), "%s in %s" % [e["id"], b["id"]])


func test_far_tree_is_light() -> void:
	if _no_core():
		return
	var out := []
	TerraTree._generate(TerraFloraLab.spec("oak"), [0.9, 0.95, 1, {}, true], out)
	assert_eq(out.size(), 4, "a fourth level for the forest")
	var tris := 0
	for s: String in TerraFloraLab.SURFACES:
		tris += (out[3].get(s, {}).get("idx", PackedInt32Array()) as PackedInt32Array).size() / 3
	assert_between(float(tris), 100.0, 500.0, "far tree: %d" % tris)


func test_shared_ranges_need_a_material_per_level() -> void:
	if _no_core():
		return
	var s := TerraStone.new()
	Engine.get_main_loop().root.add_child(s)
	s.build_now()
	var seen := {}
	for mi: MeshInstance3D in s._lods:
		TerraTree.share_lod(mi.mesh)
		seen[mi.mesh.surface_get_material(0)] = true
	for lod in 3:
		TerraTree.span_mesh(s._lods[lod].mesh, lod * 10.0, lod * 10.0 + 10.0)
	assert_eq(seen.size(), 3, "every level has its own material")
	for lod in 3:
		var m: ShaderMaterial = s._lods[lod].mesh.surface_get_material(0)
		assert_true(m.shader.code.contains("#define LOD_SHARED"), "ranges come from the material")
		assert_near((m.get_shader_parameter(&"lod_range") as Vector4).x, lod * 10.0, 1e-4, "level %d keeps its own range" % lod)
	s.free()
