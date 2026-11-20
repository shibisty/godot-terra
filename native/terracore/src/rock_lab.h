#pragma once
// RK1: «Лаборатория камней» — одна формула на все размеры (галька 3 см … глыба 1.5 м).
// Камень — поле расстояния в метрах: эллипсоид с неровностями (шум, гладкий или гребневый) → срезы плоскостями по
// системам трещин (плоские грани при округлых остальных; идея «соскабливания» gl-rock, MIT, Erkaman) → поры
// (вулканические пузыри: вычитание сфер нескольких размеров из решётки со случайным смещением; размеры задаются в
// МЕТРАХ — у мелкого и крупного камня поры одного физического размера) → наплывы («цветная капуста» аа-лавы).
// Мельче 2 ячеек сетки геометрией не рисуется — это дело материала (те же статистики, запечённые в TerraMaterialLab).
// Сетка — surface nets по плотной решётке (поры считаются только в полосе у поверхности).
// Вершина: COLOR = (глубина пор, свежий скол, пятно (выветривание / окисление), открытость (AO по полю)).
// Идеи: SeedRock (MIT, reed-soul) — граф структуры «поле один раз — сетка на любом LOD»; gl-rock (MIT) — срезы.
#include <cstdint>
#include <vector>

namespace terra {

struct RockPore {
	float cell = 0.05f;      // м: ячейка решётки (одна пора на ячейку, с вероятностью dens)
	float rmin = 0.15f;      // радиус поры — доля ячейки: rmin + (rmax − rmin)·u²
	float rmax = 0.4f;
	float dens = 0.8f;
	uint32_t seed = 1;
};

struct RockParams {
	uint32_t seed = 1;
	float size = 0.3f;           // м: радиус (наибольшая полуось до неровностей)
	float axes[3] = { 1.0f, 0.8f, 0.75f };
	float axes_var = 0.15f;      // случайный разброс полуосей (доля)
	float disp = 0.22f;          // амплитуда неровностей, доля size
	float disp_scale = 1.3f;     // частота шума (1 / size)
	int disp_oct = 4;
	float disp_gain = 0.5f;
	float ridged = 0.0f;         // 0 — гладкий fBm, 1 — гребневый (острые гряды)
	int cuts = 3;                // плоскостей среза
	float cut_k = 0.05f;         // скругление рёбер, доля size
	float cut_min = 0.55f, cut_max = 0.8f;   // положение плоскости, доля size
	float cut_flat = 0.0f;       // 0 — плоскости в любом направлении, 1 — преимущественно по слоистости (ось слоёв)
	float layer_axis[3] = { 0.0f, 1.0f, 0.0f };
	std::vector<RockPore> pores;
	float pore_k = 0.012f;       // м: гладкость края поры (радиус гладкого вычитания)
	float pore_zone = 0.0f;      // 0..1: пятнистость плотности пор (газонасыщенные зоны)
	float pore_zone_scale = 2.0f;// частота пятен (1 / size)
	float pore_stretch = 1.0f;   // вытянутость пор вдоль потока
	// наплывы / комки (аа-клинкер)
	float knob_cell = 0.0f;      // м; 0 — нет
	float knob_rmin = 0.25f, knob_rmax = 0.5f, knob_dens = 0.8f;
	float knob_k = 0.02f;        // м: гладкость слияния комков
	int knob_levels = 1;         // уровней комков (каждый следующий — в 0.42 раза мельче)
	float knob_wobble = 0.0f;    // неровность формы комка, доля радиуса
	// мелкая шероховатость (сколы): шум по высоте, доля size
	float rough_amp = 0.0f;
	float rough_scale = 12.0f;   // 1 / size
	float res = 110.0f;          // ячеек сетки по диаметру
	float min_pore_cells = 2.0f; // поры мельче — не геометрией
};

struct RockMesh {
	std::vector<float> pos, nrm, col;   // xyz, xyz, rgba (по 3 / 3 / 4 на вершину)
	std::vector<int32_t> idx;
	float bmin[3] = { 0, 0, 0 }, bmax[3] = { 0, 0, 0 };
	float cell = 0.0f;
	int grid = 0;
	int pores_used = 0, pores_skipped = 0;
	double ms = 0;
};

RockMesh rock_generate(const RockParams &p);

} // namespace terra
