@tool
class_name TerraBrush
extends RefCounted
## TS3: кисти рельефа — мазок (stroke) из отпечатков (dab) по тайлам уровня `level` (по умолчанию 0).
## Операция — C++ (terracore brush_apply): тайлы под кистью собираются в одну область, края соседей совпадают.
## Перед первым касанием тайла в мазке сохраняется его копия — конец мазка даёт снимки «до» и «после» для отмены
## (побитово). После каждого отпечатка пересчитываются предки изменённых тайлов (пирамида, C++), мир рассылает
## tile_changed — рендер перезаливает GPU, коллизия пересобирается.
## Без terracore кисти не работают (GDScript-версия слишком медленная для правки).

enum Op { RAISE, SMOOTH, FLATTEN, NOISE, STAMP, SET, PAINT, HINT_WET, HINT_ROCK, HINT_ZONE, HINT_CLEAR, TERRACE,
	ERODE, ERODE_SCREE, ERODE_RIDGE, RIVER, SPECTRAL, SNOW, RIVER_PATH }
## Спад к краю кисти (C++ brush_weight).
enum Falloff { SMOOTH, LINEAR, SPHERE, FLAT, NEEDLE, GAUSS }
const FALLOFF_NAMES := ["плавный (жёсткость)", "линейный (конус)", "сфера (купол)", "плоский (плато)",
	"игла (пик)", "гаусс"]

const OP_NAMES := ["Поднять / опустить", "Сгладить", "Выровнять", "Шум", "Штамп", "Задать высоту",
	"Покрасить поверхность", "Правила: мокрее (Ctrl — суше)", "Правила: каменистее (Ctrl — мягче)",
	"Правила: подтолкнуть зону (Ctrl — снять)", "Правила: снять подсказки", "Террасы",
	"Эрозия кистью: каналы", "Эрозия кистью: осыпи", "Эрозия кистью: хребты", "Река по стоку",
	"Хребты спектром (FFT)", "Снег: подсыпать (Ctrl — растопить)", "Река по пути мыши"]

var world: TerraWorld
var level := 0
var op := Op.RAISE
var radius := 20.0               ## м
var strength := 5.0              ## RAISE/NOISE — м/с; SMOOTH/FLATTEN — доля за отпечаток 0..1
var hardness := 0.5              ## 0 — мягкая, 1 — жёсткая кромка
var target := 0.0                ## FLATTEN / SET / штамп «max» — высота, м
var auto_target := true          ## FLATTEN: цель — высота в начале мазка
var noise_freq := 0.02           ## 1/м
var noise_seed := 1
var spacing_frac := 0.25         ## шаг отпечатков вдоль мазка — доля радиуса
var stamp := PackedFloat32Array()   ## s×s, 0..1
var stamp_size := 0
var stamp_height := 20.0
var stamp_rot := 0.0
var stamp_mode := 0              ## 0 — прибавить, 1 — не ниже target + штамп; SPECTRAL: 0 — поднять, 1 — вокруг среднего
## 23.11: направление кисти — 1 выдавить (поднять), −1 вдавить (опустить); у RAISE, NOISE — знак силы, у STAMP,
## SPECTRAL — знак высоты штампа (has_direction). Ctrl при мазке — наоборот. Штамп «не ниже цели» только выдавливает
## (C++: max с исходной высотой). Старые пресеты с отрицательной силой / высотой → direction −1.
var direction := 1
## 23.11: своя кисть из картинки (карта высот / бамп): stamp_zero 0 — карта высот (ноль — самое тёмное место, штамп
## только в одну сторону), 0,5 — бамп (ноль — серый 50 %: светлее — в одну сторону, темнее — в другую); stamp_path —
## файл (в пресет — stamp_image).
var stamp_zero := 0.0
var stamp_path := ""
var _stamp_raw := PackedFloat32Array()
## SPECTRAL: параметры спектра (ключи spec_*, как у генератора «spectral»; пусто — по умолчанию) — поле по миру
## (мазки согласованы), высота — stamp_height, скорость — strength (доля высоты в секунду)
var spectral := {}
static var _spec_fields := {}
## TS6, PAINT: id поверхности (TerraSurfaceLibrary; TerraControl.AUTO — ластик, вернуть «авто»); сила — доля за
## отпечаток 0..1; рваный край 0..1 (шум частоты noise_freq). Снимки отмены — PackedInt32Array (control).
var surface := 0
var edge_noise := 0.3
## TS6b, HINT_*: подсказки правилам (слой тайла hints) — правила продолжают работать, кисть сдвигает их входы:
## влажность (TWI ± 6), каменистость (толщины слоёв по rock_k), зона (балл тянется вверх с долей силы). hint_value: −1..1 для
## влажности / каменистости (знак — направление), hint_zone — индекс зоны набора (−1 — снять).
var hint_value := 1.0
## SNOW: к какому количеству снега вести (1 — сплошной покров, 0 — растопить; Ctrl при мазке — 0). Снег — слоем поверх
## материалов (биты 20–23 control map, claude/landforms_plan.md раздел 19); сила — доля шага за отпечаток.
var snow_target := 1.0
var hint_zone := 0
## Спад к краю и степень (игла: (1 − d/R)^power; гаусс: σ = R / power).
var falloff := Falloff.SMOOTH
## Отсчёты уровня 0, которые «Сгладить» не меняет: тайл (Vector2i) → PackedByteArray n×n (клетки с объёмом —
## отсчёты у отвесных стенок и полостей, TerraVolumeEdit.locks). Пусто — нет таких.
var locks := {}
var power := 2.0
## TERRACE: шаг ступени, м (stamp_height не трогаем), смещение — target.
var terrace_step := 5.0
## ERODE — явные русла по стоку (C++ carve_channels: врезание по водосбору, наносы на выполаживании; проходов
## 4 + 4·strength, глубина — множитель врезания; область 2.5 радиуса — вода и выше по склону);
## ERODE_SCREE — осыпание (термическая эрозия, 8 + 12·strength итераций). Изменение × вес кисти.
## F5 (claude/voxel_detail_plan.md): ERODE_RIDGE — хребты по водоразделам (C++ ridge_sculpt: поднятие, гребни по
## стоку перевёрнутого рельефа, долины — stream power; проходов 4 + 2·strength, глубина — множитель); RIVER — река по
## стоку (C++ river_carve: русло шириной ∝ √водосбора, дно монотонно вниз, плавные откосы; глубина — множитель).
## В конце мазка реки — разбор русел по области мазка (river_lines → features_from_lines): подмытые внешние берега на
## изгибах, ниши под стенками каньона, котлы и ниши под уступами водопадов — для воксельных кусков (редактор).
var erode_depth := 1.5
var river_voxels := true          ## RIVER: в конце мазка — воксельные подмывы (river_features → редактор)
var river_features: Array = []    ## последний мазок RIVER: [{kind, a: Vector3, b: Vector3, r}] (мировые x, z, высота)
var _stroke_rect := Rect2()
var _stroke_pts := PackedVector2Array()    ## центры отпечатков мазка (RIVER — признаки только у пути)
var erode_params := {}
var last_erode_ms := 0.0
## 24.11: сводка мазка (плагин печатает в конце): отпечатки, время главного потока и рабочего, очередь.
var stroke_stats := {}


func _stat_dab(us: int) -> void:
	if stroke_stats.is_empty():
		return
	stroke_stats["dabs"] += 1
	stroke_stats["dab_ms"] += us / 1000.0
	stroke_stats["dab_max"] = maxf(stroke_stats["dab_max"], us / 1000.0)
var last_erode_delta := 0.0
var _erode_parents := {}
var _erode_flush_t := 0        ## м, наибольшее изменение последнего отпечатка эрозии
const ERODE_GRID := 160            ## сторона сетки расчёта эрозии кистью
const RIDGE_GRID := 128            ## хребты: два стока за проход — сетка мельче

var _before := {}                ## ключ → PackedFloat32Array (до мазка)
var _touched := {}               ## ключ → true
var _active := false
var _last := Vector2(INF, INF)
var last_dab_us := 0
var last_dab_tiles := 0


const OP_IDS := ["raise", "smooth", "flatten", "noise", "stamp", "set", "paint", "hint_wet", "hint_rock", "hint_zone",
	"hint_clear", "terrace", "erode", "erode_scree", "erode_ridge", "river", "spectral", "snow", "river_path"]
const FALLOFF_IDS := ["smooth", "linear", "sphere", "flat", "needle", "gauss"]


## Пресет кисти (словарь, как в brushes.json) → параметры кисти.
func apply_preset(d: Dictionary) -> void:
	var oi := OP_IDS.find(str(d.get("op", "raise")))
	if oi >= 0:
		op = oi
	radius = float(d.get("radius", radius))
	strength = float(d.get("strength", strength))
	direction = -1 if int(d.get("direction", 1)) < 0 else 1
	if strength < 0.0 and (op == Op.RAISE or op == Op.NOISE):
		strength = -strength
		direction = -direction
	hardness = float(d.get("hardness", 0.5))
	var fi := FALLOFF_IDS.find(str(d.get("falloff", "smooth")))
	falloff = maxi(fi, 0)
	power = float(d.get("power", 2.0))
	noise_freq = float(d.get("noise_freq", noise_freq))
	spacing_frac = float(d.get("spacing", 0.25))
	auto_target = bool(d.get("auto_target", true))
	terrace_step = float(d.get("terrace_step", terrace_step))
	stamp_height = float(d.get("stamp_height", stamp_height))
	stamp_mode = int(d.get("stamp_mode", 0))
	if stamp_height < 0.0 and (op == Op.STAMP or op == Op.SPECTRAL):
		stamp_height = -stamp_height
		direction = -direction
	stamp_zero = float(d.get("stamp_zero", 0.0))
	erode_depth = float(d.get("erode_depth", 1.5))
	erode_params = (d.get("erode_params", {}) as Dictionary).duplicate()
	if d.has("spectral"):
		spectral = (d["spectral"] as Dictionary).duplicate()
	if d.has("stamp_image"):
		var img := Image.load_from_file(str(d["stamp_image"]))
		if img != null and not img.is_empty():
			set_stamp_image(img, str(d["stamp_image"]))
		else:
			push_warning("TerraBrush: картинка кисти не читается: %s" % d["stamp_image"])
	elif d.has("stamp_shape"):
		make_stamp(str(d["stamp_shape"]))


## Текущие параметры → словарь пресета.
func preset_dict(p_name: String) -> Dictionary:
	var d := {"name": p_name, "op": OP_IDS[op], "radius": radius, "strength": strength, "hardness": hardness,
		"falloff": FALLOFF_IDS[falloff], "power": power, "noise_freq": noise_freq, "spacing": spacing_frac}
	if has_direction(op):
		d["direction"] = direction
	match op:
		Op.FLATTEN:
			d["auto_target"] = auto_target
		Op.TERRACE:
			d["terrace_step"] = terrace_step
		Op.STAMP:
			d["stamp_height"] = stamp_height
			d["stamp_mode"] = stamp_mode
			if stamp_path != "":
				d["stamp_image"] = stamp_path
				d["stamp_zero"] = stamp_zero
			elif _stamp_shape != "":
				d["stamp_shape"] = _stamp_shape
		Op.SPECTRAL:
			d["stamp_height"] = stamp_height
			d["stamp_mode"] = stamp_mode
			if not spectral.is_empty():
				d["spectral"] = spectral.duplicate()
		Op.ERODE, Op.ERODE_SCREE, Op.ERODE_RIDGE, Op.RIVER:
			d["erode_depth"] = erode_depth
			if not erode_params.is_empty():
				d["erode_params"] = erode_params
	return d


var _stamp_shape := ""


## Процедурный штамп 128²: crater (вал и чаша), cone, ridge (поперёк x), mesa (столовая гора с крутым краем), dome
## (купол — огибающая массива для «Гор по стоку»), range (гряда вдоль x с пологими концами — огибающая хребта).
func make_stamp(shape: String) -> void:
	var s := 128
	var a := PackedFloat32Array()
	a.resize(s * s)
	for j in s:
		for i in s:
			var u := (i + 0.5) / s * 2.0 - 1.0
			var v := (j + 0.5) / s * 2.0 - 1.0
			var r := sqrt(u * u + v * v)
			var h := 0.0
			match shape:
				"crater":
					h = exp(-pow((r - 0.62) / 0.13, 2.0)) - 0.55 * (1.0 - smoothstep(0.0, 0.62, r))
				"cone":
					h = maxf(0.0, 1.0 - r)
				"ridge":
					h = maxf(0.0, 1.0 - absf(u) * 1.6) * (1.0 - smoothstep(0.7, 1.0, absf(v)))
				"mesa":
					h = 1.0 - smoothstep(0.55, 0.7, r)
				"dome":
					h = exp(-pow(r / 0.5, 2.0)) * (1.0 - smoothstep(0.8, 1.0, r))
				"range":
					h = exp(-pow(v / 0.28, 2.0)) * (1.0 - smoothstep(0.55, 0.95, absf(u)))
			a[j * s + i] = h
	stamp = a
	stamp_size = s
	_stamp_shape = shape
	stamp_path = ""
	_stamp_raw = PackedFloat32Array()


## У кисти есть направление (выдавить / вдавить).
static func has_direction(o: int) -> bool:
	return o == Op.RAISE or o == Op.NOISE or o == Op.STAMP or o == Op.SPECTRAL


static func available() -> bool:
	return TerraNative.has_native()


func _init(p_world: TerraWorld = null) -> void:
	world = p_world


func is_active() -> bool:
	return _active


## Штамп из картинки — карта высот или бамп (оттенки серого; размер приводится к s×s, s ≤ 512). path — для пресета.
## PNG Godot читает в 8 бит — 256 ступеней высоты (на 20 м штампа ступень 8 см); точнее — EXR или DDS R16 / R32F
## (плагин dds). TIFF Godot не читает. Чтение — TerraPlugins.load_image (плагины точки «image»).
func set_stamp_image(img: Image, path := "") -> void:
	_stamp_shape = ""
	stamp_path = path
	var im := img.duplicate() as Image
	if im.is_compressed():
		im.decompress()
	var s := mini(512, maxi(im.get_width(), im.get_height()))
	im.resize(s, s, Image.INTERPOLATE_BILINEAR)
	im.convert(Image.FORMAT_RF)
	_stamp_raw = im.get_data().to_float32_array()
	stamp_size = s
	stamp_build()


## Штамп из сырой картинки: (v − ноль) / наибольшее |v − ноль| → −1..1 (карта высот — 0..1).
func stamp_build() -> void:
	if _stamp_raw.is_empty():
		return
	var lo := INF
	var hi := -INF
	for v in _stamp_raw:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	# карта высот: ноль — самое тёмное место; бамп: ноль — серый 50 % (у картинки вне 0..1, EXR, — середина размаха)
	var z := lo
	if stamp_zero > 0.0:
		z = stamp_zero if lo >= 0.0 and hi <= 1.0 else (lo + hi) * 0.5
	var m := maxf(absf(hi - z), absf(lo - z))
	stamp = _stamp_raw.duplicate()
	for i in stamp.size():
		stamp[i] = (stamp[i] - z) / m if m > 0.0 else 0.0


func begin_stroke(x: float, z: float) -> void:
	stroke_stats = {"t0": Time.get_ticks_usec(), "dabs": 0, "dab_ms": 0.0, "dab_max": 0.0, "comp_ms": 0.0, "comp_max": 0.0,
		"prep_ms": 0.0, "apply_ms": 0.0, "apply_max": 0.0, "q_max": 0}
	if _rp_task >= 0:                 # расчёт прошлого мазка (его результат уже не нужен) — дождаться и бросить
		WorkerThreadPool.wait_for_task_completion(_rp_task)
		_rp_task = -1
		_rp_job = {}
	_rp_dirty = false
	_rp = PackedVector2Array()
	_rp_t = 0
	erode_drain()                     # недосчитанное прошлым мазком — до нового
	_eq = PackedVector2Array()
	_before.clear()
	_touched.clear()
	_active = true
	_last = Vector2(INF, INF)
	_stroke_rect = Rect2()
	_stroke_pts = PackedVector2Array()
	if op == Op.FLATTEN and auto_target:
		var h := world.height_at(x, z, level)
		if not is_nan(h):
			target = h


## Мазок к точке (x, z): отпечатки через spacing_frac·radius от прошлого. dt — секунды (для RAISE/NOISE).
## Возвращает число отпечатков.
func stroke_to(x: float, z: float, dt: float) -> int:
	if not _active:
		begin_stroke(x, z)
	var p := Vector2(x, z)
	if _last.x == INF:
		_last = p
		if is_erode():
			erode_enqueue(x, z)
		else:
			dab(x, z, dt)
		return 1
	# эрозия: отпечаток дороже — реже по пути; 24.11: весь путь в очередь (раньше — не больше трёх за событие мыши,
	# при тормозах — прыжок через путь), считает erode_pump в рабочем потоке
	var step := maxf(radius * (0.6 if is_erode() else spacing_frac), world.spacing_at(level))
	var d := _last.distance_to(p)
	if d < step:
		return 0
	var n := int(d / step)
	var dir := (p - _last) / d
	for i in n:
		_last += dir * step
		if is_erode():
			_eq.append(_last)
		else:
			dab(_last.x, _last.y, dt / n)
	if is_erode():
		_thin_queue()
		erode_pump()
	return n


## 24.11: очередь отпечатков эрозии не длиннее EQ_MAX. Отпечаток считается ~50–140 мс в фоне, по одному (каждый —
## по рельефу после прошлого); быстрая мышь клала их быстрее: мазок осыпей 22 с — 347 отпечатков, очередь до 275,
## рельеф догонял кисть секунды («сильное подвисание»). Длиннее — убираем каждый второй (кроме самого свежего): путь
## тот же, отпечатки реже (шаг 0,6 R → 1,2 R — круги радиуса R ещё перекрываются).
const EQ_MAX := 6


func _thin_queue() -> void:
	while _eq.size() > EQ_MAX:
		var o := PackedVector2Array()
		for i in _eq.size():
			if i % 2 == 1 or i == _eq.size() - 1:
				o.append(_eq[i])
		if o.size() >= _eq.size():
			break
		_eq = o


func is_paint() -> bool:
	return op == Op.PAINT or op == Op.SNOW or is_hint()


func is_hint() -> bool:
	return op >= Op.HINT_WET and op <= Op.HINT_CLEAR


## Поле спектра (кэш по параметрам; само поле — общий кэш C++ с генератором): {heights, n, period, mean} или пусто.
static func spectral_field(p: Dictionary) -> Dictionary:
	var d := TerraGenerator.SPECTRAL_DEFAULTS.duplicate()
	d.merge(p, true)
	var q := {"seed": int(d.get("spec_seed", d.get("seed", 1)))}
	for k in TerraGenerator.SPECTRAL_KEYS:
		q[k] = d[k]
	var key := JSON.stringify(q)
	if _spec_fields.has(key):
		return _spec_fields[key]
	var core := TerraNative.core()
	if core == null or not core.has_method("spectral_field"):
		return {}
	var f: Dictionary = core.call("spectral_field", q)
	if _spec_fields.size() > 3:
		_spec_fields.clear()
	_spec_fields[key] = f
	return f


func _hint_channel() -> int:
	return op - Op.HINT_WET


func is_erode() -> bool:
	return op == Op.ERODE or op == Op.ERODE_SCREE or op == Op.ERODE_RIDGE or op == Op.RIVER


## Хвост параметров для C++: [15] поверхность, [16] рваный край, [17] канал подсказки, [18] значение, [19] спад,
## [20] степень.
func _tail(hc := -1, hv := 0.0) -> Array:
	return [surface, edge_noise, hc, hv, falloff, power]


## Параметры отпечатка кисти высот для ядра (brush_apply): [числа, штамп / поле] или [] (нет ядра для кисти).
func _height_params(x: float, z: float, dt: float, sp: float) -> Array:
	var cop := 7 if op == Op.TERRACE else (8 if op == Op.SPECTRAL else op)   # C++ BRUSH_TERRACE = 7, SPECTRAL = 8
	var sh := terrace_step if op == Op.TERRACE else stamp_height
	var st := strength
	if direction < 0 and has_direction(op):
		if op == Op.STAMP or op == Op.SPECTRAL:
			sh = -sh
		else:
			st = -st
	var src := stamp
	var ssz := stamp_size
	var extra := []
	if op == Op.SPECTRAL:
		var f := spectral_field(spectral)
		if f.is_empty():
			push_error("TerraBrush: нужна библиотека terracore 0.35+")
			return []
		src = f["heights"]
		ssz = int(f["n"])
		extra = [float(f["period"]), float(f["mean"])]
	var a := PackedFloat64Array([cop, x, z, radius, st, hardness, sp, dt, target,
		noise_freq, noise_seed, ssz, stamp_rot, sh, stamp_mode] + _tail() + extra)
	return [a, src]


## Отпечаток кисти по своим массивам высот, а не по тайлам мира (V4: «лист» — пол или потолок тоннеля,
## TerraVolumeEdit.sheet_dab): arrays — n×n высот, coords — номера (tx, tz) как у тайлов (отсчёт i массива — отсчёт
## tx·(n − 1) + i в мире), sp — шаг отсчётов, м; NaN — нет поверхности, кисть не трогает. Для кистей, которые считают
## высоту отсчёта сами (выровнять, шум, задать высоту, террасы, штамп). → как TerraNative.brush_apply ([] — нечего).
func dab_arrays(arrays: Array, coords: PackedInt64Array, n: int, sp: float, x: float, z: float, dt: float) -> Array:
	var hp := _height_params(x, z, dt, sp)
	if hp.is_empty():
		return []
	return TerraNative.brush_apply(arrays, coords, n, hp[0], hp[1])


## Один отпечаток в точке мира (x, z).
func dab(x: float, z: float, dt: float) -> int:
	if op == Op.RIVER_PATH:
		return _river_path_dab(x, z)
	if is_paint():
		return _dab_paint(x, z)
	if is_erode():
		return _dab_erode(x, z)
	var t0 := Time.get_ticks_usec()
	var ts := world.tile_size(level)
	var tx0 := floori((x - radius) / ts)
	var tx1 := floori((x + radius) / ts)
	var tz0 := floori((z - radius) / ts)
	var tz1 := floori((z + radius) / ts)
	var tiles := []
	var arrays := []
	var coords := PackedInt64Array()
	for tz in range(tz0, tz1 + 1):
		for tx in range(tx0, tx1 + 1):
			var t := world.editable_tile(level, tx, tz)
			var k := t.key()
			if not _before.has(k):
				_before[k] = t.heights.duplicate()
			tiles.append(t)
			arrays.append(t.heights)
			coords.append(tx)
			coords.append(tz)
	var hp := _height_params(x, z, dt, world.spacing_at(level))
	if hp.is_empty():
		return 0
	var a: PackedFloat64Array = hp[0]
	var src: PackedFloat32Array = hp[1]
	var larr := []
	if op == Op.SMOOTH and level == 0 and not locks.is_empty():
		for q in tiles.size():
			larr.append(locks.get(Vector2i(coords[q * 2], coords[q * 2 + 1]), PackedByteArray()))
	var res := TerraNative.brush_apply(arrays, coords, world.n, a, src, larr)
	if res.is_empty():
		push_error("TerraBrush: нужна библиотека terracore")
		return 0
	var changed: int = res[0]
	var which: PackedInt32Array = res[1]
	var parents := []
	for wi in which.size():
		var t: TerraTile = tiles[which[wi]]
		t.heights = res[wi + 2]
		_touched[t.key()] = true
		world.mark_dirty(t)
		parents.append(t.coord)
	# 23.11: предки (грубые уровни пирамиды, 11 уровней у синтетического мира — дальние LOD) — не чаще 4 раз в секунду
	# и в конце мазка, как у эрозии: замер — отпечаток 20–27 мс на каждый кадр мазка
	for c in parents:
		_erode_parents[c] = true
	if Time.get_ticks_msec() - _erode_flush_t > 250:
		_flush_erode_parents()
	last_dab_us = Time.get_ticks_usec() - t0
	_stat_dab(last_dab_us)
	last_dab_tiles = tiles.size()
	return changed


func _dab_paint(x: float, z: float) -> int:
	var t0 := Time.get_ticks_usec()
	var ts := world.tile_size(level)
	var rr := radius * (1.0 + 0.5 * edge_noise)
	var tiles := []
	var arrays := []
	var coords := PackedInt64Array()
	for tz in range(floori((z - rr) / ts), floori((z + rr) / ts) + 1):
		for tx in range(floori((x - rr) / ts), floori((x + rr) / ts) + 1):
			var t := world.editable_tile(level, tx, tz)
			if not t.has_data:
				continue    # на пустоте красить нечего
			var k := t.key()
			if not _before.has(k):
				_before[k] = t.hints.duplicate() if is_hint() else t.control.duplicate()
			tiles.append(t)
			arrays.append(t.hints.to_int32_array() if is_hint() else t.control)
			coords.append(tx)
			coords.append(tz)
	if tiles.is_empty():
		return 0
	var hv := hint_value
	if op == Op.HINT_ZONE:
		hv = float(hint_zone + 1)
	var hc := _hint_channel() if is_hint() else -1
	if op == Op.SNOW:
		hc = -2
		hv = snow_target
	var a := PackedFloat64Array([Op.PAINT if op == Op.SNOW else op, x, z, radius, strength, hardness,
		world.spacing_at(level), 0.0, 0.0, noise_freq, noise_seed, 0, 0.0, 0.0, 0] + _tail(hc, hv))
	var core := TerraNative.core()
	if core == null or not core.has_method("paint_apply"):
		push_error("TerraBrush: нужна библиотека terracore 0.2+")
		return 0
	var res: Array = core.call("paint_apply", arrays, coords, world.n, a)
	if res.is_empty():
		return 0
	var changed: int = res[0]
	var which: PackedInt32Array = res[1]
	var parents := []
	for wi in which.size():
		var t: TerraTile = tiles[which[wi]]
		if is_hint():
			t.hints = (res[wi + 2] as PackedInt32Array).to_byte_array()
		else:
			t.control = res[wi + 2]
		_touched[t.key()] = true
		world.mark_dirty(t, false)
		parents.append(t.coord)
	if not parents.is_empty():
		world.update_parents(level, parents, false)
	last_dab_us = Time.get_ticks_usec() - t0
	_stat_dab(last_dab_us)
	last_dab_tiles = tiles.size()
	return changed


## Эрозия кистью: симуляция на квадрате 3.2·R вокруг точки, изменение × вес кисти × глубина — к высотам и наносам.
## 24.11: три части — подготовка (сбор области, главный поток), расчёт (_erode_compute — можно в рабочем потоке, только
## копии данных), применение (к тайлам, главный поток). Мазок кладёт отпечатки по всему пути мыши в очередь (_eq),
## erode_pump считает их по одному в рабочем потоке — курсор не ждёт расчёта (видео пользователя 24.11: кольцо кисти
## отставало от мыши и прыгало, пропуская путь). _dab_erode — то же сразу (dab, тесты).
## T2 (19.12): задание эрозии (TerraErosionJob, terra_erosion.gd) переносится в T3 — до него скрипт может отсутствовать.
static func _erosion_job() -> Script:
	const P := "res://addons/terra/core/terra_erosion.gd"
	return load(P) if ResourceLoader.exists(P) else null


func _dab_erode(x: float, z: float) -> int:
	var job := _erode_prepare(x, z)
	if job.is_empty():
		return 0
	_erode_compute(job)
	return _erode_apply(job)


func _erode_prepare(x: float, z: float) -> Dictionary:
	if _erosion_job() == null or not _erosion_job().available():
		push_warning("TerraBrush: эрозия кистью вернётся с этапом T3 (terra_erosion.gd)")
		return {}
	var t0 := Time.get_ticks_usec()
	var core := TerraNative.core()
	var sp := world.spacing_at(level)
	# каналы: область шире — вода собирается и выше по склону; осыпи — рядом
	var half := radius * (2.5 if op == Op.ERODE else (2.0 if op == Op.ERODE_RIDGE else (3.0 if op == Op.RIVER else 1.6)))
	var dr := Rect2(x - radius, z - radius, 2.0 * radius, 2.0 * radius)
	_stroke_rect = dr if _stroke_rect.size == Vector2.ZERO else _stroke_rect.merge(dr)
	_stroke_pts.append(Vector2(x, z))
	var rgx0 := floori((x - half) / sp)
	var rgz0 := floori((z - half) / sp)
	var w := clampi(int(ceil(2.0 * half / sp)) + 1, 8, 2048)
	var m := world.n - 1
	var tiles := []
	var arrays := []
	var coords := PackedInt64Array()
	for tz in range(floori(float(rgz0) / m), floori(float(rgz0 + w - 1) / m) + 1):
		for tx in range(floori(float(rgx0) / m), floori(float(rgx0 + w - 1) / m) + 1):
			var t := world.editable_tile(level, tx, tz)
			var k := t.key()
			if not _before.has(k):
				_before[k] = {"h": t.heights.duplicate(), "s": t.sediment.duplicate()}
			tiles.append(t)
			arrays.append(t.heights)
			coords.append(tx)
			coords.append(tz)
	var before: PackedFloat32Array = core.call("region_gather", arrays, coords, world.n, rgx0, rgz0, w, w)
	# считаем на сетке не больше ERODE_GRID² (крупная кисть — грубее шаг, отпечаток — десятки мс, а не секунды):
	# уменьшить → эрозия → увеличить обе карты (разность увеличенных = увеличенная разность)
	var wc := mini(w, ERODE_GRID if op != Op.ERODE_RIDGE else RIDGE_GRID)
	var cell := sp * float(w - 1) / float(wc - 1)
	return {"t0": t0, "x": x, "z": z, "sp": sp, "rgx0": rgx0, "rgz0": rgz0, "w": w, "m": m, "tiles": tiles,
		"coords": coords, "before": before, "wc": wc, "cell": cell, "op": op, "strength": strength,
		"erode_params": erode_params.duplicate(true), "erode_depth": erode_depth, "river": _river_params(cell),
		"bp": PackedFloat64Array([op, x, z, radius, 1.0, hardness, sp, 0.0, 0.0, noise_freq, noise_seed, 0, 0.0, 0.0, 0]
			+ _tail()), "radius": radius}


## Расчёт отпечатка по подготовленной области: только job (копии) и чистые функции ядра — годится для рабочего потока.
static func _erode_compute(job: Dictionary) -> void:
	var tc := Time.get_ticks_usec()
	var core := TerraNative.core()
	var before: PackedFloat32Array = job["before"]
	var w: int = job["w"]
	var wc: int = job["wc"]
	var cell: float = job["cell"]
	var jop: int = job["op"]
	var st: float = job["strength"]
	var ep: Dictionary = job["erode_params"]
	var ed: float = job["erode_depth"]
	var src := before if wc == w else _resample(before, w, wc)
	var res: PackedFloat32Array
	if jop == Op.ERODE:
		# явные русла по стоку (stream power): врезание по водосбору и уклону, наносы — на выполаживании;
		# порог водосбора — от размера участка (малая кисть тоже режет)
		# 24.11: «русла не рисуются» — на ровном склоне сток MFD набирает не больше длины склона × клетку (≈ wc клеток),
		# а порог был 0,03·wc² клеток (при wc 100 — 150 м² против ~100): врез 0,00 м (проверка terra::carve_channels на
		# склоне 100×100, уклон 0,1). Порог — четверть длины участка (наше допущение), и шероховатость ±0,05 клетки, чтобы
		# сток собирался в струи (на идеальной плоскости он течёт листом); разность считается от шероховатого — сама
		# шероховатость в рельеф не попадает. Проверка: врез 0,00 → 0,18 м на отпечаток.
		var cp := {"cell": cell, "iters": 4 + int(4.0 * clampf(st, 0.0, 20.0)), "k": 0.01 * ed,
			"a0": maxf(0.25 * wc, 6.0) * cell * cell, "widen": 0.35}
		cp.merge(ep, true)
		var rng := RandomNumberGenerator.new()
		rng.seed = hash(Vector2i(int(job["x"]), int(job["z"])))
		var rough := src.duplicate()
		for i in rough.size():
			rough[i] += rng.randf_range(-0.05, 0.05) * cell
		var carved: PackedFloat32Array = core.call("carve_channels", rough, wc, wc, cp)
		res = src.duplicate()
		for i in res.size():
			res[i] += carved[i] - rough[i]
	elif jop == Op.ERODE_RIDGE:
		var rp := {"cell": cell, "iters": mini(4 + int(clampf(st, 0.0, 20.0)), 16),
			"uplift": 0.02 * ed, "k_ridge": 0.25 * ed, "k_valley": 0.025 * ed,
			"a0": clampf(0.03 * wc * wc, 6.0, 150.0) * cell * cell, "r0": 0.45,
			"ridge_w": maxf(3.0 * cell, float(job["radius"]) * 0.15)}
		rp.merge(ep, true)
		res = core.call("ridge_sculpt", src, wc, wc, rp)
	elif jop == Op.RIVER:
		res = (core.call("river_carve", src, wc, wc, job["river"]) as Dictionary).get("heights", src)
	else:
		var e = ClassDB.instantiate(&"TerraErosion")
		var p: Dictionary = _erosion_job().default_params()
		p["cell"] = cell
		p.merge({"rain": 0.0, "thermal_every": 1, "thermal_rate": 0.5, "talus_deg": 30.0}, true)
		p.merge(ep, true)
		e.call("setup", src, wc, wc, p)
		e.call("run", 8 + int(12.0 * clampf(st, 0.0, 20.0)), 0)
		res = e.call("get_heights")
	var b0 := before
	var after := res
	if wc != w:
		b0 = _resample(src, wc, w)
		after = _resample(res, wc, w)
	job["d"] = core.call("brush_delta", b0, after, w, w, job["rgx0"], job["rgz0"], job["bp"],
		ed if jop == Op.ERODE_SCREE else 1.0)
	job["compute_us"] = Time.get_ticks_usec() - tc


func _erode_apply(job: Dictionary) -> int:
	var core := TerraNative.core()
	var d: PackedFloat32Array = job.get("d", PackedFloat32Array())
	var w: int = job["w"]
	if d.size() != w * w:
		return 0
	var m: int = job["m"]
	var rgx0: int = job["rgx0"]
	var rgz0: int = job["rgz0"]
	var tiles: Array = job["tiles"]
	var coords: PackedInt64Array = job["coords"]
	last_erode_delta = 0.0
	for i in range(0, d.size(), maxi(1, d.size() / 4096)):
		last_erode_delta = maxf(last_erode_delta, absf(d[i]))
	var parents := []
	for i in tiles.size():
		var t: TerraTile = tiles[i]
		var tx: int = coords[i * 2]
		var tz: int = coords[i * 2 + 1]
		t.heights = core.call("region_add", t.heights, world.n, tx * m, tz * m, 1, d, w, w, rgx0, rgz0)
		t.sediment = core.call("region_add", t.sediment, world.n, tx * m, tz * m, 1, d, w, w, rgx0, rgz0)
		_touched[t.key()] = true
		world.mark_dirty(t)
		parents.append(t.coord)
	# предки (грубые уровни, дальние LOD) — не чаще 4 раз в секунду и в конце мазка: отпечаток дешевле вдвое
	for c in parents:
		_erode_parents[c] = true
	if Time.get_ticks_msec() - _erode_flush_t > 250:
		_flush_erode_parents()
	last_erode_ms = float(job.get("compute_us", 0)) / 1000.0
	last_dab_us = int(job.get("compute_us", 0))
	last_dab_tiles = tiles.size()
	return w * w


# ---------------- 24.11: река по пути мыши ----------------
## Пользователь: «реки рисовать, где надо, а не где может быть». Русло — вдоль пути мыши (весь мазок — одна река):
## исток — более высокий конец пути, дно — рельеф по оси минус глубина, вниз по течению не выше (река в гору не течёт:
## через бугор — врезается каньоном); поперёк — плоское дно 0,45 радиуса от оси, откос до рельефа у радиуса.
## Глубина — 2 м × «Глубина ×» (erode_depth). Во время мазка русло перестраивается целиком раз в RP_UPDATE_MS (тайлы —
## из снимка «до», затем врезка: вид сразу, путь целиком); в конце мазка — окончательно. C++ terracore 0.55 river_path.

const RP_UPDATE_MS := 150
var _rp := PackedVector2Array()           ## путь мыши (мировые x, z)
var _rp_t := 0
var last_rp_ms := 0.0


func _river_path_dab(x: float, z: float) -> int:
	var p := Vector2(x, z)
	var sp := world.spacing_at(level)
	if not _rp.is_empty() and _rp[_rp.size() - 1].distance_to(p) < maxf(sp, radius * 0.1):
		return 0
	_rp.append(p)
	_stroke_pts.append(p)
	var dr := Rect2(x - radius, z - radius, 2.0 * radius, 2.0 * radius)
	_stroke_rect = dr if _stroke_rect.size == Vector2.ZERO else _stroke_rect.merge(dr)
	_rp_dirty = true
	river_path_pump()
	return 1


static func _chaikin(p: PackedVector2Array, passes: int) -> PackedVector2Array:
	var c := p
	for _k in passes:
		if c.size() < 3:
			return c
		var o := PackedVector2Array([c[0]])
		for i in c.size() - 1:
			var a := c[i]
			var b := c[i + 1]
			o.append(a.lerp(b, 0.25))
			o.append(a.lerp(b, 0.75))
		o.append(c[c.size() - 1])
		c = o
	return c


## 24.11 (вечер): русло считается в рабочем потоке. Было — всё в главном (до 158 мс за перестройку на длинном пути,
## сводки мазков 24.11). Главный поток: путь, высоты по оси (из снимка «до»), список тайлов; рабочий: врезка каждого
## тайла по его снимку «до» (terracore river_path + region_add); главный: готовые высоты — в тайлы, и только в те, где
## они изменились (тайлы у начала длинной реки не перезаливаются и не будят воксельные куски).
var _rp_task := -1
var _rp_job := {}
var _rp_dirty := false


func river_path_busy() -> bool:
	return _rp_task >= 0 or (_rp_dirty and _rp.size() >= 2)


## Звать каждый кадр во время мазка: готовое — применить, путь изменился — следующий расчёт.
func river_path_pump() -> void:
	if _rp_task >= 0:
		if not WorkerThreadPool.is_task_completed(_rp_task):
			return
		_rp_finish()
	if _rp_dirty and _rp.size() >= 2 and Time.get_ticks_msec() - _rp_t >= RP_UPDATE_MS:
		_rp_start()


## Досчитать русло сейчас по всему пути (конец мазка, тесты).
func river_path_update() -> void:
	_rp_finish()
	if _rp_dirty or _touched.is_empty():
		if _rp_start():
			_rp_finish()


## Высота рельефа «до мазка»: тайл уже тронут — из снимка, иначе — как есть.
func _rp_ground(x: float, z: float) -> float:
	var c := world.tile_coord(level, x, z)
	var b = _before.get(TerraWorld.make_key(level, c.x, c.y))
	var n := world.n
	if b is PackedFloat32Array and (b as PackedFloat32Array).size() == n * n:
		var a: PackedFloat32Array = b
		var m := n - 1
		var sp := world.spacing_at(level)
		var ts := world.tile_size(level)
		var u := clampf((x - float(c.x) * ts) / sp, 0.0, m)       # как TerraTile.sample
		var v := clampf((z - float(c.y) * ts) / sp, 0.0, m)
		var i := mini(int(u), m - 1)
		var j := mini(int(v), m - 1)
		var k := j * n + i
		var h := lerpf(lerpf(a[k], a[k + 1], u - i), lerpf(a[k + n], a[k + n + 1], u - i), v - j)
		if not is_nan(h):
			return h
	return world.height_at(x, z, level, -1, true)


func _rp_start() -> bool:
	_rp_t = Time.get_ticks_msec()
	_rp_dirty = false
	var core := TerraNative.core()
	if core == null or not core.has_method("river_path") or _rp.size() < 2 or world == null:
		if core != null and not core.has_method("river_path"):
			push_error("TerraBrush: река по пути — нужна библиотека terracore 0.55+")
		return false
	var t0 := Time.get_ticks_usec()
	var sp := world.spacing_at(level)
	var depth := maxf(2.0 * erode_depth, 0.2)
	var half_top := maxf(radius, 2.0 * sp)
	var half_bed := half_top * 0.45
	var bank := depth / maxf(half_top - half_bed, sp)
	# откос продолжается до рельефа: в каньоне (дно глубже рельефа больше depth) — дальше радиуса
	var reach := minf(half_top * 3.0 + 10.0, half_top + 30.0 / maxf(bank, 0.05))
	# путь с шагом клетки, рельеф по оси. Точки мыши — ломаная, на каждой точке резкий угол русла (видео 24.11) —
	# сглаживание срезкой углов Чайкина (G. Chaikin, «An algorithm for high speed curve generation», 1974:
	# каждый отрезок PQ → точки 3/4·P + 1/4·Q и 1/4·P + 3/4·Q; концы остаются), 3 прохода
	var sm := _chaikin(_rp, 3)
	var pts := PackedVector2Array([sm[0]])
	for i in range(1, sm.size()):
		var a := sm[i - 1]
		var b := sm[i]
		var nseg := maxi(1, int(ceil(a.distance_to(b) / sp)))
		for q in range(1, nseg + 1):
			pts.append(a.lerp(b, float(q) / nseg))
	var g := PackedFloat32Array()
	g.resize(pts.size())
	var last := NAN
	for i in pts.size():
		var h := _rp_ground(pts[i].x, pts[i].y)
		if is_nan(h):
			h = last if not is_nan(last) else 0.0
		g[i] = h
		last = h
	# исток — выше: средняя высота первой и последней десятой пути
	var nq := maxi(1, pts.size() / 10)
	var h0 := 0.0
	var h1 := 0.0
	for i in nq:
		h0 += g[i]
		h1 += g[pts.size() - 1 - i]
	if h1 > h0:
		pts.reverse()
		g.reverse()
	var bed := PackedFloat32Array()
	bed.resize(pts.size())
	var prev := INF
	for i in pts.size():
		var v := g[i] - depth
		if i > 0:
			v = minf(v, prev - 0.0005 * sp)     # вниз по течению — не выше (уклон дна не меньше 0,05 %)
		bed[i] = v
		prev = v
	var t_path := Time.get_ticks_usec()
	# тайлы в рамке пути ± reach, до которых русло дотягивается (точка пути ближе reach к тайлу)
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for p in pts:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	var ts := world.tile_size(level)
	var n := world.n
	var m := n - 1
	var stride := maxi(1, int(reach / (2.0 * sp)))
	var tiles := []
	for tz in range(floori((lo.y - reach) / ts), floori((hi.y + reach) / ts) + 1):
		for tx in range(floori((lo.x - reach) / ts), floori((hi.x + reach) / ts) + 1):
			var rect := Rect2(tx * ts, tz * ts, ts, ts).grow(reach * 1.5 + sp)
			var hit := rect.has_point(pts[pts.size() - 1])
			var i := 0
			while not hit and i < pts.size():
				hit = rect.has_point(pts[i])
				i += stride
			if not hit:
				continue
			var t := world.editable_tile(level, tx, tz)
			var k := t.key()
			if not _before.has(k):
				_before[k] = t.heights.duplicate()
			tiles.append([tx, tz, k, _before[k]])
	# 24.11 (20:20): в ядро — путь с шагом четверти дна, не клетки. terracore river_path на каждый отрезок обходит
	# окно (2·reach)² клеток: при радиусе 30 м reach — 100 м, отрезков — по клетке пути → расчёт до 524 мс (сводка
	# мазка). Дно между точками — линейно (оно монотонно: ошибка не больше перепада на шаге), ось — хорда
	# сглаженной кривой (шаг ≤ 0,22 R).
	var kdec := maxi(1, int(half_bed * 0.5 / sp))
	var jp := pts
	var jb := bed
	if kdec > 1:
		jp = PackedVector2Array()
		jb = PackedFloat32Array()
		for i in range(0, pts.size(), kdec):
			jp.append(pts[i])
			jb.append(bed[i])
		if (pts.size() - 1) % kdec != 0:
			jp.append(pts[pts.size() - 1])
			jb.append(bed[pts.size() - 1])
	var job := {"pts": jp, "bed": jb, "sp": sp, "n": n, "tiles": tiles, "out": {},
		"prm": {"cell": sp, "half_bed": half_bed, "bank_slope": bank, "reach": reach}}
	_rp_job = job
	_rp_task = WorkerThreadPool.add_task(func(): _rp_compute(job), false, "terra river path")
	last_dab_us = Time.get_ticks_usec() - t0
	_stat_dab(last_dab_us)
	if last_dab_us > 50000:
		print("Terra: река — подготовка %.0f мс: путь и высоты %.0f мс (точек %d), тайлы %.0f мс (%d шт.)" % [last_dab_us / 1000.0,
			(t_path - t0) / 1000.0, pts.size(), (Time.get_ticks_usec() - t_path) / 1000.0, tiles.size()])
	return true


## Рабочий поток: только job (снимки «до» не меняются) и чистые функции ядра.
static func _rp_compute(job: Dictionary) -> void:
	var tc := Time.get_ticks_usec()
	var core := TerraNative.core()
	var pts: PackedVector2Array = job["pts"]
	var bed: PackedFloat32Array = job["bed"]
	var sp: float = job["sp"]
	var n: int = job["n"]
	var m := n - 1
	var out: Dictionary = job["out"]
	for e in job["tiles"]:
		var tx: int = e[0]
		var tz: int = e[1]
		var before: PackedFloat32Array = e[3]
		var loc := PackedFloat32Array()
		loc.resize(pts.size() * 3)
		for i in pts.size():
			loc[i * 3] = pts[i].x / sp - tx * m
			loc[i * 3 + 1] = pts[i].y / sp - tz * m
			loc[i * 3 + 2] = bed[i]
		var d: PackedFloat32Array = core.call("river_path", before, n, n, loc, job["prm"])
		if d.size() != n * n:
			continue
		out[e[2]] = core.call("region_add", before, n, tx * m, tz * m, 1, d, n, n, tx * m, tz * m)
	job["compute_us"] = Time.get_ticks_usec() - tc


## Дождаться расчёта и применить: высоты — в тайлы, где изменились; тайл, до которого русло больше не достаёт, —
## к снимку «до».
func _rp_finish() -> void:
	if _rp_task < 0:
		return
	WorkerThreadPool.wait_for_task_completion(_rp_task)
	_rp_task = -1
	var job := _rp_job
	_rp_job = {}
	if world == null:
		return
	var ta := Time.get_ticks_usec()
	var out: Dictionary = job["out"]
	var seen := {}
	var parents := []
	for e in job["tiles"]:
		var k: int = e[2]
		seen[k] = true
		if not out.has(k):
			continue
		var t := world.editable_tile(level, e[0], e[1])
		_touched[k] = true
		if t.heights == out[k]:
			continue
		t.heights = out[k]
		world.mark_dirty(t)
		parents.append(t.coord)
	for k in _touched:
		if seen.has(k) or not (_before.get(k) is PackedFloat32Array):
			continue
		var t := world.cached_by_key(k)
		if t != null and t.heights != _before[k]:
			t.heights = (_before[k] as PackedFloat32Array).duplicate()
			world.mark_dirty(t)
			parents.append(t.coord)
	for c in parents:
		_erode_parents[c] = true
	if Time.get_ticks_msec() - _erode_flush_t > 250:
		_flush_erode_parents()
	last_rp_ms = float(job.get("compute_us", 0)) / 1000.0
	last_dab_tiles = parents.size()
	if not stroke_stats.is_empty():
		var am := (Time.get_ticks_usec() - ta) / 1000.0
		stroke_stats["apply_ms"] += am
		stroke_stats["apply_max"] = maxf(stroke_stats["apply_max"], am)
		stroke_stats["comp_ms"] += last_rp_ms
		stroke_stats["comp_max"] = maxf(stroke_stats["comp_max"], last_rp_ms)


# ---------------- 24.11: очередь отпечатков эрозии ----------------

var _eq := PackedVector2Array()          ## центры отпечатков, ждущие расчёта (весь путь мыши)
var _etask := -1
var _ejob := {}


## Отпечаток эрозии — в очередь (расчёт — erode_pump, в рабочем потоке).
func erode_enqueue(x: float, z: float) -> void:
	_eq.append(Vector2(x, z))
	erode_pump()


func erode_busy() -> bool:
	return _etask >= 0 or not _eq.is_empty()


func erode_queue_size() -> int:
	return _eq.size() + (1 if _etask >= 0 else 0)


## Готовый расчёт — применить; очередь не пуста — следующий в рабочий поток. Звать каждый кадр.
func erode_pump() -> void:
	if _etask >= 0:
		if not WorkerThreadPool.is_task_completed(_etask):
			return
		_erode_finish()
	if _eq.is_empty() or world == null:
		return
	if not stroke_stats.is_empty():
		stroke_stats["q_max"] = maxi(stroke_stats["q_max"], _eq.size())
	var p := _eq[0]
	_eq.remove_at(0)
	var tp := Time.get_ticks_usec()
	var job := _erode_prepare(p.x, p.y)
	if not stroke_stats.is_empty():
		stroke_stats["prep_ms"] += (Time.get_ticks_usec() - tp) / 1000.0
		stroke_stats["dabs"] += 1
	if job.is_empty():
		return
	_ejob = job
	_etask = WorkerThreadPool.add_task(func(): _erode_compute(job), false, "terra erode dab")


## Дождаться текущего расчёта (номер задачи после ожидания недействителен — сразу -1) и применить.
## 24.11: раньше erode_drain ждал задачу, а erode_pump затем спрашивал is_task_completed по тому же номеру —
## «Invalid Task ID» в цикле до 10000 раз, редактор падал (журнал editor_log 24.11).
func _erode_finish() -> void:
	if _etask < 0:
		return
	WorkerThreadPool.wait_for_task_completion(_etask)
	_etask = -1
	var ta := Time.get_ticks_usec()
	_erode_apply(_ejob)
	if not stroke_stats.is_empty():
		var am := (Time.get_ticks_usec() - ta) / 1000.0
		var cm := float(_ejob.get("compute_us", 0)) / 1000.0
		stroke_stats["apply_ms"] += am
		stroke_stats["apply_max"] = maxf(stroke_stats["apply_max"], am)
		stroke_stats["comp_ms"] += cm
		stroke_stats["comp_max"] = maxf(stroke_stats["comp_max"], cm)
	_ejob = {}


## Досчитать очередь сейчас (конец мазка без ожидания, новый мазок поверх недосчитанного).
func erode_drain() -> void:
	var guard := 0
	while erode_busy() and guard < 10000:
		guard += 1
		_erode_finish()
		erode_pump()


## Параметры C++ river_carve под кисть: водосбор и ширина — от радиуса (область отпечатка 6R × 6R: у края области
## река шириной около R/2), глубина × erode_depth; erode_params перекрывают.
func _river_params(cell: float) -> Dictionary:
	var rp := {"cell": cell, "a_river": 1.5 * radius * radius, "kw": 0.085, "w_min": maxf(2.0 * cell, 1.0),
		"w_max": maxf(radius * 0.8, 3.0), "kd": 0.45 * erode_depth, "d0": 0.5 * erode_depth, "bank": 1.5, "flat": 0.6}
	rp.merge(erode_params, true)
	return rp


## F5: осевые линии рек в области мира rect (по текущему рельефу): [{pts: PackedVector3Array (x, дно, z),
## w: PackedFloat32Array (ширина, м), a: PackedFloat32Array (водосбор)}]; heights / rgx0 / rgz0 / cell — для выборок.
func river_lines(rect: Rect2, grid := 256) -> Dictionary:
	var core := TerraNative.core()
	if core == null or not core.has_method("river_carve"):
		return {}
	var sp := world.spacing_at(level)
	var rgx0 := floori(rect.position.x / sp)
	var rgz0 := floori(rect.position.y / sp)
	var w := clampi(int(ceil(maxf(rect.size.x, rect.size.y) / sp)) + 1, 8, 4096)
	var m := world.n - 1
	var arrays := []
	var coords := PackedInt64Array()
	for tz in range(floori(float(rgz0) / m), floori(float(rgz0 + w - 1) / m) + 1):
		for tx in range(floori(float(rgx0) / m), floori(float(rgx0 + w - 1) / m) + 1):
			var t := world.editable_tile(level, tx, tz)
			arrays.append(t.heights)
			coords.append(tx)
			coords.append(tz)
	var hs: PackedFloat32Array = core.call("region_gather", arrays, coords, world.n, rgx0, rgz0, w, w)
	var wc := mini(w, grid)
	var cell := sp * float(w - 1) / float(wc - 1)
	var src := hs if wc == w else _resample(hs, w, wc)
	var r: Dictionary = core.call("river_carve", src, wc, wc, _river_params(cell))
	var la: PackedFloat32Array = r.get("lines", PackedFloat32Array())
	var lines := []
	var i := 0
	var x0 := rgx0 * sp
	var z0 := rgz0 * sp
	while i < la.size():
		var n := int(la[i])
		i += 1
		var pts := PackedVector3Array()
		var ws := PackedFloat32Array()
		var aa := PackedFloat32Array()
		for k in n:
			var cx := la[i]
			var cz := la[i + 1]
			# дно — по текущему рельефу (река уже прорезана мазком), не по пересчёту
			pts.append(Vector3(x0 + cx * cell, _sample(src, wc, cx, cz), z0 + cz * cell))
			ws.append(la[i + 3])
			aa.append(la[i + 4])
			i += 5
		lines.append({"pts": pts, "w": ws, "a": aa})
	return {"lines": lines, "heights": src, "n": wc, "x0": x0, "z0": z0, "cell": cell}


static func _sample(a: PackedFloat32Array, n: int, x: float, z: float) -> float:
	x = clampf(x, 0.0, n - 1.001)
	z = clampf(z, 0.0, n - 1.001)
	var i := int(x)
	var j := int(z)
	var fx := x - i
	var fz := z - j
	var k := j * n + i
	return lerpf(lerpf(a[k], a[k + 1], fx), lerpf(a[k + n], a[k + n + 1], fx), fz)


## F5: воксельные подмывы по руслам (мировые x, z; y — высота): подмытый внешний берег на изгибе (capsule вдоль
## берега у воды, свод — дерн берега), ниши под крутыми (> 40°) стенками каньона выше 3 м — через ~3 ширины, поочерёдно;
## у водопада — котёл под уступом (sphere) и ниша под кромкой (capsule). Водопад — участок, где дно круче
## max(0.45, 3 × уклона выше по течению) с перепадом > 1.2 м (склоновые ручьи, крутые целиком, — не водопады).
## near / near_r — только у пути мазка. Не больше max_n штук: водопады, затем самые крупные подмывы. [{kind: "undercut" | "pool" | "lip", a, b, r}].
func features_from_lines(rl: Dictionary, max_n := 24, near := PackedVector2Array(), near_r := 0.0) -> Array:
	var out := []
	if rl.is_empty():
		return out
	var hs: PackedFloat32Array = rl["heights"]
	var n: int = rl["n"]
	var cell: float = rl["cell"]
	var x0: float = rl["x0"]
	var z0: float = rl["z0"]
	var hat := func(p: Vector2) -> float:
		return _sample(hs, n, (p.x - x0) / cell, (p.y - z0) / cell)
	var in_stroke := func(p: Vector2) -> bool:
		if near.is_empty():
			return true
		for q in near:
			if q.distance_squared_to(p) <= near_r * near_r:
				return true
		return false
	for L in rl["lines"]:
		var pts: PackedVector3Array = L["pts"]
		var ws: PackedFloat32Array = L["w"]
		var np := pts.size()
		if np < 5:
			continue
		# уклоны отрезков и типичный (медиана)
		var sl := PackedFloat32Array()
		sl.resize(np - 1)
		for q in np - 1:
			var dl := maxf(0.01, Vector2(pts[q + 1].x - pts[q].x, pts[q + 1].z - pts[q].z).length())
			sl[q] = (pts[q].y - pts[q + 1].y) / dl
		var skip := {}
		# водопады: порог — от уклона выше по течению (медиана ~12 отрезков)
		var q := 0
		while q < np - 1:
			var win := sl.slice(maxi(0, q - 12), maxi(1, q))
			win.sort()
			var steep := maxf(0.45, 3.0 * maxf(0.0, win[win.size() / 2]))
			if q < 3 or sl[q] <= steep:
				q += 1
				continue
			var j := q
			while j < np - 1 and sl[j] > steep:
				j += 1
			var drop := pts[q].y - pts[j].y
			if drop > 1.2 and in_stroke.call(Vector2(pts[j].x, pts[j].z)):
				var base := pts[j]
				var up := Vector3(pts[q].x - base.x, 0.0, pts[q].z - base.z)
				if up.length() < 1e-3 and q > 0:
					up = Vector3(pts[q - 1].x - base.x, 0.0, pts[q - 1].z - base.z)
				up = up.normalized() if up.length() > 1e-3 else Vector3.RIGHT
				var hw := ws[j] * 0.5
				var r := clampf(0.4 * drop, 0.8, minf(3.0, hw * 1.5 + 0.5))
				out.append({"kind": "pool", "a": base + Vector3(0, r * 0.25, 0) + up * r * 0.3, "b": Vector3.INF, "r": r,
					"size": drop * 2.0})
				var rl2 := clampf(0.3 * drop, 0.6, 2.0)
				var c := base + up * (r * 0.6 + rl2 * 0.5) + Vector3(0, rl2 * 0.9, 0)
				var ax := Vector3(-up.z, 0.0, up.x) * maxf(hw * 0.8, rl2)
				out.append({"kind": "lip", "a": c - ax, "b": c + ax, "r": rl2, "size": drop * 1.5})
				for e in range(q - 3, j + 4):
					skip[e] = true
			q = j + 1
		# подмывы берегов
		var since_wall := 0.0
		var side := 1.0
		var i := 2
		while i < np - 2:
			var p := Vector2(pts[i].x, pts[i].z)
			var t0 := p - Vector2(pts[i - 2].x, pts[i - 2].z)
			var t1 := Vector2(pts[i + 2].x, pts[i + 2].z) - p
			since_wall += t1.length() * 0.5
			if skip.has(i) or t0.length() < 1e-4 or t1.length() < 1e-4 or not in_stroke.call(p):
				i += 1
				continue
			var tg := (t0 + t1).normalized()
			var nrm := Vector2(-tg.y, tg.x)
			var turn := t0.normalized().angle_to(t1.normalized())       # > 0 — влево
			var curv := absf(turn) / (0.5 * (t0.length() + t1.length()))  # 1/м
			var hw := ws[i] * 0.5
			var bed := pts[i].y
			# профили берегов по обе стороны (по рельефу — ширина прорезанного русла, а не оценка): высота над дном
			# через 0.5 м; H — высота берега, подножие (> 0.3 м) и бровка (≥ 0.9 H) — крутизна стенки
			var smax := maxf(3.0 * hw, 12.0)
			var prof := [_bank_profile(hat, p, nrm, bed, smax), _bank_profile(hat, p, -nrm, bed, smax)]
			var outer := -signf(turn) if absf(turn) > 1e-3 else side   # внешний берег — против поворота
			var kind := ""
			var pi := 0 if outer > 0 else 1
			if curv * hw > 0.08 and prof[pi]["h"] > 1.0:
				kind = "undercut"
			elif since_wall > 3.0 * ws[i] and minf(prof[0]["h"], prof[1]["h"]) > 3.0:
				pi = 0 if side > 0 else 1
				if prof[pi]["wall"] > 0.84:
					kind = "undercut"
					outer = side
				side = -side
			if kind == "":
				i += 1
				continue
			# высота берега у воды (до 3 м от подножия, не весь склон долины); свод над нишей ≥ 0.4 м: центр — там,
			# где берег уже выше свода, к воде ниша открывается (нависающий край)
			var pr: PackedFloat32Array = prof[pi]["p"]
			var foot := maxf(0.5, _profile_reach(pr, 0.3))
			var hb := 0.0
			for k in mini(pr.size(), int((foot + 3.0) / 0.5)):
				hb = maxf(hb, pr[k])
			if hb < 1.0:
				i += 1
				continue
			var r := clampf((hb - 0.4) / 1.6, 0.4, 2.0)
			var sc := _profile_reach(pr, 1.6 * r + 0.4)
			if sc < 0.0:
				i += 1
				continue
			since_wall = 0.0
			var c := Vector3(p.x, bed + r * 0.6, p.y) + Vector3(nrm.x, 0.0, nrm.y) * outer * sc
			var half := Vector3(tg.x, 0.0, tg.y) * maxf(r * 1.2, hw * 0.6)
			# свод и у концов ниши (берег вдоль реки не ровный): иначе короче, до двух раз
			var roof := c.y + r + 0.3
			for k in 3:
				var ea := c - half
				var eb := c + half
				if hat.call(Vector2(ea.x, ea.z)) >= roof and hat.call(Vector2(eb.x, eb.z)) >= roof:
					break
				half *= 0.5
			out.append({"kind": "undercut", "a": c - half, "b": c + half, "r": r, "size": r * hb})
			# следующий — не ближе длины ниши и полуширины реки
			var gone := 0.0
			var need := 2.0 * half.length() + hw
			while i < np - 3 and gone < need:
				gone += Vector2(pts[i + 1].x - pts[i].x, pts[i + 1].z - pts[i].z).length()
				i += 1
			i += 1
	# водопады (редки) — первыми, затем подмывы по размеру
	out.sort_custom(func(a, b):
		var wa: bool = a["kind"] != "undercut"
		var wb: bool = b["kind"] != "undercut"
		return wa and not wb or (wa == wb and a["size"] > b["size"]))
	if out.size() > max_n:
		out.resize(max_n)
	return out


## Профиль берега от точки p (мировые x, z) по направлению dir: высоты над дном через 0.5 м до smax;
## {p: профиль, h: высота берега, wall: уклон стенки от подножия (> 0.3 м) до бровки (0.9 h)}.
static func _bank_profile(hat: Callable, p: Vector2, dir: Vector2, bed: float, smax: float) -> Dictionary:
	var pr := PackedFloat32Array()
	var hmax := 0.0
	var s := 0.5
	while s <= smax:
		var v: float = hat.call(p + dir * s) - bed
		pr.append(v)
		hmax = maxf(hmax, v)
		s += 0.5
	var foot := _profile_reach(pr, 0.3)
	var top := _profile_reach(pr, 0.9 * hmax)
	var wall := 0.0
	if foot >= 0.0 and top > foot:
		wall = (0.9 * hmax - 0.3) / (top - foot)
	elif foot >= 0.0:
		wall = 10.0
	return {"p": pr, "h": hmax, "wall": wall}


## Расстояние (м) до первой точки профиля не ниже v; −1 — нет.
static func _profile_reach(pr: PackedFloat32Array, v: float) -> float:
	for k in pr.size():
		if pr[k] >= v:
			return 0.5 * (k + 1)
	return -1.0


## Подмывы по руслам в области мира rect (без правки рельефа).
func river_features_in(rect: Rect2, max_n := 24, near := PackedVector2Array(), near_r := 0.0) -> Array:
	return features_from_lines(river_lines(rect), max_n, near, near_r)


## Квадратная карта w×w → n×n (билинейно, через Image — быстро).
static func _resample(a: PackedFloat32Array, w: int, n: int) -> PackedFloat32Array:
	var img := Image.create_from_data(w, w, false, Image.FORMAT_RF, a.to_byte_array())
	img.resize(n, n, Image.INTERPOLATE_BILINEAR)
	return img.get_data().to_float32_array()


## Конец мазка: {"before": {ключ: высоты}, "after": {ключ: высоты}} только для изменённых тайлов.
func _flush_erode_parents() -> void:
	_erode_flush_t = Time.get_ticks_msec()
	if _erode_parents.is_empty():
		return
	world.update_parents(level, _erode_parents.keys())
	_erode_parents.clear()


func end_stroke() -> Dictionary:
	erode_drain()                     # обычно уже пусто: плагин ждёт очередь (erode_busy) перед концом мазка
	var te0 := Time.get_ticks_usec()
	if op == Op.RIVER_PATH and _rp.size() >= 2:
		river_path_update()           # окончательно — по всему пути
	_active = false
	var te1 := Time.get_ticks_usec()
	_flush_erode_parents()
	var te2 := Time.get_ticks_usec()
	river_features = []
	if (op == Op.RIVER or op == Op.RIVER_PATH) and river_voxels and not _touched.is_empty() and _stroke_rect.size != Vector2.ZERO:
		river_features = river_features_in(_stroke_rect.grow(radius), 24, _stroke_pts, radius)
	var te3 := Time.get_ticks_usec()
	if te3 - te0 > 50000:
		print("Terra: конец мазка — русло %.0f мс, предки (грубые уровни) %.0f мс, подмывы (поиск) %.0f мс; тайлов %d, радиус %.0f м" % [
			(te1 - te0) / 1000.0, (te2 - te1) / 1000.0, (te3 - te2) / 1000.0, _touched.size(), radius])
	_stroke_rect = Rect2()
	_stroke_pts = PackedVector2Array()
	var before := {}
	var after := {}
	for k in _touched:
		before[k] = _before[k]
		var t := world.cached_by_key(k)
		if is_erode():
			after[k] = {"h": t.heights.duplicate(), "s": t.sediment.duplicate()} if t != null else {"h": PackedFloat32Array()}
		elif is_hint():
			after[k] = t.hints.duplicate() if t != null else PackedByteArray()
		elif is_paint():
			after[k] = t.control.duplicate() if t != null else PackedInt32Array()
		else:
			after[k] = t.heights.duplicate() if t != null else PackedFloat32Array()
	_before.clear()
	_touched.clear()
	return {"before": before, "after": after}


## Применить снимок (отмена / повтор): высоты (PackedFloat32Array) или control (PackedInt32Array, TS6) тайлов +
## пересчёт предков.
static func apply_snapshot(p_world: TerraWorld, snap: Dictionary) -> void:
	var by_level := {}
	var heights := false
	for k in snap:
		if snap[k] is Dictionary or snap[k] is PackedFloat32Array:
			heights = true
	for k in snap:
		var lv := TerraWorld.key_level(k)
		var x := TerraWorld.key_x(k)
		var z := TerraWorld.key_z(k)
		var t := p_world.editable_tile(lv, x, z)
		if snap[k] is Dictionary:
			# TS4 (эрозия): высоты и наносы
			var dd: Dictionary = snap[k]
			t.heights = (dd["h"] as PackedFloat32Array).duplicate()
			t.sediment = (dd.get("s", PackedFloat32Array()) as PackedFloat32Array).duplicate()
			if dd.has("c"):
				t.control = (dd["c"] as PackedInt32Array).duplicate()
		elif snap[k] is PackedInt32Array:
			t.control = (snap[k] as PackedInt32Array).duplicate()
		elif snap[k] is PackedByteArray:
			t.hints = (snap[k] as PackedByteArray).duplicate()
		else:
			t.heights = (snap[k] as PackedFloat32Array).duplicate()
		p_world.mark_dirty(t, heights)
		if not by_level.has(lv):
			by_level[lv] = []
		by_level[lv].append(Vector2i(x, z))
	for lv in by_level:
		p_world.update_parents(lv, by_level[lv], heights)


## 24.11: падение при закрытии редактора (код -1073741819, «A Thread object is being destroyed without its completion»):
## объект освобождается, пока его фоновая задача ещё считает. Дождаться её.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		if _etask >= 0:
			WorkerThreadPool.wait_for_task_completion(_etask)
			_etask = -1
		if _rp_task >= 0:
			WorkerThreadPool.wait_for_task_completion(_rp_task)
			_rp_task = -1
