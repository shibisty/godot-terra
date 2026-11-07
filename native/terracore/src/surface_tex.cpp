#include "surface_tex.h"

#include <algorithm>
#include <cmath>
#include <vector>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

namespace terra {

namespace {

inline uint32_t hash3(uint32_t x, uint32_t y, uint32_t s) {
	// PCG-подобный хеш (Jarzynski & Olano 2020, pcg3d — упрощённо)
	uint32_t v = x * 1664525u + y * 1013904223u + s * 2654435761u;
	v ^= v >> 16;
	v *= 0x7feb352du;
	v ^= v >> 15;
	v *= 0x846ca68bu;
	v ^= v >> 16;
	return v;
}

inline float h01(uint32_t x, uint32_t y, uint32_t s) {
	return (hash3(x, y, s) & 0xFFFFFF) / 16777215.0f;
}

inline int wrap(int a, int p) {
	a %= p;
	return a < 0 ? a + p : a;
}

// value-noise с периодом p клеток; u, v — в клетках
float vnoise(float u, float v, int p, uint32_t s) {
	const int x0 = (int)std::floor(u), y0 = (int)std::floor(v);
	float fx = u - x0, fy = v - y0;
	fx = fx * fx * (3 - 2 * fx);
	fy = fy * fy * (3 - 2 * fy);
	const int xa = wrap(x0, p), xb = wrap(x0 + 1, p), ya = wrap(y0, p), yb = wrap(y0 + 1, p);
	const float a = h01(xa, ya, s), b = h01(xb, ya, s), c = h01(xa, yb, s), d = h01(xb, yb, s);
	return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy;
}

// fBm на [0,1)²: base — клеток по стороне на первой октаве (период — целое число клеток → бесшовно)
float fbm(float x, float y, int base, int oct, uint32_t s, float gain = 0.5f) {
	float sum = 0, amp = 0.5f, norm = 0;
	int p = base;
	for (int o = 0; o < oct; o++) {
		sum += amp * vnoise(x * p, y * p, p, s + o * 101);
		norm += amp;
		amp *= gain;
		p *= 2;
	}
	return sum / norm;
}

float ridged(float x, float y, int base, int oct, uint32_t s) {
	float sum = 0, amp = 0.5f, norm = 0;
	int p = base;
	for (int o = 0; o < oct; o++) {
		float n = 1.0f - std::fabs(vnoise(x * p, y * p, p, s + o * 131) * 2 - 1);
		sum += amp * n * n;
		norm += amp;
		amp *= 0.5f;
		p *= 2;
	}
	return sum / norm;
}

// Ворой (ячейки с периодом cells): F1, F2 (в долях клетки) и id ближайшей точки
void worley(float x, float y, int cells, uint32_t s, float &f1, float &f2, uint32_t &id) {
	const float u = x * cells, v = y * cells;
	const int cx = (int)std::floor(u), cy = (int)std::floor(v);
	f1 = 1e9f;
	f2 = 1e9f;
	id = 0;
	for (int dy = -1; dy <= 1; dy++) {
		for (int dx = -1; dx <= 1; dx++) {
			const int gx = cx + dx, gy = cy + dy;
			const int wx = wrap(gx, cells), wy = wrap(gy, cells);
			const float px = gx + h01(wx, wy, s), py = gy + h01(wx, wy, s + 7);
			const float d = std::sqrt((px - u) * (px - u) + (py - v) * (py - v));
			if (d < f1) {
				f2 = f1;
				f1 = d;
				id = hash3(wx, wy, s + 13);
			} else if (d < f2) {
				f2 = d;
			}
		}
	}
}

struct RGB {
	float r, g, b;
};

inline RGB mixc(RGB a, RGB b, float t) {
	return { a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t };
}

inline RGB mulc(RGB a, float k) {
	return { a.r * k, a.g * k, a.b * k };
}

inline float sat(float x) {
	return x < 0 ? 0 : (x > 1 ? 1 : x);
}

} // namespace

void make_surface(int kind, int size, uint32_t seed, uint8_t *albedo_h, uint8_t *normal_r) {
	const int N = size;
	std::vector<float> H((size_t)N * N), R((size_t)N * N);
	std::vector<RGB> C((size_t)N * N);
	float nstr = 1.0f;   // сила нормали
	for (int j = 0; j < N; j++) {
		for (int i = 0; i < N; i++) {
			const float x = (i + 0.5f) / N, y = (j + 0.5f) / N;
			const size_t k = (size_t)j * N + i;
			float h = 0.5f, rough = 0.9f;
			RGB c = { 0.5f, 0.5f, 0.5f };
			switch (kind) {
				case SURF_SOIL: {
					const float n = fbm(x, y, 8, 5, seed);
					float f1, f2;
					uint32_t id;
					worley(x, y, 28, seed + 3, f1, f2, id);
					const float peb = sat(1.0f - f1 / 0.35f) * ((id & 3) == 0 ? 1.0f : 0.0f);
					h = 0.35f + 0.35f * n + 0.3f * peb;
					c = mixc(RGB{ 0.24f, 0.17f, 0.11f }, RGB{ 0.40f, 0.30f, 0.20f }, n);
					c = mixc(c, RGB{ 0.45f, 0.42f, 0.38f }, peb * 0.8f);
					rough = 0.92f;
					nstr = 2.0f;
					break;
				}
				case SURF_MUD: {
					const float n = fbm(x, y, 4, 5, seed);
					const float d = fbm(x, y, 16, 3, seed + 9);
					h = 0.25f + 0.6f * n + 0.15f * d;
					const float wet = sat((0.45f - h) * 6.0f);
					const float grain = fbm(x, y, 64, 2, seed + 21);
					float f1, f2;
					uint32_t id;
					worley(x, y, 12, seed + 5, f1, f2, id);
					const float clod = sat((f2 - f1) * 3.0f) * sat((h - 0.5f) * 4.0f);   // комья на буграх
					h += 0.12f * clod;
					c = mixc(RGB{ 0.36f, 0.28f, 0.20f }, RGB{ 0.17f, 0.12f, 0.08f }, wet);
					c = mulc(c, 0.85f + 0.3f * grain);
					c = mixc(c, RGB{ 0.42f, 0.34f, 0.25f }, clod * 0.4f);
					rough = 0.85f - 0.6f * wet;
					nstr = 1.2f;
					break;
				}
				case SURF_LITTER: {
					// листья: несколько слоёв ячеек Ворого с вытянутыми пятнами разного цвета, хвоя — штрихи
					h = 0.2f;
					c = RGB{ 0.16f, 0.11f, 0.07f };
					for (int layer = 0; layer < 3; layer++) {
						float f1, f2;
						uint32_t id;
						worley(x, y, 18 + layer * 7, seed + 31 * layer, f1, f2, id);
						const float leaf = sat((0.42f - f1) * 8.0f) * ((id >> 5) % 3 != 0 ? 1.0f : 0.0f);
						if (leaf > 0.0f) {
							static const RGB pal[5] = { { 0.55f, 0.30f, 0.10f }, { 0.62f, 0.45f, 0.15f },
								{ 0.40f, 0.20f, 0.08f }, { 0.50f, 0.38f, 0.22f }, { 0.35f, 0.28f, 0.15f } };
							RGB lc = pal[id % 5];
							lc = mulc(lc, 0.8f + 0.4f * h01(id, layer, seed));
							c = mixc(c, lc, leaf);
							h = std::max(h, 0.3f + 0.2f * layer + 0.15f * leaf);
						}
					}
					const float needles = ridged(x * 1.0f, y * 4.0f, 32, 2, seed + 77);
					c = mixc(c, RGB{ 0.42f, 0.30f, 0.16f }, sat((needles - 0.8f) * 4.0f) * 0.5f);
					rough = 0.85f;
					nstr = 2.5f;
					break;
				}
				case SURF_GRASS: {
					// травинки: много мелких вытянутых ячеек в случайных направлениях поверх тёмной дернины
					const float patch = fbm(x, y, 4, 4, seed + 5);
					float blades = 0.0f;
					for (int layer = 0; layer < 3; layer++) {
						float f1, f2;
						uint32_t id;
						const float wx = x + 0.02f * (fbm(x, y, 16, 2, seed + 50 + layer) - 0.5f);
						worley(wx, y, 48 + 16 * layer, seed + 60 + layer, f1, f2, id);
						blades = std::max(blades, sat((f2 - f1) * 2.5f) * (0.6f + 0.4f * h01(id, 3, seed)));
					}
					const float fine = fbm(x, y, 128, 2, seed + 9);
					h = 0.2f + 0.55f * blades + 0.25f * patch;
					RGB g = mixc(RGB{ 0.20f, 0.30f, 0.10f }, RGB{ 0.45f, 0.42f, 0.20f }, sat(patch * 1.6f - 0.45f));
					c = mixc(RGB{ 0.09f, 0.11f, 0.05f }, g, sat(blades * 1.4f));
					c = mulc(c, 0.85f + 0.3f * fine);
					rough = 0.9f;
					nstr = 1.5f;
					break;
				}
				case SURF_ROCK: {
					const float r = ridged(x, y, 4, 6, seed);
					float f1, f2;
					uint32_t id;
					const float wx = x + 0.08f * (fbm(x, y, 4, 4, seed + 20) - 0.5f);
					const float wy = y + 0.08f * (fbm(x, y, 4, 4, seed + 21) - 0.5f);
					worley(wx, wy, 5, seed + 11, f1, f2, id);
					// трещины не по всем границам ячеек и разной ширины
					const float cmask = sat((fbm(x, y, 8, 3, seed + 23) - 0.42f) * 5.0f);
					const float crack = 1.0f - (1.0f - sat((f2 - f1) * 9.0f)) * cmask;
					const float n = fbm(x, y, 16, 4, seed + 2);
					h = 0.15f + 0.6f * r * crack + 0.25f * n;
					c = mixc(RGB{ 0.28f, 0.27f, 0.25f }, RGB{ 0.52f, 0.50f, 0.46f }, sat(r * 0.8f + n * 0.4f));
					c = mixc(c, RGB{ 0.10f, 0.10f, 0.09f }, 1.0f - crack);
					c = mixc(c, RGB{ 0.45f, 0.40f, 0.33f }, sat(fbm(x, y, 3, 3, seed + 40) - 0.55f) * 1.5f);
					// слоистость (полосы по y с искажением) и лишайник
					const float strata = 0.5f + 0.5f * std::sin((y * 9.0f + 1.5f * fbm(x, y, 2, 3, seed + 41)) * 2.0f * (float)M_PI);
					c = mulc(c, 0.9f + 0.15f * strata);
					const float lich = sat((fbm(x, y, 12, 4, seed + 42) - 0.62f) * 6.0f) * crack;
					c = mixc(c, RGB{ 0.50f, 0.52f, 0.36f }, lich * 0.5f);
					rough = 0.8f;
					nstr = 4.0f;
					break;
				}
				case SURF_GRAVEL: {
					float f1, f2;
					uint32_t id;
					const float wx = x + 0.015f * (fbm(x, y, 16, 2, seed + 3) - 0.5f);
					worley(wx, y, 22, seed, f1, f2, id);
					float stone = sat(1.0f - f1 * f1 * 2.2f) * ((id & 7) != 0 ? 1.0f : 0.0f);
					float g1, g2;
					uint32_t id2;
					worley(x, y, 48, seed + 17, g1, g2, id2);
					const float small = sat(1.0f - g1 * g1 * 2.5f) * 0.6f;
					if (small > stone) {
						stone = small;
						id = id2;
					}
					h = stone * (0.7f + 0.3f * h01(id, 1, seed));
					const float g = 0.35f + 0.25f * h01(id, 2, seed);
					c = RGB{ g * 1.05f, g, g * 0.92f };
					c = mixc(RGB{ 0.18f, 0.16f, 0.13f }, c, sat(stone * 3.0f));
					rough = 0.7f;
					nstr = 3.0f;
					break;
				}
				case SURF_BEACH_SAND:
				case SURF_DESERT_SAND: {
					const bool desert = kind == SURF_DESERT_SAND;
					const float warp = fbm(x, y, 4, 3, seed + 3);
					const float rip = 0.5f + 0.5f * std::sin((y * (desert ? 18.0f : 26.0f) + warp * 2.5f) * 2.0f * (float)M_PI);
					const float fine = fbm(x, y, 64, 2, seed);
					h = (desert ? 0.65f : 0.35f) * rip + 0.35f * fine + 0.1f;
					c = desert ? mixc(RGB{ 0.70f, 0.52f, 0.33f }, RGB{ 0.82f, 0.64f, 0.42f }, fine)
							   : mixc(RGB{ 0.70f, 0.64f, 0.50f }, RGB{ 0.80f, 0.75f, 0.62f }, fine);
					c = mulc(c, 0.9f + 0.15f * rip);
					rough = 0.92f;
					nstr = desert ? 1.5f : 0.8f;
					break;
				}
				case SURF_SNOW: {
					const float n = fbm(x, y, 4, 5, seed);
					h = 0.4f + 0.3f * n;
					c = mixc(RGB{ 0.82f, 0.86f, 0.92f }, RGB{ 0.95f, 0.96f, 0.98f }, n);
					rough = 0.55f;
					nstr = 0.6f;
					break;
				}
			}
			H[k] = sat(h);
			R[k] = sat(rough);
			C[k] = c;
		}
	}
	// нормаль и AO из высоты (с заворотом — бесшовно)
	for (int j = 0; j < N; j++) {
		for (int i = 0; i < N; i++) {
			const size_t k = (size_t)j * N + i;
			const float hl = H[(size_t)j * N + wrap(i - 1, N)], hr = H[(size_t)j * N + wrap(i + 1, N)];
			const float hu = H[(size_t)wrap(j - 1, N) * N + i], hd = H[(size_t)wrap(j + 1, N) * N + i];
			float nx = (hl - hr) * nstr * N / 64.0f, ny = (hu - hd) * nstr * N / 64.0f, nz = 1.0f;
			const float l = std::sqrt(nx * nx + ny * ny + nz * nz);
			nx /= l;
			ny /= l;
			const float cav = sat(1.0f - std::max(0.0f, (hl + hr + hu + hd) * 0.25f - H[k]) * 6.0f);
			auto to8 = [](float v) { return (uint8_t)std::lround(sat(v) * 255.0f); };
			// цвет — sRGB (текстура помечается как sRGB)
			auto srgb = [&](float v) { return to8(v); };   // цвета рецептов заданы сразу в sRGB
			albedo_h[k * 4 + 0] = srgb(C[k].r);
			albedo_h[k * 4 + 1] = srgb(C[k].g);
			albedo_h[k * 4 + 2] = srgb(C[k].b);
			albedo_h[k * 4 + 3] = to8(H[k]);
			normal_r[k * 4 + 0] = to8(nx * 0.5f + 0.5f);
			normal_r[k * 4 + 1] = to8(ny * 0.5f + 0.5f);
			normal_r[k * 4 + 2] = to8(R[k]);
			normal_r[k * 4 + 3] = to8(cav);
		}
	}
}

} // namespace terra
