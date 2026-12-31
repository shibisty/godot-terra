@tool
class_name DenseSpray
extends Node3D
## Плотная взвесь: сетка вокселей (dim клеток по cell м; узел - центр низа сетки) с плотностью взвеси и скоростью
## воздуха. Перенесено из ship-simulator (scripts/fx/dense_spray.gd, docs/bow_slam_plan.md §7), там ею сделаны удар
## носом и вал на мостик. Каждый кадр (step.glsl): перенос по скорости + вихри (curl шума), скорость тянется к ветру,
## таяние, оседание; источники:
##   - носители капель (launch): сферы со скоростью, летят по баллистике с сопротивлением к ветру и растут,
##     наливая плотность и свою скорость по пути (губа обрушения - CrestSpray, удары о судно - игра);
##   - заливка (detonate): цель плотности от точки с учётом стен (fill.glsl).
## Окно может идти за целью (follow) - сдвиг на целые клетки при переносе. В стенах (obstacles) взвеси нет.
## Рисует DenseSprayEffect.
## Судно (крючок для игры): ship - узел-препятствие с методом spray_boxes() -> Array[Vector3] (пары min / max в его
## осях); обводы корпуса - step_compiler (свой step.glsl с WATER_SHIP_HULL).

@export var dim := Vector3i(96, 48, 96)
@export var cell := 0.5
var obstacles: Array[AABB] = []   ## коробки в мировых координатах

var wind := Vector3.ZERO           ## м/с
var melt := 0.12                   ## 1/с: таяние (испарение, выпадение)
var drag := 0.8                    ## 1/с: скорость взвеси -> ветер
var turbulence := 3.0              ## м/с: вихри
var turb_scale := 1.0 / 4.0        ## 1/м: размер вихрей ~ 4 м
var settle := 0.25                 ## м/с: оседание
var carry := 0.35                  ## доля скорости носителя, передаваемая воздуху
var gravity := 9.81
var follow: Node3D                 ## окно идёт за этим узлом (центр низа сетки), сдвиг на целые клетки
var ship: Node3D                   ## препятствие: коробки spray_boxes() в его осях (+ обводы - step_compiler)
var paused := false                ## время моря стоит - взвесь замирает
## Свой вычислительный шейдер шага: func(rd: RenderingDevice, path: String) -> RID. Игра с судном раскрывает здесь
## обводы корпуса (HullShader); пусто - step.glsl аддона, препятствия - коробками.
static var step_compiler := Callable()

# заливка (дым CS2)
var radius := 6.0
var grow_time := 1.6
var life := 18.0
var fade_time := 3.0
var top_thin := 0.45
var relax_per_frame := 4

var gpu_ready := false
var active := false                ## есть ли взвесь (для эффекта)
var age := -1.0                    ## с от заливки; < 0 - заливки нет
var carriers: Array = []           ## [pos, vel, r, rate, age, life, grow, drag]

const MAX_CARRIERS := 384
const MAX_BOXES := 64
const NOISE_N := 64
const DIR := "res://addons/terra_water/shaders/dense_spray/"

var _rd: RenderingDevice
var _sh := {}
var _p := {}
var _dist := [RID(), RID()]
var _dens := [RID(), RID()]
var _vel := [RID(), RID()]
var _cur := 0                      ## текущие dens/vel
var _ping := 0                     ## текущий dist
var _solid: RID
var _fill: RID
var _noise: RID
var _pk: RID
var _shipbuf: RID
var _ubo: RID
var _s_lin: RID
var _s_rep: RID
var _src := Vector3i.ZERO
var _need_init := false
var _relax_left := 0
var _quiet := 0.0                  ## с без источников
var _org := Vector3.ZERO           ## угол сетки (мир), по клеткам


func _ready() -> void:
	_org = _origin_for(global_position)
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return
	RenderingServer.call_on_render_thread(_init_rd)


func _exit_tree() -> void:
	if _rd:
		RenderingServer.call_on_render_thread(_free_rd)


func _origin_for(center_bottom: Vector3) -> Vector3:
	var o := center_bottom - Vector3(dim.x * cell * 0.5, 0.0, dim.z * cell * 0.5)
	return (o / cell).floor() * cell


func origin() -> Vector3:
	return _org


func size_m() -> Vector3:
	return Vector3(dim) * cell


func dens_tex() -> RID:
	return _dens[_cur]


func noise_tex() -> RID:
	return _noise


## Дым CS2 от точки (мир), радиус r м.
func detonate(world_pos: Vector3, r := -1.0) -> void:
	if r > 0.0:
		radius = r
	var c := Vector3i(((world_pos - _org) / cell).floor())
	_src = c.clamp(Vector3i.ZERO, dim - Vector3i.ONE)
	age = 0.0
	_need_init = true
	_relax_left = int(radius / cell * 1.6) + 8
	upload_obstacles()


## Носитель капель: сфера r0 м из pos со скоростью vel, наливает rate плотности в секунду, живёт life с,
## растёт на grow м/с (облако разбухает), сопротивление dr 1/с (капли тормозит воздух).
func launch(pos: Vector3, vel: Vector3, r0 := 0.8, rate := 6.0, life_s := 1.5, grow := 1.2, dr := 0.9) -> void:
	if carriers.size() >= MAX_CARRIERS:
		carriers.pop_front()
	carriers.append([pos, vel, r0, rate, 0.0, life_s, grow, dr])
	active = true
	_quiet = 0.0


func _process(delta: float) -> void:
	if not gpu_ready or paused:
		return
	# окно за целью - на целые клетки
	var shift := Vector3i.ZERO
	if follow:
		var o := _origin_for(follow.global_position)
		shift = Vector3i(((o - _org) / cell).round())
		_org += Vector3(shift) * cell
	# носители: баллистика, сопротивление к ветру, рост
	var pk := PackedFloat32Array()
	var inv := Transform3D()
	var boxes: Array = []
	if ship and is_instance_valid(ship):
		inv = ship.global_transform.affine_inverse()
		boxes = _obstacles()
	var i := carriers.size() - 1
	while i >= 0:
		var c: Array = carriers[i]
		c[4] = float(c[4]) + delta
		if float(c[4]) > float(c[5]):
			carriers.remove_at(i)
			i -= 1
			continue
		var v: Vector3 = c[1]
		v.y -= gravity * delta
		v = wind + (v - wind) * exp(-float(c[7]) * delta)
		c[1] = v
		c[0] = (c[0] as Vector3) + v * delta
		c[2] = float(c[2]) + float(c[6]) * delta
		if not boxes.is_empty():
			_collide(c, inv, boxes)
		i -= 1
	for c in carriers:
		var p: Vector3 = c[0]
		var v: Vector3 = c[1]
		var fade := 1.0 - smoothstep(0.7, 1.0, float(c[4]) / float(c[5]))
		pk.append_array([p.x, p.y, p.z, float(c[2]), v.x, v.y, v.z, float(c[3]) * fade])
	# заливка
	var fill_k := 0.0
	var r_cells := 0.0
	if age >= 0.0:
		age += delta
		var g := clampf(age / grow_time, 0.0, 1.0)
		r_cells = radius / cell * (1.0 - pow(1.0 - g, 3.0))
		fill_k = 1.0 - smoothstep(life - fade_time, life, age)
		if age > life:
			age = -1.0
			fill_k = 0.0
	if carriers.is_empty() and age < 0.0:
		_quiet += delta
	else:
		_quiet = 0.0
		active = true
	if _quiet > 4.0 / maxf(melt, 0.05):
		active = false
		return
	var init := _need_init
	_need_init = false
	var n := relax_per_frame if _relax_left > 0 else 0
	_relax_left -= n
	RenderingServer.call_on_render_thread(_step.bind(delta, shift, pk, carriers.size(), init, n, r_cells, fill_k, _ship_data()))


## Окно - сразу на место follow (пока взвеси нет: переносить нечего).
func reset_window() -> void:
	if follow != null and follow.is_inside_tree():
		_org = _origin_for(follow.global_position)


## Плавающее начало сдвинулось на d (xz): окно и носители - на тех же местах мира.
func shift_origin(d: Vector2) -> void:
	var v := Vector3(d.x, 0.0, d.y)
	_org -= v
	for c in carriers:
		c[0] = (c[0] as Vector3) - v


## Точка в окне с запасом margin клеток от краёв (вверху - с запасом по высоте up м).
func holds(p: Vector3, up := 0.0, margin := 6.0) -> bool:
	var e := _org + size_m()
	var m := cell * margin
	return p.x > _org.x + m and p.z > _org.z + m and p.x < e.x - m and p.z < e.z - m and p.y > _org.y and p.y + up < e.y


## Препятствия (оси ship, пары min / max).
func _obstacles() -> Array:
	if ship and is_instance_valid(ship) and ship.has_method(&"spray_boxes"):
		return ship.call(&"spray_boxes")
	return []


## Носитель у надстройки (лобовые стёкла, рубка): упирается и растекается по стене - скорость к стене гасится,
## остаток уходит вверх и в стороны, облако разбухает и на миг густеет («шлепок» в стекло).
func _collide(c: Array, inv: Transform3D, boxes: Array) -> void:
	var r := float(c[2]) * 0.5
	var lp: Vector3 = inv * (c[0] as Vector3)
	for j in range(0, boxes.size() - 1, 2):
		var lo: Vector3 = boxes[j] - Vector3.ONE * r
		var hi: Vector3 = boxes[j + 1] + Vector3.ONE * r
		if lp.x <= lo.x or lp.y <= lo.y or lp.z <= lo.z or lp.x >= hi.x or lp.y >= hi.y or lp.z >= hi.z:
			continue
		# грань меньшего проникновения - нормаль наружу
		var pen := [lp.x - lo.x, hi.x - lp.x, lp.y - lo.y, hi.y - lp.y, lp.z - lo.z, hi.z - lp.z]
		var best := 0
		for q in 6:
			if pen[q] < pen[best]:
				best = q
		var n := Vector3.ZERO
		n[best / 2] = -1.0 if best % 2 == 0 else 1.0
		var b := inv.affine_inverse().basis
		var nw := (b * n).normalized()
		var vs := (ship as RigidBody3D).linear_velocity if ship is RigidBody3D else Vector3.ZERO
		var v: Vector3 = (c[1] as Vector3) - vs          # относительно судна
		var vn := v.dot(nw)
		if vn < 0.0:
			var spd := v.length()
			var up := (b * Vector3.UP).normalized()
			v = (v - nw * vn + up * spd * 0.25) * 0.55
			c[1] = vs + v
			if c.size() < 9:
				c.append(true)
				c[3] = float(c[3]) * 1.8      # шлепок: густеет
				c[6] = float(c[6]) * 2.5      # и растекается
				c[5] = minf(float(c[5]), float(c[4]) + 0.45)   # и стекает: у стекла - доли секунды
		# вытолкнуть на грань
		lp[best / 2] = lo[best / 2] if best % 2 == 0 else hi[best / 2]
		c[0] = inv.affine_inverse() * lp
		return


## Судно для шага: мир -> оси судна, коробки надстройки.
func _ship_data() -> PackedByteArray:
	var f := PackedFloat32Array()
	var nb := 0
	var boxes: Array = []
	var has := ship != null and is_instance_valid(ship)
	if has:
		var m := Projection(ship.global_transform.affine_inverse())
		for c in 4:
			var v: Vector4 = m[c]
			f.append_array([v.x, v.y, v.z, v.w])
		boxes = _obstacles()
		nb = mini(boxes.size() / 2, MAX_BOXES)
	else:
		f.resize(16)
	var b := f.to_byte_array()
	b.append_array(PackedInt32Array([1 if has else 0, nb, 0, 0]).to_byte_array())
	var bf := PackedFloat32Array()
	for i in nb * 2:
		var v: Vector3 = boxes[i]
		bf.append_array([v.x, v.y, v.z, 0.0])
	b.append_array(bf.to_byte_array())
	return b


func _tex3(fmt: int, n: Vector3i, usage: int) -> RID:
	var f := RDTextureFormat.new()
	f.texture_type = RenderingDevice.TEXTURE_TYPE_3D
	f.width = n.x
	f.height = n.y
	f.depth = n.z
	f.format = fmt
	f.usage_bits = usage
	return _rd.texture_create(f, RDTextureView.new())


func _load(k: String) -> RID:
	if k == "step" and step_compiler.is_valid():
		return step_compiler.call(_rd, DIR + "step.glsl")
	# load, а не preload: слой новый, и редактор при первом открытии проекта собирает скрипты аддона раньше, чем
	# импортирует новые .glsl - с preload аддон не включился бы
	var f := load(DIR + k + ".glsl") as RDShaderFile
	if f == null:
		return RID()
	var sp := f.get_spirv()
	if sp.compile_error_compute != "":
		push_error("DenseSpray: " + k + ".glsl: " + sp.compile_error_compute)
		return RID()
	return _rd.shader_create_from_spirv(sp)


func _init_rd() -> void:
	for k in ["fill", "noise", "step"]:
		_sh[k] = _load(k)
		if not (_sh[k] as RID).is_valid():
			return
		_p[k] = _rd.compute_pipeline_create(_sh[k])
	var S := RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	var ST := RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	var UP := RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	for j in 2:
		_dist[j] = _tex3(RenderingDevice.DATA_FORMAT_R32_SFLOAT, dim, ST)
		_dens[j] = _tex3(RenderingDevice.DATA_FORMAT_R16_SFLOAT, dim, ST | S | UP | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT)
		_vel[j] = _tex3(RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT, dim, ST | S | UP)
		_rd.texture_clear(_dens[j], Color(0, 0, 0, 0), 0, 1, 0, 1)
		_rd.texture_clear(_vel[j], Color(0, 0, 0, 0), 0, 1, 0, 1)
	_solid = _tex3(RenderingDevice.DATA_FORMAT_R8_UNORM, dim, ST | UP)
	_fill = _tex3(RenderingDevice.DATA_FORMAT_R16_SFLOAT, dim, ST | UP)
	_rd.texture_clear(_solid, Color(0, 0, 0, 0), 0, 1, 0, 1)
	_rd.texture_clear(_fill, Color(0, 0, 0, 0), 0, 1, 0, 1)
	_noise = _tex3(RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM, Vector3i(NOISE_N, NOISE_N, NOISE_N), ST | S)
	_pk = _rd.storage_buffer_create(MAX_CARRIERS * 32)
	_shipbuf = _rd.storage_buffer_create(64 + 16 + MAX_BOXES * 32)
	_ubo = _rd.uniform_buffer_create(16 * 6)
	var sl := RDSamplerState.new()
	sl.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sl.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sl.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	sl.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	sl.repeat_w = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_s_lin = _rd.sampler_create(sl)
	var sr := RDSamplerState.new()
	sr.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sr.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sr.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	sr.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	sr.repeat_w = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	_s_rep = _rd.sampler_create(sr)
	# шум - один раз
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _p["noise"])
	_rd.compute_list_bind_uniform_set(cl, UniformSetCacheRD.get_cache(_sh["noise"], 0, [_img(0, _noise)]), 0)
	var pc := PackedInt32Array([NOISE_N, NOISE_N, NOISE_N, 0]).to_byte_array()
	_rd.compute_list_set_push_constant(cl, pc, pc.size())
	_rd.compute_list_dispatch(cl, NOISE_N / 4, NOISE_N / 4, NOISE_N / 4)
	_rd.compute_list_end()
	gpu_ready = true


func _free_rd() -> void:
	var all: Array = [_dist[0], _dist[1], _dens[0], _dens[1], _vel[0], _vel[1], _solid, _fill, _noise, _pk, _shipbuf, _ubo, _s_lin, _s_rep]
	all.append_array(_p.values())
	all.append_array(_sh.values())
	for r in all:
		if (r as RID).is_valid():
			_rd.free_rid(r)
	gpu_ready = false


func _img(binding: int, rid: RID) -> RDUniform:
	return _uni(RenderingDevice.UNIFORM_TYPE_IMAGE, binding, [rid])


func _uni(type: int, binding: int, ids: Array) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = type
	u.binding = binding
	for id in ids:
		u.add_id(id)
	return u


## Препятствия -> маска клеток (CPU; стенд - раз, окно на месте).
func upload_obstacles() -> void:
	var data := PackedByteArray()
	data.resize(dim.x * dim.y * dim.z)
	data.fill(0)
	for b in obstacles:
		var lo := Vector3i(((b.position - _org) / cell).floor()).clamp(Vector3i.ZERO, dim - Vector3i.ONE)
		var hi := Vector3i(((b.end - _org) / cell).ceil()).clamp(Vector3i.ZERO, dim)
		for z in range(lo.z, hi.z):
			for y in range(lo.y, hi.y):
				for x in range(lo.x, hi.x):
					data[(z * dim.y + y) * dim.x + x] = 255
	RenderingServer.call_on_render_thread(func() -> void:
		if _solid.is_valid():
			_rd.texture_update(_solid, 0, data))


func _fill_pass(cl: int, mode: int, src_i: int, r_cells: float, k: float) -> void:
	var us := UniformSetCacheRD.get_cache(_sh["fill"], 0, [_img(0, _dist[src_i]), _img(1, _dist[1 - src_i]), _img(2, _solid), _img(3, _fill)])
	_rd.compute_list_bind_uniform_set(cl, us, 0)
	var pc := PackedInt32Array([dim.x, dim.y, dim.z, mode, _src.x, _src.y, _src.z, 0]).to_byte_array()
	pc.append_array(PackedFloat32Array([r_cells, maxf(r_cells * 0.45, 2.0), k, top_thin]).to_byte_array())
	_rd.compute_list_set_push_constant(cl, pc, pc.size())
	_rd.compute_list_dispatch(cl, (dim.x + 3) / 4, (dim.y + 3) / 4, (dim.z + 3) / 4)
	_rd.compute_list_add_barrier(cl)


func _step(dt: float, shift: Vector3i, pk: PackedFloat32Array, npk: int, init: bool, relax: int, r_cells: float, fill_k: float, shipb: PackedByteArray) -> void:
	if not gpu_ready or _rd == null:
		return
	_rd.buffer_update(_shipbuf, 0, shipb.size(), shipb)
	if npk > 0:
		var b := pk.to_byte_array()
		_rd.buffer_update(_pk, 0, b.size(), b)
	var u := PackedFloat32Array([_org.x, _org.y, _org.z, cell])
	var ub := u.to_byte_array()
	ub.append_array(PackedInt32Array([dim.x, dim.y, dim.z, npk]).to_byte_array())
	ub.append_array(PackedFloat32Array([wind.x, wind.y, wind.z, dt,
		melt, drag, turbulence, settle,
		shift.x, shift.y, shift.z, Time.get_ticks_msec() * 0.001,
		1.0 if fill_k > 0.0 else 0.0, turb_scale, carry, 0.0]).to_byte_array())
	_rd.buffer_update(_ubo, 0, ub.size(), ub)
	var cl := _rd.compute_list_begin()
	if r_cells > 0.0 or init:
		_rd.compute_list_bind_compute_pipeline(cl, _p["fill"])
		if init:
			_fill_pass(cl, 0, 1, 0.0, 0.0)
			_ping = 0
		for j in relax:
			_fill_pass(cl, 1, _ping, 0.0, 0.0)
			_ping = 1 - _ping
		_fill_pass(cl, 2, _ping, r_cells, fill_k)
	_rd.compute_list_bind_compute_pipeline(cl, _p["step"])
	var us := UniformSetCacheRD.get_cache(_sh["step"], 0, [
		_uni(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 0, [_s_lin, _dens[_cur]]),
		_uni(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 1, [_s_lin, _vel[_cur]]),
		_img(2, _dens[1 - _cur]), _img(3, _vel[1 - _cur]), _img(4, _solid), _img(5, _fill),
		_uni(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 6, [_s_rep, _noise]),
		_uni(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 7, [_pk]),
		_uni(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, 8, [_ubo]),
		_uni(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 9, [_shipbuf])])
	_rd.compute_list_bind_uniform_set(cl, us, 0)
	_rd.compute_list_dispatch(cl, (dim.x + 3) / 4, (dim.y + 3) / 4, (dim.z + 3) / 4)
	_rd.compute_list_end()
	_cur = 1 - _cur


## Отладка: максимум плотности и число непустых клеток (чтение с GPU - медленно, только для стендов).
func debug_stats() -> Vector2:
	if not gpu_ready:
		return Vector2.ZERO
	var b := _rd.texture_get_data(_dens[_cur], 0)
	var f := b.to_float32_array() if b.size() == dim.x * dim.y * dim.z * 4 else PackedFloat32Array()
	var mx := 0.0
	var nz := 0
	if f.is_empty():
		for i in range(0, b.size(), 2):
			var h := b.decode_half(i)
			mx = maxf(mx, h)
			nz += 1 if h > 0.01 else 0
	else:
		for h in f:
			mx = maxf(mx, h)
			nz += 1 if h > 0.01 else 0
	return Vector2(mx, nz)
