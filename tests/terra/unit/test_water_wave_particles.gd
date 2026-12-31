extends "res://tests/terra/framework/test_case.gd"
## WT10: перенос Mariner tests/unit/test_wave_particles.gd.
## W21 этап 2: волновые частицы (WaveParticleModel - CPU-копия wp_update / wp_splat / wp_resolve): дисперсия,
## выпуск кильватера (условие Кельвина - поток в фазе, угол «усов», масштаб по Фруду), движение с групповой
## скоростью, деление (δ/3, A/3, то же начало) без скачка высоты фронта, гибель, затухание кольца ~1/ρ, уровни,
## сплат = прямая сумма; WaveParticles без GPU: источники (узлы, словари, своё судно), история пути -> отрезки следа.
## Физика видит поле частиц: тело качает на проходящем следе (C++ и GDScript), поле частиц C++ == GDScript.


## Terra (WT10): море - узел TerraOcean (в Mariner - автозагрузка Ocean), свой на каждый тест; тесты с судном,
## жидкостью, грузом и сценой игры Mariner не перенесены (их нет в Terra).
var Ocean: TerraOcean


func _new_ocean() -> void:
	if Ocean != null and is_instance_valid(Ocean):
		Ocean.free()
	Ocean = TerraOcean.new()
	add_child(Ocean)


const M := preload("res://addons/terra_water/core/wave_particle_model.gd")
const S := WaveParticleModel.STRIDE
const POS := Vector3(7000, 0, -7000)
const DEEP := 4000.0


func before_each() -> void:
	_new_ocean()
	Ocean.reset()
	Ocean.paused = false
	Ocean.wake_scale = 1.0


func after_each() -> void:
	var wp := Ocean.wave_particles
	if wp != null and wp.get_meta("test_only", false):
		Ocean.wave_particles = null
		if not wp.is_inside_tree():
			wp.free()
	Ocean.use_core = true
	Ocean._core_wp_v = -1
	Ocean._push_core()
	if Ocean != null and is_instance_valid(Ocean):
		Ocean.free()


func _flat_sea() -> void:
	Ocean.set_beaufort(0.0)
	for i in Ocean.TOTAL_WAVES:
		Ocean.amp[i] = 0.0
		Ocean.amp_target[i] = 0.0
	Ocean._update_q()
	Ocean._push_core()


# ---------------- дисперсия и выпуск ----------------

func test_dispersion_inverse_and_group_speed() -> void:
	for c in [1.0, 3.75, 8.0, 20.0]:
		var k := M.k_for_phase_speed(c, DEEP)
		assert_near(M.omega(k, DEEP) / k, c, 1e-6, "phase speed %.2f inverted" % c)
		assert_near(M.group_speed(k, DEEP), 0.5 * c, 1e-6, "deep water: c_g = c / 2")
	# мелководье: длинная волна - c_g -> sqrt(g h), быстрее sqrt(g h) волн нет
	var h := 10.0
	assert_near(M.group_speed(1e-4, h), sqrt(9.81 * h), 0.01)
	assert_eq(M.k_for_phase_speed(sqrt(9.81 * h) * 1.01, h), -1.0, "faster than sqrt(g h) - no such wave")
	var k2 := M.k_for_phase_speed(5.0, h)
	assert_near(M.omega(k2, h) / k2, 5.0, 1e-6, "finite depth inversion")


func test_wake_spec_kelvin_and_froude() -> void:
	# гидроцикл 3.2 м, 15 м/с (Fr ~2.7): волна ~ длины судна, поперечной нет
	var jet := M.wake_spec(3.2, 1.2, 0.25, 15.0, DEEP)
	assert_false(jet.is_empty())
	var kd: float = jet["div_k"]
	assert_near(M.omega(kd, DEEP) / kd, 15.0 * cos(jet["div_theta"]), 1e-6, "Kelvin: phase speed = V cos(theta)")
	assert_near(TAU / kd, 3.0 * 3.2, 1e-4, "short planing craft: wavelength clamped to 3 L")
	assert_eq(float(jet["tr_a"]), 0.0, "no transverse waves when planing")
	# контейнеровоз 242 м, 8 м/с (Fr ~0.16): λ расходящихся 2π (V cos55°)²/g, не короче половины ширины; поперечная
	# есть (c = V)
	var ship := M.wake_spec(242.0, 34.0, 12.0, 8.0, DEEP)
	assert_near(TAU / float(ship["div_k"]), maxf(TAU * pow(8.0 * cos(deg_to_rad(55.0)), 2.0) / 9.81, 17.0), 1e-3)
	var ks: float = ship["div_k"]
	assert_near(M.omega(ks, DEEP) / ks, 8.0 * cos(ship["div_theta"]), 1e-6, "Kelvin condition for the ship too")
	var narrow := M.wake_spec(60.0, 8.0, 3.0, 8.0, DEEP)
	assert_near(rad_to_deg(narrow["div_theta"]), 55.0, 0.01, "slender hull: the 55 deg divergent wave")
	assert_gt(float(ship["tr_a"]), 0.0, "slow ship has transverse waves")
	var kt: float = ship["tr_k"]
	assert_near(M.omega(kt, DEEP) / kt, 8.0, 1e-5, "transverse: phase speed = V")
	# относительно своей длины малое быстрое судно даёт много большую волну
	assert_gt(float(jet["a"]) / 3.2, float(ship["a"]) / 242.0 * 10.0)
	assert_between(float(jet["a"]), 0.1, 0.4, "jet ski wake amplitude ~ a few decimetres")
	# стоит / «Ship wake» 0 / нет осадки - волн нет
	assert_true(M.wake_spec(3.2, 1.2, 0.25, 0.2, DEEP).is_empty())
	assert_true(M.wake_spec(3.2, 1.2, 0.25, 15.0, DEEP, 0.0).is_empty())
	assert_true(M.wake_spec(3.2, 1.2, 0.0, 15.0, DEEP).is_empty())


func test_stream_is_in_phase() -> void:
	# соседние выпуски потока (начало сдвинуто на V dt, t0 на dt) в любой точке в одной фазе - гребни складываются
	var spec := M.wake_spec(3.2, 1.2, 0.25, 15.0, DEEP)
	var dt := M.emit_interval(spec, 15.0, DEEP)
	assert_between(dt, 0.04, 1.0)
	var f := Vector2(1, 0)
	var a := M.emit_wake(spec, Vector2(0, 0), f, 3.2, 1.2, 15.0, 10.0, DEEP, dt)
	var b := M.emit_wake(spec, Vector2(15.0 * dt, 0), f, 3.2, 1.2, 15.0, 10.0 + dt, DEEP, dt)
	assert_eq(a.size(), 2 * S, "two divergent particles (port, starboard)")
	var t := 13.0
	for x: Vector2 in [Vector2(20, 8), Vector2(-15, 12), Vector2(5, -30)]:
		for side in 2:
			var i := side * S
			var dir := Vector2(cos(a[i + 3]), sin(a[i + 3]))
			var w := M.omega(a[i + 7], DEEP)
			var pa := a[i + 7] * (x - Vector2(a[i], a[i + 1])).dot(dir) - w * (t - a[i + 2])
			var pb := b[i + 7] * (x - Vector2(b[i], b[i + 1])).dot(dir) - w * (t - b[i + 2])
			var d := wrapf(pa - pb, -PI, PI)
			assert_near(d, 0.0, 1e-3, "phase difference between consecutive emissions")
	# амплитуда частицы: сумма соседей по фронту ~ a (шаг потока = SPLIT_FRAC r)
	assert_near(a[4], float(spec["a"]) * minf(1.0, M.stream_spacing(15.0, M.group_speed(spec["div_k"], DEEP), spec["div_theta"], dt) / float(spec["div_r"])), 1e-6)


func test_center_moves_with_group_speed() -> void:
	var p := M.make(10.0, -5.0, 2.0, 0.3, 0.1, 4.0, 0.05, 0.7)
	var cg := M.group_speed(0.7, DEEP)
	var c := M.center(p, 0, 12.0, DEEP)
	assert_near(c, Vector2(10.0, -5.0) + Vector2(cos(0.3), sin(0.3)) * cg * 10.0, 1e-5)
	assert_near(M.amplitude(p, 0, 12.0, DEEP), 0.1 * exp(-10.0 / M.DAMP_TAU), 1e-7, "damping (front not wider than the split threshold)")
	var thin := M.make(0.0, 0.0, 0.0, 0.0, 0.1, 4.0, 0.5, 0.7)
	var arc := cg * 30.0 * 0.5
	assert_near(M.amplitude(thin, 0, 30.0, DEEP), 0.1 * exp(-30.0 / M.DAMP_TAU) * M.SPLIT_FRAC * 4.0 / arc, 1e-7, "an unsplit front thins out")
	# высота ядра: несущая с фазовой скоростью, огибающая - косинусный горб радиуса r
	var hv := M.kernel(p, 0, c, 12.0, DEEP)
	var w := M.omega(0.7, DEEP)
	var ph := 0.7 * (c - Vector2(10.0, -5.0)).dot(Vector2(cos(0.3), sin(0.3))) - w * 10.0
	assert_near(hv.x, M.amplitude(p, 0, 12.0, DEEP) * cos(ph), 1e-6)
	assert_near(hv.y, M.amplitude(p, 0, 12.0, DEEP) * w * sin(ph), 1e-6)
	assert_eq(M.kernel(p, 0, c + Vector2(4.01, 0), 12.0, DEEP), Vector2.ZERO, "compact support")


# ---------------- деление и гибель ----------------

func test_subdivision_keeps_front_continuous() -> void:
	var k := 0.7
	var cg := M.group_speed(k, DEEP)
	var r := 6.0
	var delta := 0.6
	var p := M.make(0.0, 0.0, 0.0, 0.0, 0.3, r, delta, k)
	# делится, когда дуга фронта ρ δ длиннее SPLIT_FRAC r
	var t_split := M.SPLIT_FRAC * r / (cg * delta)
	assert_false(M.wants_split(p, 0, t_split * 0.98, DEEP))
	assert_true(M.wants_split(p, 0, t_split * 1.02, DEEP))
	var before := M.step(p, PackedFloat32Array(), t_split * 0.98, DEEP, 100)
	assert_eq(before.size(), S, "not yet")
	var after := M.step(p, PackedFloat32Array(), t_split * 1.02, DEEP, 100)
	if not assert_eq(after.size(), 3 * S, "split into 3"):
		return
	for c in 3:
		var i := c * S
		assert_near(Vector3(after[i], after[i + 1], after[i + 2]), Vector3.ZERO, 1e-6, "same origin and t0")
		assert_near(after[i + 3], (c - 1) * delta / 3.0, 1e-6, "directions theta - d/3, theta, theta + d/3")
		assert_near(after[i + 4], 0.1, 1e-6, "amplitude / 3")
		assert_near(after[i + 6], delta / 3.0, 1e-6, "dispersion / 3")
	# высота на фронте до и после деления почти та же (ядро шире шага детей)
	var t := t_split * 1.02
	var c0 := M.center(p, 0, t, DEEP)
	var h1 := absf(M.height_at(p, c0, t, DEEP).x) + absf(M.height_at(p, c0, t, DEEP).y) / M.omega(k, DEEP)
	var h3 := absf(M.height_at(after, c0, t, DEEP).x) + absf(M.height_at(after, c0, t, DEEP).y) / M.omega(k, DEEP)
	assert_between(h3 / h1, 0.85, 1.05, "front amplitude continuous across the split")


func test_death_and_pool_limits() -> void:
	var p := M.make(0, 0, 0, 0, 0.05, 5.0, 0.1, 0.5)
	assert_true(M.alive(p, 0, 10.0, DEEP))
	assert_false(M.alive(p, 0, -0.1, DEEP), "not born yet")
	assert_false(M.alive(p, 0, M.MAX_AGE + 1.0, DEEP), "too old")
	var weak := M.make(0, 0, 0, 0, M.A_MIN * 0.9, 5.0, 0.1, 0.5)
	assert_eq(M.step(weak, PackedFloat32Array(), 0.5, DEEP, 10).size(), 0, "below A_MIN - dies")
	# дети слабее A_MIN не рождаются - частица не делится, её фронт разрежается и тает
	var faint := M.make(0, 0, 0, 0, M.A_MIN * 2.0, 1.0, 1.0, 0.5)
	var cgf := M.group_speed(0.5, DEEP)
	var t_split := M.SPLIT_FRAC * 1.0 / (cgf * 1.0)
	assert_eq(M.step(faint, PackedFloat32Array(), t_split * 1.2, DEEP, 10).size(), S, "kept, not split")
	assert_eq(M.step(faint, PackedFloat32Array(), t_split * 2.5, DEEP, 10).size(), 0, "thinned below A_MIN - dies")
	# пул почти полон - деления нет; переполнение - лишнее отброшено
	var many := PackedFloat32Array()
	for i in 10:
		many.append_array(M.make(0, 0, 0, 0, 0.5, 1.0, 1.0, 0.5))
	var full := M.step(many, PackedFloat32Array(), 5.0, DEEP, 11)
	assert_eq(full.size(), 10 * S, "pool fill above SPLIT_FILL - no split")
	var capped := M.step(many, M.make(0, 0, 0, 0, 0.5, 1.0, 1.0, 0.5), 5.0, DEEP, 10)
	assert_eq(capped.size(), 10 * S, "capacity")


func test_ring_amplitude_decays_with_radius() -> void:
	# кольцо от падения (пятно 3 м, воронка 1 м) вне ближней сетки
	var ring := M.emit_ring(0.0, 0.0, 0.0, 3.0, 1.0)
	assert_eq(ring.size(), M.RING_N * S)
	assert_near(M.height_at(ring, Vector2.ZERO, 0.0, DEEP).x, -1.0, 1e-4, "starts as the splash crater")
	var k := ring[7]
	var w := M.omega(k, DEEP)
	var cg := M.group_speed(k, DEEP)
	var parts := ring
	var peaks := {}
	var counts := {}
	var t := 0.0
	for step_i in 310:
		t = (step_i + 1) * 0.1
		parts = M.step(parts, PackedFloat32Array(), t, DEEP, 4096)
		for tt in [10, 30]:
			if step_i + 1 == tt * 10:
				# огибающая на фронте: |(h, vy/ω)| по окружности радиуса c_g t
				var best := 0.0
				for a in 36:
					var x := Vector2(cos(a * TAU / 36.0), sin(a * TAU / 36.0)) * cg * t
					var hv := M.height_at(parts, x, t, DEEP)
					best = maxf(best, Vector2(hv.x, hv.y / w).length())
				peaks[tt] = best
				counts[tt] = parts.size() / S
	if not assert_true(peaks.has(10) and peaks.has(30)):
		return
	assert_gt(int(counts[10]), M.RING_N, "ring subdivided as it spread")
	assert_gt(float(peaks[10]), 0.01)
	var ratio: float = peaks[30] / peaks[10]
	assert_between(ratio, 0.15, 0.6, "amplitude ~ 1/rho (x3 radius -> ~1/3, plus damping)")
	# дальше разреженный фронт тает и пул пустеет сам
	for step_i in 900:
		t += 0.1
		parts = M.step(parts, PackedFloat32Array(), t, DEEP, 4096)
	assert_eq(parts.size(), 0, "the ring dies out")


# ---------------- уровни и сплат ----------------

func test_levels_and_splat() -> void:
	var lv := M.level_windows(103.7, -51.2, 64, 1.0)
	assert_eq(lv.size(), 3)
	for l in 3:
		assert_near(lv[l].w, pow(4.0, l), 1e-6, "texel x4 per level")
		assert_near(lv[l].z, 64.0 * pow(4.0, l), 1e-6)
		assert_true(lv[l].x <= 103.7 and lv[l].x + lv[l].z >= 103.7, "window covers the centre")
	# λ 6 м, r 6 м -> уровень 0; λ 40 м (r 40) -> 1; λ 2 м < 3 текселей уровня 0 - не виден; ядро за окном 0 -> 1
	assert_eq(M.level_for(Vector2(100, -50), 6.0, TAU / 6.0, lv), 0)
	assert_eq(M.level_for(Vector2(100, -50), 40.0, TAU / 40.0, lv), 1)
	assert_eq(M.level_for(Vector2(100, -50), 2.0, TAU / 2.0, lv), -1)
	assert_eq(M.level_for(Vector2(lv[0].x + 3.0, -50), 6.0, TAU / 12.0, lv), 1, "footprint leaves window 0")
	# сплат = прямая сумма ядер в центрах текселей (до округления 2^-20)
	var parts := PackedFloat32Array()
	parts.append_array(M.make(95.0, -55.0, 0.0, 0.4, 0.2, 6.0, 0.2, TAU / 6.0))
	parts.append_array(M.make(110.0, -48.0, 1.0, 2.0, -0.15, 5.0, 0.2, TAU / 5.0))
	var t := 3.0
	var g: Array = M.splat(parts, t, DEEP, lv, 64)
	var f0: PackedFloat32Array = g[0]
	var worst := 0.0
	var nonzero := 0
	for tz in range(0, 64, 3):
		for tx in range(0, 64, 3):
			var x := Vector2(lv[0].x + tx + 0.5, lv[0].y + tz + 0.5)
			var want := M.height_at(parts, x, t, DEEP)
			var got := Vector2(f0[(tz * 64 + tx) * 2], f0[(tz * 64 + tx) * 2 + 1])
			worst = maxf(worst, (want - got).length())
			if absf(got.x) > 1e-3:
				nonzero += 1
	assert_lt(worst, 1e-5, "splat equals the direct sum")
	assert_gt(nonzero, 10)
	# half float для физики
	var hb := M.to_half_bytes(f0)
	assert_eq(hb.size(), 64 * 64 * 4)
	var i := (32 * 64 + 32) * 2
	assert_near(hb.decode_half(i * 2), f0[i], 1e-3)


func test_wake_arms_angle() -> void:
	# гидроцикл идёт прямо 20 с: «усы» следа - узкий клин (глиссирование, у́же угла Кельвина 19.5°)
	var V := 15.0
	var spec := M.wake_spec(3.2, 1.2, 0.25, V, DEEP)
	var dt := M.emit_interval(spec, V, DEEP)
	var parts := PackedFloat32Array()
	var t := 0.0
	var acc := 0.0
	while t < 20.0:
		t += 0.05
		acc += 0.05
		var em := PackedFloat32Array()
		while acc >= dt:
			acc -= dt
			em.append_array(M.emit_wake(spec, Vector2(V * (t - acc), 0.0), Vector2(1, 0), 3.2, 1.2, V, t - acc, DEEP, dt))
		parts = M.step(parts, em, t, DEEP, 16384)
	var boat := Vector2(V * t, 0.0)
	var max_ang := 0.0
	var n := 0
	for j in parts.size() / S:
		var c := M.center(parts, j * S, t, DEEP)
		var back := boat.x - c.x
		if back > 30.0:
			max_ang = maxf(max_ang, rad_to_deg(atan2(absf(c.y), back)))
			n += 1
	assert_gt(n, 20, "a stream of particles behind the craft")
	assert_between(max_ang, 3.0, 19.5, "wake arm half-angle (planing craft - narrower than Kelvin)")
	assert_lt(parts.size() / S, 3000, "one jet ski stays within a few thousand particles")


# ---------------- WaveParticles (без GPU) ----------------

func test_emitters_and_wake_segments() -> void:
	var wp := WaveParticles.new()
	wp.set_meta("test_only", true)
	# словарь Ocean.add_wave_emitter -> нормализация (водоизмещение -> осадка)
	var e := WaveParticles.normalize_emitter({"pos": Vector3(1, 2, 3), "vel": Vector3(3, 0, 4), "length": 10.0,
		"beam": 3.0, "displacement": 9.0}, 1000.0)
	assert_near(e["pos"], Vector2(1, 3), 1e-6)
	assert_near(e["fwd"], Vector2(0.6, 0.8), 1e-6)
	assert_near(float(e["speed"]), 5.0, 1e-6)
	assert_near(float(e["draft"]), 9000.0 / (1000.0 * 10.0 * 3.0 * 0.6), 1e-6, "draft from displacement")
	assert_true(WaveParticles.normalize_emitter({}).is_empty())
	# путь: прямо на +x 15 м/с 60 с - история прорежена, отрезки новые первыми, не больше заданного числа
	var t := 0.0
	var emitted := 0
	var t_keep := Ocean.time
	while t < 60.0:
		t += 0.1
		Ocean.time = t
		var st := {"id": 77, "pos": Vector2(15.0 * t, 0.0), "fwd": Vector2(1, 0), "speed": 15.0, "length": 3.2,
			"beam": 1.2, "draft": 0.25, "foam": 1.0}
		emitted += wp.emit_for(st, t, 0.1, DEEP, 1.0).size() / S
	assert_between(emitted, int(60.0 / 0.4), int(60.0 / 0.04) * 3, "a steady stream")
	var hist: Array = wp._state[77]["hist"]
	assert_between(hist.size(), 15, 35, "history thinned with age")
	var gaps_ok := true
	for i in range(1, hist.size()):
		var age := t - (hist[i] as Vector4).z
		var gap := (hist[i] as Vector4).z - (hist[i - 1] as Vector4).z
		if gap > maxf(2.5, 0.6 * age + 2.0):
			gaps_ok = false
	assert_true(gaps_ok, "spacing grows with age, no holes")
	var segs := wp.wake_segments(10)
	assert_eq(segs.size(), 10 * FoamModel.WAKE_SEG, "max segments")
	assert_lt(segs[5], 1.5, "newest first (age of the newer end)")
	var prev := -1.0
	for i in 10:
		var age_b := segs[i * FoamModel.WAKE_SEG + 5]
		assert_true(age_b >= prev, "sorted by age")
		prev = age_b
	wp.clear()
	assert_eq(wp.wake_segments(10).size(), 0, "clear() drops the wake history")
	wp.free()
	Ocean.time = t_keep


func test_add_wave_emitter_api() -> void:
	var id := Ocean.add_wave_emitter({"pos": POS, "vel": Vector3(5, 0, 0), "length": 30.0, "beam": 6.0, "draft": 1.5})
	assert_gt(id, 0)
	var n := Node3D.new()
	n.set_script(load("res://addons/terra_water/runtime/test_craft.gd"))
	add_child(n)                       # TestCraft регистрируется сам (группа wave_emitters)
	var ids := []
	for d in Ocean.wave_emitters():
		ids.append(d["id"])
	assert_true(ids.has(id), "dictionary emitter listed")
	assert_true(ids.has(n.get_instance_id()), "node emitter listed")
	Ocean.update_wave_emitter(id, {"vel": Vector3(0, 0, 9)})
	for d in Ocean.wave_emitters():
		if d["id"] == id:
			assert_near(d["vel"], Vector3(0, 0, 9), 1e-6, "update merges")
	Ocean.remove_wave_emitter(id)
	n.queue_free()
	await frames(1)
	assert_eq(Ocean.wave_emitters().size(), 0, "removed / freed")


# ---------------- физика видит след ----------------

## Поле частиц одного уровня вокруг POS (64 м, тексель 1 м) в момент t -> WaveParticles (только данные физики).
func _field(parts: PackedFloat32Array, t: float, wp: WaveParticles) -> void:
	var lv := PackedVector4Array([Vector4(POS.x - 32.0, POS.z - 32.0, 64.0, 1.0)])
	var g: Array = M.splat(parts, t, DEEP, lv, 64)
	wp.phys_bytes[0] = M.to_half_bytes(g[0])
	wp.phys_n[0] = 64
	wp.phys_texel[0] = 1.0
	wp.phys_origin[0] = Vector2(POS.x - 32.0, POS.z - 32.0)
	wp.phys_time[0] = t
	wp.phys_version += 1


## Гидроцикл прошёл в 6 м от тела: частицы за 12 с выпуска (относительно Ocean.time).
func _passing_wake() -> PackedFloat32Array:
	var V := 15.0
	var spec := M.wake_spec(3.2, 1.2, 0.25, V, DEEP)
	var dt := M.emit_interval(spec, V, DEEP)
	var t0 := Ocean.time - 12.0
	var parts := PackedFloat32Array()
	var t := t0
	while t < Ocean.time:
		var x := POS.x - 170.0 + V * (t - t0)
		parts.append_array(M.emit_wake(spec, Vector2(x, POS.z - 6.0), Vector2(1, 0), 3.2, 1.2, V, t, DEEP, dt))
		t += dt
	return parts


func test_core_matches_gdscript_wave_field() -> void:
	if Ocean.core == null or not Ocean.core.has_method(&"set_wave_field"):
		skip("no shipcore library with wave particles")
		return
	_flat_sea()
	var wp := WaveParticles.new()
	wp.set_meta("test_only", true)
	Ocean.wave_particles = wp
	_field(_passing_wake(), Ocean.time - 0.1, wp)          # данные на 0.1 с старше - высота досчитывается по vy
	# уровень 1 - ровный подъём 0.2 м
	var b := PackedByteArray()
	b.resize(16 * 16 * 4)
	for i in 16 * 16:
		b.encode_half(i * 4, 0.2)
		b.encode_half(i * 4 + 2, 0.05)
	wp.phys_bytes[1] = b
	wp.phys_n[1] = 16
	wp.phys_texel[1] = 4.0
	wp.phys_origin[1] = Vector2(POS.x - 30.0, POS.z - 30.0)
	wp.phys_time[1] = Ocean.time
	Ocean._core_wp_v = -1
	Ocean._push_core()
	var worst := 0.0
	var worst_v := 0.0
	for iz in 9:
		for ix in 9:
			var x := POS.x - 40.0 + ix * 10.0 + 0.37
			var z := POS.z - 40.0 + iz * 10.0 - 0.21
			Ocean.use_core = true
			Ocean.sample(x, z)
			var hc := Ocean.out_height
			var vc := Ocean.out_velocity
			Ocean.use_core = false
			Ocean.sample(x, z)
			worst = maxf(worst, absf(hc - Ocean.out_height))
			worst_v = maxf(worst_v, (vc - Ocean.out_velocity).length())
	assert_lt(worst, 1e-4, "height C++ == GDScript")
	assert_lt(worst_v, 1e-4, "velocity C++ == GDScript")
	Ocean.use_core = true
	Ocean.sample(POS.x - 20.0, POS.z - 20.0)
	assert_near(Ocean.out_height, Ocean.sea_level + 0.2 + 0.05 * 0.0 + _l0_at(wp, POS.x - 20.0, POS.z - 20.0), 2e-3, "levels add up")
	Ocean.wave_physics = false
	Ocean._push_core()
	Ocean.sample(POS.x - 20.0, POS.z - 20.0)
	assert_near(Ocean.out_height, Ocean.sea_level, 1e-6, "wave_physics = false - not seen")
	Ocean.wave_physics = true


func _l0_at(wp: WaveParticles, x: float, z: float) -> float:
	var r := Ocean.wp_raw(wp.phys_bytes[0], wp.phys_n[0], wp.phys_texel[0], wp.phys_origin[0], x, z)
	return r.x + r.y * clampf(Ocean.time - wp.phys_time[0], -0.1, 0.25)


# ---------------- в сцене Weather Simulation ----------------
