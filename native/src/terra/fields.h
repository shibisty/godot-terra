// terracore: поля признаков рельефа (TS5) — по области высот W×H (шаг L, NaN — нет данных).
// Локальные (по окну 3×3): уклон (Horn), экспозиция, кривизны (Zevenbergen–Thorne: лапласиан, профильная,
// плановая), инсоляция и температура. Нелокальные (по всей области): заполнение впадин Priority-Flood
// (Barnes et al. 2014, с ε для стока) → глубина низины; сток MFD (Freeman 1991, p = 1.1) по заполненному рельефу →
// удельная площадь водосбора a; TWI = ln(a / tan β) (Beven & Kirkby 1979); расстояние до воды (точное евклидово
// преобразование Felzenszwalb–Huttenlocher) — вода: ниже уровня моря или низина глубже порога.
// Края области сток извне не получают — поэтому область берётся с запасом (TerraFields: блок тайлов + поля).
#pragma once
#include <cstdint>
#include <vector>

namespace terra {

enum Field {
	F_SLOPE = 0,       // градусы
	F_ASPECT,          // градусы от севера (−z) по часовой; ровно — −1
	F_CURV,            // лапласиан ∇²h, 1/м (> 0 — вогнуто: лощина, < 0 — выпукло: гребень)
	F_CURV_PROFILE,    // профильная кривизна (вдоль уклона), 1/м
	F_CURV_PLAN,       // плановая кривизна (поперёк уклона), 1/м
	F_FLOW,            // удельная площадь водосбора a, м²/м
	F_TWI,             // ln(a / tan β)
	F_DEPRESSION,      // глубина низины (заполненная − исходная), м
	F_DIST_WATER,      // расстояние до воды по горизонтали, м
	F_INSOLATION,      // 0..1, среднее по 5 положениям солнца в равноденствие на широте
	F_TEMPERATURE,     // °C: T0 − lapse·h + солнце
	F_FILLED,          // уровень воды во впадине (h + глубина), м; вне впадин — NaN. Пол для уровня мельче
	F_COUNT
};

struct FieldParams {
	double spacing = 1.0;
	double latitude = 50.0;      // градусы (северная +)
	double water_level = 0.0;    // уровень моря, м
	double lake_depth = 0.3;     // низина глубже — вода (для расстояния до воды)
	double t0 = 12.0;            // °C на уровне моря
	double lapse = 0.0065;       // °C/м
	double sun_temp = 4.0;       // °C: юг против севера (инсоляция 1 против 0)
	double flow_exp = 1.1;       // показатель MFD
	double fill_eps = 1e-4;      // ε Priority-Flood, м
};

// h — W×H (строка за строкой, z вниз = юг). out — F_COUNT массивов по W×H (вне данных — NaN).
// floor (может быть nullptr) — W×H «пол» заполнения с грубого уровня: впадины, которые на грубом уровне видны
// целиком (область там в 16 раз больше), не обрезаются краем этой области.
void compute_fields(const float *h, int W, int H, const FieldParams &p, std::vector<std::vector<float>> &out,
		const float *floor = nullptr);

} // namespace terra
