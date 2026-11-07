extends "res://tests/framework/test_case.gd"
## GR1 (god_rays_plan.md): окна полога - canopy.gaps в правилах флоры: доля площади без деревьев полога по шуму pb,
## одинаково на ЦП (TerraFloraRules.gap_keep / clump) и GPU (terra_flora.glsl.inc fl_gap_keep - заголовок FL(11).w).


func test_gaps_loaded_and_packed() -> void:
	var r := TerraFloraRules.load_preset("island")
	assert_near(r.canopy_gaps, 0.2, 1e-6, "окна полога из пресета")
	assert_near(r.pack()[11 * 4 + 3], 0.2, 1e-6, "FL(11).w = доля окон")


func test_gap_keep_shape() -> void:
	var r := TerraFloraRules.load_preset("island")
	assert_near(r.gap_keep(0.3), 1.0, 1e-6, "низкий pb - лес")
	assert_near(r.gap_keep(0.9), 0.0, 1e-6, "высокий pb - окно")
	var prev := 1.0
	for i in 21:
		var k := r.gap_keep(0.5 + i * 0.015)
		assert_true(k <= prev + 1e-6, "не растёт с pb")
		prev = k
	r.canopy_gaps = 0.0
	assert_near(r.gap_keep(0.95), 1.0, 1e-6, "без окон - везде лес")


## Доля окон на большом куске мира - около заданной (pb почти равномерен), полог в окне не растёт
func test_gap_share() -> void:
	var r := TerraFloraRules.load_preset("island")
	var hg := Vector3(150.0, 0.0, 0.0)
	var n := 0
	var g := 0
	for z in range(0, 3000, 15):
		for x in range(0, 3000, 15):
			var inp := r.inputs_at(-9000.0 + x, 19000.0 + z, hg)
			n += 1
			if r.gap_keep(inp[9]) < 0.5:
				g += 1
				assert_near(r.clump(TerraFloraRules.CANOPY, inp), 0.0, 0.5, "в окне густота полога ~0")
	var share := float(g) / n
	assert_gt(share, 0.08, "окон не меньше 8%% (%.3f)" % share)
	assert_lt(share, 0.3, "окон не больше 30%% (%.3f)" % share)
