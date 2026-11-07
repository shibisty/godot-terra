@tool
class_name TerraWeatherPanel
extends PanelContainer
## WS4: панель погоды для игры (стенд - F2): кнопки сценариев, шкала ±48 ч (WeatherTimeline), ползунок «Смотреть на»
## (небо, вода и рельеф показывают тот момент) с кнопкой «Сейчас», краткий прогноз (сейчас, +3, +6, +12, +24 ч) и
## что придёт. Подпись ползунка постоянная, значение - в поле фиксированной ширины справа (как панели Terra).
## Без узлов игры: bind(TerraWeather).

signal closed

const FORECAST_H := [0.0, 3.0, 6.0, 12.0, 24.0]

var weather: Node = null                ## TerraWeather
var scenario_buttons := {}              ## id -> Button
var timeline: WeatherTimeline
var offset_slider: HSlider
var offset_value: Label
var now_button: Button
var status_label: Label
var forecast_label: Label
var coming_label: Label
var _t := 0.0
var _syncing := false


func _init() -> void:
	custom_minimum_size = Vector2(620, 0)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.07, 0.08, 0.1, 0.9)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(10)
	add_theme_stylebox_override("panel", sb)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	add_child(v)
	var top := HBoxContainer.new()
	v.add_child(top)
	var title := Label.new()
	title.text = "Погода"
	title.add_theme_font_size_override("font_size", 18)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(title)
	var close := Button.new()
	close.text = "Закрыть (F2)"
	close.focus_mode = Control.FOCUS_NONE
	close.pressed.connect(func(): closed.emit())
	top.add_child(close)
	status_label = Label.new()
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.custom_minimum_size = Vector2(580, 0)
	v.add_child(status_label)
	var grid := GridContainer.new()
	grid.columns = 3
	v.add_child(grid)
	for sc in WeatherScenarios.list():
		var id := str(sc[0])
		var b := Button.new()
		b.text = str(sc[1])
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.custom_minimum_size = Vector2(190, 0)
		b.pressed.connect(func(): select_scenario(id))
		grid.add_child(b)
		scenario_buttons[id] = b
	timeline = WeatherTimeline.new()
	timeline.custom_minimum_size = Vector2(580, 200)
	timeline.offset_picked.connect(func(h: float): set_look(h))
	v.add_child(timeline)
	var row := GridContainer.new()
	row.columns = 2
	v.add_child(row)
	var l := Label.new()
	l.text = "Смотреть на"
	row.add_child(l)
	var hb := HBoxContainer.new()
	hb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(hb)
	offset_slider = HSlider.new()
	offset_slider.min_value = -48.0
	offset_slider.max_value = 48.0
	offset_slider.step = 0.25
	offset_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	offset_slider.custom_minimum_size = Vector2(200, 0)
	offset_slider.focus_mode = Control.FOCUS_NONE
	offset_slider.value_changed.connect(func(x: float):
		offset_value.text = WeatherClock.offset_text(x)
		if not _syncing:
			set_look(x))
	hb.add_child(offset_slider)
	offset_value = Label.new()
	offset_value.custom_minimum_size = Vector2(70, 0)
	offset_value.clip_text = true
	offset_value.text = WeatherClock.offset_text(0.0)
	hb.add_child(offset_value)
	now_button = Button.new()
	now_button.text = "Сейчас"
	now_button.focus_mode = Control.FOCUS_NONE
	now_button.pressed.connect(func(): set_look(0.0))
	hb.add_child(now_button)
	forecast_label = Label.new()
	forecast_label.add_theme_font_size_override("font_size", 13)
	forecast_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	v.add_child(forecast_label)
	coming_label = Label.new()
	coming_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	coming_label.custom_minimum_size = Vector2(580, 0)
	v.add_child(coming_label)


## Работать с этой погодой.
func bind(w: Node) -> void:
	weather = w
	timeline.weather = w
	refresh()


func _has() -> bool:
	return weather != null and is_instance_valid(weather) and weather.is_inside_tree()


## Сценарий: применить от «сейчас» (просмотр - назад к «сейчас»).
func select_scenario(id: String) -> void:
	if not _has():
		return
	weather.call("clear_preview")
	weather.call("apply_scenario", id)
	refresh()


## «Смотреть на»: часы от сейчас (0 - назад к сейчас).
func set_look(h: float) -> void:
	if not _has():
		return
	weather.call("set_preview", h)
	refresh()


## Подписи и кнопки - по погоде.
func refresh() -> void:
	if not _has():
		status_label.text = "Нет погоды в сцене."
		return
	_syncing = true
	var off := float(weather.get("preview_offset"))
	offset_slider.set_value_no_signal(off)
	offset_value.text = WeatherClock.offset_text(off)
	_syncing = false
	now_button.disabled = absf(off) < 1e-4
	var cur := str(weather.get("scenario"))
	for id in scenario_buttons:
		(scenario_buttons[id] as Button).set_pressed_no_signal(id == cur)
	status_label.text = str(weather.call("status_text"))
	forecast_label.text = forecast_text()
	coming_label.text = "Что придёт: " + str(weather.call("coming_text"))
	timeline.refresh()


## Краткий прогноз: строки «+6 ч 21:20 · 1004 гПа · 11 °C · ЮВ 7 м/с · Cs, As · без осадков».
func forecast_text() -> String:
	if not _has():
		return ""
	var lines := []
	var n0 := float(weather.call("now"))
	for h in FORECAST_H:
		var s: Dictionary = weather.call("state_at", n0 + h)
		lines.append("%-7s %s · %4d гПа · %3.0f °C · %s %2.0f м/с · %s · %s" % [WeatherClock.offset_text(h),
			WeatherClock.hhmm(n0 + h), roundi(float(s["pressure"])), float(s["temp"]), TerraWeather.dir_name(float(s["wind_dir"])),
			float(s["wind"]), TerraWeather.genera_text(s), TerraWeather.precip_text(s)])
	return "\n".join(lines)


func _process(delta: float) -> void:
	_t += delta
	if _t < 0.5 or not is_visible_in_tree():
		return
	_t = 0.0
	refresh()
