@tool
class_name TerraWater
extends RefCounted
## WT3-WT5: общее для водоёмов (озёра, реки, лужи) - реестр, один запрос воды для всех, источник волн и материал.
## - query(pos): вода в точке (координаты сцены) - море (TerraOcean с draw_sea) и водоёмы; где их несколько -
##   верхняя поверхность. {level, depth, flow (Vector3, м/с), kind (ocean / lake / river / puddle / none),
##   preset, body}. Физика, растения, зоны берут воду отсюда.
## - wave_source: волны водоёмов - тот же банк FFT, что у моря (OceanFFT): есть TerraOcean в сцене - его каскады и
##   ветер (узел с draw_sea = false - только «погода», моря нет); нет - служебный TerraOcean без моря (hidden_source,
##   ветер default_beaufort / default_wind_from) внутри первого водоёма. Без GPU (Compatibility, headless) - вода
##   с бегущими картами нормалей (запасной путь шейдера).
## - cascade_weights: амплитуда каскадов моря для водоёма - по разгону и глубине (JONSWAP с разгоном, TMA - те же
##   формулы, что у моря: TerraOcean.fetch_hs / fetch_peak_wavelength, OceanFFT._spec_int): вес каскада - корень
##   отношения дисперсии волн водоёма в полосе каскада к дисперсии моря в ней; рябь (c3) - по ветру. Зыби нет.
## - материал: shaders/inland_water.gdshader - тот же шейдер моря (ocean_fft.gdshaderinc, вариант с толщей) в режиме
##   WATER_INLAND: меш водоёма вместо сетки до горизонта, свой уровень, веса каскадов, перенос ряби и пены течением
##   (две фазы, как карта пены W27.3), рябь дождя, мягкий урез по толщине воды.

const SHADER_PATH := "res://addons/terra_water/shaders/inland_water.gdshader"
const SHADER := preload("res://addons/terra_water/shaders/inland_water.gdshader")
const KINDS := ["none", "ocean", "lake", "river", "puddle"]

## Ветер без моря в сцене (служебный источник волн), баллы Бофорта и «откуда», °.
static var default_beaufort := 3.0
static var default_wind_from := 225.0

static var _bodies: Array = []
static var _hidden: TerraOcean = null
static var _looks := {}
static var _tex := {}


# ---------------- реестр ----------------

static func register(b: Node) -> void:
	if not _bodies.has(b):
		_bodies.append(b)


static func unregister(b: Node) -> void:
	_bodies.erase(b)


## Водоёмы в дереве (TerraWaterBody).
static func bodies() -> Array:
	var out := []
	for b in _bodies:
		if is_instance_valid(b) and (b as Node).is_inside_tree():
			out.append(b)
	return out


# ---------------- запрос ----------------

## Пустой ответ (воды нет).
static func dry() -> Dictionary:
	return {"level": -INF, "depth": 0.0, "flow": Vector3.ZERO, "kind": "none", "preset": "", "body": null}


# ---------------- WT1: карта воды ----------------

## Карта воды мира рельефа t: связать с рельефом (рендер - мокрый берег и дно, зоны, растения) и обновить, если
## водоёмы пересобрались (сборка - в потоке). Зовут водоёмы каждый кадр; null - нет рельефа.
static func update_map(t: TerraTerrain) -> TerraWaterMap:
	if t == null or t.world == null or not t.is_inside_tree():
		return null
	var m := TerraWaterMap.for_world(t.world)
	if not t.has_meta(&"terra_water_map") or t.get_meta(&"terra_water_map") != m:
		t.set_meta(&"terra_water_map", m)          # рельеф держит карту (реестр - слабые ссылки)
	if m.terrain != t:
		if m.terrain != null and is_instance_valid(m.terrain) and m.map_changed.is_connected(m.terrain.water_map_changed):
			m.map_changed.disconnect(m.terrain.water_map_changed)
		m.terrain = t
		m.map_changed.connect(t.water_map_changed)
		t.set_water_map(m.tile_shore, m.key_shore, m.shore_level)
	m.poll()
	var now := Time.get_ticks_msec()
	if now - m.last_refresh_ms > 250:
		m.last_refresh_ms = now
		var bs := []
		for b in bodies():
			if b.terrain() == t:
				bs.append(b)
		m.refresh(bs)
	return m


## Вода по карте в точке сцены pos: ответ как query или пусто (карты нет / воды нет / дно выше уровня).
static func _map_query(pos: Vector3) -> Dictionary:
	for mm in TerraWaterMap.all():
		var m: TerraWaterMap = mm
		var t = m.terrain
		if t == null or not is_instance_valid(t) or not (t as Node).is_inside_tree() or m.tiles.is_empty():
			continue
		var tt := t as TerraTerrain
		var fr := tt.global_transform
		var lp := fr.affine_inverse() * pos
		var o := Vector3(tt.origin.origin_x, tt.origin.origin_y, tt.origin.origin_z) if tt.origin != null else Vector3.ZERO
		var s := m.sample(lp.x + o.x, lp.z + o.z)
		if s.is_empty():
			continue
		var b = s["body"]
		if b == null or not is_instance_valid(b) or not (b as Node3D).visible:
			continue
		var g := tt.world.height_at(lp.x + o.x, lp.z + o.z, 0, -1, false)
		if is_nan(g):
			continue
		var d := float(s["level"]) - g
		if d <= 0.0:
			continue
		var f: Vector2 = s["flow"]
		var lv := (fr * Vector3(lp.x, float(s["level"]) - o.y, lp.z)).y
		return {"level": lv, "depth": d, "flow": fr.basis * Vector3(f.x, 0.0, f.y), "kind": b.kind(), "preset": b.preset,
			"body": b, "map": true}
	return {}


## Вода в точке pos (координаты сцены; y не важен): море и водоёмы, верхняя поверхность. Без воды - kind "none".
## WT1: водоёмы - по карте воды (TerraWaterMap), где она собрана; иначе (ещё не собрана, тесты без кадров) - каждый
## водоём сам (water_at).
static func query(pos: Vector3) -> Dictionary:
	var best := dry()
	var mq := _map_query(pos)
	if not mq.is_empty():
		best = mq
	for b in bodies() if mq.is_empty() else []:
		if not (b as Node3D).visible:
			continue
		var r: Dictionary = b.water_at(pos)
		if r.is_empty():
			continue
		if float(r["level"]) > float(best["level"]):
			best = r
	var o := TerraOcean.current()
	if o != null and o.draw_sea:
		var d := o.depth_at(pos.x, pos.z)
		if d > 0.0 and o.sea_level > float(best["level"]):
			best = {"level": o.sea_level, "depth": d, "flow": Vector3.ZERO, "kind": "ocean", "preset": o.water_preset,
				"body": o}
	return best


## Уровень воды в точке (-INF - воды нет).
static func level_at(pos: Vector3) -> float:
	return float(query(pos)["level"])


# ---------------- волны ----------------

## Рисовать ли воду (есть экран или тестовый force_visuals моря).
static func visuals_enabled() -> bool:
	return DisplayServer.get_name() != "headless" or TerraOcean.force_visuals


## Источник волн для водоёмов: море сцены (в т. ч. draw_sea = false), иначе служебный (создаётся внутри holder,
## если рисуем). null - нет (headless без моря).
static func wave_source(holder: Node = null) -> TerraOcean:
	var o := TerraOcean.current()
	if o != null:
		return o
	if _hidden != null and is_instance_valid(_hidden) and _hidden.is_inside_tree():
		return _hidden
	_hidden = null
	if holder == null or not holder.is_inside_tree() or not visuals_enabled():
		return null
	var h := TerraOcean.new()
	h.hidden_source = true
	h.draw_sea = false
	h.name = "WaveSource"
	h.beaufort = default_beaufort
	h.wind_from = default_wind_from
	h.quality = 1
	h.set_meta(&"terra_internal", true)
	holder.add_child(h, false, Node.INTERNAL_MODE_BACK)
	_hidden = h
	return h


## Ветер источника, м/с (без источника - default_beaufort).
static func wind_speed(src: TerraOcean) -> float:
	if src != null:
		return src.wind_speed()
	return 0.836 * pow(default_beaufort, 1.5)


## Значительная высота волн водоёма, м: ветер u, разгон fetch_km (JONSWAP с разгоном), средняя глубина depth (TMA,
## предел обрушения).
static func inland_hs(u: float, fetch_km: float, depth: float) -> float:
	if u <= 0.05 or fetch_km <= 0.0:
		return 0.0
	var hs := TerraOcean.fetch_hs(u, fetch_km)
	var lam := minf(5.0 + 2.4 * u, TerraOcean.fetch_peak_wavelength(u, fetch_km))
	var wp := sqrt(TerraOcean.G * TAU / lam)
	return OceanFFT.depth_limited_hs(hs, wp, 3.3, maxf(depth, 0.05))


## Веса каскадов c0..c3 FFT моря src для водоёма с разгоном fetch_km и средней глубиной depth; wind_k - укрытость
## (множитель ветра: лес, обрыв). Без источника - по ветру по умолчанию на глубокой воде.
static func cascade_weights(src: TerraOcean, fetch_km: float, depth: float, wind_k := 1.0) -> Vector4:
	var u_o := wind_speed(src)
	var u := u_o * maxf(wind_k, 0.0)
	var h_o := maxf(src.depth, 0.5) if src != null else 4000.0
	var bo := OceanFFT.band_omegas(h_o)
	# море: ветровые волны + зыбь (как OceanFFT._process)
	var v_o := Vector3.ZERO
	var hs_o: float
	var wp_o: float
	if src != null:
		hs_o = src.target_hs()
		wp_o = sqrt(TerraOcean.G * TAU / src.sea_peak_wavelength())
	else:
		hs_o = minf(0.016 * u_o * u_o, 20.0)
		wp_o = sqrt(TerraOcean.G * TAU / (5.0 + 2.4 * maxf(u_o, 0.5)))
	var a_o := OceanFFT._alpha_for(hs_o, wp_o, 3.3, bo[0], bo[3], h_o)
	var hk_o := OceanFFT.depth_key(h_o)
	for c in 3:
		v_o[c] = a_o * OceanFFT._spec_int(wp_o, 3.3, bo[c], bo[c + 1], hk_o)
	if src != null:
		var sw: Array = src.swell_params()
		var wp_sw := sqrt(TerraOcean.G * TAU / float(sw[2]))
		var hs_sw := OceanFFT.depth_limited_hs(float(sw[1]), wp_sw, 7.0, h_o)
		var a_sw := OceanFFT._alpha_for(hs_sw, wp_sw, 7.0, bo[0], bo[3], h_o)
		for c in 3:
			v_o[c] += a_sw * OceanFFT._spec_int(wp_sw, 7.0, bo[c], bo[c + 1], hk_o)
	# водоём: разгон, глубина
	var out := Vector4.ZERO
	var hs_l := inland_hs(u, fetch_km, depth)
	if hs_l > 1e-4:
		var lam := minf(5.0 + 2.4 * u, TerraOcean.fetch_peak_wavelength(u, fetch_km))
		var wp_l := sqrt(TerraOcean.G * TAU / lam)
		var hk_l := OceanFFT.depth_key(maxf(depth, 0.05))
		var a_l := OceanFFT._alpha_for(hs_l, wp_l, 3.3, bo[0], bo[3], maxf(depth, 0.05))
		for c in 3:
			var vl := a_l * OceanFFT._spec_int(wp_l, 3.3, bo[c], bo[c + 1], hk_l)
			out[c] = clampf(sqrt(vl / v_o[c]), 0.0, 2.0) if v_o[c] > 1e-12 else 0.0
	# рябь - по ветру над водой (доля Кокса-Манка, как OceanFFT.ripple_target_mss)
	var m_o := OceanFFT.ripple_target_mss(u_o)
	out.w = clampf(sqrt(OceanFFT.ripple_target_mss(u) / m_o), 0.0, 1.5) if m_o > 1e-9 else 0.0
	return out


# ---------------- вид воды ----------------

## Вид воды пресета (как TerraOcean.water_look - цвета, поглощение, рассеяние, пена): кэш по id.
static func look(preset: String) -> Dictionary:
	if _looks.has(preset):
		return _looks[preset]
	var o := TerraOcean.new()
	o.set_water_preset(preset)
	var w := o.water_look()
	var fw := o.foam_water()
	var u: Color = w["under"]
	var d := {"deep": w["deep"], "glow": w["glow"], "foam": w["foam"], "under": Vector3(u.r, u.g, u.b),
		"water_absorb": o.water_absorb(), "water_scatter_r": o.water_scatter_r(), "wext": w["wext"],
		"phys_w": float(w["phys_w"]), "absorption": o.water_absorb() + o.water_scatter(),
		"foam_water": Vector4(fw["whitecap"], fw["ramp"], fw["flake"], fw["opacity"]),
		"visibility": o.water_visibility(), "preset": o.water_preset, "look": w}
	o.free()
	_looks[preset] = d
	return d


## WT11: забыть вид пресета из кэша (свой пресет пересохранён / удалён).
static func forget_look(preset: String) -> void:
	_looks.erase(preset)


## WT9: полный вид воды пресета (TerraOcean.water_look: толща, взвесь, частицы) - подводный вид у водоёма.
static func look_full(preset: String) -> Dictionary:
	return look(preset)["look"]


## Шум и карты для материала (общие, создаются раз). Картинки шума - сразу в главном потоке (не NoiseTexture2D: она
## печётся в пуле потоков, а пул бывает занят запеканием материалов Terra - главный поток ждал её и замирал).
static func _texture(key: String) -> Texture2D:
	if _tex.has(key):
		return _tex[key]
	var t: Texture2D = null
	var n := FastNoiseLite.new()
	match key:
		"nrm":
			n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
			n.frequency = 0.03
			n.seed = 23
			n.fractal_octaves = 4
			var img := n.get_seamless_image(256, 256)
			img.convert(Image.FORMAT_RGBA8)
			img.bump_map_to_normal_map(2.0)
			img.generate_mipmaps()
			t = ImageTexture.create_from_image(img)
		"foam_noise":
			n.noise_type = FastNoiseLite.TYPE_CELLULAR
			n.cellular_return_type = FastNoiseLite.RETURN_DISTANCE2_SUB
			n.frequency = 0.02
			n.fractal_type = FastNoiseLite.FRACTAL_FBM
			n.fractal_octaves = 3
			n.seed = 99
			var img := n.get_seamless_image(256, 256, false, false, 0.1, true)
			img.generate_mipmaps()
			t = ImageTexture.create_from_image(img)
		"body":
			n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
			n.frequency = 0.012
			n.fractal_type = FastNoiseLite.FRACTAL_FBM
			n.fractal_octaves = 4
			n.seed = 131
			var img := n.get_seamless_image(256, 256, false, false, 0.1, true)
			img.generate_mipmaps()
			t = ImageTexture.create_from_image(img)
		"foam_tex":
			t = OceanSurface._load_foam_tex()
	_tex[key] = t
	return t


## Новый материал водоёма с видом пресета.
static func make_material(preset: String) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SHADER
	m.set_shader_parameter("foam_noise", _texture("foam_noise"))
	m.set_shader_parameter("foam_body_noise", _texture("body"))
	m.set_shader_parameter("inland_nrm", _texture("nrm"))
	var ft := _texture("foam_tex")
	if ft != null:
		m.set_shader_parameter("foam_tex", ft)
		m.set_shader_parameter("foam_tex_ready", true)
	m.set_shader_parameter("ssr_steps", 16)
	m.set_shader_parameter("foam_map_on", false)
	m.set_shader_parameter("land_rect", Vector4.ZERO)
	m.set_shader_parameter("storm", 0.0)
	apply_look(m, preset)
	return m


## Цвета и свет толщи пресета - в материал.
static func apply_look(m: ShaderMaterial, preset: String) -> void:
	var w := look(preset)
	m.set_shader_parameter("deep_color", w["deep"])
	m.set_shader_parameter("scatter_color", w["glow"])
	m.set_shader_parameter("foam_color", w["foam"])
	m.set_shader_parameter("under_tint", w["under"])
	m.set_shader_parameter("water_absorb", w["water_absorb"])
	m.set_shader_parameter("water_scatter_r", w["water_scatter_r"])
	m.set_shader_parameter("water_ext_w", w["wext"])
	m.set_shader_parameter("phys_w", w["phys_w"])
	m.set_shader_parameter("absorption", w["absorption"])
	m.set_shader_parameter("foam_water", w["foam_water"])


## Униформы кадра от источника волн (каскады FFT, время, ветер, свет) - в материал водоёма. Без источника - время
## по часам, ветер по умолчанию, запасные карты нормалей.
static func apply_frame(m: ShaderMaterial, src: TerraOcean) -> void:
	var fa := src != null and src.fft != null and src.fft.gpu_ready
	m.set_shader_parameter("inland_fft", fa)
	if fa:
		m.set_shader_parameter("disp_tex", src.fft.disp_texture)
		m.set_shader_parameter("deriv_tex", src.fft.deriv_texture)
		m.set_shader_parameter("tile", Vector4(OceanFFT.TILE[0], OceanFFT.TILE[1], OceanFFT.TILE[2], OceanFFT.TILE[3]))
		m.set_shader_parameter("slope_var", src.fft.slope_var)
		m.set_shader_parameter("ripple_gust", src.fft.ripple_gust)
		m.set_shader_parameter("geo_c2_chop", src.fft.geo_fine_chop)
		m.set_shader_parameter("whitecap_j", src.fft.foam_threshold)
	var t := src.render_time() if src != null else Time.get_ticks_msec() * 0.001
	m.set_shader_parameter("ocean_time", t)
	var to := deg_to_rad(default_wind_from + 180.0)
	m.set_shader_parameter("wind_dir", src.wind_dir if src != null else Vector2(sin(to), -cos(to)))
	m.set_shader_parameter("wind_speed", wind_speed(src))
	if src != null:
		m.set_shader_parameter("foam_amount", src.foam_scale)
		m.set_shader_parameter("body_gain", src.body_gain)
		m.set_shader_parameter("body_form", src.body_form)
		m.set_shader_parameter("foam_wave_k", src.foam_detail)
		if src.is_inside_tree():
			var lp := src.light_params()
			var col: Color = lp[1]
			var amb: Color = lp[2]
			m.set_shader_parameter("sun_dir", lp[0])
			m.set_shader_parameter("sun_color", col)
			m.set_shader_parameter("sss_color", col)
			m.set_shader_parameter("fx_sun_dir", lp[0])
			m.set_shader_parameter("fx_sun_col", Vector3(col.r, col.g, col.b))
			m.set_shader_parameter("fx_amb_col", Vector3(amb.r, amb.g, amb.b))
	FoamWang.poll()
	FoamWang.apply(m)
