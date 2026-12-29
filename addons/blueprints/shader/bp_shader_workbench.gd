@tool
class_name BpShaderWorkbench
extends VBoxContainer
## Рабочее место семейства «шейдер»: панель (примеры, новый, открыть, сохранить, экспорт .gdshader, картинка),
## редактор графа с вкладкой кода и живой просмотр. Граф сохраняется в <папка данных BpPaths>/shaders/<id>.json после каждого
## изменения; экспорт пишет <папка данных BpPaths>/shaders/<имя>.gdshader.
## Порт приложения shader-editor (веб) на элементы Godot.

static var SAVE_DIR: String:
	get:
		return BpPaths.dir("shaders")
const EXAMPLES_DIR := "res://addons/blueprints/shader/examples"

## Примеры в порядке меню веба: [файл, ключ названия, английское название].
const EXAMPLES := [
	["noise", "app.exNoise", "Noise → ramp"],
	["fire", "app.exFire", "Fire flow, simple (2 noises)"],
	["final", "app.exFinal", "Fire flow, final (waves, base, rim)"],
	["finalTex", "app.exFinalTex", "Fire flow, final, on textures"],
	["normal", "app.exNormal", "Relief: normal map"],
	["bump", "app.exBump", "Relief: bump from noise"],
	["custom", "app.exCustom", "Custom GLSL: rings"],
	["tendrils", "app.exTendrils", "Growing tendrils"],
	["rainGlass", "app.exRainGlass", "Rain on glass"],
	["rainUmbrella", "app.exRainUmbrella", "Rain on an umbrella"],
	["psx", "app.exPsx", "PSX: vertex lighting"],
	["psxPalette", "app.exPsxPalette", "PSX: palette"],
	["godotFire", "app.exGodotFire", "Fire (Godot canvas_item)"],
	["campfire", "app.exCampfire", "Campfire"],
	["campfireCycle", "app.exCampfireCycle", "Campfire: catches and dies down"],
	["splash", "app.exSplash", "Drop splash"],
]

## Тексты рабочего места (русские - из веб-приложения, где они там были).
const RU := {
	"app.examples": "Примеры…", "app.new": "Новый", "app.open": "Открыть…", "app.save": "Сохранить",
	"app.export": "Экспорт .gdshader", "app.addTexture": "Добавить картинку…", "app.newProjectName": "Шейдер",
	"app.exNoise": "Шум → шкала", "app.exFire": "Поток огня, простой (2 шума)", "app.exFinal": "Поток огня, финальный (волны, база, кайма)",
	"app.exFinalTex": "Поток огня, финальный, на текстурах", "app.exNormal": "Рельеф: нормал-мап", "app.exCustom": "Свой GLSL: кольца",
	"app.exBump": "Рельеф: bump из шума", "app.exTendrils": "Растущие щупальца", "app.exRainGlass": "Дождь на стекле",
	"app.exRainUmbrella": "Дождь на зонте", "app.exPsx": "PSX: вершинное освещение", "app.exPsxPalette": "PSX: палитра",
	"app.exGodotFire": "Огонь (Godot canvas_item)", "app.exCampfire": "Костёр", "app.exCampfireCycle": "Костёр: разгорается и догорает",
	"app.exSplash": "Всплеск капли",
	"app.previewMesh": "Меш превью", "app.sphere": "Сфера", "app.cube": "Куб", "app.plane": "Плоскость", "app.lit": "Свет",
	"app.srgb": "sRGB", "app.spin": "Вращение", "app.lowres": "Низкое разрешение", "app.preview": "Просмотр",
	"app.code": "Код", "app.saved": "Сохранено: %s", "app.exported": "Шейдер записан: %s", "app.compiled": "Шейдер скомпилирован",
	"app.godotError": "Ошибка Godot в строке %s: %s", "app.noSaved": "Сохранённых нет",
}

const UK := {
	"app.examples": "Приклади…", "app.new": "Новий", "app.open": "Відкрити…", "app.save": "Зберегти",
	"app.export": "Експорт .gdshader", "app.addTexture": "Додати зображення…", "app.newProjectName": "Шейдер",
	"app.previewMesh": "Меш перегляду", "app.sphere": "Сфера", "app.cube": "Куб", "app.plane": "Площина", "app.lit": "Світло",
	"app.srgb": "sRGB", "app.spin": "Обертання", "app.lowres": "Низька роздільність", "app.preview": "Перегляд",
	"app.code": "Код", "app.saved": "Збережено: %s", "app.exported": "Шейдер записано: %s", "app.compiled": "Шейдер скомпільовано",
	"app.godotError": "Помилка Godot у рядку %s: %s", "app.noSaved": "Збережених немає",
}

var editor: BpEditor
var preview: BpShaderPreview
var registry: BpRegistry
var text: BpText
var last: Dictionary = {}

var _host: Control
var _status: Label
var _code: CodeEdit
var _open_menu: MenuButton
var _compile_queued := false
var _autosave := true


## lang: "ru" | "uk" | "en". blueprint: граф для начала (по умолчанию - последний сохранённый или пример).
func setup(lang: String = "ru", blueprint: Variant = null, autosave: bool = true) -> void:
	_autosave = autosave
	registry = BpShader.registry()
	var dicts: Array = []
	match lang.substr(0, 2):
		"ru":
			dicts = [RU, BpShaderLocaleRu.DICT, BpGlslLocaleRu.DICT]
		"uk":
			dicts = [UK, BpShaderLocaleUk.DICT, BpGlslLocaleUk.DICT]
	text = BpText.new(dicts + BpText.editor_dictionaries(lang))
	_refresh_images()
	_build()
	if blueprint == null:
		blueprint = _last_saved()
	if blueprint == null:
		blueprint = example("final")
	open(blueprint)


## Пример по имени файла (null - нет такого).
func example(file: String) -> Variant:
	var path := EXAMPLES_DIR.path_join(file + ".json")
	if not FileAccess.file_exists(path):
		return null
	var bp: Variant = BpSchema.parse(FileAccess.get_file_as_string(path), registry)
	if bp != null:
		bp["id"] = BpSchema.uid("bp")
		for e in EXAMPLES:
			if e[0] == file:
				bp["name"] = text.t(e[1], e[2])
	return bp


## Открыть граф (заменяет текущий).
func open(blueprint: Dictionary) -> void:
	if editor != null:
		_host.remove_child(editor)
		editor.queue_free()
	editor = BpEditor.new()
	editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_host.add_child(editor)
	_host.move_child(editor, 0)
	editor.setup(blueprint, registry, {"text": text, "extensions": [_extension()]})
	editor.changed.connect(func(_bp: Dictionary) -> void: _queue_compile())
	_compile_now()
	await get_tree().process_frame
	editor.view.fit()


## Результат последней компиляции: { code, parts, textures, diagnostics, hasErrors }.
func compile_current() -> Dictionary:
	var bp := editor.state.to_json()
	var p := BpShader.preview_of(bp)
	return BpShader.compile(bp, registry, {
		"title": func(def: Dictionary, node: Dictionary) -> String: return text.node_title(def, node["type"]),
		"srgb": p["srgb"], "preview_light": p["lit"],
	})


## Записать граф (<папка данных BpPaths>/shaders/<id>.json); возвращает путь.
func save() -> String:
	DirAccess.make_dir_recursive_absolute(SAVE_DIR)
	var bp := editor.blueprint()
	var path := SAVE_DIR.path_join("%s.json" % BpGlsl.ident(bp["id"]))
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(BpSchema.stringify(bp, " "))
	f.close()
	return path


## Записать шейдер Godot (без света просмотра) рядом с графами; возвращает путь.
func export_shader() -> String:
	DirAccess.make_dir_recursive_absolute(SAVE_DIR)
	var bp := editor.state.to_json()
	var r := BpShader.compile(bp, registry, {
		"title": func(def: Dictionary, node: Dictionary) -> String: return text.node_title(def, node["type"]),
		"srgb": BpShader.preview_of(bp)["srgb"],
	})
	var path := SAVE_DIR.path_join("%s.gdshader" % BpGlsl.ident(bp["name"]))
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(r["code"])
	f.close()
	return path


# ---------------------------------------------------------------------------- построение

func _build() -> void:
	add_theme_constant_override("separation", 0)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 6)
	add_child(bar)
	var examples := MenuButton.new()
	examples.text = text.t("app.examples", "Examples…")
	examples.flat = false
	for i in EXAMPLES.size():
		examples.get_popup().add_item(text.t(EXAMPLES[i][1], EXAMPLES[i][2]), i)
	examples.get_popup().id_pressed.connect(func(i: int) -> void:
		var bp: Variant = example(EXAMPLES[i][0])
		if bp != null:
			open(bp))
	bar.add_child(examples)
	_button(bar, text.t("app.new", "New"), func() -> void:
		var bp := BpShader.create(text.t("app.newProjectName", "Shader"), registry)
		bp["nodes"] = [{"id": "out", "type": BpShader.OUTPUT, "pos": [520, 120]}, {"id": "uv", "type": "in.texcoord", "pos": [40, 120]}]
		open(bp))
	_open_menu = MenuButton.new()
	_open_menu.text = text.t("app.open", "Open…")
	_open_menu.flat = false
	_open_menu.about_to_popup.connect(_fill_open_menu)
	_open_menu.get_popup().index_pressed.connect(func(i: int) -> void:
		var path: Variant = _open_menu.get_popup().get_item_metadata(i)
		if path is String:
			var bp: Variant = BpSchema.parse(FileAccess.get_file_as_string(path), registry)
			if bp != null:
				open(bp))
	bar.add_child(_open_menu)
	_button(bar, text.t("app.save", "Save"), func() -> void: _status.text = text.t("app.saved", "Saved: %s", [ProjectSettings.globalize_path(save())]))
	_button(bar, text.t("app.export", "Export .gdshader"), func() -> void:
		_status.text = text.t("app.exported", "Shader written: %s", [ProjectSettings.globalize_path(export_shader())]))
	_button(bar, text.t("app.addTexture", "Add an image…"), _pick_image)
	_status = Label.new()
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.clip_text = true
	_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	bar.add_child(_status)

	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(split)
	_host = split
	var side := VBoxContainer.new()
	side.custom_minimum_size.x = 380
	split.add_child(side)
	var title := Label.new()
	title.text = "  " + text.t("app.preview", "Preview")
	side.add_child(title)
	var square := AspectRatioContainer.new()
	square.ratio = 1.0
	square.stretch_mode = AspectRatioContainer.STRETCH_WIDTH_CONTROLS_HEIGHT
	square.alignment_vertical = AspectRatioContainer.ALIGNMENT_BEGIN
	square.size_flags_vertical = Control.SIZE_EXPAND_FILL
	side.add_child(square)
	preview = BpShaderPreview.new()
	preview.errors_changed.connect(_on_preview_errors)
	square.add_child(preview)


func _button(bar: Control, caption: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = caption
	b.pressed.connect(action)
	bar.add_child(b)
	return b


func _fill_open_menu() -> void:
	var popup := _open_menu.get_popup()
	popup.clear()
	var items: Array = []
	if DirAccess.dir_exists_absolute(SAVE_DIR):
		for f in DirAccess.get_files_at(SAVE_DIR):
			if f.ends_with(".json"):
				var path := SAVE_DIR.path_join(f)
				var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
				if data is Dictionary:
					items.append([str(data.get("name", f)), path, FileAccess.get_modified_time(path)])
	items.sort_custom(func(a: Array, b: Array) -> bool: return a[2] > b[2])
	if items.is_empty():
		popup.add_item(text.t("app.noSaved", "Nothing saved yet"))
		popup.set_item_disabled(0, true)
	for i in items.size():
		popup.add_item(items[i][0])
		popup.set_item_metadata(i, items[i][1])


func _last_saved() -> Variant:
	if not DirAccess.dir_exists_absolute(SAVE_DIR):
		return null
	var best := ""
	var when := 0
	for f in DirAccess.get_files_at(SAVE_DIR):
		if f.ends_with(".json"):
			var t := FileAccess.get_modified_time(SAVE_DIR.path_join(f))
			if t > when:
				when = t
				best = SAVE_DIR.path_join(f)
	return BpSchema.parse(FileAccess.get_file_as_string(best), registry) if best != "" else null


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


## Подсказки поля «Текстура» узла «Картинка» - имена библиотеки (список меняется на месте).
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
	preview.set_options(BpShader.preview_of(editor.state.bp))
	if not last["hasErrors"]:
		preview.set_code(last["code"], last["textures"])
	_status.text = ""
	if _autosave:
		save()
	if _code != null and _code.is_visible_in_tree():
		_show_code()


func _on_preview_errors(errors: Array) -> void:
	if errors.is_empty():
		return
	var e: Dictionary = errors[0]
	var node := BpShader.node_at_line(last.get("code", ""), e["line"])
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
		"name": "shader",
		"badge": func(_ed: BpEditor) -> String: return text.t("ui.shaderBadge", "Shader"),
		"tabs": func(ed: BpEditor) -> Array:
			_code = CodeEdit.new()
			_code.editable = false
			_code.gutters_draw_line_numbers = true
			_code.add_theme_font_size_override("font_size", 13)
			_code.gui_input.connect(func(ev: InputEvent) -> void:
				if ev is InputEventMouseButton and ev.double_click:
					var id := BpShader.node_at_line(_code.text, _code.get_caret_line() + 1)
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
			var p := BpShader.preview_of(ed.state.bp)
			var set_preview := func(k: String, v: Variant) -> void:
				var q := BpShader.preview_of(ed.state.bp)
				q[k] = v
				ed.state.set_meta_fields({"preview": q})
			var out: Array = []
			var head := Label.new()
			head.text = text.t("app.previewMesh", "Preview mesh")
			head.modulate.a = 0.75
			out.append(head)
			var mesh := OptionButton.new()
			var meshes := ["sphere", "cube", "plane"]
			for i in meshes.size():
				mesh.add_item(text.t("app." + meshes[i], meshes[i].capitalize()), i)
				if meshes[i] == p["mesh"]:
					mesh.select(i)
			mesh.item_selected.connect(func(i: int) -> void: set_preview.call("mesh", meshes[i]))
			out.append(mesh)
			for k in [["lit", "app.lit", "Light"], ["srgb", "app.srgb", "sRGB"], ["spin", "app.spin", "Spin"], ["lowres", "app.lowres", "Low resolution"]]:
				var box := CheckBox.new()
				box.text = text.t(k[1], k[2])
				box.button_pressed = p[k[0]]
				var key: String = k[0]
				box.toggled.connect(func(on: bool) -> void: set_preview.call(key, on))
				out.append(box)
			return out,
	}
