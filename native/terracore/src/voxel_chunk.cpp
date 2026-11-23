// terracore: воксельный кусок рельефа. См. voxel_chunk.h.
#include "voxel_chunk.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <thread>

namespace terra {

namespace {

inline uint32_t vh(int32_t x, int32_t y, int32_t z, uint32_t s) {
	uint32_t h = (uint32_t)x * 0x8da6b343u ^ (uint32_t)y * 0xd8163841u ^ (uint32_t)z * 0xcb1ab31fu ^ s * 0x2c1b3c6du;
	h ^= h >> 15;
	h *= 0x2c1b3c6du;
	h ^= h >> 12;
	h *= 0x297a2d39u;
	h ^= h >> 15;
	return h;
}

inline float vr(int32_t x, int32_t y, int32_t z, uint32_t s) {
	return (vh(x, y, z, s) & 0xffffff) / 16777216.0f * 2.0f - 1.0f;
}

float vnoise3(float x, float y, float z, uint32_t s) {
	const int ix = (int)std::floor(x), iy = (int)std::floor(y), iz = (int)std::floor(z);
	float fx = x - ix, fy = y - iy, fz = z - iz;
	fx = fx * fx * (3 - 2 * fx);
	fy = fy * fy * (3 - 2 * fy);
	fz = fz * fz * (3 - 2 * fz);
	auto L = [](float a, float b, float t) { return a + (b - a) * t; };
	const float c00 = L(vr(ix, iy, iz, s), vr(ix + 1, iy, iz, s), fx), c10 = L(vr(ix, iy + 1, iz, s), vr(ix + 1, iy + 1, iz, s), fx);
	const float c01 = L(vr(ix, iy, iz + 1, s), vr(ix + 1, iy, iz + 1, s), fx),
				c11 = L(vr(ix, iy + 1, iz + 1, s), vr(ix + 1, iy + 1, iz + 1, s), fx);
	return L(L(c00, c10, fy), L(c01, c11, fy), fz);
}

float fbm3v(float x, float y, float z, uint32_t s) {
	float a = 0.5f, sum = 0, n = 0;
	for (int o = 0; o < 3; o++) {
		sum += a * vnoise3(x, y, z, s + o * 101u);
		n += a;
		x = x * 2.03f + 17.1f;
		y = y * 2.03f + 5.3f;
		z = z * 2.03f + 11.7f;
		a *= 0.5f;
	}
	return sum / n;
}

// мягкие min / max (полиномиальные, k — ширина в м)
inline float smin(float a, float b, float k) {
	if (k <= 0) return std::min(a, b);
	const float h = std::max(k - std::fabs(a - b), 0.0f) / k;
	return std::min(a, b) - h * h * k * 0.25f;
}
inline float smax(float a, float b, float k) {
	return -smin(-a, -b, k);
}

// знаковое расстояние до формы (< 0 — внутри)
float shape_sdf(const VoxOp &o, float x, float y, float z) {
	switch (o.shape) {
		case 1: {
			const float bx = o.b[0] - o.a[0], by = o.b[1] - o.a[1], bz = o.b[2] - o.a[2];
			const float px = x - o.a[0], py = y - o.a[1], pz = z - o.a[2];
			const float bb = bx * bx + by * by + bz * bz;
			const float t = bb > 0 ? std::clamp((px * bx + py * by + pz * bz) / bb, 0.0f, 1.0f) : 0.0f;
			const float dx = px - bx * t, dy = py - by * t, dz = pz - bz * t;
			return std::sqrt(dx * dx + dy * dy + dz * dz) - o.r;
		}
		case 3: {
			// наносы: внутри расширенной капсулы (до стен) и ниже уровня дна
			const float bx = o.b[0] - o.a[0], by = o.b[1] - o.a[1], bz = o.b[2] - o.a[2];
			const float px = x - o.a[0], py = y - o.a[1], pz = z - o.a[2];
			const float bb = bx * bx + by * by + bz * bz;
			const float t = bb > 0 ? std::clamp((px * bx + py * by + pz * bz) / bb, 0.0f, 1.0f) : 0.0f;
			const float dx = px - bx * t, dy = py - by * t, dz = pz - bz * t;
			const float cap = std::sqrt(dx * dx + dy * dy + dz * dz) - o.r * 1.25f;
			const float floor_y = o.a[1] + by * t - o.r + o.fill;
			return std::max(cap, y - floor_y);
		}
		case 2: {
			const float qx = std::fabs(x - o.a[0]) - o.b[0] + o.r, qy = std::fabs(y - o.a[1]) - o.b[1] + o.r,
						qz = std::fabs(z - o.a[2]) - o.b[2] + o.r;
			const float mx = std::max(qx, 0.0f), my = std::max(qy, 0.0f), mz = std::max(qz, 0.0f);
			return std::sqrt(mx * mx + my * my + mz * mz) + std::min(std::max(qx, std::max(qy, qz)), 0.0f) - o.r;
		}
		default: {
			const float dx = x - o.a[0], dy = y - o.a[1], dz = z - o.a[2];
			return std::sqrt(dx * dx + dy * dy + dz * dz) - o.r;
		}
	}
}

template <typename F>
void par_rows(int n, F &&f) {
	const int hw = std::max(1, std::min(16, (int)std::thread::hardware_concurrency()));
	std::vector<std::thread> th;
	for (int t = 0; t < hw; t++) {
		th.emplace_back([&, t]() {
			for (int r = t; r < n; r += hw) f(r);
		});
	}
	for (auto &x : th) x.join();
}

} // namespace

void voxel_density_base(const std::vector<float> &heights, VoxGrid &g) {
	const int NX = g.nx + 1, NY = g.ny + 1, NZ = g.nz + 1;
	g.d.assign((size_t)NX * NY * NZ, 0.0f);
	par_rows(NY, [&](int j) {
		const float y = g.oy + j * g.cell;
		for (int k = 0; k < NZ; k++) {
			for (int i = 0; i < NX; i++) {
				g.d[((size_t)j * NZ + k) * NX + i] = heights[(size_t)k * NX + i] - y;
			}
		}
	});
}

// Правка только в своих границах (AABB формы + мягкость + неровность + ячейка): вне их min / max с формой знака не
// меняют (форма там дальше, чем поверхность), а время — пропорционально объёму правки, не числу правок × куску.
bool voxel_op_nodes(const VoxOp &o, const VoxGrid &g, int i0[3], int i1[3]) {
	const int NX = g.nx + 1, NY = g.ny + 1, NZ = g.nz + 1;
	const float m = o.smooth + 2.0f * o.rough + g.cell;
	float lo[3], hi[3];
	for (int q = 0; q < 3; q++) {
		if (o.shape == 1 || o.shape == 3) {
			const float rr = o.shape == 3 ? o.r * 1.25f : o.r;
			lo[q] = std::min(o.a[q], o.b[q]) - rr - m;
			hi[q] = std::max(o.a[q], o.b[q]) + rr + m;
		} else if (o.shape == 2) {
			lo[q] = o.a[q] - o.b[q] - m;
			hi[q] = o.a[q] + o.b[q] + m;
		} else {
			lo[q] = o.a[q] - o.r - m;
			hi[q] = o.a[q] + o.r + m;
		}
	}
	const float org[3] = { g.ox, g.oy, g.oz };
	const int n[3] = { NX, NY, NZ };
	for (int q = 0; q < 3; q++) {
		i0[q] = std::max(0, (int)std::floor((lo[q] - org[q]) / g.cell));
		i1[q] = std::min(n[q] - 1, (int)std::ceil((hi[q] - org[q]) / g.cell));
		if (i0[q] > i1[q]) return false;
	}
	return true;
}

void voxel_apply(const VoxOp &o, VoxGrid &g) {
	const int NX = g.nx + 1, NY = g.ny + 1, NZ = g.nz + 1;
	const float org[3] = { g.ox, g.oy, g.oz };
	int i0[3], i1[3];
	if (!voxel_op_nodes(o, g, i0, i1)) return;
	auto at = [&](int i, int j, int k) -> float & { return g.d[((size_t)j * NZ + k) * NX + i]; };
	if (o.op == 2) {
		// сгладить: к среднему 3×3×3 (несколько проходов ~ радиус r/3), вес — к краю сферы на нет, сила smooth
		const int passes = std::max(1, std::min(4, (int)std::lround(o.r / (3.0f * g.cell))));
		const float st = std::clamp(o.smooth, 0.0f, 1.0f);
		for (int ps = 0; ps < passes; ps++) {
			const int sx = i1[0] - i0[0] + 1, sy = i1[1] - i0[1] + 1, sz = i1[2] - i0[2] + 1;
			std::vector<float> nb((size_t)sx * sy * sz);
			par_rows(sy, [&](int jj) {
				const int j = i0[1] + jj;
				for (int k = i0[2]; k <= i1[2]; k++) {
					for (int i = i0[0]; i <= i1[0]; i++) {
						float acc = 0;
						int c = 0;
						for (int dj = -1; dj <= 1; dj++)
							for (int dk = -1; dk <= 1; dk++)
								for (int di = -1; di <= 1; di++) {
									const int a = i + di, b = j + dj, e = k + dk;
									if (a < 0 || b < 0 || e < 0 || a >= NX || b >= NY || e >= NZ) continue;
									acc += at(a, b, e);
									c++;
								}
						nb[((size_t)jj * sz + (k - i0[2])) * sx + (i - i0[0])] = acc / c;
					}
				}
			});
			for (int j = i0[1]; j <= i1[1]; j++) {
				for (int k = i0[2]; k <= i1[2]; k++) {
					for (int i = i0[0]; i <= i1[0]; i++) {
						const float x = org[0] + i * g.cell, y = org[1] + j * g.cell, z = org[2] + k * g.cell;
						const float dd = std::sqrt((x - o.a[0]) * (x - o.a[0]) + (y - o.a[1]) * (y - o.a[1]) + (z - o.a[2]) * (z - o.a[2]));
						const float w = std::clamp(1.0f - dd / std::max(1e-4f, o.r), 0.0f, 1.0f);
						if (w <= 0) continue;
						const float v = nb[((size_t)(j - i0[1]) * sz + (k - i0[2])) * sx + (i - i0[0])];
						float &d = at(i, j, k);
						d += (v - d) * st * w * w * (3 - 2 * w);
					}
				}
			}
		}
		return;
	}
	par_rows(i1[1] - i0[1] + 1, [&](int jj) {
		const int j = i0[1] + jj;
		const float y = org[1] + j * g.cell;
		for (int k = i0[2]; k <= i1[2]; k++) {
			const float z = org[2] + k * g.cell;
			for (int i = i0[0]; i <= i1[0]; i++) {
				const float x = org[0] + i * g.cell;
				float s = shape_sdf(o, x, y, z);
				if (o.rough > 0 && s < o.rough * 2.0f + o.smooth) {
					const float sc = 1.0f / std::max(0.05f, o.rough_scale);
					s += o.rough * fbm3v((x + g.nx0) * sc, (y + g.ny0) * sc, (z + g.nz0) * sc, o.seed);
				}
				float &d = at(i, j, k);
				// d — «плотность» (> 0 грунт); выкопать: d = min(d, s), насыпать: d = max(d, −s)
				d = o.op == 1 ? smax(d, -s, o.smooth) : smin(d, s, o.smooth);
			}
		}
	});
}

void voxel_density(const std::vector<float> &heights, const std::vector<VoxOp> &ops, VoxGrid &g) {
	voxel_density_base(heights, g);
	for (const VoxOp &o : ops) voxel_apply(o, g);
}

bool mesh_raycast(const VoxMesh &m, const float from[3], const float dir[3], float max_t, float &t_hit, float nrm[3]) {
	t_hit = max_t;
	bool hit = false;
	const size_t nt = m.idx.size() / 3;
	for (size_t q = 0; q < nt; q++) {
		const float *a = &m.pos[(size_t)m.idx[q * 3] * 3], *b = &m.pos[(size_t)m.idx[q * 3 + 1] * 3], *c = &m.pos[(size_t)m.idx[q * 3 + 2] * 3];
		const float e1[3] = { b[0] - a[0], b[1] - a[1], b[2] - a[2] }, e2[3] = { c[0] - a[0], c[1] - a[1], c[2] - a[2] };
		const float pv[3] = { dir[1] * e2[2] - dir[2] * e2[1], dir[2] * e2[0] - dir[0] * e2[2], dir[0] * e2[1] - dir[1] * e2[0] };
		const float det = e1[0] * pv[0] + e1[1] * pv[1] + e1[2] * pv[2];
		if (std::fabs(det) < 1e-12f) continue;
		const float inv = 1.0f / det;
		const float tv[3] = { from[0] - a[0], from[1] - a[1], from[2] - a[2] };
		const float u = (tv[0] * pv[0] + tv[1] * pv[1] + tv[2] * pv[2]) * inv;
		if (u < 0 || u > 1) continue;
		const float qv[3] = { tv[1] * e1[2] - tv[2] * e1[1], tv[2] * e1[0] - tv[0] * e1[2], tv[0] * e1[1] - tv[1] * e1[0] };
		const float v = (dir[0] * qv[0] + dir[1] * qv[1] + dir[2] * qv[2]) * inv;
		if (v < 0 || u + v > 1) continue;
		const float t = (e2[0] * qv[0] + e2[1] * qv[1] + e2[2] * qv[2]) * inv;
		if (t > 1e-5f && t < t_hit) {
			t_hit = t;
			hit = true;
			float n0 = e1[1] * e2[2] - e1[2] * e2[1], n1 = e1[2] * e2[0] - e1[0] * e2[2], n2 = e1[0] * e2[1] - e1[1] * e2[0];
			const float l = std::sqrt(n0 * n0 + n1 * n1 + n2 * n2);
			// обход по часовой — наружная нормаль = −(e1 × e2)
			nrm[0] = -n0 / l;
			nrm[1] = -n1 / l;
			nrm[2] = -n2 / l;
		}
	}
	return hit;
}

static inline float vox_tri(const float *d, int nx, int ny, int nz, float x, float y, float z) {
	const int NX = nx + 1, NZ = nz + 1;
	x = std::min(std::max(x, 0.0f), (float)nx);
	y = std::min(std::max(y, 0.0f), (float)ny);
	z = std::min(std::max(z, 0.0f), (float)nz);
	int i = std::min((int)x, nx - 1), j = std::min((int)y, ny - 1), k = std::min((int)z, nz - 1);
	const float fx = x - i, fy = y - j, fz = z - k;
	auto at = [&](int a, int b, int c) { return d[((size_t)b * NZ + c) * NX + a]; };
	const float c00 = at(i, j, k) + (at(i + 1, j, k) - at(i, j, k)) * fx;
	const float c10 = at(i, j + 1, k) + (at(i + 1, j + 1, k) - at(i, j + 1, k)) * fx;
	const float c01 = at(i, j, k + 1) + (at(i + 1, j, k + 1) - at(i, j, k + 1)) * fx;
	const float c11 = at(i, j + 1, k + 1) + (at(i + 1, j + 1, k + 1) - at(i, j + 1, k + 1)) * fx;
	const float c0 = c00 + (c10 - c00) * fy, c1 = c01 + (c11 - c01) * fy;
	return c0 + (c1 - c0) * fz;
}

bool voxel_raycast(const float *d, int nx, int ny, int nz, float cell, const float from[3], const float dir[3], float max_t,
		float &t_hit, float nrm[3]) {
	if (nx < 1 || ny < 1 || nz < 1 || cell <= 0.0f) return false;
	// отрезок луча внутри коробки решётки
	const float hi[3] = { nx * cell, ny * cell, nz * cell };
	float t0 = 0.0f, t1 = max_t;
	for (int q = 0; q < 3; q++) {
		if (std::fabs(dir[q]) < 1e-12f) {
			if (from[q] < 0.0f || from[q] > hi[q]) return false;
			continue;
		}
		float a = (0.0f - from[q]) / dir[q], b = (hi[q] - from[q]) / dir[q];
		if (a > b) std::swap(a, b);
		t0 = std::max(t0, a);
		t1 = std::min(t1, b);
		if (t0 > t1) return false;
	}
	const float inv = 1.0f / cell;
	auto dens = [&](float t) {
		return vox_tri(d, nx, ny, nz, (from[0] + dir[0] * t) * inv, (from[1] + dir[1] * t) * inv, (from[2] + dir[2] * t) * inv);
	};
	const float h = cell * 0.5f;
	float ta = t0, da = dens(t0);
	while (ta < t1) {
		const float tb = std::min(ta + h, t1);
		const float db = dens(tb);
		if ((da > 0.0f) != (db > 0.0f)) {
			float lo = ta, hi2 = tb, dl = da;
			for (int it = 0; it < 12; it++) {
				const float tm = 0.5f * (lo + hi2), dm = dens(tm);
				if ((dm > 0.0f) == (dl > 0.0f)) {
					lo = tm;
					dl = dm;
				} else {
					hi2 = tm;
				}
			}
			t_hit = 0.5f * (lo + hi2);
			if (t_hit <= 1e-5f) {
				ta = tb;
				da = db;
				continue;
			}
			const float p[3] = { (from[0] + dir[0] * t_hit) * inv, (from[1] + dir[1] * t_hit) * inv, (from[2] + dir[2] * t_hit) * inv };
			const float e = 0.5f;
			float g[3] = { vox_tri(d, nx, ny, nz, p[0] + e, p[1], p[2]) - vox_tri(d, nx, ny, nz, p[0] - e, p[1], p[2]),
				vox_tri(d, nx, ny, nz, p[0], p[1] + e, p[2]) - vox_tri(d, nx, ny, nz, p[0], p[1] - e, p[2]),
				vox_tri(d, nx, ny, nz, p[0], p[1], p[2] + e) - vox_tri(d, nx, ny, nz, p[0], p[1], p[2] - e) };
			const float l = std::sqrt(g[0] * g[0] + g[1] * g[1] + g[2] * g[2]);
			if (l > 1e-12f) {
				nrm[0] = -g[0] / l;
				nrm[1] = -g[1] / l;
				nrm[2] = -g[2] / l;
			} else {
				nrm[0] = 0.0f;
				nrm[1] = 1.0f;
				nrm[2] = 0.0f;
			}
			return true;
		}
		ta = tb;
		da = db;
	}
	return false;
}

void voxel_mesh(const VoxGrid &g, VoxMesh &out) {
	// весь кусок — один блок (размер больше куска): узлы 0..n, ячейки 0..n−1
	voxel_mesh_block(g, std::max(g.nx, std::max(g.ny, g.nz)) + 1, 0, 0, 0, out);
}

int voxel_block_count(int cells, int B) {
	return std::max(1, (cells + B - 1) / B);
}

void voxel_mesh_block(const VoxGrid &g, int B, int bi, int bj, int bk, VoxMesh &out, const VoxSkipTop *skip) {
	out.pos.clear();
	out.nrm.clear();
	out.idx.clear();
	const int nx = g.nx, ny = g.ny, nz = g.nz;
	const int N[3] = { nx, ny, nz };
	const int bb[3] = { bi, bj, bk };
	// узлы-основания рёбер блока: [b·B, b·B + B), у последнего блока по оси — до n включительно
	int n0[3], n1[3], c0[3], c1[3];
	for (int q = 0; q < 3; q++) {
		n0[q] = bb[q] * B;
		n1[q] = n0[q] + B >= N[q] ? N[q] + 1 : n0[q] + B;
		// ячейки вершин: грани рёбер берут ячейки со сдвигом −1..0 от основания
		c0[q] = std::max(0, n0[q] - 1);
		c1[q] = std::min(N[q], n1[q]);
		if (n0[q] > N[q] || c1[q] <= c0[q]) return;
	}
	const int sx = c1[0] - c0[0], sy = c1[1] - c0[1], sz = c1[2] - c0[2];
	std::vector<int> cv((size_t)sx * sy * sz, -1);
	auto cid = [&](int i, int j, int k) { return ((size_t)(j - c0[1]) * sz + (k - c0[2])) * sx + (i - c0[0]); };
	static const int E[12][2] = { { 0, 1 }, { 2, 3 }, { 4, 5 }, { 6, 7 }, { 0, 2 }, { 1, 3 }, { 4, 6 }, { 5, 7 }, { 0, 4 }, { 1, 5 },
		{ 2, 6 }, { 3, 7 } };
	for (int j = c0[1]; j < c1[1]; j++) {
		for (int k = c0[2]; k < c1[2]; k++) {
			for (int i = c0[0]; i < c1[0]; i++) {
				float c[8];
				int m = 0;
				for (int q = 0; q < 8; q++) {
					c[q] = g.at(i + (q & 1), j + ((q >> 2) & 1), k + ((q >> 1) & 1));
					m |= (c[q] > 0 ? 1 : 0) << q;
				}
				if (m == 0 || m == 255) continue;
				// среднее пересечений рёбер (углы: бит 0 — x, бит 1 — z, бит 2 — y)
				float sx = 0, sy = 0, sz = 0;
				int n = 0;
				for (auto &e : E) {
					const float a = c[e[0]], b = c[e[1]];
					if ((a > 0) == (b > 0)) continue;
					const float t = a / (a - b);
					const float ax = e[0] & 1, ay = (e[0] >> 2) & 1, az = (e[0] >> 1) & 1;
					const float bx = e[1] & 1, by = (e[1] >> 2) & 1, bz = (e[1] >> 1) & 1;
					sx += ax + (bx - ax) * t;
					sy += ay + (by - ay) * t;
					sz += az + (bz - az) * t;
					n++;
				}
				const float fx = sx / n, fy = sy / n, fz = sz / n;
				// градиент трилинейной плотности в точке вершины → нормаль наружу (−∇d)
				auto C = [&](int xb, int yb, int zb) { return c[xb | (zb << 1) | (yb << 2)]; };
				const float gx = ((C(1, 0, 0) - C(0, 0, 0)) * (1 - fy) * (1 - fz) + (C(1, 1, 0) - C(0, 1, 0)) * fy * (1 - fz) +
										 (C(1, 0, 1) - C(0, 0, 1)) * (1 - fy) * fz + (C(1, 1, 1) - C(0, 1, 1)) * fy * fz);
				const float gy = ((C(0, 1, 0) - C(0, 0, 0)) * (1 - fx) * (1 - fz) + (C(1, 1, 0) - C(1, 0, 0)) * fx * (1 - fz) +
										 (C(0, 1, 1) - C(0, 0, 1)) * (1 - fx) * fz + (C(1, 1, 1) - C(1, 0, 1)) * fx * fz);
				const float gz = ((C(0, 0, 1) - C(0, 0, 0)) * (1 - fx) * (1 - fy) + (C(1, 0, 1) - C(1, 0, 0)) * fx * (1 - fy) +
										 (C(0, 1, 1) - C(0, 1, 0)) * (1 - fx) * fy + (C(1, 1, 1) - C(1, 1, 0)) * fx * fy);
				float nl = std::sqrt(gx * gx + gy * gy + gz * gz);
				nl = nl > 1e-12f ? 1.0f / nl : 0.0f;
				cv[cid(i, j, k)] = (int)(out.pos.size() / 3);
				out.pos.insert(out.pos.end(), { g.ox + (i + fx) * g.cell, g.oy + (j + fy) * g.cell, g.oz + (k + fz) * g.cell });
				out.nrm.insert(out.nrm.end(), { -gx * nl, -gy * nl, -gz * nl });
			}
		}
	}
	// грани: на ребре решётки со сменой знака — четырёхугольник из 4 ячеек вокруг него
	for (int j = n0[1]; j < n1[1]; j++) {
		for (int k = n0[2]; k < n1[2]; k++) {
			for (int i = n0[0]; i < n1[0]; i++) {
				const float d0 = g.at(i, j, k);
				const bool in0 = d0 > 0;
				for (int ax = 0; ax < 3; ax++) {
					const int i1 = i + (ax == 0), j1 = j + (ax == 1), k1 = k + (ax == 2);
					if (i1 > nx || j1 > ny || k1 > nz) continue;
					if (in0 == (g.at(i1, j1, k1) > 0)) continue;
					// ячейки вокруг ребра (смещения x, y, z), как в sdf_mesh
					static const int Q[3][4][3] = { { { 0, 0, 0 }, { 0, -1, 0 }, { 0, -1, -1 }, { 0, 0, -1 } },
						{ { 0, 0, 0 }, { 0, 0, -1 }, { -1, 0, -1 }, { -1, 0, 0 } },
						{ { 0, 0, 0 }, { -1, 0, 0 }, { -1, -1, 0 }, { 0, -1, 0 } } };
					int v[4];
					bool ok = true;
					for (int q = 0; q < 4; q++) {
						const int ci = i + Q[ax][q][0], cj = j + Q[ax][q][1], ck = k + Q[ax][q][2];
						if (ci < 0 || cj < 0 || ck < 0 || ci >= nx || cj >= ny || ck >= nz) {
							ok = false;
							break;
						}
						v[q] = cv[cid(ci, cj, ck)];
						if (v[q] < 0) {
							ok = false;
							break;
						}
					}
					if (!ok) continue;
					if (skip && skip->heights && skip->mask) {
						bool top = true;
						for (int q = 0; q < 4 && top; q++) {
							const float x = out.pos[(size_t)v[q] * 3], y = out.pos[(size_t)v[q] * 3 + 1], z = out.pos[(size_t)v[q] * 3 + 2];
							const float fx = (x - g.ox) / g.cell, fz = (z - g.oz) / g.cell;
							const int ci = std::clamp((int)std::floor(fx), 0, nx - 1), ck = std::clamp((int)std::floor(fz), 0, nz - 1);
							if (skip->mask[(size_t)ck * nx + ci] >= 0.05f) {
								top = false;
								break;
							}
							const float ax = std::clamp(fx - ci, 0.0f, 1.0f), az = std::clamp(fz - ck, 0.0f, 1.0f);
							const float *hh = skip->heights;
							const int NX = nx + 1;
							const float h = (hh[(size_t)ck * NX + ci] * (1 - ax) + hh[(size_t)ck * NX + ci + 1] * ax) * (1 - az) +
									(hh[(size_t)(ck + 1) * NX + ci] * (1 - ax) + hh[(size_t)(ck + 1) * NX + ci + 1] * ax) * az;
							if (std::fabs(h - y) >= skip->tol) top = false;     // высоты и y — в координатах решётки (origin 0)
						}
						if (top) continue;
					}
					// лицевая сторона — наружу из грунта, обход по часовой (как у Godot)
					if (in0) {
						out.idx.insert(out.idx.end(), { v[0], v[2], v[1], v[0], v[3], v[2] });
					} else {
						out.idx.insert(out.idx.end(), { v[0], v[1], v[2], v[0], v[2], v[3] });
					}
				}
			}
		}
	}
}

void voxel_top_mask(const VoxGrid &g, const std::vector<float> &heights, float tol, int dilate, std::vector<float> &mask) {
	const int nx = g.nx, nz = g.nz, NX = nx + 1;
	std::vector<float> m((size_t)nx * nz, 0.0f);
	for (int k = 0; k < nz; k++) {
		for (int i = 0; i < nx; i++) {
			// по 4 углам ячейки: первый твёрдый сверху (линейно между узлами) против высоты
			float worst = 0;
			for (int q = 0; q < 4; q++) {
				const int ii = i + (q & 1), kk = k + (q >> 1);
				float top = g.oy - 1e9f;
				for (int j = g.ny; j >= 0; j--) {
					const float v = g.at(ii, j, kk);
					if (v > 0) {
						const float above = j < g.ny ? g.at(ii, j + 1, kk) : -1.0f;
						top = g.oy + (j + v / std::max(1e-9f, v - above)) * g.cell;
						break;
					}
				}
				const float h = heights[(size_t)kk * NX + ii];
				// верх выше куска — правок там нет (столбец целиком в грунте) — не отличается
				if (h >= g.oy + g.ny * g.cell) continue;
				worst = std::max(worst, std::fabs(top - h));
			}
			m[(size_t)k * nx + i] = worst > tol ? 1.0f : 0.0f;
		}
	}
	mask = m;
	for (int it = 0; it < dilate; it++) {
		std::vector<float> o = mask;
		for (int k = 0; k < nz; k++) {
			for (int i = 0; i < nx; i++) {
				float v = mask[(size_t)k * nx + i];
				for (int dk = -1; dk <= 1; dk++)
					for (int di = -1; di <= 1; di++) {
						const int a = i + di, b = k + dk;
						if (a >= 0 && b >= 0 && a < nx && b < nz) v = std::max(v, mask[(size_t)b * nx + a]);
					}
				o[(size_t)k * nx + i] = v;
			}
		}
		mask = o;
	}
}

} // namespace terra
