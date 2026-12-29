@tool
extends EditorPlugin
## Плагин редактора Terra (T2): кисти рельефа во вьюпорте 3D по выделенному TerraTerrain, панель «Terra»
## (editor/terra_dock.gd), отмена мазка (снимки тайлов до/после — побитово), сохранение мира вместе со сценой (Ctrl+S).
##
## Перенесено из старой Terra (ветка old, plugin.gd, TS3) без инструментов зон, дорог, вокселей, скелета, областей и
## пера — они вернутся своими этапами (T3–T4). Управление кистью — как в old:
##   ЛКМ — мазок; Ctrl — наоборот (вдавить / опустить); Shift — сгладить; Alt + клик — взять высоту для «Выровнять»;
##   Ctrl + колесо — радиус; Shift + колесо — сила. Пока кнопка зажата и мышь стоит, кисть продолжает действовать.

const Dock := preload("res://addons/terra/editor/terra_dock.gd")
const AreaGizmo := preload("res://addons/terra/editor/terra_area_gizmo.gd")

var brush: TerraBrush
var brush_enabled := true            ## «Курсор» (false) — кисть не действует, только высота под курсором
var _dock: Control
var _terrain: TerraTerrain = null
var _gizmo: EditorNode3DGizmoPlugin
var _area: TerraArea = null          ## выделенная область (T4)
var pen := false                     ## перо: клики добавляют точки контура выделенной области
var _pen_drag := -1                  ## тянется ручка этой точки
var _pen_before: Array = []
var _stroking := false
var _hover: Variant = null           ## локальная точка под курсором (Vector3) или null
var _invert := false
var _base_op := 0
var _base_strength := 0.0
var _base_dir := 1
var _ending := false                 ## мазок эрозии отпущен, очередь отпечатков ещё считается в фоне
var _paint_t := 0.0
## V1 (20.12): кисть «вода и наносы» на видеокарте — окно эрозии вокруг кисти (TerraGpuErosion), шаги каждый кадр,
## рельеф меняется на глазах; кисть ушла из окна — окно закрывается и открывается новое; мазок — одно действие отмены.
var gpu_brush := false
var gpu_steps_per_frame := 20
var _gw: TerraGpuErosion = null
var _gsnap := {}
var _gpu_stroke := false
## Последняя мировая точка под курсором (x, y, z) — участок вкладки «Эрозия».
var last_hover_world := PackedFloat64Array()
## V3: кисть «Объём» (не операция TerraBrush — ведёт плагин, TerraVolumeEdit): 0 — нет, 1 — копать / насыпать (Ctrl)
## «столбом», 2 — тоннель по пути мыши (снята с панели), 3 — фигура: клик ставит TerraVolumeCutter.
var volume_op := 0
var _vol_stroke := false
var _vsnap := {}
var _vbefore: Array = []
var _vlast := Vector3.INF            ## центр прошлого отпечатка (мировые м)
var _vinvert := false
var _vdir := Vector3.DOWN            ## луч взгляда (для тоннеля)
var vol_edit := TerraVolumeEdit.new()
var sheet_smooth := true           ## «Сгладить» на полу и потолке тоннеля — счётом кисти рельефа по листу (false — объёмное, как до 23.12)
## V3: фигуры объёма — проход за кадр, одно действие отмены на непрерывное движение
var _cut_t: Node = null
var _cut_snap := {}
var _cut_before: Array = []
var _cut_idle := 0.0
var cut_last_ms := 0.0
var cut_test_drag := false               ## самопроверка: «кнопка мыши зажата»


func _enter_tree() -> void:
	Engine.set_meta(&"terra_plugin", self)      # карта «Terra 2D» (addons/terra_map) находит плагин так
	_gizmo = AreaGizmo.new()
	_gizmo.plugin = self
	add_node_3d_gizmo_plugin(_gizmo)
	brush = TerraBrush.new()
	_dock = Dock.new()
	_dock.plugin = self
	_dock.name = "Terra"
	add_control_to_dock(DOCK_SLOT_RIGHT_UL, _dock)
	scene_changed.connect(func(_root): if _dock: _dock.on_terrain_changed())
	(func(): if _dock: _dock.on_terrain_changed()).call_deferred()
	set_process(true)
	if OS.get_environment("TERRA_SELFTEST") != "" and ResourceLoader.exists("res://tests/terra/editor/editor_selftest.gd"):
		var st = load("res://tests/terra/editor/editor_selftest.gd").new()
		set_meta(&"selftest", st)
		st.run.call_deferred(self)   # проверка кисти, отмены и сохранения в редакторе (terra_check.bat)
	print("Terra: plugin loaded, core: %s" % TerraNative.describe())


func _exit_tree() -> void:
	# потоки полей и подгрузки — дождаться до выгрузки скриптов и библиотеки (иначе падение при закрытии редактора)
	var root := EditorInterface.get_edited_scene_root()
	if root != null:
		for t in _find_terrains(root):
			t.shutdown()
	TerraFields._reap(true)
	if brush != null and brush._etask >= 0:
		WorkerThreadPool.wait_for_task_completion(brush._etask)
		brush._etask = -1
	if brush != null and brush._rp_task >= 0:
		WorkerThreadPool.wait_for_task_completion(brush._rp_task)
		brush._rp_task = -1
	if _gizmo:
		remove_node_3d_gizmo_plugin(_gizmo)
		_gizmo = null
	if Engine.has_meta(&"terra_plugin") and Engine.get_meta(&"terra_plugin") == self:
		Engine.remove_meta(&"terra_plugin")
	if _dock:
		remove_control_from_docks(_dock)
		_dock.queue_free()
		_dock = null


## Рельеф для панели: выделенный, иначе первый в открытой сцене.
func terrain() -> TerraTerrain:
	if _terrain != null and is_instance_valid(_terrain) and _terrain.is_inside_tree():
		return _terrain
	var root := EditorInterface.get_edited_scene_root()
	if root == null:
		return null
	var all := _find_terrains(root)
	return all[0] if not all.is_empty() else null


func _handles(object: Object) -> bool:
	return object is TerraTerrain or object is TerraArea


func area() -> TerraArea:
	return _area if _area != null and is_instance_valid(_area) and _area.is_inside_tree() else null


func _edit(object: Object) -> void:
	_cursor_off()
	if object is TerraArea:
		var was := area()
		_area = object
		if _area.terrain() != null:
			_terrain = _area.terrain()
		if _dock and was == null:
			_dock.show_tab("Области")     # выделили область — её вкладка
	else:
		if object == null and pen:
			set_pen(false)
		_area = null
		if object is TerraTerrain:
			_terrain = object
	if _dock:
		_dock.on_terrain_changed()


## Перо вкл/выкл (панель «Области»). Включение без выделенной области ничего не делает.
func set_pen(on: bool) -> void:
	pen = on and area() != null
	_pen_drag = -1
	if _dock:
		_dock.on_pen_changed()


## Новая область — дочерний узел рельефа, выделяется, перо включено (контур с нуля).
func new_area() -> TerraArea:
	var t := terrain()
	if t == null:
		return null
	var root := EditorInterface.get_edited_scene_root()
	var a := TerraArea.new()
	a.name = "Area"
	a.closed = false
	var ur := get_undo_redo()
	ur.create_action("Terra: новая область")
	ur.add_do_method(t, &"add_child", a, true)
	ur.add_do_method(a, &"set_owner", root)
	ur.add_do_reference(a)
	ur.add_undo_method(t, &"remove_child", a)
	ur.commit_action()
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(a)
	_area = a
	_terrain = t
	set_pen(true)
	return a


func _area_state(a: TerraArea) -> Array:
	return [a.anchors.duplicate(), a.handles_in.duplicate(), a.handles_out.duplicate(), a.closed]


func _area_restore(a: TerraArea, v: Array) -> void:
	if a == null or not is_instance_valid(a):
		return
	a.handles_in = v[1]
	a.handles_out = v[2]
	a.anchors = v[0]
	a.closed = v[3]


func _area_commit(a: TerraArea, title: String, before: Array) -> void:
	var ur := get_undo_redo()
	ur.create_action(title, UndoRedo.MERGE_DISABLE, a)
	ur.add_do_method(self, &"_area_restore", a, _area_state(a))
	ur.add_undo_method(self, &"_area_restore", a, before)
	ur.commit_action(false)


## Перо: ЛКМ — точка (тянуть — ручки кривой), клик в первую точку или Enter — замкнуть, Backspace — убрать
## последнюю, Esc — закончить незамкнутым.
func _pen_input(cam: Camera3D, event: InputEvent) -> int:
	var a := area()
	if a == null:
		return AFTER_GUI_INPUT_PASS
	if event is InputEventKey and event.pressed and not event.echo:
		var k := (event as InputEventKey).keycode
		if k == KEY_BACKSPACE:
			var b := _area_state(a)
			a.remove_last_point()
			a.closed = false
			_area_commit(a, "Terra: перо — убрать точку", b)
			return AFTER_GUI_INPUT_STOP
		if k == KEY_ENTER or k == KEY_KP_ENTER:
			if a.point_count() >= 3:
				var b2 := _area_state(a)
				a.closed = true
				_area_commit(a, "Terra: перо — замкнуть", b2)
			set_pen(false)
			return AFTER_GUI_INPUT_STOP
		if k == KEY_ESCAPE:
			set_pen(false)
			return AFTER_GUI_INPUT_STOP
		return AFTER_GUI_INPUT_PASS
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		var mb := event as InputEventMouseButton
		if mb.pressed:
			var p = _gizmo.screen_to_local(a, cam, mb.position)
			if p == null:
				return AFTER_GUI_INPUT_STOP
			_pen_before = _area_state(a)
			# клик рядом с первой точкой — замкнуть
			if a.point_count() >= 3 and not a.closed:
				var first := a.global_transform * Vector3(a.anchors[0].x, 0.0, a.anchors[0].y)
				var hit = _gizmo.screen_to_local(a, cam, mb.position)
				var g0 := cam.unproject_position(first)
				var gt := terrain()
				if gt != null and gt.world != null:
					var w0 := a.world_transform() * Vector3(a.anchors[0].x, 0.0, a.anchors[0].y)
					var h0 := gt.world.height_at(w0.x, w0.z)
					if not is_nan(h0):
						first.y = h0 - (gt.origin.origin_y if gt.origin else 0.0)
						g0 = cam.unproject_position(first)
				if g0.distance_to(mb.position) < 12.0 and hit != null:
					a.closed = true
					_area_commit(a, "Terra: перо — замкнуть", _pen_before)
					set_pen(false)
					return AFTER_GUI_INPUT_STOP
			if a.closed:
				# замкнутый контур: перо начинает его заново
				a.handles_in = PackedVector2Array()
				a.handles_out = PackedVector2Array()
				a.anchors = PackedVector2Array()
				a.closed = false
			a.add_point(p)
			_pen_drag = a.point_count() - 1
			return AFTER_GUI_INPUT_STOP
		elif _pen_drag >= 0:
			_pen_drag = -1
			_area_commit(a, "Terra: перо — точка", _pen_before)
			return AFTER_GUI_INPUT_STOP
	if event is InputEventMouseMotion and _pen_drag >= 0:
		var p2 = _gizmo.screen_to_local(a, cam, (event as InputEventMouseMotion).position)
		if p2 != null and _pen_drag < a.point_count():
			var v: Vector2 = p2 - a.anchors[_pen_drag]
			# мелкое движение — угол (без ручек)
			a.set_point_handles(_pen_drag, v if v.length() > 0.5 else Vector2.ZERO)
		return AFTER_GUI_INPUT_STOP
	return AFTER_GUI_INPUT_PASS


func _make_visible(visible: bool) -> void:
	if not visible:
		_cursor_off()


func _cursor_off() -> void:
	TerraVoxelPiece.set_cursor(Vector3.ZERO, -1.0, Color.WHITE, 1.0, false)
	var t := terrain()
	if t != null and t.renderer != null:
		t.renderer.set_brush_cursor(Vector2.ZERO, -1.0)


func _forward_3d_gui_input(cam: Camera3D, event: InputEvent) -> int:
	var t := terrain()
	if t == null or t.world == null:
		return AFTER_GUI_INPUT_PASS
	if area() != null:
		# выделена область: перо или обычный гизмо (ручки, W/E/R), кисть не действует
		if pen:
			return _pen_input(cam, event)
		if event is InputEventMouseMotion:
			var ha = t.raycast_local(cam.project_ray_origin(event.position), cam.project_ray_normal(event.position), cam.far)
			_dock.show_inspector(t, ha)
		return AFTER_GUI_INPUT_PASS
	if not brush_enabled:
		if event is InputEventMouseMotion:
			var h = t.raycast_local(cam.project_ray_origin(event.position), cam.project_ray_normal(event.position), cam.far)
			_dock.show_inspector(t, h)
			if h != null:
				last_hover_world = t.local_to_world(h)
		return AFTER_GUI_INPUT_PASS
	brush.world = t.world
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and (mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			var k := 1.15 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.15
			if mb.ctrl_pressed:
				brush.radius = clampf(brush.radius * k, 0.5, 20000.0)
			elif mb.shift_pressed:
				brush.strength = clampf(brush.strength * k, 0.001, 10000.0)
			else:
				return AFTER_GUI_INPUT_PASS
			_dock.sync_from_brush()
			_update_hover(cam, mb.position)
			return AFTER_GUI_INPUT_STOP
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return AFTER_GUI_INPUT_PASS
		_update_hover(cam, mb.position)
		if mb.pressed:
			if _hover == null:
				return AFTER_GUI_INPUT_PASS
			var w := t.local_to_world(_hover)
			if mb.alt_pressed:
				brush.target = w[1]
				brush.auto_target = false
				_dock.sync_from_brush()
				return AFTER_GUI_INPUT_STOP
			_begin(mb.ctrl_pressed, mb.shift_pressed, w)
			return AFTER_GUI_INPUT_STOP
		elif _stroking:
			_end()
			return AFTER_GUI_INPUT_STOP
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		_update_hover(cam, mm.position)
		if _stroking and _gpu_stroke:
			return AFTER_GUI_INPUT_STOP     # кисть на видеокарте ведёт _process
		if _stroking and _vol_stroke:
			if _hover != null:
				var vw := t.local_to_world(_hover)
				if _vin >= 0:
					_vol_inner_dab(Vector3(vw[0], vw[1], vw[2]))
				else:
					_vol_dab(Vector3(vw[0], vw[1], vw[2]))
			return AFTER_GUI_INPUT_STOP
		if _stroking and _hover != null:
			var w := t.local_to_world(_hover)
			brush.stroke_to(w[0], w[2], 0.0)
			_vol_also(Vector3(w[0], w[1], w[2]))
			_dock.show_stats()
			return AFTER_GUI_INPUT_STOP
	return AFTER_GUI_INPUT_PASS


func _update_hover(cam: Camera3D, pos: Vector2) -> void:
	var t := terrain()
	_vdir = cam.project_ray_normal(pos)
	_hover = TerraVolumeEdit.raycast(t, cam.project_ray_origin(pos), _vdir, cam.far)
	_dock.show_inspector(t, _hover)
	if _hover == null:
		t.renderer.set_brush_cursor(Vector2.ZERO, -1.0)
		TerraVoxelPiece.set_cursor(Vector3.ZERO, -1.0, Color.WHITE, 1.0, false)
	else:
		last_hover_world = t.local_to_world(_hover)
		var col := Color(0.4, 0.8, 1.0) if _invert else Color(1.0, 0.85, 0.2)
		if brush.is_erode() or brush.op == TerraBrush.Op.RIVER_PATH:
			col = Color(0.55, 0.6, 1.0)
		t.renderer.set_brush_cursor(Vector2(_hover.x, _hover.z), brush.radius, col, clampf(brush.hardness, 0.05, 0.95))
		# курсор на поверхности объёма. На верхе земли кисть рельефа работает как на обычном рельефе — кольцо по xz.
		# На внутренней поверхности (тоннель) и у «Сгладить» по объёму — шар действия кисти: «сгладить» — радиус
		# кисти, «поднять / опустить» — половина
		var im := inner_mode(false, false)
		var ball := TerraVolumeEdit.last_hit_inner or (TerraVolumeEdit.last_hit_piece and im == 2)
		var cr := brush.radius
		if TerraVolumeEdit.last_hit_inner and im != 2 and im >= 0:
			cr = 0.5 * brush.radius
		TerraVoxelPiece.set_cursor(_hover, cr, col, clampf(brush.hardness, 0.05, 0.95), ball)


## Окно эрозии на видеокарте у точки (x, z): уровень — чтобы радиус кисти был ≤ 64 клеток, сторона — 8 радиусов.
func _gpu_window(x: float, z: float) -> TerraGpuErosion:
	var t := terrain()
	var r := brush.radius
	var lv := 0
	while lv < t.world.levels - 1 and r / t.world.spacing_at(lv) > 64.0:
		lv += 1
	var half := maxf(4.0 * r, 64.0 * t.world.spacing_at(lv))
	var pr := {"rain": 0.012 * brush.strength, "seed": randi() % 100000,
		"sea_level": t.water_level if t.water_level > -10000.0 else -1.0e9}
	var g := TerraGpuErosion.new(t.world, lv, Rect2(x - half, z - half, 2.0 * half, 2.0 * half), PackedFloat32Array(), pr)
	if not g.ok():
		return null
	g.snap = _gsnap               # один снимок отмены на весь мазок
	g.set_brush(x, z, r, clampf(brush.hardness, 0.0, 0.95))
	return g


func _gpu_close() -> void:
	if _gw != null:
		_gw.apply()
		_gw.free_gpu()
		_gw = null


func _begin(invert: bool, smooth: bool, w: PackedFloat64Array) -> void:
	TerraVolumeEdit.tile_mode = TerraVolumeEdit.TileMode.FOLLOW
	if volume_op == 3 and terrain() != null:
		# «Объём: фигура» — клик ставит фигуру (выделена: двигать гизмо)
		add_cutter(terrain(), terrain().world_to_local(w[0], w[1], w[2]))
		return
	if volume_op > 0 and terrain() != null:
		TerraVolumeEdit.in_stroke = true
		_stroking = true
		_vol_stroke = true
		_vsnap = {}
		_vbefore = TerraVolumeEdit.pieces_state(terrain())
		_vlast = Vector3.INF
		_vinvert = invert
		_vol_dab(Vector3(w[0], w[1], w[2]))
		return
	# курсор на внутренней поверхности объёма (стенка, пол, потолок тоннеля), кисть «Поднять / опустить»: та же кисть
	# работает с объёмом — насыпает / выкапывает шаром (решение 22.12 03:26: кисти должны применяться к тоннелю).
	# («Сгладить» — общим мазком ниже: тайлы вне клеток с объёмом + объём, _vol_also.) На верхе земли в клетке с
	# объёмом — обычный мазок кистью рельефа: объём принимает его разницей высот (V4).
	if terrain() != null and TerraVolumeEdit.last_hit_inner and not gpu_brush and inner_mode(smooth, invert) < 0:
		# у остальных кистей (шум, выровнять, террасы, штамп, эрозия…) внутри тоннеля действия пока нет; над тоннелем
		# они работают по земле. Раньше такой мазок молча менял землю над тоннелем.
		if _dock:
			_dock._stats.text = "Внутри тоннеля действуют «Поднять / опустить», «Сгладить», а по полу и потолку — «Выровнять», «Шум», «Задать высоту», «Террасы», «Штамп». Остальные кисти — по земле сверху."
		return
	if terrain() != null and TerraVolumeEdit.last_hit_inner and inner_mode(smooth, invert) >= 0 and inner_mode(smooth, invert) != 2:
		TerraVolumeEdit.in_stroke = true
		_stroking = true
		_vol_stroke = true
		_vin = inner_mode(smooth, invert)
		_vsnap = {}
		_vkind = -1
		if _vin == 3:
			# по листу: пол или потолок под курсором (у стенки листа нет — мазок не начинается)
			_vkind = TerraVolumeEdit.sheet_kind(terrain(), Vector3(w[0], w[1], w[2]))
			if _vkind < 0:
				_stroking = false
				_vol_stroke = false
				_vin = -1
				TerraVolumeEdit.in_stroke = false
				if _dock:
					_dock._stats.text = "Эта кисть внутри тоннеля работает по полу и потолку; на стенке — «Поднять / опустить» и «Сгладить»."
				return
			_vtarget = brush.target
			_invert = invert
			_base_dir = brush.direction
			if invert and TerraBrush.has_direction(brush.op):
				brush.direction = -brush.direction
			if brush.op == TerraBrush.Op.FLATTEN and brush.auto_target:
				brush.target = w[1]
		_vbefore = TerraVolumeEdit.pieces_state(terrain())
		_vlast = Vector3.INF
		_vol_inner_dab(Vector3(w[0], w[1], w[2]))
		return
	if gpu_brush and not smooth and TerraGpuErosion.available():
		TerraVolumeEdit.in_stroke = true
		_stroking = true
		_gpu_stroke = true
		_gsnap = {}
		TerraVolumeEdit.tile_mode = TerraVolumeEdit.TileMode.MASKED     # вода считает сток по карте высот
		_vmix_begin()
		_gw = _gpu_window(w[0], w[2])
		return
	if _ending:
		# прошлый мазок эрозии ещё досчитывается — досчитать и закрыть сейчас
		brush.erode_drain()
		_ending = false
		_end_finish()
	_invert = invert
	_base_op = brush.op
	_base_strength = brush.strength
	_base_dir = brush.direction
	if smooth:
		brush.op = TerraBrush.Op.SMOOTH
		brush.strength = 0.5
	elif invert and TerraBrush.has_direction(brush.op):
		brush.direction = -brush.direction     # Ctrl — наоборот (вдавить / выдавить)
	_stroking = true
	# как куски объёма принимают правку тайлов этой кистью (V4): «Сгладить» — разницей высот там, где поверхность
	# объёма передаётся высотами тайлов (у полостей и отвесных стенок работает объёмное сглаживание, тот же мазок);
	# кисти со стоком по карте высот — не над полостями; остальные — разницей высот
	_vlast = Vector3.INF
	TerraVolumeEdit.begin_tile_stroke(terrain(), brush, tile_mode_for(brush.op),
		brush.op in [TerraBrush.Op.SMOOTH, TerraBrush.Op.FLATTEN, TerraBrush.Op.SET, TerraBrush.Op.TERRACE])
	_vmix_begin()
	brush.begin_stroke(w[0], w[2])
	if not _under_roof(w):
		brush.stroke_to(w[0], w[2], 1.0 / 30.0)
	_vol_also(Vector3(w[0], w[1], w[2]))
	_dock.show_stats()


## Как куски объёма принимают правку тайлов кистью op (TerraVolumeEdit.TileMode).
static func tile_mode_for(op: int) -> int:
	if op == TerraBrush.Op.SMOOTH:
		return TerraVolumeEdit.TileMode.DETAIL
	if op in [TerraBrush.Op.ERODE, TerraBrush.Op.ERODE_SCREE, TerraBrush.Op.ERODE_RIDGE, TerraBrush.Op.RIVER,
			TerraBrush.Op.SPECTRAL, TerraBrush.Op.RIVER_PATH]:
		return TerraVolumeEdit.TileMode.MASKED
	return TerraVolumeEdit.TileMode.FOLLOW


## Режим кисти рельефа внутри тоннеля: 2 — сгладить, 1 — насыпать («Поднять»), 0 — выкопать («Поднять» с Ctrl или
## с отрицательной силой), 3 — по листу: пол или потолок тоннеля меняется той же кистью, что рельеф (выровнять, шум,
## задать высоту, террасы, штамп — TerraVolumeEdit.sheet_dab); −1 — у этой кисти нет действия внутри (эрозия, реки…).
var _vin := -1
var _vkind := -1                    ## мазок по листу: 0 — пол, 1 — потолок (по первой точке мазка)
var _vtarget := 0.0                 ## цель кисти до мазка по листу (у «Выровнять» цель мазка — высота листа под курсором)
const SHEET_OPS := [TerraBrush.Op.FLATTEN, TerraBrush.Op.NOISE, TerraBrush.Op.SET, TerraBrush.Op.TERRACE, TerraBrush.Op.STAMP]
const SMOOTH_KEEP := 0.5


func inner_mode(smooth: bool, invert: bool) -> int:
	if gpu_brush:
		return -1
	if smooth or brush.op == TerraBrush.Op.SMOOTH:
		return 2
	if brush.op == TerraBrush.Op.RAISE:
		var down := invert != (brush.direction < 0.0)
		return 0 if down else 1
	if brush.op in SHEET_OPS and TerraVolumeEdit.sheet_ok():
		return 3
	return -1


## Отпечаток кисти рельефа по поверхности тоннеля (мировая точка попадания луча): сгладить — шар радиуса кисти, сила
## 0…1; насыпать / выкопать — шар в половину радиуса кисти с центром в точке (ДОПУЩЕНИЕ: так отпечаток не забивает
## тоннель целиком и не пробивает стену насквозь при радиусе кисти ≈ радиусу тоннеля).
func _vol_inner_dab(p: Vector3) -> void:
	var t := terrain()
	if t == null:
		return
	var r := brush.radius
	var ei: Object = Engine.get_singleton(&"EditorInterface")
	var owner_node: Node = ei.call("get_edited_scene_root") if ei != null else null
	var op := {}
	if _vin == 3:
		# по листу: отпечаток через десятую радиуса (dt — как у кадра 1/30 с: сила «Шума» в м/с)
		if _vlast != Vector3.INF and _vlast.distance_to(p) < 0.1 * r:
			return
		_vlast = p
		vol_edit.sheet_dab(t, brush, p, _vkind, 1.0 / 30.0)
		_dock.show_volume_stats(vol_edit)
		return
	if _vin == 2:
		if _vlast != Vector3.INF and _vlast.distance_to(p) < 0.25 * r:
			return
		# сила кисти «Сгладить» у рельефа — единицы (обычно 1…5); по объёму за отпечаток — её десятая (0.05…0.6):
		# с полной силой десяток отпечатков подряд съедал стенку в 2–3 м насквозь (проба 22.12 07:07). fill — грунт
		# убывает вдвое медленнее, чем заполняются впадины; тонкую стенку ядро не протирает насквозь (terracore 0.64)
		op = {"op": 2, "shape": 0, "a": p, "r": r, "smooth": clampf(brush.strength * 0.1, 0.05, 0.6), "fill": SMOOTH_KEEP}
		# курсор на земле (не под крышей): объёмное сглаживание — только у столбцов, где у верха объёма есть мелкий
		# рельеф, которого нет в тайлах (следы фигуры, ступеньки, отвесные стенки — TerraVoxelPiece.rough); остальное
		# тот же мазок сглаживает счётом тайлов. Под крышей — всё, до чего дотянулся шар кисти.
		if not TerraVolumeEdit.last_hit_inner:
			op["detail_only"] = true
	else:
		var rr := 0.5 * r
		if _vlast != Vector3.INF and _vlast.distance_to(p) < 0.4 * rr:
			return
		op = {"op": _vin, "shape": 0, "a": p, "r": rr, "smooth": maxf(0.05, (1.0 - clampf(brush.hardness, 0.0, 1.0)) * 0.5 * rr)}
	_vlast = p
	vol_edit.apply(t, [op], _vsnap, owner_node, _vin == 2)      # сглаживание — только клетки с объёмом
	_dock.show_volume_stats(vol_edit)


func is_painting() -> bool:
	return _stroking or _ending


func _end() -> void:
	_stroking = false
	if _vol_stroke:
		_vol_stroke = false
		var tv := terrain()
		if tv != null and _vin >= 0:
			TerraVolumeEdit.merge(tv, _vsnap)       # тоннель засыпан целиком — куска не остаётся
		if _vin == 3:
			brush.target = _vtarget
			brush.direction = _base_dir
		_vin = -1
		TerraVolumeEdit.in_stroke = false
		if tv != null:
			var after := TerraVolumeEdit.pieces_state(tv)
			if not (_vsnap.get("before", {}) as Dictionary).is_empty() or not TerraVolumeEdit.same_state(after, _vbefore):
				TerraVolumeEdit.pack_states(_vbefore, after)
				var ur := get_undo_redo()
				ur.create_action("Terra: объём", UndoRedo.MERGE_DISABLE, tv)
				ur.add_do_method(self, &"_apply_volume", tv, _vsnap.get("after", {}), after)
				ur.add_undo_method(self, &"_apply_volume", tv, _vsnap.get("before", {}), _vbefore)
				ur.commit_action(false)
		_vsnap = {}
		_dock.show_stats()
		return
	if _gpu_stroke:
		_gpu_stroke = false
		_gpu_close()
		var t := terrain()
		if t != null:
			TerraVolumeEdit.flush_follow(t)
			_commit_stroke("Terra: вода и наносы (кисть)", t, _gsnap.get("before", {}), _gsnap.get("after", {}))
		TerraVolumeEdit.tile_mode = TerraVolumeEdit.TileMode.FOLLOW
		TerraVolumeEdit.in_stroke = false
		_vmix = false
		_gsnap = {}
		_dock.show_stats()
		return
	if (brush.is_erode() and brush.erode_busy()) or (brush.op == TerraBrush.Op.RIVER_PATH and brush.river_path_busy()):
		_ending = true           # очередь отпечатков досчитывается в фоне — конец мазка, когда опустеет
		return
	_end_finish()


## Мазок кистью рельефа при кусках объёма: куски за мазок могут измениться (следуют за тайлами; у «Сгладить» —
## объёмное сглаживание и полоса у края клетки) — их состояние до мазка (_vbefore) идёт в то же действие отмены.
## Без этого отмена возвращала только тайлы, а куски «догоняли» их по разнице высот — не точно (проверка 22.12 08:51
## на кусках пользователя: после отмены «Поднять» у воронки оставались шипы).
var _vmix := false


func _vmix_begin() -> void:
	_vmix = false
	var t := terrain()
	if t != null and not TerraVolumeEdit.pieces_of(t).is_empty():
		_vmix = true
		_vsnap = {}
		_vbefore = TerraVolumeEdit.pieces_state(t)


## Действие отмены мазка кистью рельефа: тайлы (before / after) и, если изменились куски объёма, — их состояние.
func _commit_stroke(title: String, t: TerraTerrain, before: Dictionary, after: Dictionary, merge := false) -> void:
	var mixed := _vmix
	_vmix = false
	var pieces_after := []
	if mixed:
		if merge:
			# «Сгладить» объём могло закрыть полость целиком — такой кусок становится обычным рельефом. У мазков со
			# следованием полости не закрываются (и столбцы кусков к этому времени ещё не пересчитаны)
			TerraVolumeEdit.merge(t, _vsnap)
		pieces_after = TerraVolumeEdit.pieces_state(t)
		if (_vsnap.get("before", {}) as Dictionary).is_empty() and TerraVolumeEdit.same_state(pieces_after, _vbefore):
			mixed = false            # объём не изменился — обычное действие отмены
		else:
			TerraVolumeEdit.pack_states(_vbefore, pieces_after)      # в историю — сжатые плотности изменившихся кусков
	if not mixed and before.is_empty():
		_vsnap = {}
		return
	var ur := get_undo_redo()
	ur.create_action(title, UndoRedo.MERGE_DISABLE, t)
	if mixed:
		# порядок: тайлы объёмных записей, поверх — тайлы кисти (её «до» снято раньше, «после» — позже всех),
		# в конце — куски (по состоянию; тайлы к этому времени уже на месте)
		ur.add_do_method(self, &"_apply_snapshot", t, _vsnap.get("after", {}))
		ur.add_do_method(self, &"_apply_snapshot", t, after)
		ur.add_do_method(self, &"_apply_volume", t, {}, pieces_after)
		ur.add_undo_method(self, &"_apply_snapshot", t, _vsnap.get("before", {}))
		ur.add_undo_method(self, &"_apply_snapshot", t, before)
		ur.add_undo_method(self, &"_apply_volume", t, {}, _vbefore)
	else:
		ur.add_do_method(self, &"_apply_snapshot", t, after)
		ur.add_undo_method(self, &"_apply_snapshot", t, before)
	ur.commit_action(false)          # уже применено мазком
	_vsnap = {}


## Курсор «Сгладить» на объёме под крышей (внутри тоннеля): кисть рельефа в этой точке не действует — иначе она
## сглаживала бы обычный рельеф наверху, над тоннелем, пока работаешь внутри. Объём сглаживается как обычно.
func _under_roof(_w: PackedFloat64Array) -> bool:
	return brush.op == TerraBrush.Op.SMOOTH and TerraVolumeEdit.last_hit_inner and terrain() != null


func _vol_also(p: Vector3) -> void:
	var t := terrain()
	if t == null or brush.op != TerraBrush.Op.SMOOTH or gpu_brush:
		return
	var r := brush.radius
	var near := false
	for q in TerraVolumeEdit.pieces_of(t):
		var a := q.apron * q.cell
		var x0 := q.corner.x + a
		var z0 := q.corner.z + a
		var x1 := q.corner.x + (q.cells.x - q.apron) * q.cell
		var z1 := q.corner.z + (q.cells.z - q.apron) * q.cell
		var dx := maxf(maxf(x0 - p.x, p.x - x1), 0.0)
		var dz := maxf(maxf(z0 - p.z, p.z - z1), 0.0)
		if dx * dx + dz * dz < r * r:
			near = true
			break
	if not near or not _vmix:
		return
	if sheet_smooth and TerraVolumeEdit.last_hit_inner and TerraVolumeEdit.sheet_ok():
		# внутри тоннеля на полу или потолке (23.12): «Сгладить» — счётом кисти рельефа по листу, как на земле: неровности
		# расплываются, стенки и толщина крыши не съедаются. На стенке листа нет — там объёмное сглаживание, как раньше.
		var kind := TerraVolumeEdit.sheet_kind(t, p)
		if kind >= 0:
			if _vlast != Vector3.INF and _vlast.distance_to(p) < 0.1 * r:
				return
			_vlast = p
			vol_edit.sheet_dab(t, brush, p, kind, 1.0 / 30.0, TerraVolumeEdit.sheet_smooth_passes(t))
			_dock.show_volume_stats(vol_edit)
			return
	_vin = 2
	_vol_inner_dab(p)
	_vin = -1


func _end_finish() -> void:
	var t := terrain()
	var revert := TerraVolumeEdit.tile_mode == TerraVolumeEdit.TileMode.REVERT
	var smooth_stroke := brush.op == TerraBrush.Op.SMOOTH       # объёмное сглаживание могло закрыть полость
	if t != null:
		if revert:
			# «Сгладить»: до снимка «после» и до смены режима — иначе последний кадр кисти куски приняли бы за
			# правку рельефа
			TerraVolumeEdit.flush_tiles(t)
		else:
			TerraVolumeEdit.flush_follow(t)      # куски принимают последний кадр кисти до снимка своего состояния
	var snap := brush.end_stroke()
	TerraVolumeEdit.end_tile_stroke(brush)
	brush.river_features = []    # подмывы берегов вокселями — вернутся с вокселями
	brush.stroke_stats = {}
	var op := _base_op
	brush.op = _base_op
	brush.strength = _base_strength
	brush.direction = _base_dir
	_invert = false
	if t == null:
		_vmix = false
		return
	_commit_stroke("Terra: %s" % TerraBrush.OP_NAMES[op], t, snap["before"], snap["after"], revert or smooth_stroke)
	_dock.show_stats()


func map_stroke(phase: int, t: TerraTerrain, x: float, z: float, invert := false, smooth := false) -> void:
	if t == null or t.world == null:
		return
	if phase == 0:
		_terrain = t
		brush.world = t.world
		_hover = _map_hover(t, x, z)
		_begin(invert, smooth, PackedFloat64Array([x, 0.0, z]))
	elif phase == 1 and _stroking:
		_hover = _map_hover(t, x, z)
		brush.stroke_to(x, z, 0.0)
		_dock.show_stats()
	elif phase == 2 and _stroking:
		_end()
		_hover = null


func _map_hover(t: TerraTerrain, x: float, z: float) -> Vector3:
	var ox := t.origin.origin_x if t.origin else 0.0
	var oz := t.origin.origin_z if t.origin else 0.0
	return Vector3(x - ox, 0.0, z - oz)


## Отпечаток кисти «Объём» в мировой точке p (поверхность под курсором).
## Копать / насыпать (Ctrl): «столб» (TerraVolumeEdit.column_height) — шар, продолженный вверх / вниз: яма или насыпь
## без нависаний; центр — на высоте рельефа ДО мазка (иначе каждый отпечаток брал бы уже выкопанное дно и мазок
## проваливался); между отпечатками — сплошная траншея (отрезок), отпечаток — когда курсор ушёл на 0.15 радиуса.
## Тоннель: шар уходит от поверхности вдоль луча взгляда на радиус, между отпечатками — капсула (нависания, пещеры).
func _vol_dab(p: Vector3) -> void:
	var t := terrain()
	if t == null:
		return
	var r := brush.radius
	var sm := maxf(0.05, (1.0 - clampf(brush.hardness, 0.0, 1.0)) * 0.5 * r)
	var ei: Object = Engine.get_singleton(&"EditorInterface")
	var owner_node: Node = ei.call("get_edited_scene_root") if ei != null else null
	if volume_op == 1:
		var c1 := Vector3(p.x, TerraVolumeEdit.height_before(t.world, _vsnap, p.x, p.z), p.z)
		if is_nan(c1.y):
			return
		if _vlast != Vector3.INF and Vector2(_vlast.x - c1.x, _vlast.z - c1.z).length() < 0.15 * r:
			return
		var op := {"op": 1 if _vinvert else 0, "column": 1, "shape": 0, "a": c1, "r": r, "smooth": sm}
		if _vlast != Vector3.INF and _vlast.distance_to(c1) <= 16.0 * r:
			op["shape"] = 1
			op["a"] = _vlast
			op["b"] = c1
		_vlast = c1
		vol_edit.apply(t, [op], _vsnap, owner_node)
		_dock.show_volume_stats(vol_edit)
		return
	var c := p + _vdir.normalized() * r
	if _vlast != Vector3.INF and _vlast.distance_to(c) < 0.4 * r:
		return
	var proto := {"op": 1 if _vinvert else 0, "shape": 0, "r": r, "smooth": sm,
		"rough": 0.08 * r * clampf(brush.strength, 0.0, 2.0), "rough_scale": maxf(0.5, 0.6 * r)}
	# путь от прошлого отпечатка — кусками не длиннее радиуса (окно правки — клетки рядом с каждым куском);
	# скачок мыши дальше 16 радиусов — тоннель заново
	var pts: Array[Vector3] = [c]
	var prev := _vlast
	if _vlast != Vector3.INF:
		var d := _vlast.distance_to(c)
		if d <= 16.0 * r:
			pts.clear()
			var nseg := maxi(1, ceili(d / r))
			for i in range(1, nseg + 1):
				pts.append(_vlast.lerp(c, float(i) / nseg))
		else:
			prev = Vector3.INF
	for q in pts:
		var op := proto.duplicate()
		op["seed"] = randi() % 100000
		if prev != Vector3.INF:
			op["shape"] = 1
			op["a"] = prev
			op["b"] = q
		else:
			op["a"] = q
		vol_edit.apply(t, [op], _vsnap, owner_node)
		prev = q
	_vlast = c
	_dock.show_volume_stats(vol_edit)


func _apply_volume(t: TerraTerrain, tiles: Dictionary, pieces: Array) -> void:
	if t == null or not is_instance_valid(t) or t.world == null:
		return
	if not tiles.is_empty():
		TerraBrush.apply_snapshot(t.world, tiles)
	var ei: Object = Engine.get_singleton(&"EditorInterface")
	TerraVolumeEdit.restore_pieces(t, pieces, ei.call("get_edited_scene_root") if ei != null else null)
	if _dock:
		_dock.show_stats()


## Действие отмены из готовых снимков (эрозия участка — уже применено).
## Действие отмены для правки тайлов, сделанной не мазком (область, расчёт эрозии по области): snap — тайлы до и
## после. Если под правкой есть куски объёма, они принимают её здесь же (до записи действия): mode — как
## (TerraVolumeEdit.TileMode; по умолчанию — как расчёты со стоком: не над полостями), contract — правка тянет высоты
## к цели (выровнять, сгладить, вставить). Состояние кусков и тайлы после приёма идут в то же действие.
func commit_snapshot(title: String, t: TerraTerrain, snap: Dictionary, mode := TerraVolumeEdit.TileMode.MASKED,
		contract := false) -> void:
	if (snap.get("before", {}) as Dictionary).is_empty():
		return
	var mixed := false
	var pb := []
	var pa := []
	if t != null and t.world != null and not TerraVolumeEdit.pieces_of(t).is_empty():
		pb = TerraVolumeEdit.pieces_state(t)             # куски правку ещё не приняли (это делается раз в кадр)
		var m0 := TerraVolumeEdit.tile_mode
		var c0 := TerraVolumeEdit.tile_contract
		TerraVolumeEdit.tile_mode = mode
		TerraVolumeEdit.tile_contract = contract
		TerraVolumeEdit.absorb(t)
		TerraVolumeEdit.flush_parents(t.world)
		TerraVolumeEdit.tile_mode = m0
		TerraVolumeEdit.tile_contract = c0
		pa = TerraVolumeEdit.pieces_state(t)
		# тайлы «после» — какими они стали после приёма (над полостью правка возвращена к верху объёма)
		var after: Dictionary = snap["after"]
		for k in after:
			var tl: TerraTile = t.world.cached_by_key(k)
			if tl == null or tl.level != 0:
				continue
			if after[k] is Dictionary:
				(after[k] as Dictionary)["h"] = tl.heights.duplicate()
			elif after[k] is PackedFloat32Array:
				after[k] = tl.heights.duplicate()
		mixed = not TerraVolumeEdit.same_state(pa, pb)
		if mixed:
			TerraVolumeEdit.pack_states(pb, pa)
	var ur := get_undo_redo()
	ur.create_action(title, UndoRedo.MERGE_DISABLE, t)
	ur.add_do_method(self, &"_apply_snapshot", t, snap["after"])
	ur.add_undo_method(self, &"_apply_snapshot", t, snap["before"])
	if mixed:
		ur.add_do_method(self, &"_apply_volume", t, {}, pa)
		ur.add_undo_method(self, &"_apply_volume", t, {}, pb)
	ur.commit_action(false)


func _apply_snapshot(t: TerraTerrain, snap: Dictionary) -> void:
	if t != null and is_instance_valid(t) and t.world != null and not snap.is_empty():
		TerraBrush.apply_snapshot(t.world, snap)
		if _dock:
			_dock.show_stats()


## Фигуры объёма (TerraVolumeCutter): сдвинули гизмо с зажатой кнопкой мыши — вырезать проход от прежнего
## положения; без кнопки (ввод числа, отмена сдвига Ctrl+Z) — только запомнить положение. Пауза 0.6 с — действие
## отмены «Terra: фигура объёма».
func _cutters(delta: float) -> void:
	var drag := Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) or cut_test_drag
	var ei: Object = Engine.get_singleton(&"EditorInterface")
	var owner_node: Node = ei.call("get_edited_scene_root") if ei != null else null
	for cu in TerraVolumeCutter.all:
		var c: TerraVolumeCutter = cu
		if not is_instance_valid(c) or not c.is_inside_tree():
			continue
		var t := c.terrain()
		if t == null or t.world == null:
			continue
		var xf: Transform3D = (t as Node3D).global_transform.affine_inverse() * c.global_transform
		xf.basis = xf.basis.orthonormalized()
		var org := Vector3(t.origin.origin_x, t.origin.origin_y, t.origin.origin_z) if t.origin else Vector3.ZERO
		var ops := []
		if c.stamp_requested:
			c.stamp_requested = false
			ops.append(c.op_at(xf, org, randi() % 100000))
		if c.have_last and c.carve and drag and not xf.is_equal_approx(c.last_xform):
			var mv := xf.origin - c.last_xform.origin
			if c.follow_motion and c.shape != TerraVolumeCutter.Shape.SPHERE and mv.length() > 1e-3:
				# ось — по движению: фигура разворачивается (видно, что режет), проход — с этим поворотом
				var bb := TerraVolumeCutter.basis_along(mv)
				var gx := (t as Node3D).global_transform * Transform3D(bb, xf.origin)
				c.global_basis = gx.basis.orthonormalized()
				xf.basis = bb
				ops.append_array(c.sweep_ops(Transform3D(bb, c.last_xform.origin), xf, org))
			else:
				ops.append_array(c.sweep_ops(c.last_xform, xf, org))
		c.last_xform = xf
		c.have_last = true
		if ops.is_empty():
			continue
		if _cut_t != t:
			_cut_finish()
			_cut_t = t
			_cut_snap = {}
			_cut_before = TerraVolumeEdit.pieces_state(t)
		var t0 := Time.get_ticks_usec()
		vol_edit.apply(t, ops, _cut_snap, owner_node)
		cut_last_ms = (Time.get_ticks_usec() - t0) / 1000.0
		_cut_idle = 0.0
		if _dock:
			_dock.show_volume_stats(vol_edit)
	if _cut_t != null:
		_cut_idle += delta
		if _cut_idle > 0.6 and not drag:
			_cut_finish()


func _cut_finish() -> void:
	if _cut_t == null or not is_instance_valid(_cut_t):
		_cut_t = null
		return
	var t: TerraTerrain = _cut_t
	_cut_t = null
	# пологие ямы и траншеи — сразу обычный рельеф; тоннели, нависания и ямы с отвесной стенкой остаются объёмом
	TerraVolumeEdit.merge(t, _cut_snap)
	var after := TerraVolumeEdit.pieces_state(t)
	if (_cut_snap.get("before", {}) as Dictionary).is_empty() and TerraVolumeEdit.same_state(after, _cut_before):
		return
	TerraVolumeEdit.pack_states(_cut_before, after)
	var ur := get_undo_redo()
	ur.create_action("Terra: фигура объёма", UndoRedo.MERGE_DISABLE, t)
	ur.add_do_method(self, &"_apply_volume", t, _cut_snap.get("after", {}), after)
	ur.add_undo_method(self, &"_apply_volume", t, _cut_snap.get("before", {}), _cut_before)
	ur.commit_action(false)
	_cut_snap = {}


## Все куски объёма — в обычный рельеф (force): тоннели закрываются, отвесные стенки становятся уклоном в отсчёт.
## Одно действие отмены.
func merge_volume(force: bool) -> Dictionary:
	var t := terrain()
	if t == null or t.world == null:
		return {"merged": 0, "kept": 0}
	_cut_finish()
	var before := TerraVolumeEdit.pieces_state(t)
	var snap := {}
	var r := TerraVolumeEdit.merge(t, snap, force)
	if int(r["merged"]) > 0:
		var after := TerraVolumeEdit.pieces_state(t)
		TerraVolumeEdit.pack_states(before, after)
		var ur := get_undo_redo()
		ur.create_action("Terra: объём в рельеф", UndoRedo.MERGE_DISABLE, t)
		ur.add_do_method(self, &"_apply_volume", t, snap.get("after", {}), after)
		ur.add_undo_method(self, &"_apply_volume", t, snap.get("before", {}), before)
		ur.commit_action(false)
	return r


## Выделенная фигура объёма (или последняя поставленная, если она ещё в сцене).
var _last_cutter: TerraVolumeCutter = null


func selected_cutter() -> TerraVolumeCutter:
	var ei: Object = Engine.get_singleton(&"EditorInterface")
	if ei != null:
		for n in ei.call("get_selection").call("get_selected_nodes"):
			if n is TerraVolumeCutter:
				return n
	if _last_cutter != null and is_instance_valid(_last_cutter) and _last_cutter.is_inside_tree():
		return _last_cutter
	return null


func set_cutter_params(c: TerraVolumeCutter, p: Dictionary) -> void:
	c.shape = p.get("shape", c.shape)
	c.radius = p.get("radius", c.radius)
	c.length = p.get("length", c.length)
	c.radius2 = p.get("radius2", c.radius2)
	c.add = p.get("add", c.add)
	c.carve = p.get("carve", c.carve)
	c.follow_motion = p.get("follow", c.follow_motion)
	c.name = "Volume" + TerraVolumeCutter.SHAPE_NAMES[c.shape]


## Новая фигура объёма у точки (мировые м) — потомок рельефа, выделена (гизмо W / E).
func add_cutter(t: TerraTerrain, at_local: Vector3) -> TerraVolumeCutter:
	var c := TerraVolumeCutter.new()
	c.name = "VolumeCutter"
	if _dock != null:
		set_cutter_params(c, _dock.figure_params())
	_last_cutter = c
	t.add_child(c, true)
	var ei: Object = Engine.get_singleton(&"EditorInterface")
	var root: Node = ei.call("get_edited_scene_root") if ei != null else null
	if root != null:
		c.owner = root
	c.global_position = at_local + Vector3(0.0, c.radius * 0.5, 0.0)
	if ei != null:
		var sel: Object = ei.call("get_selection")
		sel.call("clear")
		sel.call("add_node", c)
	return c


## Пока кнопка зажата и мышь стоит — кисть продолжает действовать (поднятие, шум, сглаживание, выравнивание, террасы).
func _process(delta: float) -> void:
	if not TerraVolumeCutter.all.is_empty() or _cut_t != null:
		_cutters(delta)
	if _dock != null:
		_dock.erosion_ui.poll()
		if Engine.get_process_frames() % 15 == 0:
			_dock.poll()
	if _ending:
		brush.erode_pump()
		brush.river_path_pump()
		_dock.show_stats()
		if not brush.erode_busy() and not brush.river_path_busy():
			_ending = false
			_end_finish()
	if _stroking and _gpu_stroke:
		if _hover != null and terrain() != null:
			var hw := terrain().local_to_world(_hover)
			if not _gw.covers(hw[0], hw[2], brush.radius, brush.radius):
				_gpu_close()                 # кисть ушла из окна — новое окно вокруг неё
				_gw = _gpu_window(hw[0], hw[2])
			if _gw != null:
				_gw.set_brush(hw[0], hw[2], brush.radius, clampf(brush.hardness, 0.0, 0.95))
		if _gw != null:
			_gw.step(gpu_steps_per_frame)
			var mx := _gw.apply()
			_dock.show_gpu_stats(_gw, mx)
		return
	if _stroking and brush.is_erode():
		brush.erode_pump()
	if _stroking and brush.op == TerraBrush.Op.RIVER_PATH:
		brush.river_path_pump()         # русло считается в рабочем потоке
	# (мазок по объёму — «копать», шар внутри тоннеля — ведёт движение мыши; кисть рельефа в нём не участвует.
	# До V4 этой проверки не было: при таком мазке кисть рельефа каждый кадр меняла тайлы, без отмены.)
	if _stroking and not _vol_stroke and _hover != null and terrain() != null:
		var op := brush.op
		if op == TerraBrush.Op.RAISE or op == TerraBrush.Op.NOISE or op == TerraBrush.Op.SMOOTH \
				or op == TerraBrush.Op.FLATTEN or op == TerraBrush.Op.TERRACE or brush.is_erode():
			var w := terrain().local_to_world(_hover)
			if brush.is_erode():
				# эрозия: держать на месте — ещё отпечаток не чаще 10 раз в секунду и только когда путь досчитан
				_paint_t += delta
				if _paint_t < 0.1:
					return
				_paint_t = 0.0
				if not brush.erode_busy():
					brush.erode_enqueue(w[0], w[2])
			elif not _under_roof(w):
				brush.dab(w[0], w[2], delta)
			_dock.show_stats()


## Сохранение сцены (Ctrl+S) — сохранить и изменённые миры рельефа в ней.
func _save_external_data() -> void:
	var root := EditorInterface.get_edited_scene_root()
	if root == null:
		return
	for n in _find_terrains(root):
		if n.is_dirty():
			var err: Error = n.save()
			print("Terra: world %s saved (%s)" % [n.world_path, error_string(err)])
	if _dock:
		_dock.poll()


## Есть ли несохранённые изменения (звёздочка у сцены и вопрос при закрытии).
func _get_unsaved_status(for_scene: String) -> String:
	var root := EditorInterface.get_edited_scene_root()
	if root == null or (for_scene != "" and root.scene_file_path != for_scene):
		return ""
	for n in _find_terrains(root):
		if n.is_dirty():
			return "Мир рельефа %s изменён. Сохранить?" % n.world_path
	return ""


func _find_terrains(n: Node) -> Array:
	var out := []
	if n is TerraTerrain:
		out.append(n)
	for c in n.get_children():
		out.append_array(_find_terrains(c))
	return out
