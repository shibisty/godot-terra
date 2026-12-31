extends "res://tests/terra/framework/test_case.gd"
## W26: температура воды - ползунок (вручную/авто), точка замерзания, плотность, тепловой баланс слоя (WaterHeat),
## цветение планктона, вязкость и натяжение в ряби c3, пена, сохранение, туман над водой (SeaFog).

## WT0: модель моря - узел TerraOcean (в Mariner - автозагрузка Ocean): свой на каждый тест.
var Ocean: TerraOcean


func _make_ocean() -> void:
	if Ocean != null and is_instance_valid(Ocean):
		Ocean.free()
	Ocean = TerraOcean.new()
	add_child(Ocean)

## Типичная погода для баланса: f(t_air, rh, wind, sun, cloud).
static func _f(t_air: float, rh := 0.8, wind := 5.0, sun := 0.0, cloud := 0.5) -> Dictionary:
	return {"t_air": t_air, "rh": rh, "wind": wind, "sun": sun, "cloud": cloud, "time_scale": 1.0}


func before_each() -> void:
	_make_ocean()
	Ocean.reset()
	Ocean.paused = true


func after_all() -> void:
	Ocean.reset()


# ---------------- ползунок, замерзание, плотность ----------------

func test_set_get_and_custom() -> void:
	Ocean.set_water_preset("atlantic")
	assert_near(Ocean.water_temp(), 16.0, 1e-6, "initial value from the preset")
	assert_true(Ocean.water_temp_auto)
	Ocean.set_water_temp(24.5)
	assert_near(Ocean.water_temp(), 24.5, 1e-6)
	assert_eq(Ocean.water_preset, "custom", "manual change -> custom")
	assert_false(Ocean.water_temp_auto, "slider -> manual")
	Ocean.set_water_temp(150.0)
	assert_near(Ocean.water_temp(), WaterHeat.T_MAX, 1e-6)
	# новый пресет - его температура
	Ocean.set_water_preset("baikal")
	assert_near(Ocean.water_temp(), 6.0, 1e-6)


func test_freezing_clamp() -> void:
	assert_near(WaterHeat.freezing_point(35.0), -1.89, 1e-3)
	assert_near(WaterHeat.freezing_point(0.0), 0.0, 1e-9)
	Ocean.set_water_preset("atlantic")
	Ocean.set_water_temp(-5.0)
	assert_near(Ocean.water_temp(), WaterHeat.freezing_point(35.4), 1e-6, "sea water not colder than Tf")
	Ocean.set_water_preset("superior")
	Ocean.set_water_temp(-1.5)
	assert_near(Ocean.water_temp(), WaterHeat.freezing_point(0.05), 1e-6, "fresh water: ~0 °C")
	# опреснение холодной воды поднимает точку замерзания - температура следом
	Ocean.set_water_preset("weddell")
	Ocean.set_water_temp(-1.8)
	Ocean.set_water("salinity", 1.0)
	assert_near(Ocean.water_temp(), WaterHeat.freezing_point(1.0), 1e-6)


func test_density_monotonic_in_temperature() -> void:
	Ocean.set_water_preset("atlantic")
	var prev := INF
	for t in [4.0, 8.0, 15.0, 22.0, 30.0, 40.0]:
		Ocean.set_water_temp(t)
		var rho := Ocean.water_density()
		assert_lt(rho, prev, "density falls with T above 4 °C (%s)" % t)
		prev = rho
	Ocean.set_water_temp(15.0)
	assert_between(Ocean.water_density(), 1025.0, 1029.0)


# ---------------- тепловой баланс ----------------

func test_shallow_heats_faster_than_deep() -> void:
	var f := _f(28.0, 0.7, 3.0, 0.9, 0.1)      # солнечный тёплый день
	var shallow := WaterHeat.step(18.0, 35.0, 3.0, f, 6.0 * 3600.0)
	var deep := WaterHeat.step(18.0, 35.0, 4000.0, f, 6.0 * 3600.0)
	assert_gt(shallow - 18.0, 0.0, "sun warms the water")
	assert_gt(shallow - 18.0, 2.5 * (deep - 18.0), "3 m bay warms several times faster than the open sea")
	assert_between(shallow - 18.0, 0.3, 4.0, "a few degrees per sunny day in a shallow bay")
	assert_lt(deep - 18.0, 0.6, "open ocean: tenths of a degree")


func test_night_cooling() -> void:
	var night := _f(10.0, 0.7, 6.0, 0.0, 0.2)
	assert_lt(WaterHeat.rate(18.0, 35.0, 20.0, night), 0.0, "clear night, cool air: water cools")
	var t := WaterHeat.step(18.0, 35.0, 20.0, night, 10.0 * 3600.0)
	assert_lt(t, 18.0)
	# облачность прикрывает: ночью остывает медленнее
	assert_gt(WaterHeat.rate(18.0, 35.0, 20.0, _f(10.0, 0.7, 6.0, 0.0, 1.0)), WaterHeat.rate(18.0, 35.0, 20.0, night))


func test_storm_mixing_slows_change() -> void:
	assert_near(WaterHeat.mixed_layer(4000.0, 0.0), WaterHeat.MLD_CALM, 1e-6)
	assert_between(WaterHeat.mixed_layer(4000.0, 25.0), 50.0, 80.0, "storm mixed layer")
	assert_near(WaterHeat.mixed_layer(4.0, 25.0), 4.0, 1e-6, "shallow water: whole column")
	# тот же поток тепла: в шторм слой глубже - температура меняется медленнее
	var fl := WaterHeat.fluxes(15.0, _f(25.0, 0.6, 3.0, 0.8, 0.2))
	var h_calm := WaterHeat.mixed_layer(4000.0, 3.0)
	var h_storm := WaterHeat.mixed_layer(4000.0, 20.0)
	assert_gt(h_storm, 3.0 * h_calm)
	var calm_rate := absf(WaterHeat.rate(15.0, 35.0, 4000.0, _f(25.0, 0.6, 3.0, 0.8, 0.2)))
	var storm_flux_same := float(fl["net"]) / (1025.0 * WaterHeat.heat_capacity(35.0) * h_storm)
	assert_lt(absf(storm_flux_same), calm_rate, "deeper mixing dilutes the same flux")


func test_freezing_stops_cooling() -> void:
	var arctic := _f(-30.0, 0.8, 12.0, 0.0, 0.1)
	var t := WaterHeat.step(-1.0, 34.0, 10.0, arctic, 30.0 * 86400.0)
	assert_near(t, WaterHeat.freezing_point(34.0), 1e-5, "stops at Tf (ice later)")


func test_ocean_auto_step_paused_and_manual() -> void:
	Ocean.set_water_preset("atlantic")
	Ocean.set_depth(3.0)
	var calls := [0]
	var forcing := func():
		calls[0] += 1
		return {"t_air": 35.0, "rh": 0.5, "wind": 3.0, "sun": 1.0, "cloud": 0.0, "time_scale": 3600.0}
	var keep := Ocean.heat_forcing
	Ocean.heat_forcing = forcing
	# пауза: не меняется
	Ocean.paused = true
	var t0 := Ocean.water_temp()
	await physics_frames(5)
	assert_near(Ocean.water_temp(), t0, 1e-9, "paused world -> no change")
	assert_eq(Ocean.water_temp_rate, 0.0)
	# авто, ход времени x3600: греется, пресет не «custom», тренд положительный
	Ocean.paused = false
	await physics_frames(20)
	Ocean.paused = true
	assert_gt(Ocean.water_temp(), t0 + 0.01, "auto: warms under the sun")
	assert_eq(Ocean.water_preset, "atlantic", "auto drift is not a user edit")
	assert_gt(Ocean.water_temp_rate, 0.0, "trend °C/h")
	# вручную держится
	Ocean.set_water_temp(12.0)
	Ocean.paused = false
	await physics_frames(20)
	Ocean.paused = true
	assert_near(Ocean.water_temp(), 12.0, 1e-9, "manual override holds")
	assert_eq(Ocean.water_temp_rate, 0.0)
	Ocean.heat_forcing = keep
	assert_gt(calls[0], 0)


# ---------------- цветение ----------------

func test_bloom_eutrophic_vs_polar() -> void:
	Ocean.set_water_preset("dnieper_kremenchuk")
	var base := float(Ocean.water["plankton"])
	assert_near(Ocean.plankton_eff(), base, 1e-6, "preset temperature -> preset plankton")
	Ocean.set_water_temp(25.0)
	var warm := Ocean.plankton_eff()
	Ocean.set_water_temp(8.0)
	var cold := Ocean.plankton_eff()
	assert_gt(warm, 1.5 * cold, "eutrophic reservoir: summer bloom, clearer at 8 °C")
	assert_between(cold / base, 0.25, 0.6)
	# цвет и поглощение - через W12: тёплый Кременчуг зеленее и мутнее
	Ocean.set_water_temp(25.0)
	var a_warm := Ocean._water_target()
	Ocean.set_water_temp(8.0)
	var a_cold := Ocean._water_target()
	assert_gt((a_warm["pabs"] as Vector3).z, (a_cold["pabs"] as Vector3).z, "more chlorophyll absorption in blue")
	# полярные воды: базовые диатомеи остаются
	for id in ["arctic", "weddell", "southern"]:
		Ocean.set_water_preset(id)
		var b := float(Ocean.water["plankton"])
		Ocean.set_water_temp(-1.8)
		assert_near(Ocean.plankton_eff(), b, b * 0.05 + 1e-6, "%s keeps base plankton when cold" % id)
	# олиготрофные: тепло - слабо
	assert_between(WaterHeat.bloom_factor(28.0, 0.02, 15.0), 1.0, 1.35)


func test_bloom_lags_in_auto() -> void:
	Ocean.set_water_preset("dnieper_kremenchuk")
	var b0 := Ocean.bloom
	# авто: час при 8 °C почти не меняет цветение (дни)
	Ocean.water["temp"] = 8.0
	Ocean.water_heat_step(3600.0, _f(8.0, 0.8, 5.0, 0.0, 0.5))
	assert_gt(Ocean.bloom, b0 - 0.05, "one hour: almost no change")
	for i in 30:
		Ocean.water["temp"] = 8.0
		Ocean.water_heat_step(86400.0 / 3.0, _f(8.0, 0.8, 5.0, 0.0, 0.5))
	assert_near(Ocean.bloom, Ocean.bloom_target(), 0.05, "after ~10 days: near equilibrium")
	assert_lt(Ocean.bloom, 0.7)


# ---------------- рябь, пена ----------------

func test_ripple_viscosity_and_tension() -> void:
	assert_near(WaterHeat.viscosity(0.0, 0.0, 1000.0), 1.79e-6, 0.08e-6)
	assert_near(WaterHeat.viscosity(20.0, 0.0, 1000.0), 1.0e-6, 0.05e-6)
	assert_near(WaterHeat.viscosity(30.0, 0.0, 1000.0), 0.80e-6, 0.05e-6)
	assert_near(WaterHeat.surface_tension(20.0, 0.0), 0.0727, 3e-4)
	assert_gt(WaterHeat.surface_tension(0.0), WaterHeat.surface_tension(30.0))
	for t in [15.0, 17.5, 20.0]:
		assert_eq(WaterHeat.ripple_damping(t, 35.0, 6.0), 1.0, "calibration W23 at %s °C" % t)
	var cold := WaterHeat.ripple_damping(0.0, 35.0, 6.0)
	var warm := WaterHeat.ripple_damping(30.0, 35.0, 6.0)
	assert_lt(cold, 1.0, "cold water damps short ripples")
	assert_gt(warm, 1.0)
	assert_lt(cold, warm)
	assert_between(cold, 0.6, 0.98, "slight, not dramatic")
	# рябь c3 с натяжением по температуре: моменты считаются и меняются мало
	var m0 := OceanFFT._ripple_moments(1.0, 1025.0)
	var m1 := OceanFFT._ripple_moments(1.0, 1025.0, WaterHeat.surface_tension(0.0))
	assert_near(m1.y / m0.y, 1.0, 0.05)


func test_foam_temperature_factors() -> void:
	var f15 := FoamModel.water_foam(35.0, 0.2, 15.0)
	var f30 := FoamModel.water_foam(35.0, 0.2, 30.0)
	var f0 := FoamModel.water_foam(35.0, 0.2, 0.0)
	assert_deep_eq(FoamModel.water_foam(35.0, 0.2), f15, 1e-6, "default 15 °C - unchanged")
	assert_lt(float(f30["fresh_tau"]), float(f15["fresh_tau"]), "warm: fresh foam decays faster")
	assert_gt(float(f0["old_tau"]), float(f15["old_tau"]), "cold: old foam lasts longer")
	assert_between(float(f0["old_tau"]) / float(f15["old_tau"]), 1.0, 1.16)
	assert_between(float(f30["fresh_tau"]) / float(f15["fresh_tau"]), 0.85, 1.0)


# ---------------- сохранение ----------------

func test_save_load_auto_manual_and_value() -> void:
	Ocean.set_water_preset("dnieper_kremenchuk")
	Ocean.set_water_temp(11.5)
	Ocean.bloom = 0.77
	var d = JSON.to_native(JSON.parse_string(JSON.stringify(JSON.from_native(Ocean.save_state()))))
	Ocean.reset()
	assert_true(Ocean.water_temp_auto)
	Ocean.load_state(d)
	assert_near(Ocean.water_temp(), 11.5, 1e-6)
	assert_false(Ocean.water_temp_auto, "manual saved")
	assert_near(Ocean.bloom, 0.77, 1e-6)
	assert_near(float(Ocean.water["temp_ref"]), 23.0, 1e-6)
	# авто тоже сохраняется
	Ocean.water_temp_auto = true
	d = Ocean.save_state()
	Ocean.water_temp_auto = false
	Ocean.load_state(d)
	assert_true(Ocean.water_temp_auto)
	# старое сохранение: нет temp_ref и bloom - опорная из пресета, цветение равновесное
	var old: Dictionary = Ocean.save_state()
	(old["water"] as Dictionary).erase("temp_ref")
	old.erase("bloom")
	old.erase("water_temp_auto")
	old["water_preset"] = "dnieper_kremenchuk"
	Ocean.load_state(old)
	assert_near(float(Ocean.water["temp_ref"]), 23.0, 1e-6)
	assert_near(Ocean.bloom, Ocean.bloom_target(), 1e-6)
	assert_true(Ocean.water_temp_auto)


# ---------------- туман над водой ----------------



