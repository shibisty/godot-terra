@tool
class_name BpText
extends RefCounted
## Переводы редактора графов: `t(ключ, английский текст, аргументы)`; `%s` заменяются аргументами по порядку.
## Словари - по порядку: первый, в котором есть ключ, побеждает; иначе английский текст.
## Ключи как в blueprintsjs: `ui.*`, `cat.<категория>`, `node.<тип>`, `desc.<тип>`, `label.<English label>`,
## `diag.<код>`, `graph.<тип графа>`.

var _dicts: Array = []


func _init(dictionaries: Array = []) -> void:
	_dicts = dictionaries


## Словари редактора для языка ("ru", "uk"; иначе пусто - английский).
static func editor_dictionaries(lang: String) -> Array:
	match lang.substr(0, 2):
		"ru":
			return [BpLocaleRu.DICT]
		"uk":
			return [BpLocaleUk.DICT]
	return []


func t(key: String, fallback: String = "", args: Array = []) -> String:
	var s := fallback
	for d in _dicts:
		if d.has(key):
			s = d[key]
			break
	for a in args:
		var i := s.find("%s")
		if i < 0:
			break
		s = s.substr(0, i) + str(a) + s.substr(i + 2)
	return s


func node_title(def: Variant, type: String) -> String:
	return t("node." + type, def["title"]) if def != null else type


func node_desc(def: Dictionary) -> String:
	return t("desc." + def["type"], def.get("description", ""))


func label(s: Variant, fallback: String = "") -> String:
	return t("label." + s, s) if s is String and s != "" else fallback


func category(cat: String, registry: BpRegistry) -> String:
	return t("cat." + cat, registry.category(cat).get("title", cat.capitalize()))


func diagnostic(d: Dictionary) -> String:
	# аргументы - английские подписи пинов и настроек: переводятся так же, как на узле
	var args: Array = d.get("args", []).map(func(a: Variant) -> Variant: return t("label." + a, a) if a is String else a)
	return t("diag." + d["code"], d["message"], args)
