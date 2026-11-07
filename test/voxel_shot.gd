extends SceneTree
## T1: воксельный кусок — вход в пещеру на склоне: godot --path . -s test/voxel_shot.gd -- <out.png> [view: out|in|top|lod]
var _t: TerraTerrain
var _n := 0
var _cam: Camera3D
var _out := ""
var _view := "out"
var _ch: TerraVoxelChunk
var _g: Vector3
func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0] if a.size() > 0 else "/tmp/claude-0/shots/voxel.png"
	_view = a[1] if a.size() > 1 else "out"
	var root := Node3D.new()
	get_root().add_child(root)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35, -60, 0)
	sun.shadow_enabled = true
	root.add_child(sun)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.55, 0.65, 0.8)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.6, 0.65, 0.75)
	e.ambient_light_energy = 0.5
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
	if _n % 20 == 0 or _n >= 100000:
		print("frame ", _n, " t ", Time.get_ticks_msec())
	if _n < 100000:
		var g = _t.raycast_local(Vector3(0, 9000, 0), Vector3.DOWN, 30000.0)
		if g == null:
			return _n > 3000
		# самый крутой склон поблизости (вход в пещеру — сбоку холма)
		var bs := -1.0
		for zi in range(-10, 11):
			for xi in range(-10, 11):
				var p0: Vector3 = g + Vector3(xi * 25.0, 0, zi * 25.0)
				var c0 = _t.raycast_local(p0 + Vector3(0, 5000, 0), Vector3.DOWN, 20000.0)
				var c1 = _t.raycast_local(p0 + Vector3(4, 5000, 0), Vector3.DOWN, 20000.0)
				var c2 = _t.raycast_local(p0 + Vector3(0, 5000, 4), Vector3.DOWN, 20000.0)
				if c0 == null or c1 == null or c2 == null:
					continue
				var sl: float = Vector2(c1.y - c0.y, c2.y - c0.y).length() / 4.0
				if sl > bs and sl < 1.2:
					bs = sl
					g = c0
		print("slope ", bs)
		_g = g
		# склон: направление вверх по склону
		var best := Vector3.ZERO
		var bh := -INF
		for k in 16:
			var an := k * TAU / 16.0
			var d := Vector3(cos(an), 0, sin(an))
			var hh = _t.raycast_local(g + d * 10.0 + Vector3(0, 5000, 0), Vector3.DOWN, 20000.0)
			if hh != null and hh.y > bh:
				bh = hh.y
				best = d
		_ch = TerraVoxelChunk.new()
		_t.add_child(_ch)
		_ch.size = Vector3(20, 12, 20)
		_ch.cell = 0.25
		_ch.position = Vector3(g.x - 10, 0, g.z - 10)
		_ch.fit_to_terrain(6.0, 3.0)
		var c := Vector3(10, 0, 10)
		var h0 := _ch.terrain_height(_ch.position.x + 10, _ch.position.z + 10) - _ch.position.y
		# вход на склоне, тоннель вглубь холма вниз, в конце грот
		var a0 := c - best * 3.0 + Vector3(0, h0 + 0.6, 0)
		var b0 := c + best * 6.0 + Vector3(0, h0 - 2.5, 0)
		_ch.collision = OS.get_environment("NOCOL") == ""
		if OS.get_environment("BRUSH") != "":
			# как кистью: насыпать вал, затем прокопать под ним проход (арка) — отпечатками, с замером
			_ch.rebuild()
			var side := best.cross(Vector3.UP)
			var ms := []
			var sd := 1
			for q in 14:
				var pc := c + side * (q - 7) * 0.6 + Vector3(0, h0 + 0.3, 0)
				var t0 := Time.get_ticks_usec()
				_ch.apply_ops([{"op": "add", "shape": "sphere", "a": pc, "r": 2.2, "smooth": 0.6, "rough": 0.3, "rough_scale": 1.4, "seed": sd}], false)
				ms.append((Time.get_ticks_usec() - t0) / 1000.0)
				sd += 1
			for q in 20:
				var pc2 := c - best * 4.0 + best * q * 0.45 + Vector3(0, h0 + 0.9, 0)
				var t1 := Time.get_ticks_usec()
				_ch.apply_ops([{"op": "dig", "shape": "sphere", "a": pc2, "r": 1.3, "smooth": 0.4, "rough": 0.25, "rough_scale": 0.9, "seed": sd}], false)
				ms.append((Time.get_ticks_usec() - t1) / 1000.0)
				sd += 1
			_ch.finish_stroke()
			ms.sort()
			print("dab ms median ", ms[ms.size() / 2], " max ", ms[-1], " ops ", _ch.ops.size())
			a0 = c - best * 4.0 + Vector3(0, h0 + 0.9, 0)
			b0 = c + best * 5.0 + Vector3(0, h0 + 0.9, 0)
		else:
			_ch.dig_tunnel(a0, b0, 1.6)
			_ch.dig_sphere(b0 + best * 1.5, 2.6, 0.5)
		_ch.rebuild()
		var tr0 := Time.get_ticks_usec()
		_ch.rebuild()
		print("full rebuild ms ", (Time.get_ticks_usec() - tr0) / 1000.0)
		if OS.get_environment("NOHOLE") != "":
			_t.renderer.voxel_unregister(_ch)
		if OS.get_environment("NOMESH") != "":
			_ch.mesh_instance.visible = false
		if OS.get_environment("STDMAT") != "":
			var sm := StandardMaterial3D.new()
			sm.albedo_color = Color(0.5, 0.4, 0.3)
			_ch.mesh_instance.material_override = sm
		print("voxel ", _ch.last_ms, " ms, hole ", _ch.hole_fraction(), " tris ", (_ch.mesh_instance.mesh as ArrayMesh).get_faces().size() / 3 if _ch.mesh_instance.mesh.get_surface_count() > 0 else 0)
		# отладка: вершины не на рельефе вне дыры
		if OS.get_environment("VDBG") != "":
			var mp: PackedVector3Array = (_ch.mesh_instance.mesh as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
			var bb := AABB()
			var nb := 0
			for v in mp:
				var th := _ch.terrain_height(_ch.position.x + v.x, _ch.position.z + v.z) - _ch.position.y
				if absf(v.y - th) > 0.3:
					if nb == 0:
						bb = AABB(v, Vector3.ZERO)
					bb = bb.expand(v)
					nb += 1
			print("off-surface verts ", nb, " bbox ", bb, " size ", _ch.size, " a0 ", a0, " b0 ", b0)
		var wa := _ch.to_global(a0)
		match _view:
			"in":
				_cam.global_position = _ch.to_global(a0 + best * 2.0 + Vector3(0, -0.4, 0))
				_cam.look_at(_ch.to_global(b0 + best * 1.5))
			"top":
				_cam.global_position = wa + Vector3(0, 25, 0.01)
				_cam.look_at(wa)
			"lod":
				_cam.global_position = wa - best * 60.0 + Vector3(0, 25, 0)
				_cam.look_at(wa)
			_:
				_cam.global_position = wa - best * 9.0 + Vector3(0, 3.0, 0) + best.cross(Vector3.UP) * 4.0
				_cam.look_at(wa + best * 2.0 - Vector3(0, 0.5, 0))
		_n = 100000
	if _n >= 100006 and Time.get_ticks_msec() > int(OS.get_environment("SHOT_MS") if OS.get_environment("SHOT_MS") != "" else "100000"):
		get_root().get_texture().get_image().save_png(_out)
		print("shot")
		return true
	return false
