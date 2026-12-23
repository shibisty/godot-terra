// terracore: эрозия (TS4) — гидравлическая по модели «труб» (Mei, Decaudin, Hu 2007: «Fast Hydraulic Erosion
// Simulation and Visualization on GPU») + термическая (осыпание круче угла естественного откоса).
// Сетка W×H, шаг cell м; внутри всё считается в единицах клетки (высота / cell), наружу — метры.
// Шаг (dt): дождь → потоки по 8 трубам (4 по осям + диагонали — без «полос» вдоль осей сетки) (ускорение по разнице уровней воды, ограничение объёмом клетки) →
// уровень воды и скорость → ёмкость переноса C = Kc·max(sin α, min)·|v|·f(глубина) → размыв (C > s) или
// осаждение (C < s) → перенос взвеси назад по скорости (полу-Лагранж) → испарение; каждые thermal_every
// шагов — термическая эрозия (8 соседей, излишек над углом откоса распределяется пропорционально).
// Море (уровень sea_level): клетки ниже — вода до уровня моря (поток в море тормозится — дельты).
// Края: вода уходит наружу (открытая граница). Все проходы — чтение старых массивов, запись новых: результат
// не зависит от числа потоков.
#pragma once
#include <cstdint>
#include <vector>

namespace terra {

struct ErosionParams {
	double cell = 2.0;           // шаг сетки, м
	float dt = 0.05f;            // шаг по времени (единицы модели)
	float rain = 0.012f;         // дождь за шаг, м воды (равномерно; с rain_noise — пятнами)
	float rain_noise = 0.5f;     // 0..1: доля дождя «пятнами» (каждый шаг — свои случайные ячейки)
	float evaporation = 0.02f;   // доля воды за единицу времени
	float capacity = 0.4f;       // Kc — ёмкость переноса
	float dissolve = 0.3f;       // Ks — скорость размыва
	float deposit = 0.3f;        // Kd — скорость осаждения
	float min_tilt = 0.03f;      // нижний предел sin α (на ровном вода всё равно уносит)
	float max_depth = 0.5f;      // м: ёмкость растёт с глубиной до этой (глубже — не растёт)
	float max_erode = 0.05f;     // м за шаг: предел размыва в клетке (устойчивость)
	float talus_deg = 40.0f;     // угол откоса термической эрозии
	float thermal_rate = 0.15f;   // доля излишка за проход
	int thermal_every = 8;       // шагов между проходами термической эрозии (0 — без неё)
	float sea_level = -1e9f;     // м; ниже — море
	uint32_t seed = 1;
};

class Erosion {
public:
	void setup(const float *heights, int W, int H, const ErosionParams &p);
	// iters шагов; threads — потоков (0 — по числу ядер)
	void run(int iters, int threads = 0);
	int steps_done() const { return steps; }
	// высоты, м (W×H)
	void heights(float *out) const;
	// вода (средняя за последние шаги, м) — где текли реки
	void water(float *out) const;
	// средний поток |v|·d (м²/с в единицах модели) — русла
	void flow(float *out) const;

private:
	int W = 0, H = 0, steps = 0;
	ErosionParams p;
	float inv_cell = 0.5f;
	std::vector<float> b, d, s, f, u, v;   // f — потоки по 8 трубам (8 на клетку)
	std::vector<float> d2, s2, b2, tout, tsum, wacc, facc;
	int acc_n = 0;
	void thermal(int threads);
	void thermal_pool(void *pool);
};

// TS3+: кисть «каналы» — явные русла по стоку (закон «потоковой мощности», stream power): площадь водосбора A по
// MFD (Freeman, p = 1.1) от высоких к низким, врезание e = k·√max(0, A − a0)·S (S — уклон к самому низкому соседу;
// не глубже 45 % перепада — без ям), взвесь идёт вниз вместе с водой и оседает, где ёмкость kc·√A·S меньше груза
// (конусы выноса у подножия); изменение слегка размывается (русло шире одной клетки). iters проходов. В метрах.
struct ChannelParams {
	double cell = 1.0;
	int iters = 20;
	float k = 0.006f;          // врезание за проход, м на (√м²·уклон)
	float a0 = 200.0f;         // м²: водосбор, с которого начинается русло
	float kc = 0.06f;          // ёмкость переноса (то же в единицах): больше — наносы только на выполаживании
	float deposit = 0.5f;      // доля излишка груза, оседающая в клетке
	float max_cut = 0.5f;      // м за проход
	float widen = 0.35f;       // 0..1: размытие изменения за проход (ширина русла)
};
void carve_channels(float *h, int W, int H, const ChannelParams &p);

// F5 (claude/voxel_detail_plan.md): хребты по водоразделам. Проход: ямы заполнить (priority-flood), сток MFD — по
// рельефу (долины) и по перевёрнутому (водоразделы → гребни); гребни поднимаются, долины врезаются (stream power),
// равномерное поднятие — рельеф растёт, гребни острее (как у гор, где поднятие и врезание уравновешены).
struct RidgeParams {
	double cell = 1.0;
	int iters = 12;
	float uplift = 0.05f;      // м за проход (всей области)
	float k_ridge = 0.25f;     // м за проход на гребне (по доле ln стока по перевёрнутому)
	float k_valley = 0.006f;   // врезание долин, м на (√м²·уклон)
	float a0 = 400.0f;         // м²: водосбор, с которого режется долина
	float r0 = 0.45f;          // порог гребня (доля ln наибольшего стока по перевёрнутому)
	float ridge_w = 6.0f;      // м: ширина полосы гребня
	float talus_deg = 40.0f;   // круче — осыпается (борта долин)
};
void ridge_sculpt(float *h, int W, int H, const RidgeParams &p);

// F5: река по стоку — русло шириной ∝ √водосбора, дно — только вниз по течению, берега плавные. Ямы заполняются.
// lines — осевые линии рек: на линию [n, затем n × (x, z — клетки, дно, м, ширина, м, водосбор, м²)].
struct RiverParams {
	double cell = 1.0;
	float a_river = 20000.0f;  // м²: водосбор, с которого река
	float kw = 0.02f;          // ширина = kw·√A, м
	float w_min = 2.0f, w_max = 40.0f;
	float kd = 0.35f;          // глубина = d0 + kd·ln(1 + A / a_river), м
	float d0 = 0.6f;
	float bank = 1.5f;         // ширина откоса берега — доля полуширины
	float flat = 0.7f;         // доля полуширины — плоское дно
};
void river_carve(float *h, int W, int H, const RiverParams &p, std::vector<float> &lines);

// 24.11.2026: река по пути (кисть «Река» по мыши; рисуют, где надо, а не где течёт): русло вдоль ломаной pts —
// n точек (x, z — клетки области, bed — дно, м; дно задаёт вызывающий: вниз по течению не выше). Профиль поперёк:
// дно до half_bed м от оси, дальше откос bank_slope (м высоты на м) — до рельефа; дальше reach м не режет.
// Только врезает: h = min(h, профиль); NaN не трогает.
void river_path(float *h, int W, int H, const float *pts, int n, float cell, float half_bed, float bank_slope, float reach);

} // namespace terra
