@tool
class_name BpSoundStates
extends RefCounted
## Каналы состояний во время звучания (те же, что в редакторе материалов): у канала (мокро, лужи, лёд, снег…) есть
## цель - её задаёт человек, погода панели («от погоды», `BpSoundWeather.weather_target`) или игра - и текущее
## значение, которое идёт к цели со своей скоростью (намокает быстро, сохнет медленно). Значение и тренд уходят в
## программу звука, как uState / uTrend - в шейдер. Порт sound-editor/src/states.ts.

## Умолчания по известным именам каналов (остальные - общие).
const PRESETS := {
	"wet": {"up": 40.0, "down": 900.0},
	"puddle": {"up": 300.0, "down": 1800.0},
	"rain": {"up": 2.0, "down": 6.0},
	"frozen": {"up": 600.0, "down": 600.0},
	"snow": {"up": 900.0, "down": 1800.0},
	"dry": {"up": 900.0, "down": 40.0},
}

## Каналы по порядку: имя -> { name, id, target, up, down, auto, weather, value, trend }.
var items := {}
var _auto_at := {}
## Источник случайных чисел (тесты передают свой).
var random: Callable = func() -> float: return randf()


static func default_settings(name: String) -> Dictionary:
	var n := name.to_lower()
	var key := ""
	for k in PRESETS:
		if n.contains(k):
			key = k
			break
	var s := {"target": 0.0, "up": 6.0, "down": 10.0, "auto": false, "weather": key != ""}
	if key != "":
		s.merge(PRESETS[key], true)
	return s


static func _num(v: Variant, d: float, lo: float, hi: float) -> float:
	if (v is float or v is int) and is_finite(float(v)):
		return clampf(float(v), lo, hi)
	return d


## Сохранённые настройки каналов (по имени), всё неправильное отбрасывается.
static func revive_settings(raw: Variant) -> Dictionary:
	var out := {}
	if not (raw is Dictionary):
		return out
	for name in raw:
		var v: Variant = raw[name]
		if not (v is Dictionary):
			continue
		var d := default_settings(str(name))
		out[str(name)] = {
			"target": _num(v.get("target"), d["target"], 0, 1),
			"up": _num(v.get("up"), d["up"], 0, 7200),
			"down": _num(v.get("down"), d["down"], 0, 7200),
			"auto": v.get("auto") == true,
			"weather": v["weather"] if v.get("weather") is bool else d["weather"],
		}
	return out


func list() -> Array:
	return items.values()


func get_channel(name: String) -> Variant:
	return items.get(name)


## Каналы, которые читает свежая программа: известные сохраняют значение, новые начинают со сохранённой цели.
func sync(channels: Array, stored: Dictionary) -> void:
	var next := {}
	for ch in channels:
		var name: String = ch["name"]
		var old: Variant = items.get(name)
		if old != null:
			var o: Dictionary = old.duplicate()
			o["id"] = ch["id"]
			next[name] = o
			continue
		var st: Dictionary = stored[name] if stored.has(name) else default_settings(name)
		next[name] = {"name": name, "id": ch["id"], "target": st["target"], "up": st["up"], "down": st["down"], "auto": st["auto"],
			"weather": st.get("weather", false), "value": st["target"], "trend": 0.3 if st["target"] > 0 else -0.3}
	items = next


func set_setting(name: String, key: String, value: Variant) -> void:
	if items.has(name):
		items[name][key] = value


## Сразу к значению (без перехода).
func snap(name: String, value: float) -> void:
	if items.has(name):
		var v := clampf(value, 0, 1)
		items[name]["value"] = v
		items[name]["target"] = v


func settings() -> Dictionary:
	var out := {}
	for c in items.values():
		out[c["name"]] = {"target": c["target"], "up": c["up"], "down": c["down"], "auto": c["auto"], "weather": c["weather"]}
	return out


## Шаг на dt секунд (now - время в секундах для автоматических целей, w - погода).
func update(dt: float, now: float, w: Variant = null) -> void:
	for c in items.values():
		if c["weather"] and w != null:
			var t: Variant = BpSoundWeather.weather_target(c["name"], w, c["target"])
			if t != null:
				c["target"] = t
		elif c["auto"]:
			var at: float = _auto_at.get(c["name"], 0.0)
			if now >= at and absf(c["target"] - c["value"]) < 0.01:
				# постоять, потом пойти в другое место: чаще до конца, иногда до половины
				var r: float = random.call()
				c["target"] = (0.0 if c["target"] > 0.5 else 1.0) if r < 0.4 else roundf(float(random.call()) * 4) / 4
				_auto_at[c["name"]] = now + 3 + float(random.call()) * 6
		var span: float = c["up"] if c["target"] > c["value"] else c["down"]
		var rate := 1.0 / span if span > 0 else INF
		var diff: float = c["target"] - c["value"]
		var step := diff if absf(diff) <= rate * dt else signf(diff) * rate * dt
		c["value"] = clampf(c["value"] + step, 0, 1)
		# тренд: направление последнего изменения, со сглаживанием; в покое держит знак (по модулю ≥ 0,3)
		var speed := minf(1, absf(step) / (rate * dt)) if dt > 0 and is_finite(rate) else (1.0 if step != 0 else 0.0)
		var dir := 1.0 if step > 1e-6 else -1.0 if step < -1e-6 else (signf(c["trend"]) if c["trend"] != 0 else 1.0)
		var goal := dir * (0.3 + 0.7 * speed)
		c["trend"] += (goal - c["trend"]) * minf(1, dt * 1.5)
