// terracore: процедурные бесшовные текстуры поверхностей (TS6) — когда нет фото-текстур (AmbientCG / Poly Haven
// подключаются вместо них в SurfaceType). Шум — свой, на решётке с периодом (value-noise fBm, ячейки Ворого со
// свёрткой индексов) — края текстуры совпадают точно.
// Выход: albedo_h — RGBA8 (цвет sRGB, A — высота 0..1 для смешивания по высоте),
//        normal_r — RGBA8 (R, G — нормаль в касательном пространстве x, y ·0.5+0.5; B — шероховатость; A — AO).
#pragma once
#include <cstdint>

namespace terra {

enum SurfaceKind {
	SURF_SOIL = 0,      // земля-суглинок
	SURF_MUD,           // грязь
	SURF_LITTER,        // лесная подстилка (листья, хвоя)
	SURF_GRASS,         // луг / сухая трава
	SURF_ROCK,          // скала
	SURF_GRAVEL,        // галька / щебень
	SURF_BEACH_SAND,    // песок пляжа
	SURF_DESERT_SAND,   // песок пустыни (рябь)
	SURF_SNOW,          // снег
	SURF_COUNT
};

void make_surface(int kind, int size, uint32_t seed, uint8_t *albedo_h, uint8_t *normal_r);

} // namespace terra
