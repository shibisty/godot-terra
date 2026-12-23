extends "res://tests/terra/framework/test_case.gd"
## V1: эрозия на видеокарте (TerraGpuErosion, shaders/terra_erosion.glsl) — те же формулы, что terracore
## erosion.cpp: на конусе без маски результат близок к CPU (не побитово — другой порядок сложений на GPU);
## маска кисти — вне круга дно не меняется; область пера — изменение только внутри, отмена побитово.
## Без видеокарты (--headless) — пропуск.

const N := 257


func before_each() -> void:
	if not TerraGpuErosion.available():
		skip("no RenderingDevice (headless)")
	elif not TerraErosionJob.available():
		skip("terracore not loaded")


func _cone_world(cell := 2.0) -> TerraWorld:
	var w := TerraWorld.create_memory({"spacing": cell, "levels": 3})
	var nz := FastNoiseLite.new()
	nz.seed = 3
	nz.frequency = 0.02
	for tz: int in [-1, 0]:
		for tx: int in [-1, 0]:
			var t := w.editable_tile(0, tx, tz)
			var hh := PackedFloat32Array()
			hh.resize(N * N)
			for j in N:
				for i in N:
					var x: float = (tx * (N - 1) + i) * cell
					var z: float = (tz * (N - 1) + j) * cell
					hh[j * N + i] = maxf(0.0, 120.0 - Vector2(x, z).length() / cell * 1.6) + 6.0 * nz.get_noise_2d(x / cell, z / cell)
			t.heights = hh
			w.mark_dirty(t)
	return w


## GPU ≈ CPU: те же 120 шагов на конусе 128×128 клеток (без маски) — средняя разница мала по сравнению с размывом.
func test_gpu_close_to_cpu() -> void:
	if _res["skip"] != "":
		return
	var cell := 2.0
	var w := _cone_world(cell)
	var rect := Rect2(-128.0, -128.0, 254.0, 254.0)
	var g := TerraGpuErosion.new(w, 0, rect, PackedFloat32Array(), {"sea_level": -100.0})
	assert_true(g.ok(), "gpu window")
	var h0: PackedFloat32Array = (g.ctx["hv"] as PackedFloat32Array).duplicate()
	var W: int = g.ctx["w"]
	var H: int = g.ctx["h"]
	g.step(120)
	var hg := g.heights()
	var c = ClassDB.instantiate(&"TerraErosion")
	c.call("setup", h0, W, H, {"cell": cell, "sea_level": -100.0})
	c.call("run", 120, 1)
	var hc: PackedFloat32Array = c.call("get_heights")
	var diff := 0.0
	var change := 0.0
	var mx := 0.0
	for k in hg.size():
		diff += absf(hg[k] - hc[k])
		change += absf(hc[k] - h0[k])
		mx = maxf(mx, absf(hg[k] - hc[k]))
	print("    gpu vs cpu: mean |diff| %.4f m, max %.3f m; mean |change| (cpu) %.4f m; %d steps %.1f ms" % [
		diff / hg.size(), mx, change / hg.size(), g.steps, g.last_ms])
	assert_gt(change, 0.0, "erosion changed the ground")
	assert_lt(diff, 0.01 * change, "gpu within 1 % of the cpu change (lavapipe: ~1e-7 m)")
	g.free_gpu()


## Кисть: дождь и изменение — только в круге; снаружи дно не меняется; apply пишет в тайлы, отмена побитово.
func test_brush_mask_and_undo() -> void:
	if _res["skip"] != "":
		return
	var w := _cone_world()
	var g := TerraGpuErosion.new(w, 0, Rect2(-200.0, -200.0, 400.0, 400.0))
	var before := {}
	for k in w.cached_keys():
		before[k] = w.cached_by_key(k).heights.duplicate()
	g.set_brush(60.0, 0.0, 30.0, 0.5)
	for i in 10:
		g.step(20)
		g.apply()
	var h := g.heights()
	var hv: PackedFloat32Array = g.ctx["hv"]
	var sp: float = g.ctx["sp"]
	var inside := 0.0
	var outside := 0.0
	for j in int(g.ctx["h"]):
		for i in int(g.ctx["w"]):
			var k := j * int(g.ctx["w"]) + i
			var x := (int(g.ctx["rgx0"]) + i) * sp
			var z := (int(g.ctx["rgz0"]) + j) * sp
			var r := Vector2(x - 60.0, z).length()
			if r > 31.0:
				outside = maxf(outside, absf(h[k] - hv[k]))
			else:
				inside = maxf(inside, absf(h[k] - hv[k]))
	print("    brush: inside max %.3f m, outside max %.6f m, %.1f ms/frame" % [inside, outside, g.last_ms])
	assert_gt(inside, 0.01, "brush eroded inside")
	assert_lt(outside, 1e-6, "nothing changed outside the brush")
	assert_near(w.height_at(60.0, 0.0, 0), h[roundi(0.0 / sp - g.ctx["rgz0"]) * int(g.ctx["w"]) + roundi(60.0 / sp - g.ctx["rgx0"])], 1e-3, "tiles follow the window")
	TerraBrush.apply_snapshot(w, g.snap["before"])
	var same := true
	for k in before:
		same = same and w.cached_by_key(k).heights == before[k]
	assert_true(same, "undo restores the tiles exactly")
	g.free_gpu()


## Область пера: маска многоугольника — изменение только внутри (с плавным краем).
func test_area_mask() -> void:
	if _res["skip"] != "":
		return
	var w := _cone_world()
	var poly := PackedVector2Array([Vector2(20, -40), Vector2(100, -40), Vector2(100, 40), Vector2(20, 40)])
	var rect := TerraAreaOps.poly_rect(poly).grow(40.0)
	var reg := TerraAreaOps.region_of(w, 0, rect)
	var mk := TerraAreaOps.mask_of(poly, 4.0, reg)
	var g := TerraGpuErosion.new(w, 0, rect, mk)
	g.step(200)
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
	print("    area: inside max %.3f m, outside max %.6f m" % [inside, outside])
	assert_gt(inside, 0.01, "area eroded")
	assert_lt(outside, 1e-6, "outside the area unchanged")
	g.free_gpu()
