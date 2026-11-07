// TS11: дорога (TerraRoad) — лента над подогнанным рельефом. UV = (u — поперёк от оси, м; v — вдоль, м): свой
// материал лаборатории (тайлы Ванга в осях дороги — рисунок идёт вдоль, без повтора), колеи и бортики — в сетке и
// нормали, лужи в колеях и ямах. Старение (параметры от TerraRoad): рваная кромка, обломки у кромки, зарастание —
// с краёв, полосой по середине, пятнами, в трещинах. Растения — материал поверхности рельефа (сбоку — UV2.x / .y,
// под дорогой — COLOR.r: сила зарастания поверхности) в мировых осях, как у рельефа: за краем ленты стыка нет.
shader_type spatial;
render_mode cull_back, depth_draw_opaque;
#include "res://addons/terra/shaders/terra_cloud_shadow.gdshaderinc"   // CL3: тени облаков
#include "res://addons/terra/shaders/terra_canopy.gdshaderinc"         // FL1 / FL2: свет под пологом

#include "res://addons/terra/shaders/terra_snow.gdshaderinc"

// свой материал (атлас лаборатории 4×4: albedo — цвет + A высота, normal — уклоны xz, AO, шероховатость)
uniform sampler2D road_alb : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D road_nrm : filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec4 road_d = vec4(0.0, 1.0, 1.0, 0.0);   // —, зерно раскладки, res / S, поле / S
uniform float road_inv_tile = 0.25;
uniform float road_hrange = 0.01;                  // размах высот материала, м (для луж)
uniform float road_bump = 1.0;
// растения: поверхности рельефа (0 — слева, 1 — справа, 2 — под дорогой) — массивы библиотеки рельефа
uniform sampler2DArray veg_walb : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2DArray veg_wnrm : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2DArray veg_palb : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray veg_pnrm : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 veg_d[3];      // Ванг: слой, зерно, res / S, поле / S
uniform vec4 veg_a[3];      // 1 / масштаб, сила нормалей, слой процедурного массива, 1 — Ванг
uniform vec4 veg_t[3];      // оттенок rgb, множитель шероховатости
uniform bool veg_on = false;
uniform vec3 veg_color = vec3(0.24, 0.3, 0.14);     // без библиотеки — цвет травы
uniform vec2 origin_mod = vec2(0.0);                 // начало мира mod 8192 (как terra_origin_mod рельефа)
// форма и старение
uniform float half_w = 3.0;
uniform float ragged = 0.1;
uniform float ragged_scale = 1.0;
uniform float break_band = 0.0;
uniform float enc_edge = 0.0;
uniform float enc_cracks = 0.0;
uniform float enc_patches = 0.0;
uniform float enc_center = 0.0;
uniform float rut_depth = 0.0;
uniform float rut_w = 0.45;
uniform float gauge = 1.6;
uniform float wander = 0.15;
uniform float puddles = 0.0;
uniform float seed_f = 1.0;
uniform float pull = 0.0015;                         // к камере (доля расстояния) — без мерцания с дальним рельефом
// корни деревьев под полотном (COLOR.b — близость к оси корня): трещины вдоль, корень сквозь покрытие
uniform float root_cracks = 0.0;
uniform float root_break = 0.0;
uniform vec3 root_color : source_color = vec3(0.36, 0.3, 0.24);
uniform int debug_view = 0;                          // 1 — доля растений, 2 — колеи, 3 — корни

varying vec2 v_uv;
varying vec3 v_veg;
varying float v_rut;
varying vec2 v_wxz;
varying float v_root;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
	float s = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		s += a * vnoise(p);
		p = p * 2.03 + vec2(17.1, 9.3);
		a *= 0.5;
	}
	return s / 0.9375;
}

uint wang_mix(uint x) {
	x ^= x >> 16u;
	x *= 0x7feb352du;
	x ^= x >> 15u;
	x *= 0x846ca68bu;
	x ^= x >> 16u;
	return x;
}

uint wang_comb(uint a, uint b) {
	return wang_mix(a ^ (b + 0x9e3779b9u + (a << 6u) + (a >> 2u)));
}

uint wang_corner(ivec2 c, uint seed) {
	uint h = wang_comb(wang_comb(wang_mix(seed * 0x9E3779B1u + 0x51ED27u), uint(c.x)), uint(c.y));
	return (h >> 7u) & 1u;
}

vec2 wang_uv(vec2 uv, vec4 d) {
	vec2 cell = floor(uv);
	ivec2 ic = ivec2(cell);
	uint s = uint(d.y);
	uint idx = wang_corner(ic, s) | (wang_corner(ic + ivec2(1, 0), s) << 1u) | (wang_corner(ic + ivec2(0, 1), s) << 2u)
		| (wang_corner(ic + ivec2(1, 1), s) << 3u);
	vec2 t = vec2(float(idx % 4u), float(idx / 4u));
	return (t + d.w + (uv - cell) * d.z) * 0.25;
}

// смещение колеи от оси (блуждает)
float rut_center(float v) {
	return wander * (0.6 * sin(v * 0.09 + seed_f * 3.1) + 0.8 * (vnoise(vec2(v / 14.0, seed_f)) - 0.5));
}

// профиль: колеи (−) и бортики между / вдоль них (+), м
float profile(float u, float v, float k) {
	if (rut_depth <= 0.0) {
		return 0.0;
	}
	float c = rut_center(v);
	float d = rut_depth * k * (0.6 + 0.8 * vnoise(vec2(v / 9.0, seed_f * 2.0 + 5.0)));
	float h = 0.0;
	for (int s = -1; s <= 1; s += 2) {
		float x = (u - c - float(s) * gauge * 0.5) / max(0.05, rut_w * 0.5);
		h -= d * exp(-x * x * 1.6);
		h += d * 0.2 * exp(-pow(abs(x) - 1.7, 2.0) * 2.0);
	}
	return h;
}

void vertex() {
	v_uv = UV;
	v_veg = vec3(UV2, COLOR.r);
	v_rut = COLOR.g;
	v_root = COLOR.b;
	VERTEX.y += profile(UV.x, UV.y, COLOR.g);
	v_wxz = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz + origin_mod;
	vec4 vp = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vp.xyz *= 1.0 - pull;
	POSITION = PROJECTION_MATRIX * vp;
}

vec4 veg_sample(int k, vec2 wxz, vec2 dx, vec2 dy, out vec4 nr) {
	float sc = veg_a[k].x;
	vec2 uv = wxz * sc;
	vec4 a;
	if (veg_a[k].w > 0.5) {
		vec4 d = veg_d[k];
		float wk = d.z * 0.25 * sc;
		vec2 wuv = wang_uv(uv, d);
		a = textureGrad(veg_walb, vec3(wuv, d.x), dx * wk, dy * wk);
		nr = textureGrad(veg_wnrm, vec3(wuv, d.x), dx * wk, dy * wk);
	} else {
		a = textureGrad(veg_palb, vec3(uv, veg_a[k].z), dx * sc, dy * sc);
		nr = textureGrad(veg_pnrm, vec3(uv, veg_a[k].z), dx * sc, dy * sc);
	}
	a.rgb *= veg_t[k].rgb;
	return a;
}

void fragment() {
	float u = v_uv.x;
	float v = v_uv.y;
	float au = abs(u);
	float e = half_w - au;                     // до края полотна, м (< 0 — обочина ленты)
	float side_k = u < 0.0 ? v_veg.x : v_veg.y;
	float under_k = v_veg.z;
	// --- свой материал (оси дороги) ---
	vec2 ruv = vec2(u, v) * road_inv_tile;
	vec2 wuv = wang_uv(ruv + vec2(seed_f * 0.37, 0.0), road_d);
	vec2 rgx = dFdx(ruv) * road_d.z * 0.25;
	vec2 rgy = dFdy(ruv) * road_d.z * 0.25;
	vec4 ra = textureGrad(road_alb, wuv, rgx, rgy);
	vec4 rn = textureGrad(road_nrm, wuv, rgx, rgy);
	vec3 rc = mix(ra.rgb / 12.92, pow((ra.rgb + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), ra.rgb));
	// --- куда пришли растения (0..1) ---
	float n_edge = fbm(vec2(v / max(0.1, ragged_scale), (u < 0.0 ? 3.7 : 9.1) + seed_f));
	float e_r = ragged * n_edge;                                       // рваная кромка
	float kv = smoothstep(0.03, -0.03, e - e_r);
	if (break_band > 0.0) {
		// обломки у кромки: куски асфальта среди травы, ближе к краю — реже
		float cellv = vnoise(vec2(u, v) / 0.22 + seed_f * 11.0);
		float t = clamp((e - e_r) / break_band, 0.0, 1.0);
		kv = max(kv, smoothstep(t - 0.08, t + 0.08, cellv) * step(e - e_r, break_band));
	}
	float enc = enc_edge * side_k * (0.3 + 0.7 * fbm(vec2(v / 2.3, u * 0.4 + seed_f * 3.0)));
	kv = max(kv, smoothstep(0.08, -0.08, e - e_r - enc));
	if (enc_center > 0.0) {
		float cw = (gauge * 0.5 - rut_w * 0.65) * enc_center * under_k * (0.55 + 0.45 * fbm(vec2(v / 3.1, seed_f * 7.0)));
		kv = max(kv, smoothstep(0.06, -0.06, abs(u - rut_center(v)) - cw));
	}
	if (enc_patches > 0.0) {
		float pn = fbm(vec2(u, v) / 4.5 + seed_f * 13.0);
		kv = max(kv, smoothstep(1.0 - enc_patches * under_k * 1.3, 1.07 - enc_patches * under_k * 1.3, pn));
	}
	if (enc_cracks > 0.0) {
		float cz = fbm(vec2(u, v) / 1.6 + seed_f * 5.0);
		kv = max(kv, smoothstep(enc_cracks * under_k * 0.42, enc_cracks * under_k * 0.42 - 0.05, ra.a)
			* smoothstep(0.35, 0.5, cz));
	}
	// --- растения: материал поверхности рельефа ---
	vec3 vc = veg_color;
	vec4 vn = vec4(0.5, 0.5, 0.9, 1.0);
	float vh = 0.5;
	if (veg_on && kv > 0.001) {
		vec2 gx = dFdx(v_wxz);
		vec2 gy = dFdy(v_wxz);
		vec4 n0;
		vec4 n2;
		int si = u < 0.0 ? 0 : 1;
		vec4 a0 = veg_sample(si, v_wxz, gx, gy, n0);
		vec4 a2 = veg_sample(2, v_wxz, gx, gy, n2);
		float sw = smoothstep(0.25 * half_w, 0.7 * half_w, au);
		vc = mix(a2.rgb, a0.rgb, sw);
		vn = mix(n2, n0, sw);
		vh = mix(a2.a, a0.a, sw);
	}
	// смешение по высоте: растения побеждают там, где выше своего материала
	float kk = clamp(kv + (vh - ra.a) * 0.35 * kv * (1.0 - kv) * 4.0, 0.0, 1.0);
	kk = smoothstep(0.3, 0.7, kk);
	// --- нормаль: профиль колей + материал ---
	float pk = v_rut;
	float dpu = (profile(u + 0.02, v, pk) - profile(u - 0.02, v, pk)) / 0.04;
	float dpv = (profile(u, v + 0.05, pk) - profile(u, v - 0.05, pk)) / 0.1;
	vec3 T = normalize(TANGENT);
	vec3 B = normalize(BINORMAL);
	vec3 N0 = normalize(NORMAL);
	vec3 nr = N0 - T * dpu - B * dpv;
	vec2 rs = rn.xy * 2.0 - 1.0;
	vec3 n_road = normalize(nr + (T * rs.x + B * rs.y) * road_bump);
	vec3 wx = normalize((VIEW_MATRIX * vec4(1.0, 0.0, 0.0, 0.0)).xyz);
	vec3 wz = normalize((VIEW_MATRIX * vec4(0.0, 0.0, 1.0, 0.0)).xyz);
	vec3 n_veg = normalize(nr + (wx * (vn.x * 2.0 - 1.0) + wz * (vn.y * 2.0 - 1.0)) * veg_a[u < 0.0 ? 0 : 1].y);
	// --- лужи: в колеях и в ямах материала ---
	float wet = 0.0;
	if (puddles > 0.0) {
		float pr = profile(u, v, pk) + (ra.a - 0.5) * road_hrange;
		float dep = rut_depth * pk;
		float line = -dep * (1.0 - puddles * (0.45 + 0.55 * fbm(vec2(v / 7.0, seed_f * 4.0))));
		wet = rut_depth > 0.0 ? smoothstep(line + 0.004, line - 0.004, pr) : 0.0;
		wet = max(wet, smoothstep(puddles * 0.09 + 0.015, puddles * 0.09, ra.a) * step(0.01, puddles));
		wet *= 1.0 - kk;
	}
	// у кромки и за ней (рельеф там вровень с полотном) — сам рельеф: растения не перекрашиваются, стыка нет;
	// переход — дизерингом по доле растений
	// без колей рельеф под всем полотном вровень (асфальт) — рельеф показывается везде, где пришли растения
	float edge_zone = rut_depth > 0.0 ? smoothstep(half_w - 0.45, half_w - 0.2, au) : 1.0;
	if (edge_zone > 0.0) {
		float dith = hash21(floor(FRAGCOORD.xy) + vec2(seed_f * 13.0, 7.0));
		if (kk * edge_zone > dith * 0.9 + 0.05) {
			discard;
		}
	}
	vec3 alb = mix(rc, vc, kk);
	float rough = mix(rn.a, vn.z * veg_t[u < 0.0 ? 0 : 1].w, kk);
	if (v_root > 0.02 && (root_cracks > 0.0 || root_break > 0.0)) {
		// трещины по склонам вздутия (две линии вдоль корня, рваные) и поперечные — от изгиба покрытия
		float cn = fbm(vec2(u, v) * 3.0 + seed_f * 2.3);
		float l1 = abs(v_root - 0.45 + (cn - 0.5) * 0.3);
		float cr = smoothstep(0.07 * root_cracks + 0.015, 0.0, l1) * smoothstep(0.0, 0.3, root_cracks);
		float tr = smoothstep(0.93, 0.98, vnoise(vec2(u * 0.6, v * 2.2) + seed_f * 5.0)) * smoothstep(0.35, 0.7, v_root) * root_cracks;
		float crack = clamp(cr + tr, 0.0, 1.0) * (1.0 - kk);
		alb = mix(alb, vec3(0.025, 0.022, 0.02), crack);
		rough = mix(rough, 0.95, crack);
		// корень сквозь покрытие / из земли: у оси, где вздутие сильнее
		float rb = smoothstep(1.0 - root_break * 0.22, 1.02 - root_break * 0.22, v_root + (cn - 0.5) * 0.12);
		alb = mix(alb, root_color * (0.7 + 0.5 * fbm(vec2(u * 6.0, v * 0.8))), rb);
		rough = mix(rough, 0.85, rb);
	}
	float ao = mix(rn.b, vn.w, kk);
	vec3 n = normalize(mix(n_road, n_veg, kk));
	alb = mix(alb, alb * 0.45, smoothstep(0.0, 1.0, wet * 2.0));            // мокрый край
	alb = mix(alb, vec3(0.03, 0.028, 0.022), smoothstep(0.5, 1.0, wet));    // вода
	rough = mix(rough, 0.03, smoothstep(0.4, 1.0, wet));
	n = normalize(mix(n, N0, smoothstep(0.5, 1.0, wet)));
	// снег (погода): поверх покрытия и зарастания — сначала в ямках и трещинах (высота материала), кромки бортиков —
	// дольше тёмные
	if (snow_amount > 0.001) {
		vec3 nw_s = normalize((INV_VIEW_MATRIX * vec4(n, 0.0)).xyz);
		vec3 wp_s = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
		float sc = snow_on(snow_amount, nw_s, mix(ra.a, vh, kk), wp_s);
		float sss_r;
		snow_surface(sc, snow_amount, nw_s, wp_s.xz, length(fwidth(wp_s)), length(wp_s - CAMERA_POSITION_WORLD), alb, nw_s, rough, sss_r);
		n = normalize((VIEW_MATRIX * vec4(nw_s, 0.0)).xyz);
	}
	if (debug_view == 1) {
		alb = vec3(kk, 1.0 - kk, 0.0);
	} else if (debug_view == 3) {
		alb = vec3(v_root);
	} else if (debug_view == 2) {
		alb = vec3(0.5 + profile(u, v, pk) * 4.0);
	}
	ALBEDO = alb;
	ALBEDO *= terra_cloud_albedo_view(VERTEX, NORMAL, INV_VIEW_MATRIX);   // CL3: тени облаков
	ROUGHNESS = clamp(rough, 0.03, 1.0);
	AO = ao;
	AO_LIGHT_AFFECT = 0.3;
	NORMAL = n;
	// FL1 / FL2: под пологом — рассеянный × видимость неба, солнце сквозь кроны дальше карт теней
	{
		vec3 cl = terra_canopy_light(VERTEX, NORMAL, INV_VIEW_MATRIX, 2.0e8, CAMERA_POSITION_WORLD, AO, AO_LIGHT_AFFECT, 1.0);
		ALBEDO *= cl.x;
		AO = cl.y;
		AO_LIGHT_AFFECT = cl.z;
	}
}
