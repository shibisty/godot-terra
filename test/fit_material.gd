extends SceneTree
## Подбор рецепта по образцу без редактора (TS6c):
##   godot --headless --path . -s test/fit_material.gd -- --image=фото.png [--image=нормали.png] --width=1.8
##       [--from=mud_tracks] [--quality=normal] [--out=папка]
## В папку out: fit_rec.json (рецепт), fit_img.png (проба), fit_target.png (образец с тем же шагом).

func _init() -> void:
	var paths := PackedStringArray()
	var width := 2.0
	var from := "mud_tracks"
	var quality := "normal"
	var out := "user://fit"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--image="):
			paths.append(a.substr(8))
		elif a.begins_with("--width="):
			width = float(a.substr(8))
		elif a.begins_with("--from="):
			from = a.substr(7)
		elif a.begins_with("--quality="):
			quality = a.substr(10)
		elif a.begins_with("--out="):
			out = a.substr(6)
	var t := TerraMaterialFit.load_target(paths, width)
	if t.is_empty():
		push_error("no image")
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(out)
	var F := TerraMaterialFit.new()
	var t0 := Time.get_ticks_msec()
	var r := F.run(TerraMaterialLab.recipe(from), t, {"quality": quality})
	for l in F.log_lines:
		print(l)
	print("total ms ", Time.get_ticks_msec() - t0)
	(r["image"] as Image).save_png(out.path_join("fit_img.png"))
	(r["target_image"] as Image).save_png(out.path_join("fit_target.png"))
	var f := FileAccess.open(out.path_join("fit_rec.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(r["recipe"], "\t"))
	quit()
