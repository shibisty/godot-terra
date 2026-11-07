extends "res://tests/framework/test_case.gd"
## WT1/WT5: карта воды по тайлам (TerraWaterMap) - из растров водоёмов (озеро, река), уровень «с берегом», выборка в
## точке и запрос воды по карте; зоны TS6a по высоте над местной водой (C++ compute_zones, задание [6]); места
## обитания растений по местному уровню (TerraTerrain.water_level_at).

const N := 257


## Генератор высот по функции f(x, z) (мир, м).
class FnGen extends TerraGenerator:
	var fn: Callable

	func heights(gx0: int, gz0: int, n: int, spacing: float) -> PackedFloat32Array:
		var h := PackedFloat32Array()
		h.resize(n * n)
		for j in n:
			for i in n:
				h[j * n + i] = fn.call(float(gx0 + i) * spacing, float(gz0 + j) * spacing)
		return h


## Чаша глубиной 6 м на равнине 0 (вал до 4 м на r = 60).
static func crater(x: float, z: float) -> float:
	var r := sqrt(x * x + z * z)
	return -6.0 * exp(-pow(r / 30.0, 2.0)) + 4.0 * exp(-pow((r - 60.0) / 12.0, 2.0))


static func _world(f: Callable) -> TerraWorld:
	var w := TerraWorld.create_memory({"n": N, "spacing": 1.0, "levels": 6})
	var g := FnGen.new()
	g.fn = f
	w.generator = g
	return w


func test_extend_shore() -> void:
	var n := 9
	var lv := PackedFloat32Array()
	lv.resize(n * n)
	lv.fill(NAN)
	lv[4 * n + 4] = 2.0
	var s := TerraWaterMap.extend_shore(lv, n, 2)
	assert_eq(s[4 * n + 4], 2.0)
	assert_eq(s[4 * n + 6], 2.0, "two samples away - shore")
	assert_true(is_nan(s[4 * n + 7]), "three samples away - nothing")
	assert_true(is_nan(lv[4 * n + 6]), "source not modified")


func test_river_raster_along_axis() -> void:
	var p := PackedVector2Array([Vector2(0, 0), Vector2(0, 50), Vector2(0, 100)])
	var tg := PackedVector2Array([Vector2(0, 1), Vector2(0, 1), Vector2(0, 1)])
	var lv := PackedFloat32Array([5.0, 4.5, 4.0])
	var w := PackedFloat32Array([4.0, 4.0, 4.0])
	var sp := PackedFloat32Array([1.0, 1.5, 2.0])
	var r := TerraWaterMap.river_raster(p, tg, lv, w, w, sp, 1.0)
	var st: float = r["step"]
	var at := func(x: float, z: float) -> int:
		return roundi((z - float(r["z0"])) / st) * int(r["nx"]) + roundi((x - float(r["x0"])) / st)
	var k: int = at.call(0.0, 50.0)
	assert_near((r["level"] as PackedFloat32Array)[k], 4.5, 0.05, "level on the axis")
	assert_gt((r["fz"] as PackedFloat32Array)[k], 1.0, "flow down the axis")
	assert_true(is_nan((r["level"] as PackedFloat32Array)[at.call(6.0, 50.0)]), "beyond the width - dry")
	assert_false(is_nan((r["level"] as PackedFloat32Array)[at.call(3.0, 50.0)]), "inside the width - water")


func _lake_map() -> Array:
	var w := _world(crater)
	var lake := TerraLake.new()
	lake.world_override = w
	lake.radius = 90.0
	lake.cell = 1.0
	add_child(lake)
	lake.level = 1.5
	lake.rebuild_now()
	var m := TerraWaterMap.new()
	m.world = w
	m.refresh_now([lake])
	return [w, lake, m]


func test_map_from_lake() -> void:
	var a := _lake_map()
	var w: TerraWorld = a[0]
	var lake: TerraLake = a[1]
	var m: TerraWaterMap = a[2]
	assert_false(lake.water_raster().is_empty(), "lake gives a raster")
	assert_gt(m.tiles.size(), 0, "map tiles built")
	var s := m.sample(0.0, 0.0)
	assert_false(s.is_empty(), "water at the centre")
	assert_near(float(s["level"]), 1.5, 1e-4)
	assert_eq(s["body"], lake)
	assert_true(m.sample(300.0, 300.0).is_empty(), "no water far away")
	# урез: первая сухая точка по лучу; в 4 м за ним уровень «с берегом» - тот же, в 30 м - нет
	var r := 0.0
	while r < 80.0 and crater(r, 0.0) < 1.5:
		r += 0.5
	assert_true(m.sample(r + 1.0, 0.0).is_empty(), "dry beyond the shore line")
	assert_near(m.shore_level(r + 4.0, 0.0), 1.5, 1e-4, "shore band above the water")
	assert_true(is_nan(m.shore_level(r + 30.0, 0.0)), "no shore far from the water")
	# тайлы грубее тоже есть (дальний рельеф видит воду)
	var coarse := false
	for k in m.tiles:
		if TerraWorld.key_level(k) >= 2:
			coarse = true
	assert_true(coarse, "coarser levels too")
	# массив тайла для рендера: тайл без воды - весь NaN
	var t := w.get_tile(0, 5, 5, true)
	var arr := m.tile_shore(t)
	assert_eq(arr.size(), N * N)
	assert_true(is_nan(arr[0]))
	lake.free()


func test_map_changed_signal_and_rebuild() -> void:
	var a := _lake_map()
	var lake: TerraLake = a[1]
	var m: TerraWaterMap = a[2]
	var got := []
	m.map_changed.connect(func(keys: Array): got.append_array(keys))
	lake.level = 2.0
	lake.rebuild_now()
	m.refresh_now([lake])
	assert_gt(got.size(), 0, "rebuilt tiles reported")
	assert_near(float(m.sample(0.0, 0.0)["level"]), 2.0, 1e-4, "new level")
	got.clear()
	m.refresh_now([lake])
	assert_eq(got.size(), 0, "nothing changed - no rebuild")
	lake.free()


func test_zones_use_local_water() -> void:
	if not TerraZones.available():
		skip("terracore compute_zones not loaded")
		return
	var c = TerraNative.core()
	if c == null or not str(c.call("version")).begins_with("terracore 0.5") or str(c.call("version")) < "terracore 0.51":
		skip("terracore < 0.51 (zones without local water)")
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 3})
	for z in range(-1, 2):
		for x in range(-1, 2):
			var t := TerraTile.create(0, Vector2i(x, z), N, 0.0)
			t.heights.fill(5.0)
			w.mark_dirty(t)
	var aw: int = TerraZoneSet.F["above_water"]
	var s := TerraZoneSet.new()
	s.level = 0
	s.extra_levels = 0
	s.min_patch = 0.0
	s.sharpness = 6.0
	s.layers = [TerraLayer.make("Порода", 4, 100.0, 0.1, 0.0, 50.0, [])]
	s.zones = [
		TerraZone.make("Суша", Color.GREEN, 0.0, [TerraFieldCurve.above(aw, -0.5, 0.5)]),
		TerraZone.make("Дно водоёма", Color.BLUE, 0.0, [TerraFieldCurve.below(aw, -0.5, 0.5)]),
	]
	var f := TerraFields.new(w)
	f._margin_override = 1
	var zz := TerraZones.new(w, f)
	zz.set_rules(s, -100000.0)
	var e = zz.compute_now(0, 0, 0)
	assert_eq((e[1] as PackedInt32Array)[128 * N + 128] & 255, 0, "no local water - land")
	# пруд: уровень 7 м в квадрате 60..200 тайла (0, 0)
	var lv := PackedFloat32Array()
	lv.resize(N * N)
	lv.fill(NAN)
	for j in range(60, 200):
		for i in range(60, 200):
			lv[j * N + i] = 7.0
	var key0 := TerraWorld.make_key(0, 0, 0)
	zz.water_source = func(k: int) -> PackedFloat32Array: return lv if k == key0 else PackedFloat32Array()
	zz._cache.clear()
	e = zz.compute_now(0, 0, 0)
	var info: PackedInt32Array = e[1]
	assert_eq(info[128 * N + 128] & 255, 1, "under the pond - bottom zone")
	assert_eq(info[20 * N + 20] & 255, 0, "outside the pond - land")


func test_terrain_water_level_at() -> void:
	var t := TerraTerrain.new()
	t.water_level = -3.0
	assert_eq(t.water_level_at(0.0, 0.0), -3.0, "no map - the sea level")
	t.set_water_map(Callable(), Callable(), func(x: float, _z: float) -> float: return 2.0 if x < 10.0 else NAN)
	assert_eq(t.water_level_at(0.0, 0.0), 2.0, "pond - its level")
	assert_eq(t.water_level_at(50.0, 0.0), -3.0, "elsewhere - the sea")
	assert_true(is_nan(TerraForest.habitat_place("land", 1.0, t.water_level_at(0.0, 0.0)).x), "land plant not under the pond")
	t.free()
