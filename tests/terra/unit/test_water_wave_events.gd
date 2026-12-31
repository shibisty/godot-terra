extends "res://tests/terra/framework/test_case.gd"
## WT10: перенос Mariner tests/unit/test_wave_events.gd.
## W21 этап 2: дальние события аналитически (WaveEvents; шейдеры - wave_events.gdshaderinc, физика - OceanModel C++):
## кольцо Коши-Пуассона (асимптотика = интеграл Ханкеля, энергия сохраняется и расползается, пик ~1/t, фронт на
## мелководье не быстрее sqrt(g h), пакет на глубокой воде идёт с c_g пика спектра), длинная волна (крючок цунами:
## скорость, форма), API Ocean (ring_event, trigger_long_wave, снятие, выборка воды C++ == GDScript, маршрут
## всплесков вне ближней сетки), сохранение (события не сохраняются, источники волн остаются).


## Terra (WT10): море - узел TerraOcean (в Mariner - автозагрузка Ocean), свой на каждый тест; тесты с судном,
## жидкостью, грузом и сценой игры Mariner не перенесены (их нет в Terra).
var Ocean: TerraOcean


func _new_ocean() -> void:
	if Ocean != null and is_instance_valid(Ocean):
		Ocean.free()
	Ocean = TerraOcean.new()
	add_child(Ocean)


const W := preload("res://addons/terra_water/core/wave_events.gd")
const POS := Vector3(7000, 0, -7000)


func before_each() -> void:
	_new_ocean()
	Ocean.reset()
	Ocean.paused = false
	_flat_sea()


func after_each() -> void:
	Ocean.clear_wave_events()
	Ocean.use_core = true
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


# ---------------- кольцо Коши-Пуассона ----------------

func test_asymptotic_matches_hankel_integral() -> void:
	var a := -2.0
	var rad := 7.0
	for h in [4000.0, 20.0]:
		var worst := 0.0
		var scale := 0.0
		for tau in [10.0, 30.0]:
			for r in [40.0, 60.0, 90.0, 120.0]:
				var asym := W.cp_eval(r, tau, a, rad, h).x
				var num := W.cp_integral(r, tau, a, rad, h, 6000)
				worst = maxf(worst, absf(asym - num))
				scale = maxf(scale, absf(num))
		assert_lt(worst, 0.2 * scale, "stationary phase vs Hankel integral, depth %.0f m (worst %.4f of %.4f)" % [h, worst, scale])


func test_energy_conserved_peak_decays() -> void:
	var a := -2.0
	var rad := 7.0
	var h := 4000.0
	var e := {}
	var peak := {}
	for tau in [20.0, 40.0, 80.0]:
		# ∫ η² r dr по пакету (потенциальная энергия на радиан / ρg)
		var s := 0.0
		var dr := 0.25
		var r := dr * 0.5
		while r < 900.0:
			var v := W.cp_eval(r, tau, a, rad, h).x
			s += v * v * r * dr
			r += dr
		e[tau] = s
		peak[tau] = W.ring_peak(tau, a, rad, h)
	assert_near(float(e[40.0]) / float(e[20.0]), 1.0, 0.1, "energy conserved while the packet spreads")
	assert_near(float(e[80.0]) / float(e[20.0]), 1.0, 0.1)
	# начальная потенциальная энергия гауссова горба: ∫ η0² r dr = A² R² / 4; асимптотика несёт половину (вторая -
	# кинетическая)
	assert_near(float(e[20.0]), 0.5 * a * a * rad * rad / 4.0, 0.15 * a * a * rad * rad / 8.0, "half of the initial potential energy")
	assert_near(float(peak[40.0]) / float(peak[20.0]), 0.5, 0.08, "packet amplitude ~ 1/t")
	assert_near(float(peak[80.0]) / float(peak[40.0]), 0.5, 0.08)
	assert_lt(float(peak[20.0]), W.ring_peak_bound(20.0, a, rad, h) * 1.01, "cheap bound is an upper bound")


func test_leading_wave_speed_and_dispersion() -> void:
	var a := -2.0
	var rad := 7.0
	# мелководье 10 м: впереди sqrt(g h) t волны нет
	var h := 10.0
	var c0 := sqrt(9.81 * h)
	for tau in [20.0, 60.0]:
		assert_eq(W.cp_eval(c0 * tau * 1.01, tau, a, rad, h), Vector3.ZERO, "nothing ahead of sqrt(g h) t")
		assert_gt(absf(W.cp_wave(c0 * tau * 0.8, tau, a, rad, h).x), 1e-4, "long waves just behind the front")
	# глубокая вода: пик пакета идёт с групповой скоростью волны k = √3/R (максимум спектра горба × k^1.5)
	var hd := 4000.0
	var tau2 := 40.0
	var best := 0.0
	var r_best := 0.0
	var r := 1.0
	while r < 600.0:
		var amp := absf(W.cp_wave(r, tau2, a, rad, hd).x)
		if amp > best:
			best = amp
			r_best = r
		r += 0.5
	var cg := W.group_speed(sqrt(3.0) / rad, hd)
	assert_near(r_best / tau2, cg, cg * 0.05, "packet peak moves at c_g(√3/R)")
	# дисперсия: снаружи - длинные волны, внутри - короткие
	assert_gt(W.stationary_k(10.0, hd), W.stationary_k(20.0, hd) * 3.9, "k ~ 1/v²: short waves trail")
	# отсечение в шейдерах (ring_reach) не теряет заметного
	var reach := W.ring_reach(tau2, rad, hd)
	assert_lt(absf(W.cp_wave(reach.x * 0.9, tau2, a, rad, hd).x), best * 1e-3, "nothing inside r_min")
	assert_lt(absf(W.cp_wave(reach.y * 1.1, tau2, a, rad, hd).x), best * 0.05, "little beyond r_max")


func test_energy_to_ring_parameters() -> void:
	var r60 := W.ring_radius(6.0e7)
	assert_between(r60, 5.0, 10.0, "60 MJ - crater ~7 m")
	assert_gt(W.ring_radius(1e12), 50.0)
	var a := W.ring_amplitude(6.0e7, r60, 1025.0)
	assert_near(1025.0 * 9.81 * PI * a * a * r60 * r60 / 4.0, W.RING_SHARE * 6.0e7, 1.0, "potential energy = share of E")
	assert_lt(W.ring_amplitude(1e18, 10.0), 5.0 + 1e-6, "capped at R / 2")


# ---------------- длинная волна ----------------

func test_long_wave_hook() -> void:
	# длинная волна на мелководье: c = sqrt(g h); на глубине короткая - дисперсия
	var lw := W.make_long_wave(3.0, 2000.0, Vector2(1, 0), Vector2.ZERO, 0.0, 2000.0, 20.0)
	assert_near(float(lw["c"]), sqrt(9.81 * 20.0), 0.2, "phase speed sqrt(g h) for a long wave")
	var u: Array = W.long_wave_uniforms(lw)
	var e0 := W.long_wave_at(0.0, 0.0, 0.0, u[0], u[1], u[2])
	assert_near(e0.x, 3.0, 1e-6, "crest at the packet centre")
	var t := 30.0
	var e1 := W.long_wave_at(float(lw["c"]) * t, 0.0, t, u[0], u[1], u[2])
	assert_near(e1.x, 3.0, 1e-4, "travels at c")
	# vy = ∂η/∂t (численно)
	var x := 150.0
	var dt := 1e-3
	var num := (W.long_wave_at(x, 0.0, 5.0 + dt, u[0], u[1], u[2]).x - W.long_wave_at(x, 0.0, 5.0 - dt, u[0], u[1], u[2]).x) / (2.0 * dt)
	assert_near(W.long_wave_at(x, 0.0, 5.0, u[0], u[1], u[2]).w, num, 1e-3, "vertical velocity")
	assert_eq(W.long_wave_at(1e6, 0.0, 0.0, u[0], u[1], u[2]), Vector4.ZERO, "outside the packet")
	assert_eq(W.long_wave_uniforms({})[2].y, 0.0, "off")


# ---------------- Ocean: API, физика, снятие ----------------

func test_ring_event_raises_water_core_and_gdscript() -> void:
	Ocean.ring_event(POS, 6.0e7)
	assert_eq(Ocean.ring_events.size(), 1)
	var ev: Array = Ocean.ring_events[0]
	assert_lt((ev[0] as Vector4).w, 0.0, "explosion - a crater")
	Ocean.time += 20.0
	Ocean._push_core()
	var worst := 0.0
	var seen := 0.0
	for i in 40:
		var x := POS.x + 30.0 + i * 3.0
		Ocean.use_core = false
		Ocean.sample(x, POS.z + 7.0)
		var hg := Ocean.out_height
		var vg := Ocean.out_velocity
		seen = maxf(seen, absf(hg - Ocean.sea_level))
		if Ocean.core and Ocean.core.has_method(&"set_events"):
			Ocean.use_core = true
			Ocean.sample(x, POS.z + 7.0)
			worst = maxf(worst, absf(Ocean.out_height - hg) + (Ocean.out_velocity - vg).length())
	assert_gt(seen, 0.02, "the ring is in the water height (physics)")
	assert_lt(worst, 1e-6, "C++ == GDScript")
	# униформы: число, отсечение
	var u: Array = Ocean.ring_uniforms()
	assert_eq(u[2], 1)
	var b: Vector4 = (u[1] as PackedVector4Array)[0]
	assert_true(b.y < b.z, "r_min < r_max")
	# не больше MAX_RINGS, старые уходят
	for i in 6:
		Ocean.ring_event(POS + Vector3(i * 100.0, 0, 0), 6.0e7)
	assert_eq(Ocean.ring_events.size(), W.MAX_RINGS)
	# снятие: старше RING_LIFE
	Ocean.time += W.RING_LIFE + 10.0
	Ocean._events_step(1.0)
	assert_eq(Ocean.ring_events.size(), 0, "expired")
	# мелкое событие не создаётся
	Ocean.ring_event(POS, 1.0)
	assert_eq(Ocean.ring_events.size(), 0)


func test_long_wave_lifts_the_sea() -> void:
	Ocean.set_depth(30.0)
	Ocean.trigger_long_wave(2.0, 900.0, Vector2(1, 0), Vector2(POS.x, POS.z))
	Ocean._push_core()
	Ocean.use_core = false
	Ocean.sample(POS.x, POS.z)
	assert_near(Ocean.out_height, Ocean.sea_level + 2.0, 1e-3, "crest at the packet centre")
	assert_gt(Ocean.out_velocity.x, 0.1, "water moves with the crest")
	if Ocean.core and Ocean.core.has_method(&"set_events"):
		Ocean.use_core = true
		Ocean.sample(POS.x + 37.0, POS.z)
		var hc := Ocean.out_height
		var vc := Ocean.out_velocity
		Ocean.use_core = false
		Ocean.sample(POS.x + 37.0, POS.z)
		assert_near(hc, Ocean.out_height, 1e-5, "C++ == GDScript")
		assert_near(vc, Ocean.out_velocity, 1e-5)
	Ocean.clear_wave_events()
	Ocean._push_core()
	Ocean.sample(POS.x, POS.z)
	assert_near(Ocean.out_height, Ocean.sea_level, 1e-6, "cleared")


func test_splash_routing_outside_near_grid() -> void:
	# без ближней сетки (headless) всплеск «вне сетки»: сильный - кольцо аналитически, слабый - кольцо частиц
	assert_false(Ocean.near_contains(POS))
	var wp := WaveParticles.new()
	Ocean.wave_particles = wp
	var hits := []
	var cb := func(p: Vector3, _r: float, _e: float): hits.append(p)
	Ocean.splash_effects.connect(cb)
	Ocean.splash(POS, 10.0, 6.0e7)
	assert_eq(Ocean.ring_events.size(), 1, "explosion outside the grid - far ring event")
	Ocean.splash(POS + Vector3(5, 0, 0), 1.0, 2.0e4)
	assert_eq(Ocean.ring_events.size(), 1)
	assert_eq(wp._ring_q.size(), WaveParticleModel.RING_N * WaveParticleModel.STRIDE, "crate - a ring of wave particles")
	Ocean.splash(POS, 7.0, 3.0e6, false)
	assert_eq(hits.size(), 2, "splash_effects (spray, sound) except when fx = false (bow slam has its own)")
	Ocean.splash_effects.disconnect(cb)
	Ocean.wave_particles = null
	wp.free()


func test_events_are_transient_emitters_stay() -> void:
	Ocean.ring_event(POS, 6.0e7)
	Ocean.trigger_long_wave(1.0, 500.0, Vector2(0, 1), Vector2.ZERO)
	var id := Ocean.add_wave_emitter({"pos": POS, "vel": Vector3(4, 0, 0), "length": 20.0, "beam": 5.0})
	var st := Ocean.save_state()
	for k in st:
		assert_false(str(k).contains("ring") or str(k).contains("long_wave") or str(k).contains("emitter"), "not saved: " + str(k))
	Ocean.load_state(st)
	assert_eq(Ocean.ring_events.size(), 0, "loaded world has no running events")
	assert_true(Ocean.long_wave.is_empty())
	var found := false
	for d in Ocean.wave_emitters():
		if d["id"] == id:
			found = true
	assert_true(found, "emitters belong to the world, not to the sea - kept")
	Ocean.remove_wave_emitter(id)
