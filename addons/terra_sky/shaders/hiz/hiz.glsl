#[compute]
#version 450
// Hi-Z (WS0, перенос из Mariner): пирамида «самой дальней» глубины (обратный Z: дальняя - меньше, небо = 0). Уровень 0 - 2x2 пикселя
// экрана, каждый следующий - 2x2 предыдущего. Значение > 0 - весь блок закрыт геометрией (неба в нём нет).
// Используют: облака (не маршить под геометрией), дальше - отсечение своих GPU-объектов.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D src;           // глубина кадра (уровень 0) или прошлый уровень
layout(r32f, set = 0, binding = 1) uniform restrict writeonly image2D dst;

layout(push_constant, std430) uniform Params {
	ivec4 size;      // ш, в источника; ш, в результата
} P;

void main() {
	ivec2 p = ivec2(gl_GlobalInvocationID.xy);
	if (p.x >= P.size.z || p.y >= P.size.w) {
		return;
	}
	ivec2 s = p * 2;
	ivec2 m = P.size.xy - 1;
	float d = min(min(texelFetch(src, min(s, m), 0).r, texelFetch(src, min(s + ivec2(1, 0), m), 0).r),
		min(texelFetch(src, min(s + ivec2(0, 1), m), 0).r, texelFetch(src, min(s + ivec2(1, 1), m), 0).r));
	imageStore(dst, p, vec4(d));
}
