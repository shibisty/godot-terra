@tool
class_name TerraFloraZone
extends TerraPlantZone
## VP8: зона травы ковром по правилам флоры (TerraFloraRules, ярус herb) — для TerraGrass вместо окраски: весь мир,
## есть ли растение и какой вид — по поясу точки (и водоёмам: пруды), а не по окраске и долям состава. Узел создаёт
## TerraGrass сам (в дерево сцены не входит). Состав (data.species) — все виды правил по их номерам (древесные — с долей
## 0: групп у них нет), шаг — ярус herb, варианты — variants.herbs пресета.

var rules: TerraFloraRules


static func make(r: TerraFloraRules) -> TerraFloraZone:
	var z := TerraFloraZone.new()
	z.name = "Flora"
	z.rules = r
	var sp := []
	for s in r.species:
		sp.append({"id": s["id"], "p": 1.0 if s["form"] == "herb" else 0.0})
	z.data = {"name": "Флора: " + r.name, "species": sp, "min_dist": r.steps[TerraFloraRules.HERB],
		"max_dist": r.steps[TerraFloraRules.HERB] * 2.0, "carpet": true, "age": r.herb_age, "vitality": r.herb_vitality,
		"variants": r.herb_variants, "seed": r.layer_seeds[TerraFloraRules.HERB], "rules": r.signature()}
	return z


func is_empty() -> bool:
	return rules == null


## Весь мир (оси леса).
func bounds_local() -> Rect2:
	return Rect2(-1.0e6, -1.0e6, 2.0e6, 2.0e6)


func bounds_forest() -> Rect2:
	return bounds_local()


func bounds_frame() -> Rect2:
	return bounds_local()


## Есть ли растение — решают правила в точке (TerraGrass); окраски нет.
func covers(_fx: float, _fz: float) -> bool:
	return rules != null


func covered_local(_lx: float, _lz: float) -> bool:
	return rules != null


func update_overlay() -> void:
	pass
