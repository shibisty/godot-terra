extends RefCounted
## Метеоры (13.11): спорадические («падающая звезда» раз-два за ночь) и потоки по календарю — Персеиды (пик 12–13 авг.),
## Геминиды, Квадрантиды. Радиант потока — в экваториальных координатах (J2000) со смещением по дням, в мир — поворотом
## звёздного неба (TerraSky.star_basis): метеоры потока летят от радианта, ниже горизонта радиант не даёт метеоров,
## низкий — даёт мало (ZHR · sin высоты). Чистая логика без узлов: TerraSky создаёт, ведёт и отдаёт шейдеру неба.
## Без class_name: подключается через preload (кэш классов редактора на ПК).

const MAX := 4                      ## одновременно в шейдере
const SPORADIC_HR := 10.0           ## часовое число спорадических в тёмную ночь (на него делится ZHR потока)
const NIGHT_H := 8.0                ## тёмные часы ночи: «столько-то за ночь» -> в час

## Потоки: пик (день года), активность (дни года), ZHR пика, резкость спада до/после пика (в log10 на сутки — широкая
## и узкая составляющие), радиант на пике (RA, Dec, °) и его суточный дрейф, скорость (км/с — угловая скорость следа),
## зелень головы (быстрые — зеленоватые). Данные IMO (Working List of Visual Meteor Showers).
const SHOWERS := {
	"perseids": {"ru": "Персеиды", "peak": 224.5, "from": 198.0, "to": 236.0, "zhr": 100.0, "b": 0.05, "b_peak": 0.5,
		"ra": 48.0, "dec": 58.0, "dra": 1.35, "ddec": 0.12, "v": 59.0, "green": 0.6},
	"geminids": {"ru": "Геминиды", "peak": 348.0, "from": 338.0, "to": 351.0, "zhr": 150.0, "b": 0.09, "b_peak": 0.4,
		"ra": 112.0, "dec": 33.0, "dra": 1.0, "ddec": -0.15, "v": 35.0, "green": 0.1},
	"quadrantids": {"ru": "Квадрантиды", "peak": 3.6, "from": -3.0, "to": 12.0, "zhr": 110.0, "b": 0.25, "b_peak": 1.8,
		"ra": 230.0, "dec": 49.0, "dra": 0.8, "ddec": -0.2, "v": 41.0, "green": 0.3},
}


## Дней от пика потока (с переходом через новый год: Квадрантиды 3 янв. и 30 дек.).
static func days_from_peak(sh: Dictionary, doy: float) -> float:
	var d := doy - float(sh["peak"])
	if d > 182.0:
		d -= 365.0
	elif d < -182.0:
		d += 365.0
	return d


## ZHR потока в день года doy (дробный); вне активности — 0.
static func zhr(sh: Dictionary, doy: float) -> float:
	var d := days_from_peak(sh, doy)
	if d < float(sh["from"]) - float(sh["peak"]) or d > float(sh["to"]) - float(sh["peak"]):
		return 0.0
	var z: float = sh["zhr"]
	return z * (0.8 * pow(10.0, -float(sh["b"]) * absf(d)) + 0.2 * pow(10.0, -float(sh["b_peak"]) * absf(d)))


## Радиант (экваториальный единичный вектор) в день doy — с суточным дрейфом.
static func radiant_eq(sh: Dictionary, doy: float) -> Vector3:
	var d := days_from_peak(sh, doy)
	var ra := deg_to_rad(float(sh["ra"]) + float(sh["dra"]) * d)
	var dec := deg_to_rad(float(sh["dec"]) + float(sh["ddec"]) * d)
	return Vector3(cos(dec) * cos(ra), cos(dec) * sin(ra), sin(dec))


## Метеоров в час (игровой) сейчас: спорадические (per_night за тёмную ночь) + потоки (ZHR · sin высоты радианта,
## в той же доле, что спорадические от SPORADIC_HR). star_basis — поворот экваториальных в мир.
static func hourly(per_night: float, doy: float, star_basis: Basis, shower_gain := 1.0) -> Dictionary:
	var k := per_night / NIGHT_H
	var out := {"": k}
	for id in SHOWERS:
		var sh: Dictionary = SHOWERS[id]
		var z := zhr(sh, doy)
		if z <= 0.0:
			continue
		var r := (star_basis * radiant_eq(sh, doy)).normalized()
		if r.y <= 0.0:
			continue
		out[id] = z * r.y * k / SPORADIC_HR * shower_gain
	return out


## Новый метеор: спорадический (shower = "") или потока (летит от радианта rad_world). Направления — мир (+Y вверх).
## {a, b (начало и конец пути), dur (с), flux (поток головы: 10^(-0.4·0.6·m), как звёзды), train (с свечения следа),
## green, shower}. Пустой — не нашлось места (радиант под горизонтом).
static func spawn(rng: RandomNumberGenerator, shower := "", rad_world := Vector3.ZERO) -> Dictionary:
	var v := 30.0
	var green := 0.15
	var a := Vector3.ZERO
	var axis := Vector3.ZERO
	var length := 0.0
	if shower == "":
		var alt := deg_to_rad(rng.randf_range(20.0, 75.0))
		var az := rng.randf_range(0.0, TAU)
		a = Vector3(cos(alt) * sin(az), sin(alt), -cos(alt) * cos(az))
		var t := Vector3.UP.cross(a).normalized()
		var u := a.cross(t)
		var ang := rng.randf_range(0.0, TAU)
		var dir := t * cos(ang) + u * sin(ang)          # касательная — куда летит
		axis = a.cross(dir).normalized()
		length = deg_to_rad(rng.randf_range(6.0, 20.0))
	else:
		var sh: Dictionary = SHOWERS.get(shower, {})
		if sh.is_empty() or rad_world.y <= -0.05:
			return {}
		v = sh["v"]
		green = sh["green"]
		var r := rad_world.normalized()
		var p := r.cross(Vector3.UP if absf(r.y) < 0.95 else Vector3.RIGHT).normalized()
		for k in 24:
			var d := deg_to_rad(rng.randf_range(12.0, 75.0))
			var side := p.rotated(r, rng.randf_range(0.0, TAU))
			var q := (r * cos(d) + side * sin(d)).normalized()
			if q.y > sin(deg_to_rad(15.0)):
				a = q
				axis = r.cross(q).normalized()     # вращение от радианта
				length = deg_to_rad(rng.randf_range(5.0, 22.0)) * (0.4 + 0.6 * sin(d))
				break
		if a == Vector3.ZERO:
			return {}
	var b := a.rotated(axis, length)
	var deg_per_s := 0.55 * v                       # 59 км/с — ~32°/с, спорадические (30) — ~16°/с
	var dur := clampf(rad_to_deg(length) / deg_per_s, 0.2, 1.4)
	var m := lerpf(2.0, -2.5, pow(rng.randf(), 2.0))  # яркие — реже (тусклее 2^m в игре не видны — не берём)
	var flux := pow(10.0, -0.4 * 0.6 * m)
	var train := 0.0
	if m < 0.0:
		train = lerpf(0.6, 2.5, clampf(-m / 2.5, 0.0, 1.0)) * (1.2 if v > 50.0 else 0.6)
	return {"a": a, "b": b, "dur": dur, "flux": flux, "train": train, "green": green, "shower": shower, "t": 0.0}


## Шаг метеора на dt (с, реальное время): голова идёт по пути за dur, потом гаснет след. false — погас.
static func step(m: Dictionary, dt: float) -> bool:
	m["t"] = float(m["t"]) + dt
	return float(m["t"]) < float(m["dur"]) + float(m["train"])


## Униформы для шейдера неба: met_a (xyz начало, w — доля пути головы), met_b (xyz конец, w — яркость головы
## по кривой блеска), met_c (x — свечение следа 0..1, y — зелень), число.
static func pack(list: Array) -> Array:
	var pa := PackedVector4Array()
	var pb := PackedVector4Array()
	var pc := PackedVector4Array()
	pa.resize(MAX)
	pb.resize(MAX)
	pc.resize(MAX)
	var n := mini(list.size(), MAX)
	for i in n:
		var m: Dictionary = list[i]
		var t: float = m["t"]
		var dur: float = m["dur"]
		var p := clampf(t / dur, 0.0, 1.0)
		var light := pow(sin(PI * p), 0.6) if t < dur else 0.0       # разгорается и гаснет
		var tr := 0.0
		if float(m["train"]) > 0.0:
			tr = clampf(1.0 - maxf(t - dur * 0.5, 0.0) / float(m["train"]), 0.0, 1.0) * minf(p * 3.0, 1.0)
		var a: Vector3 = m["a"]
		var b: Vector3 = m["b"]
		pa[i] = Vector4(a.x, a.y, a.z, p)
		pb[i] = Vector4(b.x, b.y, b.z, float(m["flux"]) * light)
		pc[i] = Vector4(tr * minf(float(m["flux"]), 3.0), float(m["green"]), 0.0, 0.0)
	return [pa, pb, pc, n]
