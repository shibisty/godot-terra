extends SceneTree
## 13.11: след в траве (контейнер, xvfb): поле осоки, по диагонали — полоса примятой травы (карта terra_trample), часть
## — свежая, часть — старая (почти поднялась).
## xvfb-run -a -s "-screen 0 1280x720x24" godot --resolution 1280x720 --path . --rendering-driver vulkan -s test/trample_shot.gd -- [out.png] [вид]

var _out := "/tmp/trample.png"
var _sp := "sedge"
var _n := 0
var _tex: ImageTexture


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		_out = a[0]
	if a.size() > 1:
		_sp = a[1]
	var root3 := Node3D.new()
	get_root().add_child(root3)
	var we := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.55, 0.68, 0.85)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.5, 0.55, 0.6)
	e.tonemap_mode = Environment.TONE_MAPPER_AGX
	we.environment = e
	root3.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	sun.shadow_enabled = true
	root3.add_child(sun)
	var gm := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(60, 60)
	gm.mesh = pm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.22, 0.2, 0.12)
	gm.material_override = mat
	root3.add_child(gm)
	var r := TerraPlantLab.make(_sp, 1.0, 1.0, 3, 0, {"death": 0, "mutation": 0})
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = r["mesh"]
	var step := 0.35
	var n := 40
	mm.instance_count = n * n
	var rng := RandomNumberGenerator.new()
	for i in n * n:
		var x := (i % n - n * 0.5) * step + rng.randf_range(-0.12, 0.12)
		var z := (i / n - n * 0.5) * step + rng.randf_range(-0.12, 0.12)
		mm.set_instance_transform(i, Transform3D(Basis(Vector3.UP, rng.randf() * TAU), Vector3(x, 0, z)))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	root3.add_child(mmi)
	# карта следа: полоса по x от -6 до 6 при z = 0.3x (шаг — вдоль полосы); левая половина — свежая, правая — 70 с назад
	var cell := 0.33
	var img := Image.create(256, 256, false, Image.FORMAT_RGBAF)
	var now := 100.0
	var ang := atan2(0.3, 1.0)
	for k in 400:
		var x := -6.0 + 12.0 * float(k) / 399.0
		var p := Vector2(x, 0.3 * x)
		for dy in range(-2, 3):
			for dx in range(-2, 3):
				var g := (p / cell).floor() + Vector2(dx, dy)
				if ((g + Vector2(0.5, 0.5)) * cell).distance_to(p) > 0.5:
					continue
				var tx := floori(g.x / 256.0)
				var ty := floori(g.y / 256.0)
				img.set_pixel(int(g.x) - tx * 256, int(g.y) - ty * 256, Color(now if x < 0.0 else now - 70.0, ang, float(tx + ty * 4096), 0.0))
	_tex = ImageTexture.create_from_image(img)
	RenderingServer.global_shader_parameter_set(&"terra_trample_p", Vector4(now, cell, 90.0, 0.0))
	if OS.get_environment("TR_ACTOR") != "":
		RenderingServer.global_shader_parameter_set(&"terra_actor", Vector4(2, 0, 2, 1.5))
	var cam := Camera3D.new()
	root3.add_child(cam)
	cam.make_current()
	cam.look_at_from_position(Vector3(0.0, 5.0, -5.0), Vector3(0, 0, 0.0))


func _process(_d: float) -> bool:
	_n += 1
	if _n == 3:
		RenderingServer.global_shader_parameter_set(&"terra_trample", _tex)
	if _n < 12:
		return false
	get_root().get_texture().get_image().save_png(_out)
	print("trample_shot: ", _out)
	return true
