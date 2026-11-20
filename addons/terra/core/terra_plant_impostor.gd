class_name TerraPlantImpostor
extends RefCounted
## IM1 (11.11, claude/impostor_im_plan.md): импостер дерева средней дальности — вместо сетки LOD 2 (45–140 пикс.
## высоты) и её тени. Атлас видов верхней полусферы (полуоктаэдр N × N, вид — клетка CELL пикс.), на каждый ключевой
## кадр времени года — слой массива текстур (у вечнозелёных один, у листопадных — зима, весна, лето, осень, листопад):
## tex0 — альбедо (sRGB, домножено на покрытие) и покрытие, tex1 — нормаль в осях растения (октаэдр), затенение в кроне
## (COLOR.a), доля листвы. Запекает TerraImpostorBaker (сцена из N² копий сетки LOD 0 в ортокамере, три прохода
## шейдеров растений с imp_bake — terra_plant_imp_bake.gdshaderinc), рисует terra_plant_impostor.gdshader.

const SHADER := preload("res://addons/terra/shaders/terra_plant_impostor.gdshader")
const N := 8                  ## видов по стороне (как IMP_N в шейдере)
const CELL := 96              ## пикс. на вид (дерево до 140 пикс. высоты — вид ~1:1 у верхней границы LOD 2)
const SIZE := N * CELL        ## сторона атласа
const MARGIN := 1.02          ## клетка вида — диаметр шара × MARGIN
const KEYS_EVERGREEN := [0.55]
const KEYS_DECIDUOUS := [0.05, 0.33, 0.55, 0.78, 0.87]
const VERSION := 2            ## версия запекания (ключ кэша)
const COMMON := ["plant_height", "wind_trunk", "wind_branch", "wind_leaf", "wind_resp", "evergreen", "leaf_out",
	"leaf_fall", "time_scale"]


## Полуоктаэдр (верхняя полусфера, ось y): направление → [0, 1]² (как imp_hemi в шейдере).
static func hemi_enc(d: Vector3) -> Vector2:
	d.y = maxf(d.y, 0.0)
	d /= absf(d.x) + absf(d.y) + absf(d.z)
	return Vector2(d.x + d.z, d.z - d.x) * 0.5 + Vector2(0.5, 0.5)


static func hemi_dec(u: Vector2) -> Vector3:
	var p := u * 2.0 - Vector2.ONE
	var x := 0.5 * (p.x - p.y)
	var z := 0.5 * (p.x + p.y)
	return Vector3(x, 1.0 - absf(x) - absf(z), z).normalized()


## Направление вида клетки (i, j).
static func frame_dir(i: int, j: int) -> Vector3:
	return hemi_dec(Vector2(i, j) / float(N - 1))


## Базис вида d (d — к зрителю): [вправо, вверх] (как imp_basis в шейдере).
static func frame_basis(d: Vector3) -> Array:
	var up := Vector3(0, 0, -1) if absf(d.y) > 0.999 else Vector3.UP
	var r := up.cross(d).normalized()
	return [r, d.cross(r)]


## Поворот копии сетки в сцене запекания: вид d — к камере (+z), его «вправо» — x, «вверх» — y.
static func frame_rotation(d: Vector3) -> Basis:
	var b := frame_basis(d)
	return Basis(b[0], b[1], d).transposed()


## Ключи времени года по материалам сетки: вечнозелёные — лето (и цветение, если есть цветы); листопадные — зима,
## молодая листва, цветение, лето, осенний цвет, листопад (по leaf_out / leaf_fall / autumn листвы и окну цветения).
## Между ключами шейдер смешивает два соседних — ключ на каждую смену вида кроны.
static func keys_for(mats: Array) -> Array:
	var leaf: ShaderMaterial = null
	var flower: ShaderMaterial = null
	for m in mats:
		if m is ShaderMaterial and (m as ShaderMaterial).shader != null:
			var f := TerraEngine.shader_file((m as ShaderMaterial).shader)
			if f == "terra_plant_leaf.gdshader" and leaf == null:
				leaf = m
			elif f == "terra_plant_flower.gdshader":
				flower = m
	var keys := []
	var bloom := -1.0
	if flower != null and flower.get_shader_parameter("bloom") is Vector4:
		var b: Vector4 = flower.get_shader_parameter("bloom")
		bloom = 0.5 * (b.y + b.z)
	if leaf == null or leaf.get_shader_parameter("evergreen") != false:
		keys = [0.55]
	else:
		var lo = leaf.get_shader_parameter("leaf_out")
		var lf = leaf.get_shader_parameter("leaf_fall")
		var au = leaf.get_shader_parameter("autumn")
		var o: Vector2 = lo if lo is Vector2 else Vector2(0.28, 0.36)
		var fa: Vector2 = lf if lf is Vector2 else Vector2(0.8, 0.9)
		var a: Vector2 = au if au is Vector2 else Vector2(0.74, 0.82)
		keys = [0.05, o.y + 0.02, 0.6, 0.5 * (a.x + a.y) + 0.03, 0.5 * (fa.x + fa.y)]
	if bloom > 0.0:
		keys.append(bloom)
	keys.sort()
	var out := []
	for k in keys:
		var v := fposmod(float(k), 1.0)
		if out.is_empty() or v - float(out[-1]) > 0.03:
			out.append(snappedf(v, 0.001))
	return out.slice(0, 8)


## Шар дерева (осей растения): центр — середина рамки сетки, радиус — до самой дальней вершины (рамка по углам
## завышала бы его в √3 раза: дерево заняло бы треть клетки вида).
static func sphere_of(mesh: Mesh) -> Vector4:
	var ab := mesh.get_aabb()
	var c := ab.get_center()
	var r2 := 0.0
	for s in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(s)
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		for v in vs:
			r2 = maxf(r2, (v - c).length_squared())
	return Vector4(c.x, c.y, c.z, sqrt(r2) + 0.05)


## Ключ кэша на диске: сетка варианта (ключ кэша сеток), ключи, размер атласа, версия.
static func cache_key(mesh_key: String, keys: Array) -> String:
	return "%s|%s|%d|%d|%d" % [mesh_key, str(keys), N, CELL, VERSION]


## Окно времени года (12.11, видеопамять: все ключи всех вариантов — сотни МБ): номера двух ключей вокруг s
## (по возрастанию; так их смешивает шейдер — и через конец года), у ≤ 2 ключей — все.
static func season_window(keys: Array, s: float) -> Array:
	var n := keys.size()
	if n <= 2:
		return range(n)
	s = fposmod(s, 1.0)
	var ka := n - 1
	for k in n:
		if float(keys[k]) <= s:
			ka = k
	var kb := (ka + 1) % n
	return [mini(ka, kb), maxi(ka, kb)]


## Готовый импостер из картинок запекания: {"tex0", "tex1": Texture2DArray, "sphere", "keys", "bytes"}; sel — номера
## ключей, которые загрузить в видеопамять (пусто — все; см. season_window).
static func build(baked: Dictionary, compress := true, sel := []) -> Dictionary:
	var l0: Array[Image] = []
	var l1: Array[Image] = []
	var keys: Array = baked["keys"]
	if sel.is_empty():
		sel = range(keys.size())
	var ks := []
	for k in sel:
		if int(k) >= (baked["t0"] as Array).size() or int(k) >= (baked["t1"] as Array).size():
			continue
		l0.append(_prep(baked["t0"][int(k)], compress))
		l1.append(_prep(baked["t1"][int(k)], compress))
		ks.append(keys[int(k)] if int(k) < keys.size() else 0.55)
	if l0.is_empty() or l0.size() != l1.size():
		return {}
	var t0 := Texture2DArray.new()
	var t1 := Texture2DArray.new()
	if t0.create_from_images(l0) != OK or t1.create_from_images(l1) != OK:
		return {}
	var bytes := 0
	for img in l0 + l1:
		bytes += img.get_data_size()
	return {"tex0": t0, "tex1": t1, "sphere": baked["sphere"], "keys": ks, "bytes": bytes}


static func _prep(src: Image, compress: bool) -> Image:
	var img := src.duplicate() as Image
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	img.generate_mipmaps()
	if compress:
		img.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_GENERIC)
	return img


## Материал импостера: атласы, шар, ключи; ветер и времена года — из материалов сетки (кора, листва).
static func material(built: Dictionary, mats: Array, shader: Shader = SHADER) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = shader
	m.set_shader_parameter("imp_tex0", built["tex0"])
	m.set_shader_parameter("imp_tex1", built["tex1"])
	var s: Vector4 = built["sphere"]
	m.set_shader_parameter("imp_sphere", s)
	m.set_shader_parameter("imp_half", s.w * MARGIN)
	var keys: Array = built["keys"]
	var k0 := Vector4.ZERO
	var k1 := Vector4.ZERO
	for i in mini(keys.size(), 8):
		if i < 4:
			k0[i] = float(keys[i])
		else:
			k1[i - 4] = float(keys[i])
	m.set_shader_parameter("imp_keys0", k0)
	m.set_shader_parameter("imp_keys1", k1)
	m.set_shader_parameter("imp_nkeys", keys.size())
	for src in mats:
		if not (src is ShaderMaterial):
			continue
		for k in COMMON:
			var v = (src as ShaderMaterial).get_shader_parameter(k)
			if v != null:
				m.set_shader_parameter(k, v)
		if TerraEngine.shader_file((src as ShaderMaterial).shader) in ["terra_plant_leaf.gdshader", "terra_plant_needle.gdshader"]:
			for k in ["translucency", "top_gloss"]:
				var v = (src as ShaderMaterial).get_shader_parameter(k)
				if v != null:
					m.set_shader_parameter(k, v)
	TerraSnow.register(m)          # снег погоды — как у материалов сеток
	return m


## Сетка импостера: один четырёхугольник (углы — в UV; положение считает шейдер), рамка — шар дерева с запасом на ветер.
static func quad_mesh(sphere: Vector4) -> ArrayMesh:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO])
	arr[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)])
	arr[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK, Vector3.BACK])
	arr[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var c := Vector3(sphere.x, sphere.y, sphere.z)
	var r := sphere.w * 1.15
	m.custom_aabb = AABB(c - Vector3(r, r, r), Vector3(2 * r, 2 * r, 2 * r))
	return m
