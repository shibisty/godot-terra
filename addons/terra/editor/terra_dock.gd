@tool
extends VBoxContainer
## Панель «Terra» в редакторе (TS1): мир — открыть / создать синтетический, сведения (уровни, тайлы на диске,
## геопривязка), импорт DEM (после tools/terrain/dem_to_raw.py) и карты высот (EXR / PNG / R16 / R32),
## пересчёт пирамиды, сжатие страниц, запуск демо с этим миром; TS3 — кисти (когда в сцене выделен TerraTerrain).

const LAST_WORLD := "user://terra_last_world.txt"   ## демо берёт мир отсюда, если не задан --world
const WORLDS_RES := "res://worlds"                   ## миры в проекте (видны в FileSystem, копируются с проектом)
const WORLDS_USER := "user://worlds"                 ## миры вне проекта (%APPDATA%/Godot/app_userdata/terrain/worlds)

var _path: LineEdit
var _info: RichTextLabel
var _seed: SpinBox
var _spacing: SpinBox
var _levels: SpinBox
var _imp_level: SpinBox
var _imp_scale: SpinBox
var _imp_offset: SpinBox
var _imp_x: SpinBox
var _imp_z: SpinBox
var _raw_w: SpinBox
var _raw_h: SpinBox
var _dlg: EditorFileDialog
var _dlg_mode := ""
var _world: TerraWorld = null
var plugin = null                    ## EditorPlugin (plugin.gd): кисть и выделенный TerraTerrain

var _b_status: Label
var _b_enabled: CheckButton
var _b_op: OptionButton
var _b_radius: SpinBox
var _b_strength: SpinBox
var _b_hard: HSlider
var _b_target: SpinBox
var _b_auto: CheckBox
var _b_freq: SpinBox
var _b_stamp_h: SpinBox
var _b_stamp_rot: SpinBox
var _b_stamp_mode: OptionButton
var _b_dir: OptionButton                  ## 23.11: выдавить / вдавить (RAISE, NOISE, STAMP, SPECTRAL)
var _b_stamp_zero: OptionButton           ## 23.11: своя кисть — карта высот / бамп
var _b_stats: Label
var _b_preset: OptionButton
var _b_preset_name: LineEdit
var _b_falloff: OptionButton
var _b_power: SpinBox
var _b_terrace: SpinBox
var _b_erode_depth: SpinBox
var _syncing := false
var _f_field: OptionButton
var _f_level: SpinBox
var _f_auto: CheckBox
var _f_min: SpinBox
var _f_max: SpinBox
var _f_lat: SpinBox
var _f_water: SpinBox
var _f_t0: SpinBox
var _s_list: ItemList
var _s_edge: SpinBox
var _s_wet: HSlider
var _s_snow: HSlider
var _s_snow_wind: HSlider
var _sn_style: OptionButton           ## способ укладки снега (TerraSnow.STYLES)
var _sn_fine := {}                    ## часть способа → HSlider (тонко, поверх пресета)
var _sn_nmode: OptionButton
var _sn_fine_box: GridContainer
var _bl_mode: OptionButton            ## смешивание поверхностей в переходах
var _bl := {}                         ## blend_contrast / blend_noise / blend_noise_m → HSlider
var _bl_ragged: CheckBox
var _s_water: SpinBox
var _s_quality: OptionButton
var _s_lib: TerraSurfaceLibrary = null
var _s_mat: OptionButton                ## TS6c: материал лаборатории для выбранной поверхности
var _s_trans: SpinBox                   ## TS6c: ширина перехода выбранной поверхности, м (−1 — по виду)
var _s_det: OptionButton                ## TS6c: детали, которые разносит выбранная поверхность (листья …)
var _s_reach: SpinBox
var _z_sliders := {}               ## имя свойства TerraZoneSet → HSlider
var _z_list: VBoxContainer
var _z_status: Label
var _z_set: TerraZoneSet = null
var _z_show: CheckButton
var _z_hint: OptionButton
var _l_pick: OptionButton
var _l_name: LineEdit
var _l_status: Label
var _gen_type: OptionButton
var _w_list: ItemList
var _new_name: LineEdit
var _new_root: OptionButton
var _regen_reset: CheckBox
var _confirm: ConfirmationDialog
var _confirm_del: ConfirmationDialog
var _del_path := ""
var _isl_x: SpinBox
var _isl_z: SpinBox
var _isl_depth: SpinBox
var _isl_detail: SpinBox
var _isl_nodes: Array[Control] = []
var _spec: Dictionary = {}              ## ключ spec_* → SpinBox / CheckBox (генератор «спектр»; кисть спектра — тоже)
var _spec_nodes: Array[Control] = []
var _imask := {}                      ## маска острова (поверх любого генератора): ключ → SpinBox
var _spec_preview: TextureRect
var _spec_info: Label
var _e: Dictionary = {}                ## ползунки эрозии
var _e_level: SpinBox
var _e_model: OptionButton
var _e_env: OptionButton
var _e_strata: OptionButton
var _e_pipe_nodes: Array[Control] = []
var _e_spl_nodes: Array[Control] = []
var _e_micro_nodes: Array[Control] = []
var _e_dune_nodes: Array[Control] = []
var _e_glacier_nodes: Array[Control] = []
var _e_snow_nodes: Array[Control] = []
var _e_keep_ice: CheckBox
var _e_fault_nodes: Array[Control] = []
var _e_fault: OptionButton
var _e_fault_side: CheckBox
const FAULT_TYPES := ["normal", "reverse", "strike", "graben", "horst", "rift"]
var _e_volcano_nodes: Array[Control] = []
var _e_karst_nodes: Array[Control] = []
var _e_cave: OptionButton
var _e_cave_open: CheckBox
var _e_cave_stream: CheckBox
var _e_snow_height: CheckBox
const CAVE_TYPES := ["none", "branch", "maze", "tube"]
var _e_volcano: OptionButton
const VOLCANO_TYPES := ["strato", "shield", "cinder", "caldera"]
## Типичные размеры по типу: высота, радиус основания, кратер r/глубина, кальдера r/глубина, предел текучести лавы.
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
var _e_dune: OptionButton
var _e_dune_zone: CheckBox
var _e_zone_k: CheckBox
var _e_status: Label
var _e_job: TerraErosionJob = null
var _e_terrain = null
var _last_hover_world := PackedFloat64Array()
var _inspector: RichTextLabel
var _a_list: ItemList                   ## раздел 22: области
var _a_pen: CheckButton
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
var _a_box: VBoxContainer
var _insp_t := 0
const ForestPanel := preload("res://addons/terra/editor/terra_forest_panel.gd")
const BarkPanel := preload("res://addons/terra/editor/terra_bark_panel.gd")
const PerfBar := preload("res://addons/terra/editor/terra_perf.gd")
var perf_ui
var bark_ui
var forest_ui                            ## вкладка «Растения» (terra_forest_panel.gd)
var _tabs: TabContainer                 ## вкладки панели (страницы — с прокруткой)
var _tool_sync := false
var _e_brush_ch: Button
var _e_brush_sc: Button
var _e_brush_rg: Button
var _e_brush_rv: Button
var _e_river_vox: CheckBox
var _e_b_radius: SpinBox
var _e_b_strength: SpinBox
var _e_b_depth: SpinBox
var _e_b_stats: Label
var _r_draw: Button
var _page: VBoxContainer                ## страница, в которую строятся разделы
var _header: VBoxContainer              ## над вкладками: какой рельеф правится
var _footer: VBoxContainer              ## под вкладками: инспектор под курсором
var _pages := {}                        ## имя вкладки → индекс
const TAB_KEY := "dock_tab"


func _ready() -> void:
	name = "Terra"
	add_theme_constant_override("separation", 4)
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_header = VBoxContainer.new()
	add_child(_header)
	_tabs = TabContainer.new()
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tabs.tab_alignment = TabBar.ALIGNMENT_LEFT
	_tabs.clip_tabs = true       # узкая панель — стрелки прокрутки вкладок
	add_child(_tabs)
	_footer = VBoxContainer.new()
	add_child(_footer)

	_new_page("Мир", "Вид (кривизна планеты), миры, генератор, импорт, сведения")
	_build_view_ui()
	_build_world_ui()
	_build_import_ui()
	_new_page("Кисти", "Кисти рельефа, пресеты кистей")
	_build_brush_ui()
	_new_page("Области", "Перо, правила по маске, операции с куском рельефа")
	_build_areas_ui()
	_new_page("Зоны", "Ландшафт, поверхности, зоны и слои")
	_build_landscape_ui()
	_build_surface_ui()
	_build_zones_ui()
	_new_page("Эрозия", "Эрозия участка")
	_build_erosion_ui()
	_new_page("Поля", "Поля признаков, раскраска")
	_build_fields_ui()
	_new_page("Дороги", "Дороги по кривой: вид, старение, подгонка рельефа")
	_build_roads_ui()
	_new_page("Растения", "Зоны растительности: состав, расстояния, разброс возраста и состояния, кисть зон")
	forest_ui = ForestPanel.new()
	forest_ui.dock = self
	_page.add_child(forest_ui)
	_new_page("Кора", "Объёмная кора рядом с фото: рост и разрывы, гребни, мелочь объёмом, цвет; пресеты для деревьев")
	bark_ui = BarkPanel.new()
	bark_ui.dock = self
	_page.add_child(bark_ui)

	if Engine.is_editor_hint():
		_dlg = EditorFileDialog.new()
		_dlg.access = EditorFileDialog.ACCESS_FILESYSTEM
		_dlg.file_selected.connect(_on_file)
		_dlg.dir_selected.connect(_on_file)
		add_child(_dlg)
	_show_info()
	var last = _meta(TAB_KEY, 1)
	_tabs.current_tab = clampi(int(last), 0, _tabs.get_tab_count() - 1)
	_tabs.tab_changed.connect(func(i: int): _set_meta(TAB_KEY, i))


## Новая вкладка-страница с прокруткой; разделы после неё строятся в неё.
func _new_page(title: String, tip := "") -> void:
	var sc := ScrollContainer.new()
	sc.name = title
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_page = VBoxContainer.new()
	_page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_page.add_theme_constant_override("separation", 6)
	sc.add_child(_page)
	_tabs.add_child(sc)
	var i := _tabs.get_tab_count() - 1
	_tabs.set_tab_tooltip(i, tip)
	_pages[title] = i


## Открыть вкладку по имени («Мир», «Кисти», «Области», «Зоны», «Эрозия», «Поля»).
func show_tab(title: String) -> void:
	if _tabs != null and _pages.has(title):
		_tabs.current_tab = _pages[title]


func current_tab_title() -> String:
	return _tabs.get_tab_title(_tabs.current_tab) if _tabs != null else ""


func _meta(key: String, def: Variant) -> Variant:
	if Engine.is_editor_hint() and EditorInterface.get_editor_settings() != null:
		return EditorInterface.get_editor_settings().get_project_metadata("terra", key, def)
	return def


func _set_meta(key: String, v: Variant) -> void:
	if Engine.is_editor_hint() and EditorInterface.get_editor_settings() != null:
		EditorInterface.get_editor_settings().set_project_metadata("terra", key, v)


func _build_import_ui() -> void:
	_title("Импорт")
	_page.add_child(_button("DEM (.json от dem_to_raw.py)…", func(): _open_dialog("dem")))
	var g := GridContainer.new()
	g.columns = 2
	_imp_level = _spin(g, "Уровень", 0, 19, 0, 1)
	_imp_x = _spin(g, "Угол x, м", -1e7, 1e7, 0, 1)
	_imp_z = _spin(g, "Угол z, м", -1e7, 1e7, 0, 1)
	_imp_scale = _spin(g, "Масштаб h", -1e5, 1e5, 1, 0.0001)
	_imp_offset = _spin(g, "Смещение h, м", -1e5, 1e5, 0, 0.01)
	_raw_w = _spin(g, "raw: ширина", 1, 1e6, 1025, 1)
	_raw_h = _spin(g, "raw: высота", 1, 1e6, 1025, 1)
	_page.add_child(g)
	_page.add_child(_button("Карта высот (EXR/PNG/R16/R32)…", func(): _open_dialog("heightmap")))

	_title("Сведения")
	_info = RichTextLabel.new()
	_info.fit_content = true
	_info.selection_enabled = true
	_info.custom_minimum_size = Vector2(0, 160)
	_page.add_child(_info)


func _build_brush_ui() -> void:
	_title("Кисти рельефа")
	_b_status = Label.new()
	_b_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_header.add_child(_b_status)
	perf_ui = PerfBar.new()
	perf_ui.plugin = plugin
	_header.add_child(perf_ui)
	_b_enabled = CheckButton.new()
	_b_enabled.text = "Кисть рельефа во вьюпорте"
	_b_enabled.tooltip_text = "То же — кнопка «Рельеф» на панели над видом 3D"
	_b_enabled.button_pressed = true
	_b_enabled.focus_mode = Control.FOCUS_NONE
	_b_enabled.toggled.connect(func(v):
		if plugin and not _tool_sync:
			plugin.set_tool(plugin.Tool.TERRAIN if v else plugin.Tool.NONE))
	_page.add_child(_b_enabled)
	var pr := HBoxContainer.new()
	var pl := Label.new()
	pl.text = "Пресет"
	pr.add_child(pl)
	_b_preset = OptionButton.new()
	_b_preset.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_b_preset.tooltip_text = "Пресеты кисти (addons/terra/presets/brushes.json, свои — res://presets/my_brushes.json)"
	_b_preset.item_selected.connect(_on_brush_preset)
	pr.add_child(_b_preset)
	_page.add_child(pr)
	var pr2 := HBoxContainer.new()
	_b_preset_name = LineEdit.new()
	_b_preset_name.placeholder_text = "имя своего пресета кисти"
	_b_preset_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pr2.add_child(_b_preset_name)
	pr2.add_child(_button("Сохранить кисть", _on_brush_preset_save, "Текущие параметры кисти — в res://presets/my_brushes.json"))
	_page.add_child(pr2)
	_b_op = OptionButton.new()
	for nm in TerraBrush.OP_NAMES:
		_b_op.add_item(nm)
	_b_op.item_selected.connect(func(_i): _to_brush())
	_page.add_child(_b_op)
	var g := GridContainer.new()
	g.columns = 2
	_b_radius = _spin(g, "Радиус, м", 0.5, 20000, 20, 0.5)
	_b_strength = _spin(g, "Сила", 0.001, 10000, 5, 0.001)
	var l := Label.new()
	l.text = "Направление"
	g.add_child(l)
	_b_dir = OptionButton.new()
	_b_dir.add_item("выдавить (вверх)")
	_b_dir.add_item("вдавить (вниз)")
	_b_dir.tooltip_text = "Поднять / опустить, шум, штамп (своя кисть), хребты спектром. Ctrl при мазке — наоборот. Штамп «не ниже цели + штамп» только выдавливает"
	_b_dir.item_selected.connect(func(_i): _to_brush())
	g.add_child(_b_dir)
	l = Label.new()
	l.text = "Жёсткость"
	g.add_child(l)
	_b_hard = HSlider.new()
	_b_hard.min_value = 0.0
	_b_hard.max_value = 0.99
	_b_hard.step = 0.01
	_b_hard.value = 0.5
	_b_hard.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	g.add_child(_b_hard)
	l = Label.new()
	l.text = "Спад к краю"
	g.add_child(l)
	_b_falloff = OptionButton.new()
	for nm in TerraBrush.FALLOFF_NAMES:
		_b_falloff.add_item(nm)
	_b_falloff.item_selected.connect(func(_i): _to_brush())
	g.add_child(_b_falloff)
	_b_power = _spin(g, "Острота (игла, гаусс)", 0.5, 8, 2, 0.1)
	_b_target = _spin(g, "Высота цели, м", -12000, 12000, 0, 0.01)
	l = Label.new()
	l.text = ""
	g.add_child(l)
	_b_auto = CheckBox.new()
	_b_auto.text = "цель — высота в начале мазка"
	_b_auto.button_pressed = true
	g.add_child(_b_auto)
	_b_freq = _spin(g, "Шум: частота, 1/м", 0.0001, 2.0, 0.02, 0.0001)
	_b_terrace = _spin(g, "Террасы: шаг, м", 0.1, 500, 5, 0.1)
	_b_erode_depth = _spin(g, "Эрозия кистью: глубина ×", 0.1, 10, 1.5, 0.1)
	_b_stamp_h = _spin(g, "Штамп: высота, м", -5000, 5000, 20, 0.1)
	_b_stamp_rot = _spin(g, "Штамп: поворот, °", -360, 360, 0, 1)
	l = Label.new()
	l.text = "Штамп: режим"
	g.add_child(l)
	_b_stamp_mode = OptionButton.new()
	_b_stamp_mode.add_item("прибавить")
	_b_stamp_mode.add_item("не ниже цели + штамп")
	g.add_child(_b_stamp_mode)
	l = Label.new()
	l.text = "Своя кисть: картинка"
	g.add_child(l)
	_b_stamp_zero = OptionButton.new()
	_b_stamp_zero.add_item("карта высот (ноль — самое тёмное)")
	_b_stamp_zero.add_item("бамп (ноль — серый 50 %)")
	_b_stamp_zero.tooltip_text = "Карта высот — штамп в одну сторону (направление); бамп — светлее серого 50 % в одну сторону, темнее — в другую"
	_b_stamp_zero.item_selected.connect(func(_i): _to_brush())
	g.add_child(_b_stamp_zero)
	_page.add_child(g)
	for c in [_b_radius, _b_strength, _b_target, _b_freq, _b_stamp_h, _b_stamp_rot, _b_power, _b_terrace, _b_erode_depth]:
		(c as SpinBox).value_changed.connect(func(_v): _to_brush())
	_b_hard.value_changed.connect(func(_v): _to_brush())
	_b_auto.toggled.connect(func(_v): _to_brush())
	_b_stamp_mode.item_selected.connect(func(_i): _to_brush())
	var row := HBoxContainer.new()
	row.add_child(_button("Своя кисть из картинки…", func(): _open_dialog("stamp"),
		"Карта высот или бамп (оттенки серого; PNG, EXR, DDS…; точная высота — EXR или DDS R16 / R32F) → кисть «Штамп»: высота — «Штамп: высота», сила — доля за отпечаток. «Сохранить кисть» копирует картинку в res://presets/brush_images/ — кисть появится в пресетах"))
	row.add_child(_button("Сохранить мир", _on_save_terrain, "Записать изменённые тайлы (то же делает Ctrl+S сцены)"))
	_page.add_child(row)
	var hint := Label.new()
	hint.text = "ЛКМ — мазок · Ctrl — наоборот · Shift — сгладить · Ctrl/Shift+колесо — радиус/сила · Alt+ЛКМ — взять высоту · Ctrl+Z — отмена"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", 11)
	_page.add_child(hint)
	_b_stats = Label.new()
	_page.add_child(_b_stats)
	_fill_brush_presets()
	on_terrain_changed()


func _build_generator_box() -> void:
	# генератор: создать новый мир или перегенерировать открытый (форма заполняется из выбранного мира)
	var tg := Button.new()
	tg.text = "▾ Генератор: новый мир / перегенерировать"
	tg.toggle_mode = true
	tg.button_pressed = true
	tg.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_page.add_child(tg)
	var box := VBoxContainer.new()
	_page.add_child(box)
	tg.toggled.connect(func(v):
		box.visible = v
		tg.text = ("▾" if v else "▸") + " Генератор: новый мир / перегенерировать")
	var g := GridContainer.new()
	g.columns = 2
	var gl := Label.new()
	gl.text = "Генератор"
	g.add_child(gl)
	_gen_type = OptionButton.new()
	_gen_type.add_item("синтетика (континенты, горы)")
	_gen_type.add_item("остров T1 (как в ship-simulator)")
	_gen_type.add_item("спектр: хребты как волны (FFT)")
	_gen_type.item_selected.connect(func(_i): _gen_rows())
	g.add_child(_gen_type)
	_seed = _spin(g, "Зерно", 1, 1000000, 7, 1)
	var c0 := g.get_child_count()
	_isl_x = _spin(g, "Остров: центр x, м", -1e7, 1e7, 0, 1)
	_isl_z = _spin(g, "Остров: центр z, м", -1e7, 1e7, 0, 1)
	_isl_depth = _spin(g, "Остров: глубина моря, м", 1, 6000, 60, 1)
	_isl_detail = _spin(g, "Остров: детали мельче 10 м, м", 0, 20, 1, 0.1)
	for i in range(c0, g.get_child_count()):
		_isl_nodes.append(g.get_child(i))
	c0 = g.get_child_count()
	_build_spectral_rows(g)
	for i in range(c0, g.get_child_count()):
		_spec_nodes.append(g.get_child(i))
	for r in [["island_r", "Море вокруг: радиус суши, м (0 — нет)", 0, 1e6, 0, 100],
			["island_cx", "…центр x, м", -1e7, 1e7, 0, 1], ["island_cz", "…центр z, м", -1e7, 1e7, 0, 1],
			["island_shore", "…ширина берега, м", 10, 20000, 2500, 10],
			["island_coast", "…извилины берега, м", 0, 50000, 3500, 10],
			["island_shelf", "…шельф у берега, м", 0, 500, 25, 1],
			["island_depth", "…глубина моря, м", 1, 8000, 400, 1]]:
		_imask[r[0]] = _spin(g, r[1], r[2], r[3], r[4], r[5])
		(_imask[r[0]] as SpinBox).tooltip_text = "Суша в круге радиуса (берег изрезан), вокруг — море: шельф у берега, дальше глубина. Поверх любого генератора, на всех уровнях"
	_spacing = _spin(g, "Шаг уровня 0, м", 0.125, 64, 1, 0.125)
	_levels = _spin(g, "Уровней", 1, 20, 12, 1)
	var nl := Label.new()
	nl.text = "Имя (папка)"
	g.add_child(nl)
	_new_name = LineEdit.new()
	_new_name.placeholder_text = "например island_42"
	_new_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	g.add_child(_new_name)
	var wl := Label.new()
	wl.text = "Где"
	g.add_child(wl)
	_new_root = OptionButton.new()
	_new_root.add_item("в проекте (%s)" % WORLDS_RES)
	_new_root.add_item("вне проекта (%s)" % WORLDS_USER)
	g.add_child(_new_root)
	box.add_child(g)
	# предпросмотр спектра: генератор формы на квадрате 16 км (сверху, светотень)
	var pr := HBoxContainer.new()
	pr.add_child(_button("Предпросмотр 16 км", _spectral_preview, "Рельеф генератора формы (спектр + шум) на квадрате 16 км у нуля мира: светотень, выше — светлее"))
	_spec_info = Label.new()
	_spec_info.add_theme_font_size_override("font_size", 11)
	_spec_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_spec_info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pr.add_child(_spec_info)
	box.add_child(pr)
	_spec_preview = TextureRect.new()
	_spec_preview.custom_minimum_size = Vector2(256, 256)
	_spec_preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_spec_preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_spec_preview.visible = false
	box.add_child(_spec_preview)
	_spec_nodes.append(pr)
	_gen_rows()
	var row := HBoxContainer.new()
	row.add_child(_button("Создать новый мир", _on_create, "Новая папка мира (имя, место выше); выделенный TerraTerrain переключается на него"))
	row.add_child(_button("Перегенерировать текущий", _on_regenerate, "Открытый мир (выбран в списке) получает генератор из формы: тип, зерно, параметры острова"))
	box.add_child(row)
	_regen_reset = CheckBox.new()
	_regen_reset.text = "сбросить правки мира (кисти, краску, эрозию, импорт) — удалить тайлы с диска"
	_regen_reset.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_regen_reset)
	_confirm = ConfirmationDialog.new()
	_confirm.title = "Terra: перегенерировать мир"
	_confirm.confirmed.connect(func(): _regenerate(true))
	add_child(_confirm)
	_confirm_del = ConfirmationDialog.new()
	_confirm_del.title = "Terra: удалить мир"
	_confirm_del.ok_button_text = "Удалить"
	_confirm_del.confirmed.connect(func(): _delete_world(_del_path))
	add_child(_confirm_del)


## Строки спектра (подписи постоянные; значения — в полях справа).
func _build_spectral_rows(g: GridContainer) -> void:
	var d := TerraGenerator.SPECTRAL_DEFAULTS
	var rows := [["spec_amp", "Хребты: высота, м", 0, 8000, 10],
		["spec_wavelength", "Хребты: шаг между ними, м", 100, 30000, 50],
		["spec_dir", "Хребты: направление, °", -180, 180, 1],
		["spec_spread", "Хребты: длина гряд (разброс)", 0, 16, 0.5],
		["spec_cross", "Поперечные гряды, доля", 0, 1, 0.05],
		["spec_peak", "Правильность шага (пик спектра)", 1, 7, 0.1],
		["spec_chop", "Острота гребней (доля предела)", 0, 1, 0.05],
		["spec_fbm", "Неправильность крупного (шум в спектре)", 0, 1, 0.05],
		["spec_split", "Граница спектр / шум, м", 20, 5000, 10],
		["spec_mid", "Средние детали (шум), × спектра", 0, 3, 0.05],
		["spec_mask", "Хребты только в горах континента", 0, 1, 0.05],
		["spec_time", "Рисунок (время, как у волн)", 0, 20, 0.01],
		["spec_period", "Период поля (повтор), м", 2000, 131072, 1000]]
	for r in rows:
		_spec[r[0]] = _spin(g, r[1], r[2], r[3], float(d[r[0]]), r[4])
		(_spec[r[0]] as SpinBox).value_changed.connect(func(_v): _to_brush())
	var l := Label.new()
	l.text = "Острые долины вместо гребней"
	g.add_child(l)
	var cb := CheckBox.new()
	cb.button_pressed = bool(d["spec_invert"])
	cb.toggled.connect(func(_v): _to_brush())
	g.add_child(cb)
	_spec["spec_invert"] = cb


func _gen_rows() -> void:
	if _gen_type == null:
		return
	for n in _isl_nodes:
		n.visible = _gen_type.selected == 1
	var brush_spec: bool = plugin != null and plugin.brush != null and plugin.brush.op == TerraBrush.Op.SPECTRAL
	for n in _spec_nodes:
		n.visible = _gen_type.selected == 2 or brush_spec
	if _spec_preview != null and _gen_type.selected != 2:
		_spec_preview.visible = false


## Параметры спектра из формы (для генератора и кисти «Хребты спектром»).
func spectral_dict() -> Dictionary:
	var out := {}
	for k in _spec:
		var c = _spec[k]
		out[k] = c.button_pressed if c is CheckBox else (c as SpinBox).value
	return out


func _spectral_preview() -> void:
	var g := TerraGenerator.from_dict(_gen_dict())
	var core := TerraNative.core()
	if core == null or not core.has_method("spectral_field"):
		_spec_info.text = "нужна terracore 0.35+"
		return
	var t0 := Time.get_ticks_msec()
	var n := 256
	var sp := 16000.0 / n
	var h: PackedFloat32Array = g.heights(0, 0, n, sp)
	var ms := Time.get_ticks_msec() - t0
	_spec_preview.texture = ImageTexture.create_from_image(hillshade(h, n, sp))
	_spec_preview.visible = true
	var lo := INF
	var hi := -INF
	for v in h:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	_spec_info.text = "%.0f…%.0f м, %d мс (поле спектра строится один раз)" % [lo, hi, ms]


## Светотень n×n высот (шаг sp, м): свет с северо-запада, выше — светлее.
static func hillshade(h: PackedFloat32Array, n: int, sp: float) -> Image:
	var img := Image.create(n, n, false, Image.FORMAT_RGB8)
	var lo := INF
	var hi := -INF
	for v in h:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	var L := Vector3(-0.6, 0.62, -0.5).normalized()
	for j in n:
		for i in n:
			var hx := h[j * n + mini(i + 1, n - 1)] - h[j * n + maxi(i - 1, 0)]
			var hz := h[mini(j + 1, n - 1) * n + i] - h[maxi(j - 1, 0) * n + i]
			var nr := Vector3(-hx / (2.0 * sp), 1.0, -hz / (2.0 * sp)).normalized()
			var sh := clampf(nr.dot(L), 0.0, 1.0)
			var t := (h[j * n + i] - lo) / maxf(1e-6, hi - lo)
			var c := Color(0.3, 0.38, 0.22).lerp(Color(0.55, 0.5, 0.4), minf(1.0, t / 0.6))
			if t > 0.6:
				c = c.lerp(Color(0.92, 0.92, 0.95), (t - 0.6) / 0.4)
			img.set_pixel(i, j, c * (0.25 + 0.85 * sh))
	return img


func _build_world_ui() -> void:
	_title("Миры")
	var hint := Label.new()
	hint.text = "Мир — папка (world.json + тайлы L0, L1 …). Выделенный в сцене TerraTerrain показывает мир из списка; кисти, зоны, эрозия, импорт — в нём."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", 11)
	_page.add_child(hint)
	_w_list = ItemList.new()
	_w_list.auto_height = true
	_w_list.custom_minimum_size = Vector2(0, 60)
	_w_list.item_activated.connect(func(_i): _on_world_use())
	_w_list.item_selected.connect(func(i):
		_path.text = str(_w_list.get_item_metadata(i))
		_form_from_world(_path.text))
	_page.add_child(_w_list)
	var row := HBoxContainer.new()
	row.add_child(_button("Открыть в рельефе", _on_world_use, "Выделенный TerraTerrain переключается на этот мир (его несохранённые правки сначала сохраняются). Двойной щелчок по миру — то же."))
	row.add_child(_button("В проводнике", _on_world_reveal))
	row.add_child(_button("⟳", refresh_worlds, "Обновить список"))
	row.add_child(_button("Удалить мир…", _on_world_delete, "Удалить папку мира (world.json и все тайлы) — в корзину, её можно оттуда вернуть. Рельефы сцены с этим миром переключаются на другой мир из списка."))
	_page.add_child(row)
	row = HBoxContainer.new()
	_path = LineEdit.new()
	_path.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_path.text = _last_world()
	_path.tooltip_text = "Путь мира: res://worlds/…, user://worlds/… или любая папка на диске"
	_path.text_submitted.connect(func(_t): _on_world_use())
	row.add_child(_path)
	row.add_child(_button("…", func(): _open_dialog("world_dir"), "Выбрать папку мира на диске"))
	_page.add_child(row)
	row = HBoxContainer.new()
	row.add_child(_button("Сохранить мир", _on_save_terrain, "Записать изменённые тайлы (то же делает Ctrl+S сцены)"))
	row.add_child(_button("Пирамида", _on_pyramid, "Пересчитать грубые уровни над самым подробным с данными"))
	row.add_child(_button("Сжать", _on_compact, "Переписать страницы без старых версий тайлов"))
	row.add_child(_button("▶ Демо", _on_demo, "Запустить демо (F5-сцена) с этим миром"))
	_page.add_child(row)
	_build_generator_box()
	refresh_worlds()


## Миры в res://worlds, user://worlds и открытый сейчас (если он в другом месте).
func refresh_worlds() -> void:
	if _w_list == null:
		return
	var cur := _path.text.strip_edges()
	_w_list.clear()
	var seen := {}
	for root in [WORLDS_RES, WORLDS_USER]:
		var d := DirAccess.open(root)
		if d == null:
			continue
		for name in d.get_directories():
			var p: String = root.path_join(name)
			if FileAccess.file_exists(p.path_join("world.json")):
				_add_world_item(p)
				seen[p] = true
	var t = plugin.terrain() if plugin else null
	for p in [cur, t.world_path if t != null else ""]:
		if p != "" and not seen.has(p) and FileAccess.file_exists(str(p).path_join("world.json")):
			_add_world_item(p)
			seen[p] = true
	for i in _w_list.item_count:
		if str(_w_list.get_item_metadata(i)) == cur:
			_w_list.select(i)


func _add_world_item(p: String) -> void:
	var kind := ""
	var f := FileAccess.open(p.path_join("world.json"), FileAccess.READ)
	if f != null:
		var j = JSON.parse_string(f.get_as_text())
		if j is Dictionary:
			var g = j.get("generator")
			if g is Dictionary:
				kind = {"island_t1": "остров T1", "spectral": "спектр"}.get(str(g.get("type", "")), "синтетика") + \
					", зерно %d" % int(g.get("seed", 0))
			else:
				kind = "без генератора (DEM / импорт)"
	var where := "проект" if p.begins_with("res://") else ("вне проекта" if p.begins_with("user://") else "папка")
	var t = plugin.terrain() if plugin else null
	var mark := "● " if t != null and t.world_path == p else ""
	_w_list.add_item("%s%s — %s (%s)" % [mark, p.get_file(), kind, where])
	_w_list.set_item_metadata(_w_list.item_count - 1, p)
	_w_list.set_item_tooltip(_w_list.item_count - 1, p + "\n" + ProjectSettings.globalize_path(p))


## Форма генератора ← мир по пути (тип, зерно, параметры острова, шаг, уровни; имя — по папке + «_2»).
func _form_from_world(p: String) -> void:
	if _gen_type == null:
		return
	var f := FileAccess.open(p.path_join("world.json"), FileAccess.READ)
	if f == null:
		return
	var j = JSON.parse_string(f.get_as_text())
	if not (j is Dictionary):
		return
	_spacing.value = float(j.get("spacing", 1.0))
	_levels.value = int(j.get("levels", 12))
	var g = j.get("generator")
	if g is Dictionary:
		var isl := str(g.get("type", "")) == "island_t1"
		var spc := str(g.get("type", "")) == "spectral"
		_gen_type.selected = 1 if isl else (2 if spc else 0)
		_seed.value = int(g.get("seed", 1))
		for k in _imask:
			(_imask[k] as SpinBox).value = float(g.get(k, TerraGenerator.ISLAND_MASK_DEFAULTS[k]))
		if spc:
			for k in _spec:
				if g.has(k):
					if _spec[k] is CheckBox:
						_spec[k].button_pressed = bool(g[k])
					else:
						_spec[k].value = float(g[k])
		_gen_rows()
		if isl:
			_isl_x.value = float(g.get("center_x", 0.0))
			_isl_z.value = float(g.get("center_z", 0.0))
			_isl_depth.value = float(g.get("sea_depth", 60.0))
			_isl_detail.value = float(g.get("detail_amp", 1.0))
	_new_name.placeholder_text = p.get_file() + "_2"


func _gen_kind() -> String:
	return ["синтетика", "остров T1", "спектр"][_gen_type.selected]


func _gen_dict() -> Dictionary:
	var d := _gen_dict_base()
	if not _imask.is_empty() and (_imask["island_r"] as SpinBox).value > 0.0:
		for k in _imask:
			d[k] = (_imask[k] as SpinBox).value
	return d


func _gen_dict_base() -> Dictionary:
	if _gen_type.selected == 1:
		return {"type": "island_t1", "seed": int(_seed.value), "center_x": _isl_x.value, "center_z": _isl_z.value,
			"sea_depth": _isl_depth.value, "detail_amp": _isl_detail.value}
	if _gen_type.selected == 2:
		var d := spectral_dict()
		d["type"] = "spectral"
		d["seed"] = int(_seed.value)
		return d
	return {"seed": int(_seed.value)}


func _on_regenerate() -> void:
	var p := _path.text.strip_edges()
	if TerraWorld.open(p) == null:
		_msg("нет мира %s — выберите мир в списке или создайте новый" % p, true)
		return
	if _regen_reset.button_pressed:
		_confirm.dialog_text = "Мир %s: новый генератор (%s, зерно %d) и УДАЛИТЬ с диска все правки — кисти, краску, эрозию, импорт. Отменить нельзя. Продолжить?" % [
			p, _gen_kind(), int(_seed.value)]
		_confirm.popup_centered()
	else:
		_regenerate(false)


## Новый генератор у мира p (правки на диске — по reset: остаются / удаляются), рельеф перезагружается.
func _regenerate(reset: bool) -> void:
	var p := _path.text.strip_edges()
	var t = plugin.terrain() if plugin else null
	var on_terrain: bool = t != null and t.world_path == p
	if on_terrain and t.is_dirty() and not reset:
		t.save()
	var w := TerraWorld.open(p)
	if w == null:
		_msg("нет мира " + p, true)
		return
	if reset:
		var removed := _remove_tiles(p)
		if absf(_spacing.value - w.spacing) > 1e-9 or int(_levels.value) != w.levels:
			w.spacing = _spacing.value
			w.levels = int(_levels.value)
		_msg("удалено с диска: %d файлов тайлов" % removed)
	elif absf(_spacing.value - w.spacing) > 1e-9 or int(_levels.value) != w.levels:
		_msg("шаг и число уровней меняются только со сбросом правок — оставлены прежние (%.3f м, %d)" % [w.spacing, w.levels])
	w.generator = TerraGenerator.from_dict(_gen_dict())
	var err := w.save_meta()
	if err != OK:
		_msg("не записан world.json: %s" % error_string(err), true)
		return
	_world = null
	if on_terrain:
		t._reload()
		if _gen_type.selected == 1 and t.water_level < -10000.0:
			t.water_level = 0.0
	_msg("мир %s перегенерирован: %s, зерно %d%s" % [p, _gen_kind(),
		int(_seed.value), "" if reset else " (правки на диске сохранены и лежат поверх нового рельефа)"])
	on_terrain_changed()
	refresh_worlds()


## Удалить тайлы мира с диска (папки L*), world.json остаётся. Возвращает число файлов.
func _remove_tiles(p: String) -> int:
	var removed := 0
	var d := DirAccess.open(p)
	if d == null:
		return 0
	for sub in d.get_directories():
		if not str(sub).begins_with("L"):
			continue
		var sp: String = p.path_join(sub)
		var sd := DirAccess.open(sp)
		if sd == null:
			continue
		for f in sd.get_files():
			if sd.remove(f) == OK:
				removed += 1
		d.remove(sub)
	return removed


## Выделенный TerraTerrain → мир из поля пути (его несохранённые правки сохраняются).
func _on_world_use() -> void:
	var p := _path.text.strip_edges()
	if p == "":
		return
	if TerraWorld.open(p) == null:
		_msg("в папке нет мира: %s (создайте его ниже — «Новый мир»)" % p, true)
		return
	_remember()
	var t = plugin.terrain() if plugin else null
	if t == null:
		_world = null
		_ensure_world()
		_show_info()
		_msg("мир %s выбран; выделите в сцене TerraTerrain (или добавьте: «+» → TerraTerrain) и нажмите «Открыть в рельефе»" % p)
		return
	if t.world_path != p:
		if t.is_dirty():
			var err: Error = t.save()
			_msg("сохранены правки мира %s (%s)" % [t.world_path, error_string(err)])
		var ei = Engine.get_singleton(&"EditorInterface")
		t.world_path = p
		if ei != null:
			ei.mark_scene_as_unsaved()
	_world = t.world
	_msg("рельеф %s показывает мир %s" % [t.name, p])
	on_terrain_changed()
	refresh_worlds()


func _on_world_delete() -> void:
	var p := _path.text.strip_edges()
	if p == "" or not FileAccess.file_exists(p.path_join("world.json")):
		_msg("нет мира %s — выберите мир в списке" % p, true)
		return
	_del_path = p
	var users := _terrains_with(p)
	_confirm_del.dialog_text = "Удалить мир «%s»?\n%s\n\nПапка со всеми тайлами и правками (кисти, краска, эрозия, импорт) уйдёт в корзину — вернуть можно оттуда.%s" % [
		p.get_file(), ProjectSettings.globalize_path(p),
		"" if users.is_empty() else "\nЕго показывают рельефы сцены: %s — они переключатся на другой мир." % ", ".join(users.map(func(n): return str(n.name)))]
	_confirm_del.popup_centered()


## Рельефы (TerraTerrain) открытой сцены с миром p.
func _terrains_with(p: String) -> Array:
	var out := []
	var ei = Engine.get_singleton(&"EditorInterface")
	var root: Node = ei.get_edited_scene_root() if ei != null else null
	if root == null:
		return out
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is TerraTerrain and (n as TerraTerrain).world_path == p:
			out.append(n)
		stack.append_array(n.get_children())
	return out


## Удалить мир p: рельефы с ним — на другой мир (без сохранения правок удаляемого), папка — в корзину.
func _delete_world(p: String) -> void:
	if p == "" or not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(p)):
		return
	var other := ""
	for i in _w_list.item_count:
		var q := str(_w_list.get_item_metadata(i))
		if q != p:
			other = q
			break
	var users := _terrains_with(p)
	for t in users:
		t.create_if_missing = t.create_if_missing and other != ""   # не создавать удаляемый мир заново
		t.world_path = other                # _reload: подгрузка остановлена, несохранённые правки удаляемого — отброшены
	_world = null
	if not users.is_empty():
		var ei = Engine.get_singleton(&"EditorInterface")
		if ei != null:
			ei.mark_scene_as_unsaved()
	# потоки подгрузки и файлы страниц отпускаются за кадр
	await get_tree().process_frame
	await get_tree().process_frame
	var abs := ProjectSettings.globalize_path(p)
	var err := OS.move_to_trash(abs)
	if err != OK:
		_msg("мир %s не удалён (%s) — возможно, файлы заняты; закройте его и попробуйте снова" % [abs, error_string(err)], true)
		return
	if _last_world() == p:
		_path.text = other
		_remember()
	if _path.text.strip_edges() == p:
		_path.text = other
	if p.begins_with("res://"):
		var ei = Engine.get_singleton(&"EditorInterface")
		if ei != null:
			ei.get_resource_filesystem().scan()
	_msg("мир %s удалён (в корзине)%s" % [p, "" if users.is_empty() else "; рельеф показывает %s" % (other if other != "" else "— (нет миров)")])
	on_terrain_changed()
	refresh_worlds()


func _on_world_reveal() -> void:
	var p := _path.text.strip_edges()
	if p == "":
		return
	var abs := ProjectSettings.globalize_path(p)
	if not DirAccess.dir_exists_absolute(abs):
		_msg("нет папки " + abs, true)
		return
	OS.shell_show_in_file_manager(abs)


func _build_landscape_ui() -> void:
	_title("Ландшафт (пресет)")
	var hint := Label.new()
	hint.text = "Пресет = поверхности + зоны + слои + переходы + климат. Применить — правила выделенного рельефа заменяются (краска и подсказки кистью остаются). Свои — «Сохранить как» (только отличия от выбранного) в res://presets/."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", 11)
	_page.add_child(hint)
	var row := HBoxContainer.new()
	_l_pick = OptionButton.new()
	_l_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_l_pick)
	row.add_child(_button("Применить", _on_landscape_apply))
	row.add_child(_button("⟳", _reload_presets, "Перечитать JSON пресетов"))
	_page.add_child(row)
	row = HBoxContainer.new()
	_l_name = LineEdit.new()
	_l_name.placeholder_text = "имя своего ландшафта"
	_l_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_l_name)
	row.add_child(_button("Сохранить как", _on_landscape_save, "Текущие зоны, слои, переходы и климат выделенного рельефа — как наследник выбранного пресета (только отличия)"))
	_page.add_child(row)
	_l_status = Label.new()
	_l_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_l_status.add_theme_font_size_override("font_size", 11)
	_page.add_child(_l_status)
	_fill_landscapes()


func _reload_presets() -> void:
	TerraPlugins.rescan()
	TerraPresets.shared(true)
	_fill_landscapes()
	_fill_brush_presets()
	_l_status.text = "пресеты перечитаны"


func _fill_landscapes() -> void:
	if _l_pick == null:
		return
	var t = plugin.terrain() if plugin else null
	var cur: String = t.landscape if t != null else "temperate"
	_l_pick.clear()
	var pr := TerraPresets.shared()
	for e in pr.landscape_list():
		_l_pick.add_item(str(e[1]))
		_l_pick.set_item_metadata(_l_pick.item_count - 1, e[0])
		if e[0] == cur:
			_l_pick.select(_l_pick.item_count - 1)
	if not pr.errors.is_empty():
		_l_status.text = "Пресеты: " + "; ".join(pr.errors)


func _on_landscape_apply() -> void:
	var t = plugin.terrain() if plugin else null
	if t == null or _l_pick.item_count == 0:
		_l_status.text = "Выделите TerraTerrain."
		return
	var id: String = _l_pick.get_item_metadata(_l_pick.selected)
	var t0 := Time.get_ticks_msec()
	if not t.apply_landscape(id):
		_l_status.text = "Нет пресета %s." % id
		return
	var ei = Engine.get_singleton(&"EditorInterface")
	if ei != null:
		ei.mark_scene_as_unsaved()
	_z_set = null
	_s_lib = null
	on_terrain_changed()
	_l_status.text = "Применён «%s» (%d мс): поверхностей %d, зон %d. Правила пересчитываются в фоне." % [
		_l_pick.get_item_text(_l_pick.selected), Time.get_ticks_msec() - t0, t.surface_library.count(), t.zone_set.zones.size()]


func _on_landscape_save() -> void:
	var t = plugin.terrain() if plugin else null
	if t == null or t.zone_set == null:
		_l_status.text = "Выделите TerraTerrain."
		return
	var nm := _l_name.text.strip_edges()
	if nm == "":
		_l_status.text = "Введите имя."
		return
	var id := nm.to_lower().replace(" ", "_")
	var parent: String = _l_pick.get_item_metadata(_l_pick.selected) if _l_pick.item_count > 0 else ""
	var err := TerraPresets.shared().save_landscape(id, nm, parent, t.zone_set, t.surface_library, t.landscape_extra())
	if err != OK:
		_l_status.text = "Не сохранено: %s" % error_string(err)
		return
	t.landscape = id
	_fill_landscapes()
	var ei = Engine.get_singleton(&"EditorInterface")
	if ei != null:
		ei.get_resource_filesystem().scan()
	_l_status.text = "Сохранён «%s» в %s (наследник «%s»)." % [nm, TerraPresets.USER_FILE, parent]


func _build_surface_ui() -> void:
	_title("Поверхности (TS6)")
	var hint := Label.new()
	hint.text = "Выберите поверхность — кисть станет «Покрасить». Ctrl+ЛКМ — стереть до «авто». Сила — доля за отпечаток."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", 11)
	_page.add_child(hint)
	_s_list = ItemList.new()
	_s_list.auto_height = true
	_s_list.max_columns = 2
	_s_list.same_column_width = true
	_s_list.fixed_icon_size = Vector2i(28, 28)
	_s_list.item_selected.connect(_on_surface_selected)
	_page.add_child(_s_list)
	var g := GridContainer.new()
	g.columns = 2
	_s_edge = _spin(g, "Рваный край", 0, 1, 0.3, 0.01)
	var l := Label.new()
	l.text = "Влажность"
	g.add_child(l)
	_s_wet = HSlider.new()
	_s_wet.min_value = 0
	_s_wet.max_value = 1
	_s_wet.step = 0.01
	_s_wet.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	g.add_child(_s_wet)
	_s_snow = _slider(g, "Снег (погода)", 0.0, 1.0, 0.0, 0.01)
	_s_snow.tooltip_text = "Снег слоем поверх всех материалов: рельеф, деревья, дороги. Сначала — в низинах материала и на гранях вверх, потом сплошь; на крутом материал проступает."
	_s_snow_wind = _slider(g, "Снег: ветер, °", -180.0, 180.0, 0.0, 1.0)
	l = Label.new()
	l.text = "Снег: способ"
	l.tooltip_text = "Как снег ложится на материал: осевший — в низины; свежий в штиль — шапками на выступах; пятнами — проталины; ветер — сдут с рёбер, надувы в ложбинах; мокрый — только на ровном, резкий край"
	g.add_child(l)
	_sn_style = OptionButton.new()
	for k in TerraSnow.STYLES:
		_sn_style.add_item(TerraSnow.STYLE_NAMES[k])
		_sn_style.set_item_metadata(_sn_style.item_count - 1, k)
	_sn_style.item_selected.connect(_on_snow_style)
	g.add_child(_sn_style)
	l = Label.new()
	l.text = "Снег: тонко"
	g.add_child(l)
	var fine_on := CheckBox.new()
	fine_on.text = "части способа"
	g.add_child(fine_on)
	_s_water = _spin(g, "Уровень воды, м", -100000, 12000, -100000, 0.1)
	l = Label.new()
	l.text = "Качество"
	g.add_child(l)
	_s_quality = OptionButton.new()
	for q in ["цвета", "текстуры", "+ анти-тайлинг, склоны"]:
		_s_quality.add_item(q)
	_s_quality.selected = 2
	g.add_child(_s_quality)
	l = Label.new()
	l.text = "Материал (лаборатория)"
	l.tooltip_text = "TS6c: выбранная поверхность — материал «Лаборатории материалов» (экран Terra → Материалы): тайлы Ванга без повтора"
	g.add_child(l)
	_s_mat = OptionButton.new()
	_s_mat.item_selected.connect(_on_surface_material)
	g.add_child(_s_mat)
	l = Label.new()
	l.text = "Переход, м (−1 — по виду)"
	l.tooltip_text = "Ширина перехода к соседней поверхности: камень — почти сразу (0.1), лесная подстилка — рвано на метры (3)"
	g.add_child(l)
	_s_trans = SpinBox.new()
	_s_trans.min_value = -1
	_s_trans.max_value = 20
	_s_trans.step = 0.05
	_s_trans.value_changed.connect(_on_surface_transition)
	g.add_child(_s_trans)
	l = Label.new()
	l.text = "Детали отсюда"
	l.tooltip_text = "Слой деталей поверх рельефа, источник — эта поверхность: листья / хвоя / камни лежат объектами, за краем — реже"
	g.add_child(l)
	_s_det = OptionButton.new()
	_s_det.item_selected.connect(func(_i): _on_surface_details())
	g.add_child(_s_det)
	l = Label.new()
	l.text = "…разносит за край, м"
	g.add_child(l)
	_s_reach = SpinBox.new()
	_s_reach.min_value = 0
	_s_reach.max_value = 30
	_s_reach.step = 0.5
	_s_reach.value = 4
	_s_reach.value_changed.connect(func(_v): _on_surface_details())
	g.add_child(_s_reach)
	_page.add_child(g)
	# снег тонко: части способа поверх пресета (значения — справа от ползунков, заголовки постоянные)
	_sn_fine_box = GridContainer.new()
	_sn_fine_box.columns = 2
	_sn_fine_box.visible = false
	fine_on.toggled.connect(func(on): _sn_fine_box.visible = on)
	for row in [["h_dir", "…высота материала", -1.0, 1.0, 0.05, "+1 — засыпает низины материала (осел), −1 — шапки на выступах (свежий, штиль), 0 — высота не важна"],
			["dust_w", "…пороша", 0.0, 1.0, 0.05, "Пороша пятнами на гранях, смотрящих вверх"],
			["dust_deg", "…грань вверх, °", 5.0, 80.0, 1.0, "Грань считается «вверх» до этого угла от горизонтали"],
			["noise_w", "…пятна по маске", 0.0, 1.0, 0.05, "Пятна по маске шума (проталины): доля площади ≈ количеству снега"],
			["noise_m", "…пятна, м", 0.1, 20.0, 0.1, "Размер пятен"],
			["edge", "…край", 0.01, 0.2, 0.01, "Ширина края засыпки: меньше — резче"],
			["shed_deg", "…сход, °", 20.0, 90.0, 1.0, "Круче этого угла (по детальной нормали) снег не держится"],
			["drape", "…сглаживание", 0.0, 1.0, 0.05, "Толстый снег сглаживает рельеф материала: 0 — повторяет, 1 — гладкий"],
			["curv", "…по форме", -10.0, 15.0, 0.5, "Крупная форма: в ложбинах больше, на рёбрах меньше (< 0 — наоборот); только рельеф"],
			["sparkle", "…искры", 0.0, 2.0, 0.05, "Искры льдинок вблизи"],
			["sss", "…рассеяние", 0.0, 1.0, 0.05, "Рассеяние света под поверхностью снега"]]:
		var sl := _slider(_sn_fine_box, row[1], row[2], row[3], float(TerraSnow.STYLES["settled"][row[0]]), row[4])
		sl.tooltip_text = row[5]
		var key: String = row[0]
		sl.value_changed.connect(func(_v): _on_snow_fine())
		_sn_fine[key] = sl
	l = Label.new()
	l.text = "…нормаль"
	l.tooltip_text = "Смешать — нормаль снега и материала по доле покрытия; сложить наклоны — рельеф материала проступает сквозь тонкий снег, без «плоского» края; заменить — снег своей нормалью, резко по краю"
	_sn_fine_box.add_child(l)
	_sn_nmode = OptionButton.new()
	for nm in ["смешать", "сложить наклоны", "заменить"]:
		_sn_nmode.add_item(nm)
	_sn_nmode.item_selected.connect(func(_i): _on_snow_fine())
	_sn_fine_box.add_child(_sn_nmode)
	_page.add_child(_sn_fine_box)
	# переходы поверхностей: способ смешивания
	var bg := GridContainer.new()
	bg.columns = 2
	l = Label.new()
	l.text = "Переходы: способ"
	l.tooltip_text = "По высоте — камень проступает из щелей почвы (по высоте материалов); линейно — мягко по весам (как splat-маска); резко — сильнейший слой без смешивания (стилизация, проверка границ)"
	bg.add_child(l)
	_bl_mode = OptionButton.new()
	for nm in ["по высоте", "линейно", "резко"]:
		_bl_mode.add_item(nm)
	_bl_mode.item_selected.connect(func(i): _set_terrain(&"blend_mode", i))
	bg.add_child(_bl_mode)
	for row in [["blend_contrast", "Переходы: резкость", 0.25, 4.0, 1.0, 0.05, "Сильнее вклад высоты материала и уже порог смешивания"],
			["blend_noise", "Переходы: шум края", 0.0, 1.0, 0.0, 0.01, "Рваность края шумом: к весу каждого слоя — свой шум"],
			["blend_noise_m", "…крупность, м", 0.05, 10.0, 0.8, 0.05, "Крупность шума края"]]:
		var sl := _slider(bg, row[1], row[2], row[3], row[4], row[5])
		sl.tooltip_text = row[6]
		var prop := StringName(row[0])
		sl.value_changed.connect(func(v): _set_terrain(prop, v))
		_bl[row[0]] = sl
	l = Label.new()
	l.text = "Переходы: рвано"
	bg.add_child(l)
	_bl_ragged = CheckBox.new()
	_bl_ragged.text = "широкие на метры"
	_bl_ragged.tooltip_text = "Широкие переходы (лес ↔ грязь) — рваные на метры: веса из смещённой шумом точки"
	_bl_ragged.button_pressed = true
	_bl_ragged.toggled.connect(func(on): _set_terrain(&"blend_ragged", on))
	bg.add_child(_bl_ragged)
	_page.add_child(bg)
	_s_edge.value_changed.connect(func(_v): _to_brush())
	_s_wet.value_changed.connect(func(v): _set_terrain(&"wetness", v))
	_s_snow.value_changed.connect(func(v): _set_terrain(&"snow", v))
	_s_snow_wind.value_changed.connect(func(v): _set_terrain(&"snow_wind", v))
	_s_water.value_changed.connect(func(v): _set_terrain(&"water_level", v))
	_s_quality.item_selected.connect(func(i): _set_terrain(&"material_quality", i))


func _build_zones_ui() -> void:
	_title("Зоны и слои (TS6a)")
	var hint := Label.new()
	hint.text = "Поверхности по правилам: поля признаков → зоны → слои. Краска поверх; «авто» = правила. Подробно (кривые, слои) — «Набор в инспекторе»."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", 11)
	_page.add_child(hint)
	var row := HBoxContainer.new()
	_z_show = CheckButton.new()
	_z_show.text = "Показать зоны"
	_z_show.toggled.connect(func(v): _show_zones(v))
	row.add_child(_z_show)
	row.add_child(_button("Набор в инспекторе", _inspect_zone_set))
	_page.add_child(row)
	var g := GridContainer.new()
	g.columns = 2
	_z_sliders["sharpness"] = _slider(g, "Резкость границ", 0.2, 20.0, 3.0, 0.05)
	_z_sliders["ragged"] = _slider(g, "Рваность края", 0.0, 4.0, 0.8, 0.01)
	_z_sliders["ragged_scale"] = _slider(g, "Масштаб рваности, м", 2.0, 500.0, 60.0, 1.0)
	_z_sliders["sinuosity"] = _slider(g, "Извилистость, м", 0.0, 400.0, 30.0, 0.5)
	_z_sliders["sinuosity_scale"] = _slider(g, "Масштаб извилистости, м", 10.0, 3000.0, 250.0, 1.0)
	_z_sliders["min_patch"] = _slider(g, "Мин. пятно, м", 0.0, 200.0, 16.0, 0.5)
	_z_sliders["@soil_wetness"] = _slider(g, "Влажность почвы", 0.0, 1.0, 0.6, 0.01)
	_page.add_child(g)
	for k in _z_sliders:
		var key: String = k
		(_z_sliders[k] as HSlider).value_changed.connect(func(v): _on_zone_slider(key, v))
	var hr := HBoxContainer.new()
	var hl := Label.new()
	hl.text = "Кисть «подтолкнуть»:"
	hr.add_child(hl)
	_z_hint = OptionButton.new()
	_z_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_z_hint.tooltip_text = "Зона для кисти «Правила: подтолкнуть зону» (там правила охотнее выбирают её; Ctrl — снять)"
	_z_hint.item_selected.connect(_on_zone_hint)
	hr.add_child(_z_hint)
	_page.add_child(hr)
	var hr2 := HBoxContainer.new()
	hr2.add_child(_button("Мокрее", func(): _set_hint_op(TerraBrush.Op.HINT_WET), "Кисть: правилам здесь мокрее (TWI выше) — грязь, болото, луг; Ctrl — суше"))
	hr2.add_child(_button("Каменистее", func(): _set_hint_op(TerraBrush.Op.HINT_ROCK), "Кисть: почва и покров тоньше, осыпь толще; Ctrl — мягче"))
	hr2.add_child(_button("Снять", func(): _set_hint_op(TerraBrush.Op.HINT_CLEAR), "Кисть: снять подсказки"))
	_page.add_child(hr2)
	var l := Label.new()
	l.text = "Зоны (вкл · смещение балла):"
	_page.add_child(l)
	_z_list = VBoxContainer.new()
	_page.add_child(_z_list)
	_z_status = Label.new()
	_z_status.add_theme_font_size_override("font_size", 11)
	_page.add_child(_z_status)


func _toggle(text: String, tip: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.toggled.connect(func(on: bool):
		if not _tool_sync:
			cb.call(on))
	return b


## Кнопка вкладки включает / выключает инструмент вьюпорта (выкл — «Курсор»).
func _tool_toggle(t: int, on: bool) -> void:
	if plugin == null:
		return
	if on:
		plugin.set_tool(t)
	elif plugin.tool == t:
		plugin.set_tool(plugin.Tool.NONE)


## Из плагина: инструмент сменился — кнопки вкладок по нему.
func on_tool_changed() -> void:
	if plugin == null:
		return
	_tool_sync = true
	var t: int = plugin.tool
	if _b_enabled != null:
		_b_enabled.button_pressed = t == plugin.Tool.TERRAIN
	if _e_brush_ch != null:
		_e_brush_ch.button_pressed = t == plugin.Tool.ERODE
		_e_brush_sc.button_pressed = t == plugin.Tool.SCREE
		_e_brush_rg.button_pressed = t == plugin.Tool.RIDGE
		_e_brush_rv.button_pressed = t == plugin.Tool.RIVER
	if _r_draw != null:
		_r_draw.button_pressed = t == plugin.Tool.ROAD
	if forest_ui != null:
		forest_ui.on_tool_changed(t)
	_tool_sync = false
	_erode_brush_pull()


func _erode_brush_push() -> void:
	if _tool_sync or plugin == null:
		return
	var b: TerraBrush = plugin.brush
	b.erode_depth = _e_b_depth.value
	b.radius = _e_b_radius.value
	b.strength = _e_b_strength.value
	sync_from_brush()
	if plugin.has_method("_sync_toolbar"):
		plugin._sync_toolbar()


func _erode_brush_pull() -> void:
	if plugin == null or _e_b_radius == null:
		return
	var b: TerraBrush = plugin.brush
	_tool_sync = true
	_e_b_radius.value = b.radius
	_e_b_strength.value = absf(b.strength)
	_e_b_depth.value = b.erode_depth
	_tool_sync = false


func _build_erosion_ui() -> void:
	_title("Эрозия (TS4)")
	var hint := Label.new()
	hint.text = "Вода и наносы: гидравлическая (трубы, Mei 2007) + термическая. Горы по стоку: рельеф участка — огибающая поднятия + огибающая: купол — массив, гряда — хребет, закон мощности потока режет ветвистые долины — хребты с отрогами (крупно: уровень 3–5, участок 4–16 км). Микрорельеф по зонам: кочки, тропы скота, вывалы деревьев, промоины, морозные полигоны, глыбы — по весам зон (уровень 0, участок до 1–2 км). Дюны: песок поверх рельефа участка, ветер (уровень 2–3, участок 1–4 км; свипы — «Итераций»). Ледники: выше границы питания копится лёд, течёт по долинам — кары, троги, морены (уровень 3–5, участок 4–16 км; циклы — «Итераций», ~60). Снег: по высоте, сход с крутого, наметание за гребнями, карнизы (уровень 1–3). Разлом: линия через точку участка — сброс, взброс, сдвиг, грабен, горст, рифт (участок — больше длины разлома). Участок вокруг курсора (последняя точка над рельефом) или камеры; край плавно сходит на нет. Ctrl+Z — отмена."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", 11)
	_page.add_child(hint)
	var g := GridContainer.new()
	g.columns = 2
	var ml := Label.new()
	ml.text = "Модель"
	g.add_child(ml)
	_e_model = OptionButton.new()
	_e_model.add_item("вода и наносы (трубы)")
	_e_model.add_item("горы по стоку (поднятие → хребты)")
	_e_model.add_item("микрорельеф по зонам (до метра)")
	_e_model.add_item("дюны (ветер и песок)")
	_e_model.add_item("ледники (троги, кары, морены)")
	_e_model.add_item("снег (сход, наметание, карнизы)")
	_e_model.add_item("разлом (сброс, сдвиг, грабен …)")
	_e_model.add_item("вулкан (конус, кальдера, лава)")
	_e_model.add_item("карст и пещеры (воронки, ходы, трубки)")
	_e_model.tooltip_text = "Горы по стоку: рельеф участка — огибающая поднятия (пятно — массив, гряда — хребет); закон мощности потока прорезает ветвистые долины, остаются хребты с отрогами. Крупно: уровень 3–5, участок 4–16 км."
	_e_model.item_selected.connect(func(_i): _erosion_rows())
	g.add_child(_e_model)
	_e_level = _spin(g, "Уровень (шаг 2^ур м)", 0, 8, 1, 1)
	_e["size"] = _slider(g, "Размер участка, м", 128.0, 32768.0, 1024.0, 16.0)
	_e["iterations"] = _slider(g, "Итераций", 10.0, 3000.0, 400.0, 10.0)
	var c0 := g.get_child_count()
	_e["rain"] = _slider(g, "Дождь, м/шаг", 0.001, 0.05, 0.012, 0.001)
	_e["capacity"] = _slider(g, "Ёмкость переноса", 0.02, 3.0, 0.4, 0.01)
	_e["dissolve"] = _slider(g, "Размыв", 0.01, 1.0, 0.3, 0.01)
	_e["deposit"] = _slider(g, "Осаждение", 0.01, 1.0, 0.3, 0.01)
	_e["max_erode"] = _slider(g, "Предел размыва, м/шаг", 0.005, 0.5, 0.05, 0.005)
	_e["thermal_rate"] = _slider(g, "Осыпание", 0.0, 1.0, 0.15, 0.01)
	for i in range(c0, g.get_child_count()):
		_e_pipe_nodes.append(g.get_child(i))
	c0 = g.get_child_count()
	var el := Label.new()
	el.text = "Огибающая (к рельефу)"
	g.add_child(el)
	_e_env = OptionButton.new()
	_e_env.add_item("нет — только рельеф участка")
	_e_env.add_item("купол — массив")
	_e_env.add_item("гряда — хребет")
	_e_env.add_item("плато — столовые горы, каньоны")
	_e_env.tooltip_text = "Прибавить к рельефу участка поднятие: купол (массив с радиальными долинами) или гряду (хребет с отрогами по обе стороны). Рельеф участка тоже поднимается — пятна и гряды, сделанные кистями, тоже станут горами."
	g.add_child(_e_env)
	_e["env_height"] = _slider(g, "Огибающая: высота, м", 100.0, 6000.0, 1500.0, 50.0)
	_e["env_angle"] = _slider(g, "Огибающая: направление гряды, °", -90.0, 90.0, 30.0, 1.0)
	_e["env_width"] = _slider(g, "Огибающая: ширина (доля участка)", 0.05, 0.6, 0.25, 0.01)
	_e["env_length"] = _slider(g, "Огибающая: длина гряды (доля)", 0.2, 1.0, 0.8, 0.05)
	_e["maturity"] = _slider(g, "Зрелость (молодые — старые)", 0.05, 2.0, 0.7, 0.05)
	_e["uplift"] = _slider(g, "Поднятие продолжается (доля)", 0.0, 1.0, 1.0, 0.05)
	var sl := Label.new()
	sl.text = "Породы (пласты)"
	g.add_child(sl)
	_e_strata = OptionButton.new()
	for id in TerraErosionJob.STRATA_IDS:
		_e_strata.add_item(TerraErosionJob.STRATA_PRESETS[id]["name"])
	_e_strata.tooltip_text = "Пласты разной твёрдости: твёрдые размываются медленнее и держат обрыв (карнизы, столовые горы, ступени каньона), мягкие осыпаются. Выбор пачки ставит её наклон и изгиб, а для плато — «поднятие продолжается» 0 и зрелость 0.2 (плато поднято раньше и теперь размывается: сначала каньоны, позже — столовые горы и останцы)."
	_e_strata.item_selected.connect(func(i: int): _strata_preset(i))
	g.add_child(_e_strata)
	_e["st_thick"] = _slider(g, "Пласты: толщина ×", 0.2, 5.0, 1.0, 0.05)
	_e["st_dip"] = _slider(g, "Пласты: наклон, °", 0.0, 45.0, 0.0, 0.5)
	_e["st_dir"] = _slider(g, "Пласты: направление наклона, °", -180.0, 180.0, 0.0, 1.0)
	_e["st_warp"] = _slider(g, "Пласты: изгиб (складки), м", 0.0, 1000.0, 0.0, 10.0)
	_e["st_offset"] = _slider(g, "Пласты: сдвиг по высоте, м", 0.0, 500.0, 0.0, 1.0)
	_e["smooth"] = _slider(g, "Сглаженность склонов", 0.0, 1.5, 0.45, 0.05)
	_e["m"] = _slider(g, "Вогнутость русел", 0.3, 0.7, 0.45, 0.01)
	_e["gamma"] = _slider(g, "Резкость огибающей", 0.3, 3.0, 1.0, 0.05)
	_e["fold"] = _slider(g, "Складки спектра в поднятии", 0.0, 1.0, 0.0, 0.05)
	_e["height_k"] = _slider(g, "Высота гор, × исходной", 0.2, 3.0, 1.0, 0.05)
	_e["rough"] = _slider(g, "Ветвистость (шероховатость)", 0.0, 0.2, 0.03, 0.005)
	_e["wander"] = _slider(g, "Разброс стока", 0.0, 1.0, 1.0, 0.05)
	var zkl := Label.new()
	zkl.text = "Зоны: размываемость"
	g.add_child(zkl)
	_e_zone_k = CheckBox.new()
	_e_zone_k.text = "учитывать (лес держит грунт)"
	_e_zone_k.tooltip_text = "Размываемость зон (relief.erode_k в пресете зоны) — множитель K: лес держит грунт корнями (0.35), лёсс степи размывается (2), скалы — 0.4. Нужны зоны у рельефа (ландшафт)."
	g.add_child(_e_zone_k)
	for i in range(c0, g.get_child_count()):
		_e_spl_nodes.append(g.get_child(i))
	c0 = g.get_child_count()
	_e["micro_strength"] = _slider(g, "Микрорельеф: сила ×", 0.0, 3.0, 1.0, 0.05)
	for i in range(c0, g.get_child_count()):
		_e_micro_nodes.append(g.get_child(i))
	c0 = g.get_child_count()
	var dl := Label.new()
	dl.text = "Дюны: вид (ветер)"
	g.add_child(dl)
	_e_dune = OptionButton.new()
	for nm in ["барханы — один ветер, мало песка", "поперечные гряды — один ветер, много песка",
			"продольные (сейфы) — два ветра под углом", "звёздчатые — ветер со всех сторон"]:
		_e_dune.add_item(nm)
	_e_dune.tooltip_text = "Автомат Вернера: ветер срывает плиты песка и несёт прыжками, в ветровой тени за гребнем песок оседает, круче угла откоса осыпается. Вид задаёт ветер и количество песка (выбор ставит песок по шагу сетки и число свипов)."
	_e_dune.item_selected.connect(func(i: int): _dune_preset(i))
	g.add_child(_e_dune)
	_e["dune_dir"] = _slider(g, "Дюны: ветер дует на, °", -180.0, 180.0, 0.0, 1.0)
	_e["dune_sand"] = _slider(g, "Дюны: песка (слой), м", 0.1, 60.0, 8.0, 0.1)
	_e["dune_jump"] = _slider(g, "Дюны: прыжок песка, клеток", 1.0, 10.0, 2.0, 0.5)
	_e["dune_star"] = _slider(g, "Звёздчатые: шаг между, м", 100.0, 3000.0, 700.0, 10.0)
	var dzl := Label.new()
	dzl.text = "Дюны: песок по зонам"
	g.add_child(dzl)
	_e_dune_zone = CheckBox.new()
	_e_dune_zone.text = "только в песчаной пустыне и на пляже"
	g.add_child(_e_dune_zone)
	for i in range(c0, g.get_child_count()):
		_e_dune_nodes.append(g.get_child(i))
	c0 = g.get_child_count()
	_e["gl_ela"] = _slider(g, "Ледник: граница питания (доля перепада)", 0.1, 0.95, 0.55, 0.01)
	_e["gl_depth"] = _slider(g, "Ледник: глубина трогов, м", 10.0, 1000.0, 250.0, 5.0)
	_e["gl_cirque"] = _slider(g, "Ледник: кары (подрезание стенок)", 0.0, 1.0, 0.5, 0.05)
	_e["gl_moraine"] = _slider(g, "Ледник: морены (доля размытого)", 0.0, 1.0, 0.2, 0.05)
	var kil := Label.new()
	kil.text = "Ледник: лёд"
	g.add_child(kil)
	_e_keep_ice = CheckBox.new()
	_e_keep_ice.text = "оставить лёд (иначе — после ухода ледника)"
	g.add_child(_e_keep_ice)
	for i in range(c0, g.get_child_count()):
		_e_glacier_nodes.append(g.get_child(i))
	c0 = g.get_child_count()
	_e["sn_line"] = _slider(g, "Снег: снеговая линия, м", -500.0, 8000.0, 1800.0, 10.0)
	_e["sn_grad"] = _slider(g, "Снег: прирост, м на 100 м выше", 0.05, 3.0, 0.6, 0.05)
	_e["sn_max"] = _slider(g, "Снег: наибольшая толщина, м", 0.2, 20.0, 6.0, 0.1)
	_e["sn_shed"] = _slider(g, "Снег: держится до уклона, °", 35.0, 75.0, 50.0, 1.0)
	_e["sn_wind"] = _slider(g, "Снег: ветер дует на, °", -180.0, 180.0, 0.0, 1.0)
	_e["sn_drift"] = _slider(g, "Снег: перенос ветром", 0.0, 1.0, 0.6, 0.05)
	_e["sn_cornice"] = _slider(g, "Снег: карнизы, м", 0.0, 8.0, 1.5, 0.1)
	_e["sn_full"] = _slider(g, "Снег: сплошной покров с глубины, м", 0.05, 2.0, 0.4, 0.05)
	var shl := Label.new()
	shl.text = "Снег: высота"
	g.add_child(shl)
	_e_snow_height = CheckBox.new()
	_e_snow_height.text = "толщу — в рельеф (сугробы, карнизы)"
	_e_snow_height.button_pressed = true
	_e_snow_height.tooltip_text = "Покров ложится слоем поверх материалов всегда (количество снега — в control map); толща снега дополнительно поднимает рельеф."
	g.add_child(_e_snow_height)
	for i in range(c0, g.get_child_count()):
		_e_snow_nodes.append(g.get_child(i))
	c0 = g.get_child_count()
	var fl := Label.new()
	fl.text = "Разлом: тип"
	g.add_child(fl)
	_e_fault = OptionButton.new()
	for nm in ["сброс — крыло опущено, блок наклонён", "взброс / надвиг — крыло поднято", "сдвиг — крылья вдоль линии",
			"грабен — полоса опущена", "горст — полоса поднята", "рифт — грабен с плечами"]:
		_e_fault.add_item(nm)
	_e_fault.tooltip_text = "Линия разлома — через точку участка (у курсора / камеры), направление и длина ниже; к концам смещение затухает. Уступ сглажен «возрастом». Ров — дроблёная порода по линии (по ней пойдёт долина: потом — горы по стоку или эрозия)."
	g.add_child(_e_fault)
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
	var fsl := Label.new()
	fsl.text = "Разлом: крыло"
	g.add_child(fsl)
	_e_fault_side = CheckBox.new()
	_e_fault_side.text = "другое (по умолчанию — справа по линии)"
	g.add_child(_e_fault_side)
	for i in range(c0, g.get_child_count()):
		_e_fault_nodes.append(g.get_child(i))
	c0 = g.get_child_count()
	var vl := Label.new()
	vl.text = "Вулкан: тип"
	g.add_child(vl)
	_e_volcano = OptionButton.new()
	for nm in ["стратовулкан — вогнутый конус", "щитовой — широкий пологий купол", "шлаковый конус — прямой, 32°",
			"кальдера — провал вершины"]:
		_e_volcano.add_item(nm)
	_e_volcano.tooltip_text = "Вулкан ставится в центр участка (у курсора / камеры). Участок расширяется до 2,2 радиуса основания, чтобы конус не обрезался. Тип задаёт типичные размеры — их можно поменять ниже."
	_e_volcano.item_selected.connect(func(i: int): _volcano_preset(i))
	g.add_child(_e_volcano)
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
	for i in range(c0, g.get_child_count()):
		_e_volcano_nodes.append(g.get_child(i))
	c0 = g.get_child_count()
	var kl := Label.new()
	kl.text = "Пещера: тип"
	g.add_child(kl)
	_e_cave = OptionButton.new()
	for nm in ["нет — только воронки и полье", "ветвистая — от воронок к источнику", "лабиринт — сеть по трещинам",
			"лавовая трубка — от курсора вниз"]:
		_e_cave.add_item(nm)
	_e_cave.selected = 1
	_e_cave.tooltip_text = "Ходы идут по трещинам (две системы и пласты), вода — от воронок-поноров к источнику у самой низкой точки края участка. Ходы ставятся в воксели (куски 32 м по клетке ниже), отдельным действием отмены после рельефа. Лавовая трубка — по линии падения от точки участка."
	g.add_child(_e_cave)
	_e["ka_density"] = _slider(g, "Воронки на км²", 0.0, 400.0, 40.0, 1.0)
	_e["ka_rmax"] = _slider(g, "Воронки: наибольший радиус, м", 3.0, 200.0, 30.0, 1.0)
	_e["ka_uvala"] = _slider(g, "Увалы (сросшиеся воронки)", 0.0, 1.0, 0.25, 0.05)
	_e["ka_polje"] = _slider(g, "Полье: радиус, м", 0.0, 5000.0, 0.0, 10.0)
	_e["ka_polje_d"] = _slider(g, "Полье: глубина, м", 5.0, 300.0, 40.0, 1.0)
	_e["ka_js"] = _slider(g, "Трещины: шаг, м", 5.0, 100.0, 25.0, 1.0)
	_e["ka_jdir"] = _slider(g, "Трещины: направление, °", -180.0, 180.0, 30.0, 1.0)
	_e["ka_bed"] = _slider(g, "Пласты: шаг, м", 2.0, 50.0, 10.0, 0.5)
	_e["ka_dip"] = _slider(g, "Пласты: наклон, °", 0.0, 30.0, 2.0, 0.5)
	_e["ka_roof"] = _slider(g, "Кровля: не тоньше, м", 2.0, 60.0, 10.0, 0.5)
	_e["ka_depth"] = _slider(g, "Толща известняка, м", 10.0, 500.0, 100.0, 5.0)
	_e["ka_rmin"] = _slider(g, "Ходы: радиус у истоков, м", 0.4, 5.0, 0.8, 0.1)
	_e["ka_rmaxc"] = _slider(g, "Ходы: радиус у источника, м", 0.8, 15.0, 3.5, 0.1)
	_e["ka_chambers"] = _slider(g, "Залы на развилках (доля)", 0.0, 1.0, 0.3, 0.05)
	_e["ka_inlets"] = _slider(g, "Входы (поноры), шт", 1.0, 30.0, 6.0, 1.0)
	_e["ka_maze_r"] = _slider(g, "Лабиринт: радиус, м", 20.0, 1000.0, 120.0, 5.0)
	_e["ka_tube_r"] = _slider(g, "Трубка: радиус, м", 1.0, 15.0, 4.0, 0.1)
	_e["ka_tube_len"] = _slider(g, "Трубка: длина, м", 50.0, 20000.0, 2000.0, 10.0)
	_e["ka_sky"] = _slider(g, "Трубка: окна в своде на км", 0.0, 20.0, 3.0, 0.5)
	_e["ka_levels"] = _slider(g, "Ярусы пещеры", 1.0, 5.0, 1.0, 1.0)
	_e["ka_level_drop"] = _slider(g, "Ярусы: шаг по высоте, м", 5.0, 150.0, 25.0, 1.0)
	_e["ka_fill"] = _slider(g, "Наносы по дну (доля радиуса)", 0.0, 1.0, 0.35, 0.05)
	_e["ka_blocks"] = _slider(g, "Глыбы обвала в залах", 0.0, 2.0, 0.6, 0.05)
	_e["ka_speleo"] = _slider(g, "Натёки на м²", 0.0, 3.0, 0.5, 0.05)
	_e["ka_vcell"] = _slider(g, "Воксели: клетка, м", 0.25, 2.0, 0.5, 0.05)
	_e["ka_stream"] = _slider(g, "Куски пещеры: собирать ближе, м (0 — всегда)", 0.0, 2000.0, 200.0, 10.0)
	var kol := Label.new()
	kol.text = "Пещера: входы"
	g.add_child(kol)
	_e_cave_open = CheckBox.new()
	_e_cave_open.text = "открыть шахты и выход к источнику"
	_e_cave_open.button_pressed = true
	g.add_child(_e_cave_open)
	var ksl := Label.new()
	ksl.text = "Пещера: ручей"
	g.add_child(ksl)
	_e_cave_stream = CheckBox.new()
	_e_cave_stream.text = "русло и вода по нижнему ярусу"
	_e_cave_stream.button_pressed = true
	g.add_child(_e_cave_stream)
	for i in range(c0, g.get_child_count()):
		_e_karst_nodes.append(g.get_child(i))
	_e["talus_deg"] = _slider(g, "Угол откоса, °", 20.0, 60.0, 40.0, 0.5)
	_e["feather"] = _slider(g, "Плавный край, м", 0.0, 2000.0, 96.0, 1.0)
	_page.add_child(g)
	_erosion_rows()
	var bt := Label.new()
	bt.text = "Кистью (сразу, под курсором)"
	bt.add_theme_color_override("font_color", Color(0.6, 0.8, 1.0))
	_page.add_child(bt)
	var br := HBoxContainer.new()
	_e_brush_ch = _toggle("Кисть: русла", "ЛКМ во вьюпорте — врезать русла по стоку (держать на месте — глубже). Ctrl+колесо — радиус, Shift+колесо — сила",
		func(on: bool): _tool_toggle(plugin.Tool.ERODE, on))
	br.add_child(_e_brush_ch)
	_e_brush_sc = _toggle("Кисть: осыпь", "ЛКМ во вьюпорте — осыпать склоны круче 30°. Ctrl+колесо — радиус",
		func(on: bool): _tool_toggle(plugin.Tool.SCREE, on))
	br.add_child(_e_brush_sc)
	_page.add_child(br)
	var br2 := HBoxContainer.new()
	_e_brush_rg = _toggle("Кисть: хребты", "F5: ЛКМ — поднять участок; гребни — по водоразделам (сток перевёрнутого рельефа), долины — врезание по стоку. Держать — выше и острее",
		func(on: bool): _tool_toggle(plugin.Tool.RIDGE, on))
	br2.add_child(_e_brush_rg)
	_e_brush_rv = _toggle("Кисть: река", "ЛКМ — провести реку, где нужно: русло по пути мыши, исток — выше конец, дно только вниз по течению (через бугор — каньон); ширина — радиус, глубина — 2 м × «Глубина ×». Река по стоку (где может быть) — в списке кистей на вкладке «Кисти»",
		func(on: bool): _tool_toggle(plugin.Tool.RIVER, on))
	br2.add_child(_e_brush_rv)
	_page.add_child(br2)
	_e_river_vox = CheckBox.new()
	_e_river_vox.text = "река: подмывы вокселями"
	_e_river_vox.tooltip_text = "В конце мазка реки — воксельные куски: подмытые внешние берега на изгибах, ниши под стенками каньона, котлы и ниши под уступами водопадов (отмена — отдельным действием)"
	_e_river_vox.button_pressed = true
	_e_river_vox.toggled.connect(func(on: bool):
		if plugin != null:
			plugin.brush.river_voxels = on)
	_page.add_child(_e_river_vox)
	var gb := GridContainer.new()
	gb.columns = 2
	_e_b_radius = _spin(gb, "Радиус кисти, м", 0.5, 2000, 20, 0.5)
	_e_b_strength = _spin(gb, "Сила (проходов)", 0.05, 20, 1, 0.05)
	_e_b_depth = _spin(gb, "Глубина ×", 0.1, 10, 1.5, 0.1)
	for c in [_e_b_radius, _e_b_strength, _e_b_depth]:
		(c as SpinBox).value_changed.connect(func(_v): _erode_brush_push())
	_page.add_child(gb)
	_e_b_stats = Label.new()
	_e_b_stats.add_theme_font_size_override("font_size", 11)
	_page.add_child(_e_b_stats)
	var at := Label.new()
	at.text = "Участок (в фоне, крупно)"
	at.add_theme_color_override("font_color", Color(0.6, 0.8, 1.0))
	_page.add_child(at)
	var row := HBoxContainer.new()
	row.add_child(_button("Размыть у курсора", func(): _erode(false)))
	row.add_child(_button("У камеры", func(): _erode(true)))
	row.add_child(_button("Стоп", func(): if _e_job: _e_job.cancel()))
	_page.add_child(row)
	_e_status = Label.new()
	_e_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_page.add_child(_e_status)


## Вид дюн → песок по шагу сетки уровня (барханы — меньше плиты, остальные — несколько плит) и свипы.
func _volcano_preset(i: int) -> void:
	var vp: Dictionary = VOLCANO_PRESETS[VOLCANO_TYPES[i]]
	for k in ["height", "radius", "crater_r", "crater_d", "caldera_r", "caldera_d"]:
		_e["vo_" + k].value = vp[k]
	_e["vo_yield"].value = vp["lava_yield"]


## Параметры вулкана из формы.
func volcano_dict() -> Dictionary:
	return {"type": VOLCANO_TYPES[_e_volcano.selected], "height": _e["vo_height"].value,
		"radius": _e["vo_radius"].value, "crater_r": _e["vo_crater_r"].value, "crater_d": _e["vo_crater_d"].value,
		"caldera_r": _e["vo_caldera_r"].value, "caldera_d": _e["vo_caldera_d"].value, "breach": _e["vo_breach"].value,
		"breach_dir": _e["vo_breach_dir"].value, "gullies": _e["vo_gullies"].value, "cones": int(_e["vo_cones"].value),
		"cone_h": _e["vo_cone_h"].value, "flows": int(_e["vo_flows"].value),
		"lava_volume": _e["vo_volume"].value * 1.0e6, "lava_yield": _e["vo_yield"].value,
		"seed": int(_seed.value) if _seed != null else 1}


## Параметры карста и пещеры из формы.
func karst_dict() -> Dictionary:
	return {"cave": CAVE_TYPES[_e_cave.selected], "density": _e["ka_density"].value,
		"doline_r_min": minf(5.0, _e["ka_rmax"].value * 0.5), "doline_r_max": _e["ka_rmax"].value,
		"uvala": _e["ka_uvala"].value, "polje_r": _e["ka_polje"].value, "polje_depth": _e["ka_polje_d"].value,
		"polje_dir": _e["ka_jdir"].value, "js": _e["ka_js"].value, "joint_dir": _e["ka_jdir"].value,
		"joint_angle": 80.0, "bed": _e["ka_bed"].value, "dip": _e["ka_dip"].value, "dip_dir": _e["ka_jdir"].value + 40.0,
		"roof": _e["ka_roof"].value, "depth": _e["ka_depth"].value, "r_min": _e["ka_rmin"].value,
		"r_max": maxf(_e["ka_rmin"].value, _e["ka_rmaxc"].value), "chambers": _e["ka_chambers"].value,
		"inlets": int(_e["ka_inlets"].value), "levels": int(_e["ka_levels"].value),
		"level_drop": _e["ka_level_drop"].value, "maze_r": _e["ka_maze_r"].value, "tube_r": _e["ka_tube_r"].value,
		"tube_length": _e["ka_tube_len"].value, "skylights": _e["ka_sky"].value,
		"open_inlets": _e_cave_open.button_pressed, "open_spring": _e_cave_open.button_pressed,
		"vox_cell": _e["ka_vcell"].value, "stream_dist": _e["ka_stream"].value, "decor": {"fill": _e["ka_fill"].value, "blocks": _e["ka_blocks"].value,
			"speleo": _e["ka_speleo"].value, "stream": 1.0 if _e_cave_stream.button_pressed else 0.0, "seed": int(_seed.value) if _seed != null else 1},
		"seed": int(_seed.value) if _seed != null else 1}


func _dune_preset(i: int) -> void:
	var sp := pow(2.0, _e_level.value) if _e_level != null else 4.0
	var t = plugin.terrain() if plugin else null
	if t != null and t.world != null:
		sp = t.world.spacing_at(int(_e_level.value))
	_e["dune_sand"].value = sp * [0.18, 2.0, 1.25, 2.5][i]
	_e["iterations"].value = [1200, 1200, 1500, 10][i]


## Пачка пород → её наклон и изгиб; для плато — размыв без нового поднятия, молодой.
func _strata_preset(i: int) -> void:
	var sp: Dictionary = TerraErosionJob.STRATA_PRESETS[TerraErosionJob.STRATA_IDS[i]]
	_e["st_dip"].value = float(sp.get("dip", 0.0))
	_e["st_dir"].value = float(sp.get("dip_dir", 0.0))
	_e["st_warp"].value = float(sp.get("warp", 0.0))
	if i > 0:
		_e["uplift"].value = 0.0
		_e["maturity"].value = 0.2


## Параметры пластов из формы (пусто — однородная порода).
func strata_dict() -> Dictionary:
	if _e_strata == null or _e_strata.selected <= 0:
		return {}
	var sp: Dictionary = TerraErosionJob.STRATA_PRESETS[TerraErosionJob.STRATA_IDS[_e_strata.selected]].duplicate(true)
	sp["thick_k"] = _e["st_thick"].value
	sp["dip"] = _e["st_dip"].value
	sp["dip_dir"] = _e["st_dir"].value
	sp["warp"] = _e["st_warp"].value
	sp["warp_scale"] = float(sp.get("warp_scale", 2500.0))
	sp["offset"] = _e["st_offset"].value
	return sp


func _erosion_rows() -> void:
	var mi := _e_model.selected if _e_model != null else 0
	for n in _e_pipe_nodes:
		n.visible = mi == 0
	for n in _e_spl_nodes:
		n.visible = mi == 1
	for n in _e_micro_nodes:
		n.visible = mi == 2
	for n in _e_dune_nodes:
		n.visible = mi == 3
	for n in _e_glacier_nodes:
		n.visible = mi == 4
	for n in _e_snow_nodes:
		n.visible = mi == 5
	for n in _e_fault_nodes:
		n.visible = mi == 6
	for n in _e_volcano_nodes:
		n.visible = mi == 7
	for n in _e_karst_nodes:
		n.visible = mi == 8
	# угол откоса — у вод и гор; у микрорельефа не нужен
	if _e.has("talus_deg"):
		var tl: Control = _e["talus_deg"].get_parent()
		tl.visible = mi <= 1
		tl.get_parent().get_child(tl.get_index() - 1).visible = mi <= 1


## Раздел 22: области — перо, правила по маске, операции с рельефом внутри, захват / перенос, разрезы.
func _build_areas_ui() -> void:
	_title("Области (перо)")
	var hint := Label.new()
	hint.text = "Контур пером: клик — точка, тянуть — кривая, клик в первую точку / Enter — замкнуть, Backspace — убрать точку, Esc — закончить. Ручки точек и кривых тянутся во вьюпорте (Alt — излом); вся область — W / E / R (перенос, поворот, масштаб; масштаб Y — высоты куска). Правила по области — в инспекторе узла или здесь."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", 11)
	_page.add_child(hint)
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
	_page.add_child(row)
	_a_list = ItemList.new()
	_a_list.auto_height = true
	_a_list.custom_minimum_size = Vector2(0, 40)
	_a_list.item_selected.connect(func(i: int):
		var n = _a_list.get_item_metadata(i)
		if n is Node and is_instance_valid(n):
			EditorInterface.get_selection().clear()
			EditorInterface.get_selection().add_node(n))
	_page.add_child(_a_list)
	_a_box = VBoxContainer.new()
	_page.add_child(_a_box)
	var g := GridContainer.new()
	g.columns = 2
	var l := Label.new()
	l.text = "Правило"
	g.add_child(l)
	_a_kind = OptionButton.new()
	for k in TerraArea.KIND_NAMES:
		_a_kind.add_item(k)
	_a_kind.item_selected.connect(func(i: int): _area_set(&"kind", i))
	g.add_child(_a_kind)
	var l2 := Label.new()
	l2.text = "Зона"
	g.add_child(l2)
	_a_zone = OptionButton.new()
	_a_zone.item_selected.connect(func(i: int): _area_set(&"zone_id", str(_a_zone.get_item_metadata(i))))
	g.add_child(_a_zone)
	_a_level = _spin(g, "Уровень правки", 0, 12, 0, 1)
	_a_amount = _spin(g, "Высота / амплитуда, м", -1e4, 1e4, 2.0, 0.1)
	_a_radius = _spin(g, "Радиус / масштаб, м", 0.5, 1e4, 8.0, 0.5)
	var l3 := Label.new()
	l3.text = "Вставка"
	g.add_child(l3)
	_a_mode = OptionButton.new()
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
	r2.add_child(_button("Эрозия", func(): _area_op("erode"), "Русла по стоку внутри области (глубина — «Сила»×2)"))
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
	_a_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_page.add_child(_a_status)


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
		var zs: TerraZoneSet = t.zone_set if t != null else null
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
	match op:
		"raise":
			snap = TerraAreaOps.raise(w, lv, poly, a.feather, _a_amount.value * sign)
			title = "поднять" if sign > 0.0 else "опустить"
		"flatten":
			snap = TerraAreaOps.flatten(w, lv, poly, a.feather, NAN, _a_gain.value)
			title = "выровнять"
		"smooth":
			snap = TerraAreaOps.smooth(w, lv, poly, a.feather, _a_radius.value, _a_gain.value)
			title = "сгладить"
		"noise":
			snap = TerraAreaOps.noise(w, lv, poly, a.feather, _a_amount.value, _a_radius.value * 4.0, randi())
			title = "шум"
		"erode":
			snap = TerraAreaOps.erode(w, lv, poly, a.feather, 2.0 * _a_gain.value, 24)
			title = "эрозия"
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
	if snap.has("error"):
		_a_status.text = snap["error"]
		return
	plugin.commit_snapshot("Terra: область — " + title, t, snap)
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


func _erode(at_camera: bool) -> void:
	var t = plugin.terrain() if plugin else null
	if t == null or t.world == null:
		_e_status.text = "Выделите TerraTerrain."
		return
	var model: String = ["pipes", "stream_power", "micro", "dunes", "glacier", "snow", "fault", "volcano", "karst"][_e_model.selected if _e_model != null else 0]
	if not TerraErosionJob.available(model):
		_e_status.text = "Нужна библиотека terracore %s+." % {"stream_power": "0.36", "micro": "0.38", "dunes": "0.39", "glacier": "0.40", "snow": "0.40", "fault": "0.41", "volcano": "0.42", "karst": "0.43"}.get(model, "0.4")
		return
	var tz = t.renderer.zones if t.renderer != null else null
	if model == "micro" and (tz == null or tz.zone_set == null):
		_e_status.text = "Микрорельеф берёт зоны рельефа: назначьте ландшафт (вкладка «Зоны»)."
		return
	if _e_job != null and _e_job.state == "running":
		_e_status.text = "Эрозия уже идёт."
		return
	var p := PackedFloat64Array()
	if at_camera or _last_hover_world.is_empty():
		var cam = t.renderer._find_camera() if t.renderer else null
		if cam == null:
			_e_status.text = "Нет камеры."
			return
		p = t.local_to_world(cam.global_position)
	else:
		p = _last_hover_world
	var job := TerraErosionJob.new(t.world)
	job.level = int(_e_level.value)
	job.cx = p[0]
	job.cz = p[2]
	job.size = _e["size"].value
	job.iterations = int(_e["iterations"].value)
	job.feather = _e["feather"].value
	job.model = model
	job.zones = tz
	if model == "karst":
		job.params = karst_dict()
	elif model == "volcano":
		job.params = volcano_dict()
		job.size = maxf(job.size, 2.2 * float(job.params["radius"]))
	elif model == "fault":
		job.params = {"type": FAULT_TYPES[_e_fault.selected], "angle": _e["ft_angle"].value,
			"length": _e["ft_length"].value, "bend": _e["ft_bend"].value, "throw": _e["ft_throw"].value,
			"offset": _e["ft_offset"].value, "width": _e["ft_width"].value, "scarp": _e["ft_scarp"].value,
			"block": _e["ft_block"].value, "shoulder": _e["ft_shoulder"].value, "trench": _e["ft_trench"].value,
			"side": -1 if _e_fault_side.button_pressed else 1}
	elif model == "glacier":
		job.params = {"ela_frac": _e["gl_ela"].value, "depth": _e["gl_depth"].value, "cirque": _e["gl_cirque"].value,
			"moraine": _e["gl_moraine"].value, "keep_ice": _e_keep_ice.button_pressed}
	elif model == "snow":
		job.params = {"snowline": _e["sn_line"].value, "grad": _e["sn_grad"].value, "max_depth": _e["sn_max"].value,
			"shed": _e["sn_shed"].value, "wind_dir": _e["sn_wind"].value, "drift": _e["sn_drift"].value,
			"cornice": _e["sn_cornice"].value, "seed": int(_seed.value) if _seed != null else 1,
			"cover": true, "snow_full": _e["sn_full"].value, "height": _e_snow_height.button_pressed}
	elif model == "dunes":
		var dd: float = _e["dune_dir"].value
		var winds := [[dd, 1.0]]
		if _e_dune.selected == 2:
			winds = [[dd - 65.0, 1.0], [dd + 65.0, 1.0]]
		elif _e_dune.selected == 3:
			winds = [[dd, 1.0], [dd + 125.0, 0.8], [dd + 240.0, 0.9]]
		job.params = {"sand": _e["dune_sand"].value, "jump": _e["dune_jump"].value, "winds": winds,
			"star": _e_dune.selected == 3, "star_spacing": _e["dune_star"].value,
			"seed": int(_seed.value) if _seed != null else 1}
		if _e_dune_zone.button_pressed:
			job.sand_zones = PackedStringArray(["desert_sand", "beach"])
	elif model == "micro":
		job.micro_strength = _e["micro_strength"].value
		job.micro_seed = int(_seed.value) if _seed != null else 1
	elif model == "stream_power":
		job.use_zone_k = _e_zone_k.button_pressed
		for k in ["maturity", "uplift", "smooth", "m", "gamma", "fold", "height_k", "rough", "wander", "talus_deg"]:
			job.params[k] = _e[k].value
		var st := strata_dict()
		if not st.is_empty():
			job.params["strata"] = st
		job.params["seed"] = int(_seed.value) if _seed != null else 1
		if _e_env.selected > 0:
			job.envelope = {"kind": ["", "dome", "range", "plateau"][_e_env.selected], "height": _e["env_height"].value,
				"angle": _e["env_angle"].value, "width": _e["env_width"].value, "length": _e["env_length"].value}
		if _e["fold"].value > 0.0:
			var sd := spectral_dict()
			sd["seed"] = job.params["seed"]
			job.params["spectral"] = sd
	else:
		for k in ["rain", "capacity", "dissolve", "deposit", "max_erode", "talus_deg", "thermal_rate"]:
			job.params[k] = _e[k].value
	job.params["sea_level"] = t.water_level if t.water_level > -10000.0 else -1.0e9
	if not job.start():
		_e_status.text = "Не удалось начать."
		return
	_e_job = job
	_e_terrain = t
	_e_status.text = "%s: %.0f × %.0f м у (%.0f, %.0f), шаг %.0f м …" % [{"stream_power": "Горы по стоку", "micro": "Микрорельеф", "dunes": "Дюны", "glacier": "Ледник", "snow": "Снег", "fault": "Разлом", "volcano": "Вулкан", "karst": "Карст"}.get(model, "Эрозия"), job.size, job.size, job.cx, job.cz,
		t.world.spacing_at(job.level)]


## Из плагина каждый кадр: прогресс и применение.
func poll_erosion() -> void:
	if _e_job == null:
		return
	var running := _e_job.state == "running"
	if running and not _e_job.poll():
		_e_status.text = "Эрозия: %d%% (%.1f с)" % [roundi(_e_job.progress * 100.0), _e_job.elapsed_ms / 1000.0]
		return
	if _e_job.state == "done":
		var snap := _e_job.snapshot
		_e_status.text = "Эрозия готова за %.1f с: изменено тайлов %d. Ctrl+Z — отмена, Ctrl+S — сохранить мир." % [
			_e_job.elapsed_ms / 1000.0, (snap["after"] as Dictionary).size()]
		if plugin and is_instance_valid(_e_terrain):
			plugin.commit_snapshot("Terra: эрозия", _e_terrain, snap)
			if _e_job.model == "karst" and not _e_job.caves.is_empty() and plugin.voxel_tool != null:
				var cv: Dictionary = _e_job.caves
				var r: Dictionary = plugin.voxel_tool.apply_caves(_e_terrain, cv, 32.0, float(_e_job.params.get("vox_cell", 0.5)),
					_e_job.params.get("decor", TerraCaves.DECOR), float(_e_job.params.get("stream_dist", 200.0)))
				_e_status.text += "\nПещера: %.0f м ходов, входов %d; воксельных кусков новых %d%s." % [float(cv.get("length", 0.0)),
					int(cv.get("inlets", 0)), (r["new"] as Array).size(),
					(", пропущено ходов %d (предел кусков)" % r["skipped"]) if int(r.get("skipped", 0)) > 0 else ""]
	elif _e_job.state == "cancelled":
		_e_status.text = "Эрозия остановлена — рельеф не изменён."
	_e_job = null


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


func _zone_terrain() -> Variant:
	var t = plugin.terrain() if plugin else null
	return t if t != null and t.zone_set != null else null


func _on_zone_slider(key: String, v: float) -> void:
	if _syncing:
		return
	var t = _zone_terrain()
	if t == null:
		return
	if key == "@soil_wetness":
		t.renderer.soil_wetness = v
		return
	t.zone_set.set(key, v)       # рендер заметит изменение подписи набора и пересчитает зоны


func _set_hint_op(op: int) -> void:
	if plugin == null:
		return
	plugin.brush.op = op
	plugin.brush.hint_value = 1.0
	if plugin.brush.strength > 1.0:
		plugin.brush.strength = 0.3
	sync_from_brush()


func _on_zone_hint(i: int) -> void:
	if plugin == null:
		return
	plugin.brush.hint_zone = i
	_set_hint_op(TerraBrush.Op.HINT_ZONE)


func _show_zones(on: bool) -> void:
	var t = plugin.terrain() if plugin else null
	if t == null or t.renderer == null:
		return
	if on:
		if _f_field != null:
			_f_field.selected = 0
		t.renderer.set_overlay("zones")
	else:
		t.renderer.set_overlay("")


func _inspect_zone_set() -> void:
	var t = _zone_terrain()
	var ei = Engine.get_singleton(&"EditorInterface")
	if t != null and ei != null:
		ei.inspect_object(t.zone_set)


## Ползунки и список зон — из набора выделенного рельефа.
func _fill_zones() -> void:
	var t = _zone_terrain()
	if t == null or _z_list == null:
		return
	var s: TerraZoneSet = t.zone_set
	_syncing = true
	for k in _z_sliders:
		if k == "@soil_wetness":
			_z_sliders[k].value = t.renderer.soil_wetness if t.renderer else 0.6
		else:
			_z_sliders[k].value = s.get(k)
	_syncing = false
	if s == _z_set and _z_list.get_child_count() == s.zones.size():
		return
	_z_set = s
	_z_hint.clear()
	for z in s.zones:
		_z_hint.add_item(z.name if z != null else "—")
	for ch in _z_list.get_children():
		ch.queue_free()
	for z in s.zones:
		if z == null:
			continue
		var zz: TerraZone = z
		var row := HBoxContainer.new()
		var sw := ColorRect.new()
		sw.color = zz.color
		sw.custom_minimum_size = Vector2(14, 14)
		row.add_child(sw)
		var cb := CheckBox.new()
		cb.text = zz.name
		cb.button_pressed = zz.enabled
		cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cb.toggled.connect(func(v): zz.enabled = v)
		row.add_child(cb)
		var sl := HSlider.new()
		sl.min_value = -3.0
		sl.max_value = 3.0
		sl.step = 0.05
		sl.value = zz.bias
		sl.custom_minimum_size = Vector2(80, 0)
		sl.tooltip_text = "Смещение балла зоны"
		sl.value_changed.connect(func(v): zz.bias = v)
		row.add_child(sl)
		_z_list.add_child(row)


## Строка состояния зон (раз в кадр из плагина — дёшево).
func show_zone_status() -> void:
	var t = _zone_terrain()
	if t == null or _z_status == null or t.renderer == null or t.renderer.zones == null:
		return
	var z: TerraZones = t.renderer.zones
	_z_status.text = "зоны: посчитано тайлов %d, последняя пачка %d за %.0f мс; уровни %d…%d" % [z.computed_tiles,
		z.last_batch_tiles, z.last_batch_ms, z.min_level(), z.max_level()]


var _v_curv: HSlider
var _v_curv_label: Label
var _v_pom: SpinBox
var _v_detail: OptionButton


func _on_detail(i: int) -> void:
	if _syncing:
		return
	var t = plugin.terrain() if plugin else null
	if t == null or t.renderer == null or t.renderer.surfaces == null:
		return
	var lib: TerraSurfaceLibrary = t.renderer.surfaces
	lib.wang_size = int(_v_detail.get_item_metadata(i))
	var t0 := Time.get_ticks_msec()
	lib.build()
	t.renderer.surfaces = lib
	if t.surface_library != lib:
		t.surface_library = lib
	print("Terra: детальность материалов %d — %d мс" % [lib.wang_size, Time.get_ticks_msec() - t0])


## Вид рельефа: кривизна планеты (× Земли, лог. шкала 0 … 10000) и параллакс вблизи.
func _build_view_ui() -> void:
	_title("Вид рельефа")
	var row := HBoxContainer.new()
	var l := Label.new()
	l.text = "Кривизна планеты"
	l.tooltip_text = "× Земли: 0 — плоско, 1 — Земля (R 6371 км), больше — меньше планета. Дальнее уходит за горизонт. Только вид: данные, коллизия, кисти — плоские."
	row.add_child(l)
	_v_curv = HSlider.new()
	_v_curv.min_value = -0.5          # левый край — «плоско»
	_v_curv.max_value = 4.0           # 10^4
	_v_curv.step = 0.01
	_v_curv.value = 0.0
	_v_curv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_v_curv.value_changed.connect(func(v: float):
		_set_terrain(&"planet_curvature", _curv_from_slider(v))
		_show_curv())
	row.add_child(_v_curv)
	_page.add_child(row)
	var row2 := HBoxContainer.new()
	_v_curv_label = Label.new()
	_v_curv_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_v_curv_label.add_theme_font_size_override("font_size", 11)
	row2.add_child(_v_curv_label)
	for p in [["Плоско", 0.0], ["Земля", 1.0], ["Луна", 3.67], ["×100", 100.0]]:
		row2.add_child(_button(p[0], func():
			_set_terrain(&"planet_curvature", p[1])
			_sync_view()))
	_page.add_child(row2)
	var g := GridContainer.new()
	g.columns = 2
	var dl := Label.new()
	dl.text = "Детальность материалов"
	dl.tooltip_text = "Атлас тайлов Ванга: 2048 — ~4 мм на тексель, 4096 — ~2 мм (по умолчанию), 8192 — ~1 мм (вплотную резко; ~90 МБ видеопамяти на материал, запекание дольше; повторно — из кэша)"
	g.add_child(dl)
	_v_detail = OptionButton.new()
	for it in [["2048 (~4 мм)", 2048], ["4096 (~2 мм)", 4096], ["8192 (~1 мм)", 8192]]:
		_v_detail.add_item(it[0])
		_v_detail.set_item_metadata(_v_detail.item_count - 1, it[1])
	_v_detail.item_selected.connect(_on_detail)
	g.add_child(_v_detail)
	_v_pom = _spin(g, "Параллакс вблизи, м (0 — выкл.)", 0, 20, 0, 0.5)
	_v_pom.value_changed.connect(func(v: float): _set_terrain(&"parallax_distance", v))
	_page.add_child(g)


static func _curv_from_slider(v: float) -> float:
	return 0.0 if v <= -0.49 else pow(10.0, v)


func _show_curv() -> void:
	if _v_curv_label == null:
		return
	var k := _curv_from_slider(_v_curv.value)
	if k <= 0.0:
		_v_curv_label.text = "Плоско (без кривизны)"
		return
	var r := 6371000.0 / k
	# горизонт с высоты 2 м: √(2Rh)
	_v_curv_label.text = "×%s Земли: R %s, горизонт с 2 м — %s" % [_num3(k), _len(r), _len(sqrt(2.0 * r * 2.0))]


## Три значащие цифры (в GDScript нет формата %g).
static func _num3(v: float) -> String:
	if v >= 100.0:
		return "%d" % roundi(v)
	if v >= 10.0:
		return "%.1f" % v
	if v >= 1.0:
		return "%.2f" % v
	return "%.3f" % v


static func _len(m: float) -> String:
	return ("%.0f м" % m) if m < 1000.0 else ("%s км" % _num3(m / 1000.0))


## Значения вида — из выделенного рельефа.
func _sync_view() -> void:
	var t = plugin.terrain() if plugin else null
	if t == null or _v_curv == null:
		return
	_syncing = true
	var k: float = t.planet_curvature
	_v_curv.value = -0.5 if k <= 0.0 else clampf(log(k) / log(10.0), -0.48, 4.0)
	_v_pom.value = t.parallax_distance
	if t.renderer != null and t.renderer.surfaces != null:
		for i in _v_detail.item_count:
			if int(_v_detail.get_item_metadata(i)) == t.renderer.surfaces.wang_size:
				_v_detail.select(i)
	_syncing = false
	_show_curv()


## Пресет способа снега: свои значения сбрасываются, ползунки частей — к пресету.
func _on_snow_style(i: int) -> void:
	if _syncing:
		return
	var t = plugin.terrain() if plugin else null
	if t == null:
		return
	t.snow_tune = {}
	t.snow_style = str(_sn_style.get_item_metadata(i))
	_syncing = true
	_sync_snow_style(t)
	_syncing = false


## Части способа: отличия от пресета → snow_tune рельефа.
func _on_snow_fine() -> void:
	if _syncing:
		return
	var t = plugin.terrain() if plugin else null
	if t == null:
		return
	var base: Dictionary = TerraSnow.STYLES.get(t.snow_style, TerraSnow.STYLES["settled"])
	var tune := {}
	for k in _sn_fine:
		var v: float = (_sn_fine[k] as HSlider).value
		if absf(v - float(base[k])) > 1e-4:
			tune[k] = v
	if _sn_nmode.selected != int(base["nmode"]):
		tune["nmode"] = _sn_nmode.selected
	t.snow_tune = tune


func _sync_snow_style(t) -> void:
	for i in _sn_style.item_count:
		if str(_sn_style.get_item_metadata(i)) == t.snow_style:
			_sn_style.selected = i
	var st := TerraSnow.resolve_style(t.snow_style, t.snow_tune)
	for k in _sn_fine:
		(_sn_fine[k] as HSlider).value = float(st[k])
	_sn_nmode.selected = int(st["nmode"])


func _set_terrain(prop: StringName, v) -> void:
	if _syncing:
		return
	var t = plugin.terrain() if plugin else null
	if t != null:
		t.set(prop, v)


## Палитра поверхностей из библиотеки выделенного рельефа (+ «Авто» — ластик).
func _fill_surfaces() -> void:
	var t = plugin.terrain() if plugin else null
	var lib: TerraSurfaceLibrary = t.renderer.surfaces if t != null and t.renderer != null else null
	if lib == null:
		lib = TerraSurfaceLibrary.default_library()
	if lib == _s_lib and _s_list.item_count > 0:
		_fill_surface_material()
		return
	_s_lib = lib
	_s_list.clear()
	for i in lib.count():
		var s := lib.surfaces[i]
		var c: Color = lib.mean_colors[i] if i < lib.mean_colors.size() else (s.color if s != null else Color.GRAY)
		var im := Image.create_empty(28, 28, false, Image.FORMAT_RGB8)
		im.fill(c)
		_s_list.add_item(s.name if s != null else "—", ImageTexture.create_from_image(im))
		_s_list.set_item_metadata(_s_list.item_count - 1, i)
	var ia := Image.create_empty(28, 28, false, Image.FORMAT_RGB8)
	ia.fill(Color(0.3, 0.3, 0.3))
	ia.fill_rect(Rect2i(4, 4, 20, 20), Color(0.24, 0.30, 0.12))
	_s_list.add_item("Авто (ластик)", ImageTexture.create_from_image(ia))
	_s_list.set_item_metadata(_s_list.item_count - 1, TerraControl.AUTO)
	if t != null:
		_syncing = true
		_s_wet.value = t.wetness
		_s_snow.value = t.snow
		_s_snow_wind.value = t.snow_wind
		_sync_snow_style(t)
		_bl_mode.selected = t.blend_mode
		for k in _bl:
			(_bl[k] as HSlider).value = t.get(k)
		_bl_ragged.button_pressed = t.blend_ragged
		_s_water.value = t.water_level
		_s_quality.selected = t.material_quality
		_syncing = false
	_fill_surface_material()


func _fill_surface_material() -> void:
	if _s_mat == null:
		return
	_syncing = true
	_s_mat.clear()
	_s_mat.add_item("— текстура / процедурная —")
	_s_mat.set_item_metadata(0, "")
	var cur := ""
	var si: int = plugin.brush.surface if plugin else -1
	if _s_lib != null and si >= 0 and si < _s_lib.count() and _s_lib.surfaces[si] != null:
		cur = _s_lib.surfaces[si].lab_material()
	for it in TerraPresets.shared().material_list():
		_s_mat.add_item(it[1])
		_s_mat.set_item_metadata(_s_mat.item_count - 1, it[0])
		if it[0] == cur:
			_s_mat.select(_s_mat.item_count - 1)
	_s_mat.disabled = si < 0 or _s_lib == null or si >= _s_lib.count()
	_s_mat.tooltip_text = "Сначала выберите поверхность в списке выше" if _s_mat.disabled else ""
	if _s_trans != null:
		var st: TerraSurfaceType = _s_lib.surfaces[si] if not _s_mat.disabled else null
		_s_trans.value = st.transition_m if st != null else -1.0
		_s_trans.editable = st != null
		_s_det.clear()
		_s_det.add_item("— нет —")
		_s_det.set_item_metadata(0, "")
		var cur_det := ""
		var dl := _detail_of(si)
		if dl != null:
			cur_det = dl.material_id
			_s_reach.value = dl.reach_m
		for it in TerraPresets.shared().material_list():
			var r := TerraMaterialLab.recipe(it[0])
			if r.get("detail", false) == true:
				_s_det.add_item(it[1])
				_s_det.set_item_metadata(_s_det.item_count - 1, it[0])
				if it[0] == cur_det:
					_s_det.select(_s_det.item_count - 1)
		_s_det.disabled = st == null
	_syncing = false


## Слой деталей, у которого выбранная поверхность — единственный источник (или null).
func _detail_of(si: int) -> TerraDetailLayer:
	if _s_lib == null:
		return null
	for dl in _s_lib.details:
		if dl != null and dl.source_surfaces.size() == 1 and dl.source_surfaces[0] == si:
			return dl
	return null


func _apply_library() -> void:
	var t = plugin.terrain()
	if t == null or t.renderer == null:
		return
	_s_lib.build()
	t.renderer.surfaces = _s_lib
	if t.surface_library != _s_lib:
		t.surface_library = _s_lib


func _on_surface_transition(v: float) -> void:
	if _syncing or plugin == null or _s_lib == null:
		return
	var si: int = plugin.brush.surface
	if si < 0 or si >= _s_lib.count() or _s_lib.surfaces[si] == null:
		return
	_s_lib.surfaces[si].transition_m = v
	var t = plugin.terrain()
	if t != null and t.renderer != null:
		t.renderer.surfaces = _s_lib      # параметры шейдера (без пересборки текстур)


func _on_surface_details() -> void:
	if _syncing or plugin == null or _s_lib == null:
		return
	var si: int = plugin.brush.surface
	if si < 0 or si >= _s_lib.count():
		return
	var id := str(_s_det.get_item_metadata(_s_det.selected))
	var dl := _detail_of(si)
	if id == "":
		if dl != null:
			_s_lib.details.erase(dl)
	else:
		if dl == null:
			dl = TerraDetailLayer.new()
			dl.source_surfaces = PackedInt32Array([si])
			_s_lib.details.append(dl)
		dl.material_id = id
		dl.name = _s_det.get_item_text(_s_det.selected)
		dl.reach_m = _s_reach.value
	_apply_library()


func _on_surface_material(i: int) -> void:
	if _syncing or plugin == null:
		return
	var t = plugin.terrain()
	var si: int = plugin.brush.surface
	if t == null or t.renderer == null or _s_lib == null or si < 0 or si >= _s_lib.count():
		return
	var s: TerraSurfaceType = _s_lib.surfaces[si]
	s.material_id = str(_s_mat.get_item_metadata(i))
	s.use_preset_material = s.material_id != ""      # «— текстура / процедурная —» — без материала пресета
	# детали, которые материал предлагает (лесная подстилка — листья, галька — камни …): первый слой — с этой
	# поверхности, если у неё ещё нет своего
	var sugg: Array = TerraMaterialLab.recipe(s.material_id).get("details", []) if s.material_id != "" else []
	if not sugg.is_empty() and _detail_of(si) == null and _s_lib.details.size() < 4:
		var dl := TerraDetailLayer.new()
		dl.material_id = str(sugg[0])
		dl.name = str(TerraMaterialLab.recipe(dl.material_id).get("name", dl.material_id))
		dl.source_surfaces = PackedInt32Array([si])
		_s_lib.details.append(dl)
	var t0 := Time.get_ticks_msec()
	_s_lib.build()
	t.renderer.surfaces = _s_lib
	if t.surface_library != _s_lib:
		t.surface_library = _s_lib       # сохраняется в сцене
	print("Terra: поверхность «%s» — материал «%s» (%d мс)" % [s.name, s.material_id, Time.get_ticks_msec() - t0])
	_s_lib = null
	_fill_surfaces()


func _on_surface_selected(i: int) -> void:
	if plugin == null:
		return
	plugin.brush.surface = int(_s_list.get_item_metadata(i))
	_fill_surface_material()
	plugin.brush.op = TerraBrush.Op.PAINT
	if plugin.brush.strength > 1.0:
		plugin.brush.strength = 0.3
	sync_from_brush()


func _fill_brush_presets() -> void:
	if _b_preset == null:
		return
	_b_preset.clear()
	_b_preset.add_item("— свой —")
	_b_preset.set_item_metadata(0, "")
	for e in TerraPresets.shared().brush_list():
		_b_preset.add_item(str(e[1]))
		_b_preset.set_item_metadata(_b_preset.item_count - 1, e[0])


func _on_brush_preset(i: int) -> void:
	var id: String = _b_preset.get_item_metadata(i)
	if id == "" or plugin == null:
		return
	plugin.brush.apply_preset(TerraPresets.shared().resolved("brushes", id))
	sync_from_brush()
	_b_stats.text = "кисть: %s" % _b_preset.get_item_text(i)


const BRUSH_IMG_DIR := "res://presets/brush_images"


func _on_brush_preset_save() -> void:
	if plugin == null:
		return
	var nm := _b_preset_name.text.strip_edges()
	if nm == "":
		_b_stats.text = "введите имя пресета кисти"
		return
	var id := "my_" + nm.to_lower().replace(" ", "_")
	# своя кисть из картинки — копия картинки рядом с пресетами (путь к исходнику мог быть вне проекта)
	var b: TerraBrush = plugin.brush
	if b.op == TerraBrush.Op.STAMP and b.stamp_path != "" and not b.stamp_path.begins_with(BRUSH_IMG_DIR):
		DirAccess.make_dir_recursive_absolute(BRUSH_IMG_DIR)
		if not FileAccess.file_exists(BRUSH_IMG_DIR.path_join(".gdignore")):
			var gi := FileAccess.open(BRUSH_IMG_DIR.path_join(".gdignore"), FileAccess.WRITE)   # без импорта в текстуры
			if gi != null:
				gi.close()
		var dst := BRUSH_IMG_DIR.path_join(id + "." + b.stamp_path.get_extension().to_lower())
		var ce := DirAccess.copy_absolute(ProjectSettings.globalize_path(b.stamp_path), ProjectSettings.globalize_path(dst))
		if ce != OK:
			_b_stats.text = "картинка кисти не скопирована (%s): %s" % [error_string(ce), b.stamp_path]
			return
		b.stamp_path = dst
	var err := TerraPresets.shared().save_brush(id, b.preset_dict(nm))
	_fill_brush_presets()
	for k in _b_preset.item_count:
		if _b_preset.get_item_metadata(k) == id:
			_b_preset.select(k)
	_b_stats.text = "пресет кисти «%s»: %s" % [nm, "сохранён в res://presets/my_brushes.json" if err == OK else error_string(err)]


func _build_fields_ui() -> void:
	_title("Поля признаков (TS5)")
	_f_field = OptionButton.new()
	_f_field.add_item("— раскраска выключена —")
	for t in TerraFields.TITLES:
		_f_field.add_item(t)
	_f_field.item_selected.connect(func(_i): _apply_overlay(true))
	_page.add_child(_f_field)
	var g := GridContainer.new()
	g.columns = 2
	_f_level = _spin(g, "Уровень полей", 0, 19, 1, 1)
	var l := Label.new()
	l.text = "Диапазон"
	g.add_child(l)
	_f_auto = CheckBox.new()
	_f_auto.text = "по умолчанию для поля"
	_f_auto.button_pressed = true
	g.add_child(_f_auto)
	_f_min = _spin(g, "мин", -1e6, 1e6, 0, 0.001)
	_f_max = _spin(g, "макс", -1e6, 1e6, 1, 0.001)
	_f_lat = _spin(g, "Широта, °", -89, 89, 50, 0.1)
	_f_water = _spin(g, "Уровень воды, м", -12000, 12000, 0, 0.1)
	_f_t0 = _spin(g, "T на уровне моря, °C", -50, 50, 12, 0.1)
	_page.add_child(g)
	_f_level.value_changed.connect(func(_v): _apply_overlay(false))
	_f_auto.toggled.connect(func(_v): _apply_overlay(false))
	_f_min.value_changed.connect(func(_v): _apply_overlay(false))
	_f_max.value_changed.connect(func(_v): _apply_overlay(false))
	for c in [_f_lat, _f_water, _f_t0]:
		(c as SpinBox).value_changed.connect(func(_v): _apply_field_params())
	_inspector = RichTextLabel.new()
	# 24.11: высота — постоянная, с прокруткой: fit_content растил панель на все строки инспектора (замер: вид 3D
	# 1772×2497 при экране высотой 1080 — проверяем, не панель ли раздувала окно редактора)
	_inspector.fit_content = false
	_inspector.scroll_active = true
	_inspector.bbcode_enabled = true
	_inspector.custom_minimum_size = Vector2(0, 140)
	_inspector.text = "Инспектор: наведите курсор на рельеф (узел TerraTerrain выделен)."
	_footer.add_child(_inspector)


func _apply_overlay(reset_range: bool) -> void:
	var t = plugin.terrain() if plugin else null
	if t == null or t.renderer == null:
		return
	var fi := _f_field.selected - 1
	if reset_range and fi >= 0:
		_syncing = true
		_f_min.value = TerraFields.RANGES[fi].x
		_f_max.value = TerraFields.RANGES[fi].y
		_syncing = false
	if _syncing:
		return
	var r := Vector2.ZERO if _f_auto.button_pressed else Vector2(_f_min.value, _f_max.value)
	t.renderer.set_overlay(TerraFields.NAMES[fi] if fi >= 0 else "", int(_f_level.value), r)


func _apply_field_params() -> void:
	var t = plugin.terrain() if plugin else null
	if t == null or t.fields == null:
		return
	t.fields.set_params({"latitude": _f_lat.value, "water_level": _f_water.value, "t0": _f_t0.value})
	if t.renderer.overlay != null:
		_apply_overlay(false)


## Значения полей под курсором (раз в 100 мс).
func show_inspector(t: TerraTerrain, local: Vector3) -> void:
	if _inspector == null or t.fields == null or Time.get_ticks_msec() - _insp_t < 100:
		return
	_insp_t = Time.get_ticks_msec()
	var w := t.local_to_world(local)
	_last_hover_world = w
	var lv := int(_f_level.value)
	var vals := t.fields.inspect(lv, w[0], w[2])
	var lines := PackedStringArray()
	lines.append("[b]x %.1f  z %.1f[/b]  h %.2f м  (поля уровня %d, шаг %.0f м)" % [w[0], w[2], w[1], lv,
		t.world.spacing_at(lv)])
	var cw := t.world.control_at(w[0], w[2])
	var lib: TerraSurfaceLibrary = t.renderer.surfaces if t.renderer != null else null
	var parts := PackedStringArray()
	var wts := TerraControl.weights(cw)
	for id in wts:
		if wts[id] <= 0.0:
			continue
		var nm: String = "авто" if id == TerraControl.AUTO else (lib.surfaces[id].name if lib != null and id < lib.count() else "#%d" % id)
		parts.append("%s %d%%" % [nm, roundi(wts[id] * 100.0)])
	lines.append("Поверхность: " + ", ".join(parts))
	if t.renderer != null and t.renderer.zones != null:
		var zi: Dictionary = t.renderer.zones.inspect(w[0], w[2])
		if not zi.is_empty():
			var zp := PackedStringArray()
			var zd: Dictionary = zi["zones"]
			var zk := zd.keys()
			zk.sort_custom(func(a, b): return zd[a] > zd[b])
			for k in zk:
				zp.append("%s %d%%" % [k, roundi(zd[k] * 100.0)])
			lines.append("Зоны: " + ", ".join(zp))
			var lp := PackedStringArray()
			var ld: Dictionary = zi["layers"]
			for k in ld:
				if ld[k] > 0.005 and ld[k] < 99.0:
					lp.append("%s %.2f м" % [k, ld[k]])
			lines.append("Слои: " + (", ".join(lp) if not lp.is_empty() else "порода"))
			var rw: int = zi["word"]
			var rp := PackedStringArray()
			var rws := TerraControl.weights(rw)
			for id in rws:
				if rws[id] > 0.0:
					rp.append("%s %d%%" % [lib.surfaces[id].name if lib != null and id < lib.count() else "#%d" % id, roundi(rws[id] * 100.0)])
			lines.append("Правила → %s; влажность почвы %d%%" % [", ".join(rp), roundi(((rw >> 20) & 15) / 15.0 * 100.0)])
	for i in TerraFields.F_COUNT:
		var v: float = vals[TerraFields.NAMES[i]]
		lines.append("%s: %s" % [TerraFields.TITLES[i], "…" if is_nan(v) else _g4(v)])
	_inspector.text = "\n".join(lines)


## 23.11: 4 значащие цифры (у String % нет «%g»: была ошибка форматирования на каждое движение мыши с кистью —
## печать ошибки со стеком в вывод редактора на каждый кадр).
static func _g4(v: float) -> String:
	var a := absf(v)
	if a == 0.0 or is_inf(v):
		return str(v)
	return String.num(v, clampi(3 - floori(log(a) / log(10.0)), 0, 8))


func _to_brush() -> void:
	if _syncing or plugin == null:
		return
	var b: TerraBrush = plugin.brush
	b.op = _b_op.selected
	b.radius = _b_radius.value
	b.strength = _b_strength.value
	b.hardness = _b_hard.value
	b.target = _b_target.value
	b.auto_target = _b_auto.button_pressed
	b.noise_freq = _b_freq.value
	b.stamp_height = _b_stamp_h.value
	b.stamp_rot = deg_to_rad(_b_stamp_rot.value)
	b.stamp_mode = _b_stamp_mode.selected
	b.direction = -1 if _b_dir.selected == 1 else 1
	var z := 0.5 if _b_stamp_zero.selected == 1 else 0.0
	if z != b.stamp_zero:
		b.stamp_zero = z
		b.stamp_build()
	_b_dir.disabled = not TerraBrush.has_direction(b.op)
	b.falloff = _b_falloff.selected
	b.power = _b_power.value
	b.terrace_step = _b_terrace.value
	b.erode_depth = _b_erode_depth.value
	b.edge_noise = _s_edge.value if _s_edge != null else b.edge_noise
	if b.op == TerraBrush.Op.SPECTRAL:
		# параметры спектра — из формы генератора (строки спектра видны и при этой кисти)
		b.spectral = spectral_dict()
	_gen_rows()
	if b.is_paint() and b.strength > 1.0:
		b.strength = 0.3
		_syncing = true
		_b_strength.value = 0.3
		_syncing = false


func sync_from_brush() -> void:
	if plugin == null:
		return
	var b: TerraBrush = plugin.brush
	_syncing = true
	_b_op.selected = b.op
	_b_radius.value = b.radius
	_b_strength.value = absf(b.strength)
	_b_hard.value = b.hardness
	_b_target.value = b.target
	_b_auto.button_pressed = b.auto_target
	_b_falloff.selected = b.falloff
	_b_power.value = b.power
	_b_terrace.value = b.terrace_step
	_b_erode_depth.value = b.erode_depth
	_b_stamp_h.value = b.stamp_height
	_b_stamp_mode.selected = b.stamp_mode
	_b_dir.selected = 1 if b.direction < 0 else 0
	_b_dir.disabled = not TerraBrush.has_direction(b.op)
	_b_stamp_zero.selected = 1 if b.stamp_zero > 0.0 else 0
	_b_freq.value = b.noise_freq
	if b.op == TerraBrush.Op.SPECTRAL:
		for k in b.spectral:
			if _spec.has(k):
				if _spec[k] is CheckBox:
					_spec[k].button_pressed = bool(b.spectral[k])
				else:
					_spec[k].value = float(b.spectral[k])
	_syncing = false
	_gen_rows()
	_erode_brush_pull()


func on_terrain_changed() -> void:
	if _b_status == null:
		return
	_sync_view()
	var t = plugin.terrain() if plugin else null
	if not TerraBrush.available():
		_b_status.text = "Кисти недоступны: не загружена библиотека terracore."
	elif t == null:
		_b_status.text = "Выделите в сцене узел TerraTerrain (добавить: «+» → TerraTerrain)."
	else:
		_b_status.text = "Правка: %s" % t.world_path
		_path.text = t.world_path
		refresh_worlds()
		if _f_field != null and _f_field.selected > 0:
			_apply_overlay(false)
	if _s_list != null:
		_fill_surfaces()
	_fill_zones()
	_fill_areas()
	if t != null and _l_pick != null and _l_pick.item_count > 0:
		for i in _l_pick.item_count:
			if _l_pick.get_item_metadata(i) == t.landscape:
				_l_pick.select(i)


func show_stats() -> void:
	if plugin == null or _b_stats == null:
		return
	var b: TerraBrush = plugin.brush
	_b_stats.text = "отпечаток: %.1f мс, тайлов %d" % [b.last_dab_us / 1000.0, b.last_dab_tiles]
	if b.is_erode() and _e_b_stats != null:
		_e_b_stats.text = "отпечаток: %.0f мс%s, изменение до %.2f м%s" % [b.last_dab_us / 1000.0,
			(", в очереди %d" % b.erode_queue_size()) if b.erode_busy() else "", b.last_erode_delta,
			"  (здесь нечему осыпаться — склоны положе 30°)" if b.op == TerraBrush.Op.ERODE_SCREE and b.last_erode_delta < 0.005 else ""]


func _on_save_terrain() -> void:
	var t = plugin.terrain() if plugin else null
	if t == null:
		_msg("не выделен TerraTerrain", true)
		return
	var err: Error = t.save()
	_msg("мир сохранён (%s)" % error_string(err), err != OK)


# ---------------- TS11: дороги ----------------

var _r_preset: OptionButton
var _r_age: HSlider
var _r_age_l: Label
var _r_width: SpinBox
var _r_veg: HSlider
var _r_status: Label
var _r_sync := false


func _build_roads_ui() -> void:
	_title("Дороги")
	var hint := Label.new()
	hint.text = "Дорога — узел TerraRoad (кривая) внутри рельефа. «Новая дорога» ставит её перед камерой; точки — инструменты кривой на панели 3D (добавить, двигать, ручки). Вид и старение — здесь или в инспекторе; лента перестраивается сама. «Подогнать рельеф» выравнивает землю под полотном (Ctrl+Z — отмена)."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", 11)
	_page.add_child(hint)
	var g := GridContainer.new()
	g.columns = 2
	var l := Label.new()
	l.text = "Вид"
	g.add_child(l)
	_r_preset = OptionButton.new()
	for it in TerraPresets.shared().road_list():
		_r_preset.add_item(str(it[1]))
		_r_preset.set_item_metadata(_r_preset.item_count - 1, it[0])
	_r_preset.item_selected.connect(func(_i): _road_push())
	g.add_child(_r_preset)
	var ral := Label.new()
	ral.text = "Старение"
	ral.tooltip_text = "0 — новая, 0.5 — старая (трещины, заплаты, колеи), 1 — разрушенная и заросшая"
	g.add_child(ral)
	var rar := HBoxContainer.new()
	rar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_r_age = HSlider.new()
	_r_age.min_value = 0.0
	_r_age.max_value = 1.0
	_r_age.step = 0.01
	_r_age.value = 0.3
	_r_age.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rar.add_child(_r_age)
	_r_age_l = Label.new()
	_r_age_l.text = "0.30"
	_r_age_l.custom_minimum_size = Vector2(44, 0)
	_r_age_l.clip_text = true
	rar.add_child(_r_age_l)
	_r_age.value_changed.connect(func(v):
		_r_age_l.text = "%.2f" % v
		_road_push())
	g.add_child(rar)
	var lv := Label.new()
	lv.text = "Зарастание ×"
	lv.tooltip_text = "Множитель растений (1 — по старению и поверхности, по которой идёт дорога)"
	g.add_child(lv)
	_r_veg = HSlider.new()
	_r_veg.min_value = 0.0
	_r_veg.max_value = 2.0
	_r_veg.step = 0.01
	_r_veg.value = 1.0
	_r_veg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_r_veg.value_changed.connect(func(_v): _road_push())
	g.add_child(_r_veg)
	_r_width = _spin(g, "Ширина, м (0 — по виду)", 0.0, 30.0, 0.0, 0.1)
	_r_width.value_changed.connect(func(_v): _road_push())
	_page.add_child(g)
	var row := HBoxContainer.new()
	_r_draw = _toggle("Рисовать дорогу", "Клик по рельефу — точка в конец выделенной дороги (нет выделенной — новая). Backspace — убрать последнюю точку, Enter / Esc — закончить. То же — «Дорога» на панели над видом 3D",
		func(on: bool): _tool_toggle(plugin.Tool.ROAD, on))
	row.add_child(_r_draw)
	row.add_child(_button("Новая дорога", _road_new, "Дорога из трёх точек перед камерой вида 3D (внутри выделенного TerraTerrain)"))
	row.add_child(_button("Подогнать рельеф", _road_conform, "Выровнять землю под выделенными дорогами (Ctrl+Z — отмена)"))
	_page.add_child(row)
	_r_status = Label.new()
	_r_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_r_status.add_theme_font_size_override("font_size", 11)
	_page.add_child(_r_status)
	if Engine.is_editor_hint():
		EditorInterface.get_selection().selection_changed.connect(_road_pull)


func _selected_roads() -> Array:
	var out := []
	if not Engine.is_editor_hint():
		return out
	for n in EditorInterface.get_selection().get_selected_nodes():
		if n is TerraRoad:
			out.append(n)
	return out


## Выделенная дорога → поля панели.
func _road_pull() -> void:
	var rs := _selected_roads()
	if rs.is_empty() or _r_preset == null:
		return
	var r: TerraRoad = rs[0]
	_r_sync = true
	for i in _r_preset.item_count:
		if str(_r_preset.get_item_metadata(i)) == r.preset:
			_r_preset.select(i)
	_r_age.value = r.aging
	_r_veg.value = r.vegetation_mul
	_r_width.value = r.width
	_r_sync = false
	_r_status.text = "%s: %.0f м, %s" % [r.name, float(r.last_stats.get("length", 0.0)), _r_preset.get_item_text(_r_preset.selected)]


## Поля панели → выделенные дороги (с отменой).
func _road_push() -> void:
	if _r_sync:
		return
	var rs := _selected_roads()
	if rs.is_empty():
		return
	var ur = plugin.get_undo_redo() if plugin else null
	var pid := str(_r_preset.get_item_metadata(_r_preset.selected)) if _r_preset.selected >= 0 else "asphalt"
	for r in rs:
		if ur != null:
			ur.create_action("Terra: дорога", UndoRedo.MERGE_ENDS, r)
			for pv in [["preset", pid], ["aging", _r_age.value], ["vegetation_mul", _r_veg.value], ["width", _r_width.value]]:
				ur.add_do_property(r, pv[0], pv[1])
				ur.add_undo_property(r, pv[0], r.get(pv[0]))
			ur.commit_action()
		else:
			r.preset = pid
			r.aging = _r_age.value
			r.vegetation_mul = _r_veg.value
			r.width = _r_width.value


func _road_new() -> void:
	var t = plugin.terrain() if plugin else null
	if t == null:
		for n in EditorInterface.get_selection().get_selected_nodes():
			if n is TerraRoad and n.terrain() != null:
				t = n.terrain()
	if t == null:
		_r_status.text = "Выделите в сцене TerraTerrain — дорога ставится внутрь него."
		return
	var vp := EditorInterface.get_editor_viewport_3d(0)
	var cam := vp.get_camera_3d() if vp != null else null
	var center := Vector3.ZERO
	var fwd := Vector3(0, 0, -1)
	if cam != null:
		var from: Vector3 = t.to_local(cam.global_position)
		var dir: Vector3 = (t.global_transform.basis.inverse() * -cam.global_basis.z).normalized()
		var hit = t.raycast_local(from, dir, 5000.0)
		center = hit if hit is Vector3 else from + dir * 40.0
		fwd = Vector3(dir.x, 0, dir.z).normalized() if Vector2(dir.x, dir.z).length() > 0.01 else Vector3(0, 0, -1)
	var side := fwd.cross(Vector3.UP).normalized()
	var r := TerraRoad.new()
	r.name = "Дорога"
	r.preset = str(_r_preset.get_item_metadata(_r_preset.selected)) if _r_preset.selected >= 0 else "asphalt"
	r.aging = _r_age.value
	r.vegetation_mul = _r_veg.value
	r.width = _r_width.value
	var c := Curve3D.new()
	c.add_point(center - fwd * 30.0)
	c.add_point(center + side * 3.0, -fwd * 10.0, fwd * 10.0)
	c.add_point(center + fwd * 30.0)
	r.curve = c
	var root := EditorInterface.get_edited_scene_root()
	var ur = plugin.get_undo_redo()
	ur.create_action("Terra: новая дорога")
	ur.add_do_method(t, &"add_child", r, true)
	ur.add_do_method(r, &"set_owner", root)
	ur.add_do_reference(r)
	ur.add_undo_method(t, &"remove_child", r)
	ur.commit_action()
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(r)
	_r_status.text = "Дорога добавлена: двигайте точки кривой (панель 3D: «Выбрать / двигать точки», «Добавить точку»)."


## Новая пустая дорога (вид — из полей вкладки) внутри рельефа t; выделяется. Для рисования кликами.
func road_create(t: TerraTerrain) -> TerraRoad:
	if t == null:
		return null
	var r := TerraRoad.new()
	r.name = "Дорога"
	r.preset = str(_r_preset.get_item_metadata(_r_preset.selected)) if _r_preset.selected >= 0 else "asphalt"
	r.aging = _r_age.value
	r.vegetation_mul = _r_veg.value
	r.width = _r_width.value
	r.curve = Curve3D.new()
	var root := EditorInterface.get_edited_scene_root()
	var ur = plugin.get_undo_redo()
	ur.create_action("Terra: новая дорога")
	ur.add_do_method(t, &"add_child", r, true)
	ur.add_do_method(r, &"set_owner", root)
	ur.add_do_reference(r)
	ur.add_undo_method(t, &"remove_child", r)
	ur.commit_action()
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(r)
	_r_status.text = "Новая дорога: кликайте по рельефу — точки; Backspace — убрать последнюю, Enter — закончить."
	return r


func _road_conform() -> void:
	var rs := _selected_roads()
	if rs.is_empty():
		_r_status.text = "Выделите дорогу (TerraRoad)."
		return
	var msg := []
	for r in rs:
		var s: Dictionary = r.conform_terrain()
		msg.append("%s: %s" % [r.name, s["error"] if s.has("error") else "%d отсчётов" % int(s.get("samples", 0))])
	_r_status.text = "Подгонка: " + ", ".join(msg) + ". Ctrl+Z — отмена."


func _title(t: String) -> void:
	var l := Label.new()
	l.text = t
	l.add_theme_color_override("font_color", Color(0.6, 0.8, 1.0))
	_page.add_child(l)


func _button(t: String, cb: Callable, tip := "") -> Button:
	var b := Button.new()
	b.text = t
	b.tooltip_text = tip
	b.pressed.connect(cb)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return b


func _spin(grid: GridContainer, label: String, lo: float, hi: float, v: float, step: float) -> SpinBox:
	var l := Label.new()
	l.text = label
	grid.add_child(l)
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = v
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(s)
	return s


func _last_world() -> String:
	if FileAccess.file_exists(LAST_WORLD):
		var p := FileAccess.get_file_as_string(LAST_WORLD).strip_edges()
		if p != "":
			return p
	return "res://worlds/synthetic"


func _remember() -> void:
	var f := FileAccess.open(LAST_WORLD, FileAccess.WRITE)
	if f:
		f.store_string(_path.text.strip_edges())


func _msg(t: String, err := false) -> void:
	if err:
		push_error("Terra: " + t)
	else:
		print("Terra: " + t)
	_show_info("[color=%s]%s[/color]\n" % ["#ff7070" if err else "#90e090", t])


func _ensure_world(create_if_missing := false) -> TerraWorld:
	var p := _path.text.strip_edges()
	var t = plugin.terrain() if plugin else null
	if t != null and t.world != null and t.world_path == p:
		_world = t.world          # тот же объект, что у рельефа: импорт / пирамида видны сразу, без двух писателей
		return _world
	if _world != null and _world.dir == p:
		return _world
	_world = TerraWorld.open(p)
	if _world == null and create_if_missing:
		_world = TerraWorld.create(p, {"name": p.get_file(), "spacing": _spacing.value, "levels": int(_levels.value)})
	if _world != null:
		_remember()
	return _world


func _on_open() -> void:
	_world = null
	if _ensure_world() == null:
		_msg("мира нет: " + _path.text, true)
	else:
		_show_info()


func _on_create() -> void:
	var nm := _new_name.text.strip_edges().replace("/", "_").replace("\\", "_")
	if nm == "":
		nm = ("island_%d" if _gen_type.selected == 1 else "world_%d") % int(_seed.value)
	var root := WORLDS_RES if _new_root.selected == 0 else WORLDS_USER
	var p := root.path_join(nm)
	if TerraWorld.open(p) != null:
		_msg("мир %s уже есть — другое имя, или выберите его в списке" % p, true)
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(p))
	var gen := _gen_dict()
	var w := TerraWorld.create(p, {"name": nm, "spacing": _spacing.value, "levels": int(_levels.value),
		"generator": gen})
	if w == null:
		_msg("не удалось создать " + p, true)
		return
	_path.text = p
	_remember()
	if root == WORLDS_RES:
		var ei = Engine.get_singleton(&"EditorInterface")
		if ei != null:
			ei.get_resource_filesystem().scan()
	if _gen_type.selected == 1:
		_msg("создан мир %s: остров T1, зерно %d, центр (%.0f, %.0f) м — у рельефа поставьте water_level = 0" % [p,
			int(_seed.value), _isl_x.value, _isl_z.value])
	else:
		_msg("создан мир %s: синтетика, зерно %d" % [p, int(_seed.value)])
	_on_world_use()
	var t = plugin.terrain() if plugin else null
	if t != null and _gen_type.selected == 1 and t.water_level < -10000.0:
		t.water_level = 0.0


func _on_pyramid() -> void:
	var w := _ensure_world()
	if w == null:
		_msg("сначала откройте мир", true)
		return
	var finest := -1
	for lv in w.levels:
		if not w.store.list_tiles(lv).is_empty():
			finest = lv
			break
	if finest < 0:
		_msg("на диске нет тайлов (синтетическому миру пирамида не нужна)", true)
		return
	var t0 := Time.get_ticks_msec()
	var n := w.build_pyramid(finest)
	w.save()
	_msg("пирамида над уровнем %d: %d тайлов за %d мс" % [finest, n, Time.get_ticks_msec() - t0])


func _on_compact() -> void:
	var w := _ensure_world()
	if w == null:
		return
	var pages := 0
	for lv in w.levels:
		var da := DirAccess.open(w.dir.path_join("L%d" % lv))
		if da == null:
			continue
		for f in da.get_files():
			if f.ends_with(".tpk"):
				var parts := f.trim_prefix("p_").trim_suffix(".tpk").split("_")
				w.store.compact(lv, Vector2i(int(parts[0]), int(parts[1])))
				pages += 1
	_msg("сжато страниц: %d" % pages)


func _on_demo() -> void:
	var t = plugin.terrain() if plugin else null
	if t != null and t.world != null:
		_path.text = t.world_path
		if t.is_dirty():
			t.save()             # демо читает мир с диска
	if _ensure_world() == null:
		_msg("мира нет: " + _path.text + " (создайте или импортируйте)", true)
		return
	_remember()
	EditorInterface.play_custom_scene("res://scenes/demo_streaming.tscn")


func _open_dialog(mode: String) -> void:
	_dlg_mode = mode
	_dlg.clear_filters()
	match mode:
		"world_dir":
			_dlg.file_mode = EditorFileDialog.FILE_MODE_OPEN_DIR
			_dlg.title = "Папка мира"
		"dem":
			_dlg.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
			_dlg.add_filter("*.json", "terra-dem (dem_to_raw.py)")
			_dlg.title = "DEM"
		"stamp":
			_dlg.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
			_dlg.add_filter(TerraPlugins.image_filter(), "Изображения (с плагинами Terra)")
			_dlg.title = "Своя кисть: карта высот или бамп (оттенки серого)"
		"heightmap":
			_dlg.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
			_dlg.add_filter(TerraPlugins.image_filter(), "Изображения (с плагинами Terra)")
			_dlg.add_filter("*.r16, *.raw", "raw u16")
			_dlg.add_filter("*.r32", "raw f32")
			_dlg.title = "Карта высот"
	_dlg.popup_file_dialog()


func _on_file(path: String) -> void:
	match _dlg_mode:
		"stamp":
			var img := TerraPlugins.load_image(path)
			if img == null or plugin == null:
				_msg("не читается: " + path, true)
				return
			plugin.brush.stamp_zero = 0.5 if _b_stamp_zero.selected == 1 else 0.0
			plugin.brush.set_stamp_image(img, path)
			_b_op.selected = TerraBrush.Op.STAMP
			_b_preset.select(0)
			_to_brush()
			_msg("своя кисть %s: %d×%d (%s)" % [path.get_file(), plugin.brush.stamp_size, plugin.brush.stamp_size,
				_b_stamp_zero.get_item_text(_b_stamp_zero.selected)])
			_b_stats.text = "своя кисть: %s — «Сохранить кисть», чтобы осталась в пресетах" % path.get_file()
		"world_dir":
			_path.text = path
			_on_world_use()
		"dem":
			var w := _ensure_world(true)
			var res := TerraIO.import_dem(w, path)
			if res.has("error"):
				_msg(str(res["error"]), true)
				return
			var n := w.build_pyramid(res["level"])
			w.save()
			_msg("DEM: %d тайлов на уровне %d, пирамида %d тайлов, %d мс" % [res["tiles"], res["level"], n, res["ms"]])
		"heightmap":
			var w := _ensure_world(true)
			var lv := int(_imp_level.value)
			var gx := TerraIO.snap(w, lv, _imp_x.value)
			var gz := TerraIO.snap(w, lv, _imp_z.value)
			var res: Dictionary
			var ext := path.get_extension().to_lower()
			if ext == "r16" or ext == "raw" or ext == "r32":
				res = TerraIO.import_raw(w, path, int(_raw_w.value), int(_raw_h.value), "r32" if ext == "r32" else "r16",
					lv, gx, gz, _imp_scale.value, _imp_offset.value)
			else:
				var img := TerraPlugins.load_image(path)
				if img == null:
					_msg("не читается: " + path, true)
					return
				res = TerraIO.import_image(w, img, lv, gx, gz, _imp_scale.value, _imp_offset.value)
			if res.has("error"):
				_msg(str(res["error"]), true)
				return
			var n := w.build_pyramid(lv)
			w.save()
			_msg("карта высот: %d тайлов на уровне %d (шаг %.2f м), пирамида %d" % [res["tiles"], lv, w.spacing_at(lv), n])
	_show_info()


func _show_info(prefix := "") -> void:
	if _info == null:
		return
	var t := prefix
	t += "Ядро: %s\n" % TerraNative.describe()
	var w := TerraWorld.open(_path.text.strip_edges()) if _world == null else _world
	if w == null:
		t += "Мир: нет (%s)\n" % _path.text
		_info.text = t
		return
	t += "[b]%s[/b]  шаг %.3f м, уровней %d (тайл L0 %.0f м … L%d %.1f км)\n" % [w.name, w.spacing, w.levels,
		w.tile_size(0), w.levels - 1, w.tile_size(w.levels - 1) / 1000.0]
	t += "Генератор: %s\n" % ("зерно %d" % int(w.generator.params["seed"]) if w.generator else "нет")
	if w.meta.has("geo"):
		t += "Геопривязка: %s\n" % str(w.meta["geo"])
	var counts := PackedStringArray()
	for lv in w.levels:
		var c := w.store.list_tiles(lv).size() if w.store else 0
		if c > 0:
			counts.append("L%d:%d" % [lv, c])
	t += "Тайлы на диске: %s\n" % (" ".join(counts) if not counts.is_empty() else "нет")
	_info.text = t
