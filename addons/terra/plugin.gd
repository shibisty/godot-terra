@tool
extends EditorPlugin
## Terra — редактор. Панель «Terra» справа (мир, импорт, кисти), узел TerraTerrain (рельеф в сцене).
## TS3: когда выделен TerraTerrain и в панели включена кисть — правка рельефа во вьюпорте 3D:
##   ЛКМ — мазок; Ctrl — наоборот (опустить / ослабить); Shift — сгладить; Ctrl+колесо — радиус,
##   Shift+колесо — сила, Alt+ЛКМ — взять высоту для «Выровнять» / «Задать высоту».
## Мазок — одно действие отмены (Ctrl+Z / Ctrl+Y, побитово). Мир сохраняется вместе со сценой (Ctrl+S).

const Dock := preload("res://addons/terra/editor/terra_dock.gd")
const AreaGizmo := preload("res://addons/terra/editor/terra_area_gizmo.gd")
const ZoneGizmo := preload("res://addons/terra/editor/terra_zone_gizmo.gd")
const VoxelTool := preload("res://addons/terra/editor/terra_voxel_tool.gd")
const SkeletonTool := preload("res://addons/terra/editor/terra_skeleton_tool.gd")

var _dock: Control
var brush: TerraBrush
## Инструмент вьюпорта 3D (панель над видом и кнопки вкладок): курсор (обычный редактор), кисть рельефа,
## эрозия кистью (русла / осыпь), кисть зоны растений, выбор зоны кликом, рисование дороги.
enum Tool { NONE, TERRAIN, ERODE, SCREE, ZONE, ZONE_PICK, ROAD, VOXEL, RIDGE, RIVER, SKELETON }
const TOOL_NAMES := ["Курсор", "Рельеф", "Русла", "Осыпь", "Зона", "Выбрать зону", "Дорога", "Объём", "Хребты", "Река",
	"Скелет"]
const TOOL_TIPS := [
	"Обычный редактор: выделение, гизмо W / E / R (зоны, дороги, области). Кисти не действуют.",
	"Кисть рельефа (вид кисти — вкладка «Кисти»): ЛКМ — мазок, Ctrl — наоборот, Shift — сгладить, Alt+ЛКМ — взять высоту, Ctrl+колесо — радиус, Shift+колесо — сила.",
	"Эрозия кистью — русла по стоку: ЛКМ — врезать (держать на месте — глубже), Ctrl+колесо — радиус, Shift+колесо — сила. Параметры — вкладка «Эрозия».",
	"Эрозия кистью — осыпание склонов круче угла откоса: ЛКМ, держать — сильнее. Ctrl+колесо — радиус.",
	"Кисть зоны растений (выбранной на вкладке «Растения»): ЛКМ — занять, Ctrl+ЛКМ — стереть, Ctrl+колесо — радиус.",
	"Клик по окрашенной зоне — выделить её узел (затем W — двигать, E — повернуть, R — растянуть). Esc — выход.",
	"Дорога: клик по рельефу — точка в конец выделенной дороги (нет выделенной — новая дорога). Backspace — убрать последнюю, Enter / Esc — закончить.",
	"Объём (пещеры, гроты, навесы): ЛКМ — копать (держать — глубже), Ctrl+ЛКМ — насыпать, Shift+ЛКМ — сгладить, Ctrl+колесо — радиус, Shift+колесо — неровность стенок. Под кистью создаётся воксельный кусок.",
	"Хребты по водоразделам (F5): ЛКМ — поднять участок, гребни заострить по стоку перевёрнутого рельефа, долины врезать (держать — выше и острее). Ctrl+колесо — радиус, Shift+колесо — сила. Параметры — вкладка «Эрозия».",
	"Река по стоку (F5): ЛКМ вдоль долины — русло по водосбору (ширина ∝ √водосбора, дно только вниз, плавные берега). В конце мазка — подмытые берега на изгибах, ниши у стенок каньона и котлы под водопадами (воксельные куски; галка на вкладке «Эрозия»).",
	"Скелет дерева (F4): клик по дереву — точки изгиба ветвей, ствола и корней. Тянуть точку — изгиб (Shift — вместе с концом ветви), Delete — убрать точку, Ctrl+ЛКМ по ветви — добавить, R — сбросить ветвь, 1–4 — уровни, K — корни. Дерево леса выходит из пачки, правки — в его зоне.",
]
var tool := Tool.TERRAIN
var brush_enabled: bool:
	get:
		return tool == Tool.TERRAIN or tool == Tool.ERODE or tool == Tool.SCREE or tool == Tool.RIDGE or tool == Tool.RIVER
	set(v):
		set_tool(Tool.TERRAIN if v else Tool.NONE)
var _terrain_op := 0
var voxel_tool = null
var skel_tool = null
var _toolbar: HBoxContainer
var _tool_btns: Array = []
var _tb_radius: SpinBox
var _tb_sync := false
var _edited: Object = null
var _pick_hover: TerraPlantZone = null
var _pick_press := Vector2(-1, -1)
var _focusing := false
var _zgizmo: EditorNode3DGizmoPlugin
var _cur_press := Vector2(-1, -1)
var _terrain: TerraTerrain = null
var _stroking := false
var _hover: Variant = null          ## локальная точка под курсором (Vector3) или null
var _invert := false
var _smooth := false
var _base_op := 0
var _base_strength := 0.0
var _base_dir := 1
var _ending := false                 ## 24.11: мазок эрозии отпущен, очередь отпечатков ещё считается
var _accum0 := true
var _base_surface := 0
var _paint_t := 0.0
var _base_hint := [1.0, 0]
var _gizmo: EditorNode3DGizmoPlugin
var _area: TerraArea = null          ## выделенная область (раздел 22)
var pen := false                     ## перо: клики добавляют точки контура выделенной области
var _pen_drag := -1                  ## тянется ручка этой точки
var _pen_before: Array = []


const SIMPLE_VIEW_KEY := "terra/editor/simple_view"
const SIMPLE_VIEW_CAP := 2048


## 24.11: «Простой вид» редактора (по умолчанию вкл., хранится в настройках редактора) — атласы материалов не больше
## 2048 (видеопамять). До загрузки сцен: библиотека поверхностей собирается уже с ограничением.
static func simple_view_on() -> bool:
	var es := EditorInterface.get_editor_settings()
	if not es.has_setting(SIMPLE_VIEW_KEY):
		es.set_setting(SIMPLE_VIEW_KEY, true)
	return bool(es.get_setting(SIMPLE_VIEW_KEY))


func _enter_tree() -> void:
	TerraSurfaceLibrary.editor_cap = SIMPLE_VIEW_CAP if simple_view_on() else 0
	TerraRenderer.editor_quality_cap = 1 if simple_view_on() else 2
	TerraTime.editor_still = simple_view_on()    # 24.11: в простом виде ветер и рябь в редакторе стоят
	TerraTime.ensure_global()
	brush = TerraBrush.new()
	voxel_tool = VoxelTool.new()
	voxel_tool.plugin = self
	skel_tool = SkeletonTool.new()
	skel_tool.plugin = self
	_dock = Dock.new()
	_dock.plugin = self
	_dock.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_dock.name = "Terra"
	add_control_to_dock(DOCK_SLOT_RIGHT_UL, _dock)
	add_tool_menu_item("Terra: info", _info)
	Engine.set_meta(&"terra_plugin", self)
	# панель — по рельефу открытой сцены и без выделения
	scene_changed.connect(func(_root): if _dock: _dock.on_terrain_changed())
	(func(): if _dock: _dock.on_terrain_changed()).call_deferred()
	_gizmo = AreaGizmo.new()
	_gizmo.plugin = self
	add_node_3d_gizmo_plugin(_gizmo)
	_zgizmo = ZoneGizmo.new()
	_zgizmo.plugin = self
	add_node_3d_gizmo_plugin(_zgizmo)
	_make_toolbar()
	set_process(true)
	if OS.get_environment("TERRA_PROFILE") != "" and ResourceLoader.exists("res://test/editor_profile.gd"):
		var pr = load("res://test/editor_profile.gd").new()
		set_meta(&"profile", pr)
		pr.run.call_deferred(self)   # замер ЦП редактора
	if OS.get_environment("TERRA_VIEWPROF") != "" and ResourceLoader.exists("res://test/view_profile.gd"):
		var vpf = load("res://test/view_profile.gd").new()
		set_meta(&"viewprof", vpf)
		vpf.run.call_deferred(self)   # 24.11: цена вида 3D по частям
	if OS.get_environment("TERRA_BRUSHPROF") != "" and ResourceLoader.exists("res://test/brush_profile.gd"):
		var bp = load("res://test/brush_profile.gd").new()
		set_meta(&"brushprof", bp)
		bp.run.call_deferred(self)   # 23.11: замер кистей (рельеф, штамп, объём)
	if OS.get_environment("TERRA_SELFTEST") != "" and ResourceLoader.exists("res://test/editor_selftest.gd"):
		var st = load("res://test/editor_selftest.gd").new()
		set_meta(&"selftest", st)
		st.run.call_deferred(self)   # проверка UX в редакторе
	print("Terra: plugin loaded, core: %s" % TerraNative.describe())


func _exit_tree() -> void:
	TerraSurfaceLibrary.shutdown()
	# 24.11: падение при закрытии — дождаться фоновых потоков и задач Terra до выгрузки скриптов
	TerraFields._reap(true)
	if brush != null and brush._etask >= 0:
		WorkerThreadPool.wait_for_task_completion(brush._etask)
		brush._etask = -1
	if brush != null and brush._rp_task >= 0:
		WorkerThreadPool.wait_for_task_completion(brush._rp_task)
		brush._rp_task = -1
	remove_tool_menu_item("Terra: info")
	if _toolbar != null:
		remove_control_from_container(CONTAINER_SPATIAL_EDITOR_MENU, _toolbar)
		_toolbar.queue_free()
		_toolbar = null
	if Engine.has_meta(&"terra_plugin") and Engine.get_meta(&"terra_plugin") == self:
		Engine.remove_meta(&"terra_plugin")
	if _gizmo:
		remove_node_3d_gizmo_plugin(_gizmo)
		_gizmo = null
	if _zgizmo:
		remove_node_3d_gizmo_plugin(_zgizmo)
		_zgizmo = null
	if _dock:
		remove_control_from_docks(_dock)
		_dock.queue_free()
		_dock = null


func _info() -> void:
	print("Terra: %s" % TerraNative.describe())


## Рельеф для панели: выделенный, иначе первый в открытой сцене (панель работает и без выделения).
func terrain() -> TerraTerrain:
	if _terrain != null and is_instance_valid(_terrain):
		return _terrain
	var root := EditorInterface.get_edited_scene_root()
	if root == null:
		return null
	var all := _find_terrains(root)
	return all[0] if not all.is_empty() else null


func area() -> TerraArea:
	return _area if _area != null and is_instance_valid(_area) and _area.is_inside_tree() else null


func _handles(object: Object) -> bool:
	return object is TerraTerrain or object is TerraArea or object is TerraPlantZone or object is TerraForest \
		or object is TerraRoad or object is TerraVoxelChunk or object is TerraPlant


func _edit(object: Object) -> void:
	_cursor_off()
	_edited = object
	_highlight_zone(object as TerraPlantZone)
	if object is TerraPlantZone or object is TerraForest or object is TerraRoad:
		# выделили зону / лес / дорогу — кисть рельефа не мешает гизмо и точкам кривой
		var f: TerraForest = (object as TerraPlantZone).forest() if object is TerraPlantZone else object as TerraForest
		var tt: TerraTerrain = f.terrain() if f != null else ((object as TerraRoad).terrain() if object is TerraRoad else null)
		if tt != null:
			_terrain = tt
		_area = null
		if brush_enabled:
			set_tool(Tool.NONE)
		if _dock:
			if object is TerraPlantZone:
				_dock.show_tab("Растения")
				_dock.forest_ui.select_zone_node(object)
			_dock.on_terrain_changed()
		return
	if object is TerraPlant:
		# F4: выделено растение — инструмент «Скелет» берёт его (рельеф не меняется)
		_sync_toolbar()
		if tool == Tool.SKELETON and skel_tool != null:
			skel_tool.select(object)
		return
	if object is TerraVoxelChunk:
		# выделен воксельный кусок — его рельеф; инструмент не меняется (можно копать дальше)
		var vt = (object as TerraVoxelChunk).terrain()
		if vt is TerraTerrain:
			_terrain = vt
		_area = null
		if _dock:
			_dock.on_terrain_changed()
		return
	if object is TerraArea:
		var was := area()
		_area = object
		_terrain = _area.terrain()
		if _dock and was == null:
			_dock.show_tab("Области")     # выделили область — её вкладка
	else:
		if object == null and pen:
			set_pen(false)
		_area = null
		_terrain = object as TerraTerrain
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
		_check_focus.call_deferred()


func _cursor_off() -> void:
	if voxel_tool != null:
		voxel_tool.hide_cursor()
	var t := terrain()
	if t != null and t.renderer != null:
		t.renderer.set_brush_cursor(Vector2.ZERO, -1.0)


var _skel_last := ""
func _skel_msg() -> void:
	if _dock != null and skel_tool.status != _skel_last:
		_skel_last = skel_tool.status
		_dock._msg(_skel_last, false)


func _forward_3d_gui_input(cam: Camera3D, event: InputEvent) -> int:
	if tool == Tool.SKELETON and skel_tool != null:
		var r: int = skel_tool.input(cam, event)
		_skel_msg()
		return r
	var t := terrain()
	if t == null or t.world == null:
		return AFTER_GUI_INPUT_PASS
	if area() != null and (pen or tool == Tool.NONE):
		# выделена область: перо или обычный гизмо (ручки, W/E/R), кисть не действует
		if pen:
			return _pen_input(cam, event)
		if event is InputEventMouseMotion:
			var h = t.raycast_local(cam.project_ray_origin(event.position), cam.project_ray_normal(event.position), cam.far)
			if h != null:
				_dock.show_inspector(t, h)
		return AFTER_GUI_INPUT_PASS
	if tool == Tool.ZONE:
		return _forest_input(cam, event, t)
	if tool == Tool.ZONE_PICK:
		return _zone_pick_input(cam, event, t)
	if tool == Tool.ROAD:
		return _road_input(cam, event, t)
	if tool == Tool.VOXEL:
		return voxel_tool.input(cam, event)
	if not brush_enabled:
		# «Курсор»: клик (без протяжки) по окрашенной зоне — выделить её, как актёра в UE
		if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT \
				and not (event as InputEventMouseButton).shift_pressed:
			var mbc := event as InputEventMouseButton
			if mbc.pressed:
				_cur_press = mbc.position
			elif _cur_press.distance_to(mbc.position) < 4.0:
				_click_zone(cam, mbc.position, t)
		# кисть выключена — только инспектор полей под курсором
		if event is InputEventMouseMotion:
			var h = t.raycast_local(cam.project_ray_origin(event.position), cam.project_ray_normal(event.position), cam.far)
			if h != null:
				_dock.show_inspector(t, h)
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
			_sync_toolbar()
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
		if _stroking and _hover != null:
			var w := t.local_to_world(_hover)
			brush.stroke_to(w[0], w[2], 0.0)
			_dock.show_stats()
			return AFTER_GUI_INPUT_STOP
	return AFTER_GUI_INPUT_PASS


# ---------------- кисть зон растений (вкладка «Растения») ----------------

var _f_before := {}
var _f_stroking := false
var _f_erase := false
var _f_zone: TerraPlantZone = null


func _forest_input(cam: Camera3D, event: InputEvent, t: TerraTerrain) -> int:
	var fp = _dock.forest_ui
	if event is InputEventKey and event.pressed and (event as InputEventKey).keycode == KEY_ESCAPE:
		set_tool(Tool.NONE)
		return AFTER_GUI_INPUT_STOP
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.ctrl_pressed and (mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			fp.set_radius(fp.radius() * (1.15 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.15))
			_sync_toolbar()
			_forest_hover(cam, mb.position, t)
			return AFTER_GUI_INPUT_STOP
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return AFTER_GUI_INPUT_PASS
		_forest_hover(cam, mb.position, t)
		if mb.pressed:
			if _hover == null:
				return AFTER_GUI_INPUT_PASS
			var tz := Time.get_ticks_usec()
			_f_zone = fp.zone(true)          # нет леса или зоны — создать
			TerraForest._slow("зона: найти / создать", tz)
			if _f_zone == null:
				return AFTER_GUI_INPUT_STOP
			_f_stroking = true
			_f_erase = mb.ctrl_pressed
			_f_before = {}
			_forest_dab(t, fp)
			return AFTER_GUI_INPUT_STOP
		elif _f_stroking:
			_f_stroking = false
			var z := _f_zone
			if z == null or not is_instance_valid(z) or _f_before.is_empty():
				return AFTER_GUI_INPUT_STOP
			z.compact()
			var after := z.snapshot(_f_before.keys())
			var ur := get_undo_redo()
			ur.create_action("Terra: зона растений — %s" % ("стереть" if _f_erase else "мазок"), UndoRedo.MERGE_DISABLE, z)
			ur.add_do_method(z, &"apply_snapshot", after)
			ur.add_undo_method(z, &"apply_snapshot", _f_before.duplicate())
			ur.commit_action(false)
			z.update_overlay()
			return AFTER_GUI_INPUT_STOP
	elif event is InputEventMouseMotion:
		_forest_hover(cam, (event as InputEventMouseMotion).position, t)
		if _f_stroking and _hover != null:
			_forest_dab(t, fp)
			return AFTER_GUI_INPUT_STOP
	return AFTER_GUI_INPUT_PASS


func _forest_dab(t: TerraTerrain, fp) -> void:
	if _f_zone == null or not is_instance_valid(_f_zone) or _f_zone.forest() == null:
		return
	var fl: Vector3 = _f_zone.forest().to_local(t.to_global(_hover))
	var td := Time.get_ticks_usec()
	_f_zone.paint(fl.x, fl.z, fp.radius(), not _f_erase, _f_before)
	TerraForest._slow("мазок зоны", td)


func _forest_hover(cam: Camera3D, pos: Vector2, t: TerraTerrain) -> void:
	_hover = t.raycast_local(cam.project_ray_origin(pos), cam.project_ray_normal(pos), cam.far)
	if _hover == null:
		t.renderer.set_brush_cursor(Vector2.ZERO, -1.0)
	else:
		t.renderer.set_brush_cursor(Vector2(_hover.x, _hover.z), _dock.forest_ui.radius(),
			Color(1.0, 0.4, 0.3) if Input.is_key_pressed(KEY_CTRL) else Color(0.4, 1.0, 0.5))


## Выбор зоны кликом: наведение подсвечивает зону, клик (без протяжки) выделяет её узел и включает «Курсор»
## (гизмо W / E / R). Клик мимо зон — ничего.
func _zone_pick_input(cam: Camera3D, event: InputEvent, t: TerraTerrain) -> int:
	if event is InputEventKey and event.pressed and (event as InputEventKey).keycode == KEY_ESCAPE:
		set_tool(Tool.NONE)
		return AFTER_GUI_INPUT_STOP
	var f: TerraForest = _dock.forest_ui.forest()
	if f == null:
		return AFTER_GUI_INPUT_PASS
	if event is InputEventMouseMotion or event is InputEventMouseButton:
		var pos: Vector2 = event.position
		var h = t.raycast_local(cam.project_ray_origin(pos), cam.project_ray_normal(pos), cam.far)
		var z: TerraPlantZone = null
		if h != null:
			var fl: Vector3 = f.to_local(t.to_global(h))
			z = f.zone_node_at(fl.x, fl.z)
		if z != _pick_hover:
			if _pick_hover != null and is_instance_valid(_pick_hover) and _pick_hover != _edited:
				_pick_hover.highlight = false
			_pick_hover = z
			if z != null:
				z.highlight = true
		if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			var mb := event as InputEventMouseButton
			if mb.pressed:
				_pick_press = mb.position
				return AFTER_GUI_INPUT_STOP
			if _pick_press.distance_to(mb.position) < 6.0 and z != null:
				EditorInterface.get_selection().clear()
				EditorInterface.get_selection().add_node(z)
				_pick_hover = null
				set_tool(Tool.NONE)
			_pick_press = Vector2(-1, -1)
			return AFTER_GUI_INPUT_STOP
	return AFTER_GUI_INPUT_PASS


func _click_zone(cam: Camera3D, pos: Vector2, t: TerraTerrain) -> void:
	var f: TerraForest = _dock.forest_ui.forest() if _dock != null else null
	if f == null:
		return
	var h = t.raycast_local(cam.project_ray_origin(pos), cam.project_ray_normal(pos), cam.far)
	if h == null:
		return
	var fl: Vector3 = f.to_local(t.to_global(h))
	var z := f.zone_node_at(fl.x, fl.z)
	if z == null or z == _edited:
		return
	# после того как редактор обработает клик сам
	(func():
		EditorInterface.get_selection().clear()
		EditorInterface.get_selection().add_node(z)).call_deferred()


func _highlight_zone(z: TerraPlantZone) -> void:
	var root := EditorInterface.get_edited_scene_root() if Engine.is_editor_hint() else null
	if root != null:
		for n in root.find_children("*", "TerraPlantZone", true, false):
			if n != z:
				(n as TerraPlantZone).highlight = false
			(n as TerraPlantZone).update_gizmos()
	if z != null:
		z.highlight = true
		z.update_gizmos()


# ---------------- дорога кликами ----------------

func _road_target() -> TerraRoad:
	if _edited is TerraRoad and is_instance_valid(_edited) and (_edited as Node).is_inside_tree():
		return _edited
	for n in EditorInterface.get_selection().get_selected_nodes():
		if n is TerraRoad:
			return n
	return null


static func _curve_points(c: Curve3D) -> Array:
	var out := []
	for i in c.point_count:
		out.append([c.get_point_position(i), c.get_point_in(i), c.get_point_out(i)])
	return out


func _curve_set(r: TerraRoad, pts: Array) -> void:
	if r == null or not is_instance_valid(r) or r.curve == null:
		return
	r.curve.clear_points()
	for e in pts:
		r.curve.add_point(e[0], e[1], e[2])


func _road_input(cam: Camera3D, event: InputEvent, t: TerraTerrain) -> int:
	if event is InputEventKey and event.pressed and not event.echo:
		var k := (event as InputEventKey).keycode
		if k == KEY_ESCAPE or k == KEY_ENTER or k == KEY_KP_ENTER:
			set_tool(Tool.NONE)
			return AFTER_GUI_INPUT_STOP
		if k == KEY_BACKSPACE:
			var r0 := _road_target()
			if r0 != null and r0.curve != null and r0.curve.point_count > 0:
				var b0 := _curve_points(r0.curve)
				r0.curve.remove_point(r0.curve.point_count - 1)
				_road_commit(r0, "Terra: дорога — убрать точку", b0)
			return AFTER_GUI_INPUT_STOP
		return AFTER_GUI_INPUT_PASS
	if event is InputEventMouseMotion:
		var mp := (event as InputEventMouseMotion).position
		_hover = t.raycast_local(cam.project_ray_origin(mp), cam.project_ray_normal(mp), cam.far)
		if _hover == null:
			t.renderer.set_brush_cursor(Vector2.ZERO, -1.0)
		else:
			var r1 := _road_target()
			t.renderer.set_brush_cursor(Vector2(_hover.x, _hover.z), r1.half_width() if r1 != null else 3.0, Color(1.0, 0.75, 0.3))
		return AFTER_GUI_INPUT_PASS
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		var mb := event as InputEventMouseButton
		if not mb.pressed:
			return AFTER_GUI_INPUT_STOP
		var hit = t.raycast_local(cam.project_ray_origin(mb.position), cam.project_ray_normal(mb.position), cam.far)
		if hit == null:
			return AFTER_GUI_INPUT_STOP
		var r := _road_target()
		if r == null:
			r = _dock.road_create(t)
			if r == null:
				return AFTER_GUI_INPUT_STOP
		var before := _curve_points(r.curve)
		var lp: Vector3 = r.to_local(t.to_global(hit))
		r.curve.add_point(lp)
		_road_smooth_tail(r.curve)
		_road_commit(r, "Terra: дорога — точка", before)
		return AFTER_GUI_INPUT_STOP
	return AFTER_GUI_INPUT_PASS


## Плавные ручки у двух последних точек (Катмулл — Ром): дорога кликами — без изломов.
static func _road_smooth_tail(c: Curve3D) -> void:
	var n := c.point_count
	if n < 2:
		return
	var last := c.get_point_position(n - 1)
	var prev := c.get_point_position(n - 2)
	if n >= 3:
		var pp := c.get_point_position(n - 3)
		var tg := (last - pp) / 6.0
		c.set_point_in(n - 2, -tg)
		c.set_point_out(n - 2, tg)
	var tl := (last - prev) / 3.0
	c.set_point_in(n - 1, -tl * 0.5)
	c.set_point_out(n - 1, Vector3.ZERO)


func _road_commit(r: TerraRoad, title: String, before: Array) -> void:
	var ur := get_undo_redo()
	ur.create_action(title, UndoRedo.MERGE_DISABLE, r)
	ur.add_do_method(self, &"_curve_set", r, _curve_points(r.curve))
	ur.add_undo_method(self, &"_curve_set", r, before)
	ur.commit_action(false)


# ---------------- панель инструментов над видом 3D ----------------

func _make_toolbar() -> void:
	_toolbar = HBoxContainer.new()
	_toolbar.add_child(VSeparator.new())
	var l := Label.new()
	l.text = "Terra:"
	_toolbar.add_child(l)
	var grp := ButtonGroup.new()
	for i in TOOL_NAMES.size():
		var b := Button.new()
		b.text = TOOL_NAMES[i]
		b.tooltip_text = TOOL_TIPS[i]
		b.toggle_mode = true
		b.button_group = grp
		b.flat = true
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(func(): set_tool(i))
		_toolbar.add_child(b)
		_tool_btns.append(b)
	_tb_radius = SpinBox.new()
	_tb_radius.min_value = 0.5
	_tb_radius.max_value = 20000.0
	_tb_radius.step = 0.5
	_tb_radius.suffix = "м"
	_tb_radius.prefix = "R"
	_tb_radius.custom_minimum_size = Vector2(96, 0)
	_tb_radius.tooltip_text = "Радиус кисти (Ctrl+колесо во вьюпорте)"
	_tb_radius.value_changed.connect(_on_tb_radius)
	_toolbar.add_child(_tb_radius)
	add_control_to_container(CONTAINER_SPATIAL_EDITOR_MENU, _toolbar)
	_sync_toolbar()


func _on_tb_radius(v: float) -> void:
	if _tb_sync:
		return
	if tool == Tool.ZONE or tool == Tool.ZONE_PICK:
		_dock.forest_ui.set_radius(v)
	elif tool == Tool.VOXEL:
		voxel_tool.radius = v
	else:
		brush.radius = v
		_dock.sync_from_brush()


func _sync_toolbar() -> void:
	if _toolbar == null:
		return
	_toolbar.visible = terrain() != null or tool == Tool.SKELETON or _edited is TerraPlant
	for i in _tool_btns.size():
		(_tool_btns[i] as Button).set_pressed_no_signal(i == tool)
	_tb_sync = true
	var zone_r: bool = tool == Tool.ZONE or tool == Tool.ZONE_PICK
	_tb_radius.editable = tool != Tool.NONE and tool != Tool.ROAD and tool != Tool.ZONE_PICK
	if tool == Tool.VOXEL and voxel_tool != null:
		_tb_radius.value = voxel_tool.radius
	elif zone_r and _dock != null and _dock.forest_ui != null:
		_tb_radius.value = _dock.forest_ui.radius()
	elif brush != null:
		_tb_radius.value = brush.radius
	_tb_sync = false


func sync_toolbar_public() -> void:
	_sync_toolbar()


## Включить инструмент (панель над видом, кнопки вкладок).
func set_tool(t: int) -> void:
	if tool == Tool.TERRAIN and not brush.is_erode():
		_terrain_op = brush.op
	if tool == Tool.ZONE_PICK and _pick_hover != null and is_instance_valid(_pick_hover) and _pick_hover != _edited:
		_pick_hover.highlight = false
	_pick_hover = null
	tool = t
	match t:
		Tool.TERRAIN:
			if brush.is_erode():
				brush.op = _terrain_op
		Tool.ERODE:
			brush.op = TerraBrush.Op.ERODE
		Tool.SCREE:
			brush.op = TerraBrush.Op.ERODE_SCREE
		Tool.RIDGE:
			brush.op = TerraBrush.Op.ERODE_RIDGE
		Tool.RIVER:
			brush.op = TerraBrush.Op.RIVER_PATH     # 24.11: река — по пути мыши (по стоку — в списке кистей)
	_cursor_off()
	if _dock != null:
		if t == Tool.ZONE or t == Tool.ZONE_PICK:
			_dock.show_tab("Растения")
		elif t == Tool.ROAD:
			_dock.show_tab("Дороги")
		elif t == Tool.ERODE or t == Tool.SCREE or t == Tool.RIDGE or t == Tool.RIVER:
			_dock.show_tab("Эрозия")
		_dock.sync_from_brush()
		_dock.on_tool_changed()
	_sync_toolbar()
	if t != Tool.NONE:
		_focus_for_tool(t)


## Ввод во вьюпорте 3D Godot отдаёт плагину, только пока выделен «его» узел. Инструмент включили — выделить
## подходящий: для зоны — саму зону (видна в дереве сцены: TerraTerrain → Forest → зона; нет — создаётся),
## для дороги — выделенную дорогу или рельеф, для кистей — рельеф.
func _focus_for_tool(t: int) -> void:
	if not Engine.is_editor_hint() or _dock == null:
		return
	var target: Node = null
	if t == Tool.ZONE or t == Tool.ZONE_PICK:
		var z: TerraPlantZone = _dock.forest_ui.zone(t == Tool.ZONE)
		if t == Tool.ZONE and z != null:
			target = z
		elif _dock.forest_ui.forest() != null:
			target = _dock.forest_ui.forest()
	elif t == Tool.ROAD and _edited is TerraRoad and is_instance_valid(_edited):
		return
	if target == null:
		target = terrain()
	if target == null or target == _edited:
		return
	_focusing = true
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(target)
	EditorInterface.edit_node(target)
	_focusing = false


## Выделили узел не Terra (камера, свет…) — ввод больше не приходит: инструмент — «Курсор», чтобы панель не врала.
func _check_focus() -> void:
	if tool == Tool.NONE or _focusing:
		return
	# 24.11: «Скелет» сам снимает выделение в редакторе после выбора дерева (дерево леса — не узел сцены для правки);
	# без выделения инструмент сбрасывался в «нет», а с ним и выбранный скелет. «Скелет» от выделения не зависит.
	if tool == Tool.SKELETON:
		return
	for n in EditorInterface.get_selection().get_selected_nodes():
		if _handles(n):
			return
	set_tool(Tool.NONE)


func _update_hover(cam: Camera3D, pos: Vector2) -> void:
	var t := terrain()
	_hover = t.raycast_local(cam.project_ray_origin(pos), cam.project_ray_normal(pos), cam.far)
	if _hover == null:
		t.renderer.set_brush_cursor(Vector2.ZERO, -1.0)
	else:
		_dock.show_inspector(t, _hover)
		var col := Color(0.4, 0.8, 1.0) if _invert else Color(1.0, 0.85, 0.2)
		if brush.is_erode():
			col = Color(0.55, 0.6, 1.0)
		t.renderer.set_brush_cursor(Vector2(_hover.x, _hover.z), brush.radius, col, clampf(brush.hardness, 0.05, 0.95))


func _begin(invert: bool, smooth: bool, w: PackedFloat64Array) -> void:
	if _ending:
		# прошлый мазок эрозии ещё досчитывается — досчитать и закрыть сейчас
		brush.erode_drain()
		_ending = false
		_end_finish()
	# 24.11: склейку движений мыши не трогаем — без неё мышь 1000 Гц даёт ~16 лучей по рельефу за кадр; путь между
	# соседними точками кисть и так ведёт по прямой (stroke_to)
	_invert = invert
	_smooth = smooth
	_base_op = brush.op
	_base_strength = brush.strength
	_base_dir = brush.direction
	_base_surface = brush.surface
	_base_hint = [brush.hint_value, brush.hint_zone]
	if brush.is_hint():
		if invert:
			brush.hint_value = -brush.hint_value  # Ctrl — суше / мягче
			brush.hint_zone = -1                   # Ctrl — снять подсказку зоны
	elif brush.op == TerraBrush.Op.PAINT:
		if invert:
			brush.surface = TerraControl.AUTO     # Ctrl — ластик: вернуть «авто»
	elif brush.op == TerraBrush.Op.SNOW:
		brush.snow_target = 0.0 if invert else 1.0   # Ctrl — растопить
	elif smooth:
		brush.op = TerraBrush.Op.SMOOTH
		brush.strength = 0.5
	elif invert and TerraBrush.has_direction(brush.op):
		brush.direction = -brush.direction     # Ctrl — наоборот (вдавить / выдавить)
	_stroking = true
	brush.begin_stroke(w[0], w[2])
	brush.stroke_to(w[0], w[2], 1.0 / 30.0)
	_dock.show_stats()


## 24.11: идёт мазок любой кистью Terra (рельеф, эрозия, объём, зона) — для «Лёгкий при рисовании».
func is_painting() -> bool:
	return _stroking or _ending or _f_stroking or (voxel_tool != null and voxel_tool._stroking)


func _end() -> void:
	_stroking = false
	if (brush.is_erode() and brush.erode_busy()) or (brush.op == TerraBrush.Op.RIVER_PATH and brush.river_path_busy()):
		_ending = true           # 24.11: очередь отпечатков досчитывается в фоне — конец мазка, когда опустеет
		return
	_end_finish()


func _end_finish() -> void:
	var te := Time.get_ticks_usec()
	var snap := brush.end_stroke()
	var ss: Dictionary = brush.stroke_stats
	if not ss.is_empty():
		# 24.11: сводка мазка в вывод — «медленно рисует»: что именно (главный поток / расчёт / очередь / конец мазка)
		print("Terra: мазок «%s» %.1f с: отпечатков %d; главный поток — отпечатки %.0f мс (макс %.0f), подготовка %.0f мс, применение %.0f мс (макс %.0f); расчёт в фоне %.0f мс (макс %.0f); очередь до %d; конец мазка %.0f мс" % [
			TerraBrush.OP_NAMES[_base_op], (te - int(ss["t0"])) / 1e6, ss["dabs"], ss["dab_ms"], ss["dab_max"], ss["prep_ms"],
			ss["apply_ms"], ss["apply_max"], ss["comp_ms"], ss["comp_max"], ss["q_max"], (Time.get_ticks_usec() - te) / 1000.0])
		brush.stroke_stats = {}
	brush.op = _base_op
	brush.strength = _base_strength
	brush.direction = _base_dir
	brush.surface = _base_surface
	brush.hint_value = _base_hint[0]
	brush.hint_zone = _base_hint[1]
	var t := terrain()
	if t == null or (snap["before"] as Dictionary).is_empty():
		return
	var ur := get_undo_redo()
	ur.create_action("Terra: %s" % TerraBrush.OP_NAMES[_base_op], UndoRedo.MERGE_DISABLE, t)
	ur.add_do_method(self, &"_apply_snapshot", t, snap["after"])
	ur.add_undo_method(self, &"_apply_snapshot", t, snap["before"])
	ur.commit_action(false)          # уже применено мазком
	# F5: река — подмытые берега, ниши, котлы (воксельные куски; своё действие отмены)
	if not brush.river_features.is_empty() and voxel_tool != null:
		voxel_tool.apply_features(t, brush.river_features)
		brush.river_features = []


## Мазок кисти из 2D-вида (мировые x, z): phase 0 — начало, 1 — движение, 2 — конец (одно действие отмены).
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


## Действие отмены из готовых снимков (эрозия и т. п. — уже применено).
func commit_snapshot(title: String, t: TerraTerrain, snap: Dictionary) -> void:
	if (snap.get("before", {}) as Dictionary).is_empty():
		return
	var ur := get_undo_redo()
	ur.create_action(title, UndoRedo.MERGE_DISABLE, t)
	ur.add_do_method(self, &"_apply_snapshot", t, snap["after"])
	ur.add_undo_method(self, &"_apply_snapshot", t, snap["before"])
	ur.commit_action(false)


func _apply_snapshot(t: TerraTerrain, snap: Dictionary) -> void:
	if t != null and is_instance_valid(t) and t.world != null:
		TerraBrush.apply_snapshot(t.world, snap)


## Пока кнопка зажата и мышь стоит — кисть продолжает действовать (поднятие, шум, сглаживание).
func _process(delta: float) -> void:
	if tool == Tool.VOXEL and voxel_tool != null:
		voxel_tool.process(delta)
	if skel_tool != null:
		if tool == Tool.SKELETON:
			skel_tool.process(delta)
			_skel_msg()
		elif skel_tool.plant != null:
			skel_tool.select(null)
	if _dock != null:
		_dock.poll_erosion()
	if _dock != null and Engine.get_process_frames() % 15 == 0:
		if terrain() != null:
			_dock.show_zone_status()
		if _toolbar != null and _toolbar.visible != (terrain() != null):
			_sync_toolbar()
	if _ending:
		brush.erode_pump()
		brush.river_path_pump()
		_dock.show_stats()
		if not brush.erode_busy() and not brush.river_path_busy():
			_ending = false
			_end_finish()
	if _stroking and brush.is_erode():
		brush.erode_pump()
	if _stroking and brush.op == TerraBrush.Op.RIVER_PATH:
		brush.river_path_pump()         # 24.11: русло считается в рабочем потоке
	if _stroking and _hover != null and terrain() != null:
		var op := brush.op
		if op == TerraBrush.Op.RAISE or op == TerraBrush.Op.NOISE or op == TerraBrush.Op.SMOOTH \
				or op == TerraBrush.Op.FLATTEN or op == TerraBrush.Op.TERRACE or brush.is_paint() or brush.is_erode():
			var w := terrain().local_to_world(_hover)
			if brush.is_paint() or brush.is_erode():
				# краска / эрозия: порция за отпечаток — на месте не чаще 10 раз в секунду
				_paint_t += delta
				if _paint_t < 0.1:
					return
				_paint_t = 0.0
			if brush.is_erode():
				# держать на месте — ещё отпечаток, но только когда путь досчитан (иначе он лёг бы поперёк очереди)
				if not brush.erode_busy():
					brush.erode_enqueue(w[0], w[2])
			else:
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


func _find_terrains(n: Node) -> Array:
	var out := []
	if n is TerraTerrain:
		out.append(n)
	for c in n.get_children():
		out.append_array(_find_terrains(c))
	return out
