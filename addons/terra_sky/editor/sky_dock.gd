@tool
extends VBoxContainer
## Панель «Облака» (WS0-WS1): небо сцены (TerraSky) - выбрать из списка или создать (с солнцем и окружением сцены,
## если они есть), время суток, дата, место, ход времени и пауза, качество; облака - пресет и слои: список (добавить
## род, удалить), у выбранного слоя - род, вид, покрытие, основание, толщина, плотность, ветер высоты (откуда,
## скорость), фаза жизни, зерно, mammatus. Подписи ползунков постоянные; значение - в поле фиксированной ширины
## справа (как панели Terra и «Вода»). Без плагина (тесты) - работает с небом, переданным в bind().

var plugin: EditorPlugin = null
var sky: TerraSky = null

## Ползунки неба: свойство -> HSlider
var rows := {}
## Ползунки слоя: ключ слоя -> HSlider
var layer_rows := {}
var _checks := {}
var _list: OptionButton
var _skies: Array = []
var _b_create: Button
var _b_select: Button
var _status: Label
var _body: VBoxContainer
var _preset: OptionButton
var _layers: ItemList
var _add_genus: OptionButton
var _b_add: Button
var _b_remove: Button
var _layer_box: VBoxContainer
var _genus: OptionButton
var _species: OptionButton
var _mammatus: CheckBox
var _layer_title: Label
var _syncing := false
var layer_index := -1

## Ползунки неба: свойство, подпись, от, до, шаг.
const SLIDERS := [
	["time_of_day", "Время суток, ч", 0.0, 24.0, 0.05],
	["day_of_year", "День года", 1.0, 366.0, 1.0],
	["year", "Год", 1900.0, 2100.0, 1.0],
	["latitude", "Широта, °", -90.0, 90.0, 0.01],
	["longitude", "Долгота, °", -180.0, 180.0, 0.01],
	["time_scale", "Ход времени, ×", 0.0, 600.0, 1.0],
	["quality", "Качество (0-3)", 0.0, 3.0, 1.0],
]
const CHECKS := [
	["paused", "Пауза (время и облака стоят)"],
	["editor_preview", "Облака в редакторе"],
	["show_constellations", "Линии созвездий"],
	["show_star_names", "Имена звёзд"],
]
## Ползунки слоя: ключ, подпись, от, до, шаг.
const LAYER_SLIDERS := [
	["coverage", "Покрытие", 0.0, 1.0, 0.01],
	["base", "Основание, м", 0.0, 13000.0, 10.0],
	["thickness", "Толщина, м", 20.0, 12000.0, 10.0],
	["density", "Плотность", 0.0, 3.0, 0.01],
	["wind_dir", "Ветер откуда, °", 0.0, 360.0, 1.0],
	["wind_speed", "Ветер, м/с", 0.0, 80.0, 0.5],
	["life", "Фаза жизни", 0.0, 1.0, 0.01],
	["seed", "Зерно", 0.0, 99.0, 1.0],
]


func _ready() -> void:
	if get_child_count() > 0:
		return
	_build()


func _build() -> void:
	var top := HBoxContainer.new()
	add_child(top)
	var l := Label.new()
	l.text = "Небо"
	top.add_child(l)
	_list = OptionButton.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.item_selected.connect(func(i: int):
		if i >= 0 and i < _skies.size():
			bind(_skies[i])
			if plugin:
				plugin.select(_skies[i]))
	top.add_child(_list)
	var bar := HBoxContainer.new()
	add_child(bar)
	_b_create = Button.new()
	_b_create.text = "Создать небо"
	_b_create.tooltip_text = "Добавить TerraSky в корень сцены (с WorldEnvironment и солнцем сцены, если они есть)"
	_b_create.pressed.connect(create_sky)
	bar.add_child(_b_create)
	_b_select = Button.new()
	_b_select.text = "Выделить"
	_b_select.pressed.connect(func():
		if plugin and sky:
			plugin.select(sky))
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
	var h1 := Label.new()
	h1.text = "Время и место"
	_body.add_child(h1)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(grid)
	for r in SLIDERS:
		var key: String = r[0]
		var s := _slider(grid, r[1], r[2], r[3], r[2], r[4], _hours if key == "time_of_day" else Callable())
		s.value_changed.connect(func(v: float): _set_prop(key, v))
		rows[key] = s
	for c in CHECKS:
		var key: String = c[0]
		var cb := CheckBox.new()
		cb.text = c[1]
		cb.toggled.connect(func(on: bool): _set_prop(key, on))
		_body.add_child(cb)
		_checks[key] = cb
	_body.add_child(HSeparator.new())
	var h2 := Label.new()
	h2.text = "Облака"
	_body.add_child(h2)
	var pr := HBoxContainer.new()
	_body.add_child(pr)
	var pl := Label.new()
	pl.text = "Пресет"
	pr.add_child(pl)
	_preset = OptionButton.new()
	_preset.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preset.clip_text = true
	_preset.add_item("— свои слои —")
	_preset.set_item_metadata(0, "")
	for p in TerraSky.preset_list():
		_preset.add_item(str(p[1]))
		_preset.set_item_metadata(_preset.item_count - 1, str(p[0]))
	_preset.item_selected.connect(func(i: int): apply_preset(str(_preset.get_item_metadata(i))))
	pr.add_child(_preset)
	_layers = ItemList.new()
	_layers.custom_minimum_size = Vector2(0, 120)
	_layers.item_selected.connect(func(i: int): select_layer(i))
	_body.add_child(_layers)
	var lb := HBoxContainer.new()
	_body.add_child(lb)
	_add_genus = OptionButton.new()
	for g in CloudLayers.GENERA:
		_add_genus.add_item("%s — %s" % [g, CloudLayers.GENUS[g]["ru"]])
		_add_genus.set_item_metadata(_add_genus.item_count - 1, g)
	_add_genus.select(CloudLayers.GENERA.find("Cu"))
	_add_genus.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_add_genus.clip_text = true
	lb.add_child(_add_genus)
	_b_add = Button.new()
	_b_add.text = "Добавить слой"
	_b_add.pressed.connect(func(): add_layer(str(_add_genus.get_item_metadata(_add_genus.selected))))
	lb.add_child(_b_add)
	_b_remove = Button.new()
	_b_remove.text = "Удалить"
	_b_remove.pressed.connect(func(): remove_layer(layer_index))
	lb.add_child(_b_remove)
	# выбранный слой
	_layer_box = VBoxContainer.new()
	_layer_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(_layer_box)
	_layer_title = Label.new()
	_layer_title.clip_text = true
	_layer_box.add_child(_layer_title)
	var lg := GridContainer.new()
	lg.columns = 2
	lg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_layer_box.add_child(lg)
	var gl := Label.new()
	gl.text = "Род"
	lg.add_child(gl)
	_genus = OptionButton.new()
	_genus.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_genus.clip_text = true
	for g in CloudLayers.GENERA:
		_genus.add_item("%s — %s" % [g, CloudLayers.GENUS[g]["ru"]])
		_genus.set_item_metadata(_genus.item_count - 1, g)
	_genus.item_selected.connect(func(i: int): set_layer_genus(str(_genus.get_item_metadata(i))))
	lg.add_child(_genus)
	var sl := Label.new()
	sl.text = "Вид"
	lg.add_child(sl)
	_species = OptionButton.new()
	_species.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_species.clip_text = true
	_species.item_selected.connect(func(i: int): set_layer_species(str(_species.get_item_metadata(i))))
	lg.add_child(_species)
	for r in LAYER_SLIDERS:
		var key: String = r[0]
		var s := _slider(lg, r[1], r[2], r[3], r[2], r[4])
		s.value_changed.connect(func(v: float): _set_layer_prop(key, v))
		layer_rows[key] = s
	_mammatus = CheckBox.new()
	_mammatus.text = "Вымя под наковальней (Cb mammatus)"
	_mammatus.toggled.connect(func(on: bool): _set_layer_prop("mammatus", on))
	_layer_box.add_child(_mammatus)
	_sync()


## Ползунок с постоянной подписью слева и значением в поле фиксированной ширины справа (как water_dock._slider).
## fmt - своя запись значения (время - чч:мм).
func _slider(grid: GridContainer, label: String, lo: float, hi: float, v: float, step: float, fmt := Callable()) -> HSlider:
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
	var f := fmt if fmt.is_valid() else _num.bind(step)
	vl.text = f.call(v)
	s.value_changed.connect(func(x): vl.text = f.call(x))
	s.set_meta("fmt", f)
	row.add_child(s)
	row.add_child(vl)
	grid.add_child(row)
	return s


static func _num(x: float, step: float) -> String:
	return ("%.2f" % x) if step < 1.0 else str(int(x))


static func _hours(x: float) -> String:
	var m := roundi(x * 60.0)
	return "%02d:%02d" % [(m / 60) % 24, m % 60]


## Подпись ползунка неба (постоянная) - для тестов.
func slider_label(key: String) -> String:
	return _label_of(rows[key])


## Поле значения справа от ползунка неба.
func slider_value_label(key: String) -> Label:
	return (rows[key] as HSlider).get_parent().get_child(1) as Label


func layer_slider_label(key: String) -> String:
	return _label_of(layer_rows[key])


func layer_value_label(key: String) -> Label:
	return (layer_rows[key] as HSlider).get_parent().get_child(1) as Label


static func _label_of(s: HSlider) -> String:
	var grid := s.get_parent().get_parent()
	return (grid.get_child(s.get_parent().get_index() - 1) as Label).text


static func _show(s: HSlider, v: float) -> void:
	s.set_value_no_signal(v)
	var f: Callable = s.get_meta("fmt")
	(s.get_parent().get_child(1) as Label).text = f.call(s.value)


## Работать с этим небом (выделили в дереве / выбрали в списке / тест).
func bind(s: TerraSky) -> void:
	if sky != null and is_instance_valid(sky) and sky.layers_changed.is_connected(_on_layers_changed):
		sky.layers_changed.disconnect(_on_layers_changed)
	sky = s
	if sky != null and not sky.layers_changed.is_connected(_on_layers_changed):
		sky.layers_changed.connect(_on_layers_changed)
	layer_index = 0 if sky != null and not sky.cloud_layers.is_empty() else -1
	refresh_list()


func _on_layers_changed() -> void:
	if not _syncing:
		_sync_layers()


## Небеса редактируемой сцены - в список.
func refresh_list() -> void:
	if _list == null:
		return
	_skies.clear()
	_list.clear()
	var root: Node = plugin.scene_root() if plugin else (sky.get_tree().root if sky and sky.is_inside_tree() else null)
	if root:
		_collect(root, _skies)
	if sky and is_instance_valid(sky) and not _skies.has(sky):
		_skies.append(sky)
	if (sky == null or not is_instance_valid(sky)) and not _skies.is_empty():
		bind(_skies[0])
		return
	for s in _skies:
		_list.add_item(str((s as Node).name))
	_list.selected = _skies.find(sky)
	_sync()


func _collect(n: Node, out: Array) -> void:
	if n is TerraSky:
		out.append(n)
	for ch in n.get_children():
		_collect(ch, out)


func _has() -> bool:
	return sky != null and is_instance_valid(sky)


func _sync() -> void:
	if _status == null:
		return
	_syncing = true
	var has := _has()
	_body.visible = has
	_b_select.disabled = not has
	if has:
		for key in rows:
			_show(rows[key], float(sky.get(key)))
		for key in _checks:
			(_checks[key] as CheckBox).set_pressed_no_signal(bool(sky.get(key)))
	_syncing = false
	_sync_layers()
	_status.text = status_text()


## Список слоёв, пресет и поля выбранного слоя - по небу.
func _sync_layers() -> void:
	if _layers == null or not _has():
		return
	_syncing = true
	var pi := 0
	for i in _preset.item_count:
		if str(_preset.get_item_metadata(i)) == sky.preset:
			pi = i
	_preset.select(pi)
	_layers.clear()
	for l in sky.cloud_layers:
		_layers.add_item(CloudLayers.title(l))
	var n := sky.cloud_layers.size()
	if layer_index >= n:
		layer_index = n - 1
	if layer_index < 0 and n > 0:
		layer_index = 0
	_layer_box.visible = layer_index >= 0
	_b_remove.disabled = layer_index < 0
	_b_add.disabled = n >= CloudLayers.MAX_LAYERS
	if layer_index >= 0:
		_layers.select(layer_index)
		var l: Dictionary = sky.cloud_layers[layer_index]
		var g := str(l["genus"])
		_layer_title.text = "%s · ярус: %s" % [CloudLayers.title(l), CloudLayers.TIER_RU.get(CloudLayers.tier(g), "")]
		_genus.select(CloudLayers.GENERA.find(g))
		_fill_species(g, str(l["species"]))
		for key in layer_rows:
			_show(layer_rows[key], float(l[key]))
		_mammatus.set_pressed_no_signal(bool(l["mammatus"]))
		_mammatus.visible = g == "Cb"
	_syncing = false


func _fill_species(genus: String, cur: String) -> void:
	_species.clear()
	var sp: Array = CloudLayers.GENUS[genus]["species"]
	if sp.is_empty():
		_species.add_item("—")
		_species.set_item_metadata(0, "")
	for s in sp:
		_species.add_item("%s — %s" % [s, CloudLayers.SPECIES_RU.get(s, s)])
		_species.set_item_metadata(_species.item_count - 1, s)
		if s == cur:
			_species.select(_species.item_count - 1)
	_species.disabled = sp.is_empty()


## Строка состояния: время, солнце, облачность.
func status_text() -> String:
	if not _has():
		return "В сцене нет неба - «Создать небо»."
	return sky.status_text()


func _set_prop(key: String, v: Variant) -> void:
	if _syncing or not _has():
		return
	if key == "quality":
		sky.apply_quality(int(v))
	elif key in ["day_of_year", "year"]:
		sky.set(key, int(v))
	else:
		sky.set(key, v)
	sky.update_now()
	_status.text = status_text()
	_mark()


func _mark() -> void:
	if plugin:
		plugin.mark_unsaved()


func apply_preset(id: String) -> void:
	if _syncing or not _has() or id == "":
		return
	sky.apply_preset(id)
	layer_index = 0 if not sky.cloud_layers.is_empty() else -1
	sky.update_now()
	_sync_layers()
	_status.text = status_text()
	_mark()


func select_layer(i: int) -> void:
	layer_index = i
	_sync_layers()


func add_layer(genus: String) -> int:
	if not _has():
		return -1
	var i := sky.add_layer(genus)
	if i >= 0:
		layer_index = i
	_sync_layers()
	_mark()
	return i


func remove_layer(i: int) -> void:
	if not _has() or i < 0:
		return
	sky.remove_layer(i)
	layer_index = mini(i, sky.cloud_layers.size() - 1)
	_sync_layers()
	_mark()


func _set_layer_prop(key: String, v: Variant) -> void:
	if _syncing or not _has() or layer_index < 0:
		return
	var d := {key: v}
	if key == "seed":
		d[key] = int(v)
	var l: Dictionary = sky.cloud_layers[layer_index]
	if key == "life" and str(l["genus"]) == "Cu":
		d["species"] = CloudLayers.cu_species(float(v))     # Cu: вид следует за фазой жизни
	_syncing = true
	sky.set_layer(layer_index, d)
	_syncing = false
	sky.update_now()
	_sync_layers()
	_mark()


## Сменить род выбранного слоя: высоты и вид - по умолчанию рода, покрытие и ветер - как были.
func set_layer_genus(genus: String) -> void:
	if _syncing or not _has() or layer_index < 0:
		return
	var old: Dictionary = sky.cloud_layers[layer_index]
	var nl := CloudLayers.make(genus, {"coverage": old["coverage"], "wind_dir": old["wind_dir"], "seed": old["seed"]})
	_syncing = true
	sky.set_layer(layer_index, nl)
	_syncing = false
	sky.update_now()
	_sync_layers()
	_mark()


func set_layer_species(sp: String) -> void:
	if _syncing or not _has() or layer_index < 0:
		return
	var d := {"species": sp}
	var l: Dictionary = sky.cloud_layers[layer_index]
	if str(l["genus"]) == "Cu" and CloudLayers.CU_SPECIES_LIFE.has(sp):
		d["life"] = CloudLayers.CU_SPECIES_LIFE[sp]
	_syncing = true
	sky.set_layer(layer_index, d)
	_syncing = false
	sky.update_now()
	_sync_layers()
	_mark()


## Создать небо в корне сцены: окружение и солнце сцены (первые WorldEnvironment и DirectionalLight3D), пресет
## «Хорошая погода».
func create_sky() -> TerraSky:
	var root: Node = plugin.scene_root() if plugin else null
	if root == null:
		return null
	var s := TerraSky.new()
	s.name = "Sky"
	var we := _first(root, "WorldEnvironment")
	var sun := _first(root, "DirectionalLight3D")
	root.add_child(s, true)
	s.owner = root
	if we:
		s.world_environment = s.get_path_to(we)
	if sun:
		s.sun = s.get_path_to(sun)
	s.apply_preset("fair")
	bind(s)
	if plugin:
		plugin.select(s)
		plugin.mark_unsaved()
	return s


static func _first(n: Node, cls: String) -> Node:
	if n.is_class(cls):
		return n
	for ch in n.get_children():
		var r := _first(ch, cls)
		if r != null:
			return r
	return null


var _t := 0.0


func _process(delta: float) -> void:
	_t += delta
	if _t < 0.5 or not is_visible_in_tree():
		return
	_t = 0.0
	if _status:
		_status.text = status_text()
