extends "res://tests/framework/test_case.gd"
## F5 (claude/voxel_detail_plan.md): рельеф стоком — хребты по водоразделам (ridge_sculpt), река по водосбору
## (river_carve: ширина ∝ √A, дно монотонно вниз), признаки подмывов (подмытый берег на изгибе, котёл у уступа)
## и их воксельные куски.

const N := 257


func _core():
	var c := TerraNative.core()
	return c if c != null and c.has_method("river_carve") else null


func before_each() -> void:
	if _core() == null:
		skip("terracore 0.29+ not loaded")


func _noise_field(n: int, cell: float) -> PackedFloat32Array:
	var fn := FastNoiseLite.new()
	fn.seed = 7
	fn.frequency = 0.004
	fn.fractal_octaves = 5
	var h := PackedFloat32Array()
	h.resize(n * n)
	for j in n:
		for i in n:
			h[j * n + i] = 40.0 * fn.get_noise_2d(i * cell, j * cell) + 0.08 * i * cell
	return h


## Петляющая долина вдоль x (вода течёт к −x), борта 0.5; уступ 6 м на x = 150 (водопад).
static func _valley_h(x: float, z: float) -> float:
	var axis := 128.0 + 22.0 * sin(x / 28.0)
	return 0.03 * x + 0.5 * absf(z - axis) + (6.0 if x > 150.0 else 0.0) + 0.3 * sin(z * 0.37) * cos(x * 0.29)


func _valley_world() -> TerraWorld:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 4})
	for tz in range(-1, 2):
		for tx in range(-1, 2):
			var t := TerraTile.create(0, Vector2i(tx, tz), N, 0.0)
			var h := t.heights
			for j in N:
				for i in N:
					h[j * N + i] = _valley_h(tx * 256 + i, tz * 256 + j)
			t.heights = h
			w.mark_dirty(t)
	w.build_pyramid(0)
	return w


func test_ridge_sculpt_raises_crests_cuts_valleys() -> void:
	if _res["skip"] != "":
		return
	var n := 128
	var h := _noise_field(n, 2.0)
	var t0 := Time.get_ticks_msec()
	var r: PackedFloat32Array = _core().call("ridge_sculpt", h, n, n, {"cell": 2.0, "iters": 12, "uplift": 0.0,
		"k_ridge": 0.6, "k_valley": 0.04, "a0": 400.0, "ridge_w": 8.0})
	var ms := Time.get_ticks_msec() - t0
	var up := 0.0
	var down := 0.0
	for k in h.size():
		up = maxf(up, r[k] - h[k])
		down = maxf(down, h[k] - r[k])
	assert_gt(up, 1.0, "crests rise (%.2f m)" % up)
	assert_gt(down, 1.0, "valleys cut (%.2f m)" % down)
	assert_lt(ms, 1500, "128² × 12 passes in %d ms" % ms)
	# гребни — там, где сток по перевёрнутому велик (водоразделы), долины — где велик сток: подъём и водосбор
	# по разные стороны
	var rel := 0.0
	for k in h.size():
		rel += absf(r[k] - h[k])
	assert_gt(rel / h.size(), 0.05, "relief changed broadly")


func test_river_carve_width_and_monotone_bed() -> void:
	if _res["skip"] != "":
		return
	var n := 200
	var h := _noise_field(n, 2.0)
	var r: Dictionary = _core().call("river_carve", h, n, n, {"cell": 2.0, "a_river": 6000.0, "kw": 0.05,
		"w_min": 3.0, "w_max": 22.0, "kd": 0.8, "d0": 1.0})
	var hr: PackedFloat32Array = r["heights"]
	var la: PackedFloat32Array = r["lines"]
	assert_gt(la.size(), 20, "river lines found")
	var lower := true
	for k in h.size():
		if hr[k] > h[k] + 1e-4:
			lower = false
	assert_true(lower, "river only lowers terrain")
	# по каждой линии: дно не растёт вниз по течению, ширина не убывает (водосбор растёт)
	var mono := true
	var wid := true
	var longest := 0
	var k := 0
	while k < la.size():
		var m := int(la[k])
		k += 1
		longest = maxi(longest, m)
		for q in range(1, m):
			var a := k + (q - 1) * 5
			var b := k + q * 5
			if la[b + 2] > la[a + 2] + 1e-3:
				mono = false
			if la[b + 3] < la[a + 3] - 1e-3:
				wid = false
		k += m * 5
	assert_true(mono, "bed is monotone downstream")
	assert_true(wid, "width grows downstream")
	assert_gt(longest, 30, "a long river (%d cells)" % longest)


func test_river_brush_and_features() -> void:
	if _res["skip"] != "":
		return
	var w := _valley_world()
	var b := TerraBrush.new(w)
	b.op = TerraBrush.Op.RIVER
	b.radius = 25.0
	b.strength = 1.0
	b.erode_depth = 1.5
	var before := w.height_at(60.0, 128.0 + 22.0 * sin(60.0 / 28.0), 0)
	b.begin_stroke(230.0, 128.0)
	var t0 := Time.get_ticks_msec()
	var x := 230.0
	while x > 20.0:
		b.stroke_to(x, 128.0 + 22.0 * sin(x / 28.0), 0.05)
		x -= 5.0
	var ms := Time.get_ticks_msec() - t0
	var snap := b.end_stroke()
	assert_false((snap["before"] as Dictionary).is_empty(), "tiles touched")
	var after := w.height_at(60.0, 128.0 + 22.0 * sin(60.0 / 28.0), 0)
	assert_lt(after, before - 0.5, "valley floor carved (%.2f → %.2f)" % [before, after])
	assert_lt(b.last_dab_us / 1000.0, 400.0, "river dab %.0f ms" % (b.last_dab_us / 1000.0))
	print("  river stroke %d ms, features %d" % [ms, b.river_features.size()])
	if OS.get_environment("F5_DEBUG") != "":
		for f in b.river_features:
			print("   ", f["kind"], " a ", f["a"], " r ", snappedf(f["r"], 0.01), " size ", snappedf(f["size"], 0.01))
		var rl := b.river_lines(Rect2(0, 60, 260, 140))
		for L in rl["lines"]:
			var s := ""
			for q in range(0, (L["pts"] as PackedVector3Array).size(), 4):
				var p: Vector3 = L["pts"][q]
				s += "(%d,%d,%.1f) " % [p.x, p.z, p.y]
			print("   line ", s)
	var kinds := {}
	for f in b.river_features:
		kinds[f["kind"]] = int(kinds.get(f["kind"], 0)) + 1
	assert_true(kinds.has("undercut"), "outer banks undercut on bends: %s" % str(kinds))
	assert_true(kinds.has("pool"), "plunge pool under the 6 m step: %s" % str(kinds))
	# подмыв — у воды, под бровкой берега, снаружи изгиба: центр ниже рельефа над ним
	for f in b.river_features:
		if f["kind"] == "undercut":
			var c: Vector3 = (f["a"] + f["b"]) * 0.5
			var g := w.height_at(c.x, c.z, 0)
			assert_gt(g, c.y + f["r"] * 0.5, "undercut roof stays (ground %.1f, centre %.1f, r %.1f)" % [g, c.y, f["r"]])
			break
	for f in b.river_features:
		if f["kind"] == "pool":
			assert_lt(absf(f["a"].x - 150.0), 12.0, "pool near the step (x = %.1f)" % f["a"].x)
			break
	# отмена побитово
	TerraBrush.apply_snapshot(w, snap["before"])
	assert_near(w.height_at(60.0, 128.0 + 22.0 * sin(60.0 / 28.0), 0), before, 1e-4, "undo restores")


func test_ridge_brush() -> void:
	if _res["skip"] != "":
		return
	var w := _valley_world()
	var b := TerraBrush.new(w)
	b.op = TerraBrush.Op.ERODE_RIDGE
	b.radius = 40.0
	b.strength = 1.0
	b.begin_stroke(100.0, 100.0)
	var t0 := Time.get_ticks_usec()
	b.dab(100.0, 100.0, 0.1)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	b.end_stroke()
	assert_gt(b.last_erode_delta, 0.1, "ridge brush changes relief (%.2f m)" % b.last_erode_delta)
	assert_lt(ms, 400.0, "ridge dab %.0f ms" % ms)
	assert_eq(TerraBrush.OP_IDS[TerraBrush.Op.ERODE_RIDGE], "erode_ridge", "preset id")
	assert_eq(TerraBrush.OP_IDS[TerraBrush.Op.RIVER], "river", "preset id")
	assert_eq(TerraBrush.OP_NAMES.size(), TerraBrush.OP_IDS.size(), "names for all ops")


func test_features_to_voxel_chunks() -> void:
	if _res["skip"] != "" or not TerraNative.core().has_method("voxel_build"):
		return
	var root := Node3D.new()
	add_child(root)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.position = Vector3(0, 300, 0)
	cam.make_current()
	var t := TerraTerrain.new()
	t.world_path = tmp_path("flow_voxel_world")
	root.add_child(t)
	for i in 300:
		await frames(1)
		if t.streamer.owned_count() > 20 and t.streamer.coverage(0) >= 1.0 and t.renderer.node_count > 0:
			break
	var g := t.world.height_at(5.0, 5.0, 0)
	assert_false(is_nan(g), "ground")
	var feats := [{"kind": "undercut", "a": Vector3(2.0, g - 1.5, 5.0), "b": Vector3(8.0, g - 1.5, 5.0), "r": 1.2},
		{"kind": "pool", "a": Vector3(30.0, t.world.height_at(30.0, 5.0, 0) - 0.5, 5.0), "b": Vector3.INF, "r": 1.5}]
	var r := TerraVoxelChunk.place_features(t, feats, 24.0, 0.5, 8)
	assert_eq(r["placed"], 2, "both placed")
	assert_gt((r["new"] as Array).size(), 0, "chunks created")
	assert_lt((r["new"] as Array).size(), 9, "not more than max_new")
	var ops := 0
	for ch in r["new"]:
		ops += (ch as TerraVoxelChunk).ops.size()
		assert_lt(ch.position.y, g - 4.0, "chunk reaches below the niche")
	assert_gt(ops, 1, "dig ops added")
	# вторая порция в тех же клетках — новых кусков нет, прежние правки сохранены для отмены
	var r2 := TerraVoxelChunk.place_features(t, feats.slice(0, 1), 24.0, 0.5, 8)
	assert_eq((r2["new"] as Array).size(), 0, "reuses chunks")
	assert_gt((r2["before"] as Dictionary).size(), 0, "before-ops recorded")
	# лимит кусков: признак далеко, max_new = 0 → пропущен
	var r3 := TerraVoxelChunk.place_features(t, [{"kind": "pool", "a": Vector3(500, g, 500), "b": Vector3.INF, "r": 1.0}],
		24.0, 0.5, 0)
	assert_eq(r3["placed"], 0, "skipped over the chunk limit")
	root.queue_free()
	await frames(2)
