// Плоскость воды: отражение неба по Френелю, блик, лёгкая рябь, круги от капель (до 24 последних - формулой,
// или карта высот кругов). Порт WATER_VS / WATER_FS веб-редактора частиц.
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;

uniform vec3 light = vec3(0.12, 0.2, -1.0);
uniform vec3 deep;
uniform vec3 sky_top;
uniform vec3 sky_horizon;
uniform vec3 bg;
uniform vec4 rip[24];
uniform int rip_n = 0;
uniform int use_map = 0;
uniform sampler2D rip_map : filter_linear, repeat_disable;
uniform float speed = 0.3;
uniform float len = 0.06;
uniform float decay = 1.2;
uniform float chop = 0.3;
uniform float time = 0.0;
uniform float half_size = 4.0;

varying vec3 v_w;

void vertex() {
	v_w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float height(vec2 p, float fade) {
	float h = 0.0;
	if (use_map == 1) {
		vec2 uv = p / half_size * 0.5 + 0.5;
		vec2 edge = smoothstep(vec2(0.0), vec2(0.04), uv) * smoothstep(vec2(0.0), vec2(0.04), 1.0 - uv);
		h += texture(rip_map, clamp(uv, 0.0, 1.0)).r * edge.x * edge.y * fade;
	} else {
		for (int i = 0; i < 24; i++) {
			if (i >= rip_n) break;
			vec4 r = rip[i];
			float tau = r.z;
			float d = length(p - r.xy);
			float front = speed * tau;
			float x = d - front;
			float w = len * (1.0 + tau * 1.5);
			float env = exp(-decay * tau) * exp(-x * x / (w * w)) / (1.0 + d * 12.0);
			h += r.w * env * cos(6.2831853 * x / len);
		}
	}
	// лёгкая рябь
	h += chop * 0.0006 * (sin(p.x * 23.0 + time * 1.7) * sin(p.y * 19.0 - time * 1.3) + 0.5 * sin((p.x + p.y) * 41.0 + time * 2.3));
	return h;
}

void fragment() {
	vec3 cam = INV_VIEW_MATRIX[3].xyz;
	float e = use_map == 1 ? max(0.0015, half_size / 1024.0) : 0.0015;
	vec2 p = v_w.xz;
	// дальние круги недодискретизированы (муар в блике): гасим их с расстоянием
	float fade = 1.0 / (1.0 + max(0.0, length(cam - v_w) - 2.0) * 0.6);
	float h0 = height(p, fade);
	vec3 n = normalize(vec3(-(height(p + vec2(e, 0.0), fade) - h0) / e, 1.0, -(height(p + vec2(0.0, e), fade) - h0) / e));
	vec3 V = normalize(cam - v_w);
	vec3 R = reflect(-V, n);
	vec3 sky = R.y > 0.0 ? mix(sky_horizon, sky_top, pow(R.y, 0.6)) : sky_horizon * 0.5;
	float F = 0.02 + 0.98 * pow(1.0 - max(dot(n, V), 0.0), 5.0);
	float spec = pow(max(dot(R, normalize(light)), 0.0), 600.0) * 2.0;
	vec3 col = mix(deep, sky, F) + spec;
	float dist = length(cam - v_w);
	col = mix(col, bg, 1.0 - exp(-dist * 0.12));
	ALBEDO = col;
}
