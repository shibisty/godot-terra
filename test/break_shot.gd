extends SceneTree
## 13.11: излом дерева (контейнер, xvfb): береза — клик по стволу на 3 м и по ветви, 2.5 с физики; снимки до и после.
## xvfb-run -a -s "-screen 0 1280x720x24" godot --resolution 1280x720 --path . --rendering-driver vulkan -s test/break_shot.gd -- [out_prefix] [вид]

const Breaker := preload("res://stand/scripts/stand_tree_break.gd")
var _out := "/tmp/break"
var _sp := "birch"
var _br: Node3D
var _cam: Camera3D
var _n := 0
var _st := 0
var _xf: Transform3D
var _H := 10.0


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		_out = a[0]
	if a.size() > 1:
		_sp = a[1]
	var root3 := Node3D.new()
	get_root().add_child(root3)
	var we := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.55, 0.68, 0.85)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.5, 0.55, 0.6)
	e.tonemap_mode = Environment.TONE_MAPPER_AGX
	we.environment = e
	root3.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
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
	_xf = Transform3D(Basis(Vector3.UP, 0.4), Vector3.ZERO)
	var mi := MeshInstance3D.new()
	mi.mesh = m
	_br.add_child(mi)
	mi.global_transform = _xf
	var rec := {"xf": _xf, "surfs": preload("res://addons/terra/core/terra_plant_break.gd").surfaces_of(m), "mi": mi,
		"tm": m.generate_triangle_mesh(), "e": {"trunk_r": float(st.get("trunk_radius", 0.2)), "H": _H}, "body": null}
	_br._broken.append(rec)
	var d := maxf(_H * 1.1, 6.0)
	_cam.look_at_from_position(Vector3(d * 0.9, _H * 0.45, d), Vector3(0, _H * 0.45, 0))
	print("break_shot: %s H=%.1f м, ствол %.2f м, вершин %d" % [_sp, _H, float(st.get("trunk_radius", 0)), preload("res://addons/terra/core/terra_plant_break.gd").vertex_count(rec["surfs"])])


func _process(_d: float) -> bool:
	_n += 1
	if _st == 0 and _n == 10:
		_shot("0_before")
		# ветвь: луч сбоку в крону на 0.75 H — первое попадание
		var t0 := Time.get_ticks_msec()
		var from := Vector3(-12, _H * 0.72, 3.0)
		print("break_shot: ветвь — ", _br.click(from, (Vector3(0, _H * 0.7, 0.0) - from).normalized()), " (%d мс)" % (Time.get_ticks_msec() - t0))
		_st = 1
		_n = 0
	elif _st == 1 and _n == 90:
		_shot("1_limb")
		var t0 := Time.get_ticks_msec()
		var from := Vector3(-6, 1.2, 0.0)
		print("break_shot: ствол — ", _br.click(from, Vector3(1, 0, 0)), " (%d мс)" % (Time.get_ticks_msec() - t0))
		_st = 2
		_n = 0
	elif _st == 2 and _n == 20:
		_shot("2_trunk_0.3s")
	elif _st == 2 and _n == 75:
		_shot("2b_trunk_1.2s")
	elif _st == 2 and _n == 110:
		_shot("2c_trunk_1.8s")
	elif _st == 2 and _n == 200:
		_shot("3_trunk_3s")
		return true
	return false


func _shot(nm: String) -> void:
	var p := "%s_%s.png" % [_out, nm]
	get_root().get_texture().get_image().save_png(p)
	print("break_shot: ", p)

