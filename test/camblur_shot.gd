extends SceneTree
## Снимок размытия движением камеры (CameraBlurEffect): камера идёт вперёд и поворачивает / стоит.
## xvfb-run ... -s test/camblur_shot.gd -- out.png [move|still|turn]
var _cam: Camera3D
var _mode := "move"
var _out := ""
var _f := 0
var _fx: CameraBlurEffect

func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0] if a.size() > 0 else "/tmp/cb.png"
	_mode = a[1] if a.size() > 1 else "move"
	var root := Node3D.new()
	get_root().add_child(root)
	var we := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.5, 0.65, 0.85)
	e.ambient_light_color = Color(0.6, 0.6, 0.6)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	we.environment = e
	_fx = CameraBlurEffect.new()
	_fx.enabled = true
	_fx.strength = 0.7
	var comp := Compositor.new()
	comp.compositor_effects = [_fx] as Array[CompositorEffect]
	we.compositor = comp
	root.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	root.add_child(sun)
	var pm := PlaneMesh.new()
	pm.size = Vector2(400, 400)
	var mi := MeshInstance3D.new()
	mi.mesh = pm
	var mat := StandardMaterial3D.new()
	var img := Image.create(64, 64, false, Image.FORMAT_RGB8)
	for y in 64:
		for x in 64:
			img.set_pixel(x, y, Color(0.9, 0.9, 0.9) if ((x / 8 + y / 8) % 2 == 0) else Color(0.2, 0.3, 0.2))
	mat.albedo_texture = ImageTexture.create_from_image(img)
	mat.uv1_scale = Vector3(50, 50, 1)
	mi.material_override = mat
	root.add_child(mi)
	for i in 40:
		var b := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(1, 3, 1)
		b.mesh = bm
		b.position = Vector3((i % 8) * 4.0 - 14.0, 1.5, -6.0 - (i / 8) * 8.0)
		root.add_child(b)
	_cam = Camera3D.new()
	_cam.position = Vector3(0, 1.7, 5)
	root.add_child(_cam)
	_cam.make_current()

func _process(_d: float) -> bool:
	_f += 1
	if _mode == "move":
		_cam.position.z -= 0.25
	elif _mode == "turn":
		_cam.rotate_y(0.02)
	if _f == 20:
		get_root().get_texture().get_image().save_png(_out)
		print("shot ", _out, " active ", _fx.active_last)
		quit()
	return false
