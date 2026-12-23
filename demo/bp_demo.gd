extends Control
## Стенд редактора графов с демонстрационным семейством «calc».
## Граф сохраняется в user://bp_demo.json после каждого изменения.
##
## Переменные окружения (для съёмки кадров без участия человека):
##   BP_LANG=ru|uk|en     язык (по умолчанию ru)
##   BP_FRESH=1           не читать сохранённый граф
##   BP_READONLY=1        режим только просмотра
##   BP_STEPS=a,b,...     действия перед кадром: select:<id> | link | comment | search | wire_search | tab:<id> |
##                        many | problems | fit
##   BP_SHOT=<файл.png>   снять кадр и выйти

const SAVE := "user://bp_demo.json"

var editor: BpEditor


func _ready() -> void:
	var lang := OS.get_environment("BP_LANG") if OS.has_environment("BP_LANG") else "ru"
	var dicts: Array = ([BpDemoFamily.RU] if lang == "ru" else []) + BpText.editor_dictionaries(lang)
	var registry := BpDemoFamily.registry()
	var bp: Variant = null
	if not OS.has_environment("BP_FRESH") and FileAccess.file_exists(SAVE):
		bp = BpSchema.parse(FileAccess.get_file_as_string(SAVE), registry)
	if bp == null:
		bp = BpDemoFamily.sample(registry)
	editor = BpEditor.new()
	editor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(editor)
	editor.setup(bp, registry, {"text": BpText.new(dicts), "readonly": OS.has_environment("BP_READONLY"), "extensions": [BpDemoFamily.extension()]})
	editor.changed.connect(func(_bp: Dictionary) -> void: _save())
	await get_tree().process_frame
	await get_tree().process_frame
	editor.view.fit()
	if OS.has_environment("BP_STEPS"):
		for step in OS.get_environment("BP_STEPS").split(",", false):
			await _step(step)
	if OS.has_environment("BP_SHOT"):
		await get_tree().create_timer(0.4).timeout
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(OS.get_environment("BP_SHOT"))
		print("BP_SHOT saved ", OS.get_environment("BP_SHOT"))
		get_tree().quit()


func _save() -> void:
	if OS.has_environment("BP_SHOT"):
		return
	var f := FileAccess.open(SAVE, FileAccess.WRITE)
	if f != null:
		f.store_string(BpSchema.stringify(editor.blueprint(), "  "))


func _step(step: String) -> void:
	var s := editor.state
	var arg := step.get_slice(":", 1)
	match step.get_slice(":", 0):
		"select":
			s.select([arg])
		"many":
			s.select(["add", "mul"])
		"link":
			s.select_link(s.bp["links"][0])
		"comment":
			s.select([], false, [s.bp["comments"][0]["id"]])
		"search":
			editor.view.search_requested.emit(Vector2(480, 320), {})
		"wire_search":
			editor.view.search_requested.emit(Vector2(1000, 360), {"ref": ["big", "out"], "side": "out", "type": "bool"})
		"tab":
			editor.set_tab(arg)
		"problems":
			s.select(["out"])
			s.delete_selection()
			s.set_props("mul", {"op": "div", "b": 0})
			s.add_node("calc.text", [472, 280], {"value": ""})
			s.clear_selection()
		"fit":
			editor.view.fit()
	await get_tree().process_frame
	await get_tree().process_frame
