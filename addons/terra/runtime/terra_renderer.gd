@tool
class_name TerraRenderer
extends Node3D
## TS2: рендер рельефа мира — сетка CDLOD до горизонта (TerraCDLOD), высоты на GPU (TerraGpuHeights),
## один MultiMesh (один вызов отрисовки на проход), шейдер terra_terrain.gdshader.
## Каждый кадр: окна высот вокруг камеры (заливка новых тайлов из кэша мира), выбор узлов с отсечением по
## пирамиде видимости, буфер экземпляров, униформы. Сам узел остаётся в локальном нуле (в группу сдвига начала
## не добавлять) — экземпляры каждый кадр пересчитываются из мировых координат.
## Тайлы в кэш мира кладёт TerraStreamer (его radius ≥ 1 — окна 3×3 тайла).

@export var camera: Camera3D = null
@export var grid := 32:
	set(v):
		grid = v
		_mesh_dirty = true
@export var lod_k := 3.0
@export var show_lod := false
@export var cast_shadows := true
## O2: тень рельефа — отдельной лёгкой сеткой (только вблизи, без материала). Выкл — тень даёт сам рельеф (дорого).
@export var shadow_proxy := true
## 18.11, плотная сетка ближней зоны: половина стороны квадрата вокруг камеры, м (целое; 0 — выключена), и шаг вершин,
## м (делитель метра: 0.01 / 0.02 / 0.04 / 0.05). Внутри зоны основная сетка не рисуется; вершины плотной смещаются по
## высоте материала (настоящая геометрия бугров вместо параллакса; к краю зоны смещение гаснет, остаётся параллакс).
@export var detail_half := 0.0
@export var detail_step := 0.02
var _dmi: MeshInstance3D
var _dkey := ""
## Дальность тени рельефа, м (0 — по наибольшей дальности теней DirectionalLight3D сцены × 1.2, не меньше 100 м).
@export var shadow_distance := 0.0
@export var snowline := 2200.0
## 14.11: вариация тона по масштабам (terra_terrain.gdshader tone_scales: ~600 м, ~77 м, ~9 м, ~1 м), оттенка и
## шероховатости — не повторяется по координатам; по умолчанию — один масштаб ~77 м (как было).
@export var tone_scales := Vector4(0.0, 1.0, 0.0, 0.0)
@export_range(0.0, 0.5, 0.01) var tone_hue := 0.0
@export_range(0.0, 1.0, 0.01) var tone_rough := 0.0
## 15.11: рытвины по линии стока на склонах (terra_terrain.gdshader rill): x — сила (0 — нет), y — расстояние между
## руслами, м, z — глубина, м, w — дальность, м; rill_slope — уклон (1 − n.y: 0.04 ≈ 16°, 0.2 ≈ 37°), с которого появляются / в полную силу.
@export var rills := Vector4(0.0, 0.35, 0.06, 70.0)
@export var rill_slope := Vector2(0.04, 0.2)
## 15.11: цветокоррекция земли (terra_terrain.gdshader ground_grade): x — насыщенность, y — яркость, z — тепло (+ / −), w — не занято.
@export var ground_grade := Vector4(1.0, 1.0, 0.0, 0.0)
## TS6: влажность (дождь) 0..1 — темнеет по пористости, блеск, лужи в низинах текстуры на ровном.
@export_range(0.0, 1.0, 0.01) var wetness := 0.0
## 15.11: лужи и сила дождя сейчас (см. TerraTerrain.puddle / rain_rate)
var puddle := 0.0
var rain_rate := 0.0
var puddle_shader := 0.0
var dbg_wet := 0.0
var wet_map: Texture2D = null
var wet_map_rect := Vector4.ZERO
## Смешивание поверхностей в переходах (TerraTerrain.blend_*): способ, резкость, рваность края шумом.
var blend_mode := 0
var blend_contrast := 1.0
var blend_noise := 0.0
var blend_noise_m := 0.8
var blend_ragged := true
## Уровень воды (мировая высота, м): у берега мокро, ниже — песок «авто».
@export var water_level := -100000.0
## Детализация материалов: 0 — только цвета, 1 — текстуры, 2 — + анти-тайлинг и трипланар.
@export_range(0, 2) var material_quality := 2
## 24.11: предел качества материала в редакторе («Простой вид» — 1: текстуры без анти-тайлинга и бипланара; замер
## стенда: ~1,5 мс кадра). Игра и сохранённое свойство не меняются.
static var editor_quality_cap := 2

var world: TerraWorld = null:
	set = set_world
var origin: TerraOrigin = null

var gpu: TerraGpuHeights = null
## TS5: отладочная раскраска по полю признака
var fields: TerraFields = null
var overlay: TerraGpuHeights = null
var overlay_field := -1                 ## индекс в TerraFields.NAMES; < 0 — нет
var overlay_level := 1
var overlay_range := Vector2.ZERO       ## (0,0) — диапазон поля по умолчанию (TerraFields.RANGES)
## TS6: control map на GPU (те же окна, что у высот) и библиотека поверхностей
var control: TerraGpuHeights = null
var surfaces: TerraSurfaceLibrary = null:
	set = set_surfaces
## TS6a: зоны и слои — control map правил («авто» в краске) на GPU; набор правил (null — встроенные правила шейдера)
const OVERLAY_ZONES := 100
const OVERLAY_SEDIMENT := 101       ## TS4: наносы (+) / размыв (−) эрозии, м
var zones: TerraZones = null
var rules: TerraGpuHeights = null
## WT1 (вода): местный уровень воды на GPU (те же окна, что высоты; «с берегом» - уровень продолжен от уреза) - мокрая
## полоса и цвет дна под водой у озёр и рек. Источник - карта воды аддона «Вода» (water_source: TerraTile -> массив
## n×n, мир м, NaN - нет воды); нет - только общий water_level, как раньше.
var water: TerraGpuHeights = null
var water_source := Callable()
var water_key_source := Callable()      ## то же по ключу тайла (зоны TS6a)
var zone_set: TerraZoneSet = null:
	set = set_zone_set
## Сила влажности почвы из полей (TWI, низины) 0..1.
var soil_wetness := 0.6
var _rules_t := 0
var cdlod := TerraCDLOD.new()
var material: ShaderMaterial
var cpu_us := 0                 ## время _process, мкс
var node_count := 0
var shadow_node_count := 0
var rs_writes := 0              ## O1: записей в RenderingServer за последний update_now (0 — вид может простаивать)
var shadow_material: ShaderMaterial
var scdlod := TerraCDLOD.new()
var _smm: MultiMesh
var _smi: MultiMeshInstance3D
var _scap := 0
var _pcache := {}               ## материал → {параметр: значение} (O1: ставить только изменившееся)
var _last_buf := PackedFloat32Array()
var _last_sbuf := PackedFloat32Array()
## O7: пока камера движется — облегчённый материал (качество 1, без POM и слоёв деталей), через 0.3 с покоя —
## полный. Включает панель Terra («Лёгкий при полёте»); по умолчанию выкл.
var motion_quality := false
## 24.11: «Лёгкий при рисовании» (панель Terra) — облегчённый материал, пока идёт мазок кисти, независимо от камеры.
var force_light := false
var _cam_xf := Transform3D()
var _moving_t := -1.0
var _light := false
var _sun_t := -100000
var _sun_dist := 100.0

var _mm: MultiMesh
var _mi: MultiMeshInstance3D
var _mesh_dirty := true
var _cap := 0
var _ground := 0.0              ## высота земли под камерой (мир), для дальностей LOD


func _init() -> void:
	material = ShaderMaterial.new()
	# VP11: на сборке Mariner (E16) — вариант с самозатенением параллакса через MAIN_LIGHT_SHADOW (тот же шейдер с
	# «#define TERRA_E16»; не собрался — исходный)
	material.shader = TerraEngine.e16_shader(load("res://addons/terra/shaders/terra_terrain.gdshader"))
	TerraSnow.register(material)
	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_custom_data = true
	_mi = MultiMeshInstance3D.new()
	_mi.name = "TerrainMesh"
	_mi.multimesh = _mm
	_mi.material_override = material
	_mi.extra_cull_margin = 16384.0
	TerraEngine.rt_exclude(_mi)      # смещается в вершинном шейдере: в RT-сцене — плоская сетка (лучам — TerraRtProxy)
	add_child(_mi)
	shadow_material = ShaderMaterial.new()
	shadow_material.shader = load("res://addons/terra/shaders/terra_terrain_shadow.gdshader")
	_smm = MultiMesh.new()
	_smm.transform_format = MultiMesh.TRANSFORM_3D
	_smm.use_custom_data = true
	_smm.mesh = grid_mesh(16)   # = grid / 2 (по умолчанию 32); при смене grid — пересоздаётся в update_now
	_smi = MultiMeshInstance3D.new()
	_smi.name = "TerrainShadow"
	_smi.multimesh = _smm
	_smi.material_override = shadow_material
	_smi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	_smi.extra_cull_margin = 16384.0
	TerraEngine.rt_exclude(_smi)
	add_child(_smi)


## O1: параметр материала — только если изменился (каждая запись — перерисовка вида в редакторе).
func _p(m: ShaderMaterial, name: StringName, v: Variant) -> void:
	var c: Dictionary = _pcache.get(m, {})
	if c.is_empty():
		_pcache[m] = c
	if c.has(name):
		var old = c[name]
		if typeof(old) == typeof(v) and old == v:
			return
	c[name] = v
	m.set_shader_parameter(name, v)
	rs_writes += 1


## Параметр сразу в обоих материалах (рельеф и его тень).
func _p2(name: StringName, v: Variant) -> void:
	_p(material, name, v)
	_p(shadow_material, name, v)


func set_world(w: TerraWorld) -> void:
	if world != null and world.tile_changed.is_connected(_on_tile_changed):
		world.tile_changed.disconnect(_on_tile_changed)
		world.tile_layers_changed.disconnect(_on_layers_changed)
	world = w
	gpu = TerraGpuHeights.new(w) if w != null else null
	control = null
	water = null          # WT1: слой воды - заново для нового мира (лениво, если есть источник)
	if w != null:
		w.tile_changed.connect(_on_tile_changed)
		w.tile_layers_changed.connect(_on_layers_changed)
		control = TerraGpuHeights.new(w)
		control.source = _control_source
		material.set_shader_parameter("terra_control", control.get_texture())
	if gpu != null:
		_p2("terra_heights", gpu.get_texture())
		_p2("terra_levels", w.levels)
		_p(material, "terra_spacing0", w.spacing)


## WT1: подключить карту воды (Callable(TerraTile) -> PackedFloat32Array); пустой Callable - отключить.
func set_water_source(src: Callable, key_src := Callable()) -> void:
	water_source = src
	water_key_source = key_src
	if zones != null:
		zones.water_source = key_src
	if not src.is_valid() or world == null:
		water = null
		_p(material, "water_map_on", false)
		return
	if water == null:
		water = TerraGpuHeights.new(world)
		water.source = _water_tile
		material.set_shader_parameter("terra_water", water.get_texture())
	_p(material, "water_map_on", true)


func _water_tile(t: TerraTile) -> PackedFloat32Array:
	return water_source.call(t) if water_source.is_valid() else PackedFloat32Array()


## WT1: карта воды изменилась в тайлах keys - слоты перезалить.
func invalidate_water(keys: Array) -> void:
	if zones != null:
		zones.water_changed(keys)
	if water == null:
		return
	for k in keys:
		water.invalidate(k)


func _on_materials_ready() -> void:
	if surfaces != null:
		set_surfaces(surfaces)


func set_surfaces(lib: TerraSurfaceLibrary) -> void:
	surfaces = lib
	if lib == null:
		material.set_shader_parameter("surf_count", 0)
		return
	if lib.albedo_array == null:
		lib.build(false)       # материалы лаборатории — в фоне, по готовности — сюда же снова
	if not lib.materials_ready.is_connected(_on_materials_ready):
		lib.materials_ready.connect(_on_materials_ready)
	var sp := lib.shader_params()
	material.set_shader_parameter("surf_albedo", lib.albedo_array)
	material.set_shader_parameter("surf_normal", lib.normal_array)
	material.set_shader_parameter("surf_count", lib.count())
	material.set_shader_parameter("surf_textured", lib.textured)
	material.set_shader_parameter("surf_a", sp["a"])
	material.set_shader_parameter("surf_b", sp["b"])
	material.set_shader_parameter("surf_c", sp["c"])
	material.set_shader_parameter("surf_auto", sp["auto"])
	material.set_shader_parameter("surf_d", sp["d"])
	material.set_shader_parameter("surf_e", sp["e"])
	material.set_shader_parameter("surf_f", sp["f"])
	material.set_shader_parameter("surf_g", sp["g"])
	var dp: Dictionary = lib.det_params
	material.set_shader_parameter("det_count", int(dp.get("count", 0)))
	if int(dp.get("count", 0)) > 0:
		material.set_shader_parameter("det_alb", lib.det_albedo)
		material.set_shader_parameter("det_nrm", lib.det_normal)
		material.set_shader_parameter("det_ext", lib.det_extra)
		material.set_shader_parameter("det_a", dp["a"])
		material.set_shader_parameter("det_b", dp["b"])
		material.set_shader_parameter("det_c", dp["c"])
		material.set_shader_parameter("det_mask", dp["mask"])
	if lib.wang_albedo != null:
		material.set_shader_parameter("surf_walb", lib.wang_albedo)
		material.set_shader_parameter("surf_wnrm", lib.wang_normal)
		if lib.wang_offset != null:
			material.set_shader_parameter("surf_woff", lib.wang_offset)
			material.set_shader_parameter("pom_unstretch", 1.0)
	if lib.micro_albedo != null:
		material.set_shader_parameter("surf_malb", lib.micro_albedo)
		material.set_shader_parameter("surf_mnrm", lib.micro_normal)


## Кривизна планеты: радиус, м (0 — плоско). Задаёт TerraTerrain (planet_curvature).
var planet_radius := 6371000.0
## TS6c+: параллакс (POM) вблизи, м (0 — выключен). Задаёт TerraTerrain (parallax_distance).
var parallax_distance := 5.0:
	set(v):
		parallax_distance = v
		if material:
			material.set_shader_parameter("pom_distance", v)


## VP11: самозатенение параллакса (SPOM) 0..1 (0 — нет), шагов поиска (под острым углом) и луча к солнцу; доля
## прямого солнца для приближения без E16 (стоковый Godot: темнее только эта доля цвета). Солнце — sun, иначе первый
## видимый DirectionalLight3D с тенью в сцене (TerraEngine.find_sun, раз в 2 с).
var parallax_shadow := 0.0
var parallax_steps := 24
var parallax_shadow_steps := 8
## 15.11: затенение рассеянного света рельефом материала (щели, подножия камней и комьев): сила 0..1 (0 — нет)
var parallax_ao := 0.0
var parallax_sun_share := 0.55
var sun: DirectionalLight3D
var _sun_find_t := -100000
var _moon_find_t := -100000
var _moon_lit: DirectionalLight3D


## Солнце для самозатенения и его параметры в материал (направление — в осях рельефа, округлено: без записи каждый кадр).
func _pom_params() -> void:
	_p(material, "pom_steps", parallax_steps)
	_p(material, "pom_shadow", parallax_shadow)
	_p(material, "pom_shadow_steps", parallax_shadow_steps)
	_p(material, "pom_ao", parallax_ao)
	if parallax_shadow <= 0.0 or parallax_distance <= 0.0:
		return
	if (sun == null or not is_instance_valid(sun)) and is_inside_tree() and Time.get_ticks_msec() - _sun_find_t > 2000:
		_sun_find_t = Time.get_ticks_msec()
		var root: Node = get_tree().current_scene if get_tree().current_scene != null else get_tree().root
		sun = TerraEngine.find_sun(root)
	# 15.11: свет самозатенения — солнце, а когда оно погасло (ночь) — другой видимый направленный свет (луна)
	var lit: DirectionalLight3D = sun
	if (lit == null or not is_instance_valid(lit) or not lit.is_visible_in_tree()) and is_inside_tree():
		if Time.get_ticks_msec() - _moon_find_t > 1000:
			_moon_find_t = Time.get_ticks_msec()
			var root2: Node = get_tree().current_scene if get_tree().current_scene != null else get_tree().root
			_moon_lit = TerraEngine.find_sun(root2)
		lit = _moon_lit
	var v := Vector4(0.0, 1.0, 0.0, 0.0)
	if lit != null and is_instance_valid(lit) and lit.is_inside_tree():
		var d := TerraEngine.to_sun(lit)
		if is_inside_tree():
			d = (global_transform.basis.inverse() * d).normalized()
		var share := parallax_sun_share * smoothstep(-0.05, 0.08, d.y) if lit.is_visible_in_tree() else 0.0
		v = Vector4(snappedf(d.x, 1e-3), snappedf(d.y, 1e-3), snappedf(d.z, 1e-3), snappedf(share, 1e-3))
	_p(material, "pom_sun", v)


## Параметры кривизны для своих материалов (terra_curvature.gdshaderinc): {"planet_radius", "terra_curve_cam"}.
func curve_params() -> Dictionary:
	return {"planet_radius": planet_radius, "terra_curve_cam": material.get_shader_parameter("terra_cam")}


## Опускание точки на горизонтальном расстоянии s (м) от камеры из-за кривизны (как в шейдере), м.
static func curvature_drop(s: float, radius: float) -> float:
	if radius <= 0.0:
		return 0.0
	var th := minf(s / radius, PI)
	return 2.0 * radius * pow(sin(th * 0.5), 2.0)


## Области-маски (TerraArea.rule_dict, мировые м) — для правил; пересчёт задетых тайлов при следующей сверке.
var areas: Array = []


func set_areas(a: Array) -> void:
	areas = a
	_rules_t = 0


func set_zone_set(s: TerraZoneSet) -> void:
	zone_set = s
	_apply_rules()


## Набор правил / уровень воды → TerraZones (пересчёт только если что-то изменилось).
func _apply_rules() -> void:
	if world == null:
		return
	if zone_set == null or not TerraZones.available():
		material.set_shader_parameter("rules_min_level", 99)
		return
	if fields == null:
		fields = TerraFields.new(world)
	if zones == null or zones.fields != fields:
		if zones != null:
			zones.stop()
		zones = TerraZones.new(world, fields)
		zones.water_source = water_key_source
		zones.zones_ready.connect(_on_zones_ready)
		rules = TerraGpuHeights.new(world)
		rules.source = _rules_source
		material.set_shader_parameter("terra_rules", rules.get_texture())
	zones.set_rules(zone_set, water_level, areas)
	material.set_shader_parameter("rules_min_level", zones.min_level())
	var cols := zone_set.colors()
	var cv := PackedVector4Array()
	for i in 32:
		var cc: Color = cols[i] if i < cols.size() else Color(0.5, 0.5, 0.5)
		cv.append(Vector4(cc.r, cc.g, cc.b, 1.0))
	material.set_shader_parameter("zone_colors", cv)


func _rules_source(t: TerraTile) -> PackedFloat32Array:
	if zones == null or not zones.covers_level(t.level):
		return PackedFloat32Array()
	var c = zones.get_control(t.level, t.coord.x, t.coord.y)
	return TerraControl.to_float(c) if c != null else PackedFloat32Array()


func _on_zones_ready(keys: Array) -> void:
	for k in keys:
		if rules != null:
			rules.invalidate(k)
		if overlay != null and overlay_field == OVERLAY_ZONES:
			overlay.invalidate(k)


func _control_source(t: TerraTile) -> PackedFloat32Array:
	if t.control.size() != t.n * t.n:
		return PackedFloat32Array()
	return TerraControl.to_float(t.control)


func _update_detail(cp: Vector3) -> void:
	var half := floorf(detail_half)
	if half < 1.0 or detail_step <= 0.0 or parallax_distance <= 0.0:
		if _dmi != null and _dmi.visible:
			_dmi.visible = false
		_p2("detail_hole", Vector4())
		return
	if _dmi == null:
		_dmi = MeshInstance3D.new()
		_dmi.name = "TerrainDetail"
		_dmi.material_override = material
		_dmi.extra_cull_margin = 64.0
		TerraEngine.rt_exclude(_dmi)
		add_child(_dmi)
	var key := "%.0f|%.4f" % [half, detail_step]
	if key != _dkey:
		_dkey = key
		_dmi.mesh = detail_mesh(half, detail_step)
		_dmi.set_instance_shader_parameter(&"detail_patch", Vector2(half, detail_step))
	var c := Vector2(roundf(cp.x), roundf(cp.z))      # центр — на целом метре: вершины не «плывут», край — по ячейкам рельефа
	var pos := Vector3(c.x, 0.0, c.y)
	if _dmi.position != pos:
		_dmi.position = pos
	if not _dmi.visible:
		_dmi.visible = true
	_p2("detail_hole", Vector4(c.x, c.y, half, 1.0))


## Плоская сетка зоны: квадрат ±half с шагом step (высоту и смещение даёт вершинный шейдер рельефа).
static func detail_mesh(half: float, step: float) -> ArrayMesh:
	var n := maxi(1, int(roundf(2.0 * half / step)))
	var verts := PackedVector3Array()
	verts.resize((n + 1) * (n + 1))
	var k := 2.0 * half / float(n)
	for j in n + 1:
		for i in n + 1:
			verts[j * (n + 1) + i] = Vector3(-half + i * k, 0.0, -half + j * k)
	var idx := PackedInt32Array()
	idx.resize(n * n * 6)
	var w := 0
	for j in n:
		for i in n:
			var a := j * (n + 1) + i
			var b := a + 1
			var c := a + n + 1
			var d := c + 1
			if (i + j) % 2 == 0:
				idx[w] = a; idx[w + 1] = b; idx[w + 2] = d; idx[w + 3] = a; idx[w + 4] = d; idx[w + 5] = c
			else:
				idx[w] = a; idx[w + 1] = b; idx[w + 2] = c; idx[w + 3] = b; idx[w + 4] = d; idx[w + 5] = c
			w += 6
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	m.custom_aabb = AABB(Vector3(-half, -20000, -half), Vector3(2.0 * half, 40000, 2.0 * half))
	return m


static func grid_mesh(g: int) -> ArrayMesh:
	var verts := PackedVector3Array()
	var idx := PackedInt32Array()
	verts.resize((g + 1) * (g + 1))
	for j in g + 1:
		for i in g + 1:
			verts[j * (g + 1) + i] = Vector3(float(i) / g, 0.0, float(j) / g)
	for j in g:
		for i in g:
			var a := j * (g + 1) + i
			var b := a + 1
			var c := a + g + 1
			var d := c + 1
			# диагональ чередуется (симметричная сетка, как у CDLOD) — морфинг без перекосов
			if (i + j) % 2 == 0:
				idx.append_array([a, b, d, a, d, c])
			else:
				idx.append_array([a, b, c, b, d, c])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	m.custom_aabb = AABB(Vector3(0, -20000, 0), Vector3(1, 40000, 1))
	return m


func _on_layers_changed(t: TerraTile) -> void:
	if control != null:
		control.invalidate(t.key())


func _on_tile_changed(t: TerraTile) -> void:
	if gpu != null:
		gpu.invalidate(t.key())
	if control != null:
		control.invalidate(t.key())
	if overlay != null and overlay_field == OVERLAY_SEDIMENT:
		overlay.invalidate(t.key())
	# rules: не сбрасывать — прежние правила видны, пока зоны пересчитываются (zones_ready перезальёт)


## Включить раскраску по полю (имя из TerraFields.NAMES или "" — выключить) на уровне level.
## "zones" — раскраска по зонам (цвет зоны, светлее — увереннее) на уровне зон.
func set_overlay(field: String, level := -1, range_override := Vector2.ZERO) -> void:
	overlay_field = TerraFields.index_of(field) if field != "" else -1
	if field == "zones":
		overlay_field = OVERLAY_ZONES
		if zones != null:
			level = zones.min_level()
	elif field == "sediment":
		overlay_field = OVERLAY_SEDIMENT
	if level >= 0:
		overlay_level = level
	overlay_range = range_override
	if overlay_field < 0:
		material.set_shader_parameter("overlay_level", -1)
		return
	if fields == null:
		fields = TerraFields.new(world)
	if not fields.fields_ready.is_connected(_on_fields_ready):
		fields.fields_ready.connect(_on_fields_ready)
	overlay = TerraGpuHeights.new(world)
	overlay.source = _overlay_source
	material.set_shader_parameter("terra_overlay", overlay.get_texture())


func _overlay_source(t: TerraTile) -> PackedFloat32Array:
	if t.level != overlay_level or fields == null:
		return PackedFloat32Array()
	if overlay_field == OVERLAY_ZONES:
		var inf = zones.get_info(t.level, t.coord.x, t.coord.y) if zones != null else null
		return TerraControl.to_float(inf) if inf != null else PackedFloat32Array()
	if overlay_field == OVERLAY_SEDIMENT:
		if t.sediment.size() == t.n * t.n:
			return t.sediment
		var z := PackedFloat32Array()
		z.resize(t.n * t.n)
		z.fill(0.0)
		return z
	var f = fields.get_fields(t.level, t.coord.x, t.coord.y)
	if f == null:
		fields.request(t.level, t.coord.x, t.coord.y)
		return PackedFloat32Array()
	return f[overlay_field] if (f as Array).size() > overlay_field else PackedFloat32Array()


func _on_fields_ready(keys: Array) -> void:
	if overlay != null:
		for k in keys:
			overlay.invalidate(k)


## Курсор кисти (рисуется шейдером рельефа): центр в локальных м, радиус; radius ≤ 0 — скрыть.
## inner — внутреннее кольцо (доля радиуса, жёсткость; 1 — одно кольцо).
# ---------------- T1: воксельные куски ----------------

const VOX_SLOTS := 16
const VOX_SLOT_PX := 128
var _vox: Array = []                 ## TerraVoxelChunk (до 8)
var _vox_img: Image = null
var _vox_tex: ImageTexture = null
var _vox_dirty := false
var _vox_cam := Vector3.INF
const VOX_REPICK_M := 6.0


## Кусок сообщает о себе (и о новой маске): дыра в рельефе по его маске «верх изменён».
func voxel_register(ch: Node) -> void:
	# 24.11: помним все куски; дыры в рельефе — у VOX_SLOTS ближайших к камере (_vox_update). Было: первые 8
	# зарегистрированных навсегда, остальные (подмывы рек — десятки кусков) — без дыры: рельеф закрывал выемку.
	if not _vox.has(ch):
		_vox.append(ch)
	_vox_queue()


func voxel_unregister(ch: Node) -> void:
	if not _vox.has(ch):
		return
	_vox.erase(ch)
	_vox_queue()


## 23.11: атлас дыр — раз за кадр (отпечаток задевает до 4 кусков, каждый звал полную пересборку атласа).
func _vox_queue() -> void:
	if not _vox_dirty:
		_vox_dirty = true
		_vox_update.call_deferred()


func _vox_update() -> void:
	_vox_dirty = false
	if _vox_img == null:
		_vox_img = Image.create(VOX_SLOT_PX * VOX_SLOTS, VOX_SLOT_PX, false, Image.FORMAT_R8)
	_vox_img.fill(Color.BLACK)
	var rects := PackedVector4Array()
	var tols := PackedFloat32Array()
	rects.resize(VOX_SLOTS)
	tols.resize(VOX_SLOTS)
	var n := 0
	var order := []
	var cp := camera.global_position if camera != null and is_instance_valid(camera) and camera.is_inside_tree() else Vector3.INF
	_vox_cam = cp
	for ch in _vox:
		if not is_instance_valid(ch) or not ch.is_inside_tree():
			continue
		var c: Vector3 = ch.global_position + ch.size * 0.5
		order.append([c.distance_squared_to(cp) if cp.is_finite() else 0.0, ch])
	if order.size() > VOX_SLOTS:
		order.sort_custom(func(a, b): return a[0] < b[0])
	for e in order:
		if n >= VOX_SLOTS:
			break
		var ch = e[1]
		if ch.hole_fraction() <= 0.0:
			continue                 # верх не тронут (правки под землёй) — слот не занимает
		var info: Dictionary = ch.hole_info()
		if info.is_empty():
			continue
		var m: Image = info["mask"]
		var r: Rect2 = info["rect"]
		m.resize(VOX_SLOT_PX, VOX_SLOT_PX, Image.INTERPOLATE_BILINEAR)
		_vox_img.blit_rect(m, Rect2i(0, 0, VOX_SLOT_PX, VOX_SLOT_PX), Vector2i(n * VOX_SLOT_PX, 0))
		rects[n] = Vector4(r.position.x, r.position.y, 1.0 / r.size.x, 1.0 / r.size.y)
		tols[n] = float(info["tol"])
		n += 1
	if _vox_tex == null:
		_vox_tex = ImageTexture.create_from_image(_vox_img)
	else:
		_vox_tex.update(_vox_img)
	for m in [material, shadow_material]:
		m.set_shader_parameter("vox_atlas", _vox_tex)
		m.set_shader_parameter("vox_rect", rects)
		m.set_shader_parameter("vox_count", n)
	material.set_shader_parameter("vox_tol", tols)


func set_brush_cursor(local_xz: Vector2, radius: float, color := Color(1.0, 0.85, 0.2), inner := 1.0) -> void:
	material.set_shader_parameter("brush_pos", Vector3(local_xz.x, radius, local_xz.y))
	material.set_shader_parameter("brush_color", color)
	material.set_shader_parameter("brush_inner", inner)


func _process(delta: float) -> void:
	# 24.11: время ряби дождя и ветра (TerraTime); в редакторе со «Простым видом» идёт только в дождь
	if rain_rate > 0.01:
		TerraTime.run_now()
	TerraTime.tick()
	if world == null:
		return
	if camera == null or not is_instance_valid(camera) or not camera.is_inside_tree():
		camera = _find_camera()
		if camera == null:
			return
	update_now()
	# кусков больше, чем слотов дыр — ближайшие выбираются заново, когда камера ушла на VOX_REPICK_M
	if _vox.size() > VOX_SLOTS and not _vox_dirty and (not _vox_cam.is_finite()
			or _vox_cam.distance_squared_to(camera.global_position) > VOX_REPICK_M * VOX_REPICK_M):
		_vox_queue()
	_stream_t += delta
	if _stream_t >= 0.15 and not _stream.is_empty():
		_stream_t = 0.0
		voxel_stream_update(camera.global_position)


# ---------------- подгрузка воксельных кусков по расстоянию ----------------

var _stream: Array = []             ## TerraVoxelChunk с stream_dist > 0
var _stream_t := 0.0
const STREAM_TASKS := 3             ## сборок в фоне одновременно


func voxel_stream_register(ch: Node) -> void:
	if not _stream.has(ch):
		_stream.append(ch)


func voxel_stream_unregister(ch: Node) -> void:
	_stream.erase(ch)


## Ближние (до коробки куска) — собрать, ближайшие первыми, не больше STREAM_TASKS сборок сразу; дальше
## stream_dist·1.3 — выгрузить (запас — без мигания на границе).
func voxel_stream_update(cam: Vector3) -> void:
	var cand := []
	var busy := 0
	for ch in _stream.duplicate():
		if not is_instance_valid(ch) or not ch.is_inside_tree():
			_stream.erase(ch)
			continue
		if ch.is_building():
			busy += 1
		var bb: AABB = ch.global_transform * AABB(Vector3.ZERO, ch.size)
		var d := (cam - cam.clamp(bb.position, bb.end)).length()
		if d <= ch.stream_dist:
			if not ch._stream_on or (not ch.loaded and not ch.is_building()):
				cand.append([d, ch])
		elif d > ch.stream_dist * 1.3 and (ch._stream_on or ch.loaded):
			ch.stream_set(false)
	cand.sort_custom(func(a, b): return a[0] < b[0])
	for c in cand:
		if busy >= STREAM_TASKS:
			break
		c[1].stream_set(true)
		if c[1].is_building():
			busy += 1


## Для панели производительности: всего / собрано / собирается.
func voxel_stream_stats() -> Dictionary:
	var loaded := 0
	var building := 0
	for ch in _stream:
		if is_instance_valid(ch):
			loaded += 1 if ch.loaded else 0
			building += 1 if ch.is_building() else 0
	return {"total": _stream.size(), "loaded": loaded, "building": building}


func _find_camera() -> Camera3D:
	if Engine.is_editor_hint():
		var ei = Engine.get_singleton(&"EditorInterface")
		if ei != null:
			var vp = ei.get_editor_viewport_3d(0)
			return vp.get_camera_3d() if vp != null else null
		return null
	return get_viewport().get_camera_3d() if is_inside_tree() else null


## Один шаг (можно звать из тестов).
func update_now() -> void:
	var t0 := Time.get_ticks_usec()
	rs_writes = 0
	if surfaces == null:
		surfaces = TerraSurfaceLibrary.default_library()
	if _mesh_dirty:
		_mm.instance_count = 0
		_mm.mesh = grid_mesh(grid)
		_smm.instance_count = 0
		_smm.mesh = grid_mesh(maxi(2, grid / 2))
		_scap = 0
		_last_sbuf = PackedFloat32Array()
		_last_buf = PackedFloat32Array()
		_cap = 0
		_mesh_dirty = false
		_p(material, "terra_grid", float(grid))
	var cp := camera.global_position
	var ox := origin.origin_x if origin else 0.0
	var oy := origin.origin_y if origin else 0.0
	var oz := origin.origin_z if origin else 0.0
	var cx := ox + cp.x
	var cz := oz + cp.z
	gpu.update(cx, cz)
	var g := world.height_at(cx, cz)
	if not is_nan(g):
		_ground = g
	var cam_h := maxf(0.0, oy + cp.y - _ground)
	cdlod.grid = grid
	cdlod.lod_k = lod_k
	cdlod.spacing = world.spacing
	cdlod.max_level = world.levels - 1
	var fr := camera.get_frustum()
	# кривизна: дальние узлы опускаются — нижняя граница проверки видимости ниже на опускание у дальнего края
	var drop := 0.0
	if planet_radius > 0.0:
		var far := minf(camera.far, planet_radius * PI)
		drop = planet_radius * (1.0 - cos(far / planet_radius)) + 2000.0
	_p2("planet_radius", planet_radius)
	_p(material, "pom_distance", parallax_distance)
	_pom_params()
	_fill(cdlod.select_buffer(cx, cz, cam_h, fr, ox, oz, -12000.0 - oy - drop, 12000.0 - oy))
	control.update(cx, cz)
	var u := gpu.uniforms(ox, oz)
	_p(material, "terra_ctl_b", control.uniforms(ox, oz)["b"])
	_p2("terra_lv_a", u["a"])
	_p2("terra_lv_b", u["b"])
	if fields != null:
		fields.poll()
	if zones != null and zone_set != null:
		# правила могли поменяться в инспекторе (подресурсы не всегда шлют changed) — сверка подписи 4 раза в секунду
		if zones.water_level != water_level or Time.get_ticks_msec() - _rules_t > 250:
			_rules_t = Time.get_ticks_msec()
			if zones.set_rules(zone_set, water_level, areas):
				_apply_rules()
		zones.poll()
		rules.update(cx, cz)
		_p(material, "terra_rule_b", rules.uniforms(ox, oz)["b"])
	_p(material, "soil_wetness", soil_wetness)
	if water == null and water_source.is_valid() and world != null:
		set_water_source(water_source, water_key_source)
	if water != null:
		water.update(cx, cz)
		_p(material, "terra_wat_b", water.uniforms(ox, oz)["b"])
	if overlay != null and overlay_field >= 0:
		overlay.update(cx, cz)
		_p(material, "terra_ov_b", overlay.uniforms(ox, oz)["b"])
		if overlay_field == OVERLAY_ZONES:
			_p(material, "overlay_mode", 3)
		elif overlay_field == OVERLAY_SEDIMENT:
			_p(material, "overlay_range", overlay_range if overlay_range != Vector2.ZERO else Vector2(-3.0, 3.0))
			_p(material, "overlay_mode", 0)
		else:
			var r: Vector2 = overlay_range if overlay_range != Vector2.ZERO else TerraFields.RANGES[overlay_field]
			_p(material, "overlay_range", r)
			_p(material, "overlay_mode", 1 if overlay_field == 1 else (2 if overlay_field == 5 else 0))
		_p(material, "overlay_level", overlay_level)
	else:
		_p(material, "overlay_level", -1)
	_p2("terra_cam", Vector4(cp.x, cp.y, cp.z, cam_h))
	_update_detail(cp)
	_p(material, "terra_origin_mod", Vector2(fposmod(ox, 8192.0), fposmod(oz, 8192.0)))
	# 27.11: то же начало — шейдеру карточного дёрна (куртины клевера совпадают с ковром рельефа)
	RenderingServer.global_shader_parameter_set(&"terra_carpet_org", Vector4(fposmod(ox, 8192.0), fposmod(oz, 8192.0), 0.52, 1.0 if TerraEngine.herb_carpet.x > 0.5 else 0.0))        # 28.11: без ковра — и клевера на карточках нет
	_p(material, "origin_y", oy)
	_p(material, "show_lod", show_lod)
	_p(material, "snowline", snowline)
	_p(material, "tone_scales", tone_scales)
	_p(material, "tone_hue", tone_hue)
	_p(material, "tone_rough", tone_rough)
	_p(material, "rill", rills)
	_p(material, "rill_slope", rill_slope)
	_p(material, "ground_grade", ground_grade)
	_p(material, "wetness", wetness)
	_p(material, "puddle", puddle)
	_p(material, "rain_rate", rain_rate)
	_p(material, "puddle_shader", puddle_shader)
	_p(material, "dbg_wet", dbg_wet)
	_p(material, "wet_map", wet_map)
	_p(material, "wet_map_rect", wet_map_rect)
	_p(material, "blend_mode", blend_mode)
	_p(material, "blend_contrast", blend_contrast)
	_p(material, "blend_noise", blend_noise)
	_p(material, "blend_noise_m", blend_noise_m)
	_p(material, "blend_ragged", blend_ragged)
	_p(material, "water_level", water_level)
	# O7: камера движется — облегчённо, стоит 0.3 с — полностью
	var cxf := camera.global_transform
	var now := Time.get_ticks_msec() / 1000.0
	if not cxf.is_equal_approx(_cam_xf):
		_cam_xf = cxf
		_moving_t = now
	var light := force_light or (motion_quality and _moving_t >= 0.0 and now - _moving_t < 0.3)
	_light = light
	var mq := mini(material_quality, 1) if light else material_quality
	if Engine.is_editor_hint():
		mq = mini(mq, editor_quality_cap)
	_p(material, "material_quality", mq)
	_p(material, "det_far", 0.01 if light else 1500.0)
	if light:
		_p(material, "pom_distance", 0.0)
	_p(material, "origin_y_mod", fposmod(oy, 8192.0))
	# O2: тень — лёгкой сеткой вблизи (основной рельеф тени не отбрасывает)
	var main_cs := GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadows and not shadow_proxy else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if _mi.cast_shadow != main_cs:
		_mi.cast_shadow = main_cs
		rs_writes += 1
	var proxy_on := cast_shadows and shadow_proxy
	if _smi.visible != proxy_on:
		_smi.visible = proxy_on
		rs_writes += 1
	if proxy_on:
		_update_shadow(cx, cz, cam_h, ox, oz)
	cpu_us = Time.get_ticks_usec() - t0


func _fill(buf: PackedFloat32Array) -> void:
	var n := buf.size() / 16
	node_count = n
	if buf == _last_buf:
		return            # O1: набор узлов не сменился — буфер не трогать
	_last_buf = buf.duplicate()
	rs_writes += 1
	if n > _cap or n < _cap / 4:
		_cap = maxi(64, nearest_po2(n))
	# 18.11: буфер экземпляров выделяется заново при каждой смене набора узлов. Движок считает векторы движения
	# экземпляров MultiMesh по номеру ячейки: «прошлое положение» узла — то, что лежало в его ячейке кадр назад.
	# Набор узлов CDLOD при смене перенумеровывается, и на этом кадре рельеф получал векторы движения от чужих
	# узлов (сотни метров): DLSS / FSR2 / TAA тянули историю не оттуда — вспышки цвета неба полосами по границам
	# узлов и мерцание дали на ходу (замер soil_far: только со сглаживанием по времени, на одних и тех же кадрах).
	# После выделения заново первая запись буфера заполняет и «текущую», и «прошлую» половину: узлы неподвижны.
	_mm.instance_count = 0         # то же число экземпляров движок заново не выделяет — через ноль
	_mm.instance_count = _cap
	buf.resize(_cap * 16)          # хвост нулями (невидимые экземпляры)
	RenderingServer.multimesh_set_buffer(_mm.get_rid(), buf)
	_mm.visible_instance_count = n


## Дальность тени рельефа: своя или по солнцам сцены (раз в 2 с).
func _shadow_range() -> float:
	if shadow_distance > 0.0:
		return shadow_distance
	if Time.get_ticks_msec() - _sun_t > 2000 and is_inside_tree():
		_sun_t = Time.get_ticks_msec()
		var best := 0.0
		var root: Node = null
		if Engine.is_editor_hint():
			var ei = Engine.get_singleton(&"EditorInterface")
			root = ei.get_edited_scene_root() if ei != null else null
		else:
			root = get_tree().current_scene
		if root == null:
			root = get_tree().root
		for l in root.find_children("*", "DirectionalLight3D", true, false):
			var dl := l as DirectionalLight3D
			if dl.shadow_enabled and dl.visible:
				best = maxf(best, dl.directional_shadow_max_distance)
		_sun_dist = maxf(100.0, best * 1.2) if best > 0.0 else 120.0
	return _sun_dist


func _update_shadow(cx: float, cz: float, cam_h: float, ox: float, oz: float) -> void:
	var dist := _shadow_range()
	# узлы вдвое меньше основных при той же дальности уровня (lod_k × 2): тот же уровень и тот же морфинг в каждой
	# точке — поверхность тени совпадает с видимой (иначе тень грубее рельефа ложится на впадины полосами)
	scdlod.grid = grid / 2
	scdlod.lod_k = lod_k * 2.0
	scdlod.spacing = world.spacing
	# верхний уровень — чтобы его дальность покрывала дальность теней
	var top := 0
	while top < world.levels - 1 and scdlod.range_of(top) < dist:
		top += 1
	scdlod.max_level = top
	scdlod.min_level = 0
	var buf := scdlod.select_buffer(cx, cz, cam_h, [], ox, oz, -12000.0, 12000.0)
	var n := buf.size() / 16
	shadow_node_count = n
	if buf == _last_sbuf:
		return
	_last_sbuf = buf.duplicate()
	rs_writes += 1
	if n > _scap or n < _scap / 4:
		_scap = maxi(64, nearest_po2(n))
		_smm.instance_count = _scap
	buf.resize(_scap * 16)
	RenderingServer.multimesh_set_buffer(_smm.get_rid(), buf)
	_smm.visible_instance_count = n
