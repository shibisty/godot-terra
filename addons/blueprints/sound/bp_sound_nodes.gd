@tool
class_name BpSoundNodes
extends RefCounted
## Узлы звуковых графов. Порт packages/sound/src/nodes.ts из blueprintsjs (MIT): те же типы, пины, настройки и
## описания; обработчик `gd(c)` пишет те же вычисления командами программы (см. `BpSoundContext`). Физика - в
## среде выполнения на C++ (native/src/sound/bp_sound_dsp.*), узлы её только соединяют.

const C := preload("res://addons/blueprints/sound/bp_sound_context.gd")

const GRAPH := "sound"
const NUMBER := "number"
const IMPACTS := "impacts"

const CATEGORIES := [
	{"id": "input", "title": "Input", "color": "#8a3b3b"},
	{"id": "impacts", "title": "Impacts", "color": "#3a6f9a"},
	{"id": "surface", "title": "Surface", "color": "#2f8a5f"},
	{"id": "wind", "title": "Wind", "color": "#6a6fa8"},
	{"id": "thunder", "title": "Thunder", "color": "#8a6d24"},
	{"id": "signal", "title": "Signal", "color": "#2f6f86"},
	{"id": "output", "title": "Output", "color": "#9b2f2f"},
]

const MATERIAL_KEYS := ["asphalt", "stone", "concrete", "soil", "mud", "grass", "sand", "gravel", "litter", "snow", "ice",
	"leaves", "metal", "car", "wood", "glass", "tent", "water"]
const OSC := ["sine", "saw", "square", "triangle"]
const FILTERS := ["lowpass", "highpass", "bandpass", "notch", "peak", "lowshelf", "highshelf"]
## Номера типов биквада среды (enum BqType).
const BQ := {"lowpass": 1, "highpass": 2, "bandpass": 3, "notch": 4, "peak": 5, "lowshelf": 6, "highshelf": 7}

## Операции узла «Математика»: подпись и вычисление (a, b - регистры).
const MATH_OPS := ["add", "subtract", "multiply", "divide", "power", "minimum", "maximum", "less", "greater", "abs", "sqrt", "exp",
	"log10", "sine", "clamp01", "dbToGain"]
const MATH_TITLES := {"add": "Add", "subtract": "Subtract", "multiply": "Multiply", "divide": "Divide", "power": "Power",
	"minimum": "Minimum", "maximum": "Maximum", "less": "Less Than", "greater": "Greater Than", "abs": "Absolute",
	"sqrt": "Square Root", "exp": "Exponent", "log10": "Log10", "sine": "Sine", "clamp01": "Clamp 0..1", "dbToGain": "dB → Gain"}

static var _list: Array = []


static func _num(id: String, label: String, def: float) -> Dictionary:
	return {"id": id, "type": NUMBER, "label": label, "default": def}


static func _sig(id: String, label: String) -> Dictionary:
	return {"id": id, "type": NUMBER, "label": label, "default": 0}


static func _imp(id: String, label: String) -> Dictionary:
	return {"id": id, "type": IMPACTS, "label": label, "noLiteral": true}


static func _on(id: String, label: String) -> Dictionary:
	return {"id": id, "type": NUMBER, "label": label}


static func _oi(id: String, label: String) -> Dictionary:
	return {"id": id, "type": IMPACTS, "label": label}


static func _select(id: String, label: String, def: String, values: Array) -> Dictionary:
	return {"id": id, "type": "select", "label": label, "default": def,
		"options": values.map(func(v: String) -> Dictionary: return {"value": v, "label": v.substr(0, 1).to_upper() + v.substr(1)})}


static func _text(id: String, label: String, def: String) -> Dictionary:
	return {"id": id, "type": "string", "label": label, "default": def}


static func _def(d: Dictionary) -> Dictionary:
	d["graph"] = GRAPH
	return d


static func key(v: Variant) -> String:
	return "" if v == null else BpScriptRuntime.js_string(v)


## Выходы L / R объекта: поля, читаются при использовании.
static func _stereo(c: BpSoundContext, o: int) -> Dictionary:
	return {"L": func() -> int: return c.field(o, C.F_L), "R": func() -> int: return c.field(o, C.F_R)}


## Узлы семейства.
static func create() -> Array:
	if not _list.is_empty():
		return _list
	var L: Array = []

	# ------------------------------------------------------------------ inputs
	L.append(_def({
		"type": "in.weather", "category": "input", "title": "Weather",
		"description": "The weather at the listener (TerraWeather.state in a game, the Weather panel here). Precipitation is split by its kind.",
		"keywords": ["rain", "wind", "temperature", "humidity", "pressure", "lightning", "terra"],
		"ports": {"inputs": [], "outputs": [_on("Rain", "Rain, mm/h"), _on("Snow", "Snow, mm/h"), _on("Hail", "Hail, mm/h"), _on("Wind", "Wind, m/s"),
			_on("Gust", "Gust, m/s"), _on("Direction", "Wind from, °"), _on("Temperature", "Temperature, °C"), _on("Humidity", "Humidity, %"),
			_on("Pressure", "Pressure, hPa"), _on("Lightning", "Lightning, /min")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var p := c.weather("precip")
			var k := c.weather("precip_kind")
			var kind := func(n: float) -> int:
				var t := c.r(C.OP_ROUND, [k])
				var e := c.r(C.OP_EQ, [t, c.num(n)])
				return c.r(C.OP_SEL, [e, p, c.num(0)])
			return {
				"Rain": func() -> int: return kind.call(0.0),
				"Snow": func() -> int: return kind.call(1.0),
				"Hail": func() -> int: return kind.call(2.0),
				"Wind": c.weather("wind"), "Gust": c.weather("gust"), "Direction": c.weather("wind_dir"),
				"Temperature": c.weather("temp"), "Humidity": c.weather("rh"), "Pressure": c.weather("pressure"),
				"Lightning": c.weather("lightning"),
			},
	}))
	L.append(_def({
		"type": "in.state", "category": "input", "title": "State Channel",
		"description": "A state of the material (Wet, Puddles, Frozen, Snow…), 0..1, by name — the same channels as in the material editor (uState_<name>). Set in the States panel, or by the weather.",
		"keywords": ["wet", "frozen", "snow", "puddle", "material", "state"],
		"props": [_text("name", "Channel", "Wet")],
		"ports": {"inputs": [], "outputs": [_on("Amount", "Amount"), _on("Trend", "Trend")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var ch := c.channel(key(c.prop("name")))
			return {"Amount": ch["amount"], "Trend": ch["trend"]},
	}))
	L.append(_def({
		"type": "in.param", "category": "input", "title": "Parameter",
		"description": "A named value with a slider in the panel; a game sets it by name.",
		"props": [_text("name", "Name", "Amount"), {"id": "value", "type": "number", "label": "Default", "default": 1},
			{"id": "min", "type": "number", "label": "Min", "default": 0}, {"id": "max", "type": "number", "label": "Max", "default": 1},
			_text("unit", "Unit", "")],
		"ports": {"inputs": [], "outputs": [_on("Value", "Value")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var n := func(id: String, d: float) -> float:
				var x := BpScriptRuntime.number(c.prop(id))
				return x if is_finite(x) else d
			return {"Value": c.param(key(c.prop("name")), n.call("value", 1.0), n.call("min", 0.0), n.call("max", 1.0), key(c.prop("unit")))},
	}))
	L.append(_def({
		"type": "in.value", "category": "input", "title": "Value",
		"ports": {"inputs": [_num("Value", "Value", 1)], "outputs": [_on("Value", "Value")]},
		"gd": func(c: BpSoundContext) -> Dictionary: return {"Value": c.inp("Value")},
	}))
	L.append(_def({
		"type": "in.trigger", "category": "input", "title": "Trigger",
		"description": "A pulse: the button in the panel (and trigger(name) in a game), or random ones at Rate per second (Poisson).",
		"props": [_text("name", "Name", "Strike")],
		"ports": {"inputs": [_num("Rate", "Rate, /s", 0)], "outputs": [_on("Trigger", "Trigger")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var t := c.trigger(key(c.prop("name")))
			if not c.linked("Rate") and BpScriptRuntime.number(c.prop("Rate")) == 0.0:
				return {"Trigger": func() -> int: return c.r(C.OP_TRIG, [t])}
			var o := c.obj("poisson", C.OBJ_POISSON)
			var rate := c.inp("Rate")
			return {"Trigger": func() -> int:
				var a := c.r(C.OP_TRIG, [t])
				var b := c.r(C.OP_POISSON, [o, rate])
				return c.r(C.OP_MAX, [a, b])},
	}))
	L.append(_def({
		"type": "in.time", "category": "input", "title": "Time",
		"ports": {"inputs": [], "outputs": [_on("Seconds", "Seconds")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var s := c.state("time")
			var step := c.r(C.OP_DIV, [c.num(1), c.sr()])
			c.run(C.OP_ADD, [s, s, step])
			return {"Seconds": s},
	}))

	# ------------------------------------------------------------------ signal
	L.append(_def({
		"type": "sig.math", "category": "signal", "title": "Math",
		"props": [{"id": "op", "type": "select", "label": "Operation", "default": "multiply",
			"options": MATH_OPS.map(func(v: String) -> Dictionary: return {"value": v, "label": MATH_TITLES[v]})}],
		"ports": {"inputs": [_num("A", "A", 0), _num("B", "B", 1)], "outputs": [_on("Value", "Value")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var op := key(c.prop("op"))
			if not MATH_OPS.has(op):
				op = "multiply"
			var a := c.inp("A")
			var b := c.inp("B")
			return {"Value": func() -> int: return _math(c, op, a, b)},
	}))
	L.append(_def({
		"type": "sig.maprange", "category": "signal", "title": "Map Range",
		"props": [{"id": "clamp", "type": "boolean", "label": "Clamp", "default": true}],
		"ports": {"inputs": [_num("Value", "Value", 0), _num("FromMin", "From Min", 0), _num("FromMax", "From Max", 1), _num("ToMin", "To Min", 0), _num("ToMax", "To Max", 1)],
			"outputs": [_on("Value", "Value")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var v := c.inp("Value")
			var f0 := c.inp("FromMin")
			var f1 := c.inp("FromMax")
			var t0 := c.inp("ToMin")
			var t1 := c.inp("ToMax")
			var clamp_on: bool = c.prop("clamp") != false
			# без ограничения в вебе выражение t не в скобках: (ToMax - ToMin) * (V - FromMin) / (…) - сначала умножение
			return {"Value": func() -> int:
				if clamp_on:
					var num := c.r(C.OP_SUB, [v, f0])
					var span := c.r(C.OP_SUB, [f1, f0])
					var den := c.r(C.OP_OR, [span, c.num(1e-9)])
					var t := c.r(C.OP_CLAMP, [c.r(C.OP_DIV, [num, den]), c.num(0), c.num(1)])
					var m := c.r(C.OP_MUL, [c.r(C.OP_SUB, [t1, t0]), t])
					return c.r(C.OP_ADD, [t0, m])
				var rng := c.r(C.OP_SUB, [t1, t0])
				var num2 := c.r(C.OP_SUB, [v, f0])
				var prod := c.r(C.OP_MUL, [rng, num2])
				var span2 := c.r(C.OP_SUB, [f1, f0])
				var den2 := c.r(C.OP_OR, [span2, c.num(1e-9)])
				return c.r(C.OP_ADD, [t0, c.r(C.OP_DIV, [prod, den2])])},
	}))
	L.append(_def({
		"type": "sig.smooth", "category": "signal", "title": "Smooth",
		"description": "Follows the input with a time constant (one pole): no clicks when a value jumps.",
		"ports": {"inputs": [_num("Value", "Value", 0), _num("Time", "Time, s", 0.5)], "outputs": [_on("Value", "Value")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var o := c.obj("lag", C.OBJ_LAG)
			var x := c.inp("Value")
			var t := c.inp("Time")
			return {"Value": func() -> int: return c.r(C.OP_LAG, [o, x, t])},
	}))
	L.append(_def({
		"type": "sig.noise", "category": "signal", "title": "Noise",
		"props": [_select("color", "Colour", "white", ["white", "pink", "brown"])],
		"ports": {"inputs": [_num("Amplitude", "Amplitude, Pa", 0.02)], "outputs": [_on("Signal", "Signal")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var o := c.obj("noise", C.OBJ_NOISE)
			var col := key(c.prop("color"))
			var m := 1 if col == "pink" else 2 if col == "brown" else 0
			var amp := c.inp("Amplitude")
			return {"Signal": func() -> int:
				var s := c.r(C.OP_NOISE, [o, m])
				return c.r(C.OP_MUL, [s, amp])},
	}))
	L.append(_def({
		"type": "sig.osc", "category": "signal", "title": "Oscillator",
		"props": [_select("shape", "Shape", "sine", OSC)],
		"ports": {"inputs": [_num("Frequency", "Frequency, Hz", 440), _num("Amplitude", "Amplitude, Pa", 0.02)], "outputs": [_on("Signal", "Signal")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var o := c.obj("osc", C.OBJ_OSC)
			var shape := maxi(0, OSC.find(key(c.prop("shape"))))
			var f := c.inp("Frequency")
			var amp := c.inp("Amplitude")
			return {"Signal": func() -> int:
				var s := c.r(C.OP_OSC, [o, shape, f])
				return c.r(C.OP_MUL, [s, amp])},
	}))
	L.append(_def({
		"type": "sig.random", "category": "signal", "title": "Random",
		"description": "A random value between Min and Max, new one Rate times a second (Glide: smooth steps).",
		"props": [{"id": "glide", "type": "boolean", "label": "Glide", "default": true}],
		"ports": {"inputs": [_num("Rate", "Rate, /s", 0.5), _num("Min", "Min", 0), _num("Max", "Max", 1)], "outputs": [_on("Value", "Value")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var o := c.obj("hold", C.OBJ_HOLD)
			var mn := c.inp("Min")
			var mx := c.inp("Max")
			var rate := c.inp("Rate")
			var glide := 0 if c.prop("glide") == false else 1
			return {"Value": func() -> int:
				var span := c.r(C.OP_SUB, [mx, mn])
				var h := c.r(C.OP_HOLD, [o, rate, glide])
				var m := c.r(C.OP_MUL, [span, h])
				return c.r(C.OP_ADD, [mn, m])},
	}))
	L.append(_def({
		"type": "sig.filter", "category": "signal", "title": "Filter",
		"props": [_select("type", "Type", "lowpass", FILTERS)],
		"ports": {"inputs": [_sig("Signal", "Signal"), _num("Frequency", "Frequency, Hz", 1000), _num("Q", "Q", 0.707), _num("Gain", "Gain, dB", 0)],
			"outputs": [_on("Signal", "Signal")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var o := c.obj("bq", C.OBJ_BIQUAD)
			var t := key(c.prop("type"))
			if not FILTERS.has(t):
				t = "lowpass"
			var f := c.inp("Frequency")
			var q := c.inp("Q")
			var g := c.inp("Gain")
			c.every(32, func() -> void: c.run(C.OP_BQ_SET, [o, BQ[t], f, q, g]))
			var x := c.inp("Signal")
			return {"Signal": func() -> int: return c.r(C.OP_BQ_TICK, [o, x])},
	}))
	L.append(_def({
		"type": "sig.delay", "category": "signal", "title": "Delay",
		"ports": {"inputs": [_sig("Signal", "Signal"), _num("Time", "Time, s", 0.25), _num("Feedback", "Feedback", 0)], "outputs": [_on("Signal", "Signal")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var o := c.obj("delay", C.OBJ_DELAY, [4])
			var x := c.inp("Signal")
			var t := c.inp("Time")
			var fb := c.inp("Feedback")
			return {"Signal": func() -> int:
				var k := c.r(C.OP_CLAMP, [fb, c.num(-0.98), c.num(0.98)])
				return c.r(C.OP_DELAY, [o, x, t, k])},
	}))
	L.append(_def({
		"type": "sig.gain", "category": "signal", "title": "Stereo Gain",
		"ports": {"inputs": [_sig("L", "Left"), _sig("R", "Right"), _num("Gain", "Gain, dB", 0)], "outputs": [_on("L", "Left"), _on("R", "Right")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var gain := c.inp("Gain")
			var e := c.r(C.OP_DIV, [gain, c.num(20)])
			var g := c.r(C.OP_POW, [c.num(10), e])
			var l := c.inp("L")
			var rr := c.inp("R") if c.linked("R") else l
			return {"L": func() -> int: return c.r(C.OP_MUL, [l, g]), "R": func() -> int: return c.r(C.OP_MUL, [rr, g])},
	}))
	L.append(_def({
		"type": "sig.mix", "category": "signal", "title": "Mix",
		"description": "Sum of up to four stereo pairs (a pair with only Left connected is mono: both sides).",
		"ports": {"inputs": [_sig("AL", "A Left"), _sig("AR", "A Right"), _sig("BL", "B Left"), _sig("BR", "B Right"), _sig("CL", "C Left"), _sig("CR", "C Right"),
			_sig("DL", "D Left"), _sig("DR", "D Right")], "outputs": [_on("L", "Left"), _on("R", "Right")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var ls: Array = []
			var rs: Array = []
			for k in ["A", "B", "C", "D"]:
				if not c.linked(k + "L") and not c.linked(k + "R"):
					continue
				var lv := c.inp(k + "L")
				ls.append(lv)
				rs.append(c.inp(k + "R") if c.linked(k + "R") else lv)
			var sum := func(xs: Array) -> int:
				if xs.is_empty():
					return c.num(0)
				var acc: int = xs[0]
				if xs.size() == 1:
					return acc
				for i in range(1, xs.size()):
					acc = c.r(C.OP_ADD, [acc, xs[i]])
				return acc
			return {"L": func() -> int: return sum.call(ls), "R": func() -> int: return sum.call(rs)},
	}))
	L.append(_def({
		"type": "sig.pan", "category": "signal", "title": "Pan",
		"ports": {"inputs": [_sig("Signal", "Signal"), _num("Azimuth", "Azimuth, °", 0)], "outputs": [_on("L", "Left"), _on("R", "Right")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var o := c.obj("pan", C.OBJ_PAN)
			var az := c.inp("Azimuth")
			c.every(64, func() -> void:
				var a := c.r(C.OP_MUL, [az, c.num(PI)])
				var b := c.r(C.OP_DIV, [a, c.num(180)])
				c.run(C.OP_PAN, [o, b]))
			var s := c.inp("Signal")
			return {
				"L": func() -> int: return c.r(C.OP_MUL, [s, c.field(o, C.F_G0)]),
				"R": func() -> int: return c.r(C.OP_MUL, [s, c.field(o, C.F_G1)]),
			},
	}))
	L.append(_def({
		"type": "sig.distance", "category": "signal", "title": "Distance",
		"description": "A source given at 1 m heard at a distance: 1/r, the air on the path (ISO 9613-1 for the weather), the travel delay, the direction.",
		"props": [{"id": "delay", "type": "boolean", "label": "Travel delay", "default": false}],
		"ports": {"inputs": [_sig("Signal", "Signal at 1 m, Pa"), _num("Distance", "Distance, m", 10), _num("Azimuth", "Azimuth, °", 0)],
			"outputs": [_on("L", "Left"), _on("R", "Right")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var o := c.obj("dist", C.OBJ_DISTANCE)
			var x := c.inp("Signal")
			var d := c.inp("Distance")
			var az := c.inp("Azimuth")
			c.run(C.OP_DIST, [o, x, d, az, 1 if c.prop("delay") == true else 0])
			return _stereo(c, o),
	}))

	# ------------------------------------------------------------------ impacts
	L.append(_def({
		"type": "src.rain", "category": "impacts", "title": "Rain",
		"description": "Raindrops on a surface around the listener: Marshall–Palmer sizes for the rate, terminal speed (Atlas 1973), Poisson in time and space. Near disc — every drop at its place; far ring — thinned, the same spectrum and level (Campbell). Surface height: 0 for the ground, the canopy or a roof above.",
		"keywords": ["drops", "precipitation", "marshall", "palmer"],
		"ports": {"inputs": [_num("Rate", "Rate, mm/h", 8), _num("Near", "Near radius, m", 6), _num("Far", "Far radius, m", 40), _num("Height", "Surface height, m", 0),
			_num("Ear", "Ear height, m", 1.7), _num("Cover", "Cover", 1), _num("Events", "Events per zone, /s", 2500)],
			"outputs": [_oi("Impacts", "Impacts"), _on("Flux", "Drops, /(m²·s)")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var o := c.obj("rain", C.OBJ_PRECIP, [0])
			_precip(c, o, false)
			c.run(C.OP_PRECIP, [o])
			c.meter("Drops on the surface", func() -> int: return c.field(o, C.F_FLUX), "/(m²·s)")
			c.meter("Drops in the near disc", func() -> int: return c.field(o, C.F_TRUEN), "/s")
			return {"Impacts": C.stream(o), "Flux": func() -> int: return c.field(o, C.F_FLUX)},
	}))
	L.append(_def({
		"type": "src.hail", "category": "impacts", "title": "Hail",
		"description": "Hailstones: exponential sizes (Cheng & English 1983) 5–50 mm, Λ per mm; terminal speed 8.445·D^0.553 (D in cm; Knight & Heymsfield 1983); rate as water equivalent.",
		"ports": {"inputs": [_num("Rate", "Rate, mm/h", 10), _num("Lambda", "Λ, 1/mm", 0.45), _num("Near", "Near radius, m", 6), _num("Far", "Far radius, m", 30),
			_num("Height", "Surface height, m", 0), _num("Ear", "Ear height, m", 1.7), _num("Cover", "Cover", 1), _num("Events", "Events per zone, /s", 1500)],
			"outputs": [_oi("Impacts", "Impacts")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var o := c.obj("hail", C.OBJ_PRECIP, [1])
			_precip(c, o, true)
			c.run(C.OP_PRECIP, [o])
			c.meter("Hailstones on the surface", func() -> int: return c.field(o, C.F_FLUX), "/(m²·s)")
			return {"Impacts": C.stream(o)},
	}))
	L.append(_def({
		"type": "src.drips", "category": "impacts", "title": "Drips",
		"description": "Drops falling from leaves, eaves, a roof edge after the rain: one size (3–6 mm from leaf tips), speed √(2gh) up to terminal.",
		"ports": {"inputs": [_num("Rate", "Rate, /s", 6), _num("Size", "Drop, mm", 4.5), _num("Fall", "Fall height, m", 4), _num("Radius", "Radius, m", 6),
			_num("Height", "Surface height, m", 0), _num("Ear", "Ear height, m", 1.7)], "outputs": [_oi("Impacts", "Impacts")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var o := c.obj("drips", C.OBJ_DRIPS)
			var a := [c.inp("Rate"), c.inp("Size"), c.inp("Fall"), c.inp("Radius")]
			var h := c.inp("Height")
			var ear := c.inp("Ear")
			var dh := c.r(C.OP_SUB, [h, ear])
			c.run(C.OP_DRIPS, [o] + a + [dh])
			return {"Impacts": C.stream(o)},
	}))
	L.append(_def({
		"type": "src.particles", "category": "impacts", "title": "Particle Impacts",
		"description": "Impacts sent from outside on a channel: collisions of the particle system, debris, footsteps of a game — position relative to the listener, speed, mass, size, liquid or solid. In the editor: the Particles panel feeds it.",
		"keywords": ["particles", "collision", "external", "game"],
		"props": [_text("channel", "Channel", "particles")],
		"ports": {"inputs": [], "outputs": [_oi("Impacts", "Impacts")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var e := c.ext(key(c.prop("channel")))
			c.run(C.OP_EXT, [e])
			return {"Impacts": C.stream(e)},
	}))
	L.append(_def({
		"type": "src.foliage", "category": "impacts", "title": "Leaves in the Wind",
		"description": "Leaves knocking together as they flutter (f = St·U/chord) above an onset speed: impacts for a Surface of leaves.",
		"ports": {"inputs": [_num("Wind", "Wind, m/s", 5), _num("Leaves", "Leaves", 3000), _num("Radius", "Radius, m", 12), _num("Height", "Canopy height, m", 7),
			_num("Ear", "Ear height, m", 1.7), _num("Onset", "Onset, m/s", 1.5), _num("Mass", "Leaf mass, g", 0.6), _num("Chord", "Leaf size, m", 0.07)],
			"outputs": [_oi("Impacts", "Impacts")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var o := c.obj("foliage", C.OBJ_FOLIAGE)
			var w := c.inp("Wind")
			var n := c.inp("Leaves")
			var rad := c.inp("Radius")
			var h := c.inp("Height")
			var ear := c.inp("Ear")
			var a := [c.inp("Onset"), c.inp("Mass"), c.inp("Chord")]
			var dh := c.r(C.OP_SUB, [h, ear])
			c.run(C.OP_FOLIAGE, [o, w, n, rad, dh] + a)
			c.meter("Leaf knocks", func() -> int: return c.field(o, C.F_RATE), "/s")
			return {"Impacts": C.stream(o)},
	}))
	L.append(_def({
		"type": "src.merge", "category": "impacts", "title": "Merge Impacts",
		"ports": {"inputs": [_imp("A", "A"), _imp("B", "B"), _imp("C", "C"), _imp("D", "D")], "outputs": [_oi("Impacts", "Impacts")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var o := c.obj("merge", C.OBJ_MERGE)
			var s := [c.inp("A"), c.inp("B"), c.inp("C"), c.inp("D")]
			# в вебе `o.tick(A, B, C, D)` стоит в выражении потребителя; слияние без случайных чисел, поэтому
			# одна команда при первом чтении даёт то же
			return {"Impacts": func() -> int:
				c.run(C.OP_MERGE, [o] + s)
				return C.stream(o)},
	}))
	L.append(_def({
		"type": "src.split", "category": "impacts", "title": "Split Impacts",
		"description": "Sends every hit to one output by the weights — what share of the ground each surface covers (grass, a road, puddles…).",
		"ports": {"inputs": [_imp("Impacts", "Impacts"), _num("WA", "Share A", 1), _num("WB", "Share B", 1), _num("WC", "Share C", 0), _num("WD", "Share D", 0)],
			"outputs": [_oi("A", "A"), _oi("B", "B"), _oi("C", "C"), _oi("D", "D")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var o := c.obj("split", C.OBJ_SPLIT)
			var s := c.inp("Impacts")
			var w := [c.inp("WA"), c.inp("WB"), c.inp("WC"), c.inp("WD")]
			c.run(C.OP_SPLIT, [o, s] + w)
			return {"A": C.stream(o, 0), "B": C.stream(o, 1), "C": C.stream(o, 2), "D": C.stream(o, 3)},
	}))

	# ------------------------------------------------------------------ surfaces
	L.append(_def({
		"type": "srf.surface", "category": "surface", "title": "Surface",
		"description": "Turns impacts into sound by the material and its state: contact noise, plate radiation and resonant modes (thin structures), bubbles (water), film splash (wet), knocks (gravel, litter). Water, Ice and Snow are shares of the area: a hit there sounds as a puddle, ice, snow.",
		"keywords": ["material", "impact", "roof", "puddle", "leaves", "metal", "water"],
		"props": [{"id": "material", "type": "select", "label": "Material", "default": "asphalt",
			"options": MATERIAL_KEYS.map(func(v: String) -> Dictionary: return {"value": v, "label": v.substr(0, 1).to_upper() + v.substr(1)})}],
		"ports": {"inputs": [_imp("Impacts", "Impacts"), _num("Wet", "Wetness", 0), _num("Water", "Water (puddles)", 0), _num("Ice", "Ice", 0), _num("Snow", "Snow cover", 0),
			_num("Gain", "Gain, dB", 0)], "outputs": [_on("L", "Left"), _on("R", "Right")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var o := c.obj("surface", C.OBJ_SURFACE)
			var m := MATERIAL_KEYS.find(key(c.prop("material")))
			if m < 0:
				m = 0
			var a := [c.inp("Wet"), c.inp("Water"), c.inp("Ice"), c.inp("Snow"), c.inp("Gain")]
			c.every(64, func() -> void: c.run(C.OP_SURFACE_SET, [o, m] + a))
			var s := c.inp("Impacts")
			c.run(C.OP_SURFACE, [o, s])
			return _stereo(c, o),
	}))
	L.append(_def({
		"type": "srf.bubbles", "category": "surface", "title": "Bubbles",
		"description": "Running water — a brook, a waterfall, surf: Minnaert bubbles (van den Doel 2005) with a power-law radius distribution (Deane & Stokes 2002).",
		"keywords": ["brook", "stream", "water", "river", "waterfall"],
		"ports": {"inputs": [_num("Rate", "Rate, /s", 400), _num("Min", "Min radius, mm", 0.3), _num("Max", "Max radius, mm", 6), _num("Exponent", "Exponent", 1.5),
			_num("Excursion", "Excursion", 0.02), _num("Distance", "Distance, m", 4), _num("Width", "Width", 0.6)], "outputs": [_on("L", "Left"), _on("R", "Right")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var o := c.obj("bubbles", C.OBJ_BUBBLES)
			var a: Array = []
			for p in ["Rate", "Min", "Max", "Exponent", "Excursion", "Distance", "Width"]:
				a.append(c.inp(p))
			c.run(C.OP_BUBBLES, [o] + a)
			return _stereo(c, o),
	}))

	# ------------------------------------------------------------------ wind
	L.append(_def({
		"type": "wind.gusts", "category": "wind", "title": "Wind",
		"description": "Wind at a height from the 10 m wind: log profile with the roughness, turbulence (Ornstein–Uhlenbeck, time scale L/U) whose intensity comes from the gust factor (G = 1 + 3.5·I) or 1/ln(z/z₀).",
		"ports": {"inputs": [_num("Wind", "Wind at 10 m, m/s", 5), _num("Gust", "Gust, m/s", 0), _num("Height", "Height, m", 2), _num("Roughness", "Roughness z₀, m", 0.05),
			_num("Length", "Length scale, m", 100)], "outputs": [_on("Speed", "Speed, m/s"), _on("Mean", "Mean, m/s"), _on("Turbulence", "Turbulence")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var o := c.obj("gusts", C.OBJ_GUSTS)
			var a: Array = []
			for p in ["Wind", "Gust", "Height", "Roughness", "Length"]:
				a.append(c.inp(p))
			c.run(C.OP_GUSTS, [o] + a)
			c.meter("Wind at the listener", func() -> int: return c.field(o, C.F_U), "m/s")
			return {"Speed": func() -> int: return c.field(o, C.F_U), "Mean": func() -> int: return c.field(o, C.F_MEAN),
				"Turbulence": func() -> int: return c.field(o, C.F_I)},
	}))
	L.append(_def({
		"type": "wind.aeolian", "category": "wind", "title": "Aeolian Tones",
		"description": "Twigs, branches, wires singing in the wind: vortex shedding at St·U/d, dipole level by Curle (St·ρ·U³·C_L′·l_c / 4cr), many incoherent elements.",
		"keywords": ["twigs", "branches", "wires", "whistle", "strouhal"],
		"ports": {"inputs": [_num("Wind", "Wind, m/s", 6), _num("Count", "Elements", 2000), _num("DMin", "Diameter min, mm", 2), _num("DMax", "Diameter max, mm", 25),
			_num("Length", "Element length, m", 0.4), _num("RMin", "Distance min, m", 3), _num("RMax", "Distance max, m", 30), _num("St", "Strouhal", 0.2),
			_num("Lift", "Lift coefficient", 0.4)], "outputs": [_on("L", "Left"), _on("R", "Right")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var o := c.obj("aeolian", C.OBJ_AEOLIAN)
			var a: Array = []
			for p in ["Wind", "Count", "DMin", "DMax", "Length", "RMin", "RMax", "St", "Lift"]:
				a.append(c.inp(p))
			c.run(C.OP_AEOLIAN, [o] + a)
			return _stereo(c, o),
	}))
	L.append(_def({
		"type": "wind.ear", "category": "wind", "title": "Wind at the Ear",
		"description": "Turbulent pressure on the head (not radiated sound): C·ρ·I·U², eddies larger than the head and the −5/3 slope above.",
		"ports": {"inputs": [_num("Wind", "Wind, m/s", 5), _num("Turbulence", "Turbulence", 0.2), _num("C", "Coefficient", 0.02), _num("Shelter", "Shelter", 0)],
			"outputs": [_on("L", "Left"), _on("R", "Right")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var o := c.obj("ear", C.OBJ_EAR)
			var a: Array = []
			for p in ["Wind", "Turbulence", "C", "Shelter"]:
				a.append(c.inp(p))
			var rho := c.field(-1, C.F_AIR_RHO)
			c.run(C.OP_EAR, [o] + a + [rho])
			return _stereo(c, o),
	}))
	L.append(_def({
		"type": "wind.whistle", "category": "wind", "title": "Cavity Whistle",
		"description": "A bottle, a gap in a frame, a hollow branch: Helmholtz resonance excited when the shedding over the opening (St·U/w) locks in.",
		"ports": {"inputs": [_num("Wind", "Wind, m/s", 8), _num("Opening", "Opening width, cm", 2), _num("Area", "Neck area, cm²", 3), _num("Volume", "Volume, L", 0.7),
			_num("Neck", "Neck length, cm", 3), _num("Level", "Level", 0.002), _num("Distance", "Distance, m", 2)], "outputs": [_on("Signal", "Signal")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var o := c.obj("whistle", C.OBJ_WHISTLE)
			var a: Array = []
			for p in ["Wind", "Opening", "Area", "Volume", "Neck", "Level", "Distance"]:
				a.append(c.inp(p))
			return {"Signal": func() -> int:
				var ac := c.field(-1, C.F_AIR_C)
				var rho := c.field(-1, C.F_AIR_RHO)
				return c.r(C.OP_WHISTLE, [o] + a + [ac, rho])},
	}))

	# ------------------------------------------------------------------ thunder
	L.append(_def({
		"type": "thd.lightning", "category": "thunder", "title": "Lightning",
		"description": "Thunder of a strike: N-waves of a tortuous channel (Ribner & Roy 1982; Few 1986), air absorption, refraction shadow, return strokes; roll texture and clap as in TerraSoundThunder. Rate: strikes per minute (the weather), Trigger: one now.",
		"keywords": ["thunder", "storm", "strike"],
		"props": [{"id": "texture", "type": "boolean", "label": "Roll texture", "default": true}],
		"ports": {"inputs": [_num("Trigger", "Trigger", 0), _num("Rate", "Rate, /min", 0), _num("Distance", "Distance, m", 2500), _num("Spread", "Spread", 0.8),
			_num("Bearing", "Bearing, °", 30), _num("Top", "Channel top, m", 3000), _num("Energy", "Energy, J/m", 1e6), _num("Tortuosity", "Tortuosity, °", 16),
			_num("Segment", "Segment, m", 3), _num("Clap", "Clap, dB", 11)], "outputs": [_on("L", "Left"), _on("R", "Right")]},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var o := c.obj("thunder", C.OBJ_THUNDER)
			var a: Array = []
			for p in ["Trigger", "Rate", "Distance", "Spread", "Bearing", "Top", "Energy", "Tortuosity", "Segment", "Clap"]:
				a.append(c.inp(p))
			a[8] = c.r(C.OP_MAX, [c.num(0.5), a[8]])
			c.run(C.OP_THUNDER, [o] + a + [0 if c.prop("texture") == false else 1])
			c.meter("Last strike, nearest point", func() -> int: return c.field(o, C.F_LAST_RMIN), "m")
			return _stereo(c, o),
	}))

	# ------------------------------------------------------------------ output
	L.append(_def({
		"type": "out.sound", "category": "output", "title": "Sound Output",
		"description": "Pressure at the listener, Pa. Full scale: the level that is 0 dBFS (TerraSoundHearing.full_scale_spl, 100 dB SPL by default).",
		"props": [{"id": "fullScale", "type": "number", "label": "Full scale, dB SPL", "default": 100}],
		"ports": {"inputs": [_sig("L", "Left"), _sig("R", "Right")], "outputs": []},
		"gd": func(c: BpSoundContext) -> Dictionary:
			var l := c.inp("L")
			return {"L": l, "R": c.inp("R") if c.linked("R") else l},
	}))
	_list = L
	return _list


## `o.config(Math.max(0, Rate), Near, Far, (Height) - (Ear), Cover, Events, Events, Lambda | 0)` раз в 256 сэмплов.
static func _precip(c: BpSoundContext, o: int, hail: bool) -> void:
	var rate := c.inp("Rate")
	var near := c.inp("Near")
	var far := c.inp("Far")
	var h := c.inp("Height")
	var ear := c.inp("Ear")
	var cover := c.inp("Cover")
	var ev := c.inp("Events")
	var lam := c.inp("Lambda") if hail else c.num(0)
	c.every(256, func() -> void:
		var r := c.r(C.OP_MAX, [c.num(0), rate])
		var dh := c.r(C.OP_SUB, [h, ear])
		c.run(C.OP_PRECIP_CONFIG, [o, r, near, far, dh, cover, ev, ev, lam]))


## Операция узла «Математика» над регистрами a, b (вычисления - как `MATH` в nodes.ts).
static func _math(c: BpSoundContext, op: String, a: int, b: int) -> int:
	match op:
		"add": return c.r(C.OP_ADD, [a, b])
		"subtract": return c.r(C.OP_SUB, [a, b])
		"divide": return c.r(C.OP_SDIV, [a, b])
		"power": return c.r(C.OP_POW, [c.r(C.OP_MAX, [a, c.num(0)]), b])
		"minimum": return c.r(C.OP_MIN, [a, b])
		"maximum": return c.r(C.OP_MAX, [a, b])
		"less": return c.r(C.OP_LT, [a, b])
		"greater": return c.r(C.OP_GT, [a, b])
		"abs": return c.r(C.OP_ABS, [a])
		"sqrt": return c.r(C.OP_SQRT, [c.r(C.OP_MAX, [a, c.num(0)])])
		"exp": return c.r(C.OP_EXP, [a])
		"log10": return c.r(C.OP_LOG10, [c.r(C.OP_MAX, [a, c.num(1e-30)])])
		"sine": return c.r(C.OP_SIN, [a])
		"clamp01": return c.r(C.OP_CLAMP, [a, c.num(0), c.num(1)])
		"dbToGain": return c.r(C.OP_POW, [c.num(10), c.r(C.OP_DIV, [a, c.num(20)])])
	return c.r(C.OP_MUL, [a, b])
