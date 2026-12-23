@tool
class_name BpGraphView
extends GraphEdit
## Холст графа на встроенном `GraphEdit`: рисует `BpState` и превращает действия пользователя в его методы.
## Сам ничего не хранит: узлы, провода и рамки пересоздаются из состояния (узел - только если изменился).
##
## Соответствие blueprintsjs (`GraphEditor`): узел - `GraphNode` (заголовок цвета категории, строка настроек,
## пины строками, значение несвязанного входа прямо на узле), комментарий - `GraphFrame`.

## Нужен поиск блоков: `at` - точка графа; `from` - пусто или `{ ref: [узел, пин], side, type }` (тянули провод).
signal search_requested(at: Vector2, from: Dictionary)

const UNKNOWN_COLOR := Color("8a2f2f")
const DEFAULT_HEAD := Color("3a4354")
const DEFAULT_PIN := Color("9aa4b2")

var state: BpState
var registry: BpRegistry
var text: BpText
var readonly := false

var _nodes := {}        # id узла -> GraphNode
var _signatures := {}   # id узла -> подпись (что нарисовано)
var _frames := {}       # id комментария -> GraphFrame
var _ids := {}          # имя элемента -> id узла или комментария
var _type_ids := {}     # тип пина -> номер типа GraphEdit
var _counter := 0
var _dirty := false
var _selection_dirty := false
var _syncing := false

## Буфер обмена, когда системный недоступен (без окна).
static var _clip_text := ""


func setup(p_state: BpState, p_text: BpText = null, p_readonly: bool = false) -> void:
	state = p_state
	registry = p_state.registry
	text = p_text if p_text != null else BpText.new()
	readonly = p_readonly
	right_disconnects = true
	snapping_distance = BpState.GRID
	show_arrange_button = false
	state.changed.connect(_on_state_changed)
	connection_request.connect(_on_connection_request)
	disconnection_request.connect(_on_disconnection_request)
	connection_to_empty.connect(_on_connection_to_empty)
	connection_from_empty.connect(_on_connection_from_empty)
	node_selected.connect(_on_selection_signal)
	node_deselected.connect(_on_selection_signal)
	end_node_move.connect(_on_end_node_move)
	delete_nodes_request.connect(_on_delete_request)
	copy_nodes_request.connect(copy_selection)
	cut_nodes_request.connect(cut_selection)
	paste_nodes_request.connect(paste_at_mouse)
	duplicate_nodes_request.connect(duplicate_selection)
	popup_request.connect(_on_popup_request)
	frame_rect_changed.connect(_on_frame_rect_changed)
	sync_now()
	var view: Variant = state.bp.get("editor")
	if view is Dictionary:
		if view.get("zoom") is float or view.get("zoom") is int:
			zoom = clampf(view["zoom"], zoom_min, zoom_max)
		var pan: Variant = view.get("pan")
		if pan is Array and pan.size() >= 2:
			scroll_offset = -Vector2(pan[0], pan[1])


## Вид для сохранения в `bp.editor`: `{ pan: [x, y], zoom }` (как в вебе: сдвиг в пикселях экрана).
func viewport_data() -> Dictionary:
	return {"pan": [int(round(-scroll_offset.x)), int(round(-scroll_offset.y))], "zoom": snappedf(zoom, 0.001)}


# ----------------------------------------------------------------- состояние -> вид

func _on_state_changed(kind: String) -> void:
	if kind == "selection":
		_apply_selection()
		return
	if not _dirty:
		_dirty = true
		_flush.call_deferred()


func _flush() -> void:
	if _dirty and is_instance_valid(self):
		sync_now()


## Привести вид к состоянию сейчас (обычно это делается отложенно, после изменения).
func sync_now() -> void:
	_dirty = false
	_syncing = true
	var seen := {}
	for n in state.bp["nodes"]:
		var id: String = n["id"]
		seen[id] = true
		var sig := _signature(n)
		if not _nodes.has(id) or _signatures[id] != sig:
			_drop_node(id)
			var gn := _make_node(n)
			_nodes[id] = gn
			_signatures[id] = sig
			_ids[gn.name] = id
		var el: GraphNode = _nodes[id]
		el.position_offset = Vector2(n["pos"][0], n["pos"][1])
	for id in _nodes.keys():
		if not seen.has(id):
			_drop_node(id)
	_sync_frames()
	_sync_connections()
	_syncing = false
	_apply_selection()


func _signature(n: Dictionary) -> String:
	var linked: Array = []
	for l in state.bp["links"]:
		if l["to"][0] == n["id"]:
			linked.append(l["to"][1])
	linked.sort()
	var copy := n.duplicate()
	copy.erase("pos")
	return JSON.stringify([copy, linked])


func _drop_node(id: String) -> void:
	if not _nodes.has(id):
		return
	var gn: GraphNode = _nodes[id]
	_ids.erase(gn.name)
	_nodes.erase(id)
	_signatures.erase(id)
	remove_child(gn)
	gn.queue_free()


func _make_node(n: Dictionary) -> GraphNode:
	var def: Variant = registry.get_def(n["type"])
	var gn := GraphNode.new()
	_counter += 1
	gn.name = "bp_node_%d" % _counter
	var title: String = n["title"] if n.has("title") else (text.node_title(def, n["type"]) if def != null else "? " + n["type"])
	if def != null and def.get("icon", "") != "":
		title = "%s %s" % [def["icon"], title]
	gn.title = title
	gn.tooltip_text = text.node_desc(def) if def != null else ""
	var color := UNKNOWN_COLOR
	if def != null:
		color = css_color(n.get("color", def.get("color", registry.category(def["category"]).get("color", ""))), DEFAULT_HEAD)
	_tint_titlebar(gn, color)
	if n.get("disabled", false):
		gn.modulate.a = 0.45
	if n.has("size"):
		gn.custom_minimum_size = Vector2(n["size"][0], n["size"][1])
		gn.resizable = def != null and def.get("resizable", false) and not readonly
		if gn.resizable:
			gn.resize_end.connect(func(new_size: Vector2) -> void: state.resize_node(n["id"], [BpState.snap(new_size.x), BpState.snap(new_size.y)]))

	if n.has("lines"):
		for line in n["lines"]:
			gn.add_child(_dim_label(str(line)))
	elif def != null:
		var summary := _summary(n, def)
		if summary != "":
			# строка настроек не растягивает узел: обрезается по ширине пинов (как в вебе)
			var l := _dim_label(summary)
			l.clip_text = true
			l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			l.custom_minimum_size.x = 1
			l.tooltip_text = summary
			gn.add_child(l)

	var ports := registry.ports(n)
	var ins: Array = ports["inputs"]
	var outs: Array = ports["outputs"]
	var first := gn.get_child_count()
	for i in maxi(ins.size(), outs.size()):
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		var has_in := i < ins.size()
		var has_out := i < outs.size()
		if has_in:
			_fill_input(row, n, ins[i])
		var gap := Control.new()
		gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		gap.custom_minimum_size.x = 12
		gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(gap)
		if has_out:
			var out_label := Label.new()
			out_label.text = pin_label(outs[i])
			out_label.tooltip_text = "%s: %s" % [outs[i]["id"], outs[i]["type"]]
			out_label.mouse_filter = Control.MOUSE_FILTER_PASS
			row.add_child(out_label)
		gn.add_child(row)
		gn.set_slot(first + i,
			has_in, _type_id(ins[i]["type"]) if has_in else 0, pin_color(ins[i]["type"]) if has_in else Color.WHITE,
			has_out, _type_id(outs[i]["type"]) if has_out else 0, pin_color(outs[i]["type"]) if has_out else Color.WHITE)
	if gn.get_child_count() == 0:
		var pad := Control.new()
		pad.custom_minimum_size.y = 4
		gn.add_child(pad)
	add_child(gn)
	return gn


func _fill_input(row: HBoxContainer, n: Dictionary, pin: Dictionary) -> void:
	var caption := pin_label(pin)
	if caption != "":
		var l := Label.new()
		l.text = caption
		l.tooltip_text = "%s: %s" % [pin["id"], pin["type"]]
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		row.add_child(l)
	var kind: String = registry.pin_type(pin["type"]).get("literal", "")
	if kind == "" or pin.get("noLiteral", false) or state.is_linked([n["id"], pin["id"]], "in"):
		return
	var props: Dictionary = n.get("props", {})
	var value: Variant = props[pin["id"]] if props.has(pin["id"]) else pin.get("default")
	var id: String = n["id"]
	var pin_id: String = pin["id"]
	if readonly:
		row.add_child(_dim_label("" if value == null else BpSchema._text(value)))
	elif kind == "boolean":
		var box := CheckBox.new()
		box.button_pressed = value == true
		box.toggled.connect(func(on: bool) -> void: state.set_props(id, {pin_id: on}))
		row.add_child(box)
	else:
		var edit := LineEdit.new()
		edit.text = "" if value == null else BpSchema._text(value)
		edit.custom_minimum_size.x = 64
		edit.expand_to_text_length = true
		edit.select_all_on_focus = true
		edit.placeholder_text = text.t("ui.selector", "selector") if kind == "selector" else ""
		edit.set_meta("bp_literal", pin_id)
		var commit := func() -> void:
			var v: Variant = parse_number(edit.text) if kind == "number" else edit.text
			if typeof(v) != typeof(value) or v != value:
				state.set_props(id, {pin_id: v})
		edit.text_submitted.connect(func(_t: String) -> void: edit.release_focus())
		edit.focus_exited.connect(commit)
		row.add_child(edit)


## Короткая строка под заголовком: настройки узла (оператор, имя...).
func _summary(n: Dictionary, def: Dictionary) -> String:
	var props := registry.props_of(n)
	var parts: Array = []
	for p in def.get("props", []):
		var v: Variant = props.get(p["id"])
		var type: String = p.get("type", "string")
		if v == null or (v is String and v == "") or type in ["code", "text", "pins", "color"] or v is Dictionary or v is Array:
			continue
		if type == "boolean":
			if v == true:
				parts.append(text.label(p.get("label"), p["id"]))
		elif type == "variable":
			var shown := str(v)
			for x in state.bp.get("variables", []):
				if x is Dictionary and x.get("id") == v:
					shown = str(x.get("name", v))
			parts.append(shown)
		elif type == "select":
			var shown := BpSchema._text(v)
			for o in p.get("options", []):
				if o["value"] == v:
					shown = text.label(o.get("label"), shown)
			parts.append(shown)
		else:
			parts.append(BpSchema._text(v))
	var s := " · ".join(parts)
	return s.substr(0, 47) + "…" if s.length() > 48 else s


func _sync_frames() -> void:
	var seen := {}
	for c in state.bp.get("comments", []):
		var id: String = c["id"]
		seen[id] = true
		var frame: GraphFrame = _frames.get(id)
		if frame == null:
			frame = GraphFrame.new()
			_counter += 1
			frame.name = "bp_frame_%d" % _counter
			frame.autoshrink_enabled = false
			frame.resizable = not readonly
			add_child(frame)
			move_child(frame, 0)
			_frames[id] = frame
			_ids[frame.name] = id
		frame.title = c.get("text", "")
		frame.tint_color_enabled = c.has("color")
		if c.has("color"):
			frame.tint_color = Color(css_color(c["color"], DEFAULT_HEAD), 0.35)
		frame.position_offset = Vector2(c["pos"][0], c["pos"][1])
		frame.size = Vector2(maxi(c["size"][0], 32), maxi(c["size"][1], 32))
	for id in _frames.keys():
		if not seen.has(id):
			var frame: GraphFrame = _frames[id]
			_ids.erase(frame.name)
			_frames.erase(id)
			remove_child(frame)
			frame.queue_free()
	# узлы, чей центр внутри рамки, двигаются вместе с ней
	for id in _nodes:
		var gn: GraphNode = _nodes[id]
		if get_element_frame(gn.name) != null:
			detach_graph_element_from_frame(gn.name)
		var centre := gn.position_offset + gn.get_combined_minimum_size() / 2.0
		for cid in _frames:
			var frame: GraphFrame = _frames[cid]
			if Rect2(frame.position_offset, frame.size).has_point(centre):
				attach_graph_element_to_frame(gn.name, frame.name)
				break


func _sync_connections() -> void:
	clear_connections()
	for l in state.bp["links"]:
		var a: Variant = state.node(l["from"][0])
		var b: Variant = state.node(l["to"][0])
		if a == null or b == null:
			continue
		var from_port := _port_index(a, "out", l["from"][1])
		var to_port := _port_index(b, "in", l["to"][1])
		if from_port < 0 or to_port < 0:
			continue
		connect_node(_nodes[a["id"]].name, from_port, _nodes[b["id"]].name, to_port)
	_mark_selected_link()


func _mark_selected_link() -> void:
	for c in get_connection_list():
		var l: Variant = _link_of(c["from_node"], c["from_port"], c["to_node"], c["to_port"])
		var on: bool = l != null and state.selected_link != null and BpState.same_link(l, state.selected_link)
		set_connection_activity(c["from_node"], c["from_port"], c["to_node"], c["to_port"], 1.0 if on else 0.0)


func _apply_selection() -> void:
	_syncing = true
	for id in _nodes:
		_nodes[id].selected = state.selection.has(id)
	for id in _frames:
		_frames[id].selected = state.selected_comments.has(id)
	_syncing = false
	_mark_selected_link()


# ----------------------------------------------------------------- вид -> состояние

func _on_connection_request(from_node: StringName, from_port: int, to_node: StringName, to_port: int) -> void:
	if readonly:
		return
	var l: Variant = _link_of(from_node, from_port, to_node, to_port)
	if l != null:
		state.connect_pins(l["from"], l["to"])


func _on_disconnection_request(from_node: StringName, from_port: int, to_node: StringName, to_port: int) -> void:
	if readonly:
		return
	var l: Variant = _link_of(from_node, from_port, to_node, to_port)
	if l != null:
		state.remove_link(l)


func _on_connection_to_empty(from_node: StringName, from_port: int, release_position: Vector2) -> void:
	var ref: Variant = _pin_ref(from_node, "out", from_port)
	if ref != null and not readonly:
		search_requested.emit(to_graph(release_position), {"ref": ref, "side": "out", "type": registry.pin(state.node(ref[0]), "out", ref[1])["type"]})


func _on_connection_from_empty(to_node: StringName, to_port: int, release_position: Vector2) -> void:
	var ref: Variant = _pin_ref(to_node, "in", to_port)
	if ref != null and not readonly:
		search_requested.emit(to_graph(release_position), {"ref": ref, "side": "in", "type": registry.pin(state.node(ref[0]), "in", ref[1])["type"]})


func _on_popup_request(at_position: Vector2) -> void:
	if not readonly:
		search_requested.emit(to_graph(at_position), {})


func _on_selection_signal(_node: Node) -> void:
	if _syncing or _selection_dirty:
		return
	_selection_dirty = true
	push_selection.call_deferred()


## Передать выделение вида в состояние.
func push_selection() -> void:
	_selection_dirty = false
	var ids: Array = []
	var comments: Array = []
	for id in _nodes:
		if _nodes[id].selected:
			ids.append(id)
	for id in _frames:
		if _frames[id].selected:
			comments.append(id)
	if ids != state.selection.keys() or comments != state.selected_comments.keys() or (state.selected_link != null and not (ids.is_empty() and comments.is_empty())):
		state.select(ids, false, comments)


func _on_end_node_move() -> void:
	if readonly:
		sync_now()
		return
	state.mutate(func() -> void:
		for id in _nodes:
			var n: Variant = state.node(id)
			if n != null:
				var p: Vector2 = _nodes[id].position_offset
				n["pos"] = [BpState.snap(p.x), BpState.snap(p.y)]
		for id in _frames:
			var c: Variant = state.comment(id)
			if c != null:
				var p: Vector2 = _frames[id].position_offset
				c["pos"] = [BpState.snap(p.x), BpState.snap(p.y)])


func _on_frame_rect_changed(frame: GraphFrame, new_rect: Rect2) -> void:
	var id: Variant = _ids.get(frame.name)
	if id == null or readonly or _syncing:
		return
	state.update_comment(id, {
		"pos": [BpState.snap(new_rect.position.x), BpState.snap(new_rect.position.y)],
		"size": [BpState.snap(new_rect.size.x), BpState.snap(new_rect.size.y)],
	})


func _on_delete_request(_names: Array) -> void:
	delete_selection()


func delete_selection() -> void:
	if readonly:
		return
	if state.selected_link == null:
		push_selection()
	state.delete_selection()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var c := get_closest_connection_at_point(event.position, 6.0)
		if c.is_empty():
			if state.selected_link != null:
				state.select_link(null)
			return
		var l: Variant = _link_of(c["from_node"], c["from_port"], c["to_node"], c["to_port"])
		if l == null:
			return
		if event.alt_pressed and not readonly:
			state.remove_link(l)
		else:
			state.select_link(l)
		accept_event()
	elif event is InputEventKey and event.pressed and not event.echo and not readonly:
		var ctrl: bool = event.ctrl_pressed or event.meta_pressed
		if ctrl and event.keycode == KEY_Z and not event.shift_pressed:
			state.undo()
		elif ctrl and (event.keycode == KEY_Y or (event.keycode == KEY_Z and event.shift_pressed)):
			state.redo()
		elif ctrl and event.keycode == KEY_A:
			state.select_all()
		elif not ctrl and event.keycode == KEY_C:
			comment_selection()
		elif not ctrl and event.keycode == KEY_F:
			fit(not state.selection.is_empty())
		elif not ctrl and event.keycode == KEY_TAB:
			search_requested.emit(to_graph(get_local_mouse_position()), {})
		else:
			return
		accept_event()


# ------------------------------------------------------------------- буфер обмена

func copy_selection() -> void:
	push_selection()
	var clip: Variant = state.copy()
	if clip == null:
		return
	_clip_text = BpSchema.stringify(clip)
	if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
		DisplayServer.clipboard_set(_clip_text)


func cut_selection() -> void:
	copy_selection()
	delete_selection()


func _clip() -> Variant:
	var s := _clip_text
	if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD) and DisplayServer.clipboard_has():
		s = DisplayServer.clipboard_get()
	var json := JSON.new()
	if s == "" or json.parse(s) != OK or not (json.data is Dictionary):
		return null
	return BpSchema._ints(json.data)


func paste_at_mouse() -> void:
	paste(to_graph(get_local_mouse_position()))


## Вставить буфер так, чтобы левый верхний угол пришёл в точку графа `at`.
func paste(at: Vector2) -> Array:
	if readonly:
		return []
	return state.paste(_clip(), [at.x, at.y])


func duplicate_selection() -> void:
	if readonly:
		return
	push_selection()
	var clip: Variant = state.copy()
	var box: Variant = state.bounds(state.selection.keys(), measure)
	if clip != null and box != null:
		state.paste(clip, [box["x"] + 24, box["y"] + 24])


## Комментарий-рамка вокруг выделенного (или пустая рамка в центре вида).
func comment_selection() -> String:
	if readonly:
		return ""
	push_selection()
	var box: Variant = state.bounds(state.selection.keys(), measure) if not state.selection.is_empty() else null
	if box == null:
		var c := to_graph(size / 2.0)
		return state.add_comment([c.x - 120, c.y - 60], [240, 120], text.t("ui.commentText", "Comment"))
	return state.add_comment([box["x"] - 24, box["y"] - 48], [box["w"] + 48, box["h"] + 72], text.t("ui.commentText", "Comment"))


# --------------------------------------------------------------------------- вид

## Точка графа под точкой холста.
func to_graph(local: Vector2) -> Vector2:
	return (local + scroll_offset) / zoom


## Размер узла на холсте (для узлов без своего размера).
func measure(id: String) -> Array:
	var gn: GraphNode = _nodes.get(id)
	if gn == null:
		return [0, 0]
	var s := gn.size if gn.size.x > 0 else gn.get_combined_minimum_size()
	return [s.x, s.y]


## Показать всё (или только выделенное).
func fit(only_selection: bool = false) -> void:
	var box: Variant = state.bounds(state.selection.keys() if only_selection else [], measure)
	if box == null:
		return
	var rect := Rect2(box["x"], box["y"], maxf(box["w"], 1.0), maxf(box["h"], 1.0))
	for c in state.bp.get("comments", []) if not only_selection else []:
		rect = rect.merge(Rect2(c["pos"][0], c["pos"][1], c["size"][0], c["size"][1]))
	var room := size - Vector2(80, 80)
	zoom = clampf(minf(room.x / rect.size.x, room.y / rect.size.y), zoom_min, 1.0)
	scroll_offset = rect.get_center() * zoom - size / 2.0


## Выделить узел и показать его в центре.
func focus_node(id: String) -> void:
	var gn: GraphNode = _nodes.get(id)
	if gn == null:
		return
	state.select([id])
	scroll_offset = (gn.position_offset + gn.size / 2.0) * zoom - size / 2.0


## Элемент узла на холсте (тесты, расширения).
func node_control(id: String) -> GraphNode:
	return _nodes.get(id)


func frame_control(id: String) -> GraphFrame:
	return _frames.get(id)


# -------------------------------------------------------------- перетаскивание из палитры

func _can_drop_data(_at: Vector2, data: Variant) -> bool:
	return not readonly and data is Dictionary and data.has("bp_node_type")


func _drop_data(at: Vector2, data: Variant) -> void:
	var p := to_graph(at)
	state.add_node(data["bp_node_type"], [p.x, p.y], data.get("props", {}))


# ------------------------------------------------------------------- помощники

func pin_label(pin: Dictionary) -> String:
	if pin["type"] == "exec" and pin["id"] in ["exec", "then"]:
		return ""
	return text.label(pin.get("label"), pin["id"])


func pin_color(type: String) -> Color:
	return css_color(registry.pin_type(type).get("color", ""), DEFAULT_PIN)


## Цвет из строки CSS (`#rgb`, `#rrggbb`, имя); `fallback`, если не разобралась.
static func css_color(s: Variant, fallback: Color) -> Color:
	if not (s is String) or s == "":
		return fallback
	return Color.from_string(s, fallback)


## Число из текста поля: пусто или не число - 0; целое остаётся целым.
static func parse_number(s: String) -> Variant:
	var t := s.strip_edges().replace(",", ".")
	if not t.is_valid_float():
		return 0
	var f := t.to_float()
	return int(f) if f == floorf(f) and absf(f) < 1e15 else f


func _dim_label(s: String) -> Label:
	var l := Label.new()
	l.text = s
	l.modulate.a = 0.6
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	return l


func _tint_titlebar(gn: GraphNode, color: Color) -> void:
	for style_name in ["titlebar", "titlebar_selected"]:
		var sb := gn.get_theme_stylebox(style_name)
		if sb is StyleBoxFlat:
			var tinted: StyleBoxFlat = sb.duplicate()
			tinted.bg_color = color.lightened(0.18) if style_name == "titlebar_selected" else color
			gn.add_theme_stylebox_override(style_name, tinted)
	var bright := color.get_luminance() > 0.6
	gn.add_theme_color_override("title_color", Color(0.08, 0.08, 0.1) if bright else Color(0.96, 0.96, 0.98))


func _type_id(type: String) -> int:
	if _type_ids.has(type):
		return _type_ids[type]
	var id := _type_ids.size()
	_type_ids[type] = id
	# GraphEdit сам пропускает только равные типы; остальные пары - по правилу реестра.
	# Окончательно решает `BpState.connect_pins`.
	for other in _type_ids:
		var oid: int = _type_ids[other]
		if registry.can_connect(type, other) or registry.can_connect(other, type):
			add_valid_connection_type(id, oid)
			add_valid_connection_type(oid, id)
	return id


func _port_index(n: Dictionary, side: String, pin_id: String) -> int:
	var ports := registry.ports(n)
	var list: Array = ports["inputs"] if side == "in" else ports["outputs"]
	for i in list.size():
		if list[i]["id"] == pin_id:
			return i
	return -1


func _pin_ref(node_name: StringName, side: String, port: int) -> Variant:
	var id: Variant = _ids.get(node_name)
	if id == null:
		return null
	var n: Variant = state.node(id)
	if n == null:
		return null
	var ports := registry.ports(n)
	var list: Array = ports["inputs"] if side == "in" else ports["outputs"]
	return [id, list[port]["id"]] if port >= 0 and port < list.size() else null


func _link_of(from_node: StringName, from_port: int, to_node: StringName, to_port: int) -> Variant:
	var a: Variant = _pin_ref(from_node, "out", from_port)
	var b: Variant = _pin_ref(to_node, "in", to_port)
	return {"from": a, "to": b} if a != null and b != null else null
