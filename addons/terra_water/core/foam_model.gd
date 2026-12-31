@tool
class_name FoamModel
extends RefCounted
## W21: математика мировой карты пены (FoamMap, shaders/foam/foam_map.glsl) на CPU - один в один с шейдером:
## время жизни по Бофорту, дрейф поверхности (ветровой + стоксов), тороидальная адресация уровней, шаг текселя
## (таяние + источники) и полулагранжев перенос с билинейной выборкой. GPU берёт отсюда параметры кадра
## (lifetime, drift), юнит-тесты (tests/unit/test_foam_model.gd) проверяют перенос и таяние на маленькой сетке.

const LEVELS := 3              ## уровней клип-карты; тексель каждого следующего в LEVEL_SCALE раз крупнее
const LEVEL_SCALE := 4.0
const FRESH_TAU := 2.5         ## с: «свежесть» (плотная белая пена буруна, колец) гаснет быстро
const COV_MAX := 1.5           ## запас покрытия сверх 1 (насыщенная пена тает не сразу)
const TAU_CALM := 8.0          ## с: время жизни пены при 3 баллах и ниже
const TAU_STORM := 180.0       ## с: при 10 баллах и выше (минуты - пена копится полосами и пластами)
const WIND_DRIFT := 0.03       ## доля ветра в дрейфе поверхности
const DRIFT_MAX := 1.5         ## м/с
const FLOW_MAX := 4.0          ## м/с: течение для переноса рисунка пены (W27.3) - не больше
const FLOW_PERIOD := 4.0       ## с: период фаз переноса рисунка (две фазы со сдвигом в полпериода)
const FOAM_DIFF := 0.06        ## м²/с: турбулентная диффузия пены (край шлейфа расплывается; foam_map.glsl)


## Время жизни пены, с: растёт с силой ветра (8 с в слабый ветер - минуты в шторм), × панель «Foam persistence».
static func lifetime(beaufort: float, persistence := 1.0) -> float:
	var s := clampf((beaufort - 3.0) / 7.0, 0.0, 1.0)
	return maxf(TAU_CALM * pow(TAU_STORM / TAU_CALM, s) * persistence, 0.05)


## Дрейф поверхности (мир xz, м/с): ветровой ~3 % ветра + стоксов дрейф ветрового моря (ω³a²/g, a = Hs/4, пик
## по длине волны lam_p), оба по ветру.
static func drift(wind_speed: float, wind_dir: Vector2, hs: float, lam_p: float) -> Vector2:
	var d := wind_dir.normalized() if wind_dir.length_squared() > 1e-8 else Vector2.ZERO
	var w := sqrt(9.81 * TAU / maxf(lam_p, 1.0))
	var a := hs * 0.25
	var stokes := w * w * w * a * a / 9.81
	return d * minf(WIND_DRIFT * maxf(wind_speed, 0.0) + stokes, DRIFT_MAX)


## W18: нижний предел доли пены по шкале Бофорта (описание состояния моря): 8 - пена срывается и ложится полосами,
## 9 - плотные полосы, 10 - большие пятна и плотные белые полосы, поверхность белеет, 11-12 - море покрыто пеной.
## В шейдере моря - покрытие старой пены не ниже этого (× рисунок полос по ветру, среднее ~1, × панель Foam).
const FLOOR_B := [7.0, 8.0, 9.0, 10.0, 11.0, 12.0]
const FLOOR_V := [0.0, 0.04, 0.12, 0.3, 0.5, 0.75]
static func beaufort_floor(b: float) -> float:
	if b <= FLOOR_B[0]:
		return 0.0
	for i in range(1, FLOOR_B.size()):
		if b <= FLOOR_B[i]:
			return lerpf(FLOOR_V[i - 1], FLOOR_V[i], (b - FLOOR_B[i - 1]) / (FLOOR_B[i] - FLOOR_B[i - 1]))
	return FLOOR_V[-1]


## W18: сила срыва пены ветром с гребней (источник (d) карты пены, 1/с на единицу превышения): слабый до 7 баллов,
## с 8 - основной источник полос (пена с наветренного гребня ложится на подветренный склон).
static func spindrift(b: float, storm: float) -> float:
	return 0.6 * storm * storm + 2.2 * smoothstep(7.0, 11.0, b)


## Скорость набора пены обрушением: превышение порога сжатия (якобиан ниже порога) × прирост.
static func breaking_rate(jac: float, thr: float, grow: float) -> float:
	return maxf(thr - jac, 0.0) * grow


## Шаг текселя: (покрытие, свежесть) тают и пополняются источниками (в секунду).
static func step_texel(cov: float, fresh: float, src_cov: float, src_fresh: float, dt: float, tau: float) -> Vector2:
	var c := minf(cov * exp(-dt / maxf(tau, 1e-3)) + src_cov * dt, COV_MAX)
	var f := minf(fresh * exp(-dt / FRESH_TAU) + src_fresh * dt, 1.0)
	return Vector2(maxf(c, 0.0), maxf(f, 0.0))


## Набор покрытия (1/с) от пены ближней сетки nf (0..1): с насыщением (как near_source в foam_map.glsl; было
## nf * 6 - сплошное пятно у тела).
static func near_source(nf: float) -> float:
	return 2.0 * (1.0 - exp(-3.0 * maxf(nf, 0.0)))


## Явный шаг диффузии: значение c с соседями (сумма 4) nb за dt на текселе tex_m (м); шаг ограничен (устойчиво).
static func diffuse(c: float, nb_sum: float, dt: float, tex_m: float) -> float:
	var kd := minf(FOAM_DIFF * dt / (tex_m * tex_m), 0.2)
	return c + kd * (nb_sum - 4.0 * c)


## W27.3: перенос рисунка течением без растяжения (flow map, как Crest ComputeFoamWithFlow): две фазы со сдвигом в
## полпериода; рисунок фазы читается в точке p - u * phase * T, вес - треугольный (фаза сбрасывается, когда её вес
## 0). Возврат: (сдвиг фазы A, сдвиг фазы B (м, вектор), вес B) - как flow_phases в ocean_fft.gdshaderinc.
static func flow_phases(u: Vector2, t: float) -> Array:
	var ph0 := fposmod(t / FLOW_PERIOD, 1.0)
	var ph1 := fposmod(t / FLOW_PERIOD + 0.5, 1.0)
	var w1 := absf(1.0 - 2.0 * ph0)
	return [u * ph0 * FLOW_PERIOD, u * ph1 * FLOW_PERIOD, w1]


## Тексель уровня, м.
static func texel(level: int, base: float) -> float:
	return base * pow(LEVEL_SCALE, level)


## Первая (мировая) клетка окна n x n с центром center (снап к текселю).
static func origin_for(center: float, texel_m: float, n: int) -> int:
	return floori(center / texel_m) - n / 2


## Тороидальная адресация: тексель t хранит мировую клетку origin + posmod(t - origin, n).
static func texel_cell(t: int, origin: int, n: int) -> int:
	return origin + posmod(t - origin, n)


## Клетка мира попала в окно впервые (её не было в прошлом окне) - тексель надо заполнить заново.
static func is_new_cell(cell: int, origin_prev: int, n: int) -> bool:
	return cell < origin_prev or cell >= origin_prev + n


## Билинейная выборка тороидальной сетки n x n (как sampler с repeat): мировая точка (x, z) в м.
static func sample_torus(grid: PackedFloat32Array, n: int, texel_m: float, x: float, z: float) -> float:
	var fx := x / texel_m - 0.5
	var fz := z / texel_m - 0.5
	var x0 := floori(fx)
	var z0 := floori(fz)
	var tx := fx - x0
	var tz := fz - z0
	var xa := posmod(x0, n)
	var xb := posmod(x0 + 1, n)
	var za := posmod(z0, n)
	var zb := posmod(z0 + 1, n)
	return lerpf(lerpf(grid[za * n + xa], grid[za * n + xb], tx), lerpf(grid[zb * n + xa], grid[zb * n + xb], tx), tz)


## Полулагранжев перенос сетки на шаг dt постоянной скоростью vel (м/с) с таянием tau: новое значение в
## клетке = старое в точке (клетка - vel*dt) × exp(-dt/tau). Окно не двигается (origin = 0).
static func advect_cpu(grid: PackedFloat32Array, n: int, texel_m: float, vel: Vector2, dt: float, tau: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(n * n)
	var k := exp(-dt / maxf(tau, 1e-3))
	for tz in n:
		for tx in n:
			var px := (tx + 0.5) * texel_m - vel.x * dt
			var pz := (tz + 0.5) * texel_m - vel.y * dt
			out[tz * n + tx] = sample_torus(grid, n, texel_m, px, pz) * k
	return out


# ---------------- W24: пена по воде и обрушение на мелководье ----------------
# Солёность: соли тормозят слияние пузырьков (Craig, Ninham & Pashley 1993, Nature 364:317 - переход у NaCl
# ~0.08-0.1 моль/л, т. е. ~5-6 ‰; морская вода ~0.6 моль/л - слияние подавлено полностью). В морской воде
# обрушение даёт больше мелких пузырьков (Slauenwhite & Johnson 1999, JGR 104(C2):3265), барашки больше и тают
# дольше, чем в пресной (Monahan & Zietlow 1969, JGR 74:6961; Scott 1975). Пресная вода: барашков меньше, пузыри
# крупнее (пена прозрачнее и серее), тают быстрее.
# ПАВ / органика (планктон, водоросли, растворённая органика - танины): стабилизируют плёнки пены - старая пена
# живёт дольше (Callaghan et al. 2012, JGR 117:C09015 - время распада пены барашков меняется в разы), чистый
# океан - тонкое кружево, которое быстро рвётся; много органики (Чёрное море, озёра в цветении, у берега) -
# устойчивые непрозрачные хлопья с рваным краем и россыпь точек; танины («чёрные» реки) - желтоватые полосы.
const SAL_LO := 2.0            ## ‰: ниже - пресная пена
const SAL_HI := 12.0           ## ‰: выше - морская (подавление слияния полное); середина ~6 ‰ - переход Craig 1993
const FLAKE_LO := 0.12         ## индекс ПАВ: ниже - кружево (чистый океан)
const FLAKE_HI := 0.38         ## выше - хлопья (Чёрное море ~0.4)
const DEPTH_GAMMA := 0.78      ## критерий обрушения по глубине H/h (McCowan 1894; Battjes & Janssen 1978)
const DEPTH_BREAK_K := 4.0     ## 1/с: набор пены на единицу превышения H/h над DEPTH_GAMMA


## Доля «морского» поведения пены 0 (пресная) .. 1 (солёная, > ~12 ‰) по солёности, ‰.
static func salinity_k(s: float) -> float:
	return smoothstep(SAL_LO, SAL_HI, s)


## Индекс ПАВ / органики 0..1 из состава воды (W12: планктон, водоросли, танины - доли 0..1) и глубины: у берега
## (мелко) органики больше - взвесь и сток. Атлантика ~0.2, Тихий ~0.05, Чёрное море ~0.38 (у берега ~0.47).
static func surfactant_index(plankton: float, algae: float, tannin: float, depth: float) -> float:
	var coast := 0.1 * (1.0 - smoothstep(10.0, 80.0, depth))
	return clampf(0.9 * plankton + 0.7 * algae + 1.4 * tannin + coast, 0.0, 1.0)


## Параметры пены по воде: whitecap - множитель набора барашков (покрытие свежей), fresh_tau / old_tau -
## множители времени жизни свежей и старой пены (карта пены, память FFT), bright - яркость (пресная серее),
## ramp - множитель ширины перехода плотности (foam_den: больше - прозрачный край, меньше - резкий), flake - доля
## хлопьев вместо кружева в рисунке старой пены, opacity - непрозрачность старой пены.
## Атлантика (35 ‰, индекс ~0.2) ≈ 1 по всем множителям - вид открытого океана почти не меняется.
## W26: temp - температура воды, °C: время жизни свежей и старой пены ±12/15 % (WaterHeat.foam_temp_factors; 1 при 15 °C).
static func water_foam(salinity: float, surf: float, temp := 15.0) -> Dictionary:
	var k := salinity_k(salinity)
	var flake := smoothstep(FLAKE_LO, FLAKE_HI, surf)
	var tf := WaterHeat.foam_temp_factors(temp)
	return {
		"salinity_k": k, "surfactant": surf, "flake": flake,
		"whitecap": lerpf(0.6, 1.0, k),
		"fresh_tau": lerpf(0.55, 1.0, k) * lerpf(1.0, 1.4, flake) * tf.x,
		"old_tau": lerpf(0.45, 1.0, k) * lerpf(0.7, 2.2, smoothstep(0.03, 0.5, surf)) * tf.y,
		"bright": lerpf(0.8, 1.0, k),
		"ramp": lerpf(1.35, 1.0, k) * lerpf(1.0, 0.35, flake),
		"opacity": lerpf(0.92, 1.0, flake),
	}


## Цвет пены по воде: пресная - серее (крупные пузыри прозрачнее), танины - желтоватая.
static func foam_tint(foam: Color, salinity: float, tannin: float) -> Color:
	var c := foam.lerp(Color(0.86, 0.78, 0.58), clampf(tannin * 1.2, 0.0, 0.5))
	var b := lerpf(0.8, 1.0, salinity_k(salinity))
	return Color(c.r * b, c.g * b, c.b * b, foam.a)


## Набор пены обрушением по глубине (1/с; источник карты пены, как foam_map.glsl): местная высота волны по
## возвышению гребня (линейная волна: H ≈ 2η) к глубине выше DEPTH_GAMMA.
static func depth_break_rate(eta: float, h: float, k := DEPTH_BREAK_K) -> float:
	return maxf(2.0 * maxf(eta, 0.0) / maxf(h, 0.1) - DEPTH_GAMMA, 0.0) * k


## SB1 (лёгкий SB3): вес «пены моря» (барашки FFT по якобиану, обрушение по глубине карты пены) в полосе прибоя по
## безразмерной глубине h / d_b (d_b - глубина линии обрушения SurfZone): море (h > SURF_FAR.y d_b) - 1, полоса
## прибоя (h < SURF_FAR.x d_b) - 0: там белое - только от волн прибоя (вал, бор, след, накат), без пятен от
## «невидимых» гребней FFT поперёк валов (план shorebreak_hybrid_plan, разделы 2 и 3.4). Как surf_far_w
## (surf.gdshaderinc) и foam_map.glsl. d_b <= 0 - прибоя нет, вес 1.
const SURF_FAR := Vector2(1.3, 4.0)

static func surf_far_weight(h: float, d_b: float) -> float:
	if d_b <= 0.0:
		return 1.0
	return smoothstep(SURF_FAR.x, SURF_FAR.y, h / d_b)


## SB1: обрушение по глубине - от нарисованной высоты волн FFT у берега (eta открытого моря x доля волн у берега
## w_k, как вершины моря), с весом полосы прибоя.
static func depth_break_drawn(eta_open: float, w_k: float, h: float, d_b: float, k := DEPTH_BREAK_K) -> float:
	if h <= 0.0:
		return 0.0
	return depth_break_rate(eta_open * w_k, maxf(h, 0.5), k) * surf_far_weight(h, d_b)


# ---------------- W21 этап 2: течение следа и полосы Ленгмюра ----------------
# Течение следа: вода, увлечённая корпусом, - поле скорости вдоль пройденного пути (история точек источника
# волн, WaveParticles.wake_segments): по оси следа U = WAKE_FRAC·V·(B/2 / w)·exp(-возраст/WAKE_TAU) по ходу
# судна (импульс U·w сохраняется, след расширяется и тормозится), гаусс поперёк с полушириной
# w(x) (wake_width: у кормы расходится конусом WAKE_ANGLE - винтовая струя и рушащиеся кормовые волны, дальше
# медленнее, ~x^WAKE_POW; x = V·возраст - пройденный путь) и растекание наружу со скоростью dw/dt·(y/w) - полоса
# пены кильватера уходит за судном и расползается конусом. Дивергенция (растекание) - аналитически: покрытие
# разжижается. DC4 (12.11, фото пользователя: пена за судном расходится конусом): прежний закон
# w = B/2·sqrt(1 + 0.5·x/(4B)) давал у контейнеровоза полуугол ~3° - почти параллельную полосу; пена набиралась только
# 5 с (WAKE_FOAM_TAU) и у своего судна не набиралась вовсе (пена корпуса - ближняя сеткой, след - только переносом).
# Полосы Ленгмюра (windrows): вихри вдоль ветра в перемешанном слое глубины D сгоняют плавающее (пену, плёнки ПАВ)
# в линии схождения вдоль ветра через S ≈ 2D (2-3 глубины слоя; D ~ 10-50 м по ветру, не глубже дна); на
# линиях - струя по ветру (растягивает пену в полосы). Поле: поперёк ветра u_y = -U_L [sin(2π y1/S) +
# 0.45 sin(2π y2/2.7S)], вдоль u_x = U_J [cos(...) + 0.45 cos(...)], линии извиваются (y1 = y - m(x, t)) и
# медленно дрейфуют поперёк ветра - сходятся и расходятся. U_L = LANG_K·(U10 - LANG_U0), с ~2 баллов.
# Карта пены переносит пену этим полем консервативно (покрытие × exp(-div·dt): на линиях сгущается) и держит
# «остаток» (канал b: пена, распавшаяся в плёнки и микропузыри, + фон ПАВ; равновесие 1, живёт STREAK_TAU) - его
# линии вода рисует тонкими полосами по ветру (3-7 баллов слабо, сильнее с ветром).
const WAKE_FRAC := 0.15        ## доля скорости судна в увлечённой воде у кормы
const WAKE_TAU := 150.0        ## с: торможение течения следа
const WAKE_ANGLE := 10.0      ## °: полуугол расхождения следа у кормы (DC4)
const WAKE_POW := 0.4          ## дальше ширина ~ x^WAKE_POW (между 1/5 турбулентного следа и 1/2)
const WAKE_FOAM_TAU := 5.0     ## с: свежая турбулентная полоса за корпусом (источник пены), если длина не задана
const WAKE_FOAM_L := 2.0       ## длин корпуса: на этом пути за кормой набор пены следа слабеет в e раз (DC4)
const WAKE_SEG := 12           ## чисел на отрезок следа
const LANG_U0 := 3.0           ## м/с ветра: слабее - нет циркуляции
const LANG_K := 0.006          ## U_L на м/с ветра сверх LANG_U0
const LANG_UMAX := 0.09        ## м/с
const LANG_JET := 1.5          ## струя по ветру на линиях / U_L
const STREAK_TAU := 300.0      ## с: время жизни остатка (канал b)
const STREAK_MELT := 0.6       ## доля тающего покрытия, уходящая в остаток
const LANG_DRIFT := 0.1        ## дрейф линий поперёк ветра / U_L (линии медленнее воды - пена успевает собраться)


## Отрезок следа для карты пены: a - старая точка, b - новая (мир xz), возраст в них (с), ширина и скорость
## источника, доля пены (0 - без набора пены), длина корпуса (м; пена следа - за кормой, x > L/2: у корпуса пену
## даёт ближняя сетка).
static func wake_segment(a: Vector2, b: Vector2, age_a: float, age_b: float, beam: float, speed: float, foam_w: float,
		length := 0.0) -> PackedFloat32Array:
	return PackedFloat32Array([a.x, a.y, b.x, b.y, age_a, age_b, beam, speed, foam_w, length, 0.0, 0.0])


## DC4: полуширина следа (м) судна шириной beam на пути x (м) за ним: w = B/2·(1 + x/x0)^WAKE_POW, x0 - так, чтобы у
## кормы dw/dx = tg WAKE_ANGLE (конус), дальше рост медленнее. Как foam_map.glsl (wake_width).
static func wake_x0(beam: float) -> float:
	return 0.5 * beam * WAKE_POW / tan(deg_to_rad(WAKE_ANGLE))


static func wake_width(beam: float, x: float) -> float:
	return 0.5 * beam * pow(1.0 + maxf(x, 0.0) / wake_x0(beam), WAKE_POW)


## dw/dx на пути x (dw/dt = dw/dx·V).
static func wake_slope(beam: float, x: float) -> float:
	return tan(deg_to_rad(WAKE_ANGLE)) * pow(1.0 + maxf(x, 0.0) / wake_x0(beam), WAKE_POW - 1.0)


## Течение следа в точке p по отрезкам segs (WAKE_SEG чисел каждый): (ux, uz, дивергенция 1/с, набор пены 1/с).
## Точка учитывается отрезком, на который проецируется внутри [0, 1) (стык не считается дважды).
static func wake_current(p: Vector2, segs: PackedFloat32Array) -> Vector4:
	var u := Vector2.ZERO
	var div := 0.0
	var foam := 0.0
	for j in segs.size() / WAKE_SEG:
		var i := j * WAKE_SEG
		var a := Vector2(segs[i], segs[i + 1])
		var b := Vector2(segs[i + 2], segs[i + 3])
		var ab := b - a
		var l2 := ab.length_squared()
		if l2 < 1e-6:
			continue
		var s := (p - a).dot(ab) / l2
		if s < 0.0 or s >= 1.0:
			continue
		var age := lerpf(segs[i + 4], segs[i + 5], s)
		var beam := maxf(segs[i + 6], 0.5)
		var v := segs[i + 7]
		var x := v * age
		var w := wake_width(beam, x)
		var yv := p - (a + ab * s)
		var y := yv.length()
		if y > 3.0 * w:
			continue
		var e := exp(-(y * y) / (w * w))
		var dwdt := wake_slope(beam, x) * v
		var d := ab / sqrt(l2)
		var um := WAKE_FRAC * v * (0.5 * beam / w) * exp(-age / WAKE_TAU)
		u += d * (um * e)
		if y > 1e-4:
			u += yv / y * (dwdt * (y / w) * e)
		div += dwdt / w * (1.0 - 2.0 * y * y / (w * w)) * e
		# пена: турбулентная полоса за кормой (у корпуса - ближняя сетка), на ширину следа - реже (сохранение:
		# × B/2 / w - к краю конуса кружево, не сплошная полоса); слабеет по пути в длинах корпуса (у крупного
		# судна - сотни метров), без длины - по времени
		var hl := 0.5 * segs[i + 9]
		var stern := smoothstep(0.7 * hl, 1.3 * hl, x) if hl > 0.0 else 1.0
		var fade := exp(-maxf(x - hl, 0.0) / (WAKE_FOAM_L * 2.0 * hl)) if hl > 0.0 else exp(-age / WAKE_FOAM_TAU)
		foam += segs[i + 8] * minf(v / 6.0, 1.5) * fade * e * (0.5 * beam / w) * stern
	return Vector4(u.x, u.y, div, foam)


## Параметры циркуляции Ленгмюра по ветру U10 (м/с) и глубине: (U_L м/с, шаг линий S м, струя U_J м/с,
## глубина перемешанного слоя D м).
static func langmuir_params(u10: float, depth: float) -> Vector4:
	var ul := clampf(LANG_K * (u10 - LANG_U0), 0.0, LANG_UMAX)
	var mld := minf(clampf(8.0 + 2.0 * u10, 10.0, 50.0), maxf(depth * 0.8, 2.0))
	var s := clampf(2.0 * mld, 6.0, 100.0)
	return Vector4(ul, s, ul * LANG_JET, mld)


## Поле Ленгмюра в точке p (мир), ветер wind_dir (единичный, куда дует), время t, ydrift - накопленный
## поперечный дрейф линий, м (FoamMap: ∫ LANG_DRIFT·U_L dt - без скачков при смене ветра): (ux, uz, дивергенция 1/с).
## Как foam_map.glsl (langmuir).
static func langmuir(p: Vector2, wind_dir: Vector2, t: float, lp: Vector4, ydrift := 0.0) -> Vector3:
	if lp.x <= 0.0:
		return Vector3.ZERO
	var wd := wind_dir.normalized()
	var wn := Vector2(-wd.y, wd.x)
	var x := p.dot(wd)
	var y := p.dot(wn)
	var s1 := lp.y
	var s2 := 2.7 * lp.y
	# извив линий вдоль ветра (длина 7 S) и медленный дрейф поперёк; второй масштаб - свой извив
	var kx1 := TAU / (7.0 * s1)
	var kx2 := TAU / (5.0 * s2)
	var m1 := 0.18 * s1 * sin(kx1 * x + 0.004 * t)
	var m2 := 0.12 * s2 * sin(kx2 * x - 0.003 * t + 1.7)
	var dm1 := 0.18 * s1 * kx1 * cos(kx1 * x + 0.004 * t)
	var dm2 := 0.12 * s2 * kx2 * cos(kx2 * x - 0.003 * t + 1.7)
	var y1 := y - m1 - ydrift
	var y2 := y - m2 + 0.3 * s1 - ydrift * 0.6
	var a1 := TAU * y1 / s1
	var a2 := TAU * y2 / s2
	var uy := -lp.x * (sin(a1) + 0.45 * sin(a2))
	var ux := lp.z * (cos(a1) + 0.45 * cos(a2))
	# div = ∂ux/∂x + ∂uy/∂y; y1, y2 зависят от x через извив
	var duy_dy := -lp.x * (TAU / s1 * cos(a1) + 0.45 * TAU / s2 * cos(a2))
	var dux_dx := lp.z * (sin(a1) * TAU / s1 * dm1 + 0.45 * sin(a2) * TAU / s2 * dm2)
	var u := wd * ux + wn * uy
	return Vector3(u.x, u.y, duy_dy + dux_dx)


## Консервативный множитель переноса: величина в сходящемся потоке сгущается (div < 0), в расходящемся -
## разжижается; ограничен за шаг (устойчивость полулагранжева переноса).
static func compression(div: float, dt: float) -> float:
	return clampf(exp(-div * dt), 0.5, 2.0)


## Остаток (канал b карты пены): тает за STREAK_TAU к равновесию 1 (фон ПАВ) + доля тающего покрытия.
static func step_residue(b: float, div: float, melt: float, dt: float) -> float:
	var k := exp(-dt / STREAK_TAU)
	return clampf(b * compression(div, dt) * k + (1.0 - k) + melt * STREAK_MELT, 0.0, 8.0)


## Перенос сетки остатка полем Ленгмюра (CPU, для тестов): окно n x n с текселем texel_m (без сдвига).
static func advect_langmuir_cpu(grid: PackedFloat32Array, n: int, texel_m: float, wind_dir: Vector2, t: float, lp: Vector4, dt: float, ydrift := 0.0) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(n * n)
	for tz in n:
		for tx in n:
			var p := Vector2((tx + 0.5) * texel_m, (tz + 0.5) * texel_m)
			var f := langmuir(p, wind_dir, t, lp, ydrift)
			var q := p - Vector2(f.x, f.y) * dt
			var v := sample_torus(grid, n, texel_m, q.x, q.y)
			out[tz * n + tx] = step_residue(v, f.z, 0.0, dt)
	return out


## Видимость полос Ленгмюра в шейдере воды (униформа lang_vis): x - тонкая пена на линиях (с ~3 баллов слабо,
## растёт с ветром), y - «слики» (рябь на линиях гаснет; в шторм обрушения их рвут - к 9 баллам нет). ul - U_L.
static func langmuir_visibility(beaufort: float, ul: float) -> Vector2:
	if ul <= 0.0:
		return Vector2.ZERO
	var x := smoothstep(2.0, 4.0, beaufort) * lerpf(0.35, 1.0, smoothstep(4.0, 9.0, beaufort))
	var y := 0.45 * smoothstep(2.0, 3.5, beaufort) * (1.0 - smoothstep(6.0, 9.0, beaufort))
	return Vector2(x, y)
