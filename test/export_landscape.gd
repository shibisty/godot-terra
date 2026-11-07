extends SceneTree
## TS6b: ландшафт-пресет на мире без рендера → PNG: зоны (цвет зоны, темнее — переход) | поверхности с отмывкой.
## godot --headless --path . -s test/export_landscape.gd -- <файл.png> <ландшафт> [мир: island:<зерно> | synth:<зерно>]
##   [уровень] [tx0] [tz0] [тайлов] [вода]

func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var out := a[0] if a.size() > 0 else "user://landscape.png"
	var lid := a[1] if a.size() > 1 else "temperate"
	var wspec := a[2] if a.size() > 2 else "island:42"
	var lv := int(a[3]) if a.size() > 3 else 3
	var tx0 := int(a[4]) if a.size() > 4 else -3
	var tz0 := int(a[5]) if a.size() > 5 else -3
	var cnt := int(a[6]) if a.size() > 6 else 6
	var gen := {"type": "island_t1", "seed": int(wspec.split(":")[1]), "detail_amp": 0.5} if wspec.begins_with("island") \
		else {"seed": int(wspec.split(":")[1]), "mountain_amp": 1400.0}
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 12, "generator": gen})
	var pr := TerraPresets.shared()
	var r := pr.build(lid)
	if r.is_empty():
		print("no landscape " + lid)
		quit()
		return
	var zs: TerraZoneSet = r["zone_set"]
	zs.level = lv
	zs.extra_levels = 0
	var lib: TerraSurfaceLibrary = r["library"]
	lib.texture_size = 64
	lib.build()
	var water := float(a[7]) if a.size() > 7 else (float(r["water_level"]) if r["water_level"] != null else -100000.0)
	var fl := TerraFields.new(w)
	var fp := {"water_level": water if water > -10000.0 else -100000.0}
	for k in (r["climate"] as Dictionary):
		fp[k] = float(r["climate"][k])
	fl.set_params(fp)
	var z := TerraZones.new(w, fl)
	z.set_rules(zs, water)
	var m := w.n - 1
	var S := cnt * m
	var img := Image.create_empty(S * 2, S, false, Image.FORMAT_RGB8)
	var cols := zs.colors()
	var t0 := Time.get_ticks_msec()
	var sp := w.spacing_at(lv)
	for tz in cnt:
		for tx in cnt:
			var e = z.compute_now(lv, tx0 + tx, tz0 + tz)
			var ctl: PackedInt32Array = e[0]
			var inf: PackedInt32Array = e[1]
			var hs := w.get_tile(lv, tx0 + tx, tz0 + tz).heights
			for j in m:
				for i in m:
					var k := j * w.n + i
					var iv := inf[k]
					var z1 := iv & 255
					var w1 := ((iv >> 16) & 255) / 255.0
					var zc: Color = cols[z1] if z1 < cols.size() else Color.BLACK
					var gx := (hs[k + 1] - hs[k]) / sp
					var gz := (hs[k + w.n] - hs[k]) / sp
					var sh := clampf(0.8 + (gz - gx) * 0.6, 0.3, 1.3)
					img.set_pixel(tx * m + i, tz * m + j, zc * (0.45 + 0.55 * w1) * clampf(sh, 0.7, 1.1))
					var wt := TerraControl.weights(ctl[k])
					var sc := Color.BLACK
					for id in wt:
						sc += (lib.mean_colors[id] if id < lib.mean_colors.size() else Color.MAGENTA) * wt[id]
					sc = sc * sh
					if hs[k] < water:
						sc = sc.lerp(Color(0.18, 0.30, 0.45), 0.6)
					sc.a = 1.0
					img.set_pixel(S + tx * m + i, tz * m + j, sc)
	img.save_png(out)
	print("landscape %s on %s (level %d, %.0f km): %d ms → %s; zones %s" % [lid, wspec, lv, S * sp / 1000.0,
		Time.get_ticks_msec() - t0, out, zs.names()])
	fl.stop()
	quit()
