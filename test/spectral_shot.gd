extends SceneTree
## Спектральный рельеф: карта сверху (отмывка) — синтетика (шум) | спектр (FFT + шум мельче границы) | спектр +
## сток (хребты ridge_sculpt и реки river_carve). Окружение: OUT (png), SEED, KM (размер, км), N (отсчётов), GEN (JSON
## поверх генератора «spectral»).

func _shade(h: PackedFloat32Array, n: int, cell: float, lines := PackedFloat32Array(), lo := INF, hi := -INF) -> Image:
	if lo == INF:
		for v in h:
			lo = minf(lo, v)
			hi = maxf(hi, v)
	var img := Image.create(n, n, false, Image.FORMAT_RGB8)
	var L := Vector3(-0.6, 0.62, -0.5).normalized()
	for j in n:
		for i in n:
			var hx := h[j * n + mini(i + 1, n - 1)] - h[j * n + maxi(i - 1, 0)]
			var hz := h[mini(j + 1, n - 1) * n + i] - h[maxi(j - 1, 0) * n + i]
			var nr := Vector3(-hx / (2.0 * cell), 1.0, -hz / (2.0 * cell)).normalized()
			var sh := clampf(nr.dot(L), 0.0, 1.0)
			var t := clampf((h[j * n + i] - lo) / maxf(1e-6, hi - lo), 0.0, 1.0)
			var c := Color(0.3, 0.38, 0.22).lerp(Color(0.55, 0.5, 0.4), minf(1.0, t / 0.6))
			if t > 0.6:
				c = c.lerp(Color(0.95, 0.95, 0.97), (t - 0.6) / 0.4)
			img.set_pixel(i, j, c * (0.22 + 0.9 * sh))
	var k := 0
	while k < lines.size():
		var m := int(lines[k])
		k += 1
		for q in m:
			var x := int(lines[k + q * 5])
			var z := int(lines[k + q * 5 + 1])
			if x >= 0 and z >= 0 and x < n and z < n:
				img.set_pixel(x, z, Color(0.25, 0.5, 0.95))
		k += m * 5
	return img


func _init() -> void:
	var out := OS.get_environment("OUT") if OS.get_environment("OUT") != "" else "/tmp/spectral.png"
	var seed := int(OS.get_environment("SEED")) if OS.get_environment("SEED") != "" else 7
	var km := float(OS.get_environment("KM")) if OS.get_environment("KM") != "" else 16.0
	var n := int(OS.get_environment("N")) if OS.get_environment("N") != "" else 512
	var extra = JSON.parse_string(OS.get_environment("GEN")) if OS.get_environment("GEN") != "" else {}
	var cell := km * 1000.0 / n
	var gs := {"type": "spectral", "seed": seed}
	gs.merge(extra, true)
	var g0 := TerraGenerator.from_dict({"seed": seed})
	var g1 := TerraGenerator.from_dict(gs)
	var t0 := Time.get_ticks_msec()
	var h0: PackedFloat32Array = g0.heights(0, 0, n, cell)
	var h1: PackedFloat32Array = g1.heights(0, 0, n, cell)
	print("gen ms ", Time.get_ticks_msec() - t0, " hills_amp ", g1.params["hills_amp"])
	var c := TerraNative.core()
	t0 = Time.get_ticks_msec()
	var h2: PackedFloat32Array = c.call("ridge_sculpt", h1, n, n, {"cell": cell, "iters": 10, "uplift": 0.0,
		"k_ridge": 4.0, "k_valley": 0.02, "a0": 4.0e5, "ridge_w": cell * 3.0, "talus_deg": 42.0})
	var r: Dictionary = c.call("river_carve", h2, n, n, {"cell": cell, "a_river": 2.0e7, "kw": 0.03, "w_min": cell * 1.2,
		"w_max": 200.0, "kd": 6.0, "d0": 4.0})
	print("flow ms ", Time.get_ticks_msec() - t0)
	var lo := INF
	var hi := -INF
	for v in h1:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	print("relief ", lo, " .. ", hi)
	var imgs := [_shade(h0, n, cell), _shade(h1, n, cell), _shade(r["heights"], n, cell, r["lines"], lo, hi)]
	var W := n * 3 + 16
	var big := Image.create(W, n, false, Image.FORMAT_RGB8)
	big.fill(Color.WHITE)
	for i in 3:
		big.blit_rect(imgs[i], Rect2i(0, 0, n, n), Vector2i(i * (n + 8), 0))
	big.save_png(out)
	print("saved ", out)
	quit()
