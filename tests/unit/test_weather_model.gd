extends "res://tests/framework/test_case.gd"
## WS3-WS4: модель погоды (WeatherModel, без узлов) - часы, детерминизм (то же зерно и сценарий - то же состояние
## в любом порядке запросов), предвестники тёплого фронта (Ci -> Cs с гало -> As -> Ns и дождь, давление падает,
## ветер против часовой), холодного (castellanus -> congestus -> Cb -> шквал -> прояснение), гроза к вечеру по
## времени суток, кучевые хорошей погоды днём, непрерывность слоёв (нет скачков за 5 мин), мокрость и снег,
## закрепления, каталог сценариев.

const LAT := 35.36
const LON := 138.73
const DOY := 95


func _model(id: String, t0: float, seed_v := 1) -> WeatherModel:
	var m := WeatherModel.new()
	m.seed = seed_v
	m.latitude = LAT
	m.longitude = LON
	var sc := WeatherScenarios.find(id)
	m.airmass = sc.get("airmass", {})
	m.events = WeatherScenarios.build_events(sc, t0)
	m.anchor = t0 - 72.0
	return m


func _t(hour: float, doy := DOY) -> float:
	return WeatherClock.hours_from_date(2026, doy, hour)


## Время прихода первого не-«fair» события.
func _arrival(m: WeatherModel) -> float:
	for ev in m.events:
		if str(ev["type"]) != "fair":
			return float(ev["t"])
	return NAN


func _layer(s: Dictionary, genus: String, species := "") -> Dictionary:
	for l in s["cloud_layers"]:
		if str(l["genus"]) == genus and (species == "" or str(l["species"]) == species):
			return l
	return {}


func _cov(s: Dictionary, genus: String, species := "") -> float:
	var l := _layer(s, genus, species)
	return float(l["coverage"]) * minf(float(l["density"]), 1.0) if not l.is_empty() else 0.0


func test_clock() -> void:
	var t := WeatherClock.hours_from_date(2026, 95, 13.5)
	assert_eq(WeatherClock.date_from_hours(t), [2026, 95, 13.5], "roundtrip")
	assert_eq(WeatherClock.date_from_hours(WeatherClock.hours_from_date(2024, 366, 23.0)), [2024, 366, 23.0], "leap day 366")
	assert_eq(WeatherClock.date_from_hours(WeatherClock.hours_from_date(2024, 366, 25.0))[0], 2025, "next year")
	assert_eq(WeatherClock.date_from_hours(WeatherClock.hours_from_date(1999, 1, 0.5)), [1999, 1, 0.5], "before 2000")
	var noon := WeatherClock.sun_elevation(_t(11.75), LAT, LON)
	assert_between(noon, 57.0, 64.0, "Fuji, 5 April, noon ~60°")
	assert_lt(WeatherClock.sun_elevation(_t(7.0), LAT, LON), noon - 30.0, "lower in the morning")
	assert_lt(WeatherClock.sun_elevation(_t(23.0), LAT, LON), 0.0, "night")
	# время суток 16:30 не раньше чем через час
	assert_near(WeatherClock.next_hour(_t(15.0), 16.5, 1.0), _t(16.5), 1e-6, "today")
	assert_near(WeatherClock.next_hour(_t(16.0), 16.5, 1.0), _t(16.5, DOY + 1), 1e-6, "tomorrow")
	assert_eq(WeatherClock.hhmm(_t(15.33)), "15:20")
	assert_eq(WeatherClock.offset_text(-12.0), "−12 ч")


func test_determinism() -> void:
	var t0 := _t(10.0)
	var a := _model("cold_front_6h", t0)
	var b := _model("cold_front_6h", t0)
	var times := [t0 + 30.0, t0 - 20.0, t0 + 5.75, t0 + 6.1, t0]
	for t in times:
		assert_deep_eq(a.state_at(t), b.state_at(t), 1e-9, "same seed and scenario -> same state at %+.1f h" % (t - t0))
	# порядок запросов не важен (интеграл мокрости - от anchor, кэш)
	var c := _model("cold_front_6h", t0)
	var late := c.state_at(t0 + 30.0)
	var early := c.state_at(t0 + 6.5)
	assert_near(float(late["wetness"]), float(a.state_at(t0 + 30.0)["wetness"]), 1e-9, "late first")
	assert_near(float(early["wetness"]), float(a.state_at(t0 + 6.5)["wetness"]), 1e-9, "then early")
	var d := _model("cold_front_6h", t0, 7)
	assert_ne(snappedf(float(d.state_at(t0)["pressure"]), 0.01), snappedf(float(a.state_at(t0)["pressure"]), 0.01), "other seed - other weather")
	var s := a.state_at(t0)
	for k in ["pressure", "temp", "dew", "rh", "wind", "wind_dir", "gust", "wind_aloft", "wind_aloft_dir", "beaufort",
			"precip", "precip_kind", "visibility", "fog", "lightning", "cloud_layers", "tiers", "wetness", "snow", "coming"]:
		assert_true(s.has(k), "state has " + k)


func test_warm_front_sequence() -> void:
	var t0 := _t(15.33)
	var m := _model("warm_front_24h", t0)
	var ta := _arrival(m)
	assert_near(ta - t0, 24.0, 1e-6, "front in 24 h")
	var s36 := m.state_at(ta - 36.0)
	var s24 := m.state_at(ta - 24.0)
	var s12 := m.state_at(ta - 12.0)
	var s6 := m.state_at(ta - 6.0)
	var s2 := m.state_at(ta - 2.0)
	var s0 := m.state_at(ta)
	var s3 := m.state_at(ta + 3.0)
	# Ci когти за сутки-полтора, без средних и нижних пелен
	assert_gt(_cov(s36, "Ci", "uncinus"), 0.2, "Ci uncinus 36 h before")
	assert_gt(_cov(s24, "Ci", "uncinus"), 0.3, "Ci uncinus 24 h before")
	assert_eq(_cov(s36, "As") + _cov(s36, "Ns"), 0.0, "no As / Ns yet")
	# пелена Cs с гало ~12 ч
	assert_gt(_cov(s12, "Cs"), 0.85, "Cs veil 12 h before")
	if ClassDB.class_exists("Node") and ResourceLoader.exists("res://addons/terra_sky/core/cloud_layers.gd"):
		assert_gt(CloudLayers.halo_strength(s12["cloud_layers"]), 0.6, "halo 22° around the sun")
		assert_lt(CloudLayers.halo_strength(s36["cloud_layers"]), 0.1, "no halo from the hooks alone")
	# As за 6 ч: просвечивающие («матовое солнце»), к 2 ч - непросвечивающие, основание ниже
	var as6 := _layer(s6, "As")
	assert_false(as6.is_empty(), "As 6 h before")
	if not as6.is_empty():
		assert_eq(str(as6["species"]), "translucidus", "sun as through ground glass")
		assert_gt(float(as6["coverage"]), 0.8)
	var as2 := _layer(s2, "As")
	assert_true(not as2.is_empty() and str(as2["species"]) == "opacus", "As opacus 2 h before")
	assert_lt(float(as2.get("base", 9999.0)), float(as6.get("base", 0.0)), "base lowers")
	# Ns и дождь у прихода
	assert_gt(_cov(s0, "Ns"), 0.9, "Ns at arrival")
	assert_eq(str(s0["precip_kind"]), "rain")
	assert_gt(float(s0["precip"]), 1.5, "steady rain")
	assert_gt(float(s3["precip"]), 1.5, "still raining 3 h later")
	assert_eq(float(s12["precip"]), 0.0, "dry 12 h before")
	# давление падает, ветер растёт и поворачивает против часовой (северное полушарие)
	assert_gt(float(s24["pressure"]), float(s12["pressure"]) + 2.0, "pressure falls")
	assert_gt(float(s12["pressure"]), float(s0["pressure"]) + 1.0, "and falls")
	assert_gt(float(s2["wind"]), float(s24["wind"]) - 0.5, "wind rises")
	var turn := wrapf(float(s6["wind_dir"]) - float(m.state_at(ta - 30.0)["wind_dir"]), -180.0, 180.0)
	assert_lt(turn, -30.0, "wind backs ahead of the warm front (%.0f°)" % turn)
	# предвестники - это облака будущего
	var fc := m.forecast_clouds(ta - 24.0)
	assert_true(fc.any(func(l): return str(l["genus"]) == "Ci"), "forecast_clouds: Ci from the coming front")
	assert_false(fc.any(func(l): return str(l["genus"]) == "Cu"), "forecast_clouds: no fair-weather Cu")
	var cm: Array = s24["coming"]
	assert_true(not cm.is_empty() and str(cm[0]["type"]) == "warm_front" and absf(float(cm[0]["in_h"]) - 24.0) < 0.01, "coming: warm front in 24 h")


func test_cold_front_sequence() -> void:
	var t0 := _t(10.0)
	var m := _model("cold_front_6h", t0)
	var ta := _arrival(m)
	assert_gt(_cov(m.state_at(ta - 9.0), "Ac", "castellanus"), 0.25, "Ac castellanus in the morning")
	var cu := _layer(m.state_at(ta - 3.0), "Cu")
	assert_true(not cu.is_empty() and str(cu["species"]) == "congestus", "Cu congestus 3 h before")
	assert_lt(float(_layer(m.state_at(ta - 6.0), "Cu").get("life", 1.0)), float(cu.get("life", 0.0)), "cumulus grow")
	var cb := _layer(m.state_at(ta - 1.0), "Cb")
	assert_false(cb.is_empty(), "Cb 1 h before")
	if not cb.is_empty():
		assert_eq(str(cb["species"]), "capillatus", "with anvil")
		assert_gt(float(cb["life"]), 0.8, "mature")
		assert_gt(float(cb["density"]), 0.9)
		assert_true(bool(cb["mammatus"]), "mammatus")
	assert_eq(_cov(m.state_at(ta - 4.0), "Cb"), 0.0, "no Cb 4 h before")
	# шквал: пик порывов перед дождём, ветер поворачивает по часовой
	var g_peak := 0.0
	var t_peak := 0.0
	var h := -2.0
	while h <= 2.0:
		var s := m.state_at(ta + h)
		if float(s["gust"]) > g_peak:
			g_peak = float(s["gust"])
			t_peak = h
		h += 0.05
	assert_between(t_peak, -0.5, 0.1, "gust peak just before the rain (%.2f h)" % t_peak)
	assert_gt(g_peak, float(m.state_at(ta - 3.0)["gust"]) + 8.0, "squall")
	assert_lt(float(m.state_at(ta + t_peak - 0.15)["precip"]), 2.0, "squall before the rain")
	var heavy := m.state_at(ta + 0.25)
	assert_gt(float(heavy["precip"]), 8.0, "downpour")
	assert_gt(float(m.state_at(ta - 0.5)["lightning"]), 2.0, "thunder")
	var veer := wrapf(float(m.state_at(ta + 1.0)["wind_dir"]) - float(m.state_at(ta - 1.0)["wind_dir"]), -180.0, 180.0)
	assert_gt(veer, 50.0, "wind veers (%.0f°)" % veer)
	# прояснение: без Cb и Ns, давление вверх, холоднее
	var after := m.state_at(ta + 4.0)
	assert_eq(_cov(after, "Cb") + _cov(after, "Ns"), 0.0, "cleared")
	assert_eq(float(after["precip"]), 0.0, "dry after")
	assert_lt(float(after["cover"]), 0.3, "mostly clear")
	assert_gt(float(after["pressure"]), float(m.state_at(ta)["pressure"]) + 4.0, "pressure jumps up")
	assert_lt(float(after["temp"]), float(m.state_at(ta - 1.0)["temp"]) - 4.0, "cold air")
	assert_gt(float(after["visibility"]), 30000.0, "clear cold air")
	# день после фронта (кучевые в холодном воздухе)
	var next_noon := m.state_at(ta + 20.0)
	assert_gt(_cov(next_noon, "Cu"), 0.15, "cold-air cumulus by day")


func test_afternoon_thunderstorm() -> void:
	var t0 := _t(6.0)
	var m := _model("storm_evening", t0)
	var ta := _arrival(m)
	assert_near(ta, _t(16.5), 1e-6, "storm at 16:30 today")
	assert_gt(_cov(m.state_at(_t(8.0)), "Ac", "castellanus"), 0.25, "Ac castellanus in the morning")
	var c12 := _layer(m.state_at(_t(12.5)), "Cu")
	assert_true(not c12.is_empty() and str(c12["species"]) == "congestus", "Cu congestus by noon")
	var fair := _model("fair", t0)
	var lf := float(_layer(fair.state_at(_t(11.0)), "Cu").get("life", 0.0))
	var ls := float(_layer(m.state_at(_t(11.0)), "Cu").get("life", 0.0))
	assert_gt(ls, lf + 0.2, "cumulus grow faster than on a fair day (%.2f vs %.2f)" % [ls, lf])
	assert_eq(_cov(m.state_at(_t(12.0)), "Cb"), 0.0, "no Cb at noon")
	var cb := _layer(m.state_at(_t(15.5)), "Cb")
	assert_true(not cb.is_empty() and float(cb["life"]) > 0.8 and float(cb["density"]) > 0.9, "mature Cb by 15:30")
	var peak := m.state_at(_t(16.6))
	assert_gt(float(peak["precip"]), 6.0, "downpour")
	assert_gt(float(peak["lightning"]), 2.0, "thunder")
	assert_lt(_cov(m.state_at(_t(20.5)), "Cb"), 0.3, "decays in the evening")
	assert_eq(float(m.state_at(_t(20.5))["precip"]), 0.0, "dry evening")


func test_fair_weather_diurnal() -> void:
	var m := _model("fair", _t(6.0))
	assert_eq(_cov(m.state_at(_t(3.0)), "Cu"), 0.0, "night: no cumulus")
	var c10 := _cov(m.state_at(_t(10.0)), "Cu")
	var c13 := _layer(m.state_at(_t(13.0)), "Cu")
	assert_between(c10, 0.05, 0.35, "forming at 10:00")
	assert_false(c13.is_empty(), "Cu by day")
	if not c13.is_empty():
		assert_eq(str(c13["species"]), "humilis", "fair-weather Cu humilis")
		assert_between(float(c13["coverage"]), 0.3, 0.45)
		assert_between(float(c13["base"]), 900.0, 1900.0, "base - condensation level")
		assert_gt(float(c13["base"]), float(_layer(m.state_at(_t(10.0)), "Cu").get("base", 9999.0)), "base rises through the day")
	assert_between(_cov(m.state_at(_t(15.33)), "Cu"), 0.3, 0.45, "stand afternoon - like the «fair» sky preset")
	assert_lt(_cov(m.state_at(_t(17.5)), "Cu"), 0.08, "dissolving in the evening")
	assert_eq(_cov(m.state_at(_t(19.5)), "Cu"), 0.0, "gone by evening")
	assert_lt(float(m.state_at(_t(23.0))["cover"]), 0.15, "clear night")
	assert_eq(float(m.state_at(_t(13.0))["precip"]), 0.0, "no rain")
	var dawn := m.state_at(_t(5.5, DOY + 1))
	assert_gt(float(dawn["fog"]), 0.05, "morning mist in the lowlands")
	assert_gt(_cov(dawn, "St"), 0.0, "St / fog layer at dawn")
	assert_eq(float(m.state_at(_t(12.0))["fog"]), 0.0, "burnt off by noon")
	var fog := _model("fog_morning", _t(20.0))
	var fs := fog.state_at(_arrival(fog))
	assert_lt(float(fs["visibility"]), 500.0, "radiation fog")
	assert_gt(float(fs["fog_top"]), 50.0, "fog layer")
	assert_lt(float(fs["wind"]), 1.5, "calm")
	assert_gt(float(fog.state_at(_arrival(fog) + 6.0)["visibility"]), 10000.0, "lifted by late morning")


func test_layers_continuous() -> void:
	for id in WeatherScenarios.ids():
		var t0 := _t(9.0)
		var m := _model(str(id), t0)
		var prev := {}
		var worst := {"cov": 0.0, "base": 0.0, "thick": 0.0, "life": 0.0, "sig": 0.0, "pop": 0.0}
		var max_n := 0
		var max_high := 0
		var bad := ""
		var t := t0 - 36.0
		while t <= t0 + 40.0:
			var s := m._eval(t)
			var cur := {}
			var n_high := 0
			for l in s["cloud_layers"]:
				cur[str(l["key"])] = l
				if CloudLayers.is_high(str(l["genus"])):
					n_high += 1
				var err := CloudLayers.validate(l)
				if err != "" and bad == "":
					bad = "%+.2f h: %s" % [t - t0, err]
			max_n = maxi(max_n, cur.size())
			max_high = maxi(max_high, n_high)
			if not prev.is_empty():
				for k in cur:
					var a: Dictionary = cur[k]
					if not prev.has(k):
						worst["pop"] = maxf(worst["pop"], float(a["coverage"]) * minf(float(a["density"]), 1.0))
						continue
					var b: Dictionary = prev[k]
					worst["cov"] = maxf(worst["cov"], absf(float(a["coverage"]) - float(b["coverage"])))
					worst["base"] = maxf(worst["base"], absf(float(a["base"]) - float(b["base"])))
					worst["thick"] = maxf(worst["thick"], absf(float(a["thickness"]) - float(b["thickness"])))
					worst["life"] = maxf(worst["life"], absf(float(a["life"]) - float(b["life"])))
					# видимая плотность: покрытие x ослабление (у почти растаявшего слоя плотность не видна)
					worst["sig"] = maxf(worst["sig"], absf(float(a["coverage"]) * WeatherModel.layer_sigma(a) - float(b["coverage"]) * WeatherModel.layer_sigma(b)))
				for k in prev:
					if not cur.has(k):
						var b: Dictionary = prev[k]
						worst["pop"] = maxf(worst["pop"], float(b["coverage"]) * minf(float(b["density"]), 1.0))
			prev = cur
			t += 5.0 / 60.0
		assert_eq(bad, "", "%s: layers valid for TerraSky" % id)
		assert_lt(max_n, CloudLayers.MAX_LAYERS + 1, "%s: at most 6 layers" % id)
		assert_lt(max_high, CloudLayers.MAX_HIGH + 1, "%s: at most 3 high layers" % id)
		assert_lt(worst["cov"], 0.06, "%s: coverage step %.3f in 5 min" % [id, worst["cov"]])
		assert_lt(worst["base"], 80.0, "%s: base step %.0f m in 5 min" % [id, worst["base"]])
		assert_lt(worst["thick"], 150.0, "%s: thickness step %.0f m" % [id, worst["thick"]])
		assert_lt(worst["life"], 0.08, "%s: life step %.3f" % [id, worst["life"]])
		assert_lt(worst["sig"], 0.2, "%s: visible density step %.3f" % [id, worst["sig"]])
		assert_lt(worst["pop"], 0.03, "%s: layers appear and go faded (%.3f)" % [id, worst["pop"]])
	# зерно слоя постоянное
	var m2 := _model("warm_front_24h", _t(9.0))
	var a := _layer(m2.state_at(_t(9.0) + 10.0), "Cs")
	var b := _layer(m2.state_at(_t(9.0) + 14.0), "Cs")
	assert_eq(int(a.get("seed", -1)), int(b.get("seed", -2)), "stable seed per genus")


func test_wetness_and_snow() -> void:
	var t0 := _t(9.0)
	var m := _model("rain_3h", t0)
	var ta := _arrival(m)
	var w0 := float(m.state_at(t0)["wetness"])
	var wr := float(m.state_at(ta + 2.0)["wetness"])
	assert_lt(w0, 0.1, "dry before the rain")
	assert_gt(wr, 0.7, "wet in the rain")
	var dur := 5.0
	var w_after := float(m.state_at(ta + dur + 3.0)["wetness"])
	var w_later := float(m.state_at(ta + dur + 28.0)["wetness"])
	assert_lt(w_later, w_after - 0.3, "dries afterwards (%.2f -> %.2f)" % [w_after, w_later])
	# снег: копится в мороз, тает в тепло
	var sn := _model("snowfall", t0)
	var tsn := _arrival(sn)
	var s8 := sn.state_at(tsn + 8.0)
	assert_eq(str(s8["precip_kind"]), "snow", "snowing")
	assert_gt(float(s8["snow"]), 0.5, "snow cover grows")
	assert_gt(float(s8["snow"]), float(sn.state_at(tsn + 2.0)["snow"]), "accumulates")
	assert_lt(float(sn.state_at(t0)["snow"]), 0.05, "no snow before")
	var warm := _model("snowfall", t0)
	warm.overrides = {"temp": 9.0}
	assert_eq(str(warm.state_at(tsn + 8.0)["precip_kind"]), "rain", "warm - rain instead")
	var melt := _model("snowfall", t0)
	var peak := float(melt.state_at(tsn + 14.0)["snow"])
	melt.overrides = {}
	melt.events = melt.events.filter(func(ev): return float(ev["t"]) < tsn + 0.5)
	melt.airmass = {"temp": 6.0, "dep": 5.0}
	melt.invalidate()
	assert_lt(float(melt.state_at(tsn + 40.0)["snow"]), 0.2, "melts when warm (from %.2f)" % peak)


func test_puddles_fill_and_outlast_wetness() -> void:
	var t0 := _t(9.0)
	var m := _model("rain_3h", t0)
	var ta := _arrival(m)
	assert_lt(float(m.state_at(t0)["puddle"]), 0.05, "no puddles before the rain")
	var pr := float(m.state_at(ta + 2.5)["puddle"])
	assert_gt(pr, 0.15, "puddles fill in a heavy rain (%.2f)" % pr)
	var dur := 5.0
	var a := m.state_at(ta + dur + 3.0)
	var b := m.state_at(ta + dur + 12.0)
	assert_lt(float(b["puddle"]), float(a["puddle"]), "puddles shrink")
	# вода в низинах держится дольше плёнки: доля оставшегося у луж не меньше, чем у мокрости
	var keep_p := float(b["puddle"]) / maxf(float(a["puddle"]), 1e-6)
	var keep_w := float(b["wetness"]) / maxf(float(a["wetness"]), 1e-6)
	assert_gt(keep_p, keep_w - 0.001, "puddles outlast the film (%.2f vs %.2f)" % [keep_p, keep_w])
	m.overrides = {"puddle": 0.42}
	assert_near(float(m.state_at(ta + 2.0)["puddle"]), 0.42, 1e-6, "pinned puddle")


## 15.11: вода на земле: впитывание по грунту, испарение по температуре и влажности, возраст, цветение, пределы.
func _run_pud(k: int, hours: float, rain: float, temp: float, rh: float, sun: float, wind: float, st := Vector3.ZERO) -> Vector3:
	var n := int(hours / 0.25)
	for _i in n:
		st = WeatherModel.puddle_step(st, k, rain, 0.0, temp, rh, sun, wind, 0.5, 0.25)
	return st


func test_puddle_infiltration_by_soil() -> void:
	# ливень 3 ч, затем сухо двое суток: на пористом грунте вода уходит, на плотном стоит
	var res := []
	for k in 3:
		var st := _run_pud(k, 3.0, 12.0, 15.0, 0.6, 0.0, 2.0)
		res.append(_run_pud(k, 48.0, 0.0, 15.0, 0.6, 0.0, 2.0, st))
	assert_gt((res[0] as Vector3).x, (res[1] as Vector3).x, "tight soil holds more than medium")
	assert_gt((res[1] as Vector3).x, (res[2] as Vector3).x + 0.05, "open soil lets the puddle go")
	assert_lt((res[2] as Vector3).x, 0.15, "after two days no puddle on open soil (%.2f)" % (res[2] as Vector3).x)


func test_puddle_evaporation_by_climate() -> void:
	var st := _run_pud(1, 3.0, 12.0, 20.0, 0.7, 0.0, 2.0)
	var dry_hot := _run_pud(1, 24.0, 0.0, 28.0, 0.35, 1.0, 5.0, st)
	var cool_humid := _run_pud(1, 24.0, 0.0, 8.0, 0.95, 0.0, 0.5, st)
	assert_gt(cool_humid.x, dry_hot.x + 0.1, "humid and cool: water stays; hot, dry, sunny: gone (%.2f vs %.2f)" % [cool_humid.x, dry_hot.x])
	var frozen := _run_pud(1, 24.0, 0.0, -6.0, 0.6, 0.5, 3.0, st)
	assert_gt(frozen.x, st.x * 0.9, "frozen: neither evaporates nor soaks in")


func test_puddle_bloom_needs_warm_and_time() -> void:
	var st := _run_pud(0, 4.0, 10.0, 24.0, 0.9, 0.0, 0.5)         # плотный грунт, тёплая влажная погода
	assert_lt(st.z, 0.01, "fresh rainwater is clean")
	var d2 := _run_pud(0, 48.0, 0.0, 24.0, 0.9, 0.0, 0.5, st)
	var d6 := _run_pud(0, 96.0, 0.0, 24.0, 0.9, 0.0, 0.5, d2)
	assert_gt(d2.y, 40.0, "age grows while the puddle stands")
	assert_gt(d6.z, 0.3, "six warm humid days: it blooms (%.2f, puddle %.2f)" % [d6.z, d6.x])
	assert_lt(d6.z, 1.0 + 1e-9)
	# холодно — не цветёт
	var c6 := _run_pud(0, 144.0, 0.0, 4.0, 0.9, 0.0, 0.5, st)
	assert_lt(c6.z, 0.02, "cold - no bloom")
	# свежий ливень промывает и обновляет
	var fl := _run_pud(0, 4.0, 15.0, 24.0, 0.9, 0.0, 0.5, d6)
	assert_lt(fl.z, d6.z * 0.7, "a downpour flushes the bloom")
	assert_lt(fl.y, d6.y * 0.5, "and renews the water")
	# высохло — цветения нет
	var dry := _run_pud(0, 400.0, 0.0, 30.0, 0.3, 1.0, 4.0, d6)
	assert_lt(dry.z, 0.05, "dried up: no bloom")
	assert_eq(dry.y, 0.0, "no puddle - age reset")


func test_puddle_limits() -> void:
	var st := _run_pud(1, 200.0, 40.0, 25.0, 0.95, 0.0, 0.0)
	assert_lt(st.x, 1.0 + 1e-9, "storage is finite")
	st = _run_pud(0, 24.0 * 60.0, 0.0, 25.0, 0.99, 0.0, 0.0, Vector3(1.0, 0.0, 0.0))
	assert_lt(st.y, WeatherModel.PUD_AGE_MAX + 1e-6 + 1e-9, "age is capped")
	assert_lt(st.z, 1.0 + 1e-9, "bloom is capped")


func test_ground_has_puddle_classes() -> void:
	var t0 := _t(9.0)
	var m := _model("rain_3h", t0)
	var ta := _arrival(m)
	var s := m.state_at(ta + 8.0)
	var pk: Array = s["puddle_k"]
	assert_eq(pk.size(), 3, "three soil classes")
	assert_gt((pk[0] as Vector3).x, (pk[2] as Vector3).x, "tight soil keeps more water than open")
	assert_near(float(s["puddle"]), (pk[1] as Vector3).x, 1e-9, "puddle is the medium class")
	m.overrides = {"bloom": 0.6}
	assert_near((m.state_at(ta + 8.0)["puddle_k"][2] as Vector3).z, 0.6, 1e-6, "pinned bloom")


func test_pins() -> void:
	var m := _model("fair", _t(9.0))
	var t := _t(13.0)
	m.overrides = {"wind": 20.0, "wind_dir": 90.0}
	var s := m.state_at(t)
	assert_near(float(s["wind"]), 20.0, 1e-6, "pinned wind")
	assert_near(float(s["beaufort"]), WeatherModel.beaufort_for(20.0), 1e-6, "Beaufort follows")
	assert_near(float(s["wind_dir"]), 90.0, 1e-6)
	m.overrides = {"precip": 4.0}
	s = m.state_at(t)
	assert_eq(str(s["precip_kind"]), "rain", "pinned rain")
	assert_lt(float(s["visibility"]), 15000.0, "rain cuts visibility")
	m.overrides = {"precip": 2.0, "temp": -4.0}
	assert_eq(str(m.state_at(t)["precip_kind"]), "snow", "cold - snow")
	m.overrides = {"wetness": 0.8, "snow": 0.3}
	s = m.state_at(t)
	assert_near(float(s["wetness"]), 0.8, 1e-6)
	assert_near(float(s["snow"]), 0.3, 1e-6)
	m.overrides = {}
	assert_eq(float(m.state_at(t)["precip"]), 0.0, "unpinned")


func test_scenarios_catalogue() -> void:
	var ids := WeatherScenarios.ids()
	for id in ["clear", "fair", "rain_3h", "warm_front_24h", "cold_front_6h", "storm_evening", "storm", "snowfall",
			"fog_morning", "wind_aloft"]:
		assert_has(ids, id, "scenario " + id)
	assert_eq(WeatherScenarios.title("cold_front_6h"), "Холодный фронт через 6 ч")
	var clear := _model("clear", _t(9.0))
	assert_eq((clear.state_at(_t(13.0))["cloud_layers"] as Array).size(), 0, "clear sky")
	var st := _model("storm", _t(9.0))
	var s := st.state_at(_t(12.0))
	assert_gt(float(s["beaufort"]), 7.0, "storm: gale")
	assert_lt(float(s["pressure"]), 995.0, "deep low")
	assert_gt(float(s["precip"]), 3.0, "heavy rain")
	var wa := _model("wind_aloft", _t(9.0))
	var ta := _arrival(wa)
	assert_gt(_cov(wa.state_at(ta - 8.0), "Ac", "lenticularis"), 0.2, "lenticulars 6-12 h ahead")
	assert_gt(float(wa.state_at(ta)["wind_aloft"]), float(wa.state_at(ta - 24.0)["wind_aloft"]) + 15.0, "jet aloft")
	assert_gt(float(wa.state_at(ta)["wind_summit"]), 18.0, "windy summit")
	for id2 in ids:
		var sc := WeatherScenarios.find(str(id2))
		for ev in WeatherScenarios.build_events(sc, _t(9.0)):
			assert_true(WeatherModel.EVENT_TYPES.has(str(ev["type"])), "%s: known event %s" % [id2, ev["type"]])
			assert_true(ev.has("t") and ev.has("intensity") and ev.has("dir"), "%s: event filled" % id2)
