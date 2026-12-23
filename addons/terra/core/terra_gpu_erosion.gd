class_name TerraGpuErosion
extends RefCounted
## Terra V1: рабочее окно эрозии на видеокарте (замечание пользователя 20.12: «эрозия мгновенной кистью и по
## областям, а не участком у камеры»). Окно — прямоугольник отсчётов одного уровня мира (TerraAreaOps.region_of);
## в нём слои клетки (дно, вода, взвесь, потоки 8 труб, скорость) живут на видеокарте, шаг — проходы
## shaders/terra_erosion.glsl (формулы terracore erosion.cpp, Mei 2007). Дождь и изменение дна — только под маской
## (кисть — круг, двигается каждый кадр; область — многоугольник пера с плавным краем). apply() пишет
## накопленное изменение в тайлы мира и копит снимок отмены (before — состояние до первого apply).
##
## Невидимый «рабочий объём» из ответа пользователя: окно существует, пока идёт действие (мазок, расчёт области), мир
## подгоняется под его состояние (apply каждый кадр), после — окно освобождается. Пока — столбцы (2.5D: дно, вода,
## взвесь); настоящий объём (3D-плотность, нависания) — следующий шаг V3.

const SHADER := "res://addons/terra/shaders/terra_erosion.glsl"
## Параметры по умолчанию — ErosionParams terracore (erosion.h).
const DEFAULTS := {"dt": 0.05, "rain": 0.012, "rain_noise": 0.5, "evaporation": 0.02, "capacity": 0.4,
	"dissolve": 0.3, "deposit": 0.3, "min_tilt": 0.03, "max_depth": 0.5, "max_erode": 0.05, "talus_deg": 40.0,
	"thermal_rate": 0.15, "thermal_every": 8, "sea_level": -1.0e9, "seed": 1}
const NBUF := 12

var world: TerraWorld
var ctx := {}                        ## окно: level, sp, rgx0, rgz0, w, h, tiles, coords, hv
var params := DEFAULTS.duplicate()
var snap := {}                       ## снимок отмены {before, after}
var steps := 0
var last_ms := 0.0                   ## последний step + apply, мс
var _rd: RenderingDevice
var _shader: RID
var _pipe: RID
var _bufs: Array[RID] = []
var _set: RID
var _written := PackedFloat32Array()     ## высоты окна, уже записанные в тайлы (м)
var _brush := Vector4(0, 0, -1, 0.5)     ## x, z (клетки окна), радиус (клетки), жёсткость


## Есть ли видеокарта для расчёта (в --headless нет).
static func available() -> bool:
	return RenderingServer.get_rendering_device() != null and ResourceLoader.exists(SHADER)


## Открыть окно: прямоугольник rect (мировые м) на уровне level, mask — маска области (w×h отсчётов, пусто — 1).
func _init(p_world: TerraWorld, level: int, rect: Rect2, mask := PackedFloat32Array(), p_params := {}) -> void:
	world = p_world
	params.merge(p_params, true)
	var reg := TerraAreaOps.region_of(world, level, rect)
	ctx = TerraAreaOps.gather(world, reg)
	var w: int = ctx["w"]
	var h: int = ctx["h"]
	var n := w * h
	_written = (ctx["hv"] as PackedFloat32Array).duplicate()
	_rd = RenderingServer.create_local_rendering_device()
	if _rd == null:
		push_error("TerraGpuErosion: нет видеокарты (RenderingDevice)")
		return
	var sf: RDShaderFile = load(SHADER)
	_shader = _rd.shader_create_from_spirv(sf.get_spirv())
	_pipe = _rd.compute_pipeline_create(_shader)
	var sp: float = ctx["sp"]
	var b := PackedFloat32Array()
	b.resize(n)
	var hv: PackedFloat32Array = ctx["hv"]
	var sea: float = params["sea_level"]
	for k in n:
		b[k] = (sea if is_nan(hv[k]) else hv[k]) / sp
	var zero := PackedFloat32Array()
	zero.resize(n)
	var zero8 := PackedFloat32Array()
	zero8.resize(n * 8)
	var mk := mask
	if mk.size() != n:
		mk = PackedFloat32Array()
		mk.resize(n)
		mk.fill(1.0)
	var data := [b, zero, zero, zero8, zero, zero, zero, zero, zero, zero, zero, mk]
	var uniforms: Array[RDUniform] = []
	for i in NBUF:
		var bytes: PackedByteArray = (data[i] as PackedFloat32Array).to_byte_array()
		var rid := _rd.storage_buffer_create(bytes.size(), bytes)
		_bufs.append(rid)
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		u.binding = i
		u.add_id(rid)
		uniforms.append(u)
	_set = _rd.uniform_set_create(uniforms, _shader, 0)


func ok() -> bool:
	return _rd != null and _set.is_valid()


## Кисть в мировых координатах (радиус, м; ≤ 0 — без кисти, только маска области).
func set_brush(wx: float, wz: float, radius: float, hardness := 0.5) -> void:
	var sp: float = ctx["sp"]
	_brush = Vector4(wx / sp - float(ctx["rgx0"]), wz / sp - float(ctx["rgz0"]), radius / sp, hardness)


## Содержит ли окно круг кисти с запасом margin м.
func covers(wx: float, wz: float, radius: float, margin := 0.0) -> bool:
	var sp: float = ctx["sp"]
	var x0 := float(ctx["rgx0"]) * sp
	var z0 := float(ctx["rgz0"]) * sp
	var r := radius + margin
	return wx - r >= x0 and wz - r >= z0 and wx + r <= x0 + (float(ctx["w"]) - 1.0) * sp \
		and wz + r <= z0 + (float(ctx["h"]) - 1.0) * sp


func _push(pass_id: int, seed: int) -> PackedByteArray:
	var sp: float = ctx["sp"]
	var inv := 1.0 / sp
	var pb := StreamPeerBuffer.new()
	pb.put_32(int(ctx["w"]))
	pb.put_32(int(ctx["h"]))
	pb.put_32(pass_id)
	pb.put_u32(seed)
	pb.put_float(params["dt"])
	pb.put_float(params["rain"] * inv)
	pb.put_float(params["rain_noise"])
	pb.put_float(params["evaporation"])
	pb.put_float(params["capacity"])
	pb.put_float(params["dissolve"])
	pb.put_float(params["deposit"])
	pb.put_float(params["min_tilt"])
	pb.put_float(maxf(params["max_depth"] * inv, 1e-4))
	pb.put_float(params["max_erode"] * inv)
	pb.put_float(params["sea_level"] * inv)
	pb.put_float(tan(deg_to_rad(params["talus_deg"])))
	pb.put_float(params["thermal_rate"])
	pb.put_float(_brush.x)
	pb.put_float(_brush.y)
	pb.put_float(_brush.z)
	pb.put_float(_brush.w)
	pb.put_float(0.0)
	pb.put_float(0.0)
	pb.put_float(0.0)
	return pb.data_array


## n шагов модели (одна отправка на видеокарту, ожидание конца).
func step(n: int) -> void:
	if not ok():
		return
	var t0 := Time.get_ticks_usec()
	var gx := ceili(float(ctx["w"]) / 8.0)
	var gz := ceili(float(ctx["h"]) / 8.0)
	var te: int = params["thermal_every"]
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipe)
	_rd.compute_list_bind_uniform_set(cl, _set, 0)
	for it in n:
		var seed := (steps * 2654435761) & 0xFFFFFFFF ^ int(params["seed"])
		var passes := [0, 1, 2, 3, 4, 5, 6, 7]
		if te > 0 and (steps + 1) % te == 0:
			passes.append_array([8, 9, 10])
		for p in passes:
			var pcd := _push(p, seed)
			_rd.compute_list_set_push_constant(cl, pcd, pcd.size())
			_rd.compute_list_dispatch(cl, gx, gz, 1)
			_rd.compute_list_add_barrier(cl)
		steps += 1
	_rd.compute_list_end()
	_rd.submit()
	_rd.sync()
	last_ms = (Time.get_ticks_usec() - t0) / 1000.0


## Высоты окна, м (w×h): дно + взвесь (взвесь оседает — объём не теряется; как Erosion::heights в erosion.cpp).
func heights() -> PackedFloat32Array:
	var h := _rd.buffer_get_data(_bufs[0]).to_float32_array()
	var sv := _rd.buffer_get_data(_bufs[2]).to_float32_array()
	var sp: float = ctx["sp"]
	for k in h.size():
		h[k] = (h[k] + sv[k]) * sp
	return h


## Вода окна, м (w×h) — для показа.
func water() -> PackedFloat32Array:
	var d := _rd.buffer_get_data(_bufs[1]).to_float32_array()
	var sp: float = ctx["sp"]
	for k in d.size():
		d[k] *= sp
	return d


## Изменение с прошлого apply — в тайлы мира (снимок отмены копится). Возвращает наибольшее |изменение|, м.
func apply() -> float:
	if not ok():
		return 0.0
	var t0 := Time.get_ticks_usec()
	var h := heights()
	var dh := PackedFloat32Array()
	dh.resize(h.size())
	var mx := 0.0
	for k in h.size():
		var x := h[k] - _written[k]
		dh[k] = x
		mx = maxf(mx, absf(x))
	if mx > 0.0:
		TerraAreaOps.commit(world, ctx, dh, PackedFloat32Array(), snap)
		_written = h
	last_ms += (Time.get_ticks_usec() - t0) / 1000.0
	return mx


func free_gpu() -> void:
	if _rd == null:
		return
	for r in _bufs:
		if r.is_valid():
			_rd.free_rid(r)
	_bufs.clear()
	if _shader.is_valid():
		_rd.free_rid(_shader)     # вместе с ним — конвейер и набор
	_rd.free()
	_rd = null
