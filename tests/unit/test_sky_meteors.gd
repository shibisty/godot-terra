extends "res://tests/framework/test_case.gd"
## 13.11: метеоры неба (SkyMeteors): Персеиды по календарю (пик 12–13 авг., вне июля–августа нет), радиант в Персее
## (над Японией ночью — на северо-востоке, высоко к утру), метеоры потока летят от радианта, спорадические — раз-два
## за ночь, след гаснет.

const SkyMeteors := preload("res://addons/terra_sky/core/sky_meteors.gd")


func _sky(doy: int, hours: float) -> TerraSky:
	var s := TerraSky.new()
	s.latitude = 35.36
	s.longitude = 138.73
	s.year = 2026
	s.day_of_year = doy
	s.time_of_day = hours
	return s


func test_perseids_calendar() -> void:
	var sh: Dictionary = SkyMeteors.SHOWERS["perseids"]
	assert_near(SkyMeteors.zhr(sh, 224.5), 100.0, 0.5, "пик ZHR 100")
	assert_true(SkyMeteors.zhr(sh, 214.0) < 40.0 and SkyMeteors.zhr(sh, 214.0) > 10.0, "1 авг. — десятки")
	assert_eq(SkyMeteors.zhr(sh, 150.0), 0.0, "в мае нет")
	assert_eq(SkyMeteors.zhr(sh, 250.0), 0.0, "в сентябре нет")
	var q: Dictionary = SkyMeteors.SHOWERS["quadrantids"]
	assert_true(SkyMeteors.zhr(q, 364.0) > 0.0, "Квадрантиды начинаются в конце декабря")


func test_perseid_radiant_sky() -> void:
	var s := _sky(224, 3.0)       # 12 авг., 3 ч ночи
	var r := s.radiant_direction("perseids")
	var alt := rad_to_deg(asin(r.y))
	var az := fposmod(rad_to_deg(atan2(r.x, -r.z)), 360.0)
	assert_true(alt > 45.0 and alt < 80.0, "к утру радиант высоко: %.1f°" % alt)
	assert_true(az > 0.0 and az < 90.0, "на северо-востоке: %.1f°" % az)
	var e := _sky(224, 21.0).radiant_direction("perseids")
	assert_true(rad_to_deg(asin(e.y)) < alt, "вечером ниже, чем к утру")
	s.free()


func test_shower_meteor_flies_from_radiant() -> void:
	var s := _sky(224, 2.0)
	var r := s.radiant_direction("perseids")
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in 30:
		var m := SkyMeteors.spawn(rng, "perseids", r)
		assert_false(m.is_empty())
		var a: Vector3 = m["a"]
		var b: Vector3 = m["b"]
		assert_true(b.angle_to(r) > a.angle_to(r), "конец дальше от радианта")
		assert_near(a.cross(b).normalized().dot(r), 0.0, 1e-3, "путь — по большому кругу через радиант")
		assert_true(a.y > 0.25, "начало над горизонтом")
	assert_true(SkyMeteors.spawn(rng, "perseids", Vector3(0, -0.5, -0.86)).is_empty(), "радиант под горизонтом — нет")
	s.free()


func test_rates_and_life() -> void:
	var s := _sky(150, 1.0)
	var h := SkyMeteors.hourly(2.0, 150.0, s.star_basis())
	assert_near(float(h[""]) * SkyMeteors.NIGHT_H, 2.0, 1e-4, "спорадические — 2 за ночь")
	assert_eq(h.size(), 1, "в мае потоков нет")
	var p := SkyMeteors.hourly(2.0, 224.6, _sky(224, 3.0).star_basis())
	assert_true(float(p["perseids"]) * SkyMeteors.NIGHT_H > 8.0, "в пик Персеид — больше десятка за ночь")
	var rng := RandomNumberGenerator.new()
	var m := SkyMeteors.spawn(rng)
	var n := 0
	while SkyMeteors.step(m, 0.05):
		n += 1
		assert_true(n < 200, "гаснет")
	var pk: Array = SkyMeteors.pack([m])
	assert_eq(int(pk[3]), 1)
	s.free()


func test_sky_spawns_at_night_only() -> void:
	var s := _sky(224, 12.0)
	s.time_scale = 3600.0 * 20.0       # 20 ч за секунду
	s.meteors_per_night = 400.0
	s._meteors_step(0.01)
	assert_eq(s.active_meteors().size(), 0, "днём нет")
	s.time_of_day = 1.0
	for i in 20:
		s._meteors_step(0.01)
	assert_true(s.active_meteors().size() > 0, "ночью есть")
	s.free()
