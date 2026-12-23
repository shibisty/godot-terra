@tool
class_name BpEditor
extends VBoxContainer
## Редактор графа: панель инструментов, палитра блоков, холст (`BpGraphView`), панель настроек и проблем.
## Правит копию графа и отдаёт её сигналом `changed`; сам ничего не сохраняет.
##
##     var editor := BpEditor.new()
##     add_child(editor)
##     editor.setup(blueprint, registry, {"text": BpText.new(BpText.editor_dictionaries("ru"))})
##     editor.changed.connect(func(bp): save(bp))
##
## Семейство графов - это плагин реестра (узлы, типы пинов, проверки) и, отдельно, расширение редактора:
## словарь `{ name, propFields: { тип настройки: Callable(ctx) -> Control }, tabs: Callable(editor) -> [{ id, title,
## control, update: Callable }], graphPanel: Callable(editor) -> [Control], nodePanel: Callable(editor, node, def)
## -> [Control], badge: Callable(editor) -> String }`. Порт `GraphEditor` из blueprintsjs (packages/editor, MIT).

## После каждого изменения графа (не при выделении и не посреди перетаскивания).
signal changed(blueprint: Dictionary)

var state: BpState
var registry: BpRegistry
var text: BpText
var readonly := false
var extensions: Array = []

var view: BpGraphView
var palette: BpPalette
var details: BpDetails
var search: BpSearch

var _title: Label
var _undo: Button
var _redo: Button
var _problems: Button
var _tabs: TabBar
var _tab_list: Array = []
var _centre: Control
var _render_queued := false


## options: text (BpText), readonly (bool), extensions (Array).
func setup(blueprint: Dictionary, p_registry: BpRegistry, options: Dictionary = {}) -> void:
	registry = p_registry
	text = options.get("text", BpText.new())
	readonly = options.get("readonly", false)
	extensions = options.get("extensions", [])
	state = BpState.new(blueprint, registry)
	_build()
	state.changed.connect(_on_state_changed)
	view.setup(state, text, readonly)
	render()


## Текущий граф вместе с видом холста (`editor`: сдвиг и масштаб).
func blueprint() -> Dictionary:
	var bp := state.to_json()
	bp["editor"] = view.viewport_data()
	return bp


func _build() -> void:
	add_theme_constant_override("separation", 0)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 6)
	add_child(bar)
	_title = Label.new()
	bar.add_child(_title)
	_tabs = TabBar.new()
	_tabs.clip_tabs = false
	_tabs.add_tab(text.t("ui.graph", "Graph"))
	_tabs.tab_changed.connect(_on_tab_changed)
	bar.add_child(_tabs)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(gap)
	_undo = _tool(bar, "↶", text.t("ui.undo", "Undo (Ctrl+Z)"), func() -> void: state.undo())
	_redo = _tool(bar, "↷", text.t("ui.redo", "Redo (Ctrl+Y)"), func() -> void: state.redo())
	_tool(bar, "▭", text.t("ui.comment", "Comment around the selection (C)"), func() -> void: view.comment_selection()).visible = not readonly
	_tool(bar, "⤢", text.t("ui.fit", "Fit to screen (F)"), func() -> void: view.fit())
	_problems = _tool(bar, "✓", text.t("ui.problems", "Problems"), func() -> void: state.clear_selection())
	_undo.visible = not readonly
	_redo.visible = not readonly

	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(split)
	palette = BpPalette.new()
	palette.editor = self
	palette.visible = not readonly
	palette.node_chosen.connect(func(type: String) -> void: add_node_at_center(type))
	split.add_child(palette)
	var right := HSplitContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(right)
	_centre = Control.new()
	_centre.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_centre.custom_minimum_size = Vector2(320, 240)
	right.add_child(_centre)
	view = BpGraphView.new()
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	view.search_requested.connect(_on_search_requested)
	_centre.add_child(view)
	details = BpDetails.new()
	details.editor = self
	right.add_child(details)
	search = BpSearch.new()
	search.editor = self
	add_child(search)

	for x in extensions:
		var fn: Variant = x.get("tabs")
		if fn is Callable:
			for tab in fn.call(self):
				_tab_list.append(tab)
				_tabs.add_tab(tab["title"])
				var c: Control = tab["control"]
				c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
				c.visible = false
				_centre.add_child(c)
	_tabs.visible = not _tab_list.is_empty()


func _tool(bar: HBoxContainer, glyph: String, hint: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = glyph
	b.tooltip_text = hint
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size.x = 30
	b.pressed.connect(action)
	bar.add_child(b)
	return b


func _on_state_changed(kind: String) -> void:
	if kind in ["graph", "meta", "history"]:
		changed.emit(state.to_json())
	if kind != "move" and not _render_queued:
		_render_queued = true
		_render_deferred.call_deferred()


func _render_deferred() -> void:
	_render_queued = false
	if is_instance_valid(self):
		render()


## Перерисовать панели вокруг холста (холст следит за состоянием сам).
func render() -> void:
	var badge := ""
	for x in extensions:
		var fn: Variant = x.get("badge")
		if fn is Callable:
			var s: Variant = fn.call(self)
			if s is String and s != "":
				badge = s
	_title.text = "  %s%s  " % [state.bp["name"], " · " + badge if badge != "" else ""]
	_undo.disabled = not state.can_undo()
	_redo.disabled = not state.can_redo()
	var diags := state.diagnostics()
	var errors := diags.filter(func(d: Dictionary) -> bool: return d["severity"] == "error").size()
	_problems.text = "⚠ %d" % errors if errors > 0 else ("⚠ %d" % diags.size() if not diags.is_empty() else "✓")
	palette.render()
	details.render()
	var tab := _active_tab()
	if not tab.is_empty():
		tab["update"].call()


func _active_tab() -> Dictionary:
	var i := _tabs.current_tab - 1
	return _tab_list[i] if i >= 0 and i < _tab_list.size() else {}


## Показать вкладку: "graph" или id вкладки расширения.
func set_tab(id: String) -> void:
	var index := 0
	for i in _tab_list.size():
		if _tab_list[i]["id"] == id:
			index = i + 1
	_tabs.current_tab = index
	_on_tab_changed(index)


func _on_tab_changed(index: int) -> void:
	view.visible = index == 0
	for i in _tab_list.size():
		_tab_list[i]["control"].visible = index == i + 1
	var tab := _active_tab()
	if not tab.is_empty():
		tab["update"].call()


func _on_search_requested(at: Vector2, from: Dictionary) -> void:
	var screen := Vector2i(view.get_screen_position() + at * view.zoom - view.scroll_offset)
	search.open(at, screen, from)


## Редактор типа настройки из расширений (или null - встроенный).
func prop_field(type: String) -> Variant:
	for x in extensions:
		var fields: Variant = x.get("propFields")
		if fields is Dictionary and fields.has(type):
			return fields[type]
	return null


## Определения, подходящие под запрос, по категориям в порядке реестра: `[[категория, [определения]], ...]`.
func grouped_defs(query: String, filter: Callable = Callable()) -> Array:
	var words := query.strip_edges().to_lower().split(" ", false)
	var order: Array = []
	var groups := {}
	for def in registry.list(state.bp.get("type", "")):
		if filter.is_valid() and not filter.call(def):
			continue
		if not words.is_empty():
			var hay := " ".join([text.node_title(def, def["type"]), def["title"], def["type"]] + def.get("keywords", [])).to_lower()
			var hit := true
			for w in words:
				if not hay.contains(w):
					hit = false
			if not hit:
				continue
		if not groups.has(def["category"]):
			groups[def["category"]] = []
			order.append(def["category"])
		groups[def["category"]].append(def)
	return order.map(func(cat: String) -> Array: return [cat, groups[cat]])


## Props узла, который пользователь добавляет руками: строковая настройка, чьё умолчание равно названию
## типа (блок, названный по своему виду), начинается на языке интерфейса.
func initial_props(type: String) -> Dictionary:
	var def: Variant = registry.get_def(type)
	var out := {}
	if def != null:
		for p in def.get("props", []):
			if p.get("type") == "string" and p.get("default") is String and p["default"] == def["title"]:
				out[p["id"]] = text.node_title(def, type)
	return out


## Добавить блок в центр вида; возвращает id.
func add_node_at_center(type: String) -> String:
	var c := view.to_graph(view.size / 2.0 - Vector2(80, 40))
	var pos := [BpState.snap(c.x), BpState.snap(c.y)]
	# не класть новые блоки точно друг на друга
	while state.bp["nodes"].any(func(n: Dictionary) -> bool: return n["pos"][0] == pos[0] and n["pos"][1] == pos[1]):
		pos = [pos[0] + 24, pos[1] + 24]
	return state.add_node(type, pos, initial_props(type))


## «Заголовок.пин → Заголовок.пин» для панели провода.
func describe_link(l: Dictionary) -> String:
	var parts: Array = []
	for end in [["from", "out"], ["to", "in"]]:
		var ref: Array = l[end[0]]
		var n: Variant = state.node(ref[0])
		var title: String = ref[0]
		var pin_name: String = ref[1]
		if n != null:
			title = n["title"] if n.has("title") else text.node_title(registry.get_def(n["type"]), n["type"])
			var pin: Variant = registry.pin(n, end[1], ref[1])
			if pin != null:
				pin_name = view.pin_label(pin)
		parts.append("%s.%s" % [title, pin_name] if pin_name != "" else title)
	return text.t("ui.wireOf", "%s → %s", parts)
