extends SceneTree
## Сцена-образец дорог на копии Затона: асфальт и проселок, старение 0 / 0.5 / 1 рядом, рельеф подогнан.
## godot --headless --path . -s test/make_roads_demo.gd -- [сцена-основа] [мир-копия] [выход.tscn]
var _root: Node3D
var _t: TerraTerrain
var _f := 0
var _out := ""

func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var base := a[0] if a.size() > 0 else "res://scenes/zaton.tscn"
	var wdir := a[1] if a.size() > 1 else "res://worlds/zaton_roads"
	_out = a[2] if a.size() > 2 else "res://scenes/zaton_roads.tscn"
	TerraSurfaceLibrary.background_bake = false
	_root = (load(base) as PackedScene).instantiate()
	_root.name = "ZatonRoads"
	_t = _root.get_node("TerraTerrain")
	_t.world_path = wdir
	get_root().add_child(_root)

func _process(_d: float) -> bool:
	_f += 1
	if _f < 3:
		return false
	var specs := [["Асфальт новый", "asphalt", 0.0, 660.0], ["Асфальт старый", "asphalt", 0.5, 674.0],
		["Асфальт разрушенный", "asphalt", 1.0, 688.0], ["Проселок новый", "dirt", 0.0, 702.0],
		["Проселок старый", "dirt", 0.5, 713.0], ["Проселок заросший", "dirt", 1.0, 724.0]]
	for sp in specs:
		var r := TerraRoad.new()
		r.name = sp[0]
		r.preset = sp[1]
		r.aging = sp[2]
		r.seed = int(sp[3])
		var c := Curve3D.new()
		var x: float = sp[3]
		c.add_point(Vector3(x, 0, 545))
		c.add_point(Vector3(x + 3.0, 0, 505), Vector3(0, 0, 12), Vector3(0, 0, -12))
		c.add_point(Vector3(x - 2.0, 0, 462))
		r.curve = c
		_t.add_child(r)
		r.owner = _root
		r.rebuild()
		var s := r.conform_terrain()
		print("%s: %s, %d отсчётов, %s" % [sp[0], "ok" if not s.has("error") else s["error"], int(s.get("samples", 0)), r.last_stats])
	_t.world.save()
	var cam := _root.get_node("Camera") as Camera3D
	cam.position = Vector3(693, 36.5, 556)
	cam.rotation_degrees = Vector3(-13, 0, 0)
	var ps := PackedScene.new()
	ps.pack(_root)
	print("сцена ", _out, ": ", error_string(ResourceSaver.save(ps, _out)))
	return true
