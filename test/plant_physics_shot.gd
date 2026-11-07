extends SceneTree
## Снимок сцены scenes/plant_physics.tscn: шар на качелях в кроне яблони (контакт), мячи на ветвях.
## godot --path . -s test/plant_physics_shot.gd -- <out.png> [кадров]
var _f := 0
var _out := ""
var _n := 120
var _scene: Node3D
func _init():
	var a := OS.get_cmdline_user_args()
	_out = a[0] if a.size() > 0 else "/tmp/claude-0/shots/physics.png"
	_n = int(a[1]) if a.size() > 1 else 120
	_scene = load("res://scenes/plant_physics.tscn").instantiate()
	get_root().add_child(_scene)
func _process(_d):
	_f += 1
	if _f == 5:
		for i in 3:
			_scene.throw_ball()
	if _f % 10 == 0:
		print("кадр ", _f, " ", Time.get_ticks_msec())
	if _f == _n:
		var ap: TerraPlant = _scene.get_node("Apple")
		print("контакты яблони: ", ap.contacts, " капсул: ", ap.collision_capsules().size())
		var cam: Camera3D = _scene.get_node("Camera")
		_scene.set_physics_process(false)
		cam.look_at_from_position(Vector3(2.5, 3.0, 6.5), Vector3(0.0, 2.6, 0.0))
	if _f == _n + 3:
		var img := get_root().get_texture().get_image()
		if img != null:
			img.save_png(_out)
		print("shot ", _out)
		return true
	return false
