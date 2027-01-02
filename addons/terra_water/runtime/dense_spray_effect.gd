@tool
class_name DenseSprayEffect
extends CompositorEffect
## Плотная взвесь (DenseSpray): трассировка объёма в половинном разрешении (march.glsl) и сборка в кадр с
## увеличением по глубине (composite.glsl). После прозрачных, до тонмаппера (HDR). Свет - солнце (sun),
## небо сверху/снизу; параметры вида - здесь. Перенесено из ship-simulator (scripts/render/dense_spray_effect.gd).

var spray: DenseSpray
var sun_dir := Vector3(0.3, 0.8, 0.2).normalized()   ## к светилу (свет - TerraOcean.light_params, ставит владелец)
var sun_col := Color(1, 0.97, 0.92)        ## прямой свет: цвет x сила
var sea_level := 0.0                       ## м, координаты сцены
var water_glow := Color(0.16, 0.42, 0.44)  ## свет воды на просвет (пресет моря)
var sea_height := 6.0                      ## м: переход цвета от моря у воды к белому выше
var sea_mass_r := 4.0                      ## м: цвет моря - только если вокруг на этом радиусе сплошная толща
var sea_mix := 0.7                         ## насколько низ взвеси - цвет моря (0 - белая вся)
var sky_top := Color(0.3, 0.36, 0.45)      ## свет неба сверху (линейный, HDR)
var sky_bottom := Color(0.1, 0.1, 0.1)   ## снизу (море, земля)
var sigma := 2.5                           ## 1/м при плотности 1 (взвесь у CS2 непрозрачна за 1-2 м)
var steps := 220                           ## шагов луча не больше (пустоту пропускает по 2 клетки)
var shadow_steps := 7
var noise_scale := 1.0 / 8.0               ## 1/м: клубы ~ 2 м (повтор шума 8 м, 4 ячейки; мелкие - x2.2)
var erosion := 0.9                         ## край клубов
var detail := 0.45                         ## мелкие клубы
var octaves := 3
var relief := 0.0                          ## 0..1: складки и впадины темнее (0 - как у взвеси от судна)
var albedo := 0.98
var phase_g := 0.6
var wind := Vector3(0.3, 0.08, 0.1)        ## м/с: рисунок клубов плывёт
var crisp := 0.3                           ## чёткость поверхности клуба (меньше - чётче)
var scale := 2                             ## делитель разрешения по осям

var _rd: RenderingDevice
var _sh_march: RID
var _sh_comp: RID
var _p_march: RID
var _p_comp: RID
var _ubo: RID
var _s_lin: RID
var _s_rep: RID
var _s_near: RID
var _vol: RID
var _vsize := Vector2i.ZERO
var _frame := 0
var _ok := false

const MARCH := "res://addons/terra_water/shaders/dense_spray/march.glsl"
const COMPOSITE := "res://addons/terra_water/shaders/dense_spray/composite.glsl"
const UBO_SIZE := 64 * 2 + 16 * 12


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	access_resolved_depth = true
	access_resolved_color = true
	RenderingServer.call_on_render_thread(_init_rd)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd:
		for r in [_vol, _ubo, _p_march, _p_comp, _sh_march, _sh_comp, _s_lin, _s_rep, _s_near]:
			if r.is_valid():
				_rd.free_rid(r)


func _load(path: String) -> RID:
	var f := load(path) as RDShaderFile        # не preload: см. DenseSpray._load
	if f == null:
		return RID()
	var sp := f.get_spirv()
	if sp.compile_error_compute != "":
		push_error("DenseSprayEffect: " + sp.compile_error_compute)
		return RID()
	return _rd.shader_create_from_spirv(sp)


func _init_rd() -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return
	_sh_march = _load(MARCH)
	_sh_comp = _load(COMPOSITE)
	if not (_sh_march.is_valid() and _sh_comp.is_valid()):
		return
	_p_march = _rd.compute_pipeline_create(_sh_march)
	_p_comp = _rd.compute_pipeline_create(_sh_comp)
	_ubo = _rd.uniform_buffer_create(UBO_SIZE)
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
	_s_near = _rd.sampler_create(RDSamplerState.new())
	_ok = true


func _u(type: int, binding: int, ids: Array) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = type
	u.binding = binding
	for id in ids:
		u.add_id(id)
	return u


static func _mat(f: PackedFloat32Array, m: Projection) -> void:
	for c in 4:
		var v: Vector4 = m[c]
		f.append_array([v.x, v.y, v.z, v.w])


## Цвет низа взвеси: свет воды на просвет (пресет моря), осветлён до цвета взбитой воды.
func sea_tint() -> Color:
	var c := water_glow
	var m := maxf(maxf(c.r, c.g), maxf(c.b, 1e-3))
	# оттенок воды (приглушённый к серому) - вода, взбитая с воздухом, светлее самой воды
	var g := Color(0.5, 0.5, 0.5).lerp(Color(c.r / m, c.g / m, c.b / m), 0.55) * 0.75
	return Color(1, 1, 1).lerp(g, sea_mix)


func _render_callback(callback_type: int, render_data: RenderData) -> void:
	if not _ok or spray == null or not spray.gpu_ready or not spray.active or callback_type != effect_callback_type:
		return
	var rsb := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	if rsb == null:
		return
	var size := rsb.get_internal_size()
	if size.x == 0 or size.y == 0:
		return
	var hs := Vector2i(maxi(size.x / scale, 1), maxi(size.y / scale, 1))
	if hs != _vsize:
		if _vol.is_valid():
			_rd.free_rid(_vol)
		var f := RDTextureFormat.new()
		f.width = hs.x
		f.height = hs.y
		f.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
		f.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
		_vol = _rd.texture_create(f, RDTextureView.new())
		_vsize = hs
	_frame += 1
	var sd := render_data.get_render_scene_data()
	var proj := sd.get_view_projection(0)
	var cam := sd.get_cam_transform()
	var top := sky_top
	var bot := sky_bottom
	var o := spray.origin()
	var f := PackedFloat32Array()
	_mat(f, proj.inverse())
	_mat(f, Projection(cam))
	f.append_array([o.x, o.y, o.z, spray.cell])
	f.append_array([spray.dim.x, spray.dim.y, spray.dim.z, fmod(Time.get_ticks_msec() * 0.001, 1000.0)])
	f.append_array([sun_dir.x, sun_dir.y, sun_dir.z, 1.0])
	f.append_array([sun_col.r, sun_col.g, sun_col.b, phase_g])
	f.append_array([top.r, top.g, top.b, albedo])
	f.append_array([bot.r, bot.g, bot.b, 0.0])
	f.append_array([sigma, steps, shadow_steps, noise_scale])
	f.append_array([erosion, detail, octaves, float(_frame % 64)])
	f.append_array([wind.x, wind.y, wind.z, crisp])
	f.append_array([hs.x, hs.y, size.x, size.y])
	var sc := sea_tint()
	f.append_array([sc.r, sc.g, sc.b, sea_level])
	f.append_array([sea_height, sea_mass_r, relief, 0.0])
	var b := f.to_byte_array()
	_rd.buffer_update(_ubo, 0, b.size(), b)
	for v in rsb.get_view_count():
		var color := rsb.get_color_layer(v)
		var depth := rsb.get_depth_layer(v)
		var cl := _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(cl, _p_march)
		var ms := UniformSetCacheRD.get_cache(_sh_march, 0, [
			_u(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 0, [_s_near, depth]),
			_u(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 1, [_s_lin, spray.dens_tex()]),
			_u(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 2, [_s_rep, spray.noise_tex()]),
			_u(RenderingDevice.UNIFORM_TYPE_IMAGE, 3, [_vol]),
			_u(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, 4, [_ubo])])
		_rd.compute_list_bind_uniform_set(cl, ms, 0)
		_rd.compute_list_dispatch(cl, (hs.x + 7) / 8, (hs.y + 7) / 8, 1)
		_rd.compute_list_add_barrier(cl)
		_rd.compute_list_bind_compute_pipeline(cl, _p_comp)
		var cs := UniformSetCacheRD.get_cache(_sh_comp, 0, [
			_u(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 0, [_s_lin, _vol]),
			_u(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 1, [_s_near, depth]),
			_u(RenderingDevice.UNIFORM_TYPE_IMAGE, 2, [color])])
		_rd.compute_list_bind_uniform_set(cl, cs, 0)
		var pc := PackedFloat32Array([size.x, size.y, hs.x, hs.y, 0, 0, 0, 0]).to_byte_array()
		_rd.compute_list_set_push_constant(cl, pc, pc.size())
		_rd.compute_list_dispatch(cl, (size.x + 7) / 8, (size.y + 7) / 8, 1)
		_rd.compute_list_end()
