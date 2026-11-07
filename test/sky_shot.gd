extends SceneTree
## WS0-WS1: снимки неба TerraSky - пресеты облаков днём, плюс закат и ночь; лист всех снимков. Земля - плоскость
## (рельеф Terra с llvmpipe не нужен - смотрим небо), камера у земли.
## xvfb-run -a -s "-screen 0 1280x720x24" godot --resolution 1280x720 --path . -s test/sky_shot.gd --
##   [/tmp/sky_<preset>.png] [пресеты через запятую | all] [кадров] [лист /tmp/sky_presets.png] [качество]
## Имя снимка - по шаблону (<preset> или %s - id пресета; варианты - «fair_sunset», «fair_night», «thunderstorm_only0»;
## пресет@only0 - только первый слой). Камера по пресету: на солнце (гало, матовое солнце), на ближайшую ячейку
## (Cb, лентикулярные), вверх (перистые). Автоэкспозиция - ExposureEffect стенда.

var _out := "/tmp/sky_%s.png"
var _sheet := "/tmp/sky_presets.png"
var _frames := 24
var _quality := 2
var _sky: TerraSky
var _cam: Camera3D
var _label: Label
var _shots: Array = []          ## [id, пресет, время, азимут взгляда (° от севера, по часовой; "sun" - на солнце), наклон °]
var _i := -1
var _n := 0
var _files: Array = []

## вид по пресету: [азимут взгляда (°) или "sun", наклон (°), время (ч)]
const VIEW := {
	"clear": ["sun_side", 12.0, 13.0], "fair": [20.0, 14.0, 13.0], "cu_mediocris": [20.0, 12.0, 13.0],
	"cu_congestus": [30.0, 8.0, 14.5], "thunderstorm": ["cell", -1.0, 15.0, 25000.0, 0.4], "rain_ns": [20.0, 12.0, 12.0],
	"overcast_st": [20.0, 14.0, 12.0], "sc": [20.0, 25.0, 12.0], "sc_undulatus": [20.0, 18.0, 12.0],
	"ac": [20.0, 40.0, 12.0], "ac_castellanus": [60.0, 9.0, 15.0], "as": ["sun", 22.0, 11.0],
	"ci": [330.0, 35.0, 13.0], "cc": [20.0, 45.0, 12.0], "cs_halo": ["sun", 0.0, 12.0], "lenticular": ["cell", -1.0, 13.0, 9000.0, 0.5],
}


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		_out = a[0].replace("<preset>", "%s")
	var ids: Array = []
	if a.size() > 1 and a[1] != "all":
		ids = Array(a[1].split(","))
	if a.size() > 2:
		_frames = int(a[2])
	if a.size() > 3:
		_sheet = a[3]
	if a.size() > 4:
		_quality = int(a[4])
	var all_ids := CloudLayers.preset_ids()
	if ids.is_empty():
		ids = all_ids.duplicate()
		ids.insert(ids.find("thunderstorm") + 1, "thunderstorm@only0")
		ids.append("fair@sunset")
		ids.append("fair@night")
	for id in ids:
		var pid := str(id).get_slice("@", 0)
		var variant := str(id).get_slice("@", 1) if "@" in str(id) else ""
		var v: Array = VIEW.get(pid, [20.0, 14.0, 13.0])
		var t: float = v[2]
		var az = v[0]
		var pitch: float = v[1]
		if variant == "sunset":
			t = -1.0                   # по высоте солнца 3°
			az = "sun"
			pitch = 6.0
		elif variant == "only0":
			pass                       # только первый слой (Cb отдельно - башня и наковальня)
		elif variant == "night":
			t = 22.5
			az = 150.0
			pitch = 35.0
		_shots.append([pid + ("_" + variant if variant != "" else ""), pid, t, az, pitch,
			v[3] if v.size() > 3 else 0.0, v[4] if v.size() > 4 else 0.5])
	var root3 := Node3D.new()
	root3.name = "Scene"
	get_root().add_child(root3)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(60000, 60000)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.16, 0.22, 0.12)
	gm.roughness = 1.0
	ground.material_override = gm
	root3.add_child(ground)
	var we := WorldEnvironment.new()
	we.name = "Env"
	var e := Environment.new()
	e.tonemap_mode = Environment.TONE_MAPPER_AGX
	e.glow_enabled = true
	e.glow_intensity = 0.3
	we.environment = e
	# автоэкспозиция стенда (перенос из Mariner): облака и небо - как в игре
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
	_sky.name = "Sky"
	_sky.paused = true
	_sky.drive_exposure = false
	root3.add_child(_sky)
	_sky.world_environment = _sky.get_path_to(we)
	_sky.apply_quality(_quality)
	if OS.get_environment("SKY_NO_HIZ") != "" and _sky.clouds:
		_sky.clouds.use_hiz = false
	var cl := CanvasLayer.new()
	get_root().add_child(cl)
	_label = Label.new()
	_label.position = Vector2(10, 6)
	_label.add_theme_font_size_override("font_size", 18)
	_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	_label.add_theme_constant_override("outline_size", 5)
	cl.add_child(_label)


func _next() -> void:
	_i += 1
	_n = 0
	if _i >= _shots.size():
		return
	var s: Array = _shots[_i]
	_sky.apply_preset(str(s[1]))
	if str(s[0]).ends_with("_only0"):
		_sky.set_cloud_layers([_sky.cloud_layers[0]])      # отладка: только первый слой
	var t: float = s[2]
	if t < 0.0:
		t = _sky.time_for_elevation(3.0, true)
	_sky.time_of_day = t
	_sky.update_now()
	var sd := _sky.sun_direction()
	var az = s[3]
	var pitch := deg_to_rad(float(s[4]))
	var dir: Vector3
	if str(az) == "sun":
		dir = sd
		if float(s[4]) != 0.0:
			dir = Vector3(sd.x, 0.0, sd.z).normalized() * cos(pitch) + Vector3.UP * sin(pitch)
	elif str(az) == "cell":
		# на ближайшую ячейку первого слоя дальше 12 км (Cb, линза): по горизонту, наклон - на её середину
		var l: Dictionary = _sky.cloud_layers[0]
		var best := Vector2(0, -30000)
		var bd := INF
		var sh := Vector2(sd.x, sd.z).normalized()
		for c in CloudLayers.cell_centers(l, _sky.layer_drift(0), Vector2.ZERO, 60000.0):
			var dd: float = (c as Vector2).length()
			if dd > float(s[5]) and dd < bd and (c as Vector2).normalized().dot(sh) < 0.2:   # солнце - сбоку или сзади
				bd = dd
				best = c
		var hmid := float(l["base"]) + float(l["thickness"]) * float(s[6])
		dir = Vector3(best.x, 0.0, best.y).normalized() * cos(pitch) + Vector3.UP * sin(pitch)
		if float(s[4]) < 0.0:
			var el := atan2(hmid, best.length())
			dir = Vector3(best.x, 0.0, best.y).normalized() * cos(el) + Vector3.UP * sin(el)
	elif str(az) == "sun_side":
		var h := Vector3(sd.x, 0.0, sd.z).normalized().rotated(Vector3.UP, deg_to_rad(70.0))
		dir = h * cos(pitch) + Vector3.UP * sin(pitch)
	else:
		var a := deg_to_rad(float(az))
		dir = Vector3(sin(a), 0.0, -cos(a)) * cos(pitch) + Vector3.UP * sin(pitch)
	_cam.look_at(_cam.global_position + dir, Vector3.UP if absf(dir.y) < 0.99 else Vector3.FORWARD)
	var p := CloudLayers.preset(str(s[1]))
	var nm := str(p.get("ru", s[1]))
	if str(s[0]).ends_with("_only0"):
		nm += ": только " + CloudLayers.title(_sky.cloud_layers[0])
	_label.text = "%s  ·  %s  ·  солнце %.0f°" % [nm, _hhmm(t), _sky.sun_elevation()]


static func _hhmm(t: float) -> String:
	var m := roundi(t * 60.0)
	return "%02d:%02d" % [m / 60, m % 60]


func _process(_d: float) -> bool:
	if _i < 0:
		_next()
		return false
	if _i >= _shots.size():
		_make_sheet()
		return true
	_n += 1
	if _n < _frames:
		return false
	var s: Array = _shots[_i]
	var img := get_root().get_texture().get_image()
	var path := _out % str(s[0]) if "%s" in _out else _out
	img.save_png(path)
	_files.append(path)
	print("sky_shot: ", path, " gpu=", _sky.gpu_clouds(), " cover=", snappedf(float(_sky.sky_summary["cover"]), 0.01))
	_next()
	return false


## Лист снимков: по 4 в ряд, уменьшенные вдвое.
func _make_sheet() -> void:
	if _files.size() < 2 or _sheet == "":
		return
	var imgs: Array = []
	for f in _files:
		var im := Image.load_from_file(f)
		if im:
			im.resize(im.get_width() / 2, im.get_height() / 2, Image.INTERPOLATE_BILINEAR)
			imgs.append(im)
	if imgs.is_empty():
		return
	var w: int = imgs[0].get_width()
	var h: int = imgs[0].get_height()
	var cols := 4
	var rows := int(ceil(imgs.size() / float(cols)))
	var sheet := Image.create(w * cols, h * rows, false, Image.FORMAT_RGB8)
	for i in imgs.size():
		var im: Image = imgs[i]
		im.convert(Image.FORMAT_RGB8)
		sheet.blit_rect(im, Rect2i(0, 0, w, h), Vector2i((i % cols) * w, (i / cols) * h))
	sheet.save_png(_sheet)
	print("sky_shot: sheet ", _sheet)
