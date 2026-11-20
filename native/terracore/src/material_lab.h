// terracore: «Лаборатория материалов» (TS6c, раздел 23). Рецепт → микрорельеф тайла материала (поле высот,
// ~2×2 м, 512²) → запекание каналов → набор из 16 угловых тайлов Ванга (2 «цвета» углов; Lagae & Dutré 2006).
//
// Бесшовность по построению: всё случайное в тайле — «объекты» (бугорки шума свёрточного типа, камешки, комья,
// листья, хвоя, веточки, зёрна, следы, валики ряби, точки трещин), а каждый объект принадлежит зоне-владельцу:
//   * угол — квадрат ±W вокруг узла сетки; содержимое зависит только от цвета угла;
//   * ребро — полоса ±W вдоль ребра (без угловых квадратов); зависит от цветов его концов и направления;
//   * середина — остальное; своя у каждого из 16 тайлов.
// Объект радиусом ≤ R с центром в зоне ширины W = R + запас не выходит за тайлы, которые эту зону видят, поэтому
// соседние тайлы с одинаковыми цветами общего ребра / угла получают одинаковые высоты на стыке и в полосе запаса
// (по ней считаются нормали, AO, полости, сглаживание). Мелкий «шум зерна» тоже привязан к зоне (хеш от ключа зоны
// и положения в её системе координат).
#pragma once
#include <cstdint>
#include <vector>

namespace terra {

enum MatOpType { MOP_NOISE = 0, MOP_SCATTER, MOP_STAMP, MOP_CRACKS, MOP_RIPPLES, MOP_GRAIN, MOP_SMOOTH, MOP_PUDDLES,
	MOP_CRUMBLE, MOP_ROUND, MOP_SPRITES, MOP_STRATA, MOP_SLABS, MOP_VOLUME, MOP_FLOW, MOP_CREASES };
enum MatShape { SH_BUMP = 0, SH_PEBBLE, SH_CLOD, SH_LEAF, SH_NEEDLE, SH_TWIG, SH_GRAIN, SH_BOOT, SH_HOOF, SH_PAW,
	SH_RIDGE, SH_CHUNK, SH_PIT };

struct MatOp {
	int type = MOP_NOISE;
	int shape = SH_PEBBLE;
	uint32_t seed = 1;
	float scale = 0.1f;        // м: радиус (медиана) / масштаб бугорков / длина следа / ячейка трещин / длина волны
	float spread = 0.3f;       // разброс размеров (σ логнормального)
	float size_min = 0.0f, size_max = 1e9f;
	float density = 100.0f;    // на м² (шум и рябь — множитель плотности)
	float amp = 0.01f;         // м: высота / глубина
	int octaves = 1;
	float gain = 0.5f, lacunarity = 2.0f;
	float sink = 0.3f;         // доля высоты, утопленная в грунт
	float aspect = 1.0f;       // вытянутость (длина / ширина)
	float angle = 0.0f, angle_var = 180.0f;   // градусы
	float clump = 0.0f, clump_scale = 0.2f;   // 0..1 — доля в гроздьях (процесс Томаса), радиус грозди, м
	float rim = 0.3f;          // следы: валик (доля глубины)
	float flatten = 0.6f;      // следы: насколько примят рельеф внутри
	float width = 0.004f;      // трещины: ширина, м
	float curl = 0.002f;       // трещины: загиб краёв плиток вверх, м
	float softness = 0.5f;     // профиль: 0 — резкий, 1 — плавный
	float level = 0.0f;        // лужи: уровень воды, м
	float radius = 0.01f;      // сглаживание: радиус, м
	float strength = 1.0f;     // сглаживание: доля
	int sign = 0;              // шум: 0 — ±, 1 — вверх, −1 — вниз
	bool has_color = false;
	float color[3] = { 0.5f, 0.5f, 0.5f };
	float color_var = 0.1f;
	float rough = -1.0f;       // шероховатость там, где этот слой (−1 — общая)
	float metal = 0.0f;
	float coarse = 0.1f;       // зерно: доля крупных
	float glint = 0.0f;        // зерно: доля искрящихся зёрен
	bool sparse = true;        // следы: только в середине тайла (на углах / рёбрах повтор по сетке заметен)
	// неоднородность (рассыпка, рыхлая земля): плотность и размер меняются пятнами patch_scale (м) — где гуще и
	// мельче, где реже; cluster — мелкие комья липнут к крупным (рыхлая земля, следующий размер вокруг предыдущего)
	float patchiness = 0.0f;
	float patch_scale = 0.3f;
	float cluster = 0.0f;
	float plasticity = 0.5f;   // следы: вязкость — скруглённый вход, грязь вокруг тянется вниз, валик шире и ниже
	float soft_var = 0.0f;     // рыхлая земля: разброс плавности — пятнами (patch_scale) и у каждого кома свой
	float edge = 0.0f;         // рыхлая земля: крутизна краёв комьев (0 — пирамидка, 1 — стенки и плоская макушка: резкие тени)
	// складки (кожа): ячейки (вытянутые по aspect / angle), между ними — складки разной глубины (depth_var), ячейка
	// выпуклая (dome, м), края неровные (jag, доля ячейки); поры — pores на м², радиус pore_r, глубина pore_d, м
	float dome = 0.0f;
	float depth_var = 0.6f;
	float jag = 0.25f;
	float pores = 0.0f;
	float pore_r = 0.0004f;
	float pore_d = 0.0003f;
};

// Деталь конструктора (лист, шишка, мусор…): картинка RGBA (A — силуэт), доля среди деталей слоя, размер (длина), м,
// толщина, м, изгиб (края вверх, доля толщины).
struct MatSprite {
	int w = 0, h = 0;
	std::vector<uint8_t> rgba;
	float weight = 1, size = 0.05f, thickness = 0.002f, curl = 0.3f;
};

struct MatRecipe {
	float tile_m = 2.0f;
	int res = 512;
	uint32_t seed = 1;
	std::vector<MatOp> ops;
	// цвет: градиент по высоте (абсолютной, м)
	float h_lo = -0.02f, h_hi = 0.03f;
	std::vector<float> stops;  // t, r, g, b, …
	float cavity_dark = 0.35f;
	float variation = 0.12f, var_scale = 0.25f;
	float rough_base = 0.85f, rough_cavity = 0.1f, water_rough = 0.04f;
	float metal = 0.0f;
	float normalize_albedo = -1.0f;   // > 0 — средняя яркость тайлов приводится к этому (микроуровень: 0.5)
	// консистенция: пятна плотной / мягкой (мокрой) грязи размером wet_scale, сила wet_patch 0..1. Мягко: следы глубже,
	// темнее и мокрее, мелочь оплывает (глаже); плотно: следы мельче и светлее (утоптано), мелочь шершавая.
	float wet_patch = 0.0f, wet_scale = 0.4f;
	// мокрость грязи (−1 — не учитывать, 0 — сухо, 1 — жидко), по участкам — с картой консистенции. Мокро: мелкая
	// деталь тем ниже, чем меньше (текучесть), комья скруглены, мелочь заглажена (течёт), зерно под плёнкой, блики,
	// темнее; сухо: угловато, шероховато, мелкие комья могут торчать.
	float wetness = -1.0f;
	// слой деталей (лежат поверх рельефа мира): A альбедо — покрытие (где объект), extra.R — случайное число объекта
	// (плотность d показывает объекты с числом < d — целиком, без градиента), extra.G — высота над землёй
	bool detail = false;
	// объём (слой «Объём»): AO лучами по объёму вместо горизонта. Для вида сверху (карта высот, POM) нависание
	// схлопывается в свой верх, и горизонт по верху даёт ту же тень — лучи нужны для 3D-мешей вблизи (T-план)
	bool vol_ao = false;
	std::vector<MatSprite> sprites;
};

struct MatTile {
	int size = 0;                  // res + 2·gutter
	std::vector<float> height;     // м
	std::vector<uint8_t> albedo;   // RGBA8: цвет + A высота (нормированная h_lo..h_hi)
	std::vector<uint8_t> normal;   // RGBA8: R = nx·½+½, G = nz·½+½ (нормаль вверх-ориентированная, мир XZ), B AO, A шероховатость
	std::vector<uint8_t> extra;    // RGBA8: R глубина воды (0..2 см), G блёстки, B полость, A металличность
	float a_lo = 0, a_hi = 0;      // диапазон высот для A альбедо (рельеф / POM): все 16 тайлов, без среза
};

constexpr int MAT_GUTTER = 8;

// Цвета углов тайла по индексу: c0 (0,0) | c1 (T,0) << 1 | c2 (0,T) << 2 | c3 (T,T) << 3.
// Тайл ячейки мира (ix, iz) — mat_tile_index(ix, iz, seed) (тот же хеш — в шейдере).
uint32_t mat_corner_color(int64_t ix, int64_t iz, uint32_t seed);
int mat_tile_index(int64_t ix, int64_t iz, uint32_t seed);

void material_bake_tile(const MatRecipe &r, int tile_index, int gutter, MatTile &out);

// Все 16 тайлов (параллельно).
void material_bake_all(const MatRecipe &r, int gutter, std::vector<MatTile> &out, int threads = 0);
void material_bake_all_raw(const MatRecipe &r, int gutter, std::vector<MatTile> &out, int threads = 0);

// Мир из тайлов (cells_x × cells_z ячеек от (ix0, iz0)), выход — по step текселей на пиксель (среднее).
// mode: 0 — освещённый цвет (солнце az/el, AO), 1 — альбедо, 2 — высота (серым), 3 — нормаль, 4 — AO,
// 5 — шероховатость, 6 — вода / блёстки, 7 — номер тайла (цвет).
std::vector<uint8_t> material_compose(const std::vector<MatTile> &tiles, int res, int gutter, int64_t ix0, int64_t iz0,
		int cells_x, int cells_z, int step, uint32_t seed, int mode, float sun_az, float sun_el, int &out_w,
		int &out_h);

// TS6c+: вид «как в шейдере» с камеры на высоте cam_dist: средний уровень (тайлы Ванга) + микроуровень (свои
// тайлы, вес по числу текселей на пиксель и расстоянию — как в terra_terrain.gdshader), mip-уровни по размеру
// пикселя. Участок width_m × width_m с центром (cx, cz), out_px² пикселей, освещённо.
struct MatSet {
	const std::vector<MatTile> *tiles = nullptr;
	int res = 0, gutter = 0;
	float tile_m = 1;
	uint32_t seed = 0;
};
std::vector<uint8_t> material_view(const MatSet &meso, const MatSet &micro, float micro_strength, double cx, double cz,
		float width_m, int out_px, float cam_dist, float micro_distance, float sun_az, float sun_el, int mode = 0);

} // namespace terra
