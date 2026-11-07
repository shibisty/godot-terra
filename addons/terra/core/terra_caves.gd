@tool
class_name TerraCaves
extends RefCounted
## Карст и пещеры (claude/landforms_plan.md п. 8): ходы пещеры (terracore cave_network / lava_tube — отрезки и сферы
## в мировых м) → правки воксельных кусков TerraVoxelChunk. Куски — кубы chunk м в сетке по x, y, z (пещера на
## глубине — свои куски, не от поверхности), имя «Cave_ix_iy_iz»; кусок целиком над рельефом не создаётся. Дыра в
## рельефе — только у кусков со входом (верх изменён); куски под нетронутым верхом слот рельефа не занимают.
##   var res: Dictionary = TerraNative.core().call("cave_network", heights, w, h, params)
##   var r := TerraCaves.place(terrain, TerraCaves.features(res, terrain_origin), 32.0, 0.5)

const KINDS := ["phreatic", "canyon", "shaft", "spring", "lava_tube"]
const SPHERE_KINDS := ["chamber", "skylight"]


## Убранство по умолчанию: наносы на дне (доля радиуса хода), обвальные глыбы в залах, натёки (кандидатов на м²).
const DECOR := {"fill": 0.35, "blocks": 0.6, "speleo": 0.5, "stream": 1.0, "seed": 1}


## Ходы → признаки {kind, shape: capsule | sphere | fill | box, a, b, r, stage, ...} в локальных м сцены рельефа
## (мир − origin). stage: 0 — копать ходы, 1 — наносы по их дну (fill), 2 — копать залы (срезают наносы ходов,
## прошедших сквозь зал), 3 — дно залов, 4 — глыбы (насыпать ящики). decor — DECOR
## (пусто — без убранства): наносы — во фреатических трубах, у выхода и в лавовой трубке толще, в каньонах — тонкий
## галечник, в шахтах — нет; в залах — ровное дно и глыбы обвала; натёки — у кусков с ходами (лава — «сосульки»).
static func features(res: Dictionary, origin := Vector3.ZERO, decor := {}) -> Array:
	var out := []
	var fill := float(decor.get("fill", 0.0))
	var blocks := float(decor.get("blocks", 0.0))
	var speleo := float(decor.get("speleo", 0.0))
	var rng := RandomNumberGenerator.new()
	rng.seed = int(decor.get("seed", 1)) * 7919 + 13
	var stream := float(decor.get("stream", 0.0))
	var segs: PackedFloat32Array = res.get("segs", PackedFloat32Array())
	var lv: PackedByteArray = res.get("seg_level", PackedByteArray())
	for q in range(0, segs.size(), 8):
		var kind: String = KINDS[clampi(int(segs[q + 7]), 0, KINDS.size() - 1)]
		var a := Vector3(segs[q], segs[q + 1], segs[q + 2]) - origin
		var b := Vector3(segs[q + 3], segs[q + 4], segs[q + 5]) - origin
		var r := segs[q + 6]
		var level := int(lv[q / 8]) if q / 8 < lv.size() else 0
		# старые (сухие) ярусы — больше наносов и натёков; действующий — ручей их размывает
		var fossil := level > 0
		out.append({"kind": kind, "shape": "capsule", "a": a, "b": b, "r": r, "stage": 0, "level": level,
			"speleo": speleo * (1.6 if fossil else 0.6), "lava": kind == "lava_tube"})
		var flat := absf(b.y - a.y) < Vector2(b.x - a.x, b.z - a.z).length()
		var fd := 0.0
		if fill > 0.0 and kind != "shaft" and flat:
			var fk := {"phreatic": 0.8, "spring": 0.8, "lava_tube": 0.9, "canyon": 0.25}.get(kind, 0.5) as float
			fd = minf(1.2 * r, fill * fk * r * (1.4 if fossil else 0.8))
			out.append({"kind": "fill", "shape": "fill", "a": a, "b": b, "r": r, "fill": fd, "stage": 1, "level": level})
		# ручей: русло в наносах действующего яруса (после глыб — режет и дно залов), вода — лентой
		if stream > 0.0 and not fossil and flat and kind in ["phreatic", "canyon", "spring"]:
			var tr := clampf(0.3 * r, 0.3, 1.2)
			var dy := Vector3(0, -r + fd, 0)
			out.append({"kind": "stream", "shape": "capsule", "a": a + dy, "b": b + dy, "r": tr, "stage": 5,
				"level": level, "water": tr * 0.45})
	var sp: PackedFloat32Array = res.get("spheres", PackedFloat32Array())
	for q in range(0, sp.size(), 5):
		var kind: String = SPHERE_KINDS[clampi(int(sp[q + 4]), 0, 1)]
		var c := Vector3(sp[q], sp[q + 1], sp[q + 2]) - origin
		var r := sp[q + 3]
		out.append({"kind": kind, "shape": "sphere", "a": c, "b": Vector3.INF, "r": r, "stage": 2, "speleo": speleo})
		if kind != "chamber":
			continue
		var fd := fill * 0.9 * r
		if fill > 0.0:
			out.append({"kind": "fill", "shape": "fill", "a": c, "b": c, "r": r, "fill": fd, "stage": 3})
		# обвал: глыбы на дне зала, крупные — к середине
		var nb := roundi(blocks * pow(r / 1.2, 1.5))
		for k in nb:
			var ang := rng.randf() * TAU
			var rad := sqrt(rng.randf()) * r * 0.7
			var sz := r * rng.randf_range(0.035, 0.13) * (1.4 - rad / r)
			var hs := Vector3(sz * rng.randf_range(0.7, 1.4), sz * rng.randf_range(0.45, 0.9), sz * rng.randf_range(0.7, 1.4))
			# дно: наносы (ровно) или чаша зала у стен — что выше
			var fy := maxf(c.y - r * sqrt(maxf(0.0, 1.0 - pow(rad / r, 2.0))), c.y - r + fd)
			out.append({"kind": "block", "shape": "box", "a": c + Vector3(cos(ang) * rad, 0, sin(ang) * rad) + Vector3(0, fy - c.y + hs.y * 0.5, 0),
				"b": hs, "r": sz * 0.35, "stage": 4})
	return out


## Правка куска для признака (локальные м куска): копать с неровными стенками (залы — шероховатее); наносы — ровнее;
## глыбы — скруглённые ящики с неровными гранями.
static func op_for(f: Dictionary, chunk_pos: Vector3, seed: int) -> Dictionary:
	var r: float = f["r"]
	var a := (f["a"] as Vector3) - chunk_pos
	match str(f["shape"]):
		"fill":
			return {"op": "add", "shape": "fill", "a": a, "b": (f["b"] as Vector3) - chunk_pos, "r": r,
				"fill": float(f["fill"]), "smooth": clampf(r * 0.15, 0.15, 0.6), "rough": clampf(r * 0.04, 0.03, 0.2),
				"rough_scale": maxf(0.5, r * 0.4), "seed": seed}
		"box":
			var hs: Vector3 = f["b"]
			var m := minf(hs.x, minf(hs.y, hs.z))
			return {"op": "add", "shape": "box", "a": a, "b": hs, "r": minf(r, m * 0.9), "smooth": clampf(m * 0.3, 0.05, 0.4),
				"rough": clampf(m * 0.35, 0.03, 0.6), "rough_scale": maxf(0.3, m * 0.6), "seed": seed}
	if f["kind"] == "stream":
		return {"op": "dig", "shape": "capsule", "a": a, "b": (f["b"] as Vector3) - chunk_pos, "r": r,
			"smooth": clampf(r * 0.4, 0.1, 0.5), "rough": clampf(r * 0.15, 0.03, 0.2), "rough_scale": maxf(0.4, r),
			"seed": seed}
	var o := {"op": "dig", "shape": f["shape"], "a": a, "r": r,
		"smooth": clampf(r * 0.3, 0.2, 1.5), "rough": clampf(r * (0.45 if f["kind"] == "chamber" else 0.32), 0.1, 2.0),
		"rough_scale": maxf(0.6, r * 0.55), "seed": seed}
	if f["shape"] == "capsule":
		o["b"] = (f["b"] as Vector3) - chunk_pos
	return o


static func _bounds(f: Dictionary) -> AABB:
	var a: Vector3 = f["a"]
	if f["shape"] == "box":
		var hs: Vector3 = f["b"] + Vector3.ONE
		return AABB(a - hs, hs * 2.0)
	var b: Vector3 = f["b"] if f["shape"] == "capsule" or f["shape"] == "fill" else a
	var r: float = f["r"] * (1.25 if f["shape"] == "fill" else 1.0) + 1.0
	var lo := Vector3(minf(a.x, b.x), minf(a.y, b.y), minf(a.z, b.z)) - Vector3.ONE * r
	var hi := Vector3(maxf(a.x, b.x), maxf(a.y, b.y), maxf(a.z, b.z)) + Vector3.ONE * r
	return AABB(lo, hi - lo)


## Куски-кубы по признакам: нет куска — создаётся (не больше max_new; признак, которому не хватило, пропускается).
## Без отмены — её собирает вызывающий: {"new": [куски], "before": {кусок: ops до}, "placed": признаков,
## "skipped": пропущено}. height_fn(x, z) → высота рельефа (локальные м; NaN — нет) — чтобы не создавать куски в воздухе.
## stream_dist — подгрузка новых кусков по расстоянию (TerraVoxelChunk.stream_dist; 0 — собраны всегда).
static func place(t: Node3D, feats: Array, chunk := 32.0, p_cell := 0.5, max_new := 400, owner_root: Node = null,
		height_fn: Callable = Callable(), stream_dist := 200.0) -> Dictionary:
	var have := {}
	for ch in t.get_children():
		if ch is TerraVoxelChunk and str(ch.name).begins_with("Cave_"):
			have[Vector3i(roundi(ch.position.x / chunk), roundi(ch.position.y / chunk), roundi(ch.position.z / chunk))] = ch
	var res := {"new": [], "before": {}, "placed": 0, "skipped": 0}
	var pending := {}        ## кусок → новые правки
	var air := {}            ## Vector2i(ix, iz) → наибольшая высота рельефа над столбцом
	var sd := 9001
	for f in feats:
		var bb := _bounds(f)
		var keys := []
		var need := []
		for iz in range(floori(bb.position.z / chunk), floori(bb.end.z / chunk) + 1):
			for ix in range(floori(bb.position.x / chunk), floori(bb.end.x / chunk) + 1):
				var top := _column_top(air, ix, iz, chunk, height_fn)
				for iy in range(floori(bb.position.y / chunk), floori(bb.end.y / chunk) + 1):
					if iy * chunk > top + 1.0:
						continue        # целиком над рельефом — воздух
					var key := Vector3i(ix, iy, iz)
					keys.append(key)
					if not have.has(key):
						need.append(key)
		if (res["new"] as Array).size() + need.size() > max_new:
			res["skipped"] += 1
			continue
		for key in need:
			var ch := TerraVoxelChunk.new()
			ch.name = "Cave_%d_%d_%d" % [key.x, key.y, key.z]
			ch.cell = p_cell
			ch.size = Vector3.ONE * (chunk + p_cell)
			ch.position = Vector3(key.x, key.y, key.z) * chunk
			ch.stream_dist = stream_dist        # собирается, когда камера рядом
			t.add_child(ch, true)
			if owner_root != null:
				ch.owner = owner_root
			if t is TerraTerrain:
				ch._terrain = t
			have[key] = ch
			res["new"].append(ch)
		sd += 1
		for key in keys:
			var ch: TerraVoxelChunk = have[key]
			if not (res["new"] as Array).has(ch) and not res["before"].has(ch):
				res["before"][ch] = ch.ops.duplicate(true)
			if not pending.has(ch):
				pending[ch] = []
			pending[ch].append([int(f.get("stage", 0)), pending[ch].size(), op_for(f, ch.position, sd)])
			if float(f.get("speleo", 0.0)) > ch.speleothems:
				ch._silent = true
				ch.speleothems = float(f["speleo"])
				ch.speleo_lava = bool(f.get("lava", false))
				ch._silent = false
		res["placed"] += 1
	for ch in pending:
		# по стадиям: ходы, наносы, залы, дно залов, глыбы
		var lst: Array = pending[ch]
		lst.sort_custom(func(x, y): return x[0] < y[0] or (x[0] == y[0] and x[1] < y[1]))
		var ops := lst.map(func(e): return e[2])
		if (res["new"] as Array).has(ch):
			var typed: Array[Dictionary] = []
			typed.assign(ops)
			ch.ops = typed            # новый кусок — соберётся целиком
		else:
			ch.apply_ops(ops, true)
	return res


static func _column_top(cache: Dictionary, ix: int, iz: int, chunk: float, height_fn: Callable) -> float:
	var k := Vector2i(ix, iz)
	if cache.has(k):
		return cache[k]
	var top := INF
	if height_fn.is_valid():
		top = -INF
		for q in 9:
			var h: float = height_fn.call((ix + (q % 3) * 0.5) * chunk, (iz + (q / 3) * 0.5) * chunk)
			if not is_nan(h):
				top = maxf(top, h)
		if top == -INF:
			top = INF
	cache[k] = top
	return top


## Вода ручья: лента по руслам (признаки kind = stream) на уровне воды (низ русла + water), шириной по сечению
## русла на этом уровне; отрезки, идущие встык (конец одного — начало другого), — одной непрерывной лентой с
## плавной шириной и направлением на стыках. Пусто — нет ручья.
static func water_mesh(feats: Array) -> ArrayMesh:
	var segs := feats.filter(func(f): return f["kind"] == "stream")
	if segs.is_empty():
		return null
	var key := func(v: Vector3) -> Vector3i: return Vector3i(roundi(v.x * 20.0), roundi(v.y * 20.0), roundi(v.z * 20.0))
	var by_a := {}
	var ends := {}
	for f in segs:
		by_a[key.call(f["a"])] = f
		ends[key.call(f["b"])] = true
	var used := {}
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tris := 0
	for f in segs:
		if used.has(f):
			continue
		# начало цепочки: никто не кончается в нашем начале (или замкнуто — тогда отсюда)
		var cur = f
		var guard := 0
		while ends.has(key.call(cur["a"])) and guard < 10000:
			var prev = null
			for g in segs:
				if not used.has(g) and key.call(g["b"]) == key.call(cur["a"]) and g != cur:
					prev = g
					break
			if prev == null or prev == f:
				break
			cur = prev
			guard += 1
		var pts := []
		var wid := []
		while cur != null and not used.has(cur):
			used[cur] = true
			var r: float = cur["r"]
			var dep: float = cur["water"]
			var hw := sqrt(maxf(0.0, r * r - (r - dep) * (r - dep))) * 0.95
			var a: Vector3 = cur["a"]
			if pts.is_empty():
				pts.append(Vector3(a.x, a.y - r + dep, a.z))
				wid.append(hw)
			var b: Vector3 = cur["b"]
			pts.append(Vector3(b.x, b.y - r + dep, b.z))
			wid.append(hw)
			cur = by_a.get(key.call(b), null)
		if pts.size() < 2:
			continue
		var left := []
		var right := []
		for i in pts.size():
			var p0: Vector3 = pts[maxi(0, i - 1)]
			var p1: Vector3 = pts[mini(pts.size() - 1, i + 1)]
			var d := Vector3(p1.x - p0.x, 0, p1.z - p0.z)
			d = d.normalized() if d.length() > 1e-4 else Vector3.FORWARD
			var side := Vector3(-d.z, 0, d.x) * float(wid[i])
			var p: Vector3 = pts[i]
			if i == 0:
				p -= d * float(wid[i])
			elif i == pts.size() - 1:
				p += d * float(wid[i])
			left.append(p - side)
			right.append(p + side)
		for i in pts.size() - 1:
			st.set_normal(Vector3.UP)
			for v in [left[i], left[i + 1], right[i], left[i + 1], right[i + 1], right[i]]:
				st.add_vertex(v)
			tris += 2
	if tris == 0:
		return null
	return st.commit()


## Материал воды ручья: тёмная прозрачная, с бликом.
static func water_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(0.1, 0.17, 0.16, 0.72)
	m.roughness = 0.04
	m.metallic_specular = 0.9
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


## Высота рельефа (локальные м сцены рельефа t) — для place.
static func terrain_height_fn(t: Node) -> Callable:
	return func(x: float, z: float) -> float:
		if t == null or not is_instance_valid(t) or t.get("world") == null:
			return NAN
		var wp: PackedFloat64Array = t.local_to_world(Vector3(x, 0, z))
		var h: float = t.world.height_at(wp[0], wp[2], 0, -1, true)
		if is_nan(h):
			return NAN
		return h - (t.origin.origin_y if t.origin else 0.0)


## Куски пещеры у рельефа (для «убрать пещеры»).
static func chunks(t: Node) -> Array:
	var out := []
	for ch in t.get_children():
		if ch is TerraVoxelChunk and str(ch.name).begins_with("Cave_"):
			out.append(ch)
	return out
