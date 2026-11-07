extends SceneTree
## Рост по шагам (проверка: ветки не висят в воздухе): godot --path . -s test/plant_grow_strip.gd -- <вид> <out.png> [жизненность] [ветер]
var _f := 0
var _out := ""
func _init():
	var a := OS.get_cmdline_user_args()
	var id := a[0] if a.size() > 0 else "pine"
	_out = a[1] if a.size() > 1 else "/tmp/claude-0/shots/grow.png"
	var vit := float(a[2]) if a.size() > 2 else 1.0
	var w := float(a[3]) if a.size() > 3 else 0.25
	var r := TerraPlantLab.make(id, 0.9, vit, 3, 1)
	var H := float(r["stats"]["height"])
	var root := Node3D.new()
	get_root().add_child(root)
	var steps := [0.25, 0.4, 0.55, 0.7, 0.85, 1.0]
	for i in steps.size():
		var mi := MeshInstance3D.new()
		mi.mesh = r["mesh"]
		mi.position = Vector3(i * H * 0.55, 0, 0)
		root.add_child(mi)
		TerraPlant.set_instance_state(mi, {"grow": steps[i], "wind": w, "gust": 1.0})
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	e.sky = Sky.new()
	e.sky.sky_material = ProceduralSkyMaterial.new()
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.environment = e
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35, -30, 0)
	root.add_child(sun)
	var x := (steps.size() - 1) * H * 0.55
	var cam := Camera3D.new()
	cam.fov = 30.0
	root.add_child(cam)
	cam.look_at_from_position(Vector3(x * 0.5, H * 0.5, x * 1.3), Vector3(x * 0.5, H * 0.45, 0))
	cam.make_current()
func _process(_d):
	_f += 1
	if _f == 30:
		get_root().get_texture().get_image().save_png(_out)
		print("shot ", _out)
		return true
	return false
