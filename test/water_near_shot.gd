extends SceneTree
## WT10: ближние волны и брызги без судна (открытое море, рельеф не нужен):
##   splash - всплеск в 35 м (кольца ближней сетки, столб брызг, корона-лист); кадры через 0.4 и 2.5 с;
##   storm - 10 баллов: срыв пены с гребней ветром, водяная пыль;
##   wake - источник волновых частиц (лодка 8 м, 9 м/с) идёт мимо камеры: кильватер Кельвина;
##   rogue - волна-убийца 18 м, встреча с камерой через 9 с (брызги срыва гребня).
## xvfb-run -a -s "-screen 0 960x540x24" godot --resolution 960x540 --path . -s test/water_near_shot.gd -- out_prefix mode
## Окружение: NONEAR=1 - без ближних волн и брызг (near_waves, spray выкл.) - кадр «до».

var _out := "/tmp/wn"
var _mode := "splash"
var _ocean: TerraOcean
var _cam: Camera3D
var _f := 0
var _t0 := -1
var _shots: Array = []
var _ft: Array[int] = []
var _boat := 0


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0] if a.size() > 0 else _out
	_mode = a[1] if a.size() > 1 else _mode
	var root := Node3D.new()
	get_root().add_child(root)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.22, 0.42, 0.72)
	sm.sky_horizon_color = Color(0.62, 0.72, 0.82)
	sky.sky_material = sm
	e.background_mode = Environment.BG_SKY
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-28.0, 160.0, 0.0)
	sun.light_energy = 1.3
	root.add_child(sun)
	_cam = Camera3D.new()
	_cam.far = 20000.0
	_cam.fov = 60.0
	_cam.position = Vector3(0.0, 7.0, 0.0)
	root.add_child(_cam)
	_cam.basis = Basis.looking_at(Vector3(0.0, -0.18, -1.0), Vector3.UP)
	_cam.make_current()
	_ocean = TerraOcean.new()
	_ocean.beaufort = 10.0 if _mode == "storm" else (6.0 if _mode == "rogue" else 3.0)
	_ocean.wind_from = 200.0
	_ocean.quality = 2
	if OS.get_environment("NONEAR") != "":
		_ocean.near_waves = false
		_ocean.spray = false
	root.add_child(_ocean)
	match _mode:
		"splash":
			_shots = [[0.4, "a"], [2.5, "b"]]
			_cam.position = Vector3(0.0, 4.0, 0.0)
		"storm":
			_shots = [[4.0, "a"]]
		"wake":
			_shots = [[14.0, "a"]]
		"rogue":
			_shots = [[8.5, "a"], [9.6, "b"]]


func _process(_d: float) -> bool:
	_f += 1
	_ft.append(Time.get_ticks_usec())
	var ready := _ocean.fft_active() and FoamWang.ready and (_ocean.near == null or _ocean.near.gpu_ready)
	if _t0 < 0:
		if ready and _f > 30:
			_t0 = _f
			_start()
		return _f > 900
	var t := _ocean.time - float(_t0_time)
	if _mode == "wake":
		_ocean.update_wave_emitter(_boat, {"pos": Vector3(-120.0 + 9.0 * t, 0.0, -60.0)})
	if not _shots.is_empty() and t >= float(_shots[0][0]):
		var s: Array = _shots.pop_front()
		var path := "%s_%s.png" % [_out, s[1]]
		get_root().get_texture().get_image().save_png(path)
		var nf := mini(10, _ft.size() - 1)
		print("shot %s t %.2f frame_ms %.0f near %s wp %s particles %s spray %s" % [path, t,
			(_ft[-1] - _ft[-1 - nf]) * 0.001 / nf, _ocean.near != null and _ocean.near.gpu_ready,
			_ocean.wave_particles.live_count if _ocean.wave_particles else -1,
			_ocean.particles.emit_stats if _ocean.particles else {}, _ocean.spray_fx.stats if _ocean.spray_fx else {}])
	if _shots.is_empty() and _ocean.near != null and _ocean.near.gpu_ready:
		var nw := _ocean.near
		var d: PackedByteArray = nw._rd.texture_get_data(nw._vis, 0)
		var mx := 0.0
		for i in range(0, d.size(), 4):
			mx = maxf(mx, absf(d.decode_half(i)))
		print("near grid: n %d origin %s max |h| %.3f m, sources %d" % [nw.n, nw.origin, mx, nw.source_count])
	return _shots.is_empty() or _f > 1500


var _t0_time := 0.0


func _start() -> void:
	_t0_time = _ocean.time
	match _mode:
		"splash":
			_ocean.splash(Vector3(4.0, 0.0, -22.0), 2.0, 2.0e6)
		"wake":
			_boat = _ocean.add_wave_emitter({"pos": Vector3(-120.0, 0.0, -60.0), "vel": Vector3(9.0, 0.0, 0.0),
				"length": 8.0, "beam": 2.6, "draft": 0.6})
		"rogue":
			if _ocean.rogue:
				_ocean.rogue.spawn(18.0, NAN, 9.0)
	print("start at frame ", _f)
