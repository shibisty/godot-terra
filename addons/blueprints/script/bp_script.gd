@tool
class_name BpScript
extends RefCounted
## Компилятор графов-сценариев (события, исполнение по exec-проводам, чистые узлы-выражения) в текст GDScript.
##
## Порт `compileBlueprint` из blueprintsjs (packages/dom/src/compile.ts, MIT): тот же обход графа (события по
## `order`, потом по y, x; чистые узлы подставляются выражением, общий вход exec - своей функцией), те же проблемы
## (`duplicate-node`, `unknown-node`, `unreachable`, `dangling-link`, `dangling-pin`, `multiple-inputs`,
## `compile-error`, `cycle`, `unknown-variable`, `node-warning`) и те же комментарии `<id> · <title>`.
## Отличие - язык: веб собирает функцию JavaScript, здесь получается класс GDScript:
##
##     # Пламя (component)
##     extends RefCounted
##     var ctx
##     var _n15_curve            # состояние узлов и выходы exec-узлов - поля класса
##     func run(p_ctx) -> void:  # то, что в вебе тело функции (root, ctx)
##         ctx = p_ctx
##         _n15_curve = ctx.P.curve("custom", "...")
##         ctx.E.on("spawn", _ev_n7)
##     func _ev_n7(__S, __i, __dt) -> void:   # тело обработчика события
##         ...
##
## Обработчики и общие функции - методы (в GDScript лямбда не меняет захваченные переменные, а поля - меняет).
## Узел определяет `compile(c: BpScriptContext)` -> String (операторы) или { outputs: { pin: выражение } }.

## Отступ GDScript.
const TAB := "\t"


## Литерал GDScript числа как в JS `String(num)` (но всегда float: `2` -> `2.0`, иначе GDScript делит нацело).
static func num(v: Variant) -> String:
	var x := float(v)
	if is_nan(x) or is_inf(x):
		return "0.0"
	if x == floorf(x) and absf(x) < 1e15:
		return "%d.0" % int(x)
	for d in range(1, 18):
		var s := String.num(x, d)
		if s.to_float() == x:
			return s if s.contains(".") or s.contains("e") else s + ".0"
	return var_to_str(x)


## Литерал GDScript значения (строки в кавычках, числа - float, массивы и словари - их литералы).
static func lit(v: Variant) -> String:
	if v == null:
		return "null"
	if v is bool:
		return "true" if v else "false"
	if v is int or v is float:
		return num(v)
	if v is String or v is StringName:
		return _quote(str(v))
	if v is Array:
		return "[" + ", ".join(v.map(func(x: Variant) -> String: return lit(x))) + "]"
	if v is Dictionary:
		var parts: Array = []
		for k in v:
			parts.append(_quote(str(k)) + ": " + lit(v[k]))
		return "{" + ", ".join(parts) + "}"
	return _quote(str(v))


static func _quote(s: String) -> String:
	var out := "\""
	for ch in s:
		match ch:
			"\\": out += "\\\\"
			"\"": out += "\\\""
			"\n": out += "\\n"
			"\r": out += "\\r"
			"\t": out += "\\t"
			_:
				var c := ch.unicode_at(0)
				out += ("\\u%04x" % c) if c < 32 or c == 0x2028 or c == 0x2029 else ch
	return out + "\""


## Имя для кода из id: всё, кроме [A-Za-z0-9_], - в "_", впереди цифра - "_". (В вебе ещё `$`, в GDScript его нет.)
static func ident(id: String) -> String:
	var s := ""
	for ch in str(id):
		var c := ch.unicode_at(0)
		var ok := (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 95
		s += ch if ok else "_"
	if s != "" and s.unicode_at(0) >= 48 and s.unicode_at(0) <= 57:
		s = "_" + s
	return s


static func comment_text(s: String) -> String:
	var t := s
	for ch in ["\r\n", "\r", "\n", "\u2028", "\u2029"]:
		t = t.replace(ch, " ")
	return t.strip_edges()


## Каждой непустой строке - отступ.
static func block(code: String, unit: String = TAB) -> String:
	var lines := code.split("\n")
	for i in lines.size():
		if lines[i].strip_edges() != "":
			lines[i] = unit + lines[i]
	return "\n".join(lines)


## Тело блока GDScript: код с отступом или `pass`.
static func body(code: String) -> String:
	return block(code) if code.strip_edges() != "" else TAB + "pass"


## Склейка непустых кусков построчно.
static func join(parts: Array) -> String:
	return "\n".join(parts.filter(func(s: Variant) -> bool: return str(s).strip_edges() != ""))


## Чистый ли узел: не событие и без exec-пинов (считается там, где используется его значение).
static func is_pure(registry: BpRegistry, node: Dictionary) -> bool:
	var def: Variant = registry.get_def(node.get("type", ""))
	if def == null or def.get("event", false):
		return false
	var p := registry.ports(node)
	return not p["inputs"].any(func(x: Dictionary) -> bool: return x["type"] == "exec") and not p["outputs"].any(func(x: Dictionary) -> bool: return x["type"] == "exec")


## Компилирует граф. Никогда не падает на плохом графе: проблемы - в `diagnostics`.
## options: comments (true), title: Callable(def, node) -> String, kind ("component"), header (строки после заголовка).
## Результат: { id, name, code, diagnostics }.
static func compile(bp: Dictionary, registry: BpRegistry, options: Dictionary = {}) -> Dictionary:
	return _Compiler.new(bp, registry, options).run()


## Собирает скрипт из текста. null и сообщение - если GDScript его не принял.
static func build(code: String) -> Dictionary:
	var s := GDScript.new()
	s.source_code = code
	var err := s.reload()
	if err != OK:
		return {"script": null, "error": "GDScript: %s" % error_string(err)}
	return {"script": s, "error": ""}


static func _key(node_id: String, pin_id: String) -> String:
	return node_id + "\n" + pin_id


class _Compiler:
	var bp: Dictionary
	var registry: BpRegistry
	var options: Dictionary
	var nodes := {}
	var data_in := {}
	var exec_out := {}
	var exec_in_count := {}
	var used_out := {}
	var diagnostics: Array = []
	## имя поля -> выражение начального значения (пусто - без него), в порядке объявления
	var declared := {}
	## имя метода -> { params, body } (пустой body - ещё компилируется)
	var methods := {}
	var method_order: Array = []
	## обработчики событий по порядку регистрации: { name, kind, body }
	var handlers: Array = []
	var reached := {}
	var local_counter := 0
	var pure_stack: Array = []

	func _init(p_bp: Dictionary, p_registry: BpRegistry, p_options: Dictionary) -> void:
		bp = p_bp
		registry = p_registry
		options = p_options

	func def_of(n: Dictionary) -> Variant:
		return registry.get_def(n.get("type", ""))

	func run() -> Dictionary:
		for n in bp.get("nodes", []):
			if nodes.has(n["id"]):
				diag("error", "duplicate-node", "Duplicate node id \"%s\"" % n["id"], n["id"], "", null, [n["id"]])
			nodes[n["id"]] = n
		index_links()

		var events: Array = []
		var idx := 0
		for n in bp.get("nodes", []):
			var def: Variant = def_of(n)
			if def == null:
				diag("error", "unknown-node", "Unknown node type \"%s\"" % n.get("type", ""), n["id"], "", null, [n.get("type", "")])
				continue
			if def.get("event", false) and not n.get("disabled", false):
				events.append({"n": n, "def": def, "i": idx})
				idx += 1
		events.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			var oa := float(a["def"].get("order", 0))
			var ob := float(b["def"].get("order", 0))
			if oa != ob:
				return oa < ob
			var pa: Array = a["n"].get("pos", [0, 0])
			var pb: Array = b["n"].get("pos", [0, 0])
			if pa[1] != pb[1]:
				return pa[1] < pb[1]
			if pa[0] != pb[0]:
				return pa[0] < pb[0]
			return a["i"] < b["i"])

		var setup: Array = []
		for e in events:
			reached[e["n"]["id"]] = true
			var code := compile_node(e["n"], "", [])
			if code.strip_edges() != "":
				setup.append(code)

		for n in bp.get("nodes", []):
			var def: Variant = def_of(n)
			if def == null or def.get("event", false) or n.get("disabled", false):
				continue
			if not reached.has(n["id"]) and not BpScript.is_pure(registry, n):
				diag("warning", "unreachable", "Not connected to any event, so it never runs", n["id"])

		var out: Array = []
		if options.get("comments", true):
			out.append("# %s (%s)" % [BpScript.comment_text(str(bp.get("name", bp.get("id", "")))), options.get("kind", bp.get("kind", "component"))])
		out.append("extends RefCounted")
		out.append("")
		out.append("var ctx")
		for v in bp.get("variables", []):
			out.append("var %s = %s" % [variable(v["id"]), BpScript.lit(v["default"] if v.has("default") else default_of(str(v.get("type", "any"))))])
		for name in declared:
			out.append("var %s" % name)
		var run_lines: Array = ["ctx = p_ctx"]
		for name in declared:
			if declared[name] != "":
				run_lines.append("%s = %s" % [name, declared[name]])
		run_lines.append_array(setup)
		out.append("")
		out.append("")
		out.append(method_text("run", "p_ctx", BpScript.join(run_lines)))
		for name in method_order:
			out.append("")
			out.append("")
			out.append(method_text(name, methods[name]["params"], methods[name]["body"]))
		return {"id": bp.get("id", ""), "name": bp.get("name", ""), "code": "\n".join(out) + "\n", "diagnostics": diagnostics, "handlers": handlers}

	## Метод класса. Переменные контекста частицы, на которые ссылается тело, но которых нет в параметрах, объявляются
	## (в вебе общая функция видит их из замыкания).
	func method_text(name: String, params: String, code: String) -> String:
		var have := params.split(",")
		for i in have.size():
			have[i] = have[i].strip_edges()
		var pre: Array = []
		for v in [["__S", "null"], ["__i", "0"], ["__dt", "0.0"], ["__t", "0.0"]]:
			if not have.has(v[0]) and _mentions(code, v[0]):
				pre.append("var %s = %s" % v)
		return "func %s(%s):\n%s" % [name, params, BpScript.body(BpScript.join(pre + [code]))]

	func _mentions(code: String, word: String) -> bool:
		var from := 0
		while true:
			var at := code.find(word, from)
			if at < 0:
				return false
			var end := at + word.length()
			var before_ok := at == 0 or not _word_char(code.unicode_at(at - 1))
			var after_ok := end >= code.length() or not _word_char(code.unicode_at(end))
			if before_ok and after_ok:
				return true
			from = end
		return false

	func _word_char(c: int) -> bool:
		return (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 95

	# ------------------------------------------------------------- провода

	func index_links() -> void:
		var seen := {}
		var order := 0
		for l in bp.get("links", []):
			var f: Array = l.get("from", [])
			var t: Array = l.get("to", [])
			var from: Variant = nodes.get(f[0]) if f.size() > 0 else null
			var to: Variant = nodes.get(t[0]) if t.size() > 0 else null
			if from == null or to == null:
				var nid: Variant = from["id"] if from != null else (to["id"] if to != null else null)
				diag("error", "dangling-link", "Wire to a missing node", nid, "", l)
				continue
			var out_pin: Variant = registry.pin(from, "out", f[1])
			var in_pin: Variant = registry.pin(to, "in", t[1])
			if out_pin == null or in_pin == null:
				diag("error", "dangling-pin", "Wire to a missing pin", (to if out_pin != null else from)["id"], "", l)
				continue
			var sig := "%s.%s>%s.%s" % [f[0], f[1], t[0], t[1]]
			if seen.has(sig):
				continue
			seen[sig] = true
			if in_pin["type"] == "exec":
				var k := BpScript._key(f[0], f[1])
				if not exec_out.has(k):
					exec_out[k] = []
				exec_out[k].append({"l": l, "i": order})
				order += 1
				var ik := BpScript._key(t[0], t[1])
				exec_in_count[ik] = exec_in_count.get(ik, 0) + 1
			else:
				var k := BpScript._key(t[0], t[1])
				if data_in.has(k):
					var label: String = str(in_pin.get("label", in_pin["id"])) if str(in_pin.get("label", "")) != "" else str(in_pin["id"])
					diag("error", "multiple-inputs", "Input \"%s\" has more than one wire" % label, to["id"], in_pin["id"], l, [label])
					continue
				data_in[k] = l
				used_out[BpScript._key(f[0], f[1])] = true
		for k in exec_out:
			var arr: Array = exec_out[k]
			arr.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
				var pa: Array = nodes[a["l"]["to"][0]].get("pos", [0, 0])
				var pb: Array = nodes[b["l"]["to"][0]].get("pos", [0, 0])
				if pa[1] != pb[1]:
					return pa[1] < pb[1]
				if pa[0] != pb[0]:
					return pa[0] < pb[0]
				return a["i"] < b["i"])
			exec_out[k] = arr.map(func(x: Dictionary) -> Dictionary: return x["l"])

	# ------------------------------------------------------------- узлы

	func title(n: Dictionary) -> String:
		var def: Variant = def_of(n)
		if def == null:
			return str(n.get("type", ""))
		var t: Variant = options.get("title")
		if t is Callable:
			return str(t.call(def, n))
		return str(def.get("title", def["type"]))

	## Код исполнения узла `id`, вошедшего через `entry`.
	func emit_exec(id: String, entry: String, stack: Array) -> String:
		var n: Variant = nodes.get(id)
		if n == null:
			return ""
		reached[id] = true
		var k := BpScript._key(id, entry)
		var shared: bool = exec_in_count.get(k, 0) > 1
		var recursive := stack.has(k)
		if shared or recursive:
			var fn := "_%s_%s" % [BpScript.ident(id), BpScript.ident(entry)]
			if not methods.has(fn):
				methods[fn] = {"params": "__S, __i, __dt", "body": ""}
				var code := compile_node(n, entry, stack + [k])
				methods[fn]["body"] = code
				method_order.append(fn)
			return "%s(__S, __i, __dt)" % fn
		return compile_node(n, entry, stack + [k])

	func compile_node(n: Dictionary, entry: String, stack: Array) -> String:
		var def: Variant = def_of(n)
		if def == null:
			return ""
		var ports := registry.ports(n)
		var c := context(n, def, ports["inputs"], entry, stack)
		var code := ""
		if n.get("disabled", false):
			for p in ports["outputs"]:
				if p["type"] == "exec":
					code = c.next(p["id"])
					break
		else:
			var res: Variant = call_compile(def, c)
			if res is Dictionary:
				code = str(res.get("code", ""))
			else:
				code = str(res)
		if code.strip_edges() == "":
			return ""
		if not options.get("comments", true):
			return code.strip_edges()
		return "# %s\n%s" % [BpScript.comment_text("%s · %s" % [n["id"], title(n)]), code.strip_edges()]

	## Выражение выхода чистого узла.
	func pure_output(n: Dictionary, pin_id: String) -> String:
		var def: Variant = def_of(n)
		if def == null:
			return "null"
		if pure_stack.has(n["id"]):
			diag("error", "cycle", "Depends on itself (a loop of data wires)", n["id"])
			return "null"
		pure_stack.append(n["id"])
		var c := context(n, def, registry.ports(n)["inputs"], "", [])
		var res: Variant = call_compile(def, c)
		pure_stack.pop_back()
		var expr: Variant = res if res is String else (res.get("outputs", {}).get(pin_id) if res is Dictionary else null)
		if expr == null:
			diag("error", "compile-error", "No output \"%s\"" % pin_id, n["id"], pin_id)
			return "null"
		return "(%s)" % expr

	func call_compile(def: Dictionary, c: BpScriptContext) -> Variant:
		var f: Variant = def.get("compile")
		if not (f is Callable):
			c.warn("node \"%s\" is display-only and cannot be compiled" % def["type"])
			return ""
		c.error = ""
		var res: Variant = f.call(c)
		if c.error != "":
			diag("error", "compile-error", c.error, c.node["id"])
			return ""
		return res

	func context(n: Dictionary, def: Dictionary, inputs: Array, entry: String, stack: Array) -> BpScriptContext:
		var props := BpRegistry.default_props(def)
		var own: Variant = n.get("props")
		if own is Dictionary:
			props.merge(own, true)
		return BpScriptContext.new(self, n, def, props, inputs, entry, stack)

	# --- службы контекста

	func ctx_in(c: BpScriptContext, pin_id: String) -> String:
		var pin: Variant = null
		for p in c.inputs:
			if p["id"] == pin_id:
				pin = p
		var link: Variant = data_in.get(BpScript._key(c.node["id"], pin_id))
		if link != null:
			var src: Dictionary = nodes[link["from"][0]]
			if BpScript.is_pure(registry, src):
				return pure_output(src, link["from"][1])
			return out_var(src["id"], link["from"][1])
		var value: Variant = c.props[pin_id] if c.props.has(pin_id) else (pin.get("default") if pin != null else null)
		return literal(pin, value)

	func ctx_next(c: BpScriptContext, pin_id: String) -> String:
		var parts: Array = []
		for l in exec_out.get(BpScript._key(c.node["id"], pin_id), []):
			var code := emit_exec(l["to"][0], l["to"][1], c.stack)
			if code.strip_edges() != "":
				parts.append(code)
		return "\n".join(parts)

	func ctx_used(c: BpScriptContext, pin_id: String) -> bool:
		return used_out.has(BpScript._key(c.node["id"], pin_id))

	func ctx_linked(c: BpScriptContext, pin_id: String) -> bool:
		return data_in.has(BpScript._key(c.node["id"], pin_id))

	func ctx_local(hint: String) -> String:
		local_counter += 1
		return "_%s%d" % [BpScript.ident(hint), local_counter]

	func ctx_variable(c: BpScriptContext, id: String) -> String:
		if not bp.get("variables", []).any(func(v: Dictionary) -> bool: return v["id"] == id):
			diag("error", "unknown-variable", "Unknown variable \"%s\"" % id, c.node["id"])
			# поле всё равно объявляется: скрипт собирается (в вебе присваивание неизвестной переменной не падает)
			if not declared.has(variable(id)):
				declared[variable(id)] = ""
		return variable(id)

	func ctx_warn(c: BpScriptContext, message: String) -> void:
		diag("warning", "node-warning", message, c.node["id"])

	func ctx_state(c: BpScriptContext, hint: String, init: String) -> String:
		var name := "_%s_%s" % [BpScript.ident(c.node["id"]), BpScript.ident(hint)]
		if not declared.has(name):
			declared[name] = init
		return name

	## Метод класса (один на имя); `params` - его параметры. Возвращает имя.
	func ctx_method(name: String, params: String, code: String) -> String:
		if not methods.has(name):
			methods[name] = {"params": params, "body": code}
			method_order.append(name)
		return name

	func ctx_handler(name: String, kind: String, code: String) -> void:
		handlers.append({"name": name, "kind": kind, "body": code})

	func out_var(node_id: String, pin_id: String) -> String:
		var name := "_%s_%s" % [BpScript.ident(node_id), BpScript.ident(pin_id)]
		if not declared.has(name):
			declared[name] = ""
		return name

	func variable(id: String) -> String:
		return "v_" + BpScript.ident(id)

	## Литерал неподключённого входа, приведённый к типу пина (как в вебе).
	func literal(pin: Variant, value: Variant) -> String:
		var type: String = str(pin.get("type", "any")) if pin != null else "any"
		match type:
			"number":
				var x: float = 0.0
				if value is int or value is float:
					x = float(value)
				elif value == null:
					return "0.0"
				else:
					var s := str(value).strip_edges()
					if not (s.is_valid_float() or _float_prefix(s) != ""):
						return "0.0"
					x = _float_prefix(s).to_float() if not s.is_valid_float() else s.to_float()
				return BpScript.num(x)
			"boolean":
				return "true" if (value is bool and value) or (value is String and value == "true") else "false"
			"string":
				return BpScript.lit("" if value == null else _js_string(value))
			"element", "elements", "event":
				return "null"
			_:
				return "null" if value == null else BpScript.lit(value)

	## Начало строки, которое читает JS parseFloat ("12px" -> "12").
	func _float_prefix(s: String) -> String:
		var re := RegEx.create_from_string("^[+-]?(\\d+\\.?\\d*|\\.\\d+)([eE][+-]?\\d+)?")
		var m := re.search(s)
		return m.get_string() if m != null else ""

	## Строка как `String(value)` в JS (числа без ".0").
	func _js_string(v: Variant) -> String:
		if v is float and v == floorf(v) and absf(v) < 1e15:
			return str(int(v))
		if v is bool:
			return "true" if v else "false"
		return str(v)

	func default_of(type: String) -> Variant:
		match type:
			"number": return 0.0
			"boolean": return false
			"string": return ""
		return null

	func diag(severity: String, code: String, message: String, node_id: Variant = null, pin_id: String = "", link: Variant = null, args: Variant = null) -> void:
		var d := {"severity": severity, "code": code, "message": message}
		if args != null:
			d["args"] = args
		if node_id != null and str(node_id) != "":
			d["nodeId"] = node_id
		if pin_id != "":
			d["pinId"] = pin_id
		if link != null:
			d["link"] = link
		diagnostics.append(d)
