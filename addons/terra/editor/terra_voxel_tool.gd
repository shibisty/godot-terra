@tool
extends RefCounted
## T2: кисть объёма во вьюпорте 3D (инструмент «Объём» на панели Terra). ЛКМ — копать (держать — глубже), Ctrl+ЛКМ —
## насыпать, Shift+ЛКМ — сгладить; Ctrl+колесо — радиус, Shift+колесо — неровность стенок. Под кистью нет куска —
## создаётся (сетка кусков CHUNK м, соседние перекрываются на ячейку — без щелей). Мазок — одно действие отмены
## (правки всех задетых кусков); новый кусок — своё действие («Terra: воксельный кусок»).

const CHUNK := 24.0
const CELL := 0.25
## 23.11: кусок растёт вниз с запасом: расширение — полная пересборка со всеми правками (замер: «держать на месте» копает
## глубже и расширял кусок на каждом отпечатке — кадр 0,5–0,7 с)
const EXTEND_STEP := 6.0

var plugin: EditorPlugin
var radius := 1.5
var rough := 0.25
var hover: Dictionary = {}          ## {point, normal, dir} под курсором (локальные м сцены рельефа)
var _cursor: MeshInstance3D = null
var _stroking := false
var _mode := 0                       ## 0 — копать, 1 — насыпать, 2 — сгладить
var _before := {}                    ## кусок → правки до мазка
var _last := Vector3.INF
var _t_repeat := 0.0
var _cam: Camera3D = null
var _mouse := Vector2.ZERO
var _seed := 1
var last_pick_us := 0                ## 23.11: замер (test/brush_profile.gd)
var last_dab_us := 0
var stat_extend := 0                 ## 23.11: замер — расширений вниз, новых кусков, их время (синхронные пересборки)
var stat_new := 0
var stat_sync_us := 0


func terrain() -> TerraTerrain:
	return plugin.terrain()


## 23.11: из реестра кусков (TerraVoxelChunk.all), а не обходом дерева рельефа.
func chunks(t: TerraTerrain) -> Array:
	var out := []
	if TerraVoxelChunk.all.is_empty():
		# реестр пуст после перезагрузки скрипта (статические поля сброшены) — один раз обходом дерева
		var found := []
		_collect(t, found)
		TerraVoxelChunk.all.append_array(found)
	for ch in TerraVoxelChunk.all:
		if is_instance_valid(ch) and ch.is_inside_tree() and t.is_ancestor_of(ch):
			out.append(ch)
	return out


func _collect(n: Node, out: Array) -> void:
	for c in n.get_children():
		if c is TerraVoxelChunk:
			out.append(c)
		_collect(c, out)


## Ближайшее попадание луча: рельеф или сетка кусков (внутри ямы — стены пещеры).
func pick(cam: Camera3D, pos: Vector2) -> Dictionary:
	var t := terrain()
	if t == null:
		return {}
	var o := cam.project_ray_origin(pos)
	var d := cam.project_ray_normal(pos)
	var tp0 := Time.get_ticks_usec()
	var lo: Vector3 = t.to_local(o)
	var ld: Vector3 = (t.global_transform.basis.inverse() * d).normalized()
	var best := {}
	var bt := INF
	for ch in chunks(t):
		var h: Dictionary = ch.raycast_local(lo, ld)
		if not h.is_empty() and float(h["t"]) < bt:
			bt = float(h["t"])
			best = {"point": h["point"], "normal": h["normal"], "dir": ld}
	var g = t.raycast_local(lo, ld, cam.far)
	if g != null:
		var tg := lo.distance_to(g)
		# рельеф ближе — но там, где у куска дыра, рельеф не виден: попадание по куску важнее
		var inside_hole := false
		for ch in chunks(t):
			if ch.contains_local(g) and ch.hole_fraction() > 0.0 and best.size() > 0:
				inside_hole = true
		if tg < bt and not inside_hole:
			best = {"point": g, "normal": Vector3.UP, "dir": ld}
	last_pick_us = Time.get_ticks_usec() - tp0
	return best


func input(cam: Camera3D, event: InputEvent) -> int:
	var t := terrain()
	if t == null:
		return EditorPlugin.AFTER_GUI_INPUT_PASS
	if event is InputEventKey and event.pressed and (event as InputEventKey).keycode == KEY_ESCAPE:
		plugin.set_tool(0)
		return EditorPlugin.AFTER_GUI_INPUT_STOP
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and (mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			var k := 1.15 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.15
			if mb.ctrl_pressed:
				radius = clampf(radius * k, 0.3, 8.0)
			elif mb.shift_pressed:
				rough = clampf(rough * k, 0.02, 1.5)
			else:
				return EditorPlugin.AFTER_GUI_INPUT_PASS
			plugin.sync_toolbar_public()
			_update_cursor(t)
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return EditorPlugin.AFTER_GUI_INPUT_PASS
		_cam = cam
		_mouse = mb.position
		hover = pick(cam, mb.position)
		if mb.pressed:
			if hover.is_empty():
				return EditorPlugin.AFTER_GUI_INPUT_PASS
			_mode = 2 if mb.shift_pressed else (1 if mb.ctrl_pressed else 0)
			_stroking = true
			_before = {}
			_last = Vector3.INF
			_t_repeat = 0.0
			_dab(t)
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		elif _stroking:
			_end(t)
			return EditorPlugin.AFTER_GUI_INPUT_STOP
	elif event is InputEventMouseMotion:
		_cam = cam
		_mouse = (event as InputEventMouseMotion).position
		hover = pick(cam, _mouse)
		_update_cursor(t)
		if _stroking and not hover.is_empty() and (hover["point"] as Vector3).distance_to(_last) > radius * 0.35:
			_dab(t)
		return EditorPlugin.AFTER_GUI_INPUT_STOP if _stroking else EditorPlugin.AFTER_GUI_INPUT_PASS
	return EditorPlugin.AFTER_GUI_INPUT_PASS


## Держать на месте — копать глубже (насыпать выше): повтор, точка — новое попадание по выкопанному.
func process(delta: float) -> void:
	if not _stroking or _cam == null:
		return
	_t_repeat += delta
	if _t_repeat < 0.12:
		return
	_t_repeat = 0.0
	var t := terrain()
	if t == null:
		return
	hover = pick(_cam, _mouse)
	_update_cursor(t)
	if not hover.is_empty():
		_dab(t)


func _center() -> Vector3:
	var p: Vector3 = hover["point"]
	var d: Vector3 = hover["dir"]
	var n: Vector3 = hover["normal"]
	# за отпечаток — на четверть радиуса глубже (выше): сфера почти вся «в воздухе», врезается краем
	match _mode:
		0:
			return p - d * radius * 0.75
		1:
			return p - n * radius * 0.75
	return p


func _dab(t: TerraTerrain) -> void:
	if hover.is_empty():
		return
	var td0 := Time.get_ticks_usec()
	var c := _center()
	_last = hover["point"]
	var r := radius
	var list := chunks(t)
	if _mode != 2:
		# куски во всех клетках сетки, которые задевает сфера (у края — и соседний)
		var m := r + 1.0
		for iz in range(floori((c.z - m) / CHUNK), floori((c.z + m) / CHUNK) + 1):
			for ix in range(floori((c.x - m) / CHUNK), floori((c.x + m) / CHUNK) + 1):
				var nc := _new_chunk(t, ix, iz, c, r)
				if nc != null:
					list.append(nc)
	_seed += 1
	for ch in list:
		if not ch.touches_sphere(c, r + 0.6 + 2.0 * rough):
			continue
		if not _before.has(ch):
			_before[ch] = ch.ops.duplicate(true)
		var o := {"op": TerraVoxelChunk.OPS[_mode], "shape": "sphere", "a": c - ch.position, "r": r,
			"smooth": 0.5 if _mode == 2 else clampf(r * 0.3, 0.15, 0.8), "rough": 0.0 if _mode == 2 else rough * minf(1.0, r),
			"rough_scale": maxf(0.4, r * 0.7), "seed": _seed}
		ch.apply_ops([o], false, true)      # 23.11: сборка в рабочем потоке
	last_dab_us = Time.get_ticks_usec() - td0


## Новый кусок в сетке CHUNK под точку c (по высоте — рельеф ± запас, и до глубины кисти).
func _new_chunk(t: TerraTerrain, ix: int, iz: int, c: Vector3, r: float) -> TerraVoxelChunk:
	for ch in chunks(t):
		if absf(ch.position.x - ix * CHUNK) < 0.01 and absf(ch.position.z - iz * CHUNK) < 0.01:
			# есть: глубже коробки — расширить вниз (пересборка — один раз)
			if c.y - r - 3.0 < ch.position.y:
				var te := Time.get_ticks_usec()
				ch.extend_down(c.y - r - 3.0 - EXTEND_STEP, true)
				stat_extend += 1
				stat_sync_us += Time.get_ticks_usec() - te
			return null
	var tn := Time.get_ticks_usec()
	stat_new += 1
	var ch := TerraVoxelChunk.new()
	ch.async_edit = true                   # 23.11: до входа в дерево — первая сборка уже в рабочем потоке
	ch.name = "Voxel_%d_%d" % [ix, iz]
	ch.cell = CELL
	ch.size = Vector3(CHUNK + CELL, 12.0, CHUNK + CELL)    # перекрытие на ячейку с соседом — без щелей
	ch.position = Vector3(ix * CHUNK, 0.0, iz * CHUNK)
	var root := EditorInterface.get_edited_scene_root()
	var ur := plugin.get_undo_redo()
	ur.create_action("Terra: воксельный кусок")
	ur.add_do_method(t, &"add_child", ch, true)
	ur.add_do_method(ch, &"set_owner", root)
	ur.add_do_reference(ch)
	ur.add_undo_method(t, &"remove_child", ch)
	ur.commit_action()
	ch._terrain = t
	ch.fit_to_terrain(8.0, 4.0)
	if c.y - r - 3.0 < ch.position.y:
		ch.extend_down(c.y - r - 3.0 - EXTEND_STEP, true)
	else:
		ch._queue()
	stat_sync_us += Time.get_ticks_usec() - tn
	return ch


func _end(t: TerraTerrain) -> void:
	_stroking = false
	if _before.is_empty():
		return
	var ur := plugin.get_undo_redo()
	ur.create_action("Terra: объём — %s" % ["копать", "насыпать", "сгладить"][_mode], UndoRedo.MERGE_DISABLE, t)
	for ch in _before:
		if not is_instance_valid(ch):
			continue
		ch.finish_stroke()
		ur.add_do_method(ch, &"set_ops_now", ch.ops.duplicate(true))
		ur.add_undo_method(ch, &"set_ops_now", _before[ch])
	ur.commit_action(false)
	_before = {}


## F5: подмывы по руслам после мазка «Река» (признаки — мировые x, z, высота → локальные м сцены рельефа).
## Одно действие отмены: новые куски и правки задетых.
func apply_features(t: TerraTerrain, feats: Array) -> void:
	var o := Vector3.ZERO
	if t.origin:
		o = Vector3(t.origin.origin_x, t.origin.origin_y, t.origin.origin_z)
	var loc := []
	for f in feats:
		var q: Dictionary = f.duplicate()
		q["a"] = (f["a"] as Vector3) - o
		if f["b"] != Vector3.INF:
			q["b"] = (f["b"] as Vector3) - o
		loc.append(q)
	var root := EditorInterface.get_edited_scene_root()
	var r := TerraVoxelChunk.place_features(t, loc, CHUNK, CELL, 16, root, true)
	if (r["new"] as Array).is_empty() and (r["before"] as Dictionary).is_empty():
		return
	var ur := plugin.get_undo_redo()
	ur.create_action("Terra: река — подмывы (%d)" % r["placed"], UndoRedo.MERGE_DISABLE, t)
	for ch in r["new"]:
		ur.add_do_method(t, &"add_child", ch, true)
		ur.add_do_method(ch, &"set_owner", root)
		ur.add_do_reference(ch)
		ur.add_undo_method(t, &"remove_child", ch)
	for ch in r["before"]:
		ur.add_do_method(ch, &"set_ops_now", ch.ops.duplicate(true))
		ur.add_undo_method(ch, &"set_ops_now", r["before"][ch])
	ur.commit_action(false)


## П. 8: пещера (ходы terracore cave_network / lava_tube в мировых м) → воксельные куски-кубы; одно действие отмены.
func apply_caves(t: TerraTerrain, caves: Dictionary, chunk := 32.0, p_cell := 0.5, decor := TerraCaves.DECOR,
		stream_dist := 200.0) -> Dictionary:
	var o := Vector3.ZERO
	if t.origin:
		o = Vector3(t.origin.origin_x, t.origin.origin_y, t.origin.origin_z)
	var root := EditorInterface.get_edited_scene_root()
	var feats := TerraCaves.features(caves, o, decor)
	var r := TerraCaves.place(t, feats, chunk, p_cell, 600, root, TerraCaves.terrain_height_fn(t),
		stream_dist)
	if (r["new"] as Array).is_empty() and (r["before"] as Dictionary).is_empty():
		return r
	var ur := plugin.get_undo_redo()
	ur.create_action("Terra: пещера (%d ходов, кусков %d)" % [r["placed"], (r["new"] as Array).size()], UndoRedo.MERGE_DISABLE, t)
	for ch in r["new"]:
		ur.add_do_method(t, &"add_child", ch, true)
		ur.add_do_method(ch, &"set_owner", root)
		ur.add_do_reference(ch)
		ur.add_undo_method(t, &"remove_child", ch)
	for ch in r["before"]:
		ur.add_do_method(ch, &"set_ops_now", ch.ops.duplicate(true))
		ur.add_undo_method(ch, &"set_ops_now", r["before"][ch])
	# вода ручья — одной лентой
	var wm := TerraCaves.water_mesh(feats)
	if wm != null:
		var wi := MeshInstance3D.new()
		wi.name = "CaveWater"
		wi.mesh = wm
		wi.material_override = TerraCaves.water_material()
		wi.visibility_range_end = 300.0
		t.add_child(wi, true)
		wi.owner = root
		ur.add_do_method(t, &"add_child", wi, true)
		ur.add_do_method(wi, &"set_owner", root)
		ur.add_do_reference(wi)
		ur.add_undo_method(t, &"remove_child", wi)
	ur.commit_action(false)
	return r


func _update_cursor(t: TerraTerrain) -> void:
	if _cursor == null or not is_instance_valid(_cursor):
		_cursor = MeshInstance3D.new()
		_cursor.name = "VoxelCursor"
		var sm := SphereMesh.new()
		sm.radius = 1.0
		sm.height = 2.0
		sm.radial_segments = 24
		sm.rings = 12
		_cursor.mesh = sm
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.no_depth_test = true
		_cursor.material_override = m
		_cursor.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		t.add_child(_cursor, false, Node.INTERNAL_MODE_BACK)
	if hover.is_empty():
		_cursor.visible = false
		return
	var mode := 2 if Input.is_key_pressed(KEY_SHIFT) else (1 if Input.is_key_pressed(KEY_CTRL) else 0)
	if _stroking:
		mode = _mode
	var col: Color = [Color(1.0, 0.55, 0.2, 0.22), Color(0.4, 0.9, 0.5, 0.22), Color(0.5, 0.7, 1.0, 0.22)][mode]
	(_cursor.material_override as StandardMaterial3D).albedo_color = col
	_cursor.visible = true
	_cursor.position = hover["point"]
	_cursor.scale = Vector3.ONE * radius


func hide_cursor() -> void:
	if _cursor != null and is_instance_valid(_cursor):
		_cursor.visible = false
