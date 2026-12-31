extends "res://tests/terra/framework/test_case.gd"
## WT9: вид над и под водой - туман над водой (SeaFog, тесты Mariner test_water_temp), воздух от погоды, дно до
## горизонта (SeaFloor: где нет рельефа), снимок карты рельефа для потока, прибой (SurfZone: тесты Mariner
## test_surf_zone - статическая часть без изменений; на острове Terra - линия по карте рельефа TerraOceanDepth).


# ---------------- туман над водой (Mariner) ----------------

func test_fog_regimes() -> void:
	var steam := SeaFog.target(8.0, -12.0, 0.8, 4.0)
	assert_eq(steam["regime"], "steam", "cold air over warm water -> sea smoke")
	assert_gt(float(steam["steam"]), 0.8)
	assert_between(float(steam["height"]), 3.0, 30.0)
	var adv := SeaFog.target(10.0, 18.0, 0.95, 5.0)
	assert_eq(adv["regime"], "advection", "warm moist air over cold water -> advection fog")
	assert_between(float(adv["height"]), 30.0, 400.0)
	assert_lt(float(adv["visibility"]), 1000.0)
	assert_eq(SeaFog.target(10.0, 18.0, 0.4, 5.0)["regime"], "none", "dry warm air -> none")
	assert_eq(SeaFog.target(15.0, 14.0, 0.8, 5.0)["regime"], "none", "small contrast -> none")
	assert_lt(float(SeaFog.target(8.0, -12.0, 0.8, 15.0)["steam"]), 0.01, "strong wind kills sea smoke")
	assert_lt(float(SeaFog.target(10.0, 18.0, 0.95, 16.0)["advection"]), 0.01, "strong wind lifts advection fog")
	# парение гуще с перепадом
	assert_gt(float(SeaFog.target(8.0, -12.0, 0.8, 3.0)["steam"]), float(SeaFog.target(8.0, -3.0, 0.8, 3.0)["steam"]))
	assert_gt(SeaFog.density(adv), SeaFog.density(SeaFog.target(15.0, 14.0, 0.8, 5.0)))


func test_fog_lag() -> void:
	var tgt := SeaFog.target(8.0, -12.0, 0.8, 4.0)
	var s := SeaFog.step({}, tgt, 30.0)
	assert_between(float(s["amount"]), 0.01, 0.2, "forms over minutes, not at once")
	for i in 60:
		s = SeaFog.step(s, tgt, 60.0)
	assert_near(float(s["amount"]), float(tgt["amount"]), 0.02, "an hour later - formed")
	assert_eq(s["regime"], "steam")
	var clear := SeaFog.target(8.0, 7.0, 0.7, 4.0)
	var s2 := SeaFog.step(s, clear, 60.0)
	assert_lt(float(s2["amount"]), float(s["amount"]))
	assert_gt(float(s2["amount"]), 0.5, "dissipates over minutes too")
	assert_eq(SeaFog.step(s, clear, 0.0)["amount"], s["amount"], "paused (dt 0) -> no change")


func test_fog_inside_layer() -> void:
	var st := {"amount": 1.0, "height": 20.0, "visibility": 500.0}
	assert_near(SeaFog.inside(st, 5.0), 1.0, 1e-6)
	assert_near(SeaFog.inside(st, 100.0), 0.0, 1e-6)
	assert_near(SeaFog.density(st), 3.912 / 500.0, 1e-6)


# ---------------- прибой (Mariner, статическая часть) ----------------

func test_breaker_height_and_type() -> void:
	var hb := SurfZone.breaker_height(2.0, 10.0)
	print("    H0 2 m, T 10 s -> H_b %.2f m" % hb)
	assert_near(hb, 0.39 * pow(9.81, 0.2) * pow(40.0, 0.4), 1e-4)
	assert_gt(hb, 2.0, "shoaling: breaker higher than offshore")
	# xi = уклон / sqrt(H0/L0): пологий пляж - обливное, средний - ныряющее, крутой - накатное
	var l0 := 150.0
	assert_false(SurfZone.plunges(SurfZone.surf_xi(0.01, 2.0, l0)), "1:100 - spilling")
	assert_true(SurfZone.plunges(SurfZone.surf_xi(0.06, 2.0, l0)), "1:17 - plunging")
	assert_false(SurfZone.plunges(SurfZone.surf_xi(0.5, 2.0, l0)), "1:2 - surging")


## Конус-остров: берег r = 200 м, уклон 1:25 (глубина 0.04 (r - 200)).
func _cone(x: float, z: float) -> float:
	return 0.04 * (Vector2(x, z).length() - 200.0)


func test_breaker_line_on_a_cone_island() -> void:
	var c := Vector2(270.0, 0.0)
	var s := SurfZone.breaker_line(_cone, c, 120.0, 3.0, 2.0, 150.0)
	var st := SurfZone.LINE_STRIDE
	var n := s.size() / st
	print("    cone island: %d sections on the 3 m depth line" % n)
	assert_gt(n, 30)
	var xi_want := SurfZone.surf_xi(0.04, 2.0, 150.0)
	var links := 0
	var gap := 0.0
	var turn := 0.0
	for i in n:
		var p := Vector2(s[i * st], s[i * st + 1])
		var sh := Vector2(s[i * st + 2], s[i * st + 3])
		var al := Vector2(s[i * st + 4], s[i * st + 5])
		assert_near(p.length(), 275.0, 1.5, "on the 3 m depth contour")
		assert_lt(sh.dot(p.normalized()), -0.98, "shoreward - to the island")
		assert_near(al.dot(sh), 0.0, 1e-4)
		assert_near(s[i * st + 6], xi_want, xi_want * 0.05, "xi by the local slope")
		assert_lt(p.distance_to(c), 120.01)
		# правка 31.10 («ленточки»): срезы сшиты в линию - соседи ровно через SECTION, направление меняется плавно
		if s[i * st + 8] > 0.5:
			links += 1
			var q := Vector2(s[(i + 1) * st], s[(i + 1) * st + 1])
			gap = maxf(gap, absf(p.distance_to(q) - SurfZone.SECTION))
			turn = maxf(turn, sh.angle_to(Vector2(s[(i + 1) * st + 2], s[(i + 1) * st + 3])))
			assert_gt(al.dot(q - p), 2.9, "along points to the next section")
	print("    %d of %d sections linked to the next, spacing off by up to %.2f m, turn up to %.2f°" % [links, n, gap, rad_to_deg(turn)])
	assert_eq(links, n - 1, "one continuous line")
	assert_lt(gap, 0.3, "even spacing")
	assert_lt(turn, deg_to_rad(2.0), "smooth shoreward direction")
	# сетка: полоса - четырёхугольники только между связанными срезами
	var lk := PackedFloat32Array()
	for i in n:
		lk.append(s[i * st + 8])
	var m := SurfZone.build_mesh(n, 8, lk)
	var idx: PackedInt32Array = m.surface_get_arrays(0)[Mesh.ARRAY_INDEX]
	assert_eq(idx.size(), (n - 1) * 7 * 6)
	lk[5] = 0.0
	idx = SurfZone.build_mesh(n, 8, lk).surface_get_arrays(0)[Mesh.ARRAY_INDEX]
	assert_eq(idx.size(), (n - 2) * 7 * 6, "a break in the line - no quad across it")


## Куски линии по типу: ныряющие (с записью, самая частая), обливные (-1), накатные - нет; подряд по связям,
## короткие - выброшены.
func test_runs() -> void:
	var a := PackedFloat32Array()
	for i in 34:
		var xi := 1.0
		if (i >= 10 and i < 12) or (i >= 22 and i < 30):
			xi = 0.1
		elif i >= 30:
			xi = 5.0
		var link := 0.0 if i in [4, 13, 21, 29, 33] else 1.0
		a.append_array([i, 0, 1, 0, 0, 1, xi, 0, link])
	var r := SurfZone.surf_runs(a)
	print("    runs: %s" % [r])
	assert_eq(r.size(), 4)
	assert_eq(r[0], Vector3i(0, 5, 0))
	# SB1.1: короткая вставка обливного (10-11) внутри ныряющего куска сглажена медианой xi - кусок целый
	assert_eq(r[1], Vector3i(5, 14, 0))
	assert_eq(r[2], Vector3i(14, 22, 0))
	assert_eq(r[3], Vector3i(22, 30, -1), "spilling")


func test_wave_clock_period_and_peel() -> void:
	var d0 := Vector2(0, 1)
	var t := 10.0
	var k0 := TAU / 156.0
	var p := Vector2(10, 20)
	var a := SurfZone.wave_clock(p, d0, k0, t, 100.0)
	var b := SurfZone.wave_clock(p, d0, k0, t, 110.0)
	assert_near(a.x, b.x, 1e-3, "same moment of the next wave a period later")
	assert_eq(b.y, a.y + 1.0)
	# косой подход: точка на 39 м дальше по ходу волн - та же волна позже на 39/156 периода
	var q := p + d0 * 39.0
	var cq := SurfZone.wave_clock(q, d0, k0, t, 100.0)
	assert_near(fposmod(a.x - cq.x, t), 2.5, 1e-3, "breaking runs along the shore")
	# высоты волн в группе
	var lo := INF
	var hi := -INF
	for k in 30:
		var w := SurfZone.wave_scale(float(k), p)
		lo = minf(lo, w)
		hi = maxf(hi, w)
	print("    wave heights in sets: %.2f..%.2f of H_b" % [lo, hi])
	# SB1: наборы (4 растущие волны, после - тихие); SB1.3 - в пределах Mariner (0.55..1.15)
	assert_between(lo, 0.55, 0.8)
	assert_between(hi, 1.05, 1.3)
	for k in 30:
		assert_between(SurfZone.amp(float(k), p, 10.0, 1.0), 0.55, 1.15, "amp in Mariner range")
	# вдоль берега - плавно (правка 31.10: ячейки по 180 м давали ступени между соседними срезами)
	var jump := 0.0
	for k in 3000:
		var x := Vector2(-4500.0 + k * 3.0, 77.0)
		jump = maxf(jump, absf(SurfZone.wave_scale(5.0, x) - SurfZone.wave_scale(5.0, x + Vector2(3.0, 0.0))))
	assert_lt(jump, 0.01, "no steps between neighbouring sections")


## Записи SUR2: поле высот воды - однозначное, у краёв окна 0 (стык с морем), гребень ~1 H_b у обрушения; язык -
## в поздних кадрах есть, над водой, перехлёстывает (x по дуге назад).
func test_records() -> void:
	var r := SurfZone.record()
	assert_true(r.get("ok", false), "data/ocean/surf_breakers.bin is there")
	if not r.get("ok", false):
		return
	var k: int = r["K"]
	var nf: int = r["F"]
	var lip: PackedFloat32Array = r["lip"]
	for i in r["N"]:
		var rc: Dictionary = r["recs"][i]
		var fo := int(rc["frames"])
		print("    record %d: slope 1:%.0f, H/h %.2f, S0 %.3f, H_b/d_b %.2f, %d frames, water field %.0f..%.0f H_b, jet tip at the end %.2f H_b" % [
			i, rc["m"], rc["H"], rc["s0"], rc["gamma"], fo, rc["x0"], rc["x1"], rc["x_tip"]])
		assert_between(rc["gamma"], 0.6, 2.6, "breaker index")
		assert_true(fo <= nf and fo > 20)
		var top := 0.0
		for f in fo:
			for x in [float(rc["x0"]) + 0.01, float(rc["x1"]) - 0.01]:
				assert_lt(absf(SurfZone.hf_at(x, f, i)), 0.03, "record %d frame %d: water meets the sea at the window edge" % [i, f])
			for q in 200:
				top = maxf(top, SurfZone.hf_at(lerpf(rc["x0"], rc["x1"], q / 199.0), f, i))
		assert_between(top, 0.8, 1.2, "crest ~H_b")
		# язык в последнем кадре: есть точки, над водой, перехлёст
		var lab := 0
		var back := 0.0
		var xm := -INF
		for j in k:
			var b: int = ((i * nf + fo - 1) * k + j) * 4
			if lip[b + 3] > 0.5:
				lab += 1
				assert_gt(lip[b + 1], SurfZone.hf_at(lip[b], fo - 1, i), "jet above the water")
				xm = maxf(xm, lip[b])
				back = maxf(back, xm - lip[b])
		print("      jet: %d of %d points, overhang %.2f H_b" % [lab, k, back])
		assert_gt(lab, 3, "record %d: there is a jet" % i)
		assert_gt(back, 0.05, "record %d: the jet overturns" % i)
	assert_eq(SurfZone.record_for_slope(1.0 / 15.0) >= 0, true)


## Бор после обрушения: бежит к урезу, ниже с глубиной, гаснет до уреза; вал - свежая пена, след - старая, тает.
func test_bore() -> void:
	var xsh := 60.0
	var db := 2.0
	var t := 10.0
	var prev_x := -INF
	var prev_h := INF
	var died := -1.0
	for i in 60:
		var tb := i * 0.5
		var hx := -1.0
		var hm := 0.0
		for q in 700:
			var d := q * 0.1
			var b := SurfZone.bore(d, tb, 0.0, 1.6, xsh, db, t)
			if b.x > hm:
				hm = b.x
				hx = d
		if hm < 1e-3:
			if died < 0.0:
				died = tb
			continue
		assert_gt(hx, prev_x - 0.3, "runs to the shore")
		assert_lt(hm, prev_h + 1e-3, "lower in shallower water")
		prev_x = hx
		prev_h = hm
		if hm > 0.5:
			assert_gt(SurfZone.bore(hx, tb, 0.0, 1.6, xsh, db, t).y, 0.4, "the roller is white")
	print("    bore: crest at %.1f m before it died at %.1f s (shore at %.0f m)" % [prev_x, died, xsh])
	assert_gt(died, 0.0, "dies out")
	assert_lt(prev_x, xsh)
	assert_gt(prev_x, 0.6 * xsh)
	# след: через 2 с после прохода вала - старая пена, через 3 периода - почти нет
	var b1 := SurfZone.bore(10.0, 4.0, 0.0, 1.6, xsh, db, t)
	assert_gt(b1.z, 0.3, "trail foam behind the roller")
	assert_lt(SurfZone.bore(10.0, 4.0 + 3.0 * t, 0.0, 1.6, xsh, db, t).z, 0.02, "melts")
	assert_eq(SurfZone.bore(-5.0, 4.0, 0.0, 1.6, xsh, db, t).z, 0.0, "nothing seaward of the line")


# ---------------- Terra ----------------

func test_air_neutral_without_weather() -> void:
	var o := TerraOcean.new()
	add_child(o)
	var a := o.air()
	assert_near(float(a[0]), o.water_temp() - 1.0, 1e-6, "no weather - air in balance with water")
	assert_eq(SeaFog.target(o.water_temp(), float(a[0]), float(a[1]), o.wind_speed())["regime"], "none")
	o.set_air(-14.0, 0.85)
	assert_near(float(o.air()[0]), -14.0, 1e-6, "weather pushes the air")
	o.air_from_weather = false
	o.air_temp = 3.0
	assert_near(float(o.air()[0]), 3.0, 1e-6, "manual air")
	o.free()


func test_sea_fog_layer() -> void:
	var o := TerraOcean.new()
	add_child(o)
	assert_eq(float(o.sea_fog_layer()["density"]), 0.0, "no state yet - no fog")
	o.fog_state = {"amount": 1.0, "height": 20.0, "visibility": 500.0, "regime": "steam"}
	var l := o.sea_fog_layer()
	assert_near(float(l["density"]), 3.912 / 500.0, 1e-6)
	assert_near(float(l["top"]), o.sea_level + 20.0, 1e-6)
	o.sea_fog = false
	assert_eq(float(o.sea_fog_layer()["density"]), 0.0, "switched off")
	o.sea_fog = true
	o.draw_sea = false
	assert_eq(float(o.sea_fog_layer()["density"]), 0.0, "weather-only node has no sea")
	o.free()


func test_sea_floor_modes() -> void:
	var gw := TerraWorld.create_memory({"spacing": 1.0, "levels": 6, "generator": {"type": "island_t1", "seed": 1}})
	assert_false(SeaFloor.wanted(0, null), "off")
	assert_true(SeaFloor.wanted(1, null), "auto, no relief - infinite sea")
	assert_false(SeaFloor.wanted(1, gw), "auto, generated world - relief everywhere")
	assert_true(SeaFloor.wanted(2, gw), "on")
	var fw := TerraWorld.create_memory({"spacing": 1.0, "levels": 6})
	assert_true(SeaFloor.wanted(1, fw), "auto, finite world - floor beyond its edge")


func test_depth_snapshot_matches_map() -> void:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 10, "generator": {"type": "island_t1", "seed": 42,
		"center_x": 0.0, "center_z": 0.0, "sea_depth": 60.0}})
	var o := TerraOcean.new()
	o.depth_world = w
	add_child(o)
	assert_true(o.build_depth_now(Vector3(2500.0, 0.0, 800.0)))
	var s := o.depth_snapshot()
	assert_false(s.is_empty())
	for p in [Vector2(2400.0, 820.0), Vector2(1800.0, 300.0), Vector2(3300.0, 1500.0)]:
		assert_near(TerraOceanDepth.snapshot_depth(s, p.x, p.y, o.depth), o.depth_at(p.x, p.y), 1e-3)
	o.free()


## Прибой на острове Terra (генератор island_t1): у берега рядом с камерой - линия прибоя по карте рельефа, срезы на
## глубине обрушения; сдвиг плавающего начала переносит срезы.
func test_surf_on_terra_island() -> void:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 10, "generator": {"type": "island_t1", "seed": 42,
		"center_x": 0.0, "center_z": 0.0, "sea_depth": 60.0}})
	var org := TerraOrigin.new()
	add_child(org)
	var o := TerraOcean.new()
	o.depth_world = w
	o.beaufort = 6.0
	add_child(o)
	o.snap_waves()
	# урез по лучу из центра
	var d := Vector2(1.0, 0.35).normalized()
	var shore := Vector2.ZERO
	for i in 600:
		var p := d * (200.0 + i * 10.0)
		if w.height_at(p.x, p.y, 2, -1, true) < 0.0:
			shore = p
			break
	var cam := Camera3D.new()
	add_child(cam)
	cam.position = Vector3(shore.x + d.x * 60.0, 8.0, shore.y + d.y * 60.0)
	cam.make_current()
	o.build_depth_now(cam.position)
	var sz := SurfZone.new()
	sz.ocean = o
	sz.threaded = false
	add_child(sz)
	sz._process(0.0)
	print("    terra island: %d sections, H_b %.2f m, d_b %.2f m" % [sz.section_count, sz.height_b, sz.depth_b])
	if not assert_gt(sz.section_count, 20, "a breaker line near the camera"):
		sz.free(); cam.free(); o.free(); org.free()
		return
	var st := SurfZone.STRIDE
	var on := 0
	for i in sz.section_count:
		var q := Vector2(sz.sections[i * st], sz.sections[i * st + 1])
		var db := sz.sections[i * st + 13]
		if absf(o.depth_at(q.x, q.y) - db) < maxf(0.35 * db, 0.5):
			on += 1
	assert_gt(float(on) / sz.section_count, 0.8, "sections on their breaker depth")
	var p0 := Vector2(sz.sections[0], sz.sections[1])
	org.shift_by(Vector3(1024.0, 0.0, 0.0))
	o.check_origin()
	assert_near(sz.sections[0], p0.x - 1024.0, 1e-3, "origin shift moves the line")
	sz.free()
	cam.free()
	o.free()
	org.free()


func test_underwater_node_split_by_query() -> void:
	var o := TerraOcean.new()
	add_child(o)
	var cam := Camera3D.new()
	add_child(cam)
	cam.make_current()
	var uw := Underwater.new()
	uw.ocean = o
	add_child(uw)
	cam.position = Vector3(0.0, -4.0, 0.0)
	uw._process(0.0)
	assert_eq(str(uw.water["kind"]), "ocean")
	assert_gt(uw.depth, 2.0, "camera 4 m under the sea")
	assert_true(uw.effect.active)
	cam.position = Vector3(0.0, 30.0, 0.0)
	uw._process(0.0)
	assert_false(uw.effect.active, "high above - off")
	o.draw_sea = false
	cam.position = Vector3(0.0, -4.0, 0.0)
	uw._process(0.0)
	assert_eq(str(uw.water["kind"]), "none", "no sea in the scene - not under water")
	assert_false(uw.effect.active)
	uw.free()
	cam.free()
	o.free()


## GR2 (07.11): эффект «под водой» - в компоновщик окружения, если у камеры своего нет (свой компоновщик камеры заменяет
## компоновщик окружения целиком - эффекты стенда не шли); есть свой у камеры - в него; нет ничего - свой у камеры.
func test_underwater_uses_environment_compositor() -> void:
	var o := TerraOcean.new()
	add_child(o)
	var cam := Camera3D.new()
	add_child(cam)
	cam.make_current()
	var we := WorldEnvironment.new()
	we.environment = Environment.new()
	we.compositor = Compositor.new()
	var other := CompositorEffect.new()
	we.compositor.compositor_effects = [other] as Array[CompositorEffect]
	add_child(we)
	var uw := Underwater.new()
	uw.ocean = o
	add_child(uw)
	uw._process(0.0)
	assert_null(cam.compositor, "у камеры своего компоновщика нет")
	assert_true(we.compositor.compositor_effects.has(uw.effect), "эффект - в окружении")
	assert_true(we.compositor.compositor_effects.has(other), "эффекты окружения на месте")
	uw._process(0.0)
	assert_eq(we.compositor.compositor_effects.count(uw.effect), 1, "без повторов")
	var cc := Compositor.new()
	cam.compositor = cc
	uw._process(0.0)
	assert_true(cc.compositor_effects.has(uw.effect), "свой у камеры - в него")
	assert_false(we.compositor.compositor_effects.has(uw.effect), "из окружения убран")
	uw.free()
	we.free()
	cam.free()
	o.free()


func test_underwater_own_camera_compositor_without_environment() -> void:
	var o := TerraOcean.new()
	add_child(o)
	var cam := Camera3D.new()
	add_child(cam)
	cam.make_current()
	var uw := Underwater.new()
	uw.ocean = o
	add_child(uw)
	uw._process(0.0)
	assert_not_null(cam.compositor, "нет окружения - свой у камеры")
	assert_true(cam.compositor.compositor_effects.has(uw.effect))
	var we := WorldEnvironment.new()
	we.environment = Environment.new()
	we.compositor = Compositor.new()
	add_child(we)
	for i in 121:
		uw._process(0.0)
	assert_null(cam.compositor, "появилось окружение - свой компоновщик камеры снят")
	assert_true(we.compositor.compositor_effects.has(uw.effect), "эффект перенесён в окружение")
	uw.free()
	we.free()
	cam.free()
	o.free()
