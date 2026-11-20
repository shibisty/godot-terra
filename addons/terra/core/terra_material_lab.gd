@tool
class_name TerraMaterialLab
extends RefCounted
## TS6c: «Лаборатория материалов» — рецепт (presets/materials.json, наследование) → 16 угловых тайлов Ванга
## (C++ material_bake: микрорельеф объектами, запекание каналов) → превью (освещённое, каналы, сетка тайлов) →
## атласы для рельефа (4×4 тайла с полями, PNG + высоты EXR + material.json).
##
## Каналы тайла: albedo RGBA8 (цвет + A высота 0..1 в height_range), normal RGBA8 (R = nx·½+½, G = nz·½+½ —
## нормаль «вверх» в осях мира XZ; B — AO; A — шероховатость), extra RGBA8 (R глубина воды 0..2 см, G блёстки,
## B полость, A металличность), height — float, м. Раскладка в мире: тайл ячейки (ix, iz) =
## material_tile_index(ix, iz, seed) (хеш цветов углов; тот же — в шейдере).

const OPS := ["noise", "scatter", "stamp", "cracks", "ripples", "grain", "smooth", "puddles", "crumble", "round",
	"sprites", "strata", "slabs", "volume", "flow", "creases"]
const OP_NAMES := {"noise": "Шум (бугры)", "scatter": "Рассыпка", "stamp": "Следы", "cracks": "Трещины",
	"ripples": "Рябь", "grain": "Зерно", "smooth": "Оплывание", "puddles": "Лужи", "crumble": "Рыхлая земля (комья)",
	"round": "Скругление углов", "sprites": "Свои детали (конструктор)",
	"strata": "Слои грунта (обрыв, овраг)", "slabs": "Плиты (бетон, швы)",
	"volume": "Объём: крошки, поры, нависания",
	"flow": "Сток: промоины, ручейки",
	"creases": "Складки и поры (кожа)"}

## Естественный порядок (рецепт "natural_order", по умолчанию да): слои применяются по этапам — основа и карты
## (общие параметры), крупные → средние → мелкие детали, шероховатость / гладкость, скругление части углов, следы
## и примятости, вода (сухость, мороз — TS6d), микроуровень. Этап слоя — "stage" или по виду и размеру.
const STAGES := ["", "Основа: цвет по высоте", "Мокрость и консистенция (плотно / мягко)", "Карта пятен цвета",
	"Крупные детали", "Средние детали", "Мелкие детали", "Шероховатость и гладкость", "Скругление части углов",
	"Следы и примятости", "Вода, сухость, мороз", "Микроуровень"]


static func stage_of(L: Dictionary) -> int:
	if L.has("stage"):
		return clampi(int(L["stage"]), 4, 10)
	var op := str(L.get("op", "noise"))
	match op:
		"grain":
			return 6
		"smooth":
			return 7
		"round":
			return 8
		"stamp", "sprites":
			return 9
		"puddles", "volume":
			return 10
		"flow":
			return 7       # промоины — по готовому рельефу и мелочи (вода заглаживает дно)
		"creases":
			return 5 if float(L.get("scale", 0.01)) >= 0.004 else 6
	var sc := float(L.get("scale", 0.05))
	if op == "cracks":
		sc *= 0.5
	return 4 if sc >= 0.07 else (5 if sc >= 0.015 else 6)


## Слои в естественном порядке (устойчиво: внутри этапа — как в рецепте).
static func ordered_layers(rec: Dictionary) -> Array:
	var layers: Array = rec.get("layers", [])
	if rec.get("natural_order", true) == false:
		return layers
	var idx := []
	for i in layers.size():
		idx.append([stage_of(layers[i]) if layers[i] is Dictionary else 99, i])
	idx.sort_custom(func(a, b): return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))
	var out := []
	for e in idx:
		out.append(layers[e[1]])
	return out
const SHAPES := ["bump", "pebble", "clod", "leaf", "needle", "twig", "grain", "boot", "hoof", "paw", "ridge", "chunk", "pit"]
const SHAPE_NAMES := {"pebble": "камешек", "clod": "ком", "leaf": "лист", "needle": "хвоинка", "twig": "веточка",
	"boot": "ботинок", "hoof": "копыто", "paw": "лапа",
	"grain": "зерно (песок, гравий)", "pit": "пора (пузырь)"}
const SCATTER_SHAPES := ["pebble", "clod", "leaf", "needle", "twig", "grain", "pit"]
const STAMP_SHAPES := ["boot", "hoof", "paw"]
const GUTTER := 8
const MODES := ["Освещено", "Цвет", "Высота", "Нормаль", "AO", "Шероховатость", "Вода и блёстки", "Тайлы"]

## Параметры для интерфейса: [ключ, подпись, мин, макс, шаг, по умолчанию].
const PARAMS := {
	"noise": [["scale", "Размер бугра, м", 0.005, 0.5, 0.001, 0.2], ["amp", "Высота, м", 0.0, 0.05, 0.0005, 0.005],
		["octaves", "Октавы", 1, 7, 1, 4], ["gain", "Затухание", 0.2, 0.9, 0.01, 0.5],
		["lacunarity", "Шаг октав", 1.5, 3.0, 0.05, 2.0], ["density", "Плотность ×", 0.2, 3.0, 0.05, 1.0],
		["sign", "Знак (−1, 0, 1)", -1, 1, 1, 0], ["patchiness", "Неоднородность", 0.0, 1.0, 0.01, 0.0],
		["patch_scale", "Размер пятен, м", 0.05, 0.8, 0.01, 0.35]],
	"scatter": [["scale", "Размер (полуось), м", 0.002, 0.3, 0.001, 0.02], ["spread", "Разброс размеров", 0.0, 1.0, 0.01, 0.3],
		["amp", "Высота, м", 0.0, 0.05, 0.0005, 0.01], ["density", "На м²", 0.0, 5000.0, 1.0, 50.0],
		["aspect", "Вытянутость", 1.0, 30.0, 0.1, 1.3], ["sink", "Утоплен", 0.0, 0.95, 0.01, 0.3],
		["softness", "Плавность", 0.0, 1.0, 0.01, 0.3], ["angle", "Угол, °", -180, 180, 1, 0],
		["angle_var", "Разброс угла, °", 0, 180, 1, 180], ["clump", "Гроздья", 0.0, 1.0, 0.01, 0.0],
		["clump_scale", "Радиус грозди, м", 0.01, 0.4, 0.005, 0.15],
		["patchiness", "Неоднородность (пятна гуще / реже)", 0.0, 1.0, 0.01, 0.0],
		["patch_scale", "Размер пятен, м", 0.05, 0.8, 0.01, 0.35], ["color_var", "Разброс цвета", 0.0, 0.6, 0.01, 0.15],
		["rough", "Шероховатость (−1 — общая)", -1.0, 1.0, 0.01, -1.0]],
	"stamp": [["scale", "Длина, м", 0.05, 0.6, 0.005, 0.28], ["aspect", "Длина / ширина", 1.0, 4.0, 0.05, 2.6],
		["amp", "Глубина, м", 0.0, 0.06, 0.0005, 0.02], ["density", "На м²", 0.0, 10.0, 0.05, 1.0],
		["rim", "Валик", 0.0, 1.0, 0.01, 0.4], ["flatten", "Примято", 0.0, 1.0, 0.01, 0.7],
		["plasticity", "Вязкость (скруглённый вход, грязь тянется)", 0.0, 1.0, 0.01, 0.5],
		["angle", "Направление, °", -180, 180, 1, 0], ["angle_var", "Разброс, °", 0, 180, 1, 60],
		["clump", "Цепочки", 0.0, 1.0, 0.01, 0.5], ["clump_scale", "Шаг цепочки, м", 0.05, 0.4, 0.01, 0.3],
		["rough", "Шероховатость (−1 — общая)", -1.0, 1.0, 0.01, -1.0]],
	"cracks": [["scale", "Ячейка, м", 0.01, 0.4, 0.002, 0.1], ["amp", "Глубина, м", 0.0, 0.03, 0.0005, 0.006],
		["width", "Ширина, м", 0.001, 0.02, 0.0005, 0.005], ["curl", "Загиб краёв, м", 0.0, 0.01, 0.0002, 0.001]],
	"ripples": [["scale", "Длина волны, м", 0.02, 0.4, 0.002, 0.08], ["amp", "Высота, м", 0.0, 0.03, 0.0005, 0.005],
		["angle", "Ветер, °", -180, 180, 1, 0], ["angle_var", "Разброс, °", 0, 60, 1, 8],
		["density", "Плотность ×", 0.2, 3.0, 0.05, 1.2]],
	"grain": [["scale", "Медианный радиус, м", 0.00005, 0.01, 0.00005, 0.0005], ["spread", "Разброс", 0.0, 1.5, 0.01, 0.5],
		["density", "Упаковка", 0.0, 1.0, 0.01, 0.6], ["glint", "Блёстки", 0.0, 1.0, 0.01, 0.0],
		["sink", "Утоплено", 0.0, 0.9, 0.01, 0.3]],
	"smooth": [["radius", "Радиус, м", 0.002, 0.03, 0.001, 0.01], ["strength", "Сила", 0.0, 1.0, 0.01, 0.5]],
	"puddles": [["level", "Уровень воды, м", -0.06, 0.03, 0.0005, -0.01]],
	"sprites": [["density", "На м²", 0.0, 3000.0, 1.0, 60.0], ["scale", "Размер ×", 0.2, 4.0, 0.05, 1.0],
		["spread", "Разброс размеров", 0.0, 1.0, 0.01, 0.3], ["amp", "Толщина, м", 0.0, 0.02, 0.0002, 0.002],
		["angle_var", "Разброс угла, °", 0, 180, 1, 180], ["clump", "Гроздья", 0.0, 1.0, 0.01, 0.3],
		["clump_scale", "Радиус грозди, м", 0.01, 0.4, 0.005, 0.12],
		["patchiness", "Неоднородность", 0.0, 1.0, 0.01, 0.4], ["patch_scale", "Размер пятен, м", 0.05, 0.8, 0.01, 0.35],
		["color_var", "Разброс цвета", 0.0, 0.6, 0.01, 0.15], ["rough", "Шероховатость (−1 — общая)", -1.0, 1.0, 0.01, -1.0]],
	"strata": [["scale", "Толщина слоя, м", 0.01, 1.0, 0.005, 0.12], ["amp", "Уступы твёрдых, м", 0.0, 0.05, 0.0005, 0.008],
		["angle_var", "Извилистость границ", 0, 60, 1, 12], ["softness", "Размытость границ", 0.0, 1.0, 0.01, 0.4],
		["density", "Сила цвета слоёв", 0.0, 1.0, 0.01, 0.7], ["color_var", "Разброс тона слоёв", 0.0, 0.8, 0.01, 0.35]],
	"slabs": [["scale", "Длина плиты, м", 0.1, 6.0, 0.05, 2.0], ["aspect", "Длина / ширина", 0.2, 6.0, 0.05, 1.0],
		["width", "Ширина шва, м", 0.002, 0.08, 0.001, 0.015], ["amp", "Глубина шва, м", 0.0, 0.05, 0.0005, 0.01],
		["softness", "Фаска", 0.0, 1.0, 0.01, 0.3], ["spread", "Просадка и наклон плит, м", 0.0, 0.05, 0.0005, 0.006],
		["density", "Сдвиг рядов (доля)", 0.0, 1.0, 0.01, 0.0]],
	# F1: сток — сети промоин (объекты-круги: свой рельеф с наклоном, сток MFD, прорезать → пересчитать)
	"flow": [["scale", "Радиус сети промоин, м", 0.03, 0.45, 0.005, 0.25], ["density", "Сетей на м²", 0.2, 30.0, 0.1, 4.0],
		["amp", "Глубина у устья, м", 0.0, 0.03, 0.0002, 0.004], ["width", "Ширина русла, м", 0.0005, 0.03, 0.0005, 0.004],
		["spread", "Ветвистость (больше — мельче ручейки)", 0.0, 1.0, 0.01, 0.6], ["gain", "Уклон (направленность)", 0.0, 2.0, 0.01, 0.25],
		["angle", "Направление стока, °", 0, 360, 1, 0], ["angle_var", "Разброс направления, °", 0, 180, 1, 180],
		["softness", "Острота краёв (0 — плавно)", 0.0, 2.0, 0.01, 0.4],
		["color_var", "Разброс цвета", 0.0, 0.6, 0.01, 0.1], ["rough", "Шероховатость в руслах (−1 — общая)", -1.0, 1.0, 0.01, 0.35]],
	# кожа: ячейки в вытянутой метрике (ромбы на руке, пупырышки выделанной кожи, плитки кожи слона), складки по
	# границам — своя глубина у каждой; выпуклость ячеек, неровный край, поры
	"creases": [["scale", "Ячейка, м", 0.0005, 0.1, 0.0005, 0.006], ["aspect", "Вытянутость ячеек", 1.0, 6.0, 0.05, 1.0],
		["angle", "Направление, °", -180, 180, 1, 0], ["amp", "Глубина складок, м", 0.0, 0.01, 0.00005, 0.0006],
		["width", "Ширина складок, м", 0.0002, 0.01, 0.0001, 0.0008], ["depth_var", "Разброс глубины (мелкие / крупные)", 0.0, 1.0, 0.01, 0.6],
		["dome", "Выпуклость ячеек, м", 0.0, 0.01, 0.00005, 0.0002], ["jag", "Неровность края", 0.0, 1.0, 0.01, 0.25],
		["pores", "Пор на м²", 0.0, 200000.0, 100.0, 0.0], ["pore_r", "Радиус поры, м", 0.0001, 0.003, 0.00005, 0.0004],
		["pore_d", "Глубина поры, м", 0.0, 0.002, 0.00002, 0.0003], ["color_var", "Разброс цвета", 0.0, 0.6, 0.01, 0.05],
		["rough", "Шероховатость в складках (−1 — общая)", -1.0, 1.0, 0.01, -1.0]],
	# M1a: объём у поверхности — плотность (h − y) + 3D-крошки многих размеров; верх и AO — из объёма
	"volume": [["scale", "Крупнейшая крошка, м", 0.001, 0.05, 0.0005, 0.01], ["amp", "Её сила, м", 0.0, 0.02, 0.0002, 0.003],
		["octaves", "Размеров (октав)", 1, 5, 1, 3], ["lacunarity", "Шаг размеров", 1.3, 3.0, 0.05, 2.0],
		["gain", "Сила на шаг", 0.2, 1.0, 0.01, 0.55], ["density", "Густота", 0.0, 3.0, 0.01, 1.0],
		["sink", "Доля пор (дыр) против наростов", 0.0, 1.0, 0.01, 0.45], ["aspect", "Сплюснутость (плоские чешуйки)", 1.0, 4.0, 0.05, 1.3],
		["patchiness", "Пятнами (где-то рыхло, где-то гладко)", 0.0, 1.0, 0.01, 0.4],
		["patch_scale", "Размер пятен, м", 0.05, 0.8, 0.01, 0.3]],
	"round": [["radius", "Радиус, м", 0.002, 0.04, 0.001, 0.01], ["strength", "Сила", 0.0, 1.0, 0.01, 0.5],
		["patchiness", "Пятнами (где-то остро)", 0.0, 1.0, 0.01, 0.6], ["patch_scale", "Размер пятен, м", 0.05, 0.8, 0.01, 0.3]],
	"crumble": [["scale", "Крупнейший ком, м", 0.005, 0.3, 0.001, 0.06], ["amp", "Его высота, м", 0.0, 0.05, 0.0005, 0.012],
		["octaves", "Размеров (октав)", 1, 8, 1, 6], ["lacunarity", "Шаг размеров", 1.3, 3.0, 0.05, 1.8],
		["gain", "Высота на шаг", 0.2, 1.0, 0.01, 0.55], ["density", "Покрытие", 0.0, 1.5, 0.01, 0.6],
		["spread", "Разброс размеров", 0.0, 1.0, 0.01, 0.35], ["aspect", "Вытянутость", 1.0, 3.0, 0.05, 1.3],
		["sink", "Утоплены", 0.0, 0.9, 0.01, 0.2], ["softness", "Скруглённость", 0.0, 1.0, 0.01, 0.2],
		["sign", "Ямки (0 — да, 1 — нет)", 0, 1, 1, 0], ["edge", "Крутизна краёв (резкие тени)", 0.0, 1.0, 0.01, 0.4],
		["soft_var", "Разброс плавности (угловатые и оплывшие)", 0.0, 1.0, 0.01, 0.5],
		["patchiness", "Неоднородность (пятна гуще / реже)", 0.0, 1.0, 0.01, 0.5],
		["patch_scale", "Размер пятен, м", 0.05, 0.8, 0.01, 0.35],
		["cluster", "Мелкие липнут к крупным", 0.0, 1.0, 0.01, 0.4],
		["clump", "Гроздья", 0.0, 0.9, 0.01, 0.2], ["clump_scale", "Радиус грозди, м", 0.01, 0.3, 0.005, 0.08],
		["color_var", "Разброс цвета", 0.0, 0.6, 0.01, 0.1],
		["rough", "Шероховатость (−1 — общая)", -1.0, 1.0, 0.01, -1.0]],
}

## Общие: [ключ, подпись, мин, макс, шаг, по умолчанию].
const GLOBALS := [["tile_m", "Тайл, м", 0.5, 4.0, 0.25, 2.0], ["res", "Текселей", 128, 1024, 128, 512],
	["seed", "Зерно", 0, 9999, 1, 1], ["cavity_dark", "Темнее в углублениях", 0.0, 1.0, 0.01, 0.35],
	["variation", "Пятна цвета", 0.0, 0.5, 0.01, 0.12], ["var_scale", "Размер пятен, м", 0.05, 0.5, 0.01, 0.25],
	["roughness", "Шероховатость", 0.0, 1.0, 0.01, 0.85], ["roughness_cavity", "+ в углублениях", -0.5, 0.5, 0.01, 0.1],
	["water_roughness", "Шероховатость воды", 0.0, 0.3, 0.005, 0.04], ["metal", "Металличность", 0.0, 1.0, 0.01, 0.0],
	["wetness", "Мокрость (0 сухо … 1 жидко; −1 — не учитывать)", -1.0, 1.0, 0.01, -1.0],
	["wet_patch", "Консистенция: пятна плотно / мягко", 0.0, 1.0, 0.01, 0.0], ["wet_scale", "Размер пятен консистенции, м", 0.1, 1.0, 0.01, 0.4]]

var recipe_dict := {}
var tiles: Array = []      ## 16 словарей {size, height, albedo, normal, extra}
var res := 0
var tile_m := 2.0
var seed := 1
var bake_ms := 0.0
var micro: TerraMaterialLab = null     ## TS6c+: микроуровень (bake_micro)


static func available() -> bool:
	var c := TerraNative.core()
	return c != null and c.has_method("material_bake")


## Рецепт со всеми предками (копия) или {}.
static func recipe(id: String) -> Dictionary:
	var r: Dictionary = TerraPresets.shared().resolved("materials", id).duplicate(true)
	return strip_objects(r) if objects_as_mesh else r


## DG1 (16.11, план detail_geometry_plan): камни — отдельными сетками поверх грунта. Когда включено, recipe() отдаёт
## рецепт без слоёв-объектов (в материале остаётся только земля), а сами слои — object_layers() для расстановки сеток
## (TerraStones). Переключатель общий на процесс (его ставит стенд до сборки рельефа).
static var objects_as_mesh := false


## Рецепт как в пресете (со слоями-объектами).
static func recipe_full(id: String) -> Dictionary:
	return TerraPresets.shared().resolved("materials", id).duplicate(true)


## Слой — объекты, которые рисуются сетками: рассыпь камней (scatter, форма pebble) радиусом от 8 мм и комья земли
## (crumble) от 3 см; включённый.
static func is_object_layer(L: Variant) -> bool:
	if not (L is Dictionary):
		return false
	var d: Dictionary = L
	if not bool(d.get("on", true)):
		return false
	var op := str(d.get("op", ""))
	if op == "scatter":
		return str(d.get("shape", "pebble")) == "pebble" and float(d.get("scale", 0.02)) >= 0.008 and float(d.get("density", 50.0)) > 0.0
	if op == "crumble":
		return float(d.get("scale", 0.05)) >= 0.03 and float(d.get("density", 0.5)) > 0.0
	return false


## Проба 18.11 (набор снимков soil_crumb3): крошка, оставшаяся в текстуре, не крупнее этого радиуса (м рецепта) и её
## высота × ground_crumb_amp. 0 — выключено: крошка как в рецепте (бугры 4–5 см — рабочий вид; уменьшение до 8 мм
## давало рябь «иней» от света на частых мелких буграх).
static var ground_crumb_r := 0.0
static var ground_crumb_amp := 1.0


static func strip_objects(rec: Dictionary) -> Dictionary:
	var keep := []
	var was := 0.0          # сумма высот слоёв до и после (шум даёт размах в несколько своих amp)
	var now := 0.0
	var shrunk := false
	for L in rec.get("layers", []):
		if not (L is Dictionary) or not bool(L.get("on", true)):
			keep.append(L)
			continue
		var w := 4.0 if str(L.get("op", "")) == "noise" else 1.0
		was += w * float(L.get("amp", 0.0))
		if is_object_layer(L):
			continue
		if str(L.get("op", "")) == "crumble":
			var sc := float(L.get("scale", 0.05))
			if ground_crumb_r > 0.0 and sc > ground_crumb_r:
				L["amp"] = float(L.get("amp", 0.01)) * ground_crumb_r / sc * ground_crumb_amp
				L["scale"] = ground_crumb_r
				shrunk = true
		now += w * float(L.get("amp", 0.0))
		keep.append(L)
	rec["layers"] = keep
	# проба с мелкой крошкой: диапазон высот цвета сжимается вместе с рельефом (иначе вся земля в тёмном низу градиента)
	var hr = rec.get("height_range")
	if shrunk and was > 0.0 and now < was and hr is Array and (hr as Array).size() == 2:
		var k := clampf(now / was * 2.5, 0.05, 1.0)      # 2.5: рельеф занимает нижнюю четверть градиента — без «соли и перца» (18.11)
		rec["height_range"] = [snappedf(float(hr[0]) * k, 0.0005), snappedf(float(hr[1]) * k, 0.0005)]
	return rec


## Слои-объекты материала: [{"id", "kind" — "stone" / "clod", "r" — медианный радиус в метрах рецепта, "spread",
## "density" — штук на м² рецепта (у комьев — из доли покрытия), "aspect", "sink", "amp" — высота над землёй, м,
## "tile_m"}, …].
static func object_layers(id: String) -> Array:
	var rec := recipe_full(id)
	var out := []
	for L in rec.get("layers", []):
		if is_object_layer(L):
			var d: Dictionary = L
			var clod := str(d.get("op", "")) == "crumble"
			var r := float(d.get("scale", 0.05 if clod else 0.02))
			var dens := float(d.get("density", 0.5 if clod else 50.0))
			if clod:
				dens = dens * 0.8 / (PI * r * r)          # доля покрытия → штук на м²
			out.append({"id": str(d.get("id", "")), "kind": "clod" if clod else "stone", "r": r, "spread": float(d.get("spread", 0.3)),
				"density": dens, "aspect": float(d.get("aspect", 1.3)), "sink": float(d.get("sink", 0.3)),
				"amp": float(d.get("amp", 0.02)), "tile_m": float(rec.get("tile_m", 2.0))})
	return out


## TS11: рецепт со «старением» age 0..1 (дороги: новая → старая → разрушенная — один рецепт, а не пресет на
## каждую стадию). Таблица рецепта "aging": {"globals": {ключ: [при 0, при 1]}, "layers": {id слоя: {"from":
## порог, ключ: [при пороге, при 1]}}}. Числа — линейно; градиент — по точкам (одинаковое их число); цвет "#rrggbb"
## — смесь. Слой с порогом from выключен, пока age < from (трещины, выбоины, мох появляются со временем).
static func aged(rec: Dictionary, age: float) -> Dictionary:
	var out := rec.duplicate(true)
	var ag: Dictionary = out.get("aging", {})
	out.erase("aging")
	if ag.is_empty():
		return out
	age = clampf(age, 0.0, 1.0)
	var gl: Dictionary = ag.get("globals", {})
	for k in gl:
		out[k] = _lerp_val(gl[k], age)
	var ly: Dictionary = ag.get("layers", {})
	for L in out.get("layers", []):
		if not (L is Dictionary) or not ly.has(L.get("id", "")):
			continue
		var spec: Dictionary = ly[L["id"]]
		var from := float(spec.get("from", 0.0))
		if age < from:
			L["enabled"] = false
			continue
		var t := clampf((age - from) / maxf(1e-4, 1.0 - from), 0.0, 1.0) if from > 0.0 else age
		for k in spec:
			if k != "from":
				L[k] = _lerp_val(spec[k], t)
	out["aged"] = snappedf(age, 0.001)
	return out


static func _lerp_val(v: Variant, t: float) -> Variant:
	if not (v is Array) or (v as Array).size() != 2:
		return v
	var a = v[0]
	var b = v[1]
	if (a is float or a is int) and (b is float or b is int):
		return lerpf(float(a), float(b), t)
	if a is String and b is String:
		return "#" + _col(a).lerp(_col(b), t).to_html(false)
	if a is Array and b is Array and (a as Array).size() == (b as Array).size():
		# градиент [[позиция, цвет], …] или вектор чисел
		var o := []
		for i in (a as Array).size():
			o.append(_lerp_val([a[i], b[i]], t))
		return o
	return a if t < 0.5 else b


static func _col(v: Variant, def := Color(0.5, 0.5, 0.5)) -> Color:
	if v is Color:
		return v
	if v is String and (v as String).begins_with("#"):
		return Color.html(v)
	if v is Array and (v as Array).size() >= 3:
		return Color(float(v[0]), float(v[1]), float(v[2]))
	return def


## Рецепт (как в JSON) → словарь для C++ material_bake. res_override > 0 — своё разрешение (быстрое превью).
static func to_native(rec: Dictionary, res_override := 0) -> Dictionary:
	var d := {}
	d["tile_m"] = float(rec.get("tile_m", 2.0))
	d["res"] = res_override if res_override > 0 else int(rec.get("res", 512))
	d["seed"] = int(rec.get("seed", 1))
	var hr: Array = rec.get("height_range", [-0.02, 0.03])
	d["h_lo"] = float(hr[0])
	d["h_hi"] = float(hr[1])
	var st := PackedFloat32Array()
	for s in rec.get("gradient", [[0.0, "#808080"]]):
		var c := _col(s[1])
		st.append_array([float(s[0]), c.r, c.g, c.b])
	d["stops"] = st
	for k in ["cavity_dark", "variation", "var_scale", "metal", "wet_patch", "wet_scale", "wetness"]:
		if rec.has(k):
			d[k] = float(rec[k])
	d["rough_base"] = float(rec.get("roughness", 0.85))
	d["rough_cavity"] = float(rec.get("roughness_cavity", 0.1))
	d["water_rough"] = float(rec.get("water_roughness", 0.04))
	var ops := []
	for L in ordered_layers(rec):
		if not (L is Dictionary) or L.get("enabled", true) == false:
			continue
		var name := str(L.get("op", "noise"))
		var o := {}
		for k in L:
			var v = L[k]
			if v is float or v is int:
				o[k] = v
		o["type"] = maxi(0, OPS.find(name))
		o["shape"] = maxi(0, SHAPES.find(str(L.get("shape", "pebble"))))
		if name == "noise" or name == "ripples":
			o["density"] = float(L.get("density", 1.0))
		if name == "grain":
			o["density"] = float(L.get("density", 0.6))
		if name in ["crumble", "round", "sprites", "slabs", "volume", "flow", "creases"]:
			for p in PARAMS[name]:
				if not o.has(p[0]) and p[0] != "rough":
					o[p[0]] = p[5]
		if not L.has("seed"):
			o["seed"] = absi(str(L.get("id", name)).hash()) % 100000 + 1
		if L.has("color"):
			o["color"] = _col(L["color"])
		ops.append(o)
	d["ops"] = ops
	if rec.get("detail", false):
		d["detail"] = true
	# конструктор деталей: картинки (RGBA, A — силуэт) → данные для C++ (не больше 128 пикселей по стороне)
	var sps := []
	for sp in rec.get("sprites", []):
		if not (sp is Dictionary) or sp.get("enabled", true) == false:
			continue
		var img := sprite_image(str(sp.get("path", "")))
		if img == null:
			continue
		sps.append({"w": img.get_width(), "h": img.get_height(), "data": img.get_data(),
			"weight": float(sp.get("weight", 1.0)), "size": float(sp.get("size", 0.05)),
			"thickness": float(sp.get("thickness", 0.002)), "curl": float(sp.get("curl", 0.3))})
	if not sps.is_empty():
		d["sprites"] = sps
	return d


static var _sprite_cache := {}
static var _sprite_mutex := Mutex.new()


## Картинка детали конструктора (кэш): RGBA8, длинная сторона ≤ 128; без альфы — силуэт по отличию от фона (угол).
static func sprite_image(path: String) -> Image:
	if path == "":
		return null
	_sprite_mutex.lock()
	var c = _sprite_cache.get(path)
	_sprite_mutex.unlock()
	if c != null:
		return c
	var img: Image = null
	if path.begins_with("res://") or path.begins_with("user://"):
		img = Image.load_from_file(ProjectSettings.globalize_path(path))
	else:
		img = Image.load_from_file(path)
	if img == null or img.is_empty():
		return null
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	var m := maxi(img.get_width(), img.get_height())
	if m > 128:
		img.resize(maxi(2, img.get_width() * 128 / m), maxi(2, img.get_height() * 128 / m), Image.INTERPOLATE_LANCZOS)
	if not img.detect_alpha():
		# фон — цвет угла: всё похожее на него прозрачно
		var bg := img.get_pixel(0, 0)
		for y in img.get_height():
			for x in img.get_width():
				var px := img.get_pixel(x, y)
				var dd := absf(px.r - bg.r) + absf(px.g - bg.g) + absf(px.b - bg.b)
				px.a = clampf((dd - 0.08) * 6.0, 0.0, 1.0)
				img.set_pixel(x, y, px)
	_sprite_mutex.lock()
	_sprite_cache[path] = img
	_sprite_mutex.unlock()
	return img


## TS6c+: рецепт микроуровня (тайл 0.1 м, 496² — ~0.2 мм на тексель) — для камеры вплотную. Своя секция "micro"
## рецепта ({"tile_m", "layers", "height_range", "roughness", "strength", "pom_depth", "contrast", "cavity_dark"}) или собирается из рецепта:
## зерно (те же размеры — зёрна от 1 мм становятся объектами), микрошум, волосяные трещины (если есть трещины).
## Цвет микроуровня — модуляция яркости вокруг 0.5 (шейдер: цвет × 2·micro).
static func micro_recipe(rec: Dictionary) -> Dictionary:
	var m: Dictionary = rec.get("micro", {})
	# "contrast" — размах яркости микроуровня (1 — прежние ±0.086 вокруг серого)
	var mc := clampf(0.086 * float(m.get("contrast", 1.0)), 0.0, 0.45)
	var out := {"tile_m": float(m.get("tile_m", 0.1)), "res": 496, "seed": int(rec.get("seed", 1)) + 1000,
		"height_range": m.get("height_range", [-0.0006, 0.0006]),
		"gradient": [[0.0, "#" + Color(0.5 - mc, 0.5 - mc, 0.5 - mc).to_html(false)], [0.5, "#808080"], [1.0, "#" + Color(0.5 + mc, 0.5 + mc, 0.5 + mc).to_html(false)]],
		"cavity_dark": float(m.get("cavity_dark", 0.12)), "variation": float(m.get("variation", 0.03)),
		"var_scale": 0.03, "roughness": float(m.get("roughness", rec.get("roughness", 0.85))),
		"roughness_cavity": 0.05, "normalize_albedo": 0.5}
	if m.has("layers"):
		out["layers"] = (m["layers"] as Array).duplicate(true)
		return out
	var layers := [{"id": "micro_noise", "op": "noise", "scale": 0.006, "amp": 0.00008, "octaves": 3, "gain": 0.55}]
	var has_grain := false
	for L in rec.get("layers", []):
		if not (L is Dictionary) or L.get("enabled", true) == false:
			continue
		match str(L.get("op", "")):
			"grain":
				var g := (L as Dictionary).duplicate()
				g["id"] = "micro_grain"
				layers.append(g)
				has_grain = true
			"cracks":
				layers.append({"id": "micro_cracks", "op": "cracks", "scale": 0.02, "amp": 0.00035, "width": 0.00035,
					"curl": 0.00005})
	if not has_grain:
		layers.append({"id": "micro_grain", "op": "grain", "scale": 0.00035, "spread": 0.5, "density": 0.5})
	# мокрость: зерно и микрошум под плёнкой воды — ниже и глаже
	var w := float(rec.get("wetness", -1.0))
	if w >= 0.0:
		for L in layers:
			if L.has("amp"):
				L["amp"] = float(L["amp"]) * (1.0 - 0.8 * w)
			if str(L.get("op", "")) == "grain":
				L["sink"] = minf(0.9, float(L.get("sink", 0.3)) + 0.5 * w)
		out["roughness"] = float(out["roughness"]) * (1.0 - 0.65 * w) + 0.06 * w
	out["layers"] = layers
	return out


## Запечь 16 тайлов (синхронно; из потока — можно). false — нет библиотеки.
func bake(rec: Dictionary, res_override := 0) -> bool:
	if not available():
		return false
	var nd := to_native(rec, res_override)
	var t0 := Time.get_ticks_usec()
	tiles = TerraNative.core().call("material_bake", nd, GUTTER)
	bake_ms = (Time.get_ticks_usec() - t0) / 1000.0
	recipe_dict = rec.duplicate(true)
	res = nd["res"]
	tile_m = nd["tile_m"]
	seed = nd["seed"]
	return tiles.size() == 16


## Запечь и микроуровень (micro_recipe) — для вида «с камеры» и рельефа вплотную.
func bake_micro(rec: Dictionary, res_override := 0) -> bool:
	micro = TerraMaterialLab.new()
	if not micro.bake(micro_recipe(rec), res_override):
		micro = null
		return false
	return true


## Вид с камеры на высоте cam_dist м (вниз, ~60°) — как шейдер рельефа: средний уровень + микроуровень по размеру
## пикселя (use_micro), mip по пикселю. px — размер картинки.
func view(cam_dist: float, px := 512, use_micro := true, sun_az := 315.0, sun_el := 40.0, cx := 1.0, cz := 1.0) -> Image:
	return view_area(cam_dist * 1.15, cx, cz, px, 0, use_micro, sun_az, sun_el)


## Кадр width × width м с центром (cx, cz) — как шейдер рельефа (средний + микро; микро гаснет дальше 8 м
## «камеры» = width / 1.15), mode — MODES (0 освещено, 1 цвет, 2 высота, 3 нормаль, 4 AO, 5 шероховатость,
## 7 тайлы).
func view_area(width: float, cx: float, cz: float, px := 512, mode := 0, use_micro := true, sun_az := 315.0,
		sun_el := 40.0) -> Image:
	if tiles.size() != 16:
		return null
	var mic: Array = micro.tiles if micro != null and use_micro else []
	var strength := float((recipe_dict.get("micro", {}) as Dictionary).get("strength", 1.0))
	var r: Dictionary = TerraNative.core().call("material_view", tiles, mic, {"gutter": GUTTER, "meso_res": res,
		"meso_tile": tile_m, "meso_seed": seed, "micro_res": micro.res if micro != null else 0,
		"micro_tile": micro.tile_m if micro != null else 0.1, "micro_seed": micro.seed if micro != null else 0,
		"micro_strength": strength, "cx": cx, "cz": cz, "width": width, "px": px, "cam_dist": width / 1.15,
		"micro_distance": 8.0, "sun_az": sun_az, "sun_el": sun_el, "mode": mode})
	if int(r.get("w", 0)) <= 0:
		return null
	return Image.create_from_data(r["w"], r["h"], false, Image.FORMAT_RGBA8, r["data"])


## Участок мира cells_x × cells_z тайлов (от ячейки ix0, iz0), step текселей на пиксель; mode — MODES.
func compose(cells_x: int, cells_z: int, step := 1, mode := 0, sun_az := 315.0, sun_el := 40.0, ix0 := 0,
		iz0 := 0) -> Image:
	if tiles.size() != 16:
		return null
	var r: Dictionary = TerraNative.core().call("material_compose", tiles, res, GUTTER, ix0, iz0, cells_x, cells_z,
		step, seed, mode, sun_az, sun_el)
	if int(r.get("w", 0)) <= 0:
		return null
	return Image.create_from_data(r["w"], r["h"], false, Image.FORMAT_RGBA8, r["data"])


## Сырые карты участка cells × cells тайлов (3D-просмотр): albedo RGBA8 (A — высота), normal RGBA8 (nx, nz, AO,
## шероховатость), height RF (м).
func raw_maps(cells := 1, ix0 := 0, iz0 := 0) -> Dictionary:
	if tiles.size() != 16:
		return {}
	var out := {}
	for m in [[9, "albedo"], [10, "normal"], [8, "height"]]:
		var r: Dictionary = TerraNative.core().call("material_compose", tiles, res, GUTTER, ix0, iz0, cells, cells, 1,
			seed, m[0], 0.0, 45.0)
		if int(r.get("w", 0)) <= 0:
			return {}
		out[m[1]] = Image.create_from_data(r["w"], r["h"], false, Image.FORMAT_RF if m[0] == 8 else Image.FORMAT_RGBA8,
			r["data"])
	return out


## Рельеф материала в рельефе мира и в 3D-просмотре: {"scale": × настоящей высоты (1 — как запечено; глубина POM
## = размах высот тайлов × scale), "bump": сила нормалей}.
static func relief_of(rec: Dictionary) -> Dictionary:
	var rl: Dictionary = rec.get("relief", {})
	return {"scale": float(rl.get("scale", 1.0)), "bump": float(rl.get("bump", 1.0))}


## Размах высот запечённых тайлов (A альбедо нормирован на него — без среза), м.
func relief_range() -> Vector2:
	if tiles.size() != 16:
		return Vector2(-0.02, 0.03)
	var lo := float(tiles[0].get("a_lo", 0.0))
	var hi := float(tiles[0].get("a_hi", 0.0))
	return Vector2(lo, hi) if hi > lo else Vector2(-0.02, 0.03)


func tile_size() -> int:
	return res + 2 * GUTTER


## Атлас 4×4 тайла с полями (channel — "albedo", "normal", "extra"); тайл i — в (i % 4, i / 4).
func atlas(channel: String) -> Image:
	var S := tile_size()
	var img := Image.create(S * 4, S * 4, false, Image.FORMAT_RGBA8)
	for i in 16:
		var ti := Image.create_from_data(S, S, false, Image.FORMAT_RGBA8, tiles[i][channel])
		img.blit_rect(ti, Rect2i(0, 0, S, S), Vector2i((i % 4) * S, (i / 4) * S))
	return img


func height_atlas() -> Image:
	var S := tile_size()
	var img := Image.create(S * 4, S * 4, false, Image.FORMAT_RF)
	for i in 16:
		var ti := Image.create_from_data(S, S, false, Image.FORMAT_RF, (tiles[i]["height"] as PackedFloat32Array).to_byte_array())
		img.blit_rect(ti, Rect2i(0, 0, S, S), Vector2i((i % 4) * S, (i / 4) * S))
	return img


## Сохранить атласы и описание в папку (res://materials/<id>): albedo.png, normal.png, extra.png, height.exr,
## material.json (рецепт, разрешение, поля, тайл, зерно раскладки).
func export(dir: String) -> Error:
	if tiles.size() != 16:
		return ERR_UNCONFIGURED
	DirAccess.make_dir_recursive_absolute(dir)
	for ch in ["albedo", "normal", "extra"]:
		var e := atlas(ch).save_png(dir.path_join(ch + ".png"))
		if e != OK:
			return e
	var eh := height_atlas().save_exr(dir.path_join("height.exr"), true)
	if eh != OK:
		return eh
	var info := {"format": "terra-material", "version": 1, "layout": "corner_wang_2x2_4x4", "res": res,
		"gutter": GUTTER, "tile_m": tile_m, "seed": seed, "recipe": recipe_dict}
	var f := FileAccess.open(dir.path_join("material.json"), FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify(info, "\t", false))
	f.close()
	return OK


## Цвет материала (альбедо без освещения) в точке мира (м) — пипетка превью.
func albedo_at(x: float, z: float) -> Color:
	if tiles.size() != 16:
		return Color.BLACK
	var cx := floori(x / tile_m)
	var cz := floori(z / tile_m)
	var t: int = TerraNative.core().call("material_tile_index", cx, cz, seed)
	var S := tile_size()
	var u := clampi(int((x / tile_m - cx) * res), 0, res - 1) + GUTTER
	var v := clampi(int((z / tile_m - cz) * res), 0, res - 1) + GUTTER
	var a: PackedByteArray = tiles[t]["albedo"]
	var o := (v * S + u) * 4
	return Color(a[o] / 255.0, a[o + 1] / 255.0, a[o + 2] / 255.0)


## Средний цвет (для дальнего вида и 2D-карты).
func mean_color() -> Color:
	if tiles.size() != 16:
		return Color(0.5, 0.5, 0.5)
	var a: PackedByteArray = tiles[0]["albedo"]
	var acc := Vector3.ZERO
	var n := 0
	for i in range(0, a.size(), 4 * 97):
		acc += Vector3(a[i], a[i + 1], a[i + 2])
		n += 1
	acc /= maxf(1.0, n) * 255.0
	return Color(acc.x, acc.y, acc.z)
