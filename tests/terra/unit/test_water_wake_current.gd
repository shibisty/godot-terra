extends "res://tests/terra/framework/test_case.gd"
## W21 этап 2: перенос пены в карте пены (FoamModel - CPU-копия foam_map.glsl): течение следа (вода, увлечённая
## корпусом: по ходу, тормозится, расползается; дивергенция и набор пены) и циркуляция Ленгмюра (линии схождения
## вдоль ветра, шаг ~2 глубины перемешанного слоя, сгущение остатка в полосы, видимость по Бофорту).

const F := preload("res://addons/terra_water/core/foam_model.gd")


func _seg(a: Vector2, b: Vector2, age_a: float, age_b: float, beam := 4.0, v := 10.0, foam := 1.0, length := 0.0) -> PackedFloat32Array:
	return F.wake_segment(a, b, age_a, age_b, beam, v, foam, length)


func test_wake_cone() -> void:
	# DC4: у кормы след расходится конусом WAKE_ANGLE, дальше медленнее; контейнеровоз B 30 м, 8 м/с
	var B := 30.0
	assert_near(F.wake_width(B, 0.0), 15.0, 1e-4, "at the stern - half the beam")
	var e := 0.01
	assert_near((F.wake_width(B, e) - F.wake_width(B, 0.0)) / e, tan(deg_to_rad(F.WAKE_ANGLE)), 1e-3, "cone at the stern")
	assert_near(F.wake_slope(B, 300.0), (F.wake_width(B, 300.5) - F.wake_width(B, 299.5)), 1e-3, "slope = dw/dx")
	# ширина следа на 1, 3, 10 длин корпуса (L 200 м): растёт, конус у кормы круче, чем дальше
	var w1 := F.wake_width(B, 200.0)
	var w3 := F.wake_width(B, 600.0)
	var w10 := F.wake_width(B, 2000.0)
	assert_gt(w1, 1.5 * 15.0, "1 L behind - visibly wider than the hull (%.0f m)" % (2.0 * w1))
	assert_gt(w3, w1 * 1.3)
	assert_gt(w10, w3 * 1.3)
	assert_lt(w10, 10.0 * B, "no infinite spread (%.0f m at 10 L)" % (2.0 * w10))
	assert_gt(atan(F.wake_slope(B, 0.0)), atan(F.wake_slope(B, 600.0)) * 2.0, "the cone narrows with distance")
	# прежний закон давал полуугол ~3° - на 3 L новый след заметно шире
	assert_gt(w3, 1.5 * 0.5 * B * sqrt(1.0 + 0.5 * 600.0 / (4.0 * B)), "wider than the old sqrt law")
	# пена: за кормой (у корпуса - ближняя сетка), к краю конуса реже; у крупного - дольше
	var L := 200.0
	var segs := _seg(Vector2(0, 0), Vector2(800, 0), 100.0, 0.0, B, 8.0, 1.0, L)
	assert_near(F.wake_current(Vector2(790, 0), segs).w, 0.0, 1e-6, "no wake foam along the hull")
	var f_stern := F.wake_current(Vector2(800 - 1.5 * L, 0), segs).w
	assert_gt(f_stern, 0.2, "foam strip behind the stern (%.3f 1/s)" % f_stern)
	assert_lt(F.wake_current(Vector2(800 - 1.5 * L, 35), segs).w, f_stern * 0.5, "thinner towards the edge")
	assert_gt(F.wake_current(Vector2(800 - 1.5 * L, 35), segs).w, 0.0, "but the cone carries foam outward")
	# слабеет по пути в длинах корпуса: у контейнеровоза через 3 L (75 с) ещё есть, у малого без длины за 75 с - нет
	var big := F.wake_current(Vector2(800 - 3.0 * L, 0), segs).w
	var small := F.wake_current(Vector2(80, 0), _seg(Vector2(0, 0), Vector2(160, 0), 85.0, 75.0, 4.0, 8.0)).w
	assert_gt(big, 0.05, "3 L behind a big ship - still foam (%.3f)" % big)
	assert_lt(small, big * 0.01, "a small craft's strip is gone after 75 s")


func test_wake_current_along_track_decays_and_spreads() -> void:
	# судно шло по +x: старая точка (0,0) 20 с назад, новая (200,0) сейчас
	var segs := _seg(Vector2(0, 0), Vector2(200, 0), 20.0, 0.0)
	var near := F.wake_current(Vector2(190, 0), segs)
	var far := F.wake_current(Vector2(20, 0), segs)
	assert_gt(near.x, 0.5, "entrained water follows the ship (%.2f m/s)" % near.x)
	assert_lt(near.x, 0.15 * 10.0 + 1e-6, "no faster than WAKE_FRAC x V")
	assert_near(near.y, 0.0, 1e-6, "on the axis - no lateral flow")
	assert_lt(far.x, near.x, "older wake is slower")
	# поперёк: наружу (расползается), гаусс по ширине
	var side := F.wake_current(Vector2(100, 3), segs)
	var other := F.wake_current(Vector2(100, -3), segs)
	assert_gt(side.y, 0.0, "spreads outward (+z side)")
	assert_lt(other.y, 0.0, "spreads outward (-z side)")
	assert_gt(F.wake_current(Vector2(100, 0), segs).z, 0.0, "divergence > 0 on the axis (spreading)")
	assert_eq(F.wake_current(Vector2(100, 80), segs), Vector4.ZERO, "outside 3 widths - nothing")
	# дивергенция совпадает с численной (поперечная составляющая доминирует)
	var p := Vector2(120, 1.5)
	var e := 1e-3
	var dux := (F.wake_current(p + Vector2(e, 0), segs).x - F.wake_current(p - Vector2(e, 0), segs).x) / (2.0 * e)
	var duy := (F.wake_current(p + Vector2(0, e), segs).y - F.wake_current(p - Vector2(0, e), segs).y) / (2.0 * e)
	assert_near(F.wake_current(p, segs).z, duy, 0.01 * absf(duy) + 1e-5, "analytic divergence = d(u_lat)/dy")
	assert_lt(absf(dux), absf(duy) * 0.5, "along-track part is small (neglected)")
	# пена: свежая полоса у кормы, старая - нет; доля пены 0 (своё судно в ближней сетке) - нет
	assert_gt(F.wake_current(Vector2(199, 0), segs).w, 1.0, "turbulent strip behind the hull")
	assert_lt(F.wake_current(Vector2(20, 0), segs).w, 0.05 * F.wake_current(Vector2(199, 0), segs).w, "old wake - little new foam")
	assert_eq(F.wake_current(Vector2(199, 0), _seg(Vector2(0, 0), Vector2(200, 0), 20.0, 0.0, 4.0, 10.0, 0.0)).w, 0.0)
	# ширина растёт с возрастом: на старом участке поток шире
	var w_new := 0.0
	var w_old := 0.0
	for y in range(0, 60):
		if F.wake_current(Vector2(190, y * 0.5), segs).x > 0.05 * near.x:
			w_new = y * 0.5
		if F.wake_current(Vector2(20, y * 0.5), segs).x > 0.05 * far.x:
			w_old = y * 0.5
	assert_gt(w_old, w_new * 1.5, "the wake widens with age")


func test_wake_current_moves_foam_strip() -> void:
	# полоса пены вдоль следа: за 30 с переноса течением следа - расползлась (максимум ниже, шире)
	var n := 48
	var tx := 1.0
	var segs := _seg(Vector2(-200, 24), Vector2(400, 24), 60.0, 0.0, 4.0, 10.0)
	var g := PackedFloat32Array()
	g.resize(n * n)
	for z in n:
		for x in n:
			g[z * n + x] = 1.0 if absf(z + 0.5 - 24.0) < 2.0 else 0.0
	var total0 := 0.0
	for v in g:
		total0 += v
	for s in 30:
		var out := PackedFloat32Array()
		out.resize(n * n)
		for z in n:
			for x in n:
				var p := Vector2((x + 0.5) * tx, (z + 0.5) * tx)
				var w := F.wake_current(p, segs)
				var q := p - Vector2(w.x, w.y) * 1.0
				out[z * n + x] = F.sample_torus(g, n, tx, q.x, q.y) * F.compression(w.z, 1.0)
		g = out
	var peak := 0.0
	var width := 0
	var total := 0.0
	for z in n:
		var v := g[z * n + 24]
		peak = maxf(peak, v)
		if v > 0.1:
			width += 1
	for v in g:
		total += v
	assert_lt(peak, 0.95, "strip thinner in the middle")
	assert_gt(width, 4, "and wider (%d cells)" % width)
	assert_near(total / total0, 1.0, 0.15, "conservative transport keeps the foam amount")


func test_langmuir_params_and_visibility() -> void:
	assert_eq(F.langmuir_params(2.5, 4000.0).x, 0.0, "no circulation in light air")
	var p5 := F.langmuir_params(9.3, 4000.0)       # 5 баллов
	var p8 := F.langmuir_params(18.9, 4000.0)      # 8 баллов
	assert_gt(p5.x, 0.0)
	assert_gt(p8.x, p5.x, "stronger with wind")
	assert_lt(p8.x, F.LANG_UMAX + 1e-6)
	assert_near(p5.y, 2.0 * p5.w, 1e-6, "line spacing = 2 x mixed-layer depth")
	assert_between(p5.y, 10.0, 100.0)
	var sh := F.langmuir_params(18.9, 6.0)
	assert_lt(sh.w, 6.0, "mixed layer not deeper than the sea")
	# видимость: нет в 2 балла, слабо в 3-4, растёт; «слики» гаснут к 9 баллам
	assert_eq(F.langmuir_visibility(2.0, 0.01), Vector2.ZERO)
	var v3 := F.langmuir_visibility(3.5, 0.01)
	var v7 := F.langmuir_visibility(7.0, 0.05)
	assert_between(v3.x, 0.05, 0.5, "subtle at 3-4 Bf")
	assert_gt(v7.x, v3.x * 1.5, "stronger with wind")
	assert_eq(F.langmuir_visibility(10.0, 0.08).y, 0.0, "no slicks in a storm")
	assert_eq(F.langmuir_visibility(5.0, 0.0), Vector2.ZERO, "no circulation - nothing to show")


func test_langmuir_divergence_matches_field() -> void:
	var lp := F.langmuir_params(12.0, 4000.0)
	var wd := Vector2(0.6, 0.8)
	var e := 1e-3
	for p in [Vector2(3.0, 7.0), Vector2(-41.0, 12.5), Vector2(100.0, -33.0)]:
		var f := F.langmuir(p, wd, 1234.0, lp, 5.0)
		var dx := (F.langmuir(p + Vector2(e, 0), wd, 1234.0, lp, 5.0).x - F.langmuir(p - Vector2(e, 0), wd, 1234.0, lp, 5.0).x) / (2.0 * e)
		var dz := (F.langmuir(p + Vector2(0, e), wd, 1234.0, lp, 5.0).y - F.langmuir(p - Vector2(0, e), wd, 1234.0, lp, 5.0).y) / (2.0 * e)
		assert_near(f.z, dx + dz, 1e-5, "analytic divergence")
		assert_lt(Vector2(f.x, f.y).length(), lp.x * 1.45 + lp.z * 1.45 + 1e-6, "bounded by U_L, U_J")


func test_langmuir_gathers_residue_into_windrows() -> void:
	# ветер по x, сетка 64 x 64 по 2 м (2 периода по 64 м поперёк ветра), остаток с равновесия 1, 5 минут
	var n := 64
	var tx := 2.0
	var lp := Vector4(0.05, 64.0, 0.075, 32.0)
	var g := PackedFloat32Array()
	g.resize(n * n)
	g.fill(1.0)
	var t := 0.0
	for s in 150:
		g = F.advect_langmuir_cpu(g, n, tx, Vector2(1, 0), t, lp, 2.0)
		t += 2.0
	# профиль поперёк ветра (среднее вдоль): линии схождения - максимумы, между ними - мало
	var prof := PackedFloat32Array()
	var mx := 0.0
	var mn := INF
	for z in n:
		var a := 0.0
		for x in n:
			a += g[z * n + x]
		a /= n
		prof.append(a)
		mx = maxf(mx, a)
		mn = minf(mn, a)
	assert_gt(mx / maxf(mn, 1e-3), 3.0, "residue gathered into lines (max %.2f, min %.2f)" % [mx, mn])
	# полосы вдоль ветра: изменчивость поперёк много больше, чем вдоль
	var var_across := 0.0
	var var_along := 0.0
	for z in n:
		var_across += (prof[z] - 1.0) * (prof[z] - 1.0)
	for x in n:
		var a := 0.0
		for z in n:
			a += g[z * n + x]
		a /= n
		var_along += (a - 1.0) * (a - 1.0)
	assert_gt(var_across, var_along * 5.0, "lines run along the wind")
	# остаток в среднем у равновесия (не копится и не пропадает)
	var mean := 0.0
	for v in g:
		mean += v
	assert_near(mean / (n * n), 1.0, 0.25)
