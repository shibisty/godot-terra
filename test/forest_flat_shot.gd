extends SceneTree
## Зоны растительности на ровной земле с дорогой (быстрый кадр): godot --path . -s test/forest_flat_shot.gd -- <out.png> [zones]
var _f: TerraForest
var _out := ""
var _n := 0
func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0] if a.size() > 0 else "/tmp/claude-0/shots/forest_flat.png"
	var root := Node3D.new()
	get_root().add_child(root)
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
	sun.rotation_degrees = Vector3(-40, -35, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 250.0
	root.add_child(sun)
	var g := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(1000, 1000)
	g.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.32, 0.35, 0.22)
	g.material_override = gm
	root.add_child(g)
	var road := TerraRoad.new()
	var c := Curve3D.new()
	c.add_point(Vector3(-20, 0, 50))
	c.add_point(Vector3(140, 0, 70))
	road.curve = c
	road.preset = "dirt"
	road.aging = 0.5
	root.add_child(road)
	_f = TerraForest.new()
	var z0 := TerraForest.default_zone(0)
	z0["name"] = "Сосняк"
	z0["species"] = [{"id": "pine", "p": 0.75}, {"id": "birch", "p": 0.15}]
	z0["min_dist"] = 4.0
	z0["max_dist"] = 7.0
	z0["variants"] = 3
	var z1 := TerraForest.default_zone(1)
	z1["name"] = "Березняк"
	z1["species"] = [{"id": "birch", "p": 0.55}, {"id": "willow", "p": 0.2}, {"id": "oak", "p": 0.1}]
	z1["min_dist"] = 4.0
	z1["max_dist"] = 11.0
	z1["dead"] = 0.15
	z1["age"] = [0.2, 1.0]
	z1["variants"] = 3
	_f.zones = [z0, z1]
	_f.show_zones = a.has("zones")
	root.add_child(_f)
	_f.paint_circle(40.0, 40.0, 34.0, 0)
	_f.paint_circle(95.0, 70.0, 32.0, 1)
	if a.has("rot"):
		# вторая зона: окраска у своего начала, узел сдвинут, повёрнут и растянут (как гизмо W / E / R)
		var z1n: TerraPlantZone = _f.zone_nodes()[1]
		z1n.raster = {}
		z1n.paint(0.0, 0.0, 26.0, true)
		z1n.position = Vector3(100.0, 0.0, 72.0)
		z1n.rotation.y = deg_to_rad(35.0)
		z1n.scale = Vector3(1.8, 1.0, 0.8)
		z1n.highlight = true
	var cam := Camera3D.new()
	cam.fov = 55.0
	cam.far = 1500.0
	root.add_child(cam)
	cam.look_at_from_position(Vector3(120, 45, 150), Vector3(65, 2, 55))
	cam.make_current()
func _process(_d: float) -> bool:
	_n += 1
	if _n % 100 == 0:
		print("кадр ", _n, " ", _f.stats)
	if (_n > 30 and _f.is_idle()) or _n > 5000:
		_n = -100000
		get_root().get_texture().get_image().save_png(_out)
		print("shot ", _out, " ", _f.stats)
		return true
	return false
