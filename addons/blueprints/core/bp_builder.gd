@tool
class_name BpBuilder
extends RefCounted
## Конструктор JSON графа: цепочка узлов и связей, затем `build()`.
##
##     var bp := BpBuilder.new("Order", {"type": "diagram"}, registry) \
##         .node("start", "diagram.terminal", {"label": "Start"}) \
##         .node("check", "diagram.decision", {"label": "In stock?"}, [0, 120]) \
##         .link("start.out", "check.in") \
##         .build()
##
## С реестром props узла начинаются с умолчаний определения, узлы с размером получают его,
## связи - тип своего выходного пина, а результат приводят плагины реестра.
## Порт packages/core/src/builder.ts из blueprintsjs (MIT). Ошибки (неизвестный тип, повтор id,
## плохой путь пина) не бросаются, а копятся в `errors`; такой вызов пропускается.

var errors: Array = []

var _data: Dictionary
var _nodes: Array = []
var _links: Array = []
var _comments: Array = []
var _registry: BpRegistry


func _init(graph_name: String, init: Dictionary = {}, registry: BpRegistry = null) -> void:
	_data = init.duplicate()
	_data["name"] = graph_name
	_registry = registry


func _fail(message: String) -> BpBuilder:
	errors.append(message)
	BpLog.fail(message)
	return self


## Поля верхнего уровня (описание, поля плагинов...).
func set_fields(patch: Dictionary) -> BpBuilder:
	_data.merge(patch, true)
	return self


## Добавляет узел. Без `pos` узлы идут столбиком, по порядку. `extra` - прочие поля экземпляра.
func node(id: String, type: String, props: Dictionary = {}, pos: Array = [], extra: Dictionary = {}) -> BpBuilder:
	for n in _nodes:
		if n["id"] == id:
			return _fail("duplicate node id \"%s\"" % id)
	var def: Variant = _registry.get_def(type) if _registry != null else null
	if _registry != null and def == null:
		return _fail("unknown node type \"%s\"" % type)
	var n := {"id": id, "type": type, "pos": [pos[0], pos[1]] if pos.size() >= 2 else [0, _nodes.size() * 120]}
	n.merge(extra, true)
	var p: Dictionary = BpRegistry.default_props(def) if def != null else {}
	p.merge(props, true)
	if not p.is_empty():
		n["props"] = p
	if def != null and def.has("size") and not n.has("size"):
		n["size"] = [def["size"][0], def["size"][1]]
	_nodes.append(n)
	return self


## Соединяет выход со входом: `link("a.out", "b.in")` или `link(["a", "out"], ["b", "in"])`.
func link(from: Variant, to: Variant, props: Dictionary = {}, type: String = "") -> BpBuilder:
	var a: Variant = _ref(from)
	var b: Variant = _ref(to)
	if a == null or b == null:
		return _fail("bad pin path \"%s\" (expected \"node.pin\")" % str(from if a == null else to))
	var l := {"from": a, "to": b}
	var link_type: Variant = type if type != "" else null
	if link_type == null and _registry != null:
		for n in _nodes:
			if n["id"] == a[0]:
				var pin: Variant = _registry.pin(n, "out", a[1])
				if pin != null:
					link_type = _registry.pin_type(pin["type"]).get("link")
				break
	if link_type is String and link_type != "":
		l["type"] = link_type
	var def: Variant = _registry.link_type(link_type) if _registry != null else null
	var p: Dictionary = BpRegistry.default_props(def) if def != null else {}
	p.merge(props, true)
	if not p.is_empty():
		l["props"] = p
	_links.append(l)
	return self


func comment(text: String, pos: Array, size: Array, color: String = "") -> BpBuilder:
	var c := {"id": BpSchema.uid("c"), "text": text, "pos": pos, "size": size}
	if color != "":
		c["color"] = color
	_comments.append(c)
	return self


## Готовый граф (приведённый; каждый вызов - новая копия).
func build() -> Dictionary:
	var raw := _data.duplicate()
	if not (raw.get("id") is String) or raw["id"] == "":
		raw["id"] = BpSchema.uid("bp")
	raw["nodes"] = _nodes
	raw["links"] = _links
	if not _comments.is_empty():
		raw["comments"] = _comments
	return BpSchema.normalize_blueprint(raw, _registry)


static func _ref(p: Variant) -> Variant:
	if p is Array:
		return [p[0], p[1]] if p.size() >= 2 else null
	if not (p is String):
		return null
	var i: int = p.rfind(".")
	if i <= 0 or i == p.length() - 1:
		return null
	return [p.substr(0, i), p.substr(i + 1)]
