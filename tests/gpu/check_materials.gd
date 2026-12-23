extends SceneTree
## Проверка в Godot: каждый набор примеров, пример и узел семейства «материал» (все выходы, варианты настроек, обе
## стадии, проекты-состояния) компилируется шейдерным компилятором Godot и рисуется без ошибок. Нужен настоящий рендер (не --headless).
##   godot --path . -s tests/gpu/check_materials.gd               все случаи
##   godot --path . -s tests/gpu/check_materials.gd -- example    только с «example» в имени
## Итог - строка «MATERIALS: ...»; код возврата 1, если есть ошибки.


class _Catch extends Logger:
	var errors: Array = []
	var mutex := Mutex.new()

	func _log_error(_function: String, _file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _backtraces: Array[ScriptBacktrace]) -> void:
		if error_type != Logger.ERROR_TYPE_SHADER and not rationale.contains("shader") and not code.contains("shader"):
			return
		mutex.lock()
		errors.append("%s %s (line %d)" % [code, rationale, line])
		mutex.unlock()

	func take() -> Array:
		mutex.lock()
		var e := errors.duplicate()
		errors.clear()
		mutex.unlock()
		return e


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await process_frame
	# аргументы: части имён случаев; "official" - официальный Godot (без встроенных Mariner: MAIN_LIGHT_SHADOW...)
	var only: Array = Array(OS.get_cmdline_user_args())
	var mariner := not ("official" in only)
	only.erase("official")
	# part=<i>/<n>: только i-я из n частей (каждая - своим процессом: тысячи шейдеров в одном процессе съедают память
	# драйвера, и он начинает отказывать)
	var part := [0, 1]
	for o in only.duplicate():
		if o.begins_with("part="):
			part = [int(o.substr(5).get_slice("/", 0)), int(o.substr(5).get_slice("/", 1))]
			only.erase(o)
	var catch := _Catch.new()
	OS.add_logger(catch)
	var fixtures: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/material_web.json"))
	var registry := BpMaterial.registry()
	var packs := {}
	for item in fixtures["cases"]:
		if item.has("pack") and item["options"].is_empty():
			if not packs.has(item["pack"]):
				packs[item["pack"]] = []
			packs[item["pack"]].append(item["bp"])
	var vp := SubViewport.new()
	vp.size = Vector2i(64, 64)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var cam := Camera3D.new()
	cam.position = Vector3(0, 0, 3)
	vp.add_child(cam)
	var mesh := MeshInstance3D.new()
	mesh.mesh = SphereMesh.new()
	vp.add_child(mesh)
	# сначала - что ошибки шейдеров вообще ловятся
	var probe := ShaderMaterial.new()
	probe.shader = Shader.new()
	probe.shader.code = "shader_type spatial;\nvoid fragment() {\n  ALBEDO = bp_missing;\n}\n"
	mesh.material_override = probe
	await process_frame
	await process_frame
	var caught := catch.take()
	print("probe: a broken shader gives %d error(s): %s" % [caught.size(), str(caught.slice(0, 2))])
	if caught.is_empty():
		print("FAIL  shader errors are not caught: the check would see nothing")
		quit(1)
		return
	var codes := {}
	var cases: Array = []
	for item in fixtures["cases"]:
		if not only.is_empty() and not only.any(func(o: String) -> bool: return item["name"].contains(o)):
			continue
		for variant in [{"srgb": true, "preview_light": true}, {"srgb": false}, {"bake": true}]:
			var options: Dictionary = variant.duplicate()
			options["mariner"] = mariner
			options.merge(item["options"])
			if item.has("pack"):
				options["resolve"] = load("res://tests/unit/test_bp_material.gd").pack_resolver(packs[item["pack"]])
			var r := BpMaterial.compile(item["bp"], registry, options)
			# графы с ошибками (неизвестный узел...) не компилируются и в вебе: редактор их не применяет
			if r["hasErrors"]:
				continue
			if not codes.has(r["code"]):
				codes[r["code"]] = item["name"]
				cases.append([item["name"] + (" (bake)" if variant.has("bake") else ""), r])
	var failed := 0
	var total := cases.size()
	var mine: Array = []
	for i in total:
		if i % part[1] == part[0]:
			mine.append(cases[i])
	cases = mine
	print("part %d/%d: %d of %d shaders" % [part[0], part[1], cases.size(), total])
	for c in cases:
		var r: Dictionary = c[1]
		var shader := Shader.new()
		shader.code = r["code"]
		var mat := ShaderMaterial.new()
		mat.shader = shader
		mesh.material_override = mat
		await process_frame
		await process_frame
		var errors := catch.take()
		if not errors.is_empty():
			failed += 1
			print("FAIL  %s" % c[0])
			for e in errors.slice(0, 6):
				print("      ", e)
			var path := "user://material_fail_%d_%d.gdshader" % [part[0], failed]
			var f := FileAccess.open(path, FileAccess.WRITE)
			f.store_string(r["code"])
			print("      code: ", ProjectSettings.globalize_path(path))
	print("MATERIALS: %d unique, failed %d" % [cases.size(), failed])
	quit(1 if failed > 0 else 0)
