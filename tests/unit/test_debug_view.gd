extends "res://tests/framework/test_case.gd"
## TS1: отладочный вид — меши тайлов строятся в потоках, четверть родителя прячется под загруженным ребёнком и
## открывается после его выгрузки; сдвиг начала переносит меши.


func test_quadrants_follow_children() -> void:
	var root := Node3D.new()
	add_child(root)
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 4, "generator": {"seed": 2}})
	var o := TerraOrigin.new()
	root.add_child(o)
	var s := TerraStreamer.new()
	s.enabled = false
	s.world = w
	root.add_child(s)
	var v := TerraDebugView.new()
	v.res = 17
	v.origin = o
	v.streamer = s
	root.add_child(v)
	# вручную: родитель (1, 0, 0) и один ребёнок (0, 1, 0)
	var parent := w.load_tile(1, 0, 0)
	var child := w.load_tile(0, 1, 0)
	w.insert(parent)
	s.tile_loaded.emit(parent)
	await _drain(v)
	var pk := parent.key()
	for q in 4:
		assert_true(v.is_quad_visible(pk, q), "all quads visible without children")
	w.insert(child)
	s.tile_loaded.emit(child)
	await _drain(v)
	assert_eq(v.entry_count(), 2)
	assert_false(v.is_quad_visible(pk, 1), "quad (1,0) hidden under its child")
	assert_true(v.is_quad_visible(pk, 0))
	# сдвиг начала — меши переезжают
	var node: Node3D = v._entries[child.key()]["node"]
	var before := node.position
	o.shift_by(Vector3(1024, 0, 0))
	assert_near(node.position, before - Vector3(1024, 0, 0), 1e-4)
	w.evict(child.key())
	s.tile_unloaded.emit(child.key())
	assert_true(v.is_quad_visible(pk, 1), "quad back after the child unloads")
	root.queue_free()
	await frames(1)


func _drain(v: TerraDebugView) -> void:
	# по времени, а не по кадрам: фоном может идти запекание материалов (потоки заняты)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 30000:
		await frames(1)
		if v._jobs.is_empty() and v._done.is_empty():
			return
