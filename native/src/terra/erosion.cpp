#include <queue>
#include "erosion.h"

#include <algorithm>
#include <limits>
#include <atomic>
#include <cmath>
#include <condition_variable>
#include <functional>
#include <mutex>
#include <thread>

namespace terra {

namespace {

// Пул потоков на время run(): проход = parallel_for по строкам; главный поток работает вместе с остальными.
class RowPool {
public:
	explicit RowPool(int threads) {
		const int n = std::max(1, threads) - 1;
		for (int t = 0; t < n; t++) {
			workers.emplace_back([this]() { loop(); });
		}
	}
	~RowPool() {
		{
			std::lock_guard<std::mutex> g(m);
			quit = true;
			gen++;
		}
		cv.notify_all();
		for (auto &w : workers) {
			w.join();
		}
	}
	void parallel_for(int rows, const std::function<void(int, int)> &fn) {
		const int chunk = std::max(1, rows / (int)(4 * (workers.size() + 1)));
		{
			std::lock_guard<std::mutex> g(m);
			job = &fn;
			nrows = rows;
			step = chunk;
			next = 0;
			active = (int)workers.size();
			gen++;
		}
		cv.notify_all();
		work();
		std::unique_lock<std::mutex> lk(m);
		done_cv.wait(lk, [this]() { return active == 0; });
		job = nullptr;
	}

private:
	std::vector<std::thread> workers;
	std::mutex m;
	std::condition_variable cv, done_cv;
	const std::function<void(int, int)> *job = nullptr;
	std::atomic<int> next{ 0 };
	int nrows = 0, step = 1, active = 0;
	uint64_t gen = 0;
	bool quit = false;
	void work() {
		for (;;) {
			const int r0 = next.fetch_add(step);
			if (r0 >= nrows) {
				break;
			}
			(*job)(r0, std::min(nrows, r0 + step));
		}
	}
	void loop() {
		uint64_t seen = 0;
		for (;;) {
			{
				std::unique_lock<std::mutex> lk(m);
				cv.wait(lk, [&]() { return gen != seen; });
				seen = gen;
				if (quit) {
					return;
				}
			}
			work();
			{
				std::lock_guard<std::mutex> g(m);
				active--;
			}
			done_cv.notify_one();
		}
	}
};

// 8 труб: Л, П, В, Н, ЛВ, ПВ, ЛН, ПН (В — j−1)
const int DI[8] = { -1, 1, 0, 0, -1, 1, -1, 1 };
const int DJ[8] = { 0, 0, -1, 1, -1, -1, 1, 1 };
const float INVL[8] = { 1, 1, 1, 1, 0.70710678f, 0.70710678f, 0.70710678f, 0.70710678f };
const float PW[8] = { 1, 1, 1, 1, 0.70710678f, 0.70710678f, 0.70710678f, 0.70710678f };  // сечение диагонали
const float EX[8] = { -1, 1, 0, 0, -0.70710678f, 0.70710678f, -0.70710678f, 0.70710678f };
const float EZ[8] = { 0, 0, -1, 1, -0.70710678f, -0.70710678f, 0.70710678f, 0.70710678f };

inline float hash01(uint32_t a, uint32_t b) {
	uint32_t v = a * 0x9E3779B1u ^ (b + 0x7F4A7C15u) * 0x85EBCA6Bu;
	v ^= v >> 16;
	v *= 0x7FEB352Du;
	v ^= v >> 15;
	v *= 0x846CA68Bu;
	v ^= v >> 16;
	return (v & 0xFFFFFF) / 16777215.0f;
}

} // namespace

void Erosion::setup(const float *heights, int pW, int pH, const ErosionParams &pp) {
	W = pW;
	H = pH;
	p = pp;
	steps = 0;
	acc_n = 0;
	inv_cell = (float)(1.0 / std::max(p.cell, 1e-6));
	const size_t N = (size_t)W * H;
	b.resize(N);
	for (size_t k = 0; k < N; k++) {
		b[k] = std::isnan(heights[k]) ? p.sea_level * inv_cell : heights[k] * inv_cell;
	}
	for (auto *a : { &d, &s, &u, &v, &d2, &s2, &b2, &tout, &tsum, &wacc, &facc }) {
		a->assign(N, 0.0f);
	}
	f.assign(N * 8, 0.0f);
}

void Erosion::heights(float *out) const {
	const float c = (float)p.cell;
	for (size_t k = 0; k < b.size(); k++) {
		out[k] = (b[k] + s[k]) * c;   // взвесь оседает (объём не теряется)
	}
}

void Erosion::water(float *out) const {
	const float c = (float)p.cell;
	for (size_t k = 0; k < wacc.size(); k++) {
		out[k] = wacc[k] * c;
	}
}

void Erosion::flow(float *out) const {
	const float c = (float)p.cell;
	for (size_t k = 0; k < facc.size(); k++) {
		out[k] = facc[k] * c;
	}
}

void Erosion::run(int iters, int threads) {
	if (W < 3 || H < 3) {
		return;
	}
	if (threads <= 0) {
		threads = (int)std::max(1u, std::min(16u, std::thread::hardware_concurrency()));
	}
	RowPool pool(threads);
	const float dt = p.dt, g = 9.81f;
	const float rain = p.rain * inv_cell, sea = p.sea_level * inv_cell;
	const float maxd = std::max(p.max_depth * inv_cell, 1e-4f), maxe = p.max_erode * inv_cell;
	const float vmax = 0.9f / dt;
	for (int it = 0; it < iters; it++) {
		const uint32_t st = (uint32_t)steps * 2654435761u ^ p.seed;
		// 1) дождь
		pool.parallel_for(H, [&](int j0, int j1) {
			for (int j = j0; j < j1; j++) {
				for (int i = 0; i < W; i++) {
					const size_t k = (size_t)j * W + i;
					d[k] += dt * rain * (1.0f - p.rain_noise + p.rain_noise * 2.0f * hash01(st, (uint32_t)k));
				}
			}
		});
		// 2) потоки по 8 трубам (4 по осям + 4 по диагоналям, длина √2: русла не тянутся вдоль осей сетки);
		// каждая клетка пишет только свои потоки, читает воду соседей; за краем — собственное дно (сток наружу)
		pool.parallel_for(H, [&](int j0, int j1) {
			for (int j = j0; j < j1; j++) {
				for (int i = 0; i < W; i++) {
					const size_t k = (size_t)j * W + i;
					const float dk = d[k];
					const float h = b[k] + dk;
					float *fk = &f[k * 8];
					float sum = 0.0f;
					for (int q = 0; q < 8; q++) {
						const int ii = i + DI[q], jj = j + DJ[q];
						const float hn = (ii < 0 || jj < 0 || ii >= W || jj >= H) ? b[k] : b[(size_t)jj * W + ii] + d[(size_t)jj * W + ii];
						const float a = std::max(0.0f, fk[q] + dt * g * (h - hn) * INVL[q] * PW[q]);
						fk[q] = a;
						sum += a;
					}
					if (sum > 0.0f) {
						const float K = std::min(1.0f, dk / (sum * dt));
						if (K < 1.0f) {
							for (int q = 0; q < 8; q++) {
								fk[q] *= K;
							}
						}
					}
				}
			}
		});
		// 3) вода и скорость: приток — потоки соседей в сторону этой клетки; скорость — средний расход через
		// клетку по всем трубам (Mei: (вход + выход) / 2 по каждому направлению) / глубина
		pool.parallel_for(H, [&](int j0, int j1) {
			for (int j = j0; j < j1; j++) {
				for (int i = 0; i < W; i++) {
					const size_t k = (size_t)j * W + i;
					const float *fk = &f[k * 8];
					float in = 0.0f, out = 0.0f, wx = 0.0f, wz = 0.0f;
					for (int q = 0; q < 8; q++) {
						out += fk[q];
						// сосед с противоположной стороны шлёт сюда по направлению q
						const int ii = i - DI[q], jj = j - DJ[q];
						float fin = 0.0f;
						if (ii >= 0 && jj >= 0 && ii < W && jj < H) {
							fin = f[((size_t)jj * W + ii) * 8 + q];
						}
						in += fin;
						const float through = 0.5f * (fk[q] + fin);
						wx += through * EX[q];
						wz += through * EZ[q];
					}
					float nd = std::max(0.0f, d[k] + dt * (in - out));
					if (b[k] < sea) {
						nd = std::max(nd, sea - b[k]);   // море: вода до уровня моря
					}
					const float dav = 0.5f * (d[k] + nd);
					float uu = 0.0f, vv = 0.0f;
					if (dav > 2e-3f) {
						uu = wx / dav;
						vv = wz / dav;
					}
					u[k] = std::max(-vmax, std::min(vmax, uu));
					v[k] = std::max(-vmax, std::min(vmax, vv));
					d2[k] = nd;
				}
			}
		});
		d.swap(d2);
		// 4) размыв / осаждение (дно пишется в b2 — соседи читаются из старого b)
		pool.parallel_for(H, [&](int j0, int j1) {
			for (int j = j0; j < j1; j++) {
				for (int i = 0; i < W; i++) {
					const size_t k = (size_t)j * W + i;
					const float bl = b[k - (i > 0 ? 1 : 0)], br = b[k + (i < W - 1 ? 1 : 0)];
					const float bt = b[k - (j > 0 ? W : 0)], bb = b[k + (j < H - 1 ? W : 0)];
					const float gx = 0.5f * (br - bl), gz = 0.5f * (bb - bt);
					const float g2 = gx * gx + gz * gz;
					const float sina = std::sqrt(g2 / (1.0f + g2));
					const float vel = std::sqrt(u[k] * u[k] + v[k] * v[k]);
					const float df = std::min(d[k], maxd) / maxd;
					const float C = p.capacity * std::max(sina, p.min_tilt) * vel * df;
					float nb = b[k];
					if (C > s[k]) {
						const float e = std::min(p.dissolve * (C - s[k]), maxe);
						nb -= e;
						s[k] += e;
					} else {
						const float a = p.deposit * (s[k] - C);
						nb += a;
						s[k] -= a;
					}
					b2[k] = nb;
				}
			}
		});
		b.swap(b2);
		// 5) перенос взвеси вместе с водой (консервативно): из клетки уходит та же доля взвеси, что и воды по
		// каждой трубе (доли ≤ 1 — ограничены объёмом воды в шаге 2); за край — уносится. d2 — вода до шага 3.
		// Сначала взвесь на единицу потока каждой клетки (tout), потом сбор от соседей.
		pool.parallel_for(H, [&](int j0, int j1) {
			for (int j = j0; j < j1; j++) {
				for (int i = 0; i < W; i++) {
					const size_t k = (size_t)j * W + i;
					const float *fk = &f[k * 8];
					float out = 0.0f;
					for (int q = 0; q < 8; q++) {
						out += fk[q];
					}
					const float dk0 = d2[k];
					const float fo = dk0 > 1e-6f ? std::min(1.0f, out * dt / dk0) : 0.0f;
					tout[k] = out > 0.0f ? s[k] * fo / out : 0.0f;
					tsum[k] = s[k] * (1.0f - fo);
				}
			}
		});
		// 6) испарение и средние (реки)
		const float ema = 0.02f;
		pool.parallel_for(H, [&](int j0, int j1) {
			for (int j = j0; j < j1; j++) {
				for (int i = 0; i < W; i++) {
					const size_t k = (size_t)j * W + i;
					float ns = tsum[k];
					for (int q = 0; q < 8; q++) {
						const int ii = i - DI[q], jj = j - DJ[q];
						if (ii < 0 || jj < 0 || ii >= W || jj >= H) {
							continue;
						}
						const size_t nq = (size_t)jj * W + ii;
						ns += tout[nq] * f[nq * 8 + q];
					}
					s2[k] = ns;
					d[k] *= 1.0f - p.evaporation * dt;
					const float vel = std::sqrt(u[k] * u[k] + v[k] * v[k]);
					wacc[k] += ema * ((b[k] < sea ? 0.0f : d[k]) - wacc[k]);
					facc[k] += ema * ((b[k] < sea ? 0.0f : vel * d[k]) - facc[k]);
				}
			}
		});
		s.swap(s2);
		steps++;
		if (p.thermal_every > 0 && steps % p.thermal_every == 0) {
			thermal_pool(&pool);
		}
	}
}

void Erosion::thermal(int threads) {
	RowPool pool(threads > 0 ? threads : 1);
	thermal_pool(&pool);
}

void Erosion::thermal_pool(void *pp) {
	RowPool &pool = *static_cast<RowPool *>(pp);
	const float tn = std::tan(p.talus_deg * 3.14159265f / 180.0f);
	static const int di[8] = { -1, 1, 0, 0, -1, 1, -1, 1 };
	static const int dj[8] = { 0, 0, -1, 1, -1, -1, 1, 1 };
	static const float dl[8] = { 1, 1, 1, 1, 1.41421356f, 1.41421356f, 1.41421356f, 1.41421356f };
	// проход 1: сколько уходит из клетки и сумма излишков (для долей)
	pool.parallel_for(H, [&](int j0, int j1) {
		for (int j = j0; j < j1; j++) {
			for (int i = 0; i < W; i++) {
				const size_t k = (size_t)j * W + i;
				float sum = 0, mx = 0;
				for (int q = 0; q < 8; q++) {
					const int ii = i + di[q], jj = j + dj[q];
					if (ii < 0 || jj < 0 || ii >= W || jj >= H) {
						continue;
					}
					const float ex = b[k] - b[(size_t)jj * W + ii] - tn * dl[q];
					if (ex > 0) {
						sum += ex;
						mx = std::max(mx, ex);
					}
				}
				tsum[k] = sum;
				tout[k] = p.thermal_rate * 0.5f * mx;
			}
		}
	});
	// проход 2: собрать (клетка теряет tout, получает долю tout соседей)
	pool.parallel_for(H, [&](int j0, int j1) {
		for (int j = j0; j < j1; j++) {
			for (int i = 0; i < W; i++) {
				const size_t k = (size_t)j * W + i;
				float nb = b[k] - (tsum[k] > 0 ? tout[k] : 0.0f);
				for (int q = 0; q < 8; q++) {
					const int ii = i + di[q], jj = j + dj[q];
					if (ii < 0 || jj < 0 || ii >= W || jj >= H) {
						continue;
					}
					const size_t n = (size_t)jj * W + ii;
					if (tsum[n] <= 0) {
						continue;
					}
					const float ex = b[n] - b[k] - tn * dl[q];
					if (ex > 0) {
						nb += tout[n] * ex / tsum[n];
					}
				}
				b2[k] = nb;
			}
		}
	});
	b.swap(b2);
}

} // namespace terra

namespace terra {

void carve_channels(float *h, int W, int H, const ChannelParams &p) {
	const size_t N = (size_t)W * H;
	static const int di[8] = { -1, 1, 0, 0, -1, 1, -1, 1 };
	static const int dj[8] = { 0, 0, -1, 1, -1, -1, 1, 1 };
	static const float dl[8] = { 1, 1, 1, 1, 1.41421356f, 1.41421356f, 1.41421356f, 1.41421356f };
	const float cell = (float)p.cell, area = cell * cell;
	std::vector<uint32_t> order(N);
	std::vector<float> A(N), L(N), dh(N), tmp(N);
	for (int it = 0; it < p.iters; it++) {
		for (size_t k = 0; k < N; k++) {
			order[k] = (uint32_t)k;
		}
		std::sort(order.begin(), order.end(), [&](uint32_t a, uint32_t b) {
			const float ha = std::isnan(h[a]) ? -1e30f : h[a], hb = std::isnan(h[b]) ? -1e30f : h[b];
			return ha > hb || (ha == hb && a < b);
		});
		std::fill(A.begin(), A.end(), 0.0f);
		std::fill(L.begin(), L.end(), 0.0f);
		std::fill(dh.begin(), dh.end(), 0.0f);
		for (uint32_t k : order) {
			const float hk = h[k];
			if (std::isnan(hk)) {
				continue;
			}
			A[k] += area;
			const int i = (int)(k % W), j = (int)(k / W);
			float wsum = 0, smax = 0, hlow = hk;
			float wq[8];
			for (int q = 0; q < 8; q++) {
				wq[q] = 0;
				const int ii = i + di[q], jj = j + dj[q];
				if (ii < 0 || jj < 0 || ii >= W || jj >= H) {
					continue;
				}
				const float hn = h[(size_t)jj * W + ii];
				if (std::isnan(hn) || hn >= hk) {
					continue;
				}
				const float s = (hk - hn) / (dl[q] * cell);
				wq[q] = std::pow(s, 1.1f) * (dl[q] > 1.0f ? 0.70710678f : 1.0f);
				wsum += wq[q];
				if (s > smax) {
					smax = s;
					hlow = hn;
				}
			}
			float e = 0, d = 0;
			const float sqA = std::sqrt(A[k]);
			if (wsum > 0) {
				const float cap = p.kc * sqA * smax;
				if (L[k] > cap) {
					d = std::min((L[k] - cap) * p.deposit, 0.45f * (hk - hlow));
				} else {
					e = p.k * std::sqrt(std::max(0.0f, A[k] - p.a0)) * smax;
					e = std::min(std::min(e, p.max_cut), 0.45f * (hk - hlow));
				}
			} else {
				d = L[k];     // яма / край: груз оседает
			}
			dh[k] = d - e;
			const float out = L[k] + e - d;
			if (wsum > 0) {
				for (int q = 0; q < 8; q++) {
					if (wq[q] <= 0) {
						continue;
					}
					const size_t nq = (size_t)(j + dj[q]) * W + (i + di[q]);
					const float f = wq[q] / wsum;
					A[nq] += A[k] * f;
					L[nq] += out * f;
				}
			}
		}
		// русло шире клетки: изменение размывается (крест 3×3)
		if (p.widen > 0) {
			for (int j = 0; j < H; j++) {
				for (int i = 0; i < W; i++) {
					const size_t k = (size_t)j * W + i;
					float s = 0, n = 0;
					for (int q = 0; q < 4; q++) {
						const int ii = i + di[q], jj = j + dj[q];
						if (ii >= 0 && jj >= 0 && ii < W && jj < H) {
							s += dh[(size_t)jj * W + ii];
							n += 1;
						}
					}
					tmp[k] = dh[k] * (1.0f - p.widen) + (n > 0 ? s / n : dh[k]) * p.widen;
				}
			}
			dh.swap(tmp);
		}
		for (size_t k = 0; k < N; k++) {
			if (!std::isnan(h[k])) {
				h[k] += dh[k];
			}
		}
	}
}

} // namespace terra


namespace terra {

namespace {
const int FDI[8] = { -1, 1, 0, 0, -1, 1, -1, 1 };
const int FDJ[8] = { 0, 0, -1, 1, -1, -1, 1, 1 };
const float FDL[8] = { 1, 1, 1, 1, 1.41421356f, 1.41421356f, 1.41421356f, 1.41421356f };

// заполнение ям (Barnes 2014, priority-flood + ε): от края области внутрь
void fill_pits(std::vector<float> &g, int W, int H) {
	typedef std::pair<float, int> PI;
	std::priority_queue<PI, std::vector<PI>, std::greater<PI>> pq;
	std::vector<char> seen((size_t)W * H, 0);
	for (int i = 0; i < W; i++) {
		for (int j : { 0, H - 1 }) {
			const int q = j * W + i;
			if (!seen[q]) { seen[q] = 1; pq.push({ g[q], q }); }
		}
	}
	for (int j = 0; j < H; j++) {
		for (int i : { 0, W - 1 }) {
			const int q = j * W + i;
			if (!seen[q]) { seen[q] = 1; pq.push({ g[q], q }); }
		}
	}
	while (!pq.empty()) {
		const PI t = pq.top();
		pq.pop();
		const int i = t.second % W, j = t.second / W;
		for (int k = 0; k < 8; k++) {
			const int ii = i + FDI[k], jj = j + FDJ[k];
			if (ii < 0 || jj < 0 || ii >= W || jj >= H) continue;
			const int q = jj * W + ii;
			if (seen[q]) continue;
			seen[q] = 1;
			const float e = 1e-4f * FDL[k];
			if (g[q] <= t.first + e) g[q] = t.first + e;
			pq.push({ g[q], q });
		}
	}
}

// сток MFD (p) по g (уже без ям): площадь на клетку area; nan — не участвует
void mfd(const std::vector<float> &g, int W, int H, float area, float pexp, std::vector<float> &A, std::vector<float> *smax) {
	const size_t N = (size_t)W * H;
	std::vector<uint32_t> order(N);
	for (size_t k = 0; k < N; k++) order[k] = (uint32_t)k;
	std::sort(order.begin(), order.end(), [&](uint32_t a, uint32_t b) { return g[a] > g[b] || (g[a] == g[b] && a < b); });
	A.assign(N, 0.0f);
	if (smax) smax->assign(N, 0.0f);
	for (uint32_t k : order) {
		A[k] += area;
		const int i = (int)(k % W), j = (int)(k / W);
		float w[8], s = 0, sm = 0;
		for (int q = 0; q < 8; q++) {
			w[q] = 0;
			const int ii = i + FDI[q], jj = j + FDJ[q];
			if (ii < 0 || jj < 0 || ii >= W || jj >= H) continue;
			const float d = (g[k] - g[(size_t)jj * W + ii]) / FDL[q];
			if (d > 0) {
				w[q] = std::pow(d, pexp);
				s += w[q];
				sm = std::max(sm, d);
			}
		}
		if (smax) (*smax)[k] = sm;
		if (s <= 0) continue;
		for (int q = 0; q < 8; q++)
			if (w[q] > 0) A[(size_t)(j + FDJ[q]) * W + i + FDI[q]] += A[k] * w[q] / s;
	}
}
} // namespace

void ridge_sculpt(float *h, int W, int H, const RidgeParams &p) {
	const size_t N = (size_t)W * H;
	const float cell = (float)p.cell, area = cell * cell;
	std::vector<float> g(N), gi(N), A, Ai, S, R(N), T(N);
	for (int it = 0; it < p.iters; it++) {
		for (size_t k = 0; k < N; k++) {
			g[k] = std::isnan(h[k]) ? 0.0f : h[k];
			gi[k] = -g[k];
		}
		fill_pits(g, W, H);
		fill_pits(gi, W, H);
		mfd(g, W, H, area, 1.1f, A, &S);
		mfd(gi, W, H, area, 1.1f, Ai, nullptr);
		float lai = 1.0f;
		for (size_t k = 0; k < N; k++) lai = std::max(lai, std::log(Ai[k] / area));
		// гребень — полоса, не линия в клетку: доля над порогом, размытая на ridge_w (дважды бокс — почти гаусс)
		for (size_t k = 0; k < N; k++) R[k] = std::max(0.0f, (std::log(Ai[k] / area) / lai - p.r0) / std::max(0.05f, 1.0f - p.r0));
		const int rb = std::max(1, (int)std::lround(p.ridge_w / cell * 0.5f));
		for (int pass = 0; pass < 2; pass++) {
			for (int j = 0; j < H; j++) {
				float acc = 0;
				int cnt = 0;
				for (int i = -rb; i < W + rb; i++) {
					if (i + rb < W) { acc += R[(size_t)j * W + i + rb]; cnt++; }
					if (i - rb - 1 >= 0) { acc -= R[(size_t)j * W + i - rb - 1]; cnt--; }
					if (i >= 0 && i < W) T[(size_t)j * W + i] = acc / cnt;
				}
			}
			for (int i = 0; i < W; i++) {
				float acc = 0;
				int cnt = 0;
				for (int j = -rb; j < H + rb; j++) {
					if (j + rb < H) { acc += T[(size_t)(j + rb) * W + i]; cnt++; }
					if (j - rb - 1 >= 0) { acc -= T[(size_t)(j - rb - 1) * W + i]; cnt--; }
					if (j >= 0 && j < H) R[(size_t)j * W + i] = acc / cnt;
				}
			}
		}
		// врезание долин; размыто на клетку — V-профиль, а не щель
		for (size_t k = 0; k < N; k++) {
			const float e = p.k_valley * std::sqrt(std::max(0.0f, A[k] - p.a0)) * S[k] / cell;
			T[k] = std::min(e, 0.5f * cell * S[k] + 0.05f);
		}
		for (int j = 0; j < H; j++) {
			for (int i = 0; i < W; i++) {
				float acc = 0, wsum = 0;
				for (int dj = -1; dj <= 1; dj++) {
					for (int di = -1; di <= 1; di++) {
						const int ii = i + di, jj = j + dj;
						if (ii < 0 || jj < 0 || ii >= W || jj >= H) continue;
						const float wt = (di == 0 && dj == 0) ? 4.0f : ((di == 0 || dj == 0) ? 2.0f : 1.0f);
						acc += T[(size_t)jj * W + ii] * wt;
						wsum += wt;
					}
				}
				g[(size_t)j * W + i] = acc / wsum;
			}
		}
		for (size_t k = 0; k < N; k++) {
			if (std::isnan(h[k])) continue;
			const float up = p.k_ridge * std::min(1.0f, R[k] * 2.0f);
			h[k] += p.uplift + up - std::max(T[k] * 0.5f, g[k]);
		}
		// склоны круче откоса осыпаются (борта долин не отвесные)
		const float tl = std::tan(p.talus_deg * 0.0174533f) * cell;
		for (int pass = 0; pass < 2; pass++) {
			for (int j = 0; j < H; j++) {
				for (int i = 0; i < W; i++) {
					const size_t k = (size_t)j * W + i;
					if (std::isnan(h[k])) continue;
					for (int q = 0; q < 4; q++) {
						const int ii = i + FDI[q], jj = j + FDJ[q];
						if (ii < 0 || jj < 0 || ii >= W || jj >= H) continue;
						const size_t k2 = (size_t)jj * W + ii;
						if (std::isnan(h[k2])) continue;
						const float d = h[k] - h[k2];
						if (d > tl) {
							const float m = (d - tl) * 0.25f;
							h[k] -= m;
							h[k2] += m;
						}
					}
				}
			}
		}
	}
}

void river_carve(float *h, int W, int H, const RiverParams &p, std::vector<float> &lines) {
	const size_t N = (size_t)W * H;
	const float cell = (float)p.cell, area = cell * cell;
	std::vector<float> g(N);
	for (size_t k = 0; k < N; k++) g[k] = std::isnan(h[k]) ? 0.0f : h[k];
	fill_pits(g, W, H);
	// D8: куда течёт (крутейший спуск), водосбор
	std::vector<int> rec(N, -1);
	for (size_t k = 0; k < N; k++) {
		const int i = (int)(k % W), j = (int)(k / W);
		float best = 0;
		for (int q = 0; q < 8; q++) {
			const int ii = i + FDI[q], jj = j + FDJ[q];
			if (ii < 0 || jj < 0 || ii >= W || jj >= H) continue;
			const float d = (g[k] - g[(size_t)jj * W + ii]) / FDL[q];
			if (d > best) { best = d; rec[k] = jj * W + ii; }
		}
	}
	std::vector<uint32_t> order(N);
	for (size_t k = 0; k < N; k++) order[k] = (uint32_t)k;
	std::sort(order.begin(), order.end(), [&](uint32_t a, uint32_t b) { return g[a] > g[b] || (g[a] == g[b] && a < b); });
	std::vector<float> A(N, 0.0f);
	for (uint32_t k : order) {
		A[k] += area;
		if (rec[k] >= 0) A[rec[k]] += A[k];
	}
	// реки: клетки с водосбором больше порога; дно — сверху вниз по течению, не выше предыдущего
	std::vector<float> bed(N, NAN), wid(N, 0.0f);
	std::vector<int> up_cnt(N, 0);
	for (size_t k = 0; k < N; k++)
		if (A[k] >= p.a_river && rec[k] >= 0 && A[rec[k]] >= p.a_river) up_cnt[rec[k]]++;
	for (uint32_t k : order) {
		if (A[k] < p.a_river) continue;
		const float dd = p.d0 + p.kd * std::log(1.0f + A[k] / p.a_river);
		float b = g[k] - dd;
		if (!std::isnan(bed[k])) b = std::min(b, bed[k]);
		bed[k] = b;
		wid[k] = std::max(p.w_min, std::min(p.w_max, p.kw * std::sqrt(A[k])));
		const int r = rec[k];
		if (r >= 0 && A[r] >= p.a_river) bed[r] = std::isnan(bed[r]) ? b - 1e-3f : std::min(bed[r], b - 1e-3f);
	}
	// осевые линии: от истоков (нет притоков-рек) вниз до края или до уже пройденной клетки (слияние)
	std::vector<char> done(N, 0);
	for (uint32_t k0 : order) {
		if (A[k0] < p.a_river || up_cnt[k0] != 0 || done[k0]) continue;
		std::vector<float> pts;
		int k = (int)k0;
		while (k >= 0 && A[k] >= p.a_river) {
			pts.insert(pts.end(), { (float)(k % W), (float)(k / W), bed[k], wid[k], A[k] });
			if (done[k]) break;       // слияние: точка притока на главной реке — и стоп
			done[k] = 1;
			k = rec[k];
		}
		if (pts.size() >= 10) {
			lines.push_back((float)(pts.size() / 5));
			lines.insert(lines.end(), pts.begin(), pts.end());
		}
	}
	// русло: ближайшая клетка реки (многоисточниковая волна, расстояние в м) → дно / откос
	std::vector<float> dist(N, 1e30f);
	std::vector<int> near(N, -1);
	typedef std::pair<float, int> PI;
	std::priority_queue<PI, std::vector<PI>, std::greater<PI>> pq;
	for (size_t k = 0; k < N; k++)
		if (!std::isnan(bed[k])) { dist[k] = 0; near[k] = (int)k; pq.push({ 0.0f, (int)k }); }
	while (!pq.empty()) {
		const PI t = pq.top();
		pq.pop();
		if (t.first > dist[t.second]) continue;
		const int n0 = near[t.second];
		const float lim = wid[n0] * 0.5f * (1.0f + p.bank) + cell;
		const int i = t.second % W, j = t.second / W;
		for (int q = 0; q < 8; q++) {
			const int ii = i + FDI[q], jj = j + FDJ[q];
			if (ii < 0 || jj < 0 || ii >= W || jj >= H) continue;
			const int q2 = jj * W + ii;
			const float dx = (ii - n0 % W) * cell, dz = (jj - n0 / W) * cell;
			const float d = std::sqrt(dx * dx + dz * dz);
			if (d < dist[q2] && d <= lim) { dist[q2] = d; near[q2] = n0; pq.push({ d, q2 }); }
		}
	}
	for (size_t k = 0; k < N; k++) {
		if (near[k] < 0 || std::isnan(h[k])) continue;
		const int n0 = near[k];
		const float hw = wid[n0] * 0.5f;
		const float t = dist[k] / std::max(0.1f, hw);
		float target;
		if (t <= p.flat) target = bed[n0];
		else {
			const float u = std::min(1.0f, (t - p.flat) / std::max(0.05f, 1.0f + p.bank - p.flat));
			const float s = u * u * (3 - 2 * u);
			target = bed[n0] + (h[k] - bed[n0]) * s;
		}
		h[k] = std::min(h[k], target);
	}
}


void river_path(float *h, int W, int H, const float *pts, int n, float cell, float half_bed, float bank_slope, float reach) {
	if (n < 2 || W < 1 || H < 1 || cell <= 0) return;
	// 24.11 (0.57): гладкий поперечный профиль. Было: дно + прямой откос (dist − half_bed) · bank_slope и жёсткий
	// минимум с рельефом — два излома (у края дна и у бровки), пользователь: «срезы слишком резкие». Теперь, как в
	// river_carve: в клетке — ближайшая точка оси (расстояние d, дно там b); высота = b + (h − b) · smoothstep(t),
	// t = (d − half_bed) / ширина откоса: у дна и у бровки наклон нулевой, изломов нет (smoothstep 3t² − 2t³ — Perlin).
	// Ширина откоса — не уже номинальной (глубина врезки / bank_slope по рельефу клетки: каньон шире), не дальше reach.
	// Наибольший уклон smoothstep — 1,5 среднего.
	const float rc = reach / cell;
	const float inf = std::numeric_limits<float>::infinity();
	std::vector<float> bd((size_t)W * H, inf), bb_((size_t)W * H, 0.0f);
	for (int s = 0; s + 1 < n; s++) {
		const float ax = pts[s * 3], az = pts[s * 3 + 1], ab = pts[s * 3 + 2];
		const float bx = pts[s * 3 + 3], bz = pts[s * 3 + 4], bb = pts[s * 3 + 5];
		const int i0 = std::max(0, (int)std::floor(std::min(ax, bx) - rc)), i1 = std::min(W - 1, (int)std::ceil(std::max(ax, bx) + rc));
		const int j0 = std::max(0, (int)std::floor(std::min(az, bz) - rc)), j1 = std::min(H - 1, (int)std::ceil(std::max(az, bz) + rc));
		if (i0 > i1 || j0 > j1) continue;
		const float dx = bx - ax, dz = bz - az, l2 = dx * dx + dz * dz;
		for (int j = j0; j <= j1; j++) {
			for (int i = i0; i <= i1; i++) {
				float t = l2 > 1e-12f ? ((i - ax) * dx + (j - az) * dz) / l2 : 0.0f;
				t = std::clamp(t, 0.0f, 1.0f);
				const float px = ax + dx * t - i, pz = az + dz * t - j;
				const float d2 = px * px + pz * pz;
				const size_t k = (size_t)j * W + i;
				if (d2 < bd[k]) {
					bd[k] = d2;
					bb_[k] = ab + (bb - ab) * t;
				}
			}
		}
	}
	const float w0 = std::max(cell, cell * 2.0f);       // запас от деления на ноль
	const float slope = std::max(bank_slope, 1e-3f);
	const float wmax = std::max(w0, reach - half_bed);
	for (size_t k = 0; k < bd.size(); k++) {
		if (bd[k] == inf || std::isnan(h[k])) continue;
		const float d = std::sqrt(bd[k]) * cell;
		if (d > reach) continue;
		const float cut = h[k] - bb_[k];
		if (cut <= 0.0f) continue;                       // рельеф уже ниже дна — не насыпаем
		const float w = std::clamp(cut / slope, w0, wmax);
		const float t = std::clamp((d - half_bed) / w, 0.0f, 1.0f);
		const float sm = t * t * (3.0f - 2.0f * t);
		h[k] = bb_[k] + cut * sm;
	}
}

} // namespace terra

