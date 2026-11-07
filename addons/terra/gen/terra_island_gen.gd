@tool
class_name TerraIslandGen
extends RefCounted
## TS4: перенос генератора острова T1 из ship-simulator (scripts/land/island_gen.gd) — алгоритм без изменений
## (то же зерно → тот же остров: FastNoiseLite Godot, RandomNumberGenerator); переименован класс. Сверка с
## оригиналом — tests/unit/test_island.gd (эталонные высоты оригинала, tests/data/island_t1_ref.json).
## T1: процедурный остров по зерну (детерминированно; CPU, один раз в рабочем потоке - Island.generate_async).
## Стадии (время - в TerraIslandField.stats):
##  1) грубая сетка M x M (40 м): форма - радиальная маска с искажением (domain warp) и fBm, бухта (впадина с
##     узким входом между двумя мысами) - маска суши; знаковое расстояние до берега (две проходки chamfer 3-4);
##  2) рельеф на грубой сетке: берег (пляж / клиф по шуму и у мысов), холмы (fBm), горы (ridged) к центру,
##     город - ровная площадка у бухты; эрозия: термическая (осыпание круче ~33°) + дешёвая гидравлическая
##     (сток по D8 с накоплением площади, врезание A^0.5 S) - только суша; разница «после - до» идёт дальше;
##  3) тонкая сетка N x N (10 м): грубые поля билинейно + детальный fBm (один вызов шума на точку; береговая
##     линия тоже от него), подводный склон по расстоянию от берега: пляж -> шельф (~60 м за 1.8 км) -> склон,
##     у клифов круче, банки и отмели на шельфе (до -3 м); вес острова к краю карты (TerraIslandField.edge_weight);
##  4) биомы на грубой сетке по высоте, уклону, влажности (наветренная сторона и высота - влажнее, за горами -
##     сухо), шуму: пляж (и песчаное дно), пустыня, степь, лес, горы (скалы, клифы), снег, город; плавные веса.

const M := TerraIslandField.BN        ## грубая сетка = сетка биомов (257, 40 м)
const CC := TerraIslandField.BCELL    ## 40 м
const FN := TerraIslandField.N
const FC := TerraIslandField.CELL


## Остров по зерну (локальные координаты карты; TerraIslandField.origin задаёт место в мире).
static func generate(p_seed: int) -> TerraIslandField:
	var t0 := Time.get_ticks_usec()
	var f := TerraIslandField.new()
	f.seed = p_seed
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(p_seed) ^ 0x51AD
	# параметры острова
	f.radius = rng.randf_range(2000.0, 3100.0)
	var aspect := rng.randf_range(0.68, 1.0)
	var rot := rng.randf_range(0.0, TAU)
	var bay_ang := rng.randf_range(0.0, TAU)
	f.bay_dir = Vector2(cos(bay_ang), sin(bay_ang))
	f.peak = rng.randf_range(450.0, 1500.0)
	f.snowline = rng.randf_range(950.0, 1250.0)
	var wa := rng.randf_range(0.0, TAU)
	f.wind = Vector2(cos(wa), sin(wa))
	var hills := rng.randf_range(50.0, 160.0)
	var cliff_h := rng.randf_range(18.0, 55.0)
	var R := f.radius
	var c := f.center
	f.bay_center = c + f.bay_dir * R * 0.74
	f.town = f.bay_center - f.bay_dir * (R * 0.3 + 220.0)
	var bperp := Vector2(-f.bay_dir.y, f.bay_dir.x)
	var cape_side := 1.0 if rng.randf() < 0.5 else -1.0
	f.lighthouse = f.bay_center + f.bay_dir * R * 0.36 + bperp * cape_side * R * 0.21

	var nw1 := _noise(p_seed, 1, 1.0 / 2600.0, 3)
	var nw2 := _noise(p_seed, 2, 1.0 / 2600.0, 3)
	var ncont := _noise(p_seed, 3, 1.0 / 1700.0, 4)
	var ncliff := _noise(p_seed, 4, 1.0 / 900.0, 2)
	var nhill := _noise(p_seed, 5, 1.0 / 1100.0, 4)
	var nmtn := _noise(p_seed, 6, 1.0 / 2000.0, 5)
	nmtn.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	var nmask := _noise(p_seed, 7, 1.0 / 2400.0, 2)
	var nshoal := _noise(p_seed, 8, 1.0 / 700.0, 3)
	var nmoist := _noise(p_seed, 9, 1.0 / 1500.0, 3)
	var ndet := _noise(p_seed, 10, 1.0 / 420.0, 5)
	var nsnow := _noise(p_seed, 11, 1.0 / 600.0, 2)

	# ---- 1) форма на грубой сетке
	var mm := M * M
	var e_c := PackedFloat32Array()
	e_c.resize(mm)
	var cliff_c := PackedFloat32Array()
	cliff_c.resize(mm)
	var cs := cos(rot)
	var sn := sin(rot)
	for j in M:
		for i in M:
			var p := Vector2(i * CC, j * CC)
			var pw := p + Vector2(nw1.get_noise_2d(p.x, p.y), nw2.get_noise_2d(p.x, p.y)) * 650.0
			var q := pw - c
			var qr := Vector2(q.x * cs - q.y * sn, q.x * sn + q.y * cs)
			var r := Vector2(qr.x, qr.y / aspect).length() / R
			var e := (1.0 - r) * 1.7 + 0.5 * ncont.get_noise_2d(pw.x, pw.y)
			# бухта: впадина (широкий бассейн) + узкий вход к морю + два мыса по сторонам входа
			var d := p - f.bay_center
			var al := d.dot(f.bay_dir)
			var ac := d.dot(bperp)
			e -= 2.4 * exp(-pow(al / (R * 0.3), 2.0) - pow(ac / (R * 0.19), 2.0))
			e -= 1.8 * exp(-pow((al - R * 0.34) / (R * 0.28), 2.0) - pow(ac / (R * 0.065), 2.0))
			# мысы - гряды вдоль бортов бухты от берега острова к входу (не отрываются в островки)
			var cape := exp(-pow((al - R * 0.16) / (R * 0.22), 2.0) - pow((absf(ac) - R * 0.21) / (R * 0.075), 2.0))
			e += 1.2 * cape
			var k := j * M + i
			e_c[k] = e
			cliff_c[k] = clampf(smoothstep(0.25, 0.6, ncliff.get_noise_2d(p.x, p.y)) + cape * 0.9, 0.0, 1.0)
	var t1 := Time.get_ticks_usec()
	var sd_c := _signed_distance(e_c, M, CC)
	var t2 := Time.get_ticks_usec()

	# ---- 2) рельеф на грубой сетке
	var inland_c := PackedFloat32Array()
	inland_c.resize(mm)
	var shoal_c := PackedFloat32Array()
	shoal_c.resize(mm)
	var h_c := PackedFloat32Array()
	h_c.resize(mm)
	for j in M:
		for i in M:
			var k := j * M + i
			var p := Vector2(i * CC, j * CC)
			var sd := sd_c[k]
			var tw := town_weight(f, p)
			var inl := 0.0
			if sd > 0.0:
				var hh := hills * (0.55 + 0.45 * nhill.get_noise_2d(p.x, p.y)) * smoothstep(0.0, 1000.0, sd)
				var mmask := smoothstep(250.0, 1300.0, sd) * clampf(0.65 + 0.5 * nmask.get_noise_2d(p.x, p.y), 0.0, 1.0)
				var ridge := clampf(nmtn.get_noise_2d(p.x, p.y) * 0.5 + 0.5, 0.0, 1.0)
				var hm := f.peak * pow(ridge, 1.35) * mmask
				inl = (hh + hm) * (1.0 - 0.92 * tw)
			inland_c[k] = inl
			shoal_c[k] = smoothstep(0.66, 0.9, nshoal.get_noise_2d(p.x, p.y) * 0.5 + 0.5)
			h_c[k] = coast_height(sd, cliff_c[k] * (1.0 - tw), cliff_h) + inl if sd > 0.0 else under_height(-sd, cliff_c[k], 0.0)
	var h0 := h_c.duplicate()
	_thermal(h_c, M, CC, 10)
	_stream_incision(h_c, sd_c, M, CC, 3)
	_thermal(h_c, M, CC, 3)
	# эрозия - разница к рельефу (дальше прибавляется к тонкой сетке); город не размывается
	var dz_c := PackedFloat32Array()
	dz_c.resize(mm)
	for k in mm:
		dz_c[k] = (h_c[k] - h0[k]) if sd_c[k] > 0.0 else 0.0
	var t3 := Time.get_ticks_usec()

	# ---- 3) тонкая сетка: блоками 4 x 4 (тонкая точка = 4 x грубая). Блок дальше 0.9 км от берега - билинейно
	# по грубому профилю дна (без шума - не видно), остальные - по точкам: шум, урез, профиль берега/дна
	var n := FN
	f.heights.resize(n * n)
	var hx := f.heights
	var hd_c := PackedFloat32Array()
	hd_c.resize(mm)
	for k in mm:
		hd_c[k] = minf(under_height(maxf(-sd_c[k], 0.0), cliff_c[k], shoal_c[k]), -0.05)
	var town_box := Rect2(f.town - Vector2.ONE * f.town_radius, Vector2.ONE * f.town_radius * 2.0)
	var fr := PackedFloat32Array([0.0, 0.25, 0.5, 0.75, 1.0])
	for jz in M - 1:
		var nz := 5 if jz == M - 2 else 4
		for ix in M - 1:
			var nxb := 5 if ix == M - 2 else 4
			var k := jz * M + ix
			var s00 := sd_c[k]
			var s10 := sd_c[k + 1]
			var s01 := sd_c[k + M]
			var s11 := sd_c[k + M + 1]
			if maxf(maxf(s00, s10), maxf(s01, s11)) < -900.0:
				var a00 := hd_c[k]
				var a10 := hd_c[k + 1]
				var a01 := hd_c[k + M]
				var a11 := hd_c[k + M + 1]
				for bz in nz:
					var tz := fr[bz]
					var ha := lerpf(a00, a01, tz)
					var hb := lerpf(a10, a11, tz)
					var row := (jz * 4 + bz) * n + ix * 4
					for bx in nxb:
						hx[row + bx] = lerpf(ha, hb, fr[bx])
				continue
			for bz in nz:
				var tz := fr[bz]
				var zi := jz * 4 + bz
				var lz := zi * FC
				var row := zi * n
				for bx in nxb:
					var tx := fr[bx]
					var xi := ix * 4 + bx
					var w00 := (1.0 - tx) * (1.0 - tz)
					var w10 := tx * (1.0 - tz)
					var w01 := (1.0 - tx) * tz
					var w11 := tx * tz
					var sd := s00 * w00 + s10 * w10 + s01 * w01 + s11 * w11
					var lx := xi * FC
					var cl := cliff_c[k] * w00 + cliff_c[k + 1] * w10 + cliff_c[k + M] * w01 + cliff_c[k + M + 1] * w11
					var nd := ndet.get_noise_2d(lx, lz)
					var tw := 0.0
					if town_box.has_point(Vector2(lx, lz)):
						tw = town_weight(f, Vector2(lx, lz))
					var sdf := sd + 55.0 * nd * (1.0 - 0.75 * tw)
					var h: float
					if sdf > 0.0:
						var inl := inland_c[k] * w00 + inland_c[k + 1] * w10 + inland_c[k + M] * w01 + inland_c[k + M + 1] * w11
						var dz := dz_c[k] * w00 + dz_c[k + 1] * w10 + dz_c[k + M] * w01 + dz_c[k + M + 1] * w11
						var det := (2.5 + 0.07 * inl) * nd * (1.0 - 0.85 * tw) * smoothstep(0.0, 60.0, sdf)
						h = maxf(coast_height(sdf, cl * (1.0 - tw), cliff_h) + inl + dz + det, 0.05)
					else:
						var sh := shoal_c[k] * w00 + shoal_c[k + 1] * w10 + shoal_c[k + M] * w01 + shoal_c[k + M + 1] * w11
						h = minf(under_height(-sdf, cl, sh) + 1.2 * nd * smoothstep(0.0, 300.0, -sdf), -0.05)
					hx[row + xi] = h
	var t4 := Time.get_ticks_usec()

	# ---- 4) биомы (точка биома = тонкая точка 4i, 4j; уклон - по тонкой сетке на +-20 м)
	f.biome.resize(mm * TerraIslandField.BIOME_CH)
	var bw := PackedFloat32Array()
	bw.resize(TerraIslandField.BIOMES.size())
	f.peak = 0.0
	var st := (n - 1) / (M - 1)
	for j in M:
		var fz := mini(j * st, n - 1)
		var za := maxi(fz - 2, 0)
		var zb := mini(fz + 2, n - 1)
		for i in M:
			var fx := mini(i * st, n - 1)
			var xa := maxi(fx - 2, 0)
			var xb := mini(fx + 2, n - 1)
			var h := hx[fz * n + fx]
			f.peak = maxf(f.peak, h)
			var gx := (hx[fz * n + xb] - hx[fz * n + xa]) / ((xb - xa) * FC)
			var gz := (hx[zb * n + fx] - hx[za * n + fx]) / ((zb - za) * FC)
			var slope := sqrt(gx * gx + gz * gz)
			_biome_weights(f, Vector2(i * CC, j * CC), h, slope, h_c, nmoist, nsnow, bw)
			var o := (j * M + i) * TerraIslandField.BIOME_CH
			for b in bw.size():
				f.biome[o + b] = clampi(int(roundf(bw[b] * 255.0)), 0, 255)
	_place_lighthouse(f)
	var t5 := Time.get_ticks_usec()
	f.stats = {"shape_ms": (t1 - t0) / 1000.0, "distance_ms": (t2 - t1) / 1000.0, "relief_erosion_ms": (t3 - t2) / 1000.0,
		"fine_ms": (t4 - t3) / 1000.0, "biomes_ms": (t5 - t4) / 1000.0, "total_ms": (t5 - t0) / 1000.0,
		"land_fraction": f.land_fraction()}
	return f


## Радиус берега острова по зерну (первое число генератора - как в generate), м: чтобы поставить остров заранее.
static func radius_for(p_seed: int) -> float:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(p_seed) ^ 0x51AD
	return rng.randf_range(2000.0, 3100.0)


static func _noise(p_seed: int, k: int, freq: float, octaves: int) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.seed = (p_seed * 7919 + k * 104729) & 0x7FFFFFFF
	n.frequency = freq
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = octaves
	return n


## Вес города (0..1) в локальной точке.
static func town_weight(f: TerraIslandField, p: Vector2) -> float:
	return 1.0 - smoothstep(f.town_radius * 0.6, f.town_radius, p.distance_to(f.town))


## Подъём берега от уреза (sd - расстояние вглубь суши, м): пляж (до ~4 м за 200 м) или клиф (cliff_h за ~50 м).
static func coast_height(sd: float, cliff: float, cliff_h: float) -> float:
	var beach := 4.0 * (1.0 - exp(-sd / 90.0)) + 0.006 * sd
	var cl := cliff_h * (1.0 - exp(-sd / 22.0)) + 0.01 * sd
	return lerpf(beach, cl, clampf(cliff, 0.0, 1.0))


## Подводный склон (s - расстояние от уреза в море, м): пляж -> шельф (~60 м за 1.8 км) -> материковый склон;
## у клифов круче у берега; shoal (0..1) - банка: дно поднимается к -3 м (только на шельфе).
static func under_height(s: float, cliff: float, shoal: float) -> float:
	var base := 45.0 * (1.0 - exp(-s / 700.0)) + 0.012 * s + 0.25 * maxf(s - 1800.0, 0.0)
	base += clampf(cliff, 0.0, 1.0) * 22.0 * (1.0 - exp(-s / 60.0))
	var h := -minf(base, 1500.0)
	if shoal > 0.0:
		var on_shelf := smoothstep(250.0, 600.0, s) * (1.0 - smoothstep(1500.0, 2100.0, s))
		h = lerpf(h, minf(-3.0, h * 0.25), shoal * on_shelf)
	return h


## Знаковое расстояние до берега (м, суша > 0) по полю e (суша - e > 0): chamfer 3-4, две проходки на сторону.
static func _signed_distance(e: PackedFloat32Array, m: int, cell: float) -> PackedFloat32Array:
	var din := _chamfer(e, m, true)
	var dout := _chamfer(e, m, false)
	var out := PackedFloat32Array()
	out.resize(m * m)
	var k := cell / 3.0
	for i in m * m:
		# половина клетки - урез между точками разного знака
		out[i] = (din[i] - 1.5) * k if e[i] > 0.0 else -(dout[i] - 1.5) * k
	return out


## Расстояние (в единицах chamfer, 3 на клетку) от каждой точки до ближайшей точки другого знака.
## land = true: для суши до моря (море - источник 0), иначе для моря до суши.
static func _chamfer(e: PackedFloat32Array, m: int, land: bool) -> PackedFloat32Array:
	var d := PackedFloat32Array()
	d.resize(m * m)
	var big := 1e9
	for i in m * m:
		var is_land := e[i] > 0.0
		d[i] = big if is_land == land else 0.0
	# прямой проход
	for j in m:
		for i in m:
			var k := j * m + i
			var v := d[k]
			if v == 0.0:
				continue
			if i > 0:
				v = minf(v, d[k - 1] + 3.0)
			if j > 0:
				v = minf(v, d[k - m] + 3.0)
				if i > 0:
					v = minf(v, d[k - m - 1] + 4.0)
				if i < m - 1:
					v = minf(v, d[k - m + 1] + 4.0)
			d[k] = v
	# обратный
	for j in range(m - 1, -1, -1):
		for i in range(m - 1, -1, -1):
			var k := j * m + i
			var v := d[k]
			if v == 0.0:
				continue
			if i < m - 1:
				v = minf(v, d[k + 1] + 3.0)
			if j < m - 1:
				v = minf(v, d[k + m] + 3.0)
				if i < m - 1:
					v = minf(v, d[k + m + 1] + 4.0)
				if i > 0:
					v = minf(v, d[k + m - 1] + 4.0)
			d[k] = v
	# нет ни одной точки другого знака - вся карта одного вида
	for i in m * m:
		if d[i] >= big * 0.5:
			d[i] = float(m) * 3.0
	return d


## Термическая эрозия (только суша): крутизна к соседу (4-связно) больше talus - половина избытка осыпается.
static func _thermal(h: PackedFloat32Array, m: int, cell: float, iters: int) -> void:
	var talus := tan(deg_to_rad(33.0)) * cell
	for it in iters:
		for j in range(1, m - 1):
			for i in range(1, m - 1):
				var k := j * m + i
				var hk := h[k]
				if hk <= 0.5:
					continue
				var lo := k
				var dmax := talus
				var dd := hk - h[k - 1]
				if dd > dmax:
					dmax = dd
					lo = k - 1
				dd = hk - h[k + 1]
				if dd > dmax:
					dmax = dd
					lo = k + 1
				dd = hk - h[k - m]
				if dd > dmax:
					dmax = dd
					lo = k - m
				dd = hk - h[k + m]
				if dd > dmax:
					dmax = dd
					lo = k + m
				if lo != k:
					var mv := (dmax - talus) * 0.25
					h[k] = hk - mv
					h[lo] = h[lo] + mv


## Дешёвая гидравлическая эрозия: сток по D8 (к самому низкому из 8 соседей), площадь водосбора A (клеток) от
## вершин к низу (сортировка по высоте), врезание K A^0.5 S за итерацию (не ниже приёмника и не в море).
static func _stream_incision(h: PackedFloat32Array, sd: PackedFloat32Array, m: int, cell: float, iters: int) -> void:
	var mm := m * m
	var off := [-1, 1, -m, m, -m - 1, -m + 1, m - 1, m + 1]
	var dist := [1.0, 1.0, 1.0, 1.0, 1.4142, 1.4142, 1.4142, 1.4142]
	var recv := PackedInt32Array()
	recv.resize(mm)
	var area := PackedFloat32Array()
	area.resize(mm)
	var keys := PackedInt64Array()
	keys.resize(mm)
	for it in iters:
		for k in mm:
			keys[k] = (int((h[k] + 4000.0) * 100.0) << 20) | k
		keys.sort()
		for k in mm:
			area[k] = 1.0
			recv[k] = -1
		# приёмники
		for j in range(1, m - 1):
			for i in range(1, m - 1):
				var k := j * m + i
				if sd[k] <= 0.0:
					continue
				var best := 0.0
				for o in 8:
					var s: float = (h[k] - h[k + off[o]]) / (dist[o] * cell)
					if s > best:
						best = s
						recv[k] = k + off[o]
		# площадь: от высоких к низким
		for q in range(mm - 1, -1, -1):
			var k := int(keys[q] & 0xFFFFF)
			var r := recv[k]
			if r >= 0:
				area[r] += area[k]
		# врезание
		for k in mm:
			var r := recv[k]
			if r < 0:
				continue
			var drop := h[k] - h[r]
			var e := minf(0.03 * sqrt(area[k]) * drop, drop * 0.45)
			h[k] = maxf(h[k] - e, 0.6)


## Доли биомов (BIOMES) в точке: сумма 1.
static func _biome_weights(f: TerraIslandField, p: Vector2, h: float, slope: float, h_c: PackedFloat32Array, nmoist: FastNoiseLite,
		nsnow: FastNoiseLite, out: PackedFloat32Array) -> void:
	for b in out.size():
		out[b] = 0.0
	if h <= 0.0:
		# дно: песок, на крутом - скала
		var rk := smoothstep(0.35, 0.7, slope)
		out[0] = 1.0 - rk
		out[4] = rk
		return
	var snow := smoothstep(f.snowline - 70.0, f.snowline + 70.0, h + 60.0 * nsnow.get_noise_2d(p.x, p.y)) \
		* (1.0 - smoothstep(0.9, 1.3, slope))
	var rock := maxf(smoothstep(0.55, 0.9, slope), smoothstep(f.snowline * 0.65, f.snowline * 0.95, h) * 0.55)
	rock *= 1.0 - snow
	var beach := (1.0 - smoothstep(2.5, 6.5, h)) * (1.0 - smoothstep(0.15, 0.4, slope))
	var town := town_weight(f, p) * (1.0 - smoothstep(30.0, 60.0, h))
	beach *= 1.0 - town
	var used := snow + rock + beach + town
	if used > 1.0:
		snow /= used
		rock /= used
		beach /= used
		town /= used
		used = 1.0
	var veg := 1.0 - used
	# влажность: наветренный берег и высота - влажнее, за горами (выше по ветру) - сухо
	var dirc := (p - f.center)
	var windward := -dirc.normalized().dot(f.wind) * smoothstep(0.0, f.radius * 0.6, dirc.length()) if dirc.length() > 1.0 else 0.0
	var up := 0.0
	for dd in [500.0, 1100.0, 1900.0]:
		var q: Vector2 = (p - f.wind * dd) / CC
		var qi := clampi(int(roundf(q.x)), 0, M - 1)
		var qj := clampi(int(roundf(q.y)), 0, M - 1)
		up = maxf(up, h_c[qj * M + qi])
	var shadow := clampf((up - h - 60.0) / 450.0, 0.0, 1.0)
	var m := 0.45 + 0.28 * windward + 0.28 * nmoist.get_noise_2d(p.x, p.y) + 0.22 * smoothstep(80.0, 700.0, h) - 0.45 * shadow
	var forest := smoothstep(0.52, 0.7, m) * (1.0 - smoothstep(1100.0, 1450.0, h)) * (1.0 - smoothstep(0.6, 0.9, slope))
	var desert := (1.0 - smoothstep(0.22, 0.4, m)) * (1.0 - smoothstep(350.0, 600.0, h))
	var steppe := maxf(1.0 - forest - desert, 0.0)
	var vs := forest + desert + steppe
	out[0] = beach
	out[1] = veg * desert / vs
	out[2] = veg * steppe / vs
	out[3] = veg * forest / vs
	out[4] = rock
	out[5] = snow
	out[6] = town


## Маяк: высокая точка у берега (h 4..90 м, в 150 м есть море) рядом с мысом у входа в бухту - ищем в 1.2 км
## (ближе - лучше); не нашли - самая близкая к мысу точка суши у воды.
static func _place_lighthouse(f: TerraIslandField) -> void:
	var best := f.lighthouse
	var best_s := -INF
	for j in range(-30, 31):
		for i in range(-30, 31):
			var p := f.lighthouse + Vector2(i, j) * 40.0
			var h := f.raw_at_local(p)
			if h < 3.0 or h > 90.0:
				continue
			var sea := false
			for a in 8:
				if f.raw_at_local(p + Vector2(cos(a * TAU / 8.0), sin(a * TAU / 8.0)) * 150.0) < 0.0:
					sea = true
					break
			if not sea:
				continue
			var s := minf(h, 40.0) - 0.06 * p.distance_to(f.lighthouse)
			if s > best_s:
				best_s = s
				best = p
	f.lighthouse = best
