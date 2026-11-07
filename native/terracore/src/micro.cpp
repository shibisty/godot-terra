#include "micro.h"

#include <algorithm>
#include <cmath>
#include <queue>

namespace terra {

static constexpr double MPI = 3.14159265358979323846;

static inline uint32_t mh(uint32_t x) {
	x ^= x >> 16;
	x *= 0x7feb352dU;
	x ^= x >> 15;
	x *= 0x846ca68bU;
	x ^= x >> 16;
	return x;
}

static inline float mr(int64_t a, int64_t b, uint32_t c) {
	return (mh((uint32_t)a * 0x9E3779B1u ^ mh((uint32_t)b * 0x85EBCA77u ^ mh(c + 0x27d4eb2fu))) >> 8) *
			(1.0f / 16777216.0f);
}

static float vn(double x, double z, uint32_t seed) {
	const double fx0 = std::floor(x), fz0 = std::floor(z);
	const int64_t x0 = (int64_t)fx0, z0 = (int64_t)fz0;
	double fx = x - fx0, fz = z - fz0;
	fx = fx * fx * (3 - 2 * fx);
	fz = fz * fz * (3 - 2 * fz);
	const double a = mr(x0, z0, seed), b = mr(x0 + 1, z0, seed), c = mr(x0, z0 + 1, seed), d = mr(x0 + 1, z0 + 1, seed);
	return (float)((a + (b - a) * fx) * (1 - fz) + (c + (d - c) * fx) * fz - 0.5);
}

static float fbm(double x, double z, uint32_t seed) {
	return vn(x, z, seed) + 0.5f * vn(x * 2.03, z * 2.03, seed + 1) + 0.25f * vn(x * 4.1, z * 4.1, seed + 2);
}

// вес зоны z в клетке участка (i, j)
static float zone_w(const MicroParams &p, int z, double i, double j) {
	if (p.uniform_zone >= 0) {
		return z == p.uniform_zone ? 1.0f : 0.0f;
	}
	if (!p.zone_info || p.zw <= 0 || p.zh <= 0) {
		return 0.0f;
	}
	const int zx = std::clamp((int)std::floor(p.zoff_x + (i + 0.5) / p.zratio), 0, p.zw - 1);
	const int zz = std::clamp((int)std::floor(p.zoff_z + (j + 0.5) / p.zratio), 0, p.zh - 1);
	const uint32_t v = (uint32_t)p.zone_info[(size_t)zz * p.zw + zx];
	const int z1 = (int)(v & 255u), z2 = (int)((v >> 8) & 255u);
	const float w1 = ((v >> 16) & 255u) / 255.0f;
	float w = 0.0f;
	if (z1 == z) {
		w += z2 == 255 ? 1.0f : w1;
	}
	if (z2 == z && z2 != 255) {
		w += 1.0f - w1;
	}
	return w;
}

// точки решётки с разбросом в мировых координатах, покрывающие участок с запасом margin
template <typename F>
static void points(const MicroParams &p, int W, int H, float density, float margin, uint32_t seed, F &&fn) {
	const double g = 1.0 / std::sqrt(std::max(1e-5f, density));
	const double x0 = p.origin_x - margin, z0 = p.origin_z - margin;
	const double x1 = p.origin_x + (W - 1) * p.cell + margin, z1 = p.origin_z + (H - 1) * p.cell + margin;
	const int64_t gi0 = (int64_t)std::floor(x0 / g), gi1 = (int64_t)std::floor(x1 / g);
	const int64_t gj0 = (int64_t)std::floor(z0 / g), gj1 = (int64_t)std::floor(z1 / g);
	for (int64_t gj = gj0; gj <= gj1; gj++) {
		for (int64_t gi = gi0; gi <= gi1; gi++) {
			const double px = (gi + mr(gi, gj, seed)) * g, pz = (gj + mr(gi, gj, seed + 1)) * g;
			fn(px, pz, gi, gj);
		}
	}
}

void micro_relief(const float *h, int W, int H, const MicroParams &p, float *out) {
	const size_t N = (size_t)W * H;
	std::fill(out, out + N, 0.0f);
	if (N == 0) {
		return;
	}
	const double cs = p.cell;
	// какие зоны есть в участке
	const int NZ = (int)p.zones.size();
	std::vector<std::vector<float>> zwt(NZ);
	for (int z = 0; z < NZ; z++) {
		if (p.zones[z].empty()) {
			continue;
		}
		std::vector<float> w(N);
		float mx = 0.0f;
		for (int j = 0; j < H; j++) {
			for (int i = 0; i < W; i++) {
				const float v = zone_w(p, z, i, j);
				w[(size_t)j * W + i] = v;
				mx = std::max(mx, v);
			}
		}
		if (mx > 0.01f) {
			zwt[z].swap(w);
		}
	}
	auto wat = [&](int z, double x, double zz) {
		const int i = std::clamp((int)std::lround((x - p.origin_x) / cs), 0, W - 1);
		const int j = std::clamp((int)std::lround((zz - p.origin_z) / cs), 0, H - 1);
		return zwt[z][(size_t)j * W + i];
	};
	// производные поля — по требованию
	std::vector<float> hs, slope, area;
	auto need_smooth = [&]() {
		if (!hs.empty()) {
			return;
		}
		// размытые высоты (≈ 3 м): горизонтали для ступеней, уклон без мелочи
		const int r = std::max(1, (int)std::lround(3.0 / cs));
		std::vector<float> t(N);
		hs.assign(N, 0.0f);
		for (int j = 0; j < H; j++) {
			double s = 0;
			int c = 0;
			for (int i = -r; i <= r; i++) {
				if (i >= 0 && i < W) {
					s += h[(size_t)j * W + i];
					c++;
				}
			}
			for (int i = 0; i < W; i++) {
				t[(size_t)j * W + i] = (float)(s / std::max(1, c));
				const int a = i - r, b = i + r + 1;
				if (a >= 0) {
					s -= h[(size_t)j * W + a];
					c--;
				}
				if (b < W) {
					s += h[(size_t)j * W + b];
					c++;
				}
			}
		}
		for (int i = 0; i < W; i++) {
			double s = 0;
			int c = 0;
			for (int j = -r; j <= r; j++) {
				if (j >= 0 && j < H) {
					s += t[(size_t)j * W + i];
					c++;
				}
			}
			for (int j = 0; j < H; j++) {
				hs[(size_t)j * W + i] = (float)(s / std::max(1, c));
				const int a = j - r, b = j + r + 1;
				if (a >= 0) {
					s -= t[(size_t)a * W + i];
					c--;
				}
				if (b < H) {
					s += t[(size_t)b * W + i];
					c++;
				}
			}
		}
		slope.assign(N, 0.0f);
		for (int j = 0; j < H; j++) {
			for (int i = 0; i < W; i++) {
				const int i0 = std::max(0, i - 1), i1 = std::min(W - 1, i + 1);
				const int j0 = std::max(0, j - 1), j1 = std::min(H - 1, j + 1);
				const double gx = (hs[(size_t)j * W + i1] - hs[(size_t)j * W + i0]) / ((i1 - i0) * cs);
				const double gz = (hs[(size_t)j1 * W + i] - hs[(size_t)j0 * W + i]) / ((j1 - j0) * cs);
				slope[(size_t)j * W + i] = (float)(std::atan(std::sqrt(gx * gx + gz * gz)) * 180.0 / MPI);
			}
		}
	};
	std::vector<int> rcv;
	std::vector<float> sto;
	auto need_area = [&]() {
		if (!area.empty()) {
			return;
		}
		// сток D8 по рельефу без ям (priority-flood + ε): водосбор м² и уклон к приёмнику
		std::vector<double> hf(h, h + N);
		typedef std::pair<double, int> PI;
		std::priority_queue<PI, std::vector<PI>, std::greater<PI>> pq;
		std::vector<uint8_t> seen(N, 0);
		std::vector<int> order;
		order.reserve(N);
		for (int i = 0; i < W; i++) {
			for (int j : { 0, H - 1 }) {
				const int q = j * W + i;
				if (!seen[q]) {
					seen[q] = 1;
					pq.push({ hf[q], q });
				}
			}
		}
		for (int j = 0; j < H; j++) {
			for (int i : { 0, W - 1 }) {
				const int q = j * W + i;
				if (!seen[q]) {
					seen[q] = 1;
					pq.push({ hf[q], q });
				}
			}
		}
		static const int DI[8] = { 1, -1, 0, 0, 1, 1, -1, -1 }, DJ[8] = { 0, 0, 1, -1, 1, -1, 1, -1 };
		rcv.assign(N, -1);
		while (!pq.empty()) {
			const PI t = pq.top();
			pq.pop();
			order.push_back(t.second);
			const int i = t.second % W, j = t.second / W;
			for (int d = 0; d < 8; d++) {
				const int ii = i + DI[d], jj = j + DJ[d];
				if (ii < 0 || jj < 0 || ii >= W || jj >= H) {
					continue;
				}
				const int q = jj * W + ii;
				if (seen[q]) {
					continue;
				}
				seen[q] = 1;
				if (hf[q] <= t.first) {
					hf[q] = t.first + 1e-5;
				}
				rcv[q] = t.second;
				pq.push({ hf[q], q });
			}
		}
		area.assign(N, (float)(cs * cs));
		sto.assign(N, 0.0f);
		for (size_t s = N; s-- > 0;) {
			const int q = order[s];
			const int r = rcv[q];
			if (r >= 0) {
				area[r] += area[q];
				const double dx = ((q % W) - (r % W)) * cs, dz = ((q / W) - (r / W)) * cs;
				sto[q] = (float)std::max(0.0, (h[q] - h[r]) / std::sqrt(dx * dx + dz * dz));
			}
		}
	};
	const float S = p.strength;
	for (int z = 0; z < NZ; z++) {
		if (zwt[z].empty()) {
			continue;
		}
		const std::vector<float> &zw = zwt[z];
		for (size_t oi = 0; oi < p.zones[z].size(); oi++) {
			const MicroOp &o = p.zones[z][oi];
			const uint32_t sd = p.seed * 7919u + (uint32_t)z * 131u + (uint32_t)oi * 17u;
			const float A = o.amount * S;
			if (A == 0.0f) {
				continue;
			}
			if (o.op == "rough") {
				const double sc = std::max(0.1f, o.scale);
				for (int j = 0; j < H; j++) {
					for (int i = 0; i < W; i++) {
						const size_t q = (size_t)j * W + i;
						if (zw[q] <= 0.0f) {
							continue;
						}
						out[q] += A * zw[q] * o.h1 * 2.0f *
								fbm((p.origin_x + i * cs) / sc, (p.origin_z + j * cs) / sc, sd);
					}
				}
			} else if (o.op == "hummocks" || o.op == "hollows" || o.op == "blocks" || o.op == "treefall") {
				const bool blocks = o.op == "blocks", tf = o.op == "treefall";
				const float sign = o.op == "hollows" ? -1.0f : 1.0f;
				const float margin = std::max(o.r1, 0.1f) * (tf ? 2.0f : 1.0f) + (float)cs;
				points(p, W, H, o.density, margin, sd, [&](double px, double pz, int64_t gi, int64_t gj) {
					const float w = wat(z, px, pz);
					if (w <= 0.02f) {
						return;
					}
					// у кочек — доля точек ∝ весу (на краю зоны реже, а не мельче)
					if (mr(gi, gj, sd + 9) > w) {
						return;
					}
					const float r = o.r0 + (o.r1 - o.r0) * mr(gi, gj, sd + 2);
					const float hh = o.h0 + (o.h1 - o.h0) * mr(gi, gj, sd + 3);
					const float ang = (float)(mr(gi, gj, sd + 4) * 2.0 * MPI);
					const float ca = std::cos(ang), sa = std::sin(ang);
					const float ext = tf ? r * 2.2f : r * (blocks ? 1.5f : 1.0f);
					const int i0 = std::max(0, (int)std::floor((px - ext - p.origin_x) / cs));
					const int i1 = std::min(W - 1, (int)std::ceil((px + ext - p.origin_x) / cs));
					const int j0 = std::max(0, (int)std::floor((pz - ext - p.origin_z) / cs));
					const int j1 = std::min(H - 1, (int)std::ceil((pz + ext - p.origin_z) / cs));
					// вытянутость глыбы
					const float ax = 1.0f, az = blocks ? 0.55f + 0.45f * mr(gi, gj, sd + 5) : 1.0f;
					for (int j = j0; j <= j1; j++) {
						for (int i = i0; i <= i1; i++) {
							const double dx = p.origin_x + i * cs - px, dz = p.origin_z + j * cs - pz;
							const double u = (dx * ca + dz * sa), v = (-dx * sa + dz * ca);
							float d = 0.0f;
							if (tf) {
								// яма у ствола, бугор (корневая пластина, перевёрнутая с землёй) — вперёд по падению
								const double dp = std::sqrt((u + 0.45 * r) * (u + 0.45 * r) + v * v) / r;
								const double dm = std::sqrt(std::pow((u - 0.75 * r) / 0.8, 2.0) + std::pow(v / 1.1, 2.0)) / r;
								if (dp < 1.0) {
									d -= 0.8f * hh * (float)std::pow(1.0 - dp * dp, 2.0);
								}
								if (dm < 1.0) {
									d += hh * (float)std::pow(1.0 - dm * dm, 1.5);
								}
							} else if (blocks) {
								const double rr = std::pow(std::pow(std::fabs(u / (r * ax)), 3.0) +
														std::pow(std::fabs(v / (r * az)), 3.0), 1.0 / 3.0);
								if (rr < 1.0) {
									d = hh * (float)(1.0 - std::pow(rr, 6.0));
								}
							} else {
								const double dd = (u * u + v * v) / (r * r);
								if (dd < 1.0) {
									d = sign * hh * (float)((1.0 - dd) * (1.0 - dd));
								}
							}
							if (d != 0.0f) {
								out[(size_t)j * W + i] += A * d;
							}
						}
					}
				});
			} else if (o.op == "terracettes") {
				need_smooth();
				const double st = std::max(0.05f, o.step);
				for (int j = 0; j < H; j++) {
					for (int i = 0; i < W; i++) {
						const size_t q = (size_t)j * W + i;
						if (zw[q] <= 0.0f) {
							continue;
						}
						const float sl = slope[q];
						const float win = (float)(std::clamp((sl - o.s0) / 4.0, 0.0, 1.0) * std::clamp((o.s1 - sl) / 4.0, 0.0, 1.0));
						if (win <= 0.0f) {
							continue;
						}
						const double x = p.origin_x + i * cs, zz = p.origin_z + j * cs;
						// тропы — пятнами и с разрывами, извилистые
						const float patch = (float)std::clamp((fbm(x / 14.0, zz / 14.0, sd + 5) + 0.05) / 0.25, 0.0, 1.0);
						if (patch <= 0.0f) {
							continue;
						}
						const double ph = hs[q] / st + 0.8 * fbm(x / 6.0, zz / 6.0, sd);
						const double f = ph - std::floor(ph);
						const double t = f < 0.75 ? 0.0 : (f - 0.75) / 0.25;
						const double stair = std::floor(ph) + t * t * (3 - 2 * t);
						out[q] += A * zw[q] * win * patch * (float)((stair - ph + 0.375) * st) * (o.h1 / std::max(0.01f, o.step));
					}
				}
			} else if (o.op == "gullies") {
				need_area();
				std::vector<float> cut(N, 0.0f);
				const double sa0 = std::sqrt(std::max(1.0f, o.a0));
				for (size_t q = 0; q < N; q++) {
					if (zw[q] <= 0.0f || area[q] <= o.a0) {
						continue;
					}
					cut[q] = (float)std::min((double)o.h1, o.k * (std::sqrt((double)area[q]) - sa0) * sto[q]) * zw[q];
				}
				// V-профиль: размыть врезание на ±(ширина ∝ глубине)
				std::vector<float> c2 = cut;
				for (int pass = 0; pass < 2; pass++) {
					for (int j = 1; j < H - 1; j++) {
						for (int i = 1; i < W - 1; i++) {
							const size_t q = (size_t)j * W + i;
							const float m = std::max({ c2[q - 1], c2[q + 1], c2[q - W], c2[q + W] }) * 0.5f;
							cut[q] = std::max(cut[q], m);
						}
					}
					c2 = cut;
				}
				for (size_t q = 0; q < N; q++) {
					out[q] -= A * cut[q];
				}
			} else if (o.op == "polygons") {
				const double c = std::max(1.0f, o.scale);
				for (int j = 0; j < H; j++) {
					for (int i = 0; i < W; i++) {
						const size_t q = (size_t)j * W + i;
						if (zw[q] <= 0.0f) {
							continue;
						}
						const double x = (p.origin_x + i * cs) / c, zz = (p.origin_z + j * cs) / c;
						const int64_t cx = (int64_t)std::floor(x), cz = (int64_t)std::floor(zz);
						double f1 = 1e9, f2 = 1e9;
						for (int b = -1; b <= 1; b++) {
							for (int a = -1; a <= 1; a++) {
								const double sx = cx + a + 0.15 + 0.7 * mr(cx + a, cz + b, sd);
								const double sz = cz + b + 0.15 + 0.7 * mr(cx + a, cz + b, sd + 1);
								const double d = (x - sx) * (x - sx) + (zz - sz) * (zz - sz);
								if (d < f1) {
									f2 = f1;
									f1 = d;
								} else if (d < f2) {
									f2 = d;
								}
							}
						}
						const double e = (std::sqrt(f2) - std::sqrt(f1)) * 0.5 * c;   // м до границы
						const double rim = std::exp(-std::pow(e / std::max(0.05f, o.width), 2.0));
						out[q] += A * zw[q] * (float)((rim - 0.35) * o.h1);
					}
				}
			}
		}
	}
}

} // namespace terra
