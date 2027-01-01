// Отрисовка GPU-частиц воды: экземпляр = частица (позиция и скорость - из текстур compute по INSTANCE_ID).
// W25 (замечание 24.10: брызги - серые клубы дыма), формулы - SprayModel:
//   капли (вид 0) - горсть капель: LANES тонких штрихов вдоль скорости длиной скорость x выдержка (как на снимке),
//     каждая капля - прозрачная сфера: небо отражением, блик светила (ярче на просвет);
//   водяная пыль (вид 1, 2) - облачко расплывается (диффузия по ветру), оптическая толщина падает как 1/площадь -
//     редеет, а не висит; вытянуто по ходу, рисунок прожилками вдоль хода; свет - рассеяние вперёд (против солнца
//     светится, по солнцу почти прозрачна), без серой «массы»;
//   срыв с гребней (вид 3) - тонкие полосы по ветру у самой воды.
// Освещение - своё (частицы без нормалей): рассеянный свет неба + прямой светила с фазой рассеяния
// Хеньи-Гринстейна (против солнца пыль светится, по солнцу - тусклая), ночью - тёмные. Мягкие края о геометрию
// (глубина сцены) и угасание у камеры - без «боке»-кругов во весь экран.
// W25.5: свет - как у воды: солнце и луна (и огни) в light() с тенью (ATTENUATION - карта теней: брызги в тени
// надстройки и корпуса тёмные), небо - излучением; фаза рассеяния - та же. Порядок: экземпляр i рисует частицу
// order[i] (сортировка по дальности на GPU, sort.glsl) - дальние первыми, смешивание «поверх» без ошибок порядка.
// Векторы движения (своя сборка, E1): прошлое место частицы - по скорости за кадр - TAA/FSR2/DLSS не размазывают
// штрихи и не оставляют за ними «призраков».
shader_type spatial;
#include "res://addons/terra_water/shaders/engine_features.gdshaderinc"
#ifdef MARINER_ENGINE
render_mode blend_mix, depth_draw_never, cull_disabled, skip_vertex_transform, ambient_light_disabled, specular_disabled, motion_vectors_transparent;
#else
render_mode blend_mix, depth_draw_never, cull_disabled, skip_vertex_transform, ambient_light_disabled, specular_disabled;
#endif

uniform vec3 fx_sun_col = vec3(1.0);   // Terra: свет - от TerraOcean.light_params (не глобальная униформа)
uniform vec3 fx_sun_dir = vec3(0.3, 0.6, -0.75);
uniform vec3 fx_amb_col = vec3(0.5, 0.55, 0.6);
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;

uniform sampler2D pos_tex : filter_nearest;
uniform sampler2D vel_tex : filter_nearest;
uniform sampler2D order_tex : filter_nearest;     // W25.5: номер частицы экземпляра (сортировка по дальности)
uniform bool use_order = false;
uniform float frame_dt = 0.016;                   // W25.5: с, шаг кадра - прошлое место частицы (векторы движения)
uniform vec3 light_col = vec3(0.8);
uniform float droplet_alpha = 0.85;
uniform vec3 water_tint = vec3(0.86, 0.9, 0.93);   // цвет брызг (пена пресета моря)
uniform float mist_alpha = 0.16;      // (старое: множитель непрозрачности пыли - теперь по оптической толщине)
uniform float wind_speed = 10.0;      // м/с: диффузия облачков пыли
uniform bool mist_volume = false;     // W16/W27.6: пыль рисует объём (SprayVolume) - облачка не рисуются
uniform vec3 mist_box_lo = vec3(-1e9);  // окно объёма пыли (мир): облачко вне него объём не видит - рисуем спрайтом
uniform vec3 mist_box_hi = vec3(1e9);   // (нос Panamax с мостика - в 200+ м, окно объёма - +-96 м у камеры)

const float SHUTTER = 0.02;           // с: выдержка кадра (SprayModel.SHUTTER)
const float LANES = 4.0;              // штрихов в горсти капель
const float MIST_TAU0 = 0.25;
const float MIST_MAX = 6.0;

// WATER_SHIP (Mariner): #include "ship_mask.gdshaderinc" - частицы внутри судна не рисуются; в Terra судна нет
bool ship_masked(vec3 p) {   // Terra: судна нет
	return false;
}
varying float v_alpha;
varying float v_kind;
varying float v_seed;
varying vec3 v_world;
varying vec2 v_stretch;     // пыль: вытянутость (длина / ширина) - рисунок прожилками вдоль хода
varying float v_age;        // пыль: доля жизни 0..1 (рисунок живёт, край разъедается)

void vertex() {
	int id = INSTANCE_ID;
	if (use_order) {
		id = int(texelFetch(order_tex, ivec2(id % 256, id / 256), 0).r + 0.5);
	}
	ivec2 px = ivec2(id % 256, id / 256);
	vec4 pa = texelFetch(pos_tex, px, 0);
	vec4 va = texelFetch(vel_tex, px, 0);
#ifdef MARINER_ENGINE
	if (PREVIOUS_FRAME) {
		pa.xyz -= va.xyz * frame_dt;     // E1: место прошлого кадра (VIEW_MATRIX здесь - прошлого кадра)
		pa.w -= frame_dt;
	}
#endif
	if (pa.w < 0.0) {
		VERTEX = vec3(0.0, 0.0, 2.0);   // за камерой - отсекается
		v_alpha = 0.0;
		v_age = 0.0;
		v_kind = 0.0;
		v_seed = 0.0;
		v_world = vec3(0.0);
		v_stretch = vec2(1.0);
		v_age = 0.0;
	} else {
		float kind = floor(va.w / 1000.0);
		float size = va.w - kind * 1000.0;
		vec3 pos = pa.xyz;
		vec3 to_cam = normalize(CAMERA_POSITION_WORLD - pos);
		// мир на пиксель на этой дальности: тонкие капли не меньше ~1.5 px, прозрачность - по покрытию
		float dist = max(length(CAMERA_POSITION_WORLD - pos), 0.1);
		float px_w = 2.0 * dist / (PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y);
		vec3 world;
		float sp = length(va.xyz);
		vec3 axis = sp > 0.01 ? va.xyz / sp : vec3(0.0, 1.0, 0.0);
		vec3 side = cross(axis, to_cam);
		side = length(side) > 1e-4 ? normalize(side) : vec3(1.0, 0.0, 0.0);
		vec3 up_s = normalize(cross(to_cam, side));     // ось хода в плоскости экрана
		v_stretch = vec2(1.0);
		if (kind > 0.5 && kind < 2.5) {
			float life = kind > 1.5 ? 2.5 : 9.0;   // SprayModel.life
			float kd = 0.08 + 0.004 * wind_speed * wind_speed;
			float s0 = size;
			float s = min(sqrt(s0 * s0 + 2.0 * kd * pa.w), MIST_MAX);
			float tau = MIST_TAU0 * s0 * s0 / (s * s);
			float s_min = px_w * 2.0;
			float cover_m = s < s_min ? (s / s_min) * (s / s_min) : 1.0;
			s = max(s, s_min);
			// вытянуто по ходу (ветру): чем быстрее, тем длиннее (до 3 раз)
			float el = 1.0 + min(sp / 6.0, 2.0) * length(cross(axis, to_cam));
			world = pos + side * VERTEX.x * s * 0.7 + up_s * VERTEX.y * s * 0.7 * el;
			v_stretch = vec2(1.0, el);
			// у камеры (< 2-6 м) облачко гаснет: иначе оно закрывает пол-экрана мутным кругом
			float near_k = smoothstep(2.0, 6.0, dist);
			// рождение не мгновенное: крупное облачко проявляется дольше (0.15 с + 0.15 с на метр)
			v_alpha = (1.0 - exp(-tau)) * smoothstep(0.0, 0.15 + 0.15 * s0, pa.w) * (1.0 - smoothstep(0.75 * life, life, pa.w)) * cover_m * near_k;
			v_age = clamp(pa.w / life, 0.0, 1.0);
			bool in_vol = all(greaterThan(pos, mist_box_lo)) && all(lessThan(pos, mist_box_hi));
			v_alpha *= (mist_volume && in_vol) ? 0.0 : 1.0;
		} else if (kind > 2.5) {
			// срыв с гребня: тонкая полоса по ходу
			// SB4.2 (видео 06.11, ветер 75 м/с: серые полосы через весь кадр): длина - не больше 1.5 м
			float len = max(min(sp * 0.12, 1.5) + size, px_w * 2.0);
			float w = size * 0.12;
			float w_min = px_w * 0.75;
			float cover = w < w_min ? w / w_min : 1.0;
			w = max(w, w_min);
			world = pos + side * VERTEX.x * w + axis * VERTEX.y * len;
			v_alpha = 0.55 * smoothstep(0.0, 0.1, pa.w) * (1.0 - smoothstep(0.9, 1.4, pa.w)) * cover;
		} else {
			// горсть капель: штрих длиной скорость x выдержка; горсть редеет, разлетаясь
			float len = max(min(sp * SHUTTER, 0.8) + size * 0.15, px_w * 1.5);
			float w = size * 0.25;
			float w_min = px_w * 0.75 * LANES;     // каждый из LANES штрихов - не уже 1.5 px
			float cover = w < w_min ? w / w_min : 1.0;
			w = max(w, w_min);
			world = pos + side * VERTEX.x * w + axis * VERTEX.y * len;
			v_alpha = droplet_alpha * smoothstep(0.0, 0.1, pa.w) * (1.0 - clamp(pa.w / 5.0, 0.0, 1.0)) * cover;
		}
		v_kind = kind;
		v_seed = fract(float(id) * 0.6180339);
		v_world = world;
		VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
		NORMAL = vec3(0.0, 0.0, 1.0);
	}
}

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash12(i), hash12(i + vec2(1, 0)), f.x), mix(hash12(i + vec2(0, 1)), hash12(i + vec2(1, 1)), f.x), f.y);
}

// «пена»: края клеток Вороного (как рисунок пены на воде) - 1 на стенках ячеек, 0 в середине
float foam_cells(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	float d1 = 8.0;
	float d2 = 8.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 g = vec2(float(x), float(y));
			vec2 o = vec2(hash12(i + g), hash12(i + g + 17.3));
			float d = length(g + o - f);
			if (d < d1) {
				d2 = d1;
				d1 = d;
			} else if (d < d2) {
				d2 = d;
			}
		}
	}
	return 1.0 - smoothstep(0.0, 0.35, d2 - d1);
}

float hg(float c, float g) {
	float g2 = g * g;
	return (1.0 - g2) / (4.0 * PI * pow(max(1.0 + g2 - 2.0 * g * c, 1e-4), 1.5));
}

void fragment() {
	if (v_alpha <= 0.001 || ship_masked((INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz)) {
		discard;
	}
	vec2 q = UV * 2.0 - 1.0;
	float r = dot(q, q);
	float a;
	if (v_kind > 0.5 && v_kind < 2.5) {
		// облачко пыли: рисунок как у пены на волне - ячейки (клетки Вороного) и прожилки вдоль хода; рисунок живёт
		// (поворот и сдвиг по возрасту), с возрастом порог растёт - облачко разъедается на нити и тает, а не гаснет
		// ровным диском
		float ang = v_seed * 6.2832 + v_age * 1.6;
		mat2 rot = mat2(vec2(cos(ang), sin(ang)), vec2(-sin(ang), cos(ang)));
		vec2 nq = rot * vec2(q.x * 2.2, q.y * 2.2 / v_stretch.y) + vec2(v_seed * 37.0, v_seed * 91.0) + v_age * vec2(0.7, 1.9);
		float n = vnoise(nq) * 0.6 + vnoise(nq * vec2(2.7, 1.2)) * 0.4;
		float cells = foam_cells(nq * 1.7 + vec2(v_age * 0.9, 0.0));
		float pat = mix(n, cells, 0.55);
		float shape = (1.0 - r) * (0.3 + pat * 1.2) - 0.1 - v_age * 0.35;
		a = smoothstep(0.0, 0.5, shape);
	} else if (v_kind > 2.5) {
		a = (1.0 - smoothstep(0.2, 1.0, abs(q.x))) * (1.0 - smoothstep(0.3, 1.0, abs(q.y)));
	} else {
		// горсть капель: LANES тонких штрихов с разным сдвигом и длиной (зерно частицы)
		a = 0.0;
		for (float l = 0.0; l < LANES; l += 1.0) {
			float h1 = fract(v_seed * 13.7 + l * 0.618);
			float cx = (h1 * 2.0 - 1.0) * 0.75;
			float h3 = fract(v_seed * 29.1 + l * 0.732);
			float h4 = hash12(vec2(v_seed * 97.0, l * 7.1 + 3.0));
			// каждая капля - свой короткий вытянутый овал вразброс по горсти: ровные штрихи во всю длину читались
			// вблизи пучком белых палочек (кадр ПК 01.01)
			float hw = (0.55 + 0.45 * h3) / LANES;
			float hl = 0.22 + 0.2 * h1;
			vec2 e = vec2((q.x - cx) / hw, (q.y - (h4 * 2.0 - 1.0) * (1.0 - hl)) / hl);
			a = max(a, 1.0 - smoothstep(0.25, 1.0, dot(e, e)));
		}
	}
	// мягко о геометрию: гаснет, подходя к поверхности за частицей
	float d = texture(depth_tex, SCREEN_UV).r;
	vec4 vp = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, d, 1.0);
	float scene_z = -vp.z / vp.w;
	float mist = v_kind > 0.5 && v_kind < 2.5 ? 1.0 : 0.0;
	float soft = clamp((scene_z - (-VERTEX.z)) / (mist > 0.5 ? 1.5 : 0.15), 0.0, 1.0);
	vec3 vdir = normalize(v_world - CAMERA_POSITION_WORLD);
	float cth = dot(vdir, normalize(fx_sun_dir));
	vec3 base = water_tint * light_col / 0.8;
	ALBEDO = base;
	NORMAL = vec3(0.0, 0.0, 1.0);
	if (mist > 0.5) {
		// пыль: рассеянный свет (небо) + светило (light()) с сильным рассеянием вперёд; по солнцу - тусклая и прозрачнее
		float ph = hg(cth, 0.7) * 4.0 * PI;
		// водяная пыль - многократное рассеяние: светлая со всех сторон (небо отовсюду), не серый дым
		EMISSION = base * fx_amb_col * 1.4;
		ALPHA = clamp(a * v_alpha * soft * mix(0.55, 1.0, clamp(ph / 3.0, 0.0, 1.0)), 0.0, 1.0);
	} else {
		// капли: прозрачные сферы - отражение неба и блик светила (на просвет - ярче, light()), в массе белые
		EMISSION = base * fx_amb_col * 1.15;
		ALPHA = clamp(a * v_alpha * soft, 0.0, 1.0);
	}
}

// W25.5: свет светила с тенью (ATTENUATION) и фазой рассеяния (как было в fragment по fx_sun_col; LIGHT_COLOR / PI -
// как у воды): пыль - Хеньи-Гринстейн g 0.7, капли - g 0.45 на 70 %
void light() {
	float c = dot(-VIEW, LIGHT);
	float k;
	if (v_kind > 0.5 && v_kind < 2.5) {
		k = 0.35 + 0.3 * hg(c, 0.7) * 4.0 * PI;     // многократное рассеяние + вперёд
	} else {
		k = 0.2 + 0.4 * mix(1.0, hg(c, 0.45) * 4.0 * PI, 0.7);
	}
	DIFFUSE_LIGHT += LIGHT_COLOR / PI * ATTENUATION * k;
}
