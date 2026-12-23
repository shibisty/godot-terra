// Частицы: квадраты по экземплярам MultiMesh. Порт PARTICLE_VS / PARTICLE_FS веб-редактора частиц
// (particles-sytem/src/render/Renderer.ts): режимы billboard (0), stretched (1, вдоль скорости), horizontal (2),
// vertical (3); лист спрайтов; одно смешивание ONE, ONE_MINUS_SRC_ALPHA (аддитивные пишут альфу 0).
// Данные экземпляра: начало преобразования - позиция; столбец 0 базиса - (размер, поворот, кадр);
// INSTANCE_CUSTOM.xyz - скорость; COLOR - цвет (линейный, HDR).
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, skip_vertex_transform, fog_disabled;

uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_disable;
uniform int mode = 0;
uniform vec2 tiles = vec2(1.0);
uniform float length_scale = 2.0;
uniform float speed_scale = 0.0;
uniform float intensity = 1.0;
uniform float additive = 1.0;

varying vec4 v_color;

void vertex() {
	vec2 c = vec2(UV.x * 2.0 - 1.0, 1.0 - UV.y * 2.0);
	vec3 pos = MODEL_MATRIX[3].xyz;
	float size = MODEL_MATRIX[0].x;
	float rot = MODEL_MATRIX[0].y;
	float frame = MODEL_MATRIX[0].z;
	vec3 vel = INSTANCE_CUSTOM.xyz;
	vec3 right = vec3(VIEW_MATRIX[0][0], VIEW_MATRIX[1][0], VIEW_MATRIX[2][0]);
	vec3 up = vec3(VIEW_MATRIX[0][1], VIEW_MATRIX[1][1], VIEW_MATRIX[2][1]);
	vec3 cam = INV_VIEW_MATRIX[3].xyz;
	float h = size * 0.5;
	float cs = cos(rot), sn = sin(rot);
	vec2 rc = vec2(c.x * cs - c.y * sn, c.x * sn + c.y * cs);
	vec3 wp;
	if (mode == 1) {
		float sp = length(vel);
		if (sp > 1e-4) {
			vec3 dir = vel / sp;
			vec3 side = normalize(cross(dir, pos - cam) + vec3(1e-6));
			float len = size * (length_scale + speed_scale * sp);
			wp = pos + side * c.x * h + dir * (c.y * 0.5 - 0.5) * len;
			rc = c;
		} else {
			wp = pos + (right * rc.x + up * rc.y) * h;
		}
	} else if (mode == 2) {
		wp = pos + (vec3(1.0, 0.0, 0.0) * rc.x + vec3(0.0, 0.0, -1.0) * rc.y) * h;
	} else if (mode == 3) {
		vec3 r = normalize(vec3(right.x, 0.0, right.z) + vec3(1e-6));
		wp = pos + (r * rc.x + vec3(0.0, 1.0, 0.0) * rc.y) * h;
	} else {
		wp = pos + (right * rc.x + up * rc.y) * h;
	}
	VERTEX = (VIEW_MATRIX * vec4(wp, 1.0)).xyz;
	NORMAL = vec3(0.0, 0.0, 1.0);
	vec2 luv = c * 0.5 + 0.5;
	float cols = max(1.0, tiles.x);
	float f = floor(frame + 0.5);
	float col = mod(f, cols);
	float row = floor(f / cols);
	UV = vec2((col + luv.x) / cols, (row + 1.0 - luv.y) / max(1.0, tiles.y));
	v_color = COLOR;
}

void fragment() {
	vec4 t = texture(tex, UV);
	vec4 c = t * v_color;
	float a = clamp(c.a, 0.0, 1.0);
	ALBEDO = c.rgb * a * intensity;
	ALPHA = a * (1.0 - additive);
}
