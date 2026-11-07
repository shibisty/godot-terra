// TerraUplift — обёртка GDExtension над terra::Uplift (горы по стоку, stream power): состояние живёт между run(),
// GDScript считает порциями в рабочем потоке (прогресс, отмена) — как TerraErosion.
#pragma once

#include "uplift.h"

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>

namespace godot {

class TerraUplift : public RefCounted {
	GDCLASS(TerraUplift, RefCounted);

protected:
	static void _bind_methods();

public:
	// params: cell, origin_x, origin_z, iters, maturity, m, smooth, talus_deg, gamma, fold, height_k, sea_level,
	// spectral (словарь spec_* + seed — складки в поднятии), strata ({layers: [[толщина, твёрдость, откос°], …],
	// dip, dip_dir, warp, warp_scale, jitter, thick_k, offset}); k_map — множитель K (пусто — 1)
	bool setup(const PackedFloat32Array &heights, int w, int h, const Dictionary &params,
			const PackedFloat32Array &k_map);
	void run(int iters, int threads);
	int steps_done() const;
	double settle_time() const;
	PackedFloat32Array get_heights() const;
	PackedFloat32Array get_flow() const;
	PackedFloat32Array get_layers() const;
	static Dictionary defaults();

private:
	terra::Uplift sim;
	int W = 0, H = 0;
};

} // namespace godot
