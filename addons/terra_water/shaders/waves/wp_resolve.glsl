#[compute]
#version 450
// W21 этап 2: суммы волновых частиц (целые) -> RG16F (высота м, вертикальная скорость м/с) по уровням для шейдера
// моря, карты пены, RT-отражений и чтения физикой; acc обнуляется к следующему кадру (читаем только свой тексель).
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(r32i, set = 0, binding = 0) uniform restrict iimage2DArray acc;
layout(rg16f, set = 0, binding = 1) uniform restrict writeonly image2DArray field;

layout(push_constant, std430) uniform Params {
	ivec4 i;      // N, уровней, -, -
	vec4 f;       // 1 / масштаб, -, -, -
} P;

void main() {
	ivec3 q = ivec3(gl_GlobalInvocationID.xyz);
	if (q.x >= P.i.x || q.y >= P.i.x || q.z >= P.i.y) {
		return;
	}
	ivec3 qh = ivec3(q.xy, q.z * 2);
	ivec3 qv = ivec3(q.xy, q.z * 2 + 1);
	int h = imageLoad(acc, qh).r;
	int v = imageLoad(acc, qv).r;
	imageStore(acc, qh, ivec4(0));
	imageStore(acc, qv, ivec4(0));
	imageStore(field, q, vec4(float(h) * P.f.x, float(v) * P.f.x, 0.0, 0.0));
}
