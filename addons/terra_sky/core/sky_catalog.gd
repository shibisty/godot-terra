class_name SkyCatalog
## Данные ночного неба (tools/sky/make_sky_data.py из d3-celestial, BSD-3-Clause, Olaf Frohn): звёзды Hipparcos
## до 6.5^m с ячейками для шейдера неба, карта Млечного Пути, созвездия (линии, названия). Грузится один раз.
## WS0: перенос из Mariner Simulator (scripts/fx/sky_catalog.gd); данные - addons/terra_sky/data/sky (лицензия рядом).

const STARS := "res://addons/terra_sky/data/sky/stars.bin"
const MILKY := "res://addons/terra_sky/data/sky/milkyway.bin"
const CONST := "res://addons/terra_sky/data/sky/constellations.json"
const NAMES := "res://addons/terra_sky/data/sky/starnames.json"
const COLS := 256

static var stars_a: ImageTexture
static var stars_b: ImageTexture
static var cells: ImageTexture
static var cell_n := 24
static var milkyway: ImageTexture
static var constellations: Array = []
static var star_count := 0


static func load_all() -> bool:
	if stars_a != null:
		return true
	var f := FileAccess.open(STARS, FileAccess.READ)
	if f == null:
		push_warning("SkyCatalog: нет " + STARS)
		return false
	if f.get_buffer(4).get_string_from_ascii() != "STAR":
		return false
	f.get_32()                                   # версия
	cell_n = f.get_32()
	var nrec := f.get_32()
	var ncell := f.get_32()
	var rec := f.get_buffer(nrec * 32)
	var tab := f.get_buffer(ncell * 8)
	star_count = nrec
	var rows := int(ceil(float(nrec) / COLS))
	var a := PackedFloat32Array()
	var b := PackedFloat32Array()
	a.resize(COLS * rows * 4)
	b.resize(COLS * rows * 4)
	var r := rec.to_float32_array()
	for i in nrec:
		for k in 4:
			a[i * 4 + k] = r[i * 8 + k]
			b[i * 4 + k] = r[i * 8 + 4 + k]
	stars_a = ImageTexture.create_from_image(Image.create_from_data(COLS, rows, false, Image.FORMAT_RGBAF, a.to_byte_array()))
	stars_b = ImageTexture.create_from_image(Image.create_from_data(COLS, rows, false, Image.FORMAT_RGBAF, b.to_byte_array()))
	cells = ImageTexture.create_from_image(Image.create_from_data(cell_n * cell_n, 6, false, Image.FORMAT_RGF, tab))
	var m := FileAccess.open(MILKY, FileAccess.READ)
	if m and m.get_buffer(4).get_string_from_ascii() == "MILK":
		var w := m.get_32()
		var h := m.get_32()
		var img := Image.create_from_data(w, h, false, Image.FORMAT_L8, m.get_buffer(w * h))
		img.generate_mipmaps()
		milkyway = ImageTexture.create_from_image(img)
	var c := FileAccess.open(CONST, FileAccess.READ)
	if c:
		var j = JSON.parse_string(c.get_as_text())
		if j is Array:
			constellations = j
	return true


## Шейдеру неба - текстуры каталога.
static func apply(mat: ShaderMaterial) -> void:
	if not load_all():
		return
	mat.set_shader_parameter("stars_a", stars_a)
	mat.set_shader_parameter("stars_b", stars_b)
	mat.set_shader_parameter("star_cells", cells)
	mat.set_shader_parameter("star_cols", COLS)
	mat.set_shader_parameter("star_cell_n", cell_n)
	if milkyway:
		mat.set_shader_parameter("milkyway", milkyway)
	mat.set_shader_parameter("catalog_ready", true)


## Экваториальный единичный вектор из [RA°, Dec°] (как в данных d3-celestial: RA -180..180).
static func eq(radec: Array) -> Vector3:
	return Celestial.eq_vec(deg_to_rad(float(radec[0])), deg_to_rad(float(radec[1])))
