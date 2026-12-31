extends "res://tests/terra/framework/test_case.gd"
## WT10 (Terra): ближние волны и брызги без судна - источники ближней сетки (группа wave_sources), брызги прибоя и
## гребня (TerraSpray), предупреждения волны-убийцы по-русски с целью-камерой, сдвиг плавающего начала у ближней
## сетки, волновых частиц, частиц брызг и листов.

var Ocean: TerraOcean


func before_each() -> void:
	Ocean = TerraOcean.new()
	add_child(Ocean)
	Ocean.reset()


func after_each() -> void:
	Ocean.free()


class _Src extends Node3D:
	func wave_source_record() -> PackedFloat32Array:
		return PackedFloat32Array([10.0, 20.0, 0.0, 1.0, 2.0, 1.0, 0.5, 3.0])


func test_near_grid_gathers_wave_sources() -> void:
	var nw := NearWater.new()
	nw.ocean = Ocean
	add_child(nw)
	var src := _Src.new()
	src.add_to_group(&"wave_sources")
	add_child(src)
	var out := nw.gather_sources(Rect2(-100.0, -100.0, 200.0, 200.0))
	assert_eq(out.size(), 8, "one source in the area")
	assert_near(out[0], 10.0, 1e-6)
	assert_gt(out[6], 0.0, "a moving body digs a trough")
	assert_eq(nw.gather_sources(Rect2(500.0, 500.0, 50.0, 50.0)).size(), 0, "outside the grid - none")
	src.free()
	nw.free()


func test_spray_plans() -> void:
	assert_true(TerraSpray.crest_spray_plan(2000.0, 20.0).is_empty(), "too far")
	assert_true(TerraSpray.surf_spray_plan(400.0, 2.0).is_empty(), "surf far from the camera - no spray")
	assert_true(TerraSpray.surf_spray_plan(50.0, 0.1).is_empty(), "tiny breaker - no spray")
	var a := TerraSpray.surf_spray_plan(50.0, 1.0)
	var b := TerraSpray.surf_spray_plan(50.0, 2.5)
	assert_gt(float(b["apex"]), float(a["apex"]), "higher breaker - higher spray")
	assert_gt(int(b["drops"]), int(a["drops"]))
	var c := TerraSpray.surf_spray_plan(220.0, 2.5)
	assert_lt(int(c["drops"]), int(b["drops"]), "thinner far away")


func test_spray_without_gpu_is_quiet() -> void:
	var sp := TerraSpray.new()
	sp.ocean = Ocean
	add_child(sp)
	assert_false(sp.particles_on())
	Ocean.splash(Vector3(0.0, 0.0, 0.0), 2.0, 1e6)
	assert_eq(int(sp.stats["splash"]), 0, "no particles - nothing emitted, no errors")
	sp.free()


func test_rogue_warns_in_russian_towards_target() -> void:
	var cam := Camera3D.new()
	add_child(cam)
	cam.make_current()
	var rw := RogueWave.new()
	rw.ocean = Ocean
	add_child(rw)
	var said: Array[String] = []
	rw.warning.connect(func(t: String): said.append(t))
	rw.spawn(20.0, 90.0, 120.0)
	assert_true(Ocean.rogue_active)
	assert_near(Ocean.rogue_focus.distance_to(Vector2(cam.position.x, cam.position.z)), 0.0, 1e-3, "meets the camera")
	rw._physics_process(0.016)
	assert_gt(said.size(), 0, "watch reports the wave")
	if said.size() > 0:
		assert_true(said[0].begins_with("Волна-убийца"), said[0])
		assert_true(said[0].contains("по траверзу") or said[0].contains("по носу") or said[0].contains("кормы") or said[0].contains("прямо"), said[0])
	rw.free()
	cam.free()


func test_origin_shift_moves_particles_and_history() -> void:
	var org := TerraOrigin.new()
	add_child(org)
	Ocean.check_origin()
	var wp := WaveParticles.new()
	wp.ocean = Ocean
	Ocean.wave_particles = wp
	wp._state[1] = {"acc": 0.0, "hist": [Vector4(100.0, 50.0, 1.0, 5.0)], "beam": 2.0, "foam": 1.0}
	wp.queue_ring(Vector3(30.0, 0.0, 40.0), 1.0, 0.2)
	var r0 := Vector2(wp._ring_q[0], wp._ring_q[1])
	var nw := NearWater.new()
	nw.ocean = Ocean
	Ocean.near = nw
	nw.origin = Vector2(-192.0, -192.0)
	var wpart := WaterParticles.new()
	wpart.ocean = Ocean
	Ocean.particles = wpart
	wpart._queue.append([Vector3(5.0, 1.0, 6.0), Vector3.ZERO, 10, 0, 0.3, 0.4, 0.5, 0])
	var sh := SpraySheets.new()
	sh.ocean = Ocean
	Ocean.sheets = sh
	sh.sheets.append({"c": Vector3(1.0, 0.0, 2.0)})
	org.shift_by(Vector3(1024.0, 0.0, -2048.0))
	Ocean.check_origin()
	var d := Vector2(1024.0, -2048.0)
	var h: Vector4 = (wp._state[1]["hist"] as Array)[0]
	assert_near(h.x, 100.0 - d.x, 1e-4, "wake history")
	assert_near(h.y, 50.0 - d.y, 1e-4)
	assert_near(wp._ring_q[0], r0.x - d.x, 1e-3, "queued ring")
	assert_eq(wp._shift, d, "GPU particles get the shift on the next step")
	assert_near(nw.origin.x, -192.0 - d.x, 1e-4, "near grid window")
	assert_near((wpart._queue[0][0] as Vector3).z, 6.0 - d.y, 1e-4, "queued spray")
	assert_eq(wpart._shift, d)
	assert_near((sh.sheets[0]["c"] as Vector3).x, 1.0 - d.x, 1e-4, "spray sheet")
	Ocean.wave_particles = null
	Ocean.near = null
	Ocean.particles = null
	Ocean.sheets = null
	wp.free()
	nw.free()
	wpart.free()
	sh.free()
	org.free()


func test_wave_emitter_dictionary_follows_origin() -> void:
	var org := TerraOrigin.new()
	add_child(org)
	Ocean.check_origin()
	var id := Ocean.add_wave_emitter({"pos": Vector3(10.0, 0.0, 20.0), "vel": Vector3(5.0, 0.0, 0.0), "length": 8.0,
		"beam": 2.5, "draft": 0.6})
	org.shift_by(Vector3(1024.0, 0.0, 0.0))
	Ocean.check_origin()
	for e in Ocean.wave_emitters():
		if int(e["id"]) == id:
			assert_near((e["pos"] as Vector3).x, 10.0 - 1024.0, 1e-4)
	Ocean.remove_wave_emitter(id)
	org.free()
