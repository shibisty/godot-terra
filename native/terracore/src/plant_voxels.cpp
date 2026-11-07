#include "plant_voxels.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>
#include <utility>

namespace terra {

namespace {

// клетка: на подробном уровне при выборке a — площадь проекции вдоль осей x, y, z по классам (м²), затем —
// непрозрачность вдоль осей по классам (листья наклонены к небу — сбоку реже, сверху гуще; ствол — сбоку плотнее);
// средние — суммами с весом (вес — площадь в тени: аддитивен между уровнями)
struct VCell {
	float a[4][3] = {};
	float n[3] = { 0, 0, 0 };
	float w = 0, ao = 0;
	float wl = 0, health = 0, lum = 0;
	float wb = 0, young = 0, dead = 0;
	double wg = 0;                 // Σ вес без видимости (средние по месту)
	double p[3] = { 0, 0, 0 };     // Σ вес · точка (от угла сетки) — середина содержимого
	double p2[3] = { 0, 0, 0 };    // Σ вес · точка² по осям — разброс содержимого по осям (ствол — узкое высокое пятно)
};

inline float clamp01(float x) { return x < 0.0f ? 0.0f : (x > 1.0f ? 1.0f : x); }

inline float smooth01(float a, float b, float x) {
	const float t = clamp01((x - a) / std::max(1e-6f, b - a));
	return t * t * (3.0f - 2.0f * t);
}

inline float srgb_lin(float c) { return c <= 0.04045f ? c / 12.92f : std::pow((c + 0.055f) / 1.055f, 2.4f); }

inline uint8_t u8(float v) { return (uint8_t)std::lround(clamp01(v) * 255.0f); }

inline uint32_t part1by2(uint32_t x) {
	x &= 0x3ff;
	x = (x | (x << 16)) & 0x030000FF;
	x = (x | (x << 8)) & 0x0300F00F;
	x = (x | (x << 4)) & 0x030C30C3;
	x = (x | (x << 2)) & 0x09249249;
	return x;
}

inline uint32_t morton3(int x, int y, int z) {
	return part1by2((uint32_t)x) | (part1by2((uint32_t)y) << 1) | (part1by2((uint32_t)z) << 2);
}

// октаэдрическая упаковка единичной нормали → [-1, 1]²
inline void oct_encode(float x, float y, float z, float &u, float &v) {
	const float s = std::fabs(x) + std::fabs(y) + std::fabs(z);
	if (s < 1e-9f) {
		u = 0.0f;
		v = 0.0f;
		return;
	}
	x /= s;
	y /= s;
	z /= s;
	if (z >= 0.0f) {
		u = x;
		v = y;
	} else {
		u = (1.0f - std::fabs(y)) * (x >= 0.0f ? 1.0f : -1.0f);
		v = (1.0f - std::fabs(x)) * (y >= 0.0f ? 1.0f : -1.0f);
	}
}

struct Grid {
	int d[3] = { 1, 1, 1 };
	float cell = 1.0f;
	std::vector<VCell> c;
	std::vector<float> vis;        // пропускание снаружи до клетки (лучшее из 6 направлений) — emit
	size_t id(int x, int y, int z) const { return ((size_t)z * d[1] + y) * d[0] + x; }
};

// дочерние 8 → родитель: непрозрачность класса — покрытие проекции сохраняется (по каждой оси — среднее по 4 столбикам
// из двух клеток 1 − (1 − a)(1 − b), затем среднее трёх осей); место (середина, разброс) — суммами; цвет, нормаль,
// затенение — суммами с весом видимости дочерней клетки снаружи (грубый воксель — цвета того, что видно, а не нутра)
Grid aggregate(const Grid &f) {
	Grid g;
	for (int a = 0; a < 3; a++) g.d[a] = (f.d[a] + 1) / 2;
	g.cell = f.cell * 2.0f;
	g.c.assign((size_t)g.d[0] * g.d[1] * g.d[2], VCell());
	static const VCell zero;
	for (int Z = 0; Z < g.d[2]; Z++)
		for (int Y = 0; Y < g.d[1]; Y++)
			for (int X = 0; X < g.d[0]; X++) {
				const VCell *ch[2][2][2];
				bool any = false;
				for (int k = 0; k < 2; k++)
					for (int j = 0; j < 2; j++)
						for (int i = 0; i < 2; i++) {
							const int x = 2 * X + i, y = 2 * Y + j, z = 2 * Z + k;
							const bool in = x < f.d[0] && y < f.d[1] && z < f.d[2];
							ch[i][j][k] = in ? &f.c[f.id(x, y, z)] : &zero;
							if (in && ch[i][j][k]->w > 0.0f) any = true;
						}
				if (!any) continue;
				VCell &o = g.c[g.id(X, Y, Z)];
				for (int cl = 0; cl < 4; cl++) {
					float sx = 0.0f, sy = 0.0f, sz = 0.0f;
					for (int u = 0; u < 2; u++)
						for (int v = 0; v < 2; v++) {
							sx += 1.0f - (1.0f - ch[0][u][v]->a[cl][0]) * (1.0f - ch[1][u][v]->a[cl][0]);
							sy += 1.0f - (1.0f - ch[u][0][v]->a[cl][1]) * (1.0f - ch[u][1][v]->a[cl][1]);
							sz += 1.0f - (1.0f - ch[u][v][0]->a[cl][2]) * (1.0f - ch[u][v][1]->a[cl][2]);
						}
					o.a[cl][0] = sx * 0.25f;
					o.a[cl][1] = sy * 0.25f;
					o.a[cl][2] = sz * 0.25f;
				}
				for (int k = 0; k < 2; k++)
					for (int j = 0; j < 2; j++)
						for (int i = 0; i < 2; i++) {
							const VCell &q = *ch[i][j][k];
							if (q.w <= 0.0f) continue;
							const int x = 2 * X + i, y = 2 * Y + j, z = 2 * Z + k;
							const float v = f.vis.empty() ? 1.0f : std::max(0.05f, f.vis[f.id(x, y, z)]);
							for (int a = 0; a < 3; a++) {
								o.n[a] += q.n[a] * v;
								o.p[a] += q.p[a];
								o.p2[a] += q.p2[a];
							}
							o.wg += q.wg;
							o.w += q.w * v;
							o.ao += q.ao * v;
							o.wl += q.wl * v;
							o.health += q.health * v;
							o.lum += q.lum * v;
							o.wb += q.wb * v;
							o.young += q.young * v;
							o.dead += q.dead * v;
						}
			}
	return g;
}

inline float alpha_all(const VCell &c, int ax) {
	return 1.0f - (1.0f - c.a[0][ax]) * (1.0f - c.a[1][ax]) * (1.0f - c.a[2][ax]) * (1.0f - c.a[3][ax]);
}

inline float alpha_mean(const VCell &c, int cl) {
	return (c.a[cl][0] + c.a[cl][1] + c.a[cl][2]) * (1.0f / 3.0f);
}

// уровень → список вокселей (порядок Мортона), покрытие проекции, отсечение внутренних
void emit(Grid &g, const VoxParams &p, VoxLevel &L) {
	for (int a = 0; a < 3; a++) L.dims[a] = g.d[a];
	L.cell = g.cell;
	const size_t N = g.c.size();
	std::vector<float> at(N);
	g.vis.assign(N, 0.0f);
	std::vector<float> &vis = g.vis;
	for (size_t i = 0; i < N; i++) {
		const VCell &c = g.c[i];
		at[i] = (alpha_all(c, 0) + alpha_all(c, 1) + alpha_all(c, 2)) * (1.0f / 3.0f);
	}
	// по осям: покрытие проекции (столбики) и пропускание снаружи до клетки (с обеих сторон)
	const int D[3] = { g.d[0], g.d[1], g.d[2] };
	const double face = (double)g.cell * g.cell;
	for (int ax = 0; ax < 3; ax++) {
		const int u = (ax + 1) % 3, v = (ax + 2) % 3;
		double cov = 0.0;
		for (int b = 0; b < D[v]; b++)
			for (int a = 0; a < D[u]; a++) {
				int q[3];
				q[u] = a;
				q[v] = b;
				double T = 1.0;
				float t = 1.0f;
				for (int s = 0; s < D[ax]; s++) {
					q[ax] = s;
					const size_t i = g.id(q[0], q[1], q[2]);
					const VCell &c = g.c[i];
					T *= 1.0 - alpha_all(c, ax);
					vis[i] = std::max(vis[i], t);
					t *= (1.0f - c.a[0][ax]) * (1.0f - (p.cull_leaves ? c.a[1][ax] : 0.0f)) * (1.0f - c.a[3][ax]);
				}
				t = 1.0f;
				for (int s = D[ax] - 1; s >= 0; s--) {
					q[ax] = s;
					const size_t i = g.id(q[0], q[1], q[2]);
					const VCell &c = g.c[i];
					vis[i] = std::max(vis[i], t);
					t *= (1.0f - c.a[0][ax]) * (1.0f - (p.cull_leaves ? c.a[1][ax] : 0.0f)) * (1.0f - c.a[3][ax]);
				}
				cov += 1.0 - T;
			}
		L.cover[ax] = cov * face;
	}
	std::vector<std::pair<uint32_t, uint32_t>> keep;
	const int B[3] = { (D[0] + 3) / 4, (D[1] + 3) / 4, (D[2] + 3) / 4 };
	std::vector<uint8_t> brick((size_t)B[0] * B[1] * B[2], 0);
	for (int z = 0; z < D[2]; z++)
		for (int y = 0; y < D[1]; y++)
			for (int x = 0; x < D[0]; x++) {
				const size_t i = g.id(x, y, z);
				if (at[i] < 0.5f / 255.0f || g.c[i].w <= 0.0f) continue;
				if (p.cull > 0.0f && vis[i] < p.cull) {
					L.culled++;
					continue;
				}
				keep.push_back({ morton3(x, y, z), (uint32_t)i });
				brick[((size_t)(z >> 2) * B[1] + (y >> 2)) * B[0] + (x >> 2)] = 1;
			}
	std::sort(keep.begin(), keep.end());
	for (uint8_t b : brick) L.bricks += b;
	L.count = (int)keep.size();
	L.data.assign(keep.size() * VOX_BYTES, 0);
	for (size_t k = 0; k < keep.size(); k++) {
		const size_t i = keep[k].second;
		const VCell &c = g.c[i];
		const int x = (int)(i % D[0]), y = (int)((i / D[0]) % D[1]), z = (int)(i / ((size_t)D[0] * D[1]));
		uint8_t *o = &L.data[k * VOX_BYTES];
		o[0] = (uint8_t)x;
		o[1] = (uint8_t)y;
		o[2] = (uint8_t)z;
		const float iw = c.w > 0.0f ? 1.0f / c.w : 0.0f;
		o[3] = u8(c.ao * iw);
		for (int cl = 0; cl < 4; cl++) o[4 + cl] = u8(alpha_mean(c, cl));
		// направленность: толща вдоль оси / средняя (вид сбоку и сверху — разная плотность), / 3
		float tx[3], tm = 0.0f;
		for (int a = 0; a < 3; a++) {
			tx[a] = -std::log(1.0f - std::min(0.999f, alpha_all(c, a)));
			tm += tx[a] * (1.0f / 3.0f);
		}
		for (int a = 0; a < 3; a++) o[20 + a] = u8(tm > 1e-6f ? tx[a] / tm / 3.0f : 1.0f / 3.0f);
		o[23] = 0;
		const float nx = c.n[0] * iw, ny = c.n[1] * iw, nz = c.n[2] * iw;
		const float R = std::sqrt(nx * nx + ny * ny + nz * nz);
		float ou = 0.0f, ov = 0.0f;
		oct_encode(nx, ny, nz, ou, ov);
		o[8] = u8(ou * 0.5f + 0.5f);
		o[9] = u8(ov * 0.5f + 0.5f);
		o[10] = u8(R);
		o[11] = u8(c.wl > 0.0f ? c.health / c.wl : 1.0f);
		o[12] = u8(c.wl > 0.0f ? c.lum / c.wl : 0.35f);
		const int yb = (int)std::lround(clamp01(c.wb > 0.0f ? c.young / c.wb : 0.0f) * 15.0f);
		const int db = (int)std::lround(clamp01(c.wb > 0.0f ? c.dead / c.wb : 0.0f) * 15.0f);
		o[13] = (uint8_t)(yb | (db << 4));
		// середина содержимого (сдвиг от середины клетки + 0.5, доля клетки) и разброс по осям (СКО / 0.5 клетки)
		const float ic = 1.0f / g.cell;
		const double ig = c.wg > 0.0 ? 1.0 / c.wg : 0.0;
		const int sx[3] = { 14, 15, 19 };
		for (int a = 0; a < 3; a++) {
			const double m = c.p[a] * ig;
			const int q = a == 0 ? x : (a == 1 ? y : z);
			o[16 + a] = u8((float)(m * ic) - (q + 0.5f) + 0.5f);
			const double var = std::max(0.0, c.p2[a] * ig - m * m);
			o[sx[a]] = u8((float)std::sqrt(var) * ic / 0.5f);
		}
	}
}

} // namespace

void plant_voxelize(const std::vector<VoxSurface> &S, const VoxParams &p, VoxResult &out) {
	out = VoxResult();
	const float inf = std::numeric_limits<float>::infinity();
	float mn[3] = { inf, inf, inf }, mx[3] = { -inf, -inf, -inf };
	for (const VoxSurface &s : S) {
		if (s.pos == nullptr || s.idx == nullptr) continue;
		for (size_t i = 0; i < s.nidx; i++) {
			const int32_t v = s.idx[i];
			if (v < 0 || (size_t)v >= s.verts) continue;
			for (int a = 0; a < 3; a++) {
				mn[a] = std::min(mn[a], s.pos[3 * v + a]);
				mx[a] = std::max(mx[a], s.pos[3 * v + a]);
			}
		}
	}
	if (!(mn[0] <= mx[0])) return;
	// под землёй (корни, концы свисающих лап) не видно — сетка с y_min
	mn[1] = std::max(mn[1], p.y_min);
	if (!(mn[1] < mx[1])) return;
	const int res = std::max(2, std::min(256, p.res));
	float E = 1e-4f;
	for (int a = 0; a < 3; a++) E = std::max(E, mx[a] - mn[a]);
	Grid g;
	g.cell = E / res * 1.0001f;
	for (int a = 0; a < 3; a++) {
		g.d[a] = std::max(1, std::min(res, (int)std::ceil((mx[a] - mn[a]) / g.cell - 1e-4f)));
		out.origin[a] = 0.5f * (mn[a] + mx[a]) - 0.5f * g.d[a] * g.cell;
	}
	g.c.assign((size_t)g.d[0] * g.d[1] * g.d[2], VCell());
	const float inv = 1.0f / g.cell;
	for (const VoxSurface &s : S) {
		if (s.pos == nullptr || s.idx == nullptr) continue;
		const bool tex = s.atlas != nullptr && s.aw > 0 && s.ah > 0;
		// проекция вдоль оси: карточка (две стороны) — A·|n|, замкнутое тело — половина (видна сторона к оси)
		const float pk = tex ? 1.0f : 0.5f;
		const int kind = std::max(0, std::min(3, s.kind));
		for (size_t t = 0; t + 2 < s.nidx; t += 3) {
			const int32_t I[3] = { s.idx[t], s.idx[t + 1], s.idx[t + 2] };
			if (I[0] < 0 || I[1] < 0 || I[2] < 0 || (size_t)I[0] >= s.verts || (size_t)I[1] >= s.verts ||
					(size_t)I[2] >= s.verts)
				continue;
			const float *P[3] = { s.pos + 3 * I[0], s.pos + 3 * I[1], s.pos + 3 * I[2] };
			const float e1[3] = { P[1][0] - P[0][0], P[1][1] - P[0][1], P[1][2] - P[0][2] };
			const float e2[3] = { P[2][0] - P[0][0], P[2][1] - P[0][1], P[2][2] - P[0][2] };
			const float cx = e1[1] * e2[2] - e1[2] * e2[1], cy = e1[2] * e2[0] - e1[0] * e2[2], cz = e1[0] * e2[1] - e1[1] * e2[0];
			const float A = 0.5f * std::sqrt(cx * cx + cy * cy + cz * cz);
			if (!(A > 1e-12f)) continue;
			const float ia = 0.5f / A;
			const float ng[3] = { std::fabs(cx) * ia * pk, std::fabs(cy) * ia * pk, std::fabs(cz) * ia * pk };
			int m = (int)std::ceil(std::sqrt(A * inv * inv * p.spp));
			m = std::max(tex ? 4 : 1, std::min(256, m));
			const float wA = A / (float)(m * m);
			// барицентрическая сетка m × m: середины m² треугольников (вверх и вниз) — равномерно и без случайности
			for (int a = 0; a < m; a++)
				for (int b = 0; a + b < m; b++)
					for (int up = 0; up < 2; up++) {
						if (up == 1 && a + b > m - 2) continue;
						const float o = up ? 2.0f / 3.0f : 1.0f / 3.0f;
						const float f1 = (a + o) / m, f2 = (b + o) / m, f0 = 1.0f - f1 - f2;
						float uvx = 0.0f, uvy = 0.0f;
						if (s.uv != nullptr) {
							uvx = f0 * s.uv[2 * I[0]] + f1 * s.uv[2 * I[1]] + f2 * s.uv[2 * I[2]];
							uvy = f0 * s.uv[2 * I[0] + 1] + f1 * s.uv[2 * I[1] + 1] + f2 * s.uv[2 * I[2] + 1];
						}
						float lum = 0.35f;
						if (tex) {
							const int tx = std::max(0, std::min(s.aw - 1, (int)std::floor(uvx * s.aw)));
							const int ty = std::max(0, std::min(s.ah - 1, (int)std::floor(uvy * s.ah)));
							const uint8_t *px = s.atlas + 4 * ((size_t)ty * s.aw + tx);
							if (px[3] < 128) continue;
							lum = 0.3f * srgb_lin(px[0] / 255.0f) + 0.55f * srgb_lin(px[1] / 255.0f) + 0.15f * srgb_lin(px[2] / 255.0f);
						}
						if (f0 * P[0][1] + f1 * P[1][1] + f2 * P[2][1] < p.y_min) continue;
						int q[3];
						for (int k = 0; k < 3; k++) {
							const float x = f0 * P[0][k] + f1 * P[1][k] + f2 * P[2][k];
							q[k] = std::max(0, std::min(g.d[k] - 1, (int)std::floor((x - out.origin[k]) * inv)));
						}
						float n[3] = { 0.0f, 1.0f, 0.0f };
						if (s.nrm != nullptr) {
							float l2 = 0.0f;
							for (int k = 0; k < 3; k++) {
								n[k] = f0 * s.nrm[3 * I[0] + k] + f1 * s.nrm[3 * I[1] + k] + f2 * s.nrm[3 * I[2] + k];
								l2 += n[k] * n[k];
							}
							const float il = l2 > 1e-12f ? 1.0f / std::sqrt(l2) : 0.0f;
							for (int k = 0; k < 3; k++) n[k] *= il;
						}
						float cb = 1.0f, ca = 1.0f;
						if (s.col != nullptr) {
							cb = f0 * s.col[4 * I[0] + 2] + f1 * s.col[4 * I[1] + 2] + f2 * s.col[4 * I[2] + 2];
							ca = f0 * s.col[4 * I[0] + 3] + f1 * s.col[4 * I[1] + 3] + f2 * s.col[4 * I[2] + 3];
						}
						const float w = s.g * wA;
						VCell &c = g.c[g.id(q[0], q[1], q[2])];
						for (int k = 0; k < 3; k++) {
							const double x = f0 * P[0][k] + f1 * P[1][k] + f2 * P[2][k] - out.origin[k];
							c.p[k] += w * x;
							c.p2[k] += w * x * x;
						}
						c.wg += w;
						for (int k = 0; k < 3; k++) c.a[kind][k] += wA * ng[k];
						for (int k = 0; k < 3; k++) c.n[k] += w * n[k];
						c.w += w;
						c.ao += w * clamp01(ca);
						if (kind == 1) {
							c.wl += w;
							c.health += w * clamp01(cb);
							c.lum += w * lum;
						} else if (kind == 0) {
							c.wb += w;
							c.young += w * (1.0f - smooth01(p.young_r0, p.young_r1, uvx));
							c.dead += w * clamp01(cb);
						}
						out.area[kind] += wA;
						out.samples++;
					}
		}
	}
	// площадь в тени → непрозрачность: листва и цветы (облако мелких карточек) — Бер — Ламберт 1 − exp(−площадь / грань);
	// кора и плоды (сплошные тела) — доля грани в тени, не больше 1
	const float k0 = inv * inv;
	for (VCell &c : g.c)
		for (int cl = 0; cl < 4; cl++)
			for (int k = 0; k < 3; k++)
				c.a[cl][k] = (cl == 0 || cl == 3) ? std::min(1.0f, c.a[cl][k] * k0) : 1.0f - std::exp(-c.a[cl][k] * k0);
	const int nl = std::max(1, std::min(8, p.levels));
	out.levels.resize(nl);
	for (int L = 0; L < nl; L++) {
		if (L > 0) g = aggregate(g);
		emit(g, p, out.levels[L]);
	}
}

} // namespace terra
