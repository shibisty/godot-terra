@tool
class_name TerraWaterMap
extends RefCounted
## WT1 (план воды): карта воды мира по тайлам - то, что читают рендер рельефа (мокрый берег, цвет дна под водой
## водоёмов), зоны TS6a («берег», «дно водоёма») и места обитания растений, запрос воды TerraWater.query.
## Строится из водоёмов (TerraLake, TerraRiver, TerraPuddles - их растры water_raster(): уровень и течение на своей
## сетке в мировых координатах) по тайлам пирамиды мира TerraWorld (те же ключи и точки, что высоты: n×n, шаг
## уровня): на тайл - уровень воды (мир, м; NaN - нет воды), уровень «с берегом» (shore: уровень продолжен на
## SHORE_M от уреза - по нему мокрая полоса и зона «берег» выше воды), течение x, z (м/с), номер водоёма (0 - нет).
## Море - не здесь (общий уровень TerraTerrain.water_level, как раньше). Карта не сохраняется: водоёмы сохраняются со
## сценой, карта - производная (пересчёт - когда водоём пересобрался: только тайлы под его растром, в потоке).
## Один экземпляр на мир (for_world); держит его рельеф (метаданные TerraTerrain), реестр - слабые ссылки.

signal map_changed(keys: Array)

const SHORE_M := 10.0           ## м: на сколько уровень продолжается от уреза (мокрая полоса, зона «берег»)
const MAX_LEVEL_TILES := 64     ## тайлов уровня на растр (дальше - грубее не строим)

static var _maps := {}

var world: TerraWorld
var terrain: Node3D = null      ## рельеф (TerraTerrain), с которым связана карта (рендер, зоны, растения)
var last_refresh_ms := -100000
var tiles := {}                 ## ключ тайла -> {level, shore, fx, fz, id} (только тайлы с водой)
var bodies: Array = []          ## номер водоёма - 1 -> узел (TerraWaterBody)
var epoch := 0
var build_ms := 0.0
var _sig := ""
var _thread: Thread = null       ## своя нить (не пул: пул занят запеканием материалов Terra - главный поток ждал бы)
var _job := {}
var _pending_sig := ""
var _empty := PackedFloat32Array()


static func for_world(w: TerraWorld) -> TerraWaterMap:
	if w == null:
		return null
	var m := existing(w)
	if m == null:
		m = TerraWaterMap.new()
		m.world = w
		_maps[w.get_instance_id()] = weakref(m)
	return m


## Карта мира, если уже есть (без создания).
static func existing(w: TerraWorld) -> TerraWaterMap:
	if w == null:
		return null
	var r: WeakRef = _maps.get(w.get_instance_id(), null)
	return r.get_ref() as TerraWaterMap if r != null else null


## Живые карты (реестр без умерших).
static func all() -> Array:
	var out := []
	for k in _maps.keys():
		var m = (_maps[k] as WeakRef).get_ref()
		if m == null:
			_maps.erase(k)
		else:
			out.append(m)
	return out


# ---------------- растры водоёмов ----------------

## Растр из массива уровней (NaN - сухо): прямоугольник в мировых координатах.
static func make_raster(level: PackedFloat32Array, nx: int, nz: int, step: float, x0: float, z0: float,
		fx := PackedFloat32Array(), fz := PackedFloat32Array()) -> Dictionary:
	return {"level": level, "nx": nx, "nz": nz, "step": step, "x0": x0, "z0": z0, "fx": fx, "fz": fz}


## Растр реки: станции оси (точки и касательные в мировых xz), уровень (мир), ширина воды влево / вправо, скорость
## на стрежне; шаг step. Клетка - вода, если ближайший отрезок оси ближе своей ширины; уровень и течение - по нему
## (скорость к берегам - профиль TerraWaterChannel.across_speed).
static func river_raster(p: PackedVector2Array, tg: PackedVector2Array, level: PackedFloat32Array,
		wl: PackedFloat32Array, wr: PackedFloat32Array, speed: PackedFloat32Array, step: float) -> Dictionary:
	if p.size() < 2:
		return {}
	var wmax := 0.0
	for i in p.size():
		wmax = maxf(wmax, maxf(wl[i], wr[i]))
	var lo := p[0]
	var hi := p[0]
	for q in p:
		lo = Vector2(minf(lo.x, q.x), minf(lo.y, q.y))
		hi = Vector2(maxf(hi.x, q.x), maxf(hi.y, q.y))
	lo -= Vector2.ONE * (wmax + 2.0 * step)
	hi += Vector2.ONE * (wmax + 2.0 * step)
	var nx := int(ceil((hi.x - lo.x) / step)) + 1
	var nz := int(ceil((hi.y - lo.y) / step)) + 1
	if nx * nz > 4000000:
		step *= sqrt(float(nx * nz) / 4000000.0)
		nx = int(ceil((hi.x - lo.x) / step)) + 1
		nz = int(ceil((hi.y - lo.y) / step)) + 1
	var lv := PackedFloat32Array()
	lv.resize(nx * nz)
	lv.fill(NAN)
	var fx := PackedFloat32Array()
	fx.resize(nx * nz)
	var fz := PackedFloat32Array()
	fz.resize(nx * nz)
	var best := PackedFloat32Array()
	best.resize(nx * nz)
	best.fill(INF)
	for i in p.size() - 1:
		var a := p[i]
		var b := p[i + 1]
		var ab := b - a
		var l2 := maxf(ab.length_squared(), 1e-9)
		var w := maxf(maxf(wl[i], wr[i]), maxf(wl[i + 1], wr[i + 1]))
		var i0 := maxi(int(floor((minf(a.x, b.x) - w - lo.x) / step)), 0)
		var i1 := mini(int(ceil((maxf(a.x, b.x) + w - lo.x) / step)), nx - 1)
		var j0 := maxi(int(floor((minf(a.y, b.y) - w - lo.y) / step)), 0)
		var j1 := mini(int(ceil((maxf(a.y, b.y) + w - lo.y) / step)), nz - 1)
		for jj in range(j0, j1 + 1):
			var cz := lo.y + jj * step
			for ii in range(i0, i1 + 1):
				var c := Vector2(lo.x + ii * step, cz)
				var t := clampf((c - a).dot(ab) / l2, 0.0, 1.0)
				var q := a + ab * t
				var d2 := c.distance_squared_to(q)
				var k := jj * nx + ii
				if d2 >= best[k]:
					continue
				var tgv := tg[i].lerp(tg[i + 1], t).normalized()
				var side := (c - q).dot(Vector2(-tgv.y, tgv.x))
				var wli := lerpf(wl[i], wl[i + 1], t)
				var wri := lerpf(wr[i], wr[i + 1], t)
				if side < -wli or side > wri:
					continue
				best[k] = d2
				lv[k] = lerpf(level[i], level[i + 1], t)
				var v := TerraWaterChannel.across_speed(side / (wli if side < 0.0 else wri), lerpf(speed[i], speed[i + 1], t))
				fx[k] = tgv.x * v
				fz[k] = tgv.y * v
	return make_raster(lv, nx, nz, step, lo.x, lo.y, fx, fz)


# ---------------- сборка карты ----------------

## Водоёмы мира сейчас (их растры): пересобрать карту, если что-то изменилось (поток). true - начата сборка.
func refresh(p_bodies: Array) -> bool:
	var rs := []
	var sig := ""
	for b in p_bodies:
		if not is_instance_valid(b) or not (b as Node).is_inside_tree() or not (b as Node3D).visible:
			continue
		var r: Dictionary = b.water_raster()
		if r.is_empty():
			continue
		rs.append(r)
		sig += "%d:%d;" % [b.get_instance_id(), int(b.version)]
	if sig == _sig or sig == _pending_sig:
		return false
	if _thread != null:
		return false            # идёт сборка - после неё ещё раз (подпись другая)
	_pending_sig = sig
	_job = {"rasters": rs, "levels": world.levels, "n": world.n, "t0": Time.get_ticks_usec()}
	_thread = Thread.new()
	_thread.start(_run, Thread.PRIORITY_LOW)
	return true


## Собрать сразу (тесты).
func refresh_now(p_bodies: Array) -> void:
	wait()
	if refresh(p_bodies):
		wait()


func busy() -> bool:
	return _thread != null


func wait() -> void:
	if _thread != null:
		_thread.wait_to_finish()
		_thread = null
		_apply(_job)
		_job = {}


## Забрать готовую карту (главный поток); true - карта изменилась (сигнал map_changed - ключи изменённых тайлов).
func poll() -> bool:
	if _thread == null or _thread.is_alive():
		return false
	wait()
	return true


func _run() -> void:
	_build(_job)


## Поток: тайлы всех уровней под растрами. Отсчёт тайла (i, j) - точка мира угол + (i, j)·шаг.
func _build(job: Dictionary) -> void:
	var rs: Array = job["rasters"]
	var n: int = job["n"]
	var out := {}
	var body_ids := []
	for ri in rs.size():
		var r: Dictionary = rs[ri]
		body_ids.append(r.get("body"))
	for lv in int(job["levels"]):
		var sp := world.spacing_at(lv)
		var ts := world.tile_size(lv)
		for ri in rs.size():
			var r: Dictionary = rs[ri]
			var st: float = r["step"]
			# мелкий растр на грубом уровне (лужа на шаге 64 м) - не нужен
			var ext := Vector2(float(r["nx"]) * st, float(r["nz"]) * st)
			if maxf(ext.x, ext.y) < sp * 2.0 and lv > 0:
				continue
			var lo := Vector2(float(r["x0"]) - SHORE_M, float(r["z0"]) - SHORE_M)
			var hi := Vector2(float(r["x0"]) + ext.x + SHORE_M, float(r["z0"]) + ext.y + SHORE_M)
			var c0 := world.tile_coord(lv, lo.x, lo.y)
			var c1 := world.tile_coord(lv, hi.x, hi.y)
			if (c1.x - c0.x + 1) * (c1.y - c0.y + 1) > MAX_LEVEL_TILES:
				continue
			for tz in range(c0.y, c1.y + 1):
				for tx in range(c0.x, c1.x + 1):
					var key := TerraWorld.make_key(lv, tx, tz)
					var d: Dictionary = out.get(key, {})
					if d.is_empty():
						d = _new_tile(n)
						out[key] = d
					_splat(d, r, ri + 1, float(tx) * ts, float(tz) * ts, sp, n)
	# берег: уровень продолжен от уреза на SHORE_M (ближайший мокрый отсчёт, два прохода)
	var empty_keys := []
	for key in out:
		var d: Dictionary = out[key]
		if not bool(d["any"]):
			empty_keys.append(key)
			continue
		var sp := world.spacing_at(TerraWorld.key_level(key))
		var r := maxi(int(ceil(SHORE_M / sp)), 1)
		var bb: Rect2i = d["bb"]
		d["shore"] = extend_shore(d["level"], n, r, bb.grow(r).intersection(Rect2i(0, 0, n, n)))
	for key in empty_keys:
		out.erase(key)
	job["tiles"] = out
	job["bodies"] = body_ids


static func _new_tile(n: int) -> Dictionary:
	var lv := PackedFloat32Array()
	lv.resize(n * n)
	lv.fill(NAN)
	var fx := PackedFloat32Array()
	fx.resize(n * n)
	var fz := PackedFloat32Array()
	fz.resize(n * n)
	var id := PackedFloat32Array()
	id.resize(n * n)
	return {"level": lv, "fx": fx, "fz": fz, "id": id, "any": false, "bb": Rect2i()}


## Растр r (номер rid) в тайл с углом (ox, oz) и шагом sp: где вода выше - она (верхняя поверхность).
static func _splat(d: Dictionary, r: Dictionary, rid: int, ox: float, oz: float, sp: float, n: int) -> void:
	var rl: PackedFloat32Array = r["level"]
	var rfx: PackedFloat32Array = r["fx"]
	var rfz: PackedFloat32Array = r["fz"]
	var has_flow := rfx.size() == rl.size()
	var rnx: int = r["nx"]
	var rnz: int = r["nz"]
	var st: float = r["step"]
	var rx0: float = r["x0"]
	var rz0: float = r["z0"]
	var lv: PackedFloat32Array = d["level"]
	var fx: PackedFloat32Array = d["fx"]
	var fz: PackedFloat32Array = d["fz"]
	var idv: PackedFloat32Array = d["id"]
	var i0 := maxi(int(floor((rx0 - ox) / sp)), 0)
	var i1 := mini(int(ceil((rx0 + rnx * st - ox) / sp)), n - 1)
	var j0 := maxi(int(floor((rz0 - oz) / sp)), 0)
	var j1 := mini(int(ceil((rz0 + rnz * st - oz) / sp)), n - 1)
	var any: bool = d["any"]
	if i1 >= i0 and j1 >= j0:
		var rb := Rect2i(i0, j0, i1 - i0 + 1, j1 - j0 + 1)
		d["bb"] = rb if (d["bb"] as Rect2i).size == Vector2i.ZERO else (d["bb"] as Rect2i).merge(rb)
	for j in range(j0, j1 + 1):
		var rj := roundi((oz + j * sp - rz0) / st)
		if rj < 0 or rj >= rnz:
			continue
		var row := rj * rnx
		var k0 := j * n
		for i in range(i0, i1 + 1):
			var ri := roundi((ox + i * sp - rx0) / st)
			if ri < 0 or ri >= rnx:
				continue
			var v := rl[row + ri]
			if is_nan(v):
				continue
			var k := k0 + i
			if is_nan(lv[k]) or v > lv[k]:
				lv[k] = v
				idv[k] = float(rid)
				if has_flow:
					fx[k] = rfx[row + ri]
					fz[k] = rfz[row + ri]
				any = true
	d["any"] = any


## Уровень, продолженный от уреза на r отсчётов (ближайшая вода по шахматному расстоянию, два прохода): у отсчётов
## без воды - уровень ближайшей воды (не дальше r), дальше - NaN.
## win - окно тайла, где считать (остальное - как есть: NaN); пусто - весь тайл.
static func extend_shore(level: PackedFloat32Array, n: int, r: int, win := Rect2i()) -> PackedFloat32Array:
	var out := level.duplicate()
	if win.size == Vector2i.ZERO:
		win = Rect2i(0, 0, n, n)
	var x0 := win.position.x
	var z0 := win.position.y
	var x1 := win.end.x - 1
	var z1 := win.end.y - 1
	var dist := PackedInt32Array()
	dist.resize(n * n)
	var big := 1 << 20
	for k in n * n:
		dist[k] = 0 if not is_nan(level[k]) else big
	for j in range(z0, z1 + 1):
		for i in range(x0, x1 + 1):
			var k := j * n + i
			if dist[k] == 0:
				continue
			var bd := dist[k]
			var bv := out[k]
			if i > x0 and dist[k - 1] + 1 < bd:
				bd = dist[k - 1] + 1
				bv = out[k - 1]
			if j > z0 and dist[k - n] + 1 < bd:
				bd = dist[k - n] + 1
				bv = out[k - n]
			if i > x0 and j > z0 and dist[k - n - 1] + 1 < bd:
				bd = dist[k - n - 1] + 1
				bv = out[k - n - 1]
			if i < x1 and j > z0 and dist[k - n + 1] + 1 < bd:
				bd = dist[k - n + 1] + 1
				bv = out[k - n + 1]
			dist[k] = bd
			out[k] = bv
	for j in range(z1, z0 - 1, -1):
		for i in range(x1, x0 - 1, -1):
			var k := j * n + i
			if dist[k] == 0:
				continue
			var bd := dist[k]
			var bv := out[k]
			if i < x1 and dist[k + 1] + 1 < bd:
				bd = dist[k + 1] + 1
				bv = out[k + 1]
			if j < z1 and dist[k + n] + 1 < bd:
				bd = dist[k + n] + 1
				bv = out[k + n]
			if i < x1 and j < z1 and dist[k + n + 1] + 1 < bd:
				bd = dist[k + n + 1] + 1
				bv = out[k + n + 1]
			if i > x0 and j < z1 and dist[k + n - 1] + 1 < bd:
				bd = dist[k + n - 1] + 1
				bv = out[k + n - 1]
			dist[k] = bd
			out[k] = bv
	for j in range(z0, z1 + 1):
		for i in range(x0, x1 + 1):
			var k := j * n + i
			if dist[k] > r:
				out[k] = NAN
	return out


func _apply(job: Dictionary) -> void:
	if not job.has("tiles"):
		_pending_sig = ""
		return
	var nt: Dictionary = job["tiles"]
	var changed := []
	for key in tiles:
		if not nt.has(key):
			changed.append(key)
	for key in nt:
		changed.append(key)
	tiles = nt
	bodies = job["bodies"]
	_sig = _pending_sig
	_pending_sig = ""
	epoch += 1
	build_ms = (Time.get_ticks_usec() - int(job["t0"])) * 0.001
	if not changed.is_empty():
		map_changed.emit(changed)


# ---------------- чтение ----------------

## Массив уровня тайла для рендера и зон (уровень «с берегом»; нет воды - NaN во всех отсчётах); тайл без воды -
## общий массив NaN.
func tile_shore(t: TerraTile) -> PackedFloat32Array:
	var d: Dictionary = tiles.get(t.key(), {})
	if d.is_empty():
		if _empty.size() != t.n * t.n:
			_empty.resize(t.n * t.n)
			_empty.fill(NAN)
		return _empty
	return d["shore"]


## То же по ключу тайла (зоны TS6a); тайл без воды - пустой массив.
func key_shore(key: int) -> PackedFloat32Array:
	var d: Dictionary = tiles.get(key, {})
	return d["shore"] if not d.is_empty() else PackedFloat32Array()


## Есть ли вода карты в тайле.
func has_tile(key: int) -> bool:
	return tiles.has(key)


## Вода в точке мира (x, z): {level (мир), flow (Vector2, м/с), body} с самого подробного уровня, где тайл есть;
## пусто - воды нет. Уровень - ближайший отсчёт (без размытия уреза).
func sample(x: float, z: float) -> Dictionary:
	if tiles.is_empty():
		return {}
	for lv in world.levels:
		var c := world.tile_coord(lv, x, z)
		var d: Dictionary = tiles.get(TerraWorld.make_key(lv, c.x, c.y), {})
		if d.is_empty():
			continue
		var sp := world.spacing_at(lv)
		var ts := world.tile_size(lv)
		var n := world.n
		var i := clampi(roundi((x - float(c.x) * ts) / sp), 0, n - 1)
		var j := clampi(roundi((z - float(c.y) * ts) / sp), 0, n - 1)
		var k := j * n + i
		var v: float = (d["level"] as PackedFloat32Array)[k]
		if is_nan(v):
			return {}
		var bi := int((d["id"] as PackedFloat32Array)[k]) - 1
		var b = bodies[bi] if bi >= 0 and bi < bodies.size() else null
		return {"level": v, "flow": Vector2((d["fx"] as PackedFloat32Array)[k], (d["fz"] as PackedFloat32Array)[k]),
			"body": b, "lv": lv}
	return {}


## Уровень «с берегом» в точке мира (мокрая полоса, зоны, места обитания растений); NaN - воды рядом нет.
func shore_level(x: float, z: float) -> float:
	for lv in world.levels:
		var c := world.tile_coord(lv, x, z)
		var d: Dictionary = tiles.get(TerraWorld.make_key(lv, c.x, c.y), {})
		if d.is_empty():
			continue
		var sp := world.spacing_at(lv)
		var ts := world.tile_size(lv)
		var n := world.n
		var i := clampi(roundi((x - float(c.x) * ts) / sp), 0, n - 1)
		var j := clampi(roundi((z - float(c.y) * ts) / sp), 0, n - 1)
		return (d["shore"] as PackedFloat32Array)[j * n + i]
	return NAN


## 24.11: падение при закрытии редактора (код -1073741819, «A Thread object is being destroyed without its completion»):
## объект освобождается, пока его фоновая задача ещё считает. Дождаться её.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _thread != null:
		_thread.wait_to_finish()      # без _apply: карта уходит
		_thread = null
