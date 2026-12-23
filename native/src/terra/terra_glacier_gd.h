// TerraGlacier — обёртка GDExtension над terra::Glacier (ледники по циклам): состояние живёт между run(), GDScript
// считает порциями в рабочем потоке (прогресс, отмена) — как TerraErosion / TerraUplift / TerraDunes.
#pragma once

#include "glacier.h"

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>

namespace godot {

class TerraGlacier : public RefCounted {
	GDCLASS(TerraGlacier, RefCounted);

protected:
	static void _bind_methods();

public:
	// params: cell, ela (м; нет — низ + перепад·ela_frac), beta, acc_max, abl_max, tau, h_max, depth, cirque,
	// moraine, iters (циклы), keep_ice, sea_level
	bool setup(const PackedFloat32Array &heights, int w, int h, const Dictionary &params, const PackedFloat32Array &unused);
	void run(int iters, int threads);
	int steps_done() const;
	double ela() const;
	PackedFloat32Array get_heights() const;
	PackedFloat32Array get_flow() const;     // толщина льда, м
	static Dictionary defaults();

private:
	terra::Glacier sim;
	int W = 0, H = 0;
};

} // namespace godot
