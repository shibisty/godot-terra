extends "res://tests/framework/test_case.gd"
## V0: объём материала (кора) → карты: бесшовность, детерминизм, порядок слоёв, тень и AO в щелях.


func before_each() -> void:
	if not TerraVolume.available():
		skip("terracore 0.19+ not loaded")


func _raw(pid := "juniper_old", res := 96) -> Dictionary:
	var p := TerraVolume.preset(pid)
	p["res"] = res
	p["ao_rays"] = 12
	return TerraVolume.bake_raw(p)


func test_maps_seamless_and_deterministic() -> void:
	if _res["skip"] != "":
		return
	var r := _raw()
	var w: int = r["w"]
	var h: int = r["h"]
	var hh: PackedFloat32Array = r["height"]
	assert_eq(hh.size(), w * h)
	# средний шаг через шов (x: w−1 → 0, y: h−1 → 0) — как средний шаг между соседями внутри
	var inner := 0.0
	var seam := 0.0
	for j in h:
		for i in range(1, w):
			inner += absf(hh[j * w + i] - hh[j * w + i - 1])
		seam += absf(hh[j * w] - hh[j * w + w - 1])
	inner /= h * (w - 1)
	seam /= h
	assert_lt(seam, inner * 2.0 + 1e-5, "x seam (%.5f vs %.5f)" % [seam, inner])
	var inner_y := 0.0
	var seam_y := 0.0
	for i in w:
		for j in range(1, h):
			inner_y += absf(hh[j * w + i] - hh[(j - 1) * w + i])
		seam_y += absf(hh[i] - hh[(h - 1) * w + i])
	inner_y /= w * (h - 1)
	seam_y /= w
	assert_lt(seam_y, inner_y * 2.0 + 1e-5, "y seam (%.5f vs %.5f)" % [seam_y, inner_y])
	var r2 := _raw()
	assert_eq(r2["height"], r["height"], "deterministic")


func test_layers_and_fissure_shading() -> void:
	if _res["skip"] != "":
		return
	var r := _raw("pine", 96)
	var w: int = r["w"]
	var h: int = r["h"]
	var hh: PackedFloat32Array = r["height"]
	var hi: PackedFloat32Array = r["h_inner"]
	var hw: PackedFloat32Array = r["h_wood"]
	var ao: PackedByteArray = r["ao"]
	var hz: PackedByteArray = r["horizon"]
	var bad := 0
	var hmax := -1e9
	for v in hh:
		hmax = maxf(hmax, v)
	var ao_top := 0.0
	var ao_fis := 0.0
	var hz_top := 0.0
	var hz_fis := 0.0
	var nt := 0
	var nf := 0
	for i in w * h:
		if not (hw[i] < hi[i] and hi[i] <= hh[i] + 1e-4):
			bad += 1
		var depth := hmax - hh[i]
		var hzm := 0.0
		for k in 8:
			hzm += hz[i * 8 + k] / 255.0 / 8.0
		if depth < 0.004:
			ao_top += ao[i]
			hz_top += hzm
			nt += 1
		elif depth > 0.012:
			ao_fis += ao[i]
			hz_fis += hzm
			nf += 1
	assert_eq(bad, 0, "wood < inner ≤ surface")
	assert_gt(nt, 10)
	assert_gt(nf, 10, "fissures exist")
	assert_gt(ao_top / nt, ao_fis / nf + 20.0, "fissures darker (AO by volume)")
	assert_gt(hz_fis / nf, hz_top / nt + 0.1, "fissures have higher horizon (shadowed)")
	var lay: PackedByteArray = r["layer"]
	assert_gt(lay.count(1), 0, "fissure walls classified")


func test_textures_and_material() -> void:
	if _res["skip"] != "":
		return
	var p := TerraVolume.preset("oak")
	p["res"] = 64
	p["ao_rays"] = 8
	var m := TerraVolume.bake(p)
	for k in ["height", "h_inner", "h_wood", "normal", "albedo", "orm", "horizon0", "horizon1", "layer"]:
		assert_true(m["textures"].has(k), k)
	assert_gt(float(m["info"]["hmax"]), float(m["info"]["hmin"]))
	var mat := TerraVolume.material(m)
	assert_not_null(mat.get_shader_parameter("v_height"))
	assert_true(TerraVolume.bake(p) == m, "cached")


## Объём сам глубже, если слоям не хватает заданной глубины (иначе дно под z = 0 — пятна тени горизонта);
## породы ростом и разрывами — от дуба (base), у всех трещины есть.
func test_depth_auto_and_grown_species() -> void:
	if not TerraVolume.available():
		skip("terracore 0.20+ not loaded")
		return
	for id in ["oak_grown", "poplar_grown", "willow_grown", "alder_grown", "pine_grown", "juniper_grown"]:
		var p := TerraVolume.preset(id)
		assert_true(not p.has("base"), "base resolved: %s" % id)
		assert_near(float(p["fracture"]), 1.0, 1e-6, "inherits fracture mode: %s" % id)
		p["res"] = 96
		p["ao_rays"] = 6
		var r := TerraVolume.bake_raw(p)
		var h: PackedFloat32Array = r["height"]
		var mn := 1e9
		for v in h:
			mn = minf(mn, v)
		assert_gt(mn, 0.0, "surface above the volume floor: %s" % id)
		var L: PackedByteArray = r["layer"]
		var fis := 0
		for v in L:
			fis += 1 if v == 1 else 0
		assert_between(float(fis) / L.size(), 0.03, 0.6, "furrows present: %s" % id)


## F2: борозды по стоку (f_flow) — рисунок другой (трещины стекают в лощины, сходятся и расходятся), по-прежнему
## бесшовный и детерминированный; борозды есть (не сошлись в одну).
func test_fracture_flow() -> void:
	if _res["skip"] != "":
		return
	var p := TerraVolume.preset("oak_grown")
	assert_gt(float(p.get("f_flow", 0.0)), 0.0, "oak furrows by flow")
	p["res"] = 96
	p["ao_rays"] = 6
	var r := TerraVolume.bake_raw(p)
	var q := p.duplicate()
	q["f_flow"] = 0.0
	var r0 := TerraVolume.bake_raw(q)
	assert_ne(r["height"], r0["height"], "flow changes the furrow network")
	assert_eq(TerraVolume.bake_raw(p)["height"], r["height"], "deterministic")
	var w: int = r["w"]
	var h: int = r["h"]
	var hh: PackedFloat32Array = r["height"]
	var inner := 0.0
	var seam := 0.0
	for j in h:
		for i in range(1, w):
			inner += absf(hh[j * w + i] - hh[j * w + i - 1])
		seam += absf(hh[j * w] - hh[j * w + w - 1])
	inner /= h * (w - 1)
	seam /= h
	assert_lt(seam, inner * 2.0 + 1e-5, "x seam with flow (%.5f vs %.5f)" % [seam, inner])
	var L: PackedByteArray = r["layer"]
	var fis := 0
	for v in L:
		fis += 1 if v == 1 else 0
	assert_between(float(fis) / L.size(), 0.03, 0.6, "furrows present with flow")
