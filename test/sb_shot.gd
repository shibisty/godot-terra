extends SceneTree
## SB1: кадры прибоя на пробном берегу (test/sb_beach.gd: пляж, бухта, мыс; без мира TerraWorld).
## xvfb-run -a -s "-screen 0 960x540x24" godot --resolution 960x540 --path . -s test/sb_shot.gd --
##   out.png вид [время_с] [кадры: шаг_с,число] [отладка 0/1/2]
## вид: beach - с пляжа вдоль берега, bay - на бухту с мыса, top - сверху (бухта, пляж, мыс), head - у мыса.
## время - момент первого кадра (время моря, с); кадры - ещё снимки через шаг (out_0.png, out_1.png ...).
## Зыбь 1.5 м, 10 с, под 25 градусов к нормали берега; ветер 3 балла. Прогрев - 4x (карта пены копится).

const Beach := preload("res://test/sb_beach.gd")

var _out := ""
var _view := "beach"
var _t0 := 60.0
var _step := 0.0
var _count := 1
var _dbg := 0
var _ocean: TerraOcean
var _cam: Camera3D
var _frames := 0
var _shot := 0
var _ready_frame := -1
var _tube_set := false
var _tg := 0


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_out = a[0] if a.size() > 0 else "/tmp/sb.png"
	_view = a[1] if a.size() > 1 else "beach"
	_t0 = float(a[2]) if a.size() > 2 else 60.0
	if a.size() > 3:
		var pr: PackedStringArray = a[3].split(",")
		_step = float(pr[0])
		_count = int(pr[1])
	_dbg = int(a[4]) if a.size() > 4 else 0
	var root3 := Node3D.new()
	get_root().add_child(root3)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.22, 0.42, 0.72)
	sm.sky_horizon_color = Color(0.62, 0.72, 0.82)
	sm.ground_horizon_color = Color(0.62, 0.72, 0.82)
	sm.ground_bottom_color = Color(0.2, 0.25, 0.3)
	sky.sky_material = sm
	e.background_mode = Environment.BG_SKY
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	root3.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.3
	sun.light_color = Color(1.0, 0.95, 0.86)
	sun.rotation_degrees = Vector3(-35.0, 160.0, 0.0)
	root3.add_child(sun)
	_cam = Camera3D.new()
	_cam.far = 20000.0
	_cam.fov = 60.0
	root3.add_child(_cam)
	_cam.make_current()
	# SB4.2: настоящий берег Фудзи (SB_PATCH=путь к patch.bin из test/_fuji_profile.gd): камера на урезе, смотрит в море
	var pd := Vector2(0.0, -1.0)
	if OS.get_environment("SB_PATCH") != "":
		if Beach.load_patch(OS.get_environment("SB_PATCH")):
			pd = Beach.patch_dir
			print("patch n ", Beach.patch_n, " dir ", pd)
	match _view:
		"shore":
			var hh := float(OS.get_environment("SB_CAMH")) if OS.get_environment("SB_CAMH") != "" else 1.7
			var back := float(OS.get_environment("SB_BACK")) if OS.get_environment("SB_BACK") != "" else 0.0
			var c := -pd * back
			_cam.position = Vector3(c.x, Beach.height(c.x, c.y) + hh, c.y)
			_look(Vector3(pd.x * 300.0, 0.0, pd.y * 300.0))
		"shore_top":
			# как surf_bench.gd «top»: 60 м над урезом, вниз вдоль берега
			var side := Vector2(-pd.y, pd.x)
			_cam.position = Vector3(0.0, maxf(Beach.height(0.0, 0.0), 0.0) + 60.0, 0.0)
			_look(Vector3(side.x * 150.0 + pd.x * 60.0, 0.0, side.y * 150.0 + pd.y * 60.0))
		"shore_side":
			var side := Vector2(-pd.y, pd.x)
			var c := -pd * 6.0 + side * 40.0
			_cam.position = Vector3(c.x, maxf(Beach.height(c.x, c.y), 0.0) + 2.5, c.y)
			_look(Vector3(pd.x * 120.0 - side.x * 20.0, 0.0, pd.y * 120.0 - side.y * 20.0))
		"bay":
			_cam.position = Vector3(Beach.HEAD_X - 120.0, 45.0, -40.0)
			_look(Vector3(Beach.BAY_X + 40.0, 0.0, 60.0))
		"top":
			_cam.position = Vector3(40.0, 330.0, -300.0)
			_look(Vector3(40.0, 0.0, 10.0))
		"low":
			_cam.position = Vector3(10.0, 3.0, 8.0)
			_look(Vector3(-70.0, 0.0, -45.0))
		"lowo":
			_cam.position = Vector3(0.0, 4.0, 10.0)
			_look(Vector3(25.0, 0.0, -70.0))
		"topc":
			_cam.position = Vector3(0.0, 60.0, -10.0)
			_look(Vector3(0.0, 0.0, -25.0))
		"tube":
			_cam.position = Vector3(Beach.HEAD_X - 200.0, 3.0, -60.0)
			_look(Vector3(Beach.HEAD_X - 160.0, 0.0, -100.0))
		"head":
			_cam.position = Vector3(Beach.HEAD_X - 220.0, 7.0, 20.0)
			_look(Vector3(Beach.HEAD_X + 40.0, 0.0, -160.0))
		_:
			_cam.position = Vector3(80.0, 6.0, 30.0)
			_look(Vector3(-160.0, 0.0, -110.0))
	root3.add_child(_land_mesh(Vector2(_cam.position.x, _cam.position.z), 3200.0, 5.0))
	_ocean = TerraOcean.new()
	_ocean.beaufort = float(OS.get_environment("SB_BF")) if OS.get_environment("SB_BF") != "" else 3.0   # SB1.2: шторм
	if OS.get_environment("SB_WIND") != "":
		_ocean.beaufort = TerraOcean.beaufort_for_speed(float(OS.get_environment("SB_WIND")))   # SB4.2: как панель F2, м/с
	_ocean.wind_from = 200.0
	_ocean.quality = int(OS.get_environment("QUALITY")) if OS.get_environment("QUALITY") != "" else 2   # SB4.3: как на ПК - 3
	_ocean.water_preset = "atlantic"
	_ocean.sea_floor_mode = 0          # дно до горизонта - выкл (под xvfb рисовалось поверх суши пробного берега)
	Beach.attach(_ocean, Beach.depth_map())
	if OS.get_environment("SB_NOSURF") != "":
		_ocean.surf_on = false
	root3.add_child(_ocean)
	if OS.get_environment("SB_PATCH") != "":
		_ocean.wind_from = rad_to_deg(atan2(-pd.x, pd.y)) + 180.0     # ветер с моря на берег (как set_wind_from)
	_ocean.swell_boost = 1.5
	_ocean.swell_lam = 156.0
	_ocean.swell_boost_dir = Vector2(0.42, 0.9).normalized()
	Engine.max_physics_steps_per_frame = 16
	Engine.time_scale = 4.0


func _look(target: Vector3) -> void:
	_cam.basis = Basis.looking_at(target - _cam.position, Vector3.UP)


func _land_mesh(c: Vector2, size: float, step: float) -> MeshInstance3D:
	var n := int(size / step) + 1
	var x0 := snappedf(c.x - size * 0.5, step)
	var z0 := snappedf(c.y - size * 0.5, step)
	var verts := PackedVector3Array()
	var cols := PackedColorArray()
	verts.resize(n * n)
	cols.resize(n * n)
	for j in n:
		for i in n:
			var x := x0 + i * step
			var z := z0 + j * step
			var h := Beach.height(x, z)
			var col := Color(0.46, 0.4, 0.28).lerp(Color(0.3, 0.4, 0.2), smoothstep(2.5, 7.0, h))
			col = col.lerp(Color(0.38, 0.33, 0.23), smoothstep(-0.5, -3.0, h))
			verts[j * n + i] = Vector3(x, h, z)
			cols[j * n + i] = col
	var idx := PackedInt32Array()
	idx.resize((n - 1) * (n - 1) * 6)
	var k := 0
	for j in n - 1:
		for i in n - 1:
			var a := j * n + i
			idx[k] = a; idx[k + 1] = a + 1; idx[k + 2] = a + n + 1
			idx[k + 3] = a; idx[k + 4] = a + n + 1; idx[k + 5] = a + n
			k += 6
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_INDEX] = idx
	var st := SurfaceTool.new()
	st.create_from_arrays(arr)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.95
	mi.material_override = m
	return mi


func _process(_d: float) -> bool:
	_frames += 1
	var sz = _ocean.surf_zone
	var ok: bool = (_ocean.fft_active() or not _ocean.use_fft) and FoamWang.ready and (not _ocean.surf_on or (sz != null and sz.section_count > 0))
	if sz != null and "debug_phase" in sz:
		sz.debug_phase = _dbg
	if OS.get_environment("SB_GRID") != "" and _ocean.surface != null:
		_ocean.surface.grid_debug = int(OS.get_environment("SB_GRID"))     # SB3m: 2 - каркас сетки и полосы
	if OS.get_environment("SB_NOFRESH") != "" and _ocean.surface != null:
		for mm in _ocean.surface.materials():
			if mm:
				mm.set_shader_parameter("surf_fresh_dbg", 0.0)
	if OS.get_environment("SB_SURFFINE") != "" and _ocean.surface != null:
		for mm in _ocean.surface.materials():
			if mm:
				mm.set_shader_parameter("surf_fine", float(OS.get_environment("SB_SURFFINE")))   # SB5m: 0 - без бугров/рваности
	if OS.get_environment("SB_NOSURFFOAM") != "" and _ocean.foam_map != null:
		_ocean.foam_map.surf_foam = 0.0
	if OS.get_environment("SB_NOSTRIP") != "" and _ocean.surf_strip != null:
		_ocean.surf_strip.set_quality(0)
	# SB5m.4: SB_TOGGLE="near,spray,surf" - на 200-м кадре выключить и на 230-м включить обратно (бенч ПК 06.11 18:00:
	# после режимов nonear/nospray в кадрах пропала вся пена и барашки)
	var tgt0 := _t0 + _shot * _step
	if OS.get_environment("SB_TOGGLE") != "" and ok and ((_tg == 0 and _ocean.time >= tgt0 - 20.0) or (_tg == 1 and _ocean.time >= tgt0 - 15.0)):
		var on := _tg == 1
		_tg += 1
		for tg in OS.get_environment("SB_TOGGLE").split(","):
			match tg.strip_edges():
				"near":
					_ocean.near_waves = on
				"spray":
					_ocean.spray = on
				"surf":
					_ocean.surf_on = on
		print("toggle ", OS.get_environment("SB_TOGGLE"), " -> ", on, " foam ", _ocean.foam_map.active() if _ocean.foam_map else null)
	if _frames % 30 == 0:
		print("frame %d t %.1f ok %s sections %d" % [_frames, _ocean.time, ok, sz.section_count if sz else -1])
	if _frames > 3000:
		quit()
		return true
	if not ok:
		return false
	if _view == "tube" and not _tube_set:
		# SB4: камера у ныряющего среза: к берегу от линии, смотрит вдоль гребня (труба сбоку)
		_tube_set = true
		var best := -1
		var bd := INF
		for i in sz.section_count:
			var b: int = i * 24
			if sz.sections[b + 7] >= 0.0 and sz.sections[b + 16] < 0.5 and sz.sections[b + 14] > 0.9:
				var d: float = Vector2(sz.sections[b], sz.sections[b + 1]).distance_to(Vector2(_cam.position.x, _cam.position.z))
				if d < bd:
					bd = d
					best = i
		if best >= 0:
			var b2 := best * 24
			var p := Vector2(sz.sections[b2], sz.sections[b2 + 1])
			var sh := Vector2(sz.sections[b2 + 2], sz.sections[b2 + 3]).normalized()
			var al := Vector2(sz.sections[b2 + 4], sz.sections[b2 + 5]).normalized()
			var tf := float(OS.get_environment("SB_TUBE")) if OS.get_environment("SB_TUBE") != "" else 1.0
			var c := p + sh * (6.0 * tf) - al * (22.0 * tf)
			_cam.position = Vector3(c.x, 1.6, c.y)
			_look(Vector3(p.x + al.x * 8.0 - sh.x * 2.0, 0.8, p.y + al.y * 8.0 - sh.y * 2.0))
			print("tube section %d hb %.2f" % [best, sz.sections[b2 + 12]])
		return false
	var tgt := _t0 + _shot * _step
	# к цели - медленнее (кадр точнее)
	Engine.time_scale = 4.0 if _ocean.time < tgt - 6.0 else 1.0
	if _ocean.time < tgt:
		return false
	var img := get_root().get_texture().get_image()
	var path := _out if _count <= 1 else _out.get_basename() + "_%d.png" % _shot
	img.save_png(path)
	print("shot %s t %.2f sections %d Hb %.2f db %.2f phase_ms %.1f line_ms %.1f hs %.1f lam %.0f" % [path, _ocean.time, sz.section_count if sz else -1,
		sz.height_b if sz else 0.0, sz.depth_b if sz else 0.0, float(sz.get("phase_ms")) if sz and "phase_ms" in sz else -1.0,
		float(sz.get("line_ms")) if sz and "line_ms" in sz else -1.0, _ocean.significant_height(), _ocean.sea_peak_wavelength()])
	for sy in (sz.systems if sz else []):
		print("sys h0 %.2f t %.1f hb %.2f db %.2f n %d chaos %.2f" % [sy["h0"], sy["t"], sy["hb"], sy["db"], sy["n"], sy["chaos"]])
	var xs := []
	for s in range(0, sz.section_count if sz else 0, maxi((sz.section_count if sz else 0) / 6, 1)):
		xs.append("%d:%.0f/%.0f" % [s, sz.sections[s * 24 + 18], sz.sections[s * 24 + 19]])
	print("xsh/front ", xs)
	if OS.get_environment("SB_SECDUMP") != "" and sz != null:
		# SB5m: все срезы (STRIDE чисел) в CSV - фаза, Kr, H_b, d_b вдоль линии (ступени и «гребёнка» вдоль гребня)
		var f := FileAccess.open(path.get_basename() + "_sec.csv", FileAccess.WRITE)
		f.store_line("s,px,pz,shx,shz,ax,az,link,rec,wx,wz,k0,T,hb,db,edge,slope,chaos,sys,xsh,front,ph,kr,pwx,pwz")
		for s in sz.section_count:
			var row := PackedStringArray([str(s)])
			for k in SurfZone.STRIDE:
				row.append("%.5f" % sz.sections[s * SurfZone.STRIDE + k])
			f.store_line(",".join(row))
		f.close()
		var fm := FileAccess.open(path.get_basename() + "_map.f32", FileAccess.WRITE)
		fm.store_buffer(sz.map.to_byte_array())
		fm.close()
		print("secdump ", sz.section_count, " ", path.get_basename() + "_sec.csv map ", sz.map_rect, " cam ", _cam.global_position)
	if OS.get_environment("SB_FOAMDUMP") != "" and _ocean.foam_map != null:
		# SB3: карта пены уровни 0, 1 (r - покрытие, g - свежая) картинкой
		var fm = _ocean.foam_map
		var fpp: Dictionary = sz.foam_params()
		print("foam_params ", fpp.keys(), " land ", _ocean.land_rect(), " rids ", fpp.get("rids", []))
		for r in fpp.get("rids", []):
			print("valid ", RenderingServer.get_rendering_device().texture_is_valid(r))
		var rd := RenderingServer.get_rendering_device()
		for lv in 2:
			var by := rd.texture_get_data(fm._map, lv)
			var im := Image.create_from_data(fm.n, fm.n, false, Image.FORMAT_RGBAH, by)
			im.convert(Image.FORMAT_RGB8)
			im.save_png(path.get_basename() + "_foam%d.png" % lv)
		var by2 := rd.texture_get_data(fm._flow, 0)
		var imf := Image.create_from_data(fm.n, fm.n, false, Image.FORMAT_RGH, by2)
		var out := Image.create(fm.n, fm.n, false, Image.FORMAT_RGB8)
		for y in fm.n:
			for x in fm.n:
				var c := imf.get_pixel(x, y)
				out.set_pixel(x, y, Color(0.5 + c.r * 0.125, 0.5 + c.g * 0.125, 0.5))
		out.save_png(path.get_basename() + "_flow0.png")
	if OS.get_environment("SB_PROFILE") != "":
		# SB4.2: Hs по дальности от уреза (CPU get_height, 4 x СКО по 48 точкам вдоль берега x 3 момента)
		var pdd := Beach.patch_dir if Beach.patch_n > 0 else Vector2(0.0, -1.0)
		var side := Vector2(-pdd.y, pdd.x)
		var rows := []
		for dd in [30, 60, 100, 150, 250, 400, 600, 900, 1400, 1900]:
			var acc := 0.0
			var n := 0
			for k in 48:
				for tt in 3:
					var q := pdd * float(dd) + side * (k - 24) * 6.0
					var h: float = _ocean.get_height(q.x + tt * 7.0, q.y + tt * 5.0)
					acc += h * h
					n += 1
			rows.append("%d:%.1f(h%.0f)" % [dd, 4.0 * sqrt(acc / n), -Beach.height(pdd.x * dd, pdd.y * dd)])
		print("hs_profile ", " ".join(rows))
	if OS.get_environment("SB_FFTDUMP") != "" and _ocean.fft != null:
		# SB4.2: размах смещений FFT по каскадам (чтение текстуры смещений с GPU): 4 x СКО высоты
		var rd := RenderingServer.get_rendering_device()
		var rows := []
		for lv in 3:
			var by := rd.texture_get_data(_ocean.fft._disp, lv)
			var fl := by.to_float32_array() if by.size() % 4 == 0 and OS.get_environment("SB_FFT32") != "" else PackedFloat32Array()
			var im := Image.create_from_data(256, 256, false, Image.FORMAT_RGBAH, by.slice(0, 256 * 256 * 8)) if by.size() >= 256 * 256 * 8 else null
			if im == null:
				rows.append("%d:bytes %d" % [lv, by.size()])
				continue
			var acc := 0.0
			var mx := 0.0
			for y in range(0, 256, 4):
				for x in range(0, 256, 4):
					var v := im.get_pixel(x, y).g
					acc += v * v
					mx = maxf(mx, absf(v))
			rows.append("%d:hs %.2f max %.2f" % [lv, 4.0 * sqrt(acc / 4096.0), mx])
		print("fft_disp ", " ".join(rows), " tiles ", OceanFFT.TILE)
	var sst = _ocean.surf_strip if "surf_strip" in _ocean else null
	if sst != null:
		print("strip vis %s cover %s n %dx%d" % [sst.visible, sst.cover(), sst.nc, sst.nr])
	_shot += 1
	if _shot >= _count:
		return true
	return false
