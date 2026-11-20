extends SceneTree
## FL5 (forest_light_plan.md): лес в RT-сцене — кроны и стволы только для лучей (TerraRtForest) по буферу клеток карты
## полога. Мир, правила и места — как test/canopy_shot.gd (генератор Фудзи без вулкана, «island», лето). Движок
## Mariner (E12 raytracing_mode, E20b/E20d RT-тени, E12 DDGI), Vulkan + ray query:
##   xvfb-run -a -s "-screen 0 640x360x24" godot --resolution 640x360 --rendering-driver vulkan --path . \
##     -s test/rt_forest_shot.gd -- [shots=/tmp/fl5]
## Проверки:
## 1. Лес для лучей строится и без «света под пологом» (canopy_light выкл.): кроны и стволы есть, узлы — только для
##    лучей, слой TerraRtProxy.LAYER, непрозрачность крон — по корзинам.
## 2. Стволы — на деревьях ЦП-правил (TerraFloraTrees.cpu_trees, те же, что коллизия): по горизонтали ≤ 5 см, земля
##    ≤ 0.5 м, радиус = радиус ствола варианта × размер.
## 3. Вид сверху дальше карт теней (60 м), тени солнца лучами за каскадами (E20d): с лесом для лучей лес темнее, чем
##    без него (тень деревьев есть только с ним).
## 4. Под пологом с DDGI: с лесом для лучей темнее (кроны закрывают небо зондам).
## 5. Что лучи считают сами, FL1 / FL2 не повторяют: terra_canopy_k (небо, солнце) = 0 при rt_covers = 3.

const SPAWN := StandGame.SPAWN
const SUMMIT := Vector3(0.0, 3500.0, 0.0)

var _t: TerraTerrain
var _cam: Camera3D
var _sun: DirectionalLight3D
var _env: Environment
var _f: TerraForest
var _tr: TerraFloraTrees
var _rules: TerraFloraRules
var _n := 0
var _phase := 0
var _fails := 0
var _c := Vector3.ZERO
var _wait := 0
var _shots := "/tmp/fl5"
var _spots := {}
var _jobs: Array = []
var _res := {}
var _built0 := 0
var _only := ""                    ## only=far / only=under — один снимок


func _init() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.split("=")
		if kv.size() == 2 and kv[0] == "shots":
			_shots = kv[1]
		if kv.size() == 2 and kv[0] == "only":
			_only = kv[1]
	DirAccess.make_dir_recursive_absolute(_shots)
	var root := Node3D.new()
	get_root().add_child(root)
	_sun = DirectionalLight3D.new()
	_sun.light_energy = 1.8
	_sun.shadow_enabled = true
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	_sun.directional_shadow_max_distance = 60.0
	_sun.rotation_degrees = Vector3(-40.0, 160.0, 0.0)
	root.add_child(_sun)
	var env := WorldEnvironment.new()
	_env = Environment.new()
	_env.background_mode = Environment.BG_SKY
	_env.sky = Sky.new()
	_env.sky.sky_material = ProceduralSkyMaterial.new()
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	_env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.environment = _env
	root.add_child(env)
	var wdir := "user://vp8_flora_check"
	if not FileAccess.file_exists(wdir.path_join("world.json")):
		TerraWorld.create(wdir, {"name": "vp8_flora_check", "spacing": 1.0, "levels": 8, "generator": {"type": "noise",
			"seed": 21, "base": 120.0, "continent_amp": 150.0, "continent_freq": 1.5e-05, "mountain_amp": 500.0,
			"mountain_freq": 7e-05, "hills_amp": 60.0, "hills_freq": 0.0004, "detail_amp": 1.5, "detail_freq": 0.0083,
			"island_r": 25000.0, "island_cx": 0.0, "island_cz": 0.0, "island_shore": 2200.0, "island_coast": 3000.0,
			"island_shelf": 25.0, "island_depth": 400.0}})
	_t = TerraTerrain.new()
	_t.world_path = wdir
	_t.create_if_missing = false
	_t.material_quality = 1
	_t.use_zones = false
	_t.floating_origin_in_game = false
	_t.stream_radius = 1
	root.add_child(_t)
	_t.water_level = 0.0
	_cam = Camera3D.new()
	_cam.far = 30000.0
	_cam.fov = 75.0
	root.add_child(_cam)
	_cam.make_current()
	_cam.position = Vector3(SPAWN.x, 400.0, SPAWN.y)
	if RenderingServer.get_rendering_device() == null or not TerraRtForest.supported():
		print("SKIP: нет RenderingDevice или движка Mariner (E12)")
		quit(0)
	elif TerraEngine.rt_problem() != "":
		print("SKIP: трассировка недоступна: ", TerraEngine.rt_problem())
		quit(0)


func _ok(cond: bool, what: String) -> void:
	print(("  ok   " if cond else "  FAIL ") + what)
	if not cond:
		_fails += 1


func _yaw_to_summit() -> float:
	var d := Vector2(SUMMIT.x - _c.x, SUMMIT.z - _c.z)
	return rad_to_deg(atan2(-d.x, -d.y))


func _look(w: Vector2, h: float, yaw: float, pitch: float) -> void:
	var g = _t.raycast_local(Vector3(w.x, 9000, w.y), Vector3.DOWN, 30000.0)
	var p := Vector3(w.x, 0.0, w.y)
	if g != null:
		p = g
	_cam.global_position = p + Vector3(0, h, 0)
	_cam.rotation_degrees = Vector3(pitch, yaw, 0.0)


## Ядро широколиственного леса около точки появления (как canopy_shot.gd)
func _find_forest() -> void:
	var smp := TerraFloraRules.world_sampler(_t.world, _rules.bio_level)
	var b := -1
	for i in _rules.biomes.size():
		if _rules.biomes[i]["id"] == "broadleaf":
			b = i
	var core := func(p: Vector2) -> bool:
		for q in [Vector2.ZERO, Vector2(30, 0), Vector2(-30, 0), Vector2(0, 30), Vector2(0, -30)]:
			var hg: Vector3 = smp.call(p.x + q.x, p.y + q.y)
			if is_nan(hg.x) or hg.x < 3.0 or _rules.biome_probs(_rules.inputs_at(p.x + q.x, p.y + q.y, hg))[b] < 0.9:
				return false
		return true
	var c := Vector2(_c.x, _c.z)
	for k in 6000:
		var a := k * 2.39996
		var p := c + Vector2(cos(a), sin(a)) * 25.0 * sqrt(float(k))
		if b >= 0 and core.call(p):
			_spots["forest"] = p
			break
	print("spots ", _spots)


func _luma(img: Image, y0: float, y1: float) -> float:
	var s := 0.0
	var n := 0
	for y in range(int(img.get_height() * y0), int(img.get_height() * y1), 2):
		for x in range(0, img.get_width(), 2):
			s += img.get_pixel(x, y).get_luminance()
			n += 1
	return s / maxf(1.0, float(n))


func _rt(shadows: bool, ddgi: bool) -> void:
	var vp := get_root()
	TerraEngine.set_rt_scene(vp, shadows or ddgi)
	vp.set("raytracing_scene_cull_mask", TerraRtProxy.LAYER)
	vp.set("raytracing_scene_distance", 60000.0)
	TerraEngine.set_rt_sun_shadow(_env, _sun, shadows)
	if not shadows:
		_env.set("restir_enabled", false)
	TerraEngine.set_ddgi(_env, ddgi, 0.0, false)


func _process(_d: float) -> bool:
	_n += 1
	if _n > 60000:
		print("FAIL: timeout (phase %d)" % _phase)
		quit(1)
		return true
	match _phase:
		0:
			var g = _t.raycast_local(Vector3(SPAWN.x, 9000, SPAWN.y), Vector3.DOWN, 30000.0)
			if g == null:
				return false
			_c = g
			_rules = TerraFloraRules.load_preset("island")
			var d: Dictionary = _rules.data.duplicate(true)
			d["variants"]["trees"] = [(d["variants"]["trees"] as Array).back()]
			d["variants"]["shrubs"] = [(d["variants"]["shrubs"] as Array).back()]
			d["variants"]["herbs"]["count"] = 1
			_rules = TerraFloraRules.from_dict(d)
			_rules.id = "island"
			_find_forest()
			if not _spots.has("forest"):
				_ok(false, "нет ядра широколиственного леса")
				quit(1)
				return true
			_f = TerraForest.new()
			_t.add_child(_f)
			_f.season = StandGame.SEASONS["summer"]
			_f.wind = 0.0
			_f.flora = _rules
			_tr = _f.trees
			_tr.lod_pixels = Vector4(400.0, 140.0, 45.0, 8.0)
			_tr.shadow_dist = 200.0
			_tr.canopy_light = false
			if _f.grass:
				_f.grass.visible = false
			_look(_spots["forest"], 1.7, _yaw_to_summit(), 4.0)
			_phase = 1
		1:
			if _n % 20 == 0:
				var ready := 0
				for e in _tr._sv:
					ready += 1 if e["state"] == "ready" else 0
				print("кадр %d: idle %s, вариантов %d/%d, RT-лес %s" % [_n, _tr.is_idle(), ready, _tr._sv.size(),
					_tr.rt_forest_node.built if _tr.rt_forest_node else -1])
			# лес для лучей — когда деревья построены (llvmpipe: пересчёты на каждый готовый вариант долги)
			if _tr.is_idle() and _n > 100 and not _tr.rt_forest:
				_tr.rt_forest = true
				_res["t"] = Time.get_ticks_msec()
			if _tr.rt_forest_node != null and _tr.rt_forest_node.built > 0:
				_wait += 1
				if _wait > 3:
					print("лес для лучей: %d мс от включения" % (Time.get_ticks_msec() - int(_res["t"])))
					_check_build()
					_check_covers()
					_phase = 2
					_wait = 0
		2:
			var fw: Vector2 = _spots["forest"]
			# [имя, место, высота, наклон, RT-тени, DDGI, кадров, окно карты, м]. DDGI — окно 256 м: зондам у камеры
			# хватает, а lavapipe держит BLAS и зонды в ОЗУ (весь лес окна 1024 м с DDGI не влезает в 7 ГБ сервера)
			_jobs = [["far", fw + Vector2(0, 160), 110.0, -30.0, true, false, 40, 1024],
				["under", fw, 1.7, 8.0, false, true, 60, 256]]
			if _only != "":
				_jobs = _jobs.filter(func(j): return j[0] == _only)
			_phase = 3
		3:
			if _jobs.is_empty():
				_finish()
				return true
			var j: Array = _jobs[0]
			var on := _wait < 1000
			if _wait == 0 or _wait == 1000:
				_tr.canopy_size = int(j[7])
				_tr.rt_forest = on
				_rt(j[4], j[5])
				_look(j[1], j[2], _yaw_to_summit(), j[3])
				_wait += 1
				return false
			_wait += 1
			var k := _wait % 1000
			if k > int(j[6]) and _tr.is_idle() and (not on or (_tr.rt_forest_node != null and _tr.rt_forest_node.is_built())):
				var img := get_root().get_texture().get_image()
				var tag := "%s_%s" % [j[0], "rt" if on else "nort"]
				img.save_png(_shots.path_join("rtforest_%s.png" % tag))
				_res[tag] = _luma(img, 0.3, 1.0) if j[0] == "far" else _luma(img, 0.55, 1.0)
				print("shot ", tag, " luma %.4f" % _res[tag])
				if on:
					_wait = 1000
				else:
					_jobs.pop_front()
					_wait = 0
					_rt(false, false)
	return false


func _check_build() -> void:
	var rf := _tr.rt_forest_node
	print("RT-лес: крон %d, стволов %d, узлов %d, построение %.0f мс" % [rf.crown_count, rf.trunk_count,
		rf.get_child_count(true), rf.last_build_ms])
	_ok(rf.crown_count > 200 and rf.trunk_count > 100, "лес для лучей построен без canopy_light (крон %d, стволов %d)"
		% [rf.crown_count, rf.trunk_count])
	_ok(_tr._cmap_rect.w < 0.5, "карта полога без canopy_light — материалам не отдана")
	var only := true
	var ops := []
	for ch in rf.get_children(true):
		var mi := ch as MultiMeshInstance3D
		if mi == null:
			continue
		only = only and int(mi.get("raytracing_mode")) == 1 and mi.layers == TerraRtProxy.LAYER
		ops.append(snappedf(float(mi.get("raytracing_opacity")), 0.01))
	print("непрозрачность узлов: ", ops)
	_ok(only, "узлы — только для лучей, слой TerraRtProxy.LAYER")
	_ok(ops.has(1.0) and ops.size() >= 3, "стволы непрозрачны, кроны — по корзинам непрозрачности")
	# стволы — на деревьях ЦП-правил
	var tm: MultiMesh = null
	for ch in rf.get_children(true):
		if ch.name == "Trunks":
			tm = (ch as MultiMeshInstance3D).multimesh
	var fw: Vector2 = _spots["forest"]
	var trees := _tr.cpu_trees(Rect2(fw - Vector2(30, 30), Vector2(60, 60)), [TerraFloraRules.CANOPY, TerraFloraRules.POLE])
	var pos := []
	if tm:
		for i in tm.instance_count:
			pos.append(tm.get_instance_transform(i))
	var hit := 0
	var dg := 0.0
	var dr := 0.0
	var nr := 0
	for t in trees:
		var p: Vector2 = t["p"]
		var best: Transform3D
		var bd := INF
		for x in pos:
			var dd := Vector2((x as Transform3D).origin.x, (x as Transform3D).origin.z).distance_to(p)
			if dd < bd:
				bd = dd
				best = x
		if bd > 0.05:
			continue
		hit += 1
		var g := float(_t.world.height_at(p.x, p.y, 0, -1, false))
		var base := best.origin.y - 0.5 * best.basis.y.length()
		dg = maxf(dg, absf(base - g))
		var e: Dictionary = _tr._sv[int(t["sv"])]
		var want := float(e["trunk_r"]) * float(t["s"])
		if want >= 0.03:
			dr = maxf(dr, absf(best.basis.x.length() / want - 1.0))
			nr += 1
	print("деревья ЦП-правил (%d): со стволом рядом %d, земля ±%.2f м, радиус ±%.1f %% (%d)" % [trees.size(), hit, dg,
		dr * 100.0, nr])
	_ok(trees.size() > 5 and hit >= int(0.9 * trees.size()), "стволы на деревьях ЦП-правил (%d из %d)" % [hit, trees.size()])
	_ok(dg < 0.5, "основание ствола на земле (±%.2f м)" % dg)
	_ok(nr == 0 or dr < 0.02, "радиус ствола = радиус варианта × размер (±%.1f %%)" % (dr * 100.0))


func _check_covers() -> void:
	# FL1 / FL2 при лесе для лучей: rt_covers = 3 — небо и солнце карты полога выключены, 0 — как настроено
	_tr.rt_forest = true
	_tr.rt_covers = 3
	var k3 := _tr.canopy_k()
	_tr.rt_covers = 0
	var k0 := _tr.canopy_k()
	print("terra_canopy_k: covers 3 %s, covers 0 %s (RT-лес %s)" % [k3, k0, _tr.rt_forest_node != null and _tr.rt_forest_node.is_built()])
	_ok(k3.x == 0.0 and k3.y == 0.0 and is_equal_approx(k0.x, _tr.canopy_sky_k) and is_equal_approx(k0.y, _tr.canopy_sun),
		"FL1 / FL2 выключаются, когда лучи с лесом их заменяют")


func _finish() -> void:
	if _res.has("far_rt") and _res.has("far_nort"):
		var kf: float = _res["far_rt"] / maxf(_res["far_nort"], 1e-4)
		print("лес сверху дальше карт теней, RT-тени: с лесом для лучей / без = %.3f" % kf)
		_ok(kf < 0.95, "тени деревьев лучами дальше карт теней (%.3f)" % kf)
	if _res.has("under_rt") and _res.has("under_nort"):
		var ku: float = _res["under_rt"] / maxf(_res["under_nort"], 1e-4)
		print("под пологом, DDGI: с лесом для лучей / без = %.3f" % ku)
		_ok(ku < 0.95, "DDGI под пологом темнее с лесом для лучей (%.3f)" % ku)
	print("rt_forest_check ", "PASS" if _fails == 0 else "FAIL (%d)" % _fails)
	quit(0 if _fails == 0 else 1)
