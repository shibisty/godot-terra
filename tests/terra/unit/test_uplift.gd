extends "res://tests/terra/framework/test_case.gd"
## Горы по стоку (claude/landforms_plan.md п. 1, terracore TerraUplift): закон мощности потока по карте поднятия —
## купол → массив с радиальными долинами, гряда → хребет с отрогами; высота пика сохраняется, край не трогается,
## ям нет, уклон не круче откоса; участок мира (TerraErosionJob, model = stream_power) с огибающей и отменой.

const N := 160


func before_each() -> void:
	if not ClassDB.class_exists(&"TerraUplift"):
		skip("terracore 0.36+ not loaded")


static func _dome(n: int) -> PackedFloat32Array:
	var h := PackedFloat32Array()
	h.resize(n * n)
	for j in n:
		for i in n:
			var u := (i + 0.5) / n * 2.0 - 1.0
			var v := (j + 0.5) / n * 2.0 - 1.0
			h[j * n + i] = 100.0 + 1500.0 * exp(-(u * u + v * v) / 0.2)
	return h


static func _run(h: PackedFloat32Array, n: int, extra := {}) -> Dictionary:
	var e = ClassDB.instantiate(&"TerraUplift")
	var p := {"cell": 50.0, "iters": 80, "maturity": 0.6, "smooth": 0.3, "seed": 3}
	p.merge(extra, true)
	e.call("setup", h, n, n, p)
	var t0 := Time.get_ticks_msec()
	e.call("run", 1000, 0)
	return {"h": e.call("get_heights"), "a": e.call("get_flow"), "ms": Time.get_ticks_msec() - t0,
		"T": e.call("settle_time")}


func test_dome_becomes_radial_massif() -> void:
	if _res["skip"] != "":
		return
	var h0 := _dome(N)
	var r := _run(h0, N)
	var h: PackedFloat32Array = r["h"]
	var mx0 := 0.0
	var mx := 0.0
	for k in h.size():
		mx0 = maxf(mx0, h0[k])
		mx = maxf(mx, h[k])
	# пик — исходный × height_k (ниже, если откос не даёт такой высоты)
	assert_between(mx, mx0 * 0.75, mx0 * 1.001, "peak height about kept (%.0f vs %.0f)" % [mx, mx0])
	var r2 := _run(h0, N, {"talus_deg": 60.0})
	var mx2 := 0.0
	for v in (r2["h"] as PackedFloat32Array):
		mx2 = maxf(mx2, v)
	assert_near(mx2, mx0, mx0 * 0.05, "with a steep talus the peak is kept (%.0f)" % mx2)
	for i in N:
		assert_eq(h[i], h0[i], "edge is base level")
	# по кругу r = 0.35: долины и отроги чередуются (радиальные) — много смен знака отклонения от среднего
	var ring := PackedFloat32Array()
	for q in 360:
		var a := deg_to_rad(q)
		var x := int((0.5 + 0.175 * cos(a)) * N)
		var z := int((0.5 + 0.175 * sin(a)) * N)
		ring.append(h[z * N + x])
	var mean := 0.0
	for v in ring:
		mean += v
	mean /= ring.size()
	var flips := 0
	for q in ring.size():
		if (ring[q] - mean) * (ring[(q + 1) % ring.size()] - mean) < 0.0:
			flips += 1
	assert_gt(flips, 12, "radial valleys and spurs around the massif (%d)" % flips)
	# ям нет: внутри у каждой клетки есть сосед не выше
	var pits := 0
	for j in range(1, N - 1):
		for i in range(1, N - 1):
			var c := h[j * N + i]
			var low := false
			for d in [[1, 0], [-1, 0], [0, 1], [0, -1], [1, 1], [1, -1], [-1, 1], [-1, -1]]:
				if h[(j + d[1]) * N + i + d[0]] <= c:
					low = true
					break
			if not low:
				pits += 1
	assert_eq(pits, 0, "no pits — everything drains to the edge")
	assert_gt((r["a"] as PackedFloat32Array).size(), 0, "drainage area")
	assert_lt(int(r["ms"]), 4000, "160² × 80 steps in %d ms" % r["ms"])


func test_range_spurs_and_slope_limit() -> void:
	if _res["skip"] != "":
		return
	var h0 := PackedFloat32Array()
	h0.resize(N * N)
	for j in N:
		for i in N:
			var u := (i + 0.5) / N * 2.0 - 1.0
			var v := (j + 0.5) / N * 2.0 - 1.0
			h0[j * N + i] = 1600.0 * exp(-pow(v / 0.25, 2.0)) * (1.0 - smoothstep(0.6, 0.9, absf(u)))
	var r := _run(h0, N, {"talus_deg": 35.0})
	var h: PackedFloat32Array = r["h"]
	# гребень по оси, отроги поперёк: вдоль линии в стороне от оси — чередование отрогов и долин
	var row := int(N * 0.5 + N * 0.09)
	var mean := 0.0
	for i in range(N / 5, N * 4 / 5):
		mean += h[row * N + i]
	mean /= (N * 3 / 5)
	var flips := 0
	for i in range(N / 5, N * 4 / 5 - 1):
		if (h[row * N + i] - mean) * (h[row * N + i + 1] - mean) < 0.0:
			flips += 1
	assert_gt(flips, 8, "spurs across the range (%d)" % flips)
	var axis := 0.0
	var side := 0.0
	for i in range(N / 3, N * 2 / 3):
		axis += h[(N / 2) * N + i]
		side += h[(N / 2 + N / 6) * N + i]
	assert_gt(axis, side * 1.3, "crest on the axis")
	# уклон к самому низкому соседу — не круче откоса (35°)
	var over := 0
	var cnt := 0
	for j in range(1, N - 1):
		for i in range(1, N - 1):
			var c := h[j * N + i]
			var s := 0.0
			for d in [[1, 0], [-1, 0], [0, 1], [0, -1]]:
				s = maxf(s, (c - h[(j + d[1]) * N + i + d[0]]) / 50.0)
			cnt += 1
			if s > tan(deg_to_rad(35.0)) * 1.05:
				over += 1
	assert_lt(float(over) / cnt, 0.02, "slopes within talus (%d of %d steeper)" % [over, cnt])


func test_deterministic_seed_and_k_map() -> void:
	if _res["skip"] != "":
		return
	var h0 := _dome(96)
	var a: PackedFloat32Array = _run(h0, 96)["h"]
	var b: PackedFloat32Array = _run(h0, 96)["h"]
	var c: PackedFloat32Array = _run(h0, 96, {"seed": 4})["h"]
	assert_eq(a, b, "same seed — same mountains")
	assert_ne(a, c, "other seed — other valleys")
	# мягкая порода (K × 4) на западной половине: размыта сильнее (ниже), чем восточная
	var km := PackedFloat32Array()
	km.resize(96 * 96)
	for j in 96:
		for i in 96:
			km[j * 96 + i] = 4.0 if i < 48 else 1.0
	var e = ClassDB.instantiate(&"TerraUplift")
	e.call("setup", h0, 96, 96, {"cell": 50.0, "iters": 80, "maturity": 0.6, "seed": 3}, km)
	e.call("run", 1000, 0)
	var hk: PackedFloat32Array = e.call("get_heights")
	var west := 0.0
	var east := 0.0
	for j in range(20, 76):
		for i in range(20, 48):
			west += hk[j * 96 + i]
			east += hk[j * 96 + 95 - i]
	assert_lt(west, east * 0.95, "soft rock erodes lower (%.0f vs %.0f)" % [west, east])


func test_world_job_with_envelope() -> void:
	if _res["skip"] != "":
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 6})
	for tz in range(-1, 1):
		for tx in range(-1, 1):
			var t := TerraTile.create(3, Vector2i(tx, tz), w.n, 20.0)
			w.mark_dirty(t)
	var job := TerraErosionJob.new(w)
	job.model = "stream_power"
	job.level = 3
	job.size = 1600.0
	job.feather = 100.0
	job.iterations = 60
	job.envelope = {"kind": "range", "height": 600.0, "angle": 20.0, "width": 0.2, "length": 0.8}
	var before := w.height_at(0.0, 0.0, 3)
	var snap := job.run_now()
	assert_eq(job.state, "done", "job done")
	var after := w.height_at(0.0, 0.0, 3)
	assert_gt(after, before + 200.0, "range raised and carved (%.0f → %.0f)" % [before, after])
	assert_near(w.height_at(790.0, 790.0, 3), 20.0, 1.0, "edge untouched (feather)")
	# слой наносов не тронут (поднятие — не наносы)
	var t := w.cached(3, 0, 0)
	var smax := 0.0
	for v in t.sediment:
		smax = maxf(smax, absf(v))
	assert_lt(smax, 1e-3, "sediment untouched")
	TerraBrush.apply_snapshot(w, snap["before"])
	assert_near(w.height_at(0.0, 0.0, 3), before, 1e-3, "undo")


## Пласты (п. 2): слой по высоте, твёрдая шапка — ровные верхи и обрывы, без игл; плато без нового поднятия.
static func _plateau(n: int, top: float) -> PackedFloat32Array:
	var flat := PackedFloat32Array()
	flat.resize(n * n)
	flat.fill(20.0)
	return TerraErosionJob.envelope_add(flat, n, n, {"kind": "plateau", "height": top, "angle": 0.0, "width": 0.4,
		"length": 0.8})


func test_strata_layers_and_caprock() -> void:
	if _res["skip"] != "":
		return
	# слой по высоте: пачка 100 м твёрдого + 100 м мягкого, без разброса
	var e = ClassDB.instantiate(&"TerraUplift")
	var flat := PackedFloat32Array()
	flat.resize(32 * 32)
	for k in flat.size():
		flat[k] = 50.0 if k < 512 else 150.0
	e.call("setup", flat, 32, 32, {"cell": 10.0, "iters": 1, "maturity": 0.0001,
		"strata": {"layers": [[100, 5.0, 70], [100, 1.0, 30]], "jitter": 0.0}})
	e.call("run", 10, 0)
	var lay: PackedFloat32Array = e.call("get_layers")
	assert_eq(lay[5 * 32 + 5], 0.0, "50 m — hard layer")
	assert_eq(lay[25 * 32 + 5], 1.0, "150 m — soft layer")
	# плато 600 м, только размыв: с твёрдой шапкой — больше ровного верха и обрывов, игл нет
	var n := 128
	var src := _plateau(n, 600.0)
	var res := {}
	for kind in ["none", "caprock"]:
		var p := {"cell": 30.0, "iters": 80, "maturity": 0.08, "uplift": 0.0, "smooth": 0.3, "seed": 3, "rough": 0.01}
		if kind != "none":
			p["strata"] = TerraErosionJob.STRATA_PRESETS[kind].duplicate(true)
		var u = ClassDB.instantiate(&"TerraUplift")
		u.call("setup", src, n, n, p)
		u.call("run", 1000, 0)
		var h: PackedFloat32Array = u.call("get_heights")
		var top := 0
		var bench := 0
		var cliff := 0
		var spikes := 0
		for j in range(1, n - 1):
			for i in range(1, n - 1):
				var c := h[j * n + i]
				var s := 0.0
				var hi := true
				var mxn := -INF
				for d in [[1, 0], [-1, 0], [0, 1], [0, -1], [1, 1], [1, -1], [-1, 1], [-1, -1]]:
					var v := h[(j + d[1]) * n + i + d[0]]
					s = maxf(s, absf(c - v) / 30.0)
					mxn = maxf(mxn, v)
				if c > 560.0 and s < 0.1:
					top += 1
				elif c > 150.0 and c < 550.0 and s < 0.2:
					bench += 1
				if s > 1.5:
					cliff += 1
				if c > mxn + 3.0 * 30.0 * tan(deg_to_rad(35.0)):
					spikes += 1
		res[kind] = [top, bench, cliff, spikes]
	# [ровный верх, полки на склонах (для справки), обрывы, иглы]
	assert_gt(res["caprock"][0], res["none"][0] * 0.8, "flat top kept (%s vs %s)" % [res["caprock"], res["none"]])
	assert_gt(res["caprock"][2], res["none"][2] + 200, "caprock holds cliffs")
	assert_eq(res["caprock"][3], 0, "no needles")
