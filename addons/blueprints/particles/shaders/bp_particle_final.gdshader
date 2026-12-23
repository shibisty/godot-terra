// Последний проход просмотра частиц: ACES (приближение Наркевича) с экспозицией и гамма 1/2.2 - как FINAL_FS
// веб-редактора частиц. Сцена приходит из HDR-окна линейной (свечение Godot уже добавлено, тонмаппер - линейный).
shader_type canvas_item;

uniform float exposure = 1.0;

vec3 aces(vec3 x) {
	const float a = 2.51, b = 0.03, c = 2.43, d = 0.59, e = 0.14;
	return clamp((x * (a * x + b)) / (x * (c * x + d) + e), 0.0, 1.0);
}

void fragment() {
	vec3 c = texture(TEXTURE, UV).rgb;
	c = aces(c * exposure);
	COLOR = vec4(pow(c, vec3(1.0 / 2.2)), 1.0);
}
