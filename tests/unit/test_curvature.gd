extends "res://tests/framework/test_case.gd"
## Кривизна планеты: опускание по расстоянию (как в шейдере), луч до рельефа с кривизной попадает ближе (горизонт),
## без кривизны — как раньше; узел рельефа отдаёт радиус в рендер.


func test_drop() -> void:
	var R := 6371000.0
	assert_near(TerraRenderer.curvature_drop(0.0, R), 0.0, 1e-9)
	assert_near(TerraRenderer.curvature_drop(10000.0, R), 10000.0 * 10000.0 / (2.0 * R), 0.05, "≈ s²/2R: 7.8 м на 10 км")
	assert_near(TerraRenderer.curvature_drop(10000.0, 0.0), 0.0, 1e-9, "flat")
	assert_near(TerraWorld._drop(5000.0, R), TerraRenderer.curvature_drop(5000.0, R), 1e-6)
	# маленькая планета: горизонт с высоты 2 м — √(2Rh)
	var r := 6371000.0 / 1000.0
	assert_near(TerraRenderer.curvature_drop(sqrt(2.0 * r * 2.0), r), 2.0, 0.01)


func test_raycast_horizon() -> void:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 8})
	for z in range(-1, 2):
		for x in range(0, 40):
			w.insert(TerraTile.create(0, Vector2i(x, z), 257, 0.0))
	# с высоты 2 м: планета R = 6.4 км — горизонт ниже на √(2h/R) ≈ 0.025 рад
	var r := 6371000.0 / 1000.0
	var d1 := Vector3(1.0, -0.05, 0.0).normalized()
	var flat := w.raycast(0.0, 2.0, 10.0, d1, 9000.0)
	assert_near(flat[0], 40.0, 0.5, "flat: 40 m")
	var curved := w.raycast(0.0, 2.0, 10.0, d1, 9000.0, r)
	assert_false(curved.is_empty())
	assert_near(curved[0], 42.9, 0.6, "curved: ground falls away — farther")
	var d2 := Vector3(1.0, -0.02, 0.0).normalized()
	assert_false(w.raycast(0.0, 2.0, 10.0, d2, 9000.0).is_empty(), "flat: hits at 100 m")
	assert_true(w.raycast(0.0, 2.0, 10.0, d2, 9000.0, r).is_empty(), "curved: above the horizon — miss")


func test_terrain_node_radius() -> void:
	var t := TerraTerrain.new()
	assert_near(t.planet_radius(), 6371000.0, 1e-3, "Earth by default")
	t.planet_curvature = 0.0
	assert_eq(t.planet_radius(), 0.0, "flat")
	t.planet_curvature = 100.0
	assert_near(t.planet_radius(), 63710.0, 1e-3)
	t.free()
