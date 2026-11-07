extends SceneTree
# Шов полей на границе блоков (вне тестов): поле на общем крае тайлов из разных блоков должно совпадать.
func _init():
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 6, "generator": {"seed": 7}})
	for m in [1, 2]:
		var f := TerraFields.new(w)
		f.set("_margin_override", m)
		var lv := 2
		# тайлы (12,−10) и (13,−10) уровня 2: 12 — в блоке 4, 13 — в блоке 4? блоки по 3: 12/3=4, 13/3=4 → взять 14|15
		var t0 := Time.get_ticks_msec()
		var a = f.compute_now(lv, 38, -25)
		var b = f.compute_now(lv, 39, -25)
		var ms := Time.get_ticks_msec() - t0
		print("sample twi a/b: ", a[6][100 * 257 + 256], " ", b[6][100 * 257], "  flow ", a[5][100 * 257 + 256], " ", b[5][100 * 257], " sizes ", a[6].size())
		for fi in [0, 5, 6, 7]:
			var s := 0.0
			var mx := 0.0
			var n := 257
			for j in n:
				var d := absf(a[fi][j * n + n - 1] - b[fi][j * n])
				if fi == 5:
					d = absf(log(maxf(a[fi][j * n + n - 1], 1e-3)) - log(maxf(b[fi][j * n], 1e-3)))
				s += d
				mx = maxf(mx, d)
			print("margin %d field %s: mean |Δ| %.3f, max %.3f (2 blocks %d ms)" % [m, TerraFields.NAMES[fi], s / n, mx, ms])
		f.stop()
	quit()
