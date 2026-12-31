extends BpTest
## Семейство «материал»: код узлов, функции других проектов и проблемы компилятора совпадают с blueprintsjs.
## tests/fixtures/material_web.json - графы и результат `compile()` пакета @blueprintsjs/material (веб, исходники
## монорепозитория): все наборы примеров (проекты ссылаются друг на друга), их проекция и пробные следы, примеры
## шейдеров, каждый узел с каждым выходом и вариантом настроек в обеих стадиях и в проекте-состоянии.

var _fixtures: Dictionary


func _load() -> Dictionary:
	if _fixtures.is_empty():
		_fixtures = JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/material_web.json"))
	return _fixtures


## Проекты набора по имени.
static func pack_resolver(projects: Array) -> Callable:
	var by_name := {}
	for p in projects:
		by_name[p["name"]] = p["blueprint"] if p.has("blueprint") else p
	return func(name: String) -> Variant:
		if not by_name.has(name):
			return null
		return {"kind": BpMaterial.graph_kind(by_name[name]), "blueprint": by_name[name]}


func _packs() -> Dictionary:
	var packs := {}
	for item in _load()["cases"]:
		if item.has("pack") and not item["name"].ends_with("triplanar") and not item["name"].ends_with("biplanar") and not item["name"].ends_with("testDeform"):
			if not packs.has(item["pack"]):
				packs[item["pack"]] = []
			packs[item["pack"]].append(item["bp"])
	return packs


func _norm_diag(list: Array) -> Array:
	return list.map(func(d: Dictionary) -> Dictionary:
		var params := {}
		for k in d.get("params", {}):
			params[k] = BpGlsl.js_string(d["params"][k])
		return {"severity": d["severity"], "code": d["code"], "nodeId": d.get("nodeId"), "warning": d.get("warning"), "params": params, "message": d["message"]})


func _num(v: Variant) -> Variant:
	if v is Array:
		return v.map(func(x: Variant) -> float: return float(x))
	if v is Dictionary:
		var o := {}
		for k in v:
			o[k] = _num(v[k])
		return o
	if v is int:
		return float(v)
	return v


func test_every_case_compiles_like_the_web() -> void:
	var registry := BpMaterial.registry()
	var cases: Array = _load()["cases"]
	ok(cases.size() > 1000, "fixtures loaded: %d" % cases.size())
	var packs := _packs()
	var bad := 0
	for item in cases:
		var options := {"target": "web"}
		options.merge(item["options"])
		if item.has("pack"):
			options["resolve"] = pack_resolver(packs[item["pack"]])
		var r := BpMaterial.compile(item["bp"], registry, options)
		var web: Dictionary = item["web"]
		var p: Dictionary = r["parts"]
		var got := {
			"vertex": p["vertex"], "fragment": p["fragment"], "varyings": p["varyings"], "raster": _num(p["raster"]), "projection": _num(p["projection"]),
			"textures": r["textures"], "surface": r["surface"], "states": r["states"], "deform": r["deform"], "diagnostics": _norm_diag(r["diagnostics"]),
		}
		var want := {
			"vertex": web["vertex"], "fragment": web["fragment"], "varyings": web["varyings"], "raster": _num(web["raster"]), "projection": _num(web["projection"]),
			"textures": web["textures"], "surface": web["surface"], "states": web["states"], "deform": web["deform"], "diagnostics": _norm_diag(web["diagnostics"]),
		}
		if JSON.stringify(got) != JSON.stringify(want):
			bad += 1
			if bad <= 6:
				for k in want:
					if JSON.stringify(got[k]) != JSON.stringify(want[k]):
						var a := JSON.stringify(got[k])
						var b := JSON.stringify(want[k])
						var i := 0
						while i < mini(a.length(), b.length()) and a[i] == b[i]:
							i += 1
						failures.append("%s [%s] differ at %d\n      got      …%s\n      expected …%s" % [item["name"], k, i, a.substr(maxi(0, i - 200), 500), b.substr(maxi(0, i - 200), 500)])
	eq(bad, 0, "cases that differ from the web")


func test_names_and_hashes() -> void:
	eq(BpMaterial.name_ident("Wet bark"), "Wet_bark")
	eq(BpMaterial.name_ident("__a  b__"), "a_b")
	eq(BpMaterial.name_ident("Мох"), "")
	ok(BpMaterial.hash_name("Wet!") != BpMaterial.hash_name("Wet?"))
	eq(BpMaterial.graph_function("material", "Mud"), "bp_sh_Mud_37692")


func test_plugin_and_registry() -> void:
	var r := BpMaterial.registry()
	eq(r.list(BpMaterial.TYPE).size(), 76, "45 shared nodes + output + 30 material nodes")
	eq(r.categories(BpMaterial.TYPE).size(), BpMaterialNodes.CATEGORIES.size(), "categories in the order of the nodes, as in the web")
	var bp := BpMaterial.create("New", r)
	eq(bp["type"], "material")
	var codes: Array = BpState.new(bp, r).diagnostics().map(func(d: Dictionary) -> String: return d["code"])
	eq(codes, ["material.no-output"])
	eq(BpSchema.normalize_blueprint({"nodes": [{"id": "a", "type": "state.wet", "pos": [0, 0]}]}, r)["type"], "material")
	ok(r.can_connect("surface", "surface") and not r.can_connect("surface", "number") and not r.can_connect("color", "surface"))
	ok(r.can_connect("number", "any") and r.can_connect("surface", "any"))


func test_godot_text() -> void:
	var r := BpMaterial.registry()
	var items: Array = JSON.parse_string(FileAccess.get_file_as_string("res://addons/blueprints/material/packs/mudRoad.json"))
	var resolve := pack_resolver(items)
	var road: Dictionary = items[-1]["blueprint"]
	var res := BpMaterial.compile(road, r, {"resolve": resolve})
	eq(res["hasErrors"], false)
	eq(res["states"].map(func(s: Dictionary) -> String: return s["id"]), ["Dry", "Wet", "Frozen", "Snow"])
	var code: String = res["code"]
	for part in [
		"shader_type spatial;", "uniform float uState_Wet = 0.0;", "uniform int uView", "uniform sampler2D uDeform",
		"Surface bp_surface() {", "  Surface s = bp_surface();", "  NORMAL = normalize(mix(N, Nw, cover));", "  SPECULAR = mix(sqrt(0.5",
		"#define BP_UV bp_uv", "  bp_uv = bp_v_uv;", "varying vec2 bp_v_uv;", "bp_sh_Mud_37692()",
	]:
		ok(code.contains(part), "contains: " + part)
	ok(not code.contains("bp_pbr(") and not code.contains("uSunDir"), "no web lighting")
	# рельеф: параллакс по запечённой высоте; тень от солнца - встроенными Mariner
	ok(code.contains("bp_uv = bp_parallax(bp_v_uv, dirUv, vz, du1, du2, d);") and code.contains("uniform vec4 uRelief"), "relief")
	var on := BpMaterial.compile(road, r, {"resolve": resolve, "mariner": true, "with_bake": true})
	ok(on["code"].contains("MAIN_LIGHT_SHADOW = "), "the relief's sun shadow on Mariner")
	ok(not BpMaterial.compile(road, r, {"resolve": resolve, "mariner": false})["code"].contains("MAIN_LIGHT"), "none on the official engine")
	var bake: String = on["bake_code"]
	ok(bake.contains("POSITION = vec4(bp_bake_uv * 2.0 - 1.0, 0.0, 1.0);") and bake.contains("uniform vec3 uBakeWin") and bake.contains("render_mode unshaded"), "bake: unwrapped")
	ok(not bake.contains("VERTEX +=") and not bake.contains("bp_parallax(") and bake.contains("uView == 11"), "bake: flat, no relief, sRGB albedo")
	eq(BpMaterialWorkbench.file_name("Грязная дорога 2"), "Грязная_дорога_2")
	# функции вершинной стадии - со своим суффиксом
	var mud: Dictionary = items[0]["blueprint"]
	ok(not BpMaterial.compile(mud, r)["code"].contains("_vs("), "no vertex functions in a plain material")
	# неосвещённый материал - как шейдер
	var plain := BpBuilder.new("P", {"type": "material"}, r).node("uv", "in.texcoord").node("out", "out.material", {}, [300, 0]).link("uv.UV", "out.Color").build()
	var pc: String = BpMaterial.compile(plain, r)["code"]
	ok(pc.contains("render_mode unshaded") and pc.contains("ALBEDO = bp_color;") and not pc.contains("Surface"), pc)
	eq(BpMaterial.godot_glsl("q = mat2(cos(rot), sin(rot), -sin(rot), cos(rot)) * q;"), "q = mat2(vec2(cos(rot), sin(rot)), vec2(-sin(rot), cos(rot))) * q;")


func test_state_channels() -> void:
	var ch := BpStateChannels.new()
	ch.sync([{"name": "Wet", "id": "Wet"}], {"Wet": {"target": 1.0, "up": 10.0, "down": 20.0, "auto": false}})
	eq(ch.items["Wet"]["value"], 1.0, "a new channel starts at its stored target")
	ch.set_setting("Wet", "target", 0.0)
	ch.update(5.0, 5.0)
	eq(snappedf(ch.items["Wet"]["value"], 0.001), 0.75, "falls at 1 / down per second")
	ok(ch.items["Wet"]["trend"] < 0, "falling")
	eq(BpStateChannels.default_settings("Moss wet")["up"], 20, "presets by name")


func test_workbench() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var wb := BpMaterialWorkbench.new()
	tree.root.add_child(wb)
	wb.size = Vector2(1600, 900)
	wb.setup("ru", false, "bark")
	eq(wb.projects.size(), 7, "the bark pack opens all its projects")
	eq(wb.projects[wb.current]["name"], "Кора дерева", "the last one is active, named in the UI language")
	eq(wb.last["hasErrors"], false)
	eq(wb.last["diagnostics"], [], "references follow the translated names")
	eq(wb.channels.list().size(), 5)
	ok(BpMaterialNodes.state_options.any(func(o: Dictionary) -> bool: return o["value"] == "Мокрая кора"), "state names are offered")
	eq(wb.preview.options["mesh"], "trunk")
	# второй раз - свободные имена, ссылки - на свои проекты
	wb.open_pack("bark")
	eq(wb.projects.size(), 14)
	eq(wb.projects[wb.current]["name"], "Кора дерева 2")
	eq(wb.last["diagnostics"], [])
	wb.queue_free()


func test_deform_map() -> void:
	var d := BpDeformMap.new()
	d.begin("dent", Vector2(0.5, 0.5), BpDeformMap.DEFAULT_SETTINGS, 3.0)
	d.end(3.0)
	var i := (512 * BpDeformMap.SIZE + 512) * 4
	ok(absf(d.data[i] - 0.035) < 0.002, "a dent is 3.5 cm deep in the middle: %s" % d.data[i])
	eq(d.data[i + 2], 3.0, "the time of the press")
	d.begin("boots", Vector2(0.2, 0.2), BpDeformMap.DEFAULT_SETTINGS, 4.0)
	d.move(Vector2(0.2, 0.6), 4.0)
	d.end(4.0)
	eq(d.strokes.size(), 2)
	var saved: Array = BpDeformMap.revive(JSON.parse_string(JSON.stringify(d.strokes)))
	eq(saved.size(), 2, "strokes survive JSON")
	var e := BpDeformMap.new()
	e.replay(saved)
	eq(e.data[i], d.data[i], "replay gives the same map")
	e.undo()
	eq(e.strokes.size(), 1)
	ok(e.data[i] > 0.03, "undo keeps the first stroke")
	eq(BpDeformMap.revive([{"tool": "laser", "points": [[0, 0]]}, {"tool": "dig", "points": [[0.1, "x"]]}]), [], "bad strokes dropped")


func test_pick_uv() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var p := BpMaterialPreview.new()
	tree.root.add_child(p)
	p.size = Vector2(400, 400)
	p.set_options({"mesh": "ground"})
	await tree.physics_frame
	await tree.physics_frame
	var uv: Variant = p.pick_uv(Vector2(200, 200))
	ok(uv is Vector2 and (uv as Vector2).distance_to(Vector2(0.5, 0.5)) < 0.02, "the middle of the view is the middle of the ground: %s" % [uv])
	p.set_options({"mesh": "plane"})
	ok(not p.can_paint(), "no prints on the plane")
	p.queue_free()


func test_mesh_io() -> void:
	var obj := "# quad\nv -1 0 -1\nv 1 0 -1\nv 1 0 1\nv -1 0 1\nvt 0 0\nvt 1 0\nvt 1 1\nvt 0 1\nf 1/1 2/2 3/3 4/4\n"
	var d := BpMaterialMeshIO.parse_obj(obj)
	eq(d["idx"], PackedInt32Array([0, 1, 2, 0, 2, 3]), "a quad as a fan")
	eq(d["nor"].size(), 0, "no normals in the file")
	eq(BpMaterialMeshIO.parse_obj("v 0 0 0\n")["error"], "empty")
	eq(BpMaterialMeshIO.parse_obj("v 0 0 0\nf 1 2 9\n")["error"], "format")
	eq(BpMaterialMeshIO.parse_obj("v 0 0 0\nv 1 0 0\nv 0 1 0\nf -3 -2 -1\n")["idx"].size(), 3, "negative indices")
	var f := BpMaterialMeshIO.fit(d, 2.0)
	ok(f["pos"][0].is_equal_approx(Vector3(-1, 0, -1)) and f["nor"][0].is_equal_approx(Vector3.DOWN), "fitted to 2, normals computed (this face winds clockwise from above)")
	# OBJ туда и обратно, glb туда и обратно
	var dir := "user://test_meshes"
	DirAccess.make_dir_recursive_absolute(dir)
	FileAccess.open(dir.path_join("q.obj"), FileAccess.WRITE).store_string(obj)
	var m: ArrayMesh = BpMaterialMeshIO.import_file(dir.path_join("q.obj"))["mesh"]
	var a := m.surface_get_arrays(0)
	ok(a[Mesh.ARRAY_TEX_UV][2].is_equal_approx(Vector2(1, 0)), "OBJ vt (1, 1) -> UV (1, 0): V up in the graph")
	var dd := BpMaterialMeshIO.displaced(m, null, false)
	eq(BpMaterialMeshIO.write_obj(dd, dir.path_join("back.obj")), OK)
	var back := BpMaterialMeshIO.parse_obj(FileAccess.get_file_as_string(dir.path_join("back.obj")))
	eq(back["idx"].size(), 6, "obj round trip")
	ok(back["uv"][2].is_equal_approx(Vector2(1, 1)), "vt back as written")
	eq(BpMaterialMeshIO.write_glb(dd, {}, ProjectSettings.globalize_path(dir.path_join("q.glb"))), OK)
	var g := BpMaterialMeshIO.import_file(ProjectSettings.globalize_path(dir.path_join("q.glb")))
	ok(g.has("mesh"), "glb round trip: %s" % [g.get("error", "")])
	if g.has("mesh"):
		var ga: Array = g["mesh"].surface_get_arrays(0)
		eq(ga[Mesh.ARRAY_INDEX].size(), 6)
		var hit := false
		for i in ga[Mesh.ARRAY_VERTEX].size():
			if ga[Mesh.ARRAY_VERTEX][i].is_equal_approx(Vector3(1, 0, 1)) and ga[Mesh.ARRAY_TEX_UV][i].is_equal_approx(Vector2(1, 0)):
				hit = true
		ok(hit, "the corner keeps its UV through glTF")
	# следы сдвигают вершины по нормали
	var map := BpDeformMap.new()
	for y in range(508, 517):
		for x in range(508, 517):
			map.data[(y * BpDeformMap.SIZE + x) * 4] = 0.1
	var ground := BpMaterialMeshes.make("ground")
	var gd := BpMaterialMeshIO.displaced(ground, map, true)
	var lowest := 0.0
	for p in gd["pos"]:
		lowest = minf(lowest, p.y)
	ok(lowest < -0.09, "a print lowers the ground (y up): %s" % lowest)
	eq(BpMaterialMeshIO.store("q", m), "q")
	ok("q" in BpMaterialMeshIO.names())
	BpMaterialMeshIO.remove("q")
	ok(not ("q" in BpMaterialMeshIO.names()))
