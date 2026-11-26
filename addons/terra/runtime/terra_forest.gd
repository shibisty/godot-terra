@tool
@icon("res://addons/terra/icon_terrain.svg")
class_name TerraForest
extends Node3D
## FL: растительность по зонам. Узел — внутри TerraTerrain (оси — те же); зоны — дочерние узлы TerraPlantZone
## (выделяются в дереве сцены, кнопкой панели Terra → «Растения» или кликом во вьюпорте; двигаются, поворачиваются
## и растягиваются гизмо W / E / R). Окраска зоны — кисть «Зона растений» (панель 3D или вкладка «Растения»).
## Зона: состав (виды и вероятность появления; остаток — поляны), расстояние между деревьями (от и до, м —
## разреженный «Пуассон»: у каждого дерева свой радиус), разброс возраста и жизненности, доля и вид мёртвых
## (сухое, сгоревшее, трухлявое), множитель мутаций, вариантов на вид.
## Деревья — TerraPlant (рост вокруг статики, корни, коллизия — как у одиночных); сетки — из пула вариантов зоны
## (вид × вариант: свой возраст, жизненность, смерть, мутация, зерно), строятся в фоне, деревья появляются по
## готовности. Раскладка — в осях зоны (поворот и сдвиг): зона едет — её деревья едут с ней; детерминирована
## (окраска + зерно → те же деревья). Перекрытие: зона ниже в дереве сцены главнее (её деревья и расстояния).
## Дороги (TerraRoad) вырезают растительность по полотну с запасом.

signal changed

const CELL := 2.0            ## м, клетка окраски
const CHUNK := 32            ## клеток на сторону куска раскладки (64 м)
const CHUNK_M := CELL * CHUNK
const DEATHS := ["dry", "burnt", "rotten"]
const SETTLE_MS := 350       ## после перемещения зоны — раскладка заново через столько мс покоя

## Показывать окраску зон поверх рельефа.
@export var show_zones := false:
	set(v):
		show_zones = v
		for z in zone_nodes():
			z.update_overlay()
## Строить деревья (выкл — только окраска: быстро рисовать большие зоны).
@export var build_plants := true:
	set(v):
		build_plants = v
		_queue_all()
## Время года для всего леса (доля года: 0.3 — май, 0.55 — июль, 0.8 — октябрь): цветение, листва, плоды; у травы
## ковром — тоже.
@export_range(0.0, 1.0, 0.005) var season := 0.55:
	set(v):
		season = v
		_apply_state()
## Ветер для всего леса (0 — штиль).
@export_range(0.0, 1.0, 0.01) var wind := 0.25:
	set(v):
		wind = v
		_apply_state()
## Тень деревьев — от сетки этого LOD на всех дальностях (−1 — каждый LOD свою): проход теней дешевле. У пачек —
## отдельный MultiMesh «только тень» на кусок и вариант, до дальности теней солнц сцены.
@export_range(-1, 2) var tree_shadow_lod := 1:
	set(v):
		if v == tree_shadow_lod:
			return
		tree_shadow_lod = v
		for p in plants():
			p.shadow_lod = v
		_rebuild_batches()
## VP1: LOD деревьев по размеру на экране (TerraPlant.lod_pixels): пороги высоты дерева на экране, пикселей.
@export var lod_pixels := TerraPlant.LOD_PIXELS:
	set(v):
		if v == lod_pixels:
			return
		lod_pixels = v
		_apply_lod()
## Дальности LOD деревьев ×: меньше — подробные сетки только ближе (быстрее, но переход заметнее).
@export_range(0.3, 2.0, 0.05) var lod_scale := 1.0:
	set(v):
		if is_equal_approx(v, lod_scale):
			return
		lod_scale = v
		_apply_lod()
## O5 (claude/terra_perf_plan.md): деревья куска — пачками (MultiMesh на вариант × LOD; LOD — по расстоянию до
## куска). Выкл. по умолчанию: при 5 вариантах на вид и нескольких видах в пачке ~4 дерева — вызовов не меньше, а LOD по
## куску (запас в полкуска) рисует подробные сетки дальше; замер 30.10: пачки 640 вызовов / 43 с против 460 / 38 с
## деревьями. Выгодно для густого леса с 1–2 вариантами. Зоны с коллизией или «по земле» — всегда деревьями-узлами.
@export var batched := false:
	set(v):
		batched = v
		_queue_all()
## VP2v (прототип, claude/veg_perf_plan.md): дальние деревья пачек — вокселями (TerraPlantVoxels) вместо сетки LOD 2:
## с уровня, где четырёхугольников вокселей не больше треугольников LOD 2 × voxel_tri_k; воксель — около voxel_px
## пикселей на экране (уровень — по расстоянию); тень там — сами воксели. Деревья-узлы — как были. Выкл. по умолчанию.
@export var voxel_far := false:
	set(v):
		if v == voxel_far:
			return
		voxel_far = v
		_rebuild_batches()
## VP2v: воксель на экране, пикселей (меньше — подробнее и дороже).
@export_range(0.75, 4.0, 0.05) var voxel_px := TerraPlantVoxels.VOXEL_PX:
	set(v):
		if is_equal_approx(v, voxel_px):
			return
		voxel_px = v
		_apply_lod()
## VP2v: воксели — с уровня, где четырёхугольников не больше треугольников LOD 2 × это.
@export_range(0.25, 4.0, 0.05) var voxel_tri_k := 1.0:
	set(v):
		if is_equal_approx(v, voxel_tri_k):
			return
		voxel_tri_k = v
		_rebuild_batches()
@export_tool_button("Перестроить") var rebuild_button = rebuild_all

## VP8: правила флоры мира (TerraFloraRules, presets/flora.json) — деревья и кусты по всему миру на GPU
## (внутренний узел trees: TerraFloraTrees) и травы ковром по тем же правилам (grass: зона флоры). Зоны (окраска) —
## как были, вместе с флорой. null — флоры нет.
var flora: TerraFloraRules:
	set(v):
		flora = v
		_apply_flora()
## VP8: деревья и кусты флоры (внутренний узел; есть, когда задана flora).
var trees: TerraFloraTrees

## Параметры зон по порядку (совместимость и скрипты): чтение — data узлов, запись — обновить / создать узлы.
var zones: Array:
	get:
		var out := []
		for z in zone_nodes():
			out.append(z.data)
		return out
	set(v):
		_apply_zone_list(v)

var stats := {"trees": 0, "variants_ready": 0, "variants_total": 0, "pending": 0}
var _zs := {}                ## TerraPlantZone → {holder, chunks: {k: Node3D}, raw: {k: [...]}, scale}
var _dirty := {}             ## "id|k" → true
var _moved := {}             ## TerraPlantZone → {t, rect}
## FL5: трава ковром вокруг камеры (зоны с «Ковёр»).
var grass: TerraGrass
var _was_idle := true
var _variants := {}          ## ключ варианта → "ready" | "building"
var _tasks := {}             ## id задачи → ключ варианта
var _results := {}
var _mutex := Mutex.new()
var _waiting := {}           ## ключ варианта → [[узел куска, TerraPlant], …]
var _road_cache := []        ## [[PackedVector2Array точек, half width], …]
var _legacy_paint := {}
var _vox := {}               ## VP2v: ключ варианта → "building" | "ready"
var _vox_tasks := {}         ## id задачи → [ключ варианта, ключ сетки LOD 0]
var _vox_results := {}


static func default_zone(i := 0) -> Dictionary:
	var cols := [Color(0.2, 0.7, 0.3), Color(0.8, 0.6, 0.2), Color(0.3, 0.5, 0.9), Color(0.8, 0.3, 0.6),
		Color(0.6, 0.8, 0.2), Color(0.9, 0.4, 0.2)]
	return {"name": "Зона %d" % (i + 1), "color": cols[i % cols.size()], "species": [{"id": "pine", "p": 0.6},
		{"id": "birch", "p": 0.3}], "min_dist": 4.0, "max_dist": 8.0, "age": [0.4, 1.0], "vitality": [0.75, 1.0],
		"dead": 0.05, "death": [1.0, 0.1, 0.4], "mutation": 1.0, "variants": 5, "seed": 1 + i * 17, "collision": false,
		"conform": false, "road_margin": 1.5, "carpet": false}


## Старые сцены: окраска лежала в самом лесу (paint) — перенести в узлы зон.
func _set(prop: StringName, value: Variant) -> bool:
	if prop == &"paint":
		_legacy_paint = value
		return true
	return false


## FL9: место обитания вида относительно воды (поле habitat пресета): land — суша (по умолчанию), shore — у воды
## (от 1 м глубины до 0.5 м над водой: тростник, рогоз), submerged — под водой (глубже 0.3 м: водоросли), float — на
## воде (глубина 0.2–3 м: кувшинки — на поверхности). Воды нет (water_level очень низко) — везде, как на суше.
static var _habitat_cache := {}


static func habitat(sp_id: String) -> String:
	if not _habitat_cache.has(sp_id):
		_habitat_cache[sp_id] = str(TerraPlantLab.spec(sp_id).get("habitat", "land"))
	return _habitat_cache[sp_id]


## → (высота основания в мире, наибольшая высота растения); x = NAN — здесь не растёт.
static func habitat_place(hab: String, ground: float, water: float) -> Vector2:
	if water < -10000.0:
		return Vector2(ground, INF)
	var depth := water - ground
	match hab:
		"shore":
			return Vector2(ground, INF) if depth < 1.0 and depth > -0.5 else Vector2(NAN, 0.0)
		"submerged":
			return Vector2(ground, depth - 0.1) if depth > 0.3 else Vector2(NAN, 0.0)
		"float":
			return Vector2(water + 0.015, INF) if depth > 0.2 and depth < 3.0 else Vector2(NAN, 0.0)   # чуть над водой
		_:
			return Vector2(ground, INF) if depth < 0.05 else Vector2(NAN, 0.0)


## Время года и ветер — деревьям, пачкам, траве ковром и флоре.
func _apply_state() -> void:
	if not is_inside_tree():
		return
	for p in plants():
		p.season = season
		p.wind = wind
	for c in get_children(true):
		if c == trees:
			continue
		for mm in c.find_children("*", "MultiMeshInstance3D", true, false):
			TerraPlant.set_instance_state(mm, {"season": season, "wind": wind})
	if grass != null:
		grass.apply_state()
	if trees != null:
		trees.apply_state()


## VP8: флора — узел деревьев и зона флоры травы (создать / убрать).
func _apply_flora() -> void:
	if grass != null:
		grass.flora = flora
	if flora == null:
		if trees != null:
			trees.queue_free()
			trees = null
		return
	# VP9: виды флоры (~80) — сетки, атласы и воксели из кэша на диске (тёплый запуск — без генератора); раз за
	# запуск — уборка (старые версии и правки видов: больше 1 ГБ — самые старые файлы)
	if not TerraPlantLab.disk_cache:
		TerraPlantLab.disk_cache = true
		TerraPlantLab.cache_prune()
	if trees == null:
		trees = TerraFloraTrees.new()
		trees.name = "FloraTrees"
		trees.forest = self
		add_child(trees, false, Node.INTERNAL_MODE_BACK)
	trees.rules = flora


func _ready() -> void:
	set_process(true)
	# FL5: трава ковром — внутренний узел (в сцене не сохраняется), рисует зоны с флажком «Ковёр»
	if grass == null:
		grass = TerraGrass.new()
		grass.name = "Grass"
		grass.forest = self
		grass.flora = flora
		add_child(grass, false, Node.INTERNAL_MODE_BACK)
	if not _legacy_paint.is_empty():
		_migrate()
	if Engine.is_editor_hint():
		# зоны, созданные при загрузке старой сцены, — в сцену (иначе не сохранятся)
		var root := get_tree().edited_scene_root
		if root != null and (root == self or root.is_ancestor_of(self)):
			for z in zone_nodes():
				if z.owner == null:
					z.owner = root
	_queue_all()


func _migrate() -> void:
	var zs := zone_nodes()
	for k in _legacy_paint:
		var a: PackedByteArray = _legacy_paint[k]
		for zi in zs.size():
			var b := PackedByteArray()
			b.resize(a.size())
			var any := false
			for i in a.size():
				if int(a[i]) == zi + 1:
					b[i] = 1
					any = true
			if any:
				zs[zi].raster[k] = b
	for z in zs:
		z.raster = z.raster
	_legacy_paint = {}


func _apply_zone_list(v: Array) -> void:
	var zs := zone_nodes()
	for i in v.size():
		if i < zs.size():
			zs[i].data = v[i]
		else:
			add_zone(v[i])
	for i in range(v.size(), zs.size()):
		remove_child(zs[i])
		zs[i].queue_free()


## Новая зона (узел) с параметрами d (по умолчанию — default_zone).
func add_zone(d: Dictionary = {}) -> TerraPlantZone:
	var z := TerraPlantZone.new()
	var n := zone_nodes().size()
	z.data = d if not d.is_empty() else default_zone(n)
	z.name = _node_name(str(z.data.get("name", "Зона")))
	add_child(z, true)
	if Engine.is_editor_hint() and is_inside_tree():
		var root := get_tree().edited_scene_root
		if root != null and (root == self or root.is_ancestor_of(self)):
			z.owner = root
	return z


static func _node_name(s: String) -> String:
	for ch in [".", ":", "@", "/", "\"", "%"]:
		s = s.replace(ch, "_")
	return s if s.strip_edges() != "" else "Зона"


func terrain() -> TerraTerrain:
	var n := get_parent()
	while n != null:
		if n is TerraTerrain:
			return n
		n = n.get_parent()
	return null


## Узлы зон по порядку (последняя — главнее).
func zone_nodes() -> Array:
	var out := []
	for c in get_children():
		if c is TerraPlantZone:
			out.append(c)
	return out


func _zdata(zi: int) -> Dictionary:
	var zs := zone_nodes()
	return zs[zi].data if zi >= 0 and zi < zs.size() else default_zone(0)


static func ckey(cx: int, cz: int) -> String:
	return "%d,%d" % [cx, cz]


static func kparse(k: String) -> Vector2i:
	var a := k.split(",")
	return Vector2i(int(a[0]), int(a[1]))


# ---------------- окраска ----------------

## Зона в точке (оси леса): индекс или −1 (сверху вниз по приоритету).
func zone_at(x: float, z: float) -> int:
	var zs := zone_nodes()
	for i in range(zs.size() - 1, -1, -1):
		if zs[i].covers(x, z):
			return i
	return -1


## Узел зоны в точке или null.
func zone_node_at(x: float, z: float) -> TerraPlantZone:
	var i := zone_at(x, z)
	return zone_nodes()[i] if i >= 0 else null


## Мазок (совместимость): зона zi занимает круг; zi = −1 — стереть круг во всех зонах.
func paint_circle(x: float, z: float, r: float, zi: int, before: Dictionary = {}) -> Dictionary:
	var zs := zone_nodes()
	if zi >= 0 and zi < zs.size():
		zs[zi].paint(x, z, r, true, before)
	elif zi < 0:
		for zn in zs:
			zn.paint(x, z, r, false)
	return before


func rebuild_all() -> void:
	_variants.clear()
	for z in _zs:
		(_zs[z]["raw"] as Dictionary).clear()
	_queue_all()


# ---------------- события зон ----------------

func _rec(z: TerraPlantZone) -> Dictionary:
	if not _zs.has(z):
		var h := Node3D.new()
		h.name = "trees_%d" % z.get_instance_id()
		add_child(h, false, Node.INTERNAL_MODE_BACK)
		_zs[z] = {"holder": h, "chunks": {}, "raw": {}, "scale": z.scale2()}
	var rec: Dictionary = _zs[z]
	if not is_instance_valid(rec["holder"]):
		var h2 := Node3D.new()
		add_child(h2, false, Node.INTERNAL_MODE_BACK)
		rec["holder"] = h2
		rec["chunks"] = {}
	return rec


func _zone_entered(z: TerraPlantZone) -> void:
	if is_node_ready():
		_queue_all()


func _zone_exited(z: TerraPlantZone) -> void:
	if _zs.has(z):
		var h: Node = _zs[z]["holder"]
		if is_instance_valid(h):
			h.queue_free()
		_zs.erase(z)
	_moved.erase(z)
	if is_node_ready():
		_queue_all.call_deferred()


func _zone_moved(z: TerraPlantZone) -> void:
	var rec := _rec(z)
	(rec["holder"] as Node3D).transform = z.frame()     # деревья едут вместе с зоной сразу
	if not _moved.has(z):
		_moved[z] = {"rect": rec.get("built_rect", z.bounds_forest())}
	_moved[z]["t"] = Time.get_ticks_msec()


func _zone_params(z: TerraPlantZone) -> void:
	if not _zs.has(z) and not is_node_ready():
		return
	var rec := _rec(z)
	(rec["raw"] as Dictionary).clear()
	_dirty_zone(z)
	_dirty_lower(z, z.bounds_forest().merge(rec.get("built_rect", z.bounds_forest())))


func _zone_painted(z: TerraPlantZone, fx: float, fz: float, r: float) -> void:
	var rec := _rec(z)
	var fr := z.frame().affine_inverse()
	var c := fr * Vector3(fx, 0.0, fz)
	var reach := r + 1.0
	var raw: Dictionary = rec["raw"]
	for cz in range(floori((c.z - reach) / CHUNK_M), floori((c.z + reach) / CHUNK_M) + 1):
		for cx in range(floori((c.x - reach) / CHUNK_M), floori((c.x + reach) / CHUNK_M) + 1):
			raw.erase(ckey(cx, cz))
			for dz in range(-1, 2):
				for dx in range(-1, 2):
					_dirty["%d|%s" % [z.get_instance_id(), ckey(cx + dx, cz + dz)]] = true
	_dirty_lower(z, Rect2(fx - r, fz - r, 2.0 * r, 2.0 * r).grow(16.0))


## Все куски раскладки зоны (по границам окраски и уже построенные).
func _dirty_zone(z: TerraPlantZone) -> void:
	var rec := _rec(z)
	var id := z.get_instance_id()
	for k in rec["chunks"]:
		_dirty["%d|%s" % [id, k]] = true
	if z.is_empty():
		return
	var b := z.bounds_frame()
	for cz in range(floori(b.position.y / CHUNK_M), floori((b.end.y - 0.01) / CHUNK_M) + 1):
		for cx in range(floori(b.position.x / CHUNK_M), floori((b.end.x - 0.01) / CHUNK_M) + 1):
			_dirty["%d|%s" % [id, ckey(cx, cz)]] = true


## Куски зон ниже z (по приоритету), задетые прямоугольником (оси леса).
func _dirty_lower(z: TerraPlantZone, rect: Rect2) -> void:
	var zs := zone_nodes()
	var zi := zs.find(z)
	for j in range(0, zi if zi >= 0 else zs.size()):
		var o: TerraPlantZone = zs[j]
		if o.is_empty() or not o.bounds_forest().intersects(rect.grow(16.0)):
			continue
		var fb := TerraPlantZone._rect_xf(o.frame().affine_inverse(), rect.grow(16.0))
		for cz in range(floori(fb.position.y / CHUNK_M), floori(fb.end.y / CHUNK_M) + 1):
			for cx in range(floori(fb.position.x / CHUNK_M), floori(fb.end.x / CHUNK_M) + 1):
				_dirty["%d|%s" % [o.get_instance_id(), ckey(cx, cz)]] = true


func _queue_all() -> void:
	if not is_inside_tree():
		return
	for z in _zs.keys():
		if not is_instance_valid(z) or (z as Node).get_parent() != self:
			var h: Node = _zs[z]["holder"]
			if is_instance_valid(h):
				h.queue_free()
			_zs.erase(z)
	for z in zone_nodes():
		_dirty_zone(z)


# ---------------- раскладка ----------------

static func _h(a: int, b: int, c: int) -> int:
	var x := (a * 73856093) ^ (b * 19349663) ^ (c * 83492791)
	x = (x ^ (x >> 13)) * 1274126177
	return absi(x ^ (x >> 16))


## Дороги в осях леса (полоса без деревьев): обновляется при каждой раскладке.
func _gather_roads() -> void:
	_road_cache = []
	if not is_inside_tree():
		return
	for r in get_tree().get_nodes_in_group(&"terra_road"):
		if not (r is TerraRoad) or not r.is_inside_tree():
			continue
		var st: Array = r.stations(2.0)
		var xf: Transform3D = global_transform.affine_inverse()
		var t := (r as TerraRoad).terrain()
		var pts := PackedVector2Array()
		for s in st:
			var p: Vector3 = s["p"]
			var gp: Vector3 = t.global_transform * p if t != null else (r as Node3D).global_transform * p
			var lp := xf * gp
			pts.append(Vector2(lp.x, lp.z))
		_road_cache.append([pts, r.half_width()])


func _near_road(x: float, z: float, margin: float) -> bool:
	var q := Vector2(x, z)
	for rc in _road_cache:
		var pts: PackedVector2Array = rc[0]
		var hw: float = rc[1] + margin
		for i in pts.size() - 1:
			var a := pts[i]
			var b := pts[i + 1]
			var e := b - a
			var t := clampf((q - a).dot(e) / maxf(1e-6, e.length_squared()), 0.0, 1.0)
			if q.distance_to(a + e * t) < hw:
				return true
	return false



## Сырая раскладка куска k зоны (оси раскладки зоны): [{p: Vector2, r, species, var, rot, scale}]; поляны —
## species == "". Не зависит от положения зоны, соседей и дорог (кэш до правки окраски или параметров).
func raw_points(z: TerraPlantZone, k: String) -> Array:
	var rec := _rec(z)
	if rec["scale"] != z.scale2():
		(rec["raw"] as Dictionary).clear()      # растянули — покрытие в осях раскладки другое
		rec["scale"] = z.scale2()
	var raw: Dictionary = rec["raw"]
	if raw.has(k):
		return raw[k]
	var out := _layout_raw(z, k)
	raw[k] = out
	return out


func _layout_raw(z: TerraPlantZone, k: String) -> Array:
	var out := []
	if z.is_empty() or bool(z.param("carpet")):
		return out          # FL5: ковёр (трава) рисует TerraGrass вокруг камеры, не деревья-узлы
	var c := kparse(k)
	var ox := c.x * CHUNK_M
	var oz := c.y * CHUNK_M
	if not z.bounds_frame().intersects(Rect2(ox, oz, CHUNK_M, CHUNK_M)):
		return out
	var cells := PackedInt32Array()
	for j in CHUNK:
		for i in CHUNK:
			if z.covers_frame(ox + (i + 0.5) * CELL, oz + (j + 0.5) * CELL):
				cells.append(j * CHUNK + i)
	if cells.is_empty():
		return out
	var rng := RandomNumberGenerator.new()
	rng.seed = _h(c.x, c.y, int(z.param("seed")))
	var d0 := maxf(0.5, float(z.param("min_dist")))
	var d1 := maxf(d0, float(z.param("max_dist")))
	var area := cells.size() * CELL * CELL
	var tries := clampi(int(area / (PI * d0 * d0 * 0.25) * 3.0), 8, 6000)
	var grid := {}
	var reach := ceili(d1 / CELL)
	var species: Array = z.param("species")
	var nvar := maxi(1, int(z.param("variants")))
	for it in tries:
		var ci: int = cells[rng.randi() % cells.size()]
		var px := ox + (ci % CHUNK + rng.randf()) * CELL
		var pz := oz + (ci / CHUNK + rng.randf()) * CELL
		var r := rng.randf_range(d0, d1)
		var p := Vector2(px, pz)
		var gx := floori(px / CELL)
		var gz := floori(pz / CELL)
		var ok := true
		for dz in range(-reach, reach + 1):
			for dx in range(-reach, reach + 1):
				var lst = grid.get(Vector2i(gx + dx, gz + dz))
				if lst == null:
					continue
				for j in lst:
					var q: Dictionary = out[j]
					if (q["p"] as Vector2).distance_to(p) < maxf(r, float(q["r"])):
						ok = false
						break
				if not ok:
					break
			if not ok:
				break
		if not ok:
			continue
		# вид — по вероятностям зоны; остаток — поляна (место занято, дерева нет)
		var roll := rng.randf()
		var sp := ""
		var acc := 0.0
		for e in species:
			acc += float(e.get("p", 0.0))
			if roll < acc:
				sp = str(e.get("id", ""))
				break
		var rec := {"p": p, "r": r, "species": sp, "var": rng.randi() % nvar, "rot": rng.randf() * TAU,
			"scale": rng.randf_range(0.9, 1.1)}
		var gk := Vector2i(gx, gz)
		if not grid.has(gk):
			grid[gk] = []
		grid[gk].append(out.size())
		out.append(rec)
	return out


## Точки куска k зоны z после правил: швы кусков (соседи с меньшим ключом главнее), зоны выше по приоритету
## (их окраска и расстояния до их деревьев), дороги. + f — точка в осях леса, zone — индекс зоны.
func chunk_points(z: TerraPlantZone, k: String) -> Array:
	var raw := raw_points(z, k)
	if raw.is_empty():
		return []
	var zs := zone_nodes()
	var zi := zs.find(z)
	var c := kparse(k)
	var maxr := maxf(maxf(0.5, float(z.param("min_dist"))), float(z.param("max_dist")))
	var crect := Rect2(c.x * CHUNK_M, c.y * CHUNK_M, CHUNK_M, CHUNK_M)
	# соседи-предшественники: только точки у шва
	var prior := _PtGrid.new(8.0)
	for dz in range(-1, 1):
		for dx in range(-1, 2):
			if dz == 0 and dx >= 0:
				continue
			for o in raw_points(z, ckey(c.x + dx, c.y + dz)):
				if crect.grow(float(o["r"])).has_point(o["p"]):
					prior.add(o["p"], float(o["r"]))
	var fr := z.frame()
	var frect := TerraPlantZone._rect_xf(fr, crect).grow(maxr + 16.0)
	var higher := _PtGrid.new(8.0)
	for j in range(zi + 1, zs.size()):
		var h: TerraPlantZone = zs[j]
		if h.is_empty() or not h.bounds_forest().intersects(frect):
			continue
		var hf := h.frame()
		var hb := TerraPlantZone._rect_xf(hf.affine_inverse(), frect)
		for cz in range(floori(hb.position.y / CHUNK_M), floori(hb.end.y / CHUNK_M) + 1):
			for cx in range(floori(hb.position.x / CHUNK_M), floori(hb.end.x / CHUNK_M) + 1):
				for o in raw_points(h, ckey(cx, cz)):
					var op: Vector2 = o["p"]
					var g := hf * Vector3(op.x, 0.0, op.y)
					var gp := Vector2(g.x, g.z)
					if frect.has_point(gp):
						higher.add(gp, float(o["r"]))
	var margin := float(z.param("road_margin"))
	var out := []
	for q in raw:
		var p: Vector2 = q["p"]
		var r := float(q["r"])
		if prior.hits(p, r):
			continue
		var g3 := fr * Vector3(p.x, 0.0, p.y)
		var fp := Vector2(g3.x, g3.z)
		if zone_at(fp.x, fp.y) != zi:
			continue
		if higher.hits(fp, r):
			continue
		var rec: Dictionary = q.duplicate()
		rec["f"] = fp
		rec["zone"] = zi
		if rec["species"] != "" and _near_road(fp.x, fp.y, margin):
			rec["species"] = ""
		out.append(rec)
	return out


## Сетка точек с радиусами: есть ли точка ближе max(r, её r).
class _PtGrid:
	var cell := 8.0
	var g := {}
	var maxr := 0.0
	func _init(c: float) -> void:
		cell = c
	func add(p: Vector2, r: float) -> void:
		var k := Vector2i(floori(p.x / cell), floori(p.y / cell))
		if not g.has(k):
			g[k] = []
		g[k].append([p, r])
		maxr = maxf(maxr, r)
	func hits(p: Vector2, r: float) -> bool:
		if g.is_empty():
			return false
		var reach := ceili(maxf(r, maxr) / cell)
		var c := Vector2i(floori(p.x / cell), floori(p.y / cell))
		for dz in range(-reach, reach + 1):
			for dx in range(-reach, reach + 1):
				var l = g.get(c + Vector2i(dx, dz))
				if l == null:
					continue
				for e in l:
					if (e[0] as Vector2).distance_to(p) < maxf(r, float(e[1])):
						return true
		return false


## Все точки зоны (после правил) — для тестов и статистики.
func zone_points(z: TerraPlantZone) -> Array:
	var out := []
	if z.is_empty():
		return out
	var b := z.bounds_frame()
	for cz in range(floori(b.position.y / CHUNK_M), floori((b.end.y - 0.01) / CHUNK_M) + 1):
		for cx in range(floori(b.position.x / CHUNK_M), floori((b.end.x - 0.01) / CHUNK_M) + 1):
			out.append_array(chunk_points(z, ckey(cx, cz)))
	return out


## Вариант зоны: возраст, жизненность, смерть, мутация, зерно — из её разбросов (детерминированно).
func variant_params(zi: int, sp: String, vi: int) -> Dictionary:
	var zd: Dictionary = _zdata(zi)
	var rng := RandomNumberGenerator.new()
	rng.seed = _h(int(zd.get("seed", 1)) * 31 + zi, sp.hash(), vi)
	var ar: Array = zd.get("age", [0.4, 1.0])
	var vr: Array = zd.get("vitality", [0.75, 1.0])
	var age := snappedf(rng.randf_range(float(ar[0]), float(ar[1])), 0.01)
	var vit := snappedf(rng.randf_range(float(vr[0]), float(vr[1])), 0.01)
	var death := 0
	if rng.randf() < float(zd.get("dead", 0.0)):
		# мёртвое: вид смерти — по весам, жизненность — у нуля
		var w: Array = zd.get("death", [1.0, 0.0, 0.0])
		var tot := 0.0
		for x in w:
			tot += float(x)
		var rr := rng.randf() * maxf(1e-6, tot)
		for i in w.size():
			rr -= float(w[i])
			if rr <= 0.0:
				death = i
				break
		vit = snappedf(rng.randf_range(0.0, 0.15), 0.01)
	# мутация: множитель к вероятности вида (1 — как у вида, по зерну; 0 — нет)
	var mk := float(zd.get("mutation", 1.0))
	var mut := -1
	if mk <= 0.0:
		mut = 0
	elif not is_equal_approx(mk, 1.0):
		var base := float(TerraPlantLab.spec(sp).get("aging", {}).get("mutation", 0.03))
		mut = 1 + rng.randi() % 7 if rng.randf() < base * mk else 0
	return {"age": age, "vitality": vit, "death": death, "mutation": mut, "seed": 1 + vi * 7 + zi * 101}


func _vkey(sp: String, v: Dictionary) -> String:
	return "%s|%.2f|%.2f|%d|%d|%d" % [sp, v["age"], v["vitality"], v["seed"], v["death"], v["mutation"]]




# ---------------- построение ----------------

func _process(dt: float) -> void:
	TerraTime.tick()               # 24.11: ветер — terra_time (не TIME)
	var tp := Time.get_ticks_usec()
	_poll_tasks()
	_slow("готовые сборки (_poll_tasks)", tp)
	# угол обзора, высота вида или дальность теней поменялись — дальности LOD заново (раз в 0.5 с)
	_vk_t += dt
	if _vk_t > 0.5:
		_vk_t = 0.0
		var vk := TerraPlant.view_k(self)
		var sd := _sun_dist
		_sun_range()
		if absf(vk - _vk) > _vk * 0.03:
			_apply_lod()
		elif absf(sd - _sun_dist) > 1.0:
			for mi in batch_instances():
				if int(mi.get_meta(&"lod", 0)) < 0:
					_batch_range(mi)
		# деревья по LOD и в кадре — в stats (раз в секунду)
		_vs_t += 1
		if _vs_t % 2 == 0 and int(stats.get("trees", 0)) > 0:
			view_stats()
	# лес достроился — трава ковром под кронами перестраивается (тень)
	var idle := is_idle()
	if idle and not _was_idle and grass != null:
		var r := Rect2()
		var any := false
		for z in zone_nodes():
			if not bool(z.param("carpet")) and not z.is_empty():
				r = z.bounds_forest() if not any else r.merge(z.bounds_forest())
				any = true
		if any:
			grass.invalidate(r.grow(10.0))
	_was_idle = idle
	# зону отпустили — разложить заново (её куски и куски зон под ней на старом и новом месте)
	if not _moved.is_empty():
		var now := Time.get_ticks_msec()
		for z in _moved.keys():
			if not is_instance_valid(z):
				_moved.erase(z)
				continue
			if now - int(_moved[z]["t"]) < SETTLE_MS:
				continue
			_dirty_zone(z)
			_dirty_lower(z, (_moved[z]["rect"] as Rect2).merge(z.bounds_forest()))
			_moved.erase(z)
	if _dirty.is_empty():
		return
	if _road_cache.is_empty() or Engine.get_process_frames() % 60 == 0:
		_gather_roads()
	# куски — пока не истекли ~6 мс кадра (крупные зоны раскладываются за несколько кадров, редактор не замирает)
	var t0 := Time.get_ticks_usec()
	while not _dirty.is_empty() and Time.get_ticks_usec() - t0 < 6000:
		var key: String = _dirty.keys()[0]
		_dirty.erase(key)
		var tb := Time.get_ticks_usec()
		_build_chunk(key)
		_slow("кусок %s" % key, tb)
	if _dirty.is_empty():
		_count()
		changed.emit()


## F4: ключ дерева (оси раскладки зоны, см) — для правок скелета отдельного дерева (TerraPlantZone.tree_edits).
static func tree_key(p: Vector2) -> String:
	return "%d,%d" % [roundi(p.x * 100.0), roundi(p.y * 100.0)]


## F4: дерево леса у точки (глобальные координаты): {zone, key, pos (глобально), species} или пусто. Ищет по раскладке
## (и в пачках, где узлов нет).
func tree_near(gp: Vector3, r := 3.0) -> Dictionary:
	var best := {}
	var bd := r
	var lp := to_local(gp)
	for z in zone_nodes():
		var zf: Transform3D = z.frame()
		var q := zf.affine_inverse() * lp
		var c := Vector2i(floori(q.x / CHUNK_M), floori(q.z / CHUNK_M))
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				for o in chunk_points(z, ckey(c.x + dx, c.y + dz)):
					var p: Vector2 = o["p"]
					var d := Vector2(q.x, q.z).distance_to(p)
					if d < bd and str(o.get("species", "")) != "":
						bd = d
						best = {"zone": z, "key": tree_key(p), "pos": to_global(zf * Vector3(p.x, lp.y, p.y)),
							"species": o["species"], "chunk": ckey(floori(p.x / CHUNK_M), floori(p.y / CHUNK_M))}
	return best


## F4: правки скелета дерева зоны (null — убрать: снова как вырастило, пачкой): сразу на живом дереве, если оно
## есть, иначе — пересобрать его кусок.
func set_tree_edits(z: TerraPlantZone, key: String, edits: Variant) -> void:
	var te := z.tree_edits.duplicate()
	var was := te.has(key)
	if edits == null:
		te.erase(key)
	else:
		te[key] = (edits as Array).duplicate(true)
	z.tree_edits = te
	var pl := tree_node(z, key)
	if pl != null and edits != null and was:
		var arr: Array[Dictionary] = []
		arr.assign(edits)
		pl.bend_edits = arr
		return
	var kk := key.split(",")
	var p := Vector2(float(kk[0]) / 100.0, float(kk[1]) / 100.0)
	var ck := ckey(floori(p.x / CHUNK_M), floori(p.y / CHUNK_M))
	_build_chunk("%d|%s" % [z.get_instance_id(), ck])


## F4: узел TerraPlant дерева зоны по ключу (если построен отдельно).
func tree_node(z: TerraPlantZone, key: String) -> TerraPlant:
	var rec := _rec(z)
	for k in rec["chunks"]:
		var node = rec["chunks"][k]
		if not is_instance_valid(node):
			continue
		for c in (node as Node).get_children():
			if c is TerraPlant and str(c.get_meta(&"forest_tree", "")) == key:
				return c
	return null


func _build_chunk(key: String) -> void:
	var bar := key.find("|")
	var z = instance_from_id(int(key.substr(0, bar)))
	var k := key.substr(bar + 1)
	if z == null or not (z is TerraPlantZone) or (z as Node).get_parent() != self:
		return
	var rec := _rec(z)
	var chunks: Dictionary = rec["chunks"]
	if chunks.has(k):
		var old: Node = chunks[k]
		if is_instance_valid(old):
			old.queue_free()
		chunks.erase(k)
	var holder: Node3D = rec["holder"]
	holder.transform = z.frame()
	rec["built_rect"] = z.bounds_forest()
	var pts := chunk_points(z, k)
	if pts.is_empty() or not build_plants:
		return
	var node := Node3D.new()
	node.name = "c_" + k.replace(",", "_").replace("-", "m")
	holder.add_child(node)
	chunks[k] = node
	var t := terrain()
	var zi: int = pts[0]["zone"]
	var conform := bool(z.param("conform"))
	var coll := bool(z.param("collision"))
	var oy := float(t.local_to_world(Vector3.ZERO)[1]) if t != null else 0.0
	var batch := batched and not conform and not coll
	var groups := {}         ## пачки: ключ варианта → [вид, параметры варианта, [Transform3D…]]
	for q in pts:
		var sp: String = q["species"]
		if sp == "":
			continue
		var vp := variant_params(zi, sp, q["var"])
		var p: Vector2 = q["p"]
		var fp: Vector2 = q["f"]
		var y := 0.0
		if t != null and t.world != null:
			var g := t.local_to_world(Vector3(fp.x, 0.0, fp.y))
			var hh := float(t.world.height_at(g[0], g[2], 0, -1, true))
			if not is_nan(hh):
				# FL9: вода — по месту обитания вида (на суше / у воды / под водой / на воде)
				var hp := habitat_place(habitat(sp), hh, t.water_level_at(g[0], g[2]))     # WT1: по месту
				if is_nan(hp.x):
					continue
				y = hp.x - oy
		var tk := tree_key(p)
		var tedit = z.tree_edits.get(tk)
		if batch and tedit == null:
			var vk0 := _vkey(sp, vp)
			if not groups.has(vk0):
				groups[vk0] = [sp, vp, []]
			var sc := float(q["scale"])
			(groups[vk0][2] as Array).append(Transform3D(Basis(Vector3.UP, float(q["rot"])).scaled(Vector3.ONE * sc),
				Vector3(p.x, y, p.y)))
			continue
		var pl := TerraPlant.new()
		pl.species = sp
		pl.age = vp["age"]
		pl.vitality = vp["vitality"]
		pl.seed = vp["seed"]
		pl.death = vp["death"]
		pl.mutation = vp["mutation"]
		pl.conform_ground = conform
		pl.collision = coll
		pl.position = Vector3(p.x, y, p.y)
		pl.rotation.y = q["rot"]
		pl.scale = Vector3.ONE * float(q["scale"])
		pl.managed_ranges = true
		pl.lod_pixels = lod_pixels
		pl.lod_scale = lod_scale
		pl.shadow_lod = tree_shadow_lod
		pl.season = season
		pl.wind = wind
		pl.set_meta(&"forest_tree", tk)
		var vk := _vkey(sp, vp)
		if tedit != null:
			# F4: дерево с правками скелета — своя сетка, сразу
			var te: Array[Dictionary] = []
			te.assign(tedit)
			pl.bend_edits = te
			node.add_child(pl)
		elif _variants.get(vk, "") == "ready":
			node.add_child(pl)
		else:
			if not _waiting.has(vk):
				_waiting[vk] = []
			_waiting[vk].append([node, pl])
			_start_variant(vk, sp, vp)
	var ntr := 0
	for vk in groups:
		var g: Array = groups[vk]
		ntr += (g[2] as Array).size()
		if _variants.get(vk, "") == "ready":
			_batch_add(node, vk, g[0], g[1], g[2])
		else:
			if not _waiting.has(vk):
				_waiting[vk] = []
			_waiting[vk].append([node, [g[0], g[1], g[2]]])
			_start_variant(vk, g[0], g[1])
	node.set_meta(&"batched_trees", ntr)


## Пачка деревьев варианта в куске (сетки — из кэша TerraPlant). VP1: LOD 0 — клетками по 16 м, LOD 1 — по 32 м,
## LOD 2 — кусок целиком (MultiMesh на клетку: дальность видимости — от её середины, запас — полдиагонали клетки, а не
## куска: подробные сетки не рисуются далеко за своей дальностью); дальности — по размеру на экране, как у TerraPlant.
## Тень — отдельный MultiMesh «только тень» на кусок (сетка LOD tree_shadow_lod, листья крупнее — тень кроны не реже),
## до дальности теней солнц сцены; видимые LOD тень не отбрасывают (tree_shadow_lod = −1 — каждый LOD свою, как было).
const BATCH_CELL := [16.0, 32.0, 64.0]


func _batch_add(node: Node3D, vk: String, sp: String, vp: Dictionary, xfs: Array) -> void:
	if xfs.is_empty() or not is_instance_valid(node):
		return
	var groups: Array = node.get_meta(&"batch_groups", [])
	groups.append([vk, sp, vp, xfs])
	node.set_meta(&"batch_groups", groups)
	_batch_build(node, vk, sp, vp, xfs)


func _batch_build(node: Node3D, vk: String, sp: String, vp: Dictionary, xfs: Array) -> void:
	var opts := {"death": vp["death"], "mutation": vp["mutation"]}
	var meshes := []
	var tris := []
	var H := 10.0
	for lod in 3:
		var c = TerraPlant._mesh_cache.get(TerraPlant.cache_key(sp, vp["age"], vp["vitality"], vp["seed"], lod, opts))
		meshes.append(c["mesh"] if c != null else null)
		tris.append(int((c["stats"] as Dictionary).get("tris", 0)) if c != null else 0)
		if c != null and lod == 0:
			H = maxf(1.0, float((c["stats"] as Dictionary).get("height", 10.0)))
	var sc := 0.0
	for x in xfs:
		sc += (x as Transform3D).basis.get_scale().x
	H *= sc / xfs.size()
	var shadow_lod := tree_shadow_lod
	var vis_cast: int = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow_lod < 0 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# VP2v: воксели дальних деревьев (готовы — с уровня по числу четырёхугольников; нет — строятся в фоне, пока LOD 2)
	var vox := {}
	var vfirst := -1
	var vmeta := {}
	if voxel_far:
		var ck0 := TerraPlant.cache_key(sp, vp["age"], vp["vitality"], vp["seed"], 0, opts)
		vox = TerraPlantVoxels.cache.get(ck0, {})
		if vox.is_empty():
			_start_voxels(vk, sp, vp)
		else:
			vfirst = TerraPlantVoxels.first_level(vox["levels"], tris[2], voxel_tri_k)
			if vfirst >= 0:
				vmeta = {&"vox_from": float(vox["levels"][vfirst]["cell"]) * sc / xfs.size()}
	for lod in 3:
		if meshes[lod] == null:
			continue
		for cell in _batch_cells(xfs, BATCH_CELL[lod]):
			_batch_mmi(node, vk, meshes[lod], cell, lod, H, vis_cast, tris[lod], vmeta if lod == 2 else {})
	if shadow_lod >= 0 and meshes[shadow_lod] != null:
		var sm := _batch_mmi(node, vk, meshes[shadow_lod], xfs, -1, H, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY,
			tris[shadow_lod], vmeta)
		sm.set_instance_shader_parameter(&"leaf_scale", TerraPlant.SHADOW_LEAF_SCALE[shadow_lod])
	if vfirst >= 0:
		var lv: Array = vox["levels"]
		for li in range(vfirst, lv.size()):
			var L: Dictionary = lv[li]
			if L.get("material") == null:
				continue
			var mi := _batch_mmi(node, vk, L["mesh"], xfs, 3, H, GeometryInstance3D.SHADOW_CASTING_SETTING_ON,
				int(L["count"]) * 2, {&"vox_cell": float(L["cell"]) * sc / xfs.size(), &"vox_level": li,
				&"vox_first": li == vfirst, &"vox_last": li == lv.size() - 1}, L["material"], vox["aabb"])
			mi.name = "v%d_%d" % [li, absi(vk.hash()) % 100000]


## Деревья по клеткам cell м (оси куска) → [[Transform3D…], …].
static func _batch_cells(xfs: Array, cell: float) -> Array:
	if cell >= CHUNK_M:
		return [xfs]
	var by := {}
	for x in xfs:
		var o: Vector3 = (x as Transform3D).origin
		var k := Vector2i(floori(o.x / cell), floori(o.z / cell))
		if not by.has(k):
			by[k] = []
		by[k].append(x)
	return by.values()


func _batch_mmi(node: Node3D, vk: String, m: Mesh, xfs: Array, lod: int, H: float, cast: int,
		tris: int, meta := {}, mat: Material = null, aabb := AABB()) -> MultiMeshInstance3D:
	# середина пачки — начало MultiMesh (дальность видимости считается от неё)
	var ctr := Vector3.ZERO
	for x in xfs:
		ctr += (x as Transform3D).origin
	ctr /= xfs.size()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = m
	mm.instance_count = xfs.size()
	var half := 0.0
	for i in xfs.size():
		var x: Transform3D = xfs[i]
		mm.set_instance_transform(i, Transform3D(x.basis, x.origin - ctr))
		half = maxf(half, Vector2(x.origin.x - ctr.x, x.origin.z - ctr.z).length())
	var mi := MultiMeshInstance3D.new()
	mi.name = ("b%d_%d" % [lod, absi(vk.hash()) % 100000]) if lod >= 0 else ("s_%d" % (absi(vk.hash()) % 100000))
	mi.multimesh = mm
	mi.position = ctr
	mi.cast_shadow = cast as GeometryInstance3D.ShadowCastingSetting
	mi.set_meta(&"lod", lod)
	mi.set_meta(&"vk", vk)
	mi.set_meta(&"H", H)
	mi.set_meta(&"half", half + 1.0)
	mi.set_meta(&"tris", tris)
	mi.set_meta(&"terra_plant_lod", true)
	for k in meta:
		mi.set_meta(k, meta[k])
	if mat != null:
		mi.material_override = mat
	if aabb.has_volume():
		# VP2v: сетка вокселей общая (вершины — номера вокселей) — рамка пачки по клеткам дерева
		var box := AABB()
		for i in xfs.size():
			var x: Transform3D = xfs[i]
			var b := Transform3D(x.basis, x.origin - ctr) * aabb
			box = b if i == 0 else box.merge(b)
		mi.custom_aabb = box
	TerraPlant.set_instance_state(mi, {"season": season, "wind": wind})
	node.add_child(mi)
	_batch_range(mi)
	return mi


## Дальности видимости MultiMesh пачки: по размеру на экране (как у TerraPlant) от середины пачки ± её полуразмер.
func _batch_range(mi: MultiMeshInstance3D) -> void:
	var lod: int = mi.get_meta(&"lod", 0)
	var H: float = mi.get_meta(&"H", 10.0)
	var half: float = mi.get_meta(&"half", CHUNK_M * 0.71)
	var ld := TerraPlant.lod_distances(H, _vk, lod_pixels, lod_scale)
	# VP2v: воксели с vb (клетка первого уровня — 2 · voxel_px на экране, не ближе конца LOD 1); LOD 2 и его тень — до vb
	var vb := ld.z
	if mi.has_meta(&"vox_from"):
		vb = clampf(float(mi.get_meta(&"vox_from")) * _vk / (2.0 * voxel_px), ld.y, ld.z)
	if lod >= 3:
		var cw: float = mi.get_meta(&"vox_cell", 1.0)
		var b := cw * _vk / (2.0 * voxel_px)
		var e := cw * _vk / voxel_px
		if bool(mi.get_meta(&"vox_first", false)):
			b = maxf(b, ld.y)
		e = ld.z if bool(mi.get_meta(&"vox_last", false)) else minf(e, ld.z)
		mi.visible = b < e
		mi.visibility_range_begin = maxf(0.0, b - half)
		mi.visibility_range_end = e + half
		mi.visibility_range_begin_margin = TerraPlant.lod_margin(b, H)
		mi.visibility_range_end_margin = TerraPlant.lod_margin(e, H)
		mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		return
	if lod < 0:
		mi.visibility_range_begin = 0.0
		mi.visibility_range_end = minf(vb, _sun_range()) + half
		mi.visibility_range_end_margin = TerraPlant.lod_margin(mi.visibility_range_end, H)
		mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
		return
	var edges := [0.0, ld.x, ld.y, vb]
	mi.visible = lod < 2 or vb > ld.y
	mi.visibility_range_begin = 0.0 if lod == 0 else maxf(0.0, edges[lod] - half)
	mi.visibility_range_end = edges[lod + 1] + half
	mi.visibility_range_begin_margin = 0.0 if lod == 0 else TerraPlant.lod_margin(edges[lod], H)
	mi.visibility_range_end_margin = TerraPlant.lod_margin(edges[lod + 1], H)
	mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF


## Все MultiMesh пачек (видимые LOD и тени).
func batch_instances() -> Array:
	var out := []
	for z in _zs:
		for k in _zs[z]["chunks"]:
			var node: Node = _zs[z]["chunks"][k]
			if not is_instance_valid(node):
				continue
			for c in node.get_children():
				if c is MultiMeshInstance3D and c.has_meta(&"lod"):
					out.append(c)
	return out


## Пачки заново (сменился LOD тени): MultiMesh кусков — из сохранённых групп.
func _rebuild_batches() -> void:
	if not is_inside_tree():
		return
	for z in _zs:
		for k in _zs[z]["chunks"]:
			var node: Node = _zs[z]["chunks"][k]
			if not is_instance_valid(node) or not node.has_meta(&"batch_groups"):
				continue
			_free_batches(node)
			for g in node.get_meta(&"batch_groups"):
				_batch_build(node, g[0], g[1], g[2], g[3])


## MultiMesh пачек куска — сразу (не queue_free): у каждого экземпляра 16 ячеек общего буфера instance-параметров
## Godot (rendering/limits/global_shader_variables/buffer_size), прежние освобождают их до того, как займут новые;
## иначе на кадр перестройки нужно вдвое больше — «Too many instances using shader instance variables» и чужие параметры.
## vk — только пачки этого варианта.
static func _free_batches(node: Node, vk := "") -> void:
	for c in node.get_children():
		if c is MultiMeshInstance3D and (vk == "" or str(c.get_meta(&"vk", "")) == vk):
			node.remove_child(c)
			c.free()


## Дальности LOD заново: деревья-узлы и пачки (порог, множитель, угол обзора или высота вида поменялись).
var _vk := TerraPlant.VIEW_K_DEFAULT
var _vk_t := 0.0
var _vs_t := 0


func _apply_lod() -> void:
	if not is_inside_tree():
		return
	_vk = TerraPlant.view_k(self)
	for p in plants():
		p.lod_pixels = lod_pixels
		p.lod_scale = lod_scale
	for mi in batch_instances():
		_batch_range(mi)


## Дальность теней солнц сцены (как у тени рельефа, O2): раз в 2 с; нет солнц с тенью — 0.
var _sun_t := -100000
var _sun_dist := 0.0


func _sun_range() -> float:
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
		_sun_dist = best
	return _sun_dist


## Сетки варианта (LOD 0–2) — в фоне; готовые — в общий кэш TerraPlant, ждущие деревья — в сцену.
func _start_variant(vk: String, sp: String, vp: Dictionary) -> void:
	if _variants.has(vk):
		return
	_variants[vk] = "building"
	var opts := {"death": vp["death"], "mutation": vp["mutation"]}
	var spec := TerraPlantLab.spec(sp)
	var job := func() -> void:
		# в потоке — только генератор (массивы); сетки, текстуры, материалы — в главном
		var res := []
		for lod in 3:
			res.append(TerraPlantLab.generate_raw(spec, vp["age"], vp["vitality"], vp["seed"], lod, opts))
			TerraPlantLab.prewarm_textures(spec, res[lod])   # 24.11: атласы — здесь, не в главном потоке
		_mutex.lock()
		_results[vk] = [sp, vp, opts, res]
		_mutex.unlock()
	var id := WorkerThreadPool.add_task(job, false, "TerraForest " + vk)
	_tasks[id] = vk


## Лес удаляется (выход из сцены стенда, закрытие сцены) — дождаться фоновых сеток: задача пишет в _results под
## _mutex этого узла (без ожидания — «lock on null» в потоке и зависание при выходе).
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for id in _tasks.keys():
			WorkerThreadPool.wait_for_task_completion(id)
		_tasks.clear()
		for id in _vox_tasks.keys():
			WorkerThreadPool.wait_for_task_completion(id)
		_vox_tasks.clear()


func _poll_tasks() -> void:
	var tpv := Time.get_ticks_usec()
	_poll_voxels()
	_slow("воксельные дальние деревья (_poll_voxels)", tpv)
	if _tasks.is_empty():
		return
	for id in _tasks.keys():
		if not WorkerThreadPool.is_task_completed(id):
			continue
		WorkerThreadPool.wait_for_task_completion(id)
		var vk: String = _tasks[id]
		_tasks.erase(id)
		_mutex.lock()
		var r = _results.get(vk)
		_results.erase(vk)
		_mutex.unlock()
		if r == null:
			continue
		var sp: String = r[0]
		var vp: Dictionary = r[1]
		var spec := TerraPlantLab.spec(sp)
		var tl := Time.get_ticks_usec()
		var parts := []                  # 24.11: из чего состоит долгий шаг (вывод, если дольше SLOW_MS)
		for lod in 3:
			var raw: Dictionary = r[3][lod]
			if raw.is_empty():
				continue
			var tf := Time.get_ticks_usec()
			var m := TerraPlantLab.finish(spec, raw, vp["age"], vp["vitality"], vp["seed"], r[2])
			parts.append("LOD%d сетка %.0f мс" % [lod, (Time.get_ticks_usec() - tf) / 1000.0])
			var ck := TerraPlant.cache_key(sp, vp["age"], vp["vitality"], vp["seed"], lod, r[2])
			TerraPlant._mesh_cache[ck] = {"mesh": m["mesh"], "stats": m["stats"], "root_lines": m.get("root_lines", []),
				"limb_lines": m.get("limb_lines", []), "params": m.get("params", {}), "near": m.get("near", {})}
		_variants[vk] = "ready"
		var tv := Time.get_ticks_usec()
		if voxel_far and not r[3][0].is_empty():
			_start_voxels(vk, sp, vp, r[3][0])
		parts.append("вокс. запуск %.0f мс" % ((Time.get_ticks_usec() - tv) / 1000.0))
		var tw := Time.get_ticks_usec()
		var nw: int = (_waiting.get(vk, []) as Array).size()
		for e in _waiting.get(vk, []):
			if e[1] is Array:
				# пачка
				if is_instance_valid(e[0]):
					_batch_add(e[0], vk, e[1][0], e[1][1], e[1][2])
			elif is_instance_valid(e[0]) and is_instance_valid(e[1]):
				(e[0] as Node).add_child(e[1])
			elif is_instance_valid(e[1]):
				(e[1] as Node).free()
		_waiting.erase(vk)
		parts.append("расстановка %d — %.0f мс" % [nw, (Time.get_ticks_usec() - tw) / 1000.0])
		var tc := Time.get_ticks_usec()
		_count()
		changed.emit()
		parts.append("подсчёт и сигнал %.0f мс" % ((Time.get_ticks_usec() - tc) / 1000.0))
		if (Time.get_ticks_usec() - tl) / 1000.0 >= SLOW_MS:
			print("Terra: лес — вариант %s (%s): %s" % [vk, sp, ", ".join(parts)])
		break   # по варианту за кадр (сборка сеток — в главном потоке)


func _count() -> void:
	var n := 0
	var nch := 0
	for z in _zs:
		for k in _zs[z]["chunks"]:
			var node: Node = _zs[z]["chunks"][k]
			if is_instance_valid(node):
				n += int(node.get_meta(&"batched_trees", 0)) if node.has_meta(&"batched_trees") and int(node.get_meta(&"batched_trees")) > 0 else node.get_child_count()
				nch += 1
	var ready := 0
	for vk in _variants:
		if _variants[vk] == "ready":
			ready += 1
	var pend := 0
	for vk in _waiting:
		for e in _waiting[vk]:
			pend += (e[1][2] as Array).size() if e[1] is Array else 1
	stats = {"trees": n, "variants_ready": ready, "variants_total": _variants.size(), "pending": pend,
		"chunks": nch, "dirty": _dirty.size(), "zones": zone_nodes().size(), "lod": stats.get("lod", [0, 0, 0]),
		"far": stats.get("far", 0), "in_view": stats.get("in_view", 0), "tris_view": stats.get("tris_view", 0)}


## VP1: деревья по полосам LOD (оценка по расстоянию от камеры до дерева и порогам по его высоте) и в кадре:
## {"lod": [LOD 0, 1, 2], "far": дальше LOD 2, "in_view": в пирамиде видимости, "tris_view": треугольников у них
## (по их LOD; без теней и хвоинок вблизи); VP2v: "vox" — вокселями (пачки, voxel_far; в "lod" не входят),
## треугольники — 2 на воксель} — и в stats.
func view_stats(cam: Camera3D = null) -> Dictionary:
	if cam == null and is_inside_tree():
		cam = get_viewport().get_camera_3d()
	var out := {"lod": [0, 0, 0], "far": 0, "in_view": 0, "tris_view": 0, "vox": 0}
	if cam == null:
		return out
	var cp := cam.global_position
	var vk := TerraPlant.camera_view_k(cam)
	var add := func(gp: Vector3, H: float, tris: Array) -> void:
		var ld := TerraPlant.lod_distances(H, vk, lod_pixels, lod_scale)
		var dd := gp.distance_to(cp)
		var lod := 0 if dd < ld.x else (1 if dd < ld.y else (2 if dd < ld.z else 3))
		if lod > 2:
			out["far"] += 1
			return
		out["lod"][lod] += 1
		if dd < H or cam.is_position_in_frustum(gp + Vector3.UP * (H * 0.5)):
			out["in_view"] += 1
			out["tris_view"] += int(tris[lod])
	for p in plants():
		var pl: TerraPlant = p
		var tr := [0, 0, 0]
		for mi in pl._lods:
			var i := int(mi.get_meta(&"lod", 0))
			if i >= 0 and mi.mesh != null:
				tr[i] = _mesh_tris(mi.mesh)
		add.call(pl.global_position, pl.height() * pl.global_transform.basis.get_scale().y, tr)
	for z in _zs:
		for k in _zs[z]["chunks"]:
			var node: Node3D = _zs[z]["chunks"][k]
			if not is_instance_valid(node) or not node.has_meta(&"batch_groups"):
				continue
			var gx := node.global_transform
			for g in node.get_meta(&"batch_groups"):
				var vp: Dictionary = g[2]
				var opts := {"death": vp["death"], "mutation": vp["mutation"]}
				var tr := [0, 0, 0]
				var H := 10.0
				for lod in 3:
					var c = TerraPlant._mesh_cache.get(TerraPlant.cache_key(g[1], vp["age"], vp["vitality"], vp["seed"], lod, opts))
					if c != null:
						tr[lod] = int((c["stats"] as Dictionary).get("tris", 0))
						if lod == 0:
							H = float((c["stats"] as Dictionary).get("height", 10.0))
				var vx: Dictionary = TerraPlantVoxels.cache.get(TerraPlant.cache_key(g[1], vp["age"], vp["vitality"], vp["seed"], 0, opts), {}) if voxel_far else {}
				var vf := TerraPlantVoxels.first_level(vx["levels"], tr[2], voxel_tri_k) if not vx.is_empty() else -1
				for x in g[3]:
					var xf: Transform3D = x
					var sc := xf.basis.get_scale().y
					if vf >= 0:
						# VP2v: дальше начала вокселей — уровень по размеру вокселя на экране
						var gp := gx * xf.origin
						var ld := TerraPlant.lod_distances(H * sc, vk, lod_pixels, lod_scale)
						var dd := gp.distance_to(cp)
						var vb := clampf(float(vx["levels"][vf]["cell"]) * sc * vk / (2.0 * voxel_px), ld.y, ld.z)
						if dd >= vb and dd < ld.z:
							out["vox"] += 1
							if cam.is_position_in_frustum(gp + Vector3.UP * (H * sc * 0.5)):
								out["in_view"] += 1
								var li := vf
								while li < vx["levels"].size() - 1 and float(vx["levels"][li]["cell"]) * sc * vk / dd < voxel_px:
									li += 1
								out["tris_view"] += 2 * int(vx["levels"][li]["count"])
							continue
					add.call(gx * xf.origin, H * sc, tr)
	for k in out:
		stats[k] = out[k]
	return out


static func _mesh_tris(m: Mesh) -> int:
	if m.has_meta(&"tris"):
		return int(m.get_meta(&"tris"))
	var n := 0
	for i in m.get_surface_count():
		var a := m.surface_get_arrays(i)
		var idx = a[Mesh.ARRAY_INDEX]
		n += (idx as PackedInt32Array).size() / 3 if idx != null else (a[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3
	m.set_meta(&"tris", n)
	return n


## VP2v: воксели варианта — в фоне (raw0 — массивы LOD 0 генератора, если уже есть; иначе — заново: генератор
## детерминирован). Атласы карточек — из материалов готовой сетки LOD 0 (главный поток).
func _start_voxels(vk: String, sp: String, vp: Dictionary, raw0 := {}) -> void:
	if _vox.has(vk) or not TerraPlantVoxels.available():
		return
	var opts := {"death": vp["death"], "mutation": vp["mutation"]}
	var ck0 := TerraPlant.cache_key(sp, vp["age"], vp["vitality"], vp["seed"], 0, opts)
	var c0 = TerraPlant._mesh_cache.get(ck0)
	if c0 == null:
		return
	_vox[vk] = "building"
	var atl := TerraPlantVoxels.atlas_inputs(TerraPlantVoxels.mesh_materials(c0["mesh"]))
	var spec := TerraPlantLab.spec(sp)
	var job := func() -> void:
		var raw: Dictionary = raw0 if not raw0.is_empty() else TerraPlantLab.generate_raw(spec, vp["age"], vp["vitality"], vp["seed"], 0, opts)
		var vx := TerraPlantVoxels.voxelize(TerraPlantVoxels.surfaces_input(raw, atl))
		_mutex.lock()
		_vox_results[vk] = vx
		_mutex.unlock()
	var id := WorkerThreadPool.add_task(job, false, "TerraForest voxels " + vk)
	_vox_tasks[id] = [vk, ck0]


func _poll_voxels() -> void:
	for id in _vox_tasks.keys():
		if not WorkerThreadPool.is_task_completed(id):
			continue
		WorkerThreadPool.wait_for_task_completion(id)
		var vk: String = _vox_tasks[id][0]
		var ck0: String = _vox_tasks[id][1]
		_vox_tasks.erase(id)
		_mutex.lock()
		var vx = _vox_results.get(vk)
		_vox_results.erase(vk)
		_mutex.unlock()
		var c0 = TerraPlant._mesh_cache.get(ck0)
		if vx == null or (vx as Dictionary).is_empty() or c0 == null:
			_vox.erase(vk)
			continue
		# уровни, которые не нужны ни при каком voxel_tri_k (вокселей больше 4 × треугольников LOD 2), — не в видеопамять
		var tr2 := _variant_tris(vk, 2)
		TerraPlantVoxels.cache[ck0] = TerraPlantVoxels.build(vx, TerraPlantVoxels.mesh_materials(c0["mesh"]),
			tr2 * 4 if tr2 > 0 else 0)
		_vox[vk] = "ready"
		_rebuild_variant(vk)
		break   # по варианту за кадр


## Треугольников сетки варианта на LOD (из кэша TerraPlant).
func _variant_tris(vk: String, lod: int) -> int:
	var p := vk.split("|")
	if p.size() < 6:
		return 0
	var opts := {"death": int(p[4]), "mutation": int(p[5])}
	var c = TerraPlant._mesh_cache.get(TerraPlant.cache_key(p[0], float(p[1]), float(p[2]), int(p[3]), lod, opts))
	return int((c["stats"] as Dictionary).get("tris", 0)) if c != null else 0


## Пачки кусков, где есть вариант vk, — заново (готовы воксели).
func _rebuild_variant(vk: String) -> void:
	for z in _zs:
		for k in _zs[z]["chunks"]:
			var node: Node = _zs[z]["chunks"][k]
			if not is_instance_valid(node) or not node.has_meta(&"batch_groups"):
				continue
			var has := false
			for g in node.get_meta(&"batch_groups"):
				has = has or g[0] == vk
			if not has:
				continue
			# только пачки этого варианта (у прочих ничего не поменялось — и экземпляры, и ячейки буфера остаются)
			_free_batches(node, vk)
			for g in node.get_meta(&"batch_groups"):
				if g[0] == vk:
					_batch_build(node, g[0], g[1], g[2], g[3])


## Все деревья (TerraPlant) — для дорог, коллизии, статистики.
func plants() -> Array:
	var out := []
	for z in _zs:
		for k in _zs[z]["chunks"]:
			var node: Node = _zs[z]["chunks"][k]
			if is_instance_valid(node):
				for c in node.get_children():
					if c is TerraPlant:
						out.append(c)
	return out


## Готово ли всё (окраска разложена, сетки построены).
func is_idle() -> bool:
	return _dirty.is_empty() and _tasks.is_empty() and _waiting.is_empty() and _moved.is_empty() and _vox_tasks.is_empty() \
		and (trees == null or trees.is_idle())


## 24.11: «сильное подвисание при создании зоны» — долгие шаги леса в главном потоке в вывод (дольше SLOW_MS).
const SLOW_MS := 30.0


static func _slow(what: String, t0_us: int) -> void:
	var ms := (Time.get_ticks_usec() - t0_us) / 1000.0
	if ms >= SLOW_MS:
		print("Terra: лес — %s %.0f мс" % [what, ms])
