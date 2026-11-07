extends SceneTree
## Виды в ряд: godot --path . -s test/plant_lineup_shot.gd -- <out.png> <сезон 0..1> <вид> [вид …]
var _f := 0
var _out := ""
func _init():
	var a := OS.get_cmdline_user_args()
	_out = a[0]
	var season := float(a[1])
	var ids := a.slice(2)
	var root := Node3D.new()
	get_root().add_child(root)
	var x := 0.0
	var hmax := 1.0
	var xs := []
	for id in ids:
		var lod := 0
		if "@" in id:
			lod = int(id.get_slice("@", 1))
			id = id.get_slice("@", 0)
		var sp := TerraPlantLab.spec(id)
		var r := TerraPlantLab.make(sp, 0.8, 1.0, 3, lod)
		var st: Dictionary = r["stats"]
		var H := float(st["height"])
		var minr := float(OS.get_environment("MINR")) if OS.get_environment("MINR") != "" else 1.0
		var R := maxf(minr, float(st.get("crown_radius", H * 0.3)))
		x += R + minr * 0.5
		var mi := MeshInstance3D.new()
		mi.mesh = r["mesh"]
		mi.position = Vector3(x, 0, 0)
		root.add_child(mi)
		TerraPlant.set_instance_state(mi, {"wind": float(OS.get_environment("WIND")) if OS.get_environment("WIND") != "" else 0.0, "season": season})
		print("%s h %.1f r %.1f leaves %d" % [id, H, R, int(st.get("leaves", 0))])
		xs.append(x)
		x += R + minr * 0.5
		hmax = maxf(hmax, H)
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
	cam.fov = float(OS.get_environment("FOV")) if OS.get_environment("FOV") != "" else 40.0
	root.add_child(cam)
	var cx := x * 0.5
	var ly := float(OS.get_environment("LOOKY")) if OS.get_environment("LOOKY") != "" else 0.45
	var half := deg_to_rad(cam.fov * 0.5)
	var vis_h := hmax if ly < 0.6 else hmax * 0.5
	var dist := maxf(x * 0.5 / (16.0 / 9.0), vis_h * 0.55) / tan(half) * 1.1
	var ty := hmax * ly
	cam.look_at_from_position(Vector3(cx, ty + dist * 0.12, dist), Vector3(cx, ty, 0))
	cam.make_current()
func _process(_d):
	_f += 1
	if _f == 8:
		get_root().get_texture().get_image().save_png(_out)
		print("shot ", _out)
		return true
	return false
