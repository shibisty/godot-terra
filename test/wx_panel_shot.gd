extends SceneTree
## Снимок панели «Погода и вода» (TerraWeatherSimPanel) поверх малой сцены (море, небо, погода - без мира стенда):
## xvfb-run -a -s "-screen 0 960x540x24" godot --path . -s test/wx_panel_shot.gd -- out.png [вкладка] [сценарий]
## вкладка: wx (погода), sc (сценарий), sky (время и небо), sea (море), water (вода). Одна вкладка за запуск.

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var out := args[0] if args.size() > 0 else "/tmp/wx_panel.png"
	var tab := args[1] if args.size() > 1 else "wx"
	var scen := args[2] if args.size() > 2 else "fair"
	root.size = Vector2i(960, 540)
	var world := Node3D.new()
	root.add_child(world)
	var we := WorldEnvironment.new()
	we.name = "Env"
	we.environment = Environment.new()
	we.environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	world.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	world.add_child(sun)
	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 6.0, 0.0)
	cam.rotation_degrees = Vector3(2.0, 200.0, 0.0)
	cam.far = 60000.0
	world.add_child(cam)
	cam.make_current()
	var sky := TerraSky.new()
	sky.name = "Sky"
	sky.latitude = 35.36
	sky.longitude = 138.73
	sky.day_of_year = 165
	sky.time_of_day = 16.0
	sky.quality = 0
	sky.world_environment = NodePath("../Env")
	sky.sun = NodePath("../Sun")
	world.add_child(sky)
	var ocean := TerraOcean.new()
	ocean.name = "Ocean"
	ocean.quality = 0
	ocean.water_preset = "japan"
	world.add_child(ocean)
	var w := TerraWeather.new()
	w.name = "Weather"
	w.scenario = scen
	w.sky = NodePath("../Sky")
	w.ocean = NodePath("../Ocean")
	w.world_environment = NodePath("../Env")
	world.add_child(w)
	var cl := CanvasLayer.new()
	cl.layer = 7
	root.add_child(cl)
	var p := TerraWeatherSimPanel.new()
	p.save_palette = false
	p.tab = tab
	cl.add_child(p)
	p.bind(w, ocean, sky)
	for i in 3:
		await process_frame
	p.open()
	p.view.call("eval_js", "showTab('%s', true)" % tab)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 6000:
		await process_frame
	p.view.call("call_js", "refresh", [p.get_state()])
	for i in 4:
		await process_frame
	root.get_texture().get_image().save_png(out)
	print("saved ", out, " tab=", tab)
	quit()
