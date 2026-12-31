@tool
extends VBoxContainer
## Панель «Terra» (T2): мир выделенного TerraTerrain (путь, изменён ли, сохранить), инструмент (курсор / рельеф),
## кисть рельефа (операция, радиус, сила, жёсткость, спад, цель, шум, террасы, штамп), вид (уровни LOD, поле
## признака), под курсором (мировые координаты, высота), сводка мазка. Новая лёгкая панель вместо старой
## terra_dock.gd (3333 строки, вкладки зон, растений, материалов, областей — вернутся своими этапами).

const WorldPanel := preload("res://addons/terra/editor/terra_world_panel.gd")
const ErosionPanel := preload("res://addons/terra/editor/terra_erosion_panel.gd")
const AreaPanel := preload("res://addons/terra/editor/terra_area_panel.gd")

var plugin: EditorPlugin:
	set(v):
		plugin = v
		if world_ui:
			world_ui.plugin = v
		if erosion_ui:
			erosion_ui.plugin = v
		if area_ui:
			area_ui.plugin = v
var tabs: TabContainer
var world_ui: Control
var erosion_ui: Control
var area_ui: Control

## Операции кисти на панели (TerraBrush.Op): рельеф, эрозия кистью (русла, осыпь, хребты, река по стоку и по пути
## мыши); краска, подсказки правил и снег — T5.
## 100 — «вода и наносы» на видеокарте (V1; не операция TerraBrush — ведёт плагин, TerraGpuErosion).
## 101 — кисть «Объём: копать» (V3; ведёт плагин, TerraVolumeEdit): «столб» — яма / насыпь (Ctrl). Тоннели, ниши,
## нависания — фигурой объёма (кнопка «Фигура объёма», TerraVolumeCutter; кисть 102 «тоннель по пути мыши» убрана
## 21.12 — артефакты и направление от камеры).
const OPS := [0, 1, 2, 3, 4, 5, 6, 11, 16, 100, 12, 13, 14, 15, 18, 101, 103]
const GPU_WATER := 100
const VOL_SPHERE := 101
const VOL_TUNNEL := 102
const VOL_FIGURE := 103
const EXTRA_NAMES := {100: "Эрозия: вода и наносы (видеокарта)", 101: "Объём: копать (Ctrl — насыпать)",
	102: "Объём: тоннель по пути мыши", 103: "Объём: фигура — тоннель, ниша (клик — поставить)"}
const STAMPS := ["crater", "cone", "ridge", "mesa", "dome", "range"]
const STAMP_NAMES := ["Кратер", "Конус", "Гребень", "Столовая гора", "Купол", "Гряда"]

var _world_lbl: Label
var _save_btn: Button
var _tool: OptionButton
var _op: OptionButton
var _radius: SpinBox
var _fig_shape: OptionButton
var _fig_len: SpinBox
var _fig_r2: SpinBox
var _fig_add: CheckBox
var _fig_carve: CheckBox
var _fig_follow: CheckBox
var _strength: SpinBox
var _hardness: SpinBox
var _falloff: OptionButton
var _power: SpinBox
var _target: SpinBox
var _auto_target: CheckBox
var _noise_freq: SpinBox
var _noise_seed: SpinBox
var _terrace: SpinBox
var _stamp: OptionButton
var _stamp_h: SpinBox
var _stamp_rot: SpinBox
var _stamp_mode: OptionButton
var _erode_depth: SpinBox
var _rows := {}                      ## имя строки → Control (видимость по операции)
var _lod: CheckBox
var _field: OptionButton
var _field_lvl: SpinBox
var _under: Label
var _stats: Label
var _sync := false


func _init() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs = TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(tabs)
	var sc := _page("Кисть")
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(v)

	_head(v, "Мир")
	_world_lbl = Label.new()
	_world_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_world_lbl)
	_save_btn = Button.new()
	_save_btn.text = "Сохранить мир"
	_save_btn.tooltip_text = "Записать изменённые тайлы на диск (то же делает Ctrl+S со сценой)"
	_save_btn.pressed.connect(_on_save)
	v.add_child(_save_btn)

	_head(v, "Инструмент")
	_tool = OptionButton.new()
	_tool.fit_to_longest_item = false
	_tool.clip_text = true
	_tool.add_item("Курсор — только высота под мышью", 0)
	_tool.add_item("Рельеф — кисть", 1)
	_tool.select(1)
	_tool.item_selected.connect(func(i): plugin.brush_enabled = i == 1)
	v.add_child(_tool)

	_head(v, "Кисть рельефа")
	_op = OptionButton.new()
	_op.fit_to_longest_item = false
	_op.clip_text = true
	for o in OPS:
		_op.add_item(EXTRA_NAMES[o] if EXTRA_NAMES.has(o) else TerraBrush.OP_NAMES[o], o)
	_op.item_selected.connect(func(_i): _apply())
	v.add_child(_op)
	# V3: фигура объёма — форма и размеры здесь же (новая фигура и выделенная), радиус — «Радиус, м»
	_fig_shape = _option(v, "Фигура", TerraVolumeCutter.SHAPE_NAMES, "fig_shape")
	_fig_shape.select(1)
	_fig_shape.item_selected.connect(func(_i): _apply_figure())
	_fig_len = _spin(v, "Длина фигуры, м", 0.25, 500.0, 0.25, "fig_len", true)
	_fig_len.value = 4.0
	_fig_len.value_changed.connect(func(_x): _apply_figure())
	_fig_r2 = _spin(v, "Радиус конуса спереди, м", 0.0, 200.0, 0.05, "fig_r2")
	_fig_r2.value = 0.5
	_fig_r2.value_changed.connect(func(_x): _apply_figure())
	_fig_add = CheckBox.new()
	_fig_add.text = "Насыпать (иначе — копать)"
	_fig_add.toggled.connect(func(_b): _apply_figure())
	v.add_child(_fig_add)
	_rows["fig_add"] = _fig_add
	_fig_carve = CheckBox.new()
	_fig_carve.text = "Резать при движении (выкл. — переставить)"
	_fig_carve.button_pressed = true
	_fig_carve.toggled.connect(func(_b): _apply_figure())
	v.add_child(_fig_carve)
	_rows["fig_carve"] = _fig_carve
	_fig_follow = CheckBox.new()
	_fig_follow.text = "Ось — по движению (круглый тоннель)"
	_fig_follow.tooltip_text = "Фигура сама разворачивается осью туда, куда её ведут: сечение прохода — её круг.\nВыкл. — едет как стоит (цилиндр вбок — «плита» с ровным дном, конус вбок — клин)."
	_fig_follow.button_pressed = true
	_fig_follow.toggled.connect(func(_b): _apply_figure())
	v.add_child(_fig_follow)
	_rows["fig_follow"] = _fig_follow
	_build_layers_ui(v)
	_radius = _spin(v, "Радиус, м", 0.5, 20000.0, 0.5, "radius", true)
	_strength = _spin(v, "Сила", 0.001, 10000.0, 0.001, "strength", true)
	_strength.tooltip_text = "Поднять и шум — м/с; сгладить, выровнять, задать, террасы — доля за отпечаток (0..1); эрозия кистью — проходов; вода и наносы (видеокарта) — дождь × (1 — 0.012 м за шаг)"
	_hardness = _spin(v, "Жёсткость", 0.0, 1.0, 0.01, "hardness")
	_falloff = _option(v, "Спад", TerraBrush.FALLOFF_NAMES, "falloff")
	_power = _spin(v, "Степень спада", 0.1, 8.0, 0.1, "power")
	_target = _spin(v, "Цель, м", -12000.0, 12000.0, 0.01, "target")
	_auto_target = CheckBox.new()
	_auto_target.text = "Цель — высота в начале мазка (Alt + клик — взять)"
	_auto_target.toggled.connect(func(_b): _apply())
	v.add_child(_auto_target)
	_rows["auto_target"] = _auto_target
	_noise_freq = _spin(v, "Частота шума, 1/м", 0.0001, 10.0, 0.0001, "noise_freq", true)
	_noise_seed = _spin(v, "Зерно шума", 0, 1000000, 1, "noise_seed")
	_terrace = _spin(v, "Шаг террас, м", 0.1, 1000.0, 0.1, "terrace")
	_stamp = _option(v, "Штамп", STAMP_NAMES, "stamp")
	_stamp_h = _spin(v, "Высота штампа, м", -5000.0, 5000.0, 0.1, "stamp_h")
	_stamp_rot = _spin(v, "Поворот штампа, °", -360.0, 360.0, 1.0, "stamp_rot")
	_stamp_mode = _option(v, "Режим штампа", ["прибавить", "не ниже цели + штамп"], "stamp_mode")
	_erode_depth = _spin(v, "Глубина ×", 0.1, 10.0, 0.1, "erode_depth")
	_erode_depth.tooltip_text = "Эрозия кистью и река: глубина врезания (река — 2 м × глубина)"
	var keys := Label.new()
	keys.text = "ЛКМ — мазок, Ctrl — наоборот, Shift — сгладить, Alt + клик — взять высоту, Ctrl + колесо — радиус, Shift + колесо — сила. Ctrl+Z — отмена мазка."
	keys.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	keys.modulate = Color(1, 1, 1, 0.6)
	v.add_child(keys)

	_head(v, "Вид")
	_lod = CheckBox.new()
	_lod.text = "Уровни LOD цветом"
	_lod.toggled.connect(func(b): if _t(): _t().show_lod = b)
	v.add_child(_lod)
	var names := ["Нет"]
	for n in TerraFields.NAMES:
		names.append(n)
	_field = _option(v, "Поле признака", names, "field")
	_field_lvl = _spin(v, "Уровень поля", 0, 12, 1, "field_lvl")

	_head(v, "Под курсором")
	_under = Label.new()
	_under.text = "—"
	_under.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_under.custom_minimum_size.x = 100
	v.add_child(_under)
	_stats = Label.new()
	_stats.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_stats.modulate = Color(1, 1, 1, 0.7)
	v.add_child(_stats)

	world_ui = WorldPanel.new()
	world_ui.dock = self
	_page("Мир").add_child(world_ui)
	# V1 (20.12, пользователь: «эрозия кистью и по областям, а не по камере»): модели эрозии — во вкладке
	# «Области» под операциями области; отдельной вкладки «Эрозия» нет
	var av := VBoxContainer.new()
	av.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_page("Области").add_child(av)
	area_ui = AreaPanel.new()
	area_ui.dock = self
	av.add_child(area_ui)
	av.add_child(HSeparator.new())
	var el := Label.new()
	el.text = "Эрозия области"
	el.modulate = Color(0.75, 0.85, 1.0)
	av.add_child(el)
	erosion_ui = ErosionPanel.new()
	erosion_ui.dock = self
	av.add_child(erosion_ui)


## Показать вкладку по имени («Кисть», «Мир», «Области»).
func show_tab(title: String) -> void:
	for i in tabs.get_tab_count():
		if tabs.get_tab_title(i) == title:
			tabs.current_tab = i


func on_pen_changed() -> void:
	if area_ui:
		area_ui.on_pen_changed()


func _page(title: String) -> ScrollContainer:
	var sc := ScrollContainer.new()
	sc.name = title
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tabs.add_child(sc)
	return sc


func _ready() -> void:
	sync_from_brush()


func _head(v: Control, text: String) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override(&"font_size", 15)
	l.modulate = Color(0.75, 0.85, 1.0)
	v.add_child(HSeparator.new())
	v.add_child(l)


func _spin(v: Control, label: String, lo: float, hi: float, step: float, key: String, exp := false) -> SpinBox:
	var h := HBoxContainer.new()
	var l := Label.new()
	l.text = label
	l.custom_minimum_size.x = 130
	h.add_child(l)
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.exp_edit = exp
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.value_changed.connect(func(_x): _apply())
	h.add_child(s)
	v.add_child(h)
	_rows[key] = h
	return s


func _option(v: Control, label: String, items: Array, key: String) -> OptionButton:
	var h := HBoxContainer.new()
	var l := Label.new()
	l.text = label
	l.custom_minimum_size.x = 130
	h.add_child(l)
	var o := OptionButton.new()
	o.fit_to_longest_item = false
	o.clip_text = true
	for it in items:
		o.add_item(str(it))
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	o.item_selected.connect(func(_i): _apply())
	h.add_child(o)
	v.add_child(h)
	_rows[key] = h
	return o


# ---- T5 (M1): слои материалов — список, добавить / убрать, размер плитки; выбранный слой — чем красит кисть ----
var _layer_list: ItemList
var _layer_tile: SpinBox
var _layer_info: Label
var _layer_sig := ""
var _layer_dialog: EditorFileDialog


func _build_layers_ui(v: Control) -> void:
	var box := VBoxContainer.new()
	var l := Label.new()
	l.text = "Слой материала (чем красить)"
	box.add_child(l)
	_layer_list = ItemList.new()
	_layer_list.custom_minimum_size.y = 120
	_layer_list.tooltip_text = "Слои — проекты из редактора материалов (экран Blueprints → Материалы). «Авто» — стереть краску: вернуть материал по умолчанию."
	_layer_list.item_selected.connect(func(_i): _on_layer_selected())
	box.add_child(_layer_list)
	var h := HBoxContainer.new()
	var add := Button.new()
	add.text = "Добавить слой…"
	add.tooltip_text = "Выбрать проект материала (.json из папки blueprints/materials проекта)"
	add.pressed.connect(_on_layer_add)
	h.add_child(add)
	var del := Button.new()
	del.text = "Убрать"
	del.tooltip_text = "Убрать выбранный слой из списка. Покрашенное им станет «авто»."
	del.pressed.connect(_on_layer_remove)
	h.add_child(del)
	var bs := Button.new()
	bs.text = "Основной"
	bs.tooltip_text = "Сделать выбранный слой основным: им рисуется вся непокрашенная земля. Первый добавленный слой становится основным сам."
	bs.pressed.connect(func():
		var t := _t()
		if t != null and t.layers != null and _layer_id() != TerraControl.AUTO:
			t.layers.set_base(_layer_id())
			_layer_sig = ""
			_fill_layers())
	h.add_child(bs)
	var rb := Button.new()
	rb.text = "Перезапечь"
	rb.tooltip_text = "Запечь карты слоёв заново (после правки материала в редакторе материалов)"
	rb.pressed.connect(func():
		var t := _t()
		if t != null and t.renderer != null and t.renderer.layer_bake != null:
			t.renderer.layer_bake.rebuild())
	h.add_child(rb)
	box.add_child(h)
	var h2 := HBoxContainer.new()
	var tl := Label.new()
	tl.text = "Плитка, м"
	tl.custom_minimum_size.x = 130
	h2.add_child(tl)
	_layer_tile = SpinBox.new()
	_layer_tile.min_value = 0.25
	_layer_tile.max_value = 256.0
	_layer_tile.step = 0.25
	_layer_tile.value = 4.0
	_layer_tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_layer_tile.tooltip_text = "Сторона повторяющейся плитки материала на земле. Материал запекается на площадке 4 м: другое значение растягивает или сжимает рисунок."
	_layer_tile.value_changed.connect(func(x: float):
		var t := _t()
		if not _sync and t != null and t.layers != null and _layer_id() != TerraControl.AUTO:
			t.layers.set_field(_layer_id(), "tile", x))
	h2.add_child(_layer_tile)
	box.add_child(h2)
	_layer_info = Label.new()
	_layer_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_layer_info.modulate = Color(1, 1, 1, 0.7)
	box.add_child(_layer_info)
	_build_rule_ui(box)
	v.add_child(box)
	_rows["layers"] = box


# ---- T5 (M5): правило выбранного слоя — где он лежит сам ----
var _rule_box: VBoxContainer
var _rule_on: CheckBox
var _rule_rows: VBoxContainer
var _rule_edge: SpinBox
var _rule_scale: SpinBox
var _rule_note: Label


func _rule_spin(lo: float, hi: float, step: float, tip: String) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.tooltip_text = tip
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return s


func _build_rule_ui(box: Control) -> void:
	_rule_box = VBoxContainer.new()
	box.add_child(_rule_box)
	var h0 := HBoxContainer.new()
	_rule_box.add_child(h0)
	_rule_on = CheckBox.new()
	_rule_on.text = "Лежит сам, по правилу"
	_rule_on.tooltip_text = "Слой сам ложится на непокрашенную землю там, где выполнены все условия. Краска кистью сильнее правил."
	_rule_on.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rule_on.toggled.connect(func(on: bool):
		if _sync:
			return
		var r := _rule()
		if r.is_empty():
			r = TerraRules.default_rule()
		r["on"] = on
		_set_rule(r, true))
	h0.add_child(_rule_on)
	for d: Array in [["▲", -1, "Выше в списке: при споре правил слой окажется под остальными"], ["▼", 1, "Ниже в списке: при споре правил слой ляжет поверх остальных"]]:
		var b := Button.new()
		b.text = d[0]
		b.tooltip_text = d[2]
		b.pressed.connect(func():
			var t := _t()
			if t != null and t.layers != null and t.layers.move(_layer_id(), d[1]):
				_layer_sig = ""
				_fill_layers())
		h0.add_child(b)
	_rule_rows = VBoxContainer.new()
	_rule_box.add_child(_rule_rows)
	var h := HBoxContainer.new()
	_rule_rows.add_sibling(h)
	var add := Button.new()
	add.text = "+ Условие"
	add.tooltip_text = "Добавить условие: слой лежит там, где выполнены все"
	add.pressed.connect(func():
		var r := _rule()
		var used: Array = (r.get("when", []) as Array).map(func(c: Dictionary) -> String: return c["field"])
		for f: String in ["slope", "height"] + TerraRules.FIELDS.keys():
			if not f in used:
				(r["when"] as Array).append(TerraRules.condition(f))
				_set_rule(r, true)
				return)
	h.add_child(add)
	var l := Label.new()
	l.text = "Рваность"
	h.add_child(l)
	_rule_edge = _rule_spin(0.0, 1.0, 0.05, "Рваность края: 0 — ровная граница, 1 — пятнами")
	_rule_edge.value_changed.connect(func(x: float): _edit_rule("edge", x))
	h.add_child(_rule_edge)
	_rule_scale = _rule_spin(1.0, 500.0, 1.0, "Размер пятен рваного края, м")
	_rule_scale.suffix = "м"
	_rule_scale.value_changed.connect(func(x: float): _edit_rule("scale", x))
	h.add_child(_rule_scale)
	_rule_note = Label.new()
	_rule_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_rule_note.modulate = Color(1, 1, 1, 0.7)
	_rule_box.add_child(_rule_note)


## Копия правила выбранного слоя ({} — нет).
func _rule() -> Dictionary:
	var t := _t()
	var l: Dictionary = t.layers.find(_layer_id()) if t != null and t.layers != null else {}
	var r: Variant = l.get(TerraRules.KEY)
	return (r as Dictionary).duplicate(true) if r is Dictionary else {}


## rebuild — перестроить строки (сменился их набор); правка числа строк не трогает: поле остаётся в руках.
func _set_rule(r: Dictionary, rebuild := false) -> void:
	var t := _t()
	if _sync or t == null or t.layers == null or _layer_id() == TerraControl.AUTO:
		return
	t.layers.set_rule(_layer_id(), r)
	if rebuild:
		_layer_sig = ""
		_fill_layers()
	else:
		_layer_sig = _layers_sig()


func _edit_rule(key: String, v: Variant, cond := -1) -> void:
	if _sync:
		return
	var r := _rule()
	if r.is_empty():
		return
	if cond >= 0:
		r["when"][cond][key] = v
	else:
		r[key] = v
	_set_rule(r)


func _fill_rule() -> void:
	var t := _t()
	var ls: TerraLayers = t.layers if t != null else null
	var id := _layer_id()
	_rule_box.visible = ls != null and id != TerraControl.AUTO
	if not _rule_box.visible:
		return
	var is_base := ls.base() == id
	var r := _rule()
	var on: bool = r.get("on", false)
	_rule_on.disabled = is_base
	_rule_on.set_pressed_no_signal(on and not is_base)
	var show := on and not is_base
	_rule_rows.visible = show
	(_rule_edge.get_parent() as Control).visible = show
	_rule_edge.set_value_no_signal(float(r.get("edge", 0.5)))
	_rule_scale.set_value_no_signal(float(r.get("scale", 12.0)))
	for c in _rule_rows.get_children():
		_rule_rows.remove_child(c)
		c.queue_free()
	_rule_note.text = ""
	if is_base:
		_rule_note.text = "Основной слой лежит везде, где не сработали правила других слоёв."
	elif show:
		var ruled := 0
		for l: Dictionary in ls.list():
			ruled += int(TerraRules.is_active(l) and int(l["id"]) != ls.base())
		if ls.base() < 0:
			_rule_note.text = "Правила работают поверх основного слоя: выберите слой и нажмите «Основной»."
		elif ruled > TerraRules.MAX_RULES:
			_rule_note.text = "Правил больше %d: действуют первые по списку." % TerraRules.MAX_RULES
		elif not TerraRules.is_active(ls.find(id)):
			_rule_note.text = "Нет ни одной границы — правило не действует."
	if show:
		for i in (r["when"] as Array).size():
			_rule_row(i, r["when"][i])


func _rule_row(i: int, c: Dictionary) -> void:
	var h := HBoxContainer.new()
	_rule_rows.add_child(h)
	var names: Array = TerraRules.FIELDS.keys()
	var o := OptionButton.new()
	for f: String in names:
		o.add_item(TerraRules.TITLES[f])
	o.select(names.find(c["field"]))
	o.fit_to_longest_item = false
	o.clip_text = true
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	o.item_selected.connect(func(k: int):
		var r := _rule()
		r["when"][i] = TerraRules.condition(names[k])
		_set_rule(r, true))
	h.add_child(o)
	var x := Button.new()
	x.text = "✕"
	x.tooltip_text = "Убрать условие"
	x.pressed.connect(func():
		var r := _rule()
		(r["when"] as Array).remove_at(i)
		_set_rule(r, true))
	h.add_child(x)
	var g := HBoxContainer.new()
	_rule_rows.add_child(g)
	# шаг полей — по величине начального перехода: у кривизны сотые, у высоты метры
	var soft := float(TerraRules.DEFAULTS[c["field"]][2])
	var step := 0.001 if soft < 0.05 else (0.01 if soft < 1.0 else 0.5)
	for side: Array in [["min", "от"], ["max", "до"]]:
		var cb := CheckBox.new()
		cb.text = side[1]
		cb.button_pressed = c.get(side[0]) != null
		g.add_child(cb)
		var s := _rule_spin(-100000.0, 100000.0, step, "Граница: здесь слой лежит наполовину")
		s.editable = cb.button_pressed
		s.set_value_no_signal(float(c[side[0]]) if c.get(side[0]) != null else 0.0)
		s.value_changed.connect(func(v: float): _edit_rule(side[0], v, i))
		g.add_child(s)
		cb.toggled.connect(func(on: bool):
			var r := _rule()
			var d: Dictionary = r["when"][i]
			var other: Variant = d.get("max" if side[0] == "min" else "min")
			d[side[0]] = (float(other) if other != null else float(TerraRules.DEFAULTS[d["field"]][0 if TerraRules.DEFAULTS[d["field"]][0] != null else 1])) if on else null
			_set_rule(r, true))
	var sf := _rule_spin(0.0, 100000.0, step, "Ширина перехода, в тех же единицах")
	sf.prefix = "±"
	sf.set_value_no_signal(float(c.get("soft", 0.0)) * 0.5)
	sf.value_changed.connect(func(v: float): _edit_rule("soft", v * 2.0, i))
	g.add_child(sf)


func _layers_sig() -> String:
	var t := _t()
	var ls: Array = t.layers.list() if t != null and t.layers != null else []
	var bake: TerraLayerBake = t.renderer.layer_bake if t != null and t.renderer != null else null
	var base_id: int = t.layers.base() if t != null and t.layers != null else -1
	return JSON.stringify(ls) + str(base_id) + str([bake.busy, bake.albedo_h != null] if bake != null else []) + str(bake.problems if bake != null else [])


## id выбранного слоя (TerraControl.AUTO — «авто», ластик).
func _layer_id() -> int:
	if _layer_list == null or _layer_list.get_selected_items().is_empty():
		return TerraControl.AUTO
	return int(_layer_list.get_item_metadata(_layer_list.get_selected_items()[0]))


func select_layer(id: int) -> void:
	for i in _layer_list.item_count:
		if int(_layer_list.get_item_metadata(i)) == id:
			_layer_list.select(i)
			_on_layer_selected()
			return


func _fill_layers() -> void:
	var t := _t()
	var ls: Array = t.layers.list() if t != null and t.layers != null else []
	var bake: TerraLayerBake = t.renderer.layer_bake if t != null and t.renderer != null else null
	var base_id: int = t.layers.base() if t != null and t.layers != null else -1
	var sig := _layers_sig()
	if sig == _layer_sig:
		return
	_layer_sig = sig
	var keep := _layer_id()
	_sync = true
	_layer_list.clear()
	_layer_list.add_item("Стереть краску — вернуть основной" if base_id >= 0 else "Авто — стереть краску")
	_layer_list.set_item_metadata(0, TerraControl.AUTO)
	for l: Dictionary in ls:
		var is_base := int(l.get("id", -2)) == base_id
		var i := _layer_list.add_item(("★ " if is_base else ("⛰ " if TerraRules.is_active(l) else "")) + str(l.get("name", "?")))
		_layer_list.set_item_metadata(i, int(l.get("id", 0)))
		_layer_list.set_item_tooltip(i, str(l.get("material", "")))
	var found := false
	for i in _layer_list.item_count:
		if int(_layer_list.get_item_metadata(i)) == keep:
			_layer_list.select(i)
			found = true
	if not found:
		_layer_list.select(0)
	var cur: Dictionary = t.layers.find(_layer_id()) if t != null and t.layers != null else {}
	_layer_tile.editable = not cur.is_empty()
	if not cur.is_empty():
		_layer_tile.value = float(cur.get("tile", 4.0))
	_fill_rule()
	_sync = false
	if bake != null and bake.busy:
		_layer_info.text = "Запекаю карты слоёв…" if bake.albedo_h == null else "Запекаю мелкие детали слоёв…"
	elif bake != null and not bake.problems.is_empty():
		_layer_info.text = "\n".join(bake.problems)
	elif ls.is_empty():
		_layer_info.text = "Слоёв нет. Сделайте материал в редакторе материалов (экран Blueprints) и добавьте его сюда."
	else:
		_layer_info.text = "★ — основной слой: им рисуется вся непокрашенная земля; ⛰ — слой с правилом, лежит сам. Сила — доля слоя за отпечаток (1 — сразу целиком)."


func _on_layer_selected() -> void:
	_layer_sig = ""
	_fill_layers()
	_apply()


func _on_layer_add() -> void:
	if _layer_dialog == null:
		_layer_dialog = EditorFileDialog.new()
		_layer_dialog.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
		_layer_dialog.access = EditorFileDialog.ACCESS_RESOURCES
		_layer_dialog.add_filter("*.json", "Проект материала")
		_layer_dialog.title = "Проект материала для слоя"
		_layer_dialog.file_selected.connect(func(path: String):
			var t := _t()
			if t == null or t.layers == null:
				return
			var id: int = t.layers.add(path)
			if id < 0:
				_layer_info.text = "Слоёв уже %d — больше нельзя." % (TerraLayers.MAX + 1)
				return
			_layer_sig = ""
			_fill_layers()
			select_layer(id))
		add_child(_layer_dialog)
	var d := BpPaths.dir("materials")
	if DirAccess.dir_exists_absolute(d):
		_layer_dialog.current_dir = d
	_layer_dialog.popup_centered_ratio(0.6)


func _on_layer_remove() -> void:
	var t := _t()
	if t == null or t.layers == null or _layer_id() == TerraControl.AUTO:
		return
	t.layers.remove(_layer_id())
	_layer_sig = ""
	_fill_layers()
	_apply()


func _t() -> TerraTerrain:
	return plugin.terrain() if plugin != null else null


## Кисть → панель (после колеса, Alt + клик, смены рельефа).
func sync_from_brush() -> void:
	if plugin == null or plugin.brush == null:
		return
	var b: TerraBrush = plugin.brush
	_sync = true
	if plugin.volume_op > 0:
		_op.select(OPS.find(VOL_FIGURE if plugin.volume_op == 3 else VOL_SPHERE))
	else:
		_op.select(OPS.find(GPU_WATER) if plugin.gpu_brush else maxi(0, OPS.find(b.op)))
	_radius.value = b.radius
	_strength.value = b.strength
	_hardness.value = b.hardness
	_falloff.select(b.falloff)
	_power.value = b.power
	_target.value = b.target
	_auto_target.button_pressed = b.auto_target
	_noise_freq.value = b.noise_freq
	_noise_seed.value = b.noise_seed
	_terrace.value = b.terrace_step
	_stamp_h.value = b.stamp_height
	_stamp_rot.value = b.stamp_rot
	_stamp_mode.select(clampi(b.stamp_mode, 0, 1))
	_erode_depth.value = b.erode_depth
	var t := _t()
	if t != null:
		_lod.button_pressed = t.show_lod
		_field.select(t.debug_field)
		_field_lvl.value = t.field_level
	_sync = false
	_rows_visible()


## Панель → кисть и рельеф.
func _apply() -> void:
	if _sync or plugin == null or plugin.brush == null:
		return
	var b: TerraBrush = plugin.brush
	plugin.gpu_brush = OPS[_op.selected] == GPU_WATER
	plugin.volume_op = 1 if OPS[_op.selected] == VOL_SPHERE else (3 if OPS[_op.selected] == VOL_FIGURE else 0)
	if plugin.volume_op == 3:
		_stats.text = "Фигура объёма: клик по рельефу — поставить (и выделить); двигать гизмо: W — по оси, E — поворот; всё, через что прошла, вырезается. Форма, размер, «Насыпать» — в инспекторе."
	if plugin.gpu_brush:
		b.op = TerraBrush.Op.ERODE
	elif plugin.volume_op == 0:
		b.op = OPS[_op.selected]
	b.radius = _radius.value
	b.strength = _strength.value
	b.hardness = _hardness.value
	b.falloff = _falloff.selected
	b.power = _power.value
	b.target = _target.value
	b.auto_target = _auto_target.button_pressed
	b.noise_freq = _noise_freq.value
	b.noise_seed = int(_noise_seed.value)
	b.terrace_step = _terrace.value
	b.stamp_height = _stamp_h.value
	b.stamp_rot = _stamp_rot.value
	b.stamp_mode = _stamp_mode.selected
	b.erode_depth = _erode_depth.value
	b.surface = _layer_id()
	if plugin.volume_op == 3:
		_apply_figure()
	if b.op == TerraBrush.Op.STAMP and b._stamp_shape != STAMPS[_stamp.selected]:
		b.make_stamp(STAMPS[_stamp.selected])
	var t := _t()
	if t != null:
		if t.debug_field != _field.selected:
			t.debug_field = _field.selected
		if t.field_level != int(_field_lvl.value):
			t.field_level = int(_field_lvl.value)
	_rows_visible()


func _rows_visible() -> void:
	var op: int = OPS[_op.selected] if _op.selected >= 0 else 0
	var fig := op == VOL_FIGURE
	if EXTRA_NAMES.has(op):
		op = -1
	var vis := {
		"fig_shape": fig, "fig_len": fig and _fig_shape.selected != 0, "fig_r2": fig and _fig_shape.selected == 2,
		"fig_add": fig, "fig_carve": fig, "fig_follow": fig and _fig_shape.selected != 0,
		"strength": not fig, "hardness": not fig, "falloff": not fig,
		"target": op == TerraBrush.Op.FLATTEN or op == TerraBrush.Op.SET or (op == TerraBrush.Op.STAMP and _stamp_mode.selected == 1),
		"auto_target": op == TerraBrush.Op.FLATTEN,
		"noise_freq": op == TerraBrush.Op.NOISE, "noise_seed": op == TerraBrush.Op.NOISE,
		"terrace": op == TerraBrush.Op.TERRACE,
		"stamp": op == TerraBrush.Op.STAMP, "stamp_h": op == TerraBrush.Op.STAMP, "stamp_rot": op == TerraBrush.Op.STAMP, "stamp_mode": op == TerraBrush.Op.STAMP,
		"erode_depth": b_is_erode(op),
		"power": _falloff.selected == TerraBrush.Falloff.NEEDLE or _falloff.selected == TerraBrush.Falloff.GAUSS,
		"layers": op == TerraBrush.Op.PAINT,
	}
	if op == TerraBrush.Op.PAINT:
		_fill_layers()
	for k in vis:
		(_rows[k] as Control).visible = vis[k]


static func b_is_erode(op: int) -> bool:
	return op == TerraBrush.Op.ERODE or op == TerraBrush.Op.ERODE_SCREE or op == TerraBrush.Op.ERODE_RIDGE \
		or op == TerraBrush.Op.RIVER or op == TerraBrush.Op.RIVER_PATH


func on_terrain_changed() -> void:
	sync_from_brush()
	poll()
	if world_ui:
		world_ui.refresh()
	if area_ui:
		area_ui._fill_areas()


## Раз в 15 кадров: мир, изменён ли.
func poll() -> void:
	var t := _t()
	if t == null or t.world == null:
		_world_lbl.text = "В сцене нет узла TerraTerrain — добавьте его (Добавить узел → TerraTerrain)."
		_save_btn.disabled = true
		return
	if _rows.has("layers") and (_rows["layers"] as Control).visible:
		_fill_layers()       # запекание закончилось, слои изменились
	var d := t.is_dirty()
	_world_lbl.text = "%s\n%s · шаг %.2f м · уровней %d · тайлов в памяти %d%s" % [t.world_path, t.world.name,
		t.world.spacing, t.world.levels, t.world.cached_keys().size(), "\nизменён — не сохранён" if d else ""]
	_save_btn.disabled = not d


func _on_save() -> void:
	var t := _t()
	if t == null:
		return
	var err := t.save()
	print("Terra: world %s saved (%s)" % [t.world_path, error_string(err)])
	poll()


func show_inspector(t: TerraTerrain, hit: Variant) -> void:
	if hit == null or t == null:
		_under.text = "—"
		return
	var w := t.local_to_world(hit)
	_under.text = "x %.1f  z %.1f  высота %.2f м" % [w[0], w[2], w[1]]
	# значения полей признаков в точке (уровень поля панели), если тайл уже посчитан (T4)
	if t.fields != null and t.world != null and t.debug_field > 0:
		var lv := t.field_level
		var ts := t.world.tile_size(lv)
		var tx := floori(w[0] / ts)
		var tz := floori(w[2] / ts)
		var f = t.fields.get_fields(lv, tx, tz)
		if f == null:
			t.fields.request(lv, tx, tz)
			_under.text += "\nполя: считаются…"
		else:
			var n := t.world.n
			var sp := t.world.spacing_at(lv)
			var i := clampi(roundi((w[0] - tx * ts) / sp), 0, n - 1)
			var j := clampi(roundi((w[2] - tz * ts) / sp), 0, n - 1)
			var parts := PackedStringArray()
			for fi in mini((f as Array).size(), TerraFields.NAMES.size()):
				var a: PackedFloat32Array = f[fi]
				if a.size() == n * n:
					parts.append("%s: %.3g" % [TerraFields.TITLES[fi], a[j * n + i]])
			_under.text += "\n" + "\n".join(parts)


func show_gpu_stats(g: TerraGpuErosion, mx: float) -> void:
	_stats.text = "вода и наносы (видеокарта): окно %d×%d клеток (шаг %.1f м), %d шагов, %.1f мс/кадр, изменение за кадр до %.3f м" % [
		g.ctx["w"], g.ctx["h"], g.ctx["sp"], g.steps, g.last_ms, mx]


## Параметры фигуры с панели (новая фигура — с ними; выделенная — меняется сразу).
func figure_params() -> Dictionary:
	return {"shape": _fig_shape.selected, "radius": _radius.value, "length": _fig_len.value, "radius2": _fig_r2.value,
		"add": _fig_add.button_pressed, "carve": _fig_carve.button_pressed, "follow": _fig_follow.button_pressed}


func _apply_figure() -> void:
	if _sync:
		return
	_rows_visible()
	if plugin == null:
		return
	var c: TerraVolumeCutter = plugin.selected_cutter()
	if c != null:
		plugin.set_cutter_params(c, figure_params())


func _add_cutter() -> void:
	var t := _t()
	if t == null or plugin == null:
		return
	var at := Vector3.ZERO
	if plugin.last_hover_world.size() == 3:
		at = t.world_to_local(plugin.last_hover_world[0], plugin.last_hover_world[1], plugin.last_hover_world[2])
	else:
		var vp: Object = EditorInterface.get_editor_viewport_3d(0)
		var cam: Camera3D = vp.call("get_camera_3d") if vp != null else null
		if cam != null:
			var p := cam.global_position - cam.global_transform.basis.z * 20.0
			at = Vector3(p.x, t.height_local(p.x, p.z), p.z)
	plugin.add_cutter(t, at)


func show_volume_stats(ed: TerraVolumeEdit) -> void:
	var l := ed.last
	if l.is_empty():
		return
	_stats.text = "объём: окно %s ячеек, %.0f мс; столбцов объёма (полость, отвесная стенка) %d, кусков %d" % [l["window"], l["ms"],
		l["gap_columns"], l["pieces"]]


func show_stats() -> void:
	var b: TerraBrush = plugin.brush
	if plugin.volume_op == 3:
		return                       # подсказка фигуры остаётся
	if plugin.volume_op > 0:
		show_volume_stats(plugin.vol_edit)
		return
	if b_is_erode(b.op):
		_stats.text = "эрозия кистью: расчёт %.0f мс, изменение до %.2f м, очередь %d" % [b.last_erode_ms,
			b.last_erode_delta, b.erode_queue_size()]
	else:
		_stats.text = "отпечаток %.1f мс, тайлов %d" % [b.last_dab_us / 1000.0, b.last_dab_tiles]
		# кисть рельефа над клетками с объёмом: сколько стоил приём правки объёмом в этом кадре
		var la: Dictionary = TerraVolumeEdit.last_absorb
		if not la.is_empty() and Engine.get_process_frames() - int(la["frame"]) <= 2:
			_stats.text += "; объём: кусков %d, %.0f мс" % [la["pieces"], la["ms"]]

