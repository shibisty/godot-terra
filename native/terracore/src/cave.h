// terracore: карст и пещеры (claude/landforms_plan.md, п. 8).
//
// karst_surface — поверхностный карст на карте высот: воронки (долины) — чаши r_min..r_max (степенное
// распределение: мелких много), охотнее на ровном (вес exp(−уклон/0.15)) и по карте растворимости (weight);
// увалы — сросшиеся гроздья воронок (uvala — доля); полье — плоскодонная котловина с крутыми бортами, вытянутая
// по трещинам (polje_r > 0, в точке polje_x/z). Воронки — понижение относительно поверхности (max профилей, без
// переуглубления на стыках). Список воронок (x, z, r, глубина) — входы воды (поноры) для пещер.
//
// cave_network — пещера по графу трещин (Palmer: пещеры наследуют трещины и напластование):
//   узлы — две системы трещин в плане (направления joint_dir и joint_dir + joint_angle, шаг js, сдвиг ±30 %) на
//   плоскостях напластования (шаг bed, наклон dip по dip_dir); узел — только в растворимой толще: ниже поверхности
//   на roof и не глубже уровня воды base − bed (немного фреатических петель);
//   рёбра — вдоль трещин по плоскости напластования и по вертикали (шахты по пересечениям трещин); цена ребра —
//   длина × раскрытие (логнормально, σ = 0.6) × направление течения: выше уровня воды (вадозная зона) вниз дёшево,
//   вверх почти запрещено; ниже (фреатическая) — по горизонтали дешевле, чем вверх-вниз;
//   выход (источник) — самая низкая точка поверхности у края участка (или spring_x/z), уровень воды — там;
//   Дейкстра от источника → дерево кратчайших путей; от каждого входа (понора) вниз по дереву — поток.
//   branch — ветвистая пещера: ходы — рёбра с потоком, радиус r_min..r_max ∝ √(поток / макс); вадозные ходы —
//   каньоны (замочная скважина: под трубой — узкая щель), фреатические — трубы; залы — на развилках с большим
//   потоком (chambers — доля); входы — шахты от понора к поверхности; выход — к склону у источника.
//   maze — лабиринт (рассеянное питание сквозь покровный пласт): все рёбра на 1–2 плоскостях у уровня воды,
//   каждое — с вероятностью maze_keep, в круге maze_r у центра участка; ходы узкие, сетка по трещинам.
//   Ходы чуть извилисты (каждое ребро — 3 отрезка со смещением вбок meander·длина).
//   Ярусы (levels, level_drop): долина врезалась, источник опускался — у каждого яруса свой уровень воды (старший —
//   выше на level_drop за ярус), свой выход в борт долины, ходы шире (дольше росли); общие рёбра — от старшего.
//   Ярус 0 — действующий (по нему течёт ручей), выше — сухие.
//
// lava_tube — лавовая трубка: путь по линии падения (сглаженный рельеф, инерция, извилистость) от (x, z) на length м;
// трубка на глубине roof под поверхностью, сечение — овал (две трубы рядом, шире, чем выше); окна в своде
// (провалы, skylights на км) — вскрывают кровлю до поверхности.
//
// Всё — в мировых м (x, z; y — высота). Отрезки: a, b, r, kind (0 — фреатическая труба, 1 — вадозный каньон,
// 2 — шахта / вход, 3 — выход к источнику, 4 — лавовая трубка), сферы: c, r, kind (0 — зал, 1 — окно в своде).
#pragma once
#include <cstdint>
#include <string>
#include <vector>

namespace terra {

struct KarstParams {
	double cell = 4.0;
	double origin_x = 0.0, origin_z = 0.0;
	float density = 30.0f;      // воронок на км²
	float r_min = 6.0f, r_max = 40.0f;
	float depth_k = 0.35f;      // глубина / радиус
	float uvala = 0.25f;        // доля воронок, сросшихся в увалы
	float polje_r = 0.0f;       // м, 0 — нет
	float polje_x = 0.0f, polje_z = 0.0f;
	float polje_depth = 40.0f;
	float polje_dir = 0.0f;     // °, вытянутость по трещинам
	uint32_t seed = 1;
	const float *weight = nullptr;   // W×H 0..1 — растворимая порода (nullptr — везде)
};

struct Doline {
	float x, z, r, depth;
};

void karst_surface(const float *h, int W, int H, const KarstParams &p, float *out, std::vector<Doline> &dolines);

struct CaveSeg {
	float a[3], b[3];
	float r;
	int kind;
};
struct CaveSphere {
	float c[3];
	float r;
	int kind;
};
struct CaveResult {
	std::vector<CaveSeg> segs;
	std::vector<CaveSphere> spheres;
	float base = 0.0f;           // уровень воды
	float spring[3] = { 0, 0, 0 };
	float length = 0.0f;         // м ходов
	int inlets = 0;
	std::vector<uint8_t> seg_level;   // ярус отрезка (0 — действующий, выше — старые)
	std::vector<float> bases;         // уровень воды ярусов (от старшего к действующему)
	std::vector<float> springs;       // устья ярусов x, y, z …
};

struct CaveParams {
	double cell = 4.0;
	double origin_x = 0.0, origin_z = 0.0;
	std::string type = "branch";   // branch | maze
	float js = 25.0f;              // м, шаг трещин
	float joint_dir = 30.0f, joint_angle = 80.0f;
	float bed = 10.0f;             // м, шаг напластования
	float dip = 2.0f, dip_dir = 0.0f;
	float roof = 8.0f;             // м, наименьшая кровля
	float depth = 80.0f;           // м: толща растворимой породы ниже поверхности (нижняя граница узлов)
	float r_min = 0.8f, r_max = 3.5f;
	float chambers = 0.3f;
	float meander = 0.12f;
	float maze_keep = 0.6f;
	float maze_r = 120.0f;         // м: лабиринт — в круге у центра участка
	bool open_inlets = true, open_spring = true;
	bool has_spring = false;
	float spring_x = 0.0f, spring_z = 0.0f;
	std::vector<float> inlets;     // x, z, вес …
	int auto_inlets = 6;           // если inlets пуст
	float margin = 0.08f;          // доля участка у края без узлов
	int levels = 1;                // ярусов (долина врезалась: каждый старый — на level_drop выше)
	float level_drop = 20.0f;      // м
	uint32_t seed = 1;
};

void cave_network(const float *h, int W, int H, const CaveParams &p, CaveResult &out);

struct TubeParams {
	double cell = 4.0;
	double origin_x = 0.0, origin_z = 0.0;
	float x = 0.0f, z = 0.0f;
	float length = 2000.0f;
	float r = 4.0f;
	float roof = 4.0f;
	float skylights = 3.0f;        // на км
	float sinuosity = 0.3f;
	uint32_t seed = 1;
};

void lava_tube(const float *h, int W, int H, const TubeParams &p, CaveResult &out);

} // namespace terra
