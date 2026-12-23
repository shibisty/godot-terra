extends "res://tests/terra/framework/test_case.gd"
## TS1: генератор синтетического мира — детерминизм, C++ ↔ GDScript, согласованность уровней (децимация),
## разумный рельеф (горы, низины).

const N := 257


func after_each() -> void:
	TerraNative.force_gdscript = false


func test_deterministic_and_levels() -> void:
	var g := TerraGenerator.from_dict({"seed": 12})
	var a := g.heights(-512, 768, N, 1.0)
	var b := g.heights(-512, 768, N, 1.0)
	assert_true(a == b, "same input - same output")
	# уровень 1 (шаг 2 м): отсчёт (i, j) = отсчёт уровня 0 (2i, 2j)
	var c := g.heights(-256, 384, N, 2.0)
	assert_eq(c[10 * N + 20], a[20 * N + 40])
	assert_ne(TerraGenerator.from_dict({"seed": 13}).heights(-512, 768, 3, 1.0), g.heights(-512, 768, 3, 1.0))


func test_native_vs_gdscript() -> void:
	if not TerraNative.has_native():
		skip("terracore not loaded")
		return
	var g := TerraGenerator.from_dict({"seed": 2})
	var a := g.heights(100, -50, 33, 8.0)
	TerraNative.force_gdscript = true
	var b := g.heights(100, -50, 33, 8.0)
	var worst := 0.0
	for i in a.size():
		worst = maxf(worst, absf(a[i] - b[i]))
	print("    native vs GDScript near the origin: max diff %.4f m" % worst)
	assert_lt(worst, 0.05, "same formula")


func test_relief_range() -> void:
	var g := TerraGenerator.from_dict({"seed": 7})
	var h := g.heights(-1000, -1000, 65, 3000.0)    # 190 км × 190 км
	var mm := TerraNative.min_max(h)
	print("    190 km: %.0f .. %.0f m" % [mm.x, mm.y])
	assert_lt(mm.x, 0.0, "lowlands below zero")
	assert_gt(mm.y, 600.0, "mountains")
	assert_lt(mm.y, 5000.0)
