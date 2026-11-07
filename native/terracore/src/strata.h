// terracore: пласты пород (claude/landforms_plan.md, п. 2) — твёрдость и угол откоса породы в точке (x, y, z).
//
// Пачка слоёв {толщина, твёрдость, откос} повторяется по высоте (у каждого повтора толщины слоёв чуть свои —
// jitter); поверхность пластов наклонена (dip — угол падения, dip_dir — куда), изогнута шумом (warp, складки
// масштаба warp_scale). Координата в пачке: s = y + offset + tan(dip)·(x·cos a + z·sin a) + warp·шум(x, z).
// Твёрдость — делитель размываемости K (твёрдые размываются медленнее: карнизы, столовые горы, ступени каньона),
// откос — предел уклона породы (твёрдые держат обрыв, мягкие осыпаются), ползучесть склона ÷ твёрдость.
#pragma once
#include <cstdint>
#include <vector>

namespace terra {

struct StrataLayer {
	float thick = 50.0f;     // м
	float hard = 1.0f;       // ≥ 0.05: K ÷ hard
	float talus_deg = 35.0f;
};

struct Strata {
	std::vector<StrataLayer> layers;
	float dip_deg = 0.0f;
	float dip_dir_deg = 0.0f;
	float warp = 0.0f;           // м: изгиб пластов
	float warp_scale = 3000.0f;  // м
	float jitter = 0.2f;         // 0..1: разброс толщин по повторам
	float thick_k = 1.0f;        // все толщины ×
	float offset = 0.0f;         // м: сдвиг пачки по высоте
	uint32_t seed = 1;
	bool on() const { return !layers.empty(); }
	// слой в точке: индекс (в пачке), твёрдость, откос (°)
	int sample(double x, double z, double y, float &hard, float &talus_deg) const;
};

} // namespace terra
