// Штрих капли (TerraRain, TerraRainEdge): квад вытянут вдоль скорости частицы (ось Y частицы —
// particle_flag_align_y) и развёрнут к камере вокруг этой оси. Освещается как прозрачная поверхность: у фонаря ярче,
// ночью тёмный. Тоньше пикселя не становится — шире и прозрачнее (иначе мерцает); у самой камеры гаснет.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, shadows_disabled, skip_vertex_transform, specular_schlick_ggx;

uniform float width = 0.0035;           // полуширина штриха, м (× масштаб частицы)
uniform float length_m = 0.35;          // длина штриха, м (× масштаб частицы): скорость × выдержка, ставит скрипт
uniform float near_fade = 0.5;          // ближе этого (м) к камере штрих гаснет
uniform vec4 color : source_color = vec4(0.72, 0.76, 0.82, 0.22);

varying float v_fade;

void vertex() {
	vec3 axis = normalize(MODEL_MATRIX[1].xyz);
	float sc = length(MODEL_MATRIX[0].xyz);
	vec3 pos = MODEL_MATRIX[3].xyz;
	vec3 to_cam = CAMERA_POSITION_WORLD - pos;
	float d = length(to_cam);
	to_cam /= max(d, 1e-4);
	vec3 side = cross(axis, to_cam);
	float sl = length(side);
	side = sl > 1e-4 ? side / sl : vec3(1.0, 0.0, 0.0);
	float px = d * 2.0 / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);    // размер пикселя на этом расстоянии, м
	float w0 = width * sc;
	float w = max(w0, px * 0.6);
	v_fade = (w0 / w) * smoothstep(near_fade * 0.5, near_fade * 1.5, d);
	vec3 world = pos + side * VERTEX.x * w * 2.0 + axis * VERTEX.y * length_m * sc;
	VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
	NORMAL = (VIEW_MATRIX * vec4(to_cam, 0.0)).xyz;
}

void fragment() {
	float u = abs(UV.x - 0.5) * 2.0;
	float v = UV.y;
	float a = (1.0 - u * u) * smoothstep(0.0, 0.35, v) * smoothstep(1.0, 0.65, v);
	ALBEDO = color.rgb;
	ROUGHNESS = 0.25;
	SPECULAR = 0.5;
	ALPHA = clamp(color.a * COLOR.a * a * v_fade, 0.0, 1.0);
}
