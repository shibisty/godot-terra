extends Node3D
## Стенд океана: остров Terra (TerraTerrain) и море вокруг (TerraOcean), свободная камера.
## ПКМ — взгляд, WASD / Q E — полёт, 1..5 — скорость, F — автопилот, G — держать высоту;
## Z / X — ветер слабее / сильнее, C / V — предыдущий / следующий пресет воды, H — на урез, U — под воду;
## T — к закрученной волне прибоя (труба бывает при слабом ветре: 2…5 баллов), R — волна-убийца на камеру.
##
## Переменные окружения (кадры без участия человека):
##   TERRA_OCEAN_VIEW=shore|beach|under|high|low|sea|tube|rogue   откуда смотреть (shore)
##   TERRA_OCEAN_BF=<0…12>  баллы Бофорта (4);  TERRA_OCEAN_PRESET=<id пресета воды>
##   TERRA_OCEAN_Q=<0…2>    качество моря
##   TERRA_ISLAND=<зерно>   остров (1);  TERRA_WAIT=<с>  ждать тайлы не дольше (60 с)
##   TERRA_SHADOWS=0        без теней солнца
##   TERRA_SHOT=<файл.png>  снять кадр и выйти

var terrain: TerraTerrain
var ocean: TerraOcean
var cam: TerraFlyCamera
var _shore := Vector2.ZERO       # урез, мир, м
var _out := Vector2.ONE          # от острова в море
var _presets: Array = []
var _preset := 0
var _tube_sec := {}              # срез прибоя, на который смотрит камера (вид tube)


func _env(k: String, d: String = "") -> String:
	return OS.get_environment(k) if OS.has_environment(k) else d


func _ready() -> void:
	var seed := int(_env("TERRA_ISLAND", "1"))
	var path := "user://terra_worlds/island_%d" % seed
	if TerraWorld.open(path) == null:
		TerraWorld.create(path, {"name": "island %d" % seed, "spacing": 1.0, "levels": 12,
			"generator": {"type": "island_t1", "seed": seed}})
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	# у стандартного неба «земля» ниже горизонта тёмно-бурая, и рябь вдали отражает её: море у горизонта чернело.
	# Над морем ниже горизонта то же небо, отражённое водой, - низ неба красим как горизонт
	sm.ground_horizon_color = sm.sky_horizon_color
	sm.ground_bottom_color = sm.sky_horizon_color * 0.5
	sky.sky_material = sm
	e.sky = sky
	e.tonemap_mode = Environment.TONE_MAPPER_ACES
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.fog_enabled = true
	e.fog_density = 0.00004
	e.fog_aerial_perspective = 0.6
	var we := WorldEnvironment.new()
	we.environment = e
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35.0, -40.0, 0.0)
	sun.shadow_enabled = _env("TERRA_SHADOWS", "1") == "1"
	sun.directional_shadow_max_distance = 3000.0
	add_child(sun)
	terrain = TerraTerrain.new()
	terrain.name = "Terrain"
	terrain.world_path = path
	add_child(terrain)
	_find_shore()
	terrain.origin.set_origin(_shore.x, 0.0, _shore.y)
	cam = TerraFlyCamera.new()
	cam.far = 200000.0
	cam.near = 0.2
	add_child(cam)
	cam.height_provider = func(x: float, z: float) -> float:
		return maxf(terrain.height_local(x, z), ocean.sea_level) if cam.position.y > 0.0 else terrain.height_local(x, z)
	cam.make_current()
	ocean = TerraOcean.new()
	ocean.name = "Ocean"
	ocean.beaufort = float(_env("TERRA_OCEAN_BF", "4"))
	ocean.wind_from = fposmod(rad_to_deg(atan2(_out.x, -_out.y)), 360.0)      # ветер с моря
	if _env("TERRA_OCEAN_PRESET") != "":
		ocean.water_preset = _env("TERRA_OCEAN_PRESET")
	if _env("TERRA_OCEAN_Q") != "":
		ocean.quality = int(_env("TERRA_OCEAN_Q"))
	add_child(ocean)
	ocean.terrain = ocean.get_path_to(terrain)
	_view(_env("TERRA_OCEAN_VIEW", "shore"))
	print("Ocean demo: %s, shore %s, preset %s, %s" % [path, _shore, ocean.water_preset, TerraNative.describe()])
	if _env("TERRA_SHOT") != "":
		_shot()


## Урез: от середины острова по лучу до первой точки ниже уровня моря (грубо, затем делением).
func _find_shore() -> void:
	_out = Vector2(-1.0, -1.0).normalized()
	var w := terrain.world
	var r := 200.0
	while r < 30000.0 and w.height_at(_out.x * r, _out.y * r, 5, -1, true) > 0.0:
		r += 100.0
	var lo := r - 200.0
	var hi := r + 100.0
	for i in 14:
		var m := (lo + hi) * 0.5
		if w.height_at(_out.x * m, _out.y * m, 0, -1, true) > 0.0:
			lo = m
		else:
			hi = m
	_shore = _out * hi


## Место камеры: at — точка мира (x, z), y — высота над морем.
func _place(at: Vector2, y: float, target: Vector2, ty: float) -> void:
	cam.position = terrain.world_to_local(at.x, y, at.y)
	cam.look_at(terrain.world_to_local(target.x, ty, target.y))
	cam._yaw = cam.rotation.y
	cam._pitch = cam.rotation.x


func _view(mode: String) -> void:
	var side := Vector2(-_out.y, _out.x)
	match mode:
		"under":
			_place(_shore + _out * 90.0, -3.0, _shore + side * 60.0, -6.0)
		"beach":
			var p := _shore - _out * 25.0
			_place(p, maxf(terrain.world.height_at(p.x, p.y, 0, -1, true), 0.0) + 3.0, _shore + _out * 200.0 + side * 80.0, 0.0)
		"high":
			_place(_shore + _out * 1500.0, 700.0, _shore - _out * 1500.0, 0.0)
		"low":
			_place(_shore + _out * 6000.0, 4.0, _shore + _out * 9000.0 + side * 2000.0, 0.0)
		"sea":
			_place(_shore + _out * 6000.0, 14.0, _shore + _out * 9000.0 + side * 2000.0, 0.0)
		"tube":
			_place(_shore + _out * 30.0, 4.0, _shore + side * 100.0, 0.0)
			_tube()
		"rogue":
			_place(_shore + _out * 6000.0, 22.0, _shore + _out * 9000.0, 0.0)
			_rogue()
		_:
			_place(_shore + _out * 140.0, 5.0, _shore + side * 160.0 - _out * 40.0, 2.0)


## К ближайшему срезу прибоя, где волна закручивается: сбоку, чуть к берегу. Срез - в _tube_sec.
func _tube() -> void:
	_tube_sec = {}
	for i in 240:                                 # прибой ждёт карты глубин
		await get_tree().process_frame
		var sz: SurfZone = ocean.surf_zone
		if sz == null or not sz.active() or sz.section_count == 0:
			continue
		var here := Vector2(cam.global_position.x, cam.global_position.z)
		var bv := 0.0
		for s in sz.section_count:
			var sc := sz._sec_u(s + 1.0)
			var v: float = sc["edge"] * sc["hb"] * (1.0 - sc["chaos"]) / (1.0 + 0.01 * here.distance_to(sc["p"]))
			if sc["rec"] >= 0.0 and v > bv:
				bv = v
				_tube_sec = sc
		if not _tube_sec.is_empty():
			break
	if _tube_sec.is_empty():
		print("no plunging surf here (wind %.0f Bf, try 2..5)" % ocean.beaufort)
		return
	var p: Vector2 = _tube_sec["p"]
	var sh: Vector2 = _tube_sec["sh"]
	var hb: float = _tube_sec["hb"]
	var c := p + sh * hb * 4.0 + Vector2(-sh.y, sh.x) * hb * 7.0
	cam.position = Vector3(c.x, ocean.sea_level + 1.8 * hb, c.y)
	cam.look_at(Vector3(p.x + sh.x * hb, ocean.sea_level + 0.4 * hb, p.y + sh.y * hb))
	cam._yaw = cam.rotation.y
	cam._pitch = cam.rotation.x


## Волна-убийца с закрученным гребнем: через 20 с проходит мимо камеры (сбоку от неё - видно трубу).
func _rogue() -> void:
	while not ocean.fft_active() and ocean.use_fft:
		await get_tree().process_frame
	ocean.rogue.plunge = true
	ocean.rogue.spawn(24.0, NAN, 20.0, 0.0, 650.0, RogueWave.Kind.WALL)
	var a := Vector2(cam.position.x, cam.position.z)
	var d := ocean.rogue_dir
	var c := a + d * 60.0 + Vector2(-d.y, d.x) * 110.0
	cam.position = Vector3(c.x, ocean.sea_level + 30.0, c.y)
	cam.look_at(Vector3(a.x, ocean.sea_level + 10.0, a.y))
	cam._yaw = cam.rotation.y
	cam._pitch = cam.rotation.x


## Кадр закрученной волны - в миг всплеска (не дольше 40 с).
func _wait_wave() -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 40000:
		await get_tree().process_frame
		if not _tube_sec.is_empty():
			var j := CrestSpray.surf_jet(_tube_sec, ocean.render_time())
			if j.get("phase", "") == "hit" and j["k"] < 0.55:
				return
		elif ocean.rogue_active and ocean.time >= ocean.rogue_curl_t0 + 2.4 / ocean.rogue_curl_time_scale():
			return


func _shot() -> void:
	var t0 := Time.get_ticks_msec()
	var calm := 0
	var n := 0
	while Time.get_ticks_msec() - t0 < float(_env("TERRA_WAIT", "60")) * 1000.0:
		await get_tree().process_frame
		n += 1
		calm = calm + 1 if terrain.streamer.jobs_done > 0 and terrain.streamer.pending_count() == 0 else 0
		if calm >= 30 and n >= 60:
			break
	if _env("TERRA_OCEAN_VIEW") in ["tube", "rogue"]:
		await _wait_wave()
		print("TERRA_OCEAN spray ", ocean.crest_spray.stats)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(_env("TERRA_SHOT"))
	var p := cam.global_position
	print("TERRA_OCEAN depth %.2f, level %.2f, water_level %.2f, medium %s, frames %d" % [ocean.depth_at(p.x, p.z),
		ocean.sea_level, terrain.water_level, TerraWater.medium_at(p), n])
	if ocean.surface != null:
		var lk := ocean.water_look()
		print("TERRA_OCEAN water: preset %s, glow %s, material %s, deep %s / %s, version %d, lost %d" % [ocean.water_preset, lk["glow"],
			ocean.surface.material().get_shader_parameter("scatter_color"), lk["deep"],
			ocean.surface.material().get_shader_parameter("deep_color"), ocean.water_version, ocean.surface.water_lost])
	print("TERRA_SHOT %s: %s" % [_env("TERRA_SHOT"), error_string(err)])
	terrain.shutdown()
	get_tree().quit()


func _unhandled_input(ev: InputEvent) -> void:
	if not (ev is InputEventKey) or not ev.pressed or ev.echo:
		return
	match (ev as InputEventKey).keycode:
		KEY_Z, KEY_X:
			ocean.beaufort = clampf(ocean.beaufort + (1.0 if ev.keycode == KEY_X else -1.0), 0.0, 12.0)
			print("beaufort ", ocean.beaufort)
		KEY_C, KEY_V:
			if _presets.is_empty():
				_presets = TerraOcean.presets_in("ocean") + TerraOcean.presets_in("sea")
				_preset = maxi(_presets.find(ocean.water_preset), 0)
			if not _presets.is_empty():
				_preset = posmod(_preset + (1 if ev.keycode == KEY_V else -1), _presets.size())
				ocean.water_preset = _presets[_preset]
				print("water preset ", ocean.water_preset)
		KEY_H:
			_view("shore")
		KEY_U:
			_view("under")
		KEY_T:
			_tube()
		KEY_R:
			_rogue()
