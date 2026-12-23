class_name TerraGpuStreamPower
extends RefCounted
## V2: горы по стоку на видеокарте (shaders/terra_stream_power.glsl — шейдер Schott et al. 2023, MIT). Окно —
## область пера (маска), как TerraGpuErosion. Шотт считает в своём масштабе (поле 150 км на 1024 клетки, шаг
## ≈1176 м, высоты 0…1000 м; поднятие из карт 0.4…10; k = 0.0005, k_h = 200, k_d = 10, dt = 50, uplift = 0.03 —
## значения его spe_shader.glsl / main.cpp), поэтому окно считается «как у Шотта»: шаг сетки — SCHOTT_CELL,
## исходный рельеф над базисом → 0…SCHOTT_RELIEF. Карта поднятия — из исходного рельефа, как у CPU-модели (uplift.h): rel^gamma
## (+ огибающая), переведена в 0.4…10. На выходе — как у CPU: наибольший подъём над базисом = исходный × height_k.
## Отличия от CPU-модели (Fastscape, неявная): явная схема Шотта — водосбор растёт на клетку за шаг, нужны тысячи
## шагов. Показатели по умолчанию — Шотта (p_sa = 0.8, p_sl = 2). Первая версия брала шаг 146.5 м (150 км / 1024)
## и высоты × шаг/шаг окна — рельеф схлопывался и замирал, водосбор не рос; в масштабе примера Шотта (проверено на его
## hfTest2.png) — сеть долин растёт от краёв внутрь, как в статье.

const SHADER := "res://addons/terra/shaders/terra_stream_power.glsl"
## м: шаг сетки примера Шотта — Box2(0, 150 км) = квадрат 300 км (box2.h: a = c − r, b = c + r), 256 отсчётов
## (hfTest2.png) → 300 км / 255 ≈ 1176 м; высоты примера 0…1000 м
const SCHOTT_CELL := 300000.0 / 255.0
const SCHOTT_RELIEF := 1000.0
const DEFAULTS := {"k": 0.0005, "k_h": 200.0, "k_d": 10.0, "dt": 50.0, "uplift": 0.03, "p_flow": 1.0,
	"m": 0.8, "n": 2.0, "mode": 1, "gamma": 1.0, "height_k": 1.0, "uplift_frac": 1.0, "u_min": 0.4, "u_max": 10.0,
	"rough": 0.0, "seed": 1}   ## rough — карта шума k: 1 ± rough (у Шотта — карта из файла, по умолчанию единицы)

var world: TerraWorld
var ctx := {}
var params := DEFAULTS.duplicate()
var snap := {}
var steps := 0
var last_ms := 0.0
var _k: TerraGpuKernel
var _scale := 1.0               ## м мира → единицы Шотта
var _base := 0.0                ## базис (м): наименьшая высота окна
var _h0 := PackedFloat32Array()
var _mask := PackedFloat32Array()
var _written := PackedFloat32Array()


static func available() -> bool:
	return TerraGpuKernel.available() and ResourceLoader.exists(SHADER)


func _init(p_world: TerraWorld, level: int, rect: Rect2, mask := PackedFloat32Array(), p_params := {},
		envelope := {}) -> void:
	world = p_world
	params.merge(p_params, true)
	ctx = TerraAreaOps.gather(world, TerraAreaOps.region_of(world, level, rect))
	var w: int = ctx["w"]
	var h: int = ctx["h"]
	var n := w * h
	var hv: PackedFloat32Array = ctx["hv"]
	_h0 = hv.duplicate()
	_written = hv.duplicate()
	_mask = mask if mask.size() == n else PackedFloat32Array()
	if _mask.is_empty():
		_mask.resize(n)
		_mask.fill(1.0)
	else:
		_mask = _mask.duplicate()
	for k in n:
		if is_nan(hv[k]):
			_mask[k] = 0.0    # вне тайлов мира — не считаем
	var src := TerraErosionJob.envelope_add(hv, w, h, envelope) if not envelope.is_empty() else hv
	_base = INF
	var top := -INF
	for k in n:
		if not is_nan(src[k]):
			_base = minf(_base, src[k])
			top = maxf(top, src[k])
	var span := maxf(top - _base, 1e-3)
	_scale = SCHOTT_RELIEF / span
	var hf := PackedFloat32Array()
	hf.resize(n)
	var up := PackedFloat32Array()
	up.resize(n)
	var g: float = params["gamma"]
	for k in n:
		var v := _base if is_nan(src[k]) else src[k]
		hf[k] = (v - _base) * _scale
		up[k] = lerpf(params["u_min"], params["u_max"], pow(clampf((v - _base) / span, 0.0, 1.0), g))
	var ones := PackedFloat32Array()
	ones.resize(n)
	ones.fill(1.0)
	var rough: float = params["rough"]
	if rough > 0.0:
		var nz := FastNoiseLite.new()
		nz.seed = int(params["seed"])
		nz.frequency = 1.0 / 16.0          # ≈ 16 клеток окна
		nz.fractal_octaves = 3
		var x0: int = ctx["rgx0"]
		var z0: int = ctx["rgz0"]
		for j in h:
			for i in w:
				ones[j * w + i] = maxf(0.05, 1.0 + rough * nz.get_noise_2d(x0 + i, z0 + j))
	var zero := PackedFloat32Array()
	zero.resize(n)
	_k = TerraGpuKernel.new(SHADER, [hf.to_byte_array(), zero.to_byte_array(), hf.to_byte_array(), zero.to_byte_array(),
		up.to_byte_array(), ones.to_byte_array(), _mask.to_byte_array(), hf.to_byte_array()])


func ok() -> bool:
	return _k != null and _k.ok()


func _push(pass_id: int) -> PackedByteArray:
	var pb := StreamPeerBuffer.new()
	pb.put_32(int(ctx["w"]))
	pb.put_32(int(ctx["h"]))
	pb.put_32(pass_id)
	pb.put_32(int(params["mode"]))
	pb.put_float(SCHOTT_CELL)
	pb.put_float(params["uplift"] * params["uplift_frac"])
	pb.put_float(params["k"])
	pb.put_float(params["k_d"])
	pb.put_float(params["k_h"])
	pb.put_float(params["m"])
	pb.put_float(params["n"])
	pb.put_float(params["dt"])
	pb.put_float(params["p_flow"])
	pb.put_float(0.0)
	pb.put_float(0.0)
	pb.put_float(0.0)
	return pb.data_array


func step(n: int) -> void:
	if not ok():
		return
	var t0 := Time.get_ticks_usec()
	var gx := ceili(float(ctx["w"]) / 8.0)
	var gz := ceili(float(ctx["h"]) / 8.0)
	var p0 := _push(0)
	var p1 := _push(1)
	var passes := []
	for i in n:
		passes.append([p0, gx, gz])
		passes.append([p1, gx, gz])
	_k.run(passes)
	steps += n
	last_ms = (Time.get_ticks_usec() - t0) / 1000.0


## Высоты окна, м: обратно из единиц Шотта; подъём над базисом нормирован (как CPU: наибольший = исходный × height_k),
## вне маски — исходные.
func heights() -> PackedFloat32Array:
	var hf := _k.read(0).to_float32_array()
	var n := hf.size()
	var top0 := 0.0
	var top1 := 0.0
	for k in n:
		if _mask[k] > 0.0:
			top0 = maxf(top0, _h0[k] - _base if not is_nan(_h0[k]) else 0.0)
			top1 = maxf(top1, hf[k])
	var s := (top0 * float(params["height_k"]) / top1) if top1 > 1e-6 else 0.0
	var out := PackedFloat32Array()
	out.resize(n)
	for k in n:
		var m := _mask[k]
		var g := _base + hf[k] * s
		out[k] = _h0[k] if (m <= 0.0 or is_nan(_h0[k])) else lerpf(_h0[k], g, m)
	return out


func apply() -> float:
	if not ok():
		return 0.0
	var h := heights()
	var dh := PackedFloat32Array()
	dh.resize(h.size())
	var mx := 0.0
	for k in h.size():
		dh[k] = 0.0 if is_nan(h[k]) else h[k] - _written[k]
		mx = maxf(mx, absf(dh[k]))
	if mx > 0.0:
		TerraAreaOps.commit(world, ctx, dh, PackedFloat32Array(), snap)
		_written = h
	return mx


func free_gpu() -> void:
	if _k != null:
		_k.free_gpu()
		_k = null
