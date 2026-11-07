extends SceneTree
## VP2v (claude/veg_perf_plan.md): кромка леса вдали — ель / сосна пачками на 300–2000 м (20 пятен веером по полю
## зрения), «Ультра» (пороги 400 / 140 / 9.5), солнце 600 м. Фазы по кругу reps раз: сетки LOD 2 / воксели
## (TerraForest.voxel_far) / без деревьев — GPU, вызовы и треугольники экран / тени. Пороги LOD и воксель — как при
## 1080p при любом размере окна (lod_scale = 1080 / высота, voxel_px = 1.5 · высота / 1080). Отчёт — в консоль и
## user://vox_edge_bench.txt, снимки фаз — user://vox_edge_<фаза>.png. vox_bench.bat или
## godot --path . --resolution 1920x1080 -s res://test/vox_edge_bench.gd -- reps=2 frames=30
var _f: TerraForest
var _cam: Camera3D
var _n := 0
var _t0 := 0
var _phase := -1
var _seq := []
var _si := -1
var _acc := []
var _frames := 3
var _shot := "user://vox_edge"
var _log := []
var _res := {}
var _vpx := -1.0

func _init() -> void:
	var reps := 2
	for a in OS.get_cmdline_user_args():
		var kv := (a as String).split("=")
		match kv[0]:
			"reps": reps = int(kv[1])
			"frames": _frames = int(kv[1])
			"shot": _shot = kv[1]
			"vpx": _vpx = float(kv[1])
	for r in reps:
		for ph in ["mesh", "vox", "none"]:
			_seq.append(ph)
	var root := Node3D.new()
	get_root().add_child(root)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35, -150, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 600.0
	root.add_child(sun)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.62, 0.72, 0.86)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.55, 0.62, 0.72)
	e.ambient_light_energy = 0.8
	e.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	e.fog_enabled = true
	e.fog_light_color = Color(0.62, 0.72, 0.86)
	e.fog_density = 0.00012
	env.environment = e
	root.add_child(env)
	var g := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(6000, 6000)
	g.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.42, 0.45, 0.33)
	g.material_override = gm
	root.add_child(g)
	_cam = Camera3D.new()
	_cam.fov = 75.0
	_cam.far = 6000.0
	root.add_child(_cam)
	_cam.make_current()
	_cam.position = Vector3(0, 6.0, 0)
	_f = TerraForest.new()
	_f.set("lod_pixels", Vector3(400.0, 140.0, 9.5))
	_f.tree_shadow_lod = 2
	var vh := float(DisplayServer.window_get_size().y) if DisplayServer.get_name() != "headless" else 1080.0
	_f.lod_scale = 1080.0 / maxf(1.0, vh)
	_f.voxel_px = _vpx * vh / 1080.0 if _vpx > 0.0 else TerraPlantVoxels.VOXEL_PX * vh / 1080.0
	_f.voxel_far = true
	root.add_child(_f)
	_f.batched = true
	var z := _f.add_zone({"name": "Ельник", "species": [{"id": "spruce", "p": 0.7}, {"id": "pine", "p": 0.3}],
		"min_dist": 6.0, "max_dist": 12.0, "age": [0.6, 1.0], "vitality": [0.85, 1.0], "dead": 0.0, "variants": 3,
		"seed": 21, "collision": false})
	# пятна веером по полю зрения (±42°), дальности 300–2000 м вперемешку — ближние не закрывают дальние
	var ds := [300, 1450, 500, 2000, 650, 1000, 400, 1700, 800, 1200, 350, 1600, 550, 1850, 700, 1100, 450, 1300, 900, 1550]
	for i in ds.size():
		var a := deg_to_rad(-42.0 + 84.0 * i / (ds.size() - 1))
		var d := float(ds[i])
		z.paint(sin(a) * d, -cos(a) * d, 21.0, true)
	RenderingServer.viewport_set_measure_render_time(get_root().get_viewport_rid(), true)
	_t0 = Time.get_ticks_msec()

func _process(_d: float) -> bool:
	_n += 1
	if _phase == -1:
		if _n % 60 == 0:
			print("wait ", Time.get_ticks_msec() - _t0, " idle ", _f.is_idle(), " ", _f.stats)
		if not _f.is_idle() and Time.get_ticks_msec() - _t0 < 900000:
			return false
		_out("ready after %d ms, trees %d, window %s, lod_scale %.2f, voxel_px %.2f, renderer %s" % [Time.get_ticks_msec() - _t0,
			int(_f.stats.get("trees", 0)), str(DisplayServer.window_get_size()), _f.lod_scale, _f.voxel_px,
			RenderingServer.get_video_adapter_name()])
		_phase = 0
		_next()
		return false
	if not _f.is_idle():
		_acc = []
		return false
	var vp := get_root().get_viewport_rid()
	var V := RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE
	var S := RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW
	var dc := RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME
	var pr := RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME
	_acc.append([RenderingServer.viewport_get_measured_render_time_gpu(vp), RenderingServer.viewport_get_render_info(vp, V, dc),
		RenderingServer.viewport_get_render_info(vp, S, dc), RenderingServer.viewport_get_render_info(vp, V, pr),
		RenderingServer.viewport_get_render_info(vp, S, pr)])
	if _acc.size() >= _frames + 3:
		var s := 0.0
		for i in range(3, _acc.size()):
			s += _acc[i][0]
		var l: Array = _acc[-1]
		var ph: String = _seq[_si]
		var vs := _f.view_stats(_cam)
		_out("BENCH %-5s gpu %8.0f ms  draws %4d / shadow %4d  prims %7.3f M / shadow %7.3f M  lod %s vox %d far %d" % [ph,
			s / _frames, l[1], l[2], l[3] / 1e6, l[4] / 1e6, str(vs["lod"]), int(vs.get("vox", 0)), int(vs["far"])])
		if not _res.has(ph):
			_res[ph] = []
			get_root().get_texture().get_image().save_png("%s_%s.png" % [_shot, ph])
		_res[ph].append(s / _frames)
		_next()
		if _si >= _seq.size():
			for k in _res:
				_out("MEAN %-5s gpu %8.0f ms (%s)" % [k, (_res[k] as Array).reduce(func(a, b): return a + b) / (_res[k] as Array).size(), str(_res[k])])
			var fa := FileAccess.open("user://vox_edge_bench.txt", FileAccess.WRITE)
			if fa != null:
				fa.store_string("\n".join(_log) + "\n")
			return true
	return false

func _out(t: String) -> void:
	print(t)
	_log.append(t)


func _next() -> void:
	_si += 1
	_acc = []
	if _si >= _seq.size():
		return
	var ph: String = _seq[_si]
	_f.visible = ph != "none"
	if ph != "none":
		_f.voxel_far = ph == "vox"
