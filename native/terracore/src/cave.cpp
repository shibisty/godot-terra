#include "cave.h"

#include <algorithm>
#include <cmath>
#include <queue>
#include <set>
#include <unordered_map>

namespace terra {

namespace {

constexpr double kPi = 3.14159265358979323846;

inline uint32_t ch(uint32_t x) {
	x ^= x >> 16;
	x *= 0x7feb352dU;
	x ^= x >> 15;
	x *= 0x846ca68bU;
	x ^= x >> 16;
	return x;
}

inline double cr(uint32_t a, uint32_t b, uint32_t c = 0) {
	return (ch(a * 0x9E3779B1u ^ ch(b + 0x85EBCA77u) ^ ch(c * 0xC2B2AE3Du + 0x27d4eb2fu)) >> 8) * (1.0 / 16777216.0);
}

struct Rng {
	uint32_t s, n = 0;
	explicit Rng(uint32_t seed) : s(seed) {}
	double next() { return cr(s, n++, 0x5bd1e995u); }
	double gauss() {
		const double u1 = std::max(1e-9, next()), u2 = next();
		return std::sqrt(-2.0 * std::log(u1)) * std::cos(2.0 * kPi * u2);
	}
};

struct Field {
	const float *h;
	int W, H;
	double cell, ox, oz;
	float at(double x, double z) const {
		double fx = std::clamp((x - ox) / cell, 0.0, (double)W - 1.001);
		double fz = std::clamp((z - oz) / cell, 0.0, (double)H - 1.001);
		const int x0 = (int)fx, z0 = (int)fz;
		const double ax = fx - x0, az = fz - z0;
		const float *r0 = h + (size_t)z0 * W, *r1 = r0 + W;
		return (float)((r0[x0] * (1 - ax) + r0[x0 + 1] * ax) * (1 - az) + (r1[x0] * (1 - ax) + r1[x0 + 1] * ax) * az);
	}
	bool inside(double x, double z, double m) const {
		return x >= ox + m && z >= oz + m && x <= ox + (W - 1) * cell - m && z <= oz + (H - 1) * cell - m;
	}
};

} // namespace

// ---------------- поверхностный карст ----------------

void karst_surface(const float *h, int W, int H, const KarstParams &p, float *out, std::vector<Doline> &dolines) {
	const size_t N = (size_t)W * H;
	std::copy(h, h + N, out);
	dolines.clear();
	const double cs = p.cell;
	const double area = (W - 1) * (H - 1) * cs * cs / 1.0e6;
	const int want = (int)std::lround(std::max(0.0f, p.density) * area);
	Rng rng(p.seed * 7919u + 3u);
	const float rmin = std::max(0.5f, p.r_min), rmax = std::max(rmin, p.r_max);
	int tries = want * 12 + 20;
	while ((int)dolines.size() < want && tries-- > 0) {
		const int i = 1 + (int)(rng.next() * (W - 2)), j = 1 + (int)(rng.next() * (H - 2));
		const size_t k = (size_t)j * W + i;
		if (h[k] != h[k]) {
			continue;
		}
		const float gx = (h[k + 1] - h[k - 1]) / (float)(2 * cs), gz = (h[k + W] - h[k - W]) / (float)(2 * cs);
		const float sl = std::sqrt(gx * gx + gz * gz);
		double w = std::exp(-sl / 0.15);
		if (p.weight) {
			w *= std::clamp(p.weight[k], 0.0f, 1.0f);
		}
		if (rng.next() > w) {
			continue;
		}
		const float r = rmin * std::pow(rmax / rmin, (float)std::pow(rng.next(), 2.2));
		const float x = (float)(p.origin_x + (i + rng.next() - 0.5) * cs), z = (float)(p.origin_z + (j + rng.next() - 0.5) * cs);
		dolines.push_back({ x, z, r, p.depth_k * r * (float)(0.7 + 0.6 * rng.next()) });
		if (rng.next() < p.uvala) {
			// увала: 2–3 воронки рядом, срастаются краями
			const int n = 2 + (int)(rng.next() * 2);
			double a = rng.next() * 2 * kPi;
			for (int q = 0; q < n; q++) {
				a += 1.2 + rng.next() * 1.5;
				const float rr = r * (float)(0.7 + 0.3 * rng.next());
				const float d = (r + rr) * (float)(0.45 + 0.2 * rng.next());
				dolines.push_back({ x + (float)std::cos(a) * d, z + (float)std::sin(a) * d, rr,
						p.depth_k * rr * (float)(0.7 + 0.6 * rng.next()) });
			}
		}
	}
	std::vector<float> dep(N, 0.0f);
	for (const Doline &d : dolines) {
		const int i0 = std::max(0, (int)std::floor((d.x - d.r - p.origin_x) / cs));
		const int i1 = std::min(W - 1, (int)std::ceil((d.x + d.r - p.origin_x) / cs));
		const int j0 = std::max(0, (int)std::floor((d.z - d.r - p.origin_z) / cs));
		const int j1 = std::min(H - 1, (int)std::ceil((d.z + d.r - p.origin_z) / cs));
		for (int j = j0; j <= j1; j++) {
			for (int i = i0; i <= i1; i++) {
				const double x = p.origin_x + i * cs - d.x, z = p.origin_z + j * cs - d.z;
				const double t = (x * x + z * z) / ((double)d.r * d.r);
				if (t >= 1.0) {
					continue;
				}
				const float v = d.depth * (float)std::pow(1.0 - t, 1.6);
				float &q = dep[(size_t)j * W + i];
				q = std::max(q, v);
			}
		}
	}
	for (size_t k = 0; k < N; k++) {
		if (out[k] == out[k]) {
			out[k] -= dep[k];
		}
	}
	// полье: плоское дно, крутые борта, вытянуто по трещинам
	if (p.polje_r > 0.0f) {
		const double ca = std::cos(p.polje_dir * kPi / 180.0), sa = std::sin(p.polje_dir * kPi / 180.0);
		const double ax = p.polje_r, az = p.polje_r * 0.45;
		double sum = 0.0;
		int cnt = 0;
		auto ell = [&](int i, int j) {
			const double x = p.origin_x + i * cs - p.polje_x, z = p.origin_z + j * cs - p.polje_z;
			const double u = x * ca + z * sa, v = -x * sa + z * ca;
			return std::sqrt((u / ax) * (u / ax) + (v / az) * (v / az));
		};
		for (int j = 0; j < H; j++) {
			for (int i = 0; i < W; i++) {
				const size_t k = (size_t)j * W + i;
				if (ell(i, j) < 1.0 && h[k] == h[k]) {
					sum += h[k];
					cnt++;
				}
			}
		}
		if (cnt > 0) {
			const double F = sum / cnt - p.polje_depth;
			for (int j = 0; j < H; j++) {
				for (int i = 0; i < W; i++) {
					const size_t k = (size_t)j * W + i;
					const double e = ell(i, j);
					if (e >= 1.2 || out[k] != out[k]) {
						continue;
					}
					double s = std::clamp((e - 0.8) / 0.4, 0.0, 1.0);
					s = s * s * (3 - 2 * s);
					const double tgt = F + (out[k] - F) * s;
					out[k] = (float)std::min((double)out[k], tgt);
				}
			}
		}
	}
}

// ---------------- пещера по графу трещин ----------------

namespace {

struct Emitter {
	CaveResult &out;
	float meander;
	uint32_t seed;
	int level = 0;
	void seg(const float a[3], const float b[3], float r, int kind, uint32_t key, bool count = true) {
		const float d[3] = { b[0] - a[0], b[1] - a[1], b[2] - a[2] };
		const float len = std::sqrt(d[0] * d[0] + d[1] * d[1] + d[2] * d[2]);
		if (len < 1e-3f) {
			return;
		}
		if (count) {
			out.length += len;
		}
		const float hl = std::sqrt(d[0] * d[0] + d[2] * d[2]);
		if (meander <= 0.0f || len < 3.0f * r) {
			out.segs.push_back({ { a[0], a[1], a[2] }, { b[0], b[1], b[2] }, r, kind });
			out.seg_level.push_back((uint8_t)level);
			return;
		}
		// вбок по горизонтали (у шахт — чуть-чуть)
		float px = 0.0f, pz = 0.0f;
		if (hl > 0.1f * len) {
			px = -d[2] / hl;
			pz = d[0] / hl;
		} else {
			px = 1.0f;
		}
		const float amp = meander * len * (hl > 0.1f * len ? 1.0f : 0.3f);
		float pts[4][3];
		for (int c = 0; c < 3; c++) {
			pts[0][c] = a[c];
			pts[3][c] = b[c];
		}
		for (int q = 1; q <= 2; q++) {
			const float t = q / 3.0f;
			const float o = amp * (float)(cr(key, seed, q) * 2.0 - 1.0);
			pts[q][0] = a[0] + d[0] * t + px * o;
			pts[q][1] = a[1] + d[1] * t + (float)(cr(key, seed, q + 7) - 0.5) * 0.1f * len;
			pts[q][2] = a[2] + d[2] * t + pz * o;
		}
		for (int q = 0; q < 3; q++) {
			out.segs.push_back({ { pts[q][0], pts[q][1], pts[q][2] }, { pts[q + 1][0], pts[q + 1][1], pts[q + 1][2] }, r, kind });
			out.seg_level.push_back((uint8_t)level);
		}
	}
};

} // namespace

void cave_network(const float *h, int W, int H, const CaveParams &p, CaveResult &out) {
	out = CaveResult();
	const Field F{ h, W, H, p.cell, p.origin_x, p.origin_z };
	const double cs = p.cell;
	const double Lx = (W - 1) * cs, Lz = (H - 1) * cs;
	const double cx = p.origin_x + Lx * 0.5, cz = p.origin_z + Lz * 0.5;
	const double mg = p.margin * std::min(Lx, Lz);
	// источник: самая низкая точка у края участка
	double sx = p.spring_x, sz = p.spring_z;
	if (!p.has_spring) {
		float best = 1e30f;
		const int band = std::max(2, (int)(std::min(W, H) * 0.12));
		const int edge = std::max(1, (int)(mg / cs));
		for (int j = edge; j < H - edge; j++) {
			for (int i = edge; i < W - edge; i++) {
				const bool b = i < edge + band || j < edge + band || i >= W - edge - band || j >= H - edge - band;
				const float v = h[(size_t)j * W + i];
				if (b && v == v && v < best) {
					best = v;
					sx = p.origin_x + i * cs;
					sz = p.origin_z + j * cs;
				}
			}
		}
	}
	const float hs = F.at(sx, sz);
	const float base = hs - 1.0f;
	out.base = base;
	out.spring[0] = (float)sx;
	out.spring[1] = hs;
	out.spring[2] = (float)sz;
	float hmax = -1e30f;
	for (size_t k = 0; k < (size_t)W * H; k++) {
		if (h[k] == h[k]) {
			hmax = std::max(hmax, h[k]);
		}
	}
	// решётка трещин
	const double a1 = p.joint_dir * kPi / 180.0, a2 = (p.joint_dir + p.joint_angle) * kPi / 180.0;
	const double ux = std::cos(a1), uz = std::sin(a1), vx = std::cos(a2), vz = std::sin(a2);
	const double det = ux * vz - uz * vx;
	if (std::fabs(det) < 0.05) {
		return;
	}
	const double js = std::max(2.0f, p.js), bed = std::max(1.0f, p.bed);
	double smin = 1e30, smax = -1e30, tmin = 1e30, tmax = -1e30;
	for (int c = 0; c < 4; c++) {
		const double x = (c & 1 ? Lx : 0.0) - Lx * 0.5, z = (c & 2 ? Lz : 0.0) - Lz * 0.5;
		const double s = (x * vz - z * vx) / det, t = (ux * z - uz * x) / det;
		smin = std::min(smin, s);
		smax = std::max(smax, s);
		tmin = std::min(tmin, t);
		tmax = std::max(tmax, t);
	}
	const int iu0 = (int)std::floor(smin / js) - 1, iu1 = (int)std::ceil(smax / js) + 1;
	const int iv0 = (int)std::floor(tmin / js) - 1, iv1 = (int)std::ceil(tmax / js) + 1;
	const int nu = iu1 - iu0 + 1, nv = iv1 - iv0 + 1;
	const double tdip = std::tan(p.dip * kPi / 180.0);
	const double ddx = std::cos(p.dip_dir * kPi / 180.0), ddz = std::sin(p.dip_dir * kPi / 180.0);
	const int l0 = -1;
	const int l1 = std::max(0, (int)std::ceil((hmax - base) / bed) + 1);
	const int nl = l1 - l0 + 1;
	if ((int64_t)nu * nv * nl > 4000000) {
		return;
	}
	const size_t NN = (size_t)nu * nv * nl;
	std::vector<float> nx(NN), ny(NN), nz(NN);
	std::vector<char> ok(NN, 0);
	auto id = [&](int iu, int iv, int l) -> int64_t {
		if (iu < iu0 || iu > iu1 || iv < iv0 || iv > iv1 || l < l0 || l > l1) {
			return -1;
		}
		return ((int64_t)(l - l0) * nv + (iv - iv0)) * nu + (iu - iu0);
	};
	const uint32_t sd = p.seed * 2654435761u;
	for (int l = l0; l <= l1; l++) {
		for (int iv = iv0; iv <= iv1; iv++) {
			for (int iu = iu0; iu <= iu1; iu++) {
				const int64_t k = id(iu, iv, l);
				const uint32_t hk = (uint32_t)(iu * 73856093) ^ (uint32_t)(iv * 19349663);
				const double s = (iu + (cr(hk, sd, 1) - 0.5) * 0.6) * js, t = (iv + (cr(hk, sd, 2) - 0.5) * 0.6) * js;
				const double x = cx + s * ux + t * vx, z = cz + s * uz + t * vz;
				const double y = base + l * bed - tdip * ((x - cx) * ddx + (z - cz) * ddz) +
						(cr(hk, sd, 3 + (uint32_t)(l + 8)) - 0.5) * 0.3 * bed;
				nx[k] = (float)x;
				ny[k] = (float)y;
				nz[k] = (float)z;
				if (!F.inside(x, z, mg)) {
					continue;
				}
				const float sf = F.at(x, z);
				if (sf != sf || y > sf - p.roof || y < sf - p.depth || y < base - 1.2 * bed) {
					continue;
				}
				ok[k] = 1;
			}
		}
	}
	auto edge_ap = [&](int64_t a, int64_t b) {
		const uint64_t lo = (uint64_t)std::min(a, b), hi = (uint64_t)std::max(a, b);
		Rng r((uint32_t)(lo * 2246822519u ^ hi * 3266489917u) ^ sd);
		return std::exp(0.6 * r.gauss());
	};
	float vz_lim = base + 0.5f * (float)bed;    // по ярусу
	float lev_lo = base - 1.2f * (float)bed;     // ниже — узлы не для этого яруса
	auto cost = [&](int64_t a, int64_t b) {
		const double dx = nx[b] - nx[a], dy = ny[b] - ny[a], dz = nz[b] - nz[a];
		const double len = std::sqrt(dx * dx + dy * dy + dz * dz);
		double f;
		if (ny[a] > vz_lim || ny[b] > vz_lim) {
			f = dy < -0.2 * bed ? 0.35 : (dy > 0.2 * bed ? 30.0 : 1.0);
		} else {
			f = std::fabs(dy) > 0.2 * bed ? 1.6 : 1.0;
		}
		return len * edge_ap(a, b) * f;
	};
	static const int NB[6][3] = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 } };
	auto coords = [&](int64_t k, int &iu, int &iv, int &l) {
		iu = (int)(k % nu) + iu0;
		iv = (int)((k / nu) % nv) + iv0;
		l = (int)(k / ((int64_t)nu * nv)) + l0;
	};
	// ярусы: L = 0 — действующий (уровень воды у нынешнего источника), выше — старые (долина была мельче на
	// level_drop за ярус): свой уровень воды, свой выход в борт долины выше, ходы шире (дольше росли); общие рёбра
	// (шахты от поноров) — один раз, от старшего яруса
	// входы
	std::vector<float> inl = p.inlets;
	if (inl.empty()) {
		Rng r(p.seed * 31u + 5u);
		int tries = p.auto_inlets * 40;
		while ((int)inl.size() / 3 < p.auto_inlets && tries-- > 0) {
			const double x = p.origin_x + mg + r.next() * (Lx - 2 * mg), z = p.origin_z + mg + r.next() * (Lz - 2 * mg);
			bool far = std::hypot(x - sx, z - sz) > 3 * js;
			for (size_t q = 0; q + 2 < inl.size() && far; q += 3) {
				far = std::hypot(x - inl[q], z - inl[q + 1]) > 2.5 * js;
			}
			if (far) {
				inl.push_back((float)x);
				inl.push_back((float)z);
				inl.push_back(1.0f);
			}
		}
	}
	Emitter em{ out, p.meander, p.seed };
	std::set<uint64_t> emitted;
	std::set<int64_t> shaft_done;
	const int nlev = std::max(1, p.levels);
	for (int L = nlev - 1; L >= 0; L--) {
		const float bL = base + L * p.level_drop;
		const float hsL = bL + 1.0f;
		const float rscale = 1.0f + 0.25f * L;
		vz_lim = bL + 0.5f * (float)bed;
		lev_lo = bL - 1.2f * (float)bed;
		auto okL = [&](int64_t k) { return ok[k] && ny[k] >= lev_lo; };
		out.bases.push_back(bL);
		// выход: узел у уровня воды, ближайший к источнику в плане
		int64_t outlet = -1;
		double bd = 1e30;
		for (int pass = 0; pass < 2 && outlet < 0; pass++) {
			for (size_t k = 0; k < NN; k++) {
				if (!okL(k) || (pass == 0 && std::fabs(ny[k] - bL) > bed)) {
					continue;
				}
				const double d = std::hypot(nx[k] - sx, nz[k] - sz);
				if (d < bd) {
					bd = d;
					outlet = (int64_t)k;
				}
			}
		}
		if (outlet < 0) {
			return;
		}
		// Дейкстра от выхода (по обратным рёбрам: вода a → b)
		std::vector<double> dist(NN, 1e300);
		std::vector<int64_t> nxt(NN, -1);
		using QE = std::pair<double, int64_t>;
		std::priority_queue<QE, std::vector<QE>, std::greater<QE>> pq;
		dist[outlet] = 0.0;
		pq.push({ 0.0, outlet });
		while (!pq.empty()) {
			const auto [d, b] = pq.top();
			pq.pop();
			if (d > dist[b]) {
				continue;
			}
			int iu, iv, l;
			coords(b, iu, iv, l);
			for (const auto &q : NB) {
				const int64_t a = id(iu + q[0], iv + q[1], l + q[2]);
				if (a < 0 || !okL(a)) {
					continue;
				}
				const double nd = d + cost(a, b);
				if (nd < dist[a]) {
					dist[a] = nd;
					nxt[a] = b;
					pq.push({ nd, a });
				}
			}
		}
		std::vector<double> flow(NN, 0.0);
		if (p.type == "maze" && L == 0) {
			// лабиринт — одна система: от узла у центра (у уровня воды) — путь к выходу
			int64_t mc = -1;
			double md = 1e30;
			for (size_t k = 0; k < NN; k++) {
				if (okL(k) && dist[k] < 1e299 && std::fabs(ny[k] - bL) <= bed) {
					const double d = std::hypot(nx[k] - cx, nz[k] - cz);
					if (d < md) {
						md = d;
						mc = (int64_t)k;
					}
				}
			}
			for (int64_t k = mc; k >= 0 && k != outlet; k = nxt[k]) {
				flow[k] += 0.5;
			}
		}
		std::vector<int64_t> heads;
		std::vector<float> head_pts;
		for (size_t q = 0; q + 2 < inl.size(); q += 3) {
			int64_t best = -1;
			double bs = 1e30;
			for (size_t k = 0; k < NN; k++) {
				if (!okL(k) || dist[k] >= 1e299) {
					continue;
				}
				const double dp = std::hypot(nx[k] - inl[q], nz[k] - inl[q + 1]);
				if (dp > 1.6 * js) {
					continue;
				}
				// выше — лучше (вода входит у поверхности), ближе — лучше
				const double sc = dp - 2.0 * ny[k];
				if (sc < bs) {
					bs = sc;
					best = (int64_t)k;
				}
			}
			if (best < 0) {
				continue;
			}
			heads.push_back(best);
			head_pts.push_back(inl[q]);
			head_pts.push_back(inl[q + 1]);
			const double w = std::max(0.05f, inl[q + 2]);
			for (int64_t k = best; k >= 0 && k != outlet; k = nxt[k]) {
				flow[k] += w;
			}
			if (L == 0) {
				out.inlets++;
			}
		}
		// ходы
		em.level = L;
		std::vector<int> deg(NN, 0);
		double qmax = 1e-9;
		for (size_t k = 0; k < NN; k++) {
			qmax = std::max(qmax, flow[k]);
		}
		std::vector<float> rad(NN, 0.0f);
		auto passage = [&](int64_t a, int64_t b, float r) {
			const uint64_t ek = (uint64_t)std::min(a, b) * 0x100000000ull + (uint64_t)std::max(a, b);
			if (!emitted.insert(ek).second) {
				deg[a]++;
				deg[b]++;
				return;        // ход старшего яруса уже есть
			}
			const float A[3] = { nx[a], ny[a], nz[a] }, B[3] = { nx[b], ny[b], nz[b] };
			const float dy = B[1] - A[1];
			const float hl = std::hypot(B[0] - A[0], B[2] - A[2]);
			const uint32_t key = (uint32_t)(std::min(a, b) * 2654435761u) ^ (uint32_t)std::max(a, b);
			if (std::fabs(dy) > hl) {
				em.seg(A, B, r, 2, key);
			} else if (A[1] > vz_lim && B[1] > vz_lim) {
				em.seg(A, B, r, 1, key);
				// каньон: узкая щель под трубой (замочная скважина)
				const float A2[3] = { A[0], A[1] - 0.9f * r, A[2] }, B2[3] = { B[0], B[1] - 0.9f * r, B[2] };
				em.seg(A2, B2, r * 0.5f, 1, key, false);
			} else {
				em.seg(A, B, r, 0, key);
			}
			deg[a]++;
			deg[b]++;
			rad[a] = std::max(rad[a], r);
			rad[b] = std::max(rad[b], r);
		};
		for (size_t k = 0; k < NN; k++) {
			if (flow[k] > 0.0 && nxt[k] >= 0) {
				const float r = (p.r_min + (p.r_max - p.r_min) * (float)std::sqrt(flow[k] / qmax)) * rscale;
				passage((int64_t)k, nxt[k], r);
			}
		}
		if (p.type == "maze" && L == 0) {
			// лабиринт: сетка ходов на плоскостях у уровня воды
			Rng r(p.seed * 131u + 17u);
			for (size_t k = 0; k < NN; k++) {
				if (!okL(k) || ny[k] > bL + 1.2f * (float)bed || ny[k] < bL - (float)bed ||
						std::hypot(nx[k] - cx, nz[k] - cz) > p.maze_r) {
					continue;
				}
				int iu, iv, l;
				coords((int64_t)k, iu, iv, l);
				for (int q = 0; q < 6; q += 2) {
					const int64_t b = id(iu + NB[q][0], iv + NB[q][1], l + NB[q][2]);
					if (b < 0 || !okL(b) || ny[b] > bL + 1.2f * (float)bed || ny[b] < bL - (float)bed ||
							std::hypot(nx[b] - cx, nz[b] - cz) > p.maze_r) {
						continue;
					}
					if (cr((uint32_t)k, (uint32_t)b, sd) > p.maze_keep) {
						continue;
					}
					passage((int64_t)k, b, p.r_min * (float)(1.0 + 0.5 * r.next()));
				}
			}
		}
		// входы — шахты к поверхности, выход — к источнику
		if (p.open_inlets) {
			for (size_t q = 0; q < heads.size(); q++) {
				const int64_t k = heads[q];
				if (shaft_done.count(k)) {
					continue;
				}
				shaft_done.insert(k);
				const float x = head_pts[q * 2], z = head_pts[q * 2 + 1];
				const float r = std::max(p.r_min * 1.2f, rad[k] * 0.8f);
				const float A[3] = { nx[k], ny[k], nz[k] }, B[3] = { x, F.at(x, z) + r, z };
				em.seg(A, B, r, 2, (uint32_t)k ^ 0xabcdu);
			}
		}
		if (p.open_spring) {
			// выход: от узла у уровня воды — к источнику почти горизонтально; устье — там, где склон долины опустился
			// до свода хода (пещера выходит в борт, а не дырой в дне)
			const float r = std::max(p.r_min * 1.5f, rad[outlet]);
			const float y = std::max(ny[outlet], hsL + 0.4f * r);
			float B[3] = { (float)sx, hsL + 0.4f * r, (float)sz };
			const double ddx = sx - nx[outlet], ddz = sz - nz[outlet];
			const double dl = std::hypot(ddx, ddz);
			for (double t = 0.0; t <= dl; t += cs * 0.5) {
				const double x = nx[outlet] + ddx * t / dl, z = nz[outlet] + ddz * t / dl;
				if (F.at(x, z) < y + 1.2f * r) {
					const double t2 = std::min(dl, t + 1.5 * r);
					B[0] = (float)(nx[outlet] + ddx * t2 / dl);
					B[2] = (float)(nz[outlet] + ddz * t2 / dl);
					B[1] = y;
					break;
				}
			}
			const float A[3] = { nx[outlet], ny[outlet], nz[outlet] };
			const float M[3] = { (float)(A[0] + (B[0] - A[0]) * 0.5), y, (float)(A[2] + (B[2] - A[2]) * 0.5) };
			em.seg(A, M, r, 3, 0x51u);
			em.seg(M, B, r, 3, 0x52u);
			if (L == 0) {
				out.spring[0] = B[0];
				out.spring[1] = B[1];
				out.spring[2] = B[2];
			}
			out.springs.push_back(B[0]);
			out.springs.push_back(B[1]);
			out.springs.push_back(B[2]);
		}
		// залы на развилках с большим потоком
		if (p.type != "maze") {
			for (size_t k = 0; k < NN; k++) {
				if (deg[k] >= 3 && flow[k] >= 0.25 * qmax && cr((uint32_t)k, sd, 99) < p.chambers) {
					const float r = rad[k] * (float)(2.0 + 1.5 * cr((uint32_t)k, sd, 98));
					// не выше кровли
					const float sf = F.at(nx[k], nz[k]);
					const float top = std::min(ny[k] + 0.3f * r, sf - p.roof * 0.6f - r);
					out.spheres.push_back({ { nx[k], std::max(ny[k], top), nz[k] }, r, 0 });
				}
			}
		}
	}
}

// ---------------- лавовая трубка ----------------

void lava_tube(const float *h, int W, int H, const TubeParams &p, CaveResult &out) {
	out = CaveResult();
	const size_t N = (size_t)W * H;
	const double cs = p.cell;
	const float r = std::max(0.5f, p.r);
	// сглаженный рельеф (линия падения потока лавы — по крупной форме)
	std::vector<float> s(h, h + N), t(N);
	const int R = std::max(2, (int)std::ceil(3.0 * r / cs));
	for (int pass = 0; pass < 2; pass++) {
		for (int j = 0; j < H; j++) {
			for (int i = 0; i < W; i++) {
				double a = 0.0;
				int c = 0;
				for (int q = -R; q <= R; q++) {
					const int ii = pass == 0 ? std::clamp(i + q, 0, W - 1) : i, jj = pass == 0 ? j : std::clamp(j + q, 0, H - 1);
					const float v = s[(size_t)jj * W + ii];
					if (v == v) {
						a += v;
						c++;
					}
				}
				t[(size_t)j * W + i] = c ? (float)(a / c) : NAN;
			}
		}
		s.swap(t);
	}
	const Field S{ s.data(), W, H, cs, p.origin_x, p.origin_z };
	const Field F{ h, W, H, cs, p.origin_x, p.origin_z };
	double x = p.x, z = p.z;
	const double step = std::max(cs, (double)r);
	double dx = 0.0, dz = 0.0;
	auto grad = [&](double gx0, double gz0, double &gx, double &gz) {
		const double e = std::max(cs, step);
		gx = (S.at(gx0 + e, gz0) - S.at(gx0 - e, gz0)) / (2 * e);
		gz = (S.at(gx0, gz0 + e) - S.at(gx0, gz0 - e)) / (2 * e);
	};
	{
		double gx, gz;
		grad(x, z, gx, gz);
		const double gl = std::hypot(gx, gz);
		if (gl > 1e-5) {
			dx = -gx / gl;
			dz = -gz / gl;
		} else {
			const double a = cr(p.seed, 1) * 2 * kPi;
			dx = std::cos(a);
			dz = std::sin(a);
		}
	}
	std::vector<float> pts;
	double L = 0.0;
	int uphill = 0;
	const double mg = 2.0 * step;
	while (L <= p.length && F.inside(x, z, mg)) {
		const float sf = F.at(x, z);
		if (sf != sf) {
			break;
		}
		pts.push_back((float)x);
		pts.push_back(sf - p.roof - r);
		pts.push_back((float)z);
		double gx, gz;
		grad(x, z, gx, gz);
		const double gl = std::hypot(gx, gz);
		double ex = dx, ez = dz;
		if (gl > 1e-5 && (-gx * dx - gz * dz) / gl > -0.3) {
			ex = -gx / gl;
			ez = -gz / gl;
		}
		// извилистость: плавный поворот по шуму вдоль пути
		const double u = L / (10.0 * r);
		const int iu = (int)std::floor(u);
		double f = u - iu;
		f = f * f * (3 - 2 * f);
		const double nz0 = cr(p.seed, (uint32_t)iu, 3), nz1 = cr(p.seed, (uint32_t)(iu + 1), 3);
		const double ang = p.sinuosity * 1.1 * ((nz0 + (nz1 - nz0) * f) * 2.0 - 1.0);
		const double rx = ex * std::cos(ang) - ez * std::sin(ang), rz = ex * std::sin(ang) + ez * std::cos(ang);
		dx = dx * 0.7 + rx * 0.3;
		dz = dz * 0.7 + rz * 0.3;
		const double dl = std::hypot(dx, dz);
		dx /= dl;
		dz /= dl;
		// в гору лава не идёт: несколько шагов подряд вверх — поток встал (озеро, конец трубки)
		if (S.at(x + dx * step, z + dz * step) > S.at(x, z) + 0.05 * step) {
			if (++uphill > 4) {
				break;
			}
		} else {
			uphill = 0;
		}
		x += dx * step;
		z += dz * step;
		L += step;
	}
	const int np = (int)pts.size() / 3;
	// овал: две трубы рядом (шире, чем выше), отрезки через точку
	for (int q = 0; q + 2 < np; q += 2) {
		const float *a = &pts[q * 3], *b = &pts[(q + 2) * 3];
		float px = -(b[2] - a[2]), pz = b[0] - a[0];
		const float pl = std::max(1e-4f, std::hypot(px, pz));
		px /= pl;
		pz /= pl;
		for (int side = -1; side <= 1; side += 2) {
			const float o = side * 0.38f * r;
			out.segs.push_back({ { a[0] + px * o, a[1], a[2] + pz * o }, { b[0] + px * o, b[1], b[2] + pz * o }, r * 0.72f, 4 });
		}
		out.length += std::sqrt((b[0] - a[0]) * (b[0] - a[0]) + (b[1] - a[1]) * (b[1] - a[1]) + (b[2] - a[2]) * (b[2] - a[2]));
	}
	// окна в своде
	const int ns = (int)std::lround(p.skylights * out.length / 1000.0);
	for (int q = 0; q < ns && np > 4; q++) {
		const int k = (int)(np * (0.1 + 0.85 * (q + cr(p.seed, (uint32_t)q, 9)) / std::max(1, ns)));
		const float *c = &pts[std::min(k, np - 1) * 3];
		const float sf = F.at(c[0], c[2]);
		const float rr = p.roof * 0.5f + 0.7f * r;
		out.spheres.push_back({ { c[0], sf - p.roof * 0.5f, c[2] }, rr, 1 });
	}
	if (np > 0) {
		out.spring[0] = pts[0];
		out.spring[1] = pts[1];
		out.spring[2] = pts[2];
	}
}

} // namespace terra
