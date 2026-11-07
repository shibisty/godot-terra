extends SceneTree
# Профиль частей TerraStreamer.update (вне тестов): godot --headless --path . -s test/prof_streamer.gd
func _init() -> void:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 12, "generator": {"seed": 7}})
	var s := TerraStreamer.new()
	s.radius = 2
	s.world = w
	var x := 0.0
	var t_recalc := 0
	var t_submit := 0
	for i in 200:
		x += 67.0
		var t0 := Time.get_ticks_usec()
		s._recalc(x, -x * 0.3)
		var t1 := Time.get_ticks_usec()
		s._submit()
		var t2 := Time.get_ticks_usec()
		t_recalc += t1 - t0
		t_submit += t2 - t1
	print("recalc %.2f ms, submit %.2f ms per call" % [t_recalc / 200000.0, t_submit / 200000.0])
	s.stop_threads()
	s.free()
	quit()
