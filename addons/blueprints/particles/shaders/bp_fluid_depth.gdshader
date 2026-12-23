// Поверхность жидкости, проход 1: линейная глубина шаров (−z вида) и настоящая глубина. Порт прохода uPass = 1
// SPHERE_FS веба. Окно - RGBA16F, поэтому глубина кодируется двумя половинками: R - округлённая до half, G - остаток;
// A = 1 - «здесь жидкость».
shader_type spatial;
render_mode unshaded, cull_disabled, skip_vertex_transform, fog_disabled;

uniform float scale = 1.0;

varying vec3 v_center;
varying float v_rad;
varying vec2 v_c;

void vertex() {
	vec2 c = vec2(UV.x * 2.0 - 1.0, 1.0 - UV.y * 2.0);
	vec3 cv = (VIEW_MATRIX * vec4(MODEL_MATRIX[3].xyz, 1.0)).xyz;
	v_rad = MODEL_MATRIX[0].x * 0.5 * scale;
	v_center = cv;
	v_c = c;
	VERTEX = cv + vec3(c * v_rad, 0.0);
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	float r2 = dot(v_c, v_c);
	if (r2 > 1.0) discard;
	vec3 pv = v_center + vec3(v_c, sqrt(1.0 - r2)) * v_rad;
	vec4 clip = PROJECTION_MATRIX * vec4(pv, 1.0);
	DEPTH = clip.z / clip.w;
	float z = -pv.z;
	float hi = unpackHalf2x16(packHalf2x16(vec2(z, 0.0))).x;
	ALBEDO = vec3(hi, z - hi, 0.0);
}
