#[compute]
#version 450
// Выпуск частиц по запросам кадра: запрос z, частица x (до count) -> кольцо с позиции misc.z.
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
#include "../fft_domain.gdshaderinc"
#include "common.glsl.inc"

void main() {
	uint ri = gl_GlobalInvocationID.z;
	if (ri >= R.header.x) {
		return;
	}
	Req q = R.req[ri];
	uint k = gl_GlobalInvocationID.x;
	if (k >= uint(q.pos_count.w)) {
		return;
	}
	uint idx = (uint(q.misc.z) + k) % uint(PN * PN);
	ivec2 px = ivec2(idx % PN, idx / PN);
	uvec3 s = uvec3(idx, uint(P.sim.y * 1000.0), ri * 31u + 7u);
	vec3 jitter = rnd_dir(s) * (0.4 + 0.6 * rnd(s + uvec3(5u)));
	float spread = q.vel_spread.w;
	float speed = length(q.vel_spread.xyz);
	vec3 v = q.vel_spread.xyz * (1.0 + (rnd(s + uvec3(11u)) - 0.5) * q.misc.w) + jitter * speed * spread;
	vec3 p = q.pos_count.xyz + rnd_dir(s + uvec3(17u)) * q.misc.x * 0.6;
	float size = q.misc.x * (0.4 + 0.9 * rnd(s + uvec3(23u)));
	imageStore(pos_img, px, vec4(p, 0.0));
	imageStore(vel_img, px, vec4(v, q.misc.y * 1000.0 + size));
}
