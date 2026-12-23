extends Control
## Стенд семейства «частицы»: рабочее место (эмиттеры, граф, код, просмотр).
##
## Переменные окружения (кадры без участия человека):
##   BP_LANG=ru|uk|en      язык (по умолчанию ru)
##   BP_PRESET=<id>        открыть пресет (addons/blueprints/particles/presets/<id>.json)
##   BP_SEED=<число>       семя случайных чисел мира (повторяемые кадры)
##   BP_SIM=<шаги>         перед кадром прошагать столько шагов 1/60 с (просмотр на паузе)
##   BP_STEPS=a,b,...      действия: wait:<секунды> | orbit:<yaw>/<pitch>/<dist> | select:<имя эмиттера> | tab:<вкладка> | fit
##   BP_VIEW_ONLY=1        только окно просмотра (без редактора)
##   BP_SOUND=<ключ>       звук ударов: пример верстака звука (addons/blueprints/sound/presets/<ключ>.json)
##   BP_SOUND_PUMP=1       считать звук по кадрам самому (без звуковой карты)
##   BP_SHOT=<файл.png>    снять кадр и выйти; BP_PREVIEW_SHOT=<файл.png> - дополнительно только просмотр

var view: BpParticleView
var workbench: BpParticlesWorkbench


func _ready() -> void:
	var shot := OS.has_environment("BP_SHOT")
	var preset := OS.get_environment("BP_PRESET") if OS.has_environment("BP_PRESET") else "campfire"
	var lang := OS.get_environment("BP_LANG") if OS.has_environment("BP_LANG") else "ru"
	if OS.has_environment("BP_VIEW_ONLY"):
		view = BpParticleView.new()
		view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		if OS.has_environment("BP_SEED"):
			view.seed = int(OS.get_environment("BP_SEED"))
		add_child(view)
		var p: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://addons/blueprints/particles/presets/%s.json" % preset))
		view.load_project(p)
	else:
		workbench = BpParticlesWorkbench.new()
		workbench.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		add_child(workbench)
		workbench.setup(lang, not shot, preset if OS.has_environment("BP_PRESET") or shot else "")
		view = workbench.view
		if OS.has_environment("BP_SEED"):
			view.seed = int(OS.get_environment("BP_SEED"))
			view.restart()
		await get_tree().process_frame
		if OS.has_environment("BP_SOUND"):
			var ex: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://addons/blueprints/sound/presets/%s.json" % OS.get_environment("BP_SOUND")))
			var err := workbench.load_sound(ex, OS.get_environment("BP_SOUND"))
			print("BP_SOUND ", err if err != "" else "ok")
			if OS.has_environment("BP_SOUND_PUMP") and workbench.sound != null:
				workbench.sound.pump = true
	if OS.has_environment("BP_SIM"):
		view.playing = false
		var t0 := Time.get_ticks_msec()
		for i in int(OS.get_environment("BP_SIM")):
			view.world.step(1.0 / 60.0)
		print("BP_SIM %d steps %d ms, particles %d" % [int(OS.get_environment("BP_SIM")), Time.get_ticks_msec() - t0, view.world.particle_count()])
	if OS.has_environment("BP_STEPS"):
		for step in OS.get_environment("BP_STEPS").split(",", false):
			await _step(step)
	if workbench != null and workbench.sound != null:
		var snd := workbench.sound
		print("BP_SOUND_LEVELS playing %s, LAeq %.1f dB, hits %d, viz %s" % [snd.playing, snd.laeq, snd.hits.size(), snd.engine.stats()])
	if shot:
		for i in 3:
			await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(OS.get_environment("BP_SHOT"))
		if OS.has_environment("BP_PREVIEW_SHOT"):
			view.viewport.get_texture().get_image().save_png(OS.get_environment("BP_PREVIEW_SHOT"))
		for id in view.world.compiled:
			var info: Dictionary = view.world.compiled[id]
			if info["error"] != "":
				print("BP_ERROR %s %s" % [id, info["error"]])
			for d in info["diagnostics"]:
				print("BP_DIAG %s %s %s %s" % [id, d["severity"], d["code"], d["message"]])
		print("BP_SHOT saved ", OS.get_environment("BP_SHOT"))
		get_tree().quit()


func _step(step: String) -> void:
	var arg := step.get_slice(":", 1)
	match step.get_slice(":", 0):
		"wait":
			await get_tree().create_timer(float(arg)).timeout
		"orbit":
			var v := arg.split("/")
			view.yaw = float(v[0])
			view.pitch = float(v[1])
			view.dist = float(v[2])
		"select":
			for e in workbench.project["emitters"]:
				if e["name"] == arg:
					workbench.selected = e["id"]
					workbench.view.renderer.selected = e["id"]
					workbench._render_list()
					workbench._mount_editor()
					await get_tree().process_frame
		"tab":
			workbench.editor.set_tab(arg)
		"fit":
			workbench.editor.view.fit()
		"gizmos":
			view.renderer.show_gizmos = arg == "1"
		"ground":
			view.world.scene["ground"] = arg == "1"
