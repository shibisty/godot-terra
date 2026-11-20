// Пелена дождя вдали (TerraRain): открытый цилиндр вокруг камеры, по нему процедурные штрихи капель — даль, куда
// частицы не достают. Штрихи бегут вниз со скоростью капель и наклонены ветром (касательная к цилиндру составляющая).
// Освещается как прозрачная поверхность (ночью тёмная); туман движка гасит её с расстоянием.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, shadows_disabled, specular_schlick_ggx;

uniform float radius = 20.0;
uniform float height = 60.0;
uniform float spacing = 0.22;           // шаг колонок штрихов по окружности, м
uniform float streak_w = 0.012;         // ширина штриха, м
uniform float streak_len = 0.6;         // длина штриха, м
uniform float period = 3.0;             // повтор вдоль колонки, м (штрих + промежуток)
uniform float fall = 7.0;               // скорость падения, м/с
uniform vec3 wind = vec3(0.0);          // м/с, мир
uniform float amount = 0.0;             // 0..1 — сила дождя
uniform float alpha_k = 0.25;
uniform vec3 center = vec3(0.0);        // центр цилиндра (камера), мир
uniform vec4 color : source_color = vec4(0.72, 0.76, 0.82, 1.0);

varying vec3 v_world;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float h11(float n) {
	return fract(sin(n * 127.1) * 43758.5453);
}

void fragment() {
	vec3 rel = v_world - center;
	float ang = atan(rel.z, rel.x);
	vec3 tang = vec3(-sin(ang), 0.0, cos(ang));
	float slope = dot(wind, tang) / max(fall, 0.1);
	float y = rel.y;
	float x = ang * radius - y * slope;
	float c = floor(x / spacing);
	float fx = fract(x / spacing) - 0.5 - (h11(c) - 0.5) * 0.6;
	float wpx = max(fwidth(x / spacing), 1e-4);
	float wl = streak_w / spacing;
	float line = (1.0 - smoothstep(wl * 0.5, wl * 0.5 + wpx, abs(fx))) * min(1.0, wl / wpx);
	float ph = (y + TIME * fall + h11(c + 7.3) * 50.0) / period;
	float seg = fract(ph);
	float duty = streak_len / period;
	float along = smoothstep(0.0, duty * 0.3, seg) * (1.0 - smoothstep(duty * 0.7, duty, seg));
	// не каждая колонка в слабый дождь
	float keep = step(h11(c + 3.1), amount * 1.2);
	float vfade = smoothstep(-height * 0.5, -height * 0.4, y) * (1.0 - smoothstep(height * 0.3, height * 0.5, y));
	ALBEDO = color.rgb;
	ROUGHNESS = 0.3;
	SPECULAR = 0.5;
	NORMAL = normalize((VIEW_MATRIX * vec4(-normalize(vec3(rel.x, 0.0, rel.z)), 0.0)).xyz);
	ALPHA = clamp(line * along * keep * vfade * alpha_k * smoothstep(0.0, 0.2, amount), 0.0, 1.0);
}
