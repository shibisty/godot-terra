@tool
extends VBoxContainer
## Панель «Вода» (WT0): море сцены (TerraOcean) - выбрать из списка или создать (связывается с рельефом сцены, если
## он один), и его настройки: уровень моря, ветер (Бофорт, откуда дует), волны (зыбь, высота вручную), пена
## (количество, барашки, время жизни), вид воды (пресет: группа, поиск по названию), качество, пауза, просмотр в
## редакторе. Подписи ползунков постоянные; значение - в поле фиксированной ширины справа (как панель Terra).
## Без плагина (тесты) - работает с морем, переданным в bind().
## Озёра, реки и лужи старой Terra (WT3-WT5) пока не перенесены.

var plugin: EditorPlugin = null
var ocean: TerraOcean = null

var _list: OptionButton
var _oceans: Array = []
var _b_create: Button
var _b_select: Button
var _b_link: Button
var _status: Label
var _terrain_label: Label
## Ползунки по свойству моря: имя свойства -> HSlider
var rows := {}
var _checks := {}
var _group: OptionButton
var _search: LineEdit
var _presets: ItemList
var _preset_label: Label
var _syncing := false
var _body: VBoxContainer
var _floor_mode: OptionButton
## WT11: правка воды и свои пресеты
var water_rows := {}
var _user_name: LineEdit
var _b_save_user: Button
var _b_del_user: Button
var _user_status: Label

## Ползунки: свойство, подпись, от, до, шаг.
const SLIDERS := [
	["sea_level", "Уровень моря, м", -200.0, 200.0, 0.1],
	["beaufort", "Ветер, баллы Бофорта", 0.0, 12.0, 0.1],
	["wind_from", "Ветер откуда, °", 0.0, 360.0, 1.0],
	["swell_scale", "Зыбь, множитель", 0.0, 3.0, 0.05],
	["foam_scale", "Пена, количество", 0.0, 3.0, 0.01],
	["whitecap_scale", "Барашки, порог", 0.2, 3.0, 0.01],
	["foam_persistence", "Пена, время жизни", 0.1, 5.0, 0.01],
	["quality", "Качество (0-3)", 0.0, 3.0, 1.0],
	["air_temp", "Воздух, °C (туман)", -50.0, 50.0, 0.5],
	["air_humidity", "Влажность воздуха", 0.0, 1.0, 0.01],
]
const CHECKS := [
	["paused", "Пауза (время моря стоит)"],
	["editor_preview", "Море в редакторе"],
	["editor_flat", "Ровное море в редакторе (без волн и FFT)"],
	["clear_water", "Прозрачная толща (дно видно)"],
	["underwater_view", "Подводный вид (в игре)"],
	["sea_fog", "Туман над водой (в игре)"],
	["wind_from_weather", "Ветер - по погоде (в игре)"],
	["air_from_weather", "Воздух - по погоде"],
	["surf_on", "Прибой у берега"],
	["near_waves", "Ближние волны и кильватер (в игре)"],
	["spray", "Брызги (в игре)"],
	["rogue_auto", "Волна-убийца в шторм (в игре)"],
]
## WT11: ручные правки воды (пресет становится «custom», сохраняется со сценой): ключ воды, подпись, от, до, шаг.
const WATER_EDITS := [
	["clarity", "Прозрачность, множитель", 0.1, 3.0, 0.01],
	["turbidity", "Взвесь, множитель", 0.0, 5.0, 0.01],
	["sand", "Песок и ил", 0.0, 1.0, 0.01],
	["plankton", "Планктон", 0.0, 1.0, 0.01],
	["algae", "Водоросли, хлопья", 0.0, 1.0, 0.01],
	["tannin", "Торф (тёмная вода)", 0.0, 1.0, 0.01],
	["temp", "Температура воды, °C", -2.0, 40.0, 0.1],
	["salinity", "Солёность, ‰", 0.0, 45.0, 0.1],
]
## WT9: дно до горизонта (SeaFloor) - режимы sea_floor_mode.
const FLOOR_MODES := ["Дно до горизонта: выкл", "Дно до горизонта: авто (где нет рельефа)", "Дно до горизонта: всегда"]


func _ready() -> void:
	if get_child_count() > 0:
		return
	_build()


func _build() -> void:
	var top := HBoxContainer.new()
	add_child(top)
	var l := Label.new()
	l.text = "Море"
	top.add_child(l)
	_list = OptionButton.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.item_selected.connect(func(i: int):
		if i >= 0 and i < _oceans.size():
			bind(_oceans[i])
			if plugin:
				plugin.select(_oceans[i]))
	top.add_child(_list)
	var bar := HBoxContainer.new()
	add_child(bar)
	_b_create = Button.new()
	_b_create.text = "Создать море"
	_b_create.tooltip_text = "Добавить TerraOcean в корень сцены (связать с рельефом, если он в сцене один)"
	_b_create.pressed.connect(create_ocean)
	bar.add_child(_b_create)
	_b_select = Button.new()
	_b_select.text = "Выделить"
	_b_select.pressed.connect(func():
		if plugin and ocean:
			plugin.select(ocean))
	bar.add_child(_b_select)
	_b_link = Button.new()
	_b_link.text = "Связать с рельефом"
	_b_link.tooltip_text = "Поле terrain моря - первый TerraTerrain сцены (глубина у берега, мокрый берег)"
	_b_link.pressed.connect(link_terrain)
	bar.add_child(_b_link)
	_terrain_label = Label.new()
	_terrain_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_terrain_label)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_status)
	var sc := ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(sc)
	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(content)
	_body = VBoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_child(_body)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(grid)
	for r in SLIDERS:
		var key: String = r[0]
		var s := _slider(grid, r[1], r[2], r[3], r[2], r[4])
		s.value_changed.connect(func(v: float): _set_prop(key, v))
		rows[key] = s
	for c in CHECKS:
		var key: String = c[0]
		var cb := CheckBox.new()
		cb.text = c[1]
		cb.toggled.connect(func(on: bool): _set_prop(key, on))
		_body.add_child(cb)
		_checks[key] = cb
	_floor_mode = OptionButton.new()
	for m in FLOOR_MODES:
		_floor_mode.add_item(m)
	_floor_mode.tooltip_text = "Дно моря до горизонта там, где нет рельефа Terra (бесконечное море, за краем мира)"
	_floor_mode.item_selected.connect(func(i: int): _set_prop("sea_floor_mode", i))
	_body.add_child(_floor_mode)
	# пресет воды: группа, поиск, список
	var hl := Label.new()
	hl.text = "Вода (пресет)"
	_body.add_child(hl)
	_preset_label = Label.new()
	_preset_label.clip_text = true
	_body.add_child(_preset_label)
	var gr := HBoxContainer.new()
	_body.add_child(gr)
	_group = OptionButton.new()
	_group.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_group.add_item("Все группы")
	_group.set_item_metadata(0, "")
	for g in TerraOcean.preset_groups():
		_group.add_item(str(g[2]) if (g as Array).size() > 2 else str(g[1]))
		_group.set_item_metadata(_group.item_count - 1, str(g[0]))
	_group.item_selected.connect(func(_i): fill_presets())
	gr.add_child(_group)
	_search = LineEdit.new()
	_search.placeholder_text = "Поиск…"
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.text_changed.connect(func(_t): fill_presets())
	gr.add_child(_search)
	_presets = ItemList.new()
	_presets.custom_minimum_size = Vector2(0, 220)
	_presets.item_selected.connect(func(i: int): _set_prop("water_preset", str(_presets.get_item_metadata(i))))
	_body.add_child(_presets)
	# WT11: правка воды (пресет -> «custom», сохраняется со сценой) и свой пресет
	var wl := Label.new()
	wl.text = "Вода: правка (сохраняется со сценой)"
	_body.add_child(wl)
	var wg := GridContainer.new()
	wg.columns = 2
	wg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(wg)
	for r in WATER_EDITS:
		var key: String = r[0]
		var ws := _slider(wg, r[1], r[2], r[3], r[2], r[4])
		ws.value_changed.connect(func(v: float): set_water_value(key, v))
		water_rows[key] = ws
	var ub := HBoxContainer.new()
	_body.add_child(ub)
	_user_name = LineEdit.new()
	_user_name.placeholder_text = "Название своего пресета"
	_user_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ub.add_child(_user_name)
	_b_save_user = Button.new()
	_b_save_user.text = "Сохранить как свой"
	_b_save_user.tooltip_text = "Вода и настройки волн и пены - в res://presets/my_water.json (группа «Свои»)"
	_b_save_user.pressed.connect(func(): save_user_preset(_user_name.text))
	ub.add_child(_b_save_user)
	_b_del_user = Button.new()
	_b_del_user.text = "Удалить"
	_b_del_user.tooltip_text = "Удалить выбранный свой пресет"
	_b_del_user.pressed.connect(delete_user_preset)
	ub.add_child(_b_del_user)
	_user_status = Label.new()
	_user_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.add_child(_user_status)
	fill_presets()
	_sync()


## Ползунок с постоянной подписью слева и значением в поле фиксированной ширины справа (как terra_dock._slider).
func _slider(grid: GridContainer, label: String, lo: float, hi: float, v: float, step: float) -> HSlider:
	var l := Label.new()
	l.text = label
	grid.add_child(l)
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
	vl.custom_minimum_size = Vector2(52, 0)
	vl.clip_text = true
	vl.text = ("%.2f" % v) if step < 1.0 else str(int(v))
	s.value_changed.connect(func(x): vl.text = ("%.2f" % x) if step < 1.0 else str(int(x)))
	row.add_child(s)
	row.add_child(vl)
	grid.add_child(row)
	return s


## Подпись ползунка (постоянная) - для тестов.
func slider_label(key: String) -> String:
	var s: HSlider = rows[key]
	var grid := s.get_parent().get_parent()
	return (grid.get_child(s.get_parent().get_index() - 1) as Label).text


## Поле значения справа от ползунка.
func slider_value_label(key: String) -> Label:
	var s: HSlider = rows[key]
	return s.get_parent().get_child(1) as Label


## Пресеты в списке: группа и поиск (по id, русскому и английскому названию).
func fill_presets() -> void:
	if _presets == null:
		return
	_presets.clear()
	var grp: String = _group.get_item_metadata(_group.selected) if _group.selected >= 0 else ""
	var needle := _search.text.strip_edges().to_lower()
	TerraOcean._load_presets()
	for id in TerraOcean.WATER_ORDER:
		var p: Dictionary = TerraOcean.WATER_PRESETS[id]
		if grp != "" and str(p.get("group", "")) != grp:
			continue
		var ru := str(p.get("ru", p.get("name", id)))
		if needle != "" and not (needle in str(id).to_lower() or needle in ru.to_lower() or needle in str(p.get("name", "")).to_lower()):
			continue
		_presets.add_item(ru)
		_presets.set_item_metadata(_presets.item_count - 1, id)
		_presets.set_item_tooltip(_presets.item_count - 1, "%s (%s)" % [str(p.get("name", id)), id])
		if ocean and id == ocean.water_preset:
			_presets.select(_presets.item_count - 1)


## Работать с этим морем (выделили в дереве / выбрали в списке / тест).
func bind(o: TerraOcean) -> void:
	ocean = o
	refresh_list()
	_sync()


## Моря редактируемой сцены - в список.
func refresh_list() -> void:
	if _list == null:
		return
	_oceans.clear()
	_list.clear()
	var root: Node = plugin.scene_root() if plugin else (ocean.get_tree().root if ocean and ocean.is_inside_tree() else null)
	if root:
		_collect(root, _oceans)
	if ocean and is_instance_valid(ocean) and not _oceans.has(ocean):
		_oceans.append(ocean)
	if (ocean == null or not is_instance_valid(ocean)) and not _oceans.is_empty():
		ocean = _oceans[0]
	for o in _oceans:
		_list.add_item(str((o as Node).name))
	_list.selected = _oceans.find(ocean)
	_sync()


func _collect(n: Node, out: Array) -> void:
	if n is TerraOcean:
		out.append(n)
	for ch in n.get_children():
		_collect(ch, out)


func _sync() -> void:
	if _status == null:
		return
	_syncing = true
	var has := ocean != null and is_instance_valid(ocean)
	_body.visible = has
	_b_select.disabled = not has
	_b_link.disabled = not has
	if has:
		for key in rows:
			(rows[key] as HSlider).set_value_no_signal(float(ocean.get(key)))
			var s: HSlider = rows[key]
			slider_value_label(key).text = ("%.2f" % s.value) if s.step < 1.0 else str(int(s.value))
		for key in _checks:
			(_checks[key] as CheckBox).set_pressed_no_signal(bool(ocean.get(key)))
		_floor_mode.select(clampi(ocean.sea_floor_mode, 0, FLOOR_MODES.size() - 1))
		for key in water_rows:
			var ws: HSlider = water_rows[key]
			ws.set_value_no_signal(float(ocean.water.get(key, ws.min_value)))
			var vl := ws.get_parent().get_child(1) as Label
			vl.text = "%.2f" % ws.value
		_b_del_user.disabled = not TerraOcean.user_presets().has(ocean.water_preset)
		_preset_label.text = _preset_title()
		var t := ocean.terrain_node()
		_terrain_label.text = "Рельеф: " + (str(t.name) if t else "не связан")
		fill_presets()
	else:
		_terrain_label.text = ""
	_status.text = status_text()
	_syncing = false


## Строка состояния: ветер, высота волн, карта глубины.
func status_text() -> String:
	if ocean == null or not is_instance_valid(ocean):
		return "В сцене нет моря - «Создать море»."
	var s := "Ветер %.1f м/с, Hs %.1f м" % [ocean.wind_speed(), ocean.target_hs()]
	s += ", FFT" if ocean.fft_active() else ", Герстнер"
	if ocean.depth_map != null and ocean.depth_map.valid():
		s += ", карта глубины %.1f км" % (ocean.depth_map.size_m() / 1000.0)
	if ocean.surf_zone != null and ocean.surf_zone.section_count > 0:
		s += ", прибой: %d срезов, обрушение %.1f м" % [ocean.surf_zone.section_count, ocean.surf_zone.height_b]
	var fr := str(ocean.fog_state.get("regime", "none"))
	if fr != "none":
		s += ", туман: " + ({"steam": "парение", "advection": "адвективный"}.get(fr, fr) as String)
	return s


func _set_prop(key: String, v: Variant) -> void:
	if _syncing or ocean == null or not is_instance_valid(ocean):
		return
	if key == "quality":
		ocean.apply_quality(int(v))
	else:
		ocean.set(key, v)
	if key == "water_preset":
		_preset_label.text = TerraOcean.preset_name(str(v), "ru")
	_status.text = status_text()
	if plugin:
		plugin.mark_unsaved()


## WT11: ручная правка воды (пресет -> «custom»; со сценой сохраняется вся вода).
func set_water_value(key: String, v: float) -> void:
	if _syncing or ocean == null or not is_instance_valid(ocean):
		return
	if key == "temp":
		ocean.set_water_temp(v)
	else:
		ocean.set_water(key, v)
	_preset_label.text = _preset_title()
	_status.text = status_text()
	if plugin:
		plugin.mark_unsaved()


func _preset_title() -> String:
	if ocean.water_preset == "custom":
		var base := TerraOcean.preset_name(ocean.water_base, "ru") if ocean.water_base != "" else "?"
		return "Своя вода (правка «%s»)" % base
	return TerraOcean.preset_name(ocean.water_preset, "ru")


## WT11: сохранить воду моря как свой пресет (название - и id).
func save_user_preset(title: String) -> Error:
	if ocean == null or not is_instance_valid(ocean):
		return ERR_UNCONFIGURED
	title = title.strip_edges()
	if title == "":
		_user_status.text = "Нужно название."
		return ERR_INVALID_PARAMETER
	var id := "my_" + title.to_lower().replace(" ", "_").replace("/", "_")
	var e := ocean.save_user_preset(id, title)
	_user_status.text = ("Сохранено: «%s» (группа «Свои»)." % title) if e == OK else ("Не сохранено (ошибка %d)." % e)
	_fill_groups()
	_sync()
	if plugin and e == OK:
		plugin.mark_unsaved()
	return e


## WT11: удалить выбранный свой пресет (вода моря остаётся как есть - «custom»).
func delete_user_preset() -> void:
	if ocean == null or not TerraOcean.user_presets().has(ocean.water_preset):
		return
	var id := ocean.water_preset
	var keep := ocean.water.duplicate(true)
	if ocean.delete_user_preset(id) == OK:
		ocean.water_custom = keep
		ocean.water_preset = "custom"
		ocean._apply_custom()
		_user_status.text = "Удалено."
	_fill_groups()
	_sync()


func _fill_groups() -> void:
	var sel: String = _group.get_item_metadata(_group.selected) if _group.selected >= 0 else ""
	_group.clear()
	_group.add_item("Все группы")
	_group.set_item_metadata(0, "")
	for g in TerraOcean.preset_groups():
		_group.add_item(str(g[2]) if (g as Array).size() > 2 else str(g[1]))
		_group.set_item_metadata(_group.item_count - 1, str(g[0]))
		if str(g[0]) == sel:
			_group.select(_group.item_count - 1)
	fill_presets()


## Создать море в корне сцены (имя Ocean), связать с единственным рельефом.
func create_ocean() -> TerraOcean:
	var root: Node = plugin.scene_root() if plugin else null
	if root == null:
		return null
	var o := TerraOcean.new()
	o.name = "Ocean"
	root.add_child(o, true)
	o.owner = root
	var ts: Array = []
	_collect_terrains(root, ts)
	if ts.size() == 1:
		o.terrain = o.get_path_to(ts[0])
		var wl := float((ts[0] as TerraTerrain).water_level)
		o.sea_level = wl if wl > -10000.0 else 0.0
	bind(o)
	if plugin:
		plugin.select(o)
		plugin.mark_unsaved()
	return o


func _collect_terrains(n: Node, out: Array) -> void:
	if n is TerraTerrain:
		out.append(n)
	for ch in n.get_children():
		_collect_terrains(ch, out)


## Связать море с первым рельефом сцены.
func link_terrain() -> void:
	if ocean == null:
		return
	var root: Node = plugin.scene_root() if plugin else ocean.get_tree().root
	var ts: Array = []
	_collect_terrains(root, ts)
	if ts.is_empty():
		_terrain_label.text = "Рельеф: в сцене нет TerraTerrain"
		return
	ocean.terrain = ocean.get_path_to(ts[0])
	if plugin:
		plugin.mark_unsaved()
	_sync()


var _t := 0.0


func _process(delta: float) -> void:
	_t += delta
	if _t < 0.5 or not is_visible_in_tree():
		return
	_t = 0.0
	if _status:
		_status.text = status_text()
