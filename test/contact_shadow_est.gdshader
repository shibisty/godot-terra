// VP11: оценка контактных теней (E11) на стоковом Godot — экранный луч к солнцу по глубине кадра (как обычные
// контактные тени: шаги до длины, заслон — поверхность кадра ближе точки луча не больше толщины). Не реализация
// движка Mariner, а приближение того же принципа: маска (белое — свет, чёрное — контактная тень) во весь экран.
// Только для test/flora_gpu_check.gd (часть конфигурации cs:длина:толщина).
shader_type spatial;
render_mode unshaded, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform vec3 sun_dir = vec3(0.0, 1.0, 0.0);   // на солнце, мир
uniform float cs_length = 0.3;
uniform float cs_thickness = 0.1;
uniform int cs_steps = 16;

void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 0.0, 1.0);
}

vec3 view_at(vec2 uv, mat4 ip) {
	float d = texture(depth_tex, uv).r;
	vec4 v = ip * vec4(uv * 2.0 - 1.0, d, 1.0);
	return v.xyz / v.w;
}

void fragment() {
	vec3 P = view_at(SCREEN_UV, INV_PROJECTION_MATRIX);
	float occ = 0.0;
	if (-P.z < 200.0) {
		vec3 L = normalize((VIEW_MATRIX * vec4(sun_dir, 0.0)).xyz);
		for (int i = 1; i <= cs_steps; i++) {
			// шаги с небольшим сдвигом от точки (без самозатенения своей поверхностью)
			vec3 S = P + L * cs_length * (float(i) + 0.5) / float(cs_steps);
			vec4 c = PROJECTION_MATRIX * vec4(S, 1.0);
			vec2 uv = c.xy / c.w * 0.5 + 0.5;
			if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
				break;
			}
			float zs = view_at(uv, INV_PROJECTION_MATRIX).z;
			float dz = zs - S.z;     // > 0 — поверхность кадра ближе к камере, чем точка луча
			if (dz > 0.01 && dz < cs_thickness) {
				occ = 1.0;
				break;
			}
		}
	}
	ALBEDO = vec3(1.0 - occ);
	ALPHA = 1.0;
}
