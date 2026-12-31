extends "res://tests/terra/framework/test_case.gd"
## WT10: перенос Mariner tests/unit/test_crest_curl.gd.
## W13: заворачивание гребня волны-убийцы - запись 2D MPM (tools/ocean/bake_crest_curl.py ->
## data/ocean/crest_curl.bin): вода - только вертикаль, язык - своя сетка (CrestLip), перехлёстывает склон, концы
## под водой; до начала записи ничего; RogueWave.spawn ставит начало так, что язык вылетает к точке встречи; параметры шейдера.


## Terra (WT10): море - узел TerraOcean (в Mariner - автозагрузка Ocean), свой на каждый тест; тесты с судном,
## жидкостью, грузом и сценой игры Mariner не перенесены (их нет в Terra).
var Ocean: TerraOcean


func _new_ocean() -> void:
	if Ocean != null and is_instance_valid(Ocean):
		Ocean.free()
	Ocean = TerraOcean.new()
	add_child(Ocean)



func test_record_loads() -> void:
	var c := Ocean.crest_curl()
	assert_true(c.get("ok", false), "data/ocean/crest_curl.bin is there")
	print("    record %d marks x %d frames, lambda %.1f m, T %.2f s, overturn %.2f s (%.2f T), touchdown %.2f s" % [
			c["M"], c["F"], c["lam"], c["period"], c["t_over"], c["t_over"] / c["period"], c["t_touch"]])
	assert_eq(c["M"], 256)
	assert_gt(c["F"] * c["frame_dt"], 0.9, "the record covers the overturn and the barrel")
	assert_between(c["t_over"] / c["period"], 0.08, 1.3, "the crest overturns within about one period")
	assert_gt(c["t_touch"], c["t_over"], "the lip lands after it overturns")


## Правка 30.10 (2): вода из записи - только вертикаль (сетка моря не перехлёстывается: листы, тёмные изнанки,
## дыры в пене), гладкая, у подошв 0, не больше размера трубы; язык - отдельная сетка CrestLip: в середине записи
## есть, перехлёстывает склон (x по дуге не монотонен), концы - под водой (ниже профиля с подъёмом воды).
func test_water_is_vertical_lip_is_separate() -> void:
	var c := Ocean.crest_curl()
	if not c.get("ok", false):
		skip("no record")
		return
	var k0 := Ocean.rogue_k
	Ocean.rogue_k = TAU / 192.0          # волна-убийца 24 м (lambda = 8 H)
	var lam := 192.0
	var k := Ocean.rogue_k
	var a := lam / 16.0
	var rec_end: float = c["F"] * c["frame_dt"]
	var dmax := 0.0
	var jump := 0.0
	for f in 24:
		var t := rec_end * f / 23.0
		var prev := INF
		for i in 512:
			var xi := (i / 511.0 - 0.5) * lam
			var s := Ocean.rogue_curl_sample(xi, t)
			assert_eq(s.x, 0.0, "water: vertical only")
			dmax = maxf(dmax, absf(s.y))
			if prev != INF:
				jump = maxf(jump, absf(s.y - prev))
			prev = s.y
		if f == 0:
			assert_lt(dmax, 0.01 * lam, "frame 0 - the plain wave")
		for xi in [-0.5 * lam, 0.5 * lam]:
			assert_lt(absf(Ocean.rogue_curl_sample(xi, t).y), 0.002 * lam, "zero at the troughs")
	print("    water: rise/drop up to %.1f m (H 24 m), step between marks up to %.2f m" % [dmax, jump])
	assert_lt(dmax, 24.0, "water change - the size of the barrel")
	assert_lt(jump, 2.0, "smooth along the profile")
	# язык: есть ли, перехлёст
	var kk: int = c["K"]
	var have := 0
	var back := 0.0
	for f in c["F"]:
		var t: float = f * float(c["frame_dt"])
		var p0 := Ocean.rogue_lip_sample(0, t)
		if p0.w < 0.5:
			continue
		have += 1
		var xmax := -INF
		for j in kk:
			var q := Ocean.rogue_lip_sample(j, t)
			xmax = maxf(xmax, q.x * lam)
			back = maxf(back, xmax - q.x * lam)
		# концы - под водой: ниже профиля пакета с подъёмом воды в своём x
		for j in [0, kk - 1]:
			var q := Ocean.rogue_lip_sample(j, t)
			var xi := _label_at(q.x * lam, a, k)
			var y_w := a * cos(k * xi) + 0.5 * k * a * a * cos(2.0 * k * xi) + Ocean.rogue_curl_sample(xi, t).y
			assert_lt(q.y * lam, y_w + 0.5, "lip end %d under the water (t %.2f)" % [j, t])
	print("    lip in %d of %d frames, overhang up to %.1f m" % [have, c["F"], back])
	assert_gt(have, int(c["F"]) / 2, "the lip is there most of the record")
	assert_gt(back, 5.0, "the lip hangs over the face")
	Ocean.rogue_k = k0


## Метка профиля пакета (м от гребня) по месту x (Герстнер q 0.9, гребень в 0).
func _label_at(x: float, a: float, k: float) -> float:
	var xi := x
	for i in 6:
		xi = x + 0.9 * a * sin(k * xi)
	return xi



func before_each() -> void:
	_new_ocean()


func after_each() -> void:
	if Ocean != null and is_instance_valid(Ocean):
		Ocean.free()
