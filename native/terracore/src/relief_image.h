// terracore: картинка тайла для 2D-вида сверху (раздел 22): гипсометрия + отмывка рельефа (свет с северо-запада),
// горизонтали, вода; режимы — зоны (цвет доминирующей), поверхности (цвета control: base/overlay по доле),
// наносы (размыв — красный, нанос — синий). Выход — RGBA8 n×n, NaN высоты — прозрачно.
#pragma once
#include <cstdint>

namespace terra {

struct ReliefParams {
	int mode = 0;               // 0 рельеф, 1 отмывка серым, 2 зоны, 3 поверхности, 4 наносы
	double spacing = 1;
	float hmin = 0, hmax = 1000;
	float water = -1e9f;
	float sun_az = 315, sun_el = 45, exag = 1;
	float contour = 0;          // шаг горизонталей, м (0 — нет)
	float sed_range = 1;        // м — насыщенность наносов
};

// rules — control правил («авто» в control заменяется им). info (зоны: зона1 & 255), zone_rgb (3 float на зону, nzones), control (слова), surf_rgb (3 float на поверхность,
// nsurf), sediment — могут быть nullptr. auto_rgb — цвет для «авто» (если nullptr — гипсометрия).
void relief_image(const float *h, int n, const ReliefParams &p, const int32_t *info, const float *zone_rgb, int nzones,
		const int32_t *control, const float *surf_rgb, int nsurf, const float *sediment, uint8_t *out,
		const int32_t *rules = nullptr);

} // namespace terra
