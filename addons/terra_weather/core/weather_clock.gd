class_name WeatherClock
## WS3 (план погоды и облаков Terra): часы погоды. Время погоды - одно число: абсолютные часы поясного времени от
## 2000-01-01 00:00 (пояс = округлённая долгота / 15°, как время судна Mariner и TerraSky). Год, день года и время
## суток - из него и обратно (григорианский календарь). Высота солнца - простая формула (склонение Купера, уравнение
## времени): погоде хватает (прогрев, суточный ход), и «Погода» не зависит от аддона «Облака».

const EPOCH_YEAR := 2000


static func leap(y: int) -> bool:
	return (y % 4 == 0 and y % 100 != 0) or y % 400 == 0


static func year_days(y: int) -> int:
	return 366 if leap(y) else 365


## Дней от 2000-01-01 до 1 января года y.
static func days_before(y: int) -> int:
	return _days_from_1(y) - _days_from_1(EPOCH_YEAR)


static func _days_from_1(y: int) -> int:
	var p := y - 1
	return p * 365 + floori(p / 4.0) - floori(p / 100.0) + floori(p / 400.0)


## Абсолютные часы по году, дню года (1 - 1 января) и времени суток (часы, могут выходить за 0..24).
static func hours_from_date(y: int, doy: int, tod: float) -> float:
	return float(days_before(y) + doy - 1) * 24.0 + tod


## Год, день года и время суток по абсолютным часам: [год, день года, часы 0..24).
static func date_from_hours(t: float) -> Array:
	var days := floori(t / 24.0)
	var tod := t - days * 24.0
	var y := EPOCH_YEAR + floori(days / 365.2425)
	while days_before(y) > days:
		y -= 1
	while days_before(y + 1) <= days:
		y += 1
	return [y, days - days_before(y) + 1, tod]


## Время суток (часы 0..24) по абсолютным часам.
static func time_of_day(t: float) -> float:
	return fposmod(t, 24.0)


## День года по абсолютным часам.
static func day_of_year(t: float) -> int:
	return int(date_from_hours(t)[1])


## Пояс по долготе (как Celestial.zone_of).
static func zone_of(lon_deg: float) -> int:
	return clampi(roundi(lon_deg / 15.0), -12, 12)


## Склонение солнца, рад (день года с долей).
static func declination(doy_f: float) -> float:
	return deg_to_rad(23.44) * sin(TAU * (284.0 + doy_f) / 365.0)


## Солнечное время (часы) для поясного времени tod в день doy на долготе lon.
static func solar_time(tod: float, doy: int, lon_deg: float) -> float:
	var b := TAU * (doy - 81) / 364.0
	var eot := 9.87 * sin(2.0 * b) - 7.53 * cos(b) - 1.5 * sin(b)          # уравнение времени, мин
	return tod + (lon_deg - 15.0 * zone_of(lon_deg)) / 15.0 + eot / 60.0


## Высота солнца, ° - по абсолютным часам t, широте и долготе.
static func sun_elevation(t: float, lat_deg: float, lon_deg: float) -> float:
	var d := date_from_hours(t)
	var doy: int = d[1]
	var tod: float = d[2]
	var dec := declination(doy + tod / 24.0)
	var h := deg_to_rad(15.0 * (solar_time(tod, doy, lon_deg) - 12.0))
	var lat := deg_to_rad(lat_deg)
	return rad_to_deg(asin(clampf(sin(lat) * sin(dec) + cos(lat) * cos(dec) * cos(h), -1.0, 1.0)))


## Восход и заход (солнечное время, часы) в день doy на широте lat: [восход, заход]; полярный день - [0, 24],
## ночь - [12, 12].
static func day_span(doy: int, lat_deg: float) -> Vector2:
	var x := -tan(deg_to_rad(lat_deg)) * tan(declination(doy + 0.5))
	if x <= -1.0:
		return Vector2(0.0, 24.0)
	if x >= 1.0:
		return Vector2(12.0, 12.0)
	var half := rad_to_deg(acos(x)) / 15.0
	return Vector2(12.0 - half, 12.0 + half)


## Ближайшее время суток hour (поясное) не раньше t + min_lead: абсолютные часы.
static func next_hour(t: float, hour: float, min_lead := 0.0) -> float:
	var day0 := floorf(t / 24.0) * 24.0
	var c := day0 + hour
	while c < t + min_lead:
		c += 24.0
	return c


## Часы:минуты для подписи.
static func hhmm(t: float) -> String:
	var m := roundi(fposmod(t, 24.0) * 60.0) % 1440
	return "%02d:%02d" % [m / 60, m % 60]


## Сдвиг в часах для подписи: «+6 ч», «−12 ч», «сейчас».
static func offset_text(h: float) -> String:
	if absf(h) < 0.05:
		return "сейчас"
	var v := absf(h)
	var s := ("%d" % roundi(v)) if absf(v - roundf(v)) < 0.05 else ("%.1f" % v)
	return ("+" if h > 0.0 else "−") + s + " ч"
