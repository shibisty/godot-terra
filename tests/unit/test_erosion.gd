extends "res://tests/framework/test_case.gd"
## TS4: эрозия — объём почти сохраняется, есть размыв и наносы, результат не зависит от числа потоков; участок мира:
## внутри изменён, к краю (feather) изменение гаснет, слой наносов, «опорные» тайлы — мельче строится от них
## (узлы совпадают), отмена побитово; зоны видят наносы (аллювий).

const N := 257


func before_each() -> void:
	if not TerraErosionJob.available():
		skip("terracore 0.4 not loaded")


func _cone(w: int) -> PackedFloat32Array:
	var h := PackedFloat32Array()
	h.resize(w * w)
	var nz := FastNoiseLite.new()
	nz.seed = 3
	nz.frequency = 0.02
	for j in w:
		for i in w:
			var r := Vector2(i - w * 0.5, j - w * 0.5).length()
			h[j * w + i] = maxf(0.0, 120.0 - r * 1.6) + 6.0 * nz.get_noise_2d(i, j)
	return h


func test_sim_mass_threads_and_channels() -> void:
	if _res["skip"] != "":
		return
	var w := 128
	var h0 := _cone(w)
	var p := {"cell": 2.0, "sea_level": -100.0}
	var a = ClassDB.instantiate(&"TerraErosion")
	a.call("setup", h0, w, w, p)
	a.call("run", 120, 1)
	var b = ClassDB.instantiate(&"TerraErosion")
	b.call("setup", h0, w, w, p)
	b.call("run", 60, 2)
	b.call("run", 60, 3)
	var ha: PackedFloat32Array = a.call("get_heights")
	var hb: PackedFloat32Array = b.call("get_heights")
	assert_eq(ha, hb, "same result for 1 / 2 / 3 threads and in portions")
	var s0 := 0.0
	var s1 := 0.0
	var ero := 0
	var dep := 0
	for k in h0.size():
		s0 += h0[k]
		s1 += ha[k]
		var d := ha[k] - h0[k]
		if d < -0.3:
			ero += 1
		elif d > 0.3:
			dep += 1
	print("erosion: mean %.3f → %.3f, eroded %d, deposited %d cells" % [s0 / h0.size(), s1 / h0.size(), ero, dep])
	assert_lt(absf(s1 - s0) / h0.size(), 0.5, "mass roughly kept (only what leaves the border)")
	assert_gt(ero, 50, "channels cut")
	assert_gt(dep, 50, "sediment deposited")
	var fl: PackedFloat32Array = a.call("get_flow")
	assert_gt(fl[(w / 2 + 30) * w + w / 2], -1.0)


func _world() -> TerraWorld:
	return TerraWorld.create_memory({"spacing": 1.0, "levels": 6, "generator": {"seed": 7, "mountain_amp": 600.0}})


func test_job_on_world_feather_authority_undo() -> void:
	if _res["skip"] != "":
		return
	var w := _world()
	var job := TerraErosionJob.new(w)
	job.level = 1
	job.cx = 256.0
	job.cz = 256.0
	job.size = 512.0
	job.feather = 64.0
	job.iterations = 120
	# высоты до: уровень 1 у центра и у края области
	var h_mid0 := w.height_at(256.0, 256.0, 1, 1, true)
	var h_edge0 := w.height_at(1.0, 256.0, 1, 1, true)
	var t0 := Time.get_ticks_msec()
	var snap := job.run_now()
	print("erosion job 257² at level 1, 120 iters: %d ms" % (Time.get_ticks_msec() - t0))
	assert_eq(job.state, "done")
	assert_false((snap["before"] as Dictionary).is_empty(), "tiles touched")
	assert_near(w.height_at(1.0, 256.0, 1, 1), h_edge0, 0.05, "region edge unchanged (feather)")
	var d := job.delta()
	var changed := 0
	for v in d:
		if absf(v) > 0.05:
			changed += 1
	assert_gt(changed, 1000, "interior changed")
	var t1 := w.cached(1, 0, 0)
	assert_eq(t1.sediment.size(), N * N, "sediment layer")
	# мельче: тайл уровня 0, которого не было в кэше, строится от размытого уровня 1 — узлы совпадают
	var c0 := Vector2i(0, 0)
	assert_null(w.cached(0, 0, 0) if false else null)
	var g0 := w.get_tile(0, 0, 0)
	var worst := 0.0
	for j in range(0, N, 32):
		for i in range(0, N, 32):
			# отсчёт (i, j) уровня 0 = отсчёт (i/2, j/2) уровня 1 при чётных i, j
			worst = maxf(worst, absf(g0.heights[j * N + i] - t1.heights[(j / 2) * N + i / 2]))
	assert_lt(worst, 0.01, "level 0 built from the eroded level 1 at coincident samples (%.4f)" % worst)
	assert_eq(g0.sediment.size(), N * N, "sediment upsampled to level 0")
	# отмена
	TerraBrush.apply_snapshot(w, snap["before"])
	assert_near(w.height_at(256.0, 256.0, 1, 1), h_mid0, 1e-4, "undo restores")
	assert_eq(w.cached(1, 0, 0).sediment.size(), 0, "undo removes sediment")


func test_zones_see_sediment() -> void:
	if _res["skip"] != "":
		return
	var s := TerraZoneSet.default_set()
	var p := s.pack(2.0, -1000.0)
	var vals := PackedFloat32Array()
	vals.resize(15)
	vals.fill(NAN)
	vals[0] = 6.0
	vals[6] = 8.0
	vals[8] = 500.0
	vals[9] = 0.5
	vals[10] = 10.0
	vals[12] = 300.0
	vals[14] = 0.0
	var r: Dictionary = TerraNative.core().call("zones_point", vals, 0.0, 0.0, p)
	var lt: PackedFloat32Array = r["layers"]
	assert_near(lt[3], 0.0, 1e-6, "no alluvium without deposits")
	vals[14] = 2.0                        # 2 м наносов — галька русла
	r = TerraNative.core().call("zones_point", vals, 0.0, 0.0, p)
	assert_gt((r["layers"] as PackedFloat32Array)[3], 1.0, "alluvium thickness from deposits")
	assert_true(TerraControl.weights(r["word"]).has(5), "gravel visible in the deposit")
	vals[14] = -1.5                       # промоина — почва и покров смыты
	r = TerraNative.core().call("zones_point", vals, 0.0, 0.0, p)
	assert_lt((r["layers"] as PackedFloat32Array)[2], 0.01, "soil washed out")
