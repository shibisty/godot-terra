@tool
class_name TerraSoundscape
extends Node
## Играет банк звукового дизайна Terra (TerraSoundBank): по каждому правилу и слою — свой фоновый звук-петля,
## громкость — по силе события (переходы между слоями плавные, см. TerraSoundBank.layer_gain) и сглажена во
## времени, чтобы порывы ветра и смена силы дождя не щёлкали. Неслышный слой останавливается через секунду.
## Силы событий: дождь — из rain_fx (TerraRain.rain) или рельефа (rain_rate); ветер — rain_fx.wind или погода;
## снег и град — осадки погоды; капель — мокрость рельефа без дождя. values — можно задать вручную (прослушивание).

const Bank := preload("res://addons/terra_sound/core/terra_sound_bank.gd")

@export var bank: Resource                 ## TerraSoundBank
@export var weather: Node
@export var terrain: Node
@export var rain_fx: Node
@export var bus := &"Master"
@export var smooth_time := 0.35            ## сглаживание громкости, с
var values := {}                           ## id события → сила (переопределение; пусто — из мира)
var current := {}                          ## последние силы событий (для HUD и прогонов)

var preview := false                       ## в редакторе играет только прослушивание панели «Звук»
var _players := {}                         ## "правило:слой" → {player, gain, path, silent}


func _process(dt: float) -> void:
	if Engine.is_editor_hint() and not preview:
		return
	if bank == null:
		return
	var rules: Array = bank.get("rules")
	if rules == null:
		return
	current = _event_values()
	_feed_air()
	var used := {}
	var master := float(bank.get("master_db"))
	for ri in rules.size():
		var r: Dictionary = rules[ri]
		var eid := str(r.get("event", ""))
		var ev: Dictionary = Bank.event_info(eid)
		var x := float(current.get(eid, 0.0))
		var span := maxf(float(ev["max"]) - float(ev["min"]), 1e-3)
		var sc := clampf((x - float(ev["min"])) / span, 0.0, 1.0)
		var rule_k := (0.25 + 0.75 * sc) if bool(r.get("scale", true)) else 1.0
		var layers: Array = r.get("layers", [])
		for li in layers.size():
			var l: Dictionary = layers[li]
			var key := "%d:%d" % [ri, li]
			used[key] = true
			var g := Bank.layer_gain(x, l, ev, float(r.get("fade", 10.0))) * rule_k
			var lin := g * db_to_linear(float(l.get("volume_db", 0.0)) + float(r.get("volume_db", 0.0)) + master)
			_drive(key, str(l.get("path", "")), lin, dt)
	for k in _players.keys():
		if not used.has(k):
			_free(k)


func _drive(key: String, path: String, lin: float, dt: float) -> void:
	var e: Dictionary = _players.get(key, {})
	if e.is_empty() or str(e["path"]) != path:
		if not e.is_empty():
			_free(key)
		if lin <= 1e-4 or path == "":
			return
		var st := Bank.load_stream(path)
		if st == null:
			return
		var p := AudioStreamPlayer.new()
		p.stream = Bank.loop_stream(st)
		p.bus = bus
		p.volume_db = -80.0
		add_child(p)
		e = {"player": p, "gain": 0.0, "path": path, "silent": 0.0}
		_players[key] = e
	var pl: AudioStreamPlayer = e["player"]
	var gk := clampf(dt / maxf(smooth_time, 0.01), 0.0, 1.0)
	var gain := float(e["gain"]) + (lin - float(e["gain"])) * gk
	e["gain"] = gain
	if gain > 1e-4:
		pl.volume_db = linear_to_db(gain)
		if not pl.playing:
			# каждая петля — со случайного места: два одинаковых звука не звучат в унисон
			pl.play(randf() * maxf(pl.stream.get_length() - 0.1, 0.0))
		e["silent"] = 0.0
	else:
		pl.volume_db = -80.0
		e["silent"] = float(e["silent"]) + dt
		if pl.playing and float(e["silent"]) > 1.0:
			pl.stop()


func _free(key: String) -> void:
	var e: Dictionary = _players.get(key, {})
	if not e.is_empty() and is_instance_valid(e["player"]):
		(e["player"] as Node).queue_free()
	_players.erase(key)


## Силы событий сейчас (в единицах событий).
func _event_values() -> Dictionary:
	var out := {}
	var rain := 0.0
	if rain_fx != null and is_instance_valid(rain_fx) and "rain" in rain_fx:
		rain = float(rain_fx.rain)
	elif terrain != null and is_instance_valid(terrain) and "rain_rate" in terrain:
		rain = float(terrain.rain_rate)
	out["rain"] = rain * 100.0
	var wind := 0.0
	if rain_fx != null and is_instance_valid(rain_fx) and "wind" in rain_fx:
		wind = (rain_fx.wind as Vector3).length()
	elif weather != null and is_instance_valid(weather) and "state" in weather:
		wind = float((weather.state as Dictionary).get("wind", 0.0))
	out["wind"] = wind
	var snow := 0.0
	var hail := 0.0
	if weather != null and is_instance_valid(weather) and "state" in weather:
		var s: Dictionary = weather.state
		var p := float(s.get("precip", 0.0))
		match str(s.get("precip_kind", "")):
			"snow":
				snow = clampf(p * 50.0, 0.0, 100.0)
			"hail":
				hail = clampf(p / 6.0 * 100.0, 0.0, 100.0)
	out["snow"] = snow
	out["hail"] = hail
	var wet := 0.0
	if terrain != null and is_instance_valid(terrain) and "wetness" in terrain:
		wet = float(terrain.wetness)
	out["drip"] = clampf(wet * (1.0 - clampf(rain * 4.0, 0.0, 1.0)), 0.0, 1.0) * 100.0
	for k in values:
		out[k] = float(values[k])
	return out


## Патч движка AU1: воздух для звуков в мире (поглощение ВЧ, скорость звука) — температура, влажность и давление
## погоды. Мелкие колебания движок сам пропускает. На старом движке без AU1 — ничего.
func _feed_air() -> void:
	if weather == null or not AudioServer.has_method("set_air_conditions"):
		return
	var st = weather.get("state")
	if not (st is Dictionary) or st.is_empty() or not st.has("temp"):
		return
	var p := float(st.get("pressure", 1013.25))
	AudioServer.call("set_air_conditions", float(st["temp"]), float(st.get("rh", 50.0)), p / 10.0 if p > 200.0 else p)
