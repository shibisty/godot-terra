// terracore: процедурный генератор высот (TS1 — «синтетический мир» для проверки стриминга на сотни км;
// позже — один из генераторов стека TS4). Чистый C++, шум — FastNoiseLite (MIT, тот же заголовок, что в Godot).
// Та же формула на GDScript — addons/terra/core/terra_generator.gd (запасной путь; в нём координаты float32,
// поэтому вдали от нуля совпадение только с допуском).
//
// Высота в точке мира (x, z), м:
//   c    = континент  (OpenSimplex2, FBm 5 окт.)          — суша/низины
//   mask = smoothstep(0.05, 0.45, c)                       — где горы
//   r    = (гребни (OpenSimplex2, Ridged 7 окт.) + 1) / 2
//   hl   = холмы      (OpenSimplex2, FBm 5 окт.)
//   d    = детали     (OpenSimplex2, FBm 3 окт.)
//   h = base + c·Ac + mask·r²·Am + hl·Ah·(0.35 + 0.65·(1 − mask)) + d·Ad
// Отсчёт (i, j) тайла: x = (gx0 + i)·spacing, z = (gz0 + j)·spacing — непрерывная функция, поэтому грубый уровень
// пирамиды — точная децимация тонкого.
//
// Спектральные хребты (spec_amp > 0, тип «spectral» генератора): + M·S(x, z)·spec_amp, S — поле spectral.h (0..1,
// период spec.period, бесшовно, мельче spec.split погашено), M = mix(1, mask, spec_mask) — только в горах континента
// или везде. Средние детали (мельче split) — шум холмов (частота 1/split у типа «spectral»), ×(0.3 + 0.7 S)·(0.4 +
// 0.6 M): гуще на гребнях, тише в долинах; мелкие — шум деталей, как всегда.
#pragma once
#include <cstdint>
#include <memory>

#include "spectral.h"

namespace terra {

struct GenParams {
	int seed = 1;
	double base = 0.0;
	double continent_amp = 700.0, continent_freq = 1.0 / 80000.0;
	double mountain_amp = 1800.0, mountain_freq = 1.0 / 16000.0;
	double hills_amp = 80.0, hills_freq = 1.0 / 2500.0;
	double detail_amp = 1.5, detail_freq = 1.0 / 120.0;
	double spec_amp = 0.0, spec_mask = 0.0;
	SpectralParams spec;
};

class TerrainGen {
public:
	explicit TerrainGen(const GenParams &p);
	~TerrainGen();
	double height(double x, double z) const;
	// n×n отсчётов с шагом spacing от глобального отсчёта (gx0, gz0).
	void tile(int64_t gx0, int64_t gz0, int n, double spacing, float *out) const;

private:
	struct Impl;
	Impl *impl;
	GenParams p;
	std::shared_ptr<const SpectralField> spec;
};

double smoothstep(double a, double b, double x);

} // namespace terra
