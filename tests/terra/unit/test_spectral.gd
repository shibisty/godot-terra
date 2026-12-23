extends "res://tests/terra/framework/test_case.gd"
## Спектральный рельеф (claude/terrain_tool_plan.md, раздел 47): поле FFT «хребты как волны» — бесшовно, по
## направлению, острые гребни (смещение Тессендорфа), граница «спектр / шум»; генератор «spectral»; кисть
## «Хребты спектром».

const N := 129


func _core():
	var c := TerraNative.core()
	return c if c != null and c.has_method("spectral_field") else null


func before_each() -> void:
	if _core() == null:
		skip("terracore 0.35+ not loaded")


func _field(extra := {}) -> Dictionary:
	var p := {"seed": 5, "spec_period": 8192.0, "spec_wavelength": 1024.0, "spec_split": 128.0, "spec_dir": 0.0,
		"spec_spread": 6.0, "spec_chop": 0.0, "spec_fbm": 0.0}
	p.merge(extra, true)
	return _core().call("spectral_field", p)


static func _rough(h: PackedFloat32Array, n: int) -> Vector2:
	# средние квадраты разностей соседей вдоль x и вдоль z
	var gx := 0.0
	var gz := 0.0
	for j in n:
		for i in n:
			var v := h[j * n + i]
			gx += pow(h[j * n + (i + 1) % n] - v, 2.0)
			gz += pow(h[((j + 1) % n) * n + i] - v, 2.0)
	return Vector2(gx, gz) / float(n * n)


func test_field_seamless_normalized_deterministic() -> void:
	if _res["skip"] != "":
		return
	var t0 := Time.get_ticks_msec()
	var f := _field()
	var ms := Time.get_ticks_msec() - t0
	var n: int = f["n"]
	assert_eq(n, 256, "n by split: cell ≤ split/4 (8192/32 → 256)")
	var h: PackedFloat32Array = f["heights"]
	var lo := INF
	var hi := -INF
	for v in h:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	assert_near(lo, 0.0, 1e-5, "min 0")
	assert_near(hi, 1.0, 1e-5, "max 1")
	assert_between(float(f["mean"]), 0.2, 0.8, "mean")
	# шов периода — как соседние отсчёты внутри
	var seam := 0.0
	var inner := 0.0
	for j in n:
		seam += absf(h[j * n] - h[j * n + n - 1])
		inner += absf(h[j * n + 1] - h[j * n])
	assert_lt(seam, inner * 1.5, "periodic seam (%.3f vs %.3f)" % [seam, inner])
	assert_lt(ms, 3000, "build %d ms" % ms)
	var t1 := Time.get_ticks_msec()
	var f2 := _field()
	assert_lt(Time.get_ticks_msec() - t1, 50, "cached")
	assert_eq((f2["heights"] as PackedFloat32Array)[777], h[777], "same params — same field")
	var f3 := _field({"seed": 6})
	assert_ne((f3["heights"] as PackedFloat32Array)[777], h[777], "other seed — other field")


func test_direction_and_split() -> void:
	if _res["skip"] != "":
		return
	# хребты вдоль x (spec_dir 0): поперёк (по z) склоны круче, чем вдоль
	var f := _field()
	var r := _rough(f["heights"], f["n"])
	assert_gt(r.y, r.x * 3.0, "ridges run along x (%.6f across vs %.6f along)" % [r.y, r.x])
	var f90 := _field({"spec_dir": 90.0})
	var r90 := _rough(f90["heights"], f90["n"])
	assert_gt(r90.x, r90.y * 3.0, "spec_dir 90 — along z")
	var iso := _field({"spec_spread": 0.0})
	var ri := _rough(iso["heights"], iso["n"])
	assert_between(ri.x / ri.y, 0.6, 1.6, "spread 0 — no direction")
	# граница «спектр / шум»: ближе к шагу хребтов — глаже (на той же сетке)
	var sm := _field({"spec_split": 512.0, "spec_n": 256})
	var rs := _rough(sm["heights"], 256)
	assert_lt(rs.y, r.y * 0.8, "split 512 smoother than 128 (%.6f vs %.6f)" % [rs.y, r.y])


func test_chop_sharpens_crests() -> void:
	if _res["skip"] != "":
		return
	# острота: у гребней кривизна больше, чем у ложбин; invert — наоборот
	var res := {}
	for k in [[0.0, false], [0.9, false], [0.9, true]]:
		var f := _field({"spec_chop": k[0], "spec_invert": k[1], "spec_spread": 4.0})
		var n: int = f["n"]
		var h: PackedFloat32Array = f["heights"]
		var top := 0.0
		var bot := 0.0
		var nt := 0
		var nb := 0
		for j in n:
			for i in n:
				var v := h[j * n + i]
				var lap := h[j * n + (i + 1) % n] + h[j * n + (i - 1 + n) % n] + h[((j + 1) % n) * n + i] + \
					h[((j - 1 + n) % n) * n + i] - 4.0 * v
				if v > 0.8:
					top += -lap
					nt += 1
				elif v < 0.2:
					bot += lap
					nb += 1
		res[str(k)] = (top / maxi(1, nt)) / maxf(1e-9, bot / maxi(1, nb))
		if k[0] > 0.0 and not k[1]:
			assert_gt(float(f["lambda"]), 0.0, "displacement on")
	var plain: float = res[str([0.0, false])]
	var sharp: float = res[str([0.9, false])]
	var inv: float = res[str([0.9, true])]
	assert_gt(sharp, plain * 1.3, "crests sharper than troughs with chop (%.2f vs %.2f)" % [sharp, plain])
	assert_lt(inv, plain / 1.3, "invert: sharp valleys (%.2f)" % inv)


func test_generator_spectral() -> void:
	if _res["skip"] != "":
		return
	var g := TerraGenerator.from_dict({"type": "spectral", "seed": 3, "spec_period": 8192.0, "spec_wavelength": 1024.0,
		"spec_split": 256.0})
	assert_true(g.is_spectral(), "type")
	assert_near(float(g.params["hills_freq"]), 1.0 / 256.0, 1e-9, "medium noise starts at the split")
	assert_near(float(g.params["hills_amp"]), TerraGenerator.mid_amp(g.params), 1e-6, "medium noise continues the spectrum")
	# соседние тайлы сходятся по краю; грубый уровень — децимация тонкого
	var a: PackedFloat32Array = g.heights(0, 0, N, 4.0)
	var b: PackedFloat32Array = g.heights(N - 1, 0, N, 4.0)
	var c: PackedFloat32Array = g.heights(0, 0, (N + 1) / 2, 8.0)
	var e := 0.0
	var dz := 0.0
	for j in N:
		e = maxf(e, absf(a[j * N + N - 1] - b[j * N]))
	for j in range(0, N, 2):
		for i in range(0, N, 2):
			dz = maxf(dz, absf(a[j * N + i] - c[(j / 2) * ((N + 1) / 2) + i / 2]))
	assert_lt(e, 1e-3, "tile edges match")
	assert_lt(dz, 1e-3, "coarse = decimated fine")
	var lo := INF
	var hi := -INF
	for v in a:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	assert_gt(hi - lo, 200.0, "ranges on 512 m (%.0f m)" % (hi - lo))
	assert_near(g.height(100.0, 200.0), g.heights(25, 50, 1, 4.0)[0], 1e-3, "point = tile")
	# синтетика без ключей спектра — как была
	var s0 := TerraGenerator.from_dict({"seed": 3})
	var s1 := TerraGenerator.from_dict({"seed": 3, "spec_amp": 0.0})
	assert_eq(s0.height(1234.0, -567.0), s1.height(1234.0, -567.0), "noise type unchanged")


func test_spectral_brush() -> void:
	if _res["skip"] != "":
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 3})
	for tz in range(-1, 1):
		for tx in range(-1, 1):
			var t := TerraTile.create(0, Vector2i(tx, tz), w.n, 50.0)
			w.mark_dirty(t)
	var b := TerraBrush.new(w)
	b.apply_preset({"op": "spectral", "radius": 100.0, "strength": 1.0, "falloff": "flat", "hardness": 0.95,
		"stamp_height": 40.0, "stamp_mode": 0, "spectral": {"spec_period": 2048.0, "spec_wavelength": 128.0,
		"spec_split": 16.0, "spec_chop": 0.5}})
	assert_eq(b.op, TerraBrush.Op.SPECTRAL, "op from preset")
	var f := TerraBrush.spectral_field(b.spectral)
	var n: int = f["n"]
	var per: float = f["period"]
	var fh: PackedFloat32Array = f["heights"]
	b.begin_stroke(0.0, 0.0)
	b.dab(0.0, 0.0, 0.5)
	var snap := b.end_stroke()
	# прирост = 0.5 с × сила × высота × S(x, z): по миру, без поворота и масштаба мазка
	var xs := PackedFloat32Array()
	var ys := PackedFloat32Array()
	for k in 200:
		var x := randf_range(-60.0, 60.0)
		var z := randf_range(-60.0, 60.0)
		x = roundf(x)
		z = roundf(z)
		var u := fposmod(x / per * n, n)
		var v := fposmod(z / per * n, n)
		var i0 := int(u)
		var j0 := int(v)
		var ax := u - i0
		var az := v - j0
		var s := lerpf(lerpf(fh[j0 * n + i0], fh[j0 * n + (i0 + 1) % n], ax),
			lerpf(fh[((j0 + 1) % n) * n + i0], fh[((j0 + 1) % n) * n + (i0 + 1) % n], ax), az)
		xs.append(s * 20.0)
		ys.append(w.height_at(x, z, 0) - 50.0)
	var err := 0.0
	for k in xs.size():
		err = maxf(err, absf(xs[k] - ys[k]))
	assert_lt(err, 0.6, "delta = field × height (max err %.2f m)" % err)
	# вокруг среднего: тот же узор минус среднее поля (ни вверх, ни вниз в среднем по полю)
	var pts := []
	for k in 50:
		pts.append(Vector2(roundf(randf_range(-60.0, 60.0)), roundf(randf_range(-60.0, 60.0))))
	var h1 := []
	for p in pts:
		h1.append(w.height_at(p.x, p.y, 0))
	b.stamp_mode = 1
	b.begin_stroke(0.0, 0.0)
	b.dab(0.0, 0.0, 0.5)
	b.end_stroke()
	var e2 := 0.0
	for k in pts.size():
		var p: Vector2 = pts[k]
		var inc: float = h1[k] - 50.0
		e2 = maxf(e2, absf(w.height_at(p.x, p.y, 0) - h1[k] - (inc - 20.0 * float(f["mean"]))))
	assert_lt(e2, 1e-3, "mode 1 = pattern minus field mean (err %.4f)" % e2)
	var pd := b.preset_dict("x")
	assert_true(pd.has("spectral"), "preset keeps spectral params")
	TerraBrush.apply_snapshot(w, snap["before"])
	assert_near(w.height_at(0.0, 0.0, 0), 50.0, 1e-4, "undo")
