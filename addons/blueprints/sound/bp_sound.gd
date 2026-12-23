@tool
class_name BpSound
extends RefCounted
## Семейство звуковых графов: граф - поток данных на сэмпл, кончается узлом «Звуковой вывод» (давление у
## слушателя, Па); компилируется в программу для `BpSoundNative` (C++): объекты среды и команды на сэмпл.
##
##     var registry := BpSound.registry()
##     var r := BpSound.compile(graph, registry)   # { program, diagnostics, has_errors, params, meters, triggers, … }
##     var engine := BpSoundNative.new()
##     engine.load(r["program"], AudioServer.get_mix_rate(), 1, 2)
##
## Порт packages/sound из blueprintsjs (MIT): те же узлы (`BpSoundNodes`), те же проблемы компилятора и тот же
## порядок вычислений, что у программы JavaScript веба (`compiler.ts`): каждый узел выводится один раз, зависимости -
## первыми; строки узла (`c.line`) - после зависимостей; выходы считаются, только если их читают.

const C := preload("res://addons/blueprints/sound/bp_sound_context.gd")

const TYPE := "sound"
const OUT_SOUND := "out.sound"

## Английские тексты проблем по ключу `diag.<code>` / `warn.<warning>` (как DIAGNOSTIC_TEXTS веба).
const DIAGNOSTIC_TEXTS := {
	"diag.no-output": "Add a Sound Output node",
	"diag.many-outputs": "More than one Sound Output: the first one is used",
	"diag.cycle": "The graph has a loop: the wire is ignored",
	"diag.bad-literal": "Cannot read \"{value}\" on input \"{pin}\"",
	"diag.unknown-node": "Unknown node type \"{type}\"",
	"diag.no-js": "Node \"{title}\" cannot be compiled",
	"diag.compile-error": "{title}: {error}",
	"diag.node-warning": "Node warning",
	"warn.bad-name": "Give the node a name",
	"warn.far-near": "The far radius is smaller than the near radius",
	"warn.same-name": "Another node uses this name",
}


static func plugin() -> Dictionary:
	return {
		"name": "sound",
		"graphTypes": [{"type": TYPE, "title": "Sound", "description": "Physical sound: weather, impacts on surfaces, wind, thunder — compiled to an audio program"}],
		"pinTypes": [
			{"id": BpSoundNodes.NUMBER, "color": "#a1a1a1", "literal": "number"},
			{"id": BpSoundNodes.IMPACTS, "color": "#5aa9e6"},
		],
		"categories": BpSoundNodes.CATEGORIES,
		"nodes": BpSoundNodes.create(),
		"diagnose": func(bp: Dictionary, registry: BpRegistry) -> Array:
			return compile(bp, registry)["diagnostics"] if is_sound(bp) else [],
	}


static func registry(extra: Array = []) -> BpRegistry:
	return BpRegistry.new(extra, [plugin()])


static func is_sound(bp: Dictionary) -> bool:
	return bp.get("type") == TYPE or bp.get("type") == null


## Новый звуковой граф.
static func create(graph_name: String, reg: BpRegistry = null) -> Dictionary:
	return BpSchema.create_blueprint({"name": graph_name, "type": TYPE}, reg if reg != null else registry())


## Подставляет `{name}` из params.
static func format_message(template: String, params: Dictionary = {}) -> String:
	var re := RegEx.create_from_string("\\{(\\w+)\\}")
	var out := template
	for m in re.search_all(template):
		var k := m.get_string(1)
		if params.has(k):
			out = out.replace(m.get_string(), BpScriptRuntime.js_string(params[k]))
	return out


## Ключ словаря проблемы: `warn.<warning>` для предупреждений узлов, иначе `diag.<code>`.
static func diagnostic_key(d: Dictionary) -> String:
	if d.get("code") == "node-warning" and str(d.get("warning", "")) != "":
		return "warn." + str(d["warning"])
	return "diag." + str(d.get("code", ""))


static func diagnostic_message(code: String, params: Dictionary = {}, warning: String = "") -> String:
	var k := diagnostic_key({"code": code, "warning": warning})
	return format_message(DIAGNOSTIC_TEXTS.get(k, k), params)


## Литерал на неподключённом входе: число (`1e-3`, `5,5`), true / false / on / off; иначе null.
static func parse_literal(value: Variant) -> Variant:
	if value is int or value is float:
		var x := float(value)
		return x if is_finite(x) else null
	if value is bool:
		return 1.0 if value else 0.0
	if not (value is String):
		return null
	var s: String = value.strip_edges().to_lower()
	var comma := s.find(",")
	if comma >= 0:
		s = s.substr(0, comma) + "." + s.substr(comma + 1)
	if s == "":
		return null
	if s == "true" or s == "on":
		return 1.0
	if s == "false" or s == "off":
		return 0.0
	# Number() веба понимает и 0x…, 0o…, 0b…
	for pre in [["0x", 16], ["0o", 8], ["0b", 2]]:
		if s.begins_with(pre[0]) and s.length() > 2:
			var v := 0.0
			for ch in s.substr(2):
				var d := "0123456789abcdef".find(ch)
				if d < 0 or d >= pre[1]:
					return null
				v = v * pre[1] + d
			return v
	var x := BpScriptRuntime.number(s)
	return x if is_finite(x) else null


static func ident(s: Variant) -> String:
	var re := RegEx.create_from_string("[^A-Za-z0-9_]")
	return re.sub(str(s), "_", true)


static func clean_name(s: Variant) -> String:
	return "" if s == null else str(s).strip_edges()


## Компилирует граф в программу. options.title: Callable(def, node) -> String (переведённые заголовки).
static func compile(bp: Dictionary, reg: BpRegistry, options: Dictionary = {}) -> Dictionary:
	var k := _Compiler.new(bp, reg, options)
	return k.run()


## Текст программы (вкладка «Программа»): узлы и их команды.
static func listing(result: Dictionary) -> String:
	return result.get("listing", "")


class _Compiler:
	extends RefCounted

	var bp: Dictionary
	var reg: BpRegistry
	var options: Dictionary
	var diagnostics: Array = []
	var _seen := {}
	var nodes := {}
	var incoming := {}
	var readers := {}
	var root: Variant = null
	var done := {}
	var visiting := {}
	# регистры: [вид, значение]; вид 0 - параметр (значение - номер), 1 - константа, 2 - состояние, 3 - временный, 4 - sr
	var vregs: Array = []
	var _consts := {}
	var sr_reg := -1
	var params: Array = []
	var param_index := {}
	var meters: Array = []
	var triggers: Array = []
	var ext_names: Array = []
	var ext_objs: Array = []
	var channels: Array = []
	var objects: Array = []
	var object_names: Array = []
	var main: Array = []
	var meter_code: Array = []
	var marks: Array = []
	var meter_marks: Array = []
	var counter := 0

	func _init(p_bp: Dictionary, p_reg: BpRegistry, p_options: Dictionary) -> void:
		bp = p_bp
		reg = p_reg
		options = p_options

	func report(severity: String, code: String, params_: Dictionary, node_id: Variant, warning: String = "") -> void:
		var message := BpSound.diagnostic_message(code, params_, warning)
		var key := "%s|%s|%s|%s" % [severity, code, node_id if node_id != null else "", message]
		if _seen.has(key):
			return
		_seen[key] = true
		var d := {"severity": severity, "code": code, "message": message}
		if node_id != null:
			d["nodeId"] = node_id
		if warning != "":
			d["warning"] = warning
		if not params_.is_empty():
			d["params"] = params_
		diagnostics.append(d)

	func title(def: Variant, node: Dictionary) -> String:
		if options.get("title") is Callable and def != null:
			return options["title"].call(def, node)
		if str(node.get("title", "")) != "":
			return node["title"]
		return def["title"] if def != null else node.get("type", "")

	# ------------------------------------------------------------------ registers
	func _new_reg(kind: int, value: float) -> int:
		vregs.append([kind, value])
		return vregs.size() - 1

	func constant(x: float) -> int:
		var key := PackedFloat64Array([x]).to_byte_array().hex_encode()
		if _consts.has(key):
			return _consts[key]
		var r := _new_reg(1, x)
		_consts[key] = r
		return r

	func new_temp() -> int:
		return _new_reg(3, 0.0)

	func new_state(_hint: String, init: float) -> int:
		return _new_reg(2, init)

	func new_object(hint: String, type: int, args: Array = []) -> int:
		var a := PackedFloat64Array([type])
		for v in args:
			a.append(float(v))
		objects.append(a)
		object_names.append("o_%s_%s" % [BpSound.ident(hint).substr(0, 16), String.num_int64(counter, 36)])
		counter += 1
		return objects.size() - 1

	func _param(kind: String, name: String, def: float, min_v: float, max_v: float, unit: String) -> int:
		var key := kind + "\n" + name
		if param_index.has(key):
			return param_index[key]
		var i := params.size()
		var r := _new_reg(0, i)
		param_index[key] = r
		params.append({"kind": kind, "name": name, "index": i, "default": def, "min": min_v, "max": max_v, "unit": unit})
		return r

	func weather(key: String) -> int:
		for w in BpSoundWeather.WEATHER:
			if w["key"] == key:
				return _param("weather", key, w["default"], w["min"], w["max"], w["unit"])
		return constant(0)

	func param(c: BpSoundContext, name: String, def: float, min_v: float, max_v: float, unit: String) -> int:
		var n := BpSound.clean_name(name)
		if n == "":
			report("warning", "node-warning", {}, c.node["id"], "bad-name")
			return constant(def)
		return _param("param", n, def, min_v, max_v, unit)

	func channel(c: BpSoundContext, name: String) -> Dictionary:
		var n := BpSound.clean_name(name)
		if n == "":
			report("warning", "node-warning", {}, c.node["id"], "bad-name")
			return {"amount": constant(0), "trend": constant(0)}
		var amount := _param("state", n, 0, 0, 1, "")
		var trend := _param("trend", n, 0, -1, 1, "")
		if not channels.any(func(x: Dictionary) -> bool: return x["name"] == n):
			channels.append({"name": n, "id": BpSound.ident(n)})
		return {"amount": amount, "trend": trend}

	func trigger(name: String) -> int:
		var n := BpSound.clean_name(name)
		if n == "":
			n = "Trigger"
		var i := triggers.find(n)
		if i < 0:
			i = triggers.size()
			triggers.append(n)
		return i

	func meter(c: BpSoundContext, label: String, emit: Callable, unit: String) -> void:
		var i := meters.size()
		var m := {"label": label, "unit": unit, "index": i, "nodeId": c.node["id"]}
		if str(c.node.get("title", "")) != "":
			m["title"] = c.node["title"]
		meters.append(m)
		var keep := c.buf
		c.buf = meter_code
		meter_marks.append([meter_code.size(), "M[%d] · %s" % [i, label]])
		var r: int = emit.call()
		c.run(C.OP_METER, [i, r])
		c.buf = keep

	func ext(channel_name: String) -> int:
		var n := BpSound.clean_name(channel_name)
		if n == "":
			n = "particles"
		var i := ext_names.find(n)
		if i >= 0:
			return ext_objs[i]
		var o := new_object("ext_" + n, C.OBJ_EXTERNAL)
		ext_names.append(n)
		ext_objs.append(o)
		return o

	# ------------------------------------------------------------------ graph
	func linked(node_id: String, pin: String) -> bool:
		return incoming.has(node_id + "\n" + pin)

	func used(node_id: String, pin: String) -> bool:
		return int(readers.get(node_id + "\n" + pin, 0)) > 0

	func _is_impacts(node: Dictionary, pin: String) -> bool:
		var p: Variant = reg.pin(node, "in", pin)
		return p != null and p.get("type") == BpSoundNodes.IMPACTS

	func _zero(node: Dictionary, pin: String) -> int:
		return C.NONE if _is_impacts(node, pin) else constant(0)

	## Вход узла (`c.in` веба).
	func input(c: BpSoundContext, pin: String) -> int:
		var node := c.node
		var src: Variant = incoming.get(node["id"] + "\n" + pin)
		if src != null:
			var from: Variant = nodes.get(src[0])
			if from != null and not from.get("disabled", false):
				if visiting.has(from["id"]):
					report("warning", "cycle", {}, node["id"])
					return _zero(node, pin)
				var o := emit(from)
				var e: Variant = o.get(src[1])
				if e is Callable:
					# поток, который считается при чтении (Merge)
					e = e.call()
					o[src[1]] = e
				if e != null:
					return int(e)
			return _zero(node, pin)
		if _is_impacts(node, pin):
			return C.NONE
		var raw: Variant = null
		if node.get("props") is Dictionary:
			raw = node["props"].get(pin)
		if raw == null:
			for p in reg.ports(node)["inputs"]:
				if p["id"] == pin:
					raw = p.get("default")
		if raw == null or (raw is String and raw == ""):
			return constant(0)
		var x: Variant = BpSound.parse_literal(raw)
		if x == null:
			report("warning", "bad-literal", {"value": BpScriptRuntime.js_string(raw), "pin": pin}, node["id"])
			return constant(0)
		return constant(x)

	## Выводит узел (зависимости - первыми) и возвращает его выходы: пин -> регистр (поток).
	func emit(node: Dictionary) -> Dictionary:
		if done.has(node["id"]):
			return done[node["id"]]
		var def: Variant = reg.get_def(node["type"])
		var outs := {}
		if def == null:
			report("error", "unknown-node", {"type": node["type"]}, node["id"])
			done[node["id"]] = outs
			return outs
		if not (def.get("gd") is Callable):
			report("error", "no-js", {"title": title(def, node)}, node["id"])
			done[node["id"]] = outs
			return outs
		visiting[node["id"]] = true
		var ports := reg.ports(node)
		var c := BpSoundContext.new(self, node, def, ports)
		var own: Array = []
		c.buf = own
		var r: Variant = def["gd"].call(c)
		visiting.erase(node["id"])
		marks.append([main.size(), "%s · %s" % [node["id"], title(def, node).replace("\n", " ").replace("\r", " ")]])
		main.append_array(own)
		c.buf = main
		if r is Dictionary:
			for pin in r:
				if not used(node["id"], pin) and (root == null or node["id"] != root["id"]):
					continue
				var v: Variant = r[pin]
				var pd: Variant = null
				for p in ports["outputs"]:
					if p["id"] == pin:
						pd = p
				if pd != null and pd.get("type") == BpSoundNodes.IMPACTS:
					outs[pin] = v
				elif v is Callable:
					outs[pin] = v.call()
				else:
					outs[pin] = v
		done[node["id"]] = outs
		return outs

	func run() -> Dictionary:
		for n in bp.get("nodes", []):
			nodes[n["id"]] = n
		for l in bp.get("links", []):
			var f: Array = l["from"]
			var t: Array = l["to"]
			if not nodes.has(f[0]) or not nodes.has(t[0]):
				continue
			incoming[t[0] + "\n" + t[1]] = f
			var k: String = f[0] + "\n" + f[1]
			readers[k] = int(readers.get(k, 0)) + 1
		var outputs: Array = bp.get("nodes", []).filter(func(n: Dictionary) -> bool: return n["type"] == BpSound.OUT_SOUND and not n.get("disabled", false))
		if outputs.is_empty():
			report("error", "no-output", {}, null)
		if outputs.size() > 1:
			report("warning", "many-outputs", {}, outputs[1]["id"])
		root = outputs[0] if not outputs.is_empty() else null
		sr_reg = _new_reg(4, 0.0)
		# погода, задающая воздух, есть всегда (температура, влажность, давление)
		var air_t := weather("temp")
		var air_rh := weather("rh")
		var air_p := weather("pressure")
		var out_l := constant(0)
		var out_r := out_l
		var full_scale := 100.0
		if root != null:
			var o := emit(root)
			if o.has("L"):
				out_l = o["L"]
			out_r = o["R"] if o.has("R") else out_l
			var fs: Variant = BpSound.parse_literal(root["props"].get("fullScale") if root.get("props") is Dictionary else null)
			full_scale = 100.0 if fs == null else clampf(fs, 60, 160)
		# регистры: сначала параметры (P), затем остальные по порядку создания
		var np := params.size()
		var remap := PackedInt32Array()
		remap.resize(vregs.size())
		var regs := PackedFloat64Array()
		regs.resize(np)
		for p in params:
			regs[p["index"]] = p["default"]
		var next := np
		for i in vregs.size():
			var vr: Array = vregs[i]
			if vr[0] == 0:
				remap[i] = int(vr[1])
			else:
				remap[i] = next
				next += 1
				regs.append(vr[1] if vr[0] == 1 or vr[0] == 2 else 0.0)
		var code := _remap(main, remap)
		var mcode := _remap(meter_code, remap)
		var objs: Array = []
		for a in objects:
			objs.append(a)
		var program := {
			"regs": regs, "np": np, "sr_reg": remap[sr_reg], "code": code, "meter_code": mcode, "objects": objs,
			"ext": PackedStringArray(ext_names), "ext_obj": PackedInt32Array(ext_objs),
			"out": PackedInt32Array([remap[out_l], remap[out_r]]), "air": PackedInt32Array([remap[air_t], remap[air_rh], remap[air_p]]),
			"nm": maxi(1, meters.size()), "nt": maxi(1, triggers.size()), "full_scale": full_scale,
		}
		var has_errors := diagnostics.any(func(d: Dictionary) -> bool: return d["severity"] == "error")
		return {
			"program": program, "diagnostics": diagnostics, "has_errors": has_errors, "params": params, "meters": meters,
			"triggers": triggers, "channels": channels, "ext": ext_names, "full_scale": full_scale,
			"listing": _listing(code, mcode, regs, np, remap[sr_reg], remap[out_l], remap[out_r]),
		}

	func _remap(src: Array, remap: PackedInt32Array) -> PackedInt32Array:
		var out := PackedInt32Array(src)
		var pc := 0
		while pc < out.size():
			var sig: String = C.SIG[out[pc]]
			for k in sig.length():
				if sig[k] == "r":
					out[pc + 1 + k] = remap[out[pc + 1 + k]]
			pc += 1 + sig.length()
		return out

	func _reg_name(r: int, regs: PackedFloat64Array, np: int, sr: int) -> String:
		if r < np:
			var p: Dictionary = params[r]
			return "P[%d]" % r
		if r == sr:
			return "sr"
		return "r%d" % r

	func _listing(code: PackedInt32Array, mcode: PackedInt32Array, regs: PackedFloat64Array, np: int, sr: int, out_l: int, out_r: int) -> String:
		var lines: Array = ["// sound program: objects, then commands per sample (registers r…, parameters P[…])"]
		for i in params.size():
			var p: Dictionary = params[i]
			lines.append("// P[%d] = %s %s (%s)" % [i, p["kind"], p["name"], BpScript.num(p["default"])])
		for i in objects.size():
			var a: PackedFloat64Array = objects[i]
			var t := int(a[0])
			var args := ""
			match t:
				C.OBJ_PRECIP: args = "sr, rng, \"%s\"" % ("hail" if a[1] != 0 else "rain")
				C.OBJ_DELAY: args = "sr, %s" % BpScript.num(a[1])
				C.OBJ_PAN: args = "2"
				C.OBJ_NOISE, C.OBJ_SPLIT: args = "rng"
				C.OBJ_LAG, C.OBJ_OSC, C.OBJ_EXTERNAL: args = "sr"
				C.OBJ_MERGE, C.OBJ_BIQUAD: args = ""
				C.OBJ_SURFACE, C.OBJ_THUNDER: args = "sr, rng, air, viz"
				C.OBJ_BUBBLES, C.OBJ_AEOLIAN: args = "sr, rng, air"
				C.OBJ_DISTANCE: args = "sr, air"
				_: args = "sr, rng"
			lines.append("const %s = new %s(%s);  // #%d" % [object_names[i], ("Float64Array" if t == C.OBJ_PAN else "H." + C.OBJ_NAMES[t]), args, i])
		var consts: Array = []
		for r in range(np, regs.size()):
			if regs[r] != 0.0 or r == sr:
				consts.append("r%d = %s" % [r, "sr" if r == sr else BpScript.num(regs[r])])
		if not consts.is_empty():
			lines.append("// " + ", ".join(consts))
		lines.append("for (i = 0; i < n; i++) {")
		lines.append_array(_disasm(code, marks, regs, np, sr, "  "))
		lines.append("  L[i] = r%d / pFS; R[i] = r%d / pFS;" % [out_l, out_r])
		if mcode.size() > 0:
			lines.append("  if (i === n - 1) {")
			lines.append_array(_disasm(mcode, meter_marks, regs, np, sr, "    "))
			lines.append("  }")
		lines.append("}")
		return "\n".join(lines)

	func _disasm(code: PackedInt32Array, mk: Array, regs: PackedFloat64Array, np: int, sr: int, indent: String) -> Array:
		var lines: Array = []
		var pc := 0
		var mi := 0
		var ends: Array = []
		while pc < code.size():
			while mi < mk.size() and mk[mi][0] <= pc:
				lines.append(indent + "// " + mk[mi][1])
				mi += 1
			while not ends.is_empty() and ends.back() <= pc:
				ends.pop_back()
				lines.append(indent + "  ".repeat(ends.size()) + "}")
			var op := code[pc]
			var sig: String = C.SIG[op]
			var pad := indent + "  ".repeat(ends.size())
			var a: Array = []
			for k in sig.length():
				var v := code[pc + 1 + k]
				match sig[k]:
					"r": a.append(_reg_name(v, regs, np, sr))
					"o": a.append("air" if v < 0 else object_names[v])
					"s": a.append("NONE" if v < 0 else "%s%s" % [object_names[v >> 2], (".outs[%d]" % (v & 3)) if objects[v >> 2][0] == C.OBJ_SPLIT else ".out"])
					_: a.append(str(v))
			if op == C.OP_EVERY:
				lines.append(pad + "if ((i & %d) === 0) {" % code[pc + 1])
				ends.append(pc + 3 + code[pc + 2])
			elif op == C.OP_FIELD:
				var fname: String = C.FIELD_NAMES[code[pc + 3]]
				lines.append(pad + "%s = %s%s;" % [a[0], "" if fname.begins_with("air.") else a[1], fname if fname.begins_with("[") or fname.begins_with("air.") else "." + fname])
			elif op == C.OP_METER:
				lines.append(pad + "M[%s] = %s;" % [a[0], a[1]])
			elif sig.begins_with("r") and op != C.OP_METER:
				lines.append(pad + "%s = %s(%s);" % [a[0], C.NAMES[op], ", ".join(a.slice(1))])
			else:
				lines.append(pad + "%s(%s);" % [C.NAMES[op], ", ".join(a)])
			pc += 1 + sig.length()
		while not ends.is_empty():
			ends.pop_back()
			lines.append(indent + "  ".repeat(ends.size()) + "}")
		return lines
