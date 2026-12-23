@tool
class_name BpShaderPreview
extends Control
## Просмотр шейдера: меш (сфера, куб, плоскость - те же, что в вебе), камера 45°, вращение, низкое разрешение.
## Шейдер ставится `set_code()`; ошибки компилятора Godot ловятся и отдаются сигналом `errors_changed`
## (строка кода, текст).

## errors: [{ line, message }]
signal errors_changed(errors: Array)

var options := BpShader.PREVIEW_DEFAULTS.duplicate()
var errors: Array = []

var _vp: SubViewport
var _view: TextureRect
var _cam: Camera3D
var _mesh: MeshInstance3D
var _mat: ShaderMaterial
var _meshes := {}
var _angle := 0.0
var _pending_check := 0
var _status: Label

static var _catch: _Catch


class _Catch extends Logger:
	var items: Array = []
	var mutex := Mutex.new()

	func _log_error(_function: String, _file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _backtraces: Array[ScriptBacktrace]) -> void:
		if error_type != Logger.ERROR_TYPE_SHADER:
			return
		mutex.lock()
		items.append({"line": line, "message": rationale if rationale != "" else code})
		mutex.unlock()

	func take() -> Array:
		mutex.lock()
		var e := items.duplicate()
		items.clear()
		mutex.unlock()
		return e


func _init() -> void:
	custom_minimum_size = Vector2(240, 200)
	clip_contents = true
	var back := ColorRect.new()
	back.color = Color(0.11, 0.12, 0.14)
	back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	back.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(back)
	_vp = SubViewport.new()
	_vp.own_world_3d = true
	_vp.transparent_bg = true
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	var we := WorldEnvironment.new()
	we.environment = env
	_vp.add_child(we)
	_cam = Camera3D.new()
	_cam.fov = 45.0
	_cam.near = 0.1
	_cam.far = 50.0
	_vp.add_child(_cam)
	_mesh = MeshInstance3D.new()
	_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_vp.add_child(_mesh)
	_mat = ShaderMaterial.new()
	_mesh.material_override = _mat
	_view = TextureRect.new()
	_view.texture = _vp.get_texture()
	_view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_view.stretch_mode = TextureRect.STRETCH_SCALE
	_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_view)
	_status = Label.new()
	_status.add_theme_color_override("font_color", Color("ee7070"))
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_status)
	_meshes = {"sphere": _sphere_mesh(), "cube": _cube_mesh(), "plane": _plane_mesh()}
	if _catch == null:
		_catch = _Catch.new()
		OS.add_logger(_catch)
	resized.connect(_resize)
	visibility_changed.connect(func() -> void:
		_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if is_visible_in_tree() else SubViewport.UPDATE_DISABLED)
	set_options(options)


## Код шейдера Godot и картинки для `uTex<i>` (имена библиотеки).
func set_code(code: String, textures: Array = []) -> void:
	_catch.take()
	# новый Shader на каждое изменение: смена кода у уже назначенного пустого Shader оставляет меш чёрным
	var shader := Shader.new()
	shader.code = code
	_mat.shader = shader
	for i in textures.size():
		_mat.set_shader_parameter("uTex%d" % i, BpTextureLibrary.texture(textures[i]))
	_pending_check = 3


## Настройки просмотра: mesh ("sphere" | "cube" | "plane"), spin, lowres (lit и srgb - в коде шейдера).
func set_options(p: Dictionary) -> void:
	options.merge(p, true)
	_mesh.mesh = _meshes.get(options["mesh"], _meshes["sphere"])
	_view.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if options["lowres"] else CanvasItem.TEXTURE_FILTER_LINEAR
	_resize()
	_place()


## Кадр просмотра.
func snapshot() -> Image:
	return _vp.get_texture().get_image()


func _process(delta: float) -> void:
	if options["spin"] and options["mesh"] != "plane":
		_angle += minf(delta, 0.1) * 0.5
		_place()
	if _pending_check > 0:
		_pending_check -= 1
		if _pending_check == 0:
			errors = _catch.take()
			_status.text = "\n".join(errors.slice(0, 3).map(func(e: Dictionary) -> String: return "%d: %s" % [e["line"], e["message"]]))
			errors_changed.emit(errors)


func _resize() -> void:
	var s := size.max(Vector2(1, 1))
	var w := int(s.x)
	var h := int(s.y)
	if options["lowres"]:
		w = maxi(1, int(round(240.0 * s.x / s.y)))
		h = 240
	_vp.size = Vector2i(w, h)
	_place()


func _place() -> void:
	var aspect := float(_vp.size.x) / maxf(float(_vp.size.y), 1.0)
	# угол обзора 45° по вертикали, как в вебе; у узкого просмотра - по горизонтали, чтобы меш помещался
	_cam.keep_aspect = Camera3D.KEEP_HEIGHT
	if options["mesh"] == "plane":
		_mesh.basis = Basis.IDENTITY
		_cam.position = Vector3(0, 0, 2.42 / aspect if aspect < 1.0 else 2.42)
	else:
		if aspect < 1.0:
			_cam.keep_aspect = Camera3D.KEEP_WIDTH
		_mesh.basis = Basis(Vector3.RIGHT, 0.35) * Basis(Vector3.UP, _angle)
		_cam.position = Vector3(0, 0, 3)


# ---------------------------------------------------------------- меши (как в веб-просмотре)
# V в графе идёт вверх: у меша UV хранится как (u, 1 - v), а BP_UV = (UV.x, 1 - UV.y).

static func _make(pos: PackedVector3Array, nor: PackedVector3Array, uv: PackedVector2Array, idx: PackedInt32Array) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = pos
	arrays[Mesh.ARRAY_NORMAL] = nor
	arrays[Mesh.ARRAY_TEX_UV] = uv
	# у веба лицевые треугольники - против часовой стрелки, у Godot - по часовой
	var flipped := PackedInt32Array(idx)
	for i in range(0, flipped.size() - 2, 3):
		var t := flipped[i + 1]
		flipped[i + 1] = flipped[i + 2]
		flipped[i + 2] = t
	arrays[Mesh.ARRAY_INDEX] = flipped
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return m


static func _plane_mesh(n: int = 64) -> ArrayMesh:
	var pos := PackedVector3Array()
	var nor := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	for y in n + 1:
		for x in n + 1:
			var u := float(x) / n
			var v := float(y) / n
			pos.append(Vector3(u * 2 - 1, v * 2 - 1, 0))
			nor.append(Vector3(0, 0, 1))
			uv.append(Vector2(u, 1.0 - v))
	for y in n:
		for x in n:
			var a := y * (n + 1) + x
			var b := a + n + 1
			idx.append_array([a, a + 1, b, a + 1, b + 1, b])
	return _make(pos, nor, uv, idx)


## Куб со стороной 1.5, по квадрату на грань и UV 0..1 на каждой: на больших полигонах видны аффинные UV.
static func _cube_mesh() -> ArrayMesh:
	var pos := PackedVector3Array()
	var nor := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	var h := 0.75
	var faces := [
		[Vector3(0, 0, 1), Vector3(1, 0, 0), Vector3(0, 1, 0)], [Vector3(0, 0, -1), Vector3(-1, 0, 0), Vector3(0, 1, 0)],
		[Vector3(1, 0, 0), Vector3(0, 0, -1), Vector3(0, 1, 0)], [Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 1, 0)],
		[Vector3(0, 1, 0), Vector3(1, 0, 0), Vector3(0, 0, -1)], [Vector3(0, -1, 0), Vector3(1, 0, 0), Vector3(0, 0, 1)],
	]
	for f in faces:
		var base := pos.size()
		for ab in [[0, 0], [1, 0], [1, 1], [0, 1]]:
			pos.append((f[0] + f[1] * (ab[0] * 2 - 1) + f[2] * (ab[1] * 2 - 1)) * h)
			nor.append(f[0])
			uv.append(Vector2(ab[0], 1.0 - ab[1]))
		idx.append_array([base, base + 1, base + 2, base, base + 2, base + 3])
	return _make(pos, nor, uv, idx)


static func _sphere_mesh(seg: int = 64, rings: int = 32) -> ArrayMesh:
	var pos := PackedVector3Array()
	var nor := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	for y in rings + 1:
		var v := float(y) / rings
		var phi := v * PI
		for x in seg + 1:
			var u := float(x) / seg
			var th := u * TAU
			var n := Vector3(cos(th) * sin(phi), cos(phi), sin(th) * sin(phi))
			pos.append(n)
			nor.append(n)
			uv.append(Vector2(u, 1.0 - v))
	for y in rings:
		for x in seg:
			var a := y * (seg + 1) + x
			var b := a + seg + 1
			idx.append_array([a, b, a + 1, a + 1, b, b + 1])
	return _make(pos, nor, uv, idx)
