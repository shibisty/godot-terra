class_name TerraWeatherSimPanel
extends Control
## Панель «Погода и вода» для игры (стенд - F2): перенос панели Weather Simulation из Mariner Simulator
## (ui/weather.rml, weather.rcss, weather.js, scripts/ui/weather_panel.gd) на RmlUi (RmlView из библиотеки shipcore
## аддона «Вода»). Документ - ui/weather_sim.rml (+ .rcss, .js), тексты - по-русски.
## Вкладки: «Погода» (воздух, ветер, облака, осадки), «Сценарий» (сценарии погоды, шкала ±48 ч, «смотреть на», прогноз -
## то, что было в TerraWeatherPanel), «Время и небо» (время, дата, место, звёзды, солнце и луна, палитра неба), «Море»
## (волны, пена, глубина, разгон, волна-убийца), «Вода» (пресеты, солёность, температура, цвет, видимость, взвесь).
## Связь двусторонняя: refresh(get_state()) раз в полсекунды, JS зовёт set_value(имя, значение) - мир меняется сразу.
## Где величину ведёт погода (TerraWeather) - «авто» / вручную: ручное значение - закрепление погоды (pin), «авто» -
## снять (unpin); облака - погода раздаёт слои (drive_sky) или слои неба правятся вручную.
## Без классов других аддонов: море (TerraOcean), небо (TerraSky) и погода - по свойствам и методам; нет узла - его
## вкладки и строки пусты. Без судна (корпус, груз, остров-генератор Mariner - нет); волна-убийца - к камере.
## Хозяин (StandWeather) - клавиши (F2, F5, Tab), курсор, сохранение ручных значений (export_state / import_state).

signal changed                       ## ручное значение поменялось (хозяин сохраняет)
signal pause_changed(paused: bool)

const DOC := "res://addons/terra_weather/ui/weather_sim.rml"
const FONT := "res://addons/terra_weather/ui/fonts/RobotoCondensed.ttf"
const CLOUD_LAYERS_SCRIPT := "res://addons/terra_sky/core/cloud_layers.gd"
const REFRESH_S := 0.5
## Закрепления погоды, которые ведёт панель (остальные - чужие: снег стенда N, панель «Погода» редактора).
const WEATHER_KEYS := ["temp", "rh", "wind", "wind_dir", "precip", "precip_kind"]
## Форма волн и пены моря (ползунки «Море»).
const SEA_KEYS := ["wave_spread", "wave_cross", "swell_scale", "chop_scale", "wave_facets", "wave_lean", "foam_scale",
	"whitecap_scale", "foam_persistence", "foam_detail", "body_gain", "body_form"]
## Вид неба (ползунки «Время и небо», снос облаков).
const SKY_KEYS := ["star_gain", "mw_gain", "sun_size", "moon_size", "show_constellations", "show_star_names",
	"cloud_drift_scale", "cloud_floor", "cloud_powder", "cloud_ms", "cloud_ambient", "cloud_forward", "cloud_relief",
	"cloud_warm", "look_crown", "look_sky_top", "look_leaf_gloss", "look_overcast_ev", "look_overcast_sun", "look_ao", "look_contrast", "look_leaf_light"]
## CL: вид облаков (ползунки «Облака: вид», %) -> свойство TerraSky и предел (доля).
const CLOUD_LOOK := {"cv_floor": ["cloud_floor", 1.0], "cv_powder": ["cloud_powder", 1.0], "cv_ms": ["cloud_ms", 2.0],
	"cv_amb": ["cloud_ambient", 2.0], "cv_fwd": ["cloud_forward", 1.5], "cv_relief": ["cloud_relief", 2.0],
	"cv_warm": ["cloud_warm", 2.0],
	# VOL: «Графика: объём» (вид растений и экспозиция - свойства TerraSky)
	"lk_crown": ["look_crown", 1.0], "lk_top": ["look_sky_top", 1.0], "lk_gloss": ["look_leaf_gloss", 1.0],
	"lk_ev": ["look_overcast_ev", 2.0], "lk_sun": ["look_overcast_sun", 1.0], "lk_ao": ["look_ao", 1.0],
	"lk_con": ["look_contrast", 1.0], "lk_leaf": ["look_leaf_light", 2.0]}
const SKY_STATES := ["day", "golden", "civil", "nautical", "night", "overcast", "storm"]
const SKY_STATE_RU := {"day": "Ясный день", "golden": "Золотой час", "civil": "Гражданские сумерки",
	"nautical": "Навигационные сумерки", "night": "Ночь", "overcast": "Пасмурно", "storm": "Шторм"}
const PALETTE_RU := {"physics": "Физика", "grey_day": "Серый ясный день", "green_sunset": "Зелёный закат",
	"pastel": "Пастель", "noir": "Чёрно-белое"}
const KIND_RU := {"none": "без осадков", "rain": "дождь", "snow": "снег", "hail": "град"}
const ROGUE_RU := ["стена воды", "яма в море", "три сестры", "пирамида"]
const T_WATER_MIN := -2.0
const T_WATER_MAX := 100.0

static var _font_loaded := false

var weather = null                   ## TerraWeather (или null)
var ocean = null                     ## TerraOcean (или null)
var sky = null                       ## TerraSky (или null)
var view: Control = null             ## RmlView
var is_open := false
var typing := false                  ## идёт ввод в текстовое поле панели (клавиши - не игре)
var tab := "wx"
var rain_level := 3.0                ## мм/ч - для «Осадки: вкл»
var cloud_edit := 0                  ## слой неба, который правят ползунки облаков
var save_palette := true             ## палитра неба - в user://sky_palette.json (тесты - выкл)
var base := {}                       ## снимок до ручных правок (кнопка «Сброс»)
var _t := 0.0
var _pal_t := 0.0
var _cl = null                       ## CloudLayers (скрипт аддона «Облака») или null


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
	if not ClassDB.class_exists("RmlView"):
		push_error("TerraWeatherSimPanel: нет RmlView - библиотека shipcore (addons/terra_water/shipcore.gdextension) не загружена")
		return
	view = ClassDB.instantiate("RmlView")
	view.name = "RmlView"
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	view.set("handler", self)
	add_child(view)
	if not _font_loaded:
		view.call("load_font", FONT, true)
		_font_loaded = true
	view.call("load_document", DOC)
	view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = is_open


## RmlView есть (библиотека shipcore загружена).
static func available() -> bool:
	return ClassDB.class_exists("RmlView")


## Работать с этими узлами (любой - null). Снимок для «Сброса» - сейчас (до ручных правок из сохранения).
func bind(w: Node, o: Node, s: Node) -> void:
	weather = w
	ocean = o
	sky = s
	base = _snapshot()
	if view != null:
		view.call("call_js", "reloadLists", [])


func _w() -> bool:
	return weather != null and is_instance_valid(weather) and weather.is_inside_tree()


func _o() -> bool:
	return ocean != null and is_instance_valid(ocean)


func _s() -> bool:
	return sky != null and is_instance_valid(sky)


func _ocls() -> Variant:
	return ocean.get_script() if _o() else null


func _clouds() -> Variant:
	if _cl == null and ResourceLoader.exists(CLOUD_LAYERS_SCRIPT):
		_cl = load(CLOUD_LAYERS_SCRIPT)
	return _cl


# ---------------- открыть / закрыть ----------------

func open() -> void:
	is_open = true
	visible = true
	if view != null:
		view.mouse_filter = Control.MOUSE_FILTER_STOP
		view.call("call_js", "refresh", [get_state()])


func close() -> void:
	is_open = false
	typing = false
	visible = false
	if _s() and sky.get("palette") != null:
		sky.palette.preview = false      # просмотр состояния неба - только пока панель открыта
	if view != null:
		view.mouse_filter = Control.MOUSE_FILTER_IGNORE
		view.release_focus()


## Обзор мышью (Tab): панель видна, но мышь - игре.
func set_look_mode(on: bool) -> void:
	if view == null:
		return
	view.mouse_filter = Control.MOUSE_FILTER_IGNORE if on or not is_open else Control.MOUSE_FILTER_STOP
	if on:
		view.release_focus()


## JS: поле ввода получило / потеряло фокус.
func set_typing(on: bool) -> void:
	typing = on
	if on and view != null and not view.has_focus():
		view.grab_focus()


func set_tab(id: String) -> void:
	tab = id
	changed.emit()


func get_tab() -> String:
	return tab


func _process(delta: float) -> void:
	if _s() and sky.get("palette") != null and sky.palette.dirty and save_palette:
		_pal_t += delta
		if _pal_t > 1.0:
			_pal_t = 0.0
			sky.palette.save_file()
	if not is_open or view == null:
		return
	_t += delta
	if _t > REFRESH_S:
		_t = 0.0
		view.call("call_js", "refresh", [get_state()])


# ---------------- состояние для JS ----------------

func get_state() -> Dictionary:
	var out := {"has_weather": _w(), "has_ocean": _o(), "has_sky": _s(), "paused": is_paused()}
	out.merge(_weather_state())
	out.merge(_cloud_state())
	out.merge(_sky_state())
	out.merge(_palette_state())
	if _o():
		out.merge(_sea_state())
		out.merge(_water_state())
	return out


func _wst() -> Dictionary:
	return weather.state if _w() and not (weather.state as Dictionary).is_empty() else {}


func _weather_state() -> Dictionary:
	var st := _wst()
	var t := 15.0
	var rh := 0.8
	var wind := 0.0
	var wdir := 0.0
	if not st.is_empty():
		t = float(st["temp"])
		rh = float(st["rh"])
		wind = float(st["wind"])
		wdir = float(st["wind_dir"])
	elif _o():
		var a: Array = ocean.air()
		t = float(a[0])
		rh = float(a[1])
	if st.is_empty() and _o():
		wind = float(ocean.wind_speed())
		wdir = float(ocean.wind_from_target_deg())
	var pinned_p: bool = _w() and weather.is_pinned("precip")
	var p := float(weather.overrides["precip"]) if pinned_p else float(st.get("precip", 0.0))
	var mode := "auto"
	if pinned_p:
		mode = "off" if p <= 0.0 else "on"
	var pk := str(weather.overrides["precip_kind"]) if _w() and weather.is_pinned("precip_kind") else "auto"
	var now_k := str(st.get("precip_kind", "none"))
	return {"temp": snappedf(t, 0.1), "temp_auto": not (_w() and weather.is_pinned("temp")) if _w() else bool(ocean.air_from_weather) if _o() else true,
		"hum": roundf(rh * 100.0), "hum_auto": not (_w() and weather.is_pinned("rh")) if _w() else bool(ocean.air_from_weather) if _o() else true,
		"wind": snappedf(wind, 0.01), "wdir": snappedf(fposmod(wdir, 360.0), 5.0),
		"wind_auto": _w() and not weather.is_pinned("wind") and not weather.is_pinned("wind_dir"),
		"rain": snappedf(p if pinned_p else (rain_level if mode == "on" else p), 0.1), "rain_mode": mode, "pkind": pk,
		"pkind_now": ("сейчас: " + str(KIND_RU.get(now_k, now_k)) + ((" %.1f мм/ч" % float(st.get("precip", 0.0))) if now_k != "none" else "")) if not st.is_empty() else ""}


func _cloud_state() -> Dictionary:
	if not _s():
		return {"cl_auto": false, "cl_sig": "", "cl_cov": 0.0, "cl_base": 0.0, "cl_thick": 0.0, "cl_dens": 0.0, "cl_speed": 100.0}
	var layers: Array = sky.cloud_layers
	cloud_edit = clampi(cloud_edit, 0, maxi(layers.size() - 1, 0))
	var l: Dictionary = layers[cloud_edit] if not layers.is_empty() else {}
	var sig := "%d|%s|%d" % [layers.size(), str(sky.preset), cloud_edit]
	for x in layers:
		sig += "|" + str(x["genus"]) + str(x["species"])
	return {"cl_auto": _w() and bool(weather.drive_sky), "cl_sig": sig,
		"cl_cov": roundf(float(l.get("coverage", 0.0)) * 100.0), "cl_base": snappedf(float(l.get("base", 0.0)), 50.0),
		"cl_thick": snappedf(float(l.get("thickness", 0.0)), 50.0), "cl_dens": roundf(float(l.get("density", 1.0)) * 100.0),
		"cl_speed": roundf(float(sky.cloud_drift_scale) * 100.0)}


func _sky_state() -> Dictionary:
	var src = sky if _s() else (weather if _w() else null)
	if src == null:
		return {"tod": 12.0, "doy": 1, "year": 2026, "lat": 0.0, "lon": 0.0, "zone": 0, "tscale": 1, "moon": 0.0,
			"st_gain": 100.0, "mw_gain": 100.0, "sun_size": 2.0, "moon_size": 2.0, "st_lines": false, "st_names": false}
	var lon := float(src.longitude)
	var out := {"tod": float(src.time_of_day), "doy": int(src.day_of_year), "year": int(src.year),
		"lat": float(src.latitude), "lon": lon, "zone": clampi(roundi(lon / 15.0), -12, 12),
		"tscale": int(roundf(float(src.time_scale))), "moon": 0.0,
		"st_gain": 100.0, "mw_gain": 100.0, "sun_size": 2.0, "moon_size": 2.0, "st_lines": false, "st_names": false}
	if _s():
		out["moon"] = 0.5 - 0.5 * cos(TAU * float(sky.moon_phase()))
		out["st_gain"] = roundf(float(sky.star_gain) * 100.0)
		out["mw_gain"] = roundf(float(sky.mw_gain) * 100.0)
		out["sun_size"] = snappedf(float(sky.sun_size), 0.1)
		out["moon_size"] = snappedf(float(sky.moon_size), 0.1)
		out["st_lines"] = bool(sky.show_constellations)
		out["st_names"] = bool(sky.show_star_names)
		for id in CLOUD_LOOK:
			var prop: String = CLOUD_LOOK[id][0]
			if prop in sky:
				out[id] = roundf(float(sky.get(prop)) * 100.0)
	if _w() and "haze_near" in weather:
		out["lk_haze"] = roundf(float(weather.haze_near) * 100.0)
	if _w() and "local_fog_valley" in weather:
		for nm in ["valley", "water", "forest", "bounce"]:
			out["lf_" + nm] = roundf(float(weather.get("local_fog_" + nm)) * 100.0)
	return out


## Палитра неба (UI1 Mariner): редактируемое состояние -> ползунки (тон°, насыщенность %), образцы цвета.
func _palette_state() -> Dictionary:
	if not _s() or sky.get("palette") == null:
		return {}
	var p = sky.palette
	var st: Dictionary = p.states[p.edit]
	var out := {"sk_pal": str(p.current), "sk_state": str(p.edit), "sk_prev": bool(p.preview), "sk_mode": int(st["mode"]),
		"sk_amt": roundf(float(st["amt"]) * 100.0), "sk_sat": roundf(float(st["sat"]) * 100.0),
		"sk_val": roundf(float(st["val"]) * 100.0)}
	for c in [["zen", "sk_z"], ["hor", "sk_h"], ["sea", "sk_r"], ["sun", "sk_l"]]:
		var a: Array = st[c[0]]
		out[c[1] + "h"] = roundf(float(a[0]))
		out[c[1] + "s"] = roundf(float(a[1]) * 100.0)
		var k := Color.from_hsv(fposmod(float(a[0]), 360.0) / 360.0, clampf(float(a[1]), 0.0, 1.0), 1.0)
		out[c[1] + "_sw"] = "#" + k.to_html(false)
	return out


func _sea_state() -> Dictionary:
	var o = ocean
	var hs := float(o.wave_height_override) if float(o.wave_height_override) >= 0.0 else float(o.significant_height())
	var rg_text := "нет (нужен экран: брызги и волна - только с RenderingDevice)"
	var rg = o.get("rogue")
	if rg != null and is_instance_valid(rg):
		rg_text = "нет"
		if bool(rg.active):
			var eta := float(rg.eta)
			rg_text = "идёт: ~%d м, %s%s" % [roundi(float(rg.height)), ROGUE_RU[clampi(int(rg.kind), 0, 3)],
				(", через %d с" % roundi(eta)) if is_finite(eta) and eta > 0.0 else ""]
	return {"wave": snappedf(hs, 0.01), "wave_auto": float(o.wave_height_override) < 0.0,
		"depth": float(o.depth), "fetch": float(o.fetch_km),
		"wv_spread": snappedf(float(o.wave_spread), 0.01), "wv_cross": roundf(float(o.wave_cross) * 100.0),
		"wv_swell": roundf(float(o.swell_scale) * 100.0), "wv_chop": roundf(float(o.chop_scale) * 100.0),
		"wv_facet": roundf(float(o.wave_facets) * 100.0), "wv_lean": roundf(float(o.wave_lean) * 100.0),
		"wv_foam": roundf(float(o.foam_scale) * 100.0), "wv_wcap": roundf(float(o.whitecap_scale) * 100.0),
		"wv_fpers": roundf(float(o.foam_persistence) * 100.0), "wv_fdet": roundf(float(o.foam_detail) * 100.0),
		"wv_body": roundf(float(o.body_gain) * 100.0), "wv_form": roundf(float(o.body_form) * 100.0),
		"rg_auto": bool(o.rogue_auto), "rg_text": rg_text}


func _water_state() -> Dictionary:
	var o = ocean
	var S = _ocls()
	S._load_presets()
	var w: Dictionary = o.water
	var dc: Color = w.get("deep", Color.BLACK)
	var uc: Color = w.get("under", Color.BLACK)
	var pid := str(o.water_preset)
	var grp_id := pid if pid != "custom" else str(o.water_base)
	var grp := str((S.WATER_PRESETS as Dictionary).get(grp_id, {}).get("group", "ocean"))
	var fs: Dictionary = o.fog_state
	return {"w_preset": pid, "w_group": grp, "w_vis": float(o.water_visibility()),
		"w_sal": float(w.get("salinity", 35.0)), "w_rho": float(o.water_density()),
		"w_temp": snappedf(float(o.water_temp()), 0.1), "w_temp_auto": bool(o.water_temp_auto),
		"w_tf": snappedf(float(o.freezing_point()), 0.01), "w_trend": snappedf(float(o.water_temp_rate), 0.001),
		"w_bloom": snappedf(float(o.bloom), 0.01),
		"w_turb": roundf(float(w.get("turbidity", 1.0)) * 100.0), "w_sand": roundf(float(w.get("sand", 0.0)) * 100.0),
		"w_plank": roundf(float(w.get("plankton", 0.0)) * 100.0), "w_algae": roundf(float(w.get("algae", 0.0)) * 100.0),
		"w_tannin": roundf(float(w.get("tannin", 0.0)) * 100.0), "w_patch": roundf(float(w.get("patch", 0.5)) * 100.0),
		"w_sh": roundf(dc.h * 360.0), "w_ss": roundf(dc.s * 100.0), "w_sv": roundf(dc.v * 100.0),
		"w_uh": roundf(uc.h * 360.0), "w_us": roundf(uc.s * 100.0), "w_uv": roundf(uc.v * 100.0),
		"w_sw_surf": "#" + (dc * 2.2).clamp().to_html(false), "w_sw_under": "#" + uc.to_html(false),
		"fog_regime": str(fs.get("regime", "none")), "fog_amt": roundf(float(fs.get("amount", 0.0)) * 100.0),
		"fog_h": snappedf(float(fs.get("height", 0.0)), 0.5), "fog_vis": snappedf(float(fs.get("visibility", 20000.0)), 10.0)}


# ---------------- списки для JS ----------------

## Группы водоёмов и пресеты в них (по-русски, по алфавиту); третье поле - для поиска (все языки и id).
func water_presets() -> Dictionary:
	if not _o():
		return {"groups": [], "presets": {}, "custom": "Свой (правки)"}
	var S = _ocls()
	S._load_presets()
	var groups := []
	var presets := {}
	for g in S.WATER_GROUPS:
		groups.append([g[0], g[2] if (g as Array).size() > 2 else g[0]])
		var lst := []
		for id in S.presets_in(str(g[0])):
			var pr: Dictionary = (S.WATER_PRESETS as Dictionary).get(id, {})
			var alt := " ".join([str(pr.get("name", "")), str(pr.get("ru", "")), str(pr.get("uk", "")), str(id)]).to_lower()
			lst.append([id, S.preset_name(id, "ru"), alt])
		lst.sort_custom(func(a, b): return str(a[1]).naturalnocasecmp_to(str(b[1])) < 0)
		presets[g[0]] = lst
	return {"groups": groups, "presets": presets, "custom": "Свой (правки)"}


## Облака: пресеты неба, слои [[i, подпись]], роды [[род, название]], выбранный слой и его род.
func cloud_lists() -> Dictionary:
	var out := {"presets": [], "layers": [], "genera": [], "preset": "", "edit": -1, "genus": ""}
	var cl = _clouds()
	if cl != null:
		for g in cl.GENERA:
			out["genera"].append([g, "%s - %s" % [g, str(cl.GENUS[g]["ru"])]])
	if not _s():
		return out
	out["presets"] = sky.get_script().preset_list()
	var layers: Array = sky.cloud_layers
	for i in layers.size():
		out["layers"].append([i, "%d. %s" % [i + 1, cl.title(layers[i]) if cl != null else str(layers[i]["genus"])]])
	out["preset"] = str(sky.preset)
	if not layers.is_empty():
		cloud_edit = clampi(cloud_edit, 0, layers.size() - 1)
		out["edit"] = cloud_edit
		out["genus"] = str(layers[cloud_edit]["genus"])
	return out


func sky_lists() -> Dictionary:
	var states := []
	for id in SKY_STATES:
		states.append([id, SKY_STATE_RU[id]])
	var pals := []
	if _s() and sky.get("palette") != null:
		for it in sky.palette.palette_list():
			pals.append([it[0], PALETTE_RU.get(str(it[0]), str(it[1]))])
	return {"states": states, "palettes": pals}


func scenario_list() -> Array:
	return WeatherScenarios.list()


# ---------------- сценарий (вкладка «Сценарий», бывшая TerraWeatherPanel) ----------------

func scenario_state() -> Dictionary:
	if not _w():
		return {"scenario": "", "status": "Нет погоды в сцене.", "off": 0.0, "forecast": "", "coming": "", "tl_key": ""}
	var off := float(weather.preview_offset)
	var key := "%s|%d|%d|%d|%.2f" % [str(weather.scenario), roundi(float(weather.now()) * 20.0), (weather.events as Array).size(),
		(weather.overrides as Dictionary).hash(), off]
	return {"scenario": str(weather.scenario), "status": str(weather.status_text()), "off": off,
		"forecast": forecast_text(), "coming": str(weather.coming_text()), "tl_key": key}


## Краткий прогноз: «+6 ч 21:20 · 1004 гПа · 11 °C · ЮВ 7 м/с · Cs, As · без осадков» (как TerraWeatherPanel).
func forecast_text() -> String:
	if not _w():
		return ""
	var lines := []
	var n0 := float(weather.now())
	for h in TerraWeatherPanel.FORECAST_H:
		var s: Dictionary = weather.state_at(n0 + h)
		lines.append("%s %s · %d гПа · %.0f °C · %s %.0f м/с · %s · %s" % [WeatherClock.offset_text(h),
			WeatherClock.hhmm(n0 + h), roundi(float(s["pressure"])), float(s["temp"]), TerraWeather.dir_name(float(s["wind_dir"])),
			float(s["wind"]), TerraWeather.genera_text(s), TerraWeather.precip_text(s)])
	return "\n".join(lines)


## Шкала ±48 ч для JS: samples [[dt, давление, ветер, порывы, осадки, вид, молнии, верх, сред, низ, верт]].
func timeline_data() -> Dictionary:
	if not _w():
		return {"from": -48.0, "to": 48.0, "samples": [], "p_lo": 1000.0, "p_hi": 1020.0, "w_hi": 10.0, "off": 0.0}
	var tl: Array = weather.timeline(-48.0, 48.0, 1.0)
	var out := []
	var lo := INF
	var hi := -INF
	var whi := 10.0
	for s in tl:
		out.append([float(s["dt"]), float(s["pressure"]), float(s["wind"]), float(s["gust"]), float(s["precip"]), str(s["kind"]),
			float(s["lightning"]), float(s["high"]), float(s["mid"]), float(s["low"]), float(s["vertical"])])
		lo = minf(lo, float(s["pressure"]))
		hi = maxf(hi, float(s["pressure"]))
		whi = maxf(whi, float(s["gust"]))
	if out.is_empty():
		lo = 1000.0
		hi = 1020.0
	var mid := (lo + hi) * 0.5
	var half := maxf((hi - lo) * 0.5 + 1.0, 6.0)
	return {"from": -48.0, "to": 48.0, "samples": out, "p_lo": mid - half, "p_hi": mid + half, "w_hi": whi,
		"off": float(weather.preview_offset)}


func select_scenario(id: String) -> void:
	if not _w():
		return
	weather.clear_preview()
	weather.apply_scenario(id)
	changed.emit()


## «Смотреть на»: часы от сейчас (0 - назад к сейчас).
func set_look(h: float) -> void:
	if _w():
		weather.set_preview(clampf(h, -48.0, 48.0))


# ---------------- вызовы из JS ----------------

func set_value(name: String, v: Variant) -> void:
	if name.begins_with("sk_"):
		_sky_set(name, v)
		changed.emit()
		return
	if name.begins_with("w_") or name.begins_with("wv_") or name in ["wave", "wave_auto", "depth", "fetch", "rg_auto"]:
		if _o():
			_sea_set(name, v)
			changed.emit()
		return
	if name.begins_with("cl_"):
		_cloud_set(name, v)
		changed.emit()
		return
	match name:
		"temp":
			if _w():
				_pin("temp", clampf(float(v), -60.0, 60.0))
			elif _o():
				ocean.air_from_weather = false
				ocean.air_temp = clampf(float(v), -50.0, 50.0)
		"temp_auto":
			if _w():
				_auto("temp", bool(v), float(_wst().get("temp", 15.0)))
			elif _o():
				ocean.air_from_weather = bool(v)
		"hum":
			if _w():
				_pin("rh", clampf(float(v) / 100.0, 0.01, 1.0))
			elif _o():
				ocean.air_from_weather = false
				ocean.air_humidity = clampf(float(v) / 100.0, 0.0, 1.0)
		"hum_auto":
			if _w():
				_auto("rh", bool(v), float(_wst().get("rh", 0.8)))
			elif _o():
				ocean.air_from_weather = bool(v)
		"wind":
			var u := clampf(float(v), 0.0, 75.0)
			if _w():
				_pin_wind(u, float(_wst().get("wind_dir", 0.0)) if not weather.is_pinned("wind_dir") else float(weather.overrides["wind_dir"]))
			elif _o():
				ocean.set_beaufort(pow(u / 0.836, 2.0 / 3.0))      # м/с -> Бофорт (u = 0.836 B^1.5), до 75 м/с
		"wdir":
			var d := fposmod(float(v), 360.0)
			if _w():
				_pin_wind(float(weather.overrides["wind"]) if weather.is_pinned("wind") else float(_wst().get("wind", 0.0)), d)
			elif _o():
				ocean.set_wind_from(d)
		"wind_auto":
			if _w():
				if bool(v):
					weather.unpin("wind")
					weather.unpin("wind_dir")
					weather.update(0.0, true)
				else:
					_pin_wind(float(_wst().get("wind", 0.0)), float(_wst().get("wind_dir", 0.0)))
		"rain":
			rain_level = clampf(float(v), 0.0, 30.0)
			_pin("precip", rain_level)
		"rain_mode":
			match str(v):
				"on": _pin("precip", maxf(rain_level, 0.1))
				"off": _pin("precip", 0.0)
				_:
					if _w():
						weather.unpin("precip")
						weather.update(0.0, true)
		"pkind":
			if _w():
				if str(v) in ["rain", "snow", "hail"]:
					_pin("precip_kind", str(v))
				else:
					weather.unpin("precip_kind")
					weather.update(0.0, true)
		"tod", "doy", "year", "lat", "lon", "tscale", "st_gain", "mw_gain", "sun_size", "moon_size", "st_lines", "st_names":
			_time_sky_set(name, v)
		"cv_floor", "cv_powder", "cv_ms", "cv_amb", "cv_fwd", "cv_relief", "cv_warm", "lk_crown", "lk_top", "lk_gloss", "lk_ev", "lk_sun", "lk_ao", "lk_con", "lk_leaf":
			_time_sky_set(name, v)
		"lk_haze":
			# VOL: дымка вблизи - свойство погоды
			if _w() and "haze_near" in weather:
				weather.haze_near = clampf(float(v) / 100.0, 0.0, 1.0)
				weather.update(0.0, true)
		"lf_valley", "lf_water", "lf_forest", "lf_bounce":
			# LF: местный туман - свойства погоды
			var lp := "local_fog_" + name.trim_prefix("lf_")
			if _w() and lp in weather:
				weather.set(lp, clampf(float(v) / 100.0, 0.0, 2.0))
				weather.update(0.0, true)
		_:
			push_warning("TerraWeatherSimPanel: неизвестное поле %s" % name)
			return
	changed.emit()


func _pin(key: String, value: Variant) -> void:
	if not _w():
		return
	weather.pin(key, value)
	weather.update(0.0, true)


func _auto(key: String, on: bool, cur: Variant) -> void:
	if on:
		weather.unpin(key)
	else:
		weather.pin(key, cur)
	weather.update(0.0, true)


## Ветер вручную: скорость и направление вместе (как ползунки «Ветер» Mariner).
func _pin_wind(u: float, d: float) -> void:
	weather.pin("wind", u)
	weather.pin("wind_dir", d)
	weather.update(0.0, true)


func _time_sky_set(name: String, v: Variant) -> void:
	var src = sky if _s() else (weather if _w() else null)
	if src == null:
		return
	match name:
		"tod": src.time_of_day = clampf(float(v), 0.0, 23.999)
		"doy": src.day_of_year = clampi(int(v), 1, 365)
		"year": src.year = clampi(int(v), 1900, 2100)
		"lat": src.latitude = clampf(float(v), -89.5, 89.5)
		"lon": src.longitude = clampf(float(v), -180.0, 180.0)
		"tscale": src.time_scale = maxf(float(v), 1.0)
		_:
			if not _s():
				return
			match name:
				"st_gain": sky.star_gain = clampf(float(v) / 100.0, 0.0, 4.0)
				"mw_gain": sky.mw_gain = clampf(float(v) / 100.0, 0.0, 4.0)
				"sun_size": sky.sun_size = clampf(float(v), 0.5, 6.0)
				"moon_size": sky.moon_size = clampf(float(v), 0.5, 6.0)
				"st_lines": sky.show_constellations = bool(v)
				"st_names": sky.show_star_names = bool(v)
				_:
					if CLOUD_LOOK.has(name) and str(CLOUD_LOOK[name][0]) in sky:
						sky.set(str(CLOUD_LOOK[name][0]), clampf(float(v) / 100.0, 0.0, float(CLOUD_LOOK[name][1])))
	if _s() and sky.has_method("update_now"):
		sky.update_now()
	if _w():
		weather.update(0.0, true)


## Облака: «авто» - слои раздаёт погода; любая правка - вручную (погода слои больше не трогает до «авто»).
func _cloud_set(name: String, v: Variant) -> void:
	if not _s():
		return
	match name:
		"cl_auto":
			if _w():
				if bool(v):
					weather.drive_sky = true
					weather.resync_sky()
				else:
					weather.drive_sky = false
			return
		"cl_speed":
			sky.cloud_drift_scale = clampf(float(v) / 100.0, 0.0, 4.0)
			return
		"cl_layer":
			cloud_edit = clampi(int(v), 0, maxi((sky.cloud_layers as Array).size() - 1, 0))
			return
		"cl_preset":
			_manual_clouds()
			if sky.apply_preset(str(v)):
				cloud_edit = 0
			return
	_manual_clouds()
	var layers: Array = sky.cloud_layers
	if layers.is_empty():
		return
	cloud_edit = clampi(cloud_edit, 0, layers.size() - 1)
	match name:
		"cl_genus":
			var cl = _clouds()
			var cur: Dictionary = layers[cloud_edit]
			if cl != null and str(v) in cl.GENERA and str(v) != str(cur["genus"]):
				sky.set_layer(cloud_edit, cl.make(str(v), {"coverage": cur["coverage"], "wind_dir": cur["wind_dir"],
					"seed": cur["seed"]}))
		"cl_cov": sky.set_layer(cloud_edit, {"coverage": clampf(float(v) / 100.0, 0.0, 1.0)})
		"cl_base": sky.set_layer(cloud_edit, {"base": clampf(float(v), 0.0, 16000.0)})
		"cl_thick": sky.set_layer(cloud_edit, {"thickness": clampf(float(v), 20.0, 14000.0)})
		"cl_dens": sky.set_layer(cloud_edit, {"density": clampf(float(v) / 100.0, 0.0, 4.0)})


func _manual_clouds() -> void:
	if _w() and bool(weather.drive_sky):
		weather.drive_sky = false


## «+»: новый слой рода genus (вручную).
func cloud_add(genus: String) -> void:
	if not _s():
		return
	_manual_clouds()
	var wdir := float(_wst().get("wind_dir", 270.0))
	var i: int = sky.add_layer(genus, {"wind_dir": wdir, "seed": randi() % 1000})
	if i >= 0:
		cloud_edit = i
	changed.emit()


## «−»: убрать выбранный слой (вручную).
func cloud_remove() -> void:
	if not _s() or (sky.cloud_layers as Array).is_empty():
		return
	_manual_clouds()
	sky.remove_layer(cloud_edit)
	cloud_edit = clampi(cloud_edit, 0, maxi((sky.cloud_layers as Array).size() - 1, 0))
	changed.emit()


func _sea_set(name: String, v: Variant) -> void:
	var o = ocean
	match name:
		"wave": o.set_wave_height(clampf(float(v), 0.0, 20.0))
		"wave_auto": o.set_wave_height(-1.0 if bool(v) else float(o.significant_height()))
		"depth": o.set_depth(clampf(float(v), 1.0, 11000.0))
		"fetch": o.set_fetch(clampf(float(v), 0.0, 5000.0))      # км, 0 - открытый океан
		"rg_auto": o.rogue_auto = bool(v)
		"wv_spread": o.wave_spread = clampf(float(v), 1.0, 12.0)
		"wv_cross": o.wave_cross = clampf(float(v) / 100.0, 0.0, 0.6)
		"wv_swell": o.swell_scale = clampf(float(v) / 100.0, 0.0, 3.0)
		"wv_chop": o.chop_scale = clampf(float(v) / 100.0, 0.2, 2.0)
		"wv_facet": o.wave_facets = clampf(float(v) / 100.0, 0.0, 2.0)
		"wv_lean": o.wave_lean = clampf(float(v) / 100.0, 0.0, 2.0)
		"wv_foam": o.foam_scale = clampf(float(v) / 100.0, 0.0, 3.0)
		"wv_wcap": o.whitecap_scale = clampf(float(v) / 100.0, 0.2, 2.0)
		"wv_fpers": o.foam_persistence = clampf(float(v) / 100.0, 0.1, 2.0)
		"wv_fdet": o.foam_detail = clampf(float(v) / 100.0, 0.0, 2.0)
		"wv_body": o.body_gain = clampf(float(v) / 100.0, 0.0, 4.0)
		"wv_form": o.body_form = clampf(float(v) / 100.0, 0.0, 1.0)
		"w_preset": o.set_water_preset(str(v))
		"w_sal": o.set_water("salinity", clampf(float(v), 0.0, 350.0))
		"w_temp": o.set_water_temp(clampf(float(v), T_WATER_MIN, T_WATER_MAX))   # и не ниже точки замерзания
		"w_temp_auto": o.water_temp_auto = bool(v)
		"w_sh", "w_ss", "w_sv": _water_color("deep", name, float(v))
		"w_uh", "w_us", "w_uv": _water_color("under", name, float(v))
		"w_vis": o.set_water_visibility(float(v))
		"w_turb": o.set_water("turbidity", clampf(float(v) / 100.0, 0.0, 3.0))
		"w_sand": o.set_water("sand", clampf(float(v) / 100.0, 0.0, 1.0))
		"w_plank": o.set_water("plankton", clampf(float(v) / 100.0, 0.0, 1.0))
		"w_algae": o.set_water("algae", clampf(float(v) / 100.0, 0.0, 1.0))
		"w_tannin": o.set_water("tannin", clampf(float(v) / 100.0, 0.0, 1.0))
		"w_patch": o.set_water("patch", clampf(float(v) / 100.0, 0.0, 1.0))
		_:
			push_warning("TerraWeatherSimPanel: неизвестное поле %s" % name)


## Цвет воды по тону / насыщенности / яркости; у поверхности свечение гребня - тот же тон, светлее (как Mariner).
func _water_color(key: String, comp: String, v: float) -> void:
	var c: Color = ocean.water.get(key, Color.BLACK)
	var h := c.h
	var sat := c.s
	var val := c.v
	match comp.right(1):
		"h": h = v / 360.0
		"s": sat = v / 100.0
		"v": val = v / 100.0
	ocean.set_water(key, Color.from_hsv(h, sat, val))
	if key == "deep":
		ocean.set_water("glow", Color.from_hsv(h, minf(sat * 1.05, 1.0), clampf(val * 3.5 + 0.15, 0.0, 0.95)))


## «Свой пресет»: текущая вода (с формой волн и пены) - в res://presets/my_water.json, группа «Свои».
func water_save(pname: String) -> String:
	if not _o():
		return ""
	pname = pname.strip_edges()
	if pname == "":
		return "введите название"
	var id := pname.to_lower().replace(" ", "_")
	var err: int = ocean.save_user_preset(id, pname)
	if err != OK:
		return "не сохранён (ошибка %d)" % err
	changed.emit()
	return "сохранён: " + pname


func _sky_set(name: String, v: Variant) -> void:
	if not _s() or sky.get("palette") == null:
		return
	var p = sky.palette
	const KEYS := {"sk_zh": "zen_h", "sk_zs": "zen_s", "sk_hh": "hor_h", "sk_hs": "hor_s", "sk_rh": "sea_h",
		"sk_rs": "sea_s", "sk_lh": "sun_h", "sk_ls": "sun_s"}
	match name:
		"sk_state":
			if str(v) in SKY_STATES:
				p.edit = str(v)
		"sk_prev": p.preview = bool(v)
		"sk_mode": p.set_param("mode", clampf(float(v), 0.0, 2.0))
		"sk_amt": p.set_param("amt", clampf(float(v) / 100.0, 0.0, 1.0))
		"sk_sat": p.set_param("sat", clampf(float(v) / 100.0, 0.0, 2.0))
		"sk_val": p.set_param("val", clampf(float(v) / 100.0, 0.2, 3.0))
		_:
			if KEYS.has(name):
				var key: String = KEYS[name]
				p.set_param(key, float(v) if key.ends_with("_h") else clampf(float(v) / 100.0, 0.0, 1.0))


func sky_apply(id: String) -> void:
	if _s():
		sky.palette.apply_palette(id)


func sky_save(pname: String) -> String:
	return str(sky.palette.save_as(pname)) if _s() else ""


func sky_delete(pname: String) -> void:
	if _s():
		sky.palette.delete(pname)


## Время и дата точно: «ДД.ММ.ГГГГ ЧЧ:ММ», «ДД.ММ ЧЧ:ММ» или «ЧЧ:ММ» -> небо (или погода). Возврат - строка для
## подписи (что поставлено или ошибка).
func set_datetime(text: String) -> String:
	var src = sky if _s() else (weather if _w() else null)
	if src == null:
		return "нет неба и погоды"
	var p := parse_datetime(text, int(src.year))
	if p.is_empty():
		return "не понял: нужно ДД.ММ.ГГГГ ЧЧ:ММ или ЧЧ:ММ"
	return _apply_datetime(src, p)


## «Сейчас»: дата и время часов компьютера (местные).
func set_datetime_now() -> String:
	var src = sky if _s() else (weather if _w() else null)
	if src == null:
		return "нет неба и погоды"
	var d := Time.get_datetime_dict_from_system()
	return _apply_datetime(src, {"day": int(d["day"]), "month": int(d["month"]), "year": int(d["year"]),
		"h": int(d["hour"]), "m": int(d["minute"])})


func _apply_datetime(src, p: Dictionary) -> String:
	src.year = clampi(int(p["year"]), 1900, 2100)
	if p.has("day"):
		src.day_of_year = clampi(day_of_year(int(p["day"]), int(p["month"]), int(src.year)), 1, 365)
	src.time_of_day = clampf(float(p["h"]) + float(p["m"]) / 60.0, 0.0, 23.999)
	if _s() and sky.has_method("update_now"):
		sky.update_now()
	if _w():
		weather.update(0.0, true)
	changed.emit()
	return "поставлено: %02d:%02d, день года %d, %d" % [int(p["h"]), int(p["m"]), int(src.day_of_year), int(src.year)]


## Разбор «ДД.ММ[.ГГГГ] ЧЧ:ММ» или «ЧЧ:ММ» (разделители . / - : пробел); {} - не разобрать.
static func parse_datetime(text: String, year_now: int) -> Dictionary:
	var re := RegEx.new()
	re.compile("^\\s*(?:(\\d{1,2})[./-](\\d{1,2})(?:[./-](\\d{2,4}))?\\s+)?(\\d{1,2})[:.](\\d{2})\\s*$")
	var m := re.search(text)
	if m == null:
		return {}
	var h := int(m.get_string(4))
	var mi := int(m.get_string(5))
	if h > 23 or mi > 59:
		return {}
	var out := {"h": h, "m": mi, "year": year_now}
	if m.get_string(1) != "":
		var d := int(m.get_string(1))
		var mo := int(m.get_string(2))
		if mo < 1 or mo > 12 or d < 1 or d > 31:
			return {}
		out["day"] = d
		out["month"] = mo
		if m.get_string(3) != "":
			var y := int(m.get_string(3))
			out["year"] = y + 2000 if y < 100 else y
	return out


## День года (1..366) по дню, месяцу и году.
static func day_of_year(d: int, mo: int, y: int) -> int:
	var md := [31, 29 if (y % 4 == 0 and (y % 100 != 0 or y % 400 == 0)) else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
	var n := 0
	for i in mo - 1:
		n += int(md[i])
	return n + mini(d, int(md[mo - 1]))


func sky_reset_state() -> void:
	if _s():
		sky.palette.reset_state(sky.palette.edit)


# ---------------- пауза, сброс, волна-убийца ----------------

func is_paused() -> bool:
	if _o():
		return bool(ocean.paused)
	if _s():
		return bool(sky.paused)
	return _w() and bool(weather.paused)


## Пауза мира (F5): море (волны, пена, брызги, туман над водой), время и снос облаков неба, часы погоды стоят;
## игрок и камера ходят.
func toggle_pause() -> void:
	set_paused(not is_paused())


func set_paused(on: bool) -> void:
	if _o():
		ocean.paused = on
	if _s():
		sky.paused = on
	if _w():
		weather.paused = on
	pause_changed.emit(on)
	if is_open and view != null:
		view.call("call_js", "refresh", [get_state()])


## Сброс: все ручные значения - к «авто» и к началу (снимок при bind): погода, облака, вид неба, вода и море.
func reset_world() -> void:
	if _w():
		weather.clear_preview()
		for k in WEATHER_KEYS:
			weather.unpin(k)
		weather.drive_sky = true
		weather.resync_sky()
	rain_level = 3.0
	cloud_edit = 0
	_restore(base)
	set_paused(false)
	changed.emit()


## h - высота гребня, м (до 1200); width - ширина фронта; length - длина пакета (0 - авто); from - откуда идёт
## (wind - по ветру, view - навстречу взгляду камеры, beam - справа от взгляда, sun - от солнца); kind - вид
## (RogueWave.Kind, -1 - случайный). Точка встречи - камера (RogueWave без цели). false - волны нет (без экрана).
func spawn_rogue(h: float, width: float, length: float, from: String, kind := -1) -> bool:
	if not _o():
		return false
	var rg = ocean.get("rogue")
	if rg == null or not is_instance_valid(rg):
		return false
	var bearing := NAN
	match from:
		"view": bearing = float(rg._target_heading())
		"beam": bearing = float(rg._target_heading()) + 90.0
		"sun":
			if _s():
				var d: Vector3 = sky.sun_direction()
				bearing = fposmod(rad_to_deg(atan2(d.x, -d.z)), 360.0)
	# большой волне нужно время и место, чтобы подойти: групповая скорость растёт с длиной волны
	var meet := clampf(25.0 + h * 0.05, 25.0, 90.0)
	rg.spawn(h, bearing, meet, length, width, kind)
	if is_paused():
		set_paused(false)
	return true


# ---------------- сохранение (хозяин пишет в свой файл) ----------------

## Ручные значения панели: закрепления погоды, облака вручную, вид неба, вода (пресет или правки), море, сценарий.
func export_state() -> Dictionary:
	var d := {"version": 1, "tab": tab, "rain_level": rain_level}
	if _w():
		var pins := {}
		for k in WEATHER_KEYS:
			if weather.is_pinned(k):
				pins[k] = weather.overrides[k]
		d["pins"] = pins
		d["scenario"] = str(weather.scenario)
		d["clouds_manual"] = not bool(weather.drive_sky)
	if _s():
		var sk := {}
		for k in SKY_KEYS:
			sk[k] = sky.get(k)
		d["sky"] = sk
		if not _w() or not bool(weather.drive_sky):
			d["cloud_layers"] = sky.get_cloud_layers()
			d["cloud_preset"] = str(sky.preset)
	if _o():
		var sea := {}
		for k in SEA_KEYS:
			sea[k] = ocean.get(k)
		sea["wave_height_override"] = float(ocean.wave_height_override)
		sea["depth"] = float(ocean.depth)
		sea["fetch_km"] = float(ocean.fetch_km)
		sea["rogue_auto"] = bool(ocean.rogue_auto)
		d["sea"] = sea
		var w := {"preset": str(ocean.water_preset), "base": str(ocean.water_base), "temp_auto": bool(ocean.water_temp_auto)}
		if str(ocean.water_preset) == "custom":
			w["custom"] = (ocean.water as Dictionary).duplicate(true)
		d["water"] = w
	return d


## Вернуть сохранённое (export_state). Неизвестные и пустые поля - пропустить.
func import_state(d: Dictionary) -> void:
	if d.is_empty():
		return
	tab = str(d.get("tab", tab))
	rain_level = clampf(float(d.get("rain_level", rain_level)), 0.0, 30.0)
	if _w():
		var sc := str(d.get("scenario", ""))
		if sc != "" and sc != str(weather.scenario):
			weather.apply_scenario(sc)
		var pins = d.get("pins", {})
		if pins is Dictionary:
			for k in pins:
				if str(k) in WEATHER_KEYS:
					weather.pin(str(k), pins[k])
		if bool(d.get("clouds_manual", false)):
			weather.drive_sky = false
	_restore(d)
	if _w():
		weather.update(0.0, true)


## Снимок того, что панель меняет (для «Сброса») - в виде export_state.
func _snapshot() -> Dictionary:
	var d := {}
	if _s():
		var sk := {}
		for k in SKY_KEYS:
			sk[k] = sky.get(k)
		d["sky"] = sk
	if _o():
		var sea := {}
		for k in SEA_KEYS:
			sea[k] = ocean.get(k)
		sea["wave_height_override"] = float(ocean.wave_height_override)
		sea["depth"] = float(ocean.depth)
		sea["fetch_km"] = float(ocean.fetch_km)
		sea["rogue_auto"] = bool(ocean.rogue_auto)
		d["sea"] = sea
		var w := {"preset": str(ocean.water_preset), "base": str(ocean.water_base), "temp_auto": bool(ocean.water_temp_auto)}
		if str(ocean.water_preset) == "custom":
			w["custom"] = (ocean.water as Dictionary).duplicate(true)
		d["water"] = w
	return d


func _restore(d: Dictionary) -> void:
	if _s():
		var sk = d.get("sky", {})
		if sk is Dictionary:
			for k in sk:
				if str(k) in SKY_KEYS:
					sky.set(str(k), sk[k])
		var cl = d.get("cloud_layers", null)
		if cl is Array and (not _w() or not bool(weather.drive_sky)):
			sky.set_cloud_layers(cl)
			sky.preset = str(d.get("cloud_preset", ""))
	if _o():
		var w = d.get("water", {})
		if w is Dictionary and not w.is_empty():
			var pid := str(w.get("preset", ""))
			if pid == "custom" and w.get("custom") is Dictionary and not (w["custom"] as Dictionary).is_empty():
				if str(w.get("base", "")) != "":
					ocean.set_water_preset(str(w["base"]))
				ocean.water_preset = "custom"
				ocean.water_custom = (w["custom"] as Dictionary).duplicate(true)
				ocean.water_base = str(w.get("base", ""))
			elif pid != "" and pid != "custom":
				ocean.set_water_preset(pid)
			ocean.water_temp_auto = bool(w.get("temp_auto", true))
		var sea = d.get("sea", {})
		if sea is Dictionary:
			for k in sea:
				if str(k) in SEA_KEYS:
					ocean.set(str(k), float(sea[k]))
			if sea.has("depth"):
				ocean.set_depth(maxf(float(sea["depth"]), 1.0))
			if sea.has("fetch_km"):
				ocean.set_fetch(maxf(float(sea["fetch_km"]), 0.0))
			if sea.has("wave_height_override"):
				ocean.set_wave_height(float(sea["wave_height_override"]))
			if sea.has("rogue_auto"):
				ocean.rogue_auto = bool(sea["rogue_auto"])
