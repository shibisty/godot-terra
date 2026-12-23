@tool
class_name BpParticleFluid
extends Node3D
## Экранная поверхность жидкости одного эмиттера (режимы `fluid` и `surface`): порт `drawFluid` веб-рендера.
##  1. глубина шаров - своё окно 3D (тот же мир, своя камера и слой), глубина кодируется в RGBA16F двумя половинками;
##  2. толщина - окно в полразмера, шары складываются без теста глубины (только для `fluid`);
##  3. двусторонний размыв глубины - 4 окна 2D (по x, по y, дважды);
##  4. квадрат на весь экран в основной сцене: нормали из глубины, свет, преломление (`fluid`) и глубина в буфер.
## Окна вложены друг в друга: Godot рисует вложенные раньше внешних, поэтому всё - в одном кадре.
## Частицы - тот же MultiMesh, что у рендера (без повторной упаковки).

const SH_DEPTH := preload("res://addons/blueprints/particles/shaders/bp_fluid_depth.gdshader")
const SH_THICK := preload("res://addons/blueprints/particles/shaders/bp_fluid_thick.gdshader")
const SH_BLUR := preload("res://addons/blueprints/particles/shaders/bp_fluid_blur.gdshader")
const SH_SURFACE := preload("res://addons/blueprints/particles/shaders/bp_fluid_surface.gdshader")
const SH_WATER := preload("res://addons/blueprints/particles/shaders/bp_fluid_water.gdshader")
const BIG_AABB := AABB(Vector3(-1000, -1000, -1000), Vector3(2000, 2000, 2000))

var layer := 0
var _depth_vp: SubViewport
var _depth_cam: Camera3D
var _thick_vp: SubViewport
var _thick_cam: Camera3D
var _blur: Array = []
var _blur_mats: Array = []
var _quad: MeshInstance3D
var _mat_surface: ShaderMaterial
var _mat_water: ShaderMaterial
var _env: Environment


## mm - MultiMesh частиц эмиттера; world - мир 3D основного окна; layer_bit - номер слоя (1..20) только для этой жидкости.
func setup(mm: MultiMesh, world: World3D, layer_bit: int) -> void:
	layer = layer_bit
	_env = Environment.new()
	_env.background_mode = Environment.BG_CLEAR_COLOR
	_env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	# снаружи внутрь: 4 размыва, внутри первого - окно глубины
	var parent: Node = self
	for i in 4:
		var vp := _vp2d()
		parent.add_child(vp)
		var rect := ColorRect.new()
		rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		var m := ShaderMaterial.new()
		m.shader = SH_BLUR
		rect.material = m
		vp.add_child(rect)
		_blur.append(vp)
		_blur_mats.append(m)
		parent = vp
	_blur.reverse()
	_blur_mats.reverse()
	_depth_vp = _vp3d(world)
	parent.add_child(_depth_vp)
	_depth_cam = _camera()
	_depth_vp.add_child(_depth_cam)
	_add_layer_instance(mm, SH_DEPTH)
	# размыв i читает предыдущее окно: 0 - глубину, 1..3 - размыв i−1
	for i in 4:
		var src: Texture2D = _depth_vp.get_texture() if i == 0 else _blur[i - 1].get_texture()
		_blur_mats[i].set_shader_parameter("src", src)
	_thick_vp = _vp3d(world)
	add_child(_thick_vp)
	_thick_cam = _camera()
	_thick_vp.add_child(_thick_cam)
	var thick := _add_layer_instance(mm, SH_THICK)
	thick.set_layer_mask_value(layer, false)
	thick.set_layer_mask_value(layer + 1, true)
	_quad = MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(2, 2)
	_quad.mesh = qm
	_quad.custom_aabb = BIG_AABB
	_quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_quad)
	_mat_surface = ShaderMaterial.new()
	_mat_surface.shader = SH_SURFACE
	_mat_water = ShaderMaterial.new()
	_mat_water.shader = SH_WATER
	_mat_water.render_priority = -50
	for m in [_mat_surface, _mat_water]:
		m.set_shader_parameter("depth_tex", _blur[3].get_texture())
	_mat_water.set_shader_parameter("thick_tex", _thick_vp.get_texture())


func _vp2d() -> SubViewport:
	var vp := SubViewport.new()
	vp.disable_3d = true
	vp.use_hdr_2d = true
	vp.transparent_bg = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	return vp


func _vp3d(world: World3D) -> SubViewport:
	var vp := SubViewport.new()
	vp.own_world_3d = false
	vp.world_3d = world
	vp.use_hdr_2d = true
	vp.transparent_bg = true
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	return vp


func _camera() -> Camera3D:
	var c := Camera3D.new()
	c.cull_mask = 0
	c.environment = _env
	c.current = true
	return c


func _add_layer_instance(mm: MultiMesh, shader: Shader) -> MultiMeshInstance3D:
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.layers = 0
	mmi.set_layer_mask_value(layer, true)
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var m := ShaderMaterial.new()
	m.shader = shader
	mmi.material_override = m
	add_child(mmi)
	return mmi


## Один кадр: камера основного окна, его размер, эмиттер, мир частиц.
func sync(camera: Camera3D, size: Vector2i, em: BpParticleEmitter, world: BpParticleWorld) -> void:
	var w := maxi(8, size.x)
	var h := maxi(8, size.y)
	var full := Vector2i(w, h)
	if _depth_vp.size != full:
		_depth_vp.size = full
		for vp in _blur:
			vp.size = full
		_thick_vp.size = Vector2i(maxi(4, w >> 1), maxi(4, h >> 1))
	_depth_cam.cull_mask = 0
	_depth_cam.set_cull_mask_value(layer, true)
	_thick_cam.cull_mask = 0
	_thick_cam.set_cull_mask_value(layer + 1, true)
	for cam in [_depth_cam, _thick_cam]:
		cam.global_transform = camera.global_transform
		cam.fov = camera.fov
		cam.near = camera.near
		cam.far = camera.far
	# размыв: шаг отсчётов по видимому размеру частицы (веб: 0.17 × радиус × h / 2tan(fov/2))
	var mean_size: float = em.S.size[0] * float(em.renderer["sizeScale"]) if em.S.count > 0 else 0.1
	var world_px := (0.17 * mean_size * 0.5 * h) / (2.0 * tan(deg_to_rad(camera.fov) / 2.0))
	for i in 4:
		var m: ShaderMaterial = _blur_mats[i]
		m.set_shader_parameter("dir", Vector2(1.0 / w, 0.0) if i % 2 == 0 else Vector2(0.0, 1.0 / h))
		m.set_shader_parameter("world_px", world_px)
	var solid: bool = em.renderer["mode"] == "surface"
	_thick_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED if solid else SubViewport.UPDATE_ALWAYS
	var mat := _mat_surface if solid else _mat_water
	_quad.material_override = mat
	var col := BpParticleLib.parse_color(em.renderer["fluidColor"])
	mat.set_shader_parameter("texel", Vector2(1.0 / w, 1.0 / h))
	mat.set_shader_parameter("tan_half", tan(deg_to_rad(camera.fov) / 2.0))
	mat.set_shader_parameter("aspect", float(w) / h)
	mat.set_shader_parameter("fluid", Vector3(col[0], col[1], col[2]))
	var PL: Variant = world.light
	if PL != null:
		var c := BpParticleLib.parse_color(PL["color"])
		var cur := float(PL["current"])
		mat.set_shader_parameter("pl_pos", Vector3(PL["x"], PL["y"], PL["z"]))
		mat.set_shader_parameter("pl_color", Vector3(c[0] * cur, c[1] * cur, c[2] * cur))
		mat.set_shader_parameter("pl_range", float(PL["range"]))
	else:
		mat.set_shader_parameter("pl_range", 0.0)
	if not solid:
		mat.set_shader_parameter("absorb", Vector3(maxf(0.02, 1 - col[0]), maxf(0.02, 1 - col[1]), maxf(0.02, 1 - col[2])))
		var bg := BpParticleLib.parse_color(world.scene["background"])
		mat.set_shader_parameter("sky_horizon", Vector3(bg[0] * 3 + 0.04, bg[1] * 3 + 0.05, bg[2] * 3 + 0.06))
		mat.set_shader_parameter("sky_top", Vector3(bg[0] * 6 + 0.28, bg[1] * 6 + 0.32, bg[2] * 6 + 0.38))
