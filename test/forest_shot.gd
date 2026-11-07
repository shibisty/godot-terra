extends SceneTree
## Лес по зонам на Затоне у дорог: godot --path . -s test/forest_shot.gd -- <out.png> [x,y,z pitch,yaw] [zones]
var _root: Node
var _t: TerraTerrain
var _f: TerraForest
var _out := ""
var _frames := 0
func _init() -> void:
	var a := OS.get_cmdline_user_args()
	TerraSurfaceLibrary.background_bake = false
	_root = (load("res://scenes/zaton_roads.tscn") as PackedScene).instantiate()
	_out = a[0] if a.size() > 0 else "/tmp/claude-0/shots/forest.png"
	get_root().add_child(_root)
	var cam := _root.get_node("Camera") as Camera3D
	if a.size() > 2:
		var p := a[1].split(",")
		var l := a[2].split(",")
		cam.position = Vector3(float(p[0]), float(p[1]), float(p[2]))
		cam.rotation_degrees = Vector3(float(l[0]), float(l[1]), 0)
	else:
		cam.position = Vector3(720, 28, 590)
		cam.rotation_degrees = Vector3(-14, 30, 0)
	cam.make_current()
	_t = _root.get_node("TerraTerrain")
	_f = TerraForest.new()
	var z0 := TerraForest.default_zone(0)
	z0["name"] = "Сосняк"
	z0["species"] = [{"id": "pine", "p": 0.7}, {"id": "birch", "p": 0.2}]
	z0["min_dist"] = 5.0
	z0["max_dist"] = 9.0
	z0["variants"] = 3
	var z1 := TerraForest.default_zone(1)
	z1["name"] = "Березняк у воды"
	z1["species"] = [{"id": "birch", "p": 0.5}, {"id": "willow", "p": 0.3}]
	z1["min_dist"] = 4.0
	z1["max_dist"] = 12.0
	z1["dead"] = 0.15
	z1["variants"] = 3
	_f.zones = [z0, z1]
	_f.show_zones = a.has("zones")
	_t.add_child(_f)
	_f.paint_circle(650.0, 500.0, 30.0, 0)
	_f.paint_circle(700.0, 520.0, 28.0, 1)
	_f.paint_circle(676.0, 470.0, 18.0, 1)
func _process(_d: float) -> bool:
	_frames += 1
	var cov := _t.streamer.coverage() if _t.streamer else 1.0
	if _frames % 50 == 0:
		print("кадр %d покрытие %.2f лес %s" % [_frames, cov, str(_f.stats)])
	if (_frames > 80 and cov >= 0.999 and _f.is_idle()) or _frames > 6000:
		get_root().get_texture().get_image().save_png(_out)
		print("shot ", _out, " ", _f.stats)
		return true
	return false
