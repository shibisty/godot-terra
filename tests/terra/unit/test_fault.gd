extends "res://tests/terra/framework/test_case.gd"
## Разломы (claude/landforms_plan.md п. 6, terracore fault_apply): сброс опускает крыло с уступом, сглаженным
## «возрастом», и затухает к концам; взброс поднимает; сдвиг смещает хребет вдоль линии; грабен / горст / рифт;
## ров ослабленной зоны; линия через точку участка; участок мира с отменой.

const N := 160
const CELL := 10.0


func _core():
	var c := TerraNative.core()
	return c if c != null and c.has_method("fault_apply") else null


func before_each() -> void:
	if _core() == null:
		skip("terracore 0.41+ not loaded")


static func _flat() -> PackedFloat32Array:
	var h := PackedFloat32Array()
	h.resize(N * N)
	h.fill(100.0)
	return h


func _apply(h: PackedFloat32Array, extra: Dictionary) -> PackedFloat32Array:
	# линия вдоль x через середину участка, длина 1200 м
	var p := {"cell": CELL, "line": PackedVector2Array([Vector2(200, 800), Vector2(1400, 800)]), "throw": 50.0,
		"scarp": 20.0, "block": 100000.0}
	p.merge(extra, true)
	return _core().call("fault_apply", h, N, N, p)


func test_normal_reverse_scarp_taper() -> void:
	if _res["skip"] != "":
		return
	var h := _apply(_flat(), {"type": "normal"})
	# + — справа по ходу линии (ход по +x, справа — больше z); середина линии — x = 800
	var c := 80
	assert_near(h[100 * N + c], 50.0, 1.0, "hanging wall dropped by throw")
	assert_near(h[60 * N + c], 100.0, 0.5, "footwall unchanged")
	assert_lt(absf(h[100 * N + 22] - 100.0), 20.0, "displacement tapers to the fault tip")
	assert_near(h[100 * N + 150], 100.0, 0.5, "nothing beyond the tip")
	var rv := _apply(_flat(), {"type": "reverse"})
	assert_near(rv[100 * N + c], 150.0, 1.0, "reverse fault raises")
	# старый уступ — положе
	var young := _apply(_flat(), {"type": "normal", "scarp": 15.0})
	var old := _apply(_flat(), {"type": "normal", "scarp": 150.0})
	var sy := 0.0
	var so := 0.0
	for j in range(60, 120):
		sy = maxf(sy, absf(young[(j + 1) * N + c] - young[j * N + c]))
		so = maxf(so, absf(old[(j + 1) * N + c] - old[j * N + c]))
	assert_gt(sy, so * 3.0, "young scarp steeper (%.1f vs %.1f m per cell)" % [sy, so])
	var other := _apply(_flat(), {"type": "normal", "side": -1})
	assert_near(other[60 * N + c], 50.0, 1.0, "side −1 — the other wall moves")


func test_strike_slip_offsets_ridge() -> void:
	if _res["skip"] != "":
		return
	# хребет вдоль z (поперёк разлома) на x = 600 м
	var h := PackedFloat32Array()
	h.resize(N * N)
	for j in N:
		for i in N:
			h[j * N + i] = 100.0 + 80.0 * exp(-pow((i * CELL - 600.0) / 60.0, 2.0))
	var s := _apply(h, {"type": "strike", "offset": 300.0, "scarp": 20.0, "taper": false})
	var peak := func(row: int) -> float:
		var best := 0
		for i in N:
			if s[row * N + i] > s[row * N + best]:
				best = i
		return best * CELL
	var a: float = peak.call(40)
	var b: float = peak.call(120)
	assert_near(absf(a - b), 300.0, 25.0, "ridge offset along the fault (%.0f vs %.0f)" % [a, b])
	assert_near(_range(s).y, 180.0, 1.0, "heights kept (relief moved, not raised)")


static func _range(a: PackedFloat32Array) -> Vector2:
	var lo := INF
	var hi := -INF
	for v in a:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	return Vector2(lo, hi)


func test_graben_horst_rift_trench() -> void:
	if _res["skip"] != "":
		return
	var g := _apply(_flat(), {"type": "graben", "width": 400.0})
	assert_near(g[80 * N + 80], 50.0, 1.0, "graben floor down")
	assert_near(g[20 * N + 80], 100.0, 0.5, "outside unchanged")
	var hs := _apply(_flat(), {"type": "horst", "width": 400.0})
	assert_near(hs[80 * N + 80], 150.0, 1.0, "horst up")
	var r := _apply(_flat(), {"type": "rift", "width": 400.0, "shoulder": 0.4, "block": 300.0})
	assert_near(r[80 * N + 80], 50.0, 2.0, "rift floor down")
	assert_gt(r[55 * N + 80], 110.0, "rift shoulders raised (%.1f)" % r[55 * N + 80])
	var t := _apply(_flat(), {"type": "normal", "throw": 0.0, "trench": 12.0, "trench_w": 30.0})
	assert_near(t[80 * N + 80], 88.0, 1.0, "trench along the line")
	# линия через точку: длина и изгиб
	var ln := TerraErosionJob.fault_line(100.0, 50.0, 90.0, 2000.0, 300.0)
	assert_near(ln[0].distance_to(ln[8]), 2000.0, 1.0, "fault length")
	assert_near(ln[4].distance_to(Vector2(100.0, 50.0)), 300.0, 1.0, "bend at the middle")


func test_world_job_fault() -> void:
	if _res["skip"] != "":
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 6})
	for tz in range(-1, 1):
		for tx in range(-1, 1):
			var tl := TerraTile.create(2, Vector2i(tx, tz), w.n, 20.0)
			w.mark_dirty(tl)
	var job := TerraErosionJob.new(w)
	job.model = "fault"
	job.level = 2
	job.size = 1600.0
	job.feather = 100.0
	job.params = {"type": "graben", "angle": 0.0, "length": 1200.0, "width": 200.0, "throw": 30.0, "scarp": 10.0}
	var snap := job.run_now()
	assert_eq(job.state, "done", "fault job done")
	assert_near(w.height_at(0.0, 0.0, 2), -10.0, 1.5, "graben in the world")
	TerraBrush.apply_snapshot(w, snap["before"])
	assert_near(w.height_at(0.0, 0.0, 2), 20.0, 1e-3, "undo")
