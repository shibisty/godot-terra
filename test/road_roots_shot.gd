extends SceneTree
## Корни под дорогой: godot --path . -s test/road_roots_shot.gd -- <out.png> [asphalt|dirt] [старение] [вид]
## Прямая дорога, по краям — деревья; корни поднимают полотно, трещины, корни сквозь покрытие.
var _f := 0
var _out := ""
var _road: TerraRoad
var _plants := []
func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0] if a.size() > 0 else "/tmp/claude-0/shots/road_roots.png"
	var preset := a[1] if a.size() > 1 else "asphalt"
	var age := float(a[2]) if a.size() > 2 else 0.8
	var sp_id := a[3] if a.size() > 3 else "oak"
	var root := Node3D.new()
	get_root().add_child(root)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	e.sky = Sky.new()
	e.sky.sky_material = ProceduralSkyMaterial.new()
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	e.ssao_enabled = true
	env.environment = e
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-28, 40, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 80.0
	root.add_child(sun)
	var g := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(200, 200)
	g.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.3, 0.33, 0.2)
	g.material_override = gm
	root.add_child(g)
	# деревья у края: корни стелются (поверхностные — под полотном)
	var sp := TerraPlantLab.spec(sp_id)
	sp["roots"]["surface"] = 0.6
	sp["roots"]["length"] = float(sp["roots"].get("length", 0.3)) * 1.3
	for i in 4:
		var p := TerraPlant.new()
		p.spec_override = sp
		p.species = sp_id
		p.age = 0.95
		p.seed = 5 + i
		p.wind = 0.0
		p.position = Vector3(-12.0 + i * 8.0, 0.0, 4.6 if i % 2 == 0 else -4.8)
		root.add_child(p)
		_plants.append(p)
	_road = TerraRoad.new()
	_road.preset = preset
	_road.aging = age
	_road.step_along = 0.2
	_road.step_across = 0.1
	var c := Curve3D.new()
	c.add_point(Vector3(-25, 0, 0))
	c.add_point(Vector3(25, 0, 0))
	_road.curve = c
	root.add_child(_road)
	_road.rebuild()
	var cam := Camera3D.new()
	cam.fov = 55.0
	root.add_child(cam)
	cam.look_at_from_position(Vector3(-17.0, 2.2, 1.5), Vector3(-6.0, 0.0, 0.5))
	cam.make_current()
func _process(_d: float) -> bool:
	_f += 1
	if _f == 2:
		for p in _plants:
			p.rebuild()
			print("дерево: корней %d, линий %d" % [int(p.stats.get("roots", 0)), p.root_lines.size()])
	if _f == 3:
		_road.rebuild()
		if OS.get_cmdline_user_args().has("debug"):
			(_road.get_node("RoadMesh") as MeshInstance3D).get_active_material(0).set_shader_parameter("debug_view", 3)
		print("дорога: ", _road.last_stats)
	if _f == 10:
		get_root().get_texture().get_image().save_png(_out)
		print("shot ", _out)
		return true
	return false
