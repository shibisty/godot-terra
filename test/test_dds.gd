extends SceneTree
## 23.11: проверка плагина DDS (addons/terra/plugins/dds) на файлах test/dds/ — кратер 256², одна картинка в разных
## форматах (собраны на Python по описанию формата Microsoft; PIL читает их так же). Запуск:
##   godot --headless --path . -s res://test/test_dds.gd
## Ожидание (канал R, 0..1): (128,128) 0,0 — дно; (128,48) 1,0 — вал; (0,0) 0,355; (200,128) 0,892.

const PTS := [[128, 128, 0.0], [128, 48, 1.0], [0, 0, 0.3548], [200, 128, 0.8917]]
const FILES := {"crater_r16_dx10.dds": 0.001, "crater_r32f_d3d.dds": 0.001, "crater_r32f_dx10.dds": 0.001,
	"crater_l16_legacy.dds": 0.001, "crater_l8_legacy.dds": 0.006, "crater_bgra8_dx10.dds": 0.006,
	"crater_bgra8_legacy.dds": 0.006, "crater_rgb565_legacy.dds": 0.04, "crater_bc4_ati1.dds": 0.04,
	"crater_bc4_dx10.dds": 0.04, "crater_bc1_dxt1.dds": 0.12}


func _init() -> void:
	var bad := 0
	print("плагины Terra: ", TerraPlugins.all().map(func(p): return (p as TerraPlugin).plugin_id()))
	print("расширения картинок: ", TerraPlugins.image_extensions())
	for fn in FILES:
		var img := TerraPlugins.load_image("res://test/dds/" + str(fn))
		if img == null:
			print("ПРОВЕРИТЬ %s: не прочиталось" % fn)
			bad += 1
			continue
		var worst := 0.0
		var got := PackedStringArray()
		for p in PTS:
			var c := img.get_pixel(int(p[0]), int(p[1]))
			worst = maxf(worst, absf(c.r - float(p[2])))
			got.append("%.3f" % c.r)
		var ok := img.get_width() == 256 and img.get_height() == 256 and worst <= float(FILES[fn])
		if not ok:
			bad += 1
		print("%s %s: %d×%d, формат %d, R в точках %s, отклонение %.4f (допуск %.3f)" % ["норма" if ok else "ПРОВЕРИТЬ", fn,
			img.get_width(), img.get_height(), img.get_format(), ", ".join(got), worst, float(FILES[fn])])
	print("DDS: %s" % ("норма" if bad == 0 else "ПРОВЕРИТЬ (%d)" % bad))
	quit(bad)
