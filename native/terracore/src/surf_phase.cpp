// SB1: поле фазы зыби (см. surf_phase.h). Один в один с SurfPhase._solve_gd (GDScript): тот же порядок обходов,
// счёт в double, выход float.
#include "surf_phase.h"

#include <algorithm>
#include <cmath>

namespace terra {

static constexpr double G = 9.81;
static constexpr double BIG = 1e30;

double surf_wavenumber(double omega, double h, double h_min) {
	double hh = std::max(h, h_min);
	double x2 = omega * omega * hh / G;
	double x = std::sqrt(x2);
	double kh = x2 * std::pow(std::max(1.0 - std::exp(-std::pow(x, 2.4908)), 1e-12), -1.0 / 2.4908);
	double k = kh / hh;
	for (int it = 0; it < 2; it++) {
		double t = std::tanh(k * hh);
		double f = G * k * t - omega * omega;
		double df = G * t + G * k * hh * (1.0 - t * t);
		k -= f / df;
	}
	return k;
}

// граница: входящие края - фаза по Снеллиусу от верхнего по ходу волн угла (SurfPhase._boundary)
static void boundary(const float *depth, int n, const SurfPhaseParams &p, double k_ref, std::vector<double> &s,
		std::vector<unsigned char> &fixed, std::vector<double> &p0) {
	const int E[4][4] = { { 0, 0, 0, 1 }, { n - 1, 0, 0, 1 }, { 0, 0, 1, 0 }, { 0, n - 1, 1, 0 } };
	const double NV[4][2] = { { -1.0, 0.0 }, { 1.0, 0.0 }, { 0.0, -1.0 }, { 0.0, 1.0 } };
	for (int e = 0; e < 4; e++) {
		double dn = p.dx * NV[e][0] + p.dz * NV[e][1];
		if (dn >= -0.02) {
			continue;
		}
		int i0 = E[e][0], j0 = E[e][1], di = E[e][2], dj = E[e][3];
		double dt = p.dx * di + p.dz * dj;
		if (dt < 0.0) {
			i0 += di * (n - 1);
			j0 += dj * (n - 1);
			di = -di;
			dj = -dj;
			dt = -dt;
		}
		double qn2 = k_ref * k_ref * dn * dn;
		double sgn = dt > 1e-6 ? 1.0 : 0.0;
		double sv = k_ref * (p.dx * (p.x0 + i0 * p.cell) + p.dz * (p.z0 + j0 * p.cell));
		for (int m = 0; m < n; m++) {
			int i = i0 + di * m, j = j0 + dj * m;
			int q = j * n + i;
			if (depth[q] < p.h_wet) {
				break;
			}
			if (m > 0) {
				double hm = 0.5 * ((double)depth[q] + (double)depth[q - dj * n - di]);
				double k = surf_wavenumber(p.omega, hm, p.h_min);
				sv += sgn * std::sqrt(std::max(k * k - qn2, 0.0)) * p.cell;
			}
			if (fixed[q] == 1) {
				continue;
			}
			fixed[q] = 1;
			s[q] = sv;
			double kq = surf_wavenumber(p.omega, depth[q], p.h_min);
			double qt = std::sqrt(std::max(kq * kq - qn2, 0.0));
			p0[q] = sgn > 0.0 ? std::clamp(dt * kq / std::max(qt, 1e-9), p.kr_min * p.kr_min, p.kr_max * p.kr_max) : 1.0;
		}
	}
}

SurfPhaseOut surf_phase(const float *depth, int n, const SurfPhaseParams &p) {
	SurfPhaseOut out;
	const int nn = n * n;
	const double k_ref = surf_wavenumber(p.omega, std::max(p.h_ref, 1.0), p.h_min);
	std::vector<double> f(nn, 0.0), s(nn, BIG), pp(nn, 0.0);
	std::vector<unsigned char> fixed(nn, 0);
	for (int j = 0; j < n; j++) {
		for (int i = 0; i < n; i++) {
			int q = j * n + i;
			double h = depth[q];
			if (h < p.h_wet) {
				fixed[q] = 2;
				continue;
			}
			f[q] = surf_wavenumber(p.omega, h, p.h_min) * p.cell;
		}
	}
	boundary(depth, n, p, k_ref, s, fixed, pp);
	// эйконал
	for (int it = 0; it < p.iters; it++) {
		out.iters++;
		double change = 0.0;
		for (int o = 0; o < 4; o++) {
			int sx = (o == 0 || o == 3) ? 1 : -1;
			int sz = o < 2 ? 1 : -1;
			int j = sz > 0 ? 0 : n - 1;
			for (int jj = 0; jj < n; jj++, j += sz) {
				int i = sx > 0 ? 0 : n - 1;
				for (int ii = 0; ii < n; ii++, i += sx) {
					int q = j * n + i;
					if (fixed[q] != 0) {
						continue;
					}
					double a = std::min(i > 0 ? s[q - 1] : BIG, i < n - 1 ? s[q + 1] : BIG);
					double b = std::min(j > 0 ? s[q - n] : BIG, j < n - 1 ? s[q + n] : BIG);
					if (a > b) {
						std::swap(a, b);
					}
					if (a >= BIG * 0.5) {
						continue;
					}
					double fq = f[q];
					double v = b - a >= fq ? a + fq : 0.5 * (a + b + std::sqrt(2.0 * fq * fq - (b - a) * (b - a)));
					if (v < s[q]) {
						change = s[q] < BIG * 0.5 ? std::max(change, s[q] - v) : BIG;
						s[q] = v;
					}
				}
			}
		}
		if (change < p.tol) {
			break;
		}
	}
	// градиент
	std::vector<double> gx(nn, 0.0), gz(nn, 0.0);
	for (int j = 0; j < n; j++) {
		for (int i = 0; i < n; i++) {
			int q = j * n + i;
			if (s[q] >= BIG * 0.5) {
				continue;
			}
			for (int ax = 0; ax < 2; ax++) {
				int st = ax == 0 ? 1 : n;
				bool lo_ok = ax == 0 ? i > 0 : j > 0;
				bool hi_ok = ax == 0 ? i < n - 1 : j < n - 1;
				double lo = lo_ok ? s[q - st] : BIG;
				double hi = hi_ok ? s[q + st] : BIG;
				double g = 0.0;
				if (lo < BIG * 0.5 && hi < BIG * 0.5) {
					g = (hi - lo) / (2.0 * p.cell);
				} else if (hi < BIG * 0.5) {
					g = (hi - s[q]) / p.cell;
				} else if (lo < BIG * 0.5) {
					g = (s[q] - lo) / p.cell;
				}
				(ax == 0 ? gx : gz)[q] = g;
			}
		}
	}
	// перенос энергии
	static const int DI[4] = { 1, -1, 0, 0 };
	static const int DJ[4] = { 0, 0, 1, -1 };
	for (int it = 0; it < p.p_iters; it++) {
		for (int o = 0; o < 4; o++) {
			int sx = (o == 0 || o == 3) ? 1 : -1;
			int sz = o < 2 ? 1 : -1;
			int j = sz > 0 ? 0 : n - 1;
			for (int jj = 0; jj < n; jj++, j += sz) {
				int i = sx > 0 ? 0 : n - 1;
				for (int ii = 0; ii < n; ii++, i += sx) {
					int q = j * n + i;
					if (fixed[q] != 0 || s[q] >= BIG * 0.5) {
						continue;
					}
					double outf = 0.0, inf = 0.0;
					for (int e = 0; e < 4; e++) {
						int ni = i + DI[e], nj = j + DJ[e];
						double mx = gx[q], mz = gz[q];
						bool wet = false;
						int r = -1;
						if (ni >= 0 && nj >= 0 && ni < n && nj < n) {
							r = nj * n + ni;
							wet = s[r] < BIG * 0.5;
							if (wet) {
								mx += gx[r];
								mz += gz[r];
							}
						}
						double ml = std::sqrt(mx * mx + mz * mz);
						if (ml < 1e-12) {
							continue;
						}
						double un = (mx * DI[e] + mz * DJ[e]) / ml;
						if (un > 0.0) {
							outf += un;
						} else if (wet) {
							inf -= pp[r] * un;
						}
					}
					if (outf > 1e-9) {
						pp[q] = inf / outf;
					}
				}
			}
		}
	}
	// Kr, ограничение, размытие
	std::vector<double> kr(nn, 0.0), nxt(nn, 0.0);
	for (int q = 0; q < nn; q++) {
		kr[q] = s[q] < BIG * 0.5 ? std::clamp(std::sqrt(std::max(pp[q], 0.0)), p.kr_min, p.kr_max) : 0.0;
	}
	static const double W5[5] = { 1.0, 4.0, 6.0, 4.0, 1.0 };
	for (int pass = 0; pass < p.blur; pass++) {
		for (int ax = 0; ax < 2; ax++) {
			std::fill(nxt.begin(), nxt.end(), 0.0);
			for (int j = 0; j < n; j++) {
				for (int i = 0; i < n; i++) {
					int q = j * n + i;
					if (s[q] >= BIG * 0.5) {
						continue;
					}
					double acc = 0.0, ws = 0.0;
					for (int t = 0; t < 5; t++) {
						int ii = i + (ax == 0 ? t - 2 : 0);
						int jj = j + (ax == 1 ? t - 2 : 0);
						if (ii < 0 || jj < 0 || ii >= n || jj >= n) {
							continue;
						}
						int r = jj * n + ii;
						if (s[r] >= BIG * 0.5) {
							continue;
						}
						acc += kr[r] * W5[t];
						ws += W5[t];
					}
					nxt[q] = acc / ws;
				}
			}
			kr.swap(nxt);
		}
	}
	out.s.resize(nn);
	out.kr.resize(nn);
	out.gx.resize(nn);
	out.gz.resize(nn);
	for (int q = 0; q < nn; q++) {
		out.s[q] = (float)s[q];
		out.kr[q] = (float)kr[q];
		out.gx[q] = (float)gx[q];
		out.gz[q] = (float)gz[q];
	}
	return out;
}

} // namespace terra
