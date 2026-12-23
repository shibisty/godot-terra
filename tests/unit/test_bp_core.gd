extends BpTest
## Ядро блюпринтов. Порт packages/core/test/core.test.ts из blueprintsjs: те же случаи и ожидания.


func _box() -> Dictionary:
	return {
		"type": "demo.box", "category": "demo", "title": "Box", "graph": "demo", "size": [120, 40], "resizable": true,
		"props": [{"id": "label", "type": "string", "default": "Box", "required": true}],
		"ports": {"inputs": [{"id": "in", "type": "flow", "anchor": "node"}], "outputs": [{"id": "out", "type": "flow", "anchor": "node"}]},
	}


func _demo() -> Dictionary:
	var group := {"type": "demo.group", "category": "demo", "title": "Group", "graph": "demo", "size": [300, 200], "container": true, "ports": {"inputs": [], "outputs": []}}
	var value := {
		"type": "demo.value", "category": "data", "title": "Value",
		"ports": {"inputs": [{"id": "a", "type": "num", "required": true}], "outputs": [{"id": "r", "type": "num"}]},
	}
	return {
		"name": "demo",
		"nodes": [_box(), group, value],
		"graphTypes": [{"type": "demo", "title": "Demo"}],
		"categories": [{"id": "demo", "color": "#123456"}],
		"pinTypes": [{"id": "flow", "link": "arrow", "color": "#888"}, {"id": "num", "single": "in", "literal": "number"}],
		"linkTypes": [{"type": "arrow", "title": "Arrow", "props": [{"id": "label", "type": "string", "default": ""}, {"id": "dashed", "type": "boolean", "default": false}]}],
		"canConnect": func(from: String, to: String) -> Variant: return false if from == "num" and to == "flow" else null,
		"normalize": func(bp: Dictionary, _raw: Dictionary) -> void:
			if bp.get("type") == "demo":
				var d: Dictionary = bp.get("demo", {})
				d["seen"] = true
				bp["demo"] = d,
		"validate": func(bp: Dictionary, _r: BpRegistry) -> Array:
			return [{"severity": "warning", "code": "empty", "message": "Nothing here"}] if bp.get("type") == "demo" and bp["nodes"].is_empty() else [],
		"diagnose": func(bp: Dictionary, _r: BpRegistry) -> Array:
			return [{"severity": "error", "code": "deep", "message": "Deep check failed"}] if bp["name"] == "deep" else [],
	}


func _registry() -> BpRegistry:
	return BpRegistry.new([], [_demo()])


func _types(defs: Array) -> Array:
	return defs.map(func(d: Dictionary) -> String: return d["type"])


func _codes(list: Array) -> Array:
	return list.map(func(d: Dictionary) -> String: return d["code"])


func _mk() -> BpState:
	var r := _registry()
	return BpState.new(BpBuilder.new("G", {"type": "demo"}, r).node("a", "demo.box").node("b", "demo.box", {}, [200, 0]).node("c", "demo.box", {}, [400, 0]).build(), r)


# ------------------------------------------------------------ плагины и реестр

func test_plugin_registers_once() -> void:
	var demo := _demo()
	var r := BpRegistry.new([], [demo]).use(demo)
	eq(r.plugins().size(), 1)
	ok(is_same(r.plugin("demo"), demo), "plugin() returns the registered plugin")
	eq(_types(r.list()), ["demo.box", "demo.group", "demo.value"])
	eq(_types(r.list("demo")), ["demo.box", "demo.group", "demo.value"])
	eq(_types(r.list("other")), ["demo.value"])
	eq(r.categories("other"), ["data"])
	has_fields(r.pin_type("flow"), {"link": "arrow", "color": "#888"})
	eq(r.pin_type("unknown"), {"id": "unknown"})
	eq(r.link_type("arrow")["props"].size(), 2)
	eq(r.category("demo")["color"], "#123456")
	eq(r.category("nope"), {"id": "nope"})
	eq(r.graph_types(), [{"type": "demo", "title": "Demo"}])
	BpLog.report = false
	BpLog.last_error = ""
	r.use({})
	BpLog.report = true
	ok(BpLog.last_error.contains("plugin without name"), "a plugin without a name is refused")


func test_connection_rules() -> void:
	var r := _registry()
	ok(BpRegistry.default_can_connect("a", "a"))
	ok(not BpRegistry.default_can_connect("a", "b"))
	ok(BpRegistry.default_can_connect("a", "any"))
	ok(r.can_connect("flow", "flow"))
	ok(not r.can_connect("flow", "num"))
	ok(not r.can_connect("num", "flow"), "the plugin said so")
	ok(r.can_connect("num", "any"))


func test_later_definitions_replace_earlier() -> void:
	var mine := _box()
	mine["title"] = "Mine"
	var r := BpRegistry.new([mine], [_demo()])
	eq(r.get_def("demo.box")["title"], "Mine")
	ok(r.remove("demo.box"))
	ok(not r.has("demo.box"))


func test_dynamic_ports() -> void:
	var r := BpRegistry.new([{
		"type": "t.mix", "category": "t", "title": "Mix",
		"props": [{"id": "count", "type": "number", "default": 2}],
		"ports": func(props: Dictionary) -> Dictionary:
			var ins: Array = []
			for i in int(props.get("count", 0)):
				ins.append({"id": "in%d" % i, "type": "any"})
			return {"inputs": ins, "outputs": [{"id": "out", "type": "any"}]},
	}])
	eq(r.ports({"id": "m", "type": "t.mix", "pos": [0, 0]})["inputs"].size(), 2, "defaults feed dynamic pins")
	eq(r.ports({"id": "m", "type": "t.mix", "pos": [0, 0], "props": {"count": 4}})["inputs"].size(), 4)
	var s := BpState.new(BpBuilder.new("D", {}, r).node("a", "t.mix").node("m", "t.mix", {"count": 3}).link("a.out", "m.in2").build(), r)
	eq(s.bp["links"].size(), 1)
	s.set_props("m", {"count": 2})
	eq(s.bp["links"].size(), 0, "the wire of a pin that disappeared is removed")
	s.undo()
	eq(s.bp["links"].size(), 1)


# ------------------------------------------------------- схема и конструктор

func test_normalize_keeps_base_drops_invalid() -> void:
	var bp := BpSchema.normalize_blueprint({
		"name": "  Flow ", "type": "demo", "custom": {"a": 1},
		"nodes": [
			{"id": "a", "type": "demo.box", "pos": ["10", 20.4], "size": [100, 40], "props": {"label": "A"}},
			{"id": "", "type": "x"}, {"id": "b", "type": "demo.box", "size": [0, 1]}, null,
		],
		"links": [
			{"from": ["a", "out"], "to": ["b", "in"], "type": "arrow", "props": {"label": "go"}},
			{"from": ["a", "out"], "to": ["zz", "in"]}, {"from": ["a"], "to": ["b", "in"]},
		],
		"comments": [{"id": "c", "text": 5, "pos": [1, 2], "size": [3, 4]}],
	})
	has_fields(bp, {"schema": BpSchema.SCHEMA_VERSION, "name": "Flow", "type": "demo", "custom": {"a": 1}})
	eq(bp["nodes"], [
		{"id": "a", "type": "demo.box", "pos": [10, 20], "size": [100, 40], "props": {"label": "A"}},
		{"id": "b", "type": "demo.box", "pos": [0, 0]},
	])
	eq(bp["links"], [{"from": ["a", "out"], "to": ["b", "in"], "type": "arrow", "props": {"label": "go"}}])
	eq(bp["comments"], [{"id": "c", "text": "5", "pos": [1, 2], "size": [3, 4]}])
	var empty := BpSchema.normalize_blueprint(null)
	has_fields(empty, {"schema": 1, "name": "Blueprint", "nodes": [], "links": []})
	ok(empty["id"].begins_with("bp_"))


func test_plugins_normalise_their_fields() -> void:
	ok(not BpSchema.normalize_blueprint({"type": "demo"}).has("demo"))
	eq(BpSchema.normalize_blueprint({"type": "demo", "demo": {"x": 1}}, _registry())["demo"], {"x": 1, "seen": true})
	has_fields(BpSchema.create_blueprint({"name": "N", "type": "demo"}, _registry()), {"name": "N", "demo": {"seen": true}})


func test_builder() -> void:
	var bp := BpBuilder.new("Order", {"type": "demo"}, _registry()) \
		.node("start", "demo.box", {"label": "Start"}) \
		.node("end", "demo.box", {}, [0, 200]) \
		.link("start.out", "end.in", {"label": "ok"}) \
		.comment("Note", [0, 0], [100, 50]) \
		.set_fields({"description": "Demo"}) \
		.build()
	has_fields(bp, {"name": "Order", "type": "demo", "description": "Demo", "demo": {"seen": true}})
	eq(bp["nodes"], [
		{"id": "start", "type": "demo.box", "pos": [0, 0], "props": {"label": "Start"}, "size": [120, 40]},
		{"id": "end", "type": "demo.box", "pos": [0, 200], "props": {"label": "Box"}, "size": [120, 40]},
	])
	eq(bp["links"], [{"from": ["start", "out"], "to": ["end", "in"], "type": "arrow", "props": {"label": "ok", "dashed": false}}])
	eq(bp["comments"].size(), 1)
	eq(BpValidate.validate(bp, _registry()), [])
	BpLog.report = false
	ok(BpBuilder.new("x", {}, _registry()).node("a", "nope").errors[0].contains("unknown node type"))
	ok(BpBuilder.new("x").node("a", "t").node("a", "t").errors[0].contains("duplicate node id"))
	ok(BpBuilder.new("x").link("a", "b.in").errors[0].contains("bad pin path"))
	BpLog.report = true
	eq(BpBuilder.new("Raw").node("a", "any.type").link(["a", "o"], "a.i").build()["links"], [{"from": ["a", "o"], "to": ["a", "i"]}])


func test_json_round_trip() -> void:
	var r := _registry()
	var bp := BpBuilder.new("J", {"type": "demo"}, r).node("a", "demo.box").node("b", "demo.box", {"n": 0.5, "k": 3}, [200, 8]).link("a.out", "b.in").build()
	var text := BpSchema.stringify(bp)
	ok(text.contains("\"pos\":[200,8]"), "whole numbers are written without a fraction: " + text)
	ok(text.contains("\"n\":0.5") and text.contains("\"k\":3"))
	var back: Dictionary = BpSchema.parse(text, r)
	eq(BpSchema.stringify(back), text, "parse + stringify is stable")
	eq(back["nodes"][1]["pos"], [200, 8])
	eq(BpSchema.parse("not json"), null)


# ------------------------------------------------------------------ проверка

func test_validate_reports_stable_codes() -> void:
	var r := _registry()
	var bp := BpSchema.normalize_blueprint({
		"type": "demo",
		"nodes": [
			{"id": "a", "type": "demo.box", "pos": [0, 0], "props": {"label": ""}},
			{"id": "v", "type": "demo.value", "pos": [0, 0]},
			{"id": "u", "type": "gone", "pos": [0, 0]},
		],
		"links": [{"from": ["v", "r"], "to": ["a", "in"]}, {"from": ["a", "nope"], "to": ["v", "a"]}],
	})
	var codes := _codes(BpValidate.validate(bp, r))
	codes.sort()
	eq(codes, ["dangling-pin", "required-input", "required-prop", "type-mismatch", "unknown-node"])
	eq(_codes(BpValidate.validate(BpSchema.normalize_blueprint({"type": "demo"}), r)), ["empty"])
	eq(BpValidate.validate(BpSchema.normalize_blueprint({"type": "other"}), r), [])


# ----------------------------------------------------------------- состояние

func test_state_new_nodes_and_links() -> void:
	var s := _mk()
	var id := s.add_node("demo.box", [13, 21])
	has_fields(s.node(id), {"pos": [16, 24], "size": [120, 40], "props": {"label": "Box"}})
	ok(s.connect_pins(["a", "out"], ["b", "in"]))
	eq(s.bp["links"], [{"from": ["a", "out"], "to": ["b", "in"], "type": "arrow", "props": {"label": "", "dashed": false}}])
	s.connect_pins(["a", "out"], ["c", "in"])
	s.connect_pins(["b", "out"], ["c", "in"])
	eq(s.bp["links"].size(), 3, "pins without `single` take any number of wires")
	ok(not s.connect_pins(["a", "out"], ["a", "in"]))


func test_state_single_wire_pins_replace() -> void:
	var r := _registry()
	var s := BpState.new(BpBuilder.new("V", {}, r).node("x", "demo.value").node("y", "demo.value").node("z", "demo.value").build(), r)
	s.connect_pins(["x", "r"], ["z", "a"])
	s.connect_pins(["y", "r"], ["z", "a"])
	eq(s.bp["links"], [{"from": ["y", "r"], "to": ["z", "a"]}])


func test_state_link_props_reverse_undo() -> void:
	var s := _mk()
	s.connect_pins(["a", "out"], ["b", "in"])
	var l: Dictionary = s.bp["links"][0]
	s.set_link_props(l, {"label": "yes", "dashed": true})
	eq(s.link_props(l), {"label": "yes", "dashed": true})
	s.select_link(l)
	ok(s.can_reverse(l))
	ok(s.reverse_link(l))
	has_fields(s.bp["links"][0], {"from": ["b", "out"], "to": ["a", "in"], "props": {"label": "yes", "dashed": true}})
	has_fields(s.selected_link, {"from": ["b", "out"], "to": ["a", "in"]})
	s.connect_pins(["a", "out"], ["b", "in"])
	ok(not s.can_reverse(s.bp["links"][0]), "the opposite wire already exists")
	s.undo()
	s.undo()
	has_fields(s.bp["links"][0], {"from": ["a", "out"], "to": ["b", "in"]})
	s.set_link_props(s.bp["links"][0], {"label": null, "dashed": null})
	ok(not s.bp["links"][0].has("props"))


func test_state_resize_groups_shared_props() -> void:
	var s := _mk()
	var g := s.add_node("demo.group", [-16, -16])
	s.resize_node(g, [240, 120])
	eq(s.node(g)["size"], [240, 120])
	eq(_sorted(s.nodes_inside(g)), ["a"])
	s.resize_node(g, [400, 120])
	eq(_sorted(s.nodes_inside(g)), ["a", "b"])
	var inner := s.add_node("demo.group", [380, -8])
	s.resize_node(inner, [200, 80])
	s.resize_node(g, [520, 120])
	eq(_sorted(s.nodes_inside(g)), _sorted(["a", "b", "c", inner]))
	s.set_props_of(["a", "b"], {"label": "Same"})
	eq([s.node("a")["props"]["label"], s.node("b")["props"]["label"], s.node("c")["props"]["label"]], ["Same", "Same", "Box"])
	s.undo()
	eq(s.node("a")["props"]["label"], "Box")
	eq(s.bounds(["a", "b"]), {"x": 0.0, "y": 0.0, "w": 320.0, "h": 40.0})


func test_state_copy_paste_meta() -> void:
	var s := _mk()
	s.connect_pins(["a", "out"], ["b", "in"], {"label": "x"})
	s.select(["a", "b"])
	var ids := s.paste(s.copy(), [0, 400])
	eq(ids.size(), 2)
	has_fields(s.bp["links"][1], {"from": [ids[0], "out"], "to": [ids[1], "in"], "type": "arrow", "props": {"label": "x"}})
	s.set_meta_fields({"description": "D", "custom": 1})
	has_fields(s.to_json(), {"description": "D", "custom": 1})
	s.set_meta_fields({"custom": null})
	ok(not s.to_json().has("custom"))


func test_state_gesture_is_one_undo_step() -> void:
	var s := _mk()
	var kinds: Array = []
	s.changed.connect(func(kind: String) -> void: kinds.append(kind))
	s.begin()
	s.move_by(["a"], 8, 0)
	s.move_by(["a"], 8, 16)
	s.end()
	eq(s.node("a")["pos"], [16, 16])
	eq(kinds, ["move", "move", "graph"])
	ok(s.undo())
	eq(s.node("a")["pos"], [0, 0])
	ok(not s.can_undo(), "the whole drag was one step")
	ok(s.redo())
	eq(s.node("a")["pos"], [16, 16])
	s.select(["a"])
	s.delete_selection()
	eq(s.bp["nodes"].size(), 2)
	s.undo()
	eq(s.bp["nodes"].size(), 3)
	eq(s.selection.size(), 0)


func test_state_diagnostics() -> void:
	var r := _registry()
	eq(_codes(BpState.new(BpSchema.create_blueprint({"name": "deep", "type": "demo"}), r).diagnostics()), ["empty", "deep"])


func test_auto_layout() -> void:
	var bp := BpBuilder.new("L", {}, _registry()).node("a", "demo.box").node("b", "demo.box").node("c", "demo.box") \
		.link("a.out", "b.in").link("b.out", "c.in").link("c.out", "a.in").build()
	BpLayout.auto_layout(bp)
	ok(bp["nodes"][0]["pos"][0] < bp["nodes"][1]["pos"][0])
	ok(bp["nodes"][1]["pos"][0] < bp["nodes"][2]["pos"][0], "a cycle is cut, the order stays")


func _sorted(a: Array) -> Array:
	var b := a.duplicate()
	b.sort()
	return b
