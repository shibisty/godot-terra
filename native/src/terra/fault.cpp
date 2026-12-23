#include "fault.h"

#include <algorithm>
#include <cmath>

namespace terra {

namespace {

struct Near {
	double d = 1e30;    // знаковое расстояние, м (+ — справа по ходу, вид сверху)
	double u = 0.0;     // доля вдоль линии (за концами — < 0 или > 1)
	double tx = 1.0, tz = 0.0;   // касательная
};

Near nearest(const std::vector<double> &L, double total, double x, double z) {
	Near best;
	double acc = 0.0;
	const int ns = (int)L.size() / 2 - 1;
	double bd = 1e30;
	for (int s = 0; s < ns; s++) {
		const double ax = L[s * 2], az = L[s * 2 + 1], bx = L[s * 2 + 2], bz = L[s * 2 + 3];
		const double dx = bx - ax, dz = bz - az;
		const double len = std::sqrt(dx * dx + dz * dz);
		if (len < 1e-9) {
			continue;
		}
		const double tx = dx / len, tz = dz / len;
		double t = ((x - ax) * tx + (z - az) * tz);
		// за концами линии — продолжение крайних отрезков (u < 0, u > 1)
		const double tc = (s == 0) ? std::min(t, len) : (s == ns - 1 ? std::max(t, 0.0) : std::clamp(t, 0.0, len));
		const double px = ax + tx * tc, pz = az + tz * tc;
		const double dist = std::sqrt((x - px) * (x - px) + (z - pz) * (z - pz));
		if (dist < bd) {
			bd = dist;
			const double cr = tx * (z - az) - tz * (x - ax);    // + — справа по ходу (z — на юг)
			best.d = cr >= 0 ? dist : -dist;
			best.u = (acc + tc) / std::max(1e-9, total);
			best.tx = tx;
			best.tz = tz;
		}
		acc += len;
	}
	return best;
}

inline double step(double d, double w) {
	return 0.5 * (1.0 + std::erf(d / std::max(1.0, w)));
}

inline double taper(double u) {
	const double v = 1.0 - (2.0 * u - 1.0) * (2.0 * u - 1.0);
	return v <= 0.0 ? 0.0 : std::pow(v, 0.6);
}

float sample(const float *h, int W, int H, double fx, double fz) {
	fx = std::clamp(fx, 0.0, (double)W - 1.001);
	fz = std::clamp(fz, 0.0, (double)H - 1.001);
	const int x0 = (int)fx, z0 = (int)fz;
	const double ax = fx - x0, az = fz - z0;
	const float *r0 = h + (size_t)z0 * W, *r1 = r0 + W;
	return (float)((r0[x0] * (1 - ax) + r0[x0 + 1] * ax) * (1 - az) + (r1[x0] * (1 - ax) + r1[x0 + 1] * ax) * az);
}

} // namespace

void fault_apply(const float *h, int W, int H, const FaultParams &p, float *out) {
	const size_t N = (size_t)W * H;
	std::copy(h, h + N, out);
	if (p.line.size() < 4) {
		return;
	}
	double total = 0.0;
	for (size_t s = 0; s + 3 < p.line.size(); s += 2) {
		total += std::hypot(p.line[s + 2] - p.line[s], p.line[s + 3] - p.line[s + 1]);
	}
	const double sg = p.side >= 0 ? 1.0 : -1.0;
	for (int j = 0; j < H; j++) {
		for (int i = 0; i < W; i++) {
			const size_t k = (size_t)j * W + i;
			if (h[k] != h[k]) {
				continue;
			}
			const double x = p.origin_x + i * p.cell, z = p.origin_z + j * p.cell;
			const Near n = nearest(p.line, total, x, z);
			const double d = n.d * sg;
			const double tp = p.taper ? taper(n.u) : (n.u >= 0.0 && n.u <= 1.0 ? 1.0 : 0.0);
			double dh = 0.0;
			float base = h[k];
			if (p.type == "strike") {
				// крылья навстречу: смещение вдоль линии ∝ (S(d) − ½)·offset; рельеф — со сдвигом
				const double sh = p.offset * (step(d, p.scarp) - 0.5) * tp;
				base = sample(h, W, H, i - n.tx * sh / p.cell, j - n.tz * sh / p.cell);
			} else if (p.type == "normal" || p.type == "reverse") {
				const double w = p.type == "reverse" ? p.scarp * 0.5 : p.scarp;
				const double sgn = p.type == "reverse" ? 1.0 : -1.0;
				dh = sgn * p.throw_m * step(d, w) * std::exp(-std::max(0.0, d) / std::max(1.0f, p.block)) * tp;
			} else if (p.type == "graben" || p.type == "horst" || p.type == "rift") {
				const double hw = p.width * 0.5;
				const double in = step(n.d + hw, p.scarp) - step(n.d - hw, p.scarp);   // 1 внутри полосы
				dh = (p.type == "horst" ? 1.0 : -1.0) * p.throw_m * in * tp;
				if (p.type == "rift") {
					const double out_d = std::max(0.0, std::fabs(n.d) - hw);
					dh += p.shoulder * p.throw_m * (1.0 - in) * std::exp(-out_d / std::max(1.0f, p.block)) * tp;
				}
			}
			if (p.trench > 0.0f) {
				dh -= p.trench * std::exp(-std::pow(n.d / std::max(1.0f, p.trench_w), 2.0)) *
						(p.taper ? std::min(1.0, tp * 3.0) : 1.0);
			}
			out[k] = (float)(base + dh);
		}
	}
}

} // namespace terra
