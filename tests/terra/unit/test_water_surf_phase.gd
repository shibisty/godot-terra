extends "res://tests/terra/framework/test_case.gd"
## SB1: поле фазы прибоя с рефракцией (SurfPhase: эйконал + перенос энергии), часы SurfZone по нему, наборы волн,
## скрытие старой пены на фронте, веса пены моря в полосе прибоя (лёгкий SB3), фаза для C++ ядра, сдвиг начала.

const Beach := preload("res://tests/terra/data/sb_beach.gd")

var _ana := {}


## Плоский уклон вдоль z: глубина h(z), остальное - суша мельче H_WET.
func _slope(n: int, cell: float, z0: float, h0: float, k: float) -> PackedFloat32Array:
	var d := PackedFloat32Array()
	d.resize(n * n)
	for j in n:
		for i in n:
			d[j * n + i] = h0 - k * (j * cell)
	return d


func test_wavenumber_dispersion() -> void:
	var om := TAU / 10.0
	for h in [0.5, 2.0, 8.0, 30.0, 200.0]:
		var k := SurfPhase.wavenumber(om, h)
		assert_near(9.81 * k * tanh(k * h), om * om, 1e-6, "w^2 = g k tanh(k h) at h = %.1f" % h)
	assert_near(SurfPhase.wavenumber(om, 500.0), om * om / 9.81, 1e-6, "deep water: k0")
	assert_near(SurfPhase.wavenumber(om, 0.5), om / sqrt(9.81 * 0.5), 0.02 * om / sqrt(9.81 * 0.5), "shallow: w / sqrt(g h)")
	assert_lt(SurfPhase.group_speed(om, 2.0), SurfPhase.group_speed(om, 200.0))


## Ровное дно - плоская волна точно (любой угол, схема Годунова); уклон - |grad S| = k(h), фаза по Снеллиусу,
## рефракция Kr = sqrt(cos a0 / cos a).
func test_flat_and_slope_plane_wave() -> void:
	var n := 48
	var cell := 16.0
	var d := Vector2(0.6, 0.8)
	var flat := _slope(n, cell, 0.0, 40.0, 0.0)
	var f := SurfPhase.solve(flat, n, cell, 100.0, -300.0, 8.0, d, false, 40.0)
	var k := SurfPhase.wavenumber(TAU / 8.0, 40.0)
	var worst := 0.0
	var kr_w := 0.0
	var s: PackedFloat32Array = f["s"]
	for j in n:
		for i in n:
			var q := j * n + i
			var want := k * (d.x * (100.0 + i * cell) + d.y * (-300.0 + j * cell))
			worst = maxf(worst, absf(s[q] - want))
			kr_w = maxf(kr_w, absf(float(f["kr"][q]) - 1.0))
	assert_lt(worst, 0.02, "flat bottom: plane wave")
	assert_lt(kr_w, 0.02, "flat bottom: no refraction")
	# уклон 1:40 к берегу (+z), волны под 37 градусов
	var cs := 8.0
	var nn := 96
	var dep := _slope(nn, cs, 0.0, 20.0, 1.0 / 40.0)
	var om := TAU / 8.0
	var fs := SurfPhase.solve(dep, nn, cs, 0.0, 0.0, 8.0, d, false, 20.0)
	var ss: PackedFloat32Array = fs["s"]
	var kx := SurfPhase.wavenumber(om, 20.0) * d.x
	var i0 := nn / 2
	var err := 0.0
	var gerr := 0.0
	var krerr := 0.0
	var spread := 0.0
	for col in [i0, i0 + 24]:
		var sa := float(ss[col])
		for j in range(0, nn - 1):
			var q: int = j * nn + col
			var h := dep[q]
			if h < 1.0:
				break
			if j > 2:
				var e := ss[q] - sa
				if col == i0:
					err = maxf(err, absf(e))
				else:
					# та же ошибка на всей изобате: гребни вдоль изобат, раскрытие вдоль берега не искажено
					spread = maxf(spread, absf(e - (ss[q - 24] - _ana[j])))
				var g := Vector2(fs["gx"][q], fs["gz"][q]).length()
				gerr = maxf(gerr, absf(g / SurfPhase.wavenumber(om, h) - 1.0))
				# вдоль берега фаза - kx (Снеллиус: sin a / c сохраняется)
				assert_near(float(fs["gx"][q]), kx, 0.03 * kx + 1e-4, "along-shore wavenumber conserved (Snell) at h %.1f" % h)
				var ca := sqrt(1.0 - pow(kx / SurfPhase.wavenumber(om, h), 2.0))
				krerr = maxf(krerr, absf(float(fs["kr"][q]) - sqrt(d.y / ca)))
			if col == i0:
				_ana[j] = sa
			var hm := (dep[q] + dep[q + nn]) * 0.5
			var kk := SurfPhase.wavenumber(om, hm)
			sa += sqrt(maxf(kk * kk - kx * kx, 0.0)) * cs
	print("    slope 1:40: phase error %.3f rad (along the isobath %.4f), |grad S|/k - 1 %.3f, Kr error %.3f" % [err, spread, gerr, krerr])
	assert_lt(err, 0.9, "phase follows the dispersion relation (first-order scheme: ~0.1 rad per 100 m of shoaling)")
	assert_lt(spread, 0.02, "the same along the isobath - crests along isobaths")
	assert_lt(gerr, 0.06, "|grad S| = k(h)")
	assert_lt(krerr, 0.03, "Kr = sqrt(cos a0 / cos a)")
	# крестов к берегу: направление лучей поворачивает к нормали изобат
	var top := (nn - 8) * nn + i0
	var a_deep := atan2(float(fs["gx"][i0 + 2 * nn]), float(fs["gz"][i0 + 2 * nn]))
	var a_sh := 0.0
	for j in range(nn - 1, 0, -1):
		if dep[j * nn + i0] > 1.5:
			a_sh = atan2(float(fs["gx"][j * nn + i0]), float(fs["gz"][j * nn + i0]))
			break
	assert_lt(absf(a_sh), absf(a_deep) * 0.6, "rays turn toward the shore normal")
	assert_true(top > 0)


## C++ (terracore) - тот же алгоритм, что GDScript.
func test_native_matches_gdscript() -> void:
	var c := TerraNative.core()
	if c == null or not c.has_method(&"surf_phase"):
		skip("terracore without surf_phase")
		return
	var n := 40
	var dep := PackedFloat32Array()
	dep.resize(n * n)
	for j in n:
		for i in n:
			var r := Vector2(i - 20, j - 24).length()
			dep[j * n + i] = minf(25.0, (r - 6.0) * 1.5)       # круглый остров
	var a := SurfPhase.solve(dep, n, 10.0, 50.0, -70.0, 9.0, Vector2(0.3, 1.0), false, 25.0)
	var b := SurfPhase.solve(dep, n, 10.0, 50.0, -70.0, 9.0, Vector2(0.3, 1.0), true, 25.0)
	assert_true(b["native"], "native path")
	var ds := 0.0
	var dk := 0.0
	for q in n * n:
		if float(a["s"][q]) > 1e29:
			assert_gt(float(b["s"][q]), 1e29, "land the same")
			continue
		ds = maxf(ds, absf(float(a["s"][q]) - float(b["s"][q])))
		dk = maxf(dk, absf(float(a["kr"][q]) - float(b["kr"][q])))
	assert_lt(ds, 1e-3, "S: C++ = GDScript")
	assert_lt(dk, 1e-3, "Kr: C++ = GDScript")
	# цена окна SurfZone 256 x 8 м (C++)
	var big := _slope(SurfPhase.N, SurfPhase.CELL, 0.0, 30.0, 1.0 / 60.0)
	var f := SurfPhase.solve(big, SurfPhase.N, SurfPhase.CELL, 0.0, 0.0, 10.0, Vector2(0.4, 0.9), true, 30.0)
	print("    phase field 256^2 (C++): %.1f ms, %d sweeps" % [f["ms"], f["iters"]])
	assert_lt(float(f["ms"]), 500.0)


## Круглый остров: гребни огибают его - у берега со всех сторон (и с подветренной) лучи идут к острову, за островом
## фаза позже плоской волны (путь вокруг) и тень (Kr < 1).
func test_round_island_crests_wrap() -> void:
	var n := 72
	var cell := 10.0
	var c := Vector2(36, 36)
	var dep := PackedFloat32Array()
	dep.resize(n * n)
	for j in n:
		for i in n:
			var r := Vector2(i, j).distance_to(c) * cell
			dep[j * n + i] = clampf((r - 80.0) / 12.0, -5.0, 30.0)    # урез на 80 м, дно 1:12 до 30 м
	var d := Vector2(0.0, 1.0)
	var f := SurfPhase.solve(dep, n, cell, 0.0, 0.0, 10.0, d, true, 30.0)
	var inward := 0
	var total := 0
	for a in 16:
		var ang := TAU * a / 16.0
		var p := c + Vector2(cos(ang), sin(ang)) * 11.0       # ~110 м: у берега (глубина ~2.5 м)
		var q := int(p.y) * n + int(p.x)
		if float(f["s"][q]) > 1e29:
			continue
		var g := Vector2(f["gx"][q], f["gz"][q])
		total += 1
		if g.dot(c - p) > 0.0:
			inward += 1
	print("    round island: %d of %d shore points - rays toward the island" % [inward, total])
	assert_gt(float(inward) / maxi(total, 1), 0.85, "crests wrap around the island (rays turn onshore all around)")
	# за островом (подветренная сторона, +z): фаза позже плоской волны, тень
	var lee := int(c.y + 16.0) * n + int(c.x)
	var k0: float = f["k0"]
	var plane := k0 * (d.y * (c.y + 16.0) * cell)
	assert_gt(float(f["s"][lee]), plane + 0.5, "behind the island - later than a plane wave")
	assert_lt(float(f["kr"][lee]), 0.95, "shadow behind the island")


## Пересчёт окна (камера ушла на четверть) и сдвиг плавающего начала - фаза у берега та же (без скачка).
func test_no_phase_jump_on_rebuild_and_shift() -> void:
	var fn := func(x: float, z: float) -> float: return -Beach.height(x, z)
	var w := {"t": 9.0, "dir": Vector2(0.35, 1.0).normalized(), "h0": 1.5, "l0": 126.0, "sea": Beach.SEA}
	var f0 := SurfZone.phase_field(fn, Vector2(0.0, -200.0), w, Vector2.ZERO, {})
	var size := (SurfPhase.N - 1) * SurfPhase.CELL
	# та же точка - то же поле (камера рядом)
	var same := SurfZone.phase_field(fn, Vector2(100.0, -150.0), w, Vector2.ZERO, f0)
	assert_true(is_same(same, f0), "camera moved a little - field reused")
	var f1 := SurfZone.phase_field(fn, Vector2(0.3 * size, -200.0), w, Vector2.ZERO, f0)
	assert_false(is_same(f1, f0), "moved over a quarter of the window - rebuilt")
	print("    phase field rebuild: %.1f ms (+ depth grid %.1f ms), native %s" % [f1["ms"], f1["grid_ms"], f1["native"]])
	var jump := 0.0
	for x in range(-150, 700, 25):
		var p := Vector2(float(x), -Beach.shore_shift(float(x)) - 120.0)    # ~3 м глубины
		jump = maxf(jump, absf(SurfPhase.sample(f0, p.x, p.y).x - SurfPhase.sample(f1, p.x, p.y).x))
	print("    rebuild: phase difference near the shore %.3f rad" % jump)
	assert_lt(jump, 0.25, "no phase jump on rebuild (< 4 % of a period)")
	# сдвиг начала: сцена = мир - off; то же место мира - та же фаза
	var off := Vector2(1024.0, -512.0)
	var fn2 := func(x: float, z: float) -> float: return -Beach.height(x + off.x, z + off.y)
	var f2 := SurfZone.phase_field(fn2, Vector2(0.0, -200.0) - off, w, off, {})
	var d2 := 0.0
	for x in range(-300, 600, 50):
		var p := Vector2(float(x), -Beach.shore_shift(float(x)) - 100.0)
		d2 = maxf(d2, absf(SurfPhase.sample(f0, p.x, p.y).x - SurfPhase.sample(f2, p.x, p.y).x))
	assert_lt(d2, 1e-3, "origin shift: the field is in world coordinates")


func _beach_zone() -> Array:
	var o := TerraOcean.new()
	o.beaufort = 3.0
	add_child(o)
	o.snap_waves()
	o.swell_boost = 1.6
	o.swell_lam = 156.0          # 10 с
	o.swell_boost_dir = Vector2(0.3, 1.0).normalized()
	Beach.attach(o, Beach.depth_map())
	var cam := Camera3D.new()
	add_child(cam)
	cam.position = Vector3(0.0, 8.0, -60.0)
	cam.make_current()
	var sz := SurfZone.new()
	sz.ocean = o
	sz.threaded = false
	add_child(sz)
	sz._process(0.0)
	return [o, cam, sz]


## SurfZone на пробном берегу: фаза срезов - из поля (мир), высота у линии - H_b Kr^0.8; в бухте рефракция
## ослабляет волну; соседние срезы - без скачков фазы (раскрытие вдоль берега, а не «молния»).
func test_surf_zone_uses_phase_field() -> void:
	var a := _beach_zone()
	var o: TerraOcean = a[0]
	var sz: SurfZone = a[2]
	print("    beach: %d sections, H_b %.2f m, d_b %.2f m, phase %.1f ms, line %.1f ms" % [sz.section_count, sz.height_b, sz.depth_b, sz.phase_ms, sz.line_ms])
	if not assert_gt(sz.section_count, 40, "breaker lines on the test beach"):
		for x in a.slice(0, 3):
			x.free()
		return
	var st := SurfZone.STRIDE
	var jumps := 0
	var bay_kr := []
	var open_kr := []
	for i in sz.section_count:
		var b := i * st
		var p := Vector2(sz.sections[b], sz.sections[b + 1])
		var si := int(sz.sections[b + 17])
		var fl: Dictionary = sz.phase_fields[si]
		var ph := SurfPhase.sample(fl, p.x, p.y)
		assert_near(sz.sections[b + 20], ph.x, 1e-2, "section phase from the field")
		var hb0 := 0.0
		for sy in sz.systems:
			if absf(float(sy["t"]) - sz.sections[b + 11]) < 1e-3:
				hb0 = sy["hb"]
		assert_near(sz.sections[b + 12], hb0 * SurfZone.kr_gain(ph.y), 2e-3, "H_b x Kr^0.8")
		if sz.sections[b + 6] > 0.5 and i + 1 < sz.section_count:
			# соседний срез - не дальше, чем позволяет |grad S| = k(h) на глубине линии (без разрывов фазы)
			var dph := absf(sz.sections[b + 20] - sz.sections[b + st + 20])
			var p1 := Vector2(sz.sections[b + st], sz.sections[b + st + 1])
			var kl := SurfPhase.wavenumber(TAU / sz.sections[b + 11], sz.sections[b + 13])
			if dph > 1.3 * kl * p.distance_to(p1) + 0.05:
				jumps += 1
		if absf(p.x - Beach.BAY_X) < 60.0 and p.y > 50.0:
			bay_kr.append(sz.sections[b + 21])
		if p.x > -50.0 and p.x < 150.0:
			open_kr.append(sz.sections[b + 21])
	assert_eq(jumps, 0, "no phase jumps between linked sections")
	if bay_kr.size() > 0 and open_kr.size() > 0:
		var mb: float = bay_kr.reduce(func(x, y): return x + y) / bay_kr.size()
		var mo: float = open_kr.reduce(func(x, y): return x + y) / open_kr.size()
		print("    Kr: bay head %.2f, open beach %.2f" % [mb, mo])
		assert_lt(mb, mo, "bay head - rays diverge, lower waves")
	# время обрушения вдоль берега: фаза плавная - раскрытие со скоростью следа гребня, а не мгновенно
	o.free()
	(a[1] as Node).free()
	sz.free()


## SB1: фронт подходящей волны прибоя прячет старую пену (след бора); наборы волн; часы по фазе.
func test_front_hides_old_foam_and_sets() -> void:
	var a := _beach_zone()
	var sz: SurfZone = a[2]
	if sz.section_count == 0:
		fail("no sections")
		for x in a.slice(0, 3):
			x.free()
		return
	var st := SurfZone.STRIDE
	var b := (sz.section_count / 2) * st
	var p := Vector2(sz.sections[b], sz.sections[b + 1])
	var sh := Vector2(sz.sections[b + 2], sz.sections[b + 3])
	var hb := sz.sections[b + 12]
	var fronts := 0
	var hidden := 0
	for k in 120:
		var t := 1000.0 + k * 0.25
		for x in [-8.0, -4.0, -2.0, 0.0, 2.0, 5.0, 10.0]:
			var e := sz.surf_eval(p + sh * (x * hb), t)
			if e.w > 0.6:
				fronts += 1
				if e.z < 0.35:
					hidden += 1
	assert_gt(fronts, 5, "approaching fronts seen")
	assert_eq(hidden, fronts, "no old foam on the rising front")
	# часы по фазе: та же волна через период
	var c0 := SurfZone.phase_clock(3.0, 10.0, 100.0)
	var c1 := SurfZone.phase_clock(3.0, 10.0, 110.0)
	assert_near(c0.x, c1.x, 1e-6)
	assert_eq(c1.y, c0.y + 1.0)
	assert_near(SurfZone.phase_clock(3.0 + TAU, 10.0, 110.0).y, c0.y, 1e-6, "one wavelength further - one wave later")
	# наборы: 4 растущие волны раз в 45-80 с, среднее ~1
	var mean := 0.0
	var big := 0
	for k in 700:
		var w := SurfZone.wave_scale(float(k), Vector2(30.0, 40.0), 10.0)
		mean += w
		if w > 1.1:
			big += 1
	mean /= 700.0
	print("    sets: mean %.2f of H_b, %d waves > 1.1 H_b in 700" % [mean, big])
	# SB1.3: наборы мягче - итог в пределах Mariner (0.55..1.15, SurfZone.amp)
	assert_between(mean, 0.85, 1.0)
	assert_between(float(big), 60.0, 160.0, "about one big wave per set (every ~7 waves)")
	for x in a.slice(0, 3):
		x.free()


## Лёгкий SB3: пена моря (барашки FFT, обрушение по глубине) гаснет в полосе прибоя по h / d_b; обрушение по
## глубине - от нарисованной высоты.
func test_foam_weights_in_surf_band() -> void:
	assert_near(FoamModel.surf_far_weight(0.5, 1.0), 0.0, 1e-6, "surf band: no sea foam")
	assert_near(FoamModel.surf_far_weight(1.3, 1.0), 0.0, 1e-6)
	assert_near(FoamModel.surf_far_weight(4.0, 1.0), 1.0, 1e-6, "far: as before")
	assert_near(FoamModel.surf_far_weight(2.0, 0.0), 1.0, 1e-6, "no surf zone: as before")
	var w1 := FoamModel.surf_far_weight(2.0, 1.0)
	var w2 := FoamModel.surf_far_weight(3.0, 1.0)
	assert_true(w1 > 0.0 and w1 < w2 and w2 < 1.0, "smooth transition")
	assert_eq(FoamModel.depth_break_drawn(1.0, 0.5, 1.5, 1.2), 0.0, "drawn crest in the surf band - no blot")
	assert_gt(FoamModel.depth_break_drawn(2.5, 1.0, 6.0, 1.2), 0.0, "big crest offshore still breaks")
	assert_lt(FoamModel.depth_break_drawn(2.5, 0.4, 6.0, 1.2), FoamModel.depth_break_drawn(2.5, 1.0, 6.0, 1.2), "by the drawn (shoaled) height")


## Фаза для C++ ядра (shipcore SurfModel, k0 dot(dir, p)): в срезе и у соседа - фаза поля, смесь - линейная.
func test_physics_phase_encoding() -> void:
	var st := SurfZone.STRIDE
	var sec := PackedFloat32Array()
	var count := 30
	for s in count:
		var p := Vector2(120.0 + 3.0 * s, -40.0 + 0.4 * s * s * 0.1)
		var row := PackedFloat32Array()
		row.resize(st)
		row[0] = p.x
		row[1] = p.y
		row[6] = 1.0 if s + 1 < count else 0.0
		row[11] = 10.0
		row[20] = 400.0 + 0.11 * s + 0.002 * s * s      # фаза мира
		sec.append_array(row)
	var ph := SurfZone.physics_sections(sec, count)
	var worst := 0.0
	for s in count:
		var o := s * SurfZone.PHYS_STRIDE
		var q := Vector2(ph[o + 8], ph[o + 9]) * ph[o + 10]
		worst = maxf(worst, absf(q.dot(Vector2(sec[s * st], sec[s * st + 1])) - sec[s * st + 20]))
		if s + 1 < count:
			var p1 := Vector2(sec[(s + 1) * st], sec[(s + 1) * st + 1])
			worst = maxf(worst, absf(q.dot(p1) - sec[(s + 1) * st + 20]))
	assert_lt(worst, 0.02, "C++ phase = field phase at the sections")


## Лёгкий SB3: за валом бора - одеяло белой воды (свежая пена, тает за доли периода) и кружево (старая); карта
## «точка -> срез» без дыр внутри полосы (ступени кромки наката), полоса - до взбега наката.
func test_bore_blanket_and_map_holes() -> void:
	var t := 10.0
	var blanket := 0.0
	var late_fresh := 0.0
	var late_old := 0.0
	for k in 300:
		var d := k * 0.2
		blanket = maxf(blanket, SurfZone.bore(d, 3.0, 0.0, 1.6, 60.0, 2.0, t, 2.0).y)
		var b := SurfZone.bore(d, 9.0, 0.0, 1.6, 60.0, 2.0, t, 2.0)
		# далеко за валом (возраст > 4 с)
		if d < 8.0:
			late_fresh = maxf(late_fresh, b.y)
			late_old = maxf(late_old, b.z)
	assert_gt(blanket, 0.6, "white-water blanket behind the bore")
	assert_lt(late_fresh, 0.2, "the blanket tears and melts within a fraction of a period")
	assert_gt(late_old, 0.1, "lace stays longer")
	var n := SurfZone.MAP_N
	var mp := PackedFloat32Array()
	mp.resize(n * n * 2)
	for iz in range(10, 20):
		for ix in range(10, 20):
			mp[(iz * n + ix) * 2] = 5.0
	mp[(15 * n + 15) * 2] = 0.0
	SurfZone._fill_holes(mp)
	assert_eq(mp[(15 * n + 15) * 2], 5.0, "hole inside the band filled")
	assert_eq(mp[(15 * n + 25) * 2], 0.0, "outside the band - empty")
	assert_eq(mp[(15 * n + 15) * 2 + 1], 0.0, "other system untouched")
	assert_between(SurfZone.swash_reach(2.0, 10.0, 0.03), 20.0, 60.0, "map reaches the swash run-up on a gentle beach")
