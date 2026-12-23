// Сетка земли 10×10 м с шагом 0.5 м: линия через 5 - ярче, ось - ещё ярче (цвета сетки веб-редактора частиц).
// Рисуется плоскостью, линии толщиной в пиксель - по производным экрана (а не примитивами-линиями).
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, fog_disabled;

varying vec3 v_w;

void vertex() {
	v_w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

vec4 line_color(float i) {
	if (abs(i) < 0.5) return vec4(0.35, 0.35, 0.42, 0.9);
	if (abs(mod(i, 5.0)) < 0.5) return vec4(0.25, 0.26, 0.32, 0.7);
	return vec4(0.16, 0.17, 0.22, 0.6);
}

void fragment() {
	vec2 p = v_w.xz;
	vec2 u = p / 0.5;
	vec2 i = round(u);
	vec2 w = fwidth(u);
	vec2 cover = clamp(1.0 - abs(u - i) / max(w, vec2(1e-6)), 0.0, 1.0);
	vec4 cx = line_color(i.x);
	vec4 cz = line_color(i.y);
	float ax = cover.x * cx.a;
	float az = cover.y * cz.a;
	vec4 c = ax >= az ? vec4(cx.rgb, ax) : vec4(cz.rgb, az);
	ALBEDO = c.rgb * c.a;
	ALPHA = c.a;
}
