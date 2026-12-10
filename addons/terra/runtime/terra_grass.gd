@tool
class_name TerraGrass
extends Node3D
## FL5 (claude/terrain_tool_plan.md): трава и мелкие растения ковром — вокруг камеры, в зонах TerraForest с флажком
## «Ковёр» (carpet). Узел создаёт сам TerraForest (внутренний), в сцене не сохраняется. Сетки видов —
## TerraPlantLab.make (кэш по варианту). Два способа (mode):
## * GPU (VP4, veg_perf_plan.md; есть RenderingDevice — Forward+ / Mobile): растения генерирует compute-шейдер
##   (shaders/terra_grass_gen.glsl) на мировой сетке зоны (шаг min_dist, сдвиг по хешу точки — растение на одном
##   месте при любой камере) в радиусе radius: LOD и густота как у клеток (1, ½, ¼ по полосам near / mid, граница —
##   с разбросом по растению, без кольца), дальше full — спад (full / d)^falloff (реже — шире), у края радиуса — плавно
##   до 0; окраска зон, вид по долям, вода, тень крон — как у клеток; отсечение по пирамиде видимости. Итог — в indirect
##   MultiMesh на (зона × вид × вариант × LOD): вызовов отрисовки — по числу групп × поверхностей, не по клеткам.
##   Тень (VP4.1) — отдельные группы «только тень»: видимые растения ближе shadow_dist во все стороны, сетка проще (листва
##   LOD shadow_lod); видимые группы тень не отбрасывают. У каждой группы — тесная рамка (AABB) вокруг камеры по своей полосе: Godot отсекает
##   их сам (каскады теней, вид). Перегенерация — только когда камера сдвинулась / повернулась больше порога,
##   поменялись зоны, высоты рельефа или кроны деревьев. ЦП — только параметры (нет сборки клеток).
## * ЦП (нет RenderingDevice: тесты без окна, Compatibility): клетки сетки (cell м) в радиусе radius, в клетке —
##   MultiMesh на (вид × вариант); точки — сетка с шагом зоны и сдвигом по зерну; дальше — реже и проще (LOD 0 / 1 / 2
##   по полосам near / mid / radius). Камера ушла — дальние клетки убираются, ближние строятся (несколько за кадр).
## VP8: флора (flora — правила TerraFloraRules, ярус herb) — ещё одна зона (TerraFloraZone) по всему миру: есть ли
##   растение и вид — по поясу точки (высота, уклон, шумы) и водоёмам (пруды), как деревья флоры; на GPU — те же
##   правила (terra_flora.glsl.inc), на ЦП — TerraFloraRules. Ёмкость групп флоры — по доле вида около камеры (оценка
##   правил на ЦП) и по счётчикам (переполнение — доля ×2).

@export var radius := 40.0           ## м — дальше травы нет
@export var cell := 8.0              ## м — сторона клетки (ЦП)
@export var near := 10.0             ## м — полная густота и LOD 0
@export var mid := 22.0              ## м — половина густоты, LOD 1; дальше — четверть, LOD 2
@export var cells_per_frame := 2      ## ЦП: ~4 мс на клетку (8 м, шаг 0.5 м)
@export var cast_shadows := false     ## тень — только от ближних (ЦП: LOD 0; GPU: группы «только тень», shadow_dist)
## VP11 (E14b, сборка Mariner): экземпляры групп «только тень» движок делит по каскадам (каждый каскад — только травы в
## своей рамке; дальние каскады и так их не рисуют — herb_shadow_cascade, но вершинный проход шёл). Нет — не действует.
@export var shadow_cascade_cull := true
@export_range(0.0, 1.0, 0.05) var shade_k := 0.7          ## под кроной трава реже (0 — тень не учитывать)
@export_range(0.0, 1.0, 0.05) var shade_flowers := 0.95   ## цветы в тени — почти нет
## VP4: «Авто» — GPU, если есть RenderingDevice, иначе ЦП; «ЦП» / «GPU» — принудительно (сравнение; GPU без
## RenderingDevice — ЦП).
@export_enum("Авто", "ЦП", "GPU") var mode := 0
@export_group("GPU")
## м — дальний спад густоты: дальше full доля LOD 2 (¼) × (full / d)^falloff (дальняя трава — дёшево до 150 м; до
## full — как клетки ЦП).
@export var full := 60.0
## Дальний спад за full: (full / d)^falloff (1 — ½ к 2·full).
@export_range(0.3, 2.0, 0.05) var falloff := 1.0
## Дальний спад — шире: ширина × спад^−widen (до ×3), высота × спад^−0.4·widen (до ×1.6) — покрытие то же.
@export_range(0.0, 0.8, 0.05) var widen := 0.35
## У края радиуса густота плавно до 0 на этой доле радиуса (без кольца).
@export_range(0.05, 0.5, 0.01) var fade := 0.15
## Густота × (качество).
@export_range(0.05, 1.0, 0.05) var density := 1.0
## Отсечение по пирамиде видимости (выкл — отладка, тесты).
@export var frustum_cull := true
## Предел экземпляров на все группы (память: 96 байт на экземпляр); больше — густота ниже равномерно.
@export var max_instances := 400000
## Отладка: раз в 0.5 с читать счётчики групп с GPU (асинхронно, без остановки) → instances, by_species точные.
@export var readback := false
## VP4.1: м — тень отбрасывают только растения ближе (по горизонтали, во все стороны — тень сзади падает в кадр; по
## высоте — не дальше 2.8 × shadow_dist); граница — с тем же разбросом ±40 % на растение, что у LOD (тень редеет от 0.6
## до 1.4 shadow_dist; = near — ровно полоса LOD 0, как у прежней тени). Дальше тень травинки — тоньше текселя каскада и
## тонет в тени рельефа и деревьев.
@export var shadow_dist := 14.0
## VP4.1: сетка группы «только тень» — LOD (масштаб как у полосы LOD: ×1.15 на ступень), только листва (_shadow_mesh):
## у LOD 1 листва ×1.15² — 0.94–1.0 площади листвы LOD 0 при ×3.5 меньше треугольников (тень та же, что у LOD 0).
@export_range(0, 2) var shadow_lod := 1
## VP4.1: доля растений (ближе shadow_dist), отбрасывающих тень: 1 — все (при shadow_dist ≤ near — ровно видимые LOD 0,
## на тех же местах); ½ — каждое второе (тень заметно светлее: у LOD 1 листвы на растение меньше, чем у двух LOD 0).
@export_range(0.25, 1.0, 0.05) var shadow_density := 1.0
## VP10b: доля лент (травинок) растения, отбрасывающих тень: 1 — все (как в X-Ray), VP10 — ½ (половина лент — по
## зерну места крепления). Всем материалам трав (TerraPlantLab.set_herb_shadow).
@export_range(0.25, 1.0, 0.05) var shadow_blades := 1.0:
	set(v):
		shadow_blades = v
		_herb_shadow_push()
## VP10b: тень травы редеет к кончикам (terra_plant_leaf.gdshader herb_shadow_thin): ниже доли высоты x — все ленты, к
## кончикам — реже с крутизной y (0 — без среза, как в VP10: густой верх трав в карте теней — сплошная «плита», под ней
## всё в тени, над ней — на солнце, граница резкая). Травы-ленты (злаки, осоки).
@export var shadow_thin := TerraPlantLab.HERB_THIN_BLADE:
	set(v):
		shadow_thin = v
		_herb_shadow_push()
## VP10b: то же у прочих трав (широкие листья, вайи папоротников): срез мягче — их листья в карте теней различимы.
@export var shadow_thin_broad := TerraPlantLab.HERB_THIN_BROAD:
	set(v):
		shadow_thin_broad = v
		_herb_shadow_push()
## VP10b: м — тень трав только в каскадах солнца не шире этого радиуса (ближний; группа «только тень» попадает во все 4
## каскада, а тень травинки дальше ближнего не нужна и тоньше текселя): треугольники лент в дальних каскадах — в точку
## (не растеризуются; вершинный проход — тот же). 1e6 — во всех (как в VP10).
@export var shadow_cascade := TerraPlantLab.HERB_CASCADE:
	set(v):
		shadow_cascade = v
		_herb_shadow_push()
## VP4.1: GPU — стебли (кора: трубки Ø ~4 мм, у LOD 2 — 60 % треугольников) только у LOD меньше этого: у LOD 2 (дальше
## ~17–40 м) стебель тоньше десятой доли пикселя (снимки с ним и без — разница 0.0005 на пиксель). 3 — у всех LOD.
@export_range(1, 3) var stems_lod := 2

var forest: TerraForest
## VP8: правила флоры (TerraFloraRules) — травы и цветы ковром по всему миру (зона флоры); null — только окраска зон.
var flora: TerraFloraRules:
	set(v):
		if v == flora:
			return
		flora = v
		_flora_zone = TerraFloraZone.make(v) if v != null else null
		_flora_share = {}
		_flora_c = Vector2(INF, INF)
		_flora_sampler = Callable()
		_zones_sig = ""
var _flora_zone: TerraFloraZone = null
var _flora_share := {}              ## номер вида правил → доля клеток сетки (оценка около камеры, × по переполнению)
var _flora_c := Vector2(INF, INF)   ## где оценены доли (оси леса)
var _flora_sampler := Callable()
## Виды с изменёнными признаками (id → spec), например для предпросмотра; иначе — TerraPlantLab.spec(id).
var spec_override := {}
var _cells := {}                     ## Vector2i → {"band": int, "node": Node3D}
var _meshes := {}                    ## "вид|вариант|lod" → Mesh
var _zones_sig := ""
var _cam_cell := Vector2i(1 << 30, 0)
## Сколько растений сейчас. ЦП — поставлено в клетках. GPU — оценка (окраска × густота × пирамида видимости по
## выборке точек кольца) или, при readback, точное число с GPU (последнее чтение).
var instances := 0
## GPU, readback: растений в группах «только тень» (последнее чтение).
var shadow_instances := 0
## Вид → сколько. ЦП — поставлено с начала (накопительно). GPU — как instances (оценка или последнее чтение).
var by_species := {}
var cells_built := 0                 ## клеток собрано на ЦП (с начала; на GPU — 0)
## Тесты (GPU): кроны [[x, z, r], …] (оси леса) вместо деревьев леса; после смены — invalidate().
var crowns_override: Array = []

# ---------------- GPU (VP4) ----------------
const _GCards := preload("res://addons/terra/core/terra_grass_cards.gd")
## 27.11: виды с "card" — карточками (false — сеткой травинок, как было)
static var cards := true
## 27.11: тень травы до края геометрической травы (стенд; false — до near, как было)
static var shadow_far := false   # 28.11: назад — тень до края геометрии стоила 25 млн треугольников в тенях (37 → 12), пользы на кадрах не подтверждено
const _GEN := preload("res://addons/terra/shaders/terra_grass_gen.glsl")
const _SCATTER := preload("res://addons/terra/shaders/terra_grass_scatter.glsl")
const MOVE_EPS := 0.25               ## м — камера сдвинулась больше — перегенерация
const TURN_EPS := 1.0                ## ° — повернулась больше — перегенерация
const CULL_DEG := 5.0                ## ° — запас пирамиды видимости (больше TURN_EPS)
const CULL_M := 1.0                  ## м — запас по расстоянию (больше MOVE_EPS)
const CROWN_BIN := 8.0               ## м — корзина крон
const CROWN_PAD := 24.0              ## м — запас окна крон (камера ушла дальше — окно заново)
const BIG_AABB := AABB(Vector3(-1.0e5, -1.0e5, -1.0e5), Vector3(2.0e5, 2.0e5, 2.0e5))
const LODS := 4                      ## групп на вариант: LOD 0, 1, 2 и «только тень» (3)
const SHADOW := 3
const AABB_PAD := 1.0                ## м — запас рамки группы по горизонтали (ширина растения)
const AABB_UP := 3.0                 ## м — запас рамки вверх (высота растения с ветром)
const SHADOW_UP := 2.8               ## тень: по высоте от камеры — не дальше SHADOW_UP × shadow_dist
const PARAMS_V4 := 61                ## vec4 униформ прохода (terra_grass_gen.glsl: Params)
const FLORA_EST_MOVE := 60.0         ## м — камера ушла дальше от места оценки долей флоры — оценка заново
const LEAF_SHADERS := ["terra_plant_leaf.gdshader", "terra_plant_needle.gdshader"]   ## тень травы — только эти поверхности
const BARK_SHADERS := ["terra_plant_bark.gdshader"]          ## стебли — у LOD ≥ stems_lod нет

var gpu_runs := 0                    ## перегенераций на GPU (с начала)
## 25.11, readback: растений по LOD (0, 1, 2) и настоящих треугольников по LOD — что видеокарта рисует на самом деле
## (Godot считает indirect по ёмкости групп); без групп «только тень».
var real_by_lod := [0, 0, 0, 0, 0, 0]
var gpu_overflow := 0                ## readback: растений не влезло в ёмкость групп
var _gpu_on := false
var _gpu_failed := false
var _rd: RenderingDevice = null
var _sh_gen := RID()
var _sh_scatter := RID()
var _pl_gen := RID()
var _pl_scatter := RID()
var _sampler := RID()
var _dummy_h := RID()
var _b := {}                         ## имя → RID буфера RD (params, zones, species, chunks, cov, crowns, bins, groups, counts, staging)
var _gen_set := RID()
var _gen_hrid := RID()
var _groups: Array = []              ## [{key, sp, zi, vi, lod, shadow, mesh, mm, inst, cap, base, surfaces, buf, cmd, set}]
var _zinfo: Array = []               ## по зонам: {zone, step, rect, e (ожидаемо растений в кольце), share {вид: доля}}
var _layout_sig := ""
var _dens_k := 1.0                   ## густота × (предел max_instances)
var _last_cam := Transform3D()
var _last_proj := Vector4.ZERO
var _hsig := ""
var _regen := true
var _crowns_dirty := true
var _crown_c := Vector2(INF, INF)
var _est_t := 0
var _rb_t := 0


func _process(_dt: float) -> void:
	TerraTime.tick()
	if forest == null or not is_inside_tree():
		return
	var zs := carpet_zones()
	var sig := _signature(zs)
	var want_gpu := _want_gpu()
	if want_gpu != _gpu_on:
		clear()
		_gpu_on = want_gpu
	if sig != _zones_sig:
		_zones_sig = sig
		if _gpu_on:
			_layout_sig = ""          # группы — заново (одинаковые переиспользуются)
		else:
			clear()
	if zs.is_empty():
		if _gpu_on and not _groups.is_empty():
			clear()
		return
	var cam := _camera()
	if cam == null:
		return
	if _gpu_on:
		_gpu_update(cam, zs)
	else:
		update_around(forest.to_local(cam.global_position), zs)


## VP10b: тень трав (доля лент, срез к кончикам) — материалам трав (TerraPlantLab: всем, и созданным позже).
func _herb_shadow_push() -> void:
	TerraPlantLab.set_herb_shadow(shadow_blades, shadow_thin, shadow_thin_broad, shadow_cascade)


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_ENTER_TREE:
			set_notify_transform(true)
			_herb_shadow_push()
		NOTIFICATION_EXIT_TREE:
			if _gpu_on or not _groups.is_empty():
				clear()
		NOTIFICATION_PREDELETE:
			_gpu_free_groups()
			_gpu_free_rd()
		NOTIFICATION_VISIBILITY_CHANGED:
			var v := is_visible_in_tree()
			for g in _groups:
				if (g["inst"] as RID).is_valid():
					RenderingServer.instance_set_visible(g["inst"], v)
			_regen = true
		NOTIFICATION_TRANSFORM_CHANGED:
			for g in _groups:
				if (g["inst"] as RID).is_valid():
					RenderingServer.instance_set_transform(g["inst"], global_transform)


## Путь GPU сейчас (иначе — клетки ЦП).
func gpu_active() -> bool:
	return _gpu_on


func _want_gpu() -> bool:
	if mode == 1 or _gpu_failed:
		return false
	return RenderingServer.get_rendering_device() != null


func carpet_zones() -> Array:
	var out := []
	if forest == null:
		return out
	for z in forest.zone_nodes():
		if bool(z.param("carpet")) and not z.is_empty():
			out.append(z)
	if _flora_zone != null:
		out.append(_flora_zone)
	return out


func _signature(zs: Array) -> String:
	var s := ""
	for z in zs:
		var tz: TerraPlantZone = z
		s += "%d:%s:%s:%s;" % [tz.get_instance_id(), var_to_str(tz.data).md5_text(), str(tz.raster.size()), str(tz.transform)]
	if flora != null:
		s += flora.signature()
	return s.md5_text()


func _camera() -> Camera3D:
	if Engine.is_editor_hint():
		var ei = Engine.get_singleton(&"EditorInterface")
		if ei != null:
			var vp: SubViewport = ei.get_editor_viewport_3d(0)
			if vp != null and vp.get_camera_3d() != null:
				return vp.get_camera_3d()
	return get_viewport().get_camera_3d() if get_viewport() != null else null


## Время года и ветер леса — всем клеткам / группам (цветение, листва, качание).
func apply_state() -> void:
	if forest == null:
		return
	for k in _cells:
		var n: Node = _cells[k]["node"]
		if is_instance_valid(n):
			for mi in n.get_children():
				TerraPlant.set_instance_state(mi, {"season": forest.season, "wind": forest.wind})
	for g in _groups:
		if (g["inst"] as RID).is_valid():
			_set_state(g["inst"])


## Как TerraPlant.set_instance_state для RS-экземпляра группы: рост 1, время года, ветер (направление (1, 0), порывы 0.4).
func _set_state(inst: RID) -> void:
	RenderingServer.instance_geometry_set_shader_parameter(inst, &"plant_state", Vector4(1.0, forest.season, 0.0, 0.0))
	RenderingServer.instance_geometry_set_shader_parameter(inst, &"plant_wind", Vector4(1.0, 0.0, forest.wind, 0.4))


func clear() -> void:
	for k in _cells:
		var n: Node = _cells[k]["node"]
		if is_instance_valid(n):
			n.queue_free()
	_cells.clear()
	instances = 0
	_cam_cell = Vector2i(1 << 30, 0)
	_gpu_free_groups()
	_layout_sig = ""
	_regen = true


## Клетки вокруг точки p (оси леса): нужные — построить / перестроить при смене полосы, лишние — убрать (ЦП).
func update_around(p: Vector3, zs: Array, budget := -1) -> void:
	var cc := Vector2i(floori(p.x / cell), floori(p.z / cell))
	var rc := ceili(radius / cell)
	var want := {}
	var todo := []
	for dz in range(-rc, rc + 1):
		for dx in range(-rc, rc + 1):
			var k := Vector2i(cc.x + dx, cc.y + dz)
			var ctr := Vector2((k.x + 0.5) * cell, (k.y + 0.5) * cell)
			var d := ctr.distance_to(Vector2(p.x, p.z)) - cell * 0.71
			if d > radius:
				continue
			var band := 0 if d < near else (1 if d < mid else 2)
			want[k] = band
			if not _cells.has(k) or int(_cells[k]["band"]) != band:
				todo.append([d, k, band])
	for k in _cells.keys():
		if not want.has(k):
			var n: Node = _cells[k]["node"]
			instances -= int(_cells[k].get("count", 0))
			if is_instance_valid(n):
				n.queue_free()
			_cells.erase(k)
	todo.sort_custom(func(a, b): return a[0] < b[0])
	var n_build := cells_per_frame if budget < 0 else budget
	for i in mini(n_build if n_build > 0 else todo.size(), todo.size()):
		_build_cell(todo[i][1], todo[i][2], zs)


func _mesh(sp_id: String, zd: TerraPlantZone, vi: int, lod: int) -> Mesh:
	var key := "%s|%d|%d|%d" % [sp_id, zd.get_instance_id(), vi, lod]
	if _meshes.has(key):
		return _meshes[key]
	var sp: Dictionary = spec_override[sp_id] if spec_override.has(sp_id) else TerraPlantLab.spec(sp_id)
	# 27.11: дёрн карточками (вид с "card" в plants.json): кустик — скрещённые плоскости, травинки рисует шейдер
	if cards and _GCards.wanted(sp):
		var cm: Mesh = _GCards.build(sp, 11 + vi * 97 + int(zd.param("seed")), lod)
		_meshes[key] = cm
		return cm
	var ar: Array = zd.param("age")
	var vr: Array = zd.param("vitality")
	var h := TerraForest._h(vi, sp_id.hash(), int(zd.param("seed")))
	var age := lerpf(float(ar[0]), float(ar[1]), float(h % 1000) / 999.0)
	var vit := lerpf(float(vr[0]), float(vr[1]), float((h / 1000) % 1000) / 999.0)
	var r := TerraPlantLab.make(sp, age, vit, 11 + vi * 97 + int(zd.param("seed")), lod)
	var m: Mesh = r.get("mesh")
	TerraEngine.strip_fringe(m, lod, true)        # 25.11: кайма листвы — только у ближней полосы
	_meshes[key] = m
	return m


## VP4.1: сетка группы «только тень» — только листва (травинки): стебли (кора, Ø ~4 мм) и метёлки (цветы) в тени —
## тоньше текселя каскада (4 см на «Ультра»), а треугольников у них больше половины. Нет листвы — сетка как есть.
func _shadow_mesh(sp_id: String, zd: TerraPlantZone, vi: int, lod: int) -> Mesh:
	return _mesh_part(sp_id, zd, vi, lod, true)


## VP4.1: сетка дальнего LOD без стеблей (кора) — для LOD ≥ stems_lod.
func _bare_mesh(sp_id: String, zd: TerraPlantZone, vi: int, lod: int) -> Mesh:
	return _mesh_part(sp_id, zd, vi, lod, false)


## Часть поверхностей сетки вида (кэш): leaves — только листва (LEAF_SHADERS), иначе — всё, кроме коры (BARK_SHADERS).
## Не осталось ничего или осталось всё — сетка как есть.
func _mesh_part(sp_id: String, zd: TerraPlantZone, vi: int, lod: int, leaves: bool) -> Mesh:
	var key := "%s|%d|%d|%d|%s" % [sp_id, zd.get_instance_id(), vi, lod, "s" if leaves else "b"]
	if _meshes.has(key):
		return _meshes[key]
	var m := _mesh(sp_id, zd, vi, lod)
	var out := m
	var surfs = m.get("_surfaces") if m is ArrayMesh else null
	if surfs is Array and (surfs as Array).size() == m.get_surface_count():
		var keep := []
		for i in m.get_surface_count():
			var mat := m.surface_get_material(i) as ShaderMaterial
			var f := TerraEngine.shader_file(mat.shader) if mat != null else ""     # VP11: вариант E16 — по исходному
			var take: bool = (f in LEAF_SHADERS) if leaves else not (f in BARK_SHADERS)
			if take:
				keep.append(surfs[i])
		if not keep.is_empty() and keep.size() < m.get_surface_count():
			var am := ArrayMesh.new()
			am.set("_surfaces", keep)
			out = am
	_meshes[key] = out
	return out


## Деревья (узлы TerraPlant леса), чьи кроны над клеткой: [[x, z, r], …] (оси леса).
func _trees_near(rect: Rect2) -> Array:
	var out := []
	if forest == null or shade_k <= 0.0:
		return out
	for pl in forest.plants():
		var tp: TerraPlant = pl
		if not is_instance_valid(tp) or not tp.is_inside_tree():
			continue
		if tp.has_meta(&"grass_skip"):
			continue
		var p := forest.to_local(tp.global_position)
		var r := tp.crown_radius() * tp.scale.x
		if r < 0.3:
			continue
		if rect.grow(r).has_point(Vector2(p.x, p.z)):
			out.append([p.x, p.z, r])
	return out


## Тень в точке: 0 — открыто, 1 — у ствола под густой кроной.
func _shade_at(trees: Array, x: float, z: float) -> float:
	var sh := 0.0
	for e in trees:
		var d := Vector2(x - float(e[0]), z - float(e[1])).length() / float(e[2])
		if d < 1.0:
			sh = maxf(sh, 1.0 - d * d)
	return sh


static var _spec_cache := {}


## Насколько тень крон прореживает вид: shade_k (цветы — shade_flowers) × «shade» вида (VP9: теневыносливые травы
## леса — кислица, мох, папоротники, ландыш, ветреница — 0…0.2: под пологом не редеют; нет — 1).
func _shade_sens(sp_id: String) -> float:
	var k := shade_flowers if _is_flower(sp_id) else shade_k
	return k * clampf(float(_spec(sp_id).get("shade", 1.0)), 0.0, 1.0)


func _is_flower(sp_id: String) -> bool:
	return str(_spec(sp_id).get("group", "")) == "flowers"


func _height(sp_id: String) -> float:
	return float((_spec(sp_id).get("growth", {}) as Dictionary).get("height", 0.5))


func _spec(sp_id: String) -> Dictionary:
	if spec_override.has(sp_id):
		return spec_override[sp_id]
	if not _spec_cache.has(sp_id):
		_spec_cache[sp_id] = TerraPlantLab.spec(sp_id)
	return _spec_cache[sp_id]


## Деревья в прямоугольнике (оси леса) достроились / изменились — клетки травы там перестроить (тень); на GPU — кроны
## заново и перегенерация.
func invalidate(rect: Rect2) -> void:
	_crowns_dirty = true
	for k in _cells.keys():
		var r := Rect2(k.x * cell, k.y * cell, cell, cell)
		if r.intersects(rect):
			var n: Node = _cells[k]["node"]
			instances -= int(_cells[k].get("count", 0))
			if is_instance_valid(n):
				n.queue_free()
			_cells.erase(k)


func _build_cell(k: Vector2i, band: int, zs: Array) -> void:
	cells_built += 1
	if _cells.has(k):
		var old: Node = _cells[k]["node"]
		instances -= int(_cells[k].get("count", 0))
		if is_instance_valid(old):
			old.queue_free()
	var node := Node3D.new()
	node.name = "g_%d_%d" % [k.x, k.y]
	add_child(node, false, Node.INTERNAL_MODE_BACK)
	var count := 0
	var t := forest.terrain()
	var oy := float(t.local_to_world(Vector3.ZERO)[1]) if t != null else 0.0
	var keep: float = [1.0, 0.5, 0.25][band]
	var lod: int = band
	var groups := {}           ## "вид|вариант" → [вид, вариант, зона, [Transform3D…]]
	var rect := Rect2(k.x * cell, k.y * cell, cell, cell)
	var shade := _trees_near(rect)
	for z in zs:
		var tz: TerraPlantZone = z
		if not tz.bounds_forest().intersects(rect):
			continue
		var sp_list: Array = tz.param("species")
		if sp_list.is_empty():
			continue
		var wsum := 0.0
		for e in sp_list:
			wsum += maxf(0.0, float(e.get("p", 1.0)))
		var step := maxf(0.08, float(tz.param("min_dist")))
		var nvar := clampi(int(tz.param("variants")), 1, 3)
		var seed := int(tz.param("seed"))
		if tz is TerraFloraZone:
			_flora_cell(tz, rect, step, nvar, seed, keep, band, t, oy, groups)
			continue
		var n0 := floori(rect.position.x / step)
		var m0 := floori(rect.position.y / step)
		var n1 := ceili(rect.end.x / step)
		var m1 := ceili(rect.end.y / step)
		for gz in range(m0, m1):
			for gx in range(n0, n1):
				var hh := TerraForest._h(gx, gz, seed)
				if float(hh % 1009) / 1008.0 > keep:
					continue
				var fx := (gx + float((hh >> 3) % 997) / 996.0) * step
				var fz := (gz + float((hh >> 13) % 991) / 990.0) * step
				if fx < rect.position.x or fx >= rect.end.x or fz < rect.position.y or fz >= rect.end.y:
					continue
				if not tz.covers(fx, fz):
					continue
				# вид — по долям состава (остаток до 1 — пусто: поляна)
				var pick := float((hh >> 7) % 1000) / 999.0 * maxf(1.0, wsum)
				var sp_id := ""
				for e in sp_list:
					pick -= maxf(0.0, float(e.get("p", 1.0)))
					if pick <= 0.0:
						sp_id = str(e.get("id", ""))
						break
				if sp_id == "":
					continue
				# FL5: тень деревьев — под кроной трава реже (цветы — ещё реже: любят свет)
				if not shade.is_empty():
					var sh := _shade_at(shade, fx, fz)
					if sh > 0.0 and float((hh >> 19) % 997) / 996.0 < sh * _shade_sens(sp_id):
						continue
				var y := 0.0
				var hmax := INF
				if t != null and t.world != null:
					var g := t.local_to_world(Vector3(fx, 0.0, fz))
					var hv := float(t.world.height_at(g[0], g[2], 0, -1, false))
					if is_nan(hv):
						continue
					# FL9: вода — по месту обитания вида (трава не растёт под водой, кувшинка — на поверхности)
					var hp := TerraForest.habitat_place(TerraForest.habitat(sp_id), hv, t.water_level_at(g[0], g[2]))     # WT1: по месту
					if is_nan(hp.x):
						continue
					y = hp.x - oy
					hmax = hp.y
				var vi := (hh >> 17) % nvar
				var gk := "%s|%d|%d" % [sp_id, tz.get_instance_id(), vi]
				if not groups.has(gk):
					groups[gk] = [sp_id, vi, tz, []]
				var rot := float((hh >> 5) % 628) / 100.0
				var sc := 0.8 + 0.4 * float((hh >> 11) % 100) / 99.0
				if band > 0:
					sc *= 1.0 + 0.15 * band      # реже — чуть крупнее (то же покрытие)
				if hmax < INF:
					sc = minf(sc, hmax / maxf(0.05, _height(sp_id)))   # под водой — не выше поверхности
				(groups[gk][3] as Array).append(Transform3D(Basis(Vector3.UP, rot).scaled(Vector3.ONE * sc), Vector3(fx, y, fz)))
	for gk in groups:
		var g: Array = groups[gk]
		var xfs: Array = g[3]
		var mesh := _mesh(g[0], g[2], g[1], lod)
		if mesh == null or xfs.is_empty():
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh
		mm.instance_count = xfs.size()
		for i in xfs.size():
			mm.set_instance_transform(i, xfs[i])
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadows and band == 0 \
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		TerraPlant.set_instance_state(mi, {"season": forest.season, "wind": forest.wind})
		node.add_child(mi)
		count += xfs.size()
		by_species[g[0]] = int(by_species.get(g[0], 0)) + xfs.size()
	_cells[k] = {"band": band, "node": node, "count": count}
	instances += count


## VP8: точки клетки ЦП по правилам флоры — та же сетка и хеш, что у травы на GPU (сдвиг в клетке, ранг для LOD), вид —
## TerraFloraRules.herb_at (пояс, водоёмы), место обитания — по воде моря или пруда.
func _flora_cell(tz: TerraFloraZone, rect: Rect2, step: float, nvar: int, seed: int, keep: float, band: int,
		t: TerraTerrain, oy: float, groups: Dictionary) -> void:
	var r := tz.rules
	var smp := _flora_sample_fn()
	if r == null or not smp.is_valid() or t == null or t.world == null:
		return
	var jt := clampf(float(r.jitters[TerraFloraRules.HERB]), 0.0, 1.0)     # VP9: как terra_grass_gen.glsl
	var j0 := 0.5 * (1.0 - jt)
	for gz in range(floori(rect.position.y / step), ceili(rect.end.y / step)):
		for gx in range(floori(rect.position.x / step), ceili(rect.end.x / step)):
			var h0 := TerraFloraRules.cell_hash(gx, gz, seed)
			if TerraFloraRules.u01(h0) >= keep:
				continue
			var fx := (gx + j0 + jt * TerraFloraRules.u01(TerraFloraRules.hh(h0 ^ 0xa511e9b3))) * step
			var fz := (gz + j0 + jt * TerraFloraRules.u01(TerraFloraRules.hh(h0 ^ 0x63d83595))) * step
			if fx < rect.position.x or fx >= rect.end.x or fz < rect.position.y or fz >= rect.end.y:
				continue
			var g := t.local_to_world(Vector3(fx, 0.0, fz))
			var gv := float(t.world.height_at(g[0], g[2], 0, -1, false))
			if is_nan(gv):
				continue
			var hg: Vector3 = smp.call(g[0], g[2])
			var depth := r.water_depth(g[0], g[2], gv)
			var si := r.herb_at(g[0], g[2], hg, h0, depth)
			if si < 0:
				continue
			var sp_id: String = r.species[si]["id"]
			# вода: пруд (глубина по его уровню) или море
			var wl := t.water_level_at(g[0], g[2]) if depth < -1.0e8 else gv + depth     # WT1: местная вода (озеро, река)
			var hp := TerraForest.habitat_place(TerraForest.habitat(sp_id), gv, wl)
			if is_nan(hp.x):
				continue
			var vi := TerraFloraRules.hh(h0 + 0x2545f491) % nvar
			var gk := "%s|%d|%d" % [sp_id, tz.get_instance_id(), vi]
			if not groups.has(gk):
				groups[gk] = [sp_id, vi, tz, []]
			var rot := TerraFloraRules.u01(TerraFloraRules.hh(h0 + 0x165667b1)) * TAU
			var sc := (0.8 + 0.4 * TerraFloraRules.u01(TerraFloraRules.hh(h0 + 0x7f4a7c15))) * (1.0 + 0.15 * band)
			if hp.y < INF:
				sc = minf(sc, hp.y / maxf(0.05, _height(sp_id)))
			(groups[gk][3] as Array).append(Transform3D(Basis(Vector3.UP, rot).scaled(Vector3.ONE * sc),
				Vector3(fx, hp.x - oy, fz)))


# ======================= GPU (VP4) =======================

func _gpu_update(cam: Camera3D, zs: Array) -> void:
	if not _gpu_init():
		return
	if _flora_zone != null:
		_flora_estimate(forest.to_local(cam.global_position))
	var lsig := "%s|%.2f|%.2f|%.2f|%.2f|%.3f|%.3f|%.3f|%d|%s|%d|%.2f|%d|%s" % [_zones_sig, radius, near, mid, full, falloff,
		fade, density, max_instances, cast_shadows, spec_override.size(), shadow_dist + shadow_density * 1000.0,
		shadow_lod * 10 + stems_lod, _flora_sig]
	if lsig != _layout_sig:
		_layout_sig = lsig
		_gpu_layout(zs)
		_regen = true
	if _groups.is_empty() or not is_visible_in_tree():
		return
	var t := forest.terrain()
	var gh: TerraGpuHeights = null
	var hrid := RID()
	if t != null and t.world != null:
		if t.renderer == null or t.renderer.gpu == null or not t.renderer.gpu.use_rd:
			return                     # высоты на GPU ещё не готовы
		gh = t.renderer.gpu
		hrid = (gh.get_texture() as Texture2DArrayRD).texture_rd_rid
	var org: TerraOrigin = t.origin if t != null else null
	var ox := org.origin_x if org else 0.0
	var oy := org.origin_y if org else 0.0
	var oz := org.origin_z if org else 0.0
	var hs := "%d|%d|%.3f|%.3f|%.3f|%.3f" % [hrid.get_id(), gh.blits if gh else -1, ox, oy, oz,
		t.water_level if t != null else -100000.0]
	if hs != _hsig:
		_hsig = hs
		_regen = true
	var inv := forest.global_transform.affine_inverse()
	var cxf := inv * cam.global_transform
	var cp := Vector2(cxf.origin.x, cxf.origin.z)
	if _crowns_dirty or cp.distance_to(_crown_c) > CROWN_PAD * 0.5:
		_gpu_crowns(cp)
		_regen = true
	var vs := cam.get_viewport().get_visible_rect().size if cam.get_viewport() else Vector2(16, 9)
	var proj := Vector4(cam.fov, vs.x / maxf(1.0, vs.y), float(cam.projection), float(cam.keep_aspect))
	var moved := cxf.origin.distance_to(_last_cam.origin) > MOVE_EPS \
		or rad_to_deg((-cxf.basis.z).angle_to(-_last_cam.basis.z)) > TURN_EPS \
		or rad_to_deg(cxf.basis.x.angle_to(_last_cam.basis.x)) > TURN_EPS or proj != _last_proj
	if not (moved or _regen):
		return
	_last_cam = cxf
	_last_proj = proj
	_regen = false
	_gpu_run(cam, cxf, gh, hrid, ox, oy, oz, t.water_level if t != null else -100000.0)


## Шейдеры, сэмплер, пустая текстура высот (один раз). false — GPU недоступен (тогда ЦП).
func _gpu_init() -> bool:
	if _rd != null:
		return true
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		_gpu_failed = true
		return false
	var ok := [true]
	RenderingServer.call_on_render_thread(_rt_init.bind(ok))
	RenderingServer.force_sync()
	if not ok[0]:
		push_warning("TerraGrass: compute-шейдеры травы не собрались — клетки на ЦП")
		_gpu_failed = true
		_rd = null
		return false
	return true


func _rt_init(ok: Array) -> void:
	var sg: RDShaderSPIRV = _GEN.get_spirv()
	var ss: RDShaderSPIRV = _SCATTER.get_spirv()
	if sg.compile_error_compute != "" or ss.compile_error_compute != "":
		push_error("terra_grass: %s %s" % [sg.compile_error_compute, ss.compile_error_compute])
		ok[0] = false
		return
	_sh_gen = _rd.shader_create_from_spirv(sg, "terra_grass_gen")
	_sh_scatter = _rd.shader_create_from_spirv(ss, "terra_grass_scatter")
	if not _sh_gen.is_valid() or not _sh_scatter.is_valid():
		ok[0] = false
		return
	_pl_gen = _rd.compute_pipeline_create(_sh_gen)
	_pl_scatter = _rd.compute_pipeline_create(_sh_scatter)
	_sampler = _rd.sampler_create(RDSamplerState.new())
	var fmt := RDTextureFormat.new()
	fmt.format = RenderingDevice.DATA_FORMAT_R32_SFLOAT
	fmt.width = 1
	fmt.height = 1
	fmt.array_layers = 1
	fmt.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
	fmt.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	_dummy_h = _rd.texture_create(fmt, RDTextureView.new(), [PackedFloat32Array([0.0]).to_byte_array()])
	for k in ["params", "crowns", "bins"]:
		_b[k] = RID()


func _gpu_free_rd() -> void:
	if _rd == null:
		return
	var rids := []
	for k in _b:
		rids.append(_b[k])
	# наборы униформ уходят сами вместе с буферами; конвейеры — с шейдерами
	rids.append_array([_sh_gen, _sh_scatter, _sampler, _dummy_h])
	_b.clear()
	_gen_set = RID()
	_rt_scat = []
	RenderingServer.call_on_render_thread(TerraGrass._rt_free.bind(_rd, rids))
	_rd = null


static func _rt_free(rd: RenderingDevice, rids: Array) -> void:
	for r in rids:
		if (r as RID).is_valid():
			rd.free_rid(r)


## Группы: зона × вид × вариант × (LOD 0, 1, 2, «только тень») → indirect MultiMesh (RS) + экземпляр; ёмкость — по
## ожидаемому числу в полосе LOD всего кольца (без пирамиды видимости, окраска сплошная) × 1.2 + 64 (тень — круг
## shadow_dist; без теней — 0). Одинаковые с прошлого раза (ключ, ёмкость, сетка) — переиспользуются. Таблицы зон,
## видов, окраски — в буферы RD.
func _gpu_layout(zs: Array) -> void:
	var old := {}
	for g in _groups:
		old[g["key"]] = g
	_groups = []
	_zinfo = []
	var zones_b := PackedFloat32Array()
	var zones_i := []                 ## по зоне — ivec4 ×3 (собираются в байты ниже)
	var species_b := PackedByteArray()
	var chunks := PackedInt32Array()
	var cov := PackedByteArray()
	var R := radius
	# ожидаемо (на м² при густоте 1) по полосам LOD с разбросом границы: [0, 1.4·near], [0.6·near, 1.4·mid], [0.6·mid, R]
	var band_e := [_ring_e(0.0, minf(R, near * 1.4), 0), _ring_e(minf(R, near * 0.6), minf(R, mid * 1.4), 1),
		_ring_e(minf(R, mid * 0.6), R, 2), _shadow_e() if cast_shadows else 0.0]
	var total := 0.0
	for zi in zs.size():
		var tz: TerraPlantZone = zs[zi]
		var sp_list: Array = tz.param("species")
		var step := maxf(0.08, float(tz.param("min_dist")))
		var wsum := 0.0
		for e in sp_list:
			wsum += maxf(0.0, float(e.get("p", 1.0)))
		var dens := 1.0 / (step * step)
		for si in sp_list.size():
			var e: Dictionary = sp_list[si]
			var share := _share(tz, si, maxf(0.0, float(e.get("p", 1.0))) / maxf(1.0, wsum))
			total += dens * share * _ring_e(0.0, R)
	_dens_k = clampf(float(max_instances) / maxf(1.0, total * 1.2), 0.0, 1.0) * density
	var gbase := 0
	var sbase := 0
	var scat := []
	for zi in zs.size():
		var tz: TerraPlantZone = zs[zi]
		var sp_list: Array = tz.param("species")
		var step := maxf(0.08, float(tz.param("min_dist")))
		var nvar := clampi(int(tz.param("variants")), 1, 3)
		var seed := int(tz.param("seed"))
		var wsum := 0.0
		for e in sp_list:
			wsum += maxf(0.0, float(e.get("p", 1.0)))
		var dens := _dens_k / (step * step)
		var info := {"zone": tz, "step": step, "e": 0.0, "share": {}}
		var fl := tz is TerraFloraZone
		# окраска: куски 32×32 (байт на клетку 2 м) как есть, таблица кусков по прямоугольнику границ (флора — нет)
		var bl := tz.bounds_local() if not fl else Rect2()
		var cm := TerraPlantZone.CELL * TerraPlantZone.CHUNK
		var c0 := Vector2i(roundi(bl.position.x / cm), roundi(bl.position.y / cm))
		var nwc := maxi(1, roundi(bl.size.x / cm))
		var nhc := maxi(1, roundi(bl.size.y / cm))
		var ch0 := chunks.size()
		var tbl := PackedInt32Array()
		tbl.resize(nwc * nhc)
		tbl.fill(-1)
		for k in tz.raster:
			var c := TerraPlantZone.kparse(k) - c0
			if c.x < 0 or c.y < 0 or c.x >= nwc or c.y >= nhc:
				continue
			var a: PackedByteArray = tz.raster[k]
			if a.size() != TerraPlantZone.CHUNK * TerraPlantZone.CHUNK:
				continue
			tbl[c.y * nwc + c.x] = cov.size() / 1024
			cov.append_array(a)
		chunks.append_array(tbl)
		var ix: Transform3D = tz._xf.affine_inverse()
		zones_b.append_array([ix.basis.x.x, ix.basis.z.x, ix.basis.x.z, ix.basis.z.z, ix.origin.x, ix.origin.z, step,
			maxf(1.0, wsum)])
		var sp0 := species_b.size() / 32
		var nsp := 0
		var esum := 0.0
		for si in sp_list.size():
			var e: Dictionary = sp_list[si]
			var sp_id := str(e.get("id", ""))
			var p := maxf(0.0, float(e.get("p", 1.0)))
			var spec := _spec(sp_id) if sp_id != "" else {}
			var hab: int = {"land": 0, "shore": 1, "submerged": 2, "float": 3}.get(TerraForest.habitat(sp_id) \
				if not spec.is_empty() else "land", 0)
			var share := _share(tz, si, p / maxf(1.0, wsum))
			esum += share
			var first := -1
			if p > 0.0 and not spec.is_empty():
				first = gbase
				for vi in nvar:
					for slot in LODS:
						var shadow := slot == SHADOW
						var lod := shadow_lod if shadow else slot
						var mesh := _shadow_mesh(sp_id, tz, vi, lod) if shadow else (_bare_mesh(sp_id, tz, vi, lod) \
							if lod >= stems_lod else _mesh(sp_id, tz, vi, lod))
						var cap := 0
						if mesh != null and mesh.get_surface_count() > 0 and float(band_e[slot]) > 0.0:
							cap = int(dens * share / float(nvar) * float(band_e[slot]) * 1.2) + 64
						var key := "%d|%s|%d|%d|%d|%d" % [tz.get_instance_id(), sp_id, vi, slot, cap, mesh.get_instance_id() if mesh else 0]
						var g: Dictionary = old.get(key, {})
						old.erase(key)
						if g.is_empty():
							g = {"key": key, "mm": RID(), "inst": RID(), "set": RID()}
							if cap > 0:
								_gpu_make_group(g, mesh, cap)
						g["sp"] = sp_id
						g["zi"] = zi
						g["vi"] = vi
						g["lod"] = lod
						g["shadow"] = shadow
						g["mesh"] = mesh
						g["cap"] = cap if (g["mm"] as RID).is_valid() else 0
						g["base"] = sbase
						g["gi"] = gbase
						sbase += int(g["cap"])
						gbase += 1
						if (g["inst"] as RID).is_valid():
							# видимые — без тени; тень — группы «только тень» (ближе shadow_dist, проще)
							RenderingServer.instance_geometry_set_cast_shadows_setting(g["inst"],
								RenderingServer.SHADOW_CASTING_SETTING_SHADOWS_ONLY if shadow \
								else RenderingServer.SHADOW_CASTING_SETTING_OFF)
							TerraEngine.set_indirect_shadow_culling(g["mm"], shadow and shadow_cascade_cull)   # VP11 (E14b)
							_set_state(g["inst"])
						_groups.append(g)
				info["share"][sp_id] = float(info["share"].get(sp_id, 0.0)) + share
			var sb := PackedByteArray()
			sb.resize(32)
			sb.encode_float(0, p)
			sb.encode_float(4, _height(sp_id) if not spec.is_empty() else 0.5)
			sb.encode_float(8, _shade_sens(sp_id))
			sb.encode_s32(16, hab)
			sb.encode_s32(20, first)
			species_b.append_array(sb)
			nsp += 1
		info["e"] = dens * _ring_e(0.0, R) * (minf(1.0, wsum) if not fl else esum)
		_zinfo.append(info)
		zones_i.append(PackedInt32Array([c0.x, c0.y, nwc, nhc, ch0, nsp, nvar, seed, sp0, 1 if fl else 0, 0, 0]))
	for g in old.values():
		_gpu_free_group(g)
	# зоны: 2 × vec4 + 3 × ivec4 = 80 байт
	var zb := PackedByteArray()
	for zi in zs.size():
		var fb := zones_b.slice(zi * 8, zi * 8 + 8).to_byte_array()
		zb.append_array(fb)
		zb.append_array((zones_i[zi] as PackedInt32Array).to_byte_array())
	var gb := PackedInt32Array()
	for g in _groups:
		gb.append_array([int(g["base"]), int(g["cap"]), 0, 0])
		if int(g["cap"]) > 0:
			scat.append(g)
	var data := {"zones": zb, "species": species_b, "chunks": chunks.to_byte_array(), "cov": cov,
		"groups": gb.to_byte_array(), "ngroups": _groups.size(), "staging": maxi(1, sbase),
		"rules": flora.pack().to_byte_array() if flora != null else PackedFloat32Array([0, 0, 0, 0]).to_byte_array()}
	RenderingServer.call_on_render_thread(_rt_layout.bind(data, scat))


func _gpu_make_group(g: Dictionary, mesh: Mesh, cap: int) -> void:
	var mm := RenderingServer.multimesh_create()
	# сначала размер (indirect), потом сетка: буфер команд создаётся при задании сетки
	RenderingServer.multimesh_allocate_data(mm, cap, RenderingServer.MULTIMESH_TRANSFORM_3D, false, false, true)
	RenderingServer.multimesh_set_mesh(mm, mesh.get_rid())
	RenderingServer.multimesh_set_custom_aabb(mm, BIG_AABB)
	var inst := RenderingServer.instance_create2(mm, get_world_3d().scenario)
	RenderingServer.instance_set_custom_aabb(inst, BIG_AABB)
	RenderingServer.instance_set_transform(inst, global_transform)
	RenderingServer.instance_set_visible(inst, is_visible_in_tree())
	g["mm"] = mm
	g["inst"] = inst
	g["buf"] = RenderingServer.multimesh_get_buffer_rd_rid(mm)
	g["cmd"] = RenderingServer.multimesh_get_command_buffer_rd_rid(mm)
	g["surfaces"] = mesh.get_surface_count()
	g["set"] = RID()


func _gpu_free_group(g: Dictionary) -> void:
	if (g.get("inst", RID()) as RID).is_valid():
		RenderingServer.free_rid(g["inst"])
	if (g.get("mm", RID()) as RID).is_valid():
		RenderingServer.free_rid(g["mm"])      # буфер экземпляров и наборы униформ на нём уходят вместе с ним
		# Godot 4.7.2: буфер команд indirect MultiMesh при освобождении не освобождается (_multimesh_allocate_data
		# обнуляет command_buffer без free_rid) — освобождаем сами, после MultiMesh; сборка Mariner (E9) освобождает
		# его сама (иначе — «Attempted to free invalid ID» на каждую группу)
		var cmd: RID = g.get("cmd", RID())
		if cmd.is_valid() and _rd != null and not OS.has_feature("mariner"):
			RenderingServer.call_on_render_thread(TerraGrass._rt_free.bind(_rd, [cmd]))
	g["inst"] = RID()
	g["mm"] = RID()
	g["set"] = RID()


func _gpu_free_groups() -> void:
	for g in _groups:
		_gpu_free_group(g)
	_groups = []
	_zinfo = []
	by_species = {} if _gpu_on else by_species


## ∫ доля(d) · 2πd dd на [d0, d1] (м²; доля — как в шейдере); lod ≥ 0 — доля этого LOD (полоса с разбросом).
func _ring_e(d0: float, d1: float, lod := -1) -> float:
	if d1 <= d0:
		return 0.0
	var n := 48
	var s := 0.0
	var h := (d1 - d0) / n
	for i in n:
		var d := d0 + (i + 0.5) * h
		s += _keep(d, lod) * TAU * d * h
	return s


## Доля точек на расстоянии d (по горизонтали): LOD (без разброса границы ±40 %, или заданный) × дальний спад × край
## радиуса.
func _keep(d: float, lod := -1) -> float:
	var l := lod if lod >= 0 else (0 if d < near else (1 if d < mid else 2))
	var k: float = [1.0, 0.5, 0.25][l] * (1.0 if d <= full else pow(full / d, falloff))
	return k * (1.0 - smoothstep(radius * (1.0 - fade), radius, d))


## Ожидаемо растений «только тень» (на м² при густоте 1): круг shadow_dist с разбросом границы ±40 % (доля растений
## на расстоянии d — (1.4 − d / sd) / 0.8 в [0, 1]) × shadow_density.
func _shadow_e() -> float:
	var sd := minf(shadow_dist, radius)
	if sd <= 0.0:
		return 0.0
	var n := 48
	var s := 0.0
	var h := sd * 1.4 / n
	for i in n:
		var d := (i + 0.5) * h
		s += shadow_density * clampf((1.4 - d / sd) / 0.8, 0.0, 1.0) * TAU * d * h
	return s


## Кроны деревьев (узлы TerraPlant) в окне вокруг камеры — список и корзины по CROWN_BIN м (оси леса).
func _gpu_crowns(cp: Vector2) -> void:
	_crowns_dirty = false
	var half := radius + CROWN_PAD
	var x0 := snappedf(cp.x - half, CROWN_BIN)
	var z0 := snappedf(cp.y - half, CROWN_BIN)
	var nb := ceili(2.0 * half / CROWN_BIN) + 1
	_crown_c = cp
	var trees := crowns_override if not crowns_override.is_empty() else _trees_near(Rect2(x0, z0, nb * CROWN_BIN, nb * CROWN_BIN))
	var lists := []
	lists.resize(nb * nb)
	var cr := PackedFloat32Array()
	for ti in trees.size():
		var e: Array = trees[ti]
		cr.append_array([float(e[0]), float(e[1]), float(e[2]), 0.0])
		var bx0 := maxi(0, floori((float(e[0]) - float(e[2]) - x0) / CROWN_BIN))
		var bx1 := mini(nb - 1, floori((float(e[0]) + float(e[2]) - x0) / CROWN_BIN))
		var bz0 := maxi(0, floori((float(e[1]) - float(e[2]) - z0) / CROWN_BIN))
		var bz1 := mini(nb - 1, floori((float(e[1]) + float(e[2]) - z0) / CROWN_BIN))
		for bz in range(bz0, bz1 + 1):
			for bx in range(bx0, bx1 + 1):
				if lists[bz * nb + bx] == null:
					lists[bz * nb + bx] = []
				(lists[bz * nb + bx] as Array).append(ti)
	var starts := PackedInt32Array()
	starts.resize(nb * nb + 1)
	var items := PackedInt32Array()
	for i in nb * nb:
		starts[i] = items.size()
		if lists[i] != null:
			items.append_array(PackedInt32Array(lists[i]))
	starts[nb * nb] = items.size()
	starts.append_array(items)
	if cr.is_empty():
		cr = PackedFloat32Array([0.0, 0.0, 1.0, 0.0])
	_crown_info = Vector4(x0, z0, nb, trees.size())
	RenderingServer.call_on_render_thread(_rt_crowns.bind(cr.to_byte_array(), starts.to_byte_array()))


var _crown_info := Vector4.ZERO      ## окно крон: x0, z0, корзин на сторону, крон


## Униформы прохода (std140, 60 × vec4) и сетки зон в кольце → GPU; рамки групп — вокруг камеры этого прохода.
func _gpu_run(cam: Camera3D, cxf: Transform3D, gh: TerraGpuHeights, hrid: RID, ox: float, oy: float, oz: float,
		water: float) -> void:
	var cpos := cxf.origin
	var f := PackedFloat32Array()
	f.append_array([cpos.x, cpos.y, cpos.z, radius])
	f.append_array([near, mid, falloff, widen])
	f.append_array([oy, water, fade, _dens_k])
	f.append_array([shade_k, shade_flowers, _crown_info.x, _crown_info.y])
	f.append_array([CROWN_BIN, _crown_info.z, 1.0 if _crown_info.w > 0.0 and shade_k > 0.0 else 0.0, 0.0])
	var cull := frustum_cull and cam.projection == Camera3D.PROJECTION_PERSPECTIVE
	var sd := minf(shadow_dist, radius) if cast_shadows else 0.0
	f.append_array([CULL_M, 1.0 if cull else 0.0, 1.0 if sd > 0.0 else 0.0, 1.0 if hrid.is_valid() else 0.0])
	f.append_array([float(gh.levels) if gh else 0.0, maxf(0.1, full), 0.0, 0.0])
	f.append_array([sd, shadow_density, float(shadow_lod), sd * SHADOW_UP])
	# VP8: флора — начало мира x, z (правила — в мировых), bio_level, есть правила
	f.append_array([ox, oz, float(flora.bio_level) if flora != null else 4.0, 1.0 if flora != null else 0.0])
	for pl in _frustum(cam, cxf):
		var p: Plane = pl
		f.append_array([p.normal.x, p.normal.y, p.normal.z, p.d])
	var la := PackedVector4Array()
	var lb := PackedVector4Array()
	if gh != null:
		var u := gh.uniforms(ox, oz)
		la = u["a"]
		lb = u["b"]
	for i in 24:
		var a: Vector4 = la[i] if i < la.size() else Vector4.ZERO
		f.append_array([a.x, a.y, a.z, a.w])
	for i in 24:
		var b: Vector4 = lb[i] if i < lb.size() else Vector4.ZERO
		f.append_array([b.x, b.y, b.z, b.w])
	# сетки зон: пересечение кольца и границ зоны
	var disp := PackedInt32Array()
	var ring := Rect2(cpos.x - radius, cpos.z - radius, radius * 2.0, radius * 2.0)
	for zi in _zinfo.size():
		var info: Dictionary = _zinfo[zi]
		var tz: TerraPlantZone = info["zone"]
		var r := ring.intersection(tz.bounds_forest().grow(1.0))
		if r.size.x <= 0.0 or r.size.y <= 0.0:
			continue
		var step: float = info["step"]
		var gx0 := floori(r.position.x / step) - 1
		var gz0 := floori(r.position.y / step) - 1
		var nx := ceili(r.end.x / step) + 1 - gx0
		var nz := ceili(r.end.y / step) + 1 - gz0
		disp.append_array([zi, gx0, gz0, nx, nz, 0, 0, 0])
	_gpu_aabbs(cpos, sd)
	gpu_runs += 1
	var want_rb := (readback or _flora_zone != null) and Time.get_ticks_msec() - _rb_t > 500
	if want_rb:
		_rb_t = Time.get_ticks_msec()
	RenderingServer.call_on_render_thread(_rt_run.bind(f.to_byte_array(), disp, hrid, want_rb))
	if not readback and _flora_zone == null and Time.get_ticks_msec() - _est_t > 250:
		_est_t = Time.get_ticks_msec()
		_estimate(cam, cxf)


## VP4.1: тесные рамки групп (оси леса = оси узла травы) вокруг камеры прохода — растения не дальше своей полосы:
## LOD 0 — 1.4·near, LOD 1 — 1.4·mid, LOD 2 — radius (по горизонтали; по 3D — не дальше radius), тень — 1.4·shadow_dist
## по горизонтали и 2.8·shadow_dist по высоте. Godot отсекает группы сам: тень — по каскадам (рамка в каскад не попала — группа в нём не рисуется), вид — по
## пирамиде (без большой рамки — и сортировка, и отбор честные).
func _gpu_aabbs(c: Vector3, sd: float) -> void:
	var R := radius
	var hz := [minf(R, near * 1.4), minf(R, mid * 1.4), R, minf(R, sd * 1.4)]
	for g in _groups:
		if not (g["inst"] as RID).is_valid():
			continue
		var slot: int = SHADOW if g.get("shadow", false) else int(g["lod"])
		var h: float = hz[slot] + AABB_PAD
		var v: float = minf(R, sd * SHADOW_UP) if slot == SHADOW else R
		var bb := AABB(Vector3(c.x - h, c.y - v - AABB_PAD, c.z - h), Vector3(2.0 * h, 2.0 * v + AABB_PAD + AABB_UP, 2.0 * h))
		g["aabb"] = bb
		RenderingServer.instance_set_custom_aabb(g["inst"], bb)


## Пирамида видимости в осях леса (нормали наружу), шире на CULL_DEG: перегенерация не каждый кадр, а при повороте
## больше TURN_EPS — края кадра не пустеют.
func _frustum(cam: Camera3D, cxf: Transform3D) -> Array:
	return _frustum_planes(cam, cxf, CULL_DEG)


## Плоскости пирамиды (оси cxf — камера в осях узла), шире на deg °; нормали наружу. Общая с деревьями (TerraFloraTrees).
static func _frustum_planes(cam: Camera3D, cxf: Transform3D, deg: float) -> Array:
	var vs := cam.get_viewport().get_visible_rect().size if cam.get_viewport() else Vector2(16, 9)
	var aspect := vs.x / maxf(1.0, vs.y)
	var t := tan(deg_to_rad(cam.fov) * 0.5)
	var tv := t if cam.keep_aspect == Camera3D.KEEP_HEIGHT else t / aspect
	var th := tv * aspect
	var m := deg_to_rad(deg)
	var hv := minf(atan(tv) + m, deg_to_rad(89.0))
	var hh := minf(atan(th) + m, deg_to_rad(89.0))
	var out := []
	for n in [Vector3(cos(hh), 0.0, sin(hh)), Vector3(-cos(hh), 0.0, sin(hh)), Vector3(0.0, cos(hv), sin(hv)),
			Vector3(0.0, -cos(hv), sin(hv))]:
		var wn: Vector3 = (cxf.basis * n).normalized()
		out.append(Plane(wn, wn.dot(cxf.origin)))
	return out


## Оценка числа растений (без чтения с GPU): по зоне — ожидаемо в кольце × доля точек кольца в окраске и в
## пирамиде видимости (выборка 96 точек, вес — густота).
func _estimate(cam: Camera3D, cxf: Transform3D) -> void:
	var planes := _frustum(cam, cxf) if frustum_cull else []
	var cp := cxf.origin
	var gy := cp.y - 1.6
	var t := forest.terrain()
	if t != null and t.world != null:
		var w := t.local_to_world(cp)
		var hv := float(t.world.height_at(w[0], w[2], 0, -1, false))
		if not is_nan(hv):
			gy = hv - float(t.local_to_world(Vector3.ZERO)[1])
	var tot := 0.0
	var bs := {}
	for info in _zinfo:
		var tz: TerraPlantZone = info["zone"]
		var ws := 0.0
		var hit := 0.0
		for i in 6:
			var d := radius * (i + 0.5) / 6.0
			var w := _keep(d) * d
			for a in 16:
				var ang := TAU * (a + 0.5 * (i % 2)) / 16.0
				var p := Vector3(cp.x + cos(ang) * d, gy, cp.z + sin(ang) * d)
				ws += w
				if not tz.covers(p.x, p.z):
					continue
				var vis := true
				for pl in planes:
					if (pl as Plane).distance_to(p) > 1.0:
						vis = false
						break
				if vis:
					hit += w
		var n := float(info["e"]) * (hit / maxf(1e-6, ws))
		tot += n
		for sp in info["share"]:
			bs[sp] = int(bs.get(sp, 0)) + roundi(n * float(info["share"][sp]) / maxf(1e-6, _share_sum(info)))
	instances = roundi(tot)
	by_species = bs


func _share_sum(info: Dictionary) -> float:
	var s := 0.0
	for sp in info["share"]:
		s += float(info["share"][sp])
	return s


# ---------------- флора (VP8) ----------------

var _flora_sig := ""


func _update_flora_sig() -> void:
	var ks := _flora_share.keys()
	ks.sort()
	var s := ""
	for k in ks:
		s += "%d:%.4f;" % [k, float(_flora_share[k])]
	_flora_sig = s.md5_text()


## Номер вида правил флоры по id (−1 — нет).
func rules_index(sp_id: String) -> int:
	return int(flora.species_index.get(sp_id, -1)) if flora != null else -1


## Доля вида si зоны tz в клетках сетки (ёмкость групп): у окраски — доля состава p, у флоры — оценка около камеры.
func _share(tz: TerraPlantZone, si: int, p_share: float) -> float:
	if tz is TerraFloraZone:
		return float(_flora_share.get(si, 0.0)) if p_share > 0.0 else 0.0
	return p_share


func _flora_sample_fn() -> Callable:
	if not _flora_sampler.is_valid():
		var t := forest.terrain() if forest != null else null
		if t != null and t.world != null:
			_flora_sampler = TerraFloraRules.world_sampler(t.world, flora.bio_level, true)
	return _flora_sampler


## Доли видов флоры около камеры (оси леса cp): правила на ЦП в кольцах радиуса травы (вес — площадь); не меньше
## прежних ×0.4 и не больше ×1.25 — без лишних пересборок групп; заново, когда камера ушла дальше FLORA_EST_MOVE.
func _flora_estimate(cp: Vector3) -> void:
	if _flora_c.distance_to(Vector2(cp.x, cp.z)) < FLORA_EST_MOVE:
		return
	var smp := _flora_sample_fn()
	if not smp.is_valid():
		return
	_flora_c = Vector2(cp.x, cp.z)
	var t := forest.terrain()
	var o := t.local_to_world(Vector3.ZERO) if t != null else PackedFloat64Array([0.0, 0.0, 0.0])
	var pts := []
	for i in 7:
		var d := radius * (i + 0.5) / 7.0
		for a in 12:
			var ang := TAU * (a + 0.5 * (i % 2)) / 12.0
			pts.append([cp.x + cos(ang) * d + float(o[0]), cp.z + sin(ang) * d + float(o[2]), d * _keep(d)])
	var est := flora.expected_shares(TerraFloraRules.HERB, pts, smp)
	var changed := _flora_share.is_empty()
	for si in flora.herbs():
		var e := float(est.get(si, 0.0))
		var old := float(_flora_share.get(si, -1.0))
		if old < 0.0 or e > old * 1.25 or e < old * 0.4:
			_flora_share[si] = e
			changed = true
	if changed:
		_update_flora_sig()


# ---------------- поток рендера ----------------

func _rt_buf(name: String, bytes: PackedByteArray) -> void:
	var old: RID = _b.get(name, RID())
	if old.is_valid():
		_rd.free_rid(old)
	var data := bytes
	if data.size() < 16:
		data.resize(16)
	elif data.size() % 4 != 0:
		data.resize(data.size() + 4 - data.size() % 4)
	_b[name] = _rd.storage_buffer_create(data.size(), data)


func _rt_layout(data: Dictionary, scat: Array) -> void:
	if _rd == null:
		return
	for k in ["zones", "species", "chunks", "cov", "groups", "rules"]:
		_rt_buf(k, data[k])
	var cnt := PackedByteArray()
	cnt.resize(maxi(16, int(data["ngroups"]) * 4))
	_rt_buf("counts", cnt)
	var old: RID = _b.get("staging", RID())
	if old.is_valid():
		_rd.free_rid(old)
	_b["staging"] = _rd.storage_buffer_create(int(data["staging"]) * 48)
	_ngroups = int(data["ngroups"])
	if not (_b.get("params", RID()) as RID).is_valid():
		_b["params"] = _rd.uniform_buffer_create(PARAMS_V4 * 16)
	_gen_set = RID()                  # прежний ушёл вместе с буферами
	_rt_scat = []
	for g in scat:
		var us := [_su(0, _b["counts"]), _su(1, _b["staging"]), _su(2, g["buf"]), _su(3, g["cmd"])]
		var pc := PackedInt32Array([int(g["gi"]), int(g["base"]), int(g["cap"]), int(g["surfaces"])]).to_byte_array()
		_rt_scat.append([_rd.uniform_set_create(us, _sh_scatter, 0), pc, ceili(int(g["cap"]) / 64.0)])


var _ngroups := 0
var _rt_scat := []                   ## поток рендера: [[набор униформ, push constant, групп]] прохода переноса


func _rt_crowns(cr: PackedByteArray, bins: PackedByteArray) -> void:
	if _rd == null:
		return
	_rt_buf("crowns", cr)
	_rt_buf("bins", bins)
	_gen_set = RID()


func _su(binding: int, rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	u.binding = binding
	u.add_id(rid)
	return u


func _rt_run(params: PackedByteArray, disp: PackedInt32Array, hrid: RID, want_rb: bool) -> void:
	if _rd == null or not (_b.get("counts", RID()) as RID).is_valid():
		return
	var h := hrid if hrid.is_valid() and _rd.texture_is_valid(hrid) else _dummy_h
	if not _gen_set.is_valid() or not _rd.uniform_set_is_valid(_gen_set) or h != _gen_hrid:
		var up := RDUniform.new()
		up.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
		up.binding = 0
		up.add_id(_b["params"])
		var uh := RDUniform.new()
		uh.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
		uh.binding = 1
		uh.add_id(_sampler)
		uh.add_id(h)
		var us := [up, uh, _su(2, _b["zones"]), _su(3, _b["species"]), _su(4, _b["chunks"]), _su(5, _b["cov"]),
			_su(6, _b["crowns"]), _su(7, _b["bins"]), _su(8, _b["groups"]), _su(9, _b["counts"]), _su(10, _b["staging"]),
			_su(11, _b["rules"])]
		_gen_set = _rd.uniform_set_create(us, _sh_gen, 0)
		_gen_hrid = h
	_rd.buffer_update(_b["params"], 0, params.size(), params)
	_rd.buffer_clear(_b["counts"], 0, maxi(16, _ngroups * 4))
	TerraEngine.gpu_mark(_rd, "трава: генерация", true)
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pl_gen)
	_rd.compute_list_bind_uniform_set(cl, _gen_set, 0)
	for i in range(0, disp.size(), 8):
		var pc := disp.slice(i, i + 8).to_byte_array()
		_rd.compute_list_set_push_constant(cl, pc, pc.size())
		_rd.compute_list_dispatch(cl, ceili(disp[i + 3] / 8.0), ceili(disp[i + 4] / 8.0), 1)
	_rd.compute_list_add_barrier(cl)
	_rd.compute_list_bind_compute_pipeline(cl, _pl_scatter)
	for e in _rt_scat:
		if not _rd.uniform_set_is_valid(e[0]):
			continue
		_rd.compute_list_bind_uniform_set(cl, e[0], 0)
		_rd.compute_list_set_push_constant(cl, e[1], (e[1] as PackedByteArray).size())
		_rd.compute_list_dispatch(cl, e[2], 1, 1)
	_rd.compute_list_end()
	TerraEngine.gpu_mark(_rd, "трава: генерация", false)
	if want_rb:
		_rd.buffer_get_data_async(_b["counts"], _on_counts, 0, _ngroups * 4)


func _on_counts(data: PackedByteArray) -> void:
	call_deferred(&"_apply_counts", data)


func _apply_counts(data: PackedByteArray) -> void:
	var c := data.to_int32_array()
	var tot := 0
	var tot_s := 0
	var over := 0
	var bs := {}
	var rl := [0, 0, 0, 0, 0, 0]
	for g in _groups:
		var gi: int = g["gi"]
		if gi >= c.size():
			continue
		var n := mini(c[gi], int(g["cap"]))
		over += c[gi] - n
		if g.get("shadow", false):
			tot_s += n
			continue
		tot += n
		if not g.has("tris"):
			var gm := g.get("mesh") as ArrayMesh
			var gt := 0
			if gm != null:
				for s: int in gm.get_surface_count():
					var il: int = gm.surface_get_array_index_len(s)
					var al: int = gm.surface_get_array_len(s)
					gt += (il if il > 0 else al) / 3
			g["tris"] = gt
		var gl := clampi(int(g.get("lod", 0)), 0, 2)
		rl[gl] += n
		rl[3 + gl] += n * int(g["tris"])
		bs[g["sp"]] = int(bs.get(g["sp"], 0)) + n
	instances = tot
	real_by_lod = rl
	shadow_instances = tot_s
	by_species = bs
	gpu_overflow = over
	# VP8: флора — группа переполнена (вид гуще оценки около камеры) — доля вида ×2, раскладка заново
	if _flora_zone != null:
		var grow := false
		for g in _groups:
			var gi: int = g["gi"]
			if gi >= c.size() or int(g["zi"]) < 0 or _zinfo.size() <= int(g["zi"]):
				continue
			if not (_zinfo[int(g["zi"])]["zone"] is TerraFloraZone):
				continue
			if c[gi] > int(g["cap"]) and int(g["cap"]) < max_instances / 8:
				var si: int = rules_index(g["sp"])
				if si >= 0:
					_flora_share[si] = maxf(float(_flora_share.get(si, 0.0)) * 2.0, 0.002)
					grow = true
		if grow:
			_update_flora_sig()


## Отладка и тесты: счётчики групп и (points) растения с GPU — СИНХРОННО (останавливает конвейер; не для игры).
## → {"total", "shadow_total", "overflow", "groups": [{sp, vi, lod, shadow, zone, count, cap}],
##    "points": [[Vector3 место, ширина, высота, lod, вид], …]} (total и points — видимые; группы «только тень» —
##    shadow_total, их точки — в "shadow_points").
func debug_read(points := false) -> Dictionary:
	var out := {"total": 0, "shadow_total": 0, "overflow": 0, "groups": [], "points": [], "shadow_points": []}
	if _rd == null or not (_b.get("counts", RID()) as RID).is_valid():
		return out
	var res := [{}]
	RenderingServer.call_on_render_thread(func():
		var d := {"counts": _rd.buffer_get_data(_b["counts"]).to_int32_array(), "bufs": {}}
		if points:
			for g in _groups:
				if int(g["cap"]) > 0:
					d["bufs"][g["key"]] = _rd.buffer_get_data(g["buf"]).to_float32_array()
		res[0] = d)
	RenderingServer.force_sync()
	var d: Dictionary = res[0]
	if d.is_empty():
		return out
	var c: PackedInt32Array = d["counts"]
	for g in _groups:
		var n := mini(c[int(g["gi"])], int(g["cap"])) if int(g["gi"]) < c.size() else 0
		var sh: bool = g.get("shadow", false)
		out["overflow"] += (c[int(g["gi"])] - n) if int(g["gi"]) < c.size() else 0
		out["shadow_total" if sh else "total"] += n
		out["groups"].append({"sp": g["sp"], "vi": g["vi"], "lod": g["lod"], "shadow": sh, "zone": g["zi"], "count": n,
			"cap": g["cap"]})
		if points and d["bufs"].has(g["key"]):
			var f: PackedFloat32Array = d["bufs"][g["key"]]
			for i in n:
				var o := i * 12
				out["shadow_points" if sh else "points"].append([Vector3(f[o + 3], f[o + 7], f[o + 11]),
					Vector2(f[o], f[o + 2]).length(), f[o + 5], g["lod"], g["sp"]])
	return out


## Перегенерация на следующем кадре (тесты, отладка).
func gpu_refresh() -> void:
	_regen = true
