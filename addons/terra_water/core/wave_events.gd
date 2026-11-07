@tool
class_name WaveEvents
extends RefCounted
## W21 этап 2: дальние события аналитически - формулы на CPU, один в один с shaders/wave_events.gdshaderinc
## (шейдер моря, карта пены, RT-отражения) и с C++ (native/src/ocean_model.h: физика).
##
## (1) Кольцевая дисперсная волна от точки (задача Коши-Пуассона, Lamb §255): начальное возвышение - гауссов
##     горб/воронка η0(r) = A·exp(-r²/R²), вода в покое. Ханкель: η(r,t) = ∫ F(k) k J0(kr) cos(ω(k) t) dk,
##     F(k) = A R²/2 · exp(-k²R²/4), ω² = g k tanh(k h) (конечная глубина). Метод стационарной фазы (kr >> 1):
##       η ≈ F(k_s) · sqrt(k_s / (r ψ'')) · cos(k_s r - ω(k_s) t),  c_g(k_s) = r / t,  ψ'' = -t·dc_g/dk
##     (на глубокой воде k_s = g t² / 4r² и η ∝ g t² / r³ - формула Лэмба). Энергия ∫η² r dr сохраняется точно
##     (dr = ψ'' dk), волны «расползаются»: длинные впереди, короткие сзади, амплитуда в пакете ~ 1/t. На
##     мелководье c_g ≤ sqrt(g h) - фронт не быстрее; у фронта мягкий спад (без особенности Эйри).
## (2) Длинная волна (крючок цунами, WM8 - настоящее): пакет exp(-s²/2σ²)·cos(k s) с фазовой скоростью
##     c = ω/k (sqrt(g h) в пределе длинной волны), s = (p - p0)·d - c (t - t0).

const G := 9.81
const RING_SHARE := 0.05          ## доля энергии взрыва/обрушения в начальном возвышении (потенциальная энергия)
const RING_MIN_ENERGY := 1.0e7    ## Дж: всплеск вне ближней сетки с энергией не меньше - кольцо аналитически
const MAX_RINGS := 4              ## событий одновременно (униформы шейдеров)
const RING_LIFE := 900.0          ## с: дольше - событие снимается
const RING_A_MIN := 0.003         ## м: пик пакета ниже - событие снимается
const DEPTH_DEEP := 1.0e4         ## глубже - «бесконечная» глубина в формулах

# ---------------- дисперсия ----------------

static func omega(k: float, h: float) -> float:
	return sqrt(G * k * tanh(minf(k * h, 20.0)))


## Групповая скорость c_g = dω/dk (конечная глубина).
static func group_speed(k: float, h: float) -> float:
	var kk := maxf(k, 1e-9)
	var kh := kk * h
	var w := omega(kk, h)
	if kh > 15.0:
		return 0.5 * w / kk
	return 0.5 * w / kk * (1.0 + 2.0 * kh / sinh(2.0 * kh))


## dc_g/dk (численно, относительный шаг 1e-3; < 0 у гравитационных волн).
static func group_slope(k: float, h: float) -> float:
	var e := 1e-3
	return (group_speed(k * (1.0 + e), h) - group_speed(k * (1.0 - e), h)) / (2.0 * e * k)


## Волновое число стационарной фазы: c_g(k) = v. Глубоко (k h > 6) - k = g / 4v²; иначе Ньютон по ln k от него
## (c_g убывает по k монотонно у гравитационных волн - сходится). -1 - решения нет (v ≥ sqrt(g h): впереди фронта).
static func stationary_k(v: float, h: float) -> float:
	var vv := maxf(v, 1e-4)
	if h < DEPTH_DEEP and vv >= sqrt(G * h) * 0.9995:
		return -1.0
	var k0 := G / (4.0 * vv * vv)
	if k0 * h > 6.0:
		return k0                     # глубокая вода для этих волн (tanh(6) = 0.99999): k = g / 4v² точно
	var u := log(k0)
	for it in 8:
		var k := exp(u)
		var f := group_speed(k, h) - vv
		var d := k * group_slope(k, h)
		if absf(d) < 1e-9:
			break
		u -= clampf(f / d, -1.5, 1.5)
	return exp(u)


# ---------------- кольцо (Коши-Пуассон) ----------------

## Радиус начального горба/воронки, м, по энергии (кратер ~ E^1/4: 60 МДж - ~7 м, 1 ТДж - ~80 м).
static func ring_radius(energy: float) -> float:
	return clampf(0.08 * pow(maxf(energy, 1.0), 0.25), 1.0, 300.0)


## Амплитуда начального возвышения, м: потенциальная энергия гауссова горба ρ g π A² R² / 4 = RING_SHARE · E.
static func ring_amplitude(energy: float, radius: float, rho := 1025.0) -> float:
	var r := maxf(radius, 0.5)
	var a := sqrt(maxf(4.0 * RING_SHARE * energy, 0.0) / (rho * G * PI * r * r))
	return minf(a, minf(0.5 * r, 30.0))


## Огибающая и фаза кольца: (амплитуда пакета м, k_s, ω(k_s)); амплитуда 0 - волны нет (впереди фронта, у
## центра короткие волны погашены спектром горба).
static func cp_wave(r: float, tau: float, a: float, rad: float, h: float) -> Vector3:
	if tau <= 0.05 or a == 0.0:
		return Vector3.ZERO
	var rr := maxf(r, 1e-3)
	var v := rr / tau
	var k := stationary_k(v, h)
	if k <= 0.0:
		return Vector3.ZERO
	var e := k * k * rad * rad * 0.25
	if e > 40.0:
		return Vector3.ZERO
	var f := 0.5 * a * rad * rad * exp(-e)
	var psi := -tau * group_slope(k, h)
	if psi <= 1e-9:
		return Vector3.ZERO
	var amp := f * sqrt(k / (rr * psi))
	if h < DEPTH_DEEP:
		amp *= 1.0 - smoothstep(0.92, 1.0, v / sqrt(G * h))      # мягкий фронт на мелководье
	amp = clampf(amp, -1.2 * absf(a), 1.2 * absf(a))               # у начала (t ~ sqrt(R/g)) асимптотика не точна
	return Vector3(amp, k, omega(k, h))


## (η, ∂η/∂r, ∂η/∂t) кольца на расстоянии r, через tau секунд; A - амплитуда начального горба (< 0 - воронка),
## R - его радиус, h - глубина. Производные - по фазе (в стационарной точке d(kr - ωt)/dr = k, d/dt = -ω).
static func cp_eval(r: float, tau: float, a: float, rad: float, h: float) -> Vector3:
	var w := cp_wave(r, tau, a, rad, h)
	if w.x == 0.0:
		return Vector3.ZERO
	var ph := w.y * maxf(r, 1e-3) - w.z * tau
	return Vector3(w.x * cos(ph), -w.x * w.y * sin(ph), w.x * w.z * sin(ph))


## Кольцо в мировой точке: (η, ∂η/∂x, ∂η/∂z, vy). ev = [Vector4(x, z, t0, A), Vector4(R, ...)].
static func ring_at(px: float, pz: float, t: float, ev_a: Vector4, ev_b: Vector4, h: float) -> Vector4:
	var dx := px - ev_a.x
	var dz := pz - ev_a.y
	var r := sqrt(dx * dx + dz * dz)
	var e := cp_eval(r, t - ev_a.z, ev_a.w, ev_b.x, h)
	if e == Vector3.ZERO:
		return Vector4.ZERO
	var rr := maxf(r, 1e-3)
	return Vector4(e.x, e.y * dx / rr, e.y * dz / rr, e.z)


## Пик пакета (наибольшая амплитуда по радиусу) - для снятия события; по 96 радиусам до фронта значимых волн.
static func ring_peak(tau: float, a: float, rad: float, h: float) -> float:
	if tau <= 0.05:
		return absf(a)
	var cmax := group_speed(0.2 / maxf(rad, 0.5), h) * 1.5
	if h < DEPTH_DEEP:
		cmax = minf(cmax, sqrt(G * h))
	var best := 0.0
	for i in 96:
		var r := (float(i) + 0.5) / 96.0 * cmax * tau
		best = maxf(best, absf(cp_wave(r, tau, a, rad, h).x))
	return best


## Верхняя оценка пика пакета (без перебора, для снятия событий каждую секунду): глубокая вода - максимум
## огибающей A R² √2 k^1.5 e^(-k²R²/4) / (t √g) при k = √3/R (= 0.486 |A| √R / t); мелководье - у фронта
## (k -> 0) |A| R² / (2 c0 h t). Не больше 1.2 |A|.
static func ring_peak_bound(tau: float, a: float, rad: float, h: float) -> float:
	var aa := absf(a)
	if tau <= 0.05:
		return aa
	var b := 1.523 * aa * sqrt(maxf(rad, 0.01)) / (tau * sqrt(G))
	if h < DEPTH_DEEP:
		b = maxf(b, aa * rad * rad / (2.0 * sqrt(G * h) * h * tau))
	return minf(b, 1.2 * aa)


## Где кольцо заметно (для отсечения в шейдерах): (r_min, r_max) м - ближе r_min короткие волны погашены спектром
## горба (k > 8/R, e^-16), дальше r_max - длинные слабые (k < 0.05/R) или фронт мелководья.
static func ring_reach(tau: float, rad: float, h: float) -> Vector2:
	if tau <= 0.05:
		return Vector2(0.0, 4.0 * rad)
	var r_min := group_speed(8.0 / maxf(rad, 0.01), h) * tau
	var r_max := group_speed(0.05 / maxf(rad, 0.01), h) * tau
	if h < DEPTH_DEEP:
		r_max = minf(r_max, sqrt(G * h) * tau)
	return Vector2(maxf(r_min - rad, 0.0), r_max + 2.0 * rad)


## Численный интеграл Ханкеля (проверка асимптотики в тестах): η(r, t) = ∫ F(k) k J0(kr) cos(ω t) dk.
static func cp_integral(r: float, tau: float, a: float, rad: float, h: float, nk := 6000) -> float:
	var kmax := 12.0 / maxf(rad, 0.1)
	var dk := kmax / nk
	var s := 0.0
	for i in nk:
		var k := (float(i) + 0.5) * dk
		var f := 0.5 * a * rad * rad * exp(-k * k * rad * rad * 0.25)
		s += f * k * bessel_j0(k * r) * cos(omega(k, h) * tau) * dk
	return s


## J0(x) - Abramowitz & Stegun 9.4.1 / 9.4.3 (погрешность ~1e-7).
static func bessel_j0(x: float) -> float:
	var ax := absf(x)
	if ax <= 3.0:
		var y := (x / 3.0) * (x / 3.0)
		return 1.0 + y * (-2.2499997 + y * (1.2656208 + y * (-0.3163866 + y * (0.0444479 + y * (-0.0039444 + y * 0.0002100)))))
	var y3 := 3.0 / ax
	var f0 := 0.79788456 + y3 * (-0.00000077 + y3 * (-0.00552740 + y3 * (-0.00009512 + y3 * (0.00137237 + y3 * (-0.00072805 + y3 * 0.00014476)))))
	var t0 := ax - 0.78539816 + y3 * (-0.04166397 + y3 * (-0.00003954 + y3 * (0.00262573 + y3 * (-0.00054125 + y3 * (-0.00029333 + y3 * 0.00013558)))))
	return f0 * cos(t0) / sqrt(ax)


# ---------------- длинная волна (крючок цунами) ----------------

## Параметры длинной волны: амплитуда м, длина волны м, направление хода, фронт пакета (центр) в момент t0,
## длина пакета sigma м, глубина h -> словарь для Ocean.long_wave (k, c - по дисперсии с tanh: sqrt(g h) в пределе).
static func make_long_wave(amp: float, wavelength: float, dir: Vector2, origin: Vector2, t0: float, sigma: float, h: float) -> Dictionary:
	var k := TAU / maxf(wavelength, 1.0)
	var d := dir.normalized() if dir.length_squared() > 1e-8 else Vector2(0, 1)
	return {"on": true, "amp": amp, "k": k, "c": omega(k, h) / k, "dir": d, "origin": origin, "t0": t0,
		"sigma": maxf(sigma, 1.0), "u_k": omega(k, h) / maxf(tanh(minf(k * h, 20.0)), 1e-4)}


## Униформы шейдеров: a = (dir x, z, k, c), b = (начало x, z, t0, амплитуда), c = (sigma, вкл, скорость частиц/η, -).
static func long_wave_uniforms(lw: Dictionary) -> Array:
	if lw.is_empty() or not bool(lw.get("on", false)):
		return [Vector4(0, 1, 0, 0), Vector4.ZERO, Vector4(1, 0, 0, 0)]
	var d: Vector2 = lw["dir"]
	var o: Vector2 = lw["origin"]
	return [Vector4(d.x, d.y, lw["k"], lw["c"]), Vector4(o.x, o.y, lw["t0"], lw["amp"]),
		Vector4(lw["sigma"], 1.0, lw["u_k"], 0.0)]


## (η, ∂η/∂x, ∂η/∂z, vy) длинной волны; горизонтальная скорость частиц = η · u_k вдоль dir (u_k = ω / tanh kh).
static func long_wave_at(px: float, pz: float, t: float, a: Vector4, b: Vector4, c: Vector4) -> Vector4:
	if c.y < 0.5:
		return Vector4.ZERO
	var s := (px - b.x) * a.x + (pz - b.y) * a.y - a.w * (t - b.z)
	var q := s / c.x
	if absf(q) > 6.0:
		return Vector4.ZERO
	var e := exp(-0.5 * q * q)
	var co := cos(a.z * s)
	var si := sin(a.z * s)
	var eta := b.w * e * co
	var ds := b.w * e * (-(s / (c.x * c.x)) * co - a.z * si)
	return Vector4(eta, ds * a.x, ds * a.y, -a.w * ds)
