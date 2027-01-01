// Этап 2 обрушения, правка 31.10: прибой - часть поверхности моря (SurfZone). Скриншот: труба была отдельным
// глянцевым предметом поверх моря (свой цвет, без пены и барашков моря, стык по краям, в шторм - гладкая труба).
// Теперь шейдер моря прибавляет к высоте воды высоту прибоя (свет, пена, барашки, рябь - моря), отдельно рисуется
// только язык ныряющей волны (surf_breaker.gdshader). Копия на GDScript - SurfZone.surf_eval (тесты, физика).
//   - линия прибоя каждой системы волн (ветровое море, зыбь) - срезы по SECTION м (surf_sec, 5 строк RGBAF):
//     (место x, z, к берегу x, z), (вдоль x, z, связь со следующим, запись: -1 - обливное), (волны x, z, k0, период),
//     (H_b, глубина линии, вес у концов куска, уклон), (хаос 0..1, система, до уреза м, -);
//   - карта surf_map (RG - ближайший срез +1 у системы 0 и 1) вокруг камеры: точка -> срез; дальше по линии -
//     уточнение до ближайшего и плавная смесь с соседом (без ступеней между срезами);
//   - волна номер n в срезе (часы по направлению волн, высота по группе): ныряющая - поле высот записи (склон под
//     струёй, tools/ocean/bake_surf.py) до касания струи, обливная - гребень растёт и круче спереди; после
//     обрушения - бор (вал пены) к урезу: скорость sqrt(1.6 g h) по уменьшающейся глубине, высота ~ глубине,
//     пена: вал - свежая, след - старая, тает за ~период; в срезе сразу - текущая волна и три прежних бора (гаснут к
//     3.9 периода - на стыке номеров волн между срезами ступени нет);
//   - хаос: у зыби под более высоким ветровым морем (шторм) - без языка, склон в пене (труб в шторм не видно).
// SB1 (05.11, план shorebreak_hybrid_plan 3.2): часы среза - по полю фазы с рефракцией (SurfPhase: эйконал
// |grad S| = k(h) по карте рельефа, мир): psi = t / T - S(p среза) / 2pi (было - плоская волна k0 dot(dir, p) по
// глубоководному k0: гребни по прямым, «молния» вдоль берега, разрыв фазы в бухте); S - 6-я строка среза (мир, без
// скачка при сдвиге начала), смесь с соседом - линейно. Высота у линии - H_b x Kr^0.8 (рефракция: бухта ниже, мыс
// выше), линия - на глубине d_b Kr^0.8. Высоты волн - группы и наборы (идея ShoreBreak, core/schedule.js: наборы
// из 4 волн раз в 30-60 с, после - тихие; код не переносился). Фронт подходящей волны (до выброса струи) - маска
// .w: старая пена на нём скрыта (идея ShoreBreak brkSweFoamKeep - фронт чистый, без вертикальных полос).
// Строки среза (6, RGBAF): ... (5) фаза S рад (мир), Kr, x, z мира.

// SB3: файл - и шейдерам Godot, и compute GLSL (foam_map.glsl: SURF_GLSL - униформы там макросы буфера Params)
#ifndef SURF_GLSL
uniform bool surf_on = false;
uniform sampler2D surf_sec : filter_nearest, repeat_disable;
uniform sampler2D surf_map : filter_nearest, repeat_disable;
uniform vec4 surf_rect = vec4(0.0, 0.0, 1.0, 1.0);    // начало x, z, размер м, точек карты
uniform sampler2DArray surf_hf : filter_linear, repeat_disable;
uniform vec4 surf_dim = vec4(2.0, 2.0, 2.0, 3.0);     // NX, кадров, K, шаг срезов м
uniform vec4 surf_ra[4];                              // запись: шаг кадра (норм.), X0, X1 (H_b), своих кадров
uniform vec4 surf_rb[4];                              // запись: x вершины струи в конце, высота гребня в конце
uniform float surf_db = 0.0;                          // SB1: глубина обрушения (наибольшая у систем), м - вес пены моря
uniform sampler2D surf_phase_tex : filter_linear, repeat_disable;   // SB1: поле фазы (S, Kr, dS/dx, dS/dz) - отладка
uniform vec4 surf_phase_rect = vec4(0.0, 0.0, 1.0, 0.0);  // начало x, z (сцена), размер м, узлов (0 - нет)
uniform vec4 surf_phase_wave = vec4(10.0, 0.0, 0.0, 0.0); // период с, поправка фазы к сцене (рад: S мира - S сцены)
uniform int surf_debug = 0;                           // SB1: 1 - изолинии фазы (гребни), 2 - Kr
// SB3: доля «следа» бора в шейдере (одеяло за валом, кружево): с картой пены след копится в ней (источник - вал,
// перенос течением прибоя), здесь - только вал; без карты - аналитически (1)
uniform float surf_trail = 1.0;
// SB5m: отладка - 0: без мелкого прибоя (бугры вала, рваность фронта): гребёнка вдоль вала - от них или от сетки
uniform float surf_fine = 1.0;
#endif

const float SURF_G = 9.81;
const float SURF_BACK = 16.0;        // H_b позади линии: поле высот записи (X0 до -15)
const float SURF_TBK = 0.35;         // доля периода: обливное обрушение у линии
// волн в срезе сразу: текущая и прежние боры. SB3 (шторм: линия в 300 м от берега, боры гасли на трети пути): число
// - по времени бега бора до уреза (S.nw, 4..SURF_WAVES_MAX, непрерывно по срезам), бор гаснет к S.nw периодов
const int SURF_WAVES_MAX = 10;

struct SurfSec {
	vec2 p;
	vec2 sh;
	vec2 dir;
	float k0;
	float T;
	float hb;
	float db;
	float edge;
	float slope;
	float rec;
	float chaos;
	float xsh;
	float ph;       // SB1: фаза S у линии, рад (мир)
	float kr;       // SB1: рефракция Kr
	vec2 pw;        // SB1: место в мире (группы волн без скачка при сдвиге начала)
	float nw;       // SB3: волн сразу (бор бежит до уреза), 4..10
};

// SB1: высота волны номер n у места pw мира при периоде T (как SurfZone.wave_scale): наборы - блок из B волн
// (B ~ 45 с / T, не меньше 7), в блоке набор из 4 растущих волн с местом по хешу блока, после - 2 тихие; разброс
// волны +-8 %, вдоль гребня - медленная модуляция +-10 %. Среднее ~1 (H_b - значительная высота обрушения).
float surf_wave_scale(float n, vec2 pw, float T) {
	float B = max(floor(45.0 / max(T, 1.0) + 0.5), 7.0);
	float blk = floor(n / B);
	float j = n - blk * B;
	float hb = fract(sin(mod(blk, 1000.0) * 78.233 + 1.31) * 43758.5453);
	float r = j - floor(hb * (B - 5.0));
	// SB1.3 (скриншоты 05.11: «горы» и стены - волны в 2-2.5 раза выше расчётной линии): наборы мягче, итог в
	// пределах Mariner 0.55..1.15 (surf_amp)
	float sc = 0.85;
	if (r >= 0.0 && r < 4.0) {
		sc = r < 1.0 ? 1.0 : (r < 2.0 ? 1.08 : (r < 3.0 ? 1.15 : 1.04));
	} else if (r >= 4.0 && r < 6.0) {
		sc = 0.7;
	}
	float h = fract(sin(mod(n, 1000.0) * 12.9898) * 43758.5453);
	float along = 0.05 * sin(0.0035 * (0.8 * pw.x + 0.6 * pw.y) + 1.7 * n);
	return sc * (0.95 + 0.1 * h) * (1.0 + along);
}

// SB1.3: множитель высоты волны n (наборы x пик) - не выше и не ниже, чем у Mariner (0.55..1.15): волна выше
// расчётной сломалась бы дальше в море, а рисуется на той же линии - стены
float surf_amp(float n, vec2 pw, float T, float pk) {
	return clamp(surf_wave_scale(n, pw, T) * (1.0 + 0.1 * pk), 0.55, 1.15);    // 0.1 - SURF_PEAK_H
}

// SB1.1 (видео 05.11: сплошные прямые валы - закрытие по всей линии): пики вдоль гребня - медленное поле -1..1
// по месту вдоль берега (180 и 70 м) и времени: там, где > 0, волна выше и ломается раньше (пик), к плечам -
// позже и ниже: обрушение раскрывается от пиков в обе стороны, а не всей линией сразу. Копия - SurfZone.peak.
// SB5m.3 (бенч с ПК 06.11, native: частокол «пластин» по шагу сетки вдоль вала на любой сетке, в контейнере его нет):
// место вдоль берега было dot(pw, перпендикуляр к S.sh) - проекция МИРОВОЙ точки (на Фудзи |pw| ~ 25 км) на
// направление, которое от среза к срезу поворачивается на 0.2-0.4 градуса: плечо 25 км x 0.004 рад = 100 м на срез -
// пики, рваность фронта и жизнь одеяла менялись как шум через 3 м (в контейнере берег у начала координат, |pw| ~
// 200 м - не видно). Теперь - проекция на перпендикуляр к направлению волн системы (S.dir: одно на всю систему,
// то же при пересчёте линии): от среза к срезу +-3 м.
float surf_along(SurfSec S) {
	return dot(S.pw, vec2(-S.dir.y, S.dir.x));
}

float surf_peak(SurfSec S, float t) {
	float a = surf_along(S);
	float tt = t / S.T;
	return 0.6 * sin(a * 0.035 + tt * 0.031 + 0.7 * sin(a * 0.011)) + 0.4 * sin(a * 0.09 - tt * 0.047 + 1.9);
}
const float SURF_PEAK_PSI = 0.1;     // периодов: сдвиг обрушения у пика
const float SURF_PEAK_H = 0.1;       // доля высоты у пика (SB1.3: было 0.22)

// SB1: фаза волн у среза (число периодов): часы по полю фазы с рефракцией; SB1.1 - пики вдоль гребня
float surf_psi(SurfSec S, float t) {
	return t / S.T - S.ph / 6.2831853 + SURF_PEAK_PSI * surf_peak(S, t);
}

// SB1: вес пены моря (барашки FFT, обрушение по глубине карты пены) в полосе прибоя по h / d_b
// (FoamModel.surf_far_weight): море - 1, полоса прибоя - 0
float surf_far_w(float h) {
	if (!surf_on || surf_db <= 0.0) {
		return 1.0;
	}
	return smoothstep(1.3, 4.0, h / surf_db);
}

// поле высот записи li в точке X (H_b) кадра f; вне окна - 0
float surf_hf_at(float X, float f, int li) {
	vec4 ra = surf_ra[li];
	float u = (X - ra.y) / max(ra.z - ra.y, 1e-3);
	if (u <= 0.0 || u >= 1.0) {
		return 0.0;
	}
	return textureLod(surf_hf, vec3((u * (surf_dim.x - 1.0) + 0.5) / surf_dim.x, (f + 0.5) / surf_dim.y, float(li)), 0.0).r;
}

// SB1.1: то же, сглаженное по X на +-b (H_b): геометрия на сетке моря - крутой склон записи между узлами давал
// пилу и изломы гребня (видео 05.11)
float surf_hf_blur(float X, float f, int li, float b) {
	if (b <= 1e-3) {
		return surf_hf_at(X, f, li);
	}
	return 0.25 * surf_hf_at(X - b, f, li) + 0.5 * surf_hf_at(X, f, li) + 0.25 * surf_hf_at(X + b, f, li);
}


SurfSec surf_sec_mix(int s, int o, float w) {
	vec4 a0 = texelFetch(surf_sec, ivec2(s, 0), 0);
	vec4 a1 = texelFetch(surf_sec, ivec2(s, 1), 0);
	vec4 a2 = texelFetch(surf_sec, ivec2(s, 2), 0);
	vec4 a3 = texelFetch(surf_sec, ivec2(s, 3), 0);
	vec4 a4 = texelFetch(surf_sec, ivec2(s, 4), 0);
	vec4 a5 = texelFetch(surf_sec, ivec2(s, 5), 0);
	if (o >= 0 && w > 0.0) {
		a0 = mix(a0, texelFetch(surf_sec, ivec2(o, 0), 0), w);
		a3 = mix(a3, texelFetch(surf_sec, ivec2(o, 3), 0), w);
		a4.z = mix(a4.z, texelFetch(surf_sec, ivec2(o, 4), 0).z, w);
		a5 = mix(a5, texelFetch(surf_sec, ivec2(o, 5), 0), w);
	}
	SurfSec S;
	S.p = a0.xy;
	S.sh = normalize(a0.zw);
	S.dir = a2.xy;
	S.k0 = a2.z;
	S.T = a2.w;
	S.hb = a3.x;
	S.db = a3.y;
	S.edge = a3.z;
	S.slope = a3.w;
	S.rec = a1.w;
	S.chaos = a4.x;
	S.xsh = a4.z;
	S.ph = a5.x;
	S.kr = a5.y;
	S.pw = a5.zw;
	float kc0 = sqrt(1.6 * SURF_G * max(S.db, 0.1)) / (2.0 * max(S.xsh, 1.0));
	S.nw = clamp(1.0 / (kc0 * S.T) + 1.6, 4.0, float(SURF_WAVES_MAX));
	return S;
}

// SB5m (бенч с ПК 06.11: гребёнка и обрывы волны между соседними срезами): срез по дробному номеру карты u = s + 1 + t
// (t - положение между срезом и следующим связанным; SurfZone.compute): смесь среза s и s+1 по дроби - без ячеек с
// жёсткими границами и обхода по связям (на настоящем берегу линия по карте 8 м волнистая, лучи соседних срезов
// пересекались в полосе, ячейки налезали друг на друга - в полосе прибоя получались ступени и гребёнка)
SurfSec surf_sec_u(float u) {
	int s = int(floor(u - 1.0));
	float w = clamp(u - 1.0 - float(s), 0.0, 1.0);
	bool linked = texelFetch(surf_sec, ivec2(s, 1), 0).z > 0.5;
	return surf_sec_mix(s, linked ? s + 1 : -1, linked ? w : 0.0);
}

// дробный номер среза системы ch в точке p: билинейно по четырём текселям карты - только по помеченным и близким по
// номеру к ближайшему (не через край куска линии); 0 - нет
float surf_map_u(vec2 p, int ch) {
	vec2 g = (p - surf_rect.xy) / surf_rect.z * surf_rect.w - 0.5;
	ivec2 i0 = ivec2(floor(g));
	vec2 fr = g - vec2(i0);
	int mn = int(surf_rect.w);
	ivec2 ic = clamp(i0 + ivec2(fr.x > 0.5 ? 1 : 0, fr.y > 0.5 ? 1 : 0), ivec2(0), ivec2(mn - 1));
	vec2 mc = texelFetch(surf_map, ic, 0).rg;
	float uc = ch == 0 ? mc.x : mc.y;
	if (uc < 0.5) {
		return 0.0;
	}
	float acc = 0.0;
	float wsum = 0.0;
	for (int j = 0; j < 2; j++) {
		for (int i = 0; i < 2; i++) {
			ivec2 ij = clamp(i0 + ivec2(i, j), ivec2(0), ivec2(mn - 1));
			vec2 mv = texelFetch(surf_map, ij, 0).rg;
			float v = ch == 0 ? mv.x : mv.y;
			if (v < 0.5 || abs(v - uc) > 2.5) {
				continue;
			}
			float w = (i == 1 ? fr.x : 1.0 - fr.x) * (j == 1 ? fr.y : 1.0 - fr.y);
			acc += v * w;
			wsum += w;
		}
	}
	return wsum > 1e-6 ? acc / wsum : uc;
}

// прежний вход (номер среза с карты + точка): теперь - по дробному номеру карты в этой точке
SurfSec surf_section(int s, vec2 p) {
	int ch = int(texelFetch(surf_sec, ivec2(s, 4), 0).y + 0.5);
	float u = surf_map_u(p, ch);
	return surf_sec_u(u > 0.5 ? u : float(s + 1));
}

// бор (вал пены) от xb0 (м к берегу от линии) высотой H0 через tb с: (высота, свежая пена, старая пена).
// SB1 (лёгкий SB3): за валом - «одеяло» белой воды (свежая, тает за life с: рвётся в клочья рисунком пены), потом
// кружево (старая, 0.6 T) - белая вода с историей, а не ровная заливка (идея ShoreBreak: одеяло R -> кружево G).
// SB4: гладкое значение шума 0..1 на решётке 1 (белая вода бора - бугры)
float surf_vn(vec2 x) {
	vec2 i = floor(x);
	vec2 f = x - i;
	f = f * f * (3.0 - 2.0 * f);
	float a = fract(sin(dot(i, vec2(127.1, 311.7))) * 43758.5453);
	float b = fract(sin(dot(i + vec2(1.0, 0.0), vec2(127.1, 311.7))) * 43758.5453);
	float c = fract(sin(dot(i + vec2(0.0, 1.0), vec2(127.1, 311.7))) * 43758.5453);
	float e = fract(sin(dot(i + vec2(1.0, 1.0), vec2(127.1, 311.7))) * 43758.5453);
	return mix(mix(a, b, f.x), mix(c, e, f.x), f.y);
}

// q - (м вдоль гребня, время с): SB4 - бугры белой воды вала (видео/кадр 06.11: вал после удара - гладкая белая стена)
vec3 surf_bore(float d, float tb, float xb0, float H0, float xsh, float db, float T, float life, vec2 q, float bl) {
	// SB1.1: вал рваный - фронт гуляет вдоль гребня (сдвиг d задаёт surf_wave), пена за валом - длинный спад
	if (tb < 0.0) {
		return vec3(0.0);
	}
	float X = max(xsh, xb0 + 1.0);
	float u0 = sqrt(clamp(1.0 - xb0 / X, 0.0, 1.0));
	float kc = sqrt(1.6 * SURF_G * max(db, 0.1)) / (2.0 * X);     // du/dt (u = sqrt(глубина / глубина линии))
	float u = u0 - kc * tb;
	vec3 r = vec3(0.0);
	// след: пена там, где вал прошёл, тает с возрастом
	if (d > xb0 && d < X) {
		float ud = sqrt(1.0 - d / X);
		float age = tb - (u0 - ud) / kc;
		if (age > 0.0) {
			r.z = 0.85 * exp(-age / (0.6 * T)) * surf_trail;
			r.y = 0.8 * exp(-age / max(life, 0.1)) * surf_trail;
		}
	}
	if (u <= 0.02) {
		return r;
	}
	float xb = X * (1.0 - u * u);
	float H = H0 * u * u / max(u0 * u0, 1e-3);
	// SB1.2 (шторм, скриншоты 05.11: плиты в несколько метров с отвесным фронтом): бор не выше 0.45 глубины под
	// ним (насыщение полосы прибоя), фронт - пологий (~30 градусов), а не стенка в высоту бора
	H = min(H, 0.45 * db * u * u + 0.3);
	float s = d - xb;
	float wf = max(1.7 * H, 0.6);
	float lb = max(5.0 * H, 2.0);
	float fade = smoothstep(0.02, 0.15, u);
	r.x = (s > 0.0 ? H * (1.0 - smoothstep(0.0, wf, s)) : H * exp(s / lb)) * fade;
	float bk = smoothstep(-(4.0 * H + 3.0), 0.0, s);
	float roll = bk * bk * (1.0 - smoothstep(0.2 * wf, 1.1 * wf, s)) * mix(0.55, 1.0, u / max(u0, 1e-3)) * fade;
	r.y = max(r.y, roll);
	// SB4: вал - кипящая масса пены и воды: бугры растут и опадают, едут с валом.
	// SB4.3 (бенч с ПК 06.11, «Ультра»: гребёнка из зубьев через 1 м вдоль всего вала - это были эти бугры: период
	// мелкой составляющей 0.6-1.3 м при столбцах полосы 0.8 м, размах 0.24 H): вдоль гребня бугры 3-10 м, поперёк
	// 1-2.5 м, размах 0.12 H, и только когда на бугор приходится >= 4 шага сетки (bl - полшага)
	float sc = clamp(0.6 * H, 0.8, 2.5);
	float lm = surf_vn(vec2(q.x / (4.0 * sc), s / sc - q.y * 0.9)) * 0.7 + surf_vn(vec2(q.x / (1.8 * sc) + 7.1, s / (0.6 * sc) + q.y * 1.7)) * 0.3;
	r.x += H * 0.12 * roll * (lm - 0.4) * (1.0 - smoothstep(0.12 * sc, 0.25 * sc, bl)) * surf_fine;
	return r;
}

// волна номер n среза S через tau с от начала её записи; d - м к берегу от линии: (высота, свежая, старая пена,
// SB1: фронт подходящей волны 0..1 - на нём старая пена скрыта)
// SB1.1: pk - поле пиков (surf_peak), blur - м сглаживания записи по X (геометрия: полшага сетки)
// SB4.1: blur - (поперёк гребня - запись, вдоль - рваность фронта и бугры) полшага сетки / пикселя, м
vec4 surf_wave(SurfSec S, float d, float tau, float n, float pk, vec2 blur2) {
	float blur = blur2.x;
	float bl = max(blur2.x, blur2.y);
	float age_k = 1.0 - smoothstep((S.nw - 0.9) * S.T, (S.nw - 0.1) * S.T, tau);
	// SB1.1: к концам куска линии волна сходит на нет (было - до 0.15 высоты и обрыв по краю куска: стенка)
	age_k *= smoothstep(0.0, 1.0, S.edge);
	if (age_k <= 0.0) {
		return vec4(0.0);
	}
	float ls = S.hb * surf_amp(n, S.pw, S.T, pk) * mix(0.15, 1.0, S.edge);
	float al = surf_along(S);      // SB5m.3: вдоль берега - по направлению волн системы, не по S.sh
	// SB1.1: фронт бора гуляет вдоль гребня (м); склон записи - нет (язык - по записи без сдвига)
	// SB3 (шторм: пила вдоль фронта - размах был 0.5 H_b, до 5 м): не больше 0.6 м
	float dw = d + (0.6 * sin(al * 0.31 + n * 1.7) + 0.4 * sin(al * 0.47 + n * 2.9)) * 0.5 * min(ls, 1.2)
		* (1.0 - smoothstep(1.5, 3.5, blur2.y)) * surf_fine;      // SB4.1: на редкой сетке вдоль гребня - без рваности (пила)
	float ts = sqrt(ls / SURF_G);
	vec3 r = vec3(0.0);
	float front = 0.0;
	// SB1: жизнь одеяла за валом - 0.14-0.26 периода, вдоль гребня и от волны к волне по-разному
	float life = S.T * (0.14 + 0.12 * (0.5 + 0.5 * sin(0.045 * (0.8 * S.pw.x + 0.6 * S.pw.y) + 2.3 * n)));
	if (S.rec >= 0.0) {
		int li = int(S.rec + 0.5);
		vec4 ra = surf_ra[li];
		vec4 rb = surf_rb[li];
		float fdt = ra.x * ts;
		float fmax = ra.w - 1.0;
		float t_rec = fmax * fdt;
		float X = d / ls;
		if (tau < t_rec) {
			float f = tau / fdt;
			float hh = surf_hf_blur(X, f, li, blur / ls) * smoothstep(0.0, 0.15 * fmax, f);
			r.x = hh * ls;
			r.y = S.chaos * smoothstep(0.5, 0.9, hh);      // шторм: гребень зыби в пене, без трубы
			front = smoothstep(0.12, 0.45, hh);             // SB1.1: было не задано (маска фронта не работала)
		} else {
			float tb = tau - t_rec;
			// SB4: стенка последнего кадра записи после касания уходит быстрее (была белой стеной ~0.6 с)
			float hl = surf_hf_blur(X, fmax, li, blur / ls) * ls * (1.0 - smoothstep(0.0, 0.35, tb));
			vec3 b = surf_bore(dw, tb, rb.x * ls, rb.y * 0.65 * ls, S.xsh, S.db, S.T, life, vec2(al, tau + n * 3.7), bl);
			// касание струи: всплеск пены у вершины
			float sx = (d - rb.x * ls) / (1.5 * ls);
			float splash = exp(-sx * sx) * (1.0 - smoothstep(0.0, 1.2, tb));
			r = vec3(max(hl, b.x), max(b.y, splash), b.z);
		}
	} else {
		float c0 = sqrt(1.6 * SURF_G * max(S.db, 0.1));
		float tbk = SURF_TBK * S.T;
		if (tau < tbk) {
			// обливное: гребень подходит к линии, растёт и круче спереди, на вершине - барашек
			float xc = c0 * (tau - tbk);
			float q = clamp(1.0 + xc / (c0 * tbk), 0.0, 1.0);
			float H = ls * mix(0.45, 0.9, q) * smoothstep(0.0, 0.35, q);
			float w = max(0.07 * c0 * S.T, 2.0 * ls);
			float s = d - xc;
			float ws = s > 0.0 ? w * (1.0 - 0.55 * q) : w * (1.0 + 0.3 * q);
			float e = clamp(s / ws, -20.0, 20.0);
			float sc = 2.0 / (exp(e) + exp(-e));
			r.x = H * sc * sc;
			front = smoothstep(0.2, 0.6, sc * sc);
			float cs = (s - 0.1 * ws) / (0.5 * ws);
			r.y = smoothstep(0.65, 1.0, q) * exp(-cs * cs);
		} else {
			r = surf_bore(dw, tau - tbk, 0.0, 0.8 * ls, S.xsh, S.db, S.T, life, vec2(al, tau + n * 3.7), bl);
		}
	}
	return vec4(r * age_k, front * age_k);
}

// прибой в точке p моря: (высота м, свежая пена 0..1, старая пена 0..1, SB1: фронт подходящей волны 0..1)
vec4 surf_eval_b2(vec2 p, float t, vec2 blur) {
	vec4 o = vec4(0.0);
	if (!surf_on) {
		return o;
	}
	vec2 u = (p - surf_rect.xy) / surf_rect.z;
	if (u.x <= 0.0 || u.y <= 0.0 || u.x >= 1.0 || u.y >= 1.0) {
		return o;
	}
	for (int c = 0; c < 2; c++) {
		float idx = surf_map_u(p, c);
		if (idx < 0.5) {
			continue;
		}
		SurfSec S = surf_sec_u(idx);
		float d = dot(p - S.p, S.sh);
		float psi = surf_psi(S, t);
		float n = floor(psi);
		float tau = (psi - n) * S.T;
		float pk = surf_peak(S, t);
		for (int k = 0; k < SURF_WAVES_MAX; k++) {
			if (float(k) >= S.nw) {
				break;
			}
			vec4 w = surf_wave(S, d, tau + float(k) * S.T, n - float(k), pk, blur);
			o.x += w.x;
			o.y = max(o.y, w.y);
			o.z = max(o.z, w.z);
			o.w = max(o.w, w.w);
		}
	}
	o.z *= 1.0 - o.w;      // SB1: след прежних боров на фронте подходящей волны - скрыт
	return o;
}

vec4 surf_eval_b(vec2 p, float t, float blur) {
	return surf_eval_b2(p, t, vec2(blur));
}

vec4 surf_eval(vec2 p, float t) {
	return surf_eval_b(p, t, 0.0);
}

// SB2 (06.11, план shorebreak_hybrid_plan 3.3; вместо SB1.4 - гашения всех волн моря до 0.3 в полосе прибоя, от
// которого море у берега было мёртвым): длинные каскады FFT (волны ветрового моря и зыби) переходят в волны прибоя
// у линии обрушения - в море от линии они целы (обмеление - как было), за линией к берегу за половину длины волны
// на мелком L_b = T sqrt(g d_b) гаснут; там вода - вал бора и накат прибоя, из FFT остаётся короткий каскад (рябь).
// Возврат: вес длинных каскадов 0..1 (1 - нет прибоя или далеко в море).
float surf_long_w(vec2 p) {
	if (!surf_on) {
		return 1.0;
	}
	vec2 u = (p - surf_rect.xy) / surf_rect.z;
	if (u.x <= 0.0 || u.y <= 0.0 || u.x >= 1.0 || u.y >= 1.0) {
		return 1.0;
	}
	float w = 1.0;
	for (int c = 0; c < 2; c++) {
		float idx = surf_map_u(p, c);
		if (idx < 0.5) {
			continue;
		}
		SurfSec S = surf_sec_u(idx);
		float d = dot(p - S.p, S.sh);
		float lb = max(S.T * sqrt(SURF_G * max(S.db, 0.3)), 8.0);
		// к концам куска линии (edge -> 0) волны прибоя сходят на нет - там море остаётся
		w = min(w, mix(1.0, 1.0 - smoothstep(-0.25 * lb, 0.5 * lb, d), smoothstep(0.0, 1.0, S.edge)));
	}
	return w;
}

// SB3m (06.11, видео с ПК: волны угловатые, артефакты на гребне): густая полоса прибоя - отдельная сетка вдоль линии
// одной системы (runtime/surf_strip.gd, шейдер ocean_fft_surf*.gdshader - тот же шейдер моря), срезы s0..s1
// (сплошной кусок линии), поперёк от тыла волны (16 H_b) до взбега наката: поперёк гребня мелко (0.2-0.6 м у
// камеры), вдоль - от 1.5 м. Сетка моря по экрану там - 1-5 м на 60-150 м от камеры (на фронт волны - одна вершина).
// Сетка моря внутри полосы (дальше запаса от края) опускается под неё; на краях полосы прибоя уже нет - там обе.
#ifndef SURF_GLSL
uniform vec4 surf_strip = vec4(0.0);    // система 0/1, есть (1), s0, s1
#endif
const float SURF_BACK_HB = 16.0;        // H_b позади линии - край полосы (SurfZone.BACK_HB, + 5 м)

// м внутрь полосы от её края у точки p (< 0 - вне); hb - H_b среза (на сколько опускать сетку моря)
float surf_strip_inside(vec2 p, out float hb) {
	hb = 0.0;
	if (!surf_on || surf_strip.y < 0.5) {
		return -1.0;
	}
	vec2 u = (p - surf_rect.xy) / surf_rect.z;
	if (u.x <= 0.0 || u.y <= 0.0 || u.x >= 1.0 || u.y >= 1.0) {
		return -1.0;
	}
	float idx = surf_map_u(p, int(surf_strip.x + 0.5));
	if (idx < 0.5) {
		return -1.0;
	}
	int s = int(floor(idx - 1.0));
	int s0 = int(surf_strip.z + 0.5);
	int s1 = int(surf_strip.w + 0.5);
	if (s < s0 || s > s1) {
		return -1.0;
	}
	vec4 a0 = texelFetch(surf_sec, ivec2(s, 0), 0);
	vec4 a1 = texelFetch(surf_sec, ivec2(s, 1), 0);
	vec4 a3 = texelFetch(surf_sec, ivec2(s, 3), 0);
	vec4 a4 = texelFetch(surf_sec, ivec2(s, 4), 0);
	hb = a3.x;
	float d = dot(p - a0.xy, normalize(a0.zw));
	float r = min(d + SURF_BACK_HB * a3.x + 5.0, a4.w - d);
	float al = dot(p - a0.xy, a1.xy);
	if (s == s1) {
		r = min(r, -al);
	}
	if (s == s0) {
		r = min(r, al);
	}
	return r;
}

// Накат на пляж (заплеск, swash): вал, дошедший до уреза, взбегает по склону и стекает. Высота взбега R - по
// Stockdon 2006 (R2 = 1.1 (0.35 b sqrt(H L0) + sqrt(H L0 (0.563 b^2 + 0.004)) / 2), b - уклон пляжа ~1.5 уклона дна
// у линии, 0.04-0.2); вершина языка по высоте - баллистика по склону z = R (1 - (1 - 2 ph)^2), длительность
// T_s = min(2 sqrt(2 g R) / (g b), 0.75 T) (трение - короче); слой воды - до 0.35 R (не толще 0.5 м), к кромке
// тоньше, к концу стекания - на нет; кромка взбега - пена. Часы - свои: накат номер n приходит через время
// обрушения + бег вала до уреза после прихода волны (одна волна - один накат; от ширины зоны прибоя не зависит).
// g - высота земли над уровнем моря в точке (у воды - отрицательная). Возврат: (слой воды над землёй м, пена,
// SB1.2: высота взбега наката сейчас м, -).
// Копия - SurfZone.swash.
const float SURF_SWASH_TD = 0.75;
const float SURF_SWASH_MIX = 0.04;    // м: SurfZone.SWASH_MIX
const float SURF_SWASH_LIP = 0.5;     // толщина слоя на метр высоты до кромки: SurfZone.SWASH_LIP (ДОПУЩЕНИЕ)
const float SURF_RUNUP_MAX = 1.6;     // м: SurfZone.RUNUP_MAX

// накат одного среза S в точке с высотой земли g: (слой м, пена, высота взбега сейчас м, SB3: скорость воды наката
// к берегу м/с - вверх по склону на взбеге, вниз на откате: кромка zt = R (1 - (1 - 2 ph)^2) по склону b)
vec4 surf_swash_sec(SurfSec S, float t, float g) {
	vec4 o = vec4(0.0);
	float pk = surf_peak(S, t);
	float ls0 = S.hb * mix(0.15, 1.0, S.edge);
	float t_brk = SURF_TBK * S.T;
	float xb0 = 0.0;
	if (S.rec >= 0.0) {
		int li = int(S.rec + 0.5);
		t_brk = (surf_ra[li].w - 1.0) * surf_ra[li].x * sqrt(ls0 / SURF_G);
		xb0 = surf_rb[li].x * ls0;
	}
	float X = max(S.xsh, xb0 + 1.0);
	float u0 = sqrt(clamp(1.0 - xb0 / X, 0.0, 1.0));
	float kc = sqrt(1.6 * SURF_G * max(S.db, 0.1)) / (2.0 * X);
	float t_arr = t_brk + u0 / kc;
	float psi = surf_psi(S, t - t_arr);
	float n = floor(psi);
	float ts = (psi - n) * S.T;
	float H = ls0 * surf_amp(n, S.pw, S.T, pk);
	float b = clamp(1.5 * S.slope, 0.04, 0.2);
	float L0 = SURF_G * S.T * S.T / 6.2831853;
	// SB4.1 (видео 06.11, шторм: накат полосами по траве): взбег не выше 1.6 м (земля наката - грубая карта 8 м)
	float R = min(1.1 * (0.35 * b * sqrt(H * L0) + 0.5 * sqrt(H * L0 * (0.563 * b * b + 0.004))), SURF_RUNUP_MAX);
	float Td = min(2.0 * sqrt(2.0 * SURF_G * R) / (SURF_G * b), SURF_SWASH_TD * S.T);
	if (ts >= Td || R < 0.02) {
		return o;
	}
	float ph = ts / Td;
	float zt = R * (1.0 - (1.0 - 2.0 * ph) * (1.0 - 2.0 * ph));
	float gg = max(g, 0.0);
	o.z = zt;      // SB1.2: высота взбега сейчас (у кромки вода уходит под землю плавно)
	if (gg >= zt) {
		return o;
	}
	// SB1.4: откат виден - слой на стекании тоньше вдвое, а не на нет (сходит только в конце), кромка отката - в
	// пене, по слою - кружево (вода уходит в море с пеной, а не тает на месте)
	float ew = smoothstep(0.0, 1.0, S.edge);
	float hs = min(0.35 * R, 0.5) * mix(1.0, 0.45, ph) * smoothstep(0.0, 0.08, ph) * (1.0 - smoothstep(0.85, 1.0, ph)) * ew;
	// Передний край не круче SURF_SWASH_LIP: в начале взбега слой набирал десятки сантиметров, а кромка стояла ещё
	// низко - вода кончалась резкой косой линией (кадр ПК 01.01, шторм). Теперь тает к кромке на несколько метров
	o.x = min(hs * (1.0 - gg / zt), SURF_SWASH_LIP * (zt - gg) * ew);
	float edge_f = smoothstep(0.55, 1.0, gg / zt) * (ph < 0.5 ? 0.9 : 0.6);
	float lace = 0.4 * smoothstep(0.45, 0.6, ph) * (1.0 - smoothstep(0.85, 1.0, ph)) * (1.0 - gg / zt);
	o.y = max(edge_f, lace) * ew;
	o.w = 4.0 * R * (1.0 - 2.0 * ph) / (Td * b) * ew;
	return o;
}

vec4 surf_swash(vec2 p, float t, float g) {
	vec4 o = vec4(0.0);
	if (!surf_on || g < -0.5) {
		return o;
	}
	vec2 u = (p - surf_rect.xy) / surf_rect.z;
	if (u.x <= 0.0 || u.y <= 0.0 || u.x >= 1.0 || u.y >= 1.0) {
		return o;
	}
	for (int c = 0; c < 2; c++) {
		float idx = surf_map_u(p, c);
		if (idx < 0.5) {
			continue;
		}
		vec4 w = surf_swash_sec(surf_sec_u(idx), t, g);
		// две системы волн: кромка одной под слоем другой не видна (была светлая черта поперёк воды)
		o.y = c == 0 || o.x <= 0.0 ? w.y : mix(o.y, w.y, smoothstep(-SURF_SWASH_MIX, SURF_SWASH_MIX, w.x - o.x));
		o.x = max(o.x, w.x);
		o.z = max(o.z, w.z);
	}
	return o;
}

// SB3: течение прибоя у поверхности в точке p (м/с, xz сцены) и пена - источники карты пены; h - глубина (суша < 0):
// под волной - мелкая вода u = c eta / (h + eta) (пена качается туда-сюда с проходящей волной), пена вала едет с
// валом (~0.8 скорости бора sqrt(1.6 g h)); на пляже - вода наката (вверх по склону и обратно в море).
// (ux, uz, свежая пена вала, пена кромки наката)
vec4 surf_flow(vec2 p, float t, float h) {
	vec4 o = vec4(0.0);
	if (!surf_on) {
		return o;
	}
	vec2 u = (p - surf_rect.xy) / surf_rect.z;
	if (u.x <= 0.0 || u.y <= 0.0 || u.x >= 1.0 || u.y >= 1.0) {
		return o;
	}
	for (int c = 0; c < 2; c++) {
		float idx = surf_map_u(p, c);
		if (idx < 0.5) {
			continue;
		}
		SurfSec S = surf_sec_u(idx);
		if (h > -0.2) {
			float d = dot(p - S.p, S.sh);
			float psi = surf_psi(S, t);
			float n = floor(psi);
			float tau = (psi - n) * S.T;
			float pk = surf_peak(S, t);
			float hw = clamp(h, 0.05, 1.3 * S.db);
			float cw = sqrt(SURF_G * hw);
			float cb = sqrt(1.6 * SURF_G * hw);
			float un = 0.0;
			for (int k = 0; k < SURF_WAVES_MAX; k++) {
			if (float(k) >= S.nw) {
				break;
			}
				vec4 w = surf_wave(S, d, tau + float(k) * S.T, n - float(k), pk, vec2(0.0));
				un += cw * w.x / max(hw + w.x, 0.15) + 0.8 * cb * w.y;
				o.z = max(o.z, w.y * clamp(S.hb / 1.2, 0.15, 1.0));    // мелкий прибой (ветровая рябь) пенит мало
			}
			// между валами - слабый отток в море (возвратное течение; иначе вся пена копится у уреза)
			float ret = 0.12 * cw * S.hb / max(hw + S.hb, 0.5) * smoothstep(0.0, 3.0, d) * smoothstep(-0.2, 0.3, h);
			o.xy += S.sh * (un - ret);
		}
		if (h < 0.5) {
			vec4 sw = surf_swash_sec(S, t, -h);
			if (sw.x > 0.002) {
				o.xy += S.sh * sw.w;
			}
			o.w = max(o.w, sw.y);
		}
	}
	return o;
}

// SB5m.2 (бенч с ПК 06.11, «Ультра» - FSR 3.1 при масштабе 0.58: гребёнка из зубьев и мерцание вдоль вала, та же без
// густой полосы, в контейнере без апскейлера её нет): скорость волны прибоя у точки p (м/с, xz сцены, к берегу) -
// для векторов движения. Вершина сетки на фронте ходит вверх-вниз, а картинка (гребень, вал) едет к берегу: истории
// временного апскейлера (DLSS/FSR/TAA) нужен сдвиг вала, иначе гребень каждый кадр «новый» - дрожит и рвётся по
// дрожанию выборки. Гребень у линии - sqrt(g d_b), вал - бор sqrt(1.6 g h) по местной глубине h; берётся система
// с большей волной.
vec2 surf_wave_vel(vec2 p, float h) {
	vec2 v = vec2(0.0);
	if (!surf_on) {
		return v;
	}
	vec2 u = (p - surf_rect.xy) / surf_rect.z;
	if (u.x <= 0.0 || u.y <= 0.0 || u.x >= 1.0 || u.y >= 1.0) {
		return v;
	}
	float best = 0.0;
	for (int c = 0; c < 2; c++) {
		float idx = surf_map_u(p, c);
		if (idx < 0.5) {
			continue;
		}
		SurfSec S = surf_sec_u(idx);
		if (S.hb <= best) {
			continue;
		}
		best = S.hb;
		float d = dot(p - S.p, S.sh);
		float cl = sqrt(SURF_G * max(S.db, 0.3));
		float cb = sqrt(1.6 * SURF_G * clamp(h, 0.3, S.db));
		v = S.sh * min(mix(cl, cb, smoothstep(0.0, 4.0 * max(S.hb, 0.5), d)), 14.0);
	}
	return v;
}

#ifndef SURF_GLSL
// SB1: отладка поля фазы в точке p сцены в момент t: (цвет, доля) - 1: гребни (изолинии S - w t = 2 pi n, белые) и
// изобаты фазы через четверть периода; 2: Kr (синий - тень < 1 < красный - фокус)
vec4 surf_debug_color(vec2 p, float t) {
	if (surf_debug == 0 || surf_phase_rect.w < 1.5) {
		return vec4(0.0);
	}
	vec2 u = (p - surf_phase_rect.xy) / surf_phase_rect.z;
	if (any(lessThan(u, vec2(0.0))) || any(greaterThan(u, vec2(1.0)))) {
		return vec4(0.0);
	}
	float hn = 0.5 / surf_phase_rect.w;
	vec4 f = textureLod(surf_phase_tex, u * (1.0 - 2.0 * hn) + hn, 0.0);
	if (surf_debug == 2) {
		float k = f.y;
		vec3 c = k < 1.0 ? mix(vec3(0.1, 0.25, 0.9), vec3(0.9), clamp((k - 0.2) / 0.8, 0.0, 1.0))
			: mix(vec3(0.9), vec3(0.95, 0.2, 0.1), clamp((k - 1.0) / 0.6, 0.0, 1.0));
		return vec4(c, f.y > 0.0 ? 0.85 : 0.0);
	}
	float psi = t / surf_phase_wave.x - (f.x - surf_phase_wave.y) / 6.2831853;
	float q = fract(psi * 4.0);
	float fw = max(fwidth(psi * 4.0), 1e-3);
	float line = 1.0 - smoothstep(0.0, 1.5 * fw, min(q, 1.0 - q));
	float crest = fract(psi);
	float major = 1.0 - smoothstep(0.0, 1.5 * fwidth(psi), min(crest, 1.0 - crest));
	vec3 c = mix(vec3(0.05, 0.12, 0.35), vec3(0.15, 0.55, 0.75), crest);
	c = mix(c, vec3(1.0), max(major, line * 0.4));
	return vec4(c, 0.9);
}
#endif
