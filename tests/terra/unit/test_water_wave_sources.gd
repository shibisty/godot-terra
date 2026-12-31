extends "res://tests/terra/framework/test_case.gd"
## WT10: перенос Mariner tests/unit/test_wave_sources.gd.
## W21: волны не только от ветра - API всплесков (Ocean.splash), источники ближней сетки (формула впадины с
## числом Фруда, тела группы wave_sources, сорванный груз), вход тела в воду со скоростью, плавучесть читает
## ближнюю сетку (C++ и GDScript). Без GPU (headless): поток ближней сетки - синтетический.


## Terra (WT10): море - узел TerraOcean (в Mariner - автозагрузка Ocean), свой на каждый тест; тесты с судном,
## жидкостью, грузом и сценой игры Mariner не перенесены (их нет в Terra).
var Ocean: TerraOcean


func _new_ocean() -> void:
	if Ocean != null and is_instance_valid(Ocean):
		Ocean.free()
	Ocean = TerraOcean.new()
	add_child(Ocean)


const POS := Vector3(7000, 0, -7000)     # далеко от судна, если сцена игры загружена

var _hits: Array = []


func before_each() -> void:
	_new_ocean()
	Ocean.reset()
	Ocean.paused = false
	Ocean.wake_scale = 1.0
	_hits = []
	_flat_sea()


func after_each() -> void:
	if Ocean.near != null and Ocean.near.get_meta("test_only", false):
		var nw := Ocean.near
		Ocean.near = null
		if not nw.is_inside_tree():
			nw.free()
	Ocean.use_core = true
	Ocean._core_near_v = -1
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


func _on_splash(pos: Vector3, radius: float, energy: float) -> void:
	if Vector2(pos.x - POS.x, pos.z - POS.z).length() < 50.0:     # другие тела (сцена игры других наборов) - мимо
		_hits.append([pos, radius, energy])


# ---------------- всплески ----------------

func test_splash_amplitude_formula() -> void:
	# 8 % энергии удара -> волна 1/2 rho g a^2 на площади pi R^2
	var a := Ocean.splash_amplitude(1.0, 25000.0, 1025.0)
	assert_near(a, sqrt(2.0 * 0.08 * 25000.0 / (1025.0 * 9.81 * PI)), 1e-6)
	assert_between(a, 0.2, 0.5, "500 kg crate at 10 m/s - a few decimetres")
	assert_gt(Ocean.splash_amplitude(1.0, 1e5), a, "more energy - higher")
	assert_lt(Ocean.splash_amplitude(3.0, 25000.0), a, "same energy over a wider spot - lower")
	assert_eq(Ocean.splash_amplitude(1.0, 0.0), 0.0)
	assert_eq(Ocean.splash_amplitude(1.0, -5.0), 0.0, "negative energy is ignored")
	assert_near(Ocean.splash_amplitude(10.0, 1e15), 4.0, 1e-6, "capped at 4 m")
	assert_near(Ocean.splash_amplitude(0.5, 1e9), 0.4, 1e-6, "and at 0.8 of the radius")


func test_splash_queue_hands_over_once_per_frame() -> void:
	Ocean.splashed.connect(_on_splash)
	Ocean._process(0.016)       # очередь пуста
	Ocean.splash(POS + Vector3(10, 0, 20), 2.0, 1e6)
	Ocean.splash(POS, 1.0, 1.0)                       # слишком слабый - отброшен
	Ocean.splashed.disconnect(_on_splash)
	assert_eq(_hits.size(), 1, "signal for the real splash only")
	assert_eq(Ocean.frame_splashes.size(), 0, "not before the frame starts")
	Ocean._process(0.016)
	assert_eq(Ocean.frame_splashes.size(), 1)
	var s: Vector4 = Ocean.frame_splashes[0]
	assert_near(Vector3(s.x, s.y, s.z), Vector3(POS.x + 10, POS.z + 20, 2.0), 1e-3, "x, z, radius")
	assert_near(s.w, Ocean.splash_amplitude(2.0, 1e6, Ocean.water_density()), 1e-6)
	Ocean._process(0.016)
	assert_eq(Ocean.frame_splashes.size(), 0, "consumed in one frame")
	for i in 40:
		Ocean.splash(Vector3(i, 0, 0), 2.0, 1e6)
	Ocean._process(0.016)
	assert_eq(Ocean.frame_splashes.size(), 32, "queue is bounded")
	assert_eq(Ocean.frame_splashes[31].x, 39.0, "newest kept")


# ---------------- источники ближней сетки ----------------

func test_source_head_froude_scaling() -> void:
	var c := 1.5
	# контейнеровоз 240 м, осадка 12 м, 8 м/с: Fr ~0.16 - почти статика
	var ship := NearWater.source_head(120.0, 16.0, 12.0, 8.0, c)
	assert_near(ship, 0.12 * 12.0 * NearWater.froude_gain(8.0, 240.0) + 0.02 * 64.0 / 19.62 * NearWater.froude_gain(8.0, 240.0), 1e-4)
	# гидроцикл 3 м на глиссировании 15 м/с: Fr ~2.8 - волна относительно размера в разы больше
	var jet := NearWater.source_head(1.5, 0.6, 0.3, 15.0, c)
	assert_between(jet, 0.15, 0.6, "jet ski wake of a few decimetres")
	assert_gt(jet / 3.0, ship / 240.0 * 5.0, "relative to its length the small fast craft makes a much bigger wave")
	# тот же гидроцикл без хода - почти ничего
	var idle := NearWater.source_head(1.5, 0.6, 0.3, 0.0, c)
	assert_lt(idle, jet * 0.2)
	assert_gt(NearWater.froude_gain(15.0, 3.0), 3.5)
	assert_lt(NearWater.froude_gain(8.0, 240.0), 1.1)
	# дрейфующий ящик - мелкая впадина; не в воде - ничего; «Ship wake» масштабирует; потолок
	assert_lt(NearWater.source_head(0.6, 0.6, 0.6, 0.2, c), 0.1)
	assert_eq(NearWater.source_head(0.6, 0.6, 0.0, 5.0, c), 0.0)
	assert_near(NearWater.source_head(1.5, 0.6, 0.3, 15.0, c, 2.0), minf(jet * 2.0, 0.75), 1e-5)
	assert_eq(NearWater.source_head(1.5, 0.6, 0.3, 15.0, c, 0.0), 0.0)
	assert_lt(NearWater.source_head(2.0, 2.0, 50.0, 50.0, c), 1.0 + 1e-5, "capped at a quarter of the length")


## W7: кольцо пены по ватерлинии - есть и у неподвижного тела в штиль (тонкая кайма), растёт с ветром и ходом,
## нет у тела над водой; не больше 1.
func test_contact_foam_ring_strength() -> void:
	var calm := NearWater.contact_foam(0.5, 0.0, 1.0)
	print("    contact foam: calm idle %.2f, calm 3 m/s %.2f, storm idle %.2f, storm 6 m/s %.2f" % [calm,
			NearWater.contact_foam(0.5, 3.0, 1.0), NearWater.contact_foam(0.5, 0.0, 20.0), NearWater.contact_foam(0.5, 6.0, 20.0)])
	assert_gt(calm, 0.05, "a floating idle body has a foam edge even in calm")
	assert_lt(calm, 0.15, "...but only a thin one")
	assert_gt(NearWater.contact_foam(0.5, 0.0, 20.0), calm * 4.0, "storm - much more foam at the waterline")
	assert_gt(NearWater.contact_foam(0.5, 3.0, 1.0), calm + 0.4, "moving body - bow wave foam")
	assert_between(NearWater.contact_foam(5.0, 20.0, 40.0), 0.0, 1.0)
	assert_eq(NearWater.contact_foam(0.0, 5.0, 20.0), 0.0, "out of the water - no ring")
	assert_lt(NearWater.contact_foam(0.03, 0.0, 20.0), NearWater.contact_foam(0.5, 0.0, 20.0) * 0.3, "barely touching - faint")


func _uniform_near(h: float) -> NearWater:
	var n := 32
	var nw := NearWater.new()
	nw.set_meta("test_only", true)
	var b := PackedByteArray()
	b.resize(n * n * 8)
	for i in n * n:
		b.encode_half(i * 8, h)
	nw.phys_bytes = b
	nw.phys_n = n
	nw.phys_cell = 1.5
	nw.phys_origin = Vector2(POS.x - 24.0, POS.z - 24.0)
	nw.phys_time = Ocean.time
	nw.phys_version = 1
	return nw

