extends "res://tests/terra/framework/test_case.gd"
## T5 (M5): правила слоёв — уклон, высота, порядок, края тайлов, пересчёт фоном.

const N := 257


func before_each() -> void:
	if not TerraRules.available():
		skip("terracore not loaded")


## Склон вдоль x: x < 128 — ровно, дальше парабола до 45° (x = 253); уровень 1 — шаг 1 м (мир с шагом 0.5).
func _ramp() -> TerraWorld:
	var w := TerraWorld.create_memory({"spacing": 0.5, "levels": 3})
	for z in range(-1, 2):
		for x in range(-1, 2):
			var t := TerraTile.create(1, Vector2i(x, z), N, 0.0)
			for j in N:
				for i in N:
					var d := maxf(0.0, float(x * 256 + i - 128))
					t.heights[j * N + i] = 10.0 + (0.004 * d * d if d < 125.0 else 62.5 + (d - 125.0))
			w.mark_dirty(t)
	return w


func _layers(w: TerraWorld, n: int) -> TerraLayers:
	var l := TerraLayers.new(w)
	for i in n:
		l.add("res://nowhere/%d.json" % i)
	return l


static func _rule(field: String, lo: Variant, hi: Variant, soft: float, edge := 0.0) -> Dictionary:
	return {"on": true, "edge": edge, "scale": 12.0, "when": [{"field": field, "min": lo, "max": hi, "soft": soft}]}


## Доля слоя id в слове.
static func _share(c: int, id: int) -> float:
	return float(TerraControl.weights(c).get(id, 0.0))


func test_slope_rule_puts_the_boundary_where_asked() -> void:
	if _res["skip"] != "":
		return
	var w := _ramp()
	var l := _layers(w, 2)
	var r := TerraRules.new(w, TerraFields.new(w), l)
	assert_false(r.active, "no rules — nothing to compute")
	l.set_rule(1, _rule("slope", 30.0, null, 8.0))
	assert_true(r.active, "a rule on a layer switches the rules on")
	var c := r.compute_now(1, 0, 0)
	assert_eq(c.size(), N * N, "one word per sample")
	assert_near(_share(c[128 * N + 40], 0), 1.0, 1e-6, "flat ground — the base layer")
	assert_near(_share(c[128 * N + 230], 1), 1.0, 1e-6, "steep ground — the layer of the rule")
	# tan 30° = 0.008·d → d = 72.2
	var at := 128 + roundi(tan(deg_to_rad(30.0)) / 0.008)
	assert_near(_share(c[128 * N + at], 1), 0.5, 0.06, "half and half at 30°")
	l.set_base(1)
	assert_false(r.active, "the rule of the base layer is not used")
	r.fields.stop()


func test_height_rule_and_order() -> void:
	if _res["skip"] != "":
		return
	var w := _ramp()
	var l := _layers(w, 3)
	var r := TerraRules.new(w, TerraFields.new(w), l)
	l.set_rule(1, _rule("height", 20.0, 60.0, 8.0))
	var c := r.compute_now(1, 0, 0)
	var at := func(c: PackedInt32Array, h: float) -> int: return c[128 * N + 128 + roundi(sqrt((h - 10.0) / 0.004))]
	assert_near(_share(at.call(c, 11.0), 1), 0.0, 1e-6, "below the band")
	assert_near(_share(at.call(c, 40.0), 1), 1.0, 1e-6, "inside the band")
	assert_near(_share(at.call(c, 68.0), 1), 0.0, 1e-6, "above the band")
	assert_near(_share(at.call(c, 20.0), 1), 0.5, 0.15, "the lower edge")
	assert_near(_share(at.call(c, 60.0), 1), 0.5, 0.15, "the upper edge")
	# оба слоя подходят — верхний тот, что ниже в списке
	l.set_rule(2, _rule("height", 30.0, 50.0, 1.0))
	c = r.compute_now(1, 0, 0)
	assert_near(_share(at.call(c, 40.0), 2), 1.0, 1e-6, "the lower one in the list lies on top")
	assert_true(l.move(2, -1), "moved up in the list")
	assert_false(l.move(2, -5), "not past the end")
	c = r.compute_now(1, 0, 0)
	assert_near(_share(at.call(c, 40.0), 1), 1.0, 1e-6, "…and is now covered")
	# два условия — нужны оба
	var both := _rule("height", 20.0, null, 1.0)
	(both["when"] as Array).append({"field": "slope", "min": null, "max": 5.0, "soft": 1.0})
	l.set_rule(1, both)
	l.set_rule(2, {})
	c = r.compute_now(1, 0, 0)
	assert_near(_share(at.call(c, 40.0), 1), 0.0, 1e-6, "high enough but too steep")
	r.fields.stop()


func test_ragged_edges_meet_across_tiles_and_leave_no_holes() -> void:
	if _res["skip"] != "":
		return
	var w := _ramp()
	var l := _layers(w, 2)
	l.set_rule(1, _rule("height", 30.0, null, 20.0, 1.0))
	var r := TerraRules.new(w, TerraFields.new(w), l)
	var a := r.compute_now(1, 0, 0)
	var b := r.compute_now(1, 0, 1)
	var c := r.compute_now(1, 1, 0)
	var diff := 0
	var ragged := {}
	var hole := 0.0
	for i in N:
		diff += int(a[256 * N + i] != b[i]) + int(a[i * N + 256] != c[i * N])
		ragged[a[i * N + 128 + 70]] = true
		hole = maxf(hole, 1.0 - _share(a[i * N + 128 + 110], 1))
	assert_eq(diff, 0, "the same words on the shared edges")
	assert_gt(ragged.size(), 20, "the edge is ragged along the slope")
	assert_near(hole, 0.0, 1e-6, "no holes where the condition is fully met")
	r.fields.stop()


func test_background_result_and_edit() -> void:
	if _res["skip"] != "":
		return
	var w := _ramp()
	var l := _layers(w, 2)
	l.set_rule(1, _rule("height", 1000.0, null, 1.0))
	var r := TerraRules.new(w, TerraFields.new(w), l)
	var got := []
	r.rules_ready.connect(func(ks: Array): got.append_array(ks))
	assert_null(r.get_control(0, 0, 0), "level 0 has no rules of its own")
	assert_null(r.get_control(1, 0, 0), "not ready at once")
	var wait := func() -> void:
		var t0 := Time.get_ticks_msec()
		while r.busy() and Time.get_ticks_msec() - t0 < 30000:
			r.fields.poll()
			r.poll()
			await frames(1)
	await wait.call()
	assert_true(TerraWorld.make_key(1, 0, 0) in got, "ready in the background")
	assert_near(_share(r.get_control(1, 0, 0)[0], 1), 0.0, 1e-6, "below 1000 m")
	var t := w.cached(1, 0, 0)
	for i in t.heights.size():
		t.heights[i] += 2000.0
	w.mark_dirty(t)
	w.tile_changed.emit(t)
	assert_not_null(r.get_control(1, 0, 0), "the old result stays while the new one is computed")
	await wait.call()
	assert_near(_share(r.get_control(1, 0, 0)[0], 1), 1.0, 1e-6, "raised ground — the rule is met")
	l.set_rule(1, {})
	assert_false(r.active, "rule removed")
	assert_null(r.get_control(1, 0, 0), "…and its result too")
	r.stop()
	r.fields.stop()


func test_local_fields_equal_the_full_ones() -> void:
	if _res["skip"] != "":
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 6, "generator": {"seed": 7, "mountain_amp": 600.0}})
	var l := _layers(w, 2)
	var r := TerraRules.new(w, TerraFields.new(w), l)
	w.get_tile(1, 2, 0)
	var full := r.fields.compute_now(1, 2, 0)
	var t0 := Time.get_ticks_usec()
	var job := TerraRules.local_job(w, r._snapshot(1, 2, 0), r.fields.param_array(1))
	print("    rules: local fields of a tile %.0f ms, block of the full ones %.0f ms" % [(Time.get_ticks_usec() - t0) / 1000.0, r.fields.last_block_ms])
	for name: String in ["slope", "curv", "insolation", "temperature"]:
		var i := TerraFields.index_of(name)
		assert_true(job[0][4][i] == full[i], "%s — bit for bit, the edges too" % name)
	r.fields.stop()


func test_rule_by_flow_uses_the_full_fields() -> void:
	if _res["skip"] != "":
		return
	var w := _ramp()
	var l := _layers(w, 2)
	var r := TerraRules.new(w, TerraFields.new(w), l)
	l.set_rule(1, _rule("height", 20.0, null, 4.0))
	assert_true(r.local_only, "height needs no neighbours")
	l.set_rule(1, _rule("dist_water", null, 20.0, 4.0))
	assert_false(r.local_only, "distance to water does")
	r.fields.set_params({"water_level": 12.0})
	var c := r.compute_now(1, 0, 0)
	assert_near(_share(c[128 * N + 40], 1), 1.0, 1e-6, "flat ground is under water: distance 0")
	assert_near(_share(c[128 * N + 230], 1), 0.0, 1e-6, "far from the shore")
	r.fields.stop()
