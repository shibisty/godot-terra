extends SceneTree
## Карты объёма коры (V0): godot --headless --path . -s test/volume_maps_shot.gd -- <preset> <res> <out_dir>
func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var pid := a[0] if a.size() > 0 else "juniper_old"
	var res := int(a[1]) if a.size() > 1 else 256
	var od := a[2] if a.size() > 2 else "/tmp/claude-0/shots"
	var p := TerraVolume.preset(pid)
	p["res"] = res
	var t0 := Time.get_ticks_msec()
	var m := TerraVolume.bake(p, false)
	print("bake ", Time.get_ticks_msec() - t0, " ms ", m["info"])
	var im: Dictionary = m["images"]
	var w: int = m["info"]["w"]
	var h: int = m["info"]["h"]
	# сводка: цвет × AO × тень от бокового солнца по горизонту (направление 0, sin 0.35)
	var comp := Image.create(w * 3, h, false, Image.FORMAT_RGB8)
	var hmin := 1e9
	var hmax := -1e9
	for j in h:
		for i in w:
			var hv: float = im["height"].get_pixel(i, j).r
			hmin = minf(hmin, hv)
			hmax = maxf(hmax, hv)
	for j in h:
		for i in w:
			var alb: Color = im["albedo"].get_pixel(i, j)
			var orm: Color = im["orm"].get_pixel(i, j)
			var hz: Color = im["horizon0"].get_pixel(i, j)
			var n: Color = im["normal"].get_pixel(i, j)
			var nv := Vector3(n.r * 2 - 1, n.g * 2 - 1, n.b * 2 - 1)
			var L := Vector3(0.94, 0.0, 0.35).normalized()
			var lit := maxf(0.0, nv.dot(L)) * (1.0 if hz.r < 0.35 else 0.0)
			var c := alb * (0.25 * orm.r + 0.9 * lit)
			comp.set_pixel(i, j, Color(c.r, c.g, c.b))
			var hh: float = (im["height"].get_pixel(i, j).r - hmin) / maxf(1e-6, hmax - hmin)
			comp.set_pixel(w + i, j, Color(hh, hh, hh))
			comp.set_pixel(2 * w + i, j, Color(orm.r, orm.r, orm.r))
	comp.save_png(od.path_join("volume_%s.png" % pid))
	print("saved")
	quit()
