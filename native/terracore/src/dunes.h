// terracore: дюны (claude/landforms_plan.md, п. 4) — клеточный автомат Вернера (Werner 1995, «Eolian dunes:
// computer simulations and attractor interpretation»).
//
// Песок — плиты высотой slab м поверх коренного рельефа (не размывается). Шаг: случайная клетка с песком (не в
// ветровой тени) теряет плиту; плита летит по ветру прыжками длиной jump клеток и оседает с вероятностью p_sand
// (на песке) или p_bare (на голом), в тени — всегда. После каждого снятия и осаждения — осыпание: круче угла
// естественного откоса (repose°) плита скатывается к самому низкому соседу. Тень — клетки, у которых выше по
// ветру на расстоянии d есть рельеф выше на tan(shadow°)·d (подветренный склон за гребнем); считается за проход по
// линиям ветра (направление тени — ближайшее из 8, перенос — точно по ветру). Края — по кругу
// (песок не теряется; на стыке с миром — плавный край участка).
// Ветер — режимы {направление°, доля}: один — барханы (мало песка) и поперечные гряды (много); два под углом —
// продольные (сейфы); звёздчатые — отдельно (star): пирамиды с извилистыми лучами-гребнями (у автомата при
// ветре со всех сторон выходят гряды). Режимы сменяются по свипам (свип — W·H попыток), полный круг — cycle.
// Итог сглажен (плиты → гладкая поверхность: «с высоты гладко»).
#pragma once
#include <cstdint>
#include <vector>

namespace terra {

struct DuneWind {
	float dir_deg = 0.0f;        // куда дует (от +x к +z)
	float share = 1.0f;
};

struct DuneParams {
	double cell = 4.0;           // м
	float sand = 6.0f;           // м: средняя толщина песка в начале
	float sand_noise = 0.5f;     // 0..1: неровность начального слоя
	float slab = 0.0f;           // м: высота плиты (0 — cell·0.25)
	float jump = 5.0f;           // клеток: длина прыжка
	float p_sand = 0.6f, p_bare = 0.4f;
	float repose = 34.0f, shadow = 15.0f;
	int sweeps = 300;
	int cycle = 20;              // свипов на полный круг режимов ветра
	bool star = false;           // звёздчатые: пирамиды с 3–5 лучами (автомат при ветре со всех сторон даёт гряды —
	                             // звёздчатые там растут тысячелетиями), шаг star_spacing м, высота ∝ песку
	float star_spacing = 700.0f;
	uint32_t seed = 1;
	std::vector<DuneWind> winds;
	const float *sand_map = nullptr;   // множитель начального песка по клеткам (зоны, маска), может быть nullptr
};

class Dunes {
public:
	void setup(const float *bedrock, int W, int H, const DuneParams &p);
	void run(int sweeps);
	int done() const { return sweeps_done; }
	void heights(float *out) const;    // м: коренной + песок (сглажено)
	void sand(float *out) const;       // м: толщина песка

private:
	int W = 0, H = 0, sweeps_done = 0;
	DuneParams p;
	std::vector<float> bed;
	std::vector<int32_t> s;            // плиты
	std::vector<uint8_t> shade;
	float slab = 1.0f, tan_rep = 0.67f, tan_sh = 0.27f;
	uint64_t rng = 1;
	uint32_t next();
	float rnd();
	float hgt(int q) const { return bed[q] + s[q] * slab; }
	void compute_shadow(float wx, float wz);
	void avalanche_from(int q);        // q стала выше — осыпать с неё вниз
	void avalanche_into(int q);        // q стала ниже — осыпать соседей на неё
	void stars();
};

} // namespace terra
