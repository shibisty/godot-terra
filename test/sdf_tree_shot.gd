extends SceneTree
## V1: эталонный можжевельник из SDF с корой из объёма (POM). godot --path . -s test/sdf_tree_shot.gd -- <out.png> [cell] [view]
var _n := 0
var _out := ""
func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0] if a.size() > 0 else "/tmp/claude-0/shots/sdf_tree.png"
	var cell := float(a[1]) if a.size() > 1 else 0.02
	var view := a[2] if a.size() > 2 else "wide"
	var root := Node3D.new()
	get_root().add_child(root)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.12, 0.12, 0.13)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.6, 0.62, 0.68)
	e.ambient_light_energy = 0.45
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	e.ssao_enabled = true
	env.environment = e
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, -30, 0)
	sun.light_energy = 1.6
	sun.shadow_enabled = true
	sun.shadow_normal_bias = 2.5   # иначе полосы «акне» тени на гладком стволе
	sun.directional_shadow_max_distance = 30.0
	root.add_child(sun)
	var g := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(30, 30)
	g.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.3, 0.3, 0.31)
	gm.roughness = 0.95
	g.material_override = gm
	root.add_child(g)
	var t0 := Time.get_ticks_msec()
	var tr := TerraSdfTree.build(TerraSdfTree.juniper_reference(1), {"cell": cell, "smooth": 0.09, "knobs": 0.12, "knob_scale": 0.35})
	print("sdf ", Time.get_ticks_msec() - t0, " ms ", {"verts": tr["verts"], "tris": tr["tris"], "blocks": tr["blocks"], "ms": tr["ms"]})
	var p := TerraVolume.preset("juniper_grown")
	p["res"] = 384
	var maps := TerraVolume.bake(p)
	var mi := MeshInstance3D.new()
	mi.mesh = tr["mesh"]
	var m := TerraVolume.material(maps, load("res://addons/terra/shaders/terra_trunk_pom.gdshader"))
	m.set_shader_parameter("ground_y", 0.0)
	m.set_shader_parameter("dead_amount", float(OS.get_environment("DEAD")) if OS.get_environment("DEAD") != "" else 0.3)
	if OS.get_environment("JMIX") != "":
		m.set_shader_parameter("junction_mix", float(OS.get_environment("JMIX")))
	mi.material_override = m
	root.add_child(mi)
	var cam := Camera3D.new()
	cam.fov = 45
	root.add_child(cam)
	if view == "close":
		cam.look_at_from_position(Vector3(-0.2, 0.9, 1.6), Vector3(-0.75, 0.6, 0.0))
	elif view == "base":
		cam.look_at_from_position(Vector3(1.9, 0.7, 2.0), Vector3(1.1, 0.15, 0.4))
	else:
		cam.look_at_from_position(Vector3(0.4, 3.6, 6.8), Vector3(-0.3, 1.0, 0.0))
	cam.make_current()
func _process(_d: float) -> bool:
	_n += 1
	if _n == 15:
		get_root().get_texture().get_image().save_png(_out)
		print("shot")
		return true
	return false
