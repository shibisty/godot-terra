extends "res://tests/framework/test_case.gd"
## T1: воксельный кусок — плотность из карты высот + правки → сетка; маска «верх изменён».


func _core():
	var c := TerraNative.core()
	return c if c != null and c.has_method("voxel_build") else null


func _build(ops: Array, n := 24, cell := 0.5, h := 6.0) -> Dictionary:
	var hs := PackedFloat32Array()
	hs.resize((n + 1) * (n + 1))
	for k in n + 1:
		for i in n + 1:
			hs[k * (n + 1) + i] = h + 0.6 * sin(i * 0.3) * cos(k * 0.25)
	return _core().call("voxel_build", {"nx": n, "ny": n, "nz": n, "cell": cell, "origin": Vector3.ZERO, "heights": hs,
		"ops": ops, "mask_tol": cell * 0.4, "mask_dilate": 1})


## Рёбра, у которых одна грань (граница сетки), — только у краёв куска; внутри сетка замкнута.
func _open_edges_inside(r: Dictionary, lo: float, hi: float) -> int:
	var pos: PackedVector3Array = r["pos"]
	var idx: PackedInt32Array = r["idx"]
	var cnt := {}
	for t in range(0, idx.size(), 3):
		for e in 3:
			var a := idx[t + e]
			var b := idx[t + (e + 1) % 3]
			var key := Vector2i(mini(a, b), maxi(a, b))
			cnt[key] = int(cnt.get(key, 0)) + 1
	var bad := 0
	for key in cnt:
		if cnt[key] == 1:
			var p := (pos[key.x] + pos[key.y]) * 0.5
			if p.x > lo and p.x < hi and p.z > lo and p.z < hi and p.y > lo and p.y < hi:
				bad += 1
	return bad


func test_flat_and_edits() -> void:
	if _core() == null:
		skip("terracore 0.24+ not loaded")
		return
	var r0 := _build([])
	assert_gt((r0["idx"] as PackedInt32Array).size(), 0, "surface mesh")
	var m0: PackedFloat32Array = r0["mask"]
	var s0 := 0.0
	for v in m0:
		s0 += v
	assert_near(s0, 0.0, 1e-6, "no edits — top unchanged everywhere")
	# тоннель под землёй — верх тот же, сетка внутри замкнута
	var r1 := _build([{"op": 0, "shape": 1, "a": Vector3(3, 2.5, 6), "b": Vector3(9, 2.5, 6), "r": 1.2, "smooth": 0.3}])
	var s1 := 0.0
	for v in r1["mask"]:
		s1 += v
	assert_near(s1, 0.0, 1e-6, "tunnel under intact top — no hole")
	assert_gt((r1["idx"] as PackedInt32Array).size(), (r0["idx"] as PackedInt32Array).size(), "tunnel walls added")
	assert_eq(_open_edges_inside(r1, 0.6, 11.4), 0, "closed mesh inside the chunk")
	# вход: сфера на поверхности — верх изменён около неё, вдали — нет
	var r2 := _build([{"op": 0, "shape": 0, "a": Vector3(6, 6, 6), "r": 2.0, "smooth": 0.3, "rough": 0.3, "rough_scale": 1.0}])
	var m2: PackedFloat32Array = r2["mask"]
	assert_gt(m2[12 * 24 + 12], 0.5, "hole under the dig")
	assert_lt(m2[2 * 24 + 2], 0.5, "no hole far away")
	assert_eq(_open_edges_inside(r2, 0.6, 11.4), 0, "closed mesh around the entrance")
	# насыпать — тоже меняет верх
	var r3 := _build([{"op": 1, "shape": 0, "a": Vector3(6, 6.5, 6), "r": 1.5}])
	assert_gt((r3["mask"] as PackedFloat32Array)[12 * 24 + 12], 0.5, "mound changes the top")


func test_vertices_follow_heights() -> void:
	if _core() == null:
		skip("terracore 0.24+ not loaded")
		return
	var r := _build([])
	var pos: PackedVector3Array = r["pos"]
	var worst := 0.0
	for p in pos:
		var h := 6.0 + 0.6 * sin(p.x / 0.5 * 0.3) * cos(p.z / 0.5 * 0.25)
		worst = maxf(worst, absf(p.y - h))
	assert_lt(worst, 0.08, "surface nets stay on the heightfield (cell 0.5 m)")


## Кусок на рельефе: подгоняется по высоте, пример пещеры даёт сетку, дыру в рельефе и коллизию.
func test_chunk_on_terrain() -> void:
	if _core() == null:
		skip("terracore 0.24+ not loaded")
		return
	var root := Node3D.new()
	add_child(root)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.position = Vector3(0, 300, 0)
	cam.make_current()
	var t := TerraTerrain.new()
	t.world_path = tmp_path("voxel_world")
	root.add_child(t)
	for i in 300:
		await frames(1)
		if t.streamer.owned_count() > 20 and t.streamer.coverage(0) >= 1.0 and t.renderer.node_count > 0:
			break
	var ch := TerraVoxelChunk.new()
	ch.size = Vector3(12, 8, 12)
	ch.cell = 0.5
	t.add_child(ch)
	ch.position = Vector3(-6, 0, -6)
	ch.fit_to_terrain(4.0, 2.0)
	var h := ch.terrain_height(0.0, 0.0)
	assert_false(is_nan(h), "terrain height under the chunk")
	assert_lt(ch.position.y, h - 3.0, "chunk bottom below ground")
	assert_gt(ch.position.y + ch.size.y, h, "chunk top above ground")
	ch.demo_cave()
	await frames(2)
	ch.rebuild()
	assert_gt(ch.mesh_instance.mesh.get_surface_count(), 0, "mesh built")
	# O6: тень — отдельной сеткой с лёгким шейдером, основная сетка (материал рельефа) тень не отбрасывает
	assert_eq(ch.mesh_instance.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "chunk mesh casts no shadow")
	assert_eq(ch.shadow_instance.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY, "shadow mesh")
	assert_eq(ch.shadow_instance.mesh, ch.mesh_instance.mesh, "same mesh")
	# луч кисти по полю плотности
	var top := ch.position + Vector3(ch.size.x * 0.5, ch.size.y + 5.0, ch.size.z * 0.5)
	var hit := ch.raycast_local(top, Vector3.DOWN, 100.0)
	assert_false(hit.is_empty(), "brush ray hits the chunk")
	assert_gt(ch.hole_fraction(), 0.01, "entrance opens the top")
	assert_lt(ch.hole_fraction(), 0.5, "but only around the entrance")
	assert_eq(int(t.renderer.material.get_shader_parameter("vox_count")), 1, "hole registered in the terrain")
	assert_not_null(ch.body, "collision")
	ch.queue_free()
	await frames(2)
	assert_eq(int(t.renderer.material.get_shader_parameter("vox_count")), 0, "hole removed with the chunk")
	root.queue_free()
	await frames(1)


## Приращение (мазок) = пересчёт всех правок; сглаживание меняет только своё место.
func test_incremental_equals_full() -> void:
	if _core() == null:
		skip("terracore 0.25+ not loaded")
		return
	var n := 24
	var hs := PackedFloat32Array()
	hs.resize((n + 1) * (n + 1))
	hs.fill(6.0)
	var base := {"nx": n, "ny": n, "nz": n, "cell": 0.5, "origin": Vector3.ZERO, "heights": hs, "return_density": true,
		"noise_origin": Vector3(100, 0, 40)}
	var ops := [{"op": 0, "shape": 0, "a": Vector3(6, 6, 6), "r": 2.0, "smooth": 0.3, "rough": 0.3, "rough_scale": 1.0, "seed": 3},
		{"op": 1, "shape": 0, "a": Vector3(4, 6.5, 8), "r": 1.5, "smooth": 0.4, "seed": 4},
		{"op": 2, "shape": 0, "a": Vector3(6, 6, 6), "r": 2.5, "smooth": 0.6, "seed": 5}]
	var full := base.duplicate()
	full["ops"] = ops
	var rf: Dictionary = _core().call("voxel_build", full)
	var d: PackedFloat32Array = _core().call("voxel_build", base)["density"]
	for o in ops:
		var q := base.duplicate()
		q["density"] = d
		q["ops"] = [o]
		d = _core().call("voxel_build", q)["density"]
	var df: PackedFloat32Array = rf["density"]
	var worst := 0.0
	for i in df.size():
		worst = maxf(worst, absf(df[i] - d[i]))
	assert_lt(worst, 1e-5, "incremental == full")
	# луч сверху в яму — ниже прежней поверхности
	var h: Dictionary = _core().call("mesh_raycast", rf["pos"], rf["idx"], Vector3(6.3, 20, 6.2), Vector3.DOWN, 100.0)
	assert_false(h.is_empty(), "ray hits")
	assert_lt((h["point"] as Vector3).y, 5.0, "hit inside the dug pit")
	assert_gt((h["normal"] as Vector3).y, 0.0, "normal faces the ray")


## O6: луч кисти по полю плотности совпадает с лучом по сетке (в пределах ячейки) и намного быстрее.
func test_density_raycast_matches_mesh() -> void:
	if _core() == null or not _core().has_method("voxel_raycast"):
		skip("terracore 0.26+ not loaded")
		return
	var n := 48
	var cell := 0.25
	var hs := PackedFloat32Array()
	hs.resize((n + 1) * (n + 1))
	for k in n + 1:
		for i in n + 1:
			hs[k * (n + 1) + i] = 6.0 + 0.6 * sin(i * 0.15) * cos(k * 0.12)
	var ops := [{"op": 0, "shape": 1, "a": Vector3(2, 6.2, 6), "b": Vector3(9, 3.5, 6), "r": 1.4, "smooth": 0.4, "rough": 0.3,
		"rough_scale": 1.0}, {"op": 0, "shape": 0, "a": Vector3(9, 3.5, 6), "r": 2.2, "smooth": 0.4}]
	var r: Dictionary = _core().call("voxel_build", {"nx": n, "ny": n, "nz": n, "cell": cell, "origin": Vector3.ZERO,
		"heights": hs, "ops": ops, "mask_tol": cell * 0.4, "mask_dilate": 1, "return_density": true})
	var dens: PackedFloat32Array = r["density"]
	assert_eq(dens.size(), (n + 1) * (n + 1) * (n + 1), "density returned")
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var hits := 0
	var agree := 0
	var t_mesh := 0
	var t_vox := 0
	for q in 200:
		var from := Vector3(rng.randf_range(-4, 16), rng.randf_range(8, 14), rng.randf_range(-4, 16))
		var to := Vector3(rng.randf_range(1, 11), rng.randf_range(2, 7), rng.randf_range(1, 11))
		var dir := (to - from).normalized()
		var a := Time.get_ticks_usec()
		var hm: Dictionary = _core().call("mesh_raycast", r["pos"], r["idx"], from, dir, 100.0)
		var b := Time.get_ticks_usec()
		var hv: Dictionary = _core().call("voxel_raycast", dens, Vector3i(n, n, n), cell, from, dir, 100.0)
		var c := Time.get_ticks_usec()
		t_mesh += b - a
		t_vox += c - b
		if hm.is_empty() != hv.is_empty():
			continue
		if hm.is_empty():
			agree += 1
			continue
		hits += 1
		if (hm["point"] as Vector3).distance_to(hv["point"]) < cell * 1.5 and (hm["normal"] as Vector3).dot(hv["normal"]) > 0.6:
			agree += 1
	assert_gt(hits, 100, "rays hit the surface (%d)" % hits)
	assert_gt(agree, 194, "density ray agrees with mesh ray (%d / 200)" % agree)
	assert_lt(t_vox * 5, t_mesh, "density ray much faster (%d vs %d us)" % [t_vox, t_mesh])
