extends SceneTree
## VP4.1: цена травы на GPU (TerraGrass, путь GPU) — луг на холмах (мир в памяти), солнце и тени как «Ультра» стенда
## (4 каскада, 1000 м, доли 0.025 / 0.09 / 0.32, смешение каскадов, мягкие тени HIGH), камера у земли.
##   xvfb-run -a -s "-screen 0 887x499x24" godot --resolution 887x499 --path . -s test/grass_cost.gd -- \
##     radius=90 views=fwd,back shots=/tmp/vp41/a [reps=2] [phases=off,noshadow,shadow,nol0,nol1,nol2] [wind=0]
##     [sdist=14] [slod=1] [sdens=1] [stems=2] [gshadow=0] [overdraw=1]
## Виды: fwd — глаза 1.7 м, солнце за спиной (тени травы — вперёд, как вид 1 замера на ПК); back — на солнце (вид 2);
## up — 20 м над лугом; views=none — только снимки. Фазы на вид (по кругу reps раз, по 7 кадров): без травы / трава без
## теней / трава с тенями / без полосы LOD N (доля полосы). Отчёт: GPU (минимум по кадрам — llvmpipe делит ЦП с
## другими; медиана) и доли (трава / тени травы против кадра без травы), вызовы и треугольники экран / тени (Godot
## считает indirect по ёмкости), растения по LOD (чтение с GPU) и работа — настоящие треугольники: видимые × 2 прохода
## (глубина, цвет) + тени × каскадов (из числа вызовов тени). Снимки (shots=): close (2 м), across (1.7 м), up (20 м),
## shadow (тень вблизи, солнце сбоку) — с тенями травы (gshadow=0 — без); wind=0 — без качания (сравнение до / после);
## overdraw=1 — ещё слои (отладка Godot «перерисовка», +(0.04, 0.08, 0.08) на слой) с травой и без: <снимок>_od / _od0.png.

var _t: TerraTerrain
var _cam: Camera3D
var _sun: DirectionalLight3D
var _f: TerraForest
var _g: TerraGrass
var _n := 0
var _c := Vector3.ZERO
var _radius := 90.0
var _shots := ""
var _views := ["fwd", "back"]
var _reps := 2
var _phases := ["off", "noshadow", "shadow"]
var _wind := 0.2                     ## wind=0 — снимки до / после без качания (сравнение)
var _slod := -1
var _stems := -1
var _sdens := -1.0
var _overdraw := false
var _gshadow := true                 ## gshadow=0 — снимки без тени травы (мера: сколько темнит тень травы)
var _sub := 0
var _sdist := -1.0
var _vp := RID()
var _queue := []                     ## [[вид, фаза]] — замеры по порядку
var _qi := -1
var _pt := 0
var _frames := []
var _res := {}                       ## "вид|фаза" → [замеры]
var _all := {}                       ## "вид|фаза" → GPU всех кадров (llvmpipe делит ЦП с другими — минимум устойчивее)
var _counts := {}                    ## вид → строка растений по LOD
var _work := {}                      ## вид → [треуг. видимых (×2 прохода: глубина + цвет), треуг. тени на каскад, групп тени × поверхностей]
var _state := "boot"
var _shot_i := 0
const YAW := 20.0                    ## курс камеры «fwd»; солнце — сзади (курс + 180°), высота 33.5° (как стенд)
const SHOTS := [["close", Vector3(0, 2.0, 0), 0.0, -12.0], ["across", Vector3(0, 1.7, 0), 0.0, -4.0],
	["up", Vector3(0, 20.0, 12.0), 0.0, -35.0], ["shadow", Vector3(0, 1.3, 0), 90.0, -38.0]]


func _init() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.split("=")
		if kv.size() == 2:
			match kv[0]:
				"radius": _radius = float(kv[1])
				"shots": _shots = kv[1]
				"views": _views = Array(kv[1].split(","))
				"reps": _reps = int(kv[1])
				"sdist": _sdist = float(kv[1])
				"phases": _phases = Array(kv[1].split(","))
				"wind": _wind = float(kv[1])
				"slod": _slod = int(kv[1])
				"sdens": _sdens = float(kv[1])
				"stems": _stems = int(kv[1])
				"overdraw": _overdraw = kv[1] == "1"
				"gshadow": _gshadow = kv[1] != "0"
	var root := Node3D.new()
	get_root().add_child(root)
	_sun = DirectionalLight3D.new()
	_sun.light_energy = 1.8
	_sun.shadow_enabled = true
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	_sun.directional_shadow_blend_splits = true
	_sun.directional_shadow_max_distance = 1000.0
	_sun.directional_shadow_split_1 = 0.025
	_sun.directional_shadow_split_2 = 0.09
	_sun.directional_shadow_split_3 = 0.32
	_sun.shadow_bias = 0.03
	_sun.shadow_normal_bias = 1.0
	_sun.shadow_blur = 1.5
	_sun.rotation_degrees = Vector3(-33.5, YAW, 0.0)    # светит вдоль взгляда «fwd» (солнце за спиной)
	root.add_child(_sun)
	RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_HIGH)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	e.sky = Sky.new()
	e.sky.sky_material = ProceduralSkyMaterial.new()
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	root.add_child(env)
	_t = TerraTerrain.new()
	_t.world = TerraWorld.create_memory({"spacing": 1.0, "levels": 6, "generator": {"type": "noise", "seed": 3,
		"continent_amp": 0.0, "mountain_amp": 0.0, "hills_amp": 8.0, "hills_freq": 0.004, "detail_amp": 0.3}})
	_t.material_quality = 1
	_t.surface_library = _light_library()
	_t.use_zones = false
	root.add_child(_t)
	_cam = Camera3D.new()
	_cam.far = 5000.0
	_cam.fov = 75.0
	root.add_child(_cam)
	_cam.make_current()
	_vp = get_root().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(_vp, true)
	_views = _views.filter(func(v): return v != "none")          # views=none — только снимки
	for r in _reps:
		for v in _views:
			for ph in _phases:
				_queue.append([v, ph])


func _look(off: Vector3, yaw: float, pitch: float) -> void:
	var p := _c + Vector3(off.x, 0.0, off.z)
	var g = _t.raycast_local(Vector3(p.x, 9000, p.z), Vector3.DOWN, 30000.0)
	if g != null:
		p = g
	_cam.global_position = p + Vector3(0, off.y, 0)
	_cam.rotation_degrees = Vector3(pitch, yaw, 0.0)


func _view(v: String) -> void:
	match v:
		"fwd": _look(Vector3(0, 1.7, 0), YAW, -4.0)
		"back": _look(Vector3(0, 1.7, 0), YAW + 180.0, -4.0)
		"up": _look(Vector3(0, 20.0, 0), YAW, -35.0)


## Фазы: off — без травы; noshadow / shadow — трава без теней / с тенями; nolN — без теней и без видимой полосы LOD N
## (доля полосы в цене).
func _phase(ph: String) -> void:
	_g.visible = ph != "off"
	_g.cast_shadows = ph == "shadow"
	_g._process(0.0)                  # раскладка групп (тень вкл / выкл) — сразу, чтобы скрыть полосу
	for g in _g._groups:
		if (g["inst"] as RID).is_valid():
			var hide: bool = ph.begins_with("nol") and not g.get("shadow", false) and int(g["lod"]) == int(ph.substr(3))
			RenderingServer.instance_set_visible(g["inst"], _g.visible and not hide)


func _sample() -> Array:
	var V := RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE
	var S := RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW
	var D := RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME
	var P := RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME
	return [RenderingServer.viewport_get_measured_render_time_gpu(_vp), RenderingServer.viewport_get_render_info(_vp, V, D),
		RenderingServer.viewport_get_render_info(_vp, V, P), RenderingServer.viewport_get_render_info(_vp, S, D),
		RenderingServer.viewport_get_render_info(_vp, S, P)]


func _process(_d: float) -> bool:
	_n += 1
	if _n > 30000:
		print("timeout")
		return true
	if _g != null:
		_g._process(0.0)
	match _state:
		"boot":
			var g = _t.raycast_local(Vector3(0, 9000, 0), Vector3.DOWN, 30000.0)
			if g == null:
				return false
			_c = g
			_f = TerraForest.new()
			_t.add_child(_f)
			_f.wind = _wind
			var z := _f.add_zone({"name": "Луг", "species": [{"id": "grass_meadow", "p": 0.75}, {"id": "sedge", "p": 0.2}],
				"min_dist": 0.45, "max_dist": 0.9, "carpet": true, "age": [0.6, 1.0], "vitality": [0.7, 1.0], "variants": 3,
				"seed": 5})
			z.paint(_c.x, _c.z, 300.0, true)
			_g = _f.grass
			_g.set_process(false)
			_g.mode = 2
			_g.radius = _radius
			_g.near = minf(14.0, _radius * 0.25)          # как стенд (GPU)
			_g.mid = minf(28.0, _radius * 0.55)
			_g.cast_shadows = true
			if _sdist > 0.0 and "shadow_dist" in _g:
				_g.set("shadow_dist", _sdist)
			if _slod >= 0 and "shadow_lod" in _g:
				_g.set("shadow_lod", _slod)
			if _sdens > 0.0 and "shadow_density" in _g:
				_g.set("shadow_density", _sdens)
			if _stems >= 0 and "stems_lod" in _g:
				_g.set("stems_lod", _stems)
			_view("fwd")
			_state = "warm"
			_pt = _n
		"warm":
			if _n - _pt > 45 and _g.gpu_runs > 0:
				_state = "measure"
				_qi = -1
				_next()
		"measure":
			if _n - _pt > 8:
				_frames.append(_sample())
			if _frames.size() >= 7:
				var key := "%s|%s" % _queue[_qi]
				if not _res.has(key):
					_res[key] = []
				_res[key].append(_med(_frames))
				for f in _frames:
					_all[key] = _all.get(key, []) + [float(f[0])]
				if _queue[_qi][1] == "shadow" and not _counts.has(_queue[_qi][0]):
					_counts[_queue[_qi][0]] = _lod_counts(_queue[_qi][0])
				_next()
		"shots":
			if _n == _pt + 1 and _sub == 0:
				var s: Array = SHOTS[_shot_i]
				_look(s[1], YAW + float(s[2]), s[3])
				_g.gpu_refresh()
			if _n - _pt > (10 if _sub == 0 else 4):
				var path := "%s_%s%s.png" % [_shots, SHOTS[_shot_i][0], ["", "_od", "_od0"][_sub]]
				get_root().get_texture().get_image().save_png(path)
				print("shot ", path)
				_pt = _n
				# overdraw=1: тот же вид — слои (отладка Godot «перерисовка») с травой и без неё
				if _overdraw and _sub < 2:
					_sub += 1
					RenderingServer.viewport_set_debug_draw(_vp, RenderingServer.VIEWPORT_DEBUG_DRAW_OVERDRAW)
					_g.visible = _sub == 1
					return false
				_sub = 0
				RenderingServer.viewport_set_debug_draw(_vp, RenderingServer.VIEWPORT_DEBUG_DRAW_DISABLED)
				_g.visible = true
				_shot_i += 1
				if _shot_i >= SHOTS.size():
					_report()
					return true
	return false


func _next() -> void:
	_qi += 1
	_frames = []
	_pt = _n
	if _qi >= _queue.size():
		_phase("shadow" if _gshadow else "noshadow")
		if _shots != "":
			_state = "shots"
			_shot_i = 0
		else:
			_report()
			quit()
		return
	_view(_queue[_qi][0])
	_phase(_queue[_qi][1])
	_g.gpu_refresh()


func _med(fr: Array) -> Array:
	var out := []
	for k in fr[0].size():
		var v := []
		for f in fr:
			v.append(float(f[k]))
		v.sort()
		out.append(v[v.size() / 2])
	return out


## Растения по LOD (и группам «только тень», если есть) — чтение с GPU; работа: настоящие треугольники.
func _lod_counts(v: String) -> String:
	var d := _g.debug_read(false)
	var by := {}
	var has_sh := false
	for gr in d["groups"]:
		has_sh = has_sh or gr.get("shadow", false)
	var tv := 0
	var ts := 0
	var ns := 0
	for i in d["groups"].size():
		var gr: Dictionary = d["groups"][i]
		var k := "L%s%s" % [gr["lod"], "s" if gr.get("shadow", false) else ""]
		by[k] = int(by.get(k, 0)) + int(gr["count"])
		var tris := int(gr["count"]) * _tris(_g._groups[i]["mesh"])
		var casts: bool = gr.get("shadow", false) if has_sh else int(gr["lod"]) == 0
		if not gr.get("shadow", false):
			tv += tris
		if casts:
			ts += tris
			if int(gr["cap"]) > 0:
				ns += int(_g._groups[i].get("surfaces", 0))
	_work[v] = [tv, ts, ns]
	var keys := by.keys()
	keys.sort()
	var s := "всего %d:" % d["total"]
	for k in keys:
		s += " %s %d" % [k, by[k]]
	return s


func _report() -> void:
	print("=== VP4.1 цена травы: радиус %.0f, near %.0f, mid %.0f%s, %s ===" % [_radius, _g.near, _g.mid,
		(", тень травы до %.0f м, LOD тени %d" % [float(_g.get("shadow_dist")), int(_g.get("shadow_lod"))]) \
			if "shadow_dist" in _g else "", str(get_root().size)])
	for v in _views:
		var gp := {}
		var line := {}
		for ph in _phases:
			var arr: Array = _res.get("%s|%s" % [v, ph], [])
			if arr.is_empty():
				continue
			var gs: Array = _all["%s|%s" % [v, ph]].duplicate()
			gs.sort()
			gp[ph] = gs[0]
			var a0: Array = arr[0]
			line[ph] = "GPU мин %7.1f мс, медиана %7.1f (кадров %d) · вызовы %d / %d · треуг. %.2fM / %.2fM" % [gp[ph],
				gs[gs.size() / 2], gs.size(), a0[1], a0[3], a0[2] / 1e6, a0[4] / 1e6]
		print("вид %s — растения %s" % [v, _counts.get(v, "?")])
		if _work.has(v) and line.has("noshadow") and line.has("shadow"):
			var w: Array = _work[v]
			var dcs := float(_res["%s|shadow" % v][0][3] - _res["%s|noshadow" % v][0][3])
			var cas := dcs / maxf(1.0, float(w[2]))
			print("  работа: видимые %.2fM треуг. × 2 прохода; тень %.2fM треуг. × каскадов %.2f (вызовов тени травы %d) = %.2fM; всего %.2fM" % [
				w[0] / 1e6, w[1] / 1e6, cas, dcs, w[1] * cas / 1e6, (2.0 * w[0] + w[1] * cas) / 1e6])
		for ph in line:
			print("  %-9s %s" % [ph, line[ph]])
		for ph in gp:
			if ph.begins_with("nol") and gp.has("noshadow") and gp.has("off"):
				print("  полоса LOD %s: %.0f %% цены травы без теней" % [ph.substr(3), (gp["noshadow"] - gp[ph]) / maxf(1e-3,
					gp["noshadow"] - gp["off"]) * 100.0])
		if gp.has("off") and gp.has("noshadow") and gp.has("shadow"):
			var o: float = gp["off"]
			print("  доли от кадра без травы (по минимуму): трава без теней +%.0f %%, с тенями +%.0f %% (тени травы +%.0f %%)" % [
				(gp["noshadow"] - o) / o * 100.0, (gp["shadow"] - o) / o * 100.0, (gp["shadow"] - gp["noshadow"]) / o * 100.0])


func _tris(m: Mesh) -> int:
	if m == null:
		return 0
	var n := 0
	for s in m.get_surface_count():
		var a := m.surface_get_arrays(s)
		var idx = a[Mesh.ARRAY_INDEX]
		n += (idx.size() if idx != null else (a[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()) / 3
	return n


static func _light_library() -> TerraSurfaceLibrary:
	var lib := TerraSurfaceLibrary.default_library()
	lib.auto_details = false
	lib.micro_size = 256
	lib.wang_size = 2048
	for s in lib.surfaces:
		s.use_preset_material = false
	return lib
