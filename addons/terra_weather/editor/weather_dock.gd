@tool
extends VBoxContainer
## Панель «Погода»: погода сцены (TerraWeather) - выбрать или создать; сценарии кнопками; время года и суток; шкала
## ±48 ч (WeatherTimeline, щелчок - «смотреть на»); состояние сейчас; закрепления (любую величину - вручную).
## Без плагина (тесты) работает с погодой, переданной в bind().
## Перенесено из старой Terra (ветка old, editor/weather_dock.gd) без облаков, воды, растений и тумана.

var plugin: EditorPlugin = null
var weather: TerraWeather = null

var rows := {}                         ## свойство узла -> HSlider
var pin_rows := {}                     ## ключ -> HSlider; флажки - pin_checks
var pin_checks := {}
var scenario_buttons := {}             ## id -> Button
var readout := {}                      ## ключ -> Label
var timeline: WeatherTimeline
var offset_slider: HSlider
var _checks := {}
var _list: OptionButton
var _items: Array[Node] = []
var _b_select: Button
var _b_now: Button
var _status: Label
var _body: VBoxContainer
var _syncing := false

const MONTHS := ["января", "февраля", "марта", "апреля", "мая", "июня", "июля", "августа", "сентября", "октября", "ноября", "декабря"]
## Ползунки узла: раздел, свойство, подпись, от, до, шаг, подсказка.
const SLIDERS := [
	["time", "day_of_year", "День", 1.0, 365.0, 1.0, "День года: от него сезон - длина дня, тепло, дождь или снег"],
	["time", "time_of_day", "Час", 0.0, 24.0, 0.25, "Время суток"],
	["place", "latitude", "Широта, °", -90.0, 90.0, 0.5, "Чем дальше от экватора, тем холоднее зима и длиннее летний день"],
	["place", "humidity", "Влажность", 0.0, 3.0, 0.05, "Климат: 0 - пустыня, 1 - умеренный, 2 - очень дождливый"],
	["place", "seed", "Зерно", 1.0, 999.0, 1.0, "Другое число - другая последовательность дождей и тепла"],
	["place", "altitude", "Высота, м", 0.0, 4000.0, 10.0, "Для какой высоты показано состояние. Рельеф берёт погоду каждой высоты сам"],
]
const CHECKS := [
	["drive_terrain", "Управлять землёй", "Выкл - действуют ползунки «Состояния земли» узла TerraTerrain"],
	["editor_preview", "Погода в редакторе", "Выкл - погода только в игре"],
]
## Закрепления: ключ состояния, подпись, от, до, шаг.
const PINS := [
	["temp", "Температура, °C", -40.0, 45.0, 0.5],
	["wind", "Ветер, м/с", 0.0, 40.0, 0.5],
	["wind_dir", "Ветер откуда, °", 0.0, 360.0, 1.0],
	["precip", "Осадки, мм/ч", 0.0, 30.0, 0.1],
	["wetness", "Мокро", 0.0, 1.0, 0.01],
	["puddle", "Лужи", 0.0, 1.0, 0.01],
	["dry", "Сухо", 0.0, 1.0, 0.01],
	["ice", "Лёд", 0.0, 1.0, 0.01],
	["snow", "Снег", 0.0, 1.0, 0.01],
]
const READOUT := [["time", "Время"], ["temp", "Воздух"], ["wind", "Ветер"], ["precip", "Осадки"], ["ground", "Земля"],
	["snow", "Снег"], ["coming", "Что придёт"]]


func _ready() -> void:
	if get_child_count() == 0:
		_build()


func _build() -> void:
	var top := HBoxContainer.new()
	add_child(top)
	_list = OptionButton.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.item_selected.connect(func(i: int) -> void:
		bind(_items[i])
		if plugin:
			plugin.select(_items[i]))
	top.add_child(_list)
	_b_select = Button.new()
	_b_select.text = "Выделить"
	_b_select.tooltip_text = "Выделить узел погоды в сцене"
	_b_select.pressed.connect(func() -> void:
		if plugin and _has():
			plugin.select(weather))
	top.add_child(_b_select)
	var create := Button.new()
	create.text = "Создать"
	create.tooltip_text = "Добавить узел TerraWeather в корень сцены: рельеф найдёт сам"
	create.pressed.connect(create_weather)
	top.add_child(create)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_status)
	_body = VBoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(_body)

	_header("Время года и суток")
	_node_sliders("time")
	timeline = WeatherTimeline.new()
	timeline.custom_minimum_size = Vector2(200, 200)
	timeline.offset_picked.connect(set_look)
	timeline.weather = weather            # bind() мог прийти раньше постройки
	_body.add_child(timeline)
	offset_slider = _slider(_grid(), "Смотреть на", -48.0, 48.0, 0.25, "Показать прошлое или будущее этой погоды: часы узла не меняются")
	offset_slider.value_changed.connect(func(v: float) -> void:
		if not _syncing:
			set_look(v))
	_b_now = Button.new()
	_b_now.text = "Сейчас"
	_b_now.pressed.connect(set_look.bind(0.0))
	_body.add_child(_b_now)

	_header("Состояние")
	var rg := _grid()
	for r: Array in READOUT:
		var kl := Label.new()
		kl.text = r[1]
		kl.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		rg.add_child(kl)
		var vl := Label.new()
		vl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		vl.custom_minimum_size = Vector2(120, 0)
		rg.add_child(vl)
		readout[r[0]] = vl

	_header("Сценарий")
	var sg := _grid()
	for s: Array in WeatherScenarios.list():
		var b := Button.new()
		b.text = str(s[1])
		b.toggle_mode = true
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.custom_minimum_size = Vector2(80, 0)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(apply_scenario.bind(str(s[0])))
		sg.add_child(b)
		scenario_buttons[str(s[0])] = b

	_header("Место")
	_node_sliders("place")
	for c: Array in CHECKS:
		var cb := CheckBox.new()
		cb.text = c[1]
		cb.tooltip_text = c[2]
		cb.toggled.connect(_set_prop.bind(c[0]))
		_body.add_child(cb)
		_checks[c[0]] = cb

	_header("Закрепить вручную")
	var pg := _grid()
	for r: Array in PINS:
		var key: String = r[0]
		var cb := CheckBox.new()
		cb.text = r[1]
		cb.tooltip_text = "Держать это значение, что бы ни делала погода"
		cb.toggled.connect(func(on: bool) -> void: set_pin(key, on))
		pg.add_child(cb)
		var s := _slider_row(pg, r[2], r[3], r[4])
		s.value_changed.connect(func(v: float) -> void:
			if not _syncing and _has() and weather.is_pinned(key):
				weather.pin(key, v)
				weather.update()
				_mark())
		pin_rows[key] = s
		pin_checks[key] = cb
	refresh_list()


func _header(text: String) -> void:
	_body.add_child(HSeparator.new())
	var h := Label.new()
	h.text = text
	_body.add_child(h)


func _grid() -> GridContainer:
	var g := GridContainer.new()
	g.columns = 2
	g.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(g)
	return g


func _node_sliders(section: String) -> void:
	var g := _grid()
	for r: Array in SLIDERS:
		if r[0] == section:
			var s := _slider(g, r[2], r[3], r[4], r[5], r[6], r[1])
			s.value_changed.connect(_set_prop.bind(r[1]))
			rows[r[1]] = s


## Ползунок с постоянной подписью слева и значением в поле фиксированной ширины справа.
func _slider(grid: GridContainer, label: String, lo: float, hi: float, step: float, tip: String, key := "offset") -> HSlider:
	var l := Label.new()
	l.text = label
	l.tooltip_text = tip
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	grid.add_child(l)
	var s := _slider_row(grid, lo, hi, step, key)
	s.tooltip_text = tip
	return s


func _slider_row(grid: GridContainer, lo: float, hi: float, step: float, key := "") -> HSlider:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.custom_minimum_size = Vector2(90, 0)
	var vl := Label.new()
	vl.custom_minimum_size = Vector2(90 if key == "day_of_year" else 56, 0)
	vl.clip_text = true
	s.set_meta("key", key)
	s.value_changed.connect(func(v: float) -> void: vl.text = _text(key, v, step))
	row.add_child(s)
	row.add_child(vl)
	grid.add_child(row)
	return s


static func _text(key: String, v: float, step: float) -> String:
	match key:
		"offset":
			return WeatherClock.offset_text(v)
		"time_of_day":
			return WeatherClock.hhmm(v)
		"day_of_year":
			return day_text(int(v))
	return ("%.2f" % v) if step < 0.1 else (("%.1f" % v) if step < 1.0 else str(int(v)))


## День года словами (год невисокосный): 110 -> «20 апреля».
static func day_text(doy: int) -> String:
	var d := clampi(doy, 1, 365)
	for m in 12:
		var n: int = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][m]
		if d <= n:
			return "%d %s" % [d, MONTHS[m]]
		d -= n
	return ""


static func _show(s: HSlider, v: float) -> void:
	s.set_value_no_signal(v)
	(s.get_parent().get_child(1) as Label).text = _text(s.get_meta("key"), v, s.step)


# ---------------- погода сцены ----------------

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
	var root: Node = plugin.scene_root() if plugin else null
	if plugin and _has() and (root == null or not (root == weather or root.is_ancestor_of(weather))):
		weather = null                    # открыта другая сцена
	if root:
		_collect(root)
	if _has() and not _items.has(weather):
		_items.append(weather)
	if not _has() and not _items.is_empty():
		weather = _items[0]
	timeline.weather = weather if _has() else null
	for w in _items:
		_list.add_item(str(w.name))
	_list.selected = _items.find(weather)
	_sync()


func _collect(n: Node) -> void:
	if n is TerraWeather:
		_items.append(n)
	for ch in n.get_children():
		_collect(ch)


func _has() -> bool:
	return weather != null and is_instance_valid(weather) and weather.is_inside_tree()


## Создать погоду в корне сцены.
func create_weather() -> TerraWeather:
	var root: Node = plugin.scene_root() if plugin else null
	if root == null:
		return null
	var w := TerraWeather.new()
	w.name = "Weather"
	root.add_child(w, true)
	w.owner = root
	bind(w)
	plugin.select(w)
	plugin.mark_unsaved()
	return w


# ---------------- правка ----------------

func _set_prop(v: Variant, key: String) -> void:
	if _syncing or not _has():
		return
	weather.set(key, int(v) if key in ["seed", "day_of_year"] else v)
	weather.update()
	_sync()
	_mark()


func _mark() -> void:
	if plugin:
		plugin.mark_unsaved()


## Сценарий: от «сейчас» (просмотр - назад к сейчас).
func apply_scenario(id: String) -> void:
	if not _has():
		return
	weather.preview_offset = 0.0
	weather.apply_scenario(id)
	_sync()
	_mark()


## «Смотреть на»: часы от сейчас (0 - назад к сейчас). В сцену не сохраняется.
func set_look(h: float) -> void:
	if not _has():
		return
	weather.preview_offset = clampf(h, -48.0, 48.0)
	weather.update()
	_sync()


## Закрепить / отпустить величину: закрепляется значение ползунка (оно - текущее, пока не закреплено).
func set_pin(key: String, on: bool) -> void:
	if _syncing or not _has():
		return
	if on:
		weather.pin(key, (pin_rows[key] as HSlider).value)
	else:
		weather.unpin(key)
	weather.update()
	_sync()
	_mark()


# ---------------- показ ----------------

func _sync(graph := true) -> void:
	if _status == null:
		return
	var has := _has()
	_body.visible = has
	_b_select.disabled = not has
	_status.visible = not has
	_status.text = "" if has else "В сцене нет погоды - нажмите «Создать»."
	if not has:
		return
	_syncing = true
	for key: String in rows:
		_show(rows[key], float(weather.get(key)))
	for key: String in _checks:
		(_checks[key] as CheckBox).set_pressed_no_signal(bool(weather.get(key)))
	for id: String in scenario_buttons:
		(scenario_buttons[id] as Button).set_pressed_no_signal(id == weather.scenario)
	_show(offset_slider, weather.preview_offset)
	_b_now.disabled = weather.preview_offset == 0.0
	for key: String in pin_rows:
		var pinned := weather.is_pinned(key)
		(pin_checks[key] as CheckBox).set_pressed_no_signal(pinned)
		_show(pin_rows[key], float(weather.overrides[key] if pinned else weather.state.get(key, 0.0)))
	_syncing = false
	_sync_readout()
	if graph:
		timeline.refresh()


func _sync_readout() -> void:
	var s := weather.state
	if s.is_empty():
		return
	var t := weather.display_time()
	readout["time"].text = "%s, %s%s" % [day_text(WeatherClock.day_of_year(t)), WeatherClock.hhmm(t),
		(" (%s)" % WeatherClock.offset_text(weather.preview_offset)) if weather.preview_offset != 0.0 else ""]
	readout["temp"].text = "%.1f °C, влажность %d %%" % [s["temp"], roundi(float(s["rh"]) * 100.0)]
	readout["wind"].text = "%.1f м/с %s, порывы %.1f" % [s["wind"], TerraWeather.dir_name(s["wind_dir"]), s["gust"]]
	readout["precip"].text = TerraWeather.precip_text(s)
	readout["ground"].text = "мокро %.2f, лужи %.2f, сухо %.2f, лёд %.2f" % [s["wetness"], s["puddle"], s["dry"], s["ice"]]
	readout["snow"].text = "%.2f, запас воды %.0f мм; %s" % [s["snow"], s["swe"], snowline_text(s)]
	readout["coming"].text = weather.coming_text()


## С какой высоты лежит снег: «от 1400 м» - первый пояс, где его больше половины.
static func snowline_text(s: Dictionary) -> String:
	var g: Dictionary = s["ground"]
	var b: PackedVector4Array = g["s"]
	for i in b.size():
		if b[i].w >= 0.5:
			if i == 0:
				return "лежит везде"
			var f := (0.5 - b[i - 1].w) / maxf(b[i].w - b[i - 1].w, 1e-3)
			return "лежит от %d м" % (roundi((i - 1 + f) * float(g["step"]) / 50.0) * 50)
	return "нигде не лежит"


var _t := 0.0


func _process(delta: float) -> void:
	_t += delta
	if _t >= 0.5 and is_visible_in_tree() and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_t = 0.0
		if weather != null and not _has():
			refresh_list()
		_sync(false)
