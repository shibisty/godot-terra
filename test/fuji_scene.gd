extends SceneTree
## Сцена «цветущая сакура и Фудзи» (по фото пользователя, 31.10): мир res://worlds/fuji (test/fuji_world.gd),
## снег — слоем поверх материалов (снеговая линия, кулуары), дымка дали, сакура в цвету на переднем плане, ели.
## xvfb-run … -s test/fuji_scene.gd -- out.png [snowline] [W H]
## env: CAM «x,z,над землёй», AIMY, PITCH (вниз, °), FOV, SR, NOTREES, NOSHADOW, SNOW, PAINT, STYLE + TUNE (способ
## снега), BLEND «режим,резкость,шум» (переходы поверхностей)
var _t: TerraTerrain
var _cam: Camera3D
var _n := 0
var _st := 0
var _t0 := 0
var _out := ""
var _cam_pos := Vector3(-2200.0, 0.0, 33000.0)
var _snowline := 2300.0


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0] if a.size() > 0 else "/tmp/fuji.png"
	var snowline := float(a[1]) if a.size() > 1 else 2000.0
	var root := Node3D.new()
	get_root().add_child(root)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.3, 0.47, 0.74)
	sm.sky_horizon_color = Color(0.66, 0.76, 0.88)
	sm.ground_horizon_color = Color(0.66, 0.76, 0.88)
	sm.ground_bottom_color = Color(0.3, 0.35, 0.3)
	sky.sky_material = sm
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.ambient_light_energy = 0.6
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	e.tonemap_white = 6.0
	# дымка дали: голубая, по глубине (на 30 км гора — светлая и синеватая, как на фото)
	e.fog_enabled = true
	e.fog_light_color = Color(0.62, 0.72, 0.86)
	e.fog_density = 0.00003
	e.fog_aerial_perspective = 0.35
	e.fog_sky_affect = 0.0
	env.environment = e
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	root.add_child(sun)
	sun.look_at_from_position(Vector3.ZERO, Vector3(0.45, -0.55, -0.7))
	sun.light_energy = 1.8
	sun.shadow_enabled = OS.get_environment("NOSHADOW") == ""
	sun.directional_shadow_max_distance = 300.0
	_t = TerraTerrain.new()
	_t.world_path = "res://worlds/fuji"
	_t.stream_radius = int(OS.get_environment("SR")) if OS.get_environment("SR") != "" else 2
	_t.floating_origin_in_game = false     # сцена — в мировых координатах (деревья рядом с камерой)
	root.add_child(_t)
	_snowline = snowline
	_cam = Camera3D.new()
	_cam.far = 120000.0
	_cam.near = 0.2
	_cam.fov = float(OS.get_environment("FOV")) if OS.get_environment("FOV") != "" else 13.0
	root.add_child(_cam)
	_cam.make_current()


func _process(_d: float) -> bool:
	_n += 1
	if _st == 0:
		if _t.renderer == null or _t.world == null:
			return false
		_t.renderer.snowline = _snowline
		_t.renderer.soil_wetness = 0.0       # без мокрых низин (луж) — весенний сухой день
		if OS.get_environment("SNOW") != "":
			_t.snow = float(OS.get_environment("SNOW"))      # погода: снег слоем везде
		var cam_env := OS.get_environment("CAM")      # «x,z,над землёй» — своя точка (крупный план)
		var dh := 6.0
		if cam_env != "":
			var cp := cam_env.split(",")
			_cam_pos = Vector3(float(cp[0]), 0.0, float(cp[1]))
			dh = float(cp[2])
		else:
			_cam_pos = _find_view()
		var g := _t.world.height_at(_cam_pos.x, _cam_pos.z, 0, -1, true)
		if is_nan(g):
			return _n > 3000
		_cam_pos.y = g + dh
		_cam.global_position = _t.to_global(_cam_pos)
		var aim := OS.get_environment("AIMY")
		_cam.look_at(_t.to_global(Vector3(0.0, float(aim) if aim != "" else 1250.0 + g, 0.0)))
		if OS.get_environment("PITCH") != "":
			_cam.rotation.x = deg_to_rad(-float(OS.get_environment("PITCH")))     # вниз на столько градусов
		if OS.get_environment("STYLE") != "":
			# способ снега: STYLE=wind, TUNE='{"edge":0.02}'
			var tune = JSON.parse_string(OS.get_environment("TUNE")) if OS.get_environment("TUNE") != "" else {}
			_t.snow_tune = tune if tune is Dictionary else {}
			_t.snow_style = OS.get_environment("STYLE")
		if OS.get_environment("BLEND") != "":
			# переходы: BLEND=режим[,резкость[,шум]]
			var bp := OS.get_environment("BLEND").split(",")
			_t.blend_mode = int(bp[0])
			if bp.size() > 1:
				_t.blend_contrast = float(bp[1])
			if bp.size() > 2:
				_t.blend_noise = float(bp[2])
		if OS.get_environment("PAINT") != "":
			# кисть «снег»: сугроб мазком перед камерой, по краю — меньше (снег слоем)
			var b := TerraBrush.new()
			b.world = _t.world
			b.op = TerraBrush.Op.SNOW
			b.radius = 9.0
			b.strength = 0.35
			b.hardness = 0.3
			b.edge_noise = 0.6
			var fwd := (Vector3(0, 0, 0) - Vector3(_cam_pos.x, 0, _cam_pos.z)).normalized()
			var p0 := Vector3(_cam_pos.x, 0, _cam_pos.z) + fwd * 14.0
			b.begin_stroke(p0.x, p0.z)
			for k in 30:
				var pk := p0 + Vector3(-fwd.z, 0, fwd.x) * (k - 15) * 1.0 + fwd * sin(k * 0.4) * 3.0
				b.dab(pk.x, pk.z, 1.0 / 30.0)
			b.end_stroke()
		if OS.get_environment("NOTREES") == "":
			_place_trees(g)
		print("camera ground ", g, " frame ", _n)
		_st = 1
		_t0 = Time.get_ticks_msec()
		return false
	if _st == 1:
		var lib: TerraSurfaceLibrary = _t.renderer.surfaces
		var ready := lib != null and not lib.baking
		if ready and Time.get_ticks_msec() - _t0 > 8000 and _t.streamer.owned_count() > 40:
			_st = 2
			_n = 0
			print("ready, tiles ", _t.streamer.owned_count())
		elif _n % 200 == 0:
			print("waiting ", _n, " tiles ", _t.streamer.owned_count(), " baking ", lib.baking if lib else null)
		return _n > 20000
	if _st == 2 and _n == 8:
		get_root().get_texture().get_image().save_png(_out)
		print("saved ", _out)
		return true
	return false


## Точка съёмки: на пригорке, откуда Фудзи открыта (луч к склону на 2.6 км не задевает рельеф на 25 м), ниже — лучше.
func _find_view() -> Vector3:
	var w := _t.world
	var best := _cam_pos
	var best_s := INF
	for iz in range(0, 13):
		for ix in range(0, 13):
			var c := Vector3(-6000.0 + ix * 600.0, 0.0, 29000.0 + iz * 600.0)
			var h := w.height_at(c.x, c.z, 5, -1, true)
			if is_nan(h):
				continue
			var eye := Vector3(c.x, h + 3.0, c.z)
			var tgt := Vector3(0.0, 2600.0, 0.0)
			var clear := true
			for k in range(1, 60):
				var t := float(k) / 60.0
				var pp := eye.lerp(tgt, t)
				if eye.distance_to(pp) < 400.0:
					continue
				if Vector2(pp.x, pp.z).length() < 12000.0:
					break      # дальше — склон самой горы
				var th := w.height_at(pp.x, pp.z, 5, -1, true)
				if not is_nan(th) and th > pp.y - 25.0:
					clear = false
					break
			if clear and -h < best_s and h < 700.0:
				best_s = -h
				best = Vector3(c.x, 0.0, c.z)
	print("view point ", best, " ground ", best_s)
	return best


## Сакура в цвету — рамкой по краям кадра (вблизи), ели — средний план.
func _place_trees(g: float) -> void:
	var fwd := (Vector3(0.0, 0.0, 0.0) - Vector3(_cam_pos.x, 0.0, _cam_pos.z)).normalized()
	var right := Vector3(-fwd.z, 0.0, fwd.x)
	var sak := TerraPlantLab.spec("sakura")
	var bw: Array = sak.get("flowers", {}).get("window", [0.27, 0.3, 0.34, 0.37])
	var bloom := (float(bw[1]) + float(bw[2])) * 0.5
	var trees := [
		["sakura", 1.0, 52.0, 0.8, 11], ["sakura", -8.5, 40.0, 1.2, 12], ["sakura", 7.8, 34.0, 1.25, 13],
		["sakura", -3.5, 60.0, 0.75, 14],
	]
	# сакура: гуще внизу кадра и справа (рамкой, как на фото)
	for k in 6:
		trees.append(["sakura", -14.0 + k * 5.5 + (k % 2) * 1.5, 70.0 + (k % 3) * 9.0, 0.85 + 0.1 * (k % 2), 30 + k])
	trees.append(["sakura", 9.5, 26.0, 1.3, 41])
	# средний план: тёмный хвойный лес полосой (одна сетка — память)
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for k in 70:
		var d := rng.randf_range(180.0, 1400.0)
		var lat := rng.randf_range(-0.35, 0.35) * d
		trees.append(["spruce" if k % 4 != 0 else "pine", lat, d, rng.randf_range(1.1, 1.6), 21])
	var made := {}
	for tr in trees:
		var id: String = tr[0]
		# память: сакура вблизи — подробно (2 варианта), ели вдали — LOD 2, один вариант на вид
		var lod := 0 if id == "sakura" else 2
		var key := "%s_%d" % [id, (int(tr[4]) % 2) if id == "sakura" else 0]
		if not made.has(key):
			var sp := TerraPlantLab.spec(id)
			if id == "sakura":
				# кавадзу-дзакура (как на фото): цветы насыщенно-розовые
				sp["flowers"]["color"] = "#f0a2c0"
				sp["flowers"]["center"] = "#d96f98"
			made[key] = TerraPlantLab.make(sp, 0.9, 1.0, int(tr[4]), lod)
			print("made ", key, " tris ", made[key]["stats"]["tris"])
		var r: Dictionary = made[key]
		var pos: Vector3 = Vector3(_cam_pos.x, 0.0, _cam_pos.z) + right * float(tr[1]) + fwd * float(tr[2])
		pos.y = _t.world.height_at(pos.x, pos.z, 0, -1, true)
		if is_nan(pos.y):
			pos.y = g
		var mi := MeshInstance3D.new()
		mi.mesh = r["mesh"]
		mi.position = _t.to_global(pos)
		mi.scale = Vector3.ONE * float(tr[3])
		mi.rotation.y = float(tr[4]) * 1.7
		get_root().add_child(mi)
		if OS.get_environment("DBGBOX") != "":
			var bx := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = Vector3(1, 6, 1)
			bx.mesh = bm
			bx.position = mi.position + Vector3(0, 3, 0)
			get_root().add_child(bx)
		print("tree ", id, " at ", mi.position, " aabb ", (mi.mesh as Mesh).get_aabb() if mi.mesh else null)
		TerraPlant.set_instance_state(mi, {"season": bloom if id == "sakura" else 0.33})
		TerraPlant.set_instance_state(mi, {"wind": 0.0})
