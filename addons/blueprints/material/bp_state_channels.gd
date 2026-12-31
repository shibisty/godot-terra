@tool
class_name BpStateChannels
extends RefCounted
## Каналы состояний во время работы: у каждого канала (мокро, лёд, снег…) есть цель (ползунок, в игре - погода) и
## текущее значение, которое идёт к ней со своей скоростью (намокает быстро, сохнет медленно). Тенденция
## (направление последнего изменения, сглаженное) идёт в шейдер вместе с количеством: «Фронт перехода» может
## выглядеть по-разному на подъёме и на спаде.
## Порт material-editor/src/states.ts (веб).

## Скорости по умолчанию для известных имён каналов (секунды на полный подъём / спад).
const PRESETS := {"wet": {"up": 20, "down": 40}, "rain": {"up": 2, "down": 6}, "frozen": {"up": 12, "down": 18}, "snow": {"up": 15, "down": 30}, "dry": {"up": 20, "down": 6}}

## Роль канала в погоде по его имени - слова, которыми называют состояния в наборах, на трёх языках.
const ROLES := [
	[&"puddles", "\\b(puddles?|pools?)\\b|луж|калюж"],
	[&"wet", "\\bwet|мокр|влажн|волог"],
	[&"dry", "\\bdr(y|ied)\\b|сух"],
	[&"ice", "\\b(frozen|ice|icy|frost)|(?<!\\S)(лёд|лед)|замерз|замёрз|мёрзл|мерзл|іній|иней|крига"],
	[&"snow", "\\bsnow|снег|снеж|сніг|сніж"],
]
static var _role_re: Array = []


## Чем погода управляет в канале с таким именем: puddles, wet, dry, ice, snow; "" - ничем (мёртвая кора, гарь).
static func role(channel_name: String) -> StringName:
	if _role_re.is_empty():
		_role_re = ROLES.map(func(r: Array) -> RegEx: return RegEx.create_from_string(r[1]))
	var n := channel_name.to_lower()
	for i in ROLES.size():
		if (_role_re[i] as RegEx).search(n) != null:
			return ROLES[i][0]
	return &""


## Каналы по имени: { name, id, target, up, down, auto, value, trend }.
var items := {}
var _auto_at := {}
var _rng := RandomNumberGenerator.new()


static func default_settings(channel_name: String) -> Dictionary:
	var s := {"target": 0.0, "up": 6.0, "down": 10.0, "auto": false}
	var n := channel_name.to_lower()
	for k in PRESETS:
		if n.contains(k):
			s.merge(PRESETS[k], true)
			break
	return s


## Сохранённые настройки каналов (по имени) без испорченного.
static func revive(raw: Variant) -> Dictionary:
	var out := {}
	if not (raw is Dictionary):
		return out
	for name in raw:
		var r: Variant = raw[name]
		if not (r is Dictionary):
			continue
		var d := default_settings(name)
		var num := func(v: Variant, def: float, lo: float, hi: float) -> float:
			return clampf(float(v), lo, hi) if (v is float or v is int) and is_finite(float(v)) else def
		out[name] = {"target": num.call(r.get("target"), d["target"], 0, 1), "up": num.call(r.get("up"), d["up"], 0, 600),
			"down": num.call(r.get("down"), d["down"], 0, 600), "auto": r.get("auto") == true}
	return out


func list() -> Array:
	return items.values()


## Каналы, которые читает только что скомпилированный шейдер: известные сохраняют значение, новые начинают с
## сохранённой цели (проект открывается таким, каким его оставили).
func sync(channels: Array, stored: Dictionary) -> void:
	var next := {}
	for ch in channels:
		var name: String = ch["name"]
		var old: Variant = items.get(name)
		if old != null:
			var c: Dictionary = old.duplicate()
			c["id"] = ch["id"]
			next[name] = c
		else:
			var st: Dictionary = stored.get(name, default_settings(name))
			next[name] = {"name": name, "id": ch["id"], "target": st["target"], "up": st["up"], "down": st["down"], "auto": st["auto"],
				"value": st["target"], "trend": 0.3 if st["target"] > 0 else -0.3}
	items = next


func set_setting(channel_name: String, key: String, value: Variant) -> void:
	if items.has(channel_name):
		items[channel_name][key] = value


## Сразу поставить значение (без перехода).
func snap(channel_name: String, value: float) -> void:
	if items.has(channel_name):
		items[channel_name]["value"] = clampf(value, 0, 1)
		items[channel_name]["target"] = clampf(value, 0, 1)


## Настройки для проекта.
func settings() -> Dictionary:
	var out := {}
	for c in items.values():
		out[c["name"]] = {"target": c["target"], "up": c["up"], "down": c["down"], "auto": c["auto"]}
	return out


## Сдвинуть каналы на dt секунд (now - для автоматических целей).
func update(dt: float, now: float) -> void:
	for c in items.values():
		if c["auto"]:
			var at: float = _auto_at.get(c["name"], 0.0)
			if now >= at and absf(c["target"] - c["value"]) < 0.01:
				var r := _rng.randf()
				c["target"] = (0.0 if c["target"] > 0.5 else 1.0) if r < 0.4 else roundf(_rng.randf() * 4) / 4
				_auto_at[c["name"]] = now + 3 + _rng.randf() * 6
		var span: float = c["up"] if c["target"] > c["value"] else c["down"]
		var rate := 1.0 / span if span > 0 else INF
		var diff: float = c["target"] - c["value"]
		var step := diff if absf(diff) <= rate * dt else signf(diff) * rate * dt
		c["value"] = clampf(c["value"] + step, 0, 1)
		var speed := 0.0
		if dt > 0 and is_finite(rate):
			speed = minf(1, absf(step) / (rate * dt))
		elif step != 0:
			speed = 1.0
		var dir := 1.0 if step > 1e-6 else (-1.0 if step < -1e-6 else (signf(c["trend"]) if c["trend"] != 0 else 1.0))
		var goal := dir * (0.3 + 0.7 * speed)
		c["trend"] += (goal - c["trend"]) * minf(1, dt * 1.5)
