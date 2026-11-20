extends SceneTree
## 13.11: пожар дерева (контейнер, xvfb): береза, поджог у ствола на 1 м; снимки по фронту огня 2, 6, 12 м, догорело.
## xvfb-run -a -s "-screen 0 1280x720x24" godot --resolution 1280x720 --path . --rendering-driver vulkan -s test/fire_shot.gd -- [out_prefix] [вид] [ночь 0/1]

const Breaker := preload("res://stand/scripts/stand_tree_break.gd")
var _out := "/tmp/fire"
var _sp := "birch"
var _br: Node3D
var _cam: Camera3D
var _n := 0
var _H := 10.0
var _marks := [6.0, 12.0, 18.0, 1000.0]
var _mi := 0
var _fire: Node
var _night := false


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		_out = a[0]
	if a.size() > 1:
		_sp = a[1]
	if a.size() > 2:
		_night = a[2] == "1"
	var root3 := Node3D.new()
	get_root().add_child(root3)
	var we := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.03, 0.04, 0.07) if _night else Color(0.55, 0.68, 0.85)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.05, 0.06, 0.08) if _night else Color(0.5, 0.55, 0.6)
	e.tonemap_mode = Environment.TONE_MAPPER_AGX
	e.glow_enabled = true
	we.environment = e
	root3.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	sun.light_energy = 0.05 if _night else 1.0
	sun.shadow_enabled = true
	root3.add_child(sun)
	var ground := StaticBody3D.new()
	var gcs := CollisionShape3D.new()
	gcs.shape = WorldBoundaryShape3D.new()
	ground.add_child(gcs)
	var gm := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(200, 200)
	gm.mesh = pm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.25, 0.32, 0.18)
	gm.material_override = mat
	ground.add_child(gm)
	root3.add_child(ground)
	_cam = Camera3D.new()
	root3.add_child(_cam)
	_cam.make_current()
	var r := TerraPlantLab.make(_sp, 0.8, 1.0, 11, 0, {"death": 0, "mutation": 0, "no_near_needles": true})
	var m: Mesh = r["mesh"]
	var st: Dictionary = r["stats"]
	_H = float(st.get("height", 10.0))
	_br = Breaker.new()
	root3.add_child(_br)
	var xf := Transform3D(Basis(Vector3.UP, 0.4), Vector3.ZERO)
	var mi := MeshInstance3D.new()
	mi.mesh = m
	_br.add_child(mi)
	mi.global_transform = xf
	var rec := {"xf": xf, "surfs": preload("res://addons/terra/core/terra_plant_break.gd").surfaces_of(m), "mi": mi,
		"tm": m.generate_triangle_mesh(), "e": {"trunk_r": float(st.get("trunk_radius", 0.2)), "H": _H}, "body": null}
	_br._broken.append(rec)
	# 13.11: соседи — ещё две березы в ряд (огонь перекидывается)
	for k in [1, 2]:
		var xk := Transform3D(Basis(Vector3.UP, 0.4 + k), Vector3(0.0, 0.0, -5.5 * k))
		var mk := MeshInstance3D.new()
		mk.mesh = m
		_br.add_child(mk)
		mk.global_transform = xk
		_br._broken.append({"xf": xk, "surfs": preload("res://addons/terra/core/terra_plant_break.gd").surfaces_of(m),
			"mi": mk, "tm": rec["tm"], "e": {"trunk_r": float(st.get("trunk_radius", 0.2)), "H": _H,
			"crown_r": float(st.get("crown_radius", 2.5))}, "body": null})
	rec["e"]["crown_r"] = float(st.get("crown_radius", 2.5))
	var d := maxf(_H * 1.6, 9.0)
	_cam.look_at_from_position(Vector3(d * 1.1, _H * 0.5, -5.5 + d * 0.4), Vector3(0, _H * 0.45, -5.5))


func _process(_d: float) -> bool:
	_n += 1
	if _n == 5:
		var from := Vector3(-6, 1.0, 0.0)
		print("fire_shot: ", _br.ignite(from, Vector3(1, 0, 0)))
		_fire = (_br.fires() as Array)[0] if not _br.fires().is_empty() else null
		return _fire == null
	if _fire == null:
		return false
	var fr: float = _fire.front
	if _mi < _marks.size() and (fr >= _marks[_mi] or (_marks[_mi] > 999.0 and _fire.done)):
		print("fire_shot: горит деревьев ", _br.fires().size())
		var p := "%s_%d_front%.0f.png" % [_out, _mi, fr]
		get_root().get_texture().get_image().save_png(p)
		print("fire_shot: ", p)
		_mi += 1
		return _mi >= _marks.size()
	return false
