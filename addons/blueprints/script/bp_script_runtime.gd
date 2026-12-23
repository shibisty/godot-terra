@tool
class_name BpScriptRuntime
extends RefCounted
## Что зовёт код общих узлов сценариев: преобразования значений с правилами JavaScript (в вебе их даёт сам язык),
## чтобы граф вёл себя так же: `String(1)` - "1", `parseFloat("12px")` - 12, нестрогое `"1" == 1`.

static var _float_re: RegEx


## `String(v)` JavaScript: целые числа без ".0", null - "null".
static func js_string(v: Variant) -> String:
	if v == null:
		return "null"
	if v is bool:
		return "true" if v else "false"
	if v is float:
		if is_nan(v):
			return "NaN"
		if is_inf(v):
			return "Infinity" if v > 0 else "-Infinity"
		if v == floorf(v) and absf(v) < 1e21:
			return str(int(v))
		return BpScript.num(v)
	if v is int:
		return str(v)
	return str(v)


## `Number(v)` JavaScript (не число -> NaN, пустая строка -> 0).
static func number(v: Variant) -> float:
	if v is float or v is int:
		return float(v)
	if v is bool:
		return 1.0 if v else 0.0
	if v == null:
		return 0.0
	var s := str(v).strip_edges()
	if s == "":
		return 0.0
	return s.to_float() if s.is_valid_float() else NAN


## `parseFloat(v) || 0`.
static func parse_float(v: Variant) -> float:
	if v is float or v is int:
		var x := float(v)
		return 0.0 if is_nan(x) else x
	if _float_re == null:
		_float_re = RegEx.create_from_string("^[+-]?(\\d+\\.?\\d*|\\.\\d+)([eE][+-]?\\d+)?")
	var m := _float_re.search(js_string(v).strip_edges())
	return m.get_string().to_float() if m != null else 0.0


## Текст значения: объекты - JSON, null - пусто (узел «В текст»).
static func to_text(v: Variant) -> String:
	if v == null:
		return ""
	if v is Dictionary or v is Array:
		return JSON.stringify(v)
	return js_string(v)


## Сравнение `a op b` по правилам JavaScript: `==` нестрогое (числа и строки сравниваются как числа), `<` строк -
## по тексту.
static func compare(a: Variant, op: String, b: Variant) -> bool:
	match op:
		"==": return _loose_eq(a, b)
		"!=": return not _loose_eq(a, b)
	if (a is String) and (b is String):
		match op:
			"<": return a < b
			">": return a > b
			"<=": return a <= b
			">=": return a >= b
	var x := number(a)
	var y := number(b)
	match op:
		"<": return x < y
		">": return x > y
		"<=": return x <= y
		">=": return x >= y
	return false


static func _loose_eq(a: Variant, b: Variant) -> bool:
	if a == null or b == null:
		return a == null and b == null
	var na := a is float or a is int or a is bool
	var nb := b is float or b is int or b is bool
	if na or nb:
		return number(a) == number(b)
	if typeof(a) == typeof(b):
		return a == b
	return js_string(a) == js_string(b)


## Выражение JavaScript узла «Выражение» в GDScript: `Math.f(` - функции GDScript, `===` - `==`. Остальной JS
## (тернарный оператор, методы строк) GDScript не поймёт - скрипт эмиттера тогда не соберётся.
static func js_expression(expr: String, random: String = "randf()") -> String:
	var s := expr.strip_edges()
	while s.ends_with(";"):
		s = s.substr(0, s.length() - 1).strip_edges()
	s = s.replace("===", "==").replace("!==", "!=")
	s = s.replace("Math.random()", random)
	s = s.replace("Math.PI", "PI").replace("Math.E", "2.718281828459045")
	for f in ["sin", "cos", "tan", "asin", "acos", "atan2", "atan", "sqrt", "abs", "floor", "ceil", "round", "exp", "log", "pow", "min", "max", "sign"]:
		s = s.replace("Math.%s(" % f, "%s(" % f)
	return s
