@tool
class_name BpPalette
extends VBoxContainer
## Палитра блоков: поиск и дерево по категориям. Двойной щелчок или Enter добавляет блок в центр вида,
## перетаскивание - в точку холста.

signal node_chosen(type: String)

var editor: BpEditor
var _search: LineEdit
var _tree: Tree


func _init() -> void:
	custom_minimum_size.x = 200
	_search = LineEdit.new()
	_search.clear_button_enabled = true
	_search.text_changed.connect(func(_s: String) -> void: render())
	add_child(_search)
	_tree = Tree.new()
	_tree.hide_root = true
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.item_activated.connect(_on_activated)
	_tree.set_drag_forwarding(_drag_data, Callable(), Callable())
	add_child(_tree)


func render() -> void:
	_search.placeholder_text = editor.text.t("ui.searchBlocks", "Search blocks")
	_tree.clear()
	var root := _tree.create_item()
	for group in editor.grouped_defs(_search.text):
		var cat: String = group[0]
		var head := _tree.create_item(root)
		head.set_text(0, editor.text.category(cat, editor.registry))
		head.set_selectable(0, false)
		head.set_custom_color(0, BpGraphView.css_color(editor.registry.category(cat).get("color", ""), BpGraphView.DEFAULT_PIN).lightened(0.35))
		for def in group[1]:
			var item := _tree.create_item(head)
			item.set_text(0, editor.text.node_title(def, def["type"]))
			item.set_tooltip_text(0, editor.text.node_desc(def))
			item.set_metadata(0, def["type"])


## Типы блоков, показанные сейчас (по порядку).
func shown_types() -> Array:
	var out: Array = []
	var root := _tree.get_root()
	if root == null:
		return out
	for head in root.get_children():
		for item in head.get_children():
			out.append(item.get_metadata(0))
	return out


func set_query(q: String) -> void:
	_search.text = q
	render()


func _on_activated() -> void:
	var item := _tree.get_selected()
	if item != null and item.get_metadata(0) is String:
		node_chosen.emit(item.get_metadata(0))


func _drag_data(_at: Vector2) -> Variant:
	var item := _tree.get_selected()
	if item == null or not (item.get_metadata(0) is String) or editor.readonly:
		return null
	var preview := Label.new()
	preview.text = item.get_text(0)
	_tree.set_drag_preview(preview)
	return {"bp_node_type": item.get_metadata(0), "props": editor.initial_props(item.get_metadata(0))}
