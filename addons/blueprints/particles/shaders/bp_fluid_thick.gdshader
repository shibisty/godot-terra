// Поверхность жидкости, проход 2: толщина - сумма хорд шаров (2·z·r), без теста глубины. Порт прохода uPass = 2
// SPHERE_FS веба (там - половинное разрешение и масштаб шаров 1.6).
shader_type spatial;
render_mode unshaded, blend_add, depth_test_disabled, depth_draw_never, cull_disabled, skip_vertex_transform, fog_disabled;

uniform float scale = 1.6;

varying float v_rad;
varying vec2 v_c;

void vertex() {
	vec2 c = vec2(UV.x * 2.0 - 1.0, 1.0 - UV.y * 2.0);
	vec3 cv = (VIEW_MATRIX * vec4(MODEL_MATRIX[3].xyz, 1.0)).xyz;
	v_rad = MODEL_MATRIX[0].x * 0.5 * scale;
	v_c = c;
	VERTEX = cv + vec3(c * v_rad, 0.0);
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	float r2 = dot(v_c, v_c);
	if (r2 > 1.0) discard;
	ALBEDO = vec3(2.0 * sqrt(1.0 - r2) * v_rad, 0.0, 0.0);
	ALPHA = 1.0;
}
