extends BpTest
## Семейство «шейдер»: код узлов и проблемы компилятора совпадают с blueprintsjs.
## tests/fixtures/shader_web.json - графы и результат `compile()` пакета @blueprintsjs/shader 1.0.1 (веб):
## 16 примеров редактора, каждый узел с каждым выходом и вариантом настроек в обеих стадиях, особые случаи.

var _fixtures: Dictionary


func _load() -> Dictionary:
	if _fixtures.is_empty():
		_fixtures = JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/shader_web.json"))
	return _fixtures


func _norm_diag(list: Array) -> Array:
	return list.map(func(d: Dictionary) -> Dictionary:
		var params := {}
		for k in d.get("params", {}):
			params[k] = BpGlsl.js_string(d["params"][k])
		return {"severity": d["severity"], "code": d["code"], "nodeId": d.get("nodeId"), "warning": d.get("warning"), "params": params, "message": d["message"]})


func _num_list(v: Variant) -> Variant:
	if v is Array:
		return v.map(func(x: Variant) -> float: return float(x))
	return v


func test_literals_match_the_web() -> void:
	for item in _load()["literals"]:
		var value: Variant = item["value"]
		var got: Variant = BpGlsl.parse_literal(value)
		eq(got, item["parsed"], "parse_literal(%s)" % JSON.stringify(value))


func test_number_literals() -> void:
	eq(BpGlsl.f(1), "1.0")
	eq(BpGlsl.f(0.5), "0.5")
	eq(BpGlsl.f(-2.25), "-2.25")
	eq(BpGlsl.f(1.0 / 3.0), "0.3333333")
	eq(BpGlsl.f("abc"), "0.0")
	eq(BpGlsl.f(null), "0.0")
	eq(BpGlsl.f(true), "1.0")
	eq(BpGlsl.f(0.0000001), "0.000000100")
	eq(BpGlsl.f(123456789), "123456789.0")
	eq(BpGlsl.f(-0.0), "0.0")
	eq(BpGlsl.ident("n-1 x"), "n_1_x")


func test_every_case_compiles_like_the_web() -> void:
	var registry := BpShader.registry()
	var cases: Array = _load()["cases"]
	ok(cases.size() > 400, "fixtures loaded: %d" % cases.size())
	var bad := 0
	for item in cases:
		var r := BpShader.compile(item["bp"], registry, {"target": "web"})
		var web: Dictionary = item["web"]
		var p: Dictionary = r["parts"]
		var got := {
			"vertex": {"helpers": p["vertex"]["helpers"], "functions": p["vertex"]["functions"], "lines": p["vertex"]["lines"], "offset": p["vertex"]["offset"]},
			"fragment": {"helpers": p["fragment"]["helpers"], "functions": p["fragment"]["functions"], "lines": p["fragment"]["lines"], "ret": p["fragment"]["ret"]},
			"varyings": p["varyings"],
			"raster": {"snap": _num_list(p["raster"]["snap"]), "affine": float(p["raster"]["affine"])},
			"textures": r["textures"],
			"diagnostics": _norm_diag(r["diagnostics"]),
		}
		var want := {
			"vertex": web["vertex"], "fragment": web["fragment"], "varyings": web["varyings"],
			"raster": {"snap": _num_list(web["raster"]["snap"]), "affine": float(web["raster"]["affine"])},
			"textures": web["textures"], "diagnostics": _norm_diag(web["diagnostics"]),
		}
		if JSON.stringify(got) != JSON.stringify(want):
			bad += 1
			if bad <= 6:
				for k in want:
					if JSON.stringify(got[k]) != JSON.stringify(want[k]):
						failures.append("%s [%s]\n      got      %s\n      expected %s" % [item["name"], k, JSON.stringify(got[k]).left(900), JSON.stringify(want[k]).left(900)])
	eq(bad, 0, "cases that differ from the web")


func test_plugin_and_registry() -> void:
	var r := BpShader.registry()
	eq(r.list(BpShader.TYPE).size(), 46, "45 shared nodes + splash + output")
	eq(r.categories(BpShader.TYPE), ["input", "texture", "color", "converter", "vector", "effect", "output"])
	var bp := BpShader.create("New", r)
	eq(bp["type"], "shader")
	eq(bp["preview"], BpShader.PREVIEW_DEFAULTS)
	var codes: Array = BpState.new(bp, r).diagnostics().map(func(d: Dictionary) -> String: return d["code"])
	eq(codes, ["shader.no-output"])
	# граф без типа из узлов шейдера - шейдер
	eq(BpSchema.normalize_blueprint({"nodes": [{"id": "a", "type": "tex.noise", "pos": [0, 0]}]}, r)["type"], "shader")
	ok(r.can_connect("float", "any") and r.can_connect("color", "any") and not r.can_connect("float", "vec3"))


func test_examples_load() -> void:
	var r := BpShader.registry()
	var names := DirAccess.get_files_at("res://addons/blueprints/shader/examples")
	eq(Array(names).filter(func(f: String) -> bool: return f.ends_with(".json")).size(), 16)
	for f in names:
		if not f.ends_with(".json"):
			continue
		var bp: Variant = BpSchema.parse(FileAccess.get_file_as_string("res://addons/blueprints/shader/examples/" + f), r)
		ok(bp != null, f)
		var result := BpShader.compile(bp, r)
		eq(result["hasErrors"], false, f)
		ok(result["code"].begins_with("// ") and result["code"].contains("shader_type spatial;"), f)


func test_godot_text() -> void:
	var r := BpShader.registry()
	var bp := BpBuilder.new("T", {"type": "shader"}, r).node("uv", "in.texcoord").node("img", "tex.image", {"texture": "Bricks"}, [200, 0]) \
		.node("pv", "cv.pervertex", {"dataType": "float"}, [200, 200]).node("out", "out.material", {"affine": 1, "snapX": 160}, [400, 0]) \
		.link("uv.UV", "img.Vector").link("img.Color", "out.Color").link("uv.U", "pv.Value").link("pv.Value", "out.Alpha").build()
	var code: String = BpShader.compile(bp, r, {"srgb": false, "preview_light": true})["code"]
	for part in [
		"uniform sampler2D uTex0 : hint_default_white, filter_linear_mipmap, repeat_enable; // Bricks",
		"varying float vVar_pv;", "texture(uTex0, (vec2(0.0, 1.0) + vec2(1.0, -1.0) * (v_uv_UV).xy))",
		"vVar_pv = v_uv_U;", "POSITION = bp_clip;", "#define BP_UV (bp_v_affine.xy / bp_v_affine.z)", "ALPHA = clamp(v_pv_Value, 0.0, 1.0);",
		"ALBEDO = bp_display_to_linear(bp_color);", "bp_color *= 0.35 + 0.65",
	]:
		ok(code.contains(part), "contains: " + part)
	ok(not BpShader.compile(BpShader.create("E", r), r)["code"].contains("ALPHA"), "no ALPHA when the alpha is 1")
	eq(BpShader.node_at_line(code, code.split("\n").find("  // img · Image Texture") + 3), "img")


func test_custom_code_is_inlined_for_godot() -> void:
	var r := BpShader.registry()
	var bp := BpBuilder.new("C", {"type": "shader"}, r).node("c", "cv.custom", {"code": "v = BP_UV.x;\nc = vec3(v);"}).node("out", "out.material", {}, [300, 0]) \
		.link("c.c", "out.Color").build()
	var godot: Dictionary = BpShader.compile(bp, r)
	var web: Dictionary = BpShader.compile(bp, r, {"target": "web"})
	ok(web["parts"]["fragment"]["functions"].size() == 1 and godot["parts"]["fragment"]["functions"].is_empty())
	ok(godot["code"].contains("    v = BP_UV.x;") and godot["code"].contains("  t1_c = c;"), godot["code"])


func test_workbench() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var wb := BpShaderWorkbench.new()
	tree.root.add_child(wb)
	wb.size = Vector2(1600, 900)
	wb.setup("ru", BpShader.create("t"), false)
	var bp: Variant = wb.example("psx")
	ok(bp != null)
	eq(bp["name"], "PSX: вершинное освещение")
	wb.open(bp)
	eq(wb.last["hasErrors"], false)
	eq(wb.last["textures"], ["PsxChecker"])
	ok(BpTextureLibrary.texture("PsxChecker") != null and BpTextureLibrary.texture("PsxChecker").get_width() == 32, "built-in images load")
	eq(BpTextureLibrary.names().size(), 13)
	ok(BpGlslNodes.image_options.size() >= 13, "image names are offered on the Image Texture node")
	eq(wb.preview.options["mesh"], "cube", "the example's preview settings")
	# изменение графа -> перекомпиляция
	wb.editor.state.set_props("post", {"Levels": 4})
	wb._compile_now()
	ok(wb.last["code"].contains("max(4.0, 1.0)"), "recompiled after an edit")
	var path := wb.export_shader()
	ok(FileAccess.file_exists(path) and FileAccess.get_file_as_string(path).begins_with("// PSX"), path)
	ok(not FileAccess.get_file_as_string(path).contains("preview light"), "the export has no preview light")
	DirAccess.remove_absolute(path)
	wb.queue_free()
