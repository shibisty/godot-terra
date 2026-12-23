extends "res://tests/terra/framework/test_case.gd"
## Маска острова генератора (island_r): суша в круге, берег изрезан, за берегом — шельф и глубина; тайл и точка
## совпадают; внутри суши тайл не меняется; открытое море — ровное дно.

const P := {"type": "noise", "seed": 21, "base": 120.0, "continent_amp": 150.0, "continent_freq": 1.5e-05,
	"mountain_amp": 500.0, "mountain_freq": 7e-05, "hills_amp": 60.0, "hills_freq": 0.0004, "detail_amp": 1.5,
	"detail_freq": 0.0083, "island_r": 25000.0, "island_shore": 2200.0, "island_coast": 3000.0,
	"island_shelf": 25.0, "island_depth": 400.0}


func test_land_sea_and_floor() -> void:
	var g := TerraGenerator.from_dict(P)
	var plain := TerraGenerator.from_dict(P.merged({"island_r": 0.0}, true))
	assert_near(g.height(1000.0, 2000.0), plain.height(1000.0, 2000.0), 1e-3, "deep inland unchanged")
	assert_lt(g.height(0.0, 40000.0), -300.0, "open sea far away")
	assert_near(g.height(0.0, 60000.0), -400.0, 1e-3, "flat deep floor")
	# по лучу наружу высота переходит через 0 где-то у радиуса (± извилины)
	var crossing := -1.0
	for k in range(150, 360):
		var r := k * 100.0
		if g.height(r * 0.6, r * 0.8) < 0.0:
			crossing = r
			break
	assert_between(crossing, 25000.0 - 3000.0 * 1.4 - 2200.0, 25000.0 + 3000.0 * 1.4 + 1000.0, "coast near the radius (%.0f)" % crossing)


func test_coast_is_irregular() -> void:
	var g := TerraGenerator.from_dict(P)
	var rs := []
	for a in range(0, 360, 15):
		var d := Vector2(sin(deg_to_rad(a)), cos(deg_to_rad(a)))
		for k in range(150, 360):
			if g.height(d.x * k * 100.0, d.y * k * 100.0) < 0.0:
				rs.append(k * 100.0)
				break
	rs.sort()
	assert_gt(rs[-1] - rs[0], 1500.0, "coast radius varies (%.0f..%.0f)" % [rs[0], rs[-1]])


func test_tile_matches_point() -> void:
	var g := TerraGenerator.from_dict(P)
	var n := 33
	var sp := 64.0
	var gx0 := int(23000.0 / sp)
	var gz0 := int(5000.0 / sp)
	var h := g.heights(gx0, gz0, n, sp)
	var worst := 0.0
	for j in [0, 7, 16, 32]:
		for i in [0, 9, 16, 32]:
			var e := absf(h[j * n + i] - g.height(float(gx0 + i) * sp, float(gz0 + j) * sp))
			worst = maxf(worst, e)
	# извилины в тайле — билинейно по сетке 17×17: на краях берега разница — сантиметры–метры
	assert_lt(worst, 3.0, "tile ≈ point (%.2f m)" % worst)
