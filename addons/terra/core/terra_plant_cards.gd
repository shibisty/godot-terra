class_name TerraPlantCards
extends RefCounted
## IM2 (11.11, claude/impostor_im_plan.md): дерево средней дальности (вместо сетки LOD 1: 140–400 пикс. высоты) —
## карточки главных ветвей. Сетка LOD 0 делится на кусты треугольников по главной ветви (CUSTOM0.xyz — её опора;
## ствол, корни и листва прямо на стволе — свой куст); мелкие кусты сливаются с ближайшими (не больше MAX_CLUSTERS).
## У куста — три карточки по главным осям разброса точек: две вдоль длинной оси (плоскость наибольшего разброса и
## поперечная) и одна поперёк ветви — для вида вдоль неё (у ствола — две вертикальные крест-накрест). Каждая карточка — снимок своего куста ортокамерой вдоль её
## нормали в общий атлас (TerraImpostorBaker, те же три прохода и упаковка, что у импостера LOD 2): альбедо и
## покрытие, нормаль в осях растения, затенение, доля листвы; слой на ключ времени года (TerraPlantImpostor.keys_for).
## Карточки стоят в пространстве (объём и параллакс — настоящие), качаются ветром вокруг опоры своей ветви; карточка,
## повёрнутая к взгляду ребром, гаснет (её закрывает поперечная). Рисует terra_plant_cards.gdshader.

const SHADER := preload("res://addons/terra/shaders/terra_plant_cards.gdshader")
const MAX_CLUSTERS := 40
const SIZE := 512              ## сторона атласа
const PAD := 2                  ## пикс. между карточками
const MIN_PX := 8
const VERSION := 1


## Кусты треугольников по главной ветви: [{"c0": Vector4 (опора и длина ветви; ствол — 0), "phase", "tris":
## {поверхность: PackedInt32Array}, "pts": PackedVector3Array, "trunk": bool}].
static func clusters(mesh: Mesh, max_n := MAX_CLUSTERS) -> Array:
	var by := {}
	for s in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(s)
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var c0v = arr[Mesh.ARRAY_CUSTOM0]
		var col = arr[Mesh.ARRAY_COLOR]
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		if vs.is_empty() or idx.is_empty() or not (c0v is PackedFloat32Array):
			continue
		var c0: PackedFloat32Array = c0v
		for t in idx.size() / 3:
			var a := idx[t * 3]
			var w := c0[a * 4 + 3]
			var key := "trunk" if w <= 0.0 else "%d,%d,%d" % [roundi(c0[a * 4] * 100.0), roundi(c0[a * 4 + 1] * 100.0), roundi(c0[a * 4 + 2] * 100.0)]
			if not by.has(key):
				var ph := 0.0
				if col is PackedColorArray and (col as PackedColorArray).size() > a:
					ph = (col as PackedColorArray)[a].g
				by[key] = {"c0": Vector4(c0[a * 4], c0[a * 4 + 1], c0[a * 4 + 2], maxf(w, 0.0)), "phase": ph, "tris": {},
					"pts": [], "trunk": w <= 0.0}
			var cl: Dictionary = by[key]
			if not (cl["tris"] as Dictionary).has(s):
				cl["tris"][s] = []
			# Array (ссылка), не Packed*: Packed в словаре — значение, append ушёл бы в копию
			(cl["tris"][s] as Array).append_array([idx[t * 3], idx[t * 3 + 1], idx[t * 3 + 2]])
			# рамка карточки — по всем вершинам (по одной на треугольник лист вылезал бы за рамку — в соседнюю карточку атласа)
			(cl["pts"] as Array).append_array([vs[a], vs[idx[t * 3 + 1]], vs[idx[t * 3 + 2]]])
	var list: Array = by.values()
	# мелкие — в ближайший (по середине точек), пока кустов больше max_n
	while list.size() > max_n:
		var si := -1
		for i in list.size():
			if not list[i]["trunk"] and (si < 0 or (list[i]["pts"] as Array).size() < (list[si]["pts"] as Array).size()):
				si = i
		if si < 0:
			break
		var small: Dictionary = list.pop_at(si)
		var cs := _mean(small["pts"])
		var best := -1
		var bd := INF
		for i in list.size():
			if list[i]["trunk"]:
				continue
			var d := cs.distance_squared_to(_mean(list[i]["pts"]))
			if d < bd:
				bd = d
				best = i
		if best < 0:
			list.append(small)
			break
		var dst: Dictionary = list[best]
		for s in small["tris"]:
			if not (dst["tris"] as Dictionary).has(s):
				dst["tris"][s] = []
			(dst["tris"][s] as Array).append_array(small["tris"][s])
		(dst["pts"] as Array).append_array(small["pts"])
	for cl in list:
		cl["pts"] = PackedVector3Array(cl["pts"])
		for k in cl["tris"]:
			cl["tris"][k] = PackedInt32Array(cl["tris"][k])
	return list


static func _mean(p: Variant) -> Vector3:
	var m := Vector3.ZERO
	for v in p:
		m += v
	return m / maxf(1.0, p.size())


## Главные оси разброса точек (по убыванию разброса): [e0, e1, e2].
static func axes(p: PackedVector3Array) -> Array:
	var m := _mean(p)
	var c := [[0.0, 0.0, 0.0], [0.0, 0.0, 0.0], [0.0, 0.0, 0.0]]
	for v in p:
		var d := v - m
		for i in 3:
			for j in 3:
				c[i][j] += d[i] * d[j]
	# Якоби для симметричной 3 × 3
	var V := [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]
	for it in 24:
		var p_ := 0
		var q := 1
		var mx := absf(c[0][1])
		if absf(c[0][2]) > mx:
			mx = absf(c[0][2])
			p_ = 0
			q = 2
		if absf(c[1][2]) > mx:
			mx = absf(c[1][2])
			p_ = 1
			q = 2
		if mx < 1e-9:
			break
		var th := 0.5 * atan2(2.0 * c[p_][q], c[q][q] - c[p_][p_])
		var cs := cos(th)
		var sn := sin(th)
		for k in 3:
			var a: float = c[k][p_]
			var b: float = c[k][q]
			c[k][p_] = cs * a - sn * b
			c[k][q] = sn * a + cs * b
		for k in 3:
			var a: float = c[p_][k]
			var b: float = c[q][k]
			c[p_][k] = cs * a - sn * b
			c[q][k] = sn * a + cs * b
		for k in 3:
			var a: float = V[k][p_]
			var b: float = V[k][q]
			V[k][p_] = cs * a - sn * b
			V[k][q] = sn * a + cs * b
	var ev := []
	for i in 3:
		ev.append([float(c[i][i]), Vector3(V[0][i], V[1][i], V[2][i]).normalized()])
	ev.sort_custom(func(x, y): return x[0] > y[0])
	return [ev[0][1], ev[1][1], ev[2][1]]


## Карточки кустов: [{"cl": номер куста, "u", "v", "n" (базис карточки; n — нормаль), "o" (середина), "w", "h" (м)}].
static func cards_of(cls: Array) -> Array:
	var out := []
	for ci in cls.size():
		var cl: Dictionary = cls[ci]
		var pts: PackedVector3Array = cl["pts"]
		if pts.size() < 3:
			continue
		var planes := []
		if cl["trunk"]:
			planes = [[Vector3.UP, Vector3.BACK], [Vector3.UP, Vector3.RIGHT]]
		else:
			var e := axes(pts)
			planes = [[e[0], e[2]], [e[0], e[1]], [e[1], e[0]]]   # третья — поперёк ветви (вид вдоль неё)
		for pl in planes:
			var u: Vector3 = pl[0]
			var n: Vector3 = pl[1]
			var v := n.cross(u).normalized()
			var lo := Vector3(INF, INF, 0.0)
			var hi := Vector3(-INF, -INF, 0.0)
			var dn := 0.0
			for p in pts:
				var a := p.dot(u)
				var b := p.dot(v)
				lo.x = minf(lo.x, a)
				lo.y = minf(lo.y, b)
				hi.x = maxf(hi.x, a)
				hi.y = maxf(hi.y, b)
				dn += p.dot(n)
			dn /= pts.size()
			var w := hi.x - lo.x
			var h := hi.y - lo.y
			if w < 1e-3 or h < 1e-3:
				continue
			var o := u * (0.5 * (lo.x + hi.x)) + v * (0.5 * (lo.y + hi.y)) + n * dn
			out.append({"cl": ci, "u": u, "v": v, "n": n, "o": o, "w": w * 1.03 + 0.05, "h": h * 1.03 + 0.05})
	return out


## Раскладка карточек в атлас SIZE × SIZE полками (плотность — одна на все: текселей на метр). Записывает в карточки
## "px" (Rect2i); возвращает плотность.
static func pack(cards: Array) -> float:
	var area := 0.0
	for c in cards:
		area += float(c["w"]) * float(c["h"])
	var dens := sqrt(0.8 * SIZE * SIZE / maxf(area, 1e-4))
	for attempt in 30:
		if _shelf(cards, dens):
			return dens
		dens *= 0.93
	return dens


static func _shelf(cards: Array, dens: float) -> bool:
	var order := range(cards.size())
	order.sort_custom(func(a, b): return float(cards[a]["h"]) > float(cards[b]["h"]))
	var x := 0
	var y := 0
	var row := 0
	for i in order:
		var c: Dictionary = cards[i]
		var w := maxi(MIN_PX, ceili(float(c["w"]) * dens))
		var h := maxi(MIN_PX, ceili(float(c["h"]) * dens))
		if x + w > SIZE:
			x = 0
			y += row + PAD
			row = 0
		if y + h > SIZE or w > SIZE:
			return false
		c["px"] = Rect2i(x, y, w, h)
		x += w + PAD
		row = maxi(row, h)
	return true


## Сетка куста (только его треугольники и вершины — копия всех вершин исходной на каждый куст съедала память: 40 кустов
## × все варианты, 12.11 — нехватка памяти в стенде) с материалами исходной.
static func cluster_mesh(src: Mesh, cl: Dictionary) -> ArrayMesh:
	var m := ArrayMesh.new()
	for s in src.get_surface_count():
		if not (cl["tris"] as Dictionary).has(s):
			continue
		var arr := _compact(src.surface_get_arrays(s), cl["tris"][s])
		var fmt := int(src.surface_get_format(s))
		var fl: int = fmt & (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT \
			| Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT \
			| Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT \
			| Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT)
		m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, fl)
		m.surface_set_material(m.get_surface_count() - 1, src.surface_get_material(s))
	return m


## Массивы поверхности только с вершинами треугольников idx (индексы — заново): у каждого массива вершин шаг —
## размер / число вершин (вектор — 1, касательные — 4, свои данные — 4 и т. п.).
static func _compact(arr: Array, idx: PackedInt32Array) -> Array:
	var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var n := vs.size()
	var remap := PackedInt32Array()
	remap.resize(n)
	remap.fill(-1)
	var used := PackedInt32Array()
	var ni := PackedInt32Array()
	ni.resize(idx.size())
	for k in idx.size():
		var v := idx[k]
		if remap[v] < 0:
			remap[v] = used.size()
			used.append(v)
		ni[k] = remap[v]
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	for a in Mesh.ARRAY_MAX:
		var src = arr[a]
		if a == Mesh.ARRAY_INDEX or src == null:
			continue
		var sz: int = src.size()
		if n == 0 or sz % n != 0:
			continue
		var st := sz / n
		var dst = src.duplicate()
		dst.resize(used.size() * st)
		for j in used.size():
			var o := used[j] * st
			for q in st:
				dst[j * st + q] = src[o + q]
		out[a] = dst
	out[Mesh.ARRAY_INDEX] = ni
	return out


## Раскладка запекания: [{"mesh", "xform"}] и размер ортокамеры (м) — атлас SIZE пикс. = SIZE / dens м; карточка c
## встаёт своей серединой в середину своего прямоугольника атласа, нормалью к камере (+z), u → x, v → y.
static func bake_items(src: Mesh, cls: Array, cards: Array, dens: float) -> Array:
	var meshes := {}
	var items := []
	var half := 0.5 * SIZE / dens
	for c in cards:
		var ci: int = c["cl"]
		if not meshes.has(ci):
			meshes[ci] = cluster_mesh(src, cls[ci])
		var r: Rect2i = c["px"]
		var center := Vector3((r.position.x + 0.5 * r.size.x) / dens - half, half - (r.position.y + 0.5 * r.size.y) / dens, 0.0)
		var rot := Basis(c["u"], c["v"], c["n"]).transposed()
		var o: Vector3 = c["o"]
		items.append({"mesh": meshes[ci], "xform": Transform3D(rot, center - rot * o)})
	return items


## Сетка карточек (четырёхугольники в осях растения; UV — прямоугольник атласа; CUSTOM0 — опора и длина ветви куста,
## COLOR.g — фаза ветви, COLOR.r — 0.34 (не корень); NORMAL — нормаль карточки).
static func mesh_data(cls: Array, cards: Array, dens: float) -> Dictionary:
	var vs := PackedVector3Array()
	var ns := PackedVector3Array()
	var uvs := PackedVector2Array()
	var cols := PackedColorArray()
	var c0 := PackedFloat32Array()
	var idx := PackedInt32Array()
	var lo := Vector3(INF, INF, INF)
	var hi := -lo
	for c in cards:
		var cl: Dictionary = cls[int(c["cl"])]
		var r: Rect2i = c["px"]
		var hw := 0.5 * float(r.size.x) / dens
		var hh := 0.5 * float(r.size.y) / dens
		var u: Vector3 = c["u"]
		var v: Vector3 = c["v"]
		var o: Vector3 = c["o"]
		var b := vs.size()
		var corners := [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]
		for k in 4:
			var q: Vector2 = corners[k]
			var p := o + u * (q.x * hw) + v * (q.y * hh)
			vs.append(p)
			lo = lo.min(p)
			hi = hi.max(p)
			ns.append(c["n"])
			uvs.append(Vector2((r.position.x + (q.x * 0.5 + 0.5) * r.size.x) / SIZE,
				(r.position.y + (0.5 - q.y * 0.5) * r.size.y) / SIZE))
			cols.append(Color(0.0 if cl["trunk"] else 0.34, float(cl["phase"]), 1.0, 1.0))
			var cv: Vector4 = cl["c0"]
			c0.append_array([cv.x, cv.y, cv.z, cv.w])
		idx.append_array([b, b + 1, b + 2, b, b + 2, b + 3])
	var pad := (hi - lo).length() * 0.1
	return {"v": vs, "n": ns, "uv": uvs, "col": cols, "c0": c0, "idx": idx,
		"aabb": AABB(lo - Vector3(pad, pad, pad), hi - lo + Vector3(2 * pad, 2 * pad, 2 * pad))}


## Сетка карточек по данным mesh_data (их и кладём в кэш на диске).
## 27.11: skip_trunk — без карточек ствола (их вершины помечены COLOR.r = 0): ствол рисуется сеткой (add_trunk).
static func mesh_from(d: Dictionary, skip_trunk := false) -> ArrayMesh:
	var d_idx: PackedInt32Array = d["idx"]
	if skip_trunk:
		var cols: PackedColorArray = d["col"]
		var keep := PackedInt32Array()
		for q in d_idx.size() / 6:
			if cols[d_idx[q * 6]].r > 0.1:
				keep.append_array(d_idx.slice(q * 6, q * 6 + 6))
		if not keep.is_empty():
			d_idx = keep
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = d["v"]
	arr[Mesh.ARRAY_NORMAL] = d["n"]
	arr[Mesh.ARRAY_TEX_UV] = d["uv"]
	arr[Mesh.ARRAY_COLOR] = d["col"]
	arr[Mesh.ARRAY_CUSTOM0] = d["c0"]
	arr[Mesh.ARRAY_INDEX] = d_idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {},
		Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	m.custom_aabb = d["aabb"]
	return m


## 27.11: ствол сеткой. Карточки ствола — две плоские картинки крест-накрест: вблизи ствол плоский, с зубчатым краем,
## под углом двоится (снимки lodcmp 26.11: у берёзы «два ствола»), и при смене LOD 0 → 1 у кустов и подроста в 4–20 м
## это видно. Здесь в сетку карточек добавляются треугольники ствола и корней (CUSTOM0.w ≤ 0) поверхностей коры сетки
## src (LOD 1) с её материалами. Возвращает число добавленных треугольников.
static func add_trunk(mesh: ArrayMesh, src: Mesh) -> int:
	var n := 0
	if mesh == null or src == null:
		return 0
	for s in src.get_surface_count():
		var mat := src.surface_get_material(s) as ShaderMaterial
		if mat == null or mat.shader == null or TerraEngine.shader_file(mat.shader) != "terra_plant_bark.gdshader":
			continue
		var arr := src.surface_get_arrays(s)
		var c0v = arr[Mesh.ARRAY_CUSTOM0]
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		if not (c0v is PackedFloat32Array) or idx.is_empty():
			continue
		var c0: PackedFloat32Array = c0v
		var tri := PackedInt32Array()
		for t in idx.size() / 3:
			if c0[idx[t * 3] * 4 + 3] <= 0.0:
				tri.append_array(idx.slice(t * 3, t * 3 + 3))
		if tri.is_empty():
			continue
		var fmt := int(src.surface_get_format(s))
		var fl: int = fmt & (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT \
			| Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT \
			| Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT \
			| Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT)
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _compact(arr, tri), [], {}, fl)
		mesh.surface_set_material(mesh.get_surface_count() - 1, mat)
		n += tri.size() / 3
	return n


static func cards_mesh(cls: Array, cards: Array, dens: float) -> ArrayMesh:
	return mesh_from(mesh_data(cls, cards, dens))


## Всё для запекания: {"items", "cam", "cards", "clusters", "dens"} или пусто.
static func prepare(mesh0: Mesh) -> Dictionary:
	var cls := clusters(mesh0)
	if cls.is_empty():
		return {}
	var cards := cards_of(cls)
	if cards.is_empty():
		return {}
	var dens := pack(cards)
	return {"items": bake_items(mesh0, cls, cards, dens), "cam": SIZE / dens, "cards": cards, "clusters": cls, "dens": dens,
		"mesh": mesh_data(cls, cards, dens)}


## Материал карточек: атласы (TerraPlantImpostor.build), ключи, ветер и времена года — из материалов сетки.
static func material(built: Dictionary, mats: Array) -> ShaderMaterial:
	return TerraPlantImpostor.material(built, mats, SHADER)
