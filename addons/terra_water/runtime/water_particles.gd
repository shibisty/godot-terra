@tool
class_name WaterParticles
extends Node3D
## D1: GPU-частицы воды на compute (основной RenderingDevice). 65536 частиц в кольце (текстуры 256x256:
## позиция+возраст, скорость+вид/размер). Кадр: выпуск по запросам (удар носа, зелёная вода, гребень
## волны-убийцы) -> шаг (тяжесть, ветер, гибель в воде по FFT-высотам, о корпус/груз/надстройку, попадания
## в стёкла мостика) -> отрисовка экземплярами. Свободные частицы участка «срыва» сами рождаются на гребнях
## с пеной вокруг камеры при сильном ветре. Попадания в стёкла читаются на CPU и становятся каплями там,
## куда попала брызга.
## E6 (своя сборка): при активном асинхронном compute выпуск, шаг и чтение попаданий кадра N идут на вторую очередь
## GPU; после шага состояние копируется в _pos_draw/_vel_draw[N % 2], и рисуются частицы кадра N в кадре N+1
## (отрисовка не ждёт вычислений). Высоты моря - из рабочих текстур асинхронного FFT того же кадра.
## Terra (WT10, перенос Mariner scripts/fx/water_particles.gd): служебный ребёнок TerraOcean (TerraSpray выпускает
## брызги: всплески, срыв гребней ветром, волна-убийца, прибой); судна нет - столкновения с корпусом, грузом и
## стёклами (ship, panes, коробки) - крючки WATER_SHIP; свет - униформы; сдвиг плавающего начала - частицы на GPU
## (update.glsl: P.shift) и запросы в очереди переносятся.

signal glass_hits(hits: PackedFloat32Array)   ## по 4 числа: стекло, u, v, скорость

const PN := 256
const N := PN * PN
const MAX_REQ := 256
const MAX_HITS := 512
const MAX_DROPS := 128               ## W25.5: упавших в воду горстей за кадр (с hit[512])
const CREST_LEN := 20000

var gpu_ready := false
var ocean: TerraOcean
var ship: Node3D = null       ## своё судно (крючок WATER_SHIP)
var panes: Array = []          ## [{xf, size, outward}] в осях корабля
var crest_rate := 0.0          ## частиц срыва за кадр
var mist_volume := false       ## W16/W27.6: облачка пыли - объёмом (SprayVolume), спрайтами не рисуются
var spray_height := 0.0        ## до какой высоты над морем ветер держит водяную пыль/капли (шторм), м

var _rd: RenderingDevice
var _pos: RID
var _vel: RID
var _req_buf: RID
var _hit_buf: RID
var _par_buf: RID
var _dummy: RID
var _sampler: RID
var _sh_emit: RID
var _sh_upd: RID
var _p_emit: RID
var _p_upd: RID
var _set_emit: RID
var _set_upd: RID
var _bound_fft := false
var _head := CREST_LEN
var _queue: Array = []
var _hits_pending := false
var _mmi: MultiMeshInstance3D
var _mat: ShaderMaterial
var _pos_tex: Texture2DRD
var _vel_tex: Texture2DRD
## E6: копии состояния для отрисовки (кадр N пишет [N % 2]) и наборы uniform с FFT асинхронного шага по чётности
var _pos_draw := [RID(), RID()]
var _vel_draw := [RID(), RID()]
var _async_sets := [[], []]        ## [чётность] -> [набор выпуска, набор шага]
var _async_fft := [RID(), RID()]   ## с какими текстурами FFT собраны наборы
var _async_last := false           ## прошлый кадр шёл асинхронно - рисуем его копию
var _last_parity := 0
## W25.5: сортировка по дальности от камеры (shaders/particles/sort.glsl): экземпляр i рисует частицу order[i] -
## дальние первыми, смешивание «поверх» без ошибок порядка
var sort_enabled := true
var _sh_sort: RID
var _p_sort: RID
var _keys: RID
var _order: RID
var _order_tex: Texture2DRD
var _sort_sets := {}               ## RID текстуры позиций -> набор uniform


const _GLSL := {
	"res://addons/terra_water/shaders/particles/emit.glsl": preload("res://addons/terra_water/shaders/particles/emit.glsl"),
	"res://addons/terra_water/shaders/particles/update.glsl": preload("res://addons/terra_water/shaders/particles/update.glsl"),
	"res://addons/terra_water/shaders/particles/sort.glsl": preload("res://addons/terra_water/shaders/particles/sort.glsl"),
}
var _shift := Vector2.ZERO           ## WT9: сдвиг начала, ещё не применённый к частицам на GPU


## WT9: плавающее начало сдвинулось на d - частицы (на следующем шаге) и запросы в очереди на тех же местах мира.

func _init() -> void:
	if ocean == null:
		ocean = TerraOcean.current()  # WT10: созданный вне моря (тесты, игра) - море сцены

func shift_origin(d: Vector2) -> void:
	_shift += d
	for q in _queue:
		q[0] = (q[0] as Vector3) - Vector3(d.x, 0.0, d.y)


func _ready() -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return
	RenderingServer.call_on_render_thread(_init_rd)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var qm := QuadMesh.new()
	qm.size = Vector2(2, 2)
	mm.mesh = qm
	mm.instance_count = N
	# единичные трансформы (с нулевыми рендер мог отбрасывать экземпляры); позиция берётся из текстуры
	var buf := PackedFloat32Array()
	buf.resize(N * 12)
	for i in N:
		buf[i * 12] = 1.0
		buf[i * 12 + 5] = 1.0
		buf[i * 12 + 10] = 1.0
	mm.buffer = buf
	_mmi = MultiMeshInstance3D.new()
	_mmi.multimesh = mm
	_mmi.custom_aabb = AABB(Vector3(-1e5, -1e3, -1e5), Vector3(2e5, 2e3, 2e5))
	_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mat = ShaderMaterial.new()
	_mat.shader = preload("res://addons/terra_water/shaders/water_particles.gdshader")
	_mmi.material_override = _mat
	_mmi.top_level = true
	add_child(_mmi)


func _shader(path: String) -> RID:
	var f: RDShaderFile = _GLSL[path] if _GLSL.has(path) else load(path)     # Terra: без обводов судна
	var sp := f.get_spirv()
	if sp.compile_error_compute != "":
		push_error("WaterParticles: %s: %s" % [path, sp.compile_error_compute])
		return RID()
	return _rd.shader_create_from_spirv(sp)


func _init_rd() -> void:
	_sh_emit = _shader("res://addons/terra_water/shaders/particles/emit.glsl")
	_sh_upd = _shader("res://addons/terra_water/shaders/particles/update.glsl")
	if not _sh_emit.is_valid() or not _sh_upd.is_valid():
		return
	_p_emit = _rd.compute_pipeline_create(_sh_emit)
	_p_upd = _rd.compute_pipeline_create(_sh_upd)
	var fmt := RDTextureFormat.new()
	fmt.width = PN
	fmt.height = PN
	fmt.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	# E6: состояние, буферы и копии для отрисовки использует и асинхронная очередь (на стоковом Godot флаг = 0)
	fmt.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT | TerraWaterFeatures.tex_async_bit
	var init := PackedFloat32Array()
	init.resize(N * 4)
	for i in N:
		init[i * 4 + 3] = -1.0
	_pos = _rd.texture_create(fmt, RDTextureView.new(), [init.to_byte_array()])
	var zero := PackedFloat32Array()
	zero.resize(N * 4)
	_vel = _rd.texture_create(fmt, RDTextureView.new(), [zero.to_byte_array()])
	_req_buf = _rd.storage_buffer_create(16 + MAX_REQ * 48, PackedByteArray(), 0, TerraWaterFeatures.buf_async_bit)
	_hit_buf = _rd.storage_buffer_create(16 + (MAX_HITS + MAX_DROPS) * 16, PackedByteArray(), 0, TerraWaterFeatures.buf_async_bit)
	_par_buf = _rd.uniform_buffer_create(_params_size(), PackedByteArray(), TerraWaterFeatures.buf_async_bit)
	var dfmt := RDTextureFormat.new()
	dfmt.width = 1
	dfmt.height = 1
	dfmt.array_layers = 3
	dfmt.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
	dfmt.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	dfmt.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT | TerraWaterFeatures.tex_async_bit
	var z8 := PackedByteArray()
	z8.resize(8)
	_dummy = _rd.texture_create(dfmt, RDTextureView.new(), [z8, z8, z8])
	var ss := RDSamplerState.new()
	ss.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	ss.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	ss.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	ss.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	_sampler = _rd.sampler_create(ss)
	var sets := _make_sets(_dummy, _dummy)
	_set_emit = sets[0]
	_set_upd = sets[1]
	if TerraWaterFeatures.async_compute:
		var dfm := RDTextureFormat.new()
		dfm.width = PN
		dfm.height = PN
		dfm.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
		# STORAGE - их читает как изображения и объём водяной пыли (SprayVolume: _pos_tex / _vel_tex - эти копии)
		dfm.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | TerraWaterFeatures.tex_async_bit
		for i in 2:
			_pos_draw[i] = _rd.texture_create(dfm, RDTextureView.new())
			_vel_draw[i] = _rd.texture_create(dfm, RDTextureView.new())
	_pos_tex = Texture2DRD.new()
	_pos_tex.texture_rd_rid = _pos
	_vel_tex = Texture2DRD.new()
	_vel_tex.texture_rd_rid = _vel
	_sh_sort = _shader("res://addons/terra_water/shaders/particles/sort.glsl")
	if _sh_sort.is_valid():
		_p_sort = _rd.compute_pipeline_create(_sh_sort)
		_keys = _rd.storage_buffer_create(N * 8)
		var ofm := RDTextureFormat.new()
		ofm.width = PN
		ofm.height = PN
		ofm.format = RenderingDevice.DATA_FORMAT_R32_SFLOAT
		ofm.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
		var ident := PackedFloat32Array()
		ident.resize(N)
		for i in N:
			ident[i] = float(i)
		_order = _rd.texture_create(ofm, RDTextureView.new(), [ident.to_byte_array()])
		_order_tex = Texture2DRD.new()
		_order_tex.texture_rd_rid = _order
	gpu_ready = true


func _params_size() -> int:
	return (10 + 4 + 3 + 96) * 16   # 10 vec4 + mat4 + 3 vec4 (WT9: + сдвиг) + 48 + 48 vec4


func _u(type: int, binding: int, ids: Array) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = type
	u.binding = binding
	for id in ids:
		u.add_id(id)
	return u


## Наборы uniform выпуска и шага с текстурами FFT disp/deriv: [выпуск, шаг].
func _make_sets(disp: RID, deriv: RID) -> Array:
	var us := [
		_u(RenderingDevice.UNIFORM_TYPE_IMAGE, 0, [_pos]),
		_u(RenderingDevice.UNIFORM_TYPE_IMAGE, 1, [_vel]),
		_u(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 2, [_req_buf]),
		_u(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 3, [_hit_buf]),
		_u(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, 4, [_par_buf]),
		_u(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 5, [_sampler, disp]),
		_u(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 6, [_sampler, deriv]),
	]
	return [_rd.uniform_set_create(us, _sh_emit, 0), _rd.uniform_set_create(us, _sh_upd, 0)]


## E6: наборы для асинхронного шага кадра чётности parity - с рабочими текстурами асинхронного FFT того же кадра
## (их пишет та же очередь; отображаемые текстуры FFT в это время копирует основная очередь).
func _async_sets_for(parity: int) -> Array:
	var disp := _dummy
	var deriv := _dummy
	if ocean.fft and ocean.fft.gpu_ready and ocean.fft.work_disp(parity).is_valid():
		disp = ocean.fft.work_disp(parity)
		deriv = ocean.fft.work_deriv(parity)
	if _async_fft[parity] != disp or (_async_sets[parity] as Array).is_empty():
		for r in _async_sets[parity]:
			if _rd.uniform_set_is_valid(r):
				_rd.free_rid(r)
		_async_sets[parity] = _make_sets(disp, deriv)
		_async_fft[parity] = disp
	return _async_sets[parity]


## Выпуск: count частиц в точке pos со скоростью vel (разброс spread - доля скорости), kind: 0 капли, 1 пыль.
var emit_stats := {"req": 0, "dropped": 0, "particles": 0}


func emit(pos: Vector3, vel: Vector3, count: int, kind := 0, size := 0.3, spread := 0.4, jitter := 0.5) -> void:
	if not gpu_ready:
		return
	if _queue.size() >= MAX_REQ:
		emit_stats["dropped"] += 1
		return
	emit_stats["req"] += 1
	emit_stats["particles"] += count
	count = clampi(count, 1, 6000)
	# кольцо выпуска [CREST_LEN, N): старые частицы перезаписываются новыми
	if _head + count > N:
		_head = CREST_LEN
	var start := _head
	_head += count
	_queue.append([pos, vel, count, kind, size, spread, jitter, start])


func _process(delta: float) -> void:
	if ocean == null:
		return
	if _mat:
		_mat.set_shader_parameter("wind_speed", ocean.wind_speed())     # W25: диффузия облачков пыли
		_mat.set_shader_parameter("mist_volume", mist_volume)
	if not gpu_ready:
		return
	var fft_ok := ocean.fft_active()
	var rebind := fft_ok and not _bound_fft
	var cam := ocean.camera()
	var cp := cam.global_position if cam else Vector3.ZERO
	var reqs := PackedFloat32Array()
	reqs.resize(4 + MAX_REQ * 12)
	var maxc := 0
	for i in _queue.size():
		var q: Array = _queue[i]
		var o := 4 + i * 12
		var p: Vector3 = q[0]
		var v: Vector3 = q[1]
		reqs[o] = p.x; reqs[o + 1] = p.y; reqs[o + 2] = p.z; reqs[o + 3] = q[2]
		reqs[o + 4] = v.x; reqs[o + 5] = v.y; reqs[o + 6] = v.z; reqs[o + 7] = q[5]
		reqs[o + 8] = q[4]; reqs[o + 9] = q[3]; reqs[o + 10] = q[7]; reqs[o + 11] = q[6]
		maxc = maxi(maxc, q[2])
	var req_bytes := reqs.to_byte_array()
	req_bytes.encode_u32(0, _queue.size())
	var nreq := _queue.size()
	_queue.clear()
	var par := _params(0.0 if ocean.paused else minf(delta, 1.0 / 20.0), cp)
	# E6: асинхронный шаг рисуется кадром позже - из копии прошлого кадра (основная очередь его не ждёт)
	var async: bool = TerraWaterFeatures.async_compute_active() and (_pos_draw[0] as RID).is_valid()
	var parity: int = OceanFFT.frame_parity()
	var show_pos: RID = _pos_draw[_last_parity] if _async_last else _pos
	var show_vel: RID = _vel_draw[_last_parity] if _async_last else _vel
	if _pos_tex.texture_rd_rid != show_pos:
		_pos_tex.texture_rd_rid = show_pos
		_vel_tex.texture_rd_rid = show_vel
	_async_last = async
	_last_parity = parity
	RenderingServer.call_on_render_thread(_render_step.bind(req_bytes, nreq, maxc, par, rebind, async, parity, show_pos, cp))
	if rebind:
		_bound_fft = true
	_mat.set_shader_parameter("pos_tex", _pos_tex)
	if not ocean.water_changed.is_connected(_on_water):
		ocean.water_changed.connect(_on_water)
		_on_water()
	_mat.set_shader_parameter("vel_tex", _vel_tex)
	_mat.set_shader_parameter("order_tex", _order_tex)
	_mat.set_shader_parameter("use_order", sort_enabled and _order_tex != null)
	_mat.set_shader_parameter("frame_dt", 0.0 if ocean.paused else minf(delta, 1.0 / 20.0))


func _params(dt: float, cp: Vector3) -> PackedByteArray:
	var f := PackedFloat32Array()
	var wind := Vector3(ocean.wind_dir.x, 0, ocean.wind_dir.y) * ocean.wind_speed()
	var rg: Array = ocean.shader_rogue()
	var tiles := Vector4(OceanFFT.TILE[0], OceanFFT.TILE[1], OceanFFT.TILE[2], 1.0)
	f.append_array([dt, ocean.render_time(), 0.0 if ocean.paused else crest_rate, 140.0])
	f.append_array([wind.x, wind.y, wind.z, 9.81])
	f.append_array([cp.x, cp.y, cp.z, 0.55])
	var sv := (ship as RigidBody3D).linear_velocity if ship else Vector3.ZERO
	f.append_array([ocean.sea_level, 1.0 if ocean.fft_active() else 0.0, sv.x, sv.z])
	f.append_array([tiles.x, tiles.y, tiles.z, tiles.w])
	f.append_array([ocean.storm_center.x, ocean.storm_center.y, ocean.storm_radius, ocean.storm_far])
	for v in rg:
		var v4: Vector4 = v
		f.append_array([v4.x, v4.y, v4.z, v4.w])
	var inv := Transform3D()
	if ship:
		inv = ship.get_global_transform_interpolated().affine_inverse()
	# mat4 по столбцам (std140)
	for c in 4:
		var col: Vector3 = inv.origin if c == 3 else inv.basis[c]
		f.append_array([col.x, col.y, col.z, 1.0 if c == 3 else 0.0])
	var boxes := _boxes()
	f.append_array([boxes.size() / 2, panes.size(), 0.0, float(CREST_LEN)])
	var lc := Color(0.8, 0.8, 0.8)
	f.append_array([lc.r, lc.g, lc.b, spray_height])
	f.append_array([_shift.x, 0.0, _shift.y, 0.0])     # WT9: сдвиг начала (один шаг)
	_shift = Vector2.ZERO
	for i in 48:
		var b: Vector3 = boxes[i] if i < boxes.size() else Vector3.ZERO
		f.append_array([b.x, b.y, b.z, 0.0])
	for i in 12:
		if i < panes.size():
			var pd: Dictionary = panes[i]
			var xf: Transform3D = pd["xf"]
			var sz: Vector2 = pd["size"]
			var n: Vector3 = (xf.basis * (pd["outward"] as Vector3)).normalized()
			var u := xf.basis.x.normalized()
			var v := xf.basis.y.normalized()
			f.append_array([xf.origin.x, xf.origin.y, xf.origin.z, sz.x * 0.5])
			f.append_array([u.x, u.y, u.z, sz.y * 0.5])
			f.append_array([v.x, v.y, v.z, 0.0])
			f.append_array([n.x, n.y, n.z, 0.0])
		else:
			for k in 16:
				f.append(0.0)
	return f.to_byte_array()


## Коробки столкновений в осях корабля: надстройка, корпус ниже палубы, бэи (по высоте оставшихся ярусов).
var _boxes_cache := []
var _boxes_frame := -1000


## Коробки надстройки и штабелей для столкновений частиц. Штабели меняются только при потере груза -
## пересчитываем раз в 2 с (и сразу после cargo_changed), а не дважды в кадр (~1 мс).
func _boxes() -> Array:
	if ship == null:
		return []
	var f := Engine.get_process_frames()
	if f - _boxes_frame < 120 and not _boxes_cache.is_empty():
		return _boxes_cache
	_boxes_frame = f
	_boxes_cache = _build_boxes()
	return _boxes_cache


func invalidate_boxes() -> void:
	_boxes_frame = -1000


func _build_boxes() -> Array:
	return []      # Terra: судна нет - коробки надстройки и груза (Mariner) - крючок WATER_SHIP


func _dispatch(pipe: RID, uset: RID, x: int, y: int, z: int) -> void:
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, pipe)
	_rd.compute_list_bind_uniform_set(cl, uset, 0)
	_rd.compute_list_dispatch(cl, x, y, z)
	_rd.compute_list_end()


func _render_step(req_bytes: PackedByteArray, nreq: int, maxc: int, par: PackedByteArray, rebind: bool, async := false, parity := 0, show_pos := RID(), cam_pos := Vector3.ZERO) -> void:
	if rebind and ocean.fft and ocean.fft.gpu_ready:
		for r in [_set_emit, _set_upd]:
			if r.is_valid() and _rd.uniform_set_is_valid(r):
				_rd.free_rid(r)
		var sets := _make_sets(ocean.fft._disp, ocean.fft._deriv)
		_set_emit = sets[0]
		_set_upd = sets[1]
	var set_emit := _set_emit
	var set_upd := _set_upd
	if async:
		var sets := _async_sets_for(parity)
		set_emit = sets[0]
		set_upd = sets[1]
		_rd.call("async_compute_begin")
		_rd.draw_command_begin_label("Water particles (async)", Color(0.4, 0.9, 1.0))
	_rd.buffer_update(_par_buf, 0, par.size(), par)
	if not _hits_pending:
		var z := PackedByteArray()
		z.resize(16)
		_rd.buffer_update(_hit_buf, 0, 16, z)
	if nreq > 0:
		_rd.buffer_update(_req_buf, 0, req_bytes.size(), req_bytes)
		_dispatch(_p_emit, set_emit, (maxc + 63) / 64, 1, nreq)
	_dispatch(_p_upd, set_upd, PN / 16, PN / 16, 1)
	if async:
		# состояние для отрисовки в следующем кадре (её читает основная очередь, пока эта считает дальше)
		_rd.texture_copy(_pos, _pos_draw[parity], Vector3.ZERO, Vector3.ZERO, Vector3(PN, PN, 1), 0, 0, 0, 0)
		_rd.texture_copy(_vel, _vel_draw[parity], Vector3.ZERO, Vector3.ZERO, Vector3(PN, PN, 1), 0, 0, 0, 0)
	if not _hits_pending:
		_hits_pending = true
		_rd.buffer_get_data_async(_hit_buf, _on_hits, 0, 16 + (MAX_HITS + MAX_DROPS) * 16)
	if async:
		_rd.draw_command_end_label()
		_rd.call("async_compute_end")
	# W25.5: порядок отрисовки - на основной очереди, по тому состоянию, которое рисуется в этом кадре
	if sort_enabled:
		_sort(show_pos, cam_pos)


## W25.5: битоническая сортировка частиц текстуры позиций pos по убыванию дальности от камеры cp - одним
## списком compute с барьерами (шаги - ParticleSort.passes).
func _sort(pos: RID, cp: Vector3) -> void:
	if not _p_sort.is_valid():
		return
	var uset: RID = _sort_sets.get(pos, RID())
	if not uset.is_valid() or not _rd.uniform_set_is_valid(uset):
		uset = _rd.uniform_set_create([
			_u(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 0, [_sampler, pos]),
			_u(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 1, [_keys]),
			_u(RenderingDevice.UNIFORM_TYPE_IMAGE, 2, [_order]),
		], _sh_sort, 0)
		_sort_sets[pos] = uset
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _p_sort)
	_rd.compute_list_bind_uniform_set(cl, uset, 0)
	var first := true
	for ps in ParticleSort.passes(N):
		if not first:
			_rd.compute_list_add_barrier(cl)
		first = false
		var pc := PackedFloat32Array([cp.x, cp.y, cp.z, 0.0]).to_byte_array()
		pc.append_array(PackedInt32Array([ps[0], ps[1], ps[2], PN]).to_byte_array())
		_rd.compute_list_set_push_constant(cl, pc, pc.size())
		_rd.compute_list_dispatch(cl, ps[3], 1, 1)
	_rd.compute_list_end()


func _on_hits(data: PackedByteArray) -> void:
	var n := mini(data.decode_u32(0), MAX_HITS)
	var f := PackedFloat32Array()
	if n > 0:
		f = data.slice(16, 16 + n * 16).to_float32_array()
	# W25.5: упавшие в воду горсти капель
	var dn_all := data.decode_u32(4)
	var dn := mini(dn_all, MAX_DROPS)
	_hits_pending = false
	if n > 0:
		_deliver.call_deferred(f)
	if dn > 0:
		var o := 16 + MAX_HITS * 16
		_drops.call_deferred(data.slice(o, o + dn * 16).to_float32_array(), dn_all)


## W25.5: капли, упавшие в воду, - кольца в ближней сетке и пятна в карте пены (ocean.splash без брызг и звука).
func _drops(d: PackedFloat32Array, total: int) -> void:
	for r in SprayModel.drop_rings(d, total):
		var v: Vector4 = r
		ocean.splash(Vector3(v.x, ocean.sea_level, v.y), v.z, v.w, false)


func _deliver(f: PackedFloat32Array) -> void:
	glass_hits.emit(f)


func _exit_tree() -> void:
	if _rd == null:
		return
	gpu_ready = false
	if _pos_tex:
		_pos_tex.texture_rd_rid = RID()
	if _vel_tex:
		_vel_tex.texture_rd_rid = RID()
	if _order_tex:
		_order_tex.texture_rd_rid = RID()
	var rd := _rd
	var order: Array = _sort_sets.values() + [_pos, _vel] + _pos_draw + _vel_draw + [_req_buf, _hit_buf, _par_buf, _dummy, _sampler, _sh_emit, _sh_upd, _keys, _order, _sh_sort]
	RenderingServer.call_on_render_thread(func():
		for r in order:
			if r.is_valid():
				rd.free_rid(r))


func _on_water() -> void:
	if _mat and not ocean.water.is_empty():
		var f: Color = ocean.water_look()["foam"]
		_mat.set_shader_parameter("water_tint", Vector3(f.r, f.g, f.b))


## Отладка: состояние частиц (чтение с GPU - медленно, только для тестов).
func debug_stats() -> Dictionary:
	var out := {}
	if not gpu_ready:
		return out
	var pos: PackedFloat32Array = _rd.texture_get_data(_pos, 0).to_float32_array()
	var vel: PackedFloat32Array = _rd.texture_get_data(_vel, 0).to_float32_array()
	var inv: Transform3D = ship.global_transform.affine_inverse() if ship else Transform3D()
	var alive := 0
	var mist := 0
	var high := 0
	var near_house := 0
	var y_max := -1e9
	for i in range(0, pos.size(), 4):
		if pos[i + 3] < 0.0:
			continue
		alive += 1
		var lp := inv * Vector3(pos[i], pos[i + 1], pos[i + 2])
		if vel[i + 3] >= 1000.0:
			mist += 1
		y_max = maxf(y_max, lp.y)
		if lp.y > 18.0:
			high += 1
			if lp.z > 30.0 and lp.z < 48.5 and absf(lp.x) < 14.0 and lp.y < 24.0:
				near_house += 1
	out["alive"] = alive
	out["mist"] = mist
	out["above_18m"] = high
	out["before_windows"] = near_house
	out["y_max"] = y_max
	return out
