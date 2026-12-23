// Карта высот кругов на воде (вид сверху, складывается): каждый круг - квадрат с затухающей кольцевой волной.
// Порт RIPPLE_VS / RIPPLE_FS веб-редактора частиц. INSTANCE_CUSTOM: x - возраст круга (с), y - амплитуда,
// z - полуразмер квадрата (м).
shader_type canvas_item;
render_mode blend_add, unshaded;

uniform float speed = 0.3;
uniform float len = 0.06;
uniform float decay = 1.2;

varying vec2 v_off;
varying vec2 v_rip;

void vertex() {
	v_off = VERTEX * INSTANCE_CUSTOM.z;
	v_rip = INSTANCE_CUSTOM.xy;
}

void fragment() {
	float tau = v_rip.x;
	float d = length(v_off);
	float x = d - speed * tau;
	float w = len * (1.0 + tau * 1.5);
	float env = exp(-decay * tau) * exp(-x * x / (w * w)) / (1.0 + d * 12.0);
	COLOR = vec4(v_rip.y * env * cos(6.2831853 * x / len), 0.0, 0.0, 1.0);
}
