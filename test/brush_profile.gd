extends RefCounted
## 23.11: замер кистей в настоящем редакторе (жалоба: «большие тормоза во время рисования, особенно воксельными
## кистями»). Запуск — brush_bench.bat (TERRA_BRUSHPROF=1 godot --editor --path .). Сцена test/ux_scene.tscn
## (синтетический мир); мир не сохраняется, правки отменяются. Отчёт — user://brush_profile.txt и вывод.
## Мазок — события мыши в плагин (_forward_3d_gui_input), как у пользователя; на кадр — одно движение мыши.
## Время: «ввод» — обработка события плагином (отпечатки), «кадр» — от кадра до кадра (вместе с отложенной работой:
## перезаливка, коллизия, пересборка кусков); слушатели tile_changed — каждый отдельно, 20 вызовов на тайл.

var p
var t: TerraTerrain
var cam: Camera3D
var lines := PackedStringArray()


func out(s: String) -> void:
	print("BRUSHPROF ", s)
	lines.append(s)
	# по строке сразу в файл: замер оборвётся — останется сделанное
	var f := FileAccess.open("user://brush_profile.txt", FileAccess.WRITE)
	if f:
		f.store_string("\n".join(lines) + "\n")
		f.close()


func frames(n: int) -> void:
	for i in n:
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


func send(e: InputEvent) -> int:
	return p._forward_3d_gui_input(cam, e)


func scr(x: float, z: float) -> Vector2:
	var h = t.raycast_local(Vector3(x, 9000, z), Vector3.DOWN, 30000.0)
	return cam.unproject_position(t.to_global(h if h != null else Vector3(x, 0, z)))


static func stats(a: Array) -> String:
	if a.is_empty():
		return "—"
	var b := a.duplicate()
	b.sort()
	var s := 0.0
	for v in b:
		s += float(v)
	return "сред %.1f, мед %.1f, p95 %.1f, макс %.1f мс (n %d)" % [s / b.size() / 1000.0, float(b[b.size() / 2]) / 1000.0,
		float(b[mini(b.size() - 1, b.size() * 95 / 100)]) / 1000.0, float(b[b.size() - 1]) / 1000.0, b.size()]


## Мазок: n кадров, по движению мыши на кадр от a до b (экранные точки); возвращает времена ввода и кадров.
func stroke(a: Vector2, b: Vector2, n: int, extra := Callable()) -> Dictionary:
	var ins := []
	var frs := []
	var xs := []
	send(mm(a))
	var t0 := Time.get_ticks_usec()
	send(mb(a, true))
	ins.append(Time.get_ticks_usec() - t0)
	for i in n:
		var q := a.lerp(b, float(i + 1) / n)
		var tf := Time.get_ticks_usec()
		await frames(1)
		frs.append(Time.get_ticks_usec() - tf)
		var ti := Time.get_ticks_usec()
		send(mm(q))
		ins.append(Time.get_ticks_usec() - ti)
		if extra.is_valid():
			xs.append(extra.call())
	var te := Time.get_ticks_usec()
	send(mb(b, false))
	var end_us := Time.get_ticks_usec() - te
	# хвост: отложенная работа после мазка (пересборка кусков через 0,4 с и т. п.)
	var tail := []
	for i in 40:
		var tf := Time.get_ticks_usec()
		await frames(1)
		tail.append(Time.get_ticks_usec() - tf)
	return {"in": ins, "fr": frs, "end": end_us, "tail": tail, "x": xs}


func idle(n: int) -> Array:
	var frs := []
	for i in n:
		var tf := Time.get_ticks_usec()
		await frames(1)
		frs.append(Time.get_ticks_usec() - tf)
	return frs


func undo_all() -> void:
	var ur = p.get_undo_redo()
	var h: UndoRedo = ur.get_history_undo_redo(ur.get_object_history_id(t))
	var k := 0
	while h.has_undo() and k < 200:
		h.undo()
		k += 1
	await frames(5)


var _g := Vector3.ZERO


## Импорт / пересканирование файлов редактора закончился (во время скана редактор может перезагрузить сцену).
func scan_wait() -> void:
	var fs := EditorInterface.get_resource_filesystem()
	var t0 := Time.get_ticks_msec()
	while fs.is_scanning() and Time.get_ticks_msec() - t0 < 120000:
		await frames(2)
	out("скан файлов: ждал %.1f с%s" % [(Time.get_ticks_msec() - t0) / 1000.0, " (не закончился за 2 мин)" if fs.is_scanning() else ""])


## 23.11: прогон 20:48 — камера оказалась вне дерева (сцену перезагрузили во время импорта): заново взять сцену,
## рельеф, камеру. false — сцены нет.
func ensure() -> bool:
	var root := EditorInterface.get_edited_scene_root()
	if root == null:
		out("нет открытой сцены")
		return false
	if t == null or not is_instance_valid(t) or not t.is_inside_tree():
		out("сцена перезагружена — беру заново")
		t = _find_t(root)
		if t == null:
			out("в сцене нет TerraTerrain")
			return false
		EditorInterface.get_selection().clear()
		EditorInterface.get_selection().add_node(t)
		await frames(30)
	if cam == null or not is_instance_valid(cam) or not cam.is_inside_tree():
		cam = Camera3D.new()
		cam.far = 30000.0
		root.add_child(cam)
		cam.global_position = t.to_global(_g + Vector3(0, 220, 0))
		cam.look_at(t.to_global(_g), Vector3(0, 0, -1))
		t.renderer.camera = cam
		t.streamer.target = cam
		await frames(60)
	return cam.get_viewport() != null


static func _find_t(root: Node) -> TerraTerrain:
	if root is TerraTerrain:
		return root
	var a := root.find_children("*", "TerraTerrain", true, false)
	return a[0] if not a.is_empty() else null


# --- 24.11: время подписчиков изменения тайла во время мазков (обёртки на время замера) ---
var _hk := {}                     ## имя → [мкс, вызовов]
var _wrapped := []                ## [сигнал, исходный callable, обёртка]


func _wrap(sig: Signal) -> void:
	for c in sig.get_connections():
		var cb: Callable = c["callable"]
		var ob := cb.get_object()
		var nm := "%s.%s" % [(ob.get_script().resource_path.get_file() if ob != null and ob.get_script() != null else str(ob)), cb.get_method()]
		var w := func(a = null):
			var t0 := Time.get_ticks_usec()
			if a == null:
				cb.call()
			else:
				cb.call(a)
			var e: Array = _hk.get(nm, [0, 0])
			e[0] += Time.get_ticks_usec() - t0
			e[1] += 1
			_hk[nm] = e
		var fl: int = c["flags"]
		sig.disconnect(cb)
		sig.connect(w, fl)
		_wrapped.append([sig, cb, w, fl])


func _unwrap() -> void:
	for e in _wrapped:
		var sig: Signal = e[0]
		if sig.is_connected(e[2]):
			sig.disconnect(e[2])
		if not sig.is_connected(e[1]):
			sig.connect(e[1], e[3])
	_wrapped = []


func _hk_report(title: String) -> void:
	var ks := _hk.keys()
	ks.sort_custom(func(a, b): return _hk[a][0] > _hk[b][0])
	var parts := PackedStringArray()
	for k in ks:
		parts.append("%s %.0f мс (%d)" % [k, _hk[k][0] / 1000.0, _hk[k][1]])
	out("%s — подписчики тайлов: %s" % [title, ", ".join(parts) if not parts.is_empty() else "—"])
	_hk = {}


func run(plugin) -> void:
	p = plugin
	out("старт %s" % Time.get_datetime_string_from_system())
	# прогон 23:22: кадр редактора ровно 100 мс — окно без фокуса спит между кадрами; на время замера — без сна
	var es := EditorInterface.get_editor_settings()
	_sleep0 = es.get_setting("interface/editor/unfocused_low_processor_mode_sleep_usec")
	es.set_setting("interface/editor/unfocused_low_processor_mode_sleep_usec", 0)
	_lowp0 = OS.low_processor_usage_mode
	OS.low_processor_usage_mode = false
	await frames(10)
	await scan_wait()
	# сцена открывается не сразу, а редактор при запуске сам возвращает вкладки прошлой сессии (прогоны 23:03, 23:07:
	# текущей оставалась StandMainMenu): ждём конца запуска и открываем, пока ux_scene не станет текущей
	# 24.11: TERRA_BRUSHPROF_SCENE — своя сцена (стенд с лесом, океаном, кусками), иначе ux_scene
	var UX := OS.get_environment("TERRA_BRUSHPROF_SCENE")
	if UX == "":
		UX = "res://test/ux_scene.tscn"
	await frames(120)
	var t_open := Time.get_ticks_msec()
	var t_try := -10000
	var cur := ""
	while Time.get_ticks_msec() - t_open < 60000:
		var r0 := EditorInterface.get_edited_scene_root()
		cur = r0.scene_file_path if r0 != null else ""
		if cur == UX:
			break
		if Time.get_ticks_msec() - t_try > 2000:
			t_try = Time.get_ticks_msec()
			EditorInterface.open_scene_from_path(UX)
		await frames(5)
	out("сцена: %s через %.1f с (открыты: %s)" % [cur, (Time.get_ticks_msec() - t_open) / 1000.0, str(EditorInterface.get_open_scenes())])
	await frames(30)
	EditorInterface.set_main_screen_editor("3D")
	var root := EditorInterface.get_edited_scene_root()
	if root == null or _find_t(root) == null:
		out("сцена %s не открылась или без TerraTerrain (корень %s)" % [UX, str(root)])
		return _done()
	t = _find_t(root)
	out("сцена открыта, жду рельеф")
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(t)
	var g = null
	for i in 400:
		g = t.raycast_local(Vector3(0, 9000, 0), Vector3.DOWN, 30000.0)
		if g != null:
			break
		await frames(2)
	if g == null:
		out("рельеф не загрузился")
		return _done()
	out("рельеф под центром: %s" % str(g))
	cam = Camera3D.new()
	cam.far = 30000.0
	root.add_child(cam)
	cam.global_position = t.to_global(g + Vector3(0, 220, 0))
	cam.look_at(t.to_global(g), Vector3(0, 0, -1))
	t.renderer.camera = cam
	t.streamer.target = cam
	_g = g
	await frames(120)
	await scan_wait()
	if not await ensure():
		return _done()
	out("окно %s, ядро %s" % [str(cam.get_viewport().get_visible_rect().size), TerraNative.describe()])
	out("покой (кисть выключена): кадр %s" % stats(await idle(60)))
	# --- слушатели изменения тайла (кто что делает на каждый отпечаток)
	var w := t.world
	var tile := w.editable_tile(0, floori(g.x / w.tile_size(0)), floori(g.z / w.tile_size(0)))
	for c in w.tile_changed.get_connections():
		var cb: Callable = c["callable"]
		var ob := cb.get_object()
		var nm := "%s.%s" % [(ob.get_script().resource_path.get_file() if ob != null and ob.get_script() != null else str(ob)), cb.get_method()]
		var t0 := Time.get_ticks_usec()
		for q in 20:
			cb.call(tile)
		out("tile_changed → %s: %.3f мс за вызов" % [nm, (Time.get_ticks_usec() - t0) / 20000.0])
	await idle(60)
	if not await ensure():
		return _done()
	_wrap(t.world.tile_changed)
	_wrap(t.world.tile_layers_changed)
	# --- кисть рельефа: шум крупный (как на снимке пользователя), радиус 60
	p.set_tool(p.Tool.TERRAIN)
	await frames(3)
	var br: TerraBrush = p.brush
	for pr in [["noise_rough", "Шум крупный"], ["hill", "Холм"], ["crater", "Кратер (штамп)"]]:
		br.apply_preset(TerraPresets.shared().resolved("brushes", pr[0]))
		p._dock.sync_from_brush()
		var dabs := []
		var tiles := []
		var r := await stroke(scr(-60, 0), scr(60, 0), 90, func():
			dabs.append(br.last_dab_us)
			tiles.append(br.last_dab_tiles)
			return 0)
		out("кисть рельефа «%s», радиус %.0f м: ввод %s; кадр %s; отпечаток (C++) %s, тайлов до %d; конец мазка %.1f мс; после мазка кадр %s" % [
			pr[1], br.radius, stats(r["in"]), stats(r["fr"]), stats(dabs), tiles.max() if not tiles.is_empty() else 0,
			r["end"] / 1000.0, stats(r["tail"])])
		_hk_report("«%s»" % pr[1])
		await undo_all()
	# 24.11: эрозия кистью (видео пользователя: «Река» — кольцо отставало и прыгало): мазок по 90 кадрам, отпечатки —
	# в рабочем потоке по очереди; после отпускания — сколько ждать, пока очередь досчитается
	for tl in [[p.Tool.RIVER, "Река"], [p.Tool.ERODE, "Русла"]]:
		p.set_tool(tl[0])
		await frames(3)
		br.radius = 20.0
		var cus := []
		var qs := []
		var r := await stroke(scr(-60, 0), scr(60, 0), 90, func():
			cus.append(br.last_dab_us)
			qs.append(br.erode_queue_size())
			return 0)
		var t_d := Time.get_ticks_msec()
		while (br.erode_busy() or p._ending) and Time.get_ticks_msec() - t_d < 60000:
			await frames(1)
		out("кисть «%s», радиус 20 м: ввод %s; кадр %s; расчёт отпечатка (поток) %s; очередь до %d; досчёт после отпускания %.1f с (вместе с хвостом 40 кадров)" % [
			tl[1], stats(r["in"]), stats(r["fr"]), stats(cus), qs.max() if not qs.is_empty() else 0,
			(Time.get_ticks_msec() - t_d) / 1000.0])
		_hk_report("«%s»" % tl[1])
		await undo_all()
	_unwrap()
	p.set_tool(p.Tool.TERRAIN)
	await frames(3)
	# наведение без мазка (курсор, инспектор)
	var hv := []
	var insp := []
	for i in 60:
		var q := scr(-60 + i * 2, 10)
		var t0 := Time.get_ticks_usec()
		send(mm(q))
		hv.append(Time.get_ticks_usec() - t0)
		var h = t.raycast_local(cam.project_ray_origin(q), cam.project_ray_normal(q), cam.far)
		if h != null:
			var t1 := Time.get_ticks_usec()
			p._dock.show_inspector(t, h)
			insp.append(Time.get_ticks_usec() - t1)
		await frames(1)
	out("кисть рельефа, наведение: ввод %s; из них инспектор полей %s" % [stats(hv), stats(insp)])
	# --- объём (воксели): камера ближе
	if not await ensure():
		return _done()
	cam.global_position = t.to_global(g + Vector3(0, 25, 30))
	cam.look_at(t.to_global(g))
	await frames(60)
	p.set_tool(p.Tool.VOXEL)
	await frames(3)
	var vt = p.voxel_tool
	for rad in [1.5, 4.0]:
		vt.radius = rad
		vt.stat_extend = 0
		vt.stat_new = 0
		vt.stat_sync_us = 0
		TerraVoxelChunk.coll_us_max = 0
		var picks := []
		for i in 60:
			send(mm(scr(-6 + i * 0.2, 0)))
			picks.append(vt.last_pick_us)
			await frames(1)
		var nat := []
		var app := []
		var res := []
		var hole := []
		var dab := []
		var r := await stroke(scr(-6, 0), scr(6, 0), 60, func():
			dab.append(vt.last_dab_us)
			for ch in vt.chunks(t):
				if ch.last_apply_us > 0:
					nat.append(int(ch.last_ms * 1000.0))
					app.append(ch.last_apply_us)
					res.append(ch.last_result_us)
					hole.append(ch.last_hole_us)
					ch.last_apply_us = 0
			return 0)
		var nch: int = vt.chunks(t).size()
		out("объём, копать, радиус %.1f м (кусков %d): наведение (луч) %s; мазок: ввод %s; кадр %s; отпечаток (все куски) %s; кусок: сборка C++ %s, apply_ops %s, разбор результата %s, из него дыра в рельефе %s; конец мазка (коллизия) %.1f мс; после мазка кадр %s" % [
			rad, nch, stats(picks), stats(r["in"]), stats(r["fr"]), stats(dab), stats(nat), stats(app), stats(res), stats(hole),
			r["end"] / 1000.0, stats(r["tail"])])
		# держать на месте (повтор раз в 0,12 с)
		var c0 := scr(0, 0)
		send(mm(c0))
		send(mb(c0, true))
		var hold := []
		for i in 60:
			var tf := Time.get_ticks_usec()
			await frames(1)
			hold.append(Time.get_ticks_usec() - tf)
		send(mb(c0, false))
		out("объём, держать на месте 60 кадров, радиус %.1f: кадр %s" % [rad, stats(hold)])
		var tri := 0
		for ch in vt.chunks(t):
			if ch.mesh_instance and ch.mesh_instance.mesh is ArrayMesh and (ch.mesh_instance.mesh as ArrayMesh).get_surface_count() > 0:
				tri += ((ch.mesh_instance.mesh as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
		out("объём, радиус %.1f, мазок + держать: новых кусков %d, расширений вниз %d, их синхронные пересборки %.0f мс всего; коллизия куска до %.1f мс; треугольников во всех кусках %d" % [
			rad, vt.stat_new, vt.stat_extend, vt.stat_sync_us / 1000.0, TerraVoxelChunk.coll_us_max / 1000.0, tri])
		await idle(30)
	p.set_tool(p.Tool.NONE)
	# цена куска на экране (без кисти): кадр с сетками кусков и без них, без теневых сеток
	var chs: Array = vt.chunks(t)
	out("объём, покой с кусками (%d): кадр %s" % [chs.size(), stats(await idle(60))])
	for ch in chs:
		if ch.shadow_instance:
			ch.shadow_instance.visible = false
	out("объём, покой, куски без теневых сеток: кадр %s" % stats(await idle(60)))
	for ch in chs:
		if ch.mesh_instance:
			ch.mesh_instance.visible = false
	out("объём, покой, куски скрыты: кадр %s" % stats(await idle(60)))
	for ch in chs:
		if ch.mesh_instance:
			ch.mesh_instance.visible = true
		if ch.shadow_instance:
			ch.shadow_instance.visible = true
	await undo_all()
	_done()


var _sleep0 = null
var _lowp0 := true


func _done() -> void:
	if _sleep0 != null:
		EditorInterface.get_editor_settings().set_setting("interface/editor/unfocused_low_processor_mode_sleep_usec", _sleep0)
	OS.low_processor_usage_mode = _lowp0
	out("конец")
	var f := FileAccess.open("user://brush_profile.txt", FileAccess.WRITE)
	if f:
		f.store_string("\n".join(lines) + "\n")
		f.close()
	EditorInterface.get_edited_scene_root().get_tree().quit(0)
