extends SceneTree
## Поверхность коры (ползунки): godot --path . -s test/plant_barkfx_sheet.gd -- <вид> <out.png>
## Слева направо: как есть, мох ×3, лишайник, смола свежая, смола засохшая, повреждения свежие, старые.
var _f := 0
var _out := ""
func _init():
	var a := OS.get_cmdline_user_args()
	var id := a[0] if a.size() > 0 else "pine"
	_out = a[1] if a.size() > 1 else "/tmp/claude-0/shots/barkfx.png"
	var sp := TerraPlantLab.spec(id)
	sp["foliage"]["type"] = "none"
	sp["roots"]["count"] = 0
	var r := TerraPlantLab.make(sp, 0.8, 1.0, 2, 1)
	var root := Node3D.new()
	get_root().add_child(root)
	var cases := [{}, {"moss": 3.0}, {"lichen": 0.9}, {"resin_fresh": 1.0}, {"resin_old": 1.0}, {"damage_fresh": 1.0}, {"damage_old": 1.0}]
	var R := float(r["stats"]["trunk_radius"])
	for i in cases.size():
		var mi := MeshInstance3D.new()
		mi.mesh = r["mesh"]
		mi.position = Vector3(i * R * 3.2, 0, 0)
		root.add_child(mi)
		var st: Dictionary = (cases[i] as Dictionary).duplicate()
		st["wind"] = 0.0
		TerraPlant.set_instance_state(mi, st)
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
	sun.rotation_degrees = Vector3(-30, 20, 0)
	root.add_child(sun)
	var w := (cases.size() - 1) * R * 3.2
	var cam := Camera3D.new()
	cam.fov = 40.0
	root.add_child(cam)
	cam.look_at_from_position(Vector3(w * 0.5, 1.6, w * 0.75 + 1.5), Vector3(w * 0.5, 1.3, 0))
	cam.make_current()
func _process(_d):
	_f += 1
	if _f == 8:
		get_root().get_texture().get_image().save_png(_out)
		print("shot ", _out)
		return true
	return false
