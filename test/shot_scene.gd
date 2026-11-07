extends SceneTree
## Кадр сцены с рельефом: godot --path . -s test/shot_scene.gd -- <сцена.tscn> <out.png> x,y,z pitch,yaw [кадров]
var _root: Node
var _t: TerraTerrain
var _out := ""
var _frames := 0
var _min := 60
func _init() -> void:
	var a := OS.get_cmdline_user_args()
	TerraSurfaceLibrary.background_bake = false
	_root = (load(a[0]) as PackedScene).instantiate()
	_out = a[1]
	var p := a[2].split(",")
	var l := a[3].split(",")
	if a.size() > 4:
		_min = int(a[4])
	get_root().add_child(_root)
	var cam := _root.get_node("Camera") as Camera3D
	cam.position = Vector3(float(p[0]), float(p[1]), float(p[2]))
	cam.rotation_degrees = Vector3(float(l[0]), float(l[1]), 0)
	cam.make_current()
	_t = _root.get_node("TerraTerrain")
func _process(_d: float) -> bool:
	_frames += 1
	var cov := _t.streamer.coverage() if _t.streamer else 0.0
	if _frames % 50 == 0:
		print("frame %d coverage %.2f" % [_frames, cov])
	if (_frames > _min and cov >= 0.999) or _frames > 3000:
		var img := get_root().get_texture().get_image()
		img.save_png(_out)
		print("shot ", _out)
		return true
	return false
