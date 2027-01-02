@tool
class_name OceanSurface
extends MeshInstance3D
## Сетка моря до горизонта - W8: кольца вокруг камеры по размеру клетки на экране (OceanGrid: один статический меш,
## место вершин, схлопывание и геоморф - в вершинном шейдере, ocean_grid.gdshaderinc). Плотность - по пресету
## качества (set_grid_quality). Узел стоит на месте (сдвиг шагами NODE_SNAP), камера и решётки - униформами;
## параметры волн каждый кадр уходят в шейдер.
## Terra: узел - внутренний ребёнок TerraOcean (top_level: море выровнено по миру, не по узлу-владельцу); судно
## (сухие объёмы, пена у борта), ближняя сетка, волновые частицы и прибой - крючки (near, waves, surf), порт позже.

const PRIORITY := -3                  ## море рисуется раньше прочего прозрачного: язык волны, брызги - поверх него

## Сетка (OceanGrid.make без массивов): quality, px, s_min, c, widths, verts, tris.
var grid: Dictionary = {}
## W8, отладка (WeatherSim, клавиша I): 0 - выкл, 1 - уровни цветом, 2 - каркас, 3 - оба.
var grid_debug := 0:
	set(v):
		grid_debug = clampi(v, 0, 3)
		for mm in [_mat_f, _mat_fc]:
			if mm:
				mm.set_shader_parameter("grid_debug", grid_debug)

## Terra: море-владелец (TerraOcean) - вместо автозагрузки Ocean.
var ocean: TerraOcean
## Пресет плотности сетки (OceanGrid.QUALITY) до входа в дерево - меш строится один раз.
var quality := 2
var sun: DirectionalLight3D
var near = null                 ## вода у корпуса (NearWater, W21 - крючок; порт - следующий шаг)
var foam: FoamMap               ## W21: мировая карта пены (окна вокруг камеры)
var waves = null                ## W21-2: волновые частицы (WaveParticles - крючок)
var surf = null                 ## этап 2 обрушения: прибой (SurfZone - крючок)
var crest_refine := false       ## W29: вершины сетки едут к гребням (настройка «Crest refinement»)

var _mat: ShaderMaterial
var _mat_g: ShaderMaterial
var _mat_f: ShaderMaterial
var _mat_fc: ShaderMaterial
## Толща воды (вариант FFT-шейдера ocean_fft_clear): без своей сборки E4 - прозрачный проход, только когда не
## смотрим сквозь стёкла мостика; с E4 (TerraWaterFeatures.opaque_late) - поздний непрозрачный проход, везде (main.gd).
var clear_water := false
## SB5m.5: края пены, порогов и предел мелочи воды - во сколько раз шире пикселя (шейдер water_aa). Замер ПК 07.11
## (FSR 3.1, 0.58, море стоит, смена яркости моря за кадр): 1 - 9.4, 2 - 8.0, 3.5 - 6.2; без резкости CAS - 5.3, масштаб
## 0.77 - 4.5; второй прогон: 2.7 - только -15% (8.98 -> 7.67), без CAS -38%. По масштабу 3D: 1 на родном,
## 1 + 3.5 (1 / масштаб - 1) ниже (0.58 - 3.5, 0.77 - 2.05). aa_override > 0 -
## своё значение (бенч).
var aa_override := -1.0


func water_aa() -> float:
	if aa_override > 0.0:
		return aa_override
	var vp := get_viewport()
	var sc := vp.scaling_3d_scale if vp != null else 1.0
	return clampf(1.0 + 3.5 * (1.0 / clampf(sc, 0.25, 1.0) - 1.0), 1.0, 4.0)


func _ready() -> void:
	top_level = true
	set_grid_quality(quality)
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	custom_aabb = AABB(Vector3(-OceanGrid.SKIRT_FAR, -300, -OceanGrid.SKIRT_FAR), Vector3(2.0 * OceanGrid.SKIRT_FAR, 600, 2.0 * OceanGrid.SKIRT_FAR))
	var na := _make_noise_normal(512, 0.012, 7, 3.0)
	var nb := _make_noise_normal(256, 0.03, 23, 2.0)
	var fn := _make_foam_noise(512)
	var fb := make_body_noise(256)
	var ft := _load_foam_tex()
	for path in ["res://addons/terra_water/shaders/ocean.gdshader", "res://addons/terra_water/shaders/ocean_fft.gdshader", "res://addons/terra_water/shaders/ocean_fft_clear.gdshader"]:
		var m := ShaderMaterial.new()
		m.shader = load(path)
		m.render_priority = PRIORITY
		if path == "res://addons/terra_water/shaders/ocean.gdshader":
			# бегущие карты нормалей - только у запасного Герстнера (без GPU/FFT); у FFT рябь - каскад c3 (W23)
			m.set_shader_parameter("detail_normal_a", na)
			m.set_shader_parameter("detail_normal_b", nb)
		m.set_shader_parameter("foam_noise", fn)
		m.set_shader_parameter("foam_body_noise", fb)
		if ft:
			m.set_shader_parameter("foam_tex", ft)
			m.set_shader_parameter("foam_tex_ready", true)
		if _mat_g == null:
			_mat_g = m
		elif _mat_f == null:
			_mat_f = m
		else:
			_mat_fc = m
	_mat = _mat_g
	material_override = _mat


func _make_noise_normal(size: int, freq: float, seed_value: int, bump: float) -> NoiseTexture2D:
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = freq
	n.seed = seed_value
	n.fractal_octaves = 4
	var t := NoiseTexture2D.new()
	t.width = size
	t.height = size
	t.seamless = true
	t.as_normal_map = true
	t.bump_strength = bump
	t.generate_mipmaps = true
	t.noise = n
	return t


## W11: карты порогов пены (tools/ocean/make_foam.py -> data/ocean/foam.bin, RGBA8 с мипами).
static var _foam_tex: ImageTexture


## Карта порогов пены - и земле под накатом (TerraShoreLink).
static func foam_texture() -> ImageTexture:
	return _load_foam_tex()


static func _load_foam_tex() -> ImageTexture:
	if _foam_tex:
		return _foam_tex
	var f := FileAccess.open("res://addons/terra_water/data/ocean/foam.bin", FileAccess.READ)
	if f == null or f.get_buffer(4).get_string_from_ascii() != "FOAM":
		push_warning("OceanSurface: нет data/ocean/foam.bin - пена без текстуры")
		return null
	var n := f.get_32()
	var img := Image.create_from_data(n, n, false, Image.FORMAT_RGBA8, f.get_buffer(n * n * 4))
	img.generate_mipmaps()
	_foam_tex = ImageTexture.create_from_image(img)
	return _foam_tex


## W30 (правка 31.10): «тело» пены - плавная толщина в мировых координатах: гладкий шум (симплекс, fBm 4 октавы,
## бесшовный; ячеистый foam_noise давал синтетический рисунок)
static func make_body_noise(size: int) -> NoiseTexture2D:
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = 0.012
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = 4
	n.seed = 131
	var t := NoiseTexture2D.new()
	t.width = size
	t.height = size
	t.seamless = true
	t.normalize = true
	t.generate_mipmaps = true
	t.noise = n
	return t


func _make_foam_noise(size: int) -> NoiseTexture2D:
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_CELLULAR
	n.cellular_return_type = FastNoiseLite.RETURN_DISTANCE2_SUB
	n.frequency = 0.02
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = 3
	n.seed = 99
	var t := NoiseTexture2D.new()
	t.width = size
	t.height = size
	t.seamless = true
	t.normalize = true
	t.generate_mipmaps = true
	t.noise = n
	return t


## W8: плотность сетки по пресету качества (Low..Ultra, OceanGrid.QUALITY): меш строится заново (~0.1-0.5 с,
## при смене пресета), вершин: Low ~146 тыс., Medium ~277 тыс., High ~427 тыс., Ultra ~655 тыс.
func set_grid_quality(q: int) -> void:
	q = clampi(q, 0, 3)
	if not grid.is_empty() and int(grid["quality"]) == q:
		return
	var t0 := Time.get_ticks_usec()
	var g := OceanGrid.make(q)
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, g["arrays"])
	g.erase("arrays")
	mesh = am
	grid = g
	build_ms = (Time.get_ticks_usec() - t0) * 0.001


var build_ms := 0.0     ## время последней сборки меша, мс


## Terra: свет для шейдера (в Mariner - глобальные униформы fx_sun_dir, fx_sun_col, fx_amb_col, fx_sun_radius и узел
## солнца): во все варианты материала.
func set_light(dir: Vector3, col: Color, sss: Color, amb: Color, radius: float) -> void:
	for mm in [_mat_g, _mat_f, _mat_fc]:
		if mm == null:
			continue
		mm.set_shader_parameter("sun_dir", dir)
		mm.set_shader_parameter("sun_color", col)
		mm.set_shader_parameter("sss_color", sss)
		mm.set_shader_parameter("fx_sun_dir", dir)
		mm.set_shader_parameter("fx_sun_col", Vector3(col.r, col.g, col.b))
		mm.set_shader_parameter("fx_amb_col", Vector3(amb.r, amb.g, amb.b))
		mm.set_shader_parameter("fx_sun_radius", radius)


## Текущий материал (вариант по режиму: Герстнер / FFT / FFT с толщей).
func material() -> ShaderMaterial:
	return _mat


## Все варианты материала (для тестов и общих униформ).
func materials() -> Array:
	return [_mat_g, _mat_f, _mat_fc]


var _water_v := -1
var water_lost := 0             ## сколько раз у материала моря не оказалось цвета воды, хотя он был отправлен (см. _keep_water)
var _time_last := 0.0


## Кадры ПК 02.01: море синее - цвет по умолчанию из шейдера, а не пресет (на сервере те же файлы дают пресет; почему
## материал остался без цвета, не выяснено). Каждый кадр сверяем цвет текущего материала и, если он не тот, шлём всё заново.
func _keep_water() -> void:
	if ocean == null or ocean.water.is_empty() or _water_v < 0:
		return
	var c = _mat.get_shader_parameter("scatter_color")
	if not (c is Color) or not (c as Color).is_equal_approx(ocean.water_look()["glow"]):
		water_lost += 1
		_water_v = -1
		_apply_water()


## Цвет и свет воды (пресет моря, ocean.water) - во все варианты материала, когда меняется.
func _apply_water() -> void:
	if ocean == null or ocean.water_version == _water_v or ocean.water.is_empty():
		return
	_water_v = ocean.water_version
	var w := ocean.water_look()
	var u: Color = w["under"]
	for mm in [_mat_g, _mat_f, _mat_fc]:
		if mm == null:
			continue
		mm.set_shader_parameter("deep_color", w["deep"])
		mm.set_shader_parameter("scatter_color", w["glow"])
		mm.set_shader_parameter("foam_color", w["foam"])
		mm.set_shader_parameter("under_tint", Vector3(u.r, u.g, u.b))
	# W28: свет на просвет и толща по составу (WaterOptics - CPU-зеркало): поглощение и приведённое рассеяние всей
	# воды, ослабление чистой воды пресета (опора glow), доля физики - с тем же плавным переходом, что цвета
	var wa := ocean.water_absorb()
	var wbr := ocean.water_scatter_r()
	for mm in [_mat_f, _mat_fc]:
		if mm:
			mm.set_shader_parameter("water_absorb", wa)
			mm.set_shader_parameter("water_scatter_r", wbr)
			mm.set_shader_parameter("water_ext_w", w["wext"])
			mm.set_shader_parameter("phys_w", float(w["phys_w"]))
	var e := ocean.water_absorb() + ocean.water_scatter()
	if _mat_fc:
		# толща с поверхности (вариант «прозрачная вода»): поглощение + рассеяние пресета
		_mat_fc.set_shader_parameter("absorption", e)
	for mm in [_mat_f, _mat_fc]:
		if mm:
			mm.set_shader_parameter("land_absorb", e)    # T1: дно мелководья сквозь толщу (непрозрачный вариант)


## W8: униформы колец для камеры cam (место вершин - в шейдере; одни на оба прохода E1 - прошлый кадр берёт ту же
## точку моря). Узел сдвигается шагами NODE_SNAP (числа в VERTEX у камеры малы); мир вершин от него не зависит.
func _update_grid(m: ShaderMaterial, cam: Camera3D) -> void:
	var cp := cam.global_position
	var snap := OceanGrid.NODE_SNAP
	var np := Vector3(snappedf(cp.x, snap), ocean.sea_level, snappedf(cp.z, snap))
	if not np.is_equal_approx(global_position):
		global_position = np
	# рамка отсечения - вокруг камеры (как раньше: море целиком, сортировка прозрачных - по камере)
	var far := OceanGrid.SKIRT_FAR
	var ca := AABB(Vector3(cp.x - np.x - far, -300.0, cp.z - np.z - far), Vector3(2.0 * far, 600.0, 2.0 * far))
	if not ca.is_equal_approx(custom_aabb):
		custom_aabb = ca
	var vh := cam.get_viewport().get_visible_rect().size.y if cam.get_viewport() else 720.0
	var c_used := OceanGrid.coef(float(grid["px"]), cam.fov, vh)
	var st := OceanGrid.frame_state(grid, cp, ocean.sea_level, c_used)
	m.set_shader_parameter("grid_origin", st["o"])
	m.set_shader_parameter("grid_center", st["center"])
	m.set_shader_parameter("grid_cam", st["cam"])
	m.set_shader_parameter("grid_k", st["k"])
	m.set_shader_parameter("grid_ltop", st["ltop"])
	m.set_shader_parameter("grid_s_min", st["s_min"])
	m.set_shader_parameter("grid_h", st["h"])
	m.set_shader_parameter("grid_c", st["c"])
	m.set_shader_parameter("grid_aniso", st["a"])
	m.set_shader_parameter("grid_far", st["far"])
	m.set_shader_parameter("crest_warp", OceanGrid.CREST_WARP if crest_refine else 0.0)


func _process(_delta: float) -> void:
	if ocean == null:
		return
	var cam := ocean.camera()
	# FFT - как только с GPU пришли данные и для физики (картинка и физика переключаются вместе)
	var want_fft := ocean.fft_active()
	var nm := (_mat_fc if clear_water else _mat_f) if want_fft else _mat_g
	if nm != _mat:
		_mat = nm
		material_override = _mat
	if want_fft:
		_mat.set_shader_parameter("disp_tex", ocean.fft.disp_texture)
		_mat.set_shader_parameter("deriv_tex", ocean.fft.deriv_texture)
		if ocean.fft.disp_prev_texture:      # E1, своя сборка: прошлый кадр для векторов движения
			_mat.set_shader_parameter("disp_tex_prev", ocean.fft.disp_prev_texture)
			_mat.set_shader_parameter("deriv_tex_prev", ocean.fft.deriv_prev_texture)
			_mat.set_shader_parameter("ocean_time_prev", _time_last)
		_mat.set_shader_parameter("tile", Vector4(OceanFFT.TILE[0], OceanFFT.TILE[1], OceanFFT.TILE[2], OceanFFT.TILE[3]))
		_mat.set_shader_parameter("slope_var", ocean.fft.slope_var)       # W23: доли наклонов по каскадам (W3)
		_mat.set_shader_parameter("ripple_gust", ocean.fft.ripple_gust)   # W23: кошачьи лапы
		_mat.set_shader_parameter("geo_c2_chop", ocean.fft.geo_fine_chop)  # W8: острота c2 в вершинах
	var m := _mat
	m.set_shader_parameter("thin_depth", ocean.shore_thin())       # берег: край моря тает на землю, накат рисует она
	m.set_shader_parameter("pat_off", ocean.pattern_offset())     # WT9: рисунки пены - в мире (плавающее начало)
	if cam:
		_update_grid(m, cam)
	m.set_shader_parameter("ocean_time", ocean.render_time())
	_time_last = ocean.render_time()   # для следующего кадра - время «прошлого кадра» (E1)
	m.set_shader_parameter("waves", ocean.shader_waves())
	m.set_shader_parameter("waves2", ocean.shader_waves2())
	m.set_shader_parameter("env_params", Vector3(ocean.storm_center.x, ocean.storm_center.y, ocean.storm_radius))
	m.set_shader_parameter("env_far", ocean.storm_far)
	m.set_shader_parameter("amp_sum", ocean.amp_sum())
	m.set_shader_parameter("wind_dir", ocean.wind_dir)
	m.set_shader_parameter("storm", ocean.storm())
	m.set_shader_parameter("wind_speed", ocean.wind_speed())
	m.set_shader_parameter("foam_amount", ocean.foam_scale)
	m.set_shader_parameter("body_gain", ocean.body_gain)
	m.set_shader_parameter("body_form", ocean.body_form)
	m.set_shader_parameter("foam_wave_k", ocean.foam_detail)
	m.set_shader_parameter("foam_floor", FoamModel.beaufort_floor(ocean.current_beaufort()))
	var fw: Dictionary = ocean.foam_water()     # W24: пена по воде (солёность, ПАВ)
	m.set_shader_parameter("foam_water", Vector4(fw["whitecap"], fw["ramp"], fw["flake"], fw["opacity"]))
	if ocean.fft:
		m.set_shader_parameter("whitecap_j", ocean.fft.foam_threshold)
	if m == _mat_fc:
		m.set_shader_parameter("turbidity", lerpf(0.8, 1.8, ocean.storm()))
	_apply_water()
	_keep_water()
	if near and near.gpu_ready:
		m.set_shader_parameter("near_tex", near.texture)
		m.set_shader_parameter("near_params", near.shader_params())
	else:
		m.set_shader_parameter("near_params", Vector4.ZERO)
	if foam and foam.active():
		m.set_shader_parameter("foam_map", foam.texture)
		m.set_shader_parameter("foam_flow", foam.flow_texture)
		m.set_shader_parameter("foam_map_lv", foam.shader_levels())
		m.set_shader_parameter("foam_map_ofs", foam.shader_offsets())
		m.set_shader_parameter("foam_map_on", true)
	else:
		m.set_shader_parameter("foam_map_on", false)
	# W21-2: волновые частицы, дальние кольца, длинная волна, полосы Ленгмюра
	if waves and waves.active():
		m.set_shader_parameter("wp_tex", waves.texture)
		m.set_shader_parameter("wp_lv", waves.shader_levels())
		m.set_shader_parameter("wp_on", true)
	else:
		m.set_shader_parameter("wp_on", false)
	m.set_shader_parameter("water_aa", water_aa())
	FoamWang.poll()          # W30: процедурная пена (атлас печётся в потоках при первом запуске, дальше - кэш)
	FoamWang.apply(m)
	if surf and is_instance_valid(surf):
		surf.apply_ocean(m)
		# SB3: с картой пены след бора (одеяло, кружево) копится в ней и уходит с течением прибоя - в шейдере только вал
		m.set_shader_parameter("surf_trail", 0.15 if foam and foam.active() else 1.0)
	else:
		m.set_shader_parameter("surf_on", false)
	var rgu: Array = ocean.ring_uniforms()
	m.set_shader_parameter("ring_a", rgu[0])
	m.set_shader_parameter("ring_b", rgu[1])
	m.set_shader_parameter("ring_n", rgu[2])
	m.set_shader_parameter("sea_depth", maxf(ocean.depth, 0.5))
	# T1: остров - глубина по месту (обмеление, предел обрушения, дно на мелководье)
	var lr := ocean.land_rect()
	m.set_shader_parameter("land_rect", lr)
	if lr.w > 1.5:
		m.set_shader_parameter("land_tex", ocean.land_tex)
		m.set_shader_parameter("land_hs", maxf(ocean.significant_height(), 0.05))
	var lwu: Array = ocean.long_wave_uniforms()
	m.set_shader_parameter("lw_a", lwu[0])
	m.set_shader_parameter("lw_b", lwu[1])
	m.set_shader_parameter("lw_c", lwu[2])
	var lp := FoamModel.langmuir_params(ocean.wind_speed(), ocean.depth)
	m.set_shader_parameter("lang_vis", FoamModel.langmuir_visibility(ocean.current_beaufort(), lp.x))
	var rg: Array = ocean.shader_rogue()
	m.set_shader_parameter("rogue_a", rg[0])
	m.set_shader_parameter("rogue_b", rg[1])
	m.set_shader_parameter("rogue_c", rg[2])
	m.set_shader_parameter("rogue_f", Vector4(ocean.rogue_spill(ocean.render_time()), 0.0, 0.0, 0.0))
	var rcu: Array = ocean.shader_rogue_curl()
	# W13: камера над водой - изнанка воды в кадре - перехлёст (язык волны-убийцы, складка), а не вид снизу
	if cam:
		var cp := cam.global_position
		m.set_shader_parameter("cam_air", 1.0 if cp.y > ocean.get_height(cp.x, cp.z) or ocean.dry_at(cp) else 0.0)
	m.set_shader_parameter("rogue_d", rcu[0])
	m.set_shader_parameter("rogue_e", rcu[1])
	if rcu[2] != null:
		m.set_shader_parameter("rogue_curl_tex", rcu[2])


## Огни для бликов на воде (NavLights): до 8; pos.w - сила, dir.w - cos половины сектора.
func set_point_lights(pos: Array, col: Array, dir: Array, fog_density: float) -> void:
	var n := mini(pos.size(), 8)
	var p := PackedVector4Array()
	var c := PackedVector4Array()
	var d := PackedVector4Array()
	p.resize(8)
	c.resize(8)
	d.resize(8)
	for i in n:
		p[i] = pos[i]
		c[i] = col[i]
		d[i] = dir[i]
	for mm in [_mat_g, _mat_f, _mat_fc]:
		if mm == null:
			continue
		mm.set_shader_parameter("pl_count", n)
		mm.set_shader_parameter("pl_pos", p)
		mm.set_shader_parameter("pl_col", c)
		mm.set_shader_parameter("pl_dir", d)
		mm.set_shader_parameter("fog_density_ext", fog_density)


## Отражения в экранном пространстве у воды с толщей (по качеству): шагов луча, 0 - выкл.
func set_ssr_steps(n: int, jitter := false) -> void:
	for mm in [_mat_g, _mat_f, _mat_fc]:
		if mm:
			mm.set_shader_parameter("ssr_steps", n)
			mm.set_shader_parameter("ssr_jitter", jitter)


var _rt_on := false
var _rt_tex: Texture2D


## Отражения трассировкой (E5b, своя сборка): текстура прошлого кадра (rgb x вес, вес) и его матрица (4x1).
## Включено - вода в FFT-вариантах подмешивает их по Френелю и гасит своё отражение неба/SSR там, где они есть.
func set_rt_reflections(on: bool, tex: Texture2D, mat: Texture2D) -> void:
	if on == _rt_on and tex == _rt_tex:
		return
	_rt_on = on
	_rt_tex = tex
	for mm in [_mat_f, _mat_fc]:
		if mm == null:
			continue
		mm.set_shader_parameter("rt_refl_on", on)
		if on:
			mm.set_shader_parameter("rt_refl_tex", tex)
			mm.set_shader_parameter("rt_refl_mat", mat)
