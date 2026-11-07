@tool
class_name TerraWaterFlood
extends RefCounted
## WT3-WT5: заполнение водой по сетке высот (TerraWaterGrid или массив n×m) - чистые функции, потокобезопасны.
## - flood: «залить отсюда» - связная (4 соседа) область ниже уровня от точки, в пределах радиуса (озеро, пруд);
## - spill_level: уровень перелива котловины точки - вода растёт от точки, пока не найдёт перевал (очередь по высоте
##   от точки: высота воды - наибольшая пройденная; первая клетка ниже неё - за перевалом);
## - fill_depressions: Priority-Flood (Barnes et al. 2014) - поверхность заполненных впадин (сток к краю окна);
## - depressions / puddles: впадины (связные клетки, где заполнение выше рельефа) с глубиной, площадью и уровнем
##   перелива: авто-озёра «впадины глубже X» и лужи в мелких впадинах;
## - mesh_arrays: меш воды по маске - квадраты сетки, где мокрый хоть один угол (сухие углы - под рельефом, урез -
##   пересечение плоскости воды с землёй), вершина: цвет r - глубина, a - край (мокрая вершина на краю маски - 0).

const WET_EPS := 1e-4
const DX4: Array[int] = [1, -1, 0, 0]
const DZ4: Array[int] = [0, 0, 1, -1]
const DX8: Array[int] = [1, -1, 0, 0, 1, 1, -1, -1]
const DZ8: Array[int] = [0, 0, 1, -1, 1, -1, 1, -1]


# ---------------- очередь по высоте (двоичная куча) ----------------

class Heap:
	var keys := PackedFloat32Array()
	var vals := PackedInt32Array()
	var n := 0

	func push(k: float, v: int) -> void:
		if n >= keys.size():
			keys.resize(maxi(64, n * 2))
			vals.resize(maxi(64, n * 2))
		var i := n
		n += 1
		while i > 0:
			var p := (i - 1) >> 1
			if keys[p] <= k:
				break
			keys[i] = keys[p]
			vals[i] = vals[p]
			i = p
		keys[i] = k
		vals[i] = v

	## Вершина: [ключ, значение] - снять pop().
	func top_key() -> float:
		return keys[0]

	func pop() -> int:
		var out := vals[0]
		n -= 1
		if n == 0:
			return out
		var k := keys[n]
		var v := vals[n]
		var i := 0
		while true:
			var c := 2 * i + 1
			if c >= n:
				break
			if c + 1 < n and keys[c + 1] < keys[c]:
				c += 1
			if keys[c] >= k:
				break
			keys[i] = keys[c]
			vals[i] = vals[c]
			i = c
		keys[i] = k
		vals[i] = v
		return out


# ---------------- залить от точки ----------------

## Маска (1 - вода): клетки, связанные с seed через клетки ниже level, не дальше radius клеток от seed. Точка выше
## уровня - пустая маска. NaN - стена.
static func flood(h: PackedFloat32Array, nx: int, nz: int, seed: Vector2i, level: float,
		radius := INF) -> PackedByteArray:
	var m := PackedByteArray()
	m.resize(nx * nz)
	if seed.x < 0 or seed.y < 0 or seed.x >= nx or seed.y >= nz:
		return m
	var s := seed.y * nx + seed.x
	if not (h[s] < level):
		return m
	var r2 := radius * radius
	var stack := PackedInt32Array([s])
	m[s] = 1
	while not stack.is_empty():
		var k := stack[stack.size() - 1]
		stack.resize(stack.size() - 1)
		var i := k % nx
		var j := k / nx
		for d in 4:
			var ii: int = i + DX4[d]
			var jj: int = j + DZ4[d]
			if ii < 0 or jj < 0 or ii >= nx or jj >= nz:
				continue
			var kk := jj * nx + ii
			if m[kk] != 0 or not (h[kk] < level):
				continue
			if r2 < INF and float((ii - seed.x) * (ii - seed.x) + (jj - seed.y) * (jj - seed.y)) > r2:
				continue
			m[kk] = 1
			stack.append(kk)
	return m


## Уровень перелива котловины точки seed: {level, open (дошли до края окна / радиуса, перевал не найден), outlet
## (клетка перевала), bottom (дно - высота seed)}. Вода растёт от seed по очереди высот; дно котловины не обязательно
## под seed - сначала спускаемся к дну (клетки ниже текущего уровня до первого подъёма разрешены, пока уровень
## воды - высота seed).
static func spill_level(h: PackedFloat32Array, nx: int, nz: int, seed: Vector2i, radius := INF) -> Dictionary:
	var out := {"level": NAN, "open": true, "outlet": seed, "bottom": NAN}
	if seed.x < 0 or seed.y < 0 or seed.x >= nx or seed.y >= nz:
		return out
	var s := descend(h, nx, nz, seed)
	var sc := Vector2i(s % nx, s / nx)
	out["bottom"] = h[s]
	var seen := PackedByteArray()
	seen.resize(nx * nz)
	var q := Heap.new()
	q.push(h[s], s)
	seen[s] = 1
	var r2 := radius * radius
	var w := h[s]
	while q.n > 0:
		var hk := q.top_key()
		var k := q.pop()
		if hk < w - WET_EPS:
			# спуск за перевалом: уровень перелива - w
			out["level"] = w
			out["open"] = false
			return out
		if hk > w:
			w = hk
			out["outlet"] = Vector2i(k % nx, k / nx)
		var i := k % nx
		var j := k / nx
		for d in 4:
			var ii: int = i + DX4[d]
			var jj: int = j + DZ4[d]
			if ii < 0 or jj < 0 or ii >= nx or jj >= nz \
					or float((ii - sc.x) * (ii - sc.x) + (jj - sc.y) * (jj - sc.y)) > r2:
				# край окна: перевал не найден - озеро «открыто», уровень - текущий
				out["level"] = w
				out["open"] = true
				return out
			var kk := jj * nx + ii
			if seen[kk] != 0 or is_nan(h[kk]):
				continue
			seen[kk] = 1
			q.push(h[kk], kk)
	out["level"] = w
	return out


## Спуск от клетки к местному дну (по крутейшему соседу); индекс клетки.
static func descend(h: PackedFloat32Array, nx: int, nz: int, c: Vector2i) -> int:
	var k := c.y * nx + c.x
	for it in nx * nz:
		var i := k % nx
		var j := k / nx
		var best := k
		for d in 8:
			var ii: int = i + DX8[d]
			var jj: int = j + DZ8[d]
			if ii < 0 or jj < 0 or ii >= nx or jj >= nz:
				continue
			var kk := jj * nx + ii
			if h[kk] < h[best]:
				best = kk
		if best == k:
			return k
		k = best
	return k


# ---------------- впадины ----------------

## Priority-Flood: высоты с заполненными впадинами (вода уходит к краю окна; NaN - как край).
static func fill_depressions(h: PackedFloat32Array, nx: int, nz: int) -> PackedFloat32Array:
	var f := h.duplicate()
	var seen := PackedByteArray()
	seen.resize(nx * nz)
	var q := Heap.new()
	for j in nz:
		for i in nx:
			var k := j * nx + i
			if is_nan(h[k]):
				seen[k] = 1
				continue
			var edge := i == 0 or j == 0 or i == nx - 1 or j == nz - 1
			if not edge:
				for d in 4:
					var ii: int = i + DX4[d]
					var jj: int = j + DZ4[d]
					if is_nan(h[jj * nx + ii]):
						edge = true
						break
			if edge:
				seen[k] = 1
				q.push(h[k], k)
	while q.n > 0:
		var k := q.pop()
		var fk := f[k]
		var i := k % nx
		var j := k / nx
		for d in 4:
			var ii: int = i + DX4[d]
			var jj: int = j + DZ4[d]
			if ii < 0 or jj < 0 or ii >= nx or jj >= nz:
				continue
			var kk := jj * nx + ii
			if seen[kk] != 0:
				continue
			seen[kk] = 1
			if f[kk] < fk:
				f[kk] = fk
			q.push(f[kk], kk)
	return f


## Впадины окна: [{cells: PackedInt32Array, spill (уровень перелива), bottom, depth (наибольшая), area м²,
## deepest (индекс клетки)}] - связные (4 соседа) клетки, где заполнение выше рельефа больше WET_EPS.
static func depressions(h: PackedFloat32Array, nx: int, nz: int, step: float) -> Array:
	var f := fill_depressions(h, nx, nz)
	var lab := PackedInt32Array()
	lab.resize(nx * nz)
	lab.fill(-1)
	var out := []
	for k0 in nx * nz:
		if lab[k0] >= 0 or is_nan(h[k0]) or f[k0] - h[k0] <= WET_EPS:
			continue
		var id := out.size()
		var cells := PackedInt32Array()
		var stack := PackedInt32Array([k0])
		lab[k0] = id
		var spill := -INF
		var bottom := INF
		var deepest := k0
		while not stack.is_empty():
			var k := stack[stack.size() - 1]
			stack.resize(stack.size() - 1)
			cells.append(k)
			spill = maxf(spill, f[k])
			if h[k] < bottom:
				bottom = h[k]
				deepest = k
			var i := k % nx
			var j := k / nx
			for d in 4:
				var ii: int = i + DX4[d]
				var jj: int = j + DZ4[d]
				if ii < 0 or jj < 0 or ii >= nx or jj >= nz:
					continue
				var kk := jj * nx + ii
				if lab[kk] >= 0 or is_nan(h[kk]) or f[kk] - h[kk] <= WET_EPS:
					continue
				lab[kk] = id
				stack.append(kk)
		out.append({"cells": cells, "spill": spill, "bottom": bottom, "depth": spill - bottom,
			"area": cells.size() * step * step, "deepest": deepest})
	return out


## Лужи окна: мелкие впадины (глубина min_depth..max_depth, площадь до max_area м²), налитые на долю fill от дна до
## перелива. [{cells (мокрые клетки), level, bottom, spill, area (мокрая), depth}]; fill <= 0 - нет луж.
static func puddles(h: PackedFloat32Array, nx: int, nz: int, step: float, min_depth: float, max_depth: float,
		max_area: float, fill: float) -> Array:
	var out := []
	if fill <= 0.0:
		return out
	for dp in depressions(h, nx, nz, step):
		var dd: float = dp["depth"]
		if dd < min_depth or dd > max_depth or float(dp["area"]) > max_area:
			continue
		var bottom: float = dp["bottom"]
		var lvl := bottom + (float(dp["spill"]) - bottom) * clampf(fill, 0.0, 1.0)
		var wet := PackedInt32Array()
		for k in dp["cells"]:
			if h[k] < lvl:
				wet.append(k)
		if wet.is_empty():
			continue
		out.append({"cells": wet, "level": lvl, "bottom": bottom, "spill": dp["spill"],
			"area": wet.size() * step * step, "depth": lvl - bottom})
	return out


## Число мокрых клеток маски.
static func count(m: PackedByteArray) -> int:
	var c := 0
	for v in m:
		c += v
	return c


## Протяжённость маски по 16 направлениям (м): разгон ветра по воде (TerraLake.fetch_m).
static func extents(m: PackedByteArray, nx: int, nz: int, step: float) -> PackedFloat32Array:
	var lo := PackedFloat32Array()
	var hi := PackedFloat32Array()
	lo.resize(16)
	hi.resize(16)
	lo.fill(INF)
	hi.fill(-INF)
	var dirs := []
	for d in 16:
		var a := TAU * d / 16.0
		dirs.append(Vector2(cos(a), sin(a)))
	for k in nx * nz:
		if m[k] == 0:
			continue
		var p := Vector2(k % nx, k / nx) * step
		for d in 16:
			var s: float = p.dot(dirs[d])
			lo[d] = minf(lo[d], s)
			hi[d] = maxf(hi[d], s)
	var e := PackedFloat32Array()
	e.resize(16)
	for d in 16:
		e[d] = maxf(hi[d] - lo[d] + step, 0.0) if hi[d] >= lo[d] else 0.0
	return e


# ---------------- меш ----------------

## Массивы меша воды по маске: квадраты сетки, где мокрый хоть один угол; вершины на высоте level (своя у каждой
## клетки - levels, иначе общий), в осях рельефа. Цвет: r - глубина (уровень - рельеф, >= 0), g - пена, b - скорость,
## a - край (мокрая вершина на краю маски - 0, иначе 1). Возврат - Mesh.ARRAY_MAX массивов или пусто.
static func mesh_arrays(g: TerraWaterGrid, m: PackedByteArray, level: float,
		levels := PackedFloat32Array()) -> Array:
	var nx := g.nx
	var nz := g.nz
	var quad := PackedByteArray()
	quad.resize(nx * nz)
	var nq := 0
	for j in nz - 1:
		for i in nx - 1:
			var k := j * nx + i
			if m[k] != 0 or m[k + 1] != 0 or m[k + nx] != 0 or m[k + nx + 1] != 0:
				quad[k] = 1
				nq += 1
	if nq == 0:
		return []
	var vid := PackedInt32Array()
	vid.resize(nx * nz)
	vid.fill(-1)
	var verts := PackedVector3Array()
	var cols := PackedColorArray()
	var norms := PackedVector3Array()
	var idx := PackedInt32Array()
	var per := levels.size() == nx * nz
	for j in nz:
		for i in nx:
			var k := j * nx + i
			# вершина нужна, если её касается квадрат
			var used := false
			var all_q := true
			for d in 4:
				var qi := i - (d & 1)
				var qj := j - (d >> 1)
				var q := qi >= 0 and qj >= 0 and qi < nx - 1 and qj < nz - 1 and quad[qj * nx + qi] != 0
				used = used or q
				all_q = all_q and q
			if not used:
				continue
			var lv := levels[k] if per else level
			vid[k] = verts.size()
			var hk := g.h[k]
			var dep := lv - hk if not is_nan(hk) else 0.0
			var edge := 0.0 if (m[k] != 0 and not all_q) else 1.0
			verts.append(Vector3(g.x0 + i * g.step, lv, g.z0 + j * g.step))
			cols.append(Color(maxf(dep, 0.0), 0.0, 0.0, edge))
			norms.append(Vector3.UP)
	for j in nz - 1:
		for i in nx - 1:
			var k := j * nx + i
			if quad[k] == 0:
				continue
			var a := vid[k]
			var b := vid[k + 1]
			var c := vid[k + nx]
			var d := vid[k + nx + 1]
			# лицом вверх (обход по часовой сверху)
			idx.append_array([a, b, c, b, d, c])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_INDEX] = idx
	return arr
