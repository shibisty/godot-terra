#include "terra_erosion_gd.h"

#include <godot_cpp/core/class_db.hpp>

using namespace godot;

void TerraErosion::_bind_methods() {
	ClassDB::bind_method(D_METHOD("setup", "heights", "w", "h", "params"), &TerraErosion::setup);
	ClassDB::bind_method(D_METHOD("run", "iters", "threads"), &TerraErosion::run, DEFVAL(0));
	ClassDB::bind_method(D_METHOD("steps_done"), &TerraErosion::steps_done);
	ClassDB::bind_method(D_METHOD("get_heights"), &TerraErosion::get_heights);
	ClassDB::bind_method(D_METHOD("get_water"), &TerraErosion::get_water);
	ClassDB::bind_method(D_METHOD("get_flow"), &TerraErosion::get_flow);
	ClassDB::bind_static_method("TerraErosion", D_METHOD("defaults"), &TerraErosion::defaults);
}

Dictionary TerraErosion::defaults() {
	terra::ErosionParams p;
	Dictionary d;
	d["cell"] = p.cell;
	d["dt"] = p.dt;
	d["rain"] = p.rain;
	d["rain_noise"] = p.rain_noise;
	d["evaporation"] = p.evaporation;
	d["capacity"] = p.capacity;
	d["dissolve"] = p.dissolve;
	d["deposit"] = p.deposit;
	d["min_tilt"] = p.min_tilt;
	d["max_depth"] = p.max_depth;
	d["max_erode"] = p.max_erode;
	d["talus_deg"] = p.talus_deg;
	d["thermal_rate"] = p.thermal_rate;
	d["thermal_every"] = p.thermal_every;
	d["sea_level"] = p.sea_level;
	d["seed"] = (int64_t)p.seed;
	return d;
}

bool TerraErosion::setup(const PackedFloat32Array &heights, int w, int h, const Dictionary &d) {
	ERR_FAIL_COND_V(w < 3 || h < 3 || heights.size() != (int64_t)w * h, false);
	terra::ErosionParams p;
	auto f = [&](const char *k, float &v) {
		if (d.has(k)) {
			v = (float)(double)d[k];
		}
	};
	if (d.has("cell")) {
		p.cell = (double)d["cell"];
	}
	f("dt", p.dt);
	f("rain", p.rain);
	f("rain_noise", p.rain_noise);
	f("evaporation", p.evaporation);
	f("capacity", p.capacity);
	f("dissolve", p.dissolve);
	f("deposit", p.deposit);
	f("min_tilt", p.min_tilt);
	f("max_depth", p.max_depth);
	f("max_erode", p.max_erode);
	f("talus_deg", p.talus_deg);
	f("thermal_rate", p.thermal_rate);
	f("sea_level", p.sea_level);
	if (d.has("thermal_every")) {
		p.thermal_every = (int)d["thermal_every"];
	}
	if (d.has("seed")) {
		p.seed = (uint32_t)(int64_t)d["seed"];
	}
	W = w;
	H = h;
	sim.setup(heights.ptr(), w, h, p);
	return true;
}

void TerraErosion::run(int iters, int threads) {
	sim.run(iters, threads);
}

int TerraErosion::steps_done() const {
	return sim.steps_done();
}

PackedFloat32Array TerraErosion::get_heights() const {
	PackedFloat32Array out;
	out.resize((int64_t)W * H);
	if (W > 0) {
		sim.heights(out.ptrw());
	}
	return out;
}

PackedFloat32Array TerraErosion::get_water() const {
	PackedFloat32Array out;
	out.resize((int64_t)W * H);
	if (W > 0) {
		sim.water(out.ptrw());
	}
	return out;
}

PackedFloat32Array TerraErosion::get_flow() const {
	PackedFloat32Array out;
	out.resize((int64_t)W * H);
	if (W > 0) {
		sim.flow(out.ptrw());
	}
	return out;
}
