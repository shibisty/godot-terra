// VP10: карточки листвы по форме (card_shape) — оболочка, четырёхугольник наименьшей площади в квадрате, по маске.
#include "thirdparty/doctest.h"

#include "card_shape.h"

#include <cmath>
#include <vector>

using namespace terra;

// клетка cw × ch в картинке RGBA w × h: закрыто, где inside(x, y) (доли клетки, y — вверх)
template <typename F>
static std::vector<uint8_t> mask(int w, int h, int x0, int y0, int cw, int ch, F inside) {
	std::vector<uint8_t> img((size_t)w * h * 4, 0);
	for (int y = 0; y < ch; y++)
		for (int x = 0; x < cw; x++) {
			const float s = (x + 0.5f) / cw, t = 1.0f - (y + 0.5f) / ch;
			if (inside(s, t)) img[4 * ((size_t)(y0 + y) * w + (x0 + x)) + 3] = 255;
		}
	return img;
}

// точка (s, t) в выпуклом четырёхугольнике (против часовой), с допуском
static bool in_quad(const CardQuad &q, float s, float t, float eps) {
	for (int i = 0; i < 4; i++) {
		const int j = (i + 1) % 4;
		const float ex = q.s[j] - q.s[i], ey = q.t[j] - q.t[i];
		const float c = ex * (t - q.t[i]) - ey * (s - q.s[i]);
		const float L = std::sqrt(ex * ex + ey * ey);
		if (c < -eps * L) return false;
	}
	return true;
}

// все закрытые пиксели клетки — внутри четырёхугольника
template <typename F>
static bool covers(const CardQuad &q, int cw, int ch, F inside) {
	for (int y = 0; y < ch; y++)
		for (int x = 0; x < cw; x++) {
			const float s = (x + 0.5f) / cw, t = 1.0f - (y + 0.5f) / ch;
			if (inside(s, t) && !in_quad(q, s, t, 0.5f / cw)) return false;
		}
	return true;
}

TEST_CASE("convex hull: square of points, counter-clockwise") {
	const std::vector<float> pts = { 0, 0, 1, 0, 1, 1, 0, 1, 0.5f, 0.5f, 0.2f, 0.8f };
	const std::vector<float> h = convex_hull_2d(pts);
	REQUIRE(h.size() == 8);
	double a = 0.0;
	for (size_t i = 0; i < 4; i++) {
		const size_t j = (i + 1) % 4;
		a += h[2 * i] * h[2 * j + 1] - h[2 * j] * h[2 * i + 1];
	}
	CHECK(a > 0.0);
	CHECK(std::fabs(0.5 * a - 1.0) < 1e-6);
}

TEST_CASE("card quad: diamond spray — quad near the diamond, covers it, inside the cell") {
	const int W = 128, H = 128, C = 64;
	auto dia = [](float s, float t) { return std::fabs(s - 0.5f) + std::fabs(t - 0.5f) < 0.42f; };
	const std::vector<uint8_t> img = mask(W, H, C, 0, C, C, dia);   // вариант 1 (правый верхний)
	const CardQuad q = card_quad_fit(img.data(), W, H, C, 0, C, C, 128, 0.02f);
	CHECK(q.cover > 0.3f);
	CHECK(q.cover < 0.4f);
	CHECK(q.area < 0.5f);          // ромб 0.35 + запас; вся карточка — 1
	CHECK(q.area > q.cover);
	for (int i = 0; i < 4; i++) {
		CHECK(q.s[i] >= 0.0f);
		CHECK(q.s[i] <= 1.0f);
		CHECK(q.t[i] >= 0.0f);
		CHECK(q.t[i] <= 1.0f);
	}
	CHECK(covers(q, C, C, dia));
}

TEST_CASE("card quad: ellipse leaf and off-centre blob are covered, area well below the card") {
	const int C = 96;
	auto leaf = [](float s, float t) {
		const float x = (s - 0.5f) / 0.18f, y = (t - 0.55f) / 0.42f;
		return x * x + y * y < 1.0f;
	};
	const std::vector<uint8_t> img = mask(C, C, 0, 0, C, C, leaf);
	const CardQuad q = card_quad_fit(img.data(), C, C, 0, 0, C, C, 128, 0.02f);
	CHECK(q.area < 0.45f);         // эллипс 0.24, рамка 0.36 + запас
	CHECK(covers(q, C, C, leaf));
	auto blob = [](float s, float t) { return (s - 0.8f) * (s - 0.8f) + (t - 0.2f) * (t - 0.2f) < 0.03f; };
	const std::vector<uint8_t> img2 = mask(C, C, 0, 0, C, C, blob);
	const CardQuad q2 = card_quad_fit(img2.data(), C, C, 0, 0, C, C, 128, 0.02f);
	CHECK(q2.area < 0.2f);
	CHECK(covers(q2, C, C, blob));
}

TEST_CASE("card quad: empty and full cells — the whole card") {
	const int C = 32;
	const std::vector<uint8_t> empty = mask(C, C, 0, 0, C, C, [](float, float) { return false; });
	const CardQuad e = card_quad_fit(empty.data(), C, C, 0, 0, C, C, 128, 0.02f);
	CHECK(e.area == doctest::Approx(1.0f));
	CHECK(e.cover == doctest::Approx(0.0f));
	const std::vector<uint8_t> full = mask(C, C, 0, 0, C, C, [](float, float) { return true; });
	const CardQuad f = card_quad_fit(full.data(), C, C, 0, 0, C, C, 128, 0.02f);
	CHECK(f.area == doctest::Approx(1.0f).epsilon(1e-3));
	CHECK(f.cover == doctest::Approx(1.0f));
	// углы — против часовой, первый — у (0, 0), как у карточки
	CHECK(f.s[0] < 0.01f);
	CHECK(f.t[0] < 0.01f);
	CHECK(f.s[1] > 0.99f);
	CHECK(f.t[2] > 0.99f);
}
