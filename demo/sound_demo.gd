extends Control
## Стенд семейства «звук»: рабочее место (панель прослушивания, карта ударов и спектр, граф, программа).
##
## Переменные окружения (кадры и проверки без участия человека):
##   BP_LANG=ru|uk|en      язык (по умолчанию ru)
##   BP_EXAMPLE=<ключ>     открыть пример (addons/blueprints/sound/presets/<ключ>.json)
##   BP_PLAY=1             сразу слушать
##   BP_RENDER=<секунды>   отрендерить столько секунд без звуковой карты и напечатать уровни и время
##   BP_STEPS=a,b,...      действия: wait:<секунды> | tab:<вкладка> | fire:<триггер> | preset:<сценарий погоды> | fit
##   BP_PUMP=1             считать звук по кадрам самому (без звуковой карты)
##   BP_QUIT=1             выйти после проверок
##   BP_SHOT=<файл.png>    снять кадр и выйти

var workbench: BpSoundWorkbench


func _ready() -> void:
	var shot := OS.has_environment("BP_SHOT")
	var lang := OS.get_environment("BP_LANG") if OS.has_environment("BP_LANG") else "ru"
	var example := OS.get_environment("BP_EXAMPLE") if OS.has_environment("BP_EXAMPLE") else ""
	workbench = BpSoundWorkbench.new()
	workbench.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(workbench)
	# кадры и проверки не трогают сохранённый проект
	var auto := not shot and not OS.has_environment("BP_RENDER") and not OS.has_environment("BP_QUIT")
	workbench.setup(lang, auto, example if example != "" or not shot else "forest")
	await get_tree().process_frame
	var r: Dictionary = workbench.player.result
	for d in r.get("diagnostics", []):
		print("BP_DIAG %s %s %s" % [d["severity"], d["code"], d["message"]])
	if OS.has_environment("BP_RENDER"):
		var p := workbench.player
		p.engine.load(r["program"], 48000.0, 1, 2)
		for q in r["params"]:
			p.engine.set_value(q["index"], p.value_of(q))
		var secs := float(OS.get_environment("BP_RENDER"))
		var t0 := Time.get_ticks_msec()
		p.engine.render(int(secs * 48000))
		var ms := Time.get_ticks_msec() - t0
		var lv := p.engine.levels()
		print("BP_RENDER %.1f s in %d ms (%.0f%% of real time), LAeq %.1f dB, LZeq %.1f dB, peak %.4f Pa" % [secs, ms, 100.0 * ms / (secs * 1000.0), lv[0], lv[1], lv[2]])
		p.engine.stop()
	if OS.has_environment("BP_PUMP"):
		workbench.player.pump = true
	if OS.has_environment("BP_PLAY"):
		workbench.toggle_play()
	if OS.has_environment("BP_STEPS"):
		for step in OS.get_environment("BP_STEPS").split(",", false):
			await _step(step)
	if shot:
		for i in 3:
			await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(OS.get_environment("BP_SHOT"))
		print("BP_SHOT saved ", OS.get_environment("BP_SHOT"))
		get_tree().quit()
	elif OS.has_environment("BP_QUIT"):
		print("BP_QUIT")
		get_tree().quit()


func _step(step: String) -> void:
	var arg := step.get_slice(":", 1)
	match step.get_slice(":", 0):
		"wait":
			await get_tree().create_timer(float(arg)).timeout
		"tab":
			if workbench.editor != null:
				workbench.editor.set_tab(arg)
		"fire":
			workbench.player.fire(arg)
		"preset":
			workbench.player.set_weather_preset(arg)
			workbench.panel.render()
		"fit":
			if workbench.editor != null:
				workbench.editor.view.fit()
