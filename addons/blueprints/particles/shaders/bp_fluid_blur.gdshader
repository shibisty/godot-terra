// Поверхность жидкости, проход 3: двусторонний (bilateral) размыв глубины по одной оси, 21 отсчёт; шаг отсчётов -
// по размеру частицы на экране. Порт BLUR_FS веба. Глубина - двумя половинками (R + G), A - есть ли жидкость.
shader_type canvas_item;
render_mode blend_disabled, unshaded;

uniform sampler2D src : filter_nearest, repeat_disable;
uniform vec2 dir;
uniform float falloff = 18.0;
uniform float world_px = 1.0;

void fragment() {
	vec4 t0 = texture(src, UV);
	if (t0.a < 0.5) {
		COLOR = vec4(0.0);
	} else {
		float d0 = t0.r + t0.g;
		float st = clamp(world_px / d0, 1.0, 2.5);
		float sum = 0.0, wsum = 0.0;
		for (int i = -10; i <= 10; i++) {
			vec4 t = texture(src, UV + dir * float(i) * st);
			if (t.a < 0.5) continue;
			float s = t.r + t.g;
			float r = float(i) / 6.0;
			float dd = (s - d0) * falloff;
			float w = exp(-r * r) * exp(-dd * dd);
			sum += s * w;
			wsum += w;
		}
		float z = sum / max(wsum, 1e-5);
		float hi = unpackHalf2x16(packHalf2x16(vec2(z, 0.0))).x;
		COLOR = vec4(hi, z - hi, 0.0, 1.0);
	}
}
