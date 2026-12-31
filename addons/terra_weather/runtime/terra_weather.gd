@tool
@icon("res://addons/terra_weather/icon_weather.svg")
class_name TerraWeather
extends Node
## «Погода» - общее состояние мира, которое читают материалы: время года, температура, осадки, ветер и то, что они
## сделали с землёй (мокро, лужи, сухо, лёд, снег).
## Модель - WeatherModel: state_at(t) - чистая функция (зерно, сценарий и события, место, закрепления, t), поэтому её
## можно спросить на любой момент, прошлый и будущий. Время - абсолютные часы (WeatherClock).
##
## Кто читает:
##  * рельеф: узлы группы terra_terrain с методом set_weather_ground (TerraTerrain) получают землю по высотным поясам;
##  * материалы редактора (BpMaterial) - bind_material(материал, states из compile): каналы состояний «мокро», «сухо»,
##    «лёд», «снег», «лужи» по их именам (BpStateChannels.role);
##  * остальные (вода, звук, деревья) - сами: группа terra_weather, поле state, сигнал state_changed.
## Ссылок на классы других аддонов, кроме редактора материалов, нет.
##
## Перенесено из старой Terra (ветка old, runtime/terra_weather.gd) без неба, облаков, тумана, воды и растений: они
## вернутся своими этапами.

signal state_changed(state: Dictionary)
signal scenario_changed(id: String)

const GROUP := &"terra_weather"
const TERRAIN_GROUP := &"terra_terrain"
const SPINUP_H := 72.0                 ## ч до сценария: от них считается земля

@export_group("Сценарий")
## Сценарий (id из data/weather_scenarios.json). «climate» - погода идёт сама, по сезону и месту. Смена в инспекторе -
## применить от «сейчас».
@export var scenario := "climate":
	set(v):
		var old := scenario
		scenario = v
		if _ready_done and v != old and not _applying:
			apply_scenario(v)
## Зерно погоды: другое число - другая последовательность дождей, ветра и тепла.
@export var seed := 1:
	set(v):
		seed = v
		_changed()
## Влажность климата: 0 - пустыня, 1 - умеренный, 2 - очень дождливый.
@export_range(0.0, 3.0, 0.05) var humidity := 1.0:
	set(v):
		humidity = v
		_changed()
## Абсолютные часы применения сценария: события - от них.
@export var scenario_t0 := 0.0:
	set(v):
		scenario_t0 = v
		_changed()
## Воздушная масса (WeatherModel.AIRMASS): поправка температуры temp, ветер wind и т. д.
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

@export_group("Время и место")
@export var year := 2026:
	set(v):
		year = v
		_changed_time()
## День года: 1 - 1 января, 172 - середина лета, 355 - середина зимы (северное полушарие).
@export_range(1, 366) var day_of_year := 110:
	set(v):
		day_of_year = v
		_changed_time()
@export_range(0.0, 24.0, 0.01) var time_of_day := 13.0:
	set(v):
		time_of_day = v
		_changed_time()
## Игровых секунд на реальную (часы идут только в игре). 3600 - час в секунду.
@export_range(0.0, 86400.0, 0.1, "exp", "or_greater") var time_scale := 1.0
@export var paused := false
## Место: широта и долгота, °. От широты зависят длина дня и холод зимы.
@export_range(-90.0, 90.0, 0.01) var latitude := 50.0:
	set(v):
		latitude = v
		_changed()
@export_range(-180.0, 180.0, 0.01) var longitude := 30.0:
	set(v):
		longitude = v
		_changed()
## Высота, для которой даны температура и состояние, м. Рельеф сам берёт погоду своей высоты.
@export_range(-100.0, 5000.0, 1.0) var altitude := 0.0:
	set(v):
		altitude = v
		_changed()

@export_group("Кому")
## Рельеф: пока включено, ползунки «Состояния земли» узла TerraTerrain не действуют.
@export var drive_terrain := true:
	set(v):
		drive_terrain = v
		if _ready_done and not v:
			_release_terrain()
		_changed()
## Погода действует и в редакторе.
@export var editor_preview := true:
	set(v):
		editor_preview = v
		if _ready_done and not v and Engine.is_editor_hint():
			_release_terrain()
		_changed()

var model := WeatherModel.new()
var state := {}                        ## последнее состояние (на display_time()); ключи - WeatherModel.state_at
var preview_offset := 0.0              ## ч: «смотреть на» сейчас + столько
var update_interval := 0.25            ## с реального времени между пересчётами

var _ready_done := false
var _applying := false
var _dirty := true
var _t_acc := 0.0
var _last_t := NAN
var _driven: Array[Node] = []          ## рельефы, которым отдано состояние
var _bound: Array = []                 ## [WeakRef на материал, {роль -> id канала}]


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	_ready_done = true
	if scenario_t0 == 0.0 and events.is_empty() and scenario != "":
		apply_scenario(scenario)
	else:
		update()


func _exit_tree() -> void:
	_release_terrain()


# ---------------- время ----------------

## «Сейчас», абсолютные часы (WeatherClock).
func now() -> float:
	return WeatherClock.hours_from_date(year, day_of_year, time_of_day)


## Момент, который показывают рельеф и материалы: сейчас + preview_offset.
func display_time() -> float:
	return now() + preview_offset


## Поставить часы на момент t (абсолютные часы).
func set_time(t: float) -> void:
	var d := WeatherClock.date_from_hours(t)
	year = d[0]
	day_of_year = d[1]
	time_of_day = d[2]


## Часы идут на delta секунд реального времени.
func advance(delta: float) -> void:
	if not paused and delta > 0.0 and time_scale > 0.0:
		set_time(now() + delta * time_scale / 3600.0)


# ---------------- сценарии, события, закрепления ----------------

## Применить сценарий от «сейчас»: воздушная масса и события. false - нет такого.
func apply_scenario(id: String) -> bool:
	var sc := WeatherScenarios.find(id)
	if sc.is_empty():
		push_warning("TerraWeather: нет сценария «%s»" % id)
		return false
	_applying = true
	scenario = id
	_applying = false
	scenario_t0 = now()
	airmass = (sc.get("airmass", {}) as Dictionary).duplicate(true)
	var evs: Array[Dictionary] = []
	evs.assign(WeatherScenarios.build_events(sc, scenario_t0))
	events = evs
	scenario_changed.emit(id)
	update()
	return true


## Добавить событие через in_h часов от сейчас. Тип - WeatherModel.EVENT_TYPES.
func add_event(type: String, in_h: float, intensity := 1.0, extra := {}) -> void:
	var ev := {"type": type, "t": now() + in_h, "intensity": intensity,
		"dir": float(WeatherModel.EVENT_TYPES.get(type, {}).get("dir", 0.0))}
	ev.merge(extra, true)
	events.append(ev)
	_changed()


func is_pinned(key: String) -> bool:
	return overrides.has(key)


## Закрепить величину (WeatherModel.PINNABLE) вручную.
func pin(key: String, value: Variant) -> void:
	overrides[key] = value
	_changed()


func unpin(key: String) -> void:
	if overrides.erase(key):
		_changed()


## Настройки поменялись: модель - заново.
func _changed() -> void:
	_dirty = true
	_last_t = NAN


func _changed_time() -> void:
	_last_t = NAN


func _sync_model() -> void:
	if not _dirty:
		return
	_dirty = false
	for k: String in ["seed", "latitude", "longitude", "altitude", "humidity", "airmass", "events", "overrides"]:
		model.set(k, get(k))
	model.climate = bool(WeatherScenarios.find(scenario).get("climate", false))
	model.history = true
	model.anchor = scenario_t0 - SPINUP_H
	model.invalidate()


# ---------------- запросы ----------------

## Состояние на момент t (абсолютные часы) - WeatherModel.state_at.
func state_at(t: float) -> Dictionary:
	_sync_model()
	return model.state_at(t)


## Ветер у земли, м/с, куда дует: (x, z) сцены. Север - −Z, восток - +X.
func wind_vector() -> Vector2:
	var a := deg_to_rad(float(state.get("wind_dir", 0.0)) + 180.0)
	return Vector2(sin(a), -cos(a)) * float(state.get("wind", 0.0))


## Ход погоды для графика: часы from_h..to_h от сейчас шагом step.
func timeline(from_h := -48.0, to_h := 48.0, step := 1.0) -> Array:
	_sync_model()
	var n0 := now()
	var out := []
	var h := from_h
	while h <= to_h + 1e-6:
		var s := model.state_at(n0 + h)
		out.append({"dt": h, "temp": s["temp"], "wind": s["wind"], "gust": s["gust"], "precip": s["precip"],
			"kind": s["precip_kind"], "lightning": s["lightning"], "wetness": s["wetness"], "puddle": s["puddle"],
			"dry": s["dry"], "ice": s["ice"], "snow": s["snow"]})
		h += step
	return out


# ---------------- кадр ----------------

func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		if not editor_preview:
			return
	else:
		advance(delta)
	_t_acc += delta
	if _t_acc >= update_interval or is_nan(_last_t) or absf(display_time() - _last_t) > 2.0 / 60.0:
		_t_acc = 0.0
		update()


## Пересчитать состояние на display_time() и раздать.
func update() -> void:
	if not is_inside_tree():
		return
	_sync_model()
	var t := display_time()
	if t != _last_t:
		_last_t = t
		state = model.state_at(t)
		state_changed.emit(state)
	push()


## Раздать текущее состояние рельефу и материалам.
func push() -> void:
	if state.is_empty() or (Engine.is_editor_hint() and not editor_preview):
		return
	if drive_terrain:
		var g: Dictionary = state["ground"].duplicate()
		g["rain"] = rain_rate(state)
		_driven.assign(get_tree().get_nodes_in_group(TERRAIN_GROUP).filter(
			func(n: Node) -> bool: return n.has_method(&"set_weather_ground")))
		for n in _driven:
			n.call(&"set_weather_ground", g)
	var alive := []
	for b: Array in _bound:
		var m: ShaderMaterial = (b[0] as WeakRef).get_ref()
		if m != null:
			_push_material(m, b[1])
			alive.append(b)
	_bound = alive


func _release_terrain() -> void:
	for n in _driven:
		if is_instance_valid(n):
			n.call(&"set_weather_ground", {})
	_driven.clear()


## Сила дождя 0..1 для кругов на воде: 1 - от 6 мм/ч; снег кругов не даёт.
static func rain_rate(s: Dictionary) -> float:
	return clampf(float(s["precip"]) / 6.0, 0.0, 1.0) if s["precip_kind"] in ["rain", "hail"] else 0.0


# ---------------- материалы ----------------

## Материал, собранный редактором материалов, получает состояния от погоды: states - поле states результата
## BpMaterial.compile ([{name, id}]). Канал узнаётся по имени (BpStateChannels.role); канал с чужим именем («Мёртвая
## кора») погода не трогает. Ссылка на материал слабая: отвязывать не нужно. Возвращает число узнанных каналов.
func bind_material(m: ShaderMaterial, states: Array) -> int:
	var by_role := {}
	for st: Dictionary in states:
		var r := BpStateChannels.role(str(st["name"]))
		if r != &"":
			by_role[st["id"]] = r
	if by_role.is_empty():
		return 0
	_bound = _bound.filter(func(b: Array) -> bool: return (b[0] as WeakRef).get_ref() != m)
	_bound.append([weakref(m), by_role])
	if not state.is_empty():
		_push_material(m, by_role)
	return by_role.size()


func _push_material(m: ShaderMaterial, by_role: Dictionary) -> void:
	var tr: Vector4 = state["ground"]["trend"]
	var v := {&"wet": [state["wetness"], tr.x], &"dry": [state["dry"], tr.y], &"ice": [state["ice"], tr.z],
		&"snow": [state["snow"], tr.w], &"puddles": [state["puddle"], tr.x]}
	for id: String in by_role:
		var a: Array = v[by_role[id]]
		m.set_shader_parameter("uState_" + id, a[0])
		m.set_shader_parameter("uTrend_" + id, a[1])


# ---------------- подписи ----------------

const DIRS16 := ["С", "ССВ", "СВ", "ВСВ", "В", "ВЮВ", "ЮВ", "ЮЮВ", "Ю", "ЮЮЗ", "ЮЗ", "ЗЮЗ", "З", "ЗСЗ", "СЗ", "ССЗ"]
const KIND_RU := {"none": "без осадков", "rain": "дождь", "snow": "снег", "hail": "град"}


## Румб по направлению «откуда»: «ЮЗ».
static func dir_name(deg: float) -> String:
	return DIRS16[int(roundf(fposmod(deg, 360.0) / 22.5)) % 16]


## Осадки словами: «дождь 2.8 мм/ч», «без осадков».
static func precip_text(s: Dictionary) -> String:
	var k := str(s.get("precip_kind", "none"))
	return KIND_RU["none"] if k == "none" else "%s %.1f мм/ч" % [KIND_RU.get(k, k), float(s.get("precip", 0.0))]


## Что придёт: «холодный фронт через 6 ч».
func coming_text(horizon := 48.0) -> String:
	_sync_model()
	var out := []
	for x: Dictionary in model.coming(now(), horizon):
		out.append("%s через %s" % [str(x["ru"]).to_lower(), WeatherClock.offset_text(float(x["in_h"])).trim_prefix("+")])
	return ", ".join(out) if not out.is_empty() else "без перемен"
