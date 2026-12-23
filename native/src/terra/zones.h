// terracore: зоны и слои (TS6a) — ядро параметрического фреймворка.
// Поля признаков (TS5) → зоны (кривые отклика → балл → размытие «мин. пятно» → рваность → softmax с резкостью) →
// для каждой зоны колонка слоёв (толщины по кривым и шуму, снизу вверх: порода … снег) → видимые поверхности
// (верхний слой с покрытием по толщине, остаток — слою ниже) → веса поверхностей по зонам → две сильнейшие →
// слово control map (base | overlay << 6 | blend << 12 | влажность 4 бита << 20).
// Кривая отклика — трапеция по значению поля: 0 до lo0, рост до 1 к lo1, 1 до hi1, спад до 0 к hi0
// (lo0 > lo1 или hi1 > hi0 — без этой стороны). Балл зоны = bias + Σ weight·ln(кривая).
// Извилистость — искажение координат, в которых зоны читают поля (низкочастотный шум, м); слои читают поля без
// искажения (толщины следуют рельефу точно).
#pragma once
#include <cstdint>
#include <vector>

namespace terra {

// Поля для зон: 0..11 — как Field (fields.h), 12 — высота, 13 — высота над уровнем воды, 14 — наносы / размыв
// эрозии (TS4, м: + осело, − смыто).
constexpr int ZF_HEIGHT = 12;
constexpr int ZF_ABOVE_WATER = 13;
constexpr int ZF_SEDIMENT = 14;
constexpr int ZF_COUNT = 15;

struct ZoneCurve {
	int field = 0;
	float lo0 = 0, lo1 = 0, hi1 = 0, hi0 = 0, weight = 1;
};

struct ZoneLayer {
	int surface = 0;
	float thickness = 1;      // м (базовая; зона умножает)
	float fade = 0.1f;        // м: толщина, при которой слой закрывает нижний полностью
	float noise_amp = 0;      // доля толщины
	float noise_scale = 20;   // м
	float deposit_k = 0;      // TS4: + deposit_k·наносы (м) к толщине (до кривых)
	float erode_k = 0;        // TS4: − erode_k·размыв (м)
	float rock_k = 0;         // TS6b: подсказка «каменистость» r (−1..1): толщина × (1 − rock_k·r)
	std::vector<ZoneCurve> curves;
};

struct Zone {
	bool enabled = true;
	float bias = 0;
	std::vector<ZoneCurve> curves;
	std::vector<float> lscale;  // по слоям — множитель толщины
	std::vector<int> lsurf;     // по слоям — своя поверхность (−1 — как у слоя)
};

// Область-маска (перо): многоугольник в мировых метрах, вес внутри с мягким краем feather.
// kind 0 — зона (zone: индекс; балл тянется вверх с долей strength; exclusive — остальные зоны подавлены),
// 1 — влажность (value −1..1 → TWI ± 6), 2 — каменистость (value −1..1 → толщины по rock_k).
struct ZoneArea {
	int kind = 0;
	int zone = 0;
	float strength = 1;
	float feather = 10;
	float value = 1;
	bool exclusive = false;
	std::vector<double> poly;
	double x0 = 0, x1 = 0, z0 = 0, z1 = 0;
};

struct ZoneParams {
	float sharpness = 3;
	float ragged = 0.5f, ragged_scale = 30;
	float sinuosity = 0, sinuosity_scale = 150;
	float min_patch = 0;        // м
	double spacing = 1;
	uint32_t seed = 1;
	float water_level = 0;
	float wet_twi_lo = 8, wet_twi_hi = 14, wet_depr = 0.5f;
	std::vector<ZoneLayer> layers;
	std::vector<Zone> zones;
	std::vector<ZoneArea> areas;
	// разобрать плоский массив (формат — TerraZoneSet.pack()); false — ошибка формата
	bool parse(const double *a, int64_t size);
};

float zone_curve(const ZoneCurve &c, float v);

// Тайл (tx, tz) уровня с шагом p.spacing. nb[k][f] — поля соседей 3×3 (k = (dz+1)·3 + dx+1, центр — 4),
// f < ZF_COUNT, nullptr — нет (берётся ближайшее известное). Выход n×n: control (слово), info
// (зона1 | зона2 << 8 | вес зоны1·255 << 16; 255 — нет).
// hint[9] (TS6b, может быть nullptr) — подсказки кисти (RGBA8: R влажность, G каменистость, B зона + 1, A сила):
// влажность → TWI ± 6, зона → балл тянется к 2 с долей силы (размывается вместе с баллами), каменистость → толщины слоёв (rock_k).
void compute_zones(const float *const nb[9][ZF_COUNT], int n, int64_t tx, int64_t tz, const ZoneParams &p,
		uint32_t *control, uint32_t *info, const uint32_t *const hint[9] = nullptr);

// Одна точка (инспектор): значения полей vals[ZF_COUNT] в мировой точке (x, z) без размытия и искажения.
// zone_w — веса зон (Z), layer_t — толщины слоёв, смешанные по зонам (L). Возвращает слово control.
uint32_t zones_point(const float *vals, double x, double z, const ZoneParams &p, std::vector<float> &zone_w,
		std::vector<float> &layer_t, uint32_t hint = 0x00008080u);

} // namespace terra
