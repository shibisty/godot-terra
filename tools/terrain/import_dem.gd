extends SceneTree
## TS1: импорт DEM в мир из командной строки (после tools/terrain/dem_to_raw.py):
##   godot --headless --path . -s tools/terrain/import_dem.gd -- --world=user://worlds/dem --dem=res://dem/area.json
##       [--spacing=1] [--levels=12]
## Мира нет — создаётся (без генератора: вне DEM — пусто). Затем пирамида над уровнем DEM и сохранение.
## Смотреть: godot --path . -- --world=user://worlds/dem --start=<x>,<z> (км от левого верхнего угла DEM).


func _init() -> void:
	var opts := {}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--") and a.contains("="):
			opts[a.substr(2, a.find("=") - 2)] = a.substr(a.find("=") + 1)
	if not opts.has("world") or not opts.has("dem"):
		printerr("usage: -s tools/terrain/import_dem.gd -- --world=<dir> --dem=<file.json> [--spacing=1] [--levels=12]")
		quit(2)
		return
	var w := TerraWorld.open(opts["world"])
	if w == null:
		w = TerraWorld.create(opts["world"], {"name": opts["world"].get_file(), "spacing": float(opts.get("spacing", 1.0)),
			"levels": int(opts.get("levels", 12))})
	var res := TerraIO.import_dem(w, opts["dem"])
	if res.has("error"):
		printerr("import failed: " + str(res["error"]))
		quit(1)
		return
	print("imported %d tiles at level %d in %d ms" % [res["tiles"], res["level"], res["ms"]])
	var t0 := Time.get_ticks_msec()
	var n := w.build_pyramid(res["level"])
	w.save()
	print("pyramid: %d tiles in %d ms; world %s, geo %s" % [n, Time.get_ticks_msec() - t0, opts["world"],
		str(w.meta.get("geo", {}))])
	quit(0)
