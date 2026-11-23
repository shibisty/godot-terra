extends RefCounted
## Проверка UX плагина в настоящем редакторе (без окна — логика ввода, инструменты, отмена):
##   TERRA_SELFTEST=1 godot --headless --editor --path .
## Сцена test/ux_scene.tscn (синтетический мир). Печатает SELFTEST PASS / FAIL, в конце — SELFTEST DONE.
var p
var fails := []
var cam: Camera3D
var t: TerraTerrain


func ok(c: bool, msg: String) -> void:
	print(("SELFTEST PASS " if c else "SELFTEST FAIL ") + msg)
	if not c:
		fails.append(msg)


func frames(n: int) -> void:
	for i in n:
		await Engine.get_main_loop().process_frame


func wait_ms(ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < ms:
		await Engine.get_main_loop().process_frame


func mb(pos: Vector2, pressed: bool, ctrl := false) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = pressed
	e.position = pos
	e.ctrl_pressed = ctrl
	return e


func mm(pos: Vector2) -> InputEventMouseMotion:
	var e := InputEventMouseMotion.new()
	e.position = pos
	return e


func key(k: Key) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = k
	e.pressed = true
	return e


func send(e: InputEvent) -> int:
	return p._forward_3d_gui_input(cam, e)


## Экранная точка над локальной точкой рельефа (x, z).
func scr(x: float, z: float) -> Vector2:
	var h = t.raycast_local(Vector3(x, 9000, z), Vector3.DOWN, 30000.0)
	return cam.unproject_position(t.to_global(h if h != null else Vector3(x, 0, z)))


func undo_for(o: Object) -> UndoRedo:
	var ur = p.get_undo_redo()
	return ur.get_history_undo_redo(ur.get_object_history_id(o))


func run(plugin) -> void:
	p = plugin
	print("SELFTEST start")
	await frames(10)
	EditorInterface.open_scene_from_path("res://test/ux_scene.tscn")
	await frames(10)
	EditorInterface.set_main_screen_editor("3D")
	var root := EditorInterface.get_edited_scene_root()
	t = root.get_node("Terrain")
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(t)
	await frames(10)
	var g = null
	for i in 400:
		g = t.raycast_local(Vector3(0, 9000, 0), Vector3.DOWN, 30000.0)
		if g != null:
			break
		await frames(2)
	ok(g != null, "terrain loaded under origin")
	if g == null:
		return _done()
	cam = Camera3D.new()
	cam.far = 30000.0
	root.add_child(cam)
	cam.global_position = t.to_global(g + Vector3(0, 220, 0))
	cam.look_at(t.to_global(g), Vector3(0, 0, -1))
	print("SELFTEST vp ", cam.get_viewport().get_visible_rect().size, " centre ", scr(0, 0))
	# --- панель инструментов
	ok(p._toolbar != null and p._toolbar.visible, "toolbar visible with terrain")
	ok(p._tool_btns.size() == 11, "11 tool buttons")
	# --- инструмент включён при выделенном «чужом» узле — плагин сам выделяет свой (иначе ввод не приходит)
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(root.get_node("Sun"))
	await frames(3)
	(p._tool_btns[1] as Button).emit_signal("pressed")
	await frames(3)
	var s0 := EditorInterface.get_selection().get_selected_nodes()
	ok(s0.size() == 1 and s0[0] == t, "terrain brush selects terrain")
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(root.get_node("Sun"))
	await frames(5)
	ok(p.tool == p.Tool.NONE, "selecting a foreign node → cursor tool")
	# --- кисть зоны: создать лес и зону при включении, выделить зону, мазок, отмена
	(p._tool_btns[4] as Button).emit_signal("pressed")
	await frames(3)
	var s1 := EditorInterface.get_selection().get_selected_nodes()
	ok(s1.size() == 1 and s1[0] is TerraPlantZone and s1[0].owner == root, "zone brush creates + selects zone node (in scene tree)")
	ok(p.tool == p.Tool.ZONE, "zone tool stays on")
	ok(p.tool == p.Tool.ZONE, "toolbar: zone brush")
	ok(p._dock.current_tab_title() == "Растения", "plants tab opened")
	ok(p._dock.forest_ui._paint.button_pressed, "tab button in sync")
	p._dock.forest_ui.set_radius(18.0)
	var c0 := scr(0, 0)
	send(mm(c0))
	send(mb(c0, true))
	for k in 6:
		send(mm(c0 + Vector2(k * 12, 0)))
	send(mb(c0 + Vector2(72, 0), false))
	var f: TerraForest = p._dock.forest_ui.forest()
	ok(f != null and f.zone_nodes().size() == 1, "forest + zone created")
	if f == null:
		return _done()
	var z: TerraPlantZone = f.zone_nodes()[0]
	var a1 := z.area_m2()
	ok(a1 > 600.0, "stroke painted (%.0f m²)" % a1)
	ok(f.show_zones, "zones shown while brush active")
	undo_for(z).undo()
	ok(z.area_m2() < 1.0, "undo stroke")
	undo_for(z).redo()
	ok(absf(z.area_m2() - a1) < 1.0, "redo stroke")
	# стереть Ctrl
	send(mb(c0, true, true))
	send(mb(c0, false, true))
	ok(z.area_m2() < a1 - 100.0, "ctrl erases")
	undo_for(z).undo()
	# деревья
	var t0 := Time.get_ticks_msec()
	while not f.is_idle() and Time.get_ticks_msec() - t0 < 180000:
		await frames(5)
	var n0 := f.plants().size()
	ok(n0 > 3, "trees built (%d)" % n0)
	# --- выбор зоны кликом
	p.set_tool(p.Tool.ZONE_PICK)
	send(mm(c0))
	ok(z.highlight, "hover highlights zone")
	send(mb(c0, true))
	send(mb(c0, false))
	await frames(2)
	var sel := EditorInterface.get_selection().get_selected_nodes()
	ok(sel.size() == 1 and sel[0] == z, "click selects zone node")
	ok(p.tool == p.Tool.NONE, "after pick — cursor tool (gizmo)")
	ok(send(mb(c0, true)) == EditorPlugin.AFTER_GUI_INPUT_PASS, "cursor passes clicks to gizmo")
	send(mb(c0, false))
	# --- «Курсор»: клик по зоне выделяет её (как актёра в UE)
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(t)
	await frames(3)
	p.set_tool(p.Tool.NONE)
	send(mb(c0, true))
	send(mb(c0, false))
	await frames(3)
	var s2 := EditorInterface.get_selection().get_selected_nodes()
	ok(s2.size() == 1 and s2[0] == z, "cursor click on zone selects it")
	# --- сдвиг гизмо (как W): деревья едут сразу, потом раскладка
	var pl: TerraPlant = f.plants()[0]
	var gp := pl.global_position
	var ur = p.get_undo_redo()
	ur.create_action("move zone")
	ur.add_do_property(z, "position", Vector3(30, 0, 0))
	ur.add_undo_property(z, "position", z.position)
	ur.commit_action()
	ok(pl.global_position.distance_to(gp + Vector3(30, 0, 0)) < 0.01, "trees follow zone")
	t0 = Time.get_ticks_msec()
	await frames(3)
	while not f.is_idle() and Time.get_ticks_msec() - t0 < 120000:
		await frames(5)
	ok(absi(f.plants().size() - n0) <= maxi(2, n0 / 5), "re-laid after move (%d → %d)" % [n0, f.plants().size()])
	ok(f.zone_at(30, 0) == 0 and f.zone_at(-15, 0) == -1, "zone moved")
	undo_for(z).undo()
	ok(z.position.is_zero_approx(), "undo move")
	# поворот / растяжение
	var lp := Vector3.ZERO
	for q in f.zone_points(z):
		lp = z._ixf * Vector3((q["f"] as Vector2).x, 0, (q["f"] as Vector2).y)
		break
	z.rotation.y = 0.6
	z.scale = Vector3(1.6, 1, 1)
	await frames(2)
	var fp := Transform3D(Basis(Vector3.UP, 0.6) * Basis.from_scale(Vector3(1.6, 1, 1)), Vector3.ZERO) * lp
	ok(f.zone_at(fp.x, fp.z) == 0, "rotated + stretched zone covers transformed point")
	z.rotation.y = 0.0
	z.scale = Vector3.ONE
	# --- новая зона (панель), копия
	p._dock.forest_ui._add_zone()
	ok(f.zone_nodes().size() == 2, "+ zone")
	p._dock.forest_ui._zone.select(0)
	p._dock.forest_ui._fill_zone()
	p._dock.forest_ui._dup_zone()
	ok(f.zone_nodes().size() == 3, "duplicate zone")
	var dup: TerraPlantZone = f.zone_nodes()[2]
	ok(absf(dup.area_m2() - z.area_m2()) < 1.0 and not dup.position.is_zero_approx(), "copy has raster, offset")
	undo_for(dup).undo()
	await frames(2)
	ok(f.zone_nodes().size() == 2, "undo duplicate")
	# --- эрозия кистью: сразу меняет рельеф
	(p._tool_btns[2] as Button).emit_signal("pressed")
	ok(p.tool == p.Tool.ERODE and p.brush.op == TerraBrush.Op.ERODE, "erosion brush tool")
	ok(p._dock._e_brush_ch.button_pressed, "erosion tab button in sync")
	p.brush.radius = 25.0
	var w = t.local_to_world(t.raycast_local(Vector3(60, 9000, 60), Vector3.DOWN, 30000.0))
	var before := []
	for k in 25:
		before.append(t.world.height_at(w[0] + (k % 5 - 2) * 6.0, w[2] + (k / 5 - 2) * 6.0))
	var c1 := scr(60, 60)
	send(mm(c1))
	t0 = Time.get_ticks_msec()
	send(mb(c1, true))
	var dab_ms := Time.get_ticks_msec() - t0
	await frames(3)
	send(mb(c1, false))
	t0 = Time.get_ticks_msec()
	send(mb(c1, true))
	var dab2 := Time.get_ticks_msec() - t0
	send(mb(c1, false))
	ok(dab2 < 300, "second erosion dab fast (%d ms; first with tile load %d ms)" % [dab2, dab_ms])
	var changed := 0.0
	for k in 25:
		changed = maxf(changed, absf(t.world.height_at(w[0] + (k % 5 - 2) * 6.0, w[2] + (k / 5 - 2) * 6.0) - before[k]))
	ok(changed > 0.01, "erosion dab changes terrain immediately (%.3f m, %d ms)" % [changed, dab_ms])
	# F5: хребты и река — свои инструменты, кисть эрозии
	(p._tool_btns[p.Tool.RIVER] as Button).emit_signal("pressed")
	ok(p.tool == p.Tool.RIVER and p.brush.op == TerraBrush.Op.RIVER and p.brush.is_erode(), "river tool → river brush")
	(p._tool_btns[p.Tool.RIDGE] as Button).emit_signal("pressed")
	ok(p.brush.op == TerraBrush.Op.ERODE_RIDGE, "ridge tool → ridge brush")
	# F4: «Скелет» — точки изгиба растения, сдвиг точки — правка с отменой
	var splant := TerraPlant.new()
	splant.species = "apple"
	splant.age = 0.5
	EditorInterface.get_edited_scene_root().add_child(splant)
	splant.position = t.to_global(Vector3(w[0] + 30.0, 0.0, w[2]))
	await frames(3)
	(p._tool_btns[p.Tool.SKELETON] as Button).emit_signal("pressed")
	ok(p.tool == p.Tool.SKELETON, "skeleton tool")
	var stl = p.skel_tool
	stl.select(splant)
	for i in 30:
		await frames(1)
		if not stl._pts.is_empty():
			break
	ok(stl._pts.size() > 5, "skeleton points shown (%d)" % stl._pts.size())
	var spi := -1
	for i in stl._pts.size():
		if not stl._pts[i]["base"] and int(stl._pts[i]["level"]) == 1:
			spi = i
			break
	if spi >= 0:
		var g0: Vector3 = stl._pts[spi]["global"]
		var skey := int(stl._pts[spi]["key"])
		var stt := float(stl._pts[spi]["t"])
		stl._commit_move([spi], Vector3(0, 0.5, 0))
		ok(splant.bend_edits.size() == 1, "point move → one edit")
		stl._dirty = true
		for i in 30:
			await frames(1)
			if not stl._dirty and not stl._pts.is_empty():
				break
		var moved := false
		for q in stl._pts:
			if int(q["key"]) == skey and absf(float(q["t"]) - stt) < 1e-3:
				moved = (q["global"] as Vector3).distance_to(g0 + Vector3(0, 0.5, 0)) < 0.02
		ok(moved, "point is where it was dragged")
		undo_for(splant).undo()
		ok(splant.bend_edits.is_empty(), "undo the bend edit")
	stl.select(null)
	splant.queue_free()
	(p._tool_btns[1] as Button).emit_signal("pressed")
	ok(p.tool == p.Tool.TERRAIN and not p.brush.is_erode(), "back to terrain brush restores op")
	# --- дорога кликами
	EditorInterface.get_selection().clear()
	p._edited = t
	(p._tool_btns[6] as Button).emit_signal("pressed")
	ok(p._dock.current_tab_title() == "Дороги", "roads tab")
	for q in [Vector2(-60, -40), Vector2(-20, -50), Vector2(20, -45)]:
		var sp := scr(q.x, q.y)
		send(mm(sp))
		send(mb(sp, true))
		send(mb(sp, false))
		await frames(1)
	var roads := t.find_children("*", "TerraRoad", false, false)
	ok(roads.size() == 1, "road created by clicks")
	if roads.size() == 1:
		var r: TerraRoad = roads[0]
		ok(r.curve.point_count == 3, "3 points (%d)" % r.curve.point_count)
		send(key(KEY_BACKSPACE))
		ok(r.curve.point_count == 2, "backspace removes last")
		undo_for(r).undo()
		ok(r.curve.point_count == 3, "undo restores point")
	send(key(KEY_ENTER))
	ok(p.tool == p.Tool.NONE, "enter finishes road")
	# --- объём: копать кистью (кусок создаётся, мазок отменяется одним действием)
	(p._tool_btns[7] as Button).emit_signal("pressed")
	ok(p.tool == p.Tool.VOXEL, "voxel tool")
	p.voxel_tool.radius = 2.0
	var vc := scr(40, 30)
	send(mm(vc))
	ok(not p.voxel_tool.hover.is_empty(), "voxel hover on terrain")
	send(mb(vc, true))
	for i in 6:
		await wait_ms(130)
		p._process(0.13)
	send(mb(vc, false))
	var vch := t.find_children("*", "TerraVoxelChunk", true, false)
	for c in vch:
		(c as TerraVoxelChunk).flush()      # 23.11: мазок собирается в рабочем потоке
	ok(vch.size() >= 1, "voxel chunk created under the brush (%d)" % vch.size())
	if vch.size() >= 1:
		var ch: TerraVoxelChunk = vch[0]
		var n_ops := ch.ops.size()
		ok(n_ops >= 3, "holding digs deeper (%d dabs)" % n_ops)
		ok(ch.hole_fraction() > 0.0, "hole in the terrain")
		# повторное попадание — по стене ямы (глубже рельефа)
		var hv: Dictionary = p.voxel_tool.pick(cam, vc)
		var th := ch.terrain_height(40, 30)
		ok(not hv.is_empty() and (hv["point"] as Vector3).y < th - 0.5, "pick hits the pit, not the old surface (%s vs %.2f)" % [str(hv.get("point")), th])
		undo_for(t).undo()
		await frames(2)
		ok(ch.ops.size() == 0, "undo removes the stroke (%d)" % ch.ops.size())
		undo_for(t).redo()
		await frames(2)
		ok(ch.ops.size() == n_ops, "redo")
	send(key(KEY_ESCAPE))
	# --- O0: профиль и замер 10 с (фазы возвращают настройки)
	var pf = p._dock.perf_ui
	ok(pf != null, "perf bar in the dock")
	var cast0: bool = t.renderer.cast_shadows
	if FileAccess.file_exists("user://terra_perf_report.txt"):
		DirAccess.remove_absolute(ProjectSettings.globalize_path("user://terra_perf_report.txt"))
	pf.start()
	await wait_ms(1000)
	print("SELFTEST perf phase ", pf._phase, " proc ", pf.is_processing(), " label ", pf._label.text, " samples ", pf._samples.size())
	await wait_ms(10500)
	ok(FileAccess.file_exists("user://terra_perf_report.txt"), "perf report written")
	ok(t.renderer.cast_shadows == cast0 and pf._phase < 0, "settings restored after the measurement")
	var rep := FileAccess.get_file_as_string("user://terra_perf_report.txt")
	ok(rep.count("\n") >= 7, "4 phases in the report")
	_done()


func _done() -> void:
	print("SELFTEST DONE fails=%d %s" % [fails.size(), str(fails)])
	EditorInterface.get_edited_scene_root().get_tree().quit(1 if fails.size() > 0 else 0)
