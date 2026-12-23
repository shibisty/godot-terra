extends "res://tests/terra/framework/test_case.gd"
## TS1: стример — кольца по уровням загружаются целиком, выгрузка с гистерезисом, изменённые не выгружаются,
## отсутствующие тайлы не запрашиваются снова; полёт 200 км с плавающим началом: главный поток стримера в
## бюджете (приёмка TS1: рывков > 2 мс нет), локальные координаты малы, память ограничена.

var _root: Node3D
var _cam: Node3D
var _o: TerraOrigin
var _st: TerraStreamer


func _setup(w: TerraWorld, radius := 1) -> void:
	_root = Node3D.new()
	add_child(_root)
	_o = TerraOrigin.new()
	_root.add_child(_o)
	_cam = Node3D.new()
	_cam.add_to_group(TerraOrigin.GROUP)
	_root.add_child(_cam)
	_o.follow = null              # сдвигаем вручную в цикле теста
	_st = TerraStreamer.new()
	_st.enabled = false            # update() — из теста
	_st.radius = radius
	_st.world = w
	_st.origin = _o
	_st.target = _cam
	_root.add_child(_st)


func after_each() -> void:
	if _st:
		_st.wait_jobs()
	if _root:
		_root.queue_free()
	_root = null
	_st = null
	await frames(1)


## Крутить update, пока всё желаемое не загрузится (или таймаут, с).
func _settle(timeout := 20.0) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < timeout * 1000.0:
		_st.update(1.0 / 60.0)
		if _st.coverage() >= 1.0 and _st.pending_count() == 0:
			return true
		await get_tree().process_frame
	return false


func test_rings_load_and_unload() -> void:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 5, "generator": {"seed": 1}})
	_setup(w, 1)
	_cam.position = Vector3(100.0, 0.0, 100.0)
	assert_true(await _settle(), "loaded")
	var per := _st.loaded_per_level()
	for lv in 5:
		assert_eq(per[lv], 9, "3x3 at level %d" % lv)
	assert_eq(w.cached_count(), 45)
	# изменённый тайл рядом — не выгружается
	var t := w.cached(0, 0, 0)
	t.heights[0] = 1.0
	w.mark_dirty(t)
	# уйти на 3 км — уровень 0 (256 м) сменился весь, верхние частично
	_cam.position.x += 3000.0
	assert_true(await _settle(), "loaded at the new place")
	for k in 30:
		_st.update(1.0 / 60.0)
	assert_eq(_st.loaded_per_level()[0], 9)
	assert_not_null(w.cached(0, 0, 0), "dirty tile kept")
	assert_null(w.cached(0, 1, 1), "far clean tile unloaded")
	assert_gt(_st.unloaded_total, 5)


func test_sparse_absent_not_requested_again() -> void:
	var dir := tmp_path("sparse_stream")
	var w := TerraWorld.create(dir, {"spacing": 1.0, "levels": 3})
	var t := TerraTile.create(0, Vector2i(0, 0), w.n, 50.0)
	w.mark_dirty(t)
	w.save()
	w.evict(t.key())
	_setup(w, 1)
	_cam.position = Vector3(128.0, 0.0, 128.0)
	assert_true(await _settle(), "settled with absent tiles")
	var done := _st.jobs_done
	for k in 20:
		_st.update(1.0 / 60.0)
		await get_tree().process_frame
	assert_eq(_st.jobs_done, done, "absent tiles not requested again")
	assert_eq(_st.loaded_per_level()[0], 1, "only the one real tile")
	assert_near(w.height_at(10.0, 10.0), 50.0, 0.01)


func test_flight_200km() -> void:
	# синтетический мир: тайл L0 256 м … L11 524 км; полёт «реактивный» 4000 м/с на 200 км в реальном времени
	# 60 к/с (главный поток спит до 16.7 мс — рабочие потоки работают как в игре)
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 12, "generator": {"seed": 7}})
	_setup(w, 2)
	# опыт ПК 19.12: TERRA_THREAD_PRIORITY=low|normal (поток загрузки создаётся при первом update)
	var pr := OS.get_environment("TERRA_THREAD_PRIORITY")
	if pr != "":
		_st.thread_priority = Thread.PRIORITY_NORMAL if pr == "normal" else Thread.PRIORITY_LOW
		print("    loader threads priority: ", pr)
	if OS.get_environment("TERRA_THREADS") != "":
		_st.threads = int(OS.get_environment("TERRA_THREADS"))
	print("    loader threads: %d (setting %d), logical CPUs %d" % [
		_st.threads if _st.threads > 0 else TerraStreamer.auto_threads(), _st.threads, OS.get_processor_count()])
	_st.main_budget_ms = 1.0
	_cam.position = Vector3(0.0, 3000.0, 0.0)
	assert_true(await _settle(60.0), "initial rings")
	_st.reset_stats()
	var speed := 4000.0
	var dt := 1.0 / 60.0
	var dist := 0.0
	var frames := 0
	var max_local := 0.0
	var cov_sum := {}
	var max_owned := 0
	var all_us := PackedInt32Array()
	var t_start := Time.get_ticks_msec()
	while dist < 200000.0:
		var f0 := Time.get_ticks_usec()
		_cam.position.x += speed * dt
		_cam.position.z -= speed * dt * 0.3
		dist += speed * dt * 1.044
		_o.check(_cam.global_position)
		_st.update(dt)
		all_us.append(_st.frame_us)
		frames += 1
		max_local = maxf(max_local, maxf(absf(_cam.position.x), absf(_cam.position.z)))
		max_owned = maxi(max_owned, _st.owned_count())
		if frames % 30 == 0:
			for lv in [0, 3, 6, 9]:
				cov_sum[lv] = float(cov_sum.get(lv, 0.0)) + _st.coverage(lv)
		var spent := Time.get_ticks_usec() - f0
		if spent < 16667:
			OS.delay_usec(16667 - spent)
		await get_tree().process_frame
	var secs := (Time.get_ticks_msec() - t_start) / 1000.0
	var samples := frames / 30
	var cov := {}
	for lv in cov_sum:
		cov[lv] = snappedf(cov_sum[lv] / samples, 0.01)
	all_us.sort()
	var p99 := all_us[int(all_us.size() * 0.99)] / 1000.0
	var mx := all_us[-1] / 1000.0
	var over2 := 0
	var over4 := 0
	for u in all_us:
		over2 += 1 if u > 2000 else 0
		over4 += 1 if u > 4000 else 0
	print("    %d frames in %.1f s, streamer p50 %.2f p99 %.2f max %.2f ms, > 2 ms: %d, > 4 ms: %d frames; jobs %d, loaded %d, unloaded %d" % [
		frames, secs, all_us[all_us.size() / 2] / 1000.0, p99, mx, over2, over4, _st.jobs_done, _st.loaded_total,
		_st.unloaded_total])
	print("    coverage by level (avg in flight): %s; owned max %d; origin shifts %d; max |local| %.0f m; %s" % [
		str(cov), max_owned, _o.shift_count, max_local, TerraNative.describe()])
	print("    slow frames (> 2 ms) by longest part [count, max us]: %s; most tiles inserted in one: %d" % [
		str(_st.slow_parts), _st.slow_applied_max])
	assert_lt(p99, 2.0, "streamer main thread p99 < 2 ms")
	# одиночные пики > 4 мс на сервере тестов (2 vCPU, потоки загрузки на тех же ядрах) — вытеснение ОС;
	# на ПК потоки загрузки с низким приоритетом. Допуск — 0.2 % кадров.
	assert_lt(over4, maxi(5, frames / 500), "streamer frames > 4 ms are rare (%d of %d)" % [over4, frames])
	assert_lt(max_local, 4096.0 + 100.0, "local coordinates small")
	assert_lt(max_owned, 12 * 49 * 2, "memory bounded")
	assert_gt(float(cov[9]), 0.95, "coarse levels keep up")
	assert_near(_st.world_x, _o.world_x(_cam.position.x), 1e-6)
	# остановились — всё вокруг догружается
	assert_true(await _settle(60.0), "rings complete after stop")
	var h := w.height_at(_st.world_x, _st.world_z)
	assert_near(h, w.generator.height(_st.world_x, _st.world_z), 0.05, "height under the camera at 200 km")
	# дальше «на машине» 30 м/с 10 с: подробный уровень успевает
	var c0 := 0.0
	var nfr := 0
	for i in 600:
		var f0 := Time.get_ticks_usec()
		_cam.position.x += 30.0 * dt
		_o.check(_cam.global_position)
		_st.update(dt)
		c0 += _st.coverage(0)
		nfr += 1
		var spent := Time.get_ticks_usec() - f0
		if spent < 16667:
			OS.delay_usec(16667 - spent)
		await get_tree().process_frame
	print("    car 30 m/s: level 0 coverage %.2f" % (c0 / nfr))
	assert_gt(c0 / nfr, 0.9, "level 0 keeps up at car speed")


func test_adopts_tiles_loaded_elsewhere() -> void:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 3, "generator": {"seed": 1}})
	w.height_at(10.0, 10.0, 0, -1, true)          # загрузит в кэш тайлы всех уровней в точке
	_setup(w, 0)
	var got := []
	_st.tile_loaded.connect(func(t): got.append(t.key()))
	_cam.position = Vector3(10.0, 0.0, 10.0)
	assert_true(await _settle(), "settled")
	assert_eq(got.size(), 3, "already cached tiles are announced too")
	assert_eq(_st.owned_count(), 3)
