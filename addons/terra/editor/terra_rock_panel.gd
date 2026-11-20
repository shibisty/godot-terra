@tool
extends HSplitContainer
## RK1: «Лаборатория камней» — вкладка главного экрана Terra. Слева порода, зерно, размер и признаки генератора, справа
## 3D-просмотр с человеком 1.8 м. Режимы: «Камень» (один, крупно) и «Общий вид» (россыпь камней разных размеров из
## ОДНОЙ формулы — размер рассыпается и подгоняется здесь же: поры и комки заданы в метрах, у гальки и глыбы они одного
## физического размера, всё мельче двух ячеек сетки остаётся материалу). Свои породы — res://presets/my_rocks.json
## (наследники: хранится только отличие от родителя).

const USER_FILE := "res://presets/my_rocks.json"
const Plants := preload("res://addons/terra/editor/terra_plant_panel.gd")

## [ключ, подпись, мин, макс, целое?, подсказка] — признаки генератора (gen); [заголовок, null] — раздел
const GEN_FIELDS := [
	["Форма", null],
	["disp", "Неровность формы", 0.0, 0.6, false, "Амплитуда бугров, доля размера"],
	["disp_scale", "Частота бугров", 0.4, 4.0, false, "Чем больше — тем мельче бугры"],
	["disp_oct", "Октав шума", 1, 6, true, ""],
	["ridged", "Гребневость", 0.0, 1.0, false, "0 — гладкие бугры, 1 — острые гряды"],
	["axes_var", "Разброс осей", 0.0, 0.5, false, "Случайная вытянутость, зависит от зерна"],
	["Грани (срезы плоскостями)", null],
	["cuts", "Плоскостей среза", 0, 16, true, "Больше — больше граней"],
	["cut_k", "Скругление рёбер", 0.002, 0.2, false, "Доля размера"],
	["cut_min", "Срез: ближе", 0.2, 1.0, false, "Положение плоскости, доля размера"],
	["cut_max", "Срез: дальше", 0.3, 1.2, false, ""],
	["cut_flat", "Слоистость", 0.0, 1.0, false, "Плоскости преимущественно по слоям"],
	["rough_amp", "Шероховатость", 0.0, 0.05, false, "Мелкие сколы, доля размера"],
	["rough_scale", "Шероховатость: частота", 3.0, 40.0, false, ""],
	["Поры и наплывы", null],
	["pore_k", "Мягкость края пор, м", 0.0005, 0.02, false, ""],
	["pore_zone", "Пятнистость пор", 0.0, 1.0, false, "Газонасыщенные зоны"],
	["pore_stretch", "Вытянутость пор", 1.0, 3.0, false, "Вдоль потока"],
	["knob_cell", "Наплывы: ячейка, м", 0.0, 0.2, false, "0 — нет (аа-клинкер: комки «цветной капусты»)"],
	["knob_rmin", "Наплывы: мин. радиус", 0.1, 0.8, false, ""],
	["knob_rmax", "Наплывы: макс. радиус", 0.2, 1.0, false, ""],
	["knob_dens", "Наплывы: плотность", 0.0, 1.0, false, ""],
	["knob_k", "Наплывы: слияние, м", 0.0005, 0.03, false, ""],
	["knob_levels", "Наплывы: уровней", 1, 3, true, ""],
	["knob_wobble", "Наплывы: неровность", 0.0, 0.6, false, ""],
]
const SHADER_FIELDS := [
	["oxide", "Окисление (корка)", 0.0, 1.0],
	["salt", "Налёт в порах", 0.0, 1.0],
	["pore_dark", "Затемнение пор", 0.0, 1.0],
	["bump", "Рельеф материала", 0.0, 2.0],
	["entropy", "Энтропия (против повторов)", 0.0, 1.5],
	["hue_var", "Разброс оттенка", 0.0, 0.3],
]

var _pick: OptionButton
var _mat_pick: OptionButton
var _form: VBoxContainer
var _name: LineEdit
var _status: Label
var _seed: SpinBox
var _size_s: HSlider
var _size_l: Label
var _lod: OptionButton
var _mode: OptionButton
var _human_b: CheckBox
var _view: SubViewportContainer
var _vp: SubViewport
var _cam: Camera3D
var _root3: Node3D
var _human: MeshInstance3D
var _timer: Timer
var _single_mi: MeshInstance3D
var _spec := {}
var _base_id := "volcanic"
var _yaw := 0.7
var _pitch := 0.3
var _dist := 1.2
var _th := 0.1
var _drag := 0
var _gen_serial := 0
var _syncing := false


func _ready() -> void:
	split_offset = 400
	var left := ScrollContainer.new()
	left.custom_minimum_size = Vector2(380, 0)
	left.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(left)
	var lv := VBoxContainer.new()
	lv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_child(lv)
	var row := HBoxContainer.new()
	_pick = OptionButton.new()
	_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pick.item_selected.connect(func(i): load_species(str(_pick.get_item_metadata(i))))
	row.add_child(_pick)
	row.add_child(_btn("↺", func(): load_species(_base_id), "Сбросить правки"))
	lv.add_child(row)
	row = HBoxContainer.new()
	_name = LineEdit.new()
	_name.placeholder_text = "id своей породы (латиницей)"
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_name)
	row.add_child(_btn("Сохранить", save_rock, "Записать как наследника выбранной породы в " + USER_FILE))
	lv.add_child(row)
	# зерно, LOD
	row = HBoxContainer.new()
	_static_label(row, "Зерно")
	_seed = SpinBox.new()
	_seed.min_value = 0
	_seed.max_value = 999999
	_seed.value = 7
	_seed.value_changed.connect(func(_v): _changed())
	row.add_child(_seed)
	row.add_child(_btn("🎲", func(): _seed.value = randi() % 1000000, "Другой камень той же породы"))
	_static_label(row, "LOD")
	_lod = OptionButton.new()
	for t in ["0 (детально)", "1", "2 (чернов.)"]:
		_lod.add_item(t)
	_lod.item_selected.connect(func(_i): _changed())
	row.add_child(_lod)
	lv.add_child(row)
	# размер
	row = HBoxContainer.new()
	_static_label(row, "Размер")
	_size_s = HSlider.new()
	_size_s.min_value = log(0.02)
	_size_s.max_value = log(1.6)
	_size_s.step = 0.01
	_size_s.value = log(0.15)
	_size_s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_size_s.custom_minimum_size = Vector2(140, 0)
	_size_s.value_changed.connect(func(_v):
		_update_size_label()
		_changed())
	row.add_child(_size_s)
	_size_l = Label.new()
	_size_l.custom_minimum_size = Vector2(80, 0)
	row.add_child(_size_l)
	lv.add_child(row)
	# вид
	row = HBoxContainer.new()
	_static_label(row, "Вид")
	_mode = OptionButton.new()
	_mode.add_item("Камень")
	_mode.add_item("Общий вид (россыпь размеров)")
	_mode.item_selected.connect(func(_i):
		_dist = 1.2 if _mode.selected == 0 else 9.0
		_th = 0.1 if _mode.selected == 0 else 0.3
		_place_cam()
		_regen())
	row.add_child(_mode)
	_human_b = CheckBox.new()
	_human_b.text = "Человек 1.8 м"
	_human_b.button_pressed = true
	_human_b.toggled.connect(func(_b): _regen())
	row.add_child(_human_b)
	lv.add_child(row)
	# материал
	row = HBoxContainer.new()
	_static_label(row, "Материал")
	_mat_pick = OptionButton.new()
	_mat_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mat_pick.item_selected.connect(func(i):
		_spec["material"] = str(_mat_pick.get_item_metadata(i))
		_changed(true))
	row.add_child(_mat_pick)
	lv.add_child(row)
	_form = VBoxContainer.new()
	lv.add_child(_form)
	# просмотр
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(right)
	_view = SubViewportContainer.new()
	_view.stretch = true
	_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_view.gui_input.connect(_view_input)
	right.add_child(_view)
	_vp = SubViewport.new()
	_vp.own_world_3d = true
	_vp.msaa_3d = Viewport.MSAA_4X
	_view.add_child(_vp)
	_build_scene()
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right.add_child(_status)
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = 0.35
	_timer.timeout.connect(_regen)
	add_child(_timer)
	_update_size_label()
	_fill_species()
	if _pick.item_count > 0:
		load_species(str(_pick.get_item_metadata(0)))


func _btn(t: String, cb: Callable, tip := "") -> Button:
	var b := Button.new()
	b.text = t
	b.tooltip_text = tip
	b.pressed.connect(cb)
	return b


func _static_label(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	parent.add_child(l)
	return l


func _update_size_label() -> void:
	_size_l.text = "R %s" % _fmt_m(_size())


func _size() -> float:
	return exp(_size_s.value)


static func _fmt_m(m: float) -> String:
	return "%.0f мм" % (m * 1000.0) if m < 0.1 else "%.2f м" % m


func _build_scene() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.ground_bottom_color = Color(0.25, 0.22, 0.2)
	sm.ground_horizon_color = Color(0.55, 0.52, 0.48)
	sky.sky_material = sm
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	e.ssao_enabled = true
	e.ssao_radius = 0.4
	env.environment = e
	_vp.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42, -35, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 60.0
	_vp.add_child(sun)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(300, 300)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.3, 0.26, 0.22)
	gm.roughness = 1.0
	ground.material_override = gm
	_vp.add_child(ground)
	_root3 = Node3D.new()
	_vp.add_child(_root3)
	_human = MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = 0.22
	cm.height = 1.8
	_human.mesh = cm
	var hm := StandardMaterial3D.new()
	hm.albedo_color = Color(0.75, 0.4, 0.25)
	_human.material_override = hm
	_vp.add_child(_human)
	_cam = Camera3D.new()
	_cam.fov = 40.0
	_cam.near = 0.01
	_cam.far = 2000.0
	_vp.add_child(_cam)
	_cam.current = true
	_place_cam()


func _place_cam() -> void:
	if _cam == null:
		return
	var tgt := Vector3(0, _th, 0)
	var d := Vector3(sin(_yaw) * cos(_pitch), sin(_pitch), cos(_yaw) * cos(_pitch))
	_cam.position = tgt + d * _dist
	_cam.look_at(tgt)


func _view_input(ev: InputEvent) -> void:
	if ev is InputEventMouseButton:
		var mb := ev as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_dist = maxf(0.05, _dist / 1.12)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_dist = minf(200.0, _dist * 1.12)
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			_drag = 1 if mb.pressed else 0
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			_drag = 2 if mb.pressed else 0
		_place_cam()
	elif ev is InputEventMouseMotion and _drag != 0:
		var mm := ev as InputEventMouseMotion
		if _drag == 1:
			_yaw -= mm.relative.x * 0.008
			_pitch = clampf(_pitch + mm.relative.y * 0.006, -0.1, 1.5)
		else:
			_th = clampf(_th - mm.relative.y * 0.004 * maxf(0.3, _dist * 0.3), -0.2, 4.0)
		_place_cam()


# ---------------- породы и форма признаков ----------------

func _fill_species() -> void:
	_pick.clear()
	var last := ""
	for it in TerraRockLab.list():
		var g := str(it[2])
		if g != last and last != "":
			_pick.add_separator()
		last = g
		_pick.add_item(str(it[1]))
		_pick.set_item_metadata(_pick.item_count - 1, it[0])
	_mat_pick.clear()
	for it in TerraPresets.shared().material_list():
		if str(it[0]).begins_with("rock_") or str(it[0]).begins_with("stone_"):
			_mat_pick.add_item(str(it[0]))
			_mat_pick.set_item_metadata(_mat_pick.item_count - 1, it[0])


func load_species(id: String) -> void:
	_base_id = id
	_spec = TerraRockLab.species(id)
	for i in _pick.item_count:
		if not _pick.is_item_separator(i) and str(_pick.get_item_metadata(i)) == id:
			_pick.select(i)
	for i in _mat_pick.item_count:
		if str(_mat_pick.get_item_metadata(i)) == str(_spec.get("material", "")):
			_mat_pick.select(i)
	_rebuild_form()
	_regen()


func _grid(parent: Control) -> GridContainer:
	var g := GridContainer.new()
	g.columns = 2
	g.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(g)
	return g


func _ensure(k: String) -> Dictionary:
	if not _spec.has(k):
		_spec[k] = {}
	return _spec[k]


func _rebuild_form() -> void:
	_syncing = true
	for c in _form.get_children():
		_form.remove_child(c)
		c.queue_free()
	var gen: Dictionary = _spec.get("gen", {})
	var defaults := {"disp": 0.22, "disp_scale": 1.3, "disp_oct": 4, "ridged": 0.0, "axes_var": 0.15, "cuts": 3, "cut_k": 0.05,
		"cut_min": 0.55, "cut_max": 0.8, "cut_flat": 0.0, "rough_amp": 0.0, "rough_scale": 12.0, "pore_k": 0.012, "pore_zone": 0.0,
		"pore_stretch": 1.0, "knob_cell": 0.0, "knob_rmin": 0.25, "knob_rmax": 0.5, "knob_dens": 0.8, "knob_k": 0.02,
		"knob_levels": 1, "knob_wobble": 0.0}
	var g: GridContainer = null
	for f in GEN_FIELDS:
		if f[1] == null:
			_section(_form, str(f[0]))
			g = _grid(_form)
			continue
		var k := str(f[0])
		var is_int := bool(f[4])
		_add_slider(g, str(f[1]), float(f[2]), float(f[3]), float(gen.get(k, defaults.get(k, 0.0))), is_int, str(f[5]), func(nv: float):
			_ensure("gen")[k] = int(nv) if is_int else nv
			_changed())
	_section(_form, "Пропорции (полуоси)")
	g = _grid(_form)
	var ax: Array = gen.get("axes", [1.0, 0.8, 0.75])
	for i in 3:
		var ii := i
		_add_slider(g, ["Ось X", "Ось Y (высота)", "Ось Z"][i], 0.3, 1.6, float(ax[i]), false, "", func(nv: float):
			var a: Array = (_ensure("gen").get("axes", [1.0, 0.8, 0.75]) as Array).duplicate()
			a[ii] = nv
			_ensure("gen")["axes"] = a
			_changed())
	_section(_form, "Поры (по уровням крупности)")
	g = _grid(_form)
	var pores: Array = gen.get("pores", [])
	for pi in 3:
		var p: Dictionary = pores[pi] if pi < pores.size() else {"cell": 0.0, "rmin": 0.3, "rmax": 0.5, "dens": 0.0}
		var pj := pi
		_add_slider(g, "Уровень %d: ячейка, мм" % (pi + 1), 0.0, 120.0, float(p.get("cell", 0.0)) * 1000.0, false, "0 — уровня нет", func(nv: float):
			_set_pore(pj, "cell", nv / 1000.0))
		_add_slider(g, "Уровень %d: плотность" % (pi + 1), 0.0, 1.0, float(p.get("dens", 0.0)), false, "", func(nv: float):
			_set_pore(pj, "dens", nv))
		_add_slider(g, "Уровень %d: радиус мин" % (pi + 1), 0.05, 0.6, float(p.get("rmin", 0.3)), false, "Доля ячейки", func(nv: float):
			_set_pore(pj, "rmin", nv))
		_add_slider(g, "Уровень %d: радиус макс" % (pi + 1), 0.1, 0.8, float(p.get("rmax", 0.5)), false, "", func(nv: float):
			_set_pore(pj, "rmax", nv))
	_section(_form, "Материал камня")
	g = _grid(_form)
	var sh: Dictionary = _spec.get("shader", {})
	var sdef := {"oxide": 0.0, "salt": 0.0, "pore_dark": 0.5, "bump": 1.0, "entropy": 1.0, "hue_var": 0.06}
	for f in SHADER_FIELDS:
		var k := str(f[0])
		_add_slider(g, str(f[1]), float(f[2]), float(f[3]), float(sh.get(k, sdef.get(k, 0.0))), false, "", func(nv: float):
			_ensure("shader")[k] = nv
			_changed(true))
	_static_label(g, "Оттенок (tint)")
	var cp := ColorPickerButton.new()
	cp.custom_minimum_size = Vector2(80, 0)
	var t: Array = sh.get("tint", [1, 1, 1])
	cp.color = Color(float(t[0]), float(t[1]), float(t[2]))
	cp.edit_alpha = false
	cp.color_changed.connect(func(c: Color):
		_ensure("shader")["tint"] = [c.r, c.g, c.b]
		_changed(true))
	g.add_child(cp)
	_syncing = false


func _set_pore(i: int, k: String, v: float) -> void:
	var gen := _ensure("gen")
	var pores: Array = (gen.get("pores", []) as Array).duplicate(true)
	while pores.size() <= i:
		pores.append({"cell": 0.0, "rmin": 0.3, "rmax": 0.5, "dens": 0.0, "seed": 3 + pores.size() * 14})
	pores[i][k] = v
	gen["pores"] = pores
	_changed()


func _section(parent: Control, t: String) -> void:
	var l := Label.new()
	l.text = t
	l.add_theme_color_override("font_color", Color(0.6, 0.8, 1.0))
	parent.add_child(l)


func _add_slider(g: GridContainer, text: String, lo: float, hi: float, v: float, is_int: bool, tip: String, cb: Callable) -> void:
	var l := Label.new()
	l.text = text
	l.tooltip_text = tip
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	g.add_child(l)
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = 1.0 if is_int else (hi - lo) / 200.0
	s.value = v
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.custom_minimum_size = Vector2(110, 0)
	row.add_child(s)
	var vl := Label.new()
	vl.custom_minimum_size = Vector2(52, 0)
	vl.clip_text = true
	vl.text = str(int(v)) if is_int else str(snappedf(v, 0.001))
	row.add_child(vl)
	s.value_changed.connect(func(nv: float):
		vl.text = str(int(nv)) if is_int else str(snappedf(nv, 0.001))
		if not _syncing:
			cb.call(nv))
	g.add_child(row)


# ---------------- генерация и просмотр ----------------

func _changed(shader_only := false) -> void:
	if _syncing:
		return
	if shader_only and _mode.selected == 0 and _single_mi != null:
		_single_mi.material_override = TerraRockLab.material_from(_spec_clean(), int(_seed.value))
		return
	_timer.start()


## Описание породы для генератора: без пустых уровней пор.
func _spec_clean() -> Dictionary:
	var sp := _spec.duplicate(true)
	var gen: Dictionary = sp.get("gen", {})
	if gen.has("pores"):
		var out := []
		for p in gen["pores"]:
			if float(p.get("cell", 0.0)) > 0.0 and float(p.get("dens", 0.0)) > 0.0:
				out.append(p)
		gen["pores"] = out
	return sp


func _clear_view() -> void:
	for c in _root3.get_children():
		_root3.remove_child(c)
		c.queue_free()
	_single_mi = null


func _regen() -> void:
	if _root3 == null:
		return
	if not TerraRockLab.available():
		_status.text = "Нет terracore с rock_generate — соберите native/terracore."
		return
	_gen_serial += 1
	var serial := _gen_serial
	_clear_view()
	var sp := _spec_clean()
	var seed := int(_seed.value)
	var lod := _lod.selected
	_human.visible = _human_b.button_pressed
	if _mode.selected == 0:
		var size := _size()
		var r := TerraRockLab.generate_from(sp, seed, size, lod)
		if r.is_empty():
			_status.text = "Камень не получился (пустая сетка)."
			return
		var mi := MeshInstance3D.new()
		mi.mesh = r["mesh"]
		mi.position.y = -float(r["bottom"])
		_root3.add_child(mi)
		_single_mi = mi
		var st: Dictionary = r["stats"]
		_status.text = "R %s · LOD %d · %d вершин, %d треугольников · %d мс · ячейка %.1f мм · поры геометрией %d, материалом %d" % [
			_fmt_m(size), lod, st["verts"], st["tris"], int(st["ms"]), float(st["cell"]) * 1000.0, st["pores_used"], st["pores_skipped"]]
		_th = float((r["aabb"] as AABB).size.y) * 0.5
		_human.position = Vector3(maxf(0.9, size * 3.0), 0.9, size * 1.5)
		_place_cam()
	else:
		_human.position = Vector3(0.0, 0.9, 0.0)
		_scatter(sp, seed, serial)


## Россыпь: размеры по логнормали в диапазоне породы (size: [мин, макс]) — одна формула, разные размеры.
func _scatter(sp: Dictionary, seed: int, serial: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed * 7919 + 13
	var rg: Array = sp.get("size", [0.03, 0.9])
	var smin := float(rg[0])
	var smax := float(rg[1])
	var med := sqrt(smin * smax) * 0.6
	var placed := []
	var n := 36
	var t0 := Time.get_ticks_msec()
	var verts := 0
	var half := 7.0
	for i in n:
		if serial != _gen_serial:
			return
		var s := clampf(exp(log(med) + rng.randfn(0.0, 0.85)), smin, smax)
		var p := Vector2.ZERO
		var ok := false
		for tries in 30:
			p = Vector2(rng.randf_range(-half, half), rng.randf_range(-half, half))
			ok = p.length() > 0.6
			for q in placed:
				if (q[0] as Vector2).distance_to(p) < (float(q[1]) + s) * 1.15:
					ok = false
					break
			if ok:
				break
		if not ok:
			continue
		placed.append([p, s])
		var r := TerraRockLab.generate_from(sp, rng.randi(), s, 2 if s > 0.05 else 1)
		if r.is_empty():
			continue
		var mi := MeshInstance3D.new()
		mi.mesh = r["mesh"]
		mi.rotation.y = rng.randf() * TAU
		mi.position = Vector3(p.x, -float(r["bottom"]) * 0.9, p.y)
		_root3.add_child(mi)
		verts += int(r["stats"]["verts"])
		if i % 3 == 2:
			_status.text = "Россыпь: %d / %d …" % [i + 1, n]
			await get_tree().process_frame
	if serial == _gen_serial:
		_status.text = "Общий вид: %d камней, R от %s до %s, %d вершин, %.1f с" % [placed.size(), _fmt_m(smin), _fmt_m(smax), verts, (Time.get_ticks_msec() - t0) / 1000.0]


# ---------------- сохранение ----------------

func save_rock() -> void:
	var id := _name.text.strip_edges()
	if id == "" or not id.is_valid_ascii_identifier():
		_status.text = "Задайте id породы латиницей (например basalt_columns)."
		return
	var base := TerraRockLab.species(_base_id)
	var cur := _spec_clean()
	var d = Plants.diff(base, cur)
	var entry: Dictionary = d if d is Dictionary else {}
	entry["extends"] = _base_id
	if not entry.has("name"):
		entry["name"] = str(cur.get("name", id)) + " (своя)"
	var data := {"format": "terra-presets", "kind": "rocks", "version": 1, "presets": {}}
	if FileAccess.file_exists(USER_FILE):
		var j = JSON.parse_string(FileAccess.get_file_as_string(USER_FILE))
		if j is Dictionary and j.get("kind", "") == "rocks":
			data = j
	data["presets"][id] = entry
	DirAccess.make_dir_recursive_absolute(USER_FILE.get_base_dir())
	var f := FileAccess.open(USER_FILE, FileAccess.WRITE)
	if f == null:
		_status.text = "Не записан %s" % USER_FILE
		return
	f.store_string(JSON.stringify(data, "\t"))
	f.close()
	TerraPresets.shared(true)
	_fill_species()
	load_species(id)
	_status.text = "Порода %s сохранена в %s (наследник %s, отличий: %d)." % [id, USER_FILE, entry["extends"], entry.size() - 2]
