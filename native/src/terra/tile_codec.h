// terracore: кодек и пирамида тайлов высот Terrain Studio (TS1) — чистый C++ без движка (юнит-тесты doctest).
// Та же логика на GDScript — addons/terra/core/terra_codec.gd (запасной путь без библиотеки); тесты сверяют их
// побитово.
//
// Тайл — n×n отсчётов (n = 2^k + 1, обычно 257), соседние тайлы делят край (отсчёт на границе есть в обоих).
// Пустота (нет данных) — NaN.
//
// Кодирование высот (до zstd, которое делает вызывающий):
//   1) квантование q = round(h / quantum), ограничение ±QMAX (2^28 квантов: ±268 км при 1 мм);
//      NaN → 0 + бит в маске пустот;
//   2) предсказание по соседям (как PNG «Paeth-сумма»): p = left + up − upleft (вне тайла — 0);
//      остаток r = q − p укладывается в int32 (|r| ≤ 4·QMAX = 2^30);
//   3) остатки int32 little-endian, байты переставлены по плоскостям (все младшие, затем вторые, …) —
//      у гладкого рельефа старшие плоскости почти сплошь 0x00/0xFF, zstd сжимает их почти в ноль.
// Формат блоба: [u8 flags: bit0 — есть маска пустот][маска n*n бит, если есть][4·n·n байт остатков по плоскостям].
#pragma once
#include <cstdint>
#include <vector>

namespace terra {

constexpr int32_t QMAX = 1 << 28;

// Кодирует n×n высот; quantum > 0 (м).
std::vector<uint8_t> encode_heights(const float *h, int n, double quantum);
// Декодирует; false — повреждённые данные (размер не сходится).
bool decode_heights(const uint8_t *data, size_t size, int n, double quantum, float *out);

// Родительский тайл из 4 детей (децимация через отсчёт: точно, без трещин между уровнями).
// children[j*2 + i] — ребёнок (i по x, j по z), nullptr — нет ребёнка (там NaN).
void downsample_heights(const float *const children[4], int n, float *out);

// То же для 32-битных данных (control map) и RGBA8 (тон): ближайший отсчёт.
void downsample_u32(const uint32_t *const children[4], int n, uint32_t *out);
void downsample_u32_empty(const uint32_t *const children[4], int n, uint32_t *out, uint32_t empty);

// Минимум и максимум без NaN; false — тайл пустой.
bool min_max(const float *h, size_t count, float &mn, float &mx);

} // namespace terra
