extends SceneTree
## WT0: кадр моря (TerraOcean) у острова Terra (генератор island_t1 - тот же остров T1, что в Mariner) или в
## открытом море. Суша - лёгкий меш из высот мира (8 м; TerraTerrain с llvmpipe и морем вместе не влезают в 8 ГБ),
## карта глубины моря - из того же мира (TerraOcean.depth_world).
## xvfb-run -a -s "-screen 0 1280x720x24" godot --resolution 1280x720 --path . -s test/water_shot.gd --
##   out.png [shore|sea|cliff|under|line|floor|fog|surf] [бофорт] [кадров] [пресет] [свойство=значение ...]
## WT9: under - камера под водой у берега (3.5 м), line - на линии воды, floor - море без рельефа глубиной 5 м
## (дно до горизонта SeaFloor), fog - парение над тёплой водой в мороз (воздух -14 °C), surf - прибой с берега.

var _out := ""
var _mode := "shore"
var _frames := 0
var _min := 40
var _ocean: TerraOcean
var _cam: Camera3D
var _world: TerraWorld


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0] if a.size() > 0 else "/tmp/water_shore.png"
	_mode = a[1] if a.size() > 1 else "shore"
	var bf := float(a[2]) if a.size() > 2 else 5.0
	_min = int(a[3]) if a.size() > 3 else 40
	var preset := a[4] if a.size() > 4 else "atlantic"
	_world = TerraWorld.create_memory({"spacing": 1.0, "levels": 10, "generator": {"type": "island_t1",
		"seed": 42, "center_x": 0.0, "center_z": 0.0, "sea_depth": 60.0}})
	var root3 := Node3D.new()
	root3.name = "Scene"
	get_root().add_child(root3)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.22, 0.42, 0.72)
	sm.sky_horizon_color = Color(0.62, 0.72, 0.82)
	sm.ground_horizon_color = Color(0.62, 0.72, 0.82)
	sm.ground_bottom_color = Color(0.2, 0.25, 0.3)
	sky.sky_material = sm
	e.background_mode = Environment.BG_SKY
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	e.fog_enabled = true
	e.fog_density = 0.00006
	e.fog_light_color = Color(0.62, 0.72, 0.82)
	env.environment = e
	root3.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.light_energy = 1.3
	sun.light_color = Color(1.0, 0.95, 0.86)
	sun.rotation_degrees = Vector3(-24.0, 200.0 if _mode != "sea" else 150.0, 0.0)
	root3.add_child(sun)
	_cam = Camera3D.new()
	_cam.name = "Camera"
	_cam.far = 40000.0
	_cam.fov = 60.0
	root3.add_child(_cam)
	_cam.make_current()
	var d := Vector2(1.0, 0.35).normalized()
	var shore := _find_shore(d)
	if _mode == "under" or _mode == "line":
		var p := shore + d * 70.0
		_cam.position = Vector3(p.x, -3.5 if _mode == "under" else 0.05, p.y)
		_look(Vector3(shore.x - d.y * 60.0, -6.0 if _mode == "under" else 0.0, shore.y + d.x * 60.0))
	elif _mode == "surf":
		var p := shore - d * 25.0
		_cam.position = Vector3(p.x, maxf(_world.height_at(p.x, p.y, 0, -1, true), 0.0) + 9.0, p.y)
		_look(Vector3(p.x + d.x * 200.0 + d.y * 40.0, 0.0, p.y + d.y * 200.0 - d.x * 40.0))
	elif _mode == "floor" or _mode == "floor_under":
		_cam.position = Vector3(7000.0, 7.0 if _mode == "floor" else -5.0, 2500.0)
		_look(Vector3(7012.0, -5.0, 2494.0))
	elif _mode == "fog":
		var p := shore + d * 400.0
		_cam.position = Vector3(p.x, 6.0, p.y)
		_look(Vector3(shore.x - d.y * 300.0, 4.0, shore.y + d.x * 300.0))
	elif _mode == "shore":
		# с воды на берег: мористее уреза, 5 м над водой, взгляд на берег наискось
		var p := shore + d * 140.0
		_cam.position = Vector3(p.x, 5.0, p.y)
		_look(Vector3(shore.x - d.y * 160.0 - d.x * 40.0, 2.0, shore.y + d.x * 160.0 - d.y * 40.0))
	elif _mode == "cliff":
		var p := shore - d * 40.0
		_cam.position = Vector3(p.x, maxf(_world.height_at(p.x, p.y, 0, -1, true), 0.0) + 30.0, p.y)
		_look(Vector3(p.x + d.x * 260.0, 0.0, p.y + d.y * 260.0))
	else:
		# открытое море: 7 км от острова, 14 м, взгляд к горизонту
		_cam.position = Vector3(7000.0, 14.0, 2500.0)
		_look(Vector3(7600.0, 2.0, 2100.0))
	if _mode != "sea" and not _mode.begins_with("floor"):
		root3.add_child(_island_mesh(Vector2(_cam.position.x, _cam.position.z), 5000.0, 8.0))
	_ocean = TerraOcean.new()
	_ocean.name = "Ocean"
	_ocean.beaufort = bf
	_ocean.wind_from = 250.0
	_ocean.quality = 2
	_ocean.water_preset = preset
	if not _mode.begins_with("floor"):
		_ocean.depth_world = _world
	else:
		_ocean.depth = 5.0
	if _mode == "fog":
		_ocean.air_from_weather = false
		_ocean.air_temp = -14.0
		_ocean.air_humidity = 0.85
	for kv in a.slice(5):
		var pr: PackedStringArray = kv.split("=")
		_ocean.set(pr[0], str_to_var(pr[1]))
	root3.add_child(_ocean)
	# WT11: ручные правки воды (WATER_EDIT="ключ=значение,..." - set_water: пресет -> «custom»)
	for kv in OS.get_environment("WATER_EDIT").split(",", false):
		var pr2: PackedStringArray = kv.split("=")
		_ocean.set_water(pr2[0], float(pr2[1]))
	print("camera ", _cam.position, " shore ", shore)


func _look(target: Vector3) -> void:
	_cam.basis = Basis.looking_at(target - _cam.position, Vector3.UP)


## Урез по лучу из центра острова: первая точка ниже уровня моря.
func _find_shore(d: Vector2) -> Vector2:
	var r := 200.0
	while r < 6000.0:
		var p := d * r
		var h := _world.height_at(p.x, p.y, 2, -1, true)
		if not is_nan(h) and h < 0.0:
			return p
		r += 10.0
	return d * 3000.0


## Суша: квадрат size м вокруг c с шагом step (высоты мира, цвет по высоте и уклону).
func _island_mesh(c: Vector2, size: float, step: float) -> MeshInstance3D:
	var n := int(size / step) + 1
	var x0 := snappedf(c.x - size * 0.5, step)
	var z0 := snappedf(c.y - size * 0.5, step)
	var hs := PackedFloat32Array()
	hs.resize(n * n)
	for j in n:
		for i in n:
			var h := _world.height_at(x0 + i * step, z0 + j * step, 3, -1, true)
			hs[j * n + i] = -60.0 if is_nan(h) else h
	var verts := PackedVector3Array()
	var cols := PackedColorArray()
	verts.resize(n * n)
	cols.resize(n * n)
	for j in n:
		for i in n:
			var h := hs[j * n + i]
			var hx := hs[j * n + mini(i + 1, n - 1)] - hs[j * n + maxi(i - 1, 0)]
			var hz := hs[mini(j + 1, n - 1) * n + i] - hs[maxi(j - 1, 0) * n + i]
			var slope := Vector2(hx, hz).length() / (2.0 * step)
			var col := Color(0.4, 0.34, 0.22)                       # песок
			if h > 4.0:
				col = Color(0.32, 0.42, 0.2).lerp(Color(0.45, 0.42, 0.36), smoothstep(0.35, 0.8, slope))
			elif h < -2.0:
				col = Color(0.36, 0.31, 0.21)
			verts[j * n + i] = Vector3(x0 + i * step, h, z0 + j * step)
			cols[j * n + i] = col
	var idx := PackedInt32Array()
	idx.resize((n - 1) * (n - 1) * 6)
	var k := 0
	for j in n - 1:
		for i in n - 1:
			var a := j * n + i
			idx[k] = a; idx[k + 1] = a + 1; idx[k + 2] = a + n + 1
			idx[k + 3] = a; idx[k + 4] = a + n + 1; idx[k + 5] = a + n
			k += 6
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_INDEX] = idx
	var st := SurfaceTool.new()
	st.create_from_arrays(arr)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.95
	mi.material_override = m
	return mi


var _ft: Array[int] = []


func _process(_d: float) -> bool:
	_frames += 1
	_ft.append(Time.get_ticks_usec())
	var ok := (_ocean.fft_active() or not _ocean.use_fft) and (_mode.begins_with("floor") or (_ocean.depth_map != null and _ocean.depth_map.valid())) and FoamWang.ready
	if _frames % 20 == 0:
		print("frame %d fft %s depth %s wang %s Hs %.2f mem %d MB" % [_frames, _ocean.fft_active(),
			_ocean.depth_map != null and _ocean.depth_map.valid(), FoamWang.ready, _ocean.significant_height(),
			OS.get_static_memory_usage() / 1000000])
	if (_frames > _min and ok) or _frames > 600:
		var img := get_root().get_texture().get_image()
		img.save_png(_out)
		var nf := mini(20, _ft.size() - 1)
		print("avg_frame_ms %.1f (последние %d кадров)" % [(_ft[-1] - _ft[-1 - nf]) * 0.001 / nf, nf])
		print("shot ", _out, " depth_at(cam) ", _ocean.depth_at(_cam.position.x, _cam.position.z), " frame_ms ", _ocean.frame_ms)
		if _ocean.underwater != null:
			print("underwater: depth %.2f under_frac %.2f kind %s" % [_ocean.underwater.depth, _ocean.underwater.under_frac, _ocean.underwater.water.get("kind", "")])
		if _ocean.surf_zone != null:
			print("surf: sections %d Hb %.2f db %.2f" % [_ocean.surf_zone.section_count, _ocean.surf_zone.height_b, _ocean.surf_zone.depth_b])
		if _ocean.sea_floor:
			var sf := _ocean.sea_floor
			print("floor pos ", sf.global_position, " vis_tree ", sf.is_visible_in_tree(), " mesh ", sf.mesh, " aabb ", sf.get_aabb(), " mat ", sf.material_override)
		print("fog: ", _ocean.fog_state.get("regime", "-"), " density ", SeaFog.density(_ocean.fog_state) if not _ocean.fog_state.is_empty() else 0.0, " sea_floor visible ", _ocean.sea_floor.visible if _ocean.sea_floor else false)
		return true
	return false
