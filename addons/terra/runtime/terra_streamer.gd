@tool
class_name TerraStreamer
extends Node
## TS1: подгрузка тайлов вокруг цели (камеры/игрока) — на каждом уровне пирамиды квадрат (2·radius + 1)² тайлов,
## т. е. подробно рядом и всё грубее вдаль (кольца как у клипмапа; уровень L покрывает 2^L × больше).
## Чтение и распаковка (или генерация) — в своих потоках загрузки с низким приоритетом (не вытесняют главный
## поток и не зависят от WorkerThreadPool: его ожидание может само взять чужую задачу); главный поток только вставляет
## готовые тайлы в кэш мира и рассылает tile_loaded — в пределах бюджета main_budget_ms за кадр (приёмка TS1:
## рывков > 2 мс нет). Упреждение: желаемый набор считается и для точки «где цель будет через prefetch_s».
## Выгрузка — тайлы дальше radius + keep_margin (гистерезис), изменённые (dirty) не выгружаются.
##
## Порядок загрузки: сначала грубые уровни (сразу есть что показать до горизонта), внутри уровня — от центра.
## Тайлы, которых нет нигде (разреженный мир без генератора), запоминаются и не запрашиваются снова, пока мир не
## изменится (tile_changed).

signal tile_loaded(tile: TerraTile)
signal tile_unloaded(key: int)

@export var target: Node3D = null
@export var radius := 2
@export var keep_margin := 1
@export var min_level := 0
@export var max_level := -1                ## −1 — до верхнего уровня мира
@export var max_jobs := 0                  ## заданий в очереди + в работе; 0 — 2 × потоков (минимум 4)
## Потоков загрузки; 0 — авто: логических процессоров − 2, от 1 до 4. Опыт ПК 20.12 (12 логических, полёт 200 км):
## 11 потоков — пики главного потока до 34 мс, p99 7.6 мс; 4 — p99 1.06, максимум 1.5 мс; 2 — p99 0.89, максимум 4 мс.
@export var threads := 0
@export var main_budget_ms := 1.0
@export var prefetch_s := 2.0
@export var enabled := true

var world: TerraWorld = null:
	set = set_world
var origin: TerraOrigin = null              ## null — локальные координаты = мировые

var _pending := {}                          ## ключ → true (в очереди или в работе)
var _queue: Array = []                      ## ключи в очереди (под _q_mutex), по приоритету
var _q_mutex := Mutex.new()
var _sem := Semaphore.new()
var _threads: Array[Thread] = []
var _quit := false
## Главный поток не ждёт замков, которые держат рабочие потоки (низкий приоритет: на Windows вытесненный рабочий с
## замком задерживал кадр до 15 мс — ПК 19.12): берёт их через try_lock, занято — дело переносится на следующий кадр.
var _need_requeue := false
## Приоритет потоков загрузки (Thread.PRIORITY_*): по умолчанию низкий — игра важнее подгрузки.
var thread_priority := Thread.PRIORITY_LOW
## Выгруженные и ненужные тайлы освобождаются в рабочих потоках (освобождение памяти тайла на главном — пики выгрузки
## до 8 мс на ПК 19.12).
var _grave: Array = []
var _g_mutex := Mutex.new()
var _running := 0                           ## заданий в работе (под _q_mutex)
var _results: Array = []                    ## [ключ, TerraTile | null] — из потоков
var _res_mutex := Mutex.new()
var _absent := {}
var _owned := {}                            ## тайлы, которые вставил стример (только их и выгружает)
var _wanted: Array = []                     ## ключи по приоритету (все уровни: грубые — раньше)
## по уровням: пересчёт уровня — только когда цель или точка упреждения перешли в другой тайл этого уровня
var _lv_sig: Array = []                     ## Vector4i(тайл цели, тайл упреждения) | null
var _lv_items: Array = []                   ## ключи уровня по расстоянию
var _last_pos := Vector2(INF, INF)
var _vel := Vector2.ZERO
var _frames := 0
var _cursor := 0                            ## _wanted[0.._cursor) уже загружены или отсутствуют
var _owned_lv: Array = []                   ## по уровням: Dictionary ключ → true (те же, что в _owned)
var _unload_lv := {}                        ## уровни, где набор сменился: пройти по их тайлам (можно за несколько кадров)

# статистика
var frame_us := 0                           ## время _process в этом кадре, мкс
var frame_us_max := 0
var hist_us := PackedInt32Array()           ## последние 600 кадров
## разбор долгих кадров (> 2 мс): сколько раз каждая часть была самой долгой и её максимум, мкс;
## части: recalc, submit, apply, unload; applied — тайлов вставлено в самом долгом кадре
var slow_parts := {}
var slow_applied_max := 0
var _applied := 0
var jobs_done := 0
var loaded_total := 0
var unloaded_total := 0
var world_x := 0.0                          ## мировая позиция цели (float64)
var world_z := 0.0


func set_world(w: TerraWorld) -> void:
	if world != null and world.tile_changed.is_connected(_on_tile_changed):
		world.tile_changed.disconnect(_on_tile_changed)
	clear()
	world = w
	if world != null:
		world.tile_changed.connect(_on_tile_changed)


func _exit_tree() -> void:
	stop_threads()


func _start_threads() -> void:
	if not _threads.is_empty():
		return
	_quit = false
	var nt := threads if threads > 0 else auto_threads()
	for i in nt:
		var th := Thread.new()
		th.start(_thread_loop, thread_priority)
		_threads.append(th)


static func auto_threads() -> int:
	return clampi(OS.get_processor_count() - 2, 1, 4)


func stop_threads() -> void:
	wait_jobs()
	_q_mutex.lock()
	_quit = true
	_q_mutex.unlock()
	for th in _threads:
		_sem.post()
	for th in _threads:
		th.wait_to_finish()
	_threads.clear()


func _thread_loop() -> void:
	while true:
		_sem.wait()
		_g_mutex.lock()
		var g := _grave
		_grave = []
		_g_mutex.unlock()
		g.clear()
		_q_mutex.lock()
		if _quit:
			_q_mutex.unlock()
			return
		if _queue.is_empty():
			_q_mutex.unlock()
			continue
		var k: int = _queue.pop_front()
		_running += 1
		_q_mutex.unlock()
		var t := world.load_tile(TerraWorld.key_level(k), TerraWorld.key_x(k), TerraWorld.key_z(k))
		_res_mutex.lock()
		_results.append([k, t])
		_res_mutex.unlock()
		_q_mutex.lock()
		_running -= 1
		_q_mutex.unlock()


func top_level() -> int:
	return world.levels - 1 if max_level < 0 else mini(max_level, world.levels - 1)


## Мировая позиция цели (x, z) — float64.
func target_world() -> Vector2:
	var p := target.global_position if target != null else Vector3.ZERO
	if origin != null:
		world_x = origin.world_x(p.x)
		world_z = origin.world_z(p.z)
	else:
		world_x = p.x
		world_z = p.z
	# Vector2 — float32; для расчёта колец (тайлы ≥ сотен м) точности хватает, точные числа — world_x / world_z
	return Vector2(world_x, world_z)


func _process(delta: float) -> void:
	if not enabled or world == null:
		return
	update(delta)


## Один шаг: пересчёт желаемого набора, запуск задач, применение готовых, выгрузка. Можно звать вручную (тесты).
func update(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	target_world()
	if _last_pos.x != INF and delta > 0.0:
		_vel = _vel.lerp((Vector2(world_x - _last_pos.x, world_z - _last_pos.y)) / delta, 0.2)
	_last_pos = Vector2(world_x, world_z)
	_recalc(world_x, world_z)
	_frames += 1
	if _frames % 60 == 0:
		_cursor = 0              # раз в секунду — перепроверить всё (тайл могли выгрузить снаружи)
	var t1 := Time.get_ticks_usec()
	_submit()
	_bury()
	var t2 := Time.get_ticks_usec()
	_applied = 0
	_apply(t0)
	var t3 := Time.get_ticks_usec()
	_unload(t0)
	frame_us = Time.get_ticks_usec() - t0
	if frame_us > 2000:
		var parts := {"recalc": t1 - t0, "submit": t2 - t1, "apply": t3 - t2, "unload": t0 + frame_us - t3}
		var worst := "recalc"
		for p in parts:
			if parts[p] > parts[worst]:
				worst = p
		var e: Array = slow_parts.get(worst, [0, 0])
		slow_parts[worst] = [e[0] + 1, maxi(e[1], parts[worst])]
		slow_applied_max = maxi(slow_applied_max, _applied)
	frame_us_max = maxi(frame_us_max, frame_us)
	hist_us.append(frame_us)
	if hist_us.size() > 600:
		hist_us = hist_us.slice(hist_us.size() - 600)


func _reset_levels() -> void:
	var nl := world.levels if world != null else 0
	_lv_sig.resize(nl)
	_lv_sig.fill(null)
	_lv_items.resize(nl)
	_owned_lv.resize(nl)
	for i in nl:
		_lv_items[i] = []
		if _owned_lv[i] == null:
			_owned_lv[i] = {}
	_wanted.clear()
	_cursor = 0


## Тайл в квадрате r (по Чебышёву) вокруг тайла цели или точки упреждения своего уровня.
func _near(k: int, r: int) -> bool:
	var lv := TerraWorld.key_level(k)
	if lv >= _lv_sig.size() or _lv_sig[lv] == null:
		return false
	var sig: Vector4i = _lv_sig[lv]
	var x := TerraWorld.key_x(k)
	var z := TerraWorld.key_z(k)
	return (absi(x - sig.x) <= r and absi(z - sig.y) <= r) or (absi(x - sig.z) <= r and absi(z - sig.w) <= r)


func _wants(k: int) -> bool:
	return _near(k, radius)


func _keeps(k: int) -> bool:
	return _near(k, radius + keep_margin)


func _recalc(x: float, z: float) -> void:
	if _lv_sig.size() != world.levels:
		_reset_levels()
	var px := x + _vel.x * prefetch_s
	var pz := z + _vel.y * prefetch_s
	var top := top_level()
	var changed := false
	for lv in range(top, min_level - 1, -1):
		var c := world.tile_coord(lv, x, z)
		var pc := world.tile_coord(lv, px, pz)
		var sig := Vector4i(c.x, c.y, pc.x, pc.y)
		if _lv_sig[lv] == sig:
			continue
		_lv_sig[lv] = sig
		changed = true
		_unload_lv[lv] = true
		_recalc_level(lv, c, pc)
	if changed:
		_cursor = 0
		_requeue()
		_wanted.clear()
		for lv in range(top, min_level - 1, -1):
			_wanted.append_array(_lv_items[lv])


## Смещения (dx, dz) квадрата radius по возрастанию расстояния — считаются один раз.
var _offsets: Array = []
var _offsets_r := -1


func _ordered_offsets() -> Array:
	if _offsets_r != radius:
		var a := []
		for dz in range(-radius, radius + 1):
			for dx in range(-radius, radius + 1):
				a.append(Vector2i(dx, dz))
		a.sort_custom(func(p, q): return p.length_squared() < q.length_squared())
		_offsets = a
		_offsets_r = radius
	return _offsets


func _recalc_level(lv: int, c: Vector2i, pc: Vector2i) -> void:
	var keys := []
	var lvbits := lv << 58
	var m := (1 << 29) - 1
	for off in _ordered_offsets():
		keys.append(lvbits | (((c.x + off.x) & m) << 29) | ((c.y + off.y) & m))
	if pc != c:
		for off in _ordered_offsets():
			var x: int = pc.x + off.x
			var z: int = pc.y + off.y
			if absi(x - c.x) > radius or absi(z - c.y) > radius:
				keys.append(lvbits | ((x & m) << 29) | (z & m))
	_lv_items[lv] = keys


func _submit() -> void:
	_start_threads()
	if not _q_mutex.try_lock():
		return
	if _need_requeue:
		_requeue_locked()
	_q_mutex.unlock()
	var mj := max_jobs if max_jobs > 0 else maxi(4, _threads.size() * 2)
	if _pending.size() >= mj:
		return
	var add := []
	var i := _cursor
	while i < _wanted.size() and _pending.size() + add.size() < mj:
		var k: int = _wanted[i]
		i += 1
		var have := world.cached_by_key(k)
		if have != null and not _owned.has(k):
			_adopt(have)             # загружен кем-то другим (запрос высоты, редактор) — показать и вести как свой
		if _absent.has(k) or have != null:
			if i - 1 == _cursor:
				_cursor = i          # всё до курсора уже есть — дальше не проверять каждый кадр
			continue
		if _pending.has(k):
			continue
		add.append(k)
	if add.is_empty():
		return
	if not _q_mutex.try_lock():
		return
	if _need_requeue:
		_requeue_locked()
	_queue.append_array(add)
	_q_mutex.unlock()
	for k in add:
		_pending[k] = true
		_sem.post()


func _adopt(t: TerraTile) -> void:
	var k := t.key()
	_owned[k] = true
	_owned_lv[TerraWorld.key_level(k)][k] = true
	tile_loaded.emit(t)


## Набор сменился: снять из очереди то, что ещё не начато (заново поставит _submit в новом порядке).
func _requeue() -> void:
	_need_requeue = true


func _requeue_now() -> void:
	_q_mutex.lock()
	_requeue_locked()
	_q_mutex.unlock()


func _requeue_locked() -> void:
	for k in _queue:
		_pending.erase(k)
	_queue.clear()
	_need_requeue = false


## Отдать тайлы на освобождение рабочему потоку.
var _to_bury: Array = []


func _bury() -> void:
	if _to_bury.is_empty() or _threads.is_empty():
		return
	if not _g_mutex.try_lock():
		return
	_grave.append_array(_to_bury)
	_g_mutex.unlock()
	_to_bury.clear()
	_sem.post()


func _apply(t0: int) -> void:
	var budget := int(main_budget_ms * 1000.0)
	while true:
		if not _res_mutex.try_lock():
			break
		var r = _results.pop_front() if not _results.is_empty() else null
		_res_mutex.unlock()
		if r == null:
			break
		var k: int = r[0]
		_pending.erase(k)
		jobs_done += 1
		var t: TerraTile = r[1]
		if t == null:
			_absent[k] = true
		elif _keeps(k) and world.cached_by_key(k) == null:
			world.insert(t)
			_applied += 1
			_owned[k] = true
			_owned_lv[TerraWorld.key_level(k)][k] = true
			loaded_total += 1
			tile_loaded.emit(t)
		else:
			_to_bury.append(t)
		if Time.get_ticks_usec() - t0 > budget:
			break


func _unload(t0: int) -> void:
	if _unload_lv.is_empty():
		return
	var budget := int(main_budget_ms * 1000.0) * 3 / 2
	var n := 0
	for lv in _unload_lv.keys():
		var owned: Dictionary = _owned_lv[lv]
		var complete := true
		for k in owned.keys():
			if _keeps(k):
				continue
			owned.erase(k)
			_owned.erase(k)
			var dead := world.cached_by_key(k)
			if world.evict(k):
				if dead != null:
					_to_bury.append(dead)
				unloaded_total += 1
				tile_unloaded.emit(k)
			# изменённый (dirty) не выгружается — им теперь владеет редактор
			n += 1
			if n >= 32 or Time.get_ticks_usec() - t0 > budget:
				complete = false
				break
		if complete:
			_unload_lv.erase(lv)
		else:
			break


func _on_tile_changed(tile: TerraTile) -> void:
	_absent.erase(tile.key())
	_cursor = 0


## Дождаться всех задач (выход, смена мира).
func wait_jobs() -> void:
	_requeue_now()
	while true:
		_q_mutex.lock()
		var busy := _running > 0
		_q_mutex.unlock()
		if not busy:
			break
		OS.delay_usec(200)
	_pending.clear()
	_res_mutex.lock()
	_results.clear()
	_res_mutex.unlock()


## Выгрузить всё своё (смена мира/телепорт без сохранения позиции).
func clear() -> void:
	wait_jobs()
	if world != null:
		for k in _owned:
			if world.evict(k):
				tile_unloaded.emit(k)
	_owned.clear()
	_owned_lv.clear()
	_unload_lv.clear()
	_absent.clear()
	_reset_levels()


# ---------------- состояние ----------------

## Доля желаемых тайлов, которые уже в кэше (1 — всё загружено). level −1 — все уровни.
func coverage(level := -1) -> float:
	var need := 0
	var have := 0
	for k in _wanted:
		if level >= 0 and TerraWorld.key_level(k) != level:
			continue
		if _absent.has(k):
			continue
		need += 1
		if world.cached_by_key(k) != null:
			have += 1
	return 1.0 if need == 0 else float(have) / need


func pending_count() -> int:
	return _pending.size()


func owned_count() -> int:
	return _owned.size()


func loaded_per_level() -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(world.levels)
	out.fill(0)
	for k in _owned:
		out[TerraWorld.key_level(k)] += 1
	return out


## Процентиль времени кадра стримера по истории, мкс.
func percentile_us(p: float) -> int:
	if hist_us.is_empty():
		return 0
	var a := hist_us.duplicate()
	a.sort()
	return a[clampi(int(p * (a.size() - 1)), 0, a.size() - 1)]


func reset_stats() -> void:
	frame_us_max = 0
	slow_parts.clear()
	slow_applied_max = 0
	hist_us.clear()
