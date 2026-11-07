extends SceneTree
## Голая крона снизу (форма ветвей): godot --path . -s test/plant_bare_shot.gd -- <вид> <out.png> [возраст]
var _f := 0
var _out := ""
func _init():
	var a := OS.get_cmdline_user_args()
	var id := a[0] if a.size() > 0 else "oak"
	_out = a[1] if a.size() > 1 else "/tmp/claude-0/shots/bare.png"
	var sp := TerraPlantLab.spec(id)
	sp["foliage"]["type"] = "none"
	sp.erase("flowers")
	sp.erase("fruits")
	var r := TerraPlantLab.make(sp, float(a[2]) if a.size() > 2 else 0.95, 1.0, 5, 0)
	var st: Dictionary = r["stats"]
	print("%s: h %.1f, отклонено от чужих ветвей %d, листьев внутри не поставлено %d" % [id, st["height"], st.get("avoided", 0), st.get("culled", 0)])
	var root := Node3D.new()
	get_root().add_child(root)
	var mi := MeshInstance3D.new()
	mi.mesh = r["mesh"]
	root.add_child(mi)
	TerraPlant.set_instance_state(mi, {"wind": 0.0})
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
	sun.rotation_degrees = Vector3(-50, -30, 0)
	root.add_child(sun)
	var H := float(st["height"])
	var cam := Camera3D.new()
	cam.fov = 60.0
	root.add_child(cam)
	cam.look_at_from_position(Vector3(H * 0.15, H * 0.2, H * 0.35), Vector3(0, H * 0.75, 0))
	cam.make_current()
func _process(_d):
	_f += 1
	if _f == 8:
		get_root().get_texture().get_image().save_png(_out)
		print("shot ", _out)
		return true
	return false
