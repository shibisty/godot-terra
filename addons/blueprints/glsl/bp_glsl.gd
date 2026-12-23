@tool
class_name BpGlsl
extends RefCounted
## Основа компиляторов граф -> GLSL: имена, числа, значения несвязанных входов, преобразование float <-> vec3,
## имена varying узла «По вершине», разбор пинов узла «Свой GLSL».
## Порт packages/webgl/src/glsl.ts и части nodes.ts из blueprintsjs (MIT). Числа и тексты выходят такими же,
## как в вебе: тесты сравнивают код построчно.

## Тип узла, чей вход считается на вершину и интерполируется для фрагментной стадии (varying).
const PER_VERTEX := "cv.pervertex"

const RESERVED := [
	"float", "int", "bool", "vec2", "vec3", "vec4", "mat3", "mat4", "in", "out", "inout", "void", "if", "else", "for",
	"while", "do", "return", "uniform", "const", "main", "true", "false", "discard", "break", "continue", "switch",
	"case", "default", "struct", "sampler2D", "highp", "mediump", "lowp", "precision", "layout", "flat", "smooth",
]

static var _ident_re: RegEx
static var _pin_re: RegEx
static var _split_re: RegEx


## Имя varying, которое пишет узел «По вершине».
static func varying_name(node_id: String) -> String:
	return "vVar_" + ident(node_id)


## Любой текст -> идентификатор GLSL (всё, кроме [A-Za-z0-9_], становится `_`).
static func ident(s: Variant) -> String:
	if _ident_re == null:
		_ident_re = RegEx.create_from_string("[^A-Za-z0-9_]")
	return _ident_re.sub(js_string(s), "_", true)


## Литерал float GLSL, как `f()` в вебе: до 7 знаков после точки, без лишних нулей, всегда с точкой.
static func f(n: Variant) -> String:
	var x := num(n)
	if not is_finite(x):
		return "0.0"
	var r := _js_fixed_number(x, 7)
	var s: String
	if r != 0.0 and absf(r) < 1e-6:
		s = "%.9f" % x  # в вебе String() даёт здесь запись с e, и берётся toFixed(9)
	elif absf(r) >= 1e21:
		s = _js_exp(r)
	else:
		s = _trim("%.7f" % r)
	return s if s.contains(".") else s + ".0"


## Число как `Number(v)` в JavaScript (null - это undefined: NaN).
static func num(v: Variant) -> float:
	if v is float or v is int:
		return float(v)
	if v is bool:
		return 1.0 if v else 0.0
	if v is String:
		var t: String = v.strip_edges()
		if t == "":
			return 0.0
		if t.is_valid_float() or t.is_valid_int():
			return t.to_float()
		if t.to_lower().begins_with("0x") and t.substr(2).is_valid_hex_number():
			return float(t.substr(2).hex_to_int())
		if t in ["Infinity", "+Infinity"]:
			return INF
		if t == "-Infinity":
			return -INF
		return NAN
	return NAN


## `String(v)` в JavaScript для чисел, строк, логических.
static func js_string(v: Variant) -> String:
	if v == null:
		return ""
	if v is bool:
		return "true" if v else "false"
	if v is int:
		return str(v)
	if v is float:
		if not is_finite(v):
			return "NaN" if is_nan(v) else ("Infinity" if v > 0 else "-Infinity")
		if v == floorf(v) and absf(v) < 1e21:
			return str(int(v))
		if absf(v) < 1e-6 or absf(v) >= 1e21:
			return _js_exp(v)
		return _shortest(v)
	return str(v)


## `Math.round` в JavaScript: половина - вверх.
static func js_round(x: float) -> float:
	return floorf(x + 0.5)


## Канал sRGB (0..1) -> линейный.
static func srgb_to_linear(c: float) -> float:
	return c / 12.92 if c <= 0.04045 else pow((c + 0.055) / 1.055, 2.4)


## Текст на несвязанном входе -> `{ type: "float" | "vec3", expr }` или null. Шестнадцатеричный цвет - sRGB,
## простые числа - линейные; `uv`, `pos`, `normal` - данные меша.
static func parse_literal(value: Variant) -> Variant:
	if value is int or value is float:
		return {"type": "float", "expr": f(value)} if is_finite(float(value)) else null
	if value is bool:
		return {"type": "float", "expr": "1.0" if value else "0.0"}
	if not (value is String):
		return null
	var s: String = value.strip_edges().to_lower()
	if s == "":
		return null
	if s == "uv":
		return {"type": "vec3", "expr": "vec3(BP_UV, 0.0)"}
	if s in ["pos", "position", "object"]:
		return {"type": "vec3", "expr": "BP_POS"}
	if s == "normal":
		return {"type": "vec3", "expr": "normalize(BP_NORMAL)"}
	if s.begins_with("#") and (s.length() == 4 or s.length() == 7) and s.substr(1).is_valid_hex_number():
		var h := s.substr(1)
		if h.length() == 3:
			h = h[0] + h[0] + h[1] + h[1] + h[2] + h[2]
		var parts: Array = []
		for i in [0, 2, 4]:
			var lin := srgb_to_linear(h.substr(i, 2).hex_to_int() / 255.0)
			parts.append(f(_js_fixed_number(lin, 5)))
		return {"type": "vec3", "expr": "vec3(%s)" % ", ".join(parts)}
	if _split_re == null:
		_split_re = RegEx.create_from_string("[\\s,;]+")
	var bits: Array = []
	for p in _split_re.sub(s, " ", true).strip_edges().split(" ", false):
		bits.append(p)
	if bits.size() >= 1 and bits.size() <= 3:
		var n: Array = []
		for p in bits:
			var x := num(p)
			if not is_finite(x):
				return null
			n.append(x)
		if n.size() == 1:
			return {"type": "float", "expr": f(n[0])}
		while n.size() < 3:
			n.append(0.0)
		return {"type": "vec3", "expr": "vec3(%s)" % ", ".join(n.map(f))}
	return null


## Выражение одного типа GLSL -> другого (float размножается, у vec3 берётся среднее).
static func coerce(expr: String, from: String, to: String) -> String:
	if from == to:
		return expr
	if from == "float" and to == "vec3":
		return "vec3(%s)" % expr
	if from == "vec3" and to == "float":
		return "dot(%s, vec3(1.0 / 3.0))" % expr
	return expr


## «a:float, b:vec3, c:color» -> [{ id, kind, pinType, gl }] (не больше 8; плохие пропускаются и сообщаются
## через `report.call(код, параметры)`). `number_type` - тип пина float в графах семейства.
static func parse_pins(text: Variant, report: Callable = Callable(), number_type: String = "float") -> Array:
	if _pin_re == null:
		_pin_re = RegEx.create_from_string("^([A-Za-z_][A-Za-z0-9_]*)\\s*:\\s*(float|vec3|color)$")
	var out: Array = []
	var seen := {}
	for part in ("" if text == null else js_string(text)).split(","):
		var t := part.strip_edges()
		if t == "":
			continue
		var m := _pin_re.search(t)
		var bad := m == null
		var pin_name := "" if bad else m.get_string(1)
		if not bad:
			bad = RESERVED.has(pin_name) or pin_name.begins_with("gl_") or pin_name.begins_with("bp_") or pin_name.begins_with("BP_") \
				or pin_name.contains("__") or seen.has(pin_name)
		if bad:
			if report.is_valid():
				report.call("bad-pin", {"pin": t})
			continue
		seen[pin_name] = true
		var kind := m.get_string(2)
		out.append({"id": pin_name, "kind": kind, "pinType": number_type if kind == "float" else kind, "gl": "vec3" if kind == "color" else kind})
	return out.slice(0, 8)


# ------------------------------------------------------------------- числа как в JavaScript

## `+x.toFixed(d)`: число, округлённое до d знаков.
static func _js_fixed_number(x: float, d: int) -> float:
	return (("%." + str(d) + "f") % x).to_float()


static func _trim(s: String) -> String:
	if not s.contains("."):
		return s
	s = s.rstrip("0")
	if s.ends_with("."):
		s = s.substr(0, s.length() - 1)
	if s == "-0":
		s = "0"
	return s


## Кратчайшая десятичная запись, которая читается обратно в то же число (как String() в JavaScript).
static func _shortest(v: float) -> String:
	for d in range(0, 21):
		var t := ("%." + str(d) + "f") % v
		if t.to_float() == v:
			return _trim(t)
	return _trim("%.20f" % v)


static func _js_exp(v: float) -> String:
	var e := int(floorf(log(absf(v)) / log(10.0)))
	var m := v / pow(10.0, e)
	if absf(m) >= 10.0:
		m /= 10.0
		e += 1
	var ms := _trim("%.15f" % m)
	return "%se%s%d" % [ms, "+" if e >= 0 else "-", absi(e)]
