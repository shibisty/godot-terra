@tool
class_name TerraIO
extends RefCounted
## TS1: импорт и экспорт карт высот.
##
## Сетка: отсчёт (i, j) источника ложится в глобальный отсчёт (gx0 + i, gz0 + j) уровня `level`, т. е. в точку мира
## ((gx0 + i)·spacing_at(level), (gz0 + j)·spacing_at(level)). Без пересэмплирования: DEM 30 м в мире со spacing 1 м
## кладётся на уровень, где шаг ближе всего (level_for_spacing), — выравнивание по сетке точное.
## Импорт идёт полосами по строке тайлов: память — одна полоса (большой DEM не грузится целиком); после каждой
## полосы тайлы сохраняются и выгружаются (если у мира есть папка). Уже существующие тайлы дополняются: отсчёты вне
## источника и NaN источника не трогают прежние данные.
## Форматы: Image (любой, приводится к FORMAT_RF; 8-битные PNG — 0..1), raw R16 (u16) / R32 (f32) little-endian
## (Blender, Gaea, World Machine, GDAL: `gdal_translate -of ENVI -ot Float32`), EXR через Image.
## Экспорт: прямоугольник глобальных отсчётов уровня → массив / EXR (FORMAT_RF) / raw R16 / R32.


## Уровень, чей шаг ближе всего к шагу источника (по логарифму).
static func level_for_spacing(world: TerraWorld, src_spacing: float) -> int:
	var lv := int(round(log(src_spacing / world.spacing) / log(2.0)))
	return clampi(lv, 0, world.levels - 1)


## Глобальный отсчёт уровня, ближайший к координате мира (м).
static func snap(world: TerraWorld, level: int, world_m: float) -> int:
	return int(round(world_m / world.spacing_at(level)))


## Импорт Image. scale/offset: h = v·scale + offset. Возвращает {tiles, ms} или {error}.
static func import_image(world: TerraWorld, img: Image, level: int, gx0: int, gz0: int, scale := 1.0,
		offset := 0.0) -> Dictionary:
	var im := img.duplicate() as Image
	if im.is_compressed():
		im.decompress()
	if im.get_format() != Image.FORMAT_RF:
		im.convert(Image.FORMAT_RF)
	var w := im.get_width()
	var data := im.get_data().to_float32_array()
	var rows := func(j0: int, cnt: int) -> PackedFloat32Array:
		return data.slice(j0 * w, (j0 + cnt) * w)
	return _import_rows(world, rows, w, im.get_height(), level, gx0, gz0, scale, offset)


## Импорт raw-файла (fmt: "r16" — u16, "r32" — f32), строки сверху вниз (j растёт к +z), little-endian.
## nodata — значение «нет данных» в единицах файла (NaN-ы для f32 и так пустота).
static func import_raw(world: TerraWorld, path: String, width: int, height: int, fmt: String, level: int,
		gx0: int, gz0: int, scale := 1.0, offset := 0.0, nodata = null) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"error": "cannot open " + path}
	var bpp := 2 if fmt == "r16" else 4
	if fmt != "r16" and fmt != "r32":
		return {"error": "unknown format " + fmt}
	if f.get_length() < width * height * bpp:
		return {"error": "file is smaller than %d×%d %s" % [width, height, fmt]}
	var rows := func(j0: int, cnt: int) -> PackedFloat32Array:
		f.seek(j0 * width * bpp)
		var raw := f.get_buffer(cnt * width * bpp)
		var out: PackedFloat32Array
		if bpp == 2:
			out = PackedFloat32Array()
			out.resize(cnt * width)
			for i in cnt * width:
				var v := raw.decode_u16(i * 2)
				out[i] = NAN if nodata != null and v == int(nodata) else float(v)
		else:
			out = raw.to_float32_array()
			if nodata != null:
				for i in out.size():
					if out[i] == float(nodata):
						out[i] = NAN
		return out
	return _import_rows(world, rows, width, height, level, gx0, gz0, scale, offset)


static func _import_rows(world: TerraWorld, rows: Callable, w: int, h: int, level: int, gx0: int, gz0: int,
		scale: float, offset: float) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var m := world.n - 1
	var tx0 := floori(float(gx0) / m)
	var tx1 := floori(float(gx0 + w - 1) / m)
	var tz0 := floori(float(gz0) / m)
	var tz1 := floori(float(gz0 + h - 1) / m)
	var tiles := 0
	for tz in range(tz0, tz1 + 1):
		# строки источника, попадающие в эту строку тайлов (с общим краем)
		var gz_a := maxi(tz * m, gz0)
		var gz_b := mini(tz * m + m, gz0 + h - 1)
		var band: PackedFloat32Array = rows.call(gz_a - gz0, gz_b - gz_a + 1)
		var band_keys := []
		for tx in range(tx0, tx1 + 1):
			var tile := world.get_tile(level, tx, tz, true)
			if tile.generated:
				tile = TerraTile.create(level, Vector2i(tx, tz), world.n)
			var hs := tile.heights
			var gx_a := maxi(tx * m, gx0)
			var gx_b := mini(tx * m + m, gx0 + w - 1)
			if gx_a > gx_b:
				continue
			for gz in range(gz_a, gz_b + 1):
				var src_row := (gz - gz_a) * w
				var dst_row := (gz - tz * m) * world.n
				for gx in range(gx_a, gx_b + 1):
					var v := band[src_row + gx - gx0]
					if not is_nan(v):
						hs[dst_row + gx - tx * m] = v * scale + offset
			tile.heights = hs
			world.mark_dirty(tile)
			band_keys.append(tile.key())
			tiles += 1
		if world.store != null:
			var err := world.save()
			if err != OK:
				return {"error": "save failed: %s" % error_string(err)}
			for k in band_keys:
				world.evict(k)
	return {"tiles": tiles, "ms": Time.get_ticks_msec() - t0}


## DEM, подготовленный tools/terrain/dem_to_raw.py (<имя>.json + <имя>.r32). Первый импорт задаёт геопривязку
## мира (meta.geo: CRS и «ноль» мира — левый верхний угол DEM); x мира = восток − E0, z = N0 − север.
## Возвращает {tiles, ms, level, gx0, gz0} или {error}. Пирамиду над уровнем DEM строит build_pyramid.
static func import_dem(world: TerraWorld, json_path: String) -> Dictionary:
	var d = JSON.parse_string(FileAccess.get_file_as_string(json_path))
	if not (d is Dictionary) or d.get("format", "") != "terra-dem":
		return {"error": "not a terra-dem sidecar: " + json_path}
	var level := int(d["level"])
	var step := float(d["spacing"])
	if level < 0 or level >= world.levels or absf(world.spacing_at(level) - step) > step * 1e-6:
		return {"error": "DEM step %.3f m does not match level %d of this world (%.3f m): rerun dem_to_raw.py with --world-spacing %s" % [
			step, level, world.spacing_at(clampi(level, 0, world.levels - 1)), str(world.spacing)]}
	var geo: Dictionary = world.meta.get("geo", {})
	if geo.is_empty():
		geo = {"crs": d["crs"], "e0": float(d["left"]), "n0": float(d["top"])}
		world.meta["geo"] = geo
		world.save_meta()
	elif str(geo.get("crs")) != str(d["crs"]):
		return {"error": "DEM CRS %s differs from the world's %s" % [d["crs"], geo.get("crs")]}
	var wx0 := float(d["left"]) - float(geo["e0"])
	var wz0 := float(geo["n0"]) - float(d["top"])
	var gx0 := snap(world, level, wx0)
	var gz0 := snap(world, level, wz0)
	var raw_path := json_path.get_base_dir().path_join(str(d["file"]))
	var res := import_raw(world, raw_path, int(d["width"]), int(d["height"]), "r32", level, gx0, gz0)
	res["level"] = level
	res["gx0"] = gx0
	res["gz0"] = gz0
	return res


## Прямоугольник глобальных отсчётов уровня (w×h) → массив высот (NaN — нет данных). load — грузить тайлы
## с диска/генератора, которых нет в кэше (временно, в кэш не кладутся).
static func read_region(world: TerraWorld, level: int, gx0: int, gz0: int, w: int, h: int, load := true) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(w * h)
	out.fill(NAN)
	var m := world.n - 1
	for tz in range(floori(float(gz0) / m), floori(float(gz0 + h - 1) / m) + 1):
		for tx in range(floori(float(gx0) / m), floori(float(gx0 + w - 1) / m) + 1):
			var t := world.cached(level, tx, tz)
			if t == null and load:
				t = world.load_tile(level, tx, tz)
			if t == null:
				continue
			var gx_a := maxi(tx * m, gx0)
			var gx_b := mini(tx * m + m, gx0 + w - 1)
			var gz_a := maxi(tz * m, gz0)
			var gz_b := mini(tz * m + m, gz0 + h - 1)
			for gz in range(gz_a, gz_b + 1):
				var src_row := (gz - tz * m) * world.n - tx * m
				var dst_row := (gz - gz0) * w - gx0
				for gx in range(gx_a, gx_b + 1):
					out[dst_row + gx] = t.heights[src_row + gx]
	return out


static func export_exr(world: TerraWorld, level: int, gx0: int, gz0: int, w: int, h: int, path: String) -> Error:
	var data := read_region(world, level, gx0, gz0, w, h)
	var img := Image.create_from_data(w, h, false, Image.FORMAT_RF, data.to_byte_array())
	return img.save_exr(path, true)


## raw: "r32" — f32 как есть (NaN остаются), "r16" — u16 = round((h − offset) / scale), NaN → nodata16.
static func export_raw(world: TerraWorld, level: int, gx0: int, gz0: int, w: int, h: int, path: String,
		fmt := "r32", scale := 1.0, offset := 0.0, nodata16 := 0) -> Error:
	var data := read_region(world, level, gx0, gz0, w, h)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	if fmt == "r32":
		f.store_buffer(data.to_byte_array())
	elif fmt == "r16":
		var b := PackedByteArray()
		b.resize(w * h * 2)
		for i in w * h:
			var v := data[i]
			b.encode_u16(i * 2, nodata16 if is_nan(v) else clampi(int(round((v - offset) / scale)), 0, 65535))
		f.store_buffer(b)
	else:
		return ERR_INVALID_PARAMETER
	return OK
