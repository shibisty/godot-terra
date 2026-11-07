#[compute]
#version 450
// Обратное БПФ по строкам (vertical = 0) или столбцам (1): одна рабочая группа на строку, N = 256,
// радикс-2 в общей памяти; в каждом rgba - два комплексных числа.
#define N 256
#define LOG2N 8
layout(local_size_x = N, local_size_y = 1, local_size_z = 1) in;
layout(rgba32f, set = 0, binding = 0) uniform image2DArray data;

layout(push_constant, std430) uniform Params {
	uvec4 p;   // x - vertical, y - первый слой (W23: слой 0 ряби пропускается)
} pc;

shared vec4 buf[2][N];
const float PI = 3.14159265;

vec4 cmul2(vec4 a, vec2 w) {
	return vec4(a.x * w.x - a.y * w.y, a.x * w.y + a.y * w.x, a.z * w.x - a.w * w.y, a.z * w.y + a.w * w.x);
}

void main() {
	uint i = gl_LocalInvocationID.x;
	int row = int(gl_WorkGroupID.y);
	int layer = int(gl_WorkGroupID.z) + int(pc.p.y);
	ivec3 coord = pc.p.x == 1u ? ivec3(row, int(i), layer) : ivec3(int(i), row, layer);
	uint rev = bitfieldReverse(i) >> (32u - LOG2N);
	buf[0][rev] = imageLoad(data, coord);
	barrier();
	uint src = 0u;
	for (uint s = 1u; s <= LOG2N; s++) {
		uint m = 1u << s;
		uint half_m = m >> 1u;
		uint j = i & (m - 1u);
		uint base = i - j;
		uint jj = j & (half_m - 1u);
		float ang = 2.0 * PI * float(jj) / float(m);   // обратное: e^{+i...}
		vec2 w = vec2(cos(ang), sin(ang));
		vec4 a = buf[src][base + jj];
		vec4 b = cmul2(buf[src][base + jj + half_m], w);
		buf[1u - src][i] = j < half_m ? a + b : a - b;
		src = 1u - src;
		barrier();
	}
	imageStore(data, coord, buf[src][i]);
}
