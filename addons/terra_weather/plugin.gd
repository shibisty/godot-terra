@tool
extends EditorPlugin
## Terra - инструмент «Погода»: узел TerraWeather (время года, температура, осадки, ветер и то, что они сделали с землёй)
## и панель «Погода» справа.

const Dock := preload("res://addons/terra_weather/editor/weather_dock.gd")

var _dock: Control
## Панель в прокрутке: её минимум не растягивает колонку вкладок и весь редактор за пределы окна.
var _wrap: ScrollContainer


func _enter_tree() -> void:
	_dock = Dock.new()
	_dock.plugin = self
	_dock.name = "Погода"
	_dock.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_dock.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_wrap = ScrollContainer.new()
	_wrap.name = _dock.name
	_wrap.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_wrap.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_wrap.add_child(_dock)
	add_control_to_dock(DOCK_SLOT_RIGHT_UL, _wrap)
	EditorInterface.get_selection().selection_changed.connect(_on_selection)
	scene_changed.connect(func(_r: Node) -> void: _dock.refresh_list())


func _exit_tree() -> void:
	var sel := EditorInterface.get_selection()
	if sel.selection_changed.is_connected(_on_selection):
		sel.selection_changed.disconnect(_on_selection)
	if _dock:
		remove_control_from_docks(_wrap)
		_wrap.queue_free()
		_wrap = null
		_dock = null


func _on_selection() -> void:
	for n in EditorInterface.get_selection().get_selected_nodes():
		if n is TerraWeather:
			_dock.bind(n)
			return


## Корень редактируемой сцены (панель создаёт погоду в нём).
func scene_root() -> Node:
	return EditorInterface.get_edited_scene_root()


func mark_unsaved() -> void:
	EditorInterface.mark_scene_as_unsaved()


func select(n: Node) -> void:
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(n)
