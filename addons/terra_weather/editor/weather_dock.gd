@tool
extends VBoxContainer
## Панель «Погода» (WS3-WS4): погода сцены (TerraWeather) - выбрать из списка или создать (с небом, морем, рельефом,
## растениями и окружением сцены, если они есть); сценарии кнопками; шкала ±48 ч (давление, ветер, осадки, облака
## по ярусам - WeatherTimeline, щелчок - «смотреть на»); ползунок «Смотреть на» и кнопка «Сейчас»; состояние сейчас
## (давление, температура, влажность, ветер, осадки, видимость, облака, что придёт); закрепления (любую величину -
## вручную: флажок и ползунок); кому отдавать (облака, вода, рельеф, растения, туман); зерно, сила тумана.
## Подписи ползунков постоянные; значение - в поле фиксированной ширины справа (как панели «Облака» и Terra).
## Без плагина (тесты) - работает с погодой, переданной в bind().

var plugin: EditorPlugin = null
var weather: TerraWeather = null

## Ползунки узла: свойство -> HSlider
var rows := {}
## Ползунки закреплений: ключ -> HSlider; флажки - pin_checks
var pin_rows := {}
var pin_checks := {}
## Кнопки сценариев: id -> Button
var scenario_buttons := {}
## Поля состояния: ключ -> Label (значение)
var readout := {}
var timeline: WeatherTimeline
var offset_slider: HSlider
var _checks := {}
var _list: OptionButton
var _items: Array = []
var _b_create: Button
var _b_select: Button
var _b_now: Button
var _status: Label
var _body: VBoxContainer
var _layers: Label
var _syncing := false

## Ползунки узла: свойство, подпись, от, до, шаг.
const SLIDERS := [
	["seed", "Зерно", 1.0, 999.0, 1.0],
	["fog_strength", "Сила тумана", 0.0, 2.0, 0.01],
	["altitude", "Высота места, м", 0.0, 4000.0, 10.0],
]
const CHECKS := [
	["drive_sky", "Облака (TerraSky)"],
	["drive_water", "Вода (море, водоёмы)"],
	["drive_terrain", "Рельеф (мокрость, снег)"],
	["drive_forest", "Растения (ветер)"],
	["drive_fog", "Туман окружения"],
	["use_sky_clock", "Часы и место - от неба"],
	["preview_sun", "«Смотреть на» двигает солнце"],
	["editor_preview", "Погода в редакторе"],
]
## Закрепления: ключ состояния, подпись, от, до, шаг.
const PINS := [
	["pressure", "Давление, гПа", 940.0, 1060.0, 0.5],
	["temp", "Температура, °C", -40.0, 45.0, 0.5],
	["wind", "Ветер, м/с", 0.0, 40.0, 0.5],
	["wind_dir", "Ветер откуда, °", 0.0, 360.0, 1.0],
	["wind_aloft", "Ветер наверху, м/с", 0.0, 80.0, 1.0],
	["precip", "Осадки, мм/ч", 0.0, 30.0, 0.1],
	["visibility", "Видимость, м", 50.0, 80000.0, 50.0],
	["fog", "Туман", 0.0, 1.0, 0.01],
	["lightning", "Молнии, в мин", 0.0, 10.0, 0.1],
	["wetness", "Мокрость рельефа", 0.0, 1.0, 0.01],
	["puddle", "Лужи", 0.0, 1.0, 0.01],
	["bloom", "Цветение луж", 0.0, 1.0, 0.01],
	["snow", "Снег на рельефе", 0.0, 1.0, 0.01],
]
## Поля состояния: ключ, подпись.
const READOUT := [
	["time", "Время"], ["pressure", "Давление"], ["temp", "Температура"], ["rh", "Влажность"], ["wind", "Ветер"],
	["aloft", "Наверху"], ["precip", "Осадки"], ["visibility", "Видимость"], ["lightning", "Молнии"],
	["ground", "Рельеф"], ["coming", "Что придёт"],
]


func _ready() -> void:
	if get_child_count() > 0:
		return
	_build()


func _build() -> void:
	var top := HBoxContainer.new()
	add_child(top)
	var l := Label.new()
	l.text = "Погода"
	top.add_child(l)
	_list = OptionButton.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.item_selected.connect(func(i: int):
		if i >= 0 and i < _items.size():
			bind(_items[i])
			if plugin:
				plugin.select(_items[i]))
	top.add_child(_list)
	var bar := HBoxContainer.new()
	add_child(bar)
	_b_create = Button.new()
	_b_create.text = "Создать погоду"
	_b_create.tooltip_text = "Добавить TerraWeather в корень сцены (небо, море, рельеф, растения и окружение - найдёт сама)"
	_b_create.pressed.connect(create_weather)
	bar.add_child(_b_create)
	_b_select = Button.new()
	_b_select.text = "Выделить"
	_b_select.pressed.connect(func():
		if plugin and weather:
			plugin.select(weather))
	bar.add_child(_b_select)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_status)
	var sc := ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(sc)
	_body = VBoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(_body)
	_header("Сценарий")
	var sg := GridContainer.new()
	sg.columns = 2
	sg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(sg)
	for s in WeatherScenarios.list():
		var id := str(s[0])
		var b := Button.new()
		b.text = str(s[1])
		b.toggle_mode = true
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.custom_minimum_size = Vector2(80, 0)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(func(): apply_scenario(id))
		sg.add_child(b)
		scenario_buttons[id] = b
	_header("Прогноз ±48 ч")
	timeline = WeatherTimeline.new()
	timeline.custom_minimum_size = Vector2(200, 190)
	timeline.offset_picked.connect(func(h: float): set_look(h))
	_body.add_child(timeline)
	var og := GridContainer.new()
	og.columns = 2
	og.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(og)
	offset_slider = _slider(og, "Смотреть на", -48.0, 48.0, 0.0, 0.25, WeatherClock.offset_text)
	offset_slider.value_changed.connect(func(v: float):
		if not _syncing:
			set_look(v))
	_b_now = Button.new()
	_b_now.text = "Сейчас"
	_b_now.tooltip_text = "Назад к текущему моменту (небо, вода и рельеф - сейчас)"
	_b_now.pressed.connect(func(): set_look(0.0))
	_body.add_child(_b_now)
	_header("Состояние")
	var rg := GridContainer.new()
	rg.columns = 2
	rg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(rg)
	for r in READOUT:
		var kl := Label.new()
		kl.text = r[1]
		rg.add_child(kl)
		var vl := Label.new()
		vl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		vl.custom_minimum_size = Vector2(120, 0)
		rg.add_child(vl)
		readout[r[0]] = vl
	_layers = Label.new()
	_layers.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.add_child(_layers)
	_header("Закрепить вручную")
	var pg := GridContainer.new()
	pg.columns = 2
	pg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(pg)
	for r in PINS:
		var key: String = r[0]
		var cb := CheckBox.new()
		cb.text = r[1]
		cb.toggled.connect(func(on: bool): set_pin(key, on))
		pg.add_child(cb)
		var s := _slider_row(pg, r[2], r[3], r[2], r[4])
		s.value_changed.connect(func(v: float):
			if not _syncing and weather and weather.is_pinned(key):
				weather.pin(key, v)
				weather.update(0.0, true)
				_mark())
		pin_rows[key] = s
		pin_checks[key] = cb
	_header("Кому отдавать")
	for c in CHECKS:
		var key: String = c[0]
		var cb := CheckBox.new()
		cb.text = c[1]
		cb.toggled.connect(func(on: bool): _set_prop(key, on))
		_body.add_child(cb)
		_checks[key] = cb
	var ng := GridContainer.new()
	ng.columns = 2
	ng.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(ng)
	for r in SLIDERS:
		var key: String = r[0]
		var s := _slider(ng, r[1], r[2], r[3], r[2], r[4])
		s.value_changed.connect(func(v: float): _set_prop(key, v))
		rows[key] = s
	timeline.weather = weather          # bind() мог прийти раньше постройки панели
	_sync()


func _header(text: String) -> void:
	_body.add_child(HSeparator.new())
	var h := Label.new()
	h.text = text
	_body.add_child(h)


## Ползунок с постоянной подписью слева и значением в поле фиксированной ширины справа (как sky_dock._slider).
func _slider(grid: GridContainer, label: String, lo: float, hi: float, v: float, step: float, fmt := Callable()) -> HSlider:
	var l := Label.new()
	l.text = label
	grid.add_child(l)
	return _slider_row(grid, lo, hi, v, step, fmt)


## Правая часть ряда: ползунок и поле значения фиксированной ширины.
func _slider_row(grid: GridContainer, lo: float, hi: float, v: float, step: float, fmt := Callable()) -> HSlider:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = v
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.custom_minimum_size = Vector2(90, 0)
	var vl := Label.new()
	vl.custom_minimum_size = Vector2(56, 0)
	vl.clip_text = true
	var f := fmt if fmt.is_valid() else _num.bind(step)
	vl.text = f.call(v)
	s.value_changed.connect(func(x): vl.text = f.call(x))
	s.set_meta("fmt", f)
	row.add_child(s)
	row.add_child(vl)
	grid.add_child(row)
	return s


static func _num(x: float, step: float) -> String:
	return ("%.2f" % x) if step < 0.1 else (("%.1f" % x) if step < 1.0 else str(int(x)))


## Подпись ползунка (постоянная) - для тестов.
func slider_label(key: String) -> String:
	return _label_of(rows[key])


func slider_value_label(key: String) -> Label:
	return (rows[key] as HSlider).get_parent().get_child(1) as Label


func pin_label(key: String) -> String:
	return (pin_checks[key] as CheckBox).text


func pin_value_label(key: String) -> Label:
	return (pin_rows[key] as HSlider).get_parent().get_child(1) as Label


func offset_value_label() -> Label:
	return offset_slider.get_parent().get_child(1) as Label


static func _label_of(s: HSlider) -> String:
	var grid := s.get_parent().get_parent()
	return (grid.get_child(s.get_parent().get_index() - 1) as Label).text


static func _show(s: HSlider, v: float) -> void:
	s.set_value_no_signal(v)
	var f: Callable = s.get_meta("fmt")
	(s.get_parent().get_child(1) as Label).text = f.call(s.value)


## Работать с этой погодой (выделили в дереве / выбрали в списке / тест).
func bind(w: TerraWeather) -> void:
	weather = w
	if timeline:
		timeline.weather = w
	refresh_list()


func refresh_list() -> void:
	if _list == null:
		return
	_items.clear()
	_list.clear()
	var root: Node = plugin.scene_root() if plugin else (weather.get_tree().root if weather and weather.is_inside_tree() else null)
	if root:
		_collect(root, _items)
	if weather and is_instance_valid(weather) and not _items.has(weather):
		_items.append(weather)
	if (weather == null or not is_instance_valid(weather)) and not _items.is_empty():
		bind(_items[0])
		return
	for w in _items:
		_list.add_item(str((w as Node).name))
	_list.selected = _items.find(weather)
	_sync()


func _collect(n: Node, out: Array) -> void:
	if n is TerraWeather:
		out.append(n)
	for ch in n.get_children():
		_collect(ch, out)


func _has() -> bool:
	return weather != null and is_instance_valid(weather) and weather.is_inside_tree()


func _sync() -> void:
	if _status == null:
		return
	_syncing = true
	var has := _has()
	_body.visible = has
	_b_select.disabled = not has
	if has:
		for key in rows:
			_show(rows[key], float(weather.get(key)))
		for key in _checks:
			(_checks[key] as CheckBox).set_pressed_no_signal(bool(weather.get(key)))
		for id in scenario_buttons:
			(scenario_buttons[id] as Button).set_pressed_no_signal(id == weather.scenario)
		_show(offset_slider, weather.preview_offset)
		_b_now.disabled = not weather.is_previewing()
		var st := weather.state
		for key in pin_rows:
			var pinned := weather.is_pinned(key)
			(pin_checks[key] as CheckBox).set_pressed_no_signal(pinned)
			if pinned:
				_show(pin_rows[key], float(weather.overrides[key]))
			elif st.has(key):
				_show(pin_rows[key], float(st[key]))
		_sync_readout()
	_syncing = false
	_status.text = status_text()
	if timeline:
		timeline.refresh()


func _sync_readout() -> void:
	var s := weather.state
	if s.is_empty():
		return
	readout["time"].text = "%s, день %d%s" % [WeatherClock.hhmm(float(s["t"])), int(s["doy"]),
		(" (смотрим %s)" % WeatherClock.offset_text(weather.preview_offset)) if weather.is_previewing() else ""]
	readout["pressure"].text = "%.1f гПа" % float(s["pressure"])
	readout["temp"].text = "%.1f °C, точка росы %.1f °C" % [float(s["temp"]), float(s["dew"])]
	readout["rh"].text = "%d %%" % roundi(float(s["rh"]) * 100.0)
	readout["wind"].text = "%.1f м/с %s (%d°), порывы %.1f · %.1f Б" % [float(s["wind"]), TerraWeather.dir_name(float(s["wind_dir"])),
		roundi(float(s["wind_dir"])), float(s["gust"]), float(s["beaufort"])]
	readout["aloft"].text = "%.0f м/с %s · на вершине %.0f м/с" % [float(s["wind_aloft"]), TerraWeather.dir_name(float(s["wind_aloft_dir"])),
		float(s["wind_summit"])]
	readout["precip"].text = TerraWeather.precip_text(s)
	readout["visibility"].text = TerraWeather.vis_text(float(s["visibility"])) + (" · туман %.2f" % float(s["fog"]) if float(s["fog"]) > 0.01 else "")
	readout["lightning"].text = "%.1f в мин" % float(s["lightning"])
	readout["ground"].text = "мокрость %.2f · лужи %.2f (стоят %.0f ч, цветение %.2f) · снег %.2f" % [float(s["wetness"]), float(s.get("puddle", 0.0)),
		float(s.get("puddle_age", 0.0)), float(s.get("puddle_bloom", 0.0)), float(s["snow"])]
	readout["coming"].text = weather.coming_text()
	var lines := ["Облака (%d %% неба):" % roundi(float(s["cover"]) * 100.0)]
	for l in s["cloud_layers"]:
		lines.append("  %s %s · %.2f · %d–%d м" % [l["genus"], l["species"], float(l["coverage"]), roundi(float(l["base"])),
			roundi(float(l["base"]) + float(l["thickness"]))])
	if (s["cloud_layers"] as Array).is_empty():
		lines.append("  ясно")
	_layers.text = "\n".join(lines)


## Строка состояния: сценарий, время, сводка.
func status_text() -> String:
	if not _has():
		return "В сцене нет погоды - «Создать погоду»."
	return weather.status_text()


func _set_prop(key: String, v: Variant) -> void:
	if _syncing or not _has():
		return
	if key == "seed":
		weather.set(key, int(v))
	else:
		weather.set(key, v)
	if key.begins_with("drive_") or key == "use_sky_clock":
		weather._relink()
	weather.update(0.0, true)
	_sync()
	_mark()


func _mark() -> void:
	if plugin:
		plugin.mark_unsaved()


## Сценарий кнопкой: от «сейчас» (просмотр - назад к сейчас).
func apply_scenario(id: String) -> void:
	if not _has():
		return
	weather.clear_preview()
	weather.apply_scenario(id)
	_sync()
	_mark()


## «Смотреть на»: часы от сейчас (0 - назад к сейчас).
func set_look(h: float) -> void:
	if not _has():
		return
	weather.set_preview(h)
	_sync()


## Закрепить / отпустить величину: закрепляется значение ползунка (оно - текущее, пока не закреплено).
func set_pin(key: String, on: bool) -> void:
	if _syncing or not _has():
		return
	if on:
		weather.pin(key, (pin_rows[key] as HSlider).value)
	else:
		weather.unpin(key)
	weather.update(0.0, true)
	_sync()
	_mark()


## Создать погоду в корне сцены: сценарий «Хорошая погода» от «сейчас» (время неба, если оно есть).
func create_weather() -> TerraWeather:
	var root: Node = plugin.scene_root() if plugin else null
	if root == null:
		return null
	var w := TerraWeather.new()
	w.name = "Weather"
	root.add_child(w, true)
	w.owner = root
	bind(w)
	if plugin:
		plugin.select(w)
		plugin.mark_unsaved()
	return w


var _t := 0.0


func _process(delta: float) -> void:
	_t += delta
	if _t < 0.5 or not is_visible_in_tree():
		return
	_t = 0.0
	if _has():
		_sync()
	elif _status:
		_status.text = status_text()
