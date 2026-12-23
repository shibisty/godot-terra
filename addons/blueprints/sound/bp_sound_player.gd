@tool
class_name BpSoundPlayer
extends Node
## Звуковой граф во время игры (и в верстаке): компилирует граф (`BpSound`), запускает программу в `BpSoundNative`
## через `AudioStreamPlayer` с потоком `BpSoundStream` и каждый кадр подаёт ей входы: погоду, каналы состояний
## (идут к целям со своими скоростями, `BpSoundStates`), параметры, триггеры, удары снаружи. То же, что делает
## страница редактора звука с AudioWorklet (sound-editor/src/app/app.ts, audio.ts).
##
##     var snd := BpSoundPlayer.new()
##     add_child(snd)
##     snd.load_bundle(JSON.parse_string(FileAccess.get_file_as_string("res://rain.sound.json")))
##     snd.play()
##     snd.set_terra_weather(weather.state)          # TerraWeather: precip, wind, temp, rh 0..1, precip_kind "rain"…
##     particle_world.sound = snd                     # удары частиц (узел «Звук удара») -> узлы «Удары частиц»

signal compiled(result: Dictionary)

const BUNDLE_FORMAT := "sound-blueprints"
const BUNDLE_VERSION := 1

var registry: BpRegistry
var engine := BpSoundNative.new()
var stream := BpSoundStream.new()
var audio := AudioStreamPlayer.new()
## Граф и результат компиляции (`BpSound.compile`).
var blueprint: Dictionary = {}
var result: Dictionary = {}
## Погода (ключи `BpSoundWeather.WEATHER`) и сценарий, из которого она взята ("" - своя).
var weather := BpSoundWeather.default_weather()
var weather_preset := ""
var channels := BpSoundStates.new()
var stored_states := {}
## Значения параметров по имени (узлы «Параметр»).
var params := {}
## Пробный поток падающих частиц (`BpSoundFeed`).
var feed := BpSoundFeed.DEFAULT.duplicate()
var seed := 1
var playing := false
## Последние уровни: LAeq, LZeq (дБ SPL), пик (Па), нагрузка (доля времени звука).
var laeq := NAN
var lzeq := NAN
var peak := NAN
var load := 0.0
var meter_values := PackedFloat64Array()
## Удары для карты: [x, z, дБ, вид, время].
var hits: Array = []
var time := 0.0
var error := ""
## Считать звук самому, по кадрам (без звуковой карты: кадры стенда, проверки).
var pump := false

var _sent := {}
var _meter_t := 0.0


func _init(reg: BpRegistry = null) -> void:
	registry = reg if reg != null else BpSound.registry()
	stream.engine = engine
	audio.stream = stream
	audio.name = "Audio"


func _ready() -> void:
	add_child(audio)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and is_instance_valid(audio) and audio.get_parent() == null:
		audio.free()


## Частота дискретизации программы: частота микшера Godot.
func sample_rate() -> float:
	return AudioServer.get_mix_rate()


## Граф и его настройки прослушивания (preview веба: weather, weatherPreset, states, params, feed, monitor).
func load_graph(bp: Dictionary, preview: Dictionary = {}) -> Dictionary:
	if preview.get("weatherPreset") is String and BpSoundWeather.PRESETS.has(preview["weatherPreset"]):
		weather_preset = preview["weatherPreset"]
		weather = BpSoundWeather.default_weather()
		weather.merge(BpSoundWeather.PRESETS[weather_preset], true)
	if preview.get("weather") is Dictionary:
		for k in preview["weather"]:
			var v: Variant = preview["weather"][k]
			if v is float or v is int:
				weather[k] = float(v)
		if not preview.has("weatherPreset"):
			weather_preset = ""
	stored_states = BpSoundStates.revive_settings(preview.get("states"))
	params = {}
	if preview.get("params") is Dictionary:
		for k in preview["params"]:
			if preview["params"][k] is float or preview["params"][k] is int:
				params[k] = float(preview["params"][k])
	feed = BpSoundFeed.revive(preview.get("feed"))
	if preview.get("monitor") is float or preview.get("monitor") is int:
		engine.set_monitor_db(float(preview["monitor"]))
	channels = BpSoundStates.new()
	return set_graph(bp)


## Файл веба / верстака: `{ format: "sound-blueprints", version, blueprint, preview }` или голый граф.
func load_bundle(data: Variant) -> Dictionary:
	var parsed := parse_bundle(data)
	if parsed.is_empty():
		error = "Not a Sound Blueprints graph or bundle"
		return {}
	return load_graph(parsed["blueprint"], parsed.get("preview", {}))


static func parse_bundle(data: Variant, reg: BpRegistry = null) -> Dictionary:
	if not (data is Dictionary):
		return {}
	var is_bundle: bool = data.has("blueprint")
	if is_bundle and data.get("format") != null and data["format"] != BUNDLE_FORMAT:
		return {}
	if is_bundle and (data.get("version") is float or data.get("version") is int) and float(data["version"]) > BUNDLE_VERSION:
		return {}
	var raw: Variant = data["blueprint"] if is_bundle else data
	if not (raw is Dictionary) or not (raw.get("nodes") is Array):
		return {}
	var bp: Dictionary = raw.duplicate(true)
	if bp.get("type") == null:
		bp["type"] = BpSound.TYPE
	var out := {"blueprint": BpSchema.normalize_blueprint(bp, reg if reg != null else BpSound.registry())}
	if is_bundle and data.get("preview") is Dictionary:
		out["preview"] = data["preview"]
	return out


## Файл для сохранения: граф и настройки прослушивания.
func bundle(monitor_db: float = 0.0) -> Dictionary:
	var preview := {"weather": weather.duplicate(), "states": channels.settings(), "params": params.duplicate(), "feed": feed.duplicate(), "monitor": monitor_db}
	if weather_preset != "":
		preview["weatherPreset"] = weather_preset
	var st := stored_states.duplicate()
	st.merge(preview["states"], true)
	preview["states"] = st
	return {"format": BUNDLE_FORMAT, "version": BUNDLE_VERSION, "blueprint": blueprint, "preview": preview}


## Новый граф: компиляция, каналы, программа (если звучит - с перекрёстным затуханием старой).
func set_graph(bp: Dictionary, title: Callable = Callable()) -> Dictionary:
	blueprint = bp
	var opts := {}
	if title.is_valid():
		opts["title"] = title
	result = BpSound.compile(bp, registry, opts)
	channels.sync(result["channels"], stored_states)
	meter_values = PackedFloat64Array()
	if playing:
		send_program()
	compiled.emit(result)
	return result


func param_value(name: String, def: float) -> float:
	return params.get(name, def)


## Текущее значение каждого входа программы.
func value_of(p: Dictionary) -> float:
	match p["kind"]:
		"weather":
			return weather.get(p["name"], p["default"])
		"state":
			var c: Variant = channels.get_channel(p["name"])
			return c["value"] if c != null else 0.0
		"trend":
			var c: Variant = channels.get_channel(p["name"])
			return c["trend"] if c != null else 0.0
	return param_value(p["name"], p["default"])


func send_program() -> bool:
	if result.is_empty() or result["has_errors"]:
		return false
	error = engine.load(result["program"], sample_rate(), seed, seed + 0x5bd1e995)
	if error != "":
		push_warning("BpSoundPlayer: " + error)
		return false
	_sent = {}
	for p in result["params"]:
		var v := value_of(p)
		_sent[p["index"]] = v
		engine.set_value(p["index"], v)
	hits.clear()
	return true


func play() -> void:
	playing = true
	send_program()
	if audio.is_inside_tree():
		audio.play()


func stop() -> void:
	playing = false
	audio.stop()
	engine.stop()
	hits.clear()
	laeq = NAN
	lzeq = NAN
	peak = NAN


func set_weather(key: String, value: float) -> void:
	weather[key] = value
	weather_preset = ""
	_send_weather()


func set_weather_preset(name: String) -> void:
	if not BpSoundWeather.PRESETS.has(name):
		return
	weather_preset = name
	weather.merge(BpSoundWeather.PRESETS[name], true)
	_send_weather()


## Погода TerraWeather (addons/terra_weather): state как есть, кроме rh (0…1 -> %) и precip_kind (строка -> 0/1/2).
func set_terra_weather(state: Dictionary) -> void:
	for w in BpSoundWeather.WEATHER:
		var k: String = w["key"]
		if not state.has(k):
			continue
		var v: Variant = state[k]
		if k == "rh" and (v is float or v is int):
			weather[k] = float(v) * 100.0
		elif k == "precip_kind":
			weather[k] = float(["rain", "snow", "hail"].find(str(v))) if v is String else float(v)
		elif v is float or v is int:
			weather[k] = float(v)
	weather_preset = ""
	_send_weather()


func _send_weather() -> void:
	if result.is_empty():
		return
	for p in result["params"]:
		if p["kind"] != "weather":
			continue
		var v: float = weather.get(p["name"], p["default"])
		if _sent.get(p["index"]) != v:
			_sent[p["index"]] = v
			engine.set_value(p["index"], v)


func set_param(name: String, value: float) -> void:
	params[name] = value
	if result.is_empty():
		return
	for p in result["params"]:
		if p["kind"] == "param" and p["name"] == name:
			_sent[p["index"]] = value
			engine.set_value(p["index"], value)


## Цель канала состояния (игра: мокрость, лёд…); `snap` - сразу.
func set_state(name: String, target: float, snap: bool = false) -> void:
	channels.set_setting(name, "target", clampf(target, 0, 1))
	channels.set_setting(name, "weather", false)
	if snap:
		channels.snap(name, target)


## Триггер по имени (узел «Триггер»).
func fire(name: String) -> void:
	if result.is_empty():
		return
	var i: int = result["triggers"].find(name)
	if i >= 0:
		engine.trigger(i)


## Удары снаружи (система частиц, игра): упакованные [x, y, z, скорость, масса, размер, жидкость, e] относительно
## слушателя (y вверх, x вправо, −z вперёд), span - секунды, на которые их разнести (кадр).
func impacts(channel: String, data: PackedFloat32Array, span: float) -> void:
	if playing:
		engine.impacts(channel, data, span)


## Воздух для панели: скорость звука и поглощение на 4 и 8 кГц (дБ/км).
func air_info() -> Dictionary:
	var t: float = weather.get("temp", 20.0)
	var rh: float = weather.get("rh", 50.0)
	var kpa: float = weather.get("pressure", 1013.25) / 10.0
	return {"c": BpSoundNative.sound_speed(t), "a4": BpSoundNative.air_alpha(4000, t, rh, kpa) * 1000, "a8": BpSoundNative.air_alpha(8000, t, rh, kpa) * 1000}


func _process(delta: float) -> void:
	var dt := minf(0.1, delta)
	time += delta
	channels.update(dt, time, weather)
	if not playing or result.is_empty():
		return
	if pump:
		engine.render(int(dt * sample_rate()))
	for p in result["params"]:
		if p["kind"] != "state" and p["kind"] != "trend":
			continue
		var v := value_of(p)
		var last: Variant = _sent.get(p["index"])
		if last == null or absf(float(last) - v) > 1e-4:
			_sent[p["index"]] = v
			engine.set_value(p["index"], v)
	if feed["on"] and not result["ext"].is_empty() and dt > 0:
		var data := BpSoundFeed.frame(feed, dt)
		if not data.is_empty():
			for ch in result["ext"]:
				engine.impacts(ch, data, dt)
	_meter_t += delta
	if _meter_t >= 0.05:
		_meter_t = 0.0
		var lv := engine.levels()
		laeq = lv[0]
		lzeq = lv[1]
		peak = lv[2]
		load = lv[3]
		meter_values = engine.meters()
		var v := engine.take_viz()
		for i in range(0, v.size() - 3, 4):
			hits.append([v[i], v[i + 1], v[i + 2], v[i + 3], time])
		if hits.size() > 4000:
			hits = hits.slice(hits.size() - 4000)
