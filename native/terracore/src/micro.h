// terracore: микрорельеф зон до метра (claude/landforms_plan.md, п. 3, раздел 6).
//
// Участок W×H (шаг cell м, мир левого верхнего отсчёта — origin): прибавка высот Δ от генераторов микрорельефа
// зон, смешанных весами зон в клетке (zone1 | zone2 << 8 | вес1·255 << 16, как info compute_zones; 255 — нет).
// Сетка зон может быть грубее участка: zratio клеток участка на клетку зон, zoff — сдвиг участка в клетках зон.
// Всё детерминировано мировыми координатами (зерно): соседние участки сходятся, повтор — тот же рельеф.
//
// Генераторы (op):
//   rough       — мелкий шум (h м, scale м, 3 октавы);
//   hummocks    — кочки: точки ~ density на м² (решётка с разбросом), купол h·(1 − (d/r)²)², r и h — в пределах
//                 [r0, r1], [h0, h1]; hollows — то же вниз (мочажины, западины);
//   terracettes — тропы скота: ступени по горизонталям (сглаженная высота / подъём ступени step), излом шумом,
//                 пятнами с разрывами, только на уклонах [s0, s1]°;
//   treefall    — вывалы деревьев: яма (глубина 0.8·h) у бывшего ствола и бугор корневой пластины (h) рядом,
//                 по направлению падения; r — радиус ямы;
//   gullies     — промоины по стоку: врезание k·(√A − √a0)·S (A — водосбор участка, м²), не глубже depth, V-профиль;
//   polygons    — морозные полигоны: ячейки Вороного (cell м), валики по границам (rim м, ширина width м),
//                 середины ниже;
//   blocks      — глыбы: точки ~ density, суперэллипс (size [s0, s1] м, h [h0, h1] м), повёрнуты.
// Вес генератора в точке — вес его зоны (у точечных — в центре точки, чтобы кочка не резалась границей зоны).
#pragma once
#include <cstdint>
#include <string>
#include <vector>

namespace terra {

struct MicroOp {
	std::string op;
	float density = 0.05f;               // на м²
	float r0 = 0.3f, r1 = 0.7f;          // м: радиус / размер
	float h0 = 0.1f, h1 = 0.3f;          // м: высота
	float scale = 3.0f;                  // м: rough, polygons (ячейка)
	float s0 = 15.0f, s1 = 35.0f;        // °: уклоны (terracettes)
	float step = 0.5f;                   // м: подъём ступени (terracettes)
	float k = 0.02f, a0 = 400.0f;        // gullies
	float width = 0.8f;                  // м: polygons — ширина валика
	float amount = 1.0f;                 // общий множитель
};

struct MicroParams {
	double cell = 1.0;
	double origin_x = 0.0, origin_z = 0.0;
	uint32_t seed = 1;
	float strength = 1.0f;
	std::vector<std::vector<MicroOp>> zones;   // по индексу зоны набора
	const float *zone_info = nullptr;          // зоны: zw×zh (info как float)
	int zw = 0, zh = 0;
	float zratio = 1.0f;                       // клеток участка на клетку зон
	float zoff_x = 0.0f, zoff_z = 0.0f;        // участок в клетках зон
	int uniform_zone = -1;                     // ≥ 0 — вся область одной зоной (кисть, тесты)
};

// Δ высот W×H (м). h — высоты участка (уклон, сток, горизонтали).
void micro_relief(const float *h, int W, int H, const MicroParams &p, float *out);

} // namespace terra
