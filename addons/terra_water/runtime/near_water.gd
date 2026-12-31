@tool
class_name NearWater
extends Node
## Ближняя волновая сетка (R4, второй уровень детализации; W21 - общая для всех источников): n x n клеток по
## 1.5 м (256 - 384 м) на compute (shaders/near/near_wave.glsl), складывается с FFT в шейдере моря, в карте пены
## и в физике. Источники в её области:
##   - своё судно (ship): «давление» по осадке по обводам (hull.gdshaderinc), сила × число Фруда × «Ship wake»;
##   - тела группы wave_sources (BuoyantBody: ящики, бочки, буи, контейнеры-тела, шлюпки) и поставщики группы
##     wave_source_providers (LostCargo - упрощённые контейнеры): эллипс ватерлинии с глубиной впадины
##     source_head() - по осадке и скорости (малое быстрое судно - относительно крупная волна);
##   - всплески ocean.splash (падения, контейнер за борт, удар носа, взрыв) - воронка, расходятся кольца.
## Отражения от корпуса нет (в пятне тела волны гасятся). Центр сетки - судно, пока камера в FOCUS_RADIUS от него,
## иначе камера (свободная камера улетела к другим телам): так борт своего судна всегда в сетке с мостика, а
## дальние тела получают волны там, куда смотрят. Смена фокуса дальше полусетки - сетка с нуля.
## Физика: поток (h без своей впадины тела, vy, vx, vz) раз в 2 кадра читается асинхронно (на кадр-два старше) -
## Ocean/OceanCore добавляют его к FFT в выборке воды (плавучесть, события судна, вода на палубе).
## Terra (WT10, перенос Mariner scripts/ocean/near_water.gd): служебный ребёнок TerraOcean; центр сетки - камера
## (судна нет: обвод корпуса - за WATER_SHIP в near_wave.glsl, ship = null); источники - тела групп wave_sources /
## wave_source_providers и всплески (TerraOcean.splash); сдвиг плавающего начала - сетка на тех же клетках мира.

const MAX_SOURCES := 64
const MAX_SPLASH := 16
const FOCUS_RADIUS := 250.0
const K_STATIC := 0.12            ## доля осадки во впадине (как сила корпуса)
const K_DYN := 0.02               ## доля скоростного напора V^2/2g
@export var wave_speed := 7.0
@export var damping := 0.25
@export var hull_strength := 0.12
@export var substeps := 2

var n := 256                      ## клеток на сторону (качество: Main.apply_quality)
var cell := 1.5                   ## м
var ocean: TerraOcean
var ship: RigidBody3D = null     ## своё судно (крючок WATER_SHIP; в Terra - нет)
var hull_length := 200.0          ## м, длина ватерлинии своего судна (для числа Фруда)
var texture: Texture2DRD
var origin := Vector2.ZERO        ## мир xz угла сетки
var gpu_ready := false
var source_count := 0             ## источников в прошлом кадре (отладка, тесты)

# физика: последний прочитанный поток (h, vy, vx, vz в half float, n x n), его начало, время, размеры
var phys_bytes := PackedByteArray()
var phys_origin := Vector2.ZERO
var phys_time := -1.0
var phys_n := 0
var phys_cell := 1.5
var phys_version := 0
var _phys_pending := false
var _mutex := Mutex.new()

const SHADER_FILE := preload("res://addons/terra_water/shaders/near/near_wave.glsl")

var _rd: RenderingDevice
var _shader: RID
var _pipe: RID
var _h := [RID(), RID()]
var _v := [RID(), RID()]
var _vis: RID
var _flow: RID
var _buf: RID
var _sets := [RID(), RID()]
var _cur := 0
var _have_origin := false
var _frame := 0



func _init() -> void:
	if ocean == null:
		ocean = TerraOcean.current()  # WT10: созданный вне моря (тесты, игра) - море сцены

func _ready() -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return
	texture = Texture2DRD.new()
	RenderingServer.call_on_render_thread(_init_rd.bind(n))


## Качество (Main.apply_quality): клеток на сторону. Смена - сетка с нуля.
func set_grid_size(p_n: int) -> void:
	if p_n == n:
		return
	n = p_n
	_have_origin = false
	if _rd != null and gpu_ready:
		gpu_ready = false
		RenderingServer.call_on_render_thread(_alloc.bind(n))


func _tex(size: int, fmt_id: int, bpp: int) -> RID:
	var f := RDTextureFormat.new()
	f.width = size
	f.height = size
	f.format = fmt_id
	f.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
	var z := PackedByteArray()
	z.resize(size * size * bpp)
	return _rd.texture_create(f, RDTextureView.new(), [z])


func _img(binding: int, t: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u.binding = binding
	u.add_id(t)
	return u


func _compute(f: RDShaderFile) -> RID:
	var sp := f.get_spirv()
	if sp.compile_error_compute != "":
		push_error("NearWater: " + sp.compile_error_compute)
		return RID()
	return _rd.shader_create_from_spirv(sp)


## WT9: плавающее начало сдвинулось на d - окно сетки и прочитанный поток на тех же местах мира.
func shift_origin(d: Vector2) -> void:
	origin -= d
	_mutex.lock()
	phys_origin -= d
	_mutex.unlock()


func _init_rd(size: int) -> void:
	_shader = _compute(SHADER_FILE)     # Terra: без обводов судна (WATER_SHIP)
	if not _shader.is_valid():
		return
	_pipe = _rd.compute_pipeline_create(_shader)
	_buf = _rd.storage_buffer_create((MAX_SOURCES * 2 + MAX_SPLASH) * 16)
	_alloc(size)


## Текстуры сетки размера size (поток рендера); старые освобождаются.
func _alloc(size: int) -> void:
	# Texture2DRD держит свою обёртку старой текстуры: отцепить до освобождения (прогон 30.10 №5 - «free invalid ID»
	# при смене качества шёл от неё: обёртка освобождалась уже после нашей текстуры)
	if texture and texture.texture_rd_rid.is_valid():
		texture.texture_rd_rid = RID()
	# наборы униформ RD освобождает сам вместе с текстурами - проверка перед освобождением (иначе «invalid ID»)
	for r in [_sets[0], _sets[1]]:
		if r.is_valid() and _rd.uniform_set_is_valid(r):
			_rd.free_rid(r)
	for r in [_h[0], _h[1], _v[0], _v[1], _vis, _flow]:
		if r.is_valid() and _rd.texture_is_valid(r):
			_rd.free_rid(r)
	for i in 2:
		_h[i] = _tex(size, RenderingDevice.DATA_FORMAT_R32_SFLOAT, 4)
		_v[i] = _tex(size, RenderingDevice.DATA_FORMAT_R32_SFLOAT, 4)
	_vis = _tex(size, RenderingDevice.DATA_FORMAT_R16G16_SFLOAT, 4)   # 16 бит - фильтруется везде (32-битный float - не на всех GPU)
	_flow = _tex(size, RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT, 8)
	var bu := RDUniform.new()
	bu.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	bu.binding = 6
	bu.add_id(_buf)
	for i in 2:
		var o := 1 - i
		_sets[i] = _rd.uniform_set_create([_img(0, _h[i]), _img(1, _v[i]), _img(2, _h[o]), _img(3, _v[o]), _img(4, _vis), _img(5, _flow), bu], _shader, 0)
	_cur = 0
	texture.texture_rd_rid = _vis
	gpu_ready = true


## Глубина впадины источника, м (CPU-часть формулы источника; шейдер только рисует эллипс): осадка (статика) +
## скоростной напор V^2/2g, × рост волнообразования с числом Фруда Fr = V / sqrt(g L) (1 у тихохода - до 4 у
## глиссирующего), × корень доли настоящей площади в пятне (пятно не меньше 1.2 клетки - сетка его различает).
static func source_head(half_len: float, half_beam: float, draft: float, speed: float, p_cell: float, scale := 1.0) -> float:
	if draft <= 0.0 or scale <= 0.0:
		return 0.0
	var L := maxf(2.0 * half_len, 1.0)
	var fr := speed / sqrt(9.81 * L)
	var gain := 1.0 + 3.0 * fr * fr / (1.0 + fr * fr)
	var dyn := minf(speed * speed / (2.0 * 9.81), 6.0) * clampf(draft / 0.3, 0.0, 1.0)
	var head := (K_STATIC * draft + K_DYN * dyn) * gain
	var a_true := maxf(half_len, 0.05) * maxf(half_beam, 0.05)
	var a_st := maxf(half_len, p_cell * 1.2) * maxf(half_beam, p_cell * 1.2)
	head *= sqrt(minf(a_true / a_st, 1.0))
	return minf(head * scale, minf(0.25 * L, 3.0))


## W7: сила кольца пены по ватерлинии тела (0..1, в шейдере - кольцо у края эллипса; карта пены уносит его
## следом и гасит). Штиль - тонкая кайма от плеска, ветер - шире (больше обрушений у борта), ход - бурун.
## Без осадки (тело над водой) - нет.
static func contact_foam(draft: float, speed: float, wind: float) -> float:
	if draft <= 0.0:
		return 0.0
	var base := 0.08 + 0.42 * smoothstep(3.0, 18.0, wind)
	var run := 0.5 * clampf(speed / 3.0, 0.0, 1.0)
	return clampf((base + run) * clampf(draft / 0.15, 0.0, 1.0), 0.0, 1.0)


## Рост волнообразования корпуса с числом Фруда (тот же множитель, что у source_head).
static func froude_gain(speed: float, length: float) -> float:
	var fr := speed / sqrt(9.81 * maxf(length, 1.0))
	return 1.0 + 3.0 * fr * fr / (1.0 + fr * fr)


## Записи источников -> буфер (x, z, вперёд x, z), (полудлина, полуширина пятна, впадина, 0). Запись тела -
## PackedFloat32Array [x, z, вперёд x, z, полудлина, полуширина, осадка, скорость] (BuoyantBody.wave_source_record,
## LostCargo.wave_sources). Только в области сетки (+ запас), не больше MAX_SOURCES.
func gather_sources(rect: Rect2) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var recs: Array[PackedFloat32Array] = []
	if is_inside_tree():
		for b in get_tree().get_nodes_in_group(&"wave_sources"):
			if b.has_method(&"wave_source_record"):
				var r: PackedFloat32Array = b.wave_source_record()
				if r.size() >= 8:
					recs.append(r)
		for pv in get_tree().get_nodes_in_group(&"wave_source_providers"):
			if pv.has_method(&"wave_sources"):
				var all: PackedFloat32Array = pv.wave_sources(rect)
				for i in all.size() / 8:
					recs.append(all.slice(i * 8, i * 8 + 8))
	var big := rect.grow(20.0)
	var wind := ocean.wind_speed() if ocean.has_method(&"wind_speed") else 0.0
	for r in recs:
		if out.size() >= MAX_SOURCES * 8:
			break
		if not big.has_point(Vector2(r[0], r[1])):
			continue
		var head := source_head(r[4], r[5], r[6], r[7], cell, ocean.wake_scale)
		var f := Vector2(r[2], r[3])
		f = f.normalized() if f.length_squared() > 1e-6 else Vector2(0, 1)
		out.append_array([r[0], r[1], f.x, f.y, maxf(r[4], cell * 1.2), maxf(r[5], cell * 1.2), head,
				contact_foam(r[6], r[7], wind)])
	return out


## Центр сетки: судно, пока камера рядом с ним, иначе камера.
func focus_point() -> Vector2:
	var cam := ocean.camera() if ocean != null and is_inside_tree() else null
	var cp := cam.global_position if cam else Vector3.ZERO
	if ship and is_instance_valid(ship):
		var sp := ship.global_position
		if cam == null or Vector2(cp.x - sp.x, cp.z - sp.z).length() < FOCUS_RADIUS:
			return Vector2(sp.x, sp.z)
	return Vector2(cp.x, cp.z)


func _process(delta: float) -> void:
	if not gpu_ready or ocean == null or ocean.paused:
		return
	_frame += 1
	var fp := focus_point()
	# Terra: шаг сетки - по клеткам мира (плавающее начало не сбивает сетку на долю клетки)
	var wo := ocean.world_offset()
	var want := Vector2(snappedf(fp.x + wo.x - n * cell * 0.5, cell) - wo.x, snappedf(fp.y + wo.y - n * cell * 0.5, cell) - wo.y)
	var shift := Vector2i.ZERO
	if _have_origin:
		shift = Vector2i(roundi((want.x - origin.x) / cell), roundi((want.y - origin.y) / cell))
		if absi(shift.x) > n / 2 or absi(shift.y) > n / 2:
			shift = Vector2i(n, n)      # прыжок (телепорт, смена фокуса) - сетка с нуля
	origin = want
	_have_origin = true
	var rect := Rect2(origin, Vector2(n * cell, n * cell))
	var srcs := gather_sources(rect)
	source_count = srcs.size() / 8
	var spl := PackedFloat32Array()
	for s in ocean.frame_splashes:
		if spl.size() >= MAX_SPLASH * 4:
			break
		var sv: Vector4 = s
		if rect.grow(sv.z * 3.0).has_point(Vector2(sv.x, sv.y)):
			spl.append_array([sv.x, sv.y, sv.z, sv.w])
	var buf := srcs.duplicate()
	buf.resize(MAX_SOURCES * 8)
	buf.append_array(spl)
	# своё судно: сила корпуса × «Ship wake» × рост с числом Фруда
	var ship_on := ship != null and is_instance_valid(ship)
	var inv := Transform3D.IDENTITY
	var hull_k := 0.0
	if ship_on:
		inv = ship.get_global_transform_interpolated().affine_inverse()
		var v := ship.linear_velocity
		hull_k = hull_strength * ocean.wake_scale * froude_gain(Vector2(v.x, v.z).length(), hull_length)
	var dt := minf(delta, 1.0 / 30.0) / substeps
	var steps := []
	for s in substeps:
		var pc := PackedFloat32Array()
		for c in 4:
			var col: Vector3 = inv.origin if c == 3 else inv.basis[c]
			pc.append_array([col.x, col.y, col.z, 1.0 if c == 3 else 0.0])
		pc.append_array([origin.x, origin.y, cell, n])
		pc.append_array([dt, wave_speed, damping, hull_k])
		var b := pc.to_byte_array()
		var sh := PackedInt32Array([shift.x if s == 0 else 0, shift.y if s == 0 else 0, source_count, spl.size() / 4 if s == 0 else 0]).to_byte_array()
		b.append_array(sh)
		b.append_array(PackedFloat32Array([ocean.sea_level, MAX_SOURCES * 2, 1.0 if ship_on else 0.0, 0]).to_byte_array())
		steps.append(b)
	var read := _frame % 2 == 0
	RenderingServer.call_on_render_thread(_step.bind(steps, buf.to_byte_array(), read, origin, ocean.time, n, cell))


func _step(steps: Array, buf: PackedByteArray, read: bool, o: Vector2, t: float, size: int, c: float) -> void:
	if not gpu_ready or size != n:
		return
	_rd.buffer_update(_buf, 0, buf.size(), buf)
	for b in steps:
		var pcb: PackedByteArray = b
		var cl := _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(cl, _pipe)
		_rd.compute_list_bind_uniform_set(cl, _sets[_cur], 0)
		_rd.compute_list_set_push_constant(cl, pcb, pcb.size())
		_rd.compute_list_dispatch(cl, (size + 7) / 8, (size + 7) / 8, 1)
		_rd.compute_list_end()
		_cur = 1 - _cur
	# физика: не больше одного чтения в полёте
	if read and not _phys_pending:
		_phys_pending = true
		_rd.texture_get_data_async(_flow, 0, _on_phys.bind(o, t, size, c))


func _on_phys(data: PackedByteArray, o: Vector2, t: float, size: int, c: float) -> void:
	_mutex.lock()
	_phys_pending = false
	if data.size() == size * size * 8:
		phys_bytes = data
		phys_origin = o
		phys_time = t
		phys_n = size
		phys_cell = c
		phys_version += 1
	_mutex.unlock()


## Данные для физики есть (поток прочитан хотя бы раз).
func phys_ready() -> bool:
	return phys_n > 0 and phys_bytes.size() == phys_n * phys_n * 8


## Параметры для шейдера моря: (начало x, z, размер м, вкл).
func shader_params() -> Vector4:
	return Vector4(origin.x, origin.y, n * cell, 1.0 if gpu_ready else 0.0)


func _exit_tree() -> void:
	if ocean != null and ocean.near == self:
		ocean.near = null
	if _rd == null or not gpu_ready:
		return
	gpu_ready = false
	texture.texture_rd_rid = RID()
	var rd := _rd
	var rids := [_sets[0], _sets[1], _h[0], _h[1], _v[0], _v[1], _vis, _flow, _buf, _pipe, _shader]
	RenderingServer.call_on_render_thread(func():
		for r in rids:
			if r.is_valid():
				rd.free_rid(r))
