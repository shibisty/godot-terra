class_name WeatherScenarios
## WS4 (план погоды и облаков Terra): каталог сценариев погоды (data/weather_scenarios.json) - воздушная масса и
## события от «сейчас» (in - через столько часов, at_hour - ближайшее такое время суток). build_events переводит их
## в абсолютные часы (WeatherClock): сценарий, применённый в момент t0, дальше - обычная цепь состояний.

const PATH := "res://addons/terra_weather/data/weather_scenarios.json"

static var _list: Array = []
static var _index := {}


## Каталог: [{id, ru, en, airmass, events}].
static func load_all() -> Array:
	if not _list.is_empty():
		return _list
	var f := FileAccess.open(PATH, FileAccess.READ)
	if f == null:
		push_warning("WeatherScenarios: нет " + PATH)
		return _list
	var j = JSON.parse_string(f.get_as_text())
	if j is Dictionary and j.get("scenarios") is Array:
		_list = j["scenarios"]
	_index.clear()
	for i in _list.size():
		_index[str(_list[i].get("id", ""))] = i
	return _list


## Сценарий по id или пусто.
static func find(id: String) -> Dictionary:
	load_all()
	return _list[_index[id]] if _index.has(id) else {}


## [[id, название]] по порядку каталога.
static func list() -> Array:
	var out := []
	for s in load_all():
		out.append([str(s.get("id", "")), str(s.get("ru", s.get("id", "")))])
	return out


static func ids() -> Array:
	return load_all().map(func(s): return str(s.get("id", "")))


## Название сценария по-русски.
static func title(id: String) -> String:
	var s := find(id)
	return str(s.get("ru", id)) if not s.is_empty() else id


## События сценария sc в абсолютных часах для «сейчас» = t0: [{type, t, intensity, dir, ...}].
static func build_events(sc: Dictionary, t0: float) -> Array:
	var out: Array = []
	for src in sc.get("events", []):
		var ev: Dictionary = (src as Dictionary).duplicate(true)
		var t := t0
		if ev.has("at_hour"):
			t = WeatherClock.next_hour(t0, float(ev["at_hour"]), float(ev.get("min_lead", 0.0)))
		elif ev.has("in"):
			t = t0 + float(ev["in"])
		ev.erase("in")
		ev.erase("at_hour")
		ev.erase("min_lead")
		ev["t"] = t
		if not ev.has("intensity"):
			ev["intensity"] = 1.0
		if not ev.has("dir"):
			ev["dir"] = float(WeatherModel.EVENT_TYPES.get(str(ev.get("type", "")), {}).get("dir", 0.0))
		out.append(ev)
	return out
