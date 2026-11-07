extends SceneTree
## Хвоя вблизи: godot --path . -s test/needle_shot.gd -- <out.png> [вид] [расстояние камеры, м]
## NEAR=0 — без хвоинок (карточки); AGE — возраст; WIND — ветер; BACK=1 — против солнца.
var _f := 0
var _out := ""
var _pl: TerraPlant
var _cam: Camera3D
var _dist := 1.2
func _init():
	var a := OS.get_cmdline_user_args()
	_out = a[0]
	var id := a[1] if a.size() > 1 else "spruce"
	_dist = float(a[2]) if a.size() > 2 else 1.2
	var root := Node3D.new()
	get_root().add_child(root)
	_pl = TerraPlant.new()
	_pl.species = id
	_pl.age = float(OS.get_environment("AGE")) if OS.get_environment("AGE") != "" else 0.55
	_pl.wind = float(OS.get_environment("WIND")) if OS.get_environment("WIND") != "" else 0.0
	_pl.near_distance = float(OS.get_environment("NEAR")) if OS.get_environment("NEAR") != "" else 4.0
	root.add_child(_pl)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(200, 200)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.33, 0.36, 0.24)
	ground.material_override = gm
	root.add_child(ground)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	e.sky = Sky.new()
	e.sky.sky_material = ProceduralSkyMaterial.new()
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, 160 if OS.get_environment("BACK") != "" else -30, 0)
	sun.shadow_enabled = true
	root.add_child(sun)
	_cam = Camera3D.new()
	_cam.fov = 55.0
	_cam.near = 0.02
	root.add_child(_cam)
	_cam.make_current()
func _process(_d):
	_f += 1
	if _f == 4:
		# кисть на краю кроны на трети высоты кроны — камера снаружи
		var H := _pl.height()
		var best := Vector3.ZERO
		var br := -1.0
		var n := 0
		for vd in _pl.near_data.get("multimeshes", []):
			var pos: PackedVector3Array = vd["pos"]
			for q in range(0, pos.size(), 7):
				var o := pos[q]
				n += 1
				if absf(o.y - H * 0.45) < H * 0.08:
					var r := Vector2(o.x, o.z).length()
					if r > br:
						br = r
						best = o
		var out := Vector3(best.x, 0, best.z).normalized()
		_cam.look_at_from_position(best + out * _dist + Vector3(0, 0.25, 0) + out.cross(Vector3.UP) * 0.3, best)
		print("tufts ", n * 7, " at ", best, " H ", H, " near keys ", _pl.near_data.keys(), " mm ", (_pl.near_data.get("multimeshes", []) as Array).size(), " nodes ", _pl._near.size())
		var t0 := Time.get_ticks_usec()
		_pl.update_near(_pl.global_transform.affine_inverse() * _cam.global_position)
		print("near tufts ", _pl.last_near_tufts, " update ms ", (Time.get_ticks_usec() - t0) / 1000.0)
	if _f == 14:
		get_root().get_texture().get_image().save_png(_out)
		print("shot")
		quit()
	return false
