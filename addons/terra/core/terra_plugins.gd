@tool
class_name TerraPlugins
extends RefCounted
## 23.11: реестр плагинов Terra (TerraPlugin). Поиск — папки DIRS: <папка>/<id>/plugin.gd; порядок — как в DIRS, внутри —
## по имени папки; свои (res://terra_plugins) идут позже и для того же расширения картинки — главнее.

const DIRS := ["res://addons/terra/plugins", "res://terra_plugins"]
## Что Image.load_from_file читает сам (Godot 4).
const BUILTIN_IMAGE := ["png", "jpg", "jpeg", "webp", "bmp", "tga", "exr", "hdr", "svg", "ktx"]

static var _list: Array = []
static var _scanned := false


static func all() -> Array:
	if not _scanned:
		rescan()
	return _list


static func rescan() -> void:
	_scanned = true
	_list = []
	for dir in DIRS:
		if not DirAccess.dir_exists_absolute(dir):
			continue
		var subs := Array(DirAccess.get_directories_at(dir))
		subs.sort()
		for sub in subs:
			var path := str(dir).path_join(str(sub)).path_join("plugin.gd")
			if not ResourceLoader.exists(path):
				continue
			var scr = load(path)
			if not (scr is Script) or not (scr as Script).can_instantiate():
				push_warning("TerraPlugins: не скрипт: %s" % path)
				continue
			var p = (scr as Script).new()
			if not (p is TerraPlugin):
				push_warning("TerraPlugins: %s — не наследник TerraPlugin" % path)
				continue
			_list.append(p)


## Плагины с точкой расширения kind.
static func with(kind: String) -> Array:
	return all().filter(func(p): return (p as TerraPlugin).provides().has(kind))


## Расширения картинок: встроенные + плагинов.
static func image_extensions() -> PackedStringArray:
	var out := PackedStringArray(BUILTIN_IMAGE)
	for p in with("image"):
		for e in (p as TerraPlugin).image_extensions():
			if not out.has(e):
				out.append(e)
	return out


## Фильтр диалога: "*.png, *.dds, …".
static func image_filter() -> String:
	var f := PackedStringArray()
	for e in image_extensions():
		f.append("*." + e)
	return ", ".join(f)


## Картинка по пути: плагин этого расширения (последний найденный — главнее), иначе Image.load_from_file.
## null — не прочиталось.
static func load_image(path: String) -> Image:
	var ext := path.get_extension().to_lower()
	var ps := with("image")
	ps.reverse()
	for p in ps:
		if (p as TerraPlugin).image_extensions().has(ext):
			var img := (p as TerraPlugin).load_image(path)
			if img != null and not img.is_empty():
				return img
	var im := Image.load_from_file(path)
	return im if im != null and not im.is_empty() else null
