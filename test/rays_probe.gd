extends SceneTree
## GR2: ForestRaysEffect в контейнере (xvfb): плоская земля, полог LAI 5 на 8..20 м с круглыми окнами r 5 м через 30 м,
## солнце 35°; кадр без эффекта и с ним -> /tmp/rays_0.png, /tmp/rays_1.png, средняя добавка.
##   xvfb-run -a -s "-screen 0 640x360x24" godot --resolution 640x360 --path . -s test/rays_probe.gd
var _n := 0
var _fx: ForestRaysEffect
var _lf: TerraLocalFog
var _trees: Node3D
var _sun: DirectionalLight3D
var _m0 := 0.0
var _im_a: Image = null

func _init() -> void:
	var root := Node3D.new()
	get_root().add_child(root)
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.5, 0.6, 0.8)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.1, 0.12, 0.14)
	we.environment = env
	root.add_child(we)
	_sun = DirectionalLight3D.new()
	_sun.rotation_degrees = Vector3(-35, 0, 0)
	_sun.light_energy = 1.75
	root.add_child(_sun)
	var g := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(800, 800)
	g.mesh = pm
	root.add_child(g)
	var cam := Camera3D.new()
	cam.position = Vector3(0, 1.7, 0)
	cam.rotation_degrees = Vector3(8, 90, 0)
	cam.far = 1000.0
	root.add_child(cam)
	cam.make_current()
	_fx = ForestRaysEffect.new()
	var comp := Compositor.new()
	comp.compositor_effects = [_fx] as Array[CompositorEffect]
	if "envcomp=1" in OS.get_cmdline_user_args():
		we.compositor = comp
		cam.compositor = Compositor.new()       # как TerraUnderwater: свой компоновщик камеры
	else:
		cam.compositor = comp
	_lf = TerraLocalFog.new()
	_lf.height_fn = func(_x: float, _z: float) -> float: return 0.0
	_lf.camera = cam
	root.add_child(_lf)
	_lf.haze = 0.0001
	_trees = Node3D.new()
	_trees.set_script(load("res://test/rays_fake_trees.gd"))
	root.add_child(_trees)
	var N := 256
	var img := Image.create(N, N, false, Image.FORMAT_RGBAH)
	for z in N:
		for x in N:
			var w := Vector2(x - N / 2 + 0.5, z - N / 2 + 0.5)
			var cc := Vector2(round(w.x / 30.0) * 30.0, round(w.y / 30.0) * 30.0)
			var L := 0.0 if w.distance_to(cc) < 5.0 else 5.0
			img.set_pixel(x, z, Color(L, L * 8.0, L * 20.0, 0.0))
	img.generate_mipmaps()
	var rd := RenderingServer.get_rendering_device()
	var tf := RDTextureFormat.new()
	tf.width = N
	tf.height = N
	tf.mipmaps = img.get_mipmap_count() + 1
	tf.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	tf.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	_trees.set("_cmap_tex", rd.texture_create(tf, RDTextureView.new(), [img.get_data()]))
	_trees.set("_cmap_rect", Vector4(-N / 2, -N / 2, N, 1.0))
	_trees.set("canopy_size", N)

func _process(_d: float) -> bool:
	_n += 1
	if _n == 60:
		_lf.haze = 0.015
	if _n > 60:
		var ok := _fx.drive(_sun, _lf, _trees, 0.0005)
		_fx.strength = 0.0 if _n < 150 else (-20.0 if "dbg=1" in OS.get_cmdline_user_args() else 1.0)
		if _n == 61:
			print("drive ", ok, " field ", _lf.field_rect, " crect ", _fx.canopy_rect)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("temporal="):
			_fx.temporal = float(a.substr(9))
	if _n == 236:
		_im_a = get_root().get_texture().get_image()
	if _n == 140 or _n == 240:
		var im := get_root().get_texture().get_image()
		var s := 0.0
		for y in range(0, im.get_height(), 4):
			for x in range(0, im.get_width(), 4):
				var c := im.get_pixel(x, y)
				s += c.r + c.g + c.b
		s /= float(im.get_height() / 4 * im.get_width() / 4) * 3.0
		print("кадр %d: сила %.1f mean %.4f" % [_n, _fx.strength, s])
		if _n == 240 and _im_a != null:
			var dd := 0.0
			for y in range(0, im.get_height(), 2):
				for x in range(0, im.get_width(), 2):
					dd += absf(im.get_pixel(x, y).r - _im_a.get_pixel(x, y).r)
			print("разница кадров 236/240 (шум): %.5f" % (dd / float(im.get_height() / 2 * im.get_width() / 2)))
		im.save_png("/tmp/rays_%d.png" % (0 if _n == 140 else 1))
	if _n > 250:
		quit(0)
	return false
