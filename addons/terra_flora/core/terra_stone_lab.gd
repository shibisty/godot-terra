@tool
class_name TerraStoneLab
extends RefCounted
## Камень по породе (presets/stones.json), зерну и размеру: форма — генератор C++ (TerraFlora.rock_generate), поверхность —
## проект материала из редактора. Поры и сколы крупнее двух ячеек сетки — геометрия, мельче — материал.
## Перенесено из старой Terra (TerraRockLab).

const STONES := "res://addons/terra_flora/presets/stones.json"
const SHADER := preload("res://addons/terra_flora/shaders/flora_stone.gdshader")
const LOD_RES := [120, 60, 28]          ## ячеек сетки по диаметру

static var _presets := {}
static var _mutex := Mutex.new()


static func presets() -> Dictionary:
	_mutex.lock()
	if _presets.is_empty():
		_presets = TerraFloraPresets.load_file(STONES)
	_mutex.unlock()
	return _presets


static func spec(id: String) -> Dictionary:
	return TerraFloraPresets.resolved(presets(), id)


## Форма камня радиусом size м: {pos, nrm, col, idx, bmin, bmax, ms, …}; пусто — нет библиотеки или породы. Любой поток.
static func generate_raw(sp: Dictionary, seed: int, size: float, lod := 0) -> Dictionary:
	var core := TerraFloraLab.native()
	if core == null or sp.is_empty():
		return {}
	var q: Dictionary = (sp.get("gen", {}) as Dictionary).duplicate(true)
	q["seed"] = seed
	q["size"] = size
	q["res"] = float(LOD_RES[clampi(lod, 0, LOD_RES.size() - 1)])
	var r: Dictionary = core.call("rock_generate", q)
	return r if not (r["idx"] as PackedInt32Array).is_empty() else {}


static func build_mesh(raw: Dictionary, mat: Material) -> ArrayMesh:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = raw["pos"]
	arr[Mesh.ARRAY_NORMAL] = raw["nrm"]
	arr[Mesh.ARRAY_COLOR] = raw["col"]
	arr[Mesh.ARRAY_INDEX] = raw["idx"]
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	m.surface_set_material(0, mat)
	return m


## Материал камня. over: moss, oxide (меньше нуля — как у породы), material (проект вместо породного).
static func material(sp: Dictionary, seed: int, over := {}) -> ShaderMaterial:
	var look: Dictionary = sp.get("look", {})
	var m := ShaderMaterial.new()
	m.shader = SHADER
	m.set_shader_parameter("prop_tile", TerraFloraMaterials._tile(sp.get("tile", 0.5)))
	for k: String in ["oxide", "moss", "chips", "pore_dark"]:
		var v := float(over.get(k, -1.0))
		m.set_shader_parameter(k, v if v >= 0.0 else float(look.get(k, 0.0)))
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([seed, "terra stone"])
	m.set_shader_parameter("stone_offset", Vector3(rng.randf(), rng.randf(), rng.randf()) * 7.0)
	var t := rng.randf_range(0.88, 1.1)
	var warm := rng.randf_range(-0.05, 0.05)
	m.set_shader_parameter("stone_tone", Vector3(t * (1.0 + warm), t, t * (1.0 - warm)))
	m.set_shader_parameter("plain_color", TerraFloraLab._c(look.get("color", "#8a8580")))
	TerraFloraMaterials._follow(m, TerraFloraMaterials._project(over.get("material"), sp.get("material"), "Granite"), {"": look.get("color", "")})
	TerraFloraHub.shared().bind(m)
	return m
