#include "volcano.h"

#include <algorithm>
#include <cmath>
#include <vector>

namespace terra {

static constexpr double VPI = 3.14159265358979323846;

static inline uint32_t vh(uint32_t x) {
	x ^= x >> 16;
	x *= 0x7feb352dU;
	x ^= x >> 15;
	x *= 0x846ca68bU;
	x ^= x >> 16;
	return x;
}

static inline double vr(uint32_t a, uint32_t b) {
	return (vh(a * 0x9E3779B1u ^ vh(b + 0x85EBCA77u)) >> 8) * (1.0 / 16777216.0);
}

// периодический шум по углу (n узлов на круг)
static double ang_noise(double th, int n, uint32_t seed) {
	const double x = (th / (2.0 * VPI) + 1.0) * n;
	const int i0 = (int)std::floor(x);
	double f = x - i0;
	f = f * f * (3 - 2 * f);
	const double a = vr((uint32_t)(((i0 % n) + n) % n), seed), b = vr((uint32_t)((((i0 + 1) % n) + n) % n), seed);
	return a + (b - a) * f;
}

// профиль конуса: высота над основанием в точке на расстоянии r (м) от центра
static double cone_profile(const VolcanoParams &p, const std::string &type, double H, double R, double r, double cr,
		double cd) {
	if (r >= R) {
		return 0.0;
	}
	const double t = r / R;
	double f;
	if (type == "shield") {
		f = std::pow(1.0 - t, 1.3) * (1.0 + 1.3 * t);    // выпуклая вершина, пологое подножие (≤ ~1.5·H/R)
	} else if (type == "cinder") {
		const double rt = cr / R;
		f = std::clamp((1.0 - t) / std::max(1e-3, 1.0 - rt), 0.0, 1.0);
	} else {
		f = std::pow(1.0 - t, (double)p.concavity);
	}
	double z = H * f;
	// подножие — без излома
	z *= std::min(1.0, (1.0 - t) / 0.06);
	if (cr > 0.0) {
		const double top = H * (type == "shield" ? std::pow(1.0 - cr / R, 1.3) * (1.0 + 1.3 * cr / R) :
				(type == "cinder" ? 1.0 : std::pow(1.0 - cr / R, (double)p.concavity)));
		if (r < cr) {
			z = top - cd * (1.0 - (r / cr) * (r / cr));
		}
		z += cd * 0.12 * std::exp(-std::pow((r - cr) / (0.18 * cr), 2.0));    // вал по краю
	}
	(void)p;
	return z;
}

void volcano_apply(const float *h, int W, int H, const VolcanoParams &p, float *out, float *lava) {
	const size_t N = (size_t)W * H;
	std::copy(h, h + N, out);
	if (lava) {
		std::fill(lava, lava + N, 0.0f);
	}
	const double cs = p.cell;
	double Hh = p.height;
	if (p.type == "cinder" && Hh <= 0.0f) {
		Hh = (p.radius - p.crater_r) * std::tan(32.0 * VPI / 180.0);
	}
	const double R = std::max(10.0f, p.radius);
	const double cr = p.type == "caldera" ? 0.0 : p.crater_r;
	const double bdir = p.breach_dir * VPI / 180.0;
	std::vector<float> add(N, 0.0f);
	const int mi0 = std::max(0, (int)std::floor((p.cx - R - p.origin_x) / cs));
	const int mi1 = std::min(W - 1, (int)std::ceil((p.cx + R - p.origin_x) / cs));
	const int mj0 = std::max(0, (int)std::floor((p.cz - R - p.origin_z) / cs));
	const int mj1 = std::min(H - 1, (int)std::ceil((p.cz + R - p.origin_z) / cs));
	for (int j = mj0; j <= mj1; j++) {
		for (int i = mi0; i <= mi1; i++) {
			const size_t k = (size_t)j * W + i;
			const double x = p.origin_x + i * cs - p.cx, z = p.origin_z + j * cs - p.cz;
			const double r = std::sqrt(x * x + z * z);
			if (r >= R) {
				continue;
			}
			const double th = std::atan2(z, x);
			double v = cone_profile(p, p.type == "caldera" ? "strato" : p.type, Hh, R, r, cr, p.crater_d);
			const double t = r / R;
			// кальдера: срезать вершину провалом с крутыми стенками и ровным дном
			if (p.type == "caldera" && p.caldera_r > 0.0f) {
				const double ca = p.caldera_r;
				const double rim = Hh * std::pow(1.0 - ca / R, (double)p.concavity);
				const double floor = rim - p.caldera_d;
				const double w = std::clamp((r - ca * 0.9) / (ca * 0.12), 0.0, 1.0);
				const double wall = w * w * (3 - 2 * w);
				if (r < ca * 1.02) {
					v = floor + (std::min(v, rim) - floor) * wall;
				}
			}
			// барранкосы: радиальные борозды, гуще к подножию, не у самой вершины
			if (p.gullies > 0.0f) {
				// барранкосы: узкие V-борозды (гребни шума по углу, три частоты — мельче к подножию), глубина — доля
				// высоты над основанием; у вершины и у подножия — мельче
				const double g1 = 1.0 - std::fabs(ang_noise(th, 24, p.seed + 3) * 2.0 - 1.0);
				const double g2 = 1.0 - std::fabs(ang_noise(th, 70, p.seed + 5) * 2.0 - 1.0);
				const double g3 = 1.0 - std::fabs(ang_noise(th, 160, p.seed + 9) * 2.0 - 1.0);
				const double g = 0.5 * std::pow(g1, 6.0) + 0.35 * std::pow(g2, 6.0) * std::clamp(t * 2.5, 0.0, 1.0) +
						0.25 * std::pow(g3, 6.0) * std::clamp(t * 3.0 - 0.3, 0.0, 1.0);
				v *= 1.0 - p.gullies * 0.16 * g * std::clamp((t - 0.06) / 0.15, 0.0, 1.0) * std::sqrt(1.0 - t);
			}

			// прорыв: сектор срезан к вершине (подкова)
			if (p.breach > 0.0f) {
				// амфитеатр: полоса шириной 2·wb вдоль оси прорыва от кратера к склону, стенки крутые, дно
				// понижено к вершине и выходит на склон к 0.65 R
				const double along = x * std::cos(bdir) + z * std::sin(bdir);
				const double lat = std::fabs(-x * std::sin(bdir) + z * std::cos(bdir));
				const double wb = std::max(cr * 1.3, R * 0.14);
				if (along > -cr * 0.6 && lat < wb * 1.15) {
					const double e = std::clamp((wb * 1.15 - lat) / (wb * 0.3), 0.0, 1.0);
					const double s = e * e * (3 - 2 * e);
					const double fl = cone_profile(p, p.type == "caldera" ? "strato" : p.type, Hh, R, std::max(r, cr * 1.2), 0.0, 0.0) *
							(1.0 - p.breach * 0.6 * std::max(0.0, 1.0 - std::max(0.0, along) / (0.65 * R)));
					if (fl < v) {
						v += (fl - v) * s;
					}
				}
			}
			add[k] = (float)std::max(0.0, v);
		}
	}
	// побочные конусы на склонах
	for (int c = 0; c < p.cones; c++) {
		const double ang = vr(p.seed * 31u + c, 7) * 2.0 * VPI;
		const double rr = R * (0.25 + 0.5 * vr(p.seed * 31u + c, 8));
		const double px = p.cx + std::cos(ang) * rr, pz = p.cz + std::sin(ang) * rr;
		const double ch = p.cone_h * (0.6 + 0.8 * vr(p.seed * 31u + c, 9));
		const double ccr = ch * 0.45;
		const double cR = ch / std::tan(32.0 * VPI / 180.0) + ccr;
		const int ci0 = std::max(0, (int)std::floor((px - cR - p.origin_x) / cs));
		const int ci1 = std::min(W - 1, (int)std::ceil((px + cR - p.origin_x) / cs));
		const int cj0 = std::max(0, (int)std::floor((pz - cR - p.origin_z) / cs));
		const int cj1 = std::min(H - 1, (int)std::ceil((pz + cR - p.origin_z) / cs));
		for (int j = cj0; j <= cj1; j++) {
			for (int i = ci0; i <= ci1; i++) {
				const double x = p.origin_x + i * cs - px, z = p.origin_z + j * cs - pz;
				const double r = std::sqrt(x * x + z * z);
				if (r >= cR) {
					continue;
				}
				add[(size_t)j * W + i] += (float)cone_profile(p, "cinder", ch, cR, r, ccr, ch * 0.35);
			}
		}
	}
	for (size_t k = 0; k < N; k++) {
		if (out[k] == out[k]) {
			out[k] += add[k];
		}
	}
	// лава: клеточный автомат растекания
	if (p.flows > 0 && p.lava_volume > 0.0f) {
		const double A = cs * cs;
		std::vector<float> th(N, 0.0f), dt(N);
		static const int DI[8] = { 1, -1, 0, 0, 1, 1, -1, -1 }, DJ[8] = { 0, 0, 1, -1, 1, -1, 1, -1 };
		static const float DL[8] = { 1, 1, 1, 1, 1.41421356f, 1.41421356f, 1.41421356f, 1.41421356f };
		const float hy = std::max(0.2f, p.lava_yield);
		for (int f = 0; f < p.flows; f++) {
			// жерло: на краю кратера (с прорывом — в его сторону), иначе — на склоне у вершины
			double ang = (p.breach > 0.0f && f == 0) ? bdir : vr(p.seed * 17u + f, 11) * 2.0 * VPI;
			const double rv = std::max((double)cr * 1.1, R * 0.08 + (p.type == "caldera" ? p.caldera_r * 1.05 : 0.0));
			const int si = std::clamp((int)std::lround((p.cx + std::cos(ang) * rv - p.origin_x) / cs), 1, W - 2);
			const int sj = std::clamp((int)std::lround((p.cz + std::sin(ang) * rv - p.origin_z) / cs), 1, H - 2);
			const size_t src = (size_t)sj * W + si;
			const int steps = 400;
			const double per = p.lava_volume / A / steps;      // м толщины за шаг в жерле
			int bi0 = si, bi1 = si, bj0 = sj, bj1 = sj;
			for (int st = 0; st < steps + 300; st++) {
				if (st < steps) {
					th[src] += (float)per;
				}
				std::fill(dt.begin(), dt.end(), 0.0f);
				const int i0 = std::max(1, bi0 - 1), i1 = std::min(W - 2, bi1 + 1);
				const int j0 = std::max(1, bj0 - 1), j1 = std::min(H - 2, bj1 + 1);
				for (int j = j0; j <= j1; j++) {
					for (int i = i0; i <= i1; i++) {
						const size_t k = (size_t)j * W + i;
						if (th[k] <= hy * 0.3f) {
							continue;
						}
						const float s0 = out[k] + th[k];
						float dsum = 0.0f, dmax = 0.0f;
						float dd[8];
						for (int d = 0; d < 8; d++) {
							const size_t r = (size_t)(j + DJ[d]) * W + i + DI[d];
							const float diff = (s0 - (out[r] + th[r])) / DL[d];
							dd[d] = diff > 0.0f ? diff : 0.0f;
							dmax = std::max(dmax, dd[d]);
						}
						if (dmax <= 0.0f) {
							continue;
						}
						// доли к соседям ∝ перепад² — поток держится линии падения (языки, а не веер)
						float wsum = 0.0f;
						for (int d = 0; d < 8; d++) {
							wsum += dd[d] * dd[d];
						}
						dsum = 0.0f;
						for (int d = 0; d < 8; d++) {
							dsum += dd[d];
						}
						// предел текучести: критическая толщина h_c = τ / (ρ g sin θ) — на крутом склоне поток
						// тонкий и длинный, на ровном — растекается озером толще (yield — h_c на уклоне ~8.5°)
						const float grad = dmax / (float)cs;
						const float hc = hy * std::clamp(0.15f / std::max(grad, 1e-3f), 0.3f, 4.0f);
						const float mob = th[k] - hc;
						if (mob <= 0.0f) {
							continue;
						}
						// уходит не больше подвижной части и не больше половины перепада (без раскачки)
						const float go = std::min(mob, 0.5f * dsum) * 0.5f;
						dt[k] -= go;
						for (int d = 0; d < 8; d++) {
							if (dd[d] > 0.0f) {
								dt[(size_t)(j + DJ[d]) * W + i + DI[d]] += go * dd[d] * dd[d] / wsum;
							}
						}
					}
				}
				for (int j = j0; j <= j1; j++) {
					for (int i = i0; i <= i1; i++) {
						const size_t k = (size_t)j * W + i;
						th[k] += dt[k];
						if (th[k] > 1e-4f) {
							bi0 = std::min(bi0, i);
							bi1 = std::max(bi1, i);
							bj0 = std::min(bj0, j);
							bj1 = std::max(bj1, j);
						}
					}
				}
			}
			// сгладить ступеньки застывания (объём сохраняется: 3×3 среди залитых)
			{
				std::vector<float> sm(th);
				for (int j = 1; j < H - 1; j++) {
					for (int i = 1; i < W - 1; i++) {
						const size_t k = (size_t)j * W + i;
						if (th[k] <= 0.05f) {
							continue;
						}
						float a = 0.0f;
						int c = 0;
						for (int dj = -1; dj <= 1; dj++) {
							for (int di = -1; di <= 1; di++) {
								const float v = th[(size_t)(j + dj) * W + i + di];
								if (v > 0.05f) {
									a += v;
									c++;
								}
							}
						}
						sm[k] = a / c;
					}
				}
				double s0 = 0.0, s1 = 0.0;
				for (size_t k = 0; k < N; k++) {
					s0 += th[k];
					s1 += sm[k];
				}
				const float kk = s1 > 0.0 ? (float)(s0 / s1) : 1.0f;
				for (size_t k = 0; k < N; k++) {
					th[k] = sm[k] * kk;
				}
			}
			// застыл: валы по краям
			for (int j = 1; j < H - 1; j++) {
				for (int i = 1; i < W - 1; i++) {
					const size_t k = (size_t)j * W + i;
					if (th[k] <= 0.05f) {
						continue;
					}
					bool edge = false;
					for (int d = 0; d < 4; d++) {
						if (th[(size_t)(j + DJ[d]) * W + i + DI[d]] <= 0.05f) {
							edge = true;
						}
					}
					if (edge) {
						th[k] += hy * 0.35f;
					}
				}
			}
			for (size_t k = 0; k < N; k++) {
				if (th[k] > 0.0f && out[k] == out[k]) {
					out[k] += th[k];
					if (lava) {
						lava[k] += th[k];
					}
				}
				th[k] = 0.0f;
			}
		}
	}
}

} // namespace terra
