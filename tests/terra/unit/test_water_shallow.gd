extends "res://tests/terra/framework/test_case.gd"
## W24: мелководье и пена по воде. Спектр TMA (OceanFFT.tma_phi, tma_ratio, depth_limited_hs - CPU-зеркало
## spectrum.glsl), полная групповая скорость, обратная дисперсия; разгон WX1 (Ocean.fetch_hs /
## fetch_peak_wavelength, открытый океан не меняется); обрушение по глубине и параметры пены по солёности и ПАВ
## (FoamModel - CPU-зеркало foam_map.glsl и униформы foam_water шейдера воды); сохранение разгона.

## WT0: модель моря - узел TerraOcean (в Mariner - автозагрузка Ocean): свой на каждый тест.
var Ocean: TerraOcean


func _make_ocean() -> void:
	if Ocean != null and is_instance_valid(Ocean):
		Ocean.free()
	Ocean = TerraOcean.new()
	add_child(Ocean)


func before_each() -> void:
	_make_ocean()


func after_each() -> void:
	Ocean.reset()


# ---------------- TMA ----------------

func test_tma_phi_limits() -> void:
	for w in [0.1, 0.3, 1.0, 3.0, 10.0]:
		assert_near(OceanFFT.tma_phi(w, OceanFFT.DEEP), 1.0, 1e-6, "deep water: no depth factor (w %.1f)" % w)
	# мелко: длинные волны гаснут сильнее коротких, φ монотонна по ω и по глубине
	var h := 3.0
	var prev := 0.0
	for i in 40:
		var w := 0.05 + 0.1 * i
		var p := OceanFFT.tma_phi(w, h)
		assert_true(p >= prev - 1e-9, "phi grows with omega")
		assert_between(p, 0.0, 1.0)
		prev = p
	assert_lt(OceanFFT.tma_phi(0.5, 3.0), 0.15, "long waves (T 12 s) on 3 m are strongly suppressed")
	assert_near(OceanFFT.tma_phi(5.0, 3.0), 1.0, 1e-6, "short waves are deep-water waves on 3 m")
	assert_lt(OceanFFT.tma_phi(0.8, 2.0), OceanFFT.tma_phi(0.8, 8.0), "shallower - smaller")
	# непрерывность на стыках кусков (ω_h = 1 и 2)
	var w1 := 1.0 / sqrt(5.0 / 9.81)
	assert_near(OceanFFT.tma_phi(w1 * 0.9999, 5.0), OceanFFT.tma_phi(w1 * 1.0001, 5.0), 1e-3)
	assert_near(OceanFFT.tma_phi(2.0 * w1 * 0.9999, 5.0), 1.0, 1e-3)


func test_tma_ratio_and_depth_limited_hs() -> void:
	var wp_sea := sqrt(9.81 * TAU / 40.0)
	var wp_long := sqrt(9.81 * TAU / 200.0)
	assert_near(OceanFFT.tma_ratio(wp_sea, 3.3, 4000.0), 1.0, 1e-9, "deep: unchanged")
	assert_near(OceanFFT.tma_ratio(wp_sea, 3.3, 200.0), 1.0, 0.01, "200 m is deep for a 40 m sea")
	var prev := 0.0
	for h in [1.0, 2.0, 4.0, 8.0, 16.0, 32.0, 64.0]:
		var r := OceanFFT.tma_ratio(wp_sea, 3.3, h)
		assert_between(r, 0.0, 1.0 + 1e-6)
		assert_true(r >= prev - 1e-6, "less suppression in deeper water (h %.0f)" % h)
		prev = r
	assert_lt(OceanFFT.tma_ratio(wp_long, 7.0, 6.0), OceanFFT.tma_ratio(wp_sea, 3.3, 6.0), "long swell suppressed more")
	for h in [0.5, 2.0, 5.0, 20.0]:
		assert_true(OceanFFT.depth_limited_hs(12.0, wp_sea, 3.3, h) <= OceanFFT.BREAK_HS * h + 1e-6, "breaking cap h %.1f" % h)
	assert_near(OceanFFT.depth_limited_hs(3.0, wp_sea, 3.3, 4000.0), 3.0, 1e-6)


func test_fft_alpha_consistent_with_target_hs() -> void:
	# alpha нормирован по ∫ J·φ: дисперсия FFT на этой глубине = target_hs² / 16, глубоководный уровень alpha тот же
	var wp := sqrt(9.81 * TAU / 40.0)
	var h := 5.0
	var bo := OceanFFT.band_omegas(h)
	var bd := OceanFFT.band_omegas(OceanFFT.DEEP)
	var hs0 := 3.0
	var hs := hs0 * sqrt(OceanFFT.tma_ratio(wp, 3.3, h))
	var a_sh := OceanFFT._alpha_for(hs, wp, 3.3, bo[0], bo[3], h)
	var a_dp := OceanFFT._alpha_for(hs0, wp, 3.3, bd[0], bd[3])
	assert_near(a_sh / a_dp, 1.0, 0.02, "TMA keeps the deep-water spectrum level (alpha)")
	var var_sh := a_sh * OceanFFT._spec_int(wp, 3.3, bo[0], bo[3], OceanFFT.depth_key(h))
	assert_near(var_sh, hs * hs / 16.0, 1e-4)


func test_dispersion_inverse_and_group_velocity() -> void:
	for h: float in [0.7, 3.0, 20.0, 4000.0]:
		for k: float in [0.02, 0.1, 0.5, 2.0]:
			var w := OceanFFT.omega_g(k, h)
			assert_near(OceanFFT.wavenumber(w, h) / k, 1.0, 1e-4, "k(omega(k)) h %.1f k %.2f" % [h, k])
			# полная dω/dk - численная производная дисперсии (с натяжением)
			var dk := k * 1e-3
			var num := (OceanFFT.dispersion(k + dk, h) - OceanFFT.dispersion(k - dk, h)) / (2.0 * dk)
			assert_near(OceanFFT.dispersion_dk(k, h) / num, 1.0, 2e-3, "group velocity h %.1f k %.2f" % [h, k])
	# мелкая вода: cg -> √(g h)
	assert_near(OceanFFT.dispersion_dk(0.005, 2.0), sqrt(9.81 * 2.0), 0.01)


func test_fold_limit_and_slopes_deep_default() -> void:
	var f := OceanFFT.new()
	var bd := OceanFFT.band_omegas(OceanFFT.DEEP)
	var wp := sqrt(9.81 * TAU / Ocean.peak_wavelength_for(20.0))
	var a := OceanFFT._alpha_for(6.0, wp, 3.3, bd[0], bd[3])
	f.chop = 1.15
	var k_def := f._fold_limit(a, wp, 0.0, 0.5, bd[0], bd[3])
	var k_deep := f._fold_limit(a, wp, 0.0, 0.5, bd[0], bd[3], 4000.0)
	assert_near(k_def, k_deep, 1e-6, "4 km is deep: same as before W24")
	# на мелководье при том же alpha: часть спектра погашена (φ), но волны той же частоты короче - наклоны
	# считаются по k(ω, h); результат - доля в (0, 1]
	var k_sh := f._fold_limit(a, wp, 0.0, 0.5, OceanFFT.band_omegas(3.0)[0], bd[3], 3.0)
	assert_between(k_sh, 0.05, 1.0)
	assert_lt(OceanFFT._slope_moment(wp, 3.3, 0.3, 1.0, 2.0), OceanFFT._slope_moment(wp, 3.3, 0.3, 1.0), "TMA suppresses long-wave slopes")
	f.free()


func test_whitecap_threshold_lower_in_shallow() -> void:
	var wp := sqrt(9.81 * TAU / 40.0)
	assert_near(OceanFFT.whitecap_shallow_gain(wp, 4000.0), 1.0, 1e-4)
	assert_gt(OceanFFT.whitecap_shallow_gain(wp, 2.0), 1.1, "steeper waves: whitecaps at less compression")
	assert_lt(OceanFFT.whitecap_shallow_gain(wp, 2.0), 1.2501)


func test_target_hs_open_deep_unchanged_shallow_tma() -> void:
	Ocean.set_depth(4000.0)
	for b in range(0, 13):
		Ocean.set_beaufort(float(b))
		assert_near(Ocean.target_hs(), Ocean.hs_for_beaufort(float(b)), 1e-5, "open deep ocean B%d unchanged" % b)
		assert_near(Ocean.sea_peak_wavelength(), Ocean.peak_wavelength_for(maxf(Ocean.wind_speed(), 0.5)), 1e-5)
	Ocean.set_beaufort(8.0)
	Ocean.set_depth(6.0)
	var hs6 := Ocean.target_hs()
	assert_lt(hs6, Ocean.hs_for_beaufort(8.0), "TMA lowers Hs on 6 m")
	assert_true(hs6 <= 0.55 * 6.0 + 1e-6)
	Ocean.set_depth(20.0)
	assert_gt(Ocean.target_hs(), hs6, "deeper - higher")
	# «шторм» (пена, острота) идёт по ветру, а не по сниженной высоте: море, набравшее цель, - те же баллы
	Ocean.set_depth(4000.0)
	Ocean.snap_waves()
	var cb_deep := Ocean.current_beaufort()
	Ocean.set_depth(6.0)
	Ocean.snap_waves()
	assert_near(Ocean.current_beaufort(), cb_deep, 1.01, "current Beaufort follows the wind in shallow water")


# ---------------- разгон (WX1) ----------------

func test_fetch_laws_monotonic() -> void:
	var u := 15.0
	assert_eq(Ocean.fetch_hs(u, 0.0), INF, "0 km = open ocean, no limit")
	assert_eq(Ocean.fetch_peak_wavelength(u, 0.0), INF)
	var ph := 0.0
	var pl := 0.0
	for x in [0.5, 1.0, 3.0, 10.0, 30.0, 100.0, 300.0, 1000.0]:
		var hs := Ocean.fetch_hs(u, x)
		var lam := Ocean.fetch_peak_wavelength(u, x)
		assert_true(hs >= ph, "Hs grows with fetch (%s km)" % x)
		assert_true(lam >= pl, "peak lengthens with fetch (%s km)" % x)
		ph = hs
		pl = lam
	# JONSWAP: g Hs / U² = 1.6e-3 (g X / U²)^½ - 10 км при 15 м/с: ~0.76 м, Tp ~3.3 с
	assert_near(Ocean.fetch_hs(u, 10.0), 1.6e-3 * u * sqrt(10000.0 / 9.81), 1e-4)
	assert_between(Ocean.fetch_peak_wavelength(u, 10.0), 12.0, 25.0)
	# полностью развитое море - предел
	assert_true(Ocean.fetch_hs(u, 1e6) <= 0.243 * u * u / 9.81 + 1e-6)
	# короткий разгон - круче (Hs / λ больше)
	assert_gt(Ocean.fetch_hs(u, 2.0) / Ocean.fetch_peak_wavelength(u, 2.0), Ocean.fetch_hs(u, 50.0) / Ocean.fetch_peak_wavelength(u, 50.0))


func test_fetch_limits_sea_open_ocean_unchanged() -> void:
	Ocean.set_beaufort(7.0)
	Ocean.snap_waves()
	var cb_open := Ocean.current_beaufort()
	var hs_open := Ocean.target_hs()
	var lam_open := Ocean.sea_peak_wavelength()
	Ocean.set_fetch(0.0)
	assert_near(Ocean.target_hs(), hs_open, 1e-6)
	Ocean.set_fetch(5000.0)
	assert_near(Ocean.target_hs(), hs_open, 1e-6, "very long fetch: Beaufort/duration is the limit")
	assert_near(Ocean.sea_peak_wavelength(), lam_open, 1e-6)
	Ocean.set_fetch(5.0)
	assert_lt(Ocean.target_hs(), hs_open * 0.6, "5 km fetch: lower sea")
	assert_lt(Ocean.sea_peak_wavelength(), lam_open, "and shorter waves")
	assert_gt(Ocean.target_hs() / Ocean.sea_peak_wavelength(), 0.02, "short and steep")
	Ocean.snap_waves()
	assert_near(Ocean.current_beaufort(), cb_open, 1.01, "whitecaps still follow the wind")


func test_fetch_save_roundtrip() -> void:
	Ocean.set_fetch(12.5)
	var d := Ocean.save_state()
	assert_near(float(d["fetch_km"]), 12.5, 1e-6)
	var back = JSON.parse_string(JSON.stringify({"f": d["fetch_km"]}))
	assert_near(float(back["f"]), 12.5, 1e-6, "JSON-safe (save file)")
	Ocean.reset()
	assert_eq(Ocean.fetch_km, 0.0, "reset: open ocean")
	Ocean.load_state(d)
	assert_near(Ocean.fetch_km, 12.5, 1e-6, "fetch restored")
	var old := d.duplicate()
	old.erase("fetch_km")
	Ocean.load_state(old)
	assert_eq(Ocean.fetch_km, 0.0, "old saves: open ocean")


# ---------------- пена: обрушение по глубине и по воде ----------------

func test_depth_breaking_rate() -> void:
	assert_eq(FoamModel.depth_break_rate(0.3, 2.0), 0.0, "H/h 0.3: no breaking")
	assert_eq(FoamModel.depth_break_rate(-1.0, 2.0), 0.0, "trough")
	assert_eq(FoamModel.depth_break_rate(0.5, 100.0), 0.0, "deep")
	var r := FoamModel.depth_break_rate(1.0, 2.0)      # H/h = 1
	assert_near(r, (1.0 - FoamModel.DEPTH_GAMMA) * FoamModel.DEPTH_BREAK_K, 1e-6)
	assert_gt(FoamModel.depth_break_rate(1.2, 2.0), r, "more over the limit - more foam")


func test_foam_by_salinity() -> void:
	assert_lt(FoamModel.salinity_k(0.1), 0.01, "fresh")
	assert_gt(FoamModel.salinity_k(35.0), 0.99, "sea")
	assert_between(FoamModel.salinity_k(7.0), 0.3, 0.7, "Baltic: transition (Craig 1993: ~5-6 per mille)")
	var fresh := FoamModel.water_foam(0.1, 0.05)
	var salt := FoamModel.water_foam(35.0, 0.05)
	assert_lt(fresh["whitecap"], salt["whitecap"], "fewer whitecaps in fresh water")
	assert_lt(fresh["fresh_tau"], salt["fresh_tau"], "fresh-water foam dies faster")
	assert_lt(fresh["old_tau"], salt["old_tau"])
	assert_lt(fresh["bright"], salt["bright"], "fresh-water foam greyer")
	assert_gt(fresh["ramp"], salt["ramp"], "bigger bubbles: softer, more translucent edge")
	var brine := FoamModel.water_foam(250.0, 0.05)
	assert_near(brine["whitecap"], salt["whitecap"], 1e-6)


func test_foam_by_surfactants() -> void:
	var clean := FoamModel.water_foam(35.0, 0.03)
	var rich := FoamModel.water_foam(35.0, 0.45)
	assert_lt(clean["flake"], 0.01, "clean ocean: lace")
	assert_gt(rich["flake"], 0.95, "organics: flakes")
	assert_gt(rich["old_tau"], clean["old_tau"] * 2.0, "stable foam lives longer")
	assert_lt(rich["ramp"], clean["ramp"] * 0.5, "crisp edges")
	assert_gt(rich["opacity"], clean["opacity"], "opaque")
	var tint := FoamModel.foam_tint(Color(0.9, 0.9, 0.9), 0.1, 0.35)
	assert_gt(tint.r, tint.b + 0.05, "tannin rivers: yellowish foam")


func test_presets_salinity_and_foam_character() -> void:
	Ocean._load_presets()
	# 77 (с Мёртвым морем) + Аральское (1960, Малое, Большое) + 15 исчезнувших и древних + 68 (24.10: 14 морей/заливов/
	# проливов, 26 озёр, 27 рек, Каховское водохранилище) + 32 болота и плавни (24.10, группа wetland) + 20 опасных
	# водоёмов (25.10, группа hazard; Натрон - в озёрах, с полями опасности)
	assert_eq(Ocean.WATER_ORDER.size(), 215)
	for id in Ocean.WATER_ORDER:
		assert_true(Ocean.WATER_PRESETS[id].has("salinity"), "%s has salinity" % id)
	var want := {"black": [16.0, 19.0], "baltic": [5.0, 9.0], "azov": [9.0, 13.0], "red": [39.0, 42.0],
		"great_salt": [150.0, 300.0], "lemurian": [150.0, 350.0], "superior": [0.0, 0.5], "baikal": [0.0, 0.5],
		"aral_1960": [8.0, 12.0], "aral_north": [5.0, 12.0], "aral_south": [100.0, 250.0], "dead_sea": [330.0, 350.0],
		"dnieper_upper": [0.1, 0.6], "dnieper_kyiv": [0.1, 0.6], "dnieper_kremenchuk": [0.1, 0.6],
		"dnieper_kherson": [0.1, 0.8], "dnieper_bug_estuary": [1.0, 11.0], "issyk_kul": [5.0, 7.0], "van": [18.0, 25.0],
		"hillier": [150.0, 350.0], "gulf_of_bothnia": [2.0, 6.0], "bosphorus": [16.0, 19.0], "rio_negro": [0.0, 0.1]}
	for id in want:
		assert_between(float(Ocean.WATER_PRESETS[id]["salinity"]), want[id][0], want[id][1], id)
	# новые группы: Днепр по участкам - реки, Каховское - исчезнувшие; Риу-Негру - чёрная вода (танины), Кременчуг - цветение
	for id in ["dnieper_upper", "dnieper_kyiv", "dnieper_kremenchuk", "dnieper_kherson", "dnieper_bug_estuary"]:
		assert_eq(str(Ocean.WATER_PRESETS[id]["group"]), "river", id)
	assert_eq(str(Ocean.WATER_PRESETS["kakhovka"]["group"]), "historical")
	assert_gt(float(Ocean.WATER_PRESETS["rio_negro"]["tannin"]), 0.7, "Rio Negro: black water")
	assert_lt(float(Ocean.WATER_PRESETS["rio_negro"]["sand"]), 0.1, "Rio Negro: almost no silt")
	assert_gt(float(Ocean.WATER_PRESETS["dnieper_kremenchuk"]["plankton"]), 0.8, "Kremenchuk: bloom")
	var hil: Color = Ocean.WATER_PRESETS["hillier"]["deep"]
	assert_gt(hil.r, hil.g + 0.3, "Hillier: pink")
	# болота (wetland): чёрная вода торфяников, приливные осушки, содовое зелёное, солоноватые мангры
	assert_eq(Ocean.presets_in("wetland").size(), 32)
	for id in ["okefenokee", "great_dismal"]:
		assert_eq(str(Ocean.WATER_PRESETS[id]["group"]), "wetland", id)
		assert_gt(float(Ocean.WATER_PRESETS[id]["tannin"]), 0.7, "%s: black water" % id)
	assert_between(float(Ocean.WATER_PRESETS["wadden_sea"]["salinity"]), 25.0, 33.0, "Wadden Sea: seawater")
	assert_gt(float(Ocean.WATER_PRESETS["wadden_sea"]["sand"]), 0.4, "Wadden Sea: turbid")
	assert_between(float(Ocean.WATER_PRESETS["sundarbans"]["salinity"]), 2.0, 20.0, "Sundarbans: brackish")
	var nak: Dictionary = Ocean.WATER_PRESETS["nakuru"]
	var nd: Color = nak["deep"]
	assert_gt(nd.g, nd.r + 0.08, "Nakuru: green override")
	assert_gt(nd.g, nd.b + 0.08, "Nakuru: green, not blue")
	assert_gt(float(nak["plankton"]), 0.8, "Nakuru: Arthrospira bloom")
	assert_gt(float(nak["salinity"]), 5.0, "Nakuru: saline soda lake")
	# T12: необязательные поля растительности загружаются и копируются (не общие с таблицей)
	var fl0: Dictionary = Ocean.WATER_PRESETS["ibera"]["floating"]
	for k in ["duckweed", "hyacinth", "lilies", "victoria", "reeds_edge"]:
		assert_between(float(fl0[k]), 0.0, 1.0, "ibera floating.%s" % k)
	assert_between(float(Ocean.WATER_PRESETS["ibera"]["bottom_veg"]), 0.0, 1.0)
	Ocean.set_water_preset("ibera")
	(Ocean.water["floating"] as Dictionary)["lilies"] = 0.99
	assert_lt(float(fl0["lilies"]), 0.9, "preset table keeps its own floating dict")
	assert_false(Ocean.WATER_PRESETS["atlantic"].has("floating"), "non-wetland presets have no vegetation fields")
	Ocean.set_depth(4000.0)
	var fl := {}
	for id in ["pacific", "atlantic", "black", "superior", "erie", "amazon"]:
		Ocean.set_water_preset(id)
		fl[id] = Ocean.foam_water()
	assert_gt(fl["black"]["flake"], 0.8, "Black Sea: flakes")
	assert_lt(fl["pacific"]["flake"], 0.05, "open ocean: lace")
	for key in ["whitecap", "fresh_tau", "old_tau", "bright", "ramp"]:
		assert_near(float(fl["atlantic"][key]), 1.0, 0.3, "Atlantic (default) close to the old look: %s" % key)
	assert_lt(fl["superior"]["whitecap"], 0.7, "clear fresh lake: fewer whitecaps")
	assert_gt(fl["erie"]["flake"], 0.8, "lake in bloom: flakes")
	# у берега органики больше
	Ocean.set_water_preset("black")
	Ocean.set_depth(5.0)
	assert_gt(float(Ocean.foam_water()["surfactant"]), float(fl["black"]["surfactant"]), "coastal: more organics")
	# танины - желтоватая пена
	Ocean.set_water_preset("ob")
	var c: Color = Ocean.water_look()["foam"]
	assert_gt(c.r, c.b, "tannin river foam is yellowish")


func test_print_table() -> void:
	var line := ""
	for h in [1.0, 3.0, 10.0, 30.0, 100.0]:
		Ocean.set_depth(h)
		Ocean.set_beaufort(8.0)
		line += " h%.0f:%.2f" % [h, Ocean.target_hs()]
	print("  W24 B8 Hs by depth (deep %.2f):%s" % [Ocean.hs_for_beaufort(8.0), line])
	Ocean.set_depth(4000.0)
	line = ""
	for x in [1.0, 5.0, 20.0, 100.0, 0.0]:
		Ocean.set_fetch(x)
		line += " X%s:%.2fm/%.0fm" % [str(x), Ocean.target_hs(), Ocean.sea_peak_wavelength()]
	print("  W24 B7-8 fetch (Hs/peak):" + line)
	assert_true(true)


func test_dead_sea_density() -> void:
	# Мёртвое море ~342 ‰ - плотность ~1240 кг/м3 (формула даёт ~1250), океан ~1027
	Ocean.set_water_preset("dead_sea")
	assert_between(Ocean.water_density(), 1225.0, 1265.0, "Dead Sea density")
	Ocean.set_water_preset("atlantic")
	assert_between(Ocean.water_density(), 1024.0, 1030.0, "ocean density")


# ---------------- опасные водоёмы (25.10, группа hazard) ----------------

const HAZARD_TYPES := ["acid", "alkaline", "gas_co2", "gas_ch4", "radioactive", "thermal", "toxic", "bloom", "hypersaline"]


func test_hazard_presets() -> void:
	Ocean._load_presets()
	var gids := []
	for g in Ocean.WATER_GROUPS:
		gids.append(str(g[0]))
	assert_has(gids, "hazard")
	var hz := Ocean.presets_in("hazard")
	assert_eq(hz.size(), 20)
	var P := Ocean.WATER_PRESETS
	assert_lt(float(P["berkeley_pit"]["ph"]), 3.0, "Berkeley Pit: acid mine water")
	assert_lt(float(P["kawah_ijen"]["ph"]), 1.0, "Kawah Ijen: hyperacid")
	assert_gt(float(P["mono"]["ph"]), 9.0, "Mono Lake: alkaline")
	assert_between(float(P["mono"]["salinity"]), 70.0, 90.0, "Mono Lake ~81 g/L")
	assert_gt(float(P["boiling_lake"]["temp"]), 80.0, "Boiling Lake: 82-92 C")
	assert_between(float(P["frying_pan"]["temp"]), 50.0, 60.0)
	assert_gt(float(P["retba"]["salinity"]), 200.0, "Retba: brine")
	assert_gt(float(P["kara_bogaz_gol"]["salinity"]), 250.0)
	assert_eq(str(P["mono"]["hazard"]["type"]), "alkaline", "Mono Lake: no radioactive hazard")
	for id in ["karachay", "chernobyl_pond"]:
		assert_eq(str(P[id]["hazard"]["type"]), "radioactive", id)
	# Натрон не продублирован: в озёрах, с полями опасности
	assert_eq(str(P["natron"]["group"]), "lake")
	assert_eq(str(P["natron"]["hazard"]["type"]), "alkaline")
	assert_false(hz.has("natron"), "Natron not duplicated in hazard")
	# все поля опасности - допустимые
	var n_hz := 0
	for id in Ocean.WATER_ORDER:
		var p: Dictionary = P[id]
		if p.has("hazard"):
			n_hz += 1
			var h: Dictionary = p["hazard"]
			assert_has(HAZARD_TYPES, str(h["type"]), "%s hazard type" % id)
			assert_between(float(h["level"]), 0.0, 1.0, "%s hazard level" % id)
			assert_gt(str(h["note"]).length(), 10, "%s hazard note" % id)
		if p.has("ph"):
			assert_between(float(p["ph"]), -1.0, 14.0, "%s ph" % id)
		if p.has("gas_eruption"):
			assert_true(str(p["hazard"]["type"]).begins_with("gas_"), "%s: gas lake" % id)
			assert_gt(float(p["gas_eruption"]["typical_cloud_height_m"]), 0.0, id)
		else:
			assert_false(p.has("hazard") and str(p["hazard"]["type"]).begins_with("gas_"), "%s: gas lake needs gas_eruption" % id)
		assert_between(float(p["temp"]), -2.0, 100.0, "%s temp" % id)
	assert_eq(n_hz, 20, "19 hazard presets (Peigneur - event, no hazard) + Natron")
	# пигментные цвета - художественные
	for id in ["berkeley_pit", "rio_tinto", "laguna_colorada", "retba", "kawah_ijen", "nyos_1986"]:
		assert_near(float(P[id].get("art", 0.0)), 1.0, 1e-6, "%s: art colour" % id)
	var bp: Color = P["berkeley_pit"]["deep"]
	assert_gt(bp.r, bp.b + 0.2, "Berkeley Pit: rusty red")
	var ny: Color = P["nyos_1986"]["deep"]
	assert_gt(ny.r, ny.b + 0.15, "Nyos 1986: red-brown")
	# новые поля копируются глубоко (таблица не меняется правкой воды)
	Ocean.set_water_preset("nyos")
	(Ocean.water["hazard"] as Dictionary)["level"] = 0.99
	(Ocean.water["gas_eruption"] as Dictionary)["typical_cloud_height_m"] = 1.0
	assert_lt(float(P["nyos"]["hazard"]["level"]), 0.9, "preset table keeps its own hazard dict")
	assert_gt(float(P["nyos"]["gas_eruption"]["typical_cloud_height_m"]), 10.0)
	Ocean.set_water_preset("kawah_ijen")
	assert_lt(float(Ocean.water["ph"]), 1.0, "ph travels with the water copy")
	for id in hz:
		Ocean.set_water_preset(id)
		var vis := Ocean.water_visibility()
		assert_true(is_finite(vis) and vis > 0.0, "%s visibility" % id)
		var l := Ocean.water_look()
		assert_true(is_finite((l["deep"] as Color).r), "%s look" % id)


func test_hot_water_density_heat_fog() -> void:
	# плотность горячей воды: Келл - 965 при 90 °C, 958 при 100 °C (пресная)
	Ocean.set_water_preset("boiling_lake")
	assert_between(Ocean.water_density(), 955.0, 975.0, "Boiling Lake ~90 C")
	Ocean.set_water("salinity", 0.0)
	Ocean.set_water_temp(90.0)
	assert_near(Ocean.water_density(), 965.3, 0.5, "fresh 90 C")
	Ocean.set_water_temp(100.0)
	assert_near(Ocean.water_density(), 958.4, 0.5, "fresh 100 C")
	Ocean.set_water_temp(150.0)
	assert_near(Ocean.water_temp(), 100.0, 1e-6, "slider clamp at 100 C")
	Ocean.set_water_temp(4.0)
	assert_near(Ocean.water_density(), 999.97, 0.02, "fresh maximum at 4 C")
	# тепловой баланс у 90 °C: конечен, без раскачки (испарение - десятки кВт/м² при ветре)
	for c in [[10.0, 5.0], [0.5, 40.0], [0.5, 2.0], [4000.0, 25.0]]:
		var f := {"t_air": 20.0, "rh": 0.7, "wind": c[1], "sun": 0.3, "cloud": 0.5}
		var fl := WaterHeat.fluxes(90.0, f)
		for k in fl:
			assert_true(is_finite(float(fl[k])), "flux %s finite (%s)" % [k, c])
		assert_gt(float(fl["lat"]), 1000.0, "hot water: strong evaporation")
		var prev := 90.0
		var t := 90.0
		for i in 48:
			t = WaterHeat.step(t, 1.0, c[0], f, 3600.0, 965.0)
			assert_true(is_finite(t), "finite (%s)" % [c])
			assert_lt(t, prev + 1e-6, "cools monotonically, no oscillation (%s)" % [c])
			assert_gt(t, 10.0, "does not overshoot below the air (%s)" % [c])
			prev = t
	# авто: геотермальный приток держит Кипящее озеро у 90 °C
	Ocean.set_water_preset("boiling_lake")
	Ocean.set_depth(12.0)
	var fh := {"t_air": 22.0, "rh": 0.85, "wind": 6.0, "sun": 0.0, "cloud": 0.6, "time_scale": 1.0}
	Ocean.water_heat_step(12.0 * 3600.0, fh)
	assert_near(Ocean.water_temp(), 90.0, 0.5, "geothermal source holds the boiling lake")
	assert_true(is_finite(Ocean.water_temp_rate))
	Ocean.set_water_preset("superior")
	Ocean.set_water_temp(90.0)
	Ocean.water_temp_auto = true
	Ocean.water_heat_step(12.0 * 3600.0, fh)
	assert_lt(Ocean.water_temp(), 85.0, "no geothermal source: hot water cools")
	# (туман над водой SeaFog - не перенесён, WT0)

