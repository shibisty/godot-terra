@tool
class_name TerraOceanDepth
extends RefCounted
## WT0: карта рельефа под морем вокруг камеры - замена карты острова Mariner (T1, IslandField / Ocean.land_tex).
## Квадрат N×N точек (N = 1025) с шагом texel м - уровень пирамиды мира TerraWorld с шагом отсчётов не мельче
## TARGET_TEXEL (у мира с шагом 1 м - уровень 3, 8 м: карта 8.2 км, как остров T1 - 10 м на 10 км). Точки карты
## совпадают с отсчётами тайлов этого уровня (начало кратно шагу) - высоты копируются без интерполяции.
## Текстура RGF как у острова (land_depth.gdshaderinc): r = h_i - высота рельефа над уровнем моря, м; g = w - вес
## (1 внутри, к краю карты плавно 0: за картой - глобальная глубина Ocean.depth, без ступеньки). Нет данных (NaN
## на уровне) - берётся уровень грубее; нигде нет - w = 0.
## Шейдеры моря и карты пены читают её через land_rect = (начало x, z, размер м, N) в локальных координатах сцены;
## здесь прямоугольник хранится в мировых (float64) - плавающее начало TerraOrigin не сдвигает карту.
## Сборка - в потоке (WorkerThreadPool): тайлы кэша мира берутся главным потоком заранее (снимок: правки кистью
## видны), недостающие грузит поток (TerraWorld.load_tile потокобезопасна).

const N := 1025
const TARGET_TEXEL := 8.0       ## м: желаемый шаг карты (уровень пирамиды - ближайший не мельче)
const EDGE := 0.06              ## доля стороны у края карты, где вес уходит к 0
const RECENTER := 0.22          ## доля стороны: камера ушла от центра дальше - карта строится заново
const FALLBACK_LEVELS := 4      ## на сколько уровней грубее искать данные, где их нет

var world: TerraWorld
var n := N
## WT9: желаемый шаг карты, м (дальняя карта дна SeaFloor - крупнее).
var target_texel := TARGET_TEXEL
var level := 0
var texel := 8.0
## Мировые координаты угла карты (float64), м; размер - (n - 1)·texel.
var x0 := 0.0
var z0 := 0.0
var sea_level_world := 0.0      ## уровень моря (мир, м), от которого посчитана r
var heights := PackedFloat32Array()   ## h_i, м над уровнем моря (n×n, строка - по x)
var weights := PackedFloat32Array()   ## w 0..1
var image: Image
var version := 0                ## растёт с каждой готовой картой
var build_ms := 0.0

var _task := -1
var _job: Dictionary = {}
var _mutex := Mutex.new()


func _init(p_world: TerraWorld = null, p_n := N) -> void:
	world = p_world
	n = p_n


func valid() -> bool:
	return image != null and heights.size() == n * n


func size_m() -> float:
	return float(n - 1) * texel


## Уровень пирамиды и шаг карты для мира: шаг отсчётов уровня не мельче target.
static func pick_level(w: TerraWorld, target := TARGET_TEXEL) -> int:
	var lv := 0
	while lv < w.levels - 1 and w.spacing_at(lv) * 1.5 < target:
		lv += 1
	return lv


## Угол карты для центра (cx, cz), м мира: кратен шагу texel·16 (сдвиги карты не дрожат на полтекселя).
static func corner_for(c: float, p_texel: float, p_n: int) -> float:
	var snap := p_texel * 16.0
	return snappedf(c - float(p_n - 1) * p_texel * 0.5, snap)


## Нужна ли новая карта для камеры в точке (cx, cz) мира.
func needs_rebuild(cx: float, cz: float, p_sea_world: float) -> bool:
	if world == null:
		return false
	if not valid():
		return true
	if absf(p_sea_world - sea_level_world) > 1e-3:
		return true
	var half := size_m() * 0.5
	return absf(cx - (x0 + half)) > size_m() * RECENTER or absf(cz - (z0 + half)) > size_m() * RECENTER


func busy() -> bool:
	return _task >= 0


## Начать сборку в потоке вокруг (cx, cz) мира; false - уже идёт или нет мира.
func start(cx: float, cz: float, p_sea_world: float) -> bool:
	if world == null or _task >= 0:
		return false
	_job = _prepare(cx, cz, p_sea_world)
	_task = WorkerThreadPool.add_task(_run_job, false, "TerraOceanDepth")
	return true


## Забрать готовую карту (главный поток); true - карта обновилась.
func poll() -> bool:
	if _task < 0 or not WorkerThreadPool.is_task_completed(_task):
		return false
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	_apply_job(_job)
	_job = {}
	return true


## Дождаться потока (выход из дерева, тесты).
func wait() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_apply_job(_job)
		_job = {}


## Собрать сразу (тесты, первая карта в редакторе без ожидания).
func build_now(cx: float, cz: float, p_sea_world: float) -> void:
	wait()
	var job := _prepare(cx, cz, p_sea_world)
	_build(job)
	_apply_job(job)


func _prepare(cx: float, cz: float, p_sea_world: float) -> Dictionary:
	var lv := pick_level(world, target_texel)
	var tx := world.spacing_at(lv)
	var ax := corner_for(cx, tx, n)
	var az := corner_for(cz, tx, n)
	# снимок кэша мира (главный поток): тайлы уровня и нескольких грубее, что лежат под картой
	var snap := {}
	var top := mini(lv + FALLBACK_LEVELS, world.levels - 1)
	var span := float(n - 1) * tx
	for l in range(lv, top + 1):
		var c0 := world.tile_coord(l, ax, az)
		var c1 := world.tile_coord(l, ax + span, az + span)
		for z in range(c0.y, c1.y + 1):
			for x in range(c0.x, c1.x + 1):
				var t := world.cached(l, x, z)
				if t != null:
					snap[TerraWorld.make_key(l, x, z)] = t
	return {"level": lv, "texel": tx, "x0": ax, "z0": az, "sea": p_sea_world, "snap": snap, "top": top,
		"t0": Time.get_ticks_usec()}


func _run_job() -> void:
	_build(_job)


## Поток: высоты карты из тайлов уровня (копия строк), дыры - с грубых уровней, вес у края.
func _build(job: Dictionary) -> void:
	var lv: int = job["level"]
	var tx: float = job["texel"]
	var ax: float = job["x0"]
	var az: float = job["z0"]
	var sea: float = job["sea"]
	var snap: Dictionary = job["snap"]
	var cache := {}
	var tn := world.n
	var m := tn - 1
	var hs := PackedFloat32Array()
	hs.resize(n * n)
	hs.fill(NAN)
	# индекс отсчёта уровня lv у угла карты (целый: угол кратен шагу)
	var i0 := roundi(ax / tx)
	var j0 := roundi(az / tx)
	var tz0 := floori(float(j0) / m)
	var tz1 := floori(float(j0 + n - 1) / m)
	var tx0 := floori(float(i0) / m)
	var tx1 := floori(float(i0 + n - 1) / m)
	for tzi in range(tz0, tz1 + 1):
		for txi in range(tx0, tx1 + 1):
			var t := _tile(lv, txi, tzi, snap, cache)
			if t == null or not t.has_data:
				continue
			# пересечение тайла с картой в индексах уровня
			var a_i := maxi(txi * m, i0)
			var b_i := mini(txi * m + m, i0 + n - 1)
			var a_j := maxi(tzi * m, j0)
			var b_j := mini(tzi * m + m, j0 + n - 1)
			if a_i > b_i or a_j > b_j:
				continue
			var cnt := b_i - a_i + 1
			for gj in range(a_j, b_j + 1):
				var src := (gj - tzi * m) * tn + (a_i - txi * m)
				var dst := (gj - j0) * n + (a_i - i0)
				var row := t.heights.slice(src, src + cnt)
				for k in cnt:
					hs[dst + k] = row[k]
	# вес у края и дыры: грубее уровни, иначе w = 0
	var ws := PackedFloat32Array()
	ws.resize(n * n)
	var edge := maxf(EDGE * float(n - 1), 1.0)
	var prof := PackedFloat32Array()
	prof.resize(n)
	for i in n:
		var e := minf(float(i), float(n - 1 - i)) / edge
		prof[i] = smoothstep(0.0, 1.0, e)
	var top: int = job["top"]
	var rg := PackedFloat32Array()
	rg.resize(n * n * 2)
	for j in n:
		var pz := prof[j]
		var row0 := j * n
		for i in n:
			var k := row0 + i
			var h := hs[k]
			if is_nan(h):
				h = _coarse_height(ax + i * tx, az + j * tx, lv + 1, top, snap, cache)
				if is_nan(h):
					hs[k] = 0.0
					ws[k] = 0.0
					rg[2 * k] = 0.0
					rg[2 * k + 1] = 0.0
					continue
			var wk := minf(prof[i], pz)
			hs[k] = h - sea
			ws[k] = wk
			rg[2 * k] = h - sea
			rg[2 * k + 1] = wk
	job["h"] = hs
	job["w"] = ws
	job["img"] = Image.create_from_data(n, n, false, Image.FORMAT_RGF, rg.to_byte_array())


func _tile(l: int, x: int, z: int, snap: Dictionary, cache: Dictionary) -> TerraTile:
	var key := TerraWorld.make_key(l, x, z)
	var t: TerraTile = snap.get(key, null)
	if t != null:
		return t
	if cache.has(key):
		return cache[key]
	t = world.load_tile(l, x, z)
	cache[key] = t
	return t


func _coarse_height(x: float, z: float, from: int, top: int, snap: Dictionary, cache: Dictionary) -> float:
	for l in range(from, top + 1):
		var c := world.tile_coord(l, x, z)
		var t := _tile(l, c.x, c.y, snap, cache)
		if t == null or not t.has_data:
			continue
		var sp := world.spacing_at(l)
		var h := t.sample((x - float(c.x) * world.tile_size(l)) / sp, (z - float(c.y) * world.tile_size(l)) / sp)
		if not is_nan(h):
			return h
	return NAN


func _apply_job(job: Dictionary) -> void:
	if not job.has("h"):
		return
	_mutex.lock()
	level = job["level"]
	texel = job["texel"]
	x0 = job["x0"]
	z0 = job["z0"]
	sea_level_world = job["sea"]
	heights = job["h"]
	weights = job["w"]
	image = job["img"]
	version += 1
	build_ms = (Time.get_ticks_usec() - int(job["t0"])) * 0.001
	_mutex.unlock()


## (h_i, w) в точке мира (x, z) билинейно, как land_sample шейдера (вне карты - (0, 0)).
func sample(x: float, z: float) -> Vector2:
	if not valid():
		return Vector2.ZERO
	var u := (x - x0) / texel
	var v := (z - z0) / texel
	if u < 0.0 or v < 0.0 or u > float(n - 1) or v > float(n - 1):
		return Vector2.ZERO
	var i := mini(int(u), n - 2)
	var j := mini(int(v), n - 2)
	var fu := u - i
	var fv := v - j
	var k := j * n + i
	var h := lerpf(lerpf(heights[k], heights[k + 1], fu), lerpf(heights[k + n], heights[k + n + 1], fu), fv)
	var w := lerpf(lerpf(weights[k], weights[k + 1], fu), lerpf(weights[k + n], weights[k + n + 1], fu), fv)
	return Vector2(h, w)


## WT9: снимок карты для потока (прибой SurfZone): массивы - копии (копирование при записи), прямоугольник - в
## координатах сцены (сдвиг мира off). Пусто - карты нет.
func snapshot(off: Vector2) -> Dictionary:
	if not valid():
		return {}
	_mutex.lock()
	var d := {"h": heights, "w": weights, "x0": x0 - off.x, "z0": z0 - off.y, "texel": texel, "n": n, "version": version}
	_mutex.unlock()
	return d


## Глубина (м, > 0 - вода) в точке сцены (x, z) по снимку snapshot() при глобальной глубине sea (как height_at).
static func snapshot_depth(s: Dictionary, x: float, z: float, sea: float) -> float:
	var nn: int = s["n"]
	var tx: float = s["texel"]
	var u := (x - float(s["x0"])) / tx
	var v := (z - float(s["z0"])) / tx
	if u < 0.0 or v < 0.0 or u > float(nn - 1) or v > float(nn - 1):
		return sea
	var hs: PackedFloat32Array = s["h"]
	var ws: PackedFloat32Array = s["w"]
	var i := mini(int(u), nn - 2)
	var j := mini(int(v), nn - 2)
	var fu := u - i
	var fv := v - j
	var k := j * nn + i
	var h := lerpf(lerpf(hs[k], hs[k + 1], fu), lerpf(hs[k + nn], hs[k + nn + 1], fu), fv)
	var w := lerpf(lerpf(ws[k], ws[k + 1], fu), lerpf(ws[k + nn], ws[k + nn + 1], fu), fv)
	return -LandModel.local_height(h, w, sea)


## Высота дна/суши над уровнем моря в точке мира при глобальной глубине d (LandModel.local_height).
func height_at(x: float, z: float, d: float) -> float:
	var s := sample(x, z)
	return LandModel.local_height(s.x, s.y, d)
