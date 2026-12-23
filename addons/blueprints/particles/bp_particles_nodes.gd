@tool
class_name BpParticlesNodes
extends RefCounted
## Узлы систем частиц. Порт packages/particles/src/nodes.ts из blueprintsjs (MIT): те же типы, пины, настройки,
## описания и тот же код узлов - на GDScript.
##
## Соглашения кода (среда выполнения - `BpParticleEmitter`, `BpParticleWorld`, `BpParticleLib`):
##  - `ctx.E` - эмиттер, `ctx.W` - мир, `ctx.P` - помощники (`parse_color`, `gradient`, `curve`, `simplex3`…);
##  - события частиц - методы `_ev_<id>(__S, __i, __dt)`; внутри атрибуты частицы - `__S.<attr>[__i]`;
##  - градиенты и кривые разбираются один раз в таблицы (состояние графа).
## Отличия записи от веба: `Math.random()` - `ctx.P.random()` (тот же порядок вызовов; с семенем - тот же ряд, что
## у веба с mulberry32), функции-обёртки `(function () {…})()` - блоки `if true:`, `return` внутри них - ветвлением,
## цепочки присваиваний `a = b = x` - двумя строками.

const GRAPH := "particles"

## Цвета категорий.
const CATEGORY_COLORS := {
	"events": "#b33", "emitter": "#7a4fc9", "spawn": "#2f7d4a", "update": "#2a6aa8",
	"render": "#b0662a", "sph": "#1f8a8a", "data": "#555d6b", "math": "#555d6b",
}

## Категории палитры по порядку.
const CATEGORIES := [
	{"id": "ps.events", "title": "Particle events", "color": "#b33"},
	{"id": "ps.emitter", "title": "Emitter", "color": "#7a4fc9"},
	{"id": "ps.sph", "title": "SPH", "color": "#1f8a8a"},
	{"id": "ps.spawn", "title": "Initialize", "color": "#2f7d4a"},
	{"id": "ps.update", "title": "Update", "color": "#2a6aa8"},
	{"id": "ps.render", "title": "Render", "color": "#b0662a"},
	{"id": "ps.data", "title": "Attributes", "color": "#555d6b"},
	{"id": "ps.math", "title": "Functions", "color": "#555d6b"},
]

## Текстуры частиц: id, подпись, файл листа (нет - процедурная), колонки и строки листа.
const TEXTURES := [
	{"id": "soft", "label": "Soft dot", "cols": 1, "rows": 1},
	{"id": "glow", "label": "Glow", "cols": 1, "rows": 1},
	{"id": "hard", "label": "Disc", "cols": 1, "rows": 1},
	{"id": "ring", "label": "Ring (shock wave)", "cols": 1, "rows": 1},
	{"id": "star", "label": "Star / glint", "cols": 1, "rows": 1},
	{"id": "smoke", "label": "Smoke (procedural)", "cols": 1, "rows": 1},
	{"id": "square", "label": "Square", "cols": 1, "rows": 1},
	{"id": "flame_round", "label": "Flame, round (10×5)", "file": "flame_round.png", "cols": 10, "rows": 5},
	{"id": "flame", "label": "Flame (6×6)", "file": "flame.png", "cols": 6, "rows": 6},
	{"id": "smoke_puff", "label": "Smoke puffs (5×5)", "file": "smoke_puff.png", "cols": 5, "rows": 5},
	{"id": "dust_puff", "label": "Dust (2×2)", "file": "dust_puff.png", "cols": 2, "rows": 2},
	{"id": "debris", "label": "Debris (2×2)", "file": "debris.png", "cols": 2, "rows": 2},
	{"id": "tiny_stones", "label": "Pebbles (2×2)", "file": "tiny_stones.png", "cols": 2, "rows": 2},
	{"id": "round_soft", "label": "Soft disc (Unity)", "file": "round_soft.png", "cols": 1, "rows": 1},
	{"id": "spark", "label": "Spark", "file": "spark.png", "cols": 1, "rows": 1},
	{"id": "dust_mote", "label": "Dust mote", "file": "dust_mote.png", "cols": 1, "rows": 1},
	{"id": "flash", "label": "Flash", "file": "flash.png", "cols": 1, "rows": 1},
	{"id": "lightning", "label": "Lightning", "file": "lightning.png", "cols": 1, "rows": 1},
]

const ATTR_OPTIONS := ["px", "py", "pz", "vx", "vy", "vz", "size", "r", "g", "b", "a", "rot", "rotv", "temp", "fuel", "life", "age", "mass", "frame", "c1", "c2"]
const CURVES := ["linear", "inverse", "easeIn", "easeOut", "easeInOut", "smoothstep", "bell", "fadeInOut", "sqrt", "grow", "shrink", "custom"]
const FUNCS := ["sin", "cos", "abs", "sqrt", "floor", "fract", "exp", "log", "negate", "oneMinus", "saturate", "square"]

const EXEC_IN := {"id": "exec", "type": "exec"}
const THEN := {"id": "then", "type": "exec"}

## Описания узлов (английские, как `EN_DESC` веба); перевод - `desc.<type>` в локали.
const EN_DESC := {
	"ps.rate": "How many particles are born per second. Can be called every frame to change the rate over time.",
	"ps.rateDistance": "Particles per metre the emitter travels (rocket smoke, dust behind a runner). A still emitter emits nothing.",
	"ps.burst": "A burst of particles at a moment of the cycle; can repeat (cycles, interval).",
	"ps.emitNow": "Emits N particles from the emitter shape right now.",
	"ps.shape": "Emission shape: point, sphere, hemisphere, cone (along +Y), circle, disc, edge, box. The start speed points along the shape direction.",
	"ps.transform": "Emitter position and rotation (degrees). The cone points up (+Y) by default.",
	"ps.position": "Moves the emitter (for example in \"Every frame\", by a sine of time).",
	"ps.collision": "Ground plane: bounce, friction, lifetime lost per hit, kill on hit. Fires the \"On particle collision\" event.",
	"ps.sphereCollider": "Adds a sphere the particles collide with (bounce settings come from \"Collision\").",
	"ps.bounds": "A box the particles cannot leave (walls reflect with damping and friction) — a container for SPH fluid.",
	"ps.fillBox": "Creates particles on a lattice inside a box (initial fluid volume, dam break). For SPH use the solver spacing.",
	"ps.fillCylinder": "Particles on a lattice inside a vertical cylinder (\"Shell\" > 0 — only the surface and the top: fewer particles, smoother). With the \"sphere\" or \"surface\" render mode and no forces it becomes a static prop: candle wax, torch handle, basket.",
	"ps.renderer": "Mode (billboard, stretched, horizontal, vertical, sphere; fluid — screen-space fluid surface; surface — smooth opaque surface of the fluid colour lit by the point light: wax, clay), blending, texture and sprite-sheet animation.",
	"ps.trails": "Ribbons behind the particles: number of points, width at the head and the tail, tail alpha.",
	"ps.spriteFrame": "Sprite-sheet frame for the \"attr\" sheet animation mode.",
	"ps.waterSurface": "A water plane at \"Base Y\": reflections, Fresnel, highlight, light chop. Rings on it come from the \"Ripple on water\" block — thousands of them (a height map in the \"Ripple area\" square around the origin).",
	"ps.pointLight": "A warm flickering point light of a flame: lights particles in the \"sphere\" and \"surface\" modes (wax, handle, basket). One per scene.",
	"ps.setLifetime": "Random lifetime between min and max (seconds).",
	"ps.setSize": "Start size (m), random between min and max. \"Size over lifetime\" multiplies this value.",
	"ps.setColor": "Start colour (#rrggbb or #rrggbbaa). With a second colour — random between them. Intensity > 1 gives HDR glow for bloom.",
	"ps.setVelocity": "Sets or adds velocity (m/s).",
	"ps.randomVelocity": "Velocity in a random direction (sphere, with an upward bias 0..1).",
	"ps.setRotation": "Start angle (degrees) and angular velocity (deg/s), random in the ranges.",
	"ps.setTemperature": "Particle temperature in kelvins (for SPH fire and colour by temperature).",
	"ps.setFuel": "How much fuel the particle carries: burning above the ignition point it releases heat.",
	"ps.setPosition": "Offsets or sets the particle position.",
	"ps.setAttribute": "Any particle attribute: set / add / multiply / min / max. c1, c2 are free custom values.",
	"ps.orbitalVelocity": "Tangential velocity around the Y axis through the centre (a galactic disc, as in Galaxy Engine). \"kepler\": v = √(GM/r), \"constant\": v = GM, \"rigid\": v = GM·r.",
	"ps.splashVelocity": "Splash crown: the radial velocity follows the current particle direction (the \"circle\" shape), the vertical one is a random share of \"Up speed\" modulated by cos(N·θ) — N lobes of the crown. Lower on the wall means slower, so the burst lines up into a continuous sheet.",
	"ps.gravity": "Downward acceleration g × modifier (Gravity Modifier). A negative modifier pulls up.",
	"ps.force": "Constant acceleration (m/s²), e.g. wind or lift.",
	"ps.drag": "Damps the velocity: v *= 1 − k·dt.",
	"ps.noise": "Divergence-free curl noise (the Noise module): strength, frequency, scroll speed. The \"velocity\" mode moves particles directly.",
	"ps.vortex": "Swirl around a vertical axis (tornado, galaxy) plus a pull toward the axis.",
	"ps.attractor": "Pull toward a point (negative strength repels). Falloff: none, linear, 1/r² (as in Galaxy Engine). The kill radius removes particles near the centre.",
	"ps.limitVelocity": "Damps the velocity above a limit (Dampen 0..1).",
	"ps.sizeOverLife": "size = start size × lerp(from, to, curve(age)). \"custom\" curve: \"0:0, 0.2:1, 1:0\".",
	"ps.colorOverLife": "Gradient of \"position:colour\" pairs separated by commas; alpha via #rrggbbaa; \"*4\" after a colour is HDR brightness. Multiplied by the start colour.",
	"ps.alphaOverLife": "Alpha over lifetime: share of the life to fade in and to fade out.",
	"ps.colorBySpeed": "Gradient by particle speed (foam on fast water, white-hot sparks).",
	"ps.colorByTemperature": "Fire → smoke: \"blackbody\" — black-body colour of the temperature (K) × intensity, mixed with the smoke colour by heat; \"gradient\" — your gradient over the normalised temperature.",
	"ps.addHeat": "Adds temperature per second (ignition near a source, glowing lava).",
	"ps.kill": "The particle dies this frame (\"On particle death\" fires).",
	"ps.subEmit": "Emits particles of another emitter (by name) at this particle position. Inherit velocity 0..1, chance 0..1.",
	"ps.ringWave": "Moves the particle vertically: a damped circular wave from the centre, starting at \"Start\" of every \"Period\" (emitter time). For a particle water surface under a drop.",
	"ps.ripple": "Starts a ring wave on the \"Water surface\" at the particle position (usually in \"On particle collision\"). Chance 0..1 — so that not every particle makes one.",
	"ps.flicker": "Living light flicker: alpha and size oscillate with noise over time (each particle has its own phase). For glows around fire.",
	"ps.getPosition": "Position of the current particle.",
	"ps.getVelocity": "Velocity and speed of the current particle.",
	"ps.getAge": "Normalised age (0..1), age and lifetime of the current particle.",
	"ps.getThermo": "Temperature, fuel, SPH density and pressure of the current particle.",
	"ps.getAttribute": "Any attribute of the current particle.",
	"ps.time": "Emitter time, time step and scene time.",
	"ps.emitterPosition": "Current position of the emitter.",
	"ps.random": "A fresh random number between min and max every time it is evaluated.",
	"ps.curve": "Evaluates a curve at t (0..1).",
	"ps.lerp": "Linear interpolation a + (b − a)·t.",
	"ps.remap": "Maps a value from one range to another (optionally clamped).",
	"ps.func": "A math function of x: sin, cos, abs, sqrt, floor, fract, exp, log, negate, 1 − x, saturate, square.",
	"ps.clamp": "Limits a value to [min, max].",
	"ps.noise3": "3D simplex noise (−1..1).",
	"ps.chance": "True with the given probability.",
}


# ------------------------------------------------------------------------------- сборка

static func _n(id: String, label: String, def: float) -> Dictionary:
	return {"id": id, "type": "number", "label": label, "default": def}


static func _b(id: String, label: String, def: bool) -> Dictionary:
	return {"id": id, "type": "boolean", "label": label, "default": def}


static func _s(id: String, label: String, def: String) -> Dictionary:
	return {"id": id, "type": "string", "label": label, "default": def}


static func _sel(id: String, label: String, options: Array, def: String) -> Dictionary:
	return {"id": id, "type": "select", "label": label, "default": def, "options": options.map(func(v: String) -> Dictionary: return {"value": v})}


static func _base(type: String, category: String, title: String, color: String, extra: Dictionary) -> Dictionary:
	var d := {"type": type, "category": category, "title": title, "color": color, "graph": GRAPH}
	for k in ["description", "keywords", "props"]:
		if extra.has(k):
			d[k] = extra[k]
	if not d.has("description") and EN_DESC.has(type):
		d["description"] = EN_DESC[type]
	return d


## Блок исполнения: exec -> код -> then.
static func _action(type: String, category: String, title: String, color: String, inputs: Array, code: Callable, extra: Dictionary = {}) -> Dictionary:
	var d := _base(type, category, title, color, extra)
	d["ports"] = {"inputs": [EXEC_IN] + inputs, "outputs": [THEN] + extra.get("outputs", [])}
	d["compile"] = func(c: BpScriptContext) -> String: return BpScript.join([code.call(c), c.next("then")])
	return d


## Чистый блок: входы -> выражения выходов.
static func _pure(type: String, category: String, title: String, color: String, inputs: Array, outputs: Array, expr: Callable, extra: Dictionary = {}) -> Dictionary:
	var d := _base(type, category, title, color, extra)
	d["ports"] = {"inputs": inputs, "outputs": outputs}
	d["compile"] = func(c: BpScriptContext) -> Dictionary: return {"outputs": expr.call(c)}
	return d


static func _event(type: String, kind: String, title: String, description: String) -> Dictionary:
	return {
		"type": type, "category": "ps.events", "title": title, "description": description, "event": true, "order": 0, "icon": "◆",
		"color": CATEGORY_COLORS["events"], "graph": GRAPH,
		"ports": {"inputs": [], "outputs": [{"id": "then", "type": "exec"}]},
		"compile": func(c: BpScriptContext) -> String:
			return "ctx.E.on(%s, %s)" % [BpScript.lit(kind), c.handler("__S, __i, __dt", c.next("then"), kind)],
	}


## Атрибут текущей частицы.
static func P_(a: String) -> String:
	return "__S.%s[__i]" % a


## Случайное между входами `a` и `b` (как `rnd` веба: a + random·(b − a)).
static func rnd(c: BpScriptContext, a: String, b: String) -> String:
	return "(%s + ctx.P.random() * (%s - %s))" % [c.inp(a), c.inp(b), c.inp(a)]


## Нормированный возраст частицы.
static func nage() -> String:
	return "(%s / %s)" % [P_("age"), P_("life")]


static func _scope(lines: Array) -> String:
	return "if true:\n" + BpScript.block(BpScript.join(lines))


static func _f(x: float, digits: int) -> String:
	return ("%." + str(digits) + "f") % x


static func _truthy(v: Variant) -> bool:
	if v == null:
		return false
	if v is bool:
		return v
	if v is float or v is int:
		return v != 0
	if v is String:
		return v != ""
	return true


static func _tex(id: Variant) -> Dictionary:
	for t in TEXTURES:
		if t["id"] == id:
			return t
	return TEXTURES[0]


static func _color_expr(c: BpScriptContext, pin: String, out: String) -> Array:
	if not c.linked(pin):
		var raw: Variant = c.node.get("props", {}).get(pin, "#ffffff") if c.node.get("props") is Dictionary else "#ffffff"
		var col := BpParticleLib.parse_color(str(raw if raw != null else "#ffffff"))
		return ["var %s = [%s, %s, %s, %s]" % [out, _f(col[0], 5), _f(col[1], 5), _f(col[2], 5), _f(col[3], 4)]]
	return ["var %s = ctx.P.parse_color(%s)" % [out, c.inp(pin)]]


static func _curve_state(c: BpScriptContext, prop: String = "curve", custom: String = "custom") -> String:
	return c.state("curve", "ctx.P.curve(%s, %s)" % [BpScript.lit(c.prop(prop)), BpScript.lit(c.prop(custom))])


static func _grad_state(c: BpScriptContext, prop: String = "gradient") -> String:
	return c.state("grad", "ctx.P.gradient(%s)" % BpScript.lit(c.prop(prop)))


static func _op(c: BpScriptContext) -> String:
	return "=" if c.prop("mode") == "set" else "+="


static func _speed() -> String:
	return "sqrt(%s * %s + %s * %s + %s * %s)" % [P_("vx"), P_("vx"), P_("vy"), P_("vy"), P_("vz"), P_("vz")]


# ------------------------------------------------------------------------------- узлы

## Все узлы частиц в порядке палитры.
static func create() -> Array:
	var C := CATEGORY_COLORS
	var E: String = C["emitter"]
	var S: String = C["spawn"]
	var U: String = C["update"]
	var R: String = C["render"]
	var D: String = C["data"]
	var list: Array = []

	# --- события
	list.append({
		"type": "ps.onStart", "category": "ps.events", "title": "On emitter start", "event": true, "order": 100, "icon": "◆",
		"description": "Runs once when the simulation starts or restarts: configure the emitter here (main, shape, rate, renderer, solvers).",
		"color": C["events"], "graph": GRAPH, "ports": {"inputs": [], "outputs": [{"id": "then", "type": "exec"}]},
		"compile": func(c: BpScriptContext) -> String: return c.next("then"),
	})
	list.append({
		"type": "ps.onFrame", "category": "ps.events", "title": "Every frame", "event": true, "icon": "◆",
		"description": "Runs once per simulation frame, before emission (move the emitter, change the rate over time…).",
		"color": C["events"], "graph": GRAPH,
		"ports": {"inputs": [], "outputs": [{"id": "then", "type": "exec"}, {"id": "time", "type": "number", "label": "Time"}, {"id": "dt", "type": "number", "label": "Delta time"}]},
		"compile": func(c: BpScriptContext) -> String:
			var code := BpScript.join([c.set_out("time", "__t"), c.set_out("dt", "__dt"), c.next("then")])
			return "ctx.E.on(\"frame\", %s)" % c.handler("__t, __dt", code, "frame"),
	})
	list.append(_event("ps.onSpawn", "spawn", "On particle spawn", "Runs for every new particle (Initialize): lifetime, size, colour, velocity, temperature…"))
	list.append(_event("ps.onUpdate", "update", "Particle update", "Runs for every living particle each frame, before integration: forces, noise, colour/size over lifetime."))
	list.append(_event("ps.onDeath", "death", "On particle death", "Runs when a particle dies (lifetime over, killed, collision kill). Typical use: sub-emitters."))
	list.append(_event("ps.onCollision", "collision", "On particle collision", "Runs when a particle hits the ground, a sphere collider or the bounds (needs a Collision or Bounds block)."))

	# --- модули эмиттера
	list.append(_action("ps.main", "ps.emitter", "Main", E,
		[_n("max", "Max particles", 1000), _n("duration", "Duration", 5), _b("looping", "Looping", true), _b("prewarm", "Prewarm", false), _n("delay", "Start delay", 0)],
		func(c: BpScriptContext) -> String: return "ctx.E.set_main(%s, %s, %s, %s, %s)" % [c.inp("max"), c.inp("duration"), c.inp("looping"), c.inp("prewarm"), c.inp("delay")],
		{"description": "Main module: max particles, duration of a cycle, looping, prewarm, start delay."}))
	list.append(_action("ps.rate", "ps.emitter", "Rate over time", E, [_n("rate", "Per second", 20)],
		func(c: BpScriptContext) -> String: return "ctx.E.set_rate(%s)" % c.inp("rate"), {"keywords": ["emission", "spawn", "rate"]}))
	list.append(_action("ps.rateDistance", "ps.emitter", "Rate over distance", E, [_n("perMeter", "Per meter", 10)],
		func(c: BpScriptContext) -> String: return "ctx.E.set_rate_distance(%s)" % c.inp("perMeter")))
	list.append(_action("ps.burst", "ps.emitter", "Burst", E, [_n("time", "Time", 0), _n("count", "Count", 30), _n("cycles", "Cycles", 1), _n("interval", "Interval", 0.1)],
		func(c: BpScriptContext) -> String: return "ctx.E.add_burst(%s, %s, %s, %s)" % [c.inp("time"), c.inp("count"), c.inp("cycles"), c.inp("interval")]))
	list.append(_action("ps.emitNow", "ps.emitter", "Emit now", E, [_n("count", "Count", 10)],
		func(c: BpScriptContext) -> String: return "ctx.E.burst(%s)" % c.inp("count")))
	list.append(_action("ps.shape", "ps.emitter", "Shape", E,
		[_n("radius", "Radius", 0.2), _n("angle", "Angle", 25), _n("arc", "Arc", 360), _n("sx", "Box X", 1), _n("sy", "Box Y", 1), _n("sz", "Box Z", 1),
			_n("speedMin", "Speed min", 1), _n("speedMax", "Speed max", 2), _n("randomDir", "Random direction", 0)],
		func(c: BpScriptContext) -> String:
			return "ctx.E.set_shape({\"type\": %s, \"from\": %s, \"radius\": %s, \"angle\": %s, \"arc\": %s, \"sx\": %s, \"sy\": %s, \"sz\": %s, \"speedMin\": %s, \"speedMax\": %s, \"randomDir\": %s})" % [
				BpScript.lit(c.prop("shape")), BpScript.lit(c.prop("from")), c.inp("radius"), c.inp("angle"), c.inp("arc"), c.inp("sx"), c.inp("sy"), c.inp("sz"),
				c.inp("speedMin"), c.inp("speedMax"), c.inp("randomDir")],
		{"props": [_sel("shape", "Shape", ["point", "sphere", "hemisphere", "cone", "circle", "disc", "edge", "box"], "cone"), _sel("from", "Emit from", ["volume", "surface"], "volume")]}))
	list.append(_action("ps.transform", "ps.emitter", "Emitter transform", E,
		[_n("x", "X", 0), _n("y", "Y", 0), _n("z", "Z", 0), _n("rx", "Rotate X", 0), _n("ry", "Rotate Y", 0), _n("rz", "Rotate Z", 0)],
		func(c: BpScriptContext) -> String:
			return "ctx.E.set_position(%s, %s, %s)\nctx.E.set_rotation(%s, %s, %s)" % [c.inp("x"), c.inp("y"), c.inp("z"), c.inp("rx"), c.inp("ry"), c.inp("rz")]))
	list.append(_action("ps.position", "ps.emitter", "Set emitter position", E, [_n("x", "X", 0), _n("y", "Y", 0), _n("z", "Z", 0)],
		func(c: BpScriptContext) -> String: return "ctx.E.set_position(%s, %s, %s)" % [c.inp("x"), c.inp("y"), c.inp("z")]))
	list.append(_action("ps.collision", "ps.emitter", "Collision", E,
		[_n("groundY", "Ground Y", 0), _n("bounce", "Bounce", 0.4), _n("friction", "Friction", 0.1), _n("lifeLoss", "Lifetime loss", 0), _n("radiusScale", "Radius scale", 0.5)],
		func(c: BpScriptContext) -> String:
			return "ctx.E.set_collision({\"ground\": %s, \"kill\": %s, \"groundY\": %s, \"bounce\": %s, \"friction\": %s, \"lifeLoss\": %s, \"radiusScale\": %s})" % [
				BpScript.lit(_truthy(c.prop("ground"))), BpScript.lit(_truthy(c.prop("kill"))), c.inp("groundY"), c.inp("bounce"), c.inp("friction"), c.inp("lifeLoss"), c.inp("radiusScale")],
		{"props": [{"id": "ground", "type": "boolean", "label": "Ground plane", "default": true}, {"id": "kill", "type": "boolean", "label": "Kill on hit", "default": false}]}))
	list.append(_action("ps.sphereCollider", "ps.emitter", "Sphere collider", E, [_n("x", "X", 0), _n("y", "Y", 0.5), _n("z", "Z", 0), _n("r", "Radius", 0.3)],
		func(c: BpScriptContext) -> String: return "ctx.E.add_sphere_collider(%s, %s, %s, %s)" % [c.inp("x"), c.inp("y"), c.inp("z"), c.inp("r")]))
	list.append(_action("ps.bounds", "ps.emitter", "Bounds box", E,
		[_n("minX", "Min X", -1), _n("minY", "Min Y", 0), _n("minZ", "Min Z", -0.5), _n("maxX", "Max X", 1), _n("maxY", "Max Y", 3), _n("maxZ", "Max Z", 0.5), _n("damping", "Damping", 0.3), _n("friction", "Friction", 0.05)],
		func(c: BpScriptContext) -> String:
			return "ctx.E.set_bounds({\"enabled\": true, \"min\": [%s, %s, %s], \"max\": [%s, %s, %s], \"damping\": %s, \"friction\": %s})" % [
				c.inp("minX"), c.inp("minY"), c.inp("minZ"), c.inp("maxX"), c.inp("maxY"), c.inp("maxZ"), c.inp("damping"), c.inp("friction")]))
	list.append(_action("ps.fillBox", "ps.emitter", "Fill box with particles", E,
		[_n("x0", "Min X", -0.9), _n("y0", "Min Y", 0.05), _n("z0", "Min Z", -0.4), _n("x1", "Max X", -0.2), _n("y1", "Max Y", 1), _n("z1", "Max Z", 0.4), _n("spacing", "Spacing", 0.06), _n("jitter", "Jitter", 0.1)],
		func(c: BpScriptContext) -> String:
			return "ctx.E.fill_box(%s, %s, %s, %s, %s, %s, %s, %s)" % [c.inp("x0"), c.inp("y0"), c.inp("z0"), c.inp("x1"), c.inp("y1"), c.inp("z1"), c.inp("spacing"), c.inp("jitter")]))
	list.append(_action("ps.fillCylinder", "ps.emitter", "Fill cylinder with particles", E,
		[_n("x", "X", 0), _n("z", "Z", 0), _n("radius", "Radius", 0.05), _n("y0", "Min Y", 0), _n("y1", "Max Y", 0.4), _n("spacing", "Spacing", 0.015), _n("shell", "Shell", 0)],
		func(c: BpScriptContext) -> String:
			return "ctx.E.fill_cylinder(%s, %s, %s, %s, %s, %s, %s)" % [c.inp("x"), c.inp("z"), c.inp("radius"), c.inp("y0"), c.inp("y1"), c.inp("spacing"), c.inp("shell")],
		{"keywords": ["candle", "torch", "prop", "static"]}))

	# --- SPH
	list.append(_action("ps.sphFluid", "ps.sph", "SPH fluid", C["sph"],
		[_n("h", "Smoothing radius", 0.12), _n("spacing", "Spacing", 0.06), _n("stiffness", "Stiffness", 60), _n("viscosity", "Viscosity", 0.02),
			_n("gravity", "Gravity", 9.81), _n("cohesion", "Cohesion", 0), _n("xsph", "XSPH", 0.05), _n("substeps", "Substeps", 3), _n("restScale", "Rest density scale", 1)],
		func(c: BpScriptContext) -> String:
			return "ctx.E.set_sph({\"mode\": \"fluid\", \"h\": %s, \"spacing\": %s, \"stiffness\": %s, \"viscosity\": %s, \"gravity\": %s, \"cohesion\": %s, \"xsph\": %s, \"substeps\": %s, \"restScale\": %s})" % [
				c.inp("h"), c.inp("spacing"), c.inp("stiffness"), c.inp("viscosity"), c.inp("gravity"), c.inp("cohesion"), c.inp("xsph"), c.inp("substeps"), c.inp("restScale")],
		{"keywords": ["water", "fluid", "liquid", "sph"], "description": "Weakly compressible SPH (Tait p = k((ρ/ρ0)^γ−1), γ=1), viscosity, cohesion, XSPH. Use with Bounds and Fill box."}))
	var fire_pins := [
		_n("h", "Smoothing radius", 0.25), _n("spacing", "Spacing", 0.12), _n("stiffness", "Stiffness", 8), _n("viscosity", "Viscosity", 0.05),
		_n("gravity", "Gravity", 0), _n("ambient", "Ambient temp", 300), _n("buoyancy", "Buoyancy", 6), _n("cooling", "Cooling", 0.6),
		_n("radiativeCooling", "Radiative cooling", 0.8), _n("maxTemp", "Max temp", 2500), _n("diffusion", "Heat diffusion", 0.002),
		_n("vorticity", "Vorticity", 0.6), _n("expansion", "Expansion", 1), _n("ignition", "Ignition temp", 600), _n("burnRate", "Burn rate", 1.2),
		_n("heatRelease", "Heat release", 1500), _n("airDrag", "Air drag", 0.4), _n("entrainment", "Entrainment", 0), _n("substeps", "Substeps", 2),
	]
	list.append(_action("ps.sphFire", "ps.sph", "SPH fire / explosion", C["sph"], fire_pins,
		func(c: BpScriptContext) -> String:
			var parts: Array = ["\"mode\": \"fire\""]
			for p in fire_pins:
				parts.append("%s: %s" % [BpScript.lit(p["id"]), c.inp(p["id"])])
			parts.append("\"xsph\": 0.0")
			return "ctx.E.set_sph({%s})" % ", ".join(parts),
		{"keywords": ["fire", "smoke", "gas", "explosion", "buoyancy", "vorticity", "sph"], "description": "SPH hot gas: thermal expansion, buoyancy B(1−T0/T), heat diffusion, cooling, combustion of fuel, vorticity confinement."}))

	# --- рендер
	list.append(_action("ps.renderer", "ps.render", "Renderer", R,
		[_n("cols", "Tiles X", 0), _n("rows", "Tiles Y", 0), _n("cycles", "Cycles", 1), _n("frame", "Frame", 0),
			_n("lengthScale", "Length scale", 2), _n("speedScale", "Speed scale", 0), _n("sizeScale", "Size scale", 1), _n("intensity", "Intensity", 1), _n("order", "Draw order", 0)],
		func(c: BpScriptContext) -> String:
			var tex := _tex(c.prop("texture"))
			var cols := c.inp("cols") if c.linked("cols") else "(%s if %s != 0 else %s)" % [c.inp("cols"), c.inp("cols"), BpScript.num(tex["cols"])]
			var rows := c.inp("rows") if c.linked("rows") else "(%s if %s != 0 else %s)" % [c.inp("rows"), c.inp("rows"), BpScript.num(tex["rows"])]
			return "ctx.E.set_renderer({\"mode\": %s, \"blend\": %s, \"texture\": %s, \"sheet\": %s, \"sort\": %s, \"fluidColor\": %s, \"cols\": %s, \"rows\": %s, \"cycles\": %s, \"frame\": %s, \"lengthScale\": %s, \"speedScale\": %s, \"sizeScale\": %s, \"intensity\": %s, \"order\": %s})" % [
				BpScript.lit(c.prop("mode")), BpScript.lit(c.prop("blend")), BpScript.lit(tex["id"]), BpScript.lit(c.prop("sheet")), BpScript.lit(_truthy(c.prop("sort"))),
				BpScript.lit(c.prop("fluidColor")), cols, rows, c.inp("cycles"), c.inp("frame"), c.inp("lengthScale"), c.inp("speedScale"), c.inp("sizeScale"), c.inp("intensity"), c.inp("order")],
		{"props": [
			_sel("mode", "Mode", ["billboard", "stretched", "horizontal", "vertical", "sphere", "fluid", "surface", "none"], "billboard"),
			_sel("blend", "Blend", ["additive", "alpha", "premultiplied"], "additive"),
			{"id": "texture", "type": "select", "label": "Texture", "default": "soft", "options": TEXTURES.map(func(t: Dictionary) -> Dictionary: return {"value": t["id"], "label": t["label"]})},
			_sel("sheet", "Sheet animation", ["life", "random", "fixed", "attr"], "life"),
			{"id": "sort", "type": "boolean", "label": "Sort by depth", "default": false},
			{"id": "fluidColor", "type": "string", "label": "Fluid colour", "default": "#2a7fd4"},
		]}))
	list.append(_action("ps.trails", "ps.render", "Trails", R,
		[_n("points", "Points", 12), _n("minDist", "Min vertex distance", 0.02), _n("width", "Width", 0.05), _n("tailWidth", "Tail width", 0), _n("tailAlpha", "Tail alpha", 0), _n("intensity", "Intensity", 1)],
		func(c: BpScriptContext) -> String:
			return "ctx.E.set_trails({\"enabled\": true, \"hideParticles\": %s, \"points\": %s, \"minDist\": %s, \"width\": %s, \"tailWidth\": %s, \"tailAlpha\": %s, \"intensity\": %s})" % [
				BpScript.lit(_truthy(c.prop("hideParticles"))), c.inp("points"), c.inp("minDist"), c.inp("width"), c.inp("tailWidth"), c.inp("tailAlpha"), c.inp("intensity")],
		{"props": [{"id": "hideParticles", "type": "boolean", "label": "Hide particles", "default": false}]}))
	list.append(_action("ps.spriteFrame", "ps.render", "Sprite frame", R, [_n("frame", "Frame", 0)],
		func(c: BpScriptContext) -> String: return "%s = %s" % [P_("frame"), c.inp("frame")]))
	list.append(_action("ps.waterSurface", "ps.render", "Water surface", R,
		[_n("level", "Base Y", 0), _n("speed", "Speed", 0.3), _n("wavelength", "Wavelength", 0.06), _n("decay", "Decay", 1.2), _n("chop", "Chop", 0.3), _n("area", "Ripple area", 8)],
		func(c: BpScriptContext) -> String:
			return "ctx.W.set_water({\"level\": %s, \"color\": %s, \"speed\": %s, \"wavelength\": %s, \"decay\": %s, \"chop\": %s, \"area\": %s})" % [
				c.inp("level"), BpScript.lit(c.prop("color")), c.inp("speed"), c.inp("wavelength"), c.inp("decay"), c.inp("chop"), c.inp("area")],
		{"keywords": ["water", "pool", "lake", "ripple"], "props": [{"id": "color", "type": "string", "label": "Deep colour", "default": "#0c1a24"}]}))
	list.append(_action("ps.pointLight", "ps.render", "Point light", R,
		[_n("x", "X", 0), _n("y", "Y", 1), _n("z", "Z", 0), _n("intensity", "Intensity", 3), _n("range", "Range", 0.5), _n("flicker", "Flicker", 0.2)],
		func(c: BpScriptContext) -> String:
			return "ctx.W.set_light(%s, %s, %s, %s, %s, %s, %s)" % [c.inp("x"), c.inp("y"), c.inp("z"), BpScript.lit(c.prop("color")), c.inp("intensity"), c.inp("range"), c.inp("flicker")],
		{"keywords": ["light", "candle", "torch", "flicker"], "props": [{"id": "color", "type": "string", "label": "Colour", "default": "#ffa04a"}]}))

	# --- инициализация частицы
	list.append(_action("ps.setLifetime", "ps.spawn", "Set lifetime", S, [_n("min", "Min", 1), _n("max", "Max", 2)],
		func(c: BpScriptContext) -> String: return "%s = %s" % [P_("life"), rnd(c, "min", "max")]))
	list.append(_action("ps.setSize", "ps.spawn", "Set size", S, [_n("min", "Min", 0.1), _n("max", "Max", 0.2)],
		func(c: BpScriptContext) -> String: return "%s = %s\n%s = %s" % [P_("size0"), rnd(c, "min", "max"), P_("size"), P_("size0")]))
	list.append(_action("ps.setColor", "ps.spawn", "Set colour", S,
		[_s("color", "Colour", "#ffffff"), _s("color2", "Colour 2", ""), _n("alpha", "Alpha", 1), _n("intensity", "Intensity", 1)],
		func(c: BpScriptContext) -> String:
			var own: Dictionary = c.node.get("props", {}) if c.node.get("props") is Dictionary else {}
			var two := c.linked("color2") or str(own.get("color2", "") if own.get("color2") != null else "").strip_edges() != ""
			var lines: Array = _color_expr(c, "color", "a")
			if two:
				lines.append_array(_color_expr(c, "color2", "b"))
				lines.append("var t = ctx.P.random()")
				lines.append("a = [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t]")
			lines.append("var k = %s" % c.inp("intensity"))
			for ch in [["r", 0], ["g", 1], ["b", 2]]:
				lines.append("%s = a[%d] * k" % [P_("c" + ch[0]), ch[1]])
				lines.append("%s = %s" % [P_(ch[0]), P_("c" + ch[0])])
			lines.append("%s = a[3] * %s" % [P_("ca"), c.inp("alpha")])
			lines.append("%s = %s" % [P_("a"), P_("ca")])
			return _scope(lines)))
	list.append(_action("ps.setVelocity", "ps.spawn", "Set velocity", S, [_n("x", "X", 0), _n("y", "Y", 1), _n("z", "Z", 0)],
		func(c: BpScriptContext) -> String:
			var op := _op(c)
			return "%s %s %s\n%s %s %s\n%s %s %s" % [P_("vx"), op, c.inp("x"), P_("vy"), op, c.inp("y"), P_("vz"), op, c.inp("z")],
		{"props": [_sel("mode", "Mode", ["add", "set"], "add")]}))
	list.append(_action("ps.randomVelocity", "ps.spawn", "Random velocity", S, [_n("min", "Speed min", 0), _n("max", "Speed max", 1), _n("up", "Upward bias", 0)],
		func(c: BpScriptContext) -> String:
			var op := _op(c)
			return _scope([
				"var u = ctx.P.random() * 2.0 - 1.0",
				"var a = ctx.P.random() * 6.2831853",
				"var q = sqrt(1.0 - u * u)",
				"var x = cos(a) * q",
				"var y = u",
				"var z = sin(a) * q",
				"var bias = %s" % c.inp("up"),
				"y = y * (1.0 - bias) + bias",
				"var l = sqrt(x * x + y * y + z * z)",
				"if l == 0: l = 1.0",
				"var sp = %s / l" % rnd(c, "min", "max"),
				"%s %s x * sp" % [P_("vx"), op], "%s %s y * sp" % [P_("vy"), op], "%s %s z * sp" % [P_("vz"), op],
			]),
		{"props": [_sel("mode", "Mode", ["add", "set"], "add")]}))
	list.append(_action("ps.setRotation", "ps.spawn", "Set rotation", S, [_n("min", "Angle min", 0), _n("max", "Angle max", 360), _n("wmin", "Spin min", 0), _n("wmax", "Spin max", 0)],
		func(c: BpScriptContext) -> String:
			return "%s = %s * 0.0174533\n%s = %s * 0.0174533" % [P_("rot"), rnd(c, "min", "max"), P_("rotv"), rnd(c, "wmin", "wmax")]))
	list.append(_action("ps.setTemperature", "ps.spawn", "Set temperature", S, [_n("min", "Min", 1500), _n("max", "Max", 2000)],
		func(c: BpScriptContext) -> String: return "%s = %s" % [P_("temp"), rnd(c, "min", "max")]))
	list.append(_action("ps.setFuel", "ps.spawn", "Set fuel", S, [_n("min", "Min", 0.5), _n("max", "Max", 1)],
		func(c: BpScriptContext) -> String: return "%s = %s" % [P_("fuel"), rnd(c, "min", "max")]))
	list.append(_action("ps.setPosition", "ps.spawn", "Set position", S, [_n("x", "X", 0), _n("y", "Y", 0), _n("z", "Z", 0)],
		func(c: BpScriptContext) -> String:
			var op := _op(c)
			return "%s %s %s\n%s %s %s\n%s %s %s" % [P_("px"), op, c.inp("x"), P_("py"), op, c.inp("y"), P_("pz"), op, c.inp("z")],
		{"props": [_sel("mode", "Mode", ["add", "set"], "add")]}))
	list.append(_action("ps.setAttribute", "ps.spawn", "Set attribute", S, [_n("value", "Value", 0)],
		func(c: BpScriptContext) -> String:
			var a := str(c.prop("attr"))
			if not ATTR_OPTIONS.has(a):
				c.warn("Unknown attribute")
				return ""
			var t := P_(a)
			var v := c.inp("value")
			match str(c.prop("op")):
				"add": return "%s += %s" % [t, v]
				"multiply": return "%s *= %s" % [t, v]
				"min": return "%s = minf(%s, %s)" % [t, t, v]
				"max": return "%s = maxf(%s, %s)" % [t, t, v]
			return "%s = %s" % [t, v],
		{"props": [_sel("attr", "Attribute", ATTR_OPTIONS, "c1"), _sel("op", "Operation", ["set", "add", "multiply", "min", "max"], "set")]}))
	list.append(_action("ps.orbitalVelocity", "ps.spawn", "Orbital velocity", S, [_n("x", "Center X", 0), _n("z", "Center Z", 0), _n("gm", "GM", 6)],
		func(c: BpScriptContext) -> String:
			var m := str(c.prop("mode"))
			var v := "k" if m == "constant" else ("k * r" if m == "rigid" else "sqrt(k / r)")
			return _scope([
				"var dx = %s - %s" % [P_("px"), c.inp("x")], "var dz = %s - %s" % [P_("pz"), c.inp("z")],
				"var r = sqrt(dx * dx + dz * dz) + 0.05", "var k = %s" % c.inp("gm"), "var v = %s" % v,
				"%s += -dz / r * v" % P_("vx"), "%s += dx / r * v" % P_("vz"),
			]),
		{"keywords": ["galaxy", "orbit", "kepler"], "props": [_sel("mode", "Mode", ["kepler", "constant", "rigid"], "kepler")]}))
	list.append(_action("ps.splashVelocity", "ps.spawn", "Splash velocity", S,
		[_n("radial", "Radial speed", 0.6), _n("up", "Up speed", 2), _n("spread", "Sheet spread", 0.7), _n("lobes", "Lobes", 14), _n("lobeAmp", "Lobe amplitude", 0.35), _n("jitter", "Jitter", 0.05)],
		func(c: BpScriptContext) -> String:
			return _scope([
				"var vx = %s" % P_("vx"), "var vz = %s" % P_("vz"),
				"var l = sqrt(vx * vx + vz * vz)", "if l == 0: l = 1.0", "var th = atan2(vz, vx)",
				"var k = 1.0 - %s * ctx.P.random()" % c.inp("spread"),
				"var lobe = 1.0 + %s * pow(absf(cos(%s * th * 0.5)), 6) * 2.0 - %s * 0.5" % [c.inp("lobeAmp"), c.inp("lobes"), c.inp("lobeAmp")],
				"var up = %s * k * lobe" % c.inp("up"), "var rad = %s * (0.6 + 0.4 * k)" % c.inp("radial"), "var j = %s" % c.inp("jitter"),
				"%s = vx / l * rad + (ctx.P.random() - 0.5) * j" % P_("vx"),
				"%s = vz / l * rad + (ctx.P.random() - 0.5) * j" % P_("vz"),
				"%s = up + (ctx.P.random() - 0.5) * j" % P_("vy"),
			]),
		{"keywords": ["crown", "splash", "drop", "milk"]}))

	# --- обновление частицы
	list.append(_action("ps.gravity", "ps.update", "Gravity", U, [_n("g", "g", 9.81), _n("mult", "Modifier", 1)],
		func(c: BpScriptContext) -> String: return "%s -= %s * %s" % [P_("ay"), c.inp("g"), c.inp("mult")]))
	list.append(_action("ps.force", "ps.update", "Add force", U, [_n("x", "X", 0), _n("y", "Y", 1), _n("z", "Z", 0)],
		func(c: BpScriptContext) -> String: return "%s += %s\n%s += %s\n%s += %s" % [P_("ax"), c.inp("x"), P_("ay"), c.inp("y"), P_("az"), c.inp("z")]))
	list.append(_action("ps.drag", "ps.update", "Drag", U, [_n("k", "Drag", 1)],
		func(c: BpScriptContext) -> String:
			return _scope(["var f = maxf(0.0, 1.0 - %s * __dt)" % c.inp("k"), "%s *= f" % P_("vx"), "%s *= f" % P_("vy"), "%s *= f" % P_("vz")])))
	list.append(_action("ps.noise", "ps.update", "Curl noise", U, [_n("strength", "Strength", 1), _n("frequency", "Frequency", 1), _n("scroll", "Scroll speed", 0.5)],
		func(c: BpScriptContext) -> String:
			var f := c.inp("frequency")
			var call := "ctx.P.curl3(%s * %s, %s * %s - ctx.E.time * %s, %s * %s + %s * 0.0, ctx.P.tmp)" % [P_("px"), f, P_("py"), f, c.inp("scroll"), P_("pz"), f, P_("seed")]
			var a := ["px", "py", "pz"] if c.prop("mode") == "velocity" else ["ax", "ay", "az"]
			var k := ("%s * __dt" % c.inp("strength")) if c.prop("mode") == "velocity" else c.inp("strength")
			return call + "\n" + _scope(["var k = %s" % k, "%s += ctx.P.tmp[0] * k" % P_(a[0]), "%s += ctx.P.tmp[1] * k" % P_(a[1]), "%s += ctx.P.tmp[2] * k" % P_(a[2])]),
		{"keywords": ["turbulence", "noise"], "props": [_sel("mode", "Mode", ["force", "velocity"], "force")]}))
	list.append(_action("ps.vortex", "ps.update", "Vortex", U, [_n("x", "Center X", 0), _n("z", "Center Z", 0), _n("strength", "Strength", 3), _n("pull", "Pull", 0.5)],
		func(c: BpScriptContext) -> String:
			return _scope([
				"var dx = %s - %s" % [P_("px"), c.inp("x")], "var dz = %s - %s" % [P_("pz"), c.inp("z")], "var r = sqrt(dx * dx + dz * dz) + 1e-4",
				"var s = %s / r" % c.inp("strength"), "var p = %s / r" % c.inp("pull"),
				"%s += -dz * s - dx * p" % P_("ax"), "%s += dx * s - dz * p" % P_("az"),
			]),
		{"keywords": ["galaxy", "swirl", "tornado"]}))
	list.append(_action("ps.attractor", "ps.update", "Point attractor", U,
		[_n("x", "X", 0), _n("y", "Y", 1), _n("z", "Z", 0), _n("strength", "Strength", 2), _n("radius", "Radius", 0), _n("kill", "Kill radius", 0)],
		func(c: BpScriptContext) -> String:
			var fo := str(c.prop("falloff"))
			var mag := "k" if fo == "none" else ("(k * maxf(0.0, 1.0 - d / R) if R > 0 else k)" if fo == "linear" else "k / (d * d + 0.05)")
			return _scope([
				"var dx = %s - %s" % [c.inp("x"), P_("px")], "var dy = %s - %s" % [c.inp("y"), P_("py")], "var dz = %s - %s" % [c.inp("z"), P_("pz")],
				"var d = sqrt(dx * dx + dy * dy + dz * dz) + 1e-5", "var k = %s" % c.inp("strength"), "var R = %s" % c.inp("radius"),
				"if not (R > 0 and d > R):",
				"\tif d < %s:" % c.inp("kill"),
				"\t\t%s = 1" % P_("dead"),
				"\telse:",
				"\t\tvar m = %s / d" % mag,
				"\t\t%s += dx * m" % P_("ax"), "\t\t%s += dy * m" % P_("ay"), "\t\t%s += dz * m" % P_("az"),
			]),
		{"keywords": ["gravity", "galaxy", "black hole"], "props": [_sel("falloff", "Falloff", ["none", "linear", "inverseSquare"], "inverseSquare")]}))
	list.append(_action("ps.limitVelocity", "ps.update", "Limit velocity", U, [_n("max", "Max speed", 5), _n("dampen", "Dampen", 0.5)],
		func(c: BpScriptContext) -> String:
			return _scope([
				"var v = %s" % _speed(), "var m = %s" % c.inp("max"),
				"if v > m:", "\tvar f = 1.0 - (1.0 - m / v) * %s" % c.inp("dampen"),
				"\t%s *= f" % P_("vx"), "\t%s *= f" % P_("vy"), "\t%s *= f" % P_("vz"),
			])))
	list.append(_action("ps.sizeOverLife", "ps.update", "Size over lifetime", U, [_n("from", "From", 1), _n("to", "To", 0)],
		func(c: BpScriptContext) -> String:
			var lut := _curve_state(c)
			return _scope(["var f = %s" % c.inp("from"), "var t = %s" % c.inp("to"),
				"%s = %s * (f + (t - f) * %s[ctx.P.ci(%s)])" % [P_("size"), P_("size0"), lut, nage()]]),
		{"props": [_sel("curve", "Curve", CURVES, "linear"), {"id": "custom", "type": "string", "label": "Custom curve", "default": "0:0, 0.2:1, 1:0.6"}]}))
	list.append(_action("ps.colorOverLife", "ps.update", "Colour over lifetime", U, [],
		func(c: BpScriptContext) -> String:
			var g := _grad_state(c)
			var m := _truthy(c.prop("multiply"))
			var lines: Array = ["var o = ctx.P.gi(%s)" % nage()]
			var k := 0
			for ch in ["r", "g", "b", "a"]:
				var src := "%s[o + %d]" % [g, k]
				lines.append("%s = %s" % [P_(ch), ("%s * %s" % [P_("c" + ch), src]) if m else src])
				k += 1
			return _scope(lines),
		{"props": [
			{"id": "gradient", "type": "string", "label": "Gradient", "default": "0:#ffffff00, 0.1:#ffffff, 0.7:#ff8a2a, 1:#30303000"},
			{"id": "multiply", "type": "boolean", "label": "Multiply by start colour", "default": true},
		]}))
	list.append(_action("ps.alphaOverLife", "ps.update", "Fade in / out", U, [_n("fadeIn", "Fade in", 0.1), _n("fadeOut", "Fade out", 0.3)],
		func(c: BpScriptContext) -> String:
			return _scope(["var t = %s" % nage(), "var fi = %s" % c.inp("fadeIn"), "var fo = %s" % c.inp("fadeOut"),
				"%s = %s * maxf(0.0, min(1.0, (t / fi) if fi > 0 else 1.0, ((1.0 - t) / fo) if fo > 0 else 1.0))" % [P_("a"), P_("ca")]])))
	list.append(_action("ps.colorBySpeed", "ps.update", "Colour by speed", U, [_n("min", "Min speed", 0), _n("max", "Max speed", 4)],
		func(c: BpScriptContext) -> String:
			var g := _grad_state(c)
			return _scope([
				"var v = %s" % _speed(), "var lo = %s" % c.inp("min"), "var hi = %s" % c.inp("max"),
				"var o = ctx.P.gi((v - lo) / maxf(1e-5, hi - lo))",
				"%s = %s[o]" % [P_("r"), g], "%s = %s[o + 1]" % [P_("g"), g], "%s = %s[o + 2]" % [P_("b"), g], "%s = %s * %s[o + 3]" % [P_("a"), P_("ca"), g],
			]),
		{"props": [{"id": "gradient", "type": "string", "label": "Gradient", "default": "0:#1a4fa0, 0.6:#3aa0ff, 1:#e8f6ff"}]}))
	list.append(_action("ps.colorByTemperature", "ps.update", "Colour by temperature", U, [_n("tMin", "Glow from", 700), _n("tMax", "Glow full", 2200), _n("intensity", "Intensity", 4)],
		func(c: BpScriptContext) -> String:
			var t := "((%s - %s) / maxf(1.0, %s - %s))" % [P_("temp"), c.inp("tMin"), c.inp("tMax"), c.inp("tMin")]
			if c.prop("mode") == "gradient":
				var g := _grad_state(c)
				return _scope(["var o = ctx.P.gi(%s)" % t,
					"%s = %s[o]" % [P_("r"), g], "%s = %s[o + 1]" % [P_("g"), g], "%s = %s[o + 2]" % [P_("b"), g], "%s = %s * %s[o + 3]" % [P_("a"), P_("ca"), g]])
			var sm := BpParticleLib.parse_color(str(c.prop("smoke") if c.prop("smoke") != null and str(c.prop("smoke")) != "" else "#2a2a2acc"))
			var sa := _f(sm[3], 3)
			return _scope([
				"var x = maxf(0.0, minf(1.0, %s))" % t, "var g = x * x", "var k = %s * g" % c.inp("intensity"), "var q = ctx.P.tmp",
				"ctx.P.blackbody(%s, q, 0)" % P_("temp"),
				"%s = %s * (1.0 - g) + q[0] * k" % [P_("r"), _f(sm[0], 4)],
				"%s = %s * (1.0 - g) + q[1] * k" % [P_("g"), _f(sm[1], 4)],
				"%s = %s * (1.0 - g) + q[2] * k" % [P_("b"), _f(sm[2], 4)],
				"%s = %s * (%s + (1.0 - %s) * minf(1.0, x * 3.0))" % [P_("a"), P_("ca"), sa, sa],
			]),
		{"keywords": ["fire", "blackbody", "heat"], "props": [
			_sel("mode", "Mode", ["blackbody", "gradient"], "blackbody"),
			{"id": "gradient", "type": "string", "label": "Gradient", "default": "0:#1a1a1a00, 0.15:#3a3a3a88, 0.35:#ff4a0a*2, 0.7:#ffa030*4, 1:#fff4d0*8"},
			{"id": "smoke", "type": "string", "label": "Smoke colour", "default": "#2a2a2acc"},
		]}))
	list.append(_action("ps.addHeat", "ps.update", "Add heat", U, [_n("rate", "K per second", 500)],
		func(c: BpScriptContext) -> String: return "%s += %s * __dt" % [P_("temp"), c.inp("rate")]))
	list.append(_action("ps.kill", "ps.update", "Kill particle", U, [],
		func(_c: BpScriptContext) -> String: return "%s = 1" % P_("dead")))
	list.append(_action("ps.subEmit", "ps.update", "Emit into emitter", U, [_n("count", "Count", 1), _n("inherit", "Inherit velocity", 0), _n("chance", "Chance", 1)],
		func(c: BpScriptContext) -> String:
			return "if ctx.P.random() < %s: ctx.W.sub_emit(%s, %s, %s, %s, %s, %s, %s, %s, %s)" % [
				c.inp("chance"), BpScript.lit(c.prop("target")), P_("px"), P_("py"), P_("pz"), P_("vx"), P_("vy"), P_("vz"), c.inp("count"), c.inp("inherit")],
		{"keywords": ["sub emitter", "spawn", "trigger"], "props": [{"id": "target", "type": "string", "label": "Emitter name", "default": "Sub", "required": true}]}))
	list.append(_action("ps.ringWave", "ps.update", "Ring wave", U,
		[_n("x", "Center X", 0), _n("z", "Center Z", 0), _n("base", "Base Y", 0), _n("amp", "Amplitude", 0.012), _n("length", "Wavelength", 0.07), _n("speed", "Speed", 0.35), _n("decay", "Decay", 1.5), _n("start", "Start", 0.35), _n("period", "Period", 3)],
		func(c: BpScriptContext) -> String:
			return _scope([
				"var P = %s" % c.inp("period"),
				"var tau = (fmod(ctx.E.time, P) if P > 0 else ctx.E.time) - %s" % c.inp("start"),
				"var dx = %s - %s" % [P_("px"), c.inp("x")], "var dz = %s - %s" % [P_("pz"), c.inp("z")], "var r = sqrt(dx * dx + dz * dz)", "var y = 0.0",
				"if tau > 0:",
				"\tvar front = %s * tau" % c.inp("speed"), "\tvar d = r - front",
				"\tif d < 0.02:",
				"\t\tvar env = exp(-%s * tau) * exp(-d * d / (0.25 * %s * %s + (front * front) * 0.3)) / (1.0 + r * 6.0)" % [c.inp("decay"), c.inp("length"), c.inp("length")],
				"\t\ty = %s * env * cos(6.2831853 * d / %s)" % [c.inp("amp"), c.inp("length")],
				"%s = %s + y" % [P_("py"), c.inp("base")], "%s = 0" % P_("vx"), "%s = 0" % P_("vy"), "%s = 0" % P_("vz"),
			]),
		{"keywords": ["ripple", "wave", "surface", "pool"]}))
	list.append(_action("ps.ripple", "ps.update", "Ripple on water", U, [_n("amp", "Amplitude", 0.004), _n("chance", "Chance", 1)],
		func(c: BpScriptContext) -> String:
			return "if ctx.P.random() < %s: ctx.W.add_ripple(%s, %s, %s)" % [c.inp("chance"), P_("px"), P_("pz"), c.inp("amp")],
		{"keywords": ["water", "ripple", "wave", "drop"]}))
	list.append(_action("ps.flicker", "ps.update", "Flicker", U, [_n("speed", "Speed", 6), _n("alpha", "Alpha amount", 0.3), _n("size", "Size amount", 0.1)],
		func(c: BpScriptContext) -> String:
			return _scope([
				"var t = ctx.E.time * %s" % c.inp("speed"), "var k = %s * 37.0" % P_("seed"),
				"var f = 0.6 * ctx.P.simplex3(t, k, 0.0) + 0.4 * ctx.P.simplex3(t * 2.7, k, 11.0)",
				"%s = %s * maxf(0.0, 1.0 + %s * f)" % [P_("a"), P_("ca"), c.inp("alpha")],
				"%s = %s * maxf(0.0, 1.0 + %s * f)" % [P_("size"), P_("size0"), c.inp("size")],
			]),
		{"keywords": ["light", "glow", "candle", "torch", "fire"]}))
	list.append(_action("ps.sound", "ps.update", "Impact sound", U,
		[_n("mass", "Mass, kg", 0.00003), _n("size", "Size, m", 0), _b("liquid", "Liquid", true), _n("restitution", "Restitution", 0), _n("chance", "Chance", 1)],
		func(c: BpScriptContext) -> String:
			var ch: Variant = c.prop("channel")
			return "if ctx.P.random() < %s: ctx.W.sound_impact(%s, %s, %s, %s, %s, %s, %s, (1 if %s else 0), %s)" % [
				c.inp("chance"), BpScript.lit(str(ch) if _truthy(ch) else "particles"), P_("px"), P_("py"), P_("pz"), P_("vimp"), c.inp("mass"), c.inp("size"), c.inp("liquid"), c.inp("restitution")],
		{"keywords": ["sound", "audio", "impact", "collision", "rain", "звук"], "props": [{"id": "channel", "type": "string", "label": "Channel", "default": "particles"}],
			"description": "Sends the collision to the sound loaded with \"Sound…\" (a module of the sound editor): position, speed into the surface (attribute vimp, written by the collision), mass, size, liquid. Put it in \"On collision\". Channel — the Particle Impacts node of the sound graph."}))

	# --- данные (чистые)
	var pos_out := func(pfx: String) -> Array:
		return ["x", "y", "z"].map(func(a: String) -> Dictionary: return {"id": a, "type": "number", "label": (pfx + " " + a.to_upper()).strip_edges()})
	list.append(_pure("ps.getPosition", "ps.data", "Particle position", D, [], pos_out.call(""),
		func(_c: BpScriptContext) -> Dictionary: return {"x": P_("px"), "y": P_("py"), "z": P_("pz")}))
	list.append(_pure("ps.getVelocity", "ps.data", "Particle velocity", D, [], pos_out.call("V") + [{"id": "speed", "type": "number", "label": "Speed"}],
		func(_c: BpScriptContext) -> Dictionary: return {"x": P_("vx"), "y": P_("vy"), "z": P_("vz"), "speed": _speed()}))
	list.append(_pure("ps.getAge", "ps.data", "Particle age", D, [],
		[{"id": "nage", "type": "number", "label": "Normalized age"}, {"id": "age", "type": "number", "label": "Age"}, {"id": "life", "type": "number", "label": "Lifetime"}],
		func(_c: BpScriptContext) -> Dictionary: return {"nage": nage(), "age": P_("age"), "life": P_("life")}))
	list.append(_pure("ps.getThermo", "ps.data", "Particle temperature", D, [],
		[{"id": "temp", "type": "number", "label": "Temperature"}, {"id": "fuel", "type": "number", "label": "Fuel"}, {"id": "density", "type": "number", "label": "Density"}, {"id": "pressure", "type": "number", "label": "Pressure"}],
		func(_c: BpScriptContext) -> Dictionary: return {"temp": P_("temp"), "fuel": P_("fuel"), "density": P_("dens"), "pressure": P_("press")}))
	list.append(_pure("ps.getAttribute", "ps.data", "Particle attribute", D, [], [{"id": "value", "type": "number", "label": "Value"}],
		func(c: BpScriptContext) -> Dictionary: return {"value": P_(str(c.prop("attr")) if _truthy(c.prop("attr")) else "seed")},
		{"props": [_sel("attr", "Attribute", ATTR_OPTIONS + ["seed", "hits", "dens", "press", "size0"], "seed")]}))
	list.append(_pure("ps.time", "ps.data", "Time", D, [],
		[{"id": "time", "type": "number", "label": "Emitter time"}, {"id": "dt", "type": "number", "label": "Delta time"}, {"id": "world", "type": "number", "label": "World time"}],
		func(_c: BpScriptContext) -> Dictionary: return {"time": "ctx.E.time", "dt": "ctx.E.dt", "world": "ctx.W.time"}))
	list.append(_pure("ps.emitterPosition", "ps.data", "Emitter position", D, [], pos_out.call(""),
		func(_c: BpScriptContext) -> Dictionary: return {"x": "ctx.E.pos[0]", "y": "ctx.E.pos[1]", "z": "ctx.E.pos[2]"}))
	list.append(_pure("ps.random", "ps.math", "Random range", D, [_n("min", "Min", 0), _n("max", "Max", 1)], [{"id": "value", "type": "number", "label": "Value"}],
		func(c: BpScriptContext) -> Dictionary: return {"value": rnd(c, "min", "max")}))
	list.append(_pure("ps.curve", "ps.math", "Curve", D, [_n("t", "t", 0)], [{"id": "value", "type": "number", "label": "Value"}],
		func(c: BpScriptContext) -> Dictionary: return {"value": "%s[ctx.P.ci(%s)]" % [_curve_state(c), c.inp("t")]},
		{"props": [_sel("curve", "Curve", CURVES, "smoothstep"), {"id": "custom", "type": "string", "label": "Custom curve", "default": "0:0, 0.5:1, 1:0"}]}))
	list.append(_pure("ps.lerp", "ps.math", "Lerp", D, [_n("a", "A", 0), _n("b", "B", 1), _n("t", "t", 0.5)], [{"id": "value", "type": "number", "label": "Value"}],
		func(c: BpScriptContext) -> Dictionary: return {"value": "(%s + (%s - %s) * %s)" % [c.inp("a"), c.inp("b"), c.inp("a"), c.inp("t")]}))
	list.append(_pure("ps.remap", "ps.math", "Remap", D,
		[_n("v", "Value", 0), _n("inMin", "In min", 0), _n("inMax", "In max", 1), _n("outMin", "Out min", 0), _n("outMax", "Out max", 1)], [{"id": "value", "type": "number", "label": "Value"}],
		func(c: BpScriptContext) -> Dictionary:
			var span := "(%s - %s)" % [c.inp("inMax"), c.inp("inMin")]
			var t := "((%s - %s) / (%s if %s != 0 else 1e-6))" % [c.inp("v"), c.inp("inMin"), span, span]
			var tt := ("maxf(0.0, minf(1.0, %s))" % t) if _truthy(c.prop("clamp")) else t
			return {"value": "(%s + (%s - %s) * %s)" % [c.inp("outMin"), c.inp("outMax"), c.inp("outMin"), tt]},
		{"props": [{"id": "clamp", "type": "boolean", "label": "Clamp", "default": true}]}))
	list.append(_pure("ps.func", "ps.math", "Function", D, [_n("x", "X", 0)], [{"id": "value", "type": "number", "label": "Value"}],
		func(c: BpScriptContext) -> Dictionary:
			var x := c.inp("x")
			var e := ""
			match str(c.prop("fn")):
				"cos": e = "cos(%s)" % x
				"abs": e = "absf(%s)" % x
				"sqrt": e = "sqrt(maxf(0.0, %s))" % x
				"floor": e = "floor(%s)" % x
				"fract": e = "(%s - floor(%s))" % [x, x]
				"exp": e = "exp(%s)" % x
				"log": e = "log(maxf(1e-9, %s))" % x
				"negate": e = "(-(%s))" % x
				"oneMinus": e = "(1.0 - (%s))" % x
				"saturate": e = "maxf(0.0, minf(1.0, %s))" % x
				"square": e = "((%s) * (%s))" % [x, x]
				_: e = "sin(%s)" % x
			return {"value": e},
		{"props": [_sel("fn", "Function", FUNCS, "sin")]}))
	list.append(_pure("ps.clamp", "ps.math", "Clamp", D, [_n("v", "Value", 0), _n("min", "Min", 0), _n("max", "Max", 1)], [{"id": "value", "type": "number", "label": "Value"}],
		func(c: BpScriptContext) -> Dictionary: return {"value": "maxf(%s, minf(%s, %s))" % [c.inp("min"), c.inp("max"), c.inp("v")]}))
	list.append(_pure("ps.noise3", "ps.math", "Simplex noise", D, [_n("x", "X", 0), _n("y", "Y", 0), _n("z", "Z", 0), _n("freq", "Frequency", 1)], [{"id": "value", "type": "number", "label": "Value"}],
		func(c: BpScriptContext) -> Dictionary:
			return {"value": "ctx.P.simplex3(%s * %s, %s * %s, %s * %s)" % [c.inp("x"), c.inp("freq"), c.inp("y"), c.inp("freq"), c.inp("z"), c.inp("freq")]}))
	list.append(_pure("ps.chance", "ps.math", "Chance", D, [_n("p", "Probability", 0.5)], [{"id": "value", "type": "boolean", "label": "Result"}],
		func(c: BpScriptContext) -> Dictionary: return {"value": "(ctx.P.random() < %s)" % c.inp("p")}))
	return list
