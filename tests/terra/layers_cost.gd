extends SceneTree
## Цена слоёв материалов (T5): основная карта, каскад мелких уровней с одним и двумя наборами деталей, состояния; рельеф и стена
## тоннеля (кусок объёма с тем же материалом). Запуск — terra_layers_cost.bat (нужно окно). В проекте ничего не меняет:
## мир и материалы — в user://layers_cost, кадры — в shots/layers_*.png. Замеры — медиана времени видеокарты,
## варианты чередуются в пределах прогона.
## LAYERS_COST_SHOTS=1 — только кадры.

const DIR := "user://layers_cost"
const VIEWS := [
	["под ноги", "feet", 1.7, Vector3(1.5, -1.7, -2.0)],
	["вперёд", "forward", 1.7, Vector3(0.0, -1.7, -12.0)],
	["присев", "crouch", 0.6, Vector3(0.5, -0.6, -0.7)],
	["15 см", "15cm", 0.15, Vector3(0.5, -0.6, -0.7)],
	["4 см", "4cm", 0.04, Vector3(0.5, -0.6, -0.7)],
	["тоннель", "tunnel", 0.0, Vector3.ZERO],
]
const ROUNDS := 3

var _vp: SubViewport
var _cam: Camera3D
var _t: TerraTerrain
var _errors := 0
var _tunnel := Transform3D()


func _init() -> void:
	_run()


func _wait(n: int) -> void:
	for i in n:
		await process_frame


func _fail(text: String) -> void:
	_errors += 1
	print("LAYERS_COST ERROR: ", text)


func _write_pack(pack: String) -> Dictionary:
	var dir := DIR + "/pack_" + pack
	DirAccess.make_dir_recursive_absolute(dir)
	var out := {}
	for pr: Dictionary in JSON.parse_string(FileAccess.get_file_as_string("res://addons/blueprints/material/packs/%s.json" % pack)):
		var bp: Dictionary = pr["blueprint"]
		bp["name"] = pr["name"]
		var path := dir.path_join(BpGlsl.ident(str(bp.get("id", pr["name"]))) + ".json")
		var f := FileAccess.open(path, FileAccess.WRITE)
		f.store_string(BpSchema.stringify(bp, " "))
		f.close()
		out[pr["name"]] = path
	return out


## v: {base — номер слоя, det — с мелкими уровнями, on — слои включены}
func _use(v: Dictionary) -> void:
	var first := _t.renderer.layer_bake.det_first.duplicate()
	first.resize(64)
	if not v["det"]:
		first.fill(-1)
	for m: ShaderMaterial in [_t.renderer.material, TerraVoxelPiece.material()]:
		m.set_shader_parameter("terra_layers_on", v["on"])
		m.set_shader_parameter("terra_layer_base", v["base"])
		m.set_shader_parameter("terra_det_first", first)
	var st: Array = v.get("state", [0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
	for m: ShaderMaterial in [_t.renderer.material, TerraVoxelPiece.material()]:
		m.set_shader_parameter("rules_min_level", TerraRules.MIN_LEVEL if v.get("rules", false) else 99)
	_t.wetness = st[0]
	_t.puddles = st[1]
	_t.rain = st[2]
	_t.snow = st[3]
	_t.ice = st[4]
	_t.dry = st[5]


func _view(v: Array) -> void:
	if v[1] == "tunnel":
		_cam.transform = _tunnel
		return
	_cam.position = Vector3(0.0, _t.world.height_at(0.0, 0.0) + float(v[2]), 0.0)
	_cam.look_at(_cam.position + v[3])


## Глыба и сквозной тоннель вдоль x в 60 м от точки замера; камера — внутри, у стены.
func _make_tunnel() -> void:
	var c := Vector3(0.0, _t.world.height_at(0.0, 60.0), 60.0)
	var ed := TerraVolumeEdit.new()
	ed.apply(_t, [{"op": 1, "shape": 2, "a": c + Vector3(0, 4, 0), "b": Vector3(8, 5, 6), "r": 0.6, "smooth": 0.4}])
	ed.apply(_t, [{"op": 0, "shape": 1, "a": c + Vector3(-12, 3, 0), "b": c + Vector3(12, 3, 0), "r": 2.2, "smooth": 0.3}])
	_tunnel = Transform3D(Basis(), c + Vector3(-3.0, 3.0, 0.0)).looking_at(c + Vector3(4.0, 3.6, 2.0))


static func _median(a: Array) -> float:
	a.sort()
	return a[a.size() / 2]


func _run() -> void:
	await process_frame
	if DisplayServer.get_name() == "headless":
		_fail("нужно окно")
		quit(1)
		return
	var soft := RenderingServer.get_video_adapter_name().to_lower().contains("llvmpipe")
	var shots_only := OS.get_environment("LAYERS_COST_SHOTS") != ""
	print("LAYERS_COST видеокарта: ", RenderingServer.get_video_adapter_name(), ", ", RenderingServer.get_current_rendering_method())
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	BpPaths.override(DIR)
	_vp = SubViewport.new()
	_vp.size = Vector2i(480, 270) if soft else Vector2i(1920, 1080)
	_vp.own_world_3d = true
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(_vp)
	_t = TerraTerrain.new()
	_t.world_path = DIR + "/world"
	_t.collision_in_game = false
	_vp.add_child(_t)
	_cam = Camera3D.new()
	_cam.far = 20000.0
	_cam.near = 0.01
	_vp.add_child(_cam)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, 40, 0)
	_vp.add_child(sun)
	var we := WorldEnvironment.new()
	we.environment = Environment.new()
	we.environment.background_mode = Environment.BG_COLOR
	we.environment.background_color = Color(0.55, 0.65, 0.8)
	we.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	we.environment.ambient_light_color = Color(0.6, 0.65, 0.7)
	we.environment.ambient_light_energy = 0.7
	_vp.add_child(we)
	_cam.position = Vector3(0, 30, 0)
	_cam.make_current()
	await _wait(200)
	var b := _t.renderer.layer_bake
	while b.busy:
		await process_frame
	var mem0 := Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED)
	_t.world.meta[TerraLayers.KEY_INIT] = true
	for l: Dictionary in _t.layers.list().duplicate():
		_t.layers.remove(int(l["id"]))
	var moss := _write_pack("moss")
	var t0 := Time.get_ticks_msec()
	var worst := 0
	var last := t0
	_t.layers.add(moss["Mud"], "mud", 4.0)
	_t.layers.add(moss["Moss carpet"], "moss", 4.0)
	await process_frame
	while b.busy:
		await process_frame
		worst = maxi(worst, Time.get_ticks_msec() - last)
		last = Time.get_ticks_msec()
	print("LAYERS_COST карты двух слоёв: %.1f с, самый долгий кадр %d мс, замечания %s" % [(Time.get_ticks_msec() - t0) / 1000.0, worst, b.problems])
	await _wait(5)
	print("LAYERS_COST память карт и цели запекания: %.0f МБ" % ((Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) - mem0) / 1048576.0))
	if Array(b.det_first) != [0, TerraLayerBake.LEVELS] or Array(b.det_masks) != [-1, 0]:
		_fail("ожидались один и два набора деталей: %s, маски %s" % [b.det_first, b.det_masks])
	_make_tunnel()
	# правило, у которого граница проходит по точке замера: под ногами смесь двух слоёв — худший случай
	_t.layers.set_rule(1, {"on": true, "edge": 1.0, "scale": 3.0, "when": [{"field": "height", "min": _t.world.height_at(0.0, 0.0), "max": null, "soft": 6.0}]})
	await _wait(3)
	t0 = Time.get_ticks_msec()
	while _t.renderer.rules == null or _t.renderer.rules.busy():
		await process_frame
	print("LAYERS_COST правила: %d тайлов за %.1f с, тайл %.0f мс" % [_t.renderer.rules.computed_tiles, (Time.get_ticks_msec() - t0) / 1000.0, _t.renderer.rules.last_tile_ms])
	await _wait(10)
	if TerraVolumeEdit.pieces_of(_t).is_empty():
		_fail("нет куска объёма")
	var vs := [
		["временный материал (без слоёв)", "plain", {"on": false, "base": 0, "det": false}],
		["грязь, только основная карта", "mud_base", {"on": true, "base": 0, "det": false}],
		["грязь, каскад, один набор", "mud", {"on": true, "base": 0, "det": true}],
		["мох, только основная карта", "moss_base", {"on": true, "base": 1, "det": false}],
		["мох, каскад, два набора", "moss", {"on": true, "base": 1, "det": true}],
		["мох, каскад, мокро, лужи и дождь", "moss_rain", {"on": true, "base": 1, "det": true, "state": [1.0, 0.8, 1.0, 0.0, 0.0, 0.0]}],
		["мох, каскад, снег", "moss_snow", {"on": true, "base": 1, "det": true, "state": [0.0, 0.0, 0.0, 0.6, 0.0, 0.0]}],
		["мох, каскад, сухо (своё состояние)", "moss_dry", {"on": true, "base": 1, "det": true, "state": [0.0, 0.0, 0.0, 0.0, 0.0, 1.0]}],
		["мох, каскад, мокрый снег и мороз (всё сразу)", "moss_all", {"on": true, "base": 1, "det": true, "state": [0.7, 0.6, 0.0, 0.5, 0.7, 0.0]}],
		["грязь, снег (общие формулы)", "mud_snow", {"on": true, "base": 0, "det": true, "state": [0.0, 0.0, 0.0, 0.6, 0.0, 0.0]}],
		["грязь и мох по правилу, граница под ногами", "rules", {"on": true, "base": 0, "det": true, "rules": true}],
	]
	DirAccess.make_dir_recursive_absolute("res://shots")
	for w: Array in VIEWS:
		_view(w)
		for v: Array in vs.slice(1):
			_use(v[2])
			await _wait(4 if soft else 60)
			_vp.get_texture().get_image().save_png("res://shots/layers_%s_%s.png" % [w[1], v[1]])
	if not shots_only:
		var rid := _vp.get_viewport_rid()
		RenderingServer.viewport_set_measure_render_time(rid, true)
		var acc := {}
		for w in VIEWS.size():
			_view(VIEWS[w])
			await _wait(4 if soft else 60)
			for r in (1 if soft else ROUNDS):
				for i in vs.size():
					_use(vs[i][2])
					await _wait(2 if soft else 12)
					var a: Array = acc.get([w, i], [])
					for n in (2 if soft else 40):
						await process_frame
						a.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
					acc[[w, i]] = a
		print("LAYERS_COST мс видеокарты, медиана, %d×%d | %s" % [_vp.size.x, _vp.size.y, " | ".join(VIEWS.map(func(w: Array) -> String: return w[0]))])
		for i in vs.size():
			print("LAYERS_COST %s | %s" % [vs[i][0], " | ".join(range(VIEWS.size()).map(func(w: int) -> String: return "%.2f" % _median(acc[[w, i]])))])
	print("LAYERS_COST %s, ошибок %d" % ["готово" if _errors == 0 else "FAIL", _errors])
	quit(1 if _errors > 0 else 0)
