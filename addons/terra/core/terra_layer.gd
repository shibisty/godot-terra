@tool
class_name TerraLayer
extends Resource
## TS6a: слой стопки (снизу вверх: порода → осыпь → наносы → почва → покров → снег). Толщина = базовая × множитель
## зоны × Π кривых (поля в точке) × (1 + шум). Слой виден, если толщина > 0: закрывает нижний полностью при
## толщине «покрывает с»; нижний слой стопки (порода) — всегда.

@export var name := "Слой"
## TS6b: id слоя в стопке ландшафта (rock, scree, soil, alluvium, sediment, cover, snow) — зоны ссылаются по нему.
@export var id := ""
## id поверхности (TerraSurfaceLibrary); зона может заменить.
@export var surface := 0
@export_range(0.0, 50.0, 0.01, "or_greater") var thickness := 1.0
## Толщина, м, при которой слой закрывает нижний полностью (меньше — просвечивает).
@export_range(0.001, 5.0, 0.001, "or_greater") var cover_at := 0.1
@export_range(0.0, 2.0, 0.01) var noise := 0.3
@export_range(1.0, 1000.0, 0.5, "or_greater") var noise_scale := 20.0
## TS4: + к толщине, м на метр наносов эрозии (аллювий в руслах, конусы выноса).
@export_range(-5.0, 5.0, 0.01) var deposit_k := 0.0
## TS4: − от толщины, м на метр размыва (почва и покров смыты — в промоинах порода / осыпь).
@export_range(-5.0, 5.0, 0.01) var erode_k := 0.0
## TS6b: отклик на подсказку кисти «каменистость» r (−1..1): толщина × (1 − rock_k·r); почва и покров — 1
## (каменистее — тоньше), осыпь — −1 (каменистее — толще).
@export_range(-3.0, 3.0, 0.01) var rock_k := 0.0
@export var curves: Array[TerraFieldCurve] = []


static func make(p_name: String, p_surface: int, p_thickness: float, p_cover: float, p_noise: float,
		p_noise_scale: float, p_curves: Array[TerraFieldCurve], p_deposit := 0.0, p_erode := 0.0, p_rock := 0.0) -> TerraLayer:
	var l := TerraLayer.new()
	l.name = p_name
	l.resource_name = p_name
	l.surface = p_surface
	l.thickness = p_thickness
	l.cover_at = p_cover
	l.noise = p_noise
	l.noise_scale = p_noise_scale
	l.curves = p_curves
	l.deposit_k = p_deposit
	l.erode_k = p_erode
	l.rock_k = p_rock
	return l
