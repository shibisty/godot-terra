// terracore (24.11.2026): река по пути мыши — дно на оси, откос до рельефа, дальше reach не режет, только врезка.
#include "thirdparty/doctest.h"

#include "erosion.h"

#include <cmath>
#include <vector>

using namespace terra;

TEST_CASE("river_path: bed on axis, bank to terrain, untouched beyond reach") {
	const int W = 80, H = 60;
	std::vector<float> h((size_t)W * H);
	for (int j = 0; j < H; j++)
		for (int i = 0; i < W; i++) h[(size_t)j * W + i] = 100.0f - 0.1f * i;      // склон вдоль x
	const std::vector<float> h0 = h;
	// ось z = 30 от x = 5 до 75, дно на 3 м ниже рельефа, монотонно
	const float pts[] = { 5, 30, 100.0f - 0.5f - 3.0f, 75, 30, 100.0f - 7.5f - 3.0f };
	river_path(h.data(), W, H, pts, 2, 1.0f, 4.0f, 0.5f, 12.0f);
	const int c = 30 * W + 40;
	CHECK(std::fabs(h[c] - (100.0f - 4.0f - 3.0f)) < 0.05f);         // на оси — дно
	CHECK(std::fabs(h[(size_t)(30 + 3) * W + 40] - h[c]) < 0.05f);   // в пределах плоского дна
	CHECK(h[(size_t)(30 + 8) * W + 40] > h[c] + 1.5f);               // откос
	CHECK(h[(size_t)(30 + 8) * W + 40] <= h0[(size_t)(30 + 8) * W + 40]);
	CHECK(h[(size_t)(30 + 20) * W + 40] == h0[(size_t)(30 + 20) * W + 40]);   // дальше reach — как было
	for (size_t k = 0; k < h.size(); k++) REQUIRE(h[k] <= h0[k]);              // только врезка
}
