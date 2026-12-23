extends Control
## Стенд семейства «материал»: рабочее место (проекты, редактор графа, код, просмотр со светом Godot, состояния).
##
## Переменные окружения (кадры без участия человека):
##   BP_LANG=ru|uk|en      язык (по умолчанию ru)
##   BP_PACK=<имя>         открыть набор примеров (addons/blueprints/material/packs/<имя>.json); с BP_SHOT - на
##                         чистой библиотеке, без записи на диск
##   BP_PROJECT=<имя>      сделать активным проект набора (английское имя из набора: "Mud", "Wet"...)
##   BP_STEPS=a,b,...      действия: tab:code | select:<id> | fit | wait:<секунды> | mesh:<меш> | view:<канал> | orbit:<yaw>/<pitch>/<dist> | relief:<mode>/<depth> | maps:<размер> | sun:<азимут>/<высота> | stroke:<инструмент>/<u>;<v>/... | projection:<uv|triplanar|biplanar> | import:<файл> | export:<glb|obj> | preset:<номер> | snap
##   BP_SHOT=<файл.png>    снять кадр и выйти
##   BP_PREVIEW_SHOT=<файл.png>  дополнительно - только просмотр
##   BP_BAKE_SHOT=<файл.png>     дополнительно - запечённая высота рельефа

var workbench: BpMaterialWorkbench


func _ready() -> void:
	var lang := OS.get_environment("BP_LANG") if OS.has_environment("BP_LANG") else "ru"
	var shot := OS.has_environment("BP_SHOT")
	workbench = BpMaterialWorkbench.new()
	workbench.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(workbench)
	var pack := OS.get_environment("BP_PACK") if OS.has_environment("BP_PACK") else "mudRoad"
	if shot:
		workbench.setup(lang, false, pack)
	else:
		workbench.setup(lang, true)
		if OS.has_environment("BP_PACK"):
			workbench.open_pack(pack)
	await get_tree().process_frame
	if OS.has_environment("BP_PROJECT"):
		var want := OS.get_environment("BP_PROJECT")
		var items: Variant = JSON.parse_string(FileAccess.get_file_as_string(BpMaterialWorkbench.PACKS_DIR.path_join(pack + ".json")))
		for p in items:
			if p["name"] == want:
				var bp: Variant = workbench.project_by_name(p.get("names", {}).get(workbench.lang, want))
				if bp != null:
					await workbench.open(bp["id"])
	if OS.has_environment("BP_STEPS"):
		for step in OS.get_environment("BP_STEPS").split(",", false):
			await _step(step)
	if shot:
		await get_tree().create_timer(1.5).timeout
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(OS.get_environment("BP_SHOT"))
		if OS.has_environment("BP_PREVIEW_SHOT"):
			workbench.preview.snapshot().save_png(OS.get_environment("BP_PREVIEW_SHOT"))
		if OS.has_environment("BP_BAKE_SHOT"):
			# запечённая высота (0..1 -> серый)
			var img := workbench.preview.baker.texture().get_image()
			img.convert(Image.FORMAT_RGB8)
			img.save_png(OS.get_environment("BP_BAKE_SHOT"))
		for e in workbench.preview.errors:
			print("BP_SHADER_ERROR line %d: %s" % [e["line"], e["message"]])
		for d in workbench.last.get("diagnostics", []):
			print("BP_DIAG %s %s %s" % [d["severity"], d["code"], d["message"]])
		print("BP_SHOT saved ", OS.get_environment("BP_SHOT"))
		get_tree().quit()


func _step(step: String) -> void:
	var arg := step.get_slice(":", 1)
	match step.get_slice(":", 0):
		"tab":
			workbench.editor.set_tab(arg)
		"select":
			workbench.editor.state.select([arg])
		"fit":
			workbench.editor.view.fit()
		"wait":
			await get_tree().create_timer(float(arg)).timeout
		"mesh":
			workbench.preview.set_options({"mesh": arg})
		"view":
			workbench.preview.set_options({"view": arg})
		"relief":
			# relief:<mode>/<depth, m>
			var v := arg.split("/")
			workbench.preview.set_options({"relief": {"mode": int(v[0]), "depth": float(v[1]), "steps": 32, "shadow": true}})
			await get_tree().create_timer(0.5).timeout
		"stroke":
			# stroke:<инструмент>/<u>;<v>/<u>;<v>... - штрих следов прямо в карту (UV веба: V вверх)
			var v := arg.split("/")
			var d := workbench.preview.deform
			for i in range(1, v.size()):
				var uv := Vector2(float(v[i].get_slice(";", 0)), float(v[i].get_slice(";", 1)))
				if i == 1:
					d.begin(v[0], uv, workbench.preview.deform_settings, workbench.preview.seconds)
				else:
					d.move(uv, workbench.preview.seconds)
			d.end(workbench.preview.seconds)
			await get_tree().create_timer(0.3).timeout
		"projection":
			workbench._patch_preview("projection", arg)
			workbench._compile_now()
			await get_tree().create_timer(0.5).timeout
		"import":
			# import:<путь к .obj / .glb>
			var err := workbench.import_mesh(arg)
			print("BP_IMPORT ", err if err != "" else "ok")
			await get_tree().create_timer(0.5).timeout
		"export":
			# export:glb | export:obj
			print("BP_EXPORT ", ProjectSettings.globalize_path(await workbench.export_mesh(arg, 512)))
		"sun":
			# sun:<азимут>/<высота>, градусы
			var v := arg.split("/")
			workbench.preview.set_options({"sunAzimuth": float(v[0]), "sunElevation": float(v[1])})
		"maps":
			print("BP_MAPS ", ProjectSettings.globalize_path(await workbench.export_maps(int(arg))))
		"orbit":
			# orbit:<yaw>/<pitch>/<dist>
			var v := arg.split("/")
			var k := "ground" if workbench.preview.options["mesh"] in ["ground", "block"] else "solid"
			workbench.preview._orbit[k] = {"yaw": float(v[0]), "pitch": float(v[1]), "dist": float(v[2])}
			workbench.preview._place()
		"preset":
			var pv: Variant = workbench.projects[workbench.current].get("preview")
			var presets: Array = pv.get("statePresets", []) if pv is Dictionary else []
			var i := int(arg)
			if i < presets.size():
				for c in workbench.channels.list():
					workbench.channels.snap(c["name"], float(presets[i]["targets"].get(c["name"], 0.0)))
		"snap":
			for c in workbench.channels.list():
				workbench.channels.snap(c["name"], c["target"])
	await get_tree().process_frame
	await get_tree().process_frame
