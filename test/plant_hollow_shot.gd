extends SceneTree
## Крупно дупло: godot --path . -s test/plant_hollow_shot.gd -- <вид> <жизненность> → /tmp/claude-0/shots/hollow_close.png
var _f := 0
func _init():
	var sp := TerraPlantLab.spec(OS.get_cmdline_user_args()[0])
	sp["aging"]["hollow"] = 1.0
	var vit := float(OS.get_cmdline_user_args()[1])
	var raw := TerraPlantLab.generate_raw(sp, 1.0, vit, 3, 0, {"death": 0})
	var pos: PackedFloat32Array = raw["bark"]["pos"]
	var col: PackedFloat32Array = raw["bark"]["col"]
	var nrm: PackedFloat32Array = raw["bark"]["nrm"]
	var c := Vector3.ZERO
	var n := Vector3.ZERO
	var k := 0
	for i in pos.size() / 3:
		if col[i * 4 + 3] < 0.2 and col[i * 4] < 0.01 and col[i * 4 + 2] < 1.5:
			c += Vector3(pos[i*3], pos[i*3+1], pos[i*3+2])
			n += Vector3(nrm[i*3], nrm[i*3+1], nrm[i*3+2])
			k += 1
	c /= maxf(1, k)
	n = Vector3(n.x, 0, n.z).normalized()
	print("hollow at ", c, " dir ", n, " verts ", k)
	var mats := TerraPlantLab.materials(sp, float(raw["stats"]["height"]), 1.0, {"death": 2, "vitality": vit})
	var mi := MeshInstance3D.new()
	mi.mesh = TerraPlantLab.build_mesh(raw, mats)
	var root := Node3D.new()
	get_root().add_child(root)
	root.add_child(mi)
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
	sun.rotation_degrees = Vector3(-40, -30, 0)
	sun.shadow_enabled = true
	root.add_child(sun)
	var g := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(80, 80)
	g.mesh = pm
	root.add_child(g)
	var cam := Camera3D.new()
	cam.fov = 45.0
	root.add_child(cam)
	cam.look_at_from_position(c + n * 4.0 + Vector3(0, 0.5, 0), c)
	sun.look_at_from_position(c + n * 5.0 + Vector3(0, 4, 0), c)
	cam.make_current()
func _process(_d):
	_f += 1
	if _f == 8:
		get_root().get_texture().get_image().save_png("/tmp/claude-0/shots/hollow_close.png")
		return true
	return false
