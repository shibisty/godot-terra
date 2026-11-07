// SB1: поле фазы зыби с рефракцией (эйконал |grad S| = k(h), fast sweeping) и перенос энергии вдоль лучей -
// для часов прибоя (addons/terra_water/core/surf_phase.gd - тот же алгоритм на GDScript, тесты сверяют).
#pragma once

#include <vector>

namespace terra {

struct SurfPhaseParams {
	double cell = 8.0;
	double x0 = 0.0, z0 = 0.0;        // мир: узел (0, 0)
	double omega = 0.6;
	double dx = 0.0, dz = 1.0;        // направление волн (единичное)
	int iters = 6, p_iters = 4;
	double tol = 1e-4;
	double h_wet = 0.05, h_min = 0.25;
	double kr_min = 0.2, kr_max = 1.6;
	int blur = 3;
	double h_ref = 200.0;             // глубина моря: плоская волна границы
};

struct SurfPhaseOut {
	std::vector<float> s, kr, gx, gz;
	int iters = 0;
};

double surf_wavenumber(double omega, double h, double h_min);

// depth - n x n (строка - по x)
SurfPhaseOut surf_phase(const float *depth, int n, const SurfPhaseParams &p);

} // namespace terra
