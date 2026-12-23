@tool
class_name BpScriptNodes
extends RefCounted
## Общие узлы сценариев: ветвление, последовательность, «один раз», выбор, литералы, переменные, математика,
## логика, текст, вывод в консоль, свой код и выражение. Порт packages/dom/src/nodes/flow.ts и data.ts из
## blueprintsjs (MIT): те же типы, пины и настройки; код - GDScript.
##
## Отличия от веба: «JavaScript» (`code.js`) здесь - код GDScript (тело функции `(inputs, ctx)`, вернуть словарь
## выходов: `return {"result": inputs.value}`), без «Асинхронно»; «Выражение» понимает JS-функции `Math.*`
## (переводятся в функции GDScript), остальное - как GDScript.

const EXEC_IN := {"id": "exec", "type": "exec"}
const THEN := {"id": "then", "type": "exec"}

## Цвета пинов (как `PIN_COLORS` веба).
const PIN_COLORS := {
	"exec": "#ffffff", "any": "#9aa0a6", "string": "#f06292", "number": "#7cc576", "boolean": "#e05252",
	"element": "#4aa3ff", "elements": "#36d6e7", "event": "#ffa94d", "object": "#b388ff",
}

## Цвета категорий (как `CATEGORY_COLORS` веба).
const CATEGORY_COLORS := {
	"events": "#8e2a2a", "flow": "#5b5f66", "dom": "#1f5f8b", "data": "#2f6b3a", "variables": "#7a5a1c",
	"math": "#2e6b62", "logic": "#6b2f5f", "code": "#4f6b1f", "debug": "#4a4a4a",
}

const MATH_OPS := ["+", "-", "*", "/", "%", "min", "max", "pow"]
const CMP_OPS := ["==", "!=", "<", ">", "<=", ">="]
const CODE_PIN_TYPES := ["any", "string", "number", "boolean", "element", "elements", "event", "object"]

## Выражение случайного числа 0..1 для «Выражения» (`Math.random()`); семейство может поставить своё.
static var random_expr := "randf()"


## Можно ли вести провод от выхода типа `from` ко входу типа `to` (`canConnectScript` веба).
static func can_connect(from: String, to: String) -> bool:
	if from == "exec" or to == "exec":
		return from == to
	if from == to or from == "any" or to == "any":
		return true
	if to == "elements" and from == "element":
		return true
	if to == "string" and (from == "number" or from == "boolean"):
		return true
	if to == "boolean":
		return true
	return false


## Плагин сценариев (`domPlugin` веба без узлов страницы): типы пинов и правило проводов.
static func plugin() -> Dictionary:
	var types := PIN_COLORS.keys()
	return {
		"name": "dom",
		"graphTypes": [{"type": "script", "title": "Script", "description": "Events and actions compiled to GDScript"}],
		"pinTypes": [
			{"id": "exec", "color": PIN_COLORS["exec"], "single": "out"},
			{"id": "any", "color": PIN_COLORS["any"], "single": "in", "literal": "string"},
			{"id": "string", "color": PIN_COLORS["string"], "single": "in", "literal": "string"},
			{"id": "number", "color": PIN_COLORS["number"], "single": "in", "literal": "number"},
			{"id": "boolean", "color": PIN_COLORS["boolean"], "single": "in", "literal": "boolean"},
			{"id": "element", "color": PIN_COLORS["element"], "single": "in", "literal": "selector"},
			{"id": "elements", "color": PIN_COLORS["elements"], "single": "in", "literal": "selector"},
			{"id": "event", "color": PIN_COLORS["event"], "single": "in"},
			{"id": "object", "color": PIN_COLORS["object"], "single": "in"},
		],
		"categories": CATEGORY_COLORS.keys().map(func(id: String) -> Dictionary: return {"id": id, "color": CATEGORY_COLORS[id]}),
		"nodes": [],
		"canConnect": func(from: String, to: String) -> Variant:
			return can_connect(from, to) if types.has(from) and types.has(to) else null,
	}


static func _cases(v: Variant) -> Array:
	var out: Array = []
	for s in str(v if v != null else "").split(","):
		var t := s.strip_edges()
		if t != "" and not out.has(t):
			out.append(t)
	return out.slice(0, 20)


static func _count(v: Variant) -> int:
	var x := BpScriptRuntime.number(v)
	if is_nan(x):
		x = 2
	return clampi(int(floor(x)) if x != 0 else 2, 2, 10)


static func _literal(type: String, title: String, def: Variant) -> Dictionary:
	return {
		"type": "data." + type, "category": "data", "title": title, "description": "A %s value." % type,
		"keywords": ["value", "constant", "literal", type],
		"ports": {"inputs": [{"id": "value", "type": type, "label": "Value", "default": def}], "outputs": [{"id": "value", "type": type, "label": "Value"}]},
		"compile": func(c: BpScriptContext) -> Dictionary: return {"outputs": {"value": c.inp("value")}},
	}


## Код пинов «Своего кода» (id - имя GDScript, не exec/then, без повторов).
static func code_pins(v: Variant, fallback: Array) -> Array:
	var list: Array = v if v is Array else fallback
	var seen := {}
	var out: Array = []
	var re := RegEx.create_from_string("^[A-Za-z_][A-Za-z0-9_]*$")
	for raw in list:
		if not (raw is Dictionary):
			continue
		var id := str(raw.get("id", "")).strip_edges()
		if re.search(id) == null or seen.has(id) or id == "exec" or id == "then":
			continue
		seen[id] = true
		var type := str(raw.get("type", "any"))
		var p := {"id": id, "type": type if CODE_PIN_TYPES.has(type) else "any"}
		if raw.get("label") != null:
			p["label"] = raw["label"]
		out.append(p)
	return out


## Общие узлы по типам (набор `SHARED_BUILTINS` частиц).
static func create(graph: Variant = null) -> Array:
	var list: Array = [
		{
			"type": "flow.branch", "category": "flow", "title": "Branch",
			"description": "If the condition is true, runs \"True\", otherwise \"False\".", "keywords": ["if", "else", "condition"],
			"ports": {
				"inputs": [EXEC_IN, {"id": "condition", "type": "boolean", "label": "Condition", "default": false}],
				"outputs": [{"id": "true", "type": "exec", "label": "True"}, {"id": "false", "type": "exec", "label": "False"}],
			},
			"compile": func(c: BpScriptContext) -> String:
				var t := c.next("true")
				var f := c.next("false")
				var cond := c.inp("condition")
				if t.strip_edges() == "" and f.strip_edges() == "":
					return ""
				if t.strip_edges() == "":
					return "if not (%s):\n%s" % [cond, BpScript.block(f)]
				if f.strip_edges() != "":
					return "if %s:\n%s\nelse:\n%s" % [cond, BpScript.block(t), BpScript.block(f)]
				return "if %s:\n%s" % [cond, BpScript.block(t)],
		},
		{
			"type": "flow.sequence", "category": "flow", "title": "Sequence",
			"description": "Runs the outputs one after another, top to bottom.", "keywords": ["then", "order", "steps"],
			"props": [{"id": "count", "type": "number", "label": "Outputs", "default": 2}],
			"ports": func(p: Dictionary) -> Dictionary:
				var n := _count(p.get("count"))
				var outs: Array = []
				for i in n:
					outs.append({"id": "then%d" % i, "type": "exec", "label": "Then %d" % i})
				return {"inputs": [EXEC_IN], "outputs": outs},
			"compile": func(c: BpScriptContext) -> String:
				var parts: Array = []
				for i in _count(c.prop("count")):
					parts.append(c.next("then%d" % i))
				return BpScript.join(parts),
		},
		{
			"type": "flow.doOnce", "category": "flow", "title": "Do once",
			"description": "Continues only the first time, until \"Reset\" is run.", "keywords": ["once", "first", "gate"],
			"ports": {"inputs": [EXEC_IN, {"id": "reset", "type": "exec", "label": "Reset"}], "outputs": [THEN]},
			"compile": func(c: BpScriptContext) -> String:
				var done := c.state("done", "false")
				if c.entry == "reset":
					return "%s = false" % done
				return "if not %s:\n%s" % [done, BpScript.block("%s = true\n%s" % [done, c.next("then")])],
		},
		{
			"type": "flow.switch", "category": "flow", "title": "Switch",
			"description": "Runs the output whose case equals the value, otherwise \"Default\". Cases are comma-separated.",
			"keywords": ["case", "match", "select"],
			"props": [{"id": "cases", "type": "string", "label": "Cases", "default": "a, b"}],
			"ports": func(p: Dictionary) -> Dictionary:
				var outs: Array = []
				var i := 0
				for v in _cases(p.get("cases")):
					outs.append({"id": "case%d" % i, "type": "exec", "label": v})
					i += 1
				outs.append({"id": "default", "type": "exec", "label": "Default"})
				return {"inputs": [EXEC_IN, {"id": "value", "type": "any", "label": "Value", "default": ""}], "outputs": outs},
			"compile": func(c: BpScriptContext) -> String:
				var v := c.local("v")
				var parts: Array = []
				var i := 0
				for value in _cases(c.prop("cases")):
					parts.append("%s:\n%s" % [BpScript.lit(value), BpScript.body(c.next("case%d" % i))])
					i += 1
				var d := c.next("default")
				if d.strip_edges() != "":
					parts.append("_:\n%s" % BpScript.block(d))
				return "var %s = BpScriptRuntime.js_string(%s)\nmatch %s:\n%s" % [v, c.inp("value"), v, BpScript.block("\n".join(parts))],
		},
		_literal("string", "Text", ""),
		_literal("number", "Number", 0),
		_literal("boolean", "Boolean", false),
		{
			"type": "var.get", "category": "variables", "title": "Get variable",
			"description": "Value of a blueprint variable.", "keywords": ["variable", "state", "read"],
			"props": [{"id": "variable", "type": "variable", "label": "Variable", "required": true}],
			"ports": {"inputs": [], "outputs": [{"id": "value", "type": "any", "label": "Value"}]},
			"compile": func(c: BpScriptContext) -> Dictionary:
				return {"outputs": {"value": c.variable(str(c.prop("variable") if c.prop("variable") != null else ""))}},
		},
		{
			"type": "var.set", "category": "variables", "title": "Set variable",
			"description": "Stores a value in a blueprint variable (kept while the page is open).",
			"keywords": ["variable", "state", "write", "assign"],
			"props": [{"id": "variable", "type": "variable", "label": "Variable", "required": true}],
			"ports": {"inputs": [EXEC_IN, {"id": "value", "type": "any", "label": "Value", "default": ""}], "outputs": [THEN, {"id": "value", "type": "any", "label": "Value"}]},
			"compile": func(c: BpScriptContext) -> String:
				var v := c.variable(str(c.prop("variable") if c.prop("variable") != null else ""))
				return BpScript.join(["%s = %s" % [v, c.inp("value")], c.set_out("value", v), c.next("then")]),
		},
		{
			"type": "math.op", "category": "math", "title": "Math",
			"description": "Arithmetic on two numbers. Division by zero gives 0.",
			"keywords": ["add", "plus", "minus", "multiply", "divide", "sum", "min", "max"],
			"props": [{"id": "op", "type": "select", "label": "Operation", "default": "+", "options": MATH_OPS.map(func(v: String) -> Dictionary: return {"value": v})}],
			"ports": {
				"inputs": [{"id": "a", "type": "number", "label": "A", "default": 0}, {"id": "b", "type": "number", "label": "B", "default": 0}],
				"outputs": [{"id": "result", "type": "number", "label": "Result"}],
			},
			"compile": func(c: BpScriptContext) -> Dictionary:
				var a := _number(c.inp("a"))
				var b := _number(c.inp("b"))
				var op := str(c.prop("op"))
				var e := ""
				match op:
					"-": e = "%s - %s" % [a, b]
					"*": e = "%s * %s" % [a, b]
					"/": e = "(0.0 if %s == 0 else %s / %s)" % [b, a, b]
					"%": e = "(0.0 if %s == 0 else fmod(%s, %s))" % [b, a, b]
					"min": e = "minf(%s, %s)" % [a, b]
					"max": e = "maxf(%s, %s)" % [a, b]
					"pow": e = "pow(%s, %s)" % [a, b]
					_: e = "%s + %s" % [a, b]
				return {"outputs": {"result": e}},
		},
		{
			"type": "logic.compare", "category": "logic", "title": "Compare",
			"description": "Compares two values. \"==\" compares loosely (\"1\" equals 1).",
			"keywords": ["equal", "equals", "greater", "less", "if", "compare"],
			"props": [{"id": "op", "type": "select", "label": "Operator", "default": "==", "options": CMP_OPS.map(func(v: String) -> Dictionary: return {"value": v})}],
			"ports": {
				"inputs": [{"id": "a", "type": "any", "label": "A", "default": ""}, {"id": "b", "type": "any", "label": "B", "default": ""}],
				"outputs": [{"id": "result", "type": "boolean", "label": "Result"}],
			},
			"compile": func(c: BpScriptContext) -> Dictionary:
				var op := str(c.prop("op")) if CMP_OPS.has(str(c.prop("op"))) else "=="
				var a := c.inp("a")
				var b := c.inp("b")
				# числа с числами - прямо (быстрее), иначе по правилам JS
				if _is_num_expr(a) and _is_num_expr(b):
					return {"outputs": {"result": "%s %s %s" % [a, op, b]}}
				return {"outputs": {"result": "BpScriptRuntime.compare(%s, %s, %s)" % [a, BpScript.lit(op), b]}},
		},
		_logic("and", "AND"),
		_logic("or", "OR"),
		{
			"type": "logic.not", "category": "logic", "title": "NOT", "description": "Inverts a boolean.",
			"keywords": ["not", "invert", "negate"],
			"ports": {"inputs": [{"id": "value", "type": "boolean", "label": "Value", "default": false}], "outputs": [{"id": "result", "type": "boolean", "label": "Result"}]},
			"compile": func(c: BpScriptContext) -> Dictionary: return {"outputs": {"result": "not %s" % c.inp("value")}},
		},
		{
			"type": "string.concat", "category": "data", "title": "Join text",
			"description": "Joins two texts with an optional separator.", "keywords": ["concat", "join", "string", "text", "append"],
			"ports": {
				"inputs": [{"id": "a", "type": "string", "label": "A", "default": ""}, {"id": "b", "type": "string", "label": "B", "default": ""}, {"id": "separator", "type": "string", "label": "Separator", "default": ""}],
				"outputs": [{"id": "result", "type": "string", "label": "Result"}],
			},
			"compile": func(c: BpScriptContext) -> Dictionary:
				return {"outputs": {"result": "BpScriptRuntime.js_string(%s) + BpScriptRuntime.js_string(%s) + BpScriptRuntime.js_string(%s)" % [c.inp("a"), c.inp("separator"), c.inp("b")]}},
		},
		{
			"type": "convert.number", "category": "data", "title": "To number",
			"description": "Converts a value to a number (0 if it is not a number).", "keywords": ["parse", "number", "convert", "int", "float"],
			"ports": {"inputs": [{"id": "value", "type": "any", "label": "Value", "default": ""}], "outputs": [{"id": "result", "type": "number", "label": "Number"}]},
			"compile": func(c: BpScriptContext) -> Dictionary: return {"outputs": {"result": "BpScriptRuntime.parse_float(%s)" % c.inp("value")}},
		},
		{
			"type": "convert.string", "category": "data", "title": "To text",
			"description": "Converts a value to text (objects as JSON).", "keywords": ["string", "text", "convert", "json"],
			"ports": {"inputs": [{"id": "value", "type": "any", "label": "Value", "noLiteral": true}], "outputs": [{"id": "result", "type": "string", "label": "Text"}]},
			"compile": func(c: BpScriptContext) -> Dictionary: return {"outputs": {"result": "BpScriptRuntime.to_text(%s)" % c.inp("value")}},
		},
		{
			"type": "debug.log", "category": "debug", "title": "Print to console",
			"description": "Writes a value to the console.", "keywords": ["console", "log", "print", "debug"],
			"ports": {
				"inputs": [EXEC_IN, {"id": "label", "type": "string", "label": "Label", "default": ""}, {"id": "value", "type": "any", "label": "Value", "default": ""}],
				"outputs": [THEN],
			},
			"compile": func(c: BpScriptContext) -> String:
				return BpScript.join(["print(BpScriptRuntime.js_string(%s), \" \", BpScriptRuntime.to_text(%s))" % [c.inp("label"), c.inp("value")], c.next("then")]),
		},
		{
			"type": "code.js", "category": "code", "title": "GDScript", "color": "#7a4",
			"description": "Your own GDScript: the body of a function (inputs, ctx). Inputs are in `inputs`; return a dictionary of the outputs (`return {\"result\": 42}`). `ctx` is the context of the graph.",
			"keywords": ["code", "script", "custom", "gdscript", "function"],
			"props": [
				{"id": "code", "type": "code", "label": "Code", "default": "return {\"result\": inputs.value}"},
				{"id": "inputs", "type": "pins", "label": "Inputs", "default": [{"id": "value", "type": "any"}]},
				{"id": "outputs", "type": "pins", "label": "Outputs", "default": [{"id": "result", "type": "any"}]},
				{"id": "async", "type": "boolean", "label": "Async", "default": false},
			],
			"ports": func(p: Dictionary) -> Dictionary:
				var ins: Array = [EXEC_IN]
				for x in code_pins(p.get("inputs"), [{"id": "value", "type": "any"}]):
					var q: Dictionary = x.duplicate()
					if q["type"] == "string":
						q["default"] = ""
					ins.append(q)
				return {"inputs": ins, "outputs": [THEN] + code_pins(p.get("outputs"), [{"id": "result", "type": "any"}])},
			"compile": func(c: BpScriptContext) -> String:
				var ins := code_pins(c.prop("inputs"), [{"id": "value", "type": "any"}])
				var outs := code_pins(c.prop("outputs"), [{"id": "result", "type": "any"}])
				var user := str(c.prop("code") if c.prop("code") != null else "")
				var check := BpScript.build("extends RefCounted\nfunc f(inputs, ctx):\n%s\n" % BpScript.body(user))
				if check["script"] == null:
					c.error = "GDScript code does not compile"
					return ""
				if c.prop("async"):
					c.warn("Async code is not supported in GDScript")
				var fn := c.method(c.method_name("code"), "inputs, ctx", user)
				var r := c.local("r")
				var obj: Array = []
				for p in ins:
					obj.append("%s: %s" % [BpScript.lit(p["id"]), c.inp(p["id"])])
				var lines: Array = ["var %s = %s({%s}, ctx)" % [r, fn, ", ".join(obj)]]
				lines.append("if not (%s is Dictionary): %s = {}" % [r, r])
				for p in outs:
					lines.append(c.set_out(p["id"], "%s.get(%s)" % [r, BpScript.lit(p["id"])]))
				lines.append(c.next("then"))
				return BpScript.join(lines),
		},
		{
			"type": "code.expression", "category": "code", "title": "Expression", "color": "#7a4",
			"description": "An expression of `a` and `b`, e.g. `a * 2 + b` (JavaScript `Math.*` functions are understood).",
			"keywords": ["formula", "expression", "calc", "javascript"],
			"props": [{"id": "expression", "type": "code", "label": "Expression", "default": "a"}],
			"ports": {
				"inputs": [{"id": "a", "type": "any", "label": "a", "default": ""}, {"id": "b", "type": "any", "label": "b", "default": ""}],
				"outputs": [{"id": "result", "type": "any", "label": "Result"}],
			},
			"compile": func(c: BpScriptContext) -> Dictionary:
				var raw := str(c.prop("expression")) if c.prop("expression") != null and str(c.prop("expression")) != "" else "null"
				var expr := BpScriptRuntime.js_expression(raw, random_expr)
				var check := BpScript.build("extends RefCounted\nvar ctx\nfunc f(a, b):\n\treturn (%s)\n" % expr)
				if check["script"] == null:
					c.error = "The expression does not compile"
					return {"outputs": {"result": "null"}}
				var fn := c.method(c.method_name("expr"), "a, b", "return (%s)" % expr)
				return {"outputs": {"result": "%s(%s, %s)" % [fn, c.inp("a"), c.inp("b")]}},
		},
	]
	if graph != null:
		for d in list:
			d["graph"] = graph
	return list


static func _logic(type: String, title: String) -> Dictionary:
	return {
		"type": "logic." + type, "category": "logic", "title": title,
		"description": "True if both are true." if type == "and" else "True if at least one is true.",
		"keywords": [type, "boolean", "logic"],
		"ports": {
			"inputs": [{"id": "a", "type": "boolean", "label": "A", "default": false}, {"id": "b", "type": "boolean", "label": "B", "default": false}],
			"outputs": [{"id": "result", "type": "boolean", "label": "Result"}],
		},
		"compile": func(c: BpScriptContext) -> Dictionary:
			return {"outputs": {"result": "bool(%s %s %s)" % [c.inp("a"), "and" if type == "and" else "or", c.inp("b")]}},
	}


## Выражение числа как `Number(x)` JS: литерал - как есть, иначе через `BpScriptRuntime.number`.
static func _number(e: String) -> String:
	return e if _is_num_expr(e) else "BpScriptRuntime.number(%s)" % e


static func _is_num_expr(e: String) -> bool:
	return e.is_valid_float() or (e.begins_with("-") and e.substr(1).is_valid_float())
