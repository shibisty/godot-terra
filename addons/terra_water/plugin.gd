@tool
extends EditorPlugin
## Terra — инструмент «Вода» (план воды, WT0): узел TerraOcean (мировой океан) и панель «Вода» справа - выбрать или
## создать море в сцене, уровень, ветер (Бофорт и направление), пресет воды, качество, пена, зыбь, пауза, просмотр
## в редакторе. Отдельно от панели Terra (рельеф); море связывается с рельефом (TerraTerrain) полем terrain.
## WT3-WT5: водоёмы - TerraLake, TerraRiver, TerraPuddles (раздел «Водоёмы» панели, гизмо: уровень и радиус озера,
## участок луж; «Озеро кликом» - клик во вьюпорте 3D).

const Dock := preload("res://addons/terra_water/editor/water_dock.gd")
const BodyGizmo := preload("res://addons/terra_water/editor/water_body_gizmo.gd")

var _dock: Control
## 24.11: панель в прокрутке — её минимум (перенос текста в скрытой вкладке, длинный список) не растягивает
## колонку вкладок и весь редактор за пределы окна (замер: колонка 1628×3074 при окне 2054 по высоте).
var _wrap: ScrollContainer
var _gizmo: EditorNode3DGizmoPlugin


func _enter_tree() -> void:
	_dock = Dock.new()
	_dock.plugin = self
	_dock.name = "Вода"
	_dock.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_dock.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_wrap = ScrollContainer.new()
	_wrap.name = _dock.name
	_wrap.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_wrap.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_wrap.add_child(_dock)
	add_control_to_dock(DOCK_SLOT_RIGHT_UL, _wrap)
	EditorInterface.get_selection().selection_changed.connect(_on_selection)
	scene_changed.connect(func(_r): _dock.refresh_list())
	_gizmo = BodyGizmo.new()
	_gizmo.plugin = self
	add_node_3d_gizmo_plugin(_gizmo)
	# «Озеро кликом»: клик во вьюпорте при любом выделении (только в этом режиме - иначе события не трогаем)
	set_input_event_forwarding_always_enabled()


func _exit_tree() -> void:
	var sel := EditorInterface.get_selection()
	if sel.selection_changed.is_connected(_on_selection):
		sel.selection_changed.disconnect(_on_selection)
	if _gizmo:
		remove_node_3d_gizmo_plugin(_gizmo)
		_gizmo = null
	if _dock:
		remove_control_from_docks(_wrap)
		_wrap.queue_free()
		_wrap = null
		_dock = null


func _on_selection() -> void:
	for n in EditorInterface.get_selection().get_selected_nodes():
		if n is TerraOcean:
			_dock.bind(n)
			return
		if n is TerraWaterBody:
			_dock.refresh_bodies()
			_dock.bind_body(n)
			return
		if n is Path3D and n.get_parent() is TerraWaterBody:
			_dock.bind_body(n.get_parent())
			return


func _forward_3d_gui_input(cam: Camera3D, event: InputEvent) -> int:
	if _dock == null or not _dock.pick_lake:
		return AFTER_GUI_INPUT_PASS
	if event is InputEventKey and (event as InputEventKey).pressed and (event as InputEventKey).keycode == KEY_ESCAPE:
		_dock.pick_lake = false
		return AFTER_GUI_INPUT_STOP
	var mb := event as InputEventMouseButton
	if mb == null or mb.button_index != MOUSE_BUTTON_LEFT:
		return AFTER_GUI_INPUT_PASS
	if not mb.pressed:
		return AFTER_GUI_INPUT_STOP
	var hit = _dock.raycast_scene(cam.project_ray_origin(mb.position), cam.project_ray_normal(mb.position))
	_dock.pick_lake = false
	if hit != null:
		_dock.add_lake(hit, true)
	return AFTER_GUI_INPUT_STOP


## Корень редактируемой сцены (панель создаёт море в нём).
func scene_root() -> Node:
	return EditorInterface.get_edited_scene_root()


func mark_unsaved() -> void:
	EditorInterface.mark_scene_as_unsaved()


func select(n: Node) -> void:
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(n)
