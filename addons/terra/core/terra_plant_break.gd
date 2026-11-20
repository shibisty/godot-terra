extends RefCounted
## 13.11: излом растения (по клику, как в Crysis): сетка растения делится на остаток и отломанный кусок по разметке
## вершин генератора (TerraPlantLab): CUSTOM0.xyz — основание главной ветви (у ствола и корней w = 0), CUSTOM1.xyz —
## основание своего побега / место крепления листа. Без узлов: массивы поверхностей → два набора поверхностей.
##   ствол на высоте h (локальные м): кусок — ствол выше h (треугольник — по середине), ветви с основанием выше h,
##     листья ствола — по месту крепления;
##   главная ветвь L в d м от основания: кусок — её ось дальше d (по середине треугольника), её побеги и листья с местом
##     крепления дальше d.
## Без class_name: preload (кэш классов редактора на ПК).

const CUSTOM_FLAGS := (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) \
	| (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)
const CUSTOM_FLAGS23 := (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT) \
	| (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT)
const SAME := 1e-6                  ## квадрат расстояния: та же опора (ветвь, побег)
const MIN_CUT := 0.25               ## ствол — не ниже, м (корни и комель остаются)


## Поверхности сетки: [{arr (массивы), mat, name, bark (кора)}].
static func surfaces_of(mesh: Mesh) -> Array:
	var out := []
	for si in mesh.get_surface_count():
		var nm := ""
		if mesh is ArrayMesh:
			nm = (mesh as ArrayMesh).surface_get_name(si)
		out.append({"arr": mesh.surface_get_arrays(si), "mat": mesh.surface_get_material(si), "name": nm,
			"bark": nm == "bark" or (nm == "" and si == 0)})
	return out


## Сетка из поверхностей (пустые — пропустить).
static func build(surfs: Array) -> ArrayMesh:
	var m := ArrayMesh.new()
	for s in surfs:
		var arr: Array = s["arr"]
		if arr[Mesh.ARRAY_VERTEX] == null or (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).is_empty():
			continue
		var fl := 0
		if arr[Mesh.ARRAY_CUSTOM0] != null:
			fl |= CUSTOM_FLAGS
		if arr[Mesh.ARRAY_CUSTOM2] != null:
			fl |= CUSTOM_FLAGS23
		m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, fl)
		var i := m.get_surface_count() - 1
		m.surface_set_material(i, s["mat"])
		m.surface_set_name(i, str(s["name"]))
	return m


static func _c4(a: Variant, i: int) -> Vector4:
	if a == null:
		return Vector4.ZERO
	var f: PackedFloat32Array = a
	return Vector4(f[i * 4], f[i * 4 + 1], f[i * 4 + 2], f[i * 4 + 3]) if i * 4 + 3 < f.size() else Vector4.ZERO


## Ближайшая к точке p (локальные м) вершина: {c0, c1 (Vector4), bark, d}.
static func nearest(surfs: Array, p: Vector3) -> Dictionary:
	var best := {}
	var bd := INF
	for s in surfs:
		var arr: Array = s["arr"]
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		for i in v.size():
			var d := v[i].distance_squared_to(p)
			if d < bd:
				bd = d
				best = {"c0": _c4(arr[Mesh.ARRAY_CUSTOM0], i), "c1": _c4(arr[Mesh.ARRAY_CUSTOM1], i), "bark": s["bark"],
					"p": v[i]}
	if not best.is_empty():
		best["d"] = sqrt(bd)
	return best


## Как ломать по месту p (локальные м): {mode: "trunk", h} или {mode: "limb", base, d}. Ближняя вершина — главной
## ветви (CUSTOM0.w > 0) — ветвь; ствол, корни — ствол.
static func plan(surfs: Array, p: Vector3) -> Dictionary:
	var n := nearest(surfs, p)
	if n.is_empty():
		return {}
	var c0: Vector4 = n["c0"]
	if c0.w > 0.0:
		var base := Vector3(c0.x, c0.y, c0.z)
		return {"mode": "limb", "base": base, "d": maxf(0.08, base.distance_to(p)), "len": c0.w}
	return {"mode": "trunk", "h": maxf(MIN_CUT, p.y)}


## Разделить поверхности: [остаток, кусок] (наборы поверхностей; пустые поверхности — с пустыми массивами).
static func split(surfs: Array, pl: Dictionary) -> Array:
	var stay := []
	var piece := []
	var trunk := str(pl.get("mode", "")) == "trunk"
	var h := float(pl.get("h", 0.0))
	var L: Vector3 = pl.get("base", Vector3.ZERO)
	var dc := float(pl.get("d", 0.0))
	for s in surfs:
		var arr: Array = s["arr"]
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var c0a = arr[Mesh.ARRAY_CUSTOM0]
		var c1a = arr[Mesh.ARRAY_CUSTOM1]
		var n := v.size()
		# сторона вершины: 0 — остаток, 1 — кусок, 2 — по середине треугольника (ось ствола или ветви)
		var side := PackedByteArray()
		side.resize(n)
		var bark: bool = s["bark"]
		for i in n:
			var c0 := _c4(c0a, i)
			var c1 := _c4(c1a, i)
			var c0p := Vector3(c0.x, c0.y, c0.z)
			var c1p := Vector3(c1.x, c1.y, c1.z)
			if trunk:
				if c0.w > 0.0:
					side[i] = 1 if c0.y > h else 0
				elif bark:
					side[i] = 2
				else:
					side[i] = 1 if c1.y > h else 0
			else:
				if c0.w <= 0.0 or c0p.distance_squared_to(L) > SAME:
					side[i] = 0
				elif bark and c1p.distance_squared_to(L) <= SAME:
					side[i] = 2
				else:
					side[i] = 1 if c1p.distance_to(L) >= dc else 0
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var ia := PackedInt32Array()
		var ib := PackedInt32Array()
		for t in range(0, idx.size() - 2, 3):
			var a := idx[t]
			var sd := side[a]
			if sd == 2:
				var m := (v[a] + v[idx[t + 1]] + v[idx[t + 2]]) / 3.0
				sd = (1 if m.y > h else 0) if trunk else (1 if m.distance_to(L) >= dc else 0)
			if sd == 1:
				ib.append_array([a, idx[t + 1], idx[t + 2]])
			else:
				ia.append_array([a, idx[t + 1], idx[t + 2]])
		stay.append({"arr": compact(arr, ia), "mat": s["mat"], "name": s["name"], "bark": bark})
		piece.append({"arr": compact(arr, ib), "mat": s["mat"], "name": s["name"], "bark": bark})
	return [stay, piece]


## Массивы только с вершинами треугольников idx (номера — заново).
static func compact(arr: Array, idx: PackedInt32Array) -> Array:
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var remap := PackedInt32Array()
	remap.resize(v.size())
	remap.fill(-1)
	var used := PackedInt32Array()
	var ni := PackedInt32Array()
	ni.resize(idx.size())
	for k in idx.size():
		var o := idx[k]
		var r := remap[o]
		if r < 0:
			r = used.size()
			remap[o] = r
			used.append(o)
		ni[k] = r
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	for a in Mesh.ARRAY_MAX:
		var src = arr[a]
		if src == null or a == Mesh.ARRAY_INDEX:
			continue
		out[a] = _pick(src, used, v.size())
	out[Mesh.ARRAY_INDEX] = ni
	if used.is_empty():
		out[Mesh.ARRAY_VERTEX] = PackedVector3Array()
	return out


static func _pick(src: Variant, used: PackedInt32Array, nv: int) -> Variant:
	if src is PackedVector3Array:
		var s: PackedVector3Array = src
		var o := PackedVector3Array()
		o.resize(used.size())
		for k in used.size():
			o[k] = s[used[k]]
		return o
	if src is PackedVector2Array:
		var s: PackedVector2Array = src
		var o := PackedVector2Array()
		o.resize(used.size())
		for k in used.size():
			o[k] = s[used[k]]
		return o
	if src is PackedColorArray:
		var s: PackedColorArray = src
		var o := PackedColorArray()
		o.resize(used.size())
		for k in used.size():
			o[k] = s[used[k]]
		return o
	if src is PackedFloat32Array:
		var s: PackedFloat32Array = src
		var w := s.size() / maxi(nv, 1)          # TANGENT, CUSTOM — 4 на вершину
		var o := PackedFloat32Array()
		o.resize(used.size() * w)
		for k in used.size():
			var b := used[k] * w
			for j in w:
				o[k * w + j] = s[b + j]
		return o
	if src is PackedInt32Array:
		var s: PackedInt32Array = src
		var w := s.size() / maxi(nv, 1)
		var o := PackedInt32Array()
		o.resize(used.size() * w)
		for k in used.size():
			for j in w:
				o[k * w + j] = s[used[k] * w + j]
		return o
	if src is PackedByteArray:
		var s: PackedByteArray = src
		var w := s.size() / maxi(nv, 1)
		var o := PackedByteArray()
		o.resize(used.size() * w)
		for k in used.size():
			for j in w:
				o[k * w + j] = s[used[k] * w + j]
		return o
	return null


static func vertex_count(surfs: Array) -> int:
	var n := 0
	for s in surfs:
		var v = (s["arr"] as Array)[Mesh.ARRAY_VERTEX]
		if v != null:
			n += (v as PackedVector3Array).size()
	return n


## Середина куска (по коре; нет коры — по всему) и его рамка (локальные м).
static func centre(surfs: Array) -> Dictionary:
	var ab := AABB()
	var first := true
	var sum := Vector3.ZERO
	var cnt := 0
	for pass_bark in [true, false]:
		for s in surfs:
			if bool(s["bark"]) != pass_bark:
				continue
			var v = (s["arr"] as Array)[Mesh.ARRAY_VERTEX]
			if v == null:
				continue
			for p in (v as PackedVector3Array):
				if pass_bark:
					sum += p
					cnt += 1
				if first:
					ab = AABB(p, Vector3.ZERO)
					first = false
				else:
					ab = ab.expand(p)
	var c := sum / float(cnt) if cnt > 0 else ab.get_center()
	return {"c": c, "aabb": ab, "bark_verts": cnt}


## 13.11: жёсткий остов куска — для оболочки тела (тонкие побеги и листья гнутся шейдером, plant_ground_press): ствол и
## оси главных ветвей до половины их длины за местом излома cut_d (у куска ствола — 0). Мало точек — вся кора, нет коры — всё.
static func core_points(surfs: Array, cut_d := 0.0, n := 72) -> PackedVector3Array:
	var core := []
	for s in surfs:
		if not s["bark"]:
			continue
		var arr: Array = s["arr"]
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var c0a = arr[Mesh.ARRAY_CUSTOM0]
		var c1a = arr[Mesh.ARRAY_CUSTOM1]
		if v == null or c0a == null or c1a == null:
			continue
		var pv := PackedVector3Array()
		for i in v.size():
			var c0 := _c4(c0a, i)
			if c0.w <= 0.0:
				pv.append(v[i])
				continue
			var c1 := _c4(c1a, i)
			var b := Vector3(c0.x, c0.y, c0.z)
			if b.distance_squared_to(Vector3(c1.x, c1.y, c1.z)) > SAME:
				continue
			if v[i].distance_to(b) < maxf(0.45 * c0.w, cut_d + 0.5 * maxf(c0.w - cut_d, 0.0)):
				pv.append(v[i])
		if pv.size() > 0:
			core.append({"arr": _only_verts(pv), "bark": true})
	var pts := hull_points(core, n)
	if pts.size() < 10:
		var bark := []
		for s in surfs:
			if s["bark"]:
				bark.append(s)
		pts = hull_points(bark, n)
	if pts.size() < 10:
		pts = hull_points(surfs, n)
	return pts


static func _only_verts(pv: PackedVector3Array) -> Array:
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = pv
	return a


## До n точек куска (кора и листва — поровну, шагом), для выпуклой оболочки тела.
static func hull_points(surfs: Array, n := 64) -> PackedVector3Array:
	var out := PackedVector3Array()
	var all := PackedVector3Array()
	for s in surfs:
		var v = (s["arr"] as Array)[Mesh.ARRAY_VERTEX]
		if v != null:
			all.append_array(v)
	if all.is_empty():
		return out
	var step := maxi(1, all.size() / n)
	for i in range(0, all.size(), step):
		out.append(all[i])
	# крайние по осям (один проход) — чтобы оболочка не была меньше куска
	var ex := [all[0], all[0], all[0], all[0], all[0], all[0]]
	for p in all:
		if p.x < ex[0].x: ex[0] = p
		if p.x > ex[1].x: ex[1] = p
		if p.y < ex[2].y: ex[2] = p
		if p.y > ex[3].y: ex[3] = p
		if p.z < ex[4].z: ex[4] = p
		if p.z > ex[5].z: ex[5] = p
	for p in ex:
		out.append(p)
	return out


## 13.11: кольцо ствола на высоте h (локальные м): середина и радиус — по кольцам коры ствола (CUSTOM0.w = 0) ниже и
## выше h (между — по высоте). {} — ствола нет.
static func trunk_ring(surfs: Array, h: float) -> Dictionary:
	var rings := {}
	for s in surfs:
		if not s["bark"]:
			continue
		var arr: Array = s["arr"]
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var c0a = arr[Mesh.ARRAY_CUSTOM0]
		for i in v.size():
			if c0a != null and _c4(c0a, i).w > 0.0:
				continue
			if absf(v[i].y - h) > 3.0:
				continue
			var key := int(roundf(v[i].y * 20.0))
			var rr: Array = rings.get(key, [Vector3.ZERO, 0, PackedVector3Array()])
			rr[0] += v[i]
			rr[1] += 1
			(rr[2] as PackedVector3Array).append(v[i])
			rings[key] = rr
	var lo := []
	var hi := []
	for key in rings:
		var rr: Array = rings[key]
		if int(rr[1]) < 4:
			continue
		var c: Vector3 = rr[0] / float(rr[1])
		var rad := 0.0
		for p in (rr[2] as PackedVector3Array):
			rad += Vector2(p.x - c.x, p.z - c.z).length()
		rad /= float(rr[1])
		if c.y <= h and (lo.is_empty() or h - c.y < h - (lo[0] as Vector3).y):
			lo = [c, rad]
		elif c.y > h and (hi.is_empty() or c.y - h < (hi[0] as Vector3).y - h):
			hi = [c, rad]
	if lo.is_empty() and hi.is_empty():
		return {}
	if lo.is_empty():
		lo = hi
	if hi.is_empty():
		hi = lo
	var t := 0.5
	if (hi[0] as Vector3).y > (lo[0] as Vector3).y:
		t = clampf((h - (lo[0] as Vector3).y) / ((hi[0] as Vector3).y - (lo[0] as Vector3).y), 0.0, 1.0)
	var cc: Vector3 = (lo[0] as Vector3).lerp(hi[0], t)
	return {"c": Vector3(cc.x, h, cc.z), "r": lerpf(lo[1], hi[1], t)}


## Торец: диск радиуса r в точке c (локальные), лицом вверх (пень) или вниз (кусок); края — рваные (щепа).
static func cap_mesh(c: Vector3, r: float, up: bool, mat: Material) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var seg := 20
	var ny := 1.0 if up else -1.0
	var pts := []
	for i in seg:
		var a := TAU * float(i) / float(seg)
		var jag := 1.0 + 0.08 * sin(a * 7.0 + c.x * 13.0) * (0.5 + 0.5 * sin(a * 3.0 + c.z * 5.0))
		var dy := 0.035 * r * sin(a * 5.0 + c.x) * ny       # щепа: край торчит
		pts.append([c + Vector3(cos(a) * r * jag, dy, sin(a) * r * jag), Vector2(0.5 + 0.5 * cos(a) * jag, 0.5 + 0.5 * sin(a) * jag)])
	for i in seg:
		var p0: Array = pts[i]
		var p1: Array = pts[(i + 1) % seg]
		var tri := [[c, Vector2(0.5, 0.5)], p0, p1] if not up else [[c, Vector2(0.5, 0.5)], p1, p0]
		for q in tri:
			st.set_normal(Vector3(0, ny, 0))
			st.set_uv(q[1])
			st.add_vertex(q[0])
	var m := st.commit()
	m.surface_set_material(0, mat)
	return m
