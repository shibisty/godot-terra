// W21 этап 2: дальние события аналитически - общие функции шейдера моря (ocean_fft.gdshaderinc), карты пены
// (foam/foam_map.glsl), RT-отражений (rt/rt_reflect.glsl.inc). Только функции, без униформ: подходит и языку
// шейдеров Godot, и GLSL compute (все числа - float явно, без неявных int -> float).
// Математика - scripts/ocean/wave_events.gd (WaveEvents) и native/src/ocean_model.h (физика), один в один:
//  - кольцо Коши-Пуассона (взрыв, падение крупного тела, обрушение) методом стационарной фазы:
//    η ≈ F(k) sqrt(k / (r ψ'')) cos(k r - ω t), c_g(k) = r / t, ψ'' = -t dc_g/dk, F = A R²/2 exp(-k²R²/4);
//  - длинная волна (крючок цунами): пакет exp(-s²/2σ²) cos(k s), s = (p - p0)·d - c (t - t0).

const float WE_G = 9.81;
const float WE_DEEP = 10000.0;

float we_omega(float k, float h) {
	return sqrt(WE_G * k * tanh(min(k * h, 20.0)));
}

float we_cg(float k, float h) {
	float kk = max(k, 1e-9);
	float kh = kk * h;
	float w = we_omega(kk, h);
	if (kh > 15.0) {
		return 0.5 * w / kk;
	}
	return 0.5 * w / kk * (1.0 + 2.0 * kh / sinh(2.0 * kh));
}

float we_cg_slope(float k, float h) {
	return (we_cg(k * 1.001, h) - we_cg(k * 0.999, h)) / (0.002 * k);
}

// k стационарной фазы (c_g(k) = v), Ньютон по ln k; -1 - впереди фронта (v >= sqrt(g h))
float we_stationary_k(float v, float h) {
	float vv = max(v, 1e-4);
	if (h < WE_DEEP && vv >= sqrt(WE_G * h) * 0.9995) {
		return -1.0;
	}
	float k0 = WE_G / (4.0 * vv * vv);
	if (k0 * h > 6.0) {
		return k0;
	}
	float u = log(k0);
	for (int it = 0; it < 8; it++) {
		float k = exp(u);
		float f = we_cg(k, h) - vv;
		float d = k * we_cg_slope(k, h);
		if (abs(d) < 1e-9) {
			break;
		}
		u -= clamp(f / d, -1.5, 1.5);
	}
	return exp(u);
}

// Кольцо: a = (центр x, z, t0, амплитуда начального горба A; < 0 - воронка), b = (радиус горба R, -, -, -),
// h - глубина. Возвращает (η, ∂η/∂x, ∂η/∂z); vy - вертикальная скорость частиц.
vec3 we_ring(vec2 p, float t, vec4 a, vec4 b, float h, out float vy) {
	vy = 0.0;
	float tau = t - a.z;
	if (tau <= 0.05 || a.w == 0.0) {
		return vec3(0.0);
	}
	vec2 d = p - a.xy;
	float r = max(length(d), 1e-3);
	float v = r / tau;
	float k = we_stationary_k(v, h);
	if (k <= 0.0) {
		return vec3(0.0);
	}
	float e = k * k * b.x * b.x * 0.25;
	if (e > 40.0) {
		return vec3(0.0);
	}
	float f = 0.5 * a.w * b.x * b.x * exp(-e);
	float psi = -tau * we_cg_slope(k, h);
	if (psi <= 1e-9) {
		return vec3(0.0);
	}
	float amp = f * sqrt(k / (r * psi));
	if (h < WE_DEEP) {
		amp *= 1.0 - smoothstep(0.92, 1.0, v / sqrt(WE_G * h));
	}
	amp = clamp(amp, -1.2 * abs(a.w), 1.2 * abs(a.w));
	float w = we_omega(k, h);
	float ph = k * r - w * tau;
	float co = cos(ph);
	float si = sin(ph);
	vy = amp * w * si;
	float dr = -amp * k * si;
	return vec3(amp * co, dr * d.x / r, dr * d.y / r);
}

// Длинная волна: la = (dir x, z, k, c), lb = (начало x, z, t0, амплитуда), lc = (sigma, вкл, -, -).
// Возвращает (η, ∂η/∂x, ∂η/∂z); vy - вертикальная скорость.
vec3 we_long(vec2 p, float t, vec4 la, vec4 lb, vec4 lc, out float vy) {
	vy = 0.0;
	if (lc.y < 0.5) {
		return vec3(0.0);
	}
	float s = dot(p - lb.xy, la.xy) - la.w * (t - lb.z);
	float q = s / lc.x;
	if (abs(q) > 6.0) {
		return vec3(0.0);
	}
	float e = exp(-0.5 * q * q);
	float co = cos(la.z * s);
	float si = sin(la.z * s);
	float ds = lb.w * e * (-(s / (lc.x * lc.x)) * co - la.z * si);
	vy = -la.w * ds;
	return vec3(lb.w * e * co, ds * la.x, ds * la.y);
}
