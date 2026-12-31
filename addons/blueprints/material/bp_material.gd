@tool
class_name BpMaterial
extends RefCounted
## Семейство графов «материал»: PBR-поверхности (Surface), их смеси, ссылки на другие проекты (материалы и
## состояния), деформация и состояния погоды. Граф-материал кончается «Выводом материала» (Surface - освещается
## светом Godot; без Surface - Color / Alpha / Normal, неосвещённый шейдер, как в редакторе шейдеров), граф-
## состояние - «Выводом состояния» и становится функцией Surface -> Surface.
##
##     var registry := BpMaterial.registry()
##     var result := BpMaterial.compile(blueprint, registry, {"resolve": func(name): ...})
##     shader.code = result["code"]
##
## Порт packages/material из blueprintsjs (MIT): те же узлы, тот же код узлов, те же проблемы и те же части
## (`parts`, цель "web" - для сравнения с вебом строка в строку). Свет просмотра веба (`bp_pbr`, `bp_water`) в
## Godot не нужен: поля Surface идут в ALBEDO, NORMAL, ROUGHNESS, METALLIC, SPECULAR, AO, EMISSION, слой стоячей
## воды приближается (см. `_godot_surface`).

const TYPE := "material"
const OUT_MATERIAL := "out.material"
const OUT_STATE := "out.state"

## Тип пина -> тип GLSL.
const GL_TYPE := {"number": "float", "vec3": "vec3", "color": "vec3", "surface": "surface"}

## Проекция по умолчанию: квадрат UV - 4 м (как у земли просмотра), резкость смешивания 4.
const PROJECTION_DEFAULT := {"size": 4, "sharpness": 4}

static var _nodes: Array = []
static var _types := {}
## Другие проекты для проблем, которые показывает редактор (`diagnose` плагина): Callable(name) -> { kind, blueprint }.
## Рабочее место ставит свою библиотеку проектов.
static var resolver: Callable


# ---------------------------------------------------------------------------------- узлы

## Все узлы семейства: общие (`BpGlslNodes`, float-пины называются `number`), «Вывод материала», узлы материалов.
static func nodes() -> Array:
	if _nodes.is_empty():
		_nodes = BpGlslNodes.create({"number": "number", "graph": TYPE, "helpers": BpMaterialLib.all()}) + [BpMaterialNodes.output(TYPE)] + BpMaterialNodes.create(TYPE)
		for d in _nodes:
			_types[d["type"]] = true
	return _nodes


static func is_material(bp: Dictionary) -> bool:
	return bp.get("type") == TYPE


## Правило проводов: числа, векторы и цвета соединяются свободно (компилятор приводит), Surface - только в Surface.
static func can_connect(from: String, to: String) -> Variant:
	var own := ["number", "vec3", "color", "surface", "any"]
	if not (from in own) or not (to in own):
		return null
	if from == "surface" or to == "surface":
		return from == to or from == "any" or to == "any"
	return true


## Плагин семейства.
static func plugin() -> Dictionary:
	var cats: Array = BpMaterialNodes.CATEGORIES.map(func(id: String) -> Dictionary:
		return {"id": id, "title": BpMaterialNodes.CATEGORY_TITLES[id], "color": BpMaterialNodes.CATEGORY_COLORS[id]})
	var colors := BpMaterialNodes.SOCKET_COLORS
	return {
		"name": "material",
		"graphTypes": [{"type": TYPE, "title": "Material", "description": "A PBR material or a state, compiled to a Godot shader"}],
		"pinTypes": [
			{"id": "number", "color": colors["number"], "single": "in"},
			{"id": "vec3", "color": colors["vec3"], "single": "in"},
			{"id": "color", "color": colors["color"], "single": "in"},
			{"id": "surface", "color": colors["surface"], "single": "in"},
			{"id": "any", "color": colors["any"], "single": "in", "literal": "string"},
		],
		"categories": cats,
		"nodes": nodes(),
		"canConnect": can_connect,
		"normalize": func(bp: Dictionary, _raw: Dictionary) -> void:
			if not bp.has("type") and not bp["nodes"].is_empty() and bp["nodes"].all(func(n: Dictionary) -> bool: return _types.has(n["type"])):
				bp["type"] = TYPE
			# настройки просмотра проекта (меш, солнце, каналы состояний, наборы целей) хранятся в графе
			if is_material(bp) and _raw.get("preview") is Dictionary:
				bp["preview"] = _raw["preview"].duplicate(true),
		"diagnose": func(bp: Dictionary, registry: BpRegistry) -> Array:
			if not is_material(bp):
				return []
			return compile(bp, registry, {"resolve": resolver} if resolver.is_valid() else {})["diagnostics"].filter(func(d: Dictionary) -> bool: return d["code"] != "unknown-node").map(to_core_diagnostic),
	}


static func registry(extra: Array = []) -> BpRegistry:
	return BpRegistry.new(extra, [plugin()])


## Новый пустой граф-материал.
static func create(graph_name: String, registry: BpRegistry = null) -> Dictionary:
	return BpSchema.create_blueprint({"name": graph_name, "type": TYPE}, registry if registry != null else BpMaterial.registry())


## Вид проекта по графу: «Вывод состояния» делает его состоянием.
static func graph_kind(bp: Dictionary) -> String:
	for n in bp.get("nodes", []):
		if n["type"] == OUT_STATE and not n.get("disabled", false):
			return "state"
	return "material"


# ------------------------------------------------------------------------------ имена

## Короткий устойчивый хэш имени (djb2 с xor по единицам UTF-16, 5 знаков base36), как в вебе.
static func hash_name(s: String) -> String:
	var h := 5381
	for u in _utf16(s):
		h = ((h * 33) ^ u) & 0xFFFFFFFF
	return _base36(h).substr(0, 5)


static func _utf16(s: String) -> Array:
	var out: Array = []
	for i in s.length():
		var cp := s.unicode_at(i)
		if cp > 0xFFFF:
			cp -= 0x10000
			out.append(0xD800 + (cp >> 10))
			out.append(0xDC00 + (cp & 0x3FF))
		else:
			out.append(cp)
	return out


static func _base36(n: int) -> String:
	if n == 0:
		return "0"
	var digits := "0123456789abcdefghijklmnopqrstuvwxyz"
	var s := ""
	while n > 0:
		s = digits[n % 36] + s
		n /= 36
	return s


## Имя проекта / канала как часть идентификатора GLSL: латиница и цифры, одиночные `_`, "" - если ничего не
## осталось (кириллица: проекты различает хэш).
static func name_ident(name: String) -> String:
	var s := BpGlsl.ident(name)
	var r := RegEx.create_from_string("_+")
	s = r.sub(s, "_", true)
	if s.begins_with("_"):
		s = s.substr(1)
	if s.ends_with("_"):
		s = s.substr(0, s.length() - 1)
	return s


## Функция GLSL, в которую компилируется другой проект.
static func graph_function(kind: String, name: String) -> String:
	var part := name_ident(name).substr(0, 24)
	return "bp_%s_%s%s" % ["st" if kind == "state" else "sh", (part + "_") if part != "" else "", hash_name(name)]


## Приведение выражения между типами GLSL (с Surface).
static func coerce(expr: String, from: String, to: String) -> String:
	if from == to:
		return expr
	if from == "surface":
		return ("(%s).albedo" if to == "vec3" else "(%s).height") % expr
	if to == "surface":
		return "bp_surf_color(%s)" % (("vec3(%s)" % expr) if from == "float" else expr)
	return BpGlsl.coerce(expr, from, to)


static func gl_name(t: String) -> String:
	return "Surface" if t == "surface" else t


static func zero(t: String) -> String:
	if t == "vec3":
		return "vec3(0.0)"
	if t == "surface":
		return "bp_surf_default()"
	return "0.0"


# ---------------------------------------------------------------------------- проблемы

## Код, по которому переводится текст проблемы: у предупреждений узлов - код предупреждения.
static func diagnostic_kind(d: Dictionary) -> String:
	return d["warning"] if d.get("code") == "node-warning" and d.get("warning") != null else d["code"]


static func _message_key(d: Dictionary) -> String:
	return ("warn." if d.get("code") == "node-warning" and d.get("warning") != null else "diag.") + diagnostic_kind(d)


## Значения подстановок по порядку английского текста.
static func diagnostic_args(d: Dictionary) -> Array:
	var params: Dictionary = d.get("params", {})
	var text: String = BpMaterialLib.MESSAGES.get(_message_key(d), "")
	var out: Array = []
	for m in RegEx.create_from_string("\\{(\\w+)\\}").search_all(text):
		out.append(BpGlsl.js_string(params.get(m.get_string(1), "{%s}" % m.get_string(1))))
	return out


## Английский текст проблемы.
static func diagnostic_message(code: String, params: Dictionary = {}, warning: Variant = null) -> String:
	var key: String = ("warn." + str(warning)) if code == "node-warning" and warning != null else ("diag." + code)
	var text: String = BpMaterialLib.MESSAGES.get(key, key)
	var out := ""
	var at := 0
	for m in RegEx.create_from_string("\\{(\\w+)\\}").search_all(text):
		out += text.substr(at, m.get_start() - at)
		var k := m.get_string(1)
		out += BpGlsl.js_string(params[k]) if params.has(k) else m.get_string()
		at = m.get_end()
	return out + text.substr(at)


## Проблема так, как их показывает ядро: код `material.<вид>`, перевод - `diag.material.<вид>`.
static func to_core_diagnostic(d: Dictionary) -> Dictionary:
	var out := {"severity": d["severity"], "code": "material." + diagnostic_kind(d), "message": d["message"], "args": diagnostic_args(d)}
	if d.get("nodeId") != null:
		out["nodeId"] = d["nodeId"]
	return out


# ---------------------------------------------------------------------------- компилятор

## Граф -> шейдер Godot. options:
##   target: "godot" (по умолчанию) | "web" (код узлов как в вебе);
##   resolve: Callable(name) -> { kind, blueprint } | null - другие проекты по имени (узлы «Шейдер», «Применить состояние»);
##   title: Callable(def, node) -> String - название узла в комментариях;
##   testDeform: bool - вдавить пробные следы в материал без своей деформации (просмотр);
##   projection: "uv" | "triplanar" | "biplanar" - вместо настройки «Вывода материала»;
##   srgb / preview_light - как у шейдеров (только для материала без Surface);
##   bake: bool - вариант запекания в пространство UV (BpMaterialBaker); with_bake: bool - и обычный, и он
##   (`bake_code` результата);
##   mariner: bool - встроенные форка Mariner (по умолчанию - если работает он: `is_mariner()`).
## Результат: { code, parts, textures, diagnostics, hasErrors, surface, states, deform, bake_code }.
static func compile(bp: Dictionary, registry: BpRegistry, options: Dictionary = {}) -> Dictionary:
	return _Compiler.new(bp, registry, options).run()


## Код функций библиотеки веба -> язык шейдеров Godot: `gl_FragCoord` - varying `bp_frag_coord` (функции не видят
## FRAGCOORD), `mat2` из четырёх чисел - из двух столбцов (Godot не принимает четыре числа).
static func godot_glsl(code: String) -> String:
	code = code.replace("gl_FragCoord", "bp_frag_coord")
	var re := RegEx.create_from_string("mat2\\(([^(),]+(?:\\([^()]*\\))?), ([^(),]+(?:\\([^()]*\\))?), ([^(),]+(?:\\([^()]*\\))?), ([^(),]+(?:\\([^()]*\\))?)\\)")
	return re.sub(code, "mat2(vec2($1, $2), vec2($3, $4))", true)


## Движок - форк Mariner (у него во fragment() есть MAIN_LIGHT_DIRECTION / MAIN_LIGHT_SHADOW: тень рельефа от солнца).
static func is_mariner() -> bool:
	return Engine.get_version_info().get("build", "") == "mariner"


## Функция деформации материала, чьи вершины двигает карта: нормаль следа - против поверхности, которая уже
## наклонена с землёй (geoDeformHelper веба; рамки - varying-и, их пишет fragment()).
static func geo_deform_helper(code: String) -> String:
	var head := "vec3 bp_deform_normal(vec2 uv, float depth, float rim, float soft) {"
	return code.replace(head, "vec3 bp_deform_normal_flat(vec2 uv, float depth, float rim, float soft) {") + """
// a print's normal against the surface that already leans with the ground: a print as deep as the geometry adds nothing
vec3 bp_deform_normal(vec2 uv, float depth, float rim, float soft) {
  vec3 n = bp_deform_normal_flat(uv, depth, rim, soft);
  vec3 o = bp_fT * n.x + bp_fB * n.y + bp_fN * n.z;
  return normalize(vec3(dot(o, bp_gT), dot(o, bp_gB), dot(o, bp_gN)));
}
// the cotangent frame bp_ts_to_obj builds around n
void bp_cotangent(vec3 n, vec3 dp1, vec3 dp2, vec2 du1, vec2 du2, out vec3 T, out vec3 B) {
  vec3 dp2perp = cross(dp2, n);
  vec3 dp1perp = cross(n, dp1);
  T = dp2perp * du1.x + dp1perp * du2.x;
  B = dp2perp * du1.y + dp1perp * du2.y;
  float im = inversesqrt(max(max(dot(T, T), dot(B, B)), 1e-20));
  T *= im;
  B *= im;
}"""


## После функций библиотеки у материала с проекцией: следы - в UV меша, их нормаль - в рамку плоскости
## (projectionPrelude веба; плоскость и рамка UV меша - varying-и, их пишет fragment()).
static func projection_prelude(p: Dictionary, deform: bool) -> String:
	var t := "// projection (%s): the material is evaluated in planes along the object axes, %s m per UV square" % [p["mode"], BpGlsl.f(p["size"])]
	if deform:
		t += """
// prints live in the mesh's UVs, whatever the projection
vec4 bp_deform_mesh(vec2 uv) {
  return bp_deform(bp_v_uv);
}
vec3 bp_deform_normal_mesh(vec2 uv, float depth, float rim, float soft) {
  vec3 n = bp_deform_normal(bp_v_uv, depth, rim, soft);
  vec3 o = bp_mT * n.x + bp_mB * n.y + bp_mN * n.z;
  return normalize(vec3(dot(o, bp_pT), dot(o, bp_pB), dot(o, bp_pN)));
}
#define bp_deform(uv) bp_deform_mesh(uv)
#define bp_deform_normal(uv, depth, rim, soft) bp_deform_normal_mesh(uv, depth, rim, soft)"""
	return t


## Строка кода -> id узла по ближайшему комментарию `// id · Название` выше (в функции другого проекта -
## `// проект/id · …`: тогда "").
static func node_at_line(code: String, line: int) -> String:
	var id := BpShader.node_at_line(code, line)
	return "" if id.contains("/") else id


## Один компилируемый граф: открытый проект или тот, на который ссылаются.
class _Graph:
	var name: String
	var scope: String
	var nodes := {}
	var incoming := {}
	var root: Variant = null

	static func of(bp: Dictionary, p_scope: String) -> _Graph:
		var g := _Graph.new()
		g.scope = p_scope
		for n in bp.get("nodes", []):
			g.nodes[n["id"]] = n
		for l in bp.get("links", []):
			if g.nodes.has(l["from"][0]) and g.nodes.has(l["to"][0]):
				g.incoming[l["to"][0] + "\n" + l["to"][1]] = l["from"]
		var out_type := OUT_STATE if p_scope == "state" else OUT_MATERIAL
		for n in bp.get("nodes", []):
			if n["type"] == out_type and not n.get("disabled", false):
				g.root = n
				break
		g.name = BpGlsl.js_string(bp.get("name", "")) if bp.get("name", "") != null else ""
		return g

	func copy(p_scope: String, keep_root: bool = true) -> _Graph:
		var g := _Graph.new()
		g.name = name
		g.scope = p_scope
		g.nodes = nodes
		g.incoming = incoming
		g.root = root if keep_root else null
		return g


## Общее для графов одной стадии: функции библиотеки, сэмплеры, функции (другие проекты, свой GLSL).
class _Shared:
	var helpers := {}
	var samplers := {}
	var functions := {}


class _Compiler:
	var bp: Dictionary
	var registry: BpRegistry
	var options: Dictionary
	var target: String
	var diagnostics: Array = []
	var seen := {}
	var main: _Graph
	var kind: String
	var tex_index := {}
	var tex_names: Array = []
	var channels := {}
	var deform_used := false
	var stack: Array = []

	func _init(p_bp: Dictionary, p_registry: BpRegistry, p_options: Dictionary) -> void:
		bp = p_bp
		registry = p_registry
		options = p_options
		target = options.get("target", "godot")

	func report(severity: String, code: String, params: Dictionary, node_id: Variant, warning: Variant = null) -> void:
		var message := BpMaterial.diagnostic_message(code, params, warning)
		var k := "%s|%s|%s|%s" % [severity, code, node_id if node_id != null else "", message]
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
		return BpMaterial.GL_TYPE.get(p["type"], "float") if p != null else "float"

	func tex_id(image: String) -> int:
		if not tex_index.has(image):
			tex_index[image] = tex_index.size()
			tex_names.append(image)
		return tex_index[image]

	## Канал состояния: имя -> суффикс uniform-а (разный, даже если два имени дают один идентификатор).
	func channel(name: String) -> Dictionary:
		if not channels.has(name):
			var base := BpMaterial.name_ident(name).substr(0, 32)
			if base == "":
				base = "s" + BpMaterial.hash_name(name)
			var taken := {}
			for v in channels.values():
				taken[v] = true
			var id := base
			var i := 2
			while taken.has(id):
				id = "%s_%d" % [base, i]
				i += 1
			channels[name] = id
		return {"amount": "uState_" + channels[name], "trend": "uTrend_" + channels[name]}

	func title_of(def: Variant, node: Dictionary) -> String:
		if node.get("title", "") != "" and node.get("title") != null:
			return node["title"]
		if def == null:
			return node["type"]
		var fn: Variant = options.get("title")
		return fn.call(def, node) if fn is Callable else def["title"]

	## Поверхность, которую даёт «Вывод материала» графа: вход Surface или цвет.
	func material_surface(ctx: BpMaterialContext) -> String:
		return ctx.inp("Surface", "surface") if ctx.linked("Surface") else "bp_surf_color(%s)" % ctx.inp("Color", "vec3")

	## Граф как функция GLSL: материал `Surface f()`, состояние `Surface f(Surface bp_s_in, float bp_amount, float bp_trend)`.
	func graph_function_code(g: _Graph, k: String, fn: String, stage_name: String, shared: _Shared, rep: Callable) -> String:
		var st := _Stage.new(self, g, stage_name, shared, rep)
		st.run(["Surface", "Color"])
		var ret := ""
		if st.ctx != null:
			ret = st.ctx.inp("Surface", "surface") if k == "state" else material_surface(st.ctx)
		else:
			ret = "bp_s_in" if k == "state" else "bp_surf_default()"
		var sig := ("Surface %s(Surface bp_s_in, float bp_amount, float bp_trend)" if k == "state" else "Surface %s()") % fn
		var shown := ""
		for u in BpMaterial._utf16(g.name):
			shown += String.chr(u) if u >= 0x20 and u <= 0x7E else "?"
		return "// %s \"%s\"\n%s {\n%s%s  return %s;\n}" % [k, shown, sig, "\n".join(st.lines), "\n" if not st.lines.is_empty() else "", ret]

	## Другой проект -> функция стадии; "" - если его нельзя использовать.
	func sub_graph(name: String, k: String, stage_name: String, shared: _Shared, warn: Callable) -> String:
		var key := "%s:%s" % [k, name]
		var fn := BpMaterial.graph_function(k, name)
		if key in stack:
			warn.call("graph-loop", {"graph": name})
			return ""
		if shared.functions.has(fn):
			return fn
		var found: Variant = null
		var resolve: Variant = options.get("resolve")
		if name != "" and resolve is Callable:
			found = resolve.call(name)
		if not (found is Dictionary):
			warn.call("no-graph", {"graph": name if name != "" else "—"})
			return ""
		if found["kind"] != k:
			warn.call("graph-kind", {"graph": name})
			return ""
		var g := _Graph.of(found["blueprint"], "state" if k == "state" else "material")
		g.name = name
		# проблемы внутри другого проекта видны на узле, который его использует
		var rep := func(severity: String, code: String, params: Dictionary, _node_id: Variant, warning: Variant = null) -> void:
			if severity == "error" or code == "node-warning" or code == "bad-literal":
				warn.call("graph-error", {"graph": name, "message": BpMaterial.diagnostic_message(code, params, warning)})
		if g.root == null:
			rep.call("error", "no-output", {}, null)
		stack.append(key)
		var code := graph_function_code(g, k, fn, stage_name, shared, rep)
		stack.pop_back()
		shared.functions[fn] = code
		return fn

	## Функции, которые нужны тексту, хотя их не просил ни один узел (структура, приведения).
	func implicit_helpers(sh: _Shared, text: String) -> void:
		if RegEx.create_from_string("\\bSurface\\b|\\bbp_surf_").search(text) != null:
			sh.helpers["surface"] = true

	func run() -> Dictionary:
		var rep := Callable(self, "report")
		kind = BpMaterial.graph_kind(bp)
		main = _Graph.of(bp, "state" if kind == "state" else "main")
		var outputs: Array = bp["nodes"].filter(func(n: Dictionary) -> bool: return (n["type"] == OUT_MATERIAL or n["type"] == OUT_STATE) and not n.get("disabled", false))
		if outputs.is_empty():
			report("error", "no-output", {}, null)
		var of_kind: Array = outputs.filter(func(n: Dictionary) -> bool: return n["type"] == (OUT_STATE if kind == "state" else OUT_MATERIAL))
		if of_kind.size() > 1:
			report("warning", "many-outputs", {}, of_kind[1]["id"])
		var root: Variant = main.root
		var surface_mode: bool = kind == "state" or (root != null and main.incoming.has(root["id"] + "\nSurface"))
		stack = ["%s:%s" % [kind, main.name]]

		# ---- фрагментная стадия
		var fs_shared := _Shared.new()
		var ret := "return vec4(0.0, 0.0, 0.0, 1.0);"
		var fs_lines: Array = []
		var fs_varyings: Array = []
		var fs_ctx: BpMaterialContext = null
		var test_deform := false
		var surf_expr := "bp_surf_default()"
		var color := "vec3(0.0)"
		var alpha := "1.0"
		if kind == "state":
			# проект-состояние смотрится на материале («Вывод состояния» -> «Смотреть на») или на земле по умолчанию
			var fn := BpMaterial.graph_function("state", main.name if main.name != "" else "State")
			var code := graph_function_code(main, "state", fn, "fragment", fs_shared, rep)
			fs_shared.functions[fn] = code
			var st := _Stage.new(self, main.copy("main"), "fragment", fs_shared, rep)
			st.run([])
			fs_ctx = st.ctx
			var on := BpMaterialNodes._str(fs_ctx.prop("preview")) if fs_ctx != null else ""
			var base := ""
			if on != "" and fs_ctx != null:
				base = (BpMaterial.graph_function("material", on) + "()") if fs_ctx.graph(on, "material") != "" else ""
			if base == "":
				fs_shared.helpers["surfpreview"] = true
				base = "bp_surf_preview(BP_UV)"
			var ch := channel(main.name if main.name != "" else "State")
			surf_expr = "%s(%s, %s, %s)" % [fn, base, ch["amount"], ch["trend"]]
			ret = "return %s;" % surf_expr
		else:
			var fs := _Stage.new(self, main, "fragment", fs_shared, rep)
			fs.run(["Surface"] if surface_mode else ["Color", "Alpha", "Normal"])
			fs_lines = fs.lines
			fs_varyings = fs.varyings
			fs_ctx = fs.ctx
			if root != null and fs.ctx != null:
				fs.lines.append("  // %s · %s" % [root["id"], title_of(registry.get_def(root["type"]), root)])
				if surface_mode:
					var surf := fs.ctx.inp("Surface", "surface")
					test_deform = options.get("testDeform", false) and not deform_used
					if test_deform:
						deform_used = true
						fs_shared.helpers["testdeform"] = true
					surf_expr = ("bp_test_deform(%s, BP_UV)" % surf) if test_deform else surf
					ret = "return %s;" % surf_expr
				else:
					fs.lines.append("  bp_normal_out = %s;" % fs.ctx.inp("Normal", "vec3"))
					color = fs.ctx.inp("Color", "vec3")
					alpha = fs.ctx.inp("Alpha", "float")
					ret = "return vec4(%s, clamp(%s, 0.0, 1.0));" % [color, alpha]
		if surface_mode:
			fs_shared.helpers["pbr"] = true
			fs_shared.helpers["relief"] = true
		implicit_helpers(fs_shared, "\n".join(fs_lines + fs_shared.functions.values() + [ret]))

		# ---- вершинная стадия: смещение и Displacement, входы узлов «По вершине», которые читает фрагментная
		var varying_nodes: Array = fs_varyings.map(func(id: String) -> Dictionary: return main.nodes[id])
		var vs_shared := _Shared.new()
		var vertex_graph := main.copy(main.scope, false) if kind == "state" else main
		var vs := _Stage.new(self, vertex_graph, "vertex", vs_shared, rep)
		vs.run(["Offset", "Displacement"], varying_nodes.map(func(n: Dictionary) -> Array: return [n["id"], "Value"]))
		var varyings: Array = []
		for n in varying_nodes:
			var t := pin_gl_type(n, "out", "Value")
			vs.lines.append("  // %s · %s (per vertex)" % [n["id"], title_of(registry.get_def(n["type"]), n)])
			vs.lines.append("  %s = %s;" % [BpGlsl.varying_name(n["id"]), vs.context_of(n).inp("Value", t)])
			varyings.append({"name": BpGlsl.varying_name(n["id"]), "type": t})
		var offset := "vec3(0.0)"
		var displaced := root != null and vs.ctx != null and vertex_graph.root != null and vs.ctx.linked("Displacement")
		if root != null and vs.ctx != null and vertex_graph.root != null:
			offset = vs.ctx.inp("Offset", "vec3")
		if displaced:
			var scale := BpGlsl.num(vs.ctx.prop("dispScale"))
			offset = "%s + normalize(aNormal) * (%s) * %s" % [offset, vs.ctx.inp("Displacement", "float"), BpGlsl.f(scale if is_finite(scale) else 1.0)]
		if test_deform and not displaced:
			vs_shared.helpers["deform"] = true
			offset = "%s + normalize(aNormal) * dot(bp_deform(aUV).rg, vec2(-1.0, 1.0))" % offset
		implicit_helpers(vs_shared, "\n".join(vs.lines + vs_shared.functions.values() + [offset]))

		# ---- настройки «Вывода материала»: привязка вершин, аффинные UV, проекция
		var num := func(v: Variant, lo: float, hi: float) -> float:
			var x := BpGlsl.num(v)
			return clampf(x, lo, hi) if is_finite(x) else 0.0
		var prop := func(id: String) -> Variant: return fs_ctx.prop(id) if root != null and fs_ctx != null and kind != "state" else null
		var snap_x: float = num.call(prop.call("snapX"), 0, 4096)
		var snap_y: float = num.call(prop.call("snapY"), 0, 4096)
		var raster := {
			"snap": [snap_x if snap_x != 0 else snap_y, snap_y if snap_y != 0 else snap_x] if snap_x > 0 or snap_y > 0 else null,
			"affine": num.call(prop.call("affine"), 0, 1),
		}
		var proj_name: String = options["projection"] if options.has("projection") else (BpGlsl.js_string(prop.call("projection")) if prop.call("projection") != null else "uv")
		var projection: Variant = null
		if surface_mode and (proj_name == "triplanar" or proj_name == "biplanar"):
			var size: float = num.call(prop.call("projSize"), 0.01, 1000)
			var sharp: float = num.call(prop.call("projSharpness"), 1, 64)
			projection = {"mode": proj_name, "size": size if size != 0 else PROJECTION_DEFAULT["size"], "sharpness": sharp if sharp != 0 else PROJECTION_DEFAULT["sharpness"]}
		var geo_deform: bool = surface_mode and projection == null and "deform" in BpGlslLib.resolve(vs_shared.helpers.keys(), BpMaterialLib.all())
		if geo_deform:
			fs_shared.helpers["deform"] = true
		var geo_scale := 1.0
		if displaced:
			var ds := BpGlsl.num(vs.ctx.prop("dispScale"))
			geo_scale = ds if is_finite(ds) else 1.0
		var states: Array = []
		for name in channels:
			states.append({"name": name, "id": channels[name]})
		var parts := {
			"vertex": {"helpers": vs_shared.helpers.keys(), "functions": vs_shared.functions.values(), "lines": vs.lines, "offset": offset},
			"fragment": {"helpers": fs_shared.helpers.keys(), "functions": fs_shared.functions.values(), "lines": fs_lines, "ret": ret},
			"varyings": varyings,
			"raster": raster,
			"projection": projection,
		}
		var info := {
			"surface": surface_mode, "states": states, "vs_shared": vs_shared, "fs_shared": fs_shared, "vs_lines": vs.lines, "fs_lines": fs_lines,
			"offset": offset, "surf": surf_expr, "color": color, "alpha": alpha, "has_root": root != null, "varyings": varyings, "raster": raster,
			"projection": projection, "geo_deform": geo_deform, "geo_scale": geo_scale,
		}
		var code := _GodotText.new(self, info, surface_mode and options.get("bake", false)).text()
		# вариант запекания рядом с обычным - без второй компиляции графа
		var bake_code := _GodotText.new(self, info, true).text() if surface_mode and options.get("with_bake", false) else ""
		var has_errors := diagnostics.any(func(d: Dictionary) -> bool: return d["severity"] == "error")
		return {
			"code": code, "parts": parts, "textures": tex_names, "diagnostics": diagnostics, "hasErrors": has_errors,
			"surface": surface_mode, "states": states, "deform": deform_used, "bake_code": bake_code,
		}


## Одна стадия одного графа: узлы, до которых доходят входы его вывода, в порядке зависимостей; объявляются только
## выходы, которые кто-то читает.
class _Stage:
	var c: _Compiler
	var g: _Graph
	var stage_name: String
	var shared: _Shared
	var rep: Callable
	var order: Array = []
	var done := {}
	var visiting := {}
	var used := {}
	var cut := {}
	var lines: Array = []
	var varyings: Array = []
	var tmp_counter := 0
	var ctx: BpMaterialContext = null

	func _init(p_compiler: _Compiler, p_graph: _Graph, p_stage: String, p_shared: _Shared, p_rep: Callable) -> void:
		c = p_compiler
		g = p_graph
		stage_name = p_stage
		shared = p_shared
		rep = p_rep

	func visit(id: String) -> void:
		if done.has(id):
			return
		visiting[id] = true
		var node: Dictionary = g.nodes[id]
		if g.scope == "main" and stage_name == "fragment" and node["type"] == BpGlsl.PER_VERTEX and not node.get("disabled", false):
			visiting.erase(id)
			done[id] = true
			order.append(id)
			varyings.append(id)
			return
		for pin in c.registry.ports(node)["inputs"]:
			var key: String = id + "\n" + pin["id"]
			var src: Variant = g.incoming.get(key)
			if src == null:
				continue
			if visiting.has(src[0]):
				cut[key] = true
				rep.call("error", "cycle", {}, id)
				continue
			used[src[0] + "\n" + src[1]] = true
			visit(src[0])
		visiting.erase(id)
		done[id] = true
		order.append(id)

	func run(pin_ids: Array, extra_roots: Array = []) -> void:
		var roots: Array = []
		if g.root != null:
			for p in pin_ids:
				roots.append([g.root["id"], p])
		roots.append_array(extra_roots)
		for r in roots:
			var src: Variant = g.incoming.get(r[0] + "\n" + r[1])
			if src == null:
				continue
			used[src[0] + "\n" + src[1]] = true
			visit(src[0])
		var prefix := ""
		if not (g.scope == "main" or g == c.main):
			prefix = BpMaterial.name_ident(g.name)
			if prefix == "":
				prefix = BpMaterial.hash_name(g.name)
			prefix += "/"
		for id in order:
			var node: Dictionary = g.nodes[id]
			var def: Variant = c.registry.get_def(node["type"])
			var title := c.title_of(def, node)
			var ports: Dictionary = c.registry.ports(node) if def != null else {"inputs": [], "outputs": []}
			var body: Array = []
			var result := {}
			if def == null:
				rep.call("error", "unknown-node", {"type": node["type"]}, id)
			elif node.get("disabled", false):
				pass
			elif not (def.get("glsl") is Callable):
				rep.call("warning", "no-glsl", {"title": title}, id)
			else:
				var cx := context_of(node)
				var r: Variant = def["glsl"].call(cx)
				result = r if r is Dictionary else {}
				body = cx.body
			var decl: Array = []
			for pin in ports["outputs"]:
				if not used.has(id + "\n" + pin["id"]):
					continue
				var t: String = BpMaterial.GL_TYPE.get(pin["type"], "float")
				var value: String = result[pin["id"]] if result.has(pin["id"]) and result[pin["id"]] != null else BpMaterial.zero(t)
				decl.append("%s %s = %s;" % [BpMaterial.gl_name(t), c.var_name(id, pin["id"]), value])
			if body.is_empty() and decl.is_empty():
				continue
			lines.append("  // %s%s · %s" % [prefix, id, title])
			for l in body + decl:
				lines.append("  " + l)
		if g.root != null:
			ctx = context_of(g.root)

	func context_of(node: Dictionary) -> BpMaterialContext:
		var def: Variant = c.registry.get_def(node["type"])
		return BpMaterialContext.new(self, node, def if def != null else {}, c.registry.ports(node), stage_name, c.target, g.scope)

	# ----------------------------------------------------------- службы для контекста

	func ctx_in(cx: BpGlslContext, pin_id: String, type: String) -> String:
		var node := cx.node
		var pin: Variant = null
		for p in cx.ports.get("inputs", []):
			if p["id"] == pin_id:
				pin = p
				break
		var key: String = node["id"] + "\n" + pin_id
		var src: Variant = g.incoming.get(key)
		if src != null and not cut.has(key):
			return BpMaterial.coerce(c.var_name(src[0], src[1]), c.pin_gl_type(g.nodes.get(src[0]), "out", src[1]), type)
		var own: Variant = node.get("props")
		var raw: Variant = own[pin_id] if own is Dictionary and own.has(pin_id) else (pin.get("default") if pin != null else null)
		var lit: Variant = BpGlsl.parse_literal(raw)
		if lit == null:
			if raw != null and BpGlsl._trim(BpGlsl.js_string(raw)) != "":
				var label: String = pin["label"] if pin != null and pin.get("label", "") != "" else pin_id
				rep.call("warning", "bad-literal", {"value": BpGlsl.js_string(raw), "pin": label}, node["id"])
			return BpMaterial.zero(type)
		return BpMaterial.coerce(lit["expr"], lit["type"], type)

	func ctx_linked(cx: BpGlslContext, pin_id: String) -> bool:
		var key: String = cx.node["id"] + "\n" + pin_id
		return g.incoming.has(key) and not cut.has(key)

	func ctx_use(cx: BpGlslContext, helper: String) -> void:
		if not BpMaterialLib.all().has(helper):
			rep.call("error", "unknown-helper", {"name": helper}, cx.node["id"])
		shared.helpers[helper] = true

	func ctx_texture(image: String) -> String:
		var i := c.tex_id(image)
		shared.samplers[i] = true
		return "uTex%d" % i

	func ctx_fn(fn_name: String, code: String) -> void:
		shared.functions[fn_name] = code

	func ctx_tmp(hint: String) -> String:
		var name := "t%d_%s" % [tmp_counter, BpGlsl.ident(hint)]
		tmp_counter += 1
		return name

	func ctx_warn(cx: BpGlslContext, code: String, params: Dictionary) -> void:
		rep.call("warning", "node-warning", params, cx.node["id"], code)

	func ctx_graph(cx: BpGlslContext, name: String, k: String) -> String:
		var node_id: String = cx.node["id"]
		return c.sub_graph(name, k, stage_name, shared, func(code: String, params: Dictionary) -> void: rep.call("warning", "node-warning", params, node_id, code))

	func ctx_state_channel(name: String) -> Dictionary:
		return c.channel(name)

	func ctx_use_deform() -> void:
		c.deform_used = true
		shared.helpers["deform"] = true


## Текст шейдера Godot. Код узлов и функций библиотеки - как в вебе; имена веба (BP_UV, vUV, aPos, uModelRot…)
## заданы `#define` на varying-и: функции Godot не видят встроенных UV, VERTEX, MODEL_MATRIX, а varying-и видят.
## Глобальные переменные веба (точка, где считается материал) - varying-и, которые пишет fragment().
class _GodotText:
	var c: _Compiler
	var info: Dictionary
	var bake: bool

	func _init(p_compiler: _Compiler, p_info: Dictionary, p_bake: bool) -> void:
		c = p_compiler
		info = p_info
		bake = p_bake

	func text() -> String:
		var surface: bool = info["surface"]
		var vs_shared: _Shared = info["vs_shared"]
		var fs_shared: _Shared = info["fs_shared"]
		var raster: Dictionary = info["raster"]
		var affine: float = raster["affine"]
		var lib := BpMaterialLib.all()
		var mariner: bool = c.options.get("mariner", BpMaterial.is_mariner())
		# свет веба (pbr, water) не нужен, рельеф не нужен проходу запекания; нормаль - через касательный базис
		var names: Array = []
		for h in vs_shared.helpers.keys() + fs_shared.helpers.keys():
			if h != "pbr" and not (h == "relief" and bake):
				names.append(h)
		if surface:
			names.append_array(["surface", "tsframe"])
		var geo: bool = surface and info.get("geo_deform", false)
		var projection: Variant = info.get("projection") if surface else null
		var helper_names: Array = BpGlslLib.resolve(names, lib)
		var helpers: Array = helper_names.map(func(h: String) -> String:
			var code: String = lib[h]["code"]
			return BpMaterial.godot_glsl(BpMaterial.geo_deform_helper(code) if geo and h == "deform" else code))
		var prelude := BpMaterial.projection_prelude(projection, "deform" in helper_names) if projection != null else ""
		# функции вершинной стадии получают суффикс _vs (те же проекты могут быть и во фрагментной)
		var rename := func(s: String) -> String:
			for fn in vs_shared.functions.keys():
				s = RegEx.create_from_string("\\b%s\\(" % fn).sub(s, fn + "_vs(", true)
			return s
		var v_code: Array = vs_shared.functions.values().map(rename)
		var v_lines: Array = info["vs_lines"].map(rename)
		var offset: String = rename.call(info["offset"])
		var f_code: Array = fs_shared.functions.values()
		var f_lines: Array = info["fs_lines"]
		var uv := "bp_v_uv"
		if affine >= 1:
			uv = "(bp_v_affine.xy / bp_v_affine.z)"
		elif affine > 0:
			uv = "mix(bp_v_uv, bp_v_affine.xy / bp_v_affine.z, %s)" % BpGlsl.f(affine)
		var f_main: Array = []
		if bake:
			f_main = _godot_bake()
		elif surface:
			f_main = _godot_surface(mariner)
		else:
			var srgb: bool = c.options.get("srgb", true)
			f_main.append("  vec3 bp_normal_out = vec3(0.0, 0.0, 1.0); // object-space normal chosen by the graph")
			f_main.append_array(f_lines)
			f_main.append("  vec3 bp_color = %s;" % (info["color"] if info["has_root"] else "vec3(0.0)"))
			if c.options.get("preview_light", false):
				f_main.append("  // preview light: one directional light in view space, as the web preview")
				f_main.append("  vec3 bp_n = normalize(mat3(VIEW_MATRIX) * (MODEL_NORMAL_MATRIX * bp_normal_out));")
				f_main.append("  bp_color *= 0.35 + 0.65 * max(dot(bp_n, normalize(vec3(0.5, 0.8, 0.6))), 0.0);")
			if not srgb:
				f_main.append("  bp_color = max(bp_color, vec3(0.0)); // display colour -> linear")
				f_main.append("  bp_color = mix(bp_color / 12.92, pow((bp_color + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), bp_color));")
			f_main.append("  ALBEDO = bp_color;")
			if info["has_root"] and info["alpha"] != "1.0":
				f_main.append("  ALPHA = clamp(%s, 0.0, 1.0);" % info["alpha"])
		var v_text := "\n".join(v_code + v_lines + [offset])
		var f_body: Array = f_code.duplicate()
		if surface:
			f_body.append("Surface bp_surface() {\n%s\n  return %s;\n}" % ["\n".join(f_lines), info["surf"]])
		var f_text := "\n".join(f_body + f_main) + "\n" + prelude
		var v_defs := _defines("vertex", v_text)
		var f_defs := _defines("fragment", f_text)
		# какие varying-и нужны: их читают макросы, функции библиотеки, код стадий
		var all_text := "\n".join(helpers) + "\n" + v_text + "\n" + f_text + "\n" + "\n".join(v_defs.values() + f_defs.values())
		var need := {}
		for v in ["bp_v_uv", "bp_v_pos", "bp_v_normal", "bp_v_normalv", "bp_v_viewdir", "bp_v_color", "bp_model_rot", "bp_uv", "bp_pos", "bp_frag_coord"]:
			need[v] = RegEx.create_from_string("\\b%s\\b" % v).search(all_text) != null
		if surface:
			need["bp_uv"] = true
		if need["bp_uv"] or affine > 0:
			need["bp_v_uv"] = true
		if need["bp_pos"] or surface:
			need["bp_v_pos"] = true

		var t: Array = []
		t.append("// %s - Terra material graph, generated: edit the graph, not this text" % BpGlsl.js_string(c.bp.get("name", "Material")))
		t.append("shader_type spatial;")
		if bake:
			t.append("// bake pass: the mesh unwrapped into UV space (row 0 = V 0), raw channels out (uView), no displacement")
		t.append("render_mode cull_back;" if surface and not bake else "render_mode unshaded, cull_disabled;")
		t.append("")
		t.append("#define uTime TIME")
		for i in c.tex_names.size():
			t.append("uniform sampler2D uTex%d : hint_default_white, filter_linear_mipmap, repeat_enable; // %s" % [i, c.tex_names[i]])
		for st in info["states"]:
			t.append("uniform float uState_%s = 0.0; // state \"%s\": amount 0..1" % [st["id"], st["name"]])
			t.append("uniform float uTrend_%s = 0.0; // > 0 rising, < 0 falling" % st["id"])
		if surface:
			t.append("uniform int uView : hint_range(0, 10) = 0; // 0 lit, 1 albedo, 2 normal, 3 roughness, 4 height, 5 water, 6 cover, 7 AO, 8 metallic, 9 porosity, 10 water depth")
		if bake:
			t.append("uniform vec3 uBakeWin = vec3(0.0, 0.0, 1.0); // the part of UV space being baked: corner, side")
		if surface and not bake:
			t.append("uniform sampler2D uReliefMap : hint_default_white, filter_linear, %s; // the surface height baked in UV space (row 0 = V 0)" % ("repeat_enable" if projection != null else "repeat_disable"))
			t.append("uniform vec4 uRelief = vec4(0.0, 0.05, 32.0, 1.0); // relief: mode (0 off, 1 offset, 2 steep, 3 POM, 4 relief mapping), metres per height unit, steps, self-shadow")
		if c.deform_used:
			t.append("uniform sampler2D uDeform : hint_default_black, filter_linear, repeat_disable; // R depth, G rim (m), B time pressed (s), A compaction")
			t.append("uniform vec4 uDeformInfo = vec4(0.00390625, 0.00390625, 4.0, 0.0); // texel size (UV), metres per UV unit, time now")
		t.append("")
		var decl := {
			"bp_v_uv": "varying vec2 bp_v_uv; // the mesh UV, V up (as in the graph)",
			"bp_v_pos": "varying vec3 bp_v_pos; // object space",
			"bp_v_normal": "varying vec3 bp_v_normal; // object space",
			"bp_v_normalv": "varying vec3 bp_v_normalv; // view space",
			"bp_v_viewdir": "varying vec3 bp_v_viewdir; // from the point to the eye, view space",
			"bp_v_color": "varying vec4 bp_v_color;",
			"bp_model_rot": "varying flat mat3 bp_model_rot; // model -> world rotation",
			"bp_uv": "varying vec2 bp_uv; // where the material is evaluated (set in fragment)",
			"bp_pos": "varying vec3 bp_pos;",
			"bp_frag_coord": "varying vec4 bp_frag_coord;",
		}
		for k in decl:
			if need[k]:
				t.append(decl[k])
		if geo:
			t.append("varying vec3 bp_v_posu; // the position before the displacement")
			for v in ["bp_fT", "bp_fB", "bp_fN", "bp_gT", "bp_gB", "bp_gN"]:
				t.append("varying vec3 %s; // the frames of the deformed ground (set in fragment)" % v)
		if projection != null:
			for v in ["bp_pT", "bp_pB", "bp_pN", "bp_mT", "bp_mB", "bp_mN"]:
				t.append("varying vec3 %s; // the projection plane / the mesh's UV frame (set in fragment)" % v)
		if affine > 0:
			t.append("varying vec3 bp_v_affine; // UV · w and w: their ratio interpolates linearly in screen space (affine mapping)")
		for v in info["varyings"]:
			t.append("varying %s %s;" % [BpMaterial.gl_name(v["type"]), v["name"]])
		for h in helpers:
			t.append("")
			t.append(h)
		# ---- вершинная стадия
		t.append("")
		t.append_array(_define_lines(v_defs))
		for code in v_code:
			t.append("")
			t.append(code)
		t.append("")
		t.append("void vertex() {")
		var starts := {
			"bp_v_uv": "  bp_v_uv = vec2(UV.x, 1.0 - UV.y);",
			"bp_v_pos": "  bp_v_pos = VERTEX;",
			"bp_v_normal": "  bp_v_normal = NORMAL;",
			"bp_v_normalv": "  bp_v_normalv = MODELVIEW_NORMAL_MATRIX * NORMAL;",
			"bp_v_viewdir": "  bp_v_viewdir = -(MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;",
			"bp_v_color": "  bp_v_color = COLOR;",
			"bp_model_rot": "  bp_model_rot = mat3(MODEL_MATRIX);",
		}
		for k in starts:
			if need[k]:
				t.append(starts[k])
		if geo:
			t.append("  bp_v_posu = VERTEX;")
		t.append_array(v_lines)
		if offset != "vec3(0.0)" and not bake:
			t.append("  VERTEX += %s;" % offset)
			if surface:
				t.append("  bp_v_pos = VERTEX; // displaced: pits and prints are where they are")
			if need["bp_v_viewdir"]:
				t.append("  bp_v_viewdir = -(MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;")
		if bake:
			# строка 0 цели рендера — это y = −1 (и в Forward+, и в Compatibility: замер 31.12); с «1 − 2V» карта лежала
			# вверх ногами: рельеф и плитки земли читались зеркально по V
			t.append("  vec2 bp_bake_uv = (bp_v_uv - uBakeWin.xy) / uBakeWin.z;")
			t.append("  POSITION = vec4(bp_bake_uv * 2.0 - 1.0, 0.0, 1.0); // unwrapped: row 0 = V 0")
			if need["bp_v_viewdir"]:
				# взгляд — отвесно на поверхность, где бы ни стояли меш и камера запекания (ворс, мох зависят от взгляда:
				# у земли, повёрнутой ребром к камере, стебли смазывались); производные — как у точки
				t.append("  bp_v_viewdir = mat3(MODELVIEW_MATRIX) * (NORMAL * 100.0 - VERTEX);")
		if raster["snap"] != null or affine > 0:
			t.append("  vec4 bp_clip = PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0));")
		if raster["snap"] != null and not bake:
			t.append("  // PS1-style vertex snapping to a %s × %s grid per clip-space unit" % [BpGlsl.js_string(raster["snap"][0]), BpGlsl.js_string(raster["snap"][1])])
			t.append("  vec2 bp_grid = vec2(%s, %s);" % [BpGlsl.f(raster["snap"][0]), BpGlsl.f(raster["snap"][1])])
			t.append("  bp_clip.xy = floor(bp_grid * bp_clip.xy / bp_clip.w) / bp_grid * bp_clip.w;")
			t.append("  POSITION = bp_clip;")
		if affine > 0:
			t.append("  bp_v_affine = vec3(bp_v_uv * bp_clip.w, bp_clip.w);")
		t.append("}")
		t.append_array(_undefine_lines(v_defs))
		# ---- фрагментная стадия
		t.append("")
		t.append_array(_define_lines(f_defs))
		if prelude != "":
			t.append("")
			t.append(prelude)
		for code in f_body:
			t.append("")
			t.append(code)
		t.append("")
		t.append("void fragment() {")
		if need["bp_frag_coord"]:
			t.append("  bp_frag_coord = FRAGCOORD;")
		if need["bp_uv"]:
			t.append("  bp_uv = %s;" % uv)
		if need["bp_pos"]:
			t.append("  bp_pos = bp_v_pos;")
		t.append_array(f_main)
		t.append("}")
		t.append_array(_undefine_lines(f_defs))
		return "\n".join(t) + "\n"

	## Производные и нормаль грани (сначала: однородный поток управления).
	func _godot_frame() -> Array:
		return [
			"  // derivatives first: the tangent frame per UV unit and the facet normal of the (displaced) geometry; the",
			"  // mesh normal is kept unless the displacement turned the face (pit walls)",
			"  vec3 dp1 = dFdx(bp_v_pos);",
			"  vec3 dp2 = dFdy(bp_v_pos);",
			"  vec2 du1 = dFdx(bp_v_uv);",
			"  vec2 du2 = dFdy(bp_v_uv);",
			"  vec3 vN = normalize(bp_v_normal);",
			"  vec3 nGeo = cross(dp1, dp2);",
			"  nGeo = dot(nGeo, nGeo) > 1e-24 ? normalize(nGeo) : vN;",
			"  if (dot(nGeo, vN) < 0.0) nGeo = -nGeo;",
			"  float turned = smoothstep(0.97, 0.8, dot(nGeo, vN));",
			"  vec3 baseN = normalize(mix(vN, nGeo, turned));",
		]

	## Проход запекания: каналы как есть в пространстве UV (высота без ограничения, нормаль касательная, OpenGL).
	func _godot_bake() -> Array:
		var frame := _godot_geo_frame() if info.get("geo_deform", false) else _godot_frame()
		if info.get("projection") != null:
			# the material's own UV square, unprojected (the relief's height bake): the planes are the UV frame
			frame.append_array(["  bp_pT = vec3(1.0, 0.0, 0.0);", "  bp_pB = vec3(0.0, 1.0, 0.0);", "  bp_pN = vec3(0.0, 0.0, 1.0);",
				"  bp_mT = vec3(1.0, 0.0, 0.0);", "  bp_mB = vec3(0.0, 1.0, 0.0);", "  bp_mN = vec3(0.0, 0.0, 1.0);"])
		return frame + [
			"  Surface s = bp_surface();",
			"  s.normal = normalize(mix(s.normal, vec3(0.0, 0.0, 1.0), turned));",
			"  vec3 b = vec3(s.height);",
			"  if (uView == 1) b = s.albedo;",
			"  else if (uView == 2) b = normalize(s.normal) * 0.5 + 0.5;",
			"  else if (uView == 3) b = vec3(s.roughness);",
			"  else if (uView == 7) b = vec3(s.ao);",
			"  else if (uView == 8) b = vec3(s.metallic);",
			"  else if (uView == 9) b = vec3(s.porosity);",
			"  else if (uView == 12) b = vec3(s.ao, s.roughness, s.metallic); // occlusion-roughness-metallic (glTF)",
			"  else if (uView == 11) b = mix(s.albedo * 12.92, 1.055 * pow(max(s.albedo, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), s.albedo)); // albedo in sRGB (PNG)",
			"  ALBEDO = b;",
		]

	## Поверхность -> выходы освещения Godot.
	func _godot_surface(mariner: bool) -> Array:
		var projection: Variant = info.get("projection")
		var geo: bool = info.get("geo_deform", false)
		if projection != null:
			return _godot_projected(projection, mariner) + _godot_outputs()
		var shadow: Array = []
		if mariner:
			shadow = [
				"      if (uRelief.w > 0.5 && dot(MAIN_LIGHT_DIRECTION, MAIN_LIGHT_DIRECTION) > 0.5) {",
				"        // the relief's own shadow from the sun: Mariner's MAIN_LIGHT_SHADOW darkens the first directional light only",
				"        vec3 Lo = normalize(toObj * (mat3(INV_VIEW_MATRIX) * MAIN_LIGHT_DIRECTION));",
				"        float ln = dot(Lo, Nn);",
				"        MAIN_LIGHT_SHADOW = ln <= 0.0 ? 0.0 : bp_relief_shadow(bp_uv, d, vec2(dot(Lo, T), dot(Lo, B)) * k * uRelief.y / max(ln, 0.05), du1, du2);",
				"      }",
			]
		var frame := _godot_frame()
		var tb := [
			"      vec3 T = (dp1 * du2.y - dp2 * du1.y) / det;",
			"      vec3 B = (dp2 * du1.x - dp1 * du2.x) / det;",
		]
		var fade := [
			"  // where the displacement turned the face (pit walls) the UV frame no longer lies along it: no bump there",
			"  s.normal = normalize(mix(s.normal, vec3(0.0, 0.0, 1.0), turned));",
		]
		var pos := "bp_v_pos"
		if geo:
			# the ground displaced by the deformation map: its normal per pixel from the map's slope, the UV frame from the
			# undisplaced mesh (geoFragment of the web)
			frame = _godot_geo_frame()
			tb = [
				"      vec3 T = (dq1 * du2.y - dq2 * du1.y) / det;",
				"      vec3 B = (dq2 * du1.x - dq1 * du2.x) / det;",
				"      T -= baseN * dot(T, baseN);",
				"      B -= baseN * dot(B, baseN);",
			]
			fade = [
				"  // on steep walls the UVs are squeezed into a line: the material's own bumps (measured in UV) fade out, per pixel",
				"  s.normal = normalize(mix(s.normal, bp_deform_normal(bp_v_uv, 1.0, 1.0, 1.0), smoothstep(0.97, 0.8, dot(baseN, vN))));",
			]
			pos = "bp_v_posu"
		return frame + [
			"  bool inBake = all(greaterThanEqual(bp_v_uv, vec2(0.0))) && all(lessThanEqual(bp_v_uv, vec2(1.0)));",
			"  if (uRelief.x > 0.5 && inBake) {",
			"    // relief: the view ray marched over the baked height in tangent space; the material is evaluated once,",
			"    // where it hits (BP_UV shifted)",
			"    float det = du1.x * du2.y - du1.y * du2.x;",
			"    if (abs(det) > 1e-14) {",
		] + tb + [
			"      vec3 Nn = baseN;",
			"      mat3 toObj = inverse(mat3(MODEL_MATRIX));",
			"      vec3 Vo = normalize(toObj * (mat3(INV_VIEW_MATRIX) * VIEW));",
			"      vec2 k = vec2(1.0 / max(dot(T, T), 1e-12), 1.0 / max(dot(B, B), 1e-12));",
			"      float vz = max(dot(Vo, Nn), 0.06);",
			"      vec2 dirUv = -vec2(dot(Vo, T), dot(Vo, B)) * k * uRelief.y / vz;",
			"      float d;",
			"      bp_uv = bp_parallax(bp_v_uv, dirUv, vz, du1, du2, d);",
		] + shadow + [
			"    }",
			"  }",
			"  Surface s = bp_surface();",
		] + fade + [
			"  vec3 nObj = bp_ts_to_obj(normalize(s.normal), baseN, %s, bp_v_uv);" % pos,
			"  vec3 wObj = bp_ts_to_obj(normalize(s.wnormal), baseN, %s, bp_v_uv);" % pos,
		] + _godot_outputs()

	## Projected material (Material Output → Projection): each plane gets its own UVs (object position / size), relief
	## (parallax along the plane over the relief bake, repeated) and normal; triplanar blends three planes by
	## |normal|^sharpness, biplanar the two most facing ones. Godot functions may not assign varyings, so every plane
	## is written out here (bp_plane of the web, inlined).
	func _godot_projected(p: Dictionary, mariner: bool) -> Array:
		var size := BpGlsl.f(p["size"])
		var out := _godot_frame() + [
			"  // the mesh's UV frame (the deformation map's prints)",
			"  float det = du1.x * du2.y - du1.y * du2.x;",
			"  vec3 mT = abs(det) > 1e-14 ? (dp1 * du2.y - dp2 * du1.y) / det : vec3(1.0, 0.0, 0.0);",
			"  vec3 mB = abs(det) > 1e-14 ? (dp2 * du1.x - dp1 * du2.x) / det : vec3(0.0, 1.0, 0.0);",
			"  bp_mN = baseN;",
			"  bp_mT = normalize(mT - baseN * dot(mT, baseN) + vec3(1e-7, 0.0, 0.0));",
			"  bp_mB = normalize(mB - baseN * dot(mB, baseN) - bp_mT * dot(mB, bp_mT) + vec3(0.0, 1e-7, 0.0));",
			"  vec3 a = abs(baseN);",
			"  vec3 sg = vec3(baseN.x < 0.0 ? -1.0 : 1.0, baseN.y < 0.0 ? -1.0 : 1.0, baseN.z < 0.0 ? -1.0 : 1.0);",
			"  mat3 toObj = inverse(mat3(MODEL_MATRIX));",
			"  vec3 Vo = normalize(toObj * (mat3(INV_VIEW_MATRIX) * VIEW));",
			"  vec3 Lo = vec3(0.0, 1.0, 0.0);",
		]
		if mariner:
			out.append("  if (dot(MAIN_LIGHT_DIRECTION, MAIN_LIGHT_DIRECTION) > 0.5) Lo = normalize(toObj * (mat3(INV_VIEW_MATRIX) * MAIN_LIGHT_DIRECTION));")
		var planes: Array = []
		if p["mode"] == "triplanar":
			out.append_array([
				"  vec3 w = pow(a, vec3(%s));" % BpGlsl.f(p["sharpness"]),
				"  w /= w.x + w.y + w.z;",
			])
			planes = [["0", "sg.x"], ["1", "sg.y"], ["2", "sg.z"]]
		else:
			out.append_array([
				"  // the most and the least facing axes; the middle one is the other",
				"  int ma = a.x > a.y && a.x > a.z ? 0 : a.y > a.z ? 1 : 2;",
				"  int mi = a.x < a.y && a.x < a.z ? 0 : a.y < a.z ? 1 : 2;",
				"  int me = 3 - mi - ma;",
				"  vec2 w = vec2(a[ma], a[me]);",
				"  w = clamp((w - 0.5773) / (1.0 - 0.5773), 0.0, 1.0);",
				"  w = pow(w, vec2(%s));" % BpGlsl.f(p["sharpness"] / 4.0),
				"  w /= max(w.x + w.y, 1e-6);",
			])
			planes = [["ma", "sg[ma]"], ["me", "sg[me]"]]
		for i in planes.size():
			var ax: String = planes[i][0]
			var sgn: String = planes[i][1]
			out.append_array([
				"  // plane %d" % i,
				"  Surface s%d;" % i,
				"  vec3 n%d;" % i,
				"  vec3 w%d;" % i,
				"  float h%d = 1.0;" % i,
				"  {",
				"    int axis = %s;" % ax,
				"    float sgp = %s;" % sgn,
				"    if (axis == 0) { bp_pT = vec3(0.0, 0.0, -sgp); bp_pB = vec3(0.0, 1.0, 0.0); bp_pN = vec3(sgp, 0.0, 0.0); }",
				"    else if (axis == 1) { bp_pT = vec3(1.0, 0.0, 0.0); bp_pB = vec3(0.0, 0.0, -sgp); bp_pN = vec3(0.0, sgp, 0.0); }",
				"    else { bp_pT = vec3(sgp, 0.0, 0.0); bp_pB = vec3(0.0, 1.0, 0.0); bp_pN = vec3(0.0, 0.0, sgp); }",
				"    // the object's origin at the middle of the UV square",
				"    vec2 uv = vec2(dot(bp_v_pos, bp_pT), dot(bp_v_pos, bp_pB)) / %s + 0.5;" % size,
				"    vec2 g1 = vec2(dot(dp1, bp_pT), dot(dp1, bp_pB)) / %s;" % size,
				"    vec2 g2 = vec2(dot(dp2, bp_pT), dot(dp2, bp_pB)) / %s;" % size,
				"    bp_uv = uv;",
				"    if (uRelief.x > 0.5) {",
				"      // parallax along the plane, over the relief bake (the material's UV square, repeated)",
				"      float vz = max(dot(Vo, baseN), 0.06);",
				"      vec2 dirUv = -vec2(dot(Vo, bp_pT), dot(Vo, bp_pB)) / %s * uRelief.y / vz;" % size,
				"      float d;",
				"      bp_uv = bp_parallax(uv, dirUv, vz, g1, g2, d);",
				"      float ln = dot(Lo, baseN);",
				"      if (uRelief.w > 0.5) h%d = ln <= 0.0 ? 0.0 : bp_relief_shadow(bp_uv, d, vec2(dot(Lo, bp_pT), dot(Lo, bp_pB)) / %s * uRelief.y / max(ln, 0.05), g1, g2);" % [i, size],
				"    }",
				"    s%d = bp_surface();" % i,
				"    n%d = normalize(bp_pT * s%d.normal.x + bp_pB * s%d.normal.y + baseN * s%d.normal.z);" % [i, i, i, i],
				"    w%d = normalize(bp_pT * s%d.wnormal.x + bp_pB * s%d.wnormal.y + baseN * s%d.wnormal.z);" % [i, i, i, i],
				"  }",
			])
		if p["mode"] == "triplanar":
			out.append_array([
				"  Surface s = bp_surf_mix(bp_surf_mix(s0, s1, w.y / max(w.x + w.y, 1e-6)), s2, w.z);",
				"  vec3 nObj = normalize(n0 * w.x + n1 * w.y + n2 * w.z);",
				"  vec3 wObj = normalize(w0 * w.x + w1 * w.y + w2 * w.z);",
				"  float bp_shadow = dot(vec3(h0, h1, h2), w);",
			])
		else:
			out.append_array([
				"  Surface s = bp_surf_mix(s0, s1, w.y);",
				"  vec3 nObj = normalize(n0 * w.x + n1 * w.y);",
				"  vec3 wObj = normalize(w0 * w.x + w1 * w.y);",
				"  float bp_shadow = h0 * w.x + h1 * w.y;",
			])
		if mariner:
			out.append("  if (uRelief.x > 0.5 && uRelief.w > 0.5) MAIN_LIGHT_SHADOW = bp_shadow;")
		out.append_array([
			"  // where the displacement turned the face (pit walls) the planes' bumps would lie across it: none there",
			"  nObj = normalize(mix(nObj, baseN, turned));",
		])
		return out

	## The frame of the ground displaced by the deformation map (geoFragment of the web).
	func _godot_geo_frame() -> Array:
		var scale := BpGlsl.f(info.get("geo_scale", 1.0))
		return [
			"  vec3 dp1 = dFdx(bp_v_pos);",
			"  vec3 dp2 = dFdy(bp_v_pos);",
			"  vec2 du1 = dFdx(bp_v_uv);",
			"  vec2 du2 = dFdy(bp_v_uv);",
			"  vec3 vN = normalize(bp_v_normal);",
			"  vec3 dq1 = dFdx(bp_v_posu);",
			"  vec3 dq2 = dFdy(bp_v_posu);",
			"  float turned = 0.0;",
			"  // the ground's normal per pixel: the slope of the deformation map (× %s, as the vertices move) along the" % scale,
			"  // UV directions of the undisplaced mesh",
			"  vec3 baseN = vN;",
			"  float det0 = du1.x * du2.y - du1.y * du2.x;",
			"  if (abs(det0) > 1e-14) {",
			"    vec3 T0 = (dq1 * du2.y - dq2 * du1.y) / det0;",
			"    vec3 B0 = (dq2 * du1.x - dq1 * du2.x) / det0;",
			"    vec2 tx = uDeformInfo.xy;",
			"    vec2 g = vec2(bp_deform_h(bp_v_uv + vec2(tx.x, 0.0), 1.0, 1.0) - bp_deform_h(bp_v_uv - vec2(tx.x, 0.0), 1.0, 1.0),",
			"                  bp_deform_h(bp_v_uv + vec2(0.0, tx.y), 1.0, 1.0) - bp_deform_h(bp_v_uv - vec2(0.0, tx.y), 1.0, 1.0)) / (2.0 * tx) * %s;" % scale,
			"    float lt = length(T0);",
			"    float lb = length(B0);",
			"    if (lt > 1e-12 && lb > 1e-12) baseN = normalize(vN - T0 / lt * (g.x / lt) - B0 / lb * (g.y / lb));",
			"  }",
			"  vec3 fT;",
			"  vec3 fB;",
			"  bp_cotangent(vN, dq1, dq2, du1, du2, fT, fB);",
			"  bp_fT = fT;",
			"  bp_fB = fB;",
			"  bp_fN = vN;",
			"  vec3 gT;",
			"  vec3 gB;",
			"  bp_cotangent(baseN, dq1, dq2, du1, du2, gT, gB);",
			"  bp_gT = gT;",
			"  bp_gB = gB;",
			"  bp_gN = baseN;",
		]

	## Поверхность (s, nObj, wObj) -> выходы освещения Godot.
	func _godot_outputs() -> Array:
		return [
			"  vec3 N = normalize(mat3(VIEW_MATRIX) * (MODEL_NORMAL_MATRIX * nObj));",
			"  vec3 Nw = normalize(mat3(VIEW_MATRIX) * (MODEL_NORMAL_MATRIX * wObj));",
			"  // standing water (approximation of the web's bp_water): the bottom seen through the water, absorbed by the",
			"  // silt on the way down and up (Clarity, m), under a smooth dielectric surface (F0 0.02) with its own normal",
			"  float cover = clamp(s.water, 0.0, 1.0) * smoothstep(0.0, 0.002, s.depth);",
			"  float ndv = max(dot(Nw, VIEW), 0.0001);",
			"  vec3 T = exp(-vec3(0.8, 1.0, 1.35) / max(s.clarity, 0.001) * s.depth * (1.0 + 1.0 / max(ndv, 0.2)));",
			"  ALBEDO = mix(s.albedo, s.albedo * T + s.murk * (1.0 - T), cover);",
			"  NORMAL = normalize(mix(N, Nw, cover));",
			"  ROUGHNESS = mix(clamp(s.roughness, 0.03, 1.0), 0.074, cover);",
			"  METALLIC = mix(clamp(s.metallic, 0.0, 1.0), 0.0, cover);",
			"  // the web's F0 is 0.08 · specular, Godot's 0.16 · SPECULAR²",
			"  SPECULAR = mix(sqrt(0.5 * clamp(s.specular, 0.0, 1.0)), 0.3536, cover);",
			"  AO = clamp(s.ao, 0.0, 1.0);",
			"  EMISSION = s.emission;",
			"  if (uView > 0) {",
			"    // a channel of the surface instead of the lit material (the preview sets a linear tonemap for it)",
			"    vec3 c = vec3(s.height);",
			"    if (uView == 1) c = s.albedo;",
			"    else if (uView == 2) c = normalize(mat3(INV_VIEW_MATRIX) * N) * 0.5 + 0.5;",
			"    else if (uView == 3) c = vec3(s.roughness);",
			"    else if (uView == 4) c = vec3(clamp(s.height, 0.0, 1.0));",
			"    else if (uView == 5) c = vec3(s.water) * vec3(0.3, 0.6, 1.0);",
			"    else if (uView == 6) c = vec3(s.cover);",
			"    else if (uView == 7) c = vec3(s.ao);",
			"    else if (uView == 8) c = vec3(s.metallic);",
			"    else if (uView == 9) c = vec3(s.porosity);",
			"    else if (uView == 10) c = vec3(clamp(s.depth * 10.0, 0.0, 1.0)) * vec3(0.3, 0.6, 1.0);",
			"    // data channels show their raw values on the (sRGB) screen; the albedo is colour already",
			"    if (uView != 1) c = mix(c / 12.92, pow((max(c, vec3(0.0)) + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));",
			"    ALBEDO = vec3(0.0);",
			"    ROUGHNESS = 1.0;",
			"    METALLIC = 0.0;",
			"    SPECULAR = 0.0;",
			"    AO = 1.0;",
			"    EMISSION = c;",
			"  }",
		]

	## Имена веба, которые встречаются в тексте стадии (с зависимостями), -> их значения в Godot.
	func _defines(stage: String, text: String) -> Dictionary:
		var frag := stage == "fragment"
		var table := {
			"BP_UVWT": "vec4(BP_UV, 0.0, 0.0)",
			"BP_NORMALW": "normalize(bp_model_rot * BP_NORMAL)",
			"BP_UV": "bp_uv" if frag else "bp_v_uv",
			"BP_POS": "bp_pos" if frag else "bp_v_pos",
			"BP_NORMAL": "bp_v_normal",
			"BP_NORMALV": "bp_v_normalv",
			"BP_VIEWDIR": "bp_v_viewdir",
			"BP_VCOLOR": "bp_v_color",
			"uModelRot": "bp_model_rot",
		}
		if frag:
			table.merge({"vUV": "bp_v_uv", "vPos": "bp_v_pos", "vNormal": "bp_v_normal"})
		else:
			table.merge({"aUV": "bp_v_uv", "aPos": "bp_v_pos", "aNormal": "bp_v_normal"})
		var out := {}
		var scan := text
		for k in table:
			if RegEx.create_from_string("\\b%s\\b" % k).search(scan) != null:
				out[k] = table[k]
				scan += "\n" + table[k]
		return out

	func _define_lines(defs: Dictionary) -> Array:
		var out: Array = []
		for k in defs:
			out.append("#define %s %s" % [k, defs[k]])
		return out

	func _undefine_lines(defs: Dictionary) -> Array:
		var out: Array = []
		for k in defs:
			out.append("#undef " + k)
		return out
