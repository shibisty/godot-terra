extends "res://tests/terra/framework/test_case.gd"
## Вулканы (claude/landforms_plan.md п. 7, terracore volcano_apply): стратовулкан вогнутый, щитовой выпуклый,
## шлаковый конус ~32°; кратер с валом; кальдера с ровным дном и крутыми стенками; прорыв сектора; побочные
## конусы; лава течёт вниз, сохраняет объём, застывает с валами; участок мира с отменой.

const N := 200
const CELL := 20.0
const C := 2000.0    # центр участка, м


func _core():
	var c := TerraNative.core()
	return c if c != null and c.has_method("volcano_apply") else null


func before_each() -> void:
	if _core() == null:
		skip("terracore 0.42+ not loaded")


static func _flat(v := 100.0) -> PackedFloat32Array:
	var h := PackedFloat32Array()
	h.resize(N * N)
	h.fill(v)
	return h


func _apply(h: PackedFloat32Array, extra: Dictionary) -> PackedFloat32Array:
	var p := {"cell": CELL, "cx": C, "cz": C, "height": 600.0, "radius": 1800.0, "crater_r": 150.0,
		"crater_d": 80.0, "gullies": 0.0}
	p.merge(extra, true)
	return _core().call("volcano_apply", h, N, N, p)


# высота на расстоянии r (м) от центра в направлении angle°
static func _at(h: PackedFloat32Array, r: float, angle := 0.0) -> float:
	var a := deg_to_rad(angle)
	var i := clampi(roundi((C + cos(a) * r) / CELL), 0, N - 1)
	var j := clampi(roundi((C + sin(a) * r) / CELL), 0, N - 1)
	return h[j * N + i]


func test_profiles_and_crater() -> void:
	if _res["skip"] != "":
		return
	var s := _apply(_flat(), {"type": "strato"})
	var rim := _at(s, 160.0)
	assert_gt(rim, 600.0, "strato rim near the top (%.0f)" % rim)
	assert_lt(_at(s, 0.0), rim - 60.0, "crater below the rim (%.0f vs %.0f)" % [_at(s, 0.0), rim])
	assert_lt(_at(s, 900.0) - 100.0, 0.4 * 600.0, "strato concave: half radius below half height")
	assert_near(_at(s, 1900.0), 100.0, 0.01, "nothing beyond the base")
	var sh := _apply(_flat(), {"type": "shield", "crater_r": 0.0})
	assert_gt(_at(sh, 900.0) - 100.0, 0.6 * 600.0, "shield convex dome")
	# шлаковый конус: склон ~32°
	var cn := _apply(_flat(), {"type": "cinder", "height": 0.0, "radius": 500.0, "crater_r": 80.0, "crater_d": 30.0})
	var sl := (_at(cn, 200.0) - _at(cn, 400.0)) / 200.0
	assert_near(rad_to_deg(atan(sl)), 32.0, 3.0, "cinder cone at the angle of repose")


func test_caldera_floor_and_walls() -> void:
	if _res["skip"] != "":
		return
	var s := _apply(_flat(), {"type": "caldera", "height": 900.0, "caldera_r": 600.0, "caldera_d": 250.0})
	var lo := INF
	var hi := -INF
	for r in [0.0, 100.0, 200.0, 300.0, 400.0]:
		for a in [0.0, 90.0, 200.0]:
			lo = minf(lo, _at(s, r, a))
			hi = maxf(hi, _at(s, r, a))
	assert_lt(hi - lo, 5.0, "flat caldera floor (%.1f m spread)" % (hi - lo))
	var rim := _at(s, 640.0)
	assert_gt(rim - lo, 200.0, "caldera depth (%.0f)" % (rim - lo))
	var steep := 0.0
	for r in range(480, 680, 20):
		steep = maxf(steep, absf(_at(s, r + 20.0) - _at(s, r)) / 20.0)
	assert_gt(rad_to_deg(atan(steep)), 35.0, "steep caldera walls")


func test_breach_and_cones() -> void:
	if _res["skip"] != "":
		return
	var b := _apply(_flat(), {"type": "strato", "breach": 1.0, "breach_dir": 90.0})
	assert_lt(_at(b, 500.0, 90.0), _at(b, 500.0, -90.0) - 100.0, "breached sector lowered")
	var plain := _apply(_flat(), {"type": "strato"})
	var cones := _apply(_flat(), {"type": "strato", "cones": 6, "cone_h": 60.0, "seed": 3})
	var more := 0
	for k in N * N:
		if cones[k] > plain[k] + 15.0:
			more += 1
	assert_gt(more, 20, "parasitic cones raise the flanks (%d cells)" % more)
	var g := _apply(_flat(), {"type": "strato", "gullies": 1.0})
	var dev := 0.0
	for a in range(0, 360, 5):
		dev = maxf(dev, absf(_at(g, 1000.0, a) - _at(plain, 1000.0, a)))
	assert_gt(dev, 5.0, "radial gullies cut the flanks (%.1f m)" % dev)


func test_lava_flows_downhill() -> void:
	if _res["skip"] != "":
		return
	var vol := 2.0e6
	var p := {"type": "strato", "flows": 1, "lava_volume": vol, "lava_yield": 3.0, "breach": 0.0, "seed": 5}
	var lava: PackedFloat32Array = _apply(_flat(), p.merged({"lava_only": true}))
	var sum := 0.0
	var far := 0.0
	var mass_r := 0.0
	for j in N:
		for i in N:
			var t := lava[j * N + i]
			if t > 0.01:
				sum += t
				var r := Vector2(i * CELL - C, j * CELL - C).length()
				far = maxf(far, r)
				mass_r += t * r
	var v := sum * CELL * CELL
	assert_gt(v, vol * 0.95, "lava volume kept (%.0f m³)" % v)
	assert_lt(v, vol * 1.6, "levees add a little (%.0f m³)" % v)
	assert_gt(far, 600.0, "flow reached down the flank (%.0f m)" % far)
	assert_gt(mass_r / sum, 250.0, "lava mass away from the vent")
	var with := _apply(_flat(), p)
	var without := _apply(_flat(), {"type": "strato"})
	var dsum := 0.0
	for k in N * N:
		dsum += with[k] - without[k]
	assert_near(dsum, sum, sum * 0.01, "heights = cone + lava")


func test_world_job_volcano() -> void:
	if _res["skip"] != "":
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 6})
	for tz in range(-1, 1):
		for tx in range(-1, 1):
			var tl := TerraTile.create(2, Vector2i(tx, tz), w.n, 20.0)
			w.mark_dirty(tl)
	var job := TerraErosionJob.new(w)
	job.model = "volcano"
	job.level = 2
	job.size = 1600.0
	job.feather = 50.0
	job.params = {"type": "cinder", "height": 120.0, "radius": 500.0, "crater_r": 80.0, "crater_d": 30.0,
		"gullies": 0.0}
	var snap := job.run_now()
	assert_eq(job.state, "done", "volcano job done")
	assert_gt(w.height_at(100.0, 0.0, 2), 100.0, "cone flank in the world (%.1f)" % w.height_at(100.0, 0.0, 2))
	assert_lt(w.height_at(0.0, 0.0, 2), w.height_at(90.0, 0.0, 2), "crater in the world")
	TerraBrush.apply_snapshot(w, snap["before"])
	assert_near(w.height_at(100.0, 0.0, 2), 20.0, 1e-3, "undo")


## Большой участок (мелкие уровни пропущены — больше 4096 тайлов): грубые уровни пирамиды всё равно пересчитаны —
## гора видна издалека (раньше применение падало до пересчёта предков).
func test_big_region_updates_coarse_levels() -> void:
	if _res["skip"] != "":
		return
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 12, "generator": {"type": "noise", "seed": 3,
		"base": 100.0, "continent_amp": 0.0, "mountain_amp": 0.0, "hills_amp": 10.0, "detail_amp": 0.0}})
	var job := TerraErosionJob.new(w)
	job.model = "volcano"
	job.level = 7
	job.size = 40000.0
	job.feather = 500.0
	job.params = {"type": "strato", "height": 2000.0, "radius": 15000.0, "concavity": 2.6, "crater_r": 0.0,
		"crater_d": 0.0, "gullies": 0.0}
	job.run_now()
	assert_eq(job.state, "done", "job done")
	for lv in [7, 9, 11]:
		var h := w.height_at(0.0, 0.0, lv, lv, true)
		assert_gt(h, 1900.0, "summit on level %d (%.0f)" % [lv, h])
