extends SceneTree
## WT9: сдвиг плавающего начала (TerraOrigin) под открытым морем - рисунок волн и пены не должен прыгать.
## Море на паузе (время стоит), кадр A; сдвиг начала на (1024, 0, 2048) м (камера в группе TerraOrigin - переносится);
## кадр B. Разница A/B - средняя по пикселям (0..255); для сравнения - разница двух кадров без сдвига (шум кадров).
## xvfb-run -a -s "-screen 0 960x540x24" godot --resolution 960x540 --path . -s test/water_origin_shot.gd -- out_prefix

var _out := "/tmp/wo"
var _ocean: TerraOcean
var _cam: Camera3D
var _origin: TerraOrigin
var _f := 0
var _imgs: Array[Image] = []


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		_out = a[0]
	var root := Node3D.new()
	get_root().add_child(root)
	_origin = TerraOrigin.new()
	_origin.name = "Origin"
	root.add_child(_origin)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.22, 0.42, 0.72)
	sm.sky_horizon_color = Color(0.62, 0.72, 0.82)
	sky.sky_material = sm
	e.background_mode = Environment.BG_SKY
	e.sky = sky
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-24.0, 150.0, 0.0)
	root.add_child(sun)
	_cam = Camera3D.new()
	_cam.far = 20000.0
	_cam.position = Vector3(300.0, 9.0, -200.0)
	_cam.add_to_group(TerraOrigin.GROUP)
	root.add_child(_cam)
	_cam.basis = Basis.looking_at(Vector3(0.5, -0.16, -1.0), Vector3.UP)
	_cam.make_current()
	_ocean = TerraOcean.new()
	_ocean.beaufort = 7.0
	_ocean.wind_from = 250.0
	root.add_child(_ocean)


func _process(_d: float) -> bool:
	_f += 1
	if _f == 60:
		_ocean.paused = true
	if _f in [80, 90, 110]:
		var img := get_root().get_texture().get_image()
		img.save_png("%s_%d.png" % [_out, _imgs.size()])
		_imgs.append(img)
		if _f == 90:
			_origin.shift_by(Vector3(1024.0, 0.0, 2048.0))
			print("shift: origin ", _origin.origin_x, ", ", _origin.origin_z, " cam ", _cam.position)
	if _f > 110:
		print("noise (no shift) A-A' %.3f" % _diff(_imgs[0], _imgs[1]))
		print("shift A'-B %.3f" % _diff(_imgs[1], _imgs[2]))
		return true
	return false


func _diff(a: Image, b: Image) -> float:
	var s := 0.0
	var n := 0
	for y in range(0, a.get_height(), 3):
		for x in range(0, a.get_width(), 3):
			var c1 := a.get_pixel(x, y)
			var c2 := b.get_pixel(x, y)
			s += absf(c1.r - c2.r) + absf(c1.g - c2.g) + absf(c1.b - c2.b)
			n += 3
	return s / n * 255.0
