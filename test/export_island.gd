extends SceneTree
## TS4: остров T1 (зерно) до / после эрозии и поверхности по правилам — без рендера, PNG:
## отмывка до | отмывка после | наносы (красный) и размыв (синий) | поверхности по правилам.
## godot --headless --path . -s test/export_island.gd -- <файл.png> [зерно] [уровень] [размер м] [итераций]

func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var out := a[0] if a.size() > 0 else "user://island.png"
	var seed := int(a[1]) if a.size() > 1 else 42
	var lv := int(a[2]) if a.size() > 2 else 2
	var size := float(a[3]) if a.size() > 3 else 4096.0
	var iters := int(a[4]) if a.size() > 4 else 400
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 10, "generator": {"type": "island_t1", "seed": seed,
		"detail_amp": 0.5}})
	var f := w.generator.island()
	var c := f.center_world()
	var job := TerraErosionJob.new(w)
	job.level = lv
	job.cx = c.x
	job.cz = c.y
	job.size = size
	job.iterations = iters
	job.params["sea_level"] = 0.0
	var r := job.region()
	var t0 := Time.get_ticks_msec()
	job.run_now()
	var ms := Time.get_ticks_msec() - t0
	var W: int = r[2]
	var before: PackedFloat32Array = job._before
	var after: PackedFloat32Array = job._after
	var d := job.delta()
	var sp := w.spacing_at(lv)
	# поверхности по правилам на уровне эрозии
	var fl := TerraFields.new(w)
	fl.set_params({"water_level": 0.0})
	var z := TerraZones.new(w, fl)
	var s := TerraZoneSet.default_set()
	s.level = lv
	s.extra_levels = 0
	z.set_rules(s, 0.0)
	var lib := TerraSurfaceLibrary.default_library()
	lib.texture_size = 64
	lib.build()
	var m := w.n - 1
	var surf := Image.create_empty(W, W, false, Image.FORMAT_RGB8)
	var tx0 := floori(float(r[0]) / m)
	var tz0 := floori(float(r[1]) / m)
	var tx1 := floori(float(r[0] + W - 1) / m)
	var tz1 := floori(float(r[1] + W - 1) / m)
	for tz in range(tz0, tz1 + 1):
		for tx in range(tx0, tx1 + 1):
			var e = z.compute_now(lv, tx, tz)
			if e == null:
				continue
			var ctl: PackedInt32Array = e[0]
			for j in w.n:
				var ry: int = tz * m + j - r[1]
				if ry < 0 or ry >= W:
					continue
				for i in w.n:
					var rx: int = tx * m + i - r[0]
					if rx < 0 or rx >= W:
						continue
					var wt := TerraControl.weights(ctl[j * w.n + i])
					var col := Color.BLACK
					for id in wt:
						col += (lib.mean_colors[id] if id < lib.mean_colors.size() else Color.MAGENTA) * wt[id]
					surf.set_pixel(rx, ry, col)
	var img := Image.create_empty(W * 4, W, false, Image.FORMAT_RGB8)
	for j in range(1, W - 1):
		for i in range(1, W - 1):
			var k := j * W + i
			var sh0 := _shade(before, W, k, sp)
			var sh1 := _shade(after, W, k, sp)
			var sea0 := before[k] < 0.0
			var sea1 := after[k] < 0.0
			img.set_pixel(i, j, Color(0.25, 0.35, 0.55) * sh0 if sea0 else Color(sh0, sh0, sh0))
			img.set_pixel(W + i, j, Color(0.25, 0.35, 0.55) * sh1 if sea1 else Color(sh1, sh1, sh1))
			var dv := d[k]
			img.set_pixel(2 * W + i, j, Color(clampf(dv / 4.0, 0, 1), clampf(absf(dv) / 20.0, 0, 0.3), clampf(-dv / 4.0, 0, 1)))
			var sc := surf.get_pixel(i, j) * clampf(0.55 + sh1 * 0.6, 0.0, 1.3)
			if sea1:
				sc = sc.lerp(Color(0.2, 0.32, 0.5), 0.55)
			img.set_pixel(3 * W + i, j, sc)
	img.save_png(out)
	print("island %d: erosion %d×%d (level %d, %.0f m/cell, %d iters) in %d ms → %s" % [seed, W, W, lv, sp, iters, ms, out])
	fl.stop()
	quit()


func _shade(h: PackedFloat32Array, W: int, k: int, sp: float) -> float:
	var gx := (h[k + 1] - h[k - 1]) / (2.0 * sp)
	var gz := (h[k + W] - h[k - W]) / (2.0 * sp)
	var n := Vector3(-gx, 1.0, -gz).normalized()
	return clampf(n.dot(Vector3(-0.5, 0.7, -0.5).normalized()) * 1.1, 0.0, 1.0)
