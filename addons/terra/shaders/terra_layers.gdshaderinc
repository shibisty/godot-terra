// T5: материал земли, общий для рельефа (terra_land.gdshader) и кусков объёма (terra_voxel.gdshader): слои материалов —
// запечённые карты с каскадом мелких уровней (TerraLayerBake), выбор по карте слоёв тайлов (terra_control). Поверхность
// любая — рельеф, стена, свод: плитка кладётся сверху (по xz), на крутом — сбоку, по двум осям.

#include "res://addons/terra/shaders/terra_height.gdshaderinc"

uniform vec4 terra_cam = vec4(0.0);            // камера: x, y, z (локальные м), высота над землёй
uniform float terra_spacing0 = 1.0;
uniform vec2 terra_origin_mod = vec2(0.0);     // начало координат мира по модулю 8192 (узор не едет при сдвиге)
uniform float origin_y = 0.0;

uniform bool terra_layers_on = false;
// Без анизотропной фильтрации: с ней и выборкой внутри ветвей программный рендер сервера давал чёрные точки по границам
// ячеек карты слоёв; на видеокарте не проверено.
uniform sampler2DArray terra_layer_a : filter_linear_mipmap, repeat_enable;   // цвет + высота
uniform sampler2DArray terra_layer_n : filter_linear_mipmap, repeat_enable;   // нормаль xy, шероховатость, затенение
uniform int terra_layer_slot[64];          // id слоя → номер в массивах, −1 — нет (рисуется «авто»)
uniform float terra_layer_tile[64];        // номер в массивах → размер плитки, м
// Место камеры в плитке каждого слоя (x, высота, z; доли плитки, 0…1) — считает TerraRenderer в double: координаты
// узора — смещение от камеры плюс это место. Так вблизи хватает точности и за километры от начала координат (у float
// на 4 км шаг 0.5 мм — тексель мельчайшего уровня 0.06 мм). terra_layer_orgf — то же для крупной копии плитки вдали.
uniform vec3 terra_layer_org[64];
uniform vec3 terra_layer_orgf[64];
uniform float terra_layer_poro[64];        // номер в массивах → средняя пористость материала (ДОПУЩЕНИЕ: одна на слой)
uniform int terra_layer_base = -1;         // основной слой (номер в массивах): материал непокрашенной земли; −1 — нет
// мелкие уровни: деталь вокруг 128/255, плитка в 8 и 64 раза мельче основной
uniform sampler2DArray terra_det_a : filter_linear_mipmap, repeat_enable;
uniform sampler2DArray terra_det_n : filter_linear_mipmap, repeat_enable;
uniform sampler2DArray terra_det_m : filter_linear_mipmap, repeat_enable;     // вид поверхности: 0 — первый, 1 — второй
uniform int terra_det_first[64];           // номер в массивах → первый мелкий уровень в terra_det_*, −1 — нет
uniform int terra_det_mask[64];            // номер в массивах → слой terra_det_m, −1 — вид поверхности один
// Свои состояния материалов (TerraLayerStates): карта состояния = сухая × k + прибавка вокруг 128/255 (хранится
// половина); в A — при каком количестве место меняется: в terra_st_a — пока состояние растёт, в terra_st_n — на спаде.
uniform sampler2DArray terra_st_a : filter_linear_mipmap, repeat_enable;      // цвет
uniform sampler2DArray terra_st_n : filter_linear_mipmap, repeat_enable;      // нормаль xy, шероховатость
uniform ivec4 terra_st_slot[64];           // номер в массивах → мокро, сухо, лёд, снег: слой terra_st_*, −1 — нет
uniform vec4 terra_st_k[32];               // k цвета, нормали, шероховатости; полуширина перехода
uniform vec2 terra_st_th[32];              // среднее количество, при котором место меняется: рост, спад
const int TERRA_DET_LEVELS = 2;            // TerraLayerBake.LEVELS
const float TERRA_DET_STEP = 8.0;          // TerraLayerBake.STEP

// целочисленный хеш клетки (вход — целые координаты из floor): fract(sin(…)) на NVIDIA при больших аргументах теряет
// точность — шум складывался в ступенчатые квадраты (кадры ПК 19.12)
float hash2(vec2 p) {
	uvec2 q = uvec2(ivec2(p));
	uint h = q.x * 1597334677u ^ q.y * 3812015801u;
	h ^= h >> 16u;
	h *= 2246822519u;
	h ^= h >> 13u;
	h *= 3266489917u;
	h ^= h >> 16u;
	return float(h) * (1.0 / 4294967295.0);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash2(i), hash2(i + vec2(1.0, 0.0)), f.x), mix(hash2(i + vec2(0.0, 1.0)), hash2(i + vec2(1.0)), f.x), f.y);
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

// Временный материал (мир без слоёв, слой без карт): трава — сухая трава по шуму, скала по уклону. Узор — по q.
vec3 terra_plain(vec2 q, float slope, out float n1, out float n2) {
	n1 = fbm(q * 0.013);
	n2 = fbm(q * 0.11);
	vec3 grass = mix(vec3(0.20, 0.30, 0.10), vec3(0.42, 0.38, 0.20), smoothstep(0.35, 0.7, n1));
	grass *= 0.85 + 0.3 * n2;
	vec3 rock = vec3(0.42, 0.40, 0.37) * (0.8 + 0.4 * n2);
	return mix(grass, rock, smoothstep(0.22, 0.32, slope + (n2 - 0.5) * 0.08));
}

#include "res://addons/terra/shaders/terra_states.gdshaderinc"

TerraOwn terra_own_none() {
	TerraOwn own;
	own.w = vec4(0.0);
	own.snow = vec4(0.0);
	own.snd = vec3(0.0);
	own.srough = 0.0;
	return own;
}

struct TerraSurf {
	vec3 albedo;
	float h;
	vec3 nd;        // отклонение нормали от нормали поверхности, в мире (лежит в плоскости поверхности)
	float rough;
	float ao;
	float poro;     // пористость: насколько темнеет мокрым
};

// Одна проекция слоя sl: c — координаты U, V в метрах от камеры, dx, dy — их производные по экрану, o и of — место
// камеры в плитке (terra_layer_org, terra_layer_orgf) по тем же осям.
// Производные считаются один раз до ветвлений: выборка внутри ветвей без них берёт случайный мип — тёмные волоски по
// границам ячеек карты слоёв.
// far 0…1 — дальность: к плитке подмешивается она же в другом масштабе (× 3.53, со сдвигом) — повтор плитки 4 м по
// всей земле меньше бросается в глаза (ДОПУЩЕНИЕ: приём, не модель; доля до 0.6).
const float TERRA_FAR_K = 0.283;      // как TerraRenderer.FAR_K

// Своё состояние st слоя в точке плитки uv (u2, far — крупная копия и её доля, как в terra_tile): amount — сколько его
// здесь, trend — куда идёт. a, nn — сухие карты; на выходе — карты состояния, возвращает покрытие.
float terra_own_state(int st, vec2 uv, vec2 u2, vec2 dx, vec2 dy, float amount, float trend, float far, TerraWx x, inout vec4 a, inout vec4 nn) {
	vec4 sa = textureGrad(terra_st_a, vec3(uv, float(st)), dx, dy);
	vec4 sn = textureGrad(terra_st_n, vec3(uv, float(st)), dx, dy);
	if (far > 0.001) {
		sa = mix(sa, textureGrad(terra_st_a, vec3(u2, float(st)), dx * TERRA_FAR_K, dy * TERRA_FAR_K), far * 0.6);
		sn = mix(sn, textureGrad(terra_st_n, vec3(u2, float(st)), dx * TERRA_FAR_K, dy * TERRA_FAR_K), far * 0.6);
	}
	vec4 k = terra_st_k[st];
	float up = trend * 0.5 + 0.5;
	float th = mix(mix(sn.a, sa.a, up), mix(terra_st_th[st].y, terra_st_th[st].x, up), 0.85 * x.far) + x.place * 0.5;
	th = clamp(th, k.w, 1.0 - k.w);
	a.rgb = clamp(a.rgb * k.x + (sa.rgb - 128.0 / 255.0) * 2.0, vec3(0.0), vec3(1.0));
	nn.xyz = clamp(vec3((nn.xy - 0.5) * k.y + 0.5, nn.z * k.z) + (sn.xyz - 128.0 / 255.0) * 2.0, vec3(0.0), vec3(1.0));
	return smoothstep(th - k.w, th + k.w, amount);
}

// snow, snow_n — свой снег слоя: карты и покрытие (snow.a); снег ложится после луж, поэтому отдельно.
void terra_tile(int sl, vec2 c, vec2 dx, vec2 dy, vec2 o, vec2 of, float far, TerraWx x, out vec4 a, out vec4 nn, out vec4 snow, out vec4 snow_n) {
	snow = vec4(0.0);
	snow_n = vec4(0.0);
	// строка 0 картинки — V 1 (запекание), поэтому v = 1 − V
	vec2 s = vec2(1.0, -1.0) / terra_layer_tile[sl];
	c *= s;
	dx *= s;
	dy *= s;
	vec2 uv = c + vec2(o.x, -o.y);
	a = textureGrad(terra_layer_a, vec3(uv, float(sl)), dx, dy);
	nn = textureGrad(terra_layer_n, vec3(uv, float(sl)), dx, dy);
	const float K = TERRA_FAR_K;
	vec2 u2 = c * K + vec2(of.x, -of.y) + vec2(0.37, 0.61);
	if (far > 0.001) {
		a = mix(a, textureGrad(terra_layer_a, vec3(u2, float(sl)), dx * K, dy * K), far * 0.6);
		nn = mix(nn, textureGrad(terra_layer_n, vec3(u2, float(sl)), dx * K, dy * K), far * 0.6);
	}
	// мелкие уровни: прибавляются, пока пиксель меньше текселя уровня крупнее (дальше их мип-уровни — ровно ноль)
	int first = terra_det_first[sl];
	float px = max(length(dx), length(dy)) * float(textureSize(terra_layer_a, 0).x);
	if (first < 0) {
		px = 2.0;
	}
	int m = px > 1.0 ? -1 : terra_det_mask[sl];
	float kind = m < 0 ? 0.0 : smoothstep(0.35, 0.65, textureLod(terra_det_m, vec3(uv, float(m)), 0.0).r);
	float k = TERRA_DET_STEP;
	for (int i = 0; i < TERRA_DET_LEVELS && px <= 1.0; i++) {
		vec2 ud = uv * k + vec2(0.13, 0.29) * float(i + 1);
		for (int t = 0; t < 2; t++) {
			float w = t == 0 ? 1.0 - kind : kind;
			if (w > 0.004) {
				float at = float(first + t * TERRA_DET_LEVELS + i);
				a += (textureGrad(terra_det_a, vec3(ud, at), dx * k, dy * k) - 128.0 / 255.0) * w;
				nn += (textureGrad(terra_det_n, vec3(ud, at), dx * k, dy * k) - 128.0 / 255.0) * w;
			}
		}
		k *= TERRA_DET_STEP;
		px *= TERRA_DET_STEP;
	}
	a = clamp(a, vec4(0.0), vec4(1.0));
	nn = clamp(nn, vec4(0.0), vec4(1.0));
	if (!terra_wx_on) {
		return;
	}
	ivec4 st = terra_st_slot[sl];
	if (st.w >= 0 && x.s.w > 0.001) {
		snow = a;
		snow_n = nn;
		snow.a = terra_own_state(st.w, uv, u2, dx, dy, x.s.w, terra_wx_trend.w, far, x, snow, snow_n);
	}
	for (int i = 0; i < 3; i++) {
		if (st[i] >= 0 && x.s[i] > 0.001) {
			vec4 a2 = a;
			vec4 n2 = nn;
			float v = terra_own_state(st[i], uv, u2, dx, dy, x.s[i], terra_wx_trend[i], far, x, a2, n2);
			a = mix(a, a2, v);
			nn = mix(nn, n2, v);
		}
	}
}

vec3 terra_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}

// Слой sl в точке: p — место от камеры, м, px и py — его производные по экрану; w — доли проекций: сверху (U = x, V = z),
// сбоку вдоль x (U = z, V = высота), сбоку вдоль z (U = x, V = высота). Нормаль плитки — наклон высоты вдоль U и V,
// поэтому каждая проекция прибавляет её по своим осям мира: на стене и на своде рельеф материала освещён верно.
TerraSurf terra_baked(int sl, vec3 p, vec3 px, vec3 py, vec3 w, float far, TerraWx x, float v, inout TerraOwn own) {
	vec3 o = terra_layer_org[sl];
	vec3 of = terra_layer_orgf[sl];
	vec4 a = vec4(0.0);
	vec4 nn = vec4(0.0);
	vec3 nd = vec3(0.0);
	vec4 a1;
	vec4 n1;
	vec4 s1;
	vec4 m1;
	if (w.x > 0.001) {
		terra_tile(sl, p.xz, px.xz, py.xz, o.xz, of.xz, far, x, a1, n1, s1, m1);
		a += a1 * w.x;
		nn += n1 * w.x;
		nd += vec3(n1.r * 2.0 - 1.0, 0.0, n1.g * 2.0 - 1.0) * w.x;
		if (s1.a > 0.0) {
			own.snow += vec4(terra_linear(s1.rgb) * s1.a, s1.a) * (w.x * v);
			own.srough += m1.b * s1.a * w.x * v;
			own.snd += vec3(m1.r * 2.0 - 1.0, 0.0, m1.g * 2.0 - 1.0) * (s1.a * w.x * v);
		}
	}
	if (w.y > 0.001) {
		terra_tile(sl, p.zy, px.zy, py.zy, o.zy, of.zy, far, x, a1, n1, s1, m1);
		a += a1 * w.y;
		nn += n1 * w.y;
		nd += vec3(0.0, n1.g * 2.0 - 1.0, n1.r * 2.0 - 1.0) * w.y;
		if (s1.a > 0.0) {
			own.snow += vec4(terra_linear(s1.rgb) * s1.a, s1.a) * (w.y * v);
			own.srough += m1.b * s1.a * w.y * v;
			own.snd += vec3(0.0, m1.g * 2.0 - 1.0, m1.r * 2.0 - 1.0) * (s1.a * w.y * v);
		}
	}
	if (w.z > 0.001) {
		terra_tile(sl, p.xy, px.xy, py.xy, o.xy, of.xy, far, x, a1, n1, s1, m1);
		a += a1 * w.z;
		nn += n1 * w.z;
		nd += vec3(n1.r * 2.0 - 1.0, n1.g * 2.0 - 1.0, 0.0) * w.z;
		if (s1.a > 0.0) {
			own.snow += vec4(terra_linear(s1.rgb) * s1.a, s1.a) * (w.z * v);
			own.srough += m1.b * s1.a * w.z * v;
			own.snd += vec3(m1.r * 2.0 - 1.0, m1.g * 2.0 - 1.0, 0.0) * (s1.a * w.z * v);
		}
	}
	TerraSurf r;
	// цвет в карте — sRGB; в линейный переводится здесь, после фильтра: подсказку source_color у массива текстур
	// Compatibility не выполняет (цвет слоёв выходил светлее, чем в материале), а так оба рендерера считают одинаково
	// (ДОПУЩЕНИЕ: фильтр по значениям sRGB, а не линейным, — на мелких контрастных деталях вдали чуть темнее)
	r.albedo = terra_linear(a.rgb);
	r.h = a.a;
	r.nd = nd;
	r.rough = nn.b;
	r.ao = nn.a;
	r.poro = terra_layer_poro[sl];
	return r;
}

// Высота материала слоя в точке — одна выборка основной карты на проекцию, без мелких уровней и дальней копии: ею
// решается, какие слои здесь видны (ДОПУЩЕНИЕ: край слоёв повторяет основную карту, 4 мм, мельче — нет).
float terra_baked_h(int sl, vec3 p, vec3 px, vec3 py, vec3 w) {
	vec3 o = terra_layer_org[sl] * vec3(1.0, -1.0, 1.0);
	vec2 s = vec2(1.0, -1.0) / terra_layer_tile[sl];
	float z = float(sl);
	float h = 0.0;
	if (w.x > 0.001) {
		h += textureGrad(terra_layer_a, vec3(p.xz * s + o.xz * vec2(1.0, -1.0), z), px.xz * s, py.xz * s).a * w.x;
	}
	if (w.y > 0.001) {
		h += textureGrad(terra_layer_a, vec3(p.zy * s + o.zy, z), px.zy * s, py.zy * s).a * w.y;
	}
	if (w.z > 0.001) {
		h += textureGrad(terra_layer_a, vec3(p.xy * s + o.xy, z), px.xy * s, py.xy * s).a * w.z;
	}
	return h;
}

// id слоя из слова → номер в массивах: «авто» и слой, которого больше нет в списке, — основной; −1 — временный материал
int terra_slot_of(int id) {
	int sl = id < 63 ? terra_layer_slot[id] : -1;
	return sl < 0 ? terra_layer_base : sl;
}

bool terra_is_auto(int id) {
	return id >= 63 || terra_layer_slot[id] < 0;
}

const int TERRA_US = 8;                 // разных слоёв вокруг пикселя
const float TERRA_BLEND = 0.2;          // полоса перехода по высоте материала (ДОПУЩЕНИЕ)

// Прибавить слою sl долю v (список слоёв вокруг пикселя; девятый и дальше — к последнему).
void terra_us_add(inout int us[TERRA_US], inout float am[TERRA_US], inout int un, int sl, float v) {
	if (v <= 0.0) {
		return;
	}
	for (int u = 0; u < un; u++) {
		if (us[u] == sl) {
			am[u] += v;
			return;
		}
	}
	int at = min(un, TERRA_US - 1);
	if (at == un) {
		us[at] = sl;
		am[at] = 0.0;
		un++;
	}
	am[at] += v;
}

// Слои в точке поверхности. p — локальные xz (карта слоёв), lvn — уровень карты слоёв не мельче пикселя; r — место от
// камеры (varying, посчитанный в вершине), rx и ry — его производные по экрану.
// col, rough, ao, n (нормаль в мире) — на входе временный материал и геометрия, на выходе — слои;
// h, poro — высота и пористость материала (для состояний); x — состояния в точке, own — что слои нарисовали сами.
// Карта слоёв и правила — по столбу: стена и свод под землёй берут слой земли над ними (ДОПУЩЕНИЕ).
void terra_layers(vec2 p, int lvn, vec3 r, vec3 rx, vec3 ry, inout vec3 col, inout float rough, inout float ao, inout vec3 n, inout float h, inout float poro, TerraWx x, out TerraOwn own) {
	own = terra_own_none();
	vec4 cw;
	vec2 cf;
	// карты слоёв здесь нет (дальний уровень, тайл не загружен) — всё «авто»: при основном слое рисуется он
	if (!terra_control4(p, lvn, cw, cf) && terra_layer_base < 0) {
		return;
	}
	// доли проекций: на крутом (и на стене) — сбоку, на своде — снова по xz; между боковыми осями — плавно
	float side = smoothstep(0.45, 0.7, 1.0 - abs(n.y));
	float sx = smoothstep(0.35, 0.65, n.x * n.x / max(n.x * n.x + n.z * n.z, 1e-6));
	vec3 w = vec3(1.0 - side, side * sx, side * (1.0 - sx));
	float far = smoothstep(25.0, 90.0, length(r));
	// Доли слоёв: слова краски вокруг пикселя, затем — вместо «авто» и слоя, которого больше нет, — слова правил
	// (TerraRules), если они здесь посчитаны, иначе основной слой.
	int us[TERRA_US];
	float am[TERRA_US];
	int un = 0;
	float automatic = 0.0;
	bool one = cw.x == cw.y && cw.x == cw.z && cw.x == cw.w;
	vec4 fw = one ? vec4(1.0, 0.0, 0.0, 0.0) : vec4((1.0 - cf.x) * (1.0 - cf.y), cf.x * (1.0 - cf.y), (1.0 - cf.x) * cf.y, cf.x * cf.y);
	for (int k = 0; k < (one ? 1 : 4); k++) {
		int c = int(cw[k] + 0.5);
		float bl = float((c >> 12) & 255) / 255.0;
		for (int pass = 0; pass < 2; pass++) {
			int id = pass == 0 ? c & 63 : (c >> 6) & 63;
			float v = fw[k] * (pass == 0 ? 1.0 - bl : bl);
			if (terra_is_auto(id)) {
				automatic += v;
			} else {
				terra_us_add(us, am, un, terra_layer_slot[id], v);
			}
		}
	}
	if (automatic > 0.0) {
		vec4 rw;
		vec2 rf;
		if (rules_min_level < terra_levels && terra_rules4(p, lvn, rw, rf)) {
			bool rone = rw.x == rw.y && rw.x == rw.z && rw.x == rw.w;
			fw = rone ? vec4(1.0, 0.0, 0.0, 0.0) : vec4((1.0 - rf.x) * (1.0 - rf.y), rf.x * (1.0 - rf.y), (1.0 - rf.x) * rf.y, rf.x * rf.y);
			for (int k = 0; k < (rone ? 1 : 4); k++) {
				int c = int(rw[k] + 0.5);
				float bl = float((c >> 12) & 255) / 255.0;
				terra_us_add(us, am, un, terra_slot_of(c & 63), automatic * fw[k] * (1.0 - bl));
				terra_us_add(us, am, un, terra_slot_of((c >> 6) & 63), automatic * fw[k] * bl);
			}
		} else {
			terra_us_add(us, am, un, terra_layer_base, automatic);
		}
	}
	// Смешивание по высоте материала: слой проступает там, где он выше (камни над грязью): оценка — доля + высота / 2,
	// виден слой, чья оценка ниже лучшей не больше чем на TERRA_BLEND. Сначала по одной выборке высоты на слой, потом
	// целиком (до 11 выборок) — только видимые: у границы это почти всегда один слой.
	float amax = 0.0;
	for (int u = 0; u < un; u++) {
		amax = max(amax, am[u]);
	}
	int cand = 0;
	for (int u = 0; u < un; u++) {
		// высота 0…1 больше 0.5 не добавит: такой слой не виден при любых высотах
		if (am[u] <= amax - 0.5 - TERRA_BLEND) {
			am[u] = -1.0;
		} else {
			cand++;
		}
	}
	float best = 0.0;
	if (cand > 1) {
		for (int u = 0; u < un; u++) {
			if (am[u] >= 0.0) {
				am[u] += 0.5 * (us[u] < 0 ? 0.5 : terra_baked_h(us[u], r, rx, ry, w));
				best = max(best, am[u]);
			}
		}
	}
	vec3 sc = vec3(0.0);
	vec3 snd = vec3(0.0);
	vec4 sm = vec4(0.0);      // высота, шероховатость, затенение, пористость
	float sw = 0.0;
	for (int u = 0; u < un; u++) {
		float v = cand > 1 ? am[u] - best + TERRA_BLEND : am[u];
		if (am[u] < 0.0 || v <= 0.0) {
			continue;
		}
		if (us[u] < 0) {
			sc += col * v;
			sm += vec4(0.5, rough, 1.0, poro) * v;
		} else {
			TerraSurf t = terra_baked(us[u], r, rx, ry, w, far, x, v, own);
			own.w += vec4(greaterThanEqual(terra_st_slot[us[u]], ivec4(0))) * v;
			sc += t.albedo * v;
			snd += t.nd * v;
			sm += vec4(t.h, t.rough, t.ao, t.poro) * v;
		}
		sw += v;
	}
	own.w /= sw;
	own.snow /= sw;
	own.snd /= sw;
	own.srough /= sw;
	col = sc / sw;
	snd /= sw;
	sm /= sw;
	h = sm.x;
	rough = sm.y;
	ao = sm.z;
	poro = sm.w;
	// отклонение — в плоскость поверхности; длина нормали плитки 1, отсюда доля вдоль n
	vec3 d = snd - n * dot(snd, n);
	n = normalize(d + n * max(sqrt(max(0.0, 1.0 - dot(d, d))), 0.05));
}
