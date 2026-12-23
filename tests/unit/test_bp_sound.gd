extends BpTest
## Семейство «звук»: узлы и компилятор (порт @blueprintsjs/sound) дают те же входы, счётчики, триггеры и проблемы,
## что веб, а программа на C++ (BpSoundNative: порт dsp.ts и команды на сэмпл) - те же сэмплы бит в бит, что
## программа JavaScript веба с тем же семенем (Node 22).
## tests/fixtures/sound_web.json: все примеры редактора звука, «сигналы» (почти все узлы сигнала и все операции),
## «поверхности» (все материалы, град, капель, листья, пузыри, ветер), «гром рядом» (две молнии со звуком) и
## «плохой» граф; рендер - суммы и пики по блокам по 128 сэмплов, счётчик LZeq / LAeq, первые 1024 сэмпла.

var _fixtures: Dictionary


func _load() -> Dictionary:
	if _fixtures.is_empty():
		_fixtures = JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/sound_web.json"))
	return _fixtures


func test_nodes_match_web() -> void:
	var f := _load()
	var reg := BpSound.registry()
	var types: Array = []
	for d in BpSoundNodes.create():
		types.append(d["type"])
	eq(types, f["nodes"].map(func(n: Dictionary) -> String: return n["type"]), "the same node types in the same order")
	for n in f["nodes"]:
		var def: Variant = reg.get_def(n["type"])
		if def == null:
			ok(false, "node %s" % n["type"])
			continue
		eq(def["category"], n["category"], "%s: category" % n["type"])
		eq(def["title"], n["title"], "%s: title" % n["type"])
		var num := func(v: Variant) -> Variant: return float(v) if v is int else v
		var ins: Array = def["ports"]["inputs"].map(func(p: Dictionary) -> Array: return [p["id"], p["type"], num.call(p.get("default"))])
		eq(JSON.stringify(ins), JSON.stringify(n["inputs"]), "%s: inputs" % n["type"])
		var outs: Array = def["ports"]["outputs"].map(func(p: Dictionary) -> Array: return [p["id"], p["type"]])
		eq(outs, n["outputs"], "%s: outputs" % n["type"])
		var props: Array = def.get("props", []).map(func(p: Dictionary) -> Array: return [p["id"], p["type"], num.call(p.get("default"))])
		eq(JSON.stringify(props), JSON.stringify(n["props"]), "%s: settings" % n["type"])
		ok(def.get("gd") is Callable, "%s: handler" % n["type"])


func test_literals_and_weather_rules() -> void:
	var f := _load()
	for pair in f["literals"]:
		var got: Variant = BpSound.parse_literal(pair[0])
		var want: Variant = pair[1]
		ok((got == null and want == null) or (got != null and want != null and float(got) == float(want)), "parseLiteral(%s) = %s (got %s)" % [JSON.stringify(pair[0]), want, got])
	for t in f["weatherTargets"]:
		var w := BpSoundWeather.default_weather()
		w.merge(BpSoundWeather.PRESETS[t[1]], true)
		var got: Variant = BpSoundWeather.weather_target(t[0], w, 0.5)
		ok((got == null and t[2] == null) or (got != null and t[2] != null and float(got) == float(t[2])), "weatherTarget(%s, %s) = %s (got %s)" % [t[0], t[1], t[2], got])


func test_compile_matches_web() -> void:
	var reg := BpSound.registry()
	for f in _load()["cases"]:
		var r := BpSound.compile(f["graph"], reg)
		var c: Dictionary = f["compile"]
		var name: String = f["name"]
		eq(r["params"].map(func(p: Dictionary) -> String: return "%s:%s:%d:%s" % [p["kind"], p["name"], p["index"], p["unit"]]),
			c["params"].map(func(p: Dictionary) -> String: return "%s:%s:%d:%s" % [p["kind"], p["name"], int(p["index"]), p["unit"]]), "%s: inputs (P)" % name)
		eq(r["params"].map(func(p: Dictionary) -> Array: return [p["default"], p["min"], p["max"]]),
			c["params"].map(func(p: Dictionary) -> Array: return [float(p["default"]), float(p["min"]), float(p["max"])]), "%s: input ranges" % name)
		eq(r["meters"].map(func(m: Dictionary) -> String: return "%s|%s|%s|%s" % [m["label"], m["unit"], m["nodeId"], m.get("title", "")]),
			c["meters"].map(func(m: Dictionary) -> String: return "%s|%s|%s|%s" % [m["label"], m["unit"], m["nodeId"], m.get("title", "")]), "%s: meters" % name)
		eq(r["triggers"], c["triggers"], "%s: triggers" % name)
		eq(r["ext"], c["ext"], "%s: outside channels" % name)
		eq(r["channels"].map(func(x: Dictionary) -> String: return x["name"] + "/" + x["id"]), c["channels"].map(func(x: Dictionary) -> String: return x["name"] + "/" + x["id"]), "%s: state channels" % name)
		eq(r["full_scale"], float(c["fullScale"]), "%s: full scale" % name)
		eq(r["diagnostics"].map(func(d: Dictionary) -> String: return "%s|%s|%s|%s|%s" % [d["severity"], d["code"], d.get("warning", ""), d.get("nodeId", ""), d["message"]]),
			c["diagnostics"].map(func(d: Dictionary) -> String: return "%s|%s|%s|%s|%s" % [d["severity"], d["code"], d["warning"], d["nodeId"], d["message"]]), "%s: problems" % name)
		eq(r["has_errors"], c["hasErrors"], "%s: has errors" % name)


func test_render_matches_web() -> void:
	if not ClassDB.class_exists("BpSoundNative"):
		ok(true, "native library is not built here: skipped")
		return
	var reg := BpSound.registry()
	for f in _load()["cases"]:
		if not f.has("stats"):
			continue
		var name: String = f["name"]
		var r := BpSound.compile(f["graph"], reg)
		var e := BpSoundNative.new()
		var err: String = e.load(r["program"], float(f["sr"]), int(f["seed"]), int(f["jitter"]))
		eq(err, "", "%s: the program loads" % name)
		if err != "":
			continue
		for p in r["params"]:
			e.set_value(p["index"], float(f["values"]["%s:%s" % [p["kind"], p["name"]]]))
		for t in f["fire"]:
			e.trigger(r["triggers"].find(t))
		var stats := (f["stats"] as String).hex_decode().to_float64_array()
		var first := (f["first"] as String).hex_decode().to_float32_array()
		var pushes: Array = f["pushes"]
		var pi := 0
		var bad := -1
		var first_ok := true
		for b in int(f["blocks"]):
			while pi < pushes.size() and int(pushes[pi]["block"]) == b:
				for ch in r["ext"]:
					e.impacts(ch, (pushes[pi]["data"] as String).hex_decode().to_float32_array(), float(pushes[pi]["span"]))
				pi += 1
			var buf := e.render(128)
			var sl := 0.0
			var sr := 0.0
			var ql := 0.0
			var qr := 0.0
			var ml := 0.0
			var mr := 0.0
			for i in 128:
				var l: float = buf[i * 2]
				var rr: float = buf[i * 2 + 1]
				sl += l
				sr += rr
				ql += l * l
				qr += rr * rr
				ml = maxf(ml, absf(l))
				mr = maxf(mr, absf(rr))
				if b < 8 and (l != first[(b * 128 + i) * 2] or rr != first[(b * 128 + i) * 2 + 1]):
					first_ok = false
			var mz := e.meter_raw()
			if PackedFloat64Array([sl, sr, ql, qr, ml, mr, mz[0], mz[1]]) != stats.slice(b * 8, b * 8 + 8):
				bad = b
				break
		ok(first_ok, "%s: the first 1024 samples are the same" % name)
		eq(bad, -1, "%s: %d blocks of 128 samples (sums, peaks, LZeq / LAeq meter) are the same" % [name, int(f["blocks"])])
		var want := (f["M"] as String).hex_decode().to_float64_array()
		var M := e.meters()
		var same := M.size() >= want.size()
		for i in want.size():
			if same and not (M[i] == want[i] or (is_nan(M[i]) and is_nan(want[i]))):
				same = false
		ok(same, "%s: meters of the program" % name)
		var lw := (f["levels"] as String).hex_decode().to_float64_array()
		var lv := e.levels()
		eq([lv[0], lv[1], lv[2]], [lw[0], lw[1], lw[2]], "%s: LAeq, LZeq, peak" % name)


func test_examples_compile() -> void:
	var reg := BpSound.registry()
	var index: Array = JSON.parse_string(FileAccess.get_file_as_string("res://addons/blueprints/sound/presets/index.json"))
	eq(index.size(), 8, "eight examples, as in the web")
	for ex in index + [{"key": "_new"}]:
		var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://addons/blueprints/sound/presets/%s.json" % ex["key"]))
		var parsed := BpSoundPlayer.parse_bundle(d, reg)
		ok(not parsed.is_empty(), "%s: a bundle" % ex["key"])
		var r := BpSound.compile(parsed["blueprint"], reg)
		eq(r["diagnostics"].size(), 0, "%s: compiles without problems" % ex["key"])
		ok(str(r["listing"]).contains("for (i = 0; i < n; i++) {"), "%s: program text" % ex["key"])


func test_states_and_feed() -> void:
	var s := BpSoundStates.new()
	s.sync([{"name": "Wet", "id": "Wet"}, {"name": "Frozen", "id": "Frozen"}], {"Wet": {"target": 0.0, "up": 10.0, "down": 100.0, "auto": false, "weather": true}})
	var w := BpSoundWeather.default_weather()
	w.merge(BpSoundWeather.PRESETS["rain"], true)
	for i in 50:
		s.update(0.1, i * 0.1, w)
	var wet: Dictionary = s.get_channel("Wet")
	eq(wet["target"], 1.0, "wet follows the rain")
	ok(absf(wet["value"] - 0.5) < 1e-9, "rises at 1/10 s: 0.5 after 5 s (%s)" % wet["value"])
	ok(wet["trend"] > 0.3, "rising trend")
	var fr: Dictionary = s.get_channel("Frozen")
	eq(fr["weather"], true, "frozen: from the weather by default")
	eq(fr["value"], 0.0, "not frozen at +12 °C")
	var rs := BpSoundStates.revive_settings({"Wet": {"target": 3, "up": -1, "auto": true}, "Bad": 5})
	eq(rs.keys(), ["Wet"], "malformed settings dropped")
	eq([rs["Wet"]["target"], rs["Wet"]["up"], rs["Wet"]["auto"]], [1.0, 0.0, true], "clamped settings")
	var seq := [0.5, 0.25, 0.9, 0.1, 0.6, 0.3, 0.7, 0.2, 0.8, 0.4, 0.55, 0.65, 0.45, 0.35]
	var k := [0]
	var rnd := func() -> float:
		k[0] += 1
		return seq[(k[0] - 1) % seq.size()]
	var feed := BpSoundFeed.revive({"rate": 100.0, "liquid": false, "mass": 50.0})
	var data := BpSoundFeed.frame(feed, 0.05, rnd)
	eq(data.size() % 8, 0, "packed by 8")
	ok(data.size() >= 8, "some hits in 50 ms at 100 /s")
	ok(is_equal_approx(data[1], -1.7) and data[6] == 0.0 and is_equal_approx(data[7], 0.4), "solid hits on the ground, 1.7 m below the ear")


func test_bundle_roundtrip() -> void:
	var p := BpSoundPlayer.new()
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://addons/blueprints/sound/presets/street.json"))
	var r := p.load_bundle(d)
	ok(not r.is_empty() and not r["has_errors"], "the street example loads")
	eq(p.weather_preset, "rain", "weather scenario of the example")
	eq(p.channels.list().map(func(c: Dictionary) -> String: return c["name"]), ["Wet", "Puddles", "Frozen", "Snow"], "state channels of the graph")
	var b := p.bundle(-6.0)
	eq(b["format"], "sound-blueprints", "the web's bundle format")
	var q := BpSoundPlayer.new()
	q.load_bundle(JSON.parse_string(JSON.stringify(b)))
	eq(q.channels.settings(), p.channels.settings(), "state settings survive a save")
	eq(q.weather, p.weather, "weather survives a save")
	ok(BpSoundPlayer.parse_bundle({"format": "other", "blueprint": {"nodes": []}}).is_empty(), "a foreign bundle is refused")
	p.free()
	q.free()
