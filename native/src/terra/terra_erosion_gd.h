// TerraErosion — обёртка GDExtension над terra::Erosion (TS4): состояние симуляции живёт между вызовами run(),
// поэтому GDScript может считать порциями (прогресс, отмена) в рабочем потоке.
#pragma once

#include "erosion.h"

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>

namespace godot {

class TerraErosion : public RefCounted {
	GDCLASS(TerraErosion, RefCounted);

protected:
	static void _bind_methods();

public:
	// params: cell, dt, rain, rain_noise, evaporation, capacity, dissolve, deposit, min_tilt, max_depth,
	// max_erode, talus_deg, thermal_rate, thermal_every, sea_level, seed (нет ключа — по умолчанию)
	bool setup(const PackedFloat32Array &heights, int w, int h, const Dictionary &params);
	void run(int iters, int threads);
	int steps_done() const;
	PackedFloat32Array get_heights() const;
	PackedFloat32Array get_water() const;
	PackedFloat32Array get_flow() const;
	static Dictionary defaults();

private:
	terra::Erosion sim;
	int W = 0, H = 0;
};

} // namespace godot
