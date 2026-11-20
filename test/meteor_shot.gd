extends SceneTree
## 13.11: снимок метеоров (контейнер, xvfb): ночь 12 авг. 2026, 2:30, Фудзи; вид на северо-восток к радианту Персеид;
## несколько метеоров потока и спорадический, «застывшие» в середине пролёта (и один — след после пролёта).
## xvfb-run -a -s "-screen 0 1280x720x24" godot --resolution 1280x720 --path . --rendering-driver vulkan -s test/meteor_shot.gd -- [out.png]

var _sky: TerraSky
var _cam: Camera3D
var _n := 0
var _out := "/tmp/meteors.png"
var _ms: Array = []


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		_out = a[0]
	var root3 := Node3D.new()
	get_root().add_child(root3)
	var we := WorldEnvironment.new()
	var e := Environment.new()
	e.tonemap_mode = Environment.TONE_MAPPER_AGX
	we.environment = e
	var comp := Compositor.new()
	var ex := ExposureEffect.new()
	ex.auto = true
	comp.compositor_effects = [ex] as Array[CompositorEffect]
	we.compositor = comp
	root3.add_child(we)
	_cam = Camera3D.new()
	_cam.fov = 75.0
	_cam.far = 60000.0
	_cam.position = Vector3(0, 2.0, 0)
	root3.add_child(_cam)
	_cam.make_current()
	_sky = TerraSky.new()
	_sky.paused = true
	_sky.meteors = false
	_sky.year = 2026
	_sky.day_of_year = 224
	_sky.time_of_day = 2.5
	root3.add_child(_sky)
	_sky.world_environment = _sky.get_path_to(we)
	_sky.apply_preset("clear")
	_sky.update_now()
	var r := _sky.radiant_direction("perseids")
	var look := Vector3(r.x, 0, r.z).normalized() * cos(deg_to_rad(35.0)) + Vector3.UP * sin(deg_to_rad(35.0))
	_cam.look_at_from_position(Vector3(0, 2, 0), Vector3(0, 2, 0) + look, Vector3.UP)
	print("meteor_shot: радиант Персеид — высота %.1f°, азимут %.1f°" % [rad_to_deg(asin(r.y)), fposmod(rad_to_deg(atan2(r.x, -r.z)), 360.0)])
	_sky._met_rng.seed = 3
	var tries := 0
	while _ms.size() < 4 and tries < 200:
		tries += 1
		var m := _sky.spawn_meteor("perseids" if _ms.size() < 3 else "")
		if m.is_empty():
			continue
		var c: Vector3 = (m["a"] as Vector3).lerp(m["b"], 0.5).normalized()
		if c.angle_to(look) > deg_to_rad(32.0):       # в кадре
			_sky._meteors.erase(m)
			continue
		if _ms.is_empty():
			m["flux"] = 2.5          # один яркий — со следом
			m["train"] = 2.0
		_ms.append(m)
	print("meteor_shot: метеоров в кадре ", _ms.size())


func _process(_d: float) -> bool:
	_n += 1
	var fr := [1.6, 0.5, 0.6, 0.45]     # первый — уже пролетел: только след
	for i in _ms.size():
		var m: Dictionary = _ms[i]
		m["t"] = float(m["dur"]) * float(fr[i % fr.size()])
	_sky.update_now()
	if _n < 40:
		return false
	get_root().get_texture().get_image().save_png(_out)
	print("meteor_shot: ", _out)
	return true
