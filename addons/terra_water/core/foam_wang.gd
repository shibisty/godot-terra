@tool
class_name FoamWang
extends RefCounted
## W30.1/W30.2: процедурная пена (многослойный материал, правка 31.10) - атлас плиток Ванга по стадиям возраста (C++ FoamTiles по рецепту
## data/ocean/foam_recipe.json). Стадии печёт WorkerThreadPool (по стадии на поток, при запуске игры; пока печётся -
## вода рисует пену старой текстурой foam.bin), результат кладётся в кэш user://foam_wang_<хеш рецепта>.bin и при
## следующих запусках читается сразу. Готовый атлас - Texture2DArray (слой = стадия, мипы до 3: рамка pad плиток
## держит фильтрацию на стыках), его берёт шейдер моря (foam_wang, foam_wang_p).
## Без библиотеки shipcore или без GPU (тесты) - не печётся; фоторежим (трассировка) - по-прежнему foam.bin.

const RECIPE := "res://addons/terra_water/data/ocean/foam_recipe.json"
const MIPS := 4
## W30.3: пузыри вблизи (в шейдере моря, ячейки Ворлея мельче атласа): ячейки крупных и мелких, м; радиус - доля
## ячейки (мелких больше); как BUB_CELL, BUB_R0/1 в ocean_fft.gdshaderinc
const BUB_CELL := Vector2(0.05, 0.02)
const BUB_R0 := 0.22
const BUB_R1 := 0.45
## W30.4: пена - рассеивающий слой: транспортная длина, м (порядка размера пузыря); непрозрачность самого тонкого
## слоя (как FOAM_LSTAR, FOAM_OP_MIN в ocean_fft.gdshaderinc)
const FOAM_LSTAR := 0.003
const FOAM_OP_MIN := 0.8

static var texture: Texture2DArray
static var ready := false
static var params := Vector4(4.0, 256.0, 8.0, 6.0)   ## плитка м, пикселей плитки, рамка, стадий
static var _tiles: RefCounted
static var _task := -1
static var _layers: Array = []
static var _recipe := {}
static var bake_ms := 0.0


static func recipe() -> Dictionary:
	if _recipe.is_empty():
		var j: Variant = JSON.parse_string(FileAccess.get_file_as_string(RECIPE))
		_recipe = j if j is Dictionary else {}
	return _recipe


static func available() -> bool:
	return ClassDB.class_exists("FoamTiles")


static func cache_path(r: Dictionary) -> String:
	return "user://foam_wang_%08x.bin" % (hash(JSON.stringify(r)) & 0x7fffffff)


## Начать (или продолжить): кэш - сразу, иначе печь в потоках. Вызывать каждый кадр, пока не ready.
static func poll() -> bool:
	if ready:
		return true
	if not available() or DisplayServer.get_name() == "headless":
		return false
	var r := recipe()
	if r.is_empty():
		return false
	if _tiles == null:
		_tiles = ClassDB.instantiate("FoamTiles")
		if not _tiles.call("set_recipe", r):
			push_error("FoamWang: bad recipe %s" % RECIPE)
			return false
		params = Vector4(float(_tiles.call("tile_m")), float(_tiles.call("tile_px")), float(_tiles.call("pad")), float(_tiles.call("stage_count")))
		var data := load_cache(cache_path(r), int(params.w), int(_tiles.call("atlas_px")))
		if not data.is_empty():
			_layers = data
			_finish()
			return true
		_layers.resize(int(params.w))
		bake_ms = Time.get_ticks_msec()
		_task = WorkerThreadPool.add_group_task(_bake_one, int(params.w), -1, true, "FoamWang")
		return false
	if _task >= 0 and WorkerThreadPool.is_group_task_completed(_task):
		WorkerThreadPool.wait_for_group_task_completion(_task)
		_task = -1
		bake_ms = Time.get_ticks_msec() - bake_ms
		save_cache(cache_path(r), _layers, int(_tiles.call("atlas_px")))
		_finish()
	return ready


static func _bake_one(i: int) -> void:
	_layers[i] = _tiles.call("bake_stage", i)


static func _finish() -> void:
	var w := int(_tiles.call("atlas_px"))
	var imgs: Array[Image] = []
	for d in _layers:
		var img := Image.create_from_data(w, w, false, Image.FORMAT_RGBA8, d)
		img.generate_mipmaps()
		imgs.append(img)
	texture = Texture2DArray.new()
	texture.create_from_images(imgs)
	_layers = []
	ready = true


## Кэш: 'FWG1', стадий, сторона атласа, затем стадии RGBA8 подряд.
static func save_cache(path: String, layers: Array, w: int) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.store_buffer("FWG1".to_ascii_buffer())
	f.store_32(layers.size())
	f.store_32(w)
	for d in layers:
		f.store_buffer(d)


static func load_cache(path: String, n: int, w: int) -> Array:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null or f.get_buffer(4).get_string_from_ascii() != "FWG1":
		return []
	if f.get_32() != n or f.get_32() != w:
		return []
	var out := []
	for i in n:
		var d := f.get_buffer(w * w * 4)
		if d.size() != w * w * 4:
			return []
		out.append(d)
	return out


## Сложение слоёв по стадиям для шейдера (рецепт, shade): вес дыр, порог дыр, глубина пузырей, мягкость толщи.
static func shade() -> Array:
	var out := []
	var st: Array = recipe().get("stages", [])
	for i in 8:
		var sh: Dictionary = (st[mini(i, st.size() - 1)] as Dictionary).get("shade", {}) if not st.is_empty() else {}
		out.append(Vector4(float(sh.get("holes", 0.5)), float(sh.get("cut", 0.5)), float(sh.get("bubbles", 0.4)), float(sh.get("soft", 0.15))))
	return out


## Униформы для материала моря.
static func apply(m: ShaderMaterial) -> void:
	if ready and texture:
		m.set_shader_parameter("foam_wang", texture)
		m.set_shader_parameter("foam_wang_p", params)
		m.set_shader_parameter("foam_wang_on", true)
		m.set_shader_parameter("foam_shade", shade())
	else:
		m.set_shader_parameter("foam_wang_on", false)


## W30.3: видимость слоя пузырей ячейки cell (м) при следе пикселя fpr (м) - как bubble_vis в шейдере.
static func bubble_vis(fpr: float, cell: float) -> float:
	var t := clampf((fpr - 0.08 * cell) / (0.08 * cell), 0.0, 1.0)
	return 1.0 - t * t * (3.0 - 2.0 * t)


static func _bub_hash(cx: int, cy: int, salt: int) -> int:
	var h := ((cx * 1597334677) ^ (cy * 3812015801) ^ (salt * 2654435769)) & 0xFFFFFFFF
	h ^= h >> 16
	h = (h * 2246822519) & 0xFFFFFFFF
	h ^= h >> 13
	h = (h * 3266489917) & 0xFFFFFFFF
	h ^= h >> 16
	return h


## W30.3: слой пузырей в точке x (м) - копия foam_bubble_layer шейдера: (внутри 0/1 без AA, близость к краю, уклон x, z).
static func bubble_layer(x: Vector2, cell: float, dens: float, t: float, salt: int) -> Vector4:
	var g := x / cell
	var gi := g.floor()
	var gf := g - gi
	var best := -1.0
	var o := Vector4.ZERO
	for j in range(-1, 2):
		for i in range(-1, 2):
			var cx := int(gi.x) + i
			var cy := int(gi.y) + j
			var h := _bub_hash(cx, cy, salt)
			if float(h & 1023) / 1023.0 > dens:
				continue
			var h2 := _bub_hash(cx, cy, salt + 7)
			var cp := Vector2(i, j) + Vector2(0.2, 0.2) + 0.6 * Vector2(float((h >> 10) & 1023), float((h >> 20) & 1023)) / 1023.0
			var life := lerpf(2.0, 6.0, float(h2 & 255) / 255.0)
			var ph := fposmod(t / life + float((h2 >> 8) & 1023) / 1023.0, 1.0)
			var gr := clampf(ph / 0.12, 0.0, 1.0)
			var r := lerpf(BUB_R0, BUB_R1, pow(float((h2 >> 18) & 1023) / 1023.0, 1.6)) * lerpf(0.6, 1.0, gr * gr * (3.0 - 2.0 * gr))
			var d := gf - cp
			var dd := d.length()
			if dd >= r:
				continue
			var z := sqrt(maxf(r * r - dd * dd, 0.0))
			if z > best:
				best = z
				var sl := -d / maxf(z, 0.25 * r)
				o = Vector4(1.0, 1.0 - z / r, sl.x, sl.y)
	return o


## W30.4: диффузное отражение слоя пены толщины d (м): R = d / (d + l*) (почти без поглощения; пропускание 1 - R).
static func foam_reflect(d: float) -> float:
	return d / (d + FOAM_LSTAR)


## W30.4: непрозрачность слоя пены толщины d (м) - тонкое кружево сквозит водой, шапка - нет.
static func foam_opacity(d: float) -> float:
	return lerpf(FOAM_OP_MIN, 1.0, foam_reflect(d))
