@tool
class_name BpSoundWorkbench
extends VBoxContainer
## Рабочее место звуковых графов: верхняя панель (примеры, новый, открыть / сохранить, слушать / стоп, громкость
## монитора, состояние компиляции), слева - панель прослушивания (погода, состояния, параметры и триггеры, поток
## частиц, счётчики), справа - карта ударов и спектр с уровнями сверху и граф снизу (вкладка «Программа» - команды
## программы). Проект хранится в <папка данных BpPaths>/sound/project.json после каждого изменения (в вебе - IndexedDB), файл -
## пакет веба `{ format: "sound-blueprints", blueprint, preview }`, поэтому файлы веба открываются здесь и наоборот.
##
## Порт приложения sound-editor (веб, src/app) на элементы Godot.

static var SAVE_DIR: String:
	get:
		return BpPaths.dir("sound")
static var AUTOSAVE: String:
	get:
		return BpPaths.dir("sound").path_join("project.json")
const PRESETS_DIR := "res://addons/blueprints/sound/presets"

## Свои строки верстака (в вебе их нет: файлы, проблемы).
const OWN := {
	"ru": {"app.open": "Открыть…", "app.save": "Сохранить…", "app.saved": "Сохранено: %s", "app.problems": "Проблемы",
		"app.errors": "Ошибок: %s", "app.warnings": "Предупреждений: %s", "app.loadError": "Программа не загрузилась: %s",
		"app.noNative": "Нет нативной библиотеки (BpSoundNative): соберите particles_native.bat.", "app.pick": "— выбрать —"},
	"uk": {"app.open": "Відкрити…", "app.save": "Зберегти…", "app.saved": "Збережено: %s", "app.problems": "Проблеми",
		"app.errors": "Помилок: %s", "app.warnings": "Попереджень: %s", "app.loadError": "Програма не завантажилась: %s",
		"app.noNative": "Немає нативної бібліотеки (BpSoundNative): зберіть particles_native.bat.", "app.pick": "— вибрати —"},
	"en": {"app.open": "Open…", "app.save": "Save…", "app.saved": "Saved: %s", "app.problems": "Problems",
		"app.errors": "Errors: %s", "app.warnings": "Warnings: %s", "app.loadError": "The program did not load: %s",
		"app.noNative": "No native library (BpSoundNative): build particles_native.bat.", "app.pick": "— pick —"},
}

var lang := "ru"
var text: BpText
var registry: BpRegistry
var player: BpSoundPlayer
var panel: BpSoundPanel
var stage: BpSoundStage
var editor: BpEditor
var _autosave := true
var _examples: Array = []
var _example: OptionButton
var _play: Button
var _monitor: HSlider
var _status: Label
var _problems: VBoxContainer
var _graph_host: VBoxContainer
var _code: CodeEdit
var _rebuild_timer: Timer
var _monitor_db := 0.0


func setup(p_lang: String = "ru", autosave: bool = true, example: String = "") -> void:
	lang = p_lang.substr(0, 2)
	_autosave = autosave
	registry = BpSound.registry()
	var dicts: Array = []
	match lang:
		"ru":
			dicts = [OWN["ru"], BpSoundAppLocaleRu.DICT, BpSoundLocaleRu.DICT]
		"uk":
			dicts = [OWN["uk"], BpSoundAppLocaleUk.DICT, BpSoundLocaleUk.DICT]
		_:
			dicts = [OWN["en"], BpSoundAppLocaleEn.DICT]
	text = BpText.new(dicts + BpText.editor_dictionaries(lang))
	_examples = JSON.parse_string(FileAccess.get_file_as_string(PRESETS_DIR.path_join("index.json")))
	player = BpSoundPlayer.new(registry)
	add_child(player)
	_build()
	var data: Variant = null
	if example != "":
		data = load_example(example)
		for i in _examples.size():
			if _examples[i]["key"] == example:
				_example.select(i + 1)
	elif autosave and FileAccess.file_exists(AUTOSAVE):
		data = JSON.parse_string(FileAccess.get_file_as_string(AUTOSAVE))
	if data == null or BpSoundPlayer.parse_bundle(data, registry).is_empty():
		data = load_example("forest")
	open_bundle(data)


## Пример по ключу: пакет `{ blueprint, preview }` (null - нет такого).
func load_example(key: String) -> Variant:
	var path := PRESETS_DIR.path_join(("_new" if key == "new" else key) + ".json")
	if not FileAccess.file_exists(path):
		return null
	var ex: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var bp: Dictionary = ex["blueprint"]
	bp["name"] = text.t(ex["label"], key)
	# заголовки узлов примеров - английские: переводятся, где они есть в словаре (как в вебе)
	for n in bp.get("nodes", []):
		if str(n.get("title", "")) != "":
			n["title"] = text.t("title." + str(n["title"]), str(n["title"]))
	return {"format": BpSoundPlayer.BUNDLE_FORMAT, "version": 1, "blueprint": bp, "preview": ex.get("preview", {})}


## Открыть пакет веба или голый граф.
func open_bundle(data: Variant) -> bool:
	var parsed := BpSoundPlayer.parse_bundle(data, registry)
	if parsed.is_empty():
		_status.text = text.t("app.importBadFormat", "Not a Sound Blueprints graph or bundle")
		return false
	var preview: Dictionary = parsed.get("preview", {})
	_monitor_db = float(preview.get("monitor", 0.0)) if (preview.get("monitor") is float or preview.get("monitor") is int) else 0.0
	_monitor.set_value_no_signal(_monitor_db)
	player.engine.set_monitor_db(_monitor_db)
	player.load_graph(parsed["blueprint"], preview)
	player.set_graph(player.blueprint, _title_fn())
	_recompiled()
	_mount_editor()
	_save()
	return true


func bundle() -> Dictionary:
	return player.bundle(_monitor_db)


func save_to(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(JSON.stringify(bundle(), " "))
	f.close()
	return path


func toggle_play() -> void:
	if not ClassDB.class_exists("BpSoundNative"):
		_status.text = text.t("app.noNative", "")
		return
	if player.playing:
		player.stop()
	else:
		player.play()
		if player.error != "":
			_status.text = text.t("app.loadError", "%s", [player.error])
	_play.text = text.t("app.stop", "■ Stop") if player.playing else text.t("app.play", "▶ Listen")


# ---------------------------------------------------------------------------- построение

func _build() -> void:
	add_theme_constant_override("separation", 0)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 6)
	add_child(bar)
	var brand := Label.new()
	brand.text = "  " + text.t("app.title", "Sound Blueprints") + "  "
	bar.add_child(brand)
	_example = OptionButton.new()
	_example.add_item(text.t("app.examples", "Examples…"))
	for ex in _examples:
		_example.add_item(text.t(ex["label"], ex["key"]))
	_example.tooltip_text = text.t("app.examplesTip", "")
	_example.item_selected.connect(func(i: int) -> void:
		if i > 0:
			var d: Variant = load_example(_examples[i - 1]["key"])
			if d != null:
				open_bundle(d))
	bar.add_child(_example)
	_button(bar, text.t("app.newProject", "New sound"), func() -> void:
		open_bundle(load_example("new"))
		_example.select(0))
	_button(bar, text.t("app.open", "Open…"), _open_dialog)
	_button(bar, text.t("app.save", "Save…"), _save_dialog)
	bar.add_child(VSeparator.new())
	_play = _button(bar, text.t("app.play", "▶ Listen"), toggle_play)
	_play.tooltip_text = text.t("app.playTip", "")
	var ml := Label.new()
	ml.text = text.t("app.monitor", "Monitor")
	ml.tooltip_text = text.t("app.monitorTip", "")
	bar.add_child(ml)
	_monitor = HSlider.new()
	_monitor.min_value = -40
	_monitor.max_value = 20
	_monitor.step = 1
	_monitor.custom_minimum_size.x = 110
	_monitor.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_monitor.tooltip_text = text.t("app.monitorTip", "")
	_monitor.value_changed.connect(func(v: float) -> void:
		_monitor_db = v
		player.engine.set_monitor_db(v)
		_save())
	bar.add_child(_monitor)
	_status = Label.new()
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_status.clip_text = true
	bar.add_child(_status)

	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(split)
	var side_scroll := ScrollContainer.new()
	side_scroll.custom_minimum_size.x = 340
	side_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	split.add_child(side_scroll)
	var side := VBoxContainer.new()
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	side_scroll.add_child(side)
	panel = BpSoundPanel.new(player, text)
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.changed.connect(_save)
	panel.focus_node.connect(func(id: String) -> void:
		if editor != null and editor.state.node(id) != null:
			editor.set_tab("graph")
			editor.view.focus_node(id))
	side.add_child(panel)
	_problems = VBoxContainer.new()
	side.add_child(_problems)

	var vsplit := VSplitContainer.new()
	vsplit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(vsplit)
	stage = BpSoundStage.new(player, text)
	stage.custom_minimum_size.y = 220
	vsplit.add_child(stage)
	_graph_host = VBoxContainer.new()
	_graph_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_graph_host.custom_minimum_size.y = 260
	vsplit.add_child(_graph_host)
	_rebuild_timer = Timer.new()
	_rebuild_timer.one_shot = true
	_rebuild_timer.wait_time = 0.25
	_rebuild_timer.timeout.connect(func() -> void:
		if editor != null:
			player.set_graph(editor.state.to_json(), _title_fn())
			_recompiled()
			_save())
	add_child(_rebuild_timer)


func _button(bar: Control, caption: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = caption
	b.pressed.connect(action)
	bar.add_child(b)
	return b


func _head(caption: String) -> Label:
	var l := Label.new()
	l.text = caption.to_upper()
	l.modulate.a = 0.7
	return l


func _title_fn() -> Callable:
	return func(def: Dictionary, node: Dictionary) -> String:
		if str(node.get("title", "")) != "":
			return str(node["title"])
		return text.node_title(def, node["type"])


## После компиляции: панель, проблемы, программа, состояние.
func _recompiled() -> void:
	var r := player.result
	stage.full_scale = r.get("full_scale", 100.0)
	panel.render()
	for c in _problems.get_children():
		c.queue_free()
	var diags: Array = r.get("diagnostics", [])
	var errs := diags.filter(func(d: Dictionary) -> bool: return d["severity"] == "error").size()
	var warns := diags.size() - errs
	if not diags.is_empty():
		_problems.add_child(_head(text.t("app.problems", "Problems")))
		for d in diags:
			var l := Label.new()
			l.text = BpSound.format_message(text.t(BpSound.diagnostic_key(d), d["message"]), d.get("params", {}))
			l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			l.add_theme_color_override("font_color", Color("#ff8a8a") if d["severity"] == "error" else Color("#e0c070"))
			_problems.add_child(l)
	if errs:
		_status.text = text.t("app.errors", "Errors: %s", [errs])
	elif warns:
		_status.text = text.t("app.warnings", "Warnings: %s", [warns])
	else:
		_status.text = text.t("app.ok", "Compiled")
	if player.error != "":
		_status.text = text.t("app.loadError", "%s", [player.error])
	if _code != null:
		_code.text = r.get("listing", "")


func _mount_editor() -> void:
	if editor != null:
		_graph_host.remove_child(editor)
		editor.queue_free()
		editor = null
	editor = BpEditor.new()
	editor.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_graph_host.add_child(editor)
	editor.setup(player.blueprint, registry, {"text": text, "extensions": [_extension()]})
	editor.changed.connect(func(_bp: Dictionary) -> void: _rebuild_timer.start())
	await get_tree().process_frame
	if is_instance_valid(editor):
		editor.view.fit()


## Строка `// <id> · …` программы -> id узла.
static func node_at_line(code: String, line: int) -> String:
	var lines := code.split("\n")
	if line < 1 or line > lines.size():
		return ""
	var t := lines[line - 1].strip_edges()
	if t.begins_with("// ") and t.contains(" · "):
		return t.substr(3, t.find(" · ") - 3)
	return ""


func _extension() -> Dictionary:
	return {
		"name": "sound",
		"badge": func(_ed: BpEditor) -> String: return text.t("graph.sound", "Sound"),
		"tabs": func(ed: BpEditor) -> Array:
			_code = CodeEdit.new()
			_code.editable = false
			_code.gutters_draw_line_numbers = true
			_code.add_theme_font_size_override("font_size", 13)
			_code.text = player.result.get("listing", "")
			_code.gui_input.connect(func(ev: InputEvent) -> void:
				if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
					var id := node_at_line(_code.text, _code.get_caret_line() + 1)
					if id != "" and ed.state.node(id) != null:
						ed.set_tab("graph")
						ed.view.focus_node(id))
			return [{"id": "program", "title": text.t("ui.program", "Program"), "control": _code,
				"update": func() -> void: _code.text = player.result.get("listing", "")}],
	}


func _open_dialog() -> void:
	var dialog := FileDialog.new()
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.filters = PackedStringArray(["*.json ; JSON"])
	dialog.file_selected.connect(func(path: String) -> void:
		if open_bundle(JSON.parse_string(FileAccess.get_file_as_string(path))):
			_example.select(0)
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered_ratio(0.6)


func _save_dialog() -> void:
	var dialog := FileDialog.new()
	dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.filters = PackedStringArray(["*.json ; JSON"])
	var name := str(player.blueprint.get("name", "sound"))
	dialog.current_file = (name if name != "" else "sound").validate_filename() + ".sound.json"
	dialog.file_selected.connect(func(path: String) -> void:
		_status.text = text.t("app.saved", "Saved: %s", [save_to(path)])
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered_ratio(0.6)


func _save() -> void:
	if not _autosave or player.blueprint.is_empty():
		return
	DirAccess.make_dir_recursive_absolute(SAVE_DIR)
	save_to(AUTOSAVE)


func _process(_delta: float) -> void:
	panel.tick()


func _unhandled_key_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	if not is_visible_in_tree():
		return                       # в редакторе Godot верстак — вкладка: клавиши чужого экрана не его
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit:
		return
	if editor != null and focus != null and editor.is_ancestor_of(focus):
		return
	if (event as InputEventKey).keycode == KEY_SPACE:
		toggle_play()
		get_viewport().set_input_as_handled()
