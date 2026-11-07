#[compute]
#version 450
// VP4: трава ковром на GPU, второй проход — группа (зона × вид × вариант × LOD) из промежуточного буфера в буфер
// своего indirect MultiMesh; число экземпляров — во все поверхности буфера команд (5 uint на поверхность:
// index_count, instance_count, first_index, vertex_offset, first_instance — пишется только instance_count).

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

layout(set = 0, binding = 0, std430) restrict readonly buffer Counts { uint c[]; } counts;
layout(set = 0, binding = 1, std430) restrict readonly buffer Staging { float d[]; } staging;
layout(set = 0, binding = 2, std430) restrict writeonly buffer Out { float d[]; } outb;
layout(set = 0, binding = 3, std430) restrict buffer Cmd { uint c[]; } cmd;

layout(push_constant, std430) uniform PC {
	uint group;
	uint base;       // начало группы в staging (экземпляры)
	uint cap;        // ёмкость группы (= экземпляров MultiMesh)
	uint surfaces;
} pc;

void main() {
	uint i = gl_GlobalInvocationID.x;
	uint n = min(counts.c[pc.group], pc.cap);
	if (i == 0u) {
		for (uint s = 0u; s < pc.surfaces; s++) {
			cmd.c[s * 5u + 1u] = n;
		}
	}
	if (i >= n) {
		return;
	}
	uint si = (pc.base + i) * 12u;
	uint di = i * 12u;
	for (uint k = 0u; k < 12u; k++) {
		outb.d[di + k] = staging.d[si + k];
	}
}
