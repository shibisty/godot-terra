extends RefCounted
## Проверка плагина Terra в редакторе (T2), без человека: редактор открывает demo/terra_scene.tscn, плагин при
## переменной TERRA_SELFTEST=1 запускает run(). Камера вьюпорта 3D над рельефом, мазок «Поднять» через
## _forward_3d_gui_input (нажатие, движение, отпускание), отмена и повтор (Ctrl+Z / Ctrl+Y — EditorUndoRedoManager),
## сохранение (как Ctrl+S). Итог — строки TERRA_EDITOR_* и выход из редактора.

var _fails := 0


func _check(ok: bool, what: String) -> void:
	print("TERRA_EDITOR_CHECK %s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		_fails += 1


func run(plugin: EditorPlugin) -> void:
	var tree := plugin.get_tree()
	# свой сценарий проверки в редакторе (TERRA_SELFTEST_CASE=res://…gd с методом run(plugin, selftest)) — вместо общего
	var case := OS.get_environment("TERRA_SELFTEST_CASE")
	if case != "" and ResourceLoader.exists(case):
		var cs = load(case).new()
		await cs.run(plugin, self)
		_finish(tree)
		return
	for i in 60:
		await tree.process_frame
	# на загруженном ПК редактор без окна открывает сцену позже 60 кадров (прогон 31.12)
	var w0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - w0 < 60000 and (plugin.terrain() == null or plugin.terrain().world == null):
		await tree.process_frame
	var t: TerraTerrain = plugin.terrain()
	_check(t != null and t.world != null, "terrain in the edited scene")
	if t == null or t.world == null:
		_finish(tree)
		return
	# свой мир проверки — мир сцены (user://terra_worlds/scene) не трогаем; сцена не сохраняется
	t.world_path = "user://terra_worlds/editor_selftest"
	for i in 5:
		await tree.process_frame
	EditorInterface.edit_node(t)
	if OS.get_environment("TERRA_SELFTEST_SHOT") != "":
		for i in 120:
			await tree.process_frame
		await _shots(plugin, tree)
		_finish(tree)
		return
	var vp := EditorInterface.get_editor_viewport_3d(0)
	# своя камера во вьюпорте 3D (не текущая): камерой редактора управляет редактор (с окном — каждый кадр),
	# лучи кисти и пера считаются от этой
	var cam := Camera3D.new()
	cam.far = 4000.0
	vp.add_child(cam)
	cam.global_transform = Transform3D(Basis.from_euler(Vector3(-PI / 2.0 + 0.001, 0.0, 0.0)), Vector3(0.0, 300.0, 0.0))
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 120000:
		await tree.process_frame
		if t.world.cached(0, 0, 0) != null:
			break
	_check(t.world.cached(0, 0, 0) != null, "level 0 tile under the camera loaded")
	var c := vp.size * 0.5
	var hit = t.raycast_local(cam.project_ray_origin(c), cam.project_ray_normal(c), cam.far)
	_check(hit != null, "ray from the viewport centre hits the ground")
	if hit == null:
		_finish(tree)
		return
	var w := t.local_to_world(hit)
	var ts := t.world.tile_size(0)
	var tk := Vector2i(floori(w[0] / ts), floori(w[2] / ts))
	t0 = Time.get_ticks_msec()
	while t.world.cached(0, tk.x, tk.y) == null and Time.get_ticks_msec() - t0 < 30000:
		await tree.process_frame
	var tile0: TerraTile = t.world.cached(0, tk.x, tk.y)
	_check(tile0 != null, "level 0 tile under the brush loaded")
	if tile0 == null:
		_finish(tree)
		return
	var h0 := t.world.height_at(w[0], w[2], 0)
	var arr0 := tile0.heights.duplicate()
	var b: TerraBrush = plugin.brush
	b.op = TerraBrush.Op.RAISE
	b.radius = 30.0
	b.strength = 20.0
	plugin.brush_enabled = true
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = c
	plugin._forward_3d_gui_input(cam, ev)
	for i in 20:                    # держать на месте — кисть продолжает поднимать (_process)
		await tree.process_frame
	var mm := InputEventMouseMotion.new()
	mm.position = c + Vector2(20, 0)
	plugin._forward_3d_gui_input(cam, mm)
	ev = ev.duplicate()
	ev.pressed = false
	ev.position = mm.position
	plugin._forward_3d_gui_input(cam, ev)
	var h1 := t.world.height_at(w[0], w[2], 0)
	print("TERRA_EDITOR raise: %.3f -> %.3f m" % [h0, h1])
	_check(h1 > h0 + 0.5, "stroke raised the ground")
	_check(t.is_dirty(), "world is dirty after the stroke")
	_check(plugin._get_unsaved_status("") != "", "editor knows about unsaved terrain")
	var ur: EditorUndoRedoManager = plugin.get_undo_redo()
	var hist := ur.get_history_undo_redo(ur.get_object_history_id(t))
	hist.undo()
	var hu := t.world.height_at(w[0], w[2], 0)
	var tile1: TerraTile = t.world.cached(0, tk.x, tk.y)
	var nd := 0
	var md := 0.0
	for i in arr0.size():
		if arr0[i] != tile1.heights[i]:
			nd += 1
			md = maxf(md, absf(arr0[i] - tile1.heights[i]))
	print("TERRA_EDITOR undo diff: same tile object %s, %d samples differ, max %.6f m" % [tile0 == tile1, nd, md])
	_check(hu == h0, "undo restores the height exactly (%.7f, before %.7f)" % [hu, h0])
	hist.redo()
	var hr := t.world.height_at(w[0], w[2], 0)
	_check(hr == h1, "redo repeats the stroke exactly (%.4f)" % hr)
	plugin._save_external_data()
	_check(not t.is_dirty(), "saved with the scene (Ctrl+S)")
	_check(TerraWorld.open(t.world_path).store.has_tile(0, tk.x, tk.y),
		"edited tile is on disk")
	await _erode_brush(plugin, tree, t, cam, c, w)
	await _gpu_brush(plugin, tree, t, cam, c, w)
	await _paint_layer(plugin, tree, t, cam, c, w)
	await _volume_brush(plugin, tree, t, cam, c, w)
	_world_tab(plugin)
	# вернуть мир проверки к исходному (отменить мазок «Поднять» и сохранить) — следующий запуск начинает с того же
	ur.get_history_undo_redo(ur.get_object_history_id(t)).undo()
	plugin._save_external_data()
	_check(absf(t.world.height_at(w[0], w[2], 0) - h0) < 1e-6, "self-test world restored")
	await _areas(plugin, tree, t, cam, c)
	plugin._save_external_data()
	await _map(plugin, tree)
	_finish(tree)


## Кисть «Эрозия кистью: каналы»: мазок, очередь отпечатков в фоне, конец мазка — одно действие отмены.
## Тайлы — четыре вокруг точки (вода режет вниз по склону, тайл под самой точкой может не измениться).
func _erode_brush(plugin: EditorPlugin, tree: SceneTree, t: TerraTerrain, cam: Camera3D, c: Vector2,
		w: PackedFloat64Array) -> void:
	var b: TerraBrush = plugin.brush
	b.op = TerraBrush.Op.ERODE
	b.radius = 24.0
	b.strength = 2.0
	var ts := t.world.tile_size(0)
	var keys := []
	var before := {}
	for dz in [-1, 0]:
		for dx in [-1, 0]:
			var k := Vector2i(floori((w[0] + dx * 30.0 + 15.0) / ts), floori((w[2] + dz * 30.0 + 15.0) / ts))
			if keys.has(k) or t.world.cached(0, k.x, k.y) == null:
				continue
			keys.append(k)
			before[k] = t.world.cached(0, k.x, k.y).heights.duplicate()
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = c
	plugin._forward_3d_gui_input(cam, ev)
	for i in 30:
		await tree.process_frame
	ev = ev.duplicate()
	ev.pressed = false
	plugin._forward_3d_gui_input(cam, ev)
	var t0 := Time.get_ticks_msec()
	while plugin.is_painting() and Time.get_ticks_msec() - t0 < 30000:
		await tree.process_frame
	_check(not plugin.is_painting(), "erosion brush stroke finished")
	var nd := 0
	for k in keys:
		var after: PackedFloat32Array = t.world.cached(0, k.x, k.y).heights
		for i in after.size():
			if after[i] != before[k][i]:
				nd += 1
	print("TERRA_EDITOR erosion brush: %d samples changed in %d tiles; %s" % [nd, keys.size(), plugin._dock._stats.text])
	_check(nd > 0, "erosion brush carved the ground")
	var ur: EditorUndoRedoManager = plugin.get_undo_redo()
	ur.get_history_undo_redo(ur.get_object_history_id(t)).undo()
	var same := true
	for k in keys:
		same = same and t.world.cached(0, k.x, k.y).heights == before[k]
	_check(same, "erosion brush undo restores the tiles exactly")
	b.op = TerraBrush.Op.RAISE


## T5 (M1): слой материала — добавить в список мира, выбрать в доке кисть «Покрасить», мазок мышью, отмена.
func _paint_layer(plugin: EditorPlugin, tree: SceneTree, t: TerraTerrain, cam: Camera3D, c: Vector2,
		w: PackedFloat64Array) -> void:
	var b: TerraBrush = plugin.brush
	var dock: Control = plugin._dock
	# проект материала из набора примеров — в папку данных самопроверки
	var arr: Array = JSON.parse_string(FileAccess.get_file_as_string("res://addons/blueprints/material/packs/mudRoad.json"))
	var dir := BpPaths.dir("materials")
	DirAccess.make_dir_recursive_absolute(dir)
	var mat := ""
	for pr: Dictionary in arr:
		var bp: Dictionary = pr["blueprint"]
		bp["name"] = pr["name"]
		var path := dir.path_join(BpGlsl.ident(str(bp.get("id", pr["name"]))) + ".json")
		var f := FileAccess.open(path, FileAccess.WRITE)
		f.store_string(BpSchema.stringify(bp, " "))
		f.close()
		if pr["name"] == "Mud road":
			mat = path
	_check(t.layers != null and mat != "", "terrain has the list of material layers")
	if t.layers == null or mat == "":
		return
	_check(t.layers.list().is_empty(), "self-test world starts without layers (the default layer is not added in the self-test)")
	var full_size := t.renderer.layer_bake.size
	t.renderer.layer_bake.size = 256       # проверке хватает мелких карт
	var def_id: int = t.layers.ensure_default()
	var def: Dictionary = t.layers.find(def_id)
	_check(def_id >= 0 and t.layers.base() == def_id and str(def.get("name", "")) == "Грязь" and FileAccess.file_exists(str(def.get("material", ""))),
		"default base layer «Грязь» from the material library (%s)" % def.get("material", ""))
	t.layers.remove(def_id)
	var id: int = t.layers.add(mat)
	_check(id >= 0 and t.layers.list().size() == 1 and t.is_dirty(), "layer added to the world (id %d), world is dirty" % id)
	dock._op.select(dock.OPS.find(TerraBrush.Op.PAINT))
	dock._apply()
	dock.select_layer(id)
	_check(b.op == TerraBrush.Op.PAINT and b.surface == id, "dock: paint brush with the chosen layer (op %d, layer %d)" % [b.op, b.surface])
	_check(dock._layer_list.item_count == 2, "dock lists «auto» and the layer")
	_check(t.layers.base() == id and dock._layer_list.get_item_text(1).begins_with("★"), "the first layer is the base one (marked in the dock)")
	var r0 := b.radius
	var s0 := b.strength
	b.radius = 12.0
	b.strength = 1.0
	var tile := t.world.cached(0, floori(w[0] / t.world.tile_size(0)), floori(w[2] / t.world.tile_size(0)))
	var before := tile.control.duplicate() if tile != null else PackedInt32Array()
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = c
	plugin._forward_3d_gui_input(cam, ev)
	for i in 12:
		await tree.process_frame
	ev = ev.duplicate()
	ev.pressed = false
	plugin._forward_3d_gui_input(cam, ev)
	for i in 5:
		await tree.process_frame
	var cw := t.world.control_at(w[0], w[2])
	print("TERRA_EDITOR paint layer: word at the cursor base %d, overlay %d, blend %d; bake: busy %s, problems %s" % [
		TerraControl.base(cw), TerraControl.overlay(cw), TerraControl.blend(cw), t.renderer.layer_bake.busy, t.renderer.layer_bake.problems])
	_check(TerraControl.base(cw) == id or (TerraControl.overlay(cw) == id and TerraControl.blend(cw) > 0), "stroke painted the layer under the cursor")
	if DisplayServer.get_name() != "headless":
		var lb := t.renderer.layer_bake
		var t0 := Time.get_ticks_msec()
		while lb.busy and Time.get_ticks_msec() - t0 < 120000:
			await tree.process_frame
		print("TERRA_EDITOR layer maps: size %d, baked %d, detail sets %s, problems %s" % [lb.size, lb.bakes, lb.det_first, lb.problems])
		_check(not lb.busy and lb.albedo_h != null and lb.det_a != null and lb.det_first == PackedInt32Array([0]) and lb.problems.is_empty(),
			"layer maps are baked with their detail levels")
		_check(lb.albedo_h != null and TerraVoxelPiece.material().get_shader_parameter("terra_layer_a") == lb.albedo_h, "volume pieces draw the same layers")
	var ur: EditorUndoRedoManager = plugin.get_undo_redo()
	ur.get_history_undo_redo(ur.get_object_history_id(t)).undo()
	var after := tile.control if tile != null else PackedInt32Array()
	var cw2 := t.world.control_at(w[0], w[2])
	_check(after == before or (before.is_empty() and TerraControl.base(cw2) == TerraControl.AUTO and TerraControl.blend(cw2) == 0),
		"paint undo restores the layer map")
	# M5: второй слой ложится по правилу — включается в панели, строки условий перестраиваются
	var id2: int = t.layers.add(mat, "rule")
	dock._layer_sig = ""
	dock._fill_layers()
	dock.select_layer(id)
	_check(dock._rule_box.visible and dock._rule_on.disabled, "dock: the base layer has no rule")
	dock.select_layer(id2)
	_check(not dock._rule_on.disabled and not dock._rule_on.button_pressed, "dock: a new layer has no rule yet")
	dock._rule_on.button_pressed = true
	var rl: Dictionary = t.layers.find(id2).get(TerraRules.KEY, {})
	_check(TerraRules.is_active(t.layers.find(id2)) and rl["when"][0]["field"] == "slope" and dock._rule_rows.get_child_count() == 2,
		"dock: the rule is on, one condition (slope)")
	dock._edit_rule("min", 5.0, 0)
	_check(t.layers.find(id2)[TerraRules.KEY]["when"][0]["min"] == 5.0 and dock._layer_sig == dock._layers_sig(), "dock: the limit is edited in place")
	if DisplayServer.get_name() != "headless":
		var t1 := Time.get_ticks_msec()
		await tree.process_frame
		await tree.process_frame
		while (t.renderer.layer_bake.busy or t.renderer.rules == null or t.renderer.rules.busy()) and Time.get_ticks_msec() - t1 < 120000:
			await tree.process_frame
		var ru: TerraRules = t.renderer.rules
		print("TERRA_EDITOR rules: %d tiles, last %.0f ms" % [ru.computed_tiles if ru != null else -1, ru.last_tile_ms if ru != null else 0.0])
		_check(ru != null and ru.active and ru.computed_tiles > 0 and t.renderer.rules_gpu != null, "rules are computed and drawn in the editor")
	t.layers.remove(id2)
	t.layers.remove(id)
	_check(t.layers.list().is_empty(), "layer removed")
	t.renderer.layer_bake.size = full_size
	t.world.meta.erase(TerraLayers.KEY)
	t.world.meta.erase(TerraLayers.KEY_BASE)
	t.world.meta.erase(TerraLayers.KEY_INIT)
	t.world.meta_dirty = false
	b.radius = r0
	b.strength = s0
	dock._op.select(0)
	dock._apply()
	b.op = TerraBrush.Op.RAISE


## Вкладка «Области»: новая область, перо (4 клика по экрану + Enter), «Поднять» под областью, отмена; область удаляется.
func _areas(plugin: EditorPlugin, tree: SceneTree, t: TerraTerrain, cam: Camera3D, c: Vector2) -> void:
	var a: TerraArea = plugin.new_area()
	_check(a != null and plugin.pen, "new area, pen on")
	if a == null:
		return
	# углы — квадрат 160 м вокруг точки под центром экрана (в пикселях — по камере: размер не зависит от окна)
	var hit0 = t.raycast_local(cam.project_ray_origin(c), cam.project_ray_normal(c), cam.far)
	for d in [Vector2(-80, -80), Vector2(80, -80), Vector2(80, 80), Vector2(-80, 80)]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = true
		ev.position = cam.unproject_position(hit0 + Vector3(d.x, 0.0, d.y)) if hit0 != null else c + d
		plugin._forward_3d_gui_input(cam, ev)
		var up := ev.duplicate()
		up.pressed = false
		plugin._forward_3d_gui_input(cam, up)
	var k := InputEventKey.new()
	k.keycode = KEY_ENTER
	k.pressed = true
	plugin._forward_3d_gui_input(cam, k)
	_check(a.closed and a.point_count() == 4 and not plugin.pen, "pen: 4 points, closed with Enter")
	var r: Rect2 = a.world_rect()
	print("TERRA_EDITOR area %.0f x %.0f m" % [r.size.x, r.size.y])
	var ap = plugin._dock.area_ui
	ap._fill_areas()
	ap._a_level.value = 0
	ap._a_amount.value = 3.0
	var mid := r.get_center()
	var h0 := t.world.height_at(mid.x, mid.y, 0)
	ap._area_op("raise", 1.0)
	var h1 := t.world.height_at(mid.x, mid.y, 0)
	print("TERRA_EDITOR area raise: %.3f -> %.3f m; %s" % [h0, h1, ap._a_status.text])
	_check(absf(h1 - h0 - 3.0) < 0.05, "area raise +3 m in the middle")
	var ur: EditorUndoRedoManager = plugin.get_undo_redo()
	ur.get_history_undo_redo(ur.get_object_history_id(t)).undo()
	_check(t.world.height_at(mid.x, mid.y, 0) == h0, "area raise undo")
	await _area_erosion(plugin, tree, t, a, "pipes")
	await _area_erosion(plugin, tree, t, a, "stream_power")
	await _area_erosion(plugin, tree, t, a, "dunes")
	a.get_parent().remove_child(a)
	a.queue_free()
	EditorInterface.edit_node(t)
	await tree.process_frame


## «Эрозия области»: вода и наносы под контуром (видеокарта — окном по кадрам; без неё — в фоне на процессоре);
## вне контура рельеф не меняется, одно действие отмены — побитово.
func _area_erosion(plugin: EditorPlugin, tree: SceneTree, t: TerraTerrain, a: TerraArea, model: String) -> void:
	var ep = plugin._dock.erosion_ui
	ep._model.select(ep.MODELS.find(model))
	ep._rows()
	ep._level.value = 0
	ep._e["iterations"].value = 80.0
	var r: Rect2 = a.world_rect()
	var keys := []
	var before := {}
	var ts := t.world.tile_size(0)
	for tz in range(floori((r.position.y - 40.0) / ts), floori((r.end.y + 40.0) / ts) + 1):
		for tx in range(floori((r.position.x - 40.0) / ts), floori((r.end.x + 40.0) / ts) + 1):
			var tl := t.world.editable_tile(0, tx, tz)
			keys.append(tl.key())
			before[tl.key()] = tl.heights.duplicate()
	var outside_pt := Vector2(r.end.x + 30.0, r.get_center().y)
	var h_out := t.world.height_at(outside_pt.x, outside_pt.y, 0)
	var job = ep.run_area()
	_check(job != null, "area erosion %s started (%s)" % [model, "CPU job" if job is TerraErosionJob else "GPU"])
	if job == null:
		return
	var t0 := Time.get_ticks_msec()
	while ep.is_busy() and Time.get_ticks_msec() - t0 < 120000:
		await tree.process_frame
	print("TERRA_EDITOR area erosion %s: " % model, ep._status.text)
	var nd := 0
	var mx := 0.0
	for k in keys:
		var hh: PackedFloat32Array = t.world.cached_by_key(k).heights
		for i in hh.size():
			if hh[i] != before[k][i]:
				nd += 1
				mx = maxf(mx, absf(hh[i] - before[k][i]))
	print("TERRA_EDITOR area erosion %s changed %d samples, max %.3f m" % [model, nd, mx])
	_check(nd > 100 and mx > 0.01, "area erosion %s changed the ground" % model)
	_check(t.world.height_at(outside_pt.x, outside_pt.y, 0) == h_out, "outside the area unchanged (%s)" % model)
	var ur: EditorUndoRedoManager = plugin.get_undo_redo()
	ur.get_history_undo_redo(ur.get_object_history_id(t)).undo()
	var same := true
	var nd2 := 0
	var mx2 := 0.0
	for k in keys:
		var h2: PackedFloat32Array = t.world.cached_by_key(k).heights
		if h2 != before[k]:
			same = false
			for i in h2.size():
				if h2[i] != before[k][i]:
					nd2 += 1
					mx2 = maxf(mx2, absf(h2[i] - before[k][i]))
	_check(same, "area erosion %s undo restores the tiles exactly (%d samples differ, up to %.4f m)" % [model, nd2, mx2])


## Кисть «вода и наносы» на видеокарте (только с видеокартой): мазок, рельеф меняется по кадрам, одно действие отмены.
func _gpu_brush(plugin: EditorPlugin, tree: SceneTree, t: TerraTerrain, cam: Camera3D, c: Vector2,
		w: PackedFloat64Array) -> void:
	if not TerraGpuErosion.available():
		print("TERRA_EDITOR gpu brush: skipped (no RenderingDevice — headless)")
		return
	plugin.gpu_brush = true
	var b: TerraBrush = plugin.brush
	b.radius = 30.0
	b.strength = 2.0
	var ts := t.world.tile_size(0)
	var keys := []
	var before := {}
	for dz in [-1, 0, 1]:
		for dx in [-1, 0, 1]:
			var tl := t.world.editable_tile(0, floori(w[0] / ts) + dx, floori(w[2] / ts) + dz)
			keys.append(tl.key())
			before[tl.key()] = tl.heights.duplicate()
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = c
	plugin._forward_3d_gui_input(cam, ev)
	for i in 30:
		await tree.process_frame
	ev = ev.duplicate()
	ev.pressed = false
	plugin._forward_3d_gui_input(cam, ev)
	var nd := 0
	for k in keys:
		var hh: PackedFloat32Array = t.world.cached_by_key(k).heights
		for i in hh.size():
			if hh[i] != before[k][i]:
				nd += 1
	print("TERRA_EDITOR gpu brush: %d samples changed; %s" % [nd, plugin._dock._stats.text])
	_check(nd > 50, "gpu water brush eroded")
	var ur: EditorUndoRedoManager = plugin.get_undo_redo()
	ur.get_history_undo_redo(ur.get_object_history_id(t)).undo()
	var same := true
	for k in keys:
		same = same and t.world.cached_by_key(k).heights == before[k]
	_check(same, "gpu water brush undo restores the tiles exactly")
	plugin.gpu_brush = false


## V3: фигура объёма (цилиндр, ведём по оси) и кисть «Объём: копать»; одно действие отмены на движение / мазок,
## отмена возвращает тайлы побитово и куски объёма.
func _volume_brush(plugin: EditorPlugin, tree: SceneTree, t: TerraTerrain, cam: Camera3D, c: Vector2,
		w: PackedFloat64Array) -> void:
	var b: TerraBrush = plugin.brush
	var ts := t.world.tile_size(0)
	var keys := []
	var before := {}
	for dz in [-1, 0, 1]:
		for dx in [-1, 0, 1]:
			var tl := t.world.editable_tile(0, floori(w[0] / ts) + dx, floori(w[2] / ts) + dz)
			keys.append(tl.key())
			before[tl.key()] = tl.heights.duplicate()
	var p0 := TerraVolumeEdit.pieces_of(t).size()
	var ur: EditorUndoRedoManager = plugin.get_undo_redo()
	# фигура объёма: цилиндр r = 3 м, ось горизонтально, центр на 1 м ниже земли — ведём на 24 м вдоль оси
	var hl = t.raycast_local(cam.project_ray_origin(c), cam.project_ray_normal(c), cam.far)
	# «Объём: фигура» в списке кистей: клик по рельефу ставит фигуру
	plugin._dock._op.select(plugin._dock.OPS.find(plugin._dock.VOL_FIGURE))
	plugin._dock._apply()
	_check(plugin.volume_op == 3, "volume figure selected in the brush list")
	var n0 := TerraVolumeCutter.all.size()
	var evf := InputEventMouseButton.new()
	evf.button_index = MOUSE_BUTTON_LEFT
	evf.pressed = true
	evf.position = c
	plugin._forward_3d_gui_input(cam, evf)
	evf = evf.duplicate()
	evf.pressed = false
	plugin._forward_3d_gui_input(cam, evf)
	_check(TerraVolumeCutter.all.size() == n0 + 1, "click placed a volume figure")
	var cu: TerraVolumeCutter = TerraVolumeCutter.all.back()
	cu.shape = TerraVolumeCutter.Shape.CYLINDER
	cu.radius = 3.0
	cu.length = 4.0
	cu.position = hl + Vector3(0.0, -1.0, 0.0)
	cu.rotation = Vector3(0.0, PI * 0.5, 0.0)      # −Z → −X
	await tree.process_frame
	await tree.process_frame
	plugin.cut_test_drag = true
	var mx := 0.0
	for k in 12:
		cu.position += Vector3(-2.0, 0.0, 0.0)
		await tree.process_frame
		mx = maxf(mx, plugin.cut_last_ms)
	plugin.cut_test_drag = false
	var tw := Time.get_ticks_msec()
	while plugin._cut_t != null and Time.get_ticks_msec() - tw < 3000:   # пауза 0.6 с — действие отмены
		await tree.process_frame
	await tree.process_frame
	var ps := TerraVolumeEdit.pieces_of(t)
	var tris := 0
	for p in ps:
		tris += p.tri_count
	var nd := 0
	for k in keys:
		var hh: PackedFloat32Array = t.world.cached_by_key(k).heights
		for i in hh.size():
			if hh[i] != before[k][i]:
				nd += 1
	print("TERRA_EDITOR volume cutter: pieces %d -> %d, %d triangles, %d samples changed, frame cut up to %.0f ms; %s" % [
		p0, ps.size(), tris, nd, mx, plugin._dock._stats.text])
	_check(ps.size() > p0 or nd > 0, "volume cutter changed the world")
	_check(plugin._cut_t == null, "volume cutter stroke committed after a pause")
	ur.get_history_undo_redo(ur.get_object_history_id(t)).undo()
	await tree.process_frame
	var same := true
	for k in keys:
		same = same and t.world.cached_by_key(k).heights == before[k]
	_check(same, "volume cutter undo restores the tiles exactly")
	_check(TerraVolumeEdit.pieces_of(t).size() == p0, "volume cutter undo restores the pieces")
	cu.get_parent().remove_child(cu)
	cu.free()
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	# «копать»: зажал и повёл — только рельеф (столб), без кусков и дыр; отмена
	plugin._dock._op.select(plugin._dock.OPS.find(plugin._dock.VOL_SPHERE))
	plugin._dock._apply()
	b.radius = 8.0
	# вьюпорт 3D мог изменить размер (строки панели Terra, раскладка редактора): без окна он крошечный, сдвиг центра
	# на 3 пикселя — 20 м мимо точки замера (22.12: проверка «копать» падала после смены раскладки)
	await tree.process_frame
	c = EditorInterface.get_editor_viewport_3d(0).size * 0.5
	var hd = t.raycast_local(cam.project_ray_origin(c), cam.project_ray_normal(c), cam.far)
	if hd != null:
		w = t.local_to_world(hd)
	var h0 := t.world.height_at(w[0], w[2], 0)
	ev.pressed = true
	ev.position = c
	plugin._forward_3d_gui_input(cam, ev)
	var dmax := 0.0
	for k in range(1, 16):
		var mm := InputEventMouseMotion.new()
		mm.position = c + Vector2(4 * k, 2 * k)
		plugin._forward_3d_gui_input(cam, mm)
		dmax = maxf(dmax, plugin.vol_edit.last.get("ms", 0.0))
		await tree.process_frame
	ev = ev.duplicate()
	ev.pressed = false
	plugin._forward_3d_gui_input(cam, ev)
	var h1 := t.world.height_at(w[0], w[2], 0)
	print("TERRA_EDITOR volume dig: %.2f -> %.2f m, pieces %d, holes %d, dab up to %.1f ms" % [h0, h1,
		TerraVolumeEdit.pieces_of(t).size(), t.world.holes.size(), dmax])
	_check(h1 < h0 - 2.0, "volume dig lowered the ground")
	_check(TerraVolumeEdit.pieces_of(t).size() == p0 and t.world.holes.is_empty(), "volume dig: no pieces, no holes")
	ur.get_history_undo_redo(ur.get_object_history_id(t)).undo()
	await tree.process_frame
	var same2 := true
	for k in keys:
		same2 = same2 and t.world.cached_by_key(k).heights == before[k]
	_check(same2, "volume dig undo restores the tiles exactly")
	plugin._dock._op.select(0)
	plugin._dock._apply()
	# кисть рельефа внутри тоннеля (22.12 03:26): закрытый тоннель в 12 м под землёй, «Сгладить» по его стенке
	var gy := t.world.height_at(w[0], w[2], 0)
	var tc := TerraVolumeCutter.new()
	tc.shape = TerraVolumeCutter.Shape.CYLINDER
	tc.radius = 3.0
	tc.length = 3.0
	var tb := Basis(Vector3.UP, PI * 0.5)
	plugin.vol_edit.apply(t, tc.sweep_ops(Transform3D(tb, Vector3(w[0] - 10.0, gy - 12.0, w[2])),
		Transform3D(tb, Vector3(w[0] + 10.0, gy - 12.0, w[2]))), {})
	tc.free()
	await tree.process_frame
	await tree.process_frame
	var st0 := TerraVolumeEdit.pieces_state(t)
	_check(st0.size() > 0, "tunnel under the ground is a volume piece")
	plugin.volume_op = 0
	plugin.gpu_brush = false
	b.op = TerraBrush.Op.SMOOTH
	b.radius = 4.0
	b.strength = 1.0
	TerraVolumeEdit.last_hit_piece = true
	TerraVolumeEdit.last_hit_inner = true
	var wall := PackedFloat64Array([w[0], gy - 12.0, w[2] + 3.0])
	plugin._begin(false, false, wall)
	_check(plugin._stroking and plugin._vmix, "smooth brush near the tunnel: tiles + volume in one stroke")
	plugin._vol_also(Vector3(w[0] + 3.0, gy - 12.0, w[2] + 3.0))
	plugin._end()
	_check(TerraVolumeEdit.tile_mode == TerraVolumeEdit.TileMode.FOLLOW and not TerraVolumeEdit.in_stroke,
		"tile mode restored after the stroke")
	await tree.process_frame
	await tree.process_frame
	var st1 := TerraVolumeEdit.pieces_state(t)
	_check(st1.size() > 0 and not TerraVolumeEdit.same_state(st1, st0), "smooth brush changed the tunnel (pieces stay)")
	_check(absf(t.world.height_at(w[0], w[2], 0) - gy) < 0.01, "ground above the tunnel untouched")
	ur.get_history_undo_redo(ur.get_object_history_id(t)).undo()
	await tree.process_frame
	_check(TerraVolumeEdit.same_state(TerraVolumeEdit.pieces_state(t), st0), "tunnel brush undo restores the pieces")
	# кисть рельефа по листу (23.12): «Выровнять» по полу тоннеля — пол под кистью выходит на высоту точки начала
	# мазка, потолок и земля сверху не меняются; одно действие отмены
	var vc: Object = TerraVoxelPiece.core()
	var sheet_at := func(x: float, z: float, kind: int, ref: float) -> float:
		for p5 in TerraVolumeEdit.pieces_of(t):
			var i5 := roundi((x - p5.corner.x) / p5.cell)
			var k5 := roundi((z - p5.corner.z) / p5.cell)
			if i5 < p5.apron or k5 < p5.apron or i5 > p5.cells.x - p5.apron or k5 > p5.cells.z - p5.apron:
				continue
			var r5: Dictionary = vc.call("voxel_sheet", p5.density, p5.cells, p5.cell, p5.corner.y, kind, ref, 6.0, p5.apron)
			var v5: float = (r5["sheet"] as PackedFloat32Array)[k5 * (p5.cells.x + 1) + i5]
			if not is_nan(v5):
				return v5
		return NAN
	var fy: float = sheet_at.call(w[0], w[2], 0, gy - 15.0)
	var cy: float = sheet_at.call(w[0], w[2], 1, gy - 9.0)
	var fy_side: float = sheet_at.call(w[0], w[2] + 2.0, 0, gy - 15.0)
	_check(not is_nan(fy) and not is_nan(cy) and fy_side > fy + 0.3, "tunnel floor %.2f (%.2f at 2 m aside), ceiling %.2f" % [fy, fy_side, cy])
	b.op = TerraBrush.Op.FLATTEN
	b.auto_target = true
	b.radius = 4.0
	b.strength = 1.0
	var tgt0 := b.target
	TerraVolumeEdit.last_hit_piece = true
	TerraVolumeEdit.last_hit_inner = true
	plugin._begin(false, false, PackedFloat64Array([w[0], fy, w[2]]))
	_check(plugin._stroking and plugin._vol_stroke and plugin._vin == 3 and plugin._vkind == 0, "flatten inside the tunnel: stroke on the floor sheet")
	for q5 in 6:
		plugin._vol_inner_dab(Vector3(w[0] + q5 * 0.5, fy, w[2]))
		await tree.process_frame
	plugin._end()
	await tree.process_frame
	var fy_side2: float = sheet_at.call(w[0] + 1.0, w[2] + 2.0, 0, gy - 15.0)
	var cy2: float = sheet_at.call(w[0] + 1.0, w[2], 1, gy - 9.0)
	print("TERRA_EDITOR flatten on the tunnel floor: floor 2 m aside %.2f -> %.2f (target %.2f), ceiling %.2f -> %.2f" % [fy_side, fy_side2, fy, cy, cy2])
	_check(absf(fy_side2 - fy) < 0.1, "floor under the brush flattened to the height of the first point")
	_check(absf(cy2 - cy) < 0.05 and absf(t.world.height_at(w[0], w[2], 0) - gy) < 0.01, "ceiling and the ground above untouched")
	_check(b.target == tgt0 and plugin._vin == -1 and not TerraVolumeEdit.in_stroke, "brush target and stroke state restored")
	ur.get_history_undo_redo(ur.get_object_history_id(t)).undo()
	await tree.process_frame
	_check(TerraVolumeEdit.same_state(TerraVolumeEdit.pieces_state(t), st0), "sheet brush undo restores the pieces")
	b.op = TerraBrush.Op.SMOOTH
	# V4 (22.12, claude/terra_volume_v4_plan.md): кисть рельефа «Опустить» (Ctrl) над тоннелем — настоящей мышью.
	# Объём принимает правку тайлов (разница высот), крыша прорезается; отмена и повтор — тайлы и плотность точно.
	TerraVolumeEdit.last_hit_piece = false
	TerraVolumeEdit.last_hit_inner = false
	b.op = TerraBrush.Op.RAISE
	b.radius = 6.0
	b.strength = 8.0
	var keys4 := []
	var before4 := {}
	for k in t.world.cached_keys():
		var tl4 := t.world.cached_by_key(k)
		if tl4 != null and tl4.level == 0:
			keys4.append(k)
			before4[k] = tl4.heights.duplicate()
	var dens4 := {}
	for p4 in TerraVolumeEdit.pieces_of(t):
		dens4[p4.chunk] = p4.density
	var ev4 := InputEventMouseButton.new()
	ev4.button_index = MOUSE_BUTTON_LEFT
	ev4.pressed = true
	ev4.ctrl_pressed = true
	ev4.position = c
	var mm4 := InputEventMouseMotion.new()
	mm4.position = c
	plugin._forward_3d_gui_input(cam, mm4)
	plugin._forward_3d_gui_input(cam, ev4)
	_check(plugin._stroking and not plugin._vol_stroke and TerraVolumeEdit.in_stroke, "terrain brush stroke over the tunnel started")
	var fmax := 0.0
	var lone4 := 0
	var nf4 := 0
	for k in 120:
		var f0 := Time.get_ticks_usec()
		await tree.process_frame
		fmax = maxf(fmax, (Time.get_ticks_usec() - f0) / 1000.0)
		lone4 = maxi(lone4, _lone_columns(t))
		nf4 += 1
		if t.world.height_at(w[0], w[2], 0) < gy - 14.5:
			break                        # крыша прорезана, кисть дошла до пола тоннеля
	ev4 = ev4.duplicate()
	ev4.pressed = false
	plugin._forward_3d_gui_input(cam, ev4)
	await tree.process_frame
	await tree.process_frame
	var st4 := TerraVolumeEdit.pieces_state(t)
	var h4 := t.world.height_at(w[0], w[2], 0)
	var top4 := NAN
	for p4 in TerraVolumeEdit.pieces_of(t):
		if p4.box().has_point(Vector3(w[0], p4.corner.y + 0.5, w[2])):
			var r4: Dictionary = p4.raycast(Vector3(w[0], p4.corner.y + p4.cells.y * p4.cell - 0.01, w[2]), Vector3.DOWN, 1000.0)
			if not r4.is_empty():
				top4 = (r4["point"] as Vector3).y
	print("TERRA_EDITOR lower over the tunnel: ground %.2f -> tile %.2f, volume top %.2f m (tunnel floor was at %.2f); %d frames, up to %.0f ms; lone columns up to %d" % [
		gy, h4, top4, gy - 15.0, nf4, fmax, lone4])
	_check(not TerraVolumeEdit.same_state(st4, st0), "terrain brush changed the volume")
	_check(h4 < gy - 14.0, "roof over the tunnel is cut through, the brush reached the floor")
	# тайлы клетки с объёмом — его верх в отсчётах тайлов (шаг 1 м); между отсчётами у объёма свой рельеф (стенка
	# и пол тоннеля под прорезанной крышей), поэтому в точке курсора сравнение — с допуском признака «клетка остаётся
	# объёмом» (0.25 м), а точное — в четырёх отсчётах вокруг (23.12: на ПК с видеокартой мазок остановился на другом
	# кадре, в точке курсора вышло 0.16 м — проверка с допуском 5 см в точке была неверной)
	var node4 := 0.0
	var nn4 := 0
	for p4 in TerraVolumeEdit.pieces_of(t):
		var tp4: PackedFloat32Array = p4.columns.get("top", PackedFloat32Array())
		var sx4: int = p4.cells.x + 1
		for q4: Vector2 in [Vector2(floorf(w[0]), floorf(w[2])), Vector2(ceilf(w[0]), floorf(w[2])), Vector2(floorf(w[0]), ceilf(w[2])),
				Vector2(ceilf(w[0]), ceilf(w[2]))]:
			var i4 := roundi((q4.x - p4.corner.x) / p4.cell)
			var k4 := roundi((q4.y - p4.corner.z) / p4.cell)
			if i4 < p4.apron or k4 < p4.apron or i4 >= p4.cells.x - p4.apron or k4 >= p4.cells.z - p4.apron or tp4.is_empty():
				continue
			node4 = maxf(node4, absf(tp4[k4 * sx4 + i4] - t.world.height_at(q4.x, q4.y, 0)))
			nn4 += 1
	print("TERRA_EDITOR tiles vs volume top: at the cursor %.3f m, at the %d tile samples around it up to %.3f m" % [absf(top4 - h4), nn4, node4])
	_check(not is_nan(top4) and absf(top4 - h4) < 0.25 and nn4 > 0 and node4 < 0.03, "tile height = volume top under the brush")
	_check(lone4 == 0, "no lone columns during the stroke")
	_check(TerraVolumeEdit.tile_mode == TerraVolumeEdit.TileMode.FOLLOW and not TerraVolumeEdit.in_stroke, "stroke state reset")
	var after4 := {}
	for k in keys4:
		after4[k] = t.world.cached_by_key(k).heights.duplicate()
	var adens4 := {}
	for p4 in TerraVolumeEdit.pieces_of(t):
		adens4[p4.chunk] = p4.density
	var hist4 := ur.get_history_undo_redo(ur.get_object_history_id(t))
	for step in [["undo", before4, dens4], ["redo", after4, adens4], ["undo again", before4, dens4]]:
		if step[0] == "redo":
			hist4.redo()
		else:
			hist4.undo()
		await tree.process_frame
		await tree.process_frame
		var same4 := true
		for k in keys4:
			same4 = same4 and t.world.cached_by_key(k).heights == step[1][k]
		_check(same4, "lower over the tunnel, %s: tiles exactly" % step[0])
		var dsame := true
		var np4 := 0
		for p4 in TerraVolumeEdit.pieces_of(t):
			np4 += 1
			dsame = dsame and step[2].has(p4.chunk) and p4.density == step[2][p4.chunk]
		_check(dsame and np4 == (step[2] as Dictionary).size(), "lower over the tunnel, %s: volume density exactly" % step[0])
	# «Сгладить» настоящей мышью в яме над прорезанным тоннелем (23.12): верх земли сглаживается счётом тайлов (куски
	# принимают разницу высот), отсчёты у отвесных стенок кисть не меняет (locks) — там объёмное сглаживание.
	# «Зубьев» нет; отмена — тайлы и плотность точно.
	hist4.redo()
	await tree.process_frame
	await tree.process_frame
	b.op = TerraBrush.Op.SMOOTH
	b.radius = 6.0
	b.strength = 0.5
	var ridges5 := _ridges(t)
	var ev5 := InputEventMouseButton.new()
	ev5.button_index = MOUSE_BUTTON_LEFT
	ev5.pressed = true
	ev5.position = c
	plugin._forward_3d_gui_input(cam, mm4)
	plugin._forward_3d_gui_input(cam, ev5)
	_check(plugin._stroking and not plugin._vol_stroke and TerraVolumeEdit.tile_mode == TerraVolumeEdit.TileMode.DETAIL,
		"smooth brush in the pit: tile stroke, pieces take the height difference (inner %s)" % TerraVolumeEdit.last_hit_inner)
	var locked5 := 0
	for lk: PackedByteArray in b.locks.values():
		locked5 += lk.count(1)
	var fmax5 := 0.0
	var lone5 := 0
	for k in 24:
		var f0 := Time.get_ticks_usec()
		await tree.process_frame
		fmax5 = maxf(fmax5, (Time.get_ticks_usec() - f0) / 1000.0)
		lone5 = maxi(lone5, _lone_columns(t))
	ev5 = ev5.duplicate()
	ev5.pressed = false
	plugin._forward_3d_gui_input(cam, ev5)
	await tree.process_frame
	await tree.process_frame
	var st5 := TerraVolumeEdit.pieces_state(t)
	var changed5 := 0
	var hmax5 := 0.0
	for k in keys4:
		var ha: PackedFloat32Array = t.world.cached_by_key(k).heights
		var hb: PackedFloat32Array = after4[k]
		if ha != hb:
			for q in ha.size():
				if ha[q] != hb[q]:
					changed5 += 1
					hmax5 = maxf(hmax5, absf(ha[q] - hb[q]))
	print("TERRA_EDITOR smooth in the pit: tile samples locked at walls %d; changed %d samples, up to %.2f m; ridges %d -> %d; lone columns up to %d; frames up to %.0f ms" % [
		locked5, changed5, hmax5, ridges5, _ridges(t), lone5, fmax5])
	_check(changed5 > 0, "smooth brush changed the ground in the pit")
	_check(hmax5 < 0.5 * (gy - h4), "smoothing moves the ground by less than half the pit depth (%.2f of %.2f m)" % [hmax5, gy - h4])
	_check(_ridges(t) <= ridges5 and lone5 == 0, "no ridges, slits or lone columns after smoothing")
	_check(TerraVolumeEdit.tile_mode == TerraVolumeEdit.TileMode.FOLLOW and not TerraVolumeEdit.in_stroke and b.locks.is_empty(),
		"stroke state reset after smoothing")
	hist4.undo()
	await tree.process_frame
	await tree.process_frame
	var same5 := true
	for k in keys4:
		same5 = same5 and t.world.cached_by_key(k).heights == after4[k]
	var dsame5 := true
	for p4 in TerraVolumeEdit.pieces_of(t):
		dsame5 = dsame5 and adens4.has(p4.chunk) and p4.density == adens4[p4.chunk]
	_check(same5 and dsame5, "smooth in the pit, undo: tiles and volume density exactly")
	hist4.undo()                 # и яму — обратно: дальше самопроверка ждёт мир как до неё
	await tree.process_frame
	await tree.process_frame
	var same6 := true
	for k in keys4:
		same6 = same6 and t.world.cached_by_key(k).heights == before4[k]
	_check(same6, "pit undone after the smoothing test: tiles exactly")
	TerraVolumeEdit.restore_pieces(t, [])
	await tree.process_frame
	b.op = TerraBrush.Op.RAISE


## «Зубья» шире одного столбца: столбец или пара соседних, чей верх выше (гребень) или ниже (щель) обоих соседей по
## одной из осей больше чем на 1 м.
func _ridges(t: Node) -> int:
	var n := 0
	for p in TerraVolumeEdit.pieces_of(t):
		if p.columns.is_empty():
			continue
		var top: PackedFloat32Array = p.columns["top"]
		var sx: int = p.cells.x + 1
		for k in range(p.apron, p.cells.z - p.apron):
			for i in range(p.apron, p.cells.x - p.apron):
				var ci := k * sx + i
				for ax: int in [1, sx]:
					var v := top[ci]
					var a := top[ci - ax]
					var b1 := top[ci + ax]
					var b2 := top[ci + 2 * ax]
					if v > maxf(a, b1) + 1.0 or v < minf(a, b1) - 1.0:
						n += 1
					elif absf(v - b1) < 0.5 and (minf(v, b1) > maxf(a, b2) + 1.0 or maxf(v, b1) < minf(a, b2) - 1.0):
						n += 1
	return n


## Столбцы кусков объёма, чей верх на 1.5 м выше или ниже всех четырёх соседей («зубья»).
func _lone_columns(t: Node) -> int:
	var n := 0
	for p in TerraVolumeEdit.pieces_of(t):
		if p.columns.is_empty():
			continue
		var top: PackedFloat32Array = p.columns["top"]
		var sx: int = p.cells.x + 1
		for k in range(p.apron, p.cells.z - p.apron):
			for i in range(p.apron, p.cells.x - p.apron):
				var ci := k * sx + i
				var mx := maxf(maxf(top[ci - 1], top[ci + 1]), maxf(top[ci - sx], top[ci + sx]))
				var mn := minf(minf(top[ci - 1], top[ci + 1]), minf(top[ci - sx], top[ci + sx]))
				if top[ci] > mx + 1.5 or top[ci] < mn - 1.5:
					n += 1
	return n


## Экран «Terra» → «Карта»: картинки тайлов строятся в фоне.
func _map(plugin: EditorPlugin, tree: SceneTree) -> void:
	EditorInterface.set_main_screen_editor("Terra 2D")
	var map: Control = null
	var root := EditorInterface.get_base_control().get_tree().root.find_child("TerraMain", true, false)
	if root != null:
		map = root.get_child(0)
		print("TERRA_EDITOR map node at ", root.get_path())
	if map == null:
		var names := []
		for n in EditorInterface.get_editor_main_screen().get_children():
			names.append(str(n.name))
		print("TERRA_EDITOR main screen children: ", names, " terra_map enabled: ",
			EditorInterface.is_plugin_enabled("terra_map"))
	_check(map != null, "Terra 2D main screen present")
	if map == null:
		return
	map.activate()
	var t0 := Time.get_ticks_msec()
	while map.built_tiles == 0 and Time.get_ticks_msec() - t0 < 20000:
		await tree.process_frame
	print("TERRA_EDITOR map: %d tile images, %s" % [map.built_tiles, map._status.text])
	_check(map.built_tiles > 0, "map built tile images")
	EditorInterface.set_main_screen_editor("3D")


## Вкладка «Мир»: предпросмотр генератора 16 км (остров T1) — картинка 256².
func _world_tab(plugin: EditorPlugin) -> void:
	var wp = plugin._dock.world_ui
	wp._gen_type.select(1)
	wp._rows()
	wp._preview_16km()
	var tex: Texture2D = wp._preview.texture
	_check(tex != null and tex.get_width() == 256, "generator preview 16 km (%s)" % wp._prev_info.text)


## Кадры окна редактора с вкладками панели Terra (TERRA_SELFTEST_SHOT=<папка>; только с окном, не --headless).
func _shots(plugin: EditorPlugin, tree: SceneTree) -> void:
	var dir := OS.get_environment("TERRA_SELFTEST_SHOT")
	if dir == "" or DisplayServer.get_name() == "headless":
		return
	var tabs: TabContainer = plugin._dock.tabs
	var child: Node = plugin._dock
	var holder: Node = child.get_parent()
	while holder != null and not (holder is TabContainer):
		child = holder
		holder = holder.get_parent()
	if holder != null:
		(holder as TabContainer).current_tab = child.get_index()
	for i in tabs.get_tab_count():
		tabs.current_tab = i
		for f in 10:
			await tree.process_frame
		await RenderingServer.frame_post_draw
		var img := EditorInterface.get_base_control().get_viewport().get_texture().get_image()
		var path := dir.path_join("terra_editor_%d.png" % i)
		img.save_png(path)
		print("TERRA_EDITOR shot ", path)
	tabs.current_tab = 0
	EditorInterface.set_main_screen_editor("Terra 2D")
	var root := EditorInterface.get_base_control().get_tree().root.find_child("TerraMain", true, false)
	if root != null:
		root.get_child(0).activate()
	for f in 240:
		await tree.process_frame
	await RenderingServer.frame_post_draw
	var img2 := EditorInterface.get_base_control().get_viewport().get_texture().get_image()
	img2.save_png(dir.path_join("terra_editor_map.png"))
	print("TERRA_EDITOR shot map")
	EditorInterface.set_main_screen_editor("3D")


func _finish(tree: SceneTree) -> void:
	var vp := EditorInterface.get_editor_viewport_3d(0)
	for n in vp.get_children():
		if n is Camera3D and n != vp.get_camera_3d():
			n.queue_free()
	print("TERRA_EDITOR_RESULT %s (%d failed)" % ["PASS" if _fails == 0 else "FAIL", _fails])
	for i in 3:
		await tree.process_frame
	EditorInterface.get_base_control().get_tree().quit(1 if _fails > 0 else 0)
