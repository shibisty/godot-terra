@tool
extends HSplitContainer
## FL: экран «Terra» → «Растения» — «Лаборатория растений». Слева — вид / порода и признаки по группам (рост,
## ствол, крона, ветви по уровням, листва / хвоя, кора, старость, ветер), состояние (возраст, жизненность, зерно)
## и анимация (ветер, рост, приминание, слом) — без пересборки; справа — 3D-просмотр одного растения (вращение —
## ЛКМ, приближение — колесо, сдвиг высоты — ПКМ), фигура человека 1.8 м для масштаба.
## «Сохранить породу» — в res://presets/my_plants.json (наследник выбранного вида, только отличия);
## «Запечь» — res://plants/<вид>/<состояние>/ (LOD 0–2, материалы, текстуры, plant.tscn — для расстановки).

const USER_FILE := "res://presets/my_plants.json"
const GROUPS := [["growth", "Рост"], ["trunk", "Ствол"], ["crown", "Крона"], ["foliage", "Листва / хвоя"],
	["season", "Времена года (доли года: 0 — 1 января)"], ["flowers", "Цветение"], ["fruits", "Плоды"],
	["bends", "Изгибы (точки изгиба, поле стока)"], ["bark", "Кора"], ["aging", "Старость и смерть"], ["roots", "Корни"],
	["wind", "Податливость ветру"], ["herb", "Трава: кустик (геометрия)"], ["card", "Трава: карточки (дёрн)"]]
const NAMES := {
	"height": "Высота взрослого, м", "height_var": "Разброс высоты", "growth_k": "Крутизна роста",
	"radius": "Радиус ствола / высота", "taper": "Сужение", "flare": "Расширение у корня", "lean": "Наклон, °",
	"wiggle": "Извилистость", "wiggle_freq": "Волн на ствол", "shape": "Форма кроны", "shape_young": "… у молодого",
	"crown_base": "Начало кроны (доля)", "crown_base_young": "… у молодого", "levels": "Уровней ветвления",
	"prune": "Очищение ствола", "split": "Развилка (доля деревьев)", "split_at": "… на высоте",
	"type": "Тип", "size": "Размер карточки, м", "aspect": "Ширина листа", "density": "Плотность, на м побега",
	"start": "С доли побега", "levels_f": "На последних уровнях", "angle": "Угол к побегу, °", "up": "К небу",
	"cluster": "Листьев на карточке", "tip_bias": "К концам побегов", "tip": "Заострённость", "serration": "Зубчатость",
	"needles": "Хвоинок", "needle_spread": "Угол хвоинок, °", "sprays": "Веточек в лапке",
	"color": "Живой", "color_dry": "Сухой", "color_dead": "Мёртвый",
	"material": "Рецепт коры", "volume": "Объёмная кора", "hue_var": "Разброс тона", "sat_var": "Разброс насыщенности",
	"val_var": "Разброс яркости", "branch_var": "Общий для ветки", "sun_shade": "Листья света / тени", "spots": "Пятна (доля)",
	"dry_edges": "Подсохший край (доля)", "chewed": "Погрызы (доля)", "top_gloss": "Глянец верха", "under_light": "Низ светлее",
	"translucency": "Просвет", "leaf_bump": "Объём листа", "fold": "Сложен по жилке", "needle_radial": "Хвоя — объём кисти", "tile": "Тайл коры, м", "tint": "Оттенок коры (старая)", "tint_top": "Оттенок вверху (молодая кора)",
	"top_from": "… с доли высоты (середина перехода)", "top_blend": "… ширина перехода (1 — градация по всему стволу)",
	"tint_base": "Оттенок у комля", "base_to": "… до доли высоты",
	"twig_tint": "Тонкие побеги", "dead_tint": "Сухая древесина",
	"stub_len": "Сучки (длина)", "old_irregular": "Неровность старого", "dead_branches": "Сухие ветви",
	"snag": "Обломанная вершина (мёртвое)", "trunk": "Ствол", "branch": "Ветви", "leaf": "Листья",
	"count": "Ветвей на м", "whorl": "В мутовке (0 — спираль)", "whorl_step": "Между мутовками, м",
	"rotate": "Спираль, °", "angle_end": "Угол у вершины, °", "angle_var": "Разброс угла, °",
	"length": "Длина (доля)", "length_var": "Разброс длины", "curve": "Изгиб, ° (+ вверх)", "curve_var": "Разброс изгиба",
	"droop": "Плакучесть", "stiffness": "Жёсткость", "tortuosity": "Извилистость (изломы)",
	"lobes": "Лопастей (дуб)", "lobe_depth": "Глубина вырезов", "leaflets": "Листочков (пальчатый)",
	"sprites": "Свои картинки", "use_sprites": "Использовать картинки",
	"evergreen": "Вечнозелёное", "leaf_out": "Распускание (начало, полный лист)", "autumn": "Осенний цвет (с, по)",
	"leaf_fall": "Листопад (с, по)", "color_autumn": "Осенью", "color_spring": "Молодой лист",
	"window": "Сроки (начало, полное, спад, конец)", "spread": "Разброс сроков", "petals": "Лепестков",
	"center": "Середина", "color_faded": "Отцветший", "hang": "Плодоножка, м", "color_unripe": "Незрелый",
	"color_ripe": "Спелый", "color_cup": "Бок / плюска", "blush": "Румянец", "age": "С возраста",
	"hollow": "Дупло (вероятность у старого)", "hollow_size": "Ширина дупла (доля окружности)",
	"moss": "Мох", "moss_color": "Цвет мха", "stems": "Стволов от земли", "mutation": "Мутация (вероятность)",
	"young_color": "Молодая кора", "young_radius": "Молодая до / старая с радиуса, м", "inner_color": "Под корой (луб)",
	"wood_color": "Волокна древесины", "root": "Корни (обнажённые)",
	"sharp": "Резкость изгиба (0 — плавно, 1 — колено)", "flow_scale": "Поле стока: ячейка (доля высоты)",
	"flow": "Изгиб по полю стока",
	"veins": "Жилки (по стоку)", "vein_slope": "Жилки: уклон к средней", "vein_noise": "Жилки: неровность",
	"vein_detail": "Жилки: мелкая сеть", "vein_pairs": "Жилки: пар боковых (0 — по форме)", "vein_angle": "Жилки: угол, °",
}
## Земля в просмотре: ровно, склон, край оврага (корни ложатся по ней, у обрыва — свисают).
const GROUNDS := ["ровно", "склон 25°", "край оврага", "берег (размыто)"]
## Препятствие в просмотре: арка (ствол уходит под потолок и выходит вбок), ограда (прутья врастают), люк (корни
## обходят, комель наплывает), велосипед (рама врастает).
const OBSTACLES := ["нет", "арка", "ограда", "люк", "велосипед"]
## Подписи полей, у которых в группах разный смысл.
const NAMES_IN := {
	# 28.11: травы — кустик геометрией и карточками (TerraGrassCards)
	"herb": {"blades": "Травинок в кустике", "len": "Длина травинки, м", "len_var": "Разброс длины", "width": "Ширина травинки, м",
		"tilt": "Наклон, °", "tilt_var": "Разброс наклона", "curve": "Изгиб, °", "droop": "Поникание", "twist": "Скручивание, °",
		"spread": "Разброс оснований, м", "stems": "Стеблей", "stem_h": "Высота стебля, м", "stem_var": "Разброс высоты стебля",
		"stem_r": "Радиус стебля, м", "stem_tilt": "Наклон стебля, °"},
	"card": {"count": "Карточек в кустике (LOD 0)", "width": "Ширина карточки, м", "height_k": "Высота карточки к высоте вида",
		"spread": "Разброс оснований, м", "blades": "Травинок на карточке", "style": "Рисунок (0 трава, 1 зонтик)",
		"lean": "Наклон карточки", "height_var": "Разброс высоты", "wind": "Ветер, м"},
	"flowers": {"size": "Размер соцветия, м", "density": "На м побега", "cluster": "Цветков в соцветии", "color": "Лепестки",
		"start": "С доли побега", "up": "Направление (1 вверх, −1 вниз)"},
	"fruits": {"size": "Диаметр, м", "density": "На м побега", "aspect": "Высота / диаметр", "start": "С доли побега"},
	"roots": {"count": "Главных корней", "length": "Длина (доля высоты)", "radius": "Толщина (доля ствола)",
		"depth": "Уходят вглубь, м", "surface": "Доля стелющихся", "peek": "Выглядывают из земли",
		"branch": "Боковых на м", "sinuous": "Извилистость", "exposure": "Обнажены (эрозия, тропа)",
		"tap": "Стержневой (доля высоты)", "flow": "Вниз по стоку (склон)", "merge": "Сливаются в жгуты"},
}

var _pick: OptionButton
var _name: LineEdit
var _form: VBoxContainer
var _status: Label
var _age: HSlider
var _age_l: Label
var _vit: HSlider
var _vit_l: Label
var _seed: SpinBox
var _season: HSlider
var _death: OptionButton
var _ground_pick: OptionButton
var _ground_mi: MeshInstance3D
var _flat: MeshInstance3D
# проверка контакта прямо в просмотре (своя простая физика: в редакторе физический сервер не идёт)
var _balls := []            # [{mi, p: Vector3, v: Vector3, r}]
var _probe: MeshInstance3D  # шар сквозь крону
var _probe_on := false
var _probe_t := 0.0
var _caps := []             # капсулы коллизии растения (в его осях)
var _leafgrid := {}         # места крепления листьев по ячейкам 0.5 м — листва держит мяч (тонкие побеги)
var _phys_l: Label
var _mut: OptionButton
var _obst: OptionButton
var _obst_root: Node3D
var _season_l: Label
var _file_dlg: EditorFileDialog
var _sprite_target: Array
var _lod: OptionButton
var _anim := {}
var _view: SubViewportContainer
var _vp: SubViewport
var _cam: Camera3D
var _plant: TerraPlant
var _human: MeshInstance3D
var _yaw := 0.6
var _pitch := 0.12
var _dist := 30.0
var _th := 0.45
var _drag := 0
var _spec := {}
var _base_id := "pine"
var _timer: Timer
var _bark_ids := []


func _ready() -> void:
	split_offset = 420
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
	row.add_child(_btn("Сохранить породу", save_breed, "В res://presets/my_plants.json — наследник выбранного вида, только отличия"))
	lv.add_child(row)
	lv.add_child(_btn("Запечь", bake, "res://plants/<вид>/<состояние>/: LOD 0–2, материалы, текстуры, plant.tscn"))
	_section(lv, "Проверка контакта (просмотр)")
	var pr := HBoxContainer.new()
	lv.add_child(pr)
	pr.add_child(_btn("Бросить мяч", func(): throw_ball(), "Мяч по дуге в крону: бьётся о ветви, ложится на них, раздвигает листья"))
	pr.add_child(_btn("Бросить 5", throw_five, ""))
	pr.add_child(_btn("Убрать мячи", clear_balls, ""))
	var pb := CheckBox.new()
	pb.text = "Шар сквозь крону"
	pb.toggled.connect(func(on: bool):
		_probe_on = on
		set_process(true)
		if _probe != null:
			_probe.visible = on)
	pr.add_child(pb)
	_phys_l = Label.new()
	lv.add_child(_phys_l)
	_section(lv, "Состояние")
	var g := GridContainer.new()
	g.columns = 2
	lv.add_child(g)
	_static_label(g, "Возраст")
	_age = _slider(g, 0.0, 1.0, 0.7, func(_v): _changed())
	_age_l = _value_after(_age, 150)
	_static_label(g, "Жизненность")
	_vit = _slider(g, 0.0, 1.0, 1.0, func(_v): _changed())
	_vit_l = _value_after(_vit, 150)
	var ld := Label.new()
	ld.text = "Как умирает"
	ld.tooltip_text = "Сила — по жизненности: чем ниже, тем сильнее"
	g.add_child(ld)
	_death = OptionButton.new()
	for t in TerraPlantLab.DEATH_NAMES:
		_death.add_item(t)
	_death.item_selected.connect(func(_i): _changed())
	g.add_child(_death)
	var lm := Label.new()
	lm.text = "Мутация"
	g.add_child(lm)
	_mut = OptionButton.new()
	_mut.add_item("по зерну")
	for t in TerraPlantLab.MUTATIONS:
		_mut.add_item(t)
	_mut.item_selected.connect(func(_i): _changed())
	g.add_child(_mut)
	var lo := Label.new()
	lo.text = "Препятствие"
	g.add_child(lo)
	_obst = OptionButton.new()
	for t in OBSTACLES:
		_obst.add_item(t)
	_obst.item_selected.connect(func(_i): _changed())
	g.add_child(_obst)
	var lg := Label.new()
	lg.text = "Земля"
	g.add_child(lg)
	_ground_pick = OptionButton.new()
	for t in GROUNDS:
		_ground_pick.add_item(t)
	_ground_pick.item_selected.connect(func(_i): _changed())
	g.add_child(_ground_pick)
	_static_label(g, "Время года")
	_season = _slider(g, 0.0, 1.0, 0.55, func(_v): _apply_anim())
	_season_l = _value_after(_season, 150)
	var ls := Label.new()
	ls.text = "Зерно"
	g.add_child(ls)
	var sr := HBoxContainer.new()
	_seed = SpinBox.new()
	_seed.max_value = 1e6
	_seed.value = 1
	_seed.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_seed.value_changed.connect(func(_v): _changed())
	sr.add_child(_seed)
	sr.add_child(_btn("🎲", func(): _seed.value = randi() % 100000, "Другое дерево того же вида"))
	g.add_child(sr)
	var ll := Label.new()
	ll.text = "LOD"
	g.add_child(ll)
	_lod = OptionButton.new()
	for t in ["0 — вблизи", "1 — средний", "2 — вдали", "по расстоянию"]:
		_lod.add_item(t)
	_lod.item_selected.connect(func(_i): _apply_lod())
	g.add_child(_lod)
	_section(lv, "Анимация и поверхность коры (без пересборки)")
	var ga := GridContainer.new()
	ga.columns = 2
	lv.add_child(ga)
	for a in [["wind", "Ветер", 0.0, 1.0, 0.25], ["gust", "Порывы", 0.0, 1.0, 0.4], ["wind_dir_deg", "Ветер, °", -180.0, 180.0, 30.0],
			["grow", "Рост", 0.0, 1.0, 1.0], ["bend", "Приминание, рад", 0.0, 1.6, 0.0], ["bend_dir_deg", "… куда, °", -180.0, 180.0, 0.0],
			["break_k", "Слом: высота (доля)", 0.0, 1.0, 0.0], ["break_angle", "Слом: угол, рад", 0.0, 1.8, 0.0],
			["push_k", "Давление у ствола", 0.0, 1.0, 0.0],
			["moss", "Мох (× вида)", 0.0, 3.0, 1.0], ["lichen", "Лишайник", 0.0, 1.0, 0.0],
			["resin_fresh", "Смола свежая", 0.0, 1.0, 0.0], ["resin_old", "Смола засохшая", 0.0, 1.0, 0.0],
			["damage_fresh", "Повреждения свежие", 0.0, 1.0, 0.0], ["damage_old", "Повреждения старые", 0.0, 1.0, 0.0]]:
		var l := Label.new()
		l.text = a[1]
		ga.add_child(l)
		var key: String = a[0]
		_anim[key] = _slider(ga, a[2], a[3], a[4], func(_v): _apply_anim())
	_section(lv, "Признаки вида")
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
	_timer.wait_time = 0.3
	_timer.timeout.connect(_regen)
	add_child(_timer)
	_fill_species()
	for i in _pick.item_count:
		if not _pick.is_item_separator(i):
			_pick.select(i)
			load_species(str(_pick.get_item_metadata(i)))
			break


func _btn(t: String, cb: Callable, tip := "") -> Button:
	var b := Button.new()
	b.text = t
	b.tooltip_text = tip
	b.pressed.connect(cb)
	return b


func _section(parent: Control, t: String) -> void:
	var l := Label.new()
	l.text = t
	l.add_theme_color_override("font_color", Color(0.6, 0.8, 1.0))
	parent.add_child(l)


## Подпись слева — постоянная (не меняется при движении ползунка: правый ряд не сдвигается).
func _static_label(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	parent.add_child(l)
	return l


## Значение ползунка — справа от него, в поле постоянной ширины (текст обрезается, ряд не прыгает): ползунок
## переносится в строку «ползунок | значение» на своё место.
static func _value_after(s: Range, width: float) -> Label:
	var parent := s.get_parent()
	var idx := s.get_index()
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.remove_child(s)
	parent.add_child(row)
	parent.move_child(row, idx)
	row.add_child(s)
	var vl := Label.new()
	vl.custom_minimum_size = Vector2(width, 0)
	vl.clip_text = true
	vl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(vl)
	return vl


func _slider(parent: Control, lo: float, hi: float, v: float, cb: Callable) -> HSlider:
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = (hi - lo) / 200.0
	s.value = v
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.custom_minimum_size = Vector2(140, 0)
	s.value_changed.connect(cb)
	parent.add_child(s)
	return s


func _build_scene() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.ground_bottom_color = Color(0.25, 0.27, 0.2)
	sm.ground_horizon_color = Color(0.55, 0.58, 0.5)
	sky.sky_material = sm
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	e.ssao_enabled = true
	env.environment = e
	_vp.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-38, -35, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 150.0
	_vp.add_child(sun)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(600, 600)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.32, 0.35, 0.23)
	gm.roughness = 1.0
	ground.material_override = gm
	_vp.add_child(ground)
	_flat = ground
	_obst_root = Node3D.new()
	_vp.add_child(_obst_root)
	_ground_mi = MeshInstance3D.new()
	_ground_mi.material_override = gm
	_ground_mi.position.y = 0.002
	_vp.add_child(_ground_mi)
	_human = MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = 0.22
	cm.height = 1.8
	_human.mesh = cm
	var hm := StandardMaterial3D.new()
	hm.albedo_color = Color(0.75, 0.4, 0.25)
	_human.material_override = hm
	_human.position = Vector3(2.5, 0.9, 1.0)
	_vp.add_child(_human)
	_plant = TerraPlant.new()
	_vp.add_child(_plant)
	_cam = Camera3D.new()
	_cam.fov = 40.0
	_cam.far = 2000.0
	_vp.add_child(_cam)
	_cam.current = true
	_place_cam()


# ---------------- проверка контакта ----------------

func _ball_mesh(r: float, col: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = r
	sm.height = r * 2.0
	mi.mesh = sm
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	mi.material_override = m
	_vp.add_child(mi)
	return mi


func throw_ball() -> void:
	if _plant == null:
		return
	var H := maxf(1.0, _plant.height())
	var R := float(_plant.stats.get("crown_radius", 2.0))
	var r := clampf(H * 0.02, 0.15, 0.4)
	var a := randf() * TAU
	var tgt := Vector3(cos(a), 0, sin(a)) * R * randf_range(0.0, 0.5) + Vector3(0, H * randf_range(0.55, 0.85), 0)
	var start := Vector3(sin(_yaw), 0, cos(_yaw)) * (R + 4.0) + Vector3(0, 1.5, 0)
	var g := 9.8
	var apex := maxf(tgt.y, start.y) + 2.0
	var t_up := sqrt(2.0 * (apex - start.y) / g)
	var t_dn := sqrt(2.0 * (apex - tgt.y) / g)
	var v := Vector3(tgt.x - start.x, 0, tgt.z - start.z) / (t_up + t_dn) + Vector3(0, g * t_up, 0)
	var mi := _ball_mesh(r, Color(0.9, 0.25, 0.12))
	mi.position = start
	_balls.append({"mi": mi, "p": start, "v": v, "r": r})
	set_process(true)


func _build_leafgrid() -> void:
	_leafgrid.clear()
	if _plant._lods.is_empty():
		return
	var mesh := (_plant._lods[0] as MeshInstance3D).mesh as ArrayMesh
	if mesh == null:
		return
	for si in mesh.get_surface_count():
		if mesh.surface_get_name(si) != "leaves":
			continue
		var arr := mesh.surface_get_arrays(si)
		var c1 = arr[Mesh.ARRAY_CUSTOM1]
		if not (c1 is PackedFloat32Array):
			continue
		for i in range(0, (c1 as PackedFloat32Array).size(), 16):
			var q := Vector3(c1[i], c1[i + 1], c1[i + 2])
			var k := Vector3i(floori(q.x / 0.5), floori(q.y / 0.5), floori(q.z / 0.5))
			_leafgrid[k] = int(_leafgrid.get(k, 0)) + 1


func _leaf_support(p: Vector3) -> float:
	var k := Vector3i(floori(p.x / 0.5), floori(p.y / 0.5), floori(p.z / 0.5))
	var n := 0
	for dz in range(-1, 2):
		for dy in range(-1, 1):
			for dx in range(-1, 2):
				n += int(_leafgrid.get(k + Vector3i(dx, dy, dz), 0))
	return clampf(float(n) / 40.0, 0.0, 1.0)


func throw_five() -> void:
	for i in 5:
		throw_ball()


func clear_balls() -> void:
	for b in _balls:
		(b["mi"] as Node).queue_free()
	_balls.clear()
	if _plant != null:
		_plant.set_contacts([])


func _process(dt: float) -> void:
	if _plant == null or not is_visible_in_tree():
		return
	dt = minf(dt, 1.0 / 30.0)
	var H := maxf(1.0, _plant.height())
	var spheres := []
	# шар сквозь крону: туда-обратно
	if _probe_on:
		if _probe == null:
			_probe = _ball_mesh(clampf(H * 0.05, 0.3, 1.0), Color(0.85, 0.85, 0.9))
		_probe_t += dt
		var R := float(_plant.stats.get("crown_radius", 2.0))
		_probe.position = Vector3(sin(_probe_t * 0.6) * (R + 1.0), H * (0.55 + 0.08 * sin(_probe_t * 1.1)), 0.3)
		spheres.append(Vector4(_probe.position.x, _probe.position.y, _probe.position.z, (_probe.mesh as SphereMesh).radius + 0.06))
	# мячи: тяжесть, отскок от капсул ствола и ветвей, земля
	for b in _balls:
		var substeps := 4
		for k in substeps:
			var h := dt / substeps
			b["v"] += Vector3(0, -9.8, 0) * h
			# листва и тонкие побеги: густая крона тормозит и держит мяч (на редкой — проваливается)
			var sup := _leaf_support(b["p"])
			if sup > 0.0:
				b["v"] += Vector3(0, 9.8 * sup, 0) * h
				b["v"] *= maxf(0.0, 1.0 - 9.0 * sup * h)
			b["p"] += b["v"] * h
			var p: Vector3 = b["p"]
			var r: float = b["r"]
			for c in _caps:
				var xf: Transform3D = c["xf"]
				var ax := xf.basis.y.normalized()
				var hl := float(c["len"]) * 0.5
				var t := clampf((p - xf.origin).dot(ax), -hl, hl)
				var q := xf.origin + ax * t
				var d := p - q
				var L := d.length()
				var rr := r + float(c["r"])
				if L < rr and L > 1e-5:
					var n := d / L
					p = q + n * rr
					var vn: float = (b["v"] as Vector3).dot(n)
					if vn < 0.0:
						var vt: Vector3 = b["v"] - n * vn
						b["v"] = vt * 0.75 - n * vn * 0.25
			if p.y < r:
				p.y = r
				if b["v"].y < 0.0:
					b["v"] = Vector3(b["v"].x * 0.7, -b["v"].y * 0.3, b["v"].z * 0.7)
			b["p"] = p
		(b["mi"] as Node3D).position = b["p"]
		spheres.append(Vector4(b["p"].x, b["p"].y, b["p"].z, float(b["r"]) + 0.06))
	if spheres.is_empty():
		if not _plant.contacts.is_empty():
			_plant.set_contacts([])
		if not _probe_on:
			set_process(false)
		return
	# в шейдер — 4 ближайших к кроне
	spheres.sort_custom(func(a, b): return a.y > b.y)
	_plant.set_contacts(spheres.slice(0, 4))
	if _phys_l != null:
		_phys_l.text = "Мячей %d, капсул коллизии %d, контактов %d" % [_balls.size(), _caps.size(), mini(4, spheres.size())]


func _place_cam() -> void:
	if _cam == null:
		return
	var H := maxf(1.0, _plant.height() if _plant != null else 10.0)
	var tgt := Vector3(0, H * _th, 0)
	var d := Vector3(sin(_yaw) * cos(_pitch), sin(_pitch), cos(_yaw) * cos(_pitch))
	_cam.position = tgt + d * _dist
	_cam.look_at(tgt)


func _view_input(ev: InputEvent) -> void:
	if ev is InputEventMouseButton:
		var mb := ev as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_dist = maxf(1.0, _dist / 1.12)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_dist = minf(600.0, _dist * 1.12)
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			_drag = 1 if mb.pressed else 0
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			_drag = 2 if mb.pressed else 0
		_place_cam()
	elif ev is InputEventMouseMotion and _drag != 0:
		var mm := ev as InputEventMouseMotion
		if _drag == 1:
			_yaw -= mm.relative.x * 0.008
			_pitch = clampf(_pitch + mm.relative.y * 0.006, -0.2, 1.4)
		else:
			_th = clampf(_th - mm.relative.y * 0.004, 0.0, 1.2)
		_place_cam()


func _fill_species() -> void:
	TerraPlantLab.fill_species_option(_pick)     # по группам: деревья, кусты, цветы, травы, водные
	_bark_ids = []
	for it in TerraPresets.shared().material_list():
		if str(it[0]).begins_with("bark_"):
			_bark_ids.append(it[0])


func load_species(id: String) -> void:
	_base_id = id
	_spec = TerraPlantLab.spec(id)
	for i in _pick.item_count:
		if str(_pick.get_item_metadata(i)) == id:
			_pick.select(i)
	_rebuild_form()
	_plant.species = id
	_regen()
	var H := maxf(2.0, float(_spec.get("growth", {}).get("height", 15.0)) * 0.8)
	_dist = H * 1.9
	_place_cam()


# ---------------- форма признаков ----------------

func _rebuild_form() -> void:
	for c in _form.get_children():
		c.queue_free()
	# F4: изгибы — у всех деревьев и кустов (по умолчанию — как у генератора)
	if str(_spec.get("form", "tree")) != "herb":
		if not (_spec.get("bends") is Dictionary):
			_spec["bends"] = {"sharp": 0.3, "flow_scale": 0.3}
		for b in _spec.get("branches", []):
			if b is Dictionary and not b.has("flow"):
				b["flow"] = 0.0
		var rt = _spec.get("roots")
		if rt is Dictionary and int(rt.get("count", 0)) > 0:
			for kk in ["flow", "merge"]:
				if not rt.has(kk):
					rt[kk] = 0.0
	for gr in GROUPS:
		var key: String = gr[0]
		var d = _spec.get(key)
		if not (d is Dictionary):
			continue
		_section(_form, gr[1])
		var g := GridContainer.new()
		g.columns = 2
		_form.add_child(g)
		if key == "bark" and not d.has("volume"):
			d["volume"] = ""     # V3: поле выбора объёмной коры — у всех видов
		if key == "bark":
			# 28.11: градация цвета коры по стволу (старая внизу → молодая вверху) — поля у всех видов
			for kv in [["tint", "#ffffff"], ["tint_top", "#ffffff"], ["top_from", 0.5], ["top_blend", 0.25], ["tint_base", "#ffffff"], ["base_to", 0.06]]:
				if not d.has(kv[0]):
					d[kv[0]] = kv[1]
		if key == "foliage" and str(d.get("type", "leaf")) != "none":
			# V6 / V7 / V8: вид листвы — ползунки у всех видов (по умолчанию — как у генератора)
			var needle := str(d.get("type", "leaf")) == "needle"
			for kk in TerraPlantLab.LEAF_LOOK:
				if not d.has(kk) and not (needle and kk in ["spots", "dry_edges", "chewed"]):
					d[kk] = TerraPlantLab.LEAF_LOOK[kk] if not (needle and kk == "hue_var") else 0.015
			if not d.has("leaf_bump"):
				d["leaf_bump"] = 0.7
			if needle and not d.has("needle_radial"):
				d["needle_radial"] = 0.7
			if not needle and not d.has("fold"):
				d["fold"] = 0.12
			if not needle and str(d.get("type", "leaf")) == "leaf" and (d.get("sprites", []) as Array).is_empty():
				# F3: жилки по стоку — у всех листьев (по умолчанию — как у генератора)
				for kv in [["veins", 0.7], ["vein_pairs", 0], ["vein_angle", 50.0], ["vein_detail", 0.5]]:
					if not d.has(kv[0]):
						d[kv[0]] = kv[1]
		for k in d:
			_field(g, d, k, key)
	var br = _spec.get("branches", [])
	if br is Array:
		for i in br.size():
			if not (br[i] is Dictionary):
				continue
			_section(_form, "Ветви, уровень %d" % (i + 1))
			var g2 := GridContainer.new()
			g2.columns = 2
			_form.add_child(g2)
			for k in br[i]:
				if k != "id":
					_field(g2, br[i], k, "branch")


func _field(g: GridContainer, d: Dictionary, k: String, group: String) -> void:
	var l := Label.new()
	l.text = str(NAMES_IN.get(group, {}).get(k, NAMES.get(k if not (group == "foliage" and k == "levels") else "levels_f", k)))
	l.tooltip_text = k
	g.add_child(l)
	var v = d[k]
	if group == "crown" and (k == "shape" or k == "shape_young"):
		var ob := OptionButton.new()
		for i in TerraPlantLab.SHAPES.size():
			ob.add_item(TerraPlantLab.SHAPES[i])
		ob.select(clampi(int(v), 0, TerraPlantLab.SHAPES.size() - 1))
		ob.item_selected.connect(func(i): d[k] = i; _changed())
		g.add_child(ob)
	elif group == "foliage" and k == "type":
		var ob := OptionButton.new()
		var types := ["leaf", "needle", "none"]
		for t in ["листья", "хвоя", "нет"]:
			ob.add_item(t)
		ob.select(maxi(0, types.find(str(v))))
		ob.item_selected.connect(func(i): d[k] = types[i]; _changed())
		g.add_child(ob)
	elif (group == "flowers" or group == "fruits") and k == "type":
		var ob := OptionButton.new()
		var types: Array = TerraPlantLab.FLOWER_TYPES if group == "flowers" else TerraPlantLab.FRUIT_TYPES
		var names: Array = TerraPlantLab.FLOWER_NAMES if group == "flowers" else TerraPlantLab.FRUIT_NAMES
		for t in names:
			ob.add_item(t)
		ob.select(maxi(0, types.find(str(v))))
		ob.item_selected.connect(func(i): d[k] = types[i]; _changed())
		g.add_child(ob)
	elif k == "sprites":
		g.add_child(_sprite_box(d))
	elif v is bool:
		var cb := CheckBox.new()
		cb.button_pressed = v
		cb.toggled.connect(func(on: bool): d[k] = on; _changed())
		g.add_child(cb)
	elif v is Array and (v as Array).size() in [2, 4] and (v[0] is float or v[0] is int):
		var hb := HBoxContainer.new()
		hb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var arr: Array = v
		for i in arr.size():
			var sb := SpinBox.new()
			sb.step = 0.005
			sb.min_value = -1.0
			sb.max_value = 1.0
			sb.value = float(arr[i])
			sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			sb.custom_minimum_size = Vector2(52, 0)
			sb.tooltip_text = "доля года (%s)" % TerraPlantLab.season_name(float(arr[i]))
			sb.value_changed.connect(func(x: float): arr[i] = x; sb.tooltip_text = "доля года (%s)" % TerraPlantLab.season_name(x); _changed())
			hb.add_child(sb)
		g.add_child(hb)
	elif group == "bark" and k == "volume":
		# V3: объёмная кора (пресет вкладки «Кора»; сохранённый там пресет сразу доходит до деревьев)
		var ob := OptionButton.new()
		ob.tooltip_text = "Объёмная кора — пресет вкладки «Кора» (свой пресет перекрывает встроенный). Нет — тайл лаборатории материалов (поле «material»)."
		ob.add_item("нет (тайл материала)")
		ob.set_item_metadata(0, "")
		for it in TerraVolume.preset_list():
			ob.add_item(str(it[1]))
			ob.set_item_metadata(ob.item_count - 1, str(it[0]))
			if str(it[0]) == str(v):
				ob.select(ob.item_count - 1)
		ob.item_selected.connect(func(i): d[k] = str(ob.get_item_metadata(i)); _changed())
		g.add_child(ob)
	elif group == "bark" and k == "material":
		var ob := OptionButton.new()
		for i in _bark_ids.size():
			ob.add_item(str(_bark_ids[i]))
			if _bark_ids[i] == str(v):
				ob.select(i)
		ob.item_selected.connect(func(i): d[k] = _bark_ids[i]; _changed())
		g.add_child(ob)
	elif v is String and (v as String).begins_with("#"):
		var cp := ColorPickerButton.new()
		cp.color = Color.html(v)
		cp.custom_minimum_size = Vector2(60, 22)
		cp.color_changed.connect(func(c: Color): d[k] = "#" + c.to_html(false); _changed())
		g.add_child(cp)
	elif v is float or v is int:
		var sb := SpinBox.new()
		var f := float(v)
		var integer := k in ["levels", "whorl", "needles", "sprays", "cluster"] or (v is int and absf(f) >= 2.0)
		sb.step = 1.0 if integer else (0.001 if absf(f) < 0.1 else 0.01)
		sb.min_value = -360.0 if k in ["curve", "lean", "angle", "angle_end"] else 0.0
		sb.max_value = 400.0
		sb.value = f
		sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sb.value_changed.connect(func(x: float): d[k] = int(x) if integer else x; _changed())
		g.add_child(sb)
	else:
		var lb := Label.new()
		lb.text = str(v)
		g.add_child(lb)


## Свои картинки (листья, цветы, плоды — PNG с альфой или на однотонном фоне): список, вес, добавить / очистить.
func _sprite_box(d: Dictionary) -> Control:
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var list: Array = d.get("sprites", [])
	d["sprites"] = list
	for i in list.size():
		var it = list[i]
		var hb := HBoxContainer.new()
		var path := str(it.get("path", "")) if it is Dictionary else str(it)
		var img := TerraMaterialLab.sprite_image(path)
		if img != null:
			var tr := TextureRect.new()
			tr.texture = ImageTexture.create_from_image(img)
			tr.custom_minimum_size = Vector2(32, 32)
			tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			hb.add_child(tr)
		var nl := Label.new()
		nl.text = path.get_file()
		nl.tooltip_text = path
		nl.clip_text = true
		nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hb.add_child(nl)
		if it is Dictionary:
			var w := SpinBox.new()
			w.step = 0.1
			w.max_value = 10.0
			w.value = float(it.get("weight", 1.0))
			w.tooltip_text = "Вес (как часто)"
			w.value_changed.connect(func(x: float): it["weight"] = x; _changed())
			hb.add_child(w)
		hb.add_child(_btn("✕", func(): list.remove_at(i); _rebuild_form(); _changed(), "Убрать"))
		box.add_child(hb)
	var row := HBoxContainer.new()
	row.add_child(_btn("Добавить…", func(): _pick_sprites(list), "Картинки деталей для запекания (лист, цветок, плод) — верх картинки — кончик"))
	if not list.is_empty():
		row.add_child(_btn("Очистить", func(): list.clear(); _rebuild_form(); _changed(), "Вернуться к генерации"))
	box.add_child(row)
	return box


func _pick_sprites(list: Array) -> void:
	if not Engine.is_editor_hint():
		return
	if _file_dlg == null:
		_file_dlg = EditorFileDialog.new()
		_file_dlg.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILES
		_file_dlg.access = EditorFileDialog.ACCESS_FILESYSTEM
		_file_dlg.filters = PackedStringArray(["*.png, *.webp, *.jpg, *.jpeg, *.tga ; Картинки"])
		_file_dlg.files_selected.connect(func(paths: PackedStringArray):
			for pth in paths:
				var lp := ProjectSettings.localize_path(pth)
				_sprite_target.append({"path": lp, "weight": 1.0})
			_rebuild_form()
			_changed())
		add_child(_file_dlg)
	_sprite_target = list
	_file_dlg.popup_file_dialog()


func _changed() -> void:
	_age_l.text = "%.2f — %s" % [_age.value, TerraPlantLab.age_name(_age.value)]
	_vit_l.text = "%.2f — %s" % [_vit.value, TerraPlantLab.state_name(_vit.value)]
	if _timer != null:
		_timer.start()


func _regen() -> void:
	if _plant == null:
		return
	_age_l.text = "%.2f — %s" % [_age.value, TerraPlantLab.age_name(_age.value)]
	_vit_l.text = "%.2f — %s" % [_vit.value, TerraPlantLab.state_name(_vit.value)]
	var t0 := Time.get_ticks_msec()
	_plant.force_lod = _lod.selected if _lod.selected < 3 else -1
	_plant.age = _age.value
	_plant.vitality = _vit.value
	_plant.seed = int(_seed.value)
	_plant.spec_override = _spec.duplicate(true)
	_plant.death = _death.selected
	_plant.mutation = _mut.selected - 1
	var obs := preview_obstacles(_obst.selected, float(_plant.stats.get("trunk_radius", 0.3)) if _plant != null else 0.3)
	_plant.obstacle_override = obs
	for c in _obst_root.get_children():
		c.queue_free()
	for o in obs:
		_obst_root.add_child(obstacle_mesh(o))
	var gr := preview_ground(_ground_pick.selected, float(_spec.get("growth", {}).get("height", 15.0)))
	_plant.ground_override = gr
	_ground_mi.mesh = ground_mesh(gr)
	_flat.visible = gr.is_empty()
	_plant.rebuild()
	_caps = _plant.collision_capsules(0.012)
	_build_leafgrid()
	_apply_anim()
	_place_cam()
	_human.position = Vector3(maxf(1.5, float(_plant.stats.get("crown_radius", 2.0)) * 0.5 + 1.0), 0.9, 1.5)
	var st := _plant.stats
	var org := ""
	if int(st.get("flowers", 0)) > 0 or int(st.get("fruits", 0)) > 0:
		org = ", соцветий %d, плодов %d" % [int(st.get("flowers", 0)), int(st.get("fruits", 0))]
	if int(st.get("hollows", 0)) > 0:
		org += ", дупел %d" % int(st["hollows"])
	if int(st.get("fungi", 0)) > 0:
		org += ", трутовиков %d" % int(st["fungi"])
	if int(st.get("mutation", 0)) > 0:
		org += ", мутация: " + str(TerraPlantLab.MUTATIONS[clampi(int(st["mutation"]), 0, TerraPlantLab.MUTATIONS.size() - 1)])
	if int(st.get("engulfed", 0)) > 0:
		org += ", вросло предметов %d" % int(st["engulfed"])
	if int(st.get("deflected", 0)) > 0:
		org += ", обходов препятствий %d" % int(st["deflected"])
	if int(st.get("roots", 0)) > 0:
		org += ", корней %d (над землёй %.1f м)" % [int(st["roots"]), float(st.get("roots_exposed", 0.0))]
	_status.text = "%s — %s, %s. Высота %.1f м, начало кроны %.1f м, радиус кроны %.1f м, ствол Ø %.0f см. Побеги по уровням %s, карточек листвы %d, сухих ветвей %d%s%s. Треугольников %d (LOD %s), %d мс." % [
		str(_spec.get("name", _base_id)), TerraPlantLab.age_name(_age.value), TerraPlantLab.state_name(_vit.value),
		float(st.get("height", 0)), float(st.get("crown_base", 0)), float(st.get("crown_radius", 0)),
		float(st.get("trunk_radius", 0)) * 200.0, str(st.get("stems", [])), int(st.get("leaves", 0)), int(st.get("dead", 0)),
		", вершина обломана" if st.get("snag", false) else "", org, int(st.get("tris", 0)),
		str(_lod.selected) if _lod.selected < 3 else "0–2", Time.get_ticks_msec() - t0]


func _apply_lod() -> void:
	_regen()


func _apply_anim() -> void:
	if _plant == null:
		return
	_plant.season = _season.value
	_season_l.text = "%s" % TerraPlantLab.season_name(_season.value)
	_plant.wind = _anim["wind"].value
	_plant.gust = _anim["gust"].value
	_plant.wind_dir_deg = _anim["wind_dir_deg"].value
	_plant.grow = _anim["grow"].value
	_plant.bend = _anim["bend"].value
	_plant.bend_dir_deg = _anim["bend_dir_deg"].value
	_plant.break_height = _anim["break_k"].value * _plant.height()
	_plant.break_angle = _anim["break_angle"].value
	_plant.break_dir_deg = _anim["bend_dir_deg"].value
	var pk: float = _anim["push_k"].value
	_plant.push = Vector4(0.6, _plant.height() * 0.35, 0.0, maxf(1.0, _plant.height() * 0.5))
	_plant.push_k = pk
	for k in ["moss", "lichen", "resin_fresh", "resin_old", "damage_fresh", "damage_old"]:
		_plant.set(k, _anim[k].value)


# ---------------- земля просмотра ----------------

## Высота земли просмотра (в осях растения): 1 — склон, 2 — обрыв оврага в 1.2 м от ствола, 3 — размытый берег.
static func ground_y(kind: int, x: float, z: float) -> float:
	match kind:
		1:
			return -tan(deg_to_rad(25.0)) * x
		2:
			var e := 1.2 + 0.25 * sin(z * 0.9)
			return -4.5 * smoothstep(e, e + 1.4, x) - 0.25 * smoothstep(e + 1.4, e + 6.0, x)
		3:
			var e := 0.6 + 0.2 * sin(z * 1.3)
			return -1.6 * smoothstep(e, e + 0.6, x)
	return 0.0


static func preview_ground(kind: int, H: float) -> Dictionary:
	if kind <= 0:
		return {}
	var N := 33
	var size := clampf(H * 0.9 + 4.0, 8.0, 40.0)
	var h := PackedFloat32Array()
	h.resize(N * N)
	for iz in N:
		for ix in N:
			h[iz * N + ix] = ground_y(kind, (float(ix) / (N - 1) - 0.5) * size, (float(iz) / (N - 1) - 0.5) * size)
	return {"n": N, "size": size, "h": h}


## Сетка земли по сетке высот (лицом вверх); пусто — нет.
static func ground_mesh(g: Dictionary) -> Mesh:
	if g.is_empty():
		return null
	var N: int = g["n"]
	var size: float = g["size"]
	var h: PackedFloat32Array = g["h"]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for iz in N:
		for ix in N:
			st.add_vertex(Vector3((float(ix) / (N - 1) - 0.5) * size, h[iz * N + ix], (float(iz) / (N - 1) - 0.5) * size))
	for iz in N - 1:
		for ix in N - 1:
			var a := iz * N + ix
			st.add_index(a)
			st.add_index(a + 1)
			st.add_index(a + N)
			st.add_index(a + 1)
			st.add_index(a + N + 1)
			st.add_index(a + N)
	st.generate_normals()
	return st.commit()


# ---------------- препятствия просмотра ----------------

static func _box(c: Vector3, half: Vector3, mode := 0) -> Dictionary:
	return {"center": c, "axes": [Vector3.RIGHT, Vector3.UP, Vector3.BACK], "half": half, "mode": mode}


## Препятствия просмотра (в осях растения); R — радиус ствола у земли (ограда и рама — по краю ствола: врастают
## наполовину, торчат с обеих сторон).
static func preview_obstacles(kind: int, R := 0.3) -> Array:
	var out := []
	match kind:
		1:
			# арка: потолок над стволом (ствол — у края), опоры по бокам
			out.append(_box(Vector3(0.9, 2.4, 0.0), Vector3(2.2, 0.15, 2.0), 1))
			out.append(_box(Vector3(-1.15, 1.2, 0.0), Vector3(0.15, 1.2, 2.0), 1))
			out.append(_box(Vector3(2.95, 1.2, 0.0), Vector3(0.15, 1.2, 2.0), 1))
		2:
			# ограда по передней кромке ствола: прутья и перекладины уходят в кору
			var z := R * 0.6
			var w := R + 0.8
			var n := int(w * 2.0 / 0.14) + 1
			for i in n:
				out.append(_box(Vector3(-w + i * 0.14, 0.95, z), Vector3(0.012, 0.95, 0.012), 2))
			out.append(_box(Vector3(0.0, 0.45, z), Vector3(w, 0.015, 0.015), 2))
			out.append(_box(Vector3(0.0, 1.7, z), Vector3(w, 0.015, 0.015), 2))
		3:
			# люк у комля: корни обходят
			out.append(_box(Vector3(R + 0.45, 0.06, 0.0), Vector3(0.38, 0.07, 0.38), 1))
		4:
			# велосипед прислонили, ствол оброс: рама сквозь кромку ствола, колёса и руль снаружи
			var z := R * 0.5
			out.append(_box(Vector3(0.0, 1.1, z), Vector3(R + 0.45, 0.018, 0.018), 2))
			out.append(_box(Vector3(R * 0.3, 0.85, z), Vector3(0.018, 0.3, 0.018), 2))
			out.append(_box(Vector3(-R - 0.3, 1.3, z), Vector3(0.018, 0.018, 0.25), 2))
			out.append(_box(Vector3(R + 0.35, 0.45, z + 0.05), Vector3(0.3, 0.3, 0.02), 1))
	return out


static func obstacle_mesh(o: Dictionary) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = (o["half"] as Vector3) * 2.0
	mi.mesh = bm
	var ax: Array = o["axes"]
	mi.transform = Transform3D(Basis(ax[0], ax[1], ax[2]), o["center"])
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.45, 0.6, 0.62) if int(o.get("mode", 0)) == 2 else Color(0.62, 0.6, 0.55)
	m.metallic = 0.5 if int(o.get("mode", 0)) == 2 else 0.0
	mi.material_override = m
	return mi


# ---------------- сохранение и запекание ----------------

## Отличия cur от base (словари — по ключам, списки словарей с id — по id).
static func diff(base: Variant, cur: Variant) -> Variant:
	if base is Dictionary and cur is Dictionary:
		var out := {}
		for k in cur:
			if k == "extends":
				continue
			if not (base as Dictionary).has(k):
				out[k] = cur[k]
				continue
			var d = diff(base[k], cur[k])
			if d != null:
				out[k] = d
		return out if not out.is_empty() else null
	if base is Array and cur is Array and not (cur as Array).is_empty() and cur[0] is Dictionary and (cur[0] as Dictionary).has("id"):
		var out := []
		for item in cur:
			var b = null
			for x in base:
				if x is Dictionary and str(x.get("id", "")) == str(item.get("id", "")):
					b = x
			if b == null:
				out.append(item)
			else:
				var d = diff(b, item)
				if d != null:
					d["id"] = item["id"]
					out.append(d)
		return out if not out.is_empty() else null
	if base is float or base is int:
		return null if (cur is float or cur is int) and absf(float(base) - float(cur)) < 1e-6 else cur
	return null if base == cur else cur


func save_breed() -> void:
	var id := _name.text.strip_edges()
	if id == "" or not id.is_valid_ascii_identifier():
		_status.text = "Задайте id породы латиницей (например pine_dune)."
		return
	var base := TerraPlantLab.spec(_base_id)
	var d = diff(base, _spec)
	var entry: Dictionary = d if d is Dictionary else {}
	entry["extends"] = _base_id
	entry["name"] = str(_spec.get("name", id)) + (" (своя)" if not entry.has("name") else "")
	var data := {"format": "terra-presets", "kind": "plants", "version": 1, "presets": {}}
	if FileAccess.file_exists(USER_FILE):
		var j = JSON.parse_string(FileAccess.get_file_as_string(USER_FILE))
		if j is Dictionary and j.get("kind", "") == "plants":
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


func bake() -> void:
	var id := _base_id
	var dir := "res://plants/%s/%s_%s_%d" % [id, TerraPlantLab.age_name(_age.value).replace(" ", "_"),
		TerraPlantLab.state_name(_vit.value).replace(" ", "_"), int(_seed.value)]
	var t0 := Time.get_ticks_msec()
	var e := TerraPlant.bake(id, _age.value, _vit.value, int(_seed.value), dir, _spec, _death.selected)
	if Engine.is_editor_hint():
		EditorInterface.get_resource_filesystem().scan()
	_status.text = "Запечено в %s: %s, %d мс. Сцена — plant.tscn (TerraPlant с запечёнными LOD)." % [dir, error_string(e),
		Time.get_ticks_msec() - t0]
