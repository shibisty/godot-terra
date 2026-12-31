@tool
class_name TerraRules
extends RefCounted
## T5 (M5): правила слоёв — где материал лежит сам, без кисти: по уклону, высоте и полям признаков (TerraFields).
## Правило — поле слоя "rule" в списке TerraLayers (хранится в мире):
##   {on, edge, scale, when: [{field, min, max, soft}]}
## Слой лежит там, где выполнены ВСЕ условия; min / max — null: без этой границы; soft — ширина перехода в единицах
## поля (граница — его середина); edge 0…1 — рваность края, scale — размер пятен, м.
## Слои кладутся по порядку списка: нижний в списке — поверх. Под всеми — основной слой, его правило не читается.
## Кисть сильнее правил: правила решают только за непокрашенную землю («авто»).
##
## Считает terracore compute_zones (старая Terra, TS6a: «колонка слоёв») — одна зона, слой колонки на правило. Выход —
## слова TerraControl по тайлам уровней MIN_LEVEL и грубее; фоном, прежний результат отдаётся до готовности нового.
## Перенесено из старой Terra (ветка old, core/terra_zones.gd) без зон, областей, подсказок кисти и воды.

signal rules_ready(keys: Array)

const KEY := "rule"
const MIN_LEVEL := 1            ## шаг правил — 2 шага мира: края всё равно смешиваются по высоте материала
const MAX_RULES := 15           ## ZoneParams: до 16 слоёв колонки, один — основной
const MAX_CACHE := 600
const BATCH := 4                ## тайлов сразу, каждый — в своём потоке
## Поля, которым хватает отсчётов вокруг точки. Если правилам нужны только они, тайл считается сам, с каймой в отсчёт:
## в десятки раз быстрее блока TerraFields 3×3 с запасом (ПК 31.12: блок — 1.7…6 с, нужен он стоку и низинам).
const LOCAL := ["slope", "height", "curv", "insolation", "temperature"]
## Поля условий: имя → индекс в terracore (0…11 — TerraFields.NAMES, 12 — высота). Экспозиции нет: угол ходит по
## кругу, трапеция его не описывает; для «солнечной стороны» — инсоляция.
const FIELDS := {"slope": 0, "height": 12, "curv": 2, "flow": 5, "twi": 6, "depression": 7, "dist_water": 8,
	"insolation": 9, "temperature": 10}
const TITLES := {"slope": "Уклон, °", "height": "Высота, м", "curv": "Кривизна (+ лощина, − гребень)",
	"flow": "Водосбор, м²/м", "twi": "Влажность рельефа TWI", "depression": "Глубина низины, м",
	"dist_water": "До воды, м", "insolation": "Инсоляция 0…1", "temperature": "Температура, °C"}
## Новое условие: разумные числа для поля (ДОПУЩЕНИЕ: только начальные значения).
const DEFAULTS := {"slope": [30.0, null, 8.0], "height": [500.0, null, 60.0], "curv": [0.01, null, 0.01],
	"flow": [100.0, null, 60.0], "twi": [10.0, null, 2.0], "depression": [0.3, null, 0.3],
	"dist_water": [null, 20.0, 10.0], "insolation": [0.5, null, 0.1], "temperature": [null, 0.0, 2.0]}
## Толщина 2 при полном закрытии с 1: рваность до 0.5 не дырявит слой там, где условие выполнено целиком. Слой закрыт
## наполовину, когда кривая 0.25; smoothstep даёт 0.25 на этой доле перехода — граница попадает точно в min / max.
const THICK := 2.0
const MID := 0.32635

var world: TerraWorld
var fields: TerraFields
var layers: TerraLayers
var active := false
var local_only := false          ## правилам хватает LOCAL
var last_tile_ms := 0.0
var computed_tiles := 0

var _params := {}         ## уровень → PackedFloat64Array
var _sig := PackedFloat64Array()
var _cache := {}          ## ключ → PackedInt32Array
var _order: Array = []
var _want := {}           ## ключ → эпоха
var _epoch := 0
var _task := -1
var _done: Array = []     ## слова тайлов пачки (по номеру); пишет каждый поток свой элемент
var _batch: Array = []    ## [ключи, эпоха]


func _init(w: TerraWorld, f: TerraFields, l: TerraLayers) -> void:
	world = w
	fields = f
	layers = l
	world.tile_changed.connect(_on_tile_changed)
	layers.changed.connect(refresh)
	layers.rules_changed.connect(refresh)
	refresh()


static func available() -> bool:
	var c := TerraNative.core()
	return c != null and c.has_method("compute_zones")


## Новое правило слоя: на крутом.
static func default_rule() -> Dictionary:
	return {"on": true, "edge": 0.5, "scale": 12.0, "when": [condition("slope")]}


static func condition(field: String) -> Dictionary:
	var d: Array = DEFAULTS[field]
	return {"field": field, "min": d[0], "max": d[1], "soft": d[2]}


## Действует ли правило слоя: включено и есть хотя бы одна граница.
static func is_active(l: Dictionary) -> bool:
	var r: Variant = l.get(KEY)
	if not (r is Dictionary) or not r.get("on", false):
		return false
	for c: Dictionary in r.get("when", []):
		if FIELDS.has(c.get("field", "")) and (c.get("min") != null or c.get("max") != null):
			return true
	return false


## Слои с действующими правилами, снизу вверх (не больше MAX_RULES).
static func ruled(ls: TerraLayers) -> Array:
	var out := []
	var b := ls.base()
	if b < 0:
		return out
	for l: Dictionary in ls.list():
		if int(l.get("id", -1)) != b and is_active(l) and out.size() < MAX_RULES:
			out.append(l)
	return out


## Плоский массив для terracore (ZoneParams::parse, версия 4) при шаге spacing.
static func pack(ls: TerraLayers, spacing: float) -> PackedFloat64Array:
	var rs := ruled(ls)
	var n := rs.size() + 1
	var a := PackedFloat64Array([4, 1, n, 1.0, 0.0, 1.0, 0.0, 1.0, 0.0, spacing, 1, 0.0, 9.0, 15.0, 0.5, 0])
	a.append_array([maxi(ls.base(), 0), 100.0, 0.1, 0.0, 50.0, 0.0, 0.0, 0.0, 0])
	for l: Dictionary in rs:
		var r: Dictionary = l[KEY]
		a.append_array([int(l["id"]), THICK, 1.0, clampf(float(r.get("edge", 0.5)), 0.0, 1.0) * 0.5,
			maxf(float(r.get("scale", 12.0)), 0.5), 0.0, 0.0, 0.0])
		var cs := PackedFloat64Array()
		for c: Dictionary in r.get("when", []):
			if not FIELDS.has(c.get("field", "")):
				continue
			var s := maxf(float(c.get("soft", 0.0)), 1e-3)
			var lo: Variant = c.get("min")
			var hi: Variant = c.get("max")
			# сторона без границы — 0, 0 (zone_curve её пропускает)
			cs.append_array([FIELDS[c["field"]],
				float(lo) - MID * s if lo != null else 0.0, float(lo) + (1.0 - MID) * s if lo != null else 0.0,
				float(hi) - (1.0 - MID) * s if hi != null else 0.0, float(hi) + MID * s if hi != null else 0.0, 1.0])
		a.append(cs.size() / 6)
		a.append_array(cs)
	a.append_array([1.0, 0.0, 0])          # одна зона без кривых: вес 1 везде
	for i in n:
		a.append_array([1.0, -1])
	a.append(0)                            # областей нет
	return a


## Правила менялись — всё пересчитать (прежнее отдаётся до готовности нового).
func refresh() -> void:
	active = available() and not ruled(layers).is_empty()
	var sig := pack(layers, 1.0) if active else PackedFloat64Array()
	if sig == _sig:
		return
	_sig = sig
	_params.clear()
	_epoch += 1
	_want.clear()
	local_only = true
	for l: Dictionary in ruled(layers):
		for c: Dictionary in l[KEY]["when"]:
			local_only = local_only and c.get("field", "") in LOCAL
	if active:
		for k: int in _cache:
			_want[k] = _epoch
	else:
		_cache.clear()
		_order.clear()


func covers_level(lv: int) -> bool:
	return active and lv >= MIN_LEVEL and lv < world.levels


## Слова правил тайла или null — ещё не посчитано (запрос ставится).
func get_control(level: int, x: int, z: int) -> Variant:
	if not covers_level(level):
		return null
	var k := TerraWorld.make_key(level, x, z)
	var e: Variant = _cache.get(k)
	if e == null and not _want.has(k):
		_want[k] = _epoch
	return e


func busy() -> bool:
	return _task >= 0 or not _want.is_empty()


## Главный поток, каждый кадр: забрать готовое, поставить следующую пачку.
func poll() -> void:
	if _task >= 0:
		if not WorkerThreadPool.is_group_task_completed(_task):
			return
		WorkerThreadPool.wait_for_group_task_completion(_task)
		_task = -1
		_store([_batch[0], _done, _batch[1]])
	if active and not _want.is_empty():
		_dispatch()


func _store(res: Array) -> void:
	if not active:
		return
	var ready := []
	for i in (res[0] as Array).size():
		var k: int = res[0][i]
		if i >= (res[1] as Array).size() or (res[1][i] as PackedInt32Array).is_empty():
			continue
		if not _cache.has(k):
			_order.append(k)
		_cache[k] = res[1][i]
		# за время расчёта рельеф или правила изменились — запрос новее, остаётся
		if int(_want.get(k, -1)) <= int(res[2]):
			_want.erase(k)
		ready.append(k)
	computed_tiles += ready.size()
	while _order.size() > MAX_CACHE:
		_cache.erase(_order.pop_front())
	if not ready.is_empty():
		rules_ready.emit(ready)


func _dispatch() -> void:
	var level := -1
	var jobs := []
	var jkeys := []
	var keys := _want.keys()
	for i in range(keys.size() - 1, -1, -1):       # свежие запросы — первыми; пачка — один уровень
		var k: int = keys[i]
		var lv := TerraWorld.key_level(k)
		if level >= 0 and lv != level:
			continue
		var x := TerraWorld.key_x(k)
		var z := TerraWorld.key_z(k)
		var t := world.cached(lv, x, z)
		if t == null:
			# тайл выгружен: вернётся — рендер спросит снова, а старые слова больше не верны
			_want.erase(k)
			_cache.erase(k)
			_order.erase(k)
			continue
		if local_only:
			jobs.append(_snapshot(lv, x, z))
		else:
			var f: Variant = fields.get_fields(lv, x, z)
			if f == null:
				fields.request(lv, x, z)
				continue
			jobs.append(_job(f, t.heights, x, z))
		level = lv
		jkeys.append(k)
		if jobs.size() >= BATCH:
			break
	if jobs.is_empty():
		return
	var params := _params_for(level)
	var out := []
	out.resize(jobs.size())
	for i in jobs.size():
		out[i] = PackedInt32Array()
	_done = out
	_batch = [jkeys, _epoch]
	var w := world
	var local := local_only
	var fp := fields.param_array(level)
	_task = WorkerThreadPool.add_group_task(func(i: int) -> void:
		var t0 := Time.get_ticks_usec()
		var job: Array = local_job(w, jobs[i], fp) if local else jobs[i]
		out[i] = TerraNative.core().call("compute_zones", [job], w.n, params)[0][0]
		last_tile_ms = (Time.get_ticks_usec() - t0) / 1000.0, jobs.size(), -1, false, "terra rules")


## Высоты тайла и соседей (главный поток): [уровень, x, z, 9 массивов; нет в кэше — пустой, поток загрузит сам].
func _snapshot(level: int, x: int, z: int) -> Array:
	var hs := []
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var t := world.cached(level, x + dx, z + dz)
			hs.append(t.heights if t != null else PackedFloat32Array())
	return [level, x, z, hs]


## Местные поля тайла — тем же compute_fields, но по нему одному с каймой в отсчёт от соседей. Любой поток.
static func local_job(w: TerraWorld, snap: Array, fp: PackedFloat64Array) -> Array:
	var n := w.n
	var pad := Image.create_empty(n + 2, n + 2, false, Image.FORMAT_RF)
	pad.fill(Color(NAN, 0, 0))
	for k: int in [0, 1, 2, 3, 5, 6, 7, 8, 4]:
		var dx := k % 3 - 1
		var dz := k / 3 - 1
		var hs: PackedFloat32Array = snap[3][k]
		if hs.size() != n * n:
			var t := w.load_tile(snap[0], int(snap[1]) + dx, int(snap[2]) + dz)
			if t == null or t.heights.size() != n * n:
				continue
			hs = t.heights
		# сосед справа: его столбец 0 — наш последний, в кайму идёт столбец 1
		var img := Image.create_from_data(n, n, false, Image.FORMAT_RF, hs.to_byte_array())
		var from := Vector2i(0 if dx == 0 else (n - 2 if dx < 0 else 1), 0 if dz == 0 else (n - 2 if dz < 0 else 1))
		var to := Vector2i(1 if dx == 0 else (0 if dx < 0 else n + 1), 1 if dz == 0 else (0 if dz < 0 else n + 1))
		pad.blit_rect(img, Rect2i(from, Vector2i(n if dx == 0 else 1, n if dz == 0 else 1)), to)
	var res: Array = TerraNative.core().call("compute_fields", [pad.get_data().to_float32_array()], PackedInt64Array([0, 0]),
			n + 2, PackedInt64Array([0, 0]), fp, [], PackedInt64Array(), 1)
	var out := []
	for i in (res[0] as Array).size():
		if not TerraFields.NAMES[i] in LOCAL:
			out.append(PackedFloat32Array())
			continue
		var f := Image.create_from_data(n + 2, n + 2, false, Image.FORMAT_RF, (res[0][i] as PackedFloat32Array).to_byte_array())
		out.append(f.get_region(Rect2i(1, 1, n, n)).get_data().to_float32_array())
	var own: PackedFloat32Array = snap[3][4]
	return _job(out, own, snap[1], snap[2])


## Зона без кривых читает только свой тайл — соседи не нужны.
static func _job(f: Array, heights: PackedFloat32Array, x: int, z: int) -> Array:
	var f9 := []
	var h9 := []
	for i in 9:
		f9.append(f if i == 4 else [])
		h9.append(heights if i == 4 else PackedFloat32Array())
	return [f9, h9, x, z]


func _params_for(level: int) -> PackedFloat64Array:
	if not _params.has(level):
		_params[level] = pack(layers, world.spacing_at(level))
	return _params[level]


## Посчитать тайл сейчас (тесты): слова n×n.
func compute_now(level: int, x: int, z: int) -> PackedInt32Array:
	var t := world.get_tile(level, x, z)
	if t != null and active and local_only:
		return TerraNative.core().call("compute_zones", [local_job(world, _snapshot(level, x, z), fields.param_array(level))],
				world.n, _params_for(level))[0][0]
	var f: Variant = fields.get_fields(level, x, z)
	if f == null:
		f = fields.compute_now(level, x, z)
	if t == null or f == null or not active:
		return PackedInt32Array()
	return TerraNative.core().call("compute_zones", [_job(f, t.heights, x, z)], world.n, _params_for(level))[0][0]


func _on_tile_changed(t: TerraTile) -> void:
	# поля соседей считаются с запасом в тайл — меняются и они (TerraFields._on_tile_changed)
	if not covers_level(t.level):
		return
	_epoch += 1
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var k := TerraWorld.make_key(t.level, t.coord.x + dx, t.coord.y + dz)
			if _cache.has(k) or _want.has(k):
				_want[k] = _epoch


## Дождаться фоновой задачи (выход).
func stop() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_group_task_completion(_task)
		_task = -1


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _task >= 0:
		WorkerThreadPool.wait_for_group_task_completion(_task)
