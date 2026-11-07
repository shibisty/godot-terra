extends SceneTree
## Дюны в перспективе (terracore TerraDunes): участок 1 км (256², шаг 4 м), вид под углом.
## xvfb-run … -s test/dunes_3d.gd -- out.png [barchan|transverse|seif|star] [свипов]
var _n := 0
var _out := ""


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0]
	var kind := a[1] if a.size() > 1 else "transverse"
	var sw := int(a[2]) if a.size() > 2 else 1200
	var n := 256
	var cell := 4.0
	var bed := PackedFloat32Array()
	bed.resize(n * n)
	bed.fill(0.0)
	var cfg: Dictionary = {"barchan": {"sand": 0.7, "winds": [[0.0, 1.0]]}, "transverse": {"sand": 8.0, "winds": [[0.0, 1.0]]},
		"seif": {"sand": 5.0, "winds": [[-65.0, 1.0], [65.0, 1.0]]},
		"star": {"sand": 10.0, "star": true, "star_spacing": 250.0, "winds": [[0.0, 1.0]]}}[kind]
	var p := {"cell": cell, "jump": 2.0, "iters": sw, "seed": 3}
	p.merge(cfg, true)
	var e = ClassDB.instantiate(&"TerraDunes")
	e.call("setup", bed, n, n, p)
	e.call("run", 100000, 0)
	var h: PackedFloat32Array = e.call("get_heights")
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half := n * cell * 0.5
	var sand := Color(0.86, 0.66, 0.42)
	for j in n - 1:
		for i in n - 1:
			for q in [[i, j], [i + 1, j], [i, j + 1], [i + 1, j], [i + 1, j + 1], [i, j + 1]]:
				var k: int = q[1] * n + q[0]
				st.set_color(sand if h[k] > 0.3 else Color(0.62, 0.5, 0.38))
				st.add_vertex(Vector3(q[0] * cell - half, h[k], q[1] * cell - half))
	st.generate_normals()
	var root := Node3D.new()
	get_root().add_child(root)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.9
	mi.material_override = m
	root.add_child(mi)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-24, -60, 0)
	sun.light_energy = 1.3
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 3000.0
	root.add_child(sun)
	var we := WorldEnvironment.new()
	var en := Environment.new()
	en.background_mode = Environment.BG_COLOR
	en.background_color = Color(0.7, 0.8, 0.92)
	en.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	en.ambient_light_color = Color(0.6, 0.62, 0.7)
	en.ambient_light_energy = 0.35
	we.environment = en
	root.add_child(we)
	var cam := Camera3D.new()
	cam.fov = 50.0
	cam.far = 5000.0
	root.add_child(cam)
	cam.look_at_from_position(Vector3(-80, 260, 620), Vector3(0, 0, -60))
	cam.make_current()


func _process(_d: float) -> bool:
	_n += 1
	if _n == 6:
		get_root().get_texture().get_image().save_png(_out)
		print("saved ", _out)
		return true
	return false
