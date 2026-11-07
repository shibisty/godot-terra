#include "texture_stats.h"

#include <algorithm>
#include <cmath>

namespace terra {

namespace {

constexpr float PI_F = 3.14159265358979f;

inline int mirror(int i, int n) {
	if (n <= 1) return 0;
	while (i < 0 || i >= n) {
		if (i < 0) i = -i - 1;
		if (i >= n) i = 2 * n - i - 1;
	}
	return i;
}

// одномерный проход (по строкам, stride 1, или по столбцам, stride w), ядро k (половина, k[0] — центр)
void conv_rows(const std::vector<float> &src, std::vector<float> &dst, int w, int h, const std::vector<float> &k) {
	const int R = (int)k.size() - 1;
	dst.assign(src.size(), 0.0f);
	for (int y = 0; y < h; y++) {
		const float *s = &src[(size_t)y * w];
		float *d = &dst[(size_t)y * w];
		for (int x = 0; x < w; x++) {
			float a = s[x] * k[0];
			for (int r = 1; r <= R; r++) a += (s[mirror(x - r, w)] + s[mirror(x + r, w)]) * k[r];
			d[x] = a;
		}
	}
}

void conv_cols(const std::vector<float> &src, std::vector<float> &dst, int w, int h, const std::vector<float> &k) {
	const int R = (int)k.size() - 1;
	dst.assign(src.size(), 0.0f);
	for (int y = 0; y < h; y++) {
		float *d = &dst[(size_t)y * w];
		const float *s0 = &src[(size_t)y * w];
		for (int x = 0; x < w; x++) d[x] = s0[x] * k[0];
		for (int r = 1; r <= R; r++) {
			const float *a = &src[(size_t)mirror(y - r, h) * w];
			const float *b = &src[(size_t)mirror(y + r, h) * w];
			for (int x = 0; x < w; x++) d[x] += (a[x] + b[x]) * k[r];
		}
	}
}

// ящик ширины 2r+1 (скользящая сумма), по строкам и столбцам
void box_pass(std::vector<float> &a, int w, int h, int r) {
	if (r <= 0) return;
	std::vector<float> t(a.size());
	const float inv = 1.0f / (2 * r + 1);
	for (int y = 0; y < h; y++) {
		const float *s = &a[(size_t)y * w];
		float *d = &t[(size_t)y * w];
		float acc = 0;
		for (int i = -r; i <= r; i++) acc += s[mirror(i, w)];
		for (int x = 0; x < w; x++) {
			d[x] = acc * inv;
			acc += s[mirror(x + r + 1, w)] - s[mirror(x - r, w)];
		}
	}
	for (int x = 0; x < w; x++) {
		float acc = 0;
		for (int i = -r; i <= r; i++) acc += t[(size_t)mirror(i, h) * w + x];
		for (int y = 0; y < h; y++) {
			a[(size_t)y * w + x] = acc * inv;
			acc += t[(size_t)mirror(y + r + 1, h) * w + x] - t[(size_t)mirror(y - r, h) * w + x];
		}
	}
}

// Гаусс σ (пиксели): мелкий — точным ядром, крупный — тремя ящиками.
void gauss(const std::vector<float> &src, std::vector<float> &dst, int w, int h, float sigma) {
	if (sigma <= 0.05f) {
		dst = src;
		return;
	}
	if (sigma <= 6.0f) {
		const int R = std::max(1, (int)std::ceil(sigma * 3.0f));
		std::vector<float> k(R + 1);
		float s = 0;
		for (int r = 0; r <= R; r++) {
			k[r] = std::exp(-0.5f * r * r / (sigma * sigma));
			s += r == 0 ? k[r] : 2 * k[r];
		}
		for (float &v : k) v /= s;
		std::vector<float> t;
		conv_rows(src, t, w, h, k);
		conv_cols(t, dst, w, h, k);
		return;
	}
	dst = src;
	const float wd = std::sqrt(4.0f * sigma * sigma + 1.0f);
	const int r = std::max(1, (int)std::lround((wd - 1.0f) * 0.5f));
	for (int p = 0; p < 3; p++) box_pass(dst, w, h, r);
}

float quant(std::vector<float> &v, float p) {
	if (v.empty()) return 0;
	const size_t i = std::min(v.size() - 1, (size_t)(p * (v.size() - 1)));
	std::nth_element(v.begin(), v.begin() + i, v.end());
	return v[i];
}

} // namespace

void texture_stats_field(const std::vector<float> &f0, int w, int h, const TexStatsOpt &o, TexStats &out) {
	const size_t N = (size_t)w * h;
	out.e.clear();
	out.k.clear();
	out.c.clear();
	if (w < 8 || h < 8 || f0.size() < N) return;
	double m = 0;
	for (size_t i = 0; i < N; i++) m += f0[i];
	out.mean = (float)(m / N);
	std::vector<float> f(f0.begin(), f0.begin() + N);
	if (o.delight) {
		// местное среднее (σ = 1/8 меньшей стороны) — свет и крупные пятна; поле → отношение к нему
		std::vector<float> big;
		gauss(f, big, w, h, std::min(w, h) / 8.0f);
		int hi = 0;
		for (size_t i = 0; i < N; i++) {
			f[i] = f[i] / std::max(1e-4f, big[i]);
			hi += f[i] > 1.8f ? 1 : 0;
		}
		out.hi = (float)hi / N;
	}
	{
		std::vector<float> s(f);
		const float ps[7] = { 0.05f, 0.1f, 0.25f, 0.5f, 0.75f, 0.9f, 0.95f };
		for (int i = 0; i < 7; i++) out.q[i] = quant(s, ps[i]);
	}
	const int mn = std::min(w, h);
	std::vector<float> g1, g2, d(N), prev_abs, jxx(N), jyy(N), jxy(N), sxx, syy, sxy;
	out.s.clear();
	out.lc.clear();
	out.x.clear();
	out.ve.clear();
	std::vector<float> d2v(N), le;
	for (float lam : o.bands) {
		const float s1 = lam / o.mpp / 8.0f;    // σ: λ/8 и λ/4
		if (s1 < 0.5f || s1 * 2.0f * 3.0f > mn * 0.5f) {
			out.e.push_back(-1);
			out.k.push_back(-1);
			out.c.push_back(-1);
			out.s.push_back(0);
			out.lc.push_back(-1);
			out.x.push_back(-1);
			out.ve.push_back(-1);
			prev_abs.clear();
			continue;
		}
		gauss(f, g1, w, h, s1);
		gauss(f, g2, w, h, s1 * 2.0f);
		double e2 = 0, e3 = 0, e4 = 0, Jxx = 0, Jyy = 0, Jxy = 0;
		for (size_t i = 0; i < N; i++) {
			d[i] = g1[i] - g2[i];
			const double v = d[i];
			e2 += v * v;
			e3 += v * v * v;
			e4 += v * v * v * v;
		}
		// тензор структуры полосы: общий (направленность всей картинки) и местный (размытие 2σ)
		std::fill(jxx.begin(), jxx.end(), 0.0f);
		std::fill(jyy.begin(), jyy.end(), 0.0f);
		std::fill(jxy.begin(), jxy.end(), 0.0f);
		for (int y = 1; y < h - 1; y++) {
			for (int x = 1; x < w - 1; x++) {
				const size_t i = (size_t)y * w + x;
				const float gx = d[i + 1] - d[i - 1];
				const float gy = d[i + w] - d[i - w];
				jxx[i] = gx * gx;
				jyy[i] = gy * gy;
				jxy[i] = gx * gy;
				Jxx += gx * gx;
				Jyy += gy * gy;
				Jxy += gx * gy;
			}
		}
		gauss(jxx, sxx, w, h, s1 * 2.0f);
		gauss(jyy, syy, w, h, s1 * 2.0f);
		gauss(jxy, sxy, w, h, s1 * 2.0f);
		double lcs = 0, lcw = 0;
		for (size_t i = 0; i < N; i++) {
			const double tr = sxx[i] + syy[i];
			if (tr <= 1e-20) continue;
			const double cc = std::sqrt((sxx[i] - syy[i]) * (sxx[i] - syy[i]) + 4.0 * sxy[i] * sxy[i]) / tr;
			lcs += cc * tr;
			lcw += tr;
		}
		// местная энергия: разброс по картинке
		for (size_t i = 0; i < N; i++) d2v[i] = d[i] * d[i];
		{
			const float sl = std::min(std::max(s1 * 16.0f, 0.1f / o.mpp), mn / 6.0f);   // окно ≥ 10 см
			gauss(d2v, le, w, h, sl);
			double m1 = 0, m2 = 0;
			for (size_t i = 0; i < N; i++) {
				m1 += le[i];
				m2 += (double)le[i] * le[i];
			}
			m1 /= N;
			m2 /= N;
			out.ve.push_back(m1 > 1e-20 ? (float)(std::sqrt(std::max(0.0, m2 - m1 * m1)) / m1) : 0.0f);
		}
		e2 /= N;
		e3 /= N;
		e4 /= N;
		out.e.push_back((float)e2);
		out.k.push_back(e2 > 1e-20 ? (float)(e4 / (e2 * e2)) : 3.0f);
		out.s.push_back(e2 > 1e-20 ? (float)(e3 / std::pow(e2, 1.5)) : 0.0f);
		const double tr = Jxx + Jyy;
		out.c.push_back(tr > 1e-20 ? (float)(std::sqrt((Jxx - Jyy) * (Jxx - Jyy) + 4 * Jxy * Jxy) / tr) : 0.0f);
		out.lc.push_back(lcw > 1e-20 ? (float)(lcs / lcw) : 0.0f);
		// связь модулей с предыдущей (более мелкой) полосой
		if (prev_abs.size() == N) {
			double ma = 0, mb = 0;
			for (size_t i = 0; i < N; i++) {
				ma += prev_abs[i];
				mb += std::fabs(d[i]);
			}
			ma /= N;
			mb /= N;
			double sab = 0, saa = 0, sbb = 0;
			for (size_t i = 0; i < N; i++) {
				const double a = prev_abs[i] - ma, b = std::fabs(d[i]) - mb;
				sab += a * b;
				saa += a * a;
				sbb += b * b;
			}
			out.x.push_back(saa > 1e-20 && sbb > 1e-20 ? (float)(sab / std::sqrt(saa * sbb)) : 0.0f);
		} else {
			out.x.push_back(-1);
		}
		prev_abs.resize(N);
		for (size_t i = 0; i < N; i++) prev_abs[i] = std::fabs(d[i]);
	}
}

void texture_stats_rgba(const uint8_t *rgba, int w, int h, const TexStatsOpt &o, TexStats &out) {
	const size_t N = (size_t)w * h;
	std::vector<float> L(N);
	double acc[3] = { 0, 0, 0 };
	for (size_t i = 0; i < N; i++) {
		const uint8_t *p = rgba + i * 4;
		L[i] = (0.2126f * p[0] + 0.7152f * p[1] + 0.0722f * p[2]) / 255.0f;
		for (int q = 0; q < 3; q++) acc[q] += p[q];
	}
	texture_stats_field(L, w, h, o, out);
	for (int q = 0; q < 3; q++) out.rgb[q] = N ? (float)(acc[q] / N / 255.0) : 0.0f;
	// цвета по долям яркости
	const int nb = std::max(1, o.nbins);
	std::vector<uint32_t> idx(N);
	for (size_t i = 0; i < N; i++) idx[i] = (uint32_t)i;
	std::sort(idx.begin(), idx.end(), [&](uint32_t a, uint32_t b) { return L[a] < L[b]; });
	out.bins.assign((size_t)nb * 3, 0.0f);
	for (int b = 0; b < nb; b++) {
		const size_t i0 = N * b / nb, i1 = N * (b + 1) / nb;
		double s[3] = { 0, 0, 0 };
		for (size_t i = i0; i < i1; i++) {
			const uint8_t *p = rgba + (size_t)idx[i] * 4;
			for (int q = 0; q < 3; q++) s[q] += p[q];
		}
		const double n = std::max<size_t>(1, i1 - i0) * 255.0;
		for (int q = 0; q < 3; q++) out.bins[(size_t)b * 3 + q] = (float)(s[q] / n);
	}
}

std::vector<uint8_t> material_tile_render(const MatTile &t, int res, int gutter, float tile_m, int mode, float sun_az,
		float sun_el, bool shadows, const float amb_c[3], const float sun_c[3], float amb_level) {
	const float one[3] = { 1, 1, 1 };
	const float *ac = amb_c ? amb_c : one, *sc = sun_c ? sun_c : one;
	std::vector<uint8_t> out((size_t)res * res * 4, 255);
	const int S = t.size;
	if (S != res + 2 * gutter) return out;
	const float px = tile_m / res;
	const float az = sun_az * PI_F / 180.0f, el = std::max(2.0f, sun_el) * PI_F / 180.0f;
	const float lx = std::sin(az) * std::cos(el), lz = -std::cos(az) * std::cos(el), ly = std::sin(el);
	// тень: шаг вдоль солнца в плоскости (в текселях), подъём луча на шаг
	const float hl = std::sqrt(lx * lx + lz * lz);
	const float dx = hl > 1e-4f ? lx / hl : 0, dz = hl > 1e-4f ? lz / hl : 0;
	const float rise = px * std::tan(el);
	auto H = [&](float x, float z) {
		// билинейно по тайлу с полями, за краем — край
		x = std::max(0.0f, std::min((float)S - 1.001f, x));
		z = std::max(0.0f, std::min((float)S - 1.001f, z));
		const int i = (int)x, j = (int)z;
		const float fx = x - i, fz = z - j;
		const float *hh = t.height.data();
		const float a = hh[(size_t)j * S + i], b = hh[(size_t)j * S + i + 1];
		const float c = hh[(size_t)(j + 1) * S + i], d = hh[(size_t)(j + 1) * S + i + 1];
		return (a + (b - a) * fx) + ((c + (d - c) * fx) - (a + (b - a) * fx)) * fz;
	};
	for (int y = 0; y < res; y++) {
		for (int x = 0; x < res; x++) {
			const size_t o = (size_t)(y + gutter) * S + (x + gutter);
			const uint8_t *a = &t.albedo[o * 4];
			const uint8_t *n = &t.normal[o * 4];
			const uint8_t *e = &t.extra[o * 4];
			uint8_t *p = &out[((size_t)y * res + x) * 4];
			if (mode == 1) {
				p[0] = a[0];
				p[1] = a[1];
				p[2] = a[2];
				continue;
			}
			const float nx = n[0] / 127.5f - 1, nz = n[1] / 127.5f - 1;
			const float ny = std::sqrt(std::max(0.0f, 1 - nx * nx - nz * nz));
			float dif = std::max(0.0f, nx * lx + ny * ly + nz * lz);
			if (shadows && dif > 0 && hl > 1e-4f) {
				const float h0 = t.height[o];
				float sh = 1.0f;
				for (int s = 1; s <= 96; s++) {
					const float hz = h0 + rise * s;
					const float hv = H(x + gutter + dx * s, y + gutter + dz * s);
					if (hv > hz) {
						// мягкий край: насколько выше луча
						sh = std::min(sh, std::max(0.0f, 1.0f - (hv - hz) / (rise * 2.0f + 1e-6f)));
						if (sh <= 0) break;
					}
				}
				dif *= sh;
			}
			const float ao = n[2] / 255.0f;
			const float rough = n[3] / 255.0f;
			const float sh_a = amb_level * ao * ao, sh_s = 0.95f * dif * (0.55f + 0.45f * ao);
			// блик: вода и гладкие места (шероховатость), блёстки
			const float hx = lx, hy = ly + 1.0f, hz = lz;   // наблюдатель сверху
			const float hn = 1.0f / std::sqrt(hx * hx + hy * hy + hz * hz);
			const float ndh = std::max(0.0f, (nx * hx + ny * hy + nz * hz) * hn);
			const float r2 = std::max(0.02f, rough * rough);
			const float spec = (dif > 0 ? 1.0f : 0.0f) * 0.04f * std::pow(ndh, 2.0f / (r2 * r2) - 2.0f) / (r2 * r2 * 3.0f)
					+ (e[1] / 255.0f) * 0.6f * dif;
			for (int q = 0; q < 3; q++) {
				const float c = a[q] / 255.0f * (sh_a * ac[q] + sh_s * sc[q]) + std::min(0.8f, spec) * sc[q];
				p[q] = (uint8_t)std::max(0.0f, std::min(255.0f, c * 255.0f + 0.5f));
			}
		}
	}
	return out;
}

void material_tile_slopes(const MatTile &t, int res, int gutter, float tile_m, std::vector<float> &sx,
		std::vector<float> &sz) {
	sx.assign((size_t)res * res, 0.0f);
	sz.assign((size_t)res * res, 0.0f);
	const int S = t.size;
	if (S != res + 2 * gutter || gutter < 1) return;
	const float inv = res / tile_m * 0.5f;
	for (int y = 0; y < res; y++) {
		for (int x = 0; x < res; x++) {
			const size_t o = (size_t)(y + gutter) * S + (x + gutter);
			sx[(size_t)y * res + x] = (t.height[o + 1] - t.height[o - 1]) * inv;
			sz[(size_t)y * res + x] = (t.height[o + S] - t.height[o - S]) * inv;
		}
	}
}

} // namespace terra
