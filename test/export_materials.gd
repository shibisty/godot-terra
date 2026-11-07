extends SceneTree
## TS6c: рецепты материалов без редактора — PNG: по строке на рецепт: 2×2 тайла (4×4 м) освещённо | высота |
## 12×12 тайлов (24 м) освещённо — повтора не видно.
## godot --headless --path . -s test/export_materials.gd -- <файл.png> [id,id,…] [res]

func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var out := a[0] if a.size() > 0 else "user://materials.png"
	var ids: Array = (a[1].split(",") as Array) if a.size() > 1 and a[1] != "" else []
	var res := int(a[2]) if a.size() > 2 else 256
	var P := TerraPresets.shared()
	if ids.is_empty():
		for it in P.material_list():
			ids.append(it[0])
	var rows := []
	for id in ids:
		var lab := TerraMaterialLab.new()
		var rec := TerraMaterialLab.recipe(id)
		var ok := lab.bake(rec, res)
		print("%s: %s, %.0f ms" % [id, "ok" if ok else "FAIL", lab.bake_ms])
		var near := lab.compose(2, 2, maxi(1, res / 192), 0)
		var hgt := lab.compose(2, 2, maxi(1, res / 192), 2)
		var far := lab.compose(12, 12, maxi(1, res * 12 / 384), 0)
		rows.append([near, hgt, far])
	var H := 384
	var img := Image.create(H * 3 + 8, (H + 8) * rows.size(), false, Image.FORMAT_RGBA8)
	img.fill(Color(0.1, 0.1, 0.1))
	for r in rows.size():
		for c in 3:
			var im: Image = rows[r][c]
			im.resize(H, H, Image.INTERPOLATE_BILINEAR)
			img.blit_rect(im, Rect2i(0, 0, H, H), Vector2i(c * (H + 4), r * (H + 8)))
	img.save_png(out)
	quit()
