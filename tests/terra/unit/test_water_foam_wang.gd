extends "res://tests/terra/framework/test_case.gd"
## W30.1/W30.2: процедурная пена - многослойный материал, рецепт (6 стадий: шапка, пузырчатая, пятна, полосы по ветру,
## хлопья, плёнка),
## шейдер моря выбирает плитку по цветам углов так же, как C++ (порядок битов tile_of), оси плитки - по ветру,
## стадии по свежести и шторму; без GPU атлас не печётся и вода рисует старую пену; кэш - по хешу рецепта.
## Бесшовность и время печи - tests/native/test_foam_tiles.gd и native/tests/test_foam_tiles_core.cpp.


## Правка 31.10 (по фото пользователя): многослойный материал - у стадий свои слои (дыры, пузыри, микрорельеф) и
## сложение (вес дыр, порог, глубина пузырей, мягкость толщи).
func test_recipe() -> void:
	var r := FoamWang.recipe()
	assert_false(r.is_empty(), "data/ocean/foam_recipe.json")
	var st: Array = r["stages"]
	assert_eq(st.size(), 6)
	var names := []
	for s in st:
		names.append(s["name"])
		var sh: Dictionary = s["shade"]
		for k in ["holes", "cut", "bubbles", "soft"]:
			assert_true(sh.has(k), "%s: shade.%s" % [s["name"], k])
		# пузыри не мельче ~2 пикселей атласа (мельче - зерно)
		assert_gt(float(s["bub_r"]) / float(r["tile_m"]) * float(r["tile_px"]), 2.0, "%s: bubbles >= 2 atlas px" % s["name"])
		assert_gt(float(s["micro_scale"]) / float(r["tile_m"]) * float(r["tile_px"]), 6.0, "%s: soft micro relief" % s["name"])
	assert_eq(names, ["cap", "bubbly", "patchy", "streaks", "flakes", "film"])
	assert_lt(float(st[0]["shade"]["holes"]), 0.3, "fresh cap - almost solid, soft")
	assert_gt(float(st[0]["shade"]["soft"]), float(st[2]["shade"]["soft"]), "the cap is softer than the old patches")
	assert_eq(float(st[2]["shade"]["holes"]), 1.0, "old foam - torn patches with sharp holes")
	assert_gt(float(st[3]["stretch"]), 2.0, "streaks: stretched along the wind")
	assert_gt(float(st[4]["shade"]["cut"]), float(st[2]["shade"]["cut"]), "flakes - more holes than patches")
	var sh8 := FoamWang.shade()
	assert_eq(sh8.size(), 8)
	assert_eq(sh8[2], Vector4(1.0, 0.5, 0.5, 0.12))
	assert_ne(FoamWang.cache_path(r), FoamWang.cache_path({"x": 1}), "cache by recipe")


func test_shader_picks_tiles_like_cpp() -> void:
	var sh := FileAccess.get_file_as_string("res://addons/terra_water/shaders/ocean_fft.gdshaderinc")
	# порядок битов: c00 | c10 << 1 | c01 << 2 | c11 << 3 (FoamTilesCore::tile_of)
	assert_has(sh, "int t = wang_corner(cell) | (wang_corner(cell + vec2(1.0, 0.0)) << 1) | (wang_corner(cell + vec2(0.0, 1.0)) << 2)")
	assert_has(sh, "| (wang_corner(cell + vec2(1.0, 1.0)) << 3);")
	if ClassDB.class_exists("FoamTiles"):
		assert_eq(ClassDB.class_call_static("FoamTiles", "tile_of", 1, 0, 0, 0), 1)
		assert_eq(ClassDB.class_call_static("FoamTiles", "tile_of", 0, 1, 0, 0), 2)
		assert_eq(ClassDB.class_call_static("FoamTiles", "tile_of", 0, 0, 1, 0), 4)
		assert_eq(ClassDB.class_call_static("FoamTiles", "tile_of", 0, 0, 0, 1), 8)
	# атлас 4 x 4 плитки с рамкой; оси плитки - по ветру; стадии
	assert_has(sh, "vec2 px = vec2(float(t % 4), float(t / 4)) * tp + foam_wang_p.z + f * foam_wang_p.y;")
	assert_has(sh, "qw = vec2(dot(pwa, wd), dot(pwa, wperp)) / foam_wang_p.x;")
	assert_has(sh, "st_f = 1.0 - smoothstep(0.25, 0.9, cov_fresh);", "fresh: dense - cap, thinner - bubbly")
	assert_has(sh, "st_o = mix(1.6, 2.0 + clamp(storm * 1.3, 0.0, 1.0), smoothstep(0.0, 0.6, 1.0 - fmap.y));", "old: patches -> streaks")
	assert_has(sh, "foam_layers(wang_tile2(qw + vec2(0.71, 0.13), qb + vec2(0.71, 0.13), fk, 4.0, lod_w), foam_shade[4], c_o, body_o, far_o).x", "flakes stage")
	# слои: тело мягко, дыры резко, ядра пузырей - вода сквозь пену; вдали - плавное тело
	assert_has(sh, "float a_body = smoothstep(-soft, soft, m - (1.0 - c));")
	assert_has(sh, "float hole = smoothstep(sh.y - e, sh.y + e, t.r + (cov - 0.5) * 0.6);")
	assert_has(sh, "a *= 1.0 - t.g * sh.z * (1.0 - far_k);")
	assert_has(sh, "a = mix(a, a_body * mix(1.0, 0.7, sh.x), far_k);")
	assert_has(sh, "uniform sampler2D foam_body_noise")
	var os := FileAccess.get_file_as_string("res://addons/terra_water/runtime/ocean_surface.gd")
	assert_has(os, "n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH", "smooth body noise, not cellular")
	assert_has(sh, "lod_w = clamp(lod_raw + 0.5, 0.0, 3.0);", "mips within the tile rim, read a bit soft")
	# правка 31.10 («першит»): рисунок уходит в покрытие, когда ячейка мельче ~2 px; рельеф и крошка - только вблизи;
	# край порога мягче
	assert_has(sh, "far_f = smoothstep(0.8, 2.3, lod_raw);")
	assert_has(sh, "foam_g = (wd * gq.x + wperp * gq.y) * wang_near;")

	var src := FileAccess.get_file_as_string("res://addons/terra_water/core/foam_wang.gd")
	assert_has(src, "const MIPS := 4")


func test_no_gpu_no_bake() -> void:
	var was := FoamWang.ready
	if DisplayServer.get_name() == "headless":
		assert_false(FoamWang.poll(), "headless - no bake")
	var m := ShaderMaterial.new()
	FoamWang.ready = false
	FoamWang.apply(m)
	assert_eq(m.get_shader_parameter("foam_wang_on"), false, "not ready - the old foam texture")
	FoamWang.ready = was
	var os := FileAccess.get_file_as_string("res://addons/terra_water/runtime/ocean_surface.gd")
	assert_has(os, "FoamWang.poll()")
	assert_has(os, "FoamWang.apply(m)")


## W30.3: пузыри вблизи - ячейки Ворлея в пикселе: видны с палубы у борта (пиксель ~3 мм), с мостика и дальше
## (пиксель 2 см) - нет (атлас); слой без мерцания (пузырь меньше ~1.4 пикселя не рисуется); доля площади - по
## плотности; пузыри живут и лопаются не разом; шейдер - то же, что копия здесь.
func test_w30_3_near_bubbles() -> void:
	assert_eq(FoamWang.bubble_vis(0.003, FoamWang.BUB_CELL.x), 1.0, "deck: large bubbles")
	assert_gt(FoamWang.bubble_vis(0.0015, FoamWang.BUB_CELL.y), 0.99, "close: small bubbles")
	assert_eq(FoamWang.bubble_vis(0.02, FoamWang.BUB_CELL.x), 0.0, "bridge: atlas only")
	for c in [FoamWang.BUB_CELL.x, FoamWang.BUB_CELL.y]:
		# у границы видимости самый мелкий пузырь (растущий - 0.6 радиуса) - не меньше пикселя
		assert_gt(FoamWang.BUB_R0 * 0.6 * c / (0.16 * c), 0.8, "no sub-pixel bubbles: %s" % c)
	# доля площади и купола
	var inside := 0
	var slope_max := 0.0
	var N := 60
	for y in N:
		for x in N:
			var b := FoamWang.bubble_layer(Vector2(x, y) * 0.004 + Vector2(123.4, -56.7), 0.02, 0.8, 3.0, 29)
			if b.x > 0.0:
				inside += 1
				slope_max = maxf(slope_max, Vector2(b.z, b.w).length())
				assert_between(b.y, 0.0, 1.0)
	var frac := float(inside) / (N * N)
	assert_between(frac, 0.2, 0.75, "bubble cover at density 0.8: %.2f" % frac)
	assert_gt(slope_max, 1.0, "domes have steep sides")
	var thin := 0
	for y in N:
		for x in N:
			if FoamWang.bubble_layer(Vector2(x, y) * 0.004 + Vector2(123.4, -56.7), 0.02, 0.2, 3.0, 29).x > 0.0:
				thin += 1
	assert_lt(float(thin) / (N * N), frac * 0.5, "density thins bubbles")
	# лопаются не разом: за 0.5 с меняется часть пузырей, а не все
	var changed := 0
	var total := 0
	for k in 400:
		var p := Vector2(k % 20, k / 20) * 0.02 + Vector2(0.01, 0.01) + Vector2(5.0, 5.0)
		var a := FoamWang.bubble_layer(p, 0.02, 0.8, 10.0, 29)
		var b2 := FoamWang.bubble_layer(p, 0.02, 0.8, 10.5, 29)
		if a.x > 0.0 or b2.x > 0.0:
			total += 1
			if a.x != b2.x:
				changed += 1
	assert_lt(float(changed) / maxf(total, 1.0), 0.5, "bubbles pop one by one")
	var sh := FileAccess.get_file_as_string("res://addons/terra_water/shaders/ocean_fft.gdshaderinc")
	assert_has(sh, "const vec2 BUB_CELL = vec2(%s, %s);" % [snappedf(FoamWang.BUB_CELL.x, 0.001), snappedf(FoamWang.BUB_CELL.y, 0.001)])
	assert_has(sh, "const float BUB_R0 = %s;" % FoamWang.BUB_R0)
	assert_has(sh, "const float BUB_R1 = %s;" % FoamWang.BUB_R1)
	assert_has(sh, "return 1.0 - smoothstep(0.08 * cell, 0.16 * cell, fpr);")
	assert_has(sh, "uint h = uint(c.x) * 1597334677u ^ uint(c.y) * 3812015801u ^ salt * 2654435769u;")
	assert_has(sh, "float r = mix(BUB_R0, BUB_R1, pow(float((h2 >> 18u) & 1023u) / 1023.0, 1.6)) * mix(0.6, 1.0, smoothstep(0.0, 0.12, ph));")


## W30.4: пена как объём - рассеивающий слой: толстая шапка белая и непрозрачная, кружево (мм) сквозит и на просвет
## светится сильнее; во впадинах - бирюзовый оттенок, под кружевом - муть пузырей; шейдер - те же формулы.
func test_w30_4_foam_volume_light() -> void:
	var cap := FoamWang.foam_reflect(0.06)
	var lace := FoamWang.foam_reflect(0.002)
	assert_gt(cap, 0.94, "thick cap reflects almost all")
	assert_between(lace, 0.3, 0.5, "mm lace - half")
	assert_gt(FoamWang.foam_opacity(0.06), 0.98)
	assert_between(FoamWang.foam_opacity(0.002), 0.85, 0.92, "lace lets water through, but is not grey")
	assert_eq(FoamWang.foam_opacity(0.0), FoamWang.FOAM_OP_MIN)
	# на просвет: тонкая пропускает больше толстой
	assert_gt(1.0 - lace, 1.0 - cap)
	var sh := FileAccess.get_file_as_string("res://addons/terra_water/shaders/ocean_fft.gdshaderinc")
	assert_has(sh, "const float FOAM_LSTAR = %s;" % FoamWang.FOAM_LSTAR)
	assert_has(sh, "const float FOAM_OP_MIN = %s;" % FoamWang.FOAM_OP_MIN)
	assert_has(sh, "return d / (d + FOAM_LSTAR);")
	assert_has(sh, "foam *= foam_opacity(foam_d);", "thin foam is translucent")
	assert_has(sh, "float foam_tr = mix(0.55, 1.3, 1.0 - foam_reflect(foam_d));", "backlit: thin glows more")
	assert_has(sh, "ALBEDO = mix(water * (1.0 - BODY_K), foam_color * foam_b * foam_tint, foam);", "cavity tint")
	assert_has(sh, "aer = max(aer, murk * 0.45", "bubble murk under lace")


## W27.3: рисунок пены плывёт с течением карты пены (след, Ленгмюр, вода у тел) без растяжения - две фазы со
## сдвигом в полпериода, треугольный вес; фаза сбрасывается, когда её вес 0 (рывок не виден); сдвиг ограничен.
func test_w27_3_flow_phases() -> void:
	var u := Vector2(1.5, -0.5)
	var T := FoamModel.FLOW_PERIOD
	for i in 41:
		var t := i * T / 40.0 + 0.013
		var r: Array = FoamModel.flow_phases(u, t)
		var w1: float = r[2]
		assert_between(w1, 0.0, 1.0)
		var ph0 := fposmod(t / T, 1.0)
		# фаза A сбрасывается (ph0 -> 0) только когда её вес 1 - w1 ~ 0; B - при w1 ~ 0
		if ph0 < 0.02:
			assert_gt(w1, 0.95, "A resets unseen")
		if absf(ph0 - 0.5) < 0.01:
			assert_lt(w1, 0.05, "B resets unseen")
		# каждая фаза сдвинута по течению не больше чем на u * T
		assert_lt((r[0] as Vector2).length(), u.length() * T + 1e-4)
		assert_lt((r[1] as Vector2).length(), u.length() * T + 1e-4)
	# непрерывность смеси сдвигов: шаг времени 1/60 с - сдвиг смеси меняется плавно (без рывков)
	var prev := Vector2.INF
	for i in 600:
		var t := i / 60.0
		var r: Array = FoamModel.flow_phases(u, t)
		var w1: float = r[2]
		var m := (r[0] as Vector2) * (1.0 - w1) + (r[1] as Vector2) * w1
		if prev != Vector2.INF:
			assert_lt((m - prev).length(), u.length() * T * 2.0 / 60.0 / T * 2.0 + 0.2, "smooth blended offset")
		prev = m
	var sh := FileAccess.get_file_as_string("res://addons/terra_water/shaders/ocean_fft.gdshaderinc")
	assert_has(sh, "const float FLOW_PERIOD = %s;" % FoamModel.FLOW_PERIOD)
	assert_has(sh, "w_b = abs(1.0 - 2.0 * ph0);")
	assert_has(sh, "return vec4(u * ph0 * FLOW_PERIOD, u * ph1 * FLOW_PERIOD);")
	assert_has(sh, "wf = wang_stage2(qw, qb, fk, st_f, lod_w);", "fresh pattern rides the flow")
	var gl := FileAccess.get_file_as_string("res://addons/terra_water/shaders/foam/foam_map.glsl")
	assert_has(gl, "const float FLOW_MAX = %s;" % FoamModel.FLOW_MAX)
	assert_has(gl, "imageStore(flow_out, ivec3(t, level),")
	var os := FileAccess.get_file_as_string("res://addons/terra_water/runtime/ocean_surface.gd")
	assert_has(os, "m.set_shader_parameter(\"foam_flow\", foam.flow_texture)")
