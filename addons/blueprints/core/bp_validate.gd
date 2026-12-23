@tool
class_name BpValidate
extends RefCounted
## Структурные проблемы графа, затем то, что сообщают плагины реестра (`validate`).
##
## Порт packages/core/src/validate.ts из blueprintsjs (MIT). Проблема - словарь
## `{ severity: "error" | "warning", code, message, args?, nodeId?, pinId?, link? }`; коды постоянны:
## `dangling-link`, `dangling-pin`, `type-mismatch`, `unknown-node`, `required-prop`, `required-input`.


static func validate(bp: Dictionary, registry: BpRegistry) -> Array:
	var out: Array = []
	var nodes := {}
	for n in bp["nodes"]:
		nodes[n["id"]] = n
	var connected_in := {}

	for l in bp["links"]:
		var a: Variant = nodes.get(l["from"][0])
		var b: Variant = nodes.get(l["to"][0])
		if a == null or b == null:
			out.append({"severity": "error", "code": "dangling-link", "message": "Wire to a missing node", "link": l})
			continue
		var pa: Variant = registry.pin(a, "out", l["from"][1])
		var pb: Variant = registry.pin(b, "in", l["to"][1])
		if pa == null or pb == null:
			out.append({"severity": "error", "code": "dangling-pin", "message": "Wire to a missing pin", "link": l, "nodeId": (b if pa != null else a)["id"]})
			continue
		if not registry.can_connect(pa["type"], pb["type"]):
			out.append({
				"severity": "error", "code": "type-mismatch", "message": "Cannot connect %s to %s" % [pa["type"], pb["type"]],
				"args": [pa["type"], pb["type"]], "link": l, "nodeId": b["id"], "pinId": pb["id"],
			})
		connected_in[b["id"] + "\n" + pb["id"]] = true

	for n in bp["nodes"]:
		var def: Variant = registry.get_def(n["type"])
		if def == null:
			out.append({"severity": "error", "code": "unknown-node", "message": "Unknown node type \"%s\"" % n["type"], "args": [n["type"]], "nodeId": n["id"]})
			continue
		var props := registry.props_of(n)
		for p in def.get("props", []):
			if p.get("required", false) and _empty(props.get(p["id"])):
				var label: String = _label(p)
				out.append({"severity": "error", "code": "required-prop", "message": "\"%s\" is required" % label, "args": [label], "nodeId": n["id"], "pinId": p["id"]})
		for pin in registry.ports(n)["inputs"]:
			if connected_in.has(n["id"] + "\n" + pin["id"]):
				continue
			if pin.get("required", false) and (_empty(props.get(pin["id"])) or pin.get("noLiteral", false)):
				var label: String = _label(pin)
				out.append({"severity": "error", "code": "required-input", "message": "Input \"%s\" is not set" % label, "args": [label], "nodeId": n["id"], "pinId": pin["id"]})

	for p in registry.plugins():
		var fn: Variant = p.get("validate")
		if fn is Callable:
			out.append_array(fn.call(bp, registry))
	return out


static func _empty(v: Variant) -> bool:
	return v == null or str(v).strip_edges() == ""


static func _label(d: Dictionary) -> String:
	var l: Variant = d.get("label")
	return l if l is String and l != "" else d["id"]
