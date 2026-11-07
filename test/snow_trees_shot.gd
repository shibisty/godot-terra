extends SceneTree
## Снег слоем на деревьях (TerraSnow): ряды — ель, сосна, дуб (зима) при снеге 0 / 0.35 / 0.7 / 1.
## xvfb-run … -s test/snow_trees_shot.gd -- out_prefix
var _out := ""
var _f := 0
var _k := 0
const LEVELS := [0.0, 0.35, 0.7, 1.0]
var _ground: ShaderMaterial


func _init() -> void:
	_out = OS.get_cmdline_user_args()[0]
	var root := Node3D.new()
	get_root().add_child(root)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.3, 0.47, 0.74)
	sm.sky_horizon_color = Color(0.7, 0.78, 0.88)
	sky.sky_material = sm
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-30, -40, 0)
	sun.light_energy = 1.4
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 120.0
	root.add_child(sun)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(400, 400)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.3, 0.32, 0.22)
	ground.material_override = gm
	root.add_child(ground)
	_ground = null
	var x := -9.0
	for id in ["spruce", "pine", "oak"]:
		var r := TerraPlantLab.make(TerraPlantLab.spec(id), 0.8, 1.0, 5, 0)
		var mi := MeshInstance3D.new()
		mi.mesh = r["mesh"]
		mi.position = Vector3(x, 0, 0)
		root.add_child(mi)
		TerraPlant.set_instance_state(mi, {"season": 0.04, "wind": 0.0})
		x += 9.0
	var cam := Camera3D.new()
	cam.fov = 40.0
	root.add_child(cam)
	cam.look_at_from_position(Vector3(0, 14, 34), Vector3(0, 6, 0))
	cam.make_current()


func _process(_d: float) -> bool:
	_f += 1
	if _f == 2:
		TerraSnow.set_weather(LEVELS[_k], 30.0)
	if _f == 8:
		get_root().get_texture().get_image().save_png("%s_%d.png" % [_out, _k])
		print("level ", LEVELS[_k], " materials ", TerraSnow.registered())
		_k += 1
		_f = 0
		return _k >= LEVELS.size()
	return false
