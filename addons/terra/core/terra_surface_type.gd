@tool
@icon("res://addons/terra/icon_terrain.svg")
class_name TerraSurfaceType
extends Resource
## TS6: тип поверхности рельефа (земля, грязь, подстилка, трава, скала, галька, песок, снег …).
## Текстуры — свои (albedo: RGB цвет + A высота для смешивания; normal: обычная карта нормалей OpenGL) или,
## если не заданы, процедурные бесшовные из terracore (рецепт procedural). Параметры материала — для шейдера.

enum Procedural { NONE = -1, SOIL, MUD, LITTER, GRASS, ROCK, GRAVEL, BEACH_SAND, DESERT_SAND, SNOW }

@export var name := "Поверхность"
## TS6b: id пресета (surfaces.json), из которого сделана поверхность; "" — своя.
@export var preset_id := ""
@export var procedural: Procedural = Procedural.SOIL
@export var seed := 1
## TS6c: материал из «Лаборатории материалов» (id рецепта, presets/materials.json или res://presets) — 16 тайлов
## Ванга без стыков и повтора вместо текстуры; масштаб — размер тайла рецепта. "" — нет.
@export var material_id := ""
## Своя текстура цвета (RGB, sRGB) — вместо процедурной; A — высота (нет альфы — высота из яркости).
@export var albedo_texture: Texture2D
## Своя карта нормалей (OpenGL, Y вверх).
@export var normal_texture: Texture2D
## Размер повтора текстуры, м.
@export_range(0.25, 64.0, 0.05, "or_greater") var scale_m := 3.0
## TS6b: сдвиг оттенка (°), насыщенность и яркость процедурной текстуры (один рецепт — много поверхностей:
## суглинок → чернозём, трава → осенняя тундра, скала → гранит / известняк).
@export_range(-180.0, 180.0, 1.0) var hue_shift := 0.0
@export_range(0.0, 3.0, 0.01) var saturation := 1.0
@export_range(0.0, 3.0, 0.01) var value := 1.0
## Множитель цвета текстуры.
@export var tint := Color.WHITE
## Цвет без текстур (нет terracore и своих текстур).
@export var color := Color(0.5, 0.5, 0.5)
@export_range(0.0, 3.0, 0.01) var normal_strength := 1.0
@export_range(0.0, 2.0, 0.01) var roughness_mul := 1.0
## Резкость смешивания по высоте (0 — плавно по доле, больше — камни «торчат» из песка).
@export_range(0.0, 4.0, 0.01) var height_contrast := 1.0
## Пористость 0..1: насколько темнеет и как блестит мокрой (песок, земля — пористые; скала, снег — нет).
@export_range(0.0, 1.0, 0.01) var porosity := 0.5
## Сила крупной вариации цвета (пятна на десятки метров).
@export_range(0.0, 1.0, 0.01) var macro_variation := 0.3
## TS6c: ширина перехода к соседней поверхности, м (−1 — по виду: скала 0.1, гравий 0.3, земля / грязь / песок 0.8,
## трава / снег 1.5, подстилка 3; у материала лаборатории — "transition" рецепта). Пара берёт: резкость — по узкой
## (камень режет сразу), рваность на метры — по широкой (лес ↔ грязь).
@export_range(-1.0, 20.0, 0.05) var transition_m := -1.0
## TS6c: брать материал лаборатории по пресету поверхности (surfaces.json "material"), если свой не выбран.
@export var use_preset_material := true
## TS11: насколько эта поверхность зарастает и наползает на дороги (трава, мох — 1, земля 0.5, песок, камень —
## почти 0); −1 — по пресету ("vegetation") или по виду.
@export_range(-1.0, 1.0, 0.01) var vegetation := -1.0

const _VEG_BY_KIND := {0: 0.5, 1: 0.35, 2: 0.85, 3: 1.0, 4: 0.08, 5: 0.25, 6: 0.15, 7: 0.05, 8: 0.0}


func vegetation_k() -> float:
	if vegetation >= 0.0:
		return vegetation
	if preset_id != "":
		var d := TerraPresets.shared().resolved("surfaces", preset_id)
		if d.has("vegetation"):
			return clampf(float(d["vegetation"]), 0.0, 1.0)
	return float(_VEG_BY_KIND.get(int(procedural), 0.4))


## Материал лаборатории, который реально идёт на рельеф: свой material_id, иначе — пресета поверхности.
func lab_material() -> String:
	if material_id != "":
		return material_id
	if use_preset_material and preset_id != "":
		return str(TerraPresets.shared().resolved("surfaces", preset_id).get("material", ""))
	return ""


func transition() -> float:
	if transition_m >= 0.0:
		return transition_m
	if lab_material() != "":
		var rec := TerraMaterialLab.recipe(lab_material())
		if rec.has("transition"):
			return float(rec["transition"])
	match procedural:
		Procedural.ROCK:
			return 0.1
		Procedural.GRAVEL:
			return 0.3
		Procedural.GRASS, Procedural.SNOW:
			return 1.5
		Procedural.LITTER:
			return 3.0
	return 0.8


func _validate_property(p: Dictionary) -> void:
	if p["name"] == "material_id" and Engine.is_editor_hint():
		var ids := PackedStringArray([""])
		for it in TerraPresets.shared().material_list():
			ids.append(it[0])
		p["hint"] = PROPERTY_HINT_ENUM_SUGGESTION
		p["hint_string"] = ",".join(ids)


static func make(p_name: String, kind: int, p_scale: float, p_color: Color, p_porosity: float,
		p_hc := 1.0, p_ns := 1.0) -> TerraSurfaceType:
	var s := TerraSurfaceType.new()
	s.name = p_name
	s.procedural = kind
	s.scale_m = p_scale
	s.color = p_color
	s.porosity = p_porosity
	s.height_contrast = p_hc
	s.normal_strength = p_ns
	s.resource_name = p_name
	return s
