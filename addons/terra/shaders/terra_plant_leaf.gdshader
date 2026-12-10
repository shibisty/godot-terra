// FL: листва и хвоя растения — карточки (атлас 2×2 вариантов, A — силуэт), просвечивание, цвет по здоровью листа
// (COLOR.b: 1 — живой, 0 — мёртвый): живой → сухой (осень, засуха) → мёртвый; затенение внутри кроны (COLOR.a).
// Ветер, рост, слом, приминание — terra_plant.gdshaderinc.
shader_type spatial;
#ifdef TERRA_AA1
render_mode cull_disabled, depth_draw_opaque, alpha_fringe;
#else
render_mode cull_disabled, depth_draw_opaque;
#endif
// 24.11: время ветра/ряби - глобальная униформа (TerraTime), не TIME: шейдер с TIME заставляет редактор перерисовывать
// вид каждый кадр, даже когда всё стоит (замер стенда: 60 кадр/с в простое). TIME * x - как раньше (сек., сброс 3600).
global uniform float terra_time;
#include "res://addons/terra/shaders/terra_cloud_shadow.gdshaderinc"   // CL3: тени облаков
// 27.11: замер тёмных пятен: x — нижняя граница AO листа кроны (0 — нет), y — доля гашения пологом у листьев крон (1 — как есть)
global uniform vec4 terra_leaf_fill;
#include "res://addons/terra/shaders/terra_canopy.gdshaderinc"         // FL1 / FL2: свет под пологом

#include "res://addons/terra/shaders/terra_plant.gdshaderinc"
#include "res://addons/terra/shaders/terra_plant_imp_bake.gdshaderinc"   // IM1: запекание импостера

// 13.11: упавший кусок у земли (stand_tree_break.gd): плоскость земли и сжатие — plant_ground_press
instance uniform vec4 ground_plane : instance_index(14) = vec4(0.0);
instance uniform vec4 ground_press : instance_index(15) = vec4(0.0);

// 13.11: огонь (stand_tree_fire.gd — у своей копии материала): очаг и фронт (plant_burn_d), b — x: ширина горения, м;
// y: время, с
uniform vec4 burn_a = vec4(0.0);
uniform vec4 burn_b = vec4(2.5, 0.0, 0.0, 0.0);
varying float v_burn;

uniform sampler2D leaf_tex : filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec3 color_live : source_color = vec3(0.37, 0.5, 0.19);
uniform vec3 color_dry : source_color = vec3(0.77, 0.6, 0.18);
uniform vec3 color_dead : source_color = vec3(0.43, 0.36, 0.25);
uniform float alpha_cut = 0.5;
// GN1 (grain_bench 07.11: зерно на тонких листьях, стеблях, в глубине травы при ≈ 742 × 418 внутри): 1 — сглаживание
// тонкого (порог альфы ниже под уменьшением текстуры, блик и рельеф листа слабее, когда пиксель крупнее нескольких мм),
// 0 — как до GN1 (сравнение в grain_bench)
uniform float thin_aa = 1.0;
uniform float translucency = 0.45;
// 24.11 (TERRA_LEAF_SSS): x — искажение нормалью δ, y — степень p, z — сила лепестка s (Barré-Brisebois 2011)
uniform vec3 leaf_sss = vec3(0.3, 4.0, 4.0);       // 25.11: вариант t4 подбора (leaf_sss_pick)
// x — сила света сквозь крону, y — глубина пропускания, м (SSS_TRANSMITTANCE_DEPTH), z — захват за терминатор (BOOST)
uniform vec3 leaf_sss_crown = vec3(4.0, 40.0, 1.0);
uniform int leaf_sss_dbg = 0;
uniform float leaf_sss_blur = 0.0;        // сила экранного рассеяния Godot (0 — только пропускание)
uniform float tex_tint = 1.0;          // 1 — цвет из текстуры × оттенок, 0 — только оттенок
uniform float tex_color = 0.0;         // 1 — свой цвет картинки (свои листья), состояние — сдвигом от живого цвета
// листопадные (evergreen, leaf_out, leaf_fall — в terra_plant.gdshaderinc): осенний цвет (autumn) — доли года
uniform vec2 autumn = vec2(0.74, 0.82);
uniform vec3 color_autumn : source_color = vec3(0.78, 0.55, 0.16);
uniform vec3 color_spring : source_color = vec3(0.55, 0.7, 0.25);
// V7: объём листа — нормали карточки (тело по силуэту, жилки), верх / низ
uniform sampler2D leaf_nrm : hint_normal, filter_linear_mipmap, repeat_disable;
uniform float leaf_bump = 1.0;
uniform float top_gloss = 0.55;
uniform float under_light = 0.25;
// V6: разброс цвета (на лист, на ветку), листья света / тени, редкие пятна, подсохшие края, погрызы
uniform float hue_var = 0.05;
uniform float sat_var = 0.15;
uniform float val_var = 0.15;
uniform float branch_var = 0.5;
uniform float sun_shade = 0.5;
uniform float spots = 0.04;
uniform float dry_edges = 0.06;
uniform float chewed = 0.04;
// VP1: дальние LOD листопадных — без листьев карточка не схлопывается, а становится голой веточкой (twig_tex — те же
// карточки, только веточки): крона зимой не пустеет (тонкие побеги на этих LOD — без трубок)
uniform bool winter_twigs = false;
uniform sampler2D twig_tex : filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec3 twig_color : source_color = vec3(0.36, 0.3, 0.26);
uniform float twig_keep = 1.0;    // доля карточек с веточками (остальные зимой пусты)

// карточки крупнее (от основания листа): у сетки тени дальнего LOD (TerraPlant.shadow_lod) — тень кроны не реже
// прежней (O5, claude/terra_perf_plan.md)
instance uniform float leaf_scale : instance_index(10) = 1.0;
// хвоя вблизи (TerraPlant.near_needles): ближе near_cut — настоящие хвоинки (MultiMesh), карточки не рисуются
// (кроме тени); граница размыта по экрану — та же, что у хвоинок, наоборот; 0 — карточки везде
instance uniform float near_cut : instance_index(11) = 0.0;
uniform float near_fade = 0.6;
// VP10: тень сеткой (группы «только тень» деревьев) — карточку отбрасывает только доля shadow_keep (по зерну места
// крепления — целиком): крона в карте теней — десятки слоёв карточек, без трети её тень та же (пропускание ~2 %), а
// заливка ближних каскадов — на треть меньше. 1 — все.
instance uniform float shadow_keep : instance_index(12) = 1.0;
// VP10: травы (plant_lod < 0, TerraPlantLab.materials) — мягкий переход света и тени по высоте и под пологом:
// * тень слоя трав: в проходе теней ленту (лист) отбрасывает только доля herb_shadow_keep (по зерну места крепления —
//   целиком): свет уходит вглубь травы постепенно, а не обрывается под верхним слоем (резкая граница «верх светлый —
//   низ тёмный»);
// * затенение по высоте мягче (основание ленты 0.62 вместо 0.45, плавно), листья света / тени и просвет — слабее;
// * полог: рассеянный свет неба под кронами меньше на herb_canopy_ao · покрытие полога (карта terra_flora_map.glsl —
//   TerraFloraTrees, TerraPlantLab.set_herb_canopy: угол x, z и сторона в мировых м, вкл), прямой — как был (пятна
//   солнца — тенью крон).
// VP10b: по умолчанию — все ленты (как в X-Ray: тень отбрасывает каждая травинка); доля — настройка «Тени травы»
// (TerraGrass.shadow_blades → TerraPlantLab.set_herb_shadow).
uniform float herb_shadow_keep = 1.0;
uniform sampler2D herb_canopy : hint_default_black, filter_linear, repeat_disable;
uniform vec4 herb_canopy_rect = vec4(0.0, 0.0, 1.0, 0.0);
uniform float herb_canopy_ao = 0.45;
// 14.11: затенение трав по высоте — рассеянный свет у основания пучка (доля; было всегда 0.62: в тени полога трава без
// объёма — основание той же яркости, что верх). TerraPlantLab.set_herb_ao_base.
uniform float herb_ao_base = 0.4;
// VP10b: тень слоя трав редеет к кончикам (claude/veg_perf_plan.md, «VP10b»). В проходе теней лента (лист) отбрасывает
// тень только ниже своей высоты среза — доли высоты растения, у каждой ленты своей (зерно места крепления и места
// растения: постоянно, не по кадру — без мерцания под TAA / DLSS). Ниже herb_shadow_thin.x высоты — все ленты, выше
// доли t — доля (1 − s)^k лент, s = (t − x) / (1 − x), k = herb_shadow_thin.y (0 — без среза, как в VP10). Покрытие
// карты теней растёт к земле: под PCF свет уходит вглубь слоя постепенно (низ трав и земля — в тени), а не обрывается
// «плитой» по верху трав — резкой границей «низ в тени, верх на солнце» на папоротниках и высоких травах. У трав-лент
// (злаки, осоки) и у широколиственных трав и вайй — свои (TerraPlantLab.set_herb_shadow).
uniform vec2 herb_shadow_thin = vec2(0.2, 3.0);
// VP10b: тень трав — только в ближнем каскаде солнца: группа «только тень» (рамка ±1.4 · shadow_dist у камеры) попадает
// во все 4 каскада (шар каждого каскада вокруг доли пирамиды камеры её накрывает), но тень травинки дальше ближнего
// каскада не нужна (приёмники там дальше 25 м, тень трав — ближе ~20 м) и тоньше текселя. Каскад шире этого радиуса
// (м; ортопроекция: 2 / ширина = PROJECTION_MATRIX[0][0]) — ленты в точку: треугольники не растеризуются.
uniform float herb_shadow_cascade = 100.0;
// VP10c: разбор вида трав (стенд F7 — StandHerbDiag, test/flora_gpu_check.gd «dbg:N»; TerraPlantLab.set_herb_debug):
// 0 — как есть; 1 — изнанка как лицо (цвет, шероховатость); 2 — нормаль как до VP10c (одна на обе стороны ленты);
// 3 — 1 + 2; 4 — нормаль изнанки от изнанки (без общей нормали двух сторон); 5 — лицо зелёным, изнанка
// красным; 6 — затенение по высоте (серым); 7 — без просвета; 8 — нормаль (вида) цветом; 9 — без карты нормалей;
// 10 — своя лента своим цветом; 11 — доля высоты растения; 12 — где нормаль генератора повёрнута к видимой стороне
// (красным).
uniform int herb_dbg = 0;
// VP10c: травы — наименьший косинус нормали видимой стороны к взгляду (у перегиба ленты — доворот до него).
uniform float herb_nv_min = 0.15;

varying flat float v_lodk;   // 27.11: доля в полосе смены LOD (отладка)
varying float v_health;
varying float v_ao;
varying float v_var;
varying float v_autumn;
varying float v_spring;
varying vec3 v_tone;      // V6: сдвиг тона / насыщенности / яркости листа (смесь листа и ветки)
varying float v_leaf;     // зерно листа (пятна, края, погрызы)
varying vec3 v_world;
varying float v_hag;      // FL1: высота над основанием растения (м) — над землёй
varying float v_on;       // VP1: лист на ветке (1) или опал (0)
varying float v_hf;       // VP10b: доля высоты растения (в покое, до ветра) — срез тени трав
varying float v_cut;      // VP10b: срез тени ленты (доля высоты; 2 — без среза)

void vertex() {
	v_burn = plant_burn_d(CUSTOM1.xyz, burn_a) + (plant_hash(CUSTOM1.xyz + vec3(1.7)) - 0.5) * 0.8;
	v_hf = VERTEX.y / max(0.05, plant_height);
	v_cut = 2.0;
	if (IN_SHADOW_PASS && plant_lod < 0 && herb_shadow_thin.y > 0.0) {
		// зерно ленты — место крепления и место растения (у копий одной сетки — разные ленты)
		vec3 ip = fract(MODEL_MATRIX[3].xyz * vec3(0.173, 0.0, 0.219)) * 61.0;
		float u = plant_hash(CUSTOM1.xyz * 7.31 + ip + vec3(8.3));
		v_cut = herb_shadow_thin.x + (1.0 - herb_shadow_thin.x) * (1.0 - pow(u, 1.0 / herb_shadow_thin.y));
	}
	v_health = COLOR.b;
	v_ao = COLOR.a;
	v_var = plant_hash(CUSTOM1.xyz);
	// V6: на лист — своё зерно, на ветку — общее (по опоре главной ветви и по месту: соседние листья похожи)
	float hb = plant_hash(CUSTOM0.xyz + vec3(7.1));
	float hb2 = plant_hash(floor(CUSTOM1.xyz * 1.7) + vec3(3.3));
	float hl = plant_hash(CUSTOM1.xyz + vec3(1.9));
	float hl2 = plant_hash(CUSTOM1.xyz + vec3(5.3));
	vec3 own = vec3(v_var, hl, hl2) * 2.0 - 1.0;
	vec3 br = vec3(hb, hb2, plant_hash(CUSTOM0.xyz + vec3(2.7))) * 2.0 - 1.0;
	v_tone = mix(own, br, branch_var) * vec3(hue_var, sat_var, val_var);
	v_leaf = plant_hash(CUSTOM1.xyz + vec3(9.7));
	v_autumn = 0.0;
	v_spring = 0.0;
	v_on = 1.0;
	VERTEX = CUSTOM1.xyz + (VERTEX - CUSTOM1.xyz) * leaf_scale;
	if (!evergreen) {
		// каждый лист — своё время: распускание от основания листа, к осени желтеет, затем опадает (сжимается)
		float h = v_var;
		float out_k = smoothstep(leaf_out.x + h * 0.02, leaf_out.y + h * 0.03, season);
		float fall_t = mix(leaf_fall.x, leaf_fall.y, h);
		float on = out_k * (1.0 - smoothstep(fall_t, fall_t + 0.01, season));
		v_spring = 1.0 - smoothstep(leaf_out.y, leaf_out.y + 0.06, season);
		v_autumn = smoothstep(mix(autumn.x, autumn.y, h * 0.8), mix(autumn.x, autumn.y, h * 0.8) + 0.03, season);
		v_on = on;
		// карточка без веточек опадает как прежде (сжимается — без лишней заливки)
		if (!winter_twigs || v_leaf > twig_keep) {
			VERTEX = CUSTOM1.xyz + (VERTEX - CUSTOM1.xyz) * mix(0.0, 1.0, on);
		}
	}
	// VP10: LOD ≥ 1 и тень — лист за местом крепления без поворота побега (terra_plant.gdshaderinc)
	plant_deform_rigid_lod(VERTEX, NORMAL, vec3(0.0), 1.0, COLOR, UV2, CUSTOM0, CUSTOM1, terra_time * time_scale, plant_lod >= 1 || (IN_SHADOW_PASS && plant_lod >= 0));
	v_lodk = plant_lod_blend(MODEL_MATRIX, CAMERA_POSITION_WORLD, plant_lod, CUSTOM1.xyz, plant_hash(CUSTOM1.xyz + vec3(12.7)), false, VERTEX);   // 27.11: плавная смена LOD
	if (v_burn > 0.0) {      // 13.11: горящий лист скручивается к черешку, сгоревший — исчезает
		VERTEX = CUSTOM1.xyz + (VERTEX - CUSTOM1.xyz) * (1.0 - smoothstep(0.2, 1.3, v_burn / max(burn_b.x, 0.1)));
	}
	VERTEX = plant_ground_press(VERTEX, CUSTOM1.xyz, MODEL_MATRIX, ground_plane, ground_press);   // 13.11: упавший кусок у земли
	VERTEX = plant_actor_push(VERTEX, MODEL_MATRIX);     // 12.11: актор примиает и раздвигает
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_hag = max(v_world.y - MODEL_MATRIX[3].y, 0.0);
	if (IN_SHADOW_PASS && plant_lod < 0 && plant_hash(CUSTOM1.xyz + vec3(4.1)) > herb_shadow_keep) {
		VERTEX = vec3(0.0);       // VP10: травы — тень отбрасывает доля лент (треугольники в точку — не растеризуются)
	}
	if (IN_SHADOW_PASS && plant_lod < 0 && abs(PROJECTION_MATRIX[0][0]) * herb_shadow_cascade < 1.0) {
		VERTEX = vec3(0.0);       // VP10b: травы — тень только в ближнем каскаде (радиус каскада больше herb_shadow_cascade)
	}
	if (IN_SHADOW_PASS && shadow_keep < 1.0 && plant_hash(CUSTOM1.xyz + vec3(6.3)) > shadow_keep) {
		VERTEX = vec3(0.0);       // VP10: тень сеткой деревьев — доля карточек
	}
}

vec3 rgb2hsv(vec3 c) {
	vec4 K = vec4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
	vec4 p = mix(vec4(c.bg, K.wz), vec4(c.gb, K.xy), step(c.b, c.g));
	vec4 q = mix(vec4(p.xyw, c.r), vec4(c.r, p.yzx), step(p.x, c.r));
	float d = q.x - min(q.w, q.y);
	return vec3(abs(q.z + (q.w - q.y) / (6.0 * d + 1e-10)), d / (q.x + 1e-10), q.x);
}

// с насыщенностью (c.y): было c.z * clamp(p − 1) — листва выходила чистого тона (ель (19, 58, 2) вместо #2b4226)
vec3 hsv2rgb(vec3 c) {
	vec3 p = abs(fract(c.xxx + vec3(1.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0);
	return c.z * mix(vec3(1.0), clamp(p - 1.0, 0.0, 1.0), c.y);
}

float l_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = fract(sin(dot(i, vec2(127.1, 311.7))) * 43758.5);
	float b = fract(sin(dot(i + vec2(1.0, 0.0), vec2(127.1, 311.7))) * 43758.5);
	float c = fract(sin(dot(i + vec2(0.0, 1.0), vec2(127.1, 311.7))) * 43758.5);
	float d = fract(sin(dot(i + vec2(1.0, 1.0), vec2(127.1, 311.7))) * 43758.5);
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// 14.11: доля «далеко» для края альфы AA1: маска сжата больше чем вдвое (мип ≥ 1) — прежний порог
float aa_far(float lod) {
	return smoothstep(0.5, 1.25, lod);
}

void fragment() {
	vec3 imp_a = vec3(0.5);         // IM1: альбедо для запекания импостера
	float imp_leaf = 1.0;
	// VP10c: геометрическая нормаль грани (вид) — до ветвлений и discard (производные — в общем ходе)
	vec3 n_geo = cross(dFdx(VERTEX), dFdy(VERTEX));
	// GN1: уровень мипа текстуры силуэта (производные — до ветвлений и discard) и размер пикселя на листе (м). Мипы
	// размывают альфу тонкого (стебель, лента, зубец) ниже порога 0.5 — оно рассыпается в редкие точки и мерцает под
	// дрожанием апскейлера; порог ниже по мере уменьшения сохраняет покрытие (Castaño 2010, «Computing alpha mipmaps»).
	vec2 uv_px = UV * vec2(textureSize(leaf_tex, 0));
	vec2 uvdx = dFdx(uv_px);
	vec2 uvdy = dFdy(uv_px);
	float lod_a = 0.5 * log2(max(max(dot(uvdx, uvdx), dot(uvdy, uvdy)), 1e-8));
	float cut = alpha_cut * mix(1.0, 0.45, thin_aa * smoothstep(0.5, 3.5, lod_a));
	float s_aa = thin_aa * smoothstep(0.003, 0.025, length(fwidth(v_world)));
	if (IN_SHADOW_PASS && v_hf > v_cut) {
		discard;      // VP10b: тень ленты травы — только ниже её среза
	}
	if (near_cut > 0.0 && !IN_SHADOW_PASS) {
		float dz = fract(sin(dot(floor(FRAGCOORD.xy), vec2(12.9898, 78.233))) * 43758.5453);
		if (length(v_world - CAMERA_POSITION_WORLD) <= near_cut + (dz - 0.5) * near_fade) {
			discard;
		}
	}
	if (winter_twigs && v_on < 0.5) {
		// голая веточка
		vec4 tw = texture(twig_tex, UV);
		if (v_leaf > twig_keep) {
			discard;
		}
#ifdef TERRA_AA1
		// 14.11: аналитический край (AA1) — вблизи, дальше прежний порог (как у листа)
		ALPHA = mix(tw.a, step(cut, tw.a), aa_far(lod_a));
		ALPHA_SCISSOR_THRESHOLD = cut;
		ALPHA_FRINGE_COORDINATE = UV * vec2(textureSize(twig_tex, 0));
		ALPHA_FRINGE_FAR = vec2(0.0);
#else
		if (tw.a < cut) {
			discard;
		}
#endif
		ALBEDO = twig_color * (0.8 + 0.4 * tw.r) * (0.9 + 0.2 * v_var);
		imp_a = ALBEDO;
		imp_leaf = 0.0;
		ROUGHNESS = 0.9;
		SPECULAR = 0.25;
		AO = mix(0.5, 1.0, v_ao);
		AO_LIGHT_AFFECT = 0.5;
	} else {
	vec4 a = texture(leaf_tex, UV);
	// V6: кромка листа — по размытому покрытию (мип выше): подсохший край, погрызы. VP10: на LOD ≥ 1 и в тени — без
	// второй выборки и погрызов (выемки края в несколько пикселей там не видны; проход глубины и тени — одна выборка)
	bool fine = plant_lod <= 0 && !IN_SHADOW_PASS;
	// подсохший край (доля dry_edges листьев: на карточку — целиком, ветвление связное) — и на дальних LOD по размытому
	// покрытию, как было (по резкому — краем окрасилась бы вся карточка)
	bool dry = fract(v_leaf * 7.13) < dry_edges;
	float a_blur = (fine || (dry && !IN_SHADOW_PASS)) ? textureLod(leaf_tex, UV, 1.5).a : a.a;
	float edge = 1.0 - smoothstep(0.62, 0.98, a_blur);
	vec2 lq = UV * 40.0 + vec2(v_leaf * 37.0, v_var * 53.0);
	if (fine && v_leaf < chewed && edge > 0.15 && l_noise(lq * 0.6) > 0.55) {
		discard;    // погрыз: выемки по краю
	}
#ifdef TERRA_AA1
	// 14.11: аналитический край листа (AA1): середина непрозрачна, кайма в пиксель — доля покрытия поверх. Только пока
	// маска не сжата (лист крупнее нескольких пикселей); дальше — прежний порог (Castaño, cut): кайма по среднему мипа
	// (селектор движка) превращала крону и луг в полупрозрачную пелену — слои смешивания без глубины, свет прозрачного
	// прохода (прогон aa / aa_off 14.11: зелёная муть вместо листвы, люпины пропали). Селектор движка выключен.
	ALPHA = mix(a.a, step(cut, a.a), aa_far(lod_a));
	ALPHA_SCISSOR_THRESHOLD = cut;
	ALPHA_FRINGE_COORDINATE = uv_px;
	ALPHA_FRINGE_FAR = vec2(0.0);
#else
	if (a.a < cut) {
		discard;
	}
#endif
	vec3 tex = mix(a.rgb / 12.92, pow((a.rgb + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), a.rgb));
	float lum = dot(tex, vec3(0.3, 0.55, 0.15));
	vec3 base = mix(color_dead, color_dry, smoothstep(0.0, 0.45, v_health));
	base = mix(base, color_live, smoothstep(0.45, 0.9, v_health));
	base = mix(base, color_spring * mix(0.6, 1.0, v_health), v_spring * 0.6);
	vec3 aut = mix(color_autumn, color_dry, step(0.7, v_var) * 0.6);
	base = mix(base, aut * mix(0.7, 1.0, v_health), v_autumn);
	base *= 0.92 + 0.16 * v_var;
	// V6: тон / насыщенность / яркость листа и ветки
	vec3 hsv = rgb2hsv(base);
	hsv.x = fract(hsv.x + v_tone.x);
	hsv.y = clamp(hsv.y * (1.0 + v_tone.y), 0.0, 1.0);
	hsv.z *= 1.0 + v_tone.z;
	base = hsv2rgb(hsv);
	// VP10: травы — затенение по высоте мягче и плавнее (основание 0.62, S-образно)
	bool herb = plant_lod < 0;
	float ao = herb ? herb_ao_base + (1.0 - herb_ao_base) * smoothstep(0.3, 1.0, v_ao) : v_ao;
	// листья света (снаружи кроны: светлее, желтее) и тени (внутри: темнее, гуще, синее); травы — вдвое слабее
	base *= mix(vec3(1.0), mix(vec3(0.84, 0.9, 0.93), vec3(1.14, 1.12, 0.9), smoothstep(0.3, 1.0, ao)), sun_shade * (herb ? 0.5 : 1.0));
	vec3 c = mix(base, base * lum / 0.35, tex_tint);
	c = mix(c, tex * base / max(color_live, vec3(0.05)), tex_color);
	// редкие пятна (ржавчина, грибок) и подсохший край — по зерну листа
	if (v_leaf > 1.0 - spots) {
		float sp = smoothstep(0.62, 0.7, l_noise(lq * 1.3)) * 0.8;
		c = mix(c, vec3(0.32, 0.22, 0.1) * (0.7 + 0.3 * l_noise(lq * 4.0)), sp);
	}
	if (dry) {
		c = mix(c, color_dry * 0.8, 0.75 * smoothstep(0.35, 0.8, edge + 0.25 * l_noise(lq * 2.0)));
	}
	// V7: верх листа темнее и глянцевее (восковой налёт), низ — светлее и матовее
	bool under = !FRONT_FACING && !(herb && (herb_dbg == 1 || herb_dbg == 3));
	if (under) {
		vec3 g = vec3(dot(c, vec3(0.3, 0.55, 0.15)));
		c = mix(c, mix(g, c, 0.75) * 1.25, under_light);
	}
	// снег (погода): на верхах кроны (нормали листвы — наружу от оси кроны), внутри кроны — меньше; снизу листа — нет
	float sn = 0.0;
	if (snow_amount > 0.001 && !under) {
		// грань карточки (а не «изогнутая» нормаль кроны — та смотрит вбок): снег — на верхней стороне лап и листьев,
		// виден, когда смотрим на неё сверху
		vec3 ng = normalize(cross(dFdx(v_world), dFdy(v_world)));
		if (dot(ng, CAMERA_POSITION_WORLD - v_world) < 0.0) {
			ng = -ng;
		}
		sn = snow_on(snow_amount * 1.15, ng, 0.5, v_world) * smoothstep(0.1, 0.5, ao);
		c = mix(c, snow_color.rgb, sn);
	}
	ALBEDO = c;
	if (terra_lod_dbg > 0.5 && v_lodk != 1.0) {
		ALBEDO = plant_lod_dbg_color(v_lodk);
	}
	imp_a = c;
	ALBEDO *= terra_cloud_albedo_view(VERTEX, NORMAL, INV_VIEW_MATRIX) * terra_leaf_tone.rgb;   // CL3: тени облаков; 25.11: тон листвы
	float gl = top_gloss * (0.8 + 0.4 * fract(v_leaf * 3.7)) * terra_look_leaf_gloss();   // VOL: в пасмурно - матовее
	// LEAF2 (скриншот 05.11: листья «пластиковые» - снизу на фоне неба бело-голубые): лист матовее, отражение неба
	// слабее (низ листа - почти без блеска, его цвет - просвет, а не отражение)
	ROUGHNESS = mix(under ? 0.92 : mix(0.82, 0.5, gl), 0.62, sn);
	SPECULAR = (under ? 0.14 : mix(0.28, 0.4, gl)) * terra_look_leaf_gloss();
	// GN1: блик листа — искры на пикселе, где лист мельче нескольких точек (жилки, изгиб под картой нормалей): матовее
	ROUGHNESS = mix(ROUGHNESS, max(ROUGHNESS, 0.88), s_aa);
	SPECULAR *= mix(1.0, 0.75, s_aa);
	{
		// 14.11: мокрый лист — плёнка воды: темнее, глаже, блестит (низ листа тоже мокнет, слабее)
		float wl = plant_wet_amount((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz) * (under ? 0.6 : 1.0) * (1.0 - sn);
		vec3 wc = ALBEDO;
		float wr = ROUGHNESS;
		float ws = SPECULAR;
		plant_wet(wl, 0.15, wc, wr, ws);
		ALBEDO = wc;
		ROUGHNESS = mix(wr, max(wr, 0.6), s_aa);     // тоньше пикселя — без искр
		SPECULAR = ws;
	}
	float ao_leaf = mix(0.35, 1.0, ao);
	AO = ao_leaf;
	AO_LIGHT_AFFECT = 0.6;
	if (!herb) {
		// VOL: тень внутри кроны и свет неба сверху - на окружающий; на прямой - только запечённая глубина (как было)
		vec2 la = terra_look_leaf_ao(ao, v_hf, normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz));
		ao_leaf = la.y;
		AO = la.x;
		AO_LIGHT_AFFECT = 0.6 * (1.0 - ao_leaf) / max(1e-3, 1.0 - AO);
	}
	// FL1: видимость неба под пологом (карта полога TerraFloraTrees): рассеянный свет — меньше по LAI крон выше листа;
	// у листьев крон — мягче (свою крону уже гасит запечённая глубина в кроне); прямой — как был (AO_LIGHT_AFFECT так,
	// чтобы на прямой действовала только своя глубина)
	float cv = terra_canopy_sky(v_world, v_hag);
	bool canopy_map = terra_canopy_rect.z > 0.0;
	if (canopy_map) {
		AO *= herb ? cv : pow(cv, 0.6 * terra_leaf_fill.y);
		if (!herb) {
			AO = max(AO, terra_leaf_fill.x);        // 27.11 (замер тёмных пятен листвы): нижняя граница окружающего света листа кроны
		}
		AO_LIGHT_AFFECT = 0.6 * (1.0 - ao_leaf) / max(1e-3, 1.0 - AO);
		// FL2: солнце сквозь полог дальше карт теней
		ALBEDO *= terra_canopy_albedo(v_world, normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz), v_hag,
			CAMERA_POSITION_WORLD, AO);
	}
	if (herb && herb_canopy_rect.w > 0.5 && !canopy_map) {
		// полог над травой: рассеянный свет — меньше (покрытие кронами вокруг); прямой — как без полога (AO_LIGHT_AFFECT
		// так, чтобы на прямой свет действовало только затенение по высоте)
		vec2 cu = (v_world.xz - herb_canopy_rect.xy) / herb_canopy_rect.z;
		float cov = (cu.x > 0.0 && cu.y > 0.0 && cu.x < 1.0 && cu.y < 1.0) ? texture(herb_canopy, cu).a : 0.0;
		AO = ao_leaf * (1.0 - herb_canopy_ao * cov);
		AO_LIGHT_AFFECT = 0.6 * (1.0 - ao_leaf) / max(1e-3, 1.0 - AO);
	}
	// просвет: тоньше — светлее, на просвет — желтее (хлорофилл пропускает жёлто-зелёный); травы — ровнее по высоте
	vec4 nm = texture(leaf_nrm, UV);
	BACKLIGHT = c * vec3(1.15, 1.2, 0.6) * translucency * mix(herb ? 0.7 : 0.4, 1.0, ao) * mix(1.25, 0.8, nm.a) * (1.0 - 0.7 * sn);
#ifdef TERRA_LEAF_SSS
	// 24.11, опыт «просвет листвы» (пользователь: без рассеяния листва плоская). Два слагаемых, оба — в этом же проходе:
	// A) направленный просвет — Barré-Brisebois, Bouchard, «Approximating Translucency for a Fast, Cheap and Convincing
	//    Subsurface Scattering Look», GDC 2011: I = (pow(saturate(dot(E, −(L + N·δ))), p)·s + a)·толщина. У нас a = 1 и
	//    толщина — уже в BACKLIGHT (как было), добавляется лепесток: лист вспыхивает, когда смотрим сквозь него на солнце.
	//    Допущение: множитель к BACKLIGHT Godot (тот ещё умножает на −N·L и тень), а не своя light(). δ, p, s — на глаз.
	// B) свет сквозь крону — пропускание Godot по карте теней (SSS_TRANSMITTANCE_*: толщина = глубина точки за ближайшим
	//    к солнцу заслоном, exp(−(8,25·z / depth)²)): дальняя от солнца сторона кроны и её глубина не чернеют от тени
	//    своих же листьев, а светятся жёлто-зелёным, слабее с толщиной. depth 8 м — затухание в e раз на ~1 м кроны
	//    (допущение); за дальностью теней не работает.
	{
		vec3 l_v = normalize((VIEW_MATRIX * vec4(normalize(vec3(terra_canopy_sun.x, 1.0, terra_canopy_sun.y)), 0.0)).xyz);
		float lt = pow(clamp(dot(VIEW, -normalize(l_v + NORMAL * leaf_sss.x)), 0.0, 1.0), leaf_sss.y);
		BACKLIGHT *= 1.0 + leaf_sss.z * lt;
		// 25.11 (снимки leaf_sss): BACKLIGHT до листьев почти не доходит — нормали листвы «изогнуты» наружу от оси кроны,
		// у обеих сторон карточки одни: лист солнечной стороны кроны получает свет как лицевой (N·L > 0, просвет Godot = 0),
		// лист теневой стороны — в тени своих же листьев (BACKLIGHT × тень = 0). Обнуление BACKLIGHT меняло кадр на 0,04
		// ступени. Поэтому просвет на лепестке — цветом листа: смотрим сквозь лист на солнце — он желтее и ярче (цвет
		// пропускания, как у BACKLIGHT), освещён тем же «лицевым» светом с тенью движка. Усиление 1 + 0,35·s — на глаз.
		ALBEDO *= mix(vec3(1.0), vec3(1.15, 1.2, 0.6) * (1.0 + 0.35 * leaf_sss.z), lt * clamp(2.0 * translucency, 0.0, 1.0) * (1.0 - sn));
		// пропускание Godot включается только вместе с рассеянием (scene_forward_clustered.glsl: ENABLE_SSS и
		// ENABLE_TRANSMITTANCE — «both required»): сила рассеяния — 0 (размытия нет), нужна только запись
		SSS_STRENGTH = max(leaf_sss_blur, 0.02);
		vec3 tcol = c * vec3(1.15, 1.2, 0.6) * translucency * mix(1.25, 0.8, nm.a) * (1.0 - 0.7 * sn);
		// движок умножает силу пропускания на силу рассеяния (transmittance_color.a *= sss_strength): рассеяние —
		// наименьшее (0,02: размытия почти нет), сила пропускания делится на него обратно
		float sss_k = max(leaf_sss_blur, 0.02);
		SSS_TRANSMITTANCE_COLOR = vec4(tcol, leaf_sss_crown.x / sss_k);
		SSS_TRANSMITTANCE_DEPTH = leaf_sss_crown.y;
		SSS_TRANSMITTANCE_BOOST = leaf_sss_crown.z;
		// проверка по частям (test/plant_leaf_shot.gd): 1 — лепесток пурпурным свечением (блок работает, направление
		// солнца верное), 2 — BACKLIGHT = 0, 3 — BACKLIGHT × 10 (доходит ли BACKLIGHT до света на этой сборке)
		if (leaf_sss_dbg == 1) {
			EMISSION += vec3(1.0, 0.0, 1.0) * lt * 5.0;
		} else if (leaf_sss_dbg == 2) {
			BACKLIGHT = vec3(0.0);
		} else if (leaf_sss_dbg == 3) {
			BACKLIGHT *= 10.0;
		}
	}
#endif
	// LEAF3 (скриншоты 05.11: «пластик», не видно, что лист просвечивает): просвет рассеянным светом неба - снизу
	// лист светится жёлто-зелёным (свет сквозь пластинку), сильнее, когда смотрим вверх на фоне неба; глубже в
	// кроне - меньше (свет туда не доходит); BACKLIGHT Godot - только от солнца
	{
		vec3 vw = normalize(v_world - CAMERA_POSITION_WORLD);
		float upv = smoothstep(-0.2, 0.7, vw.y);
		vec3 tr = c * vec3(1.05, 1.15, 0.55) * terra_look_amb.rgb * translucency * 12.0;      // свет неба TerraSky - в своих единицах
		EMISSION += tr * mix(0.2, 1.0, upv) * (under ? 1.0 : 0.35) * mix(0.25, 1.0, ao) * (1.0 - 0.8 * sn) * (herb ? 0.5 : 1.0)
			* cv;     // FL1: под пологом неба меньше
	}
	// нормали — «изогнутые» наружу от оси кроны (генератор), у обеих сторон карточки одинаковые: крона светится
	// как объём, а не как стопка плоскостей
	if (!FRONT_FACING && !(herb && herb_dbg == 4)) {
		NORMAL = -NORMAL;
	}
	bool herb_flip = false;
	if (herb && herb_dbg != 2 && herb_dbg != 3 && herb_dbg != 4) {
		// VP10c: травы — нормаль видимой стороны ленты. Генератор трав (plant_lab.cpp, herb) кладёт нормаль ленты
		// «вверх» (y > 0), обе стороны ленты — с ней. У вайи или травинки, наклонённой к камере, видна её нижняя
		// сторона, а нормаль смотрит от камеры (N·V < 0): GTAO (по буферу нормалей) затемнял низ в 4–5 раз, Френель на
		// N·V ≈ 0 давал светлую черту, свет считался для верхней стороны. Нормаль ленты по ширине одна — граница
		// прямая поперёк вайи: «половина листа светлая, половина тёмная» (разбор F7 на ПК, 04.11). Знак — по
		// геометрической нормали видимой грани (к камере), гладкость — от нормали генератора; потом — не круче
		// herb_nv_min к взгляду (у перегиба).
		if (dot(n_geo, VIEW) < 0.0) {
			n_geo = -n_geo;
		}
		if (dot(NORMAL, n_geo) < 0.0) {
			NORMAL = -NORMAL;
			herb_flip = true;
		}
		float dv = dot(NORMAL, VIEW);
		if (dv < herb_nv_min) {
			NORMAL = normalize(NORMAL + (herb_nv_min - dv) * VIEW);
		}
	}
	if (herb && herb_dbg == 7) {
		BACKLIGHT = vec3(0.0);
	}
	if (herb && herb_dbg == 5) {
		ALBEDO = FRONT_FACING ? vec3(0.1, 0.8, 0.1) : vec3(0.9, 0.1, 0.1);
	}
	if (herb && herb_dbg == 6) {
		ALBEDO = vec3(ao);
	}
	if (herb && herb_dbg == 8) {
		ALBEDO = vec3(0.5) + 0.5 * NORMAL;
	}
	NORMAL_MAP = vec3(nm.rg, 1.0);
	NORMAL_MAP_DEPTH = leaf_bump * mix(1.0, 0.35, s_aa);    // GN1: рельеф листа мельче пикселя — слабее
	if (herb && herb_dbg == 10) {
		ALBEDO = vec3(fract(v_var * 7.31), fract(v_var * 13.17), fract(v_var * 29.71));   // своя лента — свой цвет
	}
	if (herb && herb_dbg == 12) {
		ALBEDO = herb_flip ? vec3(0.9, 0.1, 0.1) : vec3(0.1, 0.8, 0.1);   // нормаль генератора повёрнута к видимой стороне
	}
	if (herb && herb_dbg == 11) {
		ALBEDO = vec3(fract(v_hf * 4.0), v_hf, 0.0);          // доля высоты растения (полосы по 1/4)
	}
	if (herb && herb_dbg == 9) {
		NORMAL_MAP = vec3(0.5, 0.5, 1.0);
	}
	}
	if (v_burn > -0.8) {     // 13.11: огонь — жар перед фронтом (буреет), горение (светится), уголь
		float bw = max(burn_b.x, 0.1);
		float scorch = smoothstep(-0.8, 0.1, v_burn);
		float ch = smoothstep(0.05, bw * 0.45, v_burn);
		ALBEDO = mix(ALBEDO, ALBEDO * vec3(0.6, 0.42, 0.18), scorch * (1.0 - ch));
		ALBEDO = mix(ALBEDO, vec3(0.025, 0.02, 0.015), ch);
		float glow = smoothstep(-0.1, 0.12, v_burn) * (1.0 - smoothstep(bw * 0.25, bw * 0.6, v_burn));
		EMISSION += plant_fire_col(0.3 + 0.5 * sin(burn_b.y * 9.0 + v_burn * 5.0)) * glow * 1.4;   // 13.11: 3 → 1.4 — крона была белым пятном
	}
	if (imp_bake > 0) {
		EMISSION = imp_bake_emit(imp_a, FRONT_FACING ? NORMAL : -NORMAL, INV_VIEW_MATRIX, MODEL_MATRIX, v_ao, imp_leaf, v_health);
		ALBEDO = vec3(0.0);
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		AO = 1.0;
		BACKLIGHT = vec3(0.0);
	}
}
