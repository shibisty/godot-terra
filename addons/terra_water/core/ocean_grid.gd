@tool
class_name OceanGrid
extends RefCounted
## W8 (план W): сетка моря по экрану - кольца вокруг камеры в духе CDLOD/клип-карт, один статический меш.
##
## Желаемый шаг вершин в точке на расстоянии d (3D, до невозмущённой поверхности) при высоте камеры h:
##     s*(d) = c · d · clamp(d / h, 1, A)        c = P · 2 tg(fov/2) / высота_кадра  (P - размер клетки, пиксели)
## т. е. клетка на экране не выше P пикселей по вертикали (с учётом ракурса, у надира - и по ширине), а по ширине
## не больше A·P (A = ANISO: дальше A·h ракурс уже не разрешает расти - иначе гребни волн вдали, их высота, которая
## ракурсом не сжимается, режутся грубыми клетками по горизонтали). Уровень детализации λ = log2(s* / s_min) - одна
## непрерывная функция точки и камеры; решётки уровней L (шаг s_min·2^L) привязаны к миру (начало O кратно
## шагу самого грубого уровня) - вершины не плывут.
##
## Меш: квадратные кольца j = 0..J в «единицах» b = s_min·2^K (K - октава высоты камеры: b ~ c·h), шаг кольца 2^j,
## внешняя полуширина W_j (кратна 2^(j+1)), дырка - кольцо j-1; T-стыки на границах колец не сшиваются - их убирает
## «схлопывание» в вершинном шейдере. Каждая вершина: (1) прилипает к решётке своего кольца (вершины внешней границы
## кольца - к решётке j+1); (2) поднимается по уровням, пока λ в родительской точке (угол ячейки следующего
## уровня) >= L+1 - схлопнутые треугольники вырождаются (нулевая площадь); (3) плавно переезжает к родителю
## (геоморф): μ = clamp((λ_родителя − L − 0.5) / 0.5, 0, 1). Решение по родителю - одно на ячейку следующего уровня
## (как в квадродереве), поэтому порядок вершин по осям сохраняется: ни дыр, ни перехлёстов; при μ -> 1 вершина
## совпадает с вершиной уровня L+1 - смена уровня без скачка. Видимая поверхность зависит только от λ, а не от меша:
## кольца рассчитаны так, что на любой высоте внутри октавы меш не грубее λ, поэтому смена октавы K (×2 масштаб
## меша) и сдвиг центра меша невидимы (тесты: одинаковые наборы треугольников). За последним кольцом - юбка до
## SKIRT_FAR (плоская, туда волны уже мельче пикселя: кольца доходят до ~512·h).
##
## Тот же алгоритм - в шейдере (`shaders/ocean_grid.gdshaderinc`, grid_place); здесь - копия для тестов.

const REF_FOV := 75.0          ## опорный угол обзора (по вертикали) и высота кадра, под которые строится меш
const REF_H := 1080.0
const ANISO := 6.0             ## A: предел вытянутости клетки (ширина / высота на экране)
const MORPH0 := 0.5            ## доля диапазона уровня без геоморфа (вершины стоят на решётке)
const LTOP := 20               ## самый грубый уровень; начало решёток O кратно s_min·2^LTOP
const KMAX := 5                ## октавы масштаба меша: до h0·2^6 (~1.1 км); выше плотность как с 1.1 км
const REACH := 512.0           ## кольца до c·ρ >= REACH (не ближе 512·h); дальше - юбка
const SKIRT_FAR := 100000.0    ## м, внешний край юбки (камера видит до 30 км)
const NODE_SNAP := 1024.0      ## м, шаг сдвига узла (меньше чисел в VERTEX у камеры, векторы движения целы)

## Пресеты качества (Low, Medium, High, Ultra): [клетка, пиксели в 1080p при 75°; s_min - самый мелкий шаг, м].
## s_min: вершины мельче не дают деталей (мелкий каскад 23 м: тексель 9 см, волны от 0.5 м = 6 вершин по 8 см).
const CREST_WARP := 0.3         ## W29: вершина едет к гребню не дальше этой доли своего шага (опция «Crest refinement»)
const QUALITY := [[7.0, 0.2], [5.0, 0.14], [4.0, 0.1], [3.2, 0.08]]


static func _log2(x: float) -> float:
	return log(x) / log(2.0)


## c: размер клетки на экране в радианах (P пикселей при угле обзора fov по вертикали и высоте кадра view_h).
static func coef(px: float, fov_deg: float, view_h: float) -> float:
	return px * 2.0 * tan(deg_to_rad(clampf(fov_deg, 1.0, 179.0)) * 0.5) / maxf(view_h, 1.0)


static func mesh_coef(q: int) -> float:
	return coef(QUALITY[clampi(q, 0, 3)][0], REF_FOV, REF_H)


## Наименьший λ (в единицах меша, log2 шага/b) на горизонтальном удалении rho (единицы) по всем высотам октавы
## η = h/b ∈ [1/c, 2/c]: s/b = c·min((ρ² + η²)/η, A·sqrt(ρ² + η²)); первое выпукло по η (минимум при η = ρ),
## второе растёт с η.
static func lam_min_units(rho: float, c: float, a: float) -> float:
	var e0 := 1.0 / c
	var eta := clampf(rho, e0, 2.0 * e0)
	var f1 := (rho * rho + eta * eta) / eta
	var f2 := a * sqrt(rho * rho + e0 * e0)
	return _log2(maxf(c * minf(f1, f2), 1e-9))


## Полуширины колец W_j (единицы b). Условие: у внутреннего края кольца j (с запасом: центр меша не на камере - 1
## единица, прилипание к решётке - до 2^j) λ >= j на любой высоте октавы; то же для внешнего края кольца j-1
## (его вершины прилипают к решётке j). Не уже двух клеток своего шага.
static func layout(c: float, a: float = ANISO) -> PackedInt32Array:
	var w := PackedInt32Array()
	var j := 0
	var prev := 0
	while true:
		var step := 1 << (j + 1)
		var wj := maxi(prev + 2 * (1 << j), step)
		wj = int(ceil(float(wj) / step)) * step
		while lam_min_units(float(wj - 1 - step), c, a) < float(j + 1):
			wj += step
		w.append(wj)
		prev = wj
		if float(wj) * c >= REACH or j >= 30:
			break
		j += 1
	return w


## [вершин, треугольников] меша колец (с юбкой).
static func count(widths: PackedInt32Array) -> Vector2i:
	var v := 0
	var t := 0
	for j in widths.size():
		var sp := 1 << j
		var n := 2 * widths[j] / sp
		var hc := 0 if j == 0 else 2 * widths[j - 1] / sp
		v += (n + 1) * (n + 1) - maxi(hc - 1, 0) * maxi(hc - 1, 0)
		t += 2 * (n * n - hc * hc)
	var per := 8 * widths[widths.size() - 1] / (1 << (widths.size() - 1))
	return Vector2i(v + 2 * per, t + 2 * per)


## Массивы меша. VERTEX: x, z - положение в единицах b (целые, кратны шагу кольца), y = 2·кольцо + (1 у вершин
## внешней границы кольца) или -1 у внешних вершин юбки (их x, z - направление на квадрате |u|∞ = 1).
## Порядок треугольника (a, b, d), (a, d, c) - диагональ от (min, min) к (max, max), как у прежней сетки.
static func build_arrays(widths: PackedInt32Array) -> Array:
	var cnt := count(widths)
	var verts := PackedVector3Array()
	verts.resize(cnt.x)
	var idx := PackedInt32Array()
	idx.resize(cnt.y * 3)
	var nv := 0
	var ni := 0
	var nr := widths.size()
	for j in nr:
		var sp := 1 << j
		var w := widths[j]
		var n := 2 * w / sp
		var h0 := 0
		var h1 := 0
		if j > 0:
			h0 = (w - widths[j - 1]) / sp      # клетки дырки по индексу: [h0, h1)
			h1 = (w + widths[j - 1]) / sp
		var row := n + 1
		var map := PackedInt32Array()
		map.resize(row * row)
		map.fill(-1)
		var y_in := float(2 * j)
		var y_bd := float(2 * j + 1)
		for k in row:
			var z := float(-w + k * sp)
			var kb := k == 0 or k == n
			var k_in := j > 0 and k > h0 and k < h1
			for i in row:
				if k_in and i > h0 and i < h1:
					continue           # строго внутри дырки - вершины нет
				map[k * row + i] = nv
				var bd := kb or i == 0 or i == n
				verts[nv] = Vector3(float(-w + i * sp), y_bd if bd else y_in, z)
				nv += 1
		for k in n:
			var k_in := j > 0 and k >= h0 and k < h1
			var base := k * row
			var i := 0
			while i < n:
				if k_in and i == h0:
					i = h1             # клетки дырки пропускаются рядом
					continue
				var a := map[base + i]
				var b := map[base + i + 1]
				var cc := map[base + row + i]
				var d := map[base + row + i + 1]
				idx[ni] = a; idx[ni + 1] = b; idx[ni + 2] = d
				idx[ni + 3] = a; idx[ni + 4] = d; idx[ni + 5] = cc
				ni += 6
				i += 1
	# юбка: свои копии вершин внешней границы последнего кольца (тот же путь в шейдере -> те же места) и внешние
	# вершины на SKIRT_FAR по тому же направлению (квадрат)
	var jl := nr - 1
	var spl := 1 << jl
	var wl := widths[jl]
	var nl := 2 * wl / spl
	var per := 4 * nl
	var start := nv
	var yb := float(2 * jl + 1)
	for t in per:
		var e := t / nl
		var s := t % nl
		var u := Vector2.ZERO
		match e:
			0: u = Vector2(-wl + s * spl, -wl)
			1: u = Vector2(wl, -wl + s * spl)
			2: u = Vector2(wl - s * spl, wl)
			_: u = Vector2(-wl, wl - s * spl)
		verts[nv] = Vector3(u.x, yb, u.y)
		verts[nv + per] = Vector3(u.x / wl, -1.0, u.y / wl)
		nv += 1
	nv += per
	for t in per:
		var a := start + t
		var b := start + (t + 1) % per
		var oa := a + per
		var ob := b + per
		idx[ni] = a; idx[ni + 1] = b; idx[ni + 2] = ob
		idx[ni + 3] = a; idx[ni + 4] = ob; idx[ni + 5] = oa
		ni += 6
	assert(nv == cnt.x and ni == cnt.y * 3)
	var normals := PackedVector3Array()
	normals.resize(nv)
	normals.fill(Vector3.UP)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = idx
	return arrays


## Описание сетки для качества q: {"quality", "px", "s_min", "c" (меша), "widths", "verts", "tris"}; с arrays = true -
## ещё "arrays" (массивы меша; строится ~0.1-1 с - для смены качества в потоке, см. build_into).
static func make(q: int, arrays := true) -> Dictionary:
	q = clampi(q, 0, 3)
	var c := mesh_coef(q)
	var w := layout(c)
	var cnt := count(w)
	var g := {"quality": q, "px": QUALITY[q][0], "s_min": QUALITY[q][1], "c": c, "widths": w, "verts": cnt.x, "tris": cnt.y}
	if arrays:
		g["arrays"] = build_arrays(w)
	return g


## Для WorkerThreadPool: результат - в holder["grid"].
static func build_into(holder: Dictionary, q: int) -> void:
	holder["grid"] = make(q)


## Состояние кадра (униформы шейдера) для камеры cam (мир) над уровнем моря sea_level; c_used - размер клетки по
## настоящему углу обзора и кадру (не меньше c меша: гуще меш не умеет - тогда клетки чуть крупнее P пикселей).
static func frame_state(g: Dictionary, cam: Vector3, sea_level: float, c_used: float, k_force := -1) -> Dictionary:
	var s_min: float = g["s_min"]
	var c_mesh: float = g["c"]
	var h0 := s_min / c_mesh
	var he := clampf(absf(cam.y - sea_level), h0, h0 * float(1 << (KMAX + 1)) * 0.999)
	var k := clampi(int(floor(_log2(he / h0))), 0, KMAX)
	if k_force >= 0:
		k = k_force
	var big := s_min * float(1 << LTOP)
	var o := Vector2(floor(cam.x / big) * big, floor(cam.z / big) * big)
	var camq := (Vector2(cam.x, cam.z) - o) / s_min
	var b := float(1 << k)
	var center := Vector2((floor(camq.x / b) + 0.5) * b, (floor(camq.y / b) + 0.5) * b)
	return {"o": o, "cam": camq, "center": center, "k": k, "h": he, "s_min": s_min, "c": maxf(c_used, c_mesh),
		"a": ANISO, "far": SKIRT_FAR, "ltop": LTOP}


## Уровень детализации в точке cq (базовые шаги от O) - как grid_lambda в шейдере.
static func lam(cq: Vector2, st: Dictionary) -> float:
	var s_min: float = st["s_min"]
	var he: float = st["h"]
	var w: Vector2 = (cq - (st["cam"] as Vector2)) * s_min
	var d2 := w.length_squared() + he * he
	var s: float = st["c"] * minf(d2 / he, st["a"] * sqrt(d2))
	return _log2(maxf(s / s_min, 1.0))


static func _floor_to(v: Vector2, s: float) -> Vector2:
	return Vector2(floor(v.x / s) * s, floor(v.y / s) * s)


## Вершина меша (VERTEX из build_arrays) -> {"q": место в базовых шагах от O, "world": мир xz, "s": шаг сетки
## здесь, м (с учётом геоморфа), "lod": уровень + μ (-1 у юбки)}. Копия grid_place из ocean_grid.gdshaderinc.
static func place(vtx: Vector3, st: Dictionary, center_override = null) -> Dictionary:
	var r := place_core(vtx, st, st["center"] if center_override == null else center_override)
	var pq := Vector2(r.x, r.y)
	return {"q": pq, "world": (st["o"] as Vector2) + pq * float(st["s_min"]), "s": r.z, "lod": r.w}


## То же без словаря: (q.x, q.y, шаг м, lod).
static func place_core(vtx: Vector3, st: Dictionary, center: Vector2) -> Vector4:
	var s_min: float = st["s_min"]
	if vtx.y < -0.5:
		var fq: Vector2 = st["cam"] + Vector2(vtx.x, vtx.z) * (float(st["far"]) / s_min)
		return Vector4(fq.x, fq.y, float(st["far"]), -1.0)
	var ring := floorf(vtx.y * 0.5 + 0.25)
	var bnd := vtx.y - 2.0 * ring
	var k: int = st["k"]
	var ltop: int = st["ltop"]
	var l := k + int(ring + bnd + 0.5)
	var s := float(1 << l)
	var q := center + Vector2(vtx.x, vtx.z) * float(1 << k)
	var c := _floor_to(q, s)
	var lam_p := 0.0
	var done := false
	for _i in 12:
		var par := _floor_to(c, 2.0 * s)
		lam_p = lam(par, st)
		if lam_p < float(l + 1) or l >= ltop:
			done = true
			break
		c = par
		l += 1
		s *= 2.0
	var par2 := _floor_to(c, 2.0 * s)
	if not done:
		lam_p = lam(par2, st)
	var mu := 0.0 if l >= ltop else clampf((lam_p - float(l) - MORPH0) / (1.0 - MORPH0), 0.0, 1.0)
	var pq := c - (c - par2) * mu
	return Vector4(pq.x, pq.y, s_min * s * (1.0 + mu), float(l) + mu)


## Угол треугольника для отладочного каркаса (как в шейдере): (i + k) mod 3 по решётке кольца; -1 - юбка.
static func corner(vtx: Vector3) -> int:
	if vtx.y < -0.5:
		return -1
	var rs := float(1 << int(floorf(vtx.y * 0.5 + 0.25) + 0.5))
	return int(fposmod(vtx.x / rs + vtx.z / rs, 3.0) + 0.5) % 3


## Желаемый шаг в точке на горизонтальном удалении r (м) от камеры на высоте h (как lam, но в метрах, без s_min).
static func target_spacing(r: float, h: float, c: float, a: float = ANISO) -> float:
	var d2 := r * r + h * h
	return c * minf(d2 / maxf(h, 1e-3), a * sqrt(d2))


## W29: сдвиг вершины к гребню (как crest_warp_point в ocean_fft.gdshaderinc): g - разность сжатия поверхности
## через шаг (центральная, безразмерная), s - шаг сетки; не дальше CREST_WARP·s.
static func crest_shift(g: Vector2, s: float) -> Vector2:
	return g / maxf(g.length(), 0.2) * CREST_WARP * s
