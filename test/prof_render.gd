extends SceneTree
# Профиль CPU-части рендера (вне тестов): выбор узлов CDLOD, окна высот GPU, униформы.
func _init() -> void:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 12, "generator": {"seed": 7}})
	var c := TerraCDLOD.new()
	c.max_level = 11
	var t0 := Time.get_ticks_usec()
	var n := 0
	for i in 100:
		n = c.select(40000.0 + i * 3.0, -25000.0, 300.0).size()
	print("select (no frustum): %d nodes, visited %d, %.3f ms" % [n, c.visited, (Time.get_ticks_usec() - t0) / 100000.0])
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.far = 400000.0
	cam.rotation_degrees = Vector3(-10, 200, 0)
	cam.position = Vector3(0, 1350, 0)
	await process_frame
	var fr := cam.get_frustum()
	t0 = Time.get_ticks_usec()
	for i in 100:
		n = c.select(40000.0 + i * 3.0, -25000.0, 300.0, fr, 40000.0, -25000.0).size()
	print("select (frustum): %d nodes, visited %d, %.3f ms" % [n, c.visited, (Time.get_ticks_usec() - t0) / 100000.0])
	t0 = Time.get_ticks_usec()
	var b := PackedFloat32Array()
	for i in 100:
		b = c.select_buffer(40000.0 + i * 3.0, -25000.0, 300.0, fr, 40000.0, -25000.0, -12000.0, 12000.0)
	print("select_buffer (%s): %d nodes, %.3f ms" % [TerraNative.describe(), b.size() / 16, (Time.get_ticks_usec() - t0) / 100000.0])
	var g := TerraGpuHeights.new(w)
	t0 = Time.get_ticks_usec()
	for i in 100:
		g.update(40000.0, -25000.0)
	print("gpu.update (nothing cached): %.3f ms" % ((Time.get_ticks_usec() - t0) / 100000.0))
	t0 = Time.get_ticks_usec()
	for i in 100:
		g.uniforms(40000.0, -25000.0)
	print("uniforms: %.3f ms" % ((Time.get_ticks_usec() - t0) / 100000.0))
	quit()
