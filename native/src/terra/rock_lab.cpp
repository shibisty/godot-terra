#include "rock_lab.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <thread>
#include <unordered_map>

namespace terra {
namespace {

struct V3 {
	float x, y, z;
	V3() : x(0), y(0), z(0) {}
	V3(float a, float b, float c) : x(a), y(b), z(c) {}
	V3 operator+(const V3 &o) const { return V3(x + o.x, y + o.y, z + o.z); }
	V3 operator-(const V3 &o) const { return V3(x - o.x, y - o.y, z - o.z); }
	V3 operator*(float k) const { return V3(x * k, y * k, z * k); }
};
inline float dot(const V3 &a, const V3 &b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
inline float len(const V3 &a) { return std::sqrt(dot(a, a)); }
inline V3 cross(const V3 &a, const V3 &b) { return V3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x); }
inline V3 norm(const V3 &a) {
	const float l = len(a);
	return l > 1e-12f ? a * (1.0f / l) : V3(0, 1, 0);
}
inline float clampf(float v, float a, float b) { return v < a ? a : (v > b ? b : v); }
inline float lerpf(float a, float b, float t) { return a + (b - a) * t; }
inline float smoothstepf(float a, float b, float v) {
	const float t = clampf((v - a) / (b - a), 0.0f, 1.0f);
	return t * t * (3.0f - 2.0f * t);
}

// целочисленные хеши — одинаковы на всех платформах
inline uint32_t hash3u(int x, int y, int z, uint32_t s) {
	uint32_t h = (uint32_t)x * 374761393u ^ (uint32_t)y * 668265263u ^ (uint32_t)z * 2147483647u ^ s * 1274126177u;
	h = (h ^ (h >> 13)) * 1274126177u;
	return h ^ (h >> 16);
}
inline float hf(int x, int y, int z, uint32_t s) { return (hash3u(x, y, z, s) >> 8) * (1.0f / 16777216.0f); }

struct Rng {
	uint32_t s;
	explicit Rng(uint32_t seed) : s(seed * 2654435761u + 12345u) {}
	float uni() {
		s += 0x9E3779B9u;
		uint32_t z = s;
		z = (z ^ (z >> 16)) * 0x85EBCA6Bu;
		z = (z ^ (z >> 13)) * 0xC2B2AE35u;
		z ^= z >> 16;
		return (z >> 8) * (1.0f / 16777216.0f);
	}
	float range(float a, float b) { return a + (b - a) * uni(); }
};

float vnoise(const V3 &p, uint32_t seed) {
	const float fx = std::floor(p.x), fy = std::floor(p.y), fz = std::floor(p.z);
	const int ix = (int)fx, iy = (int)fy, iz = (int)fz;
	float tx = p.x - fx, ty = p.y - fy, tz = p.z - fz;
	tx = tx * tx * (3 - 2 * tx);
	ty = ty * ty * (3 - 2 * ty);
	tz = tz * tz * (3 - 2 * tz);
	float r = 0;
	for (int dz = 0; dz < 2; dz++) {
		for (int dy = 0; dy < 2; dy++) {
			for (int dx = 0; dx < 2; dx++) {
				const float w = (dx ? tx : 1 - tx) * (dy ? ty : 1 - ty) * (dz ? tz : 1 - tz);
				r += w * hf(ix + dx, iy + dy, iz + dz, seed);
			}
		}
	}
	return r * 2.0f - 1.0f;
}

float fbm(V3 p, uint32_t seed, int oct, float gain, float *ridge_out) {
	float a = 1, s = 0, sr = 0, norm_a = 0;
	for (int o = 0; o < oct; o++) {
		const float n = vnoise(p, seed + (uint32_t)o * 7u);
		s += a * n;
		sr += a * (1.0f - 2.0f * std::fabs(n));
		norm_a += a;
		a *= gain;
		p = p * 2.0f;
	}
	if (ridge_out) *ridge_out = sr / std::max(norm_a, 1e-6f);
	return s;
}

inline float smax(float a, float b, float k) {
	if (k <= 1e-9f) return std::max(a, b);
	const float h = clampf(0.5f + 0.5f * (a - b) / k, 0.0f, 1.0f);
	return a * h + b * (1 - h) + k * h * (1 - h);
}
inline float smin(float a, float b, float k) { return -smax(-a, -b, k); }

template <class F>
void parallel_for(int n, F f) {
	const int hw = (int)std::max(1u, std::min(8u, std::thread::hardware_concurrency()));
	const int nt = std::min(hw, n);
	if (nt <= 1) {
		for (int i = 0; i < n; i++) f(i);
		return;
	}
	std::atomic<int> next(0);
	std::vector<std::thread> th;
	for (int t = 0; t < nt; t++) {
		th.emplace_back([&]() {
			for (;;) {
				const int i = next.fetch_add(1);
				if (i >= n) break;
				f(i);
			}
		});
	}
	for (auto &t : th) t.join();
}

std::atomic<uint32_t> g_field_gen(1);

struct Field {
	uint32_t gen = 0;
	const RockParams &P;
	float R;
	float ax[3];
	float amin;
	V3 noff, roff, zoff;
	V3 cutN[24];
	float cutO[24];
	int nc = 0;
	V3 flow;
	float pore_ref = 0.02f;
	Field(const RockParams &p) : P(p) {}

	void setup() {
		gen = g_field_gen.fetch_add(1);
		R = P.size;
		Rng r(P.seed);
		for (int i = 0; i < 3; i++) ax[i] = P.axes[i] * (1.0f + P.axes_var * r.range(-1.0f, 1.0f));
		amin = std::min(ax[0], std::min(ax[1], ax[2]));
		noff = V3(r.range(0, 50), r.range(0, 50), r.range(0, 50));
		roff = V3(r.range(0, 50), r.range(0, 50), r.range(0, 50));
		zoff = V3(r.range(0, 50), r.range(0, 50), r.range(0, 50));
		nc = std::min(P.cuts, 24);
		const V3 la = norm(V3(P.layer_axis[0], P.layer_axis[1], P.layer_axis[2]));
		for (int i = 0; i < nc; i++) {
			V3 n(r.range(-1, 1), r.range(-1, 1), r.range(-1, 1));
			n = norm(n);
			// слоистость: часть плоскостей — вдоль оси слоёв (± небольшой наклон)
			if (r.uni() < P.cut_flat) {
				const V3 t = norm(la + V3(r.range(-0.2f, 0.2f), r.range(-0.2f, 0.2f), r.range(-0.2f, 0.2f)));
				n = r.uni() < 0.5f ? t : t * -1.0f;
			}
			cutN[i] = n;
			cutO[i] = r.range(P.cut_min, P.cut_max) * (ax[0] + ax[1] + ax[2]) / 3.0f;
		}
		flow = norm(V3(r.range(-1, 1), r.range(-0.3f, 0.3f), r.range(-1, 1)));
		float pr = 0.0f;
		for (const RockPore &q : P.pores) pr = std::max(pr, q.cell * q.rmax);
		pore_ref = pr > 0 ? pr : 0.02f * R;
	}

	// только форма (м), без пор; fresh — близость к плоскости среза (0..1)
	float base(const V3 &p, float *fresh = nullptr) const {
		const V3 q = p * (1.0f / R);
		const float e = std::sqrt((q.x / ax[0]) * (q.x / ax[0]) + (q.y / ax[1]) * (q.y / ax[1]) + (q.z / ax[2]) * (q.z / ax[2]));
		float d = (e - 1.0f) * amin * 0.9f;
		if (P.disp > 0) {
			float rg = 0;
			const float n = fbm(q * P.disp_scale + noff, P.seed, P.disp_oct, P.disp_gain, &rg);
			const float nn = lerpf(n * 0.9f, rg * 0.9f, P.ridged);
			d += P.disp * nn;
		}
		if (P.rough_amp > 0) {
			d += P.rough_amp * (vnoise(q * P.rough_scale + roff, P.seed + 91u) + 0.5f * vnoise(q * (P.rough_scale * 2.3f) + roff, P.seed + 92u)) * 0.67f;
		}
		float fr = 0;
		const float kk = P.cut_k;
		for (int i = 0; i < nc; i++) {
			const float pd = dot(q, cutN[i]) - cutO[i];
			d = smax(d, pd, kk);
			if (fresh) fr = std::max(fr, 1.0f - clampf(std::fabs(pd) / std::max(0.04f, kk * 2.0f), 0.0f, 1.0f));
		}
		if (fresh) *fresh = fr;
		return d * R;
	}

	// расстояние до ближайшей поры данного размера (< 0 — внутри поры), м
	float pore_dist(const V3 &p0, const RockPore &pp, const V3 &q0) const {
		V3 p = p0;
		if (P.pore_stretch > 1.0001f) {
			const float a = dot(p, flow);
			p = p - flow * (a * (1.0f - 1.0f / P.pore_stretch));
		}
		const float inv = 1.0f / pp.cell;
		const float qx = p.x * inv, qy = p.y * inv, qz = p.z * inv;
		const int ix = (int)std::floor(qx), iy = (int)std::floor(qy), iz = (int)std::floor(qz);
		float best = 1e9f;
		for (int dz = -1; dz <= 1; dz++) {
			for (int dy = -1; dy <= 1; dy++) {
				for (int dx = -1; dx <= 1; dx++) {
					const int cx = ix + dx, cy = iy + dy, cz = iz + dz;
					float dens = pp.dens;
					if (P.pore_zone > 0) {
						const V3 cc((cx + 0.5f) * pp.cell, (cy + 0.5f) * pp.cell, (cz + 0.5f) * pp.cell);
						const float z = 0.5f + 0.5f * vnoise(cc * (P.pore_zone_scale / R) + zoff, P.seed + 5u);
						dens *= 1.0f - P.pore_zone + P.pore_zone * clampf(2.0f * z, 0.0f, 1.6f);
					}
					if (hf(cx, cy, cz, pp.seed + 11u) >= dens) continue;
					const float jx = hf(cx, cy, cz, pp.seed + 1u), jy = hf(cx, cy, cz, pp.seed + 2u), jz = hf(cx, cy, cz, pp.seed + 3u);
					const float u = hf(cx, cy, cz, pp.seed + 5u);
					const float r = pp.rmin + (pp.rmax - pp.rmin) * u * u;
					const float ex = qx - (cx + 0.15f + 0.7f * jx), ey = qy - (cy + 0.15f + 0.7f * jy), ez = qz - (cz + 0.15f + 0.7f * jz);
					const float d = (std::sqrt(ex * ex + ey * ey + ez * ez) - r) * pp.cell;
					best = std::min(best, d);
				}
			}
		}
		(void)q0;
		return best;
	}

	float knob_dist(const V3 &p, float d_in) const {
		float d = d_in;
		// два уровня: крупные комки, на них — мельче (цветная капуста); форма комка неровная (шум по радиусу)
		float cell = P.knob_cell;
		float kk = P.knob_k;
		for (int lv = 0; lv < std::max(1, P.knob_levels); lv++, cell *= 0.42f, kk *= 0.5f) {
			const float inv = 1.0f / cell;
			const int ix = (int)std::floor(p.x * inv), iy = (int)std::floor(p.y * inv), iz = (int)std::floor(p.z * inv);
			const uint32_t sl = P.seed + 211u + (uint32_t)lv * 1000u;
			for (int dz = -1; dz <= 1; dz++) {
				for (int dy = -1; dy <= 1; dy++) {
					for (int dx = -1; dx <= 1; dx++) {
						const int cx = ix + dx, cy = iy + dy, cz = iz + dz;
						if (hf(cx, cy, cz, sl) >= P.knob_dens) continue;
						const float u = hf(cx, cy, cz, sl + 4u);
						const float r = (P.knob_rmin + (P.knob_rmax - P.knob_rmin) * u) * cell;
						const V3 c((cx + 0.15f + 0.7f * hf(cx, cy, cz, sl - 10u)) * cell, (cy + 0.15f + 0.7f * hf(cx, cy, cz, sl - 9u)) * cell,
								(cz + 0.15f + 0.7f * hf(cx, cy, cz, sl - 8u)) * cell);
						const V3 e = p - c;
						const float dc = len(e);
						if (dc > r * 1.4f + 3.0f * kk + std::fabs(d_in)) continue;
						// комок сидит у поверхности: центр не дальше его радиуса от формы (значение — в кэше потока)
						thread_local std::unordered_map<uint64_t, float> kc;
						thread_local uint32_t kc_gen = 0;
						if (kc_gen != gen) {
							kc.clear();
							kc_gen = gen;
						}
						const uint64_t key = ((uint64_t)lv << 62) | ((uint64_t)(cx + 524288) & 0xFFFFF) << 40 | ((uint64_t)(cy + 524288) & 0xFFFFF) << 20 | ((uint64_t)(cz + 524288) & 0xFFFFF);
						auto it = kc.find(key);
						float bc;
						if (it == kc.end()) {
							bc = base(c);
							kc.emplace(key, bc);
						} else {
							bc = it->second;
						}
						if (std::fabs(bc) > r * 0.9f) continue;
						const float wob = P.knob_wobble * r * vnoise(e * (3.0f / r) + V3((float)cx, (float)cy, (float)cz), sl + 77u);
						d = smin(d, dc - r + wob, kk);
					}
				}
			}
		}
		return d;
	}

	float full(const V3 &p, float d_base, const std::vector<char> &pore_on) const {
		float d = d_base;
		if (P.knob_cell > 0) d = knob_dist(p, d);
		for (size_t i = 0; i < P.pores.size(); i++) {
			if (!pore_on[i]) continue;
			const RockPore &pp = P.pores[i];
			if (d < -pp.cell * 2.0f || d > pp.cell * (pp.rmax + 0.5f)) continue;
			const float v = pore_dist(p, pp, p);
			d = smax(d, -v, P.pore_k);
		}
		return d;
	}
};

} // namespace

RockMesh rock_generate(const RockParams &P) {
	const auto t0 = std::chrono::steady_clock::now();
	RockMesh out;
	Field F(P);
	F.setup();
	const float R = F.R;
	const float ext = R * (std::max(F.ax[0], std::max(F.ax[1], F.ax[2])) * 0.9f + P.disp + P.rough_amp + 0.1f) +
			(P.knob_cell > 0 ? P.knob_cell * P.knob_rmax * 1.5f : 0.0f);
	const int N0 = std::max(24, (int)P.res);
	const float cs = 2.0f * ext / (float)N0;
	const int N = N0 + 3;
	out.cell = cs;
	out.grid = N;
	const float lo = -ext - cs;

	std::vector<char> pore_on(P.pores.size(), 0);
	float band = 3.0f * cs;
	for (size_t i = 0; i < P.pores.size(); i++) {
		const float rm = P.pores[i].cell * P.pores[i].rmax;
		if (rm >= P.min_pore_cells * cs) {
			pore_on[i] = 1;
			out.pores_used++;
			band = std::max(band, rm * 2.2f + 2 * cs);
		} else {
			out.pores_skipped++;
		}
	}
	if (P.knob_cell > 0) band = std::max(band, P.knob_cell * P.knob_rmax * 2.5f + 2 * cs);

	const size_t NN = (size_t)N * N * N;
	std::vector<float> val(NN);
	auto at = [&](int i, int j, int k) { return (size_t)(k * N + j) * N + i; };
	std::vector<float> dbase(NN);
	parallel_for(N, [&](int k) {
		for (int j = 0; j < N; j++) {
			for (int i = 0; i < N; i++) {
				dbase[at(i, j, k)] = F.base(V3(lo + i * cs, lo + j * cs, lo + k * cs));
			}
		}
	});
	for (size_t q = 0; q < NN; q++) val[q] = dbase[q];
	bool any_detail = P.knob_cell > 0;
	for (char c : pore_on) any_detail = any_detail || c;
	if (any_detail) {
		parallel_for(N, [&](int k) {
			for (int j = 0; j < N; j++) {
				for (int i = 0; i < N; i++) {
					const size_t q = at(i, j, k);
					if (std::fabs(dbase[q]) > band) continue;
					val[q] = F.full(V3(lo + i * cs, lo + j * cs, lo + k * cs), dbase[q], pore_on);
				}
			}
		});
	}

	// surface nets
	const int C = N - 1;
	std::vector<int32_t> cv((size_t)C * C * C, -1);
	auto cat = [&](int i, int j, int k) { return (size_t)(k * C + j) * C + i; };
	static const int ce[12][2][3] = {
		{ { 0, 0, 0 }, { 1, 0, 0 } }, { { 0, 1, 0 }, { 1, 1, 0 } }, { { 0, 0, 1 }, { 1, 0, 1 } }, { { 0, 1, 1 }, { 1, 1, 1 } },
		{ { 0, 0, 0 }, { 0, 1, 0 } }, { { 1, 0, 0 }, { 1, 1, 0 } }, { { 0, 0, 1 }, { 0, 1, 1 } }, { { 1, 0, 1 }, { 1, 1, 1 } },
		{ { 0, 0, 0 }, { 0, 0, 1 } }, { { 1, 0, 0 }, { 1, 0, 1 } }, { { 0, 1, 0 }, { 0, 1, 1 } }, { { 1, 1, 0 }, { 1, 1, 1 } } };
	std::vector<V3> verts;
	for (int k = 0; k < C; k++) {
		for (int j = 0; j < C; j++) {
			for (int i = 0; i < C; i++) {
				int neg = 0;
				for (int c = 0; c < 8; c++) {
					if (val[at(i + (c & 1), j + ((c >> 1) & 1), k + ((c >> 2) & 1))] < 0) neg++;
				}
				if (neg == 0 || neg == 8) continue;
				V3 acc;
				int n = 0;
				for (int e = 0; e < 12; e++) {
					const float a = val[at(i + ce[e][0][0], j + ce[e][0][1], k + ce[e][0][2])];
					const float b = val[at(i + ce[e][1][0], j + ce[e][1][1], k + ce[e][1][2])];
					if ((a < 0) == (b < 0)) continue;
					const float t = a / (a - b);
					acc = acc + V3(ce[e][0][0] + t * (ce[e][1][0] - ce[e][0][0]), ce[e][0][1] + t * (ce[e][1][1] - ce[e][0][1]),
									   ce[e][0][2] + t * (ce[e][1][2] - ce[e][0][2]));
					n++;
				}
				if (n == 0) continue;
				acc = acc * (1.0f / n);
				cv[cat(i, j, k)] = (int32_t)verts.size();
				verts.push_back(V3(lo + (i + acc.x) * cs, lo + (j + acc.y) * cs, lo + (k + acc.z) * cs));
			}
		}
	}
	// грани: по каждому ребру решётки со сменой знака — четырёхугольник из четырёх ячеек; Godot: лицевая — по часовой
	for (int a = 0; a < 3; a++) {
		const int u = (a + 1) % 3, v = (a + 2) % 3;
		for (int k = 1; k < N - 1; k++) {
			for (int j = 1; j < N - 1; j++) {
				for (int i = 1; i < N - 1; i++) {
					int p0[3] = { i, j, k };
					int p1[3] = { i, j, k };
					p1[a]++;
					if (p1[a] >= N) continue;
					const float va = val[at(p0[0], p0[1], p0[2])], vb = val[at(p1[0], p1[1], p1[2])];
					if ((va < 0) == (vb < 0)) continue;
					static const int off[4][2] = { { -1, -1 }, { 0, -1 }, { 0, 0 }, { -1, 0 } };
					int32_t q[4];
					bool ok = true;
					for (int c = 0; c < 4; c++) {
						int cc[3] = { p0[0], p0[1], p0[2] };
						cc[u] += off[c][0];
						cc[v] += off[c][1];
						if (cc[0] < 0 || cc[1] < 0 || cc[2] < 0 || cc[0] >= C || cc[1] >= C || cc[2] >= C) {
							ok = false;
							break;
						}
						q[c] = cv[cat(cc[0], cc[1], cc[2])];
						if (q[c] < 0) ok = false;
					}
					if (!ok) continue;
					if (va < 0) {   // внутри при меньшем индексе: наружу +a; против часовой — наружу, нужен обратный порядок
						out.idx.insert(out.idx.end(), { q[0], q[3], q[2], q[0], q[2], q[1] });
					} else {
						out.idx.insert(out.idx.end(), { q[0], q[1], q[2], q[0], q[2], q[3] });
					}
				}
			}
		}
	}

	// атрибуты и нормали по полю
	const int nv = (int)verts.size();
	out.pos.resize((size_t)nv * 3);
	out.nrm.resize((size_t)nv * 3);
	out.col.resize((size_t)nv * 4);
	const float eps = 0.6f * cs;
	auto field = [&](const V3 &p) {
		const float db = F.base(p);
		if (!any_detail || std::fabs(db) > band) return db;
		return F.full(p, db, pore_on);
	};
	parallel_for((nv + 255) / 256, [&](int bi) {
	for (int i = bi * 256; i < std::min(nv, bi * 256 + 256); i++) {
		const V3 &p = verts[i];
		V3 g(field(p + V3(eps, 0, 0)) - field(p - V3(eps, 0, 0)), field(p + V3(0, eps, 0)) - field(p - V3(0, eps, 0)),
				field(p + V3(0, 0, eps)) - field(p - V3(0, 0, eps)));
		const V3 n = norm(g);
		float fresh = 0;
		const float db = F.base(p, &fresh);
		const float depth = clampf(-db / std::max(1e-6f, F.pore_ref * 0.8f), 0.0f, 1.0f);
		float ao = 0;
		for (int s = 0; s < 3; s++) {
			const float dd = R * (0.03f + 0.07f * s * s);
			ao += (dd - std::max(F.base(p + n * dd), 0.0f)) / dd / (float)(1 << s);
		}
		ao = clampf(1.0f - 0.5f * ao, 0.0f, 1.0f);
		const float patch = 0.5f + 0.5f * vnoise(p * (2.5f / R) + F.zoff, P.seed + 33u);
		out.pos[i * 3] = p.x;
		out.pos[i * 3 + 1] = p.y;
		out.pos[i * 3 + 2] = p.z;
		out.nrm[i * 3] = n.x;
		out.nrm[i * 3 + 1] = n.y;
		out.nrm[i * 3 + 2] = n.z;
		out.col[i * 4] = depth;
		out.col[i * 4 + 1] = fresh;
		out.col[i * 4 + 2] = patch;
		out.col[i * 4 + 3] = ao;
	}
	});
	for (int i = 0; i < nv; i++) {
		const V3 &p = verts[i];
		if (i == 0) {
			out.bmin[0] = out.bmax[0] = p.x;
			out.bmin[1] = out.bmax[1] = p.y;
			out.bmin[2] = out.bmax[2] = p.z;
		} else {
			out.bmin[0] = std::min(out.bmin[0], p.x);
			out.bmax[0] = std::max(out.bmax[0], p.x);
			out.bmin[1] = std::min(out.bmin[1], p.y);
			out.bmax[1] = std::max(out.bmax[1], p.y);
			out.bmin[2] = std::min(out.bmin[2], p.z);
			out.bmax[2] = std::max(out.bmax[2], p.z);
		}
	}
	out.ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
	return out;
}

} // namespace terra
