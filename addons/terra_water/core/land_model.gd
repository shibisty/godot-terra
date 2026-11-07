@tool
class_name LandModel
extends RefCounted
## T1: математика суши и мелководья без узлов - CPU-зеркало шейдеров (shaders/land/land_depth.gdshaderinc,
## вершины моря ocean_fft.gdshaderinc, источник (e) карты пены foam_map.glsl). Одна формула на всё:
##   высота дна/суши в точке: h = mix(-D, max(h_i, -D), w), h_i - высота острова (м над уровнем моря), w - вес
##   острова (1 внутри, к краю карты -> 0), D - глобальная глубина моря (Ocean.depth); глубина = -h;
##   обмеление волн FFT (FFT одно на всё море, поэтому приближение): амплитуда каскада x sqrt(tanh(k h)) при
##   k = 2pi / (0.3 L каскада) и предел обрушения по глубине: x tanh(0.55 h / Hs) (Hs <= 0.55 h, как W24).

const SHOAL_LAMBDA_K := 0.3      ## «главная» длина волны каскада FFT как доля плитки (c0 631 м -> 190 м)
const BREAK_HS := 0.55           ## предел Hs / h (как OceanFFT.BREAK_HS)


## Высота дна (суша > 0) по сырой высоте острова h_i, весу w и глобальной глубине D.
static func local_height(h_i: float, w: float, d: float) -> float:
	return lerpf(-d, maxf(h_i, -d), clampf(w, 0.0, 1.0))


## Множитель амплитуды волн длины lam на глубине h (0 на берегу, 1 на глубокой воде h > lam / 2).
static func shoal_k(lam: float, h: float) -> float:
	return sqrt(tanh(TAU * maxf(h, 0.0) / maxf(lam, 0.01)))


## Предел обрушения: множитель всей высоты волн на глубине h при значительной высоте hs (1 - глубоко).
static func depth_limit(h: float, hs: float) -> float:
	if hs <= 1e-4:
		return 1.0 if h > 0.0 else 0.0
	return tanh(maxf(BREAK_HS * h / hs, 0.0))


## Множитель смещения каскада c (плитка tile) на глубине h: то, что вершинный шейдер моря делает с FFT.
static func wave_factor(tile: float, h: float, hs: float) -> float:
	return shoal_k(SHOAL_LAMBDA_K * tile, h) * depth_limit(h, hs)


## Средний множитель по каскадам геометрии (для наклонов во фрагменте и пены FFT): веса - доли высоты.
static func wave_factor_mean(h: float, hs: float) -> float:
	var t: Array = OceanFFT.TILE
	return (0.6 * shoal_k(SHOAL_LAMBDA_K * t[0], h) + 0.3 * shoal_k(SHOAL_LAMBDA_K * t[1], h)
		+ 0.1 * shoal_k(SHOAL_LAMBDA_K * t[2], h)) * depth_limit(h, hs)


## Набор пены обрушением по глубине (карта пены, источник e) на МЕСТНОЙ глубине; на суше - ноль.
static func break_rate(eta: float, h: float, k := FoamModel.DEPTH_BREAK_K) -> float:
	if h <= 0.0:
		return 0.0
	return FoamModel.depth_break_rate(eta, maxf(h, 0.5), k)


## Цвет мелководья в непрозрачной воде (шейдер моря): доля света дна, прошедшего толщу h туда и обратно.
static func bottom_transmittance(absorb: Vector3, h: float) -> Vector3:
	var t := maxf(h, 0.0) * 2.0
	return Vector3(exp(-absorb.x * t), exp(-absorb.y * t), exp(-absorb.z * t))
