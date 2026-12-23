@tool
class_name BpSchema
extends RefCounted
## Формат графа и приведение сохранённого графа к нему.
##
## Порт packages/core/src/schema.ts из blueprintsjs (MIT). Граф - словарь, тот же JSON, что в вебе:
## `{ schema, id, name, type?, description?, nodes, links, comments?, editor?, ...поля плагинов }`,
## узел `{ id, type, pos: [x, y], size?, props?, collapsed?, disabled?, title?, lines?, color? }`,
## связь `{ from: [узел, пин], to: [узел, пин], type?, props? }`.

const SCHEMA_VERSION := 1
const BASE := ["schema", "id", "name", "type", "description", "nodes", "links", "comments", "editor"]
const _DIGITS := "0123456789abcdefghijklmnopqrstuvwxyz"

static var _counter := 0


## Короткий случайный id с приставкой (`bp_k3x9a1`).
static func uid(prefix: String = "id") -> String:
	_counter = (_counter + 1) % 1296
	var t := _base36(int(Time.get_unix_time_from_system() * 1000.0))
	var r := _base36(randi() % 1679616).lpad(4, "0")
	return "%s_%s%s%s" % [prefix, t.right(4), r, _base36(_counter)]


static func _base36(n: int) -> String:
	if n <= 0:
		return "0"
	var s := ""
	while n > 0:
		s = _DIGITS[n % 36] + s
		n /= 36
	return s


## Новый граф из частичных данных. С реестром его плагины заполняют свои поля.
static func create_blueprint(init: Dictionary, registry: BpRegistry = null) -> Dictionary:
	var raw := init.duplicate()
	if not (raw.get("id") is String) or raw["id"] == "":
		raw["id"] = uid("bp")
	return normalize_blueprint(raw, registry)


## Приводит любой сохранённый граф к текущей схеме и отбрасывает то, что не может быть верным
## (связи без обоих концов, нечисловые координаты...). Незнакомые ядру поля остаются как есть;
## плагины реестра затем приводят свои (`normalize`). Миграции со старых схем - сюда.
static func normalize_blueprint(raw: Variant, registry: BpRegistry = null) -> Dictionary:
	var r: Dictionary = raw if raw is Dictionary else {}
	var nodes: Array = []
	var ids := {}
	var raw_nodes: Variant = r.get("nodes")
	for n in (raw_nodes if raw_nodes is Array else []):
		if not (n is Dictionary) or not (n.get("id") is String) or n["id"] == "" or not (n.get("type") is String):
			continue
		var pos: Variant = n.get("pos")
		var out := {"id": n["id"], "type": n["type"], "pos": [_num(_at(pos, 0)), _num(_at(pos, 1))]}
		var size: Variant = n.get("size")
		if size is Array and _num(_at(size, 0)) > 0 and _num(_at(size, 1)) > 0:
			out["size"] = [_num(size[0]), _num(size[1])]
		if n.get("props") is Dictionary:
			out["props"] = n["props"].duplicate(true)
		if _truthy(n.get("collapsed")):
			out["collapsed"] = true
		if _truthy(n.get("disabled")):
			out["disabled"] = true
		if n.get("title") is String:
			out["title"] = n["title"]
		if n.get("lines") is Array:
			out["lines"] = n["lines"].map(func(v: Variant) -> String: return str(v))
		if n.get("color") is String:
			out["color"] = n["color"]
		nodes.append(out)
		ids[out["id"]] = true

	var links: Array = []
	var raw_links: Variant = r.get("links")
	for l in (raw_links if raw_links is Array else []):
		if not (l is Dictionary) or not _valid_ref(l.get("from")) or not _valid_ref(l.get("to")):
			continue
		if not ids.has(l["from"][0]) or not ids.has(l["to"][0]):
			continue
		var link := {"from": [l["from"][0], l["from"][1]], "to": [l["to"][0], l["to"][1]]}
		if l.get("type") is String and l["type"] != "":
			link["type"] = l["type"]
		if l.get("props") is Dictionary:
			link["props"] = l["props"].duplicate(true)
		links.append(link)

	var name_raw: Variant = r.get("name")
	var bp := {
		"schema": SCHEMA_VERSION,
		"id": r["id"] if r.get("id") is String and r["id"] != "" else uid("bp"),
		"name": name_raw.strip_edges() if name_raw is String and name_raw.strip_edges() != "" else "Blueprint",
		"nodes": nodes,
		"links": links,
	}
	if r.get("type") is String and r["type"] != "":
		bp["type"] = r["type"]
	if r.get("description") is String and r["description"] != "":
		bp["description"] = r["description"]
	if r.get("comments") is Array:
		var comments: Array = []
		for c in r["comments"]:
			if not (c is Dictionary) or not (c.get("id") is String):
				continue
			var cc: Dictionary = c.duplicate(true)
			var text: Variant = c.get("text")
			cc["text"] = "" if text == null else _text(text)
			cc["pos"] = [_num(_at(c.get("pos"), 0)), _num(_at(c.get("pos"), 1))]
			cc["size"] = [_num(_at(c.get("size"), 0)), _num(_at(c.get("size"), 1))]
			comments.append(cc)
		bp["comments"] = comments
	if r.get("editor") is Dictionary:
		bp["editor"] = r["editor"].duplicate(true)
	for k in r:
		if not BASE.has(k) and r[k] != null:
			bp[k] = BpRegistry.clone(r[k])
	if registry != null:
		for p in registry.plugins():
			var fn: Variant = p.get("normalize")
			if fn is Callable:
				fn.call(bp, r)
	return bp


## Граф из текста JSON (null, если текст не разобрался).
static func parse(text: String, registry: BpRegistry = null) -> Variant:
	var json := JSON.new()
	if json.parse(text) != OK or not (json.data is Dictionary):
		return null
	return normalize_blueprint(json.data, registry)


## Текст JSON графа. Целые числа, пришедшие из JSON как дробные (`1.0`), пишутся целыми - как в вебе.
static func stringify(bp: Dictionary, indent: String = "") -> String:
	return JSON.stringify(_ints(bp), indent, false)


static func _ints(v: Variant) -> Variant:
	if v is float:
		if is_finite(v) and v == floorf(v) and absf(v) < 9007199254740992.0:
			return int(v)
		return v
	if v is Dictionary:
		var d := {}
		for k in v:
			d[k] = _ints(v[k])
		return d
	if v is Array:
		return v.map(_ints)
	return v


static func _at(v: Variant, i: int) -> Variant:
	return v[i] if v is Array and v.size() > i else null


## Как `Number(v)` в JavaScript с округлением: нечисло и бесконечность - 0.
static func _num(v: Variant) -> int:
	var f := 0.0
	if v is int or v is float:
		f = float(v)
	elif v is bool:
		f = 1.0 if v else 0.0
	elif v is String:
		var s: String = v.strip_edges()
		f = s.to_float() if s.is_valid_float() else 0.0
	if not is_finite(f):
		return 0
	return int(floorf(f + 0.5))


static func _text(v: Variant) -> String:
	if v is float and is_finite(v) and v == floorf(v):
		return str(int(v))
	return str(v)


static func _truthy(v: Variant) -> bool:
	if v == null:
		return false
	if v is bool:
		return v
	if v is int or v is float:
		return v != 0
	if v is String:
		return v != ""
	return true


static func _valid_ref(r: Variant) -> bool:
	return r is Array and r.size() >= 2 and r[0] is String and r[1] is String and r[0] != "" and r[1] != ""
