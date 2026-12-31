extends "res://tests/terra/framework/test_case.gd"
## SB3m / SB3: густая полоса прибоя (SurfStrip - шаг узлов, куски линии), число волн в срезе (бор до уреза),
## течение прибоя для карты пены (SurfZone - те же формулы, что surf.gdshaderinc).


## N(x) и обратная: узлы поровну по N дают шаг max(a, c sqrt(x^2 + e^2)); обратная - точно.
func test_strip_spacing_inverse() -> void:
	for e in [1.0, 5.0, 40.0, 200.0]:
		for x in [-300.0, -40.0, -3.0, 0.0, 0.7, 12.0, 90.0, 450.0]:
			var n := SurfStrip.strip_n(x, 0.4, 0.005, e)
			assert_near(SurfStrip.strip_ninv(n, 0.4, 0.005, e), x, 1e-3 * maxf(absf(x), 1.0), "Ninv(N(x)) = x, e %.0f x %.0f" % [e, x])
		# шаг между соседними узлами - по формуле
		var x0 := 30.0
		var dn := 1.0
		var x1 := SurfStrip.strip_ninv(SurfStrip.strip_n(x0, 0.4, 0.005, e) + dn, 0.4, 0.005, e)
		assert_near(x1 - x0, SurfStrip.strip_sp(x0, 0.4, 0.005, e), 0.08 * SurfStrip.strip_sp(x0, 0.4, 0.005, e), "шаг узлов e %.0f" % e)
	# у камеры - наименьший шаг, вдали растёт
	assert_near(SurfStrip.strip_sp(0.0, 0.4, 0.005, 2.0), 0.4, 1e-6)
	assert_gt(SurfStrip.strip_sp(200.0, 0.4, 0.005, 2.0), 0.9)


## Куски линии: соседние срезы ближе GAP шагов и одна система - один кусок; разрыв - новый.
func test_strip_blocks() -> void:
	var st := SurfZone.STRIDE
	var sec := PackedFloat32Array()
	var pts := []
	for i in 10:
		pts.append([Vector2(i * 3.0, 0.0), 0])
	for i in 6:
		pts.append([Vector2(500.0 + i * 3.0, 0.0), 0])        # разрыв
	for i in 6:
		pts.append([Vector2(600.0 + i * 3.0, 0.0), 1])        # другая система
	for q in pts:
		var row := PackedFloat32Array()
		row.resize(st)
		row[0] = (q[0] as Vector2).x
		row[1] = (q[0] as Vector2).y
		row[17] = float(q[1])
		sec.append_array(row)
	var b := SurfStrip.blocks_of(sec, pts.size(), 0)
	assert_eq(b.size(), 2, "два куска системы 0")
	assert_eq(int(b[0][0]), 0)
	assert_eq(int(b[0][1]), 9)
	assert_eq(int(b[1][0]), 10)
	assert_eq(int(b[1][1]), 15)
	var b1 := SurfStrip.blocks_of(sec, pts.size(), 1)
	assert_eq(b1.size(), 1)
	assert_eq(int(b1[0][0]), 16)


## Волн сразу: в штиль (узкая полоса) - 4-5, в шторм (линия в сотнях метров) - больше: бор успевает добежать до уреза
## до того, как погаснет.
func test_waves_until_shore() -> void:
	var calm := SurfZone.nwaves(10.0, 1.8, 60.0)
	var storm := SurfZone.nwaves(7.5, 8.0, 320.0)
	assert_lt(calm, 5.5)
	assert_gt(storm, 7.0)
	assert_lt(storm, float(SurfZone.WAVES) + 1e-3)
	# время бега бора до уреза (u: 1 -> 0) меньше времени жизни волны в срезе
	var kc := sqrt(1.6 * 9.81 * 8.0) / (2.0 * 320.0)
	assert_lt(1.0 / kc, (storm - 0.9) * 7.5, "бор шторма доходит до уреза")


## SB4.2: состояние моря не выше 12 баллов (ветер панели до 75 м/с = 20 баллов давал Hs 20 м при L 185 м);
## ветер для брызг и дрейфа - настоящий.
func test_sea_state_cap() -> void:
	var o := TerraOcean.new()
	o.beaufort = 20.0
	assert_near(o.sea_beaufort(), 12.0, 1e-6, "море - 12 баллов")
	assert_gt(o.wind_speed(), 70.0, "ветер - настоящий, 75 м/с")
	var hs20 := o.sea_hs_deep()
	o.beaufort = 12.0
	assert_near(o.sea_hs_deep(), hs20, 1e-6, "Hs при 20 баллах = Hs при 12")
	assert_lt(hs20, 12.0, "Hs шторма ~10 м")
	o.beaufort = 8.0
	assert_lt(o.sea_hs_deep(), hs20, "8 баллов ниже 12")
	o.free()
