extends "res://tests/terra/framework/test_case.gd"
## WT10: перенос Mariner tests/unit/test_crest_splash.gd.
## W14 (2.5D): падение языка и всплеск волны-убийцы - запись частиц 2D MPM (data/ocean/crest_splash.bin):
## загружается, частицы над водой у гребня, в пределах сечения; срезы вдоль гребня (шаг, ширина, разные выборки);
## в игре после RogueWave.spawn узел включается, частицы летят у гребня 0 в точке встречи и появляются, когда язык
## W13 тает.


## Terra (WT10): море - узел TerraOcean (в Mariner - автозагрузка Ocean), свой на каждый тест; тесты с судном,
## жидкостью, грузом и сценой игры Mariner не перенесены (их нет в Terra).
var Ocean: TerraOcean


func _new_ocean() -> void:
	if Ocean != null and is_instance_valid(Ocean):
		Ocean.free()
	Ocean = TerraOcean.new()
	add_child(Ocean)



func test_record_loads() -> void:
	var r := CrestSplash.record()
	assert_true(r.get("ok", false), "data/ocean/crest_splash.bin is there")
	print("    splash record: %d particles x %d frames from %.2f s, step %.3f s" % [r["N"], r["F"], r["t0"], r["frame_dt"]])
	assert_eq(r["N"], 1024)
	assert_gt(r["F"], 20)
	# начинается, когда язык W13 тает (его запись ~1.1 с, таяние с 0.8 с)
	var curl := Ocean.crest_curl()
	assert_lt(float(r["t0"]), float(curl["F"]) * float(curl["frame_dt"]), "particles take over before the lip is gone")
	var peak := 0
	var lam := float(r["lam"])
	var k := TAU / lam
	var a := lam / 16.0
	for f in r["F"]:
		var t: float = float(r["t0"]) + f * float(r["frame_dt"])
		var vis := 0
		for i in r["N"]:
			var s := CrestSplash.sample(i, t)
			assert_between(s.x, -0.5, 0.5)
			assert_between(s.y, -0.3, 0.4)
			if s.z > 0.5:
				vis += 1
				# над профилем пакета (с запасом на рябь записи): брызги, а не вода
				var xi := s.x * lam
				var th := PI * 0.5 + k * xi
				var yg := (a * sin(th) - 0.5 * k * a * a * cos(2.0 * th)) / lam
				assert_gt(s.y, yg - 0.05, "visible particle %d is not deep under the wave (t %.2f)" % [i, t])
		peak = maxi(peak, vis)
	print("    up to %d particles in the air at once" % peak)
	assert_gt(peak, 150)


func test_layout_along_the_crest() -> void:
	var cd := CrestSplash.layout(192.0, 650.0, 1024, 3)
	var n := cd.size() / 4
	assert_lte_int(n, CrestSplash.MAX_INSTANCES)
	assert_eq(n % CrestSplash.PER_SLICE, 0)
	var lo := INF
	var hi := -INF
	var first := {}
	var second := {}
	for i in n:
		var idx := int(cd[i * 4])
		assert_true(idx >= 0 and idx < 1024)
		lo = minf(lo, cd[i * 4 + 1])
		hi = maxf(hi, cd[i * 4 + 1])
		assert_between(cd[i * 4 + 3], 0.6, 1.4)
		if i < CrestSplash.PER_SLICE:
			first[idx] = true
		elif i < 2 * CrestSplash.PER_SLICE:
			second[idx] = true
	print("    %d slices x %d, across %.0f..%.0f m" % [n / CrestSplash.PER_SLICE, CrestSplash.PER_SLICE, lo, hi])
	assert_near(lo, -0.9 * 650.0, 192.0 / 60.0)
	assert_near(hi, 0.9 * 650.0, 192.0 / 60.0)
	assert_eq(first.size(), CrestSplash.PER_SLICE, "a slice has distinct particles")
	var same := 0
	for k in first:
		if second.has(k):
			same += 1
	assert_lt(same, CrestSplash.PER_SLICE, "neighbouring slices use different particles")


func assert_lte_int(a: int, b: int) -> void:
	assert_true(a <= b, "%d <= %d" % [a, b])



func before_each() -> void:
	_new_ocean()


func after_each() -> void:
	if Ocean != null and is_instance_valid(Ocean):
		Ocean.free()
