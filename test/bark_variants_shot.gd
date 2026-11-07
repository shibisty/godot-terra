extends SceneTree
## Варианты коры рядом: -s test/bark_variants_shot.gd -- out.png preset res "k=v,k=v" "k=v" …
func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var base := TerraVolume.preset(a[1])
	var res := int(a[2])
	var imgs: Array[Image] = []
	for i in range(3, a.size()):
		var p := base.duplicate()
		for kv in a[i].split(",", false):
			var e: PackedStringArray = kv.split("=")
			p[e[0]] = float(e[1])
		var t0 := Time.get_ticks_msec()
		var r := TerraVolumeFit.render(p, res)
		print(a[i], " ", Time.get_ticks_msec() - t0, " ms")
		imgs.append(r["image"])
	var w := imgs[0].get_width()
	var h := imgs[0].get_height()
	var out := Image.create(w * imgs.size() + 4 * (imgs.size() - 1), h, false, Image.FORMAT_RGBA8)
	out.fill(Color.WHITE)
	for i in imgs.size():
		out.blit_rect(imgs[i], Rect2i(0, 0, w, h), Vector2i(i * (w + 4), 0))
	out.save_png(a[0])
	quit()
