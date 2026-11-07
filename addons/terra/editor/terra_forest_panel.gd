@tool
extends VBoxContainer
## FL: панель Terra → «Растения»: зоны растительности (TerraForest внутри рельефа, зоны — узлы TerraPlantZone).
## Зона — состав (виды, вероятность появления каждого; остаток — поляны), расстояние между деревьями (от / до),
## разброс возраста и жизненности, доля мёртвых и их вид, множитель мутаций, вариантов на вид, коллизия и корни
## по рельефу. «Кисть зоны» — ЛКМ во вьюпорте 3D красит выбранную зону, Ctrl — стирает, Ctrl+колесо — радиус;
## «Выбрать зону» — клик по зоне во вьюпорте; выделенную зону двигает / поворачивает / растягивает гизмо W / E / R.
## Время года — общее (TerraPlant.season), кистью не задаётся.

var dock
var _forest_l: Label
var _paint: Button
var _pick: Button
var _info: Label
var _radius: HSlider
var _radius_l: Label
var _zone: OptionButton
var _zname: LineEdit
var _zcolor: ColorPickerButton
var _species_box: VBoxContainer
var _params: GridContainer
var _status: Label
var _season: HSlider
var _wind: HSlider
var _show: CheckBox
var _build: CheckBox
var _timer: Timer
var _apply_timer: Timer
var _sync := false
var _fields := {}            ## ключ → элемент (для заполнения из зоны)

const RANGE_KEYS := {"age": ["Возраст от", "до", 0.0, 1.0], "vitality": ["Жизненность от", "до", 0.0, 1.0]}


func _ready() -> void:
	add_theme_constant_override("separation", 6)
	var hint := Label.new()
	hint.text = "Зона — узел в сцене (Forest → зона). 1) «+» — новая зона, задайте состав. 2) «Кисть зоны» — ЛКМ во вьюпорте красит, Ctrl — стирает, Ctrl+колесо — радиус. 3) «Выбрать зону» (клик по зоне во вьюпорте), «Выделить» или клик в дереве сцены — затем W двигает, E поворачивает, R растягивает зону; деревья едут с ней. Зона ниже в дереве сцены перекрывает верхние. Ctrl+Z — отмена. Дороги вырезают деревья."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", 11)
	add_child(hint)
	var r0 := HBoxContainer.new()
	_forest_l = Label.new()
	_forest_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r0.add_child(_forest_l)
	r0.add_child(_btn("Создать / найти", _ensure_forest, "TerraForest внутри рельефа сцены (если нет — создать)"))
	add_child(r0)
	# инструменты вьюпорта (те же — на панели над видом 3D)
	var rt := HBoxContainer.new()
	_paint = _tool_btn("Кисть зоны", "ЛКМ во вьюпорте — занять выбранной зоной, Ctrl+ЛКМ — стереть, Ctrl+колесо — радиус, Esc — выход", 4)
	rt.add_child(_paint)
	_pick = _tool_btn("Выбрать зону", "Клик по окрашенной зоне во вьюпорте — выделить её (дальше W / E / R)", 5)
	rt.add_child(_pick)
	rt.add_child(_btn("Выделить", _select_current, "Выделить узел выбранной зоны в сцене (гизмо: W — двигать, E — повернуть, R — растянуть)"))
	add_child(rt)
	var g0 := GridContainer.new()
	g0.columns = 2
	var rl := Label.new()
	rl.text = "Радиус кисти"
	g0.add_child(rl)
	var rr := HBoxContainer.new()
	rr.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	g0.add_child(rr)
	_radius = _hs(rr, 1.0, 200.0, 10.0, 0.5)
	_radius_l = Label.new()
	_radius_l.text = "10 м"
	_radius_l.custom_minimum_size = Vector2(52, 0)
	_radius_l.clip_text = true
	rr.add_child(_radius_l)
	_radius.value_changed.connect(func(v): _radius_l.text = "%.0f м" % v)
	add_child(g0)
	# зоны
	var r1 := HBoxContainer.new()
	_zone = OptionButton.new()
	_zone.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_zone.item_selected.connect(func(_i):
		_fill_zone()
		_highlight())
	r1.add_child(_zone)
	r1.add_child(_btn("+", _add_zone, "Новая зона (узел; сразу — кисть зоны)"))
	r1.add_child(_btn("⧉", _dup_zone, "Копия зоны (окраска и состав) рядом — сдвиньте гизмо"))
	r1.add_child(_btn("✕", _del_zone, "Удалить зону (Ctrl+Z — вернуть)"))
	add_child(r1)
	_info = Label.new()
	_info.add_theme_font_size_override("font_size", 11)
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_info)
	var r2 := HBoxContainer.new()
	_zname = LineEdit.new()
	_zname.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_zname.text_submitted.connect(func(t: String): _set_z("name", t); _fill_zones())
	r2.add_child(_zname)
	_zcolor = ColorPickerButton.new()
	_zcolor.custom_minimum_size = Vector2(40, 0)
	_zcolor.color_changed.connect(func(c: Color): _set_z("color", c))
	r2.add_child(_zcolor)
	add_child(r2)
	var ls := Label.new()
	ls.text = "Состав (вероятность появления; остаток до 1 — поляны)"
	add_child(ls)
	_species_box = VBoxContainer.new()
	add_child(_species_box)
	add_child(_btn("+ вид", _add_species))
	_params = GridContainer.new()
	_params.columns = 2
	add_child(_params)
	_num("min_dist", "Расстояние от, м", 0.5, 40.0, 0.1, "Ближе деревья не встают (касается деревьев с коллизией)")
	_num("max_dist", "… до, м", 0.5, 60.0, 0.1, "У каждого дерева свой радиус между «от» и «до»: больше «до» — реже и неравномернее")
	for k in RANGE_KEYS:
		_num(k + "_0", RANGE_KEYS[k][0], RANGE_KEYS[k][2], RANGE_KEYS[k][3], 0.01, "")
		_num(k + "_1", RANGE_KEYS[k][1], RANGE_KEYS[k][2], RANGE_KEYS[k][3], 0.01, "")
	_num("dead", "Доля мёртвых", 0.0, 1.0, 0.01, "Мёртвые — жизненность у нуля, вид смерти — по весам ниже")
	_num("death_0", "… сухие (вес)", 0.0, 1.0, 0.01, "")
	_num("death_1", "… сгоревшие (вес)", 0.0, 1.0, 0.01, "")
	_num("death_2", "… трухлявые (вес)", 0.0, 1.0, 0.01, "")
	_num("mutation", "Мутации ×", 0.0, 20.0, 0.1, "Множитель вероятности мутации вида (0 — нет, 1 — как у вида). Подстраивание к статике — всегда")
	_num("variants", "Вариантов на вид", 1, 16, 1, "Разных сеток на вид в зоне (больше — разнообразнее, дольше строится)")
	_num("seed", "Зерно зоны", 1, 99999, 1, "Другая раскладка и другие варианты")
	_num("road_margin", "Отступ от дорог, м", 0.0, 20.0, 0.1, "Деревья не ближе к краю полотна TerraRoad")
	_check("collision", "Коллизия деревьев", "Капсулы ствола, ветвей, корней (StaticBody3D)")
	_check("conform", "Корни по рельефу", "Своя сетка у дерева на неровной земле (дольше; нужно у оврагов)")
	_check("carpet", "Ковёр (трава, мелкие растения)", "Густо и только вокруг камеры: трава, осока, тростник, водоросли — на GPU (без него — клетками MultiMesh), дальше реже и проще. Шаг — «от», м")
	var r3 := HBoxContainer.new()
	_show = CheckBox.new()
	_show.text = "Показать зоны"
	_show.toggled.connect(func(_on: bool): _update_show())
	r3.add_child(_show)
	_build = CheckBox.new()
	_build.text = "Строить деревья"
	_build.button_pressed = true
	_build.toggled.connect(func(on: bool):
		var f := forest()
		if f != null:
			f.build_plants = on)
	r3.add_child(_build)
	r3.add_child(_btn("Перестроить", func():
		var f := forest()
		if f != null:
			f.rebuild_all()))
	add_child(r3)
	# время года и ветер — для всего леса (деревья, кусты, цветы, трава ковром)
	var r4 := HBoxContainer.new()
	var sl_l := Label.new()
	sl_l.text = "Время года"
	r4.add_child(sl_l)
	_season = HSlider.new()
	_season.min_value = 0.0
	_season.max_value = 1.0
	_season.step = 0.005
	_season.value = 0.55
	_season.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_season.tooltip_text = "Доля года: цветение, листва, плоды, трава — у всего леса"
	var sn := Label.new()
	sn.custom_minimum_size = Vector2(90, 0)
	sn.text = TerraPlantLab.season_name(0.55)
	_season.value_changed.connect(func(v: float):
		sn.text = TerraPlantLab.season_name(v)
		var f := forest()
		if f != null:
			f.season = v)
	r4.add_child(_season)
	r4.add_child(sn)
	var wl := Label.new()
	wl.text = "Ветер"
	r4.add_child(wl)
	_wind = HSlider.new()
	_wind.min_value = 0.0
	_wind.max_value = 1.0
	_wind.step = 0.01
	_wind.value = 0.25
	_wind.custom_minimum_size = Vector2(70, 0)
	_wind.value_changed.connect(func(v: float):
		var f := forest()
		if f != null:
			f.wind = v)
	r4.add_child(_wind)
	add_child(r4)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 11)
	add_child(_status)
	_timer = Timer.new()
	_timer.wait_time = 0.5
	_timer.timeout.connect(_refresh)
	add_child(_timer)
	_timer.start()
	_apply_timer = Timer.new()
	_apply_timer.one_shot = true
	_apply_timer.wait_time = 0.4
	_apply_timer.timeout.connect(_apply)
	add_child(_apply_timer)
	_refresh()


func _tool_btn(text: String, tip: String, tool_id: int) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.toggled.connect(func(on: bool):
		if _sync or dock == null or dock.plugin == null:
			return
		if on:
			if tool_id == 4:
				zone(true)
			dock.plugin.set_tool(tool_id)
		elif dock.plugin.tool == tool_id:
			dock.plugin.set_tool(0))
	return b


## Из плагина: сменился инструмент вьюпорта.
func on_tool_changed(t: int) -> void:
	_sync = true
	if _paint != null:
		_paint.button_pressed = t == 4
		_pick.button_pressed = t == 5
	_sync = false
	_update_show()


func _update_show() -> void:
	var f := forest()
	if f == null:
		return
	var t: int = dock.plugin.tool if dock != null and dock.plugin != null else 0
	var on := _show.button_pressed or t == 4 or t == 5
	if f.show_zones != on:
		f.show_zones = on


static func _is_arr(k: String) -> bool:
	return k.length() > 2 and k[k.length() - 2] == "_" and k.substr(0, k.length() - 2) in ["age", "vitality", "death"]


func _btn(t: String, cb: Callable, tip := "") -> Button:
	var b := Button.new()
	b.text = t
	b.tooltip_text = tip
	b.pressed.connect(cb)
	return b


func _hs(g: Control, lo: float, hi: float, v: float, st: float) -> HSlider:
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = st
	s.value = v
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.custom_minimum_size = Vector2(120, 0)
	g.add_child(s)
	return s


func _num(key: String, label: String, lo: float, hi: float, st: float, tip: String) -> void:
	var l := Label.new()
	l.text = label
	l.tooltip_text = tip
	_params.add_child(l)
	var sb := SpinBox.new()
	sb.min_value = lo
	sb.max_value = hi
	sb.step = st
	sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sb.tooltip_text = tip
	sb.value_changed.connect(func(v: float): _on_field(key, v))
	_params.add_child(sb)
	_fields[key] = sb


func _check(key: String, label: String, tip: String) -> void:
	var l := Label.new()
	l.text = label
	l.tooltip_text = tip
	_params.add_child(l)
	var cb := CheckBox.new()
	cb.tooltip_text = tip
	cb.toggled.connect(func(on: bool): _on_field(key, on))
	_params.add_child(cb)
	_fields[key] = cb


# ---------------- лес и зоны ----------------

func terrain() -> TerraTerrain:
	if dock != null and dock.plugin != null:
		return dock.plugin.terrain()
	return null


func forest() -> TerraForest:
	var t := terrain()
	if t == null:
		return null
	for c in t.get_children():
		if c is TerraForest:
			return c
	return null


func _ensure_forest() -> void:
	var t := terrain()
	if t == null:
		_status.text = "Нет TerraTerrain в сцене."
		return
	var f := forest()
	if f == null:
		f = TerraForest.new()
		f.name = "Forest"
		t.add_child(f, true)
		if Engine.is_editor_hint():
			f.owner = EditorInterface.get_edited_scene_root()
		var z0 := TerraPlantZone.new()
		z0.data = TerraForest.default_zone(0)
		z0.name = TerraForest._node_name(z0.zone_name())
		f.add_child(z0, true)
		if Engine.is_editor_hint():
			z0.owner = EditorInterface.get_edited_scene_root()
		_fill_zones()
		_refresh()
		return
	_fill_zones()
	_refresh()


func painting() -> bool:
	return dock != null and dock.plugin != null and dock.plugin.tool == 4 and zone() != null


func zone_index() -> int:
	return _zone.selected if _zone != null else -1


## Выбранная зона (узел); create — нет леса / зон — создать.
func zone(create := false) -> TerraPlantZone:
	var f := forest()
	if f == null and create:
		_ensure_forest()
		f = forest()
		_update_show()
	if f == null:
		return null
	var zs := f.zone_nodes()
	if zs.is_empty():
		if not create:
			return null
		_add_zone()
		zs = f.zone_nodes()
		if zs.is_empty():
			return null
	var i := zone_index()
	if i < 0 or i >= zs.size():
		i = zs.size() - 1
	return zs[i]


## Выделили зону в сцене — выбрать её в списке.
func select_zone_node(z: TerraPlantZone) -> void:
	var f := forest()
	if f == null or z == null:
		return
	if _zone.item_count != f.zone_nodes().size():
		_fill_zones()
	var i := f.zone_nodes().find(z)
	if i >= 0 and i != _zone.selected:
		_zone.select(i)
		_fill_zone()
	_show_info()


func _highlight() -> void:
	var f := forest()
	var z := zone()
	if f == null:
		return
	for n in f.zone_nodes():
		n.highlight = n == z


func _select_current() -> void:
	var z := zone()
	if z == null or not Engine.is_editor_hint():
		return
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(z)
	if dock != null and dock.plugin != null:
		dock.plugin.set_tool(0)


func radius() -> float:
	return _radius.value


func set_radius(r: float) -> void:
	_radius.value = clampf(r, _radius.min_value, _radius.max_value)


func _zd() -> Dictionary:
	var z := zone()
	return z.data if z != null else {}


func _fill_zones() -> void:
	var f := forest()
	var keep := maxi(0, _zone.selected)
	_zone.clear()
	if f == null:
		return
	var zs := f.zone_nodes()
	for i in zs.size():
		_zone.add_item("%d. %s" % [i + 1, zs[i].zone_name()])
	if _zone.item_count > 0:
		_zone.select(mini(keep, _zone.item_count - 1))
	_fill_zone()


func _fill_zone() -> void:
	var z := _zd()
	if z.is_empty():
		return
	_sync = true
	_zname.text = str(z.get("name", ""))
	_zcolor.color = z.get("color", Color.GREEN)
	for k in _fields:
		var v
		if _is_arr(k):
			var base: String = k.substr(0, k.length() - 2)
			var arr: Array = z.get(base, [0.0, 1.0, 0.0])
			var i := int(k.substr(k.length() - 1))
			v = arr[i] if i < arr.size() else 0.0
		else:
			v = z.get(k, 0)
		if _fields[k] is SpinBox:
			(_fields[k] as SpinBox).value = float(v)
		else:
			(_fields[k] as CheckBox).button_pressed = bool(v)
	_fill_species()
	_sync = false
	_show_info()


func _show_info() -> void:
	var z := zone()
	if z == null:
		_info.text = "Зон нет — «+» или сразу «Кисть зоны»."
		return
	var p := z.position
	_info.text = "Узел «%s»: %.0f м², центр (%.0f, %.0f), поворот %.0f°, растяжение %.2f × %.2f" % [z.name, z.area_m2(),
		p.x, p.z, rad_to_deg(z.rotation.y), z.scale2().x, z.scale2().y]


func _fill_species() -> void:
	for c in _species_box.get_children():
		c.queue_free()
	var z := _zd()
	var list: Array = z.get("species", [])
	for i in list.size():
		var e: Dictionary = list[i]
		var row := HBoxContainer.new()
		var ob := OptionButton.new()
		ob.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		TerraPlantLab.fill_species_option(ob, str(e.get("id", "")))
		ob.item_selected.connect(func(j: int):
			e["id"] = ob.get_item_metadata(j)
			_changed())
		row.add_child(ob)
		var sl := HSlider.new()
		sl.min_value = 0.0
		sl.max_value = 1.0
		sl.step = 0.01
		sl.value = float(e.get("p", 0.5))
		sl.custom_minimum_size = Vector2(90, 0)
		var pl := Label.new()
		pl.text = "%d %%" % roundi(sl.value * 100.0)
		pl.custom_minimum_size = Vector2(40, 0)
		sl.value_changed.connect(func(v: float):
			e["p"] = v
			pl.text = "%d %%" % roundi(v * 100.0)
			_changed())
		row.add_child(sl)
		row.add_child(pl)
		row.add_child(_btn("✕", func():
			list.remove_at(i)
			_fill_species()
			_changed()))
		_species_box.add_child(row)
	var tot := 0.0
	for e in list:
		tot += float(e.get("p", 0.0))
	if tot > 1.001:
		var w := Label.new()
		w.text = "Сумма %.0f %% > 100 %%: последние виды появятся реже заданного" % (tot * 100.0)
		w.add_theme_color_override("font_color", Color(1.0, 0.7, 0.3))
		w.add_theme_font_size_override("font_size", 11)
		_species_box.add_child(w)


func _add_zone() -> void:
	_ensure_forest()
	var f := forest()
	if f == null:
		return
	var z := TerraPlantZone.new()
	var n := f.zone_nodes().size()
	z.data = TerraForest.default_zone(n)
	_add_zone_node(f, z, "Terra: новая зона растений")
	_fill_zones()
	_zone.select(_zone.item_count - 1)
	_fill_zone()


func _add_zone_node(f: TerraForest, z: TerraPlantZone, title: String) -> void:
	z.name = TerraForest._node_name(z.zone_name())
	if Engine.is_editor_hint() and dock != null and dock.plugin != null:
		var root := EditorInterface.get_edited_scene_root()
		var ur = dock.plugin.get_undo_redo()
		ur.create_action(title)
		ur.add_do_method(f, &"add_child", z, true)
		ur.add_do_method(z, &"set_owner", root)
		ur.add_do_reference(z)
		ur.add_undo_method(f, &"remove_child", z)
		ur.commit_action()
	else:
		f.add_child(z, true)


func _dup_zone() -> void:
	var f := forest()
	var z := zone()
	if f == null or z == null:
		return
	var c := TerraPlantZone.new()
	var d := z.data.duplicate(true)
	d["name"] = str(d.get("name", "Зона")) + " (копия)"
	d["seed"] = int(d.get("seed", 1)) + 1000
	c.data = d
	c.raster = z.raster.duplicate(true)
	c.transform = z.transform.translated(Vector3(z.bounds_forest().size.x * 0.6 + 8.0, 0.0, 0.0))
	_add_zone_node(f, c, "Terra: копия зоны растений")
	_fill_zones()
	_zone.select(_zone.item_count - 1)
	_fill_zone()
	_select_current()


func _del_zone() -> void:
	var f := forest()
	var z := zone()
	if f == null or z == null:
		return
	if Engine.is_editor_hint() and dock != null and dock.plugin != null:
		var ur = dock.plugin.get_undo_redo()
		var idx := z.get_index()
		ur.create_action("Terra: удалить зону растений")
		ur.add_do_method(f, &"remove_child", z)
		ur.add_undo_method(f, &"add_child", z, true)
		ur.add_undo_method(f, &"move_child", z, idx)
		ur.add_undo_method(z, &"set_owner", z.owner)
		ur.add_undo_reference(z)
		ur.commit_action()
	else:
		f.remove_child(z)
		z.queue_free()
	_fill_zones()


func _add_species() -> void:
	var z := _zd()
	if z.is_empty():
		return
	if not z.has("species"):
		z["species"] = []
	(z["species"] as Array).append({"id": "birch", "p": 0.2})
	_fill_species()
	_changed()


func _set_z(key: String, v: Variant) -> void:
	var z := _zd()
	if z.is_empty():
		return
	z[key] = v
	var zn := zone()
	if key == "color":
		if zn != null:
			zn.update_overlay()
		return
	if key == "name" and zn != null:
		zn.name = TerraForest._node_name(str(v))
	_changed()


func _on_field(key: String, v: Variant) -> void:
	if _sync:
		return
	var z := _zd()
	if z.is_empty():
		return
	if _is_arr(key):
		var base := key.substr(0, key.length() - 2)
		var arr: Array = (z.get(base, [0.0, 1.0, 0.0]) as Array).duplicate()
		var i := int(key.substr(key.length() - 1))
		while arr.size() <= i:
			arr.append(0.0)
		arr[i] = float(v)
		z[base] = arr
	elif key in ["variants", "seed"]:
		z[key] = int(v)
	else:
		z[key] = v
	_changed()


func _changed() -> void:
	_apply_timer.start()


func _apply() -> void:
	var z := zone()
	if z != null:
		z.data = z.data   # раскладка заново (сетки вариантов — из кэша, если не поменялись)


func _refresh() -> void:
	if not is_visible_in_tree() and _forest_l.text != "":
		return
	var f := forest()
	if f == null:
		_forest_l.text = "Леса нет (TerraForest)"
		return
	_forest_l.text = "Лес: %s → %s (дерево сцены слева; зоны — внутри)" % [f.get_parent().name, f.name]
	# ползунки — по лесу (другой лес выделили / значение изменили в инспекторе)
	if not is_equal_approx(_season.value, f.season):
		_season.set_value_no_signal(f.season)
	if not is_equal_approx(_wind.value, f.wind):
		_wind.set_value_no_signal(f.wind)
	var zs := f.zone_nodes()
	var names_ok := _zone.item_count == zs.size()
	if names_ok:
		for i in zs.size():
			if _zone.get_item_text(i) != "%d. %s" % [i + 1, zs[i].zone_name()]:
				names_ok = false
				break
	if not names_ok:
		_fill_zones()
	_show_info()
	_update_show()
	var s := f.stats
	_status.text = "Зон %d, деревьев %d, вариантов готово %d / %d, ждут сетку %d%s" % [zs.size(),
		int(s.get("trees", 0)), int(s.get("variants_ready", 0)), int(s.get("variants_total", 0)), int(s.get("pending", 0)),
		", раскладка…" if not f.is_idle() else ""]
