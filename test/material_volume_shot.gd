extends SceneTree
## M1a: материал без объёма | с объёмом (вид с камеры и AO): -s test/material_volume_shot.gd -- out.png id "k=v,…" [высоты]
func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var out := a[0]
	var id := a[1]
	var L := {"op": OS.get_environment("OP") if OS.get_environment("OP") != "" else "volume", "id": "vol1"}
	if a.size() > 2:
		for kv in a[2].split(",", false):
			var e: PackedStringArray = kv.split("=")
			L[e[0]] = e[1] if e[1].begins_with("#") else float(e[1])
	var hs: Array = (a[3].split(",") as Array) if a.size() > 3 else ["2", "0.6"]
	var P := 360
	var rec0 := TerraMaterialLab.recipe(id)
	var rec1 := rec0.duplicate(true)
	(rec1["layers"] as Array).append(L)
	var img := Image.create((P + 4) * (hs.size() + 1), (P + 4) * 2, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.1, 0.1, 0.1))
	var row := 0
	for rec in [rec0, rec1]:
		var lab := TerraMaterialLab.new()
		var t0 := Time.get_ticks_msec()
		lab.bake(rec)
		print("%s bake %d ms" % ["vol" if row == 1 else "base", Time.get_ticks_msec() - t0])
		for k in hs.size():
			var im := lab.view(float(hs[k]), P, false)
			img.blit_rect(im, Rect2i(0, 0, P, P), Vector2i(k * (P + 4), row * (P + 4)))
		var ao := lab.view_area(0.4, 1.0, 1.0, P, 4, false)
		img.blit_rect(ao, Rect2i(0, 0, P, P), Vector2i(hs.size() * (P + 4), row * (P + 4)))
		row += 1
	img.save_png(out)
	quit()
