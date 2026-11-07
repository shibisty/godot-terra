extends SceneTree
## CL (переработка облаков): один снимок неба за запуск в малой сцене (небо + плоская земля и море, без мира стенда).
## xvfb-run -a -s "-screen 0 960x540x24" godot --resolution 960x540 --path . -s test/cl_shot.gd -- <вид> <файл.png> [кадров] [качество]
## Виды: noon_cu (полдень, кучевые), overcast (сплошная Ns + St fractus), overcast_sc (сплошные Sc), sunset
## (закат 2°, Sc + Ac + Ci), sunrise (рассвет 3°), dusk (сумерки -3°), cirrus (перистые + Cu humilis), storm (Cb).
## Автоэкспозиция - ExposureEffect стенда (как в игре).

var _view := "noon_cu"
var _out := "/tmp/cl.png"
var _frames := 40
var _quality := 2
var _sky: TerraSky
var _cam: Camera3D
var _n := 0
var _ex: ExposureEffect
var _t0 := 0
var _ground: MeshInstance3D

const SC := {"genus": "Sc", "species": "stratiformis", "coverage": 0.6, "base": 1300, "thickness": 600, "wind_dir": 290, "wind_speed": 8, "seed": 3}
const AC := {"genus": "Ac", "species": "stratiformis", "coverage": 0.55, "base": 3800, "thickness": 450, "wind_dir": 260, "wind_speed": 15, "seed": 5}
const CI := {"genus": "Ci", "species": "fibratus", "coverage": 0.45, "base": 9000, "thickness": 500, "wind_dir": 270, "wind_speed": 35, "seed": 1}
const CU := {"genus": "Cu", "species": "mediocris", "coverage": 0.45, "base": 1200, "thickness": 6000, "life": 0.45, "wind_dir": 250, "wind_speed": 7, "seed": 5}
const CUH := {"genus": "Cu", "species": "humilis", "coverage": 0.3, "base": 1300, "thickness": 6000, "life": 0.2, "wind_dir": 250, "wind_speed": 6, "seed": 3}


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		_view = a[0]
	if a.size() > 1:
		_out = a[1]
	if a.size() > 2:
		_frames = int(a[2])
	if a.size() > 3:
		_quality = int(a[3])
	var root3 := Node3D.new()
	root3.name = "Scene"
	get_root().add_child(root3)
	# земля - плоскость 5 км вокруг камеры, дальше - море (отражение неба)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(5000, 5000)
	ground.mesh = pm
	ground.position = Vector3(0, 0.4, 0)
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.2, 0.24, 0.13)
	gm.roughness = 1.0
	ground.material_override = gm
	root3.add_child(ground)
	_ground = ground
	var sea := MeshInstance3D.new()
	var sm := PlaneMesh.new()
	sm.size = Vector2(80000, 80000)
	sea.mesh = sm
	var smat := StandardMaterial3D.new()
	smat.albedo_color = Color(0.02, 0.05, 0.07)
	smat.roughness = 0.08
	smat.metallic_specular = 1.0
	sea.material_override = smat
	root3.add_child(sea)
	var we := WorldEnvironment.new()
	we.name = "Env"
	var e := Environment.new()
	e.tonemap_mode = Environment.TONE_MAPPER_AGX
	e.glow_enabled = true
	e.glow_intensity = 0.3
	e.fog_enabled = true
	e.fog_light_color = Color(0.62, 0.72, 0.86)
	e.fog_density = 0.00003
	e.fog_aerial_perspective = 0.35
	e.fog_sky_affect = 0.0
	we.environment = e
	var comp := Compositor.new()
	var ex := ExposureEffect.new()
	ex.auto = true
	_ex = ex
	comp.compositor_effects = [ex] as Array[CompositorEffect]
	we.compositor = comp
	root3.add_child(we)
	_cam = Camera3D.new()
	_cam.fov = 75.0
	_cam.far = 60000.0
	_cam.position = Vector3(0, 6.0, 0)
	root3.add_child(_cam)
	_cam.make_current()
	_sky = TerraSky.new()
	_sky.name = "Sky"
	_sky.paused = true
	_sky.drive_fog = true
	_sky.fog_day_color = e.fog_light_color
	# CL_LOOK="cloud_floor=0.1,cloud_ms=0.8" - подбор ручек вида без правки значений по умолчанию
	for kv in OS.get_environment("CL_LOOK").split(",", false):
		var p := kv.split("=")
		if p.size() == 2:
			_sky.set(p[0].strip_edges(), float(p[1]))
	root3.add_child(_sky)
	_sky.world_environment = _sky.get_path_to(we)
	_sky.apply_quality(_quality)


func _setup() -> void:
	var t := 13.0
	var az = 20.0
	var pitch := 12.0
	var layers: Array = []
	if _view.begins_with("shadow"):
		# CL3: тени облаков на земле - земля 40 км с множителем теней (test/cl3_ground.gdshader)
		var gsm := ShaderMaterial.new()
		gsm.shader = load("res://test/cl3_ground.gdshader")
		(_ground.mesh as PlaneMesh).size = Vector2(40000, 40000)
		_ground.material_override = gsm
		if OS.get_environment("CL_NOSHADOW") != "":
			_sky.cloud_shadows = false
	match _view:
		"shadow_top":
			layers = [CU.merged({"coverage": 0.45, "wind_speed": 12.0}, true)]
			t = 11.0
			az = 200.0
			pitch = -50.0
			_cam.position = Vector3(0, 400.0, 0)
		"shadow_low":
			layers = [CU.merged({"coverage": 0.45, "wind_speed": 12.0}, true)]
			t = 15.0
			az = 300.0
			pitch = 4.0
			_cam.position = Vector3(0, 40.0, 0)
		"noon_cu":
			layers = [CU, CI.merged({"coverage": 0.2}, true)]
			az = 110.0
			pitch = 10.0
		"overcast":
			_sky.apply_preset("rain_ns")
			layers = _sky.get_cloud_layers()
			pitch = 14.0
		"overcast_sc":
			layers = [SC.merged({"coverage": 1.0, "thickness": 800}, true)]
			pitch = 14.0
		"overcast_sun":
			layers = [SC.merged({"coverage": 0.92, "thickness": 900}, true), AC.merged({"coverage": 0.8}, true)]
			az = "sun"
			pitch = 18.0
			t = 15.5
		"sunset":
			layers = [SC.merged({"coverage": 0.45}, true), AC, CI]
			t = -2.0
			az = "sun"
			pitch = 9.0
		"sunrise":
			layers = [CU.merged({"coverage": 0.4}, true), AC.merged({"coverage": 0.4}, true), CI.merged({"coverage": 0.3}, true)]
			t = -3.0
			az = "sun+35"
			pitch = 9.0
		"dusk":
			layers = [SC.merged({"coverage": 0.5}, true), AC, CI]
			t = -(-3.0) * 0.0 - 100.0      # по высоте солнца -3°
			az = "sun"
			pitch = 10.0
		"cirrus":
			layers = [CUH, CI.merged({"coverage": 0.55}, true), CI.merged({"species": "uncinus", "coverage": 0.4, "base": 8000, "seed": 7}, true)]
			az = 330.0
			pitch = 30.0
		"sea_sunset":
			# отражение облаков в море (куб отражений - марш в шейдере неба) рядом с самими облаками
			layers = [SC.merged({"coverage": 0.45}, true), AC, CI]
			t = -2.0
			az = "sun+35"
			pitch = 4.0
			_ground.visible = false
			_cam.position = Vector3(0, 30.0, 0)
		"sea_noon":
			layers = [CU, CI.merged({"coverage": 0.2}, true)]
			az = 110.0
			pitch = 2.0
			_ground.visible = false
			_cam.position = Vector3(0, 30.0, 0)
		"night":
			layers = [SC.merged({"coverage": 0.5}, true), CI]
			t = 22.5
			az = 150.0
			pitch = 25.0
		"storm":
			_sky.apply_preset("thunderstorm")
			layers = _sky.get_cloud_layers()
			az = 60.0
			pitch = 10.0
	if layers.is_empty() and not _sky.cloud_layers.is_empty():
		layers = _sky.get_cloud_layers()
	var full: Array = []
	var cov_k := float(OS.get_environment("CL_COV")) if OS.get_environment("CL_COV") != "" else 0.0
	for l in layers:
		var ll: Dictionary = l.duplicate()
		if cov_k > 0.0 and full.is_empty():
			ll["coverage"] = cov_k          # CL_COV: покрытие первого слоя (проверка скачков)
		full.append(CloudLayers.make(str(ll["genus"]), ll))
	_sky.set_cloud_layers(full)
	if t == -2.0:
		t = _sky.time_for_elevation(2.0, true)
	elif t == -3.0:
		t = _sky.time_for_elevation(3.0, false)
	elif t == -100.0:
		t = _sky.time_for_elevation(-3.0, true)
	_sky.time_of_day = t
	_sky.update_now()
	var sd := _sky.sun_direction()
	var dir: Vector3
	var pr := deg_to_rad(pitch)
	if str(az).begins_with("sun"):
		var h := Vector3(sd.x, 0.0, sd.z).normalized()
		if str(az) == "sun+35":
			h = h.rotated(Vector3.UP, deg_to_rad(-35.0))
		dir = h * cos(pr) + Vector3.UP * sin(pr)
	else:
		var a := deg_to_rad(float(az))
		dir = Vector3(sin(a), 0.0, -cos(a)) * cos(pr) + Vector3.UP * sin(pr)
	_cam.look_at(_cam.global_position + dir, Vector3.UP)
	# CL_RUN=1: время идёт x3600 и снос x4 (перепроекция облаков в динамике)
	if OS.get_environment("CL_RUN") != "":
		_sky.paused = false
		_sky.time_scale = 3600.0
		_sky.cloud_drift_scale = 4.0


func _process(d: float) -> bool:
	_n += 1
	if _n > 1 and OS.get_environment("CL_RUN") != "" and d > 0.0:
		# как при 60 кадрах/с: x3600 и снос x4 за кадр (llvmpipe рисует кадр сотни мс)
		_sky.time_scale = 3600.0 / 60.0 / d
		_sky.cloud_drift_scale = 4.0 / 60.0 / d
	if _n == 1:
		_setup()
	if _n == 20:
		_t0 = Time.get_ticks_usec()
	if _n < _frames:
		return false
	if _frames > 20:
		print("cl_shot: ms/frame %.1f" % ((Time.get_ticks_usec() - _t0) * 0.001 / float(_frames - 20)))
	var img := get_root().get_texture().get_image()
	img.save_png(_out)
	# CL_DUMP=1: сырые линейные облака (rgba16f) рядом со снимком - для калибровки
	if OS.get_environment("CL_DUMP") != "" and _sky.gpu_clouds():
		var rid: RID = _sky.clouds.texture_rid()
		var data := RenderingServer.get_rendering_device().texture_get_data(rid, 0)
		var f := FileAccess.open(_out + ".raw", FileAccess.WRITE)
		f.store_32(_sky.clouds._size.x)
		f.store_32(_sky.clouds._size.y)
		f.store_buffer(data)
	print("cl_shot: sun_dir=", _sky.sun_direction(), " cam_fwd=", -_cam.global_transform.basis.z, " cos=",
		snappedf(_sky.sun_direction().dot(-_cam.global_transform.basis.z), 0.01))
	if _view.begins_with("shadow"):
		print("cl_shot: shadow rect=", _sky.clouds.shadow_rect if _sky.clouds else null)
	print("cl_shot: ", _out, " view=", _view, " gpu=", _sky.gpu_clouds(), " sun=", snappedf(_sky.sun_elevation(), 0.1),
		" cover=", snappedf(float(_sky.sky_summary["cover"]), 0.01), " exposure=", snappedf(_ex.current, 0.01))
	return true
