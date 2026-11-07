@tool
extends EditorPlugin
## Terra — инструмент «Облака» (план погоды и облаков, WS0-WS1): узел TerraSky (небо, светила, звёзды, облака
## слоями по родам ВМО) и панель «Облака» справа - выбрать или создать небо в сцене, время суток, дата, место,
## пресет облаков, слои (род, вид, покрытие, высота, ветер, фаза жизни), качество, пауза времени. Отдельно от
## панелей Terra (рельеф) и «Вода».

const Dock := preload("res://addons/terra_sky/editor/sky_dock.gd")

var _dock: Control


func _enter_tree() -> void:
	_dock = Dock.new()
	_dock.plugin = self
	_dock.name = "Облака"
	_dock.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_control_to_dock(DOCK_SLOT_RIGHT_UL, _dock)
	EditorInterface.get_selection().selection_changed.connect(_on_selection)
	scene_changed.connect(func(_r): _dock.refresh_list())


func _exit_tree() -> void:
	var sel := EditorInterface.get_selection()
	if sel.selection_changed.is_connected(_on_selection):
		sel.selection_changed.disconnect(_on_selection)
	if _dock:
		remove_control_from_docks(_dock)
		_dock.queue_free()
		_dock = null


func _on_selection() -> void:
	for n in EditorInterface.get_selection().get_selected_nodes():
		if n is TerraSky:
			_dock.bind(n)
			return


## Корень редактируемой сцены (панель создаёт небо в нём).
func scene_root() -> Node:
	return EditorInterface.get_edited_scene_root()


func mark_unsaved() -> void:
	EditorInterface.mark_scene_as_unsaved()


func select(n: Node) -> void:
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(n)
