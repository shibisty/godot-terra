extends Control
## Стенд семейства «шейдер»: рабочее место (редактор графа, код, просмотр, примеры).
##
## Переменные окружения (кадры без участия человека):
##   BP_LANG=ru|uk|en      язык (по умолчанию ru)
##   BP_EXAMPLE=<имя>      открыть пример (файл addons/blueprints/shader/examples/<имя>.json)
##   BP_STEPS=a,b,...      действия: tab:code | select:<id> | fit | wait:<секунды>
##   BP_SHOT=<файл.png>    снять кадр и выйти (граф не сохраняется)
##   BP_PREVIEW_SHOT=<файл.png>  дополнительно - только просмотр

var workbench: BpShaderWorkbench


func _ready() -> void:
	var lang := OS.get_environment("BP_LANG") if OS.has_environment("BP_LANG") else "ru"
	var shot := OS.has_environment("BP_SHOT")
	workbench = BpShaderWorkbench.new()
	workbench.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(workbench)
	workbench.setup(lang, null, not shot)
	if OS.has_environment("BP_EXAMPLE"):
		var bp: Variant = workbench.example(OS.get_environment("BP_EXAMPLE"))
		if bp != null:
			await workbench.open(bp)
	if OS.has_environment("BP_STEPS"):
		for step in OS.get_environment("BP_STEPS").split(",", false):
			await _step(step)
	if shot:
		await get_tree().create_timer(1.0).timeout
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(OS.get_environment("BP_SHOT"))
		if OS.has_environment("BP_PREVIEW_SHOT"):
			workbench.preview.snapshot().save_png(OS.get_environment("BP_PREVIEW_SHOT"))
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
	await get_tree().process_frame
	await get_tree().process_frame
