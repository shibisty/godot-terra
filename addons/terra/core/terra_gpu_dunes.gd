class_name TerraGpuDunes
extends RefCounted
## V2: дюны на видеокарте (shaders/terra_dunes.glsl): модель terracore dunes.cpp (Вернер 1995) по схеме переноса на
## GPU Taylor & Keyser 2023 (целые плиты, атомарное сложение, осыпание проходами). Окно — область пера (маска), как
## TerraGpuErosion: песок — только под маской, вне контура рельеф не меняется. Параметры — как у CPU (TerraDunes
## defaults: sand, sand_noise, jump, p_sand, p_bare, repose, shadow, iters, cycle; winds [[куда°, доля]…]).
## Звёздчатые (star) — построение без автомата, остаются на процессоре.

const SHADER := "res://addons/terra/shaders/terra_dunes.glsl"
const DEFAULTS := {"sand": 6.0, "sand_noise": 0.5, "slab": 0.0, "jump": 5.0, "p_sand": 0.6, "p_bare": 0.4,
	"repose": 34.0, "shadow": 15.0, "cycle": 20, "seed": 1, "winds": [[0.0, 1.0]],
	"kc": 0.25,              ## Taylor & Keyser 2023: доля превышения над откосом, уходящая за проход осыпания
	"aval_passes": 16}       ## проходов осыпания за свип (у Taylor & Keyser — 50 за кадр; допущение V2)

var world: TerraWorld
var ctx := {}
var params := DEFAULTS.duplicate(true)
var snap := {}
var steps := 0               ## свипов
var last_ms := 0.0
var _k: TerraGpuKernel
var _h0 := PackedFloat32Array()
var _bed := PackedFloat32Array()
var _mask := PackedFloat32Array()
var _written := PackedFloat32Array()
var _slab := 1.0


static func available() -> bool:
	return TerraGpuKernel.available() and ResourceLoader.exists(SHADER)


func _init(p_world: TerraWorld, level: int, rect: Rect2, mask := PackedFloat32Array(), p_params := {}) -> void:
	world = p_world
	params.merge(p_params, true)
	ctx = TerraAreaOps.gather(world, TerraAreaOps.region_of(world, level, rect))
	var w: int = ctx["w"]
	var h: int = ctx["h"]
	var n := w * h
	var hv: PackedFloat32Array = ctx["hv"]
	_h0 = hv.duplicate()
	_written = hv.duplicate()
	_mask = mask.duplicate() if mask.size() == n else PackedFloat32Array()
	if _mask.is_empty():
		_mask.resize(n)
		_mask.fill(1.0)
	_bed = hv.duplicate()
	for k in n:
		if is_nan(_bed[k]):
			_bed[k] = 0.0
			_mask[k] = 0.0
	var sp: float = ctx["sp"]
	_slab = float(params["slab"]) if float(params["slab"]) > 0.0 else sp * 0.25
	var zi := PackedInt32Array()
	zi.resize(n)
	var zf := PackedFloat32Array()
	zf.resize(n)
	_k = TerraGpuKernel.new(SHADER, [_bed.to_byte_array(), zi.to_byte_array(), zi.to_byte_array(), _mask.to_byte_array(),
		zf.to_byte_array(), zf.to_byte_array(), zi.to_byte_array()])
	if ok():
		_run([[_push(0, 0, Vector2.RIGHT), _gx(), _gz()]])


func ok() -> bool:
	return _k != null and _k.ok()


func _gx() -> int:
	return ceili(float(ctx["w"]) / 8.0)


func _gz() -> int:
	return ceili(float(ctx["h"]) / 8.0)


func _push(pass_id: int, sweep: int, wind: Vector2) -> PackedByteArray:
	var pb := StreamPeerBuffer.new()
	pb.put_32(int(ctx["w"]))
	pb.put_32(int(ctx["h"]))
	pb.put_32(pass_id)
	pb.put_32(int(params["seed"]))
	pb.put_32(sweep)
	pb.put_32(0)
	pb.put_float(wind.x)
	pb.put_float(wind.y)
	pb.put_float(float(ctx["sp"]))
	pb.put_float(_slab)
	pb.put_float(params["jump"])
	pb.put_float(params["p_sand"])
	pb.put_float(params["p_bare"])
	pb.put_float(tan(deg_to_rad(float(params["repose"]))))
	pb.put_float(tan(deg_to_rad(float(params["shadow"]))))
	pb.put_float(params["sand"])
	pb.put_float(params["sand_noise"])
	pb.put_float(params["kc"])
	pb.put_float(0.0)
	pb.put_float(0.0)
	return pb.data_array


func _run(passes: Array) -> void:
	_k.run(passes)


## Ветер свипа — как Dunes::run: режимы по долям, круг из cycle свипов.
func wind_of(sweep: int) -> Vector2:
	var winds: Array = params["winds"]
	var tot := 0.0
	for wd in winds:
		tot += maxf(0.0, float(wd[1]))
	if tot <= 0.0:
		tot = 1.0
	var cyc := float(maxi(1, int(params["cycle"])))
	var ph := fmod((sweep + 0.5) / cyc, 1.0) * tot
	var acc := 0.0
	var dir := float(winds[0][0]) if not winds.is_empty() else 0.0
	for wd in winds:
		acc += maxf(0.0, float(wd[1]))
		if ph < acc:
			dir = float(wd[0])
			break
	return Vector2(cos(deg_to_rad(dir)), sin(deg_to_rad(dir)))


func step(n: int) -> void:
	if not ok():
		return
	var t0 := Time.get_ticks_usec()
	var gx := _gx()
	var gz := _gz()
	var passes := []
	for i in n:
		var sw := steps + i
		var wd := wind_of(sw)
		passes.append([_push(4, sw, wd), gx, gz])
		passes.append([_push(1, sw, wd), gx, gz])
		passes.append([_push(2, sw, wd), gx, gz])
		for a in int(params["aval_passes"]):
			passes.append([_push(4, sw, wd), gx, gz])
			passes.append([_push(3, sw, wd), gx, gz])
	_run(passes)
	steps += n
	last_ms = (Time.get_ticks_usec() - t0) / 1000.0


## Толщина песка, м (плиты, без сглаживания).
func sand() -> PackedFloat32Array:
	var si := _k.read(1).to_int32_array()
	var out := PackedFloat32Array()
	out.resize(si.size())
	for k in si.size():
		out[k] = si[k] * _slab
	return out


## Высоты окна, м: коренной + песок (сглажено 2×3×3, как Dunes::heights); с плавным краем маски; вне — исходные.
func heights() -> PackedFloat32Array:
	var wd := Vector2.RIGHT
	_run([[_push(5, steps, wd), _gx(), _gz()], [_push(6, steps, wd), _gx(), _gz()]])
	var t := _k.read(4).to_float32_array()
	var out := PackedFloat32Array()
	out.resize(t.size())
	for k in t.size():
		var m := _mask[k]
		out[k] = _h0[k] if (m <= 0.0 or is_nan(_h0[k])) else lerpf(_h0[k], _bed[k] + t[k], m)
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
