@tool
class_name BpParticlesWorkbench
extends VBoxContainer
## Рабочее место систем частиц: верхняя панель (пресеты, новая сцена, открыть / сохранить, пуск / пауза, перезапуск,
## шаг, скорость, статистика), слева - эмиттеры, сцена, проблемы, подсказки; справа - просмотр 3D сверху и граф
## выбранного эмиттера снизу (с вкладкой кода GDScript). Проект хранится в папке данных (BpPaths: в редакторе res://blueprints) — particles/project.json после
## каждого изменения (в вебе - localStorage).
##
## Порт приложения particles-sytem (веб, src/main.ts) на элементы Godot.

static var SAVE_DIR: String:
	get:
		return BpPaths.dir("particles")
static var AUTOSAVE: String:
	get:
		return BpPaths.dir("particles").path_join("project.json")
const PRESETS_DIR := "res://addons/blueprints/particles/presets"
const SPEEDS := [0.1, 0.25, 0.5, 1.0, 2.0]

## Тексты приложения (русские - из веб-приложения).
const RU := {
	"app.title": "Частицы", "app.preset": "Пресет", "app.pick": "— выбрать —", "app.new": "Новая", "app.open": "Открыть…",
	"app.save": "Сохранить", "app.play": "Пауза / пуск (пробел)", "app.restart": "Перезапуск (R)", "app.step": "Шаг на кадр",
	"app.speed": "Скорость", "app.emitters": "Эмиттеры", "app.addEmitter": "+ Эмиттер", "app.copy": "Копия", "app.delete": "Удалить",
	"app.scene": "Сцена", "app.background": "Фон", "app.ground": "Земля", "app.gizmos": "Гизмо", "app.bloom": "Bloom",
	"app.exposure": "Экспозиция", "app.ambient": "Темп. среды, K", "app.problems": "Проблемы", "app.hints": "Подсказки",
	"app.hintView": "Вид: ЛКМ — вращать, ПКМ или Shift+ЛКМ — сдвиг, колесо — масштаб.",
	"app.hintGraph": "Граф: Tab, двойной клик или ПКМ — поиск блока; перетащите провод в пустоту — подходящие блоки. События «Старт эмиттера», «При рождении», «Обновление», «При смерти», «При столкновении», «Каждый кадр» — точки входа.",
	"app.hintSph": "SPH: блок «SPH: жидкость» + «Границы» + «Заполнить объём»; «SPH: огонь / взрыв» — частицам нужны температура и топливо.",
	"app.hintSub": "Суб-эмиттеры ссылаются на эмиттер по имени.",
	"app.stats": "частиц %s · сим %s мс · %s fps · t %s с", "app.sphNeighbors": " · SPH соседей %s",
	"app.compileError": "Ошибка компиляции: %s", "app.graphErrors": "Ошибок в графе: %s (список — в редакторе графа)",
	"app.graphWarnings": "Предупреждений: %s", "app.fluidSpheres": "Поверхность жидкости пока показана сферами.",
	"app.addEmitterHint": "Добавьте эмиттер слева.", "app.newScene": "Новая сцена", "app.emitter": "Эмиттер %s",
	"app.copySuffix": " (копия)", "app.deleteAsk": "Удалить эмиттер «%s»?", "app.saved": "Сохранено: %s",
	"app.notProject": "Это не проект редактора частиц", "app.code": "Код GDScript", "app.rename": "Двойной клик — переименовать",
	"app.missingTextures": "Нет файлов листов (%s): они показаны мягкой точкой. Положите PNG из веб-редактора в assets/particles/textures.",
	"ui.particlesHint": "Начните с «Старт эмиттера» (модули) и «При рождении частицы» / «Обновление частицы» (для каждой частицы).",
	"app.sound": "Звук…", "app.soundTip": "Звук ударов: открыть звуковой граф (файл верстака звука или веб-редактора, *.json). Столкновения с блоком «Звук удара» звучат в его узлах «Удары частиц» относительно камеры. Правый клик — выключить.",
	"app.soundError": "Не удалось загрузить звук: %s",
}

const UK := {
	"app.title": "Частинки", "app.preset": "Пресет", "app.pick": "— вибрати —", "app.new": "Нова", "app.open": "Відкрити…",
	"app.save": "Зберегти", "app.play": "Пауза / пуск (пробіл)", "app.restart": "Перезапуск (R)", "app.step": "Крок на кадр",
	"app.speed": "Швидкість", "app.emitters": "Емітери", "app.addEmitter": "+ Емітер", "app.copy": "Копія", "app.delete": "Видалити",
	"app.scene": "Сцена", "app.background": "Тло", "app.ground": "Земля", "app.gizmos": "Гізмо", "app.bloom": "Bloom",
	"app.exposure": "Експозиція", "app.ambient": "Темп. середовища, K", "app.problems": "Проблеми", "app.hints": "Підказки",
	"app.hintView": "Вигляд: ЛКМ — обертати, ПКМ або Shift+ЛКМ — зсув, коліщатко — масштаб.",
	"app.hintGraph": "Граф: Tab, подвійний клік або ПКМ — пошук блока; перетягніть провід у порожнечу — відповідні блоки. Події «Старт емітера», «При народженні», «Оновлення», «При смерті», «При зіткненні», «Кожен кадр» — точки входу.",
	"app.hintSph": "SPH: блок «SPH: рідина» + «Межі» + «Заповнити об'єм»; «SPH: вогонь / вибух» — частинкам потрібні температура й паливо.",
	"app.hintSub": "Суб-емітери посилаються на емітер за назвою.",
	"app.stats": "частинок %s · сим %s мс · %s fps · t %s с", "app.sphNeighbors": " · SPH сусідів %s",
	"app.compileError": "Помилка компіляції: %s", "app.graphErrors": "Помилок у графі: %s (список — у редакторі графа)",
	"app.graphWarnings": "Попереджень: %s", "app.fluidSpheres": "Поверхня рідини поки показана сферами.",
	"app.addEmitterHint": "Додайте емітер ліворуч.", "app.newScene": "Нова сцена", "app.emitter": "Емітер %s",
	"app.copySuffix": " (копія)", "app.deleteAsk": "Видалити емітер «%s»?", "app.saved": "Збережено: %s",
	"app.notProject": "Це не проєкт редактора частинок", "app.code": "Код GDScript", "app.rename": "Подвійний клік — перейменувати",
	"app.missingTextures": "Немає файлів аркушів (%s): вони показані м'якою точкою. Покладіть PNG з веб-редактора в assets/particles/textures.",
	"ui.particlesHint": "Почніть зі «Старт емітера» (модулі) і «При народженні частинки» / «Оновлення частинки» (для кожної частинки).",
	"app.sound": "Звук…", "app.soundTip": "Звук ударів: відкрити звуковий граф (файл верстака звуку або веб-редактора, *.json). Зіткнення з блоком «Звук удару» звучать у його вузлах «Удари частинок» відносно камери. Правий клік — вимкнути.",
	"app.soundError": "Не вдалося завантажити звук: %s",
}

var lang := "ru"
var text: BpText
var registry: BpRegistry
var view: BpParticleView
var editor: BpEditor
var project: Dictionary = {}
var selected := ""

var _autosave := true
var _graph_host: VBoxContainer
var _list: VBoxContainer
var _problems: VBoxContainer
var _stats: Label
var _play: Button
var _speed: OptionButton
var _preset: OptionButton
var _presets: Array = []
var _code: CodeEdit
var _rebuild_timer: Timer
var _stat_t := 0.0
var _fps_t := 0.0
var _fps_n := 0
var _fps := 0.0
var _scene_controls := {}
## Звук ударов (верстак звука): плеер звукового графа, к которому идут удары мира.
var sound: BpSoundPlayer
var _sound_btn: Button


## lang: "ru" | "uk" | "en". preset: id пресета для начала (пусто - последний проект или «Костёр»).
func setup(p_lang: String = "ru", autosave: bool = true, preset: String = "") -> void:
	lang = p_lang
	_autosave = autosave
	registry = BpParticles.registry()
	var dicts: Array = []
	match lang.substr(0, 2):
		"ru":
			dicts = [RU, BpParticlesLocaleRu.DICT, BpScriptLocaleRu.DICT]
		"uk":
			# у пакета частиц нет украинской локали: узлы частиц - по-английски
			dicts = [UK, BpScriptLocaleUk.DICT]
	text = BpText.new(dicts + BpText.editor_dictionaries(lang))
	_presets = JSON.parse_string(FileAccess.get_file_as_string(PRESETS_DIR.path_join("index.json")))
	_build()
	var p: Variant = null
	if preset != "":
		p = load_preset(preset)
		for i in _presets.size():
			if _presets[i]["id"] == preset:
				_preset.select(i + 1)
	elif autosave and FileAccess.file_exists(AUTOSAVE):
		p = _read_project(AUTOSAVE)
	if p == null:
		p = load_preset("campfire")
	open_project(p)


## Пресет по id (проект; null - нет такого).
func load_preset(id: String) -> Variant:
	var path := PRESETS_DIR.path_join(id + ".json")
	if not FileAccess.file_exists(path):
		return null
	return JSON.parse_string(FileAccess.get_file_as_string(path))


## Открыть проект (как `loadProject` веба: графы приводятся к типу `particles`).
func open_project(p: Dictionary, keep_camera: bool = false) -> void:
	var emitters: Array = []
	for e in p.get("emitters", []):
		var bp: Dictionary = e.get("blueprint", {}).duplicate(true)
		bp["type"] = BpParticles.TYPE
		emitters.append({
			"id": str(e.get("id", "")) if str(e.get("id", "")) != "" else BpSchema.uid("em"),
			"name": str(e.get("name", "")) if str(e.get("name", "")) != "" else text.t("app.emitter", "Emitter %s", [emitters.size() + 1]),
			"enabled": e.get("enabled", true) != false,
			"blueprint": BpSchema.normalize_blueprint(bp, registry),
		})
	var scene := BpParticleWorld.default_scene()
	scene.merge(p.get("scene", {}), true)
	project = {"format": "particles-system", "version": 1, "name": str(p.get("name", "")), "scene": scene, "emitters": emitters}
	selected = emitters[0]["id"] if not emitters.is_empty() else ""
	view.renderer.selected = selected
	view.load_project(project, keep_camera)
	_sync_speed()
	_sync_scene_controls()
	_render_list()
	_render_problems()
	_mount_editor()
	_save()


## Текущий проект как JSON (с камерой).
func project_json() -> Dictionary:
	var p := project.duplicate(true)
	p["scene"]["camera"] = {"yaw": view.yaw, "pitch": view.pitch, "dist": view.dist, "target": [view.target.x, view.target.y, view.target.z]}
	return p


## Записать проект в файл; возвращает путь.
func save_to(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(JSON.stringify(project_json(), "  "))
	f.close()
	return path


func current() -> Variant:
	for e in project.get("emitters", []):
		if e["id"] == selected:
			return e
	return null


## Перезапуск: графы собираются заново, время - 0.
func restart() -> void:
	view.project = project
	view.restart()
	_render_problems()
	_save()


# ---------------------------------------------------------------------------- построение

func _build() -> void:
	add_theme_constant_override("separation", 0)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 6)
	add_child(bar)
	var brand := Label.new()
	brand.text = "  " + text.t("app.title", "Particles") + "  "
	bar.add_child(brand)
	var pl := Label.new()
	pl.text = text.t("app.preset", "Preset")
	bar.add_child(pl)
	_preset = OptionButton.new()
	_preset.add_item(text.t("app.pick", "— pick —"), 0)
	for i in _presets.size():
		_preset.add_item(str(_presets[i]["name"]), i + 1)
	_preset.item_selected.connect(func(i: int) -> void:
		if i > 0:
			var p: Variant = load_preset(_presets[i - 1]["id"])
			if p != null:
				open_project(p))
	bar.add_child(_preset)
	_button(bar, text.t("app.new", "New"), func() -> void:
		var e: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(PRESETS_DIR.path_join("_new_emitter.json")))
		e["id"] = BpSchema.uid("em")
		e["name"] = text.t("app.emitter", "Emitter %s", [1])
		e["blueprint"]["name"] = e["name"]
		open_project({"name": text.t("app.newScene", "New scene"), "emitters": [e], "scene": BpParticleWorld.default_scene()})
		_preset.select(0))
	_button(bar, text.t("app.open", "Open…"), _open_dialog)
	_button(bar, text.t("app.save", "Save"), _save_dialog)
	_sound_btn = _button(bar, text.t("app.sound", "Sound…"), _sound_dialog)
	_sound_btn.tooltip_text = text.t("app.soundTip", "Impact sound: open a sound graph (*.json of the sound editor). Right click: off.")
	_sound_btn.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_RIGHT:
			unload_sound())
	bar.add_child(VSeparator.new())
	_play = _button(bar, "❚❚", func() -> void: _set_playing(not view.playing))
	_play.tooltip_text = text.t("app.play", "Pause / play (space)")
	var rb := _button(bar, "↺", restart)
	rb.tooltip_text = text.t("app.restart", "Restart (R)")
	var sb := _button(bar, "⏭", func() -> void:
		_set_playing(false)
		view.step_once())
	sb.tooltip_text = text.t("app.step", "One frame")
	var spl := Label.new()
	spl.text = text.t("app.speed", "Speed")
	bar.add_child(spl)
	_speed = OptionButton.new()
	_speed.item_selected.connect(func(i: int) -> void: view.speed = float(_speed.get_item_metadata(i)))
	bar.add_child(_speed)
	_stats = Label.new()
	_stats.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stats.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_stats.clip_text = true
	bar.add_child(_stats)

	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(split)
	var side_scroll := ScrollContainer.new()
	side_scroll.custom_minimum_size.x = 250
	side_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	split.add_child(side_scroll)
	var side := VBoxContainer.new()
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	side_scroll.add_child(side)
	side.add_child(_head(text.t("app.emitters", "Emitters")))
	_list = VBoxContainer.new()
	side.add_child(_list)
	var row := HBoxContainer.new()
	side.add_child(row)
	_button(row, text.t("app.addEmitter", "+ Emitter"), _add_emitter)
	_button(row, text.t("app.copy", "Copy"), _copy_emitter)
	_button(row, text.t("app.delete", "Delete"), _delete_emitter)
	side.add_child(_head(text.t("app.scene", "Scene")))
	_build_scene(side)
	_problems = VBoxContainer.new()
	side.add_child(_problems)
	side.add_child(_head(text.t("app.hints", "Hints")))
	for k in ["app.hintView", "app.hintGraph", "app.hintSph", "app.hintSub"]:
		var l := Label.new()
		l.text = text.t(k, "")
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.modulate.a = 0.75
		side.add_child(l)

	var vsplit := VSplitContainer.new()
	vsplit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(vsplit)
	view = BpParticleView.new(registry)
	view.custom_minimum_size.y = 260
	view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vsplit.add_child(view)
	_graph_host = VBoxContainer.new()
	_graph_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_graph_host.custom_minimum_size.y = 240
	vsplit.add_child(_graph_host)
	_rebuild_timer = Timer.new()
	_rebuild_timer.one_shot = true
	_rebuild_timer.wait_time = 0.25
	_rebuild_timer.timeout.connect(func() -> void:
		restart()
		_render_list())
	add_child(_rebuild_timer)


func _head(caption: String) -> Label:
	var l := Label.new()
	l.text = caption.to_upper()
	l.modulate.a = 0.7
	return l


func _button(bar: Control, caption: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = caption
	b.pressed.connect(action)
	bar.add_child(b)
	return b


func _build_scene(side: Control) -> void:
	var grid := GridContainer.new()
	grid.columns = 2
	side.add_child(grid)
	var add := func(key: String, fallback: String, control: Control) -> void:
		var l := Label.new()
		l.text = text.t(key, fallback)
		grid.add_child(l)
		control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(control)
	var bg := ColorPickerButton.new()
	bg.edit_alpha = false
	bg.custom_minimum_size = Vector2(60, 24)
	bg.color_changed.connect(func(c: Color) -> void: _scene_changed("background", "#" + c.to_html(false)))
	add.call("app.background", "Background", bg)
	var ground := CheckBox.new()
	ground.toggled.connect(func(on: bool) -> void: _scene_changed("ground", on))
	add.call("app.ground", "Ground", ground)
	var gizmos := CheckBox.new()
	gizmos.toggled.connect(func(on: bool) -> void:
		view.renderer.show_gizmos = on
		project["scene"]["gizmos"] = on
		_save())
	add.call("app.gizmos", "Gizmos", gizmos)
	var bloom := HSlider.new()
	bloom.min_value = 0
	bloom.max_value = 2
	bloom.step = 0.05
	bloom.value_changed.connect(func(v: float) -> void: _scene_changed("bloom", v))
	add.call("app.bloom", "Bloom", bloom)
	var exposure := HSlider.new()
	exposure.min_value = 0.2
	exposure.max_value = 3
	exposure.step = 0.05
	exposure.value_changed.connect(func(v: float) -> void: _scene_changed("exposure", v))
	add.call("app.exposure", "Exposure", exposure)
	var ambient := SpinBox.new()
	# шаг 10 от нуля (с min 1 значения сдвигались бы на 1, 301...); меньше 1 не бывает - см. ниже
	ambient.min_value = 0
	ambient.max_value = 5000
	ambient.step = 10
	ambient.value_changed.connect(func(v: float) -> void:
		if project.is_empty() or float(project["scene"].get("ambientTemp", 300)) == v:
			return
		project["scene"]["ambientTemp"] = maxf(1.0, v)
		restart())
	add.call("app.ambient", "Ambient temp, K", ambient)
	_scene_controls = {"background": bg, "ground": ground, "gizmos": gizmos, "bloom": bloom, "exposure": exposure, "ambient": ambient}


func _sync_scene_controls() -> void:
	var s: Dictionary = project["scene"]
	var c := _scene_controls
	c["background"].color = Color.html(str(s.get("background", "#0d0f14")))
	c["ground"].set_pressed_no_signal(s.get("ground", true) == true)
	c["gizmos"].set_pressed_no_signal(view.renderer.show_gizmos)
	c["bloom"].set_value_no_signal(float(s.get("bloom", 0.8)))
	c["exposure"].set_value_no_signal(float(s.get("exposure", 1)))
	c["ambient"].set_value_no_signal(float(s.get("ambientTemp", 300)))


## Настройка сцены без перезапуска (фон, земля, свечение, экспозиция).
func _scene_changed(key: String, value: Variant) -> void:
	if project.is_empty():
		return
	project["scene"][key] = value
	view.world.scene[key] = value
	view._apply_scene()
	_save()


func _sync_speed() -> void:
	_speed.clear()
	var speeds: Array = SPEEDS.duplicate()
	if not speeds.has(view.speed):
		speeds.append(view.speed)
		speeds.sort()
	for i in speeds.size():
		_speed.add_item("%s×" % BpScriptRuntime.js_string(speeds[i]), i)
		_speed.set_item_metadata(i, speeds[i])
		if speeds[i] == view.speed:
			_speed.select(i)


func _set_playing(v: bool) -> void:
	view.playing = v
	_play.text = "❚❚" if v else "▶"


# ---------------------------------------------------------------------------- эмиттеры

func _render_list() -> void:
	for c in _list.get_children():
		c.queue_free()
	for doc in project.get("emitters", []):
		var row := HBoxContainer.new()
		var cb := CheckBox.new()
		cb.button_pressed = doc["enabled"]
		var id: String = doc["id"]
		cb.toggled.connect(func(on: bool) -> void:
			doc["enabled"] = on
			restart()
			_render_list())
		row.add_child(cb)
		var dot := ColorRect.new()
		dot.custom_minimum_size = Vector2(8, 8)
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		dot.color = _status_color(id)
		row.add_child(dot)
		var title := Button.new()
		title.text = doc["name"]
		title.flat = id != selected
		title.alignment = HORIZONTAL_ALIGNMENT_LEFT
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		title.tooltip_text = text.t("app.rename", "Double-click to rename")
		title.pressed.connect(func() -> void:
			if selected == id:
				return
			selected = id
			view.renderer.selected = id
			_render_list()
			_render_problems()
			_mount_editor())
		title.gui_input.connect(func(ev: InputEvent) -> void:
			if ev is InputEventMouseButton and ev.double_click:
				_rename(row, title, doc))
		row.add_child(title)
		var count := Label.new()
		count.set_meta("bp_count", id)
		count.modulate.a = 0.6
		row.add_child(count)
		_list.add_child(row)


func _status_color(id: String) -> Color:
	var info: Dictionary = view.world.compiled.get(id, {})
	var em := view.world.find(id)
	var errs: int = info.get("diagnostics", []).filter(func(d: Dictionary) -> bool: return d["severity"] == "error").size()
	if str(info.get("error", "")) != "" or (em != null and em.error != "") or errs > 0:
		return Color("#e05252")
	if not info.get("diagnostics", []).is_empty():
		return Color("#e0b252")
	return Color("#4cc66a")


func _rename(row: HBoxContainer, title: Button, doc: Dictionary) -> void:
	var edit := LineEdit.new()
	edit.text = doc["name"]
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(edit)
	row.move_child(edit, title.get_index())
	title.visible = false
	edit.grab_focus()
	edit.select_all()
	var done := func(ok: bool) -> void:
		if not is_instance_valid(edit):
			return
		var v := edit.text.strip_edges()
		edit.queue_free()
		if ok and v != "" and v != doc["name"]:
			doc["name"] = v
			doc["blueprint"]["name"] = v
			if doc["id"] == selected:
				_mount_editor()
			restart()
		_render_list()
	edit.text_submitted.connect(func(_t: String) -> void: done.call(true))
	edit.focus_exited.connect(func() -> void: done.call(true))


func _add_emitter() -> void:
	var e: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(PRESETS_DIR.path_join("_new_emitter.json")))
	e["id"] = BpSchema.uid("em")
	e["name"] = text.t("app.emitter", "Emitter %s", [project["emitters"].size() + 1])
	e["blueprint"]["name"] = e["name"]
	e["blueprint"] = BpSchema.normalize_blueprint(e["blueprint"], registry)
	project["emitters"].append(e)
	selected = e["id"]
	restart()
	_render_list()
	_mount_editor()


func _copy_emitter() -> void:
	var doc: Variant = current()
	if doc == null:
		return
	var copy: Dictionary = doc.duplicate(true)
	copy["id"] = BpSchema.uid("em")
	copy["name"] = doc["name"] + text.t("app.copySuffix", " (copy)")
	copy["blueprint"]["name"] = copy["name"]
	copy["blueprint"]["id"] = BpSchema.uid("bp")
	project["emitters"].insert(project["emitters"].find(doc) + 1, copy)
	selected = copy["id"]
	restart()
	_render_list()
	_mount_editor()


func _delete_emitter() -> void:
	var doc: Variant = current()
	if doc == null:
		return
	var ask := ConfirmationDialog.new()
	ask.dialog_text = text.t("app.deleteAsk", "Delete emitter “%s”?", [doc["name"]])
	ask.confirmed.connect(func() -> void:
		var list: Array = project["emitters"]
		var i := list.find(doc)
		list.remove_at(i)
		selected = list[mini(i, list.size() - 1)]["id"] if not list.is_empty() else ""
		restart()
		_render_list()
		_mount_editor()
		ask.queue_free())
	ask.canceled.connect(ask.queue_free)
	add_child(ask)
	ask.popup_centered()


func _render_problems() -> void:
	for c in _problems.get_children():
		c.queue_free()
	var doc: Variant = current()
	if doc == null:
		return
	var info: Dictionary = view.world.compiled.get(doc["id"], {})
	var lines: Array = []
	if str(info.get("error", "")) != "":
		lines.append([text.t("app.compileError", "Compile error: %s", [info["error"]]), Color("#ff8a8a")])
	var diags: Array = info.get("diagnostics", [])
	var errs := diags.filter(func(d: Dictionary) -> bool: return d["severity"] == "error").size()
	var warns := diags.filter(func(d: Dictionary) -> bool: return d["severity"] == "warning").size()
	if errs:
		lines.append([text.t("app.graphErrors", "Errors in the graph: %s (listed in the graph editor)", [errs]), Color("#ff8a8a")])
	if warns:
		lines.append([text.t("app.graphWarnings", "Warnings: %s", [warns]), Color("#e0c070")])
	var em := view.world.find(doc["id"])
	if em != null and not view.renderer.fluid_surface and (em.renderer["mode"] == "fluid" or em.renderer["mode"] == "surface"):
		lines.append([text.t("app.fluidSpheres", "The fluid surface is shown as spheres for now."), Color("#e0c070")])
	var missing: Array = []
	for e in view.world.emitters:
		var tex := str(e.renderer["texture"])
		if BpParticleTextures.missing(tex) and not missing.has(tex):
			missing.append(tex)
	if not missing.is_empty():
		lines.append([text.t("app.missingTextures", "Missing sheet files (%s): shown as a soft dot.", [", ".join(missing)]), Color("#e0c070")])
	if lines.is_empty():
		return
	_problems.add_child(_head(text.t("app.problems", "Problems")))
	for l in lines:
		var lab := Label.new()
		lab.text = l[0]
		lab.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lab.add_theme_color_override("font_color", l[1])
		_problems.add_child(lab)


# ---------------------------------------------------------------------------- граф

func _mount_editor() -> void:
	if editor != null:
		_graph_host.remove_child(editor)
		editor.queue_free()
		editor = null
	for c in _graph_host.get_children():
		c.queue_free()
	var doc: Variant = current()
	if doc == null:
		var l := Label.new()
		l.text = text.t("app.addEmitterHint", "Add an emitter on the left.")
		_graph_host.add_child(l)
		return
	editor = BpEditor.new()
	editor.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_graph_host.add_child(editor)
	editor.setup(doc["blueprint"], registry, {"text": text, "extensions": [_extension()]})
	editor.changed.connect(func(bp: Dictionary) -> void:
		doc["blueprint"] = bp
		if str(bp.get("name", "")) != "" and bp["name"] != doc["name"]:
			doc["name"] = bp["name"]
			_render_list()
		_rebuild_timer.start())
	await get_tree().process_frame
	if is_instance_valid(editor):
		editor.view.fit()


func _code_text() -> String:
	if editor == null:
		return ""
	return BpParticles.compile(editor.state.to_json(), registry, {
		"title": func(def: Dictionary, node: Dictionary) -> String: return text.node_title(def, node["type"]),
	})["code"]


func _show_code() -> void:
	var code := _code_text()
	if _code.text != code:
		_code.text = code


## Строка `# <id> · …` кода -> id узла.
static func node_at_line(code: String, line: int) -> String:
	var lines := code.split("\n")
	if line < 1 or line > lines.size():
		return ""
	var t := lines[line - 1].strip_edges()
	if t.begins_with("# ") and t.contains(" · "):
		return t.substr(2, t.find(" · ") - 2)
	return ""


func _extension() -> Dictionary:
	return {
		"name": "particles",
		"badge": func(_ed: BpEditor) -> String: return text.t("graph.particles", "Particle system"),
		"tabs": func(ed: BpEditor) -> Array:
			_code = CodeEdit.new()
			_code.editable = false
			_code.gutters_draw_line_numbers = true
			_code.add_theme_font_size_override("font_size", 13)
			_code.gui_input.connect(func(ev: InputEvent) -> void:
				if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
					var id := node_at_line(_code.text, _code.get_caret_line() + 1)
					if id != "" and ed.state.node(id) != null:
						ed.set_tab("graph")
						ed.view.focus_node(id))
			return [{"id": "code", "title": text.t("app.code", "GDScript code"), "control": _code, "update": _show_code}],
		"propFields": {"variable": _variable_field, "pins": _pins_field},
		"nodePanel": func(ed: BpEditor, n: Dictionary, _def: Dictionary) -> Array:
			var box := CheckBox.new()
			box.text = text.t("ui.disabled", "Disabled (skipped, execution passes through)")
			box.button_pressed = n.get("disabled", false)
			var id: String = n["id"]
			box.toggled.connect(func(on: bool) -> void: ed.state.set_node_flags(id, {"disabled": on}))
			return [box],
		"graphPanel": func(ed: BpEditor) -> Array:
			var out: Array = []
			var hint := Label.new()
			hint.text = text.t("ui.particlesHint", "")
			hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			hint.modulate.a = 0.75
			out.append(hint)
			var en := CheckBox.new()
			en.text = text.t("ui.enabled", "Enabled")
			en.button_pressed = ed.state.bp.get("enabled", true) != false
			en.toggled.connect(func(on: bool) -> void: ed.state.set_meta_fields({"enabled": on}))
			out.append(en)
			out.append_array(_variables(ed))
			return out,
	}


## Поле «Переменная» узлов var.get / var.set: список переменных графа и «+ Новая переменная».
func _variable_field(c: Dictionary) -> Control:
	var ed: BpEditor = c["editor"]
	var pick := OptionButton.new()
	pick.set_meta("bp_key", c["key"])
	var vars: Array = ed.state.bp.get("variables", [])
	pick.add_item("—", 0)
	pick.set_item_metadata(0, "")
	for i in vars.size():
		pick.add_item(str(vars[i]["name"]), i + 1)
		pick.set_item_metadata(i + 1, vars[i]["id"])
		if vars[i]["id"] == c["value"]:
			pick.select(i + 1)
	pick.add_item(text.t("ui.newVariable", "+ New variable"), vars.size() + 1)
	pick.set_item_metadata(vars.size() + 1, "__new")
	var setter: Callable = c["set"]
	pick.item_selected.connect(func(i: int) -> void:
		var v: String = pick.get_item_metadata(i)
		if v == "__new":
			v = _add_variable(ed)
		setter.call(v))
	return pick


## Поле пинов «Своего кода» (JSON-список { id, type }).
func _pins_field(c: Dictionary) -> Control:
	var area := TextEdit.new()
	area.set_meta("bp_key", c["key"])
	area.text = JSON.stringify(c["value"] if c["value"] != null else [])
	area.custom_minimum_size.y = 60
	var setter: Callable = c["set"]
	area.focus_exited.connect(func() -> void:
		var v: Variant = JSON.parse_string(area.text)
		if v is Array:
			setter.call(v))
	return area


func _add_variable(ed: BpEditor) -> String:
	var list: Array = ed.state.bp.get("variables", []).duplicate(true)
	var used := {}
	var names := {}
	for v in list:
		used[v["id"]] = true
		names[v["name"]] = true
	var i := list.size() + 1
	while used.has("v%d" % i):
		i += 1
	var vname := "var%d" % i
	var k := 2
	while names.has(vname):
		vname = "var%d" % k
		k += 1
	list.append({"id": "v%d" % i, "name": vname, "type": "any"})
	ed.state.set_meta_fields({"variables": list})
	return "v%d" % i


func _variables(ed: BpEditor) -> Array:
	var out: Array = []
	var head := HBoxContainer.new()
	var hl := Label.new()
	hl.text = text.t("ui.variables", "Variables")
	hl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(hl)
	var add := Button.new()
	add.text = text.t("ui.add", "+ Add")
	add.pressed.connect(func() -> void: _add_variable(ed))
	head.add_child(add)
	out.append(head)
	var vars: Array = ed.state.bp.get("variables", [])
	if vars.is_empty():
		var p := Label.new()
		p.text = text.t("ui.particleVariables", "Variables keep values between frames and events of the emitter.")
		p.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		p.modulate.a = 0.75
		out.append(p)
	for v in vars:
		var id: String = v["id"]
		var row := HBoxContainer.new()
		var vname := LineEdit.new()
		vname.text = v["name"]
		vname.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vname.set_meta("bp_key", "v:%s:name" % id)
		vname.text_submitted.connect(func(t: String) -> void: _update_variable(ed, id, {"name": t.strip_edges()}))
		row.add_child(vname)
		var type := OptionButton.new()
		var types := ["any", "string", "number", "boolean", "object"]
		for i in types.size():
			type.add_item(types[i], i)
			if types[i] == v.get("type", "any"):
				type.select(i)
		type.item_selected.connect(func(i: int) -> void: _update_variable(ed, id, {"type": types[i], "default": null}))
		row.add_child(type)
		var rm := Button.new()
		rm.text = "×"
		rm.tooltip_text = text.t("ui.remove", "Remove")
		rm.pressed.connect(func() -> void:
			ed.state.set_meta_fields({"variables": ed.state.bp.get("variables", []).filter(func(x: Dictionary) -> bool: return x["id"] != id)}))
		row.add_child(rm)
		out.append(row)
		var def := LineEdit.new()
		def.placeholder_text = text.t("ui.default", "Default")
		def.text = "" if v.get("default") == null else BpScriptRuntime.js_string(v["default"])
		def.text_submitted.connect(func(raw: String) -> void:
			var val: Variant = raw
			match str(v.get("type", "any")):
				"number": val = BpScriptRuntime.parse_float(raw)
				"boolean": val = raw == "true"
			_update_variable(ed, id, {"default": null if raw == "" else val}))
		out.append(def)
	return out


func _update_variable(ed: BpEditor, id: String, patch: Dictionary) -> void:
	var list: Array = ed.state.bp.get("variables", []).duplicate(true)
	for v in list:
		if v["id"] == id:
			for k in patch:
				if patch[k] == null:
					v.erase(k)
				elif not (k == "name" and str(patch[k]) == ""):
					v[k] = patch[k]
	ed.state.set_meta_fields({"variables": list})


# ---------------------------------------------------------------------------- файлы

func _open_dialog() -> void:
	var dialog := FileDialog.new()
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.filters = PackedStringArray(["*.json ; JSON"])
	dialog.file_selected.connect(func(path: String) -> void:
		var p: Variant = _read_project(path)
		if p == null:
			_stats.text = text.t("app.notProject", "Not a particle editor project")
		else:
			open_project(p)
			_preset.select(0)
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered_ratio(0.6)


func _save_dialog() -> void:
	var dialog := FileDialog.new()
	dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.filters = PackedStringArray(["*.json ; JSON"])
	dialog.current_file = (str(project.get("name", "particles")) if str(project.get("name", "")) != "" else "particles").validate_filename() + ".json"
	dialog.file_selected.connect(func(path: String) -> void:
		_stats.text = text.t("app.saved", "Saved: %s", [save_to(path)])
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered_ratio(0.6)


## Звук ударов: пакет верстака звука (или веба) / голый граф; name - подпись кнопки. Возвращает "" или ошибку.
func load_sound(data: Variant, name: String) -> String:
	if not ClassDB.class_exists("BpSoundNative"):
		return "BpSoundNative"
	if sound == null:
		sound = BpSoundPlayer.new()
		add_child(sound)
	if sound.load_bundle(data).is_empty():
		return sound.error
	if sound.result["has_errors"]:
		return str(sound.result["diagnostics"][0]["message"])
	sound.play()
	if sound.error != "":
		return sound.error
	view.world.sound = sound
	_sound_btn.text = "🔊 " + name
	return ""


func unload_sound() -> void:
	if sound != null:
		sound.stop()
	view.world.sound = null
	_sound_btn.text = text.t("app.sound", "Sound…")


func _sound_dialog() -> void:
	var dialog := FileDialog.new()
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.filters = PackedStringArray(["*.json ; JSON"])
	dialog.file_selected.connect(func(path: String) -> void:
		var err := load_sound(JSON.parse_string(FileAccess.get_file_as_string(path)), path.get_file().trim_suffix(".json").trim_suffix(".sound"))
		if err != "":
			_stats.text = text.t("app.soundError", "Could not load the sound: %s", [err])
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered_ratio(0.6)


func _read_project(path: String) -> Variant:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (data is Dictionary) or data.get("format") != "particles-system" or not (data.get("emitters") is Array):
		return null
	return data


func _save() -> void:
	if not _autosave or project.is_empty():
		return
	DirAccess.make_dir_recursive_absolute(SAVE_DIR)
	save_to(AUTOSAVE)


# ---------------------------------------------------------------------------- кадр

func _process(delta: float) -> void:
	_fps_n += 1
	_fps_t += delta
	if _fps_t >= 0.5:
		_fps = _fps_n / _fps_t
		_fps_n = 0
		_fps_t = 0.0
	_stat_t += delta
	if _stat_t > 0.25:
		_stat_t = 0.0
		var w := view.world
		var s := text.t("app.stats", "particles %s · sim %s ms · %s fps · t %s s", [w.particle_count(), "%.1f" % w.step_ms, "%d" % roundi(_fps), "%.1f" % w.time])
		var em := w.find(selected)
		if em != null and em.sph != null:
			s += text.t("app.sphNeighbors", " · SPH neighbours %s", ["%.1f" % em.sph.avg_neighbors])
			s += " · C++" if em.sph.native() else " · GDScript"
		_stats.text = s
		for row in _list.get_children():
			for c in row.get_children():
				if c.has_meta("bp_count"):
					var e := w.find(c.get_meta("bp_count"))
					c.text = str(e.S.count) if e != null else "—"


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
	var k := event as InputEventKey
	if k.keycode == KEY_SPACE:
		_set_playing(not view.playing)
		get_viewport().set_input_as_handled()
	elif k.keycode == KEY_R:
		restart()
		get_viewport().set_input_as_handled()
