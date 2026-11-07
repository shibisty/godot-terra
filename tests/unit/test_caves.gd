extends "res://tests/framework/test_case.gd"
## Карст и пещеры (claude/landforms_plan.md п. 8, terracore karst_surface, cave_network, lava_tube; TerraCaves):
## воронки охотнее на ровном, полье плоскодонное; ветвистая пещера связывает поноры с источником, ходы под кровлей,
## вадозные не идут вверх, шире к источнику; лабиринт — сеть в круге; лавовая трубка — вниз по склону под кровлей,
## окна вскрывают свод; ходы → воксельные куски-кубы; участок мира с отменой; кусок под нетронутым верхом дыру в
## рельефе не делает.

const N := 200
const CELL := 3.0


func _core():
	var c := TerraNative.core()
	return c if c != null and c.has_method("cave_network") else null


func before_each() -> void:
	if _core() == null:
		skip("terracore 0.43+ not loaded")


## Плато с долиной реки у южного края (источник — у её дна).
static func _plateau() -> PackedFloat32Array:
	var h := PackedFloat32Array()
	h.resize(N * N)
	for j in N:
		for i in N:
			var x := i * CELL
			var z := j * CELL
			h[j * N + i] = 300.0 + 6.0 * sin(x * 0.01) * cos(z * 0.013) - 70.0 * exp(-pow((z - 560.0) / 60.0, 2.0)) * smoothstep(0.0, 250.0, x)
	return h


static func _at(h: PackedFloat32Array, x: float, z: float) -> float:
	var i := clampi(roundi(x / CELL), 0, N - 1)
	var j := clampi(roundi(z / CELL), 0, N - 1)
	return h[j * N + i]


func test_dolines_and_polje() -> void:
	if _res["skip"] != "":
		return
	# левая половина ровная, правая — крутой склон
	var h := PackedFloat32Array()
	h.resize(N * N)
	for j in N:
		for i in N:
			h[j * N + i] = 200.0 + (0.0 if i < N / 2 else (i - N / 2) * CELL * 0.6)
	var k: Dictionary = _core().call("karst_surface", h, N, N, {"cell": CELL, "density": 150.0, "r_min": 4.0,
		"r_max": 20.0, "uvala": 0.0, "seed": 3})
	var dl: PackedFloat32Array = k["dolines"]
	var hs: PackedFloat32Array = k["heights"]
	var area := (N - 1) * (N - 1) * CELL * CELL / 1.0e6
	var n := dl.size() / 4
	assert_gt(n, 150.0 * area * 0.5, "dolines placed (%d)" % n)
	var flat := 0
	for q in range(0, dl.size(), 4):
		if dl[q] < N * CELL * 0.5:
			flat += 1
	assert_gt(flat, n * 0.75, "dolines prefer flat ground (%d of %d)" % [flat, n])
	var q0 := 0
	var lowered := 200.0 - _at(hs, dl[q0], dl[q0 + 1])
	assert_gt(lowered, dl[q0 + 3] * 0.5, "doline bowl (%.1f m)" % lowered)
	assert_lt(lowered, dl[q0 + 3] * 1.05, "no over-deepening")
	var untouched := 0
	for kk in N * N:
		if absf(hs[kk] - h[kk]) < 1e-4:
			untouched += 1
	assert_gt(untouched, N * N / 2, "most ground untouched")
	# полье: ровное дно и крутые борта
	var p: Dictionary = _core().call("karst_surface", _plateau(), N, N, {"cell": CELL, "density": 0.0, "polje_r": 200.0,
		"polje_x": 300.0, "polje_z": 280.0, "polje_depth": 40.0, "polje_dir": 0.0})
	var ph: PackedFloat32Array = p["heights"]
	var lo := INF
	var hi := -INF
	for x in [180.0, 240.0, 300.0, 360.0, 420.0]:
		lo = minf(lo, _at(ph, x, 280.0))
		hi = maxf(hi, _at(ph, x, 280.0))
	assert_lt(hi - lo, 0.5, "flat polje floor (%.2f)" % (hi - lo))
	assert_gt(_at(ph, 300.0, 400.0) - lo, 35.0, "polje walls rise to the plateau")


func _branch(extra := {}) -> Dictionary:
	var p := {"cell": CELL, "js": 22.0, "bed": 8.0, "dip": 2.0, "dip_dir": 200.0, "roof": 10.0, "depth": 90.0,
		"r_min": 0.8, "r_max": 3.5, "seed": 4, "auto_inlets": 6, "chambers": 0.6}
	p.merge(extra, true)
	return _core().call("cave_network", _plateau(), N, N, p)


func test_branch_cave() -> void:
	if _res["skip"] != "":
		return
	var h := _plateau()
	var c := _branch()
	var segs: PackedFloat32Array = c["segs"]
	assert_gt(int(c["inlets"]), 4, "ponors connected (%d)" % c["inlets"])
	assert_gt(float(c["length"]), 400.0, "cave length (%.0f m)" % c["length"])
	var sp: Vector3 = c["spring"]
	assert_gt(sp.z, 450.0, "spring at the valley")
	var base: float = c["base"]
	var r_head := INF
	var r_spring := 0.0
	var spring_seg := false
	var up := 0.0
	for q in range(0, segs.size(), 8):
		var a := Vector3(segs[q], segs[q + 1], segs[q + 2])
		var b := Vector3(segs[q + 3], segs[q + 4], segs[q + 5])
		var kind := int(segs[q + 7])
		var r := segs[q + 6]
		if kind == 0 or kind == 1:
			for p in [a, b]:
				assert_lt(p.y, _at(h, p.x, p.z) - 7.0, "passage under the roof")
			if kind == 1:
				up = maxf(up, b.y - a.y)
		if kind == 3 and Vector2(b.x, b.z).distance_to(Vector2(sp.x, sp.z)) < 0.01:
			spring_seg = true
			assert_near(b.y, sp.y, 0.01, "outlet daylights at the spring")
		if kind <= 1 and Vector2(a.x, a.z).distance_to(Vector2(sp.x, sp.z)) < 80.0:
			r_spring = maxf(r_spring, r)
		if kind <= 1:
			r_head = minf(r_head, r)
	assert_true(spring_seg, "spring passage")
	assert_lt(up, 3.0, "vadose canyons do not climb (%.1f m)" % up)
	assert_gt(r_spring, r_head * 2.0, "passages widen toward the spring (%.1f vs %.1f)" % [r_spring, r_head])
	assert_gt((c["spheres"] as PackedFloat32Array).size() / 5, 0, "chambers at junctions")
	assert_gt(base, 200.0, "water table at the spring level")
	# закрытые входы — без шахт
	var closed := _branch({"open_inlets": false, "open_spring": false})
	var cs: PackedFloat32Array = closed["segs"]
	for q in range(0, cs.size(), 8):
		assert_true(int(cs[q + 7]) != 3, "no spring exit when closed")


func test_maze() -> void:
	if _res["skip"] != "":
		return
	var c := _branch({"type": "maze", "maze_r": 120.0, "js": 15.0, "maze_keep": 0.7})
	var b := _branch({"js": 15.0})
	var segs: PackedFloat32Array = c["segs"]
	assert_gt(segs.size(), (b["segs"] as PackedFloat32Array).size() * 2, "maze — many more passages")
	var near := 0
	for q in range(0, segs.size(), 8):
		if Vector2(segs[q], segs[q + 2]).distance_to(Vector2(300.0, 300.0)) < 140.0:
			near += 1
	assert_gt(near, segs.size() / 8 / 2, "maze inside its circle")


func test_lava_tube() -> void:
	if _res["skip"] != "":
		return
	var h := PackedFloat32Array()
	h.resize(N * N)
	for j in N:
		for i in N:
			h[j * N + i] = 400.0 - i * CELL * 0.1 + 3.0 * sin(j * CELL * 0.02)
	var c: Dictionary = _core().call("lava_tube", h, N, N, {"cell": CELL, "x": 60.0, "z": 300.0, "length": 450.0,
		"r": 4.0, "roof": 4.0, "skylights": 6.0, "sinuosity": 0.3, "seed": 2})
	var segs: PackedFloat32Array = c["segs"]
	assert_gt(float(c["length"]), 380.0, "tube length (%.0f)" % c["length"])
	var first := Vector3(segs[0], segs[1], segs[2])
	var last := Vector3(segs[segs.size() - 5], segs[segs.size() - 4], segs[segs.size() - 3])
	assert_gt(last.x - first.x, 300.0, "tube runs downhill (+x)")
	assert_lt(last.y, first.y - 25.0, "and drops")
	for q in range(0, segs.size(), 8):
		var a := Vector3(segs[q], segs[q + 1], segs[q + 2])
		assert_lt(a.y + segs[q + 6], _at(h, a.x, a.z) - 3.0, "tube under its roof")
	var sp: PackedFloat32Array = c["spheres"]
	assert_gt(sp.size() / 5, 1, "skylights")
	for q in range(0, sp.size(), 5):
		assert_gt(sp[q + 1] + sp[q + 3], _at(h, sp[q], sp[q + 2]), "skylight opens the roof")


func test_place_chunks() -> void:
	if _res["skip"] != "":
		return
	var root := Node3D.new()
	add_child(root)
	var res := {"segs": PackedFloat32Array([10, -20, 10, 70, -20, 10, 2.0, 0, 70, -20, 10, 70, 40, 10, 1.5, 2]),
		"spheres": PackedFloat32Array([40, -20, 10, 5.0, 0])}
	var f := TerraCaves.features(res, Vector3(0, 0, 0))
	assert_eq(f.size(), 3, "features from segs and spheres")
	assert_eq(f[2]["kind"], "chamber", "sphere kind")
	var hf := func(_x: float, _z: float) -> float: return 0.0
	var r := TerraCaves.place(root, f, 32.0, 0.5, 100, null, hf)
	var names := []
	for ch in r["new"]:
		names.append(str(ch.name))
	assert_true(names.has("Cave_0_-1_0"), "deep chunk on the passage")
	assert_true(names.has("Cave_2_0_0"), "surface chunk at the shaft")
	assert_false(names.has("Cave_2_1_0"), "no chunk in the air")
	var ch0: TerraVoxelChunk = root.get_node("Cave_0_-1_0")
	assert_eq(ch0.position, Vector3(0, -32, 0), "cube position")
	assert_near(ch0.size.x, 32.5, 1e-4, "cube size with overlap")
	var o: Dictionary = ch0.ops[0]
	assert_eq(o["a"], Vector3(10, 12, 10), "op in chunk coordinates")
	# повторно — те же куски (правки добавляются)
	var r2 := TerraCaves.place(root, f.slice(0, 1), 32.0, 0.5, 100, null, hf)
	assert_eq((r2["new"] as Array).size(), 0, "chunks reused")
	assert_true((r2["before"] as Dictionary).has(ch0), "old ops kept for undo")
	# предел кусков
	var far := [{"kind": "phreatic", "shape": "capsule", "a": Vector3(500, -20, 500), "b": Vector3(700, -20, 500), "r": 2.0}]
	var r3 := TerraCaves.place(root, far, 32.0, 0.5, 2, null, hf)
	assert_eq(int(r3["skipped"]), 1, "over the chunk limit — skipped")
	root.queue_free()
	await frames(1)


func test_world_job_karst() -> void:
	if _res["skip"] != "":
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 6})
	for tz in range(-1, 1):
		for tx in range(-1, 1):
			var tl := TerraTile.create(2, Vector2i(tx, tz), w.n, 50.0)
			for k in tl.heights.size():
				tl.heights[k] = 50.0 + (k % w.n) * 0.0
			w.mark_dirty(tl)
	var job := TerraErosionJob.new(w)
	job.model = "karst"
	job.level = 2
	job.size = 1000.0
	job.feather = 20.0
	job.params = {"cave": "branch", "density": 60.0, "doline_r_min": 6.0, "doline_r_max": 25.0, "js": 25.0,
		"bed": 8.0, "roof": 8.0, "depth": 60.0, "inlets": 4, "seed": 3}
	var snap := job.run_now()
	assert_eq(job.state, "done", "karst job done")
	assert_gt(job.dolines.size() / 4, 10, "dolines")
	var dx := job.dolines[0]
	var dz := job.dolines[1]
	assert_lt(w.height_at(dx, dz, 2), 49.0, "doline in the world (%.1f)" % w.height_at(dx, dz, 2))
	assert_gt((job.caves.get("segs", PackedFloat32Array()) as PackedFloat32Array).size(), 0, "cave passages")
	TerraBrush.apply_snapshot(w, snap["before"])
	assert_near(w.height_at(dx, dz, 2), 50.0, 1e-3, "undo")


## Ярусы: у каждого свой уровень воды и устье (старшие — выше), общие ходы не повторяются; ручей и вода — только
## по действующему ярусу.
func test_levels_and_stream() -> void:
	if _res["skip"] != "":
		return
	var c := _branch({"levels": 3, "level_drop": 20.0})
	var bases: PackedFloat32Array = c["bases"]
	assert_eq(bases.size(), 3, "three water tables")
	assert_near(bases[0] - bases[2], 40.0, 0.01, "older levels higher by the drop")
	var springs: PackedVector3Array = c["springs"]
	assert_eq(springs.size(), 3, "a mouth per level")
	assert_gt(springs[0].y, springs[2].y + 30.0, "old mouth higher up the valley side")
	var lv: PackedByteArray = c["seg_level"]
	var segs: PackedFloat32Array = c["segs"]
	assert_eq(lv.size(), segs.size() / 8, "level per segment")
	var seen := {}
	var by_level := [0, 0, 0]
	var ymean := [0.0, 0.0, 0.0]
	for q in range(0, segs.size(), 8):
		var key := "%.2f,%.2f,%.2f,%.2f,%.2f,%.2f" % [segs[q], segs[q + 1], segs[q + 2], segs[q + 3], segs[q + 4], segs[q + 5]]
		if int(segs[q + 7]) == 0:
			assert_false(seen.has(key), "no duplicate passages")
			seen[key] = true
			by_level[lv[q / 8]] += 1
			ymean[lv[q / 8]] += segs[q + 1]
	for L in 3:
		assert_gt(by_level[L], 0, "phreatic passages on level %d" % L)
	assert_gt(ymean[2] / by_level[2], ymean[0] / by_level[0] + 20.0, "old phreatic tubes higher")
	var one := _branch()
	assert_gt(float(c["length"]), float(one["length"]), "more passages with levels")
	# ручей — только по действующему ярусу, вода ниже наносов
	var f := TerraCaves.features(c, Vector3.ZERO, TerraCaves.DECOR)
	var streams := f.filter(func(x): return x["kind"] == "stream")
	assert_gt(streams.size(), 5, "stream channels")
	for x in streams:
		assert_eq(int(x["level"]), 0, "stream on the active level only")
	var dry := f.filter(func(x): return x["kind"] == "phreatic" and int(x["level"]) > 0)
	var wet := f.filter(func(x): return x["kind"] == "phreatic" and int(x["level"]) == 0)
	assert_gt(float(dry[0]["speleo"]), float(wet[0]["speleo"]), "more speleothems on dry levels")
	var wm := TerraCaves.water_mesh(f)
	assert_not_null(wm, "water mesh")
	var arr := wm.surface_get_arrays(0)
	assert_gt((arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size(), 30, "water ribbons")
	var s0: Dictionary = streams[0]
	var wy: float = (s0["a"] as Vector3).y - float(s0["r"]) + float(s0["water"])
	assert_lt(wy, (s0["a"] as Vector3).y, "water below the sediment surface")


## Убранство: наносы по дну ходов (не в шахтах), ровное дно и глыбы в залах; правки куска — по стадиям.
func test_decor_features() -> void:
	if _res["skip"] != "":
		return
	var res := {"segs": PackedFloat32Array([0, -20, 0, 30, -20, 0, 2.0, 0, 30, -20, 0, 30, 0, 0, 1.5, 2]),
		"spheres": PackedFloat32Array([15, -18, 0, 8.0, 0])}
	var f := TerraCaves.features(res, Vector3.ZERO, TerraCaves.DECOR)
	var kinds := {}
	for x in f:
		kinds[x["kind"]] = int(kinds.get(x["kind"], 0)) + 1
	assert_eq(int(kinds.get("fill", 0)), 2, "fill for the passage and the chamber, not the shaft")
	assert_gt(int(kinds.get("block", 0)), 3, "breakdown blocks in the chamber (%d)" % kinds.get("block", 0))
	for x in f:
		if x["kind"] == "block":
			assert_lt((x["a"] as Vector3).distance_to(Vector3(15, -18, 0)), 8.0, "block inside the chamber")
			assert_gt((x["a"] as Vector3).y, -18.0 - 8.0, "block above the chamber bottom")
	var root := Node3D.new()
	add_child(root)
	var hf := func(_x: float, _z: float) -> float: return 0.0
	TerraCaves.place(root, f, 32.0, 0.5, 100, null, hf)
	var ch: TerraVoxelChunk = root.get_node("Cave_0_-1_0")
	var stages := []
	for o in ch.ops:
		stages.append(["dig", "add"].find(o["op"]) * 10 + ["capsule", "fill", "sphere", "box"].find(o["shape"]))
	assert_eq(ch.ops[0]["op"], "dig", "passages dug first")
	var last: Dictionary = ch.ops[ch.ops.size() - 1]
	assert_true(last["op"] == "dig" and last["shape"] == "capsule", "stream channel cut last (through the blocks' floor)")
	var nb := 0
	for o in ch.ops:
		if o["shape"] == "box":
			nb += 1
	assert_gt(nb, 0, "blocks")
	var first_sphere := -1
	var first_fill := -1
	for k in ch.ops.size():
		if ch.ops[k]["shape"] == "sphere" and first_sphere < 0:
			first_sphere = k
		if ch.ops[k]["shape"] == "fill" and first_fill < 0:
			first_fill = k
	assert_lt(first_fill, first_sphere, "chamber dug after passage sediment (cuts it)")
	assert_gt(ch.speleothems, 0.0, "speleothems on cave chunks")
	root.queue_free()
	await frames(1)


func _tunnel_density(r := 2.5, extra_ops := []) -> Dictionary:
	var n := 40
	var hs := PackedFloat32Array()
	hs.resize((n + 1) * (n + 1))
	hs.fill(1000.0)
	var ops := [{"op": 0, "shape": 1, "a": Vector3(-5, 10, 10), "b": Vector3(25, 10, 10), "r": r, "smooth": 0.3,
		"rough": 0.0, "seed": 1}]
	ops.append_array(extra_ops)
	return _core().call("voxel_build", {"nx": n, "ny": n, "nz": n, "cell": 0.5, "origin": Vector3.ZERO, "heights": hs,
		"ops": ops, "return_density": true})


func test_sediment_fill() -> void:
	if _res["skip"] != "":
		return
	var b := _tunnel_density(2.5, [{"op": 1, "shape": 3, "a": Vector3(-5, 10, 10), "b": Vector3(25, 10, 10), "r": 2.5,
		"fill": 1.0, "smooth": 0.2, "rough": 0.0, "seed": 2}])
	var d: PackedFloat32Array = b["density"]
	var at := func(x: float, y: float, z: float) -> float:
		return d[(roundi(y / 0.5) * 41 + roundi(z / 0.5)) * 41 + roundi(x / 0.5)]
	assert_gt(at.call(10.0, 8.0, 10.0), 0.0, "sediment at the old floor (1.5 m below the axis)")
	assert_lt(at.call(10.0, 9.0, 10.0), 0.0, "air above the sediment")
	assert_lt(at.call(10.0, 11.5, 10.0), 0.0, "roof untouched")


func test_speleothems() -> void:
	if _res["skip"] != "":
		return
	var b := _tunnel_density(2.5)
	var core = _core()
	var s: Dictionary = core.call("speleothems", b["density"], Vector3i(40, 40, 40), 0.5, {"world": Vector3(0, 0, 0),
		"density": 2.0, "own": Vector2(20, 20), "seed": 3})
	assert_gt(int(s["count"]), 10, "speleothems in the tunnel (%d)" % s["count"])
	var pos: PackedVector3Array = s["pos"]
	var lo := Vector3.INF
	var hi := -Vector3.INF
	for p in pos:
		lo = lo.min(p)
		hi = hi.max(p)
	assert_gt(lo.y, 10.0 - 2.5 - 0.6, "not below the floor")
	assert_lt(hi.y, 10.0 + 2.5 + 0.6, "not above the roof")
	assert_lt(absf(lo.z - 10.0), 2.6, "inside the tunnel width")
	assert_lt(hi.x, 20.0 + 0.5, "own columns only")
	# соседний кусок той же сетки — свои кандидаты (без двойных)
	var s2: Dictionary = core.call("speleothems", b["density"], Vector3i(40, 40, 40), 0.5, {"world": Vector3(20, 0, 0),
		"density": 2.0, "own": Vector2(20, 20), "seed": 3})
	assert_true(int(s2["count"]) != int(s["count"]) or (s2["pos"] as PackedVector3Array) != pos, "next chunk — other candidates")
	var lv: Dictionary = core.call("speleothems", b["density"], Vector3i(40, 40, 40), 0.5, {"world": Vector3(0, 0, 0),
		"density": 2.0, "own": Vector2(20, 20), "seed": 3, "lava": true})
	var lp: PackedVector3Array = lv["pos"]
	var lmin := INF
	for p in lp:
		lmin = minf(lmin, p.y)
	assert_gt(int(lv["count"]), 0, "lavacicles")
	assert_gt(lmin, 10.0, "lavacicles — short, only under the roof (no stalagmites)")


## Кусок со входом делает дыру в рельефе; кусок с ходом под нетронутым верхом — нет.
func test_cave_on_terrain() -> void:
	if _res["skip"] != "":
		return
	var root := Node3D.new()
	add_child(root)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.position = Vector3(0, 300, 0)
	cam.make_current()
	var t := TerraTerrain.new()
	t.world_path = tmp_path("cave_world")
	root.add_child(t)
	for i in 300:
		await frames(1)
		if t.streamer.owned_count() > 20 and t.streamer.coverage(0) >= 1.0 and t.renderer.node_count > 0:
			break
	var hf := TerraCaves.terrain_height_fn(t)
	var g: float = hf.call(50.0, 5.0)
	assert_false(is_nan(g), "terrain height")
	var deep := g - 30.0
	var f := [{"kind": "phreatic", "shape": "capsule", "a": Vector3(5, deep, 5), "b": Vector3(50, deep, 5), "r": 2.0},
		{"kind": "shaft", "shape": "capsule", "a": Vector3(50, deep, 5), "b": Vector3(50, g + 3.0, 5), "r": 2.0}]
	var r := TerraCaves.place(t, f, 32.0, 0.5, 20, null, hf, 0.0)
	await frames(2)
	for ch in r["new"]:
		(ch as TerraVoxelChunk).rebuild()
	var holes := 0
	var built := 0
	for ch in r["new"]:
		if (ch as TerraVoxelChunk).hole_fraction() > 0.0:
			holes += 1
		if ch.mesh_instance != null and ch.mesh_instance.mesh.get_surface_count() > 0:
			built += 1
	assert_gt(built, 1, "cave meshes built (%d)" % built)
	assert_gt(holes, 0, "entrance opens the terrain")
	assert_lt(holes, (r["new"] as Array).size(), "deep chunks make no hole")
	assert_eq(int(t.renderer.material.get_shader_parameter("vox_count")), holes, "only entrance chunks registered")
	# натёки в куске с ходом
	var deep_ch: TerraVoxelChunk = r["new"][0]
	deep_ch.speleothems = 1.5
	deep_ch.rebuild()
	assert_gt(deep_ch.speleo_count, 0, "speleothems built in the chunk (%d)" % deep_ch.speleo_count)
	assert_not_null(deep_ch.speleo_instance.mesh, "speleothem mesh")
	root.queue_free()
	await frames(2)


## Подгрузка по расстоянию: рядом с камерой — собран в фоне, далеко — нет; камера ушла — выгружен; правка далёкого
## куска — соберётся при приближении.
func test_stream_chunks() -> void:
	if _res["skip"] != "":
		return
	var root := Node3D.new()
	add_child(root)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.position = Vector3(0, 300, 0)
	cam.make_current()
	var t := TerraTerrain.new()
	t.world_path = tmp_path("cave_stream_world")
	root.add_child(t)
	for i in 300:
		await frames(1)
		if t.streamer.owned_count() > 20 and t.streamer.coverage(0) >= 1.0 and t.renderer.node_count > 0:
			break
	var hf := TerraCaves.terrain_height_fn(t)
	var g: float = hf.call(0.0, 0.0)
	var feats := []
	for k in 3:
		var x := k * 400.0
		feats.append({"kind": "phreatic", "shape": "capsule", "a": Vector3(x + 4, g - 20.0, 4), "b": Vector3(x + 28, g - 20.0, 4),
			"r": 2.0, "stage": 0})
	var r := TerraCaves.place(t, feats, 32.0, 0.5, 20, null, hf, 100.0)
	var near: TerraVoxelChunk = r["new"][0]
	var far: TerraVoxelChunk = r["new"][(r["new"] as Array).size() - 1]
	cam.position = Vector3(16, g - 20.0, 16)
	for i in 200:
		await frames(1)
		if near.loaded and not near.is_building():
			break
	assert_true(near.loaded, "near chunk built in the background")
	assert_gt(near.mesh_instance.mesh.get_surface_count(), 0, "near chunk has a mesh")
	assert_false(far.loaded, "far chunk not built")
	var st: Dictionary = t.renderer.voxel_stream_stats()
	assert_eq(int(st["total"]), (r["new"] as Array).size(), "all cave chunks registered for streaming")
	# правка далёкого куска — только в правках
	far.apply_ops([{"op": "dig", "shape": "sphere", "a": Vector3(10, 10, 10), "r": 2.0}])
	assert_false(far.loaded, "edit of a far chunk does not build it")
	# камера ушла к дальнему
	cam.position = Vector3(816, g - 20.0, 16)
	for i in 200:
		await frames(1)
		if far.loaded and not far.is_building() and not near.loaded:
			break
	assert_true(far.loaded, "far chunk built when the camera came")
	assert_eq(far.ops.size(), 2, "with the edit")
	assert_false(near.loaded, "near chunk unloaded")
	assert_eq(near._density.size(), 0, "density freed")
	assert_null(near.body, "collision freed")
	root.queue_free()
	await frames(2)
