extends SceneTree
## Лист образцов растений: godot --path . -s test/plant_sheet.gd -- <вид> <out.png> [ширина] [высота]
## Ряд: возраст 0.15 / 0.45 / 0.8 / 1.0 (живое), 1.0 сухое (0.35), 1.0 мёртвое (0).
var _f := 0
var _out := ""
func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var id := a[0] if a.size() > 0 else "pine"
	_out = a[1] if a.size() > 1 else "user://plants.png"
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
	env.environment = e
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35, -30, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 200.0
	root.add_child(sun)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(4000, 4000)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.33, 0.36, 0.24)
	gm.roughness = 1.0
	ground.material_override = gm
	root.add_child(ground)
	var states := [[0.15, 1.0], [0.45, 1.0], [0.8, 1.0], [1.0, 1.0], [1.0, 0.35], [1.0, 0.0]]
	if a.size() > 2 and a[2].begins_with("one="):
		var q := a[2].trim_prefix("one=").split(",")
		states = [[float(q[0]), float(q[1])]]
	var ids := []
	for i in states.size():
		ids.append(id)
	if id == "all":
		ids = []
		var st0: Array = states[0] if states.size() == 1 else [0.7, 1.0]
		states = []
		for it in TerraPresets.shared().plant_list():
			ids.append(it[0])
			states.append(st0)
	var x := 0.0
	var hmax := 1.0
	for i in states.size():
		var r := TerraPlantLab.make(ids[i], states[i][0], states[i][1], 11 + i)
		var st: Dictionary = r["stats"]
		var w := maxf(2.0, float(st["crown_radius"]) * 2.0 + 1.5)
		var mi := MeshInstance3D.new()
		mi.mesh = r["mesh"]
		x += w * 0.5
		mi.position = Vector3(x, 0, 0)
		x += w * 0.5
		root.add_child(mi)
		hmax = maxf(hmax, float(st["height"]))
		print("%s %.2f/%.2f: h %.1f, треуг %d, %d мс" % [ids[i], states[i][0], states[i][1], st["height"], st["tris"], r["ms"]])
	var cam := Camera3D.new()
	cam.fov = 30.0
	var cx := x * 0.5
	var vs := get_root().get_visible_rect().size
	var hf := 2.0 * atan(tan(deg_to_rad(15.0)) * vs.x / maxf(1.0, vs.y))
	var dist := maxf(x * 0.5 / tan(hf * 0.5), hmax * 0.62 / tan(deg_to_rad(15.0))) * 1.08
	cam.far = dist * 4.0
	root.add_child(cam)
	cam.position = Vector3(cx, hmax * 0.45, dist)
	cam.look_at(Vector3(cx, hmax * 0.42, 0))
	cam.make_current()
func _process(_d: float) -> bool:
	_f += 1
	if _f == 8:
		get_root().get_texture().get_image().save_png(_out)
		print("shot ", _out)
		return true
	return false
