#[compute]
#version 450
#include "../fft_domain.gdshaderinc"
// Под водой (E2), эффект компоновщика после прозрачных. Каждый пиксель решает сам, над водой он или под:
// «линза» камеры - ближняя плоскость, растянутая до размера настоящего корпуса объектива (lens_half ~0.3 м)
// поперёк взгляда; уровень воды в её точке - плоскость моря у камеры (CPU-выборка Ocean, с ней совпадает физика)
// плюс мелкая рябь из текстуры FFT. Так кадр делится линией воды по мере погружения, линия идёт по волне, с
// мениском и бликом над ним, а не переключается целиком.
// Под водой: поглощение по каналам (Бер-Ламберт), рассеяние толщи маршем по лучу (16 шагов с дрожанием - TAA
// сглаживает): свет на каждой точке - солнце, прошедшее толщу над ней по преломлённому направлению, с узором
// фокусировки волн (якобиан FFT по месту, где луч вошёл в воду - так и получаются объёмные лучи; глубже
// размываются), тень корпуса судна, рассеянный свет неба и фонарик. Мутнее вода - лучи ярче рядом и короче.
// Предметы под водой: свет сверху гаснет по толще над ними, каустика; виньетка по краям.
// Взвесь (мутность): песок, планктон, водоросли - не частицами, а плотностью в марше: облака и слои мути (шум,
// дрейф с течением), профиль по глубине (песок гуще у дна, планктон - в верхних 40 м); где мути больше, там и
// свет рассеивается сильнее - облака светятся в лучах и фонарике. Видимые частицы («морской снег», песчинки) -
// точки в мировой сетке ячеек 0.3 м, обход ячеек вдоль луча до ~8 м: не мельче пикселя, вблизи размыты (не в
// фокусе), горят против солнца и в луче фонарика, дрейфуют, оседают, качаются на волне.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D depth_tex;
layout(rgba16f, set = 0, binding = 1) uniform restrict image2D color_img;
layout(set = 0, binding = 2, std140) uniform Params {
	mat4 inv_proj;
	mat4 cam;          // камера -> мир
	mat4 ship_inv;     // мир -> судно
	vec4 plane;        // высота воды у камеры, dh/dx, dh/dz, время
	vec4 screen;       // ш, в, 1/ш, 1/в
	vec4 absorb;       // поглощение rgb (1/м), мутность
	vec4 scatter;      // рассеяние rgb (1/м), отладка
	vec4 tint;         // цвет толщи rgb, растяжение линзы (размер объектива / ближняя плоскость)
	vec4 sun_col;      // прямой свет rgb, сила лучей
	vec4 sun_dir;      // к светилу xyz, огибающая волн у камеры
	vec4 amb_col;      // рассеянный свет неба rgb, номер кадра
	vec4 fft;          // плитки каскадов 1, 2, 3, FFT есть
	vec4 spot_pos;     // фонарик: место, вкл
	vec4 spot_dir;     // направление, cos внешнего конуса
	vec4 spot_col;     // цвет x сила, дальность
	vec4 ship_half;    // полуразмеры корпуса для тени (x, y-низ, z), y-верх
	vec4 misc;         // виньетка, cos внутреннего конуса фонарика, TAA, -
	vec4 pabs;         // взвесь: поглощение rgb (1/м, в среднем), неоднородность
	vec4 pscat;        // рассеяние rgb, глубина места (м)
	vec4 pw;           // доли песок, планктон, водоросли; доля ячеек с видимой частицей
	vec4 speck;        // цвет частиц rgb, размер (м)
	vec4 drift;        // течение и оседание xyz (м/с), размах качания на волне (м)
	vec4 misc2;        // угол пикселя (рад), -
} P;

layout(set = 0, binding = 3) uniform sampler2DArray disp_tex;    // dx, dy, dz
layout(set = 0, binding = 4) uniform sampler2DArray deriv_tex;   // sx, sz, J, пена

const float PI = 3.14159265;

float plane_h(vec3 w, vec3 c) {
	return P.plane.x + dot(P.plane.yz, w.xz - c.xz);
}

float fft_h(vec2 p) {
	float h = 0.0;
	for (int c = 1; c < 3; c++) {
		h += textureLod(disp_tex, vec3(fft_dom(p, c) / P.fft[c], float(c)), 0.0).y;
	}
	return h;
}

// уровень воды с рябью: плоскость у камеры + разность мелких волн относительно точки камеры
float water_h(vec3 w, vec3 c) {
	float h = plane_h(w, c);
	if (P.fft.w > 0.5) {
		h += (fft_h(w.xz) - fft_h(c.xz)) * P.sun_dir.w;
	}
	return h;
}

float caustic(vec2 p, float t) {
	vec2 q = p * 0.55;
	float c = 0.0;
	for (int i = 0; i < 2; i++) {
		vec2 o = vec2(t * (0.21 + 0.13 * float(i)), -t * (0.17 + 0.11 * float(i)));
		vec2 a = q * (1.0 + 0.7 * float(i)) + o;
		float v = sin(a.x * 2.1 + sin(a.y * 1.7 + t)) + sin(a.y * 2.3 + sin(a.x * 1.9 - t * 0.8));
		c += pow(clamp(1.0 - abs(v) * 0.6, 0.0, 1.0), 6.0);
	}
	return c;
}

vec3 to_world(vec2 uv, float d) {
	vec4 v = P.inv_proj * vec4(uv * 2.0 - 1.0, d, 1.0);
	return (P.cam * vec4(v.xyz / v.w, 1.0)).xyz;
}

float lum(vec3 c) {
	return dot(c, vec3(0.2126, 0.7152, 0.0722));
}

// узор лучей: фокусировка волн там, где преломлённый луч солнца вошёл в воду; z - глубина точки
float shaft_pattern(vec3 x, float z, vec3 R) {
	vec2 s = x.xz + R.xz / max(R.y, 0.3) * z;
	float lod = log2(1.0 + z * 0.35);
	float f = 1.0;
	if (P.fft.w > 0.5) {
		float j1 = textureLod(deriv_tex, vec3(fft_dom(s, 1) / P.fft.y, 1.0), lod).z;
		float j2 = textureLod(deriv_tex, vec3(s / P.fft.z, 2.0), lod + 0.5).z;
		f += ((1.0 - j1) * 0.6 + (1.0 - j2) * 1.4) * 5.0 * P.sun_dir.w;
	}
	// мелкая рябь - процедурная, с глубиной размывается
	float c = caustic(s * 1.3, P.plane.w * 1.4);
	f *= mix(1.0, 0.35 + c * 1.1, exp(-z * 0.07));
	return clamp(f, 0.08, 3.5);
}

// тень корпуса (бокс в осях судна) на луче к солнцу
float ship_shadow(vec3 x, vec3 R) {
	if (P.ship_half.w <= P.ship_half.y) {
		return 1.0;
	}
	vec3 o = (P.ship_inv * vec4(x, 1.0)).xyz;
	vec3 d = mat3(P.ship_inv) * R;
	vec3 bmin = vec3(-P.ship_half.x, P.ship_half.y, -P.ship_half.z);
	vec3 bmax = vec3(P.ship_half.x, P.ship_half.w, P.ship_half.z);
	vec3 inv = 1.0 / (abs(d) + 1e-5) * sign(d + 1e-7);
	vec3 t0 = (bmin - o) * inv;
	vec3 t1 = (bmax - o) * inv;
	vec3 tn = min(t0, t1);
	vec3 tf = max(t0, t1);
	float a = max(max(tn.x, tn.y), tn.z);
	float b = min(min(tf.x, tf.y), tf.z);
	if (b > max(a, 0.0)) {
		// мягкий край: чем дальше от корпуса точка, тем шире полутень
		float soft = clamp((b - max(a, 0.0)) / (2.0 + 0.08 * max(a, 0.0)), 0.0, 1.0);
		return 1.0 - soft * 0.92;
	}
	return 1.0;
}

// освещённость фонариком в точке x (без учёта поглощения), цвет
vec3 spot_light(vec3 x, out float dist) {
	vec3 l = P.spot_pos.xyz - x;
	dist = length(l);
	if (P.spot_pos.w < 0.5 || dist > P.spot_col.w) {
		return vec3(0.0);
	}
	float cone = smoothstep(P.spot_dir.w, P.misc.y, dot(-l / max(dist, 1e-3), P.spot_dir.xyz));
	float fade = 1.0 - smoothstep(P.spot_col.w * 0.7, P.spot_col.w, dist);
	return P.spot_col.rgb * cone * fade / (dist * dist + 0.25);
}

uvec3 pcg3(uvec3 v) {
	v = v * 1664525u + 1013904223u;
	v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
	v ^= v >> 16u;
	v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
	return v;
}

vec4 hash4(ivec3 c) {
	uvec3 a = pcg3(uvec3(c) + uvec3(0x9e37u, 0x7f4au, 0x2c1bu));
	uvec3 b = pcg3(a ^ uvec3(0x51u, 0x3a7u, 0x1f3u));
	return vec4(a, b.x) * (1.0 / 4294967295.0);
}

float vnoise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = x - i;
	f = f * f * (3.0 - 2.0 * f);
	ivec3 c = ivec3(i);
	return mix(mix(mix(hash4(c).x, hash4(c + ivec3(1, 0, 0)).x, f.x),
	               mix(hash4(c + ivec3(0, 1, 0)).x, hash4(c + ivec3(1, 1, 0)).x, f.x), f.y),
	           mix(mix(hash4(c + ivec3(0, 0, 1)).x, hash4(c + ivec3(1, 0, 1)).x, f.x),
	               mix(hash4(c + ivec3(0, 1, 1)).x, hash4(c + ivec3(1, 1, 1)).x, f.x), f.y), f.z);
}

// плотность взвеси в точке (1 - средняя): профиль по глубине по составу x облака/слои шума
float murk(vec3 x, float z) {
	float sand = 0.6 + 1.6 * exp(-max(P.pscat.w - z, 0.0) / 5.0);              // гуще у дна
	float pl = (1.0 + 0.6 * exp(-pow((z - 18.0) / 9.0, 2.0))) * (z > 40.0 ? exp(-(z - 40.0) / 30.0) : 1.0);
	float ws = P.pw.x + P.pw.y + P.pw.z;
	float prof = ws > 1e-3 ? (P.pw.x * sand + P.pw.y * pl + P.pw.z) / ws : 1.0;
	if (P.pabs.w <= 0.0) {
		return prof;
	}
	vec3 q = x - P.drift.xyz * P.plane.w;
	// слои (растянуты по горизонтали) + клубы; медленно меняются во времени
	float n = vnoise(q * vec3(0.06, 0.3, 0.06) + vec3(0.0, 0.0, P.plane.w * 0.01)) * 0.65
		+ vnoise(q * 0.35 + vec3(P.plane.w * 0.03, 0.0, 0.0)) * 0.35;
	return prof * max(1.0 + P.pabs.w * 2.4 * (n - 0.5), 0.04);
}

// видимые частицы вдоль луча: обход мировой сетки ячеек (в системе, что дрейфует с водой)
vec3 specks(vec3 camp, vec3 vdir, float dist, vec3 ext, vec3 ext_down, vec3 R, float sun_up) {
	if (P.pw.w <= 0.0) {
		return vec3(0.0);
	}
	float ext_min = max(min(ext.r, min(ext.g, ext.b)), 1e-3);
	float tmax = min(min(dist, 8.0), 3.5 / ext_min);
	const float CS = 0.3;
	float tt = P.plane.w;
	float zc = max(P.plane.x - camp.y, 0.0);
	// качание с волной (орбиты частиц воды, гаснут с глубиной) + течение и оседание
	vec3 off = P.drift.xyz * tt + P.drift.w * exp(-zc * 0.12)
		* vec3(sin(tt * 0.7), 0.6 * sin(tt * 0.7 + 1.57), cos(tt * 0.7) * 0.5);
	vec3 o = (camp - off) / CS;
	vec3 rd = vdir;
	vec3 sg = sign(rd);
	vec3 inv = 1.0 / max(abs(rd), vec3(1e-5));
	ivec3 cell = ivec3(floor(o));
	vec3 tnext = (vec3(cell) + max(sg, 0.0) - o) * sg * inv;   // параметр (в ячейках) до следующей грани
	float mu = dot(vdir, R);
	const float g = 0.8;
	float hg = (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * mu, 1.5);
	float pix = P.misc2.x;
	vec3 sum = vec3(0.0);
	float t = 0.0;
	for (int i = 0; i < 56; i++) {
		if (t * CS > tmax) {
			break;
		}
		vec4 h = hash4(cell);
		if (h.w < P.pw.w) {
			vec3 jit = 0.15 + 0.7 * h.xyz;
			// своё медленное покачивание частицы
			vec3 wob = 0.06 * vec3(sin(tt * (0.5 + h.y) + h.x * 6.28), sin(tt * (0.4 + h.z) + h.y * 6.28),
				sin(tt * (0.45 + h.x) + h.z * 6.28));
			vec3 pc = (vec3(cell) + jit) * CS + wob;          // в дрейфующей системе
			vec3 rel = pc - (camp - off);
			float tc = dot(rel, rd);
			if (tc > 0.05 && tc < tmax) {
				float perp = length(rel - rd * tc);
				// видимый размер - с запасом (ореол от рассеяния вокруг частицы), иначе миллиметровые песчинки
				// дальше метра - доли пикселя и не видны совсем
				float rp = P.speck.w * (1.2 + 3.5 * h.z * h.z);
				float blur = 0.005 * abs(tc - 2.0) / 2.0;      // не в фокусе (фокус ~2 м)
				float re = max(max(rp, tc * pix * 0.9), blur);
				float cover = (rp * rp) / (re * re) * exp(-perp * perp / (re * re));
				if (cover > 1e-4) {
					vec3 xw = pc + off;
					float z = max(plane_h(xw, camp) - xw.y, 0.0);
					vec3 li = P.sun_col.rgb * sun_up * exp(-ext_down * z / R.y) * mix(0.4, hg, 0.85) * P.sun_col.w
						+ P.amb_col.rgb * exp(-ext_down * z) * 0.6;
					float sd;
					vec3 fl = spot_light(xw, sd);
					li += fl * exp(-ext * sd) * 2.5;
					// у самой камеры - плавно гаснут (без среза по дистанции)
					sum += P.speck.rgb * li * cover * exp(-ext * tc) * (0.6 + 0.8 * h.x) * smoothstep(0.05, 0.35, tc);
				}
			}
		}
		// к следующей ячейке
		if (tnext.x < tnext.y && tnext.x < tnext.z) {
			t = tnext.x; tnext.x += inv.x; cell.x += int(sg.x);
		} else if (tnext.y < tnext.z) {
			t = tnext.y; tnext.y += inv.y; cell.y += int(sg.y);
		} else {
			t = tnext.z; tnext.z += inv.z; cell.z += int(sg.z);
		}
	}
	return sum * 1.1;
}

float ign(vec2 p, float frame) {
	p += 5.588238 * mod(frame, 64.0);
	return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (px.x >= int(P.screen.x) || px.y >= int(P.screen.y)) {
		return;
	}
	vec2 uv = (vec2(px) + 0.5) * P.screen.zw;
	vec3 camp = P.cam[3].xyz;
	// точка «линзы»: смещение по ближней плоскости от её центра, растянутое до размера объектива
	vec3 nc = to_world(vec2(0.5), 1.0);
	vec3 lens = nc + (to_world(uv, 1.0) - nc) * P.tint.w;
	float below = water_h(lens, camp) - lens.y;
	vec3 lens_up = nc + (to_world(uv + vec2(0.0, P.screen.w), 1.0) - nc) * P.tint.w;
	float edge = max(abs((water_h(lens_up, camp) - lens_up.y) - below), 1e-6);
	float line = 1.0 - smoothstep(0.0, 3.0 * edge, abs(below));
	// блик плёнки воды над линией (мениск тянется вверх по стеклу)
	float film = below < 0.0 ? exp(below / (10.0 * edge)) * (1.0 - line) : 0.0;
	if (below < -12.0 * edge) {
		return;
	}
	vec4 c = imageLoad(color_img, px);
	vec3 scene = c.rgb;
	if (below > 0.0) {
		float d = texelFetch(depth_tex, px, 0).r;
		vec3 vdir = normalize(to_world(uv, 0.5) - camp);
		float dist = 400.0;
		vec3 obj = camp + vdir * dist;
		if (d > 0.0) {
			obj = to_world(uv, d);
			dist = min(length(obj - camp), 400.0);
		}
		float turb = P.absorb.w;
		vec3 ext_b = (P.absorb.rgb + P.scatter.rgb) * turb;  // вода + растворённое (однородно)
		vec3 ext_p = (P.pabs.rgb + P.pscat.rgb) * turb;      // взвесь в среднем (в марше - по плотности murk)
		vec3 ext = ext_b + ext_p;                            // затухание по лучу взгляда (среднее)
		vec3 sca_b = P.scatter.rgb * turb;
		vec3 sca_p = P.pscat.rgb * turb;
		vec3 alb_m = (sca_b + sca_p) / max(ext, vec3(1e-4));
		vec3 ext_down = (P.absorb.rgb + P.pabs.rgb) * turb + (sca_b + sca_p) * 0.25;   // нисходящий свет (рассеянное вперёд не теряется)
		vec3 Ls = normalize(P.sun_dir.xyz);
		vec2 rxz = Ls.xz / 1.333;                           // преломлённый к солнцу (Снелл)
		vec3 R = vec3(rxz.x, sqrt(max(1.0 - dot(rxz, rxz), 0.05)), rxz.y);
		float sun_up = max(Ls.y, 0.0);
		// предмет под водой: свет сверху прошёл толщу над ним; фонарик - свой путь от камеры
		float obj_depth = d > 0.0 ? max(water_h(obj, camp) - obj.y, 0.0) : 0.0;
		if (obj_depth > 0.0) {
			vec3 k = exp(-ext_down * obj_depth / max(R.y, 0.3));
			vec3 dark = mix(vec3(1.0), k, 0.85);
			float sd;
			vec3 fl = spot_light(obj, sd);
			float f_air = lum(fl) / (lum(fl) + lum(P.sun_col.rgb) * sun_up + lum(P.amb_col.rgb) + 1e-4);
			dark = mix(dark, exp(-ext * sd), f_air);       // доля фонарика - гаснет на пути лампа -> предмет
			scene *= dark;
			scene += P.sun_col.rgb * k * caustic(obj.xz + R.xz / R.y * obj_depth, P.plane.w) * 0.12 * sun_up
				* ship_shadow(obj, R);
		}
		// рассеяние толщи: марш до видимости, остаток - аналитически
		float ext_min = max(min(ext.r, min(ext.g, ext.b)), 1e-3);
		float t_end = min(dist, 4.0 / ext_min);
		const int N = 16;
		// шаги гуще у камеры (t ~ i^2): там свет фонарика и самые заметные лучи; дрожание - только с TAA
		float j = P.misc.z > 0.5 ? ign(vec2(px), P.amb_col.w) : 0.5;
		float mu = dot(vdir, R);
		float g = 0.75;
		float hg = (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * mu, 1.5);   // x 4pi: среднее 1
		float phase = mix(1.0, hg, 0.7);
		vec3 albedo = alb_m;
		vec3 acc = vec3(0.0);
		vec3 Tprev = vec3(1.0);
		vec3 base = vec3(0.0);
		float t0 = 0.0;
		for (int i = 0; i < N; i++) {
			float a = (float(i) + 1.0) / float(N);
			float t1 = t_end * a * a;
			float t = mix(t0, t1, j);
			vec3 x = camp + vdir * t;
			float z = max(plane_h(x, camp) - x.y, 0.0);
			// взвесь здесь: гуще - сильнее гасит и ярче рассеивает (облака мути светятся в лучах)
			float dm = murk(x, z);
			vec3 ext_l = ext_b + ext_p * dm;
			vec3 alb_k = clamp((sca_b + sca_p * dm) / max(ext_l, vec3(1e-4)) / max(alb_m, vec3(1e-4)), vec3(0.3), vec3(3.0));
			vec3 sun_l = P.sun_col.rgb * sun_up * exp(-ext_down * z / R.y);
			vec3 amb_l = P.amb_col.rgb * exp(-ext_down * z);
			// фон толщи - цвет пресета; лучи - узор фокусировки и тень судна на солнечной части
			float pat = shaft_pattern(x, z, R) * ship_shadow(x, R);
			base = P.tint.rgb * 0.9 * (amb_l + sun_l * max(1.0 + (pat * phase - 1.0) * P.sun_col.w, 0.0));
			float sd;
			vec3 fl = spot_light(x, sd);
			base += fl * exp(-ext * sd) * albedo * mix(1.0, hg, 0.6) * 0.08;
			base *= alb_k;
			vec3 Tn = Tprev * exp(-ext_l * (t1 - t0));
			acc += base * (Tprev - Tn);
			Tprev = Tn;
			t0 = t1;
		}
		vec3 T = Tprev * exp(-ext * max(dist - t_end, 0.0));
		vec3 tail = P.tint.rgb * 0.9 * (P.amb_col.rgb * exp(-ext_down * max(plane_h(obj, camp) - obj.y, 0.0))
			+ P.sun_col.rgb * sun_up * exp(-ext_down * max(plane_h(obj, camp) - obj.y, 0.0) / R.y));
		acc += max(Tprev - T, vec3(0.0)) * mix(base, tail, 0.5);
		scene = scene * T + acc;
		scene += specks(camp, vdir, d > 0.0 ? dist : 400.0, ext, ext_down, R, sun_up);
		// виньетка: края кадра под водой темнее и гуще цветом воды
		vec2 q = (uv - 0.5) * vec2(P.screen.x * P.screen.w, 1.0);
		float v = smoothstep(0.35, 1.05, length(q) * 1.25) * P.misc.x;
		scene = mix(scene, scene * 0.35 + P.tint.rgb * lum(scene) * 0.4, v);
	}
	scene *= 1.0 - line * 0.6;
	scene += film * 0.06 * (P.sun_col.rgb * max(P.sun_dir.y, 0.0) + P.amb_col.rgb);
	if (P.scatter.w > 0.5) {   // отладка: полосы дальности (r), глубина есть (g), под водой (b)
		float d0 = texelFetch(depth_tex, px, 0).r;
		vec3 o0 = to_world(uv, max(d0, 1e-7));
		scene = vec3(fract(length(o0 - camp) / 10.0), d0 > 0.0 ? 1.0 : 0.0, below > 0.0 ? 1.0 : 0.0);
	}
	imageStore(color_img, px, vec4(scene, c.a));
}
