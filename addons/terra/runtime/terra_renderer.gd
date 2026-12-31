@tool
class_name TerraRenderer
extends Node3D
## Рендер рельефа мира: сетка CDLOD до горизонта (TerraCDLOD), высоты на GPU (TerraGpuHeights), один MultiMesh (один
## вызов отрисовки на проход), шейдер terra_land.gdshader. Каждый кадр: окна высот вокруг камеры (заливка новых тайлов из
## кэша мира), выбор узлов с отсечением по пирамиде видимости, буфер экземпляров, униформы. Узел остаётся в локальном
## нуле (в группу сдвига начала не добавлять) — экземпляры каждый кадр считаются из мировых координат.
## Тайлы в кэш мира кладёт TerraStreamer (его radius ≥ 1 — окна 3×3 тайла).
##
## Перенесено из старой Terra (ветка old, runtime/terra_renderer.gd: TS2, O1, O2, 18.11) без материала поверхностей
## TS6, воды, зон, вокселей и плотной сетки ближней зоны — материал земли вернётся слоями BpMaterial (этап T5).

@export var camera: Camera3D = null
@export var grid := 32:
	set(v):
		grid = v
		_mesh_dirty = true
@export var lod_k := 3.0
@export var show_lod := false
@export var cast_shadows := true
## Тень рельефа — отдельной лёгкой сеткой (только вблизи, без материала). Выкл — тень даёт сам рельеф (дорого).
@export var shadow_proxy := true
## Дальность тени рельефа, м (0 — по солнцам сцены).
@export var shadow_distance := 0.0
@export var snowline := 2400.0

## Состояния земли, 0…1 (terra_states.gdshaderinc): мокро, вода в лужах, дождь (круги на лужах), снег, лёд, сухо.
@export var wetness := 0.0
@export var puddles := 0.0
@export var rain := 0.0
@export var snow := 0.0
@export var ice := 0.0
@export var dry := 0.0
## Земля от погоды по высотным поясам (TerraTerrain.set_weather_ground); пусто — действуют числа выше.
var weather := {}
## Уровень моря, мировые м: ниже земля просто мокрая.
var sea_level := -100000.0
## Берег от моря (TerraTerrain.set_shore): параметры terra_shore.gdshaderinc; пусто — мокрая полоса 0.3 м у уровня моря.
var shore := {}

var world: TerraWorld = null
var origin: TerraOrigin = null
var gpu: TerraGpuHeights = null
var fields: TerraFields = null
var overlay: TerraGpuHeights = null
var overlay_field := -1                 ## индекс в TerraFields.NAMES; < 0 — нет
var overlay_level := 1
var overlay_range := Vector2.ZERO       ## (0,0) — диапазон поля по умолчанию (TerraFields.RANGES)
var cdlod := TerraCDLOD.new()
var scdlod := TerraCDLOD.new()
var material: ShaderMaterial
var shadow_material: ShaderMaterial
var planet_radius := 6371000.0
var cpu_us := 0                 ## время update_now, мкс
var node_count := 0
var shadow_node_count := 0
var rs_writes := 0              ## записей в RenderingServer за последний update_now

var _pcache := {}
var _last_buf := PackedFloat32Array()
var _last_sbuf := PackedFloat32Array()
var _mm: MultiMesh
var _mi: MultiMeshInstance3D
var _smm: MultiMesh
var _smi: MultiMeshInstance3D
var _mesh_dirty := true
var _cap := 0
var _scap := 0
var _ground := 0.0              ## высота земли под камерой (мир), для дальностей LOD
var _sun_t := -100000
var _sun_dist := 100.0


func _init() -> void:
	material = ShaderMaterial.new()
	material.shader = load("res://addons/terra/shaders/terra_land.gdshader")
	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_custom_data = true
	_mi = MultiMeshInstance3D.new()
	_mi.name = "TerrainMesh"
	_mi.multimesh = _mm
	_mi.material_override = material
	_mi.extra_cull_margin = 16384.0
	add_child(_mi)
	shadow_material = ShaderMaterial.new()
	shadow_material.shader = load("res://addons/terra/shaders/terra_land_shadow.gdshader")
	_smm = MultiMesh.new()
	_smm.transform_format = MultiMesh.TRANSFORM_3D
	_smm.use_custom_data = true
	_smm.mesh = grid_mesh(16)
	_smi = MultiMeshInstance3D.new()
	_smi.name = "TerrainShadow"
	_smi.multimesh = _smm
	_smi.material_override = shadow_material
	_smi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	_smi.extra_cull_margin = 16384.0
	add_child(_smi)


## Параметр материала — только если изменился (каждая запись — перерисовка вида в редакторе).
func _p(m: ShaderMaterial, name: StringName, v: Variant) -> void:
	var c: Dictionary = _pcache.get(m, {})
	if c.is_empty():
		_pcache[m] = c
	if c.has(name):
		var old: Variant = c[name]
		if typeof(old) == typeof(v) and old == v:
			return
	c[name] = v
	m.set_shader_parameter(name, v)
	rs_writes += 1


func _p2(name: StringName, v: Variant) -> void:
	_p(material, name, v)
	_p(shadow_material, name, v)


## Параметр слоёв: рельефу и кускам объёма (материал у них разный, слои — общие).
func _pl(name: StringName, v: Variant) -> void:
	_p(material, name, v)
	_p(TerraVoxelPiece.material(), name, v)


## Материал кусков объёма один на все рельефы (TerraVoxelPiece.material): параметры в нём — того рендера, что рисовал
## последним. Рисует другой (вторая сцена в редакторе) — все параметры пишутся заново.
static var _voxel_owner := 0


func _own_voxel() -> void:
	if _voxel_owner == get_instance_id():
		return
	_voxel_owner = get_instance_id()
	_pcache.erase(TerraVoxelPiece.material())
	if gpu != null:
		_pl("terra_heights", gpu.get_texture())
		_pl("terra_levels", world.levels)
		_pl("terra_spacing0", world.spacing)
	_push_layers()


func _exit_tree() -> void:
	if rules != null:
		rules.stop()
	if _voxel_owner != get_instance_id():
		return
	# карты слоёв — десятки мегабайт: без рельефа материал объёма их не держит
	_voxel_owner = 0
	var m := TerraVoxelPiece.material()
	_pcache.erase(m)
	for k: StringName in [&"terra_layer_a", &"terra_layer_n", &"terra_det_a", &"terra_det_n", &"terra_det_m", &"terra_st_a", &"terra_st_n", &"terra_control", &"terra_rules", &"terra_heights", &"terra_shore_sec", &"terra_shore_map", &"terra_shore_wave", &"terra_shore_foam_tex"]:
		m.set_shader_parameter(k, null)
	m.set_shader_parameter(&"terra_layers_on", false)
	m.set_shader_parameter(&"rules_min_level", 99)


func set_world(w: TerraWorld) -> void:
	if world != null and world.tile_changed.is_connected(_on_tile_changed):
		world.tile_changed.disconnect(_on_tile_changed)
	if world != null and world.holes_changed.is_connected(_on_holes_changed):
		world.holes_changed.disconnect(_on_holes_changed)
	if world != null and world.tile_layers_changed.is_connected(_on_layers_tile_changed):
		world.tile_layers_changed.disconnect(_on_layers_tile_changed)
	world = w
	control = null
	_drop_rules()
	_pl("terra_layers_on", false)
	gpu = TerraGpuHeights.new(w) if w != null else null
	overlay = null
	if w != null:
		w.tile_changed.connect(_on_tile_changed)
		w.holes_changed.connect(_on_holes_changed)
		w.tile_layers_changed.connect(_on_layers_tile_changed)
	holes = null
	if gpu != null:
		_p2("terra_heights", gpu.get_texture())
		_p2("terra_levels", w.levels)
		_voxel_owner = 0         # остальное — в _own_voxel
		_p(material, "terra_spacing0", w.spacing)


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


## V3: маска дыр уровня 0 (куски объёма) — свой слой текстуры (1 — дыра), высоты не трогаются (первая версия
## метила дыру в высоте, +100 км: вершины с морфингом брали смесь текселей и взлетали столбами).
var holes: TerraGpuHeights = null

# ---- T5 (M1): слои материалов — карта слоёв тайлов на видеокарте и запечённые карты слоёв ----
var control: TerraGpuHeights = null     ## карта слоёв (слово TerraControl как float); создаётся, когда есть слои
var layers: TerraLayers = null
var layer_bake: TerraLayerBake = null
var _rules_tick := 0
var _auto_ctl := PackedFloat32Array()
var rules: TerraRules = null            ## M5: где слои лежат сами (уклон, высота, поля)
var rules_gpu: TerraGpuHeights = null   ## слова правил: что значит «авто» в карте слоёв


func set_layers(l: TerraLayers) -> void:
	layers = l
	_drop_rules()
	if layer_bake == null:
		layer_bake = TerraLayerBake.new()
		layer_bake.baked.connect(_on_layers_baked)
		add_child(layer_bake, false, Node.INTERNAL_MODE_BACK)
	layer_bake.set_layers(l)


func _control_source(t: TerraTile) -> PackedFloat32Array:
	var nn := t.n * t.n
	if t.control.size() != nn:
		if _auto_ctl.size() != nn:
			_auto_ctl.resize(nn)
			_auto_ctl.fill(float(TerraControl.DEFAULT))
		return _auto_ctl
	var core := TerraNative.core()
	if core != null and core.has_method("control_float"):
		return core.call("control_float", t.control)
	var out := PackedFloat32Array()
	out.resize(nn)
	for i in nn:
		out[i] = float(t.control[i] & 0xFFFFFF)
	return out


func _on_layers_baked() -> void:
	if layer_bake.albedo_h != null and world != null and control == null:
		control = TerraGpuHeights.new(world)
		control.source = _control_source
	_push_layers()


## Карты слоёв — в материалы рельефа и объёма.
func _push_layers() -> void:
	var on := layer_bake != null and layer_bake.albedo_h != null and world != null and control != null
	_pl("terra_layers_on", on)
	if not on:
		return
	var b := layer_bake
	_pl("terra_control", control.get_texture())
	_pl("terra_layer_a", b.albedo_h)
	_pl("terra_layer_n", b.nrm_ro)
	_pl("terra_layer_slot", b.slots)
	_pl("terra_layer_base", b.base_slot)
	_pl("terra_det_a", b.det_a)
	_pl("terra_det_n", b.det_n)
	_pl("terra_det_m", b.det_mask)
	var tl := b.tiles.duplicate()
	var df := b.det_first.duplicate()
	var dm := b.det_masks.duplicate()
	for i in range(b.tiles.size(), 64):
		tl.append(4.0)
		df.append(-1)
		dm.append(-1)
	_pl("terra_layer_tile", tl)
	var po := b.poro.duplicate()
	po.resize(64)
	_pl("terra_layer_poro", po)
	_pl("terra_det_first", df)
	_pl("terra_det_mask", dm)
	_pl("terra_st_a", b.state_a)
	_pl("terra_st_n", b.state_n)
	var ss := b.state_slot.duplicate()
	for i in range(ss.size(), 256):
		ss.append(-1)
	_pl("terra_st_slot", ss)
	var sk := b.state_k.duplicate()
	sk.resize(TerraLayerStates.MAX)
	_pl("terra_st_k", sk)
	var sh := b.state_th.duplicate()
	sh.resize(TerraLayerStates.MAX)
	_pl("terra_st_th", sh)


## Состояния земли — в шейдер: погода по поясам или ползунки (все пояса одинаковы).
func _push_states(cx: float, cz: float, oy: float) -> void:
	var s: PackedVector4Array
	var p: PackedVector4Array
	var trend := Vector4.ONE
	var rn := rain
	if weather.is_empty():
		s.resize(BANDS)
		s.fill(Vector4(wetness, dry, ice, snow).clampf(0.0, 1.0))
		p.resize(BANDS)
		p.fill((Vector4(1.0, 1.0, 1.0, 0.0) * puddles).clampf(0.0, 1.0))
	else:
		s = weather["s"]
		p = weather["p"]
		trend = weather["trend"]
		rn = float(weather.get("rain", 0.0))
		_pl("terra_wx_step", float(weather["step"]))
	var sea := sea_level > -10000.0
	_pl("terra_shore_on", sea and not shore.is_empty())
	if sea:
		for k: StringName in shore:
			_pl(k, shore[k])
	var on := sea
	var pools := false
	for i in s.size():
		on = on or s[i] != Vector4.ZERO or p[i] != Vector4.ZERO
		pools = pools or p[i] != Vector4.ZERO
	_pl("terra_wx_on", on)
	_pl("terra_sea", sea_level - oy if sea else -1.0e6)
	if not on:
		return
	_pl("terra_wx", s)
	_pl("terra_wx_p", p)
	_pl("terra_wx_trend", trend)
	_pl("terra_rain", clampf(rn, 0.0, 1.0))
	_pl("terra_state_org", Vector2(fposmod(cx, STATE_PERIOD), fposmod(cz, STATE_PERIOD)))
	if rn > 0.0 and pools:
		_pl("terra_rain_time", fmod(Time.get_ticks_msec() * 0.001, 3600.0))


const STATE_PERIOD := 1024.0            ## период узоров состояний, м (terra_states.gdshaderinc: TERRA_ST_P)
const BANDS := 6                        ## высотных поясов погоды (terra_states.gdshaderinc: TERRA_WX_BANDS)
const FAR_K := 0.283                    ## масштаб крупной копии плитки вдали (terra_layers.gdshaderinc: TERRA_FAR_K)


## Место точки мира (x, y, z — double) в плитке каждого слоя: [доли плитки, то же для крупной копии]. Vector3 хранит
## float, поэтому остаток берётся до записи в него.
static func layer_origins(tl: PackedFloat32Array, x: float, y: float, z: float) -> Array:
	var near := PackedVector3Array()
	var far := PackedVector3Array()
	near.resize(64)
	far.resize(64)
	for i in tl.size():
		var t := float(tl[i])
		near[i] = Vector3(fposmod(x / t, 1.0), fposmod(y / t, 1.0), fposmod(z / t, 1.0))
		far[i] = Vector3(fposmod(x / t * FAR_K, 1.0), fposmod(y / t * FAR_K, 1.0), fposmod(z / t * FAR_K, 1.0))
	return [near, far]


func _drop_rules() -> void:
	if rules != null:
		rules.stop()
	rules = null
	rules_gpu = null
	_pl("rules_min_level", 99)


func _rules_source(t: TerraTile) -> PackedFloat32Array:
	var c: Variant = rules.get_control(t.level, t.coord.x, t.coord.y) if rules != null else null
	return TerraNative.core().call("control_float", c) if c != null else PackedFloat32Array()


func _on_rules_ready(keys: Array) -> void:
	if rules_gpu != null:
		for k: int in keys:
			rules_gpu.invalidate(k)


## Правила слоёв: создаются, когда есть слои и поля; массив на видеокарте — с первым действующим правилом.
func _update_rules(cx: float, cz: float, ox: float, oz: float) -> void:
	if rules == null:
		if layers == null or fields == null or control == null:
			return
		rules = TerraRules.new(world, fields, layers)
		rules.rules_ready.connect(_on_rules_ready)
	if not rules.active:
		if rules_gpu != null:
			rules_gpu = null
			_pl("rules_min_level", 99)
			_pl("terra_rules", null)
		rules.poll()
		return
	if rules_gpu == null:
		rules_gpu = TerraGpuHeights.new(world)
		rules_gpu.source = _rules_source
	rules.poll()
	if rules_gpu.update(cx, cz) > 0:
		# новые слова при тех же параметрах — для редактора не изменение: вид остался бы старым до движения мыши
		_rules_tick += 1
		_p(material, "terra_rules_tick", _rules_tick)
	_pl("terra_rules", rules_gpu.get_texture())
	_pl("terra_rule_b", rules_gpu.uniforms(ox, oz)["b"])
	_pl("rules_min_level", TerraRules.MIN_LEVEL)


func _on_layers_tile_changed(t: TerraTile) -> void:
	if control != null:
		control.invalidate(t.key())


func _hole_source(t: TerraTile) -> PackedFloat32Array:
	if t.level != 0 or world == null:
		return PackedFloat32Array()      # слой 1 — пустой (только чтобы массив был из 2 слоёв)
	var hm: PackedByteArray = world.holes.get(t.key(), PackedByteArray())
	if hm.size() != t.n * t.n:
		return PackedFloat32Array()      # слот не заполняется — шейдер считает «дыр нет»
	var out := PackedFloat32Array()
	out.resize(hm.size())
	for i in hm.size():
		out[i] = float(hm[i])
	return out


func _on_holes_changed(key: int) -> void:
	if holes == null and world != null:
		holes = TerraGpuHeights.new(world, false, 2)   # массив из 1 слоя RD не принимает
		holes.source = _hole_source
		_p2("terra_holes", holes.get_texture())
	if holes != null:
		holes.invalidate(key)


func _on_tile_changed(t: TerraTile) -> void:
	if gpu != null:
		gpu.invalidate(t.key())
	if overlay != null:
		overlay.invalidate(t.key())
	if control != null:
		control.invalidate(t.key())


## Раскраска по полю признака (имя из TerraFields.NAMES или "" — выключить) на уровне level.
func set_overlay(field: String, level := -1, range_override := Vector2.ZERO) -> void:
	overlay_field = TerraFields.index_of(field) if field != "" else -1
	if level >= 0:
		overlay_level = level
	overlay_range = range_override
	if overlay_field < 0:
		_p(material, "overlay_level", -1)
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
	var f: Variant = fields.get_fields(t.level, t.coord.x, t.coord.y)
	if f == null:
		fields.request(t.level, t.coord.x, t.coord.y)
		return PackedFloat32Array()
	return f[overlay_field] if (f as Array).size() > overlay_field else PackedFloat32Array()


func _on_fields_ready(keys: Array) -> void:
	if overlay != null:
		for k in keys:
			overlay.invalidate(k)


## Курсор кисти: точка (локальные x, z), радиус (≤ 0 — убрать), цвет, внутреннее кольцо (доля радиуса).
func set_brush_cursor(local_xz: Vector2, radius: float, color := Color(1.0, 0.85, 0.2), inner := 1.0) -> void:
	_p(material, "brush_pos", Vector3(local_xz.x, radius, local_xz.y))
	_p(material, "brush_color", color)
	_p(material, "brush_inner", inner)


## Параметры кривизны для своих материалов: {"planet_radius", "terra_curve_cam"}.
func curve_params() -> Dictionary:
	return {"planet_radius": planet_radius, "terra_curve_cam": material.get_shader_parameter("terra_cam")}


## Опускание точки на горизонтальном расстоянии s (м) от камеры из-за кривизны (как в шейдере), м.
static func curvature_drop(s: float, radius: float) -> float:
	if radius <= 0.0:
		return 0.0
	var th := minf(s / radius, PI)
	return 2.0 * radius * pow(sin(th * 0.5), 2.0)


func _process(_delta: float) -> void:
	if world == null:
		return
	if camera == null or not is_instance_valid(camera) or not camera.is_inside_tree():
		camera = _find_camera()
		if camera == null:
			return
	update_now()


func _find_camera() -> Camera3D:
	if Engine.is_editor_hint():
		var ei: Object = Engine.get_singleton(&"EditorInterface")
		if ei != null:
			var vp: Object = ei.call("get_editor_viewport_3d", 0)
			return vp.call("get_camera_3d") if vp != null else null
		return null
	return get_viewport().get_camera_3d() if is_inside_tree() else null


## Один шаг (можно звать из тестов).
func update_now() -> void:
	var t0 := Time.get_ticks_usec()
	rs_writes = 0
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
	_fill(cdlod.select_buffer(cx, cz, cam_h, fr, ox, oz, -12000.0 - oy - drop, 12000.0 - oy))
	var u := gpu.uniforms(ox, oz)
	_own_voxel()
	_p2("terra_lv_a", u["a"])
	_p2("terra_lv_b", u["b"])
	_p(TerraVoxelPiece.material(), "terra_lv_a", u["a"])
	_p(TerraVoxelPiece.material(), "terra_lv_b", u["b"])
	if control != null:
		control.update(cx, cz)
		_pl("terra_ctl_b", control.uniforms(ox, oz)["b"])
	if layers != null:
		_update_rules(cx, cz, ox, oz)
	if holes != null:
		holes.update(cx, cz)
		var hu := holes.uniforms(ox, oz)
		_p(material, "terra_ho_a", hu["a"][0])
		_p(material, "terra_ho_b", hu["b"][0])
	if fields != null:
		fields.poll()
	if overlay != null and overlay_field >= 0:
		overlay.update(cx, cz)
		_p(material, "terra_ov_b", overlay.uniforms(ox, oz)["b"])
		var r: Vector2 = overlay_range if overlay_range != Vector2.ZERO else TerraFields.RANGES[overlay_field]
		_p(material, "overlay_range", r)
		_p(material, "overlay_mode", 1 if overlay_field == 1 else (2 if overlay_field == 5 else 0))
		_p(material, "overlay_level", overlay_level)
	else:
		_p(material, "overlay_level", -1)
	_p(shadow_material, "terra_cam", Vector4(cp.x, cp.y, cp.z, cam_h))
	_pl("terra_cam", Vector4(cp.x, cp.y, cp.z, cam_h))
	if layer_bake != null and layer_bake.albedo_h != null:
		var lo := layer_origins(layer_bake.tiles, ox + cp.x, oy + cp.y, oz + cp.z)
		_pl("terra_layer_org", lo[0])
		_pl("terra_layer_orgf", lo[1])
	_pl("terra_origin_mod", Vector2(fposmod(ox, 8192.0), fposmod(oz, 8192.0)))
	_pl("origin_y", oy)
	_push_states(cx, cz, oy)
	_p(material, "show_lod", show_lod)
	# снег временного материала — по высоте; при погоде снег кладёт она
	_p(material, "snowline", snowline if weather.is_empty() else 1.0e6)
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
		return            # набор узлов не сменился — буфер не трогать
	_last_buf = buf.duplicate()
	rs_writes += 1
	if n > _cap or n < _cap / 4:
		_cap = maxi(64, nearest_po2(n))
	# Буфер выделяется заново при каждой смене набора узлов: векторы движения экземпляров MultiMesh движок считает по
	# номеру ячейки, а CDLOD при смене перенумеровывает узлы — иначе DLSS / FSR / TAA тянули бы историю от чужих узлов.
	_mm.instance_count = 0
	_mm.instance_count = _cap
	buf.resize(_cap * 16)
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
			var ei: Object = Engine.get_singleton(&"EditorInterface")
			root = ei.call("get_edited_scene_root") if ei != null else null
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
	# узлы вдвое меньше основных при той же дальности уровня (lod_k × 2): тот же уровень и морфинг в каждой точке —
	# поверхность тени совпадает с видимой
	scdlod.grid = grid / 2
	scdlod.lod_k = lod_k * 2.0
	scdlod.spacing = world.spacing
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
