extends "res://tests/framework/test_case.gd"
## TS2: высоты на GPU (TerraGpuHeights) — CPU-копия выборки шейдера даёт те же высоты, что мир, на всех уровнях и
## после сдвига окна/начала; незаполненный слот — уровень грубее, нигде — NaN. Узел TerraRenderer: экземпляры
## MultiMesh, униформы, время CPU.


func _world() -> TerraWorld:
	return TerraWorld.create_memory({"spacing": 1.0, "levels": 6, "generator": {"seed": 5}})


func _load_ring(w: TerraWorld, x: float, z: float, r := 1) -> void:
	for lv in w.levels:
		var c := w.tile_coord(lv, x, z)
		for dz in range(-r, r + 1):
			for dx in range(-r, r + 1):
				w.get_tile(lv, c.x + dx, c.y + dz)


func test_shader_sampling_matches_world() -> void:
	var w := _world()
	var x := 1500.0
	var z := -700.0
	_load_ring(w, x, z)
	var g := TerraGpuHeights.new(w)
	g.max_blits_per_frame = 100
	g.max_layers_per_frame = 100
	g.update(x, z)
	var ox := 1024.0
	var oz := -1024.0
	var u := g.uniforms(ox, oz)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	var worst := 0.0
	for k in 300:
		var px := x + rng.randf_range(-250.0, 250.0)
		var pz := z + rng.randf_range(-250.0, 250.0)
		var lv := rng.randi_range(0, 3)
		var want := w.height_at(px, pz, lv)
		var got := g.sample_like_shader(u, px - ox, pz - oz, lv)
		worst = maxf(worst, absf(want - got))
	assert_lt(worst, 0.01, "shader sampling = world.height_at")
	# вне окна уровня 0 — берётся уровень 1 (там тоже данные генератора)
	var far_x := x + 900.0
	var got1 := g.sample_like_shader(u, far_x - ox, z - oz, 0)
	assert_near(got1, w.height_at(far_x, z, 1), 0.01, "outside the level-0 window - level 1")


func test_window_moves_and_stale_slots() -> void:
	var w := _world()
	_load_ring(w, 100.0, 100.0)
	var g := TerraGpuHeights.new(w)
	g.max_blits_per_frame = 100
	g.max_layers_per_frame = 100
	g.update(100.0, 100.0)
	assert_eq(g.valid_mask(0), 511, "all 9 slots of level 0")
	# камера ушла на тайл вправо: правый столбец окна ещё не загружен в мир — его слоты недействительны
	g.update(100.0 + 256.0, 100.0)
	var m := g.valid_mask(0)
	assert_eq(m & 0b100100100, 0, "new right column not valid yet")
	assert_eq(m & 0b011011011, 0b011011011, "old tiles stay (no copy)")
	var u := g.uniforms(0.0, 0.0)
	# точка в новом правом столбце: уровня 0 нет — берётся грубее
	var px := 100.0 + 256.0 * 2.0 + 10.0
	var h := g.sample_like_shader(u, px, 100.0, 0)
	assert_near(h, w.height_at(px, 100.0, 1, -1, true), 0.01, "falls back to a coarser level")
	_load_ring(w, 356.0, 100.0)
	g.update(356.0, 100.0)
	assert_eq(g.valid_mask(0), 511, "filled after loading")
	# пустой мир — NaN
	var e := TerraWorld.create_memory({"spacing": 1.0, "levels": 3})
	var ge := TerraGpuHeights.new(e)
	ge.update(0.0, 0.0)
	assert_true(is_nan(ge.sample_like_shader(ge.uniforms(0.0, 0.0), 5.0, 5.0, 0)), "no data - NaN")


func test_renderer_node() -> void:
	var w := _world()
	var root := Node3D.new()
	add_child(root)
	var o := TerraOrigin.new()
	root.add_child(o)
	var cam := Camera3D.new()
	cam.far = 100000.0
	cam.position = Vector3(0, 400, 0)
	root.add_child(cam)
	var r := TerraRenderer.new()
	r.world = w
	r.origin = o
	r.camera = cam
	root.add_child(r)
	_load_ring(w, 0.0, 0.0)
	for i in 30:
		await frames(1)
		if r.gpu.valid_mask(0) == 511:
			break
	var us := []
	for i in 20:
		await frames(1)
		us.append(r.cpu_us)
	us.sort()
	r.cpu_us = us[us.size() / 2]                     # медиана в установившемся режиме (без заливки слоёв)
	assert_gt(r.node_count, 10, "instances selected")
	assert_lt(r.node_count, 4096)
	print("    renderer: %d nodes, CPU %.3f ms (%s)" % [r.node_count, r.cpu_us / 1000.0, TerraNative.describe()])
	var a: PackedVector4Array = r.material.get_shader_parameter("terra_lv_a")
	assert_eq(a.size(), w.levels)
	assert_gt(int(r.gpu.valid_mask(0)), 0)
	if TerraNative.has_native():
		assert_lt(r.cpu_us, 1000, "CPU part of the renderer is cheap (steady state)")
	# O1: камера стоит — ни одной записи в RenderingServer (вид в редакторе может простаивать)
	for i in 5:
		await frames(1)
	r.update_now()
	assert_eq(r.rs_writes, 0, "static camera: nothing written")
	cam.position.x += 37.0
	r.update_now()
	assert_gt(r.rs_writes, 0, "moved camera: buffers / uniforms updated")
	# O2: тень — лёгкой сеткой вблизи, основной рельеф тени не отбрасывает (с высоты 400 м тени рельефа нет — ниже)
	assert_eq(r.shadow_node_count, 0, "shadow range is above the ground — no proxy nodes")
	cam.position.y = 30.0 + w.height_at(cam.position.x, 0.0)
	r.update_now()
	assert_gt(r.shadow_node_count, 0, "shadow proxy nodes")
	var n_auto := r.shadow_node_count
	r.shadow_distance = 40.0
	r.update_now()
	assert_lt(r.shadow_node_count, n_auto, "shorter shadow range — fewer proxy nodes")
	r.shadow_distance = 2000.0
	r.update_now()
	assert_gt(r.shadow_node_count, n_auto, "longer shadow range — more proxy nodes")
	r.shadow_distance = 0.0
	assert_eq(r._mi.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "main mesh casts no shadow")
	# O7: лёгкий материал, пока камера движется; через 0.3 с покоя — полный
	r.motion_quality = true
	r.material_quality = 2
	cam.position.x += 5.0
	r.update_now()
	assert_eq(int(r.material.get_shader_parameter("material_quality")), 1, "moving: light material")
	assert_lt(float(r.material.get_shader_parameter("det_far")), 1.0, "moving: no detail layers")
	var tw0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - tw0 < 400:
		await frames(1)
	r.update_now()
	assert_eq(int(r.material.get_shader_parameter("material_quality")), 2, "still: full material")
	assert_gt(float(r.material.get_shader_parameter("det_far")), 100.0)
	r.motion_quality = false
	r.shadow_proxy = false
	r.update_now()
	assert_eq(r._mi.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_ON, "proxy off — main mesh casts")
	assert_false(r._smi.visible)
	root.queue_free()
	await frames(1)
