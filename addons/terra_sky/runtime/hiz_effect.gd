class_name HiZEffect
extends CompositorEffect
## Hi-Z на GPU: пирамида самой дальней глубины кадра (shaders/hiz/hiz.glsl), 6 уровней от 1/2 экрана.
## Текстура живёт между кадрами (HiZEffect.texture/levels/base_size - на потоке рендера) - её читают
## эффекты следующего кадра (облака: не маршить там, где весь блок закрыт судном или помещением).
## WS0: перенос из Mariner Simulator (scripts/render/hiz_effect.gd); TerraSky добавляет его в компоновщик своего
## WorldEnvironment в игре (в редакторе не нужен - облака маршатся без Hi-Z).
## VP9: камера кадра пирамиды (cam_xf, cam_proj — мировые оси, проекция Godot), её номер (frame) — отбор закрытых
## деревьев следующего кадра (TerraFloraTrees, terra_flora_hiz.glsl) проверяет шары по пирамиде этого кадра с его
## камерой (перепроекция); ensure() — добавить в компоновщик окружения, если эффекта ещё нет.

const LEVELS := 6
static var texture := RID()          ## r32f с уровнями (на потоке рендера)
static var base_size := Vector2i.ZERO
static var screen_size := Vector2i.ZERO
static var cam_xf := Transform3D()       ## VP9: камера кадра пирамиды (мир)
static var cam_proj := Projection()      ## VP9: её проекция (как RenderSceneData.get_cam_projection)
static var frame := 0                    ## VP9: номер кадра пирамиды (растёт с каждым кадром)
static var _instances := 0

var _rd: RenderingDevice
var _sh: RID
var _p: RID
var _smp: RID
var _views: Array[RID] = []


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	access_resolved_depth = true
	_instances += 1
	RenderingServer.call_on_render_thread(_init_rd)


## VP9: эффект Hi-Z в компоновщике окружения we (нет — добавить; нет компоновщика — создать). → эффект.
static func ensure(we: WorldEnvironment) -> HiZEffect:
	if we == null:
		return null
	var comp := we.compositor
	if comp == null:
		comp = Compositor.new()
		we.compositor = comp
	var list := comp.compositor_effects
	for e in list:
		if e is HiZEffect:
			return e
	var h := HiZEffect.new()
	list.append(h)
	comp.compositor_effects = list
	return h


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd:
		# методы скрипта при удалении уже недоступны - освобождаем на месте
		for r in _views + [texture, _p, _sh, _smp]:
			if r.is_valid():
				_rd.free_rid(r)
		_views.clear()
		texture = RID()


func _init_rd() -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return
	var f: RDShaderFile = load("res://addons/terra_sky/shaders/hiz/hiz.glsl")
	var spirv := f.get_spirv()
	if spirv.compile_error_compute != "":
		push_error("HiZ: " + spirv.compile_error_compute)
		return
	_sh = _rd.shader_create_from_spirv(spirv)
	_p = _rd.compute_pipeline_create(_sh)
	_smp = _rd.sampler_create(RDSamplerState.new())


func _free_tex() -> void:
	for v in _views:
		if v.is_valid():
			_rd.free_rid(v)
	_views.clear()
	if texture.is_valid():
		_rd.free_rid(texture)
	texture = RID()


func _ensure(size: Vector2i) -> void:
	var bs := Vector2i(maxi((size.x + 1) / 2, 1), maxi((size.y + 1) / 2, 1))
	if texture.is_valid() and bs == base_size:
		return
	_free_tex()
	var fmt := RDTextureFormat.new()
	fmt.width = bs.x
	fmt.height = bs.y
	fmt.mipmaps = LEVELS
	fmt.format = RenderingDevice.DATA_FORMAT_R32_SFLOAT
	fmt.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT \
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT      # VP9: проверки читают пирамиду (flora_gpu_check)
	texture = _rd.texture_create(fmt, RDTextureView.new())
	for l in LEVELS:
		_views.append(_rd.texture_create_shared_from_slice(RDTextureView.new(), texture, 0, l, 1, RenderingDevice.TEXTURE_SLICE_2D))
	base_size = bs


## Замеры (veg_bench, GPUPROF): метка GPU вокруг прохода пирамиды (пара «имя>» / «имя<»).
static var gpu_marks := false

func _render_callback(callback_type: int, render_data: RenderData) -> void:
	_run(callback_type, render_data)


func _run(callback_type: int, render_data: RenderData) -> void:
	if _rd == null or not _p.is_valid() or callback_type != effect_callback_type:
		return
	var rsb := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	if rsb == null:
		return
	var size := rsb.get_internal_size()
	if size.x == 0 or size.y == 0:
		return
	_ensure(size)
	screen_size = size
	var sd := render_data.get_render_scene_data()
	if sd != null:
		cam_xf = sd.get_cam_transform()
		cam_proj = sd.get_cam_projection()
	frame += 1
	var src := rsb.get_depth_layer(0)
	var ssz := size
	if gpu_marks:
		_rd.capture_timestamp("пирамида Hi-Z>")
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _p)
	for l in LEVELS:
		var dsz := Vector2i(maxi(base_size.x >> l, 1), maxi(base_size.y >> l, 1))
		var u0 := RDUniform.new()
		u0.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
		u0.binding = 0
		u0.add_id(_smp)
		u0.add_id(src)
		var u1 := RDUniform.new()
		u1.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		u1.binding = 1
		u1.add_id(_views[l])
		var us := UniformSetCacheRD.get_cache(_sh, 0, [u0, u1])
		var pc := PackedInt32Array([ssz.x, ssz.y, dsz.x, dsz.y]).to_byte_array()
		_rd.compute_list_bind_uniform_set(cl, us, 0)
		_rd.compute_list_set_push_constant(cl, pc, pc.size())
		_rd.compute_list_dispatch(cl, (dsz.x + 7) / 8, (dsz.y + 7) / 8, 1)
		_rd.compute_list_add_barrier(cl)
		src = _views[l]
		ssz = dsz
	_rd.compute_list_end()
	if gpu_marks:
		_rd.capture_timestamp("пирамида Hi-Z<")
