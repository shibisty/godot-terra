extends "res://tests/terra/framework/test_case.gd"
## V3: ядро объёма (terracore voxel_build из ветки old + voxel_columns): яма с поверхности — верх ниже, воздуха под
## верхом нет; тоннель под землёй — верх прежний, воздух под верхом; нависание у обрыва.

const NX := 32
const NY := 24
const CELL := 0.5


func before_each() -> void:
	if not ClassDB.class_exists(&"TerraCore"):
		skip("terracore not loaded")


func _build(ops: Array, hfun: Callable) -> Dictionary:
	var core = ClassDB.instantiate(&"TerraCore")
	var hs := PackedFloat32Array()
	for k in NX + 1:
		for i in NX + 1:
			hs.append(hfun.call(i * CELL, k * CELL))
	var r: Dictionary = core.voxel_build({"nx": NX, "ny": NY, "nz": NX, "cell": CELL, "origin": Vector3.ZERO,
		"heights": hs, "ops": ops, "return_density": true})
	var c: Dictionary = core.voxel_columns(r["density"], Vector3i(NX, NY, NX), CELL, 0.0)
	return {"build": r, "col": c}


func _col(c: Dictionary, i: int, k: int) -> Array:
	var id := k * (NX + 1) + i
	return [c["top"][id], c["gap"][id], c["ceil"][id]]


func test_pit_lowers_top() -> void:
	if _res["skip"] != "":
		return
	var r := _build([{"op": 0, "shape": 0, "a": Vector3(8, 6, 8), "r": 3.0, "smooth": 0.0}], func(_x, _z): return 6.0)
	var mid := _col(r["col"], 16, 16)
	var far := _col(r["col"], 2, 2)
	assert_near(far[0], 6.0, 0.05, "untouched column keeps its height")
	assert_near(mid[0], 3.0, 0.1, "pit bottom = centre − r")
	assert_eq(mid[1], 0, "no air under the pit floor")
	assert_gt(r["build"]["idx"].size(), 0, "mesh built")


func test_tunnel_keeps_top_marks_gap() -> void:
	if _res["skip"] != "":
		return
	var r := _build([{"op": 0, "shape": 1, "a": Vector3(0, 4, 8), "b": Vector3(16, 4, 8), "r": 1.5, "smooth": 0.0}],
		func(_x, _z): return 9.0)
	var mid := _col(r["col"], 16, 16)
	assert_near(mid[0], 9.0, 0.05, "top above the tunnel unchanged")
	assert_eq(mid[1], 1, "air under the top")
	assert_near(mid[2], 5.5, 0.1, "tunnel ceiling = axis + r")
	assert_eq(_col(r["col"], 16, 2)[1], 0, "beside the tunnel no air")


func test_overhang_at_cliff() -> void:
	if _res["skip"] != "":
		return
	# обрыв: x < 8 — 10 м, дальше 2 м; ниша в стене на высоте 4 м, вглубь на 3 м
	var r := _build([{"op": 0, "shape": 2, "a": Vector3(7.0, 4.0, 8), "b": Vector3(3.0, 1.5, 3.0), "r": 0.2, "smooth": 0.0}],
		func(x, _z): return 10.0 if x < 8.0 else 2.0)
	var under := _col(r["col"], 10, 16)   # x = 5 — над нишей твёрдый верх 10 м
	assert_near(under[0], 10.0, 0.05, "cliff top kept over the niche")
	assert_eq(under[1], 1, "niche = air under the top (overhang)")
