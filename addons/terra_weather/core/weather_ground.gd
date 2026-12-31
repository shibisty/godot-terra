class_name WeatherGround
extends RefCounted
## Что погода сделала с землёй: мокро, лужи, сухо, лёд, снег - интеграл погоды (WeatherModel) по прошедшим часам.
## Считается сразу для высотных поясов (BANDS штук через BAND_M метров): воздух с высотой холоднее, поэтому снег
## ложится сверху и сходит снизу вверх. Земля между поясами - по соседним.
##
## Для «погоды по сезону» год считается от конца лета (снега внизу нет) грубым шагом COARSE_H, последние 4-8 суток -
## шагом FINE_H от грубого состояния. Для сценария - шагом DT от anchor; начало - погода по сезону (model.history)
## или сухая земля. Всё на сетке абсолютного времени: значение не зависит от порядка вопросов.
##
## Источники: мокрость, лужи и таяние снега по градусо-часам - старая Terra (ветка old, WeatherModel). Лёд - закон
## Стефана h = a·√(сумма градусо-суток мороза), a = 2.7 см (USACE, Ice Engineering, EM 1110-2-1612: 2.4-2.7 для озёр без
## ветра и снега). Сухость - верхние 10 см почвы по FAO-56 (гл. 7: TEW, REW, Kr), испарение - Харгривс (FAO-56, ур. 52).

const BANDS := 6
const BAND_M := 600.0
const LAPSE := 0.0065                 ## °C на м
const DT := 0.25                      ## ч: сценарий
const FINE_H := 0.5
const COARSE_H := 3.0
const BLOCK_H := 96.0
const N := 7                          ## чисел на пояс: мокро, снег (мм воды), лёд (мм), высохло (мм), лужи ×3

## Впитывание осадков (мм/ч) и уход лужи в грунт (доля в час) по классу грунта: плотный, средний, пористый.
const PERM_INFIL := [0.3, 1.0, 5.0]
const PERM_SEEP := [0.003, 0.012, 0.06]
## Верхний слой суглинка, мм: всего может испариться и сколько уходит легко (FAO-56, табл. 19).
const TEW := 22.0
const REW := 9.0
const ICE_A := 27.0                   ## мм на √(°C·сут)
const ICE_FULL := 20.0                ## мм: земля и лужи считаются замёрзшими (ДОПУЩЕНИЕ)

var model: WeatherModel
var steps := 0                        ## шагов посчитано всего (для замеров)
var _hist: WeatherModel = null
var _tracks := {}                     ## ключ -> {t0, dt, s: PackedFloat64Array}


func _init(m: WeatherModel) -> void:
	model = m


## Состояние на момент t: ключи wetness, puddle, dry, ice, snow, swe - на высоте model.altitude; ground - пояса.
func at(t: float) -> Dictionary:
	var b := bands(t)
	var was := bands(t - 0.5)
	var s := PackedVector4Array()
	var p := PackedVector4Array()
	for i in BANDS:
		s.append(_show(b, i))
		p.append(_pools(b, i))
	var f := clampf(model.altitude / BAND_M, 0.0, BANDS - 1.0)
	var i0 := mini(int(f), BANDS - 2)
	f -= i0
	var v := s[i0].lerp(s[i0 + 1], f)
	var q := p[i0].lerp(p[i0 + 1], f)
	# куда идёт: +1 - прибывает, −1 - убывает (первыми меняются разные места)
	var d := v - _show(was, i0).lerp(_show(was, i0 + 1), f)
	var trend := Vector4(_dir(d.x), _dir(d.y), _dir(d.z), _dir(d.w))
	return {"wetness": v.x, "dry": v.y, "ice": v.z, "snow": v.w, "puddle": q.y,
		"swe": lerpf(b[i0 * N + 1], b[(i0 + 1) * N + 1], f),
		"ground": {"step": BAND_M, "s": s, "p": p, "trend": trend}}


static func _dir(d: float) -> float:
	return clampf(d * 200.0, -1.0, 1.0)


## (мокро, сухо, лёд, снег) пояса i, закреплённое вручную - как закреплено.
func _show(b: PackedFloat64Array, i: int) -> Vector4:
	var o := i * N
	var ov := model.overrides
	var frozen := clampf(b[o + 2] / ICE_FULL, 0.0, 1.0)
	# иней и лёд видны там, где есть влага; замёрзшая вода землю уже не мочит (ДОПУЩЕНИЕ: доли)
	var damp := maxf(b[o], b[o + 5])
	var ice := frozen * lerpf(0.4, 1.0, clampf(damp * 1.5, 0.0, 1.0))
	return Vector4(float(ov.get("wetness", b[o] * (1.0 - 0.7 * frozen))),
		float(ov.get("dry", clampf((b[o + 3] - REW) / (TEW - REW), 0.0, 1.0) * (1.0 - frozen))),
		float(ov.get("ice", ice)), float(ov.get("snow", snow_cover(b[o + 1]))))


## Лужи пояса i на плотном, среднем и пористом грунте.
func _pools(b: PackedFloat64Array, i: int) -> Vector4:
	var o := i * N
	if model.overrides.has("puddle"):
		var v := float(model.overrides["puddle"])
		return Vector4(v, v, v, 0.0)
	return Vector4(b[o + 4], b[o + 5], b[o + 6], 0.0)


## Покрытие снегом (0..1) по запасу воды в снеге (мм).
static func snow_cover(swe: float) -> float:
	return clampf(1.0 - exp(-maxf(swe, 0.0) / 5.0), 0.0, 1.0)


# ---------------- интеграл ----------------

## Числа всех поясов в момент t.
func bands(t: float) -> PackedFloat64Array:
	if model.climate:
		var block := floorf(t / BLOCK_H) * BLOCK_H - BLOCK_H
		return _track("f%d" % roundi(block), block, FINE_H, t, _coarse)
	return _track("s", model.anchor, DT, t, _start)


## Начало сценария: погода по сезону в тот же момент или сухая земля.
func _start(t: float) -> PackedFloat64Array:
	if not model.history:
		return _zero()
	if _hist == null:
		_hist = WeatherModel.new()
		_hist.climate = true
		for k: String in ["seed", "latitude", "longitude", "altitude", "humidity"]:
			_hist.set(k, model.get(k))
	return _hist_bands(t)


func _hist_bands(t: float) -> PackedFloat64Array:
	if _hist.ground == null:
		_hist.ground = WeatherGround.new(_hist)
	return _hist.ground.bands(t)


## Погода по сезону: грубый счёт от конца лета. Начинается на 10 суток раньше: к началу года земля уже «помнит» дожди.
func _coarse(t: float) -> PackedFloat64Array:
	var turn := 213 if model.latitude >= 0.0 else 32        # 1 августа, 1 февраля
	var y: int = WeatherClock.date_from_hours(t)[0]
	var start := WeatherClock.hours_from_date(y, turn, 0.0)
	if start > t:
		start = WeatherClock.hours_from_date(y - 1, turn, 0.0)
	start -= 240.0
	return _track("c%d" % roundi(start), start, COARSE_H, t, _late_summer)


## Конец лета: внизу снега нет; где и тёплый месяц холодный - вечный снег.
func _late_summer(t: float) -> PackedFloat64Array:
	var z := _zero()
	var warm := 0.0
	for k in 4:
		warm += float(model._eval(t + k * 6.0, -1.0, true)["temp"]) * 0.25
	warm += LAPSE * model.altitude
	for i in BANDS:
		z[i * N + 1] = 400.0 * (1.0 - smoothstep(-1.0, 3.0, warm - LAPSE * BAND_M * i))
	return z


static func _zero() -> PackedFloat64Array:
	var z := PackedFloat64Array()
	z.resize(BANDS * N)
	return z


## Ряд key от t0 шагом dt; его начало даёт first(t0). Между шагами - линейно.
func _track(key: String, t0: float, dt: float, t: float, first: Callable) -> PackedFloat64Array:
	if not _tracks.has(key):
		if _tracks.size() > 6:
			_tracks.clear()
		_tracks[key] = [first.call(t0)]
	var rows: Array = _tracks[key]
	var k := maxf((t - t0) / dt, 0.0)
	if k > 200000.0:
		return _zero()
	var k1 := ceili(k)
	while rows.size() <= k1:
		rows.append(_step(rows[rows.size() - 1], t0 + (rows.size() - 0.5) * dt, dt))
	var a: PackedFloat64Array = rows[floori(k)]
	var f := k - floorf(k)
	if f <= 0.0:
		return a
	var b: PackedFloat64Array = rows[k1]
	var out := PackedFloat64Array()
	out.resize(a.size())
	for i in a.size():
		out[i] = lerpf(a[i], b[i], f)
	return out


## Один шаг dt часов; погода - в середине шага tm.
func _step(prev: PackedFloat64Array, tm: float, dt: float) -> PackedFloat64Array:
	steps += 1
	var w := model._eval(tm, -1.0, true)
	var out := prev.duplicate()
	var p: float = w["precip"]
	var kind: String = w["precip_kind"]
	var wind: float = w["wind"]
	var rh: float = w["rh"]
	var fog: float = w["fog"]
	var dep: float = w["dep"]
	var sin_e := maxf(sin(deg_to_rad(float(w["sun_elev"]))), 0.0)
	var sun := clampf(float(w["sun_elev"]) / 60.0, 0.0, 1.0) * (1.0 - float(w["cover"]))
	var t_sea := float(w["temp"]) + LAPSE * model.altitude
	var pinned_kind := model.overrides.has("precip_kind")
	# внеатмосферная радиация 0.082 МДж/м²/мин (FAO-56, ур. 21), в мм испарения - ×0.408
	var ra := 0.082 * 60.0 * sin_e * 0.408
	var k_et := 0.0023 * sqrt(maxf(float(w["td"]), 0.0)) * ra
	for i in BANDS:
		var o := i * N
		var temp := t_sea - LAPSE * BAND_M * i
		var sf := 1.0 - smoothstep(0.0, 2.0, temp - dep / 3.0)
		if pinned_kind:
			sf = 1.0 if kind == "snow" else 0.0
		var rain := p * (1.0 - sf)
		var wet := prev[o]
		var swe := prev[o + 1]
		# снег: копится, тает (градусо-часы, солнце в оттепель, дождь по снегу)
		swe += p * sf * dt
		var melt := 0.0
		if swe > 0.0:
			melt = maxf(temp, 0.0) * 0.18 + (sun * 0.25 if temp > -2.0 else 0.0) + rain * 0.08
			melt = minf(melt, swe / dt)
			swe -= melt * dt
		# лёд: растёт по Стефану (под снегом - медленнее), тает по градусо-часам, солнцу и дождю
		var ice := prev[o + 2]
		if temp < 0.0:
			ice = minf(sqrt(ice * ice + ICE_A * ICE_A * -temp * dt / 24.0 / (1.0 + swe * 0.1)), 400.0)
		else:
			ice = maxf(ice - (temp * 0.3 + sun * 1.0 + rain * 0.1) * dt, 0.0)
			ice = minf(ice, ICE_FULL * 1.5 + ice * 0.9)
		var frozen := clampf(ice / ICE_FULL, 0.0, 1.0)
		# мокрость: дождь и талая вода мочат, туман - роса; сушат солнце, ветер и тепло
		var wet_in := rain + melt * 0.5
		wet += (1.0 - wet) * (1.0 - exp(-wet_in * 0.6 * dt))
		if wet_in < 0.05:
			wet *= exp(-(0.02 + 0.18 * sun + 0.012 * wind + 0.006 * maxf(temp, 0.0)) * (1.0 - 0.8 * frozen) * dt)
		wet = maxf(wet, fog * 0.3)
		# сухость: сколько воды ушло из верхнего слоя; лёгкая часть уходит вся, дальше - всё медленнее (Kr)
		var de := maxf(prev[o + 3] - (rain + melt) * dt, 0.0)
		if swe < 0.5 and frozen < 0.5:
			var kr := clampf((TEW - de) / (TEW - REW), 0.0, 1.0)
			de = minf(de + kr * k_et * maxf(temp + 17.8, 0.0) * dt, TEW)
		out[o] = clampf(wet, 0.0, 1.0)
		out[o + 1] = swe
		out[o + 2] = ice
		out[o + 3] = de
		var vpd := clampf((1.0 - rh) * WeatherModel.esat(temp) / 23.4, 0.0, 2.0)
		var evap := (0.012 * vpd + 0.03 * sun * (0.4 + 0.6 * vpd) + 0.0025 * wind * vpd) * (0.05 if temp < -1.0 else 1.0)
		for c in 3:
			out[o + 4 + c] = puddle_step(prev[o + 4 + c], c, rain + melt * 0.5, evap, wet, temp < -1.0, dt)
	return out


## Лужи на грунте класса c: приток - осадки и талая вода сверх впитывания (мёрзлый и мокрый впитывает хуже), не больше
## ёмкости низин; уходят в грунт и испаряются.
static func puddle_step(pud: float, c: int, water: float, evap: float, wet: float, frozen: bool, dt: float) -> float:
	var infil: float = PERM_INFIL[c] * (1.0 - 0.5 * wet) * (0.15 if frozen else 1.0)
	pud += (1.0 - pud) * (1.0 - exp(-maxf(water - infil, 0.0) * 0.35 * dt))
	var seep: float = PERM_SEEP[c] * (1.0 - 0.6 * wet) * (0.1 if frozen else 1.0)
	return clampf(pud * exp(-(seep + evap) * dt), 0.0, 1.0)
