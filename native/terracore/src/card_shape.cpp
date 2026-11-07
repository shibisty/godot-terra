// VP10: карточки листвы по форме — см. card_shape.h.
#include "card_shape.h"

#include <algorithm>
#include <cmath>

namespace terra {

namespace {

constexpr float PI_CS = 3.14159265358979f;

inline float cross2(float ax, float ay, float bx, float by) { return ax * by - ay * bx; }

// многоугольник (x, y по очереди) ∩ полуплоскость n·p ≤ h (Сазерленд — Ходжман)
std::vector<float> clip_half(const std::vector<float> &poly, float nx, float ny, float h) {
	std::vector<float> out;
	const size_t n = poly.size() / 2;
	if (n == 0) return out;
	for (size_t i = 0; i < n; i++) {
		const float ax = poly[2 * i], ay = poly[2 * i + 1];
		const size_t j = (i + 1) % n;
		const float bx = poly[2 * j], by = poly[2 * j + 1];
		const float da = nx * ax + ny * ay - h, db = nx * bx + ny * by - h;
		if (da <= 0.0f) {
			out.push_back(ax);
			out.push_back(ay);
		}
		if ((da < 0.0f && db > 0.0f) || (da > 0.0f && db < 0.0f)) {
			const float t = da / (da - db);
			out.push_back(ax + (bx - ax) * t);
			out.push_back(ay + (by - ay) * t);
		}
	}
	// склеить почти совпадающие соседние вершины (касание полуплоскости в вершине)
	std::vector<float> c;
	const size_t m = out.size() / 2;
	for (size_t i = 0; i < m; i++) {
		const size_t k = c.size() / 2;
		if (k > 0 && std::fabs(c[2 * k - 2] - out[2 * i]) < 1e-6f && std::fabs(c[2 * k - 1] - out[2 * i + 1]) < 1e-6f) continue;
		c.push_back(out[2 * i]);
		c.push_back(out[2 * i + 1]);
	}
	const size_t k = c.size() / 2;
	if (k > 1 && std::fabs(c[0] - c[2 * k - 2]) < 1e-6f && std::fabs(c[1] - c[2 * k - 1]) < 1e-6f) {
		c.pop_back();
		c.pop_back();
	}
	return c;
}

float poly_area(const std::vector<float> &p) {
	double a = 0.0;
	const size_t n = p.size() / 2;
	for (size_t i = 0; i < n; i++) {
		const size_t j = (i + 1) % n;
		a += (double)p[2 * i] * p[2 * j + 1] - (double)p[2 * j] * p[2 * i + 1];
	}
	return (float)(0.5 * a);
}

// опорное значение оболочки по нормали (cos, sin угла)
float support(const std::vector<float> &hull, float nx, float ny) {
	float h = -1e30f;
	const size_t n = hull.size() / 2;
	for (size_t i = 0; i < n; i++) h = std::max(h, nx * hull[2 * i] + ny * hull[2 * i + 1]);
	return h;
}

// четырёхугольник по 4 прямым n·p = h (нормали наружу): → 4 вершины в квадрате или пусто
bool quad_of_lines(const float L[4][3], std::vector<float> &q) {
	std::vector<float> poly = { -4.0f, -4.0f, 5.0f, -4.0f, 5.0f, 5.0f, -4.0f, 5.0f };
	for (int k = 0; k < 4; k++) {
		poly = clip_half(poly, L[k][0], L[k][1], L[k][2]);
		if (poly.size() < 6) return false;
	}
	if (poly.size() != 8) return false;
	for (size_t i = 0; i < 4; i++) {
		const float x = poly[2 * i], y = poly[2 * i + 1];
		if (x < -1e-4f || y < -1e-4f || x > 1.0f + 1e-4f || y > 1.0f + 1e-4f) return false;
	}
	q = poly;
	return true;
}

// по 4 углам нормалей (рад): опорные прямые оболочки + запас
bool quad_of(const std::vector<float> &hull, const float ang[4], float margin, std::vector<float> &q) {
	float L[4][3];
	for (int k = 0; k < 4; k++) {
		L[k][0] = std::cos(ang[k]);
		L[k][1] = std::sin(ang[k]);
		L[k][2] = support(hull, L[k][0], L[k][1]) + margin;
	}
	return quad_of_lines(L, q);
}

} // namespace

std::vector<float> convex_hull_2d(const std::vector<float> &pts) {
	const size_t n = pts.size() / 2;
	std::vector<std::pair<float, float>> p(n);
	for (size_t i = 0; i < n; i++) p[i] = { pts[2 * i], pts[2 * i + 1] };
	std::sort(p.begin(), p.end());
	p.erase(std::unique(p.begin(), p.end()), p.end());
	if (p.size() < 3) {
		std::vector<float> o;
		for (auto &a : p) {
			o.push_back(a.first);
			o.push_back(a.second);
		}
		return o;
	}
	std::vector<std::pair<float, float>> h(2 * p.size());
	size_t k = 0;
	for (size_t i = 0; i < p.size(); i++) {
		while (k >= 2 && cross2(h[k - 1].first - h[k - 2].first, h[k - 1].second - h[k - 2].second,
				p[i].first - h[k - 2].first, p[i].second - h[k - 2].second) <= 0.0f) k--;
		h[k++] = p[i];
	}
	for (size_t i = p.size() - 1, t = k + 1; i > 0; i--) {
		while (k >= t && cross2(h[k - 1].first - h[k - 2].first, h[k - 1].second - h[k - 2].second,
				p[i - 1].first - h[k - 2].first, p[i - 1].second - h[k - 2].second) <= 0.0f) k--;
		h[k++] = p[i - 1];
	}
	h.resize(k - 1);
	std::vector<float> o;
	o.reserve(h.size() * 2);
	for (auto &a : h) {
		o.push_back(a.first);
		o.push_back(a.second);
	}
	return o;
}

bool min_quad_in_square(const std::vector<float> &hull, float margin, float out[8], float &area) {
	const size_t n = hull.size() / 2;
	if (n < 3) return false;
	// рамка (опорные по осям, с запасом, в квадрате) — всегда годится
	float mn[2] = { 1e30f, 1e30f }, mx[2] = { -1e30f, -1e30f };
	for (size_t i = 0; i < n; i++) {
		for (int a = 0; a < 2; a++) {
			mn[a] = std::min(mn[a], hull[2 * i + a]);
			mx[a] = std::max(mx[a], hull[2 * i + a]);
		}
	}
	for (int a = 0; a < 2; a++) {
		mn[a] = std::max(0.0f, mn[a] - margin);
		mx[a] = std::min(1.0f, mx[a] + margin);
	}
	std::vector<float> best = { mn[0], mn[1], mx[0], mn[1], mx[0], mx[1], mn[0], mx[1] };
	float best_a = (mx[0] - mn[0]) * (mx[1] - mn[1]);
	float best_ang[4] = { -0.5f * PI_CS, 0.0f, 0.5f * PI_CS, PI_CS };
	// перебор: 4 направления из N (соседние — меньше 180°)
	const int N = 32;
	const float st = 2.0f * PI_CS / N;
	float sup[N][3];
	for (int i = 0; i < N; i++) {
		sup[i][0] = std::cos(i * st);
		sup[i][1] = std::sin(i * st);
		sup[i][2] = support(hull, sup[i][0], sup[i][1]) + margin;
	}
	std::vector<float> q;
	for (int i = 0; i < N; i++)
		for (int j = i + 1; j < N; j++)
			for (int k = j + 1; k < N; k++)
				for (int l = k + 1; l < N; l++) {
					if (j - i >= N / 2 || k - j >= N / 2 || l - k >= N / 2 || i + N - l >= N / 2) continue;
					const float ang[4] = { i * st, j * st, k * st, l * st };
					const float L[4][3] = { { sup[i][0], sup[i][1], sup[i][2] }, { sup[j][0], sup[j][1], sup[j][2] },
						{ sup[k][0], sup[k][1], sup[k][2] }, { sup[l][0], sup[l][1], sup[l][2] } };
					if (!quad_of_lines(L, q)) continue;
					const float a = poly_area(q);
					if (a > 0.0f && a < best_a) {
						best_a = a;
						best = q;
						for (int m = 0; m < 4; m++) best_ang[m] = ang[m];
					}
				}
	// уточнение: по одному направлению, шаг — от половины шага перебора до ¼°
	for (float d = st * 0.5f; d > 0.004f; d *= 0.5f) {
		bool moved = true;
		for (int it = 0; it < 6 && moved; it++) {
			moved = false;
			for (int m = 0; m < 4; m++) {
				for (float sgn : { -1.0f, 1.0f }) {
					float ang[4] = { best_ang[0], best_ang[1], best_ang[2], best_ang[3] };
					ang[m] += sgn * d;
					// порядок и «меньше 180°» между соседними
					bool ok = true;
					for (int a = 0; a < 4; a++) {
						const float g = (a < 3 ? ang[a + 1] : ang[0] + 2.0f * PI_CS) - ang[a];
						if (g <= 0.0f || g >= PI_CS - 1e-3f) ok = false;
					}
					if (!ok || !quad_of(hull, ang, margin, q)) continue;
					const float a = poly_area(q);
					if (a > 0.0f && a < best_a - 1e-6f) {
						best_a = a;
						best = q;
						for (int c = 0; c < 4; c++) best_ang[c] = ang[c];
						moved = true;
					}
				}
			}
		}
	}
	// против часовой (площадь > 0), первым — угол ближе к (0, 0): порядок как у карточки (низ-лево, низ-право, …)
	if (poly_area(best) < 0.0f) {
		std::vector<float> r;
		for (int i = 3; i >= 0; i--) {
			r.push_back(best[2 * i]);
			r.push_back(best[2 * i + 1]);
		}
		best = r;
	}
	int first = 0;
	float bd = 1e30f;
	for (int i = 0; i < 4; i++) {
		const float d = best[2 * i] + best[2 * i + 1];
		if (d < bd) {
			bd = d;
			first = i;
		}
	}
	for (int i = 0; i < 4; i++) {
		const int s = (first + i) % 4;
		out[2 * i] = std::min(1.0f, std::max(0.0f, best[2 * s]));
		out[2 * i + 1] = std::min(1.0f, std::max(0.0f, best[2 * s + 1]));
	}
	area = best_a;
	return true;
}

CardQuad card_quad_fit(const uint8_t *rgba, int w, int h, int x0, int y0, int cw, int ch, int cut, float margin) {
	CardQuad r;
	if (rgba == nullptr || cw <= 1 || ch <= 1 || x0 < 0 || y0 < 0 || x0 + cw > w || y0 + ch > h) return r;
	auto on = [&](int x, int y) -> bool {
		if (x < 0 || y < 0 || x >= cw || y >= ch) return false;
		return rgba[4 * ((size_t)(y0 + y) * w + (x0 + x)) + 3] >= cut;
	};
	// граница закрытого: углы пикселей (s = x / cw, t = 1 − y / ch: строки картинки — сверху вниз, кончик — вверху)
	std::vector<float> pts;
	int covered = 0;
	for (int y = 0; y < ch; y++)
		for (int x = 0; x < cw; x++) {
			if (!on(x, y)) continue;
			covered++;
			if (on(x - 1, y) && on(x + 1, y) && on(x, y - 1) && on(x, y + 1)) continue;
			for (int dy = 0; dy < 2; dy++)
				for (int dx = 0; dx < 2; dx++) {
					pts.push_back((float)(x + dx) / cw);
					pts.push_back(1.0f - (float)(y + dy) / ch);
				}
		}
	r.cover = (float)covered / ((float)cw * ch);
	if (covered == 0) return r;
	const std::vector<float> hull = convex_hull_2d(pts);
	float q[8];
	float a = 1.0f;
	if (!min_quad_in_square(hull, margin, q, a)) return r;
	for (int i = 0; i < 4; i++) {
		r.s[i] = q[2 * i];
		r.t[i] = q[2 * i + 1];
	}
	r.area = std::min(1.0f, std::max(0.0f, a));
	return r;
}

} // namespace terra
