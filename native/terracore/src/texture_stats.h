// terracore: статистика текстуры для «подбора по образцу» (TS6c, раздел 23.9). Картинку (фото, альбедо, карту высот
// или нормалей) описываем числами, не зависящими от положения: энергия по полосам масштаба (разность гауссианов,
// полосы в метрах — физический размер), «пятнистость» полосы (эксцесс: редкие объекты против ровного шума),
// направленность (когерентность тензора структуры — рябь, борозды), квантили яркости, цвета по долям яркости,
// доля бликов. Тайл материала (рендер с тенями) описываем теми же числами — подбор рецепта сравнивает их.
#pragma once
#include <cstdint>
#include <vector>

#include "material_lab.h"

namespace terra {

struct TexStatsOpt {
	float mpp = 0.004f;              // м на пиксель
	std::vector<float> bands;        // длины волн полос, м
	bool delight = true;             // делить на крупное размытие (убрать градиент освещения, нормировать)
	int nbins = 8;                   // цвета по долям яркости
};

struct TexStats {
	std::vector<float> e, k, c;      // по полосам: энергия, эксцесс, когерентность (−1 — полоса не помещается)
	std::vector<float> ve;           // неоднородность: разброс местной энергии полосы (окно ≥ 10 см, 2λ) / среднее —
	                                 // ровная россыпь ~0.5, пятна гуще / реже — больше
	std::vector<float> s, lc, x;     // асимметрия (тёмные линии < 0), местная направленность (линии, трещины → 1),
	                                 // связь модулей с соседней крупной полосой (резкие края — на всех масштабах)
	float q[7] = {};                 // квантили 5, 10, 25, 50, 75, 90, 95 % (нормированного поля)
	float mean = 0;                  // среднее исходного поля
	float rgb[3] = {};               // средний цвет (rgba)
	std::vector<float> bins;         // nbins × 3: средний цвет доли яркости (от тёмных к светлым)
	float hi = 0;                    // доля пикселей ярче 1.8 × местного среднего (блики)
};

void texture_stats_field(const std::vector<float> &f, int w, int h, const TexStatsOpt &o, TexStats &out);
void texture_stats_rgba(const uint8_t *rgba, int w, int h, const TexStatsOpt &o, TexStats &out);

// Рендер середины тайла (res²): mode 0 — освещённо (солнце, AO, тени по полю высот, блики воды), 1 — альбедо.
// Выход RGBA8 res².
// amb, sun — цвет рассеянного света неба и солнца (фото: тени синее).
std::vector<uint8_t> material_tile_render(const MatTile &t, int res, int gutter, float tile_m, int mode, float sun_az,
		float sun_el, bool shadows, const float amb[3] = nullptr, const float sun[3] = nullptr, float amb_level = 0.22f);

// Уклоны поля высот середины тайла (|∇h| по x и по z) — сравнение с картой нормалей.
void material_tile_slopes(const MatTile &t, int res, int gutter, float tile_m, std::vector<float> &sx,
		std::vector<float> &sz);

} // namespace terra
