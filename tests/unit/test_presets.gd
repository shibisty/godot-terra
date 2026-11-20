extends "res://tests/framework/test_case.gd"
## TS6b: пресеты — файлы читаются, наследование (поверхности, зоны, ландшафты; списки слоёв и зон — по id), сборка
## ландшафта (поверхности по ссылкам, слои, зоны, переходы), круговая проверка «собрать → в словарь → отличия = 0»,
## сохранение своего ландшафта (только отличия) и чтение обратно; подсказки кистью (мокрее / каменистее / зона).

const N := 257


func test_files_and_inheritance() -> void:
	var p := TerraPresets.shared(true)
	assert_true(p.errors.is_empty(), "no errors: %s" % [p.errors])
	assert_gt(p.surfaces.size(), 19, "≥ 20 surfaces")
	assert_gt(p.zones.size(), 11, "≥ 12 zones")
	assert_gt(p.landscapes.size(), 4, "5 reference landscapes + default")
	var ch := p.resolved("surfaces", "chernozem")
	assert_eq(str(ch["recipe"]), "soil", "inherited recipe")
	assert_near(float(ch["val"]), 0.55, 1e-6, "own value")
	assert_near(float(ch["scale_m"]), 3.0, 1e-6, "inherited scale")
	var fm := p.resolved("zones", "forest_mixed")
	assert_eq(str(fm["layers"]["cover"]["surface"]), "litter_mixed", "override in nested dict")
	assert_near(float(fm["layers"]["cover"]["scale"]), 1.5, 1e-6, "kept parent's nested value")
	assert_eq((fm["curves"] as Array).size(), 5, "curves inherited")
	var tl := p.resolved("landscapes", "taiga_lake")
	var sed = null
	for l in tl["layers"]:
		if l["id"] == "sediment":
			sed = l
	assert_eq(str(sed["surface"]), "gravel", "layer merged by id")
	assert_near(float(sed["noise_scale"]), 25.0, 1e-6, "rest of the layer from parent")
	assert_eq((tl["layers"] as Array).size(), 7, "no duplicates")
	# слияние: словари, списки с id, замена прочих
	var m = TerraPresets.merge({"a": 1, "l": [{"id": "x", "v": 1}], "c": [1, 2]}, {"b": 2, "l": [{"id": "x", "v": 5}, {"id": "y"}], "c": [3]})
	assert_eq(m["a"], 1)
	assert_eq(m["l"][0]["v"], 5)
	assert_eq((m["l"] as Array).size(), 2)
	assert_eq(m["c"], [3])


func test_build_all_landscapes() -> void:
	var p := TerraPresets.shared()
	for e in p.landscape_list():
		var r := p.build(e[0])
		assert_false(r.is_empty(), "build %s" % e[0])
		var lib: TerraSurfaceLibrary = r["library"]
		var zs: TerraZoneSet = r["zone_set"]
		# 14.11: «soil_only» (стенд «Фудзи 2») — один слой, одна зона, одна поверхность; остальные — 7 слоёв
		var one: bool = str(e[0]) == "soil_only"
		var nl := 1 if one else 7
		assert_eq(zs.layers.size(), nl, "%s: %d layers" % [e[0], nl])
		assert_gt(zs.zones.size(), 0 if one else 4, "%s: zones" % e[0])
		assert_lt(lib.count(), 33, "%s: ≤ 32 surfaces" % e[0])
		for z in zs.zones:
			assert_eq(z.layer_scale.size(), nl)
			for s in z.layer_surface:
				assert_lt(s, lib.count(), "%s/%s: surface index in library" % [e[0], z.id])
		# параметры собираются в формат terracore
		var pk := zs.pack(2.0, 0.0)
		var vals := PackedFloat32Array()
		vals.resize(15)
		vals.fill(NAN)
		vals[0] = 5.0
		vals[6] = 8.0
		vals[9] = 0.5
		vals[10] = 8.0
		vals[12] = 50.0
		var res: Dictionary = TerraNative.core().call("zones_point", vals, 0.0, 0.0, pk)
		assert_false(res.is_empty(), "%s: terracore accepts the params" % e[0])
	assert_true(p.errors.is_empty(), "no build errors: %s" % [p.errors])
	# у эталонов свои поверхности
	var t := p.build("tundra_denali")
	var names := (t["library"] as TerraSurfaceLibrary).names()
	assert_true("Тундра осенняя" in names, "tundra carpet")
	assert_true("Лёд" in names, "glacier ice")
	var m := p.build("mongolia_steppe")
	assert_true("Степь (сухая трава)" in (m["library"] as TerraSurfaceLibrary).names())
	var tg := p.build("taiga_lake")
	assert_true("Подстилка хвойная" in (tg["library"] as TerraSurfaceLibrary).names())


func test_roundtrip_and_save_diff() -> void:
	var p := TerraPresets.shared()
	var r := p.build("taiga_lake")
	var d := TerraPresets.landscape_dict(r["zone_set"], r["library"])
	var d2 := TerraPresets.landscape_dict(r["zone_set"], r["library"])
	assert_null(TerraPresets.diff(d, d2), "same → no diff")
	# правка: резкость и смещение одной зоны → в сохранённом только это
	var zs: TerraZoneSet = r["zone_set"]
	zs.sharpness = 7.5
	zs.zones[0].bias = 1.25
	var tmp := TerraPresets.new()
	tmp.surfaces = p.surfaces
	tmp.zones = p.zones
	tmp.landscapes = p.landscapes.duplicate()
	var cur := TerraPresets.landscape_dict(zs, r["library"])
	var b := tmp.build("taiga_lake")
	var dv = TerraPresets.diff(TerraPresets.landscape_dict(b["zone_set"], b["library"]), cur)
	assert_not_null(dv)
	assert_eq((dv as Dictionary).keys().size(), 2, "only transitions and zones differ: %s" % [dv])
	assert_near(float(dv["transitions"]["sharpness"]), 7.5, 1e-6)
	assert_eq((dv["zones"] as Array).size(), 1, "one zone changed")
	# наследник собирается в то же самое
	tmp.landscapes["mine"] = (dv as Dictionary).merged({"extends": "taiga_lake", "name": "Моя тайга"})
	var mb := tmp.build("mine")
	assert_near((mb["zone_set"] as TerraZoneSet).sharpness, 7.5, 1e-6)
	assert_near((mb["zone_set"] as TerraZoneSet).zones[0].bias, 1.25, 1e-6)
	assert_null(TerraPresets.diff(TerraPresets.landscape_dict(mb["zone_set"], mb["library"]), cur), "child = edited")


func test_hint_brush() -> void:
	if not TerraZones.available():
		skip("terracore not loaded")
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 3})
	for z in range(-1, 2):
		for x in range(-1, 2):
			w.mark_dirty(TerraTile.create(0, Vector2i(x, z), N, 10.0))
	var b := TerraBrush.new(w)
	b.radius = 20.0
	b.strength = 1.0
	b.hardness = 0.9
	b.edge_noise = 0.0
	b.op = TerraBrush.Op.HINT_WET
	b.dab(100.0, 100.0, 0.1)
	var h := w.hint_at(100.0, 100.0)
	assert_eq(h & 255, 255, "wet hint full")
	assert_eq((h >> 8) & 255, 128, "rock untouched")
	b.op = TerraBrush.Op.HINT_ZONE
	b.hint_zone = 2
	b.dab(100.0, 100.0, 0.1)
	h = w.hint_at(100.0, 100.0)
	assert_eq((h >> 16) & 255, 3, "zone index + 1")
	assert_eq(h >> 24, 255, "zone strength")
	assert_eq(w.hint_at(300.0, 300.0), TerraTile.HINT_NEUTRAL, "elsewhere neutral")
	# зоны в точке: подсказка зоны 2 даёт ей вес; мокрее → TWI выше
	var s := TerraZoneSet.default_set()
	var pk := s.pack(1.0, -1000.0)
	var vals := PackedFloat32Array()
	vals.resize(15)
	vals.fill(NAN)
	vals[0] = 5.0
	vals[6] = 7.0
	vals[9] = 0.5
	vals[10] = 10.0
	vals[12] = 100.0
	var r0: Dictionary = TerraNative.core().call("zones_point", vals, 0.0, 0.0, pk)
	var r1: Dictionary = TerraNative.core().call("zones_point", vals, 0.0, 0.0, pk, (255 << 24) | (3 << 16) | 0x8080)
	assert_gt((r1["zones"] as PackedFloat32Array)[2], (r0["zones"] as PackedFloat32Array)[2] + 0.3, "zone hint pushes zone 2 (bog)")
	var r2: Dictionary = TerraNative.core().call("zones_point", vals, 0.0, 0.0, pk, 0x80FF)
	assert_gt((int(r2["word"]) >> 20) & 15, (int(r0["word"]) >> 20) & 15, "wetter soil")
	var r3: Dictionary = TerraNative.core().call("zones_point", vals, 0.0, 0.0, pk, 0xFF80)
	assert_lt((r3["layers"] as PackedFloat32Array)[2], (r0["layers"] as PackedFloat32Array)[2] * 0.2, "rocky: soil thin")
	# снимок отмены — байты подсказок; пирамида: родитель видит подсказку
	assert_eq((w.hint_at(100.0, 100.0, 1) >> 16) & 255, 3, "parent level hint")
