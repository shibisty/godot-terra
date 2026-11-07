#include "strata.h"

#include <algorithm>
#include <cmath>

namespace terra {

static inline uint32_t shash(uint32_t x) {
	x ^= x >> 16;
	x *= 0x7feb352dU;
	x ^= x >> 15;
	x *= 0x846ca68bU;
	x ^= x >> 16;
	return x;
}

static inline float s01(uint32_t a, uint32_t b) {
	return (shash(a * 0x9E3779B1u ^ shash(b + 0x632BE5ABu)) >> 8) * (1.0f / 16777216.0f);
}

static float snoise(double x, double z, uint32_t seed) {
	const double fx0 = std::floor(x), fz0 = std::floor(z);
	const int x0 = (int)fx0, z0 = (int)fz0;
	double fx = x - fx0, fz = z - fz0;
	fx = fx * fx * (3 - 2 * fx);
	fz = fz * fz * (3 - 2 * fz);
	auto g = [&](int i, int j) { return s01((uint32_t)i * 73856093u ^ (uint32_t)j * 19349663u, seed); };
	const double a = g(x0, z0), b = g(x0 + 1, z0), c = g(x0, z0 + 1), d = g(x0 + 1, z0 + 1);
	return (float)((a + (b - a) * fx) * (1 - fz) + (c + (d - c) * fx) * fz - 0.5);
}

int Strata::sample(double x, double z, double y, float &hard, float &talus_deg) const {
	if (layers.empty()) {
		hard = 1.0f;
		talus_deg = 35.0f;
		return -1;
	}
	const double a = dip_dir_deg * 3.14159265358979323846 / 180.0;
	double s = y + offset + std::tan(std::clamp(dip_deg, -80.0f, 80.0f) * 3.14159265358979323846 / 180.0) *
			(x * std::cos(a) + z * std::sin(a));
	if (warp != 0.0f) {
		const double ws = std::max(1.0f, warp_scale);
		s += warp * (snoise(x / ws, z / ws, seed) + 0.5 * snoise(x / ws * 2.1, z / ws * 2.1, seed + 1)) * 1.4;
	}
	double S = 0.0;
	for (const auto &l : layers) {
		S += std::max(0.1f, l.thick) * thick_k;
	}
	const double cyc = std::floor(s / S);
	double t = s - cyc * S;
	const uint32_t cs = (uint32_t)(int64_t)cyc;
	// толщины повтора: свой разброс, сумма — S (пачка не «плывёт»)
	const int n = (int)layers.size();
	double w[64];
	double sum = 0.0;
	for (int i = 0; i < n && i < 64; i++) {
		w[i] = std::max(0.1f, layers[i].thick) * thick_k * (1.0 + jitter * (s01(cs * 31u + (uint32_t)i, seed + 7) - 0.5) * 1.6);
		sum += w[i];
	}
	const double kk = S / std::max(1e-6, sum);
	for (int i = 0; i < n && i < 64; i++) {
		const double th = w[i] * kk;
		if (t < th || i == n - 1) {
			hard = std::max(0.05f, layers[i].hard);
			talus_deg = std::clamp(layers[i].talus_deg, 5.0f, 89.0f);
			return i;
		}
		t -= th;
	}
	hard = 1.0f;
	talus_deg = 35.0f;
	return -1;
}

} // namespace terra
