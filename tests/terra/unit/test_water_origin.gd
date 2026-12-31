extends "res://tests/terra/framework/test_case.gd"
## WT9: плавающее начало Terra (TerraOrigin) под морем - волны, кольца и карта пены привязаны к миру: после сдвига
## начала на d точка сцены p - d видит ту же воду, что p до сдвига.

var Ocean: TerraOcean
var Origin: TerraOrigin


func before_each() -> void:
	Origin = TerraOrigin.new()
	add_child(Origin)
	Ocean = TerraOcean.new()
	add_child(Ocean)
	Ocean.reset()
	Ocean.beaufort = 6.0
	Ocean.snap_waves()
	Ocean.check_origin()


func after_each() -> void:
	Ocean.free()
	Origin.free()


func _h(x: float, z: float) -> float:
	Ocean.sample(x, z)
	return Ocean.out_height


func test_world_offset_follows_origin() -> void:
	assert_eq(Ocean.world_offset(), Vector2.ZERO)
	Origin.shift_by(Vector3(1024.0, 0.0, -2048.0))
	assert_eq(Ocean.world_offset(), Vector2(1024.0, -2048.0))


func test_gerstner_continuous_across_shift() -> void:
	var pts := [Vector2(10.0, 20.0), Vector2(-333.0, 517.0), Vector2(1500.0, -40.0)]
	var before := []
	for p in pts:
		before.append(_h(p.x, p.y))
	var d := Vector2(1024.0, 3072.0)
	Origin.shift_by(Vector3(d.x, 0.0, d.y))
	Ocean.check_origin()
	for i in pts.size():
		var p: Vector2 = pts[i] - d
		assert_near(_h(p.x, p.y), float(before[i]), 1e-3, "point %d" % i)
	# GDScript-путь (без ядра) - то же
	Ocean.use_core = false
	for i in pts.size():
		var p: Vector2 = pts[i] - d
		assert_near(_h(p.x, p.y), float(before[i]), 1e-3, "gdscript point %d" % i)


func test_rings_and_storm_follow_shift() -> void:
	Ocean.ring_event(Vector3(50.0, 0.0, 60.0), 5e8)
	assert_eq(Ocean.ring_events.size(), 1)
	var a0: Vector4 = Ocean.ring_events[0][0]
	var sc := Ocean.storm_center
	var got := [Vector2.ZERO]
	var cb := func(dd: Vector2): got[0] = dd
	Ocean.origin_shifted.connect(cb)
	Origin.shift_by(Vector3(-1024.0, 0.0, 1024.0))
	Ocean.check_origin()
	var a1: Vector4 = Ocean.ring_events[0][0]
	assert_near(a1.x, a0.x + 1024.0, 1e-3)
	assert_near(a1.y, a0.y - 1024.0, 1e-3)
	assert_eq(Ocean.storm_center, sc - Vector2(-1024.0, 1024.0))
	assert_eq(got[0], Vector2(-1024.0, 1024.0), "signal carries the shift")
	Ocean.origin_shifted.disconnect(cb)


func test_fft_domain_offset_folds_per_cascade() -> void:
	for c in OceanFFT.CASCADES:
		var L: float = OceanFFT.TILE[c]
		var o := OceanFFT.domain_offset(Vector2(123456.0, -98765.0), c)
		assert_true(o.x >= 0.0 and o.x < L and o.y >= 0.0 and o.y < L, "cascade %d in tile" % c)
	# кратное плитке смещение - ноль (для не повёрнутых каскадов)
	assert_near(OceanFFT.domain_offset(Vector2(631.0 * 7.0, 0.0), 0).x, 0.0, 1e-6)
	# каскад 1 повёрнут (fft_dom): смещение по x уходит в обе оси плитки
	var o1 := OceanFFT.domain_offset(Vector2(10.0, 0.0), 1)
	assert_near(o1.x, 8.0, 1e-6)
	assert_near(o1.y, 6.0, 1e-6)


func test_fft_foam_texel_shift() -> void:
	var s := OceanFFT.foam_texel_shift(Vector2.ZERO, Vector2(OceanFFT.TILE[0] * 0.25, 0.0), 0)
	assert_eq(s, Vector2i(OceanFFT.N / 4, 0))
	assert_eq(OceanFFT.foam_texel_shift(Vector2(5.0, 5.0), Vector2(5.0, 5.0), 2), Vector2i.ZERO)


func test_foam_map_shift_keeps_world_cells() -> void:
	var fm := FoamMap.new()
	fm.n = 512
	fm.base_texel = 0.5
	var d := Vector2(1024.0, -1024.0)
	fm.shift_origin(d)
	var ofs := fm.shader_offsets()
	for l in FoamModel.LEVELS:
		var tx := FoamModel.texel(l, 0.5)
		var size := tx * 512.0
		# точка мира w: до сдвига - сцена w, после - w - d; адрес (p + ofs) / size по модулю 1 - тот же
		var w := Vector2(37.3, -812.9)
		var a0 := Vector2(fposmod(w.x / size, 1.0), fposmod(w.y / size, 1.0))
		var p := w - d
		var a1 := Vector2(fposmod((p.x + ofs[l].x) / size, 1.0), fposmod((p.y + ofs[l].y) / size, 1.0))
		assert_near(a0.x, a1.x, 1e-6, "level %d x" % l)
		assert_near(a0.y, a1.y, 1e-6, "level %d z" % l)
	fm.free()
