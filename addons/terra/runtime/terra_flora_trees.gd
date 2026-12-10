@tool
class_name TerraFloraTrees
extends Node3D
## VP8 / VP3 (claude/veg_perf_plan.md): деревья и кусты мира по правилам флоры (TerraFloraRules) — без узлов на
## дерево. Узел создаёт TerraForest (forest.flora = правила), оси — оси леса (локальные м рельефа).
## * GPU (есть RenderingDevice): compute (shaders/terra_flora_gen.glsl) генерирует деревья ярусов canopy и under в
##   радиусе вокруг камеры (до конца леса самого высокого вида: высота на экране ≥ lod_pixels.w) — правила, высоты
##   рельефа (TerraGpuHeights), вода, отсечение по пирамиде видимости, представление по высоте дерева на экране
##   (сетки LOD 0 / 1 / 2 TerraPlantLab, дальше — воксели VP2v TerraPlantVoxels) и тень (группы «только тень»: сетка
##   LOD 2 или воксели, ближе shadow_dist) → группы вариант × представление (indirect MultiMesh, перенос —
##   terra_grass_scatter.glsl). Вызовов отрисовки — по числу непустых групп (пустые скрыты по чтению счётчиков), не по
##   числу деревьев; ЦП — параметры прохода. Перегенерация — камера сдвинулась / повернулась больше порога, сменились
##   высоты, правила, настройки, готовность вариантов. Ёмкость групп — по счётчикам (растёт сразу, сжимается редко).
## * ЦП (нет RenderingDevice: тесты без окна): куски 64 м в радиусе cpu_radius, правила на ЦП, MultiMesh на кусок ×
##   группу (представление — по расстоянию при сборке куска).
## * Коллизия стволов (оба пути): вокруг камеры (collision_radius) — цилиндры деревьев яруса canopy по тем же правилам
##   на ЦП (клетки 32 м, по одной за кадр).
## Сетки вариантов (вид × вариант правил: возраст, жизненность) строятся в фоне (WorkerThreadPool), затем воксели.
## VP9: ярусы canopy, under, pole (жердняк и подрост — молодые варианты, LOD 0 легче), debris (мёртвая древесина и
## камни: лежат по земле, без ветра, коллизия валежника и валунов); куртины, густота ярусов × layer_density (качество),
## мелкие кончаются раньше (множитель конца леса варианта); отбор Hi-Z видимых групп — каждый кадр по пирамиде глубины
## прошлого кадра (terra_flora_hiz.glsl, HiZEffect).
## VP10: группы не пропадают при ходе вперёд (ёмкость с запасом и заранее у соседей по цепочке представлений, соседи
## непустых видны, новая группа видна сразу, перестройка не ждёт чтения счётчиков); воксели раньше (voxel_start,
## VOX_START_K по виду; круглые пятна), вдали грубее (far_coarse); тень сеткой — только у ближних, мелкие — ближе
## (shadow_k, sh_mesh_k); травы под пологом — карта полога (TerraPlantLab.set_herb_canopy).

## IM2: явная загрузка (новый class_name не виден до обновления кэша классов редактором)
const _Cards := preload("res://addons/terra/core/terra_plant_cards.gd")

const _GEN := preload("res://addons/terra/shaders/terra_flora_gen.glsl")
const _SCATTER := preload("res://addons/terra/shaders/terra_grass_scatter.glsl")
const _MAP := preload("res://addons/terra/shaders/terra_flora_map.glsl")
const _HIZ := preload("res://addons/terra/shaders/terra_flora_hiz.glsl")
const _CMAP := preload("res://addons/terra/shaders/terra_canopy_map.glsl")
const _CMIP := preload("res://addons/terra/shaders/terra_canopy_mip.glsl")
const HIZ_PER := 8                   ## групп в пакете прохода Hi-Z (terra_flora_hiz.glsl: PER)
const SLOTS := 10                    ## представлений на вариант (номер группы = вариант · SLOTS + представление)
const SLOT_NAMES := ["LOD 0", "LOD 1", "LOD 2", "воксели 0", "воксели 1", "воксели 2", "воксели 3", "воксели 4",
	"тень сеткой", "тень вокселями"]
const VOX0 := 3
const SH_MESH := 8
const SH_VOX := 9
const MOVE_EPS := 2.0                ## м — камера сдвинулась больше — перегенерация
const TURN_EPS := 2.5                ## ° — повернулась больше
const CULL_DEG := 7.0                ## ° — запас пирамиды (больше TURN_EPS)
const CULL_M := 3.0                  ## м — запас по расстоянию (больше MOVE_EPS)
const SCALE_MAX := 1.2               ## наибольший размер экземпляра (рамки групп, радиус)
const CPU_CHUNK := 64.0
const COLL_CELL := 32.0
const PARAMS_V4 := 64
const SVS := 5                       ## vec4 на вариант в таблице GPU (terra_flora_gen.glsl)
const WOODY := [TerraFloraRules.CANOPY, TerraFloraRules.UNDER, TerraFloraRules.POLE, TerraFloraRules.DEBRIS]
## Вид варианта (сводка, F3): взрослые деревья, молодые (жердняк, подрост), кусты, мёртвая древесина и камни
const KINDS := ["деревья", "жердняк", "кусты", "мёртвая древесина"]
## Множитель конца леса по виду варианта (мелкие на экране кончаются раньше: дальний лес не дороже)
const END_K := [1.0, 2.5, 3.0, 4.0]       ## конец леса × по виду (VP9: мелкие и лежащие — раньше; у валежника H — длина)
## VP9 (замер VP8 на ПК: тени растений 14–24 мс в 2K): дальность теней по виду растения — доля shadow_dist. Тень
## жердняка, кустов, валежника вдали теряется в тени полога (под кронами — тень и так), а отбрасывающих в густом лесу
## в 3–4 раза больше, чем деревьев. VP10 (замер VP9 на ПК: тени деревьев ~34 мс — ближние каскады, карточки сеток):
## жердняк 0.5 → 0.3, кусты 0.2 → 0.12, мёртвая древесина 0.12 → 0.08.
const SHADOW_K := [1.0, 0.3, 0.12, 0.08]
## VP9: дальности сеток LOD 0–1 × по виду (жердняк и кусты — под пологом и мельче: подробная сетка — ближе) и порог
## тени сеткой × по виду (тень жердняка и кустов — вокселями, кроме самых ближних). VP10: тень сеткой — только у
## ближних (деревья 1.3 → 2.2: на «Ультра» ×1.5 — до ~75 м у дуба, было ~130 м, дальше — воксели; с 3 — до 55 м — лес
## с высоты терял тени крон), жердняк 2 → 4 (~14 м), кусты 3 → 6.
## 26.11: static var (был const LOD_K) — замер lod_small: у жердняка и кустов LOD 0 → 1 переключается вдвое ближе, чем
## у деревьев (куст 3 м — в 4 м от камеры, жердь 8 м — в 12 м): смена вида прямо перед камерой (ролики walk / run).
## Замер walk2 26.11 (шаг 1.6 м/с, 12 с): с 0.5 — два скачка яркости всего кадра на 13 из 255, с 1.0 — ни одного больше
## 2.4; GPU 104 → 102 мс (шаг), 113 → 118 мс (бег) — в пределах разброса; треугольников +2 %. Было [1.0, 0.5, 0.5, 1.0].
static var lod_k := [1.0, 1.0, 1.0, 1.0]
## 27.11: ствол у карточек LOD 1 — сеткой (TerraPlantCards.add_trunk); false — карточками крест-накрест, как было
static var card_trunk_mesh := true
## 27.11: карточки ветвей (IM2) в LOD 1 — по виду варианта (деревья, жердняк, кусты, мёртвая древесина). У жердняка и
## кустов — нет: LOD 1 у них включается в 8–23 м от камеры, карточек на маленькое растение мало, и подмена кроны видна
## (снимки lodcmp, ролики walk 26.11); им — упрощённая сетка генератора (ось та же, что у LOD 0, с ядра 0.58).
static var card_kinds := [true, false, false, false]
const SH_MESH_K := [2.2, 4.0, 6.0, 1.0]
## VP10: начало вокселей × по виду (voxel_start): жердняк и подрост — под пологом, сквозь него (крупные пятна там не
## видны), их LOD 2 — 1000 деревьев в виде 1 на ПК; кусты — немного раньше.
const VOX_START_K := [1.0, 1.3, 1.15, 1.0]
## Как было в VP9 (замер veg_bench «тени как в VP9»).
const SH_MESH_K_VP9 := [1.3, 2.0, 3.0, 1.0]
const SHADOW_K_VP9 := [1.0, 0.5, 0.2, 0.12]

## Пороги высоты дерева на экране, пикс.: x — LOD 0 → 1, y — LOD 1 → 2 (× lod_scale), z — начало вокселей (не меньше;
## по первому уровню варианта — где его воксель 2 · voxel_px), w — конец леса (дальше — ничего; M2 — полог).
@export var lod_pixels := Vector4(400.0, 140.0, 45.0, 8.0):
	set(v):
		lod_pixels = v
		_regen = true
## Дальности сеток LOD 0 / 1 × («Деревья: детали»).
@export_range(0.3, 3.0, 0.05) var lod_scale := 1.0:
	set(v):
		lod_scale = v
		_regen = true
## Воксель на экране, пикс. (уровень вокселей — самый подробный, чей воксель не мельче).
@export_range(0.75, 6.0, 0.05) var voxel_px := 1.5:
	set(v):
		voxel_px = v
		_regen = true
## VP10: воксели начинаются, когда клетка первого уровня на экране — voxel_start · voxel_px (было 2: LOD 2 с карточками
## держался до 45–55 пикс.; с круглыми мягкими пятнами, terra_plant_voxel.gdshader vox_round, клетка 5 пикс. не
## видна кубами — LOD 2 кончается раньше).
@export_range(1.0, 4.0, 0.05) var voxel_start := 2.5:
	set(v):
		voxel_start = v
		_regen = true
## Дальние деревья — воксели (VP2v); выкл — сетка LOD 2 до начала вокселей, дальше леса нет.
@export var voxels := true:
	set(v):
		voxels = v
		_regen = true
		if v:
			_queue_voxels()
## IM1 (11.11): средние деревья (сетка LOD 2: 45–140 пикс.) и их тень сеткой — импостером (TerraPlantImpostor):
## атлас видов полусферы на вариант, запекается на GPU (TerraImpostorBaker), кэш на диске. Выкл — сетка LOD 2.
@export var impostors := true:
	set(v):
		impostors = v
		_dirty_tables()
		if v:
			_queue_impostors()
## 24.11, опыт (по примеру Cosmo Tree Gen: импостер вместо дерева на всей дальней дистанции — 2 треугольника): дальние
## полосы вокселей, начиная с этого уровня (0…4), рисуются импостером IM1 варианта; −1 — выкл. (воксели, как было).
## Тени — по-прежнему вокселями. Замер 11.11: полосы вокселей 2–4 — 32–42 мс, полоса импостеров — в пределах шума.
@export_range(-1, 4) var far_impostors := -1:
	set(v):
		far_impostors = v
		_dirty_tables()
## IM2: деревья LOD 1 (140–400 пикс.) — карточками главных ветвей (_Cards); выкл — сетка LOD 1.
@export var impostor_cards := true:
	set(v):
		impostor_cards = v
		_dirty_tables()
## Пиксели порогов и вокселя — у вида этой высоты (1080: в 2K и 4K — те же дальности и та же геометрия, что в 1080p;
## 0 — настоящие пиксели окна).
@export var ref_height := 1080.0:
	set(v):
		ref_height = v
		_regen = true
## Разброс границ представлений на дерево (доля: без «кольца» смены LOD).
@export_range(0.0, 0.4, 0.01) var jitter := 0.12
## Тени деревьев (группы «только тень»).
@export var cast_shadows := true:
	set(v):
		cast_shadows = v
		_regen = true
## м — тень отбрасывают деревья ближе (по горизонтали); дальше — без тени.
@export var shadow_dist := 300.0:
	set(v):
		shadow_dist = v
		_regen = true
## пикс. — дерево выше на экране отбрасывает тень сеткой LOD 2, ниже — вокселями (уровень тени варианта).
@export var shadow_mesh_px := 140.0:
	set(v):
		shadow_mesh_px = v
		_regen = true
## VP10: тень сеткой — карточку отбрасывает доля (terra_plant_leaf.gdshader shadow_keep): крона в карте теней — десятки
## слоёв, без трети карточек её тень почти та же, а заливка ближних каскадов (главная цена теней в густом лесу) меньше.
@export_range(0.2, 1.0, 0.05) var shadow_mesh_keep := 0.65:
	set(v):
		shadow_mesh_keep = v
		apply_state()
## м — пирамида шире для теней (тень дерева сбоку кадра падает в кадр).
@export var shadow_margin := 30.0
## Прореживание дальних (воксели): x — ниже этой высоты дерева на экране (пикс.; 0 — нет) остаётся доля (px / x)^z,
## не меньше y; оставшиеся — шире на 1 / √доли (покрытие полога то же, вершин меньше).
@export var far_thin := Vector3(0.0, 0.45, 1.0):
	set(v):
		far_thin = v
		_regen = true
## VP10: дальние воксели грубее — уровень по вокселю voxel_px × far_coarse у деревьев ниже far_thin.x на экране, плавно
## до × 1 к 3 · far_thin.x (вершин вдали меньше; 1 — как было).
@export_range(1.0, 2.0, 0.05) var far_coarse := 1.0:
	set(v):
		far_coarse = v
		_regen = true
## Заслон рельефом: деревья дальше occlusion_from (м), у которых луч от глаза к верху дерева проходит под рельефом
## (выборки высот, чаще у глаза), не рисуются (вид из-за холма). Hi-Z (заслон кронами) — M2.
@export var terrain_occlusion := true:
	set(v):
		terrain_occlusion = v
		_regen = true
@export var occlusion_from := 120.0
@export_range(2, 32) var occlusion_samples := 12
## м — наибольший радиус леса.
@export var max_dist := 6000.0
## Опускание дальних деревьев: x — м на м дальности, y — предел, м (рельеф вдали — грубее).
@export var sink := Vector2(0.0, 0.0)
@export var frustum_cull := true
## Коллизия стволов вокруг камеры.
@export var collision := true
@export var collision_radius := 40.0
## м — радиус пути ЦП (без RenderingDevice).
@export var cpu_radius := 160.0
## Предел экземпляров всех групп (память: 96 байт на экземпляр).
@export var max_instances := 1000000
@export_enum("Авто", "ЦП", "GPU") var mode := 0
## VP5: полог леса вдали — рельеф дальше конца леса тонируется цветом крон по их покрытию (карта по правилам на GPU,
## terra_flora_map.glsl): края леса нет. Начало тона — с ~0.55 радиуса леса, полный — у конца самого высокого вида.
@export var far_tint := true:
	set(v):
		far_tint = v
		_map_sig = ""
@export_range(0.0, 2.0, 0.05) var far_tint_strength := 1.0:
	set(v):
		far_tint_strength = v
		_map_sig = ""
## Покрытие полога: a = 1 − exp(−k · густота яруса canopy).
@export_range(0.2, 6.0, 0.1) var far_tint_k := 2.4:
	set(v):
		far_tint_k = v
		_map_sig = ""
## Карта полога: текселей на сторону и м на тексель (окно вокруг камеры).
@export var map_size := 512
@export var map_texel := 48.0
## VP9: покров земли под растениями — рельеф тонируется цветом трав и подстилки (вторая карта той же ячейки; вблизи
## тоже: просветы между травами — не голая земля). Сила (0 — нет), пятна шума (доля).
@export_range(0.0, 1.0, 0.05) var ground_tint := 0.55:
	set(v):
		ground_tint = v
		_map_sig = ""
@export_range(0.0, 1.0, 0.05) var ground_patches := 0.4:
	set(v):
		ground_patches = v
		_map_sig = ""
## Покров земли вблизи (11.11, по кадрам ПК: «под ногами земля неестественная»): ячейка карты — 48 м, вблизи тон
## гасит рисунок почвы и подстилки; тон — от ¼ этой дальности (м) до полного на ней. Вид сверху (камера выше) — полный.
@export_range(0.0, 400.0, 5.0) var ground_tint_near := 60.0:
	set(v):
		ground_tint_near = v
		_map_sig = ""
## 14.11: земля под травами — рассеянный свет × (1 − herb_ground_ao · покров трав по карте покрова): тёмное основание
## под пучками в тени полога (terra_terrain.gdshader herb_ground_ao). 0 — выкл.
@export_range(0.0, 0.9, 0.05) var herb_ground_ao := 0.5:
	set(v):
		herb_ground_ao = v
		if _map_mat != null:
			_map_mat.set_shader_parameter("herb_ground_ao", v)
## VP9: отбор закрытых (Hi-Z) — видимые группы каждый кадр по пирамиде глубины прошлого кадра (HiZEffect в
## компоновщике окружения; нет — без отбора); тени — без него. Генерация — как была (раз в MOVE_EPS / TURN_EPS).
@export var hiz := true:
	set(v):
		hiz = v
		_regen = true
## Шар дерева для Hi-Z × hiz_grow + hiz_margin м (запас: дерево не исчезает раньше, чем закрыто целиком).
@export var hiz_grow := 1.1
@export var hiz_margin := 0.3
## Запас глубины (доля): дальше самой дальней глубины блока больше чем на эту долю — закрыт.
@export var hiz_depth_eps := 0.01
## Камера прыгнула (телепорт, смена камеры, резкий поворот): дальше / больше этого от камеры кадра пирамиды — кадр без
## Hi-Z (пирамида — не этого вида).
@export var hiz_cut_move := 3.0
@export var hiz_cut_turn := 12.0
## VP10: ближний заслон — блок пирамиды, весь ближе hiz_near + hiz_near_move × сдвиг камеры (м), не отбирает: ствол или
## крона у глаза прошлого кадра при ходе вперёд уже позади (бегом 1 м за кадр при 5 кадрах/с), закрытое ими видно.
@export var hiz_near := 2.0
@export var hiz_near_move := 4.0
## IM0 (замер для импостеров): разбор закрытости деревьев в проходе Hi-Z (terra_flora_hiz.glsl: occ_frac) — только для
## замеров (hiz_occ_reset / hiz_occ_read), в игре выкл.
var hiz_occ_diag := false
## 27.11: разбор закрытости — только растения в полосах смены LOD (замер: сколько переходов уже за заслоном)
static var hiz_occ_band := false
## IM0b (замер): средние деревья (сетки LOD 0–2, воксели 0–1), закрытые не меньше этой доли, не рисуются — верхняя
## граница выигрыша их удешевления; 0 — выкл (в игре всегда 0).
var hiz_occ_drop := 0.0
## VP11: параллакс коры с самозатенением (SPOM) на сетках LOD 0 вблизи (кора стволов): x — дальность, м (0 — выкл.),
## y — сила самозатенения 0..1 (0 — только параллакс), z — шагов поиска, w — доля прямого солнца (приближение без E16:
## на стоковом Godot темнее доля цвета; на сборке Mariner — тень солнца). Солнце — sun, иначе первый видимый
## DirectionalLight3D с тенью (раз в 2 с).
var bark_pom := Vector4(0.0, 0.0, 12.0, 0.5):
	set(v):
		bark_pom = v
		_bark_dirty = true
var sun: DirectionalLight3D
## VP11 (E14b, сборка Mariner): экземпляры групп «только тень» движок делит по каскадам — каждый каскад рисует только
## деревья в своей рамке (без E14b — все тени во всех каскадах). Нет в сборке — не действует.
var shadow_cascade_cull := true:
	set(v):
		shadow_cascade_cull = v
		for g in _groups:
			if not (g as Dictionary).is_empty() and int(g.get("slot", 0)) >= SH_MESH:
				TerraEngine.set_indirect_shadow_culling(g["mm"], v)
var _bark_mats: Array = []           ## VP11: материалы коры сеток LOD 0 (параллакс)
var _bark_dirty := true
var _bark_sun := Vector3.ZERO
var _sun_find_t := -100000
## Видимость представлений (биты SLOTS; замер: без сеток / без вокселей / без теней).
var slot_mask := (1 << SLOTS) - 1:
	set(v):
		slot_mask = v
		_apply_visibility()
## VP9: какие ярусы генерировать (биты TerraFloraRules.CANOPY / UNDER / POLE / DEBRIS; замер: без подлеска, без мёртвой
## древесины).
var layer_mask := 0b11011:
	set(v):
		layer_mask = v
		_regen = true
		_cpu_version += 1
## VP10: доля дальности теней и порог тени сеткой по виду растения (по умолчанию SHADOW_K, SH_MESH_K; замер — VP9) и
## какие виды отбрасывают тень (биты KINDS; замер «без теней жердняка»).
var shadow_k: Array = SHADOW_K.duplicate():
	set(v):
		shadow_k = v
		_dirty_tables()
var sh_mesh_k: Array = SH_MESH_K.duplicate():
	set(v):
		sh_mesh_k = v
		_dirty_tables()
var shadow_kinds := 0b1111:
	set(v):
		shadow_kinds = v
		_dirty_tables()


## Доля дальности теней вида kd (0 — вид без тени).
func _shadow_share(kd: int) -> float:
	return float(shadow_k[kd]) if (shadow_kinds >> kd) & 1 == 1 else 0.0


## VP9: густота ярусов × (качество: canopy, under, herb — не здесь, pole, debris) — на GPU параметром прохода, на ЦП —
## TerraFloraRules.layer_k.
var layer_density := [1.0, 1.0, 1.0, 1.0, 1.0]:
	set(v):
		layer_density = v
		if rules != null:
			rules.layer_k = v.duplicate()
		_regen = true
		_cpu_version += 1

var forest: TerraForest
var rules: TerraFloraRules:
	set(v):
		if v == rules:
			return
		rules = v
		_setup()
## Сводка: variants, ready, vox_ready, groups (созданы), live (непустые видимые), instances (видимые деревья, чтение),
## shadow (в группах тени), by_slot [10], by_species {id: n}, draw_calls (поверхности непустых видимых групп; тень —
## без × каскадов), overflow, regens, cap (ёмкость всех групп), mesh_mb, vox_mb, build_ms (сетки и воксели — сумма по
## потокам), wall_ms (от начала до готовности всех вариантов), shown_empty (VP10: видимых пустых групп — соседей непустых
## по цепочке представлений: вызов без экземпляров).
var stats := {}
var gpu_runs := 0

var _sv: Array = []                  ## варианты: {sp, id, vi, age, vitality, seed, state, vox, H, trunk_r, crown_r, ...}
var _spv := PackedInt32Array()       ## вид правил → (первый вариант, вариантов) по 4 int
var _tasks := {}                     ## id задачи → [номер варианта, "mesh" | "vox"]
var _results := {}
var _mutex := Mutex.new()
var _t_setup := 0
var _built_ms := 0.0
var _wall_ms := -1.0
var _regen := true
var _relayout := true
var _gpu_on := false
var _gpu_failed := false
var _rd: RenderingDevice = null
var _sh_gen := RID()
var _sh_scatter := RID()
var _pl_gen := RID()
var _pl_scatter := RID()
var _sampler := RID()
var _dummy_h := RID()
var _b := {}                         ## params, rules, sv, spv, groups, counts, staging
var _gen_set := RID()
var _gen_hrid := RID()
var _groups: Array = []              ## номер группы → {} или {mesh, mat, mm, inst, cap, base, buf, cmd, surfaces, ...}
var _counts := PackedInt32Array()
var _want := PackedInt32Array()      ## желаемая ёмкость по счётчикам
var _small_t := {}                   ## номер группы → с какого времени счётчик много меньше ёмкости
var _rt_scat := []
var _ngroups := 0
var _last_cam := Transform3D()
var _last_proj := Vector4.ZERO
var _hsig := ""
var _psig := ""
var _rb_busy := false
var _rb_t := 0
var _cam_local := Vector3.ZERO
var _vk := 704.0
var _cpu_chunks := {}                ## Vector2i → {node, cam}
var _coll := {}                      ## Vector2i → StaticBody3D
var _sampler_cpu := Callable()


func _ready() -> void:
	set_notify_transform(true)


func _setup() -> void:
	_free_all()
	_sv = []
	_spv = PackedInt32Array()
	stats = {}
	if rules == null:
		return
	_t_setup = Time.get_ticks_msec()
	TerraPlantLab.prewarm_shaders()        # VP11: вариант коры E16 — в главном потоке до сборки сеток в потоках
	_bark_mats = []
	_bark_dirty = true
	_built_ms = 0.0
	_wall_ms = -1.0
	_spv.resize(rules.species.size() * 4)
	for si in rules.species.size():
		var sp: Dictionary = rules.species[si]
		_spv[si * 4] = _sv.size()
		_spv[si * 4 + 1] = 0
		if sp["form"] == "herb":
			continue
		var vs: Array = sp["variants"]
		_spv[si * 4 + 1] = vs.size()
		for vi in vs.size():
			var v: Dictionary = vs[vi]
			var young := bool(v.get("young", false))
			var kind := 3 if sp["form"] == "debris" else (2 if sp["form"] == "shrub" else (1 if young else 0))
			_sv.append({"sp": si, "id": sp["id"], "vi": vi, "age": float(v["age"]), "vitality": float(v["vitality"]),
				"seed": int(v["seed"]), "state": "wait", "vox": "none", "imp": "none", "imc": "none", "H": 10.0, "trunk_r": 0.2, "crown_r": 2.0,
				"meshes": [null, null, null], "surfaces": [0, 0, 0], "tris": [0, 0, 0], "cards": [0.0, 0.0, 0.0], "cells": [0.0, 0.0, 0.0, 0.0, 0.0],
				"vfirst": -1, "vshadow": -1, "vlevels": [], "bytes": 0, "vbytes": 0, "young": young, "kind": kind,
				"debris": str(sp.get("debris", "")), "bound": Vector2(5.0, 12.0), "place": Vector4(0.0, 0.2, 0.0, END_K[kind])})
	_groups = []
	_groups.resize(_sv.size() * SLOTS)
	for i in _groups.size():
		_groups[i] = {}
	_counts.resize(_groups.size())
	_counts.fill(0)
	_want.resize(_groups.size())
	_want.fill(0)
	_regen = true
	_relayout = true
	rules.layer_k = layer_density.duplicate()
	if is_inside_tree():
		_start_meshes()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_ENTER_TREE:
			if rules != null and _tasks.is_empty() and not _sv.is_empty() and _sv[0]["state"] == "wait":
				_start_meshes.call_deferred()
		NOTIFICATION_EXIT_TREE:
			_free_groups()
			_clear_cpu()
			_clear_collision()
		NOTIFICATION_PREDELETE:
			for id in _tasks.keys():
				WorkerThreadPool.wait_for_task_completion(id)
			_tasks.clear()
			_free_groups()
			_free_rd()
		NOTIFICATION_VISIBILITY_CHANGED:
			_apply_visibility()
			_regen = true
		NOTIFICATION_TRANSFORM_CHANGED:
			for g in _groups:
				if not (g as Dictionary).is_empty() and (g["inst"] as RID).is_valid():
					RenderingServer.instance_set_transform(g["inst"], global_transform)
			_herb_canopy_push()


# ---------------- сетки и воксели вариантов ----------------

## Параметры генератора варианта: молодые (жердняк, подрост) и кусты — LOD 0 легче (вблизи их видно меньше, чем крону
## взрослого дерева; память), мёртвая древесина — вид смерти из пресета вида (TerraPlantLab._debris_raw).
func _opts(e: Dictionary = {}) -> Dictionary:
	var o := {"death": 0, "mutation": 0}
	var k := int(e.get("kind", 0))
	if k == 0 and not e.is_empty():
		o["budget_k"] = tree_budget
	elif k == 1:
		o["budget_k"] = YOUNG_BUDGET
		o["budget_k_far"] = SMALL_FAR_BUDGET
	elif k == 2:
		o["budget_k"] = SHRUB_BUDGET
		o["budget_k_far"] = SMALL_FAR_BUDGET
	return o


## Бюджет треугольников LOD 0 × (TerraPlantLab: tris_budget): взрослые деревья (LOD 0 — только ближние ≥ 400 пикс.;
## в густом лесу их десятки, а сетки LOD 0 — ~80 % памяти варианта), молодые и кусты.
## 26.11: static var (был const) — доля бюджета треугольников LOD 0 взрослого дерева (40 000 × доля); замер tree_budget
static var tree_budget := 0.8
const YOUNG_BUDGET := 0.3
const SHRUB_BUDGET := 0.45
## LOD 1–2 жердняка и кустов × (в густом лесу их LOD 2 — сотни в кадре: в виде 1 жердняк LOD 2 — 2 млн треугольников)
const SMALL_FAR_BUDGET := 0.6


func _ckey(e: Dictionary, lod: int) -> String:
	var o := _opts(e)
	var k := TerraPlant.cache_key(e["id"], e["age"], e["vitality"], e["seed"], lod, o)
	return k + ("|b%.2f|%.2f" % [float(o["budget_k"]), float(o.get("budget_k_far", 1.0))] if o.has("budget_k") else "")


## Сетки LOD 0–2 вариантов — в фоне (уже в кэше TerraPlant — сразу). Хвоя вблизи (кисти) не нужна.
func _start_meshes() -> void:
	if rules == null or not TerraPlantLab.available():
		return
	for i in _sv.size():
		var e: Dictionary = _sv[i]
		if e["state"] != "wait":
			continue
		var all := true
		for lod in 3:
			all = all and TerraPlant._mesh_cache.has(_ckey(e, lod))
		if all:
			_variant_ready(i, {})
			continue
		e["state"] = "building"
		var spec := TerraPlantLab.spec(e["id"])
		var opts := _opts(e)
		opts["no_near_needles"] = true
		var age: float = e["age"]          # в поток — значения, не словарь варианта (его пишет главный поток)
		var vit: float = e["vitality"]
		var sd: int = e["seed"]
		var job := func() -> void:
			var t0 := Time.get_ticks_usec()
			var res := []
			for lod in 3:
				res.append(TerraPlantLab.generate_raw(spec, age, vit, sd, lod, opts))
				TerraPlantLab.prewarm_textures(spec, res[res.size() - 1])   # 24.11: атласы и массивы сетки — в потоке
			_mutex.lock()
			_results["m%d" % i] = [res, (Time.get_ticks_usec() - t0) / 1000.0]
			_mutex.unlock()
		_tasks[WorkerThreadPool.add_task(job, false, "TerraFloraTrees " + str(e["id"]))] = [i, "mesh"]


func _poll_tasks() -> void:
	if _tasks.is_empty():
		return
	var t0 := Time.get_ticks_msec()
	for id in _tasks.keys():
		if Time.get_ticks_msec() - t0 > 24:
			break               # сборка сеток и текстур — в главном потоке: не больше ~24 мс за кадр
		if not WorkerThreadPool.is_task_completed(id):
			continue
		WorkerThreadPool.wait_for_task_completion(id)
		var ti: Array = _tasks[id]
		_tasks.erase(id)
		var i: int = ti[0]
		var key := ("m%d" if ti[1] == "mesh" else "v%d") % i
		_mutex.lock()
		var r = _results.get(key)
		_results.erase(key)
		_mutex.unlock()
		if r == null or i >= _sv.size():
			continue
		_built_ms += float(r[1])
		if ti[1] == "mesh":
			_finish_meshes(i, r[0])
		else:
			_finish_voxels(i, r[0])


func _finish_meshes(i: int, res: Array) -> void:
	var e: Dictionary = _sv[i]
	var t0 := Time.get_ticks_usec()
	var spec := TerraPlantLab.spec(e["id"])
	for lod in 3:
		var raw: Dictionary = res[lod]
		if raw.is_empty():
			continue
		var m := TerraPlantLab.finish(spec, raw, e["age"], e["vitality"], e["seed"], _opts(e))
		TerraPlant._mesh_cache[_ckey(e, lod)] = {"mesh": m["mesh"], "stats": m["stats"], "root_lines": [],
			"limb_lines": m.get("limb_lines", []), "params": m.get("params", {}), "near": {}}
	_built_ms += (Time.get_ticks_usec() - t0) / 1000.0
	_variant_ready(i, res[0] if not (res[0] as Dictionary).is_empty() else {})


## Сетки варианта готовы (кэш TerraPlant): размеры, поверхности; воксели — в фоне (raw0 — массивы LOD 0, если есть).
func _variant_ready(i: int, raw0: Dictionary) -> void:
	var e: Dictionary = _sv[i]
	var bytes := 0
	for lod in 3:
		var c = TerraPlant._mesh_cache.get(_ckey(e, lod))
		if c == null:
			e["state"] = "failed"
			_mark_wall()
			return
		var m: Mesh = c["mesh"]
		var st: Dictionary = c["stats"]
		TerraEngine.strip_fringe(m, lod)        # 25.11: кайма листвы — только у ближних LOD
		e["meshes"][lod] = m
		e["surfaces"][lod] = m.get_surface_count()
		e["tris"][lod] = int(st.get("tris", 0))
		e["cards"][lod] = float(st.get("card_area_drawn", st.get("card_area", 0.0)))     # VP10: по форме карточек
		bytes += int(st.get("verts", 0)) * 104 + int(st.get("tris", 0)) * 12
		if lod == 0:
			_collect_bark(m)
			e["H"] = maxf(0.3, float(st.get("height", 10.0)))
			e["trunk_r"] = float(st.get("trunk_radius", 0.2))
			e["crown_r"] = float(st.get("crown_radius", 2.0))
			_place_of(e, m.get_aabb(), st)
			e["crown"] = _crown_of(e, m)
	e["bytes"] = bytes
	e["state"] = "ready"
	e["raw0"] = raw0
	_dirty_tables()
	_clear_collision()          # стволы — заново (у клеток, собранных раньше, этого варианта не было)
	if voxels:
		_start_voxels(i)
	if impostors:
		_start_impostor(i)
		_start_cards(i)
	_mark_wall()


# ---------------- IM1: импостеры ----------------

var _imp_baker: TerraImpostorBaker
var _imp_jobs := {}            ## номер задачи запекания → [вариант, ключ кэша]
var _imc_wait: Array = []          ## IM2: варианты в очереди карточек [номер, ключ кэша, ключи]
var _imc_inflight := 0
var _win_check_ms := 0


func _queue_impostors() -> void:
	for i in _sv.size():
		if _sv[i]["state"] == "ready":
			_start_impostor(i)
			_start_cards(i)


## Импостер варианта: из памяти, с диска или в очередь запекания (деревья, жердняк, кусты; не камни и валежник).
func _start_impostor(i: int) -> void:
	var e: Dictionary = _sv[i]
	if e["imp"] != "none":
		return
	var m0: Mesh = e["meshes"][0]
	# без RenderingDevice (headless, Compatibility) запекать нечем — сетка LOD 2
	if m0 == null or int(e["kind"]) == 3 or e["meshes"][2] == null or RenderingServer.get_rendering_device() == null:
		e["imp"] = "no"
		return
	var mats := []
	for s in m0.get_surface_count():
		mats.append(m0.surface_get_material(s))
	var keys := TerraPlantImpostor.keys_for(mats)
	var ck := TerraPlantImpostor.cache_key(_ckey(e, 0), keys)
	var cv = TerraPlantLab.cache_load("imp", ck)
	if cv is Dictionary and (cv as Dictionary).has("t0"):
		var baked := {"t0": [], "t1": [], "sphere": cv["sphere"], "keys": cv["keys"]}
		for a in cv["t0"]:
			baked["t0"].append(TerraPlantLab._img_unpack(a))
		for a in cv["t1"]:
			baked["t1"].append(TerraPlantLab._img_unpack(a))
		if not (baked["t0"] as Array).has(null) and not (baked["t1"] as Array).has(null):
			_impostor_ready(i, baked)
			return
	if not is_inside_tree():
		return
	if _imp_baker == null:
		_imp_baker = TerraImpostorBaker.new()
		_imp_baker.name = "ImpostorBaker"
		add_child(_imp_baker, false, Node.INTERNAL_MODE_BACK)
		_imp_baker.baked.connect(_on_impostor_baked)
	e["imp"] = "building"
	_imp_jobs[_imp_baker.bake(m0, keys)] = [i, ck]


## IM2: карточки ветвей вместо сетки LOD 1 (_Cards): из кэша на диске или в очередь запекания.
func _start_cards(i: int) -> void:
	var e: Dictionary = _sv[i]
	if e.get("imc", "none") != "none":
		return
	var m0: Mesh = e["meshes"][0]
	if m0 == null or not bool(card_kinds[int(e["kind"])]) or e["meshes"][1] == null or RenderingServer.get_rendering_device() == null:
		e["imc"] = "no"
		return
	var mats := []
	for s in m0.get_surface_count():
		mats.append(m0.surface_get_material(s))
	var keys := TerraPlantImpostor.keys_for(mats)
	var ck := "%s|cards%d|%d" % [TerraPlantImpostor.cache_key(_ckey(e, 0), keys), _Cards.VERSION, _Cards.SIZE]
	var cv = TerraPlantLab.cache_load("impc", ck)
	if cv is Dictionary and (cv as Dictionary).has("t0") and (cv as Dictionary).has("mesh"):
		var baked := {"t0": [], "t1": [], "keys": cv["keys"], "mesh": cv["mesh"]}
		for a in cv["t0"]:
			baked["t0"].append(TerraPlantLab._img_unpack(a))
		for a in cv["t1"]:
			baked["t1"].append(TerraPlantLab._img_unpack(a))
		if not (baked["t0"] as Array).has(null) and not (baked["t1"] as Array).has(null):
			_cards_ready(i, baked)
			return
	if not is_inside_tree():
		return
	# в очередь: кусты и сетки запекания — по одному варианту за раз (12.11: подготовка всех вариантов сразу съела
	# память стенда)
	e["imc"] = "building"
	_imc_wait.append([i, ck, keys])


## IM2: следующий вариант из очереди карточек — когда запекается не больше одного.
func _pump_cards() -> void:
	while _imc_inflight < 1 and not _imc_wait.is_empty():
		var jb: Array = _imc_wait.pop_front()
		var i: int = jb[0]
		if i >= _sv.size():
			continue
		var e: Dictionary = _sv[i]
		if e.get("imc") != "building" or e["meshes"][0] == null:
			continue
		var prep: Dictionary = _Cards.prepare(e["meshes"][0])
		if prep.is_empty():
			e["imc"] = "no"
			_mark_wall()
			continue
		if _imp_baker == null:
			_imp_baker = TerraImpostorBaker.new()
			_imp_baker.name = "ImpostorBaker"
			add_child(_imp_baker, false, Node.INTERNAL_MODE_BACK)
			_imp_baker.baked.connect(_on_impostor_baked)
		_imc_inflight += 1
		_imp_jobs[_imp_baker.bake_items(prep["items"], prep["cam"], _Cards.SIZE, jb[2])] = [i, jb[1], prep["mesh"]]


## Время года ушло за окно ключей импостеров / карточек (season_window) — перегрузить из кэша на диске (до 4 вариантов
## за кадр).
func _season_windows() -> void:
	var t := Time.get_ticks_msec()
	if t - _win_check_ms < 1000:
		return
	_win_check_ms = t
	var s := _season()
	var n := 0
	for i in _sv.size():
		var e: Dictionary = _sv[i]
		if e.get("imp") == "ready" and (e.get("imp_keys", []) as Array).size() > 2 \
				and TerraPlantImpostor.season_window(e["imp_keys"], s) != e.get("imp_win"):
			e["imp"] = "none"
			_start_impostor(i)
			n += 1
		if e.get("imc") == "ready" and (e.get("imc_keys", []) as Array).size() > 2 \
				and TerraPlantImpostor.season_window(e["imc_keys"], s) != e.get("imc_win"):
			e["imc"] = "none"
			_start_cards(i)
			n += 1
		if n >= 4:
			_win_check_ms = 0
			return


func _cards_ready(i: int, baked: Dictionary) -> void:
	var e: Dictionary = _sv[i]
	var m0: Mesh = e["meshes"][0]
	baked["sphere"] = TerraPlantImpostor.sphere_of(m0)
	var win := TerraPlantImpostor.season_window(baked["keys"], _season())
	e["imc_keys"] = baked["keys"]
	e["imc_win"] = win
	var built := TerraPlantImpostor.build(baked, true, win)
	if built.is_empty():
		e["imc"] = "no"
		_mark_wall()
		return
	var mats := []
	for s in m0.get_surface_count():
		mats.append(m0.surface_get_material(s))
	e["imc_mat"] = _Cards.material(built, mats)
	e["imc_mesh"] = _Cards.mesh_from(baked["mesh"])
	e["imc_trunk"] = false
	# 27.11: ствол LOD 1 — сеткой (треугольники ствола сетки LOD 1), а не двумя карточками крест-накрест
	if card_trunk_mesh and e["meshes"][1] != null:
		var tm: ArrayMesh = _Cards.mesh_from(baked["mesh"], true)
		tm.surface_set_material(0, e["imc_mat"])
		if _Cards.add_trunk(tm, e["meshes"][1]) > 0:
			e["imc_mesh"] = tm
			e["imc_trunk"] = true
	e["imc"] = "ready"
	_dirty_tables()
	_mark_wall()


func _on_impostor_baked(id: int, res: Dictionary) -> void:
	var job: Array = _imp_jobs.get(id, [])
	_imp_jobs.erase(id)
	if job.is_empty() or int(job[0]) >= _sv.size():
		return
	var cards := job.size() > 2
	var pk := {"t0": [], "t1": [], "sphere": res["sphere"], "keys": res["keys"]}
	for img in res["t0"]:
		pk["t0"].append(TerraPlantLab._img_pack(img))
	for img in res["t1"]:
		pk["t1"].append(TerraPlantLab._img_pack(img))
	if cards:
		pk["mesh"] = job[2]
		res["mesh"] = job[2]
	TerraPlantLab.cache_save("impc" if cards else "imp", job[1], pk)
	if cards:
		_imc_inflight = maxi(0, _imc_inflight - 1)
		_cards_ready(int(job[0]), res)
	else:
		_impostor_ready(int(job[0]), res)


func _impostor_ready(i: int, baked: Dictionary) -> void:
	var e: Dictionary = _sv[i]
	var win := TerraPlantImpostor.season_window(baked["keys"], _season())
	e["imp_keys"] = baked["keys"]
	e["imp_win"] = win
	var built := TerraPlantImpostor.build(baked, true, win)
	if built.is_empty():
		e["imp"] = "no"
		_mark_wall()
		return
	var m0: Mesh = e["meshes"][0]
	var mats := []
	for s in m0.get_surface_count():
		mats.append(m0.surface_get_material(s))
	e["imp_mesh"] = TerraPlantImpostor.quad_mesh(built["sphere"])
	e["imp_mat"] = TerraPlantImpostor.material(built, mats)
	e["ibytes"] = int(built["bytes"])
	e["imp"] = "ready"
	_dirty_tables()
	_mark_wall()


## Шар отсечения варианта (центр по высоте, радиус — при размере 1: рамка сетки LOD 0 при любом повороте вокруг
## вертикали) и посадка: опускание (м), опускание на уклон (м на единицу уклона: нижний край ствола на склоне),
## наклон по земле (0..1), множитель конца леса (END_K по виду).
func _place_of(e: Dictionary, ab: AABB, st: Dictionary) -> void:
	var cy := ab.get_center().y
	var rh := 0.0
	for cx in [ab.position.x, ab.end.x]:
		for cz in [ab.position.z, ab.end.z]:
			rh = maxf(rh, Vector2(cx, cz).length())
	e["bound"] = Vector2(cy, Vector2(rh, 0.5 * ab.size.y).length() + 0.05)
	var tr := float(st.get("trunk_radius", 0.2))
	var top := float(st.get("top", ab.end.y))
	var pl := Vector4(0.0, tr, 0.0, END_K[int(e["kind"])])
	match str(e.get("debris", "")):
		"log":
			pl = Vector4(0.25 * tr, 0.0, 1.0, pl.w)
		"branches":
			pl = Vector4(0.1, 0.0, 1.0, pl.w)
		"rock":
			pl = Vector4(0.18 * top, 0.35 * tr, 0.4, pl.w)
		"stump":
			pl = Vector4(0.04, tr, 0.0, pl.w)
	if int(e["kind"]) == 2:
		pl.x = 0.03
		pl.y = 0.1
	e["place"] = pl


func _queue_voxels() -> void:
	for i in _sv.size():
		if _sv[i]["state"] == "ready":
			_start_voxels(i)


func _start_voxels(i: int) -> void:
	var e: Dictionary = _sv[i]
	if e["vox"] != "none":
		return
	if not TerraPlantVoxels.available():
		# VP10b: без вокселизатора (terracore) — вокселей у варианта не будет: «нет», а не «ждёт» (иначе лес вечно
		# «строится»: is_idle и build_pending ждали бы их)
		e["vox"] = "no"
		_mark_wall()
		return
	var ck0 := _ckey(e, 0)
	if TerraPlantVoxels.cache.has(ck0):
		_voxels_ready(i, TerraPlantVoxels.cache[ck0])
		return
	var m0: Mesh = e["meshes"][0]
	if m0 == null:
		return
	# VP9: воксели варианта — из кэша на диске (TerraPlantLab.cache_*: вид, вариант, параметры вокселей, версия)
	var vk := _vox_key(e)
	var cv = TerraPlantLab.cache_load("vox", vk)
	if cv is Dictionary and not (cv as Dictionary).is_empty():
		e["vox"] = "building"
		e.erase("raw0")
		_finish_voxels(i, cv)
		return
	e["vox"] = "building"
	var atl := TerraPlantVoxels.atlas_inputs(TerraPlantVoxels.mesh_materials(m0))
	var spec := TerraPlantLab.spec(e["id"])
	var raw0: Dictionary = e.get("raw0", {})
	e.erase("raw0")
	var opts := _opts(e)
	opts["no_near_needles"] = true
	var age: float = e["age"]
	var vit: float = e["vitality"]
	var sd: int = e["seed"]
	var job := func() -> void:
		var t0 := Time.get_ticks_usec()
		var raw: Dictionary = raw0 if not raw0.is_empty() else TerraPlantLab.generate_raw(spec, age, vit, sd, 0, opts)
		var vx := TerraPlantVoxels.voxelize(TerraPlantVoxels.surfaces_input(raw, atl))
		if not vx.is_empty():
			TerraPlantLab.cache_save("vox", vk, vx)
		_mutex.lock()
		_results["v%d" % i] = [vx, (Time.get_ticks_usec() - t0) / 1000.0]
		_mutex.unlock()
	_tasks[WorkerThreadPool.add_task(job, false, "TerraFloraTrees voxels " + str(e["id"]))] = [i, "vox"]


## Ключ кэша вокселей варианта: пресет вида, вариант (возраст, жизненность, зерно, параметры генератора), вокселизация.
func _vox_key(e: Dictionary) -> String:
	return "%s|%s|%d|%d" % [JSON.stringify(TerraPlantLab.spec(e["id"])), _ckey(e, 0), TerraPlantVoxels.RES, TerraPlantVoxels.LEVELS]


func _finish_voxels(i: int, vx: Dictionary) -> void:
	var e: Dictionary = _sv[i]
	if vx.is_empty() or e["meshes"][0] == null:
		e["vox"] = "no"
		_dirty_tables()
		_mark_wall()
		return
	var t0 := Time.get_ticks_usec()
	var tr2: int = e["tris"][2]
	var built := TerraPlantVoxels.build(vx, TerraPlantVoxels.mesh_materials(e["meshes"][0]), tr2 * 4 if tr2 > 0 else 0)
	TerraPlantVoxels.cache[_ckey(e, 0)] = built
	_built_ms += (Time.get_ticks_usec() - t0) / 1000.0
	_voxels_ready(i, built)


func _voxels_ready(i: int, built: Dictionary) -> void:
	var e: Dictionary = _sv[i]
	var lv: Array = built.get("levels", [])
	var first := TerraPlantVoxels.first_level(lv, int(e["tris"][2]), 1.0)
	e["vlevels"] = lv
	e["vfirst"] = first
	e["vshadow"] = mini(lv.size() - 1, maxi(first, 3)) if first >= 0 else -1
	e["vbytes"] = int(built.get("bytes", 0))
	var cells := [0.0, 0.0, 0.0, 0.0, 0.0]
	for k in mini(5, lv.size()):
		if lv[k].get("material") != null:
			cells[k] = float(lv[k]["cell"])
	e["cells"] = cells
	e["vox"] = "ready" if first >= 0 else "no"
	_dirty_tables()
	_mark_wall()


## Всё построено (сетки и воксели всех вариантов) — время от начала сборки (сводка: wall_ms; VP10b: и когда последний
## вариант остался без вокселей).
func _mark_wall() -> void:
	if _all_ready() and _wall_ms < 0.0:
		_wall_ms = Time.get_ticks_msec() - _t_setup


## VP10b: что ещё строится (veg_bench ждёт, пока всё 0, перед замером: на холодном кэше сборка — минуты, и фазы шли
## при подходящих вокселях): {meshes — вариантов без сеток, voxels — готовых вариантов без вокселей (воксели вкл.),
## tasks — задач в потоках}. Воксели, поставленные позже (_queue_voxels: включили воксели), — тоже задачи.
func build_pending() -> Dictionary:
	var out := {"meshes": 0, "voxels": 0, "impostors": 0, "tasks": _tasks.size()}
	for e in _sv:
		if e["state"] == "wait" or e["state"] == "building":
			out["meshes"] += 1
		elif voxels and e["state"] == "ready" and (e["vox"] == "none" or e["vox"] == "building"):
			out["voxels"] += 1
		if impostors and e["state"] == "ready" and (e.get("imp", "") == "building" or e.get("imc", "") == "building"):
			out["impostors"] += 1
	return out


func _all_ready() -> bool:
	for e in _sv:
		if e["state"] == "wait" or e["state"] == "building":
			return false
		if voxels and e["state"] == "ready" and (e["vox"] == "none" or e["vox"] == "building"):
			return false
		if impostors and e["state"] == "ready" and (e.get("imp", "") == "building" or e.get("imc", "") == "building"):
			return false
	return true


func _dirty_tables() -> void:
	_tables_dirty = true
	_relayout = true
	_regen = true
	_cpu_version += 1           # путь ЦП: куски — заново (готовы новые варианты)


var _tables_dirty := true
var _rules_sig := ""
var _cut_ver := 0


## Готово ли: сетки (и воксели, если включены) всех вариантов, первая генерация и ёмкости групп устоялись.
func is_idle() -> bool:
	if rules == null or _sv.is_empty():
		return true
	if not _tasks.is_empty() or not _all_ready():
		return false
	if _gpu_on:
		return not _relayout and not _regen and not _rb_busy and gpu_runs > 0
	return _cpu_pending == 0


# ---------------- кадр ----------------

func _process(_dt: float) -> void:
	TerraTime.tick()
	if rules == null or not is_inside_tree():
		return
	_poll_tasks()
	if impostors:
		_pump_cards()
		_season_windows()
	var cam := _camera()
	if cam == null:
		return
	var inv := global_transform.affine_inverse()
	var cxf := inv * cam.global_transform
	_cam_local = cxf.origin
	_vk = view_k(cam)
	if collision:
		_collision_update(cxf.origin)
	elif not _coll.is_empty():
		_clear_collision()
	var want_gpu := _want_gpu()
	if want_gpu != _gpu_on:
		_free_groups()
		_clear_cpu()
		_gpu_on = want_gpu
		_relayout = true
		_regen = true
	if _gpu_on:
		_gpu_update(cam, cxf)
	else:
		_cpu_update(cxf.origin)
	_bark_update()
	_update_stats()


## VP11: материалы коры сетки LOD 0 — в список параллакса (шейдер коры, в том числе вариант E16).
func _collect_bark(m: Mesh) -> void:
	for si in m.get_surface_count():
		var mat := m.surface_get_material(si) as ShaderMaterial
		if mat != null and TerraEngine.shader_file(mat.shader) == "terra_plant_bark.gdshader" and not mat in _bark_mats:
			_bark_mats.append(mat)
			_bark_dirty = true


## VP11: параметры параллакса коры и направление на солнце — в материалы LOD 0 (при изменении: солнце — от 0.1°).
func _bark_update() -> void:
	var on := bark_pom.x > 0.0
	var d := _bark_sun
	if on and bark_pom.y > 0.0:
		if (sun == null or not is_instance_valid(sun)) and Time.get_ticks_msec() - _sun_find_t > 2000:
			_sun_find_t = Time.get_ticks_msec()
			sun = TerraEngine.find_sun(get_tree().current_scene if get_tree().current_scene != null else get_tree().root)
		if sun != null and is_instance_valid(sun):
			d = TerraEngine.to_sun(sun)
	if not _bark_dirty and (not on or d.dot(_bark_sun) > 0.999998):
		return
	_bark_dirty = false
	_bark_sun = d
	var bp := bark_pom
	if sun != null and is_instance_valid(sun) and not sun.is_visible_in_tree():
		bp.w = 0.0
	for mat in _bark_mats:
		(mat as ShaderMaterial).set_shader_parameter("bark_pom", bp if on else Vector4(0.0, 0.0, bp.z, bp.w))
		(mat as ShaderMaterial).set_shader_parameter("bark_sun", d if d != Vector3.ZERO else Vector3.UP)


## Пикселей на «м высоты / м дальности» у камеры (TerraPlant.camera_view_k), приведённые к виду высотой ref_height.
func view_k(cam: Camera3D) -> float:
	var vk := TerraPlant.camera_view_k(cam)
	if ref_height > 0.0 and cam != null and cam.is_inside_tree():
		var h := cam.get_viewport().get_visible_rect().size.y
		if h >= 2.0:
			vk *= ref_height / h
	return vk


func _want_gpu() -> bool:
	if mode == 1 or _gpu_failed:
		return false
	return RenderingServer.get_rendering_device() != null


func gpu_active() -> bool:
	return _gpu_on


func _camera() -> Camera3D:
	if Engine.is_editor_hint():
		var ei = Engine.get_singleton(&"EditorInterface")
		if ei != null:
			var vp: SubViewport = ei.get_editor_viewport_3d(0)
			if vp != null and vp.get_camera_3d() != null:
				return vp.get_camera_3d()
	return get_viewport().get_camera_3d() if get_viewport() != null else null


func _terrain() -> TerraTerrain:
	return forest.terrain() if forest != null else null


## Начало мира (TerraOrigin): мир = локальные + начало.
func _origin() -> Vector3:
	var t := _terrain()
	var org: TerraOrigin = t.origin if t != null else null
	return Vector3(org.origin_x, org.origin_y, org.origin_z) if org else Vector3.ZERO


func _world() -> TerraWorld:
	var t := _terrain()
	return t.world if t != null else null


func _water_level() -> float:
	var t := _terrain()
	return t.water_level if t != null else -100000.0


## Время года и ветер леса — всем группам и кускам.
func apply_state() -> void:
	for g in _groups:
		if not (g as Dictionary).is_empty() and (g["inst"] as RID).is_valid():
			_set_state(g["inst"], g.get("slot", 0) == SH_MESH, bool(g.get("still", false)))
	for k in _cpu_chunks:
		var n: Node = _cpu_chunks[k]["node"]
		if is_instance_valid(n):
			for mi in n.get_children():
				var still := int(_sv[int(mi.get_meta(&"sv", 0))]["kind"]) == 3
				TerraPlant.set_instance_state(mi, {"season": _season(), "wind": 0.0 if still else _wind()})


func _season() -> float:
	return forest.season if forest != null else 0.55


func _wind() -> float:
	return forest.wind if forest != null else 0.25


func _set_state(inst: RID, shadow_mesh := false, still := false) -> void:
	RenderingServer.instance_geometry_set_shader_parameter(inst, &"plant_state", Vector4(1.0, _season(), 0.0, 0.0))
	RenderingServer.instance_geometry_set_shader_parameter(inst, &"plant_wind", Vector4(1.0, 0.0, 0.0 if still else _wind(), 0.4))
	if shadow_mesh:
		RenderingServer.instance_geometry_set_shader_parameter(inst, &"leaf_scale", TerraPlant.SHADOW_LEAF_SCALE[2])
		RenderingServer.instance_geometry_set_shader_parameter(inst, &"shadow_keep", shadow_mesh_keep)


# ---------------- общее: представления ----------------

## Порог начала вокселей варианта (пикс. высоты дерева): клетка первого уровня — voxel_start · voxel_px на экране.
func _pv(e: Dictionary) -> float:
	var f: int = e["vfirst"]
	if not voxels or e["vox"] != "ready" or f < 0:
		return lod_pixels.z
	return maxf(lod_pixels.z, voxel_start * float(VOX_START_K[int(e["kind"])]) * voxel_px * float(e["H"])
		/ maxf(1e-3, float(e["cells"][f])))


## Воксель на экране для выбора уровня у дерева высотой hk пикс. (как terra_flora_gen.glsl): вдали — грубее.
func _vpx(hk: float) -> float:
	if far_coarse <= 1.0 or far_thin.x <= 0.0:
		return voxel_px
	return voxel_px * lerpf(far_coarse, 1.0, smoothstep(far_thin.x, 3.0 * far_thin.x, hk))


## Представление дерева (как в terra_flora_gen.glsl): номер представления или −1; d — до середины дерева.
func rep_for(e: Dictionary, s: float, d: float, jit: float) -> int:
	var hk := float(e["H"]) * s * _vk / maxf(d, 0.1) * jit
	var vox: bool = voxels and e["vox"] == "ready" and int(e["vfirst"]) >= 0
	var pv := _pv(e)
	var pend := _pend(e, vox, pv)
	if hk < pend:
		return -1
	var ls := lod_scale * float(lod_k[int(e["kind"])])
	if hk * ls >= lod_pixels.x:
		return 0
	if hk * ls >= lod_pixels.y:
		return 1
	if hk >= pv:
		return 2
	if not vox:
		return -1
	var lv: int = e["vfirst"]
	var nl: int = (e["vlevels"] as Array).size()
	var vpx := _vpx(hk)
	while lv < nl - 1 and float(e["cells"][lv]) * s * _vk / maxf(d, 0.1) < vpx:
		lv += 1
	return VOX0 + lv


## Конец леса варианта, пикс. высоты на экране (как в terra_flora_gen.glsl): с вокселями — lod_pixels.w × множитель
## вида (мелкие — раньше; не раньше начала вокселей), без них — начало вокселей.
func _pend(e: Dictionary, vox: bool, pv: float) -> float:
	return minf(lod_pixels.w * float((e["place"] as Vector4).w), pv) if vox else pv


## 27.11: плавная смена LOD 0 ↔ 1: полоса перехода, доля высоты дерева на экране (±; 0 — резко, как было). В полосе
## дерево рисуют оба представления: листья LOD 0 выпадают по одному, карточки / листья LOD 1 появляются
## (terra_flora_gen.glsl, terra_plant.gdshaderinc: plant_lod_blend). Только путь GPU.
static var lod_band := 0.18
## 27.11: подробнее по взгляду: в конусе ±23° от направления взгляда пороги сеток LOD 0, 1 и импостера — как для
## дерева в (1 + lod_focus) раз выше на экране (LOD 0 дальше), к ±57° — до × 0.8 (terra_flora_gen.glsl). 0 — нет.
static var lod_focus := 0.35        # 0.8 — замер walk_f3: +18 млн треугольников, GPU 126 → 180 мс


## Дальность конца представления slot варианта (м; для рамок групп и радиуса прохода).
func _slot_reach(e: Dictionary, slot: int) -> float:
	var k := float(e["H"]) * SCALE_MAX * _vk * (1.0 + jitter)
	var vox: bool = voxels and e["vox"] == "ready" and int(e["vfirst"]) >= 0
	var pv := _pv(e)
	var far := k / maxf(0.5, _pend(e, vox, pv))
	match slot:
		0: return minf(far, k * lod_scale * float(lod_k[int(e["kind"])]) * 1.6 * (1.0 + lod_focus) / maxf(1.0, lod_pixels.x))
		1: return minf(far, k * lod_scale * float(lod_k[int(e["kind"])]) * 1.6 * (1.0 + lod_focus) / maxf(1.0, lod_pixels.y))
		2: return minf(far, k / maxf(0.5, pv))
		SH_MESH, SH_VOX: return minf(shadow_dist * _shadow_share(int(e["kind"])), far) + float(e["H"]) * SCALE_MAX
	var lv := slot - VOX0
	var nl: int = (e["vlevels"] as Array).size()
	if lv >= nl - 1:
		return far
	return minf(far, float(e["cells"][lv]) * SCALE_MAX * _vk / maxf(0.1, voxel_px))


## Сетка и материал группы (вариант × представление): [Mesh, Material или null] или [] — нет такого представления.
func _slot_res(e: Dictionary, slot: int) -> Array:
	if e["state"] != "ready":
		return []
	if (slot == 2 or slot == SH_MESH) and impostors and e.get("imp") == "ready":
		return [e["imp_mesh"], e["imp_mat"]]          # IM1: импостер вместо сетки LOD 2 (и её тени)
	if slot == 1 and impostors and impostor_cards and e.get("imc") == "ready":
		# IM2: карточки ветвей вместо сетки LOD 1; со стволом сеткой материалы — на поверхностях (без общего)
		return [e["imc_mesh"], null if e.get("imc_trunk", false) else e["imc_mat"]]
	if slot <= 2:
		return [e["meshes"][slot], null] if e["meshes"][slot] != null else []
	if slot == SH_MESH:
		return [e["meshes"][2], null] if e["meshes"][2] != null else []
	if far_impostors >= 0 and slot >= VOX0 + far_impostors and slot < SH_MESH and impostors and e.get("imp") == "ready":
		return [e["imp_mesh"], e["imp_mat"]]          # опыт 24.11: дальние полосы — импостером
	if e["vox"] != "ready":
		return []
	var lv := slot - VOX0 if slot < SH_MESH else int(e["vshadow"])
	if lv < int(e["vfirst"]) or lv < 0 or lv >= (e["vlevels"] as Array).size():
		return []
	var L: Dictionary = e["vlevels"][lv]
	if L.get("material") == null:
		return []
	return [L["mesh"], L["material"]]


# ======================= GPU =======================

func _gpu_update(cam: Camera3D, cxf: Transform3D) -> void:
	if not _gpu_init():
		return
	if _sv.is_empty():
		return
	var t := _terrain()
	var gh: TerraGpuHeights = null
	var hrid := RID()
	if t != null and t.world != null:
		if t.renderer == null or t.renderer.gpu == null or not t.renderer.gpu.use_rd:
			return
		gh = t.renderer.gpu
		hrid = (gh.get_texture() as Texture2DArrayRD).texture_rd_rid
	if rules.signature() != _rules_sig or rules.cut_version != _cut_ver:
		_rules_sig = rules.signature()
		_cut_ver = rules.cut_version
		_tables_dirty = true
		_regen = true
	if _tables_dirty:
		_tables_dirty = false
		_gpu_tables()
	# VP10: перестройка групп — не ждёт счётчиков прошлого прохода (при ходьбе проход идёт каждые 2 м, и ожидание
	# откладывало ёмкость на секунды: деревья, перешедшие в полную группу, не рисовались). Счётчики, пришедшие после
	# перестройки, верны: номер группы (вариант × представление) не меняется.
	if _relayout:
		_relayout = false
		_gpu_layout()
	var org := _origin()
	_map_update(gh, hrid, org, cxf.origin)
	_canopy_update(gh, hrid, org, cxf.origin)
	if not is_visible_in_tree():
		return
	var hs := "%d|%d|%.3f|%.3f|%.3f|%.3f" % [hrid.get_id(), gh.blits if gh else -1, org.x, org.y, org.z, _water_level()]
	if hs != _hsig:
		_hsig = hs
		_regen = true
	var psig := "%s|%s|%.3f|%.3f|%s|%s|%.1f|%.1f|%.1f|%.2f|%s|%s|%s|%s" % [lod_pixels, lod_scale, voxel_px, jitter, voxels,
		cast_shadows, shadow_dist, shadow_mesh_px, shadow_margin, max_dist, sink, frustum_cull, rules.signature(),
		str(far_thin) + str(terrain_occlusion) + str(occlusion_from) + str(occlusion_samples) + str(voxel_start) + str(far_coarse)]
	if psig != _psig:
		_psig = psig
		_regen = true
	var vs := cam.get_viewport().get_visible_rect().size if cam.get_viewport() else Vector2(16, 9)
	var proj := Vector4(cam.fov, vs.x / maxf(1.0, vs.y), float(cam.projection), float(cam.keep_aspect))
	var moved := cxf.origin.distance_to(_last_cam.origin) > MOVE_EPS \
		or rad_to_deg((-cxf.basis.z).angle_to(-_last_cam.basis.z)) > TURN_EPS \
		or rad_to_deg(cxf.basis.x.angle_to(_last_cam.basis.x)) > TURN_EPS or proj != _last_proj
	# ждём счётчики прошлого прохода (ёмкости), если камера не сдвинулась
	if (moved or _regen) and not (_rb_busy and not moved):
		_last_cam = cxf
		_last_proj = proj
		_regen = false
		_gpu_run(cam, cxf, gh, hrid, org)
	_hiz_update(cam)


func _gpu_init() -> bool:
	if _rd != null:
		return true
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		_gpu_failed = true
		return false
	var ok := [true]
	RenderingServer.call_on_render_thread(_rt_init.bind(ok))
	RenderingServer.force_sync()
	if not ok[0]:
		push_warning("TerraFloraTrees: compute-шейдеры деревьев не собрались — путь ЦП")
		_gpu_failed = true
		_rd = null
		return false
	return true


func _rt_init(ok: Array) -> void:
	var sg: RDShaderSPIRV = _GEN.get_spirv()
	var ss: RDShaderSPIRV = _SCATTER.get_spirv()
	if sg.compile_error_compute != "" or ss.compile_error_compute != "":
		push_error("terra_flora: %s %s" % [sg.compile_error_compute, ss.compile_error_compute])
		ok[0] = false
		return
	_sh_gen = _rd.shader_create_from_spirv(sg, "terra_flora_gen")
	_sh_scatter = _rd.shader_create_from_spirv(ss, "terra_flora_scatter")
	if not _sh_gen.is_valid() or not _sh_scatter.is_valid():
		ok[0] = false
		return
	_pl_gen = _rd.compute_pipeline_create(_sh_gen)
	_pl_scatter = _rd.compute_pipeline_create(_sh_scatter)
	var sm: RDShaderSPIRV = _MAP.get_spirv()
	if sm.compile_error_compute == "":
		_sh_map = _rd.shader_create_from_spirv(sm, "terra_flora_map")
		if _sh_map.is_valid():
			_pl_map = _rd.compute_pipeline_create(_sh_map)
	else:
		push_error("terra_flora_map: %s" % sm.compile_error_compute)
	var sz: RDShaderSPIRV = _HIZ.get_spirv()
	if sz.compile_error_compute == "":
		_sh_hiz = _rd.shader_create_from_spirv(sz, "terra_flora_hiz")
		if _sh_hiz.is_valid():
			_pl_hiz = _rd.compute_pipeline_create(_sh_hiz)
	else:
		push_error("terra_flora_hiz: %s" % sz.compile_error_compute)
	var sc: RDShaderSPIRV = _CMAP.get_spirv()
	var sm2: RDShaderSPIRV = _CMIP.get_spirv()
	if sc.compile_error_compute == "" and sm2.compile_error_compute == "":
		_sh_cmap = _rd.shader_create_from_spirv(sc, "terra_canopy_map")
		_sh_cmip = _rd.shader_create_from_spirv(sm2, "terra_canopy_mip")
		if _sh_cmap.is_valid() and _sh_cmip.is_valid():
			_pl_cmap = _rd.compute_pipeline_create(_sh_cmap)
			_pl_cmip = _rd.compute_pipeline_create(_sh_cmip)
	else:
		push_error("terra_canopy_map: %s %s" % [sc.compile_error_compute, sm2.compile_error_compute])
	_sampler = _rd.sampler_create(RDSamplerState.new())
	var fmt := RDTextureFormat.new()
	fmt.format = RenderingDevice.DATA_FORMAT_R32_SFLOAT
	fmt.width = 1
	fmt.height = 1
	fmt.array_layers = 1
	fmt.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
	fmt.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	_dummy_h = _rd.texture_create(fmt, RDTextureView.new(), [PackedFloat32Array([0.0]).to_byte_array()])
	_b["params"] = _rd.uniform_buffer_create(PARAMS_V4 * 16)
	_b["hiz_params"] = _rd.uniform_buffer_create(HIZ_PARAMS_V4 * 16)


func _free_rd() -> void:
	if _rd == null:
		return
	var rids := []
	for k in _b:
		rids.append(_b[k])
	rids.append_array([_sh_gen, _sh_scatter, _sh_map, _sh_hiz, _sampler, _dummy_h])
	# FL1: карта полога (виды мипов — до самой текстуры)
	_canopy_off()
	if _cmap_wrap != null:
		_cmap_wrap.texture_rd_rid = RID()
	rids.append_array(_cmap_views)
	rids.append_array([_cmap_tex, _sh_cmap, _sh_cmip])
	_cmap_views = []
	_cmap_tex = RID()
	_sh_cmap = RID()
	_sh_cmip = RID()
	_pl_cmap = RID()
	_pl_cmip = RID()
	_cmap_sig = ""
	_cmap_cells_size = 0
	_rtf_gen += 1          # FL5: ответ чтения буфера клеток после освобождения — не применять
	if _map_wrap != null:
		_map_wrap.texture_rd_rid = RID()
		_map_rect = Vector4.ZERO
		TerraPlantLab.set_herb_canopy(null, Vector4.ZERO)
	if _ground_wrap != null:
		_ground_wrap.texture_rd_rid = RID()
	rids.append_array([_map_tex, _ground_tex, _hiz_dummy])
	_map_tex = RID()
	_ground_tex = RID()
	_hiz_dummy = RID()
	_b.clear()
	_gen_set = RID()
	_rt_scat = []
	RenderingServer.call_on_render_thread(TerraGrass._rt_free.bind(_rd, rids))
	_rd = null


## Таблицы вариантов и правил → GPU (вариант: 4 × vec4; вид правил → первый вариант, вариантов).
func _gpu_tables() -> void:
	var f := PackedFloat32Array()
	for e in _sv:
		var ready: bool = e["state"] == "ready"
		var vr: bool = e["vox"] == "ready"
		var c: Array = e["cells"]
		# A: высота, LOD_K и SH_MESH_K вида, готов
		var kd := int(e["kind"])
		# VP10: A.w — готов (> 0) и множитель начала вокселей по виду (VOX_START_K)
		f.append_array([float(e["H"]), float(lod_k[kd]), float(sh_mesh_k[kd]), float(VOX_START_K[kd]) if ready else 0.0])
		f.append_array([c[0], c[1], c[2], c[3]] if vr else [0.0, 0.0, 0.0, 0.0])
		f.append_array([c[4] if vr else 0.0, float(e["vfirst"]) if vr else -1.0, float(e["vshadow"]) if vr else -1.0,
			float((e["vlevels"] as Array).size()) if vr else 0.0])
		var bd: Vector2 = e["bound"]
		var pl: Vector4 = e["place"]
		# D: x — доля дальности теней (SHADOW_K вида), y — номер варианта вида (ЦП), шар отсечения
		f.append_array([_shadow_share(kd), float(e["vi"]), bd.x, bd.y])
		f.append_array([pl.x, pl.y, pl.z, pl.w])
	if f.is_empty():
		f.resize(4 * SVS)
	var data := {"rules": rules.pack().to_byte_array(), "sv": f.to_byte_array(), "spv": _spv.to_byte_array()}
	RenderingServer.call_on_render_thread(_rt_tables.bind(data))


func _rt_tables(data: Dictionary) -> void:
	if _rd == null:
		return
	for k in data:
		_rt_buf(k, data[k])
	_gen_set = RID()
	_hiz_dirty = true


func _rt_buf(name: String, bytes: PackedByteArray) -> void:
	var old: RID = _b.get(name, RID())
	if old.is_valid():
		_rd.free_rid(old)
	var data := bytes
	if data.size() < 16:
		data.resize(16)
	elif data.size() % 4 != 0:
		data.resize(data.size() + 4 - data.size() % 4)
	_b[name] = _rd.storage_buffer_create(data.size(), data)


## Группы по желаемой ёмкости (счётчики прошлого прохода): новые — создать, изменившиеся — пересоздать, лишние —
## освободить; начала в промежуточном буфере, буферы групп и счётчиков, наборы униформ переноса.
func _gpu_layout() -> void:
	var total := 0
	var changed := _ngroups != _groups.size()
	for gi in _groups.size():
		var e: Dictionary = _sv[gi / SLOTS]
		var slot := gi % SLOTS
		var res := _slot_res(e, slot)
		var need: int = _want[gi] if not res.is_empty() else 0
		var g: Dictionary = _groups[gi]
		var cur: int = int(g.get("cap", 0))
		var same_res: bool = not g.is_empty() and not res.is_empty() and g.get("mesh") == res[0] and g.get("mat") == res[1]
		if need == cur and (need == 0 or same_res):
			total += cur
			continue
		changed = true
		var shown: bool = bool(g.get("show", false))
		if not g.is_empty():
			_free_group(g)
			_groups[gi] = {}
		if need > 0 and total + need <= max_instances:
			var ng := _make_group(res[0], res[1], need, slot, int(e["kind"]) == 3)
			# VP10: новая группа видна сразу — её заполнит проход этого же кадра (после перестройки он идёт всегда), а
			# прежде она ждала счётчиков (чтение — через 2–3 кадра, при 5 кадрах/с — до секунды без этих деревьев)
			ng["count"] = mini(_counts[gi], need)
			ng["show"] = shown or _counts[gi] > 0
			ng["seen_t"] = Time.get_ticks_msec() if _counts[gi] > 0 else int(g.get("seen_t", 0))
			_groups[gi] = ng
			total += need
	if not changed:
		return
	var base := 0
	var gb := PackedInt32Array()
	var scat := []
	for gi in _groups.size():
		var g: Dictionary = _groups[gi]
		var cap: int = int(g.get("cap", 0))
		gb.append_array([base, cap, 0, 0])
		if cap > 0:
			g["base"] = base
			g["gi"] = gi
			scat.append(g)
		base += cap
	_ngroups = _groups.size()
	var data := {"groups": gb.to_byte_array(), "ngroups": _ngroups, "staging": maxi(1, base)}
	RenderingServer.call_on_render_thread(_rt_layout.bind(data, scat))
	_apply_visibility()
	_regen = true


func _make_group(mesh: Mesh, mat: Material, cap: int, slot: int, still := false) -> Dictionary:
	var mm := RenderingServer.multimesh_create()
	RenderingServer.multimesh_allocate_data(mm, cap, RenderingServer.MULTIMESH_TRANSFORM_3D, false, false, true)
	RenderingServer.multimesh_set_mesh(mm, mesh.get_rid())
	RenderingServer.multimesh_set_custom_aabb(mm, TerraGrass.BIG_AABB)     # экземпляры пишет GPU; рамку — группе (_gpu_aabbs)
	var inst := RenderingServer.instance_create2(mm, get_world_3d().scenario)
	RenderingServer.instance_set_transform(inst, global_transform)
	if mat != null:
		RenderingServer.instance_geometry_set_material_override(inst, mat.get_rid())
	var shadow := slot >= SH_MESH
	RenderingServer.instance_geometry_set_cast_shadows_setting(inst, RenderingServer.SHADOW_CASTING_SETTING_SHADOWS_ONLY \
		if shadow else RenderingServer.SHADOW_CASTING_SETTING_OFF)
	if shadow and shadow_cascade_cull:
		TerraEngine.set_indirect_shadow_culling(mm, true)      # VP11 (E14b): только на сборке Mariner
	var g := {"mesh": mesh, "mat": mat, "mm": mm, "inst": inst, "cap": cap, "slot": slot,
		"buf": RenderingServer.multimesh_get_buffer_rd_rid(mm), "cmd": RenderingServer.multimesh_get_command_buffer_rd_rid(mm),
		"surfaces": mesh.get_surface_count(), "count": 0, "still": still, "vis": true}
	_set_state(inst, slot == SH_MESH, still)
	# видимость решает _apply_visibility (конец _gpu_layout): «vis» — что сейчас у экземпляра
	return g


func _free_group(g: Dictionary) -> void:
	if (g.get("inst", RID()) as RID).is_valid():
		RenderingServer.free_rid(g["inst"])
	if (g.get("mm", RID()) as RID).is_valid():
		RenderingServer.free_rid(g["mm"])
		# буфер команд indirect MultiMesh Godot 4.7.2 не освобождает сам (как у травы); сборка Mariner (E9) — сама
		var cmd: RID = g.get("cmd", RID())
		if cmd.is_valid() and _rd != null and not OS.has_feature("mariner"):
			RenderingServer.call_on_render_thread(TerraGrass._rt_free.bind(_rd, [cmd]))
	g["inst"] = RID()
	g["mm"] = RID()


func _free_groups() -> void:
	for gi in _groups.size():
		var g: Dictionary = _groups[gi]
		if not g.is_empty():
			_free_group(g)
			_groups[gi] = {}
	_relayout = true
	_regen = true


func _free_all() -> void:
	for id in _tasks.keys():
		WorkerThreadPool.wait_for_task_completion(id)
	_tasks.clear()
	_results.clear()
	_free_groups()
	_clear_cpu()
	_clear_collision()


func _rt_layout(data: Dictionary, scat: Array) -> void:
	if _rd == null:
		return
	_rt_buf("groups", data["groups"])
	var cnt := PackedByteArray()
	cnt.resize(maxi(16, int(data["ngroups"]) * 4))
	_rt_buf("counts", cnt)
	var old: RID = _b.get("staging", RID())
	if old.is_valid():
		_rd.free_rid(old)
	_b["staging"] = _rd.storage_buffer_create(int(data["staging"]) * 48)
	_gen_set = RID()
	_rt_scat = []
	for g in scat:
		var us := [_su(0, _b["counts"]), _su(1, _b["staging"]), _su(2, g["buf"]), _su(3, g["cmd"])]
		var pc := PackedInt32Array([int(g["gi"]), int(g["base"]), int(g["cap"]), int(g["surfaces"])]).to_byte_array()
		_rt_scat.append([_rd.uniform_set_create(us, _sh_scatter, 0), pc, ceili(int(g["cap"]) / 64.0)])
	# VP9: Hi-Z — видимые группы пакетами по HIZ_PER, их число после отбора (vis)
	var vis := PackedByteArray()
	vis.resize(maxi(16, int(data["ngroups"]) * 4))
	_rt_buf("vis", vis)
	var occ := PackedByteArray()
	occ.resize(HIZ_OCC_N * 4)
	_rt_buf("hiz_occ", occ)
	_hiz_groups = []
	for g in scat:
		if int(g["slot"]) < SH_MESH:
			_hiz_groups.append({"gi": int(g["gi"]), "base": int(g["base"]), "cap": int(g["cap"]), "surfaces": int(g["surfaces"]),
				"slot": int(g["slot"]), "sv": int(g["gi"]) / SLOTS, "buf": g["buf"], "cmd": g["cmd"]})
	_hiz_dirty = true


func _su(binding: int, rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	u.binding = binding
	u.add_id(rid)
	return u


## Радиус яруса (м): конец леса самого высокого его вида (не дальше max_dist).
func layer_reach(layer: int) -> float:
	var r := 0.0
	if (layer_mask >> layer) & 1 == 0:
		return 0.0
	for e in _sv:
		if e["state"] != "ready" or not (rules.species[e["sp"]]["layers"] as Dictionary).has(layer):
			continue
		# молодые — только в ярусах pole и under, взрослые — в остальных
		if bool(e["young"]) != (layer == TerraFloraRules.POLE) and not (bool(e["young"]) and layer == TerraFloraRules.UNDER):
			continue
		var vox: bool = voxels and e["vox"] == "ready" and int(e["vfirst"]) >= 0
		var pend := _pend(e, vox, _pv(e))
		r = maxf(r, float(e["H"]) * SCALE_MAX * _vk * (1.0 + jitter) / maxf(0.5, pend))
	return minf(r, max_dist)


## Наибольший радиус ярусов (м).
func reach_all() -> float:
	var r := 0.0
	for layer in WOODY:
		r = maxf(r, layer_reach(layer))
	return r


func _gpu_run(cam: Camera3D, cxf: Transform3D, gh: TerraGpuHeights, hrid: RID, org: Vector3) -> void:
	var cp := cxf.origin
	var R := reach_all()
	var cull := frustum_cull and cam.projection == Camera3D.PROJECTION_PERSPECTIVE
	var sh := cast_shadows and shadow_dist > 0.0
	var ground := cp.y - 2.0
	var w := _world()
	if w != null:
		var gv := float(w.height_at(cp.x + org.x, cp.z + org.z, 0, -1, false))
		if not is_nan(gv):
			ground = gv - org.y
	var f := PackedFloat32Array()
	f.append_array([cp.x, cp.y, cp.z, R])
	f.append_array([org.x, org.z, org.y, _water_level()])
	f.append_array([_vk, voxel_px, lod_scale, jitter])
	f.append_array([lod_pixels.x, lod_pixels.y, lod_pixels.z, lod_pixels.w])
	f.append_array([shadow_dist, shadow_mesh_px, shadow_margin, 1.0 if sh else 0.0])
	f.append_array([CULL_M, 1.0 if cull else 0.0, 1.0 if hrid.is_valid() else 0.0, float(gh.levels) if gh else 0.0])
	f.append_array([sink.x, sink.y, float(rules.bio_level), 1.0 if voxels else 0.0])
	# 27.11: плавная смена LOD — шейдеры растений считают долю от камеры этого размещения (terra_plant.gdshaderinc)
	var lcw := cam.global_transform.origin
	RenderingServer.global_shader_parameter_set(&"terra_lod_cam", Vector4(lcw.x, lcw.y, lcw.z, lod_band))
	var fw := Vector2(-cxf.basis.z.x, -cxf.basis.z.z)        # 27.11: подробнее по взгляду (lod_focus)
	fw = fw.normalized() * lod_focus if fw.length() > 0.3 else Vector2.ZERO
	f.append_array([cp.y - ground, minf(ground, cp.y) - R * 0.5 - 100.0, maxf(ground, cp.y) + R * 0.5 + 100.0, fw.x])
	f.append_array([far_thin.x, far_thin.y, far_thin.z, far_coarse])
	f.append_array([occlusion_from, float(occlusion_samples), 1.0, 1.0 if terrain_occlusion and hrid.is_valid() else 0.0])
	var ld: Array = layer_density
	f.append_array([float(ld[0]), float(ld[1]), float(ld[2]), float(ld[3])])
	f.append_array([float(ld[4]), voxel_start, lod_band, fw.y])
	for pl in TerraGrass._frustum_planes(cam, cxf, CULL_DEG):
		var p: Plane = pl
		f.append_array([p.normal.x, p.normal.y, p.normal.z, p.d])
	var la := PackedVector4Array()
	var lb := PackedVector4Array()
	if gh != null:
		var u := gh.uniforms(org.x, org.z)
		la = u["a"]
		lb = u["b"]
	for i in 24:
		var a: Vector4 = la[i] if i < la.size() else Vector4.ZERO
		f.append_array([a.x, a.y, a.z, a.w])
	for i in 24:
		var b: Vector4 = lb[i] if i < lb.size() else Vector4.ZERO
		f.append_array([b.x, b.y, b.z, b.w])
	# сетки ярусов: прямоугольник — сектор вида (камера невысоко и смотрит не вниз) или круг; тени — круг shadow_dist
	var disp := PackedInt32Array()
	for layer in WOODY:
		var r := layer_reach(layer)
		if r <= 0.0:
			continue
		var box := _view_box(cam, cxf, r)
		if sh:
			var sd := minf(shadow_dist, r) + shadow_margin
			box = box.merge(Rect2(cp.x - sd, cp.z - sd, 2.0 * sd, 2.0 * sd))
		var st: float = rules.steps[layer]
		var gx0 := floori((box.position.x + org.x) / st) - 1
		var gz0 := floori((box.position.y + org.z) / st) - 1
		var nx := ceili((box.end.x + org.x) / st) + 1 - gx0
		var nz := ceili((box.end.y + org.z) / st) + 1 - gz0
		disp.append_array([layer, gx0, gz0, nx, nz, 0, 0, 0])
	_gpu_aabbs(cp)
	gpu_runs += 1
	_rb_busy = true
	RenderingServer.call_on_render_thread(_rt_run.bind(f.to_byte_array(), disp, hrid))


## Прямоугольник (локальные xz) области кандидатов радиуса r: сектор угла обзора (с запасом), если камера смотрит не
## круто вниз; иначе — весь круг.
func _view_box(cam: Camera3D, cxf: Transform3D, r: float) -> Rect2:
	var cp := cxf.origin
	var fwd := -cxf.basis.z
	var full := Rect2(cp.x - r, cp.z - r, 2.0 * r, 2.0 * r)
	if not frustum_cull or cam.projection != Camera3D.PROJECTION_PERSPECTIVE or absf(fwd.y) > 0.6:
		return full
	var vs := cam.get_viewport().get_visible_rect().size if cam.get_viewport() else Vector2(16, 9)
	var t := tan(deg_to_rad(cam.fov) * 0.5)
	var th := t * (vs.x / maxf(1.0, vs.y)) if cam.keep_aspect == Camera3D.KEEP_HEIGHT else t
	var half := atan(th) + deg_to_rad(CULL_DEG + 6.0)
	if half > deg_to_rad(80.0):
		return full
	var yaw := atan2(fwd.x, fwd.z)
	var box := Rect2(cp.x, cp.z, 0.0, 0.0).grow(60.0)
	for i in 9:
		var a := yaw - half + 2.0 * half * i / 8.0
		box = box.expand(Vector2(cp.x + sin(a) * r, cp.z + cos(a) * r))
	return box.intersection(full)


## Рамки групп (локальные оси) вокруг камеры прохода: дальность конца представления варианта (по горизонтали и по
## высоте) + высота дерева; тени — до shadow_dist. Godot отбирает группы тени по каскадам сам.
func _gpu_aabbs(c: Vector3) -> void:
	for gi in _groups.size():
		var g: Dictionary = _groups[gi]
		if g.is_empty() or not (g["inst"] as RID).is_valid():
			continue
		var e: Dictionary = _sv[gi / SLOTS]
		var r := _slot_reach(e, gi % SLOTS) + float(e["crown_r"]) * SCALE_MAX + CULL_M
		var hh := float(e["H"]) * SCALE_MAX
		RenderingServer.instance_set_custom_aabb(g["inst"], AABB(Vector3(c.x - r, c.y - r - hh, c.z - r),
			Vector3(2.0 * r, 2.0 * r + 2.0 * hh, 2.0 * r)))


func _rt_run(params: PackedByteArray, disp: PackedInt32Array, hrid: RID) -> void:
	if _rd == null or not (_b.get("counts", RID()) as RID).is_valid() or not (_b.get("sv", RID()) as RID).is_valid():
		call_deferred(&"_counts_none")
		return
	var h := hrid if hrid.is_valid() and _rd.texture_is_valid(hrid) else _dummy_h
	if not _gen_set.is_valid() or not _rd.uniform_set_is_valid(_gen_set) or h != _gen_hrid:
		var up := RDUniform.new()
		up.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
		up.binding = 0
		up.add_id(_b["params"])
		var uh := RDUniform.new()
		uh.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
		uh.binding = 1
		uh.add_id(_sampler)
		uh.add_id(h)
		var us := [up, uh, _su(2, _b["rules"]), _su(3, _b["sv"]), _su(4, _b["spv"]), _su(5, _b["groups"]),
			_su(6, _b["counts"]), _su(7, _b["staging"])]
		_gen_set = _rd.uniform_set_create(us, _sh_gen, 0)
		_gen_hrid = h
	_rd.buffer_update(_b["params"], 0, params.size(), params)
	_rd.buffer_clear(_b["counts"], 0, maxi(16, _ngroups * 4))
	TerraEngine.gpu_mark(_rd, "деревья: генерация", true)
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pl_gen)
	_rd.compute_list_bind_uniform_set(cl, _gen_set, 0)
	for i in range(0, disp.size(), 8):
		var pc := disp.slice(i, i + 8).to_byte_array()
		_rd.compute_list_set_push_constant(cl, pc, pc.size())
		_rd.compute_list_dispatch(cl, ceili(disp[i + 3] / 8.0), ceili(disp[i + 4] / 8.0), 1)
	_rd.compute_list_add_barrier(cl)
	_rd.compute_list_bind_compute_pipeline(cl, _pl_scatter)
	for e in _rt_scat:
		if not _rd.uniform_set_is_valid(e[0]):
			continue
		_rd.compute_list_bind_uniform_set(cl, e[0], 0)
		_rd.compute_list_set_push_constant(cl, e[1], (e[1] as PackedByteArray).size())
		_rd.compute_list_dispatch(cl, e[2], 1, 1)
	_rd.compute_list_end()
	TerraEngine.gpu_mark(_rd, "деревья: генерация", false)
	_rd.buffer_get_data_async(_b["counts"], _on_counts, 0, maxi(4, _ngroups * 4))


func _on_counts(data: PackedByteArray) -> void:
	call_deferred(&"_apply_counts", data)


func _counts_none() -> void:
	_rb_busy = false


## Счётчики прохода: видимость групп (пустые скрыты), желаемые ёмкости (переполнение — сразу больше; много меньше
## дольше 3 с — меньше), сводка.
func _apply_counts(data: PackedByteArray) -> void:
	_rb_busy = false
	var c := data.to_int32_array()
	if c.size() < _groups.size():
		return
	var now := Time.get_ticks_msec()
	var w := PackedInt32Array()
	w.resize(_groups.size())
	var total := 0
	for gi in _groups.size():
		var n := c[gi]
		_counts[gi] = n
		var g: Dictionary = _groups[gi]
		var cap: int = int(g.get("cap", 0))
		var x := cap
		# VP10: ёмкость — с запасом и заранее (заполнено больше GROW_AT — больше): при ходьбе деревья переходят в группы
		# ближе на каждом проходе, и переполнение (лишние деревья группы не рисуются) — до следующего чтения счётчиков
		if n > int(cap * GROW_AT):
			x = int(n * GROW_K) + 64
			_small_t.erase(gi)
		elif cap > 1024 and n * 5 < cap:
			if not _small_t.has(gi):
				_small_t[gi] = now
			elif now - int(_small_t[gi]) > 3000:
				x = int(n * GROW_K) + 64
				_small_t.erase(gi)
		else:
			_small_t.erase(gi)
		w[gi] = x
		if not g.is_empty():
			g["count"] = mini(n, cap)
			if n > 0:
				g["seen_t"] = now
	# VP10: соседи по цепочке представлений (LOD 0 ↔ 1 ↔ 2 ↔ воксели …; тень сеткой ↔ вокселями) непустой группы —
	# с ёмкостью заранее (SEED_CAP; иначе дерево, перешедшее в ещё не созданную группу, пропадает до двух чтений) и
	# видимы (пустая видимая группа — вызов без экземпляров: дешевле, чем дерево, которого нет до чтения счётчиков)
	var near_on := PackedByteArray()
	near_on.resize(_groups.size())
	near_on.fill(0)
	for vi in _sv.size():
		var nbs := _neighbors(vi)
		for sl in nbs:
			var gi: int = vi * SLOTS + int(sl)
			if c[gi] <= 0:
				continue
			for nsl in nbs[sl]:
				var gn: int = vi * SLOTS + int(nsl)
				near_on[gn] = 1
				if int((_groups[gn] as Dictionary).get("cap", 0)) == 0:
					w[gn] = maxi(w[gn], SEED_CAP + c[gi] / 4)
	for gi in _groups.size():
		total += w[gi]
		var g: Dictionary = _groups[gi]
		if not g.is_empty():
			g["show"] = c[gi] > 0 or near_on[gi] == 1 or now - int(g.get("seen_t", -100000)) < LINGER_MS
	# предел памяти: всем поровну меньше (лишние деревья групп не рисуются — как у травы)
	if total > max_instances:
		var k := float(max_instances) / float(total)
		for gi in w.size():
			w[gi] = int(w[gi] * k)
	var changed := false
	for gi in w.size():
		var cap: int = int((_groups[gi] as Dictionary).get("cap", 0))
		if w[gi] != cap and absi(w[gi] - cap) > maxi(16, cap / 20):
			changed = true
			break
	if changed:
		_want = w
		_relayout = true
		_regen = true
	_apply_visibility()


## VP10: ёмкость группы растёт, когда заполнено больше GROW_AT (до × GROW_K); соседям непустой группы по цепочке
## представлений — не меньше SEED_CAP (+ четверть её деревьев); пустая группа видна ещё LINGER_MS (деревья возвращаются).
const GROW_AT := 0.85
const GROW_K := 1.5
const SEED_CAP := 48
const LINGER_MS := 2000


## Цепочки представлений варианта (по порядку дальности): видимые [LOD 0, 1, 2, воксели первого уровня …] и тень [сеткой,
## вокселями] — только те, у которых есть сетка. Соседи для ёмкости заранее — _neighbors (ещё и переходы через
## неиспользуемое у варианта представление: у веток LOD 2 нет — из вокселей сразу в LOD 1).
func _chains(e: Dictionary) -> Array:
	if e["state"] != "ready":
		return []
	var vis := [0, 1, 2]
	var sh := [SH_MESH]
	if voxels and e["vox"] == "ready" and int(e["vfirst"]) >= 0:
		for lv in range(int(e["vfirst"]), mini(5, (e["vlevels"] as Array).size())):
			vis.append(VOX0 + lv)
		sh.append(SH_VOX)
	# только представления, у которых есть сетка (иначе ёмкость «заранее» просилась бы каждое чтение)
	return [vis.filter(func(sl): return not _slot_res(e, sl).is_empty()),
		sh.filter(func(sl): return not _slot_res(e, sl).is_empty())]


var _nb := {}                        ## номер варианта → {представление: [соседи]} (_neighbors)
var _nb_sig := ""


## Соседи представлений варианта — куда дерево переходит при сдвиге камеры: переходы при проходе дальности от 0.3 м до
## конца леса (rep_for; размер не важен — пороги и клетки вокселей ему пропорциональны) с разбросом границ (−, 0, +
## jitter) и соседние по цепочке; тень — сеткой ↔ вокселями. Пересчёт — при смене порогов, вокселей, вида (vk).
func _neighbors(vi: int) -> Dictionary:
	var sig := "%s|%.3f|%.3f|%.3f|%.3f|%s|%s|%.3f|%.0f" % [lod_pixels, lod_scale, voxel_px, voxel_start, jitter, voxels,
		far_thin, far_coarse, _vk * 20.0]
	if sig != _nb_sig:
		_nb_sig = sig
		_nb.clear()
	var e: Dictionary = _sv[vi]
	var key := "%d|%s|%s" % [vi, e["state"], e["vox"]]
	if _nb.has(key):
		return _nb[key]
	var out := {}
	var add := func(a: int, b: int) -> void:
		if a == b or a < 0 or b < 0:
			return
		if not out.has(a):
			out[a] = []
		if not (out[a] as Array).has(b):
			out[a].append(b)
	for ch in _chains(e):
		for k in range(1, (ch as Array).size()):
			add.call(int(ch[k - 1]), int(ch[k]))
			add.call(int(ch[k]), int(ch[k - 1]))
	if e["state"] == "ready":
		var reach := 0.0
		for sl in [0, 1, 2, VOX0, VOX0 + 1, VOX0 + 2, VOX0 + 3, VOX0 + 4]:
			reach = maxf(reach, _slot_reach(e, sl))
		for jit in [1.0 - jitter, 1.0, 1.0 + jitter]:
			var prev := -1
			var d := 0.3
			while d < reach * 1.1:
				var sl := rep_for(e, 1.0, d, jit)
				if sl >= 0 and prev >= 0:
					add.call(prev, sl)
					add.call(sl, prev)
				prev = sl
				d *= 1.05
	_nb[key] = out
	return out


## Видимость групп: непустые (и соседи непустых по цепочке, и недавно непустые — show), узел видим, представление в
## slot_mask.
func _apply_visibility() -> void:
	var v := is_visible_in_tree()
	for gi in _groups.size():
		var g: Dictionary = _groups[gi]
		if g.is_empty() or not (g["inst"] as RID).is_valid():
			continue
		var on: bool = v and bool(g.get("show", false)) and (slot_mask >> (gi % SLOTS)) & 1 == 1
		if on != bool(g.get("vis", false)):
			g["vis"] = on
			RenderingServer.instance_set_visible(g["inst"], on)
	for k in _cpu_chunks:
		var n: Node3D = _cpu_chunks[k]["node"]
		if is_instance_valid(n):
			for mi in n.get_children():
				(mi as Node3D).visible = (slot_mask >> int(mi.get_meta(&"slot", 0))) & 1 == 1


## Перегенерация на следующем кадре (тесты, отладка; не ждёт счётчиков прошлого прохода).
func gpu_refresh() -> void:
	_regen = true
	_rb_busy = false


## Тесты и замеры: перегенерация и счётчики синхронно, пока ёмкости групп не устоятся (не для игры: останавливает
## конвейер). false — путь GPU не готов.
func settle_sync(iters := 5) -> bool:
	if not _gpu_on:
		_process(0.0)
		if not _gpu_on:
			return false
	for i in iters:
		gpu_refresh()
		_process(0.0)
		var res := [PackedByteArray()]
		RenderingServer.call_on_render_thread(func():
			if _rd != null and (_b.get("counts", RID()) as RID).is_valid():
				res[0] = _rd.buffer_get_data(_b["counts"]))
		RenderingServer.force_sync()
		if (res[0] as PackedByteArray).is_empty():
			return false
		_apply_counts(res[0])
		if not _relayout:
			break
	_update_stats_now()
	return true


func _update_stats_now() -> void:
	_st_t = 0
	_update_stats()


## Отладка и тесты: счётчики и (points) деревья групп с GPU — СИНХРОННО (не для игры).
## → {"total", "shadow_total", "overflow", "groups": [{sv, id, vi, slot, count, cap}], "points": [[Vector3, масштаб, slot, id, vi], …],
##    "shadow_points": […]}
func debug_read(points := false) -> Dictionary:
	var out := {"total": 0, "shadow_total": 0, "overflow": 0, "groups": [], "points": [], "shadow_points": []}
	if _rd == null or not (_b.get("counts", RID()) as RID).is_valid():
		return out
	var res := [{}]
	RenderingServer.call_on_render_thread(func():
		var d := {"counts": _rd.buffer_get_data(_b["counts"]).to_int32_array(), "bufs": {}}
		if points:
			for gi in _groups.size():
				var g: Dictionary = _groups[gi]
				if not g.is_empty() and int(g["cap"]) > 0:
					d["bufs"][gi] = _rd.buffer_get_data(g["buf"]).to_float32_array()
		res[0] = d)
	RenderingServer.force_sync()
	var d: Dictionary = res[0]
	if d.is_empty():
		return out
	var c: PackedInt32Array = d["counts"]
	for gi in mini(c.size(), _groups.size()):
		var g: Dictionary = _groups[gi]
		var cap: int = int(g.get("cap", 0))
		var n := mini(c[gi], cap)
		var slot := gi % SLOTS
		var sh := slot >= SH_MESH
		var e: Dictionary = _sv[gi / SLOTS]
		out["overflow"] += c[gi] - n
		out["shadow_total" if sh else "total"] += n
		if c[gi] > 0:
			out["groups"].append({"sv": gi / SLOTS, "id": e["id"], "vi": e["vi"], "slot": slot, "count": n, "cap": cap,
				"raw": c[gi]})
		if points and d["bufs"].has(gi):
			var f: PackedFloat32Array = d["bufs"][gi]
			for i in n:
				var o := i * 12
				# размер — длина оси y (с наклоном по земле f[o + 5] меньше)
				out["shadow_points" if sh else "points"].append([Vector3(f[o + 3], f[o + 7], f[o + 11]),
					Vector3(f[o + 1], f[o + 5], f[o + 9]).length(), slot, e["id"], e["vi"]])
	return out


# ======================= отбор закрытых: Hi-Z (VP9) =======================

const HIZ_PARAMS_V4 := 10
var _sh_hiz := RID()
var _pl_hiz := RID()
var _hiz_groups: Array = []          ## поток рендера: видимые группы {gi, base, cap, surfaces, sv, buf, cmd}
var _hiz_sets: Array = []            ## поток рендера: наборы униформ пакетов (set 1)
var _hiz_set0 := RID()
var _hiz_tex := RID()
var _hiz_dirty := true
var _hiz_was_on := false             ## поток рендера: прошлый проход отбирал
var _hiz_last_frame := -1
var _hiz_stale := 0
var _hiz_counts := PackedInt32Array()   ## после отбора по группам (чтение раз в 0.5 с)
var _hiz_rb_t := 0
var _hiz_rb_busy := false
## Сводка Hi-Z: {on (последний кадр отбирал), frames (кадров с отбором), skipped (кадров без: камера прыгнула, пирамиды
## нет), dispatches (вызовов за кадр)}.
var hiz_stats := {"on": false, "frames": 0, "skipped": 0, "dispatches": 0}


## Каждый кадр (путь GPU): проход Hi-Z на потоке рендера (решает там — по пирамиде и камере её кадра).
func _hiz_update(cam: Camera3D) -> void:
	if not _pl_hiz.is_valid():
		return
	var want := hiz and frustum_cull and cam.projection == Camera3D.PROJECTION_PERSPECTIVE
	if not want and not _hiz_was_on:
		return
	RenderingServer.call_on_render_thread(_rt_hiz.bind(cam.global_transform, global_transform, want, cam.near))
	if Time.get_ticks_msec() - _hiz_rb_t > 500 and not _hiz_rb_busy and (_b.get("vis", RID()) as RID).is_valid():
		_hiz_rb_t = Time.get_ticks_msec()
		_hiz_rb_busy = true
		RenderingServer.call_on_render_thread(_rt_hiz_read)


func _rt_hiz_read() -> void:
	if _rd == null or not (_b.get("vis", RID()) as RID).is_valid():
		_hiz_rb_busy = false
		return
	# ответ — методом, не лямбдой: лямбда GDScript в ожидающем ответе buffer_get_data_async при выходе портит кучу
	# (Godot 4.7.2: двойное освобождение при завершении; чтение каждые 0.5 с — ответ почти всегда ждёт; проверено 02.11)
	_rd.buffer_get_data_async(_b["vis"], _on_hiz_vis, 0, maxi(4, _ngroups * 4))


func _on_hiz_vis(d: PackedByteArray) -> void:
	_hiz_counts = d.to_int32_array()
	_hiz_rb_busy = false


func _rt_hiz(cam_w: Transform3D, node_xf: Transform3D, want: bool, near: float) -> void:
	if _rd == null or _hiz_groups.is_empty() or not _pl_hiz.is_valid() or not (_b.get("counts", RID()) as RID).is_valid():
		return
	var tex := HiZEffect.texture
	var on := want and tex.is_valid() and _rd.texture_is_valid(tex) and HiZEffect.base_size.x > 2
	if on:
		# пирамида свежая (кадр пирамиды растёт) и того же вида (камера рядом)
		if HiZEffect.frame == _hiz_last_frame:
			_hiz_stale += 1
		else:
			_hiz_stale = 0
		_hiz_last_frame = HiZEffect.frame
		var hc := HiZEffect.cam_xf
		on = _hiz_stale < 3 and hc.origin.distance_to(cam_w.origin) < hiz_cut_move \
			and rad_to_deg((-hc.basis.z).angle_to(-cam_w.basis.z)) < hiz_cut_turn
	if not on and not _hiz_was_on:
		return                     # всё и так перенесено генерацией (перенос — при каждой генерации)
	if on:
		hiz_stats["frames"] = int(hiz_stats["frames"]) + 1
	elif want:
		hiz_stats["skipped"] = int(hiz_stats["skipped"]) + 1
	hiz_stats["on"] = on
	_hiz_was_on = on
	if _hiz_dirty:
		_hiz_build_sets()
	if not on and (not tex.is_valid() or not _rd.texture_is_valid(tex)):
		tex = _dummy_hiz()
	if tex != _hiz_tex or not _hiz_set0.is_valid() or not _rd.uniform_set_is_valid(_hiz_set0):
		var up := RDUniform.new()
		up.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
		up.binding = 0
		up.add_id(_b["hiz_params"])
		var ut := RDUniform.new()
		ut.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
		ut.binding = 1
		ut.add_id(_sampler)
		ut.add_id(tex)
		_hiz_set0 = _rd.uniform_set_create([up, ut], _sh_hiz, 0)
		_hiz_tex = tex
	var f := PackedFloat32Array()
	var hc := HiZEffect.cam_xf
	var pr: Projection = HiZEffect.cam_proj
	var vp := pr * Projection(hc.affine_inverse() * node_xf)
	for c in [vp.x, vp.y, vp.z, vp.w]:
		var v: Vector4 = c
		f.append_array([v.x, v.y, v.z, v.w])
	var inv := node_xf.affine_inverse()
	var eye := inv * hc.origin
	var fwd := (inv.basis * -hc.basis.z).normalized()
	f.append_array([eye.x, eye.y, eye.z, near])
	f.append_array([fwd.x, fwd.y, fwd.z, hiz_depth_eps])
	f.append_array([absf(pr.x.x), absf(pr.y.y), HIZ_FLIP_Y, float(HiZEffect.LEVELS)])
	f.append_array([float(HiZEffect.base_size.x), float(HiZEffect.base_size.y), float(HiZEffect.screen_size.x),
		float(HiZEffect.screen_size.y)])
	f.append_array([1.0 if on else 0.0, hiz_grow, hiz_margin, HIZ_DEPTH_A])
	# VP10: ближний заслон (м от глаза кадра пирамиды): hiz_near + hiz_near_move × сдвиг камеры с того кадра → обратный Z
	# (raw = P32 / D − P22: проекция кадра — с поправкой Godot)
	var dn := hiz_near + hiz_near_move * hc.origin.distance_to(cam_w.origin)
	f.append_array([HIZ_DEPTH_B, pr.w.z / maxf(0.05, dn) - pr.z.z, (2.0 if hiz_occ_band else 1.0) if hiz_occ_diag else 0.0, hiz_occ_drop])
	var pb := f.to_byte_array()
	_rd.buffer_update(_b["hiz_params"], 0, pb.size(), pb)
	TerraEngine.gpu_mark(_rd, "деревья: отбор Hi-Z", true)
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pl_hiz)
	_rd.compute_list_bind_uniform_set(cl, _hiz_set0, 0)
	var n := 0
	for bi in _hiz_sets.size():
		var us: RID = _hiz_sets[bi]
		if not _rd.uniform_set_is_valid(us):
			continue
		_rd.compute_list_bind_uniform_set(cl, us, 1)
		var pc := PackedInt32Array([bi, 0, 0, 0]).to_byte_array()
		_rd.compute_list_set_push_constant(cl, pc, pc.size())
		_rd.compute_list_dispatch(cl, HIZ_PER, 1, 1)
		n += 1
	_rd.compute_list_end()
	TerraEngine.gpu_mark(_rd, "деревья: отбор Hi-Z", false)
	hiz_stats["dispatches"] = n


## Глубина пирамиды из отсечения проекции кадра: raw = A + B · z/w. RenderSceneData.get_cam_projection отдаёт проекцию
## уже с поправкой Godot (обратный Z 1 → 0, глубина 0..1, y отсечения — вниз экрана; проверено test/flora_gpu_check:
## стена на 10 м — 0.00495 = z/w), поэтому A = 0, B = 1, строка экрана v = 0.5 − FLIP · 0.5 · y/w при FLIP = −1.
const HIZ_DEPTH_A := 0.0
const HIZ_DEPTH_B := 1.0
const HIZ_FLIP_Y := -1.0

var _hiz_dummy := RID()


func _dummy_hiz() -> RID:
	if not _hiz_dummy.is_valid():
		var fmt := RDTextureFormat.new()
		fmt.format = RenderingDevice.DATA_FORMAT_R32_SFLOAT
		fmt.width = 1
		fmt.height = 1
		fmt.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
		_hiz_dummy = _rd.texture_create(fmt, RDTextureView.new(), [PackedFloat32Array([0.0]).to_byte_array()])
	return _hiz_dummy


## Наборы униформ пакетов (поток рендера): общие буферы + по HIZ_PER буферов MultiMesh и команд (пустые места —
## пустышка), таблица пакета.
func _hiz_build_sets() -> void:
	_hiz_dirty = false
	for us in _hiz_sets:
		if (us as RID).is_valid() and _rd.uniform_set_is_valid(us):
			_rd.free_rid(us)
	_hiz_sets = []
	if not (_b.get("sv", RID()) as RID).is_valid() or not (_b.get("staging", RID()) as RID).is_valid() \
			or not (_b.get("hiz_occ", RID()) as RID).is_valid():
		return
	var nb := ceili(_hiz_groups.size() / float(HIZ_PER))
	var tb := PackedInt32Array()
	tb.resize(nb * HIZ_PER * 8)
	tb.fill(0)
	for i in _hiz_groups.size():
		var g: Dictionary = _hiz_groups[i]
		tb[i * 8] = g["gi"]
		tb[i * 8 + 1] = g["base"]
		tb[i * 8 + 2] = g["cap"]
		tb[i * 8 + 3] = g["surfaces"]
		tb[i * 8 + 4] = g["sv"]
		tb[i * 8 + 5] = 1
		tb[i * 8 + 6] = int(g.get("slot", 0))
	_rt_buf("hiz_batch", tb.to_byte_array())
	for bi in nb:
		var us := [_su(0, _b["counts"]), _su(1, _b["staging"]), _su(2, _b["sv"]), _su(3, _b["hiz_batch"]), _su(4, _b["vis"])]
		for k in HIZ_PER:
			var i := bi * HIZ_PER + k
			var g: Dictionary = _hiz_groups[i] if i < _hiz_groups.size() else {}
			us.append(_su(5 + k, g["buf"] if not g.is_empty() else _b["vis"]))
		for k in HIZ_PER:
			var i := bi * HIZ_PER + k
			var g: Dictionary = _hiz_groups[i] if i < _hiz_groups.size() else {}
			us.append(_su(13 + k, g["cmd"] if not g.is_empty() else _b["hiz_batch"]))
		us.append(_su(21, _b["hiz_occ"]))
		_hiz_sets.append(_rd.uniform_set_create(us, _sh_hiz, 1))


## IM0: счётчиков разбора закрытости (terra_flora_hiz.glsl, occ): 8 представлений × 12 + 8 сумм пикс. + 8 сумм долей
const HIZ_OCC_N := 112


## IM0 (замеры): обнулить счётчики разбора закрытости — СИНХРОННО.
func hiz_occ_reset() -> void:
	if _rd == null or not (_b.get("hiz_occ", RID()) as RID).is_valid():
		return
	RenderingServer.call_on_render_thread(func(): _rd.buffer_clear(_b["hiz_occ"], 0, HIZ_OCC_N * 4))
	RenderingServer.force_sync()


## IM0 (замеры): счётчики с прошлого hiz_occ_reset — СИНХРОННО. → {slot: {"bins": [10 десятков %], "unk", "culled",
## "px" (средний радиус на экране видимых, пикс.), "frac" (средняя закрытость измеренных)}} по представлениям 0–7
## (LOD 0–2, воксели 0–4); пусто — нет данных.
func hiz_occ_read() -> Dictionary:
	var out := {}
	if _rd == null or not (_b.get("hiz_occ", RID()) as RID).is_valid():
		return out
	var res := [PackedByteArray()]
	RenderingServer.call_on_render_thread(func(): res[0] = _rd.buffer_get_data(_b["hiz_occ"]))
	RenderingServer.force_sync()
	var c := (res[0] as PackedByteArray).to_int32_array()
	if c.size() < HIZ_OCC_N:
		return out
	for sl in 8:
		var bins := []
		var meas := 0
		for b in 10:
			bins.append(c[sl * 12 + b])
			meas += c[sl * 12 + b]
		var vis := meas + c[sl * 12 + 10]
		out[sl] = {"bins": bins, "unk": c[sl * 12 + 10], "culled": c[sl * 12 + 11],
			"px": float(c[96 + sl]) / maxf(1.0, vis), "frac": float(c[104 + sl]) / 1000.0 / maxf(1.0, meas)}
	return out


## Тесты и замеры: деревья и настоящие треугольники видимых групп до и после отбора Hi-Z — СИНХРОННО (останавливает
## конвейер). → {on (последний проход отбирал), before: Vector2i(деревьев, треугольников), after: то же}.
func hiz_debug() -> Dictionary:
	var out := {"on": bool(hiz_stats.get("on", false)), "before": Vector2i.ZERO, "after": Vector2i.ZERO}
	if _rd == null or not (_b.get("vis", RID()) as RID).is_valid():
		return out
	var res := [PackedByteArray(), PackedByteArray()]
	RenderingServer.call_on_render_thread(func():
		res[0] = _rd.buffer_get_data(_b["counts"])
		res[1] = _rd.buffer_get_data(_b["vis"]))
	RenderingServer.force_sync()
	var c := (res[0] as PackedByteArray).to_int32_array()
	var v := (res[1] as PackedByteArray).to_int32_array()
	var bt := Vector2i.ZERO
	var at := Vector2i.ZERO
	# разбивка (VP9, замеры): по представлениям (LOD 0–2, воксели 0–4, тень сеткой / вокселями) и по видам растений
	# (деревья, жердняк, кусты, мёртвая древесина) — деревьев и треугольников до / после отбора; тень — до (не отбирается)
	var sb := []
	var sa := []
	for k in SLOTS:
		sb.append(Vector2i.ZERO)
		sa.append(Vector2i.ZERO)
	var kb := [Vector2i.ZERO, Vector2i.ZERO, Vector2i.ZERO, Vector2i.ZERO]
	var ka := kb.duplicate()
	var ks := kb.duplicate()
	var kxs := []                    # вид × представление: после отбора (тень — до)
	for k in 4:
		var row := []
		for sl in SLOTS:
			row.append(Vector2i.ZERO)
		kxs.append(row)
	for gi in mini(c.size(), _groups.size()):
		var g: Dictionary = _groups[gi]
		if g.is_empty():
			continue
		var slot := gi % SLOTS
		var e: Dictionary = _sv[gi / SLOTS]
		var kind := int(e.get("kind", 0))
		var cap := int(g.get("cap", 0))
		var t := _slot_tris(e, slot)
		var nb := mini(c[gi], cap)
		if slot >= SH_MESH:
			sb[slot] += Vector2i(nb, nb * t)
			ks[kind] += Vector2i(nb, nb * t)
			kxs[kind][slot] += Vector2i(nb, nb * t)
			continue
		bt += Vector2i(nb, nb * t)
		var na := mini(v[gi], cap) if gi < v.size() and out["on"] else nb
		at += Vector2i(na, na * t)
		sb[slot] += Vector2i(nb, nb * t)
		sa[slot] += Vector2i(na, na * t)
		kb[kind] += Vector2i(nb, nb * t)
		ka[kind] += Vector2i(na, na * t)
		kxs[kind][slot] += Vector2i(na, na * t)
	out["before"] = bt
	out["after"] = at
	out["slots_before"] = sb
	out["slots_after"] = sa
	out["kinds_before"] = kb
	out["kinds_after"] = ka
	out["kinds_shadow"] = ks
	out["kind_slot"] = kxs
	_hiz_counts = v
	return out


## VP9 (замеры, синхронно): оценка заливки — площадь на экране всех карточек листвы и вокселей деревьев в кадре (после
## отбора Hi-Z, если он работал), в долях экрана 16:9 вида ref_height. Сетки — площадь карточек (card_area LOD) ×
## размер² × 0.5 (средняя проекция карточки с двух сторон; кора не считается: непрозрачна и мала); воксели —
## четырёхугольники уровня лицом к камере, (клетка × 1.25)². Проход глубины с отбрасыванием по альфе тратит
## фрагменты на всю площадь карточек — грубая мера «перерисовки» (llvmpipe её не показывает: он упирается в
## треугольники). → {slots: [доли по представлениям 0–7], kinds: [доли по видам растений], total, cam_dist}
func fill_proxy(cam: Camera3D) -> Dictionary:
	var out := {"slots": [], "kinds": [0.0, 0.0, 0.0, 0.0], "total": 0.0}
	for k in SH_MESH:
		out["slots"].append(0.0)
	if _rd == null or cam == null or not (_b.get("counts", RID()) as RID).is_valid():
		return out
	var on := bool(hiz_stats.get("on", false)) and (_b.get("vis", RID()) as RID).is_valid()
	var res := [{}]
	RenderingServer.call_on_render_thread(func():
		var d := {"counts": _rd.buffer_get_data(_b["counts"]).to_int32_array(), "bufs": {}}
		if on:
			d["vis"] = _rd.buffer_get_data(_b["vis"]).to_int32_array()
		for gi in _groups.size():
			var g: Dictionary = _groups[gi]
			if not g.is_empty() and int(g["cap"]) > 0 and gi % SLOTS < SH_MESH:
				d["bufs"][gi] = _rd.buffer_get_data(g["buf"]).to_float32_array()
		res[0] = d)
	RenderingServer.force_sync()
	var d: Dictionary = res[0]
	if d.is_empty():
		return out
	var c: PackedInt32Array = d["counts"]
	var cp := global_transform.affine_inverse() * cam.global_position
	var screen := ref_height * ref_height * 16.0 / 9.0
	# в пространство камеры (оси узла → камера); экран вида ref_height: полувысота, полуширина (16:9)
	var to_cam := cam.global_transform.affine_inverse() * global_transform
	var hh := 0.5 * ref_height
	var hw := hh * 16.0 / 9.0
	for gi in mini(c.size(), _groups.size()):
		if not d["bufs"].has(gi):
			continue
		var g: Dictionary = _groups[gi]
		var slot := gi % SLOTS
		var e: Dictionary = _sv[gi / SLOTS]
		var n := mini(c[gi], int(g["cap"]))
		if on and gi < (d["vis"] as PackedInt32Array).size():
			n = mini(n, d["vis"][gi])
		var a := 0.0
		if slot <= 2:
			a = 0.5 * float(e["cards"][slot])
		else:
			var lv := slot - VOX0
			if lv < (e["vlevels"] as Array).size():
				var cell := float(e["cells"][lv]) * 1.25
				a = float(e["vlevels"][lv]["count"]) * cell * cell
		if a <= 0.0:
			continue
		var f: PackedFloat32Array = d["bufs"][gi]
		var sum := 0.0
		for i in mini(n, f.size() / 12):
			var o := i * 12
			var sx2 := f[o] * f[o] + f[o + 4] * f[o + 4] + f[o + 8] * f[o + 8]
			var sc := sqrt(sx2)
			var pc := Vector3(f[o + 3], f[o + 7] + 0.5 * float(e["H"]) * sc, f[o + 11])
			var dd := pc.distance_to(cp)
			# доля на экране: квадрат вокруг шара дерева ∩ экран (за краем экрана фрагментов нет)
			var q := to_cam * pc
			var rr := maxf(float(e.get("crown_r", 2.0)), 0.5 * float(e["H"])) * sc
			var fr := 1.0
			if -q.z < rr:
				fr = 0.5 if -q.z > -rr else 0.0
			else:
				var x := _vk * q.x / -q.z
				var y := _vk * q.y / -q.z
				var r := maxf(0.5, _vk * rr / -q.z)
				var ox := maxf(0.0, minf(x + r, hw) - maxf(x - r, -hw))
				var oy := maxf(0.0, minf(y + r, hh) - maxf(y - r, -hh))
				fr = ox * oy / (4.0 * r * r)
			sum += fr * sx2 / maxf(0.25, dd * dd)
		var px := a * sum * _vk * _vk / screen
		out["slots"][slot] += px
		out["kinds"][int(e.get("kind", 0))] += px
		out["total"] += px
	return out


## Деревьев в кадре после отбора Hi-Z (последнее чтение; −1 — нет данных) и их настоящие треугольники.
func hiz_visible() -> Vector2i:
	if _hiz_counts.is_empty() or not bool(hiz_stats.get("on", false)):
		return Vector2i(-1, -1)
	var n := 0
	var t := 0
	for gi in mini(_hiz_counts.size(), _groups.size()):
		var g: Dictionary = _groups[gi]
		if g.is_empty() or gi % SLOTS >= SH_MESH or not bool(g.get("vis", false)):
			continue
		var c := mini(_hiz_counts[gi], int(g.get("cap", 0)))
		n += c
		t += c * _slot_tris(_sv[gi / SLOTS], gi % SLOTS)
	return Vector2i(n, t)


func _slot_tris(e: Dictionary, slot: int) -> int:
	if slot <= 2:
		return int(e["tris"][slot])
	if slot == SH_MESH:
		return int(e["tris"][2])
	var lv := slot - VOX0 if slot < SH_MESH else int(e["vshadow"])
	return 2 * int(e["vlevels"][lv]["count"]) if lv >= 0 and lv < (e["vlevels"] as Array).size() else 0


# ======================= полог вдали (VP5) =======================

var _sh_map := RID()
var _pl_map := RID()
var _map_tex := RID()
var _map_wrap: Texture2DRD = null
var _ground_tex := RID()
var _ground_wrap: Texture2DRD = null
var _map_c := Vector2(INF, INF)
var _map_sig := ""
var _map_t := 0
var _map_mat: ShaderMaterial = null
var _map_blits := -1
var _flower_mean := {}
var _map_rect := Vector4.ZERO      ## окно карты (локальные оси узла): угол x, z, сторона, вкл
## VP10: травы под пологом — рассеянный свет × (1 − herb_canopy_ao · покрытие кронами по карте полога; 0 — выкл.)
@export_range(0.0, 0.9, 0.05) var herb_canopy_ao := 0.45:
	set(v):
		herb_canopy_ao = v
		_herb_canopy_push()


## Карта полога — материалам трав (TerraPlantLab.set_herb_canopy): окно в мировых м (оси узла — без поворота).
func _herb_canopy_push() -> void:
	if _map_wrap == null or _map_rect.w < 0.5 or not is_inside_tree():
		return
	var o := global_transform.origin
	TerraPlantLab.set_herb_canopy(_map_wrap if herb_canopy_ao > 0.0 else null, Vector4(_map_rect.x + o.x, _map_rect.y + o.z,
		_map_rect.z, 1.0), herb_canopy_ao)


## VP9: подстилка под пологом (лиственная: летом бурая, осенью — свежий лист) и почва на открытом (sRGB).
const LITTER := Color(0.33, 0.28, 0.19)
const LITTER_AUTUMN := Color(0.47, 0.33, 0.17)
const SOIL := Color(0.3, 0.27, 0.2)


## VP9: цвет травы вида в покрове (линейный, × затенение): листва пресета по времени года (весной — молодая, осенью —
## осенний цвет, зимой — сухая); цветы лугов — немного (их доля в покрове мала).
func _herb_color(sp: Dictionary) -> Color:
	var spec := TerraPlantLab.spec(str(sp["id"]))
	var fo: Dictionary = spec.get("foliage", {})
	var se: Dictionary = spec.get("season", {})
	var c := TerraPlantLab._c(fo.get("color", "#5f8031"))
	var s := _season()
	if not bool(se.get("evergreen", false)):
		var lo: Array = se.get("leaf_out", [0.25, 0.33])
		var au: Array = se.get("autumn", [0.74, 0.86])
		var lf: Array = se.get("leaf_fall", [0.95, 1.0])
		c = TerraPlantLab._c(se.get("color_spring", "#8ab848")).lerp(c, smoothstep(float(lo[0]), float(lo[1]) + 0.05, s))
		c = c.lerp(TerraPlantLab._c(se.get("color_autumn", "#a89048")), smoothstep(float(au[0]), float(au[1]), s))
		c = c.lerp(TerraPlantLab._c(fo.get("color_dry", "#a89048")), smoothstep(float(lf[0]), float(lf[1]), s))
	return c.srgb_to_linear() * 0.8


## Цвет кроны вида вдали (линейный, × затенение кроны), по времени года: листва (распускание, осень, листопад —
## по материалу листвы LOD 0), цветение (сакура весной — розовая).
func _crown_color(e: Dictionary) -> Color:
	var mats := TerraPlantVoxels.mesh_materials(e["meshes"][0]) if e["meshes"][0] != null else []
	var lm: ShaderMaterial = mats[1] if mats.size() > 1 else null
	var fm: ShaderMaterial = mats[2] if mats.size() > 2 else null
	var s := _season()
	var bark := Color(0.13, 0.11, 0.09)
	if lm == null:
		return bark * 0.6
	var lc = lm.get_shader_parameter("color_live")
	var leaf: Color = (lc as Color).srgb_to_linear() if lc is Color else Color(0.08, 0.13, 0.05)
	var au = lm.get_shader_parameter("autumn")
	var ca = lm.get_shader_parameter("color_autumn")
	var on := 1.0
	if not bool(lm.get_shader_parameter("evergreen")):
		var lo: Vector2 = lm.get_shader_parameter("leaf_out") if lm.get_shader_parameter("leaf_out") is Vector2 else Vector2(0.28, 0.36)
		var lf: Vector2 = lm.get_shader_parameter("leaf_fall") if lm.get_shader_parameter("leaf_fall") is Vector2 else Vector2(0.8, 0.9)
		on = smoothstep(lo.x, lo.y, s) * (1.0 - smoothstep(lf.x, lf.y, s))
		if au is Vector2 and ca is Color:
			leaf = leaf.lerp((ca as Color).srgb_to_linear(), smoothstep((au as Vector2).x, (au as Vector2).y, s))
	var c := bark.lerp(leaf, 0.15 + 0.85 * on)
	if fm != null and fm.get_shader_parameter("bloom") is Vector4:
		var bl: Vector4 = fm.get_shader_parameter("bloom")
		var fk := smoothstep(bl.x, bl.y, s) * (1.0 - smoothstep(bl.z, maxf(bl.z + 0.001, bl.w), s))
		if fk > 0.0:
			if not _flower_mean.has(e["id"]):
				var ft = fm.get_shader_parameter("flower_tex")
				_flower_mean[e["id"]] = TerraPlantVoxels.atlas_mean(ft).srgb_to_linear() if ft is Texture2D else Color(0.8, 0.8, 0.8)
			c = c.lerp(_flower_mean[e["id"]], 0.55 * fk)
	return c * 0.55


## Карта полога вокруг камеры: заново, когда камера ушла на четверть окна, сменились правила, время года (0.01),
## сила, или залиты новые слои высот (не чаще раза в 2 с); параметры — в материал рельефа.
func _map_update(gh: TerraGpuHeights, hrid: RID, org: Vector3, cp: Vector3) -> void:
	var t := _terrain()
	var mat: ShaderMaterial = t.renderer.material if t != null and t.renderer != null else null
	if mat == null or not _pl_map.is_valid():
		return
	if not far_tint and ground_tint <= 0.0:
		if _map_mat != null:
			_map_mat.set_shader_parameter("flora_map_rect", Vector4(0.0, 0.0, 1.0, 0.0))
			_map_mat.set_shader_parameter("flora_ground_k", Vector4.ZERO)
			_map_mat = null
			_map_rect = Vector4.ZERO
			TerraPlantLab.set_herb_canopy(null, Vector4.ZERO)
		return
	if not _all_ready():
		return
	var half := map_size * map_texel * 0.5
	var sig := "%s|%.2f|%.2f|%.2f|%d|%s|%.2f|%.2f|%.0f" % [rules.signature(), _season(), far_tint_k, far_tint_strength, map_size,
		far_tint, ground_tint, ground_patches, ground_tint_near]
	var now := Time.get_ticks_msec()
	var blits_new := gh != null and gh.blits != _map_blits and now - _map_t > 2000
	if sig == _map_sig and _map_c.distance_to(Vector2(cp.x, cp.z)) < half * 0.25 and not blits_new and mat == _map_mat:
		return
	_map_sig = sig
	_map_t = now
	_map_blits = gh.blits if gh != null else -1
	_map_c = Vector2(snappedf(cp.x, map_texel), snappedf(cp.z, map_texel))
	var x0 := _map_c.x - half
	var z0 := _map_c.y - half
	var f := PackedFloat32Array()
	f.append_array([x0, z0, map_texel, map_size])
	f.append_array([org.x, org.z, far_tint_k, float(gh.levels) if gh else 0.0])
	f.append_array([float(rules.bio_level), 0.3, 0.35, 0.0])
	# подстилка под пологом (по времени года: летом темнее, осенью — свежий лист) и почва на открытом
	var lit := LITTER.lerp(LITTER_AUTUMN, smoothstep(0.76, 0.86, _season())).srgb_to_linear()
	var so := SOIL.srgb_to_linear()
	f.append_array([lit.r, lit.g, lit.b, 1.0])
	f.append_array([so.r, so.g, so.b, 0.0])
	var la := PackedVector4Array()
	var lb := PackedVector4Array()
	if gh != null:
		var u := gh.uniforms(org.x, org.z)
		la = u["a"]
		lb = u["b"]
	for i in 24:
		var a: Vector4 = la[i] if i < la.size() else Vector4.ZERO
		f.append_array([a.x, a.y, a.z, a.w])
	for i in 24:
		var b: Vector4 = lb[i] if i < lb.size() else Vector4.ZERO
		f.append_array([b.x, b.y, b.z, b.w])
	var cols := PackedFloat32Array()
	for si in rules.species.size():
		var n := _spv[si * 4 + 1]
		var c := Color(0, 0, 0)
		if n > 0:
			for vi in n:
				c += _crown_color(_sv[_spv[si * 4] + vi]) / float(n)
		var hc := _herb_color(rules.species[si]) if rules.species[si]["form"] == "herb" else Color(0, 0, 0)
		cols.append_array([c.r, c.g, c.b, 0.0, hc.r, hc.g, hc.b, 0.0])
	RenderingServer.call_on_render_thread(_rt_map.bind(f.to_byte_array(), cols.to_byte_array(), hrid))
	if _map_wrap == null:
		_map_wrap = Texture2DRD.new()
	if _ground_wrap == null:
		_ground_wrap = Texture2DRD.new()
	RenderingServer.force_sync()
	_map_wrap.texture_rd_rid = _map_tex
	_ground_wrap.texture_rd_rid = _ground_tex
	var r0 := maxf(layer_reach(0), layer_reach(1))
	mat.set_shader_parameter("flora_map", _map_wrap)
	mat.set_shader_parameter("flora_ground", _ground_wrap)
	mat.set_shader_parameter("flora_map_rect", Vector4(x0, z0, map_size * map_texel, 1.0))
	mat.set_shader_parameter("flora_fade", Vector4(r0 * 0.55, r0, far_tint_strength if far_tint else 0.0, 0.92))
	mat.set_shader_parameter("flora_ground_k", Vector4(1.0 if ground_tint > 0.0 else 0.0, ground_tint, ground_patches, ground_tint_near))
	mat.set_shader_parameter("herb_ground_ao", herb_ground_ao)
	mat.set_shader_parameter("herb_carpet", TerraEngine.herb_carpet)        # 26.11: дальняя трава ковром
	mat.set_shader_parameter("herb_carpet_near", TerraEngine.herb_carpet_near)
	_map_mat = mat
	_map_rect = Vector4(x0, z0, map_size * map_texel, 1.0)
	_herb_canopy_push()


func _rt_map(params: PackedByteArray, cols: PackedByteArray, hrid: RID) -> void:
	if _rd == null or not _pl_map.is_valid() or not (_b.get("rules", RID()) as RID).is_valid():
		return
	if not _map_tex.is_valid():
		var fmt := RDTextureFormat.new()
		fmt.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
		fmt.width = map_size
		fmt.height = map_size
		# CAN_COPY_FROM: полог для дымки лучей солнца читается асинхронно раз в 2 с (LocalFog.scatter_at)
		fmt.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT \
			| RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
		_map_tex = _rd.texture_create(fmt, RDTextureView.new())
	if not _ground_tex.is_valid():
		var fg := RDTextureFormat.new()
		fg.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
		fg.width = map_size
		fg.height = map_size
		fg.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT \
			| RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
		_ground_tex = _rd.texture_create(fg, RDTextureView.new())
	if not (_b.get("map_params", RID()) as RID).is_valid():
		_b["map_params"] = _rd.uniform_buffer_create(53 * 16)
	_rt_buf("map_cols", cols)
	_rd.buffer_update(_b["map_params"], 0, params.size(), params)
	var h := hrid if hrid.is_valid() and _rd.texture_is_valid(hrid) else _dummy_h
	var up := RDUniform.new()
	up.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
	up.binding = 0
	up.add_id(_b["map_params"])
	var uh := RDUniform.new()
	uh.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	uh.binding = 1
	uh.add_id(_sampler)
	uh.add_id(h)
	var ui := RDUniform.new()
	ui.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	ui.binding = 4
	ui.add_id(_map_tex)
	var ug := RDUniform.new()
	ug.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	ug.binding = 5
	ug.add_id(_ground_tex)
	var us := _rd.uniform_set_create([up, uh, _su(2, _b["rules"]), _su(3, _b["map_cols"]), ui, ug], _sh_map, 0)
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pl_map)
	_rd.compute_list_bind_uniform_set(cl, us, 0)
	_rd.compute_list_dispatch(cl, ceili(map_size / 8.0), ceili(map_size / 8.0), 1)
	_rd.compute_list_end()
	_rd.free_rid(us)


# ======================= ЦП (без RenderingDevice) =======================

var _cpu_pending := 0


func _cpu_sampler() -> Callable:
	if not _sampler_cpu.is_valid():
		var w := _world()
		if w != null:
			_sampler_cpu = TerraFloraRules.world_sampler(w, rules.bio_level, true)
	return _sampler_cpu


## Деревья ярусов на ЦП в прямоугольнике мира: [{p (мир xz), y (основание, мир: земля − опускание), sv, s, rot, layer,
## h0, basis (наклон по земле × поворот × размер, как на GPU)}] — те же правила и вода, что на GPU (коллизия, путь
## ЦП, проверки). layers — ярусы (пусто — все по layer_mask).
func cpu_trees(rect_w: Rect2, layers := []) -> Array:
	var out := []
	var w := _world()
	var smp := _cpu_sampler()
	if w == null or not smp.is_valid():
		return out
	if layers.is_empty():
		for l in WOODY:
			if (layer_mask >> l) & 1 == 1:
				layers.append(l)
	var sea := _water_level()
	for layer in layers:
		for r in rules.points_in_rect(layer, rect_w, smp):
			var si: int = r["sp"]
			var nv := _spv[si * 4 + 1]
			if nv <= 0:
				continue
			var svi := _spv[si * 4] + mini(int(r["var"]), nv - 1)
			var e: Dictionary = _sv[svi]
			if e["state"] != "ready":
				continue
			var p: Vector2 = r["p"]
			var g := float(w.height_at(p.x, p.y, 0, -1, false))
			if is_nan(g):
				continue
			if (sea > -10000.0 and sea - g > -0.3) or rules.water_depth(p.x, p.y, g) > -0.3:
				continue
			var s := float(r["scale"])
			var pl: Vector4 = e["place"]
			var hg: Vector3 = r["hg"]
			var tb := tilt_basis(w, p, pl.z)
			out.append({"p": p, "y": g - (pl.x + pl.y * Vector2(hg.y, hg.z).length()) * s, "sv": svi, "s": s,
				"rot": float(r["rot"]), "layer": layer, "h0": int(r["h0"]),
				"basis": tb * Basis(Vector3.UP, float(r["rot"])).scaled(Vector3.ONE * s)})
	return out


## Наклон по земле (как tilt_basis в terra_flora_gen.glsl): UP → нормаль по высотам ±1 м (доля k).
static func tilt_basis(w: TerraWorld, p: Vector2, k: float) -> Basis:
	if k <= 0.0 or w == null:
		return Basis.IDENTITY
	var hx0 := float(w.height_at(p.x - 1.0, p.y, 0, -1, false))
	var hx1 := float(w.height_at(p.x + 1.0, p.y, 0, -1, false))
	var hz0 := float(w.height_at(p.x, p.y - 1.0, 0, -1, false))
	var hz1 := float(w.height_at(p.x, p.y + 1.0, 0, -1, false))
	if is_nan(hx0 + hx1 + hz0 + hz1):
		return Basis.IDENTITY
	var n := Vector3(-(hx1 - hx0) * 0.5 * k, 1.0, -(hz1 - hz0) * 0.5 * k).normalized()
	var ax := Vector3.UP.cross(n)
	if ax.length() < 1e-5:
		return Basis.IDENTITY
	return Basis(ax.normalized(), acos(clampf(n.y, -1.0, 1.0)))


func _cpu_update(cp: Vector3) -> void:
	if not _all_ready():
		_cpu_pending = 1          # куски — когда готовы все варианты (иначе в них не хватало бы видов)
		return
	var org := _origin()
	var cc := Vector2i(floori((cp.x + org.x) / CPU_CHUNK), floori((cp.z + org.z) / CPU_CHUNK))
	var rc := ceili(cpu_radius / CPU_CHUNK)
	var todo := []
	var want := {}
	for dz in range(-rc, rc + 1):
		for dx in range(-rc, rc + 1):
			var k := Vector2i(cc.x + dx, cc.y + dz)
			var ctr := Vector2((k.x + 0.5) * CPU_CHUNK - org.x, (k.y + 0.5) * CPU_CHUNK - org.z)
			var d := ctr.distance_to(Vector2(cp.x, cp.z))
			if d - CPU_CHUNK * 0.71 > cpu_radius:
				continue
			want[k] = true
			var ch: Dictionary = _cpu_chunks.get(k, {})
			if ch.is_empty() or (ch["cam"] as Vector3).distance_to(cp) > 48.0 or int(ch.get("v", 0)) != _cpu_version:
				todo.append([d, k])
	for k in _cpu_chunks.keys():
		if not want.has(k):
			var n: Node = _cpu_chunks[k]["node"]
			if is_instance_valid(n):
				n.free()
			_cpu_chunks.erase(k)
	todo.sort_custom(func(a, b): return a[0] < b[0])
	_cpu_pending = todo.size()
	for i in mini(2, todo.size()):
		_cpu_build(todo[i][1], cp)
		_cpu_pending -= 1


var _cpu_version := 0


func _clear_cpu() -> void:
	for k in _cpu_chunks:
		var n: Node = _cpu_chunks[k]["node"]
		if is_instance_valid(n):
			n.free()
	_cpu_chunks.clear()
	_cpu_version += 1


func _cpu_build(k: Vector2i, cp: Vector3) -> void:
	var old: Dictionary = _cpu_chunks.get(k, {})
	if not old.is_empty() and is_instance_valid(old["node"]):
		(old["node"] as Node).free()
	var org := _origin()
	var node := Node3D.new()
	node.name = "c_%d_%d" % [k.x, k.y]
	add_child(node, false, Node.INTERNAL_MODE_BACK)
	_cpu_chunks[k] = {"node": node, "cam": cp, "v": _cpu_version}
	var rect := Rect2(k.x * CPU_CHUNK, k.y * CPU_CHUNK, CPU_CHUNK, CPU_CHUNK)
	var by := {}
	for t in cpu_trees(rect):
		var e: Dictionary = _sv[t["sv"]]
		var p: Vector2 = t["p"]
		var lp := Vector3(p.x - org.x, float(t["y"]) - org.y, p.y - org.z)
		var s: float = t["s"]
		var d := maxf(0.1, (lp + Vector3(0.0, 0.5 * float(e["H"]) * s, 0.0)).distance_to(cp))
		var jit := 1.0 + jitter * (2.0 * TerraFloraRules.u01(TerraFloraRules.hh(int(t["h0"]) + 0x3c6ef372)) - 1.0)
		var slot := rep_for(e, s, d, jit)
		var xf := Transform3D(t["basis"], lp)
		if slot >= 0:
			var key: int = int(t["sv"]) * SLOTS + slot
			if not by.has(key):
				by[key] = []
			by[key].append(xf)
		if cast_shadows and Vector2(lp.x - cp.x, lp.z - cp.z).length() < shadow_dist * _shadow_share(int(e["kind"])):
			var hk := float(e["H"]) * s * _vk / d * jit
			var kd := int(e["kind"])
			var sslot := SH_MESH if (not voxels or e["vox"] != "ready" \
				or hk * lod_scale * float(lod_k[kd]) >= shadow_mesh_px * float(sh_mesh_k[kd])) else SH_VOX
			var key2: int = int(t["sv"]) * SLOTS + sslot
			if not by.has(key2):
				by[key2] = []
			by[key2].append(xf)
	for key in by:
		var e: Dictionary = _sv[key / SLOTS]
		var slot: int = key % SLOTS
		var res := _slot_res(e, slot)
		if res.is_empty():
			continue
		var xfs: Array = by[key]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = res[0]
		mm.instance_count = xfs.size()
		for i in xfs.size():
			mm.set_instance_transform(i, xfs[i])
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		mi.set_meta(&"slot", slot)
		mi.set_meta(&"sv", key / SLOTS)
		if res[1] != null:
			mi.material_override = res[1]
			var box := AABB()
			var vb: AABB = TerraPlantVoxels.cache.get(_ckey(e, 0), {}).get("aabb", AABB(Vector3(-5, 0, -5), Vector3(10, 20, 10)))
			for i in xfs.size():
				var b: AABB = (xfs[i] as Transform3D) * vb
				box = b if i == 0 else box.merge(b)
			mi.custom_aabb = box
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if slot >= SH_MESH \
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		TerraPlant.set_instance_state(mi, {"season": _season(), "wind": 0.0 if int(e["kind"]) == 3 else _wind()})
		if slot == SH_MESH:
			mi.set_instance_shader_parameter(&"leaf_scale", TerraPlant.SHADOW_LEAF_SCALE[2])
			mi.set_instance_shader_parameter(&"shadow_keep", shadow_mesh_keep)
		mi.visible = (slot_mask >> slot) & 1 == 1
		node.add_child(mi)


# ======================= коллизия стволов =======================

## Клетки 32 м вокруг камеры (оси узла): StaticBody3D — стволы деревьев ярусов canopy, pole и under (12.11: подрост —
## тоже, кусты — нет; цилиндры: радиус ствола (не тоньше 4.5 см)
## × размер, высота 4 м), VP9: валежник (капсула вдоль ствола), пни, сухостой (цилиндр), валуны (цилиндр по размаху) —
## по одной клетке за кадр.
func _collision_update(cp: Vector3) -> void:
	if _sv.is_empty():
		return
	var org := _origin()
	var cc := Vector2i(floori((cp.x + org.x) / COLL_CELL), floori((cp.z + org.z) / COLL_CELL))
	var rc := ceili(collision_radius / COLL_CELL)
	var want := {}
	var todo := []
	for dz in range(-rc, rc + 1):
		for dx in range(-rc, rc + 1):
			var k := Vector2i(cc.x + dx, cc.y + dz)
			var ctr := Vector2((k.x + 0.5) * COLL_CELL - org.x, (k.y + 0.5) * COLL_CELL - org.z)
			var d := ctr.distance_to(Vector2(cp.x, cp.z))
			if d - COLL_CELL * 0.71 > collision_radius:
				continue
			want[k] = true
			if not _coll.has(k) or int((_coll[k] as Node).get_meta(&"layers_left", 0)) > 0:
				todo.append([d, k])
	for k in _coll.keys():
		if not want.has(k):
			var b: Node = _coll[k]
			if is_instance_valid(b):
				b.free()
			_coll.erase(k)
	if todo.is_empty():
		return
	todo.sort_custom(func(a, b): return a[0] < b[0])
	_coll_build(todo[0][1])


## Клетка коллизии — по ярусу за кадр (canopy, pole, debris: правила на ЦП, ~3–6 мс на ярус клетки 32 м), тело —
## с первого яруса.
func _coll_build(k: Vector2i) -> void:
	var org := _origin()
	var body: StaticBody3D = _coll.get(k)
	if body == null or not is_instance_valid(body):
		body = StaticBody3D.new()
		body.name = "trunks_%d_%d" % [k.x, k.y]
		var ls0 := []
		for l in [TerraFloraRules.CANOPY, TerraFloraRules.POLE, TerraFloraRules.UNDER, TerraFloraRules.DEBRIS]:
			if (layer_mask >> l) & 1 == 1:
				ls0.append(l)
		body.set_meta(&"todo", ls0)
		body.set_meta(&"layers_left", ls0.size())
		body.set_meta(&"trunks", 0)
		add_child(body, false, Node.INTERNAL_MODE_BACK)
		_coll[k] = body
	var todo_l: Array = body.get_meta(&"todo", [])
	if todo_l.is_empty():
		body.set_meta(&"layers_left", 0)
		return
	var ls := [todo_l.pop_front()]
	body.set_meta(&"todo", todo_l)
	body.set_meta(&"layers_left", todo_l.size())
	var n := int(body.get_meta(&"trunks", 0))
	var kept: Array = body.get_meta(&"trees", [])
	for t in cpu_trees(Rect2(k.x * COLL_CELL, k.y * COLL_CELL, COLL_CELL, COLL_CELL), ls):
		kept.append(t)
		var e: Dictionary = _sv[t["sv"]]
		var sc := float(t["s"])
		var r := float(e["trunk_r"]) * sc
		var p: Vector2 = t["p"]
		var base := Vector3(p.x - org.x, float(t["y"]) - org.y, p.y - org.z)
		var cs := CollisionShape3D.new()
		var b: Basis = t["basis"]
		match str(e["debris"]):
			"branches":
				cs.free()
				continue
			"log":
				# капсула вдоль ствола (ось +X варианта), центр — на высоте радиуса
				if r < 0.05:
					cs.free()
					continue
				var cap := CapsuleShape3D.new()
				cap.radius = r
				cap.height = maxf(2.0 * r + 0.01, float(e["H"]) * sc * 0.92)
				cs.shape = cap
				var ax := (b * Vector3.RIGHT).normalized()
				var up := (b * Vector3.UP).normalized()
				cs.transform = Transform3D(Basis(Quaternion(Vector3.UP, ax)), base + up * r)
				cs.set_meta(&"terra_snd_kind", "log")          # 22.11: звук — валежник как ствол (рассеяние леса)
			"rock", "stump":
				var cyl := CylinderShape3D.new()
				var bd: Vector2 = e["bound"]
				var hgt := maxf(0.2, 2.0 * bd.x * sc)
				cyl.radius = maxf(0.1, r * (0.85 if str(e["debris"]) == "rock" else 1.05))
				cyl.height = hgt
				cs.shape = cyl
				cs.position = base + Vector3(0.0, 0.5 * hgt, 0.0)
				# 22.11: звук — валун и пень препятствие и отражатель (окклюзия X1, эхо X4); камень — как бетон
				# (допущение: таблицы поглощения природного камня в MATERIALS нет), пень — дерево
				cs.set_meta(&"terra_snd_kind", str(e["debris"]))
				cs.set_meta(&"terra_snd_material", "concrete" if str(e["debris"]) == "rock" else "wood")
			_:
				# 12.11: кусты — не стена (раздвигаются шейдером, terra_actor); тонкие деревца и подрост — тоже стволы
				# (раньше тоньше 5 см — без коллизии: сквозь молодые деревья проходили)
				if int(e["kind"]) == 2:
					cs.free()
					continue
				r = maxf(r, 0.045)
				var cyl := CylinderShape3D.new()
				cyl.radius = r
				cyl.height = 4.0
				cs.shape = cyl
				cs.position = base + Vector3(0.0, 1.6, 0.0)
				cs.set_meta(&"terra_snd_kind", "trunk")        # 22.11: звук — ствол: не стена (хвост и листва леса)
		body.add_child(cs)
		n += 1
	body.set_meta(&"trunks", n)
	body.set_meta(&"trees", kept)


## 13.11: деревья (как cpu_trees, все древесные ярусы) в прямоугольнике мира — из клеток коллизии у камеры, без
## пересчёта правил (прицел излома спрашивает часто); клеток ещё нет — их деревьев нет.
func trees_cached(rect_w: Rect2) -> Array:
	var out := []
	for k in _coll:
		var b: Node = _coll[k]
		if b == null or not is_instance_valid(b):
			continue
		var cell := Rect2(k.x * COLL_CELL, k.y * COLL_CELL, COLL_CELL, COLL_CELL)
		if not cell.intersects(rect_w):
			continue
		for t in b.get_meta(&"trees", []):
			if rect_w.has_point(t["p"]):
				out.append(t)
	return out


## 13.11: вариант (вид × вариант правил) по номеру sv из cpu_trees: сетки LOD 0–2 ("meshes"), H, trunk_r, kind...
func variant(sv: int) -> Dictionary:
	return _sv[sv] if sv >= 0 and sv < _sv.size() else {}


## 13.11: убрать дерево t (из cpu_trees) из леса — его место займёт своя сетка (сломанное, пень): кандидат правил
## вычеркнут (GPU — со следующего прохода, ЦП — сразу), клетку коллизии — заново, куски ЦП — заново.
func cut_tree(t: Dictionary) -> void:
	rules.add_cut(t["p"])
	var p: Vector2 = t["p"]
	var k := Vector2i(floori(p.x / COLL_CELL), floori(p.y / COLL_CELL))
	var b: Node = _coll.get(k)
	if b != null:
		if is_instance_valid(b):
			b.free()
		_coll.erase(k)
	_cpu_version += 1
	_regen = true


## 13.11: мировое положение дерева t из cpu_trees (основание, поворот, наклон и размер) — как у экземпляра на GPU.
func tree_transform(t: Dictionary) -> Transform3D:
	var org := _origin()
	var p: Vector2 = t["p"]
	return global_transform * Transform3D(t["basis"], Vector3(p.x - org.x, float(t["y"]) - org.y, p.y - org.z))


func _clear_collision() -> void:
	for k in _coll:
		var b: Node = _coll[k]
		if is_instance_valid(b):
			b.free()
	_coll.clear()


## Стволов в коллизии сейчас.
func collision_trunks() -> int:
	var n := 0
	for k in _coll:
		var b: Node = _coll[k]
		if is_instance_valid(b):
			n += int(b.get_meta(&"trunks", 0))
	return n


# ======================= сводка =======================

## Настоящие треугольники в кадре по счётчикам с GPU (Godot считает indirect по ёмкости): (видимые, тень на каскад);
## сетки — треугольники варианта, воксели — 2 на воксель уровня.
func real_tris() -> Vector2i:
	var vis := 0
	var sh := 0
	for gi in _groups.size():
		var g: Dictionary = _groups[gi]
		if g.is_empty() or not bool(g.get("vis", false)):
			continue
		var n: int = int(g.get("count", 0))
		var e: Dictionary = _sv[gi / SLOTS]
		var slot: int = gi % SLOTS
		var t := 0
		if slot <= 2:
			t = int(e["tris"][slot])
		elif slot == SH_MESH:
			t = int(e["tris"][2])
		else:
			var lv := slot - VOX0 if slot < SH_MESH else int(e["vshadow"])
			t = 2 * int(e["vlevels"][lv]["count"]) if lv >= 0 and lv < (e["vlevels"] as Array).size() else 0
		if slot >= SH_MESH:
			sh += n * t
		else:
			vis += n * t
	return Vector2i(vis, sh)


## 26.11: то же по слотам (LOD 0, 1, 2, уровни вокселей…): [треугольников, экземпляров] — куда уходит геометрия кадра.
func real_tris_by_slot() -> Array:
	var out := []
	for i in SLOTS:
		out.append(Vector2i.ZERO)
	for gi in _groups.size():
		var g: Dictionary = _groups[gi]
		if g.is_empty() or not bool(g.get("vis", false)):
			continue
		var n: int = int(g.get("count", 0))
		var e: Dictionary = _sv[gi / SLOTS]
		var slot: int = gi % SLOTS
		if slot >= SH_MESH:
			continue
		var t := 0
		if slot <= 2:
			t = int(e["tris"][slot])
		else:
			var lv := slot - VOX0
			t = 2 * int(e["vlevels"][lv]["count"]) if lv >= 0 and lv < (e["vlevels"] as Array).size() else 0
		out[slot] += Vector2i(n * t, n)
	return out


var _st_t := 0


func _update_stats() -> void:
	if Time.get_ticks_msec() - _st_t < 250:
		return
	_st_t = Time.get_ticks_msec()
	var by_slot := []
	by_slot.resize(SLOTS)
	by_slot.fill(0)
	var by_sp := {}
	var inst := 0
	var shadow := 0
	var live := 0
	var made := 0
	var dc := 0
	var dcs := 0
	var cap := 0
	var over := 0
	var shown_empty := 0
	var by_kind := [0, 0, 0, 0]
	if _gpu_on:
		for gi in _groups.size():
			var g: Dictionary = _groups[gi]
			var slot := gi % SLOTS
			var n := mini(_counts[gi] if gi < _counts.size() else 0, int(g.get("cap", 0)))
			over += maxi(0, (_counts[gi] if gi < _counts.size() else 0) - int(g.get("cap", 0)))
			if g.is_empty():
				continue
			made += 1
			cap += int(g["cap"])
			if n <= 0 and bool(g.get("vis", false)):
				shown_empty += 1
			if n <= 0 or not bool(g.get("vis", false)):
				continue
			by_slot[slot] += n
			live += 1
			if slot >= SH_MESH:
				shadow += n
				dcs += int(g["surfaces"])
			else:
				inst += n
				dc += int(g["surfaces"])
				var sid: String = _sv[gi / SLOTS]["id"]
				by_sp[sid] = int(by_sp.get(sid, 0)) + n
				by_kind[int(_sv[gi / SLOTS]["kind"])] += n
	else:
		for k in _cpu_chunks:
			var node: Node = _cpu_chunks[k]["node"]
			if not is_instance_valid(node):
				continue
			for mi in node.get_children():
				var slot: int = mi.get_meta(&"slot", 0)
				var n: int = (mi as MultiMeshInstance3D).multimesh.instance_count
				made += 1
				live += 1
				cap += n
				by_slot[slot] += n
				var surf: int = (mi as MultiMeshInstance3D).multimesh.mesh.get_surface_count()
				if slot >= SH_MESH:
					shadow += n
					dcs += surf
				else:
					inst += n
					dc += surf
					var sid: String = _sv[int(mi.get_meta(&"sv", 0))]["id"]
					by_sp[sid] = int(by_sp.get(sid, 0)) + n
					by_kind[int(_sv[int(mi.get_meta(&"sv", 0))]["kind"])] += n
	var ready := 0
	var vready := 0
	var mb := 0
	var vb := 0
	for e in _sv:
		if e["state"] == "ready":
			ready += 1
			mb += int(e["bytes"])
		if e["vox"] == "ready":
			vready += 1
			vb += int(e["vbytes"])
	stats = {"variants": _sv.size(), "ready": ready, "vox_ready": vready, "groups": made, "live": live,
		"instances": inst, "shadow": shadow, "by_slot": by_slot, "by_species": by_sp, "draw_calls": dc,
		"draw_calls_shadow": dcs, "overflow": over, "regens": gpu_runs, "cap": cap, "mesh_mb": mb / 1048576.0,
		"vox_mb": vb / 1048576.0, "build_ms": _built_ms, "wall_ms": _wall_ms, "gpu": _gpu_on,
		"trunks": collision_trunks(), "reach": reach_all() if not _sv.is_empty() else 0.0, "by_kind": by_kind,
		"shown_empty": shown_empty}


# ======================= FL1 / FL2: свет под пологом (forest_light_plan.md) =======================

## Карта полога у камеры (terra_canopy_map.glsl): LAI крон над каждым метром окна по тем же правилам, что деревья, —
## шейдеры рельефа, растений, камней, дорог гасят рассеянный свет неба (видимость неба, FL1) и прямой свет солнца
## сквозь кроны дальше карт теней (FL2) — terra_canopy.gdshaderinc, глобальные униформы terra_canopy_*.
@export var canopy_light := true:
	set(v):
		canopy_light = v
		_cmap_sig = ""
## Гашение неба на единицу LAI (G · Ω): видимость неба V = exp(−k · LAI крон над точкой)
@export_range(0.0, 1.5, 0.05) var canopy_sky_k := 0.35:
	set(v):
		canopy_sky_k = v
		_canopy_globals()
## Тень солнца сквозь полог дальше карт теней (FL2): 0 — нет, 1 — полная
@export_range(0.0, 1.0, 0.05) var canopy_sun := 1.0:
	set(v):
		canopy_sun = v
		_canopy_globals()
## Доля света, рассеянного листвой вниз (просвет и отражение листьев): под пологом светлее, чем только «дыры» в небо
@export_range(0.0, 0.5, 0.01) var canopy_scatter := 0.18:
	set(v):
		canopy_scatter = v
		_canopy_globals()
## Ширина полусферы: радиус усреднения LAI — доля высоты крон над точкой
@export_range(0.25, 2.0, 0.05) var canopy_spread := 1.0:
	set(v):
		canopy_spread = v
		_canopy_globals()
## Множитель LAI крон (оценка по площади карточек листвы)
@export_range(0.2, 3.0, 0.05) var canopy_lai_k := 1.0:
	set(v):
		canopy_lai_k = v
		_cmap_sig = ""
## Сторона окна (текселей) и шаг (м)
@export var canopy_size := 1024
@export var canopy_texel := 1.0

## FL5: лес в RT-сцене (движок Mariner, E12): кроны-эллипсоиды и стволы окна карты полога — только для лучей
## (TerraRtForest, слой TerraRtProxy.LAYER). Для DDGI и трассированных теней солнца; строится по той же карте полога
## (считается и без canopy_light), при каждом её пересчёте.
@export var rt_forest := false:
	set(v):
		rt_forest = v
		if not v:
			_rtf_clear()
		_cmap_sig = ""
## Что лучи уже считают лесом сами (когда RT-лес построен), FL1 / FL2 тогда это не повторяют (иначе двойное
## затемнение): 1 — тень солнца (трассированные тени: FL2 «тени деревьев вдали» выкл.), 2 — небо (DDGI: гашение неба
## под пологом FL1 выкл. — DDGI затеняет рассеянный свет сам, а AO материала умножает и его).
@export_flags("Sun (RT shadows)", "Sky (DDGI)") var rt_covers := 0:
	set(v):
		rt_covers = v
		_canopy_globals()
var rt_forest_node: TerraRtForest = null
var _rtf_gen := 0
var _rtf_meta := {}

## LAI кроны: по густоте листвы вида (площадь карточек LOD 0 на площадь проекции кроны, x) относительно обычной
## широколиственной (x ≈ LAI_REF_X — «рябина», «ива», «сакура»): LAI = LAI_REF · √(x / LAI_REF_X), в пределах
## LAI_MIN..LAI_MAX (сосна ~3, береза ~4, ель, ясень — 7). Площадь карточек сама по себе — не площадь листьев (карточки
## перекрываются, прозрачны по краям), поэтому только относительная мера.
const LAI_REF := 4.5
const LAI_REF_X := 15.0
const LAI_MIN := 1.5
const LAI_MAX := 7.0
## Радиус кроны в карте — доля crown_radius статистики генератора (та — полуразмах по диагонали × 1.4, с запасом)
const CROWN_R_K := 0.6
## LAI ветвей и ствола без листвы (зимой лиственный лес не прозрачен)
const WOOD_LAI := [0.6, 0.4, 0.3, 0.0]
## Ярусы карты: canopy, under, pole (буфер клеток: по ярусу подряд)
const CANOPY_LAYERS := [TerraFloraRules.CANOPY, TerraFloraRules.UNDER, TerraFloraRules.POLE]
const CANOPY_PARAMS_V4 := 58

var _sh_cmap := RID()
var _pl_cmap := RID()
var _sh_cmip := RID()
var _pl_cmip := RID()
var _cmap_tex := RID()
var _cmap_views: Array = []
var _cmap_wrap: Texture2DRD = null
var _cmap_c := Vector2(INF, INF)
var _cmap_sig := ""
var _cmap_t := 0
var _cmap_blits := -1
var _cmap_rect := Vector4.ZERO     ## окно (локальные оси узла): угол x, z, сторона, вкл
var _cmap_globals := -1
var canopy_runs := 0               ## пересчётов карты (проверки)
var _cmap_cells_size := 0
var _cmap_pushed := {}


## Крона варианта при размере 1 (по листве сетки LOD 0): низ и верх листвы над основанием (м; 5-й и 99-й процентили
## высот вершин листвы — редкие свисающие ветки и карточки ниже не опускают крону), площадь карточек листвы (м²).
## Без поверхности листвы (мёртвая древесина, хвощи) — по рамке сетки.
func _crown_of(e: Dictionary, m: Mesh) -> Vector4:
	var ys := PackedFloat32Array()
	if m is ArrayMesh:
		for i in m.get_surface_count():
			if (m as ArrayMesh).surface_get_name(i) != "leaves":
				continue
			var v: PackedVector3Array = m.surface_get_arrays(i)[Mesh.ARRAY_VERTEX]
			var step := maxi(1, v.size() / 4000)
			for k in range(0, v.size(), step):
				ys.append(v[k].y)
	var ab := m.get_aabb()
	var lo := ab.position.y + 0.35 * ab.size.y
	var hi := ab.end.y
	if ys.size() >= 8:
		ys.sort()
		lo = maxf(ys[int(ys.size() * 0.05)], 0.0)
		hi = ys[mini(ys.size() - 1, int(ys.size() * 0.99))]
	return Vector4(lo, maxf(hi, lo + 0.3), float((e["cards"] as Array)[0]), 0.0)


## Доля листвы на дереве по времени года (как _crown_color: распускание — листопад; хвойные — 1)
func _leaf_on(e: Dictionary) -> float:
	var mats := TerraPlantVoxels.mesh_materials(e["meshes"][0]) if e["meshes"][0] != null else []
	var lm: ShaderMaterial = mats[1] if mats.size() > 1 else null
	if lm == null or bool(lm.get_shader_parameter("evergreen")):
		return 1.0
	var s := _season()
	var lo: Vector2 = lm.get_shader_parameter("leaf_out") if lm.get_shader_parameter("leaf_out") is Vector2 else Vector2(0.28, 0.36)
	var lf: Vector2 = lm.get_shader_parameter("leaf_fall") if lm.get_shader_parameter("leaf_fall") is Vector2 else Vector2(0.8, 0.9)
	return smoothstep(lo.x, lo.y, s) * (1.0 - smoothstep(lf.x, lf.y, s))


## Таблица крон вариантов (terra_canopy_map.glsl, binding 3): радиус, низ, верх (м при размере 1), LAI (0 — не в карте:
## не готов, мёртвая древесина) и наибольший радиус по ярусу (canopy, under, pole).
func _crown_table() -> Dictionary:
	var f := PackedFloat32Array()
	var rmax := [0.0, 0.0, 0.0, 0.0]
	var lai_sum := 0.0
	var n := 0
	for e in _sv:
		var kd := int(e["kind"])
		var cr: Vector4 = e.get("crown", Vector4.ZERO)
		var r := float(e.get("crown_r", 0.0))
		if e["state"] != "ready" or kd == 3 or r <= 0.05 or cr.w < 0.0:
			f.append_array([0.0, 0.0, 0.0, 0.0])
			continue
		var x := cr.z / (PI * r * r)
		var lai := clampf(LAI_REF * sqrt(x / LAI_REF_X), LAI_MIN, LAI_MAX) * _leaf_on(e) + float(WOOD_LAI[kd])
		f.append_array([r * CROWN_R_K, cr.x, cr.y, lai])
		# ярус по виду: деревья — canopy, жердняк — pole, кусты — under
		var li := 0 if kd == 0 else (3 if kd == 1 else 1)
		rmax[li] = maxf(rmax[li], r * CROWN_R_K * SCALE_MAX)
		lai_sum += lai
		n += 1
	if f.is_empty():
		f.resize(4)
	return {"f": f, "rmax": rmax, "lai": lai_sum / maxf(1.0, float(n)), "n": n}


func _canopy_off() -> void:
	_cmap_rect = Vector4.ZERO
	_cmap_pushed = {}
	if _canopy_has_globals():
		RenderingServer.global_shader_parameter_set(&"terra_canopy_rect", Vector4.ZERO)


func _canopy_has_globals() -> bool:
	if _cmap_globals < 0:
		_cmap_globals = 1 if ProjectSettings.has_setting("shader_globals/terra_canopy_rect") else 0
	return _cmap_globals == 1


## Глобальные униформы карты: окно в м сцены (оси узла — без поворота), гашение неба, сила тени, предел, ширина —
## только изменившиеся.
## terra_canopy_k: гашение неба, сила тени солнца, рассеяние, ширина. FL5: что уже дают лучи с лесом для лучей
## (построен, rt_covers) — 0: иначе двойное затемнение.
## 27.11 (замер dark_bench): гашение неба по карте полога и вместе с зондами DDGI. Зонды под пологом тень не
## затемняют (плотность, альбедо и само наличие крон в лучах — без разницы: 0.056 → 0.051), а сетка зондов — 46 м у камеры.
static var canopy_with_rt := true
## 28.11 (замеры dark_leaf_bench, crown_light_bench): когда небо уже гасят лучи (DDGI), карта полога гасила листья крон
## второй раз — почти чёрных точек листвы 12.5 % против 6.5 % без неё, земля та же (0.029 → 0.027). Доля гашения пологом у
## листьев крон и у коры при лучах (1 — как было), нижняя граница AO листа кроны (0 — нет). Без лучей — как было.
static var leaf_canopy_rt := 0.0
static var bark_canopy_rt := 1.0
static var leaf_ao_floor := 0.0
func canopy_k() -> Vector4:
	var rt_ok := rt_forest_node != null and rt_forest_node.is_built() and _rtf_want()
	return Vector4(0.0 if rt_ok and (rt_covers & 2) != 0 and not canopy_with_rt else canopy_sky_k,
		0.0 if rt_ok and (rt_covers & 1) != 0 else canopy_sun, canopy_scatter, canopy_spread)


func _canopy_globals(force_map := false) -> void:
	if not _canopy_has_globals() or not is_inside_tree():
		return
	if _cmap_rect.w < 0.5 or _cmap_wrap == null:
		_canopy_off()
		return
	var o := global_transform.origin
	var r := Vector4(_cmap_rect.x + o.x, _cmap_rect.y + o.z, _cmap_rect.z, 0.0)
	var k := canopy_k()
	if force_map or _cmap_pushed.is_empty():
		RenderingServer.global_shader_parameter_set(&"terra_canopy_map", _cmap_wrap)
	if _cmap_pushed.get("r") != r:
		RenderingServer.global_shader_parameter_set(&"terra_canopy_rect", r)
	if _cmap_pushed.get("k") != k:
		RenderingServer.global_shader_parameter_set(&"terra_canopy_k", k)
	var rt_sky := rt_forest_node != null and rt_forest_node.is_built() and _rtf_want() and (rt_covers & 2) != 0 and canopy_with_rt
	var lf := Vector4(leaf_ao_floor, leaf_canopy_rt if rt_sky else 1.0, bark_canopy_rt if rt_sky else 1.0, 0.0)
	if _cmap_pushed.get("lf") != lf:
		RenderingServer.global_shader_parameter_set(&"terra_leaf_fill", lf)
	_cmap_pushed = {"r": r, "k": k, "lf": lf}


## Карта полога вокруг камеры: заново, когда камера ушла на четверть окна, сменились правила, время года, густота
## ярусов, готовые варианты, сила LAI, или залиты новые слои высот (не чаще раза в 2 с).
func _canopy_update(gh: TerraGpuHeights, hrid: RID, org: Vector3, cp: Vector3) -> void:
	var want_rt := _rtf_want()
	if rt_forest_node != null:
		rt_forest_node.follow(org)
	if not (canopy_light or want_rt) or not _pl_cmap.is_valid() or not _canopy_has_globals():
		if _cmap_rect.w > 0.5 or not canopy_light:
			_canopy_off()
		if not want_rt:
			_rtf_clear()
		return
	var half := canopy_size * canopy_texel * 0.5
	var ct := _crown_table()
	if int(ct["n"]) == 0:
		return
	var sig := "%s|%.3f|%s|%d|%.2f|%.3f|%d|%.2f|%d|%d" % [rules.signature(), _season(), str(layer_density), canopy_size,
		canopy_texel, canopy_lai_k, int(ct["n"]), float(ct["lai"]), int(canopy_light), int(want_rt) * (1 + int(canopy_sky_k * 100.0))]
	var now := Time.get_ticks_msec()
	var blits_new := gh != null and gh.blits != _cmap_blits and now - _cmap_t > 2000
	if sig == _cmap_sig and _cmap_c.distance_to(Vector2(cp.x, cp.z)) < half * 0.25 and not blits_new:
		if _cmap_rect.w > 0.5:
			_canopy_globals()          # начало мира и узел могли сдвинуться
		return
	_cmap_sig = sig
	_cmap_t = now
	_cmap_blits = gh.blits if gh != null else -1
	_cmap_c = Vector2(snappedf(cp.x, canopy_texel * 8.0), snappedf(cp.z, canopy_texel * 8.0))
	var x0 := _cmap_c.x - half
	var z0 := _cmap_c.y - half
	var rmax: Array = ct["rmax"]
	# клетки ярусов окна (мировые индексы: точка клетки — правила, мир = локальные + начало) с запасом на крону
	var cells := []
	var coff := [0, 0, 0, 0]
	var total := 0
	for li in 4:
		if not CANOPY_LAYERS.has(li):
			cells.append([0, 0, 0, 0])
			continue
		var st := float(rules.steps[li])
		var m := float(rmax[li]) + st
		var gx0 := floori((x0 + org.x - m) / st)
		var gz0 := floori((z0 + org.z - m) / st)
		var nx := ceili((canopy_size * canopy_texel + 2.0 * m) / st) + 1
		if float(rmax[li]) <= 0.0:
			nx = 0
		cells.append([gx0, gz0, nx, nx])
		coff[li] = total
		total += nx * nx
	var f := PackedFloat32Array()
	f.append_array([x0, z0, canopy_texel, float(canopy_size)])
	f.append_array([org.x, org.z, org.y, float(gh.levels) if gh else 0.0])
	f.append_array([float(rules.bio_level), _water_level(), canopy_lai_k, 0.0])
	var ld: Array = layer_density
	f.append_array([float(ld[0]), float(ld[1]), float(ld[2]), float(ld[3])])
	f.append_array([float(rmax[0]), float(rmax[1]), 0.0, float(rmax[3])])
	var ints := PackedInt32Array()
	for li in 4:
		ints.append_array(cells[li])
	ints.append_array(coff)
	var la := PackedVector4Array()
	var lb := PackedVector4Array()
	if gh != null:
		var u := gh.uniforms(org.x, org.z)
		la = u["a"]
		lb = u["b"]
	var tail := PackedFloat32Array()
	for i in 24:
		var a: Vector4 = la[i] if i < la.size() else Vector4.ZERO
		tail.append_array([a.x, a.y, a.z, a.w])
	for i in 24:
		var b: Vector4 = lb[i] if i < lb.size() else Vector4.ZERO
		tail.append_array([b.x, b.y, b.z, b.w])
	var params := f.to_byte_array()
	params.append_array(ints.to_byte_array())
	params.append_array(tail.to_byte_array())
	var read_gen := -1
	if want_rt:
		_rtf_gen += 1
		read_gen = _rtf_gen
		_rtf_meta = {"gen": read_gen, "cells": cells, "coff": coff, "org": org}
	RenderingServer.call_on_render_thread(_rt_canopy.bind(params, (ct["f"] as PackedFloat32Array).to_byte_array(), hrid,
		cells, total, read_gen))
	if _cmap_wrap == null:
		_cmap_wrap = Texture2DRD.new()
	RenderingServer.force_sync()
	_cmap_wrap.texture_rd_rid = _cmap_tex
	_cmap_rect = Vector4(x0, z0, canopy_size * canopy_texel, 1.0)
	canopy_runs += 1
	if canopy_light:
		_canopy_globals(true)
	else:
		_canopy_off()          # карта только для RT-леса


func _rt_canopy(params: PackedByteArray, crowns: PackedByteArray, hrid: RID, cells: Array, total: int,
		read_gen := -1) -> void:
	if _rd == null or not _pl_cmap.is_valid() or not (_b.get("rules", RID()) as RID).is_valid() \
			or not (_b.get("spv", RID()) as RID).is_valid():
		return
	var N := canopy_size
	var mips := 1
	while (N >> mips) > 0:
		mips += 1
	if _cmap_tex.is_valid() and _rd.texture_get_format(_cmap_tex).width != N:
		for v in _cmap_views:
			_rd.free_rid(v)
		_rd.free_rid(_cmap_tex)
		_cmap_views = []
		_cmap_tex = RID()
	if not _cmap_tex.is_valid():
		var fmt := RDTextureFormat.new()
		fmt.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
		fmt.width = N
		fmt.height = N
		fmt.mipmaps = mips
		fmt.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT \
			| RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
		_cmap_tex = _rd.texture_create(fmt, RDTextureView.new())
		for mi in mips:
			_cmap_views.append(_rd.texture_create_shared_from_slice(RDTextureView.new(), _cmap_tex, 0, mi, 1,
				RenderingDevice.TEXTURE_SLICE_2D))
	if not (_b.get("cmap_params", RID()) as RID).is_valid():
		_b["cmap_params"] = _rd.uniform_buffer_create(CANOPY_PARAMS_V4 * 16)
	_rd.buffer_update(_b["cmap_params"], 0, params.size(), params)
	_rt_buf("cmap_crowns", crowns)
	var need := maxi(total, 1) * 32
	var cb: RID = _b.get("cmap_cells", RID())
	if not cb.is_valid() or int(_cmap_cells_size) < need:
		if cb.is_valid():
			_rd.free_rid(cb)
		_b["cmap_cells"] = _rd.storage_buffer_create(need)
		_cmap_cells_size = need
	var h := hrid if hrid.is_valid() and _rd.texture_is_valid(hrid) else _dummy_h
	var up := RDUniform.new()
	up.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
	up.binding = 0
	up.add_id(_b["cmap_params"])
	var uh := RDUniform.new()
	uh.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	uh.binding = 1
	uh.add_id(_sampler)
	uh.add_id(h)
	var ui := RDUniform.new()
	ui.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	ui.binding = 6
	ui.add_id(_cmap_views[0])
	var us := _rd.uniform_set_create([up, uh, _su(2, _b["rules"]), _su(3, _b["cmap_crowns"]), _su(4, _b["spv"]),
		_su(5, _b["cmap_cells"]), ui], _sh_cmap, 0)
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pl_cmap)
	_rd.compute_list_bind_uniform_set(cl, us, 0)
	for li in CANOPY_LAYERS:
		var c: Array = cells[li]
		if int(c[2]) <= 0:
			continue
		var pc := PackedInt32Array([0, li, 0, 0]).to_byte_array()
		_rd.compute_list_set_push_constant(cl, pc, pc.size())
		_rd.compute_list_dispatch(cl, ceili(int(c[2]) / 8.0), ceili(int(c[3]) / 8.0), 1)
	_rd.compute_list_add_barrier(cl)
	var ps := PackedInt32Array([1, 0, 0, 0]).to_byte_array()
	_rd.compute_list_set_push_constant(cl, ps, ps.size())
	_rd.compute_list_dispatch(cl, ceili(N / 8.0), ceili(N / 8.0), 1)
	_rd.compute_list_end()
	# мипы: среднее 2×2 по уровням (свой список: у шейдера мипов нет push constant)
	var sets := []
	cl = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pl_cmip)
	for mi in range(1, mips):
		if mi > 1:
			_rd.compute_list_add_barrier(cl)
		var us0 := RDUniform.new()
		us0.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		us0.binding = 0
		us0.add_id(_cmap_views[mi - 1])
		var us1 := RDUniform.new()
		us1.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		us1.binding = 1
		us1.add_id(_cmap_views[mi])
		var ms := _rd.uniform_set_create([us0, us1], _sh_cmip, 0)
		sets.append(ms)
		_rd.compute_list_bind_uniform_set(cl, ms, 0)
		var n := maxi(1, N >> mi)
		_rd.compute_list_dispatch(cl, ceili(n / 8.0), ceili(n / 8.0), 1)
	_rd.compute_list_end()
	_rd.free_rid(us)
	for ms in sets:
		_rd.free_rid(ms)
	# FL5: буфер клеток — RT-лесу (асинхронно: ответ приходит на потоке рендера через кадр-два)
	if read_gen >= 0:
		_rd.buffer_get_data_async(_b["cmap_cells"], _rtf_read.bind(read_gen), 0, maxi(total, 1) * 32)


# ---------------- FL5: лес в RT-сцене ----------------

func _rtf_want() -> bool:
	return rt_forest and TerraRtForest.supported() and is_inside_tree()


func _rtf_clear() -> void:
	_rtf_gen += 1
	if rt_forest_node != null:
		rt_forest_node.queue_free()
		rt_forest_node = null
		_canopy_globals()


## Ответ асинхронного чтения буфера клеток (поток рендера) — на главный поток.
func _rtf_read(data: PackedByteArray, gen: int) -> void:
	_rtf_ready.call_deferred(data, gen)


func _rtf_ready(data: PackedByteArray, gen: int) -> void:
	if gen != _rtf_gen or int(_rtf_meta.get("gen", -1)) != gen or not _rtf_want():
		return
	# вариант → радиус кроны в карте и радиус ствола при размере 1, цвет кроны вдали (время года)
	var vinfo := []
	for e in _sv:
		if e["state"] != "ready":
			vinfo.append({})
			continue
		vinfo.append({"r": float(e.get("crown_r", 0.0)) * CROWN_R_K, "trunk": float(e.get("trunk_r", 0.0)),
			"color": _crown_color(e) / 0.55})          # без самозатенения кроны растра вдали
	if rt_forest_node == null:
		rt_forest_node = TerraRtForest.new()
		add_child(rt_forest_node, false, Node.INTERNAL_MODE_BACK)
	rt_forest_node.k_extinction = maxf(canopy_sky_k, 0.05)
	rt_forest_node.build(data.to_float32_array(), _rtf_meta["cells"], _rtf_meta["coff"], vinfo, _rtf_meta["org"])
	rt_forest_node.follow(_origin())
	_canopy_globals()
