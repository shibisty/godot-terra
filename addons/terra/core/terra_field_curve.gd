@tool
class_name TerraFieldCurve
extends Resource
## TS6a: кривая отклика на поле признака — трапеция: 0 до «от 0», рост до 1 к «от 1», 1 до «до 1», спад до 0 к
## «до 0». Нижняя сторона выключена, если «от 1» ≤ «от 0»; верхняя — если «до 0» ≤ «до 1». Вес — сила кривой
## (для зоны — множитель её ln в балле, для слоя — степень).

const FIELD_NAMES := ["Уклон, °", "Экспозиция, °", "Кривизна ∇²h", "Кривизна профильная", "Кривизна плановая",
	"Водосбор, м²/м", "Влажность TWI", "Глубина низины, м", "До воды, м", "Инсоляция 0..1", "Температура, °C",
	"Уровень воды во впадине, м", "Высота, м", "Над уровнем воды, м", "Наносы / размыв, м"]

@export_enum("Уклон (°)", "Экспозиция (°)", "Кривизна ∇²h", "Кривизна профильная", "Кривизна плановая",
	"Водосбор (м²/м)", "Влажность TWI", "Глубина низины (м)", "До воды (м)", "Инсоляция 0..1", "Температура (°C)",
	"Уровень воды во впадине (м)", "Высота (м)", "Над уровнем воды (м)", "Наносы / размыв (м)") var field := 0
## Снизу: ниже — 0.
@export var from_0 := 0.0
## Снизу: выше — 1 (≤ from_0 — снизу без ограничения).
@export var from_1 := 0.0
## Сверху: до — 1.
@export var to_1 := 0.0
## Сверху: выше — 0 (≤ to_1 — сверху без ограничения).
@export var to_0 := 0.0
@export_range(0.0, 4.0, 0.01) var weight := 1.0


static func make(p_field: int, f0: float, f1: float, t1: float, t0: float, w := 1.0) -> TerraFieldCurve:
	var c := TerraFieldCurve.new()
	c.field = p_field
	c.from_0 = f0
	c.from_1 = f1
	c.to_1 = t1
	c.to_0 = t0
	c.weight = w
	return c


## Только нижняя сторона: 0 до a, 1 от b.
static func above(p_field: int, a: float, b: float, w := 1.0) -> TerraFieldCurve:
	return make(p_field, a, b, 0.0, 0.0, w)


## Только верхняя сторона: 1 до a, 0 от b.
static func below(p_field: int, a: float, b: float, w := 1.0) -> TerraFieldCurve:
	return make(p_field, 0.0, 0.0, a, b, w)


func eval(v: float) -> float:
	var up := 1.0
	var dn := 1.0
	if from_1 > from_0:
		up = smoothstep(from_0, from_1, v)
	if to_0 > to_1:
		dn = 1.0 - smoothstep(to_1, to_0, v)
	return up * dn


func pack(out: PackedFloat64Array) -> void:
	out.append_array([field, from_0, from_1, to_1, to_0, weight])
