extends SceneTree
## Кора из объёма на стволе: нормаль+AO | POM+тень щелей | POM + пилинг (луб, древесина).
## godot --path . -s test/pom_shot.gd -- <out.png> [preset] [res] [sun_deg]
var _n := 0
var _out := ""
var _strip := false
var _cam: Camera3D
var _vi := 0
var _views := [[Vector3(0, 0.3, 9.0), Vector3(0, 0, 0)], [Vector3(0, 0.15, 2.3), Vector3(0, 0, 0)],
	[Vector3(0.18, 0.12, 0.8), Vector3(0.0, 0.0, 0.3)]]
func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0] if a.size() > 0 else "/tmp/claude-0/shots/pom.png"
	var pid := a[1] if a.size() > 1 else "juniper_old"
	var res := int(a[2]) if a.size() > 2 else 256
	var sun_deg := float(a[3]) if a.size() > 3 else 70.0
	var root := Node3D.new()
	get_root().add_child(root)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.22, 0.23, 0.25)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.55, 0.6, 0.7)
	e.ambient_light_energy = 0.35
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-15, sun_deg, 0)   # низкое боковое солнце — тени в щелях
	sun.light_energy = 1.5
	sun.shadow_enabled = true
	root.add_child(sun)
	var p := TerraVolume.preset(pid)
	p["res"] = res
	var maps := TerraVolume.bake(p)
	print("bake ", maps["info"])
	var r := 0.32
	for k in 3:
		var cy := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = r
		cm.bottom_radius = r
		cm.height = 2.4
		cm.radial_segments = 48
		cm.rings = 4
		cy.mesh = cm
		var m := TerraVolume.material(maps)
		m.set_shader_parameter("uv_meters", Vector2(TAU * r, 2.4))
		m.set_shader_parameter("pom", k > 0)
		m.set_shader_parameter("horizon_shadow", k > 0)
		m.set_shader_parameter("peel", 1.6 if k == 2 else 0.0)
		cy.material_override = m
		cy.position = Vector3((k - 1) * 0.8, 0, 0)
		root.add_child(cy)
	var cam := Camera3D.new()
	cam.fov = 40
	root.add_child(cam)
	var close := a.size() > 4 and a[4] == "close"
	_strip = a.size() > 4 and a[4] == "strip"
	_cam = cam
	if _strip:
		cam.look_at_from_position(_views[0][0], _views[0][1])
	elif close:
		cam.look_at_from_position(Vector3(0.18, 0.12, 0.8), Vector3(0.0, 0.0, 0.3))
	else:
		cam.look_at_from_position(Vector3(0, 0.15, 2.3), Vector3(0, 0, 0))
	cam.make_current()
func _process(_d: float) -> bool:
	_n += 1
	if _strip:
		if _n % 12 == 0:
			get_root().get_texture().get_image().save_png(_out.get_basename() + "_%d.png" % _vi)
			_vi += 1
			if _vi >= _views.size():
				print("shot")
				return true
			_cam.look_at_from_position(_views[_vi][0], _views[_vi][1])
		return false
	if _n == 12:
		get_root().get_texture().get_image().save_png(_out)
		print("shot")
		return true
	return false
