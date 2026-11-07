@tool
class_name TerraWaterChannel
extends RefCounted
## WT4: река в русле - чистые функции (потокобезопасны, без узлов). Профиль дна вдоль оси (по течению), расход Q,
## ширина W, шероховатость Маннинга n -> уровень воды, глубина, средняя скорость, число Фруда, пена.
## - дно «заливается» в 1D: за порогом вода стоит до его гребня (идём от устья вверх: f[i] = max(дно[i], f[i+1]));
## - уклон - по залитому дну, сглаженный окном smooth_m, не меньше MIN_SLOPE (плёсы);
## - глубина - нормальная по Маннингу для прямоугольного русла: Q = (1/n)·A·R^(2/3)·√S, A = W·d, R = W·d/(W+2d);
## - на плёсе за порогом (залитое дно выше дна) - напор над гребнем ~1.5 критической глубины (водослив), не
##   глубина Маннинга при почти нулевом уклоне;
## - уровень = залитое дно + глубина, сглаженный окном ~ширины русла (перелив через порог - крутой скат, а не
##   ступень); вниз по течению не растёт (монотонность), не ниже дна + MIN_DEPTH;
## - скорость = Q / (W · (уровень - дно)); Фруд Fr = V/√(g d); пена - на перекатах (Fr > ~0.7) и крутых уклонах.
## Поперёк: скорость у стрежня выше, к берегам - к нулю (across_speed); среднее по ширине - V.

const G := 9.81
const MIN_SLOPE := 1e-4
const MIN_DEPTH := 0.03


## Нормальная глубина по Маннингу, м (бисекция; d в [1 мм, 200 м]).
static func manning_depth(q: float, w: float, s: float, n := 0.035) -> float:
	if q <= 0.0 or w <= 0.0:
		return 0.0
	s = maxf(s, MIN_SLOPE)
	var lo := 0.001
	var hi := 200.0
	for it in 60:
		var d := 0.5 * (lo + hi)
		if manning_q(d, w, s, n) > q:
			hi = d
		else:
			lo = d
	return 0.5 * (lo + hi)


## Расход при глубине d (Маннинг, прямоугольное русло), м³/с.
static func manning_q(d: float, w: float, s: float, n := 0.035) -> float:
	var a := w * d
	var r := a / (w + 2.0 * d)
	return a * pow(r, 2.0 / 3.0) * sqrt(maxf(s, 0.0)) / maxf(n, 1e-4)


## Профиль реки по дну bed (отсчёты через ds м по течению): {fill, slope, depth (нормальная), level, speed, froude,
## foam} - PackedFloat32Array той же длины.
static func profile(bed: PackedFloat32Array, ds: float, q: float, w: float, n := 0.035,
		smooth_m := 20.0) -> Dictionary:
	var cnt := bed.size()
	var f := bed.duplicate()
	for i in range(cnt - 2, -1, -1):
		f[i] = maxf(f[i], f[i + 1])
	var r := maxi(1, roundi(smooth_m * 0.5 / maxf(ds, 1e-3)))
	var slope := PackedFloat32Array()
	var depth := PackedFloat32Array()
	var level := PackedFloat32Array()
	slope.resize(cnt)
	depth.resize(cnt)
	level.resize(cnt)
	for i in cnt:
		var a := maxi(0, i - r)
		var b := mini(cnt - 1, i + r)
		var s := (f[a] - f[b]) / maxf(float(b - a) * ds, 1e-3) if b > a else MIN_SLOPE
		slope[i] = maxf(s, MIN_SLOPE)
		depth[i] = maxf(manning_depth(q, w, slope[i], n), MIN_DEPTH)
		if f[i] > bed[i] + 1e-3:
			depth[i] = minf(depth[i], maxf(1.5 * critical_depth(q, w), MIN_DEPTH))
		level[i] = f[i] + depth[i]
	level = _monotone(level, bed)
	# сглаживание: перелив через порог - скат на ~ширину русла
	var rs := maxi(1, roundi(w / maxf(ds, 1e-3)))
	var sm := level.duplicate()
	for i in cnt:
		var acc := 0.0
		var k := 0
		for jj in range(maxi(0, i - rs), mini(cnt, i + rs + 1)):
			acc += level[jj]
			k += 1
		sm[i] = acc / k
	level = _monotone(sm, bed)
	var speed := PackedFloat32Array()
	var froude := PackedFloat32Array()
	var foam := PackedFloat32Array()
	speed.resize(cnt)
	froude.resize(cnt)
	foam.resize(cnt)
	for i in cnt:
		var d := maxf(level[i] - bed[i], MIN_DEPTH)
		var v := q / maxf(w * d, 1e-4)
		speed[i] = v
		froude[i] = v / sqrt(G * d)
		foam[i] = foam_k(froude[i], slope[i])
	return {"fill": f, "slope": slope, "depth": depth, "level": level, "speed": speed, "froude": froude, "foam": foam}


## Критическая глубина прямоугольного русла, м: (q²/g)^(1/3), q = Q/W.
static func critical_depth(q: float, w: float) -> float:
	var qq := q / maxf(w, 1e-3)
	return pow(qq * qq / G, 1.0 / 3.0)


## Уровень: вниз по течению не растёт, не ниже дна + MIN_DEPTH (массивы Packed - по значению: возврат).
static func _monotone(level: PackedFloat32Array, bed: PackedFloat32Array) -> PackedFloat32Array:
	for i in range(level.size() - 1, -1, -1):
		level[i] = maxf(level[i], bed[i] + MIN_DEPTH)
		if i < level.size() - 1:
			level[i] = maxf(level[i], level[i + 1])
	return level


## Пена 0..1 по числу Фруда и уклону: спокойное течение - нет, перекат (Fr ~1) и порог (уклон > 3 %) - белая вода.
static func foam_k(fr: float, slope: float) -> float:
	return clampf(maxf(smoothstep(0.55, 1.2, fr), smoothstep(0.015, 0.07, slope)), 0.0, 1.0)


## Скорость поперёк русла: x = смещение от оси / полуширина (-1..1), v - средняя; у стрежня 1.25 V, у берега 0.
static func across_speed(x: float, v: float) -> float:
	var a := clampf(absf(x), 0.0, 1.0)
	return v * 1.25 * (1.0 - a * a * a * a)
