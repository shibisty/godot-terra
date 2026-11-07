#include "uplift.h"

#include <algorithm>
#include <cmath>
#include <queue>

namespace terra {

static const int UDI[8] = { 1, -1, 0, 0, 1, 1, -1, -1 };
static const int UDJ[8] = { 0, 0, 1, -1, 1, -1, 1, -1 };
static const float UDL[8] = { 1, 1, 1, 1, 1.41421356f, 1.41421356f, 1.41421356f, 1.41421356f };

static inline uint32_t uhash(uint32_t x) {
	x ^= x >> 16;
	x *= 0x7feb352dU;
	x ^= x >> 15;
	x *= 0x846ca68bU;
	x ^= x >> 16;
	return x;
}

static inline float urand(uint32_t a, uint32_t b, uint32_t c) {
	return (uhash(a * 0x9E3779B1u ^ uhash(b * 0x85EBCA77u ^ uhash(c + 0x27d4eb2fu))) >> 8) * (1.0f / 16777216.0f);
}

// значение шума в клетке (i, j), масштаб s клеток (гладко, билинейно по узлам)
static float vnoise(int i, int j, float s, uint32_t seed) {
	const float x = i / s, y = j / s;
	const int x0 = (int)std::floor(x), y0 = (int)std::floor(y);
	float fx = x - x0, fy = y - y0;
	fx = fx * fx * (3 - 2 * fx);
	fy = fy * fy * (3 - 2 * fy);
	const float a = urand(x0, y0, seed), b = urand(x0 + 1, y0, seed), c = urand(x0, y0 + 1, seed),
				d = urand(x0 + 1, y0 + 1, seed);
	return (a + (b - a) * fx) * (1 - fy) + (c + (d - c) * fx) * fy - 0.5f;
}

void Uplift::setup(const float *heights, int w, int hh, const UpliftParams &prm, const float *k_map) {
	W = w;
	H = hh;
	p = prm;
	done = 0;
	const size_t N = (size_t)W * H;
	h0m.assign(heights, heights + N);
	fixed.assign(N, 0);
	double lo = 1e30, hi = -1e30;
	for (size_t q = 0; q < N; q++) {
		const float v = h0m[q];
		if (v != v) {
			fixed[q] = 1;
			continue;
		}
		lo = std::min(lo, (double)v);
		hi = std::max(hi, (double)v);
		if (v <= p.sea_level) {
			fixed[q] = 1;
		}
	}
	for (int i = 0; i < W; i++) {
		fixed[i] = fixed[(size_t)(H - 1) * W + i] = 1;
	}
	for (int j = 0; j < H; j++) {
		fixed[(size_t)j * W] = fixed[(size_t)j * W + W - 1] = 1;
	}
	if (lo > hi) {
		lo = hi = 0;
	}
	base = std::max(lo, (double)p.sea_level);
	R0 = std::max(1e-3, hi - base);
	// форма поднятия: огибающая (сам рельеф) ^ gamma × складки спектра
	std::shared_ptr<const SpectralField> sf;
	if (p.has_spectral && p.fold > 0.0f) {
		sf = spectral_cached(p.spectral);
	}
	u.assign(N, 0.0f);
	k.assign(N, 1.0f);
	h.assign(N, 0.0f);
	for (int j = 0; j < H; j++) {
		for (int i = 0; i < W; i++) {
			const size_t q = (size_t)j * W + i;
			const float v = h0m[q];
			const double rel = v == v ? std::clamp((v - base) / R0, 0.0, 1.0) : 0.0;
			if (k_map) {
				k[q] = std::max(0.01f, k_map[q]);
			}
			if (fixed[q]) {
				continue;
			}
			double s = std::pow(rel, (double)std::max(0.1f, p.gamma));
			if (sf) {
				const double fs = sf->sample(p.origin_x + i * p.cell, p.origin_z + j * p.cell);
				s *= 1.0 - p.fold + p.fold * fs;
			}
			u[q] = (float)s;
		}
	}
	// время отклика по исходному стоку → масштаб единиц и шаг по времени
	for (size_t q = 0; q < N; q++) {
		h[q] = h0m[q] == h0m[q] ? h0m[q] : (float)base;
	}
	route();
	accumulate();
	std::vector<double> tau(N, 0.0);
	T = 1e-6;
	for (int q : stack) {
		const int r = rcv[q];
		if (r == q) {
			continue;
		}
		tau[q] = tau[r] + dist[q] / (k[q] * std::pow((double)a[q], (double)p.m));
		T = std::max(T, tau[q]);
	}
	for (int j = 0; j < H; j++) {
		for (int i = 0; i < W; i++) {
			const size_t q = (size_t)j * W + i;
			const float v = h0m[q];
			double hv = (v == v ? (v - base) / R0 : 0.0) * T;
			if (!fixed[q] && p.rough > 0.0f) {
				// шероховатость: 4 октавы (6–48 клеток), сильнее там, где поднимает — шаг долин неровный
				const float nz = vnoise(i, j, 48.0f, p.seed + 9) + 0.7f * vnoise(i, j, 24.0f, p.seed) +
						0.4f * vnoise(i, j, 12.0f, p.seed + 1) + 0.2f * vnoise(i, j, 6.0f, p.seed + 2);
				hv += p.rough * T * nz * (0.05 + 0.95 * u[q]);
			}
			h[q] = (float)hv;
		}
	}
	s_units = R0 * std::max(0.01f, p.height_k) / T;
	tan_u = (float)(std::tan(p.talus_deg * 3.14159265358979323846 / 180.0) * p.cell / s_units);
	dt = std::max(1e-6, (double)p.maturity * 2.0 * T / std::max(1, p.iters));
}

// приёмники и стек: рельеф без ям (priority-flood + ε) — порядок выхода из очереди, приёмник — самый крутой спуск
void Uplift::route() {
	const size_t N = (size_t)W * H;
	std::vector<double> hf(N);
	for (size_t q = 0; q < N; q++) {
		hf[q] = h[q];
	}
	typedef std::pair<double, int> PI;
	std::priority_queue<PI, std::vector<PI>, std::greater<PI>> pq;
	std::vector<uint8_t> seen(N, 0);
	stack.clear();
	stack.reserve(N);
	for (size_t q = 0; q < N; q++) {
		if (fixed[q]) {
			seen[q] = 1;
			pq.push({ hf[q], (int)q });
		}
	}
	const double eps = 1e-7 * std::max(1.0, T);
	while (!pq.empty()) {
		const PI t = pq.top();
		pq.pop();
		stack.push_back(t.second);
		const int i = t.second % W, j = t.second / W;
		for (int d = 0; d < 8; d++) {
			const int ii = i + UDI[d], jj = j + UDJ[d];
			if (ii < 0 || jj < 0 || ii >= W || jj >= H) {
				continue;
			}
			const int q = jj * W + ii;
			if (seen[q]) {
				continue;
			}
			seen[q] = 1;
			if (hf[q] <= t.first + eps * UDL[d]) {
				// озеро: заполнить (ε с разбросом — на ровном пути не прямые лучи)
				hf[q] = t.first + eps * UDL[d] * (1.0 + 4.0 * urand((uint32_t)q, (uint32_t)done, p.seed + 7));
			}
			pq.push({ hf[q], q });
		}
	}
	rcv.assign(N, 0);
	dist.assign(N, 1.0f);
	for (size_t q = 0; q < N; q++) {
		rcv[q] = (int)q;
		if (fixed[q]) {
			continue;
		}
		const int i = (int)(q % W), j = (int)(q / W);
		double best = 0.0, sum = 0.0;
		double sl[8];
		for (int d = 0; d < 8; d++) {
			sl[d] = 0.0;
			const int ii = i + UDI[d], jj = j + UDJ[d];
			if (ii < 0 || jj < 0 || ii >= W || jj >= H) {
				continue;
			}
			const int r = jj * W + ii;
			const double s = (hf[q] - hf[r]) / UDL[d];
			if (s > 0.0) {
				sl[d] = s;
				sum += s;
			}
			if (s > best) {
				best = s;
				rcv[q] = r;
				dist[q] = UDL[d];
			}
		}
		if (p.wander > 0.0f && sum > 0.0) {
			// случайный приёмник ∝ уклону (смесь с самым крутым по wander)
			const double pick = urand((uint32_t)q, (uint32_t)done + 1u, p.seed + 3) * sum;
			if (urand((uint32_t)q, (uint32_t)done + 1u, p.seed + 5) < p.wander) {
				double acc = 0.0;
				for (int d = 0; d < 8; d++) {
					if (sl[d] <= 0.0) {
						continue;
					}
					acc += sl[d];
					if (pick <= acc) {
						rcv[q] = (j + UDJ[d]) * W + (i + UDI[d]);
						dist[q] = UDL[d];
						break;
					}
				}
			}
		}
	}
	// ямы заполнены: озёра стекают (как наносами), иначе плоские «зеркала» с прямыми руслами
	for (size_t q = 0; q < N; q++) {
		if (!fixed[q] && hf[q] > h[q]) {
			h[q] = (float)hf[q];
		}
	}
}

void Uplift::accumulate() {
	const size_t N = (size_t)W * H;
	a.assign(N, 1.0f);
	for (size_t s = N; s-- > 0;) {
		const int q = stack[s];
		const int r = rcv[q];
		if (r != q) {
			a[r] += a[q];
		}
	}
}

// порода на нынешней высоте (sc — метров на единицу): K, предел уклона, твёрдость по клеткам
void Uplift::rock(double sc) {
	const size_t N = (size_t)W * H;
	kq.resize(N);
	tq.resize(N);
	hq.resize(N);
	const float tan0 = (float)(std::tan(p.talus_deg * 3.14159265358979323846 / 180.0) * p.cell / sc);
	if (!p.strata.on()) {
		for (size_t q = 0; q < N; q++) {
			kq[q] = k[q];
			tq[q] = tan0;
			hq[q] = 1.0f;
		}
		return;
	}
	for (int j = 0; j < H; j++) {
		for (int i = 0; i < W; i++) {
			const size_t q = (size_t)j * W + i;
			float hard, tal;
			p.strata.sample(p.origin_x + i * p.cell, p.origin_z + j * p.cell, base + h[q] * sc, hard, tal);
			kq[q] = k[q] / hard;
			tq[q] = (float)(std::tan(tal * 3.14159265358979323846 / 180.0) * p.cell / sc);
			hq[q] = hard;
		}
	}
	// обрыв держит только пласт с опорой: откос клетки — не круче самого крутого у соседей (одиночный столбик
	// твёрдой породы среди мягкой — не игла, а осыпается)
	std::vector<float> t2 = tq;
	for (int j = 0; j < H; j++) {
		for (int i = 0; i < W; i++) {
			float mxn = 0.0f;
			for (int d = 0; d < 8; d++) {
				const int ii = i + UDI[d], jj = j + UDJ[d];
				if (ii < 0 || jj < 0 || ii >= W || jj >= H) {
					continue;
				}
				mxn = std::max(mxn, t2[(size_t)jj * W + ii]);
			}
			const size_t q = (size_t)j * W + i;
			tq[q] = std::min(t2[q], mxn);
		}
	}
}

void Uplift::run(int steps) {
	const size_t N = (size_t)W * H;
	if (N == 0) {
		return;
	}
	// диффузия: длина за всё время установления ≈ 5·smooth·√2 клеток (не зависит от T)
	const double kd = (double)p.smooth * p.smooth * 25.0 / std::max(1e-6, T);
	const double al = kd * dt;
	std::vector<float> tmp;
	if (done >= p.iters && out_m.empty()) {
		finalize();
	}
	for (int st = 0; st < steps && done < p.iters; st++, done++) {
		route();
		accumulate();
		// порода на нынешней высоте — масштаб выхода по пику прошлого шага
		float mxc_used = mx_ref;
		if (mxc_used <= 0.0f) {
			mxc_used = 1e-6f;
			for (size_t q = 0; q < N; q++) {
				if (!fixed[q]) {
					mxc_used = std::max(mxc_used, h[q]);
				}
			}
		}
		rock(R0 * std::max(0.01f, p.height_k) / mxc_used);
		// поднятие + неявное врезание по стеку (приёмник уже посчитан)
		for (int q : stack) {
			if (fixed[q]) {
				continue;
			}
			const int r = rcv[q];
			const double hi = h[q] + u[q] * p.uplift * dt;
			if (r == q) {
				h[q] = (float)hi;
				continue;
			}
			const double F = kq[q] * dt * std::pow((double)a[q], (double)p.m) / dist[q];
			h[q] = hi > h[r] ? (float)((hi + F * h[r]) / (1.0 + F)) : (float)hi;
		}
		// склоны: неявная диффузия (Якоби)
		if (al > 0.0) {
			const std::vector<float> h_old = h;
			for (int it = 0; it < 6; it++) {
				tmp = h;
				for (int j = 1; j < H - 1; j++) {
					for (int i = 1; i < W - 1; i++) {
						const size_t q = (size_t)j * W + i;
						if (fixed[q]) {
							continue;
						}
						const float s4 = tmp[q - 1] + tmp[q + 1] + tmp[q - W] + tmp[q + W];
						const double aq = al / hq[q];   // твёрдая порода ползёт медленнее
						h[q] = (float)((h_old[q] + aq * s4) / (1.0 + 4.0 * aq));
					}
				}
			}
		}
		// предел уклона — в единицах по нынешнему масштабу выхода (пик → R0·height_k)
		float mxu = 1e-6f;
		for (size_t q = 0; q < N; q++) {
			if (!fixed[q]) {
				mxu = std::max(mxu, h[q]);
			}
		}
		mx_ref = mxu;
		tan_u = (float)(std::tan(p.talus_deg * 3.14159265358979323846 / 180.0) * p.cell * mxu /
				(R0 * std::max(0.01f, p.height_k)));
		// ко всем 8 соседям, по нынешней высоте снизу вверх (за один проход — точно); диффузия следующих шагов
		// скругляет грани
		order.resize(N);
		for (size_t q = 0; q < N; q++) {
			order[q] = (int)q;
		}
		std::sort(order.begin(), order.end(), [&](int x, int y) { return h[x] < h[y] || (h[x] == h[y] && x < y); });
		for (int q : order) {
			if (fixed[q]) {
				continue;
			}
			const int i = q % W, j = q / W;
			float lim = h[q];
			for (int d = 0; d < 8; d++) {
				const int ii = i + UDI[d], jj = j + UDJ[d];
				if (ii < 0 || jj < 0 || ii >= W || jj >= H) {
					continue;
				}
				lim = std::min(lim, h[(size_t)jj * W + ii] + tq[q] * mxu / std::max(1e-6f, mxc_used) * UDL[d]);
			}
			h[q] = lim;
		}
	}
	if (done >= p.iters) {
		finalize();
	}
}

// в метры: наибольший подъём = исходный × height_k (предел уклона — в шагах, к приёмнику, в масштабе выхода;
// жёсткий предел ко всем 8 соседям давал пирамиды из плоских граней), затем заполнение ям (priority-flood + ε)
void Uplift::finalize() {
	const size_t N = (size_t)W * H;
	// масштаб — по пику до предела уклона последнего шага (с ним же считался предел): склоны не круче откоса,
	// а пик ниже цели, если откос не даёт такой высоты
	float mx = mx_ref;
	if (mx <= 0.0f) {
		mx = 1e-6f;
		for (size_t q = 0; q < N; q++) {
			if (!fixed[q]) {
				mx = std::max(mx, h[q]);
			}
		}
	}
	const double sc = R0 * std::max(0.01f, p.height_k) / mx;
	out_m.resize(N);
	for (size_t q = 0; q < N; q++) {
		out_m[q] = fixed[q] ? h0m[q] : (float)(base + std::max(0.0f, h[q]) * sc);
	}
	// ямы — заполнить (от края и моря внутрь)
	typedef std::pair<float, int> PF;
	std::priority_queue<PF, std::vector<PF>, std::greater<PF>> pq;
	std::vector<uint8_t> seen(N, 0);
	for (size_t q = 0; q < N; q++) {
		if (fixed[q]) {
			seen[q] = 1;
			if (out_m[q] == out_m[q]) {
				pq.push({ out_m[q], (int)q });
			}
		}
	}
	while (!pq.empty()) {
		const PF t = pq.top();
		pq.pop();
		const int i = t.second % W, j = t.second / W;
		for (int d = 0; d < 8; d++) {
			const int ii = i + UDI[d], jj = j + UDJ[d];
			if (ii < 0 || jj < 0 || ii >= W || jj >= H) {
				continue;
			}
			const int q = jj * W + ii;
			if (seen[q]) {
				continue;
			}
			seen[q] = 1;
			const float e = t.first + 1e-3f * UDL[d];
			if (out_m[q] < e) {
				out_m[q] = e;
			}
			pq.push({ out_m[q], q });
		}
	}
}

void Uplift::heights(float *out) const {
	const size_t N = (size_t)W * H;
	if (out_m.size() == N) {
		std::copy(out_m.begin(), out_m.end(), out);
		return;
	}
	std::copy(h0m.begin(), h0m.end(), out);
}

void Uplift::layers(float *out) const {
	const size_t N = (size_t)W * H;
	for (size_t q = 0; q < N; q++) {
		float hard, tal;
		const float y = q < out_m.size() ? out_m[q] : h0m[q];
		out[q] = (p.strata.on() && y == y) ?
				(float)p.strata.sample(p.origin_x + (q % W) * p.cell, p.origin_z + (q / W) * p.cell, y, hard, tal) :
				-1.0f;
	}
}

void Uplift::area(float *out) const {
	const size_t N = (size_t)W * H;
	for (size_t q = 0; q < N; q++) {
		out[q] = q < a.size() ? std::log1p(a[q]) : 0.0f;
	}
}

} // namespace terra
