#[compute]
#version 450
// GR2 (god_rays_plan.md): лучи солнца в лесной дымке — свой проход (CompositorEffect ForestRaysEffect, после
// прозрачного, внутреннее разрешение — апскейлер сглаживает дрожание). Луч камеры до поверхности (≤ max_dist),
// STEPS шагов с дрожанием по пикселю и кадру. В точке: плотность дымки — как в TerraLocalFog (haze × покрытие кронами
// по карте полога FL1 на ~24 м × слой до верха крон) + фон; видимость солнца — луч к солнцу сквозь слой крон по карте
// полога на 1 м (LAI, низ, верх: T = exp(−G Σ LAD · путь), как FL2 terra_canopy_sun_t, но от точки в воздухе):
// столбы из окон полога получаются сами — точки под окном видят солнце, под кроной — нет. Добавка к цвету:
// солнце × фаза ХГ × ∫ T_вид σ T_солнца dl.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D depth_tex;
layout(set = 0, binding = 1) uniform sampler2D canopy_map;   // r — LAI, g — LAI · низ, b — LAI · верх (м над землёй)
layout(set = 0, binding = 2) uniform sampler2D field_tex;    // r — высота земли (м сцены), TerraLocalFog
layout(rgba16f, set = 0, binding = 3) uniform restrict image2D color_img;
layout(set = 0, binding = 4, std140) uniform Params {
	mat4 inv_proj;
	mat4 cam;          // камера → сцена
	vec4 screen;       // w, h, 1/w, 1/h
	vec4 sun;          // к солнцу xyz, g фазы
	vec4 col;          // цвет солнца (линейный, × сила света), сила эффекта
	vec4 haze;         // haze 1/м, мин. верх слоя м, дальность м, шагов
	vec4 crect;        // карта полога: угол x, z (м сцены), сторона, м на тексель
	vec4 frect;        // карта поля: угол x, z, сторона, есть
	vec4 misc;         // кадр, фон 1/м, G гашения листвой, доля изотропной фазы
	vec4 cs_rect;      // GR3: карта теней облаков — угол x, z (м сцены), размер, текселей (w = 0 — нет)
	vec4 cs_sun;       // L.x / L.y, L.z / L.y, 1 / sun_k, сила
	vec4 cs_k;         // x — предел осветления в разрывах
	mat4 prev_vp;      // GR3b: сцена → клип прошлого кадра (проекция × вид)
	vec4 prev_o;       // xyz — камера прошлого кадра, w — есть история (1) / нет (0)
	vec4 temporal;     // x — доля нового кадра (0.1–1)
} P;
layout(set = 0, binding = 6) uniform sampler2D hist_in;      // r — ∫σT dl прошлого кадра, g — расстояние точки
layout(rg16f, set = 0, binding = 7) uniform restrict writeonly image2D hist_out;
layout(set = 0, binding = 5) uniform sampler2D cloud_shadow;  // r — пропускание прямого света облаками (TerraSky CL3)

// множитель прямого солнца от облаков (как terra_cloud_direct): T / sun_k, к краю карты — на нет
float cloud_direct(vec3 wp) {
	if (P.cs_rect.w < 0.5 || P.cs_sun.w <= 0.0) {
		return 1.0;
	}
	vec2 uv = (wp.xz - P.cs_sun.xy * wp.y - P.cs_rect.xy) / P.cs_rect.z;
	vec2 e2 = min(uv, 1.0 - uv);
	float edge = smoothstep(0.0, 0.12, min(e2.x, e2.y));
	if (edge <= 0.0) {
		return 1.0;
	}
	float f = min(textureLod(cloud_shadow, uv, 0.0).r * P.cs_sun.z, P.cs_k.x);
	return mix(1.0, f, edge * P.cs_sun.w);
}

const float PI = 3.14159265;

float ign(vec2 p) {
	return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

float ground_at(vec2 xz) {
	vec2 u = (xz - P.frect.xy) / P.frect.z;
	return textureLod(field_tex, clamp(u, vec2(0.0), vec2(1.0)), 0.0).r;
}

float edge01(vec2 uv) {
	vec2 e2 = min(uv, 1.0 - uv);
	return smoothstep(0.0, 0.06, min(e2.x, e2.y));
}

// пропускание солнца сквозь кроны от точки (xz, высота над землёй hag), верх слоя top
float sun_t(vec2 xz, float hag, float top) {
	float h1 = top * 1.15 + 1.0;
	if (hag >= h1) {
		return 1.0;
	}
	vec2 Lxz = P.sun.xz / max(P.sun.y, 0.05);
	float sec = sqrt(1.0 + dot(Lxz, Lxz));
	const int K = 6;
	float dh = (h1 - hag) / float(K);
	float tau = 0.0;
	for (int k = 0; k < K; k++) {
		float h = hag + (float(k) + 0.5) * dh;
		vec2 u = (xz + Lxz * (h - hag) - P.crect.xy) / P.crect.z;
		vec4 c = textureLod(canopy_map, u, 0.0);
		if (c.r > 1e-4) {
			float lo = c.g / c.r;
			float hi = c.b / c.r;
			if (h >= lo - 0.5 && h <= hi + 0.5) {
				tau += c.r / max(hi - lo, 0.5) * dh * sec;
			}
		}
	}
	return exp(-P.misc.z * tau);
}

void main() {
	ivec2 p = ivec2(gl_GlobalInvocationID.xy);
	if (p.x >= int(P.screen.x) || p.y >= int(P.screen.y)) {
		return;
	}
	vec2 uv = (vec2(p) + 0.5) * P.screen.zw;
	float d = texelFetch(depth_tex, p, 0).r;
	vec4 v = P.inv_proj * vec4(uv * 2.0 - 1.0, max(d, 1e-7), 1.0);
	vec3 vp = v.xyz / v.w;
	float dist = d > 0.0 ? length(vp) : 1.0e6;
	vec3 dir = normalize(mat3(P.cam) * normalize(vp));
	vec3 o = P.cam[3].xyz;
	float L = min(dist, P.haze.z);
	int N = int(P.haze.w);
	float dt = L / float(N);
	float j = ign(vec2(p) + vec2(5.588238, 3.1416) * mod(P.misc.x, 64.0));
	float texel = P.crect.w;
	float lod24 = log2(max(24.0 / texel, 1.0));
	float tv = 1.0;
	float s = 0.0;
	for (int i = 0; i < N; i++) {
		float t = (float(i) + j) * dt;
		vec3 q = o + dir * t;
		vec2 cu = (q.xz - P.crect.xy) / P.crect.z;
		if (cu.x <= 0.0 || cu.y <= 0.0 || cu.x >= 1.0 || cu.y >= 1.0) {
			continue;
		}
		float hag = q.y - ground_at(q.xz);
		if (hag < -0.5) {
			continue;
		}
		vec4 c = textureLod(canopy_map, cu, lod24);
		float cov = (1.0 - exp(-0.5 * c.r)) * edge01(cu);
		float top = max(c.r > 1e-3 ? c.b / c.r : 0.0, P.haze.y);
		float hz = max(hag, 0.0);
		float sig = P.haze.x * cov * (1.0 - smoothstep(top * 0.75, top * 1.1 + 2.0, hz)) * mix(1.15, 0.85, clamp(hz / top, 0.0, 1.0))
			+ P.misc.y;
		if (sig <= 0.0) {
			continue;
		}
		float ts = sun_t(q.xz, hz, top);
		s += tv * (sig - P.misc.y) * ts * dt;      // фон рассеивает в тумане Godot — здесь только гасит
		tv *= exp(-sig * dt);
	}
	// GR3b: накопление по кадрам — дрожание шагов (IGN × кадр) гасится историей, перепроекция по точке поверхности
	// (небо — по точке на дальности прохода); не та точка (расстояние до прошлой камеры не совпало) — без истории
	float t_rep = d > 0.0 ? dist : L;
	float dbg_h = 0.0;
	vec3 wp = o + dir * t_rep;
	if (P.prev_o.w > 0.5) {
		vec4 pc = P.prev_vp * vec4(wp, 1.0);
		if (pc.w > 1e-4) {
			vec2 puv = pc.xy / pc.w * 0.5 + 0.5;
			if (puv.x > 0.0 && puv.y > 0.0 && puv.x < 1.0 && puv.y < 1.0) {
				vec2 h = textureLod(hist_in, puv, 0.0).rg;
				float dp = length(wp - P.prev_o.xyz);
				dbg_h = 0.3;
				if (abs(h.g - dp) < 0.06 * dp + 0.3) {
					s = mix(h.r, s, P.temporal.x);
					dbg_h = 1.0;
				}
			}
		}
	}
	imageStore(hist_out, p, vec4(s, length(wp - o), 0.0, 0.0));
	if (P.col.w < 0.0) {
		// отладка (forest_bench raysdbg): r — ∫ σ T_солнца dl × |сила|, g — оптическая толща дымки по лучу, b — 0.1
		imageStore(color_img, p, vec4(s * -P.col.w, 1.0 - tv, 0.1 + 0.4 * P.prev_o.w + 0.4 * dbg_h, 1.0));
		return;
	}
	if (s <= 0.0) {
		return;
	}
	float g = P.sun.w;
	float cth = dot(dir, P.sun.xyz);
	float hg = (1.0 - g * g) / (4.0 * PI * pow(max(1.0 + g * g - 2.0 * g * cth, 1e-4), 1.5));
	float phase = mix(hg, 1.0 / (4.0 * PI), P.misc.w);
	// × π: свет Godot (цвет × сила) — освещённость с множителем π (диффузное 1/π), рассеяние — в тех же единицах
	// GR3: тень облаков — одна выборка у середины пути (облака крупнее 90 м пути луча)
	float cf = cloud_direct(o + dir * (L * 0.5));
	vec3 add = P.col.rgb * (PI * phase * s * P.col.w * cf);
	vec4 cc = imageLoad(color_img, p);
	imageStore(color_img, p, vec4(cc.rgb + add, cc.a));
}
