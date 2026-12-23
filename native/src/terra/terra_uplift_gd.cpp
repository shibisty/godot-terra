#include "terra_uplift_gd.h"
#include "terra_core.h"

#include <godot_cpp/core/class_db.hpp>

using namespace godot;

void TerraUplift::_bind_methods() {
	ClassDB::bind_method(D_METHOD("setup", "heights", "w", "h", "params", "k_map"), &TerraUplift::setup,
			DEFVAL(PackedFloat32Array()));
	ClassDB::bind_method(D_METHOD("run", "iters", "threads"), &TerraUplift::run, DEFVAL(0));
	ClassDB::bind_method(D_METHOD("steps_done"), &TerraUplift::steps_done);
	ClassDB::bind_method(D_METHOD("settle_time"), &TerraUplift::settle_time);
	ClassDB::bind_method(D_METHOD("get_heights"), &TerraUplift::get_heights);
	ClassDB::bind_method(D_METHOD("get_flow"), &TerraUplift::get_flow);
	ClassDB::bind_method(D_METHOD("get_layers"), &TerraUplift::get_layers);
	ClassDB::bind_static_method("TerraUplift", D_METHOD("defaults"), &TerraUplift::defaults);
}

Dictionary TerraUplift::defaults() {
	terra::UpliftParams p;
	Dictionary d;
	d["iters"] = p.iters;
	d["maturity"] = p.maturity;
	d["m"] = p.m;
	d["smooth"] = p.smooth;
	d["talus_deg"] = p.talus_deg;
	d["gamma"] = p.gamma;
	d["fold"] = p.fold;
	d["height_k"] = p.height_k;
	d["uplift"] = p.uplift;
	d["rough"] = p.rough;
	d["wander"] = p.wander;
	return d;
}

bool TerraUplift::setup(const PackedFloat32Array &heights, int w, int h, const Dictionary &d,
		const PackedFloat32Array &k_map) {
	ERR_FAIL_COND_V(w < 3 || h < 3 || heights.size() != (int64_t)w * h, false);
	terra::UpliftParams p;
	auto f = [&](const char *key, float &v) {
		if (d.has(key)) {
			v = (float)(double)d[key];
		}
	};
	p.cell = d.get("cell", p.cell);
	p.origin_x = d.get("origin_x", p.origin_x);
	p.origin_z = d.get("origin_z", p.origin_z);
	p.iters = (int)d.get("iters", p.iters);
	f("maturity", p.maturity);
	f("m", p.m);
	f("smooth", p.smooth);
	f("talus_deg", p.talus_deg);
	f("gamma", p.gamma);
	f("fold", p.fold);
	f("height_k", p.height_k);
	f("uplift", p.uplift);
	f("sea_level", p.sea_level);
	f("rough", p.rough);
	f("wander", p.wander);
	p.seed = (uint32_t)(int64_t)d.get("seed", (int64_t)p.seed);
	if (d.has("spectral") && d["spectral"].get_type() == Variant::DICTIONARY) {
		p.has_spectral = true;
		p.spectral = terra_spectral_params(d["spectral"]);
	}
	if (d.has("strata") && d["strata"].get_type() == Variant::DICTIONARY) {
		const Dictionary sd = d["strata"];
		const Array ls = sd.get("layers", Array());
		for (int64_t i = 0; i < ls.size() && i < 64; i++) {
			const Array l = ls[i];
			if (l.size() < 3) {
				continue;
			}
			terra::StrataLayer L;
			L.thick = (float)(double)l[0];
			L.hard = (float)(double)l[1];
			L.talus_deg = (float)(double)l[2];
			p.strata.layers.push_back(L);
		}
		p.strata.dip_deg = (float)(double)sd.get("dip", 0.0);
		p.strata.dip_dir_deg = (float)(double)sd.get("dip_dir", 0.0);
		p.strata.warp = (float)(double)sd.get("warp", 0.0);
		p.strata.warp_scale = (float)(double)sd.get("warp_scale", 3000.0);
		p.strata.jitter = (float)(double)sd.get("jitter", 0.2);
		p.strata.thick_k = (float)(double)sd.get("thick_k", 1.0);
		p.strata.offset = (float)(double)sd.get("offset", 0.0);
		p.strata.seed = p.seed + 101u;
	}
	W = w;
	H = h;
	const bool km = k_map.size() == (int64_t)w * h;
	sim.setup(heights.ptr(), w, h, p, km ? k_map.ptr() : nullptr);
	return true;
}

void TerraUplift::run(int iters, int threads) {
	(void)threads;
	sim.run(iters);
}

int TerraUplift::steps_done() const {
	return sim.steps_done();
}

double TerraUplift::settle_time() const {
	return sim.settle_time();
}

PackedFloat32Array TerraUplift::get_heights() const {
	PackedFloat32Array out;
	out.resize((int64_t)W * H);
	if (W > 0) {
		sim.heights(out.ptrw());
	}
	return out;
}

PackedFloat32Array TerraUplift::get_flow() const {
	PackedFloat32Array out;
	out.resize((int64_t)W * H);
	if (W > 0) {
		sim.area(out.ptrw());
	}
	return out;
}

PackedFloat32Array TerraUplift::get_layers() const {
	PackedFloat32Array out;
	out.resize((int64_t)W * H);
	if (W > 0) {
		sim.layers(out.ptrw());
	}
	return out;
}
