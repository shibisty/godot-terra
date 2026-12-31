@tool
class_name BpMaterialBaker
extends Node
## Запекание материала в пространство UV: меш рисуется развёрнутым (POSITION = UV, строка 0 = V 0) тем же шейдером в
## варианте `bake` (без смещения вершин, неосвещённый, каналы как есть - `uView`) в SubViewport с плавающими цветами
## (use_hdr_2d: RGBA16F, без тонального отображения и sRGB). Высота (`uView` 0) - карта рельефа `uReliefMap` для
## просмотра; остальные каналы - для PBR-карт. Как запекание веба (uBake), только своим проходом.

## Канал -> uView прохода запекания.
## (альбедо для PNG - 11: уже в sRGB.)
const CHANNELS := {"albedo": 11, "normal": 2, "height": 0, "roughness": 3, "ao": 7, "metallic": 8, "orm": 12, "porosity": 9}

var viewport: SubViewport
var _mesh: MeshInstance3D
var _mat: ShaderMaterial
var _has_code := false


func _init(size: int = 512) -> void:
	viewport = SubViewport.new()
	viewport.size = Vector2i(size, size)
	viewport.own_world_3d = true
	viewport.use_hdr_2d = true
	viewport.transparent_bg = false
	viewport.msaa_3d = Viewport.MSAA_DISABLED
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(viewport)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0, 0, 0)
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.tonemap_exposure = 1.0
	var we := WorldEnvironment.new()
	we.environment = env
	viewport.add_child(we)
	var cam := Camera3D.new()
	cam.position = Vector3(0, 0, 10)
	viewport.add_child(cam)
	_mesh = MeshInstance3D.new()
	# вершины уходят в пространство UV: отсечение по рамке меша здесь ни при чём
	_mesh.extra_cull_margin = 16384.0
	_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mat = ShaderMaterial.new()
	_mesh.material_override = _mat
	viewport.add_child(_mesh)


## Код варианта запекания (`BpMaterial.compile(..., {bake = true})`) и картинки `uTex<i>`.
func set_code(code: String, textures: Array = []) -> void:
	var shader := Shader.new()
	shader.code = code
	_mat.shader = shader
	for i in textures.size():
		_mat.set_shader_parameter("uTex%d" % i, BpTextureLibrary.texture(textures[i]))
	_has_code = code != ""


func set_mesh(mesh: Mesh, xform: Transform3D = Transform3D.IDENTITY) -> void:
	_mesh.mesh = mesh
	_mesh.transform = xform


func set_param(param: String, value: Variant) -> void:
	_mat.set_shader_parameter(param, value)


## Запечь высоту при следующем кадре (карта - `texture()`).
func request() -> void:
	if _has_code:
		_mat.set_shader_parameter("uView", 0)
		viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


func texture() -> Texture2D:
	return viewport.get_texture()


## Дождаться n нарисованных кадров. Редактор рисует, только когда что-то изменилось: без движения мыши второй кадр не
## наступал, и запекание вставало (31.12). Запись параметра — это изменение, поэтому кадр будет.
func _drawn(n: int) -> void:
	var goal := Engine.get_frames_drawn() + n
	var k := 0
	while Engine.get_frames_drawn() < goal:
		k += 1
		_mat.set_shader_parameter("uBakeTick", k)
		await get_tree().process_frame


## Канал (albedo, normal, height, roughness, ao, metallic) размером size² как картинка PNG: верхняя строка - V 1,
## альбедо в sRGB, остальное линейно, нормаль OpenGL (+Y вверх). Ждёт кадр; после - снова высота для рельефа.
func bake_image(channel: String, size: int) -> Image:
	var old := viewport.size
	viewport.size = Vector2i(size, size)
	_mat.set_shader_parameter("uView", CHANNELS.get(channel, 0))
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	await _drawn(2)
	var img := viewport.get_texture().get_image()
	img.flip_y()
	img.convert(Image.FORMAT_RGB8)
	viewport.size = old
	request()
	return img
