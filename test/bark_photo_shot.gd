extends SceneTree
## Фото | кора рядами: -s test/bark_photo_shot.gd -- out.png res fit|nofit "photo:preset:k=v,k=v" …
## fit — цвет и свет по фото (форма — как задана).
func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var res := int(a[1])
	var fit := a[2] == "fit"
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://photos/photos.json")))
	var rows: Array[Image] = []
	var hgt := 300
	for i in range(3, a.size()):
		var e: PackedStringArray = a[i].split(":")
		var m: Dictionary = meta[e[0]]
		var p := TerraVolume.preset(e[1])
		if e.size() > 2:
			for kv in e[2].split(",", false):
				var q: PackedStringArray = kv.split("=")
				p[q[0]] = Color.html(q[1]) if q[0].begins_with("c_") else float(q[1])
		var src: Image = Image.load_from_file(ProjectSettings.globalize_path(m["file"]))
		if m.has("crop"):
			var c: Array = m["crop"]
			src = src.get_region(Rect2i(int(c[0] * src.get_width()), int(c[1] * src.get_height()),
				int((c[2] - c[0]) * src.get_width()), int((c[3] - c[1]) * src.get_height())))
		var wm := float(m["width_m"])
		if fit:
			p = TerraVolumeFit.fit_photo(src, wm, p, 0)["params"]
		var ph: Image = src.duplicate()
		ph.convert(Image.FORMAT_RGBA8)
		ph.resize(int(ph.get_width() * hgt / float(ph.get_height())), hgt, Image.INTERPOLATE_LANCZOS)
		var rr := TerraVolumeFit.render(p, res)
		var im: Image = rr["image"]
		var px := int(wm / rr["mpp"])
		var py := int(wm * ph.get_height() / float(ph.get_width()) / rr["mpp"])
		var crop := Image.create(px, py, false, Image.FORMAT_RGBA8)
		for ty in range(0, py, im.get_height()):
			for tx in range(0, px, im.get_width()):
				crop.blit_rect(im, Rect2i(0, 0, mini(im.get_width(), px - tx), mini(im.get_height(), py - ty)), Vector2i(tx, ty))
		crop.resize(ph.get_width(), hgt, Image.INTERPOLATE_LANCZOS)
		var row := Image.create(ph.get_width() * 2 + 6, hgt, false, Image.FORMAT_RGBA8)
		row.fill(Color(0.1, 0.1, 0.1))
		row.blit_rect(ph, Rect2i(0, 0, ph.get_width(), hgt), Vector2i.ZERO)
		row.blit_rect(crop, Rect2i(0, 0, crop.get_width(), hgt), Vector2i(ph.get_width() + 6, 0))
		rows.append(row)
		print(a[i], " ok")
	var W := 0
	for r in rows:
		W += r.get_width() + 12
	var out := Image.create(W, hgt, false, Image.FORMAT_RGBA8)
	out.fill(Color.WHITE)
	var x := 0
	for r in rows:
		out.blit_rect(r, Rect2i(0, 0, r.get_width(), hgt), Vector2i(x, 0))
		x += r.get_width() + 12
	out.save_png(a[0])
	quit()
