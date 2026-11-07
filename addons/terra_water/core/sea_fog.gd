@tool
class_name SeaFog
extends RefCounted
## W26: туман над водой по температуре воды и воздуха (приземный слой; позже - поле тумана карты погоды WM4).
## Два режима:
##  * парение (steam fog, «морской дым»): воздух намного холоднее воды (ΔT = T_w - T_a > ~8 °C) - тонкий клочковатый
##    слой 3-20 м, гуще с ΔT; ветер поднимает и рвёт его, сильнее ~12 м/с - нет. В штиль при почти насыщенном воздухе
##    (тихая ночь над тёплой мелкой водой, холодное утро над озером) порог ниже - на ~3 °C.
##  * адвективный: тёплый влажный воздух над холодной водой (T_a - T_w > ~2-3 °C и точка росы воздуха >= T_w) -
##    банка 30-300 м, видимость до < 1 км; умеренный ветер (2-8 м/с) её держит, сильный (> ~10-13 м/с) поднимает
##    в низкие слоистые облака (здесь - туман гаснет; облака - WM4).
##  * горячие озёра (25.10, вода до 100 °C, ΔT > ~25 °C): пар валит столбом - слой выше (до ~120 м при ΔT ~75),
##    видимость внутри до 50 м, и ветер его не срывает до всё более сильного (порог растёт с ΔT).
## Плотность - через видимость V (Кошмидер: σ = 3.912 / V). Запаздывание - минуты игрового времени.
## Terra (WT9): перенос из Mariner (scripts/fx/sea_fog.gd) без изменений; применяет TerraOcean (туман окружения или
## через «Погоду» TerraWeather - она смешивает свой приземный туман с этим).

const TAU_FORM := 8.0 * 60.0     ## с игрового времени: туман набирается
const TAU_CLEAR := 5.0 * 60.0    ## с: и рассеивается (быстрее - ветер и солнце)
const VIS_CLEAR := 20000.0       ## м: «нет тумана» для смешения


## Целевое состояние тумана. t_w, t_a - °C, rh - 0..1, u - ветер у воды, м/с.
## Возвращает steam, advection (0..1), amount (0..1), height (м, верх слоя), visibility (м, внутри слоя), regime.
static func target(t_w: float, t_a: float, rh: float, u: float) -> Dictionary:
	var d := t_w - t_a
	var calm := 1.0 - smoothstep(1.0, 4.0, u)
	var onset := 8.0 - 3.0 * smoothstep(0.85, 1.0, rh) * calm
	var hot := maxf(d - 25.0, 0.0)          # горячая вода: порог срыва ветром растёт (75 °C разницы - ~38 м/с)
	var steam := smoothstep(onset, onset + 12.0, d) * (1.0 - smoothstep(8.0 + 0.6 * hot, 12.5 + 0.6 * hot, u))
	var td := WaterHeat.dew_point(t_a, rh)
	var adv := smoothstep(2.0, 5.0, -d) * smoothstep(-0.5, 1.5, td - t_w)
	adv *= lerpf(0.4, 1.0, smoothstep(0.5, 2.0, u)) * (1.0 - smoothstep(9.0, 13.0, u))
	var h_steam := (lerpf(3.0, 20.0, smoothstep(8.0, 25.0, d)) + minf(2.0 * hot, 100.0)) * (1.0 + 0.05 * u)
	var h_adv := lerpf(30.0, 300.0, adv) * (1.0 + 0.05 * u)
	var v_steam := lerpf(4000.0, lerpf(150.0, 50.0, smoothstep(25.0, 60.0, d)), steam)
	var v_adv := lerpf(5000.0, 200.0, adv)
	var regime := "none"
	var amount := maxf(steam, adv)
	var height := 0.0
	var vis := VIS_CLEAR
	if amount > 0.01:
		regime = "steam" if steam >= adv else "advection"
		height = h_steam if steam >= adv else h_adv
		vis = v_steam if steam >= adv else v_adv
	return {"steam": steam, "advection": adv, "amount": amount, "height": height, "visibility": vis, "regime": regime}


## Шаг запаздывания к цели за dt секунд игрового времени: набор медленнее рассеяния. Состояние - словарь как у
## target() (пустой - нет тумана); высота и видимость - смешением по набравшейся доле.
static func step(state: Dictionary, tgt: Dictionary, dt: float) -> Dictionary:
	var a0 := float(state.get("amount", 0.0))
	var a1 := float(tgt.get("amount", 0.0))
	var tau := TAU_FORM if a1 > a0 else TAU_CLEAR
	var k := 1.0 - exp(-maxf(dt, 0.0) / tau)
	var out := {}
	for key in ["steam", "advection", "amount"]:
		out[key] = lerpf(float(state.get(key, 0.0)), float(tgt.get(key, 0.0)), k)
	# высота и видимость: к цели, пока туман есть; без цели - остаются (туман тает на месте)
	var h0 := float(state.get("height", tgt.get("height", 0.0)))
	var v0 := float(state.get("visibility", tgt.get("visibility", VIS_CLEAR)))
	if a1 > 0.01:
		out["height"] = lerpf(h0 if a0 > 0.01 else float(tgt["height"]), float(tgt["height"]), k)
		out["visibility"] = lerpf(v0 if a0 > 0.01 else float(tgt["visibility"]), float(tgt["visibility"]), k)
		out["regime"] = tgt.get("regime", "none")
	else:
		out["height"] = h0
		out["visibility"] = v0
		out["regime"] = state.get("regime", "none") if float(out["amount"]) > 0.01 else "none"
	return out


## Плотность экспоненциального тумана (1/м) для видимости V: σ = 3.912 / V, смешение с «ясно» по доле amount.
static func density(state: Dictionary) -> float:
	var a := clampf(float(state.get("amount", 0.0)), 0.0, 1.0)
	var v := maxf(float(state.get("visibility", VIS_CLEAR)), 50.0)
	return a * 3.912 / v


## Доля «внутри слоя» для камеры на высоте y над водой: 1 - внутри, к 0 - выше верха (плавно на 30 % толщины).
static func inside(state: Dictionary, cam_y: float) -> float:
	var h := float(state.get("height", 0.0))
	if h <= 0.0:
		return 0.0
	return 1.0 - smoothstep(h * 0.85, h * 1.3 + 2.0, cam_y)
