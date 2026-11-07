extends SceneTree
## Растение через год: godot --path . -s test/plant_season_sheet.gd -- <вид> <out.png> [lod] [close]
## Ряд — одно дерево (возраст 0.85) в разное время года (март … ноябрь); close — крупно часть кроны.
var _f := 0
var _out := ""
const SEASONS := [[0.2, "март"], [0.33, "конец апреля"], [0.4, "середина мая"], [0.46, "июнь"], [0.64, "август"],
	[0.7, "сентябрь"], [0.8, "октябрь"], [0.88, "ноябрь"]]
func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var id := a[0] if a.size() > 0 else "apple"
	_out = a[1] if a.size() > 1 else "user://season.png"
	var lod := int(a[2]) if a.size() > 2 else 1
	var close := a.has("close")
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
	var spx := TerraPlantLab.spec(id)
	if a.has("nofoliage"):
		spx["foliage"]["type"] = "none"
	var r := TerraPlantLab.make(spx, 0.85, 1.0, 7, lod)
	var st: Dictionary = r["stats"]
	print("%s: h %.1f, R %.1f, треуг %d, соцветий %d, плодов %d, %d мс" % [id, st["height"], st["crown_radius"], st["tris"],
		st.get("flowers", 0), st.get("fruits", 0), r["ms"]])
	var H := float(st["height"])
	var w := float(st["crown_radius"]) * 2.0 + 1.0
	var seasons: Array = SEASONS
	if close:
		# крупно — в разгар цветения и перед опаданием плодов (по срокам вида)
		var sp := TerraPlantLab.spec(id)
		var bw: Array = sp.get("flowers", {}).get("window", [0.3, 0.34, 0.37, 0.4])
		var fw: Array = sp.get("fruits", {}).get("window", [0.38, 0.67, 0.72, 0.85])
		seasons = [[(float(bw[1]) + float(bw[2])) * 0.5, "цветение"], [maxf(0.55, float(fw[2]) - 0.01), "плоды"]]
	var x := 0.0
	for i in seasons.size():
		var mi := MeshInstance3D.new()
		mi.mesh = r["mesh"]
		x += w * 0.5
		mi.position = Vector3(x, 0, 0)
		x += w * 0.5
		root.add_child(mi)
		TerraPlant.set_instance_state(mi, {"season": seasons[i][0]})
		TerraPlant.set_instance_state(mi, {"wind": 0.0})
		print("  ", seasons[i][1], " ", TerraPlantLab.season_name(seasons[i][0]))
	var cam := Camera3D.new()
	cam.fov = 30.0
	root.add_child(cam)
	if close:
		# крупно — край кроны первого и второго дерева рядом (цветы, плоды)
		cam.fov = 40.0
		var cx := w
		cam.look_at_from_position(Vector3(cx, H * 0.45, w * 0.75), Vector3(cx, H * 0.5, 0))
	else:
		var cx := x * 0.5
		var vs := Vector2(DisplayServer.window_get_size())
		print("view ", vs)
		var hf := 2.0 * atan(tan(deg_to_rad(15.0)) * vs.x / maxf(1.0, vs.y))
		var dist := maxf(x * 0.5 / tan(hf * 0.5), H * 0.62 / tan(deg_to_rad(15.0))) * 1.05
		cam.far = dist * 4.0
		cam.look_at_from_position(Vector3(cx, H * 0.45, dist), Vector3(cx, H * 0.42, 0))
	cam.make_current()
func _process(_d: float) -> bool:
	_f += 1
	if _f == 8:
		get_root().get_texture().get_image().save_png(_out)
		print("shot ", _out)
		return true
	return false
