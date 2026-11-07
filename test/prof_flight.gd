extends SceneTree
# Профиль полёта: какие части update стримера дают пики (вне тестов).
func _init() -> void:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 12, "generator": {"seed": 7}})
	var s := TerraStreamer.new()
	s.radius = 2
	s.world = w
	var x := 0.0
	var mx := {"recalc": 0, "submit": 0, "apply": 0, "unload": 0, "total": 0}
	var hist := {"recalc": [], "submit": [], "apply": [], "unload": [], "noop": []}
	for i in 1500:
		var f0 := Time.get_ticks_usec()
		x += 67.0
		var a := Time.get_ticks_usec()
		s.world_x = x; s.world_z = -x * 0.3
		s._recalc(x, -x * 0.3)
		var b := Time.get_ticks_usec()
		s._submit()
		var c := Time.get_ticks_usec()
		s._apply(c)
		var d := Time.get_ticks_usec()
		s._unload(d)
		var e := Time.get_ticks_usec()
		var acc := 0
		for q in 300:
			acc += q
		hist["noop"].append(Time.get_ticks_usec() - e)
		hist["recalc"].append(b - a); hist["submit"].append(c - b); hist["apply"].append(d - c); hist["unload"].append(e - d)
		var spent := Time.get_ticks_usec() - f0
		if spent < 16667:
			OS.delay_usec(16667 - spent)
	for k in hist:
		var arr: Array = hist[k]
		arr.sort()
		print("%s p50 %d p99 %d max %d us" % [k, arr[arr.size() / 2], arr[int(arr.size() * 0.99)], arr[-1]])
	s.stop_threads()
	s.free()
	quit()
