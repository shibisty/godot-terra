extends "res://tests/terra/framework/test_case.gd"
## W22: глобальный предел остроты волн (OceanFFT._fold_limit) - перехлёсты поверхности ограничены по статистике
## спектра. Обычное море (до ~7 баллов при ползунках 100 %) не трогается, ураган и ползунки на максимуме -
## ограничиваются до FOLD_SIGMA.

## WT0: модель моря - узел TerraOcean (в Mariner - автозагрузка Ocean): свой на каждый тест.
var Ocean: TerraOcean


func _make_ocean() -> void:
	if Ocean != null and is_instance_valid(Ocean):
		Ocean.free()
	Ocean = TerraOcean.new()
	add_child(Ocean)

var _f: OceanFFT


func before_each() -> void:
	_make_ocean()
	_f = OceanFFT.new()


func after_each() -> void:
	_f.free()


## Параметры спектра как в OceanFFT._prof__process для баллов b; возвращает [доля остроты, σ после предела].
func _limit(b: float, chop_scale: float, facets: float, lean_k: float) -> Array:
	var g := 9.81
	var u := 0.836 * pow(b, 1.5)
	var wp := sqrt(g * TAU / Ocean.peak_wavelength_for(u))
	var hs := Ocean.hs_for_beaufort(b)
	var wmin := sqrt(g * TAU / OceanFFT.TILE[0])
	var wmax := sqrt(g * _f._bands().z)
	var a_w := OceanFFT._alpha_for(hs, wp, 3.3, wmin, wmax)
	var hs_sw := 0.12 * hs + 0.15
	var wp_sw := sqrt(g * TAU / 230.0)
	var a_sw := OceanFFT._alpha_for(hs_sw, wp_sw, 7.0, wmin, wmax)
	var st := clampf((b - 3.0) / 8.0, 0.0, 1.0)
	_f.chop = lerpf(0.6, 1.15, st) * chop_scale
	_f.chop_fine = 0.45 * st * (minf(facets, 1.0) + 0.33 * maxf(facets - 1.0, 0.0))
	_f.lean = 0.22 * st * st * lean_k
	var k := _f._fold_limit(a_w, wp, a_sw, wp_sw, wmin, wmax)
	_f.chop *= k
	var k2 := _f._fold_limit(a_w, wp, a_sw, wp_sw, wmin, wmax)
	return [k, k2]


func test_calm_and_moderate_untouched() -> void:
	for b in [2.0, 4.0, 6.0]:
		var r := _limit(b, 1.0, 1.0, 1.0)
		assert_near(r[0], 1.0, 1e-6, "Beaufort %d must not be limited" % int(b))


func test_hurricane_limited() -> void:
	for b in [11.0, 13.0, 20.0]:
		for sl in [[1.0, 1.0, 1.0], [2.5, 2.0, 2.0], [1.0, 0.65, 1.0]]:
			var r := _limit(b, sl[0], sl[1], sl[2])
			assert_true(r[0] <= 1.0 and r[0] >= 0.05)
			# после предела повторный расчёт не режет ещё раз (σ уже <= FOLD_SIGMA)
			assert_near(r[1], 1.0, 0.02, "B%d %s: limit must be a fixed point" % [int(b), str(sl)])


func test_print_table() -> void:
	# для журнала: какая доля остроты остаётся
	var line := ""
	for b in [6.0, 8.0, 10.0, 12.0, 14.0, 17.0, 20.0]:
		line += " B%d:%.2f/%.2f" % [int(b), _limit(b, 1.0, 1.0, 1.0)[0], _limit(b, 2.5, 2.0, 2.0)[0]]
	print("  fold limit (sliders 100% / max):" + line)
	assert_true(true)


## W8: острота c2 в геометрии (geo_fine_chop). У камеры c2 теперь в вершинах целиком (кольца по экрану), а
## глобальный предел считал его с весом GEO_FINE: множитель g для c2 в вершинах держит σ геометрии (c2 с полным
## весом) <= FOLD_SIGMA; в спокойное море g = 1, в ураган < 1, но не ниже GEO_FINE_MIN.
func _geo(b: float, chop_scale: float, facets: float, lean_k: float) -> Array:
	var g := 9.81
	var u := 0.836 * pow(b, 1.5)
	var wp := sqrt(g * TAU / Ocean.peak_wavelength_for(u))
	var hs := Ocean.hs_for_beaufort(b)
	var wmin := sqrt(g * TAU / OceanFFT.TILE[0])
	var wmax := sqrt(g * _f._bands().z)
	var a_w := OceanFFT._alpha_for(hs, wp, 3.3, wmin, wmax)
	var hs_sw := 0.12 * hs + 0.15
	var wp_sw := sqrt(g * TAU / 230.0)
	var a_sw := OceanFFT._alpha_for(hs_sw, wp_sw, 7.0, wmin, wmax)
	var st := clampf((b - 3.0) / 8.0, 0.0, 1.0)
	_f.chop = lerpf(0.6, 1.15, st) * chop_scale
	_f.chop_fine = 0.45 * st * (minf(facets, 1.0) + 0.33 * maxf(facets - 1.0, 0.0))
	_f.lean = 0.22 * st * st * lean_k
	_f.chop *= _f._fold_limit(a_w, wp, a_sw, wp_sw, wmin, wmax)
	var gk := _f._geo_fine_limit(a_w, wp, a_sw, wp_sw, wmin, wmax)
	var t := _f._fold_terms(a_w, wp, a_sw, wp_sw, wmin, wmax)
	return [gk, sqrt(t[0] + t[1] + gk * gk * (t[2] + t[3]))]


func test_geo_fine_chop() -> void:
	for b in [2.0, 4.0]:
		assert_near(_geo(b, 1.0, 1.0, 1.0)[0], 1.0, 1e-6, "Beaufort %d: c2 at full chop in geometry" % int(b))
	var line := ""
	for b in [6.0, 8.0, 10.0, 12.0, 14.0, 17.0, 20.0]:
		for sl in [[1.0, 1.0, 1.0], [2.5, 2.0, 2.0]]:
			var r := _geo(b, sl[0], sl[1], sl[2])
			assert_between(r[0], OceanFFT.GEO_FINE_MIN, 1.0)
			if r[0] > OceanFFT.GEO_FINE_MIN + 1e-6:
				assert_true(r[1] <= OceanFFT.FOLD_SIGMA + 1e-6, "B%d %s: geometry sigma %.3f" % [int(b), str(sl), r[1]])
		line += " B%d:%.2f/%.2f" % [int(b), _geo(b, 1.0, 1.0, 1.0)[0], _geo(b, 2.5, 2.0, 2.0)[0]]
	print("  c2 chop in geometry (sliders 100% / max):" + line)
	assert_lt(_geo(12.0, 1.0, 1.0, 1.0)[0], 1.0, "hurricane: c2 chop in geometry limited")


## Правка 31.10 (скриншот: «языки» - листы воды из гребней, против хода волны и по ходу): острота в вершинах не
## меняется по месту (множитель по якобиану давал складки: замер на GPU 8-12 баллов - вывернутых треугольников
## 1.2-1.6 % против 0.004-0.011 % теперь), предел по статистике строже.
func test_no_local_chop_multiplier() -> void:
	var sh := FileAccess.get_file_as_string("res://addons/terra_water/shaders/ocean_fft.gdshaderinc")
	assert_has(sh, "float chop_k = chop_far / (chop_far + max(spacing - 0.5, 0.0));")
	assert_false(sh.contains("smoothstep(-0.2, 0.35, jac)"), "no jacobian-dependent chop in the vertices")
	assert_lt(OceanFFT.FOLD_SIGMA, 0.4)

