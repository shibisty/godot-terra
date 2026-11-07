extends SceneTree
## Корни, дупла, виды смерти: godot --path . -s test/plant_roots_sheet.gd -- <вид> <out.png> <режим> [lod]
## режим ground — ровно / склон / край оврага / берег; death — живое, сухое, сгоревшее (0.5 и 0), трухлявое;
## base — крупно комель на краю оврага; hollow — крупно ствол с дуплом.
var _f := 0
var _out := ""
const PANEL := preload("res://addons/terra/editor/terra_plant_panel.gd")
func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var id := a[0] if a.size() > 0 else "oak"
	_out = a[1] if a.size() > 1 else "user://roots.png"
	var mode := a[2] if a.size() > 2 else "ground"
	var lod := int(a[3]) if a.size() > 3 else 1
	var root := Node3D.new()
	get_root().add_child(root)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.ground_bottom_color = Color(0.25, 0.27, 0.2)
	sm.ground_horizon_color = Color(0.55, 0.58, 0.5)
	sky.sky_material = sm
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	e.ssao_enabled = true
	env.environment = e
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, -30, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 120.0
	root.add_child(sun)
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.36, 0.33, 0.24)
	gm.roughness = 1.0
	var cases := []   # [vitality, death, ground kind, age]
	match mode:
		"ground", "base":
			cases = [[1.0, 0, 0, 0.9], [1.0, 0, 1, 0.9], [1.0, 0, 2, 0.9], [1.0, 0, 3, 0.9]]
			if mode == "base":
				cases = [[1.0, 0, int(a[4]) if a.size() > 4 else 2, 0.95]]
		"death":
			cases = [[1.0, 0, 0, 0.95], [0.0, 0, 0, 0.95], [0.5, 1, 0, 0.95], [0.0, 1, 0, 0.95], [0.0, 2, 0, 0.95]]
		"hollow":
			cases = [[0.7, 2, 0, 1.0], [0.7, 2, 0, 1.0], [0.7, 2, 0, 1.0], [0.7, 2, 0, 1.0]]
		"trunks":
			cases = [[0.0, 0, 0, 0.95], [0.0, 1, 0, 0.95], [0.0, 2, 0, 0.95]]
	var x := 0.0
	var H := 1.0
	var R := 1.0
	var sp := TerraPlantLab.spec(id)
	if mode == "hollow":
		sp["aging"]["hollow"] = 1.0
	for i in cases.size():
		var c: Array = cases[i]
		var g := PANEL.preview_ground(int(c[2]), float(sp["growth"]["height"]))
		var r := TerraPlantLab.make(sp, float(c[3]), float(c[0]), 3 + (0 if mode != "death" else 0), lod,
			{"death": int(c[1]), "ground": g})
		var st: Dictionary = r["stats"]
		H = maxf(H, float(st["height"]))
		R = maxf(R, float(st["crown_radius"]))
		var w := maxf(float(st["crown_radius"]) * 2.0 + 2.0, float(g.get("size", 0.0)) * 0.9)
		if mode == "hollow" or mode == "trunks":
			w = 4.0
		x += w * 0.5
		var mi := MeshInstance3D.new()
		mi.mesh = r["mesh"]
		mi.position = Vector3(x, 0, 0)
		if mode == "hollow":
			mi.rotation.y = PI * 0.5 * i
		root.add_child(mi)
		TerraPlant.set_instance_state(mi, {"wind": 0.0})
		var gmesh: Mesh = PANEL.ground_mesh(g) if not g.is_empty() else null
		if gmesh == null:
			var pm := PlaneMesh.new()
			pm.size = Vector2(w, 30.0)
			gmesh = pm
		var gi := MeshInstance3D.new()
		gi.mesh = gmesh
		gi.material_override = gm
		gi.position = Vector3(x, 0, 0)
		root.add_child(gi)
		print("%s %s: h %.1f дупел %d трутовиков %d корней %d над землёй %.1f м треуг %d" % [id, str(c), st["height"],
			st.get("hollows", 0), st.get("fungi", 0), st.get("roots", 0), st.get("roots_exposed", 0.0), st["tris"]])
		x += w * 0.5
	var bg := MeshInstance3D.new()
	var bp := PlaneMesh.new()
	bp.size = Vector2(4000, 4000)
	bg.mesh = bp
	bg.material_override = gm
	bg.position.y = -6.0 if mode != "death" else -0.01
	root.add_child(bg)
	var cam := Camera3D.new()
	cam.fov = 30.0
	root.add_child(cam)
	var vs := Vector2(DisplayServer.window_get_size())
	if mode == "base":
		# с ветра на край оврага, ниже кромки
		cam.fov = 45.0
		var gk := int(cases[0][2])
		if gk == 2:
			cam.look_at_from_position(Vector3(x * 0.5 + 6.5, -2.5, 4.5), Vector3(x * 0.5 + 1.2, -1.0, 0.0))
		elif gk == 3:
			cam.look_at_from_position(Vector3(x * 0.5 + 4.5, -0.6, 3.0), Vector3(x * 0.5 + 0.6, -0.3, 0.0))
		else:
			cam.look_at_from_position(Vector3(x * 0.5 + 3.5, 1.6, 4.5), Vector3(x * 0.5, 0.2, 0.0))
	elif mode == "hollow" or mode == "trunks":
		cam.fov = 50.0
		cam.look_at_from_position(Vector3(x * 0.5, 2.6, x * 0.75 + 1.0), Vector3(x * 0.5, 2.4, 0.0))
	else:
		var cx := x * 0.5
		var hf := 2.0 * atan(tan(deg_to_rad(15.0)) * vs.x / maxf(1.0, vs.y))
		var dist := maxf(x * 0.5 / tan(hf * 0.5), H * 0.62 / tan(deg_to_rad(15.0))) * 1.05
		cam.far = dist * 4.0
		cam.look_at_from_position(Vector3(cx, H * 0.35, dist), Vector3(cx, H * 0.38, 0))
	cam.make_current()
func _process(_d: float) -> bool:
	_f += 1
	if _f == 8:
		get_root().get_texture().get_image().save_png(_out)
		print("shot ", _out)
		return true
	return false
