@tool
class_name BpParticleWorld
extends RefCounted
## Сцена: эмиттеры, собранные из графов, шагают вместе. Суб-эмиттеры - через `sub_emit(имя, …)`. Граф эмиттера
## компилируется `BpParticles.compile` в класс GDScript и запускается с `ctx = { E: эмиттер, W: мир, P: помощники }`.
## Порт particles-sytem/src/sim/World.ts.

## Вода, которую рисует рендер; круги на ней - из событий графа («Круг на воде»).
const MAX_RIPPLES := 8192

class Context:
	extends RefCounted
	var E: BpParticleEmitter
	var W: BpParticleWorld
	var P: BpParticleLib
	var params := {}

var emitters: Array = []
## id эмиттера -> { id, code, diagnostics, error }.
var compiled := {}
var time := 0.0
var scene := default_scene()
## Время симуляции прошлого кадра, мс.
var step_ms := 0.0
## Вода: { level, color, speed, wavelength, decay, chop, area } или null.
var water: Variant = null
## Точечный свет пламени: { x, y, z, color, intensity, range, flicker, current } или null.
var light: Variant = null
## Круги на воде: [{ x, z, t0, amp }].
var ripples: Array = []
## Помощники графов (общие для всех эмиттеров мира: один ряд случайных чисел, как `Math.random` веба).
var lib := BpParticleLib.new()
## Куда звучат удары: объект с методом `impacts(channel, data: PackedFloat32Array, span)` или null - тихо.
var sound: Object = null
## Слушатель: позиция камеры и рыскание (рад); удары шлются относительно него.
var listener := {"x": 0.0, "y": 1.7, "z": 6.0, "yaw": 0.0}

var _registry: BpRegistry
var _instances: Array = []
var _sound_buf := {}


static func default_scene() -> Dictionary:
	return {"background": "#0d0f14", "ground": true, "bloom": 0.8, "exposure": 1.0, "ambientTemp": 300.0, "timeScale": 1.0}


func _init(registry: BpRegistry = null) -> void:
	_registry = registry if registry != null else BpParticles.registry()


func set_light(x: float, y: float, z: float, color: String, intensity: float, p_range: float, flicker: float) -> void:
	var cur: float = light["current"] if light != null else intensity
	light = {"x": x, "y": y, "z": z, "color": color, "intensity": intensity, "range": maxf(0.01, p_range), "flicker": flicker, "current": cur}


func set_water(cfg: Dictionary) -> void:
	var w := {"level": 0.0, "color": "#0c1a24", "speed": 0.3, "wavelength": 0.06, "decay": 1.2, "chop": 0.3, "area": 8.0}
	if water != null:
		w.merge(water, true)
	w.merge(cfg, true)
	water = w


func add_ripple(x: float, z: float, amp: float) -> void:
	ripples.append({"x": x, "z": z, "t0": time, "amp": amp})
	if ripples.size() > MAX_RIPPLES:
		ripples = ripples.slice(ripples.size() - MAX_RIPPLES)


## Удар для звука (узел «Звук удара»); size 0 - шар воды (жидкость) или камня этой массы.
func sound_impact(channel: String, x: float, y: float, z: float, speed: float, mass: float, p_size: float, liquid: float, e: float) -> void:
	if sound == null or not (speed > 0) or not (mass > 0):
		return
	var L := listener
	var dx: float = x - L["x"]
	var dz: float = z - L["z"]
	# камера смотрит вдоль −(sin yaw, cos yaw): право = (cos yaw, −sin yaw), вперёд = −z слушателя
	var c := cos(float(L["yaw"]))
	var s := sin(float(L["yaw"]))
	var lx := dx * c - dz * s
	var lz := dx * s + dz * c
	var D := p_size if p_size > 0 else pow((6.0 * mass) / (PI * (1000.0 if liquid else 2500.0)), 1.0 / 3.0)
	if not _sound_buf.has(channel):
		_sound_buf[channel] = PackedFloat32Array()
	var buf: PackedFloat32Array = _sound_buf[channel]
	if buf.size() < 8 * 4096:
		buf.append_array(PackedFloat32Array([lx, y - float(L["y"]), lz, speed, mass, D, 1.0 if liquid else 0.0, e]))


func _flush_sound(dt: float) -> void:
	if sound == null:
		return
	for ch in _sound_buf:
		var buf: PackedFloat32Array = _sound_buf[ch]
		if buf.is_empty():
			continue
		sound.impacts(ch, buf.duplicate(), dt)
		buf.clear()


func ambient() -> float:
	return float(scene["ambientTemp"])


func find(emitter_name: String) -> BpParticleEmitter:
	for e in emitters:
		if e.name == emitter_name:
			return e
	for e in emitters:
		if e.id == emitter_name:
			return e
	return null


## Суб-эмиттер: поставить в очередь `count` частиц эмиттера `name` в точке.
func sub_emit(emitter_name: String, x: float, y: float, z: float, vx: float, vy: float, vz: float, count: float, inherit: float) -> void:
	var e := find(emitter_name)
	if e != null:
		e.request(x, y, z, vx, vy, vz, count, inherit)


## Компилирует и запускает включённые эмиттеры проекта. `seed` - семя случайных чисел (null - случайно).
func load(project: Dictionary, seed: Variant = null) -> void:
	lib.seed(seed)
	scene = default_scene()
	scene.merge(project.get("scene", {}), true)
	emitters = []
	_instances = []
	compiled.clear()
	time = 0
	water = null
	light = null
	ripples = []
	var runs: Array = []
	for doc in project.get("emitters", []):
		if not doc.get("enabled", true):
			continue
		var em := BpParticleEmitter.new(str(doc["id"]), str(doc["name"]), self, lib)
		var info := {"id": doc["id"], "code": "", "diagnostics": [], "error": ""}
		var bp := BpSchema.normalize_blueprint(doc["blueprint"], _registry)
		var res := BpParticles.compile(bp, _registry)
		info["code"] = res["code"]
		info["diagnostics"] = res["diagnostics"]
		var built := BpScript.build(res["code"])
		if built["script"] == null:
			info["error"] = built["error"]
			em.error = built["error"]
		else:
			runs.append([em, built["script"]])
		compiled[em.id] = info
		emitters.append(em)
	# все эмиттеры есть до запуска графов (суб-эмиттеры ссылаются друг на друга)
	for r in runs:
		var em: BpParticleEmitter = r[0]
		var inst: Object = r[1].new()
		var ctx := Context.new()
		ctx.E = em
		ctx.W = self
		ctx.P = lib
		em.program = inst
		inst.run(ctx)
		_instances.append(inst)
		em.began()
	for em in emitters:
		if em.prewarm and em.looping and em.error == "":
			_prewarm(em)
	var order := emitters.duplicate()
	var idx := {}
	for i in order.size():
		idx[order[i]] = i
	order.sort_custom(func(a: BpParticleEmitter, b: BpParticleEmitter) -> bool:
		var oa := float(a.renderer["order"])
		var ob := float(b.renderer["order"])
		return oa < ob if oa != ob else idx[a] < idx[b])
	emitters = order


func _prewarm(em: BpParticleEmitter) -> void:
	var dt := 1.0 / 30.0
	var t := 0.0
	while t < em.duration:
		_step_emitter(em, dt)
		t += dt


func _step_emitter(em: BpParticleEmitter, dt: float) -> void:
	if em.error != "":
		return
	em.step(dt)


func step(dt: float) -> void:
	var t0 := Time.get_ticks_usec()
	time += dt
	for em in emitters:
		_step_emitter(em, dt)
	if light != null:
		var f := 0.6 * BpParticleLib.noise3(time * 7, 3.1, 0) + 0.4 * BpParticleLib.noise3(time * 17, 8.3, 0)
		light["current"] = maxf(0.0, light["intensity"] * (1 + light["flicker"] * f))
	_flush_sound(dt)
	if not ripples.is_empty() and time - ripples[0]["t0"] > 3:
		ripples = ripples.filter(func(r: Dictionary) -> bool: return time - r["t0"] < 3)
	step_ms = (Time.get_ticks_usec() - t0) / 1000.0


func particle_count() -> int:
	var n := 0
	for e in emitters:
		n += e.S.count
	return n
