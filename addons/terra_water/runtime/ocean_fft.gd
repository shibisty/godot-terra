@tool
class_name OceanFFT
extends Node
## FFT-океан (Тессендорф) на compute-шейдерах основного RenderingDevice.
## 4 каскада 256x256 с разными размерами плитки - полосы длин волн не пересекаются:
##   c0 ~631 м (волны длиннее ~28 м), c1 ~113 м (6-28 м), c2 ~23 м (0.5-6 м),
##   c3 ~5.3 м (W23: рябь 0.5 м - 4.5 см, капиллярно-гравитационная дисперсия) - ТОЛЬКО нормали и шероховатость:
##   не в смещении вершин, не в физике, не в пене (слой смещения c3 не считается и остаётся нулём).
## Кадр: spectrum (A(k) тянется к цели) -> evolve (h(k,t) и производные) -> IFFT строк -> IFFT столбцов
## -> assemble (смещения, уклоны, якобиан, пена с памятью, копия для физики) -> мипы.
## Физика: каскады c0 и c1 в половинном разрешении асинхронно читаются на CPU (texture_get_data_async),
## высота досчитывается на задержку по вертикальной скорости воды.
## E6 (своя сборка): при активном асинхронном compute весь шаг FFT кадра N идёт на вторую очередь GPU
## (RenderingDevice.async_compute_begin/_end) в рабочие текстуры _work[N % 2] на время следующего кадра, а в начале
## кадра N+1 основная очередь копирует готовый результат в disp/deriv - их и читают шейдер моря, эффекты и физика
## брызг/жидкости (RID этих текстур не меняются). Без второй очереди - как раньше, всё в кадре на основной.

## Terra: море-владелец (TerraOcean) - вместо автозагрузки Ocean Mariner.
var ocean: TerraOcean

const N := 256
const P := N / 2
const CASCADES := 4
const GEO_CASCADES := 3   ## W23: каскады геометрии (вершины, физика, пена, фото, RT, брызги); c3 - только нормали
const RIPPLE := 3         ## W23: индекс каскада ряби
const TILE := [631.0, 113.0, 23.0, 5.3]
const SPLIT_FINE := 0.5          ## W23: граница c2|c3 по длине волны, м
const RIPPLE_LAMBDA_MIN := 0.045 ## W23: самая короткая волна ряби, м (~2.2 текселя 5.3 м / 256: круг |k| внутри сетки, Найквист 4.1 см)
const SURFACE_TENSION := 0.074   ## σ вода-воздух, Н/м
const RIPPLE_CHOP := 0.5         ## W23: острота ряби относительно общей (умеренно: только наклоны гребней в нормалях)
const RIPPLE_MSS_SHARE := 0.5    ## W23: доля дисперсии наклонов Кокса-Манка, приходящаяся на рябь (< 0.5 м)
const MIP_COUNT := 9   # 256 -> 1
const PERIOD := 256.0  # период квантования частот, с

var gpu_ready := false
var disp_texture: Texture2DArrayRD
var deriv_texture: Texture2DArrayRD
## E1 (своя сборка): смещения и производные прошлого кадра - вершинный шейдер воды восстанавливает по ним прошлое
## положение вершины (PREVIOUS_FRAME) для векторов движения. Копия перед каждым шагом FFT; на стоковом Godot нет.
var disp_prev_texture: Texture2DArrayRD
var deriv_prev_texture: Texture2DArrayRD
var _disp_prev: RID
var _deriv_prev: RID
var chop := 1.0
var spread_falloff := 0.0    ## W20: спад степени углового распределения выше пика спектра
var chop_fine := 0.0         ## W20: добавка остроты мелким каскадам
var lean := 0.0              ## W20: наклон гребня вперёд по ходу волн
var foam_threshold := 0.55
var foam_decay := 0.35
var foam_grow := 22.0               ## W17: скорость набора пены (в сек на единицу превышения порога)
var seed_value := 7
var ripple_alpha := 0.0             ## W23: масштаб спектра ряби (c3), подобран под дисперсию наклонов RIPPLE_MSS_SHARE
var slope_var := Vector4.ZERO       ## W23: дисперсия наклонов по каскадам (для доли шероховатости W3 в шейдере)
var ripple_gust := 0.0              ## W23: «кошачьи лапы» - пятнистость ряби в слабый ветер 0..1 (шейдер)
var sigma_water := SURFACE_TENSION  ## W26: поверхностное натяжение по температуре и солёности воды, Н/м
## WT9 (плавающее начало Terra): мир = сцена + world_offset (м, float64; сдвиги TerraOrigin кратны 1024 м). Рисунок
## волн привязан к миру: спектр каждого каскада умножается на e^{i k·O_c}, O_c = fft_dom(world_offset) по модулю
## плитки (domain_offset) - поле сдвигается точно, без «прыжка»; память пены плиток сдвигается на целые тексели.
var world_offset := Vector2.ZERO
var _off_applied := Vector2.ZERO    ## смещение, по которому уже посчитана память пены (assemble)
var ripple_visc := 1.0              ## W26: множитель спектра ряби c3 по вязкости (холодная вода - меньше ряби)

# данные для физики (заполняются из колбэка чтения)
var phys_data: Array[PackedFloat32Array] = [PackedFloat32Array(), PackedFloat32Array()]
var phys_time := [0.0, 0.0]
var phys_off: Array[Vector2] = [Vector2.ZERO, Vector2.ZERO]   ## WT9: world_offset, при котором снят каскад для физики
var phys_ready := false

var _rd: RenderingDevice
var _rids: Array[RID] = []
var _amp: RID
var _fft: RID
var _disp: RID
var _deriv: RID
var _phys: Array[RID] = []
var _pipe := {}
var _sets := {}
var _mip_sets: Array[RID] = []
var _slices: Array[RID] = []
var _assemble_sets: Array[RID] = []
var _snap := true
var _pending := [false, false]
var _pending_time := [0.0, 0.0]
var _pending_off: Array[Vector2] = [Vector2.ZERO, Vector2.ZERO]
var _mutex := Mutex.new()
var _frame := 0
## E6: рабочие цели асинхронного шага (2 штуки, кадр N пишет _work[N % 2]): {"disp", "deriv", "slices", "assemble", "mips"}
var _work: Array = []
var _work_valid := [false, false]   ## рабочая цель заполнена шагом, который ещё не показан (поток рендера)
var _shaders := {}


func _ready() -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		push_warning("OceanFFT: нет RenderingDevice (Compatibility?) - остаётся Герстнер")
		return
	RenderingServer.call_on_render_thread(_init_rd)


## WT3: compute-шейдеры загружены вместе со скриптом: load() в главном потоке, пока пул потоков занят запеканием
## материалов Terra (GDScript в потоках), блокировал оба потока пула (взаимная блокировка на двух ядрах).
const _GLSL := {
	"res://addons/terra_water/shaders/fft/spectrum.glsl": preload("res://addons/terra_water/shaders/fft/spectrum.glsl"),
	"res://addons/terra_water/shaders/fft/evolve.glsl": preload("res://addons/terra_water/shaders/fft/evolve.glsl"),
	"res://addons/terra_water/shaders/fft/fft.glsl": preload("res://addons/terra_water/shaders/fft/fft.glsl"),
	"res://addons/terra_water/shaders/fft/assemble.glsl": preload("res://addons/terra_water/shaders/fft/assemble.glsl"),
	"res://addons/terra_water/shaders/fft/mips.glsl": preload("res://addons/terra_water/shaders/fft/mips.glsl"),
}


func _shader(path: String) -> RID:
	var f: RDShaderFile = _GLSL[path] if _GLSL.has(path) else load(path)
	var spirv := f.get_spirv()
	if spirv.compile_error_compute != "":
		push_error("%s: %s" % [path, spirv.compile_error_compute])
		return RID()
	var s := _rd.shader_create_from_spirv(spirv)
	_rids.append(s)
	return s


## async - текстуру использует асинхронная очередь (E6: флаг TEXTURE_USAGE_ASYNC_COMPUTE_BIT; на стоковом - 0).
func _tex(w: int, h: int, layers: int, mips: int, fmt_id: int, array := true, async := false) -> RID:
	var fmt := RDTextureFormat.new()
	fmt.width = w
	fmt.height = h
	fmt.array_layers = layers
	fmt.mipmaps = mips
	fmt.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY if array else RenderingDevice.TEXTURE_TYPE_2D
	fmt.format = fmt_id
	fmt.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT \
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT \
		| RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT | (TerraWaterFeatures.tex_async_bit if async else 0)
	var t := _rd.texture_create(fmt, RDTextureView.new(), [])
	_rd.texture_clear(t, Color(0, 0, 0, 0), 0, mips, 0, layers)
	return t


## WT9: смещение мира в координатах плитки каскада c (fft_dom: каскад 1 повёрнут), по модулю плитки, м.
static func domain_offset(off: Vector2, c: int) -> Vector2:
	var L: float = TILE[c]
	var q := Vector2(0.8 * off.x - 0.6 * off.y, 0.6 * off.x + 0.8 * off.y) if c == 1 else off
	return Vector2(fposmod(q.x, L), fposmod(q.y, L))


## WT9: сдвиг памяти пены каскада c (целые тексели плитки) при смене смещения мира с from на to.
static func foam_texel_shift(from: Vector2, to: Vector2, c: int) -> Vector2i:
	var d := to - from
	var L: float = TILE[c]
	var q := Vector2(0.8 * d.x - 0.6 * d.y, 0.6 * d.x + 0.8 * d.y) if c == 1 else d
	return Vector2i(posmod(roundi(fposmod(q.x, L) / L * N), N), posmod(roundi(fposmod(q.y, L) / L * N), N))


func _img_uniform(binding: int, rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u.binding = binding
	u.add_id(rid)
	return u


func _init_rd() -> void:
	var names := ["spectrum", "evolve", "fft", "assemble", "mips"]
	var shaders := {}
	for nm in names:
		var s := _shader("res://addons/terra_water/shaders/fft/%s.glsl" % nm)
		if not s.is_valid():
			return
		shaders[nm] = s
		_pipe[nm] = _rd.compute_pipeline_create(s)
	_shaders = shaders
	var F32 := RenderingDevice.DATA_FORMAT_R32_SFLOAT
	var F32x4 := RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	var F16x4 := RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	# E6: состояние спектра, рабочий буфер FFT и копии для физики пишет и асинхронный шаг
	_amp = _tex(N, N, CASCADES, 1, F32, true, true)   # W23: 4 слоя (c3 - рябь)
	_fft = _tex(N, N, CASCADES * 3, 1, F32x4, true, true)
	_disp = _tex(N, N, CASCADES, MIP_COUNT, F16x4)
	_deriv = _tex(N, N, CASCADES, MIP_COUNT, F16x4)
	for c in 2:
		_phys.append(_tex(P * 2, P, 1, 1, F32x4, false, true))
	_sets["spectrum"] = _rd.uniform_set_create([_img_uniform(0, _amp)], shaders["spectrum"], 0)
	_sets["evolve"] = _rd.uniform_set_create([_img_uniform(0, _amp), _img_uniform(1, _fft)], shaders["evolve"], 0)
	_sets["fft"] = _rd.uniform_set_create([_img_uniform(0, _fft)], shaders["fft"], 0)
	var target := _make_target(_disp, _deriv)
	_slices.append_array(target["slices"])
	_assemble_sets.assign(target["assemble"])
	_mip_sets.assign(target["mips"])
	disp_texture = Texture2DArrayRD.new()
	disp_texture.texture_rd_rid = _disp
	deriv_texture = Texture2DArrayRD.new()
	deriv_texture.texture_rd_rid = _deriv
	if TerraWaterFeatures.mariner:
		# прошлый кадр читает только вершинный шейдер - каскады геометрии (W23: без ряби)
		_disp_prev = _tex(N, N, GEO_CASCADES, MIP_COUNT, F16x4)
		_deriv_prev = _tex(N, N, GEO_CASCADES, MIP_COUNT, F16x4)
		disp_prev_texture = Texture2DArrayRD.new()
		disp_prev_texture.texture_rd_rid = _disp_prev
		deriv_prev_texture = Texture2DArrayRD.new()
		deriv_prev_texture.texture_rd_rid = _deriv_prev
	gpu_ready = true


## Цель шага FFT: срезы (слой каскада, мип) для записи - storage-образ должен смотреть на один мип - и наборы
## uniform сборки (assemble) и мипов. Наборы, зависящие от срезов, освобождаются вместе с ними.
func _make_target(disp: RID, deriv: RID) -> Dictionary:
	var dsl := []   # [c][m]
	var vsl := []
	var slices: Array[RID] = []
	for c in CASCADES:
		var dr: Array[RID] = []
		var vr: Array[RID] = []
		for m in MIP_COUNT:
			dr.append(_rd.texture_create_shared_from_slice(RDTextureView.new(), disp, c, m, 1, RenderingDevice.TEXTURE_SLICE_2D))
			vr.append(_rd.texture_create_shared_from_slice(RDTextureView.new(), deriv, c, m, 1, RenderingDevice.TEXTURE_SLICE_2D))
		dsl.append(dr)
		vsl.append(vr)
		slices.append_array(dr)
		slices.append_array(vr)
	var assemble: Array[RID] = []
	var mips: Array[RID] = []
	for c in CASCADES:
		assemble.append(_rd.uniform_set_create([_img_uniform(0, _fft), _img_uniform(1, dsl[c][0]),
			_img_uniform(2, vsl[c][0]), _img_uniform(3, _phys[0]), _img_uniform(4, _phys[1])], _shaders["assemble"], 0))
		for m in MIP_COUNT - 1:
			mips.append(_rd.uniform_set_create([_img_uniform(0, dsl[c][m]), _img_uniform(1, dsl[c][m + 1])], _shaders["mips"], 0))
			mips.append(_rd.uniform_set_create([_img_uniform(0, vsl[c][m]), _img_uniform(1, vsl[c][m + 1])], _shaders["mips"], 0))
	return {"disp": disp, "deriv": deriv, "slices": slices, "assemble": assemble, "mips": mips}


## E6: рабочие цели асинхронного шага (создаются при первом асинхронном кадре, на потоке рендера).
func _ensure_work() -> void:
	if not _work.is_empty():
		return
	var F16x4 := RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	for i in 2:
		_work.append(_make_target(_tex(N, N, CASCADES, MIP_COUNT, F16x4, true, true), _tex(N, N, CASCADES, MIP_COUNT, F16x4, true, true)))


## E6: чётность кадра движка - общая для всех асинхронных шагов кадра (FFT пишет _work[чётность]).
static func frame_parity() -> int:
	return Engine.get_process_frames() % 2


## E6: смещения/производные асинхронного шага этого кадра (parity = номер кадра % 2) - для других асинхронных
## шагов того же кадра (брызги). RID() - рабочих целей ещё нет. Поток рендера.
func work_disp(parity: int) -> RID:
	return _work[parity]["disp"] if _work.size() == 2 else RID()


func work_deriv(parity: int) -> RID:
	return _work[parity]["deriv"] if _work.size() == 2 else RID()


## Границы полос между каскадами по |k| (рад/м): x - c0|c1, y - c1|c2 (каскад c+1 берёт волны короче 4 своих плиток),
## z - c2|c3 (λ = SPLIT_FINE; это же верх гравитационных каскадов - по нему нормируется Hs, _alpha_for), w - верх
## ряби c3 (λ = RIPPLE_LAMBDA_MIN). Полосы смыкаются без зазоров и перекрытий: каскад c держит [band[c-1], band[c]).
func _bands() -> Vector4:
	return band_edges()


static func band_edges() -> Vector4:
	return Vector4(TAU / TILE[1] * 4.0, TAU / TILE[2] * 4.0, TAU / SPLIT_FINE, TAU / RIPPLE_LAMBDA_MIN)


## [kmin, kmax) каскада c - как в spectrum.glsl.
static func band_of(c: int) -> Vector2:
	var b := band_edges()
	return Vector2(0.0 if c == 0 else b[c - 1], b[c])


## W23: капиллярно-гравитационная дисперсия ω² = (g k + σ/ρ k³)·tanh(k h) - как в spectrum.glsl и evolve.glsl
## (для волн длиннее ~10 см поправка натяжения < 1 %, для 4.5 см ~+7 % к ω).
## W26: sigma - поверхностное натяжение по температуре и солёности (WaterHeat.surface_tension), по умолчанию 0.074.
static func dispersion(k: float, depth: float, rho := 1025.0, sigma := SURFACE_TENSION) -> float:
	return sqrt((9.81 * k + sigma / rho * k * k * k) * tanh(minf(k * depth, 20.0)))


## dω/dk (групповая скорость) для перевода S(ω) -> S(k), как spectrum.glsl. W24: полная, с производной tanh(kh) -
## на мелководье без неё энергия завышалась в 1/(2kh)-подобное число раз (на глубине kh >> 1 члена нет).
static func dispersion_dk(k: float, depth: float, rho := 1025.0, sigma := SURFACE_TENSION) -> float:
	var kh := minf(k * depth, 20.0)
	var t := tanh(kh)
	var sr := sigma / rho
	var a := (9.81 + 3.0 * sr * k * k) * t + (9.81 * k + sr * k * k * k) * depth * (1.0 - t * t)
	return a / (2.0 * maxf(dispersion(k, depth, rho, sigma), 1e-6))


# ---------------- W24: мелководье (TMA) ----------------
const DEEP := 10000.0          ## «глубокая вода» по умолчанию для статических функций спектра
const BREAK_HS := 0.55         ## W24: внешний предел обрушения по глубине, Hs <= BREAK_HS * h (как раньше)

## W24: множитель Китайгородского φ(ω, h) спектра TMA (Bouws et al. 1985; кусочное приближение Thompson & Vincent
## 1983): ω_h = ω·√(h/g); 0.5·ω_h² при ω_h <= 1, 1 - 0.5·(2 - ω_h)² при 1 < ω_h < 2, 1 дальше. Глубоко -> 1;
## на мелководье гасит длинные волны (насыщение спектра по глубине). Как spectrum.glsl.
static func tma_phi(w: float, h: float) -> float:
	var wh := w * sqrt(maxf(h, 0.01) / 9.81)
	if wh <= 1.0:
		return 0.5 * wh * wh
	if wh < 2.0:
		return 1.0 - 0.5 * (2.0 - wh) * (2.0 - wh)
	return 1.0


## W24: волновое число гравитационной волны частоты ω на глубине h (обратная к ω² = g k tanh(kh), Ньютон).
static func wavenumber(w: float, h: float) -> float:
	var k0 := w * w / 9.81
	if k0 * h > 20.0:
		return k0
	var k := k0 / sqrt(maxf(tanh(k0 * h), 1e-6))
	for i in 4:
		var t := tanh(k * h)
		var f := 9.81 * k * t - w * w
		var df := 9.81 * t + 9.81 * k * h * (1.0 - t * t)
		k = maxf(k - f / maxf(df, 1e-9), 1e-6)
	return k


## W24: частота гравитационной волны по |k| на глубине h (границы полос каскадов в ω).
static func omega_g(k: float, h: float) -> float:
	return sqrt(9.81 * k * tanh(minf(k * h, 20.0)))


## W24: границы полос каскадов геометрии в ω на глубине h: [нижняя c0, c0|c1, c1|c2, верх c2 (λ 0.5 м)].
static func band_omegas(h: float) -> Array:
	var b := band_edges()
	return [omega_g(TAU / TILE[0], h), omega_g(b.x, h), omega_g(b.y, h), omega_g(b.z, h)]


## W24: ключ глубины для кэшей (1 % шаг по логарифму; глубже 1 км - глубоко) и сама глубина ключа.
static func depth_key(h: float) -> float:
	if h >= 1000.0:
		return DEEP
	return exp(snappedf(log(maxf(h, 0.05)), 0.01))


## W24: доля дисперсии спектра TMA от глубоководного JONSWAP с тем же масштабом alpha в полосах каскадов:
## ∫ J φ dω по полосе на глубине h / ∫ J dω по глубоководной полосе. Hs_мелко = Hs_глубоко · √доли.
static func tma_ratio(wp: float, gamma: float, h: float) -> float:
	var hk := depth_key(h)
	if hk >= DEEP:
		return 1.0
	var bh := band_omegas(hk)
	var bd := band_omegas(DEEP)
	return _spec_int(wp, gamma, bh[0], bh[3], hk) / maxf(_spec_int(wp, gamma, bd[0], bd[3], DEEP), 1e-12)


## W24: значительная высота волн на глубине h (TMA) из глубоководной hs0; внешний предел - обрушение
## Hs <= BREAK_HS · h. ocean.target_hs (ветровое море) и зыбь (OceanFFT) - одной функцией.
static func depth_limited_hs(hs0: float, wp: float, gamma: float, h: float) -> float:
	return minf(hs0 * sqrt(tma_ratio(wp, gamma, h)), BREAK_HS * maxf(h, 0.5))


## W24: усиление порога барашков на мелководье (волны круче): 1 глубоко, до 1.25 при k_p h -> 0.
static func whitecap_shallow_gain(wp: float, h: float) -> float:
	var kh := minf(wavenumber(wp, maxf(h, 0.5)) * maxf(h, 0.5), 20.0)
	return 1.0 + 0.25 * (1.0 - tanh(kh))


## W23: переход масштаба спектра в полосе ряби: у границы c2|c3 - масштаб ветрового моря (спектр непрерывен),
## с 2·k_границы - масштаб ряби (как в spectrum.glsl).
static func ripple_blend(k: float) -> float:
	var kb := TAU / SPLIT_FINE
	return smoothstep(kb, 2.0 * kb, k)


## W23: целевая дисперсия наклонов ряби (c3): доля RIPPLE_MSS_SHARE от Кокса-Манка (чистая вода,
## mss = 0.003 + 0.00512 U); в штиль - гладь (0 при U = 0, полностью с ~2.5 м/с, 2 балла).
static func ripple_target_mss(u: float) -> float:
	return RIPPLE_MSS_SHARE * (0.003 + 0.00512 * maxf(u, 0.0)) * smoothstep(0.3, 2.5, u)


## W23: моменты наклона полосы ряби на единицу масштаба: x - часть с масштабом ветрового моря (переход у границы),
## y - часть с масштабом ряби, с капиллярным хвостом (кривизна растёт к капиллярной области как c_границы / c(k),
## Elfouhaily 1997). Дисперсия наклонов c3 = a_wind·x + ripple_alpha·y. Глубокая вода (рябь короче 0.5 м).
static var _ripple_cache := {}
static func _ripple_moments(wp: float, rho := 1025.0, sigma := SURFACE_TENSION) -> Vector2:
	var key := Vector3(snappedf(wp, 0.0005), snappedf(rho, 1.0), snappedf(sigma, 0.0002))
	if _ripple_cache.has(key):
		return _ripple_cache[key]
	var b := band_edges()
	var cb := dispersion(b.z, 1000.0, key.y, key.z) / b.z
	var acc := Vector2.ZERO
	var steps := 240
	var l0 := log(b.z)
	var l1 := log(b.w)
	for i in steps:
		var ka := exp(lerpf(l0, l1, float(i) / steps))
		var kb := exp(lerpf(l0, l1, float(i + 1) / steps))
		var k := (ka + kb) * 0.5
		var w := dispersion(k, 1000.0, key.y, key.z)
		var f := k * k * _jonswap(w, key.x, 3.3) * dispersion_dk(k, 1000.0, key.y, key.z) * (kb - ka)
		var s := ripple_blend(k)
		acc += Vector2((1.0 - s) * f, s * f * cb / (w / k))
	if _ripple_cache.size() > 256:
		_ripple_cache.clear()
	_ripple_cache[key] = acc
	return acc


## W23: наклон смещённой поверхности s' = A^-T s - копия assemble.glsl (для тестов): s = (∂h/∂x, ∂h/∂z),
## a_xx = ∂Dx/∂x, a_zz = ∂Dz/∂z, a_xz = ∂Dx/∂z, a_zx = ∂Dz/∂x; det от DET_MIN + DET_W вниз плавно (C1) к DET_MIN,
## |s'| мягко <= SLOPE_MAX.
const DET_MIN := 0.2
const DET_W := 0.15
const SLOPE_MAX := 3.5
static func displaced_slope(s: Vector2, a_xx: float, a_zz: float, a_xz: float, a_zx: float) -> Vector2:
	var j := (1.0 + a_xx) * (1.0 + a_zz) - a_xz * a_zx
	var jc := j if j >= DET_MIN + DET_W else DET_MIN + DET_W * exp((j - DET_MIN - DET_W) / DET_W)
	var sp := Vector2((1.0 + a_zz) * s.x - a_zx * s.y, (1.0 + a_xx) * s.y - a_xz * s.x) / jc
	var m := sp.length() / SLOPE_MAX
	return sp / sqrt(sqrt(1.0 + m * m * m * m))


## W23: масштаб спектра ряби: дисперсия наклонов c3 = target (не меньше четверти target из самой ряби).
static func ripple_alpha_for(target: float, a_wind: float, m: Vector2) -> float:
	if target <= 0.0 or m.y <= 0.0:
		return 0.0
	return maxf(target - a_wind * m.x, 0.25 * target) / m.y


static func _jonswap(w: float, wp: float, gamma: float) -> float:
	var r := wp / w
	var s := pow(w, -5.0) * exp(-1.25 * r * r * r * r)
	var sigma := 0.07 if w <= wp else 0.09
	var d := (w - wp) / (sigma * wp)
	return s * pow(gamma, exp(-0.5 * d * d))


## Масштаб alpha такой, что дисперсия (интеграл спектра) = Hs^2/16 в полосе, которую держат каскады.
## W24: спектр TMA - JONSWAP × φ(ω, h); глубина в ключе кэша.
static var _integral_cache := {}

## Интеграл cos^n по полукругу (-π/2..π/2), с кэшем.
static var _cos_cache := {}
static func _cos_int(n: float) -> float:
	var key := snappedf(n, 0.01)
	if _cos_cache.has(key):
		return _cos_cache[key]
	var acc := 0.0
	var steps := 256
	for i in steps:
		var th := -PI * 0.5 + (i + 0.5) * PI / steps
		acc += pow(cos(th), key) * PI / steps
	_cos_cache[key] = acc
	return acc


static func _alpha_for(hs: float, wp: float, gamma: float, wmin: float, wmax: float, depth := DEEP) -> float:
	if hs <= 0.001:
		return 0.0
	return (hs * hs / 16.0) / maxf(_spec_int(wp, gamma, wmin, wmax, depth_key(depth)), 1e-12)


## ∫ J(ω)·φ(ω, h) dω по [wmin, wmax] на единицу alpha (W24: TMA). Интеграл не зависит от Hs - считаем раз на
## (пик, гамма, полоса, глубина), а не 2 раза в кадр (~1 мс).
static func _spec_int(wp: float, gamma: float, wmin: float, wmax: float, hk: float) -> float:
	var key := [snappedf(wp, 0.0005), gamma, snappedf(wmin, 0.0005), snappedf(wmax, 0.0005), hk]
	var acc: float = _integral_cache.get(key, -1.0)
	if acc < 0.0:
		var steps := 400
		acc = 0.0
		var lw0 := log(wmin)
		var lw1 := log(wmax)
		var wpk: float = key[0]
		for i in steps:
			var w0 := exp(lerpf(lw0, lw1, float(i) / steps))
			var w1 := exp(lerpf(lw0, lw1, float(i + 1) / steps))
			var w := (w0 + w1) * 0.5
			acc += _jonswap(w, wpk, gamma) * tma_phi(w, hk) * (w1 - w0)
		if _integral_cache.size() > 512:
			_integral_cache.clear()
		_integral_cache[key] = acc
	return acc


## W22: дисперсия наклона (= дисперсия дивергенции горизонтального смещения при остроте 1) спектра JONSWAP в полосе
## частот [w0, w1] на единицу alpha: ∫ k² S(ω) dω, k = ω²/g (глубоко). Кэш как у _alpha_for.
static var _slope_cache := {}
## W24: на глубине h - спектр TMA (× φ) и k(ω, h) конечной глубины (на мелководье волна той же частоты короче).
static func _slope_moment(wp: float, gamma: float, w0: float, w1: float, depth := DEEP) -> float:
	var hk := depth_key(depth)
	var key := [snappedf(wp, 0.0005), gamma, snappedf(w0, 0.0005), snappedf(w1, 0.0005), hk]
	var acc: float = _slope_cache.get(key, -1.0)
	if acc >= 0.0:
		return acc
	acc = 0.0
	if w1 > w0:
		var steps := 200
		var lw0 := log(w0)
		var lw1 := log(w1)
		var wpk: float = key[0]
		for i in steps:
			var a := exp(lerpf(lw0, lw1, float(i) / steps))
			var b := exp(lerpf(lw0, lw1, float(i + 1) / steps))
			var w := (a + b) * 0.5
			var k := wavenumber(w, hk)
			acc += k * k * _jonswap(w, wpk, gamma) * tma_phi(w, hk) * (b - a)
	if _slope_cache.size() > 512:
		_slope_cache.clear()
	_slope_cache[key] = acc
	return acc


## W22: предел остроты. Поверхность выворачивается (якобиан < 0), где дивергенция горизонтального смещения < -1.
## Она - гауссова с σ = sqrt(Σ по каскадам (острота_c)² · дисперсия наклона_c) (+ вклад наклона гребня), поэтому
## общая острота ограничивается так, чтобы σ <= FOLD_SIGMA: перехлёстов единицы процента площади при любом ветре и
## ползунках. Масштаб - один на всё море (не по месту: множитель, меняющийся по месту, сам рождает складки).
const FOLD_SIGMA := 0.38    ## правка 31.10: было 0.45 - вывернутых треугольников у камеры в 8-12 баллов ~0.11-0.14 %, с 0.38 ~0.03 %
const GEO_FINE := 0.35
const GEO_FINE_MIN := 0.25   ## W8: нижний предел остроты c2 в геометрии (geo_fine_chop)
var chop_limit := 1.0     ## доля остроты после ограничения (1 - не ограничена), для отладки и тестов
## W8: множитель горизонтального смещения мелкого каскада c2 в вершинах (униформа geo_c2_chop). Предел складок
## (_fold_limit) считает c2 с весом GEO_FINE: раньше сетка у камеры была грубее 0.5 м и c2 в геометрию почти не
## попадал. Теперь (кольца по экрану) у камеры c2 в вершинах целиком - σ дивергенции геометрии там =
## σ(c0, c1) + g²·σ²(c2) с полным весом; g выбирается так, чтобы она не превышала FOLD_SIGMA (в штиль и
## умеренное море запас есть - g = 1; в шторм, когда предел работает, g ~ sqrt(GEO_FINE) ~ 0.6). Глобально (не по
## месту - множитель по месту сам рождает складки); вдали c2 из геометрии уходит по весу каскада - там g не важен.
## Нормали и пена (фрагмент, assemble) - с полной остротой, как раньше.
var geo_fine_chop := 1.0


## Слагаемые σ² дивергенции горизонтального смещения при текущих chop / lean: [c0+c1 острота, c0+c1 наклон гребня,
## c2 острота, c2 наклон] (c2 - с полным весом).
func _fold_terms(a_wind: float, wp: float, a_sw: float, wp_sw: float, wmin: float, wmax: float, depth := DEEP) -> PackedFloat64Array:
	var bo := band_omegas(depth)      # W24: границы полос в ω на этой глубине
	var we := [wmin, bo[1], bo[2], wmax]
	var a := chop_fine
	var mult := [1.0, 1.0 + 0.6 * a, 1.0 + a]     # как в evolve.glsl
	var lean_k := [1.0, 1.0, 0.5]                # как в assemble.glsl
	var r := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
	# W23: рябь (c3) - только нормали: в геометрии её нет, складок поверхности она не даёт (своя острота мала,
	# RIPPLE_CHOP, σ дивергенции ряби <~0.2) - в σ геометрии не входит
	for c in GEO_CASCADES:
		var m := a_wind * _slope_moment(wp, 3.3, we[c], we[c + 1], depth) + a_sw * _slope_moment(wp_sw, 7.0, we[c], we[c + 1], depth)
		var o := 2 if c == 2 else 0
		r[o] += pow(chop * mult[c], 2.0) * m
		r[o + 1] += pow(lean * lean_k[c], 2.0) * m * 0.5
	return r


func _fold_limit(a_wind: float, wp: float, a_sw: float, wp_sw: float, wmin: float, wmax: float, depth := DEEP) -> float:
	var t := _fold_terms(a_wind, wp, a_sw, wp_sw, wmin, wmax, depth)
	# мелкий каскад (0.5-6 м) в геометрии вдали размыт (W1: на волну нужно >= 6 вершин) - его складки в
	# основном только в нормалях и пене, поэтому в σ он входит с весом GEO_FINE (у камеры - geo_fine_chop, W8)
	var var_c := t[0] + t[2] * GEO_FINE
	var var_l := t[1] + t[3] * GEO_FINE
	var sigma := sqrt(var_c + var_l)
	if sigma <= FOLD_SIGMA:
		return 1.0
	# наклон гребня тоже ограничивается в assemble по месту, поэтому делим только остроту, оставляя ему его долю
	return clampf(sqrt(maxf(FOLD_SIGMA * FOLD_SIGMA - minf(var_l, FOLD_SIGMA * FOLD_SIGMA * 0.5), 0.0) / maxf(var_c, 1e-9)), 0.05, 1.0)


## W8: g для c2 в геометрии при уже ограниченной остроте (см. geo_fine_chop).
func _geo_fine_limit(a_wind: float, wp: float, a_sw: float, wp_sw: float, wmin: float, wmax: float, depth := DEEP) -> float:
	var t := _fold_terms(a_wind, wp, a_sw, wp_sw, wmin, wmax, depth)
	var room := FOLD_SIGMA * FOLD_SIGMA - t[0] - t[1]
	var v2 := t[2] + t[3]
	if v2 <= 1e-12 or room >= v2:
		return 1.0
	return clampf(sqrt(maxf(room, 0.0) / v2), GEO_FINE_MIN, 1.0)


func _process(delta: float) -> void:
	if not gpu_ready or ocean == null:
		return
	_frame += 1
	world_offset = ocean._world_off      # WT9: рисунок волн в мире (плавающее начало)
	var g := 9.81
	var h := maxf(ocean.depth, 0.5)
	# W24 (WX1): пик ветрового моря - художественный (открытый океан) или по разгону, что короче
	var lam_p := ocean.sea_peak_wavelength()
	var wp := sqrt(g * TAU / lam_p)
	# по ветру (разгон, Бофорт) или вручную; W24: на мелководье - спектр TMA (Hs уже с φ(ω,h)), не выше 0.55 глубины
	var hs := ocean.target_hs()
	# W24: полосы каскадов в ω на этой глубине; alpha нормирован по ∫ JONSWAP·φ - Hs FFT == target_hs
	var bo := band_omegas(h)
	var wmin: float = bo[0]
	var wmax: float = bo[3]
	var a_wind := _alpha_for(hs, wp, 3.3, wmin, wmax, h)
	var sw: Array = ocean.swell_params()
	var wp_sw := sqrt(g * TAU / float(sw[2]))
	# W24: зыбь - тот же множитель глубины (TMA) и предел обрушения
	var hs_sw := depth_limited_hs(float(sw[1]), wp_sw, 7.0, h)
	var a_sw := _alpha_for(hs_sw, wp_sw, 7.0, wmin, wmax, h)
	var wd := ocean.wind_dir.normalized()
	var sd: Vector2 = (sw[0] as Vector2).normalized()
	chop = lerpf(0.6, 1.15, ocean.storm()) * ocean.chop_scale
	# W20: штормовая угловатость - веер коротких волн, острота мелких каскадов, наклон гребня вперёд
	var st := ocean.storm()
	spread_falloff = lerpf(0.4, 2.5, st) * ocean.wave_facets
	# W22: выше 100 % острота растёт втрое медленнее - иначе мелкие каскады перехлёстываются (складки, пена-мусор)
	chop_fine = 0.45 * st * (minf(ocean.wave_facets, 1.0) + 0.33 * maxf(ocean.wave_facets - 1.0, 0.0))
	lean = 0.22 * st * st * ocean.wave_lean
	# W17: порог сжатия (whitecap) и скорость набора пены - от шторма и панели (Whitecap, Foam)
	chop_limit = _fold_limit(a_wind, wp, a_sw, wp_sw, wmin, wmax, h)
	chop *= chop_limit
	geo_fine_chop = _geo_fine_limit(a_wind, wp, a_sw, wp_sw, wmin, wmax, h)    # W8
	# W23: рябь (c3) - масштаб под долю Кокса-Манка по ветру (не по Hs: художественный alpha шторма в 10+ раз выше
	# Филлипса, а в слабый ветер рябь - почти вся дисперсия наклонов); в штиль - гладь
	var u_raw := ocean.sea_wind_speed()      # SB4.2: рябь - по ветру спектра (не выше 12 баллов)
	var rho := ocean.water_density()
	# W26: натяжение и вязкость по температуре воды: σ(T, S) - в дисперсии ряби (CPU и spectrum/evolve.glsl через
	# push-константу σ/ρ), вязкое затухание 2νk² - множитель спектра ряби (1 при 15-20 °C - калибровка W23)
	var tw := ocean.water_temp()
	var sal := float(ocean.water.get("salinity", 35.0))
	# σ и ρ ряби - ступенями (0.5 мН/м ≈ 3.4 °C, 1 кг/м³): иначе медленный дрейф температуры в авто постоянно
	# сдвигал бы квантованные частоты ряби (фазы ω·t), а так - редкая незаметная смена
	sigma_water = snappedf(WaterHeat.surface_tension(tw, sal), 0.0005)
	rho = snappedf(rho, 1.0)
	ripple_visc = WaterHeat.ripple_damping(tw, sal, u_raw, rho)
	var rm := _ripple_moments(wp, rho, sigma_water)
	ripple_alpha = ripple_alpha_for(ripple_target_mss(u_raw), a_wind, rm) * ripple_visc
	ripple_gust = 1.0 - smoothstep(1.5, 6.0, u_raw)
	var we := [wmin, bo[1], bo[2], wmax]
	for c in GEO_CASCADES:
		slope_var[c] = a_wind * _slope_moment(wp, 3.3, we[c], we[c + 1], h) + a_sw * _slope_moment(wp_sw, 7.0, we[c], we[c + 1], h)
	slope_var[RIPPLE] = a_wind * rm.x + ripple_alpha * rm.y
	# W24: на мелководье волны круче - барашки при меньшем сжатии; вода (солёность, ПАВ) - сколько пены и как долго
	var fw: Dictionary = ocean.foam_water()
	foam_threshold = lerpf(0.2, 0.55, ocean.storm()) * ocean.whitecap_scale * whitecap_shallow_gain(wp, h)
	foam_decay = lerpf(1.6, 0.7, ocean.storm()) / maxf(float(fw["old_tau"]), 0.1)
	# W19: равновесная пена ~ набор * превышение порога / таяние - отношение ~8: пена держится там, где гребень
	# сжат заметно (превышение > ~0.12), а не заливает всё море
	foam_grow = 12.0 * clampf(ocean.foam_scale, 0.2, 3.0) * float(fw["whitecap"])
	# E6: асинхронный шаг показывается в следующем кадре - считаем волны на его время (сдвиг на delta)
	var async: bool = TerraWaterFeatures.async_compute_active()
	var lead: float = 0.0 if (ocean.paused or not async) else delta
	var t_mod := fposmod(ocean.render_time() + lead, PERIOD)
	var params := {
		"dt": delta, "snap": _snap or ocean.paused, "wind": Vector4(wd.x, wd.y, wp, a_wind), "swell": Vector4(sd.x, sd.y, wp_sw, a_sw),
		"t": t_mod, "sim_time": ocean.render_time() + lead, "chop": chop, "depth": h,
		"async": async, "parity": frame_parity(), "falloff": spread_falloff, "chop_fine": chop_fine, "lean": lean,
		"ripple_alpha": ripple_alpha, "rho": rho, "ripple_chop": chop * RIPPLE_CHOP, "sigma": sigma_water,
		"woff": world_offset, "woff_prev": _off_applied,
	}
	_off_applied = world_offset
	_snap = false
	RenderingServer.call_on_render_thread(_render_step.bind(params))


func _pc(values: Array) -> PackedByteArray:
	var f := PackedFloat32Array(values)
	return f.to_byte_array()


func _dispatch(name: String, uset: RID, pc: PackedByteArray, x: int, y: int, z: int) -> void:
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipe[name])
	_rd.compute_list_bind_uniform_set(cl, uset, 0)
	_rd.compute_list_set_push_constant(cl, pc, pc.size())
	_rd.compute_list_dispatch(cl, x, y, z)
	_rd.compute_list_end()


## Копия всех мипов первых layers каскадов текстуры смещений/производных (основная очередь).
func _copy_all(src: RID, dst: RID, layers: int = CASCADES) -> void:
	var sz := N
	for m in MIP_COUNT:
		for c in layers:
			_rd.texture_copy(src, dst, Vector3.ZERO, Vector3.ZERO, Vector3(sz, sz, 1), m, m, c, c)
		sz = maxi(sz / 2, 1)


func _render_step(p: Dictionary) -> void:
	var async: bool = p.get("async", false)
	var parity: int = p.get("parity", 0)
	if async:
		_ensure_work()
	# E1: прошлый кадр - до того, как FFT (или копия готового асинхронного шага) перепишет текущий
	# (если асинхронного результата нет, текущее остаётся и прошлое = текущему - векторы движения волн нулевые)
	var show_work: bool = async and _work_valid[1 - parity]
	if _disp_prev.is_valid():
		_copy_all(_disp, _disp_prev, GEO_CASCADES)     # W23: прошлый кадр - только каскады геометрии
		_copy_all(_deriv, _deriv_prev, GEO_CASCADES)
	if show_work:
		# E6: результат асинхронного шага прошлого кадра - в текстуры, которые читают шейдеры (основная очередь)
		# (W23: смещение ряби не считается - слой c3 смещений нулевой и не копируется)
		_copy_all(_work[1 - parity]["disp"], _disp, GEO_CASCADES)
		_copy_all(_work[1 - parity]["deriv"], _deriv)
		_work_valid[1 - parity] = false
	if not async:
		_work_valid = [false, false]
	var target: Dictionary = _work[parity] if async else {"assemble": _assemble_sets, "mips": _mip_sets}
	if async:
		_rd.call("async_compute_begin")
		_rd.draw_command_begin_label("Ocean FFT (async)", Color(0.3, 0.6, 1.0))
	_fft_dispatches(p, target)
	if async:
		_rd.draw_command_end_label()
		_rd.call("async_compute_end")
		_work_valid[parity] = true


func _fft_dispatches(p: Dictionary, target: Dictionary) -> void:
	var assemble_sets: Array = target["assemble"]
	var mip_sets: Array = target["mips"]
	var tile := [TILE[0], TILE[1], TILE[2], TILE[3]]
	var sr: float = float(p.get("sigma", SURFACE_TENSION)) / float(p.get("rho", 1025.0))   # W23: σ/ρ, м³/с² (W26: σ по T)
	var w: Vector4 = p["wind"]
	var s: Vector4 = p["swell"]
	var b := _bands()
	# W10: угловое распределение (ocean.wave_spread, wave_cross); нормировка - интеграл по кругу = 1
	var np: float = ocean.wave_spread
	var nm := maxf(np * 0.5, 0.5)
	var dm: float = ocean.wave_cross
	var norm_wind := 1.0 / (_cos_int(np) + dm * _cos_int(nm))
	var norm_swell := 65536.0 / (PI * 12870.0)   # 1 / интеграл cos^16 по полукругу
	_dispatch("spectrum", _sets["spectrum"], _pc(tile + [w.x, w.y, w.z, w.w, s.x, s.y, s.z, s.w,
		norm_wind, norm_swell, p["dt"], 1.0 if p["snap"] else 0.0, b.x, b.y, b.z, b.w, np, nm, dm, p.get("falloff", 0.0),
		p.get("ripple_alpha", 0.0), sr, p["depth"], float(N)]), N / 16, N / 16, CASCADES)
	var woff: Vector2 = p.get("woff", Vector2.ZERO)
	var woff_prev: Vector2 = p.get("woff_prev", woff)
	var dof := []
	for c in CASCADES:
		var o := domain_offset(woff, c)
		dof.append_array([o.x / float(TILE[c]), o.y / float(TILE[c])])
	_dispatch("evolve", _sets["evolve"], _pc(tile + [p["t"], TAU / PERIOD, p["chop"], float(seed_value), p["depth"], p.get("chop_fine", 0.0), float(N), sr,
		p.get("ripple_chop", 0.0), 0.0, 0.0, 0.0] + dof), N / 16, N / 16, CASCADES)
	# W23: слои FFT: 3 на каскад (смещения+высота, наклоны+производные смещения, производная+скорости). У ряби (c3)
	# нужны только наклоны и производные смещения (слои 1-2): слой 0 ряби не преобразуется (x - вертикально, y - первый слой)
	for v in 2:
		_dispatch("fft", _sets["fft"], PackedInt32Array([v, 0, 0, 0]).to_byte_array(), 1, N, GEO_CASCADES * 3)
		_dispatch("fft", _sets["fft"], PackedInt32Array([v, RIPPLE * 3 + 1, 0, 0]).to_byte_array(), 1, N, 2)
	for c in CASCADES:
		var fs := foam_texel_shift(woff_prev, woff, c) if woff_prev != woff else Vector2i.ZERO
		_dispatch("assemble", assemble_sets[c], _pc([p["dt"], foam_decay, foam_threshold, foam_grow, float(N), float(P), float(c), float(fs.x),
			w.x, w.y, p.get("lean", 0.0), float(fs.y)]), N / 16, N / 16, 1)
	for c in CASCADES:
		var size := N
		for m in MIP_COUNT - 1:
			size = maxi(size / 2, 1)
			var pc := PackedInt32Array([size, 0, 0, 0]).to_byte_array()
			var groups := maxi((size + 7) / 8, 1)
			var base := (c * (MIP_COUNT - 1) + m) * 2
			if c != RIPPLE:      # W23: смещения ряби нет - только мипы производных
				_dispatch("mips", mip_sets[base], pc, groups, groups, 1)
			_dispatch("mips", mip_sets[base + 1], pc, groups, groups, 1)
	# чтение для физики: не чаще одного запроса в полёте на каскад
	for c in 2:
		if not _pending[c]:
			_pending[c] = true
			_pending_time[c] = p["sim_time"]
			_pending_off[c] = woff
			_rd.texture_get_data_async(_phys[c], 0, _on_phys.bind(c))


func _on_phys(data: PackedByteArray, c: int) -> void:
	var f := data.to_float32_array()
	_mutex.lock()
	phys_data[c] = f
	phys_time[c] = _pending_time[c]
	phys_off[c] = _pending_off[c]
	_pending[c] = false
	phys_ready = phys_data[0].size() >= P * P * 8 and phys_data[1].size() >= P * P * 8
	_mutex.unlock()


## Сумма каскадов 0 и 1 в невозмущённой точке (px, pz): смещение и скорость воды.
## Возвращает [dx, dy, dz, vx, vy, vz] в out (без выделений).
func sample_raw(px: float, pz: float, out: PackedFloat32Array) -> void:
	for i in 6:
		out[i] = 0.0
	for c in 2:
		var arr: PackedFloat32Array = phys_data[c]
		var L: float = TILE[c]
		# WT9: данные сняты при смещении мира phys_off - точка в их координатах (сдвиг начала, пока чтение в пути)
		var dw := world_offset - phys_off[c]
		var sx := px + dw.x
		var sz := pz + dw.y
		# W27.4: каскад 1 - в повёрнутых координатах (3-4-5, shaders/fft_domain.gdshaderinc); векторы - обратно
		var qx := 0.8 * sx - 0.6 * sz if c == 1 else sx
		var qz := 0.6 * sx + 0.8 * sz if c == 1 else sz
		var fx := fposmod(qx / L, 1.0) * P - 0.5
		var fz := fposmod(qz / L, 1.0) * P - 0.5
		var x0 := int(floor(fx))
		var z0 := int(floor(fz))
		var tx := fx - x0
		var tz := fz - z0
		var xa := posmod(x0, P)
		var xb := posmod(x0 + 1, P)
		var za := posmod(z0, P)
		var zb := posmod(z0 + 1, P)
		var w00 := (1.0 - tx) * (1.0 - tz)
		var w10 := tx * (1.0 - tz)
		var w01 := (1.0 - tx) * tz
		var w11 := tx * tz
		var row := P * 2
		var i00 := (za * row + xa) * 4
		var i10 := (za * row + xb) * 4
		var i01 := (zb * row + xa) * 4
		var i11 := (zb * row + xb) * 4
		var o := P * 4   # правая половина: vx, vz
		var dx := arr[i00] * w00 + arr[i10] * w10 + arr[i01] * w01 + arr[i11] * w11
		var dy := arr[i00 + 1] * w00 + arr[i10 + 1] * w10 + arr[i01 + 1] * w01 + arr[i11 + 1] * w11
		var dz := arr[i00 + 2] * w00 + arr[i10 + 2] * w10 + arr[i01 + 2] * w01 + arr[i11 + 2] * w11
		var vy := arr[i00 + 3] * w00 + arr[i10 + 3] * w10 + arr[i01 + 3] * w01 + arr[i11 + 3] * w11
		var vx := arr[i00 + o] * w00 + arr[i10 + o] * w10 + arr[i01 + o] * w01 + arr[i11 + o] * w11
		var vz := arr[i00 + o + 1] * w00 + arr[i10 + o + 1] * w10 + arr[i01 + o + 1] * w01 + arr[i11 + o + 1] * w11
		if c == 1:
			var rx := 0.8 * dx + 0.6 * dz
			dz = -0.6 * dx + 0.8 * dz
			dx = rx
			var ux := 0.8 * vx + 0.6 * vz
			vz = -0.6 * vx + 0.8 * vz
			vx = ux
		out[0] += dx
		out[1] += dy
		out[2] += dz
		out[3] += vx
		out[4] += vy
		out[5] += vz


func data_age(now: float) -> float:
	return now - minf(phys_time[0], phys_time[1])


func _exit_tree() -> void:
	if ocean != null and ocean.fft == self:
		ocean.fft = null          # и без GPU (headless): море не держит ссылку на выгруженный узел
	if _rd == null:
		return
	var rd := _rd
	# порядок: срезы (с зависящими наборами) -> текстуры -> шейдеры (с конвейерами)
	var order: Array = _slices.duplicate()
	for w in _work:
		order.append_array(w["slices"])
	order.append_array([_amp, _fft, _disp, _deriv, _disp_prev, _deriv_prev])
	for w in _work:
		order.append_array([w["disp"], w["deriv"]])
	order.append_array(_phys + _rids)
	gpu_ready = false
	# материал не должен ссылаться на освобождаемые текстуры
	if ocean != null and ocean.fft == self:
		ocean.fft = null
	if disp_texture:
		disp_texture.texture_rd_rid = RID()
	if deriv_texture:
		deriv_texture.texture_rd_rid = RID()
	for t in [disp_prev_texture, deriv_prev_texture]:
		if t:
			t.texture_rd_rid = RID()
	RenderingServer.call_on_render_thread(func():
		for r in order:
			if r.is_valid():
				rd.free_rid(r))
