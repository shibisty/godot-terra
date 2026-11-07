@tool
class_name FoamMap
extends Node
## W21: мировая карта пены вокруг камеры (вместо памяти пены плиток FFT, которая повторяется по плитке и
## копит «вечный ковёр» по ветру). Клип-карта из FoamModel.LEVELS уровней n x n (тексель base, ×4 на уровень:
## 0.5 / 2 / 8 м при n = 512 - окна 256 м, 1 км, 4 км), тороидальная адресация - окно скользит за камерой
## без копирования. Уровень 0 считается каждый кадр, 1 - через кадр, 2 - раз в 4 кадра (с накопленным dt:
## меньше и работы, и численной диффузии переноса). Шейдер - shaders/foam/foam_map.glsl, математика -
## FoamModel. Вода (ocean_fft.gdshaderinc) берёт отсюда покрытие старой пены и свежесть буруна/колец; рисунок
## пены (карты порогов W11/W19) не менялся. Основная очередь GPU (FFT при E6 может идти на второй - карта
## читает уже показанные производные FFT).
## W21 этап 2: RGBA16F - b «остаток» (плёнки растаявшей пены + фон ПАВ, равновесие 1): сгущается на линиях
## Ленгмюра (FoamModel.langmuir), вода рисует его полосами по ветру; перенос - ещё течение следа источников волн
## (WaveParticles.wake_segments) и циркуляция Ленгмюра, консервативно; источники - крутые гребни волновых частиц,
## дальних колец и длинной волны, полоса за корпусом источников.
## T1: обрушение по глубине (источник e) - на местной глубине у острова (карта ocean.land_tex, вектор P.land
## в конце буфера Params; без острова - глобальная глубина, как было).

## Terra: море-владелец (TerraOcean).
var ocean: TerraOcean
var n := 512
var base_texel := 0.5
var near = null                       ## (NearWater, порт - следующий шаг) ближняя сетка (необязательно): пена у тел, гребни, скорость частиц
var waves = null                      ## (WaveParticles, порт - следующий шаг) W21-2: волновые частицы и след источников (необязательно)
var texture: Texture2DArrayRD
var flow_texture: Texture2DArrayRD    ## W27.3: течение сверх дрейфа (след, Ленгмюр, ближняя сетка), м/с - для переноса рисунка пены
var gpu_ready := false

var _rd: RenderingDevice
var _shader: RID
var _pipe: RID
var _map: RID
var _prev: RID
var _flow: RID
var _params: RID
var _smp_repeat: RID
var _smp_clamp: RID
var _dummy_vis: RID
var _dummy_flow: RID
var _dummy_wp: RID
var _dummy_land: RID
var _set: RID
var _set_key := []
var _origin: Array[Vector2i] = []
var _origin_prev: Array[Vector2i] = []
## WT9: сдвиг тороидальной адресации уровня (клетки): тексель хранит клетку c сцены в posmod(c + _cell_off, n) -
## после сдвига плавающего начала (shift_origin) содержимое карты остаётся на своих местах мира.
var _cell_off: Array[Vector2i] = []
var _valid: Array[bool] = []
var _shown: Array[bool] = []           ## уровень хоть раз посчитан (шейдер может читать)
var _dt_acc := PackedFloat32Array()
var _splash: Array = []                ## по уровню: Vector4 (x, z, R, амплитуда), ждут шага уровня
var _frame := 0
var _lang_drift := 0.0                 ## W21-2: накопленный поперечный дрейф линий Ленгмюра, м

const MAX_SEG := 32                    ## W21-2: отрезков следа в буфере (как seg[96] в шейдере)
const SURF2_N := 11                     ## SB3: прибой для источников пены (rect, dim, ra[4], rb[4], k) - в конце
const PARAMS_VEC4 := 7 + 24 + 3 + 2 + 8 + 3 + MAX_SEG * 3 + 1 + 1 + SURF2_N  ## T1: + land; SB1: + surf; SB3: + прибой
const LAND_VEC4 := PARAMS_VEC4 - 2 - SURF2_N      ## T1: карта острова
const SURF_VEC4 := PARAMS_VEC4 - 1 - SURF2_N      ## SB1: полоса прибоя (глубина обрушения d_b, есть 1/0, срезы есть)
const SURF2_VEC4 := PARAMS_VEC4 - SURF2_N         ## SB3
var surf_foam := 1.0                   ## SB3: множитель пены прибоя в карте (0 - выкл, отладка)
const SURF_FRESH_K := 0.0              ## SB3: 1/с - свежая пена вала - в шейдере моря (резкий вал), в карту - нет
const SURF_COV_K := 0.5                ## SB3: 1/с - набор покрытия
const SURF_TAU := Vector2(4.0, 12.0)   ## SB3: с - пена в полосе прибоя: штиль .. шторм (кружево за валом, полосы отката)
const PARAMS_SIZE := PARAMS_VEC4 * 16


func _init() -> void:
	process_priority = -1      # раньше воды (OceanSurface берёт окна уровней этого кадра) и ближней сетки
	_reset_levels()


func _reset_levels() -> void:
	_origin.clear()
	_origin_prev.clear()
	_cell_off.clear()
	_valid.clear()
	_shown.clear()
	_splash.clear()
	_dt_acc.resize(FoamModel.LEVELS)
	for l in FoamModel.LEVELS:
		_origin.append(Vector2i.ZERO)
		_origin_prev.append(Vector2i.ZERO)
		_cell_off.append(Vector2i.ZERO)
		_valid.append(false)
		_shown.append(false)
		_splash.append([])
		_dt_acc[l] = 0.0


func _ready() -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return                  # Compatibility: пена как раньше (память FFT)
	texture = Texture2DArrayRD.new()
	flow_texture = Texture2DArrayRD.new()
	RenderingServer.call_on_render_thread(_init_rd.bind(n))


## Качество (Main.apply_quality): размер уровня и тексель уровня 0. Смена - карта с нуля.
func set_quality(p_n: int, p_base: float) -> void:
	if p_n == n and is_equal_approx(p_base, base_texel):
		return
	n = p_n
	base_texel = p_base
	_reset_levels()
	if _rd != null and gpu_ready:
		gpu_ready = false
		RenderingServer.call_on_render_thread(_rebuild.bind(n))


func _tex(w: int, layers: int, fmt_id: int) -> RID:
	var f := RDTextureFormat.new()
	f.width = w
	f.height = w
	f.array_layers = layers
	f.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY if layers > 1 else RenderingDevice.TEXTURE_TYPE_2D
	f.format = fmt_id
	f.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT \
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT \
		| RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	var t := _rd.texture_create(f, RDTextureView.new(), [])
	_rd.texture_clear(t, Color(0, 0, 1, 0), 0, 1, 0, layers)     # W21-2: остаток (b) с равновесия 1
	return t


func _sampler(repeat: bool, mips: bool) -> RID:
	var s := RDSamplerState.new()
	s.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.mip_filter = RenderingDevice.SAMPLER_FILTER_LINEAR if mips else RenderingDevice.SAMPLER_FILTER_NEAREST
	var m := RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT if repeat else RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	s.repeat_u = m
	s.repeat_v = m
	s.repeat_w = m
	return _rd.sampler_create(s)


func _init_rd(size: int) -> void:
	var f: RDShaderFile = load("res://addons/terra_water/shaders/foam/foam_map.glsl")
	var spirv := f.get_spirv()
	if spirv.compile_error_compute != "":
		push_error("FoamMap: " + spirv.compile_error_compute)
		return
	_shader = _rd.shader_create_from_spirv(spirv)
	_pipe = _rd.compute_pipeline_create(_shader)
	_params = _rd.storage_buffer_create(PARAMS_SIZE)
	_smp_repeat = _sampler(true, true)
	_smp_clamp = _sampler(false, false)
	var z := PackedByteArray()
	z.resize(16)
	var f1 := RDTextureFormat.new()
	f1.width = 1
	f1.height = 1
	f1.format = RenderingDevice.DATA_FORMAT_R16G16_SFLOAT
	f1.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	_dummy_vis = _rd.texture_create(f1, RDTextureView.new(), [z.slice(0, 4)])
	var f2 := RDTextureFormat.new()
	f2.width = 1
	f2.height = 1
	f2.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	f2.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	_dummy_flow = _rd.texture_create(f2, RDTextureView.new(), [z.slice(0, 8)])
	var f3 := RDTextureFormat.new()
	f3.width = 1
	f3.height = 1
	f3.array_layers = 3
	f3.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
	f3.format = RenderingDevice.DATA_FORMAT_R16G16_SFLOAT
	f3.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	_dummy_wp = _rd.texture_create(f3, RDTextureView.new(), [z.slice(0, 4), z.slice(0, 4), z.slice(0, 4)])
	var f4 := RDTextureFormat.new()
	f4.width = 1
	f4.height = 1
	f4.format = RenderingDevice.DATA_FORMAT_R16G16_SFLOAT
	f4.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	_dummy_land = _rd.texture_create(f4, RDTextureView.new(), [z.slice(0, 4)])
	_rebuild(size)


func _rebuild(size: int) -> void:
	_free_set()
	# Texture2DRD держит обёртку старой текстуры - отцепить до освобождения (иначе «free invalid ID»)
	if texture and texture.texture_rd_rid.is_valid():
		texture.texture_rd_rid = RID()
	if flow_texture and flow_texture.texture_rd_rid.is_valid():
		flow_texture.texture_rd_rid = RID()
	for r in [_map, _prev, _flow]:
		if r.is_valid():
			_rd.free_rid(r)
	_map = _tex(size, FoamModel.LEVELS, RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT)
	_prev = _tex(size, FoamModel.LEVELS, RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT)
	_flow = _tex(size, FoamModel.LEVELS, RenderingDevice.DATA_FORMAT_R16G16_SFLOAT)
	texture.texture_rd_rid = _map
	flow_texture.texture_rd_rid = _flow
	gpu_ready = true


func _free_set() -> void:
	if _set.is_valid() and _rd.uniform_set_is_valid(_set):
		_rd.free_rid(_set)
	_set = RID()
	_set_key = []


func _uniform(type: int, binding: int, ids: Array) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = type
	u.binding = binding
	for id in ids:
		u.add_id(id)
	return u


## Набор uniform: пересобирается, если сменились текстуры FFT или ближней сетки (качество, пересоздание).
## W24: + смещения FFT (возвышение гребня - обрушение по глубине). W21-2: + поле волновых частиц.
func _ensure_set(deriv: RID, vis: RID, flow: RID, disp: RID, wp: RID, land: RID, ssec: RID, smap: RID, shf: RID) -> bool:
	var key := [deriv, vis, flow, _map, disp, wp, land, _flow, ssec, smap, shf]
	if key == _set_key and _set.is_valid() and _rd.uniform_set_is_valid(_set):
		return true
	_free_set()
	if not deriv.is_valid() or not disp.is_valid():
		return false
	var S := RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	_set = _rd.uniform_set_create([
		_uniform(S, 0, [_smp_repeat, _prev]),
		_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 1, [_map]),
		_uniform(S, 2, [_smp_repeat, deriv]),
		_uniform(S, 3, [_smp_clamp, vis]),
		_uniform(S, 4, [_smp_clamp, flow]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 5, [_params]),
		_uniform(S, 6, [_smp_repeat, disp]),
		_uniform(S, 7, [_smp_clamp, wp]),
		_uniform(S, 8, [_smp_clamp, land]),
		_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 9, [_flow]),
		_uniform(S, 10, [_smp_clamp, ssec]),
		_uniform(S, 11, [_smp_clamp, smap]),
		_uniform(S, 12, [_smp_clamp, shf]),
	], _shader, 0)
	_set_key = key
	return _set.is_valid()


## Окна уровней для шейдера воды: (начало x, z в м, размер м, есть 1/0).
func shader_levels() -> PackedVector4Array:
	var out := PackedVector4Array()
	out.resize(FoamModel.LEVELS)
	for l in FoamModel.LEVELS:
		var tx := FoamModel.texel(l, base_texel)
		out[l] = Vector4(_origin[l].x * tx, _origin[l].y * tx, n * tx, 1.0 if (gpu_ready and _shown[l]) else 0.0)
	return out


## WT9: сдвиги адресации уровней для шейдера воды, м: тексель точки p - (p + ofs) / размер окна.
func shader_offsets() -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(FoamModel.LEVELS)
	for l in FoamModel.LEVELS:
		out[l] = Vector2(_cell_off[l]) * FoamModel.texel(l, base_texel)
	return out


## WT9: плавающее начало сдвинулось на d (м, локальные координаты сцены уменьшились на d): окна и адресация -
## на те же клетки мира (d кратен текселю - сдвиги TerraOrigin кратны 1024 м), всплески в очереди - туда же.
func shift_origin(d: Vector2) -> void:
	for l in FoamModel.LEVELS:
		var tx := FoamModel.texel(l, base_texel)
		var dc := Vector2i(roundi(d.x / tx), roundi(d.y / tx))
		_origin[l] -= dc
		_origin_prev[l] -= dc
		_cell_off[l] = Vector2i(posmod(_cell_off[l].x + dc.x, n), posmod(_cell_off[l].y + dc.y, n))
		var spl: Array = _splash[l]
		for i in spl.size():
			var s: Vector4 = spl[i]
			spl[i] = Vector4(s.x - d.x, s.y - d.y, s.z, s.w)


func active() -> bool:
	return gpu_ready and _shown[0]


func _process(delta: float) -> void:
	if not gpu_ready or ocean == null or ocean.fft == null or not ocean.fft.gpu_ready or not ocean.fft_active():
		return
	_frame += 1
	var cam := ocean.camera()
	var cp := cam.global_position if cam else Vector3.ZERO
	var dt := 0.0 if ocean.paused else minf(delta, 0.1)
	for s in ocean.frame_splashes:
		for l in FoamModel.LEVELS:
			if (_splash[l] as Array).size() < 8:
				(_splash[l] as Array).append(s)
	var levels := []
	for l in FoamModel.LEVELS:
		_dt_acc[l] += dt
		var every := 1 << l
		if _valid[l] and (_frame % every) != (l % every):
			continue
		var tx := FoamModel.texel(l, base_texel)
		var o := Vector2i(FoamModel.origin_for(cp.x, tx, n), FoamModel.origin_for(cp.z, tx, n))
		var op := _origin[l] if _valid[l] else o
		var spl: Array = _splash[l]
		var pc := PackedInt32Array([o.x, o.y, n, l, op.x, op.y, spl.size(), 1 if l + 1 < FoamModel.LEVELS else 0]).to_byte_array()
		pc.append_array(PackedFloat32Array([tx, _dt_acc[l], n * FoamModel.texel(l + 1, base_texel), 1.0 if _valid[l] else 0.0]).to_byte_array())
		var k1: Vector2i = _cell_off[l + 1] if l + 1 < FoamModel.LEVELS else Vector2i.ZERO
		pc.append_array(PackedInt32Array([_cell_off[l].x, _cell_off[l].y, k1.x, k1.y]).to_byte_array())
		levels.append([l, pc, spl.duplicate()])
		_origin_prev[l] = op
		_origin[l] = o
		_valid[l] = true
		_shown[l] = true
		_dt_acc[l] = 0.0
		spl.clear()
	_lang_drift += FoamModel.LANG_DRIFT * _lang_params().x * dt
	if levels.is_empty():
		return
	var wp_ok: bool = waves != null and is_instance_valid(waves) and waves.gpu_ready
	var params := _frame_params()
	params.resize(7 * 4 + 24 * 4)       # W24: 7 vec4 (с shallow) + 24 всплеска - всплески с 28-го числа, как в шейдере
	params.append_array(_frame_params2())
	# T1: карта острова - последний vec4 (начало x, z, размер, N; 0 - нет) и её текстура
	var lr := ocean.land_rect()
	var lo := LAND_VEC4 * 4
	params[lo] = lr.x
	params[lo + 1] = lr.y
	params[lo + 2] = lr.z
	params[lo + 3] = lr.w
	# SB1: в полосе прибоя барашки FFT и обрушение по глубине гаснут по h / d_b (пена прибоя - от его волн)
	var sz = ocean.surf_zone
	var surf_rids := [RID(), RID(), RID()]
	if sz != null and is_instance_valid(sz) and sz.active() and lr.w > 1.5:
		params[SURF_VEC4 * 4] = sz.surf_db()
		params[SURF_VEC4 * 4 + 1] = 1.0
		# SB3: прибой - источники пены и течение (те же срезы и записи, что у шейдера моря)
		var sp: Dictionary = sz.foam_params()
		if not sp.is_empty():
			params[SURF_VEC4 * 4 + 2] = 1.0
			var o := SURF2_VEC4 * 4
			for v in sp["vec4"]:
				params[o] = v.x
				params[o + 1] = v.y
				params[o + 2] = v.z
				params[o + 3] = v.w
				o += 4
			params[o] = SURF_FRESH_K * surf_foam
			params[o + 1] = SURF_COV_K * surf_foam
			params[o + 2] = 1.0 / lerpf(SURF_TAU.x, SURF_TAU.y, ocean.storm())
			surf_rids = sp["rids"]
	var land_rid := RID()
	if lr.w > 1.5 and ocean.land_tex:
		land_rid = RenderingServer.texture_get_rd_texture(ocean.land_tex.get_rid())
	RenderingServer.call_on_render_thread(_step.bind(params, levels, ocean.fft._deriv,
		near._vis if near and near.gpu_ready else RID(), near._flow if near and near.gpu_ready else RID(), ocean.fft._disp,
		waves._field if wp_ok else RID(), land_rid, surf_rids))


## W21-2: циркуляция Ленгмюра по ветру и глубине (FoamModel.langmuir_params).
func _lang_params() -> Vector4:
	return FoamModel.langmuir_params(ocean.wind_speed(), ocean.depth)


## Общие параметры кадра (буфер Params шейдера), без всплесков.
## W24: время жизни и набор пены - по воде (солёность, ПАВ: ocean.foam_water); обрушение по глубине (shallow).
func _frame_params() -> PackedFloat32Array:
	var lam := ocean.sea_peak_wavelength()
	var dr := FoamModel.drift(ocean.wind_speed(), ocean.wind_dir, ocean.significant_height(), lam)
	var fw: Dictionary = ocean.foam_water()
	var tau := FoamModel.lifetime(ocean.current_beaufort(), ocean.foam_persistence) * float(fw["old_tau"])
	var st := ocean.storm()
	var fs := clampf(ocean.foam_scale, 0.0, 3.0)
	var wc := fs * float(fw["whitecap"])
	var wd := ocean.wind_dir.normalized()
	var np := Vector4.ZERO
	var acoef := 0.0
	if near and near.gpu_ready:
		var sp: Vector4 = near.shader_params()
		np = Vector4(sp.x, sp.y, sp.z, near.cell)
		acoef = near.wave_speed * near.wave_speed / (near.cell * near.cell)
	# W24: обрушение по глубине - только где волны вообще могут достать (Hs > ~0.2 h), иначе источник выключен
	var h := maxf(ocean.depth, 0.5)
	# T1: у острова мелко у берега всегда - источник включён (глубина по месту)
	var brk_k := FoamModel.DEPTH_BREAK_K * wc if (ocean.significant_height() > 0.2 * h or ocean.land_rect().w > 1.5) else 0.0
	return PackedFloat32Array([dr.x, dr.y, 1.0 / maxf(tau, 0.05), 1.0 / (FoamModel.FRESH_TAU * float(fw["fresh_tau"])),
		ocean.fft.foam_threshold, 1.5 * wc, FoamModel.spindrift(ocean.current_beaufort(), st) * wc, ocean.render_time(),
		OceanFFT.TILE[0], OceanFFT.TILE[1], OceanFFT.TILE[2], st * st * 0.6,
		ocean.storm_center.x, ocean.storm_center.y, ocean.storm_radius, ocean.storm_far,
		np.x, np.y, np.z, np.w,
		wd.x, wd.y, 0.15 * lam, acoef,
		h, FoamModel.DEPTH_GAMMA, brk_k, maxf(ocean.significant_height(), 0.05)])     # WT0: Hs - доля волн у берега


## W21-2: хвост буфера Params после всплесков (раскладка - foam_map.glsl, после splash[24]): окна волновых частиц,
## Ленгмюр, счётчики, дальние кольца, длинная волна, отрезки следа.
func _frame_params2() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var wp_ok: bool = waves != null and is_instance_valid(waves) and waves.gpu_ready
	var wl: PackedVector4Array = waves.shader_levels() if wp_ok else PackedVector4Array([Vector4.ZERO, Vector4.ZERO, Vector4.ZERO])
	for v in wl:
		out.append_array([v.x, v.y, v.z, v.w])
	var lp := _lang_params()
	out.append_array([lp.x, lp.y, lp.z, _lang_drift])
	var segs: PackedFloat32Array = waves.wake_segments(MAX_SEG) if (waves != null and is_instance_valid(waves)) else PackedFloat32Array()
	var ns := segs.size() / FoamModel.WAKE_SEG
	var rg: Array = ocean.ring_uniforms(true)
	out.append_array([ns, WAVE_BREAK_K * clampf(ocean.foam_scale, 0.0, 3.0), rg[2], 1.0 / FoamModel.STREAK_TAU])
	for v in (rg[0] as PackedVector4Array):
		out.append_array([v.x, v.y, v.z, v.w])
	for v in (rg[1] as PackedVector4Array):
		out.append_array([v.x, v.y, v.z, v.w])
	for v in ocean.long_wave_uniforms():
		out.append_array([v.x, v.y, v.z, v.w])
	out.append_array(segs)
	out.resize(PARAMS_VEC4 * 4 - (7 + 24) * 4)
	return out


const WAVE_BREAK_K := 3.0              ## W21-2: набор пены на крутых гребнях частиц и колец, 1/с


func _step(params: PackedFloat32Array, levels: Array, deriv: RID, vis: RID, flow: RID, disp: RID, wp: RID, land := RID(), surf := [RID(), RID(), RID()]) -> void:
	if not gpu_ready:
		return
	# ближняя сетка могла пересоздаться (качество) после того, как кадр взял её RID - тогда без неё
	var near_ok := vis.is_valid() and flow.is_valid() and _rd.texture_is_valid(vis) and _rd.texture_is_valid(flow)
	if not near_ok:
		params[19] = 0.0           # nearp.w - сетки нет
	var wp_ok := wp.is_valid() and _rd.texture_is_valid(wp)
	if not wp_ok:
		for l in 3:
			params[7 * 4 + 24 * 4 + l * 4 + 3] = 0.0      # wpl[l].w - частиц нет
	# T1: остров убрали (текстура освобождена) после того, как кадр взял её RID - без него
	var land_ok := land.is_valid() and _rd.texture_is_valid(land)
	if not land_ok:
		params[LAND_VEC4 * 4 + 3] = 0.0
		params[SURF_VEC4 * 4 + 1] = 0.0
		params[SURF_VEC4 * 4 + 2] = 0.0
	# SB3: прибой пересчитан (текстуры новые) после того, как кадр взял их RID - без него
	var surf_ok := true
	for r in surf:
		if not (r as RID).is_valid() or not _rd.texture_is_valid(r):
			surf_ok = false
	if not surf_ok:
		params[SURF_VEC4 * 4 + 2] = 0.0
	if not _ensure_set(deriv, vis if near_ok else _dummy_vis, flow if near_ok else _dummy_flow, disp, wp if wp_ok else _dummy_wp,
			land if land_ok else _dummy_land, surf[0] if surf_ok else _dummy_flow, surf[1] if surf_ok else _dummy_land,
			surf[2] if surf_ok else _dummy_wp):
		return
	var buf := PackedFloat32Array(params)
	for e in levels:
		var l: int = e[0]
		var spl: Array = e[2]
		for i in spl.size():
			var s: Vector4 = spl[i]
			var o := 28 + (l * 8 + i) * 4
			buf[o] = s.x
			buf[o + 1] = s.y
			buf[o + 2] = s.z
			buf[o + 3] = s.w
	var bytes := buf.to_byte_array()
	_rd.buffer_update(_params, 0, bytes.size(), bytes)
	var g := (n + 7) / 8
	for e in levels:
		var l: int = e[0]
		var pc: PackedByteArray = e[1]
		_rd.texture_copy(_map, _prev, Vector3.ZERO, Vector3.ZERO, Vector3(n, n, 1), 0, 0, l, l)
		var cl := _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(cl, _pipe)
		_rd.compute_list_bind_uniform_set(cl, _set, 0)
		_rd.compute_list_set_push_constant(cl, pc, pc.size())
		_rd.compute_list_dispatch(cl, g, g, 1)
		_rd.compute_list_end()


func _exit_tree() -> void:
	if _rd == null:
		return
	gpu_ready = false
	if texture:
		texture.texture_rd_rid = RID()
	if flow_texture:
		flow_texture.texture_rd_rid = RID()
	var rd := _rd
	var st := _set
	var rids := [_map, _prev, _flow, _params, _smp_repeat, _smp_clamp, _dummy_vis, _dummy_flow, _dummy_wp, _dummy_land, _pipe, _shader]
	RenderingServer.call_on_render_thread(func():
		# набор uniform освобождается сам вместе с любой своей текстурой (FFT, прибой уходят из дерева раньше) - иначе
		# «Attempted to free invalid ID» при выходе (лог ПК 06.11)
		if st.is_valid() and rd.uniform_set_is_valid(st):
			rd.free_rid(st)
		for r in rids:
			if r.is_valid():
				rd.free_rid(r))
