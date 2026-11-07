#include "terra_dunes_gd.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/array.hpp>

using namespace godot;

void TerraDunes::_bind_methods() {
	ClassDB::bind_method(D_METHOD("setup", "heights", "w", "h", "params", "sand_map"), &TerraDunes::setup,
			DEFVAL(PackedFloat32Array()));
	ClassDB::bind_method(D_METHOD("run", "iters", "threads"), &TerraDunes::run, DEFVAL(0));
	ClassDB::bind_method(D_METHOD("steps_done"), &TerraDunes::steps_done);
	ClassDB::bind_method(D_METHOD("get_heights"), &TerraDunes::get_heights);
	ClassDB::bind_method(D_METHOD("get_flow"), &TerraDunes::get_flow);
	ClassDB::bind_static_method("TerraDunes", D_METHOD("defaults"), &TerraDunes::defaults);
}

Dictionary TerraDunes::defaults() {
	terra::DuneParams p;
	Dictionary d;
	d["sand"] = p.sand;
	d["sand_noise"] = p.sand_noise;
	d["jump"] = p.jump;
	d["p_sand"] = p.p_sand;
	d["p_bare"] = p.p_bare;
	d["repose"] = p.repose;
	d["shadow"] = p.shadow;
	d["iters"] = p.sweeps;
	d["cycle"] = p.cycle;
	return d;
}

bool TerraDunes::setup(const PackedFloat32Array &heights, int w, int h, const Dictionary &d,
		const PackedFloat32Array &sand_map) {
	ERR_FAIL_COND_V(w < 8 || h < 8 || heights.size() != (int64_t)w * h, false);
	terra::DuneParams p;
	auto f = [&](const char *key, float &v) {
		if (d.has(key)) {
			v = (float)(double)d[key];
		}
	};
	p.cell = d.get("cell", p.cell);
	f("sand", p.sand);
	f("sand_noise", p.sand_noise);
	f("slab", p.slab);
	f("jump", p.jump);
	f("p_sand", p.p_sand);
	f("p_bare", p.p_bare);
	f("repose", p.repose);
	f("shadow", p.shadow);
	p.sweeps = (int)d.get("iters", p.sweeps);
	p.cycle = (int)d.get("cycle", p.cycle);
	p.star = (bool)d.get("star", false);
	f("star_spacing", p.star_spacing);
	p.seed = (uint32_t)(int64_t)d.get("seed", 1);
	const Array ws = d.get("winds", Array());
	for (int64_t i = 0; i < ws.size(); i++) {
		const Array a = ws[i];
		if (a.size() < 1) {
			continue;
		}
		terra::DuneWind wd;
		wd.dir_deg = (float)(double)a[0];
		wd.share = a.size() > 1 ? (float)(double)a[1] : 1.0f;
		p.winds.push_back(wd);
	}
	if (sand_map.size() == (int64_t)w * h) {
		smap.assign(sand_map.ptr(), sand_map.ptr() + sand_map.size());
		p.sand_map = smap.data();
	}
	W = w;
	H = h;
	sim.setup(heights.ptr(), w, h, p);
	return true;
}

void TerraDunes::run(int iters, int threads) {
	(void)threads;
	sim.run(iters);
}

int TerraDunes::steps_done() const {
	return sim.done();
}

PackedFloat32Array TerraDunes::get_heights() const {
	PackedFloat32Array out;
	out.resize((int64_t)W * H);
	if (W > 0) {
		sim.heights(out.ptrw());
	}
	return out;
}

PackedFloat32Array TerraDunes::get_flow() const {
	PackedFloat32Array out;
	out.resize((int64_t)W * H);
	if (W > 0) {
		sim.sand(out.ptrw());
	}
	return out;
}
