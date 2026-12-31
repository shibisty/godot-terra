@tool
class_name TerraLayerBake
extends Node
## T5: запечённые карты слоёв материалов земли. Каждый слой (TerraLayers) — проект BpMaterial; его карты запекаются
## (BpMaterialBaker: развёртка в UV, каналы как есть) каскадом по масштабу и складываются в массивы текстур:
##   albedo_h: RGB — цвет (sRGB), A — высота материала 0…1 (для смешивания слоёв по высоте);
##   nrm_ro:   RG — нормаль в касательном пространстве (OpenGL, 0…1), B — шероховатость, A — затенение.
## Металл земле не нужен и не хранится (ДОПУЩЕНИЕ).
##
## Основная карта — вся плитка (4 м) в SIZE². Мелкие уровни (LEVELS) — окна в 1/8 и 1/64 плитки (50 и 6 см), запечённые
## тем же графом: пиксель запекания меньше, и граф сам досчитывает свою мелочь. Из окна вычитается то, что уже есть в
## карте крупнее (его же мип-уровень, где тексель — как у неё), — остаётся деталь вокруг 128 (det_a, det_n: те же
## каналы); шейдер прибавляет её вблизи (terra_layers.gdshaderinc), а с этого мип-уровня она ровно ноль.
## Запекается с запасом SUPER и усредняется: граф считает точку, а не площадь текселя, и листья мха мельче текселя
## давали бы рябь. Усреднённая нормаль короче единицы; потерянный наклон граней переходит в шероховатость (Toksvig,
## «Mipmapping Normal Maps», 2005) — и в самой карте, и в её мип-уровнях: вдали мох матовый, а не блестит точками.
## Окно мелкого уровня повторяется по всей плитке, поэтому берётся там, где вид поверхности один. Если в материале два
## заметно разных вида (мох и голая земля), наборов деталей два: вид точки — маска det_mask (2-средних по цвету,
## шероховатости и пестроте нормали, _classes). ДОПУЩЕНИЕ: больше двух видов не различается.
##
## Плитка материала сама не повторяется (шум в материалах не периодический), поэтому после запекания края сводятся:
## картинка смешивается со своей копией, сдвинутой на полплитки (маска — 0 у краёв, 1 в середине). Шва нет, в полосе
## смешивания рисунок двоится (ДОПУЩЕНИЕ: терпимо).
##
## Сначала готовы основные карты всех слоёв (сигнал baked), потом мелкие уровни (baked ещё раз), последними — свои
## состояния материалов: мокро, сухо, лёд, снег (TerraLayerStates; лежат рядом, в <хеш>.states). Счёт по пикселям — в
## потоках WorkerThreadPool: редактор не замирает. Готовые карты слоя (с мип-уровнями) лежат в
## user://terra_layer_cache/<хеш>.maps: хеш — проекты папки материала + размер.

signal baked

const VERSION := 6
const CACHE := "user://terra_layer_cache"
const LEVELS := 2                     ## мелких уровней
const STEP := 8                       ## во сколько раз уровень мельче предыдущего
const STEP_MIP := 3                   ## log2(STEP)
const SUPER := 2                      ## запас разрешения запекания (степень двойки): по стороне — мелкие уровни
const SUPER_BASE := 4                 ## …и основная карта (в её тексель попадает больше всего мелочи)

var layers: TerraLayers
var size := 1024                      ## сторона карт; новое значение действует со следующей сборки
var _size := 1024                     ## сторона карт идущей сборки
var albedo_h: Texture2DArray
var nrm_ro: Texture2DArray
var det_a: Texture2DArray             ## мелкие уровни подряд: слой → вид поверхности → уровень
var det_n: Texture2DArray
var det_mask: Texture2DArray          ## маски видов поверхности (0 — первый, 1 — второй)
var slots := PackedInt32Array()       ## id слоя (0…63) → номер в массивах, −1 — нет
var tiles := PackedFloat32Array()     ## номер в массивах → размер плитки, м
var poro := PackedFloat32Array()      ## номер в массивах → средняя пористость материала (для состояний)
var det_first := PackedInt32Array()   ## номер в массивах → первый мелкий уровень в det_a / det_n, −1 — нет
var det_masks := PackedInt32Array()   ## номер в массивах → слой det_mask, −1 — вид поверхности один
var state_a: Texture2DArray           ## свои состояния слоёв (TerraLayerStates): карты a и n подряд
var state_n: Texture2DArray
var state_slot := PackedInt32Array()  ## номер в массивах × 4 (мокро, сухо, лёд, снег) → номер состояния, −1 — нет
var state_k := PackedVector4Array()   ## номер состояния → что остаётся от сухого: цвет, нормаль, шероховатость; ширина
var state_th := PackedVector2Array()  ## номер состояния → среднее количество, при котором место меняется: рост, спад
var base_slot := -1                   ## номер основного слоя в массивах (материал непокрашенной земли), −1 — нет
var busy := false
var problems: Array[String] = []
var bakes := 0                        ## слоёв запечено заново (не из кэша) за последнюю сборку
var _again := false
var _baker: BpMaterialBaker
var _group := -1


func _init() -> void:
	slots.resize(64)
	slots.fill(-1)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _group >= 0:
		WorkerThreadPool.wait_for_group_task_completion(_group)


func set_layers(l: TerraLayers) -> void:
	if layers != null and layers.changed.is_connected(rebuild):
		layers.changed.disconnect(rebuild)
	layers = l
	if layers != null:
		layers.changed.connect(rebuild)
	rebuild()


## Собрать массивы заново (слои изменились, проект материала сохранён). Идёт много кадров; в конце — baked, busy снят.
func rebuild() -> void:
	if busy:
		_again = true
		return
	if not is_inside_tree():
		return
	busy = true
	_size = size
	problems = []
	bakes = 0
	var done: Array[Dictionary] = []
	var sl := PackedInt32Array()
	sl.resize(64)
	sl.fill(-1)
	var tl := PackedFloat32Array()
	for l: Dictionary in (layers.list() if layers != null else []):
		var m := await _layer_base(l)
		if m.is_empty():
			continue
		sl[clampi(int(l.get("id", 0)), 0, 63)] = done.size()
		tl.append(maxf(0.25, float(l.get("tile", 4.0))))
		done.append(m)
	slots = sl
	tiles = tl
	poro = PackedFloat32Array(done.map(func(m: Dictionary) -> float: return m["poro"]))
	albedo_h = _array(done.map(func(m: Dictionary) -> Image: return m["a"]))
	nrm_ro = _array(done.map(func(m: Dictionary) -> Image: return m["n"]))
	var bid := layers.base() if layers != null else -1
	base_slot = sl[bid] if bid >= 0 and bid < 64 and albedo_h != null else -1
	_clear_details(done.size())
	if done.any(func(m: Dictionary) -> bool: return not m.has("da")):
		baked.emit()              # земля уже с картами, мелочь досчитывается
	var da: Array = []
	var dn: Array = []
	var dm: Array = []
	var first := det_first.duplicate()
	var masks := det_masks.duplicate()
	for i in done.size():
		var m := done[i]
		if not m.has("da"):
			await _layer_details(m)
		first[i] = da.size()
		da.append_array(m["da"])
		dn.append_array(m["dn"])
		if m["m"] != null:
			masks[i] = dm.size()
			dm.append(m["m"])
	det_a = _array(da)
	det_n = _array(dn)
	det_mask = _array(dm)
	det_first = first
	det_masks = masks
	await _own_states(done)
	if _baker != null:                    # цель рендера с запасом разрешения — до 200 МБ видеопамяти
		_baker.queue_free()
		_baker = null
	busy = false
	baked.emit()
	if _again:
		_again = false
		rebuild()


## Свои состояния материалов — после всего остального: пока их нет, земля мокнет по общим формулам.
func _own_states(done: Array[Dictionary]) -> void:
	if done.any(func(m: Dictionary) -> bool: return not TerraLayerStates.cached(m)):
		baked.emit()
	var sa: Array = []
	var sn: Array = []
	var slot := state_slot.duplicate()
	var k := PackedVector4Array()
	var th := PackedVector2Array()
	for i in done.size():
		var st := await TerraLayerStates.of(self, done[i])
		for j in TerraLayerStates.ROLES.size():
			var one: Dictionary = st.get(TerraLayerStates.ROLES[j], {})
			if one.is_empty():
				continue
			if sa.size() >= TerraLayerStates.MAX:
				problems.append("своих состояний у слоёв больше %d: остальные — по общим формулам" % TerraLayerStates.MAX)
				break
			slot[i * 4 + j] = sa.size()
			sa.append(one["a"])
			sn.append(one["n"])
			k.append(one["k"])
			th.append(one["th"])
	state_a = _array(sa)
	state_n = _array(sn)
	state_k = k
	state_th = th
	state_slot = slot


func _clear_details(n: int) -> void:
	state_a = null
	state_n = null
	state_k = PackedVector4Array()
	state_th = PackedVector2Array()
	state_slot = PackedInt32Array()
	state_slot.resize(n * 4)
	state_slot.fill(-1)
	det_a = null
	det_n = null
	det_mask = null
	det_first = PackedInt32Array()
	det_first.resize(n)
	det_first.fill(-1)
	det_masks = det_first.duplicate()


static func _array(imgs: Array) -> Texture2DArray:
	if imgs.is_empty():
		return null
	var l: Array[Image] = []
	l.assign(imgs)
	if l.size() == 1:            # массив из одного слоя не каждый драйвер принимает
		l.append(l[0])
	var t := Texture2DArray.new()
	t.create_from_images(l)
	return t


## Работы jobs (Callable без аргументов) — в потоках; ждёт кадрами.
func parallel(jobs: Array) -> void:
	_group = WorkerThreadPool.add_group_task(func(i: int) -> void: (jobs[i] as Callable).call(), jobs.size(), -1, false, "terra layer bake")
	while not WorkerThreadPool.is_group_task_completed(_group):
		await (Engine.get_main_loop() as SceneTree).process_frame
	WorkerThreadPool.wait_for_group_task_completion(_group)
	_group = -1


## Основная карта слоя: {a, n, key, res} и, если в кэше есть всё, — {da, dn, m}; пусто — материал не годится.
func _layer_base(l: Dictionary) -> Dictionary:
	var path := str(l.get("material", ""))
	if not FileAccess.file_exists(path):
		problems.append("слой «%s»: нет файла материала %s" % [l.get("name", "?"), path])
		return {}
	var dir := path.get_base_dir()
	var registry := BpMaterial.registry()
	var by_name := {}
	var main: Variant = null
	var sig := "%d|%d|" % [VERSION, _size]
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
		return {}
	var out := {"key": CACHE.path_join((sig + path).md5_text()), "main": main, "by_name": by_name}
	if _load(out):
		return out
	if DisplayServer.get_name() == "headless":
		problems.append("слой «%s»: без окна карты не запекаются (в кэше их нет)" % l.get("name", "?"))
		return {}
	var res := BpMaterial.compile(main, registry, {"bake": true,
		"resolve": func(n: String) -> Variant:
			var b: Variant = by_name.get(n)
			return null if b == null else {"kind": BpMaterial.graph_kind(b), "blueprint": b}})
	if res.get("hasErrors", false) or not res.get("surface", false):
		problems.append("слой «%s»: материал не собирается (откройте его в редакторе материалов)" % l.get("name", "?"))
		return {}
	out["res"] = res
	var raw := await _bake_window(res, Vector3(0.0, 0.0, 1.0), SUPER_BASE)
	# пористость нужна средняя: мелкая картинка, сведённая в точку
	_baker.set_param("uBakeWin", Vector3(0.0, 0.0, 1.0))
	var po: Image = await _baker.bake_image("porosity", 64)
	po.resize(1, 1, Image.INTERPOLATE_TRILINEAR)
	out["poro"] = po.get_pixel(0, 0).r
	var pts := _points(raw)
	var cl := {}
	await parallel([
		func() -> void: out["a"] = mips(seamless(pack(shrink(raw["albedo"], SUPER_BASE), shrink(raw["height"], SUPER_BASE), 0)), false),
		func() -> void: out["n"] = mips(seamless(pack_nrm(shrink(raw["normal"], SUPER_BASE), shrink(raw["orm"], SUPER_BASE))), true),
		func() -> void: cl.merge(classes(seamless(pack(pts["albedo"], pts["height"], 0)), seamless(pack_nrm(pts["normal"], pts["orm"]))))])
	out["classes"] = cl
	bakes += 1
	return out


## Мелкие уровни слоя: da, dn — картинки подряд (вид → уровень), m — маска видов (null — вид один).
func _layer_details(m: Dictionary) -> void:
	var cl: Dictionary = m["classes"]
	var raws: Array[Dictionary] = []
	for w: Vector2 in cl["windows"]:
		var side := 1.0
		for i in LEVELS:
			side /= STEP
			# следующий уровень — из середины окна этого
			var c := w + Vector2.ONE * (0.5 / STEP - 0.5 * side)
			raws.append(await _bake_window(m["res"], Vector3(c.x, c.y, side), SUPER))
	var da: Array = []
	var dn: Array = []
	da.resize(raws.size())
	dn.resize(raws.size())
	var jobs: Array = []
	for i in raws.size():
		jobs.append(func() -> void: da[i] = residual(mips(seamless(pack(shrink(raws[i]["albedo"], SUPER), shrink(raws[i]["height"], SUPER), 0)), false)))
		jobs.append(func() -> void: dn[i] = residual(mips(seamless(pack_nrm(shrink(raws[i]["normal"], SUPER), shrink(raws[i]["orm"], SUPER))), true)))
	await parallel(jobs)
	m["da"] = da
	m["dn"] = dn
	m["m"] = cl["mask"]
	if m["m"] != null:
		(m["m"] as Image).generate_mipmaps()
	_save(m)


func _save(m: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(CACHE)
	var bytes := func(i: Image) -> PackedByteArray: return i.get_data()
	var d := {"size": _size, "poro": m["poro"], "a": bytes.call(m["a"]), "n": bytes.call(m["n"]), "da": m["da"].map(bytes), "dn": m["dn"].map(bytes)}
	if m["m"] != null:
		d["m"] = bytes.call(m["m"])
		d["m_size"] = (m["m"] as Image).get_width()
	# сначала во временный файл: оборванная запись не оставит в кэше битых карт
	var path: String = m["key"] + ".maps"
	var f := FileAccess.open_compressed(path + ".tmp", FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return
	f.store_var(d)
	f.close()
	DirAccess.rename_absolute(path + ".tmp", path)


## Карты слоя из кэша (все или ничего).
func _load(out: Dictionary) -> bool:
	var path: String = out["key"] + ".maps"
	if not FileAccess.file_exists(path):
		return false
	var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	var d: Variant = f.get_var() if f != null else null
	if not (d is Dictionary) or d.get("size", 0) != _size:
		return false
	var img := func(b: PackedByteArray) -> Image: return Image.create_from_data(_size, _size, true, Image.FORMAT_RGBA8, b)
	out["poro"] = d["poro"]
	out["a"] = img.call(d["a"])
	out["n"] = img.call(d["n"])
	out["da"] = d["da"].map(img)
	out["dn"] = d["dn"].map(img)
	out["m"] = Image.create_from_data(d["m_size"], d["m_size"], true, Image.FORMAT_R8, d["m"]) if d.has("m") else null
	return true


## Запекатель, настроенный на материал res, окно UV win и сторону картинки side.
func baker(res: Dictionary, win: Vector3, side: int) -> BpMaterialBaker:
	if _baker == null:
		_baker = BpMaterialBaker.new(_size)
		add_child(_baker, false, Node.INTERNAL_MODE_BACK)
	_baker.viewport.size = Vector2i.ONE * side
	_baker.set_code(res["code"], res.get("textures", []))
	_baker.set_param("uBakeWin", win)
	_baker.set_mesh(BpMaterialMeshes.make("ground"), Transform3D(Basis(Vector3.RIGHT, -PI / 2), Vector3.ZERO))
	return _baker


## Окно UV материала (угол, сторона) в (_size × over)²: {albedo, height, normal, orm}.
func _bake_window(res: Dictionary, win: Vector3, over: int) -> Dictionary:
	baker(res, win, _size * over)
	var out := {}
	for ch: String in ["albedo", "height", "normal", "orm"]:
		out[ch] = await _baker.bake_image(ch, _size * over)
	return out


## Запечённое, прореженное до 512² без усреднения: у усреднённых нормалей пестрота мельче текселя пропадает, а по ней
## виды поверхности и различаются (classes).
static func _points(raw: Dictionary) -> Dictionary:
	var out := {}
	for ch: String in raw:
		var i := (raw[ch] as Image).duplicate() as Image
		var n := mini(i.get_width(), 512)
		i.resize(n, n, Image.INTERPOLATE_NEAREST)
		out[ch] = i
	return out


## Запечённое с запасом — к размеру карты (среднее по квадратам).
static func shrink(img: Image, over: int) -> Image:
	while over > 1:
		img.shrink_x2()
		over /= 2
	return img


## Шероховатость 0…1 с учётом длины усреднённой нормали len (Toksvig 2005; степень блеска s = 2/α² − 2, α — квадрат
## шероховатости).
static func toksvig(rough: float, len: float) -> float:
	if len > 0.995:                       # точность 8 бит
		return rough
	var s := 2.0 / maxf(rough * rough * rough * rough, 1e-4) - 2.0
	return pow(2.0 / (len * s / (len + s * (1.0 - len)) + 2.0), 0.25)


## Мип-уровни карты RGBA8. normals — это nrm_ro: нормали усредняются векторами, укоротившиеся добавляют шероховатость.
static func mips(img: Image, normals: bool) -> Image:
	if not normals:
		img.generate_mipmaps()
		return img
	var w := img.get_width()
	var src := img.get_data()
	var vec := PackedByteArray()          # нормаль xyz
	vec.resize(w * w * 3)
	for i in w * w:
		var x := src[i * 4] / 127.5 - 1.0
		var y := src[i * 4 + 1] / 127.5 - 1.0
		vec[i * 3] = src[i * 4]
		vec[i * 3 + 1] = src[i * 4 + 1]
		vec[i * 3 + 2] = int(sqrt(maxf(0.0, 1.0 - x * x - y * y)) * 127.5 + 128.0)
	var nv := Image.create_from_data(w, w, false, Image.FORMAT_RGB8, vec)
	nv.convert(Image.FORMAT_RGBF)         # байты, округлённые на каждом уровне, накопили бы ошибку
	var ro := img.duplicate() as Image
	ro.convert(Image.FORMAT_RGBAF)
	var out := src
	while nv.get_width() > 1:
		nv.shrink_x2()
		ro.shrink_x2()
		var v := nv.get_data().to_float32_array()
		var q := ro.get_data().to_float32_array()
		var n := v.size() / 3
		var lvl := PackedByteArray()
		lvl.resize(n * 4)
		for i in n:
			var x := v[i * 3] * 2.0 - 1.0
			var y := v[i * 3 + 1] * 2.0 - 1.0
			var z := v[i * 3 + 2] * 2.0 - 1.0
			var l := maxf(sqrt(x * x + y * y + z * z), 1e-3)
			lvl[i * 4] = int(x / l * 127.5 + 128.0)
			lvl[i * 4 + 1] = int(y / l * 127.5 + 128.0)
			lvl[i * 4 + 2] = int(toksvig(q[i * 4 + 2], l) * 255.0 + 0.5)
			lvl[i * 4 + 3] = int(q[i * 4 + 3] * 255.0 + 0.5)
		out.append_array(lvl)
	return Image.create_from_data(w, w, true, Image.FORMAT_RGBA8, out)


## Деталь, которой нет в карте крупнее, вокруг 128: каждый мип-уровень минус уровень STEP_MIP (тексель — как у карты
## крупнее), плавно растянутый; с этого уровня — ровно 128.
static func residual(img: Image) -> Image:
	var w := img.get_width()
	var src := img.get_data()
	var out := src.duplicate()
	var low := mip(img, STEP_MIP)
	for k in STEP_MIP:
		var up := low.duplicate() as Image
		up.resize(w >> k, w >> k, Image.INTERPOLATE_CUBIC)
		var l := up.get_data()
		var o := img.get_mipmap_offset(k)
		for i in l.size():
			out[o + i] = clampi(src[o + i] - l[i] + 128, 0, 255)
	for i in range(img.get_mipmap_offset(STEP_MIP), out.size()):
		out[i] = 128
	return Image.create_from_data(w, w, true, Image.FORMAT_RGBA8, out)


static func mip(img: Image, k: int) -> Image:
	var w := img.get_width() >> k
	var o := img.get_mipmap_offset(k)
	return Image.create_from_data(w, w, false, img.get_format(), img.get_data().slice(o, o + w * w * 4))


const N := 128                        ## ячеек маски видов поверхности по стороне
const TWO_PURE := 0.8
const TWO_DIFF := 0.12


## Виды поверхности в основной карте: {windows — углы окон 1/STEP плитки в UV (по одному на вид), mask — картинка R8
## 512² (null — вид один), info — числа для отладки}. Признаки ячейки 1/128 плитки: цвет, шероховатость, пестрота
## нормали; деление — 2-средних. Два вида — только если они заметно разные и у каждого есть чистое окно (ДОПУЩЕНИЕ:
## пороги TWO_* подобраны по материалам наборов). a, n — карты без усреднения (_points).
static func classes(a: Image, n: Image) -> Dictionary:
	const D := 5
	var k := a.get_width() / N
	var w := a.get_width()
	var ab := a.get_data()
	var nb := n.get_data()
	var f := PackedFloat32Array()
	f.resize(N * N * D)
	var s := PackedFloat32Array()
	s.resize(D)
	const M := 16                     # проб на ячейку
	var pr := PackedInt32Array()
	for j in M:
		pr.append(((j / 4) * 2 + 1) * k / 8 * w + ((j % 4) * 2 + 1) * k / 8)
	for y in N:
		for x in N:
			var o := y * k * w + x * k
			var r := 0.0
			var g := 0.0
			var b := 0.0
			var ro := 0.0
			var nx := 0.0
			var ny := 0.0
			for q in pr:
				var p := (o + q) * 4
				r += ab[p]
				g += ab[p + 1]
				b += ab[p + 2]
				nx += nb[p]
				ny += nb[p + 1]
				ro += nb[p + 2]
			nx /= M
			ny /= M
			var e := 0.0
			for q in pr:
				var p := (o + q) * 4
				e += absf(nb[p] - nx) + absf(nb[p + 1] - ny)
			var i := (y * N + x) * D
			f[i] = r / (M * 255.0)
			f[i + 1] = g / (M * 255.0)
			f[i + 2] = b / (M * 255.0)
			f[i + 3] = ro / (M * 255.0)
			f[i + 4] = e / (M * 255.0)
	# признаки — в долях своего разброса
	var mu := PackedFloat32Array()
	var sd := PackedFloat32Array()
	for d in D:
		var m := 0.0
		for i in N * N:
			m += f[i * D + d]
		m /= N * N
		var v := 0.0
		for i in N * N:
			v += (f[i * D + d] - m) * (f[i * D + d] - m)
		mu.append(m)
		sd.append(sqrt(v / (N * N)) + 0.01)
	for i in N * N:
		for d in D:
			f[i * D + d] = (f[i * D + d] - mu[d]) / sd[d]
	var c := [PackedFloat32Array([-1, -1, -1, -1, -1]), PackedFloat32Array([1, 1, 1, 1, 1])]
	var cl := PackedByteArray()
	cl.resize(N * N)
	var share := 0.0
	for it in 12:
		var sum := [PackedFloat32Array([0, 0, 0, 0, 0]), PackedFloat32Array([0, 0, 0, 0, 0])]
		var cnt := [0, 0]
		for i in N * N:
			var d0 := 0.0
			var d1 := 0.0
			for d in D:
				var v := f[i * D + d]
				d0 += (v - c[0][d]) * (v - c[0][d])
				d1 += (v - c[1][d]) * (v - c[1][d])
			var t := 1 if d1 < d0 else 0
			cl[i] = t
			cnt[t] += 1
			for d in D:
				sum[t][d] += f[i * D + d]
		for t in 2:
			for d in D:
				c[t][d] = sum[t][d] / maxi(cnt[t], 1)
		share = float(mini(cnt[0], cnt[1])) / (N * N)
	# окна 1/STEP не у края плитки (там сведение краёв): самое чистое для каждого вида и самое обычное для вида одного
	var win := N / STEP
	var pure := [-1.0, -1.0]
	var at := [Vector2i.ZERO, Vector2i.ZERO]
	var plain := Vector2i.ZERO
	var plain_d := INF
	for y in range(N / 4, N * 3 / 4 - win + 1, 4):
		for x in range(N / 4, N * 3 / 4 - win + 1, 4):
			var ones := 0
			var m := PackedFloat32Array([0, 0, 0, 0, 0])
			for j in range(0, win, 2):
				for i in range(0, win, 2):
					var p := (y + j) * N + x + i
					ones += cl[p]
					for d in D:
						m[d] += f[p * D + d]
			var cnt := win * win / 4
			var share1 := float(ones) / cnt
			for t in 2:
				var v := share1 if t == 1 else 1.0 - share1
				if v > pure[t]:
					pure[t] = v
					at[t] = Vector2i(x, y)
			var dist := 0.0
			for d in D:
				dist += (m[d] / cnt) * (m[d] / cnt)
			if dist < plain_d:
				plain_d = dist
				plain = Vector2i(x, y)
	# насколько виды разные: цвет, шероховатость и пестрота нормали в единицах карты
	var diff := 0.0
	for d in D:
		diff += pow((c[1][d] - c[0][d]) * sd[d], 2.0)
	diff = sqrt(diff)
	# строка 0 картинки — V 1
	var uv := func(p: Vector2i) -> Vector2: return Vector2(float(p.x) / N, 1.0 - float(p.y + win) / N)
	var info := {"diff": diff, "share": share, "pure": pure, "contrast": [c[0][4] * sd[4] + mu[4], c[1][4] * sd[4] + mu[4]]}
	if minf(pure[0], pure[1]) < TWO_PURE or diff < TWO_DIFF:
		return {"windows": [uv.call(plain)], "mask": null, "info": info}
	for i in cl.size():
		cl[i] *= 255
	var mask := Image.create_from_data(N, N, false, Image.FORMAT_R8, cl)
	mask.resize(512, 512, Image.INTERPOLATE_BILINEAR)
	return {"windows": [uv.call(at[0]), uv.call(at[1])], "mask": mask, "info": info}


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
		var x := s[i * 3] / 127.5 - 1.0
		var y := s[i * 3 + 1] / 127.5 - 1.0
		var z := s[i * 3 + 2] / 127.5 - 1.0
		var l := maxf(sqrt(x * x + y * y + z * z), 1e-3)
		out[i * 4] = int(x / l * 127.5 + 128.0)
		out[i * 4 + 1] = int(y / l * 127.5 + 128.0)
		out[i * 4 + 2] = int(toksvig(o[i * 3 + 1] / 255.0, l) * 255.0 + 0.5)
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
