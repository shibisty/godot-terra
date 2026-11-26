@tool
class_name TerraZones
extends RefCounted
## TS6a: зоны и слои по тайлам — control map правил (что значит «авто» в краске) и сведения о зонах.
## Производные данные (не сохраняются): считаются из полей TerraFields тайла и его соседей 3×3 (C++
## compute_zones, тайлы пачкой параллельно в фоне), кэшируются. Пока пересчёт идёт (правка рельефа, ползунок
## набора) — отдаётся прежний результат, новый приходит сигналом zones_ready(ключи) — рендер перезаливает слоты.
## Уровни: set.level (подробно) … set.level + set.extra_levels (даль).

signal zones_ready(keys: Array)

const MAX_CACHE := 600
const BATCH := 12

var world: TerraWorld
var fields: TerraFields
var zone_set: TerraZoneSet = null
var water_level := -100000.0
var last_batch_ms := 0.0
var last_batch_tiles := 0
var computed_tiles := 0

var _cache := {}         ## ключ → [control PackedInt32Array, info PackedInt32Array, эпоха, неполный (соседи)]
var _order: Array = []   ## ключи в порядке добавления (вытеснение)
var _want := {}          ## ключ → эпоха, для которой нужен (пересчитать)
var _epoch := 0
var _busy := false
var _task := -1
var _result: Array = []  ## [ключи, результаты, эпоха, неполные] — из фоновой задачи
var _mutex := Mutex.new()
var _packed := {}        ## уровень → PackedFloat64Array (параметры для его шага)
var _sig := PackedFloat64Array()
var areas: Array = []    ## области-маски (TerraArea.rule_dict) в мировых м
## WT1 (вода): местный уровень воды тайла (ключ -> PackedFloat32Array n×n, мир м, NaN - нет; пусто - тайл без воды) -
## карта воды аддона «Вода» (озёра, реки, лужи); зоны «берег» / «дно водоёма» - по высоте над местной водой.
var water_source := Callable()
var _area_rects: Array = []  ## Rect2 (с краем) по областям — для частичного пересчёта


func _init(p_world: TerraWorld = null, p_fields: TerraFields = null) -> void:
	world = p_world
	fields = p_fields
	if fields != null:
		fields.fields_ready.connect(_on_fields_ready)
	if world != null:
		world.tile_changed.connect(_on_tile_changed)
		world.tile_layers_changed.connect(_on_tile_changed)    # подсказки кисти — пересчитать зоны (поля те же)


static func available() -> bool:
	var c := TerraNative.core()
	return c != null and c.has_method("compute_zones")


func min_level() -> int:
	return zone_set.level if zone_set != null else 1


func max_level() -> int:
	return mini(min_level() + (zone_set.extra_levels if zone_set != null else 0), world.levels - 1)


func covers_level(lv: int) -> bool:
	return zone_set != null and lv >= min_level() and lv <= max_level()


## Набор / уровень воды; если правила изменились — всё пересчитать (прежнее отдаётся до готовности нового).
## Области (p_areas, null — прежние): если изменились только они — пересчитываются лишь задетые тайлы.
func set_rules(p_set: TerraZoneSet, p_water_level: float, p_areas: Variant = null) -> bool:
	zone_set = p_set
	water_level = p_water_level
	var sig := p_set.pack(1.0, p_water_level) if p_set != null else PackedFloat64Array()
	var new_areas: Array = areas if p_areas == null else p_areas
	var rules_same := sig == _sig
	var areas_same := _areas_equal(areas, new_areas)
	if rules_same and areas_same:
		return false
	var old_rects := _area_rects
	areas = new_areas.duplicate()
	_area_rects = []
	for d in areas:
		_area_rects.append(_rect_of(d))
	_sig = sig
	_packed.clear()
	_epoch += 1
	if rules_same:
		# только области: задетые тайлы — по старым и новым прямоугольникам изменившихся областей
		var dirty: Array = []
		var na := maxi(old_rects.size(), _area_rects.size())
		var oa: Array = _old_areas
		for i in na:
			var ro = old_rects[i] if i < old_rects.size() else null
			var rn = _area_rects[i] if i < _area_rects.size() else null
			if ro != null and rn != null and i < oa.size() and _area_equal(oa[i], areas[i]):
				continue
			if ro != null:
				dirty.append(ro)
			if rn != null:
				dirty.append(rn)
		for k in _cache:
			if _key_hits(k, dirty):
				_want[k] = _epoch
	else:
		for k in _cache:
			_want[k] = _epoch
	_old_areas = areas.duplicate()
	return true


var _old_areas: Array = []


static func _rect_of(d: Dictionary) -> Rect2:
	var poly: PackedFloat64Array = d.get("poly", PackedFloat64Array())
	if poly.size() < 2:
		return Rect2()
	var r := Rect2(poly[0], poly[1], 0, 0)
	for i in range(0, poly.size() - 1, 2):
		r = r.expand(Vector2(poly[i], poly[i + 1]))
	return r


static func _area_equal(a: Dictionary, b: Dictionary) -> bool:
	if a.size() != b.size():
		return false
	for k in a:
		if not b.has(k) or typeof(a[k]) != typeof(b[k]) or a[k] != b[k]:
			return false
	return true


static func _areas_equal(a: Array, b: Array) -> bool:
	if a.size() != b.size():
		return false
	for i in a.size():
		if not _area_equal(a[i], b[i]):
			return false
	return true


func _key_hits(k: int, rects: Array) -> bool:
	var lv := TerraWorld.key_level(k)
	var ts := world.tile_size(lv)
	# тайл с запасом в тайл (размытие баллов «мин. пятно», соседи 3×3)
	var tr := Rect2(TerraWorld.key_x(k) * ts - ts, TerraWorld.key_z(k) * ts - ts, ts * 3.0, ts * 3.0)
	for r in rects:
		if (r as Rect2).intersects(tr, true):
			return true
	return false


func params_for(level: int) -> PackedFloat64Array:
	if not _packed.has(level):
		_packed[level] = zone_set.pack(world.spacing_at(level), water_level, areas)
	return _packed[level]


## control map правил тайла (PackedInt32Array n×n) или null — ещё не посчитано (запрос ставится).
func get_control(level: int, x: int, z: int) -> Variant:
	var e = _entry(level, x, z)
	return e[0] if e != null else null


func get_info(level: int, x: int, z: int) -> Variant:
	var e = _entry(level, x, z)
	return e[1] if e != null else null


func _entry(level: int, x: int, z: int) -> Variant:
	if not covers_level(level) or not available():
		return null
	var k := TerraWorld.make_key(level, x, z)
	var e = _cache.get(k)
	if e == null and not _want.has(k):
		_want[k] = _epoch
	return e


## Главный поток, каждый кадр: забрать готовое, поставить следующую пачку.
func poll() -> void:
	if zone_set == null or not available():
		return
	_mutex.lock()
	var res := _result
	_result = []
	_mutex.unlock()
	if not res.is_empty():
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_busy = false
		_store(res)
	if not _busy:
		_dispatch()


func _store(res: Array) -> void:
	var keys: Array = res[0]
	var out: Array = res[1]
	var ep: int = res[2]
	var partial: Array = res[3]
	var ready := []
	for i in keys.size():
		var k: int = keys[i]
		if i >= out.size() or (out[i] as Array).size() < 2:
			continue
		if not _cache.has(k):
			_order.append(k)
		_cache[k] = [out[i][0], out[i][1], ep, partial[i]]
		if int(_want.get(k, -1)) <= ep:
			_want.erase(k)
		ready.append(k)
	computed_tiles += ready.size()
	while _order.size() > MAX_CACHE:
		var old = _order.pop_front()
		_cache.erase(old)
	if not ready.is_empty():
		zones_ready.emit(ready)


func _dispatch() -> void:
	if _want.is_empty():
		return
	# свежие запросы — первыми; пачка — один уровень (у уровня свой шаг)
	var keys := _want.keys()
	var level := -1
	var jobs := []
	var jkeys := []
	var partial := []
	for i in range(keys.size() - 1, -1, -1):
		var k: int = keys[i]
		var lv := TerraWorld.key_level(k)
		if not covers_level(lv):
			_want.erase(k)
			continue
		if level >= 0 and lv != level:
			continue
		var x := TerraWorld.key_x(k)
		var z := TerraWorld.key_z(k)
		var center = fields.get_fields(lv, x, z)
		if center == null:
			fields.request(lv, x, z)
			continue
		var f9 := []
		var h9 := []
		var s9 := []
		var k9 := []
		var part := false
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				var f = center if dx == 0 and dz == 0 else fields.get_fields(lv, x + dx, z + dz)
				if f == null:
					part = true
					fields.request(lv, x + dx, z + dz)
					f = []
				f9.append(f)
				var t := world.cached(lv, x + dx, z + dz)
				h9.append(t.heights if t != null else PackedFloat32Array())
				s9.append(t.sediment if t != null else PackedFloat32Array())
				k9.append(t.hints.to_int32_array() if t != null and not t.hints.is_empty() else PackedInt32Array())
		level = lv
		jobs.append([f9, h9, x, z, s9, k9, _water9(lv, x, z)])
		jkeys.append(k)
		partial.append(part)
		_want.erase(k)
		if jobs.size() >= BATCH:
			break
	if jobs.is_empty():
		return
	var params := params_for(level)
	var ep := _epoch
	var n := world.n
	_busy = true
	_task = WorkerThreadPool.add_task(func() -> void:
		var t0 := Time.get_ticks_usec()
		var out: Array = TerraNative.core().call("compute_zones", jobs, n, params)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		_mutex.lock()
		last_batch_ms = ms
		last_batch_tiles = jobs.size()
		_result = [jkeys, out, ep, partial]
		_mutex.unlock(), false, "terra zones")


## Посчитать тайл сейчас (тесты, инспектор): поля считаются синхронно, если их нет.
func compute_now(level: int, x: int, z: int) -> Variant:
	if not covers_level(level) or not available():
		return null
	var f9 := []
	var h9 := []
	var s9 := []
	var k9 := []
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var f = fields.get_fields(level, x + dx, z + dz)
			if f == null:
				f = fields.compute_now(level, x + dx, z + dz)
			f9.append(f if f != null else [])
			var t := world.cached(level, x + dx, z + dz)
			if t == null:
				t = world.get_tile(level, x + dx, z + dz)
			h9.append(t.heights if t != null else PackedFloat32Array())
			s9.append(t.sediment if t != null else PackedFloat32Array())
			k9.append(t.hints.to_int32_array() if t != null and not t.hints.is_empty() else PackedInt32Array())
	var out: Array = TerraNative.core().call("compute_zones", [[f9, h9, x, z, s9, k9, _water9(level, x, z)]], world.n, params_for(level))
	if out.is_empty():
		return null
	var k := TerraWorld.make_key(level, x, z)
	if not _cache.has(k):
		_order.append(k)
	_cache[k] = [out[0][0], out[0][1], _epoch, false]
	_want.erase(k)
	return _cache[k]


## Сведения в точке мира (инспектор): {"zones": {имя: вес}, "layers": {имя: толщина м}, "word": слово,
## "dominant": имя} — по полям уровня set.level (без размытия и извилистости). Пусто — поля ещё не готовы.
func inspect(x: float, z: float) -> Dictionary:
	if zone_set == null or not available():
		return {}
	var lv := min_level()
	var vals := PackedFloat32Array()
	vals.resize(TerraFields.F_COUNT + 3)
	for i in TerraFields.F_COUNT:
		vals[i] = fields.sample(i, lv, x, z)
	if is_nan(vals[0]):
		var c := world.tile_coord(lv, x, z)
		fields.request(lv, c.x, c.y)
		return {}
	vals[TerraFields.F_COUNT] = world.height_at(x, z, lv)
	vals[TerraFields.F_COUNT + 1] = NAN
	vals[TerraFields.F_COUNT + 2] = world.sediment_at(x, z, lv)
	var r: Dictionary = TerraNative.core().call("zones_point", vals, x, z, params_for(lv), world.hint_at(x, z, lv))
	var zw := {}
	var best := ""
	var bw := -1.0
	var zn := zone_set.names()
	var pz: PackedFloat32Array = r.get("zones", PackedFloat32Array())
	for i in mini(pz.size(), zn.size()):
		if pz[i] > 0.005:
			zw[zn[i]] = pz[i]
		if pz[i] > bw:
			bw = pz[i]
			best = zn[i]
	var lt := {}
	var pl: PackedFloat32Array = r.get("layers", PackedFloat32Array())
	var li := 0
	for l in zone_set.layers:
		if l == null:
			continue
		if li < pl.size():
			lt[l.name] = pl[li]
		li += 1
	return {"zones": zw, "layers": lt, "word": int(r.get("word", TerraControl.DEFAULT)), "dominant": best}


func _on_fields_ready(keys: Array) -> void:
	# поля тайла пришли / пересчитаны — пересчитать зоны его и соседей, если они уже есть в кэше
	for k in keys:
		var lv := TerraWorld.key_level(k)
		if not covers_level(lv):
			continue
		var x := TerraWorld.key_x(k)
		var z := TerraWorld.key_z(k)
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				var nk := TerraWorld.make_key(lv, x + dx, z + dz)
				if _cache.has(nk):
					_want[nk] = _epoch


func _on_tile_changed(t: TerraTile) -> void:
	# рельеф изменён — зоны тайла и соседей устарели (поля пересчитаются по запросу, прежнее показывается до того)
	if not covers_level(t.level):
		return
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var nk := TerraWorld.make_key(t.level, t.coord.x + dx, t.coord.y + dz)
			if _cache.has(nk):
				_want[nk] = _epoch


## WT1: местный уровень воды 3×3 вокруг тайла (пусто у тайлов без воды).
func _water9(lv: int, x: int, z: int) -> Array:
	var w9 := []
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var a = water_source.call(TerraWorld.make_key(lv, x + dx, z + dz)) if water_source.is_valid() else null
			w9.append(a if a is PackedFloat32Array else PackedFloat32Array())
	return w9


## WT1: карта воды изменилась в тайлах keys - зоны их и соседей пересчитать.
func water_changed(keys: Array) -> void:
	for k in keys:
		var lv := TerraWorld.key_level(k)
		if not covers_level(lv):
			continue
		var x := TerraWorld.key_x(k)
		var z := TerraWorld.key_z(k)
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				var nk := TerraWorld.make_key(lv, x + dx, z + dz)
				if _cache.has(nk):
					_want[nk] = _epoch


## Остановить фоновую задачу (выход).
func stop() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_busy = false


## 24.11: падение при закрытии редактора (код -1073741819, «A Thread object is being destroyed without its completion»):
## объект освобождается, пока его фоновая задача ещё считает. Дождаться её.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
