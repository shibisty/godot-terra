// Шары-импосторы (освещённые, с настоящей глубиной): режим sphere и запасной вид fluid / surface. Порт SPHERE_VS /
// SPHERE_FS веб-редактора частиц: тот же свет (окружение + направленный + блик; с точечным светом пламени - его
// затухание и «обёрнутый» диффуз).
shader_type spatial;
render_mode unshaded, cull_disabled, skip_vertex_transform, fog_disabled;

uniform vec3 light_dir = vec3(0.4, 0.8, 0.45);
uniform float scale = 1.0;
uniform vec3 pl_pos;
uniform vec3 pl_color;
uniform float pl_range = 0.0;
uniform float amb = 0.22;
uniform float dir_k = 0.78;

varying vec3 v_center;
varying float v_rad;
varying vec2 v_c;
varying vec4 v_color;

void vertex() {
	vec2 c = vec2(UV.x * 2.0 - 1.0, 1.0 - UV.y * 2.0);
	vec3 cv = (VIEW_MATRIX * vec4(MODEL_MATRIX[3].xyz, 1.0)).xyz;
	v_rad = MODEL_MATRIX[0].x * 0.5 * scale;
	v_center = cv;
	v_c = c;
	v_color = COLOR;
	VERTEX = cv + vec3(c * v_rad, 0.0);
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	float r2 = dot(v_c, v_c);
	if (r2 > 1.0) discard;
	float z = sqrt(1.0 - r2);
	vec3 n = vec3(v_c, z);
	vec3 pv = v_center + n * v_rad;
	vec4 clip = PROJECTION_MATRIX * vec4(pv, 1.0);
	DEPTH = clip.z / clip.w;
	vec3 L = normalize((VIEW_MATRIX * vec4(light_dir, 0.0)).xyz);
	float d = max(dot(n, L), 0.0);
	vec3 h = normalize(L + vec3(0.0, 0.0, 1.0));
	float s = pow(max(dot(n, h), 0.0), 40.0);
	vec3 col = v_color.rgb * (amb + dir_k * d) + vec3(s * 0.35 * dir_k * step(0.5, dir_k));
	if (pl_range > 0.0) {
		vec3 plv = (VIEW_MATRIX * vec4(pl_pos, 1.0)).xyz;
		vec3 lp = plv - pv;
		float dl = length(lp);
		vec3 l = lp / max(dl, 1e-4);
		float att = 1.0 / (1.0 + (dl / pl_range) * (dl / pl_range) * 4.0);
		float wrap = max((dot(n, l) + 0.35) / 1.35, 0.0);
		col += pl_color * att * v_color.rgb * wrap;
	}
	ALBEDO = col;
}
