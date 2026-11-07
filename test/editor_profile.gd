extends RefCounted
## Замер ЦП редактора (TERRA_PROFILE=1 godot --editor --path .): сцена ux_scene + лес, камера стоит / летит;
## цена подсистем — разница среднего времени кадра при выключенной подсистеме. Отчёт — в вывод.

var p
var t: TerraTerrain
var cam: Camera3D


func frames(n: int) -> void:
	for i in n:
		await Engine.get_main_loop().process_frame


func measure(n: int, move := false) -> Dictionary:
	var ts := []
	var rs := []
	var ss := []
	var c0 := cam.global_position
	for i in n:
		if move:
			cam.global_position = c0 + Vector3(sin(i * 0.05) * 40.0, 0, cos(i * 0.05) * 40.0)
			cam.look_at(t.to_global(Vector3(0, 0, 0)))
		var t0 := Time.get_ticks_usec()
		await Engine.get_main_loop().process_frame
		ts.append(Time.get_ticks_usec() - t0)
		rs.append(t.renderer.cpu_us if t.renderer else 0)
		ss.append(t.streamer.frame_us if t.streamer else 0)
	cam.global_position = c0
	ts.sort()
	rs.sort()
	ss.sort()
	var mean := 0.0
	for v in ts:
		mean += v
	mean /= ts.size()
	return {"frame_med": ts[n / 2] / 1000.0, "frame_mean": mean / 1000.0, "frame_p95": ts[n * 95 / 100] / 1000.0,
		"renderer_med": rs[n / 2] / 1000.0, "renderer_p95": rs[n * 95 / 100] / 1000.0, "streamer_med": ss[n / 2] / 1000.0}


func _proc_mean(n: int) -> float:
	var s := 0.0
	for i in n:
		await Engine.get_main_loop().process_frame
		s += Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	return s / n


func run(plugin) -> void:
	p = plugin
	print("PROFILE start")
	await frames(10)
	EditorInterface.open_scene_from_path("res://test/ux_scene.tscn")
	await frames(10)
	EditorInterface.set_main_screen_editor("3D")
	var root := EditorInterface.get_edited_scene_root()
	t = root.get_node("Terrain")
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(t)
	var g = null
	for i in 400:
		g = t.raycast_local(Vector3(0, 9000, 0), Vector3.DOWN, 30000.0)
		if g != null:
			break
		await frames(2)
	cam = Camera3D.new()
	cam.far = 30000.0
	root.add_child(cam)
	cam.global_position = t.to_global(g + Vector3(0, 40, 60))
	cam.look_at(t.to_global(g))
	t.renderer.camera = cam
	t.streamer.target = cam
	# лес: зона радиусом 80 м
	var f := TerraForest.new()
	f.name = "Forest"
	t.add_child(f)
	f.owner = root
	await frames(3)
	var z := f.add_zone({})
	if z != null:
		z.paint(0.0, 0.0, 80.0, true)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 60000:
		await frames(5)
		if f.is_idle():
			break
	print("PROFILE forest built in %d ms, plants %d" % [Time.get_ticks_msec() - t0, f.find_children("*", "", true, false).size()])
	await frames(60)
	print("PROFILE static ", await measure(240))
	print("PROFILE moving ", await measure(240, true))
	# прямой замер функций, которые зовутся каждый кадр (по 200 вызовов)
	var fns := {
		"renderer.update_now": func(): t.renderer.update_now(),
		"streamer.update": func(): t.streamer.update(0.016),
		"terrain._process": func(): t._process(0.016),
		"forest._process": func(): f._process(0.016),
		"plugin._process": func(): p._process(0.016),
		"dock.poll_erosion": func(): p._dock.poll_erosion(),
		"dock.show_zone_status": func(): p._dock.show_zone_status(),
		"terrain.area_rules": func(): t.area_rules(),
		"raycast_local (hover)": func(): t.raycast_local(cam.global_position - t.global_position, Vector3(0, -0.5, -1).normalized(), 30000.0),
	}
	for k in fns:
		var c: Callable = fns[k]
		var tt := Time.get_ticks_usec()
		for q in 200:
			c.call()
		print("PROFILE  %s: %.3f ms" % [k, (Time.get_ticks_usec() - tt) / 200000.0])
	# параметры материала, которые ставятся каждый кадр
	var calls := 0
	var src := FileAccess.get_file_as_string("res://addons/terra/runtime/terra_renderer.gd")
	var body := src.substr(src.find("func update_now"), src.find("func _fill") - src.find("func update_now"))
	calls = body.count("set_shader_parameter")
	print("PROFILE set_shader_parameter in update_now: %d" % calls)
	# сколько раз за кадр меняются параметры материала рельефа (каждый — перерисовка вида в редакторе)
	print("PROFILE nodes %d" % t.renderer.node_count)
	print("PROFILE DONE")
	EditorInterface.get_edited_scene_root().get_tree().quit(0)
