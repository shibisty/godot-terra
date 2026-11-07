@tool
class_name SprayModel
extends RefCounted
## W25: брызги вместо «клубов дыма» - формулы частиц воды в воздухе (копия того, что делают
## shaders/particles/update.glsl и shaders/water_particles.gdshader; тесты проверяют здесь).
## Виды частиц (va.w = вид * 1000 + размер):
##   0 - капли: частица - горсть капель (размер - ширина горсти), диаметр капли по зерну слота 0.5-4 мм,
##       сопротивление линейное, установившаяся скорость падения по диаметру (1 мм - 4 м/с, 4 мм - 9 м/с);
##       рисуется LANES тонкими штрихами вдоль скорости длиной скорость x выдержка кадра (SHUTTER) - как на снимке;
##   1 - водяная пыль от разрыва капель у корпуса (её несёт ветер на надстройку и стёкла, живёт 9 с), 2 - короткая
##       пыль (всплески, гребень волны-убийцы, 2.5 с): облачко расплывается (диффузия турбулентности растёт с
##       ветром), его оптическая толщина падает как 1/площадь - быстро редеет, а не висит; вытянуто по ходу
##       (ветру); свет - рассеяние вперёд (на просвет светится, по солнцу почти прозрачно);
##   3 - срыв с гребней (spindrift, 8+ баллов): мелкие капли у самой воды, сносит ветром горизонтальными полосами,
##       1.4 с.

const SHUTTER := 0.02            ## с: выдержка кадра - длина штриха = скорость x выдержка
const LANES := 4                 ## штрихов в горсти капель
const MIST_TAU0 := 0.25          ## оптическая толщина облачка пыли при выпуске (одна частица - часть облака)
const MIST_MAX := 6.0            ## м: облачко не больше
const G := 9.81


## Сколько живёт частица вида kind (с).
static func life(kind: int) -> float:
	match kind:
		3:
			return 1.4
		2:
			return 2.5
		1:
			return 9.0
	return 5.0


## Диаметр капли (мм) по зерну слота 0..1: мелких больше.
static func drop_diam(seed: float) -> float:
	return 0.5 + 3.5 * seed * seed


## Установившаяся скорость падения капли (м/с) по диаметру (мм): Gunn & Kinzer, приближение.
static func terminal_speed(d_mm: float) -> float:
	return minf(4.0 * pow(maxf(d_mm, 0.05), 0.6), 9.2)


## Коэффициент сопротивления (1/с; dv/dt = k (ветер - v) - g gk): капли - g / v_t, пыль и срыв почти с воздухом.
static func drag(kind: int, d_mm: float) -> float:
	if kind == 0:
		return G / terminal_speed(d_mm)
	if kind == 3:
		return 6.5
	return 6.0


## Доля тяжести (пыль - мелкие капли, падают медленно; при k = 6 - ~0.25 м/с).
static func gravity_k(kind: int) -> float:
	return 0.15 if kind == 1 or kind == 2 else 1.0


## Коэффициент диффузии облачка пыли (м²/с) по скорости ветра (м/с).
static func mist_diffusion(wind: float) -> float:
	return 0.08 + 0.004 * wind * wind


## Размер облачка (м) через age с от выпуска размером s0.
static func mist_size(s0: float, age: float, wind: float) -> float:
	return minf(sqrt(s0 * s0 + 2.0 * mist_diffusion(wind) * maxf(age, 0.0)), MIST_MAX)


## Оптическая толщина облачка: та же вода на большей площади.
static func mist_tau(s0: float, age: float, wind: float) -> float:
	var s := mist_size(s0, age, wind)
	return MIST_TAU0 * (s0 * s0) / (s * s)


## Непрозрачность облачка пыли (без краёв и угасания у камеры): 1 - exp(-tau), к концу жизни - к 0.
static func mist_alpha(kind: int, s0: float, age: float, wind: float) -> float:
	var l := life(kind)
	var fade := 1.0 - smoothstep(0.75 * l, l, age)
	var born := smoothstep(0.0, 0.15, age)
	return (1.0 - exp(-mist_tau(s0, age, wind))) * fade * born


## Штрих горсти капель: (длина м, полуширина горсти м) по скорости, размеру горсти и метрам на пиксель.
static func drop_streak(speed: float, size: float, px: float) -> Vector2:
	var len := maxf(speed * SHUTTER + size * 0.15, px * 1.5)
	return Vector2(len, maxf(size * 0.25, px * 0.75))


## Полоса срыва с гребня: (длина, полуширина) - вытянута по ветру, тонкая.
static func spindrift_streak(speed: float, size: float, px: float) -> Vector2:
	return Vector2(maxf(speed * 0.12 + size, px * 2.0), maxf(size * 0.12, px * 0.75))


## W25.5: масса воды в горсти капель размером size (м) - слой капель толщиной ~1/40 размера в пятне горсти, кг.
static func parcel_mass(size: float) -> float:
	return 1000.0 * PI * size * size * 0.25 * size * 0.025


## W25.5: капли, упавшие в воду за кадр (по 4 числа: x, z, размер горсти, скорость; записано drops.size()/4 из
## total) -> не больше max_rings колец: горсти собираются по клеткам cell (м), энергия удара 1/2 m v^2 (с поправкой
## на незаписанные, total / записано), центр - средний по энергии, радиус - по разбросу (не меньше 0.3 м).
## Возврат: [Vector4(x, z, радиус, энергия Дж)] по убыванию энергии.
static func drop_rings(drops: PackedFloat32Array, total: int, cell := 3.0, max_rings := 8) -> Array:
	var n := drops.size() / 4
	if n == 0:
		return []
	var scale := maxf(float(total) / n, 1.0)
	var acc := {}
	for i in n:
		var x := drops[i * 4]
		var z := drops[i * 4 + 1]
		var e := 0.5 * parcel_mass(drops[i * 4 + 2]) * drops[i * 4 + 3] * drops[i * 4 + 3] * scale
		var key := Vector2i(floori(x / cell), floori(z / cell))
		var a: Array = acc.get(key, [0.0, 0.0, 0.0, 0.0, 0.0])
		a[0] += e
		a[1] += x * e
		a[2] += z * e
		a[3] += (x * x + z * z) * e
		acc[key] = a
	var out := []
	for k in acc:
		var a: Array = acc[k]
		var e: float = a[0]
		if e <= 0.0:
			continue
		var cx: float = a[1] / e
		var cz: float = a[2] / e
		var var2 := maxf(a[3] / e - cx * cx - cz * cz, 0.0)
		out.append(Vector4(cx, cz, maxf(sqrt(var2) * 1.5, 0.3), e))
	out.sort_custom(func(p: Vector4, q: Vector4) -> bool: return p.w > q.w)
	return out.slice(0, max_rings)
