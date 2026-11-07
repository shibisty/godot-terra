extends SceneTree
## VP4: трава ковром — клетки ЦП против GPU на малом лугу (мир в памяти, холмы), доли на llvmpipe:
##   xvfb-run -a -s "-screen 0 960x540x24" godot --resolution 960x540 --path . -s test/grass_bench.gd -- \
##     mode=gpu radius=90 shots=/tmp/vp4_grass walk=200
## Луг как в стенде («Луг»: grass_meadow 0.75 + sedge 0.2, шаг 0.45 м, 3 варианта), near / mid — как apply_quality для
## клеток ЦП (10 / 22) или near= mid= (у клеток полоса — от ближнего угла клетки 8 м: на деле ~ +5.7 м).
## Замер (вид поперёк луга): вызовы отрисовки и треугольники травы (кадр с травой − без неё; у indirect Godot считает
## треугольники по ёмкости — для GPU настоящие — по счётчикам групп), время кадра GPU и ЦП рендера; ходьба (6 м/с при
## 60 к/с) и телепорт — время _process травы на главном потоке (сборка клеток / параметры GPU). Снимки:
## <shots>_<mode>_close.png (глаза 2 м), _across.png (поперёк луга), _up.png (20 м над землёй).

var _t: TerraTerrain
var _cam: Camera3D
var _f: TerraForest
var _g: TerraGrass
var _n := 0
var _phase := 0
var _c := Vector3.ZERO
var _mode := "gpu"
var _radius := 90.0
var _shots := ""
var _walk := 200
var _near := -1.0                    ## near= / mid= — свои полосы LOD (иначе как apply_quality стенда для ЦП)
var _mid := -1.0
var _flat := false                   ## ground=flat — плоскость вместо рельефа (память: сервер 8 ГБ)
var _ground: Node3D
var _pt := 0
var _acc := {}
var _frames: Array = []
var _shot_i := 0
var _vp := RID()
var _walk_ms := PackedFloat32Array()
var _walk_gpu := PackedFloat32Array()
var _tele_ms := PackedFloat32Array()
var _tele_frames := -1
const VIEWS := [["close", Vector3(0, 2.0, 0), 20.0, -12.0], ["across", Vector3(0, 1.7, 0), 20.0, -4.0],
	["up", Vector3(0, 20.0, 12.0), 20.0, -35.0]]


func _init() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.split("=")
		if kv.size() == 2:
			match kv[0]:
				"mode": _mode = kv[1]
				"radius": _radius = float(kv[1])
				"shots": _shots = kv[1]
				"walk": _walk = int(kv[1])
				"ground": _flat = kv[1] == "flat"
				"near": _near = float(kv[1])
				"mid": _mid = float(kv[1])
	var root := Node3D.new()
	get_root().add_child(root)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-38, -35, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 300.0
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
	if _flat:
		var mi := MeshInstance3D.new()
		var pm := PlaneMesh.new()
		pm.size = Vector2(1200, 1200)
		pm.subdivide_width = 8
		pm.subdivide_depth = 8
		mi.mesh = pm
		var m := StandardMaterial3D.new()
		var nt := NoiseTexture2D.new()
		nt.noise = FastNoiseLite.new()
		nt.noise.frequency = 0.08
		nt.seamless = true
		var gr := Gradient.new()
		gr.set_color(0, Color(0.2, 0.22, 0.09))
		gr.set_color(1, Color(0.36, 0.33, 0.17))
		nt.color_ramp = gr
		m.albedo_texture = nt
		m.uv1_scale = Vector3(120, 120, 1)
		m.roughness = 0.95
		mi.material_override = m
		_ground = Node3D.new()
		root.add_child(_ground)
		_ground.add_child(mi)
	else:
		_t = TerraTerrain.new()
		_t.world = TerraWorld.create_memory({"spacing": 1.0, "levels": 6, "generator": {"type": "noise", "seed": 3,
			"continent_amp": 0.0, "mountain_amp": 0.0, "hills_amp": 8.0, "hills_freq": 0.004, "detail_amp": 0.3}})
		_t.material_quality = 1          # без анти-тайлинга и трипланара: рельеф дешевле, доля травы виднее
		_t.surface_library = _light_library()
		_t.use_zones = false            # без пресета ландшафта (он ставит библиотеку с атласами лаборатории)
		root.add_child(_t)
	_cam = Camera3D.new()
	_cam.far = 5000.0
	_cam.fov = 70.0
	root.add_child(_cam)
	_cam.make_current()
	_vp = get_root().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(_vp, true)


func _ray(p: Vector3) -> Variant:
	if _flat:
		return Vector3(p.x, 0.0, p.z)
	return _t.raycast_local(Vector3(p.x, 9000, p.z), Vector3.DOWN, 30000.0)


func _look(off: Vector3, yaw: float, pitch: float) -> void:
	var p := _c + Vector3(off.x, 0.0, off.z)
	var g = _ray(p)
	if g != null:
		p = g
	_cam.global_position = p + Vector3(0, off.y, 0)
	_cam.rotation_degrees = Vector3(pitch, yaw, 0.0)


## Шаг травы вручную (её _process выключен): время на главном потоке, мс.
func _grass_step() -> float:
	var t0 := Time.get_ticks_usec()
	_g._process(1.0 / 60.0)
	return (Time.get_ticks_usec() - t0) / 1000.0


## ЦП: все клетки вокруг камеры сразу (снимки и замер — на готовом лугу).
func _cpu_fill() -> void:
	if _mode == "cpu":
		_g.clear()          # клетки, собранные до подгрузки тайлов рельефа, пусты — заново
		_g.update_around(_g.forest.to_local(_cam.global_position), _g.carpet_zones(), 0)


func _sample() -> Dictionary:
	return {"draws": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		"prims": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
		"gpu": RenderingServer.viewport_get_measured_render_time_gpu(_vp),
		"cpu": RenderingServer.viewport_get_measured_render_time_cpu(_vp) + RenderingServer.get_frame_setup_time_cpu()}


func _avg(a: Array) -> Dictionary:
	var out := {}
	for k in ["draws", "prims", "gpu", "cpu"]:
		var v := []
		for s in a:
			v.append(float(s[k]))
		v.sort()
		out[k] = v[v.size() / 2]      # медиана
	return out


var _last_phase := -1


func _rss(key := "VmRSS") -> String:
	var f := FileAccess.open("/proc/self/status", FileAccess.READ)
	if f == null:
		return ""
	while not f.eof_reached():
		var l := f.get_line()
		if l.begins_with(key):
			return l.replace("\t", " ").strip_edges()
	return ""


func _process(_d: float) -> bool:
	_n += 1
	if _phase != _last_phase:
		_last_phase = _phase
		print("phase %d · %s" % [_phase, _rss()])
	if _n > 20000:
		print("timeout")
		return true
	match _phase:
		0:
			var g = _ray(Vector3.ZERO)
			if g == null:
				return false
			_c = g
			_f = TerraForest.new()
			(_ground if _flat else _t).add_child(_f)
			_f.wind = 0.2
			var z := _f.add_zone({"name": "Луг", "species": [{"id": "grass_meadow", "p": 0.75}, {"id": "sedge", "p": 0.2}],
				"min_dist": 0.45, "max_dist": 0.9, "carpet": true, "age": [0.6, 1.0], "vitality": [0.7, 1.0], "variants": 3,
				"seed": 5})
			z.paint(_c.x, _c.z, 260.0, true)
			_g = _f.grass
			_g.set_process(false)
			_g.mode = 1 if _mode == "cpu" else 2
			_g.radius = _radius
			_g.mid = _mid if _mid > 0.0 else minf(22.0, _radius * 0.55)
			_g.near = _near if _near > 0.0 else minf(10.0, _radius * 0.25)
			_g.cast_shadows = false
			_look(VIEWS[1][1], VIEWS[1][2], VIEWS[1][3])
			_phase = 1
			_pt = _n
		1:
			# прогрев: рельеф, высоты на GPU, сетки видов; ЦП — все клетки
			_grass_step()
			if _n - _pt == 35:
				var t0 := Time.get_ticks_msec()
				_cpu_fill()
				print("%s: заполнение %.0f мс, клеток %d" % [_mode, Time.get_ticks_msec() - t0, _g._cells.size()])
			if _n - _pt > 40:
				_phase = 2
				_pt = _n
				_frames = []
		2:
			# замер: вид поперёк луга, трава есть
			_grass_step()
			if _n - _pt > 3:
				_frames.append(_sample())
			if _frames.size() >= 9:
				_acc["on"] = _avg(_frames)
				if _mode == "gpu":
					var d := _g.debug_read(false)
					var tris := 0
					for gi in d["groups"].size():
						var gr: Dictionary = d["groups"][gi]
						tris += int(gr["count"]) * _tris(_g._groups[gi]["mesh"])
					_acc["gpu_plants"] = d["total"]
					_acc["gpu_tris"] = tris
					_acc["groups"] = _g._groups.size()
					var surf := 0
					for gr in _g._groups:
						surf += int(gr.get("surfaces", 0)) if int(gr["cap"]) > 0 else 0
					_acc["surfaces"] = surf
				else:
					var tris := 0
					var mms := 0
					for k in _g._cells:
						for mi in (_g._cells[k]["node"] as Node).get_children():
							var mmi := mi as MultiMeshInstance3D
							mms += 1
							tris += mmi.multimesh.instance_count * _tris(mmi.multimesh.mesh)
					_acc["cpu_plants"] = _g.instances
					_acc["cpu_tris_all"] = tris
					_acc["multimeshes"] = mms
				_g.visible = false
				_phase = 3
				_pt = _n
				_frames = []
		3:
			# без травы — та же камера
			if _n - _pt > 3:
				_frames.append(_sample())
			if _frames.size() >= 9:
				_acc["off"] = _avg(_frames)
				_g.visible = true
				_phase = 4 if _shots != "" else 5
				_shot_i = 0
				_pt = _n
		4:
			# снимки трёх видов
			if _n == _pt + 1:
				var v: Array = VIEWS[_shot_i]
				_look(v[1], v[2], v[3])
				_cpu_fill()
			_grass_step()
			if _n - _pt > 10:
				var path := "%s_%s_%s.png" % [_shots, _mode, VIEWS[_shot_i][0]]
				get_root().get_texture().get_image().save_png(path)
				print("shot ", path)
				_shot_i += 1
				_pt = _n
				if _shot_i >= VIEWS.size():
					_phase = 5
		5:
			# ходьба: 6 м/с при 60 к/с (0.1 м за кадр), вперёд и чуть вбок; время травы на главном потоке
			if _n == _pt + 1:
				_look(VIEWS[1][1], VIEWS[1][2], VIEWS[1][3])
				_cpu_fill()
				_walk_ms = PackedFloat32Array()
				_walk_gpu = PackedFloat32Array()
			var fwd := -_cam.global_transform.basis.z
			fwd.y = 0.0
			var p := _cam.global_position + fwd.normalized() * 0.1
			var g = _ray(p)
			if g != null:
				p.y = g.y + 1.7
			_cam.global_position = p
			_cam.rotation_degrees.y += 0.15
			_walk_ms.append(_grass_step())
			_walk_gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(_vp))
			if _walk_ms.size() >= _walk:
				_phase = 6
				_pt = _n
		6:
			# телепорт на 150 м: сколько кадров до полной травы (ЦП) и время травы в эти кадры
			if _n == _pt + 1:
				var p := _cam.global_position + Vector3(150.0, 0.0, 40.0)
				var g = _ray(p)
				if g != null:
					p.y = g.y + 1.7
				_cam.global_position = p
				_tele_ms = PackedFloat32Array()
			_tele_ms.append(_grass_step())
			var done := _g.gpu_active() or _cells_pending() == 0
			if done and _tele_frames < 0:
				_tele_frames = _tele_ms.size()
			if _tele_ms.size() >= 400 or (_tele_frames >= 0 and _tele_ms.size() >= _tele_frames + 2):
				_report()
				return true
	return false


func _cells_pending() -> int:
	var cc := _g.forest.to_local(_cam.global_position)
	var rc := ceili(_g.radius / _g.cell)
	var c0 := Vector2i(floori(cc.x / _g.cell), floori(cc.z / _g.cell))
	var n := 0
	for dz in range(-rc, rc + 1):
		for dx in range(-rc, rc + 1):
			var k := Vector2i(c0.x + dx, c0.y + dz)
			var ctr := Vector2((k.x + 0.5) * _g.cell, (k.y + 0.5) * _g.cell)
			if ctr.distance_to(Vector2(cc.x, cc.z)) - _g.cell * 0.71 <= _g.radius and not _g._cells.has(k):
				n += 1
	return n


func _tris(m: Mesh) -> int:
	if m == null:
		return 0
	var n := 0
	for s in m.get_surface_count():
		var a := m.surface_get_arrays(s)
		var idx = a[Mesh.ARRAY_INDEX]
		n += (idx.size() if idx != null else (a[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()) / 3
	return n


func _stats(a: PackedFloat32Array) -> String:
	var v := Array(a)
	v.sort()
	var s := 0.0
	for x in v:
		s += x
	return "сред %.2f · p95 %.2f · макс %.2f мс" % [s / maxf(1, v.size()), v[int(v.size() * 0.95)], v[v.size() - 1]]


func _report() -> void:
	var on: Dictionary = _acc["on"]
	var off: Dictionary = _acc["off"]
	print("=== VP4 grass bench: mode %s, radius %.0f, near %.0f, mid %.0f, %s ===" % [_mode, _radius, _g.near, _g.mid,
		"плоскость" if _flat else "рельеф"])
	print("кадр с травой: вызовов %d, треуг. %d, GPU %.1f мс, ЦП рендера %.1f мс" % [on["draws"], on["prims"], on["gpu"], on["cpu"]])
	print("кадр без травы: вызовов %d, треуг. %d, GPU %.1f мс, ЦП рендера %.1f мс" % [off["draws"], off["prims"], off["gpu"], off["cpu"]])
	print("трава: вызовов %d, GPU +%.1f мс, ЦП рендера +%.1f мс" % [on["draws"] - off["draws"], on["gpu"] - off["gpu"], on["cpu"] - off["cpu"]])
	if _mode == "gpu":
		print("трава GPU: растений в кадре %d, треуг. %d (Godot считает по ёмкости: %d), групп %d, поверхностей %d" % [
			_acc["gpu_plants"], _acc["gpu_tris"], on["prims"] - off["prims"], _acc["groups"], _acc["surfaces"]])
	else:
		print("трава ЦП: растений в клетках %d (все, без отсечения), треуг. в кадре %d, MultiMesh %d" % [
			_acc["cpu_plants"], on["prims"] - off["prims"], _acc["multimeshes"]])
	print("ходьба %d кадров: трава на главном потоке %s; GPU кадра %s" % [_walk_ms.size(), _stats(_walk_ms), _stats(_walk_gpu)])
	print("телепорт 155 м: трава готова через %d кадров; главный поток %s" % [_tele_frames, _stats(_tele_ms)])
	print("перегенераций GPU %d, клеток ЦП %d" % [_g.gpu_runs, _g.cells_built])
	print(_rss("VmHWM"), " · ", _rss())


## Лёгкая библиотека поверхностей (сервер 8 ГБ): процедурные текстуры без атласов лаборатории и слоёв деталей.
static func _light_library() -> TerraSurfaceLibrary:
	var lib := TerraSurfaceLibrary.default_library()
	lib.auto_details = false
	lib.micro_size = 256
	lib.wang_size = 2048
	for s in lib.surfaces:
		s.use_preset_material = false
	return lib
