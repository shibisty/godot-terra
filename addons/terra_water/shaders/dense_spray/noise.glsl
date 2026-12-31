#[compute]
#version 450
// Плотная взвесь: бесшовный 3D-шум для края клубов (как у облаков Horizon / Nubis, дыма CS2): r - «перлин-ворли»
// (мягкая основа с ячейками), g, b - ворли-фрактал двух частот (клубы мельче вокселя), a - ворли самой мелкой
// частоты. Считается один раз.

layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;
layout(rgba8, set = 0, binding = 0) uniform restrict writeonly image3D noise_out;

layout(push_constant, std430) uniform Params {
	ivec4 size;       // xyz - размер, w - не используется
} P;

vec3 hash33(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.xxy + p.yxx) * p.zyx);
}

// Ворли с периодом per (клеток): 1 - расстояние до ближайшей точки (светлые клубы)
float worley(vec3 p, float per) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	float d = 1.0;
	for (int z = -1; z <= 1; z++) {
		for (int y = -1; y <= 1; y++) {
			for (int x = -1; x <= 1; x++) {
				vec3 g = vec3(x, y, z);
				vec3 cell = mod(i + g, per);
				vec3 o = hash33(cell + 0.5);
				d = min(d, length(g + o - f));
			}
		}
	}
	return 1.0 - clamp(d, 0.0, 1.0);
}

// Градиентный шум с периодом per
float grad(vec3 i, vec3 f, float per) {
	vec3 g = hash33(mod(i, per) + 0.5) * 2.0 - 1.0;
	return dot(normalize(g + 1e-4), f);
}

float perlin(vec3 p, float per) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	float n000 = grad(i, f, per);
	float n100 = grad(i + vec3(1, 0, 0), f - vec3(1, 0, 0), per);
	float n010 = grad(i + vec3(0, 1, 0), f - vec3(0, 1, 0), per);
	float n110 = grad(i + vec3(1, 1, 0), f - vec3(1, 1, 0), per);
	float n001 = grad(i + vec3(0, 0, 1), f - vec3(0, 0, 1), per);
	float n101 = grad(i + vec3(1, 0, 1), f - vec3(1, 0, 1), per);
	float n011 = grad(i + vec3(0, 1, 1), f - vec3(0, 1, 1), per);
	float n111 = grad(i + vec3(1, 1, 1), f - vec3(1, 1, 1), per);
	return mix(mix(mix(n000, n100, u.x), mix(n010, n110, u.x), u.y), mix(mix(n001, n101, u.x), mix(n011, n111, u.x), u.y), u.z) * 0.5 + 0.5;
}

float wfbm(vec3 p, float per) {
	return worley(p, per) * 0.625 + worley(p * 2.0, per * 2.0) * 0.25 + worley(p * 4.0, per * 4.0) * 0.125;
}

float remap(float v, float a, float b, float c, float d) {
	return c + (v - a) / max(b - a, 1e-4) * (d - c);
}

void main() {
	ivec3 c = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(c, P.size.xyz))) {
		return;
	}
	vec3 uvw = (vec3(c) + 0.5) / vec3(P.size.xyz);
	float per = 4.0;
	vec3 p = uvw * per;
	float pf = perlin(p, per) * 0.5 + perlin(p * 2.0, per * 2.0) * 0.3 + perlin(p * 4.0, per * 4.0) * 0.2;
	float w = wfbm(p, per);
	float pw = clamp(remap(pf, w - 1.0, 1.0, 0.0, 1.0), 0.0, 1.0);    // перлин, «изъеденный» ворли - клубы
	float w1 = wfbm(p * 2.0, per * 2.0);
	float w2 = wfbm(p * 4.0, per * 4.0);
	float w3 = worley(p * 8.0, per * 8.0);
	imageStore(noise_out, c, vec4(pw, w1, w2, w3));
}
