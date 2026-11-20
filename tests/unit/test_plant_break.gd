extends "res://tests/framework/test_case.gd"
## 13.11: излом растения (TerraPlantBreak): треугольники делятся без потерь, ствол — по высоте излома (ветви выше —
## в куске), ветвь — только своя и дальше места излома.

const Break := preload("res://addons/terra/core/terra_plant_break.gd")


func _tris(surfs: Array) -> int:
	var n := 0
	for s in surfs:
		var ix = (s["arr"] as Array)[Mesh.ARRAY_INDEX]
		if ix != null:
			n += (ix as PackedInt32Array).size() / 3
	return n


func _tree() -> Array:
	var r := TerraPlantLab.make("birch", 0.6, 1.0, 5, 2, {"death": 0, "mutation": 0, "no_near_needles": true})
	return Break.surfaces_of(r["mesh"])


func test_trunk_split() -> void:
	var s := _tree()
	var pl := Break.plan(s, Vector3(0.0, 1.5, 0.0))
	assert_eq(str(pl["mode"]), "trunk")
	var parts := Break.split(s, pl)
	assert_eq(_tris(parts[0]) + _tris(parts[1]), _tris(s), "треугольники не теряются")
	assert_true(_tris(parts[1]) > _tris(parts[0]), "крона — в куске")
	var c: Dictionary = Break.centre(parts[1])
	assert_true((c["aabb"] as AABB).position.y > 0.8, "кусок — выше излома: низ %.2f" % (c["aabb"] as AABB).position.y)
	var c0: Dictionary = Break.centre(parts[0])
	var ab0: AABB = c0["aabb"]
	assert_true(ab0.position.y + ab0.size.y < 4.0, "остаток — пень")
	var m := Break.build(parts[1])
	assert_true(m.get_surface_count() >= 2, "кора и листва куска")


func test_limb_split() -> void:
	var s := _tree()
	# ветвь: вершина коры главной ветви (CUSTOM0.w > 0) на середине её длины
	var tip := Vector3.ZERO
	for sf in s:
		if not sf["bark"]:
			continue
		var arr: Array = sf["arr"]
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var c0: PackedFloat32Array = arr[Mesh.ARRAY_CUSTOM0]
		for i in v.size():
			if c0[i * 4 + 3] > 1.0 and v[i].y > 4.0:
				tip = v[i]
				break
	assert_true(tip != Vector3.ZERO, "есть главная ветвь")
	var pl := Break.plan(s, tip)
	assert_eq(str(pl["mode"]), "limb")
	var parts := Break.split(s, pl)
	assert_eq(_tris(parts[0]) + _tris(parts[1]), _tris(s))
	assert_true(_tris(parts[1]) > 0 and _tris(parts[1]) < _tris(s) / 3, "ветвь — малая доля: %d из %d" % [_tris(parts[1]), _tris(s)])
