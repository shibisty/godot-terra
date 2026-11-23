@tool
class_name TerraPlugin
extends RefCounted
## 23.11: плагин Terra — минимальный интерфейс. Плагин — папка с plugin.gd (наследник TerraPlugin) в
## res://addons/terra/plugins/<id>/ (идут с Terra) или res://terra_plugins/<id>/ (свои, проекта); находит и создаёт их
## TerraPlugins (один раз, «Перечитать» — TerraPlugins.rescan()). Методы ниже — точки расширения; плагин
## переопределяет только свои и перечисляет их в provides().
##
## Точки расширения:
##  * "image" — чтение картинок по расширению файла (кисти, карты высот, фото материалов): image_extensions(),
##    load_image(path). Встроенный Image.load_from_file — запасной путь, когда плагин не справился.


## Уникальное имя (как папка).
func plugin_id() -> String:
	return ""


## Имя для людей.
func plugin_name() -> String:
	return plugin_id()


## Какие точки расширения есть: ["image", …].
func provides() -> PackedStringArray:
	return PackedStringArray()


## image: расширения без точки, в нижнем регистре.
func image_extensions() -> PackedStringArray:
	return PackedStringArray()


## image: картинка или null (причину — push_warning). path — res://, user:// или путь файловой системы.
func load_image(_path: String) -> Image:
	return null
