extends SceneTree
## Ледники и снег в перспективе: массив горами по стоку → ледник (троги, кары, морены) → снег.
## xvfb-run … -s test/glacier_3d.gd -- out.png [before|after|ice|snow]
var _n := 0
var _out := ""


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0]
	var stage := a[1] if a.size() > 1 else "after"
	var n := 256
	var cell := 40.0
	var flat := PackedFloat32Array()
	flat.resize(n * n)
	flat.fill(400.0)
	var src := TerraErosionJob.envelope_add(flat, n, n, {"kind": "range", "height": 1800.0, "angle": 15.0, "width": 0.4, "length": 0.9})
	var u = ClassDB.instantiate(&"TerraUplift")
	u.call("setup", src, n, n, {"cell": cell, "iters": 140, "maturity": 0.8, "smooth": 0.45, "seed": 4})
	u.call("run", 100000, 0)
	var h: PackedFloat32Array = u.call("get_heights")
	var ice := PackedFloat32Array()
	var snow := PackedFloat32Array()
	if stage != "before":
		var g = ClassDB.instantiate(&"TerraGlacier")
		var t0 := Time.get_ticks_msec()
		g.call("setup", h, n, n, {"cell": cell, "ela_frac": 0.45, "depth": 320.0, "iters": 60,
			"keep_ice": stage == "ice"})
		g.call("run", 1000, 0)
		print("glacier ms ", Time.get_ticks_msec() - t0, " ela ", g.call("ela"))
		h = g.call("get_heights")
		ice = g.call("get_flow")
	if stage == "snow":
		var lo := INF
		var hi := -INF
		for v in h:
			lo = minf(lo, v)
			hi = maxf(hi, v)
		snow = TerraNative.core().call("snow_cover", h, n, n, {"cell": cell, "snowline": lo + (hi - lo) * 0.55,
			"grad": 1.0, "max_depth": 8.0, "wind_dir": 20.0, "drift_dist": 300.0, "cornice": 4.0})
		for k in h.size():
			h[k] += snow[k]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half := n * cell * 0.5
	var lo2 := INF
	var hi2 := -INF
	for v in h:
		lo2 = minf(lo2, v)
		hi2 = maxf(hi2, v)
	for j in n - 1:
		for i in n - 1:
			for q in [[i, j], [i + 1, j], [i, j + 1], [i + 1, j], [i + 1, j + 1], [i, j + 1]]:
				var k: int = q[1] * n + q[0]
				var t := (h[k] - lo2) / (hi2 - lo2)
				var c := Color(0.28, 0.36, 0.2).lerp(Color(0.42, 0.4, 0.36), smoothstep(0.1, 0.35, t))
				if not ice.is_empty() and stage == "ice" and ice[k] > 3.0:
					c = Color(0.82, 0.88, 0.95)
				if not snow.is_empty():
					c = c.lerp(Color(0.95, 0.96, 0.98), clampf(snow[k] / 1.5, 0.0, 1.0))
				st.set_color(c)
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
	sun.rotation_degrees = Vector3(-30, -140, 0)
	sun.light_energy = 1.25
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 30000.0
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
	cam.far = 60000.0
	cam.fov = 50.0
	root.add_child(cam)
	cam.look_at_from_position(Vector3(-1500, 6500, 9800), Vector3(0, 900, -300))
	cam.make_current()


func _process(_d: float) -> bool:
	_n += 1
	if _n == 6:
		get_root().get_texture().get_image().save_png(_out)
		print("saved ", _out)
		return true
	return false
