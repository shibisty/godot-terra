@tool
class_name SurfPhase
extends RefCounted
## SB1 (05.11): поле фазы зыби с рефракцией вокруг камеры - для часов прибоя SurfZone (план shorebreak_hybrid_plan,
## раздел 3.2). Раньше гребни прибоя шли по фазе плоской волны psi = t/T - k0 dot(dir, p) / 2pi (глубоководное k0,
## прямые гребни): на изогнутом берегу обрушение бежало «молнией» вдоль берега, в бухте фаза рвалась между срезами
## двух сторон. Теперь:
##   - эйконал |grad S| = k(h) (дисперсия w^2 = g k tanh(k h)) на сетке N x N узлов с шагом CELL по карте рельефа
##     TerraOceanDepth (мир, float64 -> координаты окна), метод fast sweeping (Zhao 2005: 4 порядка обхода
##     Гаусса-Зейделя, схема Годунова - точна для плоской волны под любым углом); суша (h < H_WET) - лучи не проходят;
##   - граница: узлы краёв окна, через которые волна входит (dot(dir, наружу) < 0): плоская волна на глубине моря
##     h_ref (k_ref = k(h_ref)), S = k_ref dot(dir, p_мир) в верхнем по ходу волн углу окна, дальше вдоль края -
##     интеграл фазы по Снеллиусу (составляющая волнового вектора поперёк края сохраняется, вдоль - из k(h) края):
##     край, пересекающий отмель у берега, получает уже преломлённую фазу (как если бы берег продолжался за
##     окном), а не плоскую волну - иначе её «ранняя» фаза растекалась вдоль берега на сотни метров; за сушей на
##     краю - свободно. В глубокой воде S = k_ref dot(dir, p_мир) при любом окне (пересчёт и сдвиг начала без
##     скачка фазы), у берега - фаза по кратчайшему «волновому» пути (Ферма -> Снеллиус, бухты, мысы);
##   - энергия: поток энергии вдоль лучей сохраняется, div(P n) = 0, n = grad S / |grad S|, P = A^2 c_g / c_g0 -
##     доля ширины лучевой трубки (Kr^2 = P: рефракция без обмеления; обмеление прибоя - в высоте обрушения
##     Komar-Gaughan). Схема - против потока (конечные объёмы, грани по n средней пары), тоже обходами
##     Гаусса-Зейделя. Kr ограничен [KR_MIN, KR_MAX] (каустики у мысов, тень за островом) и размыт (дифракция ~L/2);
##   - выход: S, Kr, grad S в узлах; sample() - билинейно, вне окна / за сушей - плоская волна.
## Пересчёт - в потоке SurfZone (WorkerThreadPool); тяжёлая часть - C++ terracore (TerraCore.surf_phase, тот же
## алгоритм), без библиотеки - GDScript (медленнее в ~50 раз; тесты сверяют обе).

const N := 256                 ## узлов по стороне
const CELL := 8.0              ## м: шаг (как карта рельефа 8 м; окно 2 км)
const H_WET := 0.05            ## м: мельче - суша
const H_MIN := 0.25            ## м: глубина для k на самой мели
const ITERS := 6               ## обходов (по 4 порядка) эйконала, не больше
const P_ITERS := 4             ## обходов переноса энергии
const TOL := 1e-4              ## рад: изменение меньше - сошлось
const KR_MIN := 0.2
const KR_MAX := 1.6
const BLUR := 3                ## проходов [1 4 6 4 1] по каждой оси (размытие Kr ~1.7 узла)
const BIG := 1e30
const G := 9.81
const REBUILD_FRAC := 0.25     ## доля окна: камера ушла от центра поля - пересчёт


## Волновое число k (1/м) на глубине h при частоте omega: Guo 2002 + два шага Ньютона (точность ~1e-9).
static func wavenumber(omega: float, h: float) -> float:
	var hh := maxf(h, H_MIN)
	var x2 := omega * omega * hh / G             # k0 h
	# Guo: kh = x^2 (1 - exp(-x^2.4908))^(-1/2.4908), x = w sqrt(h / g)
	var x := sqrt(x2)
	var kh := x2 * pow(maxf(1.0 - exp(-pow(x, 2.4908)), 1e-12), -1.0 / 2.4908)
	var k := kh / hh
	for it in 2:
		var t := tanh(k * hh)
		var f := G * k * t - omega * omega
		var df := G * t + G * k * hh * (1.0 - t * t)
		k -= f / df
	return k


## Групповая скорость (м/с) на глубине h.
static func group_speed(omega: float, h: float) -> float:
	var hh := maxf(h, H_MIN)
	var k := wavenumber(omega, hh)
	var kh := k * hh
	var nn := 0.5 if kh > 20.0 else 0.5 * (1.0 + 2.0 * kh / sinh(2.0 * kh))
	return omega / k * nn


## Поле фазы: depth - глубина в узлах (n x n, строка - по x; узел (i, j) - мир (x0 + i cell, z0 + j cell)), период
## period (с), направление волн dir. {s, kr, gx, gz (PackedFloat32Array), n, cell, x0, z0, k0, omega, period, dir,
## ms, native, iters}. native = false - только GDScript (тесты сверки).
## h_ref - глубина моря (м): плоская волна границы - на ней (одна на всё море - пересчёт без скачка).
static func solve(depth: PackedFloat32Array, n: int, cell: float, x0: float, z0: float, period: float, dir: Vector2,
		native := true, h_ref := 200.0) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var d := dir.normalized()
	var omega := TAU / maxf(period, 0.5)
	var out := {}
	var c: Object = TerraNative.core() if native else null
	if c != null and c.has_method(&"surf_phase"):
		var prm := PackedFloat64Array([cell, x0, z0, omega, d.x, d.y, ITERS, P_ITERS, TOL, H_WET, H_MIN, KR_MIN, KR_MAX, BLUR, h_ref])
		out = c.call(&"surf_phase", depth, n, prm)
		out["native"] = true
	else:
		out = _solve_gd(depth, n, cell, x0, z0, omega, d, h_ref)
		out["native"] = false
	out.merge({"n": n, "cell": cell, "x0": x0, "z0": z0, "k0": wavenumber(omega, maxf(h_ref, 1.0)), "omega": omega,
		"period": period, "dir": d, "h_ref": h_ref}, true)
	out["ms"] = (Time.get_ticks_usec() - t0) * 0.001
	return out


## Граница: входящие края окна (dot(dir, наружу) < -0.02) - фаза по Снеллиусу от верхнего угла (см. заголовок).
## s, fixed, p0 - на выходе: фаза, 1 у заданных узлов, доля потока энергии (Kr^2 = cos a_ref / cos a по тому же
## Снеллиусу). Как surf_phase.cpp (boundary).
static func _boundary(depth: PackedFloat32Array, n: int, cell: float, x0: float, z0: float, omega: float, d: Vector2,
		k_ref: float, s: PackedFloat64Array, fixed: PackedByteArray, p0: PackedFloat64Array) -> void:
	# края: (начало i, j; шаг вдоль i, j; наружу x, z)
	var edges := [[0, 0, 0, 1, -1.0, 0.0], [n - 1, 0, 0, 1, 1.0, 0.0], [0, 0, 1, 0, 0.0, -1.0], [0, n - 1, 1, 0, 0.0, 1.0]]
	for e in edges:
		var nx: float = e[4]
		var nz: float = e[5]
		var dn := d.x * nx + d.y * nz
		if dn >= -0.02:
			continue
		var i0: int = e[0]
		var j0: int = e[1]
		var di: int = e[2]
		var dj: int = e[3]
		# ход от конца с меньшей dot(dir, p) (верхний по ходу волн)
		var dt := d.x * di + d.y * dj
		if dt < 0.0:
			i0 += di * (n - 1)
			j0 += dj * (n - 1)
			di = -di
			dj = -dj
			dt = -dt
		var qn2 := k_ref * k_ref * dn * dn
		var sgn := 1.0 if dt > 1e-6 else 0.0
		var sv := k_ref * (d.x * (x0 + i0 * cell) + d.y * (z0 + j0 * cell))
		for m in n:
			var i := i0 + di * m
			var j := j0 + dj * m
			var q := j * n + i
			if depth[q] < H_WET:
				break
			if m > 0:
				var hm := 0.5 * (depth[q] + depth[q - dj * n - di])
				var k := wavenumber(omega, hm)
				sv += sgn * sqrt(maxf(k * k - qn2, 0.0)) * cell
			if fixed[q] == 1:
				continue          # угол - от другого края (то же значение в верхнем углу)
			fixed[q] = 1
			s[q] = sv
			var kq := wavenumber(omega, depth[q])
			var qt := sqrt(maxf(kq * kq - qn2, 0.0))
			p0[q] = clampf(dt * kq / maxf(qt, 1e-9), KR_MIN * KR_MIN, KR_MAX * KR_MAX) if sgn > 0.0 else 1.0


static func _solve_gd(depth: PackedFloat32Array, n: int, cell: float, x0: float, z0: float, omega: float, d: Vector2,
		h_ref: float) -> Dictionary:
	var nn := n * n
	var k_ref := wavenumber(omega, maxf(h_ref, 1.0))
	var f := PackedFloat64Array()      # k h - шаг фазы на клетку
	f.resize(nn)
	var s := PackedFloat64Array()
	s.resize(nn)
	var fixed := PackedByteArray()     # 1 - граница, 2 - суша
	fixed.resize(nn)
	for j in n:
		for i in n:
			var q := j * n + i
			var h := depth[q]
			if h < H_WET:
				fixed[q] = 2
				s[q] = BIG
				continue
			f[q] = wavenumber(omega, h) * cell
			s[q] = BIG
	var p := PackedFloat64Array()
	p.resize(nn)
	_boundary(depth, n, cell, x0, z0, omega, d, k_ref, s, fixed, p)
	# --- эйконал: fast sweeping
	var iters := 0
	for it in ITERS:
		iters += 1
		var change := 0.0
		for o in 4:
			var sx := 1 if (o == 0 or o == 3) else -1
			var sz := 1 if o < 2 else -1
			var j := 0 if sz > 0 else n - 1
			for jj in n:
				var i := 0 if sx > 0 else n - 1
				for ii in n:
					var q := j * n + i
					if fixed[q] == 0:
						var a := minf(s[q - 1] if i > 0 else BIG, s[q + 1] if i < n - 1 else BIG)
						var b := minf(s[q - n] if j > 0 else BIG, s[q + n] if j < n - 1 else BIG)
						if a > b:
							var tmp := a
							a = b
							b = tmp
						if a < BIG * 0.5:
							var fq := f[q]
							var v := a + fq if b - a >= fq else 0.5 * (a + b + sqrt(2.0 * fq * fq - (b - a) * (b - a)))
							if v < s[q]:
								if s[q] < BIG * 0.5:
									change = maxf(change, s[q] - v)
								else:
									change = BIG
								s[q] = v
					i += sx
				j += sz
		if change < TOL:
			break
	# --- градиент S (центральные разности; у суши и края - односторонние)
	var gx := PackedFloat64Array()
	var gz := PackedFloat64Array()
	gx.resize(nn)
	gz.resize(nn)
	for j in n:
		for i in n:
			var q := j * n + i
			if s[q] >= BIG * 0.5:
				continue
			var g := _grad(s, n, i, j, cell)
			gx[q] = g.x
			gz[q] = g.y
	# --- перенос энергии: div(P n) = 0, против потока
	for it in P_ITERS:
		for o in 4:
			var sx := 1 if (o == 0 or o == 3) else -1
			var sz := 1 if o < 2 else -1
			var j := 0 if sz > 0 else n - 1
			for jj in n:
				var i := 0 if sx > 0 else n - 1
				for ii in n:
					var q := j * n + i
					if fixed[q] == 0 and s[q] < BIG * 0.5:
						var outf := 0.0
						var inf := 0.0
						for e in 4:
							var di := (1 if e == 0 else (-1 if e == 1 else 0))
							var dj := (1 if e == 2 else (-1 if e == 3 else 0))
							var ni := i + di
							var nj := j + dj
							var mx := gx[q]
							var mz := gz[q]
							var wet := false
							var r := -1
							if ni >= 0 and nj >= 0 and ni < n and nj < n:
								r = nj * n + ni
								wet = s[r] < BIG * 0.5
								if wet:
									mx += gx[r]
									mz += gz[r]
							var ml := sqrt(mx * mx + mz * mz)
							if ml < 1e-12:
								continue
							var un := (mx * di + mz * dj) / ml
							if un > 0.0:
								outf += un
							elif wet:
								inf -= p[r] * un
						if outf > 1e-9:
							p[q] = inf / outf
					i += sx
				j += sz
	# --- Kr, ограничение, размытие (по воде)
	var kr := PackedFloat64Array()
	kr.resize(nn)
	for q in nn:
		kr[q] = clampf(sqrt(maxf(p[q], 0.0)), KR_MIN, KR_MAX) if s[q] < BIG * 0.5 else 0.0
	kr = _blur(kr, s, n)
	var so := PackedFloat32Array()
	var ko := PackedFloat32Array()
	var gxo := PackedFloat32Array()
	var gzo := PackedFloat32Array()
	so.resize(nn)
	ko.resize(nn)
	gxo.resize(nn)
	gzo.resize(nn)
	for q in nn:
		so[q] = s[q]
		ko[q] = kr[q]
		gxo[q] = gx[q]
		gzo[q] = gz[q]
	return {"s": so, "kr": ko, "gx": gxo, "gz": gzo, "iters": iters}


static func _grad(s: PackedFloat64Array, n: int, i: int, j: int, cell: float) -> Vector2:
	var q := j * n + i
	var o := Vector2.ZERO
	for ax in 2:
		var st := 1 if ax == 0 else n
		var lo_ok := (i > 0) if ax == 0 else (j > 0)
		var hi_ok := (i < n - 1) if ax == 0 else (j < n - 1)
		var lo := s[q - st] if lo_ok else BIG
		var hi := s[q + st] if hi_ok else BIG
		var g := 0.0
		if lo < BIG * 0.5 and hi < BIG * 0.5:
			g = (hi - lo) / (2.0 * cell)
		elif hi < BIG * 0.5:
			g = (hi - s[q]) / cell
		elif lo < BIG * 0.5:
			g = (s[q] - lo) / cell
		o[ax] = g
	return o


static func _blur(a: PackedFloat64Array, s: PackedFloat64Array, n: int) -> PackedFloat64Array:
	var w5 := [1.0, 4.0, 6.0, 4.0, 1.0]
	var cur := a
	for pass_i in BLUR:
		for ax in 2:
			var nxt := PackedFloat64Array()
			nxt.resize(n * n)
			for j in n:
				for i in n:
					var q := j * n + i
					if s[q] >= BIG * 0.5:
						continue
					var acc := 0.0
					var ws := 0.0
					for t in 5:
						var ii := i + (t - 2 if ax == 0 else 0)
						var jj := j + (t - 2 if ax == 1 else 0)
						if ii < 0 or jj < 0 or ii >= n or jj >= n:
							continue
						var r := jj * n + ii
						if s[r] >= BIG * 0.5:
							continue
						acc += cur[r] * w5[t]
						ws += w5[t]
					nxt[q] = acc / ws
			cur = nxt
	return cur


## Поле в точке мира (x, z): (S, Kr, dS/dx, dS/dz) - билинейно по узлам воды; вне окна / за сушей - плоская волна.
static func sample(fl: Dictionary, x: float, z: float) -> Vector4:
	var d: Vector2 = fl["dir"]
	var k0: float = fl["k0"]
	var plane := Vector4(k0 * (d.x * x + d.y * z), 1.0, k0 * d.x, k0 * d.y)
	if fl.is_empty() or not fl.has("s"):
		return plane
	var n: int = fl["n"]
	var cell: float = fl["cell"]
	var u := (x - float(fl["x0"])) / cell
	var v := (z - float(fl["z0"])) / cell
	if u < 0.0 or v < 0.0 or u > n - 1 or v > n - 1:
		return plane
	var i := mini(int(u), n - 2)
	var j := mini(int(v), n - 2)
	var fu := u - i
	var fv := v - j
	var s: PackedFloat32Array = fl["s"]
	var kr: PackedFloat32Array = fl["kr"]
	var gx: PackedFloat32Array = fl["gx"]
	var gz: PackedFloat32Array = fl["gz"]
	var acc := Vector4.ZERO
	var ws := 0.0
	for c in 4:
		var q := (j + (c >> 1)) * n + i + (c & 1)
		if s[q] >= BIG * 0.5:
			continue
		var w := (fu if (c & 1) == 1 else 1.0 - fu) * (fv if (c >> 1) == 1 else 1.0 - fv)
		if w <= 0.0:
			continue
		acc += Vector4(s[q], kr[q], gx[q], gz[q]) * w
		ws += w
	if ws < 1e-6:
		return plane
	return acc / ws


## Глубины в узлах окна по функции depth_fn(x, z) координат сцены; окно - мир (x0, z0) = сцена + off.
static func depth_grid(depth_fn: Callable, n: int, cell: float, x0: float, z0: float, off: Vector2) -> PackedFloat32Array:
	var o := PackedFloat32Array()
	o.resize(n * n)
	for j in n:
		for i in n:
			o[j * n + i] = depth_fn.call(x0 + i * cell - off.x, z0 + j * cell - off.y)
	return o


## Угол окна для центра c (мир): кратен 4 шагам (сдвиги окна - целыми узлами, тот же узор узлов).
static func corner_for(c: float, n: int, cell: float) -> float:
	return snappedf(c - 0.5 * (n - 1) * cell, cell * 4.0)


## Картинка поля для шейдера моря (отладка изолиний): RGBAF (S, Kr, dS/dx, dS/dz); суша - плоская волна, Kr = 0.
static func image(fl: Dictionary) -> Image:
	var n: int = fl["n"]
	var s: PackedFloat32Array = fl["s"]
	var kr: PackedFloat32Array = fl["kr"]
	var gx: PackedFloat32Array = fl["gx"]
	var gz: PackedFloat32Array = fl["gz"]
	var d: Vector2 = fl["dir"]
	var k0: float = fl["k0"]
	var cell: float = fl["cell"]
	var f := PackedFloat32Array()
	f.resize(n * n * 4)
	for j in n:
		for i in n:
			var q := j * n + i
			if s[q] >= BIG * 0.5:
				f[q * 4] = k0 * (d.x * (float(fl["x0"]) + i * cell) + d.y * (float(fl["z0"]) + j * cell))
				continue
			f[q * 4] = s[q]
			f[q * 4 + 1] = kr[q]
			f[q * 4 + 2] = gx[q]
			f[q * 4 + 3] = gz[q]
	return Image.create_from_data(n, n, false, Image.FORMAT_RGBAF, f.to_byte_array())
