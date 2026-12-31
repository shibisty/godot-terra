@tool
class_name WaveParticles
extends Node
## W21 этап 2: волновые частицы (Yuksel et al. 2007) на GPU - волны за пределами ближней сетки и от быстрых малых
## источников: кильватер Кельвина и носовая волна каждого источника (ocean.add_wave_emitter / группа
## wave_emitters: гидроциклы, шлюпки, будущие суда AIS; своё судно - когда оно вне ближней сетки), кольца от
## падений и ударов вне сетки (ocean.splash). Математика - WaveParticleModel (CPU, один в один), compute -
## shaders/waves/wp_update / wp_splat / wp_resolve:
##   1) выпуск на CPU (поток частиц от источника, кольца) -> буфер новых;
##   2) wp_update: пул (ping-pong, плотная упаковка атомарным счётчиком) - живые переносятся, делятся на 3 при
##      расхождении фронта, слабые гибнут;
##   3) wp_splat: каждая частица - в один уровень окон вокруг камеры (тексели 1 / 4 / 16 м), атомарная сумма целых;
##   4) wp_resolve: -> RG16F (высота, vy) по уровням, суммы обнуляются.
## Поле складывают: шейдер моря (вершины + наклон), карта пены (крутые гребни - пена), RT-отражения, фото; физика -
## чтение уровней 0-1 с GPU (асинхронно, уровень 0 раз в 2 кадра, 1 - раз в 8) -> Ocean / OceanCore
## (set_wave_field) - малое тело качает на чужом следе. Плюс история пути источников (раз в ~1 с, реже со
## временем) -> отрезки следа для течения следа в карте пены (FoamModel.wake_current).
## Terra (WT10, перенос Mariner scripts/ocean/wave_particles.gd): служебный ребёнок TerraOcean; источники - словари и
## узлы группы wave_emitters (TerraOcean.add_wave_emitter), кольца всплесков вне ближней сетки; своё судно - крючок
## (ship = null); сдвиг плавающего начала - частицы на GPU (wp_update: f.zw), история пути, окна - на −d.

const EMIT_MAX := 1024                 ## новых частиц за кадр
const PHYS_LEVELS := 2                 ## уровни, которые читает физика
const HIST_DT := 1.0                   ## с: точка истории пути источника
const HIST_AGE := 180.0                ## с: дольше точки истории не держатся
const MAX_EMIT_PER_FRAME := 8          ## выпусков на источник за кадр (после паузы - не лавиной)

var capacity := 16384                  ## частиц в пуле (качество)
var n := 384                           ## текселей уровня на сторону (качество)
var base_texel := 1.0                  ## м, уровень 0
var texture: Texture2DArrayRD          ## RG16F (высота, vy) по уровням - шейдерам
var gpu_ready := false
var ocean: TerraOcean
var near: NearWater                    ## ближняя сетка - её волны там, частицы не нужны
var ship: RigidBody3D = null           ## своё судно (крючок WATER_SHIP: источник, когда вне ближней сетки)
var ship_length := 242.0
var ship_beam := 34.0
var ship_draft := 12.0
var live_count := 0                    ## частиц в пуле (последнее асинхронное чтение счётчика)
var emitted := 0                       ## выпущено всего (отладка)
var emitters_seen := 0                 ## источников в прошлом кадре

# физика: последние прочитанные уровни (RG16F: h, vy), их окна, время данных
var phys_bytes: Array[PackedByteArray] = [PackedByteArray(), PackedByteArray()]
var phys_origin: Array[Vector2] = [Vector2.ZERO, Vector2.ZERO]
var phys_texel := PackedFloat32Array([1.0, 4.0])
var phys_time := PackedFloat64Array([-1.0, -1.0])
var phys_n := PackedInt32Array([0, 0])
var phys_version := 0
var _mutex := Mutex.new()
var _pending := [false, false]

var _levels := PackedVector4Array()    ## окна этого кадра: начало x, z, размер, тексель
var _shown := false
var _state := {}                       ## id источника -> {acc, hist: Array[Vector4(x, z, t, V)], beam, foam, cur}
var _ring_q := PackedFloat32Array()
var _frame := 0
var _clear_req := false

var _rd: RenderingDevice
var _sh := [RID(), RID(), RID()]       ## update, splat, resolve
var _pipe := [RID(), RID(), RID()]
var _parts := [RID(), RID()]
var _emit_buf: RID
var _counts: RID
var _acc: RID
var _field: RID
var _set_upd := [RID(), RID()]
var _set_splat := [RID(), RID()]
var _set_res: RID
var _cur := 0                          ## (поток рендера) пул входа


func _init() -> void:
	if ocean == null:
		ocean = TerraOcean.current()  # WT10: созданный вне моря (тесты, игра) - море сцены
	process_priority = -2              # раньше карты пены (-1) и воды: окна этого кадра готовы


func _ready() -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return
	texture = Texture2DArrayRD.new()
	RenderingServer.call_on_render_thread(_init_rd.bind(capacity, n))


## Качество (Main.apply_quality): ёмкость пула и размер уровня. Смена - пул и поле с нуля.
func set_quality(p_capacity: int, p_n: int) -> void:
	if p_capacity == capacity and p_n == n:
		return
	capacity = p_capacity
	n = p_n
	if _rd != null and gpu_ready:
		gpu_ready = false
		RenderingServer.call_on_render_thread(_alloc.bind(capacity, n))


## Убрать все частицы и историю следа (загрузка, сброс мира); источники остаются.
func clear() -> void:
	_ring_q.clear()
	_state.clear()
	live_count = 0
	_clear_req = true
	_mutex.lock()
	for l in PHYS_LEVELS:
		phys_bytes[l] = PackedByteArray()
		phys_n[l] = 0
	phys_version += 1
	_mutex.unlock()


const _GLSL := {
	"res://addons/terra_water/shaders/waves/wp_update.glsl": preload("res://addons/terra_water/shaders/waves/wp_update.glsl"),
	"res://addons/terra_water/shaders/waves/wp_splat.glsl": preload("res://addons/terra_water/shaders/waves/wp_splat.glsl"),
	"res://addons/terra_water/shaders/waves/wp_resolve.glsl": preload("res://addons/terra_water/shaders/waves/wp_resolve.glsl"),
}
var _shift := Vector2.ZERO             ## WT9: сдвиг начала, который ещё не применён к частицам на GPU


## WT9: плавающее начало сдвинулось на d: частицы (на следующем шаге, wp_update), история пути, кольца в очереди,
## окна и прочитанные уровни - на тех же местах мира.
func shift_origin(d: Vector2) -> void:
	_shift += d
	for id in _state:
		var st: Dictionary = _state[id]
		var hist: Array = st["hist"]
		for i in hist.size():
			var p: Vector4 = hist[i]
			hist[i] = Vector4(p.x - d.x, p.y - d.y, p.z, p.w)
	var S := WaveParticleModel.STRIDE
	for j in _ring_q.size() / S:
		_ring_q[j * S] -= d.x
		_ring_q[j * S + 1] -= d.y
	_mutex.lock()
	for l in 2:
		phys_origin[l] -= d
	_mutex.unlock()
	for l in _levels.size():
		_levels[l] = Vector4(_levels[l].x - d.x, _levels[l].y - d.y, _levels[l].z, _levels[l].w)


func _shader(path: String) -> RID:
	var f: RDShaderFile = _GLSL[path] if _GLSL.has(path) else load(path)
	var sp := f.get_spirv()
	if sp.compile_error_compute != "":
		push_error("WaveParticles: %s: %s" % [path, sp.compile_error_compute])
		return RID()
	return _rd.shader_create_from_spirv(sp)


func _init_rd(cap: int, size: int) -> void:
	var paths := ["res://addons/terra_water/shaders/waves/wp_update.glsl", "res://addons/terra_water/shaders/waves/wp_splat.glsl", "res://addons/terra_water/shaders/waves/wp_resolve.glsl"]
	for i in 3:
		_sh[i] = _shader(paths[i])
		if not (_sh[i] as RID).is_valid():
			return
		_pipe[i] = _rd.compute_pipeline_create(_sh[i])
	_emit_buf = _rd.storage_buffer_create(EMIT_MAX * 32)
	var z := PackedByteArray()
	z.resize(16)
	_counts = _rd.storage_buffer_create(16, z)
	_alloc(cap, size)


func _u(type: int, binding: int, ids: Array) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = type
	u.binding = binding
	for i in ids:
		u.add_id(i)
	return u


## Пул и уровни (поток рендера); старые освобождаются.
func _alloc(cap: int, size: int) -> void:
	# Texture2DRD держит свою обёртку старой текстуры: отцепить до освобождения (иначе «free invalid ID» при смене качества)
	if texture and texture.texture_rd_rid.is_valid():
		texture.texture_rd_rid = RID()
	# наборы униформ RD освобождает сам вместе с буферами и текстурами - проверка перед освобождением
	for r in [_set_upd[0], _set_upd[1], _set_splat[0], _set_splat[1], _set_res]:
		if (r as RID).is_valid() and _rd.uniform_set_is_valid(r):
			_rd.free_rid(r)
	for r in [_parts[0], _parts[1]]:
		if (r as RID).is_valid():
			_rd.free_rid(r)
	for r in [_acc, _field]:
		if (r as RID).is_valid() and _rd.texture_is_valid(r):
			_rd.free_rid(r)
	for i in 2:
		_parts[i] = _rd.storage_buffer_create(cap * 32)
	var z := PackedByteArray()
	z.resize(16)
	_rd.buffer_update(_counts, 0, 16, z)
	var L := WaveParticleModel.LEVELS
	var fa := RDTextureFormat.new()
	fa.width = size
	fa.height = size
	fa.array_layers = L * 2
	fa.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
	fa.format = RenderingDevice.DATA_FORMAT_R32_SINT
	fa.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_ATOMIC_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	var zl := PackedByteArray()
	zl.resize(size * size * 4)
	var layers: Array[PackedByteArray] = []
	for i in L * 2:
		layers.append(zl)
	_acc = _rd.texture_create(fa, RDTextureView.new(), layers)
	var ff := RDTextureFormat.new()
	ff.width = size
	ff.height = size
	ff.array_layers = L
	ff.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
	ff.format = RenderingDevice.DATA_FORMAT_R16G16_SFLOAT
	ff.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	var fl: Array[PackedByteArray] = []
	for i in L:
		fl.append(zl)
	_field = _rd.texture_create(ff, RDTextureView.new(), fl)
	var SB := RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	var IM := RenderingDevice.UNIFORM_TYPE_IMAGE
	for i in 2:
		_set_upd[i] = _rd.uniform_set_create([_u(SB, 0, [_parts[i]]), _u(SB, 1, [_parts[1 - i]]), _u(SB, 2, [_emit_buf]),
			_u(SB, 3, [_counts])], _sh[0], 0)
		_set_splat[i] = _rd.uniform_set_create([_u(SB, 0, [_parts[i]]), _u(SB, 1, [_counts]), _u(IM, 2, [_acc])], _sh[1], 0)
	_set_res = _rd.uniform_set_create([_u(IM, 0, [_acc]), _u(IM, 1, [_field])], _sh[2], 0)
	_cur = 0
	texture.texture_rd_rid = _field
	gpu_ready = true


## Окна уровней для шейдеров: (начало x, z, размер м, есть 1/0); тексель = размер / размер текстуры.
func shader_levels() -> PackedVector4Array:
	var out := PackedVector4Array()
	for l in WaveParticleModel.LEVELS:
		if _levels.size() > l and gpu_ready and _shown:
			out.append(Vector4(_levels[l].x, _levels[l].y, _levels[l].z, 1.0))
		else:
			out.append(Vector4.ZERO)
	return out


func active() -> bool:
	return gpu_ready and _shown


## Данные для физики есть (уровень 0 прочитан хотя бы раз).
func phys_ready() -> bool:
	return phys_n[0] > 0 and phys_bytes[0].size() == phys_n[0] * phys_n[0] * 4


## Кольцо от падения/удара вне ближней сетки (ocean.splash): радиус пятна, амплитуда воронки (м).
func queue_ring(pos: Vector3, radius: float, amp: float) -> void:
	if _ring_q.size() >= 32 * WaveParticleModel.STRIDE * WaveParticleModel.RING_N:
		return
	_ring_q.append_array(WaveParticleModel.emit_ring(pos.x, pos.z, ocean.time, radius, amp))


## Состояние источника из словаря ocean.add_wave_emitter / wave_emitter_state(): позиция (xz), вперёд (единичный),
## скорость, длина, ширина, осадка, доля пены. Пусто - словарь негоден.
static func normalize_emitter(d: Dictionary, rho := 1025.0) -> Dictionary:
	if not d.has("pos"):
		return {}
	var p3 = d["pos"]
	var pos := Vector2(p3.x, p3.z) if p3 is Vector3 else Vector2(p3)
	var fwd := Vector2.ZERO
	var speed := float(d.get("speed", -1.0))
	if d.has("vel"):
		var v3 = d["vel"]
		var v := Vector2(v3.x, v3.z) if v3 is Vector3 else Vector2(v3)
		if speed < 0.0:
			speed = v.length()
		if v.length_squared() > 1e-6:
			fwd = v.normalized()
	if d.has("fwd"):
		var f3 = d["fwd"]
		var f := Vector2(f3.x, f3.z) if f3 is Vector3 else Vector2(f3)
		if f.length_squared() > 1e-8:
			fwd = f.normalized()
	if fwd == Vector2.ZERO:
		fwd = Vector2(0, -1)
	var L := maxf(float(d.get("length", 10.0)), 0.5)
	var B := maxf(float(d.get("beam", L * 0.3)), 0.2)
	var draft := float(d.get("draft", -1.0))
	if draft <= 0.0:
		var disp_t := float(d.get("displacement", 0.0))
		draft = disp_t * 1000.0 / (rho * L * B * 0.6) if disp_t > 0.0 else 0.08 * L
	return {"pos": pos, "fwd": fwd, "speed": maxf(speed, 0.0), "length": L, "beam": B,
		"draft": clampf(draft, 0.02, 25.0), "foam": clampf(float(d.get("foam", 1.0)), 0.0, 1.0)}


## Источники этого кадра: группа wave_emitters, словари Ocean и своё судно (вне ближней сетки).
func gather_emitters() -> Array:
	var out: Array = []
	var rho := ocean.water_density()
	for d in ocean.wave_emitters():
		var e := normalize_emitter(d, rho)
		if not e.is_empty():
			e["id"] = d["id"]
			out.append(e)
	if ship != null and is_instance_valid(ship) and ship.is_inside_tree():
		var sp := ship.global_position
		var in_near := ocean.near_contains(sp)      # судно в ближней сетке (её центр - судно) - волны считает сетка
		var fz := -ship.global_transform.basis.z
		var e := normalize_emitter({"pos": sp, "vel": ship.linear_velocity, "fwd": Vector2(fz.x, fz.z),
			"length": ship_length, "beam": ship_beam, "draft": ship_draft, "foam": 1.0}, rho)   # DC4: пена следа за кормой и в ближней сетке
		e["id"] = -1
		e["own_in_near"] = in_near
		out.append(e)
	return out


## Выпуск источника на кадр (CPU): поток частиц с шагом WaveParticleModel.emit_interval (время выпуска и
## положение - точно, назад от текущего: поток ровный при любом FPS), история пути. own_in_near - своё судно в
## ближней сетке: волны считает сетка, частиц не нужно (история - для течения следа - пишется).
func emit_for(e: Dictionary, t: float, dt: float, h: float, spacing_k: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var id: int = e["id"]
	var st: Dictionary = _state.get(id, {})
	if st.is_empty():
		st = {"acc": 0.0, "hist": [], "beam": e["beam"], "foam": e["foam"], "length": e["length"]}
		_state[id] = st
	var pos: Vector2 = e["pos"]
	var V: float = e["speed"]
	st["cur"] = Vector4(pos.x, pos.y, t, V)
	st["beam"] = e["beam"]
	st["foam"] = e["foam"]
	st["length"] = e["length"]
	st["seen"] = t
	_hist_push(st, pos, t, V)
	if bool(e.get("own_in_near", false)):
		st["acc"] = 0.0
		return out
	var spec := WaveParticleModel.wake_spec(e["length"], e["beam"], e["draft"], V, h, ocean.wake_scale)
	if spec.is_empty():
		st["acc"] = 0.0
		return out
	var interval := WaveParticleModel.emit_interval(spec, V, h) * spacing_k
	var fwd: Vector2 = e["fwd"]
	st["acc"] = float(st["acc"]) + dt
	var k := 0
	while float(st["acc"]) >= interval and k < MAX_EMIT_PER_FRAME:
		st["acc"] = float(st["acc"]) - interval
		var back := float(st["acc"])
		out.append_array(WaveParticleModel.emit_wake(spec, pos - fwd * V * back, fwd, e["length"], e["beam"], V, t - back, h, interval))
		k += 1
	if k == MAX_EMIT_PER_FRAME:
		st["acc"] = 0.0
	return out


## История пути: точка раз в HIST_DT с порядковым номером; старые прореживаются устойчиво - остаются номера,
## кратные шагу 2^k, растущему с возрастом (до 8 с - каждая, 8-16 с - каждая 2-я, 16-32 - 4-я, ...), до HIST_AGE:
## отрезков немного (~25 на источник), форма следа сохраняется, однажды оставленная точка не выпадает раньше времени.
func _hist_push(st: Dictionary, pos: Vector2, t: float, V: float) -> void:
	var hist: Array = st["hist"]
	if not hist.is_empty() and t - (hist[-1] as Vector4).z < HIST_DT:
		return
	var serial: Array = st.get("serial", [])
	var next := int(st.get("next", 0))
	hist.append(Vector4(pos.x, pos.y, t, V))
	serial.append(next)
	st["next"] = next + 1
	var keep: Array = []
	var keep_s: Array = []
	for i in hist.size():
		var p: Vector4 = hist[i]
		var age := t - p.z
		if age > HIST_AGE:
			continue
		var g := 1 if age < 8.0 else 1 << (int(floor(log(age / 8.0) / log(2.0))) + 1)
		if i == hist.size() - 1 or int(serial[i]) % g == 0:
			keep.append(p)
			keep_s.append(serial[i])
	st["hist"] = keep
	st["serial"] = keep_s


## Отрезки следа для карты пены (FoamModel.wake_segment), новые первыми, не больше max_seg: история пути каждого
## источника + отрезок от последней точки до текущего места.
func wake_segments(max_seg: int) -> PackedFloat32Array:
	var t := ocean.time
	var all: Array = []           # [возраст новой точки, отрезок]
	for id in _state:
		var st: Dictionary = _state[id]
		var pts: Array = (st["hist"] as Array).duplicate()
		if st.has("cur"):
			var c: Vector4 = st["cur"]
			if pts.is_empty() or (pts[-1] as Vector4).z < c.z:
				pts.append(c)
		for i in range(pts.size() - 1, 0, -1):
			var b: Vector4 = pts[i]
			var a: Vector4 = pts[i - 1]
			if t - a.z > HIST_AGE:
				break
			var v := maxf(a.w, b.w)
			if v < 0.5:
				continue
			all.append([t - b.z, FoamModel.wake_segment(Vector2(a.x, a.y), Vector2(b.x, b.y), t - a.z, t - b.z,
				float(st["beam"]), v, float(st["foam"]), float(st.get("length", 0.0)))])
	all.sort_custom(func(x, y): return float(x[0]) < float(y[0]))
	var out := PackedFloat32Array()
	for i in mini(all.size(), max_seg):
		out.append_array(all[i][1])
	return out


func _process(delta: float) -> void:
	var cam := ocean.camera() if ocean != null and is_inside_tree() else null
	var cp := cam.global_position if cam else Vector3.ZERO
	_levels = WaveParticleModel.level_windows(cp.x, cp.z, n, base_texel)
	if ocean.paused:
		return
	if _shift != Vector2.ZERO and not gpu_ready:
		_shift = Vector2.ZERO
	var t := ocean.time
	var h := maxf(ocean.depth, 0.5)
	var dt := minf(delta, 0.25)
	# переполнение пула близко - реже выпуск (шаг потока шире, амплитуда частицы растёт сама)
	var fill := float(live_count) / maxf(capacity, 1)
	var spacing_k := 1.0 if fill < 0.7 else (2.0 if fill < 0.9 else 4.0)
	var emit := PackedFloat32Array()
	var ems := gather_emitters()
	emitters_seen = ems.size()
	var S := WaveParticleModel.STRIDE
	for e in ems:
		var parts := emit_for(e, t, dt, h, spacing_k)
		# видна ли волна там, где родилась (уровень по длине волны и окну): нет - не выпускаем
		for j in parts.size() / S:
			var i := j * S
			if WaveParticleModel.level_for(Vector2(parts[i], parts[i + 1]), parts[i + 5], parts[i + 7], _levels) >= 0:
				emit.append_array(parts.slice(i, i + S))
	# источники, которых давно нет (удалены), - только их след, пока не состарится
	for id in _state.keys():
		var st: Dictionary = _state[id]
		if t - float(st.get("seen", t)) > HIST_AGE:
			_state.erase(id)
	emit.append_array(_ring_q)
	_ring_q.clear()
	var ne := mini(emit.size() / S, EMIT_MAX)
	emitted += ne
	if not gpu_ready:
		return
	_frame += 1
	_shown = true
	var read_l := 0 if _frame % 2 == 0 else (1 if _frame % 8 == 1 else -1)
	var clear := _clear_req
	_clear_req = false
	var shv := _shift
	_shift = Vector2.ZERO
	RenderingServer.call_on_render_thread(_step.bind(emit.slice(0, ne * S).to_byte_array(), ne,
		_levels, ocean.render_time(), h, read_l, clear, _frame % 30 == 0, shv))


func _step(emit: PackedByteArray, ne: int, lv: PackedVector4Array, t: float, h: float, read_l: int, clear: bool, read_count: bool, shv := Vector2.ZERO) -> void:
	if not gpu_ready:
		return
	var cin := _cur
	var cout := 1 - _cur
	var z4 := PackedByteArray([0, 0, 0, 0])
	if clear:
		_rd.buffer_update(_counts, cin * 4, 4, z4)
	if ne > 0:
		_rd.buffer_update(_emit_buf, 0, emit.size(), emit)
	_rd.buffer_update(_counts, cout * 4, 4, z4)
	# 1. шаг пула
	var pc := PackedFloat32Array([t, h, shv.x, shv.y]).to_byte_array()     # WT9: f.zw - сдвиг начала для живых
	pc.append_array(PackedInt32Array([cin, cout, ne, capacity]).to_byte_array())
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipe[0])
	_rd.compute_list_bind_uniform_set(cl, _set_upd[cin], 0)
	_rd.compute_list_set_push_constant(cl, pc, pc.size())
	_rd.compute_list_dispatch(cl, (capacity + EMIT_MAX + 63) / 64, 1, 1)
	_rd.compute_list_end()
	# 2. сплат в уровни
	var pf := PackedFloat32Array()
	for w in lv:
		pf.append_array([w.x, w.y, w.z, w.w])
	pf.append_array([t, h, 0.0, 0.0])
	var ps := pf.to_byte_array()
	ps.append_array(PackedInt32Array([cout, n, capacity, 0]).to_byte_array())
	cl = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipe[1])
	_rd.compute_list_bind_uniform_set(cl, _set_splat[cout], 0)
	_rd.compute_list_set_push_constant(cl, ps, ps.size())
	_rd.compute_list_dispatch(cl, (capacity + 63) / 64, 1, 1)
	_rd.compute_list_end()
	# 3. в RG16F, суммы - в ноль
	var pr := PackedInt32Array([n, WaveParticleModel.LEVELS, 0, 0]).to_byte_array()
	pr.append_array(PackedFloat32Array([1.0 / WaveParticleModel.SPLAT_SCALE, 0.0, 0.0, 0.0]).to_byte_array())
	cl = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipe[2])
	_rd.compute_list_bind_uniform_set(cl, _set_res, 0)
	_rd.compute_list_set_push_constant(cl, pr, pr.size())
	_rd.compute_list_dispatch(cl, (n + 7) / 8, (n + 7) / 8, WaveParticleModel.LEVELS)
	_rd.compute_list_end()
	_cur = cout
	# физика: не больше одного чтения уровня в полёте
	if read_l >= 0 and not _pending[read_l]:
		_pending[read_l] = true
		_rd.texture_get_data_async(_field, read_l, _on_phys.bind(read_l, lv[read_l], t, n))
	if read_count:
		_rd.buffer_get_data_async(_counts, _on_counts.bind(cout), cout * 4, 4)


func _on_phys(data: PackedByteArray, l: int, w: Vector4, t: float, size: int) -> void:
	_mutex.lock()
	_pending[l] = false
	if data.size() == size * size * 4:
		phys_bytes[l] = data
		phys_origin[l] = Vector2(w.x, w.y)
		phys_texel[l] = w.w
		phys_time[l] = t
		phys_n[l] = size
		phys_version += 1
	_mutex.unlock()


func _on_counts(data: PackedByteArray, _slot: int) -> void:
	if data.size() >= 4:
		live_count = mini(data.decode_u32(0), capacity)


## Для отладки (F9 / тесты): частиц в пуле, выпущено, источников, событий.
func debug_stats() -> Dictionary:
	return {"live": live_count, "capacity": capacity, "emitted": emitted, "emitters": emitters_seen,
		"rings": ocean.ring_events.size(), "long_wave": not ocean.long_wave.is_empty()}


func _exit_tree() -> void:
	if ocean != null and ocean.wave_particles == self:
		ocean.wave_particles = null
	if _rd == null or not gpu_ready:
		return
	gpu_ready = false
	texture.texture_rd_rid = RID()
	var rd := _rd
	var rids := [_set_upd[0], _set_upd[1], _set_splat[0], _set_splat[1], _set_res, _parts[0], _parts[1], _emit_buf,
		_counts, _acc, _field, _pipe[0], _pipe[1], _pipe[2], _sh[0], _sh[1], _sh[2]]
	RenderingServer.call_on_render_thread(func():
		for r in rids:
			if (r as RID).is_valid():
				rd.free_rid(r))
