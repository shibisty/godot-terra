@tool
extends EditorPlugin
## Terra — инструмент «Звук»: панель «Звук» справа — банк правил (событие → звуки по диапазонам силы с плавным
## переходом), выбор звуков из библиотеки, прослушивание с ползунком силы.

const Dock := preload("res://addons/terra_sound/editor/terra_sound_dock.gd")

var _dock: Control
## 24.11: панель в прокрутке — её минимум (перенос текста в скрытой вкладке, длинный список) не растягивает
## колонку вкладок и весь редактор за пределы окна (замер: колонка 1628×3074 при окне 2054 по высоте).
var _wrap: ScrollContainer


func _enter_tree() -> void:
	_dock = Dock.new()
	_dock.name = "Звук"
	_dock.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_dock.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_wrap = ScrollContainer.new()
	_wrap.name = _dock.name
	_wrap.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_wrap.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_wrap.add_child(_dock)
	add_control_to_dock(DOCK_SLOT_RIGHT_UL, _wrap)


func _exit_tree() -> void:
	if _dock:
		remove_control_from_docks(_wrap)
		_wrap.queue_free()
		_wrap = null
		_dock = null
