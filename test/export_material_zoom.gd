extends SceneTree
## TS6c+: вид «с камеры» (как шейдер рельефа: средний уровень + микро) на разных высотах — PNG в ряд.
## godot --headless --path . -s test/export_material_zoom.gd -- <файл.png> [id] [высоты через запятую]

func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var out := a[0] if a.size() > 0 else "user://zoom.png"
	var id := a[1] if a.size() > 1 else "sand_ripples"
	var hs: Array = (a[2].split(",") as Array) if a.size() > 2 else ["20", "4", "1", "0.3", "0.1"]
	var lab := TerraMaterialLab.new()
	var rec := TerraMaterialLab.recipe(id)
	lab.bake(rec)
	lab.bake_micro(rec)
	print("%s: meso %.0f ms, micro %.0f ms" % [id, lab.bake_ms, lab.micro.bake_ms])
	var P := 320
	var rows := 2
	var img := Image.create((P + 4) * hs.size(), (P + 4) * rows, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.1, 0.1, 0.1))
	for k in hs.size():
		var t0 := Time.get_ticks_msec()
		for r in rows:
			var im := lab.view(float(hs[k]), P, r == 1)
			img.blit_rect(im, Rect2i(0, 0, P, P), Vector2i(k * (P + 4), r * (P + 4)))
		print("h %s m: %d ms" % [hs[k], Time.get_ticks_msec() - t0])
	img.save_png(out)
	quit()
