@tool
extends VBoxContainer
## Вкладка «Эрозия» панели Terra (T3): участок вокруг курсора или камеры считается в фоне (TerraErosionJob) и ложится
## одним действием отмены. Модели: вода и наносы (трубы, Mei 2007), горы по стоку (поднятие → хребты, пласты),
## дюны (Вернер), ледники, снег, разлом, вулкан. Перенесено из старой terra_dock.gd (_build_erosion_ui, _erode,
## poll_erosion) без микрорельефа по зонам и карста с пещерами (нужны зоны и воксели — вернутся своими этапами).
## Кисти эрозии (русла, осыпь, хребты, река) — во вкладке «Кисть».

const MODELS := ["pipes", "stream_power", "dunes", "glacier", "snow", "fault", "volcano"]
const MODEL_NAMES := ["вода и наносы (трубы)", "горы по стоку (поднятие → хребты)", "дюны (ветер и песок)",
	"ледники (троги, кары, морены)", "снег (сход, наметание, карнизы)", "разлом (сброс, сдвиг, грабен …)",
	"вулкан (конус, кальдера, лава)"]
const FAULT_TYPES := ["normal", "reverse", "strike", "graben", "horst", "rift"]
const VOLCANO_TYPES := ["strato", "shield", "cinder", "caldera"]
## Типичные размеры по типу (old): высота, радиус основания, кратер r/глубина, кальдера r/глубина, предел текучести лавы.
const VOLCANO_PRESETS := {
	"strato": {"height": 1800.0, "radius": 7000.0, "crater_r": 300.0, "crater_d": 150.0, "caldera_r": 0.0,
		"caldera_d": 0.0, "lava_yield": 8.0},
	"shield": {"height": 1200.0, "radius": 20000.0, "crater_r": 1200.0, "crater_d": 120.0, "caldera_r": 0.0,
		"caldera_d": 0.0, "lava_yield": 1.5},
	"cinder": {"height": 150.0, "radius": 450.0, "crater_r": 100.0, "crater_d": 50.0, "caldera_r": 0.0,
		"caldera_d": 0.0, "lava_yield": 3.0},
	"caldera": {"height": 1500.0, "radius": 9000.0, "crater_r": 0.0, "crater_d": 0.0, "caldera_r": 2500.0,
		"caldera_d": 500.0, "lava_yield": 6.0},
}

var plugin: EditorPlugin
var dock: Control

var _model: OptionButton
var _level: SpinBox
var _seed: SpinBox
var _e := {}
var _groups := {}                    ## модель → Array[Control] (строки модели)
var _env: OptionButton
var _strata: OptionButton
var _dune: OptionButton
var _keep_ice: CheckBox
var _snow_height: CheckBox
var _fault: OptionButton
var _fault_side: CheckBox
var _volcano: OptionButton
var _status: Label
var _job: TerraErosionJob = null
var _job_terrain: TerraTerrain = null
var _gpu: Object = null                  ## TerraGpuErosion / TerraGpuStreamPower: окно области, считается кадрами
var _gpu_name := ""
var _gpu_frames := 0
var _gpu_mx := 0.0
var _gpu_per_frame := 25                 ## шагов за кадр (дюны — свипов)
var _gpu_apply_every := 1                ## горы по стоку: нормировка по всему окну — запись в тайлы реже
var _gpu_left := 0
var _gpu_t0 := 0
## Шагов модели «вода и наносы» за кадр на видеокарте (с записью в тайлы — рельеф меняется на глазах).
var gpu_steps_per_frame := 25


func _init() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var hint := Label.new()
	hint.text = "Выделите область пером, выберите модель — «Размыть область»: меняется только внутри контура (плавный край), Ctrl+Z — отмена. Вода и наносы — на видеокарте, рельеф меняется на глазах; остальные модели считаются в фоне. Крупные модели (горы по стоку, ледники) — уровень 3–5; вода и наносы — уровень 0–2."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.modulate = Color(1, 1, 1, 0.6)
	hint.custom_minimum_size.x = 100
	add_child(hint)
	var g := GridContainer.new()
	g.columns = 2
	g.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_label(g, "Модель")
	_model = OptionButton.new()
	_model.fit_to_longest_item = false
	_model.clip_text = true
	for nm in MODEL_NAMES:
		_model.add_item(nm)
	_model.item_selected.connect(func(_i): _rows())
	g.add_child(_model)
	_level = _spin(g, "Уровень (шаг 2^ур м)", 0, 8, 1, 1)
	_seed = _spin(g, "Зерно", 1, 1000000, 1, 1)
	_e["iterations"] = _slider(g, "Итераций", 10.0, 3000.0, 400.0, 10.0)

	var c0 := g.get_child_count()
	_e["rain"] = _slider(g, "Дождь, м/шаг", 0.001, 0.05, 0.012, 0.001)
	_e["capacity"] = _slider(g, "Ёмкость переноса", 0.02, 3.0, 0.4, 0.01)
	_e["dissolve"] = _slider(g, "Размыв", 0.01, 1.0, 0.3, 0.01)
	_e["deposit"] = _slider(g, "Осаждение", 0.01, 1.0, 0.3, 0.01)
	_e["max_erode"] = _slider(g, "Предел размыва, м/шаг", 0.005, 0.5, 0.05, 0.005)
	_e["thermal_rate"] = _slider(g, "Осыпание", 0.0, 1.0, 0.15, 0.01)
	_group("pipes", g, c0)

	c0 = g.get_child_count()
	_label(g, "Огибающая (к рельефу)")
	_env = OptionButton.new()
	_env.fit_to_longest_item = false
	_env.clip_text = true
	for nm in ["нет — только рельеф участка", "купол — массив", "гряда — хребет", "плато — столовые горы, каньоны"]:
		_env.add_item(nm)
	_env.tooltip_text = "Прибавить к рельефу участка поднятие: купол (массив с радиальными долинами) или гряду (хребет с отрогами)."
	g.add_child(_env)
	_e["env_height"] = _slider(g, "Огибающая: высота, м", 100.0, 6000.0, 1500.0, 50.0)
	_e["env_angle"] = _slider(g, "Огибающая: направление гряды, °", -90.0, 90.0, 30.0, 1.0)
	_e["env_width"] = _slider(g, "Огибающая: ширина (доля участка)", 0.05, 0.6, 0.25, 0.01)
	_e["env_length"] = _slider(g, "Огибающая: длина гряды (доля)", 0.2, 1.0, 0.8, 0.05)
	_e["maturity"] = _slider(g, "Зрелость (молодые — старые)", 0.05, 2.0, 0.7, 0.05)
	_e["uplift"] = _slider(g, "Поднятие продолжается (доля)", 0.0, 1.0, 1.0, 0.05)
	_label(g, "Породы (пласты)")
	_strata = OptionButton.new()
	_strata.fit_to_longest_item = false
	_strata.clip_text = true
	for id in TerraErosionJob.STRATA_IDS:
		_strata.add_item(TerraErosionJob.STRATA_PRESETS[id]["name"])
	_strata.tooltip_text = "Пласты разной твёрдости: твёрдые держат обрыв (карнизы, столовые горы, ступени каньона), мягкие осыпаются."
	_strata.item_selected.connect(_strata_preset)
	g.add_child(_strata)
	_e["st_thick"] = _slider(g, "Пласты: толщина ×", 0.2, 5.0, 1.0, 0.05)
	_e["st_dip"] = _slider(g, "Пласты: наклон, °", 0.0, 45.0, 0.0, 0.5)
	_e["st_dir"] = _slider(g, "Пласты: направление наклона, °", -180.0, 180.0, 0.0, 1.0)
	_e["st_warp"] = _slider(g, "Пласты: изгиб (складки), м", 0.0, 1000.0, 0.0, 10.0)
	_e["st_offset"] = _slider(g, "Пласты: сдвиг по высоте, м", 0.0, 500.0, 0.0, 1.0)
	_e["smooth"] = _slider(g, "Сглаженность склонов", 0.0, 1.5, 0.45, 0.05)
	_e["m"] = _slider(g, "Вогнутость русел", 0.3, 0.7, 0.45, 0.01)
	_e["gamma"] = _slider(g, "Резкость огибающей", 0.3, 3.0, 1.0, 0.05)
	_e["height_k"] = _slider(g, "Высота гор, × исходной", 0.2, 3.0, 1.0, 0.05)
	_e["rough"] = _slider(g, "Ветвистость (шероховатость)", 0.0, 0.2, 0.03, 0.005)
	_e["wander"] = _slider(g, "Разброс стока", 0.0, 1.0, 1.0, 0.05)
	_group("stream_power", g, c0)

	c0 = g.get_child_count()
	_label(g, "Дюны: вид (ветер)")
	_dune = OptionButton.new()
	_dune.fit_to_longest_item = false
	_dune.clip_text = true
	for nm in ["барханы — один ветер, мало песка", "поперечные гряды — один ветер, много песка",
			"продольные (сейфы) — два ветра под углом", "звёздчатые — ветер со всех сторон"]:
		_dune.add_item(nm)
	_dune.item_selected.connect(_dune_preset)
	g.add_child(_dune)
	_e["dune_dir"] = _slider(g, "Дюны: ветер дует на, °", -180.0, 180.0, 0.0, 1.0)
	_e["dune_sand"] = _slider(g, "Дюны: песка (слой), м", 0.1, 60.0, 8.0, 0.1)
	_e["dune_jump"] = _slider(g, "Дюны: прыжок песка, клеток", 1.0, 10.0, 2.0, 0.5)
	_e["dune_star"] = _slider(g, "Звёздчатые: шаг между, м", 100.0, 3000.0, 700.0, 10.0)
	_group("dunes", g, c0)

	c0 = g.get_child_count()
	_e["gl_ela"] = _slider(g, "Ледник: граница питания (доля перепада)", 0.1, 0.95, 0.55, 0.01)
	_e["gl_depth"] = _slider(g, "Ледник: глубина трогов, м", 10.0, 1000.0, 250.0, 5.0)
	_e["gl_cirque"] = _slider(g, "Ледник: кары (подрезание стенок)", 0.0, 1.0, 0.5, 0.05)
	_e["gl_moraine"] = _slider(g, "Ледник: морены (доля размытого)", 0.0, 1.0, 0.2, 0.05)
	_label(g, "Ледник: лёд")
	_keep_ice = CheckBox.new()
	_keep_ice.text = "оставить лёд (иначе — после ухода ледника)"
	g.add_child(_keep_ice)
	_group("glacier", g, c0)

	c0 = g.get_child_count()
	_e["sn_line"] = _slider(g, "Снег: снеговая линия, м", -500.0, 8000.0, 1800.0, 10.0)
	_e["sn_grad"] = _slider(g, "Снег: прирост, м на 100 м выше", 0.05, 3.0, 0.6, 0.05)
	_e["sn_max"] = _slider(g, "Снег: наибольшая толщина, м", 0.2, 20.0, 6.0, 0.1)
	_e["sn_shed"] = _slider(g, "Снег: держится до уклона, °", 35.0, 75.0, 50.0, 1.0)
	_e["sn_wind"] = _slider(g, "Снег: ветер дует на, °", -180.0, 180.0, 0.0, 1.0)
	_e["sn_drift"] = _slider(g, "Снег: перенос ветром", 0.0, 1.0, 0.6, 0.05)
	_e["sn_cornice"] = _slider(g, "Снег: карнизы, м", 0.0, 8.0, 1.5, 0.1)
	_e["sn_full"] = _slider(g, "Снег: сплошной покров с глубины, м", 0.05, 2.0, 0.4, 0.05)
	_label(g, "Снег: высота")
	_snow_height = CheckBox.new()
	_snow_height.text = "толщу — в рельеф (сугробы, карнизы)"
	_snow_height.button_pressed = true
	g.add_child(_snow_height)
	_group("snow", g, c0)

	c0 = g.get_child_count()
	_label(g, "Разлом: тип")
	_fault = OptionButton.new()
	_fault.fit_to_longest_item = false
	_fault.clip_text = true
	for nm in ["сброс — крыло опущено, блок наклонён", "взброс / надвиг — крыло поднято", "сдвиг — крылья вдоль линии",
			"грабен — полоса опущена", "горст — полоса поднята", "рифт — грабен с плечами"]:
		_fault.add_item(nm)
	g.add_child(_fault)
	_e["ft_angle"] = _slider(g, "Разлом: направление, °", -180.0, 180.0, 0.0, 1.0)
	_e["ft_length"] = _slider(g, "Разлом: длина, м", 100.0, 60000.0, 4000.0, 50.0)
	_e["ft_bend"] = _slider(g, "Разлом: изгиб, м", -5000.0, 5000.0, 0.0, 10.0)
	_e["ft_throw"] = _slider(g, "Разлом: смещение по высоте, м", 0.0, 3000.0, 120.0, 1.0)
	_e["ft_offset"] = _slider(g, "Сдвиг: смещение вдоль, м", 0.0, 10000.0, 400.0, 5.0)
	_e["ft_width"] = _slider(g, "Грабен / горст / рифт: ширина, м", 50.0, 30000.0, 1500.0, 10.0)
	_e["ft_scarp"] = _slider(g, "Уступ: ширина (возраст), м", 2.0, 2000.0, 60.0, 1.0)
	_e["ft_block"] = _slider(g, "Наклон блока: затухание вглубь, м", 100.0, 50000.0, 3000.0, 50.0)
	_e["ft_shoulder"] = _slider(g, "Рифт: плечи (доля)", 0.0, 1.0, 0.3, 0.05)
	_e["ft_trench"] = _slider(g, "Ров ослабленной зоны, м", 0.0, 200.0, 0.0, 0.5)
	_label(g, "Разлом: крыло")
	_fault_side = CheckBox.new()
	_fault_side.text = "другое (по умолчанию — справа по линии)"
	g.add_child(_fault_side)
	_group("fault", g, c0)

	c0 = g.get_child_count()
	_label(g, "Вулкан: тип")
	_volcano = OptionButton.new()
	_volcano.fit_to_longest_item = false
	_volcano.clip_text = true
	for nm in ["стратовулкан — вогнутый конус", "щитовой — широкий пологий купол", "шлаковый конус — прямой, 32°",
			"кальдера — провал вершины"]:
		_volcano.add_item(nm)
	_volcano.item_selected.connect(_volcano_preset)
	g.add_child(_volcano)
	_e["vo_height"] = _slider(g, "Вулкан: высота, м", 10.0, 6000.0, 1800.0, 5.0)
	_e["vo_radius"] = _slider(g, "Вулкан: радиус основания, м", 50.0, 60000.0, 7000.0, 10.0)
	_e["vo_crater_r"] = _slider(g, "Кратер: радиус, м", 0.0, 5000.0, 300.0, 5.0)
	_e["vo_crater_d"] = _slider(g, "Кратер: глубина, м", 0.0, 1000.0, 150.0, 1.0)
	_e["vo_caldera_r"] = _slider(g, "Кальдера: радиус, м", 0.0, 20000.0, 0.0, 10.0)
	_e["vo_caldera_d"] = _slider(g, "Кальдера: глубина, м", 0.0, 2000.0, 0.0, 5.0)
	_e["vo_breach"] = _slider(g, "Прорыв сектора (подкова)", 0.0, 1.0, 0.0, 0.05)
	_e["vo_breach_dir"] = _slider(g, "Прорыв: направление, °", -180.0, 180.0, 0.0, 1.0)
	_e["vo_gullies"] = _slider(g, "Барранкосы (борозды)", 0.0, 1.0, 0.5, 0.05)
	_e["vo_cones"] = _slider(g, "Побочные конусы, шт", 0.0, 40.0, 0.0, 1.0)
	_e["vo_cone_h"] = _slider(g, "Побочные конусы: высота, м", 10.0, 400.0, 80.0, 1.0)
	_e["vo_flows"] = _slider(g, "Лавовые потоки, шт", 0.0, 12.0, 0.0, 1.0)
	_e["vo_volume"] = _slider(g, "Лава: объём потока, млн м³", 0.1, 500.0, 20.0, 0.1)
	_e["vo_yield"] = _slider(g, "Лава: вязкость (толщина потока), м", 0.5, 30.0, 8.0, 0.1)
	_group("volcano", g, c0)

	c0 = g.get_child_count()
	_e["talus_deg"] = _slider(g, "Угол откоса, °", 20.0, 60.0, 40.0, 0.5)
	_groups["talus"] = []
	for i in range(c0, g.get_child_count()):
		_groups["talus"].append(g.get_child(i))
	_e["feather"] = _slider(g, "Плавный край, м", 0.0, 2000.0, 96.0, 1.0)
	add_child(g)
	var row := HBoxContainer.new()
	row.add_child(_button("Размыть область", func(): run_area()))
	row.add_child(_button("Стоп", stop))
	add_child(row)
	_status = Label.new()
	_status.custom_minimum_size.x = 100
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_status)
	_rows()


func _label(g: Control, t: String) -> void:
	var l := Label.new()
	l.text = t
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = 120
	g.add_child(l)


func _spin(g: Control, label: String, lo: float, hi: float, v: float, step: float) -> SpinBox:
	_label(g, label)
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = v
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	g.add_child(s)
	return s


func _slider(g: Control, label: String, lo: float, hi: float, v: float, step: float) -> HSlider:
	_label(g, label)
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
	g.add_child(row)
	return s


func _button(t: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = t
	b.pressed.connect(cb)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return b


func _group(model: String, g: Control, c0: int) -> void:
	var a: Array = []
	for i in range(c0, g.get_child_count()):
		a.append(g.get_child(i))
	_groups[model] = a


func _rows() -> void:
	var m: String = MODELS[_model.selected]
	for k in _groups:
		for n in _groups[k]:
			(n as Control).visible = k == m or (k == "talus" and (m == "pipes" or m == "stream_power"))


func _volcano_preset(i: int) -> void:
	var vp: Dictionary = VOLCANO_PRESETS[VOLCANO_TYPES[i]]
	for k in ["height", "radius", "crater_r", "crater_d", "caldera_r", "caldera_d"]:
		_e["vo_" + k].value = vp[k]
	_e["vo_yield"].value = vp["lava_yield"]


## Вид дюн → песок по шагу сетки уровня и свипы (old).
func _dune_preset(i: int) -> void:
	var sp := pow(2.0, _level.value)
	var t: TerraTerrain = plugin.terrain() if plugin else null
	if t != null and t.world != null:
		sp = t.world.spacing_at(int(_level.value))
	_e["dune_sand"].value = sp * [0.18, 2.0, 1.25, 2.5][i]
	_e["iterations"].value = [1200, 1200, 1500, 10][i]


## Пачка пород → её наклон и изгиб; для плато — размыв без нового поднятия, молодой (old).
func _strata_preset(i: int) -> void:
	var sp: Dictionary = TerraErosionJob.STRATA_PRESETS[TerraErosionJob.STRATA_IDS[i]]
	_e["st_dip"].value = float(sp.get("dip", 0.0))
	_e["st_dir"].value = float(sp.get("dip_dir", 0.0))
	_e["st_warp"].value = float(sp.get("warp", 0.0))
	if i > 0:
		_e["uplift"].value = 0.0
		_e["maturity"].value = 0.2


func _strata_dict() -> Dictionary:
	if _strata.selected <= 0:
		return {}
	var sp: Dictionary = TerraErosionJob.STRATA_PRESETS[TerraErosionJob.STRATA_IDS[_strata.selected]].duplicate(true)
	sp["thick_k"] = _e["st_thick"].value
	sp["dip"] = _e["st_dip"].value
	sp["dip_dir"] = _e["st_dir"].value
	sp["warp"] = _e["st_warp"].value
	sp["warp_scale"] = float(sp.get("warp_scale", 2500.0))
	sp["offset"] = _e["st_offset"].value
	return sp


## Запустить расчёт под выделенной областью (контур пера). Вода и наносы — на видеокарте, если есть.
func run_area() -> Object:
	var t: TerraTerrain = plugin.terrain() if plugin else null
	if t == null or t.world == null:
		_status.text = "В сцене нет TerraTerrain."
		return null
	var a: TerraArea = plugin.area() if plugin else null
	if a == null or not a.closed:
		_status.text = "Выделите замкнутую область (вкладка «Области», перо)."
		return null
	var model: String = MODELS[_model.selected]
	if is_busy():
		_status.text = "Расчёт уже идёт."
		return null
	var poly := a.world_polygon()
	var rect := TerraAreaOps.poly_rect(poly)
	var fe: float = _e["feather"].value
	# плавный край — внутрь контура: шире четверти малой стороны области маска нигде не доходит до 1 (ПК 20.12:
	# область 30 м, край 96 м — маска ≤ 0.07, размыв терялся в округлении, «изменено тайлов 0»)
	var fe_max := 0.25 * minf(rect.size.x, rect.size.y)
	if fe > fe_max:
		fe = fe_max
	if model == "pipes" and TerraGpuErosion.available():
		return _run_gpu(t, poly, rect, fe)
	if model == "stream_power" and TerraGpuStreamPower.available() and _strata_dict().is_empty():
		return _run_gpu_sp(t, poly, rect, fe)
	if model == "dunes" and _dune.selected != 3 and TerraGpuDunes.available():
		return _run_gpu_dunes(t, poly, rect, fe)
	if not TerraErosionJob.available(model):
		_status.text = "Модель «%s» недоступна в библиотеке terracore." % MODEL_NAMES[_model.selected]
		return null
	var p := PackedFloat64Array([rect.get_center().x, 0.0, rect.get_center().y])
	var job := TerraErosionJob.new(t.world)
	job.level = int(_level.value)
	job.cx = p[0]
	job.cz = p[2]
	job.size = maxf(rect.size.x, rect.size.y) + 2.0 * fe + 4.0 * t.world.spacing_at(int(_level.value))
	job.iterations = int(_e["iterations"].value)
	job.feather = 0.0
	job.area_poly = poly
	job.area_feather = fe
	job.model = model
	var sd := int(_seed.value)
	match model:
		"volcano":
			job.params = {"type": VOLCANO_TYPES[_volcano.selected], "height": _e["vo_height"].value,
				"radius": _e["vo_radius"].value, "crater_r": _e["vo_crater_r"].value, "crater_d": _e["vo_crater_d"].value,
				"caldera_r": _e["vo_caldera_r"].value, "caldera_d": _e["vo_caldera_d"].value,
				"breach": _e["vo_breach"].value, "breach_dir": _e["vo_breach_dir"].value,
				"gullies": _e["vo_gullies"].value, "cones": int(_e["vo_cones"].value), "cone_h": _e["vo_cone_h"].value,
				"flows": int(_e["vo_flows"].value), "lava_volume": _e["vo_volume"].value * 1.0e6,
				"lava_yield": _e["vo_yield"].value, "seed": sd}
			job.size = maxf(job.size, 2.2 * float(job.params["radius"]))
		"fault":
			job.params = {"type": FAULT_TYPES[_fault.selected], "angle": _e["ft_angle"].value,
				"length": _e["ft_length"].value, "bend": _e["ft_bend"].value, "throw": _e["ft_throw"].value,
				"offset": _e["ft_offset"].value, "width": _e["ft_width"].value, "scarp": _e["ft_scarp"].value,
				"block": _e["ft_block"].value, "shoulder": _e["ft_shoulder"].value, "trench": _e["ft_trench"].value,
				"side": -1 if _fault_side.button_pressed else 1}
		"glacier":
			job.params = {"ela_frac": _e["gl_ela"].value, "depth": _e["gl_depth"].value, "cirque": _e["gl_cirque"].value,
				"moraine": _e["gl_moraine"].value, "keep_ice": _keep_ice.button_pressed}
		"snow":
			job.params = {"snowline": _e["sn_line"].value, "grad": _e["sn_grad"].value, "max_depth": _e["sn_max"].value,
				"shed": _e["sn_shed"].value, "wind_dir": _e["sn_wind"].value, "drift": _e["sn_drift"].value,
				"cornice": _e["sn_cornice"].value, "seed": sd, "cover": true, "snow_full": _e["sn_full"].value,
				"height": _snow_height.button_pressed}
		"dunes":
			var dd: float = _e["dune_dir"].value
			var winds := [[dd, 1.0]]
			if _dune.selected == 2:
				winds = [[dd - 65.0, 1.0], [dd + 65.0, 1.0]]
			elif _dune.selected == 3:
				winds = [[dd, 1.0], [dd + 125.0, 0.8], [dd + 240.0, 0.9]]
			job.params = {"sand": _e["dune_sand"].value, "jump": _e["dune_jump"].value, "winds": winds,
				"star": _dune.selected == 3, "star_spacing": _e["dune_star"].value, "seed": sd}
		"stream_power":
			for k in ["maturity", "uplift", "smooth", "m", "gamma", "height_k", "rough", "wander", "talus_deg"]:
				job.params[k] = _e[k].value
			var st := _strata_dict()
			if not st.is_empty():
				job.params["strata"] = st
			job.params["seed"] = sd
			if _env.selected > 0:
				job.envelope = {"kind": ["", "dome", "range", "plateau"][_env.selected], "height": _e["env_height"].value,
					"angle": _e["env_angle"].value, "width": _e["env_width"].value, "length": _e["env_length"].value}
		_:
			for k in ["rain", "capacity", "dissolve", "deposit", "max_erode", "talus_deg", "thermal_rate"]:
				job.params[k] = _e[k].value
	job.params["sea_level"] = t.water_level if t.water_level > -10000.0 else -1.0e9
	if not job.start():
		_status.text = "Не удалось начать."
		return null
	_job = job
	_job_terrain = t
	_status.text = "%s: область %.0f × %.0f м, шаг %.0f м …" % [MODEL_NAMES[_model.selected], rect.size.x, rect.size.y,
		t.world.spacing_at(job.level)]
	return job


## Вода и наносы на видеокарте: окно = область + запас, маска — контур; шаги кадрами (poll).
func _run_gpu(t: TerraTerrain, poly: PackedVector2Array, rect: Rect2, fe: float) -> Object:
	var lv := int(_level.value)
	var sp := t.world.spacing_at(lv)
	var win := rect.grow(fe + 8.0 * sp)
	var reg := TerraAreaOps.region_of(t.world, lv, win)
	if int(reg["w"]) * int(reg["h"]) > 2048 * 2048:
		_status.text = "Область велика для уровня %d (%d×%d клеток) — уровень грубее." % [lv, reg["w"], reg["h"]]
		return null
	var mk := TerraAreaOps.mask_of(poly, fe, reg)
	var pr := {}
	for k in ["rain", "capacity", "dissolve", "deposit", "max_erode", "talus_deg", "thermal_rate"]:
		pr[k] = _e[k].value
	pr["sea_level"] = t.water_level if t.water_level > -10000.0 else -1.0e9
	pr["seed"] = int(_seed.value)
	_gpu = TerraGpuErosion.new(t.world, lv, win, mk, pr)
	if not _gpu.ok():
		_gpu = null
		_status.text = "Видеокарта недоступна."
		return null
	_gpu_left = int(_e["iterations"].value)
	_gpu_t0 = Time.get_ticks_msec()
	_gpu_frames = 0
	_gpu_mx = 0.0
	_gpu_name = "Вода и наносы"
	_gpu_per_frame = gpu_steps_per_frame
	_gpu_apply_every = 1
	_job_terrain = t
	_status.text = "Вода и наносы (видеокарта): %d × %d клеток …" % [reg["w"], reg["h"]]
	return _gpu


## Горы по стоку на видеокарте (Schott et al. 2023). Ползунки панели → параметры шейдера (допущения V2, не из
## статьи — подобраны, чтобы ползунки CPU-модели значили то же): шагов = итераций × GPU_SP_STEPS (явная схема —
## водосбор растёт на клетку за шаг); «Зрелость» → k × зрелость / 0.7; «Сглаженность» → k_h × сглаж. / 0.45;
## «Вогнутость» m → p_sa = 2·m при p_sl = 2 (то же отношение m/n, что у CPU при n = 1); «Ветвистость» → карта
## шума k (1 ± шероховатость × 10); «Разброс стока» → p_flow = lerp(8, 1, разброс) (1 — сток во все ниже, у Шотта).
## Пласты пока только на процессоре.
const GPU_SP_STEPS := 5
func _run_gpu_sp(t: TerraTerrain, poly: PackedVector2Array, rect: Rect2, fe: float) -> Object:
	var lv := int(_level.value)
	var sp := t.world.spacing_at(lv)
	var win := rect.grow(fe + 8.0 * sp)
	var reg := TerraAreaOps.region_of(t.world, lv, win)
	if int(reg["w"]) * int(reg["h"]) > 2048 * 2048:
		_status.text = "Область велика для уровня %d (%d×%d клеток) — уровень грубее." % [lv, reg["w"], reg["h"]]
		return null
	var mk := TerraAreaOps.mask_of(poly, fe, reg)
	var d := TerraGpuStreamPower.DEFAULTS
	var pr := {"k": float(d["k"]) * _e["maturity"].value / 0.7, "k_h": float(d["k_h"]) * _e["smooth"].value / 0.45,
		"m": 2.0 * _e["m"].value, "n": 2.0, "gamma": _e["gamma"].value, "height_k": _e["height_k"].value,
		"uplift_frac": _e["uplift"].value, "p_flow": lerpf(8.0, 1.0, _e["wander"].value),
		"rough": _e["rough"].value * 10.0, "seed": int(_seed.value)}
	var env := {}
	if _env.selected > 0:
		env = {"kind": ["", "dome", "range", "plateau"][_env.selected], "height": _e["env_height"].value,
			"angle": _e["env_angle"].value, "width": _e["env_width"].value, "length": _e["env_length"].value}
	_gpu = TerraGpuStreamPower.new(t.world, lv, win, mk, pr, env)
	if not _gpu.ok():
		_gpu = null
		_status.text = "Видеокарта недоступна."
		return null
	_gpu_left = int(_e["iterations"].value) * GPU_SP_STEPS
	_gpu_t0 = Time.get_ticks_msec()
	_gpu_frames = 0
	_gpu_mx = 0.0
	_gpu_name = "Горы по стоку"
	_gpu_per_frame = gpu_steps_per_frame * 4
	_gpu_apply_every = 20
	_job_terrain = t
	_status.text = "Горы по стоку (видеокарта): %d × %d клеток …" % [reg["w"], reg["h"]]
	return _gpu


## Дюны на видеокарте (автомат Вернера по схеме Taylor & Keyser 2023): параметры — как у CPU, свипов = итераций.
## Звёздчатые — построение без автомата, на процессоре.
func _run_gpu_dunes(t: TerraTerrain, poly: PackedVector2Array, rect: Rect2, fe: float) -> Object:
	var lv := int(_level.value)
	var sp := t.world.spacing_at(lv)
	var win := rect.grow(fe + 8.0 * sp)
	var reg := TerraAreaOps.region_of(t.world, lv, win)
	if int(reg["w"]) * int(reg["h"]) > 2048 * 2048:
		_status.text = "Область велика для уровня %d (%d×%d клеток) — уровень грубее." % [lv, reg["w"], reg["h"]]
		return null
	var mk := TerraAreaOps.mask_of(poly, fe, reg)
	var dd: float = _e["dune_dir"].value
	var winds := [[dd, 1.0]]
	if _dune.selected == 2:
		winds = [[dd - 65.0, 1.0], [dd + 65.0, 1.0]]
	var pr := {"sand": _e["dune_sand"].value, "jump": _e["dune_jump"].value, "winds": winds, "seed": int(_seed.value)}
	_gpu = TerraGpuDunes.new(t.world, lv, win, mk, pr)
	if not _gpu.ok():
		_gpu = null
		_status.text = "Видеокарта недоступна."
		return null
	_gpu_left = int(_e["iterations"].value)
	_gpu_t0 = Time.get_ticks_msec()
	_gpu_frames = 0
	_gpu_mx = 0.0
	_gpu_name = "Дюны"
	_gpu_per_frame = 4
	_gpu_apply_every = 5
	_job_terrain = t
	_status.text = "Дюны (видеокарта): %d × %d клеток …" % [reg["w"], reg["h"]]
	return _gpu


func stop() -> void:
	if _job:
		_job.cancel()
	if _gpu:
		_gpu_left = 0           # досчитанное остаётся (одно действие отмены)


## Из плагина каждый кадр: прогресс и применение (одно действие отмены).
func poll() -> void:
	if _gpu != null:
		_poll_gpu()
		return
	if _job == null:
		return
	if _job.state == "running" and not _job.poll():
		_status.text = "Расчёт: %d%% (%.1f с)" % [roundi(_job.progress * 100.0), _job.elapsed_ms / 1000.0]
		return
	if _job.state == "done":
		var snap := _job.snapshot
		_status.text = "Готово за %.1f с: изменено тайлов %d. Ctrl+Z — отмена, Ctrl+S — сохранить мир." % [
			_job.elapsed_ms / 1000.0, (snap["after"] as Dictionary).size()]
		if plugin and is_instance_valid(_job_terrain):
			plugin.commit_snapshot("Terra: " + MODEL_NAMES[MODELS.find(_job.model)], _job_terrain, snap)
	elif _job.state == "cancelled":
		_status.text = "Остановлено — рельеф не изменён."
	elif _job.state == "error":
		_status.text = "Ошибка расчёта — рельеф не изменён."
	_job = null


func _poll_gpu() -> void:
	if _gpu_left > 0:
		var n := mini(_gpu_per_frame, _gpu_left)
		_gpu.step(n)
		_gpu_left -= n
		_gpu_frames += 1
		if _gpu_frames % _gpu_apply_every == 0 or _gpu_left <= 0:
			_gpu_mx = _gpu.apply()
		_status.text = "%s (видеокарта): шаг %d из %d, %.0f мс/кадр, изменение до %.2f м" % [
			_gpu_name, _gpu.steps, _gpu.steps + _gpu_left, _gpu.last_ms, _gpu_mx]
		if _gpu_left > 0:
			return
	_gpu.apply()      # «Стоп» — досчитанное записывается
	var snap: Dictionary = _gpu.snap
	_status.text = "Готово за %.1f с: %d шагов на видеокарте, изменено тайлов %d. Ctrl+Z — отмена, Ctrl+S — сохранить мир." % [
		(Time.get_ticks_msec() - _gpu_t0) / 1000.0, _gpu.steps, (snap.get("after", {}) as Dictionary).size()]
	_gpu.free_gpu()
	_gpu = null
	if plugin and is_instance_valid(_job_terrain):
		plugin.commit_snapshot("Terra: %s (область)" % _gpu_name.to_lower(), _job_terrain, snap)


func is_busy() -> bool:
	return _job != null or _gpu != null
