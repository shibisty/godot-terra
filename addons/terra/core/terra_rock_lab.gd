@tool
class_name TerraRockLab
extends RefCounted
## RK1: «Лаборатория камней» — камень по породе (presets/rocks.json), зерну и размеру. Одна формула на все размеры:
## размер (радиус, м) задаётся при вызове, поры и комки — в метрах (terracore rock_generate), всё, что мельче двух
## ячеек сетки, остаётся материалу (рецепт породы в materials.json, трипланар-шейдер terra_rock.gdshader).
## Идеи: SeedRock (MIT, reed-soul) — поле строится один раз, сетка на любом LOD; gl-rock (MIT, Erkaman) — срезы плоскостями.

const SHADER := preload("res://addons/terra/shaders/terra_rock.gdshader")
const LOD_RES := [140, 90, 56]          ## ячеек сетки по диаметру: LOD 0 / 1 / 2
const MATERIAL_RES := 512

static var _mat_cache := {}
static var _mutex := Mutex.new()


static func available() -> bool:
	var c := TerraNative.core()
	return c != null and c.has_method("rock_generate")


## [[id, имя, группа], …]
static func list() -> Array:
	return TerraPresets.shared().rock_list()


## Порода со всеми предками.
static func species(id: String) -> Dictionary:
	return TerraPresets.shared().resolved("rocks", id).duplicate(true)


## Параметры rock_generate: признаки породы + зерно + размер (радиус, м) + LOD.
static func params_of(id: String, seed: int, size: float, lod := 0) -> Dictionary:
	return params_from(species(id), seed, size, lod)


## То же по готовому описанию породы (правки в панели ещё не сохранены).
static func params_from(sp: Dictionary, seed: int, size: float, lod := 0) -> Dictionary:
	var q: Dictionary = (sp.get("gen", {}) as Dictionary).duplicate(true)
	q["seed"] = seed
	q["size"] = size
	q["res"] = float(LOD_RES[clampi(lod, 0, LOD_RES.size() - 1)])
	return q


## Камень: {"mesh": ArrayMesh (VERTEX, NORMAL, COLOR = глубина пор / скол / пятно / открытость), "aabb": AABB, "bottom": м,
## "stats": {...}}; пусто — нет terracore. Сетка вокруг центра, низ (bottom) — самая нижняя точка.
static func generate(id: String, seed: int, size: float, lod := 0) -> Dictionary:
	return generate_from(species(id), seed, size, lod)


static func generate_from(sp: Dictionary, seed: int, size: float, lod := 0) -> Dictionary:
	var core := TerraNative.core()
	if core == null or not core.has_method("rock_generate"):
		return {}
	var r: Dictionary = core.call("rock_generate", params_from(sp, seed, size, lod))
	var idx: PackedInt32Array = r["idx"]
	if idx.is_empty():
		return {}
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = r["pos"]
	arr[Mesh.ARRAY_NORMAL] = r["nrm"]
	arr[Mesh.ARRAY_COLOR] = r["col"]
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var lo: Vector3 = r["bmin"]
	var hi: Vector3 = r["bmax"]
	m.surface_set_material(0, material_from(sp, seed))
	return {"mesh": m, "aabb": AABB(lo, hi - lo), "bottom": lo.y, "stats": {"verts": (r["pos"] as PackedVector3Array).size(),
		"tris": idx.size() / 3, "ms": r["ms"], "cell": r["cell"], "pores_used": r["pores_used"], "pores_skipped": r["pores_skipped"]}}


## Материал породы: шейдер + тайл 0 рецепта (самостыкующийся); seed — энтропия экземпляра (смещение, поворот, оттенок).
static func material(id: String, seed := 0) -> ShaderMaterial:
	return material_from(species(id), seed)


static func material_from(sp: Dictionary, seed := 0) -> ShaderMaterial:
	var mid := str(sp.get("material", ""))
	_mutex.lock()
	var tx = _mat_cache.get(mid)
	_mutex.unlock()
	if tx == null:
		tx = TerraPlantLab.bark_textures(mid, MATERIAL_RES) if mid != "" else []
		_mutex.lock()
		_mat_cache[mid] = tx
		_mutex.unlock()
	var sm := ShaderMaterial.new()
	sm.shader = SHADER
	if tx is Array and (tx as Array).size() == 2:
		sm.set_shader_parameter("alb", tx[0])
		sm.set_shader_parameter("nrm", tx[1])
	var rec := TerraMaterialLab.recipe(mid)
	sm.set_shader_parameter("tile_m", float(rec.get("tile_m", 0.3)))
	sm.set_shader_parameter("seed", float(seed))
	var sh: Dictionary = sp.get("shader", {})
	for k in sh:
		var v = sh[k]
		if v is Array and (v as Array).size() == 3:
			v = Color(float(v[0]), float(v[1]), float(v[2]))
		sm.set_shader_parameter(str(k), v)
	return sm
