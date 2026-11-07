extends SceneTree
## Ствол вблизи (кора на дереве): godot --path . -s test/plant_trunk_shot.gd -- <вид> <out.png> [расстояние, м]
## BARK2D=1 — кора из лаборатории материалов (без объёмного пресета вида), для сравнения.
var _f := 0
var _out := ""
func _init():
	var a := OS.get_cmdline_user_args()
	var id := a[0] if a.size() > 0 else "oak"
	_out = a[1] if a.size() > 1 else "/tmp/claude-0/shots/trunk.png"
	var dist := float(a[2]) if a.size() > 2 else 2.2
	var sp := TerraPlantLab.spec(id)
	if OS.get_environment("BARK2D") != "":
		sp["bark"].erase("volume")
	sp["foliage"]["type"] = "none"
	sp.erase("flowers")
	sp.erase("fruits")
	var r := TerraPlantLab.make(sp, 0.9, 1.0, 5, 0)
	var st: Dictionary = r["stats"]
	var root := Node3D.new()
	get_root().add_child(root)
	var mi := MeshInstance3D.new()
	mi.mesh = r["mesh"]
	root.add_child(mi)
	TerraPlant.set_instance_state(mi, {"wind": 0.0})
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	e.sky = Sky.new()
	e.sky.sky_material = ProceduralSkyMaterial.new()
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-25, -75, 0)
	sun.shadow_enabled = true
	root.add_child(sun)
	var cam := Camera3D.new()
	cam.fov = 50.0
	root.add_child(cam)
	cam.look_at_from_position(Vector3(dist * 0.35, 1.6, dist), Vector3(0, 1.4, 0))
	# JUNC=k — стык k-й толстой ветви со стволом (снизу вверх), ROOTS=1 — комель и корни
	if OS.get_environment("JUNC") != "":
		var ls: Array = r.get("limb_lines", [])
		var cands := []
		for i in range(1, ls.size()):
			var l: PackedFloat32Array = ls[i]
			if l.size() >= 8 and l[3] > 0.05:
				cands.append(l)
		cands.sort_custom(func(x, y): return x[1] < y[1])
		var l: PackedFloat32Array = cands[mini(int(OS.get_environment("JUNC")), cands.size() - 1)]
		var j := Vector3(l[0], l[1], l[2])
		var d := (Vector3(l[4], l[5], l[6]) - j).normalized()
		var side := d.cross(Vector3.UP).normalized()
		var hz := Vector3(j.x, 0, j.z).normalized()
		cam.look_at_from_position(j + (hz * 0.6 + side * 0.8 + Vector3(0, -0.25, 0)).normalized() * dist, j + d * 0.2)
		print("junction at ", j, " r ", l[3])
	elif OS.get_environment("ROOTS") != "":
		cam.look_at_from_position(Vector3(dist * 0.6, 0.9, dist * 0.8), Vector3(0, 0.25, 0))
	cam.make_current()
	print("%s h %.1f" % [id, st["height"]])
func _process(_d):
	_f += 1
	if _f == 8:
		get_root().get_texture().get_image().save_png(_out)
		print("shot ", _out)
		return true
	return false
