extends Node3D
## Демо TS1/TS2: синтетический мир (генератор, 12 уровней: тайл уровня 0 — 256 м, верхнего — 524 км), подгрузка
## вокруг камеры, плавающее начало, рельеф CDLOD до горизонта (TerraRenderer), коллизия вокруг камеры.
## Клавиши: V — рельеф / отладочный вид тайлов, L — раскраска по уровням LOD, T — бросить шар, Y — бросить ящик
## («машина»), B — кисть в игре (ЛКМ — поднять, Ctrl — опустить, Shift — сгладить, колесо+Ctrl — радиус;
## правки не сохраняются, пока не нажать K), 1–5/F/G — камера (TerraFlyCamera).
## --paint — перед снимком провести тестовый мазок (проверка заливки GPU после правки).
## O — раскраска по полям признаков (по кругу: уклон, экспозиция, …, выкл), P — уровень полей;
## --overlay=<имя поля> --ovlevel=<уровень> — сразу с раскраской.
## Аргументы после «--»: --world=<папка мира> (свой мир, например импорт DEM), --start=x,z (км),
## --alt=<м над землёй>, --look=<наклон°>,<курс°>, --debug (отладочный вид), --lod (раскраска уровней),
## --shot=<файл.png> (дождаться загрузки, снять кадр и выйти).
## TS6: R — влажность (0 / 0.5 / 1), M — качество материала (цвета / текстуры / + анти-тайлинг), N — кисть B красит
## поверхностью (по кругу: рельеф, земля, грязь, …, «авто»-ластик); --wet=0..1, --water=<м>, --quality=0..2,
## --surfdemo — перед снимком покрасить полосы всех поверхностей перед камерой; --material=<id> — все
## поверхности — материал «Лаборатории материалов» (TS6c, тайлы Ванга); --curv=<×Земли> — кривизна планеты
## (0 — плоско, 1 — Земля по умолчанию); --details — грязь и подстилка лаборатории + листья у опушки, камни.
## TS4: X — эрозия 1 км вокруг камеры (фон, K — сохранить), C — раскраска наносов / размыва; --island=<зерно> —
## мир с островом T1 ship-simulator (res://worlds/island_<зерно>, уровень воды 0); --erode — эрозия перед снимком.
## TS6a: поверхности по правилам (зоны и слои, встроенный набор); Z — раскраска по зонам; --nozones — без правил;
## --overlay=zones — сразу с раскраской зон.

const DEFAULT_WORLD := "res://worlds/synthetic"

var world: TerraWorld
var origin: TerraOrigin
var streamer: TerraStreamer
var view: TerraDebugView
var cam: TerraFlyCamera
var renderer: TerraRenderer
var _surf_demo := false
var _island := -1                 ## TS4: --island=<зерно> — мир с островом T1
var _erode_demo := false
var _erosion: TerraErosionJob = null
var _wet := 0.0
var _water := -100000.0
var _quality := 2
var _paint_surface := -1          ## кисть B: −1 — рельеф, иначе id поверхности (63 — ластик)
var collider: TerraCollider
var _debug_view := false
var brush: TerraBrush
var _brush_mode := false
var _painting := false
var _paint_demo := false
var _ov_name := ""
var _ov_level := 1
var _shot := ""
var _shot_frames := 0


func _ready() -> void:
	var path := DEFAULT_WORLD
	# мир, выбранный в панели «Terra» редактора
	if FileAccess.file_exists("user://terra_last_world.txt"):
		var last := FileAccess.get_file_as_string("user://terra_last_world.txt").strip_edges()
		if last != "":
			path = last
	var start := Vector2(0.0, 0.0)
	var alt := 300.0
	var look := Vector2(-12.0, 0.0)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--alt="):
			alt = float(a.trim_prefix("--alt="))
		elif a.begins_with("--look="):
			var l := a.trim_prefix("--look=").split(",")
			look = Vector2(float(l[0]), float(l[1]))
		elif a.begins_with("--shot="):
			_shot = a.trim_prefix("--shot=")
		elif a == "--debug":
			_debug_view = true
		elif a == "--paint":
			_paint_demo = true
		elif a == "--surfdemo":
			_surf_demo = true
		elif a.begins_with("--island="):
			_island = int(a.trim_prefix("--island="))
		elif a == "--erode":
			_erode_demo = true
		elif a.begins_with("--wet="):
			_wet = float(a.trim_prefix("--wet="))
		elif a.begins_with("--water="):
			_water = float(a.trim_prefix("--water="))
		elif a.begins_with("--quality="):
			_quality = int(a.trim_prefix("--quality="))
		elif a.begins_with("--overlay="):
			_ov_name = a.trim_prefix("--overlay=")
		elif a.begins_with("--ovlevel="):
			_ov_level = int(a.trim_prefix("--ovlevel="))
		if a.begins_with("--world="):
			path = a.trim_prefix("--world=")
		elif a.begins_with("--start="):
			var p := a.trim_prefix("--start=").split(",")
			if p.size() == 2:
				start = Vector2(float(p[0]), float(p[1])) * 1000.0
	if _island >= 0:
		if not "--world=" in " ".join(OS.get_cmdline_user_args()):
			path = "res://worlds/island_%d" % _island
		if _water < -10000.0:
			_water = 0.0
	world = TerraWorld.open(path)
	if world == null and _island >= 0:
		world = TerraWorld.create(path, {"name": "island %d" % _island, "spacing": 1.0, "levels": 12,
			"generator": {"type": "island_t1", "seed": _island}})
		start = Vector2(-2500.0, -2500.0)
	if world == null:
		world = TerraWorld.create(path, {"name": "synthetic", "spacing": 1.0, "levels": 12,
			"generator": {"seed": 7}})
	print("Terra demo: world %s (%s), %s" % [path, world.name, TerraNative.describe()])

	origin = TerraOrigin.new()
	origin.name = "Origin"
	add_child(origin)
	origin.set_origin(start.x, 0.0, start.y)

	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	sky.sky_material = ProceduralSkyMaterial.new()
	e.sky = sky
	e.fog_enabled = true
	e.fog_density = 0.00002
	e.fog_aerial_perspective = 0.5
	env.environment = e
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, 30, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 3000.0
	add_child(sun)

	cam = TerraFlyCamera.new()
	cam.name = "Camera"
	cam.far = 400000.0
	cam.near = 0.5
	cam.add_to_group(TerraOrigin.GROUP)
	cam.rotation_degrees = Vector3(look.x, look.y, 0.0)
	add_child(cam)
	var h0 := world.height_at(start.x, start.y, 0, -1, true)
	if is_nan(h0):
		h0 = 0.0
	cam.position = Vector3(0.0, h0 + alt, 0.0)
	origin.follow = cam

	streamer = TerraStreamer.new()
	streamer.name = "Streamer"
	streamer.world = world
	streamer.origin = origin
	streamer.target = cam
	add_child(streamer)

	view = TerraDebugView.new()
	view.name = "DebugView"
	view.origin = origin
	view.streamer = streamer
	add_child(view)

	renderer = TerraRenderer.new()
	renderer.name = "Terrain"
	renderer.world = world
	renderer.origin = origin
	renderer.camera = cam
	renderer.show_lod = "--lod" in OS.get_cmdline_user_args()
	add_child(renderer)
	renderer.wetness = _wet
	renderer.water_level = _water
	renderer.material_quality = _quality
	renderer.planet_radius = 6371000.0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--curv="):
			# кривизна планеты × Земли (0 — плоско)
			var k := float(a.trim_prefix("--curv="))
			renderer.planet_radius = 6371000.0 / k if k > 1e-6 else 0.0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--material="):
			# TS6c: все поверхности — материал лаборатории (тайлы Ванга)
			var lib := TerraSurfaceLibrary.default_library()
			for s in lib.surfaces:
				s.material_id = a.trim_prefix("--material=")
			lib.build()
			renderer.surfaces = lib
			print("material %s: wang layers %d, build %d ms" % [a.trim_prefix("--material="), lib.wang_layers.size(), lib.build_ms])

	if "--details" in OS.get_cmdline_user_args():
		# TS6c: грязь и лесная подстилка из лаборатории + листья и камни слоями деталей (источник — подстилка)
		var dlib := TerraSurfaceLibrary.default_library()
		dlib.surfaces[1].material_id = "mud_natural"
		dlib.surfaces[2].material_id = "forest_litter"
		var dl := TerraDetailLayer.new()
		dl.material_id = "detail_leaves"
		dl.source_surfaces = PackedInt32Array([2])
		dl.reach_m = 6.0
		var ds := TerraDetailLayer.new()
		ds.material_id = "detail_stones"
		ds.base_density = 0.25
		dlib.details = [dl, ds]
		dlib.build()
		renderer.surfaces = dlib
		print("details: %d layers, build %d ms" % [int(dlib.det_params.get("count", 0)), dlib.build_ms])

	collider = TerraCollider.new()
	collider.name = "Collision"
	collider.world = world
	collider.origin = origin
	collider.target = cam
	add_child(collider)
	_apply_view()
	renderer.fields = TerraFields.new(world)
	if _water > -10000.0:
		renderer.fields.set_params({"water_level": _water})
	if not "--nozones" in OS.get_cmdline_user_args():
		renderer.zone_set = TerraZoneSet.default_set()
	if _ov_name != "":
		renderer.set_overlay(_ov_name, _ov_level)
	brush = TerraBrush.new(world)
	brush.radius = 60.0
	brush.strength = 40.0

	cam.height_provider = func(lx: float, lz: float) -> float:
		return world.height_at(origin.world_x(lx), origin.world_z(lz))

	var hud := TerraHUD.new()
	hud.streamer = streamer
	hud.origin = origin
	hud.camera = cam
	hud.view = view
	hud.renderer = renderer
	hud.collider = collider
	var layer := CanvasLayer.new()
	layer.add_child(hud)
	add_child(layer)


func _apply_view() -> void:
	view.visible = _debug_view
	renderer.visible = not _debug_view


func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and not e.echo:
		match (e as InputEventKey).keycode:
			KEY_V:
				_debug_view = not _debug_view
				_apply_view()
			KEY_L:
				renderer.show_lod = not renderer.show_lod
			KEY_T:
				_drop(true)
			KEY_Y:
				_drop(false)
			KEY_B:
				_brush_mode = not _brush_mode
				if not _brush_mode:
					renderer.set_brush_cursor(Vector2.ZERO, -1.0)
			KEY_X:
				_start_erosion()
			KEY_C:
				if renderer.overlay_field == TerraRenderer.OVERLAY_SEDIMENT:
					renderer.set_overlay("")
				else:
					renderer.set_overlay("sediment", 1)
				print("sediment overlay: %s" % (renderer.overlay_field == TerraRenderer.OVERLAY_SEDIMENT))
			KEY_Z:
				if renderer.overlay_field == TerraRenderer.OVERLAY_ZONES:
					renderer.set_overlay("")
				else:
					renderer.set_overlay("zones")
				print("zones overlay: %s" % (renderer.overlay_field == TerraRenderer.OVERLAY_ZONES))
			KEY_R:
				renderer.wetness = 0.5 if renderer.wetness < 0.25 else (1.0 if renderer.wetness < 0.75 else 0.0)
				print("wetness: %.1f" % renderer.wetness)
			KEY_M:
				renderer.material_quality = (renderer.material_quality + 1) % 3
				print("material quality: %d" % renderer.material_quality)
			KEY_N:
				var cnt := renderer.surfaces.count() if renderer.surfaces else 0
				if _paint_surface < 0:
					_paint_surface = 0
				elif _paint_surface == TerraControl.AUTO:
					_paint_surface = -1
				elif _paint_surface + 1 >= cnt:
					_paint_surface = TerraControl.AUTO
				else:
					_paint_surface += 1
				var nm := "рельеф" if _paint_surface < 0 else ("авто (ластик)" if _paint_surface == TerraControl.AUTO
					else renderer.surfaces.surfaces[_paint_surface].name)
				print("brush B paints: %s" % nm)
			KEY_K:
				print("Terra demo: world saved (%s)" % error_string(world.save()))
			KEY_O:
				var i := renderer.overlay_field + 1
				renderer.set_overlay(TerraFields.NAMES[i] if i < TerraFields.F_COUNT else "", renderer.overlay_level)
				print("overlay: %s" % (TerraFields.TITLES[i] if i < TerraFields.F_COUNT else "off"))
			KEY_P:
				renderer.overlay_level = (renderer.overlay_level + 1) % 6
				if renderer.overlay_field >= 0:
					renderer.set_overlay(TerraFields.NAMES[renderer.overlay_field], renderer.overlay_level)
				print("overlay level: %d" % renderer.overlay_level)
	if _brush_mode and e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_painting = mb.pressed
			if mb.pressed:
				if _paint_surface >= 0:
					brush.op = TerraBrush.Op.PAINT
					brush.surface = TerraControl.AUTO if mb.ctrl_pressed else _paint_surface
					brush.strength = 0.5
				else:
					brush.op = TerraBrush.Op.SMOOTH if mb.shift_pressed else TerraBrush.Op.RAISE
					brush.strength = 0.5 if mb.shift_pressed else (-40.0 if mb.ctrl_pressed else 40.0)
				brush.begin_stroke(0, 0)
			else:
				brush.end_stroke()
		elif mb.pressed and mb.ctrl_pressed and mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			brush.radius *= 1.15 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.15


## TS4: эрозия 1 км вокруг камеры на уровне 1 (2 м) в фоне.
func _start_erosion() -> void:
	if _erosion != null and _erosion.state == "running":
		print("erosion: still running %d%%" % roundi(_erosion.progress * 100.0))
		return
	_erosion = TerraErosionJob.new(world)
	_erosion.level = 1
	_erosion.cx = origin.world_x(cam.global_position.x)
	_erosion.cz = origin.world_z(cam.global_position.z)
	_erosion.size = 1024.0
	_erosion.iterations = 400
	_erosion.params["sea_level"] = _water if _water > -10000.0 else -1.0e9
	if _erosion.start():
		print("erosion: started at (%.0f, %.0f)" % [_erosion.cx, _erosion.cz])


## Бросить шар (1 м) или ящик 4×1.5×2 м («машина») перед камерой — проверка коллизии.
func _drop(ball: bool) -> void:
	var b := RigidBody3D.new()
	var cs := CollisionShape3D.new()
	var mi := MeshInstance3D.new()
	if ball:
		var sh := SphereShape3D.new()
		sh.radius = 1.0
		cs.shape = sh
		var m := SphereMesh.new()
		m.radius = 1.0
		m.height = 2.0
		mi.mesh = m
	else:
		var sh := BoxShape3D.new()
		sh.size = Vector3(4, 1.5, 2)
		cs.shape = sh
		var m := BoxMesh.new()
		m.size = sh.size
		mi.mesh = m
		b.mass = 1500.0
	b.add_child(cs)
	b.add_child(mi)
	b.add_to_group(TerraOrigin.GROUP)
	add_child(b)
	b.global_position = cam.global_position - cam.global_transform.basis.z * 12.0


func _brush_tick(delta: float) -> void:
	if not _brush_mode:
		return
	var mp := get_viewport().get_mouse_position()
	var from := cam.project_ray_origin(mp)
	var dir := cam.project_ray_normal(mp)
	var hit := world.raycast(origin.world_x(from.x), origin.world_y(from.y), origin.world_z(from.z), dir, cam.far)
	if hit.is_empty():
		renderer.set_brush_cursor(Vector2.ZERO, -1.0)
		return
	renderer.set_brush_cursor(Vector2(origin.local_x(hit[0]), origin.local_z(hit[2])), brush.radius)
	if _painting:
		if brush.op == TerraBrush.Op.PAINT:
			brush.stroke_to(hit[0], hit[2], delta)
		else:
			brush.dab(hit[0], hit[2], delta)


func _process(delta: float) -> void:
	_brush_tick(delta)
	if _erosion != null and _erosion.state == "running" and _erosion.poll():
		print("erosion: %s in %.1f s" % [_erosion.state, _erosion.elapsed_ms / 1000.0])
	if _erode_demo and _shot_frames == 40:
		_start_erosion()
	if _paint_demo and _shot_frames == 60:
		# тестовый мазок: гряда 1 км перед камерой
		var b := TerraBrush.new(world)
		b.radius = 120.0
		b.strength = 50.0
		for i in 20:
			var t := float(i) / 19.0
			var lp := cam.global_position - cam.global_transform.basis.z * (600.0 + 400.0 * t) + cam.global_transform.basis.x * (t - 0.5) * 800.0
			b.dab(origin.world_x(lp.x), origin.world_z(lp.z), 1.0)
		print("paint: %d tiles, last dab %.1f ms" % [b.last_dab_tiles, b.last_dab_us / 1000.0])
	if "--details" in OS.get_cmdline_user_args() and _shot_frames == 60:
		# опушка перед камерой: слева грязь, справа лесная подстилка (листья должны лечь и на грязь у края)
		var b := TerraBrush.new(world)
		b.op = TerraBrush.Op.PAINT
		b.strength = 1.0
		b.hardness = 0.8
		b.edge_noise = 0.5
		b.noise_freq = 0.3
		var fw := -cam.global_transform.basis.z
		fw.y = 0.0
		fw = fw.normalized()
		var rt := fw.cross(Vector3.UP)
		for pass_i in 2:
			b.surface = 1 if pass_i == 0 else 2
			b.radius = 5.0
			for k in 6:
				for m in 3:
					var side := -1.0 if pass_i == 0 else 1.0
					var lp := cam.global_position + fw * (2.0 + k * 3.0) + rt * side * (2.5 + m * 3.5)
					b.dab(origin.world_x(lp.x), origin.world_z(lp.z), 1.0)
		print("detail demo painted")
	if _surf_demo and _shot_frames == 60:
		# полосы поверхностей веером перед камерой (30…140 м), рваные края
		var b := TerraBrush.new(world)
		b.op = TerraBrush.Op.PAINT
		b.strength = 1.0
		b.hardness = 0.4
		b.edge_noise = 0.6
		b.noise_freq = 0.08
		var cnt := renderer.surfaces.count()
		for s in cnt:
			b.surface = s
			b.radius = 9.0
			var ang := (float(s) / (cnt - 1) - 0.5) * 1.6
			for k in 8:
				var d := 30.0 + k * 14.0
				var fw := -cam.global_transform.basis.z
				fw.y = 0.0
				fw = fw.normalized().rotated(Vector3.UP, ang)
				var lp := cam.global_position + fw * d
				b.dab(origin.world_x(lp.x), origin.world_z(lp.z), 0.1)
		print("surfdemo: %d surfaces painted" % cnt)
	if _shot == "":
		return
	_shot_frames += 1
	var ready := streamer.coverage() >= 1.0 and streamer.pending_count() == 0 and view._jobs.is_empty() \
			and view._done.is_empty() and (renderer.overlay_field < 0 or renderer.overlay.valid_mask(renderer.overlay_level) == 511) \
			and (renderer.rules == null or renderer.rules.valid_mask(renderer.zones.min_level()) == 511) \
			and (_erosion == null or _erosion.state != "running")
	if _shot_frames % 100 == 0:
		print("shot: waiting, frame %d, coverage %.2f, pending %d, meshes %d" % [_shot_frames, streamer.coverage(),
			streamer.pending_count(), view.entry_count()])
	if (ready and _shot_frames > (90 if _surf_demo or _paint_demo else 30)) or _shot_frames > 1500:
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		img.save_png(_shot)
		print("shot: %s (%d frames, tiles %d)" % [_shot, _shot_frames, streamer.owned_count()])
		get_tree().quit()
		_shot = ""
