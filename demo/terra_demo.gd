extends Node3D
## Стенд рельефа Terra (T1): узел TerraTerrain, свободная камера, солнце и небо.
## ПКМ — взгляд, WASD / Q E — полёт, 1..5 — скорость, F — автопилот, G — держать высоту;
## L — уровни LOD, T / Y — бросить шар / ящик, O — следующее поле признака поверх, K — сохранить мир.
##
## Переменные окружения (кадры и проверки без участия человека):
##   TERRA_WORLD=<путь>     мир (по умолчанию user://terra_worlds/synthetic; нет — создаётся генератором)
##   TERRA_ISLAND=<зерно>   мир с островом T1 (user://terra_worlds/island_<зерно>)
##   TERRA_START=x,z        начало, км;  TERRA_ALT=<м> высота над землёй;  TERRA_LOOK=pitch,yaw (градусы)
##   TERRA_LOD=1            раскраска уровней;  TERRA_FIELD=<имя поля>  раскраска поля (TerraFields.NAMES)
##   TERRA_FIELD_LEVEL=<n>  уровень, на котором считается поле (по умолчанию 1)
##   TERRA_WAIT=<с>         ждать подгрузку тайлов не дольше (60 с);  TERRA_SHOT=<файл.png> снять кадр и выйти
##   TERRA_SHADOWS=0        без теней солнца;  TERRA_SHADOW_DIST=<м> дальность теней (3000, как в старом стенде;
##                          при 400 на lavapipe — ряды точек ложной тени по краям узлов прокси)
##   TERRA_DROP=1           бросить шар и ящик и напечатать, где они легли (коллизия)
##   TERRA_VOLUME=1         V3: правка объёмом перед кадром — насыпать глыбу, пробить в ней тоннель фигурой (цилиндр),
##                          траншея «копать»; TERRA_VOLUME_VIEW=mouth — камера у входа в тоннель, inside — внутри
##   TERRA_STATE=wet,puddles,rain,snow,ice,dry   состояния земли, числа 0…1
##   TERRA_WEATHER=<сценарий>,<день года>,<час>,<ч вперёд>   узел «Погода»: сценарий от этого дня и часа, показать
##                          через столько часов (climate,15,12 — середина января, погода по сезону)
##   TERRA_SEA=<м>          уровень моря: ниже него земля просто мокрая
##   TERRA_RULES=1          слои сами: мох — основной, грязь на склонах (мир не сохраняется)
##   TERRA_LAYER=<путь>     основной слой — этот проект материала, 1 — «Грязь» из библиотеки (мир не сохраняется)

var terrain: TerraTerrain
var cam: TerraFlyCamera
var _field := -1


func _env(k: String, d: String = "") -> String:
	return OS.get_environment(k) if OS.has_environment(k) else d


func _ready() -> void:
	var path := _env("TERRA_WORLD", "user://terra_worlds/synthetic")
	var start := Vector2.ZERO
	if _env("TERRA_ISLAND") != "":
		var seed := int(_env("TERRA_ISLAND"))
		path = "user://terra_worlds/island_%d" % seed
		if TerraWorld.open(path) == null:
			TerraWorld.create(path, {"name": "island %d" % seed, "spacing": 1.0, "levels": 12,
				"generator": {"type": "island_t1", "seed": seed}})
		start = Vector2(-2500.0, -2500.0)
	if _env("TERRA_START") != "":
		var p := _env("TERRA_START").split(",")
		start = Vector2(float(p[0]), float(p[1])) * 1000.0
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	sky.sky_material = ProceduralSkyMaterial.new()
	e.sky = sky
	e.tonemap_mode = Environment.TONE_MAPPER_ACES
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.fog_enabled = true
	e.fog_density = 0.00004
	e.fog_aerial_perspective = 0.6
	var we := WorldEnvironment.new()
	we.environment = e
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35.0, -40.0, 0.0)
	sun.shadow_enabled = _env("TERRA_SHADOWS", "1") == "1"
	sun.directional_shadow_max_distance = float(_env("TERRA_SHADOW_DIST", "3000"))
	add_child(sun)
	terrain = TerraTerrain.new()
	terrain.world_path = path
	terrain.show_lod = _env("TERRA_LOD") == "1"
	add_child(terrain)
	terrain.origin.set_origin(start.x, 0.0, start.y)
	cam = TerraFlyCamera.new()
	cam.far = 200000.0
	cam.near = 0.2
	var look := _env("TERRA_LOOK", "-12,0").split(",")
	cam.rotation_degrees = Vector3(float(look[0]), float(look[1]), 0.0)
	add_child(cam)
	cam.height_provider = func(x: float, z: float) -> float: return terrain.height_local(x, z)
	var alt := float(_env("TERRA_ALT", "300"))
	var g := terrain.height_local(0.0, 0.0, 0, -1, true)
	cam.position = Vector3(0.0, (g if not is_nan(g) else 0.0) + alt, 0.0)
	cam.make_current()
	print("Terra demo: world %s (%s), %s" % [path, terrain.world.name, TerraNative.describe()])
	if _env("TERRA_STATE") != "":
		var st := _env("TERRA_STATE").split_floats(",")
		st.resize(6)
		terrain.wetness = st[0]
		terrain.puddles = st[1]
		terrain.rain = st[2]
		terrain.snow = st[3]
		terrain.ice = st[4]
		terrain.dry = st[5]
	if _env("TERRA_SEA") != "":
		terrain.water_level = float(_env("TERRA_SEA"))
	if _env("TERRA_WEATHER") != "":
		var a := _env("TERRA_WEATHER").split(",")
		var w := TerraWeather.new()
		w.scenario = a[0]
		w.day_of_year = int(a[1]) if a.size() > 1 else 110
		w.time_of_day = float(a[2]) if a.size() > 2 else 13.0
		w.preview_offset = float(a[3]) if a.size() > 3 else 0.0
		add_child(w)
		var s := w.state
		print("TERRA_WEATHER день %d, %s: %.1f °C, %s; мокро %.2f, лужи %.2f, сухо %.2f, лёд %.2f, снег %.2f" % [
			WeatherClock.day_of_year(w.display_time()), WeatherClock.hhmm(w.display_time()), s["temp"], TerraWeather.precip_text(s), s["wetness"], s["puddle"], s["dry"], s["ice"], s["snow"]])
	if _env("TERRA_LAYER") != "":
		if _env("TERRA_LAYER") == "1":
			terrain.layers.ensure_default()
		else:
			terrain.layers.set_base(terrain.layers.add(_env("TERRA_LAYER")))
	if _env("TERRA_RULES") == "1":
		_rules_demo()
	if _env("TERRA_FIELD") != "":
		terrain.field_level = int(_env("TERRA_FIELD_LEVEL", "1"))
		terrain.debug_field = TerraFields.index_of(_env("TERRA_FIELD")) + 1
	if _env("TERRA_SHOT") != "" or _env("TERRA_DROP") != "":
		_run_checks()


## M5: материалы набора «Мох» — в папку данных, слои с правилами по уклону и высоте.
func _rules_demo() -> void:
	var dir := "user://terra_demo_materials"
	DirAccess.make_dir_recursive_absolute(dir)
	var at := {}
	for pr: Dictionary in JSON.parse_string(FileAccess.get_file_as_string("res://addons/blueprints/material/packs/moss.json")):
		var bp: Dictionary = pr["blueprint"]
		bp["name"] = pr["name"]
		at[pr["name"]] = dir.path_join(BpGlsl.ident(str(bp.get("id", pr["name"]))) + ".json")
		var f := FileAccess.open(at[pr["name"]], FileAccess.WRITE)
		f.store_string(BpSchema.stringify(bp, " "))
	var ls := terrain.layers
	ls.set_base(ls.add(at["Moss carpet"], "moss"))
	var mud := ls.add(at["Mud"], "mud")
	ls.set_rule(mud, {"on": true, "edge": 0.8, "scale": 15.0, "when": [{"field": "slope", "min": 14.0, "max": null, "soft": 8.0}]})


func _run_checks() -> void:
	# ждать, пока стример загрузит все нужные тайлы (не дольше TERRA_WAIT), и ещё секунду — поля и тени
	var t0 := Time.get_ticks_msec()
	var st := terrain.streamer
	var calm := 0
	while Time.get_ticks_msec() - t0 < float(_env("TERRA_WAIT", "60")) * 1000.0:
		await get_tree().process_frame
		calm = calm + 1 if st.jobs_done > 0 and st.pending_count() == 0 else 0
		if calm >= 30:
			break
	print("TERRA_STREAM %d tiles in %.1f s" % [terrain.world.cached_keys().size(), (Time.get_ticks_msec() - t0) / 1000.0])
	var lb := terrain.renderer.layer_bake
	t0 = Time.get_ticks_msec()
	while lb != null and lb.busy and Time.get_ticks_msec() - t0 < 180000:
		await get_tree().process_frame
	if lb != null and lb.albedo_h != null:
		print("TERRA_LAYERS %d, baked %d in %.1f s, problems %s" % [lb.tiles.size(), lb.bakes, (Time.get_ticks_msec() - t0) / 1000.0, lb.problems])
	t0 = Time.get_ticks_msec()
	var ru := terrain.renderer.rules
	if ru != null and ru.active:
		var still := 0
		while still < 20 and Time.get_ticks_msec() - t0 < 180000:
			await get_tree().process_frame
			still = 0 if ru.busy() else still + 1
		print("TERRA_RULES %d tiles in %.1f s, last tile %.0f ms, fields %d blocks" % [ru.computed_tiles,
			(Time.get_ticks_msec() - t0) / 1000.0, ru.last_tile_ms, ru.fields.computed_blocks])
	t0 = Time.get_ticks_msec()
	if terrain.debug_field > 0:
		var f := terrain.renderer.fields
		while Time.get_ticks_msec() - t0 < float(_env("TERRA_WAIT", "60")) * 2000.0:
			await get_tree().process_frame
			if f.computed_blocks > 0 and f._queue.is_empty() and f._done.is_empty():
				break
		print("TERRA_FIELDS %s level %d: %d blocks, last %.0f ms" % [TerraFields.NAMES[terrain.debug_field - 1], terrain.field_level, f.computed_blocks, f.last_block_ms])
	if _env("TERRA_VOLUME") == "1":
		await _volume_demo()
	elif _env("TERRA_VOLUME") == "2":
		await _volume_demo_cut()
	elif _env("TERRA_VOLUME") == "3":
		await _volume_demo_smooth()
	await get_tree().create_timer(1.5).timeout
	if _env("TERRA_DROP") != "":
		var a := _drop(true)
		var b := _drop(false)
		await get_tree().create_timer(3.0).timeout
		var ga := terrain.height_local(a.position.x, a.position.z)
		var gb := terrain.height_local(b.position.x, b.position.z)
		print("TERRA_DROP ball %.2f m above the ground, box %.2f m (ground %.1f / %.1f)" % [a.position.y - ga, b.position.y - gb, ga, gb])
	var r := terrain.renderer
	print("TERRA_RENDER nodes %d, shadow nodes %d, cpu %d us, tiles cached %d" % [r.node_count, r.shadow_node_count, r.cpu_us, terrain.world.cached_keys().size()])
	if _env("TERRA_SHOT") != "":
		for i in 3:
			await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(_env("TERRA_SHOT"))
		print("TERRA_SHOT saved ", _env("TERRA_SHOT"))
	terrain.shutdown()
	get_tree().quit()


## V3: глыба 16 × 10 × 12 м (насыпать ящиком) в 30 м перед камерой, сквозь неё — тоннель вдоль x, ниша сбоку;
## камера — сбоку-сверху, смотрит на глыбу.
func _volume_demo() -> void:
	var fwd := -cam.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var lp := cam.global_position + fwd * 30.0
	var g := terrain.height_local(lp.x, lp.z, 0, -1, true)
	# правки — в мировых м
	var wp := terrain.local_to_world(Vector3(lp.x, g, lp.z))
	var c := Vector3(wp[0], wp[1], wp[2])
	var ed := TerraVolumeEdit.new()
	ed.apply(terrain, [{"op": 1, "shape": 2, "a": c + Vector3(0, 4, 0), "b": Vector3(8, 5, 6), "r": 0.6, "smooth": 0.4,
		"rough": 0.3, "rough_scale": 2.0, "seed": 3}])
	# тоннель — фигурой объёма (цилиндр r = 2.2 м, ось −X), проход сквозь глыбу
	var cu := TerraVolumeCutter.new()
	cu.shape = TerraVolumeCutter.Shape.CYLINDER
	cu.radius = 2.2
	cu.length = 3.0
	cu.rough = 0.2
	var rot := Basis(Vector3.UP, PI * 0.5)
	var swp := cu.sweep_ops(Transform3D(rot, c + Vector3(12, 3, 0)), Transform3D(rot, c + Vector3(-12, 3, 0)))
	cu.free()
	ed.apply(terrain, swp)
	ed.apply(terrain, [{"op": 0, "shape": 0, "a": c + Vector3(2, 5, -6.5), "r": 2.5, "smooth": 0.3}])
	# траншея «копать» (столб, как кисть) рядом с глыбой: мазок 30 м, радиус 5 м, центр — по рельефу до мазка
	var snap := {}
	var last := Vector3.INF
	for i in 31:
		var q := c + Vector3(-15.0 + i, 0.0, 14.0 + 4.0 * sin(i * 0.2))
		var cc := Vector3(q.x, TerraVolumeEdit.height_before(terrain.world, snap, q.x, q.z), q.z)
		var op := {"op": 0, "column": 1, "shape": 0, "a": cc, "r": 5.0, "smooth": 1.5}
		if last != Vector3.INF:
			op["shape"] = 1
			op["a"] = last
			op["b"] = cc
		last = cc
		ed.apply(terrain, [op], snap)
	await get_tree().process_frame
	await get_tree().process_frame          # куски собираются в начале кадра
	var ps := TerraVolumeEdit.pieces_of(terrain)
	if _env("TERRA_VOLUME_DEBUG") == "hide":
		for p in ps:
			p.visible = false
	var tris := 0
	for p in ps:
		tris += p.tri_count
	print("TERRA_VOLUME pieces %d, triangles %d, last apply %.1f ms, window %s, holes in %d tiles" % [ps.size(), tris,
		ed.last.get("ms", 0.0), ed.last.get("window", Vector3i.ZERO), terrain.world.holes.size()])
	var target := Vector3(lp.x, g + 4.0, lp.z)
	cam.global_position = target + Vector3(-18.0, 12.0, 34.0)
	cam.look_at(target)
	if _env("TERRA_VOLUME_VIEW") == "mouth":
		cam.global_position = Vector3(lp.x - 16.0, g + 3.2, lp.z + 3.0)
		cam.look_at(Vector3(lp.x, g + 3.0, lp.z))
	elif _env("TERRA_VOLUME_VIEW") == "inside":
		cam.global_position = Vector3(lp.x - 5.0, g + 2.6, lp.z)
		cam.look_at(Vector3(lp.x + 6.0, g + 3.4, lp.z + 1.5))
	cam._yaw = cam.rotation.y            # камера стенда держит свой поворот
	cam._pitch = cam.rotation.x


## V3: проба пользователя 21.12 03:08 — цилиндр r = 3 м ведут вдоль склона, центр на 1.5 м ниже земли: тоннель
## с прорехой сверху (полуоткрытый). Камера — сверху-сбоку.
func _volume_demo_cut() -> void:
	var fwd := -cam.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var side := fwd.cross(Vector3.UP).normalized()
	var lp := cam.global_position + fwd * 30.0
	var cu := TerraVolumeCutter.new()
	cu.shape = TerraVolumeCutter.Shape.CYLINDER
	cu.radius = 3.0
	cu.length = 4.0
	var ed := TerraVolumeEdit.new()
	var snap := {}
	var basis := Basis.looking_at(side, Vector3.UP)
	var prev := Transform3D()
	for i in 31:
		var p := lp + side * (-15.0 + i)
		var wq := terrain.local_to_world(p)
		var g := TerraVolumeEdit.height_before(terrain.world, snap, wq[0], wq[2])     # земля до прохода
		var wp := PackedFloat64Array([wq[0], g - 1.5, wq[2]])
		var xf := Transform3D(basis, Vector3(wp[0], wp[1], wp[2]))
		if i > 0:
			ed.apply(terrain, cu.sweep_ops(prev, xf), snap)
		prev = xf
	# вторая: большой цилиндр r = 8 м неглубоко (центр на 4 м выше земли) — проба пользователя 03:27; ось — по движению
	cu.radius = 8.0
	cu.length = 10.0
	var lp2 := lp + fwd * 26.0
	var a2 := terrain.local_to_world(lp2 - side * 12.0)
	var b2 := terrain.local_to_world(lp2 + side * 12.0)
	var ga := TerraVolumeEdit.height_before(terrain.world, snap, a2[0], a2[2])
	var pa := Vector3(a2[0], ga + 4.0, a2[2])
	var pb := Vector3(b2[0], ga + 4.0, b2[2])
	var bb := TerraVolumeCutter.basis_along(pb - pa)
	var steps := 12
	for i in steps:
		var q0 := pa.lerp(pb, float(i) / steps)
		var q1 := pa.lerp(pb, float(i + 1) / steps)
		ed.apply(terrain, cu.sweep_ops(Transform3D(bb, q0), Transform3D(bb, q1)), snap)
	cu.free()
	await get_tree().process_frame
	await get_tree().process_frame
	var ps := TerraVolumeEdit.pieces_of(terrain)
	if _env("TERRA_VOLUME_DEBUG") == "hide":
		for p in ps:
			p.visible = false
	var tris := 0
	for p in ps:
		tris += p.tri_count
	print("TERRA_VOLUME cut: pieces %d, triangles %d, last apply %.1f ms, holes in %d tiles" % [ps.size(), tris,
		ed.last.get("ms", 0.0), terrain.world.holes.size()])
	var wl := terrain.local_to_world(lp)
	var g0 := TerraVolumeEdit.height_before(terrain.world, snap, wl[0], wl[2])
	var target := terrain.world_to_local(wl[0], g0, wl[2])
	target += fwd * 12.0
	var cp := target - fwd * 34.0 + side * 10.0
	cp.y = maxf(target.y, terrain.height_local(cp.x, cp.z, 0, -1, true)) + 20.0
	cam.global_position = cp
	cam.look_at(target)
	cam._yaw = cam.rotation.y
	cam._pitch = cam.rotation.x
	print("TERRA_VOLUME cut view: target %s, camera %s" % [target, cam.global_position])


## V3: пробы пользователя 21.12 04:17–05:29 — большая яма шаром (r = 15 м, центр на 5 м ниже земли, ведём 30 м),
## затем кисть «Сгладить» (r = 20 м) по краю ямы, отпечатки по кадрам, как в редакторе. Камера — на край.
func _volume_demo_smooth() -> void:
	var fwd := -cam.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var side := fwd.cross(Vector3.UP).normalized()
	var lp := cam.global_position + fwd * 50.0
	var cu := TerraVolumeCutter.new()
	cu.shape = TerraVolumeCutter.Shape.SPHERE
	cu.radius = float(_env("TERRA_VOLUME_R", "15"))
	var ed := TerraVolumeEdit.new()
	var snap := {}
	var wl := terrain.local_to_world(lp)
	var g0 := terrain.world.height_at(wl[0], wl[2], 0)
	var a := Vector3(wl[0], g0 - float(_env("TERRA_VOLUME_DEPTH", "5")), wl[2]) - side * 15.0
	var b := a + side * 30.0
	var cb := Basis()
	if _env("TERRA_VOLUME_BORE", "0") == "1":
		# проба 22.12 05:12: цилиндр r = 20 м наискось вглубь (широкий наклонный ствол с глубоким подрезом)
		cu.shape = TerraVolumeCutter.Shape.CYLINDER
		cu.length = 4.0
		a = Vector3(wl[0], g0 + 6.0, wl[2]) - side * 25.0
		b = a + side * 45.0 + Vector3(0.0, -float(_env("TERRA_VOLUME_BORE_DROP", "32")), 0.0)
		cb = TerraVolumeCutter.basis_along(b - a)
	for i in 30:
		ed.apply(terrain, cu.sweep_ops(Transform3D(cb, a.lerp(b, i / 30.0)), Transform3D(cb, a.lerp(b, (i + 1) / 30.0))), snap)
		await get_tree().process_frame
	if _env("TERRA_VOLUME_TUNNEL", "0") == "1":
		# тоннель из дальней стенки ямы (проба 22.12 02:42: «во время merge закрывается тоннель»)
		cu.shape = TerraVolumeCutter.Shape.CYLINDER
		cu.radius = 3.0
		cu.length = 4.0
		var ta := a + side * 15.0 + fwd * 4.0 + Vector3(0, -3.0, 0)
		var tb := ta + fwd * 30.0
		var tbs := TerraVolumeCutter.basis_along(tb - ta)
		for i in 15:
			ed.apply(terrain, cu.sweep_ops(Transform3D(tbs, ta.lerp(tb, i / 15.0)), Transform3D(tbs, ta.lerp(tb, (i + 1) / 15.0))), snap)
			await get_tree().process_frame
	cu.free()
	await get_tree().process_frame
	if _env("TERRA_VOLUME_MERGE", "1") == "1":
		var mr := TerraVolumeEdit.merge(terrain, snap)      # как в редакторе после прохода фигурой («Сразу в рельеф»)
		print("TERRA_VOLUME merge: merged %d, kept %d" % [mr["merged"], mr["kept"]])
		await get_tree().process_frame
	if _env("TERRA_VOLUME_INNER", "0") != "0":
		# проба 22.12 07:07–07:20: «Сгладить» r = 20 м изнутри ствола по своду у входа (крыша там тонкая) — как из
		# редактора (plugin._vol_inner_dab): сила кисти 5 → 0.5, fill 0.25
		var nd := int(_env("TERRA_VOLUME_INNER"))
		for i in nd:
			var q := a.lerp(b, 0.30 + 0.25 * i / maxf(1.0, nd - 1.0)) + Vector3(0.0, 17.0, 0.0)
			ed.apply(terrain, [{"op": 2, "shape": 0, "a": q, "r": 20.0, "smooth": 0.5, "fill": 0.25}], snap)
			await get_tree().process_frame
		print("TERRA_VOLUME inner smooth: %d dabs, last %.0f ms" % [nd, ed.last.get("ms", 0.0)])
	if _env("TERRA_VOLUME_SMOOTH", "1") == "1":
		var br := TerraBrush.new()
		br.world = terrain.world
		br.op = TerraBrush.Op.SMOOTH
		br.radius = 20.0
		br.strength = float(_env("TERRA_VOLUME_STRENGTH", "0.5"))
		var c0 := a - fwd * (float(_env("TERRA_VOLUME_R", "15")) - 1.0)            # ближний к камере край ямы
		# как мазок «Сгладить» в редакторе (plugin, 22.12): где поверхность объёма передаётся высотами тайлов, кисть
		# сглаживает тем же счётом, что и обычный рельеф (объём принимает разницу высот, режим DETAIL); у полостей и
		# отвесных стенок в той же точке работает объёмное сглаживание (сила кисти × 0.1 за отпечаток, отпечаток —
		# через четверть радиуса, "detail_only"). TERRA_VOLUME_FOLLOW=1 — прежний путь v4a (тайлы возвращаются,
		# сглаживается только объём) — для сравнения
		var old_way := _env("TERRA_VOLUME_FOLLOW", "0") == "1"
		TerraVolumeEdit.begin_tile_stroke(terrain, br,
			TerraVolumeEdit.TileMode.REVERT if old_way else TerraVolumeEdit.TileMode.DETAIL, not old_way)
		var vlast := Vector3.INF
		br.begin_stroke(c0.x, c0.z)
		for i in 90:
			var q := c0 + side * (i / 3.0)
			br.stroke_to(q.x, q.z, 1.0 / 30.0)
			br.dab(q.x, q.z, 1.0 / 30.0)
			var vp := Vector3(q.x, terrain.world.height_at(q.x, q.z, 0), q.z)      # курсор — на земле (q — мир)
			if vlast == Vector3.INF or vlast.distance_to(vp) >= 0.25 * br.radius:
				vlast = vp
				var sop := {"op": 2, "shape": 0, "a": vp, "r": br.radius, "smooth": clampf(br.strength * 0.1, 0.05, 0.6), "fill": 0.5}
				if not old_way:
					sop["detail_only"] = true
				ed.apply(terrain, [sop], snap, null, true)
			await get_tree().process_frame
		if old_way:
			TerraVolumeEdit.flush_tiles(terrain)
		else:
			TerraVolumeEdit.flush_follow(terrain)
		br.end_stroke()
		TerraVolumeEdit.end_tile_stroke(br)
	for i in 4:
		await get_tree().process_frame
	var ps := TerraVolumeEdit.pieces_of(terrain)
	var tris := 0
	for p in ps:
		tris += p.tri_count
	print("TERRA_VOLUME smooth: pieces %d, triangles %d, holes in %d tiles" % [ps.size(), tris, terrain.world.holes.size()])
	var target := terrain.world_to_local(wl[0], g0 - 4.0, wl[2])
	var cp := target - fwd * 44.0 + side * 6.0
	cp.y = target.y + float(_env("TERRA_VOLUME_CAMH", "26"))
	if _env("TERRA_VOLUME_BORE", "0") == "1" and _env("TERRA_VOLUME_CAMIN", "0") == "1":
		# вид в ствол со стороны входа
		var la := terrain.world_to_local(a.x, a.y, a.z)
		var lb := terrain.world_to_local(b.x, b.y, b.z)
		cp = la + Vector3(0.0, 38.0, 0.0) - (lb - la).normalized() * 18.0
		target = la.lerp(lb, 0.55)
	cam.global_position = cp
	cam.look_at(target)
	cam._yaw = cam.rotation.y
	cam._pitch = cam.rotation.x


func _drop(ball: bool) -> RigidBody3D:
	var b := RigidBody3D.new()
	var s := CollisionShape3D.new()
	var mi := MeshInstance3D.new()
	if ball:
		var sh := SphereShape3D.new()
		sh.radius = 0.5
		s.shape = sh
		var m := SphereMesh.new()
		m.radius = 0.5
		m.height = 1.0
		mi.mesh = m
	else:
		var sh2 := BoxShape3D.new()
		sh2.size = Vector3(4, 1.5, 2)
		s.shape = sh2
		var m2 := BoxMesh.new()
		m2.size = Vector3(4, 1.5, 2)
		mi.mesh = m2
	b.add_child(s)
	b.add_child(mi)
	b.add_to_group(TerraOrigin.GROUP)
	add_child(b)
	var fwd := -cam.global_transform.basis.z
	fwd.y = 0.0
	var p := cam.global_position + fwd.normalized() * 15.0 + Vector3(0.0 if ball else 4.0, 0.0, 0.0)
	var g := terrain.height_local(p.x, p.z, 0, -1, true)
	b.global_position = Vector3(p.x, (g if not is_nan(g) else p.y) + 6.0, p.z)
	return b


func _unhandled_input(ev: InputEvent) -> void:
	if not (ev is InputEventKey) or not ev.pressed or ev.echo:
		return
	match (ev as InputEventKey).keycode:
		KEY_L:
			terrain.show_lod = not terrain.show_lod
		KEY_T:
			_drop(true)
		KEY_Y:
			_drop(false)
		KEY_O:
			_field = (_field + 2) % (TerraFields.NAMES.size() + 1) - 1
			terrain.debug_field = _field + 1
			print("field: ", TerraFields.NAMES[_field] if _field >= 0 else "-")
		KEY_K:
			print("save: ", error_string(terrain.save()))
