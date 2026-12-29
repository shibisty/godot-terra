@tool
extends EditorPlugin
## Blueprints в редакторе Godot: главный экран «Blueprints» рядом с 2D / 3D / Script — вкладки «Частицы», «Звук»,
## «Материалы», «Шейдеры». Каждая вкладка — тот же верстак, что в сценах demo/*_demo.tscn (BpParticlesWorkbench,
## BpSoundWorkbench, BpMaterialWorkbench, BpShaderWorkbench); создаётся при первом открытии. Пока экран скрыт или
## открыта другая вкладка, верстак остановлен (симуляция частиц и звук не идут в фоне).
## Проекты верстаков лежат в проекте игры: настройка проекта `blueprints/data_dir` (по умолчанию res://blueprints;
## см. BpPaths) — там же, где у отдельных сцен demo. Прежние файлы из user:// копируются туда при первом обращении.

const TABS := [
	["Частицы", "res://addons/blueprints/particles/bp_particles_workbench.gd"],
	["Звук", "res://addons/blueprints/sound/bp_sound_workbench.gd"],
	["Материалы", "res://addons/blueprints/material/bp_material_workbench.gd"],
	["Шейдеры", "res://addons/blueprints/shader/bp_shader_workbench.gd"],
]

var _main: VBoxContainer
var _bar: TabBar
var _host: Control
var _benches := {}                 ## номер вкладки → верстак (Control)
var _shown := false
var _selftest: RefCounted


func _enter_tree() -> void:
	if not ProjectSettings.has_setting(BpPaths.SETTING):
		ProjectSettings.set_setting(BpPaths.SETTING, BpPaths.DEFAULT)
	ProjectSettings.set_initial_value(BpPaths.SETTING, BpPaths.DEFAULT)
	ProjectSettings.add_property_info({"name": BpPaths.SETTING, "type": TYPE_STRING, "hint": PROPERTY_HINT_DIR})
	_main = VBoxContainer.new()
	_main.name = "BlueprintsMain"
	_main.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_main.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_bar = TabBar.new()
	for t in TABS:
		_bar.add_tab(t[0])
	_bar.tab_changed.connect(_on_tab)
	_main.add_child(_bar)
	_host = Control.new()
	_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_host.clip_contents = true
	_main.add_child(_host)
	EditorInterface.get_editor_main_screen().add_child(_main)
	_main.visible = false
	_main.visibility_changed.connect(_on_visibility)
	if OS.get_environment("BP_EDITOR_SELFTEST") != "" and ResourceLoader.exists("res://tests/blueprints/editor_selftest.gd"):
		_selftest = load("res://tests/blueprints/editor_selftest.gd").new()
		_selftest.run.call_deferred(self)


func _exit_tree() -> void:
	if _main != null:
		_main.queue_free()
		_main = null
	_benches.clear()


func _has_main_screen() -> bool:
	return true


func _get_plugin_name() -> String:
	return "Blueprints"


func _get_plugin_icon() -> Texture2D:
	return EditorInterface.get_editor_theme().get_icon(&"VisualShader", &"EditorIcons")


func _make_visible(visible: bool) -> void:
	if _main != null:
		_main.visible = visible          # дальше — _on_visibility (экран могут показать и без этого вызова)


func _on_visibility() -> void:
	if _main == null:
		return
	_shown = _main.is_visible_in_tree()
	if _shown and not _benches.has(_bar.current_tab):
		_open(_bar.current_tab)
	_sync()


func _on_tab(i: int) -> void:
	if _shown and not _benches.has(i):
		_open(i)
	_sync()


## Верстак вкладки i (создаётся при первом обращении).
func workbench(i: int) -> Control:
	if not _benches.has(i):
		_open(i)
	return _benches.get(i)


func _open(i: int) -> void:
	var scr: Script = load(TABS[i][1])
	if scr == null:
		push_error("Blueprints: не загрузился верстак %s" % TABS[i][1])
		return
	var wb: Control = scr.new()
	wb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_host.add_child(wb)
	var lang := "ru"
	match i:
		0, 1:
			wb.call("setup", lang, true, "")
		2:
			wb.call("setup", lang, true)
		3:
			wb.call("setup", lang, null, true)
	_benches[i] = wb


## Виден и работает только верстак открытой вкладки при открытом экране; остальные стоят (и молчат).
func _sync() -> void:
	for i: int in _benches:
		var wb: Control = _benches[i]
		var on := _shown and i == _bar.current_tab
		wb.visible = on
		wb.process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED
		if not on and i == 1 and wb.get("player") != null and wb.get("player").has_method("stop"):
			wb.get("player").call("stop")
