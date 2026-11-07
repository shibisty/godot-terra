extends SceneTree
## Вулканы в перспективе на холмистой равнине (спектр), участок 16 км; лава — тёмная.
## xvfb-run … -s test/volcano_3d.gd -- out.png [strato|shield|caldera|cinder]
var _n := 0
var _out := ""


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0]
	var kind := a[1] if a.size() > 1 else "strato"
	var n := 400
	var cell := 40.0
	var g := TerraGenerator.from_dict({"type": "spectral", "seed": 7, "spec_mask": 0.0, "spec_mid": 0.0,
		"detail_amp": 0.0, "continent_amp": 0.0, "spec_amp": 160.0, "spec_dir": 30.0})
	var h: PackedFloat32Array = g.heights(0, 0, n, cell)
	var L := n * cell
	var p := {"cell": cell, "cx": L * 0.5, "cz": L * 0.5, "seed": 4, "gullies": 0.7}
	match kind:
		"strato":
			p.merge({"type": "strato", "height": 2400.0, "radius": 6500.0, "crater_r": 280.0, "crater_d": 160.0,
				"breach": 0.6, "breach_dir": 60.0, "cones": 7, "cone_h": 110.0, "flows": 3, "lava_volume": 1.5e8,
				"lava_yield": 10.0})
		"shield":
			p.merge({"type": "shield", "height": 1100.0, "radius": 7800.0, "crater_r": 900.0, "crater_d": 90.0,
				"gullies": 0.2, "cones": 12, "cone_h": 60.0, "flows": 6, "lava_volume": 2.5e8, "lava_yield": 2.0})
		"caldera":
			p.merge({"type": "caldera", "height": 1900.0, "radius": 7000.0, "caldera_r": 2300.0, "caldera_d": 650.0,
				"cones": 4, "cone_h": 120.0, "flows": 2, "lava_volume": 1.0e8, "lava_yield": 6.0})
	var lava := PackedFloat32Array()
	lava.resize(n * n)
	if kind == "cinder":
		# поле шлаковых конусов
		var rng := RandomNumberGenerator.new()
		rng.seed = 9
		for c in 14:
			var cp := {"cell": cell, "type": "cinder", "height": rng.randf_range(80.0, 260.0), "crater_r": 0.0,
				"cx": rng.randf_range(0.2, 0.8) * L, "cz": rng.randf_range(0.2, 0.8) * L, "gullies": 0.3,
				"seed": c + 1, "flows": 1 if c % 3 == 0 else 0, "lava_volume": 4.0e7, "lava_yield": 3.0,
				"breach": 0.5 if c % 2 == 0 else 0.0, "breach_dir": rng.randf_range(-180.0, 180.0)}
			cp["radius"] = cp["height"] / tan(deg_to_rad(32.0)) + cp["height"] * 0.6
			cp["crater_r"] = cp["height"] * 0.5
			cp["crater_d"] = cp["height"] * 0.3
			var lv: PackedFloat32Array = TerraNative.core().call("volcano_apply", h, n, n, cp.merged({"lava_only": true}))
			h = TerraNative.core().call("volcano_apply", h, n, n, cp)
			for k in n * n:
				lava[k] += lv[k]
	else:
		lava = TerraNative.core().call("volcano_apply", h, n, n, p.merged({"lava_only": true}))
		h = TerraNative.core().call("volcano_apply", h, n, n, p)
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
				var col := Color(0.3, 0.38, 0.2).lerp(Color(0.42, 0.38, 0.34), smoothstep(0.08, 0.3, t))
				col = col.lerp(Color(0.13, 0.12, 0.12), clampf(lava[k] / 2.0, 0.0, 1.0))
				st.set_color(col)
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
	cam.look_at_from_position(Vector3(-3000, 6500 if kind != "cinder" else 4500, 12500), Vector3(0, 400, 0))
	cam.make_current()


func _process(_d: float) -> bool:
	_n += 1
	if _n == 6:
		get_root().get_texture().get_image().save_png(_out)
		print("saved ", _out)
		return true
	return false
