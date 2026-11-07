@tool
class_name TerraWaterGrid
extends RefCounted
## WT3-WT5: сетка высот рельефа под водоёмом (озеро, лужи) - прямоугольник в осях рельефа (TerraTerrain: локальные м,
## мир = локальные + плавающее начало), шаг step, nx × nz точек; h - высоты рельефа в тех же осях (NaN - данных нет).
## Высоты - из тайлов мира TerraWorld: уровень пирамиды с шагом отсчётов не крупнее step (билинейно), дыры - с
## уровней грубее. Сборка потокобезопасна: тайлы кэша мира берутся главным потоком заранее (snapshot - правки кистью
## видны), недостающие поток грузит сам (TerraWorld.load_tile), как карта глубины моря (TerraOceanDepth).

const FALLBACK_LEVELS := 4

var x0 := 0.0          ## угол сетки (минимальные x, z), м в осях рельефа
var z0 := 0.0
var step := 1.0
var nx := 0
var nz := 0
var h := PackedFloat32Array()
var levels_used := {}    ## уровень пирамиды -> число точек, взятых с него


func size() -> int:
	return nx * nz


func idx(i: int, j: int) -> int:
	return j * nx + i


## Точка сетки (i, j) в осях рельефа (xz).
func point(i: int, j: int) -> Vector2:
	return Vector2(x0 + i * step, z0 + j * step)


## Ближайшая точка сетки к (x, z) (может быть вне сетки).
func cell_of(x: float, z: float) -> Vector2i:
	return Vector2i(roundi((x - x0) / step), roundi((z - z0) / step))


func inside(c: Vector2i) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < nx and c.y < nz


## Высота рельефа в (x, z) билинейно по сетке (вне сетки или NaN рядом - NaN).
func height_at(x: float, z: float) -> float:
	var u := (x - x0) / step
	var v := (z - z0) / step
	if u < 0.0 or v < 0.0 or u > float(nx - 1) or v > float(nz - 1):
		return NAN
	var i := mini(int(u), nx - 2)
	var j := mini(int(v), nz - 2)
	var fu := u - i
	var fv := v - j
	var k := j * nx + i
	return lerpf(lerpf(h[k], h[k + 1], fu), lerpf(h[k + nx], h[k + nx + 1], fu), fv)


# ---------------- сборка из мира ----------------

## Уровень пирамиды мира для шага step: самый грубый с шагом отсчётов не крупнее step.
static func pick_level(w: TerraWorld, p_step: float) -> int:
	var lv := 0
	while lv < w.levels - 1 and w.spacing_at(lv + 1) <= p_step * 1.001:
		lv += 1
	return lv


## Снимок кэша мира (главный поток) под прямоугольник мира [wx0, wx1] × [wz0, wz1] на уровнях lv..lv+FALLBACK.
static func snapshot(w: TerraWorld, wx0: float, wz0: float, wx1: float, wz1: float, lv: int) -> Dictionary:
	var snap := {}
	var top := mini(lv + FALLBACK_LEVELS, w.levels - 1)
	for l in range(lv, top + 1):
		var c0 := w.tile_coord(l, wx0, wz0)
		var c1 := w.tile_coord(l, wx1, wz1)
		for z in range(c0.y, c1.y + 1):
			for x in range(c0.x, c1.x + 1):
				var t := w.cached(l, x, z)
				if t != null:
					snap[TerraWorld.make_key(l, x, z)] = t
	return snap


## Тайлы уровня lv под прямоугольником мира - в кэш мира сразу (главный поток, не больше MAX_LOAD): поток сборки
## берёт их из снимка. (Догрузка тайлов в потоке рядом с потоками подгрузки Terra изредка отдавала пусто - тайл
## строился генератором от грубого предка, вода ложилась по сглаженному рельефу.)
const MAX_LOAD := 64


static func ensure_tiles(w: TerraWorld, wx0: float, wz0: float, wx1: float, wz1: float, lv: int) -> void:
	var c0 := w.tile_coord(lv, wx0, wz0)
	var c1 := w.tile_coord(lv, wx1, wz1)
	if (c1.x - c0.x + 1) * (c1.y - c0.y + 1) > MAX_LOAD:
		return
	for z in range(c0.y, c1.y + 1):
		for x in range(c0.x, c1.x + 1):
			if w.cached(lv, x, z) == null:
				w.get_tile(lv, x, z)


## Задание сборки (главный поток): прямоугольник в осях рельефа, шаг, сдвиг мира (плавающее начало, мир = локальные
## + origin). Собрать - build_job (можно в потоке).
static func make_job(w: TerraWorld, p_x0: float, p_z0: float, p_step: float, p_nx: int, p_nz: int,
		origin := Vector3.ZERO) -> Dictionary:
	var lv := pick_level(w, p_step)
	var wx0 := p_x0 + origin.x
	var wz0 := p_z0 + origin.z
	ensure_tiles(w, wx0, wz0, wx0 + p_step * (p_nx - 1), wz0 + p_step * (p_nz - 1), lv)
	var snap := snapshot(w, wx0, wz0, wx0 + p_step * (p_nx - 1), wz0 + p_step * (p_nz - 1), lv)
	return {"world": w, "x0": p_x0, "z0": p_z0, "step": p_step, "nx": p_nx, "nz": p_nz, "origin": origin,
		"level": lv, "snap": snap}


## Выборка высот мира по заданию make_job (потокобезопасно): снимок кэша, недостающие тайлы - load_tile, дыры - с
## уровней грубее. height() - мир (м), без сдвига начала.
class Sampler:
	var w: TerraWorld
	var lv := 0
	var top := 0
	var snap := {}
	var cache := {}
	var last_key: Array = []
	var last_tile: Array = []
	var used := {}          ## уровень -> число выборок (диагностика: вода по грубому рельефу)

	func _init(job: Dictionary) -> void:
		w = job["world"]
		lv = job["level"]
		snap = job["snap"]
		top = mini(lv + TerraWaterGrid.FALLBACK_LEVELS, w.levels - 1)
		for l in w.levels:
			last_key.append(-1)
			last_tile.append(null)

	func height(wx: float, wz: float) -> float:
		for l in range(lv, top + 1):
			var c := w.tile_coord(l, wx, wz)
			var key := TerraWorld.make_key(l, c.x, c.y)
			var t: TerraTile
			if key == last_key[l]:
				t = last_tile[l]
			else:
				t = snap.get(key, null)
				if t == null:
					if cache.has(key):
						t = cache[key]
					else:
						t = w.load_tile(l, c.x, c.y)
						cache[key] = t
				last_key[l] = key
				last_tile[l] = t
			if t == null or not t.has_data:
				continue
			var sp := w.spacing_at(l)
			var ts := w.tile_size(l)
			var hv := t.sample((wx - float(c.x) * ts) / sp, (wz - float(c.y) * ts) / sp)
			if not is_nan(hv):
				used[l] = int(used.get(l, 0)) + 1
				return hv
		return NAN


## Собрать сетку по заданию (потокобезопасно).
static func build_job(job: Dictionary) -> TerraWaterGrid:
	var g := TerraWaterGrid.new()
	g.x0 = job["x0"]
	g.z0 = job["z0"]
	g.step = job["step"]
	g.nx = job["nx"]
	g.nz = job["nz"]
	var o: Vector3 = job["origin"]
	var smp := Sampler.new(job)
	g.h.resize(g.nx * g.nz)
	for j in g.nz:
		var wz := g.z0 + j * g.step + o.z
		for i in g.nx:
			var hv := smp.height(g.x0 + i * g.step + o.x, wz)
			g.h[j * g.nx + i] = hv - o.y if not is_nan(hv) else NAN
	g.levels_used = smp.used
	return g


## Сетка из готового массива высот (тесты, синтетика).
static func from_heights(p_x0: float, p_z0: float, p_step: float, p_nx: int, p_nz: int,
		p_h: PackedFloat32Array) -> TerraWaterGrid:
	var g := TerraWaterGrid.new()
	g.x0 = p_x0
	g.z0 = p_z0
	g.step = p_step
	g.nx = p_nx
	g.nz = p_nz
	g.h = p_h
	return g
