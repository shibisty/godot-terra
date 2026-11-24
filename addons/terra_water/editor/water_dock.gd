@tool
extends VBoxContainer
## Панель «Вода» (WT0): море сцены (TerraOcean) - выбрать из списка или создать (связывается с рельефом сцены, если
## он один), и его настройки: уровень моря, ветер (Бофорт, откуда дует), волны (зыбь, высота вручную), пена
## (количество, барашки, время жизни), вид воды (пресет: группа, поиск по названию), качество, пауза, просмотр в
## редакторе. Подписи ползунков постоянные; значение - в поле фиксированной ширины справа (как панель Terra).
## Без плагина (тесты) - работает с морем, переданным в bind().
## WT3-WT5: раздел «Водоёмы» - озеро кликом во вьюпорте («залить отсюда» до перелива), у выделенного узла, авто-озёра
## во впадинах глубже X, река (узел с Path3D для правки оси), лужи (участок); список водоёмов сцены; настройки
## выбранного (уровень, радиус, ширина, расход ... - ползунки с постоянной подписью), пресет воды (озёра, реки,
## болота), «Залить до перелива», «Погода для водоёмов» (море без воды - ветер и волны). Правки - с отменой (Ctrl+Z).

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

## WT3-WT5: водоёмы
var body: TerraWaterBody = null
## Корень для новых водоёмов без рельефа (тесты; в редакторе - рельеф сцены или корень сцены).
var bodies_root: Node = null
## Режим «озеро кликом»: следующий клик во вьюпорте 3D ставит озеро (plugin._forward_3d_gui_input).
var pick_lake := false
var body_rows := {}
var _bodies: Array = []
var _bodies_box: VBoxContainer
var _body_list: ItemList
var _body_grid: GridContainer
var _body_box: VBoxContainer
var _body_title: Label
var _body_preset: OptionButton
var _b_pick: Button
var _b_spill: Button
var _auto_depth: HSlider
var _auto_radius: HSlider
var _bodies_status: Label

## Ползунки водоёма по типу: свойство, подпись, от, до, шаг (уровень - вокруг текущего).
const LAKE_SLIDERS := [["level", "Уровень, м", -50.0, 50.0, 0.01], ["radius", "Радиус заливки, м", 5.0, 2000.0, 1.0],
	["wind_k", "Ветер над водой", 0.0, 1.5, 0.01], ["rain", "Дождь (рябь)", 0.0, 1.0, 0.01]]
const RIVER_SLIDERS := [["width", "Ширина, м", 0.3, 200.0, 0.1], ["discharge", "Расход, м³/с", 0.01, 5000.0, 0.01],
	["manning", "Шероховатость n", 0.01, 0.15, 0.001], ["foam_scale", "Пена", 0.0, 3.0, 0.01],
	["wind_k", "Ветер над водой", 0.0, 1.5, 0.01], ["rain", "Дождь (рябь)", 0.0, 1.0, 0.01]]
const PUDDLE_SLIDERS := [["fill", "Налито (дождь)", 0.0, 1.0, 0.01], ["min_depth", "Лужа глубже, м", 0.0, 0.5, 0.005],
	["max_depth", "Лужа мельче, м", 0.05, 3.0, 0.01], ["max_area", "Площадь до, м²", 1.0, 1000.0, 1.0],
	["rain", "Дождь (рябь)", 0.0, 1.0, 0.01]]
const BODY_GROUPS := ["lake", "river", "wetland", "user"]    ## WT11: и свои пресеты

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
	_bodies_box = VBoxContainer.new()
	_bodies_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_child(_bodies_box)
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
	_build_bodies()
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
	refresh_bodies()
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
	if _bodies_status and not pick_lake:
		_bodies_status.text = bodies_status()
	if body != null and is_instance_valid(body) and _body_title:
		_body_title.text = body.summary()
	if _b_pick and _b_pick.button_pressed != pick_lake:
		_b_pick.set_pressed_no_signal(pick_lake)


# ---------------- WT3-WT5: водоёмы ----------------

func _build_bodies() -> void:
	var b := _bodies_box
	b.add_child(HSeparator.new())
	var h := Label.new()
	h.text = "Водоёмы"
	b.add_child(h)
	var r1 := HFlowContainer.new()
	b.add_child(r1)
	_b_pick = Button.new()
	_b_pick.text = "Озеро кликом"
	_b_pick.toggle_mode = true
	_b_pick.tooltip_text = "Следующий клик во вьюпорте 3D - озеро: вода заливает котловину от точки до перелива"
	_b_pick.toggled.connect(func(on: bool): pick_lake = on)
	r1.add_child(_b_pick)
	var bs := Button.new()
	bs.text = "Озеро у выделенного"
	bs.tooltip_text = "Озеро от точки выделенного узла (x, z), до перелива котловины"
	bs.pressed.connect(func(): add_lake(_anchor_point(), true))
	r1.add_child(bs)
	var br := Button.new()
	br.text = "Река"
	br.tooltip_text = "Река у выделенного узла: точки оси - дочерний Path3D «Path» (выделить и править инструментами Path3D)"
	br.pressed.connect(func(): add_river(_anchor_point()))
	r1.add_child(br)
	var bp := Button.new()
	bp.text = "Лужи"
	bp.tooltip_text = "Участок луж у выделенного узла (мелкие впадины после дождя)"
	bp.pressed.connect(func(): add_puddles(_anchor_point()))
	r1.add_child(bp)
	var bw := Button.new()
	bw.text = "Погода для водоёмов"
	bw.tooltip_text = "Море без воды (TerraOcean, draw_sea выкл.): ветер и волны водоёмов, если моря в сцене нет"
	bw.pressed.connect(add_weather)
	r1.add_child(bw)
	# авто-озёра во впадинах
	var ag := GridContainer.new()
	ag.columns = 2
	ag.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_child(ag)
	_auto_depth = _slider(ag, "Авто-озёра: впадины глубже, м", 0.2, 30.0, 2.0, 0.1)
	_auto_radius = _slider(ag, "Авто-озёра: участок, м", 50.0, 2000.0, 300.0, 10.0)
	var ba := Button.new()
	ba.text = "Найти озёра во впадинах"
	ba.tooltip_text = "Впадины рельефа (Priority-Flood) глубже порога вокруг выделенного узла - озёра до перелива"
	ba.pressed.connect(func(): auto_lakes(_anchor_point(), _auto_radius.value, _auto_depth.value))
	b.add_child(ba)
	_bodies_status = Label.new()
	_bodies_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	b.add_child(_bodies_status)
	_body_list = ItemList.new()
	_body_list.custom_minimum_size = Vector2(0, 110)
	_body_list.item_selected.connect(func(i: int):
		if i >= 0 and i < _bodies.size():
			bind_body(_bodies[i])
			if plugin:
				plugin.select(_bodies[i]))
	b.add_child(_body_list)
	# выбранный водоём
	_body_box = VBoxContainer.new()
	_body_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_child(_body_box)
	_body_title = Label.new()
	_body_title.clip_text = true
	_body_box.add_child(_body_title)
	_body_grid = GridContainer.new()
	_body_grid.columns = 2
	_body_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body_box.add_child(_body_grid)
	var pr := HBoxContainer.new()
	_body_box.add_child(pr)
	var pl := Label.new()
	pl.text = "Вода"
	pr.add_child(pl)
	_body_preset = OptionButton.new()
	_body_preset.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body_preset.fit_to_longest_item = false
	TerraOcean._load_presets()
	for g in TerraOcean.preset_groups():
		if not BODY_GROUPS.has(str(g[0])):
			continue
		_body_preset.add_separator(str(g[2]) if (g as Array).size() > 2 else str(g[1]))
		for id in TerraOcean.presets_in(str(g[0])):
			_body_preset.add_item(TerraOcean.preset_name(id, "ru"))
			_body_preset.set_item_metadata(_body_preset.item_count - 1, id)
	_body_preset.item_selected.connect(func(i: int):
		var md = _body_preset.get_item_metadata(i)
		if md != null:
			set_body_preset(str(md)))
	pr.add_child(_body_preset)
	var bb := HFlowContainer.new()
	_body_box.add_child(bb)
	_b_spill = Button.new()
	_b_spill.text = "Залить до перелива"
	_b_spill.tooltip_text = "Уровень озера - седловина котловины (вода не уходит за перевал)"
	_b_spill.pressed.connect(func():
		var lk := body as TerraLake
		if lk != null:
			_set_body_prop("level", _spill_of(lk)))
	bb.add_child(_b_spill)
	var brb := Button.new()
	brb.text = "Перестроить"
	brb.pressed.connect(func():
		if body != null and is_instance_valid(body):
			body.request_rebuild())
	bb.add_child(brb)
	var bsel := Button.new()
	bsel.text = "Выделить ось (Path3D)"
	bsel.tooltip_text = "Река: выделить её Path3D - править точки оси"
	bsel.pressed.connect(func():
		var rv := body as TerraRiver
		if rv != null and plugin and rv.path() != null:
			plugin.select(rv.path()))
	bb.add_child(bsel)
	_body_box.visible = false


## Подпись ползунка водоёма (постоянная) - для тестов.
func body_slider_label(key: String) -> String:
	var s: HSlider = body_rows[key]
	var grid := s.get_parent().get_parent()
	return (grid.get_child(s.get_parent().get_index() - 1) as Label).text


func body_value_label(key: String) -> Label:
	var s: HSlider = body_rows[key]
	return s.get_parent().get_child(1) as Label


func body_count() -> int:
	return _bodies.size()


## Корень сцены для поиска (редактор - редактируемая сцена; тесты - bodies_root).
func _scene_root() -> Node:
	if plugin:
		return plugin.scene_root()
	return bodies_root


## Родитель новых водоёмов: рельеф сцены (первый TerraTerrain), иначе корень.
func _bodies_parent() -> Node:
	if bodies_root != null and plugin == null:
		return bodies_root
	var root := _scene_root()
	if root == null:
		return null
	var ts: Array = []
	_collect_terrains(root, ts)
	return ts[0] if not ts.is_empty() else root


## Точка привязки: выделенный Node3D (не водоём-родитель), иначе - перед камерой вьюпорта на рельефе, иначе 0.
func _anchor_point() -> Vector3:
	if plugin:
		for n in EditorInterface.get_selection().get_selected_nodes():
			if n is Node3D and not (n is TerraTerrain):
				return (n as Node3D).global_position
		var vp := EditorInterface.get_editor_viewport_3d(0)
		var cam := vp.get_camera_3d() if vp != null else null
		if cam != null:
			var hit = raycast_scene(cam.global_position, -cam.global_transform.basis.z)
			if hit != null:
				return hit
	return Vector3.ZERO


## Луч (сцена) - по первому рельефу сцены, иначе плоскость y = 0. null - мимо.
func raycast_scene(from: Vector3, dir: Vector3) -> Variant:
	var root := _scene_root()
	var ts: Array = []
	if root != null:
		_collect_terrains(root, ts)
	if not ts.is_empty():
		var t: TerraTerrain = ts[0]
		var lf := t.to_local(from)
		var ld := (t.global_transform.basis.inverse() * dir).normalized()
		var hit = t.raycast_local(lf, ld)
		if hit != null:
			return t.to_global(hit)
	if absf(dir.y) > 1e-4:
		var k := -from.y / dir.y
		if k > 0.0:
			return from + dir * k
	return null


## Добавить узел водоёма в сцену (с отменой), глобальная позиция pos.
func _add_body(n: TerraWaterBody, nm: String, pos: Vector3, action: String) -> void:
	var parent := _bodies_parent()
	if parent == null:
		return
	n.name = nm
	var root := _scene_root()
	if plugin:
		var ur: EditorUndoRedoManager = plugin.get_undo_redo()
		ur.create_action(action)
		ur.add_do_method(parent, "add_child", n, true)
		ur.add_do_method(self, "_own", n, root)
		ur.add_do_reference(n)
		ur.add_undo_method(parent, "remove_child", n)
		ur.commit_action()
	else:
		parent.add_child(n, true)
		_own(n, root)
	n.global_position = pos


func _own(n: Node, root: Node) -> void:
	if root == null or n == root:
		return
	n.owner = root
	for ch in n.get_children():
		_own(ch, root)


## Озеро от точки pos (сцена): до перелива котловины (spill) или на 1 м выше точки.
func add_lake(pos: Vector3, spill := true) -> TerraLake:
	var lk := TerraLake.new()
	_add_body(lk, "Lake", pos, "Водоём: озеро")
	if not lk.is_inside_tree():
		return null
	var lv := pos.y + 1.0
	if spill and lk.world() != null:
		var s := _spill_of(lk)
		if not is_nan(s):
			lv = s
	lk.level = lv
	bind_body(lk)
	_after_add(lk)
	return lk


func _spill_of(lk: TerraLake) -> float:
	var sp := lk.spill_info()
	if sp.is_empty() or is_nan(float(sp.get("level", NAN))):
		return NAN
	return float(sp["level"]) - 0.02


## Река у точки pos: ось - дочерний Path3D (две точки по x, ±40 м).
func add_river(pos: Vector3) -> TerraRiver:
	var rv := TerraRiver.new()
	var p := Path3D.new()
	p.name = "Path"
	p.curve = Curve3D.new()
	p.curve.add_point(Vector3(-40.0, 0.0, 0.0))
	p.curve.add_point(Vector3(40.0, 0.0, 0.0))
	rv.add_child(p)
	_add_body(rv, "River", pos, "Водоём: река")
	bind_body(rv)
	_after_add(rv)
	return rv


## Участок луж у точки pos.
func add_puddles(pos: Vector3) -> TerraPuddles:
	var pd := TerraPuddles.new()
	_add_body(pd, "Puddles", pos, "Водоём: лужи")
	bind_body(pd)
	_after_add(pd)
	return pd


## Море без воды (погода для водоёмов): ветер и FFT-волны.
func add_weather() -> TerraOcean:
	var root := _scene_root()
	if root == null:
		return null
	var o := TerraOcean.new()
	o.name = "Weather"
	o.draw_sea = false
	o.beaufort = 3.0
	if plugin:
		var ur: EditorUndoRedoManager = plugin.get_undo_redo()
		ur.create_action("Вода: погода для водоёмов")
		ur.add_do_method(root, "add_child", o, true)
		ur.add_do_method(self, "_own", o, root)
		ur.add_do_reference(o)
		ur.add_undo_method(root, "remove_child", o)
		ur.commit_action()
	else:
		root.add_child(o, true)
		o.owner = root
	bind(o)
	return o


func _after_add(n: Node) -> void:
	refresh_bodies()
	if plugin:
		plugin.select(n)
		plugin.mark_unsaved()


## Авто-озёра: впадины глубже min_depth в квадрате radius вокруг center - озеро до перелива в каждой.
func auto_lakes(center: Vector3, radius: float, min_depth: float) -> Array:
	var parent := _bodies_parent()
	var t := parent as TerraTerrain
	var out: Array = []
	if t == null or t.world == null:
		_bodies_status.text = "Авто-озёра: нужен рельеф (TerraTerrain) в сцене"
		return out
	var c := t.to_local(center)
	var st := maxf(t.world.spacing, radius * 2.0 / 300.0)
	var n := int(ceil(radius * 2.0 / st)) + 1
	var o := t.origin
	var off := Vector3(o.origin_x, o.origin_y, o.origin_z) if o != null else Vector3.ZERO
	var job := TerraWaterGrid.make_job(t.world, c.x - radius, c.z - radius, st, n, n, off)
	var g := TerraWaterGrid.build_job(job)
	var deps := TerraWaterFlood.depressions(g.h, g.nx, g.nz, g.step)
	for d in deps:
		if float(d["depth"]) < min_depth or (d["cells"] as PackedInt32Array).size() < 4:
			continue
		var k: int = d["deepest"]
		var p := g.point(k % g.nx, k / g.nx)
		var lk := TerraLake.new()
		lk.radius = maxf(sqrt(float(d["area"]) / PI) * 1.6 + st * 2.0, 10.0)
		_add_body(lk, "Lake", t.to_global(Vector3(p.x, float(d["bottom"]), p.y)), "Водоём: авто-озеро")
		lk.level = float(d["spill"]) - 0.02
		out.append(lk)
	_bodies_status.text = "Авто-озёра: найдено %d (впадины глубже %.1f м)" % [out.size(), min_depth]
	refresh_bodies()
	if plugin and not out.is_empty():
		plugin.mark_unsaved()
	return out


## Водоёмы сцены - в список.
func refresh_bodies() -> void:
	if _body_list == null:
		return
	_bodies.clear()
	_body_list.clear()
	var root := _scene_root()
	if root != null:
		_collect_bodies(root, _bodies)
	for b in _bodies:
		_body_list.add_item((b as TerraWaterBody).summary())
	var i := _bodies.find(body)
	if i >= 0:
		_body_list.select(i)
	if body != null and not is_instance_valid(body):
		bind_body(null)


func _collect_bodies(n: Node, out: Array) -> void:
	if n is TerraWaterBody:
		out.append(n)
	for ch in n.get_children():
		_collect_bodies(ch, out)


## Работать с этим водоёмом: ползунки по типу, пресет.
func bind_body(b: TerraWaterBody) -> void:
	body = b
	for ch in _body_grid.get_children():
		_body_grid.remove_child(ch)
		ch.queue_free()
	body_rows.clear()
	var has := b != null and is_instance_valid(b)
	_body_box.visible = has
	if not has:
		return
	var rows: Array = LAKE_SLIDERS if b is TerraLake else (RIVER_SLIDERS if b is TerraRiver else PUDDLE_SLIDERS)
	for r in rows:
		var key: String = r[0]
		var lo: float = r[2]
		var hi: float = r[3]
		var v := float(b.get(key))
		if key == "level":
			lo = floorf(v) - 30.0
			hi = floorf(v) + 30.0
		var s := _slider(_body_grid, r[1], lo, hi, v, r[4])
		s.value_changed.connect(func(x: float): _set_body_prop(key, x))
		body_rows[key] = s
	_b_spill.visible = b is TerraLake
	_sync_body()


func _sync_body() -> void:
	if body == null or not is_instance_valid(body):
		return
	_syncing = true
	for key in body_rows:
		var s: HSlider = body_rows[key]
		s.set_value_no_signal(float(body.get(key)))
		body_value_label(key).text = ("%.2f" % s.value) if s.step < 1.0 else str(int(s.value))
	_body_title.text = body.summary()
	for i in _body_preset.item_count:
		if _body_preset.get_item_metadata(i) != null and str(_body_preset.get_item_metadata(i)) == body.preset:
			_body_preset.select(i)
	_syncing = false


## Свойство водоёма (с отменой: протяжка ползунка - одно действие).
func _set_body_prop(key: String, v: Variant) -> void:
	if _syncing or body == null or not is_instance_valid(body):
		return
	if plugin:
		var ur: EditorUndoRedoManager = plugin.get_undo_redo()
		ur.create_action("Водоём: " + key, UndoRedo.MERGE_ENDS)
		ur.add_do_property(body, key, v)
		ur.add_undo_property(body, key, body.get(key))
		ur.commit_action()
		plugin.mark_unsaved()
	else:
		body.set(key, v)
	if body_rows.has(key):
		var s: HSlider = body_rows[key]
		if not is_equal_approx(s.value, float(v)):
			_syncing = true
			s.set_value_no_signal(float(v))
			_syncing = false
		body_value_label(key).text = ("%.2f" % float(v)) if s.step < 1.0 else str(int(float(v)))


## Пресет воды выбранного водоёма.
func set_body_preset(id: String) -> void:
	_set_body_prop("preset", id)
	_sync_body()


## Строка водоёмов: число и источник волн.
func bodies_status() -> String:
	var src := TerraOcean.current()
	var s := "Водоёмов: %d" % _bodies.size()
	if src == null:
		s += "; волны - служебный источник (ветер %.0f б.)" % TerraWater.default_beaufort
	else:
		s += "; волны и ветер - «%s»%s" % [src.name, "" if src.draw_sea else " (погода)"]
	# WT1: карта воды (мокрый берег, дно, зоны, растения - по месту)
	for mm in TerraWaterMap.all():
		var m: TerraWaterMap = mm
		if m.terrain != null and is_instance_valid(m.terrain):
			s += "; карта воды: %d тайлов (%.0f мс%s)" % [m.tiles.size(), m.build_ms, ", сборка…" if m.busy() else ""]
	return s
