extends SceneTree
## План пещеры: рельеф (отмывка) + ходы цветом по глубине. xvfb-run … -s test/cave_plan.gd -- out.png [branch|maze|tube]

func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var out := a[0]
	var kind := a[1] if a.size() > 1 else "branch"
	var n := 300
	var cell := 2.0
	var h := plateau(n, cell, kind == "tube")
	var core = TerraNative.core()
	var res: Dictionary
	var dol := PackedFloat32Array()
	if kind == "tube":
		res = core.call("lava_tube", h, n, n, {"cell": cell, "x": 120.0, "z": 300.0, "length": 900.0, "r": 4.0,
			"roof": 4.0, "skylights": 4.0, "sinuosity": 0.4, "seed": 3})
	else:
		var k: Dictionary = core.call("karst_surface", h, n, n, {"cell": cell, "density": 120.0, "r_min": 4.0, "r_max": 22.0,
			"uvala": 0.3, "seed": 2})
		h = k["heights"]
		dol = k["dolines"]
		var inl := PackedFloat32Array()
		for q in range(0, dol.size(), 4):
			if dol[q + 2] > 8.0 and inl.size() < 30:
				inl.append_array([dol[q], dol[q + 1], dol[q + 2] * dol[q + 2] / 100.0])
		res = core.call("cave_network", h, n, n, {"cell": cell, "type": kind, "js": 22.0, "bed": 8.0, "dip": 2.0,
			"dip_dir": 200.0, "roof": 10.0, "depth": 90.0, "inlets": inl, "seed": 4, "chambers": 0.5,
			"levels": 3 if kind == "branch" else 1, "level_drop": 22.0})
	print("segs ", (res["segs"] as PackedFloat32Array).size() / 8, " spheres ", (res["spheres"] as PackedFloat32Array).size() / 5,
		" length ", res["length"], " inlets ", res.get("inlets"), " base ", res.get("base"), " spring ", res.get("spring"))
	var img := Image.create(n, n, false, Image.FORMAT_RGB8)
	for j in n:
		for i in n:
			var k := j * n + i
			var dx := h[mini(k + 1, n * n - 1)] - h[maxi(k - 1, 0)]
			var dz := h[mini(k + n, n * n - 1)] - h[maxi(k - n, 0)]
			var sh := clampf(0.6 - (dx * 0.5 - dz * 0.6) / (2 * cell) * 0.9, 0.1, 1.0)
			img.set_pixel(i, j, Color(0.75, 0.72, 0.62) * sh)
	var segs: PackedFloat32Array = res["segs"]
	var lo := INF
	var hi := -INF
	for q in range(0, segs.size(), 8):
		lo = minf(lo, minf(segs[q + 1], segs[q + 4]))
		hi = maxf(hi, maxf(segs[q + 1], segs[q + 4]))
	for q in range(0, segs.size(), 8):
		var pa := Vector3(segs[q], segs[q + 1], segs[q + 2])
		var pb := Vector3(segs[q + 3], segs[q + 4], segs[q + 5])
		var r := segs[q + 6]
		var kd := int(segs[q + 7])
		var steps := int(pa.distance_to(pb) / cell * 2) + 1
		for s in steps + 1:
			var p := pa.lerp(pb, float(s) / steps)
			var t := (p.y - lo) / maxf(1.0, hi - lo)
			var col := Color(0.1, 0.2, 0.9).lerp(Color(0.95, 0.15, 0.1), t)
			if kd == 2:
				col = Color(0.1, 0.9, 0.2)
			elif kd == 3:
				col = Color(0.0, 0.9, 0.9)
			var rp := maxi(0, int(r / cell) - 0)
			for dj in range(-rp, rp + 1):
				for di in range(-rp, rp + 1):
					var ii := int(p.x / cell) + di
					var jj := int(p.z / cell) + dj
					if ii >= 0 and jj >= 0 and ii < n and jj < n:
						img.set_pixel(ii, jj, col)
	var sp: PackedFloat32Array = res["spheres"]
	for q in range(0, sp.size(), 5):
		var c := Vector2(sp[q], sp[q + 2]) / cell
		var rr := sp[q + 3] / cell
		for dj in range(-int(rr), int(rr) + 1):
			for di in range(-int(rr), int(rr) + 1):
				if di * di + dj * dj <= rr * rr:
					var ii := int(c.x) + di
					var jj := int(c.y) + dj
					if ii >= 0 and jj >= 0 and ii < n and jj < n:
						img.set_pixel(ii, jj, Color(1, 0.85, 0.2) if sp[q + 4] == 0.0 else Color(1, 1, 1))
	img.resize(n * 2, n * 2, Image.INTERPOLATE_NEAREST)
	img.save_png(out)
	quit()


static func plateau(n: int, cell: float, slope: bool) -> PackedFloat32Array:
	var h := PackedFloat32Array()
	h.resize(n * n)
	var g := FastNoiseLite.new()
	g.seed = 5
	g.frequency = 0.004
	for j in n:
		for i in n:
			var x := i * cell
			var z := j * cell
			var v := 300.0 + g.get_noise_2d(x, z) * 25.0
			if slope:
				v = 400.0 - x * 0.12 + g.get_noise_2d(x, z) * 6.0
			else:
				# долина реки с юга — источник у её дна
				v -= 70.0 * exp(-pow((z - 560.0) / 70.0, 2.0)) * smoothstep(0.0, 300.0, x)
			h[j * n + i] = v
	return h
