// terracore: спектральный рельеф — «хребты как волны» (FFT, как море по Тессендорфу, claude/ocean_look_plan.md).
//
// Поле высот периода period (м) на сетке n×n (n — степень двойки): случайные фазы со спектром
//   P(k) = (1 − fbm)·Pволн(k)·D(θ) + fbm·Pшум(k)   (доли — по дисперсии, каждая часть нормирована),
//   Pволн = k^−tail · exp(−1.25 (kp/k)²) · γ^r(k)   (JONSWAP по k: пик kp = 2π/wavelength, острота пика γ = peak),
//   D(θ)  = (1 − cross)·|cos(θ − dir)|^spread + cross·|cos(θ − dir − 90°)|^spread   (spread 0 — без направления),
//   Pшум  = k^−3.6 (fBm, H ≈ 0.8) — крупное и мелкое без пика.
// Время (time): фазы по дисперсии ω ∝ √k (как у глубокой воды; пик — полный оборот за time = 1): тот же характер,
// другой рисунок («морфинг»). Острота (chop 0..1): смещение Тессендорфа x' = x − λ·D(x), D = F⁻¹(−i k/|k| H) —
// только крупные волны (H·exp(−(k/2.5kp)²)), λ — доля chop предела складок (якобиан ≥ 0.25 у 99.9 % отсчётов):
// гребни острые, ложбины широкие. invert — наоборот (острые долины, круглые гребни). Высоты нормированы в 0..1.
// Мельче split спектр гаснет (×exp(−(k/ks)⁴), ks = 2π/split): средние и мелкие детали — шум генератора (TerrainGen:
// холмы на частоте 1/split, их высота по умолчанию продолжает спектр). Поле бесшовно по периоду; выборка — бикубическая (Катмулл — Ром), непрерывна (пирамида — децимация).
#pragma once
#include <cstdint>
#include <memory>
#include <vector>

namespace terra {

struct SpectralParams {
	int seed = 1;
	int n = 0;                   // 0 — по границе split: отсчёт ≤ split/4 (не больше 2048)
	double period = 32000.0;     // м
	double wavelength = 2000.0;  // м: шаг хребтов (пик спектра)
	double dir = 0.0;            // рад: направление бега волн (хребты — поперёк; spec_dir — направление хребтов)
	double spread = 8.0;         // степень cos: больше — длиннее гряды; 0 — без направления
	double cross = 0.0;          // доля поперечной гряды (0..1)
	double peak = 3.3;           // γ: острота пика (1 — широкий, 7 — правильные гряды)
	double tail = 4.0;           // наклон хвоста k^−tail: меньше — больше мелочи
	double split = 400.0;        // м: граница «спектр / шум» — мельче спектр гаснет (там шум генератора)
	double fbm = 0.25;           // доля шума fBm (0..1)
	double chop = 0.6;           // острота гребней — доля предела складок (0..1)
	double time = 0.0;           // «морфинг»
	bool invert = false;
};

struct SpectralField {
	int n = 0;
	double period = 1.0;
	std::vector<float> h;        // n×n, 0..1
	float mean = 0.5f;
	double lambda = 0.0;         // смещение гребней (доля поля D)
	double ms = 0.0;
	double sample(double x, double z) const;   // м, периодически, бикубически
};

// Периодическая бикубическая выборка поля n×n периода period (м).
double spectral_sample(const float *h, int n, double period, double x, double z);

std::shared_ptr<const SpectralField> spectral_build(const SpectralParams &p);
// Кэш (несколько последних полей; потокобезопасно): то же поле для генератора, кисти и предпросмотра.
std::shared_ptr<const SpectralField> spectral_cached(const SpectralParams &p);

} // namespace terra
