extends Node3D
## Стенд растений и камней: породы, возраст, здоровье, камни, кусты, травы и луг рядами; кора, листва и камень — проекты редактора
## материалов. Время года, погода и ветер — общие для всего стенда.
## ПКМ — взгляд, WASD / Q E — полёт, 1..5 — скорость; Z / X — месяц назад / вперёд, K / L — погода,
## B / N — ветер слабее / сильнее, H — следующий вид, R — другие зёрна.
##
## Переменные окружения (кадры без участия человека):
##   TERRA_FLORA_VIEW=species|ages|health|stones|bark|leaf|far|shrubs|herbs|meadow   откуда смотреть (species)
##   TERRA_FLORA_SEASON=<0…1>   время года (0.55 — июль)
##   TERRA_FLORA_WX=clear|wet|dry|ice|snow   погода (clear)
##   TERRA_FLORA_WIND=<м/с>     ветер (3)
##   TERRA_SHOT=<файл.png>      снять кадр и выйти

const SPECIES := ["pine_open", "spruce", "larch", "birch_open", "oak_open", "beech", "maple", "willow", "apple", "sakura"]
const AGES := [0.12, 0.3, 0.5, 0.7, 0.9, 1.0]
## [здоровье, от чего, подпись]
const HEALTH := [[1.0, 0, "здоровый"], [0.6, 0, "ослаблен"], [0.35, 0, "сохнет"], [0.0, 0, "сухой"], [0.0, 1, "сгорел"], [0.05, 2, "трухлявый"]]
const STONES := [["granite", 1.4], ["crag", 1.2], ["cobble", 0.3], ["scoria", 0.45], ["clinker", 0.5], ["dense_lava", 0.7], ["granite", 0.5]]
const SHRUBS := ["hazel", "lilac", "elder", "dogrose", "rose", "hawthorn", "blackthorn", "raspberry", "bramble", "juniper_shrub"]
const HERBS := ["grass_meadow", "timothy", "sedge", "tussock", "cattail", "reed", "bracken", "male_fern", "nettle", "burdock",
	"daisy", "poppy", "cornflower", "dandelion", "bellflower", "tulip", "lupine", "fireweed", "lavender", "sunflower",
	"clover", "wood_sorrel", "lily_valley", "strawberry", "violet", "anemone", "plantain", "bilberry", "thyme", "yarrow"]
## Луг: [порода, место, участок, пучков на м² (0 — сомкнутый ковёр)]
const MEADOW := [["grass_meadow", Vector2(0, 0), Vector2(36, 30), 0.0], ["daisy", Vector2(-5, 5), Vector2(13, 11), 4.0],
	["poppy", Vector2(6, 2), Vector2(12, 12), 3.0], ["cornflower", Vector2(1, 8), Vector2(10, 7), 4.0],
	["lupine", Vector2(-9, -4), Vector2(8, 7), 1.5], ["clover", Vector2(2, 11), Vector2(7, 3), 5.0],
	["cattail", Vector2(11, -7), Vector2(7, 4), 0.0], ["bracken", Vector2(-13, 3), Vector2(5, 6), 0.0]]
const WX := {"clear": [0.0, 0.0, 0.0, 0.0], "wet": [0.9, 0.0, 0.0, 0.0], "dry": [0.0, 0.9, 0.0, 0.0], "ice": [0.0, 0.0, 0.85, 0.0], "snow": [0.0, 0.0, 0.2, 0.75]}
const WX_NAMES := {"clear": "ясно", "wet": "мокро", "dry": "сухо", "ice": "лёд", "snow": "снег"}
const VIEWS := ["species", "ages", "health", "stones", "bark", "leaf", "far", "shrubs", "herbs", "meadow", "forest", "glade"]
const GAP := 13.0
## Лес стоит на плоскости поодаль; PLACE — какое место мира правил он показывает (опушка широколиственного леса у луга).
const FOREST := Vector3(0.0, 0.0, -460.0)
const PLACE := Vector3(200.0, 0.0, -400.0)

var cam: TerraFlyCamera
var hub: TerraFloraHub
var season := 0.55
var wx := "clear"
var wind := 3.0
var _view := 0
var _forest: TerraForest
var _things: Array[Node3D] = []
var _label: Label


func _env(k: String, d: String = "") -> String:
	return OS.get_environment(k) if OS.has_environment(k) else d


func _ready() -> void:
	hub = TerraFloraHub.shared()
	hub.enter()
	season = float(_env("TERRA_FLORA_SEASON", "0.55"))
	wx = _env("TERRA_FLORA_WX", "clear")
	wind = float(_env("TERRA_FLORA_WIND", "3"))
	_world()
	for i in SPECIES.size():
		_tree(Vector3((i - (SPECIES.size() - 1) * 0.5) * GAP, 0.0, 0.0), {"species": SPECIES[i], "age": 0.8}, _name(TerraFloraLab.spec(SPECIES[i])))
	for i in AGES.size():
		_tree(Vector3((i - (AGES.size() - 1) * 0.5) * GAP, 0.0, -80.0), {"species": "birch_open", "age": AGES[i], "seed": 3}, "возраст %.2f" % AGES[i])
	for i in HEALTH.size():
		_tree(Vector3((i - (HEALTH.size() - 1) * 0.5) * GAP, 0.0, -160.0), {"species": "oak_open", "age": 0.75, "health": HEALTH[i][0], "death": HEALTH[i][1], "seed": 5}, HEALTH[i][2])
	var x := -8.0
	for i in STONES.size():
		var s := TerraStone.new()
		s.species = STONES[i][0]
		s.size = STONES[i][1]
		s.seed = i + 2
		x += STONES[i][1] * 1.3 + 0.35
		_add(s, Vector3(x, 0.0, 80.0), _name(TerraStoneLab.spec(STONES[i][0])), STONES[i][1] * 1.6 + 0.4)
		x += STONES[i][1] * 1.3 + 0.35
	for i in SHRUBS.size():
		_tree(Vector3((i - (SHRUBS.size() - 1) * 0.5) * 4.2, 0.0, 200.0), {"species": SHRUBS[i], "age": 0.85, "seed": i + 1}, _name(TerraFloraLab.spec(SHRUBS[i])))
	for i in HERBS.size():
		_herbs(Vector3((i % 10 - 4.5) * 1.5, 0.0, 280.0 - (2 - i / 10) * 2.6), HERBS[i], Vector2(0.9, 0.9), 0.0, _name(TerraFloraLab.spec(HERBS[i])))
	for m: Array in MEADOW:
		_herbs(Vector3(m[1].x, 0.0, 360.0 + m[1].y), m[0], m[2], m[3], "")
	cam = TerraFlyCamera.new()
	cam.far = 2000.0
	cam.fov = 60.0
	add_child(cam)
	cam.make_current()
	_view = maxi(VIEWS.find(_env("TERRA_FLORA_VIEW", "species")), 0)
	_look()
	_apply()
	if _env("TERRA_SHOT") != "":
		_shot()


func _world() -> void:
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.ground_horizon_color = sm.sky_horizon_color
	sm.ground_bottom_color = Color(0.2, 0.19, 0.15)
	sky.sky_material = sm
	e.sky = sky
	e.tonemap_mode = Environment.TONE_MAPPER_AGX
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.ambient_light_energy = 1.4
	var we := WorldEnvironment.new()
	we.environment = e
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42.0, -35.0, 0.0)
	sun.light_energy = 1.3
	sun.light_color = Color(1.0, 0.96, 0.9)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 140.0
	add_child(sun)
	# земля — общими формулами погоды: мокнет и заносится снегом вместе с деревьями
	var g := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(1600.0, 1600.0)
	g.mesh = pm
	var gm := ShaderMaterial.new()
	gm.shader = TerraStoneLab.SHADER
	gm.set_shader_parameter("plain_color", Color(0.33, 0.33, 0.2))
	hub.bind(gm)
	g.material_override = gm
	add_child(g)
	_label = Label.new()
	_label.position = Vector2(12, 8)
	_label.add_theme_color_override(&"font_shadow_color", Color.BLACK)
	add_child(_label)


## Короткое имя породы — первое слово.
func _name(sp: Dictionary) -> String:
	return str(sp.get("name", "")).get_slice(" ", 0)


func _tree(at: Vector3, props: Dictionary, text: String) -> void:
	var t := TerraTree.new()
	for k: String in props:
		t.set(k, props[k])
	_add(t, at, text, 0.0)


func _herbs(at: Vector3, id: String, size: Vector2, density: float, text: String) -> void:
	var h := TerraHerbs.new()
	h.species = id
	h.size = size
	h.density = density
	_add(h, at, text, 0.0, 0.9)


func _add(n: Node3D, at: Vector3, text: String, up: float, front := 2.5) -> void:
	n.position = at
	add_child(n)
	_things.append(n)
	if text == "":
		return
	var l := Label3D.new()
	l.text = text
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.pixel_size = 0.0012
	l.fixed_size = true
	l.font_size = 22
	l.outline_size = 8
	l.no_depth_test = true
	l.visibility_range_end = 75.0            # дальние ряды — без подписей
	l.position = at + (Vector3(0.0, up, 0.0) if up > 0.0 else Vector3(0.0, 0.3 if front > 1.0 else 0.06, front))
	add_child(l)


func _look() -> void:
	match VIEWS[_view]:
		"species":
			cam.look_at_from_position(Vector3(0.0, 9.0, 60.0), Vector3(0.0, 11.0, 0.0))
		"ages":
			cam.look_at_from_position(Vector3(0.0, 7.0, -42.0), Vector3(0.0, 9.5, -80.0))
		"health":
			cam.look_at_from_position(Vector3(0.0, 7.0, -118.0), Vector3(0.0, 11.0, -160.0))
		"stones":
			cam.look_at_from_position(Vector3(0.6, 2.4, 87.5), Vector3(0.6, 0.6, 80.0))
		"far":
			cam.look_at_from_position(Vector3(0.0, 14.0, 130.0), Vector3(0.0, 12.0, 0.0))
		"shrubs":
			cam.look_at_from_position(Vector3(0.0, 2.6, 220.0), Vector3(0.0, 1.9, 200.0))
		"herbs":
			cam.look_at_from_position(Vector3(0.0, 2.7, 288.4), Vector3(0.0, 0.6, 277.5))
		"meadow":
			cam.look_at_from_position(Vector3(1.0, 1.6, 375.5), Vector3(-0.5, 0.7, 362.0))
		"forest", "glade":
			# лес растёт, только когда на него смотрят: сотня сеток строится не сразу
			if _forest == null:
				_forest = TerraForest.new()
				_forest.position = FOREST - PLACE
				_forest.area = Rect2(PLACE.x - 160.0, PLACE.z - 160.0, 320.0, 320.0)
				add_child(_forest)
				_things.append(_forest)
			if VIEWS[_view] == "forest":
				cam.look_at_from_position(FOREST + Vector3(45.0, 1.7, 0.0), FOREST + Vector3(75.0, 3.0, -12.0))
			else:
				cam.look_at_from_position(FOREST + Vector3(-62.0, 2.2, 8.0), FOREST + Vector3(0.0, 6.0, -6.0))
		"bark":
			cam.look_at_from_position(Vector3(-4.6, 1.9, 3.2), Vector3(-6.5, 1.7, 0.0))
		"leaf":
			cam.look_at_from_position(Vector3(11.0, 5.0, 8.0), Vector3(6.5, 9.0, 0.0))
	cam._yaw = cam.rotation.y
	cam._pitch = cam.rotation.x


func _apply() -> void:
	var w: Array = WX.get(wx, WX["clear"])
	hub.manual = {"season": season, "wind": Vector2(wind, wind * 0.5), "gust": 0.5, "wet": w[0], "dry": w[1], "ice": w[2], "snow": w[3]}


func _process(_dt: float) -> void:
	var left := 0
	for t in _things:
		if t.call(&"building"):
			left += 1
	var text := "%s · погода: %s · ветер %.0f м/с" % [TerraFloraLab.MONTHS[clampi(int(season * 12.0), 0, 11)], WX_NAMES.get(wx, wx), wind]
	if _env("TERRA_SHOT") == "":
		text += " · %d кадр/с" % Engine.get_frames_per_second()
	if left > 0:
		text += " · растёт: %d" % left
	if hub.bake.busy:
		text += " · запекаются материалы (один раз, потом из кэша)"
	for m: TerraFloraMap in hub.maps.values():
		if m.problem != "":
			text += "\n" + m.problem
	_label.text = text


func _unhandled_input(ev: InputEvent) -> void:
	if not (ev is InputEventKey) or not ev.pressed or ev.echo:
		return
	match (ev as InputEventKey).keycode:
		KEY_Z, KEY_X:
			season = fposmod(season + (1.0 if ev.keycode == KEY_X else -1.0) / 24.0, 1.0)
		KEY_K, KEY_L:
			var k := WX.keys()
			wx = k[posmod(k.find(wx) + (1 if ev.keycode == KEY_L else -1), k.size())]
		KEY_B, KEY_N:
			wind = clampf(wind + (2.0 if ev.keycode == KEY_N else -2.0), 0.0, 30.0)
		KEY_H:
			_view = (_view + 1) % VIEWS.size()
			_look()
		KEY_R:
			for t in _things:
				if t is TerraForest:
					continue
				t.set(&"seed", int(t.get(&"seed")) + 100)
	_apply()


## Кадр без человека: дождаться сборки и запекания.
func _shot() -> void:
	var t0 := Time.get_ticks_msec()
	while true:
		RenderingServer.render_loop_enabled = hub.bake.busy
		await get_tree().process_frame
		var wait := hub.bake.busy
		for t in _things:
			wait = wait or bool(t.call(&"building"))
		if not wait or Time.get_ticks_msec() - t0 > 280000:
			break
	RenderingServer.render_loop_enabled = true
	var vp := get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	for i in 30 if RenderingServer.get_video_adapter_type() != RenderingDevice.DEVICE_TYPE_CPU else 8:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var err := get_viewport().get_texture().get_image().save_png(_env("TERRA_SHOT"))
	for m: TerraFloraMap in hub.maps.values():
		if m.problem != "":
			print("TERRA_FLORA_PROBLEM ", m.problem)
	print("TERRA_SHOT %s: %s, %d ms; кадр на видеокарте %.2f мс, треугольников %d, вызовов отрисовки %d" % [_env("TERRA_SHOT"), error_string(err),
		Time.get_ticks_msec() - t0, RenderingServer.viewport_get_measured_render_time_gpu(vp),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)])
	# Движок 4.8 не завершается, если при выходе в очереди фоновых задач ещё стоит сборка шейдеров:
	# пустая задача встаёт в ту же очередь последней, её конец значит, что очередь пуста.
	RenderingServer.render_loop_enabled = false
	var last := WorkerThreadPool.add_task(func() -> void: pass, false, "Terra: конец очереди")
	while not WorkerThreadPool.is_task_completed(last):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(last)
	get_tree().quit()


func _exit_tree() -> void:
	hub.leave()
