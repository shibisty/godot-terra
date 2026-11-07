@tool
@icon("res://addons/terra/icon_terrain.svg")
class_name TerraZoneSet
extends Resource
## TS6a: набор зон и слоёв — правила, по которым рельеф сам получает поверхности (без ручной покраски).
## Поля признаков (TS5) → баллы зон → «мин. пятно» (размытие баллов), «рваность» (шум к баллам), «извилистость»
## (искажение координат, где зоны читают поля), «резкость» (softmax) → веса зон → колонка слоёв каждой зоны →
## поверхности → control map правил («авто» в краске = правила). Считает terracore (compute_zones), TerraZones
## держит результат по тайлам уровня `level` и грубее (до level + extra_levels — для дали).

const F := {"slope": 0, "aspect": 1, "curv": 2, "curv_profile": 3, "curv_plan": 4, "flow": 5, "twi": 6,
	"depression": 7, "dist_water": 8, "insolation": 9, "temperature": 10, "lake_level": 11, "height": 12,
	"above_water": 13, "sediment": 14}

@export var layers: Array[TerraLayer] = []
@export var zones: Array[TerraZone] = []
@export_group("Переходы")
## Резкость границ зон: 1 — широкий плавный переход, 10 — почти резкая граница.
@export_range(0.2, 20.0, 0.05) var sharpness := 3.0
## Рваность края (шум к баллам зон).
@export_range(0.0, 4.0, 0.01) var ragged := 0.8
@export_range(2.0, 2000.0, 1.0, "or_greater") var ragged_scale := 90.0
## Извилистость: амплитуда искажения координат, м (граница «гуляет» по низкочастотному шуму).
@export_range(0.0, 400.0, 0.5) var sinuosity := 30.0
@export_range(10.0, 5000.0, 1.0, "or_greater") var sinuosity_scale := 250.0
## Минимальное пятно, м: пятна зон мельче сглаживаются (размытие баллов).
@export_range(0.0, 400.0, 0.5) var min_patch := 16.0
@export_group("Расчёт")
## Уровень, на котором считаются зоны (шаг поля = шаг уровня).
@export_range(0, 8) var level := 1
## Сколько уровней грубее считать для дали.
@export_range(0, 8) var extra_levels := 4
@export var seed := 1
## Влажность почвы по TWI: от / до (0 → 1); и глубина низины, при которой мокро.
@export var wet_twi_from := 9.0
@export var wet_twi_to := 15.0
@export var wet_depression := 0.5


static func default_set() -> TerraZoneSet:
	var s := TerraZoneSet.new()
	var sl: int = F["slope"]
	var tw: int = F["twi"]
	var tp: int = F["temperature"]
	var aw: int = F["above_water"]
	var ins: int = F["insolation"]
	var dw: int = F["dist_water"]
	# слои снизу вверх (наносы — поверх почвы: пляж, аллювий); поверхности — встроенной библиотеки (0 земля, 1 грязь, 2 подстилка, 3 трава, 4 скала,
	# 5 галька, 6 песок пляжа, 7 песок пустыни, 8 снег)
	s.layers = [
		TerraLayer.make("Коренная порода", 4, 100.0, 0.1, 0.0, 50.0, []),
		TerraLayer.make("Осыпь", 5, 0.6, 0.2, 0.7, 12.0, [TerraFieldCurve.make(sl, 22.0, 30.0, 45.0, 58.0)], 0.0, 0.3, -1.0),
		TerraLayer.make("Почва", 0, 1.2, 0.2, 0.5, 40.0, [TerraFieldCurve.below(sl, 20.0, 38.0)], 0.0, 1.0, 1.0),
		TerraLayer.make("Аллювий", 5, 0.0, 0.3, 0.4, 15.0, [TerraFieldCurve.below(sl, 25.0, 40.0)], 1.0, 0.0),
		TerraLayer.make("Наносы", 6, 1.0, 0.25, 0.5, 25.0, [TerraFieldCurve.below(aw, 2.0, 5.0), TerraFieldCurve.below(sl, 8.0, 16.0)]),
		TerraLayer.make("Покров", 3, 0.15, 0.06, 0.4, 8.0, [TerraFieldCurve.below(sl, 26.0, 40.0), TerraFieldCurve.above(tp, -3.0, 1.0),
			TerraFieldCurve.above(aw, 0.3, 1.5)], -0.1, 2.0, 1.0),
		TerraLayer.make("Снег", 8, 0.5, 0.1, 0.3, 30.0, [TerraFieldCurve.below(tp, 0.0, 3.0), TerraFieldCurve.below(sl, 35.0, 50.0)]),
	]
	s.zones = [
		TerraZone.make("Луг", Color(0.62, 0.80, 0.35), 0.0,
			[TerraFieldCurve.below(sl, 15.0, 30.0), TerraFieldCurve.make(tw, 5.0, 7.0, 11.0, 13.0, 0.5), TerraFieldCurve.above(ins, 0.3, 0.45, 0.3)],
			[1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0], [-1, -1, -1, -1, -1, 3, -1]),
		TerraZone.make("Лес", Color(0.15, 0.42, 0.16), -0.2,
			[TerraFieldCurve.below(sl, 25.0, 40.0), TerraFieldCurve.make(tw, 4.0, 6.0, 12.0, 14.0), TerraFieldCurve.above(tp, 0.0, 4.0), TerraFieldCurve.above(aw, 1.0, 3.0),
				TerraFieldCurve.below(ins, 0.5, 0.65, 0.3)],
			[1.0, 1.0, 1.0, 1.0, 1.0, 1.5, 1.0], [-1, -1, -1, -1, -1, 2, -1]),
		TerraZone.make("Болото", Color(0.45, 0.42, 0.20), 0.0,
			[TerraFieldCurve.above(tw, 11.0, 13.5, 1.5), TerraFieldCurve.below(sl, 3.0, 8.0)],
			[1.0, 1.0, 1.0, 1.0, 0.0, 2.0, 1.0], [-1, -1, 1, -1, -1, 1, -1]),
		TerraZone.make("Скалы и осыпи", Color(0.55, 0.55, 0.55), 0.0,
			[TerraFieldCurve.above(sl, 28.0, 38.0)],
			[1.0, 1.4, 0.2, 1.0, 0.0, 0.0, 0.6], []),
		TerraZone.make("Высокогорье", Color(0.75, 0.70, 0.55), 0.0,
			[TerraFieldCurve.below(tp, 4.0, 7.0), TerraFieldCurve.below(sl, 30.0, 40.0)],
			[1.0, 1.5, 0.5, 1.0, 0.0, 0.5, 1.0], [-1, -1, -1, -1, -1, 3, -1]),
		TerraZone.make("Берег", Color(0.90, 0.82, 0.55), 0.5,
			[TerraFieldCurve.make(aw, -4.0, -2.0, 2.5, 5.0), TerraFieldCurve.below(dw, 30.0, 80.0, 0.5)],
			[1.0, 1.0, 0.3, 1.0, 1.5, 0.0, 1.0], []),
		TerraZone.make("Дно водоёма", Color(0.25, 0.35, 0.55), 1.5,
			[TerraFieldCurve.below(aw, -3.0, -1.0)],
			[1.0, 0.0, 0.5, 1.0, 1.5, 0.0, 0.0], [-1, -1, -1, -1, 1, -1, -1]),
		TerraZone.make("Сухой склон", Color(0.80, 0.66, 0.30), -0.3,
			[TerraFieldCurve.above(ins, 0.5, 0.6), TerraFieldCurve.below(tw, 5.5, 7.0), TerraFieldCurve.below(sl, 30.0, 40.0)],
			[1.0, 1.0, 0.8, 1.0, 1.0, 0.5, 1.0], [-1, -1, -1, -1, -1, 3, -1]),
	]
	return s


func names() -> PackedStringArray:
	var out := PackedStringArray()
	for z in zones:
		out.append(z.name if z != null else "—")
	return out


## Индекс зоны (как в pack: без пустых) по id или имени; −1 — нет.
func index_of(key: String) -> int:
	var i := 0
	for z in zones:
		if z == null:
			continue
		if key != "" and (z.id == key or z.name == key):
			return i if i < 32 else -1
		i += 1
	return -1


## Плоский массив для terracore (формат — zones.cpp ZoneParams::parse). areas — области-маски (TerraArea.rule_dict).
func pack(spacing: float, water_level: float, areas: Array = []) -> PackedFloat64Array:
	var a := PackedFloat64Array()
	var L := 0
	for l in layers:
		if l != null:
			L += 1
	var Z := 0
	for z in zones:
		if z != null:
			Z += 1
	a.append_array([4, mini(Z, 32), maxi(L, 1), sharpness, ragged, ragged_scale, sinuosity, sinuosity_scale, min_patch,
		spacing, seed, water_level, wet_twi_from, wet_twi_to, wet_depression, 0])
	if L == 0:
		a.append_array([4, 100.0, 0.1, 0.0, 50.0, 0.0, 0.0, 0.0, 0])
	for l in layers:
		if l == null:
			continue
		a.append_array([l.surface, l.thickness, l.cover_at, l.noise, l.noise_scale, l.deposit_k, l.erode_k, l.rock_k])
		_pack_curves(a, l.curves)
	var zi := 0
	for z in zones:
		if z == null or zi >= 32:
			continue
		zi += 1
		a.append_array([1.0 if z.enabled else 0.0, z.bias])
		_pack_curves(a, z.curves)
		for li in maxi(L, 1):
			a.append(z.layer_scale[li] if li < z.layer_scale.size() else 1.0)
			a.append(z.layer_surface[li] if li < z.layer_surface.size() else -1)
	pack_areas(a, areas)
	return a


static func pack_areas(a: PackedFloat64Array, areas: Array) -> void:
	a.append(areas.size())
	for d in areas:
		var poly: PackedFloat64Array = d.get("poly", PackedFloat64Array())
		a.append_array([d.get("kind", 0), d.get("zone", -1), d.get("strength", 1.0), d.get("feather", 0.0),
			d.get("value", 1.0), 1.0 if d.get("exclusive", false) else 0.0, poly.size() / 2])
		a.append_array(poly)


func _pack_curves(a: PackedFloat64Array, cs: Array[TerraFieldCurve]) -> void:
	var cnt := 0
	for c in cs:
		if c != null:
			cnt += 1
	a.append(cnt)
	for c in cs:
		if c != null:
			c.pack(a)


## Цвета зон для отладочной раскраски (PackedColorArray по зонам, без null).
func colors() -> PackedColorArray:
	var out := PackedColorArray()
	for z in zones:
		if z != null:
			out.append(z.color)
	return out


## Микрорельеф по зонам (индекс — как в info compute_zones; выключенная зона — пусто).
func micro_recipes() -> Array:
	var out := []
	for z in zones:
		out.append((z.relief.get("micro", []) as Array).duplicate(true) if z != null and z.enabled else [])
	return out


## Размываемость зон (× K гор по стоку), по индексу.
func erode_k_list() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for z in zones:
		out.append(float(z.relief.get("erode_k", 1.0)) if z != null else 1.0)
	return out

