extends "res://tests/terra/framework/test_case.gd"
## Дюны (claude/landforms_plan.md п. 4, terracore TerraDunes — автомат Вернера): песок не теряется, поперечные
## гряды — поперёк ветра с крутым подветренным склоном, сейфы — вдоль равнодействующей двух ветров, барханы —
## на голом между ними, уклоны не круче откоса, звёздчатые — пирамиды; участок мира с отменой.

const N := 96


func before_each() -> void:
	if not ClassDB.class_exists(&"TerraDunes"):
		skip("terracore 0.39+ not loaded")


static func _run(extra: Dictionary, n := N) -> Dictionary:
	var bed := PackedFloat32Array()
	bed.resize(n * n)
	bed.fill(50.0)
	var e = ClassDB.instantiate(&"TerraDunes")
	var p := {"cell": 4.0, "sand": 8.0, "jump": 2.0, "winds": [[0.0, 1.0]], "iters": 500, "seed": 2}
	p.merge(extra, true)
	e.call("setup", bed, n, n, p)
	var s0: PackedFloat32Array = e.call("get_flow")
	e.call("run", 100000, 0)
	return {"h": e.call("get_heights"), "s0": s0, "s": e.call("get_flow")}


static func _grad(h: PackedFloat32Array, n: int) -> Dictionary:
	var gx2 := 0.0
	var gz2 := 0.0
	var lee := PackedFloat32Array()
	var stoss := PackedFloat32Array()
	for j in n:
		for i in n:
			var gx := (h[j * n + (i + 1) % n] - h[j * n + (i - 1 + n) % n]) / 8.0
			var gz := (h[((j + 1) % n) * n + i] - h[((j - 1 + n) % n) * n + i]) / 8.0
			gx2 += gx * gx
			gz2 += gz * gz
			if gx < 0.0:
				lee.append(-gx)
			else:
				stoss.append(gx)
	lee.sort()
	stoss.sort()
	return {"x": gx2, "z": gz2, "lee95": lee[int(lee.size() * 0.95)] if lee.size() > 0 else 0.0,
		"stoss95": stoss[int(stoss.size() * 0.95)] if stoss.size() > 0 else 0.0}


static func _sum(a: PackedFloat32Array) -> float:
	var s := 0.0
	for v in a:
		s += v
	return s


func test_transverse_mass_and_lee() -> void:
	if _res["skip"] != "":
		return
	var r := _run({})
	assert_near(_sum(r["s"]), _sum(r["s0"]), 1e-3, "sand is conserved")
	var g := _grad(r["h"], N)
	assert_gt(g["x"], g["z"] * 2.0, "ridges across the wind (%.3f vs %.3f)" % [g["x"], g["z"]])
	assert_gt(g["lee95"], g["stoss95"] * 1.2, "lee slope steeper than stoss (%.2f vs %.2f)" % [g["lee95"], g["stoss95"]])
	# уклон — не круче откоса (34°), с запасом на сглаживание
	var over := 0
	var h: PackedFloat32Array = r["h"]
	for j in N:
		for i in N:
			var gx := absf(h[j * N + (i + 1) % N] - h[j * N + i]) / 4.0
			if gx > tan(deg_to_rad(34.0)) * 1.1:
				over += 1
	assert_lt(float(over) / (N * N), 0.01, "slopes within repose (%d)" % over)
	var mx := 0.0
	for v in (r["s"] as PackedFloat32Array):
		mx = maxf(mx, v)
	assert_gt(mx, 16.0, "dunes grew (%.1f m)" % mx)


func test_seif_barchan_star() -> void:
	if _res["skip"] != "":
		return
	# два ветра ±65° около +x — гряды вдоль x (поперёк сильнее меняется)
	var seif := _run({"sand": 5.0, "winds": [[-65.0, 1.0], [65.0, 1.0]]})
	var g := _grad(seif["h"], N)
	assert_gt(g["z"], g["x"] * 1.5, "seif ridges along the resultant (%.3f vs %.3f)" % [g["z"], g["x"]])
	# мало песка — барханы: между ними голо
	var bar := _run({"sand": 0.7})
	var bare := 0
	var mx := 0.0
	for v in (bar["s"] as PackedFloat32Array):
		if v < 0.5:
			bare += 1
		mx = maxf(mx, v)
	assert_gt(float(bare) / (N * N), 0.4, "bare ground between barchans (%.2f)" % (float(bare) / (N * N)))
	assert_gt(mx, 3.0, "barchans are dunes, not a sheet (%.1f m)" % mx)
	# звёздчатые — пирамиды, детерминированно
	var st := _run({"star": true, "star_spacing": 120.0, "sand": 8.0})
	var st2 := _run({"star": true, "star_spacing": 120.0, "sand": 8.0})
	assert_eq(st["h"], st2["h"], "same seed — same stars")
	var pk := 0.0
	for v in (st["s"] as PackedFloat32Array):
		pk = maxf(pk, v)
	assert_gt(pk, 30.0, "star peaks (%.1f m)" % pk)
	var other := _run({"seed": 9})
	assert_ne(other["h"], _run({})["h"], "other seed — other dunes")


func test_world_job_dunes() -> void:
	if _res["skip"] != "":
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 6})
	for tz in range(-1, 1):
		for tx in range(-1, 1):
			var t := TerraTile.create(2, Vector2i(tx, tz), w.n, 10.0)
			w.mark_dirty(t)
	var job := TerraErosionJob.new(w)
	job.model = "dunes"
	job.level = 2
	job.size = 400.0
	job.feather = 40.0
	job.iterations = 60
	job.params = {"sand": 6.0, "jump": 2.0, "winds": [[0.0, 1.0]], "seed": 1}
	var snap := job.run_now()
	assert_eq(job.state, "done", "dunes job done")
	var raised := 0
	for x in range(-120, 121, 20):
		if w.height_at(float(x), 0.0, 2) > 11.0:
			raised += 1
	assert_gt(raised, 5, "sand on the ground")
	assert_near(w.height_at(195.0, 195.0, 2), 10.0, 0.5, "edge untouched (feather)")
	TerraBrush.apply_snapshot(w, snap["before"])
	assert_near(w.height_at(0.0, 0.0, 2), 10.0, 1e-4, "undo")
