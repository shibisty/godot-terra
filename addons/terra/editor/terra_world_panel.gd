@tool
extends VBoxContainer
## Вкладка «Мир» панели Terra (T3): миры (res://worlds, user://terra_worlds), открыть в рельефе, сохранить,
## пирамида; генератор — новый мир или перегенерировать открытый (синтетика, остров T1, спектр — хребты как волны;
## море вокруг суши поверх любого); предпросмотр 16 км; импорт DEM (.json от dem_to_raw.py) и карты высот
## (EXR / PNG / R16 / R32). Перенесено из старой terra_dock.gd (_build_world_ui, _build_generator_box,
## _build_import_ui) без удаления миров, демо-сцены и сжатия страниц.

const WORLDS_RES := "res://worlds"
const WORLDS_USER := "user://terra_worlds"

var plugin: EditorPlugin
var dock: Control

var _list: ItemList
var _path: LineEdit
var _gen_type: OptionButton
var _seed: SpinBox
var _isl := {}
var _spec := {}
var _imask := {}
var _spacing: SpinBox
var _levels: SpinBox
var _new_name: LineEdit
var _new_root: OptionButton
var _reset: CheckBox
var _confirm: ConfirmationDialog
var _preview: TextureRect
var _prev_info: Label
var _isl_rows: Array[Control] = []
var _spec_rows: Array[Control] = []
var _imp := {}
var _dlg: EditorFileDialog
var _dlg_mode := ""
var _info: Label


func _init() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title("Миры")
	_list = ItemList.new()
	_list.auto_height = true
	_list.custom_minimum_size = Vector2(0, 60)
	_list.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_list.item_selected.connect(func(i): _path.text = str(_list.get_item_metadata(i)); _form_from_world(_path.text))
	_list.item_activated.connect(func(_i): _on_use())
	add_child(_list)
	var row := HBoxContainer.new()
	_path = LineEdit.new()
	_path.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_path.tooltip_text = "Путь мира: res://worlds/…, user://terra_worlds/… или любая папка на диске"
	_path.text_submitted.connect(func(_t): _on_use())
	row.add_child(_path)
	row.add_child(_button("…", func(): _open_dialog("world_dir"), "Выбрать папку мира"))
	add_child(row)
	row = HBoxContainer.new()
	row.add_child(_button("Открыть в рельефе", _on_use, "Выделенный TerraTerrain переключается на этот мир (его несохранённые правки сначала сохраняются). Двойной щелчок — то же."))
	row.add_child(_button("Пирамида", _on_pyramid, "Пересчитать грубые уровни над самым подробным с данными на диске"))
	row.add_child(_button("⟳", refresh, "Обновить список"))
	add_child(row)

	_title("Генератор: новый мир / перегенерировать")
	var g := _grid()
	_gen_type = OptionButton.new()
	_gen_type.fit_to_longest_item = false
	_gen_type.clip_text = true
	for nm in ["синтетика (континенты, горы)", "остров T1 (как в ship-simulator)", "спектр: хребты как волны (FFT)"]:
		_gen_type.add_item(nm)
	_gen_type.item_selected.connect(func(_i): _rows())
	_label(g, "Генератор")
	g.add_child(_gen_type)
	_seed = _spin(g, "Зерно", 1, 1000000, 7, 1)
	var c0 := g.get_child_count()
	_isl["center_x"] = _spin(g, "Остров: центр x, м", -1e7, 1e7, 0, 1)
	_isl["center_z"] = _spin(g, "Остров: центр z, м", -1e7, 1e7, 0, 1)
	_isl["sea_depth"] = _spin(g, "Остров: глубина моря, м", 1, 6000, 60, 1)
	_isl["detail_amp"] = _spin(g, "Остров: детали мельче 10 м, м", 0, 20, 1, 0.1)
	for i in range(c0, g.get_child_count()):
		_isl_rows.append(g.get_child(i))
	c0 = g.get_child_count()
	var d := TerraGenerator.SPECTRAL_DEFAULTS
	for r in [["spec_amp", "Хребты: высота, м", 0, 8000, 10],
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
			["spec_period", "Период поля (повтор), м", 2000, 131072, 1000]]:
		_spec[r[0]] = _spin(g, r[1], r[2], r[3], float(d[r[0]]), r[4])
	_label(g, "Острые долины вместо гребней")
	var inv := CheckBox.new()
	inv.button_pressed = bool(d["spec_invert"])
	g.add_child(inv)
	_spec["spec_invert"] = inv
	for i in range(c0, g.get_child_count()):
		_spec_rows.append(g.get_child(i))
	for r in [["island_r", "Море вокруг: радиус суши, м (0 — нет)", 0, 1e6, 0, 100],
			["island_cx", "…центр x, м", -1e7, 1e7, 0, 1], ["island_cz", "…центр z, м", -1e7, 1e7, 0, 1],
			["island_shore", "…ширина берега, м", 10, 20000, 2500, 10],
			["island_coast", "…извилины берега, м", 0, 50000, 3500, 10],
			["island_shelf", "…шельф у берега, м", 0, 500, 25, 1],
			["island_depth", "…глубина моря, м", 1, 8000, 400, 1]]:
		_imask[r[0]] = _spin(g, r[1], r[2], r[3], r[4], r[5])
		(_imask[r[0]] as SpinBox).tooltip_text = "Суша в круге радиуса (берег изрезан), вокруг — море: шельф у берега, дальше глубина. Поверх любого генератора"
	_spacing = _spin(g, "Шаг уровня 0, м", 0.125, 64, 1, 0.125)
	_levels = _spin(g, "Уровней", 1, 20, 12, 1)
	_label(g, "Имя (папка)")
	_new_name = LineEdit.new()
	_new_name.placeholder_text = "например island_42"
	_new_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	g.add_child(_new_name)
	_label(g, "Где")
	_new_root = OptionButton.new()
	_new_root.fit_to_longest_item = false
	_new_root.clip_text = true
	_new_root.add_item("в проекте (%s)" % WORLDS_RES)
	_new_root.add_item("вне проекта (%s)" % WORLDS_USER)
	_new_root.select(1)
	g.add_child(_new_root)
	add_child(g)
	row = HBoxContainer.new()
	row.add_child(_button("Предпросмотр 16 км", _preview_16km, "Рельеф генератора формы на квадрате 16 км у нуля мира: светотень, выше — светлее"))
	_prev_info = Label.new()
	_prev_info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_prev_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(_prev_info)
	add_child(row)
	_preview = TextureRect.new()
	_preview.custom_minimum_size = Vector2(256, 256)
	_preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_preview.visible = false
	add_child(_preview)
	row = HBoxContainer.new()
	row.add_child(_button("Создать новый мир", _on_create, "Новая папка мира (имя, место выше); выделенный TerraTerrain переключается на него"))
	row.add_child(_button("Перегенерировать текущий", _on_regenerate, "Мир из поля пути получает генератор из формы"))
	add_child(row)
	_reset = CheckBox.new()
	_reset.text = "сбросить правки мира (кисти, эрозию, импорт) — удалить тайлы с диска"
	_reset.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_reset)
	_confirm = ConfirmationDialog.new()
	_confirm.title = "Terra: перегенерировать мир"
	_confirm.confirmed.connect(func(): _regenerate(true))
	add_child(_confirm)

	_title("Импорт")
	add_child(_button("DEM (.json от dem_to_raw.py)…", func(): _open_dialog("dem")))
	g = _grid()
	_imp["level"] = _spin(g, "Уровень", 0, 19, 0, 1)
	_imp["x"] = _spin(g, "Угол x, м", -1e7, 1e7, 0, 1)
	_imp["z"] = _spin(g, "Угол z, м", -1e7, 1e7, 0, 1)
	_imp["scale"] = _spin(g, "Масштаб h", -1e5, 1e5, 1, 0.0001)
	_imp["offset"] = _spin(g, "Смещение h, м", -1e5, 1e5, 0, 0.01)
	_imp["raw_w"] = _spin(g, "raw: ширина", 1, 1e6, 1025, 1)
	_imp["raw_h"] = _spin(g, "raw: высота", 1, 1e6, 1025, 1)
	add_child(g)
	add_child(_button("Карта высот (EXR / PNG / R16 / R32)…", func(): _open_dialog("heightmap")))
	_info = Label.new()
	_info.custom_minimum_size.x = 100
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info.modulate = Color(1, 1, 1, 0.75)
	add_child(_info)
	_dlg = EditorFileDialog.new()
	_dlg.access = EditorFileDialog.ACCESS_FILESYSTEM
	_dlg.file_selected.connect(_on_file)
	_dlg.dir_selected.connect(_on_file)
	add_child(_dlg)
	_rows()


# ---------------- виджеты ----------------

func _title(t: String) -> void:
	add_child(HSeparator.new())
	var l := Label.new()
	l.text = t
	l.modulate = Color(0.75, 0.85, 1.0)
	add_child(l)


func _grid() -> GridContainer:
	var g := GridContainer.new()
	g.columns = 2
	g.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return g


func _label(g: Control, t: String) -> void:
	var l := Label.new()
	l.text = t
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = 120
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	g.add_child(l)


func _spin(g: Control, label: String, lo: float, hi: float, v: float, step: float) -> SpinBox:
	_label(g, label)
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = v
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.custom_minimum_size.x = 90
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


func _msg(t: String, err := false) -> void:
	if err:
		push_error("Terra: " + t)
	else:
		print("Terra: " + t)
	_info.text = t


func _rows() -> void:
	for n in _isl_rows:
		n.visible = _gen_type.selected == 1
	for n in _spec_rows:
		n.visible = _gen_type.selected == 2
	if _gen_type.selected != 2:
		_preview.visible = false


func _t() -> TerraTerrain:
	return plugin.terrain() if plugin != null else null


# ---------------- миры ----------------

## Миры в res://worlds, user://terra_worlds и мир выделенного рельефа.
func refresh() -> void:
	var t := _t()
	if _path.text == "" and t != null:
		_path.text = t.world_path
	var cur := _path.text.strip_edges()
	_list.clear()
	var seen := {}
	for root in [WORLDS_RES, WORLDS_USER]:
		var d := DirAccess.open(root)
		if d == null:
			continue
		for nm in d.get_directories():
			var p: String = root.path_join(nm)
			if FileAccess.file_exists(p.path_join("world.json")):
				_add_item(p)
				seen[p] = true
	for p in [cur, t.world_path if t != null else ""]:
		if p != "" and not seen.has(p) and FileAccess.file_exists(str(p).path_join("world.json")):
			_add_item(p)
			seen[p] = true
	for i in _list.item_count:
		if str(_list.get_item_metadata(i)) == cur:
			_list.select(i)


func _add_item(p: String) -> void:
	var kind := ""
	var j = JSON.parse_string(FileAccess.get_file_as_string(p.path_join("world.json")))
	if j is Dictionary:
		var g = j.get("generator")
		if g is Dictionary:
			kind = {"island_t1": "остров T1", "spectral": "спектр"}.get(str(g.get("type", "")), "синтетика") + \
				", зерно %d" % int(g.get("seed", 0))
		else:
			kind = "без генератора (DEM / импорт)"
	var t := _t()
	var mark := "● " if t != null and t.world_path == p else ""
	_list.add_item("%s%s — %s" % [mark, p.get_file(), kind])
	_list.set_item_metadata(_list.item_count - 1, p)
	_list.set_item_tooltip(_list.item_count - 1, p + "\n" + ProjectSettings.globalize_path(p))


## Форма генератора ← мир (тип, зерно, параметры, шаг, уровни).
func _form_from_world(p: String) -> void:
	var j = JSON.parse_string(FileAccess.get_file_as_string(p.path_join("world.json")))
	if not (j is Dictionary):
		return
	_spacing.value = float(j.get("spacing", 1.0))
	_levels.value = int(j.get("levels", 12))
	var g = j.get("generator")
	if not (g is Dictionary):
		return
	_seed.value = int(g.get("seed", 7))
	var ty := str(g.get("type", ""))
	_gen_type.select(1 if ty == "island_t1" else (2 if ty == "spectral" else 0))
	for k in _isl:
		if g.has(k):
			_isl[k].value = float(g[k])
	for k in _spec:
		if g.has(k):
			if _spec[k] is CheckBox:
				_spec[k].button_pressed = bool(g[k])
			else:
				_spec[k].value = float(g[k])
	for k in _imask:
		_imask[k].value = float(g.get(k, 0.0 if k == "island_r" else _imask[k].value))
	_rows()


func _gen_dict() -> Dictionary:
	var d := {"seed": int(_seed.value)}
	if _gen_type.selected == 1:
		d["type"] = "island_t1"
		for k in _isl:
			d[k] = _isl[k].value
	elif _gen_type.selected == 2:
		d["type"] = "spectral"
		for k in _spec:
			d[k] = _spec[k].button_pressed if _spec[k] is CheckBox else _spec[k].value
	if _imask["island_r"].value > 0.0:
		for k in _imask:
			d[k] = _imask[k].value
	return d


func _gen_kind() -> String:
	return ["синтетика", "остров T1", "спектр"][_gen_type.selected]


## Выделенный TerraTerrain → мир из поля пути (его несохранённые правки сохраняются).
func _on_use() -> void:
	var p := _path.text.strip_edges()
	var t := _t()
	if t == null:
		_msg("в сцене нет TerraTerrain", true)
		return
	if TerraWorld.open(p) == null:
		_msg("нет мира " + p, true)
		return
	if t.is_dirty():
		t.save()
	var ur := plugin.get_undo_redo()
	ur.create_action("Terra: мир " + p.get_file(), UndoRedo.MERGE_DISABLE, t)
	ur.add_do_property(t, &"world_path", p)
	ur.add_undo_property(t, &"world_path", t.world_path)
	ur.commit_action()
	_msg("рельеф показывает мир " + p)
	refresh()
	dock.on_terrain_changed()


func _on_pyramid() -> void:
	var t := _t()
	var w := t.world if t != null and t.world_path == _path.text.strip_edges() else TerraWorld.open(_path.text.strip_edges())
	if w == null:
		_msg("нет мира", true)
		return
	var finest := -1
	for lv in w.levels:
		if w.store != null and not w.store.list_tiles(lv).is_empty():
			finest = lv
			break
	if finest < 0:
		_msg("на диске нет тайлов (миру с генератором пирамида не нужна)", true)
		return
	var t0 := Time.get_ticks_msec()
	var n := w.build_pyramid(finest)
	w.save()
	_msg("пирамида над уровнем %d: %d тайлов за %d мс" % [finest, n, Time.get_ticks_msec() - t0])


func _on_create() -> void:
	var nm := _new_name.text.strip_edges().replace("/", "_").replace("\\", "_")
	if nm == "":
		nm = ("island_%d" if _gen_type.selected == 1 else "world_%d") % int(_seed.value)
	var root := WORLDS_RES if _new_root.selected == 0 else WORLDS_USER
	var p := root.path_join(nm)
	if TerraWorld.open(p) != null:
		_msg("мир %s уже есть — другое имя или выберите его в списке" % p, true)
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(p))
	var w := TerraWorld.create(p, {"name": nm, "spacing": _spacing.value, "levels": int(_levels.value),
		"generator": _gen_dict()})
	if w == null:
		_msg("не удалось создать " + p, true)
		return
	_path.text = p
	if root == WORLDS_RES:
		EditorInterface.get_resource_filesystem().scan()
	_msg("создан мир %s: %s, зерно %d" % [p, _gen_kind(), int(_seed.value)])
	_on_use()
	var t := _t()
	if t != null and (_gen_type.selected == 1 or _imask["island_r"].value > 0.0) and t.water_level < -10000.0:
		t.water_level = 0.0


func _on_regenerate() -> void:
	var p := _path.text.strip_edges()
	if TerraWorld.open(p) == null:
		_msg("нет мира %s — выберите мир в списке или создайте новый" % p, true)
		return
	if _reset.button_pressed:
		_confirm.dialog_text = "Мир %s: новый генератор (%s, зерно %d) и УДАЛИТЬ с диска все правки — кисти, эрозию, импорт. Отменить нельзя. Продолжить?" % [
			p, _gen_kind(), int(_seed.value)]
		_confirm.popup_centered()
	else:
		_regenerate(false)


## Новый генератор у мира (правки на диске по reset: остаются поверх / удаляются), рельеф перезагружается.
func _regenerate(reset: bool) -> void:
	var p := _path.text.strip_edges()
	var t := _t()
	var on_terrain: bool = t != null and t.world_path == p
	if on_terrain and t.is_dirty() and not reset:
		t.save()
	var w := TerraWorld.open(p)
	if w == null:
		_msg("нет мира " + p, true)
		return
	var note := ""
	if reset:
		note = "; удалено с диска файлов тайлов: %d" % _remove_tiles(p)
		w.spacing = _spacing.value
		w.levels = int(_levels.value)
	elif absf(_spacing.value - w.spacing) > 1e-9 or int(_levels.value) != w.levels:
		note = "; шаг и число уровней меняются только со сбросом правок — оставлены прежние"
	w.generator = TerraGenerator.from_dict(_gen_dict())
	var err := w.save_meta()
	if err != OK:
		_msg("не записан world.json: %s" % error_string(err), true)
		return
	if on_terrain:
		t._reload()
	_msg("мир %s перегенерирован: %s, зерно %d%s%s" % [p, _gen_kind(), int(_seed.value), note,
		"" if reset else " (правки на диске лежат поверх нового рельефа)"])
	refresh()
	dock.on_terrain_changed()


## Удалить тайлы мира с диска (папки L*), world.json остаётся. Только по подтверждению пользователя.
func _remove_tiles(p: String) -> int:
	var removed := 0
	var d := DirAccess.open(p)
	if d == null:
		return 0
	for sub in d.get_directories():
		if not str(sub).begins_with("L"):
			continue
		var sd := DirAccess.open(p.path_join(sub))
		if sd == null:
			continue
		for f in sd.get_files():
			if sd.remove(f) == OK:
				removed += 1
		d.remove(sub)
	return removed


func _preview_16km() -> void:
	var g := TerraGenerator.from_dict(_gen_dict())
	var t0 := Time.get_ticks_msec()
	var n := 256
	var sp := 16000.0 / n
	var h: PackedFloat32Array = g.heights(-n / 2, -n / 2, n, sp)
	var ms := Time.get_ticks_msec() - t0
	_preview.texture = ImageTexture.create_from_image(hillshade(h, n, sp))
	_preview.visible = true
	var lo := INF
	var hi := -INF
	for v in h:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	_prev_info.text = "%.0f…%.0f м, %d мс" % [lo, hi, ms]


## Светотень n×n высот (шаг sp, м): свет с северо-запада, выше — светлее (из old).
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
			var tt := (h[j * n + i] - lo) / maxf(1e-6, hi - lo)
			var c := Color(0.3, 0.38, 0.22).lerp(Color(0.55, 0.5, 0.4), minf(1.0, tt / 0.6))
			if tt > 0.6:
				c = c.lerp(Color(0.92, 0.92, 0.95), (tt - 0.6) / 0.4)
			img.set_pixel(i, j, c * (0.25 + 0.85 * sh))
	return img


# ---------------- импорт ----------------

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
		"heightmap":
			_dlg.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
			_dlg.add_filter("*.exr, *.png, *.hdr, *.webp, *.tga", "Изображения")
			_dlg.add_filter("*.r16, *.raw", "raw u16")
			_dlg.add_filter("*.r32", "raw f32")
			_dlg.title = "Карта высот"
	_dlg.popup_file_dialog()


## Мир для импорта: мир выделенного рельефа, если путь тот же (без двух писателей), иначе открыть / создать.
func _import_world() -> TerraWorld:
	var p := _path.text.strip_edges()
	var t := _t()
	if t != null and t.world != null and t.world_path == p:
		return t.world
	var w := TerraWorld.open(p)
	if w == null:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(p))
		w = TerraWorld.create(p, {"name": p.get_file(), "spacing": _spacing.value, "levels": int(_levels.value)})
	return w


func _on_file(path: String) -> void:
	match _dlg_mode:
		"world_dir":
			_path.text = path
			_on_use()
		"dem":
			var w := _import_world()
			var res := TerraIO.import_dem(w, path)
			if res.has("error"):
				_msg(str(res["error"]), true)
				return
			var n := w.build_pyramid(res["level"])
			w.save()
			_msg("DEM: %d тайлов на уровне %d, пирамида %d тайлов, %d мс" % [res["tiles"], res["level"], n, res["ms"]])
		"heightmap":
			var w := _import_world()
			var lv := int(_imp["level"].value)
			var gx := TerraIO.snap(w, lv, _imp["x"].value)
			var gz := TerraIO.snap(w, lv, _imp["z"].value)
			var res: Dictionary
			var ext := path.get_extension().to_lower()
			if ext == "r16" or ext == "raw" or ext == "r32":
				res = TerraIO.import_raw(w, path, int(_imp["raw_w"].value), int(_imp["raw_h"].value),
					"r32" if ext == "r32" else "r16", lv, gx, gz, _imp["scale"].value, _imp["offset"].value)
			else:
				var img := Image.load_from_file(path)
				if img == null:
					_msg("не читается: " + path, true)
					return
				res = TerraIO.import_image(w, img, lv, gx, gz, _imp["scale"].value, _imp["offset"].value)
			if res.has("error"):
				_msg(str(res["error"]), true)
				return
			var n := w.build_pyramid(lv)
			w.save()
			_msg("карта высот: %d тайлов на уровне %d (шаг %.2f м), пирамида %d" % [res["tiles"], lv, w.spacing_at(lv), n])
	var t := _t()
	if t != null and t.world_path == _path.text.strip_edges():
		t._reload()
	refresh()
