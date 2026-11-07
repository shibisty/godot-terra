extends "res://tests/framework/test_case.gd"
## CG1: цветокоррекция по окружению - смесь профилей (TerraEngine.blend_grading) и веса TerraGrading.


func test_blend_neutral_and_mix() -> void:
	var g := TerraEngine.blend_grading([{}, {}], PackedFloat32Array([1.0, 0.0]))
	assert_near(float(g["temperature"]), 6500.0, 1e-3, "пусто - нейтрально")
	assert_eq(g["power"], Vector3.ONE)
	var m := TerraEngine.blend_grading([{}, {"saturation": 1.2, "shadows": Color(0.8, 1.0, 1.0)}], PackedFloat32Array([1.0, 1.0]))
	assert_near(float(m["saturation"]), 1.1, 1e-5, "пополам")
	assert_near((m["shadows"] as Color).r, 0.9, 1e-5)
	var z := TerraEngine.blend_grading([{"saturation": 2.0}], PackedFloat32Array([0.0]))
	assert_near(float(z["saturation"]), 1.0, 1e-5, "нулевые веса - нейтрально")


func test_weights_without_sources() -> void:
	var gr := TerraGrading.new()
	var cam := Camera3D.new()
	add_child(cam)
	var w := gr.target_weights(cam)
	assert_near(float(w["open"]), 1.0, 1e-6, "нет тумана и воды - открыто")
	assert_near(float(w["forest"]) + float(w["underwater"]), 0.0, 1e-6)
	cam.free()
	gr.free()


func test_no_f3_does_nothing() -> void:
	TerraEngine.override = {"f3": false}
	var env := Environment.new()
	assert_false(TerraEngine.set_color_grading(env, {"saturation": 1.5}), "без F3 - false")
	TerraEngine.override = {}
