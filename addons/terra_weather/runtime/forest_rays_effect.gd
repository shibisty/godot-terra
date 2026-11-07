class_name ForestRaysEffect
extends CompositorEffect
## GR2 (god_rays_plan.md): лучи солнца в лесной дымке — свой проход (shaders/forest_rays.glsl): луч камеры сквозь
## дымку под пологом, видимость солнца — по карте полога FL1 на 1 м (окна крон дают столбы), а не по фрокселам
## объёмного тумана Godot (клетки ~10 px, размытие по кадрам — столбы из окон в нём размываются в ровное свечение).
## Данные каждый кадр — drive(камера, солнце, TerraLocalFog, TerraFloraTrees) с главного потока.

@export var steps := 24
@export var max_dist := 90.0
@export var strength := 1.0
@export var phase_g := 0.6
@export var iso := 0.25                 ## доля изотропной фазы (свет из окна виден и сбоку)
@export var leaf_g := 0.5               ## G: гашение листвой на единицу LAI (как FL2)
@export var temporal := 0.15            ## GR3b: доля нового кадра в накоплении (1 — без истории)
var sun_dir := Vector3.UP               ## к солнцу (сцена)
var sun_col := Vector3.ONE              ## линейный цвет × сила
var haze := 0.0                         ## 1/м под пологом (TerraLocalFog.haze)
var haze_min_top := 11.0
var background := 0.0                   ## 1/м: фон (объёмный туман окружения)
var canopy_tex := RID()
var canopy_rect := Vector4.ZERO         ## угол x, z (м сцены), сторона, м на тексель
var field_tex := RID()
var field_rect := Vector4.ZERO
var cloud_tex := RID()                  ## GR3: карта теней облаков (TerraSky.cloud_shadow_gpu), нет - пусто
var cloud_rect := Vector4.ZERO          ## угол x, z, размер, текселей (w = 0 - теней нет)
var cloud_sun := Vector4.ZERO           ## L.x / L.y, L.z / L.y, 1 / sun_k, сила
var cloud_cap := 1.0                    ## предел осветления в разрывах
var active := false

var _rd: RenderingDevice
var _sh: RID
var _pipe: RID
var _lin: RID
var _near: RID
var _ubo: RID
var _frame := 0
var _hist: Array[RID] = [RID(), RID()]  ## GR3b: история (rg16f: ∫σT dl, расстояние), по очереди
var _hist_size := Vector2i.ZERO
var _hi := 0
var _prev_vp := Projection.IDENTITY
var _prev_o := Vector3.ZERO
var _prev_ok := false
var _prev_frame := -10


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	access_resolved_depth = true
	access_resolved_color = true
	RenderingServer.call_on_render_thread(_init_rd)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd:
		for r in [_ubo, _pipe, _sh, _lin, _near, _hist[0], _hist[1]]:
			if r.is_valid():
				_rd.free_rid(r)


func _init_rd() -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return
	var f: RDShaderFile = load("res://addons/terra_weather/shaders/forest_rays.glsl")
	var spirv := f.get_spirv()
	if spirv.compile_error_compute != "":
		push_error("ForestRays: " + spirv.compile_error_compute)
		return
	_sh = _rd.shader_create_from_spirv(spirv)
	_pipe = _rd.compute_pipeline_create(_sh)
	var ss := RDSamplerState.new()
	ss.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	ss.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	ss.mip_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	ss.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	ss.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_lin = _rd.sampler_create(ss)
	var sn := RDSamplerState.new()
	sn.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	sn.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_near = _rd.sampler_create(sn)
	_ubo = _rd.uniform_buffer_create(16 * 4 * 3 + 16 * 12)


## Данные кадра: солнце, дымка (TerraLocalFog), карта полога (TerraFloraTrees), фон 1/м. false — нечего рисовать.
func drive(sun: DirectionalLight3D, lf: Node, trees: Node, bg := 0.0, cs := {}) -> bool:
	active = false
	cloud_rect = Vector4.ZERO
	if not cs.is_empty() and cs.get("tex") is RID and (cs["tex"] as RID).is_valid():
		cloud_tex = cs["tex"]
		cloud_rect = cs.get("rect", Vector4.ZERO)
		cloud_sun = cs.get("sun", Vector4.ZERO)
		cloud_cap = float(cs.get("cap", 1.0))
	if sun == null or not sun.visible or lf == null or trees == null or not is_instance_valid(lf) or not is_instance_valid(trees):
		return false
	sun_dir = sun.global_transform.basis.z.normalized()
	if sun_dir.y < 0.02:
		return false
	var c := sun.light_color.srgb_to_linear()
	sun_col = Vector3(c.r, c.g, c.b) * sun.light_energy
	haze = float(lf.get("haze"))
	background = bg
	var fr: Vector4 = lf.get("field_rect")
	var ft = lf.get("_field_tex")
	var ct = trees.get("_cmap_tex")
	var cr: Vector4 = trees.get("_cmap_rect")
	if fr.w < 0.5 or not (ft is Texture2D) or not (ct is RID) or not (ct as RID).is_valid() or cr.w < 0.5 or haze <= 0.0:
		return false
	field_rect = fr
	field_tex = RenderingServer.texture_get_rd_texture((ft as Texture2D).get_rid())
	canopy_tex = ct
	var o := (trees as Node3D).global_transform.origin
	var n := int(trees.get("canopy_size"))
	canopy_rect = Vector4(cr.x + o.x, cr.y + o.z, cr.z, cr.z / maxf(float(n), 1.0))
	haze_min_top = float(lf.get("haze_h")) * 0.5
	active = field_tex.is_valid()
	return active


func _u_tex(binding: int, tex: RID, nearest := false) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	u.binding = binding
	u.add_id(_near if nearest else _lin)
	u.add_id(tex)
	return u


func _render_callback(callback_type: int, render_data: RenderData) -> void:
	if _rd == null or not _pipe.is_valid() or callback_type != effect_callback_type or not active or strength == 0.0:
		return
	if not _rd.texture_is_valid(canopy_tex) or not _rd.texture_is_valid(field_tex):
		return
	var rsb := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	if rsb == null:
		return
	var size := rsb.get_internal_size()
	if size.x == 0 or size.y == 0:
		return
	var sd := render_data.get_render_scene_data()
	var ct := sd.get_cam_transform()
	_frame += 1
	if _hist_size != size:
		for i in 2:
			if _hist[i].is_valid():
				_rd.free_rid(_hist[i])
			var tf := RDTextureFormat.new()
			tf.width = size.x
			tf.height = size.y
			tf.format = RenderingDevice.DATA_FORMAT_R16G16_SFLOAT
			tf.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
			_hist[i] = _rd.texture_create(tf, RDTextureView.new())
		_hist_size = size
		_prev_ok = false
	# история годится, если прошлый кадр был (эффект шёл подряд) и камера не прыгнула
	var has_hist := _prev_ok and Engine.get_frames_drawn() - _prev_frame <= 2 and ct.origin.distance_to(_prev_o) < 5.0 and temporal < 1.0
	for view in rsb.get_view_count():
		var inv := sd.get_view_projection(view).inverse()
		var f := PackedFloat32Array()
		for i in 4:
			var col: Vector4 = inv[i]
			f.append_array([col.x, col.y, col.z, col.w])
		var b := ct.basis
		f.append_array([b.x.x, b.x.y, b.x.z, 0.0, b.y.x, b.y.y, b.y.z, 0.0, b.z.x, b.z.y, b.z.z, 0.0, ct.origin.x, ct.origin.y, ct.origin.z, 1.0])
		f.append_array([size.x, size.y, 1.0 / size.x, 1.0 / size.y])
		f.append_array([sun_dir.x, sun_dir.y, sun_dir.z, phase_g])
		f.append_array([sun_col.x, sun_col.y, sun_col.z, strength])
		f.append_array([haze, haze_min_top, max_dist, float(steps)])
		f.append_array([canopy_rect.x, canopy_rect.y, canopy_rect.z, canopy_rect.w])
		f.append_array([field_rect.x, field_rect.y, field_rect.z, field_rect.w])
		f.append_array([float(_frame), background, leaf_g, iso])
		var cr := cloud_rect if _rd.texture_is_valid(cloud_tex) else Vector4.ZERO
		f.append_array([cr.x, cr.y, cr.z, cr.w])
		f.append_array([cloud_sun.x, cloud_sun.y, cloud_sun.z, cloud_sun.w])
		f.append_array([cloud_cap, 0.0, 0.0, 0.0])
		for i in 4:
			var pcol: Vector4 = _prev_vp[i]
			f.append_array([pcol.x, pcol.y, pcol.z, pcol.w])
		f.append_array([_prev_o.x, _prev_o.y, _prev_o.z, 1.0 if has_hist else 0.0])
		f.append_array([clampf(temporal, 0.05, 1.0), 0.0, 0.0, 0.0])
		var bytes := f.to_byte_array()
		_rd.buffer_update(_ubo, 0, bytes.size(), bytes)
		var ub := RDUniform.new()
		ub.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
		ub.binding = 4
		ub.add_id(_ubo)
		var img := RDUniform.new()
		img.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		img.binding = 3
		img.add_id(rsb.get_color_layer(view))
		var cs_t := cloud_tex if cr.w > 0.0 else canopy_tex      # без теней облаков - любая текстура (не читается)
		var ho := RDUniform.new()
		ho.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		ho.binding = 7
		ho.add_id(_hist[_hi])
		var us := UniformSetCacheRD.get_cache(_sh, 0, [_u_tex(0, rsb.get_depth_layer(view), true), _u_tex(1, canopy_tex),
			_u_tex(2, field_tex), img, ub, _u_tex(5, cs_t), _u_tex(6, _hist[1 - _hi]), ho])
		var cl := _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(cl, _pipe)
		_rd.compute_list_bind_uniform_set(cl, us, 0)
		_rd.compute_list_dispatch(cl, (size.x + 7) / 8, (size.y + 7) / 8, 1)
		_rd.compute_list_end()
		if view == 0:
			_prev_vp = sd.get_view_projection(view) * Projection(ct.affine_inverse())
	_prev_o = ct.origin
	_prev_ok = true
	_prev_frame = Engine.get_frames_drawn()
	_hi = 1 - _hi
