extends "res://tests/terra/framework/test_case.gd"
## WT10: перенос Mariner tests/unit/test_rogue_breaking.gd (цель - неподвижная точка вместо судна).
## Обрушение волны-убийцы в открытом море (правка 30.10, по Alagan Chella et al. 2016): у точки встречи гребень
## наклоняется вперёд - передний склон круче тыла, вершина вынесена вперёд, без перехлёста; пена осыпается по
## фронту (стадия по росту пакета). Физика (C++ и GDScript) видит тот же профиль; обращение смещения у крутого
## фронта сходится. Трубы в открытом море нет (ныряющий гребень выключен).


## Terra (WT10): море - узел TerraOcean (в Mariner - автозагрузка Ocean), свой на каждый тест; тесты с судном,
## жидкостью, грузом и сценой игры Mariner не перенесены (их нет в Terra).
var Ocean: TerraOcean


func _new_ocean() -> void:
	if Ocean != null and is_instance_valid(Ocean):
		Ocean.free()
	Ocean = TerraOcean.new()
	add_child(Ocean)



## Профиль только пакета вдоль хода через точку f (м над уровнем; -200..200 м): метка - Ньютоном по
## смещению пакета (как в Ocean.sample), высота - пакета в метке.
## Terra: волна-убийца к неподвижной цели в начале координат (в Mariner - к судну сцены игры).
func _rogue() -> RogueWave:
	var rw := RogueWave.new()
	rw.ocean = Ocean
	var tg := Node3D.new()
	add_child(tg)
	rw.target = tg
	add_child(rw)
	return rw


func _profile(t: float, f: Vector2, half := 200, along := true) -> PackedFloat32Array:
	var dir := Ocean.rogue_dir
	var out := PackedFloat32Array()
	var ax := dir if along else Vector2(-dir.y, dir.x)
	for i in 2 * half + 1:
		var x := f + ax * float(-half + i)
		var q := x
		for it in 8:
			Ocean._rogue_eval(q.x, q.y, t)
			var res := (q - x).dot(dir) + Vector2(Ocean._r_d.x, Ocean._r_d.z).dot(dir)
			q -= dir * (res / maxf(Ocean._r_j, 0.2))
		Ocean._rogue_eval(q.x, q.y, t)
		out.append(Ocean._r_d.y)
	return out


## Наклон фронта и тыла у главного гребня, вынос вершины: (макс. уклон впереди, макс. уклон позади, место вершины).
func _shape(h: PackedFloat32Array) -> Vector3:
	var ic := 0
	for i in h.size():
		if h[i] > h[ic]:
			ic = i
	var front := 0.0
	var rear := 0.0
	for i in range(maxi(ic - 60, 1), mini(ic + 60, h.size() - 1)):
		var sl := h[i + 1] - h[i]          # на 1 м
		if i >= ic:
			front = maxf(front, -sl)
		else:
			rear = maxf(rear, sl)
	return Vector3(front, rear, ic - 200)


func test_crest_leans_and_spills_at_the_meeting_point() -> void:
	var rw := _rogue()
	assert_false(rw.plunge, "no plunging tube in the open sea")
	var time0 := Ocean.time
	var k0 := Ocean.rogue_k
	rw.spawn(24.0, 0.0, 200.0, 0.0, 650.0, RogueWave.Kind.WALL)
	assert_false(Ocean.rogue_curl_on, "the curl record is off for the rogue")
	var t_meet := Ocean.time + 200.0
	assert_near(Ocean.rogue_spill(t_meet), 1.0, 0.05, "breaking at the meeting point")
	assert_lt(Ocean.rogue_spill(Ocean.time + 30.0), 0.05, "not yet far away")
	assert_near(Ocean.rogue_lean(t_meet), Ocean.ROGUE_LEAN, 0.2)
	var h := _profile(t_meet, Ocean.rogue_focus)
	var sh := _shape(h)
	print("    at the meeting point: front slope %.2f, rear %.2f, crest %+.0f m from the focus, height %.1f m" % [sh.x, sh.y, sh.z, h[int(sh.z) + 200]])
	assert_gt(sh.x, 2.0 * sh.y, "front much steeper than the back")
	assert_between(sh.x, 0.6, 2.5, "front ~35-65°, not a vertical wall or a fold")
	assert_gt(sh.z, 5.0, "crest carried forward")
	# за 70 с до фокуса (рост ~0.74 - ещё не ломается) - почти симметричный гребень у центра пакета
	var te := t_meet - 70.0
	assert_lt(Ocean.rogue_spill(te), 0.01)
	var s0 := _shape(_profile(te, Ocean.rogue_center(te)))
	print("    early: front %.2f, rear %.2f" % [s0.x, s0.y])
	assert_lt(s0.x, 1.6 * s0.y + 0.02, "no lean before breaking")
	# вся вода (море + пакет): обращение смещения у крутого фронта сошлось; C++ = GDScript
	Ocean.time = t_meet
	Ocean._push_core()
	var dir := Ocean.rogue_dir
	var worst := 0.0
	var md := 0.0
	var core0: bool = Ocean.use_core
	for i in 120:
		var p := Ocean.rogue_focus + dir * (-30.0 + i * 0.5)
		Ocean.use_core = false
		Ocean.sample(p.x, p.y)
		var hg := Ocean.out_height
		var lab: Vector2 = Ocean._near_p
		if not Ocean.fft_active():
			var dd := Ocean.displacement(lab.x, lab.y, Ocean.time)
			Ocean._rogue_eval(lab.x, lab.y, Ocean.time)
			var back := lab + Vector2(dd.x + Ocean._r_d.x, dd.z + Ocean._r_d.z)
			worst = maxf(worst, back.distance_to(p))
		if Ocean.core != null:
			Ocean.use_core = true
			Ocean.sample(p.x, p.y)
			md = maxf(md, absf(Ocean.out_height - hg))
	Ocean.use_core = core0
	print("    whole sea at the steep front: label miss %.3f m, C++ vs GDScript %.3f m" % [worst, md])
	assert_lt(worst, 0.15, "label inversion converged")
	assert_lt(md, 0.1, "C++ core sees the same leaning crest")
	rw.active = false
	Ocean.rogue_active = false
	Ocean.rogue_k = k0
	Ocean.time = time0


## Шейдеры: наклон гребня в пакете и в копиях для жидкости и брызг (через c.w), пена - осыпь по фронту, а не
## «белая гора» по сжатию (порог 0.12 закрашивал весь гребень 24-метровой волны).
func test_shaders_use_lean_and_spill() -> void:
	var ro := FileAccess.get_file_as_string("res://addons/terra_water/shaders/rogue.gdshaderinc")
	assert_has(ro, "float lean = max(rogue_c.w - 1.0, 0.0) * a * 0.5 * curl_k;")
	assert_has(ro, "float rogue_spill_foam(vec2 p, float t)")
	var oc := FileAccess.get_file_as_string("res://addons/terra_water/shaders/ocean_fft.gdshaderinc")
	assert_has(oc, "rogue_spill_foam(p, ocean_time)")
	assert_false(oc.contains("smoothstep(0.12, 0.3, r_fold0)"), "no white mountain from the packet squeeze")
	for f in ["res://addons/terra_water/shaders/particles/common.glsl.inc"]:
		var g := FileAccess.get_file_as_string(f)
		assert_has(g, "float L = max(P.rogue_c.w - 1.0, 0.0);", "%s: leaning crest for fluid / spray" % f)
	var c: Array = Ocean.shader_rogue()
	assert_true((c[2] as Vector4).w < 0.5 or (c[2] as Vector4).w >= 1.0, "c.w: off, or 1 + lean")


## Виды волны-убийцы: стена - длинный фронт; пирамида - короткий пик, растёт и гаснет быстро; три сестры - три
## гребня почти одной высоты подряд; дыра - в точке встречи глубокая впадина, гребень - следом.
func test_kinds() -> void:
	var rw := _rogue()
	var time0 := Ocean.time
	var k0 := Ocean.rogue_k
	var lam := 8.0 * 24.0
	var res := {}
	for kd in [RogueWave.Kind.WALL, RogueWave.Kind.HOLE, RogueWave.Kind.SISTERS, RogueWave.Kind.PYRAMID]:
		Ocean.time = time0
		rw.spawn(24.0, 0.0, 200.0, 0.0, 650.0, kd)
		assert_eq(rw.kind, kd)
		var tm := Ocean.time + 200.0
		var f := Ocean.rogue_focus
		var h := _profile(tm, f, 500)
		var hmax := 0.0
		var hmin := 0.0
		for v in h:
			hmax = maxf(hmax, v)
			hmin = minf(hmin, v)
		# гребни выше 0.8 наибольшего
		var crests := 0
		for i in range(1, h.size() - 1):
			if h[i] > h[i - 1] and h[i] >= h[i + 1] and h[i] > 0.8 * hmax:
				crests += 1
		# поперёк: высота гребня в стороне (300 м) от центра
		var ic := 0
		for i in h.size():
			if h[i] > h[ic]:
				ic = i
		var cp := f + Ocean.rogue_dir * float(ic - 500)
		var lat := _profile(tm, cp, 300, false)
		var side := maxf(lat[0], lat[lat.size() - 1]) / maxf(lat[300], 0.01)
		var near_min := 0.0
		for i in range(480, 521):
			near_min = minf(near_min, h[i])
		res[kd] = {"max": hmax, "min": hmin, "crests": crests, "side": side, "near_min": near_min,
			"spill_early": Ocean.rogue_spill(tm - 40.0), "sl": Ocean.rogue_sigma_l, "sc": Ocean.rogue_sigma_c}
		print("    %s: crest %.1f m, trough %.1f m, crests > 0.8 max: %d, at 300 m aside %.2f, at the meeting point min %.1f m, breaking 40 s before %.2f" % [
			RogueWave.KIND_KEYS[kd], hmax, hmin, crests, side, near_min, res[kd]["spill_early"]])
	assert_gt(res[RogueWave.Kind.WALL]["side"], 0.6, "wall: long front")
	assert_lt(res[RogueWave.Kind.PYRAMID]["side"], 0.3, "pyramid: short front")
	assert_lt(res[RogueWave.Kind.PYRAMID]["sc"], lam * 0.81)
	assert_lt(res[RogueWave.Kind.PYRAMID]["spill_early"], res[RogueWave.Kind.WALL]["spill_early"] - 0.3, "pyramid grows and fades faster")
	assert_true(res[RogueWave.Kind.SISTERS]["crests"] >= 3, "three sisters: three crests in a row")
	assert_true(res[RogueWave.Kind.WALL]["crests"] <= 2, "wall: one or two big crests")
	assert_lt(res[RogueWave.Kind.HOLE]["near_min"], -0.6 * res[RogueWave.Kind.HOLE]["max"], "hole: deep trough at the meeting point")
	# случайный вид - из всех четырёх
	var seen := {}
	for i in 60:
		rw.spawn(24.0, 0.0, 200.0)
		seen[rw.kind] = true
	assert_eq(seen.size(), 4, "auto picks every kind")
	rw.active = false
	Ocean.rogue_active = false
	Ocean.rogue_focus_len = 1.0
	Ocean.rogue_k = k0
	Ocean.time = time0



func before_each() -> void:
	_new_ocean()


func after_each() -> void:
	if Ocean != null and is_instance_valid(Ocean):
		Ocean.free()
