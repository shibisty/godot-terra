#include "dunes.h"

#include <algorithm>
#include <cmath>

namespace terra {

static constexpr double DPI = 3.14159265358979323846;
static const int NI[8] = { 1, -1, 0, 0, 1, 1, -1, -1 };
static const int NJ[8] = { 0, 0, 1, -1, 1, -1, 1, -1 };
static const float NL[8] = { 1, 1, 1, 1, 1.41421356f, 1.41421356f, 1.41421356f, 1.41421356f };

uint32_t Dunes::next() {
	rng ^= rng << 13;
	rng ^= rng >> 7;
	rng ^= rng << 17;
	return (uint32_t)(rng >> 16);
}

float Dunes::rnd() {
	return (next() & 0xFFFFFF) * (1.0f / 16777216.0f);
}

static float dvn(double x, double z, uint32_t seed) {
	auto h = [&](int64_t a, int64_t b) {
		uint32_t v = (uint32_t)a * 0x9E3779B1u ^ (uint32_t)b * 0x85EBCA77u ^ seed;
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
	const double a = h(x0, z0), b = h(x0 + 1, z0), c = h(x0, z0 + 1), d = h(x0 + 1, z0 + 1);
	return (float)((a + (b - a) * fx) * (1 - fz) + (c + (d - c) * fx) * fz - 0.5);
}

void Dunes::setup(const float *bedrock, int w, int hh, const DuneParams &prm) {
	W = w;
	H = hh;
	p = prm;
	if (p.winds.empty()) {
		p.winds.push_back(DuneWind());
	}
	sweeps_done = 0;
	const size_t N = (size_t)W * H;
	bed.assign(bedrock, bedrock + N);
	for (auto &v : bed) {
		if (v != v) {
			v = 0.0f;
		}
	}
	slab = p.slab > 0.0f ? p.slab : (float)(p.cell * 0.25);
	tan_rep = (float)std::tan(p.repose * DPI / 180.0);
	tan_sh = (float)std::tan(p.shadow * DPI / 180.0);
	rng = 0x9E3779B97F4A7C15ull ^ ((uint64_t)p.seed * 0xBF58476D1CE4E5B9ull) ^ 1ull;
	s.assign(N, 0);
	for (int j = 0; j < H; j++) {
		for (int i = 0; i < W; i++) {
			const size_t q = (size_t)j * W + i;
			const double sc = std::max(8.0, 40.0 / std::max(0.5, p.cell / 4.0));
			float t = p.sand * (1.0f + p.sand_noise * 1.6f * (dvn(i / sc, j / sc, p.seed) + 0.5f * dvn(i / sc * 2.3, j / sc * 2.3, p.seed + 1)));
			if (p.sand_map) {
				t *= std::max(0.0f, p.sand_map[q]);
			}
			s[q] = std::max(0, (int)std::lround(t / slab));
		}
	}
	shade.assign(N, 0);
}

// тень за один проход по линиям ветра (направление — ближайшее из 8: оси и диагонали): идём по линии по ветру
// дважды по кругу, держим m = max(m − tan·шаг, h) — «тень» от всего выше по ветру; клетка в тени, если m > h
void Dunes::compute_shadow(float wx, float wz) {
	const size_t N = (size_t)W * H;
	const double a = std::atan2(wz, wx);
	const int k = ((int)std::lround(a / (DPI / 4.0)) % 8 + 8) % 8;
	static const int DX[8] = { 1, 1, 0, -1, -1, -1, 0, 1 }, DZ[8] = { 0, 1, 1, 1, 0, -1, -1, -1 };
	const int dx = DX[k], dz = DZ[k];
	const float step = (float)(p.cell * ((dx != 0 && dz != 0) ? 1.41421356 : 1.0)) * tan_sh;
	std::vector<uint8_t> seen(N, 0);
	for (size_t q0 = 0; q0 < N; q0++) {
		if (seen[q0]) {
			continue;
		}
		// линия через q0 (по кругу): длина цикла
		int i = (int)(q0 % W), j = (int)(q0 / W);
		int len = 0;
		{
			int ii = i, jj = j;
			do {
				len++;
				ii = (ii + dx + W) % W;
				jj = (jj + dz + H) % H;
			} while ((ii != i || jj != j) && len < (int)N);
		}
		float m = -1e30f;
		int ii = i, jj = j;
		for (int t = 0; t < 2 * len; t++) {
			const int q = jj * W + ii;
			const float h = hgt(q);
			if (t >= len) {
				shade[q] = m > h + 1e-4f ? 1 : 0;
				seen[q] = 1;
			}
			m = std::max(m - step, h);
			ii = (ii + dx + W) % W;
			jj = (jj + dz + H) % H;
		}
	}
}

// q стала выше: пока есть сосед ниже на больше откоса — плита скатывается к самому низкому, дальше — с него
void Dunes::avalanche_from(int q) {
	for (int guard = 0; guard < 4096; guard++) {
		if (s[q] <= 0) {
			return;
		}
		const int i = q % W, j = q / W;
		int best = -1;
		float bs = 0.0f;
		for (int d = 0; d < 8; d++) {
			const int ii = (i + NI[d] + W) % W, jj = (j + NJ[d] + H) % H;
			const int r = jj * W + ii;
			const float sl = (hgt(q) - hgt(r)) / (NL[d] * (float)p.cell);
			if (sl > tan_rep && sl > bs) {
				bs = sl;
				best = r;
			}
		}
		if (best < 0) {
			return;
		}
		s[q]--;
		s[best]++;
		avalanche_into(q);
		q = best;
	}
}

// q стала ниже: соседи выше на больше откоса осыпаются на неё (каждый — потом дальше)
void Dunes::avalanche_into(int q) {
	int stack[64];
	int sp = 0;
	stack[sp++] = q;
	for (int guard = 0; guard < 4096 && sp > 0; guard++) {
		const int c = stack[--sp];
		const int i = c % W, j = c / W;
		for (int d = 0; d < 8; d++) {
			const int ii = (i + NI[d] + W) % W, jj = (j + NJ[d] + H) % H;
			const int r = jj * W + ii;
			if (s[r] <= 0) {
				continue;
			}
			if ((hgt(r) - hgt(c)) / (NL[d] * (float)p.cell) > tan_rep) {
				s[r]--;
				s[c]++;
				if (sp < 62) {
					stack[sp++] = r;
					stack[sp++] = c;
				}
				break;
			}
		}
	}
}

// звёздчатые: центры по решётке с разбросом (шаг star_spacing), у каждой — купол и 3–5 лучей-гребней (острый
// гребень, к концу ниже, изгиб), высота ∝ среднему песку; клетка — наибольшая из пирамид; песок — в плиты
void Dunes::stars() {
	const size_t N = (size_t)W * H;
	const double g = std::max(4.0 * p.cell, (double)p.star_spacing) / p.cell;   // в клетках
	std::vector<float> t(N, 0.0f);
	auto rh = [&](int64_t a, int64_t b, uint32_t c) {
		uint32_t v = (uint32_t)a * 0x9E3779B1u ^ (uint32_t)b * 0x85EBCA77u ^ (c + p.seed * 2654435761u);
		v ^= v >> 16;
		v *= 0x7feb352dU;
		v ^= v >> 15;
		v *= 0x846ca68bU;
		v ^= v >> 16;
		return (v >> 8) * (1.0f / 16777216.0f);
	};
	const int gw = std::max(1, (int)std::lround(W / g)), gh = std::max(1, (int)std::lround(H / g));
	const double gx = (double)W / gw, gz = (double)H / gh;      // целое число ячеек на круг (края — по кругу)
	const double tan_s = std::tan(30.0 * DPI / 180.0) * p.cell;
	for (int cj = 0; cj < gh; cj++) {
		for (int ci = 0; ci < gw; ci++) {
			const double cx = (ci + 0.25 + 0.5 * rh(ci, cj, 1)) * gx, cz = (cj + 0.25 + 0.5 * rh(ci, cj, 2)) * gz;
			const double Hs = p.sand * 7.0 * (0.7 + 0.6 * rh(ci, cj, 3));
			const int na = 3 + (int)(rh(ci, cj, 4) * 3.0);
			double ang[5], len[5], bend[5];
			for (int a = 0; a < na; a++) {
				ang[a] = (a + 0.35 * (rh(ci, cj, 10 + a) - 0.5)) * 2.0 * DPI / na + rh(ci, cj, 5) * 2.0 * DPI;
				len[a] = std::min(gx, gz) * (0.45 + 0.35 * rh(ci, cj, 20 + a));
				bend[a] = (rh(ci, cj, 30 + a) - 0.5) * 0.8;
			}
			const int R = (int)std::ceil(std::min(gx, gz) * 0.85);
			for (int dj = -R; dj <= R; dj++) {
				for (int di = -R; di <= R; di++) {
					const int i = (((int)std::floor(cx) + di) % W + W) % W, j = (((int)std::floor(cz) + dj) % H + H) % H;
					const double dx = std::floor(cx) + di - cx, dz = std::floor(cz) + dj - cz;
					const double r = std::sqrt(dx * dx + dz * dz);
					double v = Hs - r * tan_s * 2.2;
					for (int a = 0; a < na; a++) {
						const double ca = std::cos(ang[a]), sa = std::sin(ang[a]);
						const double along = dx * ca + dz * sa;
						if (along <= 0.0 || along > len[a]) {
							continue;
						}
						// изгиб луча: гребень смещается вбок ∝ квадрату пути
						const double cross = std::fabs(-dx * sa + dz * ca - bend[a] * along * along / len[a]) * 0.8;
						const double crest = Hs * (1.0 - std::pow(along / len[a], 1.1));
						v = std::max(v, crest - cross * tan_s);
					}
					const size_t q = (size_t)j * W + i;
					t[q] = std::max(t[q], (float)std::max(0.0, v));
				}
			}
		}
	}
	// грани лучей скруглить (3 прохода 3×3 по кругу)
	std::vector<float> u(N);
	for (int pass = 0; pass < 3; pass++) {
		for (int j = 0; j < H; j++) {
			for (int i = 0; i < W; i++) {
				double sum = 0;
				for (int b = -1; b <= 1; b++) {
					for (int a = -1; a <= 1; a++) {
						sum += t[(size_t)(((j + b) % H + H) % H) * W + ((i + a) % W + W) % W] * ((a == 0 ? 2 : 1) * (b == 0 ? 2 : 1));
					}
				}
				u[(size_t)j * W + i] = (float)(sum / 16.0);
			}
		}
		t.swap(u);
	}
	// между пирамидами — тонкий песок (рябь — материал)
	for (size_t q = 0; q < N; q++) {
		s[q] = (int32_t)std::lround((t[q] + 0.15f * p.sand) / slab);
	}
}

void Dunes::run(int sweeps) {
	const size_t N = (size_t)W * H;
	if (N == 0) {
		return;
	}
	if (p.star) {
		if (sweeps_done < p.sweeps) {
			stars();
			sweeps_done = p.sweeps;
		}
		return;
	}
	double tot = 0;
	for (const auto &w : p.winds) {
		tot += std::max(0.0f, w.share);
	}
	if (tot <= 0) {
		tot = 1;
	}
	for (int sw = 0; sw < sweeps && sweeps_done < p.sweeps; sw++, sweeps_done++) {
		// ветер свипа: режимы по долям, циклом из 20 свипов (звёздчатые — частая смена)
		const double cyc = std::max(1, p.cycle);
		const double ph = std::fmod((sweeps_done + 0.5) / cyc, 1.0) * tot;
		double acc = 0;
		const DuneWind *wd = &p.winds[0];
		for (const auto &w : p.winds) {
			acc += std::max(0.0f, w.share);
			if (ph < acc) {
				wd = &w;
				break;
			}
		}
		const float wx = (float)std::cos(wd->dir_deg * DPI / 180.0), wz = (float)std::sin(wd->dir_deg * DPI / 180.0);
		compute_shadow(wx, wz);
		for (size_t att = 0; att < N; att++) {
			const int q = (int)(next() % (uint32_t)N);
			if (s[q] <= 0 || shade[q]) {
				continue;
			}
			s[q]--;
			avalanche_into(q);
			double x = q % W, z = q / W;
			for (int hop = 0; hop < 64; hop++) {
				x += wx * p.jump;
				z += wz * p.jump;
				int ii = (int)std::lround(x), jj = (int)std::lround(z);
				ii = ((ii % W) + W) % W;
				jj = ((jj % H) + H) % H;
				const int r = jj * W + ii;
				const float pr = shade[r] ? 1.0f : (s[r] > 0 ? p.p_sand : p.p_bare);
				if (rnd() < pr || hop == 63) {
					s[r]++;
					avalanche_from(r);
					break;
				}
			}
		}
	}
}

void Dunes::sand(float *out) const {
	const size_t N = (size_t)W * H;
	for (size_t q = 0; q < N; q++) {
		out[q] = s[q] * slab;
	}
}

void Dunes::heights(float *out) const {
	const size_t N = (size_t)W * H;
	// плиты → гладко: песок размыт 2 прохода 3×3 (коренной — как есть)
	std::vector<float> t(N), u(N);
	for (size_t q = 0; q < N; q++) {
		t[q] = s[q] * slab;
	}
	for (int pass = 0; pass < 2; pass++) {
		for (int j = 0; j < H; j++) {
			for (int i = 0; i < W; i++) {
				double sum = 0, wsum = 0;
				for (int b = -1; b <= 1; b++) {
					for (int a = -1; a <= 1; a++) {
						const int ii = std::clamp(i + a, 0, W - 1), jj = std::clamp(j + b, 0, H - 1);
						const double w = (a == 0 ? 2 : 1) * (b == 0 ? 2 : 1);
						sum += t[(size_t)jj * W + ii] * w;
						wsum += w;
					}
				}
				u[(size_t)j * W + i] = (float)(sum / wsum);
			}
		}
		t.swap(u);
	}
	for (size_t q = 0; q < N; q++) {
		out[q] = bed[q] + t[q];
	}
}

} // namespace terra
