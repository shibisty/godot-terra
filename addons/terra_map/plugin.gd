@tool
extends EditorPlugin
## Главный экран «Terra 2D» рядом с 2D / 3D / Script (T4): вкладка «Карта» — вся карта сверху
## (addons/terra/editor/terra_map_2d.gd). Отдельный плагин: у основного Terra нет своего главного экрана, иначе
## выделение рельефа переключало бы на этот экран (как в old). Вкладки лабораторий old (материалы, растения, камни)
## не переносятся — материалы теперь наши BpMaterial (T5).

const Map := preload("res://addons/terra/editor/terra_map_2d.gd")

var root: TabContainer
var map: Control


func _enter_tree() -> void:
	root = TabContainer.new()
	root.name = "TerraMain"
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	map = Map.new()
	map.name = "Карта"
	root.add_child(map)
	EditorInterface.get_editor_main_screen().add_child(root)
	root.hide()
	print("Terra 2D: main screen «Terra 2D» → «Карта»")


func _exit_tree() -> void:
	if root:
		root.queue_free()
		root = null


func _has_main_screen() -> bool:
	return true


func _make_visible(visible: bool) -> void:
	if root:
		root.visible = visible
		if visible:
			map.activate()


## «Terra 2D», не «Terra»: в 4.8 главные экраны — тоже доки (EditorDock), и раскладка редактора ищет док по
## заголовку — с именем «Terra» экран попадал на место панели Terra справа (самопроверка 20.12).
func _get_plugin_name() -> String:
	return "Terra 2D"


func _get_plugin_icon() -> Texture2D:
	return EditorInterface.get_editor_theme().get_icon(&"Image", &"EditorIcons")
