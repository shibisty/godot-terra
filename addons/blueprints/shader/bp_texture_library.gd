@tool
class_name BpTextureLibrary
extends RefCounted
## Библиотека картинок, которые читает узел «Картинка» (по имени, без расширения): встроенные
## (addons/blueprints/shader/textures - те же, что генерирует веб-редактор) и свои (<папка данных BpPaths>/textures).
## Картинки читаются как есть, без импорта Godot: байты sRGB, мипмапы, повтор - как в вебе.

const BUILTIN_DIR := "res://addons/blueprints/shader/textures"
static var USER_DIR: String:
	get:
		return BpPaths.dir("textures")
const EXTENSIONS := ["png", "jpg", "jpeg", "webp", "bmp", "tga"]

static var _cache := {}


## Имена картинок: встроенные, затем свои.
static func names() -> Array:
	var out: Array = []
	for dir in [BUILTIN_DIR, USER_DIR]:
		for f in _files(dir):
			var n: String = f.get_basename()
			if not out.has(n):
				out.append(n)
	return out


static func has(image: String) -> bool:
	return _path(image) != ""


## Текстура по имени (null - такой нет).
static func texture(image: String) -> Texture2D:
	if _cache.has(image):
		return _cache[image]
	var path := _path(image)
	if path == "":
		return null
	var img := Image.load_from_file(path)
	if img == null or img.is_empty():
		return null
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_cache[image] = tex
	return tex


## Добавить картинку из файла в свою библиотеку; возвращает её имя ("" - не вышло).
static func add_file(source: String) -> String:
	if not EXTENSIONS.has(source.get_extension().to_lower()):
		return ""
	DirAccess.make_dir_recursive_absolute(USER_DIR)
	var target := USER_DIR.path_join(source.get_file())
	if DirAccess.copy_absolute(source, target) != OK:
		return ""
	var image := source.get_file().get_basename()
	_cache.erase(image)
	return image


static func _path(image: String) -> String:
	for dir in [USER_DIR, BUILTIN_DIR]:
		for ext in EXTENSIONS:
			var p: String = dir.path_join(image + "." + ext)
			if FileAccess.file_exists(p):
				return p
	return ""


static func _files(dir: String) -> Array:
	if not DirAccess.dir_exists_absolute(dir):
		return []
	var out: Array = []
	for f in DirAccess.get_files_at(dir):
		if EXTENSIONS.has(f.get_extension().to_lower()):
			out.append(f)
	return out
