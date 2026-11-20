extends "res://tests/framework/test_case.gd"
## IM2: карточки ветвей (TerraPlantCards) — кусты, карточки, раскладка атласа, сетка карточек и её копия для кэша.
## Само запекание — на GPU (test/impostor_shot.gd mode=cards под xvfb).

const C := preload("res://addons/terra/core/terra_plant_cards.gd")


func _lod1(sp: String) -> Mesh:
	var s := TerraPlantLab.spec(sp)
	var raw := TerraPlantLab.generate_raw(s, 0.7, 1.0, 3, 1, {"no_near_needles": true})
	return TerraPlantLab.finish(s, raw, 0.7, 1.0, 3, {})["mesh"]


func test_clusters_and_cards() -> void:
	var m := _lod1("pine")
	var cls := C.clusters(m)
	assert_between(cls.size(), 2, C.MAX_CLUSTERS)
	var trunks := 0
	for cl in cls:
		if cl["trunk"]:
			trunks += 1
	assert_eq(trunks, 1, "one trunk cluster")
	var cards := C.cards_of(cls)
	assert_eq(cards.size(), 3 * (cls.size() - 1) + 2, "3 cards per branch, 2 for the trunk")
	for c in cards:
		assert_near((c["u"] as Vector3).dot(c["n"]), 0.0, 1e-4, "u ⟂ n")
		assert_near((c["v"] as Vector3).dot(c["n"]), 0.0, 1e-4, "v ⟂ n")
		assert_true(float(c["w"]) > 0.0 and float(c["h"]) > 0.0)


func test_pack_fits_atlas() -> void:
	var cards := C.cards_of(C.clusters(_lod1("apple")))
	var dens := C.pack(cards)
	assert_true(dens > 2.0, "texel density %f" % dens)
	var rects := []
	for c in cards:
		var r: Rect2i = c["px"]
		assert_true(Rect2i(0, 0, C.SIZE, C.SIZE).encloses(r), "inside atlas %s" % str(r))
		for o in rects:
			assert_false((o as Rect2i).intersects(r), "no overlap %s %s" % [str(o), str(r)])
		rects.append(r)


func test_mesh_data_roundtrip() -> void:
	var p := C.prepare(_lod1("pine"))
	assert_false(p.is_empty())
	assert_eq((p["items"] as Array).size(), (p["cards"] as Array).size(), "one bake item per card")
	var m := C.mesh_from(p["mesh"])
	assert_eq(m.get_surface_count(), 1)
	var arr := m.surface_get_arrays(0)
	assert_eq((arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size(), 4 * (p["cards"] as Array).size(), "quad per card")
	for uv in arr[Mesh.ARRAY_TEX_UV]:
		assert_true(uv.x >= 0.0 and uv.x <= 1.0 and uv.y >= 0.0 and uv.y <= 1.0)
	# копия для кэша на диске — та же сетка
	var d2 = bytes_to_var(var_to_bytes(p["mesh"]))
	assert_eq(C.mesh_from(d2).get_aabb(), m.get_aabb())


func test_cluster_mesh_compact() -> void:
	# 12.11: сетка куста — только свои вершины (копия всех вершин на каждый куст съедала память)
	var m := _lod1("pine")
	var cls := C.clusters(m)
	var total := 0
	var nv := 0
	for s in m.get_surface_count():
		nv += (m.surface_get_arrays(s)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	for cl in cls:
		var cm := C.cluster_mesh(m, cl)
		var tris := 0
		for s in cm.get_surface_count():
			var a := cm.surface_get_arrays(s)
			var vs: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
			var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX]
			total += vs.size()
			tris += idx.size() / 3
			for k in idx:
				assert_true(k >= 0 and k < vs.size())
		assert_gt(tris, 0)
	assert_lt(total, 2 * nv, "clusters together hold about the source vertices (%d vs %d)" % [total, nv])
