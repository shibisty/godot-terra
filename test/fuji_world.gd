extends SceneTree
## Мир для сцены «сакура и Фудзи»: остров радиусом ~25 км (берег изрезан, вокруг — море: шельф 25 м, дальше до
## 400 м), Фудзи (стратовулкан 3.7 км, барранкосы, побочные конусы) в (0, 0), гора средней дали в (2.5, 13) км;
## между подножием и берегом — холмистая равнина (под лес). godot --headless --path . -s test/fuji_world.gd -- res://worlds/fuji

func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var dir := a[0] if a.size() > 0 else "res://worlds/fuji"
	var w := TerraWorld.create(ProjectSettings.globalize_path(dir), {"name": "fuji", "spacing": 1.0, "levels": 12,
		"generator": {"type": "noise", "seed": 21, "base": 120.0, "continent_amp": 150.0, "continent_freq": 1.5e-05,
			"mountain_amp": 500.0, "mountain_freq": 7.0e-05, "hills_amp": 60.0, "hills_freq": 0.0004,
			"detail_amp": 1.5, "detail_freq": 0.0083,
			"island_r": 25000.0, "island_cx": 0.0, "island_cz": 0.0, "island_shore": 2200.0, "island_coast": 3000.0,
			"island_shelf": 25.0, "island_depth": 400.0}})
	var jobs := [
		{"cx": 0.0, "cz": 0.0, "level": 5, "size": 38000.0, "p": {"type": "strato", "height": 3600.0, "radius": 17000.0, "concavity": 2.6,
			"crater_r": 380.0, "crater_d": 200.0, "gullies": 1.0, "cones": 4, "cone_h": 120.0, "seed": 3}},
		{"cx": 2500.0, "cz": 13000.0, "level": 5, "size": 17000.0, "p": {"type": "strato", "height": 1150.0,
			"radius": 7500.0, "crater_r": 0.0, "crater_d": 0.0, "gullies": 1.0, "seed": 8}},
	]
	for j in jobs:
		var job := TerraErosionJob.new(w)
		job.model = "volcano"
		job.level = j["level"]
		job.cx = j["cx"]
		job.cz = j["cz"]
		job.size = j["size"]
		job.feather = 800.0
		job.params = j["p"]
		var t0 := Time.get_ticks_msec()
		job.run_now()
		print("volcano at ", j["cx"], ",", j["cz"], " ", job.state, " ", Time.get_ticks_msec() - t0, " ms")
	for lv in [4, 7, 9, 11]:
		print("L", lv, " summit ", w.height_at(0.0, 0.0, lv, lv, true), " mid ", w.height_at(2500.0, 13000.0, lv, lv, true),
			" plain ", w.height_at(0.0, 30000.0, lv, lv, true))
	print("save ", w.save())
	quit()
