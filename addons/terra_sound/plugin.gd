@tool
extends EditorPlugin
## Terra — инструмент «Звук»: панель «Звук» справа — банк правил (событие → звуки по диапазонам силы с плавным
## переходом), выбор звуков из библиотеки, прослушивание с ползунком силы.

const Dock := preload("res://addons/terra_sound/editor/terra_sound_dock.gd")

var _dock: Control


func _enter_tree() -> void:
	_dock = Dock.new()
	_dock.name = "Звук"
	_dock.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_control_to_dock(DOCK_SLOT_RIGHT_UL, _dock)


func _exit_tree() -> void:
	if _dock:
		remove_control_from_docks(_dock)
		_dock.queue_free()
		_dock = null
