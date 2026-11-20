@tool
extends VBoxContainer
## Панель Terra → «Кора»: объёмная кора (TerraVolume) рядом с фото — подбор на глаз. Пресет породы, фото из
## библиотеки (res://photos/photos.json), ползунки по группам (борозды — рост и разрывы, гребни, мелочь объёмом,
## цвет, свет предпросмотра), предпросмотр «фото | кора» (бейк в фоне ~1–3 с), «Цвет и свет по фото»
## (TerraVolumeFit без спуска формы), «Сохранить пресет» (res://presets/bark/volume_presets.json — его берут деревья).

const GROUPS := [
	["Борозды (рост и разрывы)", [
		["fracture", "Рост и разрывы (1 — вкл.)", 0.0, 1.0, 1.0, false],
		["f_g0", "Доля коры без борозд", 0.4, 0.95, 0.01, false],
		["f_strain", "Прочность коры", 0.01, 0.2, 0.002, false],
		["f_ke", "Мелкость кусков", 0.05, 3.0, 0.01, true],
		["f_kf", "Широкие раскрываются сильнее", -1.0, 1.5, 0.05, false],
		["f_speed", "Длина трещин (скорость роста)", 1, 20, 1, false],
		["f_jitter", "Извилистость", 0.0, 1.5, 0.01, false],
		["f_slant", "Наклон волокон (tg угла)", -0.5, 0.5, 0.01, false],
		["f_join", "Слияние трещин (сеть борозд)", 0.0, 1.0, 0.01, false],
		["f_flow", "Борозды по стоку (сходятся / расходятся)", 0.0, 1.0, 0.01, false],
		["f_flow_scale", "… шаг лощин, м", 0.005, 0.1, 0.001, false],
		["f_gap", "Ближе к соседней не подходит, м", 0.0005, 0.012, 0.0005, false],
		["f_open_aspect", "Ширина / длина трещины, не больше", 0.03, 0.4, 0.005, false],
		["f_smooth", "Ровность ширины вдоль трещины, полос", 0, 32, 1, false],
		["f_min_w", "Убрать волосяные трещины уже, м", 0.0, 0.005, 0.0001, false],
		["fissure_depth", "Глубина борозд, м", 0.003, 0.06, 0.001, false],
		["fissure_w", "Ширина «на всю глубину», м", 0.001, 0.02, 0.0005, false],
		["v_shape", "V-профиль", 0.0, 1.0, 0.01, false],
		["warp", "Искривление", 0.0, 1.0, 0.01, false],
		["edge_jag", "Рваная кромка, м", 0.0, 0.005, 0.0001, false],
	]],
	["Гребни", [
		["dome", "Выпуклость, м", 0.0, 0.03, 0.0005, false],
		["dome_r", "… на ширину от кромки, м", 0.0, 0.04, 0.0005, false],
		["shoulder", "Скругление кромки, м", 0.0005, 0.012, 0.0005, false],
		["plate_hvar", "Разброс высоты, м", 0.0, 0.01, 0.0005, false],
		["plate_noise", "Шероховатость, м", 0.0, 0.008, 0.0002, false],
		["rough_oct", "Октав шероховатости", 1, 9, 1, false],
		["rough_gain", "Грубость мелочи", 0.3, 0.8, 0.01, false],
		["cross", "Поперечные надломы (доля)", 0.0, 1.0, 0.01, false],
		["cross_sp", "… шаг вдоль ствола, м", 0.008, 0.08, 0.001, false],
		["cross_len", "… длина поперёк, м", 0.008, 0.12, 0.001, false],
		["cross_depth", "… глубина (доля борозды)", 0.0, 1.0, 0.01, false],
		["cross_h", "… уступы блоков, м", 0.0, 0.008, 0.0001, false],
		["cross_tilt", "… наклон блоков", 0.0, 0.3, 0.005, false],
		["sec_depth", "Вторичные трещины-ячейки (глубина)", 0.0, 0.9, 0.01, false],
		["strands", "Волокна, м", 0.0, 0.003, 0.0001, false],
	]],
	["Мелочь объёмом", [
		["micro_cracks", "Сетка трещинок на верхах (доля)", 0.0, 1.0, 0.01, false],
		["micro_cell", "… ячейка, м", 0.002, 0.02, 0.0005, false],
		["micro_w", "… полуширина, м", 0.0002, 0.002, 0.00005, false],
		["micro_d", "… глубина, м", 0.0005, 0.006, 0.0001, false],
		["crumble", "Крошение (3D-шум), м", 0.0, 0.006, 0.0001, false],
		["crumble_reach", "… до доли глубины борозды", 0.1, 1.0, 0.01, false],
		["crumble_scale", "… крупнейшая крошка, м", 0.001, 0.03, 0.0005, false],
		["flakes", "Чешуйки пробки (доля)", 0.0, 1.0, 0.01, false],
		["flake_size", "… размер, м", 0.002, 0.03, 0.0005, false],
		["flake_curl", "… отходят края, м", 0.0, 0.004, 0.0001, false],
		["lamellae", "Пласты на стенках, м", 0.0, 0.002, 0.0001, false],
		["pits", "Поры (плотность)", 0.0, 1.0, 0.01, false],
		["ribbons", "Ленты волокон (доля)", 0.0, 1.0, 0.01, false],
		["scales", "Сошедшие чешуи (доля)", 0.0, 0.8, 0.01, false],
		["scale_t", "… толщина слоя, м", 0.0005, 0.005, 0.0001, false],
	]],
	["Цвет", [
		["c_top", "Верх", 0, 0, 0, false], ["c_fissure", "Борозды", 0, 0, 0, false], ["c_streak", "Полосы", 0, 0, 0, false],
		["c_lichen", "Лишайник", 0, 0, 0, false], ["c_moss", "Мох", 0, 0, 0, false],
		["streak_mix", "Доля полос", 0.0, 1.0, 0.01, false],
		["micro_contrast", "Контраст мелочи", 0.0, 1.0, 0.01, false],
		["speckle", "Пятна пробки", 0.0, 1.0, 0.01, false],
		["lichen", "Лишайник (доля)", 0.0, 0.5, 0.01, false],
		["moss", "Мох (доля)", 0.0, 1.0, 0.01, false],
		["weather", "Выветривание (серость)", 0.0, 1.0, 0.01, false],
		["color_var", "Разброс цвета", 0.0, 0.4, 0.01, false],
	]],
	["Свет предпросмотра", [
		["render_az", "Солнце: азимут, рад", 0.0, 6.283, 0.01, false],
		["render_el", "Солнце: высота, рад", 0.1, 1.5, 0.01, false],
		["render_amb", "Доля неба", 0.1, 0.95, 0.01, false],
	]],
]

var dock
var params := {}
var _preset: OptionButton
var _photo: OptionButton
var _res: OptionButton
var _seed: SpinBox
var _view_photo: TextureRect
var _view_bark: TextureRect
var _status: Label
var _fields := {}
var _labels := {}
var _sync := false
var _task := -1
var _result: Dictionary = {}
var _mutex := Mutex.new()
var _dirty := false
var _timer: Timer
var _photos := {}
var _pid := ""


func _ready() -> void:
	add_theme_constant_override("separation", 5)
	var hint := Label.new()
	hint.text = "Кора объёмом рядом с фото: выберите породу и фото, двигайте ползунки — кора пересчитывается в фоне. «Цвет и свет по фото» подбирает только цвет и солнце (форма — на глаз). «Сохранить пресет» — его возьмут деревья."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", 11)
	add_child(hint)
	var r0 := HBoxContainer.new()
	_preset = OptionButton.new()
	_preset.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preset.item_selected.connect(func(_i): _load_preset())
	r0.add_child(_preset)
	_photo = OptionButton.new()
	_photo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_photo.item_selected.connect(func(_i): _load_photo())
	r0.add_child(_photo)
	add_child(r0)
	var r1 := HBoxContainer.new()
	var l := Label.new()
	l.text = "Разрешение"
	r1.add_child(l)
	_res = OptionButton.new()
	for v in [192, 320, 512, 768]:
		_res.add_item(str(v))
	_res.select(1)
	_res.item_selected.connect(func(_i): _schedule())
	r1.add_child(_res)
	var l2 := Label.new()
	l2.text = "Зерно"
	r1.add_child(l2)
	_seed = SpinBox.new()
	_seed.min_value = 1
	_seed.max_value = 99999
	_seed.value_changed.connect(func(v): _set_param("seed", int(v)))
	r1.add_child(_seed)
	add_child(r1)
	var views := HBoxContainer.new()
	views.custom_minimum_size = Vector2(0, 300)
	_view_photo = TextureRect.new()
	_view_bark = TextureRect.new()
	for v in [_view_photo, _view_bark]:
		v.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		v.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		v.size_flags_vertical = Control.SIZE_EXPAND_FILL
		v.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		views.add_child(v)
	add_child(views)
	var r2 := HBoxContainer.new()
	r2.add_child(_btn("Цвет и свет по фото", _fit_colors))
	r2.add_child(_btn("Сохранить пресет", _save))
	r2.add_child(_btn("Сбросить", _load_preset))
	add_child(r2)
	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 11)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_status)
	for g in GROUPS:
		var t := Label.new()
		t.text = g[0]
		t.add_theme_color_override("font_color", Color(0.6, 0.8, 1.0))
		add_child(t)
		var grid := GridContainer.new()
		grid.columns = 2
		for f in g[1]:
			_field(grid, f)
		add_child(grid)
	_timer = Timer.new()
	_timer.wait_time = 0.25
	_timer.timeout.connect(_tick)
	add_child(_timer)
	_timer.start()
	_fill_lists()
	_load_preset()
	_load_photo()


func _btn(t: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = t
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	return b


func _field(grid: GridContainer, f: Array) -> void:
	var key: String = f[0]
	var l := Label.new()
	l.text = f[1]
	l.add_theme_font_size_override("font_size", 12)
	grid.add_child(l)
	if key.begins_with("c_"):
		var cp := ColorPickerButton.new()
		cp.custom_minimum_size = Vector2(60, 22)
		cp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cp.color_changed.connect(func(c: Color): _set_param(key, c))
		grid.add_child(cp)
		_fields[key] = cp
		return
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sl := HSlider.new()
	sl.min_value = f[2]
	sl.max_value = f[3]
	sl.step = f[4]
	sl.exp_edit = f[5]
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sl.custom_minimum_size = Vector2(110, 0)
	var vl := Label.new()
	vl.custom_minimum_size = Vector2(52, 0)
	vl.add_theme_font_size_override("font_size", 11)
	sl.value_changed.connect(func(v: float):
		vl.text = _fmt(v)
		_set_param(key, v))
	row.add_child(sl)
	row.add_child(vl)
	_labels[key] = vl
	grid.add_child(row)
	_fields[key] = sl


static func _fmt(v: float) -> String:
	return ("%.4f" % v) if absf(v) < 0.1 else ("%.2f" % v)


func _fill_lists() -> void:
	_preset.clear()
	for e in TerraVolume.preset_list():
		_preset.add_item(e[1])
		_preset.set_item_metadata(_preset.item_count - 1, e[0])
	_photo.clear()
	_photo.add_item("— без фото —")
	_photo.set_item_metadata(0, "")
	var jp := ProjectSettings.globalize_path("res://photos/photos.json")
	if FileAccess.file_exists(jp):
		var d = JSON.parse_string(FileAccess.get_file_as_string(jp))
		if d is Dictionary:
			_photos = d
			for k in d:
				if str(d[k].get("kind", "")) in ["bark", "wood"]:
					_photo.add_item(str(d[k].get("name", k)))
					_photo.set_item_metadata(_photo.item_count - 1, k)


func _load_preset() -> void:
	if _preset.selected < 0:
		return
	_pid = str(_preset.get_item_metadata(_preset.selected))
	params = TerraVolume.preset(_pid)
	_sync = true
	for k in _fields:
		var w = _fields[k]
		if w is ColorPickerButton:
			(w as ColorPickerButton).color = params.get(k, Color(0.5, 0.45, 0.4))
		else:
			(w as HSlider).value = float(params.get(k, _default(k)))
			_labels[k].text = _fmt((w as HSlider).value)
	_seed.value = int(params.get("seed", 1))
	_sync = false
	# фото этой породы — сразу рядом
	for i in _photo.item_count:
		var pk := str(_photo.get_item_metadata(i))
		if pk != "" and str(_photos.get(pk, {}).get("preset", "")) == _pid:
			_photo.select(i)
			_load_photo()
			break
	_schedule()


func _default(k: String) -> float:
	match k:
		"render_az":
			return TerraVolumeFit.SUN_AZ
		"render_el":
			return TerraVolumeFit.SUN_EL
		"render_amb":
			return TerraVolumeFit.AMB
		"rough_oct":
			return 3.0
		"rough_gain":
			return 0.5
		"f_g0":
			return 0.65
		"f_strain":
			return 0.05
		"f_ke":
			return 2.0
		"f_kf":
			return 0.6
		"f_speed":
			return 6.0
		"f_jitter":
			return 0.35
		"crumble_scale":
			return 0.004
		"flake_size":
			return 0.008
		"f_join":
			return 0.5
		"f_flow":
			return 0.0
		"f_flow_scale":
			return 0.03
		"f_gap":
			return 0.0015
		"f_open_aspect":
			return 0.2
		"f_smooth":
			return 8.0
		"cross_len":
			return 0.022
		"scale_t":
			return 0.0015
		"cross_sp":
			return 0.03
		"cross_depth":
			return 0.4
		"micro_cell":
			return 0.005
		"micro_w":
			return 0.00035
		"micro_d":
			return 0.0015
		"crumble_reach":
			return 0.5
	return 0.0


func _photo_image() -> Image:
	var pk := str(_photo.get_item_metadata(_photo.selected)) if _photo.selected >= 0 else ""
	if pk == "" or not _photos.has(pk):
		return null
	var m: Dictionary = _photos[pk]
	var img := Image.load_from_file(ProjectSettings.globalize_path(str(m["file"])))
	if img == null:
		return null
	if m.has("crop"):
		var c: Array = m["crop"]
		img = img.get_region(Rect2i(int(c[0] * img.get_width()), int(c[1] * img.get_height()),
			int((c[2] - c[0]) * img.get_width()), int((c[3] - c[1]) * img.get_height())))
	return img


func _photo_width() -> float:
	var pk := str(_photo.get_item_metadata(_photo.selected)) if _photo.selected >= 0 else ""
	return float(_photos.get(pk, {}).get("width_m", 0.3))


func _load_photo() -> void:
	var img := _photo_image()
	_view_photo.texture = ImageTexture.create_from_image(img) if img != null else null
	_schedule()


func _set_param(key: String, v: Variant) -> void:
	if _sync:
		return
	params[key] = v
	_schedule()


func _schedule() -> void:
	_dirty = true


## Задача превью (WorkerThreadPool) пишет в поля панели: панель не удаляется, пока задача идёт. Иначе при выходе
## редактора задача писала в освобождённую панель — «Cannot call method 'lock' on a null value» и порча кучи
## («corrupted size vs. prev_size»). Только при удалении: перенос дока (выход из дерева) не ждёт бейк.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


func _tick() -> void:
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_mutex.lock()
		var r := _result
		_mutex.unlock()
		if not r.is_empty():
			_show(r)
	if _dirty and _task < 0:
		_dirty = false
		var p := params.duplicate()
		p["res"] = int(_res.get_item_text(_res.selected))
		p["ao_rays"] = 12
		p["render_az"] = float(params.get("render_az", TerraVolumeFit.SUN_AZ))
		p["render_el"] = float(params.get("render_el", TerraVolumeFit.SUN_EL))
		p["render_amb"] = float(params.get("render_amb", TerraVolumeFit.AMB))
		_status.text = "Считается…"
		_task = WorkerThreadPool.add_task(func() -> void:
			var t0 := Time.get_ticks_msec()
			var r := TerraVolume.bake_raw(p)
			r["ms"] = Time.get_ticks_msec() - t0
			_mutex.lock()
			_result = r
			_mutex.unlock(), false, "terra bark preview")


func _show(r: Dictionary) -> void:
	if not r.has("render"):
		_status.text = "Нет terracore 0.19+"
		return
	var img := Image.create_from_data(r["w"], r["h"], false, Image.FORMAT_RGBA8, r["render"])
	# кусок той же ширины в метрах, что и фото (тайл повторяется)
	var wm := _photo_width()
	var ph := _photo_image()
	var mpp := float(r["texel"])
	var px := maxi(8, int(wm / mpp))
	var py := px * 2
	if ph != null:
		py = maxi(8, int(px * ph.get_height() / float(ph.get_width())))
	var crop := Image.create(px, py, false, Image.FORMAT_RGBA8)
	for ty in range(0, py, img.get_height()):
		for tx in range(0, px, img.get_width()):
			crop.blit_rect(img, Rect2i(0, 0, mini(img.get_width(), px - tx), mini(img.get_height(), py - ty)), Vector2i(tx, ty))
	_view_bark.texture = ImageTexture.create_from_image(crop)
	_status.text = "Бейк %d × %d × %d за %.1f с (тексель %.2f мм)" % [r["w"], r["h"], r["d"], float(r["ms"]) / 1000.0,
		mpp * 1000.0]


func _fit_colors() -> void:
	var img := _photo_image()
	if img == null:
		_status.text = "Выберите фото."
		return
	_status.text = "Подбор цвета и света…"
	var r := TerraVolumeFit.fit_photo(img, _photo_width(), params, 0, 112)
	if r.is_empty():
		return
	params = r["params"]
	_sync = true
	for k in _fields:
		if params.has(k):
			var w = _fields[k]
			if w is ColorPickerButton:
				(w as ColorPickerButton).color = params[k]
			else:
				(w as HSlider).value = float(params[k])
				_labels[k].text = _fmt((w as HSlider).value)
	_sync = false
	_schedule()


## Виды растений, у которых объёмная кора — этот пресет.
func _species_with(pid: String) -> Array:
	var out := []
	for it in TerraPresets.shared().plant_list():
		var sp := TerraPlantLab.spec(str(it[0]))
		if str((sp.get("bark", {}) as Dictionary).get("volume", "")) == pid:
			out.append(str(it[1]))
	return out


func _save() -> void:
	var id := _pid
	var err := TerraVolume.save_user_preset(id, params)
	_status.text = ("Сохранено: %s → %s" % [id, TerraVolume.USER_PRESETS]) if err == OK else "Ошибка записи: %s" % error_string(err)
	if err == OK and Engine.is_editor_hint():
		# V3: деревья сцены с этим пресетом — сразу с новой корой
		var ei = Engine.get_singleton(&"EditorInterface")
		var root: Node = ei.get_edited_scene_root() if ei != null else null
		var n := TerraPlantLab.refresh_bark(root, id)
		var users := _species_with(id)
		_status.text += " · деревья: %s%s" % [", ".join(users) if not users.is_empty() else "ни один вид не использует (вкладка «Растения» → Кора → Объёмная кора)",
			(" (в сцене обновлено материалов: %d)" % n) if n > 0 else ""]
	_fill_lists()
	for i in _preset.item_count:
		if str(_preset.get_item_metadata(i)) == id:
			_preset.select(i)
