@tool
class_name BpDemoFamily
extends RefCounted
## Демонстрационное семейство графов «calc»: числа, арифметика, сравнение, выбор, результат.
## Показывает, из чего состоит семейство: плагин реестра (узлы, типы пинов, категории, проверки),
## «компилятор» (здесь - вычислитель графа) и расширение редактора (вкладка, раздел панели, пометка).
## Настоящие семейства (шейдеры, материалы, частицы, звук) устроены так же.

const TYPE := "calc"


static func plugin() -> Dictionary:
	return {
		"name": "calc",
		"graphTypes": [{"type": TYPE, "title": "Calculation", "description": "Numbers flowing into a result"}],
		"pinTypes": [
			{"id": "number", "color": "#7ec8a0", "single": "in", "literal": "number"},
			{"id": "bool", "color": "#d8736b", "single": "in", "literal": "boolean"},
			{"id": "text", "color": "#d9b45f", "single": "in", "literal": "string"},
		],
		"categories": [
			{"id": "input", "title": "Input", "color": "#2f6f4f"},
			{"id": "math", "title": "Math", "color": "#2f5d8a"},
			{"id": "logic", "title": "Logic", "color": "#7a4a2f"},
			{"id": "output", "title": "Output", "color": "#6a3f7a"},
		],
		"nodes": [
			{
				"type": "calc.number", "category": "input", "title": "Number", "keywords": ["value", "constant"],
				"description": "A constant.",
				"props": [{"id": "value", "type": "number", "label": "Value", "default": 1}],
				"ports": {"inputs": [], "outputs": [{"id": "out", "type": "number", "label": "Value"}]},
			},
			{
				"type": "calc.text", "category": "input", "title": "Label", "description": "A caption for the result.",
				"props": [
					{"id": "value", "type": "string", "label": "Text", "default": "Label", "required": true},
					{"id": "color", "type": "color", "label": "Colour", "default": "#d9b45f"},
					{"id": "note", "type": "text", "label": "Note"},
				],
				"ports": {"inputs": [], "outputs": [{"id": "out", "type": "text", "label": "Text"}]},
			},
			{
				"type": "calc.math", "category": "math", "title": "Math", "keywords": ["add", "subtract", "multiply", "divide", "+", "-", "*", "/"],
				"description": "Two numbers and an operation.",
				"props": [{"id": "op", "type": "select", "label": "Operation", "default": "add", "options": [
					{"value": "add", "label": "Add"}, {"value": "sub", "label": "Subtract"}, {"value": "mul", "label": "Multiply"}, {"value": "div", "label": "Divide"},
				]}],
				"ports": {
					"inputs": [{"id": "a", "type": "number", "label": "A", "default": 0}, {"id": "b", "type": "number", "label": "B", "default": 0}],
					"outputs": [{"id": "out", "type": "number", "label": "Result"}],
				},
			},
			{
				"type": "calc.sum", "category": "math", "title": "Sum", "description": "Adds any number of inputs.",
				"props": [{"id": "count", "type": "number", "label": "Inputs", "default": 3}],
				"ports": func(props: Dictionary) -> Dictionary:
					var ins: Array = []
					for i in clampi(int(props.get("count", 0)), 1, 8):
						ins.append({"id": "in%d" % (i + 1), "type": "number", "label": "In %d" % (i + 1), "default": 0})
					return {"inputs": ins, "outputs": [{"id": "out", "type": "number", "label": "Result"}]},
			},
			{
				"type": "calc.compare", "category": "logic", "title": "Greater than", "description": "A > B.",
				"ports": {
					"inputs": [{"id": "a", "type": "number", "label": "A", "default": 0}, {"id": "b", "type": "number", "label": "B", "default": 0}],
					"outputs": [{"id": "out", "type": "bool", "label": "Result"}],
				},
			},
			{
				"type": "calc.select", "category": "logic", "title": "Select", "description": "One of two numbers by a condition.",
				"ports": {
					"inputs": [
						{"id": "cond", "type": "bool", "label": "Condition", "default": true},
						{"id": "a", "type": "number", "label": "If true", "default": 1}, {"id": "b", "type": "number", "label": "If false", "default": 0},
					],
					"outputs": [{"id": "out", "type": "number", "label": "Result"}],
				},
			},
			{
				"type": "calc.output", "category": "output", "title": "Result", "description": "The value of the graph.",
				"props": [{"id": "round", "type": "boolean", "label": "Round", "default": false}],
				"ports": {
					"inputs": [{"id": "value", "type": "number", "label": "Value", "required": true, "noLiteral": true}, {"id": "label", "type": "text", "label": "Label", "default": "Result"}],
					"outputs": [],
				},
			},
		],
		"validate": func(bp: Dictionary, _registry: BpRegistry) -> Array:
			if bp.get("type") != TYPE:
				return []
			var outputs: Array = bp["nodes"].filter(func(n: Dictionary) -> bool: return n["type"] == "calc.output" and not n.get("disabled", false))
			if outputs.is_empty():
				return [{"severity": "warning", "code": "calc-no-output", "message": "Add a Result block"}]
			if outputs.size() > 1:
				return [{"severity": "warning", "code": "calc-many-outputs", "message": "More than one Result: the first one is used", "nodeId": outputs[1]["id"]}]
			return [],
		"diagnose": func(bp: Dictionary, registry: BpRegistry) -> Array:
			return evaluate(bp, registry)["diagnostics"] if bp.get("type") == TYPE else [],
	}


static func registry() -> BpRegistry:
	return BpRegistry.new([], [plugin()])


## «Компилятор» семейства: значение графа. `{ ok, value, label, diagnostics }`.
static func evaluate(bp: Dictionary, registry: BpRegistry) -> Dictionary:
	var ctx := {"bp": bp, "registry": registry, "nodes": {}, "cache": {}, "stack": {}, "diagnostics": []}
	for n in bp["nodes"]:
		ctx["nodes"][n["id"]] = n
	for n in bp["nodes"]:
		if n["type"] == "calc.output" and not n.get("disabled", false):
			var v: Variant = _input(ctx, n, "value")
			if v == null:
				return {"ok": false, "value": null, "label": "", "diagnostics": ctx["diagnostics"]}
			if registry.props_of(n).get("round", false):
				v = roundf(_num(v))
			return {"ok": true, "value": v, "label": str(_input(ctx, n, "label")), "diagnostics": ctx["diagnostics"]}
	return {"ok": false, "value": null, "label": "", "diagnostics": ctx["diagnostics"]}


static func _input(ctx: Dictionary, n: Dictionary, pin_id: String) -> Variant:
	for l in ctx["bp"]["links"]:
		if l["to"][0] == n["id"] and l["to"][1] == pin_id:
			return _value(ctx, l["from"][0])
	return ctx["registry"].props_of(n).get(pin_id)


static func _value(ctx: Dictionary, id: String) -> Variant:
	if ctx["cache"].has(id):
		return ctx["cache"][id]
	var n: Variant = ctx["nodes"].get(id)
	if n == null or n.get("disabled", false):
		return 0.0
	if ctx["stack"].has(id):
		ctx["diagnostics"].append({"severity": "error", "code": "calc-cycle", "message": "The graph has a loop", "nodeId": id})
		return 0.0
	ctx["stack"][id] = true
	var props: Dictionary = ctx["registry"].props_of(n)
	var out: Variant = 0.0
	match n["type"]:
		"calc.number":
			out = _num(props.get("value", 0))
		"calc.text":
			out = str(props.get("value", ""))
		"calc.math":
			var a := _num(_input(ctx, n, "a"))
			var b := _num(_input(ctx, n, "b"))
			match props.get("op", "add"):
				"add": out = a + b
				"sub": out = a - b
				"mul": out = a * b
				"div":
					if b == 0.0:
						ctx["diagnostics"].append({"severity": "error", "code": "calc-div-zero", "message": "Division by zero", "nodeId": id})
					else:
						out = a / b
		"calc.sum":
			var total := 0.0
			for pin in ctx["registry"].ports(n)["inputs"]:
				total += _num(_input(ctx, n, pin["id"]))
			out = total
		"calc.compare":
			out = _num(_input(ctx, n, "a")) > _num(_input(ctx, n, "b"))
		"calc.select":
			out = _num(_input(ctx, n, "a")) if _input(ctx, n, "cond") == true else _num(_input(ctx, n, "b"))
	ctx["stack"].erase(id)
	ctx["cache"][id] = out
	return out


static func _num(v: Variant) -> float:
	if v is float or v is int:
		return float(v)
	if v is bool:
		return 1.0 if v else 0.0
	if v is String and v.is_valid_float():
		return v.to_float()
	return 0.0


## Что семейство добавляет редактору: вкладка с JSON графа, результат в панели графа, пометка у названия.
static func extension() -> Dictionary:
	return {
		"name": "calc",
		"badge": func(editor: BpEditor) -> String:
			var r := evaluate(editor.state.bp, editor.registry)
			return "= %s" % BpSchema._text(r["value"]) if r["ok"] else "",
		"graphPanel": func(editor: BpEditor) -> Array:
			var r := evaluate(editor.state.bp, editor.registry)
			var l := Label.new()
			l.text = "%s: %s" % [r["label"], BpSchema._text(r["value"])] if r["ok"] else "—"
			l.add_theme_font_size_override("font_size", 22)
			return [l],
		"tabs": func(editor: BpEditor) -> Array:
			var code := TextEdit.new()
			code.editable = false
			return [{"id": "json", "title": "JSON", "control": code, "update": func() -> void: code.text = BpSchema.stringify(editor.blueprint(), "  ")}],
	}


## Пример графа: (3 + 4) * 2, больше ли 10, выбор, сумма.
static func sample(reg: BpRegistry) -> Dictionary:
	return BpBuilder.new("Demo", {"type": TYPE, "description": "A small family to try the editor"}, reg) \
		.node("three", "calc.number", {"value": 3}, [40, 56]) \
		.node("add", "calc.math", {"op": "add", "b": 4}, [240, 40]) \
		.node("mul", "calc.math", {"op": "mul", "b": 2}, [472, 40]) \
		.node("big", "calc.compare", {"b": 10}, [704, 40]) \
		.node("pick", "calc.select", {"a": 100, "b": -1}, [912, 24]) \
		.node("sum", "calc.sum", {"count": 3, "in3": 0.5}, [1136, 104]) \
		.node("name", "calc.text", {"value": "Итог"}, [1136, 328]) \
		.node("out", "calc.output", {}, [1352, 168]) \
		.link("three.out", "add.a").link("add.out", "mul.a").link("mul.out", "big.a").link("big.out", "pick.cond") \
		.link("pick.out", "sum.in1").link("mul.out", "sum.in2").link("sum.out", "out.value").link("name.out", "out.label") \
		.comment("Арифметика", [216, -24], [464, 200], "#2f5d8a") \
		.build()


## Русские тексты семейства (названия блоков, подписи, проблемы).
const RU := {
	"graph.calc": "Вычисление",
	"cat.input": "Ввод", "cat.math": "Математика", "cat.logic": "Логика", "cat.output": "Вывод",
	"node.calc.number": "Число", "node.calc.text": "Подпись", "node.calc.math": "Действие", "node.calc.sum": "Сумма",
	"node.calc.compare": "Больше", "node.calc.select": "Выбор", "node.calc.output": "Результат",
	"desc.calc.number": "Постоянное число.", "desc.calc.text": "Подпись для результата.", "desc.calc.math": "Два числа и действие.",
	"desc.calc.sum": "Складывает любое число входов.", "desc.calc.compare": "A больше B.",
	"desc.calc.select": "Одно из двух чисел по условию.", "desc.calc.output": "Значение графа.",
	"label.Value": "Значение", "label.Text": "Текст", "label.Colour": "Цвет", "label.Note": "Заметка", "label.Operation": "Действие",
	"label.Add": "Сложить", "label.Subtract": "Вычесть", "label.Multiply": "Умножить", "label.Divide": "Разделить",
	"label.Result": "Результат", "label.Inputs": "Входов", "label.Condition": "Условие", "label.If true": "Если да",
	"label.If false": "Если нет", "label.Round": "Округлить", "label.Label": "Подпись",
	"label.In 1": "Вход 1", "label.In 2": "Вход 2", "label.In 3": "Вход 3", "label.In 4": "Вход 4",
	"label.In 5": "Вход 5", "label.In 6": "Вход 6", "label.In 7": "Вход 7", "label.In 8": "Вход 8",
	"diag.calc-no-output": "Добавьте блок «Результат»", "diag.calc-many-outputs": "Больше одного «Результата»: используется первый",
	"diag.calc-cycle": "В графе есть петля", "diag.calc-div-zero": "Деление на ноль",
}
