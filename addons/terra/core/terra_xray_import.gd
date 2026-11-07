@tool
class_name TerraXrayImport
extends RefCounted
## Перенос террейна уровня X-Ray (Зов Припяти) в мир Terra. Данные готовит tools/xray (xray_level_export +
## prepare_xray_level.py): папка с level.json, height.r32, control.u32, water.r32, trees.json, color.png.
## Оси: x Terra = x X-Ray, y = y, z Terra = −z X-Ray (X-Ray — левосторонняя система; так карта не зеркалится).
## Мир без генератора: тайлы уровня 0 (шаг cell) в прямоугольнике уровня, края — продолжение крайних отсчётов;
## пирамида над ним — build_pyramid. Слой поверхностей — классы уровня (земля, песок, трава, трещины, асфальт,
## галька, плиты, ил, грязь, подстилка) в control map; библиотека — library().

## Прочитать level.json подготовленной папки ({} — нет).
static func read_meta(prep_dir: String) -> Dictionary:
	var p := prep_dir.path_join("level.json")
	if not FileAccess.file_exists(p):
		return {}
	var d = JSON.parse_string(FileAccess.get_file_as_string(p))
	return d if d is Dictionary else {}


## Библиотека поверхностей уровня (порядок — классы level.json = номера в control map). calibrate: оттенок
## (tint) каждой поверхности — средний цвет террейна уровня на этом классе / средний цвет нашего материала (в
## линейном цвете): палитра уровня, рисунок — наш.
static func library(meta: Dictionary, calibrate := true) -> TerraSurfaceLibrary:
	var L := TerraSurfaceLibrary.new()
	var arr: Array[TerraSurfaceType] = []
	for c in meta.get("classes", []):
		var s := TerraPresets.shared().surface_type(str(c.get("surface", "soil")))
		if s == null:
			s = TerraPresets.shared().surface_type("soil")
		s.name = str(c.get("name", s.name))
		s.resource_name = s.name
		var target = c.get("color")
		if calibrate and target is Array and target.size() == 3:
			s.tint = tint_for(s, Color(float(target[0]), float(target[1]), float(target[2])),
				str(c.get("calibrate", "color")) == "luma")
		arr.append(s)
	L.surfaces = arr
	# поверхности «авто» не нужны: всё покрашено; подстилка — детали у опушки (листья, хвоя)
	return L


## Оттенок поверхности s, чтобы её средний цвет стал target (sRGB): по каналам в линейном цвете (luma — только
## яркость, свой оттенок материала: классы, которых в уровне нет, — подстилка), мягко (степень 0.8), 0.3..1.6.
static func tint_for(s: TerraSurfaceType, target: Color, luma := false) -> Color:
	var mean := s.color
	var mid := s.lab_material()
	if mid != "" and TerraMaterialLab.available():
		var rec := TerraMaterialLab.recipe(mid)
		if not rec.is_empty():
			var lab := TerraMaterialLab.new()
			if lab.bake(rec, 128):
				mean = lab.mean_color()
	var a := mean.srgb_to_linear()
	var b := target.srgb_to_linear()
	var k := func(x: float, y: float) -> float: return clampf(pow(y / maxf(x, 1e-4), 0.8), 0.3, 1.6)
	var full := Color(k.call(a.r, b.r), k.call(a.g, b.g), k.call(a.b, b.b))
	if luma:
		# своего класса в уровне нет (подстилка): половина — яркость, половина — палитра уровня (без кислотных цветов)
		var la := 0.2126 * a.r + 0.7152 * a.g + 0.0722 * a.b
		var lb := 0.2126 * b.r + 0.7152 * b.g + 0.0722 * b.b
		var t: float = k.call(la, lb)
		return Color(t, t, t).lerp(full, 0.5)
	return full


## Импорт: мир world_dir создаётся заново (папка должна быть пустой или без world.json). Возвращает
## {tiles, ms, meta} или {error}.
static func import_level(prep_dir: String, world_dir: String, levels := 12) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var meta := read_meta(prep_dir)
	if meta.is_empty():
		return {"error": "нет level.json в " + prep_dir}
	if FileAccess.file_exists(world_dir.path_join("world.json")):
		return {"error": "мир уже есть: " + world_dir}
	var W := int(meta["w"])
	var H := int(meta["h"])
	var cell := float(meta["cell"])
	var gx0 := int(meta["gx0"])
	var gz0 := int(meta["gz0"])
	var hb := FileAccess.get_file_as_bytes(prep_dir.path_join("height.r32"))
	var cb := FileAccess.get_file_as_bytes(prep_dir.path_join("control.u32"))
	if hb.size() != W * H * 4 or cb.size() != W * H * 4:
		return {"error": "размер height.r32 / control.u32 не совпадает с level.json"}
	var hs := hb.to_float32_array()
	var cs := cb.to_int32_array()
	var wm := {"source": "xray", "level": meta.get("level", ""), "axes": meta.get("axes", ""),
		"water_level": meta.get("water_level"), "origin_cell": [gx0, gz0], "size": [W, H],
		"prepared": ProjectSettings.localize_path(prep_dir)}
	var world := TerraWorld.create(world_dir, {"name": str(meta.get("level", "xray")).get_file(), "spacing": cell,
		"levels": levels, "generator": null, "meta": wm})
	if world == null:
		return {"error": "не создан мир " + world_dir}
	var n := world.n
	var m := n - 1
	var tx0 := floori(float(gx0) / m)
	var tx1 := floori(float(gx0 + W - 1) / m)
	var tz0 := floori(float(gz0) / m)
	var tz1 := floori(float(gz0 + H - 1) / m)
	var tiles := 0
	for tz in range(tz0, tz1 + 1):
		var keys := []
		for tx in range(tx0, tx1 + 1):
			var tile := TerraTile.create(0, Vector2i(tx, tz), n)
			var th := PackedFloat32Array()
			th.resize(n * n)
			var tc := PackedInt32Array()
			tc.resize(n * n)
			for j in n:
				var sj := clampi(tz * m + j - gz0, 0, H - 1)
				var row := sj * W
				for i in n:
					var si := clampi(tx * m + i - gx0, 0, W - 1)
					th[j * n + i] = hs[row + si]
					tc[j * n + i] = cs[row + si]
			tile.heights = th
			tile.control = tc
			world.insert(tile)
			world.mark_dirty(tile)
			keys.append(tile.key())
			tiles += 1
		var err := world.save()
		if err != OK:
			return {"error": "запись тайлов: %s" % error_string(err)}
		for k in keys:
			world.evict(k, true)
	world.build_pyramid(0)
	var err2 := world.save()
	if err2 != OK:
		return {"error": "запись пирамиды: %s" % error_string(err2)}
	# данные уровня для следующих шагов (флора, вода, обратный перенос) — рядом с миром
	var xd := world_dir.path_join("xray")
	DirAccess.make_dir_recursive_absolute(xd)
	for f in ["level.json", "trees.json", "color.png", "classes.png", "covered.png", "water.r32"]:
		var src := prep_dir.path_join(f)
		if FileAccess.file_exists(src):
			DirAccess.copy_absolute(ProjectSettings.globalize_path(src), ProjectSettings.globalize_path(xd.path_join(f)))
	return {"tiles": tiles, "ms": Time.get_ticks_msec() - t0, "meta": meta}
