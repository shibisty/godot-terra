extends SceneTree
## F5: река по стоку + хребты + воксельные подмывы на синтетическом мире (копия — WORLD, по умолчанию
## /tmp/claude-0/rw/synthetic): godot --path . -s test/river_shot.gd -- <out.png> [view: bank|top|fall|far]
## Окружение: RIDGE=1 — сначала кисть хребтов, NOVOX=1 — без вокселей, R — радиус кисти реки, CX/CZ — центр поиска.
var _t: TerraTerrain
var _n := 0
var _cam: Camera3D
var _out := ""
var _view := "bank"
var _ready_n := 0
var _feats := []


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0] if a.size() > 0 else "/tmp/claude-0/shots/river.png"
	_view = a[1] if a.size() > 1 else "bank"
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
	_t.world_path = OS.get_environment("WORLD") if OS.get_environment("WORLD") != "" else "/tmp/claude-0/rw/synthetic"
	root.add_child(_t)
	_cam = Camera3D.new()
	_cam.far = 20000
	root.add_child(_cam)
	_cam.make_current()
	_cam.position = Vector3(0, 400, 0)
	_cam.look_at(Vector3(1, 0, 1))


func _env(k: String, d: float) -> float:
	return float(OS.get_environment(k)) if OS.get_environment(k) != "" else d


func _process(_d: float) -> bool:
	_n += 1
	if _n < 100000:
		if _t.streamer == null or _t.streamer.coverage(0) < 1.0:
			return _n > 4000
		_ready_n += 1
		if _ready_n < 10:
			return false
		var cx := _env("CX", 0.0)
		var cz := _env("CZ", 0.0)
		var b := TerraBrush.new(_t.world)
		var t0 := Time.get_ticks_msec()
		if OS.get_environment("RIDGE") != "":
			b.op = TerraBrush.Op.ERODE_RIDGE
			b.radius = 120.0
			b.strength = 3.0
			b.erode_depth = 3.0
			b.begin_stroke(cx, cz)
			for k in 4:
				b.dab(cx, cz, 0.1)
			b.end_stroke()
			print("ridge ms ", Time.get_ticks_msec() - t0, " delta ", b.last_erode_delta)
		# долина: самая длинная линия стока в квадрате 600 м
		var rl := b.river_lines(Rect2(cx - 300, cz - 300, 600, 600))
		var best: Dictionary = {}
		for L in rl["lines"]:
			if best.is_empty() or (L["pts"] as PackedVector3Array).size() > (best["pts"] as PackedVector3Array).size():
				best = L
		var pts: PackedVector3Array = best["pts"]
		print("valley pts ", pts.size(), " from ", pts[0], " to ", pts[-1])
		b.op = TerraBrush.Op.RIVER
		b.radius = _env("R", 30.0)
		b.strength = 1.0
		b.erode_depth = _env("DEPTH", 1.5)
		b.river_voxels = OS.get_environment("NOVOX") == ""
		t0 = Time.get_ticks_msec()
		b.begin_stroke(pts[0].x, pts[0].z)
		for q in range(0, pts.size(), 3):
			b.stroke_to(pts[q].x, pts[q].z, 0.05)
		b.end_stroke()
		print("river ms ", Time.get_ticks_msec() - t0, " features ", b.river_features.size())
		_feats = b.river_features
		for f in _feats.slice(0, 8):
			print("  ", f["kind"], " ", f["a"], " r ", snappedf(f["r"], 0.01))
		if not _feats.is_empty():
			t0 = Time.get_ticks_msec()
			var r := TerraVoxelChunk.place_features(_t, _feats, 24.0, 0.25, 16)
			print("voxels ms ", Time.get_ticks_msec() - t0, " placed ", r["placed"], " chunks ", (r["new"] as Array).size())
		# камера
		var f0: Dictionary = {}
		for f in _feats:
			if (_view == "fall" and f["kind"] == "pool") or (_view != "fall" and f["kind"] == "undercut"):
				f0 = f
				break
		var c: Vector3 = pts[pts.size() / 2]
		var nrm := Vector3.RIGHT
		if not f0.is_empty():
			c = f0["a"] if f0["b"] == Vector3.INF else (f0["a"] + f0["b"]) * 0.5
			var g := _t.world.height_at(c.x, c.z, 0)
			# от ниши — к оси реки (ниже)
			var lo := c
			for k in 16:
				var an := k * TAU / 16.0
				var p := c + Vector3(cos(an), 0, sin(an)) * 6.0
				var h := _t.world.height_at(p.x, p.z, 0)
				if h < _t.world.height_at(lo.x, lo.z, 0):
					lo = Vector3(p.x, h, p.z)
			nrm = Vector3(lo.x - c.x, 0, lo.z - c.z).normalized()
			print("view at ", c, " ground ", g)
		match _view:
			"top":
				_cam.global_position = c + Vector3(0, 60, 0.01)
				_cam.look_at(c)
			"far":
				_cam.global_position = c + nrm * 90.0 + Vector3(0, 60, 0)
				_cam.look_at(c)
			_:
				# с оси реки, вдоль течения: ближайшая к нише точка русла, отступ по касательной
				var rl2 := b.river_lines(Rect2(c.x - 80, c.z - 80, 160, 160))
				var bd := INF
				for L in rl2["lines"]:
					for q in (L["pts"] as PackedVector3Array).size():
						var dq := Vector2(L["pts"][q].x - c.x, L["pts"][q].z - c.z).length()
						if dq < bd:
							bd = dq
							pts = L["pts"]
				print("axis line dist ", bd)
				var bi := 0
				for q in pts.size():
					if Vector2(pts[q].x - c.x, pts[q].z - c.z).length() < Vector2(pts[bi].x - c.x, pts[bi].z - c.z).length():
						bi = q
				var tg := pts[mini(bi + 4, pts.size() - 1)] - pts[maxi(bi - 4, 0)]
				tg.y = 0.0
				tg = tg.normalized()
				var dist := _env("DIST", 12.0)
				var cp := pts[bi] - tg * dist
				cp.y = _t.world.height_at(cp.x, cp.z, 0) + _env("CAM_H", 1.8)
				_cam.global_position = cp
				_cam.look_at(c + Vector3(0, 0.3, 0))
		_n = 100000
	if _n >= 100008 and Time.get_ticks_msec() > int(_env("SHOT_MS", 60000)):
		get_root().get_texture().get_image().save_png(_out)
		print("shot")
		return true
	return false
