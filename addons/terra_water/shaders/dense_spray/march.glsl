#[compute]
#version 450
// Плотная взвесь (DenseSpray): трассировка объёма в половинном разрешении (по осям - четверть пикселей, как у
// дыма CS2). Луч от камеры - через коробку сетки до глубины сцены; шаг со смещением по шуму (по кадрам меняется),
// плотность - сетка (трилинейно) x край клубов 3D-шумом в точке луча (мельче вокселя); свет: тень от солнца
// (несколько шагов к солнцу), приближённое многократное рассеяние (октавы: слабее ослабление, шире фаза -
// светлая и в тени, как облако, а не серый дым), небо сверху/снизу. Выход: rgb - рассеянный свет, a - пропускание.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D depth_tex;   // глубина сцены (полное разрешение)
layout(set = 0, binding = 1) uniform sampler3D dens_tex;    // плотность (0..1)
layout(set = 0, binding = 2) uniform sampler3D noise_tex;   // rgba: клубы (см. noise.glsl), повтор
layout(rgba16f, set = 0, binding = 3) uniform restrict writeonly image2D out_img;

layout(set = 0, binding = 4, std140) uniform U {
	mat4 inv_proj;
	mat4 view_to_world;
	vec4 grid_origin;   // xyz - угол сетки (мир), w - клетка, м
	vec4 grid_dim;      // xyz - клеток, w - время, с
	vec4 sun_dir;       // xyz - к солнцу (мир), w - сила
	vec4 sun_col;       // rgb, w - фаза g (вперёд)
	vec4 amb_top;       // небо сверху (rgb), w - альбедо
	vec4 amb_bot;       // снизу (отражённое от моря/земли)
	vec4 prm;           // x - ослабление при плотности 1 (1/м), y - шагов, z - шагов тени, w - масштаб шума (1/м)
	vec4 prm2;          // x - сила края (эрозия), y - сила мелких клубов, z - октав рассеяния, w - кадр
	vec4 wind;          // xyz - снос рисунка (м/с), w - -
	vec4 screen;        // xy - размер выхода, zw - размер глубины
	vec4 sea;           // rgb - цвет взвеси у воды (цвет моря), w - уровень моря (мир, м)
	vec4 sea2;          // x - высота перехода к белому (м), y - радиус «массы» (м): цвет моря только у большой толщи; z - рельеф 0..1
} P;

float hg(float c, float g) {
	float g2 = g * g;
	return (1.0 - g2) / (4.0 * 3.14159265 * pow(max(1.0 + g2 - 2.0 * g * c, 1e-4), 1.5));
}

float ign(vec2 p, float frame) {
	p += frame * 5.588238;
	return fract(52.9829189 * fract(0.06711056 * p.x + 0.00583715 * p.y));
}

vec3 grid_size() {
	return P.grid_dim.xyz * P.grid_origin.w;
}

float base_density(vec3 wp) {
	vec3 uvw = (wp - P.grid_origin.xyz) / grid_size();
	if (any(lessThan(uvw, vec3(0.0))) || any(greaterThan(uvw, vec3(1.0)))) {
		return 0.0;
	}
	// насыщение: густая середина не «заливает» пороги клубов - край остаётся бугристым
	float r = texture(dens_tex, uvw).r;
	return 1.0 - exp(-1.6 * r);
}

float remap(float v, float a, float b, float c, float d) {
	return c + (v - a) / max(b - a, 1e-4) * (d - c);
}

// плотность с краем клубов: основа сетки «изъедается» шумом (сильнее у края, где основа мала)
float density(vec3 wp, float base) {
	vec3 q = (wp - P.wind.xyz * P.grid_dim.w) * P.prm.w;
	vec4 n = texture(noise_tex, q);
	// клубы: основа шума (перлин-ворли) растянута по контрасту; порог эрозии выше там, где клуб «впадина»
	float s = clamp((n.r - 0.45) / 0.4, 0.0, 1.0);
	float wf = n.g * 0.625 + n.b * 0.25 + n.a * 0.125;
	s = clamp(s * 0.7 + wf * 0.5 - 0.15, 0.0, 1.0);
	// крупные бугры силуэта: тот же шум втрое крупнее сдвигает порог (контур - не ровный купол)
	float macro = texture(noise_tex, q * 0.33 + 0.71).r;
	float th = clamp(mix(0.04, 0.8, 1.0 - s) * P.prm2.x + (0.62 - macro) * 0.9, 0.0, 0.95);
	// и в густой середине клубы выедают впадины (стена в упор у стёкол - бугры и провалы, а не ровная белая
	// плоскость): основа ослаблена там, где шум - «впадина»
	float core = base * (1.0 - 0.45 * (1.0 - s) * smoothstep(0.35, 0.9, base));
	float d = clamp((core - th) / max(1.0 - th, 1e-3), 0.0, 1.0);
	// мелкие клубы: выше частота, режут только край
	vec4 m = texture(noise_tex, q * 2.2 + 0.37);
	float detail = m.g * 0.625 + m.b * 0.25 + m.a * 0.125;
	float th2 = detail * P.prm2.y * (1.0 - d);
	d = clamp((d - th2) / max(1.0 - th2, 1e-3), 0.0, 1.0);
	// плотный клуб: за краем плотность быстро набирается - поверхность клуба чёткая, а не пух
	return smoothstep(0.0, P.wind.w, d);
}

bool box(vec3 ro, vec3 rd, vec3 bmin, vec3 bmax, out float t0, out float t1) {
	vec3 inv = 1.0 / rd;
	vec3 a = (bmin - ro) * inv;
	vec3 b = (bmax - ro) * inv;
	vec3 lo = min(a, b);
	vec3 hi = max(a, b);
	t0 = max(max(lo.x, lo.y), lo.z);
	t1 = min(min(hi.x, hi.y), hi.z);
	return t1 > max(t0, 0.0);
}

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	ivec2 osz = ivec2(P.screen.xy);
	if (any(greaterThanEqual(px, osz))) {
		return;
	}
	vec2 uv = (vec2(px) + 0.5) / vec2(osz);
	float depth = textureLod(depth_tex, uv, 0.0).r;
	vec4 vp = P.inv_proj * vec4(uv * 2.0 - 1.0, depth, 1.0);
	vp.xyz /= vp.w;
	float t_scene = length(vp.xyz);
	vec3 ro = P.view_to_world[3].xyz;
	vec3 rd = normalize(mat3(P.view_to_world) * vp.xyz);
	float t0, t1;
	if (!box(ro, rd, P.grid_origin.xyz, P.grid_origin.xyz + grid_size(), t0, t1)) {
		imageStore(out_img, px, vec4(0.0, 0.0, 0.0, 1.0));
		return;
	}
	t0 = max(t0, 0.0);
	t1 = min(t1, t_scene);
	if (t1 <= t0) {
		imageStore(out_img, px, vec4(0.0, 0.0, 0.0, 1.0));
		return;
	}
	// шаг: внутри взвеси - мелкий (0.6 клетки), в пустоте - пропуск по 2 клетки
	float dt_in = P.grid_origin.w * 0.6;
	float dt_out = P.grid_origin.w * 2.0;
	float dt = dt_in;
	float t = t0 + dt * ign(vec2(px), P.prm2.w);
	vec3 L = normalize(P.sun_dir.xyz);
	float cos_t = dot(rd, L);
	float sigma_k = P.prm.x;
	float albedo = P.amb_top.w;
	int octaves = int(P.prm2.z);
	vec3 scat = vec3(0.0);
	float T = 1.0;
	float ls = P.grid_origin.w * 1.2;          // шаг к солнцу
	int lsteps = int(P.prm.z);
	for (int i = 0; i < int(P.prm.y) && t < t1; i++) {
		vec3 wp = ro + rd * t;
		float b = base_density(wp);
		dt = b > 0.002 ? dt_in : dt_out;
		if (b > 0.002) {
			float d = density(wp, b);
			float sigma = d * sigma_k;
			if (sigma > 1e-4) {
				// оптическая толща к солнцу (по основе: дёшево; шаги растут)
				float tau = 0.0;
				float s = ls;
				vec3 lp = wp;
				for (int j = 0; j < lsteps; j++) {
					lp += L * s;
					float lb = base_density(lp);
					// ближние шаги - с клубами: бугры затеняют друг друга (складки темнее)
					tau += (j < 3 && lb > 0.002 ? density(lp, lb) : lb) * sigma_k * s;
					s *= 1.6;
				}
				// многократное рассеяние октавами (Wrenninge): a^i - доля, b^i - ослабление, c^i - фаза
				vec3 sun = vec3(0.0);
				float a = 1.0, bb = 1.0, cc = 1.0;
				for (int o = 0; o < octaves; o++) {
					float ph = mix(hg(cos_t, P.sun_col.w * cc), hg(cos_t, -0.15 * cc), 0.3);
					sun += a * exp(-tau * bb) * ph;
					a *= mix(0.5, 0.45, P.sea2.z);
					bb *= mix(0.25, 0.5, P.sea2.z);     // рельеф: тень внутри взвеси глубже (было почти ровно везде)
					cc *= 0.5;
				}
				sun *= P.sun_col.rgb * P.sun_dir.w * 4.0 * 3.14159265;
				// «пудра»: в глубине тёмные края на просвет (облака Horizon) - мягко
				float powder = 1.0 - exp(-sigma * 2.0);
				sun *= mix(1.0, powder, 0.35);
				float hy = clamp((wp.y - P.grid_origin.y) / grid_size().y, 0.0, 1.0);
				vec3 amb = mix(P.amb_bot.rgb, P.amb_top.rgb, 0.4 + 0.6 * hy);
				// небо внутрь доходит хуже: в глубине и в складках - темнее (основа ~ глубина под краем)
				float occ = base_density(wp + vec3(0.0, 1.5 * P.grid_origin.w, 0.0));
				amb *= mix(1.0, 0.6, clamp(max(b, occ), 0.0, 1.0));
				if (P.sea2.z > 0.0) {
					// рельеф: сколько неба видно сквозь клубы сверху и со стороны камеры - впадины темнее бугров
					float up = 0.0;
					float us = P.grid_origin.w * 0.7;
					vec3 ud = normalize(vec3(0.0, 1.0, 0.0) - rd * 0.5);
					vec3 uq = wp;
					for (int j = 0; j < 3; j++) {
						uq += ud * us;
						float ub = base_density(uq);
						up += (ub > 0.002 ? density(uq, ub) : 0.0) * sigma_k * us;
						us *= 1.7;
					}
					amb *= mix(1.0, 0.25 + 0.75 * exp(-0.8 * up), P.sea2.z);
				}
				// цвет: цвет моря - только у большой массы воды низко над водой (стена, вал: толща, в которой много
				// сплошной воды); мелкие облака и вся пыль выше - белые. Масса - средняя основа в окрестности ~R м
				// (6 выборок): маленький клуб её не набирает
				vec3 tint = vec3(1.0);
				float hs = (wp.y - P.sea.w) / max(P.sea2.x, 0.1) + (texture(noise_tex, wp * 0.09).g - 0.5) * 0.35;
				if (hs < 1.0) {
					float R = P.sea2.y;
					float mass = (base_density(wp + vec3(R, 0.0, 0.0)) + base_density(wp - vec3(R, 0.0, 0.0))
						+ base_density(wp + vec3(0.0, 0.0, R)) + base_density(wp - vec3(0.0, 0.0, R))
						+ base_density(wp + vec3(0.0, R, 0.0)) + b) / 6.0;
					float kw = smoothstep(0.6, 0.92, mass) * (1.0 - smoothstep(0.0, 1.0, hs));
					tint = mix(vec3(1.0), P.sea.rgb, kw);
				}
				vec3 S = albedo * tint * (sun + amb);
				float e = exp(-sigma * dt);
				scat += T * S * (1.0 - e);     // = T * S * σ * ∫ e^{-σ x} dx (интеграл по шагу)
				T *= e;
				if (T < 0.01) {
					T = 0.0;
					break;
				}
			}
		}
		t += dt;
	}
	imageStore(out_img, px, vec4(scat, T));
}
