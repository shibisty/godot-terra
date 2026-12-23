// Общее для прохода поверхности жидкости: квадрат на весь экран, глубина из размытой текстуры (R + G половинки,
// A - есть ли жидкость), позиция и нормаль в пространстве вида (как viewPos / нормаль FLUID_FS веба), DEPTH.

uniform sampler2D depth_tex : filter_nearest, repeat_disable;
uniform vec2 texel;
uniform float tan_half = 0.4663;
uniform float aspect = 1.6;
uniform vec3 fluid;
uniform vec3 light_dir = vec3(0.4, 0.8, 0.45);
uniform vec3 pl_pos;
uniform vec3 pl_color;
uniform float pl_range = 0.0;

void vertex() {
	POSITION = vec4(VERTEX.xy, 0.5, 1.0);
}

// uv - с началом внизу (как в вебе)
vec3 view_pos(vec2 uv, float z) {
	vec2 ndc = uv * 2.0 - 1.0;
	return vec3(ndc.x * tan_half * aspect * z, ndc.y * tan_half * z, -z);
}

// глубина в точке с началом uv внизу; нет жидкости - 1e4
float depth_at(vec2 uv) {
	vec4 t = texture(depth_tex, vec2(uv.x, 1.0 - uv.y));
	return t.a < 0.5 ? 1e4 : t.r + t.g;
}

#define FLUID_GEOMETRY \
	vec2 uv = vec2(SCREEN_UV.x, 1.0 - SCREEN_UV.y); \
	float z = depth_at(uv); \
	if (z >= 1000.0) discard; \
	vec3 P = view_pos(uv, z); \
	float zr = depth_at(uv + vec2(texel.x, 0.0)); \
	float zl = depth_at(uv - vec2(texel.x, 0.0)); \
	float zu = depth_at(uv + vec2(0.0, texel.y)); \
	float zd = depth_at(uv - vec2(0.0, texel.y)); \
	vec3 ddx = view_pos(uv + vec2(texel.x, 0.0), zr) - P; \
	vec3 ddx2 = P - view_pos(uv - vec2(texel.x, 0.0), zl); \
	if (abs(ddx2.z) < abs(ddx.z) || zr >= 1000.0) ddx = ddx2; \
	vec3 ddy = view_pos(uv + vec2(0.0, texel.y), zu) - P; \
	vec3 ddy2 = P - view_pos(uv - vec2(0.0, texel.y), zd); \
	if (abs(ddy2.z) < abs(ddy.z) || zu >= 1000.0) ddy = ddy2; \
	vec3 n = normalize(cross(ddx, ddy)); \
	if (n.z < 0.0) n = -n; \
	vec3 V = normalize(-P); \
	vec3 L = normalize((VIEW_MATRIX * vec4(light_dir, 0.0)).xyz); \
	vec3 PL = (VIEW_MATRIX * vec4(pl_pos, 1.0)).xyz; \
	vec4 clip_ = PROJECTION_MATRIX * vec4(P, 1.0); \
	DEPTH = clip_.z / clip_.w;
