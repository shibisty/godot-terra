extends SceneTree
## Раздел 22: 2D-вид без редактора — картинки тайлов (relief_image) острова T1, сложенные как в «Terra 2D».
## godot --headless --path . -s test/export_map2d.gd -- <файл.png> [зерно] [м на пиксель] [режим]

const Map := preload("res://addons/terra/editor/terra_map_2d.gd")


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var out := a[0] if a.size() > 0 else "user://map2d.png"
	var seed := int(a[1]) if a.size() > 1 else 42
	var mpp := float(a[2]) if a.size() > 2 else 8.0
	var mode := int(a[3]) if a.size() > 3 else 0
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 10, "generator": {"type": "island_t1", "seed": seed,
		"detail_amp": 0.5}})
	var m = Map.new()
	m._world = w
	m.mode = mode
	var b: Rect2 = m.world_bounds()
	m.mpp = mpp
	m.view_center = b.get_center()
	m.hmin = 0.0
	m.hmax = 1400.0
	var lv: int = m.level_for(mpp)
	var ts := w.tile_size(lv)
	var W := int(b.size.x / mpp)
	var img := Image.create(W, W, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.11, 0.12, 0.14))
	var t0 := Time.get_ticks_msec()
	var cnt := 0
	for tz in range(floori(b.position.y / ts), floori(b.end.y / ts) + 1):
		for tx in range(floori(b.position.x / ts), floori(b.end.x / ts) + 1):
			var ti = Map.build_image(w, {"level": lv, "x": tx, "z": tz, "params": m._params(lv), "layers": {}})
			if ti == null:
				continue
			cnt += 1
			var px := int(ts / mpp)
			(ti as Image).resize(px + 1, px + 1, Image.INTERPOLATE_BILINEAR)
			img.blend_rect(ti, Rect2i(0, 0, px + 1, px + 1), Vector2i(int((tx * ts - b.position.x) / mpp), int((tz * ts - b.position.y) / mpp)))
	print("level %d, tiles %d, %d ms" % [lv, cnt, Time.get_ticks_msec() - t0])
	img.save_png(out)
	m.free()
	quit()
