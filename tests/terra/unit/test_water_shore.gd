extends "res://tests/terra/framework/test_case.gd"
## Берег (terra_shore.gdshaderinc, TerraShoreLink): земля рисует накат по тем же часам, что вода моря, - набеги из
## упакованных срезов сходятся с SurfZone.swash; высота, выше которой сухо; что море передаёт рельефу.

var _sz: SurfZone = null


## Ровный пляж 1:25, урез при x = 0, море - к +x, волны на берег: ветровое море 1.2 м и зыбь.
func _zone() -> SurfZone:
	if _sz != null:
		return _sz
	var depth := func(x: float, _z: float) -> float: return clampf(x * 0.04, -20.0, 40.0)
	var ws := []
	for w in [[1.2, 5.0], [0.6, 9.0]]:
		ws.append({"h0": w[0], "t": w[1], "l0": 9.81 * w[1] * w[1] / TAU, "dir": Vector2(-1.0, 0.0), "sea": 40.0})
	var r := SurfZone.compute(depth, Vector2(20.0, 0.0), ws)
	_sz = SurfZone.new()
	_sz.sections = r["sections"]
	_sz.section_count = r["count"]
	_sz.map = r["map"]
	_sz.map_rect = r["map_rect"]
	return _sz


func test_ground_runs_with_the_sea() -> void:
	var sz := _zone()
	assert_gt(sz.section_count, 50, "линия прибоя есть")
	var n := sz.section_count
	var f := TerraShoreLink.pack(sz.sections, n, SurfZone.record()["recs"])
	# вода моря есть в точке на высоте g тогда же, когда кромка набега земли выше g
	var checked := 0
	var bad := 0
	var wet := 0
	for z in [-40.0, 0.0, 30.0]:
		var g := 0.05
		var p := Vector2(-g / 0.04, z)
		for k in 200:
			var t := 100.0 + k * 0.173
			var sea := sz.swash(p, t, g).x > 1e-3
			var fr := 0.0
			for c in 2:
				var u := sz._map_u(p, c)
				if u > 0.5:
					fr = maxf(fr, TerraShoreLink.front(f, n, clampi(int(roundf(u - 1.0)), 0, n - 1), t).x)
			checked += 1
			wet += 1 if sea else 0
			if sea != (fr > g):
				bad += 1
	assert_gt(wet, 60, "набеги были")
	# у самых границ набега - слой тоньше порога и соседний срез: не больше 6 % моментов
	assert_lt(float(bad) / checked, 0.06, "земля и море расходятся в %d из %d" % [bad, checked])


func test_reach_covers_runup() -> void:
	var sz := _zone()
	var n := sz.section_count
	var f := TerraShoreLink.pack(sz.sections, n, SurfZone.record()["recs"])
	var r := TerraShoreLink.reach(f, n, Vector4(0.0, 4.0, 0.0, 0.0))
	var top := 0.0
	for i in range(0, n, 7):
		for k in 60:
			top = maxf(top, TerraShoreLink.front(f, n, i, k * 1.3).y)
	assert_gt(top, 0.1)
	assert_gt(r, top * (1.0 + TerraShoreLink.TONGUE), "языки не режутся по высоте")
	assert_lt(r, 6.0)
	# тихий берег: сантиметры, шторм не поднимает его без предела
	assert_lt(TerraShoreLink.reach(PackedFloat32Array(), 0, TerraShoreLink.calm_of(0.1, 2.0)), 0.6)
	assert_near(TerraShoreLink.calm_of(8.0, 12.0).x, 0.25, 1e-6)


## Карта срезов доходит до верха мокрого: иначе сырость кончалась ломаной по краю карты.
func test_map_reaches_wet_band() -> void:
	var sz := _zone()
	for z in [-30.0, 10.0]:
		var i := 0
		while sz._map_u(Vector2(-float(i), z), 0) > 0.5 and i < 200:
			i += 1
		var f := TerraShoreLink.pack(sz.sections, sz.section_count, SurfZone.record()["recs"])
		var run := SurfZone.runup(f[2], f[0], f[3])
		assert_gt(float(i), run * (1.0 + TerraShoreLink.TONGUE) / f[3], "карта на %d м от уреза, взбег %.2f м" % [i, run])


## Имена параметров - униформы шейдеров земли; рельеф отдаёт их рендеру, пусто - прежняя полоса.
func test_params_are_uniforms() -> void:
	var names := {}
	for p in ["terra_land", "terra_voxel"]:
		names.clear()
		var sh: Shader = load("res://addons/terra/shaders/%s.gdshader" % p)
		for u in sh.get_shader_uniform_list():
			names[StringName(u["name"])] = true
		for k in ["time", "calm", "reach", "surf", "sec", "map", "rect", "tile", "wave", "foam_tex", "on"]:
			assert_true(names.has(StringName("terra_shore_" + k)), "%s: terra_shore_%s" % [p, k])
	var o := TerraOcean.new()
	var pr := TerraShoreLink.new().params(o)
	for k in pr:
		assert_true(names.has(k), "параметр %s есть в шейдере" % k)
	assert_false(pr[&"terra_shore_surf"], "прибоя нет - только плеск")
	o.free()
	var t := TerraTerrain.new()
	t.renderer = TerraRenderer.new()
	t.set_shore(pr)
	assert_eq(t.renderer.shore.size(), pr.size())
	t.set_shore({})
	assert_true(t.renderer.shore.is_empty())
	t.renderer.free()
	t.free()


func test_zz_cleanup() -> void:
	if _sz != null:
		_sz.free()
		_sz = null
	assert_true(true)


## Полоса прибоя и карта срезов кончаются не раньше, чем накат: на пляже положе дна - по самой земле (кадр ПК 01.01).
func test_strip_reaches_real_runup() -> void:
	# дно и урез 1:10, выше 0.5 м пляж 1:40
	var land := func(x: float, _z: float) -> float:
		return -x * 0.1 if x < 5.0 else -(0.5 + (x - 5.0) / 40.0)
	var top := 1.5
	var r := SurfZone.land_reach(land, Vector2(-30.0, 0.0), Vector2(1.0, 0.0), 30.0, top)
	assert_between(r, 45.0, 49.5, "walks the flat beach up to 1.5 m")
	assert_gt(r, SurfZone.swash_reach(3.0, 8.0, 0.1), "the seabed slope alone stops short of it")
	var pit := func(_x: float, _z: float) -> float: return -0.2
	assert_eq(SurfZone.land_reach(pit, Vector2.ZERO, Vector2(1.0, 0.0), 0.0, top), SurfZone.LAND_MAX, "low land: up to the limit")


## Цвет воды у материала моря пропал - поверхность шлёт его снова (кадры ПК 02.01: море с цветом шейдера по умолчанию).
func test_surface_restores_water_colour() -> void:
	var o := TerraOcean.new()
	var s := OceanSurface.new()
	s.ocean = o
	for i in 3:
		var m := ShaderMaterial.new()
		s.set(["_mat_g", "_mat_f", "_mat_fc"][i], m)
	s.set("_mat", s.material() if s.material() != null else s.materials()[1])
	s._apply_water()
	s._keep_water()
	assert_eq(s.water_lost, 0, "nothing lost")
	var glow: Color = o.water_look()["glow"]
	s.material().set_shader_parameter("scatter_color", null)
	s._keep_water()
	assert_eq(s.water_lost, 1, "loss is noticed")
	assert_true((s.material().get_shader_parameter("scatter_color") as Color).is_equal_approx(glow), "preset colour is back")
	s.free()
	o.free()
