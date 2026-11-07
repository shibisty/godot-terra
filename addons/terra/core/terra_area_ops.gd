@tool
class_name TerraAreaOps
extends RefCounted
## Раздел 22: операции с рельефом внутри области (контур — мировой многоугольник XZ, мягкий край feather м).
## Все операции — на одном уровне пирамиды: область отсчётов → маска (C++ polygon_mask) → новое значение →
## приращение × маска (area_blend) → к тайлам (region_add) → пересчёт предков. Возвращают снимок отмены
## {"before": {ключ: {"h", "s"}}, "after": {...}} (TerraBrush.apply_snapshot) или {"error": текст}.
##
## Кусок (clip, «захватить»): высоты области + «рельеф над основой» (высоты минус гармоническая заплатка по краю) +
## маска и мировое преобразование узла в момент захвата. Вставка с новым преобразованием: отсчёт приёмника →
## локальные (u, v) нового узла → мировая точка источника по старому → высота источника в локальную высоту старого
## узла → мировая высота нового (масштаб Y — масштаб высот, наклон — наклон куска). Всё это линейно — один проход
## C++ resample_affine.

enum Mode { REPLACE, ADD, MAX, MIN }
const MODE_NAMES := ["Заменить", "Добавить рельеф", "Только выше (max)", "Только ниже (min)"]
const MAX_SIDE := 4096          ## отсчётов по стороне области (больше — взять уровень грубее)


static func _core() -> Object:
	var c := TerraNative.core()
	return c if c != null and c.has_method("area_blend") else null


static func available() -> bool:
	return _core() != null


## Область отсчётов уровня, покрывающая прямоугольник r (мировые м) с запасом margin м.
static func region_of(world: TerraWorld, level: int, r: Rect2, margin := 0.0) -> Dictionary:
	var sp := world.spacing_at(level)
	var rr := r.grow(margin + sp)
	var gx0 := floori(rr.position.x / sp)
	var gz0 := floori(rr.position.y / sp)
	var gx1 := ceili(rr.end.x / sp)
	var gz1 := ceili(rr.end.y / sp)
	return {"level": level, "sp": sp, "rgx0": gx0, "rgz0": gz0, "w": gx1 - gx0 + 1, "h": gz1 - gz0 + 1}


static func poly_rect(poly: PackedVector2Array) -> Rect2:
	if poly.is_empty():
		return Rect2()
	var r := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		r = r.expand(p)
	return r


## Высоты области (и тайлы для записи). ctx: reg + "tiles", "coords", "h", "s" (наносы, если with_sed).
static func gather(world: TerraWorld, reg: Dictionary, with_sed := false) -> Dictionary:
	var lv: int = reg["level"]
	var m := world.n - 1
	var rgx0: int = reg["rgx0"]
	var rgz0: int = reg["rgz0"]
	var w: int = reg["w"]
	var h: int = reg["h"]
	var tiles := []
	var arrays := []
	var sarr := []
	var coords := PackedInt64Array()
	# тайлы, у которых есть отсчёты области (общие края — у обоих соседей)
	for tz in range(floori(float(rgz0 - 1) / m), floori(float(rgz0 + h - 1) / m) + 1):
		for tx in range(floori(float(rgx0 - 1) / m), floori(float(rgx0 + w - 1) / m) + 1):
			if tx * m > rgx0 + w - 1 or (tx + 1) * m < rgx0 or tz * m > rgz0 + h - 1 or (tz + 1) * m < rgz0:
				continue
			var t := world.editable_tile(lv, tx, tz)
			tiles.append(t)
			arrays.append(t.heights)
			sarr.append(t.sediment)
			coords.append(tx)
			coords.append(tz)
	var core := _core()
	var ctx := reg.duplicate()
	ctx["tiles"] = tiles
	ctx["coords"] = coords
	ctx["hv"] = core.call("region_gather", arrays, coords, world.n, rgx0, rgz0, w, h)
	if with_sed:
		ctx["sv"] = core.call("region_gather", sarr, coords, world.n, rgx0, rgz0, w, h)
	return ctx


## Приращение высот (и наносов) области — в тайлы. snap — копится снимок отмены (before — первое состояние).
static func commit(world: TerraWorld, ctx: Dictionary, dh: PackedFloat32Array, ds := PackedFloat32Array(),
		snap: Dictionary = {}) -> Dictionary:
	var core := _core()
	var m := world.n - 1
	var lv: int = ctx["level"]
	var w: int = ctx["w"]
	var h: int = ctx["h"]
	var coords: PackedInt64Array = ctx["coords"]
	if not snap.has("before"):
		snap["before"] = {}
		snap["after"] = {}
	var parents := []
	var tiles: Array = ctx["tiles"]
	for i in tiles.size():
		var t: TerraTile = tiles[i]
		var tx: int = coords[i * 2]
		var tz: int = coords[i * 2 + 1]
		var k := t.key()
		if not (snap["before"] as Dictionary).has(k):
			snap["before"][k] = {"h": t.heights.duplicate(), "s": t.sediment.duplicate()}
		t.heights = core.call("region_add", t.heights, world.n, tx * m, tz * m, 1, dh, w, h, ctx["rgx0"], ctx["rgz0"])
		if not ds.is_empty():
			t.sediment = core.call("region_add", t.sediment, world.n, tx * m, tz * m, 1, ds, w, h, ctx["rgx0"],
				ctx["rgz0"])
		world.mark_dirty(t)
		parents.append(t.coord)
		snap["after"][k] = {"h": t.heights.duplicate(), "s": t.sediment.duplicate()}
	if not parents.is_empty():
		world.update_parents(lv, parents)
	return snap


static func mask_of(poly: PackedVector2Array, feather: float, reg: Dictionary) -> PackedFloat32Array:
	return _core().call("polygon_mask", poly, feather, reg["w"], reg["h"], reg["rgx0"], reg["rgz0"], reg["sp"])


static func _prepare(world: TerraWorld, level: int, poly: PackedVector2Array, margin: float) -> Dictionary:
	if not available():
		return {"error": "нужна библиотека terracore 0.6+"}
	if poly.size() < 3:
		return {"error": "контур не замкнут (нужно ≥ 3 точек)"}
	var reg := region_of(world, level, poly_rect(poly), margin)
	if reg["w"] > MAX_SIDE or reg["h"] > MAX_SIDE:
		return {"error": "область велика для уровня %d (%d×%d отсчётов) — выберите уровень грубее" % [level, reg["w"],
			reg["h"]]}
	return reg


## Поднять / опустить на amount м (вес — маска).
static func raise(world: TerraWorld, level: int, poly: PackedVector2Array, feather: float, amount: float) -> Dictionary:
	var reg := _prepare(world, level, poly, 0.0)
	if reg.has("error"):
		return reg
	var ctx := gather(world, reg)
	var mk := mask_of(poly, feather, reg)
	var d: PackedFloat32Array = _core().call("area_blend", ctx["hv"], PackedFloat32Array(), amount, mk, 1.0, Mode.ADD)
	return commit(world, ctx, d)


## Выровнять к высоте target (NaN — средняя по маске), доля strength.
static func flatten(world: TerraWorld, level: int, poly: PackedVector2Array, feather: float, target := NAN,
		strength := 1.0) -> Dictionary:
	var reg := _prepare(world, level, poly, 0.0)
	if reg.has("error"):
		return reg
	var ctx := gather(world, reg)
	var mk := mask_of(poly, feather, reg)
	var tv := target
	if is_nan(tv):
		tv = _core().call("masked_mean", ctx["hv"], mk)
	if is_nan(tv):
		return {"error": "под областью нет рельефа"}
	var d: PackedFloat32Array = _core().call("area_blend", ctx["hv"], PackedFloat32Array(), tv, mk, strength, Mode.REPLACE)
	var snap := commit(world, ctx, d)
	snap["target"] = tv
	return snap


## Сгладить радиусом radius м (≈ гаусс), доля strength.
static func smooth(world: TerraWorld, level: int, poly: PackedVector2Array, feather: float, radius: float,
		strength := 1.0) -> Dictionary:
	var sp := world.spacing_at(level)
	var r := maxi(1, roundi(radius / sp))
	var reg := _prepare(world, level, poly, r * sp * 2.0)
	if reg.has("error"):
		return reg
	var ctx := gather(world, reg)
	var mk := mask_of(poly, feather, reg)
	var b: PackedFloat32Array = _core().call("blur_region", ctx["hv"], reg["w"], reg["h"], r)
	var d: PackedFloat32Array = _core().call("area_blend", ctx["hv"], b, 0.0, mk, strength, Mode.REPLACE)
	return commit(world, ctx, d)


## Шум (рельеф «бугры») амплитудой amp м, масштаб scale м.
static func noise(world: TerraWorld, level: int, poly: PackedVector2Array, feather: float, amp: float, scale: float,
		seed := 1) -> Dictionary:
	var reg := _prepare(world, level, poly, 0.0)
	if reg.has("error"):
		return reg
	var ctx := gather(world, reg)
	var mk := mask_of(poly, feather, reg)
	var fn := FastNoiseLite.new()
	fn.seed = seed
	fn.frequency = 1.0 / maxf(scale, 0.01)
	fn.fractal_octaves = 4
	var w: int = reg["w"]
	var n := PackedFloat32Array()
	n.resize(w * int(reg["h"]))
	var sp: float = reg["sp"]
	for j in int(reg["h"]):
		for i in w:
			var k := j * w + i
			n[k] = amp * fn.get_noise_2d((reg["rgx0"] + i) * sp, (reg["rgz0"] + j) * sp) if mk[k] > 0.0 else 0.0
	var d: PackedFloat32Array = _core().call("area_blend", ctx["hv"], n, 0.0, mk, 1.0, Mode.ADD)
	return commit(world, ctx, d)


## Эрозия в области: русла по стоку (carve_channels), вода собирается и с запасом вокруг (margin), а изменение —
## только под маской. depth — множитель глубины, iters — итерации.
static func erode(world: TerraWorld, level: int, poly: PackedVector2Array, feather: float, depth := 1.0,
		iters := 24, params := {}) -> Dictionary:
	var r := poly_rect(poly)
	var reg := _prepare(world, level, poly, maxf(r.size.x, r.size.y) * 0.25)
	if reg.has("error"):
		return reg
	if int(reg["w"]) * int(reg["h"]) > 1500 * 1500:
		return {"error": "эрозия: область велика для уровня %d — выберите уровень грубее" % level}
	var ctx := gather(world, reg, true)
	var mk := mask_of(poly, feather, reg)
	var sp: float = reg["sp"]
	var cp := {"cell": sp, "iters": iters, "k": 0.01 * depth, "a0": 150.0 * sp * sp, "widen": 0.35}
	cp.merge(params, true)
	var hh: PackedFloat32Array = ctx["hv"]
	# NaN (нет тайла) мешает стоку — заменить средним
	var mean: float = _core().call("masked_mean", hh, mk)
	var src := hh.duplicate()
	for i in src.size():
		if is_nan(src[i]):
			src[i] = mean
	var after: PackedFloat32Array = _core().call("carve_channels", src, reg["w"], reg["h"], cp)
	var d: PackedFloat32Array = _core().call("area_blend", src, after, 0.0, mk, 1.0, Mode.REPLACE)
	return commit(world, ctx, d, d)


## Захватить кусок: tr — мировое преобразование узла области (TerraArea.world_transform()).
static func capture(world: TerraWorld, level: int, poly: PackedVector2Array, feather: float, tr: Transform3D) -> Dictionary:
	var sp := world.spacing_at(level)
	var reg := _prepare(world, level, poly, 2.0 * sp)
	if reg.has("error"):
		return reg
	var ctx := gather(world, reg)
	var mk := mask_of(poly, feather, reg)
	var hard := PackedFloat32Array()
	hard.resize(mk.size())
	for i in mk.size():
		hard[i] = 1.0 if mk[i] > 0.0 else 0.0
	var hh: PackedFloat32Array = ctx["hv"]
	var base: PackedFloat32Array = _core().call("inpaint_laplace", hh, hard, reg["w"], reg["h"], 40)
	var detail := PackedFloat32Array()
	detail.resize(hh.size())
	for i in hh.size():
		detail[i] = hh[i] - base[i]
	return {"level": level, "sp": sp, "x0": float(reg["rgx0"]) * sp, "z0": float(reg["rgz0"]) * sp, "w": reg["w"],
		"h": reg["h"], "heights": hh, "detail": detail, "mask": mk, "hard": hard, "tr": tr, "feather": feather,
		"rgx0": reg["rgx0"], "rgz0": reg["rgz0"], "poly": poly}


## Вырезать кусок на месте захвата: заплатка гармонически от края (как будто куска не было).
static func cut(world: TerraWorld, clip: Dictionary, snap: Dictionary = {}) -> Dictionary:
	var reg := {"level": clip["level"], "sp": clip["sp"], "rgx0": clip["rgx0"], "rgz0": clip["rgz0"], "w": clip["w"],
		"h": clip["h"]}
	var ctx := gather(world, reg)
	var base: PackedFloat32Array = _core().call("inpaint_laplace", ctx["hv"], clip["hard"], reg["w"], reg["h"], 40)
	var d: PackedFloat32Array = _core().call("area_blend", ctx["hv"], base, 0.0, clip["mask"], 1.0, Mode.REPLACE)
	return commit(world, ctx, d, PackedFloat32Array(), snap)


## Коэффициенты отображения приёмник → источник: {"A": [6], "k": масштаб высот, "P": плоскость [3], "Padd": [3]}.
static func mapping(t0: Transform3D, t1: Transform3D) -> Dictionary:
	# (u, v) = M1⁻¹ ((x, z) − O1); источник = M0 (u, v) + O0
	var m1 := Transform2D(Vector2(t1.basis.x.x, t1.basis.x.z), Vector2(t1.basis.z.x, t1.basis.z.z), Vector2.ZERO)
	var m0 := Transform2D(Vector2(t0.basis.x.x, t0.basis.x.z), Vector2(t0.basis.z.x, t0.basis.z.z), Vector2.ZERO)
	if absf(m1.determinant()) < 1e-9 or absf(m0.determinant()) < 1e-9 or absf(t0.basis.y.y) < 1e-6:
		return {}
	var inv1 := m1.affine_inverse()
	var o1 := Vector2(t1.origin.x, t1.origin.z)
	var o0 := Vector2(t0.origin.x, t0.origin.z)
	# u, v как линейные функции (x, z): u = a·x + b·z + c, v = d·x + e·z + f
	var ua := inv1.x.x
	var ub := inv1.y.x
	var va := inv1.x.y
	var vb := inv1.y.y
	var uv0 := inv1.basis_xform(-o1)
	var A := PackedFloat64Array()
	# источник x = m0.x.x·u + m0.y.x·v + o0.x
	A.append(m0.x.x * ua + m0.y.x * va)
	A.append(m0.x.x * ub + m0.y.x * vb)
	A.append(m0.x.x * uv0.x + m0.y.x * uv0.y + o0.x)
	A.append(m0.x.y * ua + m0.y.y * va)
	A.append(m0.x.y * ub + m0.y.y * vb)
	A.append(m0.x.y * uv0.x + m0.y.y * uv0.y + o0.y)
	var k := t1.basis.y.y / t0.basis.y.y
	# высота = k·h_src + (O1.y − k·O0.y) + (Bx1.y − k·Bx0.y)·u + (Bz1.y − k·Bz0.y)·v
	var cu := t1.basis.x.y - k * t0.basis.x.y
	var cv := t1.basis.z.y - k * t0.basis.z.y
	var c0 := t1.origin.y - k * t0.origin.y
	var P := PackedFloat64Array([c0 + cu * uv0.x + cv * uv0.y, cu * ua + cv * va, cu * ub + cv * vb])
	# «добавить рельеф»: k·detail + сдвиг и наклон относительно захвата
	var du := t1.basis.x.y - t0.basis.x.y
	var dv := t1.basis.z.y - t0.basis.z.y
	var d0 := t1.origin.y - t0.origin.y
	var Pa := PackedFloat64Array([d0 + du * uv0.x + dv * uv0.y, du * ua + dv * va, du * ub + dv * vb])
	return {"A": A, "k": k, "P": P, "Padd": Pa, "m0": m0, "m1": m1, "o0": o0, "o1": o1}


## Вставить кусок с преобразованием tr (mode — Mode, gain — сила).
static func paste(world: TerraWorld, clip: Dictionary, tr: Transform3D, mode := Mode.REPLACE, gain := 1.0,
		snap: Dictionary = {}) -> Dictionary:
	if not available():
		return {"error": "нужна библиотека terracore 0.6+"}
	var mp := mapping(clip["tr"], tr)
	if mp.is_empty():
		return {"error": "вырожденное преобразование (масштаб 0?)"}
	# прямоугольник приёмника — образ углов куска
	var m0: Transform2D = mp["m0"]
	var m1: Transform2D = mp["m1"]
	var inv0 := m0.affine_inverse()
	var sw: int = clip["w"]
	var sh: int = clip["h"]
	var ssp: float = clip["sp"]
	var x0: float = clip["x0"]
	var z0: float = clip["z0"]
	var corners := [Vector2(x0, z0), Vector2(x0 + (sw - 1) * ssp, z0), Vector2(x0, z0 + (sh - 1) * ssp),
		Vector2(x0 + (sw - 1) * ssp, z0 + (sh - 1) * ssp)]
	var pts := PackedVector2Array()
	for c in corners:
		var uv := inv0.basis_xform(c - (mp["o0"] as Vector2))
		pts.append(m1.basis_xform(uv) + (mp["o1"] as Vector2))
	var level: int = clip["level"]
	var reg := region_of(world, level, poly_rect(pts), 0.0)
	if reg["w"] > MAX_SIDE or reg["h"] > MAX_SIDE:
		return {"error": "кусок после масштаба велик для уровня %d" % level}
	var sp: float = reg["sp"]
	var dx0 := float(reg["rgx0"]) * sp
	var dz0 := float(reg["rgz0"]) * sp
	var core := _core()
	var A: PackedFloat64Array = mp["A"]
	var mk: PackedFloat32Array = core.call("resample_affine", clip["mask"], sw, sh, x0, z0, ssp, reg["w"], reg["h"],
		dx0, dz0, sp, A, 1.0, PackedFloat64Array())
	var src: PackedFloat32Array
	if mode == Mode.ADD:
		src = core.call("resample_affine", clip["detail"], sw, sh, x0, z0, ssp, reg["w"], reg["h"], dx0, dz0, sp, A,
			mp["k"], mp["Padd"])
	else:
		src = core.call("resample_affine", clip["heights"], sw, sh, x0, z0, ssp, reg["w"], reg["h"], dx0, dz0, sp, A,
			mp["k"], mp["P"])
	var ctx := gather(world, reg)
	var d: PackedFloat32Array = core.call("area_blend", ctx["hv"], src, 0.0, mk, gain, mode)
	return commit(world, ctx, d, PackedFloat32Array(), snap)


## Перенести: вырезать на старом месте и вставить с новым преобразованием (одно действие отмены).
static func move(world: TerraWorld, clip: Dictionary, tr: Transform3D, gain := 1.0) -> Dictionary:
	var snap := cut(world, clip)
	if snap.has("error"):
		return snap
	return paste(world, clip, tr, Mode.REPLACE, gain, snap)


## Разрезать многоугольник прямой через a, b (мировые XZ) — [левая часть…, правая часть…].
static func split_line(poly: PackedVector2Array, a: Vector2, b: Vector2) -> Array:
	var dir := (b - a).normalized()
	if dir == Vector2.ZERO:
		return [poly]
	var r := poly_rect(poly)
	var big := (r.size.length() + a.distance_to(r.get_center()) + 1.0) * 4.0
	var nrm := Vector2(-dir.y, dir.x)
	var half_l := PackedVector2Array([a - dir * big, a + dir * big, a + dir * big + nrm * big, a - dir * big + nrm * big])
	var half_r := PackedVector2Array([a - dir * big, a - dir * big - nrm * big, a + dir * big - nrm * big, a + dir * big])
	var out := []
	for h in [half_l, half_r]:
		for p in Geometry2D.intersect_polygons(poly, h):
			out.append(p)
	return out


## Разбить на n ячеек Вороного (случайные центры внутри, зерно seed).
static func split_voronoi(poly: PackedVector2Array, n: int, seed := 1) -> Array:
	var r := poly_rect(poly)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var centers := PackedVector2Array()
	var tries := 0
	while centers.size() < n and tries < n * 200:
		tries += 1
		var p := Vector2(rng.randf_range(r.position.x, r.end.x), rng.randf_range(r.position.y, r.end.y))
		if Geometry2D.is_point_in_polygon(p, poly):
			centers.append(p)
	var big := r.grow(r.size.length() + 1.0)
	var out := []
	for i in centers.size():
		var cell := PackedVector2Array([big.position, Vector2(big.end.x, big.position.y), big.end,
			Vector2(big.position.x, big.end.y)])
		for j in centers.size():
			if i == j:
				continue
			# полуплоскость ближе к i: отрезать по серединному перпендикуляру
			var mid := (centers[i] + centers[j]) * 0.5
			var d := (centers[j] - centers[i]).normalized()
			var t := Vector2(-d.y, d.x)
			var L := big.size.length() * 2.0
			var hp := PackedVector2Array([mid + t * L, mid + t * L - d * L, mid - t * L - d * L, mid - t * L])
			var cl := Geometry2D.intersect_polygons(cell, hp)
			cell = cl[0] if not cl.is_empty() else PackedVector2Array()
			if cell.is_empty():
				break
		if cell.is_empty():
			continue
		for p in Geometry2D.intersect_polygons(poly, cell):
			out.append(p)
	return out
