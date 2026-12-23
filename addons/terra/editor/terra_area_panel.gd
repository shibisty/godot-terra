@tool
extends VBoxContainer
## Вкладка «Области» панели Terra (T4): контур пером (TerraArea — дочерний узел рельефа), правило области
## (выделение / зона / влажность / каменистость — действуют с материалами, T5), операции с рельефом под областью
## (поднять, опустить, выровнять, сгладить, шум, эрозия), захватить кусок и перенести / вставить копию с новым
## положением, поворотом, масштабом (гизмо W / E / R), разрезать пополам или на ячейки Вороного.
## Перенесено из старой terra_dock.gd (_build_areas_ui, _fill_areas, _area_set, _area_op, _area_split).

var plugin: EditorPlugin
var dock: Control

var _a_pen: CheckButton
var _a_list: ItemList
var _a_box: VBoxContainer
var _a_kind: OptionButton
var _a_zone: OptionButton
var _a_level: SpinBox
var _a_amount: SpinBox
var _a_radius: SpinBox
var _a_mode: OptionButton
var _a_gain: SpinBox
var _a_parts: SpinBox
var _a_angle: SpinBox
var _a_status: Label
var _syncing := false


func _spin(g: Control, label: String, lo: float, hi: float, v: float, step: float) -> SpinBox:
	var l := Label.new()
	l.text = label
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = 120
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	g.add_child(l)
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = v
	s.custom_minimum_size.x = 90
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	g.add_child(s)
	return s


func _button(t: String, cb: Callable, tip := "") -> Button:
	var b := Button.new()
	b.text = t
	b.tooltip_text = tip
	b.pressed.connect(cb)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return b


func _init() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var hint := Label.new()
	hint.text = "Контур пером: клик — точка, тянуть — кривая, клик в первую точку / Enter — замкнуть, Backspace — убрать точку, Esc — закончить. Ручки точек и кривых тянутся во вьюпорте (Alt — излом); вся область — W / E / R (перенос, поворот, масштаб; масштаб Y — высоты куска). Правила по области — в инспекторе узла или здесь."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size.x = 100
	hint.modulate = Color(1, 1, 1, 0.6)
	add_child(hint)
	var row := HBoxContainer.new()
	row.add_child(_button("Новая область (перо)", func():
		if plugin and plugin.terrain() != null:
			plugin.new_area()
			_fill_areas()
		else:
			_a_status.text = "Выделите TerraTerrain."))
	_a_pen = CheckButton.new()
	_a_pen.text = "Перо"
	_a_pen.toggled.connect(func(on: bool):
		if plugin and not _syncing:
			plugin.set_pen(on))
	row.add_child(_a_pen)
	add_child(row)
	_a_list = ItemList.new()
	_a_list.auto_height = true
	_a_list.custom_minimum_size = Vector2(0, 40)
	_a_list.item_selected.connect(func(i: int):
		var n = _a_list.get_item_metadata(i)
		if n is Node and is_instance_valid(n):
			EditorInterface.get_selection().clear()
			EditorInterface.get_selection().add_node(n))
	add_child(_a_list)
	_a_box = VBoxContainer.new()
	add_child(_a_box)
	var g := GridContainer.new()
	g.columns = 2
	var l := Label.new()
	l.text = "Правило"
	g.add_child(l)
	_a_kind = OptionButton.new()
	_a_kind.fit_to_longest_item = false
	_a_kind.clip_text = true
	for k in TerraArea.KIND_NAMES:
		_a_kind.add_item(k)
	_a_kind.item_selected.connect(func(i: int): _area_set(&"kind", i))
	g.add_child(_a_kind)
	var l2 := Label.new()
	l2.text = "Зона"
	g.add_child(l2)
	_a_zone = OptionButton.new()
	_a_zone.fit_to_longest_item = false
	_a_zone.clip_text = true
	_a_zone.item_selected.connect(func(i: int): _area_set(&"zone_id", str(_a_zone.get_item_metadata(i))))
	g.add_child(_a_zone)
	_a_level = _spin(g, "Уровень правки", 0, 12, 0, 1)
	_a_amount = _spin(g, "Высота / амплитуда, м", -1e4, 1e4, 2.0, 0.1)
	_a_radius = _spin(g, "Радиус / масштаб, м", 0.5, 1e4, 8.0, 0.5)
	var l3 := Label.new()
	l3.text = "Вставка"
	g.add_child(l3)
	_a_mode = OptionButton.new()
	_a_mode.fit_to_longest_item = false
	_a_mode.clip_text = true
	for m in TerraAreaOps.MODE_NAMES:
		_a_mode.add_item(m)
	g.add_child(_a_mode)
	_a_gain = _spin(g, "Сила (доля)", 0.0, 1.0, 1.0, 0.05)
	_a_parts = _spin(g, "Частей (Вороной)", 2, 64, 4, 1)
	_a_angle = _spin(g, "Угол разреза, °", -180, 180, 0, 1)
	_a_box.add_child(g)
	var r1 := HBoxContainer.new()
	r1.add_child(_button("Поднять", func(): _area_op("raise", 1.0)))
	r1.add_child(_button("Опустить", func(): _area_op("raise", -1.0)))
	r1.add_child(_button("Выровнять", func(): _area_op("flatten"), "К средней высоте под маской (доля — «Сила»)"))
	_a_box.add_child(r1)
	var r2 := HBoxContainer.new()
	r2.add_child(_button("Сгладить", func(): _area_op("smooth"), "Радиус — «Радиус / масштаб»"))
	r2.add_child(_button("Шум", func(): _area_op("noise"), "Амплитуда — «Высота», масштаб — «Радиус / масштаб»"))
	r2.add_child(_button("Русла", func(): _area_op("erode"), "Русла по стоку внутри области (глубина — «Сила»×2); вода и наносы, дюны, ледники и др. — ниже, «Эрозия области»"))
	_a_box.add_child(r2)
	var r3 := HBoxContainer.new()
	r3.add_child(_button("Захватить", func(): _area_op("capture"), "Запомнить рельеф под областью и её положение"))
	r3.add_child(_button("Перенести сюда", func(): _area_op("move"), "Вырезать на месте захвата и вставить по нынешнему положению, повороту, масштабу"))
	r3.add_child(_button("Вставить копию", func(): _area_op("paste")))
	_a_box.add_child(r3)
	var r4 := HBoxContainer.new()
	r4.add_child(_button("Разрезать пополам", func(): _area_split(2), "Прямой через центр под углом «Угол разреза»"))
	r4.add_child(_button("На N частей", func(): _area_split(int(_a_parts.value)), "Ячейки Вороного"))
	_a_box.add_child(r4)
	_a_status = Label.new()
	_a_status.custom_minimum_size.x = 100
	_a_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_a_status)


## Список областей выделенного рельефа и свойства выделенной.
func _fill_areas() -> void:
	if _a_list == null:
		return
	_a_list.clear()
	var t = plugin.terrain() if plugin else null
	var sel = plugin.area() if plugin else null
	if t != null:
		for a in t.areas():
			var r: Rect2 = a.world_rect()
			var i := _a_list.add_item("%s — %s, %d точек%s%s" % [a.name, TerraArea.KIND_NAMES[a.kind], a.point_count(),
				"" if a.closed else " (не замкнут)", ", %.0f×%.0f м" % [r.size.x, r.size.y] if r.size != Vector2.ZERO else ""])
			_a_list.set_item_metadata(i, a)
			if a == sel:
				_a_list.select(i)
	_a_box.visible = sel != null
	_syncing = true
	_a_pen.button_pressed = plugin != null and plugin.pen
	_a_pen.disabled = sel == null
	_a_zone.clear()
	if sel != null:
		_a_kind.select(sel.kind)
		_a_level.value = sel.edit_level
		var zs = t.get(&"zone_set") if t != null else null      ## TerraZoneSet — с материалами (T5)
		if zs != null:
			for z in zs.zones:
				if z == null:
					continue
				var key: String = z.id if z.id != "" else z.name
				_a_zone.add_item(z.name)
				_a_zone.set_item_metadata(_a_zone.item_count - 1, key)
				if key == sel.zone_id:
					_a_zone.select(_a_zone.item_count - 1)
		_a_zone.disabled = sel.kind != TerraArea.Kind.ZONE
		if sel.clip.is_empty():
			_a_status.text = ""
	_syncing = false


func on_pen_changed() -> void:
	_fill_areas()
	if plugin and plugin.pen:
		_a_status.text = "Перо: кликайте по рельефу. Клик в первую точку или Enter — замкнуть."


func _area_set(prop: StringName, v) -> void:
	if _syncing or plugin == null or plugin.area() == null:
		return
	var a: TerraArea = plugin.area()
	var ur = plugin.get_undo_redo()
	ur.create_action("Terra: область — %s" % prop, UndoRedo.MERGE_ENDS, a)
	ur.add_do_property(a, prop, v)
	ur.add_undo_property(a, prop, a.get(prop))
	ur.commit_action()
	if prop == &"kind" and v == TerraArea.Kind.ZONE and a.zone_id == "" and _a_zone.item_count > 0:
		_area_set(&"zone_id", str(_a_zone.get_item_metadata(0)))
	_fill_areas()


func _area_op(op: String, sign := 1.0) -> void:
	var a: TerraArea = plugin.area() if plugin else null
	if a == null:
		_a_status.text = "Выделите область (TerraArea) или создайте новую."
		return
	var t := a.terrain()
	if t == null or t.world == null:
		_a_status.text = "Область должна быть внутри TerraTerrain."
		return
	if not TerraAreaOps.available():
		_a_status.text = "Нужна библиотека terracore 0.6+."
		return
	if not a.is_valid_shape() and op != "move" and op != "paste":
		_a_status.text = "Контур не замкнут (нужно ≥ 3 точек)."
		return
	var w := t.world
	var lv := int(_a_level.value)
	a.edit_level = lv
	var poly := a.world_polygon(w.spacing_at(lv) * 0.5)
	var t0 := Time.get_ticks_msec()
	var snap := {}
	var title := ""
	# как правку области принимают клетки с объёмом (тоннели, ямы с отвесной стенкой) — plugin.commit_snapshot:
	# поднять и шум прибавляют (разница высот — как есть); выровнять, сгладить, вставка тянут к цели (сжимают и
	# рельеф объёма между отсчётами); эрозия считает сток по карте высот — над полостями не принимается
	var vmode := TerraVolumeEdit.TileMode.FOLLOW
	var vcontract := false
	match op:
		"raise":
			snap = TerraAreaOps.raise(w, lv, poly, a.feather, _a_amount.value * sign)
			title = "поднять" if sign > 0.0 else "опустить"
		"flatten":
			snap = TerraAreaOps.flatten(w, lv, poly, a.feather, NAN, _a_gain.value)
			title = "выровнять"
			vcontract = true
		"smooth":
			snap = TerraAreaOps.smooth(w, lv, poly, a.feather, _a_radius.value, _a_gain.value)
			title = "сгладить"
			vcontract = true
		"noise":
			snap = TerraAreaOps.noise(w, lv, poly, a.feather, _a_amount.value, _a_radius.value * 4.0, randi())
			title = "шум"
		"erode":
			snap = TerraAreaOps.erode(w, lv, poly, a.feather, 2.0 * _a_gain.value, 24)
			title = "эрозия"
			vmode = TerraVolumeEdit.TileMode.MASKED
		"capture":
			var clip := TerraAreaOps.capture(w, lv, poly, a.feather, a.world_transform())
			if clip.has("error"):
				_a_status.text = clip["error"]
				return
			a.clip = clip
			_a_status.text = "Захвачено %d×%d отсчётов (шаг %.0f м). Сдвиньте / поверните / масштабируйте область (W / E / R) и нажмите «Перенести сюда» или «Вставить копию»." % [
				clip["w"], clip["h"], clip["sp"]]
			return
		"move", "paste":
			if a.clip.is_empty():
				_a_status.text = "Сначала «Захватить»."
				return
			if op == "move":
				snap = TerraAreaOps.move(w, a.clip, a.world_transform(), _a_gain.value)
				title = "перенести"
			else:
				snap = TerraAreaOps.paste(w, a.clip, a.world_transform(), _a_mode.selected, _a_gain.value)
				title = "вставить копию"
			vcontract = true
	if snap.has("error"):
		_a_status.text = snap["error"]
		return
	plugin.commit_snapshot("Terra: область — " + title, t, snap, vmode, vcontract)
	if op == "move":
		# кусок теперь здесь — захватить заново (следующий перенос — отсюда)
		a.clip = TerraAreaOps.capture(w, lv, a.world_polygon(w.spacing_at(lv) * 0.5), a.feather, a.world_transform())
	_a_status.text = "%s: тайлов %d, %d мс. Ctrl+Z — отмена." % [title.capitalize(), (snap["after"] as Dictionary).size(),
		Time.get_ticks_msec() - t0]


## Разрезать выделенную область: 2 — прямой через центр под углом, больше — ячейки Вороного. Части — новые узлы
## с тем же преобразованием и правилом, исходный удаляется (одно действие отмены).
func _area_split(n: int) -> void:
	var a: TerraArea = plugin.area() if plugin else null
	if a == null or not a.is_valid_shape():
		_a_status.text = "Выделите замкнутую область."
		return
	var poly := a.outline(0.25)
	var parts: Array
	if n == 2:
		var c := TerraAreaOps.poly_rect(poly).get_center()
		var d := Vector2.from_angle(deg_to_rad(_a_angle.value))
		parts = TerraAreaOps.split_line(poly, c - d, c + d)
	else:
		parts = TerraAreaOps.split_voronoi(poly, n, randi())
	if parts.size() < 2:
		_a_status.text = "Не разрезалось."
		return
	var parent := a.get_parent()
	var root := EditorInterface.get_edited_scene_root()
	var ur = plugin.get_undo_redo()
	ur.create_action("Terra: разрезать область")
	var made := []
	for i in parts.size():
		var p := TerraArea.new()
		p.name = "%s_%d" % [a.name, i + 1]
		p.transform = a.transform
		for prop in [&"kind", &"zone_id", &"strength", &"feather", &"value", &"exclusive", &"edit_level"]:
			p.set(prop, a.get(prop))
		p.anchors = parts[i]
		p.closed = true
		ur.add_do_method(parent, &"add_child", p, true)
		ur.add_do_method(p, &"set_owner", root)
		ur.add_do_reference(p)
		ur.add_undo_method(parent, &"remove_child", p)
		made.append(p)
	ur.add_do_method(parent, &"remove_child", a)
	ur.add_undo_method(parent, &"add_child", a, true)
	ur.add_undo_method(a, &"set_owner", root)
	ur.add_undo_reference(a)
	ur.commit_action()
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(made[0])
	_a_status.text = "Разрезано на %d частей." % parts.size()
	_fill_areas()
