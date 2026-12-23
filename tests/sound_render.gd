extends SceneTree
## Время рендера примеров звука на этом ПК (без окна и без звуковой карты): каждый пример - N секунд при 48 кГц,
## входы - из его настроек прослушивания. `godot --headless --path . -s tests/sound_render.gd -- <секунды>`.

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var secs := float(args[0]) if args.size() > 0 else 10.0
	if not ClassDB.class_exists("BpSoundNative"):
		print("BP_RENDER no native library")
		quit(1)
		return
	var reg := BpSound.registry()
	var index: Array = JSON.parse_string(FileAccess.get_file_as_string("res://addons/blueprints/sound/presets/index.json"))
	for ex in index:
		var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://addons/blueprints/sound/presets/%s.json" % ex["key"]))
		var p := BpSoundPlayer.new(reg)
		p.load_bundle(d)
		var r := p.result
		var e := BpSoundNative.new()
		var err: String = e.load(r["program"], 48000.0, 1, 2)
		if err != "":
			print("BP_RENDER %s: %s" % [ex["key"], err])
			p.free()
			continue
		for q in r["params"]:
			e.set_value(q["index"], p.value_of(q))
		var t0 := Time.get_ticks_usec()
		e.render(int(secs * 48000))
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		var lv := e.levels()
		print("BP_RENDER %-9s %.0f s in %5.0f ms (%4.1f%% of real time), LAeq %.1f dB, LZeq %.1f dB, peak %.4f Pa" % [ex["key"], secs, ms, ms / (secs * 10.0), lv[0], lv[1], lv[2]])
		e.stop()
		p.free()
	print("BP_RENDER done")
	quit()
