@tool
class_name BpPaths
## Где лежат данные редакторов blueprints (проекты частиц, звука, материалов, шейдеров, свои меши и текстуры).
##
## В редакторе Godot и при запуске из него — в проекте: настройка проекта `blueprints/data_dir` (по умолчанию
## `res://blueprints`), чтобы данные лежали в git и переезжали вместе с игрой. В собранной игре `res://` не пишется —
## там `user://`. Переменная окружения `BP_DATA_DIR` или `override()` задают папку явно (тесты и самопроверки пишут в
## `user://`, а не в проект).
##
## Раньше всё лежало в `user://<вид>`: при первом обращении, если папки в проекте ещё нет, файлы оттуда копируются
## (не переносятся — старые остаются на месте).

const SETTING := "blueprints/data_dir"
const DEFAULT := "res://blueprints"

static var _root := ""
static var _checked := {}


static func root() -> String:
	if _root != "":
		return _root
	var env := OS.get_environment("BP_DATA_DIR")
	if env != "":
		_root = env
	elif OS.get_environment("BP_EDITOR_SELFTEST") != "" or OS.get_environment("TERRA_SELFTEST") != "":
		# самопроверки редактора в проект не пишут. Здесь, а не через override(): редактор перезагружает скрипты, и
		# статические переменные (заданная папка) при этом сбрасываются
		_root = "user://bp_selftest"
	elif OS.has_feature("editor"):
		_root = str(ProjectSettings.get_setting(SETTING, DEFAULT))
		if _root == "":
			_root = DEFAULT
	else:
		_root = "user://"
	return _root


## Задать папку явно ("" — снова по правилам root()).
static func override(dir: String) -> void:
	_root = dir
	_checked = {}


## Папка данных вида kind ("particles", "sound", "materials", "shaders", "meshes", "textures").
static func dir(kind: String) -> String:
	var d := root().path_join(kind)
	if not _checked.has(d):
		_checked[d] = true
		_adopt("user://".path_join(kind), d)
	return d


# Файлы прежнего места — в новое, если нового ещё нет.
static func _adopt(from: String, to: String) -> void:
	if from == to or to.begins_with("user://") or DirAccess.dir_exists_absolute(to) or not DirAccess.dir_exists_absolute(from):
		return
	var files := DirAccess.get_files_at(from)
	if files.is_empty():
		return
	if DirAccess.make_dir_recursive_absolute(to) != OK:
		return
	var n := 0
	for f in files:
		if DirAccess.copy_absolute(from.path_join(f), to.path_join(f)) == OK:
			n += 1
	print("Blueprints: %d файлов скопировано из %s в %s (прежние остаются на месте)" % [n, from, to])
