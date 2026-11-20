@tool
@icon("res://addons/terra_weather/icon_weather.svg")
class_name TerraWeather
extends Node
## WS3-WS4 (план погоды и облаков Terra): «Погода» - состояние воздуха и его ход во времени одним узлом; раздаёт его
## всем: «Облака» (TerraSky: слои облаков, дымка), «Вода» (TerraOcean: Бофорт и направление ветра; водоёмы: дождь,
## ветер - через море или служебный источник волн), рельеф (TerraTerrain: wetness, snow, snow_wind), растения
## (TerraForest: wind), туман окружения (Environment: туман и объёмный туман по видимости и приземному туману).
## Модель - WeatherModel: state_at(t) - чистая функция (зерно, сценарий и события, место и сезон, закрепления, t),
## поэтому её можно спросить на любой момент - прошлое и будущее (предвестники, прогноз, «смотреть на»).
## Часы - одни: есть небо TerraSky (use_sky_clock) - время погоды = абсолютные часы по его году, дню года и времени
## суток (WeatherClock), место - его широта и долгота; без неба - свои часы узла (year, day_of_year, time_of_day,
## time_scale, paused; в игре идут, в редакторе стоят). Сценарий (WeatherScenarios) ставит события от «сейчас»
## (scenario_t0); дальше - обычная цепь состояний, которая не зависит от того, в каком порядке её спрашивают.
## Мокрость и снег - интеграл состояний от scenario_t0 - 72 ч (WeatherModel.ground_at, кэш).
## Узлы-получатели - по путям, иначе ищутся в сцене (группа terra_sky, методы и свойства - без ссылок на классы
## других аддонов: «Погода» работает и без «Облаков», «Воды», растений). Отдаёт плавно и только при заметной смене
## (слои облаков - только если изменились; места слоёв в небе постоянные - снос облаков не прыгает).
## Крючки на потом (WS5): state.precip / precip_kind / precip_conv, lightning, precip_cells() (башни Cb и кучевые -
## CloudLayers.cell_centers), fog / fog_top.

signal state_changed(state: Dictionary)
signal scenario_changed(id: String)

const GROUP := &"terra_weather"
const SKY_GROUP := &"terra_sky"
const WATER_SCRIPT := "res://addons/terra_water/runtime/terra_water.gd"
const CLOUD_LAYERS_SCRIPT := "res://addons/terra_sky/core/cloud_layers.gd"
const SPINUP_H := 72.0                 ## ч до сценария: от них копятся мокрость и снег
const RESCAN_S := 3.0

# ---------------- сценарий ----------------

@export_group("Сценарий")
## Сценарий (id из data/weather_scenarios.json). Смена в инспекторе - применить от «сейчас».
@export var scenario := "fair":
	set(v):
		var old := scenario
		scenario = v
		if _ready_done and v != old and not _applying:
			apply_scenario(v)
## Зерно погоды (медленный шум давления, ветра, температуры; зёрна слоёв облаков).
@export var seed := 1:
	set(v):
		seed = v
		_changed()
## Абсолютные часы применения сценария (WeatherClock): события - от них.
@export var scenario_t0 := 0.0:
	set(v):
		scenario_t0 = v
		_changed()
## Воздушная масса (WeatherModel.AIRMASS).
@export var airmass: Dictionary = {}:
	set(v):
		airmass = v
		_changed()
## События: {type, t (абсолютные часы), intensity, dir, ...} - WeatherModel.
@export var events: Array[Dictionary] = []:
	set(v):
		events = v
		_changed()
## Закреплённые вручную величины (WeatherModel.PINNABLE): ключ -> значение.
@export var overrides: Dictionary = {}:
	set(v):
		overrides = v
		_changed()

# ---------------- время и место ----------------

@export_group("Время и место")
## Часы и место - от неба TerraSky (если оно есть в сцене).
@export var use_sky_clock := true:
	set(v):
		use_sky_clock = v
		_changed()
## Свои часы (без неба): год, день года, время суток.
@export var year := 2026
@export_range(1, 366) var day_of_year := 95
@export_range(0.0, 24.0, 0.01) var time_of_day := 13.5
## Игровых секунд на реальную (свои часы, в игре).
@export_range(0.0, 3600.0, 0.1, "or_greater") var time_scale := 1.0
@export var paused := false
## Место (без неба): широта, долгота, °.
@export_range(-90.0, 90.0, 0.01) var latitude := 35.36:
	set(v):
		latitude = v
		_changed()
@export_range(-180.0, 180.0, 0.01) var longitude := 138.73:
	set(v):
		longitude = v
		_changed()
## Высота, для которой считается погода, м (температура - по градиенту 6.5 °C/км).
@export var altitude := 0.0:
	set(v):
		altitude = v
		_changed()

# ---------------- кому ----------------

@export_group("Кому")
@export var drive_sky := true
@export var drive_water := true
@export var drive_terrain := true
@export var drive_forest := true
@export var drive_fog := true
## 13.11: движок Mariner (G1): карта сверху — пока мокро или идёт снег, включить Environment.overhead_map (крыши, мосты,
## кроны укрывают: под ними сухо и без снега, OVERHEAD_COVER). Только укрытие: затенение неба картой — 0 (свет под
## пологом — своё, FL1 / DDGI). Включала погода — она и выключает, когда высохло; включённую сценой не трогает.
@export var drive_cover := true
## Пути (пусто - найти в сцене).
@export_node_path("Node3D") var sky: NodePath:
	set(v):
		sky = v
		_relink()
@export_node_path("Node3D") var ocean: NodePath:
	set(v):
		ocean = v
		_relink()
@export_node_path("Node3D") var terrain: NodePath:
	set(v):
		terrain = v
		_relink()
@export_node_path("Node3D") var forest: NodePath:
	set(v):
		forest = v
		_relink()
@export_node_path("WorldEnvironment") var world_environment: NodePath:
	set(v):
		world_environment = v
		_relink()
## Сила тумана окружения (0 - не трогать, 1 - по видимости).
@export_range(0.0, 2.0, 0.01) var fog_strength := 1.0
## VOL (05.11: «не хватает контраста»): дымка вблизи тоньше - добавка погоды к объёмному туману (дождь, туман)
## x (1 - 0.6 haze_near); фон сцены и дальняя дымка по видимости - как были. 0 - как раньше.
@export_range(0.0, 1.0, 0.01) var haze_near := 1.0
## LF: местный туман (TerraLocalFog - объёмный туман вокруг камеры): по рельефу (низины), над водой (парение), лесная
## дымка под пологом (лучи сквозь кроны), отражённый свет земли - силы 0..2 (1 - по погоде, 0 - выкл).
@export_range(0.0, 2.0, 0.01) var local_fog_valley := 1.0
@export_range(0.0, 2.0, 0.01) var local_fog_water := 1.0
@export_range(0.0, 2.0, 0.01) var local_fog_forest := 1.0
@export_range(0.0, 2.0, 0.01) var local_fog_bounce := 1.0
var local_fog: TerraLocalFog = null    ## LF: узел (создаётся погодой в игре, при объёмном тумане окружения)
var _lf_tw := {"t": -1.0e9, "tw": 10.0}
## Уровень, на котором лежит приземный туман, м (низины; море - 0).
@export var fog_level := 0.0
## Погода раздаёт и в редакторе.
@export var editor_preview := true
## «Смотреть на» двигает и солнце (время неба), назад - «Сейчас».
@export var preview_sun := true
## Секунд реального времени на сглаживание отдаваемых величин (ветер растений, туман, мокрость).
@export_range(0.0, 10.0, 0.1) var push_smooth := 1.5

# ---------------- состояние ----------------

var model := WeatherModel.new()
var state := {}                        ## последнее отданное состояние (на display_time())
var rain_fx_level := -1.0              ## 20.11: сила дождя у камеры 0..1 (TerraRain; ≥ 0 — главнее осадков погоды для тумана)
var preview_offset := 0.0              ## ч: «смотреть на» сейчас + столько
var update_interval := 0.25            ## с реального времени между пересчётами

var _ready_done := false
var _applying := false
var _version := 1
var _model_version := 0
var _previewing := false
var _preview_base := 0.0
var _preview_sky := {}
var _t_acc := 0.0
var _last_t := NAN
var _rescan_t := 0.0
var _scan_wait := RESCAN_S             ## с между обходами сцены, пока кого-то нет (растёт до 30 с)
var _sky_ref: Node = null
var _ocean_ref: Node = null
var _terrain_ref: Node = null
var _forest_refs: Array = []
var _env_ref: Environment = null
var _fog_base := {}
var _sky_keys: Array = []
var _sky_last: Array = []
var _sm := {}
var _pushed := {}
var _sig := []


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	_ready_done = true
	_relink()
	if scenario_t0 == 0.0 and events.is_empty() and scenario != "":
		apply_scenario(scenario)
	else:
		update(0.0, true)


func _exit_tree() -> void:
	remove_from_group(GROUP)
	if _previewing:
		clear_preview()
	_restore_fog()


func _notification(what: int) -> void:
	# «смотреть на» в файл сцены не пишем (время и пауза неба, туман окружения): назад к «сейчас» до сохранения
	if what == NOTIFICATION_EDITOR_PRE_SAVE and _previewing:
		clear_preview()


# ---------------- время ----------------

## «Сейчас», абсолютные часы (WeatherClock): при «смотреть на» - момент, от которого смотрим.
func now() -> float:
	if _previewing:
		return _preview_base
	return clock_now()


## Часы: неба (use_sky_clock) или свои.
func clock_now() -> float:
	var sk := sky_node()
	if use_sky_clock and sk != null:
		return WeatherClock.hours_from_date(int(sk.get("year")), int(sk.get("day_of_year")), float(sk.get("time_of_day")))
	return WeatherClock.hours_from_date(year, day_of_year, time_of_day)


## Момент, который показывают небо, вода и рельеф: сейчас + preview_offset.
func display_time() -> float:
	return now() + preview_offset


## Свои часы идут (игра, без неба): как TerraSky.advance.
func advance(delta: float) -> void:
	if paused or delta <= 0.0:
		return
	var tnew := time_of_day + delta * time_scale / 3600.0
	while tnew >= 24.0:
		tnew -= 24.0
		day_of_year += 1
		if day_of_year > WeatherClock.year_days(year):
			day_of_year = 1
			year += 1
	time_of_day = tnew


## Место: [широта, долгота] - неба или свои.
func place() -> Vector2:
	var sk := sky_node()
	if use_sky_clock and sk != null:
		return Vector2(float(sk.get("latitude")), float(sk.get("longitude")))
	return Vector2(latitude, longitude)


# ---------------- сценарии, события, закрепления ----------------

## Сценарии: [[id, название]].
static func scenario_list() -> Array:
	return WeatherScenarios.list()


## Применить сценарий от момента at (по умолчанию - сейчас): воздушная масса и события. false - нет такого.
func apply_scenario(id: String, at := NAN) -> bool:
	var sc := WeatherScenarios.find(id)
	if sc.is_empty():
		return false
	_applying = true
	scenario = id
	_applying = false
	var t0 := now() if is_nan(at) else at
	scenario_t0 = t0
	airmass = (sc.get("airmass", {}) as Dictionary).duplicate(true)
	var evs: Array[Dictionary] = []
	for ev in WeatherScenarios.build_events(sc, t0):
		evs.append(ev)
	events = evs
	scenario_changed.emit(id)
	update(0.0, true)
	return true


## Добавить событие через in_h часов от сейчас. Тип - WeatherModel.EVENT_TYPES.
func add_event(type: String, in_h: float, intensity := 1.0, dir := NAN, extra := {}) -> Dictionary:
	var ev := {"type": type, "t": now() + in_h, "intensity": intensity,
		"dir": float(WeatherModel.EVENT_TYPES.get(type, {}).get("dir", 0.0)) if is_nan(dir) else dir}
	ev.merge(extra, true)
	events.append(ev)
	_changed()
	return ev


func clear_events() -> void:
	var empty: Array[Dictionary] = []
	events = empty


## Закрепить величину (WeatherModel.PINNABLE) вручную.
func pin(key: String, value: Variant) -> void:
	overrides[key] = value
	_changed()


func unpin(key: String) -> void:
	if overrides.erase(key):
		_changed()


func is_pinned(key: String) -> bool:
	return overrides.has(key)


## Настройки поменялись: модель - заново, пересчитать.
func _changed() -> void:
	_version += 1
	_last_t = NAN


func _sync_model() -> void:
	var p := place()
	if not is_equal_approx(p.x, model.latitude) or not is_equal_approx(p.y, model.longitude):
		_version += 1
	if _model_version == _version:
		return
	_model_version = _version
	model.seed = seed
	model.latitude = p.x
	model.longitude = p.y
	model.altitude = altitude
	model.airmass = airmass
	model.events = events
	model.overrides = overrides
	model.anchor = scenario_t0 - SPINUP_H
	model.invalidate()


# ---------------- запросы ----------------

## Состояние на момент t (абсолютные часы) - WeatherModel.state_at.
func state_at(t: float) -> Dictionary:
	_sync_model()
	return model.state_at(t)


## Состояние через dh часов от сейчас.
func state_in(dh: float) -> Dictionary:
	return state_at(now() + dh)


## Облака-предвестники: слои событий, которые придут в (t, t + horizon].
func forecast_clouds(t: float, horizon := 48.0) -> Array:
	_sync_model()
	return model.forecast_clouds(t, horizon)


## Что придёт за horizon часов от сейчас: [{type, ru, in_h, intensity}].
func coming(horizon := 48.0) -> Array:
	_sync_model()
	return model.coming(now(), horizon)


var _tl_key := ""
var _tl_cache: Array = []


## Шкала времени для графиков: часы from_h..to_h от сейчас шагом step - [{dt, t, pressure, temp, wind, gust,
## precip, kind, lightning, high, mid, low, vertical}]. Кэш по «сейчас» (до 3 мин) и версии настроек.
func timeline(from_h := -48.0, to_h := 48.0, step := 1.0) -> Array:
	_sync_model()
	var n0 := now()
	var key := "%d|%d|%.2f|%.2f|%.2f" % [_version, roundi(n0 * 20.0), from_h, to_h, step]
	if key == _tl_key:
		return _tl_cache
	var out := []
	var h := from_h
	while h <= to_h + 1e-6:
		var s := model._eval(n0 + h)
		var tr: Dictionary = s["tiers"]
		out.append({"dt": h, "t": n0 + h, "pressure": s["pressure"], "temp": s["temp"], "wind": s["wind"],
			"gust": s["gust"], "precip": s["precip"], "kind": s["precip_kind"], "lightning": s["lightning"],
			"high": tr["high"], "mid": tr["mid"], "low": tr["low"], "vertical": tr["vertical"], "fog": s["fog"]})
		h += step
	_tl_key = key
	_tl_cache = out
	return out


# ---------------- «смотреть на» ----------------

## Показать погоду через offset_h часов (небо, вода, рельеф - тот момент; солнце - тоже, если preview_sun).
func set_preview(offset_h: float) -> void:
	if absf(offset_h) < 1e-4:
		clear_preview()
		return
	if not _previewing:
		_preview_base = clock_now()
		_previewing = true
		var sk := sky_node()
		if sk != null and preview_sun and use_sky_clock:
			_preview_sky = {"paused": sk.get("paused"), "year": sk.get("year"), "day_of_year": sk.get("day_of_year"),
				"time_of_day": sk.get("time_of_day")}
	preview_offset = offset_h
	_set_sky_clock(_preview_base + offset_h)
	update(0.0, true)


## Назад к «сейчас».
func clear_preview() -> void:
	if not _previewing:
		preview_offset = 0.0
		return
	var sk := sky_node()
	if sk != null and not _preview_sky.is_empty():
		sk.set("year", _preview_sky["year"])
		sk.set("day_of_year", _preview_sky["day_of_year"])
		sk.set("time_of_day", _preview_sky["time_of_day"])
		sk.set("paused", _preview_sky["paused"])
		if sk.has_method("update_now"):
			sk.call("update_now")
	_preview_sky = {}
	_previewing = false
	preview_offset = 0.0
	if is_inside_tree():
		update(0.0, true)


func is_previewing() -> bool:
	return _previewing


func _set_sky_clock(t: float) -> void:
	var sk := sky_node()
	if sk == null or not preview_sun or not use_sky_clock or _preview_sky.is_empty():
		return
	var d := WeatherClock.date_from_hours(t)
	sk.set("paused", true)
	sk.set("year", d[0])
	sk.set("day_of_year", d[1])
	sk.set("time_of_day", d[2])
	if sk.has_method("update_now"):
		sk.call("update_now")


# ---------------- кадр ----------------

func _process(delta: float) -> void:
	var ed := Engine.is_editor_hint()
	if ed and not editor_preview:
		return
	if not ed and not (use_sky_clock and sky_node() != null):
		advance(delta)
	_rescan_t -= delta
	if _rescan_t <= 0.0:
		_rescan_t = _scan_wait
		_rescan()
	_t_acc += delta
	var t := display_time()
	if _t_acc >= update_interval or is_nan(_last_t) or absf(t - _last_t) > 2.0 / 60.0:
		update(_t_acc)
		_t_acc = 0.0


## Пересчитать состояние на display_time() и раздать. dt - секунд реального времени (сглаживание); immediate -
## без сглаживания (тесты, смена сценария, «смотреть на»).
func update(dt := 0.0, immediate := false) -> void:
	if not is_inside_tree():
		return
	_sync_model()
	var t := display_time()
	state = model.state_at(t)
	_last_t = t
	push(dt, immediate or Engine.is_editor_hint())
	var sig := [snappedf(float(state["pressure"]), 0.1), snappedf(float(state["temp"]), 0.1),
		snappedf(float(state["wind"]), 0.1), snappedf(float(state["precip"]), 0.01), snappedf(float(state["visibility"]), 10.0),
		_sky_last.hash(), snappedf(float(state["wetness"]), 0.01), snappedf(float(state["snow"]), 0.01)]
	if sig != _sig:
		_sig = sig
		state_changed.emit(state)


## Раздать текущее состояние получателям (включённым drive_*).
func push(dt := 0.0, immediate := true) -> void:
	if state.is_empty():
		return
	_push_air_temp()
	if drive_sky:
		_push_sky()
	if drive_water:
		_push_water(dt, immediate)
	if drive_terrain:
		_push_terrain(dt, immediate)
	if drive_forest:
		_push_forest(dt, immediate)
	if drive_fog:
		_push_fog(dt, immediate)


## Сглаживание отдаваемой величины к цели (push_smooth с реального времени).
func _smooth(key: String, target: float, dt: float, immediate: bool) -> float:
	if immediate or push_smooth <= 0.0 or not _sm.has(key):
		_sm[key] = target
	else:
		_sm[key] = lerpf(float(_sm[key]), target, 1.0 - exp(-dt / push_smooth))
	return float(_sm[key])


## Изменилось ли заметно (порог eps) с последней отдачи по ключу key.
func _moved(key: String, v: float, eps: float) -> bool:
	if not _pushed.has(key) or absf(float(_pushed[key]) - v) > eps:
		_pushed[key] = v
		return true
	return false


# ---------------- получатели ----------------

func _scene_root() -> Node:
	if not is_inside_tree():
		return null
	if Engine.is_editor_hint():
		var r := get_tree().edited_scene_root
		if r != null and (r == self or r.is_ancestor_of(self)):
			return r
	var cs := get_tree().current_scene
	if cs != null and (cs == self or cs.is_ancestor_of(self)):
		return cs
	return get_tree().root


func _relink() -> void:
	_sky_ref = null
	_ocean_ref = null
	_terrain_ref = null
	_forest_refs = []
	_sky_keys = []
	_sky_last = []
	_restore_fog()
	_pushed.clear()             # новым получателям - всё заново
	_rescan_t = 0.0
	_scan_wait = RESCAN_S
	if is_inside_tree():
		_rescan()


func _path_node(p: NodePath) -> Node:
	if p.is_empty() or not is_inside_tree():
		return null
	return get_node_or_null(p)


## Найти недостающих получателей: по путям, иначе - по сцене (группа неба, свойства и методы).
func _rescan() -> void:
	if not is_inside_tree():
		return
	if _sky_ref == null or not is_instance_valid(_sky_ref) or not _sky_ref.is_inside_tree():
		_sky_ref = _path_node(sky)
		if _sky_ref == null:
			for n in get_tree().get_nodes_in_group(SKY_GROUP):
				if n.has_method("set_cloud_layers"):
					_sky_ref = n
					break
		_sky_keys = []
		_sky_last = []
	var need_scan := false
	if _ocean_ref == null or not is_instance_valid(_ocean_ref) or not _ocean_ref.is_inside_tree():
		_ocean_ref = _path_node(ocean)
		need_scan = need_scan or (_ocean_ref == null and ocean.is_empty())
	if _terrain_ref == null or not is_instance_valid(_terrain_ref) or not _terrain_ref.is_inside_tree():
		_terrain_ref = _path_node(terrain)
		need_scan = need_scan or (_terrain_ref == null and terrain.is_empty())
	_forest_refs = _forest_refs.filter(func(f): return is_instance_valid(f) and (f as Node).is_inside_tree())
	if _forest_refs.is_empty():
		var f := _path_node(forest)
		if f != null:
			_forest_refs = [f]
		need_scan = need_scan or (f == null and forest.is_empty())
	if need_scan:
		var found := {"ocean": null, "terrain": null, "forests": []}
		_walk(_scene_root(), found)
		var got := false
		if _ocean_ref == null and ocean.is_empty() and found["ocean"] != null:
			_ocean_ref = found["ocean"]
			got = true
		if _terrain_ref == null and terrain.is_empty() and found["terrain"] != null:
			_terrain_ref = found["terrain"]
			got = true
		if _forest_refs.is_empty() and forest.is_empty() and not (found["forests"] as Array).is_empty():
			_forest_refs = found["forests"]
			got = true
		# нечего искать (нет моря / растений в сцене) - обходить сцену всё реже
		_scan_wait = RESCAN_S if got else minf(_scan_wait * 2.0, 30.0)
	_link_env()


func _walk(n: Node, found: Dictionary) -> void:
	if n == null:
		return
	if found["ocean"] == null and n.has_method("set_beaufort") and n.has_method("set_wind_from"):
		found["ocean"] = n
	if found["terrain"] == null and "wetness" in n and "snow_wind" in n and "snow" in n:
		found["terrain"] = n
	if "wind" in n and "season" in n and n.has_method("plants"):
		(found["forests"] as Array).append(n)
	for ch in n.get_children():
		_walk(ch, found)


## Небо (TerraSky или узел с теми же методами) или null.
func sky_node() -> Node:
	if _sky_ref != null and is_instance_valid(_sky_ref) and _sky_ref.is_inside_tree():
		return _sky_ref
	if not is_inside_tree():
		return null
	var n := _path_node(sky)
	if n == null:
		for g in get_tree().get_nodes_in_group(SKY_GROUP):
			if g.has_method("set_cloud_layers"):
				n = g
				break
	_sky_ref = n
	return n


func ocean_node() -> Node:
	return _ocean_ref if _ocean_ref != null and is_instance_valid(_ocean_ref) else null


func terrain_node() -> Node:
	return _terrain_ref if _terrain_ref != null and is_instance_valid(_terrain_ref) else null


func forest_nodes() -> Array:
	return _forest_refs.filter(func(f): return is_instance_valid(f))


func environment() -> Environment:
	return _env_ref


## Облака: слои по ключам на постоянных местах (ушедший - remove_layer, снос остальных на месте; новый - в конец),
## дымка облаков по видимости. Только если что-то заметно изменилось.
## 15.11: температура воздуха — небу (тепло света, TerraSky.temp_warmth); отдаётся и при ручных облаках (drive_sky выкл.).
func _push_air_temp() -> void:
	var sk := sky_node()
	if sk != null and "air_temp" in sk and state.has("temp"):
		sk.set("air_temp", float(state["temp"]))


func _push_sky() -> void:
	var sk := sky_node()
	if sk == null:
		return
	var layers: Array = state["cloud_layers"]
	var want := {}
	for l in layers:
		want[str(l["key"])] = l
	var cur: Array = sk.call("get_cloud_layers") if sk.has_method("get_cloud_layers") else []
	if cur.size() != _sky_keys.size():
		_sky_keys = []          # слои правили не мы - разложить заново
		_sky_last = []
	for i in range(_sky_keys.size() - 1, -1, -1):
		if not want.has(_sky_keys[i]):
			if sk.has_method("remove_layer"):
				sk.call("remove_layer", i)
			_sky_keys.remove_at(i)
			if i < _sky_last.size():
				_sky_last.remove_at(i)
	for l in layers:
		if not _sky_keys.has(str(l["key"])):
			_sky_keys.append(str(l["key"]))
	var out := []
	for k in _sky_keys:
		var l: Dictionary = (want[k] as Dictionary).duplicate()
		l.erase("key")
		out.append(l)
	if _layers_differ(out, _sky_last) or out.size() != cur.size():
		sk.call("set_cloud_layers", out)
		_sky_last = out
	# дымка облаков (CL: облако на 1 км уходит в свет воздуха на этом расстоянии): в очень чистом воздухе (после
	# холодного фронта) дальние облака чётче; меньше умолчания неба не ставим (в дождь видимость - туман окружения).
	# Под сплошной облачностью свет воздуха серый (CloudLight) - светлой полосы у горизонта нет и при дымке
	var haze := lerpf(60000.0, 90000.0, smoothstep(40000.0, 70000.0, float(state["vis_air"])))
	if "cloud_haze" in sk and _moved("haze", haze, haze * 0.02):
		sk.set("cloud_haze", haze)


static func _layers_differ(a: Array, b: Array) -> bool:
	if a.size() != b.size():
		return true
	for i in a.size():
		var x: Dictionary = a[i]
		var y: Dictionary = b[i]
		if x["genus"] != y["genus"] or x["species"] != y["species"] or x["seed"] != y["seed"] or x["mammatus"] != y["mammatus"]:
			return true
		if absf(float(x["coverage"]) - float(y["coverage"])) > 0.004 or absf(float(x["density"]) - float(y["density"])) > 0.004:
			return true
		if absf(float(x["life"]) - float(y["life"])) > 0.004 or absf(float(x["base"]) - float(y["base"])) > 8.0:
			return true
		if absf(float(x["thickness"]) - float(y["thickness"])) > 15.0 or absf(float(x["wind_speed"]) - float(y["wind_speed"])) > 0.3:
			return true
		if absf(wrapf(float(x["wind_dir"]) - float(y["wind_dir"]), -180.0, 180.0)) > 1.0:
			return true
	return false


## Вода: море - Бофорт и направление (море само тянет волны и поворачивает плавно); без моря - ветер служебного
## источника волн водоёмов (TerraWater); водоёмы - дождь (рябь капель).
func _push_water(dt: float, immediate: bool) -> void:
	var bf := float(state["beaufort"])
	var wf := float(state["wind_dir"])
	var o := ocean_node()
	if o != null:
		if o.has_method("set_air"):
			o.call("set_air", float(state["temp"]), float(state["rh"]))     # WT9: воздух для тумана над водой
		# температура воды «авто» (W26, тепловой баланс WaterHeat): погода - источник притока тепла моря
		if "heat_forcing" in o and not (o.get("heat_forcing") as Callable).is_valid():
			o.set("heat_forcing", water_forcing)
		if _moved("beaufort", bf, 0.05):
			o.call("set_beaufort", bf)
		if not _pushed.has("wind_from") or absf(wrapf(wf - float(_pushed["wind_from"]), -180.0, 180.0)) > 1.0:
			_pushed["wind_from"] = wf
			o.call("set_wind_from", wf)
	var tw: Script = _water_script()
	if tw != null:
		if o == null:
			tw.set("default_beaufort", bf)
			tw.set("default_wind_from", wf)
			var src = tw.call("wave_source", null)
			if src != null and is_instance_valid(src) and absf(float(src.get("beaufort")) - bf) > 0.05:
				src.call("set_beaufort", bf)
				src.call("set_wind_from", wf)
		var kind := str(state["precip_kind"])
		var p := float(state["precip"])
		var rain := clampf(p / 6.0, 0.0, 1.0) if kind == "rain" or kind == "hail" else (clampf(p / 2.0, 0.0, 1.0) * 0.15 if kind == "snow" else 0.0)
		rain = _smooth("rain", rain, dt, immediate)
		if _moved("rain", rain, 0.01):
			for b in tw.call("bodies"):
				if "rain" in b:
					b.set("rain", rain)


## Погода для теплового баланса воды (TerraOcean.heat_forcing, как StormFX.water_forcing Mariner): воздух, влажность,
## ветер у воды, высота солнца (синус), облачность, игровых секунд на реальную (часы стоят - 0).
func water_forcing() -> Dictionary:
	if state.is_empty():
		return {}
	var o := ocean_node()
	var sk := sky_node()
	var sun := sin(deg_to_rad(float(state["sun_elev"])))
	var ts := time_scale if not paused else 0.0
	if sk != null and use_sky_clock:
		sun = (sk.call("sun_direction") as Vector3).y
		ts = 0.0 if bool(sk.get("paused")) else float(sk.get("time_scale"))
	if _previewing:
		ts = 0.0
	return {"t_air": float(state["temp"]), "rh": float(state["rh"]),
		"wind": float(o.call("wind_speed")) if o != null and o.has_method("wind_speed") else float(state["wind"]),
		"sun": maxf(sun, 0.0), "cloud": float(state["cover"]), "time_scale": ts}


## Слои облаков неба - заново от погоды (после ручных слоев: панель погоды «Облака - авто»).
func resync_sky() -> void:
	_sky_keys = []
	_sky_last = []
	_pushed.erase("haze")
	if is_inside_tree():
		update(0.0, true)


func _water_script() -> Script:
	if not ResourceLoader.exists(WATER_SCRIPT):
		return null
	return load(WATER_SCRIPT) as Script


## Рельеф: мокрость, снег, ветер для снега (°, куда дует, как snow_wind TerraTerrain).
func _push_terrain(dt: float, immediate: bool) -> void:
	var tn := terrain_node()
	if tn == null:
		return
	var wet := _smooth("wetness", float(state["wetness"]), dt, immediate)
	var sn := _smooth("snow", float(state["snow"]), dt, immediate)
	if _moved("wetness", wet, 0.01):
		tn.set("wetness", wet)
	if _moved("snow", sn, 0.01):
		tn.set("snow", sn)
	_push_cover(wet, sn)
	# 15.11: лужи (накопленная вода в низинах) и сила дождя сейчас (круги, стекание) - в рельеф, если он их принимает
	if "puddle" in tn:
		var pu := _smooth("puddle", float(state.get("puddle", 0.0)), dt, immediate)
		if _moved("puddle", pu, 0.005):
			tn.set("puddle", pu)
		if "puddle_k" in tn:
			var pk: Array = state.get("puddle_k", [])
			if pk.size() == 3:
				var out := []
				var ch := false
				for c in 3:
					var v: Vector3 = pk[c]
					var x := _smooth("pk%dx" % c, v.x, dt, immediate)
					ch = _moved("pk%dx" % c, x, 0.005) or ch
					ch = _moved("pk%dy" % c, v.y, 0.5) or ch
					ch = _moved("pk%dz" % c, v.z, 0.01) or ch
					out.append(Vector3(x, v.y, v.z))
				if ch:
					tn.set("puddle_k", out)
		var kd := str(state["precip_kind"])
		var rr := clampf(float(state["precip"]) / 6.0, 0.0, 1.0) if kd == "rain" or kd == "hail" else 0.0
		rr = _smooth("rain_rate", rr, dt, immediate)
		if _moved("rain_rate", rr, 0.01):
			tn.set("rain_rate", rr)
	var to := deg_to_rad(float(state["wind_dir"]) + 180.0)
	var sw := wrapf(rad_to_deg(atan2(-cos(to), sin(to))), -180.0, 180.0)
	if not _pushed.has("snow_wind") or absf(wrapf(sw - float(_pushed["snow_wind"]), -180.0, 180.0)) > 5.0:
		_pushed["snow_wind"] = sw
		tn.set("snow_wind", sw)


var _cover_ours := false


func _push_cover(wet: float, sn: float) -> void:
	if not drive_cover:
		return
	var e := environment()
	if e == null or not ("overhead_map_enabled" in e):      # без ссылок на классы других аддонов: свойство движка
		return
	var want := wet > 0.02 or sn > 0.02
	var on := bool(e.get("overhead_map_enabled"))
	if want and not on:
		e.set("overhead_map_sky_occlusion", 0.0)
		e.set("overhead_map_enabled", true)
		_cover_ours = true
	elif not want and on and _cover_ours:
		e.set("overhead_map_enabled", false)
		_cover_ours = false


## Растения: ветер 0..1 (22 м/с и порывы - 1).
func _push_forest(dt: float, immediate: bool) -> void:
	var fs := forest_nodes()
	if fs.is_empty():
		return
	var u := float(state["wind"])
	var g := float(state["gust"])
	var w := _smooth("forest", clampf((u + 0.35 * (g - u)) / 22.0, 0.0, 1.0), dt, immediate)
	if _moved("forest", w, 0.02):
		for f in fs:
			f.set("wind", w)


func _link_env() -> void:
	var e: Environment = null
	var we := _path_node(world_environment) as WorldEnvironment
	if we == null:
		var sk := sky_node()
		if sk != null and sk.has_method("world_env"):
			we = sk.call("world_env") as WorldEnvironment
	if we == null:
		we = _find_we(_scene_root())
	if we != null:
		e = we.environment
	if e != _env_ref:
		_restore_fog()
		_env_ref = e
		if e != null:
			_fog_base = {"fog_density": e.fog_density, "fog_height": e.fog_height,
				"fog_height_density": e.fog_height_density, "volumetric_fog_density": e.volumetric_fog_density,
				"fog_sky_affect": e.fog_sky_affect}


static func _find_we(n: Node) -> WorldEnvironment:
	if n == null:
		return null
	if n is WorldEnvironment:
		return n
	for ch in n.get_children():
		var r := _find_we(ch)
		if r != null:
			return r
	return null


## Вернуть окружению его туман (уход узла, смена окружения, drive_fog выкл.).
func _restore_fog() -> void:
	if _env_ref != null and not _fog_base.is_empty():
		_env_ref.fog_density = float(_fog_base["fog_density"])
		_env_ref.fog_height = float(_fog_base["fog_height"])
		_env_ref.fog_height_density = float(_fog_base["fog_height_density"])
		_env_ref.volumetric_fog_density = float(_fog_base["volumetric_fog_density"])
		_env_ref.fog_sky_affect = float(_fog_base["fog_sky_affect"])
	_pushed.erase("fog_density")
	_pushed.erase("fog_sky")
	_pushed.erase("fog_height_density")
	_pushed.erase("vfog")


## Туман окружения (бережно - поверх своего тумана сцены): дымка и осадки - добавка к плотности по видимости
## (σ = 3.912 / V сверх ясного воздуха); приземный туман - высотный туман слоем до fog_level + fog_top и плотность,
## когда камера в слое (как SeaFog Mariner); объёмный туман - чуть гуще в дождь и в тумане.
func _push_fog(dt: float, immediate: bool) -> void:
	var e := _env_ref
	if e == null or _fog_base.is_empty():
		return
	var k := fog_strength
	var sig_air := maxf(3.912 / maxf(float(state["vis_air"]), 50.0) - WeatherModel.SIGMA_CLEAR, 0.0) * 0.6 * k
	var fog := float(state["fog"])
	var fd := 3.912 * pow(fog, 1.5) / 150.0 * k
	var top := fog_level + float(state["fog_top"])
	var ins := 1.0
	var cam := get_viewport().get_camera_3d() if is_inside_tree() and not Engine.is_editor_hint() else null
	if cam != null and fog > 0.0:
		var h := float(state["fog_top"])
		ins = 1.0 - smoothstep(h * 0.85, h * 1.3 + 2.0, cam.global_position.y - fog_level)
	# «Вода» (WT9): туман над водой (SeaFog - парение, адвективный по температуре воды и воздуха) - берётся слой
	# гуще (свой приземный или над водой)
	var o := ocean_node()
	if o != null and o.has_method("sea_fog_layer"):
		var sl: Dictionary = o.call("sea_fog_layer")
		if float(sl["density"]) > fd:
			fd = float(sl["density"])
			top = float(sl["top"])
			ins = float(sl["inside"])
	# LF: туман по рельефу рисует местный объём (низины гуще, бугры тоньше) - общий слой тоньше, остаётся даль
	if _push_local_fog(dt):
		fd *= lerpf(1.0, 0.4, clampf(local_fog_valley, 0.0, 1.0))
	var dens := float(_fog_base["fog_density"]) + sig_air
	# 20.11: капли в воздухе: видимость в ливень — сотни метров (пелена), в слабый дождь — несколько километров
	var rr := clampf(float(state["precip"]) / 6.0, 0.0, 1.0) if str(state["precip_kind"]) != "snow" else 0.0
	if rain_fx_level >= 0.0:
		rr = rain_fx_level
	if rr > 0.0:
		dens += 3.912 / lerpf(5000.0, 450.0, pow(rr, 0.8)) * smoothstep(0.0, 0.15, rr) * k
	dens = maxf(dens, fd * lerpf(0.15, 1.0, ins))
	dens = _smooth("fog_density", dens, dt, immediate)
	if _moved("fog_density", dens, maxf(dens * 0.01, 1e-6)):
		e.fog_density = dens
	var hd := _smooth("fog_height_density", fd * (1.0 - 0.7 * ins) if fd > 1e-6 else 0.0, dt, immediate)
	if hd > 1e-6:
		e.fog_height = top
		if _moved("fog_height_density", hd, maxf(hd * 0.01, 1e-6)):
			e.fog_height_density = hd
	elif _pushed.has("fog_height_density"):
		e.fog_height = float(_fog_base["fog_height"])
		e.fog_height_density = float(_fog_base["fog_height_density"])
		_pushed.erase("fog_height_density")
	# в дождь, снег и туман небо у горизонта тонет в мгле (цвет тумана - от неба, TerraSky.drive_fog)
	var murk := maxf(maxf(0.6 * smoothstep(-12000.0, -2000.0, -float(state["vis_air"])), 0.8 * fog * ins), 0.7 * rr) * minf(k, 1.0)
	var ska := _smooth("fog_sky", maxf(float(_fog_base["fog_sky_affect"]), murk), dt, immediate)
	if _moved("fog_sky", ska, 0.01):
		e.fog_sky_affect = ska
	var p := float(state["precip"])
	var vfd := float(_fog_base["volumetric_fog_density"]) + (0.0012 * clampf(p / 6.0, 0.0, 1.0) + 0.006 * rr + 0.004 * fog * ins) * k * (1.0 - 0.6 * haze_near)
	vfd = _smooth("vfog", vfd, dt, immediate)
	if _moved("vfog", vfd, maxf(vfd * 0.01, 1e-6)):
		e.volumetric_fog_density = vfd


## LF: местный туман - силы по погоде (туман, парение воды, мокрость, влажность, утро) в TerraLocalFog; true - узел
## есть и рисует. Узел - в игре, при объёмном тумане окружения.
func _push_local_fog(dt: float) -> bool:
	var e := _env_ref
	if Engine.is_editor_hint() or e == null or not e.volumetric_fog_enabled or not is_inside_tree():
		if local_fog != null and is_instance_valid(local_fog):
			local_fog.visible = false
		return false
	if local_fog == null or not is_instance_valid(local_fog):
		local_fog = TerraLocalFog.new()
		local_fog.name = "LocalFog"
		add_child(local_fog)
	var lf := local_fog
	lf.terrain = terrain_node()
	var k := fog_strength
	var fog := float(state["fog"])
	var ta := float(state["temp"])
	var rh := float(state.get("rh", 0.7))
	var wind := float(state.get("wind", 0.0))
	var elev := float(state.get("sun_elev", 30.0))
	# туман по рельефу: радиационный (погода), слой - доля высоты тумана
	lf.valley = 0.028 * pow(fog, 1.2) * k * local_fog_valley
	lf.valley_h = 10.0 + 0.3 * float(state["fog_top"])
	# парение: вода теплее воздуха (море - своя температура; водоёмы - средняя воздуха за сутки + 1.5 °C), штиль, сыро
	var tw := ta
	var o := ocean_node()
	if o != null and o.has_method("water_temp"):
		tw = float(o.call("water_temp"))
	else:
		var tn := now()
		if absf(tn - float(_lf_tw["t"])) > 0.25:
			var s := 0.0
			for h in [3.0, 9.0, 15.0, 21.0]:
				s += float(model.state_at(tn - h)["temp"])
			_lf_tw = {"t": tn, "tw": s / 4.0 + 1.5}
		tw = float(_lf_tw["tw"])
	var dT := tw - ta
	var st := 0.06 * clampf((dT - 2.0) / 8.0, 0.0, 1.0) * (1.0 - smoothstep(2.0, 6.0, wind)) * smoothstep(0.5, 0.9, rh)
	lf.steam = (st + 0.04 * fog) * k * local_fog_water
	lf.steam_h = 3.0 + 6.0 * fog + 4.0 * clampf((dT - 2.0) / 10.0, 0.0, 1.0)
	# лесная дымка: всегда немного, после дождя и в тумане - гуще, утром при сырости - лучи
	var dawn := (1.0 - smoothstep(6.0, 25.0, elev)) * smoothstep(-3.0, 2.0, elev)
	lf.haze = (0.005 + 0.01 * float(state["wetness"]) + 0.012 * fog + 0.012 * smoothstep(0.7, 0.95, rh) * dawn) * k * local_fog_forest
	lf.haze_h = 22.0
	var wd := deg_to_rad(float(state.get("wind_dir", 0.0)) + 180.0)
	lf.wind = Vector2(sin(wd), -cos(wd)) * wind * 0.5
	# отражённый свет: прямой свет неба (TerraSky.sun_col_lin) x доля
	var sc := Vector3.ZERO
	if _sky_ref != null and is_instance_valid(_sky_ref) and "sun_col_lin" in _sky_ref:
		sc = _sky_ref.sun_col_lin
	lf.bounce = sc * 0.06 * local_fog_bounce
	var ac := Vector3.ZERO
	if _sky_ref != null and is_instance_valid(_sky_ref) and "amb_col_lin" in _sky_ref:
		ac = _sky_ref.amb_col_lin
	lf.multi = (ac * 0.25 + sc * 0.04) * k
	return lf.active()


# ---------------- крючки WS5 ----------------

## Где идут ливни (башни Cb, мощные кучевые) в квадрате вокруг center (мир xz) с полустороной radius:
## [{pos: Vector2, genus, rate (мм/ч)}] - для полос дождя и молний (WS5). Без неба «Облака» - [].
func precip_cells(center: Vector2, radius: float) -> Array:
	var sk := sky_node()
	if sk == null or not ResourceLoader.exists(CLOUD_LAYERS_SCRIPT) or state.is_empty():
		return []
	var cls: Script = load(CLOUD_LAYERS_SCRIPT)
	var out := []
	var lays: Array = sk.call("get_cloud_layers")
	for i in lays.size():
		var l: Dictionary = lays[i]
		var g := str(l["genus"])
		if not (g == "Cb" or (g == "Cu" and float(l["life"]) > 0.7)):
			continue
		var dr: Vector2 = sk.call("layer_drift", i) if sk.has_method("layer_drift") else Vector2.ZERO
		var rate := float(state["precip_conv"]) if g == "Cb" else float(state["precip_conv"]) * 0.2
		for c in cls.call("cell_centers", l, dr, center, radius):
			out.append({"pos": c, "genus": g, "rate": rate})
	return out


# ---------------- подписи ----------------

const DIRS16 := ["С", "ССВ", "СВ", "ВСВ", "В", "ВЮВ", "ЮВ", "ЮЮВ", "Ю", "ЮЮЗ", "ЮЗ", "ЗЮЗ", "З", "ЗСЗ", "СЗ", "ССЗ"]
const KIND_RU := {"none": "без осадков", "rain": "дождь", "snow": "снег", "hail": "град"}


## Румб по направлению «откуда»: «ЮЗ».
static func dir_name(deg: float) -> String:
	return DIRS16[int(roundf(fposmod(deg, 360.0) / 22.5)) % 16]


## Главные роды облаков состояния (по покрытию): «Cs, As, Ci».
static func genera_text(s: Dictionary, n := 3) -> String:
	var ls: Array = (s.get("cloud_layers", []) as Array).duplicate()
	ls.sort_custom(func(a, b): return float(a["coverage"]) * minf(float(a["density"]), 1.0) > float(b["coverage"]) * minf(float(b["density"]), 1.0))
	var out := []
	for l in ls:
		var nm := str(l["genus"])
		if str(l["species"]) != "" and l["genus"] in ["Ci", "Ac", "As", "Cu", "Cb", "St"]:
			nm += " " + _sp_short(str(l["species"]))
		if not out.has(nm):
			out.append(nm)
		if out.size() >= n:
			break
	return ", ".join(out) if not out.is_empty() else "ясно"


static func _sp_short(sp: String) -> String:
	return {"uncinus": "unc", "fibratus": "fib", "castellanus": "cas", "lenticularis": "len", "translucidus": "trans",
		"opacus": "op", "humilis": "hum", "mediocris": "med", "congestus": "cong", "capillatus": "cap", "calvus": "calv",
		"nebulosus": "neb", "fractus": "fra", "stratiformis": "str"}.get(sp, sp)


## Осадки словами: «дождь 2.8 мм/ч», «без осадков».
static func precip_text(s: Dictionary) -> String:
	var k := str(s.get("precip_kind", "none"))
	if k == "none":
		return KIND_RU["none"]
	return "%s %.1f мм/ч" % [KIND_RU.get(k, k), float(s.get("precip", 0.0))]


## Видимость словами: «40 км», «800 м».
static func vis_text(v: float) -> String:
	return ("%d км" % roundi(v / 1000.0)) if v >= 10000.0 else (("%.1f км" % (v / 1000.0)) if v >= 1000.0 else "%d м" % roundi(v))


## Строка состояния: давление, температура, ветер, облака, осадки, видимость.
static func summary_text(s: Dictionary) -> String:
	if s.is_empty():
		return "—"
	return "%d гПа · %.0f °C · ветер %.0f м/с %s (%.0f Б), порывы %.0f · %s · %s · видимость %s" % [
		roundi(float(s["pressure"])), float(s["temp"]), float(s["wind"]), dir_name(float(s["wind_dir"])),
		float(s["beaufort"]), float(s["gust"]), genera_text(s), precip_text(s), vis_text(float(s["visibility"]))]


## Что придёт: «тёплый фронт через 23 ч».
func coming_text(horizon := 48.0) -> String:
	var c := coming(horizon)
	if c.is_empty():
		return "без перемен"
	var out := []
	for x in c:
		out.append("%s через %s" % [str(x["ru"]).to_lower(), WeatherClock.offset_text(float(x["in_h"])).trim_prefix("+")])
	return ", ".join(out)


## Строка для панелей: сценарий, время, сводка.
func status_text() -> String:
	var t := display_time()
	var s := "«%s» · %s" % [WeatherScenarios.title(scenario), WeatherClock.hhmm(t)]
	if _previewing:
		s += " (смотрим %s)" % WeatherClock.offset_text(preview_offset)
	return s + "\n" + summary_text(state)
