@tool
class_name BpDetails
extends ScrollContainer
## Правая панель: настройки выделенного узла (узлов), провода, комментария или самого графа; ниже - проблемы.
## Порт `Details` из blueprintsjs (packages/editor/src/details.ts, MIT).

var editor: BpEditor
var _box: VBoxContainer


func _init() -> void:
	custom_minimum_size.x = 260
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 8)
	add_child(margin)
	_box = VBoxContainer.new()
	_box.add_theme_constant_override("separation", 6)
	margin.add_child(_box)


func render() -> void:
	# фокус остаётся в поле, которое правят, и после перерисовки
	var focused := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	var key: Variant = focused.get_meta("bp_key", null) if focused != null and is_ancestor_of(focused) else null
	for c in _box.get_children():
		_box.remove_child(c)
		c.queue_free()
	var state := editor.state
	var sel: Array = state.selection.keys().filter(func(id: String) -> bool: return state.node(id) != null)
	if sel.size() == 1:
		_node_panel(state.node(sel[0]))
	elif sel.size() > 1:
		_multi_panel(sel)
	elif state.selected_link != null:
		_link_panel(state.selected_link)
	elif state.selected_comments.size() == 1 and state.comment(state.selected_comments.keys()[0]) != null:
		_comment_panel(state.comment(state.selected_comments.keys()[0]))
	else:
		_graph_panel()
	_problems()
	if key != null:
		var again := find_field(key)
		if again != null:
			again.grab_focus()


## Поле по ключу (`p:<узел>:<настройка>`, `bp:desc`...).
func find_field(key: String) -> Control:
	return _find(_box, key)


func _find(root: Node, key: String) -> Control:
	for c in root.get_children():
		if c is Control and c.get_meta("bp_key", "") == key:
			return c
		var deep := _find(c, key)
		if deep != null:
			return deep
	return null


# ---------------------------------------------------------------------- узел

func _node_panel(n: Dictionary) -> void:
	var t := editor.text
	var state := editor.state
	var def: Variant = editor.registry.get_def(n["type"])
	if def == null:
		_heading(t.t("ui.unknownNode", "Unknown block"))
		_note(n["type"])
		_note(t.t("ui.unknownNodeHint", "This block type is not available. Delete it or add its definition."))
		if not editor.readonly:
			_buttons([[t.t("ui.delete", "Delete"), state.delete_selection]])
		return
	_heading(t.node_title(def, n["type"]))
	_note("%s · %s" % [n["id"], n["type"]])
	var desc := t.node_desc(def)
	if desc != "":
		_note(desc, false)
	if editor.readonly:
		return
	var props := editor.registry.props_of(n)
	var id: String = n["id"]
	var defs: Array = def.get("props", [])
	if not defs.is_empty():
		_subheading(t.t("ui.settings", "Settings"))
		for p in defs:
			var pid: String = p["id"]
			_box.add_child(field(p, props.get(pid), func(v: Variant) -> void: state.set_props(id, {pid: v}), "p:%s:%s" % [id, pid], n))
	# значения несвязанных входов (правятся и на самом узле)
	var lits: Array = editor.registry.ports(n)["inputs"].filter(func(p: Dictionary) -> bool:
		return not p.get("noLiteral", false) and editor.registry.pin_type(p["type"]).has("literal") and not state.is_linked([id, p["id"]], "in"))
	if not lits.is_empty():
		_subheading(t.t("ui.inputs", "Inputs"))
		var own: Dictionary = n.get("props", {})
		for p in lits:
			var pid: String = p["id"]
			var kind: String = editor.registry.pin_type(p["type"])["literal"]
			var value: Variant = own[pid] if own.has(pid) else p.get("default")
			_box.add_child(field({"id": pid, "type": kind, "label": p.get("label", "")}, value, func(v: Variant) -> void: state.set_props(id, {pid: v}), "p:%s:%s" % [id, pid], n))
	for x in editor.extensions:
		var fn: Variant = x.get("nodePanel")
		if fn is Callable:
			for c in fn.call(editor, n, def):
				_box.add_child(c)
	_buttons([[t.t("ui.delete", "Delete"), state.delete_selection]])


## Строка настройки: подпись + поле. Типы настроек - из расширений, затем встроенные:
## string, text, code, number, boolean, select, color.
func field(p: Dictionary, value: Variant, setter: Callable, key: String, node: Variant = null) -> Control:
	var caption := editor.text.label(p.get("label"), p["id"])
	var type: String = p.get("type", "string")
	var custom: Variant = editor.prop_field(type)
	if custom is Callable:
		var made: Control = custom.call({"editor": editor, "prop": p, "value": value, "set": setter, "key": key, "label": caption, "node": node})
		return made if made.get_meta("bp_row", false) else _row(caption, made)
	var control: Control
	match type:
		"boolean":
			var box := CheckBox.new()
			box.text = caption
			box.button_pressed = value == true
			box.set_meta("bp_key", key)
			box.toggled.connect(func(on: bool) -> void: setter.call(on))
			return box
		"number":
			var edit := _line(BpSchema._text(value) if value != null else "", key)
			_commit_line(edit, func(s: String) -> void: setter.call(BpGraphView.parse_number(s)))
			control = edit
		"select":
			var pick := OptionButton.new()
			pick.set_meta("bp_key", key)
			var options: Array = p.get("options", [])
			for i in options.size():
				pick.add_item(editor.text.label(options[i].get("label"), str(options[i]["value"])), i)
				if options[i]["value"] == value:
					pick.select(i)
			pick.item_selected.connect(func(i: int) -> void: setter.call(options[i]["value"]))
			control = pick
		"color":
			var picker := ColorPickerButton.new()
			picker.set_meta("bp_key", key)
			picker.custom_minimum_size = Vector2(64, 26)
			picker.edit_alpha = false
			picker.color = BpGraphView.css_color(value, Color.WHITE)
			picker.popup_closed.connect(func() -> void: setter.call("#" + picker.color.to_html(false)))
			control = picker
		"text", "code":
			var area := TextEdit.new()
			area.set_meta("bp_key", key)
			area.text = "" if value == null else str(value)
			area.custom_minimum_size.y = 180 if type == "code" else 60
			area.wrap_mode = TextEdit.LINE_WRAPPING_NONE if type == "code" else TextEdit.LINE_WRAPPING_BOUNDARY
			area.focus_exited.connect(func() -> void:
				if area.text != ("" if value == null else str(value)):
					setter.call(area.text))
			control = area
		_:
			var edit := _line("" if value == null else BpSchema._text(value), key)
			_commit_line(edit, func(s: String) -> void: setter.call(s))
			control = edit
			var options: Array = p.get("options", [])
			if not options.is_empty():
				# подсказки (как datalist в вебе): поле остаётся свободным
				var row := HBoxContainer.new()
				edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				row.add_child(edit)
				var pick := MenuButton.new()
				pick.text = "▾"
				pick.flat = false
				pick.set_meta("bp_key", key + ":pick")
				for o in options:
					pick.get_popup().add_item(editor.text.label(o.get("label"), str(o["value"])) if o.get("label", "") != "" else str(o["value"]))
				pick.get_popup().index_pressed.connect(func(i: int) -> void:
					edit.text = str(options[i]["value"])
					edit.set_meta("bp_initial", edit.text)
					setter.call(edit.text))
				row.add_child(pick)
				control = row
	return _row(caption, control)


func _line(value: String, key: String) -> LineEdit:
	var edit := LineEdit.new()
	edit.text = value
	edit.set_meta("bp_key", key)
	edit.set_meta("bp_initial", value)
	return edit


## Поле отдаёт значение по Enter и при уходе фокуса, если текст изменился.
func _commit_line(edit: LineEdit, apply: Callable) -> void:
	var commit := func() -> void:
		if edit.text != edit.get_meta("bp_initial"):
			edit.set_meta("bp_initial", edit.text)
			apply.call(edit.text)
	edit.text_submitted.connect(func(_s: String) -> void: commit.call())
	edit.focus_exited.connect(commit)


# ------------------------------------------------------------ несколько узлов

## Несколько узлов: настройки, которые есть у всех (тот же id и тип), правятся вместе.
func _multi_panel(ids: Array) -> void:
	var t := editor.text
	var state := editor.state
	_heading(t.t("ui.selected", "%s blocks selected", [ids.size()]))
	if editor.readonly:
		return
	var nodes: Array = ids.map(func(id: String) -> Dictionary: return state.node(id))
	var defs: Array = nodes.map(func(n: Dictionary) -> Variant: return editor.registry.get_def(n["type"]))
	if not defs.has(null):
		var shared: Array = defs[0].get("props", []).filter(func(p: Dictionary) -> bool:
			return defs.all(func(d: Dictionary) -> bool:
				return d.get("props", []).any(func(q: Dictionary) -> bool: return q["id"] == p["id"] and q.get("type") == p.get("type"))))
		if not shared.is_empty():
			_subheading(t.t("ui.settings", "Settings"))
		for p in shared:
			var pid: String = p["id"]
			var values: Array = nodes.map(func(n: Dictionary) -> Variant: return editor.registry.props_of(n).get(pid))
			var same: bool = values.all(func(v: Variant) -> bool: return typeof(v) == typeof(values[0]) and v == values[0])
			_box.add_child(field(p, values[0] if same else null, func(v: Variant) -> void: state.set_props_of(ids, {pid: v}), "m:" + pid))
	_buttons([[t.t("ui.commentBtn", "Comment"), editor.view.comment_selection], [t.t("ui.delete", "Delete"), state.delete_selection]])


# -------------------------------------------------------------------- провод

func _link_panel(l: Dictionary) -> void:
	var t := editor.text
	var state := editor.state
	var stored: Variant = state.link(l)
	var def: Variant = editor.registry.link_type(stored.get("type") if stored != null else null)
	_heading(t.label(def.get("title")) if def != null and def.get("title", "") != "" else t.t("ui.wire", "Wire"))
	_note(editor.describe_link(l), false)
	if editor.readonly:
		return
	if def != null:
		var props := state.link_props(l)
		for p in def.get("props", []):
			var pid: String = p["id"]
			_box.add_child(field(p, props.get(pid), func(v: Variant) -> void: state.set_link_props(l, {pid: v}), "l:" + pid))
	var actions: Array = []
	if state.can_reverse(l):
		actions.append([t.t("ui.reverse", "Reverse"), func() -> void: state.reverse_link(l)])
	actions.append([t.t("ui.delete", "Delete"), state.delete_selection])
	_buttons(actions)


# --------------------------------------------------------------- комментарий

func _comment_panel(c: Dictionary) -> void:
	var t := editor.text
	var state := editor.state
	var id: String = c["id"]
	_heading(t.t("ui.commentBtn", "Comment"))
	if editor.readonly:
		_note(c.get("text", ""), false)
		return
	_box.add_child(field({"id": "text", "type": "string", "label": t.t("ui.commentText", "Comment")}, c.get("text", ""), func(v: Variant) -> void: state.update_comment(id, {"text": v}), "c:%s:text" % id))
	_box.add_child(field({"id": "color", "type": "color", "label": t.t("ui.color", "Colour")}, c.get("color", "#3a4354"), func(v: Variant) -> void: state.update_comment(id, {"color": v}), "c:%s:color" % id))
	_buttons([[t.t("ui.delete", "Delete"), state.delete_selection]])


# ---------------------------------------------------------------------- граф

func _graph_panel() -> void:
	var t := editor.text
	var state := editor.state
	var bp := state.bp
	var title := t.t("ui.blueprint", "Graph")
	for g in editor.registry.graph_types():
		if g["type"] == bp.get("type", ""):
			title = t.t("graph." + g["type"], g["title"])
	_heading(title)
	if editor.readonly:
		if bp.get("description", "") != "":
			_note(bp["description"], false)
		return
	_box.add_child(field({"id": "name", "type": "string", "label": t.t("ui.name", "Name")}, bp["name"], func(v: Variant) -> void:
		if str(v).strip_edges() != "":
			state.set_meta_fields({"name": str(v).strip_edges()}), "bp:name"))
	_box.add_child(field({"id": "description", "type": "text", "label": t.t("ui.description", "Description")}, bp.get("description", ""), func(v: Variant) -> void:
		var s := str(v).strip_edges()
		state.set_meta_fields({"description": s if s != "" else null}), "bp:desc"))
	for x in editor.extensions:
		var fn: Variant = x.get("graphPanel")
		if fn is Callable:
			for c in fn.call(editor):
				_box.add_child(c)
	_subheading(t.t("ui.shortcuts", "Shortcuts"))
	for line in [
		[t.t("ui.kRightClick", "Right-click"), t.t("ui.hRightClick", "add a block (also Tab)")],
		[t.t("ui.kDragPin", "Drag a pin"), t.t("ui.hDragPin", "connect; drop on empty space to add a connected block")],
		["Alt + " + t.t("ui.kClick", "click"), t.t("ui.hAlt", "delete a wire")],
		["Ctrl+C / V / X / D", t.t("ui.hClipboard", "copy, paste, cut, duplicate")],
		["Ctrl+Z / Y", t.t("ui.hUndo", "undo, redo")],
		["Del", t.t("ui.hDelete", "delete the selection")],
		["C / F", t.t("ui.hCommentFit", "comment around the selection / fit to screen")],
	]:
		_note("%s - %s" % line, false)


# ------------------------------------------------------------------ проблемы

func _problems() -> void:
	var t := editor.text
	var state := editor.state
	var diags := state.diagnostics()
	_subheading("%s (%d)" % [t.t("ui.problems", "Problems"), diags.size()])
	if diags.is_empty():
		_note(t.t("ui.noProblems", "No problems"))
		return
	for d in diags:
		var message := t.diagnostic(d)
		var n: Variant = state.node(d["nodeId"]) if d.has("nodeId") else null
		if n != null:
			var who: String = n["title"] if n.has("title") else t.node_title(editor.registry.get_def(n["type"]), n["type"])
			message = "%s: %s" % [who, message]
		var b := Button.new()
		b.flat = true
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.text = message
		b.set_meta("bp_problem", d["code"])
		b.add_theme_color_override("font_color", Color("e0b050") if d["severity"] == "warning" else Color("ee7070"))
		if n != null:
			var node_id: String = n["id"]
			b.pressed.connect(func() -> void: editor.view.focus_node(node_id))
		_box.add_child(b)


# --------------------------------------------------------------------- части

func _heading(s: String) -> void:
	var l := Label.new()
	l.text = s
	l.add_theme_font_size_override("font_size", 18)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_box.add_child(l)


func _subheading(s: String) -> void:
	var l := Label.new()
	l.text = s
	l.modulate.a = 0.75
	_box.add_child(HSeparator.new())
	_box.add_child(l)


func _note(s: String, dim: bool = true) -> void:
	var l := Label.new()
	l.text = s
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if dim:
		l.modulate.a = 0.6
	_box.add_child(l)


func _row(caption: String, control: Control) -> Control:
	var row := VBoxContainer.new()
	row.add_theme_constant_override("separation", 2)
	var l := Label.new()
	l.text = caption
	l.modulate.a = 0.75
	row.add_child(l)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(control)
	return row


## actions: [[подпись, Callable], ...]
func _buttons(actions: Array) -> void:
	var row := HBoxContainer.new()
	for a in actions:
		var b := Button.new()
		b.text = a[0]
		b.pressed.connect(a[1])
		row.add_child(b)
	_box.add_child(row)
