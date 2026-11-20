// Небо TerraSky (WS0, перенос sky_storm.gdshader Mariner): атмосфера (однократное рассеяние Рэлея и Ми с маршем
// вдоль луча и к солнцу - упрощённый Хиллер), солнце и луна дисками, звёзды и Млечный Путь (d3-celestial), молнии.
// Облака (WS1): слои марша (Cu, Cb, Sc, St, Ns, As, Ac) - из текстуры вычислительного прохода (CloudRenderer) или,
// в кубе отражений и без RenderingDevice, тем же маршем здесь (cloud_layers.gdshaderinc, меньше шагов); верхний
// ярус (Ci, Cc, Cs) - 2D-слои здесь же (волокна по ветру, рябь, пелена), гало 22° вокруг солнца и луны при Cs.
// Облака считаются в половинном разрешении.
shader_type sky;
render_mode use_half_res_pass;

uniform vec3 sun_dir = vec3(0.0, 0.4, -0.9);     // к солнцу
uniform vec3 moon_dir = vec3(0.0, -0.4, 0.9);
uniform float sun_intensity = 18.0;
uniform float moon_light = 0.02;
uniform vec3 night_amb = vec3(0.0);   // 15.11: то же, но только в кубе окружения (рассеянный свет на землю), небо не светлеет
uniform vec3 night_glow = vec3(0.0);   // 15.11: свечение ночного неба (звёзды, воздушное свечение): радиус-яркость, светит и землю (куб окружения)
uniform float moon_halo = 0.0;        // 15.11: ореол вокруг лунного диска (рассеяние в воздухе), 0..
uniform float px_ang = 0.0011;      // угол пикселя, рад (StormFX: поле зрения / высота кадра)
uniform float storm = 0.0;             // 0..1: тёмный низ облаков, дымка (CloudLayers.summary)
uniform float cloud_base = 1500.0;     // м: высота, на которой считается цвет солнца для облаков
uniform float time_s = 0.0;
// WS1: слои марша (CloudLayers.pack_march, по 6 vec4) и верхний ярус (pack_high, по 3 vec4)
uniform vec4 cl_lay[36];
uniform int cl_count = 0;
uniform vec4 hi_lay[9];
uniform int hi_count = 0;
uniform float halo = 0.0;              // 0..1: гало 22° (плотная пелена Cs)
uniform float cloud_haze = 40000.0;    // м: дальние облака уходят в дымку
uniform int fallback_steps = 40;       // запасной марш облаков (без вычислительного прохода)
uniform vec4 lightning = vec4(0.0, 1500.0, -6000.0, 0.0);   // xyz - точка вспышки (м от камеры), w - сила
uniform float exposure = 1.0;
uniform float sky_gain = 9.0;
// палитра неба (UI1, SkyPalette): оттенок зенита/горизонта/отражения в море при сохранённой яркости, доля sky_mix;
// насыщенность и яркость неба - всегда (1 - как физика)
uniform float sky_mix = 0.0;
uniform vec3 sky_zen = vec3(1.0);
uniform vec3 sky_hor = vec3(1.0);
uniform vec3 sky_sea = vec3(1.0);
uniform float sky_sat = 1.0;
uniform float sky_val = 1.0;          // яркость неба относительно солнца (под тонмаппер)
uniform sampler3D shape_noise : filter_linear, repeat_enable;     // шум формы 128^3 (как в CloudRenderer)
uniform sampler3D detail_noise : filter_linear, repeat_enable;    // деталь 32^3
uniform sampler2D clouds_tex : filter_linear, repeat_disable;   // вычислительные облака (CloudRenderer)
uniform bool use_cloud_tex = false;
uniform float cloud_sun_gain = 9.0;
uniform float cloud_amb_gain = 9.0;
uniform vec4 cl_lit[8];                // CL: свет облаков (CloudLight.pack) - общий с CloudRenderer
uniform sampler2D moon_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float moon_radius = 0.009;     // угловой радиус диска, рад (настоящий ~0.0045; StormFX.moon_size)
uniform float sun_radius = 0.0093;     // угловой радиус солнца, рад (настоящий 0.00465; StormFX.sun_size)

#define LAYER(i) cl_lay[i]
#define LAYER_COUNT cl_count
#define LIT(i) cl_lit[i]
#define SHAPE_TEX shape_noise
#define DETAIL_TEX detail_noise
#define CL_TIME time_s
#include "res://addons/terra_sky/shaders/clouds/cloud_layers.gdshaderinc"

const float R_A = 6471000.0;
const vec3 BETA_R = vec3(5.8e-6, 13.5e-6, 33.1e-6);
const float BETA_M = 21e-6;
const float H_R = 8000.0;
const float H_M = 1200.0;


vec3 pal_tint(vec3 c, vec3 t, float k) {
	float l = dot(c, vec3(0.2126, 0.7152, 0.0722));
	float lt = max(dot(t, vec3(0.2126, 0.7152, 0.0722)), 0.05);
	return mix(c, t / lt * l, k);
}

vec2 ray_sphere(vec3 ro, vec3 rd, float r) {
	float b = dot(ro, rd);
	float c = dot(ro, ro) - r * r;
	float d = b * b - c;
	if (d < 0.0) {
		return vec2(-1.0);
	}
	d = sqrt(d);
	return vec2(-b - d, -b + d);
}

float hg(float c, float g) {
	float g2 = g * g;
	return (1.0 - g2) / (4.0 * PI * pow(1.0 + g2 - 2.0 * g * c, 1.5));
}

// оптическая толща от точки (от центра Земли) к светилу: функция Чепмена (cloud_layers.gdshaderinc) - дешевле марша
// и без ступеньки земной тени
vec3 light_od(vec3 p, vec3 l) {
	float r = length(p);
	return cl_light_tau(r - R_E, dot(p, l) / r);
}

vec3 atmosphere(vec3 ro, vec3 rd, vec3 l, float intensity, float max_t) {
	vec2 ta = ray_sphere(ro, rd, R_A);
	float tg = ray_sphere(ro, rd, R_E).x;
	float t_end = ta.y;
	if (tg > 0.0) {
		t_end = min(t_end, tg);
	}
	t_end = min(t_end, max_t);
	float dt = t_end / 12.0;
	vec3 sum_r = vec3(0.0);
	vec3 sum_m = vec3(0.0);
	float od_r = 0.0;
	float od_m = 0.0;
	for (int i = 0; i < 12; i++) {
		vec3 p = ro + rd * dt * (float(i) + 0.5);
		float h = max(length(p) - R_E, 0.0);
		float hr = exp(-h / H_R) * dt;
		float hm = exp(-h / H_M) * dt;
		od_r += hr;
		od_m += hm;
		vec3 tau = BETA_R * od_r + vec3(BETA_M * 1.1 * od_m) + light_od(p, l);
		vec3 att = exp(-tau);
		sum_r += att * hr;
		sum_m += att * hm;
	}
	float mu = dot(rd, l);
	float pr = 3.0 / (16.0 * PI) * (1.0 + mu * mu);
	float pm = hg(mu, 0.76);
	vec3 c = sky_gain * intensity * (sum_r * BETA_R * pr + sum_m * BETA_M * pm);
	// многократное рассеяние (нет в марше): у горизонта небо белеет, а не краснеет
	float lum = dot(c, vec3(0.2126, 0.7152, 0.0722));
	float hz = exp(-max(rd.y, 0.0) * 9.0);
	// у низкого солнца не белеет: закатный горизонт - оранжевый (CL)
	return mix(c, vec3(lum) * vec3(0.92, 0.96, 1.05), hz * 0.55 * smoothstep(0.03, 0.3, l.y));
}

// ---------------- WS1: верхний ярус (Ci, Cc, Cs) - 2D-слои ----------------

// оптическая толща (по вертикали) верхнего слоя i в точке q (м, мир со сносом)
float hi_tau(int i, vec2 q) {
	vec4 HA = hi_lay[i * 3];
	vec4 HB = hi_lay[i * 3 + 1];
	vec4 HC = hi_lay[i * 3 + 2];
	vec2 wd = HB.zw;
	float u = dot(q, wd);
	float v = dot(q, vec2(-wd.y, wd.x));
	float cov = HA.y;
	float wc = textureLod(shape_noise, vec3(q.x / 60000.0, 0.21, q.y / 60000.0), 0.0).r;
	float cmap = cl_cov_map(wc, cov);
	if (cmap <= 0.001) {
		return 0.0;
	}
	int kind = int(HA.w + 0.5);
	// волокна, вытянутые по ветру высоты: гребни шума (1 - |2n - 1|) - тонкие нити
	float n1 = textureLod(shape_noise, vec3(u / 42000.0, 0.13, v / 2600.0), 0.0).r;
	float n2 = textureLod(shape_noise, vec3(u / 17000.0, 0.47, v / 950.0), 0.0).r;
	// r шума формы - узкий (0.55..0.8, среднее 0.67): растянуть до 0..1, гребни - на середине
	n1 = clamp((n1 - 0.55) / 0.24, 0.0, 1.0);
	n2 = clamp((n2 - 0.55) / 0.24, 0.0, 1.0);
	float fib = pow(1.0 - abs(n1 * 2.0 - 1.0), 5.0) * 0.75 + pow(1.0 - abs(n2 * 2.0 - 1.0), 8.0) * 0.55;
	float pat = 0.0;
	if (kind == 0) {
		// Ci fibratus (CL): широкие мягкие мазки пучками, изогнутые (сдвиг поперёк ветра крупным шумом), внутри -
		// мягкие волокна; между пучками чисто (не равномерная штриховка по всему небу)
		float bend = textureLod(shape_noise, vec3(u / 70000.0, 0.91, v / 40000.0), 0.0).r;
		float vb = v + (clamp((bend - 0.55) / 0.24, 0.0, 1.0) - 0.5) * 9000.0;
		float band = textureLod(shape_noise, vec3(u / 52000.0, 0.83, vb / 7000.0), 0.0).r;
		band = smoothstep(0.62, 0.76, band);
		float f1 = textureLod(shape_noise, vec3(u / 26000.0, 0.13, vb / 1500.0), 0.0).r;
		float f2 = textureLod(shape_noise, vec3(u / 9000.0, 0.47, vb / 520.0), 0.0).r;
		f1 = clamp((f1 - 0.55) / 0.24, 0.0, 1.0);
		f2 = clamp((f2 - 0.55) / 0.24, 0.0, 1.0);
		float soft = pow(1.0 - abs(f1 * 2.0 - 1.0), 2.0) * 0.6 + pow(1.0 - abs(f2 * 2.0 - 1.0), 3.0) * 0.4;
		pat = band * (0.35 + 0.9 * soft) * 1.7;
	} else if (kind == 1) {
		// Ci uncinus: «когти» - плотная голова и загнутый хвост по ветру
		vec2 g = vec2(u / 5200.0, v / 2300.0);
		vec2 gi = floor(g);
		float best = 0.0;
		for (int yy = -1; yy <= 1; yy++) {
			for (int xx = -1; xx <= 1; xx++) {
				vec2 id = gi + vec2(float(xx), float(yy));
				vec4 h = cl_hash42(id + vec2(HC.y * 17.0, 3.0));
				if (h.x > clamp(cov * 1.3, 0.0, 1.0)) {
					continue;
				}
				vec2 dv = g - (id + vec2(0.2) + 0.6 * h.yz);
				float a = dv.x + 0.35;
				if (a < -0.1 || a > 1.4) {
					continue;
				}
				float bend = (h.w - 0.5) * 0.7 * a * a;
				float w = mix(0.025, 0.1, clamp(a, 0.0, 1.0));
				float tail = exp(-pow((dv.y - bend) / w, 2.0)) * (1.0 - smoothstep(0.5, 1.35, a)) * smoothstep(-0.05, 0.08, a);
				float head = exp(-(a * a / 0.004 + dv.y * dv.y / 0.003));
				best = max(best, tail * 0.75 + head * 1.4);
			}
		}
		pat = best * (0.7 + 0.5 * fib) + fib * 0.15;
	} else if (kind == 2) {
		// Cc: мелкие зёрна-хлопья рябью (undulatus - чёткие гряды поперёк ветра)
		vec4 s = textureLod(shape_noise, vec3(u / (1700.0 * HC.x), 0.71, v / 1700.0), 0.0);
		float grain = smoothstep(0.5, 0.72, s.b) * 0.9 + smoothstep(0.55, 0.75, s.g) * 0.3;
		float rip = 0.55 + 0.45 * sin(u / 480.0 * 6.2831853 + s.g * 4.0);
		pat = grain * mix(1.0, rip, HC.x < 0.9 ? 1.0 : 0.5);
	} else {
		// Cs: почти ровная пелена (fibratus - с волокнами)
		float lo = textureLod(shape_noise, vec3(q.x / 25000.0, 0.29, q.y / 25000.0), 0.0).r;
		pat = 0.7 + 0.35 * clamp((lo - 0.55) / 0.24, 0.0, 1.0) + (kind == 4 ? fib * 0.6 : fib * 0.12);
	}
	return HA.z * pat * cmap;
}

// верхние слои по лучу: rgb - свет (уже в цвете), a - пропускание. Свет светила - на высоте слоя (CL: перистые
// ещё красные после заката), окружающий - небо сверху (LIT(1))
vec4 high_clouds(vec3 ro, vec3 rd, vec3 l) {
	vec3 col = vec3(0.0);
	float T = 1.0;
	if (hi_count <= 0) {
		return vec4(col, T);
	}
	vec3 o = vec3(0.0, R_E + ro.y, 0.0);
	float mu = dot(rd, l);
	// лёд: вперёд (мягче, чем капли - иначе пелена у солнца выжигается), плюс многократное рассеяние
	float ph = (mix(cl_hg(mu, 0.6), cl_hg(mu, -0.2), 0.3) + 0.04) * 0.35;
	vec3 amb = LIT(1).rgb * LIT(4).w * 0.75;
	for (int i = 0; i < 3; i++) {
		if (i >= hi_count) {
			break;
		}
		vec4 HA = hi_lay[i * 3];
		vec2 ts = cl_sphere(o, rd, R_E + HA.x);
		float t = ro.y < HA.x ? ts.y : ts.x;
		if (t <= 0.0) {
			continue;
		}
		vec3 pc = o + rd * t;
		float cz = max(dot(rd, normalize(pc)), 0.06);
		vec2 q = ro.xz + rd.xz * t - hi_lay[i * 3 + 1].xy;
		float tau = hi_tau(i, q) / cz;
		float a = (1.0 - exp(-tau)) * exp(-t / 160000.0);
		vec3 sc = LIT(0).rgb;
		if (LIT(0).w > 0.5) {
			sc *= exp(-cl_light_tau(HA.x, dot(pc, l) / length(pc)));
		}
		col += T * (sc * ph + amb) * a;
		T *= 1.0 - a;
	}
	return vec4(col, T);
}

// гало 22°: кольцо вокруг светила, изнутри красноватое, снаружи белое, внутри кольца небо чуть темнее
vec3 halo_ring(vec3 rd, vec3 l, vec3 c) {
	float ang = degrees(acos(clamp(dot(rd, l), -1.0, 1.0)));
	float x = ang - 22.0;
	float ring = x < 0.0 ? exp(-x * x / 0.25) - 0.12 * (1.0 - smoothstep(-8.0, -0.5, x)) : exp(-x * x / 0.6) * 0.5 + 0.5 * exp(-x / 3.0);
	vec3 hc = mix(vec3(1.0, 0.5, 0.3), vec3(0.85, 0.92, 1.0), smoothstep(-0.6, 2.0, x));
	return c * hc * ring;
}

// Ночное небо по каталогу (как X-Ray 1.7 net557): звёзды Hipparcos до 6.5^m (data/sky/stars.bin, SkyCatalog) в
// экваториальных J2000, поворот в мир - небесная механика (StormFX.star_basis: широта, долгота, дата, время).
// Ячейки - куб 24x24 на грань в экваториальных; звезда записана во все ячейки, которых касается её пятно, - пикселю
// хватает своей ячейки. Пятно - гаусс не меньше пикселя, поток 10^(-0.4 m), яркие чуть крупнее; у горизонта
// гаснут (толща воздуха, ~0.25^m на массу воздуха) и мерцают сильнее. Млечный Путь - карта яркости по контурам
// d3-celestial (data/sky/milkyway.bin) с мелкой клочковатостью, к центру Галактики теплее.
uniform sampler2D stars_a : filter_nearest, repeat_disable;     // xyz - направление, w - звёздная величина
uniform sampler2D stars_b : filter_nearest, repeat_disable;     // rgb - цвет (линейный)
uniform sampler2D star_cells : filter_nearest, repeat_disable;  // r - начало, g - число записей
uniform sampler2D milkyway : filter_linear_mipmap, repeat_enable;
uniform mat3 world_to_eq = mat3(1.0);
uniform int star_cols = 256;
uniform int star_cell_n = 24;
uniform float star_gain = 1.0;         // яркость звёзд (настройка неба)
uniform float mw_gain = 1.0;           // яркость Млечного Пути
uniform bool catalog_ready = false;
// метеоры (SkyMeteors.pack): xyz начала и конца пути, w — доля пути головы и яркость; x — свечение следа, y — зелень
uniform vec4 met_a[4];
uniform vec4 met_b[4];
uniform vec4 met_c[4];
uniform int met_count = 0;

// 13.11: метеоры — тонкая черта по дуге большого круга от начала к голове: хвост 35 % пути, ярче к голове, голова —
// пятно; после пролёта — слабое свечение следа на всём пути (у ярких). Ширина — пиксель (как звёзды).
vec3 meteors(vec3 rd) {
	vec3 acc = vec3(0.0);
	float sig = max(px_ang, 0.0002) * 0.8;
	for (int i = 0; i < met_count; i++) {
		vec3 a = met_a[i].xyz;
		vec3 b = met_b[i].xyz;
		vec3 n = cross(a, b);
		float sl = length(n);
		if (sl < 1e-6) {
			continue;
		}
		n /= sl;
		float perp = asin(clamp(dot(rd, n), -1.0, 1.0));
		if (abs(perp) > sig * 8.0 || dot(rd, a) < 0.0) {
			continue;
		}
		float tot = atan(sl, dot(a, b));
		vec3 rp = rd - n * dot(rd, n);
		float s = atan(dot(rp, cross(n, a)), dot(rp, a)) / tot;
		float head = met_a[i].w;
		float tail = max(head - 0.35, 0.0);
		float line = exp(-perp * perp / (sig * sig));
		float along = (s >= tail && s <= head) ? pow((s - tail) / max(head - tail, 1e-4), 3.0) : 0.0;
		float dh = (s - head) * tot;
		float hd = exp(-(dh * dh + perp * perp) / (sig * sig * 2.25)) * 1.5;
		float trn = (s >= 0.0 && s <= head) ? met_c[i].x * 0.12 * exp(-perp * perp / (sig * sig * 6.0)) : 0.0;
		vec3 c = mix(vec3(0.92, 0.95, 1.0), vec3(0.72, 1.0, 0.78), met_c[i].y * smoothstep(0.3, 1.0, hd));
		acc += c * (met_b[i].w * 4.0 * (line * along + hd) + trn);
	}
	return acc;
}

ivec2 star_cell(vec3 v) {
	vec3 a = abs(v);
	int face;
	vec2 uv;
	if (a.x >= a.y && a.x >= a.z) { face = v.x > 0.0 ? 0 : 1; uv = v.yz / a.x; }
	else if (a.y >= a.z) { face = v.y > 0.0 ? 2 : 3; uv = v.xz / a.y; }
	else { face = v.z > 0.0 ? 4 : 5; uv = v.xy / a.z; }
	ivec2 ij = min(ivec2((uv + 1.0) * 0.5 * float(star_cell_n)), ivec2(star_cell_n - 1));
	return ivec2(ij.y * star_cell_n + ij.x, face);
}

float hash31(vec3 p) {
	p = fract(p * 0.3183099 + 0.1);
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float vnoise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash31(i), hash31(i + vec3(1, 0, 0)), f.x), mix(hash31(i + vec3(0, 1, 0)), hash31(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash31(i + vec3(0, 0, 1)), hash31(i + vec3(1, 0, 1)), f.x), mix(hash31(i + vec3(0, 1, 1)), hash31(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

// rd - мир; air - масса воздуха; возвращает свет звёзд и Млечного Пути
vec3 night_sky(vec3 rd, float air) {
	vec3 e = normalize(world_to_eq * rd);
	float ext = pow(10.0, -0.4 * 0.25 * (air - 1.0));
	// Млечный Путь
	float lon = atan(e.y, e.x);
	float lat = asin(clamp(e.z, -1.0, 1.0));
	vec2 muv = vec2(lon / 6.2831853 + 0.5, 0.5 - lat / 3.14159265);
	float mw = texture(milkyway, muv).r;
	vec3 acc = vec3(0.0);
	if (mw > 0.002) {
		float clump = vnoise(e * 90.0) * 0.6 + vnoise(e * 260.0) * 0.4;
		mw *= 0.55 + 0.9 * clump;
		vec3 gc = vec3(-0.0548755, -0.8734371, -0.4838350);    // центр Галактики (RA 266.4°, Dec -28.9°)
		vec3 mcol = mix(vec3(0.8, 0.88, 1.0), vec3(1.0, 0.86, 0.66), smoothstep(0.3, 0.95, dot(e, gc)));
		acc += mcol * mw * 0.035 * mw_gain;
	}
	// звёзды своей ячейки
	ivec2 c = star_cell(e);
	vec2 cell = texelFetch(star_cells, c, 0).rg;
	int start = int(cell.r);
	int cnt = min(int(cell.g), 40);
	float px = max(px_ang, 0.0002);
	float scint = clamp((air - 1.0) / 8.0, 0.0, 1.0);
	for (int i = 0; i < cnt; i++) {
		int idx = start + i;
		ivec2 t = ivec2(idx % star_cols, idx / star_cols);
		vec4 s = texelFetch(stars_a, t, 0);
		float ang = length(cross(s.xyz, e));
		float sig = px * (0.6 + 0.12 * max(2.5 - s.w, 0.0));
		if (ang > sig * 4.0 || dot(s.xyz, e) < 0.0) {
			continue;
		}
		// поток 10^(-0.4 m) с поджатием (^0.6): глаз ночью видит и 6^m, а Сириус не выжигает кадр
		float flux = pow(10.0, -0.4 * 0.6 * s.w);
		float spot = exp(-ang * ang / (sig * sig)) * (0.6 * px / sig) * (0.6 * px / sig);
		float h = fract(float(idx) * 0.61803);
		float tw = 1.0 + (0.08 + 0.45 * scint) * sin(time_s * (11.0 + h * 9.0) + h * 40.0);
		acc += texelFetch(stars_b, t, 0).rgb * flux * spot * tw * 4.0 * star_gain;
	}
	return acc * ext;
}

void sky() {
	vec3 rd = EYEDIR;
	vec3 l = normalize(sun_dir);
	vec3 ro = vec3(0.0, max(POSITION.y, 2.0), 0.0);
	vec3 cw = vec3(POSITION.x, max(POSITION.y, 2.0), POSITION.z);   // камера в мире: облака стоят на месте
	vec3 o = ro + vec3(0.0, R_E, 0.0);
	if (AT_CUBEMAP_PASS || AT_HALF_RES_PASS) {
		bool cube = AT_CUBEMAP_PASS;
		// куб окружения (свет и отражения для всего): ниже горизонта - море (как в Mariner), а не продолжение
		// неба: море отражает небо по Френелю и чуть светится толщей
		float sea_cos = 0.0;
		if (cube && rd.y < 0.0) {
			sea_cos = -rd.y;
			rd = normalize(vec3(rd.x, -rd.y, rd.z));
		}
		vec3 rd_a = vec3(rd.x, max(rd.y, 0.0005), rd.z);   // ниже горизонта - как у горизонта
		vec3 sky_s = atmosphere(o, normalize(rd_a), l, sun_intensity, 1e9);
		vec3 sky_m = atmosphere(o, normalize(rd_a), normalize(moon_dir), sun_intensity * moon_light * 0.08, 1e9);   // 12.11: ×4
		// 15.11: лунный свет в атмосфере — не солнечный: у глаза в темноте (сумеречное зрение) небо от луны — тусклое, ровное, синее,
		// без закатной жёлто-зелёной полосы у горизонта и без прямого ореола Ми (ореол — отдельный, moon_halo)
		float ml = dot(sky_m, vec3(0.2126, 0.7152, 0.0722));
		sky_m = ml * vec3(0.5, 0.72, 1.0) * 1.25;
		vec3 sky = sky_s + sky_m;
		vec3 ld = normalize(moon_dir);
		if (LIT(0).w > 0.5) {
			ld = l;
		}
		vec4 c;
		if (use_cloud_tex && !cube) {
			c = texture(clouds_tex, SCREEN_UV);       // вычислительный проход (CloudRenderer)
		} else {
			float jit = fract(sin(dot(rd.xz, vec2(12.9898, 78.233))) * 43758.5453);
			c = cl_march(cw, rd, ld, cube ? 14.0 : float(fallback_steps), jit, cube ? 2 : 4, cloud_haze, cube ? 40000.0 : 90000.0);
		}
		// облака - уже в цвете (свет светила на высоте облака, небо, дымка - в марше, CL)
		vec4 cl = vec4(max(c.rgb, vec3(0.0)), clamp(c.a, 0.0, 1.0));
		vec3 amb_top = LIT(1).rgb;
		// молния подсвечивает облака изнутри
		if (lightning.w > 0.0) {
			vec2 tb = ray_sphere(o, rd, R_E + cloud_base);
			vec3 pb = ro + rd * max(tb.y, 0.0);
			cl.rgb += vec3(0.75, 0.8, 1.0) * lightning.w * 40.0 * exp(-length(pb - lightning.xyz) / 2500.0) * (1.0 - c.a);
		}
		// верхний ярус - над слоями марша; гало - в пелене Cs (под плотными облаками не видно)
		vec4 hi = high_clouds(cw, rd, ld);
		if (halo > 0.0 && !cube) {
			vec3 sc = LIT(0).rgb * exp(-light_od(o + vec3(0.0, 8000.0, 0.0), ld));
			hi.rgb += halo_ring(rd, ld, sc * 0.09 * halo) * (1.0 - hi.a * 0.5);
		}
		vec3 col = (sky * hi.a + hi.rgb) * cl.a + cl.rgb;
		// дымка у самого горизонта (шторм - сильнее): свет воздуха (CL: тот же, что у дальних облаков)
		float haze = exp(-max(rd.y, 0.0) * mix(30.0, 8.0, storm));
		col = mix(col, cl_air(rd) * 0.6 + sky_s * 0.4 * mix(1.0, 0.4, storm), haze * mix(0.1, 0.65, storm) * smoothstep(-0.05, 0.02, rd.y));
		if (sky_mix > 0.0) {
			col = pal_tint(col, mix(sky_hor, sky_zen, smoothstep(0.0, 0.5, rd.y)), sky_mix);
		}
		if (sky_sat != 1.0 || sky_val != 1.0) {
			float pl = dot(col, vec3(0.2126, 0.7152, 0.0722));
			col = max(mix(vec3(pl), col, sky_sat), vec3(0.0)) * sky_val;
		}
		if (sea_cos > 0.0) {
			// неровное море: отражение размыто и темнее у горизонта, пена - белее
			float F = 0.02 + 0.98 * pow(clamp(1.0 - sea_cos, 0.0, 1.0), 5.0);
			F = mix(F, 0.06, 0.35 + 0.4 * storm) * mix(1.0, 0.8, storm);
			float zl2 = dot(amb_top, vec3(0.2126, 0.7152, 0.0722));
			vec3 upwell = zl2 * vec3(0.012, 0.03, 0.045) + amb_top * storm * storm * 0.06;
			col = col * F + upwell;
			if (sky_mix > 0.0) {
				col = pal_tint(col, sky_sea, sky_mix);
			}
		}
		col += (cube ? night_amb : night_glow) * (1.0 + 1.5 * (1.0 - clamp(rd.y, 0.0, 1.0)));
		COLOR = col * exposure;
		ALPHA = cube ? 1.0 : cl.a * hi.a;     // пропускание облаков - для дисков солнца и луны в полном разрешении
	} else {
		vec3 col = HALF_RES_COLOR.rgb;
		// диски солнца и луны - в полном разрешении, гасятся облаками (доля прозрачности - по яркости)
		float sd = dot(rd, normalize(sun_dir));
		// диск солнца радиуса sun_radius (тот же, что у блика на воде - fx_sun_radius); яркость - обратно площади
		// (крупнее диск - не ярче в сумме), мягкий край ~15 % радиуса
		float sun_disk = smoothstep(cos(sun_radius), cos(sun_radius * 0.85), sd) * min(pow(0.00465 / sun_radius, 2.0) * 4.0, 4.0);
		vec3 sun_t = exp(-light_od(o, normalize(sun_dir)));
		col += sun_disk * sun_t * sun_intensity * 10.0 * smoothstep(-0.02, 0.0, rd.y) * exposure * HALF_RES_COLOR.a;
		// луна: фотография диска; фаза - освещение шара солнцем (терминатор), пепельный свет на тёмной части
		vec3 mdir = normalize(moon_dir);
		vec3 mr = normalize(cross(vec3(0.0, 1.0, 0.0), mdir));
		vec3 mu = cross(mdir, mr);
		vec2 q = vec2(dot(rd, mr), dot(rd, mu)) / moon_radius;
		float cloud_t = HALF_RES_COLOR.a;
		// звёзды и Млечный Путь - в полном разрешении, за луной; под облаками гаснут по их пропусканию; днём
		// не видны (небо ярче на порядки) - считать незачем
		float sun_alt = normalize(sun_dir).y;
		vec3 stars = vec3(0.0);
		if (catalog_ready && rd.y > 0.0 && sun_alt < 0.12) {
			float air = 1.0 / (rd.y + 0.15 * pow(max(degrees(asin(rd.y)) + 3.885, 0.01), -1.253));
			float vis = 1.0 - smoothstep(-0.03, 0.12, sun_alt);
			stars = night_sky(rd, air) * cloud_t * vis * smoothstep(0.0, 0.03, rd.y) * exposure;
		}
		if (met_count > 0 && rd.y > 0.0) {
			stars += meteors(rd) * cloud_t * (1.0 - smoothstep(-0.05, 0.1, sun_alt)) * smoothstep(0.0, 0.03, rd.y) * exposure;
		}
		// 12.11: луна закрывает только то, что за атмосферой (звёзды), а не свет неба перед ней: свет диска
		// добавляется к небу. Раньше диск замещал небо — днём у молодой луны рядом с солнцем был тёмный круг
		// («на небе луна, а не солнце»)
		float m_occ = 0.0;
		if (dot(rd, mdir) > 0.0 && dot(q, q) < 1.3) {
			vec4 mt = texture(moon_tex, vec2(0.5 - q.x * 0.5, 0.5 - q.y * 0.5));
			float z = sqrt(max(1.0 - dot(q, q), 0.0));
			vec3 n = normalize(q.x * mr + q.y * mu - z * mdir);   // нормаль шара к зрителю
			float lit = smoothstep(-0.05, 0.12, dot(n, normalize(sun_dir)));
			float shine = mix(0.012, 1.0, lit);
			vec3 mcol = mt.rgb * mt.rgb * shine * 1.6;
			// 13.11: днём луна освещена тем же солнцем, что и небо: её яркость — доля яркости неба за ней (бледный диск
			// на голубом, как в жизни); без этого днём луна (+0.15) терялась на небе (~2) и не была видна вовсе
			float day_m = smoothstep(-0.05, 0.15, sun_alt);
			mcol += mt.rgb * lit * day_m * 0.8 * dot(col, vec3(0.2126, 0.7152, 0.0722));
			m_occ = mt.a * smoothstep(-0.02, 0.01, rd.y);
			col += mcol * cloud_t * m_occ;
		}
		col += stars * (1.0 - m_occ);
		if (moon_halo > 0.0 && dot(rd, mdir) > 0.0) {
			// ореол луны: узкое яркое ядро и широкое мягкое гало; облака перед ним гасят (cloud_t)
			float ang = acos(clamp(dot(rd, mdir), -1.0, 1.0));
			float hg = 0.5 * exp(-ang / (moon_radius * 5.0)) + 0.05 * exp(-ang / (moon_radius * 45.0));
			col += vec3(0.62, 0.72, 1.0) * hg * moon_halo * cloud_t * smoothstep(-0.02, 0.03, rd.y) * exposure;
		}
		COLOR = col;
	}
}
