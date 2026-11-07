#include "areas.h"

#include <algorithm>
#include <cmath>

namespace terra {

double polygon_sdist(const double *poly, int n, double x, double z) {
	if (n < 3) {
		return -1e30;
	}
	bool inside = false;
	double best = 1e300;
	for (int i = 0, j = n - 1; i < n; j = i++) {
		const double xi = poly[i * 2], zi = poly[i * 2 + 1], xj = poly[j * 2], zj = poly[j * 2 + 1];
		if (((zi > z) != (zj > z)) && (x < (xj - xi) * (z - zi) / (zj - zi) + xi)) {
			inside = !inside;
		}
		const double ex = xj - xi, ez = zj - zi;
		const double l2 = ex * ex + ez * ez;
		double t = l2 > 0 ? ((x - xi) * ex + (z - zi) * ez) / l2 : 0.0;
		t = t < 0 ? 0 : (t > 1 ? 1 : t);
		const double dx = x - (xi + ex * t), dz = z - (zi + ez * t);
		best = std::min(best, dx * dx + dz * dz);
	}
	const double d = std::sqrt(best);
	return inside ? d : -d;
}

void polygon_mask(const double *poly, int n, double feather, int w, int h, int64_t rgx0, int64_t rgz0, double sp,
		float *out) {
	double x0 = 1e300, x1 = -1e300, z0 = 1e300, z1 = -1e300;
	for (int i = 0; i < n; i++) {
		x0 = std::min(x0, poly[i * 2]);
		x1 = std::max(x1, poly[i * 2]);
		z0 = std::min(z0, poly[i * 2 + 1]);
		z1 = std::max(z1, poly[i * 2 + 1]);
	}
	for (int j = 0; j < h; j++) {
		const double z = (double)(rgz0 + j) * sp;
		for (int i = 0; i < w; i++) {
			const double x = (double)(rgx0 + i) * sp;
			float v = 0.0f;
			if (n >= 3 && x >= x0 && x <= x1 && z >= z0 && z <= z1) {
				const double d = polygon_sdist(poly, n, x, z);
				if (feather <= 0) {
					v = d > 0 ? 1.0f : 0.0f;
				} else if (d > 0) {
					double t = std::min(1.0, d / feather);
					v = (float)(t * t * (3 - 2 * t));
				}
			}
			out[(size_t)j * w + i] = v;
		}
	}
}

void blur_region(float *a, int w, int h, int r) {
	if (r < 1) {
		return;
	}
	std::vector<float> tmp((size_t)w * h);
	for (int pass = 0; pass < 3; pass++) {
		for (int j = 0; j < h; j++) {
			for (int i = 0; i < w; i++) {
				double s = 0;
				int c = 0;
				for (int d = -r; d <= r; d++) {
					const int ii = std::max(0, std::min(w - 1, i + d));
					const float v = a[(size_t)j * w + ii];
					if (!std::isnan(v)) {
						s += v;
						c++;
					}
				}
				const float o = a[(size_t)j * w + i];
				tmp[(size_t)j * w + i] = std::isnan(o) || c == 0 ? o : (float)(s / c);
			}
		}
		for (int j = 0; j < h; j++) {
			for (int i = 0; i < w; i++) {
				double s = 0;
				int c = 0;
				for (int d = -r; d <= r; d++) {
					const int jj = std::max(0, std::min(h - 1, j + d));
					const float v = tmp[(size_t)jj * w + i];
					if (!std::isnan(v)) {
						s += v;
						c++;
					}
				}
				const float o = tmp[(size_t)j * w + i];
				a[(size_t)j * w + i] = std::isnan(o) || c == 0 ? o : (float)(s / c);
			}
		}
	}
}

namespace {
void sor(float *a, const float *mask, int w, int h, int iters) {
	const float omega = 1.85f;     // верхняя релаксация (SOR)
	for (int it = 0; it < iters; it++) {
		for (int j = 0; j < h; j++) {
			for (int i = 0; i < w; i++) {
				const size_t k = (size_t)j * w + i;
				if (mask[k] <= 0.5f) {
					continue;
				}
				float sum = 0;
				int n = 0;
				if (i > 0 && !std::isnan(a[k - 1])) { sum += a[k - 1]; n++; }
				if (i < w - 1 && !std::isnan(a[k + 1])) { sum += a[k + 1]; n++; }
				if (j > 0 && !std::isnan(a[k - w])) { sum += a[k - w]; n++; }
				if (j < h - 1 && !std::isnan(a[k + w])) { sum += a[k + w]; n++; }
				if (n > 0) {
					a[k] += omega * (sum / n - a[k]);
				}
			}
		}
	}
}

// многосеточно: грубое решение (вдвое мельче) — начальное приближение, затем SOR на этом уровне
void inpaint_mg(float *a, const float *mask, int w, int h, int iters) {
	if (w > 24 && h > 24) {
		const int w2 = (w + 1) / 2, h2 = (h + 1) / 2;
		std::vector<float> a2((size_t)w2 * h2), m2((size_t)w2 * h2);
		for (int j = 0; j < h2; j++) {
			for (int i = 0; i < w2; i++) {
				double s = 0;
				int c = 0, cm = 0, ct = 0;
				for (int dj = 0; dj < 2; dj++) {
					for (int di = 0; di < 2; di++) {
						const int ii = i * 2 + di, jj = j * 2 + dj;
						if (ii >= w || jj >= h) {
							continue;
						}
						const size_t k = (size_t)jj * w + ii;
						ct++;
						if (mask[k] > 0.5f) {
							cm++;
						} else if (!std::isnan(a[k])) {
							s += a[k];
							c++;
						}
					}
				}
				const size_t k2 = (size_t)j * w2 + i;
				if (c > 0) {
					a2[k2] = (float)(s / c);
					m2[k2] = 0.0f;
				} else {
					a2[k2] = cm > 0 ? 0.0f : NAN;
					m2[k2] = cm > 0 ? 1.0f : 0.0f;
				}
			}
		}
		inpaint_mg(a2.data(), m2.data(), w2, h2, iters);
		for (int j = 0; j < h; j++) {
			for (int i = 0; i < w; i++) {
				const size_t k = (size_t)j * w + i;
				if (mask[k] <= 0.5f) {
					continue;
				}
				// билинейно из грубой сетки (центры ячеек 2×2 — в (2i + 0.5))
				const float fx = std::max(0.0f, std::min((float)w2 - 1.001f, (i - 0.5f) * 0.5f));
				const float fz = std::max(0.0f, std::min((float)h2 - 1.001f, (j - 0.5f) * 0.5f));
				const int x0 = std::max(0, (int)fx), z0 = std::max(0, (int)fz);
				const int x1 = std::min(w2 - 1, x0 + 1), z1 = std::min(h2 - 1, z0 + 1);
				const float tx = fx - x0, tz = fz - z0;
				float v = 0, ws = 0;
				const float cw[4] = { (1 - tx) * (1 - tz), tx * (1 - tz), (1 - tx) * tz, tx * tz };
				const float cv[4] = { a2[(size_t)z0 * w2 + x0], a2[(size_t)z0 * w2 + x1], a2[(size_t)z1 * w2 + x0],
					a2[(size_t)z1 * w2 + x1] };
				for (int q = 0; q < 4; q++) {
					if (!std::isnan(cv[q])) {
						v += cw[q] * cv[q];
						ws += cw[q];
					}
				}
				a[k] = ws > 0 ? v / ws : 0.0f;
			}
		}
		sor(a, mask, w, h, iters);
		return;
	}
	// самый грубый уровень: среднее по краю заплатки, затем много итераций
	double s = 0;
	int c = 0;
	for (int j = 0; j < h; j++) {
		for (int i = 0; i < w; i++) {
			const size_t k = (size_t)j * w + i;
			if (mask[k] > 0.5f || std::isnan(a[k])) {
				continue;
			}
			s += a[k];
			c++;
		}
	}
	const float mean = c > 0 ? (float)(s / c) : 0.0f;
	for (size_t k = 0; k < (size_t)w * h; k++) {
		if (mask[k] > 0.5f) {
			a[k] = mean;
		}
	}
	sor(a, mask, w, h, std::max(iters, 200));
}
} // namespace

void inpaint_laplace(float *a, const float *mask, int w, int h, int iters) {
	inpaint_mg(a, mask, w, h, std::max(1, iters));
}

void resample_affine(const float *src, int sw, int sh, double sx0, double sz0, double ssp, int dw, int dh, double dx0,
		double dz0, double dsp, const double A[6], double k, const double P[3], float *out) {
	for (int j = 0; j < dh; j++) {
		const double z = dz0 + j * dsp;
		for (int i = 0; i < dw; i++) {
			const double x = dx0 + i * dsp;
			const double sx = (A[0] * x + A[1] * z + A[2] - sx0) / ssp;
			const double sz = (A[3] * x + A[4] * z + A[5] - sz0) / ssp;
			float v = NAN;
			if (sx >= 0 && sz >= 0 && sx <= sw - 1 && sz <= sh - 1) {
				const int x0 = std::min(sw - 2, (int)sx), z0 = std::min(sh - 2, (int)sz);
				const double tx = sx - x0, tz = sz - z0;
				const size_t b = (size_t)z0 * sw + x0;
				const double s = (src[b] * (1 - tx) + src[b + 1] * tx) * (1 - tz) +
						(src[b + sw] * (1 - tx) + src[b + sw + 1] * tx) * tz;
				if (!std::isnan(s)) {
					v = (float)(k * s + P[0] + P[1] * x + P[2] * z);
				}
			}
			out[(size_t)j * dw + i] = v;
		}
	}
}

void area_blend(const float *h, const float *src, float value, const float *mask, float gain, int mode, size_t count,
		float *delta) {
	for (size_t q = 0; q < count; q++) {
		float m = mask[q];
		const float hv = h[q];
		float s = src ? src[q] : value;
		delta[q] = 0.0f;
		if (std::isnan(m) || std::isnan(s) || std::isnan(hv) || m <= 0) {
			continue;
		}
		m = std::min(1.0f, m * gain);
		float nv = hv;
		switch (mode) {
			case 0: nv = hv + m * (s - hv); break;               // заменить
			case 1: nv = hv + m * s; break;                      // добавить
			case 2: nv = std::max(hv, hv + m * (s - hv)); break; // поднять до (max)
			case 3: nv = std::min(hv, hv + m * (s - hv)); break; // опустить до (min)
			default: break;
		}
		delta[q] = nv - hv;
	}
}

} // namespace terra
