class_name Celestial
## Небесная механика (как xrEngine/world/Celestial.h в X-Ray 1.7): юлианская дата, звёздное время, солнце и луна
## по рядам Astronomical Almanac низкой точности (солнце ~0.01°, луна ~0.3°, с топоцентрическим параллаксом),
## поворот «экватор J2000 -> мир» для звёзд, Млечного Пути и линий созвездий.
## Мир: +X восток, -Z север, +Y зенит. Экваториальные: x - к точке весны (RA 0), y - RA 6h, z - северный полюс.
## Время - поясное (морской пояс = округлённая долгота / 15°): UT = часы - пояс.
## WS0 (план погоды и облаков Terra): перенос из Mariner Simulator (scripts/fx/celestial.gd) без изменений API.


## Юлианская дата: год, день года (1 = 1 января), всемирное время в часах.
static func julian(year: int, doy: float, ut_hours: float) -> float:
	# JD на 0h UT 1 января (Мееус 7.1, григорианский календарь)
	var y := year - 1
	var a := floori(y / 100.0)
	var b := 2 - a + floori(a / 4.0)
	var jd0 := floorf(365.25 * (y + 4716)) + floorf(30.6001 * 14) + 1.0 + b - 1524.5
	return jd0 + (doy - 1.0) + ut_hours / 24.0


## Морской часовой пояс по долготе (часы, восток +).
static func zone_of(lon_deg: float) -> int:
	return clampi(roundi(lon_deg / 15.0), -12, 12)


## Местное звёздное время, радианы.
static func lst(jd: float, lon_deg: float) -> float:
	var d := jd - 2451545.0
	var gmst := fposmod(18.697374558 + 24.06570982441908 * d, 24.0)
	return deg_to_rad(gmst * 15.0 + lon_deg)


## Единичный вектор в экваториальных из RA/Dec (радианы).
static func eq_vec(ra: float, dec: float) -> Vector3:
	return Vector3(cos(dec) * cos(ra), cos(dec) * sin(ra), sin(dec))


## Поворот экваториальных в мир для широты и звёздного времени. Для звёзд (каталог J2000) - с прецессией
## к дате (jd > 0): долготы звёзд растут на ~50" в год вокруг полюса эклиптики (к 2026 - 0.36°).
static func eq_to_world(lat_deg: float, lst_rad: float, jd := 0.0) -> Basis:
	var cols: Array[Vector3] = []
	for e in [Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1)]:
		cols.append(_eq_dir_to_world(e, lat_deg, lst_rad))
	var b := Basis(cols[0], cols[1], cols[2])
	if jd > 0.0:
		var years := (jd - 2451545.0) / 365.25
		var eps := deg_to_rad(23.4393)
		b = b * Basis(Vector3(0.0, -sin(eps), cos(eps)), deg_to_rad(50.29 / 3600.0 * years))
	return b


static func _eq_dir_to_world(e: Vector3, lat_deg: float, lst_rad: float) -> Vector3:
	# в осях часового угла: x - к меридиану (H = 0), y - на восток, z - полюс
	var c := cos(lst_rad)
	var s := sin(lst_rad)
	var h := Vector3(c * e.x + s * e.y, -s * e.x + c * e.y, e.z)
	var phi := deg_to_rad(lat_deg)
	var up := cos(phi) * h.x + sin(phi) * h.z
	var north := -sin(phi) * h.x + cos(phi) * h.z
	return Vector3(h.y, up, -north)


## Солнце: экваториальный единичный вектор и эклиптическая долгота (рад).
static func sun_eq(jd: float) -> Array:
	var d := jd - 2451545.0
	var L := deg_to_rad(fposmod(280.460 + 0.9856474 * d, 360.0))
	var g := deg_to_rad(fposmod(357.528 + 0.9856003 * d, 360.0))
	var lam := L + deg_to_rad(1.915) * sin(g) + deg_to_rad(0.020) * sin(2.0 * g)
	var eps := deg_to_rad(23.439 - 0.0000004 * d)
	var v := Vector3(cos(lam), cos(eps) * sin(lam), sin(eps) * sin(lam))
	return [v, lam]


## Луна (Astronomical Almanac, низкая точность): геоцентрический экваториальный вектор, эклиптическая долгота
## (рад), горизонтальный параллакс (рад).
static func moon_eq(jd: float) -> Array:
	var t := (jd - 2451545.0) / 36525.0
	var lam := 218.32 + 481267.881 * t \
		+ 6.29 * _sd(135.0 + 477198.87 * t) - 1.27 * _sd(259.3 - 413335.36 * t) \
		+ 0.66 * _sd(235.7 + 890534.22 * t) + 0.21 * _sd(269.9 + 954397.74 * t) \
		- 0.19 * _sd(357.5 + 35999.05 * t) - 0.11 * _sd(186.5 + 966404.03 * t)
	var bet := 5.13 * _sd(93.3 + 483202.02 * t) + 0.28 * _sd(228.2 + 960400.89 * t) \
		- 0.28 * _sd(318.3 + 6003.15 * t) - 0.17 * _sd(217.6 - 407332.21 * t)
	var par := 0.9508 + 0.0518 * _cd(135.0 + 477198.87 * t) + 0.0095 * _cd(259.3 - 413335.36 * t) \
		+ 0.0078 * _cd(235.7 + 890534.22 * t) + 0.0028 * _cd(269.9 + 954397.74 * t)
	var l := deg_to_rad(fposmod(lam, 360.0))
	var b := deg_to_rad(bet)
	var x := cos(b) * cos(l)
	var y := 0.9175 * cos(b) * sin(l) - 0.3978 * sin(b)
	var z := 0.3978 * cos(b) * sin(l) + 0.9175 * sin(b)
	return [Vector3(x, y, z), l, deg_to_rad(par)]


## Луна с места наблюдателя (параллакс до ~1°): экваториальный единичный вектор.
static func moon_topo(jd: float, lat_deg: float, lst_rad: float) -> Vector3:
	var m: Array = moon_eq(jd)
	var r := 1.0 / sin(float(m[2]))                       # расстояние в радиусах Земли
	var phi := deg_to_rad(lat_deg)
	var obs := Vector3(cos(phi) * cos(lst_rad), cos(phi) * sin(lst_rad), sin(phi))
	return ((m[0] as Vector3) * r - obs).normalized()


## Возраст луны, доли синодического месяца (0 - новолуние, 0.5 - полнолуние): по разности эклиптических долгот.
static func moon_age(jd: float) -> float:
	var ls: float = sun_eq(jd)[1]
	var lm: float = moon_eq(jd)[1]
	return fposmod(lm - ls, TAU) / TAU


static func _sd(deg: float) -> float:
	return sin(deg_to_rad(deg))


static func _cd(deg: float) -> float:
	return cos(deg_to_rad(deg))
