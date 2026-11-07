extends SceneTree
## Микрорельеф зон до метра: по зоне — участок 48×48 м (шаг 0.25 м) с её генераторами из zones.json, вид под углом.
## xvfb-run … -s test/micro_shot.gd -- out.png zone_id [основа: flat|slope|valley]
var _n := 0
var _out := ""


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0]
	var zid := a[1] if a.size() > 1 else "bog_raised"
	var base := a[2] if a.size() > 2 else "flat"
	var n := 192
	var cell := 0.25
	var h := PackedFloat32Array()
	h.resize(n * n)
	for j in n:
		for i in n:
			var x := i * cell
			var z := j * cell
			var v := 0.0
			if base == "slope":
				v = -x * tan(deg_to_rad(24.0)) + 0.6 * sin(z * 0.15)
			elif base == "valley":
				v = -x * 0.08 + absf(z - n * cell * 0.5) * 0.12
			elif base == "rock":
				v = -x * tan(deg_to_rad(32.0))
			h[j * n + i] = v + 0.3 * sin(x * 0.11) * cos(z * 0.09)
	var zp: Dictionary = TerraPresets.shared().resolved("zones", zid)
	var ops: Array = (zp.get("relief", {}) as Dictionary).get("micro", [])
	var d: PackedFloat32Array = TerraNative.core().call("micro_relief", h, n, n, {"cell": cell, "seed": 3,
		"zones": [ops], "uniform_zone": 0})
	for k in h.size():
		h[k] += d[k]
	var col: Color = Color(0.4, 0.5, 0.25)
	var c3 = zp.get("color", [0.4, 0.5, 0.25])
	col = Color(c3[0], c3[1], c3[2]).lerp(Color(0.45, 0.42, 0.35), 0.35)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half := n * cell * 0.5
	for j in n - 1:
		for i in n - 1:
			for q in [[i, j], [i + 1, j], [i, j + 1], [i + 1, j], [i + 1, j + 1], [i, j + 1]]:
				var k: int = q[1] * n + q[0]
				var t := clampf(0.5 + d[k] * 1.5, 0.0, 1.0)
				st.set_color(col.darkened(0.25).lerp(col.lightened(0.2), t))
				st.add_vertex(Vector3(q[0] * cell - half, h[k], q[1] * cell - half))
	st.generate_normals()
	var root := Node3D.new()
	get_root().add_child(root)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.95
	mi.material_override = m
	root.add_child(mi)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-28, -130, 0)
	sun.shadow_enabled = true
	root.add_child(sun)
	var we := WorldEnvironment.new()
	var en := Environment.new()
	en.background_mode = Environment.BG_COLOR
	en.background_color = Color(0.62, 0.74, 0.88)
	en.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	en.ambient_light_color = Color(0.55, 0.6, 0.7)
	en.ambient_light_energy = 0.4
	we.environment = en
	root.add_child(we)
	var cam := Camera3D.new()
	cam.fov = 55.0
	root.add_child(cam)
	var cy := h[(n / 2) * n + n / 2]
	cam.look_at_from_position(Vector3(-4, cy + 16, 30), Vector3(0, cy - 2, -4))
	cam.make_current()
	print(zid, " micro range ", _rng(d))


static func _rng(d: PackedFloat32Array) -> Vector2:
	var lo := INF
	var hi := -INF
	for v in d:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	return Vector2(lo, hi)


func _process(_d: float) -> bool:
	_n += 1
	if _n == 6:
		get_root().get_texture().get_image().save_png(_out)
		return true
	return false
