@tool
class_name TerraDetailLayer
extends Resource
## TS6c: слой деталей поверх поверхностей рельефа — листья, хвоя, шишки, камни, мусор (рецепт лаборатории с
## "detail": true или конструктор деталей из своих картинок). Детали — объекты со своим объёмом (нормаль, AO,
## высота), лежат поверх земли: у каждого объекта своё случайное число, и при плотности d видны объекты с числом
## < d — целиком, без «градиента» земли. Плотность: в поверхностях-источниках (лесная подстилка …) — density, за их
## краем ослабевает на reach м (листья лежат на грязи у опушки, ближе к чаще — больше), везде — base_density;
## рваная (пятна patch_scale), не на крутых склонах.

@export var name := "Листья"
## Рецепт деталей (presets/materials.json, "detail": true).
@export var material_id := "detail_leaves"
## Поверхности-источники (номера в библиотеке поверхностей).
@export var source_surfaces := PackedInt32Array()
@export_range(0.0, 1.0, 0.01) var density := 0.9
## На сколько метров за край источника разносит детали.
@export_range(0.0, 30.0, 0.1) var reach_m := 4.0
## Плотность везде (редкие листья по всей карте).
@export_range(0.0, 1.0, 0.01) var base_density := 0.0
@export_range(0.5, 60.0, 0.5) var patch_scale := 6.0
@export_range(0.0, 1.0, 0.01) var patchiness := 0.6
## Не класть на склоны круче, градусы.
@export_range(0.0, 90.0, 1.0) var max_slope_deg := 40.0


func mask() -> int:
	var m := 0
	for i in source_surfaces:
		if i >= 0 and i < 31:
			m |= 1 << i
	return m
