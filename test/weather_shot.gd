extends SceneTree
## WS4: лента прогноза - небо TerraSky под погодой TerraWeather в моменты до и после прихода события (земля -
## плоскость, камера у земли, автоэкспозиция - как test/sky_shot.gd). Каждый кадр подписан: сколько до прихода,
## время суток, главные роды облаков, давление, ветер, осадки. Ночью (солнце ниже 12°) небо показано при свете дня
## (то же облако, солнце - как в подписи «свет как в ...»). Лист - /tmp/wx_<лента>.png.
## xvfb-run -a -s "-screen 0 1280x720x24" godot --resolution 1280x720 --path . -s test/weather_shot.gd --
##   [warm,cold,storm | all] [кадров на снимок] [качество]
## Ленты: warm - тёплый фронт (−36 … +3 ч, на солнце: когти, гало, матовое солнце, Ns); cold - холодный фронт
## (−12 … +4 ч, на запад-северо-запад, на ближнюю башню Cb); storm - гроза к вечеру (08:00 … 18:00, на башню Cb).

const LAT := 35.36
const LON := 138.73
const DOY := 95
const STRIPS := {
	"warm": {"scenario": "warm_front_24h", "t0": 11.0, "offsets": [-36.0, -24.0, -12.0, -6.0, -2.0, 0.0, 3.0], "view": "sun"},
	"cold": {"scenario": "cold_front_6h", "t0": 9.0, "offsets": [-12.0, -9.0, -6.0, -3.0, -1.5, -0.4, 0.0, 0.5, 2.0, 4.0], "view": "cb"},
	"storm": {"scenario": "storm_evening", "t0": 6.0, "hours": [8.0, 10.0, 12.0, 13.5, 15.0, 16.0, 16.5, 17.0, 18.0], "view": "cb"},
}

var _frames := 24
var _quality := 2
var _sky: TerraSky
var _w: TerraWeather
var _cam: Camera3D
var _label: Label
var _shots: Array = []          ## [лента, имя файла, t, сдвиг от прихода]
var _i := -1
var _n := 0
var _files := {}                ## лента -> [файлы]
var _arrival := {}              ## лента -> часы прихода
var _target := {}               ## лента -> азимут и наклон камеры (для «cb»)
var _cur := ""


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var which: Array = ["warm", "cold", "storm"]
	if a.size() > 0 and a[0] != "all":
		which = Array(a[0].split(","))
	if a.size() > 1:
		_frames = int(a[1])
	if a.size() > 2:
		_quality = int(a[2])
	_build_scene()
	for id in which:
		var st: Dictionary = STRIPS[id]
		var t0 := WeatherClock.hours_from_date(2026, DOY, float(st["t0"]))
		_w.apply_scenario(str(st["scenario"]), t0)
		var ta := t0
		for ev in _w.events:
			if str(ev["type"]) != "fair":
				ta = float(ev["t"])
		_arrival[id] = ta
		_files[id] = []
		if st.has("hours"):
			for h in st["hours"]:
				var t := floorf(t0 / 24.0) * 24.0 + float(h)
				_shots.append([id, "/tmp/wx_%s_%s.png" % [id, WeatherClock.hhmm(t).replace(":", "")], t, t - ta])
		else:
			for off in st["offsets"]:
				_shots.append([id, "/tmp/wx_%s_%s.png" % [id, _off_name(float(off))], ta + float(off), float(off)])


static func _off_name(h: float) -> String:
	var s := ("%d" % roundi(absf(h))) if absf(h - roundf(h)) < 0.01 else ("%.1f" % absf(h)).replace(".", "p")
	return ("m" if h < 0.0 else ("p" if h > 0.0 else "")) + s


func _build_scene() -> void:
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
	# дымка дали как у стенда: погода сгущает её в дождь
	e.fog_enabled = true
	e.fog_light_color = Color(0.62, 0.72, 0.86)
	e.fog_density = 0.00003
	e.fog_aerial_perspective = 0.35
	e.fog_sky_affect = 0.0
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
	_sky.name = "Sky"
	_sky.paused = true
	_sky.drive_exposure = false
	_sky.drive_fog = true
	_sky.fog_day_color = e.fog_light_color
	_sky.latitude = LAT
	_sky.longitude = LON
	root3.add_child(_sky)
	_sky.world_environment = _sky.get_path_to(we)
	_sky.apply_quality(_quality)
	_w = TerraWeather.new()
	_w.name = "Weather"
	_w.use_sky_clock = false            # свои часы - момент погоды; небо может показывать день (ночные кадры)
	_w.latitude = LAT
	_w.longitude = LON
	_w.preview_sun = false
	root3.add_child(_w)
	_w.sky = _w.get_path_to(_sky)
	_w.world_environment = _w.get_path_to(we)
	var cl := CanvasLayer.new()
	get_root().add_child(cl)
	_label = Label.new()
	_label.position = Vector2(12, 8)
	_label.add_theme_font_size_override("font_size", 24)
	_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.95))
	_label.add_theme_constant_override("outline_size", 7)
	cl.add_child(_label)


## Время неба для кадра: если солнце ниже 12° - тот же день при солнце 30° (утро или вечер - по стороне суток).
func _display_time(t: float) -> float:
	if WeatherClock.sun_elevation(t, LAT, LON) >= 12.0:
		return t
	var day := floorf(t / 24.0) * 24.0
	var pm := fposmod(t, 24.0) >= 12.0 and fposmod(t, 24.0) < 22.0
	var best := day + (15.5 if pm else 9.0)
	var bd := INF
	for k in 160:
		var c := day + (12.0 + k * 0.05 if pm else 12.0 - k * 0.05)
		var d := absf(WeatherClock.sun_elevation(c, LAT, LON) - 30.0)
		if d < bd:
			bd = d
			best = c
	return best


func _set_clocks(t: float, td: float) -> void:
	var d := WeatherClock.date_from_hours(t)
	_w.year = d[0]
	_w.day_of_year = d[1]
	_w.time_of_day = d[2]
	var ds := WeatherClock.date_from_hours(td)
	_sky.year = ds[0]
	_sky.day_of_year = ds[1]
	_sky.time_of_day = ds[2]
	_w.update(0.0, true)
	_sky.update_now()


## Камера на ближнюю башню Cb (по слою Cb в момент прихода): 12-40 км, в стороне прихода (ветер высоты).
func _cb_target(strip: String) -> Array:
	if _target.has(strip):
		return _target[strip]
	var ta: float = _arrival[strip]
	var s := _w.state_at(ta - 0.6)
	var cb := {}
	for l in s["cloud_layers"]:
		if str(l["genus"]) == "Cb":
			cb = l
	var best := Vector2(-20000.0, -8000.0)
	if not cb.is_empty():
		var cands := CloudLayers.cell_centers(CloudLayers.normalize(cb), Vector2.ZERO, Vector2.ZERO, 60000.0)
		var from := deg_to_rad(float(cb["wind_dir"]))
		var up := Vector2(sin(from), -cos(from))         # откуда идут облака
		var bs := INF
		for c in cands:
			var v: Vector2 = c
			var dist := v.length()
			if dist < 12000.0 or dist > 40000.0:
				continue
			var score := dist * (2.0 - v.normalized().dot(up))
			if score < bs:
				bs = score
				best = v
		var hmid := float(cb["base"]) + float(cb["thickness"]) * 0.42
		_target[strip] = [best, atan2(hmid, best.length())]
	else:
		_target[strip] = [best, deg_to_rad(10.0)]
	return _target[strip]


func _next() -> void:
	_i += 1
	_n = 0
	if _i >= _shots.size():
		return
	var s: Array = _shots[_i]
	var strip: String = s[0]
	var st: Dictionary = STRIPS[strip]
	if strip != _cur:
		_cur = strip
		_w.apply_scenario(str(st["scenario"]), WeatherClock.hours_from_date(2026, DOY, float(st["t0"])))
	var t: float = s[2]
	var td := _display_time(t)
	_set_clocks(t, td)
	var dir: Vector3
	var sunward := str(st["view"]) == "sun"
	if sunward:
		# пелены (Cs, As, Ns) - на солнце (гало, матовое солнце); одни перистые - от солнца, вверх (когти виднее)
		sunward = (_w.state["cloud_layers"] as Array).any(func(l): return str(l["genus"]) in ["Cs", "As", "Ns"] and float(l["coverage"]) > 0.5)
	if str(st["view"]) == "sun" and not sunward:
		var sd0 := _sky.sun_direction()
		var h0 := Vector3(sd0.x, 0.0, sd0.z).normalized().rotated(Vector3.UP, deg_to_rad(150.0))
		var p0 := deg_to_rad(28.0)
		dir = h0 * cos(p0) + Vector3.UP * sin(p0)
	elif sunward:
		var sd := _sky.sun_direction()
		var el := rad_to_deg(asin(clampf(sd.y, -1.0, 1.0)))
		var pitch := deg_to_rad(clampf(el - 20.0, 4.0, 32.0))
		var h := Vector3(sd.x, 0.0, sd.z).normalized().rotated(Vector3.UP, deg_to_rad(12.0))
		dir = h * cos(pitch) + Vector3.UP * sin(pitch)
	else:
		var tg := _cb_target(strip)
		var c: Vector2 = tg[0]
		var el2: float = tg[1]
		dir = Vector3(c.x, 0.0, c.y).normalized() * cos(el2) + Vector3.UP * sin(el2)
	_cam.look_at(_cam.global_position + dir, Vector3.UP)
	var ws := _w.state
	var off: float = s[3]
	var what: String = {"warm": "до тёплого фронта", "cold": "до холодного фронта", "storm": "до ливня"}[strip]
	var head: String = ("%s %s" % [WeatherClock.offset_text(off), what]) if absf(off) > 0.05 else "приход " + what.trim_prefix("до ")
	if off > 0.05:
		head = "%s после прихода" % WeatherClock.offset_text(off)
	var light := "" if absf(td - t) < 0.01 else "  (ночь - свет как в %s)" % WeatherClock.hhmm(td)
	_label.text = "%s · %s%s\n%s\n%d гПа · %.0f °C · ветер %.0f м/с %s, порывы %.0f · %s · видимость %s" % [head,
		WeatherClock.hhmm(t), light, TerraWeather.genera_text(ws, 4), roundi(float(ws["pressure"])), float(ws["temp"]),
		float(ws["wind"]), TerraWeather.dir_name(float(ws["wind_dir"])), float(ws["gust"]), TerraWeather.precip_text(ws),
		TerraWeather.vis_text(float(ws["visibility"]))]


func _process(_d: float) -> bool:
	if _i < 0:
		_next()
		return false
	if _i >= _shots.size():
		for id in _files:
			_make_sheet(str(id))
		return true
	_n += 1
	if _n < _frames:
		return false
	var s: Array = _shots[_i]
	var img := get_root().get_texture().get_image()
	img.save_png(str(s[1]))
	(_files[s[0]] as Array).append(str(s[1]))
	print("weather_shot: ", s[1], " gpu=", _sky.gpu_clouds(), " ", TerraWeather.genera_text(_w.state, 5))
	_next()
	return false


## Лист ленты: кадры по 3 в ряд, уменьшенные вдвое (подписи - в кадрах).
func _make_sheet(strip: String) -> void:
	var files: Array = _files[strip]
	if files.is_empty():
		return
	var imgs: Array = []
	for f in files:
		var im := Image.load_from_file(f)
		if im:
			im.resize(im.get_width() / 2, im.get_height() / 2, Image.INTERPOLATE_LANCZOS)
			im.convert(Image.FORMAT_RGB8)
			imgs.append(im)
	var w: int = imgs[0].get_width()
	var h: int = imgs[0].get_height()
	var cols := 3 if imgs.size() <= 9 else 4
	var rows := int(ceil(imgs.size() / float(cols)))
	var pad := 4
	var sheet := Image.create(w * cols + pad * (cols - 1), h * rows + pad * (rows - 1), false, Image.FORMAT_RGB8)
	sheet.fill(Color(0.05, 0.05, 0.06))
	for i in imgs.size():
		sheet.blit_rect(imgs[i], Rect2i(0, 0, w, h), Vector2i((i % cols) * (w + pad), (i / cols) * (h + pad)))
	var out := "/tmp/wx_%s.png" % strip
	sheet.save_png(out)
	print("weather_shot: sheet ", out)
