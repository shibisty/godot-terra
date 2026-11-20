extends "res://tests/framework/test_case.gd"
## IM1: импостеры деревьев (TerraPlantImpostor) — математика видов (полуоктаэдр, базис, поворот копии запекания так
## же, как в terra_plant_impostor.gdshader), ключи времени года, шар, материал и сетка. Само запекание — на GPU
## (test/impostor_shot.gd под xvfb).

const I := preload("res://addons/terra/core/terra_plant_impostor.gd")


func test_hemi_roundtrip_and_corners() -> void:
	for i in I.N:
		for j in I.N:
			var u := Vector2(i, j) / float(I.N - 1)
			var d := I.hemi_dec(u)
			assert_near(d.length(), 1.0, 1e-4)
			assert_true(d.y >= -1e-5, "upper hemisphere %s" % str(d))
			var u2 := I.hemi_enc(d)
			assert_near(u2.distance_to(u), 0.0, 1e-4, "roundtrip %d,%d" % [i, j])
	assert_near(I.hemi_dec(Vector2(0.5, 0.5)).distance_to(Vector3.UP), 0.0, 1e-5, "centre — straight down view")
	# снизу — горизонт (полусфера)
	assert_near(I.hemi_enc(Vector3(0.3, -0.5, 0.2).normalized()).distance_to(I.hemi_enc(Vector3(0.3, 0.0, 0.2).normalized())), 0.0, 1e-5)


func test_frame_rotation_faces_camera() -> void:
	for d in [Vector3(1, 0, 0), Vector3(0, 0, 1), Vector3(0.3, 0.8, -0.2).normalized(), Vector3.UP]:
		var b := I.frame_basis(d)
		var rot := I.frame_rotation(d)
		assert_near((rot * d).distance_to(Vector3(0, 0, 1)), 0.0, 1e-5, "view dir → +z (to the camera)")
		assert_near((rot * (b[0] as Vector3)).distance_to(Vector3.RIGHT), 0.0, 1e-5, "right → x")
		assert_near((rot * (b[1] as Vector3)).distance_to(Vector3.UP), 0.0, 1e-5, "up → y")
		assert_near(absf((b[0] as Vector3).dot(d)), 0.0, 1e-5)


func test_keys() -> void:
	var leaf := ShaderMaterial.new()
	leaf.shader = preload("res://addons/terra/shaders/terra_plant_leaf.gdshader")
	assert_eq(I.keys_for([leaf]), [0.55], "evergreen: one key")
	leaf.set_shader_parameter("evergreen", false)
	var k := I.keys_for([leaf])
	assert_between(k.size(), 4, 8)
	assert_eq(k[0], 0.05, "winter first")
	for i in range(1, k.size()):
		assert_true(float(k[i]) > float(k[i - 1]) + 0.02, "sorted, apart: %s" % str(k))
	var fl := ShaderMaterial.new()
	fl.shader = preload("res://addons/terra/shaders/terra_plant_flower.gdshader")
	fl.set_shader_parameter("bloom", Vector4(0.3, 0.42, 0.46, 0.5))
	assert_has(I.keys_for([leaf, fl]), 0.44, "bloom key")


func test_sphere_material_quad() -> void:
	var m := BoxMesh.new()
	m.size = Vector3(2, 4, 2)
	var s := I.sphere_of(m)
	assert_near(Vector3(s.x, s.y, s.z).length(), 0.0, 1e-4)
	assert_near(s.w, sqrt(1 + 4 + 1) + 0.05, 1e-3, "radius to the farthest vertex")
	var img := Image.create(I.SIZE, I.SIZE, false, Image.FORMAT_RGBA8)
	var built := I.build({"t0": [img, img], "t1": [img, img], "sphere": s, "keys": [0.05, 0.6]}, false)
	assert_false(built.is_empty())
	assert_eq((built["tex0"] as Texture2DArray).get_layers(), 2)
	var mat := I.material(built, [])
	assert_eq(int(mat.get_shader_parameter("imp_nkeys")), 2)
	assert_near((mat.get_shader_parameter("imp_keys0") as Vector4).y, 0.6, 1e-6)
	var q := I.quad_mesh(s)
	assert_eq(q.get_surface_count(), 1)
	assert_true(q.custom_aabb.size.x > 2.0 * s.w, "aabb covers the sphere and wind")


func test_season_window() -> void:
	# 12.11: в видеопамять — два ключа вокруг времени года (по возрастанию, через конец года тоже)
	var keys := [0.05, 0.34, 0.6, 0.81, 0.87]
	assert_eq(I.season_window(keys, 0.5), [1, 2])
	assert_eq(I.season_window(keys, 0.6), [2, 3])
	assert_eq(I.season_window(keys, 0.95), [0, 4], "past the last key - wraps to winter")
	assert_eq(I.season_window(keys, 0.01), [0, 4])
	assert_eq(I.season_window([0.55], 0.2), [0])
	var img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	var baked := {"t0": [img, img, img, img, img], "t1": [img, img, img, img, img], "keys": keys, "sphere": Vector4(0, 1, 0, 1)}
	var b := I.build(baked, false, [0, 4])
	assert_eq(b["keys"], [0.05, 0.87])
	assert_eq((b["tex0"] as Texture2DArray).get_layers(), 2)
