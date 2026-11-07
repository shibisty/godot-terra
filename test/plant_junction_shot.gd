extends SceneTree
## Крупно развилка ствол — ветка (кора, стык, молодые побеги): godot --path . -s test/plant_junction_shot.gd -- <вид> <out.png> [ветер]
var _f := 0
var _out := ""
func _init():
	var a := OS.get_cmdline_user_args()
	var id := a[0] if a.size() > 0 else "birch"
	_out = a[1] if a.size() > 1 else "/tmp/claude-0/shots/junction.png"
	var sp := TerraPlantLab.spec(id)
	if a.has("bare"):
		sp["foliage"]["type"] = "none"
		sp.erase("flowers")
		sp.erase("fruits")
	var raw := TerraPlantLab.generate_raw(sp, 0.8, 1.0, 2, 0)
	var ll: Array = raw["limb_lines"]
	# первая главная ветвь: начало второй оси (после ствола)
	var j := Vector3(0, 3, 0)
	var dir := Vector3(1, 0, 0)
	# самая толстая ветвь (не ствол)
	var best := -1.0
	for li in range(1, ll.size()):
		var b: PackedFloat32Array = ll[li]
		if b.size() >= 8 and b[3] > best and b[1] > 1.0:
			best = b[3]
			j = Vector3(b[0], b[1], b[2])
			dir = Vector3(b[4] - b[0], 0, b[6] - b[2]).normalized()
	var st: Dictionary = raw["stats"]
	var mats := TerraPlantLab.materials(sp, float(st["height"]), 1.0, {"age": 0.8, "trunk_r": float(st["trunk_radius"])})
	var mi := MeshInstance3D.new()
	mi.mesh = TerraPlantLab.build_mesh(raw, mats)
	var root := Node3D.new()
	get_root().add_child(root)
	root.add_child(mi)
	TerraPlant.set_instance_state(mi, {"wind": float(a[2]) if a.size() > 2 else 0.0})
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
	sun.shadow_enabled = true
	root.add_child(sun)
	var side := dir.cross(Vector3.UP).normalized()
	var cam_pos := j + (side * 0.8 + dir * 0.9).normalized() * maxf(0.9, best * 12.0) + Vector3(0, 0.15, 0)
	sun.look_at_from_position(cam_pos + Vector3(0, 3, 0), j)
	var cam := Camera3D.new()
	cam.fov = 50.0
	root.add_child(cam)
	cam.look_at_from_position(cam_pos, j + dir * best * 2.0)
	cam.make_current()
	print("развилка ", j, " ветвь → ", dir)
func _process(_d):
	_f += 1
	if _f == 8:
		get_root().get_texture().get_image().save_png(_out)
		print("shot ", _out)
		return true
	return false
