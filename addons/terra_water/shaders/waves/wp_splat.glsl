#[compute]
#version 450
// W21 этап 2: «сплат» волновых частиц в уровни (окна вокруг камеры): каждая частица - в один уровень (самый
// мелкий, где ядро ≤ R_MAX_TEX текселей, λ ≥ LAMBDA_MIN_TEX текселей и ядро целиком в окне), ядро - атомарной
// суммой целых (м × 2^20) в слои acc: 2·уровень - высота, 2·уровень + 1 - вертикальная скорость. wp_resolve
// переводит в RG16F и обнуляет acc. Математика - WaveParticleModel.level_for / splat.
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

layout(set = 0, binding = 0, std430) restrict readonly buffer Parts {
	vec4 p[];
};
layout(set = 0, binding = 1, std430) restrict readonly buffer Counts {
	uint cnt[];
};
layout(r32i, set = 0, binding = 2) uniform restrict iimage2DArray acc;

layout(push_constant, std430) uniform Params {
	vec4 lv[3];   // окна уровней: начало x, z (мир), размер м, тексель м
	vec4 f;       // время, глубина, -, -
	ivec4 i;      // счётчик, N (текселей на сторону), ёмкость пула, -
} P;

#include "../wave_events.gdshaderinc"
#include "wp_common.glsl.inc"

void main() {
	uint id = gl_GlobalInvocationID.x;
	uint cap = uint(P.i.z);
	if (id >= min(cnt[P.i.x], cap)) {
		return;
	}
	vec4 a = p[id * 2u];
	vec4 b = p[id * 2u + 1u];
	float t = P.f.x;
	float h = P.f.y;
	vec2 c = wp_center(a, b, t, h);
	float r = b.y;
	float lam = 6.2831853 / max(b.w, 1e-6);
	int l = -1;
	for (int q = 0; q < 3; q++) {
		vec4 w = P.lv[q];
		if (r > WP_R_MAX_TEX * w.w) {
			continue;
		}
		if (lam < WP_LAMBDA_MIN_TEX * w.w) {
			break;
		}
		if (c.x - r >= w.x && c.y - r >= w.y && c.x + r <= w.x + w.z && c.y + r <= w.y + w.z) {
			l = q;
			break;
		}
	}
	if (l < 0) {
		return;
	}
	vec4 w = P.lv[l];
	int n = P.i.y;
	int x0 = max(int(floor((c.x - r - w.x) / w.w - 0.5)), 0);
	int x1 = min(int(ceil((c.x + r - w.x) / w.w - 0.5)), n - 1);
	int z0 = max(int(floor((c.y - r - w.y) / w.w - 0.5)), 0);
	int z1 = min(int(ceil((c.y + r - w.y) / w.w - 0.5)), n - 1);
	for (int tz = z0; tz <= z1; tz++) {
		for (int tx = x0; tx <= x1; tx++) {
			vec2 x = w.xy + (vec2(float(tx), float(tz)) + 0.5) * w.w;
			vec2 hv = wp_kernel(a, b, c, x, t, h);
			if (hv.x == 0.0 && hv.y == 0.0) {
				continue;
			}
			imageAtomicAdd(acc, ivec3(tx, tz, l * 2), int(round(hv.x * WP_SCALE)));
			imageAtomicAdd(acc, ivec3(tx, tz, l * 2 + 1), int(round(hv.y * WP_SCALE)));
		}
	}
}
