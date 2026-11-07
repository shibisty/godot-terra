// terracore V0.4: SDF дерева → сетка (surface nets). См. sdf_mesh.h.
#include "sdf_mesh.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstring>
#include <thread>
#include <unordered_map>

namespace terra {

namespace {

struct V3 {
	float x = 0, y = 0, z = 0;
	V3() {}
	V3(float a, float b, float c) : x(a), y(b), z(c) {}
	V3 operator+(const V3 &o) const { return V3(x + o.x, y + o.y, z + o.z); }
	V3 operator-(const V3 &o) const { return V3(x - o.x, y - o.y, z - o.z); }
	V3 operator*(float k) const { return V3(x * k, y * k, z * k); }
};
inline float dot(const V3 &a, const V3 &b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
inline V3 cross(const V3 &a, const V3 &b) { return V3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x); }
inline float len(const V3 &a) { return std::sqrt(dot(a, a)); }
inline V3 norm(const V3 &a) {
	const float l = len(a);
	return l > 1e-12f ? a * (1.0f / l) : V3(0, 1, 0);
}

inline uint32_t hh(int32_t a, int32_t b, int32_t c, uint32_t s) {
	uint32_t h = (uint32_t)a * 0x8da6b343u ^ (uint32_t)b * 0xd8163841u ^ (uint32_t)c * 0xcb1ab31fu ^ s * 0x2c1b3c6du;
	h ^= h >> 15;
	h *= 0x297a2d39u;
	h ^= h >> 12;
	return h;
}
inline float hf(int32_t a, int32_t b, int32_t c, uint32_t s) { return (hh(a, b, c, s) & 0xffffff) / 16777216.0f; }

float vnoise3(float x, float y, float z, uint32_t s) {
	const int ix = (int)std::floor(x), iy = (int)std::floor(y), iz = (int)std::floor(z);
	float fx = x - ix, fy = y - iy, fz = z - iz;
	fx = fx * fx * (3 - 2 * fx);
	fy = fy * fy * (3 - 2 * fy);
	fz = fz * fz * (3 - 2 * fz);
	float v[8];
	for (int k = 0; k < 8; k++) {
		v[k] = hf(ix + (k & 1), iy + ((k >> 1) & 1), iz + (k >> 2), s);
	}
	const float a = v[0] + (v[1] - v[0]) * fx, b = v[2] + (v[3] - v[2]) * fx;
	const float c = v[4] + (v[5] - v[4]) * fx, d = v[6] + (v[7] - v[6]) * fx;
	const float e = a + (b - a) * fy, f = c + (d - c) * fy;
	return (e + (f - e) * fz) * 2.0f - 1.0f;
}

struct Seg {
	V3 a, b, ab, na, nb;   // концы, вектор, нормали рамки на концах
	float ra, rb, s0, s1, inv_l2, amp, twist, r_ref, broken = 0;
	int n, line;
	V3 lo, hi;             // AABB с запасом
};

inline float smin(float a, float b, float k) {
	if (k <= 0.0f) {
		return std::min(a, b);
	}
	const float h = std::max(k - std::fabs(a - b), 0.0f) / k;
	return std::min(a, b) - h * h * k * 0.25f;
}

struct Field {
	std::vector<Seg> segs;
	SdfParams p;

	// расстояние до одного конуса (с гребнями и наплывами); out — данные проекции
	float seg_d(const Seg &s, const V3 &q, float *t_out = nullptr) const {
		float t = std::clamp(dot(q - s.a, s.ab) * s.inv_l2, 0.0f, 1.0f);
		const V3 c = s.a + s.ab * t;
		const V3 d = q - c;
		float r = s.ra + (s.rb - s.ra) * t;
		if (s.amp > 0.0f && s.n > 0) {
			const V3 ax = norm(s.ab);
			V3 nf = s.na * (1.0f - t) + s.nb * t;
			nf = norm(nf - ax * dot(nf, ax));
			const V3 bf = cross(ax, nf);
			const float th = std::atan2(dot(d, bf), dot(d, nf));
			const float sl = s.s0 + (s.s1 - s.s0) * t;
			const float w = std::sin(s.n * th + s.twist * sl);
			// широкие гребни, узкие желоба
			const float prof = w > 0 ? std::pow(w, 0.6f) : -std::pow(-w, 1.6f);
			r *= 1.0f + s.amp * prof;
		}
		if (p.knobs > 0.0f) {
			const float k = vnoise3(q.x / p.knob_scale, q.y / p.knob_scale, q.z / p.knob_scale, p.seed + 11u);
			r *= 1.0f + p.knobs * std::max(0.0f, k) * std::max(0.0f, k) * 2.0f;
		}
		float dist = len(d) - r;
		if (s.broken > 0.0f) {
			// слом: срез поперёк оси у конца b, зубцы-щепа вдоль волокон (шум по сечению)
			const V3 ax = norm(s.ab);
			const V3 rel = q - s.b;
			const V3 perp = rel - ax * dot(rel, ax);
			const float f = 6.0f / std::max(0.02f, s.rb);
			const float j = vnoise3(perp.x * f, perp.y * f, perp.z * f, p.seed + 29u);
			const float j2 = vnoise3(perp.x * f * 2.7f, perp.y * f * 2.7f, perp.z * f * 2.7f, p.seed + 31u);
			const float cut = dot(rel, ax) + s.rb * s.broken * (0.7f + 0.6f * j + 0.3f * j2);
			dist = std::max(dist, cut);
		}
		if (t_out) {
			*t_out = t;
		}
		return dist;
	}

	float eval(const V3 &q, const std::vector<int> &list) const {
		float d = 1e9f;
		for (int i : list) {
			d = smin(d, seg_d(segs[i], q), p.smooth);
		}
		return d;
	}
};

inline int64_t bkey(int x, int y, int z) {
	return ((int64_t)(x + 1048576) << 42) | ((int64_t)(y + 1048576) << 21) | (int64_t)(z + 1048576);
}

} // namespace

SdfMesh sdf_mesh_lines(const std::vector<SdfLine> &lines, const SdfParams &p) {
	const auto t0 = std::chrono::steady_clock::now();
	SdfMesh out;
	Field F;
	F.p = p;
	// отрезки с рамкой, перенесённой вдоль линии
	for (int li = 0; li < (int)lines.size(); li++) {
		const SdfLine &L = lines[li];
		const int np = (int)L.pts.size() / 4;
		if (np < 2) {
			continue;
		}
		std::vector<V3> P(np), N(np);
		std::vector<float> R(np), S(np);
		for (int i = 0; i < np; i++) {
			P[i] = V3(L.pts[i * 4], L.pts[i * 4 + 1], L.pts[i * 4 + 2]);
			R[i] = L.pts[i * 4 + 3];
			S[i] = i == 0 ? 0.0f : S[i - 1] + len(P[i] - P[i - 1]);
		}
		V3 t = norm(P[1] - P[0]);
		V3 n = std::fabs(t.x) < 0.9f ? V3(1, 0, 0) : V3(0, 0, 1);
		n = norm(n - t * dot(n, t));
		N[0] = n;
		for (int i = 1; i < np; i++) {
			const V3 ti = norm(P[std::min(i + 1, np - 1)] - P[i - 1]);
			n = norm(n - ti * dot(n, ti));
			N[i] = n;
		}
		const float rref = L.r_ref > 0 ? L.r_ref : R[0];
		for (int i = 0; i + 1 < np; i++) {
			Seg s;
			s.a = P[i];
			s.b = P[i + 1];
			s.ab = s.b - s.a;
			const float l2 = dot(s.ab, s.ab);
			if (l2 < 1e-10f) {
				continue;
			}
			s.inv_l2 = 1.0f / l2;
			s.na = N[i];
			s.nb = N[i + 1];
			s.ra = R[i];
			s.rb = R[i + 1];
			s.s0 = S[i];
			s.s1 = S[i + 1];
			s.amp = L.flute_amp;
			s.n = L.flute_n;
			s.twist = L.twist;
			s.r_ref = rref;
			s.line = li;
			s.broken = (i + 2 == np) ? L.broken : 0.0f;
			const float m = std::max(s.ra, s.rb) * (1.0f + s.amp + p.knobs * 2.0f) + p.smooth + 3.0f * p.cell;
			s.lo = V3(std::min(s.a.x, s.b.x) - m, std::min(s.a.y, s.b.y) - m, std::min(s.a.z, s.b.z) - m);
			s.hi = V3(std::max(s.a.x, s.b.x) + m, std::max(s.a.y, s.b.y) + m, std::max(s.a.z, s.b.z) + m);
			F.segs.push_back(s);
		}
	}
	if (F.segs.empty()) {
		return out;
	}
	const int B = 8;
	const float cs = p.cell, bs = cs * B;
	// блоки и списки отрезков
	std::unordered_map<int64_t, std::vector<int>> blk;
	for (int i = 0; i < (int)F.segs.size(); i++) {
		const Seg &s = F.segs[i];
		const int x0 = (int)std::floor(s.lo.x / bs), x1 = (int)std::floor(s.hi.x / bs);
		const int y0 = (int)std::floor(s.lo.y / bs), y1 = (int)std::floor(s.hi.y / bs);
		const int z0 = (int)std::floor(s.lo.z / bs), z1 = (int)std::floor(s.hi.z / bs);
		for (int z = z0; z <= z1; z++) {
			for (int y = y0; y <= y1; y++) {
				for (int x = x0; x <= x1; x++) {
					// только блоки у поверхности конуса: центр блока не глубже / не дальше половины диагонали
					const V3 c((x + 0.5f) * bs, (y + 0.5f) * bs, (z + 0.5f) * bs);
					const float d = F.seg_d(s, c);
					if (std::fabs(d) > bs * 0.9f + p.smooth + std::max(s.ra, s.rb) * (s.amp + p.knobs * 2.0f)) {
						continue;
					}
					blk[bkey(x, y, z)].push_back(i);
				}
			}
		}
	}
	// отрезкам блока добавить соседние блоки (гладкое объединение тянется на p.smooth за край)
	std::vector<int64_t> keys;
	keys.reserve(blk.size());
	for (auto &kv : blk) {
		keys.push_back(kv.first);
	}
	out.blocks = (int)keys.size();
	// значения в углах ячеек блоков: (B+1)³ на блок
	const int C = B + 1;
	std::vector<std::vector<float>> vals(keys.size());
	const unsigned hw = std::max(1u, std::min(16u, std::thread::hardware_concurrency()));
	{
		std::atomic<int> next(0);
		std::vector<std::thread> pool;
		for (unsigned t = 0; t < hw; t++) {
			pool.emplace_back([&]() {
				for (;;) {
					const int bi = next.fetch_add(1);
					if (bi >= (int)keys.size()) {
						break;
					}
					const int64_t k = keys[bi];
					const int bx = (int)((k >> 42) & 0x1fffff) - 1048576, by = (int)((k >> 21) & 0x1fffff) - 1048576,
							  bz = (int)(k & 0x1fffff) - 1048576;
					const std::vector<int> &list = blk.at(k);
					std::vector<float> &v = vals[bi];
					v.resize((size_t)C * C * C);
					for (int z = 0; z < C; z++) {
						for (int y = 0; y < C; y++) {
							for (int x = 0; x < C; x++) {
								const V3 q((bx * B + x) * cs, (by * B + y) * cs, (bz * B + z) * cs);
								v[((size_t)z * C + y) * C + x] = F.eval(q, list);
							}
						}
					}
				}
			});
		}
		for (auto &th : pool) {
			th.join();
		}
	}
	std::unordered_map<int64_t, int> bidx;
	for (int i = 0; i < (int)keys.size(); i++) {
		bidx[keys[i]] = i;
	}
	// surface nets: вершина в каждой ячейке со сменой знака
	std::unordered_map<int64_t, int> cell_v;
	struct CellRef {
		int gx, gy, gz;
	};
	std::vector<CellRef> vcells;
	auto corner = [&](int bi, int x, int y, int z) -> float {
		return vals[bi][((size_t)z * C + y) * C + x];
	};
	static const int E[12][2] = { { 0, 1 }, { 2, 3 }, { 4, 5 }, { 6, 7 }, { 0, 2 }, { 1, 3 }, { 4, 6 }, { 5, 7 }, { 0, 4 },
		{ 1, 5 }, { 2, 6 }, { 3, 7 } };
	for (int bi = 0; bi < (int)keys.size(); bi++) {
		const int64_t k = keys[bi];
		const int bx = (int)((k >> 42) & 0x1fffff) - 1048576, by = (int)((k >> 21) & 0x1fffff) - 1048576,
				  bz = (int)(k & 0x1fffff) - 1048576;
		for (int z = 0; z < B; z++) {
			for (int y = 0; y < B; y++) {
				for (int x = 0; x < B; x++) {
					float cv[8];
					int mask = 0;
					for (int c = 0; c < 8; c++) {
						cv[c] = corner(bi, x + (c & 1), y + ((c >> 1) & 1), z + (c >> 2));
						if (cv[c] < 0) {
							mask |= 1 << c;
						}
					}
					if (mask == 0 || mask == 255) {
						continue;
					}
					V3 acc;
					int ne = 0;
					for (int e = 0; e < 12; e++) {
						const int a = E[e][0], b = E[e][1];
						if ((cv[a] < 0) == (cv[b] < 0)) {
							continue;
						}
						const float t = cv[a] / (cv[a] - cv[b]);
						const V3 pa((float)(a & 1), (float)((a >> 1) & 1), (float)(a >> 2));
						const V3 pb((float)(b & 1), (float)((b >> 1) & 1), (float)(b >> 2));
						acc = acc + pa + (pb - pa) * t;
						ne++;
					}
					acc = acc * (1.0f / ne);
					const int gx = bx * B + x, gy = by * B + y, gz = bz * B + z;
					const V3 q((gx + acc.x) * cs, (gy + acc.y) * cs, (gz + acc.z) * cs);
					cell_v[bkey(gx, gy, gz)] = (int)vcells.size();
					vcells.push_back({ gx, gy, gz });
					out.pos.push_back(q.x);
					out.pos.push_back(q.y);
					out.pos.push_back(q.z);
				}
			}
		}
	}
	const int nv = (int)vcells.size();
	// нормали и данные проекции коры
	out.nrm.resize((size_t)nv * 3);
	out.c0.resize((size_t)nv * 4);
	out.c1.resize((size_t)nv * 4);
	out.c2.resize((size_t)nv * 4);
	out.c3.assign((size_t)nv * 4, 0.0f);
	{
		std::atomic<int> next(0);
		std::vector<std::thread> pool;
		for (unsigned t = 0; t < hw; t++) {
			pool.emplace_back([&]() {
				for (;;) {
					const int vi = next.fetch_add(64);
					if (vi >= nv) {
						break;
					}
					for (int i = vi; i < std::min(nv, vi + 64); i++) {
						const CellRef &cr = vcells[i];
						const int64_t bk = bkey((int)std::floor((float)cr.gx / B), (int)std::floor((float)cr.gy / B),
								(int)std::floor((float)cr.gz / B));
						const std::vector<int> &list = blk.at(bk);
						const V3 q(out.pos[i * 3], out.pos[i * 3 + 1], out.pos[i * 3 + 2]);
						const float e = cs * 0.5f;
						V3 g(F.eval(q + V3(e, 0, 0), list) - F.eval(q - V3(e, 0, 0), list),
								F.eval(q + V3(0, e, 0), list) - F.eval(q - V3(0, e, 0), list),
								F.eval(q + V3(0, 0, e), list) - F.eval(q - V3(0, 0, e), list));
						g = norm(g);
						out.nrm[i * 3] = g.x;
						out.nrm[i * 3 + 1] = g.y;
						out.nrm[i * 3 + 2] = g.z;
						// ближайший отрезок — ось проекции
						float best = 1e9f;
						int bs_i = list[0];
						float bt = 0;
						for (int si : list) {
							float tt;
							const float d = F.seg_d(F.segs[si], q, &tt);
							if (d < best) {
								best = d;
								bs_i = si;
								bt = tt;
							}
						}
						// стык: другая линия почти так же близко — шейдер смешивает проекции и гасит POM
						float second = 1e9f;
						for (int si : list) {
							if (F.segs[si].line == F.segs[bs_i].line) {
								continue;
							}
							second = std::min(second, F.seg_d(F.segs[si], q));
						}
						const float gapd = second - best;
						const float wj = gapd >= 1e8f ? 0.0f : 1.0f - std::clamp(gapd / std::max(1e-4f, 3.0f * p.smooth), 0.0f, 1.0f);
						out.c3[i * 4] = wj * wj * (3.0f - 2.0f * wj);
						const Seg &s = F.segs[bs_i];
						const V3 c = s.a + s.ab * bt;
						const V3 ax = norm(s.ab);
						V3 nf = s.na * (1.0f - bt) + s.nb * bt;
						nf = norm(nf - ax * dot(nf, ax));
						out.c0[i * 4] = c.x;
						out.c0[i * 4 + 1] = c.y;
						out.c0[i * 4 + 2] = c.z;
						out.c0[i * 4 + 3] = s.s0 + (s.s1 - s.s0) * bt;
						out.c1[i * 4] = ax.x;
						out.c1[i * 4 + 1] = ax.y;
						out.c1[i * 4 + 2] = ax.z;
						out.c1[i * 4 + 3] = s.r_ref;
						out.c2[i * 4] = nf.x;
						out.c2[i * 4 + 1] = nf.y;
						out.c2[i * 4 + 2] = nf.z;
						out.c2[i * 4 + 3] = (float)s.line;
					}
				}
			});
		}
		for (auto &th : pool) {
			th.join();
		}
	}
	// грани: на каждом ребре решётки со сменой знака — четырёхугольник из 4 ячеек вокруг него
	for (int i = 0; i < nv; i++) {
		const CellRef &cr = vcells[i];
		const int64_t bk = bkey((int)std::floor((float)cr.gx / B), (int)std::floor((float)cr.gy / B), (int)std::floor((float)cr.gz / B));
		const int bi = bidx.at(bk);
		const int lx = cr.gx - (int)std::floor((float)cr.gx / B) * B, ly = cr.gy - (int)std::floor((float)cr.gy / B) * B,
				  lz = cr.gz - (int)std::floor((float)cr.gz / B) * B;
		const float c000 = corner(bi, lx, ly, lz);
		// рёбра из угла (gx, gy, gz) вдоль +x, +y, +z
		const float ends[3] = { corner(bi, lx + 1, ly, lz), corner(bi, lx, ly + 1, lz), corner(bi, lx, ly, lz + 1) };
		for (int ax = 0; ax < 3; ax++) {
			if ((c000 < 0) == (ends[ax] < 0)) {
				continue;
			}
			// четыре ячейки вокруг ребра
			int q[4][3];
			if (ax == 0) {
				int t[4][3] = { { 0, 0, 0 }, { 0, -1, 0 }, { 0, -1, -1 }, { 0, 0, -1 } };
				memcpy(q, t, sizeof(t));
			} else if (ax == 1) {
				int t[4][3] = { { 0, 0, 0 }, { 0, 0, -1 }, { -1, 0, -1 }, { -1, 0, 0 } };
				memcpy(q, t, sizeof(t));
			} else {
				int t[4][3] = { { 0, 0, 0 }, { -1, 0, 0 }, { -1, -1, 0 }, { 0, -1, 0 } };
				memcpy(q, t, sizeof(t));
			}
			int vid[4];
			bool ok = true;
			for (int k = 0; k < 4; k++) {
				auto it = cell_v.find(bkey(cr.gx + q[k][0], cr.gy + q[k][1], cr.gz + q[k][2]));
				if (it == cell_v.end()) {
					ok = false;
					break;
				}
				vid[k] = it->second;
			}
			if (!ok) {
				continue;
			}
			// внутри (−) у начала ребра → один порядок обхода, иначе обратный (лицевая сторона — наружу)
			const bool flip = c000 < 0;
			if (flip) {
				out.idx.insert(out.idx.end(), { vid[0], vid[1], vid[2], vid[0], vid[2], vid[3] });
			} else {
				out.idx.insert(out.idx.end(), { vid[0], vid[2], vid[1], vid[0], vid[3], vid[2] });
			}
		}
	}
	out.ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
	return out;
}

} // namespace terra
