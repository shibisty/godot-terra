extends SceneTree
## F3: карточки листьев (жилки по стоку): godot --headless --path . -s test/leaf_card_shot.gd -- <out.png> [px]
## Ряд 1 — цвет, ряд 2 — нормали; виды — дуб, берёза, яблоня, каштан, вишня; VEINS=0 — прежний рисунок.
func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var out := a[0] if a.size() > 0 else "/tmp/claude-0/shots/leaf_cards.png"
	var px := int(a[1]) if a.size() > 1 else 384
	var ids := ["oak", "birch", "apple", "chestnut", "cherry"]
	var img := Image.create(px * ids.size(), px * 2, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.12, 0.14, 0.12))
	var core = TerraNative.core()
	for n in ids.size():
		var fo: Dictionary = TerraPlantLab.spec(ids[n]).get("foliage", {})
		var q := {"cluster": 1, "aspect": float(fo.get("aspect", 0.6)), "tip": float(fo.get("tip", 0.6)),
			"serration": float(fo.get("serration", 0.3)), "lobes": int(fo.get("lobes", 0)),
			"lobe_depth": float(fo.get("lobe_depth", 0.0)), "leaflets": int(fo.get("leaflets", 0)),
			"color": Color(0.35, 0.55, 0.2), "seed": 23}
		if OS.get_environment("VEINS") != "":
			q["veins"] = float(OS.get_environment("VEINS"))
		for k in ["vein_slope", "vein_noise", "vein_detail"]:
			if OS.get_environment(k.to_upper()) != "":
				q[k] = float(OS.get_environment(k.to_upper()))
		var t0 := Time.get_ticks_msec()
		var d: PackedByteArray = core.call("plant_leaf_card_ex", px, px, q)
		print(ids[n], " ", Time.get_ticks_msec() - t0, " ms")
		var ci := Image.create_from_data(px, px, false, Image.FORMAT_RGBA8, d)
		img.blend_rect(ci, Rect2i(0, 0, px, px), Vector2i(n * px, 0))
		var nd: PackedByteArray = core.call("plant_card_normal", d, px, px, {"dome": 7.0, "vein": 4.0, "radius": px / 40.0})
		var ni := Image.create_from_data(px, px, false, Image.FORMAT_RGBA8, nd)
		for y in px:
			for x in px:
				var c := ni.get_pixel(x, y)
				if ci.get_pixel(x, y).a > 0.5:
					# освещение нормали сбоку — видно рельеф жилок
					var nn := Vector3(c.r * 2.0 - 1.0, c.g * 2.0 - 1.0, 0.0)
					nn.z = sqrt(maxf(0.0, 1.0 - nn.x * nn.x - nn.y * nn.y))
					var l := clampf(nn.dot(Vector3(-0.5, 0.5, 0.7).normalized()), 0.0, 1.0)
					img.set_pixel(n * px + x, px + y, Color(l, l, l))
	img.save_png(out)
	quit()
