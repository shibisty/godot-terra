@tool
class_name BpMaterialPreview
extends Control
## Просмотр материала: меш (сфера, куб, плоскость, земля 4 м, блок земли, ствол - те же, что в вебе), солнце
## (DirectionalLight3D с тенями: азимут, высота, сила, оттенок), небо Godot (ProceduralSkyMaterial с цветами
## процедурного неба веба - от него рассеянный свет и отражения), ACES и экспозиция, вращение и орбита мышью.
## Шейдер ставится `set_code()`; ошибки компилятора Godot - сигналом `errors_changed`. Uniform-ы каналов
## состояний - `set_param()`.

## errors: [{ line, message }]
signal errors_changed(errors: Array)
## Кончился штрих деформации (штрихи - `deform.strokes`).
signal stroke_finished

## Настройки просмотра по умолчанию (поле `preview` проекта).
const DEFAULTS := {
	"mesh": "sphere", "spin": true, "lowres": false, "background": true,
	"view": "lit",
	# mesh "imported": меш библиотеки (BpMaterialMeshIO) с этим именем
	"importedMesh": "",
	# рельеф проекта: mode 0 выкл, 1 сдвиг, 2 крутой, 3 POM, 4 relief mapping; depth - метры на единицу высоты
	"relief": {"mode": 0, "depth": 0.05, "steps": 32, "shadow": true},
	"sunAzimuth": 140.0, "sunElevation": 38.0, "sunIntensity": 1.0, "skyIntensity": 1.0, "exposure": 1.0,
}
const MESHES := ["sphere", "cube", "plane", "ground", "block", "trunk", "imported"]
## Что показывает поверхность (uView): освещённый материал или один канал.
const VIEWS := ["lit", "albedo", "normal", "roughness", "height", "water", "cover", "ao", "metallic", "porosity", "depth"]

## Положение камеры: у сплошных мешей и у земли - своё (как в вебе).
const ORBIT_DEFAULT := {
	"solid": {"yaw": 0.0, "pitch": 0.35, "dist": 3.0},
	"ground": {"yaw": 0.0, "pitch": 0.55, "dist": 5.0},
}

var options := DEFAULTS.duplicate()
var errors: Array = []

var _vp: SubViewport
var _view: TextureRect
var _cam: Camera3D
var _sun: DirectionalLight3D
var _env: Environment
var _sky: ProceduralSkyMaterial
var _mesh: MeshInstance3D
var _mat: ShaderMaterial
var _meshes := {}
var _angle := 0.0
var _orbit := {"solid": ORBIT_DEFAULT["solid"].duplicate(), "ground": ORBIT_DEFAULT["ground"].duplicate()}
var _drag := false
var _pending_check := 0
var _status: Label
## Запекание высоты для рельефа.
var baker: BpMaterialBaker
## Карта деформации (следы) и инструмент: "orbit" (камера) или один из BpDeformMap.TOOLS.
var deform := BpDeformMap.new()
var tool := "orbit"
var deform_settings: Dictionary = BpDeformMap.DEFAULT_SETTINGS.duplicate()
## Часы просмотра (с): время нажатия следов, uDeformInfo.w.
var seconds := 0.0
var _body: StaticBody3D
var _shape: CollisionShape3D
var _shape_mesh: Mesh
## Работа для _physics_process (луч мыши): [{pos, begin?} | {end}].
var _picks: Array = []
var _painting := false
var _upload_wait := 0.0
var _bake_dirty := false
## Материал спроецирован плоскостями: высота запекается с квадрата UV самого материала (на земле), а не с меша.
var projected := false
var _ground_for_bake: Mesh
var _bake_wait := 0.0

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
	mouse_filter = Control.MOUSE_FILTER_STOP
	var back := ColorRect.new()
	back.color = Color(0.11, 0.12, 0.14)
	back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	back.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(back)
	_vp = SubViewport.new()
	_vp.own_world_3d = true
	_vp.transparent_bg = false
	_vp.msaa_3d = Viewport.MSAA_4X
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	# небо: цвета процедурного неба веба (линейные), солнце рисует сам свет
	_sky = ProceduralSkyMaterial.new()
	_sky.sky_top_color = Color(0.16, 0.30, 0.62).linear_to_srgb()
	_sky.sky_horizon_color = Color(0.60, 0.68, 0.76).linear_to_srgb()
	_sky.ground_horizon_color = Color(0.33, 0.374, 0.418).linear_to_srgb()
	_sky.ground_bottom_color = Color(0.13, 0.115, 0.10).linear_to_srgb()
	_sky.sky_curve = 0.12
	_sky.ground_curve = 0.06
	var sky := Sky.new()
	sky.sky_material = _sky
	_env = Environment.new()
	_env.background_mode = Environment.BG_SKY
	_env.sky = sky
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	_env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	_env.tonemap_mode = Environment.TONE_MAPPER_ACES
	var we := WorldEnvironment.new()
	we.environment = _env
	_vp.add_child(we)
	_sun = DirectionalLight3D.new()
	_sun.shadow_enabled = true
	_sun.directional_shadow_max_distance = 20.0
	_vp.add_child(_sun)
	_cam = Camera3D.new()
	_cam.fov = 45.0
	_cam.near = 0.01
	_cam.far = 60.0
	_vp.add_child(_cam)
	_mesh = MeshInstance3D.new()
	_vp.add_child(_mesh)
	_mat = ShaderMaterial.new()
	_mesh.material_override = _mat
	baker = BpMaterialBaker.new()
	add_child(baker)
	_mat.set_shader_parameter("uReliefMap", baker.texture())
	_mat.set_shader_parameter("uDeform", deform.texture)
	# выбор точки на меше лучом: тот же меш как вогнутая форма в мире просмотра (без деформации, как в вебе)
	_body = StaticBody3D.new()
	_shape = CollisionShape3D.new()
	_body.add_child(_shape)
	_shape.shape = null
	_vp.add_child(_body)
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
	if _catch == null:
		_catch = _Catch.new()
		OS.add_logger(_catch)
	resized.connect(_resize)
	visibility_changed.connect(func() -> void:
		_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if is_visible_in_tree() else SubViewport.UPDATE_DISABLED)
	set_options(options)


## Настройки просмотра проекта с умолчаниями.
static func options_of(preview: Variant) -> Dictionary:
	var p := DEFAULTS.duplicate()
	if preview is Dictionary:
		for k in preview:
			if k == "relief" and preview[k] is Dictionary:
				var r: Dictionary = p["relief"].duplicate()
				for rk in r:
					var v: Variant = preview[k].get(rk)
					if v is bool or v is float or v is int:
						r[rk] = v
				p["relief"] = r
			elif p.has(k) and (typeof(preview[k]) == typeof(p[k]) or (p[k] is float and preview[k] is int)):
				p[k] = float(preview[k]) if p[k] is float else preview[k]
	if not (p["mesh"] in MESHES):
		p["mesh"] = "sphere"
	if not (p["view"] in VIEWS):
		p["view"] = "lit"
	return p


## Код шейдера Godot, картинки для `uTex<i>` и вариант запекания высоты (для рельефа; "" - нет).
func set_code(code: String, textures: Array = [], bake_code: String = "") -> void:
	baker.set_code(bake_code, textures)
	_bake_dirty = true
	_catch.take()
	# новый Shader на каждое изменение: смена кода у уже назначенного Shader оставляет меш чёрным
	var shader := Shader.new()
	shader.code = code
	_mat.shader = shader
	_mat.set_shader_parameter("uView", maxi(0, VIEWS.find(options["view"])))
	_mat.set_shader_parameter("uDeform", deform.texture)
	for i in textures.size():
		_mat.set_shader_parameter("uTex%d" % i, BpTextureLibrary.texture(textures[i]))
	_pending_check = 3


## Uniform шейдера (каналы состояний: uState_<id>, uTrend_<id>; uDeformInfo...).
func set_param(param: String, value: Variant) -> void:
	if param.begins_with("uState_") and _mat.get_shader_parameter(param) != value:
		_bake_dirty = true
	_mat.set_shader_parameter(param, value)
	baker.set_param(param, value)


func set_options(p: Dictionary) -> void:
	options.merge(p, true)
	var kind: String = options["mesh"]
	var key := kind
	if kind == "imported":
		key = "imported:" + str(options["importedMesh"])
		if not _meshes.has(key):
			var m := BpMaterialMeshIO.load_mesh(options["importedMesh"])
			if m != null:
				_meshes[key] = m
		if not _meshes.has(key):
			# нет такого меша в библиотеке - сфера
			kind = "sphere"
			key = kind
	if not _meshes.has(key):
		_meshes[key] = BpMaterialMeshes.make(kind)
	_bake_dirty = true
	_mesh.mesh = _meshes[key]
	if _shape_mesh != _mesh.mesh and kind != "plane":
		# форма для выбора точки лучом - заранее: в физическом мире она появляется со следующим шагом
		_shape_mesh = _mesh.mesh
		_shape.shape = _mesh.mesh.create_trimesh_shape()
	var r: Dictionary = options["relief"]
	_mat.set_shader_parameter("uRelief", Vector4(float(r["mode"]), float(r["depth"]), float(r["steps"]), 1.0 if r["shadow"] else 0.0))
	_view.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if options["lowres"] else CanvasItem.TEXTURE_FILTER_LINEAR
	_env.background_mode = Environment.BG_SKY if options["background"] and kind != "plane" else Environment.BG_COLOR
	_env.background_color = Color(0.11, 0.12, 0.14)
	var view := maxi(0, VIEWS.find(options["view"]))
	_mat.set_shader_parameter("uView", view)
	_env.tonemap_mode = Environment.TONE_MAPPER_ACES if view == 0 else Environment.TONE_MAPPER_LINEAR
	_env.tonemap_exposure = options["exposure"] if view == 0 else 1.0
	_env.background_energy_multiplier = options["skyIntensity"]
	_env.ambient_light_energy = options["skyIntensity"]
	_place_sun()
	_resize()
	_place()


## Кадр просмотра.
func snapshot() -> Image:
	return _vp.get_texture().get_image()


func _process(delta: float) -> void:
	seconds += delta
	_upload_wait -= delta
	if _upload_wait <= 0.0 and deform.upload():
		_upload_wait = 0.05
	var info := Vector4(1.0 / BpDeformMap.SIZE, 1.0 / BpDeformMap.SIZE, BpDeformMap.METRES_PER_UV, seconds)
	_mat.set_shader_parameter("uDeformInfo", info)
	# высота перезапекается после изменений, не чаще раза в 0.15 с, пока что-то движется (как в вебе)
	_bake_wait -= delta
	if _bake_dirty and _bake_wait <= 0.0 and int(options["relief"]["mode"]) > 0:
		_bake_dirty = false
		_bake_wait = 0.15
		if projected:
			if _ground_for_bake == null:
				_ground_for_bake = BpMaterialMeshes.make("ground")
			baker.set_mesh(_ground_for_bake, Transform3D(Basis(Vector3.RIGHT, -PI / 2), Vector3.ZERO))
		else:
			baker.set_mesh(_mesh.mesh, _mesh.transform)
		baker.request()
	if options["spin"] and _orbit_key() == "solid" and not _drag and not _painting:
		_angle += minf(delta, 0.1) * 0.5
		_place()
	if _pending_check > 0:
		_pending_check -= 1
		if _pending_check == 0:
			errors = _catch.take()
			_status.text = "\n".join(errors.slice(0, 3).map(func(e: Dictionary) -> String: return "%d: %s" % [e["line"], e["message"]]))
			errors_changed.emit(errors)


## Меш, который сейчас показан.
func current_mesh() -> Mesh:
	return _mesh.mesh


## Забыть загруженный меш библиотеки (после замены или удаления).
func forget_mesh(name: String) -> void:
	_meshes.erase("imported:" + name)


## Можно ли рисовать следы на этом меше (на плоскости - нет, как в вебе).
func can_paint() -> bool:
	return options["mesh"] != "plane"


func _gui_input(event: InputEvent) -> void:
	var k := _orbit_key()
	if k == "":
		return
	var o: Dictionary = _orbit[k]
	var paint := tool != "orbit" and can_paint()
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT and paint:
			if event.pressed:
				_painting = true
				_picks.append({"pos": event.position, "begin": true})
			else:
				_painting = false
				_picks.append({"end": true})
			accept_event()
		elif event.button_index == MOUSE_BUTTON_LEFT or event.button_index == MOUSE_BUTTON_RIGHT:
			_drag = event.pressed
			accept_event()
		elif event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			var factor := 0.9 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 0.9
			o["dist"] = clampf(o["dist"] * factor, 0.03 if k == "ground" else 1.6, 12.0 if k == "ground" else 8.0)
			_place()
			accept_event()
	elif event is InputEventMouseMotion and _painting:
		# движения между кадрами физики - одно, последнее
		if not _picks.is_empty() and _picks[-1].size() == 1 and _picks[-1].has("pos"):
			_picks[-1] = {"pos": event.position}
		else:
			_picks.append({"pos": event.position})
		accept_event()
	elif event is InputEventMouseMotion and _drag:
		o["yaw"] += event.relative.x * 0.008
		o["pitch"] = clampf(o["pitch"] + event.relative.y * 0.008, 0.08 if k == "ground" else -1.5, 1.5)
		_place()
		accept_event()


## Луч из точки просмотра -> UV на меше (UV веба: V вверх) или null. Только в _physics_process.
func pick_uv(pos: Vector2) -> Variant:
	if _shape_mesh != _mesh.mesh:
		_shape_mesh = _mesh.mesh
		_shape.shape = _mesh.mesh.create_trimesh_shape()
	_body.transform = _mesh.transform
	var p := pos * Vector2(_vp.size) / size.max(Vector2(1, 1))
	var from := _cam.project_ray_origin(p)
	var to := from + _cam.project_ray_normal(p) * 100.0
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.hit_back_faces = true
	var hit := _vp.find_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty() or hit.get("face_index", -1) < 0:
		return null
	var arrays := _mesh.mesh.surface_get_arrays(0)
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var f: int = hit["face_index"]
	if f * 3 + 2 >= idx.size():
		return null
	var local: Vector3 = _mesh.transform.affine_inverse() * hit["position"]
	var a := verts[idx[f * 3]]
	var b := verts[idx[f * 3 + 1]]
	var c := verts[idx[f * 3 + 2]]
	var w := Geometry3D.get_triangle_barycentric_coords(local, a, b, c)
	var uv := uvs[idx[f * 3]] * w.x + uvs[idx[f * 3 + 1]] * w.y + uvs[idx[f * 3 + 2]] * w.z
	return Vector2(uv.x, 1.0 - uv.y)


func _physics_process(_delta: float) -> void:
	var jobs := _picks
	_picks = []
	for job in jobs:
		if job.has("end"):
			if deform.end(seconds) != null:
				stroke_finished.emit()
			continue
		var uv: Variant = pick_uv(job["pos"])
		if uv == null:
			continue
		if job.has("begin") or not deform.is_painting():
			deform.begin(tool, uv, deform_settings, seconds)
		else:
			deform.move(uv, seconds)


func _orbit_key() -> String:
	var m: String = options["mesh"]
	if m == "plane":
		return ""
	return "ground" if m == "ground" or m == "block" else "solid"


func _resize() -> void:
	var s := size.max(Vector2(1, 1))
	var w := int(s.x)
	var h := int(s.y)
	if options["lowres"]:
		w = maxi(1, int(round(240.0 * s.x / s.y)))
		h = 240
	_vp.size = Vector2i(w, h)
	_place()


## Солнце: направление к солнцу (cos h · sin a, sin h, cos h · cos a), цвет - как у веба (ниже - теплее).
func _place_sun() -> void:
	var az := deg_to_rad(float(options["sunAzimuth"]))
	var el := deg_to_rad(clampf(float(options["sunElevation"]), -5, 90))
	var to_sun := Vector3(cos(el) * sin(az), sin(el), cos(el) * cos(az))
	_sun.transform = Transform3D(Basis.looking_at(-to_sun, Vector3.UP if absf(to_sun.y) < 0.99 else Vector3.FORWARD), Vector3.ZERO)
	var low := 1.0 - clampf(el / 0.6, 0, 1)
	_sun.light_color = Color(1.0 - 0.1 * low, 0.94 * (1.0 - 0.35 * low), 0.85 * (1.0 - 0.6 * low))
	_sun.light_energy = 2.6 * float(options["sunIntensity"])
	_sky.sun_angle_max = 2.0


func _place() -> void:
	var aspect := float(_vp.size.x) / maxf(float(_vp.size.y), 1.0)
	_cam.keep_aspect = Camera3D.KEEP_HEIGHT
	var k := _orbit_key()
	if k == "":
		_mesh.transform = Transform3D.IDENTITY
		_cam.transform = Transform3D(Basis.IDENTITY, Vector3(0, 0, 2.42 / aspect if aspect < 1.0 else 2.42))
		return
	if k == "solid" and aspect < 1.0:
		_cam.keep_aspect = Camera3D.KEEP_WIDTH
	var o: Dictionary = _orbit[k]
	# view = T(0, 0, -dist) · Rx(pitch) · Ry(yaw), как в вебе; камера - обратное
	var view := Transform3D(Basis(Vector3.RIGHT, o["pitch"]) * Basis(Vector3.UP, o["yaw"]), Vector3.ZERO)
	view = Transform3D(Basis.IDENTITY, Vector3(0, 0, -o["dist"])) * view
	_cam.transform = view.affine_inverse()
	_cam.near = clampf(o["dist"] * 0.02, 0.0005, 0.05) if k == "ground" else 0.05
	# земля лежит в плоскости XZ: её объектное пространство - z вверх (как в вебе), меш повёрнут на -90° вокруг X
	_mesh.transform = Transform3D(Basis(Vector3.RIGHT, -PI / 2), Vector3.ZERO) if k == "ground" else Transform3D(Basis(Vector3.UP, _angle), Vector3.ZERO)
	_body.transform = _mesh.transform
