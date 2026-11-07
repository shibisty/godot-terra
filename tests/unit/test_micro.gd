extends "res://tests/framework/test_case.gd"
## Микрорельеф зон до метра (claude/landforms_plan.md п. 3, terracore micro_relief): генераторы кочек, западин,
## троп скота, вывалов, промоин, полигонов, глыб — по весам зон, детерминированно по мировым координатам; рельеф
## зон в пресетах (размываемость, откос, микрорельеф); участок мира с отменой.

const W := 96


func _core():
	var c := TerraNative.core()
	return c if c != null and c.has_method("micro_relief") else null


func before_each() -> void:
	if _core() == null:
		skip("terracore 0.38+ not loaded")


static func _slope_field(w: int, deg: float, x0 := 0.0) -> PackedFloat32Array:
	# левая половина ровная, правая — склон deg (вниз по +x)
	var h := PackedFloat32Array()
	h.resize(w * w)
	for j in w:
		for i in w:
			var x := float(i) + x0
			h[j * w + i] = 50.0 - maxf(0.0, x - w * 0.5) * tan(deg_to_rad(deg))
	return h


func _micro(h: PackedFloat32Array, ops: Array, extra := {}) -> PackedFloat32Array:
	var p := {"cell": 1.0, "origin_x": 0.0, "origin_z": 0.0, "seed": 4, "zones": [ops], "uniform_zone": 0}
	p.merge(extra, true)
	return _core().call("micro_relief", h, W, W, p)


static func _range(d: PackedFloat32Array) -> Vector2:
	var lo := INF
	var hi := -INF
	for v in d:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	return Vector2(lo, hi)


func test_point_generators() -> void:
	if _res["skip"] != "":
		return
	var flat := _slope_field(W, 0.0)
	var hum := _micro(flat, [{"op": "hummocks", "density": 0.2, "r": [0.4, 0.8], "h": [0.2, 0.4]}])
	var r := _range(hum)
	assert_near(r.x, 0.0, 1e-6, "hummocks only up")
	assert_between(r.y, 0.3, 0.9, "hummock height (%.2f)" % r.y)
	var cnt := 0
	for v in hum:
		if v > 0.05:
			cnt += 1
	assert_between(float(cnt) / hum.size(), 0.05, 0.6, "hummocks cover part of the ground (%.2f)" % (float(cnt) / hum.size()))
	var hol := _micro(flat, [{"op": "hollows", "density": 0.02, "r": [1.5, 3.0], "h": [0.2, 0.4]}])
	assert_lt(_range(hol).x, -0.15, "hollows go down")
	assert_near(_range(hol).y, 0.0, 1e-6)
	var tf := _micro(flat, [{"op": "treefall", "density": 0.01, "r": [1.0, 1.4], "h": [0.4, 0.6]}])
	assert_lt(_range(tf).x, -0.2, "treefall pit")
	assert_gt(_range(tf).y, 0.3, "root plate mound")
	var bl := _micro(flat, [{"op": "blocks", "density": 0.02, "r": [0.6, 2.0], "h": [0.5, 1.2]}])
	assert_between(_range(bl).y, 0.5, 2.5, "boulders")


func test_slope_and_flow_generators() -> void:
	if _res["skip"] != "":
		return
	# тропы скота — только на склоне в окне уклонов; ровная половина не тронута
	var sl := _slope_field(W, 25.0)
	var tc := _micro(sl, [{"op": "terracettes", "slope": [15, 35], "step": 0.5, "h": [0.0, 0.25]}])
	var flat_max := 0.0
	var slope_max := 0.0
	for j in W:
		for i in W:
			var v := absf(tc[j * W + i])
			if i < W / 2 - 8:
				flat_max = maxf(flat_max, v)
			elif i > W / 2 + 8:
				slope_max = maxf(slope_max, v)
	assert_lt(flat_max, 1e-4, "no terracettes on flat")
	assert_between(slope_max, 0.05, 0.5, "terracettes on the slope (%.2f)" % slope_max)
	# промоины — вниз, по стоку (ложбина вдоль склона — сток сходится)
	var vl := sl.duplicate()
	for j in W:
		for i in W:
			vl[j * W + i] += absf(j - W * 0.5) * 0.15
	var g := _micro(vl, [{"op": "gullies", "k": 0.05, "a0": 50, "h": [0.0, 1.0]}])
	assert_lt(_range(g).x, -0.1, "gullies cut")
	assert_lt(_range(g).y, 1e-6, "gullies only cut")
	# морозные полигоны — валики и низкие середины
	var po := _micro(_slope_field(W, 0.0), [{"op": "polygons", "scale": 12, "width": 0.9, "h": [0.0, 0.35]}])
	var pr := _range(po)
	assert_gt(pr.y, 0.15, "rims")
	assert_lt(pr.x, -0.05, "low centres")


func test_world_determinism_and_zone_weights() -> void:
	if _res["skip"] != "":
		return
	# два соседних участка (общий столбец) — точечные и шумовые генераторы совпадают на стыке
	var ops := [{"op": "hummocks", "density": 0.15, "r": [0.4, 0.8], "h": [0.2, 0.4]},
		{"op": "rough", "scale": 3.0, "h": [0.0, 0.05]}, {"op": "polygons", "scale": 10, "width": 0.8, "h": [0.0, 0.3]}]
	var flat := _slope_field(W, 0.0)
	var a := _micro(flat, ops, {"origin_x": 0.0})
	var b := _micro(flat, ops, {"origin_x": float(W - 1)})
	var e := 0.0
	for j in W:
		e = maxf(e, absf(a[j * W + W - 1] - b[j * W]))
	assert_lt(e, 1e-4, "seam between regions (%.5f)" % e)
	# веса зон: зона 0 (кочки) слева, зона 1 (ничего) справа — кочки только слева
	var info := PackedFloat32Array()
	info.resize(W * W)
	for j in W:
		for i in W:
			info[j * W + i] = float(0 if i < W / 2 else 1) + float(255 << 8) + float(255 << 16)
	var d: PackedFloat32Array = _core().call("micro_relief", flat, W, W, {"cell": 1.0, "seed": 4,
		"zones": [[ops[0]], []], "zone_info": info, "zw": W, "zh": W, "zratio": 1.0})
	var left := 0.0
	var right := 0.0
	for j in W:
		for i in W:
			if i < W / 2 - 2:
				left += d[j * W + i]
			elif i > W / 2 + 2:
				right += d[j * W + i]
	assert_gt(left, 10.0, "hummocks in zone 0")
	assert_near(right, 0.0, 1e-3, "nothing in zone 1")


func test_zone_relief_presets() -> void:
	var pr := TerraPresets.shared()
	var zp: Dictionary = pr.all("zones") if pr.has_method("all") else {}
	var r := pr.build("temperate")
	assert_false(r.is_empty(), "landscape builds")
	var zs: TerraZoneSet = r["zone_set"]
	var rec := zs.micro_recipes()
	assert_eq(rec.size(), zs.zones.size(), "recipe per zone")
	var any := false
	for z in zs.zones:
		assert_true(z.relief.has("erode_k"), "%s: erode_k" % z.name)
		if not (z.relief.get("micro", []) as Array).is_empty():
			any = true
	assert_true(any, "zones have microrelief")
	var ks := zs.erode_k_list()
	var forest := -1.0
	var meadow := -1.0
	for i in zs.zones.size():
		if zs.zones[i].preset_id.begins_with("forest"):
			forest = ks[i]
		if zs.zones[i].preset_id == "meadow":
			meadow = ks[i]
	if forest > 0.0 and meadow > 0.0:
		assert_lt(forest, meadow, "forest holds soil (K %.2f < %.2f)" % [forest, meadow])
	# в словарь ландшафта и обратно
	var d := TerraPresets.landscape_dict(zs, r["library"])
	var has := false
	for zd in d["zones"]:
		if (zd as Dictionary).has("relief"):
			has = true
	assert_true(has, "relief saved with the landscape")


func test_world_job_micro() -> void:
	if _res["skip"] != "" or not TerraZones.available():
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 8, "generator": {"seed": 3, "mountain_amp": 300.0}})
	var r := TerraPresets.shared().build("temperate")
	var fl := TerraFields.new(w)
	var fp := {"water_level": -100000.0}
	for k in (r["climate"] as Dictionary):
		fp[k] = float(r["climate"][k])
	fl.set_params(fp)
	var z := TerraZones.new(w, fl)
	z.set_rules(r["zone_set"], -100000.0)
	var job := TerraErosionJob.new(w)
	job.model = "micro"
	job.zones = z
	job.level = 0
	job.size = 160.0
	job.feather = 20.0
	w.get_tile(0, 0, 0)
	var before := w.height_at(3.0, 4.0, 0)
	assert_false(is_nan(before), "ground")
	var snap := job.run_now()
	assert_eq(job.state, "done", "micro job done")
	var d := job.flow()
	var mx := 0.0
	for v in d:
		mx = maxf(mx, absf(v))
	assert_between(mx, 0.02, 3.0, "microrelief within a metre or two (%.2f)" % mx)
	TerraBrush.apply_snapshot(w, snap["before"])
	assert_near(w.height_at(3.0, 4.0, 0), before, 1e-4, "undo")
	fl.stop()
	z.stop()


## Размываемость зон → карта K гор по стоку (смесь двух зон по весу).
func test_zone_k_map() -> void:
	var job := TerraErosionJob.new(null)
	job._w = 2
	job._h = 1
	var info := PackedFloat32Array([float(0 | (255 << 8) | (255 << 16)), float(0 | (1 << 8) | (128 << 16))])
	var k := job.zone_k_map({"info": info, "zw": 2, "zh": 1, "zratio": 1.0, "zoff_x": 0.0, "zoff_z": 0.0},
		PackedFloat32Array([0.4, 2.0]))
	assert_near(k[0], 0.4, 1e-5, "one zone")
	assert_near(k[1], 0.4 * 128.0 / 255.0 + 2.0 * (1.0 - 128.0 / 255.0), 1e-4, "two zones by weight")
