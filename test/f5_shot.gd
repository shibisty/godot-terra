extends SceneTree
## F5: хребты и реки по стоку — карта до / после (теневая отмывка) + осевые линии рек. Окружение: OUT (папка png),
## RIDGE_IT, UPL, KR, KV, GRID.

func _shade(h: PackedFloat32Array, n: int, cell: float, lines := PackedFloat32Array()) -> Image:
	var img := Image.create(n, n, false, Image.FORMAT_RGB8)
	var lo := INF
	var hi := -INF
	for v in h:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	for j in n:
		for i in n:
			var i0 := maxi(i - 1, 0)
			var i1 := mini(i + 1, n - 1)
			var j0 := maxi(j - 1, 0)
			var j1 := mini(j + 1, n - 1)
			var dx := (h[j * n + i1] - h[j * n + i0]) / ((i1 - i0) * cell)
			var dz := (h[j1 * n + i] - h[j0 * n + i]) / ((j1 - j0) * cell)
			var nn := Vector3(-dx, 1.0, -dz).normalized()
			var l := clampf(nn.dot(Vector3(-0.6, 0.7, -0.4).normalized()), 0.0, 1.0)
			var t := (h[j * n + i] - lo) / maxf(1e-3, hi - lo)
			var c := Color(0.35 + 0.4 * t, 0.42 + 0.3 * t, 0.3 + 0.25 * t) * (0.25 + 0.85 * l)
			img.set_pixel(i, j, c)
	var k := 0
	while k < lines.size():
		var m := int(lines[k])
		k += 1
		for q in m:
			var x := int(lines[k])
			var z := int(lines[k + 1])
			img.set_pixel(clampi(x, 0, n - 1), clampi(z, 0, n - 1), Color(0.2, 0.5, 1.0))
			k += 5
	return img


func _init() -> void:
	var core = ClassDB.instantiate(&"TerraCore")
	print(core.call("version"))
	var n := int(OS.get_environment("GRID")) if OS.get_environment("GRID") != "" else 200
	var cell := 2.0
	var fn := FastNoiseLite.new()
	fn.seed = 7
	fn.frequency = 0.004
	fn.fractal_octaves = 5
	var h := PackedFloat32Array()
	h.resize(n * n)
	for j in n:
		for i in n:
			var x := i * cell
			var z := j * cell
			h[j * n + i] = 40.0 * fn.get_noise_2d(x, z) + 0.08 * x + 25.0 * exp(-pow((z - n) / 120.0, 2.0))
	var out := OS.get_environment("OUT") if OS.get_environment("OUT") != "" else "/tmp/f5"
	DirAccess.make_dir_recursive_absolute(out)
	_shade(h, n, cell).save_png(out + "/0_src.png")
	var t0 := Time.get_ticks_msec()
	var it := int(OS.get_environment("RIDGE_IT")) if OS.get_environment("RIDGE_IT") != "" else 12
	var rp := {"cell": cell, "iters": it, "uplift": float(OS.get_environment("UPL")) if OS.get_environment("UPL") != "" else 0.08,
		"k_ridge": float(OS.get_environment("KR")) if OS.get_environment("KR") != "" else 0.3,
		"k_valley": float(OS.get_environment("KV")) if OS.get_environment("KV") != "" else 0.01, "a0": 400.0, "ridge_w": float(OS.get_environment("RW")) if OS.get_environment("RW") != "" else 8.0}
	var hr: PackedFloat32Array = core.call("ridge_sculpt", h, n, n, rp)
	print("ridge ms ", Time.get_ticks_msec() - t0)
	var dmax := 0.0
	for k in h.size():
		dmax = maxf(dmax, absf(hr[k] - h[k]))
	print("ridge dmax ", dmax)
	_shade(hr, n, cell).save_png(out + "/1_ridge.png")
	t0 = Time.get_ticks_msec()
	var r: Dictionary = core.call("river_carve", hr, n, n, {"cell": cell, "a_river": 6000.0, "kw": 0.05, "w_min": 3.0,
		"w_max": 22.0, "kd": 0.8, "d0": 1.0})
	print("river ms ", Time.get_ticks_msec() - t0)
	var la: PackedFloat32Array = r["lines"]
	var nl := 0
	var k := 0
	while k < la.size():
		nl += 1
		k += 1 + int(la[k]) * 5
	print("river lines ", nl, " floats ", la.size())
	_shade(r["heights"], n, cell).save_png(out + "/2_river.png")
	_shade(r["heights"], n, cell, la).save_png(out + "/3_lines.png")
	quit()
