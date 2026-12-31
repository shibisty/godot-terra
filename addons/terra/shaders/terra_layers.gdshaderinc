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
void terra_tile(int sl, vec2 c, vec2 dx, vec2 dy, vec2 o, vec2 of, float far, out vec4 a, out vec4 nn) {
	// строка 0 картинки — V 1 (запекание), поэтому v = 1 − V
	vec2 s = vec2(1.0, -1.0) / terra_layer_tile[sl];
	c *= s;
	dx *= s;
	dy *= s;
	vec2 uv = c + vec2(o.x, -o.y);
	a = textureGrad(terra_layer_a, vec3(uv, float(sl)), dx, dy);
	nn = textureGrad(terra_layer_n, vec3(uv, float(sl)), dx, dy);
	if (far > 0.001) {
		const float K = TERRA_FAR_K;
		vec2 u2 = c * K + vec2(of.x, -of.y) + vec2(0.37, 0.61);
		a = mix(a, textureGrad(terra_layer_a, vec3(u2, float(sl)), dx * K, dy * K), far * 0.6);
		nn = mix(nn, textureGrad(terra_layer_n, vec3(u2, float(sl)), dx * K, dy * K), far * 0.6);
	}
	// мелкие уровни: прибавляются, пока пиксель меньше текселя уровня крупнее (дальше их мип-уровни — ровно ноль)
	int first = terra_det_first[sl];
	float px = max(length(dx), length(dy)) * float(textureSize(terra_layer_a, 0).x);
	if (first < 0 || px > 1.0) {
		return;
	}
	int m = terra_det_mask[sl];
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
}

// Слой sl в точке: p — место от камеры, м, px и py — его производные по экрану; w — доли проекций: сверху (U = x, V = z),
// сбоку вдоль x (U = z, V = высота), сбоку вдоль z (U = x, V = высота). Нормаль плитки — наклон высоты вдоль U и V,
// поэтому каждая проекция прибавляет её по своим осям мира: на стене и на своде рельеф материала освещён верно.
TerraSurf terra_baked(int sl, vec3 p, vec3 px, vec3 py, vec3 w, float far) {
	vec3 o = terra_layer_org[sl];
	vec3 of = terra_layer_orgf[sl];
	vec4 a = vec4(0.0);
	vec4 nn = vec4(0.0);
	vec3 nd = vec3(0.0);
	vec4 a1;
	vec4 n1;
	if (w.x > 0.001) {
		terra_tile(sl, p.xz, px.xz, py.xz, o.xz, of.xz, far, a1, n1);
		a += a1 * w.x;
		nn += n1 * w.x;
		nd += vec3(n1.r * 2.0 - 1.0, 0.0, n1.g * 2.0 - 1.0) * w.x;
	}
	if (w.y > 0.001) {
		terra_tile(sl, p.zy, px.zy, py.zy, o.zy, of.zy, far, a1, n1);
		a += a1 * w.y;
		nn += n1 * w.y;
		nd += vec3(0.0, n1.g * 2.0 - 1.0, n1.r * 2.0 - 1.0) * w.y;
	}
	if (w.z > 0.001) {
		terra_tile(sl, p.xy, px.xy, py.xy, o.xy, of.xy, far, a1, n1);
		a += a1 * w.z;
		nn += n1 * w.z;
		nd += vec3(n1.r * 2.0 - 1.0, n1.g * 2.0 - 1.0, 0.0) * w.z;
	}
	TerraSurf r;
	// цвет в карте — sRGB; в линейный переводится здесь, после фильтра: подсказку source_color у массива текстур
	// Compatibility не выполняет (цвет слоёв выходил светлее, чем в материале), а так оба рендерера считают одинаково
	// (ДОПУЩЕНИЕ: фильтр по значениям sRGB, а не линейным, — на мелких контрастных деталях вдали чуть темнее)
	r.albedo = mix(a.rgb / 12.92, pow((a.rgb + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), a.rgb));
	r.h = a.a;
	r.nd = nd;
	r.rough = nn.b;
	r.ao = nn.a;
	r.poro = terra_layer_poro[sl];
	return r;
}

TerraSurf terra_surf_mix(TerraSurf a, TerraSurf b, float t) {
	TerraSurf r;
	r.albedo = mix(a.albedo, b.albedo, t);
	r.h = mix(a.h, b.h, t);
	r.nd = mix(a.nd, b.nd, t);
	r.rough = mix(a.rough, b.rough, t);
	r.ao = mix(a.ao, b.ao, t);
	r.poro = mix(a.poro, b.poro, t);
	return r;
}

// Основа + накладка по доле. Смешивание по высоте материала: накладка сначала проступает там, где она выше (камни
// над грязью), полоса перехода 0.2 (ДОПУЩЕНИЕ).
TerraSurf terra_height_blend(TerraSurf sb, TerraSurf so, float bl) {
	float ha = sb.h * 0.5 + (1.0 - bl);
	float hb = so.h * 0.5 + bl;
	float m = max(ha, hb) - 0.2;
	float wa = max(ha - m, 0.0);
	float wb = max(hb - m, 0.0);
	return terra_surf_mix(sb, so, wb / (wa + wb));
}

// id слоя из слова → номер в массивах: «авто» и слой, которого больше нет в списке, — основной; −1 — временный материал
int terra_slot_of(int id) {
	int sl = id < 63 ? terra_layer_slot[id] : -1;
	return sl < 0 ? terra_layer_base : sl;
}

// Слои в точке поверхности. p — локальные xz (карта слоёв), lvn — уровень карты слоёв не мельче пикселя; r — место от
// камеры (varying, посчитанный в вершине), rx и ry — его производные по экрану.
// col, rough, ao, n (нормаль в мире) — на входе временный материал и геометрия, на выходе — слои;
// h, poro — высота и пористость материала (для состояний).
// Карта слоёв — по столбу: стена и свод под землёй берут слой, покрашенный над ними (ДОПУЩЕНИЕ).
void terra_layers(vec2 p, int lvn, vec3 r, vec3 rx, vec3 ry, inout vec3 col, inout float rough, inout float ao, inout vec3 n, inout float h, inout float poro) {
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
	// разные слои вокруг пикселя (до 8: основа и накладка четырёх слов) считаются по разу
	bool one = cw.x == cw.y && cw.x == cw.z && cw.x == cw.w;
	int nw = one ? 1 : 4;
	int wb[4];
	int wo[4];
	float wl[4];
	int us[8];
	TerraSurf ss[8];
	int un = 0;
	for (int k = 0; k < nw; k++) {
		int c = int(cw[k] + 0.5);
		float bl = float((c >> 12) & 255) / 255.0;
		int sb = terra_slot_of(c & 63);
		int so = terra_slot_of((c >> 6) & 63);
		if (bl <= 0.0) {
			so = sb;
		}
		wl[k] = bl;
		for (int pass = 0; pass < 2; pass++) {
			int sl = pass == 0 ? sb : so;
			int at = -1;
			for (int u = 0; u < un; u++) {
				if (us[u] == sl) {
					at = u;
				}
			}
			if (at < 0) {
				at = un;
				us[un] = sl;
				un++;
			}
			if (pass == 0) {
				wb[k] = at;
			} else {
				wo[k] = at;
			}
		}
	}
	for (int u = 0; u < un; u++) {
		if (us[u] < 0) {
			ss[u].albedo = col;
			ss[u].h = 0.5;
			ss[u].nd = vec3(0.0);
			ss[u].rough = rough;
			ss[u].ao = 1.0;
			ss[u].poro = poro;
		} else {
			ss[u] = terra_baked(us[u], r, rx, ry, w, far);
		}
	}
	TerraSurf sf;
	if (one) {
		sf = wb[0] == wo[0] ? ss[wb[0]] : terra_height_blend(ss[wb[0]], ss[wo[0]], wl[0]);
	} else {
		TerraSurf w4[4];
		for (int k = 0; k < 4; k++) {
			w4[k] = wb[k] == wo[k] ? ss[wb[k]] : terra_height_blend(ss[wb[k]], ss[wo[k]], wl[k]);
		}
		sf = terra_surf_mix(terra_surf_mix(w4[0], w4[1], cf.x), terra_surf_mix(w4[2], w4[3], cf.x), cf.y);
	}
	col = sf.albedo;
	rough = sf.rough;
	ao = sf.ao;
	h = sf.h;
	poro = sf.poro;
	// отклонение — в плоскость поверхности; длина нормали плитки 1, отсюда доля вдоль n
	vec3 d = sf.nd - n * dot(sf.nd, n);
	n = normalize(d + n * max(sqrt(max(0.0, 1.0 - dot(d, d))), 0.05));
}
