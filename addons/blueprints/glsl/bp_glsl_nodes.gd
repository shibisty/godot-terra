@tool
class_name BpGlslNodes
extends RefCounted
## Узлы, общие для графов-шейдеров (семейства «шейдер», «материал» и свои): ввод, текстуры, цвет, конвертеры,
## векторы, готовые эффекты. Каждое определение - обычное определение узла блюпринта плюс обработчик
## `glsl: Callable(c: BpGlslContext) -> Dictionary` (выходной пин -> выражение GLSL), его вызывает компилятор
## семейства.
##
## Пины: выходы несут настоящий тип (`float` - или как его называет семейство -, `vec3` = вектор, `color`),
## входы - `any`, чтобы число шло во вход вектора и наоборот (компилятор приводит). Значение на несвязанном входе:
## `0.5`, `1, 0.5, 0`, `#ff8800` (sRGB), `uv`, `pos`, `normal`.
##
## Порт packages/webgl/src/nodes.ts из blueprintsjs (MIT): те же типы, пины, настройки и тот же код GLSL.
## Отличия для цели "godot": «Картинка» переворачивает V (у Godot строка 0 картинки - верх), «Свой GLSL»
## вставляет код в стадию, а не в отдельную функцию (во функциях Godot нет UV, VERTEX и других встроенных).

## Порядок палитры.
const CATEGORIES := ["input", "texture", "color", "converter", "vector", "effect", "output"]

## Цвета заголовков категорий (как в Blender).
const CATEGORY_COLORS := {
	"input": "#8a3b3b", "texture": "#a35f22", "color": "#8c8a24", "converter": "#2f6f86",
	"vector": "#5252a3", "effect": "#2e7d5b", "output": "#9b2f2f",
}

## Цвета пинов по типам (`number` - так материалы называют `float`).
const SOCKET_COLORS := {"float": "#a1a1a1", "number": "#a1a1a1", "vec3": "#7b7bd6", "color": "#d9d233", "any": "#a1a1a1"}

const LETTERS := "ABCDEFGH"

const CUSTOM_DEFAULTS := {
	"inputs": "p:vec3, t:float",
	"outputs": "v:float, c:color",
	"code": "float d = length(p.xy - vec2(0.5));\nv = 0.5 + 0.5 * sin(d * 40.0 - t * 4.0);\nc = vec3(v, v * 0.6, 1.0 - v);",
}

## Имена картинок библиотеки текстур (подсказки поля «Текстура»); редактор держит список в актуальном виде.
static var image_options: Array = []


## Вход `any` с литералом.
static func value_input(id: String, label: String, default_value: Variant, extra: Dictionary = {}) -> Dictionary:
	var d := {"id": id, "type": "any", "label": label, "default": default_value}
	d.merge(extra, true)
	return d


static func _p(type: String, id: String, label: String) -> Dictionary:
	return {"id": id, "type": type, "label": label}


static func _opts(table: Dictionary) -> Array:
	return table.keys().map(func(k: String) -> Dictionary: return {"value": k, "label": table[k][0]})


static func _key(v: Variant) -> String:
	return BpGlsl.js_string(v)


static func _truthy(v: Variant) -> bool:
	return BpSchema._truthy(v)


static func _par(x: String) -> String:
	return "(" + x + ")"


# ------------------------------------------------------------------------- таблицы действий

static func _math() -> Dictionary:
	return {
		"add": ["Add", 2, func(a: String, b: String) -> String: return "%s + %s" % [a, b]],
		"subtract": ["Subtract", 2, func(a: String, b: String) -> String: return "%s - %s" % [a, b]],
		"multiply": ["Multiply", 2, func(a: String, b: String) -> String: return "%s * %s" % [a, b]],
		"divide": ["Divide", 2, func(a: String, b: String) -> String: return "(%s != 0.0 ? %s / %s : 0.0)" % [b, a, b]],
		"power": ["Power", 2, func(a: String, b: String) -> String: return "pow(max(%s, 0.0), %s)" % [a, b]],
		"modulo": ["Modulo", 2, func(a: String, b: String) -> String: return "(%s != 0.0 ? mod(%s, %s) : 0.0)" % [b, a, b]],
		"minimum": ["Minimum", 2, func(a: String, b: String) -> String: return "min(%s, %s)" % [a, b]],
		"maximum": ["Maximum", 2, func(a: String, b: String) -> String: return "max(%s, %s)" % [a, b]],
		"less": ["Less Than", 2, func(a: String, b: String) -> String: return "(%s < %s ? 1.0 : 0.0)" % [a, b]],
		"greater": ["Greater Than", 2, func(a: String, b: String) -> String: return "(%s > %s ? 1.0 : 0.0)" % [a, b]],
		"sqrt": ["Square Root", 1, func(a: String, _b: String) -> String: return "sqrt(max(%s, 0.0))" % a],
		"abs": ["Absolute", 1, func(a: String, _b: String) -> String: return "abs(%s)" % a],
		"sine": ["Sine", 1, func(a: String, _b: String) -> String: return "sin(%s)" % a],
		"cosine": ["Cosine", 1, func(a: String, _b: String) -> String: return "cos(%s)" % a],
		"tangent": ["Tangent", 1, func(a: String, _b: String) -> String: return "tan(%s)" % a],
		"floor": ["Floor", 1, func(a: String, _b: String) -> String: return "floor(%s)" % a],
		"ceil": ["Ceil", 1, func(a: String, _b: String) -> String: return "ceil(%s)" % a],
		"round": ["Round", 1, func(a: String, _b: String) -> String: return "floor(%s + 0.5)" % a],
		"fract": ["Fraction", 1, func(a: String, _b: String) -> String: return "fract(%s)" % a],
		"sign": ["Sign", 1, func(a: String, _b: String) -> String: return "sign(%s)" % a],
	}


static func _vmath() -> Dictionary:
	return {
		"add": ["Add", 2, "v", func(a: String, b: String) -> String: return "%s + %s" % [a, b]],
		"subtract": ["Subtract", 2, "v", func(a: String, b: String) -> String: return "%s - %s" % [a, b]],
		"multiply": ["Multiply", 2, "v", func(a: String, b: String) -> String: return "%s * %s" % [a, b]],
		"divide": ["Divide", 2, "v", func(a: String, b: String) -> String: return "%s / %s" % [a, b]],
		"scale": ["Scale", 2, "v", func(a: String, b: String) -> String: return "%s * %s" % [a, b]],
		"cross": ["Cross Product", 2, "v", func(a: String, b: String) -> String: return "cross(%s, %s)" % [a, b]],
		"reflect": ["Reflect", 2, "v", func(a: String, b: String) -> String: return "reflect(%s, normalize(%s))" % [a, b]],
		"minimum": ["Minimum", 2, "v", func(a: String, b: String) -> String: return "min(%s, %s)" % [a, b]],
		"maximum": ["Maximum", 2, "v", func(a: String, b: String) -> String: return "max(%s, %s)" % [a, b]],
		"dot": ["Dot Product", 2, "f", func(a: String, b: String) -> String: return "dot(%s, %s)" % [a, b]],
		"distance": ["Distance", 2, "f", func(a: String, b: String) -> String: return "distance(%s, %s)" % [a, b]],
		"length": ["Length", 1, "f", func(a: String, _b: String) -> String: return "length(%s)" % a],
		"normalize": ["Normalize", 1, "v", func(a: String, _b: String) -> String: return "(length(%s) > 0.0 ? normalize(%s) : vec3(0.0))" % [a, a]],
		"abs": ["Absolute", 1, "v", func(a: String, _b: String) -> String: return "abs(%s)" % a],
		"floor": ["Floor", 1, "v", func(a: String, _b: String) -> String: return "floor(%s)" % a],
		"fract": ["Fraction", 1, "v", func(a: String, _b: String) -> String: return "fract(%s)" % a],
	}


static func _blend() -> Dictionary:
	return {
		"mix": ["Mix", func(_a: String, b: String) -> String: return b],
		"add": ["Add", func(a: String, b: String) -> String: return "%s + %s" % [a, b]],
		"multiply": ["Multiply", func(a: String, b: String) -> String: return "%s * %s" % [a, b]],
		"subtract": ["Subtract", func(a: String, b: String) -> String: return "%s - %s" % [a, b]],
		"screen": ["Screen", func(a: String, b: String) -> String: return "1.0 - (1.0 - %s) * (1.0 - %s)" % [a, b]],
		"difference": ["Difference", func(a: String, b: String) -> String: return "abs(%s - %s)" % [a, b]],
		"darken": ["Darken", func(a: String, b: String) -> String: return "min(%s, %s)" % [a, b]],
		"lighten": ["Lighten", func(a: String, b: String) -> String: return "max(%s, %s)" % [a, b]],
	}


## «0:#000000, 0.6:#ff8800, 1:#fff» -> [{ pos, expr }] по возрастанию позиции.
static func _parse_stops(text: Variant, c: BpGlslContext) -> Array:
	var out: Array = []
	for part in BpGlsl.js_string(text if _truthy(text) else "").split(","):
		var i := part.find(":")
		if i < 0:
			continue
		var pos := BpGlsl.num(part.substr(0, i).strip_edges())
		var lit: Variant = BpGlsl.parse_literal(part.substr(i + 1).strip_edges())
		if not is_finite(pos) or lit == null:
			c.warn("bad-stop", {"stop": part.strip_edges()})
			continue
		out.append({"pos": pos, "expr": lit["expr"] if lit["type"] == "vec3" else "vec3(%s)" % lit["expr"]})
	# устойчивая сортировка, как Array.sort в JavaScript
	var indexed: Array = []
	for k in out.size():
		indexed.append([out[k], k])
	indexed.sort_custom(func(a: Array, b: Array) -> bool:
		return a[0]["pos"] < b[0]["pos"] or (a[0]["pos"] == b[0]["pos"] and a[1] < b[1]))
	return indexed.map(func(x: Array) -> Dictionary: return x[0])


## Число из настройки в пределах [lo, hi] (иначе `d`).
static func _clamped(c: BpGlslContext, id: String, lo: float, hi: float, d: float) -> float:
	var v := BpGlsl.num(c.prop(id))
	return clampf(v, lo, hi) if is_finite(v) else d


# ------------------------------------------------------------------------------------ узлы

## Общий набор узлов. options: number (тип пина float, по умолчанию "float"), graph (тип графа узлов),
## helpers (функции, которые «Свой GLSL» предлагает в подсказках; по умолчанию общие).
static func create(options: Dictionary = {}) -> Array:
	var number_type: String = options.get("number", "float")
	var graph: Variant = options.get("graph")
	var helper_names: Array = (options.get("helpers", BpGlslLib.HELPERS) as Dictionary).keys()
	var inp := value_input
	var fo := func(id: String, label: String) -> Dictionary: return _p(number_type, id, label)
	var vo := func(id: String, label: String) -> Dictionary: return _p("vec3", id, label)
	var co := func(id: String, label: String) -> Dictionary: return _p("color", id, label)
	var pins := func(text: Variant, report: Callable) -> Array: return BpGlsl.parse_pins(text, report, number_type)
	var MATH := _math()
	var VMATH := _vmath()
	var BLEND := _blend()
	var list: Array = []

	# ------------------------------------------------------------------------ Ввод
	list.append({
		"type": "in.texcoord", "category": "input", "title": "Texture Coordinate", "keywords": ["uv", "position", "normal", "coords"],
		"ports": {"inputs": [], "outputs": [vo.call("UV", "UV"), fo.call("U", "U"), fo.call("V", "V"), vo.call("Object", "Object"), vo.call("Normal", "Normal")]},
		"glsl": func(_c: BpGlslContext) -> Dictionary:
			return {"UV": "vec3(BP_UV, 0.0)", "U": "BP_UV.x", "V": "BP_UV.y", "Object": "BP_POS", "Normal": "normalize(BP_NORMAL)"},
	})
	list.append({
		"type": "in.time", "category": "input", "title": "Time", "keywords": ["animation", "seconds", "fps", "frame rate", "stepped"],
		"description": "Seconds since start. Frame Rate > 0 steps the time (e.g. 12 for a choppy, hand-drawn look).",
		"props": [{"id": "fps", "type": "number", "label": "Frame Rate", "default": 0}],
		"ports": {"inputs": [], "outputs": [fo.call("Time", "Time")]},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			var fps := BpGlsl.num(c.prop("fps"))
			return {"Time": "(floor(uTime * %s) / %s)" % [BpGlsl.f(fps), BpGlsl.f(fps)] if is_finite(fps) and fps > 0 else "uTime"},
	})
	list.append({
		"type": "in.value", "category": "input", "title": "Value", "keywords": ["float", "number", "constant"],
		"props": [{"id": "value", "type": "number", "label": "Value", "default": 0.5}],
		"ports": {"inputs": [], "outputs": [fo.call("Value", "Value")]},
		"glsl": func(c: BpGlslContext) -> Dictionary: return {"Value": BpGlsl.f(c.prop("value"))},
	})
	list.append({
		"type": "in.rgb", "category": "input", "title": "RGB", "keywords": ["color", "colour", "constant"],
		"props": [{"id": "color", "type": "string", "label": "Color", "default": "#c8783c"}, {"id": "alpha", "type": "number", "label": "Alpha", "default": 1}],
		"ports": {"inputs": [], "outputs": [co.call("Color", "Color"), fo.call("Alpha", "Alpha")]},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			var lit: Variant = BpGlsl.parse_literal(c.prop("color"))
			if lit == null:
				c.warn("bad-color", {"color": BpGlsl.js_string(c.prop("color"))})
			var color: String = "vec3(0.8)" if lit == null else (lit["expr"] if lit["type"] == "vec3" else "vec3(%s)" % lit["expr"])
			return {"Color": color, "Alpha": BpGlsl.f(c.prop("alpha"))},
	})
	list.append({
		"type": "in.fresnel", "category": "input", "title": "Fresnel", "keywords": ["rim", "edge", "angle"],
		"ports": {"inputs": [inp.call("IOR", "IOR", 1.45)], "outputs": [fo.call("Fac", "Fac")]},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			c.use("fresnel")
			return {"Fac": "bp_fresnel(%s, BP_NORMALV, BP_VIEWDIR)" % c.inp("IOR", "float")},
	})
	list.append({
		"type": "in.vertexuv", "category": "input", "title": "Vertex TexCoord", "keywords": ["uvwt", "particle", "custom data", "stream"],
		"description": "Mesh UV. W and T are the particle custom-data slots (UV stream in Unity): 0 in this preview.",
		"ports": {"inputs": [], "outputs": [fo.call("U", "U"), fo.call("V", "V"), fo.call("W", "W"), fo.call("T", "T")]},
		"glsl": func(_c: BpGlslContext) -> Dictionary: return {"U": "BP_UVWT.x", "V": "BP_UVWT.y", "W": "BP_UVWT.z", "T": "BP_UVWT.w"},
	})
	list.append({
		"type": "in.vertexcolor", "category": "input", "title": "Vertex Color", "keywords": ["particle", "tint"],
		"description": "Per-vertex colour (particle colour in Unity). The preview meshes have none, so it is white.",
		"ports": {"inputs": [], "outputs": [co.call("Color", "Color"), fo.call("Alpha", "Alpha")]},
		"glsl": func(_c: BpGlslContext) -> Dictionary: return {"Color": "BP_VCOLOR.rgb", "Alpha": "BP_VCOLOR.a"},
	})

	# --------------------------------------------------------------------- Текстуры
	list.append({
		"type": "tex.image", "category": "texture", "title": "Image Texture", "keywords": ["texture", "png", "jpg", "sampler", "image", "bitmap"],
		"description": "Samples an image of the texture library with the UV in Vector. Empty name = white.",
		"props": [
			{"id": "texture", "type": "string", "label": "Texture", "default": "", "options": image_options},
			{"id": "space", "type": "select", "label": "Color space", "default": "srgb", "options": [{"value": "srgb", "label": "sRGB (colour)"}, {"value": "data", "label": "Non-colour (data)"}]},
			{"id": "filter", "type": "select", "label": "Filter", "default": "linear", "options": [{"value": "linear", "label": "Linear"}, {"value": "closest", "label": "Closest"}]},
		],
		"ports": {
			"inputs": [inp.call("Vector", "Vector", "uv")],
			"outputs": [co.call("Color", "Color"), fo.call("R", "R"), fo.call("G", "G"), fo.call("B", "B"), fo.call("Alpha", "Alpha")],
		},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			var image := BpGlsl.js_string(c.prop("texture") if _truthy(c.prop("texture")) else "").strip_edges()
			if image == "":
				return {"Color": "vec3(1.0)", "R": "1.0", "G": "1.0", "B": "1.0", "Alpha": "1.0"}
			var t := c.tmp("tex")
			var sampler := c.texture(image)
			var uv := "(%s).xy" % c.inp("Vector", "vec3")
			if c.target == "godot":
				# у картинок Godot строка 0 - верх, в графе V идёт вверх, как в вебе
				uv = "(vec2(0.0, 1.0) + vec2(1.0, -1.0) * %s)" % uv
			if c.prop("filter") == "closest":
				# точечная выборка (вид PS1): UV - к центрам текселей
				var ts := c.tmp("size")
				c.line("vec2 %s = vec2(textureSize(%s, 0));" % [ts, sampler])
				# только уровень 0: у привязанных UV скачут производные, а мипмапов у PS1 не было
				c.line("vec4 %s = textureLod(%s, (floor(%s * %s) + 0.5) / %s, 0.0);" % [t, sampler, uv, ts, ts])
			else:
				c.line("vec4 %s = texture(%s, %s);" % [t, sampler, uv])
			var raw: bool = c.prop("space") == "data" or c.target == "unity"
			var lin := func(e: String) -> String:
				return e if raw else "pow(%s, %s)" % [e, "vec3(2.2)" if e.contains(".rgb") else "2.2"]
			return {"Color": lin.call(t + ".rgb"), "R": lin.call(t + ".r"), "G": lin.call(t + ".g"), "B": lin.call(t + ".b"), "Alpha": t + ".a"},
	})
	list.append({
		"type": "tex.noise", "category": "texture", "title": "Noise Texture", "keywords": ["fbm", "perlin", "clouds"],
		"ports": {
			"inputs": [inp.call("Vector", "Vector", "uv"), inp.call("Scale", "Scale", 5), inp.call("Detail", "Detail", 2), inp.call("Roughness", "Roughness", 0.5)],
			"outputs": [fo.call("Fac", "Fac"), co.call("Color", "Color")],
		},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			c.use("fbm")
			var q := c.tmp("p")
			c.line("vec3 %s = %s * %s;" % [q, c.inp("Vector", "vec3"), c.inp("Scale", "float")])
			var d := c.inp("Detail", "float")
			var r := c.inp("Roughness", "float")
			var n := func(off: String) -> String: return "bp_fbm(%s%s, %s, %s)" % [q, off, d, r]
			return {"Fac": n.call(""), "Color": "vec3(%s, %s, %s)" % [n.call(""), n.call(" + vec3(13.5)"), n.call(" + vec3(27.1)")]},
	})
	list.append({
		"type": "tex.voronoi", "category": "texture", "title": "Voronoi Texture", "keywords": ["cells", "worley", "cellular"],
		"ports": {
			"inputs": [inp.call("Vector", "Vector", "uv"), inp.call("Scale", "Scale", 5), inp.call("Randomness", "Randomness", 1)],
			"outputs": [fo.call("Distance", "Distance"), co.call("Color", "Color")],
		},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			c.use("voronoi")
			var t := c.tmp("vor")
			c.line("vec4 %s = bp_voronoi(%s * %s, clamp(%s, 0.0, 1.0));" % [t, c.inp("Vector", "vec3"), c.inp("Scale", "float"), c.inp("Randomness", "float")])
			return {"Distance": t + ".x", "Color": t + ".yzw"},
	})
	list.append({
		"type": "tex.gradient", "category": "texture", "title": "Gradient Texture", "keywords": ["linear", "radial", "ramp"],
		"props": [{"id": "kind", "type": "select", "label": "Type", "default": "linear", "options": [
			{"value": "linear", "label": "Linear"}, {"value": "quadratic", "label": "Quadratic"}, {"value": "easing", "label": "Easing"},
			{"value": "vertical", "label": "Vertical"}, {"value": "diagonal", "label": "Diagonal"}, {"value": "radial", "label": "Outward"},
			{"value": "spherical", "label": "Spherical"},
		]}],
		"ports": {"inputs": [inp.call("Vector", "Vector", "uv")], "outputs": [fo.call("Fac", "Fac"), co.call("Color", "Color")]},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			var v := c.tmp("g")
			c.line("vec3 %s = %s;" % [v, c.inp("Vector", "vec3")])
			var e: Dictionary = {
				"linear": "clamp(%s.x, 0.0, 1.0)" % v,
				"quadratic": "pow(clamp(%s.x, 0.0, 1.0), 2.0)" % v,
				"easing": "smoothstep(0.0, 1.0, %s.x)" % v,
				"vertical": "clamp(%s.y, 0.0, 1.0)" % v,
				"diagonal": "clamp((%s.x + %s.y) * 0.5, 0.0, 1.0)" % [v, v],
				"radial": "(atan(%s.y, %s.x) / 6.2831853 + 0.5)" % [v, v],
				"spherical": "max(1.0 - length(%s), 0.0)" % v,
			}
			var x: String = e.get(_key(c.prop("kind")), e["linear"])
			return {"Fac": x, "Color": "vec3(%s)" % x},
	})
	list.append({
		"type": "tex.checker", "category": "texture", "title": "Checker Texture", "keywords": ["chess", "tiles"],
		"ports": {
			"inputs": [inp.call("Vector", "Vector", "uv"), inp.call("Color1", "Color1", "#cccccc"), inp.call("Color2", "Color2", "#333333"), inp.call("Scale", "Scale", 5)],
			"outputs": [co.call("Color", "Color"), fo.call("Fac", "Fac")],
		},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			c.use("checker")
			var t := c.tmp("chk")
			c.line("float %s = bp_checker(%s * %s);" % [t, c.inp("Vector", "vec3"), c.inp("Scale", "float")])
			return {"Color": "mix(%s, %s, %s)" % [c.inp("Color2", "vec3"), c.inp("Color1", "vec3"), t], "Fac": t},
	})

	# ------------------------------------------------------------------------- Цвет
	list.append({
		"type": "col.mix", "category": "color", "title": "Mix", "keywords": ["blend", "lerp", "multiply", "add"],
		"props": [
			{"id": "dataType", "type": "select", "label": "Data type", "default": "color", "options": [{"value": "color", "label": "Color"}, {"value": "vector", "label": "Vector"}, {"value": "float", "label": "Float"}]},
			{"id": "blend", "type": "select", "label": "Blend", "default": "mix", "options": _opts(BLEND)},
			{"id": "clamp", "type": "boolean", "label": "Clamp result", "default": false},
		],
		"ports": func(pr: Dictionary) -> Dictionary:
			var t: String = _key(pr.get("dataType")) if _truthy(pr.get("dataType")) else "color"
			var is_f := t == "float"
			var out: Dictionary = fo.call("Result", "Result") if is_f else (vo.call("Result", "Result") if t == "vector" else co.call("Result", "Result"))
			return {"inputs": [inp.call("Fac", "Factor", 0.5), inp.call("A", "A", 0 if is_f else "#808080"), inp.call("B", "B", 1 if is_f else "#cccccc")], "outputs": [out]},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			var t := "float" if c.prop("dataType") == "float" else "vec3"
			var a := c.inp("A", t)
			var b := c.inp("B", t)
			var blended: String = (BLEND.get(_key(c.prop("blend")), BLEND["mix"]) as Array)[1].call(a, b)
			var e := "mix(%s, %s, clamp(%s, 0.0, 1.0))" % [a, _par(blended), c.inp("Fac", "float")]
			if _truthy(c.prop("clamp")):
				e = "clamp(%s, 0.0, 1.0)" % e
			return {"Result": e},
	})
	list.append({
		"type": "col.invert", "category": "color", "title": "Invert Color", "keywords": ["negative"],
		"ports": {"inputs": [inp.call("Fac", "Factor", 1), inp.call("Color", "Color", "#000000")], "outputs": [co.call("Color", "Color")]},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			var col := c.inp("Color", "vec3")
			return {"Color": "mix(%s, vec3(1.0) - %s, clamp(%s, 0.0, 1.0))" % [col, col, c.inp("Fac", "float")]},
	})
	list.append({
		"type": "col.ramp", "category": "color", "title": "Color Ramp", "keywords": ["gradient", "colorramp", "stops", "map"],
		"props": [
			{"id": "stops", "type": "string", "label": "Stops (position:color, …)", "default": "0:#000000, 1:#ffffff"},
			{"id": "interp", "type": "select", "label": "Interpolation", "default": "linear", "options": [{"value": "linear", "label": "Linear"}, {"value": "ease", "label": "Ease"}, {"value": "constant", "label": "Constant"}]},
		],
		"ports": {"inputs": [inp.call("Fac", "Fac", 0.5)], "outputs": [co.call("Color", "Color")]},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			var stops := _parse_stops(c.prop("stops"), c)
			if stops.size() < 2:
				c.warn("ramp-stops")
				return {"Color": stops[0]["expr"] if not stops.is_empty() else "vec3(0.0)"}
			var t := c.tmp("fac")
			c.line("float %s = %s;" % [t, c.inp("Fac", "float")])
			var mode: Variant = c.prop("interp")
			var r: String = stops[0]["expr"]
			for i in range(1, stops.size()):
				var a: float = stops[i - 1]["pos"]
				var b: float = stops[i]["pos"]
				var k := "step(%s, %s)" % [BpGlsl.f(b), t] if mode == "constant" else "clamp((%s - %s) / %s, 0.0, 1.0)" % [t, BpGlsl.f(a), BpGlsl.f(maxf(b - a, 1e-5))]
				if mode == "ease":
					k = "smoothstep(0.0, 1.0, %s)" % k
				r = "mix(%s, %s, %s)" % [r, stops[i]["expr"], k]
			return {"Color": r},
	})

	# -------------------------------------------------------------------- Конвертеры
	list.append({
		"type": "cv.math", "category": "converter", "title": "Math", "keywords": ["add", "multiply", "sine", "power", "float"],
		"props": [{"id": "op", "type": "select", "label": "Operation", "default": "add", "options": _opts(MATH)}, {"id": "clamp", "type": "boolean", "label": "Clamp result", "default": false}],
		"ports": func(pr: Dictionary) -> Dictionary:
			var m: Array = MATH.get(_key(pr.get("op") if _truthy(pr.get("op")) else "add"), MATH["add"])
			var ins: Array = [inp.call("A", "A", 0.5)]
			if m[1] == 2:
				ins.append(inp.call("B", "B", 0.5))
			return {"inputs": ins, "outputs": [fo.call("Value", "Value")]},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			var m: Array = MATH.get(_key(c.prop("op")), MATH["add"])
			var a := c.inp("A", "float")
			var e: String = m[2].call(a, c.inp("B", "float") if m[1] == 2 else "0.0")
			e = _par(e)
			return {"Value": "clamp(%s, 0.0, 1.0)" % e if _truthy(c.prop("clamp")) else e},
	})
	list.append({
		"type": "cv.maprange", "category": "converter", "title": "Map Range", "keywords": ["remap", "scale", "normalize"],
		"props": [{"id": "clamp", "type": "boolean", "label": "Clamp", "default": true}],
		"ports": {
			"inputs": [inp.call("Value", "Value", 1), inp.call("FromMin", "From Min", 0), inp.call("FromMax", "From Max", 1), inp.call("ToMin", "To Min", 0), inp.call("ToMax", "To Max", 1)],
			"outputs": [fo.call("Result", "Result")],
		},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			c.use("maprange")
			var lo := c.inp("ToMin", "float")
			var hi := c.inp("ToMax", "float")
			var e := "bp_maprange(%s, %s, %s, %s, %s)" % [c.inp("Value", "float"), c.inp("FromMin", "float"), c.inp("FromMax", "float"), lo, hi]
			return {"Result": "clamp(%s, min(%s, %s), max(%s, %s))" % [e, lo, hi, lo, hi] if _truthy(c.prop("clamp")) else e},
	})
	list.append({
		"type": "cv.saturate", "category": "converter", "title": "Saturate", "keywords": ["clamp", "0-1", "limit"],
		"ports": {"inputs": [inp.call("Value", "Value", 0.5)], "outputs": [fo.call("Value", "Value")]},
		"glsl": func(c: BpGlslContext) -> Dictionary: return {"Value": "clamp(%s, 0.0, 1.0)" % c.inp("Value", "float")},
	})
	list.append({
		"type": "cv.smoothstep", "category": "converter", "title": "Smoothstep", "keywords": ["edge", "threshold", "step", "hermite"],
		"ports": {"inputs": [inp.call("Value", "Value", 0.5), inp.call("Min", "Min", 0), inp.call("Max", "Max", 1)], "outputs": [fo.call("Result", "Result")]},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			var lo := c.inp("Min", "float")
			var hi := c.inp("Max", "float")
			var v := c.inp("Value", "float")
			return {"Result": "(%s > %s ? smoothstep(%s, %s, %s) : step(%s, %s))" % [hi, lo, lo, hi, v, lo, v]},
	})
	list.append({
		"type": "cv.switch", "category": "converter", "title": "Switch", "keywords": ["static switch", "keyword", "toggle", "if"],
		"description": "Compile-time switch: only the chosen input is used.",
		"props": [{"id": "on", "type": "boolean", "label": "Enabled", "default": false}],
		"ports": {"inputs": [inp.call("In0", "In 0", 0), inp.call("In1", "In 1", 1)], "outputs": [fo.call("Result", "Result")]},
		"glsl": func(c: BpGlslContext) -> Dictionary: return {"Result": c.inp("In1" if _truthy(c.prop("on")) else "In0", "float")},
	})
	list.append({
		"type": "cv.multiply", "category": "converter", "title": "Multiply (many)", "keywords": ["product", "times", "mul"],
		"props": [
			{"id": "dataType", "type": "select", "label": "Data type", "default": "float", "options": [{"value": "float", "label": "Float"}, {"value": "color", "label": "Color"}, {"value": "vector", "label": "Vector"}]},
			{"id": "count", "type": "number", "label": "Count", "default": 3},
		],
		"ports": func(pr: Dictionary) -> Dictionary:
			var t: String = _key(pr.get("dataType")) if _truthy(pr.get("dataType")) else "float"
			var n := _count(pr.get("count"))
			var d0: Variant = 1 if t == "float" else "#ffffff"
			var ins: Array = []
			for i in n:
				ins.append(inp.call(LETTERS[i], LETTERS[i], d0))
			var out: Dictionary = fo.call("Result", "Result") if t == "float" else (vo.call("Result", "Result") if t == "vector" else co.call("Result", "Result"))
			return {"inputs": ins, "outputs": [out]},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			var t := "float" if c.prop("dataType") == "float" or c.prop("dataType") == null else "vec3"
			var n := _count(c.prop("count"))
			var parts: Array = []
			for i in n:
				parts.append(c.inp(LETTERS[i], t))
			return {"Result": "(%s)" % " * ".join(parts)},
	})
	list.append({
		"type": "cv.custom", "category": "converter", "title": "Custom GLSL", "keywords": ["code", "script", "function", "snippet", "hlsl"],
		"description": "Your own GLSL. Pins are declared as \"name:float, name:vec3, name:color\"; the code is a function body that assigns every output. BP_UV, BP_POS, BP_NORMAL, uTime are available; Helpers = names from the built-in library (fbm, vnoise, voronoi, hash13, hash33, checker, fresnel, maprange).",
		"props": [
			{"id": "inputs", "type": "string", "label": "Inputs", "default": CUSTOM_DEFAULTS["inputs"]},
			{"id": "outputs", "type": "string", "label": "Outputs", "default": CUSTOM_DEFAULTS["outputs"]},
			{"id": "uses", "type": "string", "label": "Helpers", "default": "", "options": helper_names.map(func(n: String) -> Dictionary: return {"value": n})},
			{"id": "code", "type": "code", "label": "Code", "default": CUSTOM_DEFAULTS["code"]},
		],
		"ports": func(pr: Dictionary) -> Dictionary:
			var ins: Array = pins.call(pr["inputs"] if pr.get("inputs") != null else CUSTOM_DEFAULTS["inputs"], Callable())
			var outs: Array = pins.call(pr["outputs"] if pr.get("outputs") != null else CUSTOM_DEFAULTS["outputs"], Callable())
			return {
				"inputs": ins.map(func(q: Dictionary) -> Dictionary: return inp.call(q["id"], q["id"], 0 if q["kind"] == "float" else ("#ffffff" if q["kind"] == "color" else "0,0,0"))),
				"outputs": outs.map(func(q: Dictionary) -> Dictionary: return {"id": q["id"], "type": q["pinType"], "label": q["id"]}),
			},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			var report := func(code: String, params: Dictionary) -> void: c.warn(code, params)
			var ins: Array = pins.call(c.prop("inputs"), report)
			var outs: Array = pins.call(c.prop("outputs"), report)
			for n in BpGlsl.js_string(c.prop("uses") if _truthy(c.prop("uses")) else "").split(","):
				if n.strip_edges() != "":
					c.use(n.strip_edges())
			var code := "" if c.prop("code") == null else BpGlsl.js_string(c.prop("code"))
			var vars: Array = outs.map(func(q: Dictionary) -> String: return c.tmp(q["id"]))
			for i in outs.size():
				c.line("%s %s = %s;" % [outs[i]["gl"], vars[i], "vec3(0.0)" if outs[i]["gl"] == "vec3" else "0.0"])
			if c.target == "godot":
				# код - блоком прямо в стадии: так ему доступны BP_UV, BP_POS и другие встроенные Godot
				c.line("{")
				for q in ins:
					c.line("  %s %s = %s;" % [q["gl"], q["id"], c.inp(q["id"], q["gl"])])
				for q in outs:
					c.line("  %s %s = %s;" % [q["gl"], q["id"], "vec3(0.0)" if q["gl"] == "vec3" else "0.0"])
				for l in code.split("\n"):
					c.line("  " + l)
				for i in outs.size():
					c.line("  %s = %s;" % [vars[i], outs[i]["id"]])
				c.line("}")
			else:
				var fn_name := "bp_custom_" + BpGlsl.ident(c.node["id"])
				var params: Array = ins.map(func(q: Dictionary) -> String: return "%s %s" % [q["gl"], q["id"]]) \
					+ outs.map(func(q: Dictionary) -> String: return "out %s %s" % [q["gl"], q["id"]])
				var body: Array = Array(code.split("\n")).map(func(l: String) -> String: return "  " + l)
				var title: String = c.node["title"] if c.node.get("title", "") != "" else "Custom GLSL"
				c.fn(fn_name, "// %s · %s\nvoid %s(%s) {\n%s\n}" % [c.node["id"], title, fn_name, ", ".join(params), "\n".join(body)])
				var args: Array = ins.map(func(q: Dictionary) -> String: return c.inp(q["id"], q["gl"])) + vars
				c.line("%s(%s);" % [fn_name, ", ".join(args)])
			var out := {}
			for i in outs.size():
				out[outs[i]["id"]] = vars[i]
			return out,
	})
	list.append({
		"type": "cv.vmath", "category": "converter", "title": "Vector Math", "keywords": ["dot", "cross", "normalize", "length", "scale"],
		"props": [{"id": "op", "type": "select", "label": "Operation", "default": "add", "options": _opts(VMATH)}],
		"ports": func(pr: Dictionary) -> Dictionary:
			var op := _key(pr.get("op") if _truthy(pr.get("op")) else "add")
			var m: Array = VMATH.get(op, VMATH["add"])
			var ins: Array = [inp.call("A", "A", "0,0,0")]
			if m[1] == 2:
				ins.append(inp.call("B", "Scale", 1) if op == "scale" else inp.call("B", "B", "0,0,0"))
			return {"inputs": ins, "outputs": [vo.call("Vector", "Vector"), fo.call("Value", "Value")]},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			var op := _key(c.prop("op"))
			var m: Array = VMATH.get(op, VMATH["add"])
			var a := c.inp("A", "vec3")
			var b := c.inp("B", "float" if op == "scale" else "vec3") if m[1] == 2 else "vec3(0.0)"
			var e := _par(m[3].call(a, b))
			return {"Value": e, "Vector": "vec3" + e} if m[2] == "f" else {"Vector": e, "Value": "0.0"},
	})
	list.append({
		"type": "cv.sepxyz", "category": "converter", "title": "Separate XYZ", "keywords": ["split", "components"],
		"ports": {"inputs": [inp.call("Vector", "Vector", "0,0,0")], "outputs": [fo.call("X", "X"), fo.call("Y", "Y"), fo.call("Z", "Z")]},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			var v := c.tmp("sep")
			c.line("vec3 %s = %s;" % [v, c.inp("Vector", "vec3")])
			return {"X": v + ".x", "Y": v + ".y", "Z": v + ".z"},
	})
	list.append({
		"type": "cv.combxyz", "category": "converter", "title": "Combine XYZ", "keywords": ["merge", "vec3", "make vector"],
		"ports": {"inputs": [inp.call("X", "X", 0), inp.call("Y", "Y", 0), inp.call("Z", "Z", 0)], "outputs": [vo.call("Vector", "Vector")]},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			return {"Vector": "vec3(%s, %s, %s)" % [c.inp("X", "float"), c.inp("Y", "float"), c.inp("Z", "float")]},
	})

	# ------------------------------------------------------------------------ Вектор
	list.append({
		"type": "vec.mapping", "category": "vector", "title": "Mapping", "keywords": ["transform", "offset", "tile", "scale"],
		"ports": {"inputs": [inp.call("Vector", "Vector", "uv"), inp.call("Location", "Location", "0,0,0"), inp.call("Scale", "Scale", "1,1,1")], "outputs": [vo.call("Vector", "Vector")]},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			var v := c.inp("Vector", "vec3")
			var s := c.inp("Scale", "vec3")
			return {"Vector": "%s * %s + %s" % [v, s, c.inp("Location", "vec3")]},
	})
	list.append({
		"type": "vec.normalmap", "category": "vector", "title": "Normal Map", "keywords": ["bump", "relief", "tangent"],
		"description": "Tangent-space normal map → normal for the output. Fragment stage only; read the image as Non-colour.",
		"ports": {"inputs": [inp.call("Strength", "Strength", 1), inp.call("Color", "Color", "0.5, 0.5, 1")], "outputs": [vo.call("Normal", "Normal")]},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			if c.stage != "fragment":
				c.warn("normalmap-vertex")
				return {"Normal": "normalize(BP_NORMAL)"}
			c.use("normalmap")
			var col := c.inp("Color", "vec3")
			return {"Normal": "bp_normalmap(%s, %s, normalize(BP_NORMAL), BP_POS, BP_UV)" % [col, c.inp("Strength", "float")]},
	})
	list.append({
		"type": "vec.bump", "category": "vector", "title": "Bump", "keywords": ["height", "relief", "displace", "normal"],
		"description": "Height → normal from screen-space derivatives. Fragment stage only.",
		"ports": {"inputs": [inp.call("Strength", "Strength", 0.2), inp.call("Height", "Height", 0)], "outputs": [vo.call("Normal", "Normal")]},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			if c.stage != "fragment":
				c.warn("bump-vertex")
				return {"Normal": "normalize(BP_NORMAL)"}
			c.use("bump")
			var h := c.inp("Height", "float")
			return {"Normal": "bp_bump(%s, %s, normalize(BP_NORMAL), BP_POS)" % [h, c.inp("Strength", "float")]},
	})
	list.append({
		"type": "col.tonemap", "category": "color", "title": "Tone Map", "keywords": ["hdr", "exposure", "reinhard", "aces", "compress"],
		"description": "Compresses bright colours. Soft: c / (1 + c · Strength); Reinhard: c / (1 + c); ACES: filmic curve.",
		"props": [{"id": "curve", "type": "select", "label": "Curve", "default": "soft", "options": [{"value": "soft", "label": "Soft"}, {"value": "reinhard", "label": "Reinhard"}, {"value": "aces", "label": "ACES"}]}],
		"ports": {"inputs": [inp.call("Color", "Color", "#ffffff"), inp.call("Strength", "Strength", 0.12)], "outputs": [co.call("Color", "Color")]},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			var v := c.tmp("tm")
			c.line("vec3 %s = max(%s, vec3(0.0));" % [v, c.inp("Color", "vec3")])
			var curve: Variant = c.prop("curve")
			if curve == "reinhard":
				return {"Color": "(%s / (1.0 + %s))" % [v, v]}
			if curve == "aces":
				return {"Color": "clamp((%s * (2.51 * %s + 0.03)) / (%s * (2.43 * %s + 0.59) + 0.14), 0.0, 1.0)" % [v, v, v, v]}
			return {"Color": "(%s / (1.0 + %s * %s))" % [v, v, c.inp("Strength", "float")]},
	})
	list.append({
		"type": BpGlsl.PER_VERTEX, "category": "converter", "title": "Per Vertex", "keywords": ["vertex", "gouraud", "varying", "interpolate", "interpolator", "psx", "ps1"],
		"description": "Computes its input once per vertex and interpolates it across each triangle (a varying): Gouraud lighting, per-vertex fog, cheaper maths. In the vertex stage it passes the value through.",
		"props": [{"id": "dataType", "type": "select", "label": "Data type", "default": "vector", "options": [{"value": "float", "label": "Float"}, {"value": "vector", "label": "Vector"}]}],
		"ports": func(pr: Dictionary) -> Dictionary:
			var is_f: bool = pr.get("dataType") == "float"
			return {"inputs": [inp.call("Value", "Value", 0 if is_f else "0,0,0")], "outputs": [fo.call("Value", "Value") if is_f else vo.call("Value", "Value")]},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			var t := "float" if c.prop("dataType") == "float" else "vec3"
			return {"Value": BpGlsl.varying_name(c.node["id"]) if c.stage == "fragment" else c.inp("Value", t)},
	})
	list.append({
		"type": "in.camera", "category": "input", "title": "Camera Data", "keywords": ["distance", "depth", "view", "eye", "fog", "camera"],
		"description": "Distance from the camera to the point (view space), and the direction from the point towards the camera.",
		"ports": {"inputs": [], "outputs": [fo.call("Distance", "Distance"), vo.call("View", "View Vector")]},
		"glsl": func(_c: BpGlslContext) -> Dictionary: return {"Distance": "length(BP_VIEWDIR)", "View": "normalize(BP_VIEWDIR)"},
	})
	list.append({
		"type": "col.fog", "category": "color", "title": "Distance Fog", "keywords": ["fog", "mist", "depth", "psx", "ps1", "linear fog"],
		"description": "Linear fog: full colour before Start, full fog colour after End. Distance defaults to the camera distance.",
		"ports": {
			"inputs": [inp.call("Color", "Color", "#ffffff"), inp.call("FogColor", "Fog Color", "#808080"), inp.call("Start", "Start", 2), inp.call("End", "End", 6), inp.call("Distance", "Distance", 0)],
			"outputs": [co.call("Color", "Color"), fo.call("Fog", "Fog")],
		},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			var d := c.inp("Distance", "float") if c.linked("Distance") else "length(BP_VIEWDIR)"
			var s := c.tmp("start")
			var e := c.tmp("end")
			var k := c.tmp("fog")
			c.line("float %s = %s;" % [s, c.inp("Start", "float")])
			c.line("float %s = %s;" % [e, c.inp("End", "float")])
			c.line("float %s = 1.0 - clamp((%s - %s) / max(%s - %s, 0.0001), 0.0, 1.0);" % [k, e, d, e, s])
			var col := c.inp("Color", "vec3")
			return {"Color": "mix(%s, %s, %s)" % [col, c.inp("FogColor", "vec3"), k], "Fog": k},
	})
	list.append({
		"type": "col.light", "category": "color", "title": "Simple Light", "keywords": ["lambert", "diffuse", "lighting", "shade", "gouraud", "vertex lit"],
		"description": "Lambert lighting from one directional light (direction in view space) plus ambient. Put it through a Per Vertex node for PS1-style Gouraud shading; turn the preview Light off when the graph lights itself.",
		"ports": {
			"inputs": [inp.call("Direction", "Direction", "0.5, 0.8, 0.6"), inp.call("LightColor", "Light Color", "#ffffff"), inp.call("Ambient", "Ambient", "0.3, 0.3, 0.35")],
			"outputs": [co.call("Color", "Color"), fo.call("Diffuse", "Diffuse")],
		},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			var k := c.tmp("ndotl")
			c.line("float %s = max(dot(normalize(BP_NORMALV), normalize(%s)), 0.0);" % [k, c.inp("Direction", "vec3")])
			var amb := c.inp("Ambient", "vec3")
			return {"Color": "(%s + %s * %s)" % [amb, c.inp("LightColor", "vec3"), k], "Diffuse": k},
	})
	list.append({
		"type": "col.posterize", "category": "color", "title": "Posterize", "keywords": ["quantize", "color depth", "bits", "banding", "psx", "ps1", "retro", "precision"],
		"description": "Rounds each channel down to a number of levels (colour precision), like a 15-bit console framebuffer at 32. Display: in sRGB, as the screen shows it (no coloured specks in the darks); Linear: on the raw values.",
		"props": [{"id": "space", "type": "select", "label": "Space", "default": "display", "options": [{"value": "display", "label": "Display (sRGB)"}, {"value": "linear", "label": "Linear"}]}],
		"ports": {"inputs": [inp.call("Color", "Color", "#ffffff"), inp.call("Levels", "Levels", 32)], "outputs": [co.call("Color", "Color")]},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			var n := c.tmp("levels")
			c.line("float %s = max(%s, 1.0);" % [n, c.inp("Levels", "float")])
			if c.prop("space") == "linear":
				return {"Color": "(floor(%s * %s) / %s)" % [c.inp("Color", "vec3"), n, n]}
			return {"Color": "pow(floor(pow(max(%s, vec3(0.0)), vec3(1.0 / 2.2)) * %s) / %s, vec3(2.2))" % [c.inp("Color", "vec3"), n, n]},
	})

	# ------------------------------------------------------------------------ Эффекты
	list.append({
		"type": "vec.cameraray", "category": "vector", "title": "Camera Ray", "keywords": ["ray", "raytrace", "raymarch", "perspective", "view", "camera"],
		"description": "A pinhole camera looking at the unit cube (0..1) from z = -Focal Length: one ray per UV. Vanish X / Y move the vanishing point.",
		"ports": {
			"inputs": [inp.call("Vector", "Vector", "uv"), inp.call("Focal", "Focal Length", 2), inp.call("VanishX", "Vanish X", 0.5), inp.call("VanishY", "Vanish Y", 0.5)],
			"outputs": [vo.call("Origin", "Origin"), vo.call("Direction", "Direction")],
		},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			var v := c.tmp("vp")
			var fl := c.tmp("focal")
			var vx := c.inp("VanishX", "float")
			c.line("vec2 %s = vec2(%s, %s);" % [v, vx, c.inp("VanishY", "float")])
			c.line("float %s = %s;" % [fl, c.inp("Focal", "float")])
			return {"Origin": "vec3(%s, -%s)" % [v, fl], "Direction": "normalize(vec3(%s.xy - %s, %s))" % [c.inp("Vector", "vec3"), v, fl]},
	})
	list.append({
		"type": "vec.lightdir", "category": "vector", "title": "Light Direction", "keywords": ["sun", "light", "azimuth", "elevation", "direction"],
		"description": "Unit direction towards the light from Azimuth (x) and Elevation (y), -1..1; the light is in front (z < 0).",
		"ports": {"inputs": [inp.call("Azimuth", "Azimuth", -0.35), inp.call("Elevation", "Elevation", 0.55)], "outputs": [vo.call("Direction", "Direction")]},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			var a := c.tmp("az")
			var e := c.tmp("el")
			c.line("float %s = %s;" % [a, c.inp("Azimuth", "float")])
			c.line("float %s = %s;" % [e, c.inp("Elevation", "float")])
			return {"Direction": "normalize(vec3(%s, %s, -sqrt(max(0.1, 1.0 - %s * %s - %s * %s))))" % [a, e, a, a, e, e]},
	})
	list.append({
		"type": "fx.tendrils", "category": "effect", "title": "Tendril Room", "keywords": ["tendril", "raytrace", "room", "chamber", "beads", "organic", "growing"],
		"description": "Ray-traced room (the unit cube) with organic tendrils that grow from the floor, wriggle and retract; soft shadows on every wall and an optional mirror bounce. Feed it a Camera Ray and a Light Direction.",
		"props": [
			{"id": "count", "type": "number", "label": "Tendrils", "default": 6},
			{"id": "baseRadius", "type": "number", "label": "Base Radius", "default": 0.04},
			{"id": "tipRadius", "type": "number", "label": "Tip Radius", "default": 0.012},
			{"id": "flowAmp", "type": "number", "label": "Flow Amplitude", "default": 0.18},
			{"id": "flowFreq", "type": "number", "label": "Flow Frequency", "default": 3},
			{"id": "flowSpeed", "type": "number", "label": "Flow Speed", "default": 1},
			{"id": "growthSpeed", "type": "number", "label": "Growth Speed", "default": 0.08},
			{"id": "grow", "type": "number", "label": "Grow Fraction", "default": 0.4},
			{"id": "hold", "type": "number", "label": "Hold Fraction", "default": 0.15},
			{"id": "retract", "type": "number", "label": "Retract Fraction", "default": 0.3},
			{"id": "ambient", "type": "number", "label": "Wall Ambient", "default": 0.38},
			{"id": "bright", "type": "number", "label": "Wall Brightness", "default": 0.95},
			{"id": "reflection", "type": "number", "label": "Wall Reflection", "default": 0},
			{"id": "ao", "type": "number", "label": "Corner AO", "default": 0.45},
			{"id": "specular", "type": "number", "label": "Specular", "default": 0.4},
			{"id": "glow", "type": "number", "label": "Glow", "default": 0.25},
			{"id": "shadow", "type": "number", "label": "Shadow Strength", "default": 0.75},
			{"id": "softness", "type": "number", "label": "Shadow Softness", "default": 0.6},
			{"id": "shadowRadius", "type": "number", "label": "Shadow Radius", "default": 1.1},
		],
		"ports": {
			"inputs": [
				inp.call("Origin", "Origin", "0.5,0.5,-2"), inp.call("Direction", "Direction", "0,0,1"), inp.call("Light", "Light", "-0.35,0.55,-0.76"),
				inp.call("Time", "Time", 0), inp.call("WallColor", "Wall Color", "#cecfd6"), inp.call("ShadowColor", "Shadow Color", "#1a1a1f"),
				inp.call("ColorA", "Color A", "#a6f2bf"), inp.call("ColorB", "Color B", "#f28cd9"),
			],
			"outputs": [co.call("Color", "Color")],
		},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			c.use("tendrils")
			var n := func(id: String, lo: float, hi: float, d: float) -> String: return BpGlsl.f(_clamped(c, id, lo, hi, d))
			var count := BpGlsl.f(BpGlsl.js_round(BpGlsl.num(n.call("count", 1, 16, 6))))
			var geo := "vec4(%s, %s, %s, 0.0)" % [count, n.call("baseRadius", 0.001, 0.5, 0.04), n.call("tipRadius", 0.001, 0.5, 0.012)]
			var flow := "vec4(%s, %s, %s, %s)" % [n.call("flowAmp", 0, 1, 0.18), n.call("flowFreq", 0, 50, 3), n.call("flowSpeed", 0, 20, 1), n.call("growthSpeed", 0, 5, 0.08)]
			var ph := "vec3(%s, %s, %s)" % [n.call("grow", 0.01, 1, 0.4), n.call("hold", 0, 1, 0.15), n.call("retract", 0.01, 1, 0.3)]
			var wall := "vec4(%s, %s, %s, %s)" % [n.call("ambient", 0, 2, 0.38), n.call("bright", 0, 4, 0.95), n.call("reflection", 0, 1, 0), n.call("ao", 0, 1, 0.45)]
			var tsh := "vec2(%s, %s)" % [n.call("specular", 0, 4, 0.4), n.call("glow", 0, 4, 0.25)]
			var shp := "vec3(%s, %s, %s)" % [n.call("shadow", 0, 1, 0.75), n.call("softness", 0, 5, 0.6), n.call("shadowRadius", 0.05, 5, 1.1)]
			var col := c.tmp("room")
			var args := [c.inp("Origin", "vec3")]
			args.append("normalize(%s)" % c.inp("Direction", "vec3"))
			args.append("normalize(%s)" % c.inp("Light", "vec3"))
			args.append(c.inp("Time", "float"))
			args.append_array([geo, flow, ph, wall, tsh, shp])
			for pin in ["WallColor", "ShadowColor", "ColorA", "ColorB"]:
				args.append(c.inp(pin, "vec3"))
			c.line("vec3 %s = bp_tendril_room(%s);" % [col, ", ".join(args)])
			return {"Color": col},
	})
	list.append({
		"type": "fx.rain", "category": "effect", "title": "Rain Drops", "keywords": ["rain", "water", "drops", "glass", "window", "refraction", "umbrella", "wet"],
		"description": "Procedural rain on glass: sliding drops that leave trails and small droplets that come and go. Add Offset to the UV of a sharp image for the refraction, mix it over a blurred one by Mask. Flow \"Outward\" runs the drops outward from the centre (an umbrella).",
		"props": [
			{"id": "flow", "type": "select", "label": "Flow", "default": "down", "options": [{"value": "down", "label": "Down"}, {"value": "radial", "label": "Outward"}]},
			{"id": "aspect", "type": "number", "label": "Aspect", "default": 1},
		],
		"ports": {
			"inputs": [inp.call("Vector", "Vector", "uv"), inp.call("Time", "Time", 0), inp.call("Amount", "Amount", 1), inp.call("Size", "Size", 1), inp.call("Refraction", "Refraction", 0.05)],
			"outputs": [vo.call("Offset", "Offset"), fo.call("Mask", "Mask"), fo.call("Trail", "Trail")],
		},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			c.use("rain")
			var r := c.tmp("rain")
			var aspect := BpGlsl.num(c.prop("aspect"))
			var args := ["%s.xy" % c.inp("Vector", "vec3"), c.inp("Time", "float"), "clamp(%s, 0.0, 1.0)" % c.inp("Amount", "float"), c.inp("Size", "float"),
				BpGlsl.f(aspect if is_finite(aspect) and aspect > 0 else 1), "1.0" if c.prop("flow") == "radial" else "0.0"]
			c.line("vec4 %s = bp_rain(%s);" % [r, ", ".join(args)])
			return {"Offset": "vec3(%s.xy * %s, 0.0)" % [r, c.inp("Refraction", "float")], "Mask": r + ".z", "Trail": r + ".w"},
	})
	list.append({
		"type": "fx.flame", "category": "effect", "title": "Flame", "keywords": ["fire", "campfire", "bonfire", "flame", "burn", "heat", "torch"],
		"description": "Campfire flame: rising turbulence cut into a teardrop. Intensity 1 = tall, bright fire; lower = a wide bed of short, broken tongues (catching or dying). Heat → a colour ramp (black → red → orange → yellow-white), Glow = halo, Flicker = light level for the surroundings.",
		"ports": {
			"inputs": [
				inp.call("Vector", "Vector", "uv"), inp.call("Origin", "Origin", "0.5, 0.3, 0"), inp.call("Time", "Time", 0), inp.call("Intensity", "Intensity", 1),
				inp.call("Height", "Height", 0.5), inp.call("Width", "Width", 0.12), inp.call("Turbulence", "Turbulence", 1), inp.call("Speed", "Speed", 1),
			],
			"outputs": [fo.call("Heat", "Heat"), fo.call("Glow", "Glow"), fo.call("Flicker", "Flicker")],
		},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			c.use("flame")
			var r := c.tmp("flame")
			var args := ["%s.xy" % c.inp("Vector", "vec3"), "%s.xy" % c.inp("Origin", "vec3")]
			for pin in ["Time", "Intensity", "Height", "Width", "Turbulence", "Speed"]:
				args.append(c.inp(pin, "float"))
			c.line("vec4 %s = bp_flame(%s);" % [r, ", ".join(args)])
			return {"Heat": r + ".x", "Glow": r + ".y", "Flicker": r + ".z"},
	})
	list.append({
		"type": "fx.sparks", "category": "effect", "title": "Sparks", "keywords": ["sparks", "embers", "particles", "fire", "campfire", "cinders"],
		"description": "Embers rising from Origin in a widening cone (Spread), streaked by motion and blinking out on the way up (Height).",
		"ports": {
			"inputs": [
				inp.call("Vector", "Vector", "uv"), inp.call("Origin", "Origin", "0.5, 0.35, 0"), inp.call("Time", "Time", 0), inp.call("Amount", "Amount", 1),
				inp.call("Speed", "Speed", 0.35), inp.call("Spread", "Spread", 0.12), inp.call("Height", "Height", 0.6),
			],
			"outputs": [fo.call("Sparks", "Sparks")],
		},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			c.use("sparks")
			var args := ["%s.xy" % c.inp("Vector", "vec3"), "%s.xy" % c.inp("Origin", "vec3")]
			for pin in ["Time", "Amount", "Speed", "Spread", "Height"]:
				args.append(c.inp(pin, "float"))
			return {"Sparks": "bp_sparks(%s)" % ", ".join(args)},
	})
	list.append({
		"type": "fx.smoke", "category": "effect", "title": "Smoke", "keywords": ["smoke", "haze", "plume", "mist", "fire", "campfire"],
		"description": "A plume of smoke from Origin that widens and leans sideways (Drift) as it rises. Density 0..1 to mix a smoke colour over the scene.",
		"ports": {
			"inputs": [
				inp.call("Vector", "Vector", "uv"), inp.call("Origin", "Origin", "0.5, 0.4, 0"), inp.call("Time", "Time", 0), inp.call("Density", "Density", 0.5),
				inp.call("Drift", "Drift", 0.4), inp.call("Height", "Height", 0.7), inp.call("Width", "Width", 0.12),
			],
			"outputs": [fo.call("Density", "Density")],
		},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			c.use("smoke")
			var args := ["%s.xy" % c.inp("Vector", "vec3"), "%s.xy" % c.inp("Origin", "vec3")]
			for pin in ["Time", "Density", "Drift", "Height", "Width"]:
				args.append(c.inp(pin, "float"))
			return {"Density": "bp_smoke(%s)" % ", ".join(args)},
	})
	list.append({
		"type": "fx.campground", "category": "effect", "title": "Campfire Ground", "keywords": ["ground", "logs", "embers", "coals", "firewood", "campfire", "firelight"],
		"description": "The ground around a fire, seen from the side: the pool of firelight on gritty soil below Horizon, logs leaning into the fire, and glowing embers among them (brighter as the flames die down).",
		"props": [{"id": "logs", "type": "number", "label": "Logs", "default": 7}],
		"ports": {
			"inputs": [
				inp.call("Vector", "Vector", "uv"), inp.call("Origin", "Origin", "0.5, 0.3, 0"), inp.call("Time", "Time", 0), inp.call("Intensity", "Intensity", 1),
				inp.call("Horizon", "Horizon", 0.45), inp.call("Radius", "Radius", 0.45),
			],
			"outputs": [fo.call("Light", "Light"), fo.call("Embers", "Embers"), fo.call("Logs", "Logs"), fo.call("Ground", "Ground")],
		},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			c.use("campground")
			var n := BpGlsl.js_round(BpGlsl.num(c.prop("logs")))
			var r := c.tmp("ground")
			var args := ["%s.xy" % c.inp("Vector", "vec3"), "%s.xy" % c.inp("Origin", "vec3")]
			for pin in ["Time", "Intensity", "Horizon", "Radius"]:
				args.append(c.inp(pin, "float"))
			args.append(BpGlsl.f(clampf(n, 0, 12) if is_finite(n) else 7))
			c.line("vec4 %s = bp_campground(%s);" % [r, ", ".join(args)])
			return {"Light": r + ".x", "Embers": r + ".y", "Logs": r + ".z", "Ground": r + ".w"},
	})
	list.append({
		"type": "fx.umbrella", "category": "effect", "title": "Umbrella Ribs", "keywords": ["umbrella", "ribs", "dome", "canopy", "fabric"],
		"description": "Shades a colour as the inside of an umbrella seen from below: ribs, sagging fabric panels, the hub and a dome vignette.",
		"props": [{"id": "ribs", "type": "number", "label": "Ribs", "default": 8}, {"id": "aspect", "type": "number", "label": "Aspect", "default": 1}],
		"ports": {"inputs": [inp.call("Color", "Color", "#808080"), inp.call("Vector", "Vector", "uv")], "outputs": [co.call("Color", "Color")]},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			c.use("umbrella")
			var ribs := BpGlsl.js_round(BpGlsl.num(c.prop("ribs")))
			var aspect := BpGlsl.num(c.prop("aspect"))
			var col := c.inp("Color", "vec3")
			var vec := c.inp("Vector", "vec3")
			return {"Color": "bp_umbrella(%s, %s.xy, %s, %s)" % [col, vec, BpGlsl.f(clampf(ribs, 3, 32) if is_finite(ribs) else 8), BpGlsl.f(aspect if is_finite(aspect) and aspect > 0 else 1)]},
	})
	list.append({
		"type": "fx.border", "category": "effect", "title": "Frame Border", "keywords": ["hairline", "outline", "edge", "frame", "projection"],
		"description": "Draws a thin line along the edges of the UV square (e.g. the outline of a projection surface).",
		"ports": {
			"inputs": [inp.call("Color", "Color", "#000000"), inp.call("Vector", "Vector", "uv"), inp.call("Width", "Width", 0.02), inp.call("LineColor", "Line Color", "#ffffff"), inp.call("Brightness", "Brightness", 1)],
			"outputs": [co.call("Color", "Color")],
		},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			var uv := c.tmp("uv")
			var w := c.tmp("w")
			var e := c.tmp("edge")
			c.line("vec2 %s = %s.xy;" % [uv, c.inp("Vector", "vec3")])
			c.line("float %s = %s;" % [w, c.inp("Width", "float")])
			c.line("float %s = %s > 0.0 ? 1.0 - smoothstep(%s * 0.6, %s, min(min(%s.x, 1.0 - %s.x), min(%s.y, 1.0 - %s.y))) : 0.0;" % [e, w, w, w, uv, uv, uv, uv])
			var col := c.inp("Color", "vec3")
			var lc := c.inp("LineColor", "vec3")
			return {"Color": "mix(%s, %s * %s, %s)" % [col, lc, c.inp("Brightness", "float"), e]},
	})

	if graph != null:
		for d in list:
			d["graph"] = graph
	return list


## Число входов «Умножить (много)»: 2..8, по умолчанию 3.
static func _count(v: Variant) -> int:
	var x := BpGlsl.num(v)
	if not is_finite(x) or x == 0:
		x = 3
	return int(clampf(BpGlsl.js_round(x), 2, 8))
