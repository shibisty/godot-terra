@tool
class_name WaterHeat
extends RefCounted
## W26: температура воды - тепловой баланс перемешанного слоя и то, что от температуры зависит (точка замерзания,
## теплоёмкость, вязкость, поверхностное натяжение, затухание ряби, цветение планктона). Только статические функции:
## состояние (температура, цветение) хранит Ocean, погоду (воздух, облака, ветер, солнце) даёт источник
## Ocean.heat_forcing (сейчас StormFX.water_forcing, позже - карта погоды WM1/WM6 по месту).
##
## Баланс (вниз, в воду - плюс), Вт/м²:  Q = Q_sw·(1 - альбедо) - Q_lw - Q_h - Q_e
##   Q_sw - солнце: 1000·sin(h)^1.15 (ясно) × (1 - 0.62·C) (Reed 1977, C - облачность 0..1); альбедо 0.06 днём,
##          к низкому солнцу до ~0.35;
##   Q_lw - эффективное длинноволновое излучение (Берлянд): εσT⁴(0.39 - 0.05√e)(1 - 0.6C²) + 4εσT³(T_w - T_a);
##   Q_h  - явное тепло: ρ_a c_pa C_H U (T_w - T_a), C_H = 1.1e-3;
##   Q_e  - испарение: ρ_a L C_E U (0.98 q_s(T_w) - RH·q_s(T_a)), C_E = 1.2e-3 (балк-формулы, U не меньше 1 м/с -
##          свободная конвекция в штиль).
## dT/dt = Q / (ρ c_p H), H = min(глубина, MLD(U)) - перемешанный слой: ~10 м в штиль, 60-80 м в шторм; мелкая
## вода (3-5 м) греется и остывает в разы быстрее глубокой. Ниже точки замерзания вода не остывает (лёд - потом, W26).
## Горячие озёра (25.10, до 100 °C): испарение растёт с q_s(T) почти экспоненциально (90 °C над тёплым воздухом -
## десятки кВт/м²) - шаг полунеявный (устойчив при любой крутизне потерь); геотермальный приток - f["geo"], Вт/м².

const T_MAX := 100.0            ## °C - верх ползунка и модели (кипящие озёра; выше 40 - шкала ползунка сжата)
const T_MIN := -2.0             ## °C - низ ползунка (морская вода 35 ‰ замерзает при -1.9 °C)
const CAL_LO := 15.0            ## °C: W23 (рябь c3) откалибрована при 15-20 °C - там множитель затухания = 1
const CAL_HI := 20.0
const RHO_AIR := 1.2            ## кг/м³
const CP_AIR := 1004.0          ## Дж/(кг·К)
const L_VAP := 2.5e6            ## Дж/кг
const C_H := 1.1e-3             ## число Стэнтона
const C_E := 1.2e-3             ## число Дальтона
const EMISS := 0.97
const SIGMA_SB := 5.67e-8
const MLD_CALM := 10.0          ## м: перемешанный слой в штиль
const MLD_MAX := 80.0           ## м: в шторм
const BLOOM_TAU := 3.0 * 86400.0 ## с игрового времени: планктон отвечает на температуру за дни
const RIPPLE_K := TAU / 0.03    ## 1/м: представительная волна ряби (3 см) для множителя затухания


## Точка замерзания, °C, по солёности ‰ (линейно, UNESCO ≈ -0.054·S): пресная 0, океан -1.9.
static func freezing_point(s: float) -> float:
	return -0.054 * clampf(s, 0.0, 350.0)


## Температура в допустимых пределах: не холоднее точки замерзания (жидкая вода) и не выше T_MAX.
static func clamp_temp(t: float, s: float) -> float:
	return clampf(t, maxf(freezing_point(s), -20.0), T_MAX)


## Удельная теплоёмкость воды, Дж/(кг·К): пресная ~4186, океан ~3990, у рассолов меньше.
static func heat_capacity(s: float) -> float:
	return maxf(4186.0 - 5.4 * clampf(s, 0.0, 350.0), 3000.0)


## Давление насыщенного пара, гПа (Магнус).
static func e_sat(t: float) -> float:
	return 6.112 * exp(17.67 * t / (t + 243.5))


## Удельная влажность насыщения, кг/кг, у моря (1013 гПа).
static func q_sat(t: float) -> float:
	var e := e_sat(t)
	return 0.622 * e / (1013.0 - 0.378 * e)


## Точка росы, °C, по температуре воздуха и относительной влажности 0..1 (Магнус).
static func dew_point(t_air: float, rh: float) -> float:
	var g := log(clampf(rh, 0.01, 1.0)) + 17.62 * t_air / (243.12 + t_air)
	return 243.12 * g / (17.62 - g)


## Перемешанный слой, м: растёт с ветром (U, м/с; 10 м в штиль -> 80 м в шторм), не глубже дна.
static func mixed_layer(depth: float, wind: float) -> float:
	var mld := clampf(MLD_CALM + 0.25 * wind * wind, MLD_CALM, MLD_MAX)
	return clampf(minf(mld, depth), 0.5, MLD_MAX)


## Потоки тепла, Вт/м² (вниз - плюс для sw, остальное - потери воды). f: t_air (°C), rh (0..1), wind (м/с),
## sun (синус высоты солнца), cloud (0..1), geo (Вт/м², геотермальный приток снизу, необязательно).
## Возвращает sw (поглощённое), lw, sens, lat, geo, net.
static func fluxes(t_w: float, f: Dictionary) -> Dictionary:
	var ta := float(f.get("t_air", t_w))
	var rh := clampf(float(f.get("rh", 0.8)), 0.0, 1.0)
	var u := maxf(float(f.get("wind", 5.0)), 1.0)
	var sh := clampf(float(f.get("sun", 0.0)), 0.0, 1.0)
	var c := clampf(float(f.get("cloud", 0.5)), 0.0, 1.0)
	var q_clear := 1000.0 * pow(sh, 1.15)
	var albedo := 0.06 + 0.29 * pow(1.0 - sh, 6.0)
	var sw := q_clear * clampf(1.0 - 0.62 * c, 0.0, 1.0) * (1.0 - albedo)
	var tk := t_w + 273.15
	var ea := rh * e_sat(ta)
	var lw := EMISS * SIGMA_SB * pow(tk, 4.0) * (0.39 - 0.05 * sqrt(ea)) * (1.0 - 0.6 * c * c) \
		+ 4.0 * EMISS * SIGMA_SB * pow(tk, 3.0) * (t_w - ta)
	var sens := RHO_AIR * CP_AIR * C_H * u * (t_w - ta)
	var lat := maxf(RHO_AIR * L_VAP * C_E * u * (0.98 * q_sat(t_w) - rh * q_sat(ta)), -50.0)
	var geo := maxf(float(f.get("geo", 0.0)), 0.0)
	return {"sw": sw, "lw": lw, "sens": sens, "lat": lat, "geo": geo, "net": sw - lw - sens - lat + geo}


## Скорость изменения температуры слоя, °C/с.
static func rate(t_w: float, s: float, depth: float, f: Dictionary, rho := 1025.0) -> float:
	var h := mixed_layer(depth, float(f.get("wind", 5.0)))
	return float(fluxes(t_w, f)["net"]) / (rho * heat_capacity(s) * h)


## Шаг температуры на dt секунд игрового времени: подшаги по 600 с, полунеявно (линеаризованный обратный Эйлер:
## T += h·r / (1 + h·k), k = -dr/dT). В обычной воде (время релаксации ~10 ч и больше) - как явный шаг; у горячей
## воды под ветром (испарение, k до ~1/200 с) - без раскачки и перескока равновесия. Не холоднее точки замерзания.
static func step(t_w: float, s: float, depth: float, f: Dictionary, dt: float, rho := 1025.0) -> float:
	var left := maxf(dt, 0.0)
	var t := t_w
	while left > 0.0:
		var h := minf(left, 600.0)
		var r := rate(t, s, depth, f, rho)
		var k := maxf((rate(t - 0.25, s, depth, f, rho) - rate(t + 0.25, s, depth, f, rho)) / 0.5, 0.0)
		t = clamp_temp(t + h * r / (1.0 + h * k), s)
		left -= h
	return t


# ---------------- биология: цветение планктона ----------------

## Отклик фитопланктона на температуру (без нормировки). e - трофность 0..1 по базовому планктону пресета (> ~0.3 -
## эвтрофные воды: цианобактерии и зелёные цветут летом выше 15-18 °C); олиготрофным водам - слабый рост с
## теплом; в очень холодной воде эвтрофное цветение гаснет (у олиготрофных/полярных холод базу не трогает -
## диатомеи остаются).
static func _bloom_shape(t: float, e: float) -> float:
	return 1.0 + e * 2.0 * smoothstep(15.0, 27.0, t) + (1.0 - e) * 0.3 * smoothstep(4.0, 26.0, t) \
		- e * 0.3 * (1.0 - smoothstep(-2.0, 10.0, t))


## Трофность 0..1 по базовому планктону (доля состава W12).
static func trophic(base_plankton: float) -> float:
	return smoothstep(0.1, 0.4, base_plankton)


## Равновесный множитель планктона при температуре t: относительно температуры пресета t_ref (пресет описывает
## свою воду в свой сезон - при t = t_ref множитель 1). Кременчуг (0.95, 23 °C) при 8 °C - ~0.4 (вода светлее).
static func bloom_factor(t: float, base_plankton: float, t_ref: float) -> float:
	var e := trophic(base_plankton)
	return clampf(_bloom_shape(t, e) / maxf(_bloom_shape(t_ref, e), 0.1), 0.2, 3.0)


## Множитель водорослей/детрита - половина отклика планктона.
static func algae_factor(bloom: float) -> float:
	return maxf(1.0 + 0.5 * (bloom - 1.0), 0.3)


## Шаг запаздывающего цветения к равновесию за dt секунд игрового времени (BLOOM_TAU - дни).
static func bloom_step(bloom: float, target: float, dt: float) -> float:
	return lerpf(bloom, target, 1.0 - exp(-maxf(dt, 0.0) / BLOOM_TAU))


# ---------------- вязкость, поверхностное натяжение, рябь ----------------

## Поверхностное натяжение вода-воздух, Н/м: 0.0756 - 0.000146·T (пресная), соль немного повышает (+~1 мН/м на 35 ‰).
static func surface_tension(t: float, s := 35.0) -> float:
	return 0.0756 - 0.000146 * t + 2.9e-5 * clampf(s, 0.0, 350.0)


## Кинематическая вязкость, м²/с: динамическая по Фогелю (пресная: 1.79e-3 Па·с при 0 °C, 1.0e-3 при 20 °C,
## 0.80e-3 при 30 °C), морская на ~8 % выше; ν = μ/ρ.
static func viscosity(t: float, s := 35.0, rho := 1025.0) -> float:
	var mu := 2.414e-5 * pow(10.0, 247.8 / (t + 273.15 - 140.0))
	return mu * (1.0 + 0.0022 * clampf(s, 0.0, 350.0)) / maxf(rho, 500.0)


## Баланс ряби: подкачка ветром β (Плант 1982: 0.04 (u*/c)² ω) минус вязкое затухание энергии 4νk² (амплитуды - 2νk²).
static func _ripple_balance(nu: float, wind: float, rho: float, sigma: float) -> float:
	var k := RIPPLE_K
	var w := sqrt(9.81 * k + sigma / rho * k * k * k)
	var c := w / k
	var ustar := 0.035 * maxf(wind, 0.5)
	var beta := 0.04 * pow(ustar / c, 2.0) * w
	return maxf(beta - 4.0 * nu * k * k, 0.15 * beta)


## Множитель спектра ряби c3 по температуре: в холодной воде вязкость выше - короткая рябь гасится сильнее (глянец
## ровнее, меньше матовости бликов), в тёплой - чуть больше ряби. Ровно 1 в диапазоне калибровки W23 (15-20 °C).
static func ripple_damping(t: float, s := 35.0, wind := 6.0, rho := 1025.0) -> float:
	var tc := clampf(t, CAL_LO, CAL_HI)
	if is_equal_approx(t, tc):
		return 1.0
	var b := _ripple_balance(viscosity(t, s, rho), wind, rho, surface_tension(t, s))
	var b0 := _ripple_balance(viscosity(tc, s, rho), wind, rho, surface_tension(tc, s))
	return clampf(b / maxf(b0, 1e-9), 0.3, 1.3)


# ---------------- пена ----------------

## Множители времени жизни пены по температуре (приблизительно, ±15 %): в тёплой воде свежая пена (крупные пузыри)
## лопается быстрее, в холодной старая держится дольше (вязкость плёнок выше, испарение слабее). 1 при 15 °C.
static func foam_temp_factors(t: float) -> Vector2:
	var k := clampf((t - 15.0) / 15.0, -1.0, 1.0)
	return Vector2(1.0 - 0.12 * k, 1.0 - 0.15 * k)    # x - fresh_tau, y - old_tau
