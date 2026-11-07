// W21 этап 2: волновые частицы (Yuksel et al. 2007) - общие функции проходов wp_update / wp_splat. Математика -
// scripts/ocean/wave_particle_model.gd (WaveParticleModel), один в один; дисперсия - wave_events.gdshaderinc
// (включить до этого файла). Частица - 2 vec4: a = (начало x, z, t0, угол хода θ), b = (амплитуда, радиус ядра r,
// угол расхождения δ, волновое число k). Положение аналитично: центр = начало + dir(θ)·c_g·(t - t0).

const float WP_SPLIT_FRAC = 0.5;
const float WP_A_MIN = 0.004;
const float WP_MAX_AGE = 150.0;
const float WP_DAMP_TAU = 75.0;
const float WP_SPLIT_FILL = 0.85;
const float WP_R_MAX_TEX = 16.0;
const float WP_LAMBDA_MIN_TEX = 3.0;
const float WP_SCALE = 1048576.0;

// амплитуда сейчас: затухание и разрежение фронта, если он шире порога деления (частица не делилась)
float wp_amp(vec4 a, vec4 b, float t, float h) {
	float age = t - a.z;
	float arc = we_cg(b.w, h) * age * b.z;
	return b.x * exp(-age / WP_DAMP_TAU) * min(1.0, WP_SPLIT_FRAC * b.y / max(arc, 1e-6));
}

bool wp_alive(vec4 a, vec4 b, float t, float h) {
	float age = t - a.z;
	return age >= 0.0 && age < WP_MAX_AGE && abs(wp_amp(a, b, t, h)) >= WP_A_MIN;
}

vec2 wp_center(vec4 a, vec4 b, float t, float h) {
	float s = we_cg(b.w, h) * (t - a.z);
	return a.xy + vec2(cos(a.w), sin(a.w)) * s;
}

bool wp_wants_split(vec4 a, vec4 b, float t, float h) {
	float rho = we_cg(b.w, h) * (t - a.z);
	return rho * b.z > WP_SPLIT_FRAC * b.y;
}

// (высота, вертикальная скорость) ядра в точке x; c - центр частицы (wp_center)
vec2 wp_kernel(vec4 a, vec4 b, vec2 c, vec2 x, float t, float h) {
	float d = distance(x, c);
	if (d >= b.y) {
		return vec2(0.0);
	}
	float env = 0.5 * (1.0 + cos(3.14159265 * d / b.y));
	vec2 dir = vec2(cos(a.w), sin(a.w));
	float w = we_omega(b.w, h);
	float ph = b.w * dot(x - a.xy, dir) - w * (t - a.z);
	float amp = wp_amp(a, b, t, h) * env;
	return vec2(amp * cos(ph), amp * w * sin(ph));
}
