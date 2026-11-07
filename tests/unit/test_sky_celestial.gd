extends "res://tests/framework/test_case.gd"
## WS0: небесная механика (Celestial, перенос из Mariner) и солнце TerraSky по дате, месту и времени: юлианская
## дата, высота солнца в полдень в равноденствие и солнцестояние, восход на востоке, полдень на юге, полнолуние,
## Полярная звезда на высоте широты, обратная задача «время по высоте солнца».


func _sky(lat: float, lon: float, doy: int, year := 2026) -> TerraSky:
	var s := TerraSky.new()      # не в дереве: только расчёты
	s.latitude = lat
	s.longitude = lon
	s.day_of_year = doy
	s.year = year
	return s


## Наибольшая высота солнца за сутки, ° (шаг 2 мин).
func _max_elev(s: TerraSky) -> Array:
	var best := -90.0
	var at := 0.0
	for i in 720:
		var h := i / 30.0
		var e := s.sun_elevation(h)
		if e > best:
			best = e
			at = h
	return [best, at]


func test_julian_epoch() -> void:
	assert_near(Celestial.julian(2000, 1, 12.0), 2451545.0, 1e-6, "J2000.0 = 1 Jan 2000 12h UT")
	assert_near(Celestial.julian(2026, 1, 0.0) - Celestial.julian(2025, 1, 0.0), 365.0, 1e-6, "a year apart")
	assert_eq(Celestial.zone_of(138.73), 9, "Fuji: UTC+9")
	assert_eq(Celestial.zone_of(-75.0), -5)


func test_noon_elevation_equinox_and_solstice() -> void:
	# равноденствие (20 марта = день 79): в полдень высота = 90° - широта
	for lat in [0.0, 35.36, 45.0, 60.0, -33.9]:
		var s := _sky(lat, 0.0, 79)
		var m := _max_elev(s)
		assert_near(float(m[0]), 90.0 - absf(lat), 0.8, "equinox noon at lat %.1f: %.2f" % [lat, m[0]])
		s.free()
	# летнее солнцестояние (21 июня = день 172): 90 - φ + 23.44
	var s2 := _sky(45.0, 0.0, 172)
	assert_near(float(_max_elev(s2)[0]), 90.0 - 45.0 + 23.44, 0.6, "summer solstice")
	s2.free()
	var s3 := _sky(45.0, 0.0, 355)
	assert_near(float(_max_elev(s3)[0]), 90.0 - 45.0 - 23.44, 0.6, "winter solstice")
	s3.free()


func test_noon_south_sunrise_east_sunset_west() -> void:
	var s := _sky(35.36, 138.73, 95)
	var m := _max_elev(s)
	var noon: float = m[1]
	assert_between(noon, 11.3, 12.4, "Fuji local noon (JST, lon 138.7 E) ~11:45")
	var dn := s.sun_direction(noon)
	var hz := Vector2(dn.x, dn.z).normalized()
	assert_gt(hz.y, 0.99, "northern mid-latitude: noon sun is in the south (+Z)")
	assert_lt(absf(hz.x), 0.05, "and on the meridian")
	# восход: высота меняет знак утром - солнце на востоке (+X); закат - на западе
	var rise := -1.0
	var sett := -1.0
	for i in 1440:
		var h := i / 60.0
		var e0 := s.sun_elevation(h)
		var e1 := s.sun_elevation(h + 1.0 / 60.0)
		if e0 < 0.0 and e1 >= 0.0:
			rise = h
		if e0 >= 0.0 and e1 < 0.0:
			sett = h
	assert_between(rise, 5.0, 6.0, "early April sunrise at Fuji ~5:30 JST")
	assert_between(sett, 17.8, 18.6, "sunset ~18:05 JST")
	assert_gt(s.sun_direction(rise).x, 0.6, "sunrise azimuth: east (+X)")
	assert_lt(s.sun_direction(sett).x, -0.6, "sunset azimuth: west (-X)")
	assert_between(s.sun_direction(rise).z, -0.25, -0.02, "early April at 35 N (dec +6°): sunrise a bit north of east")
	s.free()


func test_time_for_elevation_roundtrip() -> void:
	var s := _sky(35.36, 138.73, 95)
	for e in [3.0, 15.0, 33.5, 50.0]:
		var pm := s.time_for_elevation(e, true)
		var am := s.time_for_elevation(e, false)
		assert_near(s.sun_elevation(pm), e, 0.05, "afternoon %.1f" % e)
		assert_near(s.sun_elevation(am), e, 0.05, "morning %.1f" % e)
		assert_gt(pm, am, "afternoon after morning")
	assert_eq(s.time_for_elevation(80.0), -1.0, "never that high in April at 35 N")
	s.free()


func test_full_moon_and_new_moon() -> void:
	# полнолуние 3 марта 2026 (полное лунное затмение) ~11:38 UT; новолуние 18 января 2026 ~19:52 UT
	assert_near(Celestial.moon_age(Celestial.julian(2026, 62, 11.6)), 0.5, 0.03, "full moon 3 Mar 2026")
	var nm := Celestial.moon_age(Celestial.julian(2026, 18, 19.9))
	assert_true(nm < 0.03 or nm > 0.97, "new moon 18 Jan 2026 (%.3f)" % nm)


func test_world_basis_and_polaris() -> void:
	var s := _sky(35.36, 138.73, 95)
	s.time_of_day = 22.0
	var b := s.star_basis()
	assert_near(b.x.length(), 1.0, 1e-5)
	assert_near(b.x.dot(b.y), 0.0, 1e-5, "orthonormal")
	assert_near(b.determinant(), 1.0, 1e-4, "rotation")
	# Полярная звезда (RA 37.95°, Dec +89.26°): на высоте широты, на севере (-Z)
	var pol := b * SkyCatalog.eq([37.95, 89.26])
	assert_near(rad_to_deg(asin(pol.y)), 35.36, 1.0, "Polaris elevation = latitude")
	assert_lt(pol.z, -0.7, "Polaris in the north")
	s.free()


func test_moon_direction_unit_and_moves() -> void:
	var s := _sky(35.36, 138.73, 95)
	var a := s.moon_direction(0.0)
	var b := s.moon_direction(6.0)
	assert_near(a.length(), 1.0, 1e-5)
	assert_gt(a.angle_to(b), deg_to_rad(60.0), "the moon crosses the sky with the stars (~15°/h)")
	s.free()
