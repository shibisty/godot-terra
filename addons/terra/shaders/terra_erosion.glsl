#[compute]
#version 450
// Terra V1: гидравлическая эрозия «трубами» на видеокарте — те же проходы и формулы, что terracore erosion.cpp
// (Mei, Decaudin, Hu 2007, «Fast Hydraulic Erosion Simulation and Visualization on GPU»; 8 труб — 4 по осям и
// 4 по диагоналям; термическая — осыпание круче угла откоса). Высоты — в единицах клетки (м / шаг сетки).
// Отличие от CPU (V1, замечание пользователя 20.12: кисть и область вместо участка у камеры): маска (кисть или
// область, 0..1) — дождь, размыв, осаждение и осыпание только под маской; взвесь, ушедшая из-под маски, уносится
// (как за краем окна — вне маски рельеф не меняется); вода течёт по всему окну. Без маски (маска 1) — как CPU (тест ~1e-7 м). Один шейдер, проход — в pc.pass.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, std430) restrict buffer BufB { float b[]; };      // дно
layout(set = 0, binding = 1, std430) restrict buffer BufD { float d[]; };      // вода
layout(set = 0, binding = 2, std430) restrict buffer BufS { float s[]; };      // взвесь
layout(set = 0, binding = 3, std430) restrict buffer BufF { float f[]; };      // потоки, 8 на клетку
layout(set = 0, binding = 4, std430) restrict buffer BufU { float u[]; };
layout(set = 0, binding = 5, std430) restrict buffer BufV { float v[]; };
layout(set = 0, binding = 6, std430) restrict buffer BufD2 { float d2[]; };    // вода до шага 3 / временная
layout(set = 0, binding = 7, std430) restrict buffer BufB2 { float b2[]; };
layout(set = 0, binding = 8, std430) restrict buffer BufS2 { float s2[]; };
layout(set = 0, binding = 9, std430) restrict buffer BufT1 { float tout[]; };
layout(set = 0, binding = 10, std430) restrict buffer BufT2 { float tsum[]; };
layout(set = 0, binding = 11, std430) restrict readonly buffer BufM { float area_mask[]; };   // маска области (1, если нет)

layout(push_constant, std430) uniform Params {
	int W;
	int H;
	int pass_id;
	uint seed;
	float dt;
	float rain;          // за шаг, единицы клетки
	float rain_noise;
	float evaporation;
	float capacity;
	float dissolve;
	float deposit;
	float min_tilt;
	float maxd;          // единицы клетки
	float maxe;          // единицы клетки
	float sea;           // единицы клетки
	float talus_tn;      // tan угла откоса
	float thermal_rate;
	float brush_x;       // кисть: центр в клетках окна, радиус (≤ 0 — нет кисти, маска только области)
	float brush_z;
	float brush_r;
	float brush_hard;    // доля радиуса с полным весом
	float pad0;
	float pad1;
	float pad2;
} pc;

// 8 труб: Л, П, В, Н, ЛВ, ПВ, ЛН, ПН (В — j−1) — порядок и значения как в erosion.cpp
const int DI[8] = int[](-1, 1, 0, 0, -1, 1, -1, 1);
const int DJ[8] = int[](0, 0, -1, 1, -1, -1, 1, 1);
const float INVL[8] = float[](1.0, 1.0, 1.0, 1.0, 0.70710678, 0.70710678, 0.70710678, 0.70710678);
const float PW[8] = float[](1.0, 1.0, 1.0, 1.0, 0.70710678, 0.70710678, 0.70710678, 0.70710678);
const float EX[8] = float[](-1.0, 1.0, 0.0, 0.0, -0.70710678, 0.70710678, -0.70710678, 0.70710678);
const float EZ[8] = float[](0.0, 0.0, -1.0, 1.0, -0.70710678, -0.70710678, 0.70710678, 0.70710678);

// hash01 из erosion.cpp
float hash01(uint a, uint b0) {
	uint v0 = a * 0x9E3779B1u ^ (b0 + 0x7F4A7C15u) * 0x85EBCA6Bu;
	v0 ^= v0 >> 16u;
	v0 *= 0x7FEB352Du;
	v0 ^= v0 >> 15u;
	v0 *= 0x846CA68Bu;
	v0 ^= v0 >> 16u;
	return float(v0 & 0xFFFFFFu) / 16777215.0;
}

float mask_at(int i, int j, uint k) {
	float m = area_mask[k];
	if (pc.brush_r > 0.0) {
		float r = length(vec2(float(i) - pc.brush_x, float(j) - pc.brush_z)) / pc.brush_r;
		float h = clamp(pc.brush_hard, 0.0, 0.99);
		m *= 1.0 - smoothstep(h, 1.0, r);
	}
	return m;
}

void main() {
	int i = int(gl_GlobalInvocationID.x);
	int j = int(gl_GlobalInvocationID.y);
	int W = pc.W;
	int H = pc.H;
	if (i >= W || j >= H) {
		return;
	}
	uint k = uint(j * W + i);
	float dt = pc.dt;
	const float g = 9.81;
	if (pc.pass_id == 0) {
		// 1) дождь (под маской)
		float m = mask_at(i, j, k);
		float r = hash01(pc.seed, k);
		d[k] += dt * pc.rain * m * (1.0 - pc.rain_noise + pc.rain_noise * 2.0 * r);
	} else if (pc.pass_id == 1) {
		// 2) потоки по 8 трубам; за краем — собственное дно (сток наружу)
		float dk = d[k];
		float h = b[k] + dk;
		float sum = 0.0;
		float a[8];
		for (int q = 0; q < 8; q++) {
			int ii = i + DI[q];
			int jj = j + DJ[q];
			float hn = (ii < 0 || jj < 0 || ii >= W || jj >= H) ? b[k] : b[jj * W + ii] + d[jj * W + ii];
			a[q] = max(0.0, f[k * 8u + uint(q)] + dt * g * (h - hn) * INVL[q] * PW[q]);
			sum += a[q];
		}
		float K = sum > 0.0 ? min(1.0, dk / (sum * dt)) : 1.0;
		for (int q = 0; q < 8; q++) {
			f[k * 8u + uint(q)] = a[q] * K;
		}
	} else if (pc.pass_id == 2) {
		// 3) вода и скорость (Mei: средний расход через клетку / глубина)
		float inflow = 0.0;
		float outflow = 0.0;
		float wx = 0.0;
		float wz = 0.0;
		for (int q = 0; q < 8; q++) {
			float fo = f[k * 8u + uint(q)];
			outflow += fo;
			int ii = i - DI[q];
			int jj = j - DJ[q];
			float fin = 0.0;
			if (ii >= 0 && jj >= 0 && ii < W && jj < H) {
				fin = f[uint(jj * W + ii) * 8u + uint(q)];
			}
			inflow += fin;
			float through = 0.5 * (fo + fin);
			wx += through * EX[q];
			wz += through * EZ[q];
		}
		float nd = max(0.0, d[k] + dt * (inflow - outflow));
		if (b[k] < pc.sea) {
			nd = max(nd, pc.sea - b[k]);
		}
		float dav = 0.5 * (d[k] + nd);
		float vmax = 0.9 / dt;
		float uu = dav > 2e-3 ? wx / dav : 0.0;
		float vv = dav > 2e-3 ? wz / dav : 0.0;
		u[k] = clamp(uu, -vmax, vmax);
		v[k] = clamp(vv, -vmax, vmax);
		d2[k] = d[k];     // вода до шага (для переноса взвеси)
		tsum[k] = nd;     // новая вода — в d после прохода 3 (копия)
	} else if (pc.pass_id == 3) {
		d[k] = tsum[k];
	} else if (pc.pass_id == 4) {
		// 4) размыв / осаждение (вес — маска)
		float m = mask_at(i, j, k);
		float bl = b[k - (i > 0 ? 1u : 0u)];
		float br = b[k + (i < W - 1 ? 1u : 0u)];
		float bt = b[k - (j > 0 ? uint(W) : 0u)];
		float bb = b[k + (j < H - 1 ? uint(W) : 0u)];
		float gx = 0.5 * (br - bl);
		float gz = 0.5 * (bb - bt);
		float g2 = gx * gx + gz * gz;
		float sina = sqrt(g2 / (1.0 + g2));
		float vel = length(vec2(u[k], v[k]));
		float df = min(d[k], pc.maxd) / pc.maxd;
		float C = pc.capacity * max(sina, pc.min_tilt) * vel * df;
		float nb = b[k];
		if (C > s[k]) {
			float e = min(pc.dissolve * (C - s[k]), pc.maxe) * m;
			nb -= e;
			s[k] += e;
		} else {
			float dep = pc.deposit * (s[k] - C) * m;
			nb += dep;
			s[k] -= dep;
		}
		b2[k] = nb;
	} else if (pc.pass_id == 5) {
		b[k] = b2[k];
		// 5) доля взвеси, уходящая с водой (d2 — вода до шага 3)
		float outflow = 0.0;
		for (int q = 0; q < 8; q++) {
			outflow += f[k * 8u + uint(q)];
		}
		float dk0 = d2[k];
		float fo = dk0 > 1e-6 ? min(1.0, outflow * dt / dk0) : 0.0;
		tout[k] = outflow > 0.0 ? s[k] * fo / outflow : 0.0;
		tsum[k] = s[k] * (1.0 - fo);
	} else if (pc.pass_id == 6) {
		// 6) сбор взвеси от соседей, испарение. Вне маски взвесь не оседает и уносится (как за краем окна):
		// рельеф вне кисти / области не меняется, у края маски нет вала из наносов
		float ns = 0.0;
		if (mask_at(i, j, k) > 0.0) {
			ns = tsum[k];
			for (int q = 0; q < 8; q++) {
				int ii = i - DI[q];
				int jj = j - DJ[q];
				if (ii < 0 || jj < 0 || ii >= W || jj >= H) {
					continue;
				}
				uint nq = uint(jj * W + ii);
				ns += tout[nq] * f[nq * 8u + uint(q)];
			}
		}
		s2[k] = ns;
		d[k] *= 1.0 - pc.evaporation * dt;
	} else if (pc.pass_id == 7) {
		s[k] = s2[k];
	} else if (pc.pass_id == 8) {
		// термическая, проход 1: излишки над углом откоса; отдаёт только клетка под маской и только соседям под
		// маской (объём сохраняется, вне маски дно не меняется)
		float sum = 0.0;
		float mx = 0.0;
		float mk = mask_at(i, j, k);
		if (mk > 0.0) {
			for (int q = 0; q < 8; q++) {
				int ii = i + DI[q];
				int jj = j + DJ[q];
				if (ii < 0 || jj < 0 || ii >= W || jj >= H) {
					continue;
				}
				uint n = uint(jj * W + ii);
				if (mask_at(ii, jj, n) <= 0.0) {
					continue;
				}
				float ex = b[k] - b[n] - pc.talus_tn / INVL[q];
				if (ex > 0.0) {
					sum += ex;
					mx = max(mx, ex);
				}
			}
		}
		tsum[k] = sum;
		tout[k] = pc.thermal_rate * 0.5 * mx * mk;
	} else if (pc.pass_id == 9) {
		float nb = b[k] - (tsum[k] > 0.0 ? tout[k] : 0.0);
		if (mask_at(i, j, k) > 0.0) {
			for (int q = 0; q < 8; q++) {
				int ii = i + DI[q];
				int jj = j + DJ[q];
				if (ii < 0 || jj < 0 || ii >= W || jj >= H) {
					continue;
				}
				uint n = uint(jj * W + ii);
				if (tsum[n] <= 0.0) {
					continue;
				}
				float ex = b[n] - b[k] - pc.talus_tn / INVL[q];
				if (ex > 0.0) {
					nb += tout[n] * ex / tsum[n];
				}
			}
		}
		b2[k] = nb;
	} else if (pc.pass_id == 10) {
		b[k] = b2[k];
	}
}
