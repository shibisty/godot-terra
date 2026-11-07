extends SceneTree
## Ветер по кадрам (проверка: ветки не рвутся, листья держатся): godot --path . -s test/plant_wind_strip.gd -- <вид> <out_prefix> <ветер> [жизненность] [время года]
var _f := 0
var _pre := ""
var _n := 0
func _init():
	var a := OS.get_cmdline_user_args()
	var id := a[0] if a.size() > 0 else "birch"
	_pre = a[1] if a.size() > 1 else "/tmp/claude-0/shots/wind"
	var w := float(a[2]) if a.size() > 2 else 1.0
	var vit := float(a[3]) if a.size() > 3 else 1.0
	var root := Node3D.new()
	get_root().add_child(root)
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
	var r := TerraPlantLab.make(id, 0.7, vit, 3, 0)
	var mi := MeshInstance3D.new()
	mi.mesh = r["mesh"]
	root.add_child(mi)
	TerraPlant.set_instance_state(mi, {"wind": w})
	TerraPlant.set_instance_state(mi, {"gust": 1.0})
	if a.size() > 4:
		TerraPlant.set_instance_state(mi, {"season": float(a[4])})
	print("отклик ветру ", r["stats"].get("wind_resp"))
	var H := float(r["stats"]["height"])
	var cam := Camera3D.new()
	cam.fov = 35.0
	root.add_child(cam)
	cam.look_at_from_position(Vector3(0, H * 0.5, H * 2.4), Vector3(0, H * 0.5, 0))
	cam.make_current()
func _process(_d):
	_f += 1
	if _f % 9 == 0:
		get_root().get_texture().get_image().save_png("%s_%d.png" % [_pre, _n])
		_n += 1
		if _n == 4:
			return true
	return false
