@tool
extends EditorPlugin
## Главный экран «Terra» рядом с 2D / 3D / Script (отдельный плагин: у основного Terra нет своего главного экрана,
## иначе выделение рельефа переключало бы на этот экран). Вкладки: «Карта» (вся карта сверху —
## addons/terra/editor/terra_map_2d.gd), «Материалы» («Лаборатория материалов» — terra_material_panel.gd) и
## «Растения» («Лаборатория растений» — terra_plant_panel.gd).

const Map := preload("res://addons/terra/editor/terra_map_2d.gd")
const Materials := preload("res://addons/terra/editor/terra_material_panel.gd")
const Plants := preload("res://addons/terra/editor/terra_plant_panel.gd")

var root: TabContainer
var map: Control
var materials: Control
var plants: Control


func _enter_tree() -> void:
	root = TabContainer.new()
	root.name = "TerraMain"
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	map = Map.new()
	map.name = "Карта"
	root.add_child(map)
	materials = Materials.new()
	materials.name = "Материалы"
	root.add_child(materials)
	plants = Plants.new()
	plants.name = "Растения"
	root.add_child(plants)
	root.current_tab = int(EditorInterface.get_editor_settings().get_project_metadata("terra", "main_tab", 0))
	root.tab_changed.connect(func(i: int):
		EditorInterface.get_editor_settings().set_project_metadata("terra", "main_tab", i)
		if i == 0:
			map.activate())
	EditorInterface.get_editor_main_screen().add_child(root)
	root.hide()


func _exit_tree() -> void:
	if root:
		root.queue_free()
		root = null


func _has_main_screen() -> bool:
	return true


func _make_visible(visible: bool) -> void:
	if root:
		root.visible = visible
		if visible and root.current_tab == 0:
			map.activate()


func _get_plugin_name() -> String:
	return "Terra"


func _get_plugin_icon() -> Texture2D:
	return EditorInterface.get_editor_theme().get_icon(&"Image", &"EditorIcons")
