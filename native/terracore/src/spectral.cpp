#include "spectral.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <complex>
#include <cstring>
#include <functional>
#include <mutex>
#include <thread>

namespace terra {

static constexpr double kPi = 3.14159265358979323846;

using cf = std::complex<float>;

static void par(int count, const std::function<void(int, int)> &fn) {
	const int nt = (int)std::max(1u, std::min(16u, std::thread::hardware_concurrency()));
	if (nt <= 1 || count < 64) {
		fn(0, count);
		return;
	}
	std::vector<std::thread> th;
	const int step = (count + nt - 1) / nt;
	for (int t = 0; t < nt; t++) {
		const int a = t * step, b = std::min(count, a + step);
		if (a < b) {
			th.emplace_back(fn, a, b);
		}
	}
	for (auto &t : th) {
		t.join();
	}
}

// обратное БПФ (знак +) по месту, n — степень двойки, без деления на n
static void fft1d(cf *a, int n, const std::vector<cf> &tw) {
	for (int i = 1, j = 0; i < n; i++) {
		int bit = n >> 1;
		for (; j & bit; bit >>= 1) {
			j ^= bit;
		}
		j ^= bit;
		if (i < j) {
			std::swap(a[i], a[j]);
		}
	}
	for (int len = 2; len <= n; len <<= 1) {
		const int half = len >> 1, st = n / len;
		for (int i = 0; i < n; i += len) {
			for (int k = 0; k < half; k++) {
				const cf u = a[i + k], v = a[i + k + half] * tw[(size_t)k * st];
				a[i + k] = u + v;
				a[i + k + half] = u - v;
			}
		}
	}
}

static void ifft2d(std::vector<cf> &a, int n, const std::vector<cf> &tw) {
	par(n, [&](int j0, int j1) {
		for (int j = j0; j < j1; j++) {
			fft1d(a.data() + (size_t)j * n, n, tw);
		}
	});
	par(n, [&](int i0, int i1) {
		std::vector<cf> col(n);
		for (int i = i0; i < i1; i++) {
			for (int j = 0; j < n; j++) {
				col[j] = a[(size_t)j * n + i];
			}
			fft1d(col.data(), n, tw);
			for (int j = 0; j < n; j++) {
				a[(size_t)j * n + i] = col[j];
			}
		}
	});
}

static inline uint64_t smix(uint64_t x) {
	x += 0x9E3779B97F4A7C15ull;
	x = (x ^ (x >> 30)) * 0xBF58476D1CE4E5B9ull;
	x = (x ^ (x >> 27)) * 0x94D049BB133111EBull;
	return x ^ (x >> 31);
}

static inline double u01(uint64_t h) {
	return ((h >> 11) + 0.5) * (1.0 / 9007199254740992.0);
}

static inline float bilin(const std::vector<float> &f, int n, double x, double z) {
	const double fx = std::floor(x), fz = std::floor(z);
	const double ax = x - fx, az = z - fz;
	const int x0 = ((int)fx % n + n) % n, z0 = ((int)fz % n + n) % n;
	const int x1 = (x0 + 1) % n, z1 = (z0 + 1) % n;
	const float *r0 = f.data() + (size_t)z0 * n, *r1 = f.data() + (size_t)z1 * n;
	return (float)((r0[x0] * (1 - ax) + r0[x1] * ax) * (1 - az) + (r1[x0] * (1 - ax) + r1[x1] * ax) * az);
}

static inline double cr(double p0, double p1, double p2, double p3, double t) {
	return p1 + 0.5 * t * (p2 - p0 + t * (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3 + t * (3.0 * (p1 - p2) + p3 - p0)));
}

double SpectralField::sample(double x, double z) const {
	return spectral_sample(h.data(), n, period, x, z);
}

double spectral_sample(const float *h, int n, double period, double x, double z) {
	if (n < 4 || h == nullptr) {
		return 0.0;
	}
	const double gx = x / period * n, gz = z / period * n;
	const double fx = std::floor(gx), fz = std::floor(gz);
	const double tx = gx - fx, tz = gz - fz;
	const int64_t ix = (int64_t)fx, iz = (int64_t)fz;
	double row[4];
	for (int b = 0; b < 4; b++) {
		const int zz = (int)(((iz + b - 1) % n + n) % n);
		const float *r = h + (size_t)zz * n;
		double c[4];
		for (int a = 0; a < 4; a++) {
			c[a] = r[(int)(((ix + a - 1) % n + n) % n)];
		}
		row[b] = cr(c[0], c[1], c[2], c[3], tx);
	}
	return cr(row[0], row[1], row[2], row[3], tz);
}

std::shared_ptr<const SpectralField> spectral_build(const SpectralParams &p) {
	const auto t0 = std::chrono::steady_clock::now();
	int want = p.n;
	if (want <= 0) {
		want = (int)std::ceil(std::max(1.0, p.period) / std::max(1.0, p.split * 0.25));
		want = std::min(want, 2048);
	}
	int n = 64;
	while (n < want && n < 4096) {
		n <<= 1;
	}
	auto out = std::make_shared<SpectralField>();
	out->n = n;
	out->period = std::max(1.0, p.period);
	const size_t N = (size_t)n * n;
	const double kscale = 2.0 * kPi / out->period;   // волновое число отсчёта m → k, рад/м
	const double kp = 2.0 * kPi / std::max(1.0, p.wavelength);
	const double spread = std::max(0.0, p.spread), cross = std::clamp(p.cross, 0.0, 1.0);
	const double gam = std::max(1.0, p.peak), tail = std::max(1.0, p.tail);
	const double ks = 2.0 * kPi / std::max(1.0, p.split);
	auto fm = [n](int i) { return i <= n / 2 ? i : i - n; };
	// спектры двух частей и их суммы (доли — по дисперсии)
	std::vector<float> pw(N), pn(N);
	double sw = 0, sn = 0;
	for (int j = 0; j < n; j++) {
		for (int i = 0; i < n; i++) {
			const size_t q = (size_t)j * n + i;
			const double kx = fm(i) * kscale, kz = fm(j) * kscale;
			const double k = std::sqrt(kx * kx + kz * kz);
			if (k <= 0.0) {
				pw[q] = pn[q] = 0;
				continue;
			}
			const double sig = k < kp ? 0.07 : 0.09;
			const double r = std::exp(-std::pow(std::sqrt(k / kp) - 1.0, 2.0) / (2.0 * sig * sig));
			double s = std::pow(k / kp, -tail) * std::exp(-1.25 * (kp / k) * (kp / k)) * std::pow(gam, r);
			if (spread > 0.0) {
				const double th = std::atan2(kz, kx);
				s *= (1.0 - cross) * std::pow(std::fabs(std::cos(th - p.dir)), spread) +
						cross * std::pow(std::fabs(std::sin(th - p.dir)), spread);
			}
			// шум fBm — от 4 шагов хребта и мельче (крупнее — континенты генератора)
			const double kl = kp * 0.25;
			const double fb = std::pow(k / kp, -3.6) * (1.0 - std::exp(-std::pow(k / kl, 4.0)));
			// граница «спектр / шум»: мельче split — шум генератора
			const double cut = std::exp(-2.0 * std::pow(k / ks, 4.0));
			s *= cut;
			const double fbc = fb * cut;
			pw[q] = (float)s;
			pn[q] = (float)fbc;
			sw += s;
			sn += fbc;
		}
	}
	const double fbm = std::clamp(p.fbm, 0.0, 1.0);
	const double aw = sw > 0 ? (1.0 - fbm) / sw : 0.0, an = sn > 0 ? fbm / sn : 0.0;
	// амплитуды h0(k) (комплексный гаусс) и H(k, t) = h0(k)·e^{iωt} + conj(h0(−k))·e^{−iωt} — вещественное поле
	std::vector<cf> h0(N);
	const uint64_t sd = smix((uint64_t)(uint32_t)p.seed * 0x632BE59BD9B4E019ull + 0x1234567ull);
	par(n, [&](int j0, int j1) {
		for (int j = j0; j < j1; j++) {
			for (int i = 0; i < n; i++) {
				const size_t q = (size_t)j * n + i;
				const double a = std::sqrt(0.5 * (pw[q] * aw + pn[q] * an));
				// Бокс — Мюллер; зерно отсчёта — по (m, l), а не по номеру: от n не зависит рисунок крупных волн
				const uint64_t key = sd ^ smix(((uint64_t)(uint32_t)(fm(i) + 65536) << 20) ^ (uint64_t)(uint32_t)(fm(j) + 65536));
				const double u1 = u01(smix(key)), u2 = u01(smix(key ^ 0xA5A5A5A5ull));
				const double rr = std::sqrt(-2.0 * std::log(u1));
				h0[q] = cf((float)(a * rr * std::cos(2 * kPi * u2)), (float)(a * rr * std::sin(2 * kPi * u2)));
			}
		}
	});
	std::vector<cf> H(N);
	const double tt = p.time * 2.0 * kPi;
	for (int j = 0; j < n; j++) {
		for (int i = 0; i < n; i++) {
			const size_t q = (size_t)j * n + i;
			const size_t qm = (size_t)((n - j) % n) * n + (size_t)((n - i) % n);
			const double kx = fm(i) * kscale, kz = fm(j) * kscale;
			const double k = std::sqrt(kx * kx + kz * kz);
			const double w = std::sqrt(k / kp) * tt;
			const cf e((float)std::cos(w), (float)std::sin(w));
			H[q] = h0[q] * e + std::conj(h0[qm]) * std::conj(e);
		}
	}
	h0.clear();
	h0.shrink_to_fit();
	std::vector<cf> tw(n / 2);
	for (int k = 0; k < n / 2; k++) {
		tw[k] = cf((float)std::cos(2 * kPi * k / n), (float)std::sin(2 * kPi * k / n));
	}
	std::vector<cf> buf(N);
	auto field = [&](const std::function<cf(int, int, const cf &)> &mul) {
		par(n, [&](int j0, int j1) {
			for (int j = j0; j < j1; j++) {
				for (int i = 0; i < n; i++) {
					const size_t q = (size_t)j * n + i;
					buf[q] = mul(i, j, H[q]);
				}
			}
		});
		ifft2d(buf, n, tw);
		std::vector<float> r(N);
		for (size_t q = 0; q < N; q++) {
			r[q] = buf[q].real();
		}
		return r;
	};
	std::vector<float> h = field([](int, int, const cf &v) { return v; });
	std::vector<float> res;
	const double chop = std::clamp(p.chop, 0.0, 1.5);
	if (chop > 0.0) {
		// смещение крупных волн, в отсчётах: k отсчёта (рад/отсчёт) = 2π m / n
		const double kc = 2.0 * kPi / n;
		const double kband = 2.5 * kp / kscale * kc;      // 2.5 kp — в рад/отсчёт
		auto lowk = [&](int i, int j, double &kx, double &kz, double &k) {
			kx = fm(i) * kc;
			kz = fm(j) * kc;
			k = std::sqrt(kx * kx + kz * kz);
			return k > 0 ? std::exp(-(k / kband) * (k / kband)) : 0.0;
		};
		std::vector<float> dx = field([&](int i, int j, const cf &v) {
			double kx, kz, k;
			const double g = lowk(i, j, kx, kz, k);
			return k > 0 ? v * cf(0.0f, (float)(-kx / k * g)) : cf(0);
		});
		std::vector<float> dz = field([&](int i, int j, const cf &v) {
			double kx, kz, k;
			const double g = lowk(i, j, kx, kz, k);
			return k > 0 ? v * cf(0.0f, (float)(-kz / k * g)) : cf(0);
		});
		std::vector<float> dv = field([&](int i, int j, const cf &v) {
			double kx, kz, k;
			const double g = lowk(i, j, kx, kz, k);
			return v * (float)(k * g);
		});
		// предел складок: якобиан 1 − λ·div ≥ 0.25 у 99.9 % отсчётов
		const size_t qi = (size_t)(N * 0.999);
		std::nth_element(dv.begin(), dv.begin() + qi, dv.end());
		const double q999 = std::max(1e-12, (double)dv[qi]);
		const double lam = chop * 0.75 / q999;
		out->lambda = lam;
		res.resize(N);
		// обратное отображение: отсчёт X — откуда пришёл (x0 = X + λ·D(x0)), высота — h(x0)
		par(n, [&](int j0, int j1) {
			for (int j = j0; j < j1; j++) {
				for (int i = 0; i < n; i++) {
					double x = i, z = j;
					for (int it = 0; it < 8; it++) {
						x = i + lam * bilin(dx, n, x, z);
						z = j + lam * bilin(dz, n, x, z);
					}
					res[(size_t)j * n + i] = bilin(h, n, x, z);
				}
			}
		});
	} else {
		res.swap(h);
	}
	if (p.invert) {
		for (auto &v : res) {
			v = -v;
		}
	}
	float lo = res[0], hi = res[0];
	for (float v : res) {
		lo = std::min(lo, v);
		hi = std::max(hi, v);
	}
	const float inv = hi > lo ? 1.0f / (hi - lo) : 0.0f;
	double sum = 0;
	for (auto &v : res) {
		v = (v - lo) * inv;
		sum += v;
	}
	out->h.swap(res);
	out->mean = (float)(sum / N);
	out->ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
	return out;
}

static bool same(const SpectralParams &a, const SpectralParams &b) {
	return a.seed == b.seed && a.n == b.n && a.period == b.period && a.wavelength == b.wavelength && a.dir == b.dir &&
			a.spread == b.spread && a.cross == b.cross && a.peak == b.peak && a.tail == b.tail && a.fbm == b.fbm &&
			a.split == b.split &&
			a.chop == b.chop && a.time == b.time && a.invert == b.invert;
}

std::shared_ptr<const SpectralField> spectral_cached(const SpectralParams &p) {
	static std::mutex m;
	static std::vector<std::pair<SpectralParams, std::shared_ptr<const SpectralField>>> cache;
	static std::mutex build_m;
	{
		std::lock_guard<std::mutex> lk(m);
		for (auto &e : cache) {
			if (same(e.first, p)) {
				return e.second;
			}
		}
	}
	// строим под отдельным замком: потоки стриминга ждут одно и то же поле, а не строят его каждый
	std::lock_guard<std::mutex> bl(build_m);
	{
		std::lock_guard<std::mutex> lk(m);
		for (auto &e : cache) {
			if (same(e.first, p)) {
				return e.second;
			}
		}
	}
	auto f = spectral_build(p);
	std::lock_guard<std::mutex> lk(m);
	cache.insert(cache.begin(), { p, f });
	if (cache.size() > 4) {
		cache.pop_back();
	}
	return f;
}

} // namespace terra
