#[compute]
#version 450
// Мипы смещений и уклонов (среднее 2x2) - иначе вдали рябь мерцает.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(rgba16f, set = 0, binding = 0) uniform readonly image2D src_img;
layout(rgba16f, set = 0, binding = 1) uniform writeonly image2D dst_img;

layout(push_constant, std430) uniform Params {
	ivec4 p;   // x - размер приёмника
} pc;

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	if (id.x >= pc.p.x || id.y >= pc.p.x) {
		return;
	}
	ivec2 s = id * 2;
	vec4 v = imageLoad(src_img, s) + imageLoad(src_img, s + ivec2(1, 0))
		+ imageLoad(src_img, s + ivec2(0, 1)) + imageLoad(src_img, s + ivec2(1, 1));
	imageStore(dst_img, id, v * 0.25);
}
