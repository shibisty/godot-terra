@tool
class_name TerraLayerBake
extends Node
## T5 (M1): запечённые карты слоёв материалов земли. Каждый слой (TerraLayers) — проект BpMaterial; его карты
## запекаются на плитке 4 м (BpMaterialBaker: развёртка в UV, каналы как есть) и складываются в два массива текстур:
##   albedo_h: RGB — цвет (sRGB), A — высота материала 0…1 (для смешивания слоёв по высоте);
##   nrm_ro:   RG — нормаль в касательном пространстве (OpenGL, 0…1), B — шероховатость, A — затенение.
## Металл земле не нужен и не хранится (ДОПУЩЕНИЕ).
## Плитка материала сама не повторяется (шум в материалах не периодический), поэтому после запекания края сводятся:
## картинка смешивается со своей копией, сдвинутой на полплитки (маска — 0 у краёв, 1 в середине). Шва нет, в полосе
## смешивания рисунок двоится — для дальнего плана это допустимо (ближний — живой слой, шаг M2).
## Готовые карты слоя лежат в user://terra_layer_cache/<хеш>_{a,n}.png: хеш — проекты папки материала + размер.

signal baked

const VERSION := 3
const CACHE := "user://terra_layer_cache"

var layers: TerraLayers
var size := 512
var albedo_h: Texture2DArray
var nrm_ro: Texture2DArray
var slots := PackedInt32Array()       ## id слоя (0…63) → номер в массивах, −1 — нет
var tiles := PackedFloat32Array()     ## номер в массивах → размер плитки, м
var base_slot := -1                   ## номер основного слоя в массивах (материал непокрашенной земли), −1 — нет
var busy := false
var problems: Array[String] = []
var bakes := 0                        ## слоёв запечено заново (не из кэша) за последнюю сборку
var _again := false
var _baker: BpMaterialBaker


func _init() -> void:
	slots.resize(64)
	slots.fill(-1)


func set_layers(l: TerraLayers) -> void:
	if layers != null and layers.changed.is_connected(rebuild):
		layers.changed.disconnect(rebuild)
	layers = l
	if layers != null:
		layers.changed.connect(rebuild)
	rebuild()


## Собрать массивы заново (слои изменились, проект материала сохранён). Идёт несколько кадров; в конце — baked.
func rebuild() -> void:
	if busy:
		_again = true
		return
	if not is_inside_tree():
		return
	busy = true
	problems = []
	bakes = 0
	var imgs_a: Array[Image] = []
	var imgs_n: Array[Image] = []
	var sl := PackedInt32Array()
	sl.resize(64)
	sl.fill(-1)
	var tl := PackedFloat32Array()
	for l: Dictionary in (layers.list() if layers != null else []):
		var pair: Array = await _layer_images(l)
		if pair.is_empty():
			continue
		sl[clampi(int(l.get("id", 0)), 0, 63)] = imgs_a.size()
		tl.append(maxf(0.25, float(l.get("tile", 4.0))))
		imgs_a.append(pair[0])
		imgs_n.append(pair[1])
	if imgs_a.is_empty():
		albedo_h = null
		nrm_ro = null
	else:
		if imgs_a.size() == 1:       # массив из одного слоя не каждый драйвер принимает
			imgs_a.append(imgs_a[0])
			imgs_n.append(imgs_n[0])
		albedo_h = Texture2DArray.new()
		albedo_h.create_from_images(imgs_a)
		nrm_ro = Texture2DArray.new()
		nrm_ro.create_from_images(imgs_n)
	slots = sl
	tiles = tl
	var bid := layers.base() if layers != null else -1
	base_slot = sl[bid] if bid >= 0 and bid < 64 and albedo_h != null else -1
	busy = false
	baked.emit()
	if _again:
		_again = false
		rebuild()


func _layer_images(l: Dictionary) -> Array:
	var path := str(l.get("material", ""))
	if not FileAccess.file_exists(path):
		problems.append("слой «%s»: нет файла материала %s" % [l.get("name", "?"), path])
		return []
	var dir := path.get_base_dir()
	var registry := BpMaterial.registry()
	var by_name := {}
	var main: Variant = null
	var sig := "%d|%d|" % [VERSION, size]
	var files := Array(DirAccess.get_files_at(dir))
	files.sort()
	for f: String in files:
		if not f.ends_with(".json"):
			continue
		var txt := FileAccess.get_file_as_string(dir.path_join(f))
		var bp: Variant = BpSchema.parse(txt, registry)
		if not (bp is Dictionary) or not BpMaterial.is_material(bp):
			continue
		by_name[str(bp["name"])] = bp
		sig += txt
		if dir.path_join(f) == path:
			main = bp
	if main == null:
		problems.append("слой «%s»: %s — не проект материала" % [l.get("name", "?"), path])
		return []
	var key := (sig + path).md5_text()
	var fa := CACHE.path_join(key + "_a.png")
	var fn := CACHE.path_join(key + "_n.png")
	if FileAccess.file_exists(fa) and FileAccess.file_exists(fn):
		var ia := Image.load_from_file(fa)
		var inn := Image.load_from_file(fn)
		if ia != null and inn != null and ia.get_width() == size and inn.get_width() == size:
			return [_final(ia), _final(inn)]
	if DisplayServer.get_name() == "headless":
		problems.append("слой «%s»: без окна карты не запекаются (в кэше их нет)" % l.get("name", "?"))
		return []
	var res := BpMaterial.compile(main, registry, {"bake": true,
		"resolve": func(n: String) -> Variant:
			var b: Variant = by_name.get(n)
			return null if b == null else {"kind": BpMaterial.graph_kind(b), "blueprint": b}})
	if res.get("hasErrors", false) or not res.get("surface", false):
		problems.append("слой «%s»: материал не собирается (откройте его в редакторе материалов)" % l.get("name", "?"))
		return []
	if _baker == null:
		_baker = BpMaterialBaker.new(size)
		add_child(_baker, false, Node.INTERNAL_MODE_BACK)
	_baker.viewport.size = Vector2i(size, size)
	_baker.set_code(res["code"], res.get("textures", []))
	_baker.set_mesh(BpMaterialMeshes.make("ground"), Transform3D(Basis(Vector3.RIGHT, -PI / 2), Vector3.ZERO))
	var albedo: Image = await _baker.bake_image("albedo", size)
	var height: Image = await _baker.bake_image("height", size)
	var normal: Image = await _baker.bake_image("normal", size)
	var orm: Image = await _baker.bake_image("orm", size)
	var a := pack(albedo, height, 0)
	var n := pack_nrm(normal, orm)
	a = seamless(a)
	n = seamless(n)
	DirAccess.make_dir_recursive_absolute(CACHE)
	a.save_png(fa)
	n.save_png(fn)
	bakes += 1
	return [_final(a), _final(n)]


static func _final(img: Image) -> Image:
	img.convert(Image.FORMAT_RGBA8)
	img.generate_mipmaps()
	return img


## RGB из rgb + A из канала ch картинки alpha.
static func pack(rgb: Image, alpha: Image, ch: int) -> Image:
	var w := rgb.get_width()
	var h := rgb.get_height()
	rgb.convert(Image.FORMAT_RGB8)
	alpha.convert(Image.FORMAT_RGB8)
	var s := rgb.get_data()
	var al := alpha.get_data()
	var out := PackedByteArray()
	out.resize(w * h * 4)
	for i in w * h:
		out[i * 4] = s[i * 3]
		out[i * 4 + 1] = s[i * 3 + 1]
		out[i * 4 + 2] = s[i * 3 + 2]
		out[i * 4 + 3] = al[i * 3 + ch]
	return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, out)


## Нормаль (RG) + шероховатость (B, из orm.g) + затенение (A, из orm.r).
static func pack_nrm(normal: Image, orm: Image) -> Image:
	var w := normal.get_width()
	var h := normal.get_height()
	normal.convert(Image.FORMAT_RGB8)
	orm.convert(Image.FORMAT_RGB8)
	var s := normal.get_data()
	var o := orm.get_data()
	var out := PackedByteArray()
	out.resize(w * h * 4)
	for i in w * h:
		out[i * 4] = s[i * 3]
		out[i * 4 + 1] = s[i * 3 + 1]
		out[i * 4 + 2] = o[i * 3 + 1]
		out[i * 4 + 3] = o[i * 3]
	return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, out)


## Свести края плитки, по осям по очереди: картинка × вес + она же, сдвинутая на полплитки вдоль оси, × (1 − вес);
## вес — 0 у краёв по этой оси, 1 от четверти плитки. У края остаётся сдвинутая копия, а её край — середина исходной:
## через шов непрерывна; собственный шов копии приходится на середину, где вес 1. (Одним проходом с весом-произведением
## нельзя: шов копии выходит наружу у углов.)
static func seamless(img: Image) -> Image:
	var w := img.get_width()
	var h := img.get_height()
	var data := _seamless_axis(img.get_data(), w, h, true)
	data = _seamless_axis(data, w, h, false)
	return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, data)


static func _seamless_axis(src: PackedByteArray, w: int, h: int, along_x: bool) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(src.size())
	var n := w if along_x else h
	var wt := PackedFloat32Array()
	wt.resize(n)
	for k in n:
		wt[k] = smoothstep(0.0, 1.0, minf(k + 0.5, n - k - 0.5) / (0.25 * n))
	# Смешивание двух копий усредняет рисунок: в полосе он бледнее (ниже контраст), и полосы видны на земле сеткой.
	# Поэтому отклонение от среднего по картинке делится на √(m² + (1 − m)²) — разброс значений в полосе тот же, что
	# вне её (смешивание с сохранением дисперсии: Heitz, Neyret, «High-Performance By-Example Noise using a
	# Histogram-Preserving Blending Operator», 2018 — здесь только эта поправка, без гауссовой развёртки гистограммы).
	var mean := [0.0, 0.0, 0.0, 0.0]
	var step := maxi(1, (w * h) / 4096)
	var cnt := 0
	for k in range(0, w * h, step):
		for c in 4:
			mean[c] += src[k * 4 + c]
		cnt += 1
	for c in 4:
		mean[c] /= maxf(1.0, cnt)
	var m0: float = mean[0]
	var m1: float = mean[1]
	var m2: float = mean[2]
	var m3: float = mean[3]
	for y in h:
		for x in w:
			var m := wt[x] if along_x else wt[y]
			var i := (y * w + x) * 4
			if m >= 0.999:
				out[i] = src[i]
				out[i + 1] = src[i + 1]
				out[i + 2] = src[i + 2]
				out[i + 3] = src[i + 3]
				continue
			var j := (y * w + (x + w / 2) % w) * 4 if along_x else (((y + h / 2) % h) * w + x) * 4
			var q := 1.0 - m
			var g := 1.0 / sqrt(m * m + q * q)
			out[i] = clampi(int(m0 + ((src[i] - m0) * m + (src[j] - m0) * q) * g + 0.5), 0, 255)
			out[i + 1] = clampi(int(m1 + ((src[i + 1] - m1) * m + (src[j + 1] - m1) * q) * g + 0.5), 0, 255)
			out[i + 2] = clampi(int(m2 + ((src[i + 2] - m2) * m + (src[j + 2] - m2) * q) * g + 0.5), 0, 255)
			out[i + 3] = clampi(int(m3 + ((src[i + 3] - m3) * m + (src[j + 3] - m3) * q) * g + 0.5), 0, 255)
	return out
