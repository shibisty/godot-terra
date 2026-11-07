extends SceneTree
## Горы по стоку в перспективе: сетка из высот (цвет по высоте и уклону), солнце, вид под углом.
## xvfb-run … -s test/uplift_3d.gd -- out.png [dome|range|spectral] [maturity]
var _n := 0
var _out := ""


func _mesh(h: PackedFloat32Array, n: int, cell: float, hscale: float, lay := PackedFloat32Array(), hards := []) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var lo := INF
	var hi := -INF
	for v in h:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	var pos := PackedVector3Array()
	var col := PackedColorArray()
	pos.resize(n * n)
	col.resize(n * n)
	var half := n * cell * 0.5
	for j in n:
		for i in n:
			var y := h[j * n + i]
			pos[j * n + i] = Vector3(i * cell - half, y * hscale, j * cell - half)
			var hx := h[j * n + mini(i + 1, n - 1)] - h[j * n + maxi(i - 1, 0)]
			var hz := h[mini(j + 1, n - 1) * n + i] - h[maxi(j - 1, 0) * n + i]
			var sl := Vector2(hx, hz).length() / (2.0 * cell)
			var t := (y - lo) / maxf(1.0, hi - lo)
			var c := Color(0.2, 0.3, 0.12).lerp(Color(0.33, 0.33, 0.22), smoothstep(0.2, 0.55, t))
			c = c.lerp(Color(0.36, 0.33, 0.3), smoothstep(0.5, 0.95, sl))
			c = c.lerp(Color(0.9, 0.92, 0.96), smoothstep(0.78, 0.88, t) * (1.0 - smoothstep(0.7, 1.0, sl)))
			if not lay.is_empty() and lay[j * n + i] >= 0.0:
				# пласты: твёрдые — светлые красноватые карнизы, мягкие — тёмные осыпные; трава — на пологом
				var li := int(lay[j * n + i])
				var hd: float = hards[li] if li < hards.size() else 1.0
				var rc := Color(0.62, 0.42, 0.3).lerp(Color(0.8, 0.66, 0.5), clampf((hd - 1.0) / 4.0, 0.0, 1.0))
				if hd < 2.0:
					rc = Color(0.5, 0.36, 0.28) if li % 2 == 1 else Color(0.56, 0.44, 0.36)
				c = rc.lerp(Color(0.33, 0.36, 0.2), (1.0 - smoothstep(0.08, 0.35, sl)) * 0.85)
			col[j * n + i] = c
	for j in n - 1:
		for i in n - 1:
			for k in [j * n + i, j * n + i + 1, (j + 1) * n + i, j * n + i + 1, (j + 1) * n + i + 1, (j + 1) * n + i]:
				st.set_color(col[k])
				st.add_vertex(pos[k])
	st.generate_normals()
	return st.commit()


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0]
	var kind := a[1] if a.size() > 1 else "dome"
	var mat := float(a[2]) if a.size() > 2 else 0.5
	var n := 320
	var cell := float(OS.get_environment("CELL")) if OS.get_environment("CELL") != "" else 40.0
	var base := PackedFloat32Array()
	base.resize(n * n)
	if kind == "spectral":
		var g := TerraGenerator.from_dict({"type": "spectral", "seed": 7, "spec_mask": 0.0, "spec_mid": 0.0,
			"detail_amp": 0.0, "continent_amp": 0.0, "spec_amp": 900.0})
		base = g.heights(0, 0, n, cell)
	else:
		base.fill(100.0)
	var env := {}
	var strata := ""
	if kind in ["mesa", "canyon", "traps", "cuesta"]:
		strata = {"mesa": "caprock", "canyon": "canyon", "traps": "traps", "cuesta": "cuesta"}[kind]
		env = {"kind": "plateau", "height": (900.0 if kind != "cuesta" else 700.0) * (float(OS.get_environment("HK")) if OS.get_environment("HK") != "" else 1.0), "angle": 20.0,
			"width": 0.38 if kind != "canyon" else 0.42, "length": 0.8 if kind != "canyon" else 0.85}
	elif kind == "dome":
		env = {"kind": "dome", "height": 1500.0, "width": 0.32}
	elif kind == "range":
		env = {"kind": "range", "height": 1200.0, "angle": 25.0, "width": 0.3, "length": 0.85}
	else:
		env = {"kind": "range", "height": 900.0, "angle": 30.0, "width": 0.3, "length": 0.9}
	var src := TerraErosionJob.envelope_add(base, n, n, env)
	var e = ClassDB.instantiate(&"TerraUplift")
	var prm := {"cell": cell, "iters": 160, "maturity": mat, "smooth": 0.45, "seed": 5,
		"fold": 0.5 if kind == "spectral" else 0.0}
	var hards := []
	if strata != "":
		var sp: Dictionary = TerraErosionJob.STRATA_PRESETS[strata].duplicate(true)
		prm["strata"] = sp
		prm["uplift"] = float(OS.get_environment("UPL")) if OS.get_environment("UPL") != "" else 0.0
		prm["rough"] = 0.01
		for l in sp["layers"]:
			hards.append(float(l[1]))
	e.call("setup", src, n, n, prm)
	e.call("run", 10000, 0)
	var h: PackedFloat32Array = e.call("get_heights")
	var root := Node3D.new()
	get_root().add_child(root)
	var mi := MeshInstance3D.new()
	mi.mesh = _mesh(h, n, cell, 1.0, e.call("get_layers") if strata != "" else PackedFloat32Array(), hards)
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.95
	mi.material_override = m
	root.add_child(mi)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-32, -140, 0)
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
	en.fog_enabled = true
	en.fog_light_color = Color(0.7, 0.78, 0.9)
	en.fog_density = 0.000015
	we.environment = en
	root.add_child(we)
	var cam := Camera3D.new()
	cam.far = 60000.0
	cam.fov = 50.0
	root.add_child(cam)
	var cs := cell / 40.0
	cam.look_at_from_position(Vector3(0, 5200, 9800) * cs, Vector3(0, 300, -400) * cs)
	cam.make_current()


func _process(_d: float) -> bool:
	_n += 1
	if _n == 6:
		get_root().get_texture().get_image().save_png(_out)
		print("saved ", _out)
		return true
	return false
