extends SceneTree
## Снимки рельефа (без теней и леса) у земли и сверху — для сравнения до / после правок шейдера.
## xvfb-run … -s test/terrain_views_shot.gd -- out_prefix
var _t: TerraTerrain
var _cam: Camera3D
var _n := 0
var _st := 0
var _g: Vector3
var _out := ""
var _t0 := 0
func _init() -> void:
	_out = OS.get_cmdline_user_args()[0]
	var root := Node3D.new()
	get_root().add_child(root)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, -50, 0)
	root.add_child(sun)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.55, 0.65, 0.8)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.6, 0.65, 0.75)
	env.environment = e
	root.add_child(env)
	_t = TerraTerrain.new()
	_t.world_path = "res://worlds/synthetic"
	root.add_child(_t)
	_cam = Camera3D.new()
	_cam.far = 20000
	root.add_child(_cam)
	_cam.make_current()
func _process(_d: float) -> bool:
	_n += 1
	if _st == 0:
		var g = _t.raycast_local(Vector3(0, 9000, 0), Vector3.DOWN, 30000.0)
		if g == null:
			return _n > 5000
		_g = g
		_cam.global_position = _t.to_global(g + Vector3(0, 6, 25))
		_cam.look_at(_t.to_global(g + Vector3(0, 0, -30)))
		_st = 1
		_t0 = Time.get_ticks_msec()
		return false
	if _st == 1:
		var lib: TerraSurfaceLibrary = _t.renderer.surfaces
		if lib != null and not lib.baking and Time.get_ticks_msec() - _t0 > 5000:
			_st = 2
			_n = 0
		return false
	if _st == 2 and _n == 4:
		get_root().get_texture().get_image().save_png(_out + "_near.png")
		_cam.global_position = _t.to_global(_g + Vector3(0, 120, 60))
		_cam.look_at(_t.to_global(_g + Vector3(0, 0, -20)))
		_st = 3
		_n = 0
	if _st == 3 and _n == 4:
		get_root().get_texture().get_image().save_png(_out + "_far.png")
		print("shots done")
		return true
	return false
