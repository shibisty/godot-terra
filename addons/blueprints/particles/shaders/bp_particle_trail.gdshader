// Шлейфы: ленты к камере, собранные на процессоре. Порт TRAIL_VS / TRAIL_FS веб-редактора частиц.
// UV.x - поперёк ленты (−1..1): альфа гаснет к краям (1 − v²).
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, fog_disabled;

uniform float additive = 1.0;
uniform float intensity = 1.0;

void fragment() {
	float v = UV.x;
	float a = clamp(COLOR.a, 0.0, 1.0) * (1.0 - v * v);
	ALBEDO = COLOR.rgb * a * intensity;
	ALPHA = a * (1.0 - additive);
}
