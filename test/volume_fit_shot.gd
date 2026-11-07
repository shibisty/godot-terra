extends SceneTree
## Подбор коры по фото: godot --headless --path . -s test/volume_fit_shot.gd -- <id,id,...> <iters> <out_dir>
func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var ids := (a[0] if a.size() > 0 else "bark_juniper").split(",")
	var iters := int(a[1]) if a.size() > 1 else 30
	var od := a[2] if a.size() > 2 else "/tmp/claude-0/shots"
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://photos/photos.json")))
	var saved := {}
	if FileAccess.file_exists("res://presets/bark/volume_fit.json"):
		saved = JSON.parse_string(FileAccess.get_file_as_string("res://presets/bark/volume_fit.json"))
	for id in ids:
		var m: Dictionary = meta[id]
		var start := TerraVolume.preset(str(m["preset"]) if str(m["preset"]) != "" else "oak")
		var t0 := Time.get_ticks_msec()
		var src: Image = Image.load_from_file(ProjectSettings.globalize_path(m["file"]))
		if m.has("crop"):
			var c: Array = m["crop"]
			src = src.get_region(Rect2i(int(c[0] * src.get_width()), int(c[1] * src.get_height()),
				int((c[2] - c[0]) * src.get_width()), int((c[3] - c[1]) * src.get_height())))
		var r := TerraVolumeFit.fit_photo(src, float(m["width_m"]), start, iters)
		print(id, " score ", r["history"][0], " → ", r["score"], " за ", (Time.get_ticks_msec() - t0) / 1000.0, " с")
		# сравнение: фото | проба (тот же масштаб: высота по фото)
		var ph: Image = src.duplicate()
		ph.convert(Image.FORMAT_RGBA8)
		var hgt := 360
		ph.resize(int(ph.get_width() * hgt / float(ph.get_height())), hgt, Image.INTERPOLATE_LANCZOS)
		var rr := TerraVolumeFit.render(r["params"], int(a[3]) if a.size() > 3 else 256)
		var im: Image = rr["image"]
		# кусок пробы шириной как фото в метрах
		var wm := float(m["width_m"])
		var hm := wm * ph.get_height() / float(ph.get_width())
		# проба повторяется (тайл бесшовный), если фото шире / выше тайла
		var px := int(wm / rr["mpp"])
		var py := int(hm / rr["mpp"])
		var crop := Image.create(px, py, false, Image.FORMAT_RGBA8)
		for ty in range(0, py, im.get_height()):
			for tx in range(0, px, im.get_width()):
				crop.blit_rect(im, Rect2i(0, 0, mini(im.get_width(), px - tx), mini(im.get_height(), py - ty)), Vector2i(tx, ty))
		crop.resize(ph.get_width(), hgt, Image.INTERPOLATE_LANCZOS)
		var sheet := Image.create(ph.get_width() * 2 + 8, hgt, false, Image.FORMAT_RGBA8)
		sheet.fill(Color(0.1, 0.1, 0.1))
		sheet.blit_rect(ph, Rect2i(0, 0, ph.get_width(), hgt), Vector2i.ZERO)
		sheet.blit_rect(crop, Rect2i(0, 0, crop.get_width(), hgt), Vector2i(ph.get_width() + 8, 0))
		sheet.save_png(od.path_join("fit_%s.png" % id))
		var ps: Dictionary = r["params"]
		var js := {}
		for k in ps:
			js[k] = ps[k].to_html(false) if ps[k] is Color else ps[k]
		js["photo"] = id
		js["score"] = r["score"]
		saved[id] = js
	var f := FileAccess.open("res://presets/bark/volume_fit.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(saved, "\t"))
	f.close()
	print("done")
	quit()
