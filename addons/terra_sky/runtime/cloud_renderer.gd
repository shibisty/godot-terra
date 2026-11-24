@tool
class_name CloudRenderer
extends Node
## Объёмные облака вычислительным проходом (WS0, перенос CloudRenderer Mariner; как X-Ray DG net549/578): марш в
## 1/res_div экрана (shaders/clouds/clouds_march.glsl, слои WS1 - cloud_layers.gdshaderinc) + накопление по кадрам с
## перепроекцией (clouds_resolve.glsl). Результат - текстура для шейдера неба (terra_sky.gdshader, clouds_tex):
## rgb - свет облаков в цвете (CL: свет облаков - CloudLight.pack, общий с маршем в небе), a - пропускание. Шум - запечённые
## тайлящиеся 3D-текстуры Перлин-Уорли (data/clouds/*.bin), общие с шейдером неба (те же текстуры через
## texture_get_rd_texture). Куб отражений - марш в самом шейдере неба (меньше шагов).
## Hi-Z прошлого кадра (HiZEffect) - не маршить там, где кадр закрыт геометрией (в игре; в редакторе - без него).
## Параметры кадра даёт sky (TerraSky.cloud_params()); камера - sky.camera() (в редакторе - камера вьюпорта 3D).

var sky: Node                      ## TerraSky: cloud_params(), camera()
var steps := 64
var use_hiz := true                ## не маршить там, где кадр закрыт геометрией (Hi-Z прошлого кадра)
var res_div := 2                   ## делитель разрешения марша (качество: 2 - половина, 3, 4 - четверть)
var history := 0.88                ## вес истории для своего пикселя шахматки (0 - без накопления)
var gpu_ready := false
var texture: Texture2DRD
## CL3: карта теней облаков на земле (clouds_shadow.glsl): r - пропускание прямого света, тексель - точка на уровне
## моря; глобальные униформы terra_cloud_shadow* (project.godot) читают рельеф, растения, вода.
var shadows := true
var shadow_size := 16000.0         ## м: сторона карты вокруг камеры
var shadow_res := 256
var shadow_steps := 24
var shadow_texture: Texture2DRD
var shadow_rect := Vector4.ZERO    ## угол x, z, размер, текселей (0 - карты нет)
var shape_tex: Texture3D           ## шум формы (ImageTexture3D TerraSky)
var detail_tex: Texture3D

const PARAM_FLOATS := 32 + 8 * 4 + 36 * 4 + CloudLight.LIT_VEC4 * 4
const NEAR_D := 0.75               ## м: ближайшая геометрия - для оценки параллакса Hi-Z

var _rd: RenderingDevice
var _sh_march: RID
var _sh_res: RID
var _sh_shadow: RID
var _p_shadow: RID
var _shadow_img: RID
var _shadow_set: RID
var _p_march: RID
var _p_res: RID
var _shape: RID
var _detail: RID
var _sampler: RID
var _sampler_clamp: RID
var _sampler_near: RID
var _dummy: RID
var _ubo: RID
var _fresh: RID
var _hist := [RID(), RID()]
var _cur := 0
var _size := Vector2i.ZERO
var _frame := 0
var _prev_vp := Projection()
var _sets := {}
var _prev_lp := Vector3(INF, INF, INF)
var _motion_prev := 0.0


func _enter_tree() -> void:
	# и при повторном входе в дерево (редактор: смена вкладки сцены) - ресурсы GPU освобождаются в _exit_tree
	_rd = RenderingServer.get_rendering_device()
	if _rd == null or shape_tex == null or detail_tex == null or gpu_ready:
		return
	texture = Texture2DRD.new()
	shadow_texture = Texture2DRD.new()
	RenderingServer.call_on_render_thread(_init_rd.bind(shape_tex.get_rid(), detail_tex.get_rid()))


func _shader(path: String) -> RID:
	var f: RDShaderFile = load(path)
	if f == null:
		push_error("CloudRenderer: нет " + path)
		return RID()
	var sp := f.get_spirv()
	if sp.compile_error_compute != "":
		push_error("CloudRenderer: " + sp.compile_error_compute)
		return RID()
	return _rd.shader_create_from_spirv(sp)


func _init_rd(shape_rid: RID, detail_rid: RID) -> void:
	_sh_march = _shader("res://addons/terra_sky/shaders/clouds/clouds_march.glsl")
	_sh_res = _shader("res://addons/terra_sky/shaders/clouds/clouds_resolve.glsl")
	if not _sh_march.is_valid() or not _sh_res.is_valid():
		return
	_shape = RenderingServer.texture_get_rd_texture(shape_rid)
	_detail = RenderingServer.texture_get_rd_texture(detail_rid)
	if not _shape.is_valid() or not _detail.is_valid():
		push_warning("CloudRenderer: шум облаков не на GPU - облака из шейдера неба")
		return
	_p_march = _rd.compute_pipeline_create(_sh_march)
	_p_res = _rd.compute_pipeline_create(_sh_res)
	var ss := RDSamplerState.new()
	ss.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	ss.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	ss.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	ss.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	ss.repeat_w = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	_sampler = _rd.sampler_create(ss)
	var sc := RDSamplerState.new()
	sc.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sc.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sc.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	sc.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_sampler_clamp = _rd.sampler_create(sc)
	_ubo = _rd.uniform_buffer_create(PARAM_FLOATS * 4)
	_sampler_near = _rd.sampler_create(RDSamplerState.new())
	var df := RDTextureFormat.new()
	df.width = 1
	df.height = 1
	df.format = RenderingDevice.DATA_FORMAT_R32_SFLOAT
	df.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	_dummy = _rd.texture_create(df, RDTextureView.new(), [PackedFloat32Array([0.0]).to_byte_array()])
	# CL3: тени облаков
	_sh_shadow = _shader("res://addons/terra_sky/shaders/clouds/clouds_shadow.glsl")
	if _sh_shadow.is_valid():
		_p_shadow = _rd.compute_pipeline_create(_sh_shadow)
		var sf := RDTextureFormat.new()
		sf.width = shadow_res
		sf.height = shadow_res
		sf.format = RenderingDevice.DATA_FORMAT_R16_SFLOAT
		sf.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
		_shadow_img = _rd.texture_create(sf, RDTextureView.new())
		_rd.texture_clear(_shadow_img, Color(1, 1, 1, 1), 0, 1, 0, 1)
		_shadow_set = _rd.uniform_set_create([_u_tex(0, _sampler, _shape), _u_tex(1, _sampler, _detail), _u_img(2, _shadow_img), _u_buf(3)], _sh_shadow, 0)
		shadow_texture.texture_rd_rid = _shadow_img
	gpu_ready = true


func _make_targets(sz: Vector2i) -> void:
	if texture and texture.texture_rd_rid.is_valid():
		texture.texture_rd_rid = RID()      # сначала отвязать (иначе Texture2DRD держит удалённую текстуру)
	for r in [_fresh, _hist[0], _hist[1]]:
		if r.is_valid():
			_rd.free_rid(r)
	_sets.clear()
	var fmt := RDTextureFormat.new()
	fmt.width = sz.x
	fmt.height = sz.y
	fmt.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	fmt.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
	var fh := RDTextureFormat.new()
	fh.width = (sz.x + 1) / 2
	fh.height = (sz.y + 1) / 2
	fh.format = fmt.format
	fh.usage_bits = fmt.usage_bits
	_fresh = _rd.texture_create(fh, RDTextureView.new())
	_hist[0] = _rd.texture_create(fmt, RDTextureView.new())
	_hist[1] = _rd.texture_create(fmt, RDTextureView.new())
	for t in [_fresh, _hist[0], _hist[1]]:
		_rd.texture_clear(t, Color(0, 0, 0, 1), 0, 1, 0, 1)
	_size = sz


func _u_tex(binding: int, sampler: RID, tex: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	u.binding = binding
	u.add_id(sampler)
	u.add_id(tex)
	return u


func _u_img(binding: int, tex: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u.binding = binding
	u.add_id(tex)
	return u


func _u_buf(binding: int) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
	u.binding = binding
	u.add_id(_ubo)
	return u


func _set_march(hz_on: bool) -> RID:
	var hz := HiZEffect.texture if hz_on and HiZEffect.texture.is_valid() else _dummy
	var key := "m%d" % hz.get_id()
	if not _sets.has(key):
		for k in _sets.keys():
			if str(k).begins_with("m"):
				_sets.erase(k)
		_sets[key] = _rd.uniform_set_create([_u_tex(0, _sampler, _shape), _u_tex(1, _sampler, _detail), _u_img(2, _fresh), _u_buf(3),
			_u_tex(4, _sampler_near, hz)], _sh_march, 0)
	return _sets[key]


func _set_res(cur: int) -> RID:
	var key := "r%d" % cur
	if not _sets.has(key):
		_sets[key] = _rd.uniform_set_create([_u_tex(0, _sampler_clamp, _fresh), _u_tex(1, _sampler_clamp, _hist[1 - cur]),
			_u_img(2, _hist[cur]), _u_buf(3)], _sh_res, 0)
	return _sets[key]


static func _mat_floats(m: Projection) -> PackedFloat32Array:
	var f := PackedFloat32Array()
	for c in [m.x, m.y, m.z, m.w]:
		var v: Vector4 = c
		f.append_array([v.x, v.y, v.z, v.w])
	return f


func _process(_delta: float) -> void:
	if not gpu_ready or sky == null:
		return
	if bool(sky.get("still_idle")):
		return          # 24.11: редактор, «Простой вид», ничего не меняется - облака не пересчитываем
	var cam: Camera3D = sky.camera()
	if cam == null:
		return
	var vp := cam.get_viewport()
	var full := vp.get_visible_rect().size
	var sz := Vector2i(maxi(int(full.x) / res_div, 8), maxi(int(full.y) / res_div, 8))
	var proj := cam.get_camera_projection()
	var rot := Projection(Transform3D(cam.global_transform.basis.orthonormalized().inverse(), Vector3.ZERO))
	var vpm := proj * rot
	var p: Dictionary = sky.cloud_params()
	var f := PackedFloat32Array()
	f.append_array(_mat_floats(vpm.inverse()))
	f.append_array(_mat_floats(_prev_vp))
	var cp := cam.global_position
	f.append_array([cp.x, cp.y, cp.z, float(_frame)])
	f.append_array([sz.x, sz.y, 1.0 / sz.x, 1.0 / sz.y])
	var ld: Vector3 = p["light_dir"]
	f.append_array([ld.x, ld.y, ld.z, p["light"]])
	f.append_array([p["haze"], float(steps), p["time"], history if _frame > 2 else 0.0])
	# Hi-Z прошлого кадра: уровень по оценке параллакса ближней геометрии за кадр (сдвиг камеры), при очень
	# быстром движении проверка выключается (как в Mariner)
	var hb := HiZEffect.base_size
	var focal := proj.y.y * 0.5 * full.y
	var motion := 0.0 if not is_finite(_prev_lp.x) else cp.distance_to(_prev_lp) * focal / NEAR_D
	_prev_lp = cp
	var lvl := hiz_level_for_motion(maxf(motion, _motion_prev))
	_motion_prev = motion
	var hz_on := use_hiz and not Engine.is_editor_hint() and HiZEffect.texture.is_valid() and hb.x > 2 and lvl >= 0
	lvl = maxi(lvl, 1)
	f.append_array([1.0 if hz_on else 0.0, float(lvl), float(maxi(hb.x >> lvl, 1)), float(maxi(hb.y >> lvl, 1))])
	f.append_array([float(p["count"]), float(p["light_steps"]), float(p["max_dist"]), 0.0])
	var lay: PackedVector4Array = p["layers"]
	for i in 36:
		var v: Vector4 = lay[i] if i < lay.size() else Vector4.ZERO
		f.append_array([v.x, v.y, v.z, v.w])
	var lit: PackedVector4Array = p["lit"]
	for i in CloudLight.LIT_VEC4:
		var v: Vector4 = lit[i] if i < lit.size() else Vector4.ZERO
		f.append_array([v.x, v.y, v.z, v.w])
	_prev_vp = vpm
	_frame += 1
	# CL3: тени облаков - карта вокруг камеры (угол по сетке текселя: без «плавания» при движении), раз в 2 кадра
	var pc := PackedByteArray()
	if shadows and _p_shadow.is_valid() and (_frame & 1) == 0:
		var tx := shadow_size / shadow_res
		var c0 := Vector2(floor((cp.x - shadow_size * 0.5) / tx) * tx, floor((cp.z - shadow_size * 0.5) / tx) * tx)
		shadow_rect = Vector4(c0.x, c0.y, shadow_size, shadow_res)
		pc = PackedFloat32Array([c0.x, c0.y, shadow_size, float(shadow_res), ld.x, ld.y, ld.z, float(shadow_steps)]).to_byte_array()
	elif not shadows:
		shadow_rect = Vector4.ZERO
	RenderingServer.call_on_render_thread(_dispatch.bind(f.to_byte_array(), sz, hz_on, pc))


## Уровень Hi-Z для проверки «закрыто» при сдвиге силуэтов на motion_px пикселей за кадр: тексель уровня l -
## 2^(l+1) px экрана, запас проверки 3x3 - один тексель; -1 - не хватает и самого грубого уровня (проверка выкл).
static func hiz_level_for_motion(motion_px: float) -> int:
	var need := maxf(motion_px + 2.0, 4.0)
	var l := maxi(int(ceil(log(need) / log(2.0))) - 1, 1)
	return l if l <= HiZEffect.LEVELS - 1 else -1


func _dispatch(params: PackedByteArray, sz: Vector2i, hz_on: bool, shadow_pc := PackedByteArray()) -> void:
	if not gpu_ready:
		return
	if sz != _size:
		_make_targets(sz)
	_rd.buffer_update(_ubo, 0, params.size(), params)
	var gx := (sz.x + 7) / 8
	var gy := (sz.y + 7) / 8
	var hx := ((sz.x + 1) / 2 + 7) / 8          # марш - шахматкой, 1 пиксель из 4 за кадр
	var hy := ((sz.y + 1) / 2 + 7) / 8
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _p_march)
	_rd.compute_list_bind_uniform_set(cl, _set_march(hz_on), 0)
	_rd.compute_list_dispatch(cl, hx, hy, 1)
	_rd.compute_list_add_barrier(cl)
	_rd.compute_list_bind_compute_pipeline(cl, _p_res)
	_rd.compute_list_bind_uniform_set(cl, _set_res(_cur), 0)
	_rd.compute_list_dispatch(cl, gx, gy, 1)
	if shadow_pc.size() > 0 and _shadow_set.is_valid():
		_rd.compute_list_add_barrier(cl)
		_rd.compute_list_bind_compute_pipeline(cl, _p_shadow)
		_rd.compute_list_bind_uniform_set(cl, _shadow_set, 0)
		_rd.compute_list_set_push_constant(cl, shadow_pc, shadow_pc.size())
		_rd.compute_list_dispatch(cl, (shadow_res + 7) / 8, (shadow_res + 7) / 8, 1)
	_rd.compute_list_end()
	texture.texture_rd_rid = _hist[_cur]
	_cur = 1 - _cur


## RID текстуры облаков на GPU (для лучей солнца: пропускание в a) или пустой.
func texture_rid() -> RID:
	return texture.texture_rd_rid if gpu_ready and texture else RID()


func _exit_tree() -> void:
	if _rd == null or not gpu_ready:
		return
	gpu_ready = false
	if texture:
		texture.texture_rd_rid = RID()
	if shadow_texture:
		shadow_texture.texture_rd_rid = RID()
	shadow_rect = Vector4.ZERO
	# шум - текстуры TerraSky (не наши): не освобождаем
	var rids := [_shadow_set, _shadow_img, _p_shadow, _sh_shadow, _fresh, _hist[0], _hist[1], _ubo, _sampler, _sampler_clamp, _p_march, _p_res, _sh_march, _sh_res, _sampler_near, _dummy]
	var rd := _rd        # своя ссылка: при отдельном потоке рендера узел может быть уже освобождён
	RenderingServer.call_on_render_thread(func():
		for r in rids:
			if r.is_valid():
				rd.free_rid(r))
	_fresh = RID()
	_shadow_img = RID()
	_shadow_set = RID()
	_p_shadow = RID()
	_sh_shadow = RID()
	_hist = [RID(), RID()]
	_ubo = RID()
	_sets.clear()
	_size = Vector2i.ZERO
	_frame = 0
