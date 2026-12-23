extends "res://tests/terra/framework/test_case.gd"
## Раздел 22: 2D-вид сверху — картинка тайла (C++ relief_image: отмывка, вода, горизонтали, зоны / поверхности /
## наносы), координаты и масштаб у курсора, выбор уровня по масштабу, фоновая постройка картинок, правка тайла
## перестраивает картинку, область под курсором и перенос области мышью.

const Map := preload("res://addons/terra/editor/terra_map_2d.gd")
const N := 257


func before_each() -> void:
	var c := TerraNative.core()
	if c == null or not c.has_method("relief_image"):
		skip("terracore 0.7 not loaded")


func _world() -> TerraWorld:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 6})
	for z in range(-1, 2):
		for x in range(-1, 2):
			var t := TerraTile.create(0, Vector2i(x, z), N, 0.0)
			for j in N:
				for i in N:
					var d := Vector2(x * 256 + i - 128, z * 256 + j - 128)
					t.heights[j * N + i] = 60.0 * exp(-d.length_squared() / (60.0 * 60.0)) - 5.0
			w.mark_dirty(t)
	return w


func test_relief_image() -> void:
	if _res["skip"] != "":
		return
	var w := _world()
	var t := w.cached(0, 0, 0)
	var p := {"mode": 0, "spacing": 1.0, "hmin": 0.0, "hmax": 60.0, "water": 0.0, "contour": 10.0}
	var data: PackedByteArray = TerraNative.core().call("relief_image", t.heights, N, p, {})
	assert_eq(data.size(), N * N * 4)
	var img := Image.create_from_data(N, N, false, Image.FORMAT_RGBA8, data)
	var water := img.get_pixel(5, 5)          # −5 м — под водой: синее
	assert_gt(water.b, water.r, "water blue")
	var nw := img.get_pixel(128 - 30, 128 - 30)    # склон к свету (северо-запад)
	var se := img.get_pixel(128 + 30, 128 + 30)
	assert_gt(nw.get_luminance(), se.get_luminance(), "hillshade: NW lit")
	# горизонталь: вдоль луча от вершины есть затемнённые пиксели
	var dark := 0
	for i in range(130, 200):
		var a := img.get_pixel(i, 128).get_luminance()
		var b := img.get_pixel(i + 1, 128).get_luminance()
		if a < b * 0.85:
			dark += 1
	assert_gt(dark, 2, "contours drawn")
	# зоны: цвет зоны
	var info := PackedInt32Array()
	info.resize(N * N)
	info.fill(1)
	p["mode"] = 2
	var dz: PackedByteArray = TerraNative.core().call("relief_image", t.heights, N, p,
		{"info": info, "zone_colors": PackedColorArray([Color.RED, Color(0, 1, 0)])})
	var iz := Image.create_from_data(N, N, false, Image.FORMAT_RGBA8, dz)
	var cz := iz.get_pixel(128, 128)
	assert_gt(cz.g, cz.r * 2.0, "zone 1 → green")
	# поверхности: «авто» в control → rules
	var ctl := PackedInt32Array()
	ctl.resize(N * N)
	ctl.fill(TerraControl.DEFAULT)
	var rules := PackedInt32Array()
	rules.resize(N * N)
	rules.fill(1 | (1 << 6))
	p["mode"] = 3
	var ds: PackedByteArray = TerraNative.core().call("relief_image", t.heights, N, p,
		{"control": ctl, "rules": rules, "surface_colors": PackedColorArray([Color.BLACK, Color(0, 0, 1)])})
	var cs := Image.create_from_data(N, N, false, Image.FORMAT_RGBA8, ds).get_pixel(128, 128)
	assert_gt(cs.b, cs.r * 2.0, "auto → rules surface 1 (blue)")
	# NaN — прозрачно
	var hn := t.heights.duplicate()
	hn[0] = NAN
	var dn: PackedByteArray = TerraNative.core().call("relief_image", hn, N, p, {})
	assert_eq(dn[3], 0, "NaN transparent")


func test_view_math_and_levels() -> void:
	if _res["skip"] != "":
		return
	var m = Map.new()
	add_child(m)
	m.set_world(_world())
	m.view_center = Vector2(100, 50)
	m.mpp = 2.0
	var s := m.canvas_size()
	assert_eq(m.to_world(s * 0.5), Vector2(100, 50))
	var p := Vector2(30, 40)
	assert_true(m.to_screen(m.to_world(p)).is_equal_approx(p), "roundtrip")
	var w0: Vector2 = m.to_world(p)
	m.zoom_at(p, 0.5)
	assert_true((m.to_world(p) as Vector2).is_equal_approx(w0), "zoom keeps point under cursor")
	assert_near(m.mpp, 1.0, 1e-6)
	assert_eq(m.level_for(1.0), 0, "1 m/px → level 0 (256 px tile)")
	assert_eq(m.level_for(0.25), 0)
	assert_eq(m.level_for(1.5), 1, "1.5 m/px → level 1")
	assert_eq(m.level_for(4.0), 2, "4 m/px → level 2")
	assert_eq(m.level_for(1e6), 5, "clamped to top level")
	m.queue_free()


func test_background_build_and_invalidate() -> void:
	if _res["skip"] != "":
		return
	var m = Map.new()
	add_child(m)
	var w := _world()
	m.set_world(w)
	m.view_center = Vector2(128, 128)
	m.mpp = 1.0
	var k := TerraWorld.make_key(0, 0, 0)
	m._want[k] = true
	for i in 200:
		m.poll()
		if m._tex.has(k):
			break
		await frames(1)
	assert_true(m._tex.has(k), "texture built in background")
	var before: int = m.built_tiles
	# правка тайла → картинка в очередь, перестраивается
	var t := w.cached(0, 0, 0)
	t.heights[128 * N + 128] += 30.0
	w.mark_dirty(t)
	assert_true(m._want.has(k), "edited tile queued")
	for i in 200:
		m.poll()
		if m.built_tiles > before:
			break
		await frames(1)
	assert_gt(m.built_tiles, before, "rebuilt")
	# незагруженный тайл (генератор нет, но на диске нет) — картинки нет, без ошибок
	var img = Map.build_image(w, {"level": 0, "x": 9, "z": 9, "params": {}, "layers": {}})
	assert_null(img)
	m.queue_free()


func test_area_pick_and_move() -> void:
	if _res["skip"] != "":
		return
	var root := Node3D.new()
	add_child(root)
	var a := TerraArea.new()
	for p in [Vector2(-10, -10), Vector2(10, -10), Vector2(10, 10), Vector2(-10, 10)]:
		a.add_point(p)
	a.position = Vector3(50, 0, 50)
	root.add_child(a)
	var m = Map.new()
	add_child(m)
	m.set_world(_world())
	m.view_center = Vector2(50, 50)
	m.mpp = 0.5
	var cen: Vector2 = m.canvas_size() * 0.5
	var hit := Geometry2D.is_point_in_polygon(m.to_world(cen), a.world_polygon())
	assert_true(hit, "centre inside area")
	m._begin_drag(a, "move", -1)
	m._drag_p0 = m.to_world(cen)
	var ev := InputEventMouseMotion.new()
	ev.position = cen + Vector2(40, 0)      # +20 м по x
	m._motion(ev)
	assert_near(a.position.x, 70.0, 1e-3, "moved by drag")
	m._begin_drag(a, "scale", 0)
	m._drag_p0 = Vector2(60, 50)
	ev.position = m.to_screen(Vector2(90, 50))   # от центра 70: 10 → 20 м — ×2
	m._motion(ev)
	assert_near(a.transform.basis.x.length(), 2.0, 1e-3, "scaled ×2")
	m.queue_free()
	root.queue_free()
