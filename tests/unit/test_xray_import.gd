extends "res://tests/framework/test_case.gd"
## Перенос уровня X-Ray (TerraXrayImport): высоты и классы поверхностей в тайлы уровня 0 (с переходом через край
## тайла), края — продолжение, библиотека по классам; плиты лаборатории (бесшовность — в test_materials).

const PREP := "user://test_xray_prep"
const WORLD := "user://test_xray_world"


func _rm(d: String) -> void:
	var da := DirAccess.open(d)
	if da == null:
		return
	for sub in da.get_directories():
		_rm(d.path_join(sub))
	for f in da.get_files():
		da.remove(f)
	DirAccess.remove_absolute(d)


func _make_prep(W: int, H: int, gx0: int, gz0: int) -> void:
	_rm(PREP)
	DirAccess.make_dir_recursive_absolute(PREP)
	var hs := PackedFloat32Array()
	var cs := PackedInt32Array()
	for j in H:
		for i in W:
			hs.append(0.25 * i - 0.1 * j)
			cs.append(TerraControl.encode((i / 100) % 3, 4, 128 if j > H / 2 else 0))
	var f := FileAccess.open(PREP.path_join("height.r32"), FileAccess.WRITE)
	f.store_buffer(hs.to_byte_array())
	f.close()
	f = FileAccess.open(PREP.path_join("control.u32"), FileAccess.WRITE)
	f.store_buffer(cs.to_byte_array())
	f.close()
	var meta := {"source": "xray", "level": "test", "w": W, "h": H, "cell": 1.0, "gx0": gx0, "gz0": gz0,
		"water_level": -1.5, "classes": [{"id": "earth", "surface": "soil", "name": "Земля"},
			{"id": "sand", "surface": "beach_sand", "name": "Песок"}, {"id": "grass", "surface": "turf", "name": "Трава"},
			{"id": "cracked", "surface": "clay", "name": "Трещины"}, {"id": "asphalt", "surface": "asphalt", "name": "Асфальт"}]}
	f = FileAccess.open(PREP.path_join("level.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(meta))
	f.close()


func test_import_heights_control_and_library() -> void:
	var W := 300
	var H := 200
	var gx0 := -130
	var gz0 := -70
	_make_prep(W, H, gx0, gz0)
	_rm(WORLD)
	var r := TerraXrayImport.import_level(PREP, WORLD, 6)
	assert_false(r.has("error"), str(r.get("error", "")))
	# тайлы 256: x -130..169 -> тайлы −1, 0; z −70..129 -> −1, 0
	assert_eq(int(r["tiles"]), 4, "tiles L0")
	var w := TerraWorld.open(WORLD)
	assert_not_null(w)
	assert_eq(w.generator, null, "no generator")
	assert_eq(float(w.meta.get("water_level")), -1.5)
	for p in [Vector2i(0, 0), Vector2i(10, 5), Vector2i(255, 190), Vector2i(299, 199), Vector2i(126, 69)]:
		var x := float(gx0 + p.x)
		var z := float(gz0 + p.y)
		assert_near(w.height_at(x, z, 0, -1, true), 0.25 * p.x - 0.1 * p.y, 0.002, "height %s" % p)
		var c := w.control_at(x, z)
		assert_eq(TerraControl.base(c), (p.x / 100) % 3, "base %s" % p)
		assert_eq(TerraControl.overlay(c), 4, "overlay %s" % p)
	# за краем уровня — продолжение крайнего отсчёта (без NaN и обрыва)
	assert_near(w.height_at(float(gx0 + W + 20), float(gz0), 0, -1, true), 0.25 * (W - 1), 0.002, "clamped edge")
	# пирамида: грубый уровень есть
	assert_false(is_nan(w.height_at(0.0, 0.0, 3, -1, true)), "pyramid")
	var lib := TerraXrayImport.library(TerraXrayImport.read_meta(PREP))
	assert_eq(lib.count(), 5)
	assert_eq(lib.surfaces[4].lab_material(), "asphalt_old")
	# второй импорт в тот же мир — отказ, а не перезапись
	assert_true(TerraXrayImport.import_level(PREP, WORLD).has("error"), "no overwrite")
	_rm(WORLD)
	_rm(PREP)


func test_slabs_op() -> void:
	if not TerraMaterialLab.available():
		return
	var rec := TerraMaterialLab.recipe("concrete_plates")
	assert_false(rec.is_empty())
	var lab := TerraMaterialLab.new()
	assert_true(lab.bake(rec, 128))
	# швы: на краю тайла (шов) ниже, чем в середине плиты
	var t: Dictionary = lab.tiles[0]
	var hgt: PackedFloat32Array = t["height"]
	var S := int(sqrt(hgt.size()))
	var g := (S - 128) / 2
	var edge := 0.0
	var mid := 0.0
	for j in range(g, g + 128):
		edge += hgt[j * S + g]
		mid += hgt[j * S + g + 10]
	assert_lt(edge / 128.0, mid / 128.0 - 0.005, "seam at tile edge is lower")
