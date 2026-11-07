@tool
class_name TerraZone
extends Resource
## TS6a: зона (лес, луг, болото, скалы, берег …). Балл = смещение + Σ вес·ln(кривая(поле)); веса зон в точке —
## softmax баллов с резкостью набора (TerraZoneSet). Зона задаёт множители толщин слоёв и может заменить их
## поверхности (лес — покров «подстилка», болото — «грязь»).

@export var name := "Зона"
## TS6b: id зоны в ландшафте и id пресета (zones.json), от которого она сделана.
@export var id := ""
@export var preset_id := ""
@export var color := Color(0.5, 0.7, 0.3)
@export var enabled := true
## Смещение балла: больше — зона «сильнее» при прочих равных.
@export_range(-5.0, 5.0, 0.01) var bias := 0.0
@export var curves: Array[TerraFieldCurve] = []
## Множитель толщины по слоям (индекс — слой набора; нет — 1).
@export var layer_scale: Array[float] = []
## Своя поверхность по слоям (−1 — как у слоя).
@export var layer_surface: Array[int] = []
## Рельеф зоны (claude/landforms_plan.md п. 3): erode_k — размываемость (× K гор по стоку), talus — угол откоса,
## micro — микрорельеф до метра (список генераторов terracore micro.h: op, r, h, density, slope, step, …).
@export var relief := {}


static func make(p_name: String, p_color: Color, p_bias: float, p_curves: Array[TerraFieldCurve],
		p_scale: Array[float] = [], p_surface: Array[int] = []) -> TerraZone:
	var z := TerraZone.new()
	z.name = p_name
	z.resource_name = p_name
	z.color = p_color
	z.bias = p_bias
	z.curves = p_curves
	z.layer_scale = p_scale
	z.layer_surface = p_surface
	return z
