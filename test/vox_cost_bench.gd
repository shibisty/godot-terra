extends SceneTree
## VP2v (claude/veg_perf_plan.md): цена дерева на экране — стена одинаковых деревьев высотой px пикс. (масштаб 1080p,
## не больше 2500) — сетка LOD 2 против вокселей (уровень по voxel_px), по кругу reps раз; GPU мс / дерево. Тени
## выкл. Отчёт — в консоль и user://vox_cost_bench.txt. vox_bench.bat или
## godot --path . --resolution 1920x1080 -s res://test/vox_cost_bench.gd -- species=spruce px=140,70,35,16,8 reps=2
const VK := 703.8
var _cam: Camera3D
var _holder: Node3D
var _jobs := []
var _ji := -1
var _acc := []
var _frames := 3
var _res := {}
var _vpx := 1.5
var _cur := ""
var _l2: Mesh
var _built := {}
var _H := 10.0
var _l2tris := 0
var _log := []

func _init() -> void:
	var species := "spruce"
	var pxs := [140, 70, 35, 16, 8]
	var reps := 2
	for a in OS.get_cmdline_user_args():
		var kv := (a as String).split("=")
		match kv[0]:
			"species": species = kv[1]
			"px": pxs = Array(kv[1].split(",")).map(func(x): return int(x))
			"reps": reps = int(kv[1])
			"frames": _frames = int(kv[1])
	var root := Node3D.new()
	get_root().add_child(root)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, -40, 0)
	sun.shadow_enabled = false
	root.add_child(sun)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.62, 0.72, 0.86)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.55, 0.62, 0.72)
	env.environment = e
	root.add_child(env)
	_cam = Camera3D.new()
	_cam.far = 20000.0
	root.add_child(_cam)
	_cam.make_current()
	_holder = Node3D.new()
	root.add_child(_holder)
	# дерево: сетка LOD 2 и воксели того же варианта
	var sp := TerraPlantLab.spec(species)
	var r2 := TerraPlantLab.generate_raw(sp, 0.8, 1.0, 1, 2, {})
	var f2 := TerraPlantLab.finish(sp, r2, 0.8, 1.0, 1, {})
	_l2 = f2["mesh"]
	_l2tris = int(f2["stats"]["tris"])
	var raw0 := TerraPlantLab.generate_raw(sp, 0.8, 1.0, 1, 0, {})
	var f0 := TerraPlantLab.finish(sp, raw0, 0.8, 1.0, 1, {})
	_H = float(f0["stats"]["height"])
	var vox := TerraPlantVoxels.voxelize(TerraPlantVoxels.surfaces_input(raw0, TerraPlantVoxels.atlas_inputs(f0["materials"])))
	_built = TerraPlantVoxels.build(vox, f0["materials"])
	for r in reps:
		for px in pxs:
			var li := TerraPlantVoxels.level_for(_built["levels"], _H, float(px), _vpx)
			_jobs.append([px, "mesh", -1])
			_jobs.append([px, "vox", li])
			_jobs.append([px, "none", -1])
	RenderingServer.viewport_set_measure_render_time(get_root().get_viewport_rid(), true)

func _next() -> void:
	_ji += 1
	_acc = []
	for c in _holder.get_children():
		c.queue_free()
	if _ji >= _jobs.size():
		return
	var j: Array = _jobs[_ji]
	var px: int = j[0]
	var vs := Vector2(get_root().get_visible_rect().size)
	# стена деревьев: шаг 1.15 высоты по вертикали, 0.6 по горизонтали (кроны рядом, не друг на друге)
	var cols := int(vs.x / (px * 0.6))
	var rows := int(vs.y / (px * 1.15))
	var n := mini(cols * rows, 2500)
	cols = mini(cols, n)
	rows = (n + cols - 1) / cols
	var D := 5.0 * _H
	_cam.fov = rad_to_deg(2.0 * atan((vs.y * 0.5) / (float(px) / _H * D)))
	_cam.position = Vector3(0, 0, D)
	_cam.look_at(Vector3.ZERO)
	var m_per_px := _H / float(px)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _l2 if j[1] == "mesh" else (_built["levels"][j[2]]["mesh"] if j[1] != "none" else _l2)
	mm.instance_count = n if j[1] != "none" else 0
	var box := AABB()
	for i in mm.instance_count:
		var x := (i % cols - cols * 0.5 + 0.5) * px * 0.6 * m_per_px
		var y := (i / cols - rows * 0.5) * px * 1.15 * m_per_px
		var xf := Transform3D(Basis(Vector3.UP, float(i) * 2.399), Vector3(x, y, 0))
		mm.set_instance_transform(i, xf)
		box = (xf * (_built["aabb"] as AABB)) if i == 0 else box.merge(xf * (_built["aabb"] as AABB))
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if j[1].begins_with("vox"):
		mi.material_override = _built["levels"][j[2]]["material"]
		mi.custom_aabb = box
	TerraPlant.set_instance_state(mi, {"season": 0.55, "wind": 0.0})
	_holder.add_child(mi)
	j.append(n)

func _out(t: String) -> void:
	print(t)
	_log.append(t)


func _process(_d: float) -> bool:
	if _ji < 0:
		_next()
		return false
	if _ji >= _jobs.size():
		for k in _res:
			var a: Array = _res[k]
			_out("MEAN %-16s %8.1f ms" % [k, a.reduce(func(x, y): return x + y) / a.size()])
		var fa := FileAccess.open("user://vox_cost_bench.txt", FileAccess.WRITE)
		if fa != null:
			fa.store_string("\n".join(_log) + "\n")
		return true
	var vp := get_root().get_viewport_rid()
	_acc.append([RenderingServer.viewport_get_measured_render_time_gpu(vp), RenderingServer.viewport_get_render_info(vp,
		RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME)])
	if _acc.size() >= _frames + 3:
		var s := 0.0
		for i in range(3, _acc.size()):
			s += _acc[i][0]
		s /= _frames
		var j: Array = _jobs[_ji]
		var key := "%d %s" % [j[0], j[1]]
		if not _res.has(key):
			_res[key] = []
			get_root().get_texture().get_image().save_png("user://vox_cost_%d_%s.png" % [j[0], j[1]])
		_res[key].append(s)
		_out("COST px %3d %-9s level %2d trees %4d gpu %8.1f ms prims %8d (per tree %d) l2tris %d" % [j[0], j[1], j[2], j[3], s,
			_acc[-1][1], _acc[-1][1] / maxi(1, j[3]), _l2tris])
		_next()
	return false
