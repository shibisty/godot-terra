extends SceneTree
## TS6a: карта зон и поверхностей по правилам (без рендера) → PNG: слева — зона (цвет, темнее — переход), справа —
## поверхность правил (средние цвета библиотеки) с отмывкой рельефа.
## godot --headless --path . -s test/export_zones.gd -- <файл.png> [уровень] [tx0] [tz0] [тайлов]

func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var out := a[0] if a.size() > 0 else "user://zones.png"
	var lv := int(a[1]) if a.size() > 1 else 1
	var tx0 := int(a[2]) if a.size() > 2 else -1
	var tz0 := int(a[3]) if a.size() > 3 else -1
	var cnt := int(a[4]) if a.size() > 4 else 3
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 12, "generator": {"seed": 7}})
	var f := TerraFields.new(w)
	var z := TerraZones.new(w, f)
	var s := TerraZoneSet.default_set()
	s.level = lv
	s.extra_levels = 0
	z.set_rules(s, 0.0)
	f.set_params({"water_level": 0.0})
	var lib := TerraSurfaceLibrary.default_library()
	lib.texture_size = 64
	lib.build()
	var m := 256
	var img := Image.create_empty(cnt * m * 2, cnt * m, false, Image.FORMAT_RGB8)
	var cols := s.colors()
	var t0 := Time.get_ticks_msec()
	for tz in cnt:
		for tx in cnt:
			var e = z.compute_now(lv, tx0 + tx, tz0 + tz)
			var ctl: PackedInt32Array = e[0]
			var inf: PackedInt32Array = e[1]
			var hs := w.get_tile(lv, tx0 + tx, tz0 + tz).heights
			for j in m:
				for i in m:
					var k := j * 257 + i
					var iv := inf[k]
					var z1 := iv & 255
					var w1 := ((iv >> 16) & 255) / 255.0
					var zc: Color = cols[z1] if z1 < cols.size() else Color.BLACK
					img.set_pixel(tx * m + i, tz * m + j, zc * (0.45 + 0.55 * w1))
					var wt := TerraControl.weights(ctl[k])
					var sc := Color.BLACK
					for id in wt:
						var mc: Color = lib.mean_colors[id] if id < lib.mean_colors.size() else Color.MAGENTA
						sc += mc * wt[id]
					# отмывка
					var hx := hs[k + 1] - hs[k]
					var hz := hs[k + 257] - hs[k]
					var sh := clampf(0.75 + (hz - hx) * 0.15 / w.spacing_at(lv), 0.35, 1.25)
					sc = sc * sh
					sc.a = 1.0
					img.set_pixel(cnt * m + tx * m + i, tz * m + j, sc)
	img.save_png(out)
	print("zones map: %s (%d ms); zones %s" % [out, Time.get_ticks_msec() - t0, s.names()])
	f.stop()
	quit()
