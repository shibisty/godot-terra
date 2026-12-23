// terracore: воксельный кусок рельефа. См. voxel_chunk.h.
#include "voxel_chunk.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>
#include <thread>
#include <utility>
#include <vector>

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
		case 4: {
			// усечённый конус a → b (радиусы r, r2) — точное расстояние, I. Quilez «distance functions», sdCappedCone
			// (произвольные концы), iquilezles.org/articles/distfunctions, MIT
			const float bx = o.b[0] - o.a[0], by = o.b[1] - o.a[1], bz = o.b[2] - o.a[2];
			const float px = x - o.a[0], py = y - o.a[1], pz = z - o.a[2];
			const float baba = std::max(1e-8f, bx * bx + by * by + bz * bz);
			const float papa = px * px + py * py + pz * pz;
			const float paba = (px * bx + py * by + pz * bz) / baba;
			const float ra = o.r, rb = o.r2, rba = rb - ra;
			const float xx = std::sqrt(std::max(0.0f, papa - paba * paba * baba));
			const float cax = std::max(0.0f, xx - (paba < 0.5f ? ra : rb));
			const float cay = std::fabs(paba - 0.5f) - 0.5f;
			const float k = rba * rba + baba;
			const float f = std::clamp((rba * (xx - ra) + paba * baba) / k, 0.0f, 1.0f);
			const float cbx = xx - ra - f * rba;
			const float cby = paba - f;
			const float sg = (cbx < 0.0f && cay < 0.0f) ? -1.0f : 1.0f;
			return sg * std::sqrt(std::min(cax * cax + cay * cay * baba, cbx * cbx + cby * cby * baba));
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
void voxel_band(VoxGrid &g, float band) {
	if (!(band > 0.0f)) return;
	const float s = 32767.0f / band, inv = band / 32767.0f;
	const int NX = g.nx + 1, NY = g.ny + 1, NZ = g.nz + 1;
	par_rows(NY, [&](int j) {
		float *row = g.d.data() + (size_t)j * NZ * NX;
		for (int e = 0; e < NX * NZ; e++) row[e] = (float)std::lround(std::clamp(row[e], -band, band) * s) * inv;
	});
}

// op 5: сдвиг верха столбца в узле (i, k) решётки, чей верх сейчас на высоте T; NaN — столбец не трогать.
//
// Поле Δ задано в отсчётах тайлов (шаг fstep ячеек); в узлах между ними Δ — билинейно: кисть, которая прибавляет
// («Поднять», «Шум», «Штамп»), даёт гладкое по месту Δ, и узел у отвесной стенки получает ровно то, что получил бы
// на обычном рельефе.
// Кисти, которые тянут высоты к цели («Выровнять», «Задать высоту», «Террасы»), сжимают перепады между отсчётами, а
// верх объёма между отсчётами — не билинейная поверхность тайлов (у отвесной стенки узел лежит либо на площадке,
// либо на дне). Для них вызывающий передаёт base — высоты тайлов до правки в тех же отсчётах: во сколько раз сжался
// перепад в клетке отсчётов (k = сумма |H′i − H′j| / сумма |Hi − Hj| по парам углов, не больше 1), во столько же
// сжимается отличие верха узла от билинейной поверхности отсчётов: T′ = B′ + k·(T − B). Без этого «Выровнять» над
// ямой оставляло между отсчётами прежний рельеф (проба 22.12: ±4 м при яме 8 м).
static inline float op5_shift(const VoxOp &o, const VoxGrid &g, int i, int k, float T) {
	const float qnan = std::numeric_limits<float>::quiet_NaN();
	if (o.fstep <= 1) {
		const int fi = i + (int)std::lround((g.ox - o.fx0) / g.cell), fk = k + (int)std::lround((g.oz - o.fz0) / g.cell);
		if (fi < 0 || fk < 0 || fi >= o.fnx || fk >= o.fnz) return qnan;
		return o.field[(size_t)fk * o.fnx + fi];
	}
	const float st = g.cell * o.fstep;
	const float u = (g.ox + i * g.cell - o.fx0) / st, v = (g.oz + k * g.cell - o.fz0) / st;
	if (u < -1e-4f || v < -1e-4f || u > o.fnx - 1 + 1e-4f || v > o.fnz - 1 + 1e-4f) return qnan;
	const int iu = std::clamp((int)std::floor(u + 1e-4f), 0, std::max(0, o.fnx - 2)), iv = std::clamp((int)std::floor(v + 1e-4f), 0, std::max(0, o.fnz - 2));
	float tu = std::clamp(u - iu, 0.0f, 1.0f), tv = std::clamp(v - iv, 0.0f, 1.0f);
	if (tu < 1e-3f) tu = 0.0f;
	if (tv < 1e-3f) tv = 0.0f;
	const int iu1 = std::min(iu + 1, o.fnx - 1), iv1 = std::min(iv + 1, o.fnz - 1);
	const size_t id[4] = { (size_t)iv * o.fnx + iu, (size_t)iv * o.fnx + iu1, (size_t)iv1 * o.fnx + iu, (size_t)iv1 * o.fnx + iu1 };
	const float bw[4] = { (1.0f - tu) * (1.0f - tv), tu * (1.0f - tv), (1.0f - tu) * tv, tu * tv };
	const float dlt = bw[0] * o.field[id[0]] + bw[1] * o.field[id[1]] + bw[2] * o.field[id[2]] + bw[3] * o.field[id[3]];
	if (dlt != dlt || (int64_t)o.base.size() != (int64_t)o.fnx * o.fnz || T != T) {
		return dlt;                 // NaN в любом из четырёх отсчётов — NaN
	}
	// сжатие перепадов: по клеткам отсчётов, к которым относится узел (на линии отсчётов — обе соседние)
	auto quad_k = [&](int qx, int qz) -> float {
		if (qx < 0 || qz < 0 || qx > o.fnx - 2 || qz > o.fnz - 2) return 1.0f;
		const size_t q[4] = { (size_t)qz * o.fnx + qx, (size_t)qz * o.fnx + qx + 1, (size_t)(qz + 1) * o.fnx + qx, (size_t)(qz + 1) * o.fnx + qx + 1 };
		float num = 0.0f, den = 0.0f;
		for (int a = 0; a < 4; a++) {
			for (int b = a + 1; b < 4; b++) {
				const float h0 = o.base[q[a]] - o.base[q[b]];
				const float h1 = h0 + o.field[q[a]] - o.field[q[b]];
				if (h0 != h0 || h1 != h1) return 1.0f;
				den += std::fabs(h0);
				num += std::fabs(h1);
			}
		}
		if (den < 0.05f) return 1.0f;
		return std::clamp(num / den, 0.0f, 1.0f);
	};
	float kq = quad_k(iu, iv);
	if (tu == 0.0f) kq = std::min(kq, quad_k(iu - 1, iv));
	if (tv == 0.0f) kq = std::min(kq, quad_k(iu, iv - 1));
	if (tu == 0.0f && tv == 0.0f) kq = std::min(kq, quad_k(iu - 1, iv - 1));
	if (kq >= 1.0f) return dlt;
	const float b0 = bw[0] * o.base[id[0]] + bw[1] * o.base[id[1]] + bw[2] * o.base[id[2]] + bw[3] * o.base[id[3]];
	if (b0 != b0) return dlt;
	return dlt + (kq - 1.0f) * (T - b0);
}

bool voxel_op_nodes(const VoxOp &o, const VoxGrid &g, int i0[3], int i1[3]) {
	const int NX = g.nx + 1, NY = g.ny + 1, NZ = g.nz + 1;
	if (o.op == 6) {
		// столбцы с Δ листа; по высоте — лист ± сдвиг ± полоса
		if (o.fnx <= 0 || o.fnz <= 0 || (int64_t)o.field.size() != (int64_t)o.fnx * o.fnz || o.base.size() != o.field.size()) return false;
		const int di = (int)std::lround((g.ox - o.fx0) / g.cell), dk = (int)std::lround((g.oz - o.fz0) / g.cell);
		int a0 = NX, a1 = -1, c0 = NZ, c1 = -1;
		float y0 = 1.0e30f, y1 = -1.0e30f;
		for (int k = 0; k < NZ; k++) {
			const int fk = k + dk;
			if (fk < 0 || fk >= o.fnz) continue;
			for (int i = 0; i < NX; i++) {
				const int fi = i + di;
				if (fi < 0 || fi >= o.fnx) continue;
				const float f = o.field[(size_t)fk * o.fnx + fi], sh = o.base[(size_t)fk * o.fnx + fi];
				if (f != f || sh != sh || std::fabs(f) < 1e-5f) continue;
				a0 = std::min(a0, i);
				a1 = std::max(a1, i);
				c0 = std::min(c0, k);
				c1 = std::max(c1, k);
				y0 = std::min(y0, std::min(sh, sh + f));
				y1 = std::max(y1, std::max(sh, sh + f));
			}
		}
		if (a1 < a0) return false;
		i0[0] = a0;
		i1[0] = a1;
		i0[2] = c0;
		i1[2] = c1;
		i0[1] = std::max(0, (int)std::floor((y0 - g.oy) / g.cell) - 6);
		i1[1] = std::min(NY - 1, (int)std::ceil((y1 - g.oy) / g.cell) + 6);
		return i0[1] <= i1[1];
	}
	if (o.op == 5) {
		// столбцы с Δ (все узлы по высоте)
		if (o.fnx <= 0 || o.fnz <= 0 || (int64_t)o.field.size() != (int64_t)o.fnx * o.fnz) return false;
		int a0 = NX, a1 = -1, c0 = NZ, c1 = -1;
		if (o.fstep > 1) {
			// отсчёты с Δ ≠ 0 и клетки отсчётов вокруг них → узлы
			int fa0 = o.fnx, fa1 = -1, fc0 = o.fnz, fc1 = -1;
			for (int fk = 0; fk < o.fnz; fk++) {
				for (int fi = 0; fi < o.fnx; fi++) {
					const float f = o.field[(size_t)fk * o.fnx + fi];
					if (f != f || std::fabs(f) < 1e-5f) continue;
					fa0 = std::min(fa0, fi);
					fa1 = std::max(fa1, fi);
					fc0 = std::min(fc0, fk);
					fc1 = std::max(fc1, fk);
				}
			}
			if (fa1 < fa0) return false;
			const float st = g.cell * o.fstep;
			a0 = (int)std::floor((o.fx0 + (fa0 - 1) * st - g.ox) / g.cell);
			a1 = (int)std::ceil((o.fx0 + (fa1 + 1) * st - g.ox) / g.cell);
			c0 = (int)std::floor((o.fz0 + (fc0 - 1) * st - g.oz) / g.cell);
			c1 = (int)std::ceil((o.fz0 + (fc1 + 1) * st - g.oz) / g.cell);
			if (a1 < 0 || c1 < 0 || a0 > NX - 1 || c0 > NZ - 1) return false;
			a0 = std::max(a0, 0);
			c0 = std::max(c0, 0);
			a1 = std::min(a1, NX - 1);
			c1 = std::min(c1, NZ - 1);
		}
		for (int k = 0; o.fstep <= 1 && k < NZ; k++) {
			for (int i = 0; i < NX; i++) {
				const float f = op5_shift(o, g, i, k, std::numeric_limits<float>::quiet_NaN());
				if (f != f || std::fabs(f) < 1e-5f) continue;
				a0 = std::min(a0, i);
				a1 = std::max(a1, i);
				c0 = std::min(c0, k);
				c1 = std::max(c1, k);
			}
		}
		if (a1 < a0) return false;
		i0[0] = std::max(0, a0 - 1);
		i1[0] = std::min(NX - 1, a1 + 1);
		i0[1] = 0;
		i1[1] = NY - 1;
		i0[2] = std::max(0, c0 - 1);
		i1[2] = std::min(NZ - 1, c1 + 1);
		return true;
	}
	if (o.op == 3) {
		i0[0] = i0[1] = i0[2] = 0;
		i1[0] = NX - 1;
		i1[1] = NY - 1;
		i1[2] = NZ - 1;
		return true;
	}
	const float m = o.smooth + 2.0f * o.rough + g.cell;
	float lo[3], hi[3];
	for (int q = 0; q < 3; q++) {
		if (o.shape == 1 || o.shape == 3 || o.shape == 4) {
			const float rr = o.shape == 3 ? o.r * 1.25f : (o.shape == 4 ? std::max(o.r, o.r2) : o.r);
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
	if (o.op == 3) {
		if (o.fnx <= 0 || o.fnz <= 0 || (int64_t)o.field.size() != (int64_t)o.fnx * o.fnz) return;
		const int di = (int)std::lround((g.ox - o.fx0) / g.cell), dk = (int)std::lround((g.oz - o.fz0) / g.cell);
		for (int k = 0; k < NZ; k++) {
			const int fk = k + dk;
			if (fk < 0 || fk >= o.fnz) continue;
			for (int i = 0; i < NX; i++) {
				const int fi = i + di;
				if (fi < 0 || fi >= o.fnx) continue;
				const float f = o.field[(size_t)fk * o.fnx + fi];
				if (f != f) continue;
				for (int j = 0; j < NY; j++) g.d[((size_t)j * NZ + k) * NX + i] = f - (g.oy + j * g.cell);
			}
		}
		return;
	}
	if (o.op == 6) {
		// V4 (23.12.2026): «лист по разнице высот» — пол или потолок полости. Кисть рельефа посчитала новую высоту
		// листа: base — нынешняя высота листа S в узлах решётки (voxel_sheet), field — разница Δ (м), NaN — не трогать;
		// shape: 0 — пол (грунт снизу), 1 — потолок (грунт сверху). Столбец обходится от грунта листа в воздух полости:
		// q = 0 — последний узел грунта, q = 1 — первый узел воздуха; t — координата «наружу из грунта» (пол: y,
		// потолок: −y). Профиль, как у op 5, — с уклоном столбца: P(t) = g·(T − t). Лист сдвигается на Δt:
		//  в воздух (пол вверх, потолок вниз) — воздух до нового листа становится грунтом, не дальше встречной
		//  поверхности полости (столбец закрывается); в грунт (пол вниз, потолок вверх) — срез до нового листа, не
		//  ближе ячейки к другой полости за слоем грунта и к краю решётки. Переход ставится точно в новом листе.
		// Соседние столбцы не трогаются (боковых стенок, как у op 5, нет: поле кисти гладкое; у стенки тоннеля лист
		// кончается).
		if (o.fnx <= 0 || o.fnz <= 0 || (int64_t)o.field.size() != (int64_t)o.fnx * o.fnz || o.base.size() != o.field.size()) return;
		const float h = g.cell, band = 4.0f * g.cell, tiny = 1.0e-4f * g.cell, eps = 0.1f * g.cell;
		const float GMIN = 0.35f, GMAX = 1.5f;
		const int di = (int)std::lround((g.ox - o.fx0) / g.cell), dk = (int)std::lround((g.oz - o.fz0) / g.cell);
		const bool ceil_kind = o.shape == 1;
		const int sgn = ceil_kind ? -1 : 1;
		par_rows(NZ, [&](int k) {
			const int fk = k + dk;
			if (fk < 0 || fk >= o.fnz) return;
			for (int i = 0; i < NX; i++) {
				const int fi = i + di;
				if (fi < 0 || fi >= o.fnx) continue;
				const float f = o.field[(size_t)fk * o.fnx + fi], S = o.base[(size_t)fk * o.fnx + fi];
				if (f != f || S != S || std::fabs(f) < 1e-5f) continue;
				auto Dj = [&](int j) -> float & { return g.d[((size_t)j * NZ + k) * NX + i]; };
				// переход листа у высоты S: пол — грунт j, воздух j + 1; потолок — воздух j, грунт j + 1
				const int jg = (int)std::floor((S - g.oy) / h);
				int js = -1;                               // последний узел грунта у листа
				for (int c = 0; c < 3 && js < 0; c++) {
					const int j = jg + (c == 0 ? 0 : (c == 1 ? -1 : 1));
					if (j < 0 || j + 1 > NY - 1) continue;
					if (!ceil_kind && Dj(j) > 0.0f && !(Dj(j + 1) > 0.0f)) js = j;
					if (ceil_kind && !(Dj(j) > 0.0f) && Dj(j + 1) > 0.0f) js = j + 1;
				}
				if (js < 0) continue;
				// q — шаги от js в воздух
				auto J = [&](int q) -> int { return js + sgn * q; };
				auto ok = [&](int q) -> bool { const int j = J(q); return j >= 0 && j <= NY - 1; };
				auto D = [&](int q) -> float & { return Dj(J(q)); };
				auto Tq = [&](int q) -> float { return (float)q * h; };     // t относительно узла js
				const float d0 = D(0), d1 = D(1);
				const float T = h * d0 / (d0 - d1);                          // лист: 0 … h от js
				const float gt = std::clamp((d0 - d1) / h, GMIN, GMAX);
				// воздух полости: до встречного грунта (qa — последний узел воздуха)
				int qa = 1;
				while (ok(qa + 1) && !(D(qa + 1) > 0.0f)) qa++;
				const bool opp = ok(qa + 1);                                // за воздухом — встречная поверхность
				// слой грунта под листом: до другой полости или края решётки (qs — последний узел грунта, ≤ 0)
				int qs = 0;
				while (ok(qs - 1) && D(qs - 1) > 0.0f) qs--;
				const bool other = ok(qs - 1);                              // за слоем — другая полость (или верх земли)
				float T2 = T + (float)sgn * f;
				if (T2 > T) {
					// лист — в воздух: не дальше встречной поверхности
					float lim = Tq(qa) + 0.999f * h;
					if (opp) {
						const float a = D(qa), b = D(qa + 1);
						lim = Tq(qa) + h * (-a) / (b - a);
					} else {
						lim = Tq(qa) - 0.25f * h;                           // край решётки — не доходить
					}
					const bool close = opp && T2 >= lim - tiny;
					T2 = std::min(T2, lim);
					// грунт у листа, лежащий на профиле, — к новому профилю
					for (int q = std::max(qs, -4); q <= 0; q++) {
						const float vert = std::min(gt * (T - Tq(q)), band);
						if (D(q) >= vert - eps) D(q) = std::max(D(q), std::min(gt * (T2 - Tq(q)), band));
					}
					int m = 0;
					for (int q = 1; q <= qa; q++) {
						const float v = gt * (T2 - Tq(q));
						if (!(v > tiny) && !close) break;
						D(q) = std::min(std::max(v, tiny), band);
						m = q;
					}
					if (!close && m < qa) {
						const float a = T2 - Tq(m), b = Tq(m + 1) - T2;
						if (a > 0.0f && b >= 0.0f) {
							const float s2 = -D(m) * b / a;
							if (D(m + 1) <= s2 || m + 1 < qa || !opp) D(m + 1) = std::min(s2, -tiny);
							else D(m) = std::max(tiny, std::min(D(m), -D(m + 1) * a / std::max(b, tiny)));
						}
					}
				} else {
					// лист — в грунт: не ближе ячейки к другой полости и к краю решётки
					const float lim = Tq(qs) + (other ? h : 0.25f * h);
					T2 = std::max(T2, lim);
					if (!(T2 < T - tiny)) continue;
					int m = qs;
					for (int q = qs; q <= 0; q++) {
						const float v = gt * (T2 - Tq(q));
						if (v > tiny) {
							D(q) = std::min(D(q), v);
							m = q;
						} else {
							D(q) = std::max(v, -band);
						}
					}
					// первый узел прежнего воздуха — по новому профилю (дальше воздух и так воздух)
					if (m < 0) D(1) = std::min(D(1), std::max(gt * (T2 - Tq(1)), -band));
					const float a = T2 - Tq(m), b = Tq(m + 1) - T2;
					if (a > 0.0f && b >= 0.0f) D(m + 1) = std::min(-D(m) * b / a, -tiny);
				}
			}
		});
		return;
	}
	if (o.op == 5) {
		// V4 (22.12.2026, claude/terra_volume_v4_plan.md): «верх по разнице высот». Кисть рельефа посчитала новую высоту
		// верха столбца; field — разница Δ (м) в узлах мировой решётки шага cell (NaN — столбец не трогать).
		// T — нынешний верх столбца (верхний переход грунт → воздух между узлами jt и jt + 1), T′ = T + Δ.
		//
		// Плотность у поверхности — не обязательно расстояние по вертикали: после «выкопать» и «сгладить» это расстояние
		// до поверхности по нормали (на склоне 60° — вдвое меньше). Поэтому профиль столбца у верха берётся с его
		// собственным уклоном g = (d[jt] − d[jt+1]) / cell: P(y) = g·(T − y). Сдвиг верха — сдвиг этого профиля:
		//  Δ < 0: d = min(d, g·(T′ − y)) в верхнем слое грунта и выше — срез; крыша над полостью прорезается насквозь
		//         (полость и всё под ней не трогаются);
		//  Δ > 0: узлы слоя, лежащие на профиле, поднимаются к g·(T′ − y); воздух до T′ становится грунтом.
		// Переход грунт → воздух ставится точно в T′ (значение первого узла воздуха — по значению узла под ним), иначе
		// ошибка в сантиметры на каждом кадре мазка копится: кисть получает высоту от объёма и идёт дальше от неё.
		//
		// Боковые стенки. Узел слоя, чьё значение меньше профиля (и не задано потолком полости под слоем), — у
		// боковой стенки: его значение — расстояние до неё. Оно не трогается, а новый грунт над таким столбцом
		// получает не больше этого расстояния: стенка продолжается вверх на том же месте. Так же вниз: воздух над
		// верхом, чьё значение ближе к нулю, чем профиль, — рядом стенка соседа; новый воздух получает его же.
		// Второй проход дописывает соседний столбец по другую сторону стенки (иначе стенка в новой части вставала бы
		// посередине между столбцами — ступенька по высоте правки).
		if (o.fnx <= 0 || o.fnz <= 0 || (int64_t)o.field.size() != (int64_t)o.fnx * o.fnz) return;
		const float h = g.cell, band = 4.0f * g.cell, eps = 0.1f * g.cell, tiny = 1.0e-4f * g.cell;
		const float GMIN = 0.35f, GMAX = 1.5f;
		const float qnan = std::numeric_limits<float>::quiet_NaN();
		struct Rec {
			size_t id;
			int jref;
		};
		std::vector<std::vector<Rec>> rec_up(NZ), rec_dn(NZ);      // новый грунт / новый воздух вплотную к стенке
		std::vector<float> ntop((size_t)NX * NZ, qnan);             // новый верх обработанных столбцов
		auto column_top = [&](int i, int k) -> float {
			auto D = [&](int j) -> float { return g.d[((size_t)j * NZ + k) * NX + i]; };
			int jt = NY - 1;
			while (jt >= 0 && !(D(jt) > 0.0f)) jt--;
			if (jt < 0) return -1.0e30f;
			if (jt >= NY - 1) return g.oy + (NY - 1) * h;
			return g.oy + (jt + D(jt) / (D(jt) - D(jt + 1))) * h;
		};
		int r0[3], r1[3];
		if (!voxel_op_nodes(o, g, r0, r1)) return;
		par_rows(NZ, [&](int k) {
			if (k < r0[2] || k > r1[2]) return;
			for (int i = r0[0]; i <= r1[0]; i++) {
				auto D = [&](int j) -> float & { return g.d[((size_t)j * NZ + k) * NX + i]; };
				auto Y = [&](int j) -> float { return g.oy + j * h; };
				int jt = NY - 1;
				while (jt >= 0 && !(D(jt) > 0.0f)) jt--;
				if (jt < 0 || jt >= NY - 1) continue;       // верха в решётке нет — решётку по высоте растит вызывающий
				const float dt = D(jt), da = D(jt + 1);
				const float T = Y(jt) + h * dt / (dt - da);
				const float f = op5_shift(o, g, i, k, T);
				if (f != f || std::fabs(f) < 1e-5f) continue;
				const float gt = std::clamp((dt - da) / h, GMIN, GMAX);
				int jb = jt;                                 // низ верхнего слоя грунта: воздух полости под ним (−1 — нет)
				while (jb >= 0 && D(jb) > 0.0f) jb--;
				float C = -1.0e30f, gc = 1.0f;
				if (jb >= 0) {
					C = Y(jb) + h * (-D(jb)) / (D(jb + 1) - D(jb));
					gc = std::clamp((D(jb + 1) - D(jb)) / h, GMIN, GMAX);
				}
				auto PC = [&](int j) -> float { return jb >= 0 ? gc * (Y(j) - C) : 1.0e30f; };
				float T2 = T + f;
				if (f > 0.0f) {
					T2 = std::min(T2, Y(NY - 1) - 0.25f * h);
					// расстояние до боковой стенки у верха (band — стенки нет) и слой, где оно взято
					float lat = band;
					int jref = jt;
					for (int j = std::max(jb + 1, jt - 4); j <= jt; j++) {
						const float vert = std::min(std::min(gt * (T - Y(j)), PC(j)), band);
						if (D(j) < vert - eps && D(j) < lat) {
							lat = D(j);
							jref = j;
						}
					}
					// узлы слоя на профиле — к новому профилю
					for (int j = jb + 1; j <= jt; j++) {
						const float vert = std::min(std::min(gt * (T - Y(j)), PC(j)), band);
						if (D(j) >= vert - eps) {
							D(j) = std::max(D(j), std::min(std::min(std::min(gt * (T2 - Y(j)), PC(j)), lat), band));
						}
					}
					// воздух до нового верха — грунт
					int m = jt;
					for (int j = jt + 1; j < NY - 1; j++) {
						const float v = gt * (T2 - Y(j));
						if (!(v > tiny)) break;
						D(j) = std::min(std::min(v, lat), band);
						if (lat < h * 1.01f) rec_up[k].push_back({ ((size_t)j * NZ + k) * NX + i, jref });
						m = j;
					}
					for (int j = m + 2; j < NY; j++) D(j) = std::max(D(j), gt * (T2 - Y(j)));
					// переход — точно в T2
					const float a = T2 - Y(m), b = Y(m + 1) - T2;
					if (a > 0.0f) {
						const float s = -D(m) * std::max(b, 0.0f) / a;
						float &dn = D(m + 1);
						if (dn <= s) {
							dn = s;
						} else if (b > 0.0f) {
							// узел воздуха держит соседняя поверхность (стенка, потолок) — уступает новый грунт
							const float want = -dn * a / b;
							D(m) = std::max(m == jt ? dt : tiny, std::min(D(m), want));
						}
					}
					ntop[(size_t)k * NX + i] = T2;
					continue;
				}
				// Δ < 0
				if (jb < 0) {
					T2 = std::max(T2, Y(1));
				} else if (o.fill > 0.0f) {
					// 0.68: правка не должна прорезать крышу («Сгладить» над тоннелем: у тонкого козырька сглаживание
					// высот на полметра вниз давало дыру в один столбец) — верх не ближе fill к потолку полости
					T2 = std::max(T2, std::min(T, C + o.fill));
					if (!(T2 < T - tiny)) continue;
				}
				// стенка соседа у воздуха над верхом: значение ближе к нулю, чем профиль
				float lat = -band;
				int jref = jt + 1;
				for (int j = jt + 1; j <= std::min(jt + 5, NY - 1); j++) {
					const float vert = std::max(gt * (T - Y(j)), -band);
					if (D(j) > vert + eps && D(j) > lat) {
						lat = D(j);
						jref = j;
					}
				}
				int m = -1;
				for (int j = jb + 1; j < NY; j++) {
					const float v = gt * (T2 - Y(j));
					if (v > tiny) {
						D(j) = std::min(D(j), v);
						if (j <= jt) m = j;
					} else {
						const bool was = D(j) > 0.0f;
						D(j) = std::min(D(j), std::max(v, lat));
						if (was && lat > -h * 1.01f) rec_dn[k].push_back({ ((size_t)j * NZ + k) * NX + i, jref });
					}
				}
				if (m >= 0 && m < NY - 1) {
					const float a = T2 - Y(m), b = Y(m + 1) - T2;
					if (a > 0.0f && b >= 0.0f) D(m + 1) = -D(m) * b / a;
					ntop[(size_t)k * NX + i] = T2;
				}
			}
		});
		// другая сторона стенки. Сосед, чей собственный верх рядом с этим слоем, не трогается (его значения — от его
		// верха: склон, а не стенка).
		auto own_top_near = [&](int i, int k, int j) -> bool {
			float &t = ntop[(size_t)k * NX + i];
			if (t != t) t = column_top(i, k);
			return std::fabs(t - (g.oy + j * h)) <= 1.5f * h;
		};
		for (int k = 0; k < NZ; k++) {
			for (const Rec &e : rec_up[k]) {
				// новый грунт: воздух соседа — как на слое, где у этого столбца взято расстояние до стенки
				const int i = (int)(e.id % NX), j = (int)(e.id / ((size_t)NX * NZ));
				const float dp = g.d[e.id];
				if (!(dp > 0.0f)) continue;
				const int nb[4][2] = { { i - 1, k }, { i + 1, k }, { i, k - 1 }, { i, k + 1 } };
				for (int q = 0; q < 4; q++) {
					const int qi = nb[q][0], qk = nb[q][1];
					if (qi < 0 || qk < 0 || qi >= NX || qk >= NZ) continue;
					float &dq = g.d[((size_t)j * NZ + qk) * NX + qi];
					if (dq > 0.0f || own_top_near(qi, qk, j)) continue;
					const float ref = g.d[((size_t)e.jref * NZ + qk) * NX + qi];
					if (ref <= 0.0f) dq = std::max(dq, ref);
					else if (dp <= h) dq = std::max(dq, std::min(0.0f, dp - h));
				}
			}
			for (const Rec &e : rec_dn[k]) {
				// новый воздух: грунт соседа (открывшаяся часть стенки) — как на слое над прежним верхом
				const int i = (int)(e.id % NX), j = (int)(e.id / ((size_t)NX * NZ));
				const float dp = g.d[e.id];
				if (dp > 0.0f) continue;
				const int nb[4][2] = { { i - 1, k }, { i + 1, k }, { i, k - 1 }, { i, k + 1 } };
				for (int q = 0; q < 4; q++) {
					const int qi = nb[q][0], qk = nb[q][1];
					if (qi < 0 || qk < 0 || qi >= NX || qk >= NZ) continue;
					float &dq = g.d[((size_t)j * NZ + qk) * NX + qi];
					if (!(dq > 0.0f) || own_top_near(qi, qk, j)) continue;
					const float ref = g.d[((size_t)e.jref * NZ + qk) * NX + qi];
					if (ref > 0.0f) dq = std::min(dq, ref);
					else if (dp >= -h) dq = std::min(dq, std::max(tiny, dp + h));
				}
			}
		}
		return;
	}
	if (!voxel_op_nodes(o, g, i0, i1)) return;
	auto at = [&](int i, int j, int k) -> float & { return g.d[((size_t)j * NZ + k) * NX + i]; };
	if (o.op == 2) {
		// сгладить: к среднему 3×3×3 (несколько проходов ~ радиус r/3), вес — к краю сферы на нет, сила smooth
		const int passes = std::max(1, std::min(4, (int)std::lround(o.r / (3.0f * g.cell))));
		const float st = std::clamp(o.smooth, 0.0f, 1.0f);
		const bool colw = o.fnx > 0 && o.fnz > 0 && (int64_t)o.field.size() == (int64_t)o.fnx * o.fnz;
		const int cdi = (int)std::lround((g.ox - o.fx0) / g.cell), cdk = (int)std::lround((g.oz - o.fz0) / g.cell);
		for (int ps = 0; ps < passes; ps++) {
			const int sx = i1[0] - i0[0] + 1, sy = i1[1] - i0[1] + 1, sz = i1[2] - i0[2] + 1;
			// среднее 3×3×3 — раздельно по осям (3 прохода по 3 отсчёта вместо 27 на узел; 22.12: скорость). За краем
			// решётки — ближайший узел
			std::vector<float> nb((size_t)sx * sy * sz), tmp((size_t)sx * sy * sz);
			auto L = [&](int ii, int jj, int kk) -> size_t { return ((size_t)jj * sz + kk) * sx + ii; };
			// 0.65 (проверка 22.12 08:51): сосед входит в среднее не дальше ячейки от значения самого узла (по оси).
			// Плотность — расстояние до поверхности только рядом с ней: за рамкой правки «выкопать» (в 1–1.5 м за
			// стенкой тоннеля) и в столбцах «рельефа сверху» стоит глубина под землёй — десятки метров. Простое
			// среднее тянуло эти числа к стенке: каждый отпечаток «Сгладить» сдвигал стенки тоннеля внутрь на
			// ~0.25 м при любом радиусе (замер: тоннель высотой 8 м за 8 отпечатков — 4.5 м). С ограничением
			// такой сосед считается линейным продолжением; у поля с уклоном ≤ 1 (расстояние) ограничение не
			// срабатывает, линейное поле (любой уклон) остаётся как есть.
			const float lim = g.cell;
			auto avg3 = [&](float a, float c, float b) -> float {
				return (std::clamp(a, c - lim, c + lim) + c + std::clamp(b, c - lim, c + lim)) * (1.0f / 3.0f);
			};
			// 0.67 (22.12): считать только то, что может измениться. Строка узлов (j, k) обрабатывается в пределах шара
			// правки (+2 узла: узлам внутри шара нужны средние соседей) и не обрабатывается вовсе, если она и восемь
			// строк вокруг — сплошной грунт или сплошной воздух вдали от поверхности (все значения равны одной
			// границе полосы): среднее там равно самому значению. Раньше обходилась вся рамка шара — у кисти 20 м
			// почти весь кусок, из которого поверхность занимает малую часть (замер: отпечаток 330 мс на 4–6 кусков).
			// rx0…rx1 — узлы строки (включительно; rx1 < rx0 — строки нет), fill — строка сплошная (её значения нужны
			// соседним строкам как есть).
			std::vector<int> rx0((size_t)sy * sz, 0), rx1((size_t)sy * sz, -1);
			std::vector<unsigned char> fill((size_t)sy * sz, 0);
			{
				const float bandv = 4.0f * g.cell * 0.999f;
				const int xa = std::max(0, i0[0] - 1), xb = std::min(NX - 1, i1[0] + 1);
				std::vector<signed char> uni((size_t)(sy + 2) * (sz + 2), 0);   // строка сплошная: +1 грунт, −1 воздух
				par_rows(sy + 2, [&](int q) {
					const int j = std::clamp(i0[1] + q - 1, 0, NY - 1);
					for (int kq = 0; kq < sz + 2; kq++) {
						const int k = std::clamp(i0[2] + kq - 1, 0, NZ - 1);
						const float *row = &at(xa, j, k);
						const float v0 = row[0];
						signed char u = 0;
						if (std::fabs(v0) >= bandv) {
							u = v0 > 0 ? 1 : -1;
							for (int x = 1; x <= xb - xa; x++) {
								if (row[x] != v0) {
									u = 0;
									break;
								}
							}
						}
						uni[(size_t)q * (sz + 2) + kq] = u;
					}
				});
				const float rr = o.r + 2.0f * g.cell;
				par_rows(sy, [&](int jj) {
					const float y = org[1] + (i0[1] + jj) * g.cell;
					for (int kk = 0; kk < sz; kk++) {
						const float z = org[2] + (i0[2] + kk) * g.cell;
						const float h2 = rr * rr - (y - o.a[1]) * (y - o.a[1]) - (z - o.a[2]) * (z - o.a[2]);
						if (!(h2 > 0.0f)) continue;
						const float hw = std::sqrt(h2);
						const int a = std::max(0, (int)std::floor((o.a[0] - hw - org[0]) / g.cell) - i0[0]);
						const int b = std::min(sx - 1, (int)std::ceil((o.a[0] + hw - org[0]) / g.cell) - i0[0]);
						if (b < a) continue;
						const signed char u = uni[(size_t)(jj + 1) * (sz + 2) + (kk + 1)];
						bool flat = u != 0;
						for (int dj = 0; dj <= 2 && flat; dj++) {
							for (int dk = 0; dk <= 2 && flat; dk++) flat = uni[(size_t)(jj + dj) * (sz + 2) + (kk + dk)] == u;
						}
						if (flat) {
							fill[(size_t)jj * sz + kk] = 1;
						} else {
							rx0[(size_t)jj * sz + kk] = a;
							rx1[(size_t)jj * sz + kk] = b;
						}
					}
				});
			}
			auto copy_row = [&](std::vector<float> &dst, int jj, int kk) {
				std::memcpy(&dst[L(0, jj, kk)], &at(i0[0], i0[1] + jj, i0[2] + kk), sizeof(float) * (size_t)sx);
			};
			par_rows(sy, [&](int jj) {
				const int j = i0[1] + jj;
				for (int kk = 0; kk < sz; kk++) {
					const int k = i0[2] + kk;
					if (fill[(size_t)jj * sz + kk]) {
						copy_row(nb, jj, kk);
						continue;
					}
					for (int ii = rx0[(size_t)jj * sz + kk]; ii <= rx1[(size_t)jj * sz + kk]; ii++) {
						const int i = i0[0] + ii;
						nb[L(ii, jj, kk)] = avg3(at(std::max(i - 1, 0), j, k), at(i, j, k), at(std::min(i + 1, NX - 1), j, k));
					}
				}
			});
			// по z: за краем рамки правки — значения решётки, усреднённые по x так же
			auto xavg = [&](int ii, int j, int k) -> float {
				const int i = i0[0] + ii;
				return avg3(at(std::max(i - 1, 0), j, k), at(i, j, k), at(std::min(i + 1, NX - 1), j, k));
			};
			par_rows(sy, [&](int jj) {
				const int j = i0[1] + jj;
				for (int kk = 0; kk < sz; kk++) {
					const int k = i0[2] + kk;
					if (fill[(size_t)jj * sz + kk]) {
						copy_row(tmp, jj, kk);
						continue;
					}
					for (int ii = rx0[(size_t)jj * sz + kk]; ii <= rx1[(size_t)jj * sz + kk]; ii++) {
						const float a = kk > 0 ? nb[L(ii, jj, kk - 1)] : xavg(ii, j, std::max(k - 1, 0));
						const float b = kk < sz - 1 ? nb[L(ii, jj, kk + 1)] : xavg(ii, j, std::min(k + 1, NZ - 1));
						tmp[L(ii, jj, kk)] = avg3(a, nb[L(ii, jj, kk)], b);
					}
				}
			});
			par_rows(sy, [&](int jj) {
				for (int kk = 0; kk < sz; kk++) {
					for (int ii = rx0[(size_t)jj * sz + kk]; ii <= rx1[(size_t)jj * sz + kk]; ii++) {
						const float c = tmp[L(ii, jj, kk)];
						// по y: у края рамки — само значение (вес правки там ≈ 0)
						const float a = jj > 0 ? tmp[L(ii, jj - 1, kk)] : c;
						const float b = jj < sy - 1 ? tmp[L(ii, jj + 1, kk)] : c;
						nb[L(ii, jj, kk)] = avg3(a, c, b);
					}
				}
			});
			// новое значение каждого узла считается по полю до прохода (в tmp), запись — после: результат не зависит от
			// порядка обхода, и строки считаются в потоках (0.65; раньше — подряд, с записью на месте)
			par_rows(sy, [&](int jj) {
				const int j = i0[1] + jj;
				for (int kk = 0; kk < sz; kk++) {
					const int k = i0[2] + kk;
					for (int ii = rx0[(size_t)jj * sz + kk]; ii <= rx1[(size_t)jj * sz + kk]; ii++) {
						const int i = i0[0] + ii;
						const float d = at(i, j, k);
						float &out = tmp[L(ii, jj, kk)];
						out = d;
						const float x = org[0] + i * g.cell, y = org[1] + j * g.cell, z = org[2] + k * g.cell;
						const float dd = std::sqrt((x - o.a[0]) * (x - o.a[0]) + (y - o.a[1]) * (y - o.a[1]) + (z - o.a[2]) * (z - o.a[2]));
						float w = std::clamp(1.0f - dd / std::max(1e-4f, o.r), 0.0f, 1.0f);
						// вес столбца (field, узлы решётки): объёмное сглаживание только там, где его просят, — у
						// полостей и отвесных стенок; остальную поверхность кисть сглаживает счётом тайлов
						if (w > 0 && colw) {
							const int fi = i + cdi, fk = k + cdk;
							w *= (fi >= 0 && fk >= 0 && fi < o.fnx && fk < o.fnz) ? std::clamp(o.field[(size_t)fk * o.fnx + fi], 0.0f, 1.0f) : 0.0f;
						}
						if (w <= 0) continue;
						const float v = nb[L(ii, jj, kk)];
						// «далёкое» число рядом с поверхностью (см. выше) — привести к соседям: у соседа того же знака
						// модуль + ячейка, рядом с узлом другого знака — ячейка. Иначе такой узел не сглаживается
						// никогда (поверхность до него дойдёт и встанет ступенью: вершина сетки на ребре с числом в
						// десятки метров прижата к узлу воздуха). Только грубое расхождение (больше 4 ячеек сверх
						// соседа) — крутой склон рельефа не трогается; сглаживание такого узла — со следующего прохода.
						const float far_lim = 4.0f * g.cell;
						if (std::fabs(d) > far_lim) {
							float m = std::fabs(d);
							static const int ax[6][3] = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 } };
							for (int q = 0; q < 6; q++) {
								const int qi = i + ax[q][0], qj = j + ax[q][1], qk = k + ax[q][2];
								if (qi < 0 || qj < 0 || qk < 0 || qi >= NX || qj >= NY || qk >= NZ) continue;
								const float dq = at(qi, qj, qk);
								m = std::min(m, ((dq > 0) == (d > 0)) ? std::fabs(dq) + g.cell : g.cell);
							}
							if (m < std::fabs(d) - far_lim) {
								out = d > 0 ? m : -m;
								continue;
							}
						}
						float dv = (v - d) * st * w * w * (3 - 2 * w);
						// fill (0…1) — доля убыли грунта: сглаживание — усреднение, тонкую стенку оно съедает насквозь
						// (проба 22.12 07:07: дыры и зубья в стенке тоннеля); с fill < 1 впадины заполняются в полную
						// силу, а грунт убывает медленнее. 0 — как было (1)
						if (dv < 0 && o.fill > 0.0f) dv *= std::min(o.fill, 1.0f);
						// тонкая стенка (воздух с двух противоположных сторон не дальше 3 узлов) насквозь не протирается:
						// усреднение съедает её сразу по всей площади — щели и зубья (проба 22.12 07:20). Узел грунта в такой
						// стенке остаётся грунтом; выступы на толстом грунте сглаживаются как раньше.
						// 0.65 (проверка 22.12 08:51): стенка — это лист: грунт продолжается на 3 узла в обе стороны хотя бы
						// по двум из 13 направлений. Шип (стержень: грунт продолжается только вдоль оси), свободный край
						// листа и остриё под защиту не попадают — их сглаживание убирает. Раньше защита держала и шипы:
						// узел шипа оставался грунтом, воздух вокруг него заполнялся, и шип рос до столба от пола до
						// потолка («зубья… сгладить их я не могу»).
						const float keep = 0.3f * g.cell;
						if (dv < 0 && d > 0 && d + dv < keep) {
							static const int dirs[13][3] = { { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, 1 }, { 1, 1, 0 }, { 1, -1, 0 }, { 1, 0, 1 }, { 1, 0, -1 },
								{ 0, 1, 1 }, { 0, 1, -1 }, { 1, 1, 1 }, { 1, 1, -1 }, { 1, -1, 1 }, { 1, -1, -1 } };
							int n_thin = 0, n_solid = 0;
							for (int q = 0; q < 13; q++) {
								bool a = false, b = false;
								for (int e = 1; e <= 3; e++) {
									const int ai = i + dirs[q][0] * e, aj = j + dirs[q][1] * e, ak = k + dirs[q][2] * e;
									const int bi = i - dirs[q][0] * e, bj = j - dirs[q][1] * e, bk = k - dirs[q][2] * e;
									if (!a && ai >= 0 && aj >= 0 && ak >= 0 && ai < NX && aj < NY && ak < NZ && at(ai, aj, ak) <= 0) a = true;
									if (!b && bi >= 0 && bj >= 0 && bk >= 0 && bi < NX && bj < NY && bk < NZ && at(bi, bj, bk) <= 0) b = true;
								}
								if (a && b) n_thin++;
								else if (!a && !b) n_solid++;
							}
							if (n_thin > 0 && n_solid >= 2) dv = std::min(0.0f, keep - d);
						}
						out = d + dv;
					}
				}
			});
			par_rows(sy, [&](int jj) {
				const int j = i0[1] + jj;
				for (int kk = 0; kk < sz; kk++) {
					for (int ii = rx0[(size_t)jj * sz + kk]; ii <= rx1[(size_t)jj * sz + kk]; ii++) at(i0[0] + ii, j, i0[2] + kk) = tmp[L(ii, jj, kk)];
				}
			});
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

bool voxel_sharp = true;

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
				float fx = sx / n, fy = sy / n, fz = sz / n;
				if (voxel_sharp) {
					// 0.69: вершина — не среднее пересечений, а точка, ближайшая к касательным плоскостям поверхности в
					// пересечениях рёбер (dual contouring, Ju et al. 2002: минимум Σ (nᵢ·(x − pᵢ))²), с притяжением к
					// среднему (λ) и в пределах ячейки. На гладкой поверхности это почти то же среднее; на остром ребре
					// (земля / отвесная стенка ямы) вершина встаёт на ребро, а не срезает угол по-разному в каждой
					// ячейке — кромка без «пилы». Нормаль в пересечении — градиент плотности:
					// центральные разности в узлах ребра, по ребру — линейно (замер 23.12 на яме с отвесной стенкой:
					// отклонение вершин от идеального угла до 0.21 м у среднего, до 0.09 м так; градиент трилинейной
					// плотности самой ячейки — 0.14 м). Вершина зависит от узлов на шаг дальше своей ячейки — блоки сетки
					// пересобираются с запасом в 2 узла.
					double A[3][3] = { { 0, 0, 0 }, { 0, 0, 0 }, { 0, 0, 0 } }, bv[3] = { 0, 0, 0 };
					for (auto &e : E) {
						const float a = c[e[0]], b = c[e[1]];
						if ((a > 0) == (b > 0)) continue;
						const float t = a / (a - b);
						float nv[3], pv[3];
						const float ax = e[0] & 1, ay = (e[0] >> 2) & 1, az = (e[0] >> 1) & 1;
						const float bx = e[1] & 1, by = (e[1] >> 2) & 1, bz = (e[1] >> 1) & 1;
						pv[0] = ax + (bx - ax) * t;
						pv[1] = ay + (by - ay) * t;
						pv[2] = az + (bz - az) * t;
						{
							// центральные разности в узлах ребра, по ребру — линейно
							float ga[3], gb[3];
							for (int w2 = 0; w2 < 2; w2++) {
								const int q = e[w2];
								const int gi = i + (q & 1), gj = j + ((q >> 2) & 1), gk = k + ((q >> 1) & 1);
								const int i0 = std::max(gi - 1, 0), i1 = std::min(gi + 1, nx);
								const int j0 = std::max(gj - 1, 0), j1 = std::min(gj + 1, ny);
								const int k0 = std::max(gk - 1, 0), k1 = std::min(gk + 1, nz);
								float *o = w2 == 0 ? ga : gb;
								o[0] = (g.at(i1, gj, gk) - g.at(i0, gj, gk)) / (float)std::max(i1 - i0, 1);
								o[1] = (g.at(gi, j1, gk) - g.at(gi, j0, gk)) / (float)std::max(j1 - j0, 1);
								o[2] = (g.at(gi, gj, k1) - g.at(gi, gj, k0)) / (float)std::max(k1 - k0, 1);
							}
							for (int d3 = 0; d3 < 3; d3++) nv[d3] = ga[d3] + (gb[d3] - ga[d3]) * t;
						}
						const float nl2 = std::sqrt(nv[0] * nv[0] + nv[1] * nv[1] + nv[2] * nv[2]);
						if (nl2 < 1e-9f) continue;
						for (int d3 = 0; d3 < 3; d3++) nv[d3] /= nl2;
						const double dn = nv[0] * pv[0] + nv[1] * pv[1] + nv[2] * pv[2];
						for (int r = 0; r < 3; r++) {
							for (int q = 0; q < 3; q++) A[r][q] += (double)nv[r] * nv[q];
							bv[r] += nv[r] * dn;
						}
					}
					const double lam = 0.02 * n;
					const double mp[3] = { fx, fy, fz };
					for (int r = 0; r < 3; r++) {
						A[r][r] += lam;
						bv[r] += lam * mp[r];
					}
					const double det = A[0][0] * (A[1][1] * A[2][2] - A[1][2] * A[2][1]) - A[0][1] * (A[1][0] * A[2][2] - A[1][2] * A[2][0]) +
							A[0][2] * (A[1][0] * A[2][1] - A[1][1] * A[2][0]);
					if (std::fabs(det) > 1e-12) {
						const double x0 = (bv[0] * (A[1][1] * A[2][2] - A[1][2] * A[2][1]) - A[0][1] * (bv[1] * A[2][2] - A[1][2] * bv[2]) +
								A[0][2] * (bv[1] * A[2][1] - A[1][1] * bv[2])) / det;
						const double x1 = (A[0][0] * (bv[1] * A[2][2] - A[1][2] * bv[2]) - bv[0] * (A[1][0] * A[2][2] - A[1][2] * A[2][0]) +
								A[0][2] * (A[1][0] * bv[2] - bv[1] * A[2][0])) / det;
						const double x2 = (A[0][0] * (A[1][1] * bv[2] - bv[1] * A[2][1]) - A[0][1] * (A[1][0] * bv[2] - bv[1] * A[2][0]) +
								bv[0] * (A[1][0] * A[2][1] - A[1][1] * A[2][0])) / det;
						fx = (float)std::clamp(x0, 0.0, 1.0);
						fy = (float)std::clamp(x1, 0.0, 1.0);
						fz = (float)std::clamp(x2, 0.0, 1.0);
					}
				}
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
