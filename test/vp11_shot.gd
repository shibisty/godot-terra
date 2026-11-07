extends SceneTree
## VP11: снимки «было / стало» и цена GPU (llvmpipe — только доли) параллакса с самозатенением (SPOM):
##   xvfb-run -a -s "-screen 0 960x540x24" godot --resolution 960x540 --path . -s test/vp11_shot.gd -- \
##     mode=terrain|trunk out=/home/claude/vp11/shots [frames=40] [elev=12]
## terrain — рельеф генератора острова Фудзи (как в test/flora_gpu_check.gd, user://vp8_flora_check) с зонами и
## материалами лаборатории (как в стенде), «Ультра»: ровное место и склон 25–40° у точки появления стенда, низкое
## солнце; по месту — параллакс выкл / параллакс / с самозатенением (10 м, шаги «Ультра»).
## trunk — ствол дуба вблизи (сетка LOD 0, материал коры GPU-деревьев; экземпляр MultiMesh с поворотом и масштабом —
## как у TerraFloraTrees): параллакс коры выкл / вкл / с самозатенением.
## Цена — время GPU кадра (viewport_get_measured_render_time_gpu), среднее по кадрам после прогрева.

const SPAWN := Vector2(-7507.0, 20628.0)

var _mode := "terrain"
var _out := "/home/claude/vp11/shots"
var _frames := 40
var _elev := 15.0
var _t: TerraTerrain
var _cam: Camera3D
var _sun: DirectionalLight3D
var _vp := RID()
var _n := 0
var _st := 0
var _t0 := 0
var _jobs: Array = []        ## [имя, Callable настройки]
var _ji := -1
var _acc := 0.0
var _cnt := 0
var _res := {}
var _bark: Array = []        ## материалы коры (trunk)
var _cov_wait := false
var _spots: Array = ["flat", "slope"]   ## terrain: какие места снимать (spots=flat,slope)


func _init() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.split("=")
		if kv.size() == 2:
			match kv[0]:
				"mode": _mode = kv[1]
				"out": _out = kv[1]
				"frames": _frames = int(kv[1])
				"elev": _elev = float(kv[1])
				"spots": _spots = Array(kv[1].split(","))
	DirAccess.make_dir_recursive_absolute(_out)
	TerraSurfaceLibrary.background_bake = false
	var root := Node3D.new()
	get_root().add_child(root)
	_sun = DirectionalLight3D.new()
	_sun.light_energy = 1.8
	_sun.shadow_enabled = true
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	_sun.directional_shadow_max_distance = 1000.0
	_sun.directional_shadow_split_1 = 0.025
	_sun.directional_shadow_split_2 = 0.09
	_sun.directional_shadow_split_3 = 0.32
	_sun.shadow_bias = 0.03
	_sun.shadow_normal_bias = 1.0
	_sun.shadow_blur = 1.5
	root.add_child(_sun)
	RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_HIGH)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	e.sky = Sky.new()
	e.sky.sky_material = ProceduralSkyMaterial.new()
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.environment = e
	root.add_child(env)
	_cam = Camera3D.new()
	_cam.far = 20000.0
	_cam.fov = 60.0
	root.add_child(_cam)
	_cam.make_current()
	_vp = get_root().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(_vp, true)
	if RenderingServer.get_rendering_device() == null:
		print("SKIP: нет RenderingDevice")
		quit(0)
		return
	if _mode == "trunk":
		_build_trunk(root)
	else:
		_build_terrain(root)
	_t0 = Time.get_ticks_msec()


func _build_terrain(root: Node3D) -> void:
	var wdir := "user://vp8_flora_check"
	if not FileAccess.file_exists(wdir.path_join("world.json")):
		TerraWorld.create(wdir, {"name": "vp8_flora_check", "spacing": 1.0, "levels": 8, "generator": {"type": "noise",
			"seed": 21, "base": 120.0, "continent_amp": 150.0, "continent_freq": 1.5e-05, "mountain_amp": 500.0,
			"mountain_freq": 7e-05, "hills_amp": 60.0, "hills_freq": 0.0004, "detail_amp": 1.5, "detail_freq": 0.0083,
			"island_r": 25000.0, "island_cx": 0.0, "island_cz": 0.0, "island_shore": 2200.0, "island_coast": 3000.0,
			"island_shelf": 25.0, "island_depth": 400.0}})
	_t = TerraTerrain.new()
	_t.world_path = wdir
	_t.create_if_missing = false
	_t.floating_origin_in_game = false
	_t.collision_in_game = false
	_t.stream_radius = 1
	_t.material_quality = 2
	_t.parallax_distance = 0.0
	root.add_child(_t)
	_cam.position = Vector3(SPAWN.x, 400.0, SPAWN.y)


func _build_trunk(root: Node3D) -> void:
	TerraPlantLab.prewarm_shaders()
	var sp := TerraPlantLab.spec("oak")
	sp["foliage"]["type"] = "none"
	sp.erase("flowers")
	sp.erase("fruits")
	var r := TerraPlantLab.make(sp, 0.9, 1.0, 5, 0)
	var mesh: Mesh = r["mesh"]
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = 1
	# экземпляр с поворотом и масштабом — как у деревьев на GPU (MODEL_MATRIX экземпляра — в vertex())
	mm.set_instance_transform(0, Transform3D(Basis(Vector3.UP, deg_to_rad(40.0)).scaled(Vector3.ONE * 1.1), Vector3.ZERO))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	root.add_child(mmi)
	for si in mesh.get_surface_count():
		var m := mesh.surface_get_material(si) as ShaderMaterial
		if m != null and TerraEngine.shader_file(m.shader) == "terra_plant_bark.gdshader":
			_bark.append(m)
			m.set_shader_parameter("plant_wind", Vector4(0.0, 0.0, 0.25, 0.4))
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(40, 40)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.25, 0.22, 0.16)
	ground.material_override = gm
	root.add_child(ground)
	_set_sun(_elev, 110.0)
	_cam.fov = 50.0
	_cam.look_at_from_position(Vector3(0.55, 1.45, 1.7), Vector3(0.0, 1.2, 0.0))
	_jobs = [["off", func(): _bark_pom(0.0, 0.0)], ["pom", func(): _bark_pom(6.0, 0.0)], ["spom", func(): _bark_pom(6.0, 1.0)]]
	_st = 2


func _bark_pom(d: float, sh: float) -> void:
	for m in _bark:
		m.set_shader_parameter("bark_pom", Vector4(d, sh, 16.0, 0.5))
		m.set_shader_parameter("bark_sun", TerraEngine.to_sun(_sun))


## Солнце: высота elev °, азимут az ° (откуда светит, от +Z к +X).
func _set_sun(elev: float, az: float) -> void:
	var el := deg_to_rad(elev)
	var a := deg_to_rad(az)
	var to_sun := Vector3(cos(el) * sin(a), sin(el), cos(el) * cos(a))
	_sun.basis = Basis.looking_at(-to_sun, Vector3.UP)


func _h(x: float, z: float, lv := 2) -> float:
	return _t.world.height_at(x, z, lv, -1, true)


## Места у точки появления: ровное (уклон < 0.06) и склон 25–40° (по 2 м). → [позиция мира, нормаль]
func _find_spots() -> Array:
	var flat := []
	var slope := []
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	for i in 4000:
		var r := 300.0 + 2500.0 * float(i) / 4000.0       # сначала у точки появления, затем дальше
		var x := SPAWN.x + rng.randf_range(-r, r)
		var z := SPAWN.y + rng.randf_range(-r, r)
		var h := _h(x, z)
		if is_nan(h) or h < 5.0:
			continue
		var n := Vector3(_h(x - 4, z) - _h(x + 4, z), 8.0, _h(x, z - 4) - _h(x, z + 4)).normalized()
		var n2 := Vector3(_h(x - 6, z) - _h(x + 6, z), 12.0, _h(x, z - 6) - _h(x, z + 6)).normalized()
		if n.dot(n2) < 0.95:
			continue        # ровный склон, без перегиба
		if flat.is_empty() and n.y > 0.985 and n.y < 0.997 and h > 230.0:
			flat = [Vector3(x, _h(x, z, 0), z), n]
		if slope.is_empty() and n.y < 0.92 and n.y > 0.75:
			slope = [Vector3(x, _h(x, z, 0), z), n]
		if not flat.is_empty() and not slope.is_empty():
			break
	return [flat, slope]


## Земля под точкой — лучом по рельефу (как он нарисован), иначе — данные.
func _ground(p: Vector3) -> Vector3:
	var g = _t.raycast_local(Vector3(p.x, p.y + 300.0, p.z), Vector3.DOWN, 2000.0)
	return g if g != null else p


func _setup_terrain_jobs() -> void:
	var sp := _find_spots()
	print("места: ровное ", sp[0], " склон ", sp[1])
	for k in 2:
		var s: Array = sp[k]
		if s.is_empty():
			continue
		var p0: Vector3 = s[0]
		var n: Vector3 = s[1]
		var name: String = ["flat", "slope"][k]
		if not name in _spots:
			continue
		var cam_xf: Callable
		if k == 0:
			cam_xf = func():
				var p := _ground(p0)
				_cam.look_at_from_position(p + Vector3(0, 1.6, 3.2), p + Vector3(0, 0, -0.5))
				_set_sun(_elev, 95.0)
		else:
			# склон перед камерой: камера на 2.6 м от него по нормали и чуть выше; солнце — вскользь по склону
			var hz := Vector3(n.x, 0, n.z).normalized()
			var side := hz.cross(Vector3.UP).normalized()
			cam_xf = func():
				var p := _ground(p0)
				_cam.look_at_from_position(p + n * 2.4 + Vector3.UP * 0.4 + side * 0.6, p)
				var L := (n * 0.3 + side * 0.9 + Vector3.UP * 0.25).normalized()
				_sun.basis = Basis.looking_at(-L, Vector3.UP)
		for c in [["off", 0.0, 0.0], ["pom", 10.0, 0.0], ["spom", 10.0, 1.0]]:
			var dist: float = c[1]
			var shv: float = c[2]
			_jobs.append([name + "_" + str(c[0]), func():
				cam_xf.call()
				_t.parallax_distance = dist
				_t.parallax_shadow = shv
				_t.renderer.parallax_steps = 24
				_t.renderer.parallax_shadow_steps = 8
				_t.renderer.sun = _sun])


func _process(_d: float) -> bool:
	_n += 1
	if Time.get_ticks_msec() - _t0 > 3600000:
		print("FAIL: время")
		return true
	if _st == 0:
		if _t.renderer == null or _t.world == null:
			return false
		var g := _h(SPAWN.x, SPAWN.y)
		if is_nan(g):
			return false
		_t.renderer.soil_wetness = 0.0        # как в стенде (иначе ровные низины — мокрая грязь)
		_t.renderer.snowline = 2000.0
		_setup_terrain_jobs()
		if not _jobs.is_empty():
			(_jobs[0][1] as Callable).call()       # тайлы и материалы — у первого места
		_st = 1
		_n = 0
		return false
	if _st == 1:
		# зоны, материалы лаборатории (Ванг) и тайлы вокруг
		var lib: TerraSurfaceLibrary = _t.renderer.surfaces
		var cov := _t.streamer.coverage() if _t.streamer else 0.0
		if (lib == null or lib.baking or cov < 0.999 or _n < 60) and _n < 6000:
			if _n % 200 == 0:
				print("ждём: покрытие %.2f, материалы %s" % [cov, "пекутся" if lib and lib.baking else "готовы"])
			return false
		_st = 2
		_n = 0
	if _st == 2:
		if _ji < 0 or _n >= _frames:
			if _ji >= 0:
				var nm: String = _jobs[_ji][0]
				get_root().get_texture().get_image().save_png(_out.path_join("%s_%s.png" % [_mode, nm]))
				_res[nm] = _acc / maxf(_cnt, 1)
				print("%s: GPU %.2f мс (кадров %d)" % [nm, _res[nm], _cnt])
			_ji += 1
			if _ji >= _jobs.size():
				_report()
				return true
			(_jobs[_ji][1] as Callable).call()
			_n = 0
			_cov_wait = _t != null
			_acc = 0.0
			_cnt = 0
			return false
		if _cov_wait:
			if _t.streamer.coverage() < 0.999 and _n < 3000:
				return false
			_cov_wait = false
			_n = 0
			return false
		if _n > 10:
			_acc += RenderingServer.viewport_get_measured_render_time_gpu(_vp)
			_cnt += 1
	return false


func _report() -> void:
	print("=== VP11 %s (llvmpipe 960×540, доли) ===" % _mode)
	for pre in ["flat_", "slope_", ""]:
		var b := float(_res.get(pre + "off", 0.0))
		if b <= 0.0:
			continue
		for c in ["pom", "spom"]:
			if _res.has(pre + c):
				print("  %s%s: %.2f мс против %.2f (×%.2f, +%.1f %%)" % [pre, c, _res[pre + c], b, _res[pre + c] / b,
					(_res[pre + c] / b - 1.0) * 100.0])
