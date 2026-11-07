extends "res://tests/framework/test_case.gd"
## WS1: слои облаков по родам ВМО (CloudLayers) - каталог родов, умолчания и проверка, пресеты (роды, высоты по
## ярусам, основание ниже верха), фаза жизни Cu, форма для марша и упаковка в униформы (верхний ярус - отдельно),
## гало, сводка для света, облачность над точкой на CPU (cover_at) и центры ячеек.


func test_genera_catalog() -> void:
	assert_eq(CloudLayers.GENERA.size(), 10, "10 WMO genera")
	for g in CloudLayers.GENERA:
		assert_true(CloudLayers.GENUS.has(g), g)
		var l := CloudLayers.make(g)
		assert_eq(CloudLayers.validate(l), "", "default %s is valid" % g)
		assert_true(l.has_all(["genus", "species", "coverage", "base", "thickness", "density", "wind_dir", "wind_speed",
			"seed", "life", "mammatus"]), "all keys")
		for sp in CloudLayers.GENUS[g]["species"]:
			assert_true(CloudLayers.SPECIES_RU.has(sp), "%s %s has a Russian name" % [g, sp])
	for g in ["Ci", "Cc", "Cs"]:
		assert_true(CloudLayers.is_high(g), g + " is a high 2D layer")
	for g in ["Ac", "As", "Ns", "Sc", "St", "Cu", "Cb"]:
		assert_false(CloudLayers.is_high(g), g + " is marched")
	assert_eq(CloudLayers.tier("Cb"), "vertical")
	assert_eq(CloudLayers.tier("Ac"), "mid")


func test_normalize_and_validate() -> void:
	var l := CloudLayers.normalize({"genus": "Xx", "coverage": 3.0, "species": "bogus", "wind_dir": -90.0})
	assert_eq(l["genus"], "Cu", "unknown genus -> Cu")
	assert_eq(l["species"], "humilis", "unknown species -> first of the genus")
	assert_near(float(l["coverage"]), 1.0, 1e-6, "coverage clamped")
	assert_near(float(l["wind_dir"]), 270.0, 1e-6, "direction wrapped")
	assert_ne(CloudLayers.validate({"genus": "Ci", "base": 1000.0, "thickness": 300.0, "coverage": 0.5}), "", "Ci at 1 km is wrong")
	assert_ne(CloudLayers.validate({"genus": "St", "base": 300.0, "thickness": 0.0, "coverage": 0.5}), "", "top above base")
	assert_ne(CloudLayers.validate({"genus": "Ac", "species": "humilis", "base": 3000.0, "thickness": 300.0, "coverage": 0.5}), "")
	assert_eq(CloudLayers.make("Cu", {"species": "congestus"})["life"], CloudLayers.CU_SPECIES_LIFE["congestus"], "Cu species sets life")
	assert_near(float(CloudLayers.make("Cu", {"species": "congestus", "life": 0.2})["life"]), 0.2, 1e-6, "explicit life wins")


func test_presets_valid() -> void:
	var ids := CloudLayers.preset_ids()
	for want in ["clear", "fair", "cu_congestus", "thunderstorm", "rain_ns", "overcast_st", "sc", "ac", "as", "ci",
			"cs_halo", "lenticular"]:
		assert_has(ids, want, "preset " + want)
	var seen := {}
	for p in CloudLayers.load_presets():
		var id := str(p["id"])
		assert_false(seen.has(id), "unique id " + id)
		seen[id] = true
		assert_true(str(p.get("ru", "")) != "", id + " has a Russian name")
		var raw: Array = p.get("layers", [])
		assert_lt(raw.size(), CloudLayers.MAX_LAYERS + 1, id + " fits the layer limit")
		for r in raw:
			assert_has(CloudLayers.GENERA, str(r.get("genus", "")), id + " genus id")
			assert_eq(CloudLayers.validate(CloudLayers.make(str(r["genus"]), {})), "", "")
		for l in CloudLayers.preset_layers(id):
			assert_eq(CloudLayers.validate(l), "", "%s: %s" % [id, CloudLayers.title(l)])
			assert_gt(float(l["base"]) + float(l["thickness"]), float(l["base"]), id + " base below top")
			var rng: Array = CloudLayers.GENUS[l["genus"]]["range"]
			assert_between(float(l["base"]), float(rng[0]), float(rng[1]), "%s %s base in genus range" % [id, l["genus"]])
			if CloudLayers.is_high(str(l["genus"])):
				assert_gt(float(l["base"]), 5000.0, "high genera above 5 km")
	assert_eq(CloudLayers.preset_layers("clear"), [], "clear sky - no layers")
	assert_eq(CloudLayers.preset_layers("no such"), [], "unknown preset")
	var ts := CloudLayers.preset_layers("thunderstorm")
	assert_eq(ts[0]["genus"], "Cb")
	assert_true(bool(ts[0]["mammatus"]), "thunderstorm Cb with mammatus")
	assert_eq(CloudLayers.preset_layers("lenticular")[0]["species"], "lenticularis")


func test_cu_life_cycle() -> void:
	assert_eq(CloudLayers.cu_species(0.1), "humilis")
	assert_eq(CloudLayers.cu_species(0.45), "mediocris")
	assert_eq(CloudLayers.cu_species(0.8), "congestus")
	var prev := -1.0
	var prev_cell := 0.0
	for i in 21:
		var life := i / 20.0
		var h := CloudLayers.cu_height(life, 20000.0)
		assert_gt(h, prev, "Cu grows with life (%.2f)" % life)
		prev = h
		var p := CloudLayers.render_params(CloudLayers.make("Cu", {"life": life}))
		assert_true(float(p["cell"]) >= prev_cell, "cells widen with life")
		prev_cell = float(p["cell"])
	assert_between(CloudLayers.cu_height(0.15, 9000.0), 200.0, 800.0, "humilis: flat, a few hundred m")
	assert_gt(CloudLayers.cu_height(0.8, 9000.0), 3000.0, "congestus: towers of km")
	assert_near(CloudLayers.cu_height(1.0, 2500.0), 2500.0, 1e-3, "capped by the convective layer (thickness)")


func test_render_params_by_genus() -> void:
	var kinds := {"St": CloudLayers.KIND_SHEET, "As": CloudLayers.KIND_SHEET, "Ns": CloudLayers.KIND_SHEET,
		"Sc": CloudLayers.KIND_CELLS, "Cu": CloudLayers.KIND_CELLS, "Ac": CloudLayers.KIND_CELLS, "Cb": CloudLayers.KIND_TOWER,
		"Ci": CloudLayers.KIND_HIGH, "Cc": CloudLayers.KIND_HIGH, "Cs": CloudLayers.KIND_HIGH}
	for g in kinds:
		assert_eq(int(CloudLayers.render_params(CloudLayers.make(g))["kind"]), kinds[g], g)
	assert_eq(int(CloudLayers.render_params(CloudLayers.make("Ac", {"species": "lenticularis"}))["kind"]), CloudLayers.KIND_LENS)
	var cap := CloudLayers.render_params(CloudLayers.make("Cb", {"species": "capillatus", "mammatus": true}))
	var calv := CloudLayers.render_params(CloudLayers.make("Cb", {"species": "calvus", "mammatus": true}))
	assert_gt(float(cap["anvil"]), 5000.0, "capillatus has an anvil")
	assert_eq(float(calv["anvil"]), 0.0, "calvus - no anvil")
	assert_true((int(cap["flags"]) & CloudLayers.F_MAMMATUS) != 0, "mammatus flag")
	assert_false((int(calv["flags"]) & CloudLayers.F_MAMMATUS) != 0, "no mammatus without an anvil")
	var young := CloudLayers.render_params(CloudLayers.make("Cb", {"life": 0.2}))
	assert_lt(float(young["top"]), float(cap["top"]), "Cb tower grows with life")
	var opac := CloudLayers.render_params(CloudLayers.make("As", {"species": "opacus"}))
	var transl := CloudLayers.render_params(CloudLayers.make("As", {"species": "translucidus"}))
	assert_gt(float(opac["sigma"]), float(transl["sigma"]) * 2.0, "As opacus hides the sun, translucidus does not")
	assert_lt(float(CloudLayers.render_params(CloudLayers.make("Sc", {"species": "undulatus"}))["stretch"]), 1.0, "Sc rolls")
	# лентикулярные стоят на месте, остальные сносит ветром
	assert_eq(CloudLayers.drift_step(CloudLayers.make("Ac", {"species": "lenticularis", "wind_speed": 30.0}), 10.0), Vector2.ZERO)
	var d := CloudLayers.drift_step(CloudLayers.make("Cu", {"wind_dir": 270.0, "wind_speed": 5.0}), 10.0)
	assert_near(d, Vector2(50.0, 0.0), 1e-3, "wind from the west drifts clouds east (+X)")


func test_pack_uniforms() -> void:
	var layers := CloudLayers.preset_layers("thunderstorm")      # Cb, Cu, Ci
	var m := CloudLayers.pack_march(layers, [Vector2(10, 20)])
	var hi := CloudLayers.pack_high(layers, [])
	assert_eq(int(m[1]), 2, "Cb and Cu marched")
	assert_eq(int(hi[1]), 1, "Ci as a 2D layer")
	var arr: PackedVector4Array = m[0]
	assert_eq(arr.size(), CloudLayers.MAX_MARCH * CloudLayers.MARCH_VEC4, "fixed uniform size")
	assert_near(arr[0].x, float(layers[0]["base"]), 1e-3, "A.x - base")
	assert_gt(arr[0].y, arr[0].x, "A.y - top above base")
	assert_eq(int(arr[1].x), CloudLayers.KIND_TOWER, "B.x - kind")
	var off := CloudLayers.seed_offset(int(layers[0]["seed"])) + Vector2(10, 20)
	assert_near(Vector2(arr[2].x, arr[2].y), off, 1e-3, "C.xy - drift + seed offset")
	assert_near(Vector2(arr[2].z, arr[2].w).length(), 1.0, 1e-5, "C.zw - unit wind")
	var many := []
	for i in 9:
		many.append(CloudLayers.make("Sc", {"seed": i}))
	assert_eq(int(CloudLayers.pack_march(many, [])[1]), CloudLayers.MAX_MARCH, "march layers capped")
	var empty := CloudLayers.make("St", {"coverage": 0.0})
	assert_eq(int(CloudLayers.pack_march([empty], [])[1]), 0, "empty layers skipped")


func test_halo_and_summary() -> void:
	assert_gt(CloudLayers.halo_strength(CloudLayers.preset_layers("cs_halo")), 0.5, "Cs veil - halo")
	assert_eq(CloudLayers.halo_strength(CloudLayers.preset_layers("fair")), 0.0, "no halo in fair weather")
	var clear := CloudLayers.summary([])
	assert_eq(float(clear["cover"]), 0.0)
	assert_eq(float(clear["sun_k"]), 1.0)
	var st := CloudLayers.summary(CloudLayers.preset_layers("overcast_st"))
	assert_gt(float(st["cover"]), 0.9, "St overcast covers the sky")
	assert_lt(float(st["sun_k"]), 0.35, "and dims the sun")
	var ns := CloudLayers.summary(CloudLayers.preset_layers("rain_ns"))
	assert_gt(float(ns["storm"]), 0.6, "Ns - dark stormy sky")
	var fair := CloudLayers.summary(CloudLayers.preset_layers("fair"))
	assert_between(float(fair["cover"]), 0.1, 0.6, "fair weather - partly cloudy")
	assert_gt(float(fair["sun_k"]), 0.8, "sun mostly through")
	var ci := CloudLayers.summary(CloudLayers.preset_layers("ci"))
	assert_gt(float(ci["sun_k"]), 0.9, "cirrus barely dims the sun")


func test_hash_range() -> void:
	for i in 200:
		var h := CloudLayers.hash42(Vector2(i * 7.3 - 500.0, i * 3.1 + 17.0))
		for c in [h.x, h.y, h.z, h.w]:
			assert_between(c, 0.0, 1.0)
	assert_eq(CloudLayers.hash42(Vector2(5, 9)), CloudLayers.hash42(Vector2(5 + 4096, 9 - 4096)), "period 4096 cells")


func test_cover_at() -> void:
	assert_eq(CloudLayers.cover_at([], [], 0.0, 0.0), 0.0, "clear")
	var st := CloudLayers.preset_layers("overcast_st")
	var lo := 1.0
	for i in 20:
		lo = minf(lo, CloudLayers.cover_at(st, [], i * 3700.0 - 30000.0, i * 2900.0 - 25000.0))
	assert_gt(lo, 0.85, "St overcast everywhere")
	var fair := CloudLayers.preset_layers("fair")
	var n_clear := 0
	var n_cloud := 0
	var sum := 0.0
	for x in 30:
		for z in 30:
			var c := CloudLayers.cover_at(fair, [], x * 523.0 - 7000.0, z * 611.0 - 9000.0)
			sum += c
			if c < 0.05:
				n_clear += 1
			if c > 0.5:
				n_cloud += 1
	assert_gt(n_clear, 100, "fair weather: blue gaps")
	assert_gt(n_cloud, 50, "and cumulus cells")
	assert_between(sum / 900.0, 0.1, 0.7, "partly cloudy on average")
	# снос: облачность «едет» с ветром
	var l := [CloudLayers.make("Cu", {"coverage": 0.4, "seed": 2})]
	var a := CloudLayers.cover_at(l, [Vector2.ZERO], 1234.0, 567.0)
	var b := CloudLayers.cover_at(l, [Vector2(800.0, 0.0)], 1234.0 + 800.0, 567.0)
	assert_near(a, b, 0.05, "drift moves the pattern")


func test_cell_centers_cb() -> void:
	var cb := CloudLayers.make("Cb", {"coverage": 0.6, "seed": 4})
	var cs := CloudLayers.cell_centers(cb, Vector2.ZERO, Vector2.ZERO, 100000.0)
	assert_gt(cs.size(), 0, "towers within 100 km")
	for c in cs:
		assert_lt(absf((c as Vector2).x), 100000.1)
		assert_gt(CloudLayers.cover_at([cb], [], (c as Vector2).x, (c as Vector2).y), 0.9, "tower centre is covered")
	assert_eq(CloudLayers.cell_centers(CloudLayers.make("St"), Vector2.ZERO, Vector2.ZERO, 5000.0), [], "sheets have no cells")
	var cu := CloudLayers.make("Cu", {"coverage": 0.5})
	var cc := CloudLayers.cell_centers(cu, Vector2.ZERO, Vector2.ZERO, 6000.0)
	assert_gt(cc.size(), 3, "cumulus cells")
	var hits := 0
	for c in cc:
		if CloudLayers.cover_at([cu], [], (c as Vector2).x, (c as Vector2).y) > 0.5:
			hits += 1
	assert_gt(hits, cc.size() * 0.8, "cell centres are cloudy")
