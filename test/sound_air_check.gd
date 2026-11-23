extends SceneTree
## Проверка патча движка AU1 (воздух, задержка, ФНЧ голоса) после сборки:
##   godot --headless -s res://test/sound_air_check.gd
## Печатает скорость звука, потери ISO 9613-1 и срез фильтра воздуха по расстояниям в трёх погодах.

func _initialize() -> void:
	if not AudioServer.has_method("set_air_conditions"):
		print("AU1: движок без патча")
		quit(1)
		return
	for w in [[20.0, 50.0, "20 °C, 50 %"], [-5.0, 60.0, "−5 °C, 60 %"], [8.0, 95.0, "8 °C, 95 % (дождь)"]]:
		AudioServer.call("set_air_conditions", w[0], w[1])
		var line := "AU1 %s: c=%.1f м/с, 4 кГц %.1f дБ/км; срез:" % [w[2], AudioServer.call("get_speed_of_sound"),
			AudioServer.call("get_air_absorption_db", 4000.0, 1000.0)]
		for d in [10.0, 50.0, 100.0, 300.0, 1000.0, 3000.0]:
			line += " %d м %.0f Гц;" % [d, AudioServer.call("get_air_cutoff_hz", d)]
		print(line)
	var p := AudioStreamPlayer3D.new()
	print("AU1 AudioStreamPlayer3D: air_absorption=%s propagation_delay=%s lowpass_cutoff_hz=%s" % [
		p.get("air_absorption"), p.get("propagation_delay"), p.get("lowpass_cutoff_hz")])
	p.free()
	quit(0)
