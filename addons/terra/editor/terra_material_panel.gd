@tool
extends HSplitContainer
## TS6c: вкладка «Материалы» главного экрана Terra — «Лаборатория материалов». Слева рецепт: общие параметры,
## градиент цвета по высоте, стопка слоёв (вкл / выкл, порядок, удалить, добавить); справа превью: освещённо или
## каналы, участок (тайл / 4×4 м / 16×16 м / 50×50 м), солнце, сетка тайлов Ванга. Любая правка — пересчёт
## превью в фоне (разрешение превью), «Запечь» — полное; «Сохранить рецепт» — res://presets/my_materials.json,
## «Экспорт атласов» — res://materials/<id>/ (albedo / normal / extra PNG, height EXR, material.json).
## Превью — кадр материала как в рельефе: колесо — ближе / дальше у курсора (от 60 м до 3 см; ближе ~1 м
## проявляется микроуровень), тянуть — сдвиг, двойной щелчок — к участку из списка. Фото-образец — увеличение
## картинки (колесо, тянуть, двойной щелчок). Пипетка: открыли цвет (или пипетка рядом) — щелчок по
## превью берёт цвет материала в точке без освещения (Shift — как на экране), по фото — пиксель фото.

## Участок: ширина кадра, м (0 — один тайл рецепта). Дальше — колесом / ползунком «Кадр» непрерывно до 3 см.
const AREAS := [["1 тайл", 0.0], ["4×4 м", 4.0], ["16×16 м", 16.0], ["50×50 м", 50.0], ["30 см", 0.3]]
const VIEW_FAST := 384           ## пиксели во время прокрутки / сдвига
const PREVIEW_RES := 256
const VIEW_PX := 768

var rec := {}                 ## редактируемый рецепт (как в JSON)
var rec_id := ""
var lab := TerraMaterialLab.new()
var _pick: OptionButton
var _name: LineEdit
var _form: VBoxContainer
var _layers_box: VBoxContainer
const ZoomView := preload("res://addons/terra/editor/terra_zoom_view.gd")
var _view: Control              ## ZoomView — превью
var _photo: Control             ## ZoomView — фото-образец
var _views: HSplitContainer
var _pip_bar: HBoxContainer
var _pip_label: Label
var _pip_target: ColorPickerButton = null
var _pip_name := ""
var _hover_label: Label
var _view_meta := {}            ## как пиксель превью связан с миром (для пипетки)
var _photo_dlg: Window = null
var _photo_path := ""
const Material3D := preload("res://addons/terra/editor/terra_material_3d.gd")
var _view3d: Control             ## 3D-просмотр (POM / смещение)
var _dim: OptionButton           ## 2D / 3D
var _fit_win: Window = null      ## «Подбор по образцу»
var _fit: TerraMaterialFit = null
var _fit_task := -1
var _fit_result := {}
var _fit_ui := {}
var _fit_files := PackedStringArray()
var _fit_poll := 0.0
var _mode: OptionButton
var _area: OptionButton
var _sun: HSlider
var _grid: CheckBox
var _cam: HSlider               ## ширина кадра (лог. шкала, м) — непрерывное приближение (средний → микроуровень)
var _cam_label: Label
var view_w := 4.0               ## ширина кадра, м
var view_c := Vector2(1.0, 1.0) ## центр кадра, м (мир материала)
var _view_dirty := 0            ## 0 — нет, 1 — быстро (прокрутка), 2 — полностью
var _view_idle := 0.0
var _syncing_cam := false
var _micro: CheckBox
var _status: Label
var _dirty_t := -1.0           ## секунды до пересчёта (−1 — не нужно)
var _full := false             ## следующий пересчёт — полный
var _task := -1
var _result: Array = []
var _mutex := Mutex.new()
var _folded := {}              ## id слоя → свёрнут
var last_image: Image = null


func _ready() -> void:
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split_offset = 420
	var left := ScrollContainer.new()
	left.custom_minimum_size = Vector2(380, 0)
	left.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(left)
	_form = VBoxContainer.new()
	_form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_child(_form)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(right)
	var bar := HBoxContainer.new()
	right.add_child(bar)
	_mode = OptionButton.new()
	for m in TerraMaterialLab.MODES:
		_mode.add_item(m)
	_mode.item_selected.connect(func(_i): _recompose())
	_dim = OptionButton.new()
	_dim.add_item("2D")
	_dim.add_item("3D")
	_dim.tooltip_text = "3D — плоскость с POM / смещением: покрутить и оценить высоту деталей"
	_dim.item_selected.connect(func(i: int): set_3d(i == 1))
	bar.add_child(_dim)
	bar.add_child(_mode)
	_area = OptionButton.new()
	for a in AREAS:
		_area.add_item(a[0])
	_area.select(1)
	_area.item_selected.connect(func(i: int):
		var w: float = AREAS[i][1]
		set_view(w if w > 0.0 else lab.tile_m, Vector2(lab.tile_m, lab.tile_m) * 0.5 if w <= 0.0 else Vector2(1.0, 1.0)))
	bar.add_child(_area)
	var sl := Label.new()
	sl.text = "Солнце"
	bar.add_child(sl)
	_sun = HSlider.new()
	_sun.min_value = 0
	_sun.max_value = 360
	_sun.value = 315
	_sun.custom_minimum_size = Vector2(120, 0)
	_sun.value_changed.connect(func(_v): _recompose())
	bar.add_child(_sun)
	_grid = CheckBox.new()
	_grid.text = "Сетка тайлов"
	_grid.toggled.connect(func(_on): _view.queue_redraw())
	bar.add_child(_grid)
	var bar2 := HBoxContainer.new()
	right.add_child(bar2)
	_cam_label = Label.new()
	_cam_label.custom_minimum_size = Vector2(130, 0)
	bar2.add_child(_cam_label)
	_cam = HSlider.new()
	_cam.min_value = log(0.03) / log(10.0)
	_cam.max_value = log(60.0) / log(10.0)
	_cam.step = 0.005
	_cam.value = log(view_w) / log(10.0)
	_cam.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cam.tooltip_text = "Ширина кадра (то же — колесо над превью): ближе ~1 м проявляется микроуровень (как в рельефе вплотную)"
	_cam.value_changed.connect(func(v: float):
		if not _syncing_cam:
			set_view(pow(10.0, v), view_c, 1))
	bar2.add_child(_cam)
	_micro = CheckBox.new()
	_micro.text = "Микроуровень"
	_micro.button_pressed = true
	_micro.toggled.connect(func(_on): _recompose())
	bar2.add_child(_micro)
	var bake := Button.new()
	bake.text = "Запечь полностью"
	bake.pressed.connect(func(): schedule(true))
	bar.add_child(bake)
	var bar3 := HBoxContainer.new()
	right.add_child(bar3)
	bar3.add_child(_btn("Фото-образец…", open_photo, "Картинка рядом с превью — сравнить и взять цвета пипеткой"))
	bar3.add_child(_btn("Подобрать по образцу…", open_fit,
		"Текстура (фото или PBR-карты) не накладывается — ищутся настройки рецепта, дающие похожий материал"))
	bar3.add_child(_btn("Скрыть фото", func():
		_photo.visible = false))
	bar3.add_child(_btn("Вписать фото", func():
		if _photo.image != null:
			_photo.fit()))
	_hover_label = Label.new()
	_hover_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hover_label.add_theme_font_size_override("font_size", 11)
	bar3.add_child(_hover_label)
	_pip_bar = HBoxContainer.new()
	_pip_bar.visible = false
	_pip_label = Label.new()
	_pip_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pip_label.add_theme_color_override("font_color", Color(1.0, 0.85, 0.3))
	_pip_bar.add_child(_pip_label)
	_pip_bar.add_child(_btn("Готово", disarm))
	right.add_child(_pip_bar)
	_views = HSplitContainer.new()
	_views.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_views.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_child(_views)
	_view = ZoomView.new()
	_view.placeholder = "Запекание…"
	_view.external_nav = true
	_view.nav_zoom.connect(_on_nav_zoom)
	_view.nav_pan.connect(func(d: Vector2): set_view(view_w, view_c - d * view_w, 1))
	_view.nav_end.connect(func(): _view_dirty = 2)
	_view.overlay = _draw_grid
	_view.picked.connect(_on_view_picked)
	_view.hovered.connect(func(px: Vector2i, col: Color): _hover("Превью", px, col))
	_views.add_child(_view)
	_view3d = Material3D.new()
	_view3d.visible = false
	_view3d.relief_changed.connect(func(d: float, b: float):
		rec["relief"] = {"scale": snappedf(d, 0.01), "bump": snappedf(b, 0.01)}
		_status.text = "Рельеф материала: высота ×%.2f, нормали ×%.2f (сохраняется с рецептом; рельеф мира — после «Сохранить»)" % [d, b])
	_views.add_child(_view3d)
	_photo = ZoomView.new()
	_photo.visible = false
	_photo.picked.connect(func(_px: Vector2i, col: Color, _sh: bool): _apply_pick(col, "фото"))
	_photo.hovered.connect(func(px: Vector2i, col: Color): _hover("Фото", px, col))
	_views.add_child(_photo)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right.add_child(_status)
	_build_form_head()
	_fill_recipes()
	if _pick.item_count > 0:
		load_recipe(str(_pick.get_item_metadata(0)))
	set_process(true)


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	if _fit_task >= 0:
		_fit.cancel = true
		WorkerThreadPool.wait_for_task_completion(_fit_task)
		_fit_task = -1


func _build_form_head() -> void:
	var row := HBoxContainer.new()
	_pick = OptionButton.new()
	_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pick.item_selected.connect(func(i: int): load_recipe(str(_pick.get_item_metadata(i))))
	row.add_child(_pick)
	row.add_child(_btn("↺", func(): load_recipe(rec_id), "Сбросить к сохранённому"))
	_form.add_child(row)
	var row2 := HBoxContainer.new()
	_name = LineEdit.new()
	_name.placeholder_text = "Имя рецепта"
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row2.add_child(_name)
	row2.add_child(_btn("Сохранить", save_recipe, "В res://presets/my_materials.json"))
	row2.add_child(_btn("Экспорт", export_atlases, "Атласы тайлов в res://materials/<id>/"))
	_form.add_child(row2)


func _btn(t: String, cb: Callable, tip := "") -> Button:
	var b := Button.new()
	b.text = t
	b.tooltip_text = tip
	b.pressed.connect(cb)
	return b


func _fill_recipes() -> void:
	_pick.clear()
	for it in TerraPresets.shared().material_list():
		_pick.add_item(it[1])
		_pick.set_item_metadata(_pick.item_count - 1, it[0])


func load_recipe(id: String) -> void:
	rec_id = id
	rec = TerraMaterialLab.recipe(id)
	if rec.is_empty():
		return
	_name.text = str(rec.get("name", id))
	for i in _pick.item_count:
		if _pick.get_item_metadata(i) == id:
			_pick.select(i)
	_rebuild_form()
	schedule(false, 0.0)


# ---------------- форма ----------------

## Общие параметры по этапам естественного порядка (ключ → этап).
const GLOBAL_STAGE := {"tile_m": 1, "res": 1, "seed": 1, "wetness": 2, "wet_patch": 2, "wet_scale": 2, "variation": 3,
	"var_scale": 3, "cavity_dark": 3, "roughness": 7, "roughness_cavity": 7, "water_roughness": 10, "metal": 7}


func _globals_grid(stage: int) -> void:
	var g := GridContainer.new()
	g.columns = 2
	for p in TerraMaterialLab.GLOBALS:
		if int(GLOBAL_STAGE.get(p[0], 1)) == stage:
			_num(g, rec, p)
	if g.get_child_count() > 0:
		_form.add_child(g)
	else:
		g.free()


func _rebuild_form() -> void:
	# всё после двух строк заголовка — заново
	while _form.get_child_count() > 2:
		var c := _form.get_child(2)
		_form.remove_child(c)
		c.queue_free()
	var no := CheckBox.new()
	no.text = "Естественный порядок (основа → крупное → мелкое → гладкость → углы → следы → вода)"
	no.button_pressed = rec.get("natural_order", true) != false
	no.toggled.connect(func(v: bool):
		rec["natural_order"] = v
		_rebuild_form()
		schedule())
	_form.add_child(no)
	var natural: bool = no.button_pressed
	_section("1. " + TerraMaterialLab.STAGES[1])
	_globals_grid(1)
	var hr: Array = rec.get("height_range", [-0.02, 0.03])
	var g2 := GridContainer.new()
	g2.columns = 2
	_spin_into(g2, "Высота от, м", -0.1, 0.0, 0.0005, float(hr[0]), func(v):
		rec["height_range"] = [v, rec.get("height_range", hr)[1]]
		schedule())
	_spin_into(g2, "до, м", 0.0, 0.1, 0.0005, float(hr[1]), func(v):
		rec["height_range"] = [rec.get("height_range", hr)[0], v]
		schedule())
	_form.add_child(g2)
	var stops: Array = rec.get("gradient", [])
	for i in stops.size():
		var row := HBoxContainer.new()
		var t := SpinBox.new()
		t.min_value = 0
		t.max_value = 1
		t.step = 0.01
		t.value = float(stops[i][0])
		t.value_changed.connect(func(v):
			rec["gradient"][i][0] = v
			schedule())
		row.add_child(t)
		var cp := ColorPickerButton.new()
		cp.color = TerraMaterialLab._col(stops[i][1])
		cp.edit_alpha = false
		cp.custom_minimum_size = Vector2(80, 0)
		cp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cp.color_changed.connect(func(c: Color):
			rec["gradient"][i][1] = "#" + c.to_html(false)
			schedule())
		row.add_child(cp)
		_pipette_for(cp, "градиент, точка %d" % (i + 1), row)
		row.add_child(_btn("✕", func():
			(rec["gradient"] as Array).remove_at(i)
			_rebuild_form()
			schedule()))
		_form.add_child(row)
	_form.add_child(_btn("+ точка градиента", func():
		var gs: Array = rec.get("gradient", [])
		gs.append([1.0, "#808080"])
		rec["gradient"] = gs
		_rebuild_form()
		schedule()))
	_section("2. " + TerraMaterialLab.STAGES[2])
	_globals_grid(2)
	_section("3. " + TerraMaterialLab.STAGES[3])
	_globals_grid(3)
	_sprites_ui()
	_layers_box = VBoxContainer.new()
	var layers: Array = rec.get("layers", [])
	if natural:
		# слои — под своими этапами (порядок внутри этапа — как в рецепте)
		for st in range(4, 11):
			_section("%d. %s" % [st, TerraMaterialLab.STAGES[st]])
			if st == 7:
				_globals_grid(7)
			if st == 10:
				_globals_grid(10)
			for i in layers.size():
				if layers[i] is Dictionary and TerraMaterialLab.stage_of(layers[i]) == st:
					_layer_ui(i, layers[i])
			_form.add_child(_layers_box)
			_layers_box = VBoxContainer.new()
		_section("11. " + TerraMaterialLab.STAGES[11])
		var ml := Label.new()
		ml.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		ml.text = "Собирается из зерна и мелких трещин рецепта (тайл 0.1 м) — виден в превью ближе ~1 м и в 3D вплотную."
		ml.add_theme_font_size_override("font_size", 11)
		_form.add_child(ml)
	else:
		_section("Слои (сверху вниз — порядок применения)")
		_globals_grid(7)
		_globals_grid(10)
		_form.add_child(_layers_box)
		for i in layers.size():
			_layer_ui(i, layers[i])
	var add := OptionButton.new()
	add.add_item("+ Слой…")
	for op in TerraMaterialLab.OPS:
		add.add_item(TerraMaterialLab.OP_NAMES[op])
		add.set_item_metadata(add.item_count - 1, op)
	add.item_selected.connect(func(i: int):
		if i > 0:
			add_layer(str(add.get_item_metadata(i))))
	_form.add_child(add)


## Конструктор деталей: свои картинки (лист, шишка, мусор…) с долей, размером, толщиной, изгибом — их раскладывает
## слой «Свои детали». «Слой деталей» — рецепт для слоёв деталей рельефа (поверх поверхностей, объектами целиком).
func _sprites_ui() -> void:
	_section("Конструктор деталей")
	var dt := CheckBox.new()
	dt.text = "Слой деталей (лежит поверх поверхностей рельефа — листья, хвоя, камни)"
	dt.button_pressed = rec.get("detail", false) == true
	dt.toggled.connect(func(v: bool):
		rec["detail"] = v
		schedule())
	_form.add_child(dt)
	var sps: Array = rec.get("sprites", [])
	# масштаб: размер деталей относительно тайла основного материала (на что ляжет слой)
	var br := HBoxContainer.new()
	var bl := Label.new()
	bl.text = "Основа (масштаб)"
	br.add_child(bl)
	var base := OptionButton.new()
	base.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var base_id := str(rec.get("base_material", ""))
	base.add_item("тайл этого рецепта")
	base.set_item_metadata(0, "")
	for it in TerraPresets.shared().material_list():
		if TerraMaterialLab.recipe(it[0]).get("detail", false) != true:
			base.add_item(it[1])
			base.set_item_metadata(base.item_count - 1, it[0])
			if it[0] == base_id:
				base.select(base.item_count - 1)
	base.tooltip_text = "Тайл какого материала — мерка «% тайла» и образец ниже (лист маленький, ветка больше…)"
	base.item_selected.connect(func(k: int):
		rec["base_material"] = str(base.get_item_metadata(k))
		_rebuild_form())
	br.add_child(base)
	_form.add_child(br)
	var tile_m := float(rec.get("tile_m", 2.0))
	if base_id != "":
		tile_m = float(TerraMaterialLab.recipe(base_id).get("tile_m", tile_m))
	var op_scale := 1.0
	for L in rec.get("layers", []):
		if L is Dictionary and str(L.get("op", "")) == "sprites":
			op_scale = float(L.get("scale", 1.0))
	var prev := Control.new()
	prev.custom_minimum_size = Vector2(0, 150)
	prev.draw.connect(func(): _draw_sprite_scale(prev, sps, tile_m, op_scale))
	_form.add_child(prev)
	for i in sps.size():
		var sp: Dictionary = sps[i]
		var row := HBoxContainer.new()
		var tr := TextureRect.new()
		tr.custom_minimum_size = Vector2(40, 24)
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		var im := TerraMaterialLab.sprite_image(str(sp.get("path", "")))
		if im != null:
			tr.texture = ImageTexture.create_from_image(im)
		row.add_child(tr)
		var nm := Label.new()
		nm.text = str(sp.get("path", "")).get_file()
		nm.custom_minimum_size = Vector2(70, 0)
		nm.clip_text = true
		row.add_child(nm)
		for f in [["weight", "доля", 0.0, 20.0, 0.05, 1.0, 1.0], ["size", "см", 0.5, 60.0, 0.1, 5.0, 100.0],
				["thickness", "мм", 0.0, 60.0, 0.1, 2.0, 1000.0], ["curl", "изгиб", 0.0, 1.0, 0.01, 0.3, 1.0]]:
			var sb := SpinBox.new()
			sb.min_value = f[2]
			sb.max_value = f[3]
			sb.step = f[4]
			sb.allow_greater = true
			sb.suffix = f[1]
			sb.custom_minimum_size = Vector2(72, 0)
			var mul: float = f[6]
			sb.value = float(sp.get(f[0], float(f[5]) / mul)) * mul
			var key: String = f[0]
			sb.value_changed.connect(func(v: float):
				sp[key] = v / mul
				prev.queue_redraw()
				schedule())
			row.add_child(sb)
			if key == "size":
				# тот же размер в долях тайла основы
				var pct := SpinBox.new()
				pct.min_value = 0.01
				pct.max_value = 100
				pct.step = 0.01
				pct.suffix = "% тайла"
				pct.custom_minimum_size = Vector2(96, 0)
				pct.value = float(sp.get("size", 0.05)) / tile_m * 100.0
				pct.value_changed.connect(func(v: float):
					sb.value = v / 100.0 * tile_m * mul)
				sb.value_changed.connect(func(v: float):
					pct.set_value_no_signal(v / mul / tile_m * 100.0))
				row.add_child(pct)
		row.add_child(_btn("✕", func():
			(rec["sprites"] as Array).remove_at(i)
			_rebuild_form()
			schedule()))
		_form.add_child(row)
	var add := HBoxContainer.new()
	add.add_child(_btn("+ Картинки деталей…", _pick_sprites, "PNG с прозрачностью (или однотонный фон — отделится сам)"))
	var hint := Label.new()
	hint.text = "раскладывает слой «Свои детали»" if not sps.is_empty() else ""
	hint.add_theme_font_size_override("font_size", 11)
	add.add_child(hint)
	_form.add_child(add)


func _pick_sprites() -> void:
	var on := func(ps: PackedStringArray):
		add_sprites(ps)
	var d: Window
	if Engine.is_editor_hint():
		var ed := EditorFileDialog.new()
		ed.access = EditorFileDialog.ACCESS_FILESYSTEM
		ed.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILES
		ed.filters = PackedStringArray(["*.png, *.webp, *.tga ; Картинки"])
		ed.files_selected.connect(on)
		d = ed
	else:
		var fd := FileDialog.new()
		fd.access = FileDialog.ACCESS_FILESYSTEM
		fd.file_mode = FileDialog.FILE_MODE_OPEN_FILES
		fd.files_selected.connect(on)
		d = fd
	add_child(d)
	d.popup_centered_ratio(0.6)


## Образец масштаба: тайл основы (квадрат, сетка 10 см) и детали в настоящем размере (× «Размер» слоя).
func _draw_sprite_scale(c: Control, sps: Array, tile_m: float, k: float) -> void:
	var hgt := c.size.y - 8.0
	var o := Vector2(4, 4)
	c.draw_rect(Rect2(o, Vector2(hgt, hgt)), Color(0.22, 0.18, 0.14))
	var ppm := hgt / tile_m
	var g := 0.1
	while g * ppm < 6.0:
		g *= 2.0
	var x := 0.0
	while x <= tile_m + 1e-6:
		c.draw_line(o + Vector2(x * ppm, 0), o + Vector2(x * ppm, hgt), Color(1, 1, 1, 0.08))
		c.draw_line(o + Vector2(0, x * ppm), o + Vector2(hgt, x * ppm), Color(1, 1, 1, 0.08))
		x += g
	c.draw_string(c.get_theme_default_font(), o + Vector2(4, hgt - 4), "тайл %.2f м, сетка %.0f см" % [tile_m, g * 100.0],
		HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1, 1, 1, 0.6))
	# крупно: кусок 30 см справа, детали рядом в настоящем размере
	var z0 := o + Vector2(hgt + 12.0, 0)
	var zm := minf(0.3, tile_m)
	var zp := hgt / zm
	c.draw_rect(Rect2(z0, Vector2(hgt, hgt)), Color(0.22, 0.18, 0.14))
	c.draw_string(c.get_theme_default_font(), z0 + Vector2(4, hgt - 4), "%.0f см крупно" % (zm * 100.0),
		HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1, 1, 1, 0.6))
	var px := 6.0
	var px2 := 4.0
	for sp in sps:
		var im := TerraMaterialLab.sprite_image(str(sp.get("path", "")))
		if im == null:
			continue
		var tex := ImageTexture.create_from_image(im)
		var len_m := float(sp.get("size", 0.05)) * k
		var asp := float(im.get_height()) / float(im.get_width())
		var wpx := maxf(2.0, len_m * ppm)
		c.draw_texture_rect(tex, Rect2(o + Vector2(px, hgt * 0.35), Vector2(wpx, wpx * asp)), false)
		px += wpx + 4.0
		var wz := len_m * zp
		if px2 + wz < hgt:
			c.draw_texture_rect(tex, Rect2(z0 + Vector2(px2, hgt * 0.3), Vector2(wz, wz * asp)), false)
		px2 += wz + 4.0


## Добавить картинки в конструктор (и слой «Свои детали», если его нет).
func add_sprites(paths: PackedStringArray) -> void:
	var sps: Array = rec.get("sprites", [])
	for p in paths:
		sps.append({"path": p, "weight": 1.0, "size": 0.05, "thickness": 0.0015, "curl": 0.3})
	rec["sprites"] = sps
	var has := false
	for L in rec.get("layers", []):
		if L is Dictionary and str(L.get("op", "")) == "sprites":
			has = true
	if not has:
		add_layer("sprites")
		return
	_rebuild_form()
	schedule()


func _section(t: String) -> void:
	var l := Label.new()
	l.text = t
	l.add_theme_color_override("font_color", Color(0.6, 0.8, 1.0))
	_form.add_child(l)


func _spin_into(g: GridContainer, label: String, lo: float, hi: float, step: float, v: float, cb: Callable) -> SpinBox:
	var l := Label.new()
	l.text = label
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	g.add_child(l)
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.allow_greater = true
	s.allow_lesser = true
	s.value = v
	s.custom_minimum_size = Vector2(110, 0)
	s.value_changed.connect(cb)
	g.add_child(s)
	return s


## Числовой параметр p = [ключ, подпись, мин, макс, шаг, по умолчанию] словаря d.
func _num(g: GridContainer, d: Dictionary, p: Array) -> void:
	var key: String = p[0]
	_spin_into(g, p[1], p[2], p[3], p[4], float(d.get(key, p[5])), func(v):
		d[key] = int(v) if float(p[4]) >= 1.0 and absf(v - roundf(v)) < 1e-6 else v
		schedule(false, 0.6 if key == "res" else 0.35))


func _layer_ui(i: int, L: Dictionary) -> void:
	var op := str(L.get("op", "noise"))
	var id := str(L.get("id", "%s%d" % [op, i]))
	var box := VBoxContainer.new()
	var head := HBoxContainer.new()
	var on := CheckBox.new()
	on.button_pressed = L.get("enabled", true) != false
	on.tooltip_text = "Включён"
	on.toggled.connect(func(v: bool):
		L["enabled"] = v
		schedule())
	head.add_child(on)
	var fold := Button.new()
	fold.flat = true
	fold.text = ("▸ " if _folded.get(id, false) else "▾ ") + "%s — %s" % [TerraMaterialLab.OP_NAMES.get(op, op), id]
	fold.alignment = HORIZONTAL_ALIGNMENT_LEFT
	fold.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(fold)
	head.add_child(_btn("▲", func(): move_layer(i, -1)))
	head.add_child(_btn("▼", func(): move_layer(i, 1)))
	head.add_child(_btn("✕", func(): remove_layer(i)))
	box.add_child(head)
	var body := VBoxContainer.new()
	body.visible = not _folded.get(id, false)
	fold.pressed.connect(func():
		_folded[id] = not _folded.get(id, false)
		body.visible = not _folded[id]
		fold.text = ("▸ " if _folded[id] else "▾ ") + "%s — %s" % [TerraMaterialLab.OP_NAMES.get(op, op), id])
	var g := GridContainer.new()
	g.columns = 2
	if op == "scatter" or op == "stamp":
		var shapes: Array = TerraMaterialLab.SCATTER_SHAPES if op == "scatter" else TerraMaterialLab.STAMP_SHAPES
		var l := Label.new()
		l.text = "Форма"
		g.add_child(l)
		var ob := OptionButton.new()
		for s in shapes:
			ob.add_item(TerraMaterialLab.SHAPE_NAMES.get(s, s))
			if s == str(L.get("shape", shapes[0])):
				ob.select(ob.item_count - 1)
		ob.item_selected.connect(func(k: int):
			L["shape"] = shapes[k]
			schedule())
		g.add_child(ob)
	for p in TerraMaterialLab.PARAMS.get(op, []):
		_num(g, L, p)
	body.add_child(g)
	if op in ["scatter", "stamp", "cracks", "ripples"]:
		var cr := HBoxContainer.new()
		var has := CheckBox.new()
		has.text = "Свой цвет"
		has.button_pressed = L.has("color")
		cr.add_child(has)
		var cp := ColorPickerButton.new()
		cp.color = TerraMaterialLab._col(L.get("color", "#808080"))
		cp.edit_alpha = false
		cp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cp.disabled = not L.has("color")
		has.toggled.connect(func(v: bool):
			cp.disabled = not v
			if v:
				L["color"] = "#" + cp.color.to_html(false)
			else:
				L.erase("color")
			schedule())
		cp.color_changed.connect(func(c: Color):
			L["color"] = "#" + c.to_html(false)
			schedule())
		cr.add_child(cp)
		_pipette_for(cp, "слой %s" % id, cr)
		body.add_child(cr)
	box.add_child(body)
	box.add_child(HSeparator.new())
	_layers_box.add_child(box)


func add_layer(op: String) -> void:
	var L := {"op": op}
	var n := 1
	var layers: Array = rec.get("layers", [])
	var ids := {}
	for x in layers:
		ids[str(x.get("id", ""))] = true
	while ids.has("%s%d" % [op, n]):
		n += 1
	L["id"] = "%s%d" % [op, n]
	for p in TerraMaterialLab.PARAMS.get(op, []):
		L[p[0]] = p[5]
	if op == "scatter":
		L["shape"] = "pebble"
	elif op == "stamp":
		L["shape"] = "boot"
	layers.append(L)
	rec["layers"] = layers
	_rebuild_form()
	schedule()


func move_layer(i: int, d: int) -> void:
	var layers: Array = rec.get("layers", [])
	var j := i + d
	if j < 0 or j >= layers.size():
		return
	var t = layers[i]
	layers[i] = layers[j]
	layers[j] = t
	_rebuild_form()
	schedule()


func remove_layer(i: int) -> void:
	var layers: Array = rec.get("layers", [])
	layers.remove_at(i)
	_rebuild_form()
	schedule()


# ---------------- пересчёт ----------------

## Пересчитать через delay с (повторные правки откладывают); full — полное разрешение рецепта.
func schedule(full := false, delay := 0.35) -> void:
	_full = _full or full
	_dirty_t = delay


func _process(delta: float) -> void:
	_mutex.lock()
	var res := _result
	_result = []
	_mutex.unlock()
	if not res.is_empty():
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		lab = res[0]
		_view_meta = res[3]
		_show(res[1])
		if _view3d.visible:
			_view3d.set_lab(lab, rec)
		_status.text = "%s: тайлы %d², %.2f м, запекание %.0f мс (%s), 16 тайлов Ванга, шаг %.1f мм%s" % [
			_name.text, lab.res, lab.tile_m, lab.bake_ms, "полное" if res[2] else "превью",
			lab.tile_m / maxf(1, lab.res) * 1000.0,
			", микро %.2f мм" % (lab.micro.tile_m / lab.micro.res * 1000.0) if lab.micro != null else ""]
		if not res[2] and _dirty_t < 0.0:
			schedule(true, 1.0)     # превью есть — следом полное (резко вблизи)
	if _fit != null:
		_fit_poll -= delta
		if _fit_poll <= 0.0:
			_fit_poll = 0.4
			_poll_fit()
	if _view_dirty > 0 and lab.tiles.size() == 16 and is_visible_in_tree() and not _view3d.visible:
		_view_idle += delta
		if _view_dirty == 1 or _view_idle > 0.25:
			var fast := _view_dirty == 1
			_view_dirty = 0 if not fast else 2
			_view_idle = 0.0 if fast else _view_idle
			_render_view(VIEW_FAST if fast else VIEW_PX)
	if _dirty_t >= 0.0 and is_visible_in_tree():
		_dirty_t -= delta
		if _dirty_t < 0.0 and _task < 0:
			_start(_full)
			_full = false
		elif _dirty_t < 0.0:
			_dirty_t = 0.05     # ждём окончания текущего


func _view_args(px := VIEW_PX) -> Array:
	return [view_w, _mode.selected, _sun.value, view_c.x, view_c.y, _micro.button_pressed if _micro != null else true, px]


## Кадр: ширина w м, центр c; how — 1 быстро (прокрутка), 2 — полностью.
func set_view(w: float, c: Vector2, how := 2) -> void:
	view_w = clampf(w, 0.03, 60.0)
	view_c = c
	_syncing_cam = true
	if _cam != null:
		_cam.value = log(view_w) / log(10.0)
	_syncing_cam = false
	if _cam_label != null:
		_cam_label.text = "Кадр: %s" % (("%.0f см" % (view_w * 100.0)) if view_w < 1.0 else ("%.1f м" % view_w))
	_view_dirty = maxi(_view_dirty, how) if how == 1 else 2
	_view_idle = 0.0


func _on_nav_zoom(f: float, at: Vector2) -> void:
	if f <= 0.0:
		var w: float = AREAS[_area.selected][1]
		set_view(w if w > 0.0 else lab.tile_m, view_c)
		return
	var p := view_c + (at - Vector2(0.5, 0.5)) * view_w
	var w2 := clampf(view_w * f, 0.03, 60.0)
	set_view(w2, p - (at - Vector2(0.5, 0.5)) * w2, 1)


func _render_view(px: int) -> void:
	var va := _view_args(px)
	_view_meta = _meta_for(lab, va)
	_show(_compose_with(lab, va))


func _start(full: bool) -> void:
	var r := rec.duplicate(true)
	var pres := 0 if full else mini(PREVIEW_RES, int(rec.get("res", 512)))
	var va := _view_args()
	_status.text = "Запекание…" if not full else "Запекание полное…"
	_task = WorkerThreadPool.add_task(func() -> void:
		var L := TerraMaterialLab.new()
		L.bake(r, pres)
		L.bake_micro(r, 0 if full else 248)
		var img := _compose_with(L, va)
		var meta := _meta_for(L, va)
		_mutex.lock()
		_result = [L, img, full, meta]
		_mutex.unlock(), false, "terra material bake")


## Как пиксель превью связан с миром материала (для пипетки по цвету без освещения).
static func _meta_for(_L: TerraMaterialLab, va: Array) -> Dictionary:
	return {"kind": "area", "width": float(va[0]), "px": int(va[6]), "cx": float(va[3]), "cz": float(va[4])}


## Кадр как в шейдере рельефа: средний уровень + микро (по ширине кадра — как камера вплотную), mip по пикселю.
static func _compose_with(L: TerraMaterialLab, va: Array) -> Image:
	return L.view_area(va[0], va[3], va[4], va[6], va[1], va[5], va[2], 42.0)


## Только раскладка / режим / солнце — без нового запекания.
func _recompose() -> void:
	if lab.tiles.size() != 16:
		return
	_view_dirty = 2
	_view_idle = 1.0


func _show(img: Image) -> void:
	if img == null:
		return
	last_image = img
	_view.set_image(img, false)


## Сетка тайлов Ванга (и микро-тайлов, если кадр мелкий) поверх превью.
func _draw_grid(v: Control) -> void:
	if not _grid.button_pressed or v.image == null or _view_meta.is_empty():
		return
	var w: float = _view_meta["width"]
	var c := Vector2(_view_meta["cx"], _view_meta["cz"])
	var n := float(v.image.get_width())
	var steps := [[lab.tile_m, Color(1, 1, 0, 0.6)]]
	if lab.micro != null and w < 1.0:
		steps.append([lab.micro.tile_m, Color(0.3, 0.9, 1.0, 0.5)])
	for s in steps:
		var tm: float = s[0]
		if w / tm > 60.0:
			continue
		var x0 := c.x - w * 0.5
		var z0 := c.y - w * 0.5
		var k := ceili(x0 / tm)
		while k * tm <= x0 + w:
			var px := (k * tm - x0) / w * n
			v.draw_line(v.image_to_screen(Vector2(px, 0)), v.image_to_screen(Vector2(px, n)), s[1], 1.0)
			k += 1
		k = ceili(z0 / tm)
		while k * tm <= z0 + w:
			var pz := (k * tm - z0) / w * n
			v.draw_line(v.image_to_screen(Vector2(0, pz)), v.image_to_screen(Vector2(n, pz)), s[1], 1.0)
			k += 1


# ---------------- пипетка и фото-образец ----------------

## Пипетка для цвета cp: открыли выбор цвета или нажали 💧 — щелчок по превью / фото задаёт цвет.
func _pipette_for(cp: ColorPickerButton, what: String, row: Control) -> void:
	cp.pressed.connect(func(): arm(cp, what))
	var b := _btn("", func(): arm(cp, what), "Пипетка: взять цвет с превью (без освещения; Shift — как на экране) или с фото")
	b.flat = true
	if Engine.is_editor_hint() and EditorInterface.get_editor_theme() != null:
		b.icon = EditorInterface.get_editor_theme().get_icon(&"ColorPick", &"EditorIcons")
	else:
		b.text = "пип."
	row.add_child(b)


func arm(cp: ColorPickerButton, what: String) -> void:
	if cp.disabled:
		return
	_pip_target = cp
	_pip_name = what
	_view.armed = true
	_photo.armed = true
	_pip_bar.visible = true
	_pip_label.text = "Пипетка → %s: щёлкните по превью (цвет материала без света; Shift — как на экране) или по фото" % what


func disarm() -> void:
	_pip_target = null
	_view.armed = false
	_photo.armed = false
	_pip_bar.visible = false


func _on_view_picked(px: Vector2i, shown: Color, shift: bool) -> void:
	var c := shown if shift else albedo_at_pixel(px)
	_apply_pick(c, "превью" if not shift else "превью (как на экране)")


## Цвет материала (альбедо без освещения) под пикселем превью.
func albedo_at_pixel(px: Vector2i) -> Color:
	if lab.tiles.size() != 16 or _view_meta.is_empty():
		return Color.BLACK
	var w: float = _view_meta["width"]
	var n: float = _view_meta["px"]
	var x := float(_view_meta["cx"]) + ((px.x + 0.5) / n - 0.5) * w
	var z := float(_view_meta["cz"]) + ((px.y + 0.5) / n - 0.5) * w
	return lab.albedo_at(x, z)


func _apply_pick(c: Color, src: String) -> void:
	if _pip_target == null or not is_instance_valid(_pip_target):
		disarm()
		return
	_pip_target.color = c
	_pip_target.color_changed.emit(c)
	_pip_label.text = "Пипетка → %s: взят #%s с %s. Ещё щелчок — заменить, «Готово» — закончить" % [_pip_name,
		c.to_html(false), src]
	var pop := _pip_target.get_popup()
	if pop != null and not pop.visible:
		# выбор цвета закрыт — пипетка остаётся до «Готово» (можно поправить щелчком ещё раз)
		pass


func _hover(src: String, px: Vector2i, col: Color) -> void:
	var t := "%s %d, %d: #%s" % [src, px.x, px.y, col.to_html(false)]
	if src == "Превью":
		t += " (материал #%s)" % albedo_at_pixel(px).to_html(false)
	_hover_label.text = t


func open_photo() -> void:
	if _photo_dlg == null:
		var d: FileDialog
		if Engine.is_editor_hint():
			var ed := EditorFileDialog.new()
			ed.access = EditorFileDialog.ACCESS_FILESYSTEM
			ed.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
			ed.filters = PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp, *.exr, *.tga, *.bmp ; Картинки"])
			ed.file_selected.connect(load_photo)
			_photo_dlg = ed
		else:
			d = FileDialog.new()
			d.access = FileDialog.ACCESS_FILESYSTEM
			d.file_mode = FileDialog.FILE_MODE_OPEN_FILE
			d.file_selected.connect(load_photo)
			_photo_dlg = d
		add_child(_photo_dlg)
	_photo_dlg.popup_centered_ratio(0.6)


func load_photo(path: String) -> void:
	var img := TerraPlugins.load_image(path)
	if img == null or img.is_empty():
		_status.text = "Не открылось: %s" % path
		return
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	_photo_path = path
	_photo.set_image(img, false)
	_photo.visible = true
	_views.split_offset = 0
	_status.text = "Фото-образец: %s (%d×%d)" % [path.get_file(), img.get_width(), img.get_height()]


# ---------------- 3D-просмотр ----------------

func set_3d(on: bool) -> void:
	_view3d.visible = on
	_view.visible = not on
	_mode.disabled = on
	_dim.select(1 if on else 0)
	if on and lab.tiles.size() == 16:
		_view3d.set_lab(lab, rec)
	elif not on:
		_view_dirty = 2


# ---------------- подбор по образцу ----------------

## Окно «Подбор по образцу»: файлы (фото или PBR-карты), ширина образца, с чего начать, точность.
func open_fit() -> void:
	if _fit_win == null:
		_build_fit_window()
	if _fit_files.is_empty() and _photo_path != "":
		_fit_files = PackedStringArray([_photo_path])
	_fit_ui["files"].text = _files_text()
	_fit_win.popup_centered(Vector2i(560, 540))


func _files_text() -> String:
	if _fit_files.is_empty():
		return "(не выбраны — фото или набор карт: цвет, нормали, высота)"
	var names := {"color": "цвет", "normal": "нормали", "height": "высота", "rough": "шероховатость (не используется)",
		"ao": "AO (не используется)"}
	var t := ""
	for p in _fit_files:
		t += "%s — %s\n" % [p.get_file(), names.get(TerraMaterialFit.classify(p), "цвет / фото")]
	return t.strip_edges()


func _build_fit_window() -> void:
	_fit_win = Window.new()
	_fit_win.title = "Подбор по образцу"
	_fit_win.transient = true
	_fit_win.exclusive = false
	_fit_win.visible = false
	_fit_win.close_requested.connect(func(): _fit_win.hide())
	add_child(_fit_win)
	var m := MarginContainer.new()
	m.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, 10)
	_fit_win.add_child(m)
	var v := VBoxContainer.new()
	m.add_child(v)
	var hint := Label.new()
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.text = "Текстура не накладывается: по ней подбираются настройки рецепта (размеры, высоты, плотности слоёв, " + \
		"цвет). Одна картинка — фото (высота солнца тоже подбирается); с картами нормалей / высот — точнее по рельефу."
	v.add_child(hint)
	var fr := HBoxContainer.new()
	v.add_child(fr)
	var fl := Label.new()
	fl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	fr.add_child(fl)
	fr.add_child(_btn("Выбрать…", _pick_fit_files))
	var g := GridContainer.new()
	g.columns = 2
	v.add_child(g)
	var w := _spin_into(g, "Ширина образца, м", 0.05, 20.0, 0.05, 2.0, func(_x): pass)
	w.tooltip_text = "Сколько метров земли по ширине картинки (без этого масштаб не определить). Подсказка: след ботинка ~0.28 м"
	var hr := _spin_into(g, "Размах карты высот, см", 0.1, 50.0, 0.1, 5.0, func(_x): pass)
	hr.tooltip_text = "Если есть карта высот: разница высот между чёрным и белым"
	var sl := Label.new()
	sl.text = "Начать с"
	g.add_child(sl)
	var start := OptionButton.new()
	start.add_item("Текущий рецепт")
	start.add_item("Самый похожий из библиотеки")
	for it in TerraPresets.shared().material_list():
		start.add_item(it[1])
		start.set_item_metadata(start.item_count - 1, it[0])
	g.add_child(start)
	var ql := Label.new()
	ql.text = "Точность"
	g.add_child(ql)
	var q := OptionButton.new()
	q.add_item("Быстро")
	q.add_item("Обычно")
	q.add_item("Тщательно")
	q.select(1)
	g.add_child(q)
	var cr := CheckBox.new()
	cr.text = "Добавить «Рыхлую землю», если её нет (подбор решит, нужна ли)"
	cr.button_pressed = true
	v.add_child(cr)
	var row := HBoxContainer.new()
	v.add_child(row)
	var go := _btn("Подобрать", start_fit)
	var stop := _btn("Остановить", func():
		if _fit != null:
			_fit.cancel = true)
	var apply := _btn("Применить к рецепту", apply_fit)
	apply.disabled = true
	row.add_child(go)
	row.add_child(stop)
	row.add_child(apply)
	var pb := ProgressBar.new()
	pb.max_value = 1.0
	pb.step = 0.001
	v.add_child(pb)
	var st := Label.new()
	st.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(st)
	var lg := TextEdit.new()
	lg.editable = false
	lg.size_flags_vertical = Control.SIZE_EXPAND_FILL
	lg.custom_minimum_size = Vector2(0, 140)
	v.add_child(lg)
	_fit_ui = {"files": fl, "width": w, "hrange": hr, "start": start, "quality": q, "crumble": cr, "go": go,
		"apply": apply, "bar": pb, "status": st, "log": lg}


func _pick_fit_files() -> void:
	var on_files := func(ps: PackedStringArray):
		_fit_files = ps
		_fit_ui["files"].text = _files_text()
	var d: Window
	if Engine.is_editor_hint():
		var ed := EditorFileDialog.new()
		ed.access = EditorFileDialog.ACCESS_FILESYSTEM
		ed.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILES
		ed.filters = PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp, *.exr, *.tga, *.bmp ; Картинки"])
		ed.files_selected.connect(on_files)
		d = ed
	else:
		var fd := FileDialog.new()
		fd.access = FileDialog.ACCESS_FILESYSTEM
		fd.file_mode = FileDialog.FILE_MODE_OPEN_FILES
		fd.files_selected.connect(on_files)
		d = fd
	add_child(d)
	d.popup_centered_ratio(0.6)


## Запустить подбор (в фоне) с настройками окна.
func start_fit() -> void:
	if _fit_files.is_empty():
		_fit_ui["status"].text = "Выберите фото или карты образца."
		return
	var t := TerraMaterialFit.load_target(_fit_files, _fit_ui["width"].value, _fit_ui["hrange"].value / 100.0)
	if t.is_empty():
		_fit_ui["status"].text = "Не открылось (нужна хотя бы картинка цвета)."
		return
	var si: int = _fit_ui["start"].selected
	var start_id := "" if si == 0 else ("*" if si == 1 else str(_fit_ui["start"].get_item_metadata(si)))
	start_fit_with(t, start_id, ["fast", "normal", "fine"][_fit_ui["quality"].selected], _fit_ui["crumble"].button_pressed)


## start_id: "" — текущий рецепт, "*" — самый похожий из библиотеки, иначе id рецепта.
func start_fit_with(t: Dictionary, start_id := "", quality := "normal", add_crumble := true) -> void:
	if _fit_task >= 0:
		return
	_fit = TerraMaterialFit.new()
	_mutex.lock()
	_fit_result = {}
	_mutex.unlock()
	var F := _fit
	var cur := rec.duplicate(true)
	var ids := []
	for it in TerraPresets.shared().material_list():
		ids.append(it[0])
	if not _fit_ui.is_empty():
		_fit_ui["apply"].disabled = true
		_fit_ui["go"].disabled = true
	if _view3d.visible:
		set_3d(false)
	# образец — рядом с превью
	_photo.set_image(t["color"], false)
	_photo.visible = true
	_fit_task = WorkerThreadPool.add_task(func() -> void:
		var r0 := cur
		if start_id == "*":
			F._log("Выбор шаблона…")
			r0 = TerraMaterialLab.recipe(F.pick_template(t, ids))
		elif start_id != "":
			r0 = TerraMaterialLab.recipe(start_id)
		var res := F.run(r0, t, {"quality": quality, "add_crumble": add_crumble})
		_mutex.lock()
		_fit_result = res
		_mutex.unlock(), false, "terra material fit")


func _poll_fit() -> void:
	var b := _fit.get_best()
	if not _fit_ui.is_empty():
		_fit_ui["bar"].value = b[4]
		_fit_ui["status"].text = str(b[3])
		_fit_ui["log"].text = "\n".join(_fit.log_lines)
		_fit_ui["log"].scroll_vertical = 100000
	if b[2] != null and _fit_task >= 0:
		_view.set_image(b[2], true)
	_mutex.lock()
	var done := not _fit_result.is_empty()
	_mutex.unlock()
	if done and _fit_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_fit_task)
		_fit_task = -1
		if not _fit_ui.is_empty():
			_fit_ui["apply"].disabled = false
			_fit_ui["go"].disabled = false
			_fit_ui["status"].text = "Готово: несходство %.3f (меньше — ближе), проб %d. «Применить к рецепту» — в форму, затем «Сохранить»." % [
				_fit_result["score"], _fit_result["evals"]]
		_status.text = "Подбор по образцу готов: слева — проба рецепта, справа — образец (с тем же шагом). «Применить к рецепту» — в окне подбора."
		var img: Image = _fit_result.get("image")
		if img != null:
			_view.set_image(img, false)
		var ti: Image = _fit_result.get("target_image")
		if ti != null:
			_photo.set_image(ti, false)


func fit_done() -> bool:
	_mutex.lock()
	var d := not _fit_result.is_empty()
	_mutex.unlock()
	return d and _fit_task < 0


func apply_fit() -> void:
	_mutex.lock()
	var r := _fit_result.duplicate(true)
	_mutex.unlock()
	if r.is_empty():
		return
	rec = (r["recipe"] as Dictionary).duplicate(true)
	var nm := str(rec.get("name", rec_id))
	if not nm.ends_with("(по образцу)"):
		nm += " (по образцу)"
	rec["name"] = nm
	_name.text = nm
	_fit = null
	_rebuild_form()
	schedule(true, 0.0)
	if _fit_win != null:
		_fit_win.hide()


# ---------------- сохранение ----------------

static func slug(s: String) -> String:
	var tr := {"а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "e", "ж": "zh", "з": "z", "и": "i",
		"й": "y", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t", "у": "u",
		"ф": "f", "х": "h", "ц": "c", "ч": "ch", "ш": "sh", "щ": "sch", "ы": "y", "э": "e", "ю": "yu", "я": "ya"}
	var out := ""
	for ch in s.to_lower():
		if tr.has(ch):
			out += tr[ch]
		elif (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9"):
			out += ch
		elif not out.ends_with("_"):
			out += "_"
	return out.strip_edges().trim_suffix("_").trim_prefix("_")


func save_recipe() -> void:
	var nm := _name.text.strip_edges()
	if nm == "":
		_status.text = "Введите имя рецепта."
		return
	var id := slug(nm)
	var d := rec.duplicate(true)
	d["name"] = nm
	d.erase("extends")
	var e := TerraPresets.shared().save_material(id, d)
	_status.text = "Сохранено: %s (%s) в res://presets/my_materials.json" % [nm, id] if e == OK else "Ошибка: %s" % error_string(e)
	if e == OK:
		_fill_recipes()
		rec_id = id
		for i in _pick.item_count:
			if _pick.get_item_metadata(i) == id:
				_pick.select(i)


func export_atlases() -> void:
	if lab.tiles.size() != 16 or lab.res != int(rec.get("res", 512)):
		_status.text = "Сначала «Запечь полностью» (экспорт — в полном разрешении)."
		return
	var id := slug(_name.text) if _name.text.strip_edges() != "" else rec_id
	var dir := "res://materials".path_join(id)
	var e := lab.export(dir)
	_status.text = "Атласы: %s (%s)" % [dir, error_string(e)]
	if e == OK and Engine.is_editor_hint():
		EditorInterface.get_resource_filesystem().scan()
