extends SceneTree
## Рост вокруг статики и мутации: godot --path . -s test/plant_obstacle_shot.gd -- <вид> <out.png> <препятствие 0..4> [возраст] [мутация] [стволов]
var _f := 0
var _out := ""
const PANEL := preload("res://addons/terra/editor/terra_plant_panel.gd")
func _init():
	var a := OS.get_cmdline_user_args()
	var id := a[0] if a.size() > 0 else "birch"
	_out = a[1] if a.size() > 1 else "/tmp/claude-0/shots/obstacle.png"
	var kind := int(a[2]) if a.size() > 2 else 1
	var age := float(a[3]) if a.size() > 3 else 0.6
	var mut := int(a[4]) if a.size() > 4 else 0
	var sp := TerraPlantLab.spec(id)
	if a.size() > 5:
		sp["trunk"]["stems"] = int(a[5])
	var r0 := TerraPlantLab.make(sp, age, 1.0, 4, 2, {"mutation": mut})
	var obs := PANEL.preview_obstacles(kind, float(r0["stats"]["trunk_radius"]))
	var r := TerraPlantLab.make(sp, age, 1.0, 4, 0, {"obstacles": obs, "mutation": mut})
	var st: Dictionary = r["stats"]
	print("%s: h %.1f, вросло %d, обходов %d, мутация %d, треуг %d" % [id, st["height"], st.get("engulfed", 0), st.get("deflected", 0), st.get("mutation", 0), st["tris"]])
	var root := Node3D.new()
	get_root().add_child(root)
	var mi := MeshInstance3D.new()
	mi.mesh = r["mesh"]
	root.add_child(mi)
	TerraPlant.set_instance_state(mi, {"wind": 0.0})
	for o in obs:
		root.add_child(PANEL.obstacle_mesh(o))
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
	sun.rotation_degrees = Vector3(-40, -25, 0)
	sun.shadow_enabled = true
	root.add_child(sun)
	var g := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(200, 200)
	g.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.33, 0.35, 0.24)
	g.material_override = gm
	root.add_child(g)
	var cam := Camera3D.new()
	root.add_child(cam)
	var H := float(st["height"])
	match kind:
		1:
			cam.fov = 55.0
			cam.look_at_from_position(Vector3(7.5, 6.5, 8.5), Vector3(0.6, 2.6, 0.0))
		2, 4:
			var R := float(st["trunk_radius"])
			cam.fov = 45.0
			cam.look_at_from_position(Vector3(0.6, 1.4, R + 2.4), Vector3(0.0, 1.0, R * 0.5))
		3:
			cam.fov = 50.0
			cam.look_at_from_position(Vector3(1.6, 1.4, 2.2), Vector3(0.5, 0.1, 0.0))
		_:
			cam.fov = 35.0
			cam.look_at_from_position(Vector3(0.0, H * 0.45, H * 1.6), Vector3(0.0, H * 0.45, 0.0))
	cam.make_current()
func _process(_d):
	_f += 1
	if _f == 8:
		get_root().get_texture().get_image().save_png(_out)
		print("shot ", _out)
		return true
	return false
