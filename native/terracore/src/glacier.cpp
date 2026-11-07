#include "glacier.h"

#include <algorithm>
#include <cmath>
#include <queue>

namespace terra {

static constexpr double GPI = 3.14159265358979323846;
static const int GI[8] = { 1, -1, 0, 0, 1, 1, -1, -1 };
static const int GJ[8] = { 0, 0, 1, -1, 1, -1, 1, -1 };
static const float GL[8] = { 1, 1, 1, 1, 1.41421356f, 1.41421356f, 1.41421356f, 1.41421356f };
static constexpr double RHO_G = 910.0 * 9.81;

void Glacier::setup(const float *bed, int w, int hh, const GlacierParams &prm) {
	W = w;
	H = hh;
	p = prm;
	cycles_done = 0;
	const size_t N = (size_t)W * H;
	b.assign(bed, bed + N);
	nan_mask.assign(N, 0);
	std::vector<float> vals;
	vals.reserve(N);
	float lo = 1e30f;
	for (size_t q = 0; q < N; q++) {
		if (b[q] != b[q]) {
			nan_mask[q] = 1;
		} else {
			vals.push_back(b[q]);
			lo = std::min(lo, b[q]);
		}
	}
	for (size_t q = 0; q < N; q++) {
		if (nan_mask[q]) {
			b[q] = lo;
		}
	}
	ela_m = p.ela;
	if (p.auto_ela && !vals.empty()) {
		float hi_v = -1e30f;
		for (float v : vals) {
			hi_v = std::max(hi_v, v);
		}
		ela_m = lo + (hi_v - lo) * std::clamp(p.ela_frac, 0.0f, 1.0f);
	}
	hi.assign(N, 0.0f);
	q.assign(N, 0.0f);
	mor.assign(N, 0.0f);
}

void Glacier::route(const std::vector<float> &s) {
	const size_t N = (size_t)W * H;
	std::vector<double> hf(s.begin(), s.end());
	typedef std::pair<double, int> PI;
	std::priority_queue<PI, std::vector<PI>, std::greater<PI>> pq;
	std::vector<uint8_t> seen(N, 0);
	for (size_t k = 0; k < N; k++) {
		const int i = (int)(k % W), j = (int)(k / W);
		if (i == 0 || j == 0 || i == W - 1 || j == H - 1 || nan_mask[k] || s[k] <= p.sea_level) {
			seen[k] = 1;
			pq.push({ hf[k], (int)k });
		}
	}
	stack.clear();
	stack.reserve(N);
	while (!pq.empty()) {
		const PI t = pq.top();
		pq.pop();
		stack.push_back(t.second);
		const int i = t.second % W, j = t.second / W;
		for (int d = 0; d < 8; d++) {
			const int ii = i + GI[d], jj = j + GJ[d];
			if (ii < 0 || jj < 0 || ii >= W || jj >= H) {
				continue;
			}
			const int k = jj * W + ii;
			if (seen[k]) {
				continue;
			}
			seen[k] = 1;
			if (hf[k] <= t.first) {
				hf[k] = t.first + 1e-4 * GL[d];
			}
			pq.push({ hf[k], k });
		}
	}
	rcv.assign(N, 0);
	for (size_t k = 0; k < N; k++) {
		rcv[k] = (int)k;
		const int i = (int)(k % W), j = (int)(k / W);
		double best = 0.0;
		for (int d = 0; d < 8; d++) {
			const int ii = i + GI[d], jj = j + GJ[d];
			if (ii < 0 || jj < 0 || ii >= W || jj >= H) {
				continue;
			}
			const int r = jj * W + ii;
			const double sl = (hf[k] - hf[r]) / GL[d];
			if (sl > best) {
				best = sl;
				rcv[k] = r;
			}
		}
	}
}

void Glacier::run(int cycles) {
	const size_t N = (size_t)W * H;
	if (N == 0) {
		return;
	}
	const double A = p.cell * p.cell;
	std::vector<float> s(N), ss(N), sl(N), bm(N), ht(N), e(N), dflux(N), dep(N);
	for (int cy = 0; cy < cycles && cycles_done < p.iters; cy++, cycles_done++) {
		for (size_t k = 0; k < N; k++) {
			s[k] = b[k] + hi[k];
		}
		route(s);
		// уклон поверхности (по сглаженной)
		for (int j = 0; j < H; j++) {
			for (int i = 0; i < W; i++) {
				double sum = 0;
				int c = 0;
				for (int bj = -1; bj <= 1; bj++) {
					for (int bi = -1; bi <= 1; bi++) {
						const int ii = std::clamp(i + bi, 0, W - 1), jj = std::clamp(j + bj, 0, H - 1);
						sum += s[(size_t)jj * W + ii];
						c++;
					}
				}
				ss[(size_t)j * W + i] = (float)(sum / c);
			}
		}
		for (int j = 0; j < H; j++) {
			for (int i = 0; i < W; i++) {
				const int i0 = std::max(0, i - 1), i1 = std::min(W - 1, i + 1);
				const int j0 = std::max(0, j - 1), j1 = std::min(H - 1, j + 1);
				const double gx = (ss[(size_t)j * W + i1] - ss[(size_t)j * W + i0]) / ((i1 - i0) * p.cell);
				const double gz = (ss[(size_t)j1 * W + i] - ss[(size_t)j0 * W + i]) / ((j1 - j0) * p.cell);
				sl[(size_t)j * W + i] = (float)std::max(0.05, std::sqrt(gx * gx + gz * gz));
			}
		}
		// баланс и поток льда сверху вниз
		std::fill(q.begin(), q.end(), 0.0f);
		for (size_t k = 0; k < N; k++) {
			bm[k] = (float)std::clamp((double)p.beta * (s[k] - ela_m), -(double)p.abl_max, (double)p.acc_max);
		}
		for (size_t t = N; t-- > 0;) {
			const int k = stack[t];
			q[k] = (float)std::max(0.0, q[k] + bm[k] * A);
			const int r = rcv[k];
			if (r != k) {
				q[r] += q[k];
			}
		}
		// толщина пластичного льда, затем растекание поперёк долины
		const double Q0 = p.acc_max * A * 40.0;
		for (size_t k = 0; k < N; k++) {
			if (nan_mask[k] || q[k] <= 0.0f) {
				ht[k] = 0.0f;
				continue;
			}
			const double hp = std::min((double)p.h_max, p.tau / (RHO_G * sl[k]));
			ht[k] = (float)(hp * q[k] / (q[k] + Q0));
		}
		for (size_t k = 0; k < N; k++) {
			const float th = std::max(ht[k], q[k] > 0.0f ? hi[k] : 0.0f);
			s[k] = th > 0.0f ? b[k] + th : -1e30f;
		}
		for (int pass = 0; pass < 6; pass++) {
			ss = s;
			for (int j = 1; j < H - 1; j++) {
				for (int i = 1; i < W - 1; i++) {
					const size_t k = (size_t)j * W + i;
					if (nan_mask[k]) {
						continue;
					}
					double sum = 0;
					int c = 0;
					for (int d = 0; d < 4; d++) {
						const float v = ss[(size_t)(j + GJ[d]) * W + i + GI[d]];
						if (v > -1e29f) {
							sum += v;
							c++;
						}
					}
					if (c == 0) {
						continue;
					}
					const double avg = sum / c;
					if (ss[k] > -1e29f) {
						s[k] = (float)std::max((double)b[k], 0.5 * ss[k] + 0.5 * avg);
					} else if (avg > b[k] + 1.0) {
						s[k] = (float)avg;
					}
				}
			}
		}
		for (size_t k = 0; k < N; k++) {
			const float tgt = s[k] > -1e29f ? std::max(0.0f, s[k] - b[k]) : 0.0f;
			// лёд копится от цикла к циклу (поверхность сглаживается — в долинах толще), без скачков
			hi[k] = 0.5f * hi[k] + 0.5f * tgt;
			if (tgt <= 0.0f && hi[k] < 1.0f) {
				hi[k] = 0.0f;
			}
		}
		// профиль Ная к краю: расстояние до края льда (фаска 3-4), H ≤ √(2τd/(ρg))
		{
			std::vector<float> dd(N);
			const float big = 1e9f;
			for (size_t k = 0; k < N; k++) {
				dd[k] = hi[k] > 0.5f ? big : 0.0f;
			}
			for (int j = 0; j < H; j++) {
				for (int i = 0; i < W; i++) {
					float &v = dd[(size_t)j * W + i];
					if (v == 0.0f) {
						continue;
					}
					if (i > 0) v = std::min(v, dd[(size_t)j * W + i - 1] + 3.0f);
					if (j > 0) v = std::min(v, dd[(size_t)(j - 1) * W + i] + 3.0f);
					if (i > 0 && j > 0) v = std::min(v, dd[(size_t)(j - 1) * W + i - 1] + 4.0f);
					if (i < W - 1 && j > 0) v = std::min(v, dd[(size_t)(j - 1) * W + i + 1] + 4.0f);
				}
			}
			for (int j = H - 1; j >= 0; j--) {
				for (int i = W - 1; i >= 0; i--) {
					float &v = dd[(size_t)j * W + i];
					if (v == 0.0f) {
						continue;
					}
					if (i < W - 1) v = std::min(v, dd[(size_t)j * W + i + 1] + 3.0f);
					if (j < H - 1) v = std::min(v, dd[(size_t)(j + 1) * W + i] + 3.0f);
					if (i < W - 1 && j < H - 1) v = std::min(v, dd[(size_t)(j + 1) * W + i + 1] + 4.0f);
					if (i > 0 && j < H - 1) v = std::min(v, dd[(size_t)(j + 1) * W + i - 1] + 4.0f);
				}
			}
			for (size_t k = 0; k < N; k++) {
				if (hi[k] <= 0.0f) {
					continue;
				}
				const double d = std::min(dd[k], 1e6f) / 3.0 * p.cell;
				hi[k] = (float)std::min((double)hi[k], std::sqrt(2.0 * p.tau * d / RHO_G));
			}
		}
		// эрозия: ∝ (ρ g H Sₛ)²; подрезание стенок над льдом (кары)
		double emax = 0.0, esum = 0.0;
		int ecnt = 0;
		// поток льда по всему сечению (лёд растёкся поперёк — у бортов тот же поток, но тоньше): размыть Q по льду
		std::vector<float> qs(q);
		for (int pass = 0; pass < 4; pass++) {
			std::vector<float> t2 = qs;
			for (int j = 1; j < H - 1; j++) {
				for (int i = 1; i < W - 1; i++) {
					const size_t k = (size_t)j * W + i;
					if (hi[k] <= 1.0f) {
						continue;
					}
					float m = t2[k];
					for (int d = 0; d < 4; d++) {
						const size_t r = (size_t)(j + GJ[d]) * W + i + GI[d];
						if (hi[r] > 1.0f) {
							m = std::max(m, t2[r] * 0.8f);
						}
					}
					qs[k] = m;
				}
			}
		}
		for (size_t k = 0; k < N; k++) {
			e[k] = 0.0f;
			if (hi[k] > 1.0f) {
				// скольжение ~ поток / сечение, по ложу — уклон; толще — сильнее (середина трога глубже бортов)
				const double wt = hi[k] / (hi[k] + 60.0);
				e[k] = (float)(std::sqrt(std::max(0.0f, qs[k]) / A) * std::clamp((double)sl[k], 0.05, 0.3) * wt * wt);
				esum += e[k];
				ecnt++;
			}
		}
		// поперёк долины — шире (лёд трёт всем сечением): размыть эрозию по льду, 3 прохода
		for (int pass = 0; pass < 3; pass++) {
			std::vector<float> t3 = e;
			for (int j = 1; j < H - 1; j++) {
				for (int i = 1; i < W - 1; i++) {
					const size_t k = (size_t)j * W + i;
					if (hi[k] <= 1.0f) {
						continue;
					}
					double sum = t3[k] * 2.0, w = 2.0;
					for (int d = 0; d < 8; d++) {
						const size_t r = (size_t)(j + GJ[d]) * W + i + GI[d];
						if (hi[r] > 1.0f) {
							sum += t3[r];
							w += 1.0;
						}
					}
					e[k] = (float)(sum / w);
				}
			}
		}
		const double eref = ecnt > 0 ? esum / ecnt : 0.0;
		if (p.cirque > 0.0f && eref > 0.0) {
			for (int j = 1; j < H - 1; j++) {
				for (int i = 1; i < W - 1; i++) {
					const size_t k = (size_t)j * W + i;
					if (hi[k] > 5.0f || nan_mask[k]) {
						continue;
					}
					if (b[k] < ela_m) {
						continue;
					}
					double best = 0.0;
					for (int d = 0; d < 8; d++) {
						const size_t r = (size_t)(j + GJ[d]) * W + i + GI[d];
						if (hi[r] > 15.0f && q[r] > Q0 * 0.3) {
							best = std::max(best, (b[k] - b[r]) / (GL[d] * p.cell));
						}
					}
					if (best > 0.4) {
						e[k] = (float)(p.cirque * eref * 2.5 * std::min(2.0, best));
					}
				}
			}
		}
		{
			std::vector<float> pos;
			for (size_t k = 0; k < N; k++) {
				if (e[k] > 0.0f) {
					pos.push_back(e[k]);
				}
			}
			if (pos.empty()) {
				continue;
			}
			const size_t k99 = (size_t)(0.99 * (pos.size() - 1));
			std::nth_element(pos.begin(), pos.begin() + k99, pos.end());
			emax = pos[k99];
			// выше 99-го перцентиля — не глубже его (без колодцев)
			for (size_t k = 0; k < N; k++) {
				e[k] = std::min(e[k], (float)emax);
			}
		}
		if (emax <= 0.0) {
			continue;
		}
		const double sc = (p.depth / std::max(1, p.iters)) / emax;
		const float cap = (float)(2.0 * p.depth / std::max(1, p.iters));
		std::fill(dflux.begin(), dflux.end(), 0.0f);
		std::fill(dep.begin(), dep.end(), 0.0f);
		for (size_t k = 0; k < N; k++) {
			const float de = (float)(e[k] * sc);
			b[k] -= de;
			dflux[k] = de * p.moraine;
		}
		// ложе под толстым льдом шлифуется: бугры срезаются (без зазубрин на дне трога)
		{
			std::vector<float> t4 = b;
			for (int j = 1; j < H - 1; j++) {
				for (int i = 1; i < W - 1; i++) {
					const size_t k = (size_t)j * W + i;
					if (hi[k] > 10.0f) {
						// только срезать выступы (бугры над соседями), впадины не засыпать — трог не мелеет
						const float avg = 0.25f * (t4[k - 1] + t4[k + 1] + t4[k - W] + t4[k + W]);
						b[k] += 0.3f * std::min(0.0f, avg - t4[k]);
					}
				}
			}
		}
		// морены: размытое — вниз по льду; в зоне таяния часть ссыпается на свободный от льда край (боковые),
		// всё оставшееся — там, где лёд кончился (конечные)
		for (size_t t = N; t-- > 0;) {
			const int k = stack[t];
			if (dflux[k] <= 0.0f) {
				continue;
			}
			const int r = rcv[k];
			if (hi[k] <= 2.0f) {
				// у края льда — не больше cap за цикл (вал, а не гора); остальное — дальше вниз (выносит вода)
				const float put = std::min({ dflux[k], cap, std::max(0.0f, 0.3f * p.depth - mor[k]) });
				dep[k] += put;
				dflux[k] -= put;
				if (r != k && dflux[k] > 0.0f) {
					dflux[r] += dflux[k] * 0.5f;
				}
				continue;
			}
			if (bm[k] < 0.0f) {
				const int i = k % W, j = k / W;
				for (int d = 0; d < 4; d++) {
					const int ii = i + GI[d], jj = j + GJ[d];
					if (ii < 0 || jj < 0 || ii >= W || jj >= H) {
						continue;
					}
					const int nb = jj * W + ii;
					if (hi[nb] <= 2.0f) {
						const float part = std::min(dflux[k] * 0.12f, cap);
						dep[nb] += part;
						dflux[k] -= part;
						break;
					}
				}
			}
			if (r != k) {
				dflux[r] += dflux[k];
			}
		}
		// ссыпать с размывом 3×3 (валы, не столбики)
		for (int j = 1; j < H - 1; j++) {
			for (int i = 1; i < W - 1; i++) {
				const size_t k = (size_t)j * W + i;
				if (dep[k] <= 0.0f) {
					continue;
				}
				const float v = dep[k] / 16.0f;
				for (int bj = -1; bj <= 1; bj++) {
					for (int bi = -1; bi <= 1; bi++) {
						const float w = (float)((bi == 0 ? 2 : 1) * (bj == 0 ? 2 : 1));
						const size_t r = (size_t)(j + bj) * W + i + bi;
						b[r] += v * w;
						mor[r] += v * w;
					}
				}
			}
		}
	}
}

void Glacier::heights(float *out) const {
	const size_t N = (size_t)W * H;
	for (size_t k = 0; k < N; k++) {
		out[k] = nan_mask[k] ? NAN : b[k] + (p.keep_ice ? hi[k] : 0.0f);
	}
}

void Glacier::ice(float *out) const {
	std::copy(hi.begin(), hi.end(), out);
}

// ---------------- снег ----------------

static float snoise2(double x, double z, uint32_t seed) {
	auto h = [&](int64_t a, int64_t c) {
		uint32_t v = (uint32_t)a * 0x9E3779B1u ^ (uint32_t)c * 0x85EBCA77u ^ seed;
		v ^= v >> 16;
		v *= 0x7feb352dU;
		v ^= v >> 15;
		v *= 0x846ca68bU;
		v ^= v >> 16;
		return (v >> 8) * (1.0f / 16777216.0f);
	};
	const double fx0 = std::floor(x), fz0 = std::floor(z);
	const int64_t x0 = (int64_t)fx0, z0 = (int64_t)fz0;
	double fx = x - fx0, fz = z - fz0;
	fx = fx * fx * (3 - 2 * fx);
	fz = fz * fz * (3 - 2 * fz);
	const double a = h(x0, z0), bb = h(x0 + 1, z0), c = h(x0, z0 + 1), d = h(x0 + 1, z0 + 1);
	return (float)((a + (bb - a) * fx) * (1 - fz) + (c + (d - c) * fx) * fz - 0.5);
}

void snow_cover(const float *h, int W, int H, const SnowParams &p, float *out) {
	const size_t N = (size_t)W * H;
	const double cs = p.cell;
	const double wx = std::cos(p.wind_dir * GPI / 180.0), wz = std::sin(p.wind_dir * GPI / 180.0);
	const int dsteps = std::max(1, (int)std::lround(p.drift_dist / cs));
	auto at = [&](int i, int j) {
		i = std::clamp(i, 0, W - 1);
		j = std::clamp(j, 0, H - 1);
		const float v = h[(size_t)j * W + i];
		return v == v ? v : 0.0f;
	};
	std::vector<float> s(N, 0.0f);
	for (int j = 0; j < H; j++) {
		for (int i = 0; i < W; i++) {
			const size_t k = (size_t)j * W + i;
			const float z = h[k];
			if (z != z) {
				s[k] = 0.0f;
				continue;
			}
			const double x = i * cs, zz = j * cs;
			const double line = p.snowline + p.edge_noise * 2.0 * (snoise2(x / 400.0, zz / 400.0, p.seed) +
					0.5 * snoise2(x / 150.0, zz / 150.0, p.seed + 1));
			double t = std::clamp((z - line) * p.grad / 100.0, 0.0, (double)p.max_depth);
			if (t <= 0.0) {
				s[k] = 0.0f;
				continue;
			}
			// сход с крутого
			const double gx = (at(i + 1, j) - at(i - 1, j)) / (2 * cs), gz = (at(i, j + 1) - at(i, j - 1)) / (2 * cs);
			const double sd = std::atan(std::sqrt(gx * gx + gz * gz)) * 180.0 / GPI;
			const double f = 1.0 - std::clamp((sd - 30.0) / std::max(1.0, p.shed - 30.0), 0.0, 1.0);
			// вогнутость (лапласиан на 2 клетки)
			const double lap = (at(i + 2, j) + at(i - 2, j) + at(i, j + 2) + at(i, j - 2) - 4.0 * z) / (4.0 * cs * cs);
			const double fc = 1.0 + p.concave * std::clamp(lap * cs * 8.0, -0.6, 1.0);
			// укрытость Винстрала: наибольший угол возвышения выше по ветру
			double sx = -1.0;
			for (int d = 1; d <= dsteps; d++) {
				const double ang = std::atan((at((int)std::lround(i - wx * d), (int)std::lround(j - wz * d)) - z) / (d * cs));
				sx = std::max(sx, ang);
			}
			double v = t * f * fc;
			if (sx > 0.05) {
				v += p.drift * p.max_depth * 0.6 * std::clamp((sx - 0.05) / 0.3, 0.0, 1.0) * f;
			} else if (sx < -0.05) {
				v *= 1.0 - p.drift * 0.8 * std::clamp((-sx - 0.05) / 0.25, 0.0, 1.0);
			}
			s[k] = (float)std::max(0.0, v);
		}
	}
	// карнизы: острая бровка (с наветра поверхность, с подветра — обрыв) — валик на подветренной стороне
	if (p.cornice > 0.0f) {
		std::vector<float> add(N, 0.0f);
		for (int j = 2; j < H - 2; j++) {
			for (int i = 2; i < W - 2; i++) {
				const size_t k = (size_t)j * W + i;
				if (s[k] <= 0.05f) {
					continue;
				}
				const float z = at(i, j);
				const float down = at((int)std::lround(i + wx * 2), (int)std::lround(j + wz * 2));
				const float up = at((int)std::lround(i - wx * 2), (int)std::lround(j - wz * 2));
				if (z - down > 2.0 * cs * std::tan(40.0 * GPI / 180.0) && up - z < 0.3 * cs) {
					const int i1 = (int)std::lround(i + wx), j1 = (int)std::lround(j + wz);
					if (i1 >= 0 && j1 >= 0 && i1 < W && j1 < H) {
						add[k] += p.cornice;
						add[(size_t)j1 * W + i1] += p.cornice * 0.6f;
					}
				}
			}
		}
		for (size_t k = 0; k < N; k++) {
			s[k] += add[k];
		}
	}
	// гладко: 2 прохода 3×3 по снегу
	std::vector<float> u(N);
	for (int pass = 0; pass < 2; pass++) {
		for (int j = 0; j < H; j++) {
			for (int i = 0; i < W; i++) {
				double sum = 0, wsum = 0;
				for (int bj = -1; bj <= 1; bj++) {
					for (int bi = -1; bi <= 1; bi++) {
						const int ii = std::clamp(i + bi, 0, W - 1), jj = std::clamp(j + bj, 0, H - 1);
						const double w = (bi == 0 ? 2 : 1) * (bj == 0 ? 2 : 1);
						sum += s[(size_t)jj * W + ii] * w;
						wsum += w;
					}
				}
				u[(size_t)j * W + i] = (float)(sum / wsum);
			}
		}
		s.swap(u);
	}
	std::copy(s.begin(), s.end(), out);
}

} // namespace terra
