// TS6c: детали на статике (TerraDetailDrape) — «кожа» поверх граней объекта: каждая деталь лежит в плоскости своей
// грани (крыша, стекло, борт) без растяжения — проекция на плоскость, ближайшую к грани; тайлы Ванга слоя деталей
// (A — покрытие, extra.r — число объекта): видны объекты с числом < плотности × множитель грани (COLOR.a: уклон).
shader_type spatial;
render_mode cull_back, depth_draw_opaque;
#include "res://addons/terra/shaders/terra_cloud_shadow.gdshaderinc"   // CL3: тени облаков
#include "res://addons/terra/shaders/terra_canopy.gdshaderinc"         // FL1 / FL2: свет под пологом

uniform sampler2D det_alb : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D det_nrm : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D det_ext : filter_nearest, repeat_disable;
uniform vec4 det_d = vec4(0.0, 1.0, 1.0, 0.0);   // —, зерно раскладки, res / S, поле / S
uniform float inv_tile = 0.5;                     // 1 / тайл, м
uniform float density = 0.6;                      // × остаток (осыпание при движении)

varying vec3 v_wpos;
varying vec3 v_wn;
varying float v_k;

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

// uv — в тайлах (мир / размер тайла); результат — uv атласа; grad — множитель производных
vec2 wang_uv(vec2 uv, vec4 d) {
	vec2 cell = floor(uv);
	ivec2 ic = ivec2(cell);
	uint s = uint(d.y);
	uint idx = wang_corner(ic, s) | (wang_corner(ic + ivec2(1, 0), s) << 1u) | (wang_corner(ic + ivec2(0, 1), s) << 2u)
		| (wang_corner(ic + ivec2(1, 1), s) << 3u);
	vec2 t = vec2(float(idx % 4u), float(idx / 4u));
	return (t + d.w + (uv - cell) * d.z) * 0.25;
}

// Резкое увеличение (вплотную, тексель больше ~1.5 пикселя): 4 соседних текселя с весами «билинейно ×
// exp(k·высота)» — край объекта (лист, камешек, след) проходит по перепаду высоты, а не размывается на тексель
// (как у SDF-текста). mag — пикселей на тексель.

void vertex() {
	// координаты объекта (не мира): на едущем объекте детали не «скользят»
	v_wpos = VERTEX;
	v_wn = NORMAL;
	v_k = COLOR.a;
}

void fragment() {
	vec3 n = normalize(v_wn);
	vec3 an = abs(n);
	vec2 p;
	vec3 T;
	vec3 B;
	// плоскость проекции — ближайшая к грани (деталь «поворачивается» и ложится на неё)
	if (an.y >= an.x && an.y >= an.z) {
		p = v_wpos.xz;
		T = vec3(1.0, 0.0, 0.0);
		B = vec3(0.0, 0.0, 1.0);
	} else if (an.x >= an.z) {
		p = vec2(v_wpos.z * sign(n.x), -v_wpos.y);
		T = vec3(0.0, 0.0, sign(n.x));
		B = vec3(0.0, -1.0, 0.0);
	} else {
		p = vec2(-v_wpos.x * sign(n.z), -v_wpos.y);
		T = vec3(-sign(n.z), 0.0, 0.0);
		B = vec3(0.0, -1.0, 0.0);
	}
	// касательные — в плоскость грани (наклонное стекло: без искажения по уклону)
	T = normalize(T - n * dot(T, n));
	B = normalize(B - n * dot(B, n) - T * dot(B, T));
	vec2 uv = p * inv_tile;
	vec2 wuv = wang_uv(uv, det_d);
	vec2 gx = dFdx(uv) * det_d.z * 0.25;
	vec2 gy = dFdy(uv) * det_d.z * 0.25;
	vec4 a = textureGrad(det_alb, wuv, gx, gy);
	float rk = textureLod(det_ext, wuv, 0.0).r;
	float vis = a.a * clamp((density * v_k - rk) * 25.0, 0.0, 1.0) * step(0.01, rk);
	if (vis < 0.5) {
		discard;
	}
	vec3 c = mix(a.rgb / 12.92, pow((a.rgb + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), a.rgb));
	vec4 dn = textureGrad(det_nrm, wuv, gx, gy);
	vec2 sl = dn.xy * 2.0 - 1.0;
	vec3 nw = normalize(n + (T * sl.x + B * sl.y) * 1.3);
	NORMAL = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(nw, 0.0)).xyz);
	ALBEDO = c;
	ALBEDO *= terra_cloud_albedo_view(VERTEX, NORMAL, INV_VIEW_MATRIX);   // CL3: тени облаков
	ROUGHNESS = clamp(dn.a, 0.05, 1.0);
	AO = dn.b;
	// FL1 / FL2: под пологом — рассеянный × видимость неба, солнце сквозь кроны дальше карт теней
	{
		vec3 cl = terra_canopy_light(VERTEX, NORMAL, INV_VIEW_MATRIX, 2.0e8, CAMERA_POSITION_WORLD, AO, AO_LIGHT_AFFECT, 1.0);
		ALBEDO *= cl.x;
		AO = cl.y;
		AO_LIGHT_AFFECT = cl.z;
	}
}
