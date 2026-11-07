extends SceneTree
## Состояния экземпляра (без пересборки): обычное, буря, рост 0.4, приминание, слом.
var _f := 0
var _out := ""
var _ps := []
func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0] if a.size() > 0 else "/tmp/states.png"
	var id := a[1] if a.size() > 1 else "birch"
	var root := Node3D.new()
	get_root().add_child(root)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	e.sky = Sky.new()
	e.sky.sky_material = ProceduralSkyMaterial.new()
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35, -30, 0)
	sun.shadow_enabled = true
	root.add_child(sun)
	var g := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(3000, 3000)
	g.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.33, 0.36, 0.24)
	g.material_override = gm
	root.add_child(g)
	for i in 5:
		var p := TerraPlant.new()
		p.species = id
		p.age = 0.45
		p.seed = 5
		p.wind = 0.0
		p.position = Vector3(i * 11.0, 0, 0)
		root.add_child(p)
		_ps.append(p)
	var cam := Camera3D.new()
	cam.fov = 30
	root.add_child(cam)
	cam.position = Vector3(22, 7, 62)
	cam.look_at(Vector3(22, 6, 0))
	cam.make_current()
func _process(_d: float) -> bool:
	_f += 1
	if _f == 4:
		var H: float = _ps[0].height()
		_ps[1].wind = 1.0
		_ps[1].gust = 0.0
		_ps[2].grow = 0.4
		_ps[3].bend = 0.8
		_ps[3].bend_dir_deg = 0.0
		_ps[4].break_height = H * 0.45
		_ps[4].break_angle = 1.3
		_ps[4].break_dir_deg = 0.0
		print("H ", H)
	if _f == 12:
		get_root().get_texture().get_image().save_png(_out)
		print("shot ", _out)
		return true
	return false
