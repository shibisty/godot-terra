@tool
class_name BpParticles
extends RefCounted
## Семейство графов «система частиц»: граф - один эмиттер (события частиц и модули), компилируется в класс
## GDScript, который запускает `BpParticleWorld`.
##
##     var registry := BpParticles.registry()
##     var result := BpParticles.compile(graph, registry)   # { code, diagnostics }
##     var world := BpParticleWorld.new(registry)
##     world.load(project)                                  # проект: { name, emitters: [{ id, name, enabled, blueprint }], scene }
##     world.step(1.0 / 60.0)
##
## Порт packages/particles из blueprintsjs (MIT): те же узлы (`BpParticlesNodes`) и общие узлы сценариев
## (`SHARED_BUILTINS`, `BpScriptNodes`), те же правила графа (вид - всегда компонент, переменные).

const TYPE := "particles"

## Общие узлы сценариев, доступные в графах частиц (как в вебе).
const SHARED_BUILTINS := [
	"flow.branch", "flow.sequence", "flow.doOnce", "flow.switch",
	"data.string", "data.number", "data.boolean", "var.get", "var.set",
	"math.op", "logic.compare", "logic.and", "logic.or", "logic.not",
	"convert.number", "convert.string", "string.concat", "debug.log", "code.js", "code.expression",
]

static var _nodes: Array = []


## Узлы семейства: частицы, затем общие (с графом `script` и `particles`).
static func nodes() -> Array:
	if _nodes.is_empty():
		BpScriptNodes.random_expr = "ctx.P.random()"
		_nodes = BpParticlesNodes.create()
		for d in BpScriptNodes.create(["script", TYPE]):
			if SHARED_BUILTINS.has(d["type"]):
				_nodes.append(d)
	return _nodes


static func is_particles(bp: Dictionary) -> bool:
	return bp.get("type") == TYPE


static func plugin() -> Dictionary:
	return {
		"name": "particles",
		"graphTypes": [{"type": TYPE, "title": "Particle system", "description": "An emitter: events and modules compiled to GDScript"}],
		"categories": BpParticlesNodes.CATEGORIES,
		"nodes": nodes(),
		"normalize": func(bp: Dictionary, raw: Dictionary) -> void:
			if not is_particles(bp):
				return
			bp["kind"] = "component" if raw.get("kind") == "component" else "global"
			bp["enabled"] = raw.get("enabled") != false
			var vars: Array = []
			for v in (raw.get("variables") if raw.get("variables") is Array else []):
				if not (v is Dictionary) or not (v.get("id") is String) or v["id"] == "":
					continue
				var nv := {"id": v["id"], "name": str(v.get("name", v["id"])) if str(v.get("name", "")) != "" else v["id"], "type": v.get("type", "any") if v.get("type") else "any"}
				if v.has("default") and v["default"] != null:
					nv["default"] = v["default"]
				vars.append(nv)
			bp["variables"] = vars,
		"validate": func(bp: Dictionary, registry: BpRegistry) -> Array:
			return validate(bp, registry) if is_particles(bp) else [],
		"diagnose": func(bp: Dictionary, registry: BpRegistry) -> Array:
			return compile(bp, registry)["diagnostics"] if is_particles(bp) else [],
	}


## Реестр: плагин частиц, затем плагин сценариев (типы пинов, правило проводов).
static func registry(extra: Array = []) -> BpRegistry:
	return BpRegistry.new(extra, [plugin(), BpScriptNodes.plugin()])


## Новый граф-эмиттер.
static func create(graph_name: String, registry: BpRegistry = null) -> Dictionary:
	return BpSchema.create_blueprint({"name": graph_name, "type": TYPE}, registry if registry != null else BpParticles.registry())


## Компилирует граф эмиттера в класс GDScript (вид - всегда компонент, как `compileParticles` веба).
## options: comments, title (как у `BpScript.compile`).
static func compile(bp: Dictionary, registry: BpRegistry, options: Dictionary = {}) -> Dictionary:
	var o := options.duplicate()
	o["kind"] = "component"
	var r := BpScript.compile(bp, registry, o)
	if options.get("batch", true):
		r["code"] += "\n\n" + update_loop(r["handlers"])
	return r


## Метод `_particles_update(__S, __dt)` - цикл обновления частиц эмиттера (как в `BpParticleEmitter.step`: возраст,
## сброс ускорения, смерть по возрасту, обработчики «Обновление частицы», затем «При смерти»), где тела обработчиков
## обновления вставлены прямо в цикл, а атрибуты читаются из локальных ссылок на массивы - без вызова на частицу.
## Тот же порядок операций, поэтому те же частицы.
static func update_loop(handlers: Array) -> String:
	var re := RegEx.create_from_string("__S\\.([A-Za-z_][A-Za-z0-9_]*)\\[")
	var used := {"age": true, "life": true, "dead": true, "ax": true, "ay": true, "az": true}
	var bodies: Array = []
	var deaths: Array = []
	for h in handlers:
		if h["kind"] == "update":
			var body: String = h["body"]
			for m in re.search_all(body):
				if BpParticleSet.ATTRS.has(m.get_string(1)):
					used[m.get_string(1)] = true
			body = re.sub(body, "__a_$1[", true)
			# комментарии узлов остаются в самом обработчике (в коде они - по разу на узел, как в вебе)
			body = "\n".join(Array(body.split("\n")).filter(func(l: String) -> bool: return not l.strip_edges().begins_with("# ")))
			bodies.append("if true:\n" + BpScript.body(body))
		elif h["kind"] == "death":
			deaths.append("%s(__S, __i, __dt)" % h["name"])
	var lines: Array = ["var __i = 0"]
	for a in BpParticleSet.ATTRS:
		if used.has(a):
			lines.append("var __a_%s: PackedFloat32Array = __S.%s" % [a, a])
	var loop: Array = [
		"__a_age[__i] += __dt", "__a_ax[__i] = 0", "__a_ay[__i] = 0", "__a_az[__i] = 0",
		"if __a_age[__i] >= __a_life[__i]:", "\t__a_dead[__i] = 1",
	]
	if not bodies.is_empty():
		loop.append("else:")
		loop.append(BpScript.block(BpScript.join(bodies)))
	if not deaths.is_empty():
		loop.append("if __a_dead[__i] > 0:")
		loop.append(BpScript.block(BpScript.join(deaths)))
	loop.append("__i += 1")
	lines.append("while __i < __S.count:\n" + BpScript.block(BpScript.join(loop)))
	return "func _particles_update(__S, __dt):\n" + BpScript.block(BpScript.join(lines)) + "\n"


## Проблемы сценария сверх структурных (`validateScript` веба без селекторов страниц): неизвестные переменные,
## нет ни одного события.
static func validate(bp: Dictionary, registry: BpRegistry) -> Array:
	var out: Array = []
	var vars := {}
	for v in bp.get("variables", []):
		vars[v["id"]] = true
	var events := 0
	for n in bp.get("nodes", []):
		var def: Variant = registry.get_def(n["type"])
		if def == null:
			continue
		if def.get("event", false) and not n.get("disabled", false):
			events += 1
		var props := registry.props_of(n)
		for p in def.get("props", []):
			var v: Variant = props.get(p["id"])
			if p["type"] == "variable" and v != null and str(v) != "" and not vars.has(str(v)):
				out.append({"severity": "error", "code": "unknown-variable", "message": "Unknown variable \"%s\"" % v, "args": [str(v)], "nodeId": n["id"], "pinId": p["id"]})
	if not bp.get("nodes", []).is_empty() and events == 0:
		out.append({"severity": "warning", "code": "no-events", "message": "The blueprint has no event node, so nothing will ever run"})
	return out
