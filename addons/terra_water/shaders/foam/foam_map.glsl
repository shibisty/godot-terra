#[compute]
#version 450
// W21: мировая карта пены (FoamMap) - клип-карта вокруг камеры из LEVELS уровней N x N (тексель 0.5 / 2 / 8 м),
// тороидальная адресация: тексель t хранит мировую клетку origin + posmod(t - origin, N), окно скользит без
// копирования (выборка с repeat сама находит клетку). Один проход = один уровень: r - покрытие (копится, тает
// минутами в шторм), g - «свежесть» (плотная пена буруна/колец, гаснет за секунды).
// Шаг текселя (математика - scripts/ocean/foam_model.gd, один в один):
//   1) перенос полулагранжево: значение берётся в точке p - u*dt из копии карты до шага (prev_map);
//      u = дрейф поверхности (ветровой ~3 % + стоксов, с CPU) + скорость частиц волн ближней сетки;
//      клетка вошла в окно впервые - начальное значение из более крупного уровня;
//   2) таяние exp(-dt/tau), tau - по Бофорту (FoamModel.lifetime) × «Foam persistence»;
//   3) источники: (a) обрушение по сжатию суммарной поверхности - якобиан FFT в текселе + гребни ближней сетки
//      (вертикальное ускорение < -g/2 - гребень рушится), пятнами (шум, плывёт с дрейфом); (b) пена у тел и
//      кильватер из ближней сетки (канал g её вида); (c) всплески (Ocean.splash) - диск свежей пены;
//      (d) срыв ветром с гребня (W18, слабый источник): сжатие наветренного гребня, на долю длины волны по ветру.
//      (e) W24: обрушение по глубине - местная высота волны H ≈ 2η (возвышение гребня FFT + ближней сетки) больше
//      γ·h (γ = 0.78): свежая пена и покрытие; на одной глубине на всё море - «везде мелко» (полоса прибоя - WX8).
//      T1: у острова глубина по месту (карта острова land_tex, P.land; land_depth.gdshaderinc): у берега высота
//      волны FFT (без обмеления) больше γ·h - полоса прибоя; на суше источника нет.
//      SB1 (05.11): обрушение по глубине - от нарисованной высоты волн FFT у берега (fft_eta x land_wave_k, как
//      вершины моря; раньше - высота открытого моря: пена от «невидимых» гребней пятнами по всей отмели), и (a), и
//      (e) в полосе прибоя гаснут по h / d_b (FoamModel.surf_far_weight): там белое - только от волн прибоя.
//   Времена жизни и набор - по воде (солёность, ПАВ; FoamModel.water_foam) - уже в параметрах с CPU.
// FFT в карте периодичен по плитке только как мгновенный триггер; сумма каскадов, шум пятен и перенос дают
// пену без повторов.
// W21 этап 2: (f) крутые гребни волновых частиц (кильватер, кольца вне сетки), дальних колец и длинной волны;
// (g) полоса пены за корпусом источников волн (течение следа, FoamModel.wake_current). Скорость переноса - ещё
// течение следа (вода, увлечённая корпусом: полоса уходит за судном и расползается) и циркуляция Ленгмюра
// (FoamModel.langmuir: линии схождения вдоль ветра через ~2 глубины перемешанного слоя, струя по ветру на них);
// перенос консервативный (× exp(-div·dt)): на линиях пена сгущается. b - «остаток» (плёнки и микропузыри
// растаявшей пены + фон ПАВ, равновесие 1, живёт STREAK_TAU) - его линии вода рисует полосами по ветру.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2DArray prev_map;     // копия карты до шага (repeat, линейная)
layout(rgba16f, set = 0, binding = 1) uniform restrict writeonly image2DArray map_out;   // W21-2: + b остаток
layout(set = 0, binding = 2) uniform sampler2DArray deriv_tex;    // FFT: sx, sz, J, пена (repeat, мипы)
layout(set = 0, binding = 3) uniform sampler2D near_vis;          // ближняя сетка: r - высота, g - пена (clamp)
layout(set = 0, binding = 4) uniform sampler2D near_flow;         // ближняя сетка: h, vy, vx, vz (clamp)
layout(set = 0, binding = 6) uniform sampler2DArray disp_tex;     // W24: FFT dx, dy (возвышение), dz (repeat, мипы)
layout(set = 0, binding = 7) uniform sampler2DArray wp_field;     // W21-2: волновые частицы по уровням: высота, vy (clamp)
layout(set = 0, binding = 8) uniform sampler2D land_tex;
layout(rg16f, set = 0, binding = 9) uniform restrict writeonly image2DArray flow_out;
// SB3: прибой (SurfZone): срезы, карта «точка -> срез», поля высот записей (как у шейдера моря)
layout(set = 0, binding = 10) uniform sampler2D surf_sec;
layout(set = 0, binding = 11) uniform sampler2D surf_map;
layout(set = 0, binding = 12) uniform sampler2DArray surf_hf;    // W27.3: течение сверх дрейфа, м/с          // T1: карта острова RGH: h_i, w (clamp, линейная)
layout(set = 0, binding = 5, std430) restrict readonly buffer Params {
	vec4 flow;      // дрейф x, z (м/с), 1/tau (покрытие), 1/tau (свежесть)
	vec4 src;       // порог якобиана барашков (whitecap_j), прирост (1/с на единицу превышения), срыв ветром, время
	vec4 tile;      // плитки каскадов FFT (м); w - доля обрушения без пятен (шторм: пятна сливаются)
	vec4 env;       // огибающая шторма: центр xz, радиус, env_far
	vec4 nearp;     // ближняя сетка: начало x, z (мир), размер м, шаг клетки м (0 - нет сетки)
	vec4 wind;      // направление ветра x, z; смещение срыва по ветру м; c^2 / шаг^2 ближней сетки
	vec4 shallow;   // W24: глубина м, γ (H/h обрушения), набор (1/с на единицу превышения; 0 - выкл), WT0: Hs моря м
	vec4 splash[24];// по 8 на уровень: x, z, радиус м, амплитуда м
	// W21 этап 2 (FoamMap._frame_params, менять вместе)
	vec4 wpl[3];    // волновые частицы: окна уровней - начало x, z (мир), размер м, есть (1/0)
	vec4 lang;      // Ленгмюр: U_L м/с, шаг линий S м, струя U_J м/с, поперечный дрейф линий м
	vec4 misc2;     // отрезков следа, набор пены на крутых гребнях (1/с), колец, 1/STREAK_TAU
	vec4 ring_a[4]; // дальние кольца: центр x, z, t0, A
	vec4 ring_b[4]; //   R, r_min, r_max (вне - не считать), -
	vec4 lwave[3];  // длинная волна (WaveEvents.long_wave_uniforms)
	vec4 seg[96];   // отрезки следа по 3 vec4: (a x, z, b x, z), (возраст a, b, ширина, скорость), (доля пены, длина корпуса, -, -)
	vec4 land;      // T1: карта острова: начало x, z (мир), размер м, N точек (0 - нет острова)
	vec4 surf;      // SB1: полоса прибоя SurfZone: глубина обрушения d_b м, есть (1/0); SB3: z - срезы есть (1/0)
	// SB3 (FoamMap.SURF2_VEC4): прибой для источников пены и течения - как униформы surf.gdshaderinc
	vec4 surf_rect; // начало x, z (сцена), размер м, точек карты
	vec4 surf_dim;  // NX, кадров, K, шаг срезов м
	vec4 surf_ra[4];
	vec4 surf_rb[4];
	vec4 surf_k;    // набор свежей пены вала 1/с, набор покрытия 1/с, 1/tau покрытия в полосе прибоя, -
} P;

layout(push_constant, std430) uniform Level {
	ivec4 lv;       // начало окна (клетка) x, z; N; номер уровня
	ivec4 prev;     // начало окна прошлого шага x, z; число всплесков; есть более крупный уровень (1/0)
	vec4 st;        // тексель м, dt (с), размер крупного уровня м, прошлое состояние есть (1/0)
	ivec4 ofs;      // WT9: сдвиг адресации (клетки) этого уровня x, z и крупного x, z (плавающее начало)
} L;

#include "../fft_domain.gdshaderinc"
#include "../wave_events.gdshaderinc"
#include "../land/land_depth.gdshaderinc"
// SB3: функции прибоя - общий файл с шейдером моря (униформы - поля буфера); метка версии surf.gdshaderinc: sb5m5
// (правка включаемого файла не переимпортирует этот - менять метку)
#define SURF_GLSL
#define surf_on (P.surf.z > 0.5)
#define surf_rect P.surf_rect
#define surf_dim P.surf_dim
#define surf_ra P.surf_ra
#define surf_rb P.surf_rb
#define surf_db P.surf.x
#define surf_trail 0.0
#define surf_fine 1.0
#define surf_strip vec4(0.0)
#include "../surf.gdshaderinc"

uint hash2(ivec2 q) {
	uint h = uint(q.x) * 1597334677u ^ uint(q.y) * 3812015801u;
	h ^= h >> 16;
	h *= 2246822519u;
	h ^= h >> 13;
	h *= 3266489917u;
	h ^= h >> 16;
	return h;
}

float vnoise(vec2 x) {
	vec2 i = floor(x);
	vec2 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	ivec2 q = ivec2(i);
	float a = float(hash2(q)) / 4294967295.0;
	float b = float(hash2(q + ivec2(1, 0))) / 4294967295.0;
	float c = float(hash2(q + ivec2(0, 1))) / 4294967295.0;
	float d = float(hash2(q + ivec2(1, 1))) / 4294967295.0;
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// FoamModel.FOAM_DIFF, near_source - менять вместе
const float FOAM_DIFF = 0.06;
const float FLOW_MAX = 4.0;     // м/с: FoamModel.FLOW_MAX
float near_source(float nf) {
	return 2.0 * (1.0 - exp(-3.0 * max(nf, 0.0)));
}

float envelope(vec2 p) {
	float d = length(p - P.env.xy);
	return mix(1.0, P.env.w, smoothstep(P.env.z * 0.5, P.env.z, d));
}

// сжатие FFT в точке (как фрагмент воды): сумма (1 - J) по каскадам, мелкий - с весом 0.25; мип по текселю карты
float fft_fold(vec2 p, float tex_m, int cmax) {
	float fold = 0.0;
	for (int c = 0; c < 3; c++) {
		if (c > cmax) {
			break;
		}
		float Lc = P.tile[c];
		float lod = max(log2(tex_m / (Lc / 256.0)), 0.0);
		float J = textureLod(deriv_tex, vec3(fft_dom(p, c) / Lc, float(c)), lod).z;
		fold += max(1.0 - J, 0.0) * (c == 2 ? 0.25 : 1.0);
	}
	return fold;
}

// W24: возвышение поверхности FFT в точке (каскады геометрии), мип по текселю карты
float fft_eta(vec2 p, float tex_m) {
	float eta = 0.0;
	for (int c = 0; c < 3; c++) {
		float Lc = P.tile[c];
		float lod = max(log2(tex_m / (Lc / 256.0)), 0.0);
		eta += textureLod(disp_tex, vec3(fft_dom(p, c) / Lc, float(c)), lod).y;
	}
	return eta;
}

// W27.5 (threepp): карта - в координатах мира, FFT - в невозмущённой точке: p = x - D(p), две итерации (пена
// гребня ложится на гребень, а пена тел и следа - там, где они)
vec2 fft_label(vec2 x, float tex_m) {
	vec2 q = x;
	for (int it = 0; it < 2; it++) {
		vec2 d = vec2(0.0);
		for (int c = 0; c < 3; c++) {
			float Lc = P.tile[c];
			float lod = max(log2(tex_m / (Lc / 256.0)), 0.0);
			d += fft_back(textureLod(disp_tex, vec3(fft_dom(q, c) / Lc, float(c)), lod).xz, c);
		}
		q = x - d * envelope(q);
	}
	return q;
}

// W24: набор пены обрушением по глубине (FoamModel.depth_break_rate): H ≈ 2η, превышение H/h над γ
// T1: h - местная глубина (LandModel.break_rate): на суше (h <= 0) - ноль
float depth_break(float eta, float h) {
	if (h <= 0.0) {
		return 0.0;
	}
	return max(2.0 * max(eta, 0.0) / max(h, 0.5) - P.shallow.y, 0.0) * P.shallow.z;
}

// WT0 (Terra): доля волн FFT у берега - как v_shoal вершин моря (обмеление каскадов x предел обрушения
// tanh(0.55 h / Hs) относительно глобальной глубины): сжатие гребня (барашки) - у нарисованных волн. 1 - нет карты.
float shoal_k(float L, float h) {
	float lam = 0.3 * L;
	return clamp(land_shoal_k(lam, h) / max(land_shoal_k(lam, P.shallow.x), 1e-3), 0.0, 1.0);
}

float land_wave_k(float h) {
	if (P.land.w < 1.5 || h >= P.shallow.x) {
		return 1.0;
	}
	if (h <= 0.0) {
		return 0.0;
	}
	float hs = max(P.shallow.w, 0.05);
	float lim = clamp(land_depth_limit(h, hs) / max(land_depth_limit(P.shallow.x, hs), 1e-3), 0.0, 1.0);
	return (0.6 * shoal_k(P.tile.x, h) + 0.3 * shoal_k(P.tile.y, h) + 0.1 * shoal_k(P.tile.z, h)) * lim;
}

float near_edge(vec2 nu) {
	vec2 e = min(nu, 1.0 - nu);
	return smoothstep(0.0, 0.08, min(e.x, e.y));
}

// W21-2: течение следа (FoamModel.wake_current): (ux, uz, дивергенция, набор пены)
vec4 wake_current(vec2 p) {
	vec2 u = vec2(0.0);
	float div = 0.0;
	float foam = 0.0;
	int ns = int(P.misc2.x);
	for (int j = 0; j < 32; j++) {
		if (j >= ns) {
			break;
		}
		vec4 s0 = P.seg[j * 3];
		vec4 s1 = P.seg[j * 3 + 1];
		vec2 a = s0.xy;
		vec2 ab = s0.zw - a;
		float l2 = dot(ab, ab);
		if (l2 < 1e-6) {
			continue;
		}
		float s = dot(p - a, ab) / l2;
		if (s < 0.0 || s >= 1.0) {
			continue;
		}
		float age = mix(s1.x, s1.y, s);
		float beam = max(s1.z, 0.5);
		float v = s1.w;
		// DC4: конус у кормы (FoamModel.wake_width / wake_slope: WAKE_ANGLE 10°, WAKE_POW 0.4)
		float x = v * age;
		float x0 = 0.5 * beam * 0.4 / 0.17632698;
		float qx = 1.0 + x / x0;
		float w = 0.5 * beam * pow(qx, 0.4);
		vec2 yv = p - (a + ab * s);
		float y = length(yv);
		if (y > 3.0 * w) {
			continue;
		}
		float e = exp(-(y * y) / (w * w));
		float dwdt = 0.17632698 * pow(qx, -0.6) * v;
		float um = 0.15 * v * (0.5 * beam / w) * exp(-age / 150.0);   // WAKE_FRAC, WAKE_TAU
		u += ab / sqrt(l2) * (um * e);
		if (y > 1e-4) {
			u += yv / y * (dwdt * (y / w) * e);
		}
		div += dwdt / w * (1.0 - 2.0 * y * y / (w * w)) * e;
		// пена за кормой (у корпуса - ближняя сетка), реже к краю конуса, слабеет за ~2 длины корпуса (FoamModel)
		float hl = 0.5 * P.seg[j * 3 + 2].y;
		float stern = hl > 0.0 ? smoothstep(0.7 * hl, 1.3 * hl, x) : 1.0;
		float fade = hl > 0.0 ? exp(-max(x - hl, 0.0) / (2.0 * 2.0 * hl)) : exp(-age / 5.0);   // WAKE_FOAM_L, WAKE_FOAM_TAU
		foam += P.seg[j * 3 + 2].x * min(v / 6.0, 1.5) * fade * e * (0.5 * beam / w) * stern;
	}
	return vec4(u, div, foam);
}

// W21-2: циркуляция Ленгмюра (FoamModel.langmuir): (ux, uz, дивергенция)
vec3 langmuir(vec2 p, float t) {
	if (P.lang.x <= 0.0) {
		return vec3(0.0);
	}
	vec2 wd = P.wind.xy;
	vec2 wn = vec2(-wd.y, wd.x);
	float x = dot(p, wd);
	float y = dot(p, wn);
	float s1 = P.lang.y;
	float s2 = 2.7 * P.lang.y;
	float kx1 = 6.2831853 / (7.0 * s1);
	float kx2 = 6.2831853 / (5.0 * s2);
	float m1 = 0.18 * s1 * sin(kx1 * x + 0.004 * t);
	float m2 = 0.12 * s2 * sin(kx2 * x - 0.003 * t + 1.7);
	float dm1 = 0.18 * s1 * kx1 * cos(kx1 * x + 0.004 * t);
	float dm2 = 0.12 * s2 * kx2 * cos(kx2 * x - 0.003 * t + 1.7);
	float y1 = y - m1 - P.lang.w;
	float y2 = y - m2 + 0.3 * s1 - P.lang.w * 0.6;
	float a1 = 6.2831853 * y1 / s1;
	float a2 = 6.2831853 * y2 / s2;
	float uy = -P.lang.x * (sin(a1) + 0.45 * sin(a2));
	float ux = P.lang.z * (cos(a1) + 0.45 * cos(a2));
	float duy = -P.lang.x * (6.2831853 / s1 * cos(a1) + 0.45 * 6.2831853 / s2 * cos(a2));
	float dux = P.lang.z * (sin(a1) * 6.2831853 / s1 * dm1 + 0.45 * sin(a2) * 6.2831853 / s2 * dm2);
	vec2 u = wd * ux + wn * uy;
	return vec3(u, duy + dux);
}

// W21-2: волновые частицы в точке: (высота, уклон x, z) - сумма уровней (частица - ровно в одном)
vec3 wp_at(vec2 p) {
	vec3 r = vec3(0.0);
	for (int l = 0; l < 3; l++) {
		vec4 w = P.wpl[l];
		if (w.w < 0.5) {
			continue;
		}
		vec2 u = (p - w.xy) / w.z;
		if (any(lessThanEqual(u, vec2(0.0))) || any(greaterThanEqual(u, vec2(1.0)))) {
			continue;
		}
		float du = 1.0 / float(textureSize(wp_field, 0).x);
		float tx = w.z * du;
		float h = textureLod(wp_field, vec3(u, float(l)), 0.0).r;
		float hx = textureLod(wp_field, vec3(u + vec2(du, 0.0), float(l)), 0.0).r - textureLod(wp_field, vec3(u - vec2(du, 0.0), float(l)), 0.0).r;
		float hz = textureLod(wp_field, vec3(u + vec2(0.0, du), float(l)), 0.0).r - textureLod(wp_field, vec3(u - vec2(0.0, du), float(l)), 0.0).r;
		r += vec3(h, hx / (2.0 * tx), hz / (2.0 * tx));
	}
	return r;
}

// W21-2: дальние кольца и длинная волна: (η, уклон x, z)
vec3 events_at(vec2 p, float t) {
	vec3 r = vec3(0.0);
	float vy;
	int nr = int(P.misc2.z);
	for (int i = 0; i < 4; i++) {
		if (i >= nr) {
			break;
		}
		float d = length(p - P.ring_a[i].xy);
		if (d < P.ring_b[i].y || d > P.ring_b[i].z) {
			continue;
		}
		r += we_ring(p, t, P.ring_a[i], P.ring_b[i], P.shallow.x, vy);
	}
	r += we_long(p, t, P.lwave[0], P.lwave[1], P.lwave[2], vy);
	return r;
}

void main() {
	ivec2 t = ivec2(gl_GlobalInvocationID.xy);
	int n = L.lv.z;
	if (t.x >= n || t.y >= n) {
		return;
	}
	int level = L.lv.w;
	float tex_m = L.st.x;
	float dt = L.st.y;
	float size = tex_m * float(n);
	ivec2 origin = L.lv.xy;
	ivec2 r = t - L.ofs.xy - origin;                        // тороидальная адресация (FoamModel.texel_cell);
	r -= n * ivec2(floor(vec2(r) / float(n)));              // % от отрицательного в GLSL не определён
	ivec2 cell = origin + r;
	vec2 p = (vec2(cell) + 0.5) * tex_m;
	bool is_new = L.st.w < 0.5 || any(lessThan(cell, L.prev.xy)) || any(greaterThanEqual(cell, L.prev.xy + n));

	// --- ближняя сетка в точке: высота, пена, скорость частиц, вертикальное ускорение гребня
	vec2 u = P.flow.xy;
	float near_foam = 0.0;
	float near_comp = 0.0;
	float near_eta = 0.0;
	if (P.nearp.w > 0.0) {
		vec2 nu = (p - P.nearp.xy) / P.nearp.z;
		if (all(greaterThan(nu, vec2(0.0))) && all(lessThan(nu, vec2(1.0)))) {
			float ew = near_edge(nu);
			vec2 vis = textureLod(near_vis, nu, 0.0).rg;
			vec4 fl = textureLod(near_flow, nu, 0.0);
			u += fl.zw * ew;
			float dn = P.nearp.w / P.nearp.z * 0.75;
			near_foam = (vis.g * 2.0 + textureLod(near_vis, nu + vec2(dn, 0.0), 0.0).g + textureLod(near_vis, nu - vec2(dn, 0.0), 0.0).g
				+ textureLod(near_vis, nu + vec2(0.0, dn), 0.0).g + textureLod(near_vis, nu - vec2(0.0, dn), 0.0).g) / 6.0 * ew;
			near_eta = vis.r * ew;
			float du = P.nearp.w / P.nearp.z;
			float lap = textureLod(near_vis, nu + vec2(du, 0.0), 0.0).r + textureLod(near_vis, nu - vec2(du, 0.0), 0.0).r
				+ textureLod(near_vis, nu + vec2(0.0, du), 0.0).r + textureLod(near_vis, nu - vec2(0.0, du), 0.0).r - 4.0 * vis.r;
			float acc = P.wind.w * lap;                         // вертикальное ускорение воды (уравнение волн)
			near_comp = 0.5 * max(-acc / 9.81 - 0.25, 0.0) * step(0.0, vis.r) * ew;
		}
	}

	// --- W21-2: течение следа, Ленгмюр, волновые частицы и дальние события
	vec4 wk = P.misc2.x > 0.0 ? wake_current(p) : vec4(0.0);
	vec3 lg = langmuir(p, P.src.w);
	u += wk.xy + lg.xy;
	float div = wk.z + lg.z;
	vec3 wv = wp_at(p);
	vec3 ev = events_at(p, P.src.w);
	float steep = length(wv.yz + ev.yz);

	// T1: глубина по месту (остров) или глобальная
	float h_loc = P.land.w > 1.5 ? -land_height(land_tex, P.land, P.shallow.x, p) : P.shallow.x;
	// SB3: течение прибоя (вода под волной, пена вала едет с валом, накат и откат на пляже) и пена прибоя - источник
	// (вал бора, барашек обливного гребня, всплеск струи, кромка наката): белая вода прибоя копится здесь и уходит с
	// водой, а не рисуется маской поверх стоящего рисунка
	// SB3m.1 (видео 06.11: белые блоки вдали): уровни карты крупнее 2.5 м - без пены прибоя (клетки 8 м - блоки)
	vec4 sfl = tex_m <= 2.5 ? surf_flow(p, P.src.w, h_loc) : vec4(0.0);
	u += sfl.xy;

	// --- 1) перенос (консервативно: в сходящемся потоке пена сгущается)
	vec4 prev;
	float comp = 1.0;
	if (is_new) {
		vec2 p1 = p + vec2(L.ofs.zw) * (L.st.z / float(n));
		prev = L.prev.w == 1 ? textureLod(prev_map, vec3(p1 / L.st.z, float(level + 1)), 0.0) : vec4(0.0, 0.0, 1.0, 0.0);
	} else {
		vec2 q = p - u * dt + vec2(L.ofs.xy) * tex_m;
		vec3 qs = vec3(q / size, float(level));
		prev = textureLod(prev_map, qs, 0.0);
		comp = clamp(exp(-div * dt), 0.5, 2.0);
		// правка 31.10 (резкий край шлейфа): турбулентная диффузия пены (FoamModel.diffuse) - край расплывается с
		// возрастом, а не держит форму источника
		float kd = min(FOAM_DIFF * dt / (tex_m * tex_m), 0.2);
		if (kd > 1e-4) {
			float e = 1.0 / float(n);
			vec2 nb = textureLod(prev_map, qs + vec3(e, 0.0, 0.0), 0.0).rg + textureLod(prev_map, qs - vec3(e, 0.0, 0.0), 0.0).rg
				+ textureLod(prev_map, qs + vec3(0.0, e, 0.0), 0.0).rg + textureLod(prev_map, qs - vec3(0.0, e, 0.0), 0.0).rg;
			prev.rg += kd * (nb - 4.0 * prev.rg);
		}
	}

	// --- 3) источники (в секунду)
	float env = envelope(p);
	float thr = P.src.x;
	float excess = 0.0;
	float dbrk = 0.0;          // W24: обрушение по глубине (1/с)
	bool shallow = P.shallow.z > 0.0;
	// WT0: барашки (сжатие гребня) - у волн, что нарисованы у берега (ниже, как v_shoal вершин); обрушение по глубине
	// (прибой) - по приходящей волне, как в Mariner, но на отмели мельче ~0.25-1 Hs гаснет: волна там уже разбилась
	float w_k = land_wave_k(h_loc);
	float surf_k = P.land.w > 1.5 ? smoothstep(0.25, 1.0, h_loc / max(P.shallow.w, 0.05)) : 1.0;
	// SB1: полоса прибоя - вес «пены моря» по h / d_b (FoamModel.surf_far_weight, SURF_FAR)
	float w_far = P.surf.y > 0.5 ? smoothstep(1.3, 4.0, h_loc / max(P.surf.x, 0.05)) : 1.0;
	if (tex_m > 1.0) {
		// крупный тексель: среднее превышения по 4 точкам (среднее якобиана по площади ~1 и пены не дало бы)
		for (int k = 0; k < 4; k++) {
			vec2 o = (vec2(k & 1, k >> 1) - 0.5) * tex_m * 0.5;
			excess += max(thr - (1.0 - fft_fold(fft_label(p + o, tex_m * 0.5), tex_m * 0.5, 2) * env * w_k - near_comp), 0.0) * 0.25;
			if (shallow) {
				dbrk += depth_break(fft_eta(fft_label(p + o, tex_m * 0.5), tex_m * 0.5) * env * w_k + near_eta + wv.x + ev.x, h_loc) * 0.25;
			}
		}
	} else {
		vec2 pl = fft_label(p, tex_m);
		excess = max(thr - (1.0 - fft_fold(pl, tex_m, 2) * env * w_k - near_comp), 0.0);
		if (shallow) {
			dbrk = depth_break(fft_eta(pl, tex_m) * env * w_k + near_eta + wv.x + ev.x, h_loc);
		}
	}
	dbrk *= surf_k * w_far;
	excess *= w_far;
	// обрушение пятнами: шум плывёт с дрейфом, в шторм пятна сливаются
	float brk = smoothstep(0.35, 0.65, vnoise((p - P.flow.xy * P.src.w) / 55.0) * 0.7 + vnoise(p / 17.0 + 3.7) * 0.3);
	float src_cov = excess * P.src.y * mix(brk, 1.0, P.tile.w);
	// (d) срыв ветром (W18): наветренный гребень чуть менее сжат, пена ложится на подветренный склон
	if (P.src.z > 0.0) {
		vec2 pu = p - P.wind.xy * P.wind.z;
		float ex_up = max(thr + 0.15 - (1.0 - fft_fold(fft_label(pu, max(tex_m, 1.0)), max(tex_m, 1.0), 1) * env), 0.0);
		src_cov += ex_up * P.src.z;
	}
	// (b) у тел и кильватер ближней сетки - и покрытие, и свежесть
	// правка 31.10 («пятно» у тела): пена ближней сетки (клетка 1.5 м) насыщала карту (x6) - сплошное пятно формы
	// клеток. Теперь: выборка размыта (5 точек), набор с насыщением (FoamModel.near_source) и клочьями (шум,
	// меняется со временем) - у тела пена рождается кусками, свежей - меньше
	float s_near = near_source(near_foam) * mix(0.3, 1.0, smoothstep(0.25, 0.75,
			vnoise(p / 2.3 + vec2(P.src.w * 0.31, -P.src.w * 0.23)) * 0.6 + vnoise(p / 0.9 + vec2(17.0, 5.0)) * 0.4));
	src_cov += s_near + dbrk;
	float src_fresh = s_near * 0.3 + dbrk;
	// (f) W21-2: крутые гребни частиц, колец, длинной волны (обрушение при уклоне ~0.3-0.45); (g) полоса за корпусом
	float brk_w = smoothstep(0.22, 0.42, steep) * P.misc2.y;
	src_cov += brk_w + wk.w * 1.2;
	src_fresh += brk_w + wk.w;
	// SB3: пена прибоя
	float s_surf = max(sfl.z, sfl.w * 0.7);
	src_fresh += s_surf * P.surf_k.x;
	src_cov += s_surf * P.surf_k.y;
	// в полосе прибоя пена живёт своё время (кружево за валом, полосы отката: ~10 с и в штиль, и в шторм)
	float band = P.surf.z > 0.5 ? 1.0 - w_far : 0.0;

	// --- 2) таяние + источники (FoamModel.step_texel; W21-2: × сжатие потока)
	float cov_in = prev.r * comp;
	float k_old = exp(-dt * mix(P.flow.z, P.surf_k.z, band));
	float cov = min(cov_in * k_old + src_cov * dt, 1.5);
	float fresh = min(prev.g * exp(-dt * P.flow.w) + src_fresh * dt, 1.0);
	// остаток (FoamModel.step_residue): равновесие 1, сгущается на линиях Ленгмюра, пополняется тающей пеной
	float k_res = exp(-dt * P.misc2.w);
	float res = clamp(prev.b * comp * k_res + (1.0 - k_res) + cov_in * (1.0 - k_old) * 0.6, 0.0, 8.0);

	// (c) всплески этого уровня: диск свежей пены (кольца дальше даёт обрушение гребней ближней сетки)
	for (int i = 0; i < L.prev.z; i++) {
		vec4 s = P.splash[level * 8 + i];
		float R = max(s.z, tex_m);
		float disc = 1.0 - smoothstep(0.7 * R, 1.3 * R, length(p - s.xy));
		float a = clamp(s.w * 2.5, 0.0, 1.0) * disc;
		cov = max(cov, a);
		fresh = max(fresh, a);
	}
	imageStore(map_out, ivec3(t, level), vec4(max(cov, 0.0), max(fresh, 0.0), res, 0.0));
	// W27.3: течение сверх однородного дрейфа (след, Ленгмюр, ближняя сетка) - по нему шейдер моря переносит рисунок
	// пены (две фазы, без растяжения); ограничено (рисунок не «летит» на ошибках сетки)
	// SB3: рисунку пены - течение прибоя вполсилы (на 4-6 м/с бора рисунок тянулся «мрамором»; покрытие переносится
	// полным течением)
	vec2 fx = u - P.flow.xy - 0.65 * sfl.xy;
	float fl = length(fx);
	imageStore(flow_out, ivec3(t, level), vec4(fl > FLOW_MAX ? fx * (FLOW_MAX / fl) : fx, 0.0, 0.0));
}
