extends "res://tests/terra/framework/test_case.gd"
## TS1: импорт DEM, подготовленного tools/terrain/dem_to_raw.py (tests/data/dem_test.* — синтетический GeoTIFF
## 3" в EPSG:4326 → UTM 36N, шаг 64 м = уровень 6 мира со spacing 1 м): геопривязка, отсчёты на месте,
## пустоты (nodata) — NaN, пирамида выше уровня DEM, проверка несовпадения шага.


func test_import_dem() -> void:
	var dir := tmp_path("world_dem")
	var w := TerraWorld.create(dir, {"spacing": 1.0, "levels": 12})
	var res := TerraIO.import_dem(w, "res://tests/terra/data/dem_test.json")
	if not assert_false(res.has("error"), str(res)):
		return
	assert_eq(res["level"], 6)
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://tests/terra/data/dem_test.json"))
	var geo: Dictionary = w.meta["geo"]
	assert_eq(geo["crs"], "EPSG:32636")
	assert_eq(res["gx0"], 0, "first DEM defines the world zero")
	# отсчёт (i, j) файла = точка мира (64 i, 64 j)
	var raw := FileAccess.get_file_as_bytes("res://tests/terra/data/dem_test.r32").to_float32_array()
	var W: int = d["width"]
	for ij in [Vector2i(100, 50), Vector2i(372, 350), Vector2i(7, 200)]:
		var want := raw[ij.y * W + ij.x]
		assert_near(w.height_at(ij.x * 64.0, ij.y * 64.0, 6, 6, true), want, 0.002, "sample %s" % ij)
	# nodata в углу — пусто
	assert_true(is_nan(w.height_at(64.0, 64.0, 6, 6, true)), "nodata corner")
	# высоты в пределах источника
	var h := w.height_at(10000.0, 8000.0, 6, 6, true)
	assert_between(h, 199.0, 801.0)
	# пирамида выше и открытие с диска
	assert_gt(w.build_pyramid(6), 0)
	assert_eq(w.save(), OK)
	var w2 := TerraWorld.open(dir)
	assert_eq(w2.meta["geo"]["crs"], "EPSG:32636")
	assert_near(w2.height_at(100 * 64.0, 50 * 64.0, 6, 11, true), raw[50 * W + 100], 0.002)
	assert_false(is_nan(w2.height_at(10000.0, 8000.0, 8, 8, true)), "level 8 built")


func test_dem_spacing_mismatch() -> void:
	var w := TerraWorld.create_memory({"spacing": 3.0, "levels": 12})
	var res := TerraIO.import_dem(w, "res://tests/terra/data/dem_test.json")
	assert_true(res.has("error"))
	assert_has(str(res.get("error", "")), "--world-spacing")
