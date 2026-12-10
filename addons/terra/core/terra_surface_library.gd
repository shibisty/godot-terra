@tool
@icon("res://addons/terra/icon_terrain.svg")
class_name TerraSurfaceLibrary
extends Resource
## TS6: библиотека поверхностей мира. id поверхности в control map = индекс в `surfaces` (до 63; 63 — «авто»).
## build() собирает два массива текстур (по слою на поверхность, с mip-картами):
##   albedo_h — RGBA8 sRGB: цвет + высота в A;  normal_r — RGBA8 линейно: нормаль xy, шероховатость, AO.
## Процедурные текстуры считаются в terracore параллельно и кэшируются в памяти процесса (редактор не ждёт
## повторно). Правила «авто» (id 63) берут поверхности auto_*.

const MAX_SURFACES := 32

@export var surfaces: Array[TerraSurfaceType] = []
@export_range(64, 2048) var texture_size := 512
## «Авто» (id 63): трава — основа, земля — пятна, скала — склоны, снег — выше снеговой линии, песок — у воды.
@export var auto_grass := 3
@export var auto_soil := 0
@export var auto_rock := 4
@export var auto_snow := 8
@export var auto_sand := 6

## TS6c: размер атласа тайлов Ванга материала лаборатории (4×4 тайла с полями): 2048 — ~4 мм на тексель
## (тайл 2 м), 4096 — ~2 мм, 8192 — ~1 мм. Атласы сжимаются (S3TC / DXT5, 4:1) и кэшируются на диске
## (user://terra_cache) — повторная сборка мгновенная.
@export_enum("2048:2048", "4096:4096", "8192:8192") var wang_size := 4096
## Сжимать атласы материалов в видеопамяти (DXT5; 4096 — ~22 МБ на атлас вместо 85).
@export var compress_materials := true

## TS6c: слои деталей поверх поверхностей (до 4): листья у опушки, хвоя, камни, мусор (TerraDetailLayer).
@export var details: Array[TerraDetailLayer] = []
## Размер атласа деталей (4×4 тайла Ванга): 2048 — ~4 мм на тексель при тайле 2 м.
@export_enum("1024:1024", "2048:2048", "4096:4096") var detail_size := 2048
## Детали, которые предлагают материалы поверхностей ("details" рецепта: подстилка — листья, галька — камни …),
## добавляются сами (если у поверхности нет своего слоя; всего слоёв — до 4).
@export var auto_details := true
var det_albedo: Texture2DArray
var det_normal: Texture2DArray
var det_extra: Texture2DArray
var det_params := {}                  ## a, b, c (PackedVector4Array), mask (PackedInt32Array), count

var albedo_array: Texture2DArray
var normal_array: Texture2DArray
var wang_albedo: Texture2DArray       ## TS6c: атласы материалов (слой на материал)
var wang_normal: Texture2DArray
var wang_offset: Texture2DArray       ## 16.11: сдвиги координат цвета для параллакса без растяжения стенок (RG8, ±16 текселей)
var wang_layers := {}                 ## индекс поверхности → [слой, зерно раскладки, res, тайл м, глубина POM м, микро, сила нормалей]
## TS6c+: микроуровень материалов (камера вплотную): атласы 4×4 тайлов Ванга по 0.1 м (2048 — ~0.2 мм)
@export_range(256, 4096) var micro_size := 2048
## 24.11: «Простой вид» редактора (панель Terra) — атласы не больше editor_cap (материалы), editor_cap / 2 (микро,
## детали). Замер стенда: 3 атласа материалов 4096×4096×12 (DXT5) — ~770 МБ из 2,4 ГБ видеопамяти. Только в редакторе;
## в игре и в сохранённой библиотеке — свои размеры. Дисковый кэш — по фактическому размеру.
static var editor_cap := 0


func _cap(v: int, half := false) -> int:
	if editor_cap <= 0 or not Engine.is_editor_hint():
		return v
	return mini(v, editor_cap / 2 if half else editor_cap)


var micro_albedo: Texture2DArray
var micro_normal: Texture2DArray
var textured := false
var mean_colors := PackedColorArray()
var build_ms := 0

## Материалы лаборатории запеклись в фоне (build(false)) — библиотека пересобрана, параметры шейдера обновить.
signal materials_ready

## Фоновое запекание материалов мира (build(false)); тесты выключают — минуты счёта на 2 ядрах мешают замерам.
static var background_bake := true
var baking := false                   ## идёт фоновое запекание материалов
var _bake_thread: Thread = null
static var _abort := false        ## выход из редактора: фоновые запекания бросают работу
## Запекание материалов в фоне — по одному на весь процесс (у каждой библиотеки свой поток).
static var _bake_gate := Mutex.new()
static var _threads: Array = []
var bake_done := 0                    ## фоновое запекание: готово / всего (для строки состояния)
var bake_total := 0
static var _det_cache := {}           ## ключ рецепта деталей → TerraMaterialLab
static var _cache := {}          ## "вид:размер:зерно" → [Image albedo, Image normal]
static var _cache_mutex := Mutex.new()


static func default_library() -> TerraSurfaceLibrary:
	var L := TerraSurfaceLibrary.new()
	var P := TerraSurfaceType.Procedural
	L.surfaces = [
		TerraSurfaceType.make("Земля", P.SOIL, 3.0, Color(0.33, 0.24, 0.16), 0.7, 0.8, 1.0),
		TerraSurfaceType.make("Грязь", P.MUD, 4.0, Color(0.25, 0.18, 0.12), 0.9, 0.6, 0.8),
		TerraSurfaceType.make("Лесная подстилка", P.LITTER, 2.5, Color(0.35, 0.22, 0.10), 0.6, 1.2, 1.0),
		TerraSurfaceType.make("Трава", P.GRASS, 2.0, Color(0.24, 0.30, 0.12), 0.5, 0.7, 0.8),
		TerraSurfaceType.make("Скала", P.ROCK, 8.0, Color(0.40, 0.39, 0.36), 0.1, 1.5, 1.2),
		TerraSurfaceType.make("Галька", P.GRAVEL, 1.5, Color(0.42, 0.40, 0.37), 0.3, 2.0, 1.0),
		TerraSurfaceType.make("Песок пляжа", P.BEACH_SAND, 3.0, Color(0.74, 0.68, 0.54), 0.8, 0.5, 0.7),
		TerraSurfaceType.make("Песок пустыни", P.DESERT_SAND, 6.0, Color(0.76, 0.58, 0.38), 0.6, 0.5, 1.0),
		TerraSurfaceType.make("Снег", P.SNOW, 6.0, Color(0.90, 0.92, 0.95), 0.2, 0.4, 0.6),
	]
	return L


func names() -> PackedStringArray:
	var out := PackedStringArray()
	for s in surfaces:
		out.append(s.name if s != null else "—")
	return out


func count() -> int:
	return mini(surfaces.size(), MAX_SURFACES)


## Собрать массивы текстур. Без terracore и своих текстур — textured = false (шейдер берёт цвета).
## wait_materials = false: материалы лаборатории, которых нет в кэше, запекаются в фоне (сначала — процедурные /
## средний цвет), по готовности — пересборка и materials_ready (рельеф не ждёт минутами на первом запуске).
## Библиотеку сняли с рельефа (заменили другой): фоновое запекание останавливается после текущего материала —
## иначе оно минутами печёт то, что никто не покажет, и держит гигабайты рабочей памяти (17.11). Снимает тот, кто
## снова ставит библиотеку на рельеф (TerraTerrain.surface_library).
var retired := false


func retire() -> void:
	retired = true


func build(wait_materials := true) -> void:
	var t0 := Time.get_ticks_msec()
	var n := count()
	textured = false
	mean_colors.clear()
	if n == 0:
		return
	var core := TerraNative.core()
	var can_proc := core != null and core.has_method("surface_texture")
	# процедурные — параллельно
	var todo: Array = []
	for i in n:
		var s := surfaces[i]
		if s != null and s.albedo_texture == null and s.procedural >= 0 and can_proc:
			var key := _key(s)
			_cache_mutex.lock()
			var have := _cache.has(key)
			_cache_mutex.unlock()
			if not have:
				todo.append(s)
	if not todo.is_empty():
		var gid := WorkerThreadPool.add_group_task(func(k: int) -> void: _gen(todo[k]), todo.size())
		WorkerThreadPool.wait_for_group_task_completion(gid)
	# TS6c: материалы лаборатории — атласы Ванга (запекание параллельно, кэш процесса)
	var wtodo: Array = []
	for i in n:
		var s := surfaces[i]
		if s != null and s.lab_material() != "" and TerraMaterialLab.available():
			var wk := _wang_key(s)
			_cache_mutex.lock()
			var have_w := _cache.has(wk)
			_cache_mutex.unlock()
			if not have_w and not wtodo.has(s.lab_material()):
				wtodo.append(s.lab_material())
	var dtodo := _details_todo()
	if not background_bake:
		wait_materials = true          # фон выключен (тесты, снимки без окна) — запекание здесь же
	if not wait_materials and (not wtodo.is_empty() or not dtodo.is_empty()):
		if not baking and not retired:
			# свой поток, не общий пул: запекание длится долго и не должно занимать потоки подгрузки рельефа
			baking = true
			var lib := self
			_bake_thread = Thread.new()
			_threads.append(_bake_thread)
			var total := wtodo.size() + dtodo.size()
			var tb := Time.get_ticks_msec()
			print("Terra: запекаются материалы лаборатории в фоне (%d) — поверхности переключаются по одной по готовности" % total)
			var recs := {}
			for id in wtodo:
				recs[id] = TerraMaterialLab.recipe(id)      # пресеты читаются только в главном потоке
			var drecs := {}
			for id in dtodo:
				drecs[id] = [TerraMaterialLab.recipe(id), _det_key(id)]
			_bake_thread.start(func() -> void:
				var k := 0
				for id in wtodo:
					if TerraSurfaceLibrary._abort:
						return
					if lib.retired:
						break
					TerraSurfaceLibrary._bake_gate.lock()      # по одному материалу на процесс: две библиотеки разом — нехватка ОЗУ (17.11)
					if not TerraSurfaceLibrary._abort and not lib.retired:
						lib._gen_wang(id, recs[id])   # каждое запекание само параллельно по тайлам
					TerraSurfaceLibrary._bake_gate.unlock()
					k += 1
					lib.call_deferred("_material_step", id, k, total, tb)
				for id in dtodo:
					if TerraSurfaceLibrary._abort:
						return
					if lib.retired:
						break
					TerraSurfaceLibrary._bake_gate.lock()
					if not TerraSurfaceLibrary._abort and not lib.retired:
						lib._gen_detail(id, drecs[id][0], drecs[id][1])
					TerraSurfaceLibrary._bake_gate.unlock()
					k += 1
					lib.call_deferred("_material_step", id, k, total, tb)
				lib.call_deferred("_materials_done"), Thread.PRIORITY_LOW)
	elif not wtodo.is_empty():
		var gw := WorkerThreadPool.add_group_task(func(k: int) -> void: _gen_wang(wtodo[k]), wtodo.size())
		WorkerThreadPool.wait_for_group_task_completion(gw)
	wang_layers.clear()
	var walb: Array[Image] = []
	var wnrm: Array[Image] = []
	var woff: Array = []
	var malb: Array[Image] = []
	var mnrm: Array[Image] = []
	var wseen := {}
	for i in n:
		var s := surfaces[i]
		if s == null or s.lab_material() == "":
			continue
		_cache_mutex.lock()
		var w = _cache.get(_mem_key(s.lab_material()))
		_cache_mutex.unlock()
		if w == null:
			continue
		if not wseen.has(s.lab_material()):
			wseen[s.lab_material()] = walb.size()
			walb.append(w[0])
			wnrm.append(w[1])
			woff.append(w[10] if w.size() > 10 else null)
			malb.append(w[6]["albedo"])
			mnrm.append(w[6]["normal"])
		wang_layers[i] = [wseen[s.lab_material()], w[2], w[3], w[4], w[7], w[6], w[8] if w.size() > 8 else 1.0,
			float(w[9]) if w.size() > 9 else 0.0]
	wang_albedo = null
	wang_normal = null
	wang_offset = null
	micro_albedo = null
	micro_normal = null
	_same_format(walb, wnrm)
	_same_format(malb, mnrm)
	if not walb.is_empty():
		wang_albedo = Texture2DArray.new()
		wang_albedo.create_from_images(walb)
		wang_normal = Texture2DArray.new()
		wang_normal.create_from_images(wnrm)
		# сдвиги: у всех слоёв один размер; где карты нет (старое ядро) — нейтральная (сдвиг 0)
		var wo: Array[Image] = []
		var wn := walb[0].get_width()
		for k in woff.size():
			var oi: Image = woff[k]
			if oi == null or oi.get_width() != wn:
				oi = Image.create(wn, wn, false, Image.FORMAT_RG8)
				oi.fill(Color(0.5, 0.5, 0.0))
				oi.generate_mipmaps()
				if compress_materials:
					oi.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_GENERIC)
			wo.append(oi)
		wang_offset = Texture2DArray.new()
		wang_offset.create_from_images(wo)
		micro_albedo = Texture2DArray.new()
		micro_albedo.create_from_images(malb)
		micro_normal = Texture2DArray.new()
		micro_normal.create_from_images(mnrm)
	var alb: Array[Image] = []
	var nrm: Array[Image] = []
	var any_tex := not wang_layers.is_empty()
	for i in n:
		var s := surfaces[i]
		var pair := _images_for(s)
		if pair.is_empty() and wang_layers.has(i):
			# слой основного массива — средний цвет материала (вдали и без текстур)
			_cache_mutex.lock()
			var wm = _cache.get(_mem_key(s.lab_material()))
			_cache_mutex.unlock()
			pair = [_flat(wm[5], 0.5), _flat(Color(0.5, 0.5, 0.9, 1.0), 1.0)]
		if pair.is_empty():
			var c: Color = s.color if s != null else Color(0.5, 0.5, 0.5)
			pair = [_flat(c, 0.5), _flat(Color(0.5, 0.5, 0.9, 1.0), 1.0)]
			mean_colors.append(c)
		else:
			any_tex = true
			mean_colors.append(_mean(pair[0]))
		alb.append(pair[0])
		nrm.append(pair[1])
	textured = any_tex
	albedo_array = Texture2DArray.new()
	albedo_array.create_from_images(alb)
	normal_array = Texture2DArray.new()
	normal_array.create_from_images(nrm)
	_build_details()
	build_ms = Time.get_ticks_msec() - t0


## Фоновое запекание: готов ещё один материал — на рельеф, но не чаще раза в STEP_MS: каждая пересборка создаёт
## новые массивы текстур (сотни МБ видеопамяти), старые освобождаются в конце кадра — десяток пересборок в одном
## кадре (материалы из кэша готовы почти сразу) переполнял видеопамять (вылет D3D12 на 8 ГБ).
const STEP_MS := 1500
var _step_pending := false
var _last_step_ms := -100000


## Выход (плагин выгружается): остановить и дождаться фоновых запеканий — иначе поток переживает ресурсы.
static func shutdown() -> void:
	_abort = true
	for t in _threads:
		if t != null and (t as Thread).is_started():
			(t as Thread).wait_to_finish()
	_threads.clear()


func _material_step(id: String, k: int, total: int, tb: int) -> void:
	print("Terra: материал %s готов (%d/%d, %.0f с)" % [id, k, total, (Time.get_ticks_msec() - tb) / 1000.0])
	bake_done = k
	bake_total = total
	if _step_pending:
		return
	_step_pending = true
	var wait := maxi(0, STEP_MS - (Time.get_ticks_msec() - _last_step_ms))
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and wait > 0:
		tree.create_timer(wait / 1000.0).timeout.connect(_flush_step)
	else:
		call_deferred("_flush_step")


func _flush_step() -> void:
	_step_pending = false
	if not baking or retired:
		return              # всё готово — собрал _materials_done
	_last_step_ms = Time.get_ticks_msec()
	build(false)           # идёт запекание — только сборка готового, без нового запуска
	materials_ready.emit()


func _materials_done() -> void:
	if _bake_thread != null:
		_bake_thread.wait_to_finish()
		_bake_thread = null
	baking = false
	if retired:
		return          # библиотеку заменили: недопечённое ей не нужно, пересобирать нечего
	build(true)
	materials_ready.emit()


func _det_key(id: String) -> String:
	return "%s_%08x_%d" % [id, absi(JSON.stringify(TerraMaterialLab.recipe(id)).hash()), _cap(detail_size, true)]


func _details_todo() -> Array:
	var out := []
	if not TerraMaterialLab.available():
		return out
	for dl in effective_details():
		if dl == null or dl.material_id == "" or out.has(dl.material_id):
			continue
		_cache_mutex.lock()
		var have := _det_cache.has(_det_key(dl.material_id))
		_cache_mutex.unlock()
		if not have:
			out.append(dl.material_id)
	return out


func _gen_detail(id: String, p_rec := {}, p_key := "") -> void:
	var rec: Dictionary = p_rec.duplicate(true) if not p_rec.is_empty() else TerraMaterialLab.recipe(id)
	if rec.is_empty():
		return
	var key := p_key if p_key != "" else _det_key(id)
	rec["detail"] = true
	var lab := TerraMaterialLab.new()
	if lab.bake(rec, _cap(detail_size, true) / 4 - 2 * TerraMaterialLab.GUTTER):
		_cache_mutex.lock()
		_det_cache[key] = lab
		_cache_mutex.unlock()


## 28.11 (решение пользователя по прогону fl6): листья и ветки лежат на земле постоянно — плотность «везде» у слоёв,
## предложенных материалами (в своих поверхностях — как было, 0.9), и разнос за край подстилки шире.
const AUTO_BASE := {"detail_leaves": 0.55, "detail_debris": 0.45}
const AUTO_REACH := {"detail_leaves": 12.0, "detail_debris": 8.0}
## Слои деталей: свои + предложенные материалами поверхностей (auto_details), до 4.
func effective_details() -> Array:
	var out: Array = []
	var covered := {}
	for dl in details:
		if dl != null:
			out.append(dl)
			for i in dl.source_surfaces:
				covered[i] = true
	if not auto_details:
		return out
	# 28.11: у поверхности берутся ВСЕ предложенные детали (было — только первая: у подстилки листья не попадали вовсе),
	# слои — по важности для вида (листья, ветки, хвоя, потом камни и солома), пока есть место (до 4)
	var want := {}        # рецепт деталей → поверхности
	for i in count():
		var s := surfaces[i]
		if s == null or covered.has(i) or s.lab_material() == "":
			continue
		for sg in TerraMaterialLab.recipe(s.lab_material()).get("details", []):
			if not want.has(str(sg)):
				want[str(sg)] = PackedInt32Array()
			var wa: PackedInt32Array = want[str(sg)]
			wa.append(i)
			want[str(sg)] = wa
	var order: Array = want.keys()
	var prio := ["detail_leaves", "detail_debris", "detail_needles", "detail_stones", "detail_straw"]
	order.sort_custom(func(a, b):
		var ia := prio.find(a)
		var ib := prio.find(b)
		return (ia if ia >= 0 else 99) < (ib if ib >= 0 else 99))
	for id in order:
		if out.size() >= 4:
			break
		var nd := TerraDetailLayer.new()
		nd.set_meta("auto", true)
		nd.material_id = id
		nd.name = id
		nd.source_surfaces = want[id]
		nd.base_density = float(AUTO_BASE.get(id, 0.0))
		nd.reach_m = float(AUTO_REACH.get(id, nd.reach_m))
		out.append(nd)
	return out


## Слои деталей: атласы (без сжатия — число объекта должно быть точным) и параметры шейдера.
func _build_details() -> void:
	det_albedo = null
	det_normal = null
	det_extra = null
	det_params = {"count": 0}
	if not TerraMaterialLab.available():
		return
	var layers := effective_details()
	if layers.is_empty():
		return
	var ids: Array = []
	for dl in layers:
		if dl != null and dl.material_id != "" and not ids.has(dl.material_id):
			ids.append(dl.material_id)
	# запекание — в кэш (фоном при build(false)); здесь — только готовые
	var labs := {}
	for id in ids:
		_cache_mutex.lock()
		var lb = _det_cache.get(_det_key(id))
		_cache_mutex.unlock()
		if lb == null and not baking:
			_gen_detail(id)
			_cache_mutex.lock()
			lb = _det_cache.get(_det_key(id))
			_cache_mutex.unlock()
		if lb != null:
			labs[id] = lb
	var A: Array[Image] = []
	var N: Array[Image] = []
	var E: Array[Image] = []
	var layer_of := {}
	for id in ids:
		if not labs.has(id):
			continue
		var lab: TerraMaterialLab = labs[id]
		layer_of[id] = [A.size(), lab]
		for pair in [[A, "albedo"], [N, "normal"], [E, "extra"]]:
			var im: Image = lab.atlas(pair[1])
			if pair[1] != "extra":
				im.generate_mipmaps()
			(pair[0] as Array).append(im)
	if A.is_empty():
		return
	det_albedo = Texture2DArray.new()
	det_albedo.create_from_images(A)
	det_normal = Texture2DArray.new()
	det_normal.create_from_images(N)
	det_extra = Texture2DArray.new()
	det_extra.create_from_images(E)
	var pa := PackedVector4Array()
	var pb := PackedVector4Array()
	var pc := PackedVector4Array()
	var pm := PackedInt32Array()
	for dl in layers:
		if pa.size() >= 4 or dl == null or not layer_of.has(dl.material_id):
			continue
		var li: Array = layer_of[dl.material_id]
		var lab: TerraMaterialLab = li[1]
		var S := float(lab.res + 2 * TerraMaterialLab.GUTTER)
		pa.append(Vector4(li[0], lab.seed, lab.res / S, TerraMaterialLab.GUTTER / S))
		pb.append(Vector4(1.0 / lab.tile_m, dl.density, dl.reach_m, dl.base_density))
		pc.append(Vector4(1.0 / maxf(dl.patch_scale, 0.1), dl.patchiness, 1.0 - cos(deg_to_rad(dl.max_slope_deg)), lab.res))
		pm.append(dl.mask())
	var n := pa.size()
	while pa.size() < 4:
		pa.append(Vector4(-1, 0, 1, 0))
		pb.append(Vector4.ZERO)
		pc.append(Vector4.ZERO)
		pm.append(0)
	det_params = {"count": n, "a": pa, "b": pb, "c": pc, "mask": pm}


## Слои массива — одного формата: если сжатие дало разные (DXT1 / DXT5), всё распаковать.
static func _same_format(a: Array[Image], b: Array[Image]) -> void:
	for arr in [a, b]:
		var fmt := -1
		var mixed := false
		for im in arr:
			if fmt >= 0 and im.get_format() != fmt:
				mixed = true
			fmt = im.get_format()
		if mixed:
			for i in arr.size():
				var d: Image = arr[i].duplicate()
				d.decompress()
				d.convert(Image.FORMAT_RGBA8)
				if not d.has_mipmaps():
					d.generate_mipmaps()
				arr[i] = d


func _wang_key(s: TerraSurfaceType) -> String:
	return _mem_key(s.lab_material())


## Ключ кэша процесса: рецепт (после правки в лаборатории — другой ключ, пересобирается) + размеры.
func _mem_key(id: String) -> String:
	return "wang:" + _disk_key(id, TerraMaterialLab.recipe(id))


## 14.11: средний квадрат наклона нормалей плитки, E[(2x − 1)² + (2y − 1)²] по атласу нормалей (R, G), каждый 8-й
## пиксель: шейдер возвращает вдали свет, потерянный усреднением наклона в мип-картах (surf_g.y, bump_keep).
static func normal_variance(nr: Image) -> float:
	if nr == null or nr.is_empty():
		return 0.0
	var img := nr
	if img.is_compressed() or img.has_mipmaps():
		img = nr.duplicate() as Image
		if img.is_compressed():
			img.decompress()
		img.clear_mipmaps()
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	var d := img.get_data()
	var w := img.get_width()
	var h := img.get_height()
	var s := 0.0
	var n := 0
	for y in range(0, h, 8):
		var row := y * w * 4
		for x in range(0, w, 8):
			var px := float(d[row + x * 4]) / 127.5 - 1.0
			var pz := float(d[row + x * 4 + 1]) / 127.5 - 1.0
			s += px * px + pz * pz
			n += 1
	return s / maxf(1.0, float(n))


## Атлас лаборатории → [albedo (цвет + высота), normal_r (B — шероховатость, A — AO)] с mip-картами
## (и сжатием DXT5, если compress).
## 16.11: карта сдвигов координат цвета по высоте атласа (A альбедо): стенки камней в параллаксе получают свои тексели,
## а не растянутые полосы. height_texels — размах высот параллакса в текселях атласа. Нет функции в ядре — null.
static func _offset_image(albedo: Image, height_texels: float, compress := false) -> Image:
	var core := TerraNative.core()
	if core == null or not core.has_method("stretch_offsets") or albedo == null:
		return null
	var a := albedo
	if a.get_format() != Image.FORMAT_RGBA8:
		a = albedo.duplicate()
		a.convert(Image.FORMAT_RGBA8)
	var n := a.get_width()
	var d: PackedByteArray = a.get_data()
	if a.has_mipmaps():
		d = d.slice(0, n * n * 4)
	var o: PackedByteArray = core.call("stretch_offsets", d, n, 4, TerraMaterialLab.GUTTER, height_texels, 12.0)
	if o.size() != n * n * 2:
		return null
	var im := Image.create_from_data(n, n, false, Image.FORMAT_RG8, o)
	im.generate_mipmaps()
	if compress:
		im.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_GENERIC)      # RG → RGTC: 1 байт на тексель вместо 2
	return im


static func _atlas_pair(lab: TerraMaterialLab, compress := false) -> Array:
	var a := lab.atlas("albedo")
	var nr := lab.atlas("normal")
	var core := TerraNative.core()
	var d: PackedByteArray
	if core.has_method("rgba_swap_ba"):
		d = core.call("rgba_swap_ba", nr.get_data())
	else:
		d = nr.get_data()
		for k in range(0, d.size(), 4):
			var t := d[k + 2]
			d[k + 2] = d[k + 3]
			d[k + 3] = t
	nr = Image.create_from_data(nr.get_width(), nr.get_height(), false, Image.FORMAT_RGBA8, d)
	a.generate_mipmaps()
	nr.generate_mipmaps()
	if compress:
		a.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_SRGB)
		nr.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_GENERIC)
	return [a, nr]


const CACHE_DIR := "user://terra_cache"
const CACHE_VER := 5


func _disk_key(id: String, rec: Dictionary) -> String:
	return "%s_%08x_%d_%d_%d_v%d" % [id, absi(JSON.stringify(rec).hash()), _cap(wang_size), _cap(micro_size, true),
		1 if compress_materials else 0, CACHE_VER]


## Запечь материал лаборатории в атлас 4×4 нужного размера: [albedo (цвет + высота), normal_r (nx, nz,
## шероховатость, AO — как у процедурных), зерно раскладки, res, тайл м, средний цвет].
func _gen_wang(id: String, p_rec := {}) -> void:
	var rec: Dictionary = p_rec if not p_rec.is_empty() else TerraMaterialLab.recipe(id)
	if rec.is_empty():
		return
	var rl := TerraMaterialLab.relief_of(rec)
	var pom_k := float(rl["scale"])
	var bump := float(rl["bump"])
	var mm: Dictionary = rec.get("micro", {})
	# дисковый кэш: тот же рецепт и размеры — без запекания и сжатия
	var dk := CACHE_DIR.path_join(_disk_key(id, rec))
	if FileAccess.file_exists(dk + ".json"):
		var meta = JSON.parse_string(FileAccess.get_file_as_string(dk + ".json"))
		var ia := ResourceLoader.load(dk + "_a.res") as Image
		var inr := ResourceLoader.load(dk + "_n.res") as Image
		var ma := ResourceLoader.load(dk + "_ma.res") as Image
		var mn := ResourceLoader.load(dk + "_mn.res") as Image
		var io := ResourceLoader.load(dk + "_o.res") as Image if FileAccess.file_exists(dk + "_o.res") else null
		if meta is Dictionary and ia != null and inr != null:
			var micro0 := {}
			if ma != null and mn != null:
				micro0 = {"albedo": ma, "normal": mn, "seed": int(meta["micro_seed"]), "res": int(meta["micro_res"]),
					"tile_m": float(meta["micro_tile"]), "strength": float(mm.get("strength", 1.0))}
			_cache_mutex.lock()
			_cache[("wang:" + _disk_key(id, rec))] = [ia, inr, int(meta["seed"]), int(meta["res"]), float(meta["tile_m"]),
				Color.html(str(meta["mean"])), micro0, (float(meta.get("a_hi", 0.03)) - float(meta.get("a_lo", -0.02))) * pom_k, bump,
				float(meta["nvar"]) if meta.has("nvar") else normal_variance(inr), io]
			_cache_mutex.unlock()
			return
	var lab := TerraMaterialLab.new()
	var cell := _cap(wang_size) / 4
	if not lab.bake(rec, cell - 2 * TerraMaterialLab.GUTTER):
		return
	# лаборатория: B — AO, A — шероховатость; массив поверхностей: B — шероховатость, A — AO
	var nvar := normal_variance(lab.atlas("normal"))
	var rr0 := lab.relief_range()
	var off_img := _offset_image(lab.atlas("albedo"), (rr0.y - rr0.x) * pom_k / maxf(lab.tile_m / float(maxi(lab.res, 1)), 1e-6), compress_materials)
	var pr := _atlas_pair(lab, compress_materials)
	# микроуровень (камера вплотную)
	var mr := TerraMaterialLab.micro_recipe(rec)
	var mlab := TerraMaterialLab.new()
	var micro := {}
	if mlab.bake(mr, _cap(micro_size, true) / 4 - 2 * TerraMaterialLab.GUTTER):
		var mp := _atlas_pair(mlab, compress_materials)
		micro = {"albedo": mp[0], "normal": mp[1], "seed": mlab.seed, "res": mlab.res, "tile_m": mlab.tile_m,
			"strength": float(mm.get("strength", 1.0))}
	var mean := lab.mean_color()
	_cache_mutex.lock()
	var rr := lab.relief_range()
	var pom := (rr.y - rr.x) * pom_k      # глубина POM — настоящий размах высот (A альбедо нормирован на него)
	_cache[("wang:" + _disk_key(id, rec))] = [pr[0], pr[1], lab.seed, lab.res, lab.tile_m, mean, micro, pom, bump, nvar, off_img]
	_cache_mutex.unlock()
	DirAccess.make_dir_recursive_absolute(CACHE_DIR)
	if off_img != null:
		ResourceSaver.save(off_img, dk + "_o.res")
	ResourceSaver.save(pr[0], dk + "_a.res")
	ResourceSaver.save(pr[1], dk + "_n.res")
	if not micro.is_empty():
		ResourceSaver.save(micro["albedo"], dk + "_ma.res")
		ResourceSaver.save(micro["normal"], dk + "_mn.res")
	var f := FileAccess.open(dk + ".json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"seed": lab.seed, "res": lab.res, "tile_m": lab.tile_m, "mean": mean.to_html(false),
			"micro_seed": mlab.seed, "micro_res": mlab.res, "micro_tile": mlab.tile_m, "a_lo": rr.x, "a_hi": rr.y,
			"nvar": nvar}))
		f.close()


func _key(s: TerraSurfaceType) -> String:
	return "%d:%d:%d:%.1f:%.3f:%.3f" % [s.procedural, texture_size, s.seed, s.hue_shift, s.saturation, s.value]


func _gen(s: TerraSurfaceType) -> void:
	var r: Array = TerraNative.core().call("surface_texture", int(s.procedural), texture_size, s.seed)
	if r.size() != 2:
		return
	var alb: PackedByteArray = r[0]
	if s.hue_shift != 0.0 or s.saturation != 1.0 or s.value != 1.0:
		alb = TerraNative.core().call("adjust_hsv", alb, s.hue_shift, s.saturation, s.value)
	var a := Image.create_from_data(texture_size, texture_size, false, Image.FORMAT_RGBA8, alb)
	var nr := Image.create_from_data(texture_size, texture_size, false, Image.FORMAT_RGBA8, r[1])
	a.generate_mipmaps()
	nr.generate_mipmaps()
	_cache_mutex.lock()
	_cache[_key(s)] = [a, nr]
	_cache_mutex.unlock()


## [albedo_h, normal_r] нужного размера с mip-картами; пусто — нет текстур.
func _images_for(s: TerraSurfaceType) -> Array:
	if s == null:
		return []
	if s.albedo_texture != null:
		var a := s.albedo_texture.get_image()
		if a == null:
			return []
		a = a.duplicate()
		if a.is_compressed():
			a.decompress()
		var had_alpha := a.detect_alpha() != Image.ALPHA_NONE
		a.convert(Image.FORMAT_RGBA8)
		a.resize(texture_size, texture_size, Image.INTERPOLATE_CUBIC)
		if not had_alpha:
			# высота из яркости
			for y in texture_size:
				for x in texture_size:
					var c := a.get_pixel(x, y)
					c.a = c.get_luminance()
					a.set_pixel(x, y, c)
		var nr: Image
		if s.normal_texture != null and s.normal_texture.get_image() != null:
			nr = s.normal_texture.get_image().duplicate()
			if nr.is_compressed():
				nr.decompress()
			nr.convert(Image.FORMAT_RGBA8)
			nr.resize(texture_size, texture_size, Image.INTERPOLATE_CUBIC)
			# в упаковку normal_r: xy остаются, B — шероховатость (0.9), A — AO (1); OpenGL Y вверх → строки вниз
			for y in texture_size:
				for x in texture_size:
					var c := nr.get_pixel(x, y)
					nr.set_pixel(x, y, Color(c.r, 1.0 - c.g, 0.9, 1.0))
		else:
			nr = _flat(Color(0.5, 0.5, 0.9, 1.0), 1.0)
		a.generate_mipmaps()
		if not nr.has_mipmaps():
			nr.generate_mipmaps()
		return [a, nr]
	if s.procedural < 0:
		return []
	_cache_mutex.lock()
	var p = _cache.get(_key(s))
	_cache_mutex.unlock()
	return p if p != null else []


func _flat(c: Color, a: float) -> Image:
	var im := Image.create_empty(texture_size, texture_size, false, Image.FORMAT_RGBA8)
	im.fill(Color(c.r, c.g, c.b, a))
	im.generate_mipmaps()
	return im


func _mean(im: Image) -> Color:
	# самая мелкая mip-карта ≈ среднее
	var lv := im.get_mipmap_count()
	var off := im.get_mipmap_offset(lv)
	var d := im.get_data()
	return Color(d[off] / 255.0, d[off + 1] / 255.0, d[off + 2] / 255.0)


## Униформы шейдера (массивы по MAX_SURFACES): surf_a = (1/масштаб, сила нормали, контраст высоты, пористость),
## surf_b = (оттенок rgb, множитель шероховатости), surf_c = (средний цвет rgb, крупная вариация).
func shader_params() -> Dictionary:
	var a := PackedVector4Array()
	var b := PackedVector4Array()
	var c := PackedVector4Array()
	for i in MAX_SURFACES:
		var s: TerraSurfaceType = surfaces[i] if i < count() else null
		if s == null:
			a.append(Vector4(0.25, 1, 1, 0.5))
			b.append(Vector4(1, 1, 1, 1))
			c.append(Vector4(0.5, 0.5, 0.5, 0.3))
			continue
		var mc: Color = mean_colors[i] if i < mean_colors.size() else s.color
		var sm := s.scale_m
		if wang_layers.has(i):
			sm = float(wang_layers[i][3])     # масштаб — тайл рецепта
		var bmp := float(wang_layers[i][6]) if wang_layers.has(i) else 1.0     # рецепт "relief": сила нормалей
		a.append(Vector4(1.0 / maxf(sm, 0.01), s.normal_strength * bmp, s.height_contrast, s.porosity))
		b.append(Vector4(s.tint.r, s.tint.g, s.tint.b, s.roughness_mul))
		c.append(Vector4(mc.r * s.tint.r, mc.g * s.tint.g, mc.b * s.tint.b, s.macro_variation))
	# TS6c: d = (слой атласа Ванга или −1, зерно раскладки, res / S, поле / S)
	var dd := PackedVector4Array()
	for i in MAX_SURFACES:
		if wang_layers.has(i):
			var wl: Array = wang_layers[i]
			var S := float(int(wl[2]) + 2 * TerraMaterialLab.GUTTER)
			dd.append(Vector4(wl[0], wl[1], float(wl[2]) / S, TerraMaterialLab.GUTTER / S))
		else:
			dd.append(Vector4(-1, 0, 1, 0))
	# TS6c+: e = (слой микроатласа или −1, зерно, res / S, поле / S), f = (1 / тайл микро, сила, глубина POM м, 0)
	var ee := PackedVector4Array()
	var ff := PackedVector4Array()
	for i in MAX_SURFACES:
		var mic: Dictionary = wang_layers[i][5] if wang_layers.has(i) else {}
		if not mic.is_empty():
			var S2 := float(int(mic["res"]) + 2 * TerraMaterialLab.GUTTER)
			ee.append(Vector4(wang_layers[i][0], mic["seed"], float(mic["res"]) / S2, TerraMaterialLab.GUTTER / S2))
			ff.append(Vector4(1.0 / float(mic["tile_m"]), mic["strength"], wang_layers[i][4], 0))
		elif wang_layers.has(i):
			ee.append(Vector4(-1, 0, 1, 0))
			ff.append(Vector4(1, 0, wang_layers[i][4], 0))
		else:
			ee.append(Vector4(-1, 0, 1, 0))
			ff.append(Vector4(1, 0, 0, 0))
	# TS6c: g = (ширина перехода м, 0, 0, 0)
	var gg := PackedVector4Array()
	for i in MAX_SURFACES:
		var s2: TerraSurfaceType = surfaces[i] if i < count() else null
		gg.append(Vector4(s2.transition() if s2 != null else 0.8, float(wang_layers[i][7]) if wang_layers.has(i) else 0.0, 0, 0))
	return {"a": a, "b": b, "c": c, "d": dd, "e": ee, "f": ff, "g": gg,
		"auto": PackedInt32Array([auto_grass, auto_soil, auto_rock, auto_snow, auto_sand])}
