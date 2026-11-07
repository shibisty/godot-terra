extends SceneTree
## Снег слоем поверх материалов: одна точка рельефа при количестве снега 0 / 0.25 / 0.5 / 0.8 / 1 — вблизи и сверху.
## xvfb-run … -s test/snow_shot.gd -- out_prefix [world]
var _t: TerraTerrain
var _cam: Camera3D
var _n := 0
var _st := 0
var _g: Vector3
var _out := ""
var _t0 := 0
var _k := 0
const LEVELS := [0.0, 0.25, 0.5, 0.8, 1.0]


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0]
	var root := Node3D.new()
	get_root().add_child(root)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-28, -50, 0)
	sun.light_energy = 1.4
	sun.shadow_enabled = true
	root.add_child(sun)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.55, 0.68, 0.86)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.55, 0.65, 0.85)
	e.ambient_light_energy = 0.6
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	root.add_child(env)
	_t = TerraTerrain.new()
	_t.world_path = a[1] if a.size() > 1 else "res://worlds/synthetic"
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
		print("ground ", g, " at frame ", _n)
		_st = 1
		_t0 = Time.get_ticks_msec()
		return false
	if _st == 1:
		var lib: TerraSurfaceLibrary = _t.renderer.surfaces
		if lib != null and not lib.baking and Time.get_ticks_msec() - _t0 > 6000:
			_st = 2
			_n = 0
			print("baked")
		return false
	if _st == 2:
		if _n == 1:
			_t.renderer.material.set_shader_parameter("snow_amount", LEVELS[_k])
			_cam.global_position = _t.to_global(_g + Vector3(0, 4, 14))
			_cam.look_at(_t.to_global(_g + Vector3(0, 0, -8)))
		if _n == 5:
			get_root().get_texture().get_image().save_png("%s_near_%d.png" % [_out, _k])
			_cam.global_position = _t.to_global(_g + Vector3(0, 90, 120))
			_cam.look_at(_t.to_global(_g + Vector3(0, 0, -60)))
		if _n == 9:
			get_root().get_texture().get_image().save_png("%s_far_%d.png" % [_out, _k])
			print("level ", _k)
			_k += 1
			_n = 0
			if _k >= LEVELS.size():
				print("shots done")
				return true
	return false
