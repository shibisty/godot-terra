// TS2: рельеф Terrain Studio — сетка CDLOD (TerraCDLOD, экземпляры MultiMesh), высоты — terra_height.gdshaderinc.
// Экземпляр: MODEL_MATRIX — угол узла (локальные м) и размер (масштаб x/z), INSTANCE_CUSTOM = (уровень данных,
// начало морфинга, конец морфинга, ячеек по стороне: G или G/2 — четверть родителя; лишние вершины сетки G
// совпадают и дают вырожденные треугольники). Вершины сетки G×G в [0,1]²; морфинг съезжает нечётные вершины на сетку
// уровня грубее (по расстоянию до камеры: по горизонтали и высоте камеры над землёй — как в TerraCDLOD).
// Нормаль пикселя — по высотам уровня, выбранного по размеру пикселя (не по LOD сетки: освещение не «дышит»).
// TS6: материал — типы поверхностей (TerraSurfaceLibrary, массивы текстур) по control map: 4 соседних слова
// (по 2 поверхности) → веса, «авто» (id 63) раскрывается правилами (трава / земля / скала / снег / песок у воды),
// 3 самые весомые поверхности смешиваются по высоте текстуры; на крутых склонах — вторая проекция (бипланар),
// вблизи — анти-тайлинг (два сдвинутых отсчёта, Quilez); пористость → влажность, лужи.
shader_type spatial;
render_mode world_vertex_coords, cull_back, diffuse_burley, specular_schlick_ggx;
#ifdef TERRA_MPREPASS
render_mode material_prepass;   // патч GB4: fragment() — только в предпроходе; цветовой проход читает его итог с экрана
#endif
#ifdef TERRA_POMZ_FAR
render_mode depth_farther;      // патч E16b: DEPTH ниже — только дальше сетки (раннее отсечение закрытых пикселей остаётся)
#endif
// 24.11: время ветра/ряби - глобальная униформа (TerraTime), не TIME: шейдер с TIME заставляет редактор перерисовывать
// вид каждый кадр, даже когда всё стоит (замер стенда: 60 кадр/с в простое). TIME * x - как раньше (сек., сброс 3600).
global uniform float terra_time;
#include "res://addons/terra/shaders/terra_cloud_shadow.gdshaderinc"   // CL3: тени облаков
#include "res://addons/terra/shaders/terra_canopy.gdshaderinc"         // FL1 / FL2: свет под пологом

#include "res://addons/terra/shaders/terra_height.gdshaderinc"
#include "res://addons/terra/shaders/terra_snow.gdshaderinc"
// 13.11: мокрость и снег от движка (G4 / G4b, под укрытием G1 — нет); свои источники — max поверх
#include "res://addons/terra/shaders/terra_weather_in.gdshaderinc"

uniform float terra_grid = 32.0;           // ячеек на узел
uniform vec4 terra_cam = vec4(0.0);        // локальная позиция камеры xyz, w — высота камеры над землёй
// Кривизна планеты: радиус, м (0 — плоско). Сетка изгибается вокруг камеры: точка на расстоянии s по поверхности
// и высоте h → (R + h)·sin(s/R) по горизонтали, h·cos(s/R) − 2R·sin²(s/(2R)) по вертикали — дальнее уходит за
// горизонт и «вырастает» при приближении. Данные, коллизия, кисти — в плоских координатах (как во флайт-симах).
uniform float planet_radius = 6371000.0;
uniform float terra_spacing0 = 1.0;        // шаг уровня 0, м
uniform vec2 terra_origin_mod = vec2(0.0); // начало мира mod 8192 м — процедурный узор не прыгает при сдвиге
uniform bool show_lod = false;
uniform float snowline = 2200.0;
// снег — слоем поверх материалов (terra_snow.gdshaderinc): поверхность «снег» (auto[3]) из правил, краски и зон
// становится количеством снега, а не материалом; плюс снег из control map (биты 20–23, задача «снег») и погода
uniform bool snow_overlay = true;
// Способ смешивания поверхностей в переходах (TerraTerrain.blend_*; claude/terrain_tool_plan.md, раздел 62):
uniform int blend_mode = 0;            // 0 — по высоте материала (камень из щелей почвы), 1 — линейно по весам (мягко,
                                       // как splat), 2 — резко (сильнейший, без смешивания — стилизация, отладка)
uniform float blend_contrast = 1.0;    // резкость смешивания по высоте: ×вклад высоты и ×узость порога (0.25..4)
uniform float blend_noise = 0.0;       // рваность края шумом (0 — нет; 0.3 — заметно): к весу каждого слоя — свой шум
uniform float blend_noise_m = 0.8;     // м, крупность шума края
uniform bool blend_ragged = true;      // широкие переходы (лес ↔ грязь) — веса из смещённой шумом точки (рвано на метры)
uniform float snow_curv = 4.0;   // снег по форме: в ложбинах (кулуары, барранкосы) больше, на рёбрах меньше
uniform float origin_y = 0.0;              // начало по высоте (мировая высота = локальная + origin_y)
uniform vec3 brush_pos = vec3(0.0, -1.0, 0.0); // курсор кисти: x, z (локальные м), y — радиус (≤ 0 — нет)
uniform vec4 brush_color : source_color = vec4(1.0, 0.85, 0.2, 1.0);
uniform float brush_inner = 0.5; // внутреннее кольцо — доля радиуса (жёсткость кисти; ≥ 1 — нет)
uniform int overlay_level = -1;            // TS5: уровень полей признаков; < 0 — раскраски нет
uniform vec2 overlay_range = vec2(0.0, 1.0);
uniform int overlay_mode = 0;              // 0 — линейно, 1 — циклично (экспозиция), 2 — логарифм (сток)
uniform float overlay_alpha = 0.85;
uniform float perf_tick = 0.0;            // O0: замер — вид перерисовывается каждый кадр (значение не используется)

// ---- TS6: поверхности ----
uniform sampler2DArray surf_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray surf_normal : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform int surf_count = 0;
uniform bool surf_textured = false;
uniform vec4 surf_a[32];   // 1/масштаб, сила нормали, контраст высоты, пористость
uniform vec4 surf_b[32];   // оттенок rgb, множитель шероховатости
uniform vec4 surf_c[32];   // средний цвет rgb, крупная вариация
// TS6c: материалы лаборатории — атласы 4×4 угловых тайлов Ванга (слой на материал); d = (слой или −1, зерно
// раскладки, res / S, поле / S). Тайл ячейки — по хешу цветов её углов (как C++ mat_tile_index).
uniform vec4 surf_d[32];
uniform sampler2DArray surf_walb : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2DArray surf_wnrm : hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
// TS6c+: микроуровень (камера вплотную): e = (слой микроатласа или −1, зерно, res / S, поле / S),
// f = (1 / тайл микро м, сила, глубина рельефа для параллакса м, 0)
uniform vec4 surf_e[32];
uniform vec4 surf_g[32];   // TS6c: x — ширина перехода, м; y (14.11) — средний квадрат наклона нормалей плитки (E|p|²)
// TS6c: слои деталей поверх поверхностей (до 4): атласы Ванга деталей (albedo RGB + A покрытие, нормаль nx nz AO
// шероховатость, extra R — число объекта, G — высота над землёй)
uniform sampler2DArray det_alb : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2DArray det_nrm : hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2DArray det_ext : filter_linear, repeat_disable;
uniform int det_count = 0;
uniform vec4 det_a[4];     // слой атласа, зерно раскладки, res / S, поле / S
uniform vec4 det_b[4];     // 1 / тайл м, плотность в источнике, reach м за краем, плотность везде
uniform vec4 det_c[4];     // частота пятен 1/м, сила пятен, предел уклона (1 − cos), res
uniform int det_mask[4];   // поверхности-источники (биты)
uniform float det_distance = 40.0;      // ближе — разнос деталей за край источника (дальше — только внутри)
uniform float det_far = 1500.0;         // O3: дальше — слоёв деталей нет (гаснут с 0.7 этой дальности; вдали они дёшевы, а их средний цвет заметен)
uniform float surf3_distance = 100000.0; // O3: дальше — третья поверхность смеси только если её вес ≥ 25 % (выкл.: меняет цвет вдали)
uniform vec4 surf_f[32];
uniform sampler2DArray surf_malb : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2DArray surf_mnrm : hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float micro_distance = 8.0;        // дальше — микроуровня нет (только статистика: шероховатость)
uniform float pom_distance = 0.0;          // параллакс по высоте тайлов Ванга ближе этого, м (0 — выключен)
uniform int pom_steps = 24;                // наибольшее число шагов (под острым углом); сверху — меньше
// VP11: самозатенение параллакса (SPOM): сила 0..1 (0 — нет), шагов луча к солнцу; pom_sun.xyz — направление на
// солнце (локальные оси рельефа), w — доля прямого солнца в освещении пикселя для приближения без E16 (0 — солнца нет)
uniform float pom_shadow = 0.0;
uniform int pom_shadow_steps = 8;
// 16.11: параллакс без растяжения стенок: карта сдвигов координат цвета (TerraCore.stretch_offsets: RG, ±16 текселей
// атласа при полной глубине параллакса) и сила 0..1 (0 — как раньше; ставит рендерер, когда карта есть)
uniform sampler2DArray surf_woff : filter_linear_mipmap, repeat_disable;
uniform float pom_unstretch = 0.0;
// 16.11: сглаживание высоты для поиска параллакса (1 — как есть; 2, 4 — мип выше на 1, 2): проверка, не мелкий ли шум
// высоты даёт «мех» на боках камней
uniform float pom_smooth = 1.0;
// 16.11, отладка «меха»: множитель числа шагов поиска, резкость тайлов Ванга вблизи (0 — выкл.), множитель глубины
uniform float pom_dbg_steps = 1.0;
uniform float pom_dbg_sharp = 1.0;
uniform float pom_dbg_depth = 1.0;
// множитель следа выборки цвета / нормали материала (2 — мип выше на 1): проверка, не зернит ли слишком резкий мип
uniform float pom_dbg_grad = 1.0;
// 16.11: параллакс — мип грубее там, где он сдвигает точку: соседние пиксели попадают в далёкие точки текстуры, а мип
// выбирался по исходной — цвет и нормаль зернили попиксельно («мех» на боках камней; замер: шум соседних пикселей 9.2 →
// 5.7 при следе ×2). Сила 0..1 (0 — как было): след ×(1 + сила × доля глубины × (2 − cos угла взгляда))
uniform float pom_mip = 1.0;
uniform int rivulet_style = 1;             // 20.11: 1 — вода по руслам карты стока (широкие языки, как лужи; по умолчанию — решение пользователя 20.11: нити выглядели хуже), 0 — тонкие ручейки-нити
uniform float rivulet_flow = 0.0;          // 20.11: бег узора струек по склону вниз (0 — ручейки стоят: бегущая вода пока не выходит; 1 — как было)
uniform int perf_dbg = 0;                  // замер цены частей (stand_shots, "perf"): 1 — веса поверхностей не считаются (одна поверхность), 2 — нормаль сетки вместо выборок высоты, 3 — без шума n1 / n2, 4 — после расчёта весов одна главная поверхность
uniform float pom_depth_k = 1.0;           // TERRA_POMZ: доля глубины рельефа в буфере глубины (0 — плоская сетка; для сравнений)
uniform float pom_ao = 0.0;                // 15.11: затенение рассеянного света рельефом материала (щели, подножия камней), сила 0..1
uniform vec4 pom_sun = vec4(0.0, 1.0, 0.0, 0.0);
// 14.11, вариация по масштабам (не повторяется по координатам, бесшовна — функции мира): вес масштабов тона
// ~600 м, ~77 м (как было — единственный), ~9 м, ~1 м (ближе 120 м); сила — surf_c.w поверхности (крупная вариация).
uniform vec4 tone_scales = vec4(0.0, 1.0, 0.0, 0.0);
// оттенок: тёплее / холоднее по своему полю (~30 м и ~3 м), доля; шероховатость — тем же полем, доля
uniform float tone_hue = 0.0;
uniform float tone_rough = 0.0;
// 15.11: цветокоррекция земли (после смеси материалов, до света): x — насыщенность (1 — как есть), y — яркость, z — тепло
// (+ краснее / − холоднее, доля), w — не занято. Один регулятор вместо перепекания рецептов: подбор тона на стенде.
uniform vec4 ground_grade = vec4(1.0, 1.0, 0.0, 0.0);
// 14.11: доля возврата «света неровностей» вдали (1 — полностью; 0 — как было: даль светлее близи)
uniform float bump_keep = 0.0;   // компенсация потери неровностей вдали — выключена: на круг у камеры не влияла
// 14.11, отладка: normal_k — сила детальной нормали материала (0 — ровно); dbg_view 1 — цвет поверхности без света;
// 15.11: dbg_view 2 — рытвины: r — русло × сила, g — сила (уклон × пятна × дальность), b — сырое поле
uniform float normal_k = 1.0;
uniform int dbg_view = 0;
// 15.11: рытвины по линии стока на склонах: x — сила (0 — нет), y — расстояние между руслами, м, z — глубина, м,
// w — дальность, м; rill_slope — уклон (1 − n.y: 0.04 ≈ 16°, 0.2 ≈ 37°), с которого они появляются / в полную силу
uniform vec4 rill = vec4(0.0, 0.35, 0.06, 70.0);
uniform vec2 rill_slope = vec2(0.04, 0.2);
uniform int surf_auto[5];  // трава, земля, скала, снег, песок
uniform float wetness = 0.0;              // мокрость дождём без движка; с движком (G4) — WETNESS (TerraTerrain → Environment)
// 15.11: лужи (накопленная вода в низинах, 0..1) и сила дождя сейчас (круги на воде, струйки по наклону); под укрытием сверху (G1) — нет
uniform float puddle = 0.0;
uniform float rain_rate = 0.0;
uniform sampler2D wet_map : filter_linear, repeat_disable;   // 15.11: карта влаги окрестности (TerraPuddles): R сток, G вода аддона, B край, A ложбина
uniform vec4 wet_map_rect = vec4(0.0);                        // её участок в осях рельефа: x0, z0, ширина, глубина (ширина 0 — карты нет)
uniform float puddle_shader = 0.0;
uniform float dbg_wet = 0.0;             // отладка мокрости: 1 — струйки пурпурным, 2 — R: сила стока, G: уклон, B: мокрость      // 1 — лужи рисует шейдер рельефа (микрорельеф материала); по умолчанию лужи — вода аддона (TerraPuddles)
uniform float water_level = 0.0;
// WT1 (вода): местный уровень воды (карта воды аддона «Вода»: озёра, реки, лужи; уровень продолжен от уреза на ~10 м -
// мокрая полоса выше воды), мир м; те же окна, что высоты (terra_lv_a), свои маски слотов. Нет воды - TERRA_NONE.
uniform sampler2DArray terra_water : filter_nearest, repeat_enable;
uniform vec4 terra_wat_b[24];
uniform bool water_map_on = false;
uniform vec3 water_bed_tint = vec3(0.55, 0.6, 0.5);   // WT5: дно под водой водоёма - темнее и в цвет толщи
uniform int material_quality = 2;
uniform float origin_y_mod = 0.0;
uniform float soil_wetness = 0.6;          // TS6a: влажность почвы из правил (TWI, низины)
uniform vec4 zone_colors[32];              // TS6a: раскраска по зонам

// T1: воксельные куски рельефа (TerraVoxelChunk) — тот же шейдер (цвета совпадают на стыке), сетка куска —
// с voxel_mode. Дыры: маски «верх изменён» кусков в атласе (8 слотов по горизонтали), rect = (x0, z0, 1/шx, 1/шz) в
// локальных м. Рельеф не рисуется, где маска ≥ 0.5; кусок — наоборот (кроме подземных частей: тоннели под нетронутым
// верхом — глубже vox_tol под картой высот).
instance uniform bool voxel_mode = false;
uniform int vox_count = 0;
uniform vec4 vox_rect[16];
uniform float vox_tol[16];
uniform sampler2D vox_atlas : filter_linear, repeat_disable;
// VP8 / VP5: полог леса вдали (TerraFloraTrees, карта terra_flora_map.glsl): дальше конца леса деревьев нет — рельеф
// тонируется цветом крон по их покрытию (rgb — корень из линейного, a — покрытие), с flora_fade.x до полного к .y
uniform sampler2D flora_map : filter_linear, repeat_disable;
uniform vec4 flora_map_rect = vec4(0.0, 0.0, 1.0, 0.0);   // угол x, z (локальные м), сторона (м), вкл 1/0
uniform vec4 flora_fade = vec4(2000.0, 3000.0, 1.0, 0.92); // начало, полный тон (м), сила, шероховатость полога
// VP9: покров земли под растениями (та же ячейка, что flora_map): цвет трав и подстилки (rgb — корень из линейного), a —
// сила; просветы между травами вдали — не голая земля. flora_ground_k: вкл 1/0, сила, пятна шума (доля), дальность
// вблизи (м; 11.11: ячейка 48 м гасила рисунок почвы под ногами — тон от ¼ её до полного на ней, 0 — везде)
uniform sampler2D flora_ground : filter_linear, repeat_disable;
uniform vec4 flora_ground_k = vec4(0.0, 0.55, 0.4, 0.0);
// 14.11: земля под травами — рассеянный свет меньше на herb_ground_ao × покров трав (a карты flora_ground): под густой
// травой земля темнее травы (в тени полога у пучков не было тёмного основания). Прямое солнце — как было.
uniform float herb_ground_ao = 0.0;
// 26.11: дальняя трава без геометрии («ковёр»): там, где карта flora_ground показывает покров трав, рельеф рисует
// травинки сам. Луч зрения проходит слой трав высотой herb_carpet.w над землёй; слой делится на 6 срезов по высоте, в
// каждом — клетки herb_carpet_k.x с одной травинкой (высота, сдвиг и наклон — по хешу клетки). Пока срез луча короче
// клетки — проверяется сама травинка клетки; длиннее (пологий взгляд, даль) — покрытие по густоте
// 1 − exp(−пересечённых клеток · ширина). Срезы складываются сверху вниз. Силуэта у ковра нет (земля остаётся плоской).
// herb_carpet: вкл 1/0, начало (м), полный (м), высота трав (м). herb_carpet_k: клетка (м), полуширина травинки у
// основания и у кончика (доли клетки), сила ветра (м). Высота, клетка и ширины — допущения, подгонять по снимкам.
uniform vec4 herb_carpet = vec4(0.0, 18.0, 36.0, 0.45);
uniform vec4 herb_carpet_k = vec4(0.07, 0.30, 0.10, 0.04);
// 27.11: ковёр и вблизи, под геометрическим дёрном (подложка: земля между травинками не видна): x — сила вблизи
// (0 — ковра вблизи нет, как было), y — высота ковра вблизи, доля herb_carpet.w (ниже дёрна: травинки сеткой — поверх).
uniform vec2 herb_carpet_near = vec2(1.0, 0.8);
// 27.11: травинки ковра вблизи. Луч зрения идёт сквозь слой трав от его верха до земли по клеткам herb_carpet_blade.x
// (в клетке одна травинка: отрезок от основания до кончика, наклон — общий для места (шум 0.4 м, ветер) плюс свой);
// попадание — расстояние от луча до отрезка меньше полуширины (у основания herb_carpet_blade.y, к кончику — уже).
// Клеток вдоль луча больше 14–26 (пологий взгляд, дальше ~5 м) — переход к срезам с густотой (как вдали).
// x — клетка (м), y — полуширина у основания (м), z — наклон кончика (доля высоты), w — разброс высот (0..1).
// Числа — допущения, подгонять по снимкам.
// 27.11 04:30: числа — по расчёту шейдера вне движка (тот же код на numpy, кадр 960×540 с роста): при 0.025 / 0.004 /
// 0.45 травинка у камеры — около пикселя, наклон общий на 0.4 м («расчёсанная шерсть») — в кадре заливка цветом травы.
uniform vec4 herb_carpet_blade = vec4(0.032, 0.0075, 0.2, 0.65);
// цвет травинок вблизи (линейный; как у злаков plants.json #5a8a34) и сухой кончик; доля своего цвета против цвета карты
// 04:35: по снимку low_f травинки вышли сине-зелёными и тёмными рядом с жёлто-зелёной геометрической травой (та
// светится на просвет, ковёр освещён как земля — небом): тон теплее и светлее, доля цвета карты покрова 0.25 → 0.1
// 27.11 10:20: тон — цвет дёрна plants.json (grass_turf #4e8432, линейный 0.077, 0.23, 0.032) × 1.5 (у карточек дёрна —
// просвет и градиент к кончику, ковёр освещён как земля): был желтее и светлее карточного дёрна рядом
uniform vec3 herb_carpet_tint = vec3(0.115, 0.345, 0.048);
uniform vec3 herb_carpet_dry = vec3(0.52, 0.36, 0.08);       // сухой кончик — как color_dry дёрна (#c0a050)
// 27.11: виды в ковре. Пятнами ~5 м (шум) — широколистные травы (клевер, подорожник: лист шире и ниже, темнее);
// у доли травинок — цветок на кончике (белый / жёлтый). x — порог шума пятен (больше — пятен меньше), y — доля
// травинок с цветком, z — во сколько раз лист шире, w — во сколько раз ниже.
// 10:25: пятна — клевер (по фото «микроклевер»): куртины в несколько метров с чёткой границей, лист — кружок на
// черешке, темнее и ниже травы, цветёт густо (белые и розоватые головки выше листьев); между куртинами — светлая
// трава с редкими цветками. clover: доля цветущих черешков в куртине, во сколько раз головка выше листа.
uniform vec4 herb_carpet_kinds = vec4(0.52, 0.03, 3.2, 0.5);
uniform vec2 herb_carpet_clover = vec2(0.2, 1.3);
uniform vec3 herb_carpet_broad = vec3(0.07, 0.24, 0.06);
// VP9: проверка покрова травами (test/flora_gpu_check.gd): a > 0.5 — рельеф светится ключевым цветом rgb (видна
// голая земля — пиксели этого цвета)
uniform vec4 debug_key = vec4(0.0);

varying vec3 v_pos;
varying float v_valid;
varying float v_level;

// sin(x) / x без потери точности у нуля (ряд) — для кривизны планеты
float terra_sinc(float x) {
	if (abs(x) < 0.02) {
		float x2 = x * x;
		return 1.0 - x2 / 6.0 + x2 * x2 / 120.0;
	}
	return sin(x) / x;
}

// Turbo (Mikhailov 2019), полиномиальное приближение
vec3 turbo(float t) {
	t = clamp(t, 0.0, 1.0);
	const vec4 kr = vec4(0.13572138, 4.61539260, -42.66032258, 132.13108234);
	const vec4 kg = vec4(0.09140261, 2.19418839, 4.84296658, -14.18503333);
	const vec4 kb = vec4(0.10667330, 12.64194608, -60.58204836, 110.36276771);
	const vec2 kr2 = vec2(-152.94239396, 59.28637943);
	const vec2 kg2 = vec2(4.27729857, 2.82956604);
	const vec2 kb2 = vec2(-89.90310912, 27.34824973);
	vec4 v4 = vec4(1.0, t, t * t, t * t * t);
	vec2 v2 = v4.zw * v4.z;
	return vec3(dot(v4, kr) + dot(v2, kr2), dot(v4, kg) + dot(v2, kg2), dot(v4, kb) + dot(v2, kb2));
}

float hash2(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash2(i), hash2(i + vec2(1.0, 0.0)), f.x), mix(hash2(i + vec2(0.0, 1.0)), hash2(i + vec2(1.0)), f.x), f.y);
}

// 01:30: струйки. Что показала отладка: направление стока и уклон гладкие, ломался сам узор. Узор, повёрнутый
// на направление стока, считался от абсолютных координат (до 8192 м): плавное изменение угла сдвигало его на метры
// (круги, потом прямоугольники). Теперь узор считается в 4 фиксированных направлениях (0/45/90/135°, без вращения
// в пикселе), а направление стока только выбирает и смешивает два ближайших
vec2 rivulet_dir(vec2 pa, out float skc) {
	float rs2 = 16.0;
	int lr2 = clamp(int(floor(log2(rs2 / terra_spacing0))), 0, terra_levels - 1);
	rs2 = terra_spacing0 * exp2(float(lr2));
	float gl_ = terra_height(pa - vec2(rs2, 0.0), lr2);
	float gr_ = terra_height(pa + vec2(rs2, 0.0), lr2);
	float gd_ = terra_height(pa - vec2(0.0, rs2), lr2);
	float gu_ = terra_height(pa + vec2(0.0, rs2), lr2);
	vec2 gdv = vec2(gl_ - gr_, gd_ - gu_);
	float gll = length(gdv);
	skc = 0.0;
	if (gl_ > -1.0e29 && gr_ > -1.0e29 && gd_ > -1.0e29 && gu_ > -1.0e29 && gll > 0.01) {
		skc = smoothstep(0.03, 0.2, gll / (2.0 * rs2));    // на гребне/в лощине направление неопределено — гаснет
		return gdv / gll;
	}
	return vec2(0.0, 1.0);
}

// 20.11: ручеёк-нить поперёк уклона (u — поперёк, v — вдоль, м): параллельные извилистые нити через S м (как
// промоины дождя на голом склоне), у каждой — своё смещение, ширина и разрывы вдоль; изгиб — сдвиг u шумом по v,
// поэтому нити не замыкаются в петли и сходятся там, где сдвиг их сжимает. Мельче пикселя — бледнеет, а не рябит.
float rivulet_warp(float u, float v, float S, float seed) {
	return 1.1 * S * (vnoise(vec2(u * 0.25 / S + seed, v * 0.11)) - 0.5) + 0.25 * S * (vnoise(vec2(u * 0.8 / S + seed + 9.0, v * 0.45)) - 0.5)
			+ 0.35 * (vnoise(vec2(u * 0.9 + seed + 3.0, v * 0.6)) - 0.5) + 0.06 * (vnoise(vec2(u * 3.0 + seed, v * 2.2)) - 0.5);
}

float rivulet_line(float u, float v, float S, float hw, float seed, float pix) {
	float w = rivulet_warp(u, v, S, seed);
	float g = 1.0 + (rivulet_warp(u + 0.03, v, S, seed) - w) / 0.03;
	float x = (u + w) / S;
	float c = floor(x);
	float jit = 0.5 + 0.5 * (hash2(vec2(c, seed)) - 0.5);
	float dm = abs(fract(x) - jit) * S / max(abs(g), 0.3);
	float pres = step(0.2, hash2(vec2(c * 1.7, seed + 1.0)));
	float gaps = clamp((vnoise(vec2(c * 7.13 + seed, v * 0.12)) - 0.28) / 0.1, 0.0, 1.0);
	// ширина своя у нити и меняется вдоль неё; кромка мягкая (вода размывает край, а не линия краской)
	float wid = hw * (0.6 + 0.8 * hash2(vec2(c * 3.1, seed + 2.0))) * (0.55 + 0.9 * vnoise(vec2(c * 3.7 + seed, v * 0.35)));
	float we = max(wid, pix * 0.75);
	return (1.0 - smoothstep(we * 0.15, we, dm)) * (wid / we) * pres * gaps;
}

float rivulet_pat(vec2 q, int k, vec2 dwn, float t, float spd, float rvt, out float f1) {
	float ang = float(k) * 0.78539816;
	vec2 e = vec2(cos(ang), sin(ang));
	vec2 prp = vec2(-e.y, e.x);
	float sg = dot(dwn, e) >= 0.0 ? 1.0 : -1.0;
	float u = dot(q, prp);
	float v = dot(q, e) * sg - t * spd * 0.35;
	f1 = vnoise(vec2(u * 2.2, v * 0.35));            // вытянутые вдоль уклона ручейки (~3 м длиной, ~40 см шириной)
	float f2 = vnoise(vec2(u * 6.0 + 5.0, v * 0.9));
	return smoothstep(rvt, rvt + 0.10, f1 * 0.65 + f2 * 0.35);
}

float fbm(vec2 p) {
	float a = 0.5;
	float s = 0.0;
	for (int i = 0; i < 4; i++) {
		s += a * vnoise(p);
		p *= 2.03;
		a *= 0.5;
	}
	return s;
}

// 15.11: круги от капель на воде. Сетка ячеек (~0.4 и 0.25 м), в активной ячейке кольцо расходится от точки падения и
// гаснет; активных ячеек тем больше, чем сильнее дождь. Результат — наклон поверхности воды (x, z), 3×3 соседних ячеек.
vec2 terra_ripples(vec2 p, float t, float rate) {
	vec2 slope = vec2(0.0);
	for (int k = 0; k < 2; k++) {
		float sc = k == 0 ? 2.6 : 4.1;
		vec2 g = p * sc + float(k) * 19.7;
		vec2 id = floor(g);
		for (int j = -1; j <= 1; j++) {
			for (int i = -1; i <= 1; i++) {
				vec2 c = id + vec2(float(i), float(j));
				float h1 = hash2(c);
				float h2 = hash2(c + 7.3);
				float h3 = hash2(c + 3.1);
				if (h3 > 0.15 + 0.85 * rate) {
					continue;
				}
				vec2 ctr = c + vec2(h1, h2) * 0.8 + 0.1;
				float ph = fract(t * mix(0.7, 1.3, h2) + h1 * 5.0);
				vec2 dv = g - ctr;
				float d = length(dv) + 1e-4;
				float ring = d - ph * 0.55;
				float w = 0.07;
				float amp = (1.0 - ph) * (1.0 - ph) * smoothstep(0.0, 0.08, ph);
				slope += dv / d * (-2.0 * ring / (w * w)) * exp(-ring * ring / (w * w)) * amp * w * 0.8;
			}
		}
	}
	return slope;
}

// 15.11: рытвины. Узор — поле полос, вытянутое вдоль стока d (поперёк — период sc, вдоль — в 9 раз длиннее, русла
// извиваются). Направление стока плавно меняется по склону, а полосы в одной системе координат во всём мире
// разъехались бы (сдвиг ∝ расстояние от начала координат × поворот) — поэтому поле считается в рамках опорных точек
// сетки 6 м (рамка у каждой — своё смещение узора), четыре ближайшие смешиваются с сохранением размаха (÷ √Σw²).
vec2 rill_hash2(vec2 c) {
	return fract(sin(vec2(dot(c, vec2(127.1, 311.7)), dot(c, vec2(269.5, 183.3)))) * 43758.5453);
}

float rill_one(vec2 loc, vec2 d, float sc, vec2 off) {
	vec2 perp = vec2(-d.y, d.x);
	float u = dot(loc, perp) / sc + off.x * 50.0;
	float v = dot(loc, d) / (sc * 9.0) + off.y * 50.0;
	u += (vnoise(vec2(v * 1.7, u * 0.15 + 3.0)) - 0.5) * 1.6;
	return vnoise(vec2(u, v)) * 0.65 + vnoise(vec2(u * 2.3 + 11.0, v * 2.1)) * 0.35;
}

float rill_field(vec2 pp, vec2 d, float sc) {
	const float G = 6.0;
	vec2 cell = floor(pp / G);
	vec2 f = fract(pp / G);
	vec2 w = f * f * (3.0 - 2.0 * f);
	float c = 0.0;
	float w2 = 0.0;
	for (int k = 0; k < 4; k++) {
		vec2 o = vec2(float(k & 1), float(k >> 1));
		float wk = (o.x > 0.5 ? w.x : 1.0 - w.x) * (o.y > 0.5 ? w.y : 1.0 - w.y);
		c += (rill_one(pp - (cell + o) * G, d, sc, rill_hash2(cell + o)) - 0.5) * wk;
		w2 += wk * wk;
	}
	return 0.5 + c * inversesqrt(max(w2, 1e-4));
}

uint wang_mix(uint x) {
	x ^= x >> 16u;
	x *= 0x7feb352du;
	x ^= x >> 15u;
	x *= 0x846ca68bu;
	x ^= x >> 16u;
	return x;
}

uint wang_comb(uint a, uint b) {
	return wang_mix(a ^ (b + 0x9e3779b9u + (a << 6u) + (a >> 2u)));
}

uint wang_corner(ivec2 c, uint seed) {
	uint h = wang_comb(wang_comb(wang_mix(seed * 0x9E3779B1u + 0x51ED27u), uint(c.x)), uint(c.y));
	return (h >> 7u) & 1u;
}

// uv — в тайлах (мир / размер тайла); результат — uv атласа; grad — множитель производных
vec2 wang_uv(vec2 uv, vec4 d) {
	vec2 cell = floor(uv);
	ivec2 ic = ivec2(cell);
	uint s = uint(d.y);
	uint idx = wang_corner(ic, s) | (wang_corner(ic + ivec2(1, 0), s) << 1u) | (wang_corner(ic + ivec2(0, 1), s) << 2u)
		| (wang_corner(ic + ivec2(1, 1), s) << 3u);
	vec2 t = vec2(float(idx % 4u), float(idx / 4u));
	return (t + d.w + (uv - cell) * d.z) * 0.25;
}

// VP11: высота (A атласа Ванга, 0..1) поверхности pid в точке P (мир, м) — смесь проекций (верх xz, бок zy — по x,
// бок xy — по z) с весами w (x, y, z — как wsx, wt, wsz); производные — исходной точки (мипы не прыгают по шагам).
float tpom_h(vec3 P, int pid, vec3 w, vec3 dpx, vec3 dpy) {
	float psc = surf_a[pid].x;
	vec4 pd = surf_d[pid];
	float pk = pd.z * 0.25 * psc * pom_smooth;      // сглаживание высоты в поиске (множитель следа выборки)
	float h = 0.0;
	if (w.y > 0.0) {
		h += w.y * textureGrad(surf_walb, vec3(wang_uv(P.xz * psc, pd), pd.x), dpx.xz * pk, dpy.xz * pk).a;
	}
	if (w.x > 0.0) {
		h += w.x * textureGrad(surf_walb, vec3(wang_uv(P.zy * psc, pd), pd.x), dpx.zy * pk, dpy.zy * pk).a;
	}
	if (w.z > 0.0) {
		h += w.z * textureGrad(surf_walb, vec3(wang_uv(P.xy * psc, pd), pd.x), dpx.xy * pk, dpy.xy * pk).a;
	}
	return h;
}

// Резкое увеличение (вплотную, тексель больше ~1.5 пикселя): 4 соседних текселя с весами «билинейно ×
// exp(k·высота)» — край объекта (лист, камешек, след) проходит по перепаду высоты, а не размывается на тексель
// (как у SDF-текста). mag — пикселей на тексель.
void wang_sharp(vec2 wuv, float layer, float mag, inout vec4 a, inout vec4 nr) {
	if (mag < 1.3) {
		return;
	}
	vec2 ts = vec2(textureSize(surf_walb, 0).xy);
	vec2 tc = wuv * ts - 0.5;
	vec2 fl = floor(tc);
	vec2 f = tc - fl;
	ivec2 i0 = ivec2(fl);
	int li = int(layer + 0.5);
	vec4 a00 = texelFetch(surf_walb, ivec3(i0, li), 0);
	vec4 a10 = texelFetch(surf_walb, ivec3(i0 + ivec2(1, 0), li), 0);
	vec4 a01 = texelFetch(surf_walb, ivec3(i0 + ivec2(0, 1), li), 0);
	vec4 a11 = texelFetch(surf_walb, ivec3(i0 + ivec2(1, 1), li), 0);
	vec4 n00 = texelFetch(surf_wnrm, ivec3(i0, li), 0);
	vec4 n10 = texelFetch(surf_wnrm, ivec3(i0 + ivec2(1, 0), li), 0);
	vec4 n01 = texelFetch(surf_wnrm, ivec3(i0 + ivec2(0, 1), li), 0);
	vec4 n11 = texelFetch(surf_wnrm, ivec3(i0 + ivec2(1, 1), li), 0);
	float hm = max(max(a00.a, a10.a), max(a01.a, a11.a));
	const float k = 70.0;
	float w00 = (1.0 - f.x) * (1.0 - f.y) * exp(k * (a00.a - hm));
	float w10 = f.x * (1.0 - f.y) * exp(k * (a10.a - hm));
	float w01 = (1.0 - f.x) * f.y * exp(k * (a01.a - hm));
	float w11 = f.x * f.y * exp(k * (a11.a - hm));
	float ws = max(w00 + w10 + w01 + w11, 1e-6);
	vec4 sa = (a00 * w00 + a10 * w10 + a01 * w01 + a11 * w11) / ws;
	vec4 sn = (n00 * w00 + n10 * w10 + n01 * w01 + n11 * w11) / ws;
	float t = smoothstep(1.3, 3.0, mag);
	a = mix(a, sa, t);
	nr = mix(nr, sn, t);
}

// Веса поверхностей в точке p (control map + правила зон / встроенные правила): три сильнейшие и влажность почвы.
// Отдельно — чтобы спросить и в смещённой точке (широкие рваные переходы, плотность деталей у края источника).
struct TerraW {
	int i0;
	int i1;
	int i2;
	float w0;
	float w1;
	float w2;
	float wet;
	float snow;     // количество снега 0..1 (поверх материалов)
};

// WT1: местный уровень воды в точке p с уровня lv0 и грубее (ближайший отсчёт: уровень - категория по водоёму);
// слот заполнен, но воды нет - TERRA_NONE (грубее не смотрим: та же карта); слот не заполнен - уровень грубее.
float terra_water_at(vec2 p, int lv0) {
	if (!water_map_on) {
		return TERRA_NONE;
	}
	for (int lv = lv0; lv < terra_levels; lv++) {
		vec4 a = terra_lv_a[lv];
		vec4 b = terra_wat_b[lv];
		int mask = int(b.z);
		if (mask == 0) {
			continue;
		}
		vec2 u = (p - a.xy) / a.z;
		if (u.x < 0.0 || u.y < 0.0 || u.x >= a.w - 1.0 || u.y >= a.w - 1.0) {
			continue;
		}
		vec2 c = floor(u + 0.5);
		if (!terra_slot_ok(mask, c)) {
			continue;
		}
		ivec2 t = ivec2(mod(c + b.xy, a.w));
		float v = texelFetch(terra_water, ivec3(t.x, t.y, lv), 0).r;
		return v > -1.0e29 ? v : TERRA_NONE;
	}
	return TERRA_NONE;
}

// Уровень воды для берега и дна: общий (море) или местный, что выше.
float water_eff(vec2 p, int lv0) {
	return max(water_level, terra_water_at(p, lv0));
}

TerraW terra_weights(vec2 p, int lvn, float slope, float hw, float n1, float n2, float wl) {
	// --- веса поверхностей из control map ---
	vec4 cw;
	vec2 cf;
	terra_control4(p, lvn, cw, cf);
	int ids[12];
	float ws[12];
	int nw = 0;
	vec4 bw = vec4((1.0 - cf.x) * (1.0 - cf.y), cf.x * (1.0 - cf.y), (1.0 - cf.x) * cf.y, cf.x * cf.y);
	float snow_c = 0.0;
	for (int k = 0; k < 4; k++) {
		snow_c += bw[k] * float((int(cw[k] + 0.5) >> 20) & 15) / 15.0;
	}
	for (int k = 0; k < 8; k++) {
		int iw = int(cw[k / 2] + 0.5);
		float tt = float((iw >> 12) & 255) / 255.0;
		int id = (k % 2 == 0) ? (iw & 63) : ((iw >> 6) & 63);
		float w = bw[k / 2] * ((k % 2 == 0) ? 1.0 - tt : tt);
		if (w <= 0.0) {
			continue;
		}
		bool found = false;
		for (int j2 = 0; j2 < nw; j2++) {
			if (ids[j2] == id) {
				ws[j2] += w;
				found = true;
				break;
			}
		}
		if (!found) {
			ids[nw] = id;
			ws[nw] = w;
			nw++;
		}
	}
	// «авто» → правила
	float wa = 0.0;
	for (int j2 = 0; j2 < nw; j2++) {
		if (ids[j2] == 63 || ids[j2] >= surf_count) {
			wa += ws[j2];
			ws[j2] = 0.0;
		}
	}
	float soilwet = 0.0;
	if (wa > 0.0) {
		// «авто» → правила зон и слоёв (TerraZones), если посчитаны; иначе встроенные правила
		vec4 rw;
		vec2 rf;
		if (terra_rules4(p, lvn, rw, rf)) {
			vec4 rb = vec4((1.0 - rf.x) * (1.0 - rf.y), rf.x * (1.0 - rf.y), (1.0 - rf.x) * rf.y, rf.x * rf.y);
			for (int k = 0; k < 8; k++) {
				int iw = int(rw[k / 2] + 0.5);
				float tt = float((iw >> 12) & 255) / 255.0;
				int id = (k % 2 == 0) ? (iw & 63) : ((iw >> 6) & 63);
				float w = wa * rb[k / 2] * ((k % 2 == 0) ? 1.0 - tt : tt);
				if (k % 2 == 0) {
					soilwet += rb[k / 2] * float((iw >> 20) & 15) / 15.0;
				}
				if (w <= 0.0 || id >= surf_count) {
					continue;
				}
				bool found = false;
				for (int j2 = 0; j2 < nw; j2++) {
					if (ids[j2] == id) {
						ws[j2] += w;
						found = true;
						break;
					}
				}
				if (!found && nw < 12) {
					ids[nw] = id;
					ws[nw] = w;
					nw++;
				}
			}
			soilwet *= wa;
		} else {
			float rk = smoothstep(0.28, 0.42, slope + (n2 - 0.5) * 0.15);
			float sn = smoothstep(snowline - 150.0, snowline + 150.0, hw + (n1 - 0.5) * 300.0) * (1.0 - smoothstep(0.35, 0.55, slope));
			float sd = 1.0 - smoothstep(wl + 1.0, wl + 3.0, hw + (n2 - 0.5) * 2.0);
			float so = clamp(smoothstep(0.55, 0.72, n1) * 0.8 + smoothstep(0.16, 0.28, slope), 0.0, 1.0);
			// высокогорье: ниже снеговой линии на 300–900 м трава редеет — щебень, скала (шлак на вулкане)
			float alp = smoothstep(snowline - 900.0, snowline - 250.0, hw + (n2 - 0.5) * 200.0);
			rk = max(rk, alp * (0.55 + 0.35 * n1));
			so = max(so, alp);
			float w_rock = rk;
			float w_snow = sn * (1.0 - w_rock);
			float rest = 1.0 - w_rock - w_snow;
			float w_sand = rest * sd;
			float rest2 = rest - w_sand;
			float w_soil = rest2 * so;
			float aw[5] = float[5](rest2 - w_soil, w_soil, w_rock, w_snow, w_sand);
			for (int k = 0; k < 5; k++) {
				float w = aw[k] * wa;
				int id = surf_auto[k];
				if (w <= 0.0 || id < 0 || id >= surf_count) {
					continue;
				}
				bool found = false;
				for (int j2 = 0; j2 < nw; j2++) {
					if (ids[j2] == id) {
						ws[j2] += w;
						found = true;
						break;
					}
				}
				if (!found && nw < 12) {
					ids[nw] = id;
					ws[nw] = w;
					nw++;
				}
			}
		}
	}
	// снег — не материал: его доля → количество снега, под ним — остальные (или скала / земля по уклону)
	float snow_s = 0.0;
	if (snow_overlay && surf_auto[3] >= 0) {
		float tot = 0.0;
		for (int j2 = 0; j2 < nw; j2++) {
			tot += ws[j2];
		}
		for (int j2 = 0; j2 < nw; j2++) {
			if (ids[j2] == surf_auto[3]) {
				snow_s += ws[j2];
				ws[j2] = 0.0;
			}
		}
		if (snow_s > 0.0) {
			float rest = max(tot - snow_s, 0.0);
			if (rest < 0.5 * tot && nw < 12) {
				// под сплошным снегом — скала на склонах, земля на ровном
				int under = slope > 0.25 ? surf_auto[2] : surf_auto[1];
				if (under >= 0) {
					ids[nw] = under;
					ws[nw] = 0.5 * tot - rest;
					nw++;
				}
			}
			snow_s /= max(tot, 1e-5);
		}
	}
	// три самые весомые
	int sid[3] = int[3](-1, -1, -1);
	float sw[3] = float[3](0.0, 0.0, 0.0);
	for (int r = 0; r < 3; r++) {
		int best = -1;
		float bwv = 0.0;
		for (int j2 = 0; j2 < nw; j2++) {
			if (ws[j2] > bwv) {
				bwv = ws[j2];
				best = j2;
			}
		}
		if (best < 0) {
			break;
		}
		sid[r] = ids[best];
		sw[r] = bwv;
		ws[best] = 0.0;
	}
	TerraW o;
	o.i0 = sid[0];
	o.i1 = sid[1];
	o.i2 = sid[2];
	o.w0 = sw[0];
	o.w1 = sw[1];
	o.w2 = sw[2];
	o.wet = soilwet;
	o.snow = max(snow_c, snow_s);
	return o;
}

// Доля поверхностей маски (бит — номер поверхности) среди весов.
float terra_mask_w(TerraW t, int mask) {
	float s = max(t.w0 + t.w1 + t.w2, 1e-5);
	float m = 0.0;
	if (t.i0 >= 0 && ((mask >> t.i0) & 1) != 0) { m += t.w0; }
	if (t.i1 >= 0 && ((mask >> t.i1) & 1) != 0) { m += t.w1; }
	if (t.i2 >= 0 && ((mask >> t.i2) & 1) != 0) { m += t.w2; }
	return m / s;
}

// маска куска в точке (−1 — точка не в куске), его допуск — в tol
float vox_hole(vec2 p, out float tol) {
	tol = 0.0;
	for (int i = 0; i < 16; i++) {
		if (i >= vox_count) {
			break;
		}
		vec2 uv = (p - vox_rect[i].xy) * vox_rect[i].zw;
		if (uv.x >= 0.0 && uv.y >= 0.0 && uv.x <= 1.0 && uv.y <= 1.0) {
			tol = vox_tol[i];
			vec2 ts = vec2(textureSize(vox_atlas, 0));
			// слот i: столбцы [i·w, (i+1)·w) атласа; полтекселя у краёв — без подмешивания соседнего слота
			float w = ts.x / 16.0;
			float u = (float(i) * w + clamp(uv.x * w, 0.5, w - 0.5)) / ts.x;
			return texture(vox_atlas, vec2(u, uv.y)).r;
		}
	}
	return -1.0;
}

// ---- 18.11: плотная сетка ближней зоны со смещением по высоте материала ----
// detail_patch (экземпляр): x — половина стороны зоны, м (0 — обычная сетка), y — шаг вершин, м.
// detail_hole (общий): центр зоны xz (локальные м), половина стороны, вкл — основная сетка внутри зоны не рисуется.
instance uniform vec2 detail_patch = vec2(0.0);
uniform vec4 detail_hole = vec4(0.0);
varying vec3 v_disp;

// доля смещения геометрией (остальное — параллакс): 1 у камеры, 0 к краю зоны — там сетка плоская, как основная
float detail_k(vec2 p, float half_m) {
	float r = max(half_m - 0.5, 0.5);
	return 1.0 - smoothstep(r * 0.6, r, length(p - terra_cam.xz));
}

// высота рельефа уровня 0 в точке — по ТРЕУГОЛЬНИКУ ячейки (диагональ чередуется, как в TerraRenderer.grid_mesh)
float terra_tri_height(vec2 p) {
	float s = terra_spacing0;
	vec2 c = floor(p / s);
	vec2 t = p / s - c;
	float a = terra_height(c * s, 0);
	float b = terra_height((c + vec2(1.0, 0.0)) * s, 0);
	float cc = terra_height((c + vec2(0.0, 1.0)) * s, 0);
	float d = terra_height((c + vec2(1.0, 1.0)) * s, 0);
	if (a < -1.0e29 || b < -1.0e29 || cc < -1.0e29 || d < -1.0e29) {
		return -1.0e30;
	}
	if (mod(c.x + c.y, 2.0) < 0.5) {
		return t.x >= t.y ? a + (b - a) * t.x + (d - b) * t.y : a + (d - cc) * t.x + (cc - a) * t.y;
	}
	return t.x + t.y <= 1.0 ? a + (b - a) * t.x + (cc - a) * t.y : d - (d - cc) * (1.0 - t.x) - (d - b) * (1.0 - t.y);
}

// высота материала как tpom_h, но для вершинного шейдера: мип — по шагу вершин (step_m)
float tpom_h_lod(vec3 P, int pid, vec3 w, float step_m) {
	float psc = surf_a[pid].x;
	vec4 pd = surf_d[pid];
	float lod = max(log2(max(step_m * psc * pd.z * 0.25 * float(textureSize(surf_walb, 0).x), 1e-3)), 0.0);
	float h = 0.0;
	if (w.y > 0.0) {
		h += w.y * textureLod(surf_walb, vec3(wang_uv(P.xz * psc, pd), pd.x), lod).a;
	}
	if (w.x > 0.0) {
		h += w.x * textureLod(surf_walb, vec3(wang_uv(P.zy * psc, pd), pd.x), lod).a;
	}
	if (w.z > 0.0) {
		h += w.z * textureLod(surf_walb, vec3(wang_uv(P.xy * psc, pd), pd.x), lod).a;
	}
	return h;
}

void vertex() {
	v_disp = vec3(0.0);
	if (voxel_mode) {
		// сетка куска: вершины уже в мире (локальные м сцены), нормаль — сетки
		v_valid = 1.0;
		v_level = 0.0;
		VERTEX = VERTEX;
		v_pos = VERTEX;
	} else if (detail_patch.x > 0.0) {
		// 18.11, плотная сетка ближней зоны (TerraRenderer.detail_half): вершины — мировые xz; высота — по треугольникам
		// сетки рельефа уровня 0 (как рисует основная сетка — без щели по краю зоны), затем смещение по высоте
		// материала главной поверхности: настоящая геометрия бугров вместо параллакса (тени, силуэт, камни врезаются).
		vec2 p = VERTEX.xz;
		float h = terra_tri_height(p);
		v_valid = h > -1.0e29 ? 1.0 : 0.0;
		float s = terra_spacing0;
		vec3 n = vec3(0.0, 1.0, 0.0);
		vec3 disp = vec3(0.0);
		if (v_valid > 0.5) {
			float hl = terra_height(p - vec2(s, 0.0), 0);
			float hr = terra_height(p + vec2(s, 0.0), 0);
			float hd = terra_height(p - vec2(0.0, s), 0);
			float hu = terra_height(p + vec2(0.0, s), 0);
			if (hl > -1.0e29 && hr > -1.0e29 && hd > -1.0e29 && hu > -1.0e29) {
				n = normalize(vec3(hl - hr, 2.0 * s, hd - hu));
			}
			float k = detail_k(p, detail_patch.x);
			if (k > 0.0 && material_quality >= 2 && surf_textured) {
				vec2 q = p + terra_origin_mod;
				float n1 = fbm(q * 0.013);
				float n2 = fbm(q * 0.11);
				TerraW tw = terra_weights(p, 0, 1.0 - n.y, h + origin_y, n1, n2, water_eff(p, 0));
				int pid = tw.i0;
				if (pid >= 0 && surf_d[pid].x >= 0.0 && surf_f[pid].z > 0.0) {
					bool side = n.y < 0.93;
					vec3 w3 = pow(abs(n), vec3(8.0));
					w3 /= max(w3.x + w3.y + w3.z, 1e-6);
					vec3 pwt = side ? max(vec3(w3.x, w3.y, w3.z) - 0.1, vec3(0.0)) : vec3(0.0, 1.0, 0.0);
					pwt /= max(pwt.x + pwt.y + pwt.z, 1e-4);
					vec3 pw = vec3(q.x, h + origin_y_mod, q.y);
					float hm = tpom_h_lod(pw, pid, pwt, detail_patch.y);
					float depth = surf_f[pid].z * min(surf_a[pid].y, 1.0);
					disp = -n * (1.0 - hm) * depth * k;
				}
			}
		} else {
			h = -10000.0;
		}
		NORMAL = n;
		VERTEX = vec3(p.x, h, p.y);
		v_pos = VERTEX;
		v_level = 0.0;
		v_disp = disp;
	} else {
	int lv = int(INSTANCE_CUSTOM.x + 0.5);
	float node_size = MODEL_MATRIX[0][0];
	vec2 node_o = MODEL_MATRIX[3].xz;
	float cells = max(INSTANCE_CUSTOM.w, 1.0);
	float cell = node_size / cells;
	vec2 g = (VERTEX.xz - node_o) / cell;          // координаты в ячейках узла (0..cells)
	g = floor(g + 0.5);
	vec2 p = node_o + g * cell;
	float h0 = terra_height(p, lv);
	float dxz = length(p - terra_cam.xz);
	float d = length(vec2(dxz, terra_cam.w));
	float m = clamp((d - INSTANCE_CUSTOM.y) / max(INSTANCE_CUSTOM.z - INSTANCE_CUSTOM.y, 1e-3), 0.0, 1.0);
	vec2 odd = mod(g, 2.0);
	vec2 gm = g - odd * m;
	p = node_o + gm * cell;
	float h = terra_height(p, lv);
	v_valid = h > -1.0e29 ? 1.0 : 0.0;
	if (v_valid < 0.5) {
		h = -10000.0;
	}
	// нормаль вершины (свет вдали и тени) — по шагу уровня
	float s = cell * (1.0 + m);
	float hx = terra_height(p + vec2(s, 0.0), lv);
	float hz = terra_height(p + vec2(0.0, s), lv);
	if (hx < -1.0e29) { hx = h; }
	if (hz < -1.0e29) { hz = h; }
	NORMAL = normalize(vec3(h - hx, s, h - hz));
	VERTEX = vec3(p.x, h, p.y);
	v_pos = VERTEX;
	v_level = float(lv) + m;
	}
	if (planet_radius > 0.0) {
		vec2 p = v_pos.xz;
		float h = v_pos.y;
		vec2 dv = p - terra_cam.xz;
		float sd = length(dv);
		if (sd > 1e-3) {
			vec2 dir = dv / sd;
			float th = min(sd / planet_radius, 3.14159);
			float st = sin(th);
			float ct = cos(th);
			float hl = h - terra_cam.y + terra_cam.w;    // высота над землёй под камерой (центр изгиба — под ней)
			// R·sin θ и 2R·sin²(θ/2) — через sinc: у GPU sin() малого угла точен лишь абсолютно (~5e-7), а R·5e-7 —
			// это метры: вершины «плавали» бы при движении камеры
			float sc = terra_sinc(th);
			float sc2 = terra_sinc(th * 0.5);
			float horiz = (sd + hl * th) * sc;
			float vert = hl * ct - sd * th * 0.5 * sc2 * sc2;
			VERTEX = vec3(terra_cam.x + dir.x * horiz, terra_cam.y - terra_cam.w + vert, terra_cam.z + dir.y * horiz);
			// нормаль наклоняется вместе с поверхностью
			float nd = dot(NORMAL.xz, dir);
			vec2 nperp = NORMAL.xz - dir * nd;
			float nd2 = nd * ct + NORMAL.y * st;
			NORMAL = normalize(vec3(nperp.x + dir.x * nd2, -nd * st + NORMAL.y * ct, nperp.y + dir.y * nd2));
		}
	}
	VERTEX += v_disp;
}

void fragment() {
	if (v_valid < 0.5) {
		discard;
	}
	if (detail_hole.w > 0.5 && detail_patch.x <= 0.0 && !voxel_mode
			&& max(abs(v_pos.x - detail_hole.x), abs(v_pos.z - detail_hole.y)) < detail_hole.z) {
		discard;          // здесь рисует плотная сетка ближней зоны
	}
	float pom_ray = 0.0;        // длина луча взгляда от поверхности сетки до точки рельефа материала, м (TERRA_POMZ)
	vec2 p = v_pos.xz;
	float vtol;
	float vmask = vox_count > 0 ? vox_hole(p, vtol) : -1.0;
	float vdep = 0.0;
	if (voxel_mode) {
		float th = terra_height(p, 0);
		vdep = th > -1.0e29 ? th - v_pos.y : 0.0;
		// верх куска, совпадающий с картой высот, рисует рельеф; кусок — только изменённое и подземное
		// перекрытие с рельефом по краю дыры (кусок держит полосу, где маска ещё мала) — без щелей на стыке
		if (vmask < 0.1 && abs(vdep) < max(vtol, 0.05)) {
			discard;
		}
	} else if (vmask >= 0.75) {
		// рельеф уходит глубже внутрь полосы куска (маска расширена на ячейку): край рельефа лежит на верхе куска,
		// снизу (из ямы) он отсечён — щели «на небо» вдоль кромки нет
		discard;
	}
	// уровень для нормали — по размеру пикселя
	float fp = max(length(fwidth(p)), terra_spacing0);
	int lvn = clamp(int(floor(log2(fp / terra_spacing0))), 0, terra_levels - 1);
	float s = terra_spacing0 * exp2(float(lvn));
	float hl = TERRA_NONE;
	float hr = TERRA_NONE;
	float hd = TERRA_NONE;
	float hu = TERRA_NONE;
	if (perf_dbg != 2) {
		hl = terra_height(p - vec2(s, 0.0), lvn);
		hr = terra_height(p + vec2(s, 0.0), lvn);
		hd = terra_height(p - vec2(0.0, s), lvn);
		hu = terra_height(p + vec2(0.0, s), lvn);
	}
	vec3 n;
	if (voxel_mode) {
		n = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	} else if (hl < -1.0e29 || hr < -1.0e29 || hd < -1.0e29 || hu < -1.0e29) {
		n = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	} else {
		n = normalize(vec3(hl - hr, 2.0 * s, hd - hu));
	}
	float slope = 1.0 - n.y;
	if (voxel_mode && hl > -1.0e29 && hr > -1.0e29 && hd > -1.0e29 && hu > -1.0e29) {
		// у поверхности правила («авто»: трава / скала по уклону) — по уклону карты высот, а не сетки куска (нормаль
		// сетки на кромке выреза наклонена — была бы полоса скалы вдоль края ямы)
		float sh = 1.0 - normalize(vec3(hl - hr, 2.0 * s, hd - hu)).y;
		slope = mix(sh, slope, smoothstep(0.1, 0.5, abs(vdep)));
	}
	float hw = v_pos.y + origin_y;
	vec2 q = p + terra_origin_mod;
	float n1 = perf_dbg == 3 ? 0.5 : fbm(q * 0.013);
	float n2 = perf_dbg == 3 ? 0.5 : fbm(q * 0.11);
	float dist = length(v_pos - terra_cam.xyz);

	// --- веса поверхностей ---
	float wl_eff = water_eff(p, lvn);      // WT1: уровень воды по месту (море или водоём)
	TerraW tw;
	if (perf_dbg == 1) {
		tw.i0 = surf_auto[1] >= 0 ? surf_auto[1] : 0;
		tw.i1 = -1;
		tw.i2 = -1;
		tw.w0 = 1.0;
		tw.w1 = 0.0;
		tw.w2 = 0.0;
		tw.wet = 0.0;
		tw.snow = 0.0;
	} else {
		tw = terra_weights(p, lvn, slope, hw, n1, n2, wl_eff);
		if (perf_dbg == 4) {
			// замер: веса посчитаны, дальше — одна главная поверхность (цена остальных поверхностей смеси)
			tw.i1 = -1;
			tw.i2 = -1;
			tw.w0 = 1.0;
			tw.w1 = 0.0;
			tw.w2 = 0.0;
		}
	}
	// TS6c: ширина перехода пары поверхностей (surf_g.x, м): широкий (лес ↔ грязь) — веса из смещённой шумом точки
	// (рваный переход на метры), узкий (грязь ↔ камень) — резче смешивание по высоте ниже
	if (tw.i1 >= 0 && tw.w1 > 0.02 * (tw.w0 + tw.w1)) {
		float trw = max(surf_g[tw.i0].x, surf_g[tw.i1].x);
		if (blend_ragged && trw > 0.6 && dist < 400.0) {
			vec2 dq = vec2(fbm(q * (0.6 / trw)), fbm(q * (0.6 / trw) + vec2(31.7, 11.3))) - 0.5;
			tw = terra_weights(p + dq * trw * 1.8, lvn, slope, hw, n1, n2, wl_eff);
		}
	}
	if (voxel_mode) {
		// под картой высот (стены и свод пещеры, срез): почва, глубже — скала; переход неровный (шум)
		// стенки и свод — почва; крутой срез у самой поверхности — тоже почва (правило «авто» дало бы скалу)
		float under = max(smoothstep(0.1, 0.5, vdep), smoothstep(0.92, 0.6, n.y) * smoothstep(-0.3, 0.05, vdep));
		if (under > 0.0) {
			int soil = surf_auto[1];
			int rock = surf_auto[2];
			float rk = smoothstep(0.8, 2.2, vdep + 0.9 * (n2 - 0.5));
			tw.w0 *= 1.0 - under;
			tw.i1 = soil;
			tw.w1 = soil >= 0 ? under * (1.0 - rk) : 0.0;
			tw.i2 = rock;
			tw.w2 = rock >= 0 ? under * rk : 0.0;
			if (tw.w0 < 1e-4) {
				tw.i0 = rock >= 0 ? rock : soil;
				tw.w0 = 1e-4;
			}
		}
	}
	// O3: вдали третья поверхность смеси — только если заметна (каждая — до 3 проекций × 2 текстуры)
	if (tw.i2 >= 0 && dist > surf3_distance && tw.w2 < 0.25 * (tw.w0 + tw.w1 + tw.w2)) {
		// гаснет плавно (без линии на дальности), затем не считается совсем
		tw.w2 *= 1.0 - smoothstep(surf3_distance, surf3_distance * 1.5, dist);
		if (tw.w2 <= 0.0) {
			tw.i2 = -1;
		}
	}
	int sid[3] = int[3](tw.i0, tw.i1, tw.i2);
	float sw[3] = float[3](tw.w0, tw.w1, tw.w2);
	float soilwet = tw.wet;
	float wsum = max(sw[0] + sw[1] + sw[2], 1e-5);

	vec3 rdbg = vec3(0.0);
	vec3 col = vec3(0.0);
	float rough = 0.9;
	float por = 0.0;
	float hmix = 0.5;
	float hmat = 0.5 + (n2 - 0.5) * 0.6;   // высота материала 0..1 (низины текстуры) — для снега
	vec3 nd = n;              // нормаль с деталью
	float pom_sh = 1.0;       // VP11: самозатенение параллакса (1 — света не убавляет)
	float pom_vis = 1.0;      // 15.11: видимость неба в рельефе материала (1 — открыто)
	if (sid[0] < 0) {
		col = vec3(0.3, 0.3, 0.25);
	} else if (!surf_textured || material_quality == 0) {
		for (int r = 0; r < 3; r++) {
			if (sid[r] >= 0) {
				col += surf_c[sid[r]].rgb * sw[r] / wsum;
				por += surf_a[sid[r]].w * sw[r] / wsum;
			}
		}
		col *= 0.85 + 0.3 * n2;
	} else {
		// проекции: верхняя (xz) и, на склонах, боковая по доминирующей оси (бипланар)
		vec3 pw = vec3(q.x, v_pos.y + origin_y_mod, q.y);
		vec3 dpx = dFdx(pw);
		vec3 dpy = dFdy(pw);
		// трипланар: веса проекций (верх xz, бок zy — по x, бок xy — по z) ~ |n|⁸; раньше был бипланар по
		// доминирующей оси — на смене оси шов «ёлочкой», а пологие склоны тянули рисунок вдоль уклона
		bool side = material_quality >= 2 && n.y < 0.93;
		vec3 w3 = pow(abs(n), vec3(8.0));
		w3 /= max(w3.x + w3.y + w3.z, 1e-6);
		float wt = side ? w3.y : 1.0;
		float wsx = side ? w3.x : 0.0;
		float wsz = side ? w3.z : 0.0;
		bool notile = material_quality >= 2 && dist < 150.0;   // O3: анти-тайлинг дальше не заметен (было 400 м)
		// VP11: параллакс с самозатенением (SPOM) по высоте главной поверхности-материала (A атласа Ванга) — объём
		// вплотную, и на склонах: точка выборки сдвигается в касательной плоскости рельефа (по нормали n) вдоль луча
		// взгляда — всеми проекциями сразу (верх и бока трипланара), высота — смесь проекций с весом больше 0.1
		// (непрерывно: проекция у края веса в поиск не входит). Шаги — по углу (сверху 6, под острым углом до
		// pom_steps), сдвиг не больше 1.5 глубины (без размазывания вдоль взгляда), затем деление пополам — без
		// «ступенек» слоёв. Дальше 0.6 pom_distance глубина плавно гаснет — к pom_distance остаётся нормаль (без
		// линии). Без шума и дрожания по кадрам: под TAA / DLSS не «плывёт». Самозатенение — луч к солнцу по той же
		// карте высот (мягкий край: проникновение на 6 % глубины — у земли рельеф мелкий, иначе тень почти не видна),
		// только при pom_shadow > 0.
		float pom_grad_k = 1.0;     // множитель следа выборок материала под параллаксом
		float pom_off_k = 0.0;      // доля глубины параллакса в этой точке (для сдвигов цвета на стенках)
		if (material_quality >= 2 && pom_distance > 0.0 && dist < pom_distance && sid[0] >= 0
				&& surf_d[sid[0]].x >= 0.0 && surf_f[sid[0]].z > 0.0) {
			int pid = sid[0];
			vec3 vd = normalize(terra_cam.xyz - v_pos);
			float cv = dot(vd, n);
			// веса проекций для высоты: проекция с весом < 0.1 в поиск не входит (без разрыва у края её веса)
			vec3 pwt = side ? max(vec3(wsx, wt, wsz) - 0.1, vec3(0.0)) : vec3(0.0, 1.0, 0.0);
			pwt /= max(pwt.x + pwt.y + pwt.z, 1e-4);
			float pfade = 1.0 - smoothstep(pom_distance * 0.6, pom_distance, dist);
			// скользящий взгляд — глубина меньше (иначе «ступени» поиска и размазывание)
			float depth = surf_f[pid].z * min(surf_a[pid].y, 1.0) * pfade * smoothstep(0.05, 0.25, cv) * pom_dbg_depth;
			// плотная сетка: часть рельефа несёт геометрия (поиск параллакса — только по остатку), но затенение щелей и
			// самозатенение считаются по ПОЛНОЙ глубине: бугры в 2 см карта теней не различает, а без них ближняя земля
			// плоская по свету и расходится с дальней и с камнями
			float depth_full = depth;
			if (detail_patch.x > 0.0) {
				depth *= 1.0 - detail_k(v_pos.xz, detail_patch.x);
			}
			if (depth_full > 1e-4) {
				pom_off_k = pom_unstretch * depth / max(surf_f[pid].z, 1e-5);
				pom_grad_k = 1.0 + pom_mip * min(depth / max(surf_f[pid].z, 1e-5), 1.0) * (2.0 - clamp(cv, 0.0, 1.0));
				// сдвиг в касательной плоскости на единицу глубины (доли depth) вдоль луча взгляда внутрь рельефа
				vec3 tv = -(vd - n * cv) / max(cv, 0.05);
				float tvl = length(tv);
				if (tvl > 1.2) {
					tv *= 1.2 / tvl;      // 15.11: было 1.5 — на скользящем взгляде бока комьев вытягивались «иглами»
				}
				vec3 sh3 = tv * depth;
				int ns = int(mix(float(pom_steps), 6.0, clamp(cv, 0.0, 1.0)) * pom_dbg_steps);
				float stp = 1.0 / float(max(ns, 1));
				float lo = 0.0;
				float hi = 0.0;
				bool hit = false;
				for (int i = 1; i <= ns; i++) {
					float ld = float(i) * stp;
					if (1.0 - tpom_h(pw + sh3 * ld, pid, pwt, dpx, dpy) <= ld) {
						lo = ld - stp;
						hi = ld;
						hit = true;
						break;
					}
				}
				float th = 0.0;
				if (hit) {
					for (int k = 0; k < 5; k++) {
						float mid = (lo + hi) * 0.5;
						if (1.0 - tpom_h(pw + sh3 * mid, pid, pwt, dpx, dpy) <= mid) {
							hi = mid;
						} else {
							lo = mid;
						}
					}
					th = (lo + hi) * 0.5;
					pw += sh3 * th;
					pom_ray = th * depth * sqrt(1.0 + dot(tv, tv));
				}
				// 15.11: затенение рассеянного света рельефом: соседи выше точки (в касательной плоскости, 4 направления,
				// радиусы 4 и 12 см) закрывают небо — щели и подножия камней темнее; луч не нужен (не зависит от солнца)
				if (pom_ao > 0.0) {
					vec3 t1 = normalize(cross(n, abs(n.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
					vec3 t2 = cross(n, t1);
					float hc = tpom_h(pw, pid, pwt, dpx, dpy);
					float oc = 0.0;
					for (int k = 0; k < 4; k++) {
						vec3 dir = k == 0 ? t1 : (k == 1 ? t2 : (k == 2 ? -t1 : -t2));
						float h1 = tpom_h(pw + dir * 0.04, pid, pwt, dpx, dpy);
						float h2 = tpom_h(pw + dir * 0.12, pid, pwt, dpx, dpy);
						oc += clamp((h1 - hc) * depth_full / 0.04, 0.0, 1.0) * 0.6 + clamp((h2 - hc) * depth_full / 0.12, 0.0, 1.0) * 0.4;
					}
					pom_vis = 1.0 - pom_ao * 0.25 * oc;
				}
				// самозатенение: от точки пересечения (глубина th) — к солнцу, пока луч не выйдет наверх
				if (detail_patch.x > 0.0) {
					th = 1.0 - tpom_h(pw, pid, pwt, dpx, dpy);      // глубина точки в долях полной глубины (на геометрии — сама поверхность)
				}
				float cl = dot(pom_sun.xyz, n);
				if (pom_shadow > 0.0 && th > 0.02 && cl > 0.02) {
					// подъём на единицу глубины — сдвиг (pom_sun − n·cl) / cl; при низком солнце — не дальше 4 глубин
					vec3 tl = (pom_sun.xyz - n * cl) / cl;
					float tll = length(tl);
					if (tll > 4.0) {
						tl *= 4.0 / tll;
					}
					float occ = 0.0;
					int nsh = max(pom_shadow_steps, 1);
					for (int i = 1; i <= nsh; i++) {
						float u = th * float(i) / float(nsh);
						float sd = 1.0 - tpom_h(pw + tl * depth_full * u, pid, pwt, dpx, dpy);
						// луч на глубине th − u; поверхность выше луча (sd меньше) — тень; дальние заслоны — мягче
						occ = max(occ, clamp((th - u - sd) / 0.04, 0.0, 1.0) * (1.0 - 0.5 * float(i - 1) / float(nsh)));
					}
					pom_sh = 1.0 - occ * pom_shadow * smoothstep(0.02, 0.15, cl);
				}
			}
		}
		vec4 alb[3];
		vec4 nrm[3];
		float hb[3];
		float ha[3] = float[3](0.5, 0.5, 0.5);
		for (int r = 0; r < 3; r++) {
			alb[r] = vec4(0.0);
			nrm[r] = vec4(0.5, 0.5, 0.9, 1.0);
			hb[r] = -10.0;
			int id = sid[r];
			if (id < 0) {
				continue;
			}
			float sc = surf_a[id].x;
			vec4 wd = surf_d[id];
			bool wang = wd.x >= 0.0;
			float wk = wd.z * 0.25;
			// верх
			vec2 uv = pw.xz * sc;
			vec2 gx = dpx.xz * sc * pom_dbg_grad * pom_grad_k;
			vec2 gy = dpy.xz * sc * pom_dbg_grad * pom_grad_k;
			vec4 a;
			vec4 nr;
			if (wang) {
				vec2 wuv = wang_uv(uv, wd);
				a = textureGrad(surf_walb, vec3(wuv, wd.x), gx * wk, gy * wk);
				nr = textureGrad(surf_wnrm, vec3(wuv, wd.x), gx * wk, gy * wk);
				if (material_quality >= 2 && dist < 6.0 && pom_dbg_sharp > 0.5) {
					float tpx = max(length(gx * wk), length(gy * wk)) * float(textureSize(surf_walb, 0).x);
					wang_sharp(wuv, wd.x, 1.0 / max(tpx, 1e-5), a, nr);
				}
				if (r == 0 && pom_off_k > 0.001) {
					// цвет — по сдвинутым координатам: стенка камня берёт свои тексели (кромку верха и землю у подножия), а не
					// один растянутый; высота, нормаль, шероховатость и AO — геометрия, остаются на месте
					vec2 oc = (textureGrad(surf_woff, vec3(wuv, wd.x), gx * wk, gy * wk).rg - 0.50196)
							* (32.0 / float(textureSize(surf_walb, 0).x)) * pom_off_k;
					a.rgb = textureGrad(surf_walb, vec3(wuv + oc, wd.x), gx * wk, gy * wk).rgb;
				}
				vec4 me = surf_e[id];
				if (me.x >= 0.0) {
					// TS6c+: микроуровень (mip-фильтр по размеру пикселя), маска среднего уровня: в воде (гладко) зерна нет;
					// дальше micro_distance — только статистика (шероховатость)
					float msc = surf_f[id].x;
					// без pom_grad_k: размытие мипа под параллаксом нужно среднему уровню («мех» на боках), а зерно оно стирало
					vec2 mgx = dpx.xz * msc * pom_dbg_grad;
					vec2 mgy = dpy.xz * msc * pom_dbg_grad;
					float mres = me.z / max(1e-4, me.w) * 8.0;     // res (поле = 8)
					float tpp = max(length(mgx), length(mgy)) * mres;
					// mip-карты сами усредняют мелочь (без мерцания) — вес гаснет только по расстоянию
					float mw = 1.0 - smoothstep(micro_distance * 0.6, micro_distance, dist);
					float mmask = smoothstep(0.12, 0.3, nr.z) * surf_f[id].y;
					if (mw * mmask > 0.003) {
						float mk = me.z * 0.25;
						vec2 muv = wang_uv(pw.xz * msc, me);
						vec4 ma = textureGrad(surf_malb, vec3(muv, me.x), mgx * mk, mgy * mk);
						vec4 mn = textureGrad(surf_mnrm, vec3(muv, me.x), mgx * mk, mgy * mk);
						float k = mw * mmask;
						// множитель вокруг 1: текстура читается как sRGB → линейное среднее серого 0.5 — 0.21 (× 2 давало 0.42: тёмный
						// круг радиусом micro_distance вокруг камеры)
						a.rgb *= mix(1.0, ma.r / 0.21, k);
						nr.xy = clamp(nr.xy + (mn.xy - 0.5) * k, 0.0, 1.0);
						nr.z = mix(nr.z, nr.z * (0.6 + 0.8 * mn.z), k);
						nr.w *= mix(1.0, mn.w, k);
					}
					// мельче пикселя: усреднённые микрограни → шире распределение (Toksvig-подобно)
					nr.z = min(1.0, nr.z + 0.06 * max(1.0 - mw, smoothstep(1.0, 8.0, tpp)) * mmask);
				}
			} else {
				a = textureGrad(surf_albedo, vec3(uv, float(id)), gx, gy);
				nr = textureGrad(surf_normal, vec3(uv, float(id)), gx, gy);
			}
			if (notile && !wang) {
				// анти-тайлинг: второй отсчёт со сдвигом, выбор по низкочастотному шуму (Quilez, «texture repetition» 3)
				float l = vnoise(uv * 0.37) * 8.0;
				float il = floor(l);
				float fl = fract(l);
				vec2 offa = sin(vec2(3.0, 7.0) * il);
				vec2 offb = sin(vec2(3.0, 7.0) * (il + 1.0));
				vec4 a1 = textureGrad(surf_albedo, vec3(uv + offa, float(id)), gx, gy);
				vec4 a2 = textureGrad(surf_albedo, vec3(uv + offb, float(id)), gx, gy);
				vec4 n1t = textureGrad(surf_normal, vec3(uv + offa, float(id)), gx, gy);
				vec4 n2t = textureGrad(surf_normal, vec3(uv + offb, float(id)), gx, gy);
				float tb = smoothstep(0.2, 0.8, fl - 0.1 * dot(a1.rgb - a2.rgb, vec3(1.0)));
				a = mix(a1, a2, tb);
				nr = mix(n1t, n2t, tb);
			}
			// возмущение нормали в мире: верхняя проекция — оси x и z
			vec3 pert = vec3(nr.x * 2.0 - 1.0, 0.0, nr.y * 2.0 - 1.0) * wt;
			if (side) {
				// боковые проекции (каждая — если её вес заметен)
				a *= wt;
				vec2 nzw = nr.zw * wt;
				for (int ax = 0; ax < 2; ax++) {
					float ws = ax == 0 ? wsx : wsz;
					if (ws < 0.01) {
						continue;
					}
					vec2 uv2 = (ax == 0 ? pw.zy : pw.xy) * sc;
					vec2 gx2 = (ax == 0 ? dpx.zy : dpx.xy) * sc;
					vec2 gy2 = (ax == 0 ? dpy.zy : dpy.xy) * sc;
					vec4 as;
					vec4 ns;
					if (wang) {
						vec2 wuv2 = wang_uv(uv2, wd);
						as = textureGrad(surf_walb, vec3(wuv2, wd.x), gx2 * wk, gy2 * wk);
						ns = textureGrad(surf_wnrm, vec3(wuv2, wd.x), gx2 * wk, gy2 * wk);
					} else {
						as = textureGrad(surf_albedo, vec3(uv2, float(id)), gx2, gy2);
						ns = textureGrad(surf_normal, vec3(uv2, float(id)), gx2, gy2);
					}
					vec2 d = ns.xy * 2.0 - 1.0;
					pert += (ax == 0 ? vec3(0.0, d.y, d.x) : vec3(d.x, d.y, 0.0)) * ws;
					a += as * ws;
					nzw += ns.zw * ws;
				}
				float wsum3 = wt + (wsx >= 0.01 ? wsx : 0.0) + (wsz >= 0.01 ? wsz : 0.0);
				a /= wsum3;
				nr = vec4(nr.xy, nzw / wsum3);
				pert /= wsum3;
			}
			alb[r] = a;
			ha[r] = a.a;
			nrm[r] = vec4(pert, nr.w);
			nrm[r].xyz *= surf_a[id].y;
			hb[r] = sw[r] / wsum + a.a * surf_a[id].z * 0.5 * blend_contrast;
			if (blend_noise > 0.0 && dist < 600.0) {
				hb[r] += (fbm(q / max(0.05, blend_noise_m) + vec2(float(r) * 17.3, float(id) * 5.1)) - 0.5) * blend_noise
					* (1.0 - smoothstep(300.0, 600.0, dist));
			}
			nrm[r] = vec4(nrm[r].xyz, nr.w);
			// шероховатость — в b исходного nr
			alb[r].a = nr.z * surf_b[id].w;
		}
		// смешивание по высоте
		// резкость перехода — по более узкой из пары (камень режет сразу, лесная земля — мягко)
		float trn = sid[1] >= 0 ? min(surf_g[sid[0]].x, surf_g[sid[1]].x) : 1.0;
		// вдали (рисунок высот материала мельче пикселя) смешивание по высоте даёт резкий край пятна — полоса
		// расширяется до всей ширины перехода весов (почти линейно): пятна зон с высоты — с мягким краем
		float band = mix(mix(0.03, 0.3, smoothstep(0.05, 2.0, trn)), 1.0, smoothstep(60.0, 400.0, dist));
		float mx = max(hb[0], max(hb[1], hb[2])) - band / max(0.1, blend_contrast);
		float b0 = max(hb[0] - mx, 0.0);
		float b1 = max(hb[1] - mx, 0.0);
		float b2 = max(hb[2] - mx, 0.0);
		if (blend_mode == 1) {
			// линейно: веса как есть (шум края — тоже к весам)
			float hn = blend_noise > 0.0 ? 1.0 : 0.0;
			b0 = sid[0] >= 0 ? max(mix(sw[0] / wsum, hb[0] - ha[0] * surf_a[sid[0]].z * 0.5 * blend_contrast, hn), 0.0) : 0.0;
			b1 = sid[1] >= 0 ? max(mix(sw[1] / wsum, hb[1] - ha[1] * surf_a[sid[1]].z * 0.5 * blend_contrast, hn), 0.0) : 0.0;
			b2 = sid[2] >= 0 ? max(mix(sw[2] / wsum, hb[2] - ha[2] * surf_a[sid[2]].z * 0.5 * blend_contrast, hn), 0.0) : 0.0;
		} else if (blend_mode == 2) {
			float hm = max(hb[0], max(hb[1], hb[2]));
			b0 = hb[0] >= hm ? 1.0 : 0.0;
			b1 = hb[1] >= hm && b0 == 0.0 ? 1.0 : 0.0;
			b2 = hb[2] >= hm && b0 + b1 == 0.0 ? 1.0 : 0.0;
		}
		float bs = max(b0 + b1 + b2, 1e-5);
		vec3 bwt = vec3(b0, b1, b2) / bs;
		vec3 pert = vec3(0.0);
		float ao = 0.0;
		rough = 0.0;
		hmix = 0.0;
		hmat = 0.0;
		float nvar = 0.0;
		float tone_v = 0.5 * tone_scales.y * (n1 - 0.5);
		vec3 tone_tint = vec3(1.0);
		float tone_r = 0.0;
		if (tone_scales.x + tone_scales.z + tone_scales.w + tone_hue + tone_rough > 0.0) {
			float near1 = 1.0 - smoothstep(40.0, 120.0, dist);
			tone_v += 0.5 * (tone_scales.x * (fbm(q * 0.0017 + 31.7) - 0.47) + tone_scales.z * (n2 - 0.47));
			if (tone_scales.w * near1 > 0.001) {
				tone_v += 0.5 * tone_scales.w * near1 * (fbm(q * 0.9 + 7.3) - 0.47);
			}
			float hv = (fbm(q * 0.033 + 91.1) - 0.47) + 0.5 * near1 * (fbm(q * 0.31 + 53.9) - 0.47);
			tone_tint = vec3(1.0 + tone_hue * hv, 1.0, 1.0 - tone_hue * hv * 1.4);
			tone_r = tone_rough * hv;
		}
		for (int r = 0; r < 3; r++) {
			int id = sid[r];
			if (id < 0) {
				continue;
			}
			float w = bwt[r];
			vec3 cc = alb[r].rgb * surf_b[id].rgb;
			// крупная вариация цвета (14.11: по масштабам, tone_scales; по умолчанию — один, ~77 м, как было)
			cc *= max(1.0 + surf_c[id].w * tone_v, 0.2);
			nvar += surf_g[id].y * surf_a[id].y * surf_a[id].y * w;
			cc *= mix(vec3(1.0), tone_tint, surf_c[id].w);
			col += cc * w;
			rough += alb[r].a * w;
			pert += nrm[r].xyz * w;
			ao += nrm[r].w * w;
			por += surf_a[id].w * w;
			hmix += (hb[r] - sw[r] / wsum) * w;
			hmat += ha[r] * w;
		}
		col *= mix(1.0, ao, 0.6);
		{
			float gl_ = dot(col, vec3(0.299, 0.587, 0.114));
			col = mix(vec3(gl_), col, ground_grade.x) * ground_grade.y * vec3(1.0 + ground_grade.z, 1.0, 1.0 - ground_grade.z * 1.2);
		}
		rough = clamp(rough * (1.0 + tone_r), 0.02, 1.0);
		// 14.11: свет неровностей вдали. Вблизи нормаль пикселя наклонена (комья) — после нормировки её доля вдоль
		// средней нормали меньше 1, поверхность в среднем темнее ровной. Вдали мип-карты усредняют наклон к нулю, и та же
		// земля светлела на ~20 % (тёмный круг ~20 м у камеры, soil 14.11). Потерянный наклон возвращается множителем
		// 1 / √(1 + E|p|²): доля — по размеру пикселя на земле против размера комьев.
		float px_m = max(length(dpx), length(dpy));
		float lost = smoothstep(0.006, 0.07, px_m);
		col *= inversesqrt(1.0 + nvar * lost * bump_keep);
		// детальная нормаль гаснет вдали (мип-карты нормалей не сохраняют наклон)
		float fade = 1.0 - smoothstep(150.0, 600.0, dist);
		nd = normalize(n + (pert - dot(pert, n) * n) * fade * normal_k);
		// 15.11: рытвины по линии стока (направление — по уклону на 32 м)
		float rill_k = rill.x * smoothstep(rill_slope.x, rill_slope.y, slope) * (1.0 - smoothstep(rill.w * 0.6, rill.w, dist))
				* (1.0 - smoothstep(rill.y * 0.4, rill.y * 1.2, px_m));
		if (rill_k > 0.003 && !voxel_mode) {
			// направление стока — по уклону на 32 м: грубый уровень высот покрывает окрестность с большим запасом, поэтому нет
			// скачков направления на краях окон подробных уровней (они рвали узор прямоугольниками); рытвины идут по крупному склону
			float rs = 32.0;
			int lr = clamp(int(floor(log2(rs / terra_spacing0))), 0, terra_levels - 1);
			rs = terra_spacing0 * exp2(float(lr));
			float rl = terra_height(p - vec2(rs, 0.0), lr);
			float rr = terra_height(p + vec2(rs, 0.0), lr);
			float rd2 = terra_height(p - vec2(0.0, rs), lr);
			float ru = terra_height(p + vec2(0.0, rs), lr);
			vec2 gdir = vec2(rl - rr, rd2 - ru);       // вниз по склону
			float gl = length(gdir);
			if (rl > -1.0e29 && rr > -1.0e29 && rd2 > -1.0e29 && ru > -1.0e29 && gl > 0.01) {
				vec2 d = gdir / gl;
				// на гребне и в лощине уклон → 0, и направление стока перекидывается на 90–180° (на реальной карте высот это
				// прямые линии вдоль склона): рытвины там гаснут плавно, а не обрываются прямым краем
				rill_k *= smoothstep(0.05, 0.3, gl / (2.0 * rs));
				// пятна: где рытвины гуще (на ~50 м)
				rill_k *= mix(0.3, 1.0, smoothstep(0.1, 0.45, fbm(q * 0.021 + 5.5)));
				float e = rill.y * 0.2;
				float c0 = rill_field(q, d, rill.y);
				float c1 = rill_field(q + vec2(-d.y, d.x) * e, d, rill.y);
				float ch = 1.0 - smoothstep(0.26, 0.6, c0);          // русло
				rdbg = vec3(ch * rill_k, rill_k, c0);
				float ch1 = 1.0 - smoothstep(0.26, 0.6, c1);
				float tilt = rill.z * (ch1 - ch) / e;                 // dh/du: h = −глубина × русло (откосы круче дна)
				nd = normalize(nd + vec3(-d.y, 0.0, d.x) * tilt * rill_k * 1.2);
				col *= mix(1.0, 0.68, ch * rill_k);
				col *= 1.0 + 0.06 * (1.0 - ch) * rill_k;
				rough = mix(rough, min(rough + 0.08, 1.0), ch * rill_k);
			}
		}
		// TS6c: слои деталей (листья, хвоя, камни, мусор…) поверх поверхностей — объектами целиком: у объекта своё
		// случайное число (ext.r), видны объекты с числом < плотности (не градиентом). Плотность — от поверхностей-
		// источников (маска) с ослаблением на reach м за их краем, рваная (шум), без крутых склонов.
		// под землёй (стены пещеры) — без деталей поверхности (трава, листья)
		int det_n = (voxel_mode && vdep > 0.25) ? 0 : det_count;
		// O3: вдали деталей нет (их средний цвет — уже в поверхности), у края дальности — гаснут
		float det_fade = 1.0 - smoothstep(det_far * 0.7, det_far, dist);
		if (det_fade <= 0.0) {
			det_n = 0;
		}
		// O3: разнос за край источника — две точки на пиксель на все слои (было — по две на слой: до 8 расчётов весов)
		bool reach_on = det_n > 0 && dist < det_distance;
		TerraW twr[2];
		float rmax = 0.0;
		if (reach_on) {
			for (int di = 0; di < det_n; di++) {
				if (det_mask[di] != 0) {
					rmax = max(rmax, det_b[di].z);
				}
			}
			reach_on = rmax > 0.05;
		}
		if (reach_on) {
			float ang = fbm(q * 0.31) * 6.2832;
			for (int k = 0; k < 2; k++) {
				float a2 = ang + float(k) * 3.14159;
				vec2 o = vec2(cos(a2), sin(a2)) * rmax * (0.45 + 0.35 * vnoise(q * 0.7 + float(k) * 5.0));
				twr[k] = terra_weights(p + o, lvn, slope, hw, n1, n2, wl_eff);
			}
		}
		for (int di = 0; di < det_n; di++) {
			vec4 da = det_a[di];
			vec4 db = det_b[di];
			vec4 dc = det_c[di];
			float dd = db.w;
			if (det_mask[di] != 0) {
				float w0 = terra_mask_w(tw, det_mask[di]);
				float wr = 0.0;
				if (reach_on && db.z > 0.05 && w0 < 0.98) {
					// слой с меньшим разносом — слабее (точки на общем, наибольшем разносе)
					float kr = clamp(db.z / rmax, 0.0, 1.0) * 0.4;
					wr = (terra_mask_w(twr[0], det_mask[di]) + terra_mask_w(twr[1], det_mask[di])) * kr;
				}
				dd += db.y * max(w0, wr);
			}
			// пусто — без шума и выборок
			if (dd <= 0.002) {
				continue;
			}
			dd *= mix(1.0, 0.25 + 1.5 * fbm(q * dc.x + float(di) * 3.1), dc.y);
			dd *= 1.0 - smoothstep(dc.z - 0.04, dc.z, slope);
			dd *= det_fade;
			if (dd <= 0.002) {
				continue;
			}
			vec2 duv = wang_uv(pw.xz * db.x, da);
			vec4 al = texture(det_alb, vec3(duv, da.x));
			vec4 ex = texture(det_ext, vec3(duv, da.x));
			// вблизи — по числу объекта, вдали (тексель мельче пикселя) — по средней доле
			float tpp = length(dpx.xz) * db.x * dc.w;
			float vis_s = al.a * clamp((dd - ex.r) * 25.0, 0.0, 1.0) * step(0.01, ex.r);
			float vis = mix(vis_s, al.a * clamp(dd, 0.0, 1.0), smoothstep(0.8, 2.5, tpp));
			if (vis <= 0.001) {
				continue;
			}
			vec4 dn = texture(det_nrm, vec3(duv, da.x));
			col = mix(col, al.rgb * mix(1.0, dn.b, 0.6), vis);
			rough = mix(rough, dn.a, vis);
			vec2 sl = dn.xy * 2.0 - 1.0;
			nd = normalize(mix(nd, normalize(n + vec3(sl.x, 0.0, sl.y) * 1.4 * fade), vis));
		}
	}
	// влажность: дождь и берег; пористые темнеют, плотные блестят; лужи на ровном в низинах текстуры
	float shore = 1.0 - smoothstep(wl_eff + 0.2, wl_eff + 1.5, hw);
#ifdef TERRA_G4
	float rain_wet = TERRA_SKY_WET;     // движок: Environment.wetness (TerraTerrain.wetness туда же), под укрытием — сухо
#else
	float rain_wet = wetness;
#endif
	// 15.11: плёнка сохнет пятнами — бугры и открытое места раньше, низины и тень дольше
	// 15.11: карта влаги окрестности: у камеры лужи и ручейки следуют стоку (откуда вода сходится), под водой аддона — без шейдерных луж
	vec4 wm = vec4(0.0);
	float wmk = 0.0;
	if (wet_map_rect.z > 0.5) {
		vec2 wuv = (p - wet_map_rect.xy) / wet_map_rect.zw;
		wmk = smoothstep(0.0, 0.06, min(min(wuv.x, 1.0 - wuv.x), min(wuv.y, 1.0 - wuv.y))) * (1.0 - smoothstep(25.0, 45.0, dist));
		if (wmk > 0.0) {
			wm = textureLod(wet_map, clamp(wuv, 0.0, 1.0), 0.0);
		}
	}
	float wpat = 0.5 * fbm(q * 0.6 + 40.0) + 0.5 * (1.0 - hmat);
	float rain_loc = smoothstep(0.85 * (1.0 - wpat) - 0.15, 0.85 * (1.0 - wpat) + 0.05, rain_wet) * smoothstep(0.0, 0.05, rain_wet);
	float wet = max(max(rain_loc, shore), soilwet * soil_wetness);
	// у воды аддона грунт насыщен: край и дно (чем больше воды накопилось, тем шире мокрая кромка)
	wet = max(wet, max(wm.b, wm.g) * wmk * smoothstep(0.02, 0.25, puddle));
	// 15.11: мокрое темнее у всех — пористое сильнее (камни и крупный песок тоже темнеют, вода между зёрен)
	col *= mix(1.0, mix(0.62, 0.34, por), wet);
	col = mix(col, pow(col, vec3(1.18)), wet * 0.7);      // мокрое — глубже и насыщеннее, без серой вуали
	// 14.11: под дождём — плёнка воды и на пористом (блестит; было 0.45 — почва под дождём оставалась матовой)
#ifdef TERRA_G4C
	// 16.11, патч G4c: плёнку воды считает движок (WET_FILM): вода заполняет микрорельеф лишь частью — шероховатость ×0.45
	// в пределах 0.06..0.25 и к горизонту до 0.04 (Френель), а не зеркало 0.02-0.06 прямо на щебне. Пористое впитывает —
	// плёнка слабее; вдали блик щебня зернится, поэтому плёнка с расстоянием слабеет (шероховатость остаётся сухой)
	float wet_film_k = wet * mix(1.0, 0.7, por) * (1.0 - 0.85 * smoothstep(20.0, 120.0, dist));
#else
	rough = mix(rough, mix(0.06, mix(0.45, 0.28, rain_wet), por), wet);
	// вдали зеркальный блик мокрого щебня зернится (нормаль мельче пикселя): размываем лепесток с расстоянием
	rough = mix(rough, max(rough, 0.55), wet * smoothstep(20.0, 120.0, dist));
#endif
	// WT5: дно водоёма (местный уровень выше общего): под водой темнее с глубиной и в цвет ила - сквозь воду озера
	// и реки оно видно таким (море - своё: толща в шейдере моря)
	if (wl_eff > water_level + 0.001 && hw < wl_eff) {
		float dep = wl_eff - hw;
		col *= mix(vec3(1.0), water_bed_tint * mix(1.0, 0.55, smoothstep(0.5, 4.0, dep)), smoothstep(0.0, 0.3, dep));
	}
	float pud_k = 0.0;      // 14.11: лужа — подстилка и дальняя карта флоры её не закрывают
#ifdef TERRA_G4
	float shel = wetness > 0.05 ? clamp(TERRA_SKY_WET / wetness, 0.0, 1.0) : 1.0;   // под укрытием сверху (G1) вода не копится
#else
	float shel = 1.0;
#endif
	float pl = puddle * shel * puddle_shader * (1.0 - smoothstep(0.4, 0.9, wm.b) * wmk) * (1.0 - smoothstep(25.0, 70.0, dist));
	if (pl > 0.01) {
		// 15.11: вода заполняет низины высоты материала (hmat) до уровня lvl; уровень выше в больших котловинах (пятна 20 м);
		// только на ровном. Кромка — мокрая тёмная полоса, зеркало — гладкая нормаль + круги дождя
		float pm = smoothstep(0.30, 0.55, fbm(q * 0.05));
		// только микролужи и только рядом с камерой (до ~26 м усыхают до нуля, дальше — одна мокрость: тёмная поверхность, блики);
		// большие впадины — вода аддона. Уровень от стока (куда сходится вода), не от крупной чаши: чаша давала круг с резким краем
		float conv = wm.r * wmk;
		float lvl = pl * (0.10 + 0.40 * conv) * (1.0 - smoothstep(8.0, 26.0, dist));
		float flat_k = smoothstep(0.988, 0.998, n.y);       // вода стоит только на ровном (до ~6°): на склоне стекает
		float dep = lvl - hmat;
		// кромка размыта шагом пикселя: вдали высота мельче пикселя, жёсткий порог давал муар и «решётку»
		float dw = max(0.04, 1.5 * fwidth(dep));
		float pud = smoothstep(0.0, dw, dep) * flat_k;
		float rim = smoothstep(-3.0 * dw, 0.0, dep) * flat_k;
		col *= mix(1.0, 0.7, rim * (1.0 - pud));
		col = mix(col, col * vec3(0.26, 0.28, 0.31), pud);
		rough = mix(rough, 0.02, pud);
		nd = normalize(mix(nd, n, pud));
		float rr = rain_rate * shel;
		if (rr > 0.01 && pud > 0.01) {
			vec2 rip = terra_ripples(q, terra_time, rr);
			float rf = pud * (1.0 - smoothstep(12.0, 60.0, dist));
			nd = normalize(nd + vec3(rip.x, 0.0, rip.y) * 0.5 * rf);
			col *= 1.0 + min(length(rip) * 1.4, 0.7) * rf;     // кольца видны и под ровным небом (френель, блики)
		}
		pud_k = pud;
	}
	// 15.11: струйки: на склоне вода стекает по линии уклона — блестящие нити, бегущие вниз; идёт дождь или плёнка ещё
	// густая (после дождя стекает слабее и затихает вместе с высыханием)
	float run = max(rain_rate, 0.3 * smoothstep(0.4, 1.0, rain_wet)) * shel * mix(1.0, 0.75 + 0.6 * wm.r, wmk);
	float dbg_fk = 0.0;
	float dbg_rv = 0.0;
	vec3 dbg_e = vec3(0.0);
	if (run > 0.02 && dist < 90.0) {
		float slp = 1.0 - n.y;
		float sk = smoothstep(0.004, 0.025, slp);          // отладка 22:36: сток rain_rate*shel ~0.25-0.3 даже в сильный дождь, линейный множитель съедал струйку (flow_k ~0.1)
		if (sk > 0.01) {
			// 02:30: скорость бега узора — постоянная. Раньше от уклона пикселя: нормаль пикселя ступенчатая (грани карты высот),
			// а скорость умножается на TIME (сотни секунд) — малейшая разница уклона между гранями сдвигала узор на метры:
			// ступенчатые края и прямоугольники. Узор бежит вниз по склону, число — м/с × 1/0.35
			float spd = 1.6;
			float rvt = 0.55 - 0.10 * wm.r * wmk;       // где накопился сток — ручейки шире и гуще
			const float RC = 24.0;
			vec2 qc = q / RC;
			vec2 qi = floor(qc);
			vec2 qf = smoothstep(vec2(0.0), vec2(1.0), fract(qc));
			float skw = 0.0;
			vec2 dwn = vec2(0.0);
			for (int k = 0; k < 4; k++) {
				vec2 o = vec2(float(k & 1), float(k >> 1));
				float w = (o.x > 0.5 ? qf.x : 1.0 - qf.x) * (o.y > 0.5 ? qf.y : 1.0 - qf.y);
				vec2 a = (qi + o) * RC;
				float sk_c;
				vec2 d_c = rivulet_dir(p + (a - q), sk_c);
				skw += w * sk_c;
				dwn += w * sk_c * d_c;
			}
			dwn = dwn / max(length(dwn), 1e-4);
			float orient = mod(atan(dwn.y, dwn.x), 3.14159265) / 0.78539816;   // 0..4 — направление без знака
			int k0 = int(floor(orient)) % 4;
			int k1 = (k0 + 1) % 4;
			float fo = smoothstep(0.0, 1.0, fract(orient));
			float f1a;
			float f1b;
			// 20.11: ручейки без движения (rivulet_flow 0): узор вдоль нити неподвижен — неровная ширина и блеск остаются
			float rtime = terra_time * rivulet_flow;
			float rva = rivulet_pat(q, k0, dwn, rtime, spd, rvt, f1a);
			float rvb = rivulet_pat(q, k1, dwn, rtime, spd, rvt, f1b);
			float f1 = mix(f1a, f1b, fo);
			// 16.11 03:00: струйки — по руслам карты стока (wet_map.a: водосбор с неровностями земли, TerraPuddles), а не
			// пятнами шума: нити идут по рельефу, сходятся и впадают в лужи. Чем сильнее дождь, тем меньший водосбор
			// уже течёт (слабый — редкие нити, ливень — густая сеть). Лёгкий сдвиг выборки шумом — нити не по линейке
			// (сетка 0.3 м, 8 направлений). Бегущий узор (f1) — только блеск вдоль нити
			float rkk = smoothstep(0.03, 0.25, run);
			vec2 ruv = (p + (vec2(vnoise(q * 1.7), vnoise(q * 1.7 + 31.0)) - 0.5) * 0.45 - wet_map_rect.xy) / wet_map_rect.zw;
			float chan = wmk > 0.0 ? textureLod(wet_map, clamp(ruv, 0.0, 1.0), 0.0).a : 0.0;
			float cthr = mix(0.74, 0.48, rkk);       // ливень: водосбор от ~2 м², слабый дождь: от ~11 м²
			// 03:45: два слоя: главные русла и мелкие притоки (меньший водосбор, слабее и мельче) — в ливень сеть гуще
			float rstr = max(smoothstep(cthr, cthr + 0.10, chan), 0.55 * smoothstep(cthr - 0.20, cthr - 0.07, chan));
			// 03:10: вода — во впадинах материала, не поверх бугров: струйка заполняет низины высоты материала (hmat) до
			// уровня, который растёт с силой стока; камни и бугры торчат сухими островками (как у луж)
			float rlvl = mix(0.42, 0.72, rstr) + 0.10 * smoothstep(cthr + 0.10, 1.0, chan);
			float rdw = max(0.12, 1.5 * fwidth(hmat));      // мягкая кромка у камней
			float rv = rstr * smoothstep(0.0, rdw, rlvl - hmat) * wmk * (0.65 + 0.35 * smoothstep(0.3, 0.7, f1));
			float isl_gate = rstr;
			if (rivulet_style == 0) {
				// 20.11: тонкие неподвижные ручейки. Русла карты стока заливали склон полосами в метры шириной (вода по всей
				// площади водосбора); здесь — нити 5–20 см шириной (rivulet_line) вдоль уклона в тех же 4 фиксированных
				// направлениях, что узор выше (без вращения в пикселе). Карта стока решает только, где нитей больше и шире.
				float gate = wmk > 0.0 ? smoothstep(cthr - 0.30, cthr + 0.05, chan) : 0.0;
				float hwm = mix(0.025, 0.06, smoothstep(cthr, 1.0, chan)) * mix(0.7, 1.0, rkk);    // полуширина нити, м
				float pix = length(fwidth(q));
				float th = 0.0;
				// 8 направлений через 22.5° и узкий переход между ними: при 4 направлениях и широком смешении два семейства
				// нитей перекрещивались крестами (20.11, soil_rivulet2)
				float or8 = mod(atan(dwn.y, dwn.x), 3.14159265) / 0.39269908;
				int t0 = int(floor(or8)) % 8;
				int t1 = (t0 + 1) % 8;
				float tfo = smoothstep(0.4, 0.6, fract(or8));
				for (int j = 0; j < 2; j++) {
					float wj = j == 0 ? 1.0 - tfo : tfo;
					if (wj < 0.02) {
						continue;
					}
					float ang = float(j == 0 ? t0 : t1) * 0.39269908;
					vec2 ee = vec2(cos(ang), sin(ang));
					float uu = dot(q, vec2(-ee.y, ee.x));
					float vv = dot(q, ee);
					// главные нити через ~2.6 м и мелкие через ~1.1 м (мелкие — где сток собирается)
					th = max(th, wj * rivulet_line(uu, vv, 2.6, hwm, 0.0, pix));
					th = max(th, wj * 0.7 * smoothstep(0.3, 0.8, gate) * rivulet_line(uu, vv, 1.1, hwm * 0.6, 40.0, pix));
				}
				// вода — во впадинах материала: камешки и бугры рвут нить
				th *= smoothstep(0.80, 0.55, hmat);
				rv = th * gate * (0.75 + 0.25 * smoothstep(0.3, 0.7, f1));
				isl_gate = 0.0;      // островков-камней «в русле» у нитей нет
			}
			vec2 prp = vec2(-dwn.y, dwn.x);
			float rk = smoothstep(0.03, 0.25, run);
			float flow_k = clamp(rv * sk * rk * 1.6, 0.0, 1.0) * (1.0 - smoothstep(25.0, 90.0, dist)) * (1.0 - pud_k);
			dbg_fk = flow_k;
			dbg_rv = rv;
			// 03:45: камни-островки в русле — мокрые и блестят (вода их омывает), а не чёрные дырки в светлой воде
			float isl_k = isl_gate * sk * rk * (1.0 - flow_k) * (1.0 - smoothstep(25.0, 90.0, dist)) * (1.0 - pud_k) * wmk;
#ifdef TERRA_G4C
			wet_film_k = max(wet_film_k, 0.75 * isl_k);
#else
			rough = mix(rough, 0.2, 0.6 * isl_k);
#endif
			col = mix(col, col * 1.25, 0.5 * isl_k);
			dbg_e = vec3(sk, skw, rv);
			float thr_k = rivulet_style == 0 ? 1.0 : 0.0;     // 20.11: нити — свой вид воды (ниже)
			// струйка на тёмной мокрой земле — светлее и глянцевее: тонкий слой воды с илом отражает небо (тёмной она не читалась)
#ifdef TERRA_G4C
			// 02:50: с плёнкой движка (G4c) струйка читается блеском воды (небо у горизонта), а не светлым альбедо:
			// 02:40 она выходила бежево-матовой, как сухой песок. Альбедо — чуть светлее (ил в воде), шероховатость ниже
			// 03:15: вода в русле — тёмная и прозрачная (дно просвечивает, глубже — темнее), не светлая плёнка: вблизи она
			// выходила бежевой, как сухой песок. Блеск — от плёнки движка: слабый под ногами, небо — к горизонту
			// 16.11 15:45: ×0.5 поверх мокрого потемнения во впадинах (и так тёмных) давало чёрные пятна в русле; дождевой сток
			// мутный — вода чуть темнее дна и с примесью ила, не чёрная
			// 20.11: нити (rivulet_style 0) — тёмнее и не зеркало: тонкий слой воды на щебне блестит пятнами, а гладкая
			// полоса с отражением неба читалась белой линией краской
			col = mix(col, col * mix(0.78, 0.62, thr_k) + vec3(0.020, 0.018, 0.015), flow_k);
			rough = mix(rough, mix(0.07, 0.24, thr_k), flow_k);
			wet_film_k = max(wet_film_k, flow_k * mix(1.0, 0.5, thr_k));
#else
			col = mix(col, col * 2.4 + vec3(0.07, 0.065, 0.06), flow_k * 0.95);
			rough = mix(rough, 0.02, flow_k);
#endif
			nd = normalize(mix(nd, n, flow_k * mix(0.95, 0.5, thr_k)) + vec3(prp.x, 0.0, prp.y) * (f1 - 0.5) * 0.25 * flow_k);   // зеркало вместо щебня: гладкая нормаль, иначе блик рассыпается по неровностям
		}
	}
	if (dbg_wet > 0.5) {
		float dbg_slp = 1.0 - n.y;
		if (dbg_wet > 2.5) {
			rough = 1.0;      // без бликов: каналы читаются чисто
			nd = n;
		}
		if (dbg_wet > 3.5) {
			// серым: 4 — уклон пикселя sk, 6 — доля ячеек со стоком skw, 7 — узор rv, 8 — итог flow_k; 5: R — run, G — wm.r, B — wmk
			col = vec3(0.0);
			EMISSION = dbg_wet < 4.5 ? vec3(dbg_e.x) : dbg_wet < 5.5 ? vec3(clamp(run, 0.0, 1.0), wm.r * wmk, wmk)
					: dbg_wet < 6.5 ? vec3(dbg_e.y) : dbg_wet < 7.5 ? vec3(dbg_e.z) : vec3(dbg_fk);
		} else if (dbg_wet > 2.5) {
			col = vec3(dbg_fk, dbg_rv, 0.0);   // 3: R — итоговая сила струйки, G — узор
		} else if (dbg_wet < 1.5) {
			col = mix(col, vec3(1.0, 0.0, 1.0), clamp(run * 3.0, 0.0, 1.0) * smoothstep(0.004, 0.05, dbg_slp));
		} else {
			col = vec3(clamp(run, 0.0, 1.0), smoothstep(0.004, 0.05, dbg_slp), clamp(rain_wet, 0.0, 1.0));
		}
	}
	// снег поверх материала (под землёй — нет); ветер и сход собирают его в ложбины, рёбра выдуваются
#ifdef TERRA_G4B
	float snow_q = max(tw.snow, TERRA_SKY_SNOW);
#else
	float snow_q = max(tw.snow, snow_amount);
#endif
	if (snow_q > 0.001 && snow_curv > 0.0 && !voxel_mode && hl > -1.0e29 && hr > -1.0e29 && hd > -1.0e29
			&& hu > -1.0e29) {
		// ложбины (cv > 0) собирают снег — белые «языки» ниже снеговой линии; рёбра (cv < 0) выдуваются — тёмные
		// полосы скал выше неё (как кулуары и рёбра Фудзи)
		// кольцо 3c против кольца c на уровне на 2 грубее пикселя (окно грубого уровня шире — все 8 выборок с одного
		// уровня, без швов окон; масштаб — ложбины, а не зерно)
		int lvc = min(lvn + 2, terra_levels - 1);
		float c1 = terra_spacing0 * exp2(float(lvc));
		float c3 = 3.0 * c1;
		float r1 = terra_height(p + vec2(c1, 0.0), lvc) + terra_height(p - vec2(c1, 0.0), lvc)
				+ terra_height(p + vec2(0.0, c1), lvc) + terra_height(p - vec2(0.0, c1), lvc);
		float r3 = terra_height(p + vec2(c3, 0.0), lvc) + terra_height(p - vec2(c3, 0.0), lvc)
				+ terra_height(p + vec2(0.0, c3), lvc) + terra_height(p - vec2(0.0, c3), lvc);
		float c9 = 9.0 * c1;
		float r9 = terra_height(p + vec2(c9, 0.0), lvc) + terra_height(p - vec2(c9, 0.0), lvc)
				+ terra_height(p + vec2(0.0, c9), lvc) + terra_height(p - vec2(0.0, c9), lvc);
		if (r1 > -1.0e29 && r3 > -1.0e29 && r9 > -1.0e29) {
			// полосой частот: кривизна ложбин минус кривизна крупной формы (выпуклость конуса — не «ребро»)
			float cv = clamp((r3 - r1) / (8.0 * c1) - (r9 - r3) / (24.0 * c1), -0.4, 0.4);
			snow_q = clamp(snow_q + snow_curv * cv * (cv > 0.0 ? 1.0 : 1.6), 0.0, 1.0);
		}
	}
	if (voxel_mode && vdep > 0.25) {
		snow_q = 0.0;
	}
	float herb_cov = 0.0;
	if (flora_map_rect.w > 0.5 && flora_ground_k.x > 0.5) {
		vec2 fuv = (p - flora_map_rect.xy) / flora_map_rect.z;
		vec2 fe = min(fuv, 1.0 - fuv);
		if (fe.x > 0.0 && fe.y > 0.0) {
			// 26.11: выборка со сдвигом по шуму (до ±0.6 текселя, шум ~30 м): у карты ячейка 48 м, с высоты её линейная
			// интерполяция читалась на ковре ровной сеткой (снимки carpet2, budget)
			vec4 fg = texture(flora_ground, fuv + (vec2(fbm(q * 0.033), fbm(q * 0.033 + 9.0)) - 0.5) * 1.2 / vec2(textureSize(flora_ground, 0)));
			herb_cov = fg.a * smoothstep(0.0, 0.04, min(fe.x, fe.y)) * (1.0 - snow_q);
			// пятна: травы гуще и реже, подстилка светлее и темнее (шум мира 3 и 11 м)
			float pn = fbm(q * 0.33) * 0.65 + fbm(q * 0.09 + 17.0) * 0.35;
			float gk = fg.a * flora_ground_k.y * mix(1.0, smoothstep(0.25, 0.75, pn), flora_ground_k.z)
				* smoothstep(0.0, 0.04, min(fe.x, fe.y)) * (1.0 - snow_q) * (1.0 - pud_k);
			if (flora_ground_k.w > 0.0) {
				gk *= smoothstep(0.25 * flora_ground_k.w, flora_ground_k.w, dist);
			}
			// 14.11: мокрая подстилка — темнее и с плёнкой воды (было — всегда матовая 0.85: дождь не было видно)
			col = mix(col, fg.rgb * fg.rgb * mix(0.85, 1.15, pn) * mix(1.0, 0.62, rain_wet), gk);
			rough = mix(rough, mix(0.85, 0.3, rain_wet), gk);
			// 26.11: ковёр трав (см. herb_carpet)
			float hc_fark = smoothstep(herb_carpet.y, herb_carpet.z, dist);
			float hc_hgt = herb_carpet.w * mix(herb_carpet_near.y, 1.0, hc_fark);
			float hc_ck = herb_carpet.x > 0.5 ? herb_cov * max(hc_fark, herb_carpet_near.x) * (1.0 - pud_k) : 0.0;
			if (hc_ck > 0.01) {
				vec3 hc_vdir = normalize(v_pos - terra_cam.xyz);
				float hc_cosn = max(dot(-hc_vdir, n), 0.06);
				float hc_cellm = herb_carpet_k.x;
				float hc_pixm_c = length(fwidth(v_pos));
				float hc_far_w = smoothstep(0.6, 2.0, hc_pixm_c / hc_cellm);       // травинка мельче пикселя — только густота
				float hc_dt = hc_hgt / (6.0 * hc_cosn);                    // длина луча на срез
				float hc_ncross = hc_dt * length(hc_vdir.xz) / hc_cellm;                // клеток на срез
				float hc_stat_w = max(hc_far_w, smoothstep(0.5, 2.0, hc_ncross));
				float hc_clf = smoothstep(0.5, 2.0, hc_pixm_c / 0.35);
				float hc_clf2 = smoothstep(0.5, 2.0, hc_pixm_c / 1.3);
				// 26.11: тон пятнами (шум мира 3 и 11 м — pn) и светлые желтоватые куртины метёлок (шум 20 м): на дальности,
				// где травинок и куртин не видно, луг не должен быть ровным сукном (снимок carpet2 с 60 м). Доли — допущения.
				vec3 hc_gcol = fg.rgb * fg.rgb * mix(0.78, 1.22, smoothstep(0.3, 0.7, pn));
				hc_gcol = mix(hc_gcol, hc_gcol * vec3(1.18, 1.08, 0.78), 0.6 * smoothstep(0.5, 0.75, fbm(q * 0.05 + 31.0)));
				// 27.11 09:10: один цвет у травинок вблизи и у густоты вдали. Было: вблизи — свой тон (herb_carpet_tint), дальше
				// (где травинка тоньше пикселя, 5–10 м) — цвет карты покрова: на земле кольцо вокруг камеры, светлая трава
				// «дорисовывалась» на ходу (видео lodfade6). Доля своего тона убывает плавно с 20 до 80 м.
				vec3 hc_ncol = mix(hc_gcol, herb_carpet_tint * mix(0.8, 1.2, smoothstep(0.3, 0.7, pn)), 0.9 * (1.0 - smoothstep(20.0, 80.0, dist)));
				// куртины клевера: шум 7 м и 2.5 м, граница узкая
				float hc_brd = smoothstep(herb_carpet_kinds.x, herb_carpet_kinds.x + 0.04, vnoise(q / 7.0 + 23.0) * 0.7 + vnoise(q / 2.5 + 5.0) * 0.3);
				// клевер — на свету: под пологом леса куртин нет (снимок grass_g1: белые пятна цветения в тёмном лесу)
				hc_brd *= smoothstep(0.6, 0.85, terra_canopy_sky(v_pos, 0.0));
				vec3 hc_acc = vec3(0.0);
				float hc_tr = 1.0;
				// 27.11: вблизи — травинки (см. herb_carpet_blade); hc_oldk — доля срезов с густотой
				float hc_bcell = herb_carpet_blade.x;
				float hc_smax = hc_hgt / hc_cosn;                                   // путь луча в слое трав, м
				float hc_nc = hc_smax * length(hc_vdir.xz) / hc_bcell;             // клеток вдоль луча
				float hc_px = max(length(fwidth(hc_vdir)) * dist, 1e-4);              // пиксель поперёк луча, м
				// срезы с густотой — когда травинка тоньше пикселя (а не по числу клеток: под пологим взглядом луч гаснет в верхних)
				float hc_oldk = max(smoothstep(1.0, 2.5, hc_px / (2.0 * herb_carpet_blade.y)), 1.0 - herb_carpet_near.x);
				vec3 hc_bacc = vec3(0.0);
				float hc_btr = 1.0;
				if (hc_oldk < 0.999) {
					vec3 hc_rd = vec3(-hc_vdir.x, hc_cosn, -hc_vdir.z);                 // луч от земли к камере: x, высота, z на метр пути
					vec2 hc_lean = (vec2(vnoise(q / 0.13 + 3.0), vnoise(q / 0.13 + 57.0)) - 0.5) * 2.0 * herb_carpet_blade.z
						+ vec2(sin(terra_time * 1.3 + q.x * 0.35), cos(terra_time * 1.1 + q.y * 0.31)) * herb_carpet_k.w * 0.35 / max(hc_hgt, 0.01);
					float hc_bcl = mix(0.6, 1.0, vnoise(mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * q / 0.35));   // куртины: выше и ниже
					hc_bcl *= mix(1.0, herb_carpet_kinds.w, hc_brd);
					float hc_ncm = min(hc_nc, 28.0);                                     // клеток по травинкам (от верха слоя), ниже — густотой
					float hc_s0 = hc_smax * (1.0 - hc_ncm / max(hc_nc, 1e-3));           // до какой точки луча (от земли) идём по травинкам
					int hc_bn = int(clamp(ceil(hc_ncm * 2.0) + 2.0, 4.0, 58.0));          // шаг — полклетки
					vec2 hc_prev = vec2(1e9);
					for (int hc_bi = 0; hc_bi < 58; hc_bi++) {
						if (hc_bi >= hc_bn || hc_btr < 0.04) {
							break;
						}
						float hc_s = mix(hc_smax, hc_s0, (float(hc_bi) + 0.5) / float(hc_bn));   // от верха слоя (ближе к камере) к земле
						float hc_hh = hc_s * hc_cosn;                                     // высота точки луча над землёй
						vec2 hc_xb = q - hc_vdir.xz * hc_s - hc_lean * hc_hh;              // где основание травинки, проходящей здесь
						vec2 hc_bci = floor(hc_xb / hc_bcell);
						if (all(equal(hc_bci, hc_prev))) {
							continue;
						}
						hc_prev = hc_bci;
						vec2 hc_hk = mod(hc_bci, 4096.0);                                  // хеш — по малым числам (точность float вдали от нуля)
						float hc_r1 = hash2(hc_hk);
						float hc_r2 = hash2(hc_hk + 17.3);
						float hc_r3 = hash2(hc_hk + 41.7);
						float hc_bh = hc_hgt * hc_bcl * mix(1.0 - herb_carpet_blade.w, 1.0, hc_r1)
							* mix(1.0, herb_carpet_clover.y, hc_brd * step(1.0 - herb_carpet_clover.x, fract(hc_r1 * 13.7)));   // высота травинки
						vec2 hc_ba = (hc_bci + 0.5 + (vec2(hc_r2, hc_r3) - 0.5) * 0.7) * hc_bcell;       // основание
						vec2 hc_bl = (hc_lean + (vec2(hc_r3, hc_r1) - 0.5) * 0.3) * hc_bh;                 // кончик относительно основания
						vec3 hc_e = vec3(hc_bl.x, hc_bh, hc_bl.y);                         // отрезок травинки
						vec3 hc_w0 = vec3(q.x - hc_ba.x, 0.0, q.y - hc_ba.y);              // от основания до начала луча (точка земли)
						float hc_da = dot(hc_rd, hc_rd);
						float hc_db = dot(hc_rd, hc_e);
						float hc_dc = dot(hc_e, hc_e);
						float hc_dd = dot(hc_rd, hc_w0);
						float hc_de = dot(hc_e, hc_w0);
						float hc_t = clamp((hc_da * hc_de - hc_db * hc_dd) / max(hc_da * hc_dc - hc_db * hc_db, 1e-8), 0.0, 1.0);   // вдоль травинки
						float hc_sr = clamp((hc_db * hc_t - hc_dd) / hc_da, 0.0, hc_smax);                                       // вдоль луча
						float hc_dist = length(hc_w0 + hc_rd * hc_sr - hc_e * hc_t);
						// трава — лента, сужается к кончику; клевер — тонкий черешок и кружок листа наверху
						float hc_hw_g = herb_carpet_blade.y * (1.0 - 0.8 * hc_t);
						float hc_hw_c = herb_carpet_blade.y * (0.25 + herb_carpet_kinds.z * sqrt(max(sin(3.14159 * clamp((hc_t - 0.55) / 0.45, 0.0, 1.0)), 0.0)));
						float hc_hw = mix(hc_hw_g, hc_hw_c, hc_brd);
						// цветок: у травы — редкий, на кончике; в куртине клевера — головка у доли черешков
						float hc_fsh = mix(herb_carpet_kinds.y, herb_carpet_clover.x, hc_brd);
						float hc_isf = step(1.0 - hc_fsh, fract(hc_r1 * 13.7));
						float hc_flw = hc_isf * smoothstep(0.78, 0.88, hc_t);
						hc_hw = mix(hc_hw, max(herb_carpet_blade.y * 0.25, hc_flw * 0.009), hc_isf * hc_brd);
						hc_hw = max(hc_hw, hc_flw * 0.007);
						float hc_cv = clamp((hc_hw - hc_dist) / hc_px + 0.5, 0.0, 1.0) * clamp(2.0 * hc_hw / hc_px, 0.0, 1.0);
						vec3 hc_bcol = mix(mix(hc_ncol, herb_carpet_broad, hc_brd * 0.8), herb_carpet_dry, smoothstep(0.55, 1.0, hc_t) * smoothstep(0.55, 0.95, hc_r3) * 0.7 * (1.0 - hc_brd));
						vec3 hc_fc = mix(hc_r2 > 0.6 ? vec3(0.8, 0.62, 0.05) : vec3(0.85, 0.85, 0.8), mix(vec3(0.86, 0.86, 0.8), vec3(0.82, 0.62, 0.68), smoothstep(0.5, 0.9, hc_r2)), hc_brd);
						hc_bcol = mix(hc_bcol, hc_fc, hc_flw);
						hc_bacc += hc_btr * hc_cv * hc_bcol * mix(0.28, 1.3, hc_t) * mix(0.62, 1.38, hc_r2);
						hc_btr *= 1.0 - hc_cv;
					}
					// ниже пройденного — основания травинок густотой (на клетку ~ ширина / клетка)
					float hc_rem = exp(-max(hc_nc - hc_ncm, 0.0) * 2.0 * herb_carpet_blade.y / hc_bcell);
					hc_bacc += hc_btr * (1.0 - hc_rem) * hc_ncol * 0.4;
					hc_btr *= hc_rem;
				}
				if (hc_oldk > 0.001) {
					for (int hc_li = 0; hc_li < 6; hc_li++) {
						float hc_hf = 1.0 - (float(hc_li) + 0.5) / 6.0;               // высота среза, доля высоты трав
						vec2 hc_x = q - hc_vdir.xz * (hc_hf * hc_hgt / hc_cosn);
						hc_x += vec2(sin(terra_time * 1.3 + q.x * 0.35), cos(terra_time * 1.1 + q.y * 0.31)) * herb_carpet_k.w * hc_hf * hc_hf;
						vec2 hc_ci = floor(hc_x / hc_cellm);
						vec2 hc_cf = fract(hc_x / hc_cellm) - 0.5;
						float hc_h1 = hash2(hc_ci);
						float hc_bh = mix(0.45, 1.0, hc_h1);                           // высота травинки клетки
						float hc_rr = mix(herb_carpet_k.y, herb_carpet_k.z, clamp(hc_hf / hc_bh, 0.0, 1.0));
						vec2 hc_off = (vec2(hash2(hc_ci + 17.3), hash2(hc_ci + 41.7)) - 0.5) * 0.5
							+ (vec2(hash2(hc_ci + 5.1), hash2(hc_ci + 9.7)) - 0.5) * 0.9 * hc_hf;
						float hc_c_cell = (hc_hf < hc_bh && length(hc_cf - hc_off) < hc_rr) ? 1.0 : 0.0;
						// 26.11: куртины — трава пятнами выше и ниже (шум 0.35 м), светлее и темнее (шум 1.3 м): при пологом
						// взгляде высокие куртины заслоняют низкие — у сплошной заливки появляется рисунок до горизонта.
						// Мельче пикселя — среднее.
						float hc_cl = mix(vnoise(mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * hc_x / 0.35), 0.5, hc_clf);
						float hc_top = mix(0.6, 1.0, hc_cl);                           // высота куртины, доля высоты трав
						float hc_alive = clamp((hc_top - hc_hf) / 0.55, 0.0, 1.0);    // доля травинок выше среза
						hc_c_cell = hc_hf < hc_bh * hc_top ? hc_c_cell : 0.0;
						float hc_c_stat = 1.0 - exp(-hc_alive * (hc_ncross * 2.0 * hc_rr + 0.5 * hc_rr));
						float hc_c = mix(hc_c_cell, hc_c_stat, hc_stat_w);
						float hc_hvar = mix(mix(0.85, 1.15, hc_h1), 1.0, hc_stat_w) * mix(0.82, 1.14, mix(vnoise(mat2(vec2(0.6, -0.8), vec2(0.8, 0.6)) * hc_x / 1.3 + 7.0), 0.5, hc_clf2));
						hc_acc += hc_tr * hc_c * mix(hc_ncol, mix(herb_carpet_broad, vec3(0.8, 0.74, 0.74), 0.4 * smoothstep(0.55, 1.0, hc_hf)), hc_brd * 0.85) * mix(0.45, 1.15, hc_hf) * hc_hvar;
						hc_tr *= 1.0 - hc_c;
					}
				}
				vec3 hc_ccol = hc_acc + hc_tr * col * 0.6;                           // в просветах — земля в тени трав
				// вблизи земля под травинками — как есть (без покраски), чуть темнее там, где травинки её закрывают от неба
				hc_ccol = mix(hc_bacc + hc_btr * col * mix(0.55, 1.0, hc_btr), hc_ccol, hc_oldk);
				hc_tr = mix(hc_btr, hc_tr, hc_oldk);
				col = mix(col, hc_ccol * mix(1.0, 0.62, rain_wet), hc_ck);
				rough = mix(rough, 0.8, hc_ck * (1.0 - hc_tr));
				nd = normalize(mix(nd, n, hc_ck * (1.0 - hc_tr)));
			}
		}
	}
	if (flora_map_rect.w > 0.5 && dist > flora_fade.x) {
		vec2 fuv = (p - flora_map_rect.xy) / flora_map_rect.z;
		vec2 fe = min(fuv, 1.0 - fuv);
		if (fe.x > 0.0 && fe.y > 0.0) {
			vec4 fm = texture(flora_map, fuv);
			float fk = fm.a * smoothstep(flora_fade.x, flora_fade.y, dist) * flora_fade.z * smoothstep(0.0, 0.04, min(fe.x, fe.y))
				* (1.0 - pud_k);
			col = mix(col, fm.rgb * fm.rgb * mix(1.0, 0.75, rain_wet), fk);
			rough = mix(rough, mix(flora_fade.w, 0.4, rain_wet), fk);
		}
	}
	float sss_k = 0.0;
	if (snow_q > 0.001) {
		float pixm = length(fwidth(v_pos));
		float cov = snow_coverage(snow_q, hmat, nd, q);
		snow_surface(cov, snow_q, n, q, pixm, dist, col, nd, rough, sss_k);
		pom_sh = mix(pom_sh, 1.0, clamp(cov, 0.0, 1.0));     // снег лежит поверх рельефа материала
	}
#ifdef TERRA_POMZ
	// 18.11, сборка Mariner (E16), по выбору (TerraEngine.pom_depth): глубина пикселя — глубина точки рельефа материала,
	// а не плоской сетки. Камни и комья-сетки (TerraStones) тогда врезаются в бугры и ямки грунта по-настоящему, а не
	// «висят» на плоскости; контактные тени и SSAO тоже видят рельеф. Цена: у рельефа нет раннего теста глубины.
	{
		vec3 hv = VERTEX + normalize(VERTEX) * pom_ray * pom_depth_k;
		vec4 hc = PROJECTION_MATRIX * vec4(hv, 1.0);
#ifdef TERRA_POMZ_FAR
		DEPTH = min(hc.z / hc.w, FRAGCOORD.z);      // обратная глубина: дальше — меньше; не ближе сетки и при ошибке округления
#else
		DEPTH = hc.z / hc.w;
#endif
	}
#endif
#ifdef TERRA_E16
	// VP11, сборка Mariner (E16): самозатенение — множитель тени первого направленного света (только прямое солнце)
	MAIN_LIGHT_SHADOW = pom_sh;
#else
	// VP11, стоковый Godot: тень солнца из шейдера не умножить — приближение: темнее только доля цвета, которую даёт
	// прямое солнце (pom_sun.w × освещённость по нормали). Неточно: в тени деревьев и облаков щели тоже темнеют
	// (на долю pom_sun.w), и гасит и небо в этой доле — поэтому доля умеренная.
	if (pom_sh < 1.0) {
		col *= mix(1.0, pom_sh, pom_sun.w * smoothstep(0.0, 0.3, dot(pom_sun.xyz, nd)));
	}
#endif
	if (show_lod) {
		float l = v_level;
		vec3 lc = 0.5 + 0.5 * cos(6.2831 * (l * 0.13 + vec3(0.0, 0.33, 0.67)));
		col = mix(col, lc, 0.6);
	}
	if (overlay_level >= 0) {
		bool ok;
		float v = overlay_mode == 3 ? terra_overlay_nearest(p, overlay_level, ok) : terra_overlay_level(p, overlay_level, ok);
		if (ok) {
			vec3 oc;
			if (overlay_mode == 3) {
				// зоны: цвет главной зоны, темнее — где она слабее (переход)
				int iv = int(v + 0.5);
				int z1 = iv & 255;
				float w1 = float((iv >> 16) & 255) / 255.0;
				oc = z1 < 32 ? zone_colors[z1].rgb * (0.45 + 0.55 * w1) : vec3(0.2);
			} else if (overlay_mode == 1) {
				// циклично: экспозиция (−1 — ровно, серым)
				oc = v < 0.0 ? vec3(0.5) : 0.5 + 0.5 * cos(6.2831 * (v / 360.0 + vec3(0.0, 0.33, 0.67)));
			} else {
				float x = overlay_mode == 2 ? log(max(v, 1e-6)) / log(10.0) : v;
				oc = turbo((x - overlay_range.x) / max(overlay_range.y - overlay_range.x, 1e-9));
			}
			col = mix(col, oc, overlay_alpha);
		}
	}
	if (brush_pos.y > 0.0) {
		// как в UE: внешнее кольцо — радиус, внутреннее — жёсткость, мягкое свечение по весу кисти
		float d = length(p - brush_pos.xz);
		float w = max(fwidth(d), 1e-4);
		float ring = 1.0 - smoothstep(w, 2.0 * w, abs(d - brush_pos.y));
		float ri = brush_pos.y * clamp(brush_inner, 0.0, 1.0);
		float ring_i = brush_inner < 0.995 ? (1.0 - smoothstep(w, 2.0 * w, abs(d - ri))) * 0.8 : 0.0;
		float wgt = 1.0 - smoothstep(ri, brush_pos.y, d);
		float glow = wgt * wgt * 0.35;
		col = mix(col, brush_color.rgb, max(max(ring, ring_i), glow));
		col += brush_color.rgb * glow * 0.25;
	}
	if (debug_key.a > 0.5) {
		col = vec3(0.0);
		EMISSION = debug_key.rgb * debug_key.a;
	}
	ALBEDO = col;
	ALBEDO *= terra_cloud_albedo(v_pos, nd);   // CL3: тени облаков (v_pos, nd - мир)
	// FL1 / FL2: под пологом леса — рассеянный свет × видимость неба (LAI крон над землёй), солнце сквозь кроны дальше
	// карт теней (там деревья тень не рисуют)
	float gao = (1.0 - herb_ground_ao * clamp(herb_cov, 0.0, 1.0)) * pom_vis;
	AO = gao;
	if (terra_canopy_rect.z > 0.0) {
		float cv = terra_canopy_sky(v_pos, 0.0);
		AO = cv * gao;
		ALBEDO *= terra_canopy_albedo(v_pos, nd, 0.0, CAMERA_POSITION_WORLD, cv);
	}
	// сглаживание бликов (Tokuyoshi & Kaplanyan 2019): где нормаль быстро меняется между соседними пикселями
	// (мелкий рельеф текстуры вдали, зерно), распределение микрограней шире — блики не мерцают
	vec3 dndx = dFdx(nd);
	vec3 dndy = dFdy(nd);
	float nvar = 0.25 * (dot(dndx, dndx) + dot(dndy, dndy));
	float ra = rough * rough;
	rough = sqrt(clamp(ra * ra + min(2.0 * nvar, 0.18), 0.0, 1.0));
	rough = sqrt(rough);
#ifdef TERRA_G4C
	WET_FILM = clamp(wet_film_k, 0.0, 1.0);
#endif
	ROUGHNESS = clamp(rough, 0.02, 1.0);
	if (planet_radius > 0.0) {
		// кривизна: нормаль пикселя наклоняется так же, как сетка в vertex()
		vec2 dv = v_pos.xz - terra_cam.xz;
		float sd = length(dv);
		if (sd > 1e-3) {
			vec2 dir = dv / sd;
			float th = min(sd / planet_radius, 3.14159);
			float st = sin(th);
			float ct = cos(th);
			float a = dot(nd.xz, dir);
			vec2 perp = nd.xz - dir * a;
			float a2 = a * ct + nd.y * st;
			nd = normalize(vec3(perp.x + dir.x * a2, -a * st + nd.y * ct, perp.y + dir.y * a2));
		}
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(nd, 0.0)).xyz);
	if (dbg_view == 2) {
		EMISSION = rdbg;
		ALBEDO = vec3(0.0);
		ROUGHNESS = 1.0;
		AO = 0.0;
	}
	if (dbg_view == 1) {
		EMISSION = ALBEDO * 0.6;
		ALBEDO = vec3(0.0);
		ROUGHNESS = 1.0;
		AO = 0.0;
	}
	SSS_STRENGTH = sss_k;
}
