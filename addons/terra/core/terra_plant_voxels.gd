@tool
class_name TerraPlantVoxels
extends RefCounted
## VP2v (прототип, claude/veg_perf_plan.md): дальнее дерево вокселями вместо плоского импостора — в духе «Nanite
## Voxels» UE 5.7 (воксели около пикселя, непрозрачность и нормали — по содержимому клетки). Сетка LOD 0 (кора,
## листва, цветы, плоды; карточки — по альфе атласа) → terracore plant_voxelize → разреженные воксели по уровням
## (64 → 32 → 16 → 8 → 4 клетки по наибольшей оси, 24 байта на воксель). Отрисовка — обычным конвейером Godot (свет,
## тени, туман, TAA): сетка из N четырёхугольников, вершинный шейдер берёт воксель i из текстуры данных
## (terra_plant_voxel.gdshader) и ставит квадрат размером с клетку лицом к камере (в проходе теней — к солнцу);
## покрытие — случайным отбрасыванием по непрозрачности (TAA усредняет), цвет — как у листвы и коры по времени года.
## Уровень — по размеру вокселя на экране (voxel_px). Сетка четырёхугольников общая (по числу, с запасом), текстура и
## материал — на вариант × уровень.

const SHADER := preload("res://addons/terra/shaders/terra_plant_voxel.gdshader")
## Клеток по наибольшей оси на подробном уровне и уровней (64 → 4).
const RES := 64
const LEVELS := 5
## Вокселей в строке текстуры данных; байт (текселей RGBA8 × 4) на воксель — terracore VOX_BYTES.
const ROW := 256
const BYTES := 24
## Воксель на экране, пикс.: уровень — самый подробный, чей воксель не мельче этого (и не крупнее ×2).
const VOXEL_PX := 1.5
## Квадрат вокселя крупнее клетки (стороной): нет щелей между вокселями под углом; непрозрачность — меньше на столько
## же по площади (пропускание толщи вокселей то же).
const GROW := 1.25
## Внутренние воксели (снаружи по 6 осям пропускание меньше) — не храним.
const CULL := 0.02

static var _quad_meshes := {}
static var _qm_mutex := Mutex.new()
## Готовые воксели вариантов (build) по ключу сетки LOD 0 (TerraPlant.cache_key): лес берёт отсюда.
static var cache := {}


static func available() -> bool:
	return TerraPlantLab.available() and TerraNative.core().has_method("plant_voxelize")


## Атласы карточек из материалов LOD 0 (главный поток: текстуры → картинки) и признаки для вокселизации.
## mats — [кора, листва, цветы, плоды] (TerraPlantLab.materials / поверхности сетки).
static func atlas_inputs(mats: Array) -> Dictionary:
	var out := {}
	var keys := [null, "leaf_tex", "flower_tex", "fruit_tex"]
	for si in range(1, 4):
		if si >= mats.size() or mats[si] == null:
			continue
		var m: ShaderMaterial = mats[si]
		var t = m.get_shader_parameter(keys[si])
		if not (t is Texture2D):
			continue
		var img: Image = (t as Texture2D).get_image()
		if img == null:
			continue
		img = img.duplicate()
		if img.is_compressed():
			img.decompress()
		img.clear_mipmaps()
		if img.get_format() != Image.FORMAT_RGBA8:
			img.convert(Image.FORMAT_RGBA8)
		out[si] = {"atlas": img.get_data(), "aw": img.get_width(), "ah": img.get_height()}
	var bm: ShaderMaterial = mats[0] if mats.size() > 0 else null
	var yr := Vector2(0.012, 0.05)
	if bm != null:
		yr = bm.get_shader_parameter("young_r") if bm.get_shader_parameter("young_r") != null else yr
		var age := float(bm.get_shader_parameter("tree_age") if bm.get_shader_parameter("tree_age") != null else 0.7)
		yr.y *= lerpf(1.6, 1.0, age)
	var lm: ShaderMaterial = mats[1] if mats.size() > 1 else null
	var ev := true
	if lm != null and lm.get_shader_parameter("evergreen") != null:
		ev = bool(lm.get_shader_parameter("evergreen"))
	out["young_r"] = yr
	out["cull_leaves"] = ev
	return out


## Вход plant_voxelize: массивы LOD 0 генератора (raw — generate_raw) и атласы (atlas_inputs). Любой поток.
static func surfaces_input(raw0: Dictionary, atl: Dictionary, opts := {}) -> Dictionary:
	var surfs := []
	for si in TerraPlantLab.SURFACES.size():
		var m: Dictionary = raw0.get(TerraPlantLab.SURFACES[si], {})
		if m.is_empty() or int(m.get("verts", 0)) == 0:
			continue
		# вес цвета (тень / площадь в среднем по направлениям): карточки — 0.5, замкнутые (кора) — 0.25; плотность по
		# осям — по нормали граней (terracore)
		var d := {"pos": m["pos"], "nrm": m["nrm"], "uv": m["uv"], "col": m["col"], "idx": m["idx"], "kind": si,
			"g": 0.25 if si == 0 else 0.5}
		if atl.has(si):
			d.merge(atl[si])
		elif si == 3:
			d["g"] = 0.25      # плоды объёмные (шар, жёлудь, шишка); карточка — с атласом
		surfs.append(d)
	return {"surfaces": surfs, "res": int(opts.get("res", RES)), "levels": int(opts.get("levels", LEVELS)),
		"spp": float(opts.get("spp", 16.0)), "cull": float(opts.get("cull", CULL)),
		"cull_leaves": bool(atl.get("cull_leaves", true)), "young_r": atl.get("young_r", Vector2(0.012, 0.05))}


## Вокселизация (любой поток): → {origin, levels: [{dims, cell, count, culled, bricks, cover, data}], area, samples, ms}.
static func voxelize(inp: Dictionary) -> Dictionary:
	if not available():
		return {}
	return TerraNative.core().call("plant_voxelize", inp)


## Байт вокселей (все уровни) и оценка памяти разреженной раскладки блоками 4 × 4 × 4 (64 вокселя на блок).
static func memory(vox: Dictionary) -> Dictionary:
	var lst := 0
	var brk := 0
	for L in vox.get("levels", []):
		lst += int(L["count"]) * BYTES
		brk += int(L["bricks"]) * 64 * BYTES
	return {"list": lst, "bricks": brk}


## Материалы [кора, листва, цветы, плоды] из поверхностей сетки растения (по именам поверхностей).
static func mesh_materials(mesh: Mesh) -> Array:
	var out := []
	for sname in TerraPlantLab.SURFACES:
		var mm: Material = null
		if mesh != null:
			for si in mesh.get_surface_count():
				if (mesh as ArrayMesh).surface_get_name(si) == sname:
					mm = mesh.surface_get_material(si)
		out.append(mm)
	return out


## Ресурсы отрисовки (главный поток): {levels: [{count, cell, material, mesh, tex}], aabb, bytes}. mats — материалы LOD 0
## вида (цвета листвы, коры, цветов, плодов — оттуда; время года, ветер — instance-параметры как у сеток).
## skip_above > 0 — уровни, где вокселей больше, в видеопамять не грузятся (material = null: не рисуются).
static func build(vox: Dictionary, mats: Array, skip_above := 0) -> Dictionary:
	var out := {"levels": [], "aabb": AABB(), "bytes": 0}
	var lv: Array = vox.get("levels", [])
	if lv.is_empty():
		return out
	var org: Vector3 = vox["origin"]
	var d0: Vector3i = lv[0]["dims"]
	out["aabb"] = AABB(org, Vector3(d0) * float(lv[0]["cell"]))
	var base := ShaderMaterial.new()
	base.shader = SHADER
	_copy_colors(base, mats)
	for L in lv:
		var n := int(L["count"])
		var e := {"count": n, "cell": float(L["cell"]), "dims": L["dims"], "material": null, "mesh": null}
		if n > 0 and (skip_above <= 0 or n <= skip_above):
			var rows := (n + ROW - 1) / ROW
			var data: PackedByteArray = (L["data"] as PackedByteArray).duplicate()
			data.resize(ROW * BYTES * rows)
			var img := Image.create_from_data(ROW * BYTES / 4, rows, false, Image.FORMAT_RGBA8, data)
			var tex := ImageTexture.create_from_image(img)
			var m: ShaderMaterial = base.duplicate()
			m.set_shader_parameter("vox_data", tex)
			m.set_shader_parameter("vox_count", n)
			m.set_shader_parameter("vox_origin", org)
			m.set_shader_parameter("vox_cell", float(L["cell"]))
			e["material"] = m
			e["mesh"] = quad_mesh(n)
			e["tex"] = tex
			out["bytes"] += data.size()
		out["levels"].append(e)
	return out


## Цвета и признаки вида — из материалов сеток (кора, листва, цветы, плоды).
static func _copy_colors(m: ShaderMaterial, mats: Array) -> void:
	var lm: ShaderMaterial = mats[1] if mats.size() > 1 else null
	var bm: ShaderMaterial = mats[0] if mats.size() > 0 else null
	var fm: ShaderMaterial = mats[2] if mats.size() > 2 else null
	var rm: ShaderMaterial = mats[3] if mats.size() > 3 else null
	var common := ["plant_height", "wind_trunk", "wind_branch", "wind_leaf", "wind_resp", "evergreen", "leaf_out",
		"leaf_fall"]
	for src in [bm, lm]:
		if src == null:
			continue
		for k in common:
			var v = src.get_shader_parameter(k)
			if v != null:
				m.set_shader_parameter(k, v)
	if lm != null:
		for k in ["color_live", "color_dry", "color_dead", "autumn", "color_autumn", "color_spring", "translucency",
				"sun_shade", "under_light", "top_gloss"]:
			var v = lm.get_shader_parameter(k)
			if v != null:
				m.set_shader_parameter(k, v)
		var lt = lm.get_shader_parameter("leaf_tex")
		if lm.get_shader_parameter("tex_color") != null and float(lm.get_shader_parameter("tex_color")) > 0.5 and lt is Texture2D:
			# свои картинки листьев: цвет — средний по атласу (оттенок состояния — сдвигом от живого цвета)
			m.set_shader_parameter("leaf_tex_color", atlas_mean(lt))
			m.set_shader_parameter("tex_color", 1.0)
	_copy_map(m, bm, {"tint": "bark_tint", "tint_top": "bark_tint_top",
		"top_from": "bark_top_from", "top_blend": "bark_top_blend", "tint_base": "bark_tint_base", "base_to": "bark_base_to",
		"young_color": "young_color", "twig_tint": "twig_tint", "dead_tint": "dead_tint"})
	if bm != null:
		# средний цвет коры: среднее линейных по всей текстуре (TerraPlantLab.mean_color, как bark_mean)
		var bt = bm.get_shader_parameter("bark_alb")
		var bc = bm.get_shader_parameter("bark_mean")
		m.set_shader_parameter("bark_color", texture_mean_linear(bt) if bt is Texture2D else (bc if bc != null else Vector3(0.3, 0.25, 0.2)))
	_copy_map(m, fm, {"bloom": "flower_bloom", "spread": "flower_spread", "color_faded": "color_faded"})
	if fm != null and fm.get_shader_parameter("flower_tex") is Texture2D:
		m.set_shader_parameter("flower_color", atlas_mean(fm.get_shader_parameter("flower_tex")))
	_copy_map(m, rm, {"fruit": "fruit", "spread": "fruit_spread", "fruit_type": "fruit_type",
		"color_unripe": "color_unripe", "color_ripe": "color_ripe"})
	if rm != null and rm.get_shader_parameter("fruit_tex") is Texture2D:
		m.set_shader_parameter("fruit_tex_color", atlas_mean(rm.get_shader_parameter("fruit_tex")))


static func _copy_map(m: ShaderMaterial, src: ShaderMaterial, map: Dictionary) -> void:
	if src == null:
		return
	for k in map:
		var v = src.get_shader_parameter(k)
		if v != null:
			m.set_shader_parameter(map[k], v)


## Средний линейный цвет текстуры (каждый пиксель sRGB → линейный, затем среднее) — Vector3.
static func texture_mean_linear(t: Texture2D) -> Vector3:
	var c := TerraPlantLab.mean_color(t)
	return Vector3(c.r, c.g, c.b)


## Средний цвет атласа по закрытым пикселям (альфа ≥ 0.5), sRGB.
static func atlas_mean(t: Texture2D) -> Color:
	var img := t.get_image()
	if img == null:
		return Color(0.6, 0.6, 0.6)
	img = img.duplicate()
	if img.is_compressed():
		img.decompress()
	img.clear_mipmaps()
	img.convert(Image.FORMAT_RGBA8)
	var d := img.get_data()
	var s := Vector3.ZERO
	var n := 0
	for i in range(0, d.size(), 4 * 7):
		if d[i + 3] >= 128:
			var c := Color.from_rgba8(d[i], d[i + 1], d[i + 2]).srgb_to_linear()
			s += Vector3(c.r, c.g, c.b)
			n += 1
	if n == 0:
		return Color(0.6, 0.6, 0.6)
	s /= n
	return Color(s.x, s.y, s.z).linear_to_srgb()


## Общая сетка из n и более четырёхугольников (с шагом ×2^(1/4)): вершина — (угол x, угол y, номер вокселя); лишние
## шейдер схлопывает. AABB сетки не нужен — у экземпляров custom_aabb (по клеткам вокселей).
static func quad_mesh(n: int) -> ArrayMesh:
	var cap := 64
	while cap < n:
		cap = int(ceil(cap * 1.1892))
	_qm_mutex.lock()
	var hit = _quad_meshes.get(cap)
	_qm_mutex.unlock()
	if hit != null:
		return hit
	var v := PackedVector3Array()
	v.resize(cap * 4)
	var idx := PackedInt32Array()
	idx.resize(cap * 6)
	for i in cap:
		var f := float(i)
		v[i * 4] = Vector3(0.0, 0.0, f)
		v[i * 4 + 1] = Vector3(1.0, 0.0, f)
		v[i * 4 + 2] = Vector3(1.0, 1.0, f)
		v[i * 4 + 3] = Vector3(0.0, 1.0, f)
		idx[i * 6] = i * 4
		idx[i * 6 + 1] = i * 4 + 2
		idx[i * 6 + 2] = i * 4 + 1
		idx[i * 6 + 3] = i * 4
		idx[i * 6 + 4] = i * 4 + 3
		idx[i * 6 + 5] = i * 4 + 2
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	m.set_meta(&"quads", cap)
	_qm_mutex.lock()
	_quad_meshes[cap] = m
	_qm_mutex.unlock()
	return m


## Уровень для дерева высотой h_px пикселей на экране: самый подробный, чей воксель (cell / H · h_px) не мельче
## voxel_px; H — высота дерева в осях вокселей (м). levels — build()["levels"] или vox["levels"].
static func level_for(levels: Array, H: float, h_px: float, voxel_px := VOXEL_PX) -> int:
	for i in levels.size():
		var px := float(levels[i]["cell"]) / maxf(0.01, H) * h_px
		if px >= voxel_px * 0.999:
			return i
	return levels.size() - 1


## Первый уровень вокселей для пачек: самый подробный, у которого четырёхугольников не больше tris × k (треугольников
## LOD 2 сетки); −1 — нет такого.
static func first_level(levels: Array, tris: int, k := 1.0) -> int:
	for i in levels.size():
		if int(levels[i]["count"]) > 0 and int(levels[i]["count"]) <= tris * k and levels[i].get("material") != null:
			return i
	return -1


## Экземпляр одного дерева вокселями (проверки, снимки): MultiMeshInstance3D с одним экземпляром уровня li.
static func instance(built: Dictionary, li: int, xf := Transform3D.IDENTITY) -> MultiMeshInstance3D:
	var L: Dictionary = built["levels"][li]
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = L["mesh"]
	mm.instance_count = 1
	mm.set_instance_transform(0, xf)
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.material_override = L["material"]
	mi.custom_aabb = xf * (built["aabb"] as AABB)
	return mi
