@tool
class_name TerraFields
extends RefCounted
## TS5: поля признаков рельефа по тайлам (C++ terracore compute_fields): уклон, экспозиция, кривизны, сток, TWI,
## низины, расстояние до воды, инсоляция, температура. Поля — производные данные: считаются по требованию и
## кэшируются в памяти (не сохраняются), правка рельефа их сбрасывает.
## Считается блоком BLOCK×BLOCK тайлов одного уровня с запасом MARGIN тайлов вокруг (область (B+2M)² тайлов):
## локальные поля внутри блока точные, сток видит водосбор в пределах запаса (на уровне L — ~256·2^L м);
## крупные реки — поле стока грубого уровня (TS6 сочетает уровни). Впадины — иерархически: уровень воды впадин
## уровня L+2 (его блок с запасом покрывает в 16 раз больше) — «пол» заполнения на уровне L, поэтому озеро, которое
## не помещается в запас блока, не обрезается его краем.
## Фон: свой поток; высоты кэшированных тайлов берёт главный поток (снимок массивов), недостающие поток грузит
## сам (TerraWorld.load_tile — потокобезопасно). Готово — сигнал fields_ready(ключи тайлов).

signal fields_ready(keys: Array)

const NAMES := ["slope", "aspect", "curv", "curv_profile", "curv_plan", "flow", "twi", "depression",
	"dist_water", "insolation", "temperature", "lake_level"]
const TITLES := ["Уклон, °", "Экспозиция, ° от севера", "Кривизна ∇²h (+ лощина / − гребень)",
	"Кривизна профильная", "Кривизна плановая", "Водосбор a, м²/м", "Влажность рельефа TWI",
	"Глубина низины, м", "До воды, м", "Инсоляция 0..1", "Температура, °C", "Уровень воды во впадине, м"]
## Диапазоны раскраски по умолчанию (min, max); flow — логарифмически.
const RANGES := [Vector2(0, 60), Vector2(0, 360), Vector2(-0.05, 0.05), Vector2(-0.05, 0.05), Vector2(-0.05, 0.05),
	Vector2(0, 6), Vector2(0, 20), Vector2(0, 5), Vector2(0, 500), Vector2(0, 1), Vector2(-15, 25), Vector2(-500, 3000)]
const F_COUNT := 12
const F_LAKE := 11
const FLOOR_STEP := 2           ## впадины уровня L не ниже впадин уровня L+2 (область там в 16 раз больше)
const BLOCK := 3
const MARGIN := 1
var _margin_override := -1       ## тесты/профиль

var world: TerraWorld
var params := {
	"latitude": 50.0, "water_level": 0.0, "lake_depth": 0.3, "t0": 12.0, "lapse": 0.0065, "sun_temp": 4.0,
	"flow_exp": 1.1, "fill_eps": 0.0001,
}
var last_block_ms := 0.0
var computed_blocks := 0

var _cache := {}                 ## ключ тайла → Array[F_COUNT] PackedFloat32Array
var _queued := {}                ## ключ блока → true
var _queue: Array = []           ## задания [ключ блока, уровень, bx, bz, снимки высот {ключ: массив}]
var _done: Array = []            ## [ключи тайлов, Array полей по тайлам]
var _mutex := Mutex.new()
var _sem := Semaphore.new()
var _thread: Thread = null
var _quit := false
var _epoch := 0                  ## растёт на каждой правке; задание помнит свой — устаревшие поля не кладутся
var _inval := {}                 ## ключ тайла → эпоха последнего сброса
## 13.11: кэш полей ограничен — тайл 257² × 12 полей ≈ 3.2 МБ; без вытеснения рос на 30–90 тайлов с каждым новым
## местом (набор снимков cover — до 3.9 ГБ и падение без памяти). Вытесняются давно не спрошенные (сначала —
## старше idle_ms), пока тайлов больше max_tiles; нужные снова — пересчитываются в потоке.
var max_tiles := 140
var idle_ms := 8000
var _touch := {}                 ## ключ тайла → мс последнего обращения
var _trim_t := 0
var evicted := 0                 ## всего вытеснено (тесты, отладка)
const MAX_QUEUE := 24
var dropped := 0                 ## заданий выброшено из очереди (устарели)


func _init(p_world: TerraWorld = null) -> void:
	world = p_world
	if world != null:
		world.tile_changed.connect(_on_tile_changed)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _thread != null:
		_mutex.lock()
		_quit = true
		_mutex.unlock()
		_sem.post()
		_thread.wait_to_finish()
		_thread = null


## Остановить поток. wait = false — не ждать блока, что считается сейчас (до нескольких секунд): поток с этим
## объектом уходит в «сироты» и присоединяется в кадре, когда закончит (выход из сцены стенда не замирает).
func stop(wait := true) -> void:
	if _thread != null:
		_mutex.lock()
		_quit = true
		_mutex.unlock()
		_sem.post()
		# 24.11: в редакторе — всегда ждать. Дамп падения при закрытии редактора (код -1073741819): поток считал
		# compute_fields, когда terracore.dll уже выгружена. Рельеф уходит из дерева после плагина, «сирота» ждала
		# сборщика (_Reaper), а его добавление — отложенный вызов, при закрытии он не выполняется; поток переживал
		# библиотеку. В игре (выход из сцены стенда) — как было: не ждать, сборщик присоединит.
		var tree := Engine.get_main_loop() as SceneTree
		if wait or Engine.is_editor_hint() or not _thread.is_alive() or tree == null:
			_thread.wait_to_finish()
		else:
			_orphans.append([_thread, self])     # объект жив, пока жив поток
			if _reaper == null or not is_instance_valid(_reaper):
				if tree != null:
					_reaper = _Reaper.new()
					_reaper.name = "TerraFieldsReaper"
					tree.root.add_child.call_deferred(_reaper)
		_thread = null


static var _orphans: Array = []      ## [Thread, TerraFields] — потоки, остановленные без ожидания
static var _reaper: Node = null


## Присоединяет «сирот», когда закончат; при выходе из игры (узел уходит из дерева) — ждёт их.
class _Reaper extends Node:
	func _ready() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS

	func _process(_d: float) -> void:
		if TerraFields._reap(false):
			queue_free()

	func _exit_tree() -> void:
		TerraFields._reap(true)


## true — все присоединены.
static func _reap(block: bool) -> bool:
	for i in range(_orphans.size() - 1, -1, -1):
		var th: Thread = _orphans[i][0]
		if block or not th.is_alive():
			th.wait_to_finish()
			_orphans.remove_at(i)
	return _orphans.is_empty()


## Есть ли потоки, остановленные без ожидания и ещё не завершённые (тесты).
static func orphan_count() -> int:
	return _orphans.size()


static func index_of(name: String) -> int:
	return NAMES.find(name)


func param_array(level: int) -> PackedFloat64Array:
	var p := params
	return PackedFloat64Array([world.spacing_at(level), p["latitude"], p["water_level"], p["lake_depth"], p["t0"],
		p["lapse"], p["sun_temp"], p["flow_exp"], p["fill_eps"]])


## Изменить параметры — все поля пересчитаются.
func set_params(d: Dictionary) -> void:
	for k in d:
		params[k] = d[k]
	clear()


func clear() -> void:
	_mutex.lock()
	_cache.clear()
	_touch.clear()
	_queue.clear()
	_queued.clear()
	_mutex.unlock()


func get_fields(level: int, x: int, z: int) -> Variant:
	var k := TerraWorld.make_key(level, x, z)
	_mutex.lock()
	var f = _cache.get(k)
	if f != null:
		_touch[k] = Time.get_ticks_msec()
	_mutex.unlock()
	return f


## Вытеснить давно не спрошенные тайлы, пока их больше max_tiles (не чаще раза в секунду; главный поток — из request).
func trim(force := false) -> void:
	var now := Time.get_ticks_msec()
	if not force and now - _trim_t < 1000:
		return
	_trim_t = now
	_mutex.lock()
	if _cache.size() > max_tiles:
		var ks := _cache.keys()
		ks.sort_custom(func(a, b): return int(_touch.get(a, 0)) < int(_touch.get(b, 0)))
		var over := _cache.size() - max_tiles
		for k in ks:
			if over <= 0:
				break
			if not force and now - int(_touch.get(k, 0)) < idle_ms:
				break                     # остальные — свежее: все нужны (кэш больше предела — пусть)
			_cache.erase(k)
			_touch.erase(k)
			evicted += 1
			over -= 1
	_mutex.unlock()


func _block_of(x: int, z: int) -> Vector2i:
	return Vector2i(floori(float(x) / BLOCK), floori(float(z) / BLOCK))


## Поставить в очередь расчёт блока с тайлом (level, x, z). Главный поток.
func request(level: int, x: int, z: int) -> void:
	trim()
	var b := _block_of(x, z)
	var bk := TerraWorld.make_key(level, b.x, b.y)
	_mutex.lock()
	var already := _queued.has(bk)
	_mutex.unlock()
	if already:
		return
	var snap := _snapshot(level, b)
	_mutex.lock()
	_queued[bk] = true
	_queue.append([bk, level, b.x, b.y, snap, _epoch])
	# 13.11: очередь — не длиннее MAX_QUEUE: самые старые запросы (камера уже ушла) — прочь; снимок высот задания держит
	# в памяти и выгруженные тайлы. Нужные снова — запросятся заново.
	while _queue.size() > MAX_QUEUE:
		var old: Array = _queue.pop_front()
		_queued.erase(old[0])
		dropped += 1
	_mutex.unlock()
	if _thread == null:
		_quit = false
		_thread = Thread.new()
		_thread.start(_loop, Thread.PRIORITY_LOW)
	_sem.post()


## Снимки высот кэшированных тайлов области (главный поток).
func margin() -> int:
	return _margin_override if _margin_override >= 0 else MARGIN


func _snapshot(level: int, b: Vector2i, with_coarse := true) -> Dictionary:
	var snap := {}
	var mg := margin()
	for z in range(b.y * BLOCK - mg, (b.y + 1) * BLOCK + mg):
		for x in range(b.x * BLOCK - mg, (b.x + 1) * BLOCK + mg):
			var t := world.cached(level, x, z)
			if t != null:
				snap[TerraWorld.make_key(level, x, z)] = t.heights
	if with_coarse:
		var cl := level + FLOOR_STEP
		if cl < world.levels:
			for cb in _coarse_blocks(level, b):
				snap.merge(_snapshot(cl, cb, false))
	return snap


## Тайлы уровня L+FLOOR_STEP под областью блока b уровня L.
func _coarse_tiles(level: int, b: Vector2i) -> Array:
	var mg := margin()
	var r := 1 << FLOOR_STEP
	var out := []
	for z in range(floori(float(b.y * BLOCK - mg) / r), floori(float((b.y + 1) * BLOCK + mg - 1) / r) + 1):
		for x in range(floori(float(b.x * BLOCK - mg) / r), floori(float((b.x + 1) * BLOCK + mg - 1) / r) + 1):
			out.append(Vector2i(x, z))
	return out


func _coarse_blocks(level: int, b: Vector2i) -> Array:
	var out := []
	for c in _coarse_tiles(level, b):
		var cb := _block_of(c.x, c.y)
		if not cb in out:
			out.append(cb)
	return out


## Посчитать блок сейчас (тесты, инспектор). Возвращает поля тайла.
func compute_now(level: int, x: int, z: int) -> Array:
	var b := _block_of(x, z)
	var res := _compute(level, b, _snapshot(level, b), true, _epoch)
	res.append(_epoch)
	_store(res)
	return get_fields(level, x, z)


## Главный поток: забрать готовые блоки, разослать fields_ready. Звать каждый кадр (рендер / редактор).
func poll() -> void:
	_mutex.lock()
	var done := _done.duplicate()
	_done.clear()
	_mutex.unlock()
	for r in done:
		_store(r)


func _store(r: Array) -> void:
	var keys: Array = r[0]
	var fl: Array = r[1]
	var ep: int = r[3]
	var stored := []
	_mutex.lock()
	for i in keys.size():
		if int(_inval.get(keys[i], -1)) > ep:
			continue          # рельеф менялся после снимка — эти поля устарели
		_cache[keys[i]] = fl[i]
		_touch[keys[i]] = Time.get_ticks_msec()
		stored.append(keys[i])
	_queued.erase(r[2])
	_mutex.unlock()
	if not stored.is_empty():
		fields_ready.emit(stored)


func _loop() -> void:
	while true:
		_sem.wait()
		_mutex.lock()
		if _quit:
			_mutex.unlock()
			return
		var job = _queue.pop_back() if not _queue.is_empty() else null    # свежие запросы — первыми
		_mutex.unlock()
		if job == null:
			continue
		var res := _compute(job[1], Vector2i(job[2], job[3]), job[4], true, job[5])
		res.append(job[5])
		_mutex.lock()
		_done.append(res)
		_mutex.unlock()


## [ключи тайлов блока, поля по тайлам, ключ блока]. Потокобезопасно (высоты — из снимка или load_tile).
## with_floor — сначала (если нет в кэше) посчитать грубый уровень L+FLOOR_STEP и взять его впадины как пол.
func _compute(level: int, b: Vector2i, snap: Dictionary, with_floor := true, epoch := 0) -> Array:
	var t0 := Time.get_ticks_usec()
	var floor_tiles := []
	var floor_coords := PackedInt64Array()
	var cl := level + FLOOR_STEP
	if with_floor and cl < world.levels:
		for c in _coarse_tiles(level, b):
			var cf = get_fields(cl, c.x, c.y)
			if cf == null:
				var r := _compute(cl, _block_of(c.x, c.y), snap, false)
				_mutex.lock()
				for i in (r[0] as Array).size():
					if int(_inval.get(r[0][i], -1)) <= epoch:
						_cache[r[0][i]] = r[1][i]
						_touch[r[0][i]] = Time.get_ticks_msec()
				_mutex.unlock()
				cf = get_fields(cl, c.x, c.y)
			if cf != null and (cf as Array).size() > F_LAKE:
				floor_tiles.append(cf[F_LAKE])
				floor_coords.append(c.x)
				floor_coords.append(c.y)
	var tiles := []
	var coords := PackedInt64Array()
	var mg := margin()
	for z in range(b.y * BLOCK - mg, (b.y + 1) * BLOCK + mg):
		for x in range(b.x * BLOCK - mg, (b.x + 1) * BLOCK + mg):
			var k := TerraWorld.make_key(level, x, z)
			var hs = snap.get(k)
			if hs == null:
				var t := world.load_tile(level, x, z)
				hs = t.heights if t != null else PackedFloat32Array()
			tiles.append(hs)
			coords.append(x)
			coords.append(z)
	var out_coords := PackedInt64Array()
	var keys := []
	for z in range(b.y * BLOCK, (b.y + 1) * BLOCK):
		for x in range(b.x * BLOCK, (b.x + 1) * BLOCK):
			out_coords.append(x)
			out_coords.append(z)
			keys.append(TerraWorld.make_key(level, x, z))
	var c := TerraNative.core()
	var fl: Array = c.call("compute_fields", tiles, coords, world.n, out_coords, param_array(level), floor_tiles,
		floor_coords, 1 << FLOOR_STEP) if c != null else []
	if fl.is_empty():
		for k in keys:
			fl.append([])
	last_block_ms = (Time.get_ticks_usec() - t0) / 1000.0
	computed_blocks += 1
	return [keys, fl, TerraWorld.make_key(level, b.x, b.y)]


## Значение поля в точке мира (билинейно); NaN — не посчитано (compute — посчитать сейчас).
func sample(field: int, level: int, x: float, z: float, compute := false) -> float:
	var c := world.tile_coord(level, x, z)
	var f = get_fields(level, c.x, c.y)
	if f == null:
		if not compute:
			return NAN
		f = compute_now(level, c.x, c.y)
	if f == null or (f as Array).size() <= field:
		return NAN
	var arr: PackedFloat32Array = f[field]
	var sp := world.spacing_at(level)
	var u := (x - float(c.x) * world.tile_size(level)) / sp
	var v := (z - float(c.y) * world.tile_size(level)) / sp
	var n := world.n
	var i := clampi(int(u), 0, n - 2)
	var j := clampi(int(v), 0, n - 2)
	var fu := clampf(u - i, 0.0, 1.0)
	var fv := clampf(v - j, 0.0, 1.0)
	var k := j * n + i
	if field == 1:      # экспозиция — ближайший (угол не интерполируется линейно)
		return arr[(j + roundi(fv)) * n + i + roundi(fu)]
	return lerpf(lerpf(arr[k], arr[k + 1], fu), lerpf(arr[k + n], arr[k + n + 1], fu), fv)


## Все поля в точке (инспектор): Dictionary имя → значение (NaN — ещё не готово; запрос ставится в очередь).
func inspect(level: int, x: float, z: float) -> Dictionary:
	var out := {}
	var c := world.tile_coord(level, x, z)
	if get_fields(level, c.x, c.y) == null:
		request(level, c.x, c.y)
	for i in F_COUNT:
		out[NAMES[i]] = sample(i, level, x, z)
	return out


func _on_tile_changed(t: TerraTile) -> void:
	# сбросить поля тайла и соседей в пределах запаса (их область включала этот тайл)
	_mutex.lock()
	_epoch += 1
	var mg := margin()
	for dz in range(-mg, mg + 1):
		for dx in range(-mg, mg + 1):
			var k := TerraWorld.make_key(t.level, t.coord.x + dx, t.coord.y + dz)
			_cache.erase(k)
			_touch.erase(k)
			_inval[k] = _epoch
	_mutex.unlock()
