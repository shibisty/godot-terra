#[compute]
#version 450
// Плотная взвесь: сборка в кадр. Результат трассировки (половинное разрешение) увеличивается с учётом глубины:
// из 9 соседей (шатёр радиусом 1.5: шум смещения шага усредняется, на тонком крае не видно сетки) берутся те, чья глубина сцены близка к глубине пикселя (край предмета на фоне взвеси не «плывёт»);
// цвет = сцена x пропускание + рассеянный свет.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D vol_tex;      // rgb - свет, a - пропускание (половинное)
layout(set = 0, binding = 1) uniform sampler2D depth_tex;    // глубина сцены (полное)
layout(rgba16f, set = 0, binding = 2) uniform restrict image2D color_img;

layout(push_constant, std430) uniform Params {
	vec4 size;        // xy - полное, zw - половинное
	vec4 proj;        // x, y - для линейной глубины: z_lin = proj.x / (d + proj.y)... см. lin()
} P;

// линейная глубина из обратной (reverse-Z): view z = -near / d для бесконечной проекции; для сравнения хватает 1/d
float lin(float d) {
	return 1.0 / max(d, 1e-7);
}

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(px, ivec2(P.size.xy)))) {
		return;
	}
	vec2 uv = (vec2(px) + 0.5) / P.size.xy;
	float dz = lin(texelFetch(depth_tex, px, 0).r);
	vec2 hp = uv * P.size.zw - 0.5;
	ivec2 b = ivec2(floor(hp + 0.5));
	vec4 acc = vec4(0.0);
	float wsum = 0.0;
	for (int j = -1; j < 2; j++) {
		for (int i = -1; i < 2; i++) {
			ivec2 q = clamp(b + ivec2(i, j), ivec2(0), ivec2(P.size.zw) - 1);
			vec2 quv = (vec2(q) + 0.5) / P.size.zw;
			float qz = lin(textureLod(depth_tex, quv, 0.0).r);
			vec2 a = max(1.5 - abs(vec2(b + ivec2(i, j)) - hp), vec2(0.0));
			float wb = a.x * a.y;
			float wd = 1.0 / (1e-3 + abs(qz - dz) / max(dz, 1e-3) * 20.0);
			float w = wb * wd + 1e-5;
			acc += texelFetch(vol_tex, q, 0) * w;
			wsum += w;
		}
	}
	vec4 v = acc / wsum;
	if (v.a > 0.999) {
		return;
	}
	vec4 c = imageLoad(color_img, px);
	imageStore(color_img, px, vec4(c.rgb * v.a + v.rgb, c.a));
}
