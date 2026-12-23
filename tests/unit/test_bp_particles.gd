extends BpTest
## Семейство «частицы»: компилятор сценариев (порт @blueprintsjs/dom) и узлы частиц (порт @blueprintsjs/particles)
## дают те же проблемы и тот же набор узлов в коде, что веб; среда выполнения (порт particles-sytem/src/sim) с тем
## же семенем случайных чисел (mulberry32) даёт те же частицы.
## tests/fixtures/particles_web.json: все пресеты веба (проблемы, комментарии узлов в коде, прогон по шагам),
## «плохие» графы (проблемы компилятора) и «упражнение» - два эмиттера почти на все узлы (88 из 92) с прогоном.

var _fixtures: Dictionary


func _load() -> Dictionary:
	if _fixtures.is_empty():
		_fixtures = JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/particles_web.json"))
	return _fixtures


## Отсортированные строки `<id> · <title>` кода GDScript (как `// <id> · <title>` веба).
static func comments(code: String) -> Array:
	var out: Array = []
	for l in code.split("\n"):
		var t := l.strip_edges()
		if t.begins_with("# ") and t.contains(" · "):
			out.append(t.substr(2))
	out.sort()
	return out


## Сверка прогона с вебом: число частиц, имена и порядок эмиттеров, все атрибуты первых частиц.
func _compare_sim(w: BpParticleWorld, trace: Array, what: String) -> void:
	var step := 0
	for tr in trace:
		while step < int(tr["step"]):
			w.step(1.0 / 60.0)
			step += 1
		eq(w.emitters.size(), tr["emitters"].size(), "%s step %d: emitters" % [what, step])
		for k in mini(w.emitters.size(), tr["emitters"].size()):
			var we: Dictionary = tr["emitters"][k]
			var ge: BpParticleEmitter = w.emitters[k]
			eq(ge.name, we["name"], "%s step %d: emitter order" % [what, step])
			eq(ge.S.count, int(we["count"]), "%s step %d %s: count" % [what, step, ge.name])
			var n: int = mini(ge.S.count, we["attrs"]["px"].size())
			var worst := 0.0
			var at := ""
			for a in we["attrs"]:
				var arr: PackedFloat32Array = ge.S.get(a)
				for i in n:
					var d := absf(arr[i] - float(we["attrs"][a][i])) / maxf(1.0, absf(float(we["attrs"][a][i])))
					if d > worst:
						worst = d
						at = "%s[%d] %f vs %f" % [a, i, arr[i], float(we["attrs"][a][i])]
			ok(worst < 1e-5, "%s step %d %s: attributes like the web (worst %s %s)" % [what, step, ge.name, worst, at])


func test_plugin_and_nodes() -> void:
	var registry := BpParticles.registry()
	eq(registry.plugins().map(func(p: Dictionary) -> String: return p["name"]), ["particles", "dom"], "plugins")
	eq(registry.graph_types().map(func(g: Dictionary) -> String: return g["type"]), ["particles", "script"], "graph types")
	var nodes := BpParticlesNodes.create()
	eq(nodes.size(), 72, "72 particle nodes, as in the web")
	var cats := {}
	for c in BpParticlesNodes.CATEGORIES:
		cats[c["id"]] = true
	var types := {}
	for d in nodes:
		ok(str(d["type"]).begins_with("ps."), d["type"])
		eq(d["graph"], "particles", d["type"] + " graph")
		ok(cats.has(d["category"]), d["type"] + " category")
		ok(str(d.get("description", "")) != "", d["type"] + " description")
		ok(registry.get_def(d["type"]) != null, d["type"] + " registered")
		types[d["type"]] = true
	eq(types.size(), nodes.size(), "unique types")
	var in_particles := {}
	for d in registry.list("particles"):
		in_particles[d["type"]] = true
	for t in BpParticles.SHARED_BUILTINS:
		ok(in_particles.has(t), t + " in particle graphs")
	eq(in_particles.size(), 72 + BpParticles.SHARED_BUILTINS.size(), "palette of particle graphs")
	var g := BpParticles.create("Fire", registry)
	has_fields(g, {"type": "particles", "kind": "global", "enabled": true, "variables": [], "nodes": [], "links": []}, "new graph")


func test_every_node_compiles_and_builds() -> void:
	var registry := BpParticles.registry()
	for d in BpParticlesNodes.create():
		var bp := BpParticles.create("One", registry)
		var p := registry.ports_for(d["type"])
		var pure: bool = not (p["inputs"] + p["outputs"]).any(func(x: Dictionary) -> bool: return x["type"] == "exec")
		if d.get("event", false):
			bp["nodes"] = [{"id": "n", "type": d["type"], "pos": [0, 0]}, {"id": "log", "type": "debug.log", "pos": [200, 0]}]
			bp["links"] = [{"from": ["n", "then"], "to": ["log", "exec"]}]
		elif pure:
			bp["nodes"] = [{"id": "ev", "type": "ps.onUpdate", "pos": [0, 0]}, {"id": "n", "type": d["type"], "pos": [0, 100]}, {"id": "log", "type": "debug.log", "pos": [200, 0]}]
			bp["links"] = [{"from": ["ev", "then"], "to": ["log", "exec"]}, {"from": ["n", p["outputs"][0]["id"]], "to": ["log", "value"]}]
		else:
			var ev := "ps.onStart" if d["category"] in ["ps.emitter", "ps.sph", "ps.render"] else "ps.onUpdate"
			bp["nodes"] = [{"id": "ev", "type": ev, "pos": [0, 0]}, {"id": "n", "type": d["type"], "pos": [200, 0]}]
			bp["links"] = [{"from": ["ev", "then"], "to": ["n", "exec"]}]
		var r := BpParticles.compile(bp, registry)
		eq(r["diagnostics"].filter(func(x: Dictionary) -> bool: return x["severity"] == "error"), [], d["type"] + " no errors")
		ok(BpScript.build(r["code"])["script"] != null, d["type"] + " builds as GDScript")
		if d["type"] != "ps.onStart":
			ok(r["code"].contains("ctx.E.") or r["code"].contains("ctx.W.") or r["code"].contains("ctx.P.") or r["code"].contains("__S."), d["type"] + " uses the runtime")


func test_presets_compile_like_the_web() -> void:
	var f := _load()
	var registry := BpParticles.registry()
	var n := 0
	for p in f["presets"]:
		for em in p["project"]["emitters"]:
			var bp := BpSchema.normalize_blueprint(em["blueprint"], registry)
			var r := BpParticles.compile(bp, registry)
			var web: Dictionary = f["compiled"][em["id"]]
			eq(r["diagnostics"], web["diagnostics"], "%s / %s diagnostics" % [p["id"], em["name"]])
			eq(comments(r["code"]), web["comments"], "%s / %s nodes in the code" % [p["id"], em["name"]])
			ok(BpScript.build(r["code"])["script"] != null, "%s / %s builds" % [p["id"], em["name"]])
			n += 1
	eq(n, 44, "44 emitters in 15 presets")


func test_bad_graphs_report_like_the_web() -> void:
	var registry := BpParticles.registry()
	for b in _load()["bad"]:
		var r := BpParticles.compile(b["blueprint"], registry)
		eq(r["diagnostics"], b["diagnostics"], b["blueprint"]["name"] + " diagnostics")
		ok(BpScript.build(r["code"])["script"] != null, b["blueprint"]["name"] + " still builds")
	# общий exec-вход - метод с переменными частицы (в вебе общая функция их не видит)
	var shared: Dictionary = _load()["bad"][0]["blueprint"]
	var code: String = BpParticles.compile(shared, registry)["code"]
	ok(code.contains("func _k_exec(__S, __i, __dt):"), "shared entry is a method")
	ok(code.contains("_k_exec(__S, __i, __dt)"), "and is called with the particle")


func test_exercise_compiles_and_runs_like_the_web() -> void:
	var ex: Dictionary = _load()["exercise"]
	var registry := BpParticles.registry()
	for e in ex["project"]["emitters"]:
		var r := BpParticles.compile(BpSchema.normalize_blueprint(e["blueprint"], registry), registry)
		eq(r["diagnostics"], ex["compiled"][e["id"]]["diagnostics"], e["name"] + " diagnostics")
		eq(comments(r["code"]), ex["compiled"][e["id"]]["comments"], e["name"] + " nodes in the code")
	var w := BpParticleWorld.new(registry)
	w.load(ex["project"], 777)
	for id in w.compiled:
		eq(w.compiled[id]["error"], "", "%s builds" % id)
	var step := 0
	for tr in ex["sim"]:
		while step < int(tr["step"]):
			w.step(1.0 / 60.0)
			step += 1
		eq(w.ripples.size(), int(tr["ripples"]), "step %d ripples" % step)
		for k in tr["emitters"].size():
			var we: Dictionary = tr["emitters"][k]
			var ge: BpParticleEmitter = w.emitters[k]
			# sin веба и libc могут разойтись в последнем бите
			var dp := 0.0
			for q in 3:
				dp = maxf(dp, absf(ge.pos[q] - float(we["pos"][q])))
			ok(dp < 1e-12, "step %d %s emitter position (%s)" % [step, ge.name, dp])
			eq(ge.rate, float(we["rate"]), "step %d %s rate" % [step, ge.name])
			eq(ge.rate_distance, float(we["rateDistance"]), "step %d %s rate over distance" % [step, ge.name])
	var w2 := BpParticleWorld.new(registry)
	w2.load(ex["project"], 777)
	_compare_sim(w2, ex["sim"], "exercise")


func test_presets_run_like_the_web() -> void:
	var f := _load()
	var registry := BpParticles.registry()
	for p in f["presets"]:
		var w := BpParticleWorld.new(registry)
		w.load(p["project"], 12345)
		for id in w.compiled:
			eq(w.compiled[id]["error"], "", "%s %s builds" % [p["id"], id])
		_compare_sim(w, f["sim"][p["id"]], p["id"])


func test_lib_colors_curves_random() -> void:
	eq(BpParticleLib.parse_color("#fff"), [1.0, 1.0, 1.0, 1.0], "#fff")
	ok(absf(BpParticleLib.parse_color("#00000080")[3] - 128.0 / 255.0) < 1e-9, "alpha of #00000080")
	var red := BpParticleLib.parse_color("rgb(255, 0, 0)")
	eq([red[0], red[1], red[2]], [1.0, 0.0, 0.0], "rgb()")
	eq(BpParticleLib.parse_color("nonsense"), [1.0, 1.0, 1.0, 1.0], "anything else is white")
	var g := BpParticleLib.gradient("0:#000000, 1:#ffffff*2")
	eq(g.size(), 1024, "gradient LUT 256×4")
	ok(absf(g[255 * 4] - 2.0) < 1e-6, "*2 brightness at the end")
	var c := BpParticleLib.curve("custom", "0:0, 1:1")
	ok(absf(c[128] - 0.5) < 0.02, "custom curve is smoothed")
	var lib := BpParticleLib.new()
	lib.seed(12345)
	# первые числа mulberry32(12345) (те же, что даёт веб)
	var a := [lib.random(), lib.random(), lib.random()]
	var lib2 := BpParticleLib.new()
	lib2.seed(12345)
	eq([lib2.random(), lib2.random(), lib2.random()], a, "seeded random repeats")
	ok(a.all(func(x: float) -> bool: return x >= 0.0 and x < 1.0), "random is in 0..1")
	ok(absf(BpParticleLib.noise3(0.3, 0.7, 1.1)) <= 1.0, "simplex in −1..1")


func test_locale_covers_every_node_label_and_texture() -> void:
	var ru: Dictionary = BpParticlesLocaleRu.DICT
	var dom: Dictionary = BpScriptLocaleRu.DICT
	for c in BpParticlesNodes.CATEGORIES:
		ok(ru.has("cat." + c["id"]), c["id"])
	var registry := BpParticles.registry()
	for d in BpParticlesNodes.create():
		ok(ru.has("node." + d["type"]), d["type"])
		var p := registry.ports_for(d["type"])
		for x in p["inputs"] + p["outputs"] + d.get("props", []):
			var l := str(x.get("label", ""))
			if l.length() > 1:
				ok(ru.has("label." + l) or dom.has("label." + l), "%s: %s" % [d["type"], l])
	for t in BpParticlesNodes.TEXTURES:
		ok(ru.has("label." + t["label"]), t["id"])
	for t in BpParticles.SHARED_BUILTINS:
		ok(dom.has("node." + t), t)


func test_workbench_opens_presets_and_edits() -> void:
	var wb := BpParticlesWorkbench.new()
	Engine.get_main_loop().root.add_child(wb)
	wb.setup("ru", false, "campfire")
	await Engine.get_main_loop().process_frame
	eq(wb.project["emitters"].size(), 3, "campfire: 3 emitters")
	ok(wb.editor != null, "graph editor of the selected emitter")
	eq(wb.view.world.emitters.size(), 3, "world runs them")
	for id in wb.view.world.compiled:
		eq(wb.view.world.compiled[id]["error"], "", "campfire %s builds" % id)
	wb.call("_add_emitter")
	await Engine.get_main_loop().process_frame
	eq(wb.project["emitters"].size(), 4, "+ emitter")
	eq(wb.view.world.emitters.size(), 4, "and it runs")
	wb.call("_copy_emitter")
	eq(wb.project["emitters"].size(), 5, "copy")
	ok(str(wb.project["emitters"][4]["name"]).ends_with(" (копия)"), "copy name")
	var code: String = wb.call("_code_text")
	ok(code.contains("# n1 · Старт эмиттера"), "code tab uses Russian node titles")
	eq(BpParticlesWorkbench.node_at_line("a\n\t# n7 · Время жизни\n", 2), "n7", "code line -> node")
	var path := "user://particles_test_project.json"
	wb.save_to(path)
	var back: Variant = wb.call("_read_project", path)
	ok(back is Dictionary and back["emitters"].size() == 5, "saved project reads back")
	DirAccess.remove_absolute(path)
	wb.queue_free()


func test_native_step_equals_gdscript() -> void:
	if not ClassDB.class_exists("BpSphNative"):
		ok(true, "native library is not built here: skipped")
		return
	var f := _load()
	var runs := {}
	for native in [false, true]:
		BpParticleSph.use_native = native
		var out := {}
		for p in f["presets"]:
			if not (p["id"] in ["sph-fountain", "sph-explosion", "rain", "torch"]):
				continue
			var w := BpParticleWorld.new()
			w.load(p["project"], 99)
			for i in 12:
				w.step(1.0 / 60.0)
			if native:
				for e in w.emitters:
					ok(e.sph == null or e.sph.native(), "%s %s SPH on C++" % [p["id"], e.name])
			var data: Array = []
			for e in w.emitters:
				data.append(e.S.count)
				for a in ["px", "py", "pz", "vx", "vy", "vz", "temp", "fuel", "dens", "hits", "age"]:
					data.append(Array(e.S.get(a).slice(0, e.S.count)))
			out[p["id"]] = data
		runs[native] = out
	BpParticleSph.use_native = true
	for id in runs[true]:
		eq(runs[true][id], runs[false][id], "%s: C++ step equals GDScript bit for bit" % id)
