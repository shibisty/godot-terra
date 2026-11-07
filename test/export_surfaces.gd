extends SceneTree
## TS6: процедурные текстуры поверхностей → PNG (альбедо, высота, нормаль, шероховатость) + время генерации.
## godot --headless --path . -s test/export_surfaces.gd -- <папка> [размер]

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var dir := args[0] if args.size() > 0 else "user://surfaces"
	var size := int(args[1]) if args.size() > 1 else 512
	DirAccess.make_dir_recursive_absolute(dir)
	var core = ClassDB.instantiate("TerraCore")
	for k in 9:
		var t0 := Time.get_ticks_usec()
		var r: Array = core.surface_texture(k, size, 1)
		var us := Time.get_ticks_usec() - t0
		var a := Image.create_from_data(size, size, false, Image.FORMAT_RGBA8, r[0])
		var nr := Image.create_from_data(size, size, false, Image.FORMAT_RGBA8, r[1])
		# лист 2×2 тайла альбедо (видно швы) | высота | нормаль
		var sheet := Image.create_empty(size * 4, size * 2, false, Image.FORMAT_RGB8)
		var rgb := a.duplicate() as Image
		rgb.convert(Image.FORMAT_RGB8)
		for j in 2:
			for i in 2:
				sheet.blit_rect(rgb, Rect2i(0, 0, size, size), Vector2i(i * size, j * size))
		var h := Image.create_empty(size, size, false, Image.FORMAT_RGB8)
		var nm := Image.create_empty(size, size, false, Image.FORMAT_RGB8)
		for y in size:
			for x in size:
				var c := a.get_pixel(x, y)
				h.set_pixel(x, y, Color(c.a, c.a, c.a))
				var q := nr.get_pixel(x, y)
				nm.set_pixel(x, y, Color(q.r, q.g, 1.0))
		sheet.blit_rect(h, Rect2i(0, 0, size, size), Vector2i(2 * size, 0))
		sheet.blit_rect(nm, Rect2i(0, 0, size, size), Vector2i(3 * size, 0))
		sheet.save_png(dir.path_join("surf_%d.png" % k))
		print("surface %d: %.1f ms" % [k, us / 1000.0])
	quit()
