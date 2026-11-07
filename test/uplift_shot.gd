extends SceneTree
## Горы по стоку (stream power, terracore TerraUplift): огибающая → рельеф. Пары «огибающая | после»: купол
## (массив), вытянутая гряда (хребет с отрогами), спектр (складки). Окружение: OUT, N, KM, ITERS, MAT, SMOOTH, M.

static func shade(h: PackedFloat32Array, n: int, cell: float, lo: float, hi: float) -> Image:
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
	return img


func _env(k: String, d: float) -> float:
	return float(OS.get_environment(k)) if OS.get_environment(k) != "" else d


func _init() -> void:
	var out := OS.get_environment("OUT") if OS.get_environment("OUT") != "" else "/tmp/uplift.png"
	var n := int(_env("N", 384))
	var km := _env("KM", 16.0)
	var cell := km * 1000.0 / n
	var shapes := []
	# купол — массив
	var dome := PackedFloat32Array()
	dome.resize(n * n)
	var ridge := PackedFloat32Array()
	ridge.resize(n * n)
	for j in n:
		for i in n:
			var u := (i + 0.5) / n * 2.0 - 1.0
			var v := (j + 0.5) / n * 2.0 - 1.0
			var r := sqrt(u * u + v * v)
			dome[j * n + i] = 200.0 + 1300.0 * exp(-pow(r / 0.5, 2.0))
			var a := deg_to_rad(25.0)
			var x := u * cos(a) + v * sin(a)
			var y := -u * sin(a) + v * cos(a)
			ridge[j * n + i] = 200.0 + 1200.0 * exp(-pow(y / 0.22, 2.0)) * (1.0 - smoothstep(0.55, 0.85, absf(x)))
	shapes.append(dome)
	shapes.append(ridge)
	var g := TerraGenerator.from_dict({"type": "spectral", "seed": 7, "spec_mask": 0.0, "hills_amp": 0.0, "spec_mid": 0.0,
		"detail_amp": 0.0, "continent_amp": 0.0})
	shapes.append(g.heights(0, 0, n, cell))
	var imgs := []
	for sh in shapes:
		var e = ClassDB.instantiate(&"TerraUplift")
		var t0 := Time.get_ticks_msec()
		e.call("setup", sh, n, n, {"cell": cell, "iters": int(_env("ITERS", 160)), "maturity": _env("MAT", 0.8),
			"smooth": _env("SMOOTH", 0.3), "m": _env("M", 0.45)})
		e.call("run", 100000, 0)
		var h: PackedFloat32Array = e.call("get_heights")
		print("uplift ms ", Time.get_ticks_msec() - t0, " T ", e.call("settle_time"))
		var lo := INF
		var hi := -INF
		for v in sh:
			lo = minf(lo, v)
			hi = maxf(hi, v)
		imgs.append(shade(sh, n, cell, lo, hi))
		imgs.append(shade(h, n, cell, lo, hi))
	var big := Image.create(n * 2 + 8, n * 3 + 16, false, Image.FORMAT_RGB8)
	big.fill(Color.WHITE)
	for k in imgs.size():
		big.blit_rect(imgs[k], Rect2i(0, 0, n, n), Vector2i((k % 2) * (n + 8), (k / 2) * (n + 8)))
	big.save_png(out)
	print("saved ", out)
	quit()
