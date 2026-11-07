extends "res://tests/framework/test_case.gd"
## TS6: поверхности — процедурные текстуры бесшовны; слово control map (кодирование, краска C++ = GDScript);
## кисть «покрасить»: радиус, общие края тайлов, предки, отмена побитово, ластик до «авто»; ребёнок без control
## у родителя — «авто»; библиотека (массивы текстур, униформы); control на GPU — точное слово в слоте.

const N := 257


func _flat(h := 10.0, levels := 4) -> TerraWorld:
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": levels})
	for z in range(-1, 2):
		for x in range(-1, 2):
			w.mark_dirty(TerraTile.create(0, Vector2i(x, z), N, h))
	w.build_pyramid(0)
	return w


func _native() -> bool:
	var c := TerraNative.core()
	return c != null and c.has_method("paint_apply")


func test_procedural_textures_tile_seamlessly() -> void:
	if not _native():
		skip("terracore 0.2 not loaded")
		return
	var core := TerraNative.core()
	var s := 64
	for kind in 9:
		var r: Array = core.call("surface_texture", kind, s, 3)
		assert_eq(r.size(), 2, "kind %d: two images" % kind)
		var a: PackedByteArray = r[0]
		assert_eq(a.size(), s * s * 4)
		# разница через шов (столбец s−1 → 0) того же порядка, что между соседними столбцами внутри
		var seam := 0.0
		var inner := 0.0
		var seam_r := 0.0
		var inner_r := 0.0
		for j in s:
			for ch in 4:
				seam += absf(a[(j * s + s - 1) * 4 + ch] - a[(j * s) * 4 + ch])
				inner += absf(a[(j * s + s / 2) * 4 + ch] - a[(j * s + s / 2 - 1) * 4 + ch])
				seam_r += absf(a[((s - 1) * s + j) * 4 + ch] - a[j * 4 + ch])
				inner_r += absf(a[((s / 2) * s + j) * 4 + ch] - a[((s / 2 - 1) * s + j) * 4 + ch])
		assert_lt(seam, inner * 2.5 + 64.0, "kind %d: no vertical seam (%.0f vs %.0f)" % [kind, seam, inner])
		assert_lt(seam_r, inner_r * 2.5 + 64.0, "kind %d: no horizontal seam (%.0f vs %.0f)" % [kind, seam_r, inner_r])


func test_control_word_and_paint_rule() -> void:
	var c := TerraControl.encode(5, 9, 200)
	assert_eq(TerraControl.base(c), 5)
	assert_eq(TerraControl.overlay(c), 9)
	assert_eq(TerraControl.blend(c), 200)
	assert_lt(c, 1 << 24, "24 bits — exact in float32")
	assert_eq(int(TerraControl.to_float(PackedInt32Array([c]))[0]), c, "exact through float")
	var d := TerraControl.DEFAULT
	assert_eq(TerraControl.base(d), TerraControl.AUTO)
	# полная краска — чистая поверхность; половина — overlay с долей ~0.5; ластик возвращает «авто»
	assert_eq(TerraControl.paint(d, 3, 1.0), TerraControl.encode(3))
	var h := TerraControl.paint(d, 3, 0.5)
	assert_eq(TerraControl.base(h), TerraControl.AUTO)
	assert_eq(TerraControl.overlay(h), 3)
	assert_near(TerraControl.blend(h), 128, 1)
	var h2 := TerraControl.paint(h, 3, 0.5)
	assert_gt(TerraControl.blend(h2), TerraControl.blend(h), "same surface grows")
	assert_eq(TerraControl.paint(TerraControl.encode(3), TerraControl.AUTO, 1.0), TerraControl.DEFAULT, "eraser")
	# третья поверхность вытесняет более слабую из пары
	var m := TerraControl.paint(TerraControl.encode(1, 2, 40), 4, 0.3)
	assert_eq(TerraControl.base(m), 1)
	assert_eq(TerraControl.overlay(m), 4)
	var m2 := TerraControl.paint(TerraControl.encode(1, 2, 220), 4, 0.3)
	assert_eq(TerraControl.base(m2), 2, "stronger overlay becomes the base")
	# маленькая доля всё равно сдвигает (шаг ≥ 1/255)
	assert_ne(TerraControl.paint(TerraControl.encode(1, 2, 128), 2, 0.001), TerraControl.encode(1, 2, 128))
	# C++ = GDScript
	if _native():
		var rng := RandomNumberGenerator.new()
		rng.seed = 11
		var saved := TerraNative.force_gdscript
		var mism := 0
		for i in 2000:
			var w0 := TerraControl.encode(rng.randi_range(0, 63), rng.randi_range(0, 63), rng.randi_range(0, 255))
			var s := rng.randi_range(0, 63)
			var k := rng.randf()
			TerraNative.force_gdscript = false
			var a := TerraControl.paint(w0, s, k)
			TerraNative.force_gdscript = true
			var b := TerraControl.paint(w0, s, k)
			if a != b:
				mism += 1
		TerraNative.force_gdscript = saved
		assert_eq(mism, 0, "native == gdscript")


func test_paint_brush_tiles_parents_undo() -> void:
	if not _native():
		skip("terracore 0.2 not loaded")
		return
	var w := _flat()
	var b := TerraBrush.new(w)
	b.op = TerraBrush.Op.PAINT
	b.surface = 4
	b.radius = 20.0
	b.strength = 1.0
	b.hardness = 0.9
	b.edge_noise = 0.0
	b.begin_stroke(256.0, 256.0)
	b.stroke_to(256.0, 256.0, 0.1)
	var snap := b.end_stroke()
	assert_eq(w.control_at(256.0, 256.0), TerraControl.encode(4), "centre painted")
	assert_eq(w.control_at(256.0 + 10.0, 256.0 - 10.0), TerraControl.encode(4))
	assert_eq(w.control_at(256.0 + 25.0, 256.0), TerraControl.DEFAULT, "outside radius stays auto")
	assert_eq(w.control_at(-200.0, -200.0), TerraControl.DEFAULT, "untouched tile — auto")
	assert_eq((snap["before"] as Dictionary).size(), 4, "4 tiles around the corner")
	# общий край
	var a := w.cached(0, 0, 0)
	var c := w.cached(0, 1, 0)
	var same := true
	for j in N:
		if a.control[j * N + N - 1] != c.control[j * N]:
			same = false
	assert_true(same, "shared edge identical")
	# предки: уровень 1 и 2 — та же поверхность в центре, «авто» вдали
	assert_eq(w.control_at(256.0, 256.0, 1), TerraControl.encode(4), "level 1 painted")
	assert_eq(w.control_at(256.0, 256.0, 2), TerraControl.encode(4), "level 2 painted")
	assert_eq(w.control_at(-200.0, -200.0, 1), TerraControl.DEFAULT, "level 1 elsewhere auto (not surface 0)")
	# ластик
	b.surface = TerraControl.AUTO
	b.dab(256.0, 256.0, 0.1)
	assert_eq(w.control_at(256.0, 256.0), TerraControl.DEFAULT, "eraser → auto")
	# отмена: снимок «до» — тайлы без control
	TerraBrush.apply_snapshot(w, snap["after"])
	assert_eq(w.control_at(256.0, 256.0), TerraControl.encode(4), "redo")
	TerraBrush.apply_snapshot(w, snap["before"])
	assert_true(w.cached(0, 0, 0).control.is_empty(), "undo → no control")
	assert_eq(w.control_at(256.0, 256.0), TerraControl.DEFAULT)
	assert_eq(w.control_at(256.0, 256.0, 1), TerraControl.DEFAULT, "parents restored")
	# высоты кисть краски не трогает
	assert_near(w.height_at(256.0, 256.0), 10.0, 1e-6)


func test_partial_paint_soft_edge_and_save() -> void:
	if not _native():
		skip("terracore 0.2 not loaded")
		return
	var w := _flat()
	var b := TerraBrush.new(w)
	b.op = TerraBrush.Op.PAINT
	b.surface = 6
	b.radius = 30.0
	b.strength = 0.5
	b.hardness = 0.0
	b.edge_noise = 0.5
	b.dab(100.0, 100.0, 0.1)
	var cw := w.control_at(100.0, 100.0)
	assert_eq(TerraControl.overlay(cw), 6)
	assert_near(TerraControl.blend(cw), 128, 2, "centre half")
	var e := w.control_at(122.0, 100.0)
	assert_lt(TerraControl.blend(e), TerraControl.blend(cw), "softer towards the edge")
	# сохранение и чтение обратно
	var dir := "user://test_surf_world"
	var w2 := TerraWorld.create(dir, {"spacing": 1.0, "levels": 3})
	var t := TerraTile.create(0, Vector2i(0, 0), N, 5.0)
	t.control.resize(N * N)
	t.control.fill(TerraControl.encode(2, 7, 99))
	w2.mark_dirty(t)
	assert_eq(w2.save(), OK)
	var w3 := TerraWorld.open(dir)
	var t3 := w3.get_tile(0, 0, 0)
	assert_eq(t3.control.size(), N * N)
	assert_eq(t3.control[1234], TerraControl.encode(2, 7, 99), "control survives save/load")


func test_library_build_and_params() -> void:
	var L := TerraSurfaceLibrary.default_library()
	L.texture_size = 64
	L.build()
	assert_eq(L.count(), 9)
	assert_not_null(L.albedo_array)
	assert_eq(L.albedo_array.get_layers(), 9)
	assert_eq(L.normal_array.get_layers(), 9)
	assert_eq(L.textured, _native(), "textured iff terracore")
	var sp := L.shader_params()
	assert_eq((sp["a"] as PackedVector4Array).size(), TerraSurfaceLibrary.MAX_SURFACES)
	assert_near((sp["a"] as PackedVector4Array)[4].x, 1.0 / 8.0, 1e-6, "rock scale 8 m")
	assert_eq((sp["auto"] as PackedInt32Array).size(), 5)
	# своя текстура вместо процедурной
	var im := Image.create_empty(32, 32, false, Image.FORMAT_RGB8)
	im.fill(Color(1, 0, 0))
	L.surfaces[0].albedo_texture = ImageTexture.create_from_image(im)
	L.build()
	assert_near(L.mean_colors[0].r, 1.0, 0.01, "user albedo used")
	assert_near(L.mean_colors[0].g, 0.0, 0.01)


func test_control_on_gpu_exact() -> void:
	var w := _flat(10.0, 3)
	var t := w.cached(0, 0, 0)
	t.control.resize(N * N)
	t.control.fill(TerraControl.DEFAULT)
	t.control[17 * N + 33] = TerraControl.encode(5, 9, 201)
	w.mark_dirty(t)
	var g := TerraGpuHeights.new(w, true)
	g.source = func(tt: TerraTile) -> PackedFloat32Array:
		return TerraControl.to_float(tt.control) if tt.control.size() == N * N else PackedFloat32Array()
	g.update(10.0, 10.0)
	var u := g.uniforms(0.0, 0.0)
	assert_eq(int(g.sample_like_shader(u, 33.0, 17.0, 0)), TerraControl.encode(5, 9, 201), "exact word")
	assert_eq(int(g.sample_like_shader(u, 34.0, 17.0, 0)), TerraControl.DEFAULT)
	# у тайла без control слот не заполняется (шейдер возьмёт уровень грубее / «авто»)
	assert_eq(g.valid_mask(0) & 1, 0, "tile (-1,-1) has no control")
