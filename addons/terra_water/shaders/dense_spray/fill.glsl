#[compute]
#version 450
// Плотная взвесь (DenseSpray), этап «дым CS2»: заливка сетки от источника с учётом препятствий.
// Режим 0 - начало: расстояние 0 в клетке источника, иначе «далеко»; режим 1 - шаг релаксации (26 соседей, фаска
// 1 / √2 / √3 клетки - фронт почти сфера, а не ромб): за шаг фронт проходит клетку и огибает стены, как вода
// заливает комнату; режим 2 - плотность из расстояния: радиус заливки растёт по времени (замедляясь), край мягкий,
// жизнь гасит плотность. Плотность заливки - цель: шаг (step.glsl) держит взвесь не ниже неё, ветер сносит лишнее.

layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;

layout(r32f, set = 0, binding = 0) uniform restrict readonly image3D dist_in;
layout(r32f, set = 0, binding = 1) uniform restrict writeonly image3D dist_out;
layout(r8, set = 0, binding = 2) uniform restrict readonly image3D solid;     // 1 - стена / корпус
layout(r16f, set = 0, binding = 3) uniform restrict writeonly image3D dens;      // цель заливки (шаг держит плотность не ниже)

layout(push_constant, std430) uniform Params {
	ivec4 dim;        // xyz - клеток, w - режим
	ivec4 src;        // xyz - клетка источника
	vec4 fill;        // x - радиус заливки (клеток), y - мягкость края (клеток), z - сила (0..1), w - доля по высоте
} P;

const float FAR = 1e4;

void main() {
	ivec3 c = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(c, P.dim.xyz))) {
		return;
	}
	bool wall = imageLoad(solid, c).r > 0.5;
	if (P.dim.w == 0) {
		imageStore(dist_out, c, vec4(all(equal(c, P.src.xyz)) && !wall ? 0.0 : FAR));
		return;
	}
	if (P.dim.w == 1) {
		float d = imageLoad(dist_in, c).r;
		if (!wall) {
			for (int z = -1; z <= 1; z++) {
				for (int y = -1; y <= 1; y++) {
					for (int x = -1; x <= 1; x++) {
						ivec3 o = ivec3(x, y, z);
						ivec3 n = c + o;
						if (o == ivec3(0) || any(lessThan(n, ivec3(0))) || any(greaterThanEqual(n, P.dim.xyz))) {
							continue;
						}
						d = min(d, imageLoad(dist_in, n).r + length(vec3(o)));
					}
				}
			}
		}
		imageStore(dist_out, c, vec4(wall ? FAR : d));
		return;
	}
	// режим 2: плотность
	// расстояние: в открытом пространстве - по прямой (шар, а не многогранник фаски), за стеной - путь заливки
	float dg = imageLoad(dist_in, c).r;
	float de = length(vec3(c - P.src.xyz));
	float d = mix(de, dg, smoothstep(1.08, 1.3, dg / max(de, 1.0)));
	float r = P.fill.x;
	float soft = max(P.fill.y, 0.5);
	float k = 1.0 - smoothstep(r - soft, r, d);
	// внизу гуще (взвесь оседает), вверху реже - как у дыма CS2 (тяжёлый низ, рыхлая шапка)
	float h = float(c.y) / float(max(P.dim.y - 1, 1));
	k *= mix(1.0, 1.0 - P.fill.w, h);
	imageStore(dens, c, vec4(wall ? 0.0 : k * P.fill.z));
}
