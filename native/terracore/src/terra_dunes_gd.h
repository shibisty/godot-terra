// TerraDunes — обёртка GDExtension над terra::Dunes (дюны, автомат Вернера): состояние живёт между run(),
// GDScript считает порциями свипов в рабочем потоке (прогресс, отмена) — как TerraErosion / TerraUplift.
#pragma once

#include "dunes.h"

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>

namespace godot {

class TerraDunes : public RefCounted {
	GDCLASS(TerraDunes, RefCounted);

protected:
	static void _bind_methods();

public:
	// params: cell, sand, sand_noise, slab, jump, p_sand, p_bare, repose, shadow, iters (свипы), seed,
	// winds ([[направление°, доля], …]); sand_map — множитель песка по клеткам (пусто — 1)
	bool setup(const PackedFloat32Array &heights, int w, int h, const Dictionary &params,
			const PackedFloat32Array &sand_map);
	void run(int iters, int threads);
	int steps_done() const;
	PackedFloat32Array get_heights() const;
	PackedFloat32Array get_flow() const;     // толщина песка, м
	static Dictionary defaults();

private:
	terra::Dunes sim;
	std::vector<float> smap;
	int W = 0, H = 0;
};

} // namespace godot
