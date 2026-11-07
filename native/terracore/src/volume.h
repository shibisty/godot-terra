// terracore V0: объём материала (раздел «объёмная детализация», claude/voxel_detail_plan.md).
// Тайлящийся блок W×L×D (x — поперёк волокон / по окружности ствола, y — вдоль волокон, z — глубина, вверх —
// наружу): кора из пластин (анизотропный периодический Вороной вдоль волокон), трещины между ними с «губой»
// (щель у поверхности уже, чем в глубине — пластины нависают), слои кора → под корой (луб) → древесина (волокна).
// Объём → сетка занятости → бейк карт: высоты трёх слоёв (поверхность, луб, древесина — для раскрытия слоя по
// глубине), нормаль, AO лучами по объёму (с нависаниями), карта горизонтов в 8 направлениях (тень щелей),
// полость, цвет, шероховатость, номер слоя. Всё периодично по x и y — карты бесшовны.
#pragma once
#include <cstdint>
#include <vector>

namespace terra {

struct VolumeParams {
	// размеры
	float size_x = 0.30f, size_y = 0.60f;   // м, период тайла
	float depth = 0.045f;                    // м, глубина блока
	int res = 256;                           // текселей по x (по y — пропорционально)
	uint32_t seed = 1;
	// пластины
	float plate = 0.045f;        // м, поперечник пластины
	float aspect = 2.5f;         // вытянутость вдоль волокон
	float jitter = 0.85f;        // разброс центров ячеек
	float plate_hvar = 0.004f;   // м, разброс высоты пластин
	float dome = 0.003f;         // м, выпуклость пластины
	float dome_r = 0.0f;         // м, полуширина купола гребня от кромки борозды (0 — половина ячейки гребня)
	float edge_jag = 0.0f;       // м, рваная кромка борозд (шум ~3 мм)
	float jag_scale = 0.006f;    // м, масштаб рваной кромки (вдоль ствола ×1.6)
	float plate_noise = 0.0012f; // м, мелкий рельеф поверхности пластины
	float rough_oct = 3.0f;      // октав шероховатости
	float rough_gain = 0.5f;     // затухание октав (больше — грубее мелочь)
	float flake = 0.5f;          // 0..1 — чешуйчатость (ступени-слои внутри пластины)
	float flake_step = 0.0015f;  // м, высота ступени
	float ridge = 1.0f;          // > 1 — иерархия: гребни в ridge раз крупнее пластин (главные борозды), пластины внутри
	float sec_depth = 0.35f;     // глубина вторичных трещин (доля fissure_depth)
	float sec_w = 0.6f;          // ширина вторичных трещин (доля fissure_w)
	// поперечные надломы гребней (дуб): гребень между двумя бороздами разбит на блоки неровными поперечными
	// трещинами; у блока своя высота и наклон, свой оттенок
	// третий ярус: сетка мелких трещинок на верхах гребней (крупное → среднее → мелкое)
	float micro_cracks = 0.0f;   // доля площади с трещинками (0 — нет)
	float micro_cell = 0.005f;   // м, ячейка
	float micro_aspect = 1.6f;   // вытянутость вдоль ствола
	float micro_w = 0.00035f;    // м, полуширина трещинки
	float micro_d = 0.0015f;     // м, глубина
	float cross = 0.0f;          // доля надломов (0 — нет)
	float cross_sp = 0.03f;      // м, шаг надломов вдоль ствола
	float cross_len = 0.022f;    // м, длина надлома поперёк (масштаб шума «силы»)
	float cross_depth = 0.4f;    // глубина (доля fissure_depth)
	float cross_w = 0.5f;        // ширина (доля fissure_w)
	float cross_h = 0.0f;        // м, разброс высоты блоков
	float cross_tilt = 0.0f;     // наклон верха блока вдоль ствола
	float fragment = 0.4f;       // раздробленность в среднем (0 — цельные гребни, 1 — мелкие пластины), меняется по тайлу
	float ribbons = 0.0f;        // доля полос-лент волокон (0 — нет)
	float ribbon_w = 0.006f;     // м, ширина ленты
	float ribbon_len = 0.2f;     // м, длина
	float ribbon_t = 0.0012f;    // м, толщина
	float ribbon_lift = 0.004f;  // м, насколько отходит конец
	// рост и разрывы (Lefebvre & Neyret): борозды из симуляции; fissure_w — полуширина, при которой борозда на всю глубину
	float fracture = 0.0f;
	float f_g0 = 0.65f, f_strain = 0.05f, f_kf = 0.6f, f_inglis = 6.0f, f_jitter = 0.35f, f_follow = 0.6f;
	float f_weakness = 0.5f, f_max_len = 0.0f, f_speed = 6.0f, f_ke = 2.0f, f_open_len = 0.04f, f_tip = 0.3f, f_open_aspect = 0.2f, f_join = 0.5f, f_smooth = 8.0f, f_min_w = 0.0f, f_gap = 0.0015f, f_slant = 0.0f, f_flow = 0.0f, f_flow_scale = 0.03f;
	int f_steps = 120;
	// мелочь объёмом
	float flakes = 0.0f;          // доля поверхности под чешуйками пробки (0 — нет)
	float flake_size = 0.008f;    // м, поперечник чешуйки
	float flake_aspect = 1.6f;    // вытянутость вдоль волокон
	float flake_t = 0.0012f;      // м, толщина слоя чешуек
	float flake_gap = 0.0005f;    // м, щель между чешуйками
	float flake_tilt = 0.08f;     // наклон чешуек (м / м)
	float flake_curl = 0.0012f;   // м, насколько отходят края
	float lamellae = 0.0f;        // м, выступ пластов на стенках борозд
	float lamella_step = 0.002f;  // м, шаг пластов по глубине
	float pits = 0.0f;            // плотность пор
	float pit_r = 0.0008f;        // м
	float micro_contrast = 0.0f;  // щели крошек темнее, выступы светлее (0..1)
	float speckle = 0.0f;         // пятна светлой / тёмной пробки (0..1)
	float lichen = 0.0f;          // лишайник точками (доля, 0..0.5)
	float c_lichen[3] = { 0.55f, 0.58f, 0.5f };
	float moss = 0.0f;           // доля мха
	float c_moss[3] = { 0.16f, 0.2f, 0.05f };
	float crumble = 0.0f;         // м, амплитуда 3D-шума плотности у поверхности (крошащаяся пробка)
	float crumble_reach = 0.5f;   // до какой доли глубины борозды крошатся стенки
	float crumble_scale = 0.004f; // м, крупнейшая октава
	float crumble_aspect = 1.5f;  // вытянутость вдоль волокон
	float v_shape = 0.0f;        // 0 — отвесные стенки борозды, 1 — V-образная
	float block_h = 0.0f;        // м, своя высота каждой пластины (уступы на надломах)
	float tilt = 0.0f;           // наклон верха пластины вдоль волокон (м / м)
	float scales = 0.0f;         // доля площади, где сошла чешуйка (виден нижний слой)
	float scale_t = 0.0015f;     // м, толщина чешуйки
	float c_scale[3] = { 0.75f, 0.38f, 0.18f };   // цвет под чешуйкой (сосна — оранжевый)
	float patches = 0.0f;        // берёза: доля тёмных пятен старой коры (трещины только в них)
	float lenticels = 0.0f;      // берёза: плотность чечевичек
	float lenticel_len = 0.012f; // м
	float lenticel_gap = 0.012f; // м, шаг рядов
	float warp = 0.35f;          // искривление пластин и трещин (доля поперечника)
	float strands = 0.0008f;     // м, глубина волокнистых бороздок по пластине
	// трещины
	float fissure_depth = 0.022f; // м
	float fissure_w = 0.0025f;    // м, полуширина щели у поверхности (губа)
	float undercut = 0.004f;      // м, насколько щель шире в глубине (нависание пластин)
	float lip = 0.004f;           // м, толщина губы (глубина, на которой щель начинает расширяться)
	float shoulder = 0.002f;      // м, скругление кромки
	float branch = 0.35f;         // 0..1 — доля «перемычек» (щели прерываются)
	// слои
	float bark_t = 0.030f;       // м, кора от верха до луба
	float inner_t = 0.004f;      // м, луб (под корой)
	float fibre = 0.0007f;       // м, рельеф волокон древесины
	float fibre_scale = 0.004f;  // м, шаг волокон поперёк
	// цвет (линейные 0..1)
	float c_top[3] = { 0.42f, 0.36f, 0.30f };     // верх пластин (выветренный)
	float c_fissure[3] = { 0.20f, 0.14f, 0.10f }; // стенки и дно щелей
	float c_inner[3] = { 0.62f, 0.32f, 0.18f };   // луб
	float c_wood[3] = { 0.78f, 0.66f, 0.48f };    // древесина
	float color_var = 0.12f;
	float weather = 0.5f;        // выветренные серые пятна на гребнях (крупный масштаб)
	float streaks = 0.25f;       // тёмные потёки вдоль волокон
	float fibre_contrast = 0.0f; // тёмные промежутки между тяжами волокон в цвете (0..1)
	float c_streak[3] = { 0.30f, 0.24f, 0.18f }; // цвет полос вдоль волокон
	float streak_mix = 0.0f;     // доля полос этого цвета
	float rough_top = 0.82f, rough_fissure = 0.95f;
	// бейк
	int ao_rays = 24;
	float ao_dist = 0.02f;       // м
	float horizon_dist = 0.03f;  // м
};

struct VolumeBake {
	int w = 0, h = 0, d = 0;
	float texel = 0.0f;                      // м
	std::vector<float> height, h_inner, h_wood;  // м (0 — дно блока)
	std::vector<uint8_t> normal;             // RGB8, касательное пространство (x, y, z — наружу)
	std::vector<uint8_t> ao;                 // R8
	std::vector<uint8_t> horizon;            // 8 байт на тексель: sin угла горизонта (0..1) по направлениям 0..7 (через 45°, от +x против часовой)
	std::vector<uint8_t> cavity;             // R8
	std::vector<uint8_t> albedo;             // RGB8 (sRGB)
	std::vector<uint8_t> rough;              // R8
	std::vector<uint8_t> layer;              // R8: 0 кора верх, 1 стенки / дно щели, 2 луб, 3 древесина
	double ms_volume = 0, ms_bake = 0;
	int64_t solid = 0;
};

// Объём (только сетка занятости, для тестов и сетки из SDF): 1 — твёрдо.
void volume_occupancy(const VolumeParams &p, int &w, int &h, int &d, std::vector<uint8_t> &occ);
VolumeBake volume_bake(const VolumeParams &p);
// «Фото» бейка (для подбора по фото): цвет × (небо × AO + солнце × тень по горизонту), RGBA8 sRGB.
// az — азимут солнца (рад, от +x против часовой в осях тайла), el — высота (рад), amb — доля неба.
std::vector<uint8_t> volume_shade(const VolumeBake &b, float az, float el, float amb);

} // namespace terra
