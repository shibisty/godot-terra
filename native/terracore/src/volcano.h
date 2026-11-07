// terracore: вулканы (claude/landforms_plan.md, п. 7).
//
// Вулкан прибавляется к рельефу участка в точке (cx, cz) (мир, м). r — расстояние / радиус основания R:
//   strato — стратовулкан: H·(1 − r)^k, k = concavity (1.8; Фудзи ≈ 2.6 — вогнутые склоны, круче к вершине);
//   shield — щитовой: H·(1 − r)^1.3·(1 + 1.3r) (выпуклая вершина, пологое подножие, склоны ≤ ~12°);
//   cinder — шлаковый конус: прямой склон (H — от радиуса и 32°, если height = 0), кратер обязателен;
//   caldera — стратовулкан с провалом: кальдера радиуса caldera_r, глубиной caldera_d, стенки крутые, дно ровное.
// Кратер (crater_r, crater_d): чаша и вал по краю. Прорыв (breach 0..1, breach_dir°): амфитеатр от кратера срезан к
// вершине — подкова (как Сент-Хеленс, Сомма). Барранкосы (gullies 0..1): узкие радиальные V-борозды (гребни шума
// по углу, 24 / 70 / 160 на круг — мельче к подножию). Побочные конусы (cones, cone_h): шлаковые конусы с кратерами на склонах.
// Лава (flows, lava_volume м³, yield м — предел текучести: толщина, ниже которой лава стоит на склоне; базальт
// 1–3 м, андезит 8–20 м; на уклоне ~8.5°, на крутом — тоньше, на ровном — до 4×): клеточный автомат — из жерла (край кратера, по прорыву) за шаг подаётся порция,
// лава растекается к ниже стоящим соседям ∝ разнице поверхности, пока толщина больше предела (MAGFLOW-подобно);
// застывший поток — валы по краям (levee). Детерминировано по seed.
#pragma once
#include <cstdint>
#include <string>

namespace terra {

struct VolcanoParams {
	double cell = 16.0;
	double origin_x = 0.0, origin_z = 0.0;
	double cx = 0.0, cz = 0.0;     // центр (мир)
	std::string type = "strato";
	float height = 1500.0f;        // м
	float radius = 6000.0f;        // м: основание
	float crater_r = 300.0f, crater_d = 150.0f;
	float caldera_r = 0.0f, caldera_d = 0.0f;
	float breach = 0.0f, breach_dir = 0.0f;
	float gullies = 0.5f;
	float concavity = 1.8f;        // показатель профиля стратовулкана H·(1 − r)^k: больше — вогнутее (Фудзи ≈ 2.6)
	int cones = 0;
	float cone_h = 80.0f;
	int flows = 0;
	float lava_volume = 2.0e7f;    // м³ на поток
	float lava_yield = 3.0f;       // м
	uint32_t seed = 1;
};

// Новые высоты W×H (лава — ещё и в lava, если не nullptr: толщина застывшей лавы, м).
void volcano_apply(const float *h, int W, int H, const VolcanoParams &p, float *out, float *lava = nullptr);

} // namespace terra
