@tool
class_name TerraWater
extends RefCounted
## Один запрос воды для всех (физика, камера под водой, растения, звук): что за вода в точке и какова там среда.
## Перенесено из старой Terra (ветка old, runtime/terra_water.gd) в объёме океана; озёра, реки и лужи вернутся своим
## этапом и ответят через тот же query().
##
## Вода - среда, как воздух на суше: материалов она не потребляет и не меняет, у неё свои пресеты
## (data/water/presets.json). medium_at(pos) говорит, в какой среде точка, - воздух или вода - и даёт её плотность,
## температуру, видимость и течение.

## Плотность воздуха у поверхности, кг/м³ (стандартная атмосфера, 15 °C).
const AIR_DENSITY := 1.225

static var _looks := {}


## Пустой ответ (воды нет).
static func dry() -> Dictionary:
	return {"level": -INF, "depth": 0.0, "flow": Vector3.ZERO, "kind": "none", "preset": "", "body": null}


## Вода в точке pos (координаты сцены; y не важен): {level - спокойный уровень, depth - глубина места, flow (м/с),
## kind (ocean / none), preset, body}. Без воды - kind "none". Высота волны - TerraOcean.get_height.
static func query(pos: Vector3) -> Dictionary:
	var o := TerraOcean.current()
	if o == null or not o.draw_sea:
		return dry()
	var d := o.depth_at(pos.x, pos.z)
	if d <= 0.0:
		return dry()
	return {"level": o.sea_level, "depth": d, "flow": Vector3.ZERO, "kind": "ocean", "preset": o.water_preset, "body": o}


## Уровень воды в точке (-INF - воды нет).
static func level_at(pos: Vector3) -> float:
	return float(query(pos)["level"])


## Среда в точке pos (координаты сцены, y важен): {kind: "air" / "water", depth - под поверхностью с волной, м (в воздухе
## 0), density, кг/м³, temp, °C (NAN - неизвестна), visibility, м (INF - вода не ограничивает), flow, м/с, body}.
## Течения у моря пока нет (flow = 0). Воздух: температура - от погоды, если она есть в сцене.
static func medium_at(pos: Vector3) -> Dictionary:
	var q := query(pos)
	if str(q["kind"]) != "none":
		var o: TerraOcean = q["body"]
		var under := o.get_height(pos.x, pos.z) - pos.y
		if under > 0.0 and not o.dry_at(pos):
			return {"kind": "water", "depth": under, "density": o.water_density(), "temp": o.water_temp(),
				"visibility": o.water_visibility(), "flow": q["flow"], "body": o}
	var t := NAN
	var tree := Engine.get_main_loop() as SceneTree
	var w := tree.get_first_node_in_group(&"terra_weather") if tree != null else null
	if w != null and w.get("state") is Dictionary:
		t = float((w.get("state") as Dictionary).get("temp", NAN))
	return {"kind": "air", "depth": 0.0, "density": AIR_DENSITY, "temp": t, "visibility": INF, "flow": Vector3.ZERO,
		"body": null}


## Вид воды пресета (как TerraOcean.water_look - цвета, поглощение, рассеяние, взвесь): кэш по id.
static func look_full(preset: String) -> Dictionary:
	if _looks.has(preset):
		return _looks[preset]
	var o := TerraOcean.new()
	o.set_water_preset(preset)
	var w := o.water_look()
	o.free()
	_looks[preset] = w
	return w


## WT11: забыть вид пресета из кэша (свой пресет пересохранён / удалён).
static func forget_look(preset: String) -> void:
	_looks.erase(preset)
