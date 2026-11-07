extends SceneTree
## Мутации в ряд: godot --path . -s test/plant_mutation_sheet.gd -- <вид> <out.png>
var _f := 0
var _out := ""
func _init():
	var a := OS.get_cmdline_user_args()
	var id := a[0] if a.size() > 0 else "birch"
	_out = a[1] if a.size() > 1 else "/tmp/claude-0/shots/mutations.png"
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
	sun.rotation_degrees = Vector3(-35, -30, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 250.0
	root.add_child(sun)
	var g := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(4000, 4000)
	g.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.33, 0.36, 0.24)
	g.material_override = gm
	root.add_child(g)
	var x := 0.0
	var H := 1.0
	for m in 8:
		var r := TerraPlantLab.make(id, 0.85, 1.0, 21, 1, {"mutation": m})
		var st: Dictionary = r["stats"]
		var w := float(st["crown_radius"]) * 2.0 + 2.0
		if m == 3:
			w += float(st["height"]) * 0.25
		x += w * 0.5
		var mi := MeshInstance3D.new()
		mi.mesh = r["mesh"]
		mi.position = Vector3(x, 0, 0)
		root.add_child(mi)
		TerraPlant.set_instance_state(mi, {"wind": 0.0})
		x += w * 0.5
		H = maxf(H, float(st["height"]))
		print("%d %s: h %.1f мутация %d" % [m, TerraPlantLab.MUTATIONS[m], st["height"], st.get("mutation", 0)])
	var cam := Camera3D.new()
	cam.fov = 30.0
	root.add_child(cam)
	var vs := Vector2(DisplayServer.window_get_size())
	var hf := 2.0 * atan(tan(deg_to_rad(15.0)) * vs.x / maxf(1.0, vs.y))
	var dist := maxf(x * 0.5 / tan(hf * 0.5), H * 0.62 / tan(deg_to_rad(15.0))) * 1.05
	cam.far = dist * 4.0
	cam.look_at_from_position(Vector3(x * 0.5, H * 0.45, dist), Vector3(x * 0.5, H * 0.42, 0))
	cam.make_current()
func _process(_d):
	_f += 1
	if _f == 8:
		get_root().get_texture().get_image().save_png(_out)
		print("shot ", _out)
		return true
	return false
