@tool
class_name BpRegistry
extends RefCounted
## Всё, из чего может состоять граф: определения узлов, типы пинов и связей и плагины,
## которые их принесли. Один реестр на редактор.
##
## Порт `NodeRegistry` из blueprintsjs (packages/core/src/registry.ts, MIT). Определения - словари с
## теми же ключами, что в TypeScript (`type`, `category`, `title`, `ports`, `props`, `graph`, `size`...);
## функции - `Callable`. Плагин - словарь: `name`, `nodes`, `pinTypes`, `linkTypes`, `graphTypes`,
## `categories`, `canConnect(from, to)` (null - «не решаю»), `normalize(bp, raw)`, `validate(bp, registry)`,
## `diagnose(bp, registry)`.

var _defs := {}
var _pins := {"any": {"id": "any"}}
var _links := {}
var _graphs := {}
var _cats := {}
var _used: Array = []


func _init(defs: Array = [], plugin_list: Array = []) -> void:
	for p in plugin_list:
		use(p)
	for d in defs:
		add(d)


## Правило по умолчанию: тот же тип или `any` с любой стороны.
static func default_can_connect(from: String, to: String) -> bool:
	return from == to or from == "any" or to == "any"


## Регистрирует плагин: узлы, типы пинов и связей, правила. Плагин добавляется один раз (по имени).
func use(plugin: Dictionary) -> BpRegistry:
	var plugin_name: Variant = plugin.get("name")
	if not (plugin_name is String) or plugin_name == "":
		BpLog.fail("plugin without name")
		return self
	for p in _used:
		if p["name"] == plugin_name:
			return self
	_used.append(plugin)
	for t in plugin.get("pinTypes", []):
		add_pin_type(t)
	for l in plugin.get("linkTypes", []):
		add_link_type(l)
	for g in plugin.get("graphTypes", []):
		_graphs[g["type"]] = g
	for c in plugin.get("categories", []):
		var merged: Dictionary = _cats.get(c["id"], {}).duplicate()
		merged.merge(c, true)
		_cats[c["id"]] = merged
	for d in plugin.get("nodes", []):
		add(d)
	return self


## Зарегистрированные плагины, по порядку.
func plugins() -> Array:
	return _used


func plugin(plugin_name: String) -> Variant:
	for p in _used:
		if p["name"] == plugin_name:
			return p
	return null


func add(def: Dictionary) -> BpRegistry:
	var type: Variant = def.get("type")
	if not (type is String) or type == "":
		BpLog.fail("node definition without type")
		return self
	_defs[type] = def
	return self


func remove(type: String) -> bool:
	return _defs.erase(type)


## Определение узла или null.
func get_def(type: String) -> Variant:
	return _defs.get(type)


func has(type: String) -> bool:
	return _defs.has(type)


## Определения узлов; с `graph` - только те, что принадлежат этому типу графа.
func list(graph: String = "") -> Array:
	var all := _defs.values()
	if graph == "":
		return all
	return all.filter(func(d: Dictionary) -> bool:
		var g: Variant = d.get("graph")
		if g == null:
			return true
		return g.has(graph) if g is Array else g == graph)


func categories(graph: String = "") -> Array:
	var out: Array = []
	for d in list(graph):
		if not out.has(d["category"]):
			out.append(d["category"])
	return out


# ---------------------------------------------------------------- типы пинов и связей

func add_pin_type(def: Dictionary) -> BpRegistry:
	var merged: Dictionary = _pins.get(def["id"], {}).duplicate()
	merged.merge(def, true)
	_pins[def["id"]] = merged
	return self


## Определение типа пина (для незарегистрированного - просто `{ id }`).
func pin_type(id: String) -> Dictionary:
	return _pins.get(id, {"id": id})


func pin_types() -> Array:
	return _pins.values()


func add_link_type(def: Dictionary) -> BpRegistry:
	_links[def["type"]] = def
	return self


## Определение типа связи или null.
func link_type(type: Variant) -> Variant:
	if type is String and type != "":
		return _links.get(type)
	return null


func link_types() -> Array:
	return _links.values()


## Определение категории (для незарегистрированной - просто `{ id }`).
func category(id: String) -> Dictionary:
	return _cats.get(id, {"id": id})


func graph_types() -> Array:
	return _graphs.values()


## Можно ли вести провод от выхода типа `from` ко входу типа `to` (сначала решают плагины).
func can_connect(from: String, to: String) -> bool:
	for p in _used:
		var rule: Variant = p.get("canConnect")
		if rule is Callable:
			var r: Variant = rule.call(from, to)
			if r != null:
				return bool(r)
	return default_can_connect(from, to)


# ---------------------------------------------------------------------------- пины

## Пины экземпляра узла (динамические считаются из его props). `{ inputs, outputs }`.
func ports(node: Dictionary) -> Dictionary:
	var def: Variant = _defs.get(node.get("type", ""))
	if def == null:
		return {"inputs": [], "outputs": []}
	return _ports_of(def, props_of(node))


## Пины типа узла при заданных props.
func ports_for(type: String, props: Dictionary = {}) -> Dictionary:
	var def: Variant = _defs.get(type)
	if def == null:
		return {"inputs": [], "outputs": []}
	return _ports_of(def, props)


## Props экземпляра вместе с умолчаниями определения.
func props_of(node: Dictionary) -> Dictionary:
	var def: Variant = _defs.get(node.get("type", ""))
	var p: Dictionary = default_props(def) if def != null else {}
	var own: Variant = node.get("props")
	if own is Dictionary:
		p.merge(own, true)
	return p


func _ports_of(def: Dictionary, props: Dictionary) -> Dictionary:
	var raw: Variant = def.get("ports")
	var p: Variant = raw.call(props) if raw is Callable else raw
	if not (p is Dictionary):
		return {"inputs": [], "outputs": []}
	return {"inputs": p.get("inputs", []), "outputs": p.get("outputs", [])}


## Определение пина или null. `side`: "in" | "out".
func pin(node: Dictionary, side: String, pin_id: String) -> Variant:
	var p := ports(node)
	for d in (p["inputs"] if side == "in" else p["outputs"]):
		if d["id"] == pin_id:
			return d
	return null


## Умолчания props определения и литералов его входов.
static func default_props(def: Dictionary) -> Dictionary:
	var out := {}
	for p in def.get("props", []):
		if p.get("default") != null:
			out[p["id"]] = clone(p["default"])
	var raw: Variant = def.get("ports")
	if raw is Dictionary:
		for d in raw.get("inputs", []):
			if d.get("default") != null and not out.has(d["id"]):
				out[d["id"]] = clone(d["default"])
	return out


static func clone(v: Variant) -> Variant:
	if v is Dictionary or v is Array:
		return v.duplicate(true)
	return v
