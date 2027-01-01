// Океан по FFT (OceanFFT): три каскада смещений/уклонов из compute, та же сетка до горизонта; W23: четвёртый
// каскад (рябь 0.5 м - 4.5 см, плитка 5.3 м) - только нормали и шероховатость (не в вершинах и не в пене).
// Пена - мировая карта пены (W21, FoamMap: копится обрушением, кильватером, всплесками, плывёт с дрейфом, тает по
// Бофорту) + мгновенные барашки по сжатию FFT; рисунок - карты порогов (W11/W19). Без карты - память пены FFT.
// Физика читает каскады 0-1 тех же текстур (OceanFFT.sample_raw) - высоты совпадают.
// W21 этап 2: + волновые частицы (WaveParticles: кильватер источников, кольца вне ближней сетки), дальние кольца
// Коши-Пуассона и длинная волна (wave_events.gdshaderinc) - в вершинах и в наклоне; полосы Ленгмюра - линии
// остатка карты пены (тонкая пена по ветру и «слики»).
// Из X-Ray (water.ps, net480/net666) перенесены: Френель воды F0 0.02, цвет толщи и рассеяние.
// (общее тело; варианты - ocean_fft.gdshader (непрозрачная) и ocean_fft_clear.gdshader (толща))

#include "res://addons/terra_water/shaders/cloud_shadow.gdshaderinc"   // CL3: тени облаков (пока облаков нет - 1)
uniform sampler2DArray disp_tex : filter_linear_mipmap, repeat_enable;   // dx, dy, dz
uniform sampler2DArray deriv_tex : filter_linear_mipmap, repeat_enable;  // наклон смещённой поверхности x, z (W23), J, пена
uniform vec4 tile = vec4(631.0, 113.0, 23.0, 5.3);   // W23: w - рябь (c3)
uniform float ocean_time;
#ifdef MARINER_ENGINE
// E1: вершинный шейдер вызывается и для прошлого кадра (PREVIOUS_FRAME) - смещения прошлого кадра и его время
uniform sampler2DArray disp_tex_prev : filter_linear_mipmap, repeat_enable;
uniform sampler2DArray deriv_tex_prev : filter_linear_mipmap, repeat_enable;
uniform float ocean_time_prev;
// E5b: отражения трассировкой лучей (RTReflectEffect) - результат прошлого кадра (rgb x вес, вес) и его матрица
// мир -> clip (4 текселя - столбцы). Вес - доля пикселя, где луч попал в судно/груз/суда; там вода гасит своё
// отражение неба и SSR (без двойного счёта), промах - отражение неба Godot как раньше.
uniform bool rt_refl_on = false;
uniform sampler2D rt_refl_tex : filter_linear, repeat_disable;
uniform sampler2D rt_refl_mat : filter_nearest, repeat_disable;
#endif
#ifdef WATER_CLEAR
// E1: толща воды (как X-Ray net666): путь луча в воде до корпуса/предмета по буферу глубины,
// поглощение по каналам (Бер-Ламберт, красный гаснет первым), преломление со сдвигом выборки.
// E4 (MARINER_OPAQUE_LATE): те же текстуры - снимок сцены перед поздним непрозрачным проходом (без воды и неба).
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec3 absorption = vec3(0.42, 0.11, 0.075);   // 1/м
uniform float turbidity = 1.0;                        // множитель (шторм - мутнее)
uniform float refraction_strength = 0.035;
uniform float thin_depth = 0.04;                        // м: тоньше - видно дно (TerraOcean.shore_thin)
#endif
// Terra: в Mariner - глобальные униформы проекта (StormFX); в аддоне - униформы материала (TerraOcean._apply_light),
// чтобы не требовать [shader_globals] в project.godot
uniform vec3 fx_sun_col = vec3(1.0);
uniform vec3 fx_sun_dir = vec3(0.0, 1.0, 0.0);
uniform vec3 fx_amb_col = vec3(0.5, 0.55, 0.6);
uniform vec3 env_params = vec3(0.0, 0.0, 2500.0); // центр шторма xz, радиус
uniform float env_far = 0.55;
#include "res://addons/terra_water/shaders/ocean_grid.gdshaderinc"
uniform float amp_sum = 4.0;

uniform vec3 deep_color : source_color = vec3(0.0, 0.03, 0.085);
uniform vec3 scatter_color : source_color = vec3(0.0, 0.2, 0.34);
uniform vec3 foam_color : source_color = vec3(0.82, 0.87, 0.9);
uniform vec3 under_tint = vec3(0.05, 0.3, 0.33);   // цвет толщи под водой (пресет моря)
// W28: цвет на просвет по составу воды (WaterOptics - CPU-зеркало): поглощение a (вода + растворённое + взвесь) и
// приведённое рассеяние b_r (молекулярное + (1 - g)·взвесь), 1/м; ослабление чистой воды пресета (опора
// scatter_color = glow пресета на пути W28_DREF); доля физики (по силе состава, 0 - цвет пресета). Умолчания - Атлантика.
uniform vec3 water_absorb = vec3(0.3618, 0.0664, 0.076);
uniform vec3 water_scatter_r = vec3(0.0130, 0.0157, 0.0179);
uniform vec3 water_ext_w = vec3(0.345, 0.057, 0.021);
uniform float phys_w = 0.2;
// SB5m.5 (замер мерцания с ПК 06.11, FSR 3.1 при 0.58, море стоит: смена яркости дальнего моря между кадрами 13.6
// при сдвиге за 19 кадров 16.6 - шум дрожания выборки, не движение): во сколько раз шире пикселя края пены, порогов,
// крошки и предел мелочи (рисунок мельче - на нет). 1 - как было; апскейлер (внутреннее разрешение ниже) - больше.
uniform float water_aa = 1.0;
uniform float water_roughness = 0.15;   // W19: матовее (было 0.07 - зеркальная плёнка)
uniform int ssr_steps = 24;
// W1-W3 (план W): геометрия несёт только волны, на которые хватает вершин; остальное - нормали и шероховатость
// W9: мип смещения по местному шагу сетки (W8: шаг кольца с геоморфом) + запас bias: тексель мипа = шаг·2^bias,
// фильтр мипа пропускает волны длиннее ~2.5 текселя - при 1.25 это ~6 вершин на волну (правило W1), короче -
// размыты (без «ступенек» и иголок на грубых кольцах), их рельеф остаётся в нормалях пикселя
uniform float geo_lod_bias = 1.25;
uniform float chop_far = 14.0;          // м: шаг сетки, при котором горизонтальное сжатие гребней уменьшено вдвое
// W8: острота (горизонтальное смещение) мелкого каскада c2 в геометрии - глобально, по статистике спектра
// (OceanFFT.geo_fine_chop): у камеры c2 теперь в вершинах целиком, а предел складок W22 считал его с весом 0.35
uniform float geo_c2_chop = 1.0;
uniform float surf_fresh_dbg = 1.0;     // отладка: доля свежей пены прибоя (1)
uniform int grid_debug = 0;             // W8: 1 - уровни сетки цветом, 2 - каркас треугольников, 3 - оба (клавиша I)
uniform float wind_speed = 8.0;         // м/с: средний квадрат наклонов моря (Кокс-Манк) - для шероховатости вдали
uniform bool ssr_jitter = false;       // дрожание шагов - только с TAA
// огни (ходовые, палубные): блики на волнах на любом расстоянии - дорожка огня по воде. xyz, сила
uniform int pl_count = 0;
uniform vec4 pl_pos[8];
uniform vec4 pl_col[8];        // цвет, -
uniform vec4 pl_dir[8];        // куда светит (xz), cos половины сектора; 0,0,0,-1 - во все стороны
uniform float fog_density_ext = 0.0;            // отражения в экранном пространстве (вариант с толщей), 0 - выкл
uniform sampler2D foam_noise : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec2 wind_dir = vec2(0.0, 1.0);
uniform float storm = 0.5;
uniform float foam_amount = 1.0;
uniform float whitecap_j = 0.35;
// W23: рябь (каскад c3) вместо бегущих карт нормалей. Дисперсия наклонов каскадов (OceanFFT.slope_var) - доли
// потерянных наклонов в шероховатости (W3); ripple_gust - «кошачьи лапы»: пятна ряби по порывам в слабый ветер
uniform vec4 slope_var = vec4(0.0001, 0.005, 0.011, 0.018);
uniform float ripple_gust = 0.0;
uniform float foam_floor = 0.0;     // W18: нижний предел доли старой пены по Бофорту (FoamModel.beaufort_floor)
// W24: пена по воде (Ocean.foam_water / FoamModel.water_foam): x - набор барашков (пресная меньше), y - ширина
// перехода плотности (пресная - прозрачный край, ПАВ - резкий), z - доля хлопьев вместо кружева в старой пене
// (канал B карты порогов), w - непрозрачность старой пены
uniform vec4 foam_water = vec4(1.0, 1.0, 0.0, 0.92);
uniform float foam_wave_k = 0.8;   // W19: насколько рисунок пены задают мелкие волны (сжатие и их пена)
uniform float body_gain = 2.0;     // W19: яркость толщи (свет, рассеянный в воде)
uniform float body_form = 0.5;     // W19: доля освещения толщи по наклону к солнцу - склоны к солнцу светлее, форма волн читается   // W17: порог якобиана барашков (OceanFFT.foam_threshold)
// W11: карты порогов пены (tools/ocean/make_foam.py): R - свежая (пузырчатая масса), G - старая (сеть прожилок),
// B - пузыри для яркости, A - крупные разрывы. Значения выровнены: доля h > 1 - cov ровно cov
uniform sampler2D foam_tex : hint_default_black, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool foam_tex_ready = false;
uniform vec3 sun_dir = vec3(0.3, 0.5, -0.8); // на солнце
uniform vec3 sss_color = vec3(1.0);
uniform vec3 sun_color = vec3(1.0);

// Terra: судно (сухие объёмы, вода внутри корпуса, пена у борта) - только в Mariner (WATER_SHIP + hull.gdshaderinc)
#ifdef WATER_SHIP
uniform mat4 ship_inv;             // мир -> корабль
uniform bool ship_enabled = false;
uniform float ship_skin = 0.0;     // камера в помещении судна: вырез моря шире обводов на столько метров
uniform vec3 dry_min = vec3(-5.2, 3.4, -15.8);
uniform vec3 dry_max = vec3(5.2, 12.4, -3.8);
// #include "res://shaders/hull.gdshaderinc"   (Mariner: обводы корпуса hl_inside / hl_half_beam)
uniform float hull_mask_above = 1.5;   // над палубой вода внутри обвода не рисуется до этой высоты
uniform vec2 hull_half = vec2(6.5, 30.0);
// сухие объёмы помещений в корпусе (машинное отделение, румпельное): вода внутри не рисуется
uniform vec3 dry2_min = vec3(0.0);
uniform vec3 dry2_max = vec3(0.0);
uniform vec3 dry3_min = vec3(0.0);
uniform vec3 dry3_max = vec3(0.0);
uniform float ship_speed = 0.0;
#endif
uniform int debug_view = 0;      // 1 - высота волн серым

#include "res://addons/terra_water/shaders/rogue.gdshaderinc"

// R4: вода у корпуса - локальная волновая сетка (NearWater): r - высота, g - пена
uniform sampler2D near_tex : filter_linear, repeat_disable;
uniform vec4 near_params = vec4(0.0);   // начало x, z (мир), размер м, вкл

float near_edge(vec2 nu) {
	vec2 e = min(nu, 1.0 - nu);
	return smoothstep(0.0, 0.08, min(e.x, e.y));
}

// W21: мировая карта пены (FoamMap) - уровни-окна вокруг камеры (тексели 0.5 / 2 / 8 м), тороидальные: тексель
// хранит мировую клетку по модулю размера окна, поэтому выборка - просто p / размер с repeat.
// r - покрытие старой пены, g - свежесть (бурун у тел, кольца всплесков), b - остаток (W21-2: равновесие 1, на
// линиях Ленгмюра - выше).
uniform sampler2DArray foam_map : filter_linear, repeat_enable;
uniform vec4 foam_map_lv[3];          // начало окна x, z (мир), размер м, есть (1/0)
uniform bool foam_map_on = false;
// WT9: смещение мира по модулю 8192 м для процедурных рисунков (шум, атлас пены, пузыри): сдвиг начала их не сдвигает
// (рисунки с периодом, кратным 8192 м, - никогда; прочие - «перескок» раз на 8 км пути)
uniform vec2 pat_off = vec2(0.0);
uniform vec2 foam_map_ofs[3];         // WT9: сдвиг адресации уровней, м (плавающее начало: FoamMap.shader_offsets)
uniform sampler2DArray foam_flow : filter_linear, repeat_enable;    // W27.3: течение сверх дрейфа, м/с (FoamMap.flow_texture)
// W21-2: видимость полос Ленгмюра (OceanSurface по Бофорту): x - тонкая пена на линиях, y - «слик» (рябь на
// линиях гаснет)
uniform vec2 lang_vis = vec2(0.0);

// W21 этап 2: волновые частицы - уровни вокруг камеры (WaveParticles): r - высота, g - vy; частица лежит ровно в
// одном уровне - уровни складываются
uniform sampler2DArray wp_tex : filter_linear, repeat_disable;
uniform vec4 wp_lv[3];                // начало окна x, z (мир), размер м, есть (1/0)
uniform bool wp_on = false;
// W21 этап 2: дальние кольца (Ocean.ring_uniforms) и длинная волна (Ocean.long_wave_uniforms)
uniform vec4 ring_a[4];               // центр x, z, t0, амплитуда начального горба
uniform vec4 ring_b[4];               // радиус горба, r_min, r_max (вне - волны нет), -
uniform int ring_n = 0;
uniform float sea_depth = 4000.0;
uniform vec4 lw_a = vec4(0.0, 1.0, 0.0, 0.0);
uniform vec4 lw_b = vec4(0.0);
uniform vec4 lw_c = vec4(1.0, 0.0, 0.0, 0.0);
#include "res://addons/terra_water/shaders/wave_events.gdshaderinc"
// T1: остров - глубина по месту (карта IslandField; Ocean.land_rect). FFT одно на всё море, поэтому у берега -
// приближение: смещение каскада x sqrt(tanh(k h)) (k - главная длина волны каскада 0.3 L) и предел обрушения
// tanh(0.55 h / Hs) - относительно глобальной глубины (вне карты и над глубиной - ровно 1, как раньше); к урезу
// волны гаснут, над сушей вода плоская под рельефом. Непрозрачный вариант - дно просвечивает (цвет песка через
// толщу h туда и обратно); вариант с толщей видит настоящее дно (Island, SeaFloor). CPU-зеркало - LandModel.
uniform sampler2D land_tex : filter_linear, repeat_disable;   // RGH: h_i, w
uniform vec4 land_rect = vec4(0.0);                          // начало x, z, размер м, N точек (0 - нет острова)
uniform float land_hs = 1.0;                                 // Hs моря, м (предел обрушения)
uniform vec3 land_absorb = vec3(0.34, 0.06, 0.03);          // ослабление толщи, 1/м (Ocean.water_absorb + scatter)
uniform vec3 land_bottom = vec3(0.62, 0.55, 0.42);          // цвет дна (песок)
#include "res://addons/terra_water/shaders/land/land_depth.gdshaderinc"
#include "res://addons/terra_water/shaders/surf.gdshaderinc"
#include "res://addons/terra_water/shaders/fft_domain.gdshaderinc"

// T1: местная глубина, м (на суше < 0); без острова - глобальная
float land_local_depth(vec2 p) {
	if (land_rect.w < 1.5) {
		return sea_depth;
	}
	return -land_height(land_tex, land_rect, sea_depth, p);
}

// T1: множитель волн каскада длины L на местной глубине h относительно глобальной (1 - как в открытом море)
float land_cascade_k(float L, float h) {
	if (land_rect.w < 1.5 || h >= sea_depth) {
		return 1.0;
	}
	float lam = 0.3 * L;
	return clamp(land_shoal_k(lam, h) / max(land_shoal_k(lam, sea_depth), 1e-3), 0.0, 1.0);
}

// T1: предел обрушения на местной глубине относительно глобальной
float land_limit_k(float h) {
	if (land_rect.w < 1.5 || h >= sea_depth) {
		return 1.0;
	}
	return clamp(land_depth_limit(h, land_hs) / max(land_depth_limit(sea_depth, land_hs), 1e-3), 0.0, 1.0);
}

// высота волновых частиц (вершины)
float wp_height(vec2 p) {
	float h = 0.0;
	for (int l = 0; l < 3; l++) {
		vec4 w = wp_lv[l];
		vec2 u = (p - w.xy) / max(w.z, 1.0);
		if (w.w > 0.5 && all(greaterThan(u, vec2(0.0))) && all(lessThan(u, vec2(1.0)))) {
			h += textureLod(wp_tex, vec3(u, float(l)), 0.0).r;
		}
	}
	return h;
}

// (высота, наклон x, z) волновых частиц (фрагмент): разности вперёд по текселю уровня
vec3 wp_field(vec2 p) {
	vec3 r = vec3(0.0);
	for (int l = 0; l < 3; l++) {
		vec4 w = wp_lv[l];
		vec2 u = (p - w.xy) / max(w.z, 1.0);
		if (w.w > 0.5 && all(greaterThan(u, vec2(0.0))) && all(lessThan(u, vec2(1.0)))) {
			float du = 1.0 / float(textureSize(wp_tex, 0).x);
			float h0 = textureLod(wp_tex, vec3(u, float(l)), 0.0).r;
			float hx = textureLod(wp_tex, vec3(u + vec2(du, 0.0), float(l)), 0.0).r;
			float hz = textureLod(wp_tex, vec3(u + vec2(0.0, du), float(l)), 0.0).r;
			r += vec3(h0, (hx - h0) / (w.z * du), (hz - h0) / (w.z * du));
		}
	}
	return r;
}

// (η, наклон x, z) дальних колец и длинной волны
vec3 far_events(vec2 p, float t) {
	vec3 r = vec3(0.0);
	float vy;
	for (int i = 0; i < 4; i++) {
		if (i >= ring_n) {
			break;
		}
		float d = length(p - ring_a[i].xy);
		if (d >= ring_b[i].y && d <= ring_b[i].z) {
			r += we_ring(p, t, ring_a[i], ring_b[i], sea_depth, vy);
		}
	}
	r += we_long(p, t, lw_a, lw_b, lw_c, vy);
	return r;
}

// (покрытие, свежесть, остаток, вес карты 0..1): от крупного уровня к мелкому, у края окна - плавный переход
vec4 foam_map_at(vec2 p) {
	vec3 v = vec3(0.0, 0.0, 1.0);
	float w_all = 0.0;
	for (int l = 2; l >= 0; l--) {
		vec4 lv = foam_map_lv[l];
		if (lv.w < 0.5) {
			continue;
		}
		vec2 u = (p - lv.xy) / lv.z;
		vec2 e = min(u, 1.0 - u);
		float w = smoothstep(0.01, 0.06, min(e.x, e.y));
		if (w <= 0.0) {
			continue;
		}
		vec3 s = textureLod(foam_map, vec3((p + foam_map_ofs[l]) / lv.z, float(l)), 0.0).rgb;
		v = mix(v, s, w);
		w_all = max(w_all, w);
	}
	return vec4(v, w_all);
}

// W27.3: течение сверх дрейфа в точке (окна карты пены, как foam_map_at; вне окон - 0)
vec2 foam_flow_at(vec2 p) {
	vec2 v = vec2(0.0);
	for (int l = 2; l >= 0; l--) {
		vec4 lv = foam_map_lv[l];
		if (lv.w < 0.5) {
			continue;
		}
		vec2 u = (p - lv.xy) / lv.z;
		vec2 e = min(u, 1.0 - u);
		float w = smoothstep(0.01, 0.06, min(e.x, e.y));
		if (w <= 0.0) {
			continue;
		}
		v = mix(v, textureLod(foam_flow, vec3((p + foam_map_ofs[l]) / lv.z, float(l)), 0.0).rg, w);
	}
	return v;
}

// W27.3: перенос рисунка течением без растяжения (flow map, Crest ComputeFoamWithFlow): две фазы со сдвигом в
// полпериода, рисунок фазы - в точке p - u * phase * T, вес треугольный (фаза сбрасывается при весе 0). Возврат:
// сдвиг A (xy), сдвиг B (zw); вес B - в w_b. FoamModel.flow_phases - менять вместе.
const float FLOW_PERIOD = 4.0;

vec4 flow_phases(vec2 u, float t, out float w_b) {
	float ph0 = fract(t / FLOW_PERIOD);
	float ph1 = fract(t / FLOW_PERIOD + 0.5);
	w_b = abs(1.0 - 2.0 * ph0);
	return vec4(u * ph0 * FLOW_PERIOD, u * ph1 * FLOW_PERIOD);
}

#ifdef WATER_INLAND
// WT3-WT5: водоём (TerraWater): режим 0 - озеро, 1 - река, 2 - лужи; веса каскадов c0..c3 по разгону и глубине
// (TerraWater.cascade_weights); шаг меша; Hs водоёма (предел у уреза); рябь дождя; бурление течения (река);
// толщина мягкого уреза. Вершина: COLOR.r - глубина, g - пена, b - скорость, a - край меша; UV2 - течение xz, м/с.
uniform int inland_mode = 0;
uniform vec4 inland_casc = vec4(0.0, 0.0, 1.0, 1.0);
uniform float inland_spacing = 1.0;
uniform float inland_hs = 0.1;
uniform bool inland_fft = false;
uniform sampler2D inland_nrm : hint_normal, filter_linear_mipmap, repeat_enable;
uniform float rain = 0.0;
uniform float inland_turb = 0.0;
uniform float inland_edge = 0.06;
varying vec4 v_inl;
varying vec2 v_pq;     // 15.11: лужа (inland_mode 2): x — цветение 0..1, y — осевшесть (возраст воды: 0 свежая, мутная от почвы → 1 отстоялась)
varying vec2 v_flow;

// смещение каскада c в точке p, перенесённое течением (две фазы; без течения - одна выборка)
vec3 inland_disp(vec2 p, int c, float lod, vec2 fa, vec2 fb, float fk) {
	float L = tile[c];
	vec3 a = textureLod(disp_tex, vec3(fft_dom(p - fa, c) / L, float(c)), lod).xyz;
	if (fk > 0.002) {
		vec3 b = textureLod(disp_tex, vec3(fft_dom(p - fb, c) / L, float(c)), lod).xyz;
		a = mix(a, b, fk);
	}
	a.xz = fft_back(a.xz, c);
	return a;
}

// производные каскада c (наклон xz, J, пена) с переносом течением
vec4 inland_deriv(vec2 p, int c, vec2 fa, vec2 fb, float fk) {
	vec3 ua = vec3(fft_dom(p - fa, c) / tile[c], float(c));
	vec4 a = texture(deriv_tex, ua);
	if (fk > 0.002) {
		vec4 b = texture(deriv_tex, vec3(fft_dom(p - fb, c) / tile[c], float(c)));
		a = mix(a, b, fk);
	}
	a.xy = fft_back(a.xy, c);
	return a;
}

// запасная рябь без FFT: две бегущие карты нормалей (наклон xz), перенос течением
vec2 inland_noise_slope(vec2 p, float t, vec2 wd, vec2 fa, vec2 fb, float fk) {
	vec2 q1 = (p - fa) / 6.0 + wd * t * 0.05;
	vec2 q2 = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * (p - fa) / 2.3 - wd * t * 0.09;
	vec2 n = (texture(inland_nrm, q1).xy - 0.5) * 2.0 + (texture(inland_nrm, q2).xy - 0.5);
	if (fk > 0.002) {
		vec2 r1 = (p - fb) / 6.0 + wd * t * 0.05;
		vec2 r2 = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * (p - fb) / 2.3 - wd * t * 0.09;
		vec2 m = (texture(inland_nrm, r1).xy - 0.5) * 2.0 + (texture(inland_nrm, r2).xy - 0.5);
		n = mix(n, m, fk);
	}
	return n * 0.12;
}
#endif

uniform float crest_warp = 0.0;   // W29: доля шага, на которую вершина сдвигается к гребню (0 - выкл; опция «Crest refinement»)

// W29: сжатие поверхности (1 - J) каскадов 0 и 1 в точке, сглаженное на шаг сетки (мип на уровень крупнее)
float warp_fold(vec2 p, float spacing, bool prev) {
	float f = 0.0;
	for (int c = 0; c < 2; c++) {
		float L = tile[c];
		float lod = max(log2(spacing / (L / 256.0)) + 1.0, 0.0);
		vec3 uvw = vec3(fft_dom(p, c) / L, float(c));
		float J;
#ifdef MARINER_ENGINE
		if (prev) {
			J = textureLod(deriv_tex_prev, uvw, lod).z;
		} else
#endif
		{
			J = textureLod(deriv_tex, uvw, lod).z;
		}
		f += max(1.0 - J, 0.0);
	}
	return f;
}

// W29 (вариант D: r-адаптивная сетка - без новых вершин и без патча движка): вершина едет к гребню по наклону
// сжатия на crest_warp её шага, не дальше (OceanGrid.crest_shift); у совпадающих вершин колец место и шаг одни -
// сдвиг тоже (без щелей), соседи сходятся к гребню не ближе (1 - 2 crest_warp) шага (без складок); у гребня вершин
// гуще - острый силуэт против неба
vec2 crest_warp_point(vec2 p, float spacing, bool prev) {
	vec2 e = vec2(spacing, 0.0);
	vec2 g = vec2(warp_fold(p + e.xy, spacing, prev) - warp_fold(p - e.xy, spacing, prev),
			warp_fold(p + e.yx, spacing, prev) - warp_fold(p - e.yx, spacing, prev)) * 0.5;
	return p + g / max(length(g), 0.2) * crest_warp * spacing;
}

varying vec2 v_p;       // невозмущённая точка xz (мир)
varying vec4 v_grid;    // W8, отладка: угол треугольника (xyz), уровень сетки + геоморф (w)
varying vec3 v_world;
varying float v_height;
varying float v_csh;     // CL3: тень облаков - множитель прямого солнца (фрагмент -> light())
varying float v_f0;      // F0 воды для light() (из фрагмента: пена, отражение судна, вид снизу)
varying float v_foam_l;  // правка 31.10: доля пены в пикселе - для света пены в light() (рассеяние внутри)
varying float v_thin_l;  // правка 31.10: тонкость гребня (язык) - свет насквозь
varying float v_curl_k;  // W13: доля языка волны-убийцы на этой сетке (вершина) - фрагмент берёт ту же
uniform float cam_air = 1.0;   // W13: камера над водой (1) - изнанка поверхности в кадре - перехлёст (язык, складка), не вид снизу
varying float v_shoal;   // T1: доля волн у берега (средний множитель обмеления и предела обрушения, 1 - открытое море)
varying vec3 v_cw;       // SB2: доля каскадов FFT по месту (обмеление x предел по глубине x передача длинных волн прибою)
uniform float fx_sun_radius = 0.0093;   // угловой радиус солнца, рад (StormFX: размер диска - небо и блик одним числом)

float envelope(vec2 p) {
	float d = length(p - env_params.xy);
	return mix(1.0, env_far, smoothstep(env_params.z * 0.5, env_params.z, d));
}

// вес каскада по шагу сетки (W1): каскад входит в геометрию, когда на его самые длинные волны (~L/4) приходится
// >= 6 вершин; W8: spacing - настоящий местный шаг кольца с геоморфом (непрерывен), а не радиальная формула
float cascade_w(float L, float spacing) {
	return 1.0 - smoothstep(L / 24.0, L / 12.0, spacing);
}

#ifdef WATER_SURF_STRIP
// SB3m: густая полоса прибоя (runtime/surf_strip.gd): сетка (столбец i, строка j) -> место у линии прибоя. Столбец
// - место вдоль линии (номер среза u, дробный), строка - поперёк (d м к берегу от линии). Шаг растёт с расстоянием
// до камеры: s(x) = max(a, c sqrt(x^2 + e^2)) - число узлов до x = N(x) (обратная - Ninv) аналитически (asinh); узлы
// поровну по N между краями полосы: у камеры мелко, вдали крупнее, без швов и скачков (места плывут с камерой).
uniform vec4 strip_col = vec4(0.0, 0.0, 1.0, 1.0);    // u камеры (срезы), N у s0, N у s1, столбцов
uniform vec4 strip_colp = vec4(1.5, 0.015, 10.0, 3.0); // a м, c, e м, шаг срезов м
uniform vec4 strip_row = vec4(0.3, 0.005, 1.0, 2.0);   // a м, c, строк, высота камеры м
uniform vec4 strip_cam = vec4(0.0, 0.0, 0.0, 0.0);     // камера x, z (сцена), s0, s1

float strip_x0(float a, float c, float e) {
	return sqrt(max((a / c) * (a / c) - e * e, 0.0));
}
float strip_n(float x, float a, float c, float e) {
	float x0 = strip_x0(a, c, e);
	float ax = abs(x);
	float n = ax <= x0 ? ax / a : x0 / a + (asinh(ax / e) - asinh(x0 / e)) / c;
	return x < 0.0 ? -n : n;
}
float strip_ninv(float n, float a, float c, float e) {
	float x0 = strip_x0(a, c, e);
	float an = abs(n);
	float x = an <= x0 / a ? an * a : e * sinh(c * (an - x0 / a) + asinh(x0 / e));
	return n < 0.0 ? -x : x;
}
float strip_sp(float x, float a, float c, float e) {
	return max(a, c * sqrt(x * x + e * e));
}

// узел (i, j) -> точка сцены xz; sp - шаг (среднее поперёк и вдоль, для каскадов FFT), sr - шаг поперёк (прибой)
vec2 strip_place(vec2 ij, out float sp, out float sr, out float inside, out float scol) {
	float nc = mix(strip_col.y, strip_col.z, ij.x / strip_col.w);
	float al = strip_ninv(nc, strip_colp.x, strip_colp.y, strip_colp.z);
	float sc = strip_sp(al, strip_colp.x, strip_colp.y, strip_colp.z) * max((strip_col.z - strip_col.y) / strip_col.w, 1.0);
	float u = clamp(strip_col.x + al / strip_colp.w, strip_cam.z, strip_cam.w);
	int s = int(floor(u));
	float w = u - float(s);
	int s1 = int(strip_cam.w + 0.5);
	if (s >= s1) {
		s = s1;
		w = 0.0;
	}
	vec4 a0 = texelFetch(surf_sec, ivec2(s, 0), 0);
	vec4 a3 = texelFetch(surf_sec, ivec2(s, 3), 0);
	float fr = texelFetch(surf_sec, ivec2(s, 4), 0).w;
	if (w > 0.0) {
		a0 = mix(a0, texelFetch(surf_sec, ivec2(s + 1, 0), 0), w);
		a3 = mix(a3, texelFetch(surf_sec, ivec2(s + 1, 3), 0), w);
		fr = mix(fr, texelFetch(surf_sec, ivec2(s + 1, 4), 0).w, w);
	}
	vec2 P = a0.xy;
	vec2 SH = normalize(a0.zw);
	float back = -(SURF_BACK_HB * a3.x + 5.0);
	float front = max(fr, back + 10.0);
	float dc = dot(strip_cam.xy - P, SH);
	float ea = (u - strip_col.x) * strip_colp.w;
	float er = sqrt(ea * ea + strip_row.w * strip_row.w + 1.0);
	float r0 = strip_n(back - dc, strip_row.x, strip_row.y, er);
	float r1 = strip_n(front - dc, strip_row.x, strip_row.y, er);
	float d = dc + strip_ninv(mix(r0, r1, ij.y / strip_row.z), strip_row.x, strip_row.y, er);
	d = clamp(d, back, front);
	sr = strip_sp(d - dc, strip_row.x, strip_row.y, er) * max((r1 - r0) / strip_row.z, 1.0);
	sp = sqrt(sr * sc);
	scol = sc;
	// м до края полосы (тыл, взбег, концы куска)
	inside = min(min(d - back, front - d), min((u - strip_cam.z), (strip_cam.w - u)) * strip_colp.w);
	return P + SH * d;
}
#endif

void vertex() {
	float o_time = ocean_time;
#ifdef MARINER_ENGINE
	bool prev_frame = PREVIOUS_FRAME;
	if (prev_frame) {
		o_time = ocean_time_prev;
	}
#endif
	// W8: место вершины - кольца по экрану (ocean_grid.gdshaderinc); мир xz не зависит от сдвигов узла, поэтому
	// прошлый кадр (E1) берёт ту же точку моря с прошлыми смещениями - векторы движения без скачков от снапа
	float spacing;
	float g_lod;
	vec3 g_bary;
#ifdef WATER_INLAND
	// WT3: меш водоёма - вершины на своём уровне (мир из MODEL_MATRIX), шаг - униформой
	spacing = inland_spacing;
	g_lod = -1.0;
	g_bary = vec3(1.0);
	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec2 p = world.xz;
	v_inl = COLOR;
	v_pq = UV;
	v_flow = UV2;
#else
#ifdef WATER_SURF_STRIP
	float s_row;
	float s_in;
	float s_col;
	vec2 p = strip_place(VERTEX.xy, spacing, s_row, s_in, s_col);
	// SB3m.1 (видео 06.11, полный ветер: мерцание у волн, швы по краям полосы): к краю полосы волны моря - как у сетки
	// моря здесь (шаг её кольца: те же каскады FFT и острота) - на краю обе поверхности совпадают, без пересечения
	{
		vec2 cq = (p - grid_origin) / grid_s_min;
		float s_grid = grid_s_min * exp2(grid_lambda(cq));
		spacing = mix(max(s_grid, spacing), spacing, smoothstep(0.5 * s_grid, 2.0 * s_grid + 2.0, s_in));
	}
	g_lod = 0.0;
	float corner = mod(VERTEX.x + 2.0 * VERTEX.y, 3.0);       // угол треугольника - отладочный каркас (grid_debug)
	g_bary = vec3(corner < 0.5 ? 1.0 : 0.0, abs(corner - 1.0) < 0.5 ? 1.0 : 0.0, corner > 1.5 ? 1.0 : 0.0);
	vec3 model_o = MODEL_MATRIX[3].xyz;
	VERTEX = vec3(p.x - model_o.x, 0.0, p.y - model_o.z);
	vec3 world = model_o + VERTEX;
#else
	vec2 pq = grid_place(VERTEX, spacing, g_lod, g_bary);
	vec3 model_o = MODEL_MATRIX[3].xyz;
	VERTEX = vec3((grid_origin.x - model_o.x) + pq.x * grid_s_min, 0.0, (grid_origin.y - model_o.z) + pq.y * grid_s_min);
	vec3 world = model_o + VERTEX;
	vec2 p = world.xz;
#endif
#endif
#ifndef WATER_SURF_STRIP
	if (crest_warp > 0.0 && g_lod >= 0.0) {
		bool pf = false;
#ifdef MARINER_ENGINE
		pf = prev_frame;
#endif
		p = crest_warp_point(p, spacing, pf);
		VERTEX.xz += p - world.xz;
		world.xz = p;
	}
#endif
	v_grid = vec4(g_bary, g_lod);
	float env = envelope(p);
	vec3 disp = vec3(0.0);
#ifdef WATER_INLAND
	// WT3: у уреза волны не выше предела по глубине (Hs <= 0.55 h); течение переносит волны (две фазы)
	env = 1.0;
	float l_h = v_inl.x;
	float l_lim = clamp(l_h / max(1.8 * inland_hs, 0.02), 0.0, 1.0);
	v_shoal = l_lim;
	v_cw = vec3(l_lim);
	float fk_v = 0.0;
	vec2 fa_v = vec2(0.0);
	vec2 fb_v = vec2(0.0);
	if (dot(v_flow, v_flow) > 1e-6) {
		vec4 f4 = flow_phases(v_flow, o_time, fk_v);
		fa_v = f4.xy;
		fb_v = f4.zw;
	}
	if (inland_fft) {
		for (int c = 0; c < 3; c++) {
			float w = cascade_w(tile[c], spacing) * inland_casc[c];
			if (w > 0.0) {
				float lod = max(log2(spacing / (tile[c] / 256.0)) + geo_lod_bias, 0.0);
				disp += inland_disp(p, c, lod, fa_v, fb_v, fk_v) * w;
			}
		}
	}
	float chop_k = chop_far / (chop_far + max(spacing - 0.5, 0.0));
	disp.xz *= chop_k;
	disp *= l_lim;
	disp.y *= v_inl.a;
#else
	// T1: глубина по месту (остров): обмеление каскадов и предел обрушения
	float l_h = land_local_depth(p);
	float l_lim = land_limit_k(l_h);
	// SB2: длинные каскады (0, 1: волны ветрового моря и зыби) за линией обрушения переходят в волны прибоя
	float s_long = surf_long_w(p);
	v_cw = vec3(land_cascade_k(tile[0], l_h) * s_long, land_cascade_k(tile[1], l_h) * s_long, land_cascade_k(tile[2], l_h)) * l_lim;
	v_shoal = 0.6 * v_cw.x + 0.3 * v_cw.y + 0.1 * v_cw.z;
	for (int c = 0; c < 3; c++) {
		float L = tile[c];
		float w = cascade_w(L, spacing) * land_cascade_k(L, l_h) * (c < 2 ? s_long : 1.0);
		if (w > 0.0) {
			// W1/W9: мип с запасом по местному шагу - короткие волны каскада размыты до ~6 вершин на длину волны;
			// их рельеф остаётся в нормалях пикселя (фрагмент читает производные полностью), гребень не режется в пик
			float lod = max(log2(spacing / (L / 256.0)) + geo_lod_bias, 0.0);
			vec3 uvw = vec3(fft_dom(p, c) / L, float(c));     // W27.4: каскад 1 - в повёрнутых координатах
			vec3 dc;
#ifdef MARINER_ENGINE
			if (prev_frame) {
				dc = textureLod(disp_tex_prev, uvw, lod).xyz;
			} else
#endif
			{
				dc = textureLod(disp_tex, uvw, lod).xyz;
			}
			dc.xz = fft_back(dc.xz, c);
			if (c == 2) {
				dc.xz *= geo_c2_chop;    // W8: c2 в геометрии - предел складок по спектру (OceanFFT.geo_fine_chop)
			}
			disp += dc * w;
		}
	}
	// W2: горизонтальное сжатие гребней - слабее на крупной сетке (острый хребет из пары клеток)
	// W22 / правка 31.10 (скриншот: «языки» - листы воды, торчащие из гребней): множитель остроты по месту (было
	// mix(0.8, 1, якобиан)) сам рождал складки - его производная x смещение в метрах; замер на GPU-данных (8-12
	// баллов, сетка 0.3 м): вывернутых треугольников 1.2-1.6 % против 0.11-0.14 % без него. Теперь острота по месту
	// не меняется (только по шагу сетки - плавно), перехлёсты ограничены глобально: острота по статистике спектра
	// (OceanFFT._fold_limit, FOLD_SIGMA)
	float chop_k = chop_far / (chop_far + max(spacing - 0.5, 0.0));
	disp.xz *= chop_k;
	disp *= env;
	vec2 r_sl;
	float r_fold;
	v_curl_k = 1.0;      // W13: запись воды - только вертикаль (язык - CrestLip), на любой сетке
	disp += rogue_disp_k(p, o_time, v_curl_k, r_sl, r_fold);
	if (near_params.w > 0.5) {
		vec2 nu = (p - near_params.xy) / near_params.z;
		if (all(greaterThan(nu, vec2(0.0))) && all(lessThan(nu, vec2(1.0)))) {
			disp.y += textureLod(near_tex, nu, 0.0).r * near_edge(nu);
		}
	}
	// W21-2: волновые частицы, дальние кольца, длинная волна
	if (wp_on) {
		disp.y += wp_height(p);
	}
	if (g_lod >= 0.0) {
		disp.y += far_events(p, o_time).x;    // (внешний край юбки - плоский)
	}
	disp *= l_lim;      // T1: у берега волны (и след, кольца) не выше предела по глубине, на суше - ноль
	// этап 2 обрушения: прибой (SurfZone) - часть поверхности моря; SB1.1: запись сглажена на полшага сетки (пила
	// на крутом склоне между узлами)
	// SB3m.1 (видео 06.11: размытие в движении размывало прибой): векторы движения прибоя - без него (быстрый подъём
	// и спад воды в точке на крутом фронте - не движение воды, размытие его не должно мазать): прошлый кадр - то же время
	float t_surf = ocean_time;
#ifdef WATER_SURF_STRIP
	vec4 sfv = surf_eval_b2(p, t_surf, vec2(0.5 * s_row, 0.5 * s_col));     // SB3m: поперёк и вдоль гребня - свои шаги
#else
	vec4 sfv = surf_eval_b(p, t_surf, 0.5 * spacing);
#endif
#ifndef WATER_INLAND
	// SB1.4 -> SB2: было гашение всех волн моря в полосе прибоя до 0.3 (море у берега мёртвое); теперь длинные
	// каскады переданы прибою у линии (s_long в весах каскадов), короткий остаётся. Боковое смещение за линией -
	// слабее, а на крутом склоне волны прибоя (фронт подходящей волны, вал бора) - нет: на густой полосе оно
	// сдвигало вершины склона вбок и рвало его в гребёнку (бенч с ПК 06.11, «Ультра»: зубья через 1 м вдоль вала)
	float s_steep = max(sfv.w, sfv.y);
	disp.xz *= mix(0.25, 1.0, s_long) * (1.0 - 0.9 * s_steep);
	disp.y *= 1.0 - 0.5 * s_steep;
#endif
	disp.y += sfv.x;
	// накат на пляж: тонкий слой воды взбегает по земле (над ней) и стекает; SB1.1: у кромки слой уходит под землю
	// (было - вровень с ней: мерцание и пятна по траве), тонкое - прозрачно во фрагменте (thin_k)
	// SB1.2 (шторм, скриншоты 05.11: белые стены на кромке): за кромкой наката поверхность шла отвесно с высоты
	// взбега (в шторм ~6 м) до уровня моря - там, где карта глубины выше настоящего рельефа, стена была видна. Теперь
	// за кромкой вода спускается под землю с тем же уклоном, что поднималась (2 zt - g - 0.3: на кромке - zt - 0.3,
	// на уровне моря при g = 2 zt), без обрыва
	if (surf_on && l_h < 0.5) {
		vec4 swv = surf_swash(p, t_surf, -l_h);
		float sw = swv.x;
		float gg = max(-l_h, 0.0);
		if (sw > 0.002) {
			disp.y = max(disp.y, -l_h + sw - 0.04 * (1.0 - smoothstep(0.0, 0.08, sw)));
		} else if (swv.z > 0.05 && gg > 0.0) {
			disp.y = max(disp.y, min(2.0 * swv.z - gg - 0.3, gg - 0.3));
		}
	}
#ifdef MARINER_ENGINE
	// SB5m.2 (бенч с ПК 06.11, «Ультра»: гребёнка и мерцание вдоль вала при FSR 3.1 / DLSS): векторы движения прибоя -
	// сдвиг вала к берегу (surf_wave_vel), а не ход вершины вверх-вниз (SB3m.1 их обнулял - размытие по ним
	// выключено, своё - по камере): прошлый кадр - эта же точка вала была дальше в море на c dt. Вес - где прибой
	// выше моря (высота, фронт, вал в пене), чтобы не сдвигать чистое море.
	if (prev_frame && surf_on) {
		float w_s = max(smoothstep(0.1, 0.5, abs(sfv.x)), max(sfv.w, sfv.y));
		if (w_s > 0.0) {
			float dt_s = clamp(ocean_time - ocean_time_prev, 0.0, 0.1);
			VERTEX.xz -= surf_wave_vel(p, l_h) * dt_s * w_s;
		}
	}
#endif
#ifndef WATER_SURF_STRIP
	// SB3m: внутри густой полосы прибоя (дальше запаса от её края) сетка моря - под ней (рисует полоса). Запас - шаг
	// сетки: треугольник от края вниз весь под полосой
	{
		float shb;
		float sin_ = surf_strip_inside(p, shb);
		// SB3m.1: плавно (у края - вровень с полосой, к запасу - под ней): в полосе краёв сетка моря не выше полосы
		if (sin_ > 0.0) {
			float mg = 1.5 * spacing + 1.0;
			disp.y -= (0.4 * smoothstep(0.0, 0.5 * mg, sin_) + (1.6 + 1.5 * shb) * smoothstep(0.5 * mg, mg, sin_));
		}
	}
#endif
#endif
	VERTEX += disp;
	v_p = p;
	v_height = disp.y;
	v_world = world + disp;
}

// Пена по покрытию: пиксель покрыт, если его порог в текстуре выше 1 - cov. Край мягкий не уже пикселя; там, где
// ячейки текстуры мельче пикселя, - само покрытие (среднее по площади то же, без скачка яркости вдали).
float foam_thr(float h, float cov, float far_k, float edge) {
	float soft = clamp(max(fwidth(h) * 1.5 * water_aa, edge), 0.04, 0.5);
	float f = smoothstep(1.0 - cov, 1.0 - cov + soft, h + soft * 0.5);
	return mix(f, cov, far_k) * step(0.002, cov);
}

// W22: пена с плотностью: у порога пена тонкая (бахрома, крошка - сквозь неё вода), к ядру плотнее - на запасе w
// над порогом. Вдали (ячейки мельче пикселя) - среднее этой плотности по площади (аналитически, h равномерна).
float foam_den(float h, float cov, float far_k, float edge, float w) {
	float soft = clamp(max(fwidth(h) * 1.5 * water_aa, edge), 0.03, 0.5);
	float m = h - (1.0 - cov) + soft * 0.5;
	float a = pow(clamp(m / (w + soft), 0.0, 1.0), 0.8);
	float e = cov < w ? w / 1.8 * pow(cov / w, 1.8) : w / 1.8 + cov - w;
	return mix(a, e, far_k) * step(0.002, cov);
}

// W22: сумма двух равномерных карт порогов (два масштаба - без повторов плитки, крошка поверх кучек) снова
// равномерна: функция распределения a*U1 + b*U2 (a >= b, a + b = 1) - трапеция
float uni2(float u1, float u2, float a) {
	float b = 1.0 - a;
	float x = a * u1 + b * u2;
	if (x < b) return x * x / (2.0 * a * b);
	if (x > a) return 1.0 - (1.0 - x) * (1.0 - x) / (2.0 * a * b);
	return (x - b * 0.5) / a;
}

// W17: бикубическая (B-сплайн) выборка мипа 0 - вблизи, где на тексель FFT приходится много пикселей:
// без ромбиков и ступенек билинейной выборки (GPU Gems 2, гл. 20; так же в GodotOceanWaves)
vec4 cubic_w(float a) {
	float a2 = a * a;
	float a3 = a2 * a;
	return vec4(-a3 + 3.0 * a2 - 3.0 * a + 1.0, 3.0 * a3 - 6.0 * a2 + 4.0, -3.0 * a3 + 3.0 * a2 + 3.0 * a + 1.0, a3) / 6.0;
}
vec4 tex_bicubic(sampler2DArray s, vec3 uvw) {
	vec2 dims = vec2(textureSize(s, 0).xy);
	vec2 inv = 1.0 / dims;
	vec2 st = uvw.xy * dims + 0.5;
	vec2 f = fract(st);
	vec4 wx = cubic_w(f.x);
	vec4 wy = cubic_w(f.y);
	vec4 g = vec4(wx.xz + wx.yw, wy.xz + wy.yw);
	vec4 h = (vec4(wx.yw, wy.yw) / g + vec2(-1.5, 0.5).xyxy + floor(st).xxyy) * inv.xxyy;
	vec2 w = g.xz / (g.xz + g.yw);
	return mix(mix(textureLod(s, vec3(h.yw, uvw.z), 0.0), textureLod(s, vec3(h.xw, uvw.z), 0.0), w.x),
		mix(textureLod(s, vec3(h.yz, uvw.z), 0.0), textureLod(s, vec3(h.xz, uvw.z), 0.0), w.x), w.y);
}

float sd_box2(vec2 p, vec2 b) {
	vec2 d = abs(p) - b;
	return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0);
}

// W28: цвет на просвет по составу воды и длине пути (константы и формулы - как WaterOptics, тест сверяет числа)
const float W28_DREF = 1.0;      // м: путь, на котором scatter_color (glow пресета) - свечение гребня
const float W28_L0 = 2.0;        // м: масштаб пути света в волне до гребня
const float W28_KDIR = 0.1;      // доля прямого света сквозь тонкую воду
const float W28_GAIN = 0.2227;   // яркость свечения (калибровка по Атлантике)
const float W28_BODY = 0.1947;   // яркость толщи (калибровка по Атлантике)
const float W28_AER_B = 8.0;     // 1/м: рассеяние пузырей (кильватер, бурун)
const float W28_AER_K = 0.6;     // наибольшая доля цвета пузырьковой воды в толще
const float W28_D_TIP = 0.12;    // толщина кромки гребня, м (+ доля высоты волны)
const float W28_D_TIP_K = 0.1;
const float W28_D_LOW_K = 1.2;   // ниже гребня - доля высоты волны
const float W28_D_LOW_MIN = 0.4;
const float W28_D_MAX = 4.0;

// диффузное отражение полубесконечной среды (Hapke) по альбедо однократного рассеяния
vec3 w28_hapke(vec3 om) {
	vec3 g = sqrt(clamp(vec3(1.0) - om, 0.0, 1.0));
	return (vec3(1.0) - g) / (vec3(1.0) + g);
}

// свет на просвет через путь d, м (линейный, на единицу света): физика (рассеянный свет толщи с путём d + l, l -
// по поглощению; прямой свет сквозь тонкую воду) и опора пресета (anchor = glow на W28_DREF: тоньше - по чистой
// воде, толще - по всей толще); доля физики phys_w
vec3 w28_transmit(vec3 anchor, float d) {
	vec3 a = water_absorb;
	vec3 sig = a + water_scatter_r;
	vec3 om = water_scatter_r / max(sig, vec3(1e-4));
	float ell = W28_L0 / (1.0 + (a.x + a.y + a.z) / 3.0 * W28_L0);
	vec3 phys = W28_GAIN * (om * exp(-a * (d + ell)) + W28_KDIR * exp(-sig * d));
	vec3 k = mix(water_ext_w, sig, step(W28_DREF + 1e-4, d));
	vec3 art = anchor * exp(-k * (d - W28_DREF));
	return mix(art, phys, phys_w);
}

// пузырьковая вода (кильватер, бурун): толща с добавочным рассеянием пузырей - светлее, окрашена поглощением
vec3 w28_aerated() {
	vec3 b = water_scatter_r + vec3(W28_AER_B);
	return W28_BODY * w28_hapke(b / max(water_absorb + b, vec3(1e-4)));
}

// толщина гребня на просвет, м: у кромки (c2 -> 1) тонко, ниже - доля высоты волны; скользящий взгляд - длиннее
float w28_thickness(float c2, float amp, float ndv) {
	float h = max(amp * 0.45, 0.1);
	float tip = W28_D_TIP + W28_D_TIP_K * h;
	float low = clamp(W28_D_LOW_K * h, W28_D_LOW_MIN, W28_D_MAX);
	return mix(low, tip, clamp(c2, 0.0, 1.0)) * mix(1.5, 1.0, clamp(abs(ndv), 0.0, 1.0));
}

// W30.2: процедурная пена - плитки Ванга по стадиям (FoamWang: атлас 4 x 4 плитки с рамкой на стадию, слой =
// стадия): плитка - по цветам 4 углов решётки плиток (хеш угла - апериодично, без повторов), оси плитки - по ветру
// (u - вдоль), стадии смешиваются плавно; R - порог покрытия, G - толщина / 5 см, B - размер пузыря, A - дыры
uniform sampler2DArray foam_wang : filter_linear_mipmap, repeat_disable;
uniform bool foam_wang_on = false;
uniform vec4 foam_wang_p = vec4(4.0, 256.0, 8.0, 6.0);     // плитка м, пикселей плитки, рамка, стадий

int wang_corner(vec2 c) {
	uvec2 u = uvec2(ivec2(c));
	uint h = u.x * 0x8da6b343u ^ u.y * 0xd8163841u;
	h ^= h >> 13u;
	h *= 0x7feb352du;
	h ^= h >> 15u;
	return int((h >> 7u) & 1u);
}

vec4 wang_tile(vec2 q, float layer, float lod) {
	vec2 cell = floor(q);
	vec2 f = q - cell;
	int t = wang_corner(cell) | (wang_corner(cell + vec2(1.0, 0.0)) << 1) | (wang_corner(cell + vec2(0.0, 1.0)) << 2)
			| (wang_corner(cell + vec2(1.0, 1.0)) << 3);
	float tp = foam_wang_p.y + 2.0 * foam_wang_p.z;
	vec2 px = vec2(float(t % 4), float(t / 4)) * tp + foam_wang_p.z + f * foam_wang_p.y;
	return textureLod(foam_wang, vec3(px / (4.0 * tp), layer), lod);
}

// правка 31.10 (по фото пользователя: рисунок синтетический): пена - многослойный материал. Слои атласа: R - поле дыр и
// пятен, G - ядра пузырей, B - кромки и купола, A - микрорельеф; «тело» (плавная толщина) - гладкий шум в мире. Стадия
// задаёт сложение (foam_shade: вес дыр, порог дыр, глубина пузырей, мягкость толщи).
uniform vec4 foam_shade[8];
uniform sampler2D foam_body_noise : hint_default_white, filter_linear_mipmap, repeat_enable;

vec4 wang_shade(float st) {
	float sm = clamp(st, 0.0, foam_wang_p.w - 1.0);
	int s0 = int(floor(sm));
	int s1 = min(s0 + 1, int(foam_wang_p.w) - 1);
	return mix(foam_shade[s0], foam_shade[s1], sm - floor(sm));
}

// тело пены: плавная толщина (м -> 0..1), область слегка искажена (без «пятен-кругов»)
float foam_body(vec2 pw) {
	vec2 w = vec2(texture(foam_body_noise, pw / 41.0).r, texture(foam_body_noise, pw / 41.0 + vec2(0.37, 0.71)).r) - 0.5;
	vec2 q = pw + w * 6.0;
	float b = texture(foam_body_noise, q / 9.0).r * 0.6 + texture(foam_body_noise, q / 3.1 + vec2(0.13, 0.57)).r * 0.4;
	return smoothstep(0.2, 0.8, b);
}

// плотность пены и яркость (кромки пузырей) при количестве cov: тело - мягко (плавность), дыры - резким порогом
// (рваные пятна с чётким краем), ядра пузырей - вода сквозь пену; вдали (far_k) - покрытие без рисунка
// W30.4: пена - рассеивающий слой толщины d (м): почти не поглощает, свет блуждает между плёнками пузырей с
// транспортной длиной FOAM_LSTAR (порядка размера пузыря). Диффузное отражение слоя R = d / (d + l*), пропускание
// T = 1 - R: толстая шапка (5-8 см) - непрозрачная белая, тонкое кружево (мм) - полупрозрачное: сквозь него видна
// вода, против солнца оно светится сильнее толстой. FoamWang.foam_reflect / foam_opacity - менять вместе.
const float FOAM_LSTAR = 0.003;
const float FOAM_OP_MIN = 0.8;

float foam_reflect(float d) {
	return d / (d + FOAM_LSTAR);
}

float foam_opacity(float d) {
	return mix(FOAM_OP_MIN, 1.0, foam_reflect(d));
}

// W30.3: пузыри вблизи - ячейки Ворлея в пикселе (мельче атласа: ячейка BUB_CELL м). В ячейке - пузырь или нет
// (доля dens), центр - в ячейке, радиус 0.22-0.45 ячейки (мелких больше), живёт 2-6 с (растёт, лопается).
// Пузырь - купол: из соседних берётся верхний. Возврат: (внутри с AA, близость к краю 0..1, уклон купола x, z).
const vec2 BUB_CELL = vec2(0.05, 0.02);   // м: крупные (r до 2.3 см) и мелкие (до 9 мм); FoamWang.BUB_CELL
const float BUB_R0 = 0.22;
const float BUB_R1 = 0.45;

uint bub_hash(ivec2 c, uint salt) {
	uint h = uint(c.x) * 1597334677u ^ uint(c.y) * 3812015801u ^ salt * 2654435769u;
	h ^= h >> 16u;
	h *= 2246822519u;
	h ^= h >> 13u;
	h *= 3266489917u;
	h ^= h >> 16u;
	return h;
}

vec4 foam_bubble_layer(vec2 x, float cell, float dens, float t, float aa, uint salt) {
	vec2 g = x / cell;
	vec2 gi = floor(g);
	vec2 gf = g - gi;
	float best = -1.0;
	vec4 o = vec4(0.0);
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			ivec2 c = ivec2(gi) + ivec2(i, j);
			uint h = bub_hash(c, salt);
			if (float(h & 1023u) / 1023.0 > dens) {
				continue;
			}
			uint h2 = bub_hash(c, salt + 7u);
			vec2 cp = vec2(float(i), float(j)) + 0.2 + 0.6 * vec2(float((h >> 10u) & 1023u), float((h >> 20u) & 1023u)) / 1023.0;
			float life = mix(2.0, 6.0, float(h2 & 255u) / 255.0);
			float ph = fract(t / life + float((h2 >> 8u) & 1023u) / 1023.0);
			float r = mix(BUB_R0, BUB_R1, pow(float((h2 >> 18u) & 1023u) / 1023.0, 1.6)) * mix(0.6, 1.0, smoothstep(0.0, 0.12, ph));
			vec2 d = gf - cp;
			float dd = length(d);
			float ins = 1.0 - smoothstep(r - aa, r + aa, dd);
			if (ins <= 0.0) {
				continue;
			}
			float z = sqrt(max(r * r - dd * dd, 0.0));
			if (z > best) {
				best = z;
				vec2 sl = -d / max(z, 0.25 * r);           // уклон купола (на кромке ограничен)
				o = vec4(ins, 1.0 - z / r, sl);
			}
		}
	}
	return o;
}

// W30.3: пузыри обоих слоев в точке xb (м): (внутри, близость к краю, уклон x, z) верхнего; b_sh - тень соседа:
// шаг к солнцу на высоту купола - если там пузырь, эта точка в его тени
vec4 bubbles_at(vec2 xb, float dens, float t, float fpr, float k1, float k2, vec3 Lb, out float b_sh) {
	vec4 b1 = foam_bubble_layer(xb, BUB_CELL.x, dens * 0.8, t, fpr / BUB_CELL.x, 11u) * k1;
	vec4 b2 = k2 > 0.0 ? foam_bubble_layer(xb, BUB_CELL.y, dens, t, fpr / BUB_CELL.y, 29u) * k2 : vec4(0.0);
	vec4 b = b1.x >= b2.x ? b1 : b2;
	vec2 xs = xb + Lb.xz / max(Lb.y, 0.2) * 0.008;
	b_sh = foam_bubble_layer(xs, BUB_CELL.x, dens * 0.8, t, fpr / BUB_CELL.x, 11u).x * k1;
	b_sh = max(b_sh, k2 > 0.0 ? foam_bubble_layer(xs, BUB_CELL.y, dens, t, fpr / BUB_CELL.y, 29u).x * k2 : 0.0);
	return b;
}

// W30.3: видимость слоя пузырей ячейки cell при следе пикселя fpr (м): полностью - пиксель мельче 0.08 ячейки
// (мелкий пузырь ~3 пикселя), нет - крупнее 0.16 (иначе мерцает); FoamWang.bubble_vis
float bubble_vis(float fpr, float cell) {
	return 1.0 - smoothstep(0.08 * cell, 0.16 * cell, fpr);
}

vec2 foam_layers(vec4 t, vec4 sh, float cov, float body, float far_k) {
	// правка 31.10 (резкие края): на краю пятна (покрытие мало) переход тела шире и пена там тоньше - край
	// расходится клочьями и прозрачнеет, а не обрезан линией
	float fringe = 1.0 - smoothstep(0.0, 0.6, cov);
	float soft = max(sh.w, 0.03) + 0.15 * fringe;
	float c = cov * (1.0 + 2.0 * soft) - soft;
	float m = clamp(body * 0.65 + t.a * 0.35, 0.0, 1.0);
	float a_body = smoothstep(-soft, soft, m - (1.0 - c));
	float e = max(fwidth(t.r) * 1.5 * water_aa, 0.025);
	float hole = smoothstep(sh.y - e, sh.y + e, t.r + (cov - 0.5) * 0.6);
	float a = a_body * mix(1.0, hole, sh.x);
	a *= 1.0 - t.g * sh.z * (1.0 - far_k);
	a = mix(a, a_body * mix(1.0, 0.7, sh.x), far_k);       // вдали остаётся плавное тело, мелкие слои уходят
	a *= mix(1.0, smoothstep(0.0, 0.35, cov), 0.6);
	return vec2(clamp(a, 0.0, 1.0), 1.0 + t.b * 0.15 * (1.0 - far_k));
}

vec4 wang_stage(vec2 q, float st, float lod) {
	float sm = clamp(st, 0.0, foam_wang_p.w - 1.0);
	float s0 = floor(sm);
	vec4 a = wang_tile(q, s0, lod);
	float k = sm - s0;
	if (k < 0.01) {
		return a;
	}
	return mix(a, wang_tile(q, min(s0 + 1.0, foam_wang_p.w - 1.0), lod), k);
}

// W27.3: выборки атласа в двух фазах переноса (k - вес фазы b; без течения - одна выборка)
vec4 wang_stage2(vec2 qa, vec2 qb, float k, float st, float lod) {
	if (k < 0.002) {
		return wang_stage(qa, st, lod);
	}
	if (k > 0.998) {
		return wang_stage(qb, st, lod);
	}
	return mix(wang_stage(qa, st, lod), wang_stage(qb, st, lod), k);
}

vec4 wang_tile2(vec2 qa, vec2 qb, float k, float layer, float lod) {
	if (k < 0.002) {
		return wang_tile(qa, layer, lod);
	}
	if (k > 0.998) {
		return wang_tile(qb, layer, lod);
	}
	return mix(wang_tile(qa, layer, lod), wang_tile(qb, layer, lod), k);
}

const float FOAM_BUMP = 0.012;     // W27.1: высота комков пены, м
const float FOAM_G_MAX = 40.0;     // W27.1: наклон рисунка не больше, 1/м (край пятна на крупной текстуре)
const float BUBBLE_DEPTH = 0.35;   // W27.2: пузыри под пеной, м

#ifdef WATER_INLAND
// WT5: рябь дождя - кольца от капель: ячейки RAIN_CELL м, в ячейке капля с вероятностью amount за период, кольцо
// расходится (радиус растёт, гребень гаснет) - наклон кольцевой волны; два слоя разного шага.
const float RAIN_CELL = 0.3;

vec2 rain_ripples(vec2 p, float t, float amount) {
	vec2 sl = vec2(0.0);
	for (int layer = 0; layer < 2; layer++) {
		float cell = layer == 0 ? RAIN_CELL : RAIN_CELL * 0.63;
		vec2 g = p / cell + float(layer) * 17.31;
		vec2 gi = floor(g);
		for (int j = -1; j <= 1; j++) {
			for (int i = -1; i <= 1; i++) {
				ivec2 c = ivec2(gi) + ivec2(i, j);
				uint h = bub_hash(c, 401u + uint(layer) * 13u);
				float per = mix(0.7, 1.3, float(h & 255u) / 255.0);
				float tt = t / per + float((h >> 8u) & 1023u) / 1023.0;
				float ph = fract(tt);
				// новая капля каждый период - в своём месте ячейки и не всегда
				uint h2 = bub_hash(c + ivec2(int(floor(tt)) * 7, 0), 911u + uint(layer));
				if (float(h2 & 1023u) / 1023.0 > amount) {
					continue;
				}
				vec2 cp = vec2(c) + 0.15 + 0.7 * vec2(float((h2 >> 10u) & 1023u), float((h2 >> 20u) & 1023u)) / 1023.0;
				vec2 d = g - cp;
				float r = length(d);
				float rr = ph * 1.1;
				float x = (r - rr) * 9.0;
				float amp = (1.0 - ph) * (1.0 - ph) * exp(-x * x * 0.35);
				sl += d / max(r, 1e-3) * (-sin(x * 2.4)) * amp * 0.9;
			}
		}
	}
	return sl;
}
#endif

void fragment() {
	// Верх воды смотрит на камеру? У густой полосы прибоя обход граней зависит от того, в какую сторону вдоль берега
	// идут срезы линии: на половине берегов полоса была изнанкой - без рисунка пены и без таяния к кромке (вода
	// кончалась резкой чертой; найдено 01.01). Поэтому там - по самой поверхности
#ifdef WATER_SURF_STRIP
	vec3 fg_n = cross(dFdx(v_world), dFdy(v_world));
	bool front_f = dot(fg_n * (fg_n.y < 0.0 ? -1.0 : 1.0), CAMERA_POSITION_WORLD - v_world) > 0.0;
#else
	bool front_f = FRONT_FACING;
#endif
	v_foam_l = 0.0;
	v_thin_l = 0.0;
	vec2 p = v_p;
	// WT9: рисунки пены и шума - в мировых координатах (плавающее начало; сдвиг по модулю 8192 м, см. pat_off)
	vec2 pq = p + pat_off;
	float env = envelope(p);
	float fp = max(length(fwidth(p)) * water_aa, 0.01);
	// Нормаль и якобиан по всем волнам (GPU Gems 1, гл. 1)
	float dist = length(v_world - CAMERA_POSITION_WORLD);
	vec2 sl = vec2(0.0);
	float fold_sum = 0.0;
	float foam_mem = 0.0;
	float fine_mem = 0.0;    // W19: пена и сжатие мелкого каскада (23 м, 9 см на тексель) - рисунок пены
	float fine_fold = 0.0;
	float fine_w = 0.0;
	vec2 wd = normalize(wind_dir);
	float t = ocean_time;
#ifdef WATER_INLAND
	// WT3-WT5: каскады FFT моря с весами водоёма, перенос течением (река: рябь плывёт с водой); без FFT - карты нормалей
	env = 1.0;
	float fk_in = 0.0;
	vec2 fa_in = vec2(0.0);
	vec2 fb_in = vec2(0.0);
	if (dot(v_flow, v_flow) > 1e-6) {
		vec4 f4 = flow_phases(v_flow, t, fk_in);
		fa_in = f4.xy;
		fb_in = f4.zw;
	}
	if (inland_fft) {
		for (int c = 0; c < 3; c++) {
			float wc = inland_casc[c];
			if (wc <= 0.001) {
				continue;
			}
			vec4 d = inland_deriv(p, c, fa_in, fb_in, fk_in);
			float fade = c == 2 ? exp(-dist / 400.0) : 1.0;
			sl += d.xy * fade * wc;
			fold_sum += max(1.0 - d.z, 0.0) * fade * wc * (c == 2 ? 0.25 : 1.0);
			if (c == 2) {
				fine_mem = d.w * wc;
				fine_fold = max(1.0 - d.z, 0.0) * wc;
				fine_w = fade;
			} else {
				foam_mem = max(foam_mem, d.w * wc);
			}
		}
	}
#else
	for (int c = 0; c < 3; c++) {
		vec3 uvw = vec3(fft_dom(p, c) / tile[c], float(c));     // W27.4
		vec4 d = texture(deriv_tex, uvw);
		// W17: вблизи (тексель FFT крупнее ~2 пикселей) - бикубически
		float mag = fp / (tile[c] / 256.0);
		if (mag < 0.5) {
			d = mix(tex_bicubic(deriv_tex, uvw), d, smoothstep(0.25, 0.5, mag));
		}
		d.xy = fft_back(d.xy, c);
		// SB2: доля каскада по месту (обмеление, предел по глубине, передача длинных волн прибою) - своя у каждого
		float fade = (c == 2 ? exp(-dist / 400.0) : 1.0) * v_cw[c];
		// W23: d.xy - уже наклон смещённой поверхности A^-T ∇h (assemble.glsl: сжатие гребня вдоль хода волны,
		// плавный предел у складки) - без изотропного 1/sqrt(J) W17 и «граней» W20 (бикубика/предел J давали швы)
		sl += d.xy * fade;
		fold_sum += max(1.0 - d.z, 0.0) * fade * (c == 2 ? 0.25 : 1.0);
		if (c == 2) {
			// W19: мелкий каскад не задаёт покрытие (оно - от крупных волн), а даёт рисунок: где он сжат и
			// где копит свою пену, там пена держится - рябь и полосы вместо крупных пятен
			fine_mem = d.w * v_cw[c];
			fine_fold = max(1.0 - d.z, 0.0) * v_cw[c];
			fine_w = fade * (1.0 - smoothstep(0.6, 2.0, mag));    // пока тексель мелкого каскада различим
		} else {
			foam_mem = max(foam_mem, d.w * v_cw[c]);
		}
	}
#endif
	// W23: рябь (c3, 0.5 м - 4.5 см; WX5) - только нормали. Вблизи бикубически, как остальные каскады; вдали
	// мип усредняет её наклоны, а когда тексель ряби мельче пикселя - нормаль гаснет и её дисперсия уходит в
	// шероховатость (ниже, W3) - без мерцания. Кошачьи лапы: в слабый ветер рябь пятнами - крупный шум плывёт
	// по ветру со скоростью порывов (два слоя - пятна меняют форму), между пятнами - гладь.
	// W21: карта пены (до ряби: W21-2 «слики» Ленгмюра гасят рябь на линиях)
	// W27.5: карта пены - в координатах мира (FoamMap считает сжатие FFT в невозмущённой точке): пена следа, буруна,
	// колец лежит там, где она есть, а не сдвинута на смещение волны
	vec4 fmap = foam_map_on ? foam_map_at(v_world.xz) : vec4(0.0, 0.0, 1.0, 0.0);
	// W28: пузырьковая вода - свежая пена карты (бурун у тел, кольца всплесков); ниже - кильватер судна и ближняя сетка
	float aer = smoothstep(0.03, 0.5, fmap.y) * fmap.w;
	// W21-2: линии Ленгмюра - остаток карты выше равновесия (1): пена и плёнки согнаны в полосы по ветру
	float lang_line = smoothstep(1.25, 2.6, fmap.z) * fmap.w;
	float rip_m = 1.0;
	if (ripple_gust > 0.0) {
		// (ячейки шума ~0.1 текстуры: пятна ~25 м и ~11 м)
		float g1 = texture(foam_noise, pq / 240.0 - wd * t * (0.45 * wind_speed / 240.0)).r;
		float g2 = texture(foam_noise, mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * pq / 110.0 - wd * t * (0.3 * wind_speed / 110.0) + vec2(0.31, 0.77)).r;
		rip_m = mix(1.0, 0.08 + 1.75 * smoothstep(0.42, 0.72, g1 * 0.65 + g2 * 0.35), ripple_gust);
	}
	rip_m *= 1.0 - lang_vis.y * lang_line;
	float mag3 = fp / (tile.w / 256.0);
	float w3 = 1.0 - smoothstep(1.5, 8.0, mag3);     // в пикселе 2-8 текселей ряби (мип 1-3) - в шероховатость
#ifdef WATER_INLAND
	// река: течение бурлит - рябь сильнее по скорости; лужи и штиль - гладь
	rip_m *= inland_casc.w * (1.0 + inland_turb * clamp(v_inl.z, 0.0, 3.0));
	vec2 sl_rip;
	if (inland_fft) {
		vec4 d3 = inland_deriv(p, 3, fa_in, fb_in, fk_in);
		sl_rip = d3.xy * (w3 * rip_m);
	} else {
		sl_rip = inland_noise_slope(p, t, wd, fa_in, fb_in, fk_in) * rip_m;
	}
	sl += sl_rip;
#else
	vec3 uvr = vec3(p / tile.w, 3.0);
	vec4 d3 = texture(deriv_tex, uvr);
	if (mag3 < 0.5) {
		d3 = mix(tex_bicubic(deriv_tex, uvr), d3, smoothstep(0.25, 0.5, mag3));
	}
	vec2 sl_rip = d3.xy * (w3 * rip_m);
	sl += sl_rip;
#endif
	// поправка карты порогов от волн: + где мелкие волны сжаты и копят пену, - между ними (среднее ~0, чтобы
	// покрытие не менялось - меняется только рисунок)
	// (W22: слабее - гладкая добавка к карте порогов рисовала крупные круглые пятна вместо крошки)
	float wave_d = (fine_mem * 0.8 + fine_fold * 1.4 - 0.22) * foam_wave_k * 0.35;
	sl *= env;
#ifdef WATER_INLAND
	// T1: у берега волны FFT ниже - и их наклоны и сжатие (барашки FFT); прибой - карта пены (обрушение по глубине)
	sl *= v_shoal;
	fold_sum *= v_shoal;
#endif
	// (море: доли каскадов уже в v_cw - SB2)
	vec2 r_sl = vec2(0.0);
	float r_fold = 0.0;
	vec2 r_sl0 = vec2(0.0);
	float r_fold0 = 0.0;
#ifdef WATER_INLAND
	// WT5: рябь дождя (кольца от капель)
	if (rain > 0.001) {
		sl += rain_ripples(p, t, rain) * clamp(1.0 - dist / 60.0, 0.0, 1.0);
	}
#else
	rogue_disp_k(p, ocean_time, v_curl_k, r_sl, r_fold);
	// W13: сжатие пакета без языка - для пены (перехлёст языка - не «сжатие гребня»: иначе весь язык - белая стена)
	rogue_disp_k(p, ocean_time, 0.0, r_sl0, r_fold0);
	sl += r_sl;
#endif
	float near_foam = 0.0;
	if (near_params.w > 0.5) {
		vec2 nu = (p - near_params.xy) / near_params.z;
		if (all(greaterThan(nu, vec2(0.0))) && all(lessThan(nu, vec2(1.0)))) {
			float du = 1.0 / float(textureSize(near_tex, 0).x);    // W21-2: размер сетки по качеству (было 256)
			float cell = near_params.z * du;
			float ew = near_edge(nu);
			float hx = texture(near_tex, nu + vec2(du, 0.0)).r - texture(near_tex, nu - vec2(du, 0.0)).r;
			float hz = texture(near_tex, nu + vec2(0.0, du)).r - texture(near_tex, nu - vec2(0.0, du)).r;
			sl += vec2(hx, hz) / (2.0 * cell) * ew;
			near_foam = texture(near_tex, nu).g * ew;
		}
	}
	// W21-2: наклоны волновых частиц и дальних событий
	if (wp_on) {
		sl += wp_field(p).yz;
	}
#ifndef WATER_INLAND
	sl += far_events(p, ocean_time).yz;
#endif
	// этап 2 обрушения: прибой - наклоны (разности на 0.25 м) и пена
	vec4 sf = vec4(0.0);
	float run_d = 1e3;        // м: слой наката здесь (на суше выше 0.3 м - только он)
	float s_far = 1.0;        // SB1: вес пены моря в полосе прибоя (по h / d_b)
	if (surf_on) {
		float s_lh = land_local_depth(p);
		s_far = surf_far_w(s_lh);
		// SB4.1: мелкое прибоя (бугры, рваность фронта) - не мельче пикселя (вдали мерцало)
		vec2 s_fb = vec2(0.0, 0.5 * length(fwidth(p)) * water_aa);
		sf = surf_eval_b2(p, ocean_time, s_fb);
		vec4 sw_f = surf_swash(p, ocean_time, -s_lh);
		sf.y = max(sf.y, sw_f.y);     // кромка наката - пена
		run_d = sw_f.x + max(s_lh + 0.3, 0.0);
		float hx = surf_eval_b2(p + vec2(0.25, 0.0), ocean_time, s_fb).x;
		float hz = surf_eval_b2(p + vec2(0.0, 0.25), ocean_time, s_fb).x;
		sl += vec2(hx - sf.x, hz - sf.x) / 0.25;
	}
	float jac = 1.0 - fold_sum * env - max(r_fold0, 0.0);
	vec3 N = normalize(vec3(-sl.x, 1.0, -sl.y));
	// W13: язык волны-убийцы перехлёстывает склон - под ним нормаль вниз (наклоны этого не знают)
#ifndef WATER_INLAND
	N = normalize(N + rogue_curl_normal_fix(r_sl, r_fold));
#endif

	// Пена: барашки на гребнях (сжатие поверхности), кружево вокруг них, прожилки вдоль ветра
	float crest = clamp(v_height / max(amp_sum * 0.45, 0.1) * 0.5 + 0.5, 0.0, 1.0);
	float fold = 1.0 - jac;
	float pat = texture(foam_noise, pq / 9.0 + wd * t * 0.05).r;
	float pat2 = texture(foam_noise, pq / 31.0 - wd * t * 0.02).r;
	float thr = 1.0 - whitecap_j;         // W17: тот же порог сжатия, что копит пену в FFT (whitecap)
	float cap = smoothstep(thr, thr + 0.3, fold);
	// W5: гребень обрушивается не по всей длине - пятнами (крупный шум, дрейфует с ветром); в сильный шторм
	// пятна сливаются. Без этого пена шла непрерывными линиями по гребням и дорисовывала «рёбра» рельефа.
	float brk = smoothstep(0.38, 0.62, texture(foam_noise, pq / 70.0 + wd * t * 0.012).r * 0.75 + pat2 * 0.45);
	vec2 q = vec2(dot(pq, wd), dot(pq, vec2(-wd.y, wd.x)));
	float streak_n = texture(foam_noise, vec2(q.x / 140.0, q.y / 9.0) + vec2(t * 0.004, 0.0)).r;
	float streak_b = texture(foam_noise, pq / 57.0 + vec2(0.3, 0.7)).r;
	// W11: покрытие (доля площади) - отдельно свежей пены (барашек сейчас) и старой (шлейф, кружево, прожилки);
	// рисунок - из текстуры порогов в невозмущённых координатах p: пена растягивается на склоне, сжимается на гребне
	// и уходит с водой. Старая тает с краёв ячеек к прожилкам, потом сеть рвётся.
	// SB1: в полосе прибоя барашков FFT нет (гребни FFT ложились поперёк валов прибоя) - белое там от волн прибоя
	float cov_fresh = cap * mix(brk, 1.0, storm * storm * 0.6) * s_far;
	float cov_lace = smoothstep(thr - 0.25, thr, fold) * storm * 0.45 * mix(brk, 1.0, storm) * s_far;
	float cov_mem = smoothstep(0.05, 0.85, foam_mem);
	float cov_streak = smoothstep(0.5, 0.85, streak_n) * smoothstep(0.3, 0.6, streak_b) * storm * storm;
	// W21: в окнах карты пены старая пена - из неё (мир, без повторов плитки); свежая карты (бурун, кольца) - как
	// барашек; прожилки по ветру - только рисунок на пене карты, а не ковёр по всему морю. Дальше окон - как было.
	cov_mem = mix(cov_mem, smoothstep(0.05, 0.85, fmap.x), fmap.w);
	cov_fresh = max(cov_fresh, smoothstep(0.08, 0.6, fmap.y) * fmap.w);
#ifdef WATER_INLAND
	// WT4: пена водоёма - с вершин (перекаты реки: число Фруда, крутой уклон): свежая и шлейф
	cov_fresh = max(cov_fresh, v_inl.y * 0.85);
	cov_mem = max(cov_mem, v_inl.y);
	aer = max(aer, v_inl.y * 0.8);
#else
	cov_fresh = max(cov_fresh, rogue_curl_foam(p, ocean_time) * v_curl_k);     // W13: пена языка (ныряющий гребень)
	cov_fresh = max(cov_fresh, rogue_spill_foam(p, ocean_time));     // обливное обрушение волны-убийцы
#endif
	sf.y *= surf_fresh_dbg;                 // отладка (1)
	cov_fresh = max(cov_fresh, sf.y);       // прибой: вал бора, барашек обливного гребня, всплеск струи
	cov_mem = max(cov_mem, sf.z);           // прибой: след бора
	aer = max(aer, sf.y);
	// W21-2: в окнах карты прожилки по ветру - не шум по всему морю, а полосы Ленгмюра (линии остатка) + рисунок
	// на пене карты
	cov_streak = mix(cov_streak, max(cov_streak * smoothstep(0.05, 0.6, fmap.x) * 0.6, lang_line * lang_vis.x), fmap.w);
	// SB1: на фронте подходящей волны прибоя (до выброса струи) старой пены нет - поверхность растягивается и
	// обновляется (идея ShoreBreak brkSweFoamKeep); иначе старая пена «едет» по стенке и тянется полосами
	float sf_keep = 1.0 - 0.9 * sf.w;
	cov_mem *= sf_keep;
	cov_streak *= sf_keep;
	cov_lace *= sf_keep;
	// W18 + W21-2: полосы нижнего предела по Бофорту в окнах карты - по линиям Ленгмюра (среднее то же ~0.5)
	float streak_pat = mix(streak_n, clamp(fmap.z * 0.5, 0.0, 1.0), fmap.w * step(0.001, lang_vis.x));
	float foam;
	float foam_b = 1.0;      // яркость пены (пузыри, старая - тоньше)
	float foam_d = 0.0;      // W30.4: толщина слоя пены, м
	vec2 foam_g = vec2(0.0);  // W27.1: наклон рельефа свежей пены, 1/м
	float bubbles = 0.0;      // W27.2: пузыри под пеной
	if (foam_tex_ready) {
		vec2 drift = wd * t * 0.25;                                    // пена дрейфует по ветру ~0.25 м/с
		vec4 ff = texture(foam_tex, pq / 17.0 + vec2(0.37, 0.11));      // свежая: кучки, гроздья, крупинки 2-8 см
		// W22: второй масштаб свежей (повёрнут, 6.3 м) - мелкая крошка поверх и без повторов плитки 17 м
		float ff2 = texture(foam_tex, mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * pq / 6.3 + vec2(0.71, 0.29)).r;
		// старая: сеть прожилок; W22: в шторм вытянута по ветру (полосы, W18)
		vec2 pd = pq - drift;
		vec2 qd = vec2(dot(pd, wd), dot(pd, vec2(-wd.y, wd.x)));
		vec2 uo = vec2(qd.x / (1.0 + 1.2 * storm * storm), qd.y) / 29.0;
		vec4 fo = texture(foam_tex, uo);
		float fs = texture(foam_tex, vec2(q.x / 90.0, q.y / 21.0) - vec2(t * 0.003, 0.0)).g;   // прожилки по ветру
		float far_f = smoothstep(17.0 / 300.0, 17.0 / 60.0, fp);
		float far_o = smoothstep(29.0 / 300.0, 29.0 / 60.0, fp);
		float far_f2 = smoothstep(6.3 / 300.0, 6.3 / 60.0, fp);
		float h_f = mix(uni2(ff.r, ff2, 0.68), ff.r, far_f2);
		// W22: вблизи (тексель второго масштаба крупнее пикселя) - третий масштаб 1.9 м: крошка до миллиметров,
		// а не гладкие изолинии увеличенной текстуры (резкий «векторный» край пятен)
		float near3 = 1.0 - smoothstep(1.9 / 1000.0, 1.9 / 300.0, fp);
		if (near3 > 0.0) {
			float ff3 = texture(foam_tex, mat2(vec2(0.6, -0.8), vec2(0.8, 0.6)) * pq / 1.9 + vec2(0.13, 0.57)).r;
			h_f = mix(h_f, uni2(h_f, ff3, 0.72), near3);
		}
		h_f = clamp(h_f + wave_d * fine_w, 0.0, 1.0);   // W19: рисунок свежей пены - от волн вблизи
		// W30.2: с атласом Ванга - рисунок по стадиям: свежая плотная - шапка, реже - стенки пузырей; старая - кружево,
		// с возрастом и в шторм - полосы по ветру; хлопья - своя стадия; без повторов (плитки по хешу углов)
		vec2 qw = vec2(0.0);
		vec2 qb = vec2(0.0);      // W27.3: вторая фаза переноса рисунка течением
		float fk = 0.0;           // её вес (0 - без течения, одна выборка)
		vec2 pwa = pq - drift;
		vec2 pwb = pwa;
		float lod_w = 0.0;
		float wang_near = 0.0;    // рельеф и крошка мелких волн - только вблизи (тексель атласа крупнее пикселя)
		float th_w = 0.0;
		float st_f = 0.0;
		vec4 wf = vec4(0.0);
		float body_w = 0.5;
		float bright_f = 1.0;
		vec2 wperp = vec2(-wd.y, wd.x);
		if (foam_wang_on) {
			// W27.3: рисунок плывёт с течением карты пены (след, Ленгмюр, вода у тел) сверх однородного дрейфа - две фазы
			vec2 fu = foam_map_on ? foam_flow_at(p) : vec2(0.0);
#ifdef WATER_INLAND
			fu = v_flow;      // WT4: пена реки плывёт с течением
#endif
			if (dot(fu, fu) > 1e-4) {
				vec4 fo4 = flow_phases(fu, t, fk);
				pwa -= fo4.xy;
				pwb -= fo4.zw;
			}
			vec2 pw = pwa;
			qw = vec2(dot(pwa, wd), dot(pwa, wperp)) / foam_wang_p.x;
			qb = vec2(dot(pwb, wd), dot(pwb, wperp)) / foam_wang_p.x;
			// правка 31.10 (пена «першит»): атлас читается чуть размыто (+0.5 мипа), рисунок уходит в покрытие раньше -
			// ячейка мельче ~2 пикселей уже не рисуется (иначе мерцает зерном)
			float lod_raw = log2(max(fp / foam_wang_p.x * foam_wang_p.y, 1e-4));
			lod_w = clamp(lod_raw + 0.5, 0.0, 3.0);
			far_f = smoothstep(0.8, 2.3, lod_raw);
			wang_near = 1.0 - smoothstep(-0.5, 1.0, lod_raw);
			st_f = 1.0 - smoothstep(0.25, 0.9, cov_fresh);
			wf = wang_stage2(qw, qb, fk, st_f, lod_w);
			body_w = mix(foam_body(pwa), foam_body(pwb), fk);
			th_w = wf.a;
		}
		float a_f;
		if (foam_wang_on) {
			vec2 lf = foam_layers(wf, wang_shade(st_f), clamp(cov_fresh * 1.15 * foam_amount * foam_water.x, 0.0, 1.0), body_w, far_f);
			a_f = lf.x;
			bright_f = lf.y;
		} else {
			a_f = foam_den(h_f, clamp(cov_fresh * 1.15 * foam_amount * foam_water.x, 0.0, 1.0), far_f, 0.04, 0.12 * foam_water.y);
		}
		// W27.1 (Crest _FOAM3DLIGHTING): пена - не плоская краска, а рельеф: наклон рисунка свежей пены двумя доп.
		// выборками (шаг - тексель), свет по нему (комки и кружево с тенью и бликом); вдали (рисунок мельче пикселя) - нет
		if (foam_wang_on) {
			// W30: рельеф - микрорельеф и купола пузырей (A, B атласа), наклон - в осях ветра, обратно в мир
			float fe = 1.0 / foam_wang_p.y;
			float h0 = wf.a + wf.b;
			vec4 tu = wang_stage2(qw + vec2(fe, 0.0), qb + vec2(fe, 0.0), fk, st_f, lod_w);
			vec4 tv = wang_stage2(qw + vec2(0.0, fe), qb + vec2(0.0, fe), fk, st_f, lod_w);
			vec2 gq = vec2(tu.a + tu.b - h0, tv.a + tv.b - h0) * (0.012 / FOAM_BUMP) / (fe * foam_wang_p.x);
			foam_g = (wd * gq.x + wperp * gq.y) * wang_near;
			float gl = length(foam_g);
			foam_g *= gl > FOAM_G_MAX ? FOAM_G_MAX / gl : 1.0;
		} else {
			float fe = 1.0 / float(textureSize(foam_tex, 0).x);
			vec2 uf = pq / 17.0 + vec2(0.37, 0.11);
			float gx = texture(foam_tex, uf + vec2(fe, 0.0)).r - ff.r;
			float gz = texture(foam_tex, uf + vec2(0.0, fe)).r - ff.r;
			foam_g = vec2(gx, gz) / (fe * 17.0) * (1.0 - far_f);
			float gl = length(foam_g);
			foam_g *= gl > FOAM_G_MAX ? FOAM_G_MAX / gl : 1.0;
		}
		// W27.2 (Crest BubbleFoamTexture): под свежей пеной - пузыри: размытая копия рисунка глубже (параллакс вниз по
		// взгляду, BUBBLE_DEPTH м), вода там светлее и бирюзовее (пузырьковая вода W28)
		{
			vec3 vw = normalize(CAMERA_POSITION_WORLD - v_world);
			vec2 par = -vw.xz / max(vw.y, 0.2) * BUBBLE_DEPTH;
			float hb = textureLod(foam_tex, (pq + par) / 17.0 + vec2(0.37, 0.11), 3.0).r;
			bubbles = smoothstep(0.0, 0.45, cov_fresh * foam_amount * 1.3 - (1.0 - hb) * 0.8);
		}
		// старая пена - тонкая плёнка: край размыт, плотность растёт с покрытием (свежий шлейф белее)
		// старая пена не лежит ровно: собирается в пятна и полосы (крупный масштаб), между ними - чистая вода
		float clump = smoothstep(0.3, 0.8, texture(foam_tex, (pq - drift) / 160.0 + vec2(0.21, 0.63)).a);
		float c_o = clamp((cov_mem * 0.8 * clump * 1.9 + cov_lace) * foam_amount, 0.0, 1.0);
		// W18: в 8+ баллов пена лежит полосами по ветру и пластами (не ниже доли по Бофорту); полосы - длинный шум
		// вдоль ветра (140 x 9 м), среднее ~1 - доля в среднем та, что в таблице
		c_o = max(c_o, clamp(foam_floor * mix(0.25, 1.75, streak_pat) * mix(0.7, 1.3, streak_b) * foam_amount, 0.0, 1.0));
		float st_o = 2.0;
		float h_o = fo.g;
		float h_k = fo.b;      // W24: хлопья (устойчивая пена с ПАВ): непрозрачные пятна с рваным краем + точки
		float near_o = 1.0 - smoothstep(7.3 / 1000.0, 7.3 / 300.0, fp);
		if (near_o > 0.0) {
			vec4 fo2 = texture(foam_tex, mat2(vec2(0.8, -0.6), vec2(0.6, 0.8)) * pd / 7.3 + vec2(0.41, 0.83));
			h_o = mix(h_o, uni2(h_o, fo2.g, 0.7), near_o);
			h_k = mix(h_k, uni2(h_k, fo2.b, 0.7), near_o);
		}
		if (foam_wang_on) {
			// старая: кружево, с возрастом (свежесть карты пены уходит) и в шторм - полосы по ветру; хлопья, прожилки
			// по ветру (линии Ленгмюра, ковёр W18) - плёнка
			st_o = mix(1.6, 2.0 + clamp(storm * 1.3, 0.0, 1.0), smoothstep(0.0, 0.6, 1.0 - fmap.y));
			far_o = far_f;
		} else {
			h_o = clamp(h_o + wave_d * fine_w * 0.8, 0.0, 1.0);
			h_k = clamp(h_k + wave_d * fine_w * 0.5, 0.0, 1.0);
		}
		// W22: без серой заливки - тонкость старой пены задаёт плотность по запасу над порогом (прожилки белые,
		// их края и бусины тоньше), а не общий множитель
		float a_o;
		float a_s;
		if (foam_wang_on) {
			// старая: пятна и дыры (стадии patchy -> streaks), хлопья, прожилки - плёнка; тело - своё (сдвиг)
			float body_o = mix(foam_body(pwa + vec2(53.0, 17.0)), foam_body(pwb + vec2(53.0, 17.0)), fk);
			a_o = foam_layers(wang_stage2(qw + vec2(0.37, 0.61), qb + vec2(0.37, 0.61), fk, st_o, lod_w), wang_shade(st_o), c_o, body_o, far_o).x;
			if (foam_water.z > 0.0) {
				a_o = mix(a_o, foam_layers(wang_tile2(qw + vec2(0.71, 0.13), qb + vec2(0.71, 0.13), fk, 4.0, lod_w), foam_shade[4], c_o, body_o, far_o).x, foam_water.z);
			}
			a_s = foam_layers(wang_tile2(qw * vec2(0.5, 1.0) + vec2(0.19, 0.83), qb * vec2(0.5, 1.0) + vec2(0.19, 0.83), fk, 5.0, lod_w), foam_shade[5],
					clamp(cov_streak * 0.7 * foam_amount, 0.0, 1.0), body_w, far_o).x * 0.85;
		} else {
			a_o = foam_den(h_o, c_o, far_o, 0.05, 0.3 * foam_water.y) * mix(0.8, 1.0, fo.a);
			// W24: хлопья - резкий край (узкий переход плотности), сразу плотные; кружево и хлопья - одна доля площади
			if (foam_water.z > 0.0) {
				a_o = mix(a_o, foam_den(h_k, c_o, far_o, 0.02, 0.05), foam_water.z);
			}
			a_s = foam_den(fs, clamp(cov_streak * 0.7 * foam_amount, 0.0, 1.0), far_o, 0.05, 0.3) * 0.85;
		}
		foam = 1.0 - (1.0 - a_f) * (1.0 - a_o * foam_water.w) * (1.0 - a_s * 0.85);
		// яркость: свежая - плотная, с пузырями; старая - тонкий слой, сквозь него вода
		float bub = mix(mix(0.82, 1.06, ff.b), 1.0, far_f);    // W24: B - карта хлопьев (крапчатая) - та же роль
		foam_b = mix(0.8, bub, a_f / max(foam, 1e-3));
		foam_b *= mix(0.82, 1.0, smoothstep(0.2, 0.8, a_f));     // W27.1: тонкая пена между комками - в тени
		if (foam_wang_on) {
			// W30: толстая (тело + микрорельеф) - белее, тонкая сквозит; кромки и купола пузырей - светлее
			float share = a_f / max(foam, 1e-3);
			foam_b *= mix(0.86, 1.06, clamp(body_w * 0.6 + th_w * 0.4, 0.0, 1.0) * share) * mix(1.0, bright_f, share);
			// W30.3: вблизи - отдельные пузыри мельче атласа: купола (нормаль), светлая кромка-мениск, сквозящая
			// середина, тень от соседа со стороны солнца; тонкий параллакс (пузыри стоят над пеной ~1 см). На краю
			// пятна пузыри - то, что видно (россыпь у края); вдали слой выключен до мерцания
			float fpr = length(fwidth(p)) * water_aa;
			float k1 = bubble_vis(fpr, BUB_CELL.x);
			if (k1 > 0.0 && foam > 0.02) {
				float k2 = bubble_vis(fpr, BUB_CELL.y);
				vec3 vw = normalize(CAMERA_POSITION_WORLD - v_world);
				vec2 pxl = vw.xz / max(vw.y, 0.25) * 0.006;
				float dens = mix(0.3, 0.8, share) * smoothstep(0.02, 0.3, foam);
				vec3 Lb = normalize(sun_dir);
				float b_sh;
				vec4 b = bubbles_at(pwa - pxl, dens, t, fpr, k1, k2, Lb, b_sh);
				if (fk > 0.002) {
					// W27.3: вторая фаза переноса
					float b_sh2;
					vec4 bb = bubbles_at(pwb - pxl, dens, t, fpr, k1, k2, Lb, b_sh2);
					b = mix(b, bb, fk);
					b_sh = mix(b_sh, b_sh2, fk);
				}
				float bin = b.x;
				float self_sh = 1.0 - 0.3 * b_sh * (1.0 - bin * (1.0 - b.y));
				float fringe_b = smoothstep(0.02, 0.2, foam) * (1.0 - smoothstep(0.45, 0.85, foam));
				foam = max(foam, bin * mix(0.5, 0.92, b.y) * fringe_b);
				foam *= 1.0 - 0.18 * bin * (1.0 - b.y) * (1.0 - fringe_b);   // середина плёнки сквозит
				foam_b *= mix(1.0, mix(0.92, 1.12, b.y), bin) * self_sh;
				foam_g += b.zw * bin * (0.35 / FOAM_BUMP);
				float gl = length(foam_g);
				foam_g *= gl > FOAM_G_MAX ? FOAM_G_MAX / gl : 1.0;
			}
		}
		// W30.4: толщина слоя: свежая шапка - до 6-8 см (толще, где тело пены), кружево и хлопья - миллиметры,
		// прожилки - плёнка; отсюда непрозрачность (тонкая сквозит водой) и свет на просвет (в fragment ниже, в light())
		{
			float d_f = mix(0.006, 0.06, clamp(cov_fresh, 0.0, 1.0)) * mix(0.6, 1.4, clamp(body_w, 0.0, 1.0));
			float d_o = mix(0.0015, 0.006, clamp(c_o, 0.0, 1.0)) * mix(1.0, 2.0, foam_water.z);
			float wsum = a_f + a_o * foam_water.w + a_s * 0.85;
			foam_d = wsum > 1e-4 ? (a_f * d_f + a_o * foam_water.w * d_o + a_s * 0.85 * 0.0015) / wsum : 0.0;
			foam *= foam_opacity(foam_d);
			// под кружевом - облако пузырей (остаток обрушения уходит медленнее пены): светлая муть по рисунку старой
			// пены, глубже (параллакс вниз по взгляду ~0.2 м) и размыто
			vec3 vw2 = normalize(CAMERA_POSITION_WORLD - v_world);
			vec2 par2 = -vw2.xz / max(vw2.y, 0.2) * 0.2;
			float murk = c_o * smoothstep(0.3, 0.75, foam_body(mix(pwa, pwb, fk) + par2 + vec2(53.0, 17.0)));
			aer = max(aer, murk * 0.45 * smoothstep(0.0, 0.3, 1.0 - fmap.y * fmap.w));
		}
	} else {
		foam_d = 0.03;
		float whitecap = cov_fresh * foam_water.x * mix(1.0, smoothstep(0.15, 0.55, pat * 0.6 + pat2 * 0.6), 0.6);
		float streak_m = texture(foam_noise, vec2(q.x / 40.0, q.y / 2.2)).r;
		float lace = smoothstep(0.55, 0.75, pat2 + pat * 0.4) * cov_lace;
		float mem = cov_mem * mix(0.55, 1.0, smoothstep(0.2, 0.6, pat2 + pat * 0.3));
		foam = clamp(whitecap * 1.1 + mem * 0.9 + cov_streak * smoothstep(0.3, 0.75, streak_m) * 0.6 + lace * 0.6, 0.0, 1.0);
		foam = clamp(foam * foam_amount, 0.0, 1.0);
	}

	// обрушение гребня волны-убийцы: белая стена на сжатой стороне гребня
	// пена по сжатию пакета без обрушения - узкая кромка у самой вершины; осыпь по фронту - rogue_spill_foam
#ifndef WATER_INLAND
	float r_break = max(smoothstep(0.3, 0.45, r_fold0) * 0.6, rogue_spill_foam(p, ocean_time)) * mix(0.75, 1.0, pat);
	foam = max(foam, r_break);
#endif

#ifdef WATER_SHIP
	// Корабль: сухой объём надстройки, пена у борта и кильватер
	if (ship_enabled) {
		vec3 lp = (ship_inv * vec4(v_world, 1.0)).xyz;
		if (all(greaterThan(lp, dry_min)) && all(lessThan(lp, dry_max))) {
			discard;
		}
		if (all(greaterThan(lp, dry2_min)) && all(lessThan(lp, dry2_max))) {
			discard;
		}
		if (all(greaterThan(lp, dry3_min)) && all(lessThan(lp, dry3_max))) {
			discard;
		}
		// судно вытесняет воду: внутри обвода корпуса поверхности моря нет
		if (hl_inside(lp + ship_skin * vec3(-sign(lp.x), 1.0, -sign(lp.z)), hull_mask_above)) {
			discard;
		}
		// расстояние до ватерлинии по обводам (не коробкой: у носа и кормы корпус сужается)
		float hd = max(abs(lp.x) - hl_half_beam(lp.z), abs(lp.z) - hull_half.y);
		float rim = (1.0 - smoothstep(0.0, 2.5 + 3.0 * storm, hd)) * step(-1.0, hd);
		float spd = clamp(ship_speed / 6.0, 0.0, 1.5);
		float behind = lp.z - hull_half.y;
		float wake = 0.0;
		if (behind > 0.0) {
			float half_w = 4.0 + behind * 0.12;
			wake = (1.0 - smoothstep(half_w * 0.6, half_w, abs(lp.x))) * exp(-behind / 120.0) * spd;
			wake *= 1.0 - fmap.w;     // W21: в окнах карты кильватер настоящий (пена из ближней сетки, остаётся на месте)
		}
		float ship_cov = clamp(rim * (0.5 + spd * 0.6) + wake * 0.8, 0.0, 1.0);
		aer = max(aer, clamp(rim * spd + wake, 0.0, 1.0));     // W28: взбитая винтом и корпусом вода
		if (foam_tex_ready) {
			float hs = texture(foam_tex, (pq - wd * t * 0.25) / 13.0).r;
			foam = max(foam, foam_thr(hs, ship_cov, smoothstep(13.0 / 300.0, 13.0 / 60.0, fp), 0.1));
		} else {
			float hn = texture(foam_noise, pq / 4.0 + t * 0.15).r;
			foam = max(foam, ship_cov * smoothstep(0.25, 0.65, hn));
		}
	}
#endif
	aer = max(aer, clamp(near_foam * 1.2, 0.0, 1.0));     // W28: (без карты пены - пена ближней сетки)
	aer = max(aer, bubbles * 0.75);                        // W27.2: пузыри под свежей пеной
	near_foam *= 1.0 - fmap.w;        // W21: пена ближней сетки уже в карте (покрытие + свежесть)
	if (foam_tex_ready) {
		foam = max(foam, foam_thr(texture(foam_tex, pq / 11.0 + vec2(0.5)).r, clamp(near_foam * 1.2, 0.0, 1.0),
			smoothstep(11.0 / 300.0, 11.0 / 60.0, fp), 0.1));
	} else {
		foam = max(foam, near_foam * smoothstep(0.2, 0.6, texture(foam_noise, pq / 5.0 + t * 0.1).r + near_foam * 0.3));
	}
#ifdef WATER_CLEAR
	// W17: пена у предметов - где за водой близко лежит геометрия (борт, контейнер, обломок у поверхности):
	// по разнице глубины кадра и воды; тонкая полоса, шире в шторм
	if (front_f && foam_tex_ready) {
		float dc = texture(depth_tex, SCREEN_UV).r;
		if (dc > 0.0) {
			vec4 vc = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, dc, 1.0);
			float gap = -vc.z / vc.w + VERTEX.z;      // м по глубине взгляда от воды до предмета за ней
			float band = 0.5 + storm * 0.9;
			float cc = (1.0 - smoothstep(0.0, band, gap)) * step(0.0, gap) * (1.0 - smoothstep(60.0, 160.0, dist));
#ifdef WATER_INLAND
			// WT3: у берега водоёма - не прибойная пена: у реки - тонкая полоса сора по течению, у озера и луж - нет
			cc *= inland_mode == 1 ? 0.35 * clamp(v_inl.z, 0.0, 1.0) : 0.0;
#endif
			if (cc > 0.0) {
				float hc = texture(foam_tex, (pq - wd * t * 0.25) / 7.0 + vec2(0.13, 0.71)).r;
				foam = max(foam, foam_thr(hc, clamp(cc * 0.9 * foam_amount, 0.0, 1.0), smoothstep(7.0 / 300.0, 7.0 / 60.0, fp), 0.1));
			}
		}
	}
#endif

	// Цвет толщи: впадины - тёмно-синие, гребни светлее (рассеяние на просвет, сильнее против солнца)
	vec3 V = normalize(CAMERA_POSITION_WORLD - v_world);
	vec3 L = normalize(sun_dir);
	float back = pow(clamp(dot(-V, L), 0.0, 1.0), 3.0);
	float thin = clamp(1.0 - N.y, 0.0, 1.0);
	// W4 (как Sea of Thieves): маска гребня - не только высота, но и сжатие поверхности (гребень острее и тоньше,
	// свет проходит короче - светится на просвет). У FFT горизонтальное смещение максимально на склонах, сжатие -
	// на гребнях, поэтому берём сжатие (1 - якобиан) по полным производным пикселя.
	float c2 = clamp(0.5 * smoothstep(0.5, 1.0, crest) + smoothstep(0.08, 0.6, fold), 0.0, 1.0);
	// W11: просвет против солнца (как Atlas, GDC 2019): сильнее, когда камера смотрит на солнце сквозь гребень,
	// гребень выше среднего уровня и склон отвёрнут от солнца (свет входит с той стороны, выходит к нам)
	float away = pow(clamp(0.5 - 0.5 * dot(L, N), 0.0, 1.0), 3.0);
	float hmask = clamp(v_height / max(amp_sum * 0.45, 0.1), 0.0, 1.0);
	float sss = c2 * (0.35 + thin) * 0.4 + back * (hmask * 1.2 + c2) * (0.3 + away * 4.0);
	// W28: свечение гребня - свет на просвет через толщину гребня по составу воды (не постоянный цвет): у кромки
	// тонко (в танинах - янтарь, в иле - светлая охра), ниже толще (темнее, к цвету толщи); пузырьковая вода
	// кильватера светлее и окрашена тем, что вода поглощает
	vec3 glow_t = w28_transmit(scatter_color, w28_thickness(c2, amp_sum, dot(N, V)));
#ifdef WATER_INLAND
	// 15.11: цветение стоячей лужи: зелёная толща, дно не видно
	float bloom_k = inland_mode == 2 ? clamp(v_pq.x, 0.0, 1.0) : 0.0;
	glow_t = mix(glow_t, vec3(0.05, 0.2, 0.035), bloom_k);
#else
	const float bloom_k = 0.0;
#endif
	vec3 water = mix(deep_color, glow_t * 0.55, c2 * 0.6);
	water = mix(water, vec3(0.03, 0.11, 0.02), bloom_k);
	water = mix(water, w28_aerated(), clamp(aer, 0.0, 1.0) * W28_AER_K);
	// W5: цвет толщи - свет, рассеянный в воде, а не краска поверхности: почти весь - излучением от света,
	// вошедшего в воду (небо + солнце, без N·L граней), за вычетом отражённого по Френелю. Склоны больше не
	// темнеют как песок; рельеф читается отражением неба и бликами, как у настоящей воды.
	const float BODY_K = 0.85;
	float body_vis = 1.0;

	// E5b: отражение трассировкой - пиксель воды в кадре, где его считали (матрица того кадра), рябь сдвигает
	float rt_a = 0.0;
	vec3 rt_pm = vec3(0.0);
	bool rt_on = false;
#ifdef MARINER_ENGINE
	rt_on = rt_refl_on;
	if (rt_refl_on && front_f) {
		mat4 rm = mat4(texelFetch(rt_refl_mat, ivec2(0, 0), 0), texelFetch(rt_refl_mat, ivec2(1, 0), 0),
				texelFetch(rt_refl_mat, ivec2(2, 0), 0), texelFetch(rt_refl_mat, ivec2(3, 0), 0));
		vec4 rc = rm * vec4(v_world, 1.0);
		if (rc.w > 0.05) {
			vec2 ruv = rc.xy / rc.w * 0.5 + 0.5 + sl_rip * env * 0.06 / (1.0 + dist * 0.01);   // W23: рябь c3
			vec4 r = textureLod(rt_refl_tex, ruv, 0.0);
			vec2 re = smoothstep(vec2(0.0), vec2(0.015), ruv) * smoothstep(vec2(1.0), vec2(0.985), ruv);
			float k = re.x * re.y * (1.0 - foam);
			rt_a = clamp(r.a, 0.0, 1.0) * k;
			rt_pm = max(r.rgb, vec3(0.0)) * k;
		}
	}
#endif

	// W27.1: где пена - нормаль рельефа пены (высота комков FOAM_BUMP м)
	vec3 Nf = normalize(N + vec3(-foam_g.x, 0.0, -foam_g.y) * FOAM_BUMP * foam);
	vec3 Nv = (VIEW_MATRIX * vec4(Nf, 0.0)).xyz;
	NORMAL = normalize(Nv);
	EMISSION = vec3(0.0);
	// W30.4: свет внутри пены проходит длинный путь по водяным плёнкам - во впадинах, ядрах пузырей и в тонком слое
	// пена не серая, а чуть бирюзовая (цвет, который вода пропускает), толстая шапка - белая
	float cav = clamp((1.0 - foam_b) * 2.5 + (1.0 - foam_reflect(foam_d)) * 0.6, 0.0, 1.0);
	vec3 gt = glow_t / max(max(glow_t.r, max(glow_t.g, glow_t.b)), 1e-3);
	vec3 foam_tint = mix(vec3(1.0), gt, cav * 0.3);
	ALBEDO = mix(water * (1.0 - BODY_K), foam_color * foam_b * foam_tint, foam);
	float ssr_hit = 0.0;
	vec3 ssr_col = vec3(0.0);
	float thin_k = 1.0;      // SB1.1: тонкая вода (накат, урез): 0 - видно только дно, без отражения и пены
#ifdef WATER_CLEAR
	{
		float surf_z = -VERTEX.z;
		float ray_k = length(VERTEX) / max(surf_z, 1e-3);
		vec2 uv0 = SCREEN_UV;
		float d0 = texture(depth_tex, uv0).r;
		vec4 vb = INV_PROJECTION_MATRIX * vec4(uv0 * 2.0 - 1.0, d0, 1.0);
		float scene_z = -vb.z / vb.w;
		float L0 = max(scene_z - surf_z, 0.0) * ray_k;
		{
			// SB1.1 (видео 05.11: резкая серая кромка наката, пятна воды на траве): толщина по вертикали
			vec3 vw = normalize(v_world - CAMERA_POSITION_WORLD);
			float vdp = L0 * abs(vw.y);
			// SB1.4 (видео: накат исчезает, а не стекает): прозрачна только совсем тонкая вода (до 4 см) - плёнка
			// наката (10-50 см) видна и на откате
			// Берег (31.12): если накат рисует земля (terra_shore.gdshaderinc), край моря тает широко - под ним та же вода
			// плёнкой; пена у края остаётся: иначе кромка наката теряла её вместе с водой
			thin_k = d0 >= 0.99999 ? 1.0 : smoothstep(0.004, thin_depth, vdp);
			thin_k = max(thin_k, foam * smoothstep(0.004, max(0.04, 0.7 * thin_depth), vdp));
			// кромка наката - по слою в самой точке, а не по граням сетки: иначе вода кончалась ломаной линией
			// (кадр ПК 01.01, шторм); без земли, рисующей накат (thin_depth 0.04), - как было
			thin_k = min(thin_k, mix(1.0, smoothstep(0.0, thin_depth, run_d), step(0.05, thin_depth)));
		}
#ifdef WATER_INLAND
		// WT3: мягкий урез - по толщине воды под пикселем (путь взгляда до дна x синус угла к воде) и краю меша
		vec3 vdir_w = normalize(v_world - CAMERA_POSITION_WORLD);
		float v_dep = L0 * abs(vdir_w.y);
		ALPHA = smoothstep(0.0, inland_edge, v_dep) * smoothstep(0.0, 1.0, v_inl.a);
		// лужи (участок едет за камерой): гладь тает к краю участка, а не обрывается (дальше — только мокрая земля)
		if (inland_mode == 2) {
			ALPHA *= 1.0 - smoothstep(26.0, 38.0, length(v_world.xz - CAMERA_POSITION_WORLD.xz));
		}
#endif
		vec2 uvr = uv0 + normalize(Nv).xy * refraction_strength * clamp(L0 * 0.5, 0.0, 1.0) / (1.0 + surf_z * 0.01);
		// 31.12: за краем кадра брать нечего - прижать к краю (раньше там преломление выключалось: полоса внизу кадра)
		uvr = clamp(uvr, 0.5 / VIEWPORT_SIZE, 1.0 - 0.5 / VIEWPORT_SIZE);
		float dr = texture(depth_tex, uvr).r;
		vec4 vr = INV_PROJECTION_MATRIX * vec4(uvr * 2.0 - 1.0, dr, 1.0);
		float scene_zr = -vr.z / vr.w;
		if (scene_zr < surf_z || any(lessThan(uvr, vec2(0.0))) || any(greaterThan(uvr, vec2(1.0)))) {
			uvr = uv0;
			scene_zr = scene_z;
		}
		float L = min(max(scene_zr - surf_z, 0.0) * ray_k, 200.0);
#ifdef WATER_INLAND
		// свежий дождь поднял ил — мутная; со временем оседает; цветущая — зелёная и непрозрачная
		float turb_k = inland_mode == 2 ? turbidity * mix(1.0, 0.3, clamp(v_pq.y, 0.0, 1.0)) : turbidity;
		vec3 T = exp(-(absorption * turb_k + bloom_k * vec3(26.0, 9.0, 30.0)) * L);
#else
		vec3 T = exp(-absorption * turbidity * L);
#endif
		float tavg = (T.r + T.g + T.b) / 3.0;
		vec3 bottom = textureLod(screen_tex, uvr, 0.0).rgb;
		float NdV = clamp(dot(normalize(Nv), normalize(-VERTEX)), 0.0, 1.0);
		float F = 0.02 + 0.98 * pow(1.0 - NdV, 5.0);
		// что видно сквозь воду - излучением (освещено уже в кадре), цвет толщи гаснет там, где прозрачно
		ALBEDO *= mix(1.0, 1.0 - tavg, 1.0 - foam);
		body_vis = 1.0 - tavg;
		EMISSION += bottom * T * (1.0 - F) * (1.0 - foam);
		// отражения в экранном пространстве (SSR Godot воду с толщей не видит: она в прозрачном проходе, а с E4 - в
		// позднем непрозрачном, SSR Godot считается до него): луч по буферу
		// глубины, шаги гуще у воды, уточнение делением. Нашли - судно/контейнеры/надстройка отражаются по
		// Френелю, а отражение неба Godot (SPECULAR) там гасится; волна дробит отражение сама (нормаль пикселя).
		ssr_hit = 0.0;
		if (ssr_steps > 0 && foam < 0.9 && !rt_on) {      // с RT-отражениями свой SSR не нужен
			vec3 vdir = normalize(VERTEX);
			vec3 rv = reflect(vdir, normalize(Nv));
			// 31.12: луч ниже горизонта попадает в соседнюю волну и уходит от неё вверх; ДОПУЩЕНИЕ: вместо второго
			// отражения он просто зеркалится вверх. Иначе у гребня берег отражала полоска в один пиксель (пунктир)
			vec3 up_v = (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz;
			rv -= 2.0 * min(dot(rv, up_v), 0.0) * up_v;
			float fade_cam = 1.0 - smoothstep(-0.05, 0.25, rv.z);   // к камере - экран этого не видит
			if (fade_cam > 0.0) {
				// марш по экрану (равные шаги в пикселях, глубина - с поправкой перспективы): дальние высокие
				// предметы не проскакиваются, как при шагах в метрах
				float Lr = 3000.0;
				if (rv.z > 0.0) {
					Lr = min(Lr, (-0.2 - VERTEX.z) / rv.z);
				}
				vec3 P1 = VERTEX + rv * Lr;
				vec4 c0 = PROJECTION_MATRIX * vec4(VERTEX, 1.0);
				vec4 c1 = PROJECTION_MATRIX * vec4(P1, 1.0);
				float k0 = 1.0 / c0.w;
				float k1 = 1.0 / c1.w;
				vec2 s0 = c0.xy * k0;
				vec2 s1 = c1.xy * k1;
				// обрезать по краю экрана
				vec2 ds = s1 - s0;
				float tmax = 1.0;
				if (ds.x > 1e-6) tmax = min(tmax, (1.0 - s0.x) / ds.x);
				if (ds.x < -1e-6) tmax = min(tmax, (-1.0 - s0.x) / ds.x);
				if (ds.y > 1e-6) tmax = min(tmax, (1.0 - s0.y) / ds.y);
				if (ds.y < -1e-6) tmax = min(tmax, (-1.0 - s0.y) / ds.y);
				float z0k = VERTEX.z * k0;
				float z1k = P1.z * k1;
				float jit = ssr_jitter ? fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))) + ocean_time * 7.13) : 0.5;
				float t_prev = 0.0;
				bool front_prev = true;      // луч начинается на воде, перед сценой
				for (int i = 1; i <= 48; i++) {
					if (i > ssr_steps) {
						break;
					}
					float t = tmax * (float(i) - 1.0 + jit) / float(ssr_steps);
					vec2 sn = s0 + ds * t;
					float kk = mix(k0, k1, t);
					float rz = -mix(z0k, z1k, t) / kk;               // дальность луча по оси взгляда
					vec2 uq = sn * 0.5 + 0.5;
					float dq = textureLod(depth_tex, uq, 0.0).r;
					vec4 vq = INV_PROJECTION_MATRIX * vec4(sn, dq, 1.0);
					float sz = -vq.z / vq.w;
					// 31.12: попадание - переход луча «перед поверхностью -> за ней», а толщина проверяется после уточнения.
					// Раньше толщина (3 м или 8 %) сравнивалась на самом шаге: шаг длиной в десятки метров почти всегда
					// проскакивал её, и берег отражали одиночные пиксели - по волнам шли светлые точки
					bool behind = dq > 0.0 && rz > sz;
					if (behind && front_prev) {
						float lo = t_prev;
						float hi = t;
						for (int k = 0; k < 5; k++) {
							float tm = (lo + hi) * 0.5;
							vec2 sm = s0 + ds * tm;
							float rm = -mix(z0k, z1k, tm) / mix(k0, k1, tm);
							float dm = textureLod(depth_tex, sm * 0.5 + 0.5, 0.0).r;
							vec4 vm = INV_PROJECTION_MATRIX * vec4(sm, dm, 1.0);
							if (rm > -vm.z / vm.w) {
								hi = tm;
							} else {
								lo = tm;
							}
						}
						// на силуэте луч уходит ЗА предмет: разрыв глубины остаётся и после деления - это не попадание
						float rh = -mix(z0k, z1k, hi) / mix(k0, k1, hi);
						float rl = -mix(z0k, z1k, lo) / mix(k0, k1, lo);
						vec2 sh = s0 + ds * hi;
						vec4 vt = INV_PROJECTION_MATRIX * vec4(sh, textureLod(depth_tex, sh * 0.5 + 0.5, 0.0).r, 1.0);
						float zt = -vt.z / vt.w;
						if (rh - zt > max(3.0, zt * 0.08) + abs(rh - rl)) {
							front_prev = false;
							t_prev = t;
							continue;
						}
						vec2 uh = (s0 + ds * hi) * 0.5 + 0.5;
						vec2 edge = smoothstep(vec2(0.0), vec2(0.06), uh) * smoothstep(vec2(1.0), vec2(0.94), uh);
						// WT0 (Terra): дно под водой (рельеф у берега) тоже в буфере глубины - луч, ушедший вниз, «попадал» в
						// него и рисовал на гранях волн светлые штрихи; отражается только то, что над водой
						float dh = textureLod(depth_tex, uh, 0.0).r;
						vec4 vh = INV_PROJECTION_MATRIX * vec4(uh * 2.0 - 1.0, dh, 1.0);
						float hy = (INV_VIEW_MATRIX * vec4(vh.xyz / vh.w, 1.0)).y;
						float above = smoothstep(-0.3, 0.3, hy - (v_world.y - v_height));
						ssr_hit = edge.x * edge.y * fade_cam * above;
						ssr_col = textureLod(screen_tex, uh, 0.0).rgb;
						break;
					}
					front_prev = !behind;
					t_prev = t;
				}
			}
		}
	}
#endif
	// W3: наклоны мельче пикселя и дальше, чем видны нормали (мип производных усредняет, мелкий каскад и
	// рябь гаснут с дальностью), не пропадают, а становятся шероховатостью: дисперсия наклонов
	// моря по Коксу-Манку (mss = 0.003 + 0.00512 U), доля по каскадам; GGX alpha^2 += потерянная дисперсия.
	// Вдали дорожка солнца шире и ровнее, без искр и «ступеней» граней.
	// W23: доли каскадов - по их дисперсии наклонов (OceanFFT.slope_var); рябь (c3) - потерянная часть по мипу
	// (полоса ряби ~3.5 октавы: 2.2-24 текселя) и вся, когда её нормаль погашена (w3), × пятна кошачьих лап (rip_m²:
	// гладь между пятнами остаётся зеркальной и вдали)
	float mss = (0.003 + 0.00512 * wind_speed) * env;
	float lost = 0.0;
	float v_all = max(slope_var.x + slope_var.y + slope_var.z + slope_var.w, 1e-6);
	for (int c = 0; c < 3; c++) {
		float ftex = fp / (tile[c] / 256.0);                      // пиксель в текселях каскада
		float l = clamp(log2(max(ftex, 1.0)) / 7.0, 0.0, 1.0);
		if (c == 2) {
			l = max(l, 1.0 - exp(-dist / 400.0));                 // мелкий каскад гаснет в нормалях с дальностью
		}
		lost += slope_var[c] * l;
	}
	float l3 = clamp((log2(max(mag3, 1.0)) - 0.1) / 3.5, 0.0, 1.0);
	lost += slope_var.w * rip_m * rip_m * (1.0 - w3 * (1.0 - l3));
	lost /= v_all;
	float a0 = water_roughness * water_roughness;
	float rough_w = sqrt(sqrt(a0 * a0 + mss * clamp(lost, 0.0, 1.0)));
	ROUGHNESS = mix(rough_w, 0.85, foam);
	if (ssr_hit > 0.0) {
		// 31.12: отражение берега - с той же силой, что и отражение неба у Godot: Френель, усреднённый по шероховатости
		// (Karis 2014, «Physically Based Shading on Mobile», EnvBRDFApprox). С зеркальным Френелем (на скользящем
		// взгляде 1) берег горел точками на гребнях, где рядом небо отражалось в несколько раз слабее
		float nv_e = clamp(dot(normalize(NORMAL), normalize(-VERTEX)), 0.0, 1.0);
		vec4 re = rough_w * vec4(-1.0, -0.0275, -0.572, 0.022) + vec4(1.0, 0.0425, 1.04, -0.04);
		float a004 = min(re.x * re.x, exp2(-9.28 * nv_e)) * re.x + re.y;
		vec2 ab = vec2(-1.04, 1.04) * a004 + re.zw;
		EMISSION += ssr_col * (0.02 * ab.x + ab.y) * ssr_hit * (1.0 - foam);
	}
	// F0 воды 0.02 (показатель преломления 1.33), плёнки пены 0.04. 31.12: у Godot F0 = 0.16 * SPECULAR² (F0() в
	// scene_forward_lights_inc.glsl), а не 0.08 * SPECULAR: при прежних 0.25 выходило 0.01, а с ним вдвое меньше и
	// отражение на скользящем взгляде (f90 = 50 * F0) - море у горизонта было вдвое темнее положенного.
	// Гашение отражения неба - под корнем, чтобы F0 падал линейно; где отражено судно или берег - не небо
	v_f0 = mix(0.02, 0.04, foam) * (1.0 - ssr_hit);
	SPECULAR = sqrt(v_f0 / 0.16);
	if (rt_a > 0.0) {
		// E5b: где луч попал - отражение трассировкой по Френелю, отражение неба/SSR Godot погашено (блик солнца
		// в light() остаётся - v_f0 выше)
		float NdVr = clamp(dot(N, V), 0.0, 1.0);
		float Fr = 0.02 + 0.98 * pow(1.0 - NdVr, 5.0);
		EMISSION += rt_pm * Fr;
		SPECULAR *= sqrt(1.0 - rt_a);
	}
	METALLIC = 0.0;
#ifndef WATER_CLEAR
	// T1: мелководье у острова (непрозрачный вариант): дно просвечивает - песок через толщу h туда и обратно,
	// свет толщи - только за дном (LandModel.bottom_transmittance)
	if (land_rect.w > 1.5 && front_f) {
		float lhd = land_local_depth(p);
		if (lhd < 60.0) {
			vec3 Tb = exp(-2.0 * land_absorb * max(lhd, 0.0));
			float tb = (Tb.r + Tb.g + Tb.b) / 3.0;
			float NdVs = clamp(dot(N, V), 0.0, 1.0);
			float Fs = 0.02 + 0.98 * pow(1.0 - NdVs, 5.0);
			vec3 bl = land_bottom * (fx_amb_col + fx_sun_col * clamp(L.y, 0.0, 1.0) * 0.9);
			EMISSION += bl * Tb * (1.0 - Fs) * (1.0 - foam);
			body_vis *= 1.0 - tb;
			ALBEDO *= 1.0 - tb * (1.0 - foam);
		}
	}
#endif
	// просвет: свет солнца сквозь гребень - не гаснет, когда сама волна закрыла солнце от камеры (sss_color -
	// незатенённый свет); у гигантской волны гребень на просвет светится сине-зелёным
	{
		float NdVb = clamp(dot(N, V), 0.0, 1.0);
		float Fb = 0.02 + 0.98 * pow(1.0 - NdVb, 5.0);
		float sun_in = mix(clamp(L.y, 0.0, 1.0), clamp(dot(N, L), 0.0, 1.0), body_form);
		vec3 light_in = fx_amb_col * 1.2 + fx_sun_col * sun_in * 0.9;
		EMISSION += water * BODY_K * light_in * (1.0 - Fb) * body_vis * (1.0 - foam) * body_gain;
	}
	EMISSION += glow_t * (0.05 + c2 * 0.25) * sun_color * (1.0 - foam);
	EMISSION += glow_t * sss * 0.6 * sss_color * (1.0 - foam);
	// правка 31.10 (скриншот: пена на языках гребней тёмно-серая): пена - рассеивающая среда; на тонком гребне свет
	// проходит толщу и пену насквозь и светит её изнутри (цвет - то, что вода пропускает); у тонкого края ярче
	float thin_l = clamp(c2 * 1.2 + hmask * 0.3, 0.0, 1.0);
	// W30.4: на просвет тонкая пена пропускает больше (T = 1 - R), толстая шапка - меньше, но и её свет рассеян
	// по всему объёму - не гаснет
	float foam_tr = mix(0.55, 1.3, 1.0 - foam_reflect(foam_d));
	v_csh = terra_cloud_direct(v_world);      // CL3: тени облаков на воде (блик, свет пены)
	EMISSION += foam * foam_color * glow_t * sun_color * thin_l * (0.18 + 0.5 * back) * body_gain * foam_tr * v_csh;
	v_foam_l = foam;
	v_thin_l = thin_l;
	// Огни: блик по микрограням волн (GGX). Дальше от камеры - волны мельче пикселя: шероховатость растёт,
	// блик вытягивается в дорожку к наблюдателю. Яркость - как у самого огня (StormFX/NavLights: восприятие,
	// а не люксы - иначе огонь за милю не виден), туман гасит.
	if (pl_count > 0 && front_f) {
		float NdV = max(dot(N, V), 1e-3);
		float rough = clamp(water_roughness + dist * 0.00025 + storm * 0.06, 0.04, 0.45);
		float a2 = rough * rough * rough * rough;
		for (int i = 0; i < 8; i++) {
			if (i >= pl_count) {
				break;
			}
			vec3 Lv = pl_pos[i].xyz - v_world;
			float dl = length(Lv);
			vec3 Ld = Lv / dl;
			float NdL = dot(N, Ld);
			if (NdL <= 0.0) {
				continue;
			}
			float vis = 1.0;
			if (pl_dir[i].w > -0.99) {
				vec2 to_w = normalize(-Ld.xz + vec2(1e-5, 2e-5));
				vis = smoothstep(pl_dir[i].w - 0.03, pl_dir[i].w + 0.03, dot(to_w, normalize(pl_dir[i].xz + 1e-5)));
			}
			vec3 Hs = V + Ld;
			float hl = length(Hs);
			if (hl < 1e-4) {
				continue;                  // огонь ровно за точкой воды от камеры: полувектора нет (было NaN)
			}
			vec3 H = Hs / hl;
			float NdH = max(dot(N, H), 0.0);
			float dd = NdH * NdH * (a2 - 1.0) + 1.0;
			float D = min(a2 / (3.14159 * dd * dd), 400.0);
			float Fl = 0.02 + 0.98 * pow(clamp(1.0 - dot(V, H), 0.0, 1.0), 5.0);   // pow от отрицательного - NaN
			float dcam = length(pl_pos[i].xyz - CAMERA_POSITION_WORLD);
			float perc = max(1.0, dcam * dcam / 3600.0) / (1.0 + dl * dl / 3600.0);
			float fogt = exp(-fog_density_ext * (dist + dl));
			EMISSION += pl_col[i].rgb * pl_pos[i].w * D * Fl / (4.0 * NdV) * NdL * perc * fogt * vis * 0.008 * (1.0 - foam);
		}
	}
#ifdef WATER_CLEAR
	// SB1.1: тонкая вода у кромки наката и уреза - видно дно, отражение и пена сходят на нет (кромка мягкая; там,
	// где карта глубины грубее рельефа и плёнка чуть над травой - не пятна)
	if (front_f && thin_k < 0.999) {
		vec3 bot = textureLod(screen_tex, SCREEN_UV, 0.0).rgb;
		ALBEDO *= thin_k;
		SPECULAR *= sqrt(thin_k);
		v_f0 *= thin_k;
		EMISSION = mix(bot, EMISSION, thin_k);
	}
#endif
	// Снизу (камера под водой): окно Снелла - внутри конуса ~48.6° от вертикали виден свет неба (с Френелем
	// вода->воздух), снаружи - полное внутреннее отражение толщи; пена снизу - тёмные пятна (закрывает свет).
	if (!front_f && cam_air < 0.5) {
		vec3 Nd = -N;                                         // нормаль вниз, к камере
		vec3 Vu = normalize(CAMERA_POSITION_WORLD - v_world);  // к камере (вниз)
		float ci = clamp(dot(Nd, Vu), 0.0, 1.0);
		float window = smoothstep(0.62, 0.70, ci);
		float Fw = 0.02 + 0.98 * pow(1.0 - clamp((ci - 0.6613) / 0.3387, 0.0, 1.0), 5.0);
		vec3 Ls = normalize(fx_sun_dir);
		vec3 tdir = normalize(refract(-Vu, -Nd, 1.333));       // луч из воды в воздух
		float sun_spot = pow(clamp(dot(tdir, Ls), 0.0, 1.0), 180.0) * 6.0;
		vec3 sky = fx_amb_col * 1.5 + fx_sun_col * (0.12 + sun_spot);
		// полное внутреннее отражение - видна толща под водой: тот же цвет, что даёт подводный эффект
		vec3 tir = under_tint * 0.9 * (fx_amb_col + fx_sun_col * max(Ls.y, 0.0));
		vec3 under = mix(tir, sky * (1.0 - Fw) + tir * Fw, window);
		under *= mix(1.0, 0.35, foam);
		NORMAL = normalize((VIEW_MATRIX * vec4(Nd, 0.0)).xyz);
		ALBEDO = vec3(0.0);
		SPECULAR = 0.0;
		v_f0 = 0.0;
		ROUGHNESS = 1.0;
		EMISSION = under;
	}
	if (debug_view == 1) {
		ALBEDO = vec3(0.0);
		EMISSION = vec3(clamp(v_height * 0.1 + 0.5, 0.0, 1.0));
	}
#ifndef WATER_INLAND
	// SB1: отладка поля фазы прибоя (SurfZone.debug_phase): гребни - изолинии фазы, или Kr
	if (surf_debug > 0) {
		vec4 dc = surf_debug_color(v_p, ocean_time);
		ALBEDO = mix(ALBEDO, vec3(0.0), dc.a);
		EMISSION = mix(EMISSION, dc.rgb, dc.a);
	}
#endif
	// W8: отладка сетки (WeatherSim, клавиша I): уровни - цвет по уровню решётки, темнее - идёт геоморф к
	// следующему; каркас - рёбра настоящих треугольников (после схлопывания и геоморфа)
	if (grid_debug > 0) {
		if (grid_debug != 2) {
			float lv = max(v_grid.w, 0.0);
			float li = floor(lv);
			vec3 hue = vec3(0.5) + vec3(0.5) * cos(6.2832 * (vec3(li * 0.17) + vec3(0.0, 0.33, 0.67)));
			ALBEDO = vec3(0.0);
			SPECULAR = 0.0;
			v_f0 = 0.0;
			EMISSION = hue * mix(0.9, 0.35, lv - li);
		}
		if (grid_debug >= 2 && v_grid.w >= 0.0) {
			vec3 bw = max(fwidth(v_grid.xyz), vec3(1e-4));
			vec3 e = smoothstep(vec3(0.0), bw * 1.3, v_grid.xyz);
			float line = 1.0 - min(min(e.x, e.y), e.z);
			ALBEDO *= 1.0 - line;
#ifdef WATER_SURF_STRIP
			EMISSION = mix(EMISSION, vec3(0.2, 1.0, 0.4), line);      // SB3m: каркас густой полосы прибоя - зелёный
#else
			EMISSION = mix(EMISSION, vec3(1.0, 0.9, 0.2), line);
#endif
		}
	}
}


// W6 (как Sea of Thieves): свет - своя модель. Солнце - не точка, а диск углового радиуса fx_sun_radius:
// блик считается от ближайшей к отражённому лучу точки диска (Karis 2013, «representative point»), с нормировкой
// энергии - дорожка солнца шире и мягче, особенно низкого; размер - тот же, что у диска в небе. Остальные огни -
// обычный GGX (огни судна бликуют своим путём, в шейдере моря). Рассеянный - Ламберт (у воды почти весь цвет -
// излучением толщи, W5).
void light() {
	float NdL0 = dot(NORMAL, LIGHT);
	// правка 31.10: пена - рассеивающая среда: свет «огибает» комки (обёрнутый N·L - тень у пены мягкая, не чёрная),
	// на тонком гребне проходит насквозь (против солнца ярче); вода - обычный N·L
	float wrap = clamp((NdL0 + 0.6) / 1.6, 0.0, 1.0);
	float through = v_thin_l * clamp(0.6 - NdL0, 0.0, 1.0) * (0.35 + 0.65 * pow(clamp(dot(-VIEW, LIGHT), 0.0, 1.0), 2.0));
	float dif = mix(clamp(NdL0, 0.0, 1.0), wrap + through * 0.8, v_foam_l);
	float csh = LIGHT_IS_DIRECTIONAL ? v_csh : 1.0;     // CL3: тени облаков
	DIFFUSE_LIGHT += dif * ATTENUATION * csh * LIGHT_COLOR / PI;
	// (в light() нельзя return - всё под условиями)
	if (v_f0 > 0.0) {
		float a = max(ROUGHNESS * ROUGHNESS, 0.002);
		vec3 Ld = LIGHT;
		float norm = 1.0;
		if (LIGHT_IS_DIRECTIONAL && fx_sun_radius > 0.0) {
			vec3 R = reflect(-VIEW, NORMAL);
			vec3 to_ray = dot(LIGHT, R) * R - LIGHT;
			float sr = sin(fx_sun_radius);
			Ld = normalize(LIGHT + to_ray * clamp(sr / max(length(to_ray), 1e-6), 0.0, 1.0));
			float ap = clamp(a + sr * 0.5, 0.0, 1.0);
			norm = (a / ap) * (a / ap);
		}
		float NdL = clamp(dot(NORMAL, Ld), 0.0, 1.0);
		vec3 Hs = VIEW + Ld;
		float hl = length(Hs);
		if (NdL > 0.0 && hl > 1e-5) {
			vec3 H = Hs / hl;
			float NdV = max(dot(NORMAL, VIEW), 1e-3);
			float NdH = clamp(dot(NORMAL, H), 0.0, 1.0);
			float VdH = clamp(dot(VIEW, H), 0.0, 1.0);
			float a2 = a * a;
			float dd = NdH * NdH * (a2 - 1.0) + 1.0;
			float D = a2 / (PI * dd * dd) * norm;
			float k = a * 0.5;
			float vis = 0.25 / ((NdL * (1.0 - k) + k) * (NdV * (1.0 - k) + k));
			float F = v_f0 + (1.0 - v_f0) * pow(1.0 - VdH, 5.0);
			SPECULAR_LIGHT += LIGHT_COLOR * ATTENUATION * csh * SPECULAR_AMOUNT * D * vis * F * NdL;
		}
	}
}
