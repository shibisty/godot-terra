@tool
class_name BpSoundPanel
extends VBoxContainer
## Панель прослушивания: погода (сценарий и значения), состояния поверхности (каналы графа с целями и скоростями,
## по желанию - от погоды), параметры и триггеры, поток частиц и счётчики программы. Порт sound-editor/src/app/panel.ts.

## Что-то из настроек прослушивания изменилось (сохранить проект).
signal changed
## Щелчок по счётчику: перейти к узлу.
signal focus_node(id: String)

var player: BpSoundPlayer
var text: BpText
var _open := {"weather": true, "states": true, "params": true, "feed": true, "meters": true}
var _bars := {}
var _meter_labels: Array = []
var _air: Label
var _weather_sliders := {}


func _init(p_player: BpSoundPlayer, p_text: BpText) -> void:
	player = p_player
	text = p_text
	add_theme_constant_override("separation", 4)


func _t(key: String, fallback: String, args: Variant = null) -> String:
	if args is Dictionary:
		return BpSound.format_message(text.t(key, fallback), args)
	return text.t(key, fallback)


static func fmt_num(v: float, unit: String) -> String:
	var a := absf(v)
	var s := ("%.0f" % v) if a >= 100 else ("%.1f" % v) if a >= 10 else ("%.2f" % v)
	return s + (" " + unit if unit != "" else "")


func _section(key: String, title_key: String, fallback: String) -> VBoxContainer:
	var head := Button.new()
	head.flat = true
	head.alignment = HORIZONTAL_ALIGNMENT_LEFT
	head.text = ("▾ " if _open[key] else "▸ ") + _t(title_key, fallback).to_upper()
	head.modulate.a = 0.8
	add_child(head)
	var box := VBoxContainer.new()
	box.visible = _open[key]
	add_child(box)
	head.pressed.connect(func() -> void:
		_open[key] = not _open[key]
		box.visible = _open[key]
		head.text = ("▾ " if _open[key] else "▸ ") + _t(title_key, fallback).to_upper())
	return box


func _slider(box: Control, label: String, min_v: float, max_v: float, step: float, value: float, on_set: Callable, unit: String = "") -> HSlider:
	var row := HBoxContainer.new()
	box.add_child(row)
	var l := Label.new()
	l.text = label
	l.custom_minimum_size.x = 110
	l.clip_text = true
	row.add_child(l)
	var s := HSlider.new()
	s.min_value = min_v
	s.max_value = max_v
	s.step = step
	s.value = value
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(s)
	var o := Label.new()
	o.custom_minimum_size.x = 72
	o.text = fmt_num(value, unit)
	row.add_child(o)
	s.value_changed.connect(func(v: float) -> void:
		o.text = fmt_num(v, unit)
		on_set.call(v))
	return s


## Строит панель заново (после компиляции и смены графа).
func render() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_bars.clear()
	_meter_labels.clear()
	_weather_sliders.clear()
	var r := player.result

	# ---- погода
	var wb := _section("weather", "app.weather", "Weather")
	var prow := HBoxContainer.new()
	wb.add_child(prow)
	var pl := Label.new()
	pl.text = _t("app.preset", "Scenario")
	prow.add_child(pl)
	var preset := OptionButton.new()
	preset.add_item(_t("app.presetCustom", "Custom"))
	preset.set_item_metadata(0, "")
	var keys := BpSoundWeather.PRESETS.keys()
	for i in keys.size():
		preset.add_item(_t("app.preset_" + keys[i], keys[i]))
		preset.set_item_metadata(i + 1, keys[i])
		if keys[i] == player.weather_preset:
			preset.select(i + 1)
	preset.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preset.item_selected.connect(func(i: int) -> void:
		var k: String = preset.get_item_metadata(i)
		if k != "":
			player.set_weather_preset(k)
			changed.emit()
			render.call_deferred())
	prow.add_child(preset)
	for w in BpSoundWeather.WEATHER:
		var k: String = w["key"]
		if k == "precip_kind":
			var row := HBoxContainer.new()
			wb.add_child(row)
			var l := Label.new()
			l.text = _t("app.w_precip_kind", "Kind")
			l.custom_minimum_size.x = 110
			row.add_child(l)
			var kind := OptionButton.new()
			for label in [["app.kindRain", "Rain"], ["app.kindSnow", "Snow"], ["app.kindHail", "Hail"]]:
				kind.add_item(_t(label[0], label[1]))
			kind.select(clampi(roundi(player.weather.get("precip_kind", 0.0)), 0, 2))
			kind.item_selected.connect(func(i: int) -> void:
				player.set_weather("precip_kind", i)
				_after_weather())
			row.add_child(kind)
			continue
		_weather_sliders[k] = _slider(wb, _t("app.w_" + k, k), w["min"], w["max"], w["step"], player.weather.get(k, w["default"]), func(v: float) -> void:
			player.set_weather(k, v)
			_after_weather(), w["unit"])
	_air = Label.new()
	_air.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_air.modulate.a = 0.75
	wb.add_child(_air)
	update_air()

	# ---- состояния
	var sb := _section("states", "app.states", "Surface states")
	var list := player.channels.list()
	if list.is_empty():
		var l := Label.new()
		l.text = _t("app.statesEmpty", "The graph reads no state channels (State Channel node).")
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.modulate.a = 0.75
		sb.add_child(l)
	for c in list:
		_state_row(sb, c)

	# ---- параметры и триггеры
	var kids: Array = []
	if not r.is_empty():
		for p in r["params"]:
			if p["kind"] == "param":
				kids.append(p)
	if not kids.is_empty() or (not r.is_empty() and not r["triggers"].is_empty()):
		var pb := _section("params", "app.params", "Parameters")
		for p in kids:
			var step: float = (p["max"] - p["min"]) / 200.0 if p["max"] != p["min"] else 0.01
			var pname: String = p["name"]
			_slider(pb, pname, p["min"], p["max"], step, player.param_value(pname, p["default"]), func(v: float) -> void:
				player.set_param(pname, v)
				changed.emit(), p["unit"])
		if not r["triggers"].is_empty():
			var row := HBoxContainer.new()
			pb.add_child(row)
			var l := Label.new()
			l.text = _t("app.triggers", "Triggers")
			row.add_child(l)
			for t in r["triggers"]:
				var b := Button.new()
				b.text = t
				var tn: String = t
				b.pressed.connect(func() -> void: player.fire(tn))
				row.add_child(b)

	# ---- поток частиц
	if not r.is_empty() and not r["ext"].is_empty():
		var fb := _section("feed", "app.feed", "Particle feed")
		var row := HBoxContainer.new()
		fb.add_child(row)
		var on := CheckBox.new()
		on.text = _t("app.feedOn", "Falling particles")
		on.button_pressed = player.feed["on"]
		on.toggled.connect(func(v: bool) -> void:
			player.feed["on"] = v
			changed.emit())
		row.add_child(on)
		var liq := CheckBox.new()
		liq.text = _t("app.feedLiquid", "Liquid (drops)")
		liq.button_pressed = player.feed["liquid"]
		liq.toggled.connect(func(v: bool) -> void:
			player.feed["liquid"] = v
			changed.emit())
		row.add_child(liq)
		var fset := func(k: String) -> Callable:
			return func(v: float) -> void:
				player.feed[k] = v
				changed.emit()
		_slider(fb, _t("app.feedRate", "Particles per second"), 0, 2000, 1, player.feed["rate"], fset.call("rate"), "/s")
		_slider(fb, _t("app.feedHeight", "Drop height"), 0.1, 30, 0.1, player.feed["height"], fset.call("height"), "m")
		_slider(fb, _t("app.feedRadius", "Radius"), 0.5, 30, 0.5, player.feed["radius"], fset.call("radius"), "m")
		_slider(fb, _t("app.feedMass", "Mass"), 0.005, 50, 0.005, player.feed["mass"], fset.call("mass"), "g")
		var hint := Label.new()
		hint.text = _t("app.feedHint", "")
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint.modulate.a = 0.7
		fb.add_child(hint)

	# ---- счётчики
	if not r.is_empty() and not r["meters"].is_empty():
		var mb := _section("meters", "app.meters", "Meters")
		for m in r["meters"]:
			var row := HBoxContainer.new()
			mb.add_child(row)
			var name := Button.new()
			name.flat = true
			name.alignment = HORIZONTAL_ALIGNMENT_LEFT
			name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			name.clip_text = true
			name.text = _t("meter." + m["label"], m["label"]) + ((" · " + m["title"]) if m.has("title") else "")
			var nid: String = m["nodeId"]
			name.pressed.connect(func() -> void: focus_node.emit(nid))
			row.add_child(name)
			var v := Label.new()
			v.text = "—"
			v.custom_minimum_size.x = 90
			v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			row.add_child(v)
			_meter_labels.append([v, m])


func _state_row(box: Control, c: Dictionary) -> void:
	var name: String = c["name"]
	var row := HBoxContainer.new()
	box.add_child(row)
	var l := Label.new()
	l.text = name
	l.tooltip_text = "uState_%s · uTrend_%s" % [c["id"], c["id"]]
	l.custom_minimum_size.x = 80
	l.clip_text = true
	row.add_child(l)
	var target := HSlider.new()
	target.min_value = 0
	target.max_value = 1
	target.step = 0.01
	target.value = c["target"]
	target.tooltip_text = _t("app.stateTarget", "Target")
	target.editable = not c["weather"]
	target.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	target.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	target.value_changed.connect(func(v: float) -> void:
		player.channels.set_setting(name, "target", v)
		changed.emit())
	row.add_child(target)
	var bar := ProgressBar.new()
	bar.min_value = 0
	bar.max_value = 1
	bar.step = 0.001
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(60, 10)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.tooltip_text = _t("app.stateValueTip", "Current value (▲ rising, ▼ falling)")
	row.add_child(bar)
	var trend := Label.new()
	trend.custom_minimum_size.x = 14
	row.add_child(trend)
	var snap := Button.new()
	snap.text = "⇥"
	snap.tooltip_text = _t("app.stateSnap", "Jump to the target")
	snap.pressed.connect(func() -> void:
		var ch: Variant = player.channels.get_channel(name)
		if ch != null:
			player.channels.snap(name, ch["target"]))
	row.add_child(snap)
	var opts := HBoxContainer.new()
	box.add_child(opts)
	for k in [["up", "app.stateUp", "Rise, s"], ["down", "app.stateDown", "Fall, s"]]:
		var ll := Label.new()
		ll.text = _t(k[1], k[2])
		ll.modulate.a = 0.75
		opts.add_child(ll)
		var sp := SpinBox.new()
		sp.min_value = 0
		sp.max_value = 7200
		sp.step = 1
		sp.value = c[k[0]]
		sp.custom_minimum_size.x = 70
		var key: String = k[0]
		sp.value_changed.connect(func(v: float) -> void:
			player.channels.set_setting(name, key, maxf(0, v))
			changed.emit())
		opts.add_child(sp)
	var fw := CheckBox.new()
	fw.text = _t("app.stateWeather", "From weather")
	fw.tooltip_text = _t("app.stateWeatherTip", "")
	fw.button_pressed = c["weather"]
	fw.toggled.connect(func(v: bool) -> void:
		player.channels.set_setting(name, "weather", v)
		target.editable = not v
		changed.emit())
	opts.add_child(fw)
	var auto := CheckBox.new()
	auto.text = _t("app.stateAuto", "Auto")
	auto.button_pressed = c["auto"]
	auto.toggled.connect(func(v: bool) -> void:
		player.channels.set_setting(name, "auto", v)
		changed.emit())
	opts.add_child(auto)
	_bars[name] = {"bar": bar, "trend": trend, "target": target}


func _after_weather() -> void:
	update_air()
	changed.emit()


func update_air() -> void:
	if _air == null:
		return
	var a := player.air_info()
	_air.text = _t("app.air", "Air: c = {c} m/s, absorption at 4 kHz {a4} dB/km, 8 kHz {a8} dB/km", {"c": "%.1f" % a["c"], "a4": "%.0f" % a["a4"], "a8": "%.0f" % a["a8"]})


## Каждый кадр: значения каналов и счётчики программы.
func tick() -> void:
	for c in player.channels.list():
		var b: Variant = _bars.get(c["name"])
		if b == null:
			continue
		b["bar"].value = c["value"]
		var moving: bool = absf(c["target"] - c["value"]) > 0.001
		b["trend"].text = "▲" if c["trend"] > 0.05 and moving else "▼" if c["trend"] < -0.05 and moving else ""
		if c["weather"]:
			b["target"].set_value_no_signal(c["target"])
	var M := player.meter_values
	for pair in _meter_labels:
		var m: Dictionary = pair[1]
		var i: int = m["index"]
		pair[0].text = fmt_num(M[i], m["unit"]) if i < M.size() and is_finite(M[i]) else "—"
