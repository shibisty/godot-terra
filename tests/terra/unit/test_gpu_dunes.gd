extends "res://tests/terra/framework/test_case.gd"
## V2: дюны на видеокарте (TerraGpuDunes, shaders/terra_dunes.glsl): тот же автомат, что terracore dunes.cpp —
## песок сохраняется, редкий песок собирается в барханы так же, как на CPU (доля клеток с песком близка к CPU);
## область пера — вне контура рельеф не меняется, отмена побитово. Без видеокарты (--headless) — пропуск.

const N := 257


func before_each() -> void:
	if not TerraGpuDunes.available():
		skip("no RenderingDevice (headless)")
	elif not TerraErosionJob.available("dunes"):
		skip("terracore not loaded")


func _flat_world(cell := 4.0) -> TerraWorld:
	var w := TerraWorld.create_memory({"spacing": cell, "levels": 3})
	for tz: int in [-1, 0]:
		for tx: int in [-1, 0]:
			var t := w.editable_tile(0, tx, tz)
			var hh := PackedFloat32Array()
			hh.resize(N * N)
			hh.fill(10.0)
			t.heights = hh
			w.mark_dirty(t)
	return w


func _occ(s: PackedFloat32Array) -> Array:
	var tot := 0.0
	var occ := 0
	for v in s:
		tot += v
		if v > 0.0:
			occ += 1
	return [tot, occ]


## Редкий песок (0.72 м при плите 1 м — как пресет «Барханы» на шаге 4 м): 200 свипов, ветер на +x.
func test_sparse_sand_gathers_like_cpu() -> void:
	if _res["skip"] != "":
		return
	var cell := 4.0
	var w := _flat_world(cell)
	var pr := {"sand": 0.72, "jump": 2.0, "winds": [[0.0, 1.0]], "seed": 1}
	var g := TerraGpuDunes.new(w, 0, Rect2(-250, -250, 500, 500), PackedFloat32Array(), pr)
	assert_true(g.ok(), "gpu window")
	var W: int = g.ctx["w"]
	var H: int = g.ctx["h"]
	var a0 := _occ(g.sand())
	var t0 := Time.get_ticks_msec()
	g.step(200)
	var ms := Time.get_ticks_msec() - t0
	var a1 := _occ(g.sand())
	var c = ClassDB.instantiate(&"TerraDunes")
	var p := pr.duplicate()
	p["cell"] = cell
	p["iters"] = 200
	c.call("setup", g._h0, W, H, p, PackedFloat32Array())
	c.call("run", 200, 0)
	var b1 := _occ(c.call("get_flow"))
	print("    dunes %d×%d, 200 sweeps %d ms: sand %.0f → %.0f m·cells; cells with sand %d → gpu %d, cpu %d" % [
		W, H, ms, a0[0], a1[0], a0[1], a1[1], b1[1]])
	assert_near(a1[0], a0[0], 0.5, "sand conserved")
	assert_lt(float(a1[1]), 0.8 * a0[1], "sand gathered (fewer cells with sand)")
	assert_lt(absf(float(a1[1]) - float(b1[1])), 0.15 * b1[1], "as on cpu (within 15 %)")
	g.free_gpu()


func test_area_mask_and_undo() -> void:
	if _res["skip"] != "":
		return
	var w := _flat_world()
	var before := {}
	for k in w.cached_keys():
		before[k] = w.cached_by_key(k).heights.duplicate()
	var poly := PackedVector2Array([Vector2(-150, -100), Vector2(150, -100), Vector2(150, 100), Vector2(-150, 100)])
	var rect := TerraAreaOps.poly_rect(poly).grow(40.0)
	var reg := TerraAreaOps.region_of(w, 0, rect)
	var mk := TerraAreaOps.mask_of(poly, 8.0, reg)
	var g := TerraGpuDunes.new(w, 0, rect, mk, {"sand": 4.0, "jump": 2.0, "seed": 2})
	g.step(60)
	g.apply()
	var h := g.heights()
	var hv: PackedFloat32Array = g.ctx["hv"]
	var inside := 0.0
	var outside := 0.0
	for k in h.size():
		if mk[k] > 0.0:
			inside = maxf(inside, absf(h[k] - hv[k]))
		else:
			outside = maxf(outside, absf(h[k] - hv[k]))
	print("    dunes area: inside max %.2f m, outside max %.6f m" % [inside, outside])
	assert_gt(inside, 1.0, "sand inside the area")
	assert_lt(outside, 1e-6, "outside the area unchanged")
	TerraBrush.apply_snapshot(w, g.snap["before"])
	var same := true
	for k in before:
		same = same and w.cached_by_key(k).heights == before[k]
	assert_true(same, "undo restores the tiles exactly")
	g.free_gpu()
