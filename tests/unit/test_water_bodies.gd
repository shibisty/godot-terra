extends "res://tests/framework/test_case.gd"
## WT3-WT5: водоёмы - заливка котловины до уровня (стоп на гребне, площадь растёт с уровнем, уровень перелива),
## Priority-Flood и лужи (только в мелких впадинах), река (Маннинг, уровень не растёт вниз по течению, течение вниз по
## рельефу), веса каскадов FFT по разгону, общий запрос воды (море + озеро + река), сохранение узлов в сцене.
## Рельеф - синтетический (мир в памяти, свой генератор-функция).

const Dock := preload("res://addons/terra_water/editor/water_dock.gd")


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


static func _world(f: Callable) -> TerraWorld:
	var w := TerraWorld.create_memory({"n": 65, "spacing": 1.0, "levels": 6})
	var g := FnGen.new()
	g.fn = f
	w.generator = g
	return w


## Кратер: чаша глубиной 6 м, вал ~4 м на r = 60 с вырезом (перевал ~2.4 м) в сторону +x, снаружи - равнина 0.
static func crater(x: float, z: float) -> float:
	var r := sqrt(x * x + z * z)
	var th := atan2(z, x)
	var notch := 1.5 * pow(maxf(cos(th), 0.0), 4.0)
	return -6.0 * exp(-pow(r / 30.0, 2.0)) + (4.0 - notch) * exp(-pow((r - 60.0) / 12.0, 2.0))


## Склон с ямками (лужи) и одной глубокой ямой (не лужа).
static func dimples(x: float, z: float) -> float:
	var h := 0.02 * x
	for c in [Vector2(-6, -5), Vector2(5, 4), Vector2(-4, 7)]:
		h -= 0.15 * exp(-(Vector2(x, z) - c).length_squared() / (1.2 * 1.2))
	h -= 3.0 * exp(-(Vector2(x, z) - Vector2(9, -8)).length_squared() / (2.5 * 2.5))
	return h


## Долина вдоль z: дно поднимается к +z (уклон 1 %), поперёк - корыто; порог-гребень поперёк долины у z = 0.
static func valley(x: float, z: float) -> float:
	return 0.01 * z + 0.004 * x * x + 0.8 * exp(-pow(z / 6.0, 2.0))


func _grid(f: Callable, x0: float, z0: float, step: float, n: int) -> TerraWaterGrid:
	var h := PackedFloat32Array()
	h.resize(n * n)
	for j in n:
		for i in n:
			h[j * n + i] = f.call(x0 + i * step, z0 + j * step)
	return TerraWaterGrid.from_heights(x0, z0, step, n, n, h)


# ---------------- заливка ----------------

func test_flood_fills_bowl_and_stops_at_rim() -> void:
	var g := _grid(crater, -100.0, -100.0, 2.0, 101)
	var seed := g.cell_of(0.0, 0.0)
	var m := TerraWaterFlood.flood(g.h, g.nx, g.nz, seed, 1.5)
	assert_eq(m[g.idx(seed.x, seed.y)], 1, "centre is wet")
	# всё мокрое - ниже уровня, и внутри вала
	var worst := -INF
	var far := 0.0
	for k in m.size():
		if m[k] != 0:
			worst = maxf(worst, g.h[k])
			far = maxf(far, g.point(k % g.nx, k / g.nx).length())
	assert_lt(worst, 1.5, "wet cells are below the level")
	assert_lt(far, 60.0, "water stays inside the rim (%.1f m)" % far)
	var out := g.cell_of(85.0, 0.0)
	assert_lt(g.h[g.idx(out.x, out.y)], 1.5, "outside the rim the plain is lower than the level too")
	assert_eq(m[g.idx(out.x, out.y)], 0, "but it is not flooded (not connected)")
	# уровень выше - площадь больше
	var a1 := TerraWaterFlood.count(m)
	var a2 := TerraWaterFlood.count(TerraWaterFlood.flood(g.h, g.nx, g.nz, seed, 2.2))
	assert_gt(a2, a1, "higher level - larger lake (%d > %d)" % [a2, a1])
	# точка выше уровня - пусто
	assert_eq(TerraWaterFlood.count(TerraWaterFlood.flood(g.h, g.nx, g.nz, seed, -7.0)), 0, "seed above the level")
	# радиус ограничивает
	var a3 := TerraWaterFlood.count(TerraWaterFlood.flood(g.h, g.nx, g.nz, seed, 1.5, 5.0))
	assert_lt(a3, a1, "radius limits the fill")
	assert_lt(float(a3), PI * 6.0 * 6.0, "within the radius")


func test_spill_level_at_the_notch() -> void:
	var g := _grid(crater, -100.0, -100.0, 1.0, 201)
	# точка не на дне: вода сначала стекает к дну
	var sp := TerraWaterFlood.spill_level(g.h, g.nx, g.nz, g.cell_of(-12.0, 9.0))
	assert_false(bool(sp["open"]), "closed basin")
	# перевал - на валу в сторону +x: высота вала там (наибольшая по профилю)
	var crest := -INF
	for r in range(40, 80):
		crest = maxf(crest, crater(float(r), 0.0))
	assert_near(float(sp["level"]), crest, 0.15, "spill level = the notch crest (%.2f vs %.2f)" % [float(sp["level"]), crest])
	var outlet: Vector2i = sp["outlet"]
	assert_gt(g.point(outlet.x, outlet.y).x, 40.0, "outlet is in the notch (+x)")
	assert_near(float(sp["bottom"]), crater(0.0, 0.0), 0.05, "bottom")
	# окно меньше вала - перевал не найден
	var sp2 := TerraWaterFlood.spill_level(g.h, g.nx, g.nz, g.cell_of(0.0, 0.0), 20.0)
	assert_true(bool(sp2["open"]), "radius inside the rim: open")


func test_priority_flood_and_puddles() -> void:
	var g := _grid(dimples, -15.0, -15.0, 0.25, 121)
	var f := TerraWaterFlood.fill_depressions(g.h, g.nx, g.nz)
	var lo := INF
	for k in f.size():
		lo = minf(lo, f[k] - g.h[k])
	assert_gt(lo, -1e-5, "filled surface is never below the ground")
	var deps := TerraWaterFlood.depressions(g.h, g.nx, g.nz, g.step)
	assert_gt(deps.size(), 3, "dimples and the pit are depressions")
	var pl := TerraWaterFlood.puddles(g.h, g.nx, g.nz, g.step, 0.02, 0.6, 60.0, 0.8)
	assert_eq(pl.size(), 3, "three puddles in the small dimples")
	for d in pl:
		var c := Vector2.ZERO
		for k in d["cells"]:
			c += g.point(k % g.nx, k / g.nx)
		c /= float((d["cells"] as PackedInt32Array).size())
		var near := false
		for q in [Vector2(-6, -5), Vector2(5, 4), Vector2(-4, 7)]:
			near = near or c.distance_to(q) < 1.5
		assert_true(near, "puddle at a dimple (%s)" % str(c))
		assert_lt(c.distance_to(Vector2(9, -8)), INF)
		assert_gt(c.distance_to(Vector2(9, -8)), 3.0, "not in the deep pit")
		assert_between(float(d["depth"]), 0.01, 0.2, "shallow")
		for k in d["cells"]:
			assert_lt(g.h[k], float(d["level"]), "wet below the puddle level")
	assert_eq(TerraWaterFlood.puddles(g.h, g.nx, g.nz, g.step, 0.02, 0.6, 60.0, 0.0).size(), 0, "dry weather: none")
	var big := TerraWaterFlood.puddles(g.h, g.nx, g.nz, g.step, 0.02, 5.0, 200.0, 0.8)
	assert_eq(big.size(), 4, "with a larger depth limit the pit is a puddle too")


func test_flow_accum_and_rain_puddles() -> void:
	var g := _grid(dimples, -15.0, -15.0, 0.25, 121)
	var fl := TerraWaterFlood.flow_accum(g.h, g.nx, g.nz, g.step)
	var acc: PackedFloat32Array = fl["acc"]
	var sink: PackedByteArray = fl["sink"]
	var tot := 0.0
	for k in acc.size():
		if sink[k] != 0:
			tot += acc[k]
	assert_near(tot, g.nx * g.nz * g.step * g.step, 0.01, "all rain ends in a sink (conservation)")
	var rl := TerraWaterFlood.puddles_rain(g.h, g.nx, g.nz, g.step, 0.02, 5.0, 200.0, 0.0, 0.8, fl)
	assert_eq(rl.size(), 0, "no rain - no puddles")
	var a := TerraWaterFlood.puddles_rain(g.h, g.nx, g.nz, g.step, 0.02, 5.0, 200.0, 0.004, 0.8, fl)
	var b := TerraWaterFlood.puddles_rain(g.h, g.nx, g.nz, g.step, 0.02, 5.0, 200.0, 0.03, 0.8, fl)
	assert_gt(a.size(), 0, "light rain fills something")
	assert_gt(b.size(), 0, "heavy rain fills something")
	var va := 0.0
	var vb := 0.0
	for d in a:
		va += float(d["vf"])
		assert_gt(float(d["catch"]), 0.0, "catchment")
	for d in b:
		vb += float(d["vf"])
	assert_gt(vb, va, "more rain - fuller puddles")
	var full := true
	for d in b:
		full = full and float(d["vf"]) >= 0.999
	var lvl_a := 0.0
	var lvl_b := 0.0
	for d in a:
		lvl_a += float(d["depth"])
	for d in b:
		lvl_b += float(d["depth"])
	assert_gt(lvl_b, lvl_a, "deeper water after more rain")
	var bl := TerraWaterFlood.box_blur(g.h, g.nx, g.nz, 3)
	assert_eq(bl.size(), g.h.size(), "blur size")


func test_mesh_arrays_cover_mask() -> void:
	var g := _grid(crater, -100.0, -100.0, 4.0, 51)
	var m := TerraWaterFlood.flood(g.h, g.nx, g.nz, g.cell_of(0, 0), 1.0)
	var arr := TerraWaterFlood.mesh_arrays(g, m, 1.0)
	assert_eq(arr.size(), Mesh.ARRAY_MAX)
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var c: PackedColorArray = arr[Mesh.ARRAY_COLOR]
	assert_gt(v.size(), TerraWaterFlood.count(m), "wet points + a ring under the shore")
	for i in v.size():
		assert_near(v[i].y, 1.0, 1e-6)
	var dmax := 0.0
	for col in c:
		dmax = maxf(dmax, col.r)
	assert_near(dmax, 1.0 - crater(0, 0), 0.05, "vertex colour r = depth")
	assert_eq((arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() % 3, 0)
	assert_eq(TerraWaterFlood.mesh_arrays(g, _empty(m.size()), 1.0).size(), 0, "no water - no mesh")


func _empty(n: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(n)
	return b


# ---------------- узлы ----------------

func test_lake_node_floods_world_and_level_grows() -> void:
	var w := _world(crater)
	var lake := TerraLake.new()
	lake.world_override = w
	lake.radius = 90.0
	lake.cell = 2.0
	add_child(lake)
	lake.position = Vector3(-5.0, 0.0, 3.0)
	lake.level = 1.0
	lake.rebuild_now()
	var a1 := lake.area()
	assert_gt(a1, 1000.0, "lake has area (%.0f m2)" % a1)
	assert_not_null(lake.mesh_instance(), "water mesh")
	assert_not_null(lake.mesh_instance().mesh)
	assert_eq(lake.get_child_count(), 0, "mesh node is internal")
	assert_gt(lake.mean_depth(), 0.5)
	assert_true(lake.is_wet_at(0.0, 0.0))
	assert_false(lake.is_wet_at(80.0, 0.0), "outside the rim - dry")
	lake.level = 2.0
	lake.rebuild_now()
	assert_gt(lake.area(), a1 * 1.1, "raising the level grows the lake")
	var lv := lake.fill_to_spill()
	assert_between(lv, 2.0, 2.6, "fill to the notch")
	lake.rebuild_now()
	var fx := lake.fetch_m(Vector2(1, 0))
	assert_between(fx, 60.0, 140.0, "fetch ~ lake width (%.0f m)" % fx)
	lake.queue_free()
	await frames(1)


func test_river_levels_monotone_and_manning() -> void:
	# Маннинг: найденная глубина даёт заданный расход, разумная величина
	var d := TerraWaterChannel.manning_depth(10.0, 8.0, 0.01, 0.035)
	assert_near(TerraWaterChannel.manning_q(d, 8.0, 0.01, 0.035), 10.0, 0.01, "Q(d) = Q")
	assert_between(d, 0.4, 1.0, "normal depth %.2f m" % d)
	assert_gt(TerraWaterChannel.manning_depth(10.0, 8.0, 0.001), d, "flatter - deeper")
	assert_gt(TerraWaterChannel.manning_depth(40.0, 8.0, 0.01), d, "more water - deeper")
	assert_lt(TerraWaterChannel.manning_depth(10.0, 20.0, 0.01), d, "wider - shallower")
	var w := _world(valley)
	var r := TerraRiver.new()
	r.world_override = w
	r.width = 6.0
	r.discharge = 8.0
	r.points = PackedVector3Array([Vector3(0, 0, -100), Vector3(0, 0, 0), Vector3(3, 0, 100)])
	add_child(r)
	r.rebuild_now()
	assert_gt(r.st_p.size(), 20, "stations")
	assert_true(bool(r.stats["reversed"]), "flows downhill: from +z to -z")
	assert_gt(r.st_p[0].y, r.st_p[r.st_p.size() - 1].y, "first station is upstream (+z)")
	var bad := 0
	for i in r.st_level.size() - 1:
		if r.st_level[i + 1] > r.st_level[i] + 1e-5:
			bad += 1
	assert_eq(bad, 0, "level never rises downstream")
	for i in r.st_level.size():
		assert_gt(r.st_level[i], r.st_bed[i], "water above the bed")
	# за порогом (z > 0, выше по течению) вода стоит не ниже гребня
	var crest := valley(0.0, 0.0)
	var up := r.level_near(0.5, 5.0)
	assert_gt(up, crest - 0.01, "pond behind the sill (%.2f >= %.2f)" % [up, crest])
	assert_gt(float(r.stats["drop"]), 1.0, "falls along the valley")
	var q := r.water_at(Vector3(0.2, 0.0, -50.0))
	assert_eq(q.get("kind", ""), "river")
	assert_lt((q["flow"] as Vector3).z, -0.1, "flow goes downhill (-z)")
	var q_edge := r.water_at(Vector3(2.6, 0.0, -50.0))
	if not q_edge.is_empty():
		assert_lt((q_edge["flow"] as Vector3).length(), (q["flow"] as Vector3).length(), "slower near the bank")
	assert_true(r.water_at(Vector3(30.0, 0.0, -50.0)).is_empty(), "far from the channel - dry")
	assert_not_null(r.mesh_instance())
	r.queue_free()
	await frames(1)


func test_puddles_node() -> void:
	var w := _world(dimples)
	var p := TerraPuddles.new()
	p.world_override = w
	p.size = Vector2(30, 30)
	p.cell = 0.25
	p.fill = 0.8
	add_child(p)
	p.rebuild_now()
	assert_eq(p.list.size(), 3, "three puddles")
	var hit := p.water_at(Vector3(-6.0, 0.0, -5.0))
	assert_eq(hit.get("kind", ""), "puddle")
	assert_between(float(hit["depth"]), 0.005, 0.2)
	assert_true(p.water_at(Vector3(9.0, 0.0, -8.0)).is_empty(), "deep pit is not a puddle")
	p.fill = 0.0
	p.rebuild_now()
	assert_eq(p.list.size(), 0, "no rain - no puddles")
	assert_null(p.mesh_instance().mesh if p.mesh_instance() else null)
	p.queue_free()
	await frames(1)


func test_cascade_weights_by_fetch() -> void:
	var o := TerraOcean.new()
	o.beaufort = 5.0
	add_child(o)
	var pond := TerraWater.cascade_weights(o, 0.1, 3.0)
	var lake := TerraWater.cascade_weights(o, 5.0, 20.0)
	assert_lt(pond.x, 0.05, "pond: no long waves (c0 %.3f)" % pond.x)
	assert_lt(pond.y, 0.3, "pond: almost no c1 (%.3f)" % pond.y)
	assert_gt(pond.z, 0.0, "pond: short waves")
	assert_gt(lake.y, pond.y, "bigger fetch - longer waves")
	assert_gt(lake.z, pond.z * 0.99)
	assert_near(pond.w, 1.0, 1e-3, "ripples follow the wind")
	var shelter := TerraWater.cascade_weights(o, 0.1, 3.0, 0.3)
	assert_lt(shelter.z, pond.z, "sheltered - calmer")
	assert_lt(shelter.w, 1.0)
	assert_lt(TerraWater.inland_hs(o.wind_speed(), 0.2, 2.0), 0.3, "small pond Hs")
	assert_gt(TerraWater.inland_hs(o.wind_speed(), 20.0, 30.0), TerraWater.inland_hs(o.wind_speed(), 0.2, 2.0))
	o.beaufort = 0.0
	var calm := TerraWater.cascade_weights(o, 5.0, 20.0)
	assert_lt(calm.z, 0.01, "calm: no waves")
	o.free()


func test_query_combines_ocean_lake_river() -> void:
	var o := TerraOcean.new()
	add_child(o)
	o.sea_level = 0.0
	var w := _world(crater)
	var lake := TerraLake.new()
	lake.world_override = w
	lake.radius = 90.0
	lake.cell = 2.0
	add_child(lake)
	lake.level = 1.5
	lake.rebuild_now()
	var q := TerraWater.query(Vector3(0.0, 10.0, 0.0))
	assert_eq(q["kind"], "lake", "lake above the sea wins")
	assert_near(float(q["level"]), 1.5, 1e-5)
	assert_near(float(q["depth"]), 1.5 - crater(0, 0), 0.1)
	assert_eq(q["body"], lake)
	assert_eq(q["preset"], lake.preset)
	var q2 := TerraWater.query(Vector3(500.0, 0.0, 500.0))
	assert_eq(q2["kind"], "ocean", "elsewhere - the sea")
	assert_near(float(q2["level"]), 0.0, 1e-6)
	o.draw_sea = false
	assert_eq(TerraWater.query(Vector3(500.0, 0.0, 500.0))["kind"], "none", "weather-only ocean is not water")
	assert_eq(TerraWater.wave_source(), o, "but it is the wave source")
	lake.visible = false
	assert_eq(TerraWater.query(Vector3(0.0, 0.0, 0.0))["kind"], "none", "hidden body - no water")
	lake.visible = true
	var r := TerraRiver.new()
	r.world_override = _world(func(x: float, z: float) -> float: return valley(x - 300.0, z))
	r.width = 6.0
	r.discharge = 8.0
	r.points = PackedVector3Array([Vector3(300, 0, -100), Vector3(300, 0, 100)])
	add_child(r)
	r.rebuild_now()
	var q3 := TerraWater.query(Vector3(300.0, 0.0, 40.0))
	assert_eq(q3["kind"], "river")
	assert_gt((q3["flow"] as Vector3).length(), 0.1, "river flow")
	assert_has(TerraWater.bodies(), r)
	lake.free()
	r.free()
	assert_false(TerraWater.bodies().has(r), "freed bodies leave the registry")
	o.free()


func test_hidden_wave_source_not_current() -> void:
	var h := TerraOcean.new()
	h.hidden_source = true
	add_child(h)
	assert_null(TerraOcean.current(), "hidden wave source is not the sea")
	h.free()


func test_nodes_save_and_load() -> void:
	var root := Node3D.new()
	root.name = "Root"
	add_child(root)
	var lake := TerraLake.new()
	lake.name = "Lake"
	lake.level = 3.25
	lake.radius = 70.0
	lake.preset = "baikal"
	lake.wind_k = 0.5
	root.add_child(lake)
	lake.owner = root
	var r := TerraRiver.new()
	r.name = "River"
	r.width = 12.0
	r.discharge = 55.0
	r.manning = 0.045
	root.add_child(r)
	r.owner = root
	r.ensure_path(PackedVector3Array([Vector3(0, 0, 0), Vector3(50, 0, 10), Vector3(100, 0, -5)]))
	var pd := TerraPuddles.new()
	pd.name = "Puddles"
	pd.size = Vector2(22, 18)
	pd.fill = 0.4
	pd.rain = 0.6
	root.add_child(pd)
	pd.owner = root
	var ps := PackedScene.new()
	assert_eq(ps.pack(root), OK)
	var r2: Node3D = ps.instantiate()
	add_child(r2)
	var l2 := r2.get_node("Lake") as TerraLake
	assert_not_null(l2)
	assert_near(l2.level, 3.25, 1e-6)
	assert_near(l2.radius, 70.0, 1e-6)
	assert_eq(l2.preset, "baikal")
	assert_near(l2.wind_k, 0.5, 1e-6)
	assert_eq(l2.get_child_count(), 0, "no saved internal nodes")
	var rv := r2.get_node("River") as TerraRiver
	assert_near(rv.width, 12.0, 1e-6)
	assert_near(rv.discharge, 55.0, 1e-6)
	assert_eq(rv.preset, "desna")
	assert_not_null(rv.path(), "Path3D saved")
	assert_eq(rv.path().curve.point_count, 3)
	var p2 := r2.get_node("Puddles") as TerraPuddles
	assert_eq(p2.size, Vector2(22, 18))
	assert_near(p2.fill, 0.4, 1e-6)
	assert_near(p2.rain, 0.6, 1e-6)
	root.queue_free()
	r2.queue_free()
	await frames(2)


func test_dock_bodies_section() -> void:
	var d = Dock.new()
	add_child(d)
	var root := Node3D.new()
	add_child(root)
	d.bodies_root = root
	var lake: TerraLake = d.add_lake(Vector3(1, 0, 2))
	assert_not_null(lake, "lake created")
	assert_eq(lake.get_parent(), root)
	var rv: TerraRiver = d.add_river(Vector3(10, 0, 10))
	assert_not_null(rv.path(), "river has a Path3D to edit")
	var pd: TerraPuddles = d.add_puddles(Vector3(0, 0, 0))
	assert_not_null(pd)
	d.refresh_bodies()
	assert_eq(d.body_count(), 3, "list of bodies")
	d.bind_body(lake)
	assert_eq(d.body_slider_label("level"), "Уровень, м", "static heading")
	d.body_rows["level"].value = 4.5
	assert_near(lake.level, 4.5, 1e-6, "slider -> level")
	var vl: Label = d.body_value_label("level")
	assert_gt(vl.custom_minimum_size.x, 40.0, "fixed-width value field")
	assert_eq(vl.text, "4.50")
	d.set_body_preset("baikal")
	assert_eq(lake.preset, "baikal", "preset picked")
	d.queue_free()
	root.queue_free()
	await frames(2)


func test_rain_puddles_by_soil_class() -> void:
	var g := _grid(dimples, -15.0, -15.0, 0.25, 121)
	var fl := TerraWaterFlood.flow_accum(g.h, g.nx, g.nz, g.step)
	var pk := [Vector3(0.8, 140.0, 0.5), Vector3(0.5, 60.0, 0.2), Vector3(0.05, 0.0, 0.0)]
	var tight := TerraWaterFlood.puddles_rain(g.h, g.nx, g.nz, g.step, 0.02, 5.0, 200.0, 0.025, 0.8, fl, pk,
			func(_p: Vector2) -> float: return 0.0, g.x0, g.z0)
	var open := TerraWaterFlood.puddles_rain(g.h, g.nx, g.nz, g.step, 0.02, 5.0, 200.0, 0.025, 0.8, fl, pk,
			func(_p: Vector2) -> float: return 1.0, g.x0, g.z0)
	assert_gt(tight.size(), 0, "tight soil: puddles stand")
	var vt := 0.0
	var vo := 0.0
	for d in tight:
		vt += float(d["vf"])
		assert_near(float(d["bloom"]), 0.5, 1e-5, "bloom of the tight-soil class")
		assert_near(float(d["age"]), 140.0, 1e-3, "age of the tight-soil class")
	for d in open:
		vo += float(d["vf"])
	assert_gt(vt, vo, "water stays on tight soil and goes into open soil")
	var q := PackedVector2Array()
	q.resize(g.nx * g.nz)
	var m := TerraWaterFlood.flood(g.h, g.nx, g.nz, g.cell_of(9.0, -8.0), -0.5)
	var arr := TerraWaterFlood.mesh_arrays(g, m, 0.0, PackedFloat32Array(), q)
	if arr.size() == Mesh.ARRAY_MAX and arr[Mesh.ARRAY_VERTEX] != null:
		assert_eq((arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array).size(), (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size(), "quality UV per vertex")
