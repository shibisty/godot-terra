extends SceneTree
## Курсор кисти (два кольца + свечение): godot --path . -s test/cursor_shot.gd -- <out.png>
var _t: TerraTerrain
var _n := 0
var _cam: Camera3D
var _out := ""
func _init() -> void:
	_out = OS.get_cmdline_user_args()[0] if OS.get_cmdline_user_args().size() > 0 else "/tmp/claude-0/shots/cursor.png"
	var root := Node3D.new()
	get_root().add_child(root)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-45, -30, 0)
	root.add_child(sun)
	_t = TerraTerrain.new()
	_t.world_path = "res://worlds/synthetic"
	root.add_child(_t)
	_cam = Camera3D.new()
	_cam.far = 20000
	root.add_child(_cam)
	_cam.make_current()
func _process(_d: float) -> bool:
	_n += 1
	var g = _t.raycast_local(Vector3(0, 9000, 0), Vector3.DOWN, 30000.0)
	if g == null:
		return _n > 3000
	if _n < 100000:
		_cam.global_position = _t.to_global(g + Vector3(0, 45, 70))
		_cam.look_at(_t.to_global(g))
		_t.renderer.set_brush_cursor(Vector2(g.x, g.z), 22.0, Color(1.0, 0.85, 0.2), 0.5)
		_n = 100000
	if _n == 100200:
		get_root().get_texture().get_image().save_png(_out)
		print("shot")
		return true
	return false
