extends SceneTree
# Выгрузка области (центральный блок 3×3 тайла уровня 1 + запас) и наших полей для сверки с pysheds:
#   godot --headless --path . -s test/export_fields.gd -- <папка>
func _init():
	var out := OS.get_cmdline_user_args()[0] if not OS.get_cmdline_user_args().is_empty() else "/tmp/fields_ref"
	DirAccess.make_dir_recursive_absolute(out)
	var w := TerraWorld.create_memory({"spacing": 1.0, "levels": 4, "generator": {"seed": 11, "mountain_amp": 600.0}})
	var f := TerraFields.new(w)
	f.set_params({"water_level": -100000.0})
	var lv := 1
	# высоты области 5×5 тайлов (запас) и поля центральных 3×3
	var n := 257
	var W := 5 * 256 + 1
	var dem := PackedFloat32Array()
	dem.resize(W * W)
	for tz in 5:
		for tx in 5:
			var t := w.get_tile(lv, tx - 1, tz - 1)
			for j in n:
				for i in n:
					dem[(tz * 256 + j) * W + tx * 256 + i] = t.heights[j * n + i]
	var flow := PackedFloat32Array()
	flow.resize(W * W)
	flow.fill(NAN)
	var slope := flow.duplicate()
	for tz in 3:
		for tx in 3:
			var fl: Array = f.compute_now(lv, tx, tz)
			for j in n:
				for i in n:
					flow[((tz + 1) * 256 + j) * W + (tx + 1) * 256 + i] = fl[5][j * n + i]
					slope[((tz + 1) * 256 + j) * W + (tx + 1) * 256 + i] = fl[0][j * n + i]
	for pair in [["dem", dem], ["flow", flow], ["slope", slope]]:
		var fa := FileAccess.open(out.path_join(pair[0] + ".f32"), FileAccess.WRITE)
		fa.store_buffer((pair[1] as PackedFloat32Array).to_byte_array())
	var meta := FileAccess.open(out.path_join("meta.json"), FileAccess.WRITE)
	meta.store_string(JSON.stringify({"W": W, "spacing": w.spacing_at(lv)}))
	print("exported %d² to %s" % [W, out])
	f.stop()
	quit()
