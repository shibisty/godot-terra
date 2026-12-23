@tool
class_name BpShader
extends RefCounted
## Семейство графов «шейдер»: узлы в духе редактора шейдеров Blender, соединённые в «Вывод материала»,
## компилируются в шейдер Godot (`shader_type spatial`, без освещения).
##
##     var registry := BpShader.registry()
##     var result := BpShader.compile(blueprint, registry)
##     var shader := Shader.new()
##     shader.code = result["code"]
##
## Порт packages/shader из blueprintsjs (MIT): те же узлы, тот же код узлов и те же проблемы. Код узлов и
## библиотеки GLSL не меняется: стадии Godot получают имена веба через `#define` (BP_UV, BP_POS, BP_NORMAL,
## BP_NORMALV, BP_VIEWDIR, BP_UVWT, BP_VCOLOR, uTime). В графе V направлена вверх, как в вебе.

const TYPE := "shader"
const OUTPUT := "out.material"

## Тип пина -> тип GLSL. Входы - `any`: их тип даёт провод или литерал.
const GL_TYPE := {"float": "float", "vec3": "vec3", "color": "vec3"}

## Английские тексты проблем по коду (у предупреждений узлов - по коду предупреждения).
const DIAGNOSTIC_TEXTS := {
	"no-output": "Add a Material Output node",
	"many-outputs": "More than one Material Output: the first one is used",
	"cycle": "The graph has a loop: the wire is ignored",
	"bad-literal": "Cannot read \"%s\" on input \"%s\"",
	"unknown-helper": "Unknown GLSL helper \"%s\"",
	"unknown-node": "Unknown node type \"%s\"",
	"no-glsl": "Node \"%s\" has no GLSL",
	"compile-error": "%s: %s",
	"node-warning": "Node warning",
	"bad-pin": "Cannot use \"%s\": write name:float, name:vec3 or name:color (unique, not a GLSL keyword)",
	"bad-stop": "Cannot read the stop \"%s\"",
	"bad-color": "Cannot read the colour \"%s\"",
	"ramp-stops": "A ramp needs at least two stops, e.g. \"0:#000, 1:#fff\"",
	"normalmap-vertex": "Normal Map works only in the fragment stage",
	"bump-vertex": "Bump works only in the fragment stage",
}

## Какие параметры заполняют `%s` текста, по порядку.
const DIAGNOSTIC_PARAMS := {
	"bad-literal": ["value", "pin"], "unknown-helper": ["name"], "unknown-node": ["type"], "no-glsl": ["title"],
	"compile-error": ["title", "error"], "bad-pin": ["pin"], "bad-stop": ["stop"], "bad-color": ["color"],
}

## Настройки просмотра по умолчанию (хранятся в графе, поле `preview`).
const PREVIEW_DEFAULTS := {"mesh": "sphere", "lit": true, "srgb": true, "spin": true, "lowres": false}

static var _nodes: Array = []
static var _types := {}


# ---------------------------------------------------------------------------------- узлы

## Все узлы семейства: общие (`BpGlslNodes`) + «Всплеск воды» среди эффектов + «Вывод материала».
static func nodes() -> Array:
	if not _nodes.is_empty():
		return _nodes
	var shared := BpGlslNodes.create({"number": "float", "graph": TYPE, "helpers": BpShaderLib.all()})
	var at := 0
	for i in shared.size():
		if shared[i]["type"] == "fx.umbrella":
			at = i
	var inp := BpGlslNodes.value_input
	var splash := {
		"type": "fx.splash", "category": "effect", "title": "Water Splash", "graph": TYPE,
		"keywords": ["water", "drop", "splash", "crown", "droplet", "ripple", "liquid", "raymarch"],
		"description": "A water drop falling onto a wet surface and splashing into a crown with spikes, throwing droplets and leaving rings, ray-marched. Feed it a Camera Ray and a Light Direction; Center is the impact point (the surface is at its y). Repeats every Cycle seconds.",
		"props": [
			{"id": "cycle", "type": "number", "label": "Cycle (s)", "default": 2.6},
			{"id": "size", "type": "number", "label": "Size", "default": 0.25},
			{"id": "crown", "type": "number", "label": "Crown Height", "default": 1.3},
			{"id": "spikes", "type": "number", "label": "Spikes", "default": 16},
			{"id": "droplets", "type": "number", "label": "Droplets", "default": 22},
			{"id": "ripples", "type": "number", "label": "Ripples", "default": 1},
			{"id": "detail", "type": "number", "label": "Surface Detail", "default": 1},
		],
		"ports": {
			"inputs": [
				inp.call("Origin", "Origin", "0.5, 0.5, -2"), inp.call("Direction", "Direction", "0, 0, 1"), inp.call("Light", "Light", "0.5, 0.6, 0.6"),
				inp.call("Time", "Time", 0), inp.call("Center", "Center", "0.5, 0.25, 1.2"), inp.call("Tint", "Water Tint", "#e6eef5"),
				inp.call("GroundColor", "Ground Color", "#2a2f36"), inp.call("Sky", "Sky Color", "0.03, 0.04, 0.055"), inp.call("LightColor", "Light Color", "#d8e6ff"),
			],
			"outputs": [{"id": "Color", "type": "color", "label": "Color"}],
		},
		"glsl": func(c: BpGlslContext) -> Dictionary:
			c.use("splash")
			var n := func(id: String, lo: float, hi: float, d: float) -> float: return BpGlslNodes._clamped(c, id, lo, hi, d)
			var shp := "vec4(%s, %s, %s, %s)" % [BpGlsl.f(n.call("size", 0.02, 2, 0.25)), BpGlsl.f(n.call("crown", 0, 4, 1.3)),
				BpGlsl.f(BpGlsl.js_round(n.call("spikes", 3, 48, 16))), BpGlsl.f(BpGlsl.js_round(n.call("droplets", 0, 32, 22)))]
			var sim := "vec3(%s, %s, %s)" % [BpGlsl.f(n.call("cycle", 0.2, 60, 2.6)), BpGlsl.f(n.call("ripples", 0, 4, 1)), BpGlsl.f(n.call("detail", 0, 4, 1))]
			var col := c.tmp("splash")
			var args := [c.inp("Origin", "vec3"), "normalize(%s)" % c.inp("Direction", "vec3"), "normalize(%s)" % c.inp("Light", "vec3"), c.inp("Time", "float"),
				c.inp("Center", "vec3"), shp, sim]
			for pin in ["Tint", "GroundColor", "Sky", "LightColor"]:
				args.append(c.inp(pin, "vec3"))
			c.line("vec3 %s = bp_splash(%s);" % [col, ", ".join(args)])
			return {"Color": col},
	}
	var output := {
		"type": OUTPUT, "category": "output", "title": "Material Output", "graph": TYPE,
		"keywords": ["result", "surface", "final", "psx", "ps1", "affine", "snap"],
		"description": "The result. Vertex Snap X / Y round vertices to a clip-space grid (PS1: 160 × 120; 0 = off). Affine Mapping 1 interpolates UVs linearly in screen space, like the PS1 (textures swim and bend on large polygons).",
		"props": [
			{"id": "snapX", "type": "number", "label": "Vertex Snap X", "default": 0},
			{"id": "snapY", "type": "number", "label": "Vertex Snap Y", "default": 0},
			{"id": "affine", "type": "number", "label": "Affine Mapping", "default": 0},
		],
		"ports": {
			"inputs": [inp.call("Color", "Color", "#cccccc"), inp.call("Alpha", "Alpha", 1), inp.call("Offset", "Vertex Offset", "0,0,0"), inp.call("Normal", "Normal", "normal")],
			"outputs": [],
		},
		"glsl": func(_c: BpGlslContext) -> Dictionary: return {},
	}
	_nodes = shared.slice(0, at) + [splash] + shared.slice(at) + [output]
	for d in _nodes:
		_types[d["type"]] = true
	return _nodes


static func is_shader(bp: Dictionary) -> bool:
	return bp.get("type") == TYPE


## Плагин семейства: узлы, типы пинов (выходы `float`, `vec3`, `color`; входы `any` с текстовым литералом),
## категории с цветами, настройки просмотра в графе, проблемы компилятора для редактора (`diagnose`).
static func plugin() -> Dictionary:
	var cats: Array = BpGlslNodes.CATEGORIES.map(func(id: String) -> Dictionary: return {"id": id, "color": BpGlslNodes.CATEGORY_COLORS[id]})
	return {
		"name": "shader",
		"graphTypes": [{"type": TYPE, "title": "Shader", "description": "A shader compiled to the Godot shading language"}],
		"pinTypes": [
			{"id": "float", "color": BpGlslNodes.SOCKET_COLORS["float"], "single": "in"},
			{"id": "vec3", "color": BpGlslNodes.SOCKET_COLORS["vec3"], "single": "in"},
			{"id": "color", "color": BpGlslNodes.SOCKET_COLORS["color"], "single": "in"},
			{"id": "any", "color": BpGlslNodes.SOCKET_COLORS["any"], "single": "in", "literal": "string"},
		],
		"categories": cats,
		"nodes": nodes(),
		"normalize": func(bp: Dictionary, _raw: Dictionary) -> void:
			# графы, сохранённые до типов графов, - шейдеры, если состоят из узлов шейдера
			if not bp.has("type") and not bp["nodes"].is_empty() and bp["nodes"].all(func(n: Dictionary) -> bool: return _types.has(n["type"])):
				bp["type"] = TYPE
			if is_shader(bp):
				bp["preview"] = preview_of(bp),
		"diagnose": func(bp: Dictionary, registry: BpRegistry) -> Array:
			if not is_shader(bp):
				return []
			# `unknown-node` проверяет ядро
			return compile(bp, registry)["diagnostics"].filter(func(d: Dictionary) -> bool: return d["code"] != "unknown-node").map(to_core_diagnostic),
	}


## Реестр с плагином шейдера и своими определениями `extra` (тот же тип заменяет встроенный).
static func registry(extra: Array = []) -> BpRegistry:
	return BpRegistry.new(extra, [plugin()])


## Новый пустой граф-шейдер.
static func create(graph_name: String, registry: BpRegistry = null) -> Dictionary:
	return BpSchema.create_blueprint({"name": graph_name, "type": TYPE}, registry if registry != null else BpShader.registry())


## Настройки просмотра графа с умолчаниями.
static func preview_of(bp: Dictionary) -> Dictionary:
	var p := PREVIEW_DEFAULTS.duplicate()
	var own: Variant = bp.get("preview")
	if own is Dictionary:
		for k in own:
			if p.has(k) and typeof(own[k]) == typeof(p[k]):
				p[k] = own[k]
	if not (p["mesh"] in ["sphere", "cube", "plane"]):
		p["mesh"] = "sphere"
	return p


# ---------------------------------------------------------------------------- проблемы

## Код, по которому переводится текст проблемы: у предупреждений узлов - код предупреждения.
static func diagnostic_kind(d: Dictionary) -> String:
	return d["warning"] if d.get("code") == "node-warning" and d.get("warning") != null else d["code"]


## Значения `%s` проблемы по порядку.
static func diagnostic_args(d: Dictionary) -> Array:
	var params: Dictionary = d.get("params", {})
	return DIAGNOSTIC_PARAMS.get(diagnostic_kind(d), []).map(func(k: String) -> String: return BpGlsl.js_string(params.get(k, "")))


static func diagnostic_message(code: String, params: Dictionary = {}, warning: Variant = null) -> String:
	var d := {"code": code, "params": params, "warning": warning}
	var kind := diagnostic_kind(d)
	var s: String = DIAGNOSTIC_TEXTS.get(kind, code)
	for a in diagnostic_args(d):
		var i := s.find("%s")
		if i < 0:
			break
		s = s.substr(0, i) + a + s.substr(i + 2)
	return s


## Проблема компилятора так, как их показывает ядро (`diagnose`, список проблем редактора): код `shader.<вид>`,
## перевод - `diag.shader.<вид>`.
static func to_core_diagnostic(d: Dictionary) -> Dictionary:
	var out := {"severity": d["severity"], "code": "shader." + diagnostic_kind(d), "message": d["message"], "args": diagnostic_args(d)}
	if d.get("nodeId") != null:
		out["nodeId"] = d["nodeId"]
	return out


# ---------------------------------------------------------------------------- компилятор

## Граф -> шейдер Godot. options:
##   target: "godot" (по умолчанию) | "web" (код узлов как в вебе - для сравнения с blueprintsjs);
##   title: Callable(def, node) -> String - название узла в комментариях кода (по умолчанию английское);
##   srgb: bool - цвет графа линейный (по умолчанию); false - цвет «как на экране» (эффекты для плоскости);
##   preview_light: bool - простой свет просмотра, как «Свет» в вебе (только для просмотра).
## Результат: { code, parts, textures, diagnostics, hasErrors }. `textures[i]` - имя картинки для `uTex<i>`.
static func compile(bp: Dictionary, registry: BpRegistry, options: Dictionary = {}) -> Dictionary:
	var c := _Compiler.new(bp, registry, options)
	return c.run()


## Строка кода -> id узла по ближайшему комментарию `// id · Название` выше (или "").
static func node_at_line(code: String, line: int) -> String:
	var lines := code.split("\n")
	for i in range(mini(line, lines.size()) - 1, -1, -1):
		var t := lines[i].strip_edges()
		if t.begins_with("// ") and t.contains(" · "):
			return t.substr(3, t.find(" · ") - 3)
	return ""


class _Compiler:
	var bp: Dictionary
	var registry: BpRegistry
	var options: Dictionary
	var target: String
	var diagnostics: Array = []
	var seen := {}
	var nodes := {}
	var incoming := {}
	var root: Variant = null
	var tex_index := {}
	var tex_names: Array = []

	func _init(p_bp: Dictionary, p_registry: BpRegistry, p_options: Dictionary) -> void:
		bp = p_bp
		registry = p_registry
		options = p_options
		target = options.get("target", "godot")

	func report(severity: String, code: String, params: Dictionary, node_id: Variant, warning: Variant = null) -> void:
		var message := BpShader.diagnostic_message(code, params, warning)
		var k := "%s|%s|%s" % [code, node_id if node_id != null else "", message]
		if seen.has(k):
			return
		seen[k] = true
		var d := {"severity": severity, "code": code, "message": message, "nodeId": node_id}
		if warning != null:
			d["warning"] = warning
		if not params.is_empty():
			d["params"] = params
		diagnostics.append(d)

	func var_name(id: String, pin: String) -> String:
		return "v_%s_%s" % [BpGlsl.ident(id), BpGlsl.ident(pin)]

	func pin_gl_type(node: Variant, side: String, pin_id: String) -> String:
		var p: Variant = registry.pin(node, side, pin_id) if node != null else null
		return BpShader.GL_TYPE.get(p["type"], "float") if p != null else "float"

	func tex_id(image: String) -> int:
		if not tex_index.has(image):
			tex_index[image] = tex_index.size()
			tex_names.append(image)
		return tex_index[image]

	func title_of(def: Variant, node: Dictionary) -> String:
		if node.get("title", "") != "":
			return node["title"]
		if def == null:
			return node["type"]
		var fn: Variant = options.get("title")
		return fn.call(def, node) if fn is Callable else def["title"]

	func run() -> Dictionary:
		for n in bp["nodes"]:
			nodes[n["id"]] = n
		for l in bp["links"]:
			if nodes.has(l["from"][0]) and nodes.has(l["to"][0]):
				incoming[l["to"][0] + "\n" + l["to"][1]] = l["from"]
		var outputs: Array = bp["nodes"].filter(func(n: Dictionary) -> bool: return n["type"] == BpShader.OUTPUT and not n.get("disabled", false))
		if outputs.is_empty():
			report("error", "no-output", {}, null)
		if outputs.size() > 1:
			report("warning", "many-outputs", {}, outputs[1]["id"])
		root = outputs[0] if not outputs.is_empty() else null

		# фрагментная стадия: Color, Alpha, Normal
		var fs := _Stage.new(self, "fragment")
		fs.run(["Color", "Alpha", "Normal"])
		var ret := "return vec4(0.0, 0.0, 0.0, 1.0);"
		var normal := "vec3(0.0, 0.0, 1.0)"
		var color := "vec3(0.0)"
		var alpha := "1.0"
		if root != null:
			var rc := fs.context_of(root)
			fs.lines.append("  // %s · %s" % [root["id"], title_of(registry.get_def(root["type"]), root)])
			normal = rc.inp("Normal", "vec3")
			fs.lines.append("  bp_normal_out = %s;" % normal)
			color = rc.inp("Color", "vec3")
			alpha = rc.inp("Alpha", "float")
			ret = "return vec4(%s, clamp(%s, 0.0, 1.0));" % [color, alpha]

		# вершинная стадия: смещение вершины и входы узлов «По вершине», которые читает фрагментная
		var varying_nodes: Array = fs.varyings.map(func(id: String) -> Dictionary: return nodes[id])
		var vs := _Stage.new(self, "vertex")
		vs.run(["Offset"], varying_nodes.map(func(n: Dictionary) -> Array: return [n["id"], "Value"]))
		var varyings: Array = []
		for n in varying_nodes:
			var t := pin_gl_type(n, "out", "Value")
			vs.lines.append("  // %s · %s (per vertex)" % [n["id"], title_of(registry.get_def(n["type"]), n)])
			vs.lines.append("  %s = %s;" % [BpGlsl.varying_name(n["id"]), vs.context_of(n).inp("Value", t)])
			varyings.append({"name": BpGlsl.varying_name(n["id"]), "type": t})
		var offset := vs.context_of(root).inp("Offset", "vec3") if root != null else "vec3(0.0)"

		# настройки «Вывода материала»: привязка вершин и аффинные UV, как у PS1
		var num := func(v: Variant, lo: float, hi: float) -> float:
			var x := BpGlsl.num(v)
			return clampf(x, lo, hi) if is_finite(x) else 0.0
		var root_ctx: BpGlslContext = fs.context_of(root) if root != null else null
		var prop := func(id: String) -> Variant: return root_ctx.prop(id) if root_ctx != null else null
		var snap_x: float = num.call(prop.call("snapX"), 0, 4096)
		var snap_y: float = num.call(prop.call("snapY"), 0, 4096)
		var raster := {
			"snap": [snap_x if snap_x != 0 else snap_y, snap_y if snap_y != 0 else snap_x] if snap_x > 0 or snap_y > 0 else null,
			"affine": num.call(prop.call("affine"), 0, 1),
		}
		var parts := {
			"vertex": {"helpers": vs.helpers.keys(), "functions": vs.functions.values(), "lines": vs.lines, "offset": offset},
			"fragment": {"helpers": fs.helpers.keys(), "functions": fs.functions.values(), "lines": fs.lines, "ret": ret},
			"varyings": varyings,
			"raster": raster,
		}
		var code := godot_text(vs, fs, offset, color, alpha, varyings, raster)
		var has_errors := diagnostics.any(func(d: Dictionary) -> bool: return d["severity"] == "error")
		return {"code": code, "parts": parts, "textures": tex_names, "diagnostics": diagnostics, "hasErrors": has_errors}

	## Текст шейдера Godot.
	func godot_text(vs: _Stage, fs: _Stage, offset: String, color: String, alpha: String, varyings: Array, raster: Dictionary) -> String:
		var srgb: bool = options.get("srgb", true)
		var light: bool = options.get("preview_light", false)
		var helpers := BpGlslLib.resolve(vs.helpers.keys() + fs.helpers.keys(), BpShaderLib.all())
		var functions := vs.functions.duplicate()
		functions.merge(fs.functions)
		var samplers: Array = []
		for i in tex_names.size():
			samplers.append("uniform sampler2D uTex%d : hint_default_white, filter_linear_mipmap, repeat_enable; // %s" % [i, tex_names[i]])
		var affine: float = raster["affine"]
		var t: Array = []
		t.append("// %s - Terra shader graph, generated: edit the graph, not this text" % bp.get("name", "Shader"))
		t.append("shader_type spatial;")
		t.append("render_mode unshaded, cull_disabled;")
		t.append("")
		t.append("#define uTime TIME")
		t.append_array(samplers)
		t.append("")
		t.append("varying vec3 bp_v_pos; // object space, before Vertex Offset")
		t.append("varying vec3 bp_v_normal; // object space")
		t.append("varying vec3 bp_v_normalv; // view space")
		if affine > 0:
			t.append("varying vec3 bp_v_affine; // UV · w and w: their ratio interpolates linearly in screen space (affine mapping)")
		for v in varyings:
			t.append("varying %s %s;" % [v["type"], v["name"]])
		for h in helpers:
			t.append("")
			t.append(BpShaderLib.all()[h]["code"])
		for code in functions.values():
			t.append("")
			t.append(code)
		if not srgb:
			t.append("")
			t.append("// the graph's colour is display (sRGB) colour: Godot encodes the result, so decode it first")
			t.append("vec3 bp_display_to_linear(vec3 c) {")
			t.append("  c = max(c, vec3(0.0));")
			t.append("  return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));")
			t.append("}")
		t.append("")
		t.append_array(_defines({
			"BP_UV": "vec2(UV.x, 1.0 - UV.y)", "BP_POS": "VERTEX", "BP_NORMAL": "NORMAL",
			"BP_NORMALV": "(mat3(MODELVIEW_MATRIX) * NORMAL)", "BP_VIEWDIR": "(-(MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz)",
			"BP_UVWT": "vec4(BP_UV, 0.0, 0.0)", "BP_VCOLOR": "COLOR",
		}))
		t.append("")
		t.append("void vertex() {")
		t.append_array(vs.lines)
		t.append("  vec3 bp_offset = %s;" % offset)
		t.append("  bp_v_pos = VERTEX;")
		t.append("  bp_v_normal = NORMAL;")
		t.append("  bp_v_normalv = mat3(MODELVIEW_MATRIX) * NORMAL;")
		t.append("  VERTEX += bp_offset;")
		if raster["snap"] != null or affine > 0:
			t.append("  vec4 bp_clip = PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0));")
		if raster["snap"] != null:
			t.append("  // PS1-style vertex snapping to a %s × %s grid per clip-space unit" % [BpGlsl.js_string(raster["snap"][0]), BpGlsl.js_string(raster["snap"][1])])
			t.append("  vec2 bp_grid = vec2(%s, %s);" % [BpGlsl.f(raster["snap"][0]), BpGlsl.f(raster["snap"][1])])
			t.append("  bp_clip.xy = floor(bp_grid * bp_clip.xy / bp_clip.w) / bp_grid * bp_clip.w;")
			t.append("  POSITION = bp_clip;")
		if affine > 0:
			t.append("  bp_v_affine = vec3(BP_UV * bp_clip.w, bp_clip.w);")
		t.append("}")
		t.append("")
		t.append_array(_undefines())
		var uv := "vec2(UV.x, 1.0 - UV.y)"
		if affine >= 1:
			uv = "(bp_v_affine.xy / bp_v_affine.z)"
		elif affine > 0:
			uv = "mix(vec2(UV.x, 1.0 - UV.y), bp_v_affine.xy / bp_v_affine.z, %s)" % BpGlsl.f(affine)
		t.append_array(_defines({
			"BP_UV": uv, "BP_POS": "bp_v_pos", "BP_NORMAL": "bp_v_normal", "BP_NORMALV": "bp_v_normalv",
			"BP_VIEWDIR": "(-VERTEX)", "BP_UVWT": "vec4(BP_UV, 0.0, 0.0)", "BP_VCOLOR": "COLOR",
		}))
		t.append("")
		t.append("void fragment() {")
		t.append("  vec3 bp_normal_out = vec3(0.0, 0.0, 1.0); // object-space normal chosen by the graph")
		t.append_array(fs.lines)
		t.append("  vec3 bp_color = %s;" % (color if root != null else "vec3(0.0)"))
		if light:
			t.append("  // preview light: one directional light in view space, as the web preview")
			t.append("  vec3 bp_n = normalize(mat3(VIEW_MATRIX) * (mat3(MODEL_MATRIX) * bp_normal_out));")
			t.append("  bp_color *= 0.35 + 0.65 * max(dot(bp_n, normalize(vec3(0.5, 0.8, 0.6))), 0.0);")
		t.append("  ALBEDO = %s;" % ("bp_color" if srgb else "bp_display_to_linear(bp_color)"))
		if root != null and alpha != "1.0":
			t.append("  ALPHA = clamp(%s, 0.0, 1.0);" % alpha)
		t.append("}")
		t.append("")
		t.append_array(_undefines())
		return "\n".join(t) + "\n"

	func _defines(table: Dictionary) -> Array:
		var out: Array = []
		for k in table:
			out.append("#define %s %s" % [k, table[k]])
		return out

	func _undefines() -> Array:
		return ["BP_UV", "BP_POS", "BP_NORMAL", "BP_NORMALV", "BP_VIEWDIR", "BP_UVWT", "BP_VCOLOR"].map(func(k: String) -> String: return "#undef " + k)


## Одна стадия: узлы, до которых доходят входы «Вывода материала», в порядке зависимостей; объявляются
## только выходы, которые кто-то читает.
class _Stage:
	var c: _Compiler
	var stage_name: String
	var order: Array = []
	var done := {}
	var visiting := {}
	var used := {}
	var cut := {}
	var helpers := {}
	var functions := {}
	var lines: Array = []
	var varyings: Array = []
	var tmp_counter := 0

	func _init(p_compiler: _Compiler, p_stage: String) -> void:
		c = p_compiler
		stage_name = p_stage

	func visit(id: String) -> void:
		if done.has(id):
			return
		visiting[id] = true
		var node: Dictionary = c.nodes[id]
		if stage_name == "fragment" and node["type"] == BpGlsl.PER_VERTEX and not node.get("disabled", false):
			# фрагментная стадия читает только интерполированное значение: входы - в вершинной
			visiting.erase(id)
			done[id] = true
			order.append(id)
			varyings.append(id)
			return
		for pin in c.registry.ports(node)["inputs"]:
			var key: String = id + "\n" + pin["id"]
			var src: Variant = c.incoming.get(key)
			if src == null:
				continue
			if visiting.has(src[0]):
				cut[key] = true
				c.report("error", "cycle", {}, id)
				continue
			used[src[0] + "\n" + src[1]] = true
			visit(src[0])
		visiting.erase(id)
		done[id] = true
		order.append(id)

	func run(pin_ids: Array, extra_roots: Array = []) -> void:
		var roots: Array = []
		if c.root != null:
			for p in pin_ids:
				roots.append([c.root["id"], p])
		roots.append_array(extra_roots)
		for r in roots:
			var src: Variant = c.incoming.get(r[0] + "\n" + r[1])
			if src == null:
				continue
			used[src[0] + "\n" + src[1]] = true
			visit(src[0])
		for id in order:
			var node: Dictionary = c.nodes[id]
			var def: Variant = c.registry.get_def(node["type"])
			var title := c.title_of(def, node)
			var ports: Dictionary = c.registry.ports(node) if def != null else {"inputs": [], "outputs": []}
			var body: Array = []
			var result := {}
			if def == null:
				c.report("error", "unknown-node", {"type": node["type"]}, id)
			elif node.get("disabled", false):
				pass  # выключен: выходы читаются как 0
			elif not (def.get("glsl") is Callable):
				c.report("warning", "no-glsl", {"title": title}, id)
			else:
				var ctx := BpGlslContext.new(self, node, def, ports, stage_name, c.target)
				var r: Variant = def["glsl"].call(ctx)
				result = r if r is Dictionary else {}
				body = ctx.body
			var decl: Array = []
			for pin in ports["outputs"]:
				if not used.has(id + "\n" + pin["id"]):
					continue
				var t: String = BpShader.GL_TYPE.get(pin["type"], "float")
				var value: String = result[pin["id"]] if result.has(pin["id"]) and result[pin["id"]] != null else _zero(t)
				decl.append("%s %s = %s;" % [t, c.var_name(id, pin["id"]), value])
			if body.is_empty() and decl.is_empty():
				continue
			lines.append("  // %s · %s" % [id, title])
			for l in body + decl:
				lines.append("  " + l)

	## Контекст узла без своих строк (для чтения входов «Вывода материала» и «По вершине»).
	func context_of(node: Dictionary) -> BpGlslContext:
		var def: Variant = c.registry.get_def(node["type"])
		return BpGlslContext.new(self, node, def if def != null else {}, c.registry.ports(node), stage_name, c.target)

	static func _zero(t: String) -> String:
		return "vec3(0.0)" if t == "vec3" else "0.0"

	# ----------------------------------------------------------- службы для BpGlslContext

	func ctx_in(ctx: BpGlslContext, pin_id: String, type: String) -> String:
		var node := ctx.node
		var pin: Variant = null
		for p in ctx.ports.get("inputs", []):
			if p["id"] == pin_id:
				pin = p
		var key: String = node["id"] + "\n" + pin_id
		var src: Variant = c.incoming.get(key)
		if src != null and not cut.has(key):
			return BpGlsl.coerce(c.var_name(src[0], src[1]), c.pin_gl_type(c.nodes.get(src[0]), "out", src[1]), type)
		var own: Variant = node.get("props")
		var raw: Variant = own[pin_id] if own is Dictionary and own.has(pin_id) else (pin.get("default") if pin != null else null)
		var lit: Variant = BpGlsl.parse_literal(raw)
		if lit == null:
			if raw != null and BpGlsl.js_string(raw).strip_edges() != "":
				var label: String = pin["label"] if pin != null and pin.get("label", "") != "" else pin_id
				c.report("warning", "bad-literal", {"value": BpGlsl.js_string(raw), "pin": label}, node["id"])
			return _zero(type)
		return BpGlsl.coerce(lit["expr"], lit["type"], type)

	func ctx_linked(ctx: BpGlslContext, pin_id: String) -> bool:
		var key: String = ctx.node["id"] + "\n" + pin_id
		return c.incoming.has(key) and not cut.has(key)

	func ctx_use(ctx: BpGlslContext, helper: String) -> void:
		if not BpShaderLib.all().has(helper):
			c.report("error", "unknown-helper", {"name": helper}, ctx.node["id"])
		helpers[helper] = true

	func ctx_texture(image: String) -> String:
		return "uTex%d" % c.tex_id(image)

	func ctx_fn(fn_name: String, code: String) -> void:
		functions[fn_name] = code

	func ctx_tmp(hint: String) -> String:
		var name := "t%d_%s" % [tmp_counter, BpGlsl.ident(hint)]
		tmp_counter += 1
		return name

	func ctx_warn(ctx: BpGlslContext, code: String, params: Dictionary) -> void:
		c.report("warning", "node-warning", params, ctx.node["id"], code)
