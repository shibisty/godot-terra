extends "res://tests/framework/test_case.gd"
## LF: местный туман (TerraLocalFog) - карта поля: низина ниже сглаженного рельефа, высота объёма, цвет земли.


func test_field_marks_valley_and_sizes_volume() -> void:
	var lf := TerraLocalFog.new()
	# долина: 30 м ниже окрестных склонов в полосе |x| < 100 м
	lf.height_fn = func(x: float, _z: float) -> float: return 30.0 - 30.0 * exp(-x * x / (2.0 * 60.0 * 60.0))
	lf.valley = 0.02
	lf.valley_h = 30.0
	add_child(lf)
	lf._begin_build(Vector2.ZERO)
	lf._build_step(TerraLocalFog.FIELD_N * TerraLocalFog.FIELD_N)
	assert_true(lf.field_ready, "field built")
	var img: Image = lf._field_tex.get_image()
	var n := TerraLocalFog.FIELD_N
	var mid := img.get_pixel(n / 2, n / 2)
	var side := img.get_pixel(n / 2 + 40, n / 2)
	assert_lt(mid.b, -5.0, "valley floor below smoothed relief")
	assert_gt(side.b, mid.b, "slopes higher than the floor")
	assert_lt(mid.g, -1000.0, "no water")
	assert_gt(lf.size.y, 30.0 + 60.0, "volume covers relief + fog layer")
	assert_true(lf.active(), "active with valley fog")
	lf.valley = 0.0
	assert_false(lf.active(), "nothing to draw")
	lf.queue_free()


func test_ground_albedo() -> void:
	assert_lt(TerraLocalFog.ground_albedo(-3.0, 0.0).v, 0.2, "water dark")
	assert_gt(TerraLocalFog.ground_albedo(1.0, 0.0).r, 0.4, "shore sand")
	assert_gt(TerraLocalFog.ground_albedo(20.0, -1.0e4).g, TerraLocalFog.ground_albedo(20.0, -1.0e4).r, "meadow green")
