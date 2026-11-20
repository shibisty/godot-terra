class_name WeatherModel
extends RefCounted
## WS3-WS4 (план погоды и облаков Terra): модель погоды - детерминированная цепь состояний во времени (как xrWorld
## / WM L0 Mariner): state_at(t) - чистая функция (зерно, воздушная масса, события, место, закрепления, t), её
## можно спросить на любой момент - прошлое и будущее. Это и делает возможными предвестники и прогноз.
## Основа - климат: сезон и широта (средняя температура, как StormFX.temperature Mariner), суточный ход (прогрев,
## перемешивание, ночное выхолаживание), медленный шум от зерна (давление, ветер, температура). Поверх - события со
## временем прихода t, силой intensity и направлением dir (откуда идёт система, °): вклад каждого - функция
## tau = t - t_прихода (раздел 2.1 плана): тёплый фронт, холодный фронт, внутримассовая гроза, режим хорошей
## погоды, радиационный туман, сильный ветер наверху, глубокий циклон.
## Облака (WS4, forecast_clouds) строятся и из того, что придёт через 6-48 ч: у каждого события - свои роды по
## этапам (Ci когти -> Cs с гало -> As -> Ns у тёплого фронта и т. д.). Вклады одного рода от разных источников
## сливаются в один слой (ключ рода - KEYS: постоянное зерно и место в небе), покрытие, толщина, фаза жизни и
## плотность меняются непрерывно, основание дрейфует плавно (у кучевых - уровень конденсации по температуре и точке
## росы) - без скачков. Слоёв - не больше 6 (как CloudLayers.MAX_LAYERS), верхних - не больше 3.
## Мокрость и снег рельефа (ground_at) - интеграл state_at по прошедшим часам грубым шагом от anchor, с кэшем.
## Без узлов и без ссылок на другие аддоны (род и вид слоёв - те же, что у CloudLayers «Облаков»).

const GROUND_DT := 0.25            ## ч, шаг интеграла мокрости и снега
const MAX_LAYERS := 6
const MAX_HIGH := 3
const SIGMA_CLEAR := 3.912 / 40000.0    ## ослабление «обычного» воздуха (видимость 40 км): туман сцены - для него

## Ключ слоя -> [род, вид]. Один ключ - один слой неба (свои зерно и место), вклады источников сливаются.
const KEYS := {
	"Ci_unc": ["Ci", "uncinus"], "Ci": ["Ci", "fibratus"], "Cs": ["Cs", "nebulosus"],
	"Ac": ["Ac", "stratiformis"], "Ac_cas": ["Ac", "castellanus"], "Ac_len": ["Ac", "lenticularis"],
	"As": ["As", "translucidus"], "Ns": ["Ns", ""], "Sc": ["Sc", "stratiformis"], "St": ["St", "nebulosus"],
	"St_fra": ["St", "fractus"], "Cu": ["Cu", "humilis"], "Cb": ["Cb", "capillatus"],
}
const KEY_ORDER := ["Ci_unc", "Ci", "Cs", "Ac", "Ac_cas", "Ac_len", "As", "Ns", "Sc", "St", "St_fra", "Cu", "Cb"]
const TIER := {"Ci": "high", "Cc": "high", "Cs": "high", "Ac": "mid", "As": "mid", "Ns": "low", "Sc": "low",
	"St": "low", "Cu": "vertical", "Cb": "vertical"}
## Непрозрачность рода для света (доля прямого света, которую слой гасит при сплошном покрытии).
const OPACITY := {"Ci": 0.25, "Cc": 0.4, "Cs": 0.45, "Ac": 0.6, "As": 0.85, "Ns": 1.0, "Sc": 0.8, "St": 0.9,
	"Cu": 0.75, "Cb": 0.6}
## As: оптика (ослабление 1/км у CloudLayers: translucidus 2.2, opacus 9) - плотность слоя пересчитывается так,
## чтобы ослабление шло непрерывно и при смене вида.
const AS_SIGMA := {"translucidus": 2.2, "opacus": 9.0}

## События: тип -> название, направление по умолчанию (откуда, °).
const EVENT_TYPES := {
	"warm_front": {"ru": "Тёплый фронт", "dir": 225.0},
	"cold_front": {"ru": "Холодный фронт", "dir": 290.0},
	"thunderstorm": {"ru": "Гроза (внутримассовая)", "dir": 260.0},
	"fair": {"ru": "Хорошая погода", "dir": 0.0},
	"fog": {"ru": "Радиационный туман", "dir": 0.0},
	"wind_aloft": {"ru": "Сильный ветер наверху", "dir": 270.0},
	"low": {"ru": "Глубокий циклон", "dir": 230.0},
}
## Воздушная масса по умолчанию: temp - поправка температуры (°C), dep - дефицит точки росы за сутки (°C), wind -
## ветер у земли (м/с), wind_dir - откуда (°), aloft / aloft_dir - ветер высоты (м/с, °), vis - видимость чистого
## воздуха (м), amp - суточный ход температуры в ясный день (°C), pressure - поправка давления (гПа).
const AIRMASS := {"temp": 0.0, "dep": 7.0, "wind": 4.0, "wind_dir": 240.0, "aloft": 20.0, "aloft_dir": 265.0,
	"vis": 40000.0, "amp": 5.0, "pressure": 0.0}
## Величины, которые можно закрепить вручную (overrides): ключ состояния.
const PINNABLE := ["pressure", "temp", "dew", "rh", "wind", "wind_dir", "gust", "wind_aloft", "wind_aloft_dir", "precip",
	"precip_kind", "visibility", "fog", "lightning", "wetness", "snow", "puddle", "bloom"]

var seed := 1
var latitude := 35.36
var longitude := 138.73
var altitude := 0.0                 ## м: высота, для которой считается состояние (температура - по градиенту)
var airmass := {}
var events: Array = []              ## [{type, t (абсолютные часы), intensity, dir, dur, warm, from, to}]
var overrides := {}
var anchor := 0.0                   ## ч: от этого момента копятся мокрость и снег (до него - сухо, без снега)

var _am := {}
var _sgn := 1.0
var _g_start := NAN
var _g_wet := PackedFloat64Array()
var _g_swe := PackedFloat64Array()
var _g_pk := PackedFloat64Array()      ## 15.11: вода на земле, три класса грунта (плотный, средний, пористый) × (слой 0..1, возраст ч, цветение 0..1)


## Сбросить кэши (после правки любых настроек модели).
func invalidate() -> void:
	_g_start = NAN
	_g_wet = PackedFloat64Array()
	_g_swe = PackedFloat64Array()
	_g_pk = PackedFloat64Array()


## Воздушная масса с умолчаниями.
func airmass_full() -> Dictionary:
	var a := AIRMASS.duplicate()
	a.merge(airmass, true)
	return a


# ---------------- состояние ----------------

## Состояние погоды на момент t (абсолютные часы поясного времени, WeatherClock). Ключи:
## t, doy, hour (время суток), sun_elev (°), pressure (гПа), temp (°C), dew (°C), rh (0..1), wind (м/с, 10 м),
## wind_dir (откуда, °), gust (м/с), wind_aloft, wind_aloft_dir (ветер высоты ~9 км), wind_summit (м/с, ~3.7 км),
## beaufort, precip (мм/ч, водный эквивалент), precip_kind (none / rain / snow / hail), snow_frac (0..1), precip_conv
## (ливневая доля, мм/ч), visibility (м), vis_air (м, без приземного тумана), fog (0..1), fog_top (м над уровнем
## тумана), lightning (разрядов в минуту в ~30 км), cloud_layers (слои TerraSky + key), cover (0..1, для света),
## tiers {high, mid, low, vertical}, lcl (м, основание кучевых), coming ([{type, ru, in_h}] - что придёт в 48 ч),
## wetness, snow (0..1, рельеф), puddle (0..1, вода в низинах: копится от ливня, уходит медленнее плёнки), swe (мм, снег водой).
func state_at(t: float) -> Dictionary:
	var s := _eval(t)
	var g := ground_at(t)
	s["wetness"] = float(overrides.get("wetness", g["wetness"]))
	s["snow"] = float(overrides.get("snow", g["snow"]))
	var pk: Array = g["puddle_k"]
	if overrides.has("puddle") or overrides.has("bloom"):
		pk = pk.duplicate()
		for i in 3:
			var v: Vector3 = pk[i]
			if overrides.has("puddle"):
				v.x = float(overrides["puddle"])
			if overrides.has("bloom"):
				v.z = float(overrides["bloom"])
			pk[i] = v
	s["puddle_k"] = pk
	var mid: Vector3 = pk[1]
	s["puddle"] = mid.x
	s["puddle_age"] = mid.y
	s["puddle_bloom"] = mid.z
	s["swe"] = g["swe"]
	return s


## Облака-предвестники (WS4): слои только от событий, которые придут в (t, t + horizon] - система, которая
## придёт, уже над головой высоко или на горизонте. Те же слои входят в state_at(t)["cloud_layers"].
func forecast_clouds(t: float, horizon := 48.0) -> Array:
	return _eval(t, horizon)["cloud_layers"]


## Что придёт за horizon часов: [{type, ru, in_h, intensity}] по времени.
func coming(t: float, horizon := 48.0) -> Array:
	var out := []
	for ev in events:
		var ty := str(ev.get("type", ""))
		if ty == "fair":
			continue
		var dt := float(ev.get("t", 0.0)) - t
		if dt > 0.0 and dt <= horizon:
			out.append({"type": ty, "ru": str(EVENT_TYPES.get(ty, {}).get("ru", ty)), "in_h": dt,
				"intensity": float(ev.get("intensity", 1.0))})
	out.sort_custom(func(a, b): return float(a["in_h"]) < float(b["in_h"]))
	return out


## Основной расчёт. only_coming >= 0 - только облака событий, которые придут в ближайшие only_coming часов.
func _eval(t: float, only_coming := -1.0) -> Dictionary:
	_am = airmass_full()
	_sgn = 1.0 if latitude >= 0.0 else -1.0
	var d := WeatherClock.date_from_hours(t)
	var doy: int = d[1]
	var tod: float = d[2]
	var solar := WeatherClock.solar_time(tod, doy, longitude)
	var span := WeatherClock.day_span(doy, latitude)
	var elev := WeatherClock.sun_elevation(t, latitude, longitude)
	var noon_elev := 90.0 - absf(latitude - rad_to_deg(WeatherClock.declination(doy + 0.5)))
	var sunk := smoothstep(12.0, 45.0, noon_elev)
	# прогрев (кучевые): с восхода +2.5 ч, полный с +6 ч, гаснет к закату; перемешивание (ветер днём сильнее)
	var heat := 0.0
	var mix := 0.0
	if span.y - span.x > 6.0:
		heat = _bump(solar, span.x + 2.5, span.x + 6.0, span.y - 2.5, span.y - 0.3) * sunk
		mix = _bump(solar, span.x + 1.0, span.x + 4.0, span.y - 2.0, span.y + 1.0)
	# рассвет: туман копится с полуночи, гуще к восходу, тает к +3 ч
	var srel := solar if solar < 15.0 else solar - 24.0
	var dawn := _bump(srel, span.x - 6.0, span.x - 1.5, span.x + 1.0, span.x + 3.0)
	var season := -cos(TAU * (doy - 15.0) / 365.0) * _sgn       # +1 - середина лета полушария
	var e := {"dp": 0.0, "dT": 0.0, "ddep": 0.0, "du": 0.0, "dg": 0.0, "dua": 0.0, "precip": 0.0, "conv": 0.0,
		"light": 0.0, "fog": 0.0, "fog_top": 0.0, "supp": 0.0, "calm": 0.0, "hail": 0.0, "wind": [], "aloft": []}
	var cl := {}
	var ctx := {"heat": heat, "dawn": dawn, "solar": solar, "span": span}
	# базовый ветер (до событий): штиль - туман
	var u_base := float(_am["wind"]) * (1.0 + 0.35 * _noise(3, t / 30.0)) * lerpf(0.7, 1.2, mix)
	ctx["calm"] = 1.0 - smoothstep(1.5, 5.0, u_base)
	# события: сначала погода, затем режим хорошей погоды (его гасят пелены фронтов - supp)
	for pass_i in 2:
		for ev in events:
			var ty := str(ev.get("type", ""))
			if (ty == "fair") != (pass_i == 1):
				continue
			var tau := t - float(ev.get("t", 0.0))
			if only_coming >= 0.0 and (ty == "fair" or tau >= 0.0 or tau < -only_coming):
				continue
			if absf(tau) > 120.0 and ty != "fair":
				continue
			var I := clampf(float(ev.get("intensity", 1.0)), 0.0, 1.5)
			match ty:
				"warm_front":
					_ev_warm(tau, I, ev, cl, e)
				"cold_front":
					_ev_cold(tau, I, ev, cl, e, ctx)
				"thunderstorm":
					_ev_tstorm(tau, I, ev, cl, e)
				"fog":
					_ev_fog(tau, I, cl, e)
				"wind_aloft":
					_ev_aloft(tau, I, ev, cl, e)
				"low":
					_ev_low(tau, I, ev, cl, e)
				"fair":
					_ev_fair(t, I, ev, cl, e, ctx)
	# облачность для света (до температуры: облака гасят суточный ход)
	var cover := _cover_estimate(cl)
	# температура: средняя по широте и сезону (как Mariner) + масса + шум + суточный ход + события, градиент по высоте
	var t_mean := 27.0 - 0.45 * absf(latitude) + season * clampf(absf(latitude) * 0.28, 0.0, 14.0)
	var t_day := t_mean + float(_am["temp"]) + 2.0 * _noise(2, t / 72.0) + float(e["dT"]) - 0.0065 * altitude
	var amp := float(_am["amp"]) * (1.0 - 0.7 * cover) * (1.0 - 0.35 * smoothstep(3.0, 12.0, u_base)) * lerpf(0.5, 1.0, sunk)
	var temp := t_day + amp * _diurnal(solar, span)
	var dep := maxf(float(_am["dep"]) + float(e["ddep"]) + 1.0 * _noise(7, t / 40.0), 0.3)
	var dew := t_day - dep
	temp = float(_ov("temp", temp))
	dew = minf(float(_ov("dew", dew)), temp)
	if overrides.has("rh"):
		dew = dew_for_rh(temp, float(overrides["rh"]))     # панель погоды: влажность вручную (точка росы - по ней)
	var rh := _es(dew) / _es(temp)
	var lcl := clampf(125.0 * (temp - dew), 450.0, 2600.0) + altitude
	# давление: 1013 + масса + медленный шум + полусуточный прилив + события
	var pressure := 1013.0 + float(_am["pressure"]) + 5.0 * _noise(1, t / 60.0) + 0.6 * cos(TAU * (solar - 10.0) / 12.0) + float(e["dp"])
	pressure = float(_ov("pressure", pressure))
	# ветер у земли: база (направление - масса + шум) и вклады событий (взвешенное смешение направлений)
	var d0 := float(_am["wind_dir"]) + 35.0 * _noise(4, t / 40.0)
	var wdir := _blend_dir(d0, e["wind"])
	var u := maxf(u_base * (1.0 - float(e["calm"])) + float(e["du"]), 0.0)
	u = maxf(float(_ov("wind", u)), 0.0)
	wdir = fposmod(float(_ov("wind_dir", wdir)), 360.0)
	var u0 := maxf(u_base * (1.0 - float(e["calm"])), 0.0)
	var gust := maxf(u0 * (1.25 + 0.3 * heat) + 0.8 + 1.1 * maxf(float(e["du"]), 0.0) + float(e["dg"]), u)
	gust = maxf(float(_ov("gust", gust)), u)
	# ветер высоты (~9 км): западный перенос, зимой сильнее
	var ua := float(_am["aloft"]) * (1.0 + 0.25 * _noise(5, t / 50.0)) + 8.0 * maxf(-season, 0.0) + float(e["dua"])
	var adir := _blend_dir(float(_am["aloft_dir"]) + 20.0 * _noise(8, t / 45.0), e["aloft"])
	ua = maxf(float(_ov("wind_aloft", ua)), 0.0)
	adir = fposmod(float(_ov("wind_aloft_dir", adir)), 360.0)
	# осадки: обложные + ливневые; вид - по температуре влажного термометра (снег, град из ливня под Cb)
	var conv := float(e["conv"])
	var precip := maxf(float(e["precip"]) + conv, 0.0)
	precip = maxf(float(_ov("precip", precip)), 0.0)
	var tw := temp - (temp - dew) / 3.0
	var snow_frac := 1.0 - smoothstep(0.0, 2.0, tw)
	var kind := "none"
	if precip > 0.02:
		kind = "snow" if snow_frac > 0.5 else "rain"
		if kind == "rain" and conv > 5.0 and float(e["hail"]) > 0.5 and temp > 4.0:
			kind = "hail"
	kind = str(_ov("precip_kind", kind))
	if kind == "snow":
		snow_frac = maxf(snow_frac, 0.51)
	elif kind == "rain" or kind == "hail":
		snow_frac = minf(snow_frac, 0.49)
	# туман и видимость (Кошмидер: σ = 3.912 / V): дымка по влажности, осадки, приземный туман
	var fog := clampf(float(_ov("fog", e["fog"])), 0.0, 1.0)
	var v_air := float(_am["vis"]) * (1.0 - 0.55 * smoothstep(0.65, 0.97, rh))
	var sig_air := 3.912 / maxf(v_air, 100.0)
	var p_rain := precip * (1.0 - snow_frac)
	var p_snow := precip * snow_frac
	sig_air += 3.912 * pow(p_rain, 0.65) / 12000.0 + 3.912 * pow(p_snow, 0.7) / 2500.0
	var sig := sig_air + 3.912 * pow(fog, 1.5) / 150.0
	var vis := clampf(float(_ov("visibility", 3.912 / sig)), 50.0, 100000.0)
	# облака: основание кучевых - уровень конденсации; ветер слоя - по высоте между ветром у земли и наверху
	var wind := {"u": u, "dir": wdir, "ua": ua, "adir": adir}
	var picked := _layers(cl, lcl, wind)
	var layers: Array = picked[0]
	var s := {"t": t, "doy": doy, "hour": tod, "sun_elev": elev, "pressure": pressure, "temp": temp, "dew": dew,
		"rh": clampf(rh, 0.0, 1.0), "wind": u, "wind_dir": wdir, "gust": gust, "wind_aloft": ua, "wind_aloft_dir": adir,
		"wind_summit": _wind_at(3700.0, wind)[0], "beaufort": beaufort_for(u), "precip": precip, "precip_kind": kind,
		"snow_frac": snow_frac, "precip_conv": conv, "visibility": vis, "vis_air": 3.912 / sig_air, "fog": fog,
		"fog_top": float(e["fog_top"]) if fog > 0.0 else 0.0, "lightning": maxf(float(_ov("lightning", e["light"])), 0.0),
		"cloud_layers": layers, "cover": cover, "tiers": picked[1], "lcl": lcl, "heat": heat,
		"coming": coming(t)}
	return s


## Закреплённое значение (overrides) или своё.
func _ov(key: String, v: Variant) -> Variant:
	return overrides[key] if overrides.has(key) else v


## Баллы Бофорта по ветру 10 м (как TerraOcean.beaufort_for_speed).
static func beaufort_for(mps: float) -> float:
	return pow(maxf(mps, 0.0) / 0.836, 2.0 / 3.0)


## Точка росы, °C, при температуре tc и относительной влажности rh 0..1 (обратная к Магнусу).
static func dew_for_rh(tc: float, rh: float) -> float:
	var g := log(clampf(rh, 0.01, 1.0)) + 17.62 * tc / (243.12 + tc)
	return minf(243.12 * g / (17.62 - g), tc)


## Давление насыщенного пара, гПа (Магнус).
static func _es(tc: float) -> float:
	return 6.112 * exp(17.62 * tc / (243.12 + tc))


## Суточный ход температуры -1..1: минимум на восходе, максимум в 14:30 солнечного, ночью - плавно вниз.
static func _diurnal(solar: float, span: Vector2) -> float:
	var hmin := span.x
	var hmax := 14.5
	if span.y - span.x < 2.0 or span.y - span.x > 22.0:
		return 0.0
	var h := solar
	if h >= hmin and h <= hmax:
		return -cos(PI * (h - hmin) / (hmax - hmin))
	var hh := h if h > hmax else h + 24.0
	return cos(PI * (hh - hmax) / (hmin + 24.0 - hmax))


static func _bump(x: float, a: float, b: float, c: float, d: float) -> float:
	return smoothstep(a, b, x) * (1.0 - smoothstep(c, d, x))


static func _ss(a: float, b: float, x: float) -> float:
	return smoothstep(a, b, x)


static func _lerp_deg(a: float, b: float, w: float) -> float:
	return fposmod(rad_to_deg(lerp_angle(deg_to_rad(a), deg_to_rad(b), clampf(w, 0.0, 1.0))), 360.0)


## Направление «откуда» по базе d0 и вкладам событий [[вес 0..1, направление]] - смешение векторов.
static func _blend_dir(d0: float, parts: Array) -> float:
	var ws := 0.0
	var ev := Vector2.ZERO
	for p in parts:
		var w := float(p[0])
		if w <= 0.0:
			continue
		var a := deg_to_rad(float(p[1]))
		ev += Vector2(sin(a), cos(a)) * w
		ws += w
	var a0 := deg_to_rad(d0)
	var v := Vector2(sin(a0), cos(a0))
	if ws > 0.0:
		v = v.lerp(ev / ws, clampf(ws, 0.0, 1.0))
	if v.length() < 1e-6:
		return fposmod(d0, 360.0)
	return fposmod(rad_to_deg(atan2(v.x, v.y)), 360.0)


# ---------------- шум от зерна ----------------

static func _hash(a: int, b: int) -> float:
	var h := (a * 374761393 + b * 668265263) & 0xFFFFFFFF
	h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
	h = h ^ (h >> 16)
	return float(h & 0xFFFFFF) / 16777215.0


## Плавный шум -1..1 по времени (канал ch, x - время в «периодах»).
func _noise(ch: int, x: float) -> float:
	var i := floori(x)
	var f := x - i
	var a := _hash(seed * 131 + ch * 7919, i)
	var b := _hash(seed * 131 + ch * 7919, i + 1)
	var w := f * f * f * (f * (f * 6.0 - 15.0) + 10.0)
	return lerpf(a, b, w) * 2.0 - 1.0


# ---------------- события ----------------

## Вклад облака в слой ключа key: покрытие cov, основание base (< 0 - уровень конденсации), толщина, фаза жизни,
## плотность, непрозрачность (As), вымя (Cb).
static func _add(cl: Dictionary, key: String, cov: float, base: float, thick: float, life := 0.0, dens := 1.0,
		opac := 0.0, mamm := false) -> void:
	if cov * dens <= 0.0005:
		return
	cov = clampf(cov, 0.0, 1.0)
	if not cl.has(key):
		cl[key] = {"clear": 1.0, "w": 0.0, "base": 0.0, "lcl_w": 0.0, "thick": 0.0, "life": 0.0, "life_w": 0.0,
			"dens": 0.0, "opac": 0.0, "mamm": false}
	var a: Dictionary = cl[key]
	a["clear"] = float(a["clear"]) * (1.0 - cov)
	a["w"] = float(a["w"]) + cov
	if base < 0.0:
		a["lcl_w"] = float(a["lcl_w"]) + cov
	else:
		a["base"] = float(a["base"]) + base * cov
	a["thick"] = float(a["thick"]) + thick * cov
	var lw := cov * dens * maxf(life, 0.05)
	a["life"] = float(a["life"]) + life * lw
	a["life_w"] = float(a.get("life_w", 0.0)) + lw
	a["dens"] = float(a["dens"]) + dens * cov
	a["opac"] = float(a["opac"]) + opac * cov
	a["mamm"] = bool(a["mamm"]) or mamm


## Тёплый фронт: Ci когти (48-12 ч) -> пелена Cs с гало (~12 ч) -> As просвечивающие -> непросвечивающие («матовое
## солнце», ~6 ч) -> основание ниже, Ns и обложной дождь (0); ветер против часовой (в южном полушарии - по), давление
## падает; после - тёплый сектор (Sc, морось, теплее). dur - часы дождя, warm 0..1 - тёплый сектор.
func _ev_warm(tau: float, I: float, ev: Dictionary, cl: Dictionary, e: Dictionary) -> void:
	var dur := float(ev.get("dur", 7.0))
	var warm := float(ev.get("warm", 1.0))
	var D := float(ev.get("dir", 225.0))
	var s := _sgn
	var I2 := clampf(0.6 + 0.4 * I, 0.0, 1.0)
	_add(cl, "Ci_unc", 0.42 * I2 * _bump(tau, -50.0, -38.0, -16.0, -9.0), lerpf(9600.0, 8600.0, _ss(-50.0, -12.0, tau)), 450.0,
		0.0, 1.5)
	_add(cl, "Cs", 0.97 * I2 * _bump(tau, -30.0, -15.0, -6.0, -2.5), lerpf(8800.0, 7000.0, _ss(-30.0, -6.0, tau)),
		lerpf(800.0, 1300.0, _ss(-30.0, -6.0, tau)))
	_add(cl, "As", I2 * _bump(tau, -14.0, -8.0, 1.0, 4.0), lerpf(4800.0, 2400.0, _ss(-14.0, -1.0, tau)),
		lerpf(1200.0, 2500.0, _ss(-14.0, -2.0, tau)), 0.0, 1.0, _ss(-7.0, -1.0, tau))
	_add(cl, "Ns", minf(0.85 + 0.3 * I, 1.0) * _bump(tau, -3.5, -0.8, dur, dur + 3.0),
		lerpf(1600.0, 650.0, _ss(-3.5, 0.5, tau)), lerpf(3000.0, 4200.0, minf(I, 1.0)))
	_add(cl, "St_fra", 0.45 * _bump(tau, -1.5, 0.0, dur - 0.5, dur + 1.5), lerpf(350.0, 250.0, _ss(-1.5, 0.5, tau)), 250.0)
	_add(cl, "Sc", 0.65 * warm * _bump(tau, dur - 1.0, dur + 1.5, dur + 8.0, dur + 16.0), 900.0, 700.0)
	e["precip"] += 3.5 * I * _bump(tau, -2.0, 0.3, dur - 1.0, dur + 1.5) + 0.15 * warm * _bump(tau, dur, dur + 2.0, dur + 6.0, dur + 9.0)
	e["dp"] += -11.0 * I * _bump(tau, -30.0, 0.0, dur + 6.0, dur + 40.0)
	var wb := _bump(tau, -14.0, -2.0, dur - 1.0, dur + 6.0)
	e["du"] += 5.0 * I * wb
	e["dg"] += 3.0 * I * wb
	(e["wind"] as Array).append([_bump(tau, -18.0, -6.0, dur + 6.0, dur + 18.0), _lerp_deg(D - 80.0 * s, D - 10.0 * s, _ss(-0.5, dur, tau))])
	(e["aloft"] as Array).append([0.8 * _bump(tau, -36.0, -18.0, dur, dur + 12.0), D])
	e["dua"] += 8.0 * I * _bump(tau, -30.0, -12.0, 0.0, dur + 6.0)
	e["dT"] += 3.5 * I * warm * _bump(tau, -1.0, dur + 1.0, dur + 18.0, dur + 48.0) - 1.5 * I * _bump(tau, -2.0, 0.0, dur - 1.0, dur + 1.0)
	e["ddep"] += -6.5 * _bump(tau, -10.0, -1.0, dur, dur + 4.0) - 2.5 * warm * _bump(tau, dur, dur + 3.0, dur + 12.0, dur + 24.0)
	e["supp"] = maxf(float(e["supp"]), _bump(tau, -16.0, -8.0, dur + 1.0, dur + 4.0))


## Холодный фронт: Ac castellanus (14-4 ч), кучевые растут до congestus, Cb capillatus с наковальней (за 1-2 ч),
## перед дождём - шквал (пик порывов, ветер поворачивает по часовой), ливень, гроза, давление скачком вверх, холодно;
## после - прояснение и кучевые в холодном воздухе (днём).
func _ev_cold(tau: float, I: float, ev: Dictionary, cl: Dictionary, e: Dictionary, ctx: Dictionary) -> void:
	var D := float(ev.get("dir", 290.0))
	var s := _sgn
	var I2 := clampf(0.6 + 0.4 * I, 0.0, 1.0)
	var heat := float(ctx["heat"])
	_add(cl, "Ac_cas", 0.3 * I2 * _bump(tau, -14.0, -10.0, -6.0, -3.5), 3700.0, 1500.0)
	_add(cl, "Cu", (0.25 + 0.2 * minf(I, 1.0)) * _bump(tau, -9.0, -6.0, -1.2, 0.3), -1.0, 8000.0,
		lerpf(0.2, 0.88, _ss(-8.0, -2.2, tau)))
	var post := _bump(tau, 2.5, 5.0, 16.0, 24.0)
	_add(cl, "Cu", 0.35 * post * lerpf(0.15, 1.0, heat), -1.0, 5000.0, 0.32 + 0.16 * heat)
	_add(cl, "Cb", 0.35 + 0.3 * minf(I, 1.0), -1.0, 9000.0 + 2500.0 * minf(I, 1.0),
		_ss(-3.0, -0.9, tau) * (1.0 - 0.4 * _ss(0.5, 3.0, tau)), _bump(tau, -3.0, -1.6, 0.6, 3.0), 0.0, true)
	_add(cl, "Ci", 0.35 * I * _bump(tau, -4.0, -1.5, 1.0, 4.0), 9500.0, 500.0)
	_add(cl, "Ns", 0.85 * I2 * _bump(tau, -1.3, 0.5, 1.0, 3.0), 700.0, 3500.0)
	e["du"] += 6.0 * I * _bump(tau, -0.5, -0.2, 0.5, 2.5) + 2.0 * I * post
	e["dg"] += 8.0 * I * _bump(tau, -0.45, -0.15, 0.05, 0.6) + 3.0 * I * post
	(e["wind"] as Array).append([_bump(tau, -16.0, -8.0, 12.0, 30.0), _lerp_deg(D - 65.0 * s, D + 25.0 * s, _ss(-0.3, 0.3, tau))])
	(e["aloft"] as Array).append([0.6 * _bump(tau, -18.0, -8.0, 6.0, 18.0), D - 20.0 * s])
	e["conv"] += I * (16.0 * _bump(tau, -0.12, 0.05, 0.35, 0.9) + 3.0 * _bump(tau, -0.12, 0.3, 1.0, 2.5)) + 0.25 * I * post * heat
	e["hail"] = maxf(float(e["hail"]), smoothstep(0.5, 0.8, I) * _bump(tau, -0.05, 0.02, 0.15, 0.25))
	e["light"] += 6.0 * I * _bump(tau, -1.5, -0.6, 0.6, 1.5)
	e["dp"] += -5.0 * I * _bump(tau, -18.0, -0.01, 0.0, 4.0) + 7.0 * I * _bump(tau, 0.0, 6.0, 24.0, 72.0)
	e["dT"] += -7.0 * I * _bump(tau, -0.2, 1.5, 30.0, 72.0) + 1.5 * I * _bump(tau, -14.0, -6.0, -0.5, 0.0)
	e["ddep"] += -1.0 * _bump(tau, -14.0, -6.0, -0.5, 0.5) - 4.0 * _bump(tau, -0.8, 0.6, 1.5, 3.5) + 4.0 * _bump(tau, 1.0, 6.0, 30.0, 72.0)
	e["supp"] = maxf(float(e["supp"]), _bump(tau, -2.5, -1.0, 2.0, 3.5))


## Внутримассовая гроза (t - пик ливня, обычно 15-18 ч): утром Ac castellanus / floccus, кучевые растут быстрее
## обычного (к полудню congestus), Cb с наковальней и вымем, ливень, гроза, порыв оттока, после - остатки наковальни.
func _ev_tstorm(tau: float, I: float, ev: Dictionary, cl: Dictionary, e: Dictionary) -> void:
	var D := float(ev.get("dir", _am.get("aloft_dir", 260.0)))
	var I2 := clampf(0.6 + 0.4 * I, 0.0, 1.0)
	var Ic := minf(I, 1.0)
	_add(cl, "Ac_cas", 0.28 * I2 * _bump(tau, -11.0, -9.0, -6.0, -4.0), 3800.0, 1400.0)
	_add(cl, "Cu", (0.28 + 0.22 * Ic) * _bump(tau, -8.5, -6.5, -2.5, 0.5), -1.0, 8000.0, lerpf(0.12, 0.88, _ss(-8.0, -3.5, tau)))
	_add(cl, "Cb", 0.3 + 0.3 * Ic, -1.0, 9500.0 + 2000.0 * Ic, _ss(-3.0, -0.6, tau) * (1.0 - 0.45 * _ss(1.0, 4.0, tau)),
		_bump(tau, -3.0, -1.5, 1.8, 4.5), 0.0, true)
	_add(cl, "Ci", 0.4 * I * _bump(tau, -1.5, 1.5, 4.0, 8.0), 9400.0, 600.0)
	_add(cl, "Sc", 0.5 * Ic * _bump(tau, -0.8, 0.3, 1.0, 2.5), 800.0, 900.0)
	e["conv"] += 12.0 * I * _bump(tau, -0.4, 0.0, 0.6, 1.6)
	e["hail"] = maxf(float(e["hail"]), smoothstep(0.6, 0.9, I) * _bump(tau, -0.2, -0.12, 0.05, 0.15))
	e["light"] += 5.0 * I * _bump(tau, -1.5, -0.5, 1.0, 2.2)
	e["dg"] += 10.0 * I * _bump(tau, -0.5, -0.2, 0.2, 0.8)
	e["du"] += 4.0 * I * _bump(tau, -0.5, -0.2, 0.3, 1.2)
	(e["wind"] as Array).append([0.7 * _bump(tau, -0.5, -0.2, 0.5, 1.5), D])
	e["dT"] += 2.0 * I * _bump(tau, -14.0, -8.0, 0.0, 2.0) - 5.0 * I * _bump(tau, -0.3, 0.3, 2.0, 6.0)
	e["ddep"] += -1.5 * _bump(tau, -16.0, -10.0, 2.0, 6.0) - 3.0 * _bump(tau, -0.9, 0.5, 1.5, 3.5)
	e["dp"] += 1.5 * I * _bump(tau, -0.3, 0.2, 1.0, 3.0)
	# башня забирает прогрев: мелкие кучевые вокруг гаснут под наковальней и в оттоке
	e["supp"] = maxf(float(e["supp"]), _bump(tau, -3.0, -1.0, 2.0, 4.0))


## Хорошая погода (режим на [from, to] часов от t события; без них - всегда): Cu humilis днём от прогрева, к вечеру
## распадаются, ночью ясно, немного Ci; утром в штиль - туман и St в низинах. Пелены фронтов гасят (supp).
func _ev_fair(t: float, I: float, ev: Dictionary, cl: Dictionary, e: Dictionary, ctx: Dictionary) -> void:
	var t0 := float(ev.get("t", 0.0))
	var w := 1.0
	if ev.has("from"):
		w *= smoothstep(t0 + float(ev["from"]) - 3.0, t0 + float(ev["from"]), t)
	if ev.has("to"):
		w *= 1.0 - smoothstep(t0 + float(ev["to"]), t0 + float(ev["to"]) + 3.0, t)
	var k := I * w * (1.0 - float(e["supp"]))
	var c := float(ctx["heat"])
	_add(cl, "Cu", 0.4 * k * pow(c, 1.3), -1.0, 6000.0, 0.08 + 0.14 * c)
	_add(cl, "Ci", 0.22 * k * (0.55 + 0.45 * _noise(6, t / 10.0)), 9000.0, 400.0)
	var fog := 0.35 * I * w * pow(1.0 - float(e["supp"]), 2.0) * float(ctx["dawn"]) * float(ctx["calm"])
	if fog > 0.0:
		e["fog"] = maxf(float(e["fog"]), fog)
		e["fog_top"] = maxf(float(e["fog_top"]), 60.0 + 120.0 * fog)
		var span: Vector2 = ctx["span"]
		var srel := float(ctx["solar"]) if float(ctx["solar"]) < 15.0 else float(ctx["solar"]) - 24.0
		_add(cl, "St", 0.6 * fog, lerpf(20.0, 220.0, _ss(span.x + 0.5, span.x + 3.0, srel)), 140.0)


## Радиационный туман (t - гуще всего, около восхода): ясная тихая ночь, туман с полуночи, к +1-3 ч поднимается в St
## и тает.
func _ev_fog(tau: float, I: float, cl: Dictionary, e: Dictionary) -> void:
	var fog := clampf(I, 0.0, 1.0) * _bump(tau, -6.0, -2.0, 0.8, 3.0)
	var lift := _ss(0.8, 3.0, tau)
	e["fog"] = maxf(float(e["fog"]), fog)
	e["fog_top"] = maxf(float(e["fog_top"]), (60.0 + 160.0 * fog) if fog > 0.0 else 0.0)
	e["calm"] = maxf(float(e["calm"]), 0.8 * _bump(tau, -8.0, -4.0, 1.0, 3.0))
	e["ddep"] += -4.0 * _bump(tau, -8.0, -3.0, 1.0, 3.5)
	e["dT"] += -1.5 * I * _bump(tau, -6.0, -2.0, 0.0, 2.0)
	_add(cl, "St", minf(I, 1.0) * _bump(tau, -5.0, -2.0, 1.5, 4.5), lerpf(0.0, 280.0, lift), lerpf(180.0, 260.0, lift))


## Сильный ветер наверху (t - пик): лентикулярные Ac за 6-12 ч, полосы Ci, ветер на вершинах; давление чуть падает.
func _ev_aloft(tau: float, I: float, ev: Dictionary, cl: Dictionary, e: Dictionary) -> void:
	var D := float(ev.get("dir", 270.0))
	var b := _bump(tau, -16.0, -6.0, 4.0, 12.0)
	e["dua"] += 26.0 * I * b
	(e["aloft"] as Array).append([b, D])
	_add(cl, "Ac_len", 0.42 * I * _bump(tau, -12.0, -6.0, 3.0, 8.0), 4300.0, 700.0)
	_add(cl, "Ci", 0.3 * I * _bump(tau, -14.0, -8.0, 4.0, 10.0), 9500.0, 400.0)
	var sb := _bump(tau, -6.0, -1.0, 2.0, 6.0)
	e["du"] += 3.0 * I * sb
	e["dg"] += 5.0 * I * sb
	e["dp"] += -3.0 * I * _bump(tau, -18.0, 0.0, 3.0, 18.0)


## Глубокий циклон (t - центр ближе всего): давление ямой (до -30 гПа), шторм, ветер поворачивает, Ns и дождь.
func _ev_low(tau: float, I: float, ev: Dictionary, cl: Dictionary, e: Dictionary) -> void:
	var D := float(ev.get("dir", 230.0))
	var s := _sgn
	var g := exp(-pow(tau / 9.0, 2.0))
	var gw := exp(-pow(tau / 7.0, 2.0))
	e["dp"] += -30.0 * I * g
	e["du"] += 15.0 * I * gw
	e["dg"] += 12.0 * I * gw
	e["dua"] += 10.0 * I * g
	(e["wind"] as Array).append([exp(-pow(tau / 14.0, 2.0)), _lerp_deg(D - 90.0 * s, D + 60.0 * s, _ss(-6.0, 6.0, tau))])
	_add(cl, "Ns", minf(I, 1.0) * _bump(tau, -5.0, -2.0, 4.0, 8.0), 550.0, 4500.0)
	_add(cl, "Sc", 0.7 * minf(I, 1.0) * _bump(tau, 4.0, 7.0, 14.0, 22.0), 800.0, 800.0)
	_add(cl, "St_fra", 0.5 * minf(I, 1.0) * _bump(tau, -4.0, -1.0, 3.0, 6.0), 280.0, 250.0)
	e["precip"] += 6.0 * I * _bump(tau, -4.0, -1.0, 3.0, 7.0)
	e["ddep"] += -5.0 * _bump(tau, -6.0, -2.0, 4.0, 8.0)


# ---------------- облака: слияние и выбор слоёв ----------------

## Ветер на высоте z (м): [скорость, откуда] - между ветром у земли (градиентный - x1.6, правее на 20°) и ветром
## высоты (~9 км).
func _wind_at(z: float, w: Dictionary) -> Array:
	var f := smoothstep(300.0, 9000.0, z)
	var sp := lerpf(float(w["u"]) * 1.6 + 2.0, float(w["ua"]), f)
	var dr := _lerp_deg(float(w["dir"]) + 20.0 * _sgn, float(w["adir"]), f)
	return [sp, dr]


## Слои неба из вкладов: [слои по KEY_ORDER (до 6, верхних до 3), {high, mid, low, vertical}].
func _layers(cl: Dictionary, lcl: float, wind: Dictionary) -> Array:
	var cands := []
	var tiers := {"high": 1.0, "mid": 1.0, "low": 1.0, "vertical": 1.0}
	for key in KEY_ORDER:
		if not cl.has(key):
			continue
		var a: Dictionary = cl[key]
		var w := maxf(float(a["w"]), 1e-6)
		var cov := 1.0 - float(a["clear"])
		var dens := float(a["dens"]) / w
		if key != "Cb":
			dens *= smoothstep(0.0, 0.08, cov)          # новый слой проявляется (клетки не выскакивают сразу плотными)
		var pres := cov * minf(dens, 1.0)
		if pres < 0.002:
			continue
		var genus: String = KEYS[key][0]
		var tr: String = TIER[genus]
		tiers[tr] = float(tiers[tr]) * (1.0 - pres)
		cands.append({"key": key, "pres": pres, "cov": cov, "dens": dens, "a": a, "w": w, "high": tr == "high"})
	cands.sort_custom(func(x, y): return float(x["pres"]) > float(y["pres"]))
	var picked := {}
	var n_high := 0
	for c in cands:
		if picked.size() >= MAX_LAYERS:
			break
		if bool(c["high"]):
			if n_high >= MAX_HIGH:
				continue
			n_high += 1
		picked[c["key"]] = c
	var out := []
	for key in KEY_ORDER:
		if not picked.has(key):
			continue
		var c: Dictionary = picked[key]
		var a: Dictionary = c["a"]
		var w := float(c["w"])
		var genus: String = KEYS[key][0]
		var species: String = KEYS[key][1]
		var base := (float(a["base"]) + lcl * float(a["lcl_w"])) / w
		var thick := float(a["thick"]) / w
		var life := float(a["life"]) / maxf(float(a.get("life_w", 0.0)), 1e-9)
		var dens := float(c["dens"])
		if genus == "As":
			# непрозрачность 0..1 -> ослабление 1.4..9.5 1/км; вид - по ослаблению (translucidus / opacus)
			var o := float(a["opac"]) / w
			var sig := 1.4 + 8.1 * o * o
			species = "translucidus" if sig < 4.4 else "opacus"
			dens *= sig / float(AS_SIGMA[species])
		elif genus == "Cu":
			species = "humilis" if life < 0.3 else ("mediocris" if life < 0.6 else "congestus")
		elif genus != "Cb":
			life = 0.5
		var wl := _wind_at(base + minf(thick, 2000.0) * 0.5, wind)
		out.append({"key": key, "genus": genus, "species": species, "coverage": clampf(float(c["cov"]), 0.0, 1.0),
			"base": base, "thickness": thick, "density": clampf(dens, 0.0, 4.0), "wind_dir": wl[1],
			"wind_speed": wl[0], "seed": key_seed(key), "life": clampf(life, 0.0, 1.0), "mammatus": bool(a["mamm"])})
	var tout := {}
	for k in tiers:
		tout[k] = 1.0 - float(tiers[k])
	return [out, tout]


## Постоянное зерно слоя ключа key (узор облаков не прыгает при смене состава слоёв).
func key_seed(key: String) -> int:
	return 1 + int(_hash(seed * 977 + 13, KEY_ORDER.find(key) + 1) * 89.0)


## Доля прямого света, которую гасят облака (0..1), по вкладам.
func _cover_estimate(cl: Dictionary) -> float:
	var clear := 1.0
	for key in cl:
		var a: Dictionary = cl[key]
		var w := maxf(float(a["w"]), 1e-6)
		var cov := 1.0 - float(a["clear"])
		var genus: String = KEYS[key][0]
		var op := float(OPACITY[genus])
		if genus == "As":
			op = lerpf(0.55, 0.97, float(a["opac"]) / w)
		elif genus == "Cb":
			op *= minf(float(a["dens"]) / w, 1.0)
		clear *= 1.0 - clampf(cov * op, 0.0, 1.0)
	return 1.0 - clear


## Ослабление слоя относительно обычного для рода (As - по виду): для проверок непрерывности.
static func layer_sigma(l: Dictionary) -> float:
	var k := 1.0
	if str(l.get("genus", "")) == "As":
		k = float(AS_SIGMA.get(str(l.get("species", "translucidus")), 2.2)) / 2.2
	return float(l.get("density", 1.0)) * k


# ---------------- мокрость и снег (интеграл) ----------------

## Мокрость и снег рельефа на момент t: {wetness 0..1, snow 0..1, swe мм}. Интеграл state_at от anchor шагом
## GROUND_DT (кэш узлов; между узлами - линейно): дождь мочит, солнце, ветер и тепло сушат; снег копится в мороз
## при осадках и тает в тепло (градусо-часы, солнце, дождь по снегу). Детерминирован: тот же t - то же значение.
func ground_at(t: float) -> Dictionary:
	if is_nan(_g_start) or _g_start != anchor:
		_g_start = anchor
		_g_wet = PackedFloat64Array([0.0])
		_g_swe = PackedFloat64Array([0.0])
		_g_pk = PackedFloat64Array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
	if t <= anchor:
		return _ground_zero()
	var k := (t - anchor) / GROUND_DT
	var k1 := ceili(k)
	if k1 > 200000:
		return _ground_zero()
	while _g_wet.size() <= k1:
		_ground_step()
	var k0 := floori(k)
	var f := k - k0
	var wet := lerpf(_g_wet[k0], _g_wet[k1], f)
	var swe := lerpf(_g_swe[k0], _g_swe[k1], f)
	var pk := []
	for c in 3:
		var a0 := k0 * 9 + c * 3
		var a1 := k1 * 9 + c * 3
		pk.append(Vector3(clampf(lerpf(_g_pk[a0], _g_pk[a1], f), 0.0, 1.0), maxf(lerpf(_g_pk[a0 + 1], _g_pk[a1 + 1], f), 0.0),
				clampf(lerpf(_g_pk[a0 + 2], _g_pk[a1 + 2], f), 0.0, 1.0)))
	var pm: Vector3 = pk[1]
	return {"wetness": clampf(wet, 0.0, 1.0), "snow": snow_cover(swe), "swe": swe, "puddle": pm.x, "puddle_k": pk}


static func _ground_zero() -> Dictionary:
	return {"wetness": 0.0, "snow": 0.0, "swe": 0.0, "puddle": 0.0,
			"puddle_k": [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]}


## Покрытие снегом (0..1) по запасу воды в снеге (мм).
static func snow_cover(swe: float) -> float:
	return clampf(1.0 - exp(-maxf(swe, 0.0) / 5.0), 0.0, 1.0)


## 15.11: впитывание осадков (мм/ч) для класса грунта (0 плотный, 1 средний, 2 пористый): осадки сверх него дают приток в лужи.
const PERM_INFIL := [0.3, 1.0, 5.0]
## ...и уход скопившейся лужи в грунт (доля в час): работает только для воды, что накопилась в низинах (не для моря и озёр).
const PERM_SEEP := [0.003, 0.012, 0.06]
## Предел возраста воды, ч (две недели): дальше она не «стареет» — пресет не меняется.
const PUD_AGE_MAX := 336.0


## Давление насыщенного пара, гПа (Магнус).
static func esat(temp_c: float) -> float:
	return 6.112 * exp(17.62 * temp_c / (243.12 + temp_c))


## Шаг воды на земле: st (слой 0..1 от ёмкости низин, возраст стоячей воды ч, цветение 0..1) → то же через dt ч.
## Приток: осадки + талая вода сверх впитывания грунта (мёрзлый и мокрый впитывает хуже); слой копится насыщением (≤ 1:
## ёмкость низин конечна, лишнее стекает дальше). Потери: впитывание лужи в грунт (по классу, хуже в мокрой и мёрзлой земле)
## и испарение (дефицит влажности воздуха при температуре, солнце, ветер: влажно и прохладно — почти не уходит). Возраст
## растёт, пока лужа есть, ливень его обновляет. Цветение: тепло (> 10 °C), вода стоит двое суток и дольше → зеленеет (≤ 1);
## ливень промывает, холод и высыхание гасят.
static func puddle_step(st: Vector3, perm: int, rain: float, melt: float, temp: float, rh: float, sun: float,
		wind: float, wet: float, dt: float) -> Vector3:
	var pud := st.x
	var age := st.y
	var bloom := st.z
	var frozen := temp < -1.0
	var infil: float = float(PERM_INFIL[perm]) * (1.0 - 0.5 * wet) * (0.15 if frozen else 1.0)
	var inflow := maxf(rain + melt * 0.5 - infil, 0.0)
	pud += (1.0 - pud) * (1.0 - exp(-inflow * 0.35 * dt))
	var vpd := clampf((1.0 - rh) * esat(temp) / esat(20.0), 0.0, 2.0)
	var evap := 0.012 * vpd + 0.03 * sun * (0.4 + 0.6 * vpd) + 0.0025 * wind * vpd
	if frozen:
		evap *= 0.05
	var seep: float = float(PERM_SEEP[perm]) * (1.0 - 0.6 * wet) * (0.1 if frozen else 1.0)
	pud *= exp(-(seep + evap) * dt)
	if pud < 0.02:
		age = 0.0
	else:
		age = minf(age + dt, PUD_AGE_MAX) * exp(-maxf(rain - 1.0, 0.0) * 0.25 * dt)
	var warm := clampf((temp - 10.0) / 15.0, 0.0, 1.0)
	var ripe := smoothstep(24.0, 96.0, age)
	var standing := smoothstep(0.05, 0.2, pud)
	bloom += (1.0 - bloom) * (1.0 - exp(-0.02 * warm * ripe * standing * dt))
	var loss := 0.004 + (0.03 if temp < 8.0 else 0.0) + 0.15 * maxf(rain - 1.0, 0.0) + (0.05 if pud < 0.05 else 0.0)
	bloom *= exp(-loss * dt)
	return Vector3(clampf(pud, 0.0, 1.0), age, clampf(bloom, 0.0, 1.0))


func _ground_step() -> void:
	var i := _g_wet.size()
	var dt := GROUND_DT
	var s := _eval(anchor + (i - 0.5) * dt)
	var wet := _g_wet[i - 1]
	var swe := _g_swe[i - 1]
	var p := float(s["precip"])
	var sf := float(s["snow_frac"])
	var rain := p * (1.0 - sf)
	var temp := float(s["temp"])
	var sun := clampf(float(s["sun_elev"]) / 60.0, 0.0, 1.0) * (1.0 - float(s["cover"]))
	# снег: копится, тает (градусо-часы, солнце в оттепель, дождь по снегу)
	swe += p * sf * dt
	var melt := 0.0
	if swe > 0.0:
		melt = maxf(temp, 0.0) * 0.18 + (sun * 0.25 if temp > -2.0 else 0.0) + rain * 0.08
		melt = minf(melt * dt, swe) / dt
		swe -= melt * dt
	# мокрость: дождь и талая вода мочат, туман - роса; сушат солнце, ветер и тепло
	var wet_in := rain + melt * 0.5
	wet += (1.0 - wet) * (1.0 - exp(-wet_in * 0.6 * dt))
	if wet_in < 0.05:
		var dry := 0.02 + 0.18 * sun + 0.012 * float(s["wind"]) + 0.006 * maxf(temp, 0.0)
		wet *= exp(-dry * dt)
	wet = maxf(wet, float(s["fog"]) * 0.3)
	# вода на земле: три класса грунта (плотный / средний / пористый) — лужа берёт свой по пористости материала под ней
	for c in 3:
		var a := (i - 1) * 9 + c * 3
		var st := puddle_step(Vector3(_g_pk[a], _g_pk[a + 1], _g_pk[a + 2]), c, rain, melt, temp, float(s["rh"]), sun,
				float(s["wind"]), wet, dt)
		_g_pk.append(st.x)
		_g_pk.append(st.y)
		_g_pk.append(st.z)
	_g_wet.append(clampf(wet, 0.0, 1.0))
	_g_swe.append(maxf(swe, 0.0))
