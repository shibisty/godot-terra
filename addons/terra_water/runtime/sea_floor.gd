@tool
class_name SeaFloor
extends MeshInstance3D
## Дно моря до горизонта: сетка с геометрическим шагом (4 м у камеры -> ~18 км), следует за камерой; высота -
## уровень моря минус глубина (TerraOcean.depth) с рельефом (песчаные гряды, валы - масштаб по глубине). Видно сквозь
## толщу воды на мелководье; на глубине > 400 м не рисуется.
## Terra (WT9, перенос Mariner scripts/ocean/sea_floor.gd): дно - только там, где нет рельефа Terra («бесконечное
## море» без рельефа, за краем мира без генератора): по карте рельефа у камеры (TerraOcean.land_tex) и дальней карте
## (far_map, шаг ~128 м, ~33 км) - где рельеф есть, его рисует Terra, дно не рисуется; у края рельефа дно по месту
## поднимается к нему. Режим - TerraOcean.sea_floor_mode: «Выкл», «Авто» (нет рельефа или мир конечный - без
## генератора), «Вкл». Коллизия - плоскость на средней глубине - только без рельефа (бесконечное море).

@export var half_cells := 110
@export var base_spacing := 4.0
@export var growth := 1.052

const FAR_N := 257
const FAR_TEXEL := 128.0

var ocean: TerraOcean
var far_map: TerraOceanDepth = null   ## дальняя карта рельефа (своя, грубая)
var far_tex: ImageTexture = null
var _mat: ShaderMaterial
var _body: StaticBody3D
var _plane: WorldBoundaryShape3D
var _depth := -1.0
var _far_world: TerraWorld = null



func _init() -> void:
	if ocean == null:
		ocean = TerraOcean.current()  # WT10: созданный вне моря (тесты, игра) - море сцены

func _ready() -> void:
	mesh = _build_mesh()
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	top_level = true
	# по высоте - до уровня моря и с запасом: у рельефа дно поднимается к берегу
	custom_aabb = AABB(Vector3(-25000, -5000, -25000), Vector3(50000, 16100, 50000))
	_mat = ShaderMaterial.new()
	_mat.shader = preload("res://addons/terra_water/shaders/sea_floor.gdshader")
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = 0.008
	n.fractal_octaves = 5
	n.seed = 31
	# картинка шума - сразу в главном потоке (не NoiseTexture2D: она печётся в пуле потоков - см. TerraWater._texture)
	var img := n.get_seamless_image(512, 512)
	img.generate_mipmaps()
	_mat.set_shader_parameter("relief_tex", ImageTexture.create_from_image(img))
	material_override = _mat
	if not Engine.is_editor_hint():
		_body = StaticBody3D.new()
		_body.name = "SeaFloorBody"
		var cs := CollisionShape3D.new()
		_plane = WorldBoundaryShape3D.new()
		cs.shape = _plane
		_body.add_child(cs)
		_body.top_level = true
		add_child(_body)


func _exit_tree() -> void:
	if far_map != null:
		far_map.wait()


func _build_mesh() -> ArrayMesh:
	var n := half_cells * 2 + 1
	var coords := PackedFloat32Array()
	coords.resize(n)
	var acc := 0.0
	var s := base_spacing
	for i in range(1, half_cells + 1):
		acc += s
		s *= growth
		coords[half_cells + i] = acc
		coords[half_cells - i] = -acc
	var verts := PackedVector3Array()
	verts.resize(n * n)
	for zi in n:
		for xi in n:
			verts[zi * n + xi] = Vector3(coords[xi], 0.0, coords[zi])
	var idx := PackedInt32Array()
	idx.resize((n - 1) * (n - 1) * 6)
	var w := 0
	for zi in n - 1:
		for xi in n - 1:
			var a := zi * n + xi
			idx[w] = a; idx[w + 1] = a + 1; idx[w + 2] = a + n + 1
			idx[w + 3] = a; idx[w + 4] = a + n + 1; idx[w + 5] = a + n
			w += 6
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return m


## Высота рельефа дна над средней глубиной (м) - та же формула, что в шейдере (для подсказок и приборов).
static func relief_scale(depth: float) -> float:
	return clampf(depth * 0.12, 0.3, 40.0)


## Нужно ли дно при режиме mode (0 - выкл, 1 - авто, 2 - вкл) и мире рельефа w: авто - нет рельефа или мир конечный.
static func wanted(mode: int, w: TerraWorld) -> bool:
	if mode <= 0:
		return false
	if mode >= 2:
		return true
	return w == null or w.generator == null


func _process(_delta: float) -> void:
	if ocean == null:
		return
	var w := ocean.terrain_world()
	var d := maxf(ocean.depth, 0.5)
	var lr := ocean.land_rect()
	var cam := ocean.camera()
	_far_tick(w, cam)
	var fr := _far_rect()
	visible = wanted(ocean.sea_floor_mode, w) and (d < 400.0 or lr.w > 1.5 or fr.w > 1.5)
	if _body != null:
		_body.process_mode = Node.PROCESS_MODE_INHERIT if w == null else Node.PROCESS_MODE_DISABLED
		(_body.get_child(0) as CollisionShape3D).disabled = w != null or not visible
	if not visible:
		return
	if cam:
		var snap := base_spacing * 2.0
		global_position = Vector3(snappedf(cam.global_position.x, snap), ocean.sea_level - d, snappedf(cam.global_position.z, snap))
	if d != _depth and _plane != null:
		_depth = d
		# плоскость коллизии - по верху гряд (судну безопаснее сесть раньше, чем провалиться сквозь рельеф)
		_plane.plane = Plane(Vector3.UP, ocean.sea_level - d + relief_scale(d) * 0.5)
		_body.global_transform = Transform3D()
	_mat.set_shader_parameter("depth", d)
	_mat.set_shader_parameter("relief", relief_scale(d))
	_mat.set_shader_parameter("pat_off", ocean.pattern_offset())
	_mat.set_shader_parameter("land_rect", lr)
	if lr.w > 1.5:
		_mat.set_shader_parameter("land_tex", ocean.land_tex)
	_mat.set_shader_parameter("far_rect", fr)
	if fr.w > 1.5:
		_mat.set_shader_parameter("far_tex", far_tex)
	_mat.set_shader_parameter("relief_drawn", w != null)


## Дальняя карта рельефа вокруг камеры (поток, как ближняя): где у мира есть рельеф.
func _far_tick(w: TerraWorld, cam: Camera3D) -> void:
	if w != _far_world:
		if far_map != null:
			far_map.wait()
		_far_world = w
		far_map = null
		far_tex = null
		if w != null:
			far_map = TerraOceanDepth.new(w, FAR_N)
			far_map.target_texel = FAR_TEXEL
	if far_map == null or cam == null:
		return
	if far_map.poll() and far_map.image != null:
		if far_tex != null and far_tex.get_width() == far_map.image.get_width():
			far_tex.update(far_map.image)
		else:
			far_tex = ImageTexture.create_from_image(far_map.image)
	if far_map.busy():
		return
	var o := ocean.world_offset()
	var sw := ocean.sea_level + ocean._origin_y()
	var cx := cam.global_position.x + o.x
	var cz := cam.global_position.z + o.y
	if far_map.needs_rebuild(cx, cz, sw):
		far_map.start(cx, cz, sw)


func _far_rect() -> Vector4:
	if far_map == null or not far_map.valid() or far_tex == null:
		return Vector4.ZERO
	var o := ocean.world_offset()
	return Vector4(far_map.x0 - o.x, far_map.z0 - o.y, far_map.size_m(), float(far_map.n))
