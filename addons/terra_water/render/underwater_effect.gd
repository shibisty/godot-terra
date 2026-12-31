@tool
class_name UnderwaterEffect
extends CompositorEffect
## Подводный вид (shaders/underwater/underwater.glsl) - эффект компоновщика: прямой доступ к цвету и глубине кадра.
## Параметры задаёт узел Underwater (runtime/underwater.gd) каждый кадр.
## Terra (WT9): перенос из Mariner (scripts/render/underwater_effect.gd) без изменения поведения; профилировщик
## Mariner убран, шейдер - из аддона.

var active := false
var plane := Vector4.ZERO              ## высота воды у камеры, dh/dx, dh/dz, время
var turbidity := 1.0
var absorption := Vector3(0.35, 0.055, 0.02)    ## 1/м: чистая океанская вода
var scattering := Vector3(0.02, 0.025, 0.03)    ## 1/м: взвесь (видимость 20-40 м в штиль)
var tint := Vector3(0.05, 0.32, 0.36)
var sun_col := Vector3.ONE
var sun_dir := Vector3.UP
var amb_col := Vector3(0.5, 0.55, 0.6)
var debug := OS.get_environment("UW_DEBUG") != ""
var lens_scale := 1.0                  ## растяжение ближней плоскости до размера объектива (Underwater)
var env := 1.0                         ## огибающая волн у камеры
var shafts := 1.0                      ## сила лучей в воде (0 - выкл)
var vignette := 0.7
var disp_rid := RID()                  ## FFT: смещения и производные (Texture2DArray на потоке рендера)
var deriv_rid := RID()
var tiles := Vector3(631.0, 113.0, 23.0)
var spot_on := false
var spot_pos := Vector3.ZERO
var spot_dir := Vector3.FORWARD
var spot_col := Vector3.ONE
var spot_range := 40.0
var spot_cos := Vector2(0.9, 0.95)    ## cos внешнего и внутреннего конуса
var ship_xf := Transform3D.IDENTITY
var ship_box := Vector4.ZERO          ## полуширина, низ, полудлина, верх (низ >= верх - тени нет)
var frame := 0
## Взвесь (Ocean.water_look): в среднем - поглощение и рассеяние (1/м), доли песок/планктон/водоросли (профиль по
## глубине), неоднородность 0..1; видимые частицы - цвет, доля занятых ячеек 0.3 м, размер (м); течение и оседание
## (м/с), размах качания на волне (м), глубина места (м).
var p_absorb := Vector3.ZERO
var p_scatter := Vector3.ZERO
var p_weights := Vector3(0.0, 0.5, 0.5)
var patch := 0.5
var speck_col := Vector3.ONE
var speck_n := 0.12
var speck_size := 0.002
var drift := Vector3.ZERO
var sway := 0.5
var sea_depth := 4000.0
var taa := false                       ## дрожание шагов марша - только когда TAA сгладит

const SHADER_FILE := preload("res://addons/terra_water/shaders/underwater/underwater.glsl")

var _rd: RenderingDevice
var _sh: RID
var _p: RID
var _near: RID
var _ubo: RID
var _lin: RID
var _dummy: RID


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	# с MSAA глубина и цвет до этого места не разрешены (multisample) - без флагов эффект читает пустую глубину
	access_resolved_depth = true
	access_resolved_color = true
	RenderingServer.call_on_render_thread(_init_rd)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd:
		for r in [_ubo, _p, _sh, _near, _lin, _dummy]:
			if r.is_valid():
				_rd.free_rid(r)


func _init_rd() -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return
	var f: RDShaderFile = SHADER_FILE
	var spirv := f.get_spirv()
	if spirv.compile_error_compute != "":
		push_error("Underwater: " + spirv.compile_error_compute)
		return
	_sh = _rd.shader_create_from_spirv(spirv)
	_p = _rd.compute_pipeline_create(_sh)
	var sn := RDSamplerState.new()
	_near = _rd.sampler_create(sn)
	_ubo = _rd.uniform_buffer_create(UBO_FLOATS * 4)
	var sl := RDSamplerState.new()
	sl.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sl.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sl.mip_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sl.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	sl.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	_lin = _rd.sampler_create(sl)
	var tf := RDTextureFormat.new()
	tf.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	tf.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
	tf.width = 1
	tf.height = 1
	tf.array_layers = 3
	tf.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	var z := PackedByteArray()
	z.resize(8)
	_dummy = _rd.texture_create(tf, RDTextureView.new(), [z, z, z])


const UBO_FLOATS := 16 * 3 + 4 * 20


var cpu_us := 0          ## время записи команд эффекта (поток рендера), мкс


func _render_callback(callback_type: int, render_data: RenderData) -> void:
	var t0 := Time.get_ticks_usec()
	_record(callback_type, render_data)
	cpu_us = Time.get_ticks_usec() - t0


func _record(callback_type: int, render_data: RenderData) -> void:
	if not active or _rd == null or not _p.is_valid() or callback_type != effect_callback_type:
		return
	var rsb := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	if rsb == null:
		return
	var size := rsb.get_internal_size()
	if size.x == 0 or size.y == 0:
		return
	var sd := render_data.get_render_scene_data()
	for view in rsb.get_view_count():
		var f := PackedFloat32Array()
		var inv := sd.get_view_projection(view).inverse()
		for c in 4:
			var col: Vector4 = inv[c]
			f.append_array([col.x, col.y, col.z, col.w])
		var ct := sd.get_cam_transform()
		_mat(f, ct)
		_mat(f, ship_xf.affine_inverse())
		var fft_ok := disp_rid.is_valid() and _rd.texture_is_valid(disp_rid) and deriv_rid.is_valid() and _rd.texture_is_valid(deriv_rid)
		f.append_array([plane.x, plane.y, plane.z, plane.w, size.x, size.y, 1.0 / size.x, 1.0 / size.y])
		f.append_array([absorption.x, absorption.y, absorption.z, turbidity, scattering.x, scattering.y, scattering.z, 1.0 if debug else 0.0])
		f.append_array([tint.x, tint.y, tint.z, lens_scale, sun_col.x, sun_col.y, sun_col.z, shafts])
		f.append_array([sun_dir.x, sun_dir.y, sun_dir.z, env, amb_col.x, amb_col.y, amb_col.z, float(frame)])
		f.append_array([tiles.x, tiles.y, tiles.z, 1.0 if fft_ok else 0.0])
		f.append_array([spot_pos.x, spot_pos.y, spot_pos.z, 1.0 if spot_on else 0.0, spot_dir.x, spot_dir.y, spot_dir.z, spot_cos.x])
		f.append_array([spot_col.x, spot_col.y, spot_col.z, spot_range, ship_box.x, ship_box.y, ship_box.z, ship_box.w])
		f.append_array([vignette, spot_cos.y, 1.0 if taa else 0.0, 0.0])
		var pj := sd.get_view_projection(view)
		var pix := 2.0 / maxf(absf(pj.y.y) * float(size.y), 1e-6)  # угол пикселя по вертикали, рад (y.y < 0: в RD ось Y перевёрнута)
		f.append_array([p_absorb.x, p_absorb.y, p_absorb.z, patch, p_scatter.x, p_scatter.y, p_scatter.z, sea_depth])
		f.append_array([p_weights.x, p_weights.y, p_weights.z, speck_n, speck_col.x, speck_col.y, speck_col.z, speck_size])
		f.append_array([drift.x, drift.y, drift.z, sway, pix, 0.0, 0.0, 0.0])
		var b := f.to_byte_array()
		_rd.buffer_update(_ubo, 0, b.size(), b)
		var ud := RDUniform.new()
		ud.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
		ud.binding = 0
		ud.add_id(_near)
		ud.add_id(rsb.get_depth_layer(view))
		var uc := RDUniform.new()
		uc.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		uc.binding = 1
		uc.add_id(rsb.get_color_layer(view))
		var ub := RDUniform.new()
		ub.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
		ub.binding = 2
		ub.add_id(_ubo)
		var u3 := RDUniform.new()
		u3.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
		u3.binding = 3
		u3.add_id(_lin)
		u3.add_id(disp_rid if fft_ok else _dummy)
		var u4 := RDUniform.new()
		u4.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
		u4.binding = 4
		u4.add_id(_lin)
		u4.add_id(deriv_rid if fft_ok else _dummy)
		var us := UniformSetCacheRD.get_cache(_sh, 0, [ud, uc, ub, u3, u4])
		var cl := _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(cl, _p)
		_rd.compute_list_bind_uniform_set(cl, us, 0)
		_rd.compute_list_dispatch(cl, (size.x + 7) / 8, (size.y + 7) / 8, 1)
		_rd.compute_list_end()


static func _mat(f: PackedFloat32Array, t: Transform3D) -> void:
	var b := t.basis
	f.append_array([b.x.x, b.x.y, b.x.z, 0.0, b.y.x, b.y.y, b.y.z, 0.0, b.z.x, b.z.y, b.z.z, 0.0,
		t.origin.x, t.origin.y, t.origin.z, 1.0])
