@tool
class_name BpMaterialWorkbench
extends VBoxContainer
## Рабочее место семейства «материал»: проекты (материалы и состояния ссылаются друг на друга по имени, вкладка на
## проект), наборы примеров веба, редактор графа с вкладкой кода Godot, живой просмотр со светом Godot и панель
## состояний (каналы: цель, нарастание, спад; наборы целей проекта).
## Проекты хранятся в <папка данных BpPaths>/materials/<id>.json после каждого изменения; экспорт пишет <папка данных BpPaths>/materials/<имя>.gdshader.
## Порт приложения material-editor (веб) на элементы Godot.

static var SAVE_DIR: String:
	get:
		return BpPaths.dir("materials")
const PACKS_DIR := "res://addons/blueprints/material/packs"

## Наборы примеров в порядке меню: [файл, ключ названия].
const PACKS := [
	["mudRoad", "app.exMudRoad"], ["polished", "app.exPolished"], ["puddles", "app.exPuddles"],
	["bark", "app.exBark"], ["moss", "app.exMoss"], ["strands", "app.exStrands"],
	["trees", "app.exTrees"], ["stones", "app.exStones"],
]

## Тексты, которых нет в веб-приложении.
const RU := {
	"app.exTrees": "Деревья: кора и листва", "app.exStones": "Камни",
	"app.save": "Сохранить", "app.export": "Экспорт .gdshader", "app.saved": "Сохранено: %s", "app.exported": "Шейдер записан: %s",
	"app.godotError": "Ошибка Godot в строке %s: %s", "app.code": "Код", "app.preview": "Просмотр", "app.block": "Блок земли",
	"app.packOpened": "Открыт пример: %s", "app.projectsAll": "Все проекты", "graph.material": "Материал",
	"app.mapsWritten": "Карты записаны: %s", "app.meshWritten": "Сетка записана: %s", "app.mapsBaking": "Запекание карт…",
}
const UK := {
	"app.exTrees": "Дерева: кора і листя", "app.exStones": "Камені",
	"app.save": "Зберегти", "app.export": "Експорт .gdshader", "app.saved": "Збережено: %s", "app.exported": "Шейдер записано: %s",
	"app.godotError": "Помилка Godot у рядку %s: %s", "app.code": "Код", "app.preview": "Перегляд", "app.block": "Блок землі",
	"app.packOpened": "Відкрито приклад: %s", "app.projectsAll": "Усі проєкти", "graph.material": "Матеріал",
	"app.mapsWritten": "Карти записано: %s", "app.meshWritten": "Сітку записано: %s", "app.mapsBaking": "Запікання карт…",
}

var editor: BpEditor
var preview: BpMaterialPreview
var registry: BpRegistry
var text: BpText
var lang := "ru"
var last: Dictionary = {}
## Проекты: id -> граф.
var projects := {}
## Открытый проект (id).
var current := ""
var channels := BpStateChannels.new()

var _host: Control
var _status: Label
var _tabs: TabBar
var _code: CodeEdit
var _states_box: VBoxContainer
var _state_rows := {}
var _compile_queued := false
var _autosave := true
var _time := 0.0
var _test_deform_box: CheckBox
## Размер карт (экспорт PBR-карт и .glb).
var _maps_size := 1024


## lang: "ru" | "uk" | "en". autosave: писать проекты на диск после изменений и читать сохранённые.
## pack: набор примеров, если проектов нет.
func setup(p_lang: String = "ru", autosave: bool = true, pack: String = "mudRoad") -> void:
	lang = p_lang.substr(0, 2)
	_autosave = autosave
	registry = BpMaterial.registry()
	BpMaterial.resolver = resolve
	var dicts: Array = []
	match lang:
		"ru":
			dicts = [RU, BpMaterialAppLocaleRu.DICT, BpMaterialLocaleRu.DICT, BpGlslLocaleRu.DICT]
		"uk":
			dicts = [UK, BpMaterialAppLocaleUk.DICT, BpMaterialLocaleUk.DICT, BpGlslLocaleUk.DICT]
		_:
			dicts = [BpMaterialAppLocaleEn.DICT]
	text = BpText.new(dicts + BpText.editor_dictionaries(lang))
	_refresh_images()
	_build()
	if _autosave:
		_load_saved()
	if projects.is_empty():
		open_pack(pack)
	else:
		var best := ""
		for id in projects:
			if best == "" or projects[id].get("updatedAt", 0) > projects[best].get("updatedAt", 0):
				best = id
		open(best)


# ---------------------------------------------------------------------------- проекты

## Проект по имени (null - нет такого).
func project_by_name(project_name: String) -> Variant:
	for id in projects:
		if projects[id]["name"] == project_name:
			return projects[id]
	return null


## Другие проекты для компилятора: { kind, blueprint }.
func resolve(project_name: String) -> Variant:
	var bp: Variant = project_by_name(project_name)
	if bp == null:
		return null
	return {"kind": BpMaterial.graph_kind(bp), "blueprint": bp}


## Имя, которого нет у других проектов: «Шейдер», «Шейдер 2»…
func free_name(base: String, except: String = "") -> String:
	var taken := {}
	for id in projects:
		if id != except:
			taken[projects[id]["name"]] = true
	if not taken.has(base):
		return base
	var i := 2
	while taken.has("%s %d" % [base, i]):
		i += 1
	return "%s %d" % [base, i]


## Добавить проект (граф) и открыть его.
func add_project(bp: Dictionary, show: bool = true) -> String:
	bp = BpSchema.normalize_blueprint(bp, registry)
	bp["type"] = BpMaterial.TYPE
	bp["id"] = BpSchema.uid("bp")
	bp["name"] = free_name(bp["name"])
	projects[bp["id"]] = bp
	_save_project(bp)
	if show:
		open(bp["id"])
	return bp["id"]


## Открыть набор примеров: все его проекты (имена - на языке интерфейса, ссылки - следом), последний активен.
func open_pack(pack: String) -> void:
	var path := PACKS_DIR.path_join(pack + ".json")
	var items: Variant = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null
	if not (items is Array):
		return
	# имена набора -> свободные имена на языке интерфейса
	var rename := {}
	for p in items:
		var want: String = p.get("names", {}).get(lang, p["name"])
		var existing: Variant = project_by_name(want)
		rename[p["name"]] = want if existing == null else free_name(want)
	var last_id := ""
	for p in items:
		var bp: Dictionary = p["blueprint"].duplicate(true)
		bp["name"] = rename[p["name"]]
		for n in bp["nodes"]:
			var props: Variant = n.get("props")
			if props is Dictionary:
				# каналы, названные по проекту-состоянию, переименовываются вместе с ним (наборы целей ссылаются на них)
				for k in ["shader", "state", "preview", "channel"]:
					if props.get(k) is String and rename.has(props[k]):
						props[k] = rename[props[k]]
		var pv: Variant = p.get("preview")
		if pv is Dictionary:
			pv = pv.duplicate(true)
			if pv.get("states") is Dictionary:
				var st := {}
				for k in pv["states"]:
					st[rename.get(k, k)] = pv["states"][k]
				pv["states"] = st
			if pv.get("statePresets") is Array:
				for pr in pv["statePresets"]:
					var t := {}
					for k in pr.get("targets", {}):
						t[rename.get(k, k)] = pr["targets"][k]
					pr["targets"] = t
			bp["preview"] = pv
		bp["id"] = BpSchema.uid("bp")
		bp["type"] = BpMaterial.TYPE
		bp = BpSchema.normalize_blueprint(bp, registry)
		projects[bp["id"]] = bp
		_save_project(bp)
		last_id = bp["id"]
	open(last_id)
	for e in PACKS:
		if e[0] == pack:
			_status.text = text.t("app.packOpened", "Example opened: %s", [text.t(e[1], pack)])


## Открыть проект в редакторе.
func open(id: String) -> void:
	if not projects.has(id):
		return
	_store_channels()
	current = id
	if editor != null:
		_host.remove_child(editor)
		editor.queue_free()
	editor = BpEditor.new()
	editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_host.add_child(editor)
	_host.move_child(editor, 0)
	editor.setup(projects[id], registry, {"text": text, "extensions": [_extension()]})
	editor.changed.connect(func(bp: Dictionary) -> void:
		var renamed: bool = projects.has(current) and projects[current]["name"] != bp["name"]
		projects[current] = bp
		if renamed:
			_refresh_tabs()
		_queue_compile())
	channels = BpStateChannels.new()
	# следы проекта - заново в карту
	var pv: Variant = projects[id].get("preview")
	preview.deform.replay(BpDeformMap.revive(pv.get("strokes") if pv is Dictionary else null))
	_refresh_tabs()
	_compile_now()
	await get_tree().process_frame
	if is_instance_valid(editor):
		editor.view.fit()


## Удалить открытый проект.
func delete_current() -> void:
	if projects.size() <= 1:
		return
	var path := SAVE_DIR.path_join("%s.json" % BpGlsl.ident(current))
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	projects.erase(current)
	current = ""
	open(projects.keys()[-1])


## Результат компиляции открытого проекта.
func compile_current(for_export: bool = false) -> Dictionary:
	var bp := editor.state.to_json()
	var options := {
		"title": func(def: Dictionary, node: Dictionary) -> String: return text.node_title(def, node["type"]),
		"resolve": resolve, "preview_light": not for_export, "with_bake": not for_export,
		"testDeform": not for_export and test_deform(),
	}
	# проекция просмотра вместо настройки «Вывода материала» (сам граф не меняется)
	var pv: Variant = projects.get(current, {}).get("preview")
	var proj: Variant = pv.get("projection") if pv is Dictionary else null
	if not for_export and proj in ["uv", "triplanar", "biplanar"]:
		options["projection"] = proj
	return BpMaterial.compile(bp, registry, options)


## «Следы на любом материале» (просмотр вдавливает карту в готовую поверхность материала без своих узлов
## деформации); по умолчанию включено, как в вебе.
func test_deform() -> bool:
	var pv: Variant = projects.get(current, {}).get("preview")
	return not (pv is Dictionary and pv.get("testDeform") == false)


## Имя проекта как имя файла: буквы любого языка остаются, пробелы и запрещённые знаки - `_`.
static func file_name(project_name: String) -> String:
	var s := project_name.strip_edges().validate_filename().replace(" ", "_")
	return s if s != "" else "material"


## Записать открытый проект; возвращает путь.
func save() -> String:
	_store_channels()
	return _save_project(projects[current], true)


## Записать шейдер Godot открытого проекта; возвращает путь.
func export_shader() -> String:
	DirAccess.make_dir_recursive_absolute(SAVE_DIR)
	var r := compile_current(true)
	var path := SAVE_DIR.path_join("%s.gdshader" % file_name(projects[current]["name"]))
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(r["code"])
	f.close()
	return path


func _save_project(bp: Dictionary, force: bool = false) -> String:
	if not _autosave and not force:
		return ""
	DirAccess.make_dir_recursive_absolute(SAVE_DIR)
	bp["updatedAt"] = int(Time.get_unix_time_from_system())
	var path := SAVE_DIR.path_join("%s.json" % BpGlsl.ident(bp["id"]))
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(BpSchema.stringify(bp, " "))
	f.close()
	return path


func _load_saved() -> void:
	if not DirAccess.dir_exists_absolute(SAVE_DIR):
		return
	for f in DirAccess.get_files_at(SAVE_DIR):
		if f.ends_with(".json"):
			var bp: Variant = BpSchema.parse(FileAccess.get_file_as_string(SAVE_DIR.path_join(f)), registry)
			if bp is Dictionary and BpMaterial.is_material(bp):
				projects[bp["id"]] = bp


## Каналы состояний открытого проекта -> его настройки просмотра (цели и скорости запоминаются).
func _store_channels() -> void:
	if current == "" or not projects.has(current) or channels.items.is_empty():
		return
	var pv: Variant = projects[current].get("preview")
	var st: Dictionary = pv["states"].duplicate() if pv is Dictionary and pv.get("states") is Dictionary else {}
	st.merge(channels.settings(), true)
	_patch_preview("states", st)


## Поле настроек просмотра открытого проекта без шага отмены (цели каналов, штрихи следов): и в проекте, и в графе
## редактора - иначе следующая правка графа принесла бы старое.
func _patch_preview(key: String, value: Variant) -> void:
	for bp in [projects.get(current), editor.state.bp if editor != null else null]:
		if bp is Dictionary:
			if not (bp.get("preview") is Dictionary):
				bp["preview"] = {}
			bp["preview"][key] = value


# ---------------------------------------------------------------------------- построение

func _build() -> void:
	add_theme_constant_override("separation", 0)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 6)
	add_child(bar)
	var examples := MenuButton.new()
	examples.text = text.t("app.examples", "Examples…")
	examples.flat = false
	examples.tooltip_text = text.t("app.examplesTip", "")
	for i in PACKS.size():
		examples.get_popup().add_item(text.t(PACKS[i][1], PACKS[i][0]), i)
	examples.get_popup().id_pressed.connect(func(i: int) -> void: open_pack(PACKS[i][0]))
	bar.add_child(examples)
	_button(bar, text.t("app.newMaterial", "New material"), func() -> void: _new_project("new_material", text.t("app.newProjectName", "Material")))
	_button(bar, text.t("app.newState", "New state"), func() -> void: _new_project("new_state", text.t("app.newStateName", "State")))
	_button(bar, text.t("app.save", "Save"), func() -> void: _status.text = text.t("app.saved", "Saved: %s", [ProjectSettings.globalize_path(save())]))
	_button(bar, text.t("app.export", "Export .gdshader"), func() -> void:
		_status.text = text.t("app.exported", "Shader written: %s", [ProjectSettings.globalize_path(export_shader())]))
	_button(bar, text.t("app.addTexture", "Add images…"), _pick_image)
	var del := _button(bar, "✕", _ask_delete)
	del.tooltip_text = text.t("app.deleteProjectTip", "Delete the project")
	_status = Label.new()
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.clip_text = true
	_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	bar.add_child(_status)

	_tabs = TabBar.new()
	_tabs.clip_tabs = true
	_tabs.tab_changed.connect(func(i: int) -> void:
		var id: Variant = _tabs.get_tab_metadata(i)
		if id is String and id != current:
			open(id))
	add_child(_tabs)

	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(split)
	_host = split
	var side := VBoxContainer.new()
	side.custom_minimum_size.x = 400
	split.add_child(side)
	var title := Label.new()
	title.text = "  " + text.t("app.preview", "Preview")
	side.add_child(title)
	var square := AspectRatioContainer.new()
	square.ratio = 1.0
	square.stretch_mode = AspectRatioContainer.STRETCH_WIDTH_CONTROLS_HEIGHT
	square.alignment_vertical = AspectRatioContainer.ALIGNMENT_BEGIN
	side.add_child(square)
	preview = BpMaterialPreview.new()
	preview.custom_minimum_size = Vector2(380, 380)
	preview.errors_changed.connect(_on_preview_errors)
	preview.stroke_finished.connect(func() -> void:
		_patch_preview("strokes", preview.deform.strokes.duplicate(true))
		_save_project(projects[current]))
	square.add_child(preview)
	side.add_child(_deform_panel())
	var states_title := Label.new()
	states_title.text = "  " + text.t("app.states", "States")
	side.add_child(states_title)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	side.add_child(scroll)
	_states_box = VBoxContainer.new()
	_states_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_states_box)


## Инструменты следов под просмотром: камера, следы ног, колёс, колея, вмятина, копать, разгладить; глубина,
## валик, размер следующего штриха; отменить штрих, очистить; следы на любом материале.
func _deform_panel() -> Control:
	var box := VBoxContainer.new()
	var tools := HFlowContainer.new()
	box.add_child(tools)
	var group := ButtonGroup.new()
	var items := [["orbit", "✥", "app.toolOrbit"], ["boots", "👣", "app.toolBoots"], ["tyres", "⛟", "app.toolTyres"], ["rut", "═", "app.toolRut"],
		["dent", "◉", "app.toolDent"], ["dig", "⛏", "app.toolDig"], ["smooth", "≈", "app.toolSmooth"]]
	for it in items:
		var b := Button.new()
		b.text = it[1]
		b.tooltip_text = text.t(it[2], it[0])
		b.toggle_mode = true
		b.button_group = group
		b.button_pressed = it[0] == "orbit"
		var id: String = it[0]
		b.pressed.connect(func() -> void: preview.tool = id)
		tools.add_child(b)
	var undo := Button.new()
	undo.text = "↶"
	undo.tooltip_text = text.t("app.deformUndo", "Undo stroke")
	undo.pressed.connect(func() -> void:
		preview.deform.undo()
		_patch_preview("strokes", preview.deform.strokes.duplicate(true))
		_save_project(projects[current]))
	tools.add_child(undo)
	var clear := Button.new()
	clear.text = "⌫"
	clear.tooltip_text = text.t("app.deformClear", "Clear")
	clear.pressed.connect(func() -> void:
		preview.deform.clear()
		_patch_preview("strokes", [])
		_save_project(projects[current]))
	tools.add_child(clear)
	var row := HFlowContainer.new()
	box.add_child(row)
	for k in [["depth", "app.deformDepth", 0.5, 30.0, 0.5, 100.0], ["rim", "app.deformRim", 0.0, 1.5, 0.05, 1.0], ["size", "app.deformSize", 0.2, 3.0, 0.05, 1.0]]:
		var lab := Label.new()
		lab.text = text.t(k[1], k[0])
		lab.modulate.a = 0.75
		row.add_child(lab)
		var sb := SpinBox.new()
		sb.min_value = k[2]
		sb.max_value = k[3]
		sb.step = k[4]
		var scale: float = k[5]
		var key: String = k[0]
		sb.value = float(preview.deform_settings[key]) * scale
		sb.value_changed.connect(func(v: float) -> void: preview.deform_settings[key] = v / scale)
		row.add_child(sb)
	var any := CheckBox.new()
	any.text = text.t("app.testDeform", "Prints on any material")
	any.button_pressed = true
	any.toggled.connect(func(on: bool) -> void:
		_patch_preview("testDeform", on)
		_compile_now())
	box.add_child(any)
	var hint := Label.new()
	hint.text = text.t("app.deformHintMesh", "")
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.modulate.a = 0.6
	hint.add_theme_font_size_override("font_size", 12)
	box.add_child(hint)
	_test_deform_box = any
	return box


func _button(bar: Control, caption: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = caption
	b.pressed.connect(action)
	bar.add_child(b)
	return b


func _new_project(file: String, project_name: String) -> void:
	var bp: Variant = JSON.parse_string(FileAccess.get_file_as_string(PACKS_DIR.path_join(file + ".json")))
	if bp is Dictionary:
		bp["name"] = project_name
		bp["preview"] = {"mesh": "ground", "spin": false}
		add_project(bp)


func _ask_delete() -> void:
	if projects.size() <= 1:
		return
	var dialog := ConfirmationDialog.new()
	dialog.dialog_text = text.t("app.deleteProjectAsk", "Delete the project \"%s\"? This cannot be undone.", [projects[current]["name"]])
	dialog.ok_button_text = text.t("app.delete", "Delete")
	dialog.cancel_button_text = text.t("app.confirmNo", "Cancel")
	dialog.confirmed.connect(func() -> void:
		delete_current()
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered()


func _refresh_tabs() -> void:
	var ids: Array = projects.keys()
	ids.sort_custom(func(a: String, b: String) -> bool: return str(projects[a]["name"]).naturalnocasecmp_to(str(projects[b]["name"])) < 0)
	_tabs.set_block_signals(true)
	_tabs.clear_tabs()
	for id in ids:
		var bp: Dictionary = projects[id]
		var mark := "◆ " if BpMaterial.graph_kind(bp) == "state" else ""
		_tabs.add_tab(mark + str(bp["name"]))
		_tabs.set_tab_metadata(_tabs.tab_count - 1, id)
		if id == current:
			_tabs.current_tab = _tabs.tab_count - 1
	_tabs.set_block_signals(false)
	# подсказки узлов «Шейдер», «Применить состояние», «Вывод состояния» - имена проектов
	BpMaterialNodes.shader_options.clear()
	BpMaterialNodes.state_options.clear()
	for id in ids:
		var opt := {"value": projects[id]["name"]}
		if BpMaterial.graph_kind(projects[id]) == "state":
			BpMaterialNodes.state_options.append(opt)
		elif id != current:
			BpMaterialNodes.shader_options.append(opt)


func _pick_image() -> void:
	var dialog := FileDialog.new()
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILES
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.filters = PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp ; Images"])
	dialog.files_selected.connect(func(paths: PackedStringArray) -> void:
		for p in paths:
			BpTextureLibrary.add_file(p)
		_refresh_images()
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered_ratio(0.6)


func _refresh_images() -> void:
	BpGlslNodes.image_options.clear()
	for n in BpTextureLibrary.names():
		BpGlslNodes.image_options.append({"value": n})


# -------------------------------------------------------------------------- компиляция

func _queue_compile() -> void:
	if _compile_queued:
		return
	_compile_queued = true
	_compile_deferred.call_deferred()


func _compile_deferred() -> void:
	_compile_queued = false
	if is_instance_valid(editor):
		_compile_now()


func _compile_now() -> void:
	last = compile_current()
	var bp: Dictionary = projects[current]
	preview.set_options(BpMaterialPreview.options_of(bp.get("preview")))
	if not last["hasErrors"]:
		preview.projected = last["parts"]["projection"] != null
		preview.set_code(last["code"], last["textures"], last["bake_code"])
	var pv: Variant = bp.get("preview")
	if _test_deform_box != null:
		_test_deform_box.set_pressed_no_signal(test_deform())
	channels.sync(last["states"], BpStateChannels.revive(pv.get("states") if pv is Dictionary else null))
	_build_states()
	_status.text = ""
	_save_project(bp)
	if _code != null and _code.is_visible_in_tree():
		_show_code()


func _process(delta: float) -> void:
	if preview == null:
		return
	_time += delta
	channels.update(delta, _time)
	for c in channels.list():
		preview.set_param("uState_" + c["id"], c["value"])
		preview.set_param("uTrend_" + c["id"], c["trend"])
		var row: Variant = _state_rows.get(c["name"])
		if row != null:
			row["value"].text = "%s %d%%" % ["▲" if c["trend"] > 0 else "▼", int(round(c["value"] * 100))]


## Панель состояний: на канал - цель, нарастание и спад; кнопки наборов целей проекта.
func _build_states() -> void:
	for c in _states_box.get_children():
		c.queue_free()
	_state_rows.clear()
	if channels.items.is_empty():
		var empty := Label.new()
		empty.text = text.t("app.statesEmpty", "")
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		empty.modulate.a = 0.7
		_states_box.add_child(empty)
		return
	var pv: Variant = projects[current].get("preview")
	var presets: Array = pv.get("statePresets", []) if pv is Dictionary and pv.get("statePresets") is Array else []
	if not presets.is_empty():
		var flow := HFlowContainer.new()
		_states_box.add_child(flow)
		for pr in presets:
			var b := Button.new()
			var label: String = pr.get("label", "")
			b.text = text.t(label, label)
			var targets: Dictionary = pr.get("targets", {})
			b.pressed.connect(func() -> void:
				for c in channels.list():
					channels.set_setting(c["name"], "target", float(targets.get(c["name"], 0.0)))
				_sync_sliders())
			flow.add_child(b)
	for c in channels.list():
		var name: String = c["name"]
		var head := HBoxContainer.new()
		var lab := Label.new()
		lab.text = name
		lab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(lab)
		var value := Label.new()
		value.tooltip_text = text.t("app.stateValueTip", "")
		value.mouse_filter = Control.MOUSE_FILTER_PASS
		head.add_child(value)
		var auto := CheckBox.new()
		auto.text = text.t("app.stateAuto", "Auto")
		auto.tooltip_text = text.t("app.stateAutoTip", "")
		auto.button_pressed = c["auto"]
		auto.toggled.connect(func(on: bool) -> void: channels.set_setting(name, "auto", on))
		head.add_child(auto)
		var snap := Button.new()
		snap.text = "⇥"
		snap.tooltip_text = text.t("app.stateSnap", "Jump to the target")
		snap.pressed.connect(func() -> void: channels.snap(name, channels.items[name]["target"]))
		head.add_child(snap)
		_states_box.add_child(head)
		var target := _slider_row(text.t("app.stateTarget", "Target"), 0, 1, 0.01, c["target"], func(v: float) -> void: channels.set_setting(name, "target", v))
		var up := _slider_row(text.t("app.stateUp", "Rise, s"), 0, 120, 1, c["up"], func(v: float) -> void: channels.set_setting(name, "up", v))
		var down := _slider_row(text.t("app.stateDown", "Fall, s"), 0, 120, 1, c["down"], func(v: float) -> void: channels.set_setting(name, "down", v))
		_state_rows[name] = {"value": value, "target": target, "up": up, "down": down}


func _slider_row(caption: String, lo: float, hi: float, step: float, v: float, on_change: Callable) -> HSlider:
	var row := HBoxContainer.new()
	var lab := Label.new()
	lab.text = caption
	lab.custom_minimum_size.x = 130
	lab.modulate.a = 0.75
	row.add_child(lab)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = v
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var num := Label.new()
	num.custom_minimum_size.x = 36
	num.text = str(v)
	s.value_changed.connect(func(x: float) -> void:
		num.text = str(x)
		on_change.call(x))
	row.add_child(s)
	row.add_child(num)
	_states_box.add_child(row)
	return s


func _sync_sliders() -> void:
	for c in channels.list():
		var row: Variant = _state_rows.get(c["name"])
		if row != null:
			row["target"].set_value_no_signal(c["target"])
			row["target"].value_changed.emit(c["target"])


func _on_preview_errors(errors: Array) -> void:
	if errors.is_empty():
		return
	var e: Dictionary = errors[0]
	var node := BpMaterial.node_at_line(last.get("code", ""), e["line"])
	var where: String = "%d" % e["line"]
	if node != "":
		where += " (%s)" % node
	_status.text = text.t("app.godotError", "Godot error at line %s: %s", [where, e["message"]])
	if _code != null and _code.is_visible_in_tree():
		_show_code()


func _show_code() -> void:
	var code: String = last.get("code", "")
	if _code.text != code:
		_code.text = code
	for i in _code.get_line_count():
		_code.set_line_background_color(i, Color(0, 0, 0, 0))
	for e in preview.errors:
		var l: int = e["line"] - 1
		if l >= 0 and l < _code.get_line_count():
			_code.set_line_background_color(l, Color(0.6, 0.15, 0.15, 0.45))


# ----------------------------------------------------------------------- расширение редактора

func _extension() -> Dictionary:
	return {
		"name": "material",
		"badge": func(ed: BpEditor) -> String:
			return text.t("app.kindState", "State") if BpMaterial.graph_kind(ed.state.bp) == "state" else text.t("app.kindMaterial", "Material"),
		"tabs": func(ed: BpEditor) -> Array:
			_code = CodeEdit.new()
			_code.editable = false
			_code.gutters_draw_line_numbers = true
			_code.add_theme_font_size_override("font_size", 13)
			_code.gui_input.connect(func(ev: InputEvent) -> void:
				if ev is InputEventMouseButton and ev.double_click:
					var id := BpMaterial.node_at_line(_code.text, _code.get_caret_line() + 1)
					if id != "" and ed.state.node(id) != null:
						ed.set_tab("graph")
						ed.view.focus_node(id))
			return [{"id": "code", "title": text.t("app.code", "Code"), "control": _code, "update": _show_code}],
		"nodePanel": func(ed: BpEditor, n: Dictionary, _def: Dictionary) -> Array:
			var box := CheckBox.new()
			box.text = text.t("ui.shaderDisabled", "Disabled (its outputs read as 0)")
			box.button_pressed = n.get("disabled", false)
			var id: String = n["id"]
			box.toggled.connect(func(on: bool) -> void: ed.state.set_node_flags(id, {"disabled": on}))
			return [box],
		"graphPanel": func(ed: BpEditor) -> Array:
			return _preview_panel(ed),
	}


## Настройки просмотра проекта (поле `preview` графа).
func _preview_panel(ed: BpEditor) -> Array:
	var p := BpMaterialPreview.options_of(ed.state.bp.get("preview"))
	var set_preview := func(k: String, v: Variant) -> void:
		var q: Dictionary = ed.state.bp.get("preview", {}).duplicate(true) if ed.state.bp.get("preview") is Dictionary else {}
		q[k] = v
		ed.state.set_meta_fields({"preview": q})
	var out: Array = []
	var head := Label.new()
	head.text = text.t("app.previewMesh", "Preview mesh")
	head.modulate.a = 0.75
	out.append(head)
	var mesh := OptionButton.new()
	var names := {"sphere": "app.sphere", "cube": "app.cube", "plane": "app.plane", "ground": "app.ground", "block": "app.block", "trunk": "app.trunk", "imported": "app.mesh"}
	for i in BpMaterialPreview.MESHES.size():
		var m: String = BpMaterialPreview.MESHES[i]
		mesh.add_item(text.t(names[m], m.capitalize()), i)
		if m == p["mesh"]:
			mesh.select(i)
	mesh.item_selected.connect(func(i: int) -> void: set_preview.call("mesh", BpMaterialPreview.MESHES[i]))
	out.append(mesh)
	var proj_head := Label.new()
	proj_head.text = text.t("app.projection", "Projection")
	proj_head.tooltip_text = text.t("app.projectionTip", "")
	proj_head.mouse_filter = Control.MOUSE_FILTER_PASS
	proj_head.modulate.a = 0.75
	out.append(proj_head)
	var proj := OptionButton.new()
	var projs := [["material", "app.projectionMaterial"], ["uv", "app.projectionUv"], ["triplanar", "app.projectionTriplanar"], ["biplanar", "app.projectionBiplanar"]]
	var cur: Variant = ed.state.bp.get("preview", {}).get("projection", "material") if ed.state.bp.get("preview") is Dictionary else "material"
	for i in projs.size():
		proj.add_item(text.t(projs[i][1], projs[i][0]), i)
		if projs[i][0] == cur:
			proj.select(i)
	proj.item_selected.connect(func(i: int) -> void: set_preview.call("projection", projs[i][0]))
	out.append(proj)
	out.append_array(_mesh_panel(ed, p))
	var view_head := Label.new()
	view_head.text = text.t("app.view", "Show")
	view_head.tooltip_text = text.t("app.viewTip", "")
	view_head.mouse_filter = Control.MOUSE_FILTER_PASS
	view_head.modulate.a = 0.75
	out.append(view_head)
	var view := OptionButton.new()
	for i in BpMaterialPreview.VIEWS.size():
		var v: String = BpMaterialPreview.VIEWS[i]
		view.add_item(text.t("app.view" + v.capitalize(), v.capitalize()), i)
		if v == p["view"]:
			view.select(i)
	view.item_selected.connect(func(i: int) -> void: set_preview.call("view", BpMaterialPreview.VIEWS[i]))
	out.append(view)
	for k in [["spin", "app.spin", "Spin"], ["background", "app.skyBackground", "Sky behind the mesh"], ["lowres", "app.lowres", "Low resolution"]]:
		var box := CheckBox.new()
		box.text = text.t(k[1], k[2])
		box.button_pressed = p[k[0]]
		var key: String = k[0]
		box.toggled.connect(func(on: bool) -> void: set_preview.call(key, on))
		out.append(box)
	for k in [["sunAzimuth", "app.sunAzimuth", 0, 360, 1], ["sunElevation", "app.sunElevation", -5, 90, 1], ["sunIntensity", "app.sunStrength", 0, 3, 0.05],
			["skyIntensity", "app.skyLight", 0, 3, 0.05], ["exposure", "app.exposure", 0.1, 4, 0.05]]:
		var lab := Label.new()
		lab.text = text.t(k[1], k[0])
		lab.modulate.a = 0.75
		out.append(lab)
		var s := HSlider.new()
		s.min_value = k[2]
		s.max_value = k[3]
		s.step = k[4]
		s.value = p[k[0]]
		var key: String = k[0]
		# просмотр - сразу, в граф - по отпусканию (одна отмена на движение)
		s.value_changed.connect(func(v: float) -> void: preview.set_options({key: v}))
		s.drag_ended.connect(func(changed: bool) -> void:
			if changed:
				set_preview.call(key, s.value))
		out.append(s)
	out.append_array(_relief_panel(ed, p))
	return out


## «Сетка»: импортированные меши (выбрать, удалить, добавить OBJ / glTF), экспорт .glb / .obj, счётчик.
func _mesh_panel(ed: BpEditor, p: Dictionary) -> Array:
	var out: Array = []
	var head := Label.new()
	head.text = text.t("app.mesh", "Mesh")
	head.modulate.a = 0.75
	out.append(head)
	var row := HBoxContainer.new()
	var pick := OptionButton.new()
	pick.tooltip_text = text.t("app.meshPick", "")
	pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pick.clip_text = true
	var names := BpMaterialMeshIO.names()
	if names.is_empty():
		pick.add_item(text.t("app.meshNone", "— none imported —"))
		pick.disabled = true
	for i in names.size():
		pick.add_item(names[i], i)
		if p["mesh"] == "imported" and names[i] == p["importedMesh"]:
			pick.select(i)
	pick.item_selected.connect(func(i: int) -> void:
		if i < names.size():
			ed.state.set_meta_fields({"preview": _preview_with({"mesh": "imported", "importedMesh": names[i]})}))
	row.add_child(pick)
	var del := Button.new()
	del.text = "×"
	del.tooltip_text = text.t("app.meshRemove", "Remove the mesh")
	del.disabled = names.is_empty()
	del.pressed.connect(func() -> void:
		if pick.selected >= 0 and pick.selected < names.size():
			BpMaterialMeshIO.remove(names[pick.selected])
			preview.forget_mesh(names[pick.selected])
			ed.state.set_meta_fields({"preview": _preview_with({"mesh": "sphere", "importedMesh": ""})}))
	row.add_child(del)
	out.append(row)
	var add := Button.new()
	add.text = text.t("app.meshImport", "Add mesh (OBJ / glTF)…")
	add.tooltip_text = text.t("app.meshImportTip", "")
	add.pressed.connect(func() -> void:
		var dialog := FileDialog.new()
		dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		dialog.access = FileDialog.ACCESS_FILESYSTEM
		dialog.filters = PackedStringArray(["*.obj, *.glb, *.gltf ; OBJ / glTF"])
		dialog.file_selected.connect(func(path: String) -> void:
			var err := import_mesh(path)
			if err != "":
				_status.text = err
			dialog.queue_free())
		dialog.canceled.connect(dialog.queue_free)
		add_child(dialog)
		dialog.popup_centered_ratio(0.6))
	out.append(add)
	var ex := HBoxContainer.new()
	for f in [["glb", "app.meshExportGlb"], ["obj", "app.meshExportObj"]]:
		var b := Button.new()
		b.text = text.t(f[1], f[0])
		b.tooltip_text = text.t("app.meshExportTip", "")
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var fmt: String = f[0]
		b.pressed.connect(func() -> void:
			var path: String = await export_mesh(fmt, _maps_size)
			_status.text = text.t("app.meshWritten", "Mesh written: %s", [ProjectSettings.globalize_path(path)]))
		ex.add_child(b)
	out.append(ex)
	var m: Mesh = preview.current_mesh()
	if m != null:
		var stats := Label.new()
		var a := m.surface_get_arrays(0)
		stats.text = text.t("app.meshStats", "%s vertices · %s triangles", [a[Mesh.ARRAY_VERTEX].size(), a[Mesh.ARRAY_INDEX].size() / 3])
		stats.modulate.a = 0.6
		stats.add_theme_font_size_override("font_size", 12)
		out.append(stats)
	return out


## «Рельеф (3D)»: метод параллакса, глубина, шаги, самозатенение; экспорт PBR-карт.
func _relief_panel(ed: BpEditor, p: Dictionary) -> Array:
	var relief: Dictionary = p["relief"]
	var set_relief := func(k: String, v: Variant) -> void:
		var q: Dictionary = ed.state.bp.get("preview", {}).duplicate(true) if ed.state.bp.get("preview") is Dictionary else {}
		var r: Dictionary = q.get("relief", {}) if q.get("relief") is Dictionary else {}
		r.merge(relief, false)
		r[k] = v
		q["relief"] = r
		ed.state.set_meta_fields({"preview": q})
	var out: Array = []
	out.append(HSeparator.new())
	var head := Label.new()
	head.text = text.t("app.relief", "Relief (3D)")
	head.tooltip_text = text.t("app.reliefTip", "")
	head.mouse_filter = Control.MOUSE_FILTER_PASS
	out.append(head)
	var surface: bool = last.get("surface", false)
	if not surface:
		var note := Label.new()
		note.text = text.t("app.mapsNeedSurface", "")
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		note.modulate.a = 0.7
		out.append(note)
		return out
	var lab := Label.new()
	lab.text = text.t("app.reliefMode", "Parallax")
	lab.modulate.a = 0.75
	out.append(lab)
	var mode := OptionButton.new()
	var modes := ["app.reliefOff", "app.reliefOffset", "app.reliefSteep", "app.reliefPom", "app.reliefRelief"]
	for i in modes.size():
		mode.add_item(text.t(modes[i], modes[i]), i)
	mode.select(clampi(int(relief["mode"]), 0, 4))
	mode.item_selected.connect(func(i: int) -> void: set_relief.call("mode", i))
	out.append(mode)
	for k in [["depth", "app.reliefDepth", 0.5, 20.0, 0.5, 100.0], ["steps", "app.reliefSteps", 8.0, 96.0, 1.0, 1.0]]:
		var l := Label.new()
		l.text = text.t(k[1], k[0])
		l.modulate.a = 0.75
		out.append(l)
		var sb := SpinBox.new()
		sb.min_value = k[2]
		sb.max_value = k[3]
		sb.step = k[4]
		var scale: float = k[5]
		sb.value = float(relief[k[0]]) * scale
		var key: String = k[0]
		sb.value_changed.connect(func(v: float) -> void: set_relief.call(key, v / scale if scale != 1.0 else int(v)))
		out.append(sb)
	var shadow := CheckBox.new()
	shadow.text = text.t("app.reliefShadow", "Self-shadowing")
	shadow.button_pressed = relief["shadow"]
	shadow.toggled.connect(func(on: bool) -> void: set_relief.call("shadow", on))
	out.append(shadow)
	var row := HBoxContainer.new()
	var size := OptionButton.new()
	size.tooltip_text = text.t("app.mapsSizeTip", "")
	for v in [512, 1024, 2048, 4096]:
		size.add_item("%d²" % v, v)
	size.select([512, 1024, 2048, 4096].find(_maps_size))
	size.item_selected.connect(func(i: int) -> void: _maps_size = size.get_item_id(i))
	row.add_child(size)
	var b := Button.new()
	b.text = text.t("app.exportMaps", "Export PBR maps")
	b.tooltip_text = text.t("app.exportMapsTip", "")
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.pressed.connect(func() -> void:
		_status.text = text.t("app.mapsBaking", "Baking maps…")
		var path: String = await export_maps(size.get_selected_id())
		_status.text = text.t("app.mapsWritten", "Maps written: %s", [ProjectSettings.globalize_path(path)]))
	row.add_child(b)
	out.append(row)
	return out


## PBR-карты открытого проекта (запечены на земле 4 м: UV 0..1, состояния - как сейчас) в ZIP:
## <имя>_albedo / normal / height / roughness / ao / metallic .png. Возвращает путь.
func export_maps(size: int = 1024) -> String:
	DirAccess.make_dir_recursive_absolute(SAVE_DIR)
	var ident := file_name(projects[current]["name"])
	var path := SAVE_DIR.path_join("%s_maps.zip" % ident)
	var baker := preview.baker
	baker.set_mesh(BpMaterialMeshes.make("ground"), Transform3D(Basis(Vector3.RIGHT, -PI / 2), Vector3.ZERO))
	var zip := ZIPPacker.new()
	if zip.open(path) != OK:
		return ""
	for ch in ["albedo", "normal", "height", "roughness", "ao", "metallic"]:
		var img: Image = await baker.bake_image(ch, size)
		zip.start_file("%s_%s.png" % [ident, ch])
		zip.write_file(img.save_png_to_buffer())
		zip.close_file()
	zip.close()
	preview.set_options({})
	return path


## Меш просмотра таким, как его формирует материал (следы - сдвигом по нормали на CPU, как путь «CPU» веба), в
## <папка данных BpPaths>/materials: .glb - с картами (цвет, нормали, затенение-шероховатость-металл) в UV меша, .obj - геометрия.
func export_mesh(format: String, size: int = 1024) -> String:
	DirAccess.make_dir_recursive_absolute(SAVE_DIR)
	var ident := file_name(projects[current]["name"])
	var path := SAVE_DIR.path_join("%s.%s" % [ident, format])
	var mesh: Mesh = preview.current_mesh()
	var kind: String = preview.options["mesh"]
	var d := BpMaterialMeshIO.displaced(mesh, preview.deform, kind == "ground" or kind == "block")
	if format == "obj":
		return path if BpMaterialMeshIO.write_obj(d, path, ident) == OK else ""
	var maps := {}
	preview.baker.set_mesh(mesh, Transform3D.IDENTITY)
	for ch in ["albedo", "normal", "orm"]:
		maps[ch] = await preview.baker.bake_image(ch, size)
	preview.set_options({})
	return path if BpMaterialMeshIO.write_glb(d, maps, path, ident) == OK else ""


## Добавить меш из файла в библиотеку и показать его; "" или текст ошибки.
func import_mesh(path: String) -> String:
	var r := BpMaterialMeshIO.import_file(path)
	if r.has("error"):
		return text.t("app.meshBad", "Could not read the mesh: %s", [text.t("app.meshBad_" + r["error"], r["error"])])
	var name := BpMaterialMeshIO.store(path.get_file().get_basename(), r["mesh"])
	preview.forget_mesh(name)
	editor.state.set_meta_fields({"preview": _preview_with({"mesh": "imported", "importedMesh": name})})
	return ""


func _preview_with(patch: Dictionary) -> Dictionary:
	var q: Dictionary = editor.state.bp.get("preview", {}).duplicate(true) if editor.state.bp.get("preview") is Dictionary else {}
	q.merge(patch, true)
	return q
