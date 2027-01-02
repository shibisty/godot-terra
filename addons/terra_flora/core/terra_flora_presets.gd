@tool
class_name TerraFloraPresets
extends RefCounted
## Наборы признаков деревьев и камней (presets/*.json). Запись хранит только отличия от родителя ("extends"): словари
## сливаются по ключам, списки словарей с "id" — по id, прочее заменяется целиком. Перенесено из старой Terra.


## {id: запись} из файла; пусто — файла нет или он испорчен.
static func load_file(path: String) -> Dictionary:
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return d["presets"] if d is Dictionary and d.get("presets") is Dictionary else {}


## Запись со всеми предками; {} — нет такой (или предки по кругу).
static func resolved(table: Dictionary, id: String, _depth := 0) -> Dictionary:
	if not table.has(id) or _depth > 16:
		return {}
	var own: Dictionary = table[id]
	var parent := str(own.get("extends", ""))
	var out: Dictionary = merge(resolved(table, parent, _depth + 1) if parent != "" else {}, own)
	out.erase("extends")
	return out


## Имена записей для списка в инспекторе: «id, id, …».
static func hint(table: Dictionary) -> String:
	return ",".join(PackedStringArray(table.keys()))


## Слить over поверх base (копия).
static func merge(base: Variant, over: Variant) -> Variant:
	if base is Dictionary and over is Dictionary:
		var out: Dictionary = (base as Dictionary).duplicate(true)
		for k in over:
			if k != "extends":
				out[k] = merge(out[k], over[k]) if out.has(k) else _dup(over[k])
		return out
	if base is Array and over is Array and _is_id_list(base) and _is_id_list(over):
		var out: Array = (base as Array).duplicate(true)
		for item: Dictionary in over:
			var at := out.find_custom(func(x: Dictionary) -> bool: return str(x["id"]) == str(item["id"]))
			if at >= 0:
				out[at] = merge(out[at], item)
			else:
				out.append(_dup(item))
		return out
	return _dup(over)


static func _dup(v: Variant) -> Variant:
	return v.duplicate(true) if v is Dictionary or v is Array else v


static func _is_id_list(a: Array) -> bool:
	return not a.is_empty() and a.all(func(x: Variant) -> bool: return x is Dictionary and (x as Dictionary).has("id"))
