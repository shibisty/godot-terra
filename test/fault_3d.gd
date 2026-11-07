extends SceneTree
## Разломы в перспективе на горной стране (спектр + горы по стоку), участок 12.8 км.
## xvfb-run … -s test/fault_3d.gd -- out.png [none|normal|strike|rift|reverse]
var _n := 0
var _out := ""


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0]
	var kind := a[1] if a.size() > 1 else "normal"
	var n := 320
	var cell := 40.0
	var g := TerraGenerator.from_dict({"type": "spectral", "seed": 11, "spec_mask": 0.0, "spec_mid": 0.0,
		"detail_amp": 0.0, "continent_amp": 0.0, "spec_amp": 700.0, "spec_dir": 80.0})
	var h: PackedFloat32Array = g.heights(0, 0, n, cell)
	var u = ClassDB.instantiate(&"TerraUplift")
	u.call("setup", h, n, n, {"cell": cell, "iters": 100, "maturity": 0.4, "smooth": 0.45, "seed": 2})
	u.call("run", 100000, 0)
	h = u.call("get_heights")
	var L := n * cell
	var line := PackedVector2Array([Vector2(L * 0.08, L * 0.52), Vector2(L * 0.5, L * 0.48), Vector2(L * 0.92, L * 0.5)])
	var p := {"cell": cell, "line": line, "scarp": 60.0, "trench": 15.0, "trench_w": 60.0}
	match kind:
		"normal":
			p.merge({"type": "normal", "throw": 350.0, "block": 4000.0})
		"reverse":
			p.merge({"type": "reverse", "throw": 300.0, "block": 6000.0, "scarp": 40.0})
		"strike":
			p.merge({"type": "strike", "offset": 1600.0, "scarp": 80.0})
		"rift":
			p.merge({"type": "rift", "throw": 450.0, "width": 2400.0, "shoulder": 0.35, "block": 2500.0, "scarp": 120.0})
	if kind != "none":
		h = TerraNative.core().call("fault_apply", h, n, n, p)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var lo := INF
	var hi := -INF
	for v in h:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	var half := L * 0.5
	for j in n - 1:
		for i in n - 1:
			for q in [[i, j], [i + 1, j], [i, j + 1], [i + 1, j], [i + 1, j + 1], [i, j + 1]]:
				var k: int = q[1] * n + q[0]
				var t := (h[k] - lo) / (hi - lo)
				st.set_color(Color(0.27, 0.36, 0.2).lerp(Color(0.5, 0.46, 0.4), smoothstep(0.25, 0.7, t)))
				st.add_vertex(Vector3(q[0] * cell - half, h[k], q[1] * cell - half))
	st.generate_normals()
	var root := Node3D.new()
	get_root().add_child(root)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.95
	mi.material_override = m
	root.add_child(mi)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-28, -120, 0)
	sun.light_energy = 1.3
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 40000.0
	root.add_child(sun)
	var we := WorldEnvironment.new()
	var en := Environment.new()
	en.background_mode = Environment.BG_COLOR
	en.background_color = Color(0.62, 0.74, 0.88)
	en.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	en.ambient_light_color = Color(0.55, 0.6, 0.7)
	en.ambient_light_energy = 0.35
	we.environment = en
	root.add_child(we)
	var cam := Camera3D.new()
	cam.far = 80000.0
	cam.fov = 50.0
	root.add_child(cam)
	cam.look_at_from_position(Vector3(-2500, 7000, 11000), Vector3(0, 200, 0))
	cam.make_current()


func _process(_d: float) -> bool:
	_n += 1
	if _n == 6:
		get_root().get_texture().get_image().save_png(_out)
		print("saved ", _out)
		return true
	return false
