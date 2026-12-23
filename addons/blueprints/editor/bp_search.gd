@tool
class_name BpSearch
extends PopupPanel
## Всплывающий поиск блоков в точке холста. Если тянули провод (`from`), показываются только блоки
## с подходящим пином, и новый блок сразу соединяется.

var editor: BpEditor
var _edit: LineEdit
var _list: ItemList
var _at := Vector2.ZERO
var _from := {}


func _init() -> void:
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(260, 320)
	add_child(box)
	_edit = LineEdit.new()
	_edit.text_changed.connect(func(_s: String) -> void: _fill())
	_edit.text_submitted.connect(func(_s: String) -> void: _choose(0))
	_edit.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventKey and e.pressed and e.keycode == KEY_DOWN and _list.item_count > 0:
			_list.grab_focus()
			_list.select(0))
	box.add_child(_edit)
	_list = ItemList.new()
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.item_activated.connect(_choose)
	_list.item_clicked.connect(func(i: int, _p: Vector2, button: int) -> void:
		if button == MOUSE_BUTTON_LEFT:
			_choose(i))
	box.add_child(_list)


## at - точка графа; screen - где показать окно; from - `{ ref, side, type }` или пусто.
func open(at: Vector2, screen: Vector2i, from: Dictionary = {}) -> void:
	_at = at
	_from = from
	_edit.text = ""
	_edit.placeholder_text = editor.text.t("ui.searchBlocks", "Search blocks")
	_fill()
	popup(Rect2i(screen, Vector2i(280, 340)))
	_edit.grab_focus()


## Типы блоков в списке (по порядку).
func shown_types() -> Array:
	var out: Array = []
	for i in _list.item_count:
		if _list.get_item_metadata(i) is String:
			out.append(_list.get_item_metadata(i))
	return out


func set_query(q: String) -> void:
	_edit.text = q
	_fill()


## Пин блока `def`, к которому можно подключить тянущийся провод (или null).
func fitting_pin(def: Dictionary) -> Variant:
	if _from.is_empty():
		return null
	var ports := editor.registry.ports_for(def["type"], BpRegistry.default_props(def))
	if _from["side"] == "out":
		for p in ports["inputs"]:
			if editor.registry.can_connect(_from["type"], p["type"]):
				return p
	else:
		for p in ports["outputs"]:
			if editor.registry.can_connect(p["type"], _from["type"]):
				return p
	return null


func _fill() -> void:
	_list.clear()
	var filter := Callable() if _from.is_empty() else func(def: Dictionary) -> bool: return fitting_pin(def) != null
	for group in editor.grouped_defs(_edit.text, filter):
		var head := _list.add_item(editor.text.category(group[0], editor.registry), null, false)
		_list.set_item_disabled(head, true)
		for def in group[1]:
			var i := _list.add_item("    " + editor.text.node_title(def, def["type"]))
			_list.set_item_metadata(i, def["type"])
			_list.set_item_tooltip(i, editor.text.node_desc(def))
	if _list.item_count == 0:
		var none := _list.add_item(editor.text.t("ui.nothingFound", "Nothing found"), null, false)
		_list.set_item_disabled(none, true)


## Выбрать пункт списка (0 при Enter в поле - первый блок).
func _choose(index: int) -> void:
	var type: Variant = _list.get_item_metadata(index) if index < _list.item_count else null
	if not (type is String):
		var types := shown_types()
		if types.is_empty():
			return
		type = types[0]
	choose_type(type)


func choose_type(type: String) -> String:
	var def: Dictionary = editor.registry.get_def(type)
	var pin: Variant = fitting_pin(def)
	var from := _from
	hide()
	var state := editor.state
	state.begin()
	var id := state.add_node(type, [_at.x, _at.y], editor.initial_props(type))
	if id != "" and pin != null:
		if from["side"] == "out":
			state.connect_pins(from["ref"], [id, pin["id"]])
		else:
			state.connect_pins([id, pin["id"]], from["ref"])
	state.end()
	return id
