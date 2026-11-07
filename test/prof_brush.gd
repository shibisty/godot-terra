extends SceneTree
# Профиль отпечатка большой кисти (вне тестов).
func _init():
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 12})
	for z in range(-8, 8):
		for x in range(-8, 8):
			w.mark_dirty(TerraTile.create(0, Vector2i(x, z), 257, 10.0))
	w.build_pyramid(0)
	var b := TerraBrush.new(w)
	b.radius = 2000.0
	b.strength = 10.0
	for op in [TerraBrush.Op.RAISE, TerraBrush.Op.SMOOTH]:
		b.op = op
		b.begin_stroke(0, 0)
		b.dab(0.0, 0.0, 0.1)
		var t1 := b.last_dab_us
		b.dab(10.0, 0.0, 0.1)
		print("op %d: first %.0f ms, second %.0f ms" % [op, t1 / 1000.0, b.last_dab_us / 1000.0])
		b.end_stroke()
	# только C++
	var arrays := []
	var coords := PackedInt64Array()
	for z in range(-8, 8):
		for x in range(-8, 8):
			arrays.append(w.cached(0, x, z).heights)
			coords.append(x)
			coords.append(z)
	for op in [0, 1]:
		var a := PackedFloat64Array([op, 0, 0, 2000, 10, 0.5, 1, 0.1, 0, 0.02, 1, 0, 0, 0, 0])
		var t0 := Time.get_ticks_usec()
		var r := TerraNative.brush_apply(arrays, coords, 257, a, PackedFloat32Array())
		print("C++ brush_apply op %d: %.0f ms" % [op, (Time.get_ticks_usec() - t0) / 1000.0])
	var t2 := Time.get_ticks_usec()
	var cs := []
	for z in range(-8, 8):
		for x in range(-8, 8):
			cs.append(Vector2i(x, z))
	w.update_parents(0, cs)
	print("update_parents 256: %.0f ms" % ((Time.get_ticks_usec() - t2) / 1000.0))
	quit()
