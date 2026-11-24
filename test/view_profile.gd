extends RefCounted
## 24.11: цена вида 3D редактора по частям (жалоба: «2 ГБ видеопамяти и до 10 fps — усложняет работу»). Запуск —
## view_bench.bat (TERRA_VIEWPROF=1 godot --editor, сцена TERRA_VIEWPROF_SCENE, по умолчанию стенд stand/menu.tscn).
## Вид — как его оставил пользователь (камера редактора). Фазы по 2,5 с: GPU вида (измеренное время), кадр, вызовы,
## треугольники; каждая фаза — одно облегчение, потом всё вместе; после фазы — как было. Видеопамять — по текстурам
## (RenderingServer.texture_debug_usage), крупнейшие и суммы по папкам. Отчёт — user://view_profile.txt.

var p
var lines := PackedStringArray()
var vp: SubViewport
var root: Node
var t: TerraTerrain


func out(s: String) -> void:
	print("VIEWPROF ", s)
	lines.append(s)
	var f := FileAccess.open("user://view_profile.txt", FileAccess.WRITE)
	if f:
		f.store_string("\n".join(lines) + "\n")
		f.close()


func frames(n: int) -> void:
	for i in n:
		await Engine.get_main_loop().process_frame


func wait_ms(ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < ms:
		await Engine.get_main_loop().process_frame


func measure(ms: int) -> Dictionary:
	await wait_ms(700)
	var g := []
	var fr := []
	var dc := 0
	var pr := 0
	var t0 := Time.get_ticks_msec()
	var last := Time.get_ticks_usec()
	while Time.get_ticks_msec() - t0 < ms:
		# вид должен перерисовываться каждый кадр
		if t != null and t.renderer != null:
			t.renderer.material.set_shader_parameter("perf_tick", float(Engine.get_process_frames() % 1000))
		await Engine.get_main_loop().process_frame
		var now := Time.get_ticks_usec()
		fr.append((now - last) / 1000.0)
		last = now
		g.append(RenderingServer.viewport_get_measured_render_time_gpu(vp.get_viewport_rid()))
		dc = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
		pr = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
	g.sort()
	fr.sort()
	return {"gpu": g[g.size() / 2] if not g.is_empty() else 0.0, "frame": fr[fr.size() / 2] if not fr.is_empty() else 0.0,
		"draws": dc, "prims": pr, "vram": Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0}


func phase(name: String, apply: Callable, restore: Callable) -> void:
	# 24.11: база меряется прямо перед фазой — нагрев ноутбука за прогон (GPU +10…15 мс) не путается с эффектом фазы
	var b := await measure(1500)
	apply.call()
	var r := await measure(1500)
	restore.call()
	out("%-34s GPU %6.1f мс (база %5.1f, Δ %+5.1f) · кадр %6.1f мс · вызовов %5d · треуг. %6.0f тыс. · видеопамять %5.0f МБ" % [
		name, r["gpu"], b["gpu"], r["gpu"] - b["gpu"], r["frame"], r["draws"], r["prims"] / 1000.0, r["vram"]])
	await frames(10)


## Видеопамять текстур: из RenderingServer.texture_debug_usage, если движок его даёт, иначе — оценка по текстурам
## материалов сцены (узлы, рельеф, небо окружения): ширина × высота × слои × байт на точку × 4/3 (мип-карты).
func vram_report() -> void:
	out("видеопамять: всего %.0f МБ, текстуры %.0f МБ, буферы %.0f МБ (Performance)" % [
		Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0,
		Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0,
		Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / 1048576.0])
	var tex := {}                     ## RID → [байт, описание, владелец]
	var mats := []                    ## [материал, владелец]
	for n in root.find_children("*", "", true, false) + [root]:
		if n is GeometryInstance3D:
			var gi := n as GeometryInstance3D
			if gi.material_override:
				mats.append([gi.material_override, n.name])
			if gi.material_overlay:
				mats.append([gi.material_overlay, n.name])
			if n is MeshInstance3D and (n as MeshInstance3D).mesh:
				var m: Mesh = (n as MeshInstance3D).mesh
				for si in m.get_surface_count():
					var sm := m.surface_get_material(si)
					if sm:
						mats.append([sm, n.name])
		elif n is WorldEnvironment and (n as WorldEnvironment).environment and (n as WorldEnvironment).environment.sky:
			mats.append([(n as WorldEnvironment).environment.sky.sky_material, n.name + " (небо)"])
	if t != null and t.renderer != null:
		mats.append([t.renderer.material, "рельеф"])
		if t.renderer.get("shadow_material"):
			mats.append([t.renderer.shadow_material, "рельеф (тень)"])
	var seen := {}
	for e in mats:
		var mat: Material = e[0]
		if mat == null or seen.has(mat):
			continue
		seen[mat] = true
		var props := []
		if mat is ShaderMaterial and (mat as ShaderMaterial).shader:
			for u in (mat as ShaderMaterial).shader.get_shader_uniform_list():
				props.append((mat as ShaderMaterial).get_shader_parameter(u["name"]))
		else:
			for pr in mat.get_property_list():
				if str(pr["name"]).ends_with("_texture"):
					props.append(mat.get(pr["name"]))
		for v in props:
			if v is Texture and not tex.has((v as Texture).get_rid()):
				tex[(v as Texture).get_rid()] = [_tex_bytes(v), _tex_desc(v), e[1]]
	var arr := tex.values()
	arr.sort_custom(func(a, b): return a[0] > b[0])
	var total := 0
	var by := {}
	for e in arr:
		total += int(e[0])
		by[e[2]] = int(by.get(e[2], 0)) + int(e[0])
	out("текстуры материалов сцены (оценка): %.0f МБ, %d шт." % [total / 1048576.0, arr.size()])
	var ks := by.keys()
	ks.sort_custom(func(a, b): return by[a] > by[b])
	for i in mini(12, ks.size()):
		out("  владелец %s: %.0f МБ" % [ks[i], by[ks[i]] / 1048576.0])
	for i in mini(25, arr.size()):
		out("  %6.1f МБ  %s  (%s)" % [arr[i][0] / 1048576.0, arr[i][1], arr[i][2]])


static func _bpp(fmt: int) -> float:
	match fmt:
		Image.FORMAT_L8, Image.FORMAT_R8:
			return 1.0
		Image.FORMAT_LA8, Image.FORMAT_RG8, Image.FORMAT_RH:
			return 2.0
		Image.FORMAT_RGB8:
			return 4.0
		Image.FORMAT_RF, Image.FORMAT_RGH:
			return 4.0
		Image.FORMAT_RGBAH, Image.FORMAT_RGF:
			return 8.0
		Image.FORMAT_RGBAF:
			return 16.0
		Image.FORMAT_DXT1, Image.FORMAT_RGTC_R:
			return 0.5
		Image.FORMAT_DXT3, Image.FORMAT_DXT5, Image.FORMAT_RGTC_RG, Image.FORMAT_BPTC_RGBA:
			return 1.0
	return 4.0


static func _tex_bytes(v: Texture) -> int:
	var w := 0
	var h := 0
	var d := 1
	var fmt := -1
	var mip := true
	if v is Texture2D:
		w = (v as Texture2D).get_width()
		h = (v as Texture2D).get_height()
	if v is ImageTexture and (v as ImageTexture).get_format() >= 0:
		fmt = (v as ImageTexture).get_format()
	if v is TextureLayered:
		w = (v as TextureLayered).get_width()
		h = (v as TextureLayered).get_height()
		d = (v as TextureLayered).get_layers()
		fmt = (v as TextureLayered).get_format()
		mip = (v as TextureLayered).has_mipmaps()
	elif v is Texture3D:
		w = (v as Texture3D).get_width()
		h = (v as Texture3D).get_height()
		d = (v as Texture3D).get_depth()
		fmt = (v as Texture3D).get_format()
		mip = (v as Texture3D).has_mipmaps()
	return int(w * h * d * (_bpp(fmt) if fmt >= 0 else 4.0) * (1.333 if mip else 1.0))


static func _tex_desc(v: Texture) -> String:
	var p := v.resource_path if v.resource_path != "" else v.resource_name
	var sz := ""
	if v is TextureLayered:
		sz = "%dx%dx%d слоёв" % [(v as TextureLayered).get_width(), (v as TextureLayered).get_height(), (v as TextureLayered).get_layers()]
	elif v is Texture3D:
		sz = "%dx%dx%d (3D)" % [(v as Texture3D).get_width(), (v as Texture3D).get_height(), (v as Texture3D).get_depth()]
	elif v is Texture2D:
		sz = "%dx%d" % [(v as Texture2D).get_width(), (v as Texture2D).get_height()]
	return "%s %s %s" % [v.get_class(), sz, p]


func run(plugin) -> void:
	p = plugin
	out("старт %s" % Time.get_datetime_string_from_system())
	var es := EditorInterface.get_editor_settings()
	var sleep0 = es.get_setting("interface/editor/unfocused_low_processor_mode_sleep_usec")
	es.set_setting("interface/editor/unfocused_low_processor_mode_sleep_usec", 0)
	var lowp0 := OS.low_processor_usage_mode
	OS.low_processor_usage_mode = false
	await frames(120)
	var sc := OS.get_environment("TERRA_VIEWPROF_SCENE")
	if sc == "":
		sc = "res://stand/menu.tscn"
	var t_open := Time.get_ticks_msec()
	var t_try := -10000
	while Time.get_ticks_msec() - t_open < 60000:
		var r0 := EditorInterface.get_edited_scene_root()
		if r0 != null and r0.scene_file_path == sc:
			break
		if Time.get_ticks_msec() - t_try > 2000:
			t_try = Time.get_ticks_msec()
			EditorInterface.open_scene_from_path(sc)
		await frames(5)
	EditorInterface.set_main_screen_editor("3D")
	root = EditorInterface.get_edited_scene_root()
	var ts := root.find_children("*", "TerraTerrain", true, false) if root != null else []
	t = ts[0] if not ts.is_empty() else null
	vp = EditorInterface.get_editor_viewport_3d(0)
	RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
	out("сцена %s, вид %s, %s" % [sc, str(vp.size), RenderingServer.get_video_adapter_name()])
	var win := EditorInterface.get_base_control().get_window()
	var dock: Control = p._dock
	out("окно редактора %s (экран %s), база редактора %s мин. %s; панель Terra %s мин. %s (шапка %s, низ %s)" % [
		str(win.size), str(DisplayServer.screen_get_size(win.current_screen)), str(EditorInterface.get_base_control().size),
		str(EditorInterface.get_base_control().get_combined_minimum_size()), str(dock.size), str(dock.get_combined_minimum_size()),
		str(dock._header.get_combined_minimum_size()), str(dock._footer.get_combined_minimum_size())])
	out("простой вид: %s (атласы ≤ %d), масштаб 3D вида %.2f, масштаб редактора %.2f" % [TerraSurfaceLibrary.editor_cap > 0,
		TerraSurfaceLibrary.editor_cap, vp.scaling_3d_scale, EditorInterface.get_editor_scale()])
	# кто растягивает панель/вид за пределы окна: предки с размером и минимумом
	for pair in [["панель Terra", dock], ["вид 3D", vp.get_parent()]]:
		out("предки: %s" % pair[0])
		var n: Node = pair[1]
		var depth := 0
		while n != null and n is Control and depth < 14:
			var c := n as Control
			var big := ""
			var bh := 0.0
			for ch in c.get_children():
				if ch is Control and (ch as Control).visible and (ch as Control).get_combined_minimum_size().y > bh:
					bh = (ch as Control).get_combined_minimum_size().y
					big = "%s/%s" % [ch.get_class(), ch.name]
			out("  %s/%s размер %s мин. %s; выше всех по мин. ребёнок %s (%.0f)" % [c.get_class(), c.name, str(c.size),
				str(c.get_combined_minimum_size()), big, bh])
			n = n.get_parent()
			depth += 1
	# стопка вкладок панели: все вкладки (и скрытые) и спуск по самому большому минимуму до листа
	var slot: Node = dock.get_parent().get_parent() if dock.get_parent() != null else null
	if slot is Control:
		out("вкладки %s:" % slot.name)
		for ch in slot.get_children():
			if ch is Control:
				out("  %s/%s видна %s мин. %s" % [ch.get_class(), ch.name, (ch as Control).visible, str((ch as Control).get_combined_minimum_size())])
		for axis in [1, 0]:
			out("спуск по мин. %s:" % ("высоте" if axis == 1 else "ширине"))
			var cur: Control = slot
			for d in 40:
				var best: Control = null
				var bv := -1.0
				for ch in cur.get_children():
					if ch is Control and not (ch as Control).top_level:
						var v: float = (ch as Control).get_combined_minimum_size()[axis]
						if v > bv:
							bv = v
							best = ch
				if best == null:
					break
				var extra := ""
				if best is Label or best is Button or best is LineEdit:
					extra = " текст «%s»" % str(best.get("text")).substr(0, 60)
				out("  %s%s/%s мин. %s размер %s%s" % ["  ".repeat(mini(d, 10)), best.get_class(), best.name,
					str(best.get_combined_minimum_size()), str(best.size), extra])
				cur = best
	await wait_ms(8000)                # сцена, лес, небо, материалы — догрузиться
	vram_report()
	var perf = p._dock.perf_ui if p._dock != null else null
	out("масштаб 3D вида после загрузки %.2f (цель «Простого вида» %.2f)" % [vp.scaling_3d_scale,
		perf.view_scale(vp) if perf != null else -1.0])
	# 24.11: простой в обычном режиме редактора (экономия ЦП включена): сколько кадров вид рисует сам, без мыши
	OS.low_processor_usage_mode = lowp0
	es.set_setting("interface/editor/unfocused_low_processor_mode_sleep_usec", sleep0)
	await frames(30)
	var fd0 := Engine.get_frames_drawn()
	var it0 := Engine.get_process_frames()
	var tq := Time.get_ticks_msec()
	await wait_ms(4000)
	var sec := (Time.get_ticks_msec() - tq) / 1000.0
	out("простой (экономия ЦП %s): нарисовано %.1f кадр/с, итераций %.1f/с" % [lowp0,
		(Engine.get_frames_drawn() - fd0) / sec, (Engine.get_process_frames() - it0) / sec])
	var timed := []
	for n in root.find_children("*", "GeometryInstance3D", true, false):
		var ms := []
		var gi := n as GeometryInstance3D
		ms.append(gi.material_override)
		if gi is MeshInstance3D and (gi as MeshInstance3D).mesh != null:
			for i in (gi as MeshInstance3D).mesh.get_surface_count():
				ms.append((gi as MeshInstance3D).get_active_material(i))
		for m in ms:
			if m is ShaderMaterial and (m as ShaderMaterial).shader != null and _uses_time((m as ShaderMaterial).shader.code):
				var nm := "%s (%s)" % [n.name, (m as ShaderMaterial).shader.resource_path.get_file()]
				if not nm in timed:
					timed.append(nm)
	out("шейдеры с TIME (вид редактора перерисовывается сам): %s" % (", ".join(timed.slice(0, 20)) if not timed.is_empty() else "нет"))
	# 24.11: кто будит вид в простое — по очереди выключаем обработку узлов верхнего уровня сцены и панелей Terra
	var cands := []
	for ch in root.get_children():
		cands.append([str(ch.name), [ch]])
	var docks := []
	for d in [p._dock]:
		if d != null:
			docks.append(d)
	cands.append(["панель Terra", docks])
	cands.append(["вся сцена", root.get_children()])
	for c in cands:
		var saved := []
		for n in c[1]:
			saved.append([n, n.process_mode])
			n.process_mode = Node.PROCESS_MODE_DISABLED
		await frames(20)
		var a0 := Engine.get_frames_drawn()
		var ta := Time.get_ticks_msec()
		await wait_ms(2000)
		var rate := (Engine.get_frames_drawn() - a0) / ((Time.get_ticks_msec() - ta) / 1000.0)
		for sv in saved:
			sv[0].process_mode = sv[1]
		out("  простой без обработки «%s»: %.1f кадр/с" % [c[0], rate])
	OS.low_processor_usage_mode = false
	es.set_setting("interface/editor/unfocused_low_processor_mode_sleep_usec", 0)
	if perf != null:
		perf.scale_hold = true
	var env: Environment = null
	var wes := root.find_children("*", "WorldEnvironment", true, false)
	if not wes.is_empty():
		env = (wes[0] as WorldEnvironment).environment
	if env == null and t != null and t.get_viewport() != null and t.get_viewport().world_3d != null:
		env = t.get_viewport().world_3d.environment
	var sky: Node = root.find_children("*", "TerraSky", true, false).front() if not root.find_children("*", "TerraSky", true, false).is_empty() else null
	var ocean: Node = root.find_children("*", "TerraOcean", true, false).front() if not root.find_children("*", "TerraOcean", true, false).is_empty() else null
	var forest: Node3D = root.find_children("*", "TerraForest", true, false).front() if not root.find_children("*", "TerraForest", true, false).is_empty() else null
	var vox := root.find_children("*", "TerraVoxelChunk", true, false)
	var suns := root.find_children("*", "DirectionalLight3D", true, false)
	out("узлы: небо %s, океан %s, лес %s, кусков %d, солнц %d, окружение %s" % [sky != null, ocean != null, forest != null,
		vox.size(), suns.size(), env != null])
	await phase("как есть", func(): pass, func(): pass)
	if sky != null:
		var q0 = sky.get("quality")
		await phase("небо: качество 0", func(): sky.set("quality", 0), func(): sky.set("quality", q0))
		var e0 = sky.get("editor_preview")
		await phase("небо: без предпросмотра", func(): sky.set("editor_preview", false), func(): sky.set("editor_preview", e0))
	if ocean != null:
		var oq = ocean.get("quality")
		await phase("океан: качество 0", func(): ocean.set("quality", 0), func(): ocean.set("quality", oq))
		var of = ocean.get("editor_flat")
		if of != null:
			out("океан: ровный в редакторе %s" % of)
			await phase("океан: волны (FFT)" if of else "океан: ровный", func(): ocean.set("editor_flat", not of),
				func(): ocean.set("editor_flat", of))
		var oe = ocean.get("editor_preview")
		await phase("океан: без предпросмотра", func(): ocean.set("editor_preview", false), func(): ocean.set("editor_preview", oe))
	if forest != null:
		await phase("лес скрыт", func(): forest.visible = false, func(): forest.visible = true)
	if not vox.is_empty():
		await phase("куски скрыты", func():
			for c in vox:
				(c as Node3D).visible = false, func():
			for c in vox:
				(c as Node3D).visible = true)
	if t != null and t.renderer != null:
		var cs0: bool = t.renderer.cast_shadows
		await phase("рельеф: без своей тени", func(): t.renderer.cast_shadows = false, func(): t.renderer.cast_shadows = cs0)
		await phase("рельеф: лёгкий материал", func(): t.renderer.force_light = true, func(): t.renderer.force_light = false)
		var mq0 := t.material_quality
		await phase("рельеф: качество 0", func(): t.material_quality = 0, func(): t.material_quality = mq0)
	if not suns.is_empty():
		var sh := {}
		for s in suns:
			sh[s] = (s as DirectionalLight3D).shadow_enabled
		await phase("солнце: без теней", func():
			for s in suns:
				(s as DirectionalLight3D).shadow_enabled = false, func():
			for s in suns:
				(s as DirectionalLight3D).shadow_enabled = sh[s])
	if env != null:
		var keys := ["ssao_enabled", "ssil_enabled", "ssr_enabled", "sdfgi_enabled", "glow_enabled", "volumetric_fog_enabled", "fog_enabled"]
		var ev := {}
		for k in keys:
			ev[k] = env.get(k)
		out("окружение: " + ", ".join(keys.map(func(k): return "%s=%s" % [k, str(ev[k])])))
		await phase("окружение: без эффектов", func():
			for k in keys:
				env.set(k, false), func():
			for k in keys:
				env.set(k, ev[k]))
	var sc0 := vp.scaling_3d_scale
	await phase("вид: половина разрешения", func(): vp.scaling_3d_scale = 0.5, func(): vp.scaling_3d_scale = sc0)
	es.set_setting("interface/editor/unfocused_low_processor_mode_sleep_usec", sleep0)
	OS.low_processor_usage_mode = lowp0
	if perf != null:
		perf.scale_hold = false
	out("конец")
	EditorInterface.get_edited_scene_root().get_tree().quit(0)


## TIME в коде шейдера (без комментариев //).
func _uses_time(code: String) -> bool:
	for l in code.split("\n"):
		var c := l.get_slice("//", 0)
		var rx := RegEx.create_from_string("\\bTIME\\b")
		if rx.search(c) != null:
			return true
	return false
