extends "res://tests/terra/framework/test_case.gd"
## W28: цвет на просвет и с поверхности по составу воды (WaterOptics - CPU-зеркало шейдера моря): открытый океан
## как до W28, танины - янтарь на тонком пути и чернота на толстом, ил - охра, цветение - зелень, ледниковая вода -
## молочная бирюза; пузырьковая вода кильватера; доля физики и ручной цвет; константы совпадают с шейдером.

## WT0: модель моря - узел TerraOcean (в Mariner - автозагрузка Ocean): свой на каждый тест.
var Ocean: TerraOcean


func _make_ocean() -> void:
	if Ocean != null and is_instance_valid(Ocean):
		Ocean.free()
	Ocean = TerraOcean.new()
	add_child(Ocean)

const SHADER := "res://addons/terra_water/shaders/ocean_fft.gdshaderinc"
## Цвет толщи с поверхности до W28 (sRGB, расчёт той же формулы W12 без физики) - открытый океан не должен меняться.
const DEEP_BEFORE := {"atlantic": Color(0.0369, 0.0916, 0.099), "pacific": Color(0.0214, 0.0724, 0.1286),
	"arctic": Color(0.0358, 0.0831, 0.09)}
const TANNIN := ["okefenokee", "great_dismal", "vasyugan", "rio_negro"]


func before_each() -> void:
	_make_ocean()
	Ocean.reset()
	Ocean.paused = true


func after_all() -> void:
	Ocean.reset()
	Ocean.set_water_preset("atlantic")


static func _lum(v: Vector3) -> float:
	return 0.2126 * v.x + 0.7152 * v.y + 0.0722 * v.z


## Вид воды пресета сразу (без перехода 4 с).
func _look(id: String) -> Dictionary:
	Ocean.set_water_preset(id)
	return Ocean._water_target()


func _srgb_delta(a: Color, b: Color) -> float:
	return maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b)))


# ---------------- шейдер и зеркало ----------------

func test_constants_match_shader() -> void:
	var code := FileAccess.get_file_as_string(SHADER)
	assert_true(code.length() > 1000, "shader text read")
	var want := {"W28_DREF": WaterOptics.DREF, "W28_L0": WaterOptics.L0, "W28_KDIR": WaterOptics.KDIR,
		"W28_GAIN": WaterOptics.GAIN, "W28_BODY": WaterOptics.BODY, "W28_AER_B": WaterOptics.AER_B,
		"W28_AER_K": WaterOptics.AER_K, "W28_D_TIP": WaterOptics.D_TIP, "W28_D_TIP_K": WaterOptics.D_TIP_K,
		"W28_D_LOW_K": WaterOptics.D_LOW_K, "W28_D_LOW_MIN": WaterOptics.D_LOW_MIN, "W28_D_MAX": WaterOptics.D_MAX}
	var re := RegEx.create_from_string("const float (W28_[A-Z0-9_]+) = ([0-9.]+);")
	var got := {}
	for m in re.search_all(code):
		got[m.get_string(1)] = float(m.get_string(2))
	for k in want:
		assert_true(got.has(k), "shader has const %s" % k)
		assert_near(float(got.get(k, -1.0)), float(want[k]), 1e-6, k)


func test_shader_crest_uses_transmission() -> void:
	var code := FileAccess.get_file_as_string(SHADER)
	for u in ["uniform vec3 water_absorb", "uniform vec3 water_scatter_r", "uniform vec3 water_ext_w", "uniform float phys_w"]:
		assert_true(code.contains(u), u)
	assert_false(code.contains("EMISSION += scatter_color"), "crest light is no longer a fixed colour")
	assert_true(code.contains("EMISSION += glow_t * sss"), "sun-through-wave term uses the transmission colour")
	assert_true(code.contains("mix(deep_color, glow_t * 0.55"), "body crest lightening uses the transmission colour")
	assert_true(code.contains("w28_aerated()"), "wake water term")
	# OceanSurface отдаёт униформы (имена совпадают с шейдером)
	var surf := FileAccess.get_file_as_string("res://addons/terra_water/runtime/ocean_surface.gd")
	for u in ["\"water_absorb\"", "\"water_scatter_r\"", "\"water_ext_w\"", "\"phys_w\""]:
		assert_true(surf.contains(u), "OceanSurface sets %s" % u)


func test_calibration_atlantic() -> void:
	# GAIN и BODY: физика на Атлантике даёт ту же яркость свечения на DREF и толщи, что цвета пресета
	var l := _look("atlantic")
	var a := WaterOptics.coef_a(l)
	var br := WaterOptics.coef_br(l)
	var g := WaterOptics.from_srgb(l["glow"])
	assert_near(_lum(WaterOptics.transmit_phys(a, br, WaterOptics.DREF)) / _lum(g), 1.0, 0.02, "crest glow brightness")
	var d0 := WaterOptics.from_srgb(DEEP_BEFORE["atlantic"])
	assert_near(_lum(WaterOptics.body_phys(a, br)) / _lum(d0), 1.0, 0.03, "body brightness")


# ---------------- открытый океан как раньше ----------------

func test_open_ocean_crest_close_to_preset() -> void:
	for id in ["atlantic", "pacific", "arctic"]:
		var l := _look(id)
		var glow: Color = l["glow"]
		assert_lt(float(l["phys_w"]), 0.25, "%s: mostly the preset colour" % id)
		for d in [0.3, 1.0, 3.0]:
			var c := WaterOptics.to_srgb(WaterOptics.transmit(l, d))
			assert_lt(_srgb_delta(c, glow), 0.05, "%s crest at %.1f m: %s vs %s" % [id, d, c, glow])
		assert_lt(_srgb_delta(WaterOptics.to_srgb(WaterOptics.transmit(l, WaterOptics.DREF)), glow), 0.025,
			"%s at the reference path" % id)


func test_open_ocean_body_unchanged() -> void:
	for id in DEEP_BEFORE:
		var l := _look(id)
		assert_lt(_srgb_delta(l["deep"], DEEP_BEFORE[id]), 0.012, "%s deep %s" % [id, l["deep"]])


# ---------------- состав ----------------

func test_tannin_amber_thin_black_thick() -> void:
	var atl := _look("atlantic")
	var atl_deep := WaterOptics.from_srgb(atl["deep"])
	for id in TANNIN:
		var l := _look(id)
		assert_gt(float(l["phys_w"]), 0.85, "%s: colour from composition" % id)
		var t3 := WaterOptics.transmit(l, 0.3)
		assert_true(t3.x > t3.y and t3.y > t3.z, "%s 0.3 m: R > G > B %s" % [id, t3])
		assert_between(t3.y / t3.x, 0.35, 0.8, "%s 0.3 m amber (G/R)" % id)
		assert_lt(t3.z / t3.x, 0.15, "%s 0.3 m amber (blue absorbed)" % id)
		var t1 := WaterOptics.transmit(l, 1.0)
		assert_lt(t1.y / t1.x, t3.y / t3.x, "%s: longer path - redder" % id)
		var t10 := WaterOptics.transmit(l, 10.0)
		assert_lt(_lum(t10), _lum(t3) * 0.02, "%s 10 m: near black" % id)
		assert_lt(maxf(t10.x, maxf(t10.y, t10.z)), 0.002, "%s 10 m: near black" % id)
		# с поверхности - тёмный чай: темнее океана, красный > зелёный > синий
		var dp := WaterOptics.from_srgb(l["deep"])
		assert_lt(_lum(dp), _lum(atl_deep) * 0.5, "%s: dark tea from above" % id)
		assert_true(dp.x > dp.y and dp.y > dp.z, "%s deep is tea-coloured %s" % [id, l["deep"]])


func test_silt_ochre() -> void:
	var atl := _look("atlantic")
	var atl_t := WaterOptics.transmit(atl, 0.3)
	for id in ["huanghe", "solimoes"]:
		var l := _look(id)
		var t := WaterOptics.transmit(l, 1.0)
		assert_gt(t.x, t.y * 1.0, "%s 1 m: ochre (R >= G) %s" % [id, t])
		assert_lt(t.z, t.y * 0.6, "%s 1 m: ochre (blue low)" % id)
		assert_gt(_lum(WaterOptics.transmit(l, 0.3)), _lum(atl_t) * 1.5, "%s 0.3 m: milky (bright)" % id)
		var dp := WaterOptics.from_srgb(l["deep"])
		assert_gt(dp.x, dp.y * 0.95, "%s deep ochre-brown" % id)
		assert_lt(dp.z, dp.y, "%s deep: blue lowest" % id)
		assert_gt(_lum(dp), _lum(WaterOptics.from_srgb(atl["deep"])) * 3.0, "%s: opaque, brighter than the ocean" % id)


func test_bloom_green() -> void:
	var l := _look("dnieper_kremenchuk")
	for d in [0.3, 1.0, 3.0]:
		var t := WaterOptics.transmit(l, d)
		assert_gt(t.y, t.x * 1.3, "Kremenchuk %.1f m green over red" % d)
		assert_gt(t.y, t.z * 1.3, "Kremenchuk %.1f m green over blue" % d)
	var dp := WaterOptics.from_srgb(l["deep"])
	assert_true(dp.y > dp.x and dp.y > dp.z, "Kremenchuk deep is green")


func test_glacial_milky_turquoise() -> void:
	var pac := WaterOptics.transmit(_look("pacific"), 1.0)
	for id in ["louise", "rhone_geneva"]:
		var t := WaterOptics.transmit(_look(id), 1.0)
		assert_gt(t.y, t.x * 3.0, "%s: turquoise (G >> R)" % id)
		assert_gt(t.z, t.x * 3.0, "%s: turquoise (B >> R)" % id)
		assert_gt(t.z, t.y * 0.6, "%s: turquoise, not green" % id)
		assert_gt(_lum(t), _lum(pac) * 2.0, "%s: milky (brighter than the open ocean)" % id)


func test_path_never_brightens_all_presets() -> void:
	# толще - не светлее (по яркости) и без отрицательных каналов, у всех пресетов
	for id in Ocean.WATER_ORDER:
		var l := _look(id)
		var prev := INF
		for d in [0.1, 0.3, 0.6, 1.0, 1.5, 2.0, 3.0, 5.0, 10.0]:
			var t := WaterOptics.transmit(l, d)
			if t.x < 0.0 or t.y < 0.0 or t.z < 0.0:
				fail("%s: negative channel at %s m" % [id, d])
				return
			var y := _lum(t)
			if y > prev * 1.0001:
				fail("%s: brighter at %s m" % [id, d])
				return
			prev = y


func test_aerated_wake() -> void:
	for id in TANNIN:
		var l := _look(id)
		var w := WaterOptics.aerated(l)
		assert_true(w.x > w.y and w.y > w.z, "%s: churned water amber-yellow %s" % [id, w])
		assert_between(w.y / w.x, 0.55, 0.95, "%s wake G/R" % id)
		assert_between(w.z / w.x, 0.2, 0.75, "%s wake B/R" % id)
		assert_gt(_lum(w), _lum(WaterOptics.from_srgb(l["deep"])) * 10.0, "%s: wake much lighter than the body" % id)
	var o := WaterOptics.aerated(_look("atlantic"))
	assert_true(o.y >= o.x and o.z >= o.x, "Atlantic wake: white-turquoise %s" % o)
	assert_gt(o.x / o.y, 0.6, "Atlantic wake: whitish")


func test_art_presets_and_manual_colour() -> void:
	for id in ["hillier", "lemurian", "natron", "sivash"]:
		var l := _look(id)
		assert_near(float(l["phys_w"]), 0.0, 1e-9, "%s: pigment colour kept" % id)
		assert_lt(_srgb_delta(WaterOptics.to_srgb(WaterOptics.transmit(l, WaterOptics.DREF)), l["glow"]), 1e-3, id)
	Ocean.set_water_preset("rio_negro")
	assert_gt(float(Ocean._water_target()["phys_w"]), 0.5)
	Ocean.set_water("deep", Color(0.1, 0.2, 0.3))
	assert_eq(float(Ocean.water.get("art", 0.0)), 1.0, "manual colour -> artistic")
	assert_near(float(Ocean._water_target()["phys_w"]), 0.0, 1e-9)
	Ocean.set_water_preset("rio_negro")
	assert_false(Ocean.water.has("art"), "preset resets the manual colour")


func test_phys_weight_and_thickness() -> void:
	assert_near(WaterOptics.phys_weight(0.0, 0.0), 0.0, 1e-9)
	assert_gt(WaterOptics.phys_weight(1.0, 0.0), 0.94)
	assert_near(WaterOptics.phys_weight(1.0, 1.0), 0.0, 1e-9)
	# кромка тоньше, чем ниже по склону; скользящий взгляд - длиннее; предел
	var tip := WaterOptics.crest_thickness(1.0, 2.0, 1.0)
	var low := WaterOptics.crest_thickness(0.0, 2.0, 1.0)
	assert_lt(tip, low)
	assert_between(tip, 0.1, 0.3)
	assert_gt(WaterOptics.crest_thickness(0.5, 2.0, 0.1), WaterOptics.crest_thickness(0.5, 2.0, 1.0))
	assert_near(WaterOptics.crest_thickness(0.0, 100.0, 1.0), WaterOptics.D_MAX, 1e-6)
	assert_near(WaterOptics.crest_thickness(0.0, 0.0, 1.0), WaterOptics.D_LOW_MIN, 1e-6)


func test_look_blends_new_keys() -> void:
	Ocean.water_look()
	Ocean.set_water_preset("atlantic")
	for i in 300:
		Ocean._water_step(1.0 / 60.0)
	Ocean.set_water_preset("rio_negro")
	Ocean._water_step(1.0)
	var mid := Ocean.water_look()
	assert_between(float(mid["phys_w"]), 0.2, 0.9, "phys share blends over the transition")
	for i in 300:
		Ocean._water_step(1.0 / 60.0)
	assert_deep_eq(Ocean.water_look(), Ocean._water_target(), 1e-4)
	assert_near(Ocean.water_scatter_r(), WaterOptics.coef_br(Ocean.water_look()), 1e-6)


