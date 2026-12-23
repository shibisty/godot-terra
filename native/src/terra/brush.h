// terracore: кисти рельефа (TS3) — операции над областью из нескольких тайлов одного уровня.
// Тайлы собираются в одну область (общие края совпадают), операция идёт по области, результат раскладывается
// обратно — края соседних тайлов остаются одинаковыми, сглаживание видит соседей через границы тайлов.
// Вес кисти: w(d) = 1 − smoothstep(hardness·R, R, d), 0 за радиусом. Пустоты (NaN) кисть не трогает.
#pragma once
#include <cstdint>
#include <vector>

namespace terra {

enum BrushOp {
	BRUSH_RAISE = 0,   // h += strength · dt · w            (strength, м/с; < 0 — опустить)
	BRUSH_SMOOTH = 1,  // h → среднее 3×3, доля strength · w (0..1 за мазок)
	BRUSH_FLATTEN = 2, // h → target, доля strength · w
	BRUSH_NOISE = 3,   // h += strength · dt · w · fbm(x, z) (частота noise_freq, зерно noise_seed)
	BRUSH_STAMP = 4,   // штамп (карта s×s, 0..1): add — h += s·height·w; max — h = max(h, target + s·height)
	BRUSH_SET = 5,     // h → target жёстко внутри (w > 0.5) — для тестов и «залить»
	BRUSH_PAINT = 6,   // TS6: control map — покрасить поверхностью surface, доля strength · w за отпечаток
	BRUSH_TERRACE = 7, // террасы: h → ступень (шаг stamp_height, смещение target), доля strength · w
	BRUSH_SPECTRAL = 8, // спектральные хребты (поле stamp s×s 0..1, период field_period, по миру — мазки согласованы):
	                    // h += strength · dt · w · (S − off) · stamp_height; off — 0 (mode 0) или field_mean (mode 1)
};

struct BrushParams {
	int op = BRUSH_RAISE;
	double cx = 0, cz = 0;      // центр, мир (м)
	double radius = 10, strength = 1, hardness = 0.5;
	double spacing = 1;         // шаг уровня (м)
	double dt = 1.0 / 60.0;
	double target = 0;
	double noise_freq = 0.02;
	int noise_seed = 1;
	int stamp_size = 0;
	double stamp_rot = 0, stamp_height = 10;
	int stamp_mode = 0;         // 0 add, 1 max
	int surface = 0;            // PAINT: id поверхности (63 — «авто», ластик)
	double edge_noise = 0;      // PAINT: рваный край, 0..1 (шум частоты noise_freq)
	int hint_channel = -1;      // TS6b: ≥ 0 — кисть подсказок правилам (а не control map): 0 влажность, 1 каменистость,
	                            // −2 — снег слоем (биты 20–23 control map, к hint_value)
	                            // 2 зона, 3 снять подсказки
	double hint_value = 0;
	int falloff = 0;            // спад к краю: 0 плавный (smoothstep от hardness), 1 линейный (конус — пик),
	                            // 2 сфера (купол), 3 плоский (жёсткий край — плато), 4 игла ((1 − d/R)^power), 5 гаусс
	double power = 2.0;         // для 4 (игла) и 5 (гаусс: σ = R / power)
	double field_period = 0;    // BRUSH_SPECTRAL: период поля, м
	double field_mean = 0.5;      // 0/1: −1..1 (суше / мокрее, мягче / каменистее); 2: номер зоны + 1 (0 — снять)
};

// TS6: control map — 24 бита (точно в float32): base 6 бит | overlay 6 бит << 6 | blend 8 бит << 12 |
// флаги 4 бита << 20. blend — доля overlay 0..255. id 63 — «авто» (поверхность по правилам шейдера).
constexpr uint32_t CONTROL_AUTO_ID = 63;
constexpr uint32_t CONTROL_DEFAULT = CONTROL_AUTO_ID | (CONTROL_AUTO_ID << 6);
// Один отсчёт: красим поверхностью s с долей k (0..1). Пара (base, overlay) — две поверхности отсчёта;
// новая вытесняет более слабую.
uint32_t control_paint(uint32_t c, uint32_t s, double k);

// TS6b: подсказки правилам — RGBA8 на отсчёт: R влажность (128 — 0), G каменистость (128 — 0), B зона + 1 (0 — нет),
// A сила подсказки зоны. Нейтральное слово — HINT_NEUTRAL.
constexpr uint32_t HINT_NEUTRAL = 0x00008080u;
uint32_t hint_paint(uint32_t c, int channel, double value, double k);
// Снег слоем (claude/landforms_plan.md, раздел 19): биты 20–23 слова control — количество снега 0..15; сдвиг к target
// (0..1) на долю k (заметный отпечаток — хоть на ступень). Кисть: hint_channel = −2, hint_value — target.
uint32_t snow_paint(uint32_t c, double target, double k);

// src[i] — n×n высот тайла (tx[i], tz[i]) уровня до отпечатка (nullptr — тайла нет), dst[i] — куда писать
// (копия src). Тайлы обрабатываются параллельно; соседи читаются из src (края у соседей выходят одинаковыми).
// changed[i] — сколько отсчётов тайла изменилось. Возвращает сумму.
// lock (может быть nullptr) — по тайлу n×n байт или nullptr: отсчёты, которые BRUSH_SMOOTH не меняет (V4: клетки
// с объёмом — отсчёты у отвесной стенки и полости: по ту сторону стенки высота другая, и среднее 3×3 через неё —
// не сглаживание, а перенос высоты; такие места сглаживает объём). В среднее соседних открытых отсчётов закрытый
// входит как есть: открытый отсчёт стенкой от соседей не отделён. Отсчёт на общем крае тайлов помечается во всех них.
int64_t brush_apply(const std::vector<const float *> &src, const std::vector<float *> &dst,
		const std::vector<int64_t> &tx, const std::vector<int64_t> &tz, int n, const BrushParams &p,
		const float *stamp, std::vector<int64_t> &changed, const std::vector<const uint8_t *> *lock = nullptr);

// То же для control map (src — n×n uint32; nullptr — тайла нет). Тайл без control передавать заполненным
// CONTROL_DEFAULT.
int64_t paint_apply(const std::vector<const uint32_t *> &src, const std::vector<uint32_t *> &dst,
		const std::vector<int64_t> &tx, const std::vector<int64_t> &tz, int n, const BrushParams &p,
		std::vector<int64_t> &changed);

// Вес кисти по расстоянию d (0..R) — общий для всех операций.
double brush_weight(const BrushParams &p, double d);

// Родитель из 4 детей с сохранением прежних значений родителя там, где у детей пусто (NaN / нет ребёнка).
void downsample_merge(const float *const children[4], int n, float *parent);

} // namespace terra
