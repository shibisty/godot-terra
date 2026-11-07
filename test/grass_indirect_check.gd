extends SceneTree
## VP4.1: рисует ли Godot indirect MultiMesh по числу из буфера команд (а не по ёмкости) во ВСЕХ проходах — экран
## (предпроход глубины + цвет) и тени (4 каскада). Сцена: плоскость, солнце с тенью, одна группа indirect MultiMesh
## (сетка — куб, растения по сетке 0.5 м вокруг камеры), тень вкл. Случаи (по 9 кадров, медиана GPU):
##   A — ёмкость N, число N; B — ёмкость BIG, число N; C — ёмкость BIG, число BIG; D — ёмкость BIG, число 0.
## Если B ≈ A (а не ≈ C) — число из буфера команд соблюдается во всех проходах.
##   xvfb-run -a -s "-screen 0 640x360x24" godot --resolution 640x360 --path . -s test/grass_indirect_check.gd

const N := 2000
const BIG := 120000

var _vp := RID()
var _cases := [["A", N, N], ["B", BIG, N], ["C", BIG, BIG], ["D", BIG, 0]]
var _ci := 0
var _n := 0
var _t0 := 0
var _frames := []
var _mm := RID()
var _inst := RID()
var _mesh: Mesh
var _out := {}


func _init() -> void:
	var root := Node3D.new()
	get_root().add_child(root)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35, 160, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 1000.0
	sun.directional_shadow_split_1 = 0.025
	sun.directional_shadow_split_2 = 0.09
	sun.directional_shadow_split_3 = 0.32
	root.add_child(sun)
	var pl := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(800, 800)
	pl.mesh = pm
	root.add_child(pl)
	var cam := Camera3D.new()
	cam.fov = 75.0
	cam.far = 3000.0
	cam.position = Vector3(0, 1.7, 0)
	cam.rotation_degrees = Vector3(-6, 0, 0)
	root.add_child(cam)
	cam.make_current()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.05, 0.6, 0.05)
	bm.subdivide_height = 8           # 4·9·2 + … ≈ 76 треугольников — как лёгкое растение
	_mesh = bm
	_vp = get_root().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(_vp, true)


func _make(cap: int, count: int) -> void:
	if _inst.is_valid():
		RenderingServer.free_rid(_inst)
		RenderingServer.free_rid(_mm)
	_mm = RenderingServer.multimesh_create()
	RenderingServer.multimesh_allocate_data(_mm, cap, RenderingServer.MULTIMESH_TRANSFORM_3D, false, false, true)
	RenderingServer.multimesh_set_mesh(_mm, _mesh.get_rid())
	RenderingServer.multimesh_set_custom_aabb(_mm, AABB(Vector3(-200, -1, -200), Vector3(400, 3, 400)))
	# экземпляры: сетка 0.5 м по кругу вокруг камеры (первые count — ближние: спираль по кольцам)
	var buf := PackedFloat32Array()
	buf.resize(cap * 12)
	var side := ceili(sqrt(float(cap)))
	var pts := []
	for i in side * side:
		var x := (i % side - side / 2) * 0.5
		var z := (i / side - side / 2) * 0.5
		pts.append(Vector2(x, z))
	pts.sort_custom(func(a, b): return a.length_squared() < b.length_squared())
	for i in cap:
		var p: Vector2 = pts[i]
		var o := i * 12
		buf[o] = 1.0
		buf[o + 3] = p.x
		buf[o + 5] = 1.0
		buf[o + 7] = 0.3
		buf[o + 10] = 1.0
		buf[o + 11] = p.y
	RenderingServer.multimesh_set_buffer(_mm, buf)
	_inst = RenderingServer.instance_create2(_mm, get_root().get_world_3d().scenario)
	RenderingServer.instance_geometry_set_cast_shadows_setting(_inst, RenderingServer.SHADOW_CASTING_SETTING_ON)
	var cmd := RenderingServer.multimesh_get_command_buffer_rd_rid(_mm)
	var surfaces := _mesh.get_surface_count()
	RenderingServer.call_on_render_thread(func():
		var rd := RenderingServer.get_rendering_device()
		var d := PackedInt32Array()
		var cur := rd.buffer_get_data(cmd).to_int32_array()
		for s in surfaces:
			cur[s * 5 + 1] = count
		d = cur
		rd.buffer_update(cmd, 0, d.size() * 4, d.to_byte_array()))


func _process(_d: float) -> bool:
	_n += 1
	if _ci >= _cases.size():
		_report()
		return true
	var c: Array = _cases[_ci]
	if _frames.is_empty() and _n - _t0 == 1:
		_make(c[1], c[2])
	if _n - _t0 > 6:
		var V := RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE
		var S := RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW
		var P := RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME
		_frames.append([RenderingServer.viewport_get_measured_render_time_gpu(_vp),
			RenderingServer.viewport_get_render_info(_vp, V, P), RenderingServer.viewport_get_render_info(_vp, S, P)])
	if _frames.size() >= 9:
		var g := []
		for f in _frames:
			g.append(f[0])
		g.sort()
		_out[c[0]] = [c[1], c[2], g[g.size() / 2], _frames[-1][1], _frames[-1][2]]
		_frames = []
		_ci += 1
		_t0 = _n
	return false


func _report() -> void:
	print("=== indirect MultiMesh: число из буфера команд (тень вкл., 4 каскада) ===")
	for k in _out:
		var o: Array = _out[k]
		print("%s: ёмкость %6d, число %6d → GPU %7.2f мс; Godot считает треуг. экран %d, тени %d" % [k, o[0], o[1], o[2], o[3], o[4]])
	var a: float = _out["A"][2]
	var b: float = _out["B"][2]
	var c: float = _out["C"][2]
	var d: float = _out["D"][2]
	print("B−D %.2f мс (A−D %.2f), C−D %.2f мс: %s" % [b - d, a - d, c - d,
		"число соблюдается во всех проходах" if absf(b - a) < 0.25 * (c - d) else "РИСУЕТСЯ ПО ЁМКОСТИ"])
