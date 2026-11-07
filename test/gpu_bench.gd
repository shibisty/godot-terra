extends SceneTree
## Относительная цена GPU (lavapipe — не настоящая карта, но доли видны): рельеф + лес, настройки по очереди.
## xvfb-run … -s test/gpu_bench.gd -- [кадров]
var _t: TerraTerrain
var _cam: Camera3D
var _sun: DirectionalLight3D
var _f: TerraForest
var _n := 0
var _phase := 0
var _cfgs := []
var _ci := -1
var _acc := []
var _frames := 3
var _ready_t := 0
var _det0 := 0
var _chunks: Array = []
func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_frames = int(a[0]) if a.size() > 0 else 3
	var root := Node3D.new()
	get_root().add_child(root)
	_sun = DirectionalLight3D.new()
	_sun.rotation_degrees = Vector3(-40, -50, 0)
	_sun.shadow_enabled = true
	root.add_child(_sun)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.55, 0.65, 0.8)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.6, 0.65, 0.75)
	env.environment = e
	root.add_child(env)
	_t = TerraTerrain.new()
	_t.world_path = "res://worlds/synthetic"
	root.add_child(_t)
	_cam = Camera3D.new()
	_cam.far = 20000
	root.add_child(_cam)
	_cam.make_current()
	RenderingServer.viewport_set_measure_render_time(get_root().get_viewport_rid(), true)
func _cfg(name: String, f: Callable) -> void:
	_cfgs.append([name, f])
func _process(_d: float) -> bool:
	_n += 1
	if _phase == 0:
		var g = _t.raycast_local(Vector3(0, 9000, 0), Vector3.DOWN, 30000.0)
		if g == null:
			return _n > 5000
		_cam.global_position = _t.to_global(g + Vector3(0, 6, 25))
		_cam.look_at(_t.to_global(g + Vector3(0, 0, -30)))
		_f = TerraForest.new()
		_t.add_child(_f)
		if OS.get_environment("BENCH6") != "":
			# O6: воксельные куски 2×2 по 24 м с пещерой в каждом, камера смотрит на них с 20 м
			for k in 2:
				for i in 2:
					var ch := TerraVoxelChunk.new()
					ch.size = Vector3(24.25, 12, 24.25)
					_t.add_child(ch)
					ch.position = Vector3(g.x - 24 + i * 24, 0, g.z - 50 + k * 24)
					ch.fit_to_terrain()
					ch.demo_cave()
					_chunks.append(ch)
			_cam.global_position = _t.to_global(g + Vector3(0, 10, -8))
			_cam.look_at(_t.to_global(g + Vector3(0, -2, -32)))
		else:
			var z := _f.add_zone({})
			z.paint(0.0, -30.0, 50.0 if OS.get_environment("BENCH5") != "" else 25.0, true)
		_phase = 1
		_ready_t = Time.get_ticks_msec()
		return false
	if _phase == 1:
		var lib: TerraSurfaceLibrary = _t.renderer.surfaces
		if _n % 20 == 0:
			print("wait ", Time.get_ticks_msec() - _ready_t, " idle ", _f.is_idle(), " baking ", lib.baking if lib else null)
		if (_f.is_idle() and lib != null and not lib.baking) or Time.get_ticks_msec() - _ready_t > 400000:
			print("ready after ", Time.get_ticks_msec() - _ready_t, " ms, nodes ", _t.renderer.node_count)
			var m: ShaderMaterial = _t.renderer.material
			_det0 = int(m.get_shader_parameter("det_count"))
			if OS.get_environment("BENCH6") != "":
				for ch in _chunks:
					print("chunk tris ", ch._idx.size() / 3, " dims ", ch.dims(), " build ", ch.last_ms, " ms")
				_cfg("куски: как есть", func(): pass)
				_cfg("куски: тень — сама сетка с материалом (как было)", func():
					for ch in _chunks:
						ch.mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
						ch.shadow_instance.visible = false)
				_cfg("куски: без тени", func():
					for ch in _chunks:
						ch.mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
				_cfg("куски: скрыты (дыры в рельефе остались)", func():
					for ch in _chunks:
						ch.mesh_instance.visible = false)
				_cfg("куски: скрыты, без деталей рельефа", func(): m.set_shader_parameter("det_count", 0))
			elif OS.get_environment("BENCH5") != "":
				_cfg("тень — каждый LOD свою (как было)", func(): _f.tree_shadow_lod = -1)
				_cfg("тень — от LOD 1 (по умолчанию)", func(): _f.tree_shadow_lod = 1)
				_cfg("тень — от LOD 2", func(): _f.tree_shadow_lod = 2)
				_cfg("без теней деревьев", func():
					for pl in _f.plants():
						for c in pl.get_children(true):
							if c is GeometryInstance3D:
								(c as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
			elif OS.get_environment("BENCH4") != "":
				# экранный проход рельефа (без теней и без леса): у земли и сверху
				var near_p := _cam.global_position
				var near_t := near_p + (-_cam.global_transform.basis.z) * 10.0
				_cfg("у земли: всё", func(): _sun.shadow_enabled = false; _f.visible = false)
				_cfg("у земли: без деталей", func(): m.set_shader_parameter("det_count", 0))
				_cfg("сверху 120 м: всё", func():
					m.set_shader_parameter("det_count", _det0)
					_cam.global_position = near_p + Vector3(0, 120, 60)
					_cam.look_at(near_t))
				_cfg("сверху 120 м: без деталей", func(): m.set_shader_parameter("det_count", 0))
			elif OS.get_environment("BENCH3") != "":
				_cfg("всё, тень рельефа — лёгкой сеткой (O2)", func(): pass)
				_cfg("тень рельефа — сам рельеф (как было)", func(): _t.renderer.shadow_proxy = false)
				_cfg("рельеф без тени", func(): _t.renderer.shadow_proxy = true; _t.renderer.cast_shadows = false)
			elif OS.get_environment("BENCH2") != "":
				_cfg("всё", func(): pass)
				_cfg("тот же шейдер без discard", func():
					var sh := Shader.new()
					sh.code = (m.shader as Shader).code.replace("discard;", "")
					m.shader = sh)
				_cfg("без discard и без деталей", func(): m.set_shader_parameter("det_count", 0))
			else:
				_cfg("всё (качество 2, тени, POM 5 м, микро, детали)", func(): pass)
				_cfg("без теней солнца", func(): _sun.shadow_enabled = false)
				_cfg("рельеф не отбрасывает тень", func(): _sun.shadow_enabled = true; _t.renderer.cast_shadows = false)
				_cfg("без POM", func(): _t.renderer.cast_shadows = true; _t.parallax_distance = 0.0)
				_cfg("без микроуровня", func(): m.set_shader_parameter("micro_distance", 0.0))
				_cfg("без деталей (листья, камни)", func(): m.set_shader_parameter("micro_distance", 8.0); m.set_shader_parameter("det_count", 0))
				_cfg("качество 1 (без трипланара и анти-тайлинга)", func(): _t.material_quality = 1)
				_cfg("качество 0 (цвета)", func(): _t.material_quality = 0)
				_cfg("без леса", func(): _t.material_quality = 2; _f.visible = false)
				_cfg("без рельефа (только лес)", func(): _f.visible = true; _t.renderer.visible = false)
			_phase = 2
			_next()
		return false
	# phase 2: копим кадры
	if _f != null and not _f.is_idle():
		_acc = []     # лес перестраивается (смена режима) — ждать
		return false
	var vp := get_root().get_viewport_rid()
	var gpu := RenderingServer.viewport_get_measured_render_time_gpu(vp)
	var cpu := RenderingServer.viewport_get_measured_render_time_cpu(vp)
	var info := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
	_acc.append([gpu, cpu, info])
	if _acc.size() >= _frames + 2:
		var s := 0.0
		var c := 0.0
		for i in range(2, _acc.size()):
			s += _acc[i][0]
			c += _acc[i][1]
		print("BENCH %-48s gpu %8.1f ms  cpu %6.2f ms  draws %d" % [_cfgs[_ci][0], s / _frames, c / _frames, _acc[-1][2]])
		if OS.get_environment("BENCH_SHOT") != "":
			get_root().get_texture().get_image().save_png("%s_%d.png" % [OS.get_environment("BENCH_SHOT"), _ci])
		_next()
		if _ci >= _cfgs.size():
			return true
	return false
func _next() -> void:
	_ci += 1
	_acc = []
	if _ci < _cfgs.size():
		(_cfgs[_ci][1] as Callable).call()
