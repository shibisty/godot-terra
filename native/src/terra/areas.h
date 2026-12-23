// terracore: области-маски (перо, раздел 22): многоугольник в мировых метрах → вес 0..1 в отсчётах с мягким краем;
// размытие и «заплатка» (гармоническое заполнение) для операций с рельефом в области.
#pragma once
#include <cstdint>
#include <vector>

namespace terra {

// Знаковое расстояние до многоугольника (м; > 0 — внутри), poly — x, z парами (замкнут неявно).
double polygon_sdist(const double *poly, int npts, double x, double z);

// Вес области в отсчётах w×h от глобального (rgx0, rgz0) уровня с шагом sp: 1 глубже feather внутри, 0 снаружи,
// между — smoothstep по расстоянию до края (feather ≤ 0 — резкий край).
void polygon_mask(const double *poly, int npts, double feather, int w, int h, int64_t rgx0, int64_t rgz0, double sp,
		float *out);

// Размытие (3 прохода скользящего среднего ≈ гаусс) радиусом r отсчётов; NaN — не трогается и не учитывается.
void blur_region(float *a, int w, int h, int r);

// Заполнить отсчёты с mask > 0.5 гармонически (Лаплас, итерации Гаусса — Зейделя с ускорением) от соседей снаружи.
void inpaint_laplace(float *a, const float *mask, int w, int h, int iters);

// Пересэмплирование сетки src (sw×sh, отсчёт (0,0) в мировой (sx0, sz0), шаг ssp) в сетку dw×dh (dx0, dz0, dsp)
// по аффинному отображению мировых координат A: src_x = A0·x + A1·z + A2, src_z = A3·x + A4·z + A5 (x, z — точка
// приёмника); значение = k·билинейно + P0 + P1·x + P2·z. Вне src — NaN.
void resample_affine(const float *src, int sw, int sh, double sx0, double sz0, double ssp, int dw, int dh, double dx0,
		double dz0, double dsp, const double A[6], double k, const double P[3], float *out);

// Приращение высот области: mode 0 — заменить на src, 1 — добавить src, 2 — max, 3 — min; вес = min(1, mask·gain);
// src == nullptr — постоянное value. NaN в маске / src / h — без изменений.
void area_blend(const float *h, const float *src, float value, const float *mask, float gain, int mode, size_t count,
		float *delta);

} // namespace terra
