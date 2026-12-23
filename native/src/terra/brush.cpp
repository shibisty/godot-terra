#include "brush.h"
#include "spectral.h"

#include "../thirdparty/FastNoiseLite.h"
#include "tile_codec.h"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <thread>
#include <unordered_map>

namespace terra {

static inline double sstep(double a, double b, double x) {
	if (b <= a) {
		return x < a ? 0.0 : 1.0;
	}
	double t = (x - a) / (b - a);
	t = t < 0 ? 0 : (t > 1 ? 1 : t);
	return t * t * (3 - 2 * t);
}

static inline uint64_t ckey(int64_t x, int64_t z) {
	return ((uint64_t)(uint32_t)(int32_t)x << 32) | (uint64_t)(uint32_t)(int32_t)z;
}

namespace {

struct Ctx {
	const std::vector<const float *> *src;
	const std::vector<int64_t> *tx;
	const std::vector<int64_t> *tz;
	std::unordered_map<uint64_t, int> idx;
	int n;
	// исходная высота в глобальном отсчёте (gx, gz) уровня; NaN — нет тайла / пустота
	float at(int64_t gx, int64_t gz) const {
		const int m = n - 1;
		int64_t cx = gx >= 0 ? gx / m : -((-gx + m - 1) / m);
		int64_t cz = gz >= 0 ? gz / m : -((-gz + m - 1) / m);
		// отсчёт на границе есть в двух тайлах — берём тот, где он «левый/верхний», если такой есть
		for (int a = 0; a < 2; a++) {
			for (int b = 0; b < 2; b++) {
				const int64_t txx = cx - a, tzz = cz - b;
				auto it = idx.find(ckey(txx, tzz));
				if (it == idx.end()) {
					continue;
				}
				const int64_t li = gx - txx * m, lj = gz - tzz * m;
				if (li < 0 || lj < 0 || li >= n || lj >= n) {
					continue;
				}
				const float *t = (*src)[it->second];
				if (t) {
					return t[(size_t)lj * n + li];
				}
			}
		}
		return NAN;
	}
};

} // namespace

int64_t brush_apply(const std::vector<const float *> &src, const std::vector<float *> &dst,
		const std::vector<int64_t> &tx, const std::vector<int64_t> &tz, int n, const BrushParams &p,
		const float *stamp, std::vector<int64_t> &changed, const std::vector<const uint8_t *> *lock) {
	const size_t count = src.size();
	if (lock && (lock->size() != count || p.op != BRUSH_SMOOTH)) {
		lock = nullptr;
	}
	changed.assign(count, 0);
	if (count == 0) {
		return 0;
	}
	Ctx ctx;
	ctx.src = &src;
	ctx.tx = &tx;
	ctx.tz = &tz;
	ctx.n = n;
	for (size_t i = 0; i < count; i++) {
		ctx.idx[ckey(tx[i], tz[i])] = (int)i;
	}
	const int m = n - 1;
	const double sp = p.spacing;
	const double ccx = p.cx / sp, ccz = p.cz / sp;   // центр в глобальных отсчётах
	const double rs = p.radius / sp, r2 = p.radius * p.radius;
	const double cr = std::cos(p.stamp_rot), sr = std::sin(p.stamp_rot);

	auto work = [&](size_t t) {
		const float *s = src[t];
		float *d = dst[t];
		if (!s || !d) {
			return;
		}
		const uint8_t *lk = lock ? (*lock)[t] : nullptr;
		const int64_t g0x = tx[t] * m, g0z = tz[t] * m;
		const int i0 = (int)std::max<int64_t>(0, (int64_t)std::floor(ccx - rs) - g0x);
		const int i1 = (int)std::min<int64_t>(n - 1, (int64_t)std::ceil(ccx + rs) - g0x);
		const int j0 = (int)std::max<int64_t>(0, (int64_t)std::floor(ccz - rs) - g0z);
		const int j1 = (int)std::min<int64_t>(n - 1, (int64_t)std::ceil(ccz + rs) - g0z);
		if (i0 > i1 || j0 > j1) {
			return;
		}
		fastnoiselite::FastNoiseLite nz;
		if (p.op == BRUSH_NOISE) {
			nz.SetNoiseType(fastnoiselite::FastNoiseLite::NoiseType_OpenSimplex2);
			nz.SetSeed(p.noise_seed);
			nz.SetFrequency((float)p.noise_freq);
			nz.SetFractalType(fastnoiselite::FastNoiseLite::FractalType_FBm);
			nz.SetFractalOctaves(4);
		}
		int64_t ch = 0;
		for (int j = j0; j <= j1; j++) {
			const double dz = (double(g0z + j) - ccz) * sp;
			const double dz2 = dz * dz;
			if (dz2 >= r2) {
				continue;
			}
			for (int i = i0; i <= i1; i++) {
				const double dx = (double(g0x + i) - ccx) * sp;
				const double d2 = dx * dx + dz2;
				if (d2 >= r2) {
					continue;
				}
				const size_t k = (size_t)j * n + i;
				const float h = s[k];
				if (std::isnan(h)) {
					continue;
				}
				const double dd = std::sqrt(d2);
				const double w = brush_weight(p, dd);
				if (w <= 0.0) {
					continue;
				}
				double v = h;
				switch (p.op) {
					case BRUSH_RAISE:
						v = h + p.strength * p.dt * w;
						break;
					case BRUSH_SMOOTH: {
						if (lk && lk[k]) {
							break;      // закрытый отсчёт не меняется; в среднее соседей он входит (его высота верна)
						}
						double sum = 0;
						int c = 0;
						for (int b = -1; b <= 1; b++) {
							for (int a = -1; a <= 1; a++) {
								const int ii = i + a, jj = j + b;
								float q;
								if (ii >= 0 && jj >= 0 && ii < n && jj < n) {
									q = s[(size_t)jj * n + ii];
								} else {
									q = ctx.at(g0x + ii, g0z + jj);
								}
								if (!std::isnan(q)) {
									sum += q;
									c++;
								}
							}
						}
						if (c > 0) {
							const double kk = std::min(1.0, std::max(0.0, p.strength * w));
							v = h + (sum / c - h) * kk;
						}
						break;
					}
					case BRUSH_FLATTEN: {
						const double kk = std::min(1.0, std::max(0.0, p.strength * w));
						v = h + (p.target - h) * kk;
						break;
					}
					case BRUSH_NOISE:
						v = h + p.strength * p.dt * w * nz.GetNoise(double(g0x + i) * sp, double(g0z + j) * sp);
						break;
					case BRUSH_STAMP: {
						if (!stamp || p.stamp_size < 2) {
							break;
						}
						const double u = (cr * dx + sr * dz) / (2 * p.radius) + 0.5;
						const double vv = (-sr * dx + cr * dz) / (2 * p.radius) + 0.5;
						if (u < 0 || u > 1 || vv < 0 || vv > 1) {
							break;
						}
						const double fx = u * (p.stamp_size - 1), fz = vv * (p.stamp_size - 1);
						const int x0 = std::min((int)fx, p.stamp_size - 2), z0 = std::min((int)fz, p.stamp_size - 2);
						const double ax = fx - x0, az = fz - z0;
						const float *s0 = stamp + (size_t)z0 * p.stamp_size + x0;
						const double sv = (s0[0] * (1 - ax) + s0[1] * ax) * (1 - az) +
								(s0[p.stamp_size] * (1 - ax) + s0[p.stamp_size + 1] * ax) * az;
						if (p.stamp_mode == 1) {
							v = std::max<double>(h, h + (p.target + sv * p.stamp_height - h) * w);
						} else {
							v = h + sv * p.stamp_height * w * p.strength;
						}
						break;
					}
					case BRUSH_SET:
						if (w > 0.5) {
							v = p.target;
						}
						break;
					case BRUSH_SPECTRAL: {
						if (!stamp || p.stamp_size < 4 || p.field_period <= 0) {
							break;
						}
						const double sv = spectral_sample(stamp, p.stamp_size, p.field_period, double(g0x + i) * sp,
								double(g0z + j) * sp);
						const double off = p.stamp_mode == 1 ? p.field_mean : 0.0;
						v = h + p.strength * p.dt * w * (sv - off) * p.stamp_height;
						break;
					}
					case BRUSH_TERRACE: {
						const double st = std::max(0.05, std::fabs(p.stamp_height));
						// ступень с мягким уступом: внутри ступени ровно, у края — короткий откос (доля 0.2 шага)
						const double rel = (h - p.target) / st;
						const double fl = std::floor(rel);
						const double fr = rel - fl;
						const double edge = 0.2;
						const double shaped = fl + (fr > 1.0 - edge ? (fr - (1.0 - edge)) / edge : 0.0);
						const double tgt = p.target + shaped * st;
						const double kk = std::min(1.0, std::max(0.0, p.strength * w));
						v = h + (tgt - h) * kk;
						break;
					}
				}
				const float nv = (float)v;
				if (nv != h) {
					d[k] = nv;
					ch++;
				}
			}
		}
		changed[t] = ch;
	};

	const unsigned hw = std::max(1u, std::min(16u, std::thread::hardware_concurrency()));
	if (count == 1 || hw == 1) {
		for (size_t t = 0; t < count; t++) {
			work(t);
		}
	} else {
		std::atomic<size_t> next(0);
		std::vector<std::thread> pool;
		const unsigned nt = (unsigned)std::min<size_t>(hw, count);
		for (unsigned k = 0; k < nt; k++) {
			pool.emplace_back([&]() {
				for (;;) {
					const size_t t = next.fetch_add(1);
					if (t >= count) {
						break;
					}
					work(t);
				}
			});
		}
		for (auto &th : pool) {
			th.join();
		}
	}
	int64_t total = 0;
	for (int64_t c : changed) {
		total += c;
	}
	return total;
}

double brush_weight(const BrushParams &p, double d) {
	const double R = std::max(p.radius, 1e-9);
	const double x = d / R;
	if (x >= 1.0) {
		return 0.0;
	}
	switch (p.falloff) {
		case 1:
			return 1.0 - x;
		case 2:
			return std::sqrt(std::max(0.0, 1.0 - x * x));
		case 3:
			return x < std::max(0.0, std::min(0.999, p.hardness)) ? 1.0 : 1.0 - sstep(p.hardness, 1.0, x);
		case 4:
			return std::pow(1.0 - x, std::max(0.5, p.power));
		case 5: {
			const double s = 1.0 / std::max(0.5, p.power);
			return std::exp(-0.5 * x * x / (s * s)) * (1.0 - sstep(0.85, 1.0, x));
		}
		default:
			return 1.0 - sstep(p.hardness * R, R, d);
	}
}

uint32_t control_paint(uint32_t c, uint32_t s, double k) {
	uint32_t b = c & 63u, o = (c >> 6) & 63u, bl = (c >> 12) & 255u;
	const uint32_t flags = c & (15u << 20);
	k = k < 0 ? 0 : (k > 1 ? 1 : k);
	if (k <= 0) {
		return c;
	}
	s &= 63u;
	double t = bl / 255.0;
	int dir = 0;   // куда должна сдвинуться доля overlay (для шага не меньше 1/255)
	if (s == b && (bl == 0 || o != s)) {
		t = t * (1 - k);
		dir = -1;
	} else if (s == o) {
		t = t + (1 - t) * k;
		dir = 1;
	} else if (bl <= 127) {
		o = s;      // слабый overlay вытесняется новой поверхностью
		t = k;
		bl = 0;
		dir = 1;
	} else {
		b = o;      // overlay сильнее — он становится основой
		o = s;
		t = k;
		bl = 0;
		dir = 1;
	}
	int nb = (int)std::lround(t * 255.0);
	if (nb == (int)bl && dir != 0) {
		nb += dir;
	}
	nb = nb < 0 ? 0 : (nb > 255 ? 255 : nb);
	if (nb >= 255) {
		b = o;
		nb = 0;
	}
	if (nb == 0) {
		o = b;
	}
	return b | (o << 6) | ((uint32_t)nb << 12) | flags;
}

uint32_t hint_paint(uint32_t c, int channel, double value, double k) {
	k = k < 0 ? 0 : (k > 1 ? 1 : k);
	if (k <= 0) {
		return c;
	}
	int r = c & 255, g = (c >> 8) & 255, b = (c >> 16) & 255, a = (c >> 24) & 255;
	auto toward = [&](int v, double target) {
		const double nv = v + (target - v) * k;
		int out = (int)std::lround(nv);
		if (out == v && std::fabs(target - v) >= 1.0) {
			out += target > v ? 1 : -1;     // шаг не меньше 1
		}
		return out < 0 ? 0 : (out > 255 ? 255 : out);
	};
	switch (channel) {
		case 0:
			r = toward(r, 128.0 + 127.0 * std::max(-1.0, std::min(1.0, value)));
			break;
		case 1:
			g = toward(g, 128.0 + 127.0 * std::max(-1.0, std::min(1.0, value)));
			break;
		case 2: {
			const int z = (int)value;
			if (z <= 0) {
				a = toward(a, 0.0);
			} else if (b == z || a == 0) {
				b = z;
				a = toward(a, 255.0);
			} else {
				a = toward(a, 0.0);     // сначала ослабить чужую подсказку
				if (a == 0) {
					b = z;
				}
			}
			if (a == 0) {
				b = 0;
			}
			break;
		}
		default:
			r = toward(r, 128.0);
			g = toward(g, 128.0);
			a = toward(a, 0.0);
			if (a == 0) {
				b = 0;
			}
			break;
	}
	return (uint32_t)r | ((uint32_t)g << 8) | ((uint32_t)b << 16) | ((uint32_t)a << 24);
}

uint32_t snow_paint(uint32_t c, double target, double k) {
	const int old = (int)((c >> 20) & 15u);
	const double v = old / 15.0;
	k = std::clamp(k, 0.0, 1.0);
	int q = (int)std::lround((v + (std::clamp(target, 0.0, 1.0) - v) * k) * 15.0);
	if (q == old && k > 0.05 && std::fabs(target - v) > 0.5 / 15.0) {
		q += target > v ? 1 : -1;
	}
	q = std::clamp(q, 0, 15);
	return (c & ~(15u << 20)) | ((uint32_t)q << 20);
}

int64_t paint_apply(const std::vector<const uint32_t *> &src, const std::vector<uint32_t *> &dst,
		const std::vector<int64_t> &tx, const std::vector<int64_t> &tz, int n, const BrushParams &p,
		std::vector<int64_t> &changed) {
	const size_t count = src.size();
	changed.assign(count, 0);
	const int m = n - 1;
	const double sp = p.spacing;
	const double ccx = p.cx / sp, ccz = p.cz / sp;
	const double rmax = p.radius * (1.0 + 0.5 * std::max(0.0, p.edge_noise));
	const double rs = rmax / sp, r2 = rmax * rmax;
	auto work = [&](size_t t) {
		const uint32_t *s = src[t];
		uint32_t *d = dst[t];
		if (!s || !d) {
			return;
		}
		const int64_t g0x = tx[t] * m, g0z = tz[t] * m;
		const int i0 = (int)std::max<int64_t>(0, (int64_t)std::floor(ccx - rs) - g0x);
		const int i1 = (int)std::min<int64_t>(n - 1, (int64_t)std::ceil(ccx + rs) - g0x);
		const int j0 = (int)std::max<int64_t>(0, (int64_t)std::floor(ccz - rs) - g0z);
		const int j1 = (int)std::min<int64_t>(n - 1, (int64_t)std::ceil(ccz + rs) - g0z);
		if (i0 > i1 || j0 > j1) {
			return;
		}
		fastnoiselite::FastNoiseLite nz;
		nz.SetNoiseType(fastnoiselite::FastNoiseLite::NoiseType_OpenSimplex2);
		nz.SetSeed(p.noise_seed);
		nz.SetFrequency((float)p.noise_freq);
		nz.SetFractalType(fastnoiselite::FastNoiseLite::FractalType_FBm);
		nz.SetFractalOctaves(3);
		int64_t ch = 0;
		for (int j = j0; j <= j1; j++) {
			const double dz = (double(g0z + j) - ccz) * sp;
			for (int i = i0; i <= i1; i++) {
				const double dx = (double(g0x + i) - ccx) * sp;
				const double d2 = dx * dx + dz * dz;
				if (d2 >= r2) {
					continue;
				}
				double dd = std::sqrt(d2);
				if (p.edge_noise > 0) {
					// рваный край: расстояние искажается шумом в мировых координатах (тот же край у соседних тайлов)
					dd *= 1.0 - 0.5 * p.edge_noise * nz.GetNoise(double(g0x + i) * sp, double(g0z + j) * sp);
				}
				const double w = brush_weight(p, dd);
				if (w <= 0.0) {
					continue;
				}
				const size_t k = (size_t)j * n + i;
				const uint32_t nv = p.hint_channel >= 0 ? hint_paint(s[k], p.hint_channel, p.hint_value, p.strength * w)
						: (p.hint_channel == -2 ? snow_paint(s[k], p.hint_value, p.strength * w)
												: control_paint(s[k], (uint32_t)p.surface, p.strength * w));
				if (nv != s[k]) {
					d[k] = nv;
					ch++;
				}
			}
		}
		changed[t] = ch;
	};
	const unsigned hw = std::max(1u, std::min(16u, std::thread::hardware_concurrency()));
	if (count <= 1 || hw == 1) {
		for (size_t t = 0; t < count; t++) {
			work(t);
		}
	} else {
		std::atomic<size_t> next(0);
		std::vector<std::thread> pool;
		const unsigned nt = (unsigned)std::min<size_t>(hw, count);
		for (unsigned q = 0; q < nt; q++) {
			pool.emplace_back([&]() {
				for (;;) {
					const size_t t = next.fetch_add(1);
					if (t >= count) {
						break;
					}
					work(t);
				}
			});
		}
		for (auto &th : pool) {
			th.join();
		}
	}
	int64_t total = 0;
	for (int64_t c : changed) {
		total += c;
	}
	return total;
}

void downsample_merge(const float *const children[4], int n, float *parent) {
	std::vector<float> d((size_t)n * n);
	downsample_heights(children, n, d.data());
	for (size_t i = 0; i < d.size(); i++) {
		if (!std::isnan(d[i])) {
			parent[i] = d[i];
		}
	}
}

} // namespace terra
