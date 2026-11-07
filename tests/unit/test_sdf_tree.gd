extends "res://tests/framework/test_case.gd"
## V0.4: сетка из SDF (ствол, ветви, корни одним объёмом): замкнутость, радиус, нормали наружу, стык.


func before_each() -> void:
	var c := TerraNative.core()
	if c == null or not c.has_method("sdf_mesh_lines"):
		skip("terracore 0.19+ not loaded")


func test_capsule_closed_radius_normals() -> void:
	if _res["skip"] != "":
		return
	var line := {"pts": PackedFloat32Array([0, 0, 0, 0.2, 0, 1, 0, 0.2])}
	var r: Dictionary = TerraNative.core().call("sdf_mesh_lines", [line], {"cell": 0.03, "smooth": 0.0})
	var pos: PackedVector3Array = r["pos"]
	var nrm: PackedVector3Array = r["nrm"]
	var idx: PackedInt32Array = r["idx"]
	assert_gt(idx.size(), 300)
	var bad_r := 0
	var bad_n := 0
	for i in pos.size():
		var p := pos[i]
		var c := Vector3(0, clampf(p.y, 0.0, 1.0), 0)
		if absf(p.distance_to(c) - 0.2) > 0.02:
			bad_r += 1
		if nrm[i].dot((p - c).normalized()) < 0.8:
			bad_n += 1
	assert_eq(bad_r, 0, "on the surface")
	assert_lt(bad_n, pos.size() / 50, "normals outward")
	# замкнутость: каждое ребро — у двух треугольников
	var edges := {}
	for t in idx.size() / 3:
		for k in 3:
			var a := idx[t * 3 + k]
			var b := idx[t * 3 + (k + 1) % 3]
			var key := Vector2i(mini(a, b), maxi(a, b))
			edges[key] = int(edges.get(key, 0)) + 1
	var open := 0
	for e in edges:
		if edges[e] != 2:
			open += 1
	assert_eq(open, 0, "watertight")
	# порядок обхода согласован с нормалью (лицевые — наружу при отсечении задних граней Godot)
	var agree := 0
	for t in idx.size() / 3:
		var a := pos[idx[t * 3]]
		var b := pos[idx[t * 3 + 1]]
		var c2 := pos[idx[t * 3 + 2]]
		if (b - a).cross(c2 - a).dot(nrm[idx[t * 3]]) < 0.0:
			agree += 1
	assert_true(agree == 0 or agree == idx.size() / 3, "consistent winding (%d / %d)" % [agree, idx.size() / 3])


func test_union_junction_and_flutes() -> void:
	if _res["skip"] != "":
		return
	var trunk := {"pts": PackedFloat32Array([0, 0, 0, 0.25, 0, 1.5, 0, 0.2]), "flute_amp": 0.2, "flute_n": 6}
	var limb := {"pts": PackedFloat32Array([0, 1.0, 0, 0.1, 0.8, 1.6, 0, 0.06])}
	var r: Dictionary = TerraNative.core().call("sdf_mesh_lines", [trunk, limb], {"cell": 0.025, "smooth": 0.08})
	var c3: PackedFloat32Array = r["c3"]
	var c2: PackedFloat32Array = r["c2"]
	var pos: PackedVector3Array = r["pos"]
	var lines := {}
	var junction := 0
	var rmin := 9.0
	var rmax := 0.0
	for i in pos.size():
		lines[int(c2[i * 4 + 3])] = true
		if c3[i * 4] > 0.5:
			junction += 1
		if pos[i].y > 0.3 and pos[i].y < 0.7:
			var rr := Vector2(pos[i].x, pos[i].z).length()
			rmin = minf(rmin, rr)
			rmax = maxf(rmax, rr)
	assert_eq(lines.size(), 2, "both lines own vertices")
	assert_gt(junction, 10, "junction marked")
	assert_gt(rmax - rmin, 0.05, "flutes: ridges and grooves (%.3f..%.3f)" % [rmin, rmax])
	var tr := TerraSdfTree.build(TerraSdfTree.juniper_reference(1), {"cell": 0.06, "smooth": 0.09})
	assert_gt(int(tr["tris"]), 2000, "reference juniper builds")
