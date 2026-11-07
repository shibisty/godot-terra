extends SceneTree
## Луг (TerraGrass): xvfb-run … -s test/grass_shot.gd -- <out.png> [шаг м] [кадров]
var _t: TerraTerrain
var _cam: Camera3D
var _f: TerraForest
var _n := 0
var _phase := 0
var _out := ""
var _step := 0.3
var _frames := 140
var _t0 := 0
func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0] if a.size() > 0 else "/tmp/claude-0/shots/grass.png"
	_step = float(a[1]) if a.size() > 1 else 0.3
	_frames = int(a[2]) if a.size() > 2 else 140
	var root := Node3D.new()
	get_root().add_child(root)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35, -40, 0)
	sun.shadow_enabled = true
	root.add_child(sun)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	e.sky = Sky.new()
	e.sky.sky_material = ProceduralSkyMaterial.new()
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	root.add_child(env)
	_t = TerraTerrain.new()
	_t.world_path = "res://worlds/synthetic"
	root.add_child(_t)
	_cam = Camera3D.new()
	_cam.far = 20000
	root.add_child(_cam)
	_cam.make_current()
func _process(_d: float) -> bool:
	_n += 1
	if _phase == 0:
		var g = _t.raycast_local(Vector3(0, 9000, 0), Vector3.DOWN, 30000.0)
		if g == null:
			return _n > 5000
		var ch := float(OS.get_environment("CAM_H")) if OS.get_environment("CAM_H") != "" else 1.6
		_cam.global_position = _t.to_global(g + Vector3(0, ch, 8))
		_cam.look_at(_t.to_global(g + Vector3(0, 0.2, -6)))
		_f = TerraForest.new()
		_t.add_child(_f)
		var mix := [{"id": "grass_meadow", "p": 0.7}, {"id": "sedge", "p": 0.2}, {"id": "reed", "p": 0.02}]
		if OS.get_environment("GRASS_ONLY") != "":
			mix = [{"id": OS.get_environment("GRASS_ONLY"), "p": 1.0}]
		if OS.get_environment("GRASS_MIX") != "":
			mix = []
			for e in OS.get_environment("GRASS_MIX").split(","):
				mix.append({"id": e.get_slice(":", 0), "p": float(e.get_slice(":", 1))})
		if OS.get_environment("WATER") != "":
			# вода: уровень — по доле затопленной земли вокруг (WATER = доля), плоскость воды
			var hs := []
			for iz in range(-12, 13):
				for ix in range(-12, 13):
					var q = _t.raycast_local(g + Vector3(ix * 3.0, 9000, -10 + iz * 3.0), Vector3.DOWN, 30000.0)
					if q != null:
						hs.append(float(_t.local_to_world(q)[1]))
			hs.sort()
			var wl: float = hs[clampi(int(hs.size() * float(OS.get_environment("WATER"))), 0, hs.size() - 1)]
			_t.water_level = wl
			var wp := MeshInstance3D.new()
			var pm := PlaneMesh.new()
			pm.size = Vector2(400, 400)
			wp.mesh = pm
			var wm := StandardMaterial3D.new()
			wm.albedo_color = Color(0.16, 0.28, 0.32, 0.7)
			wm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			wm.roughness = 0.05
			wp.material_override = wm
			_t.add_child(wp)
			wp.position = Vector3(g.x, wl - float(_t.local_to_world(Vector3.ZERO)[1]), g.z)
			print("water level ", wl)
		if OS.get_environment("SEASON") != "":
			_f.season = float(OS.get_environment("SEASON"))
		var z := _f.add_zone({"species": mix,
			"min_dist": _step, "max_dist": _step * 2.0, "carpet": true, "age": [0.6, 1.0], "vitality": [0.7, 1.0], "variants": 3})
		z.paint(0.0, -10.0, 40.0, true)
		if OS.get_environment("NOFLOWERS") != "":
			for id in ["grass_meadow", "sedge", "reed"]:
				var sp := TerraPlantLab.spec(id)
				sp["flowers"] = {"type": "none"}
				_f.grass.spec_override[id] = sp
		_phase = 1
		_t0 = Time.get_ticks_msec()
		return false
	if _phase == 1 and _n > _frames:
		print("by species ", _f.grass.by_species)
		print("grass instances ", _f.grass.instances, " cells ", _f.grass._cells.size(), " build ms ", Time.get_ticks_msec() - _t0)
		get_root().get_texture().get_image().save_png(_out)
		print("shot ", _out)
		return true
	return false
