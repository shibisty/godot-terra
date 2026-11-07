extends SceneTree
## F4: скелет и правки точек изгиба: godot --path . -s test/skel_shot.gd -- <out.png> <вид> — три дерева: как
## выросло (со скелетом), с правками (скелет, сдвинутые точки — красные), с правками без скелета.
## Окружение: LEVEL — уровни скелета (1), SHARP — резкость изгиба вместо породной, AGE, DIST.
var _f := 0
var _out := ""


func _lines(root: Node3D, sk: Array, at: Vector3, max_level: int) -> void:
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	var dots := []
	for s in sk:
		var lv := int(s["level"])
		if (s["root"] and lv > 1) or (not s["root"] and lv > max_level):
			continue
		var c: PackedFloat32Array = s["ctrl"]
		var col: Color = Color(0.95, 0.6, 0.25) if s["root"] else [Color(1, 1, 1), Color(1, 0.9, 0.3), Color(0.4, 1, 0.4)][mini(lv, 2)]
		for i in range(0, c.size() - 5, 5):
			im.surface_set_color(col)
			im.surface_add_vertex(at + Vector3(c[i + 1], c[i + 2], c[i + 3]))
			im.surface_set_color(col)
			im.surface_add_vertex(at + Vector3(c[i + 6], c[i + 7], c[i + 8]))
		for i in range(0, c.size(), 5):
			dots.append([at + Vector3(c[i + 1], c[i + 2], c[i + 3]), Color(1, 0.2, 0.15) if int(c[i + 4]) > 0 else col])
	im.surface_end()
	var mi := MeshInstance3D.new()
	mi.mesh = im
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.vertex_color_use_as_albedo = true
	m.no_depth_test = true
	mi.material_override = m
	root.add_child(mi)
	var sm := SphereMesh.new()
	sm.radius = 0.07
	sm.height = 0.14
	for d in dots:
		var dm := MeshInstance3D.new()
		dm.mesh = sm
		var m2 := StandardMaterial3D.new()
		m2.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m2.albedo_color = d[1]
		m2.no_depth_test = true
		dm.material_override = m2
		dm.position = d[0]
		root.add_child(dm)


func _init():
	var a := OS.get_cmdline_user_args()
	_out = a[0]
	var id := a[1] if a.size() > 1 else "oak"
	var sp := TerraPlantLab.spec(id)
	if OS.get_environment("SHARP") != "":
		sp["bends"] = {"sharp": float(OS.get_environment("SHARP")), "flow_scale": float((sp.get("bends", {}) as Dictionary).get("flow_scale", 0.3))}
	var age := float(OS.get_environment("AGE")) if OS.get_environment("AGE") != "" else 0.8
	var ml := int(OS.get_environment("LEVEL")) if OS.get_environment("LEVEL") != "" else 1
	var root := Node3D.new()
	get_root().add_child(root)
	var t0 := Time.get_ticks_msec()
	var r0 := TerraPlantLab.make(sp, age, 1.0, 3, 0)
	print("make ms ", Time.get_ticks_msec() - t0)
	var sk0 := TerraPlantLab.skeleton_of(r0["params"])
	var Hs := float(r0["stats"]["height"])
	print("height ", Hs, " crown r ", r0["stats"].get("crown_radius"))
	# правки: ствол на середине вбок, три главные ветви — конец вниз / середина вбок
	var edits := []
	var trunk: Dictionary = sk0[0]
	edits.append({"key": int(trunk["key"]), "t": 0.5, "kind": 0, "d": Vector3(0.09 * Hs, 0, 0)})
	var n := 0
	for s in sk0:
		if int(s["level"]) == 1 and not s["root"]:
			var c: PackedFloat32Array = s["ctrl"]
			var np := c.size() / 5
			if n % 3 == 0:
				edits.append({"key": int(s["key"]), "t": c[(np - 1) * 5], "kind": 0, "d": Vector3(0, -0.16 * Hs, -0.05 * Hs)})
			elif n % 3 == 1:
				edits.append({"key": int(s["key"]), "t": c[(np / 2) * 5], "kind": 0, "d": Vector3(0.12 * Hs, 0.06 * Hs, 0)})
			n += 1
			if n >= 9:
				break
	t0 = Time.get_ticks_msec()
	var r1 := TerraPlantLab.make(sp, age, 1.0, 3, 0, {"edits": edits})
	print("make edited ms ", Time.get_ticks_msec() - t0, " edits ", edits.size())
	var sk1 := TerraPlantLab.skeleton_of(r1["params"])
	var H := float(r0["stats"]["height"])
	var R := maxf(2.0, float(r0["stats"].get("crown_radius", H * 0.3)))
	var xs := [0.0, 2.3 * R, 4.6 * R]
	for i in 3:
		var mi := MeshInstance3D.new()
		mi.mesh = (r0 if i == 0 else r1)["mesh"]
		mi.position = Vector3(xs[i], 0, 0)
		root.add_child(mi)
		TerraPlant.set_instance_state(mi, {"wind": 0.0, "season": float(OS.get_environment("SEASON")) if OS.get_environment("SEASON") != "" else 0.55})
	_lines(root, sk0, Vector3(xs[0], 0, 0), ml)
	_lines(root, sk1, Vector3(xs[1], 0, 0), ml)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(400, 400)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.33, 0.36, 0.24)
	ground.material_override = gm
	root.add_child(ground)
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
	sun.rotation_degrees = Vector3(-40, -30, 0)
	sun.shadow_enabled = true
	root.add_child(sun)
	var cam := Camera3D.new()
	cam.fov = 40.0
	cam.far = 2000.0
	root.add_child(cam)
	var cx: float = xs[2] * 0.5
	var dist: float = float(OS.get_environment("DIST")) if OS.get_environment("DIST") != "" else (xs[2] + 2.0 * R) * 0.9
	cam.look_at_from_position(Vector3(cx, H * 0.55, dist), Vector3(cx, H * 0.45, 0))
	cam.make_current()


func _process(_d):
	_f += 1
	if _f == 12:
		get_root().get_texture().get_image().save_png(_out)
		quit()
	return false
