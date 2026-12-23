#include "terra_glacier_gd.h"

#include <godot_cpp/core/class_db.hpp>

using namespace godot;

void TerraGlacier::_bind_methods() {
	ClassDB::bind_method(D_METHOD("setup", "heights", "w", "h", "params", "unused"), &TerraGlacier::setup,
			DEFVAL(PackedFloat32Array()));
	ClassDB::bind_method(D_METHOD("run", "iters", "threads"), &TerraGlacier::run, DEFVAL(0));
	ClassDB::bind_method(D_METHOD("steps_done"), &TerraGlacier::steps_done);
	ClassDB::bind_method(D_METHOD("ela"), &TerraGlacier::ela);
	ClassDB::bind_method(D_METHOD("get_heights"), &TerraGlacier::get_heights);
	ClassDB::bind_method(D_METHOD("get_flow"), &TerraGlacier::get_flow);
	ClassDB::bind_static_method("TerraGlacier", D_METHOD("defaults"), &TerraGlacier::defaults);
}

Dictionary TerraGlacier::defaults() {
	terra::GlacierParams p;
	Dictionary d;
	d["ela_frac"] = p.ela_frac;
	d["beta"] = p.beta;
	d["acc_max"] = p.acc_max;
	d["abl_max"] = p.abl_max;
	d["depth"] = p.depth;
	d["cirque"] = p.cirque;
	d["moraine"] = p.moraine;
	d["iters"] = p.iters;
	d["keep_ice"] = p.keep_ice;
	return d;
}

bool TerraGlacier::setup(const PackedFloat32Array &heights, int w, int h, const Dictionary &d, const PackedFloat32Array &) {
	ERR_FAIL_COND_V(w < 8 || h < 8 || heights.size() != (int64_t)w * h, false);
	terra::GlacierParams p;
	auto f = [&](const char *key, float &v) {
		if (d.has(key)) {
			v = (float)(double)d[key];
		}
	};
	p.cell = d.get("cell", p.cell);
	if (d.has("ela") && d["ela"].get_type() != Variant::NIL) {
		p.ela = (float)(double)d["ela"];
		p.auto_ela = false;
	}
	f("ela_frac", p.ela_frac);
	f("beta", p.beta);
	f("acc_max", p.acc_max);
	f("abl_max", p.abl_max);
	f("tau", p.tau);
	f("h_max", p.h_max);
	f("depth", p.depth);
	f("cirque", p.cirque);
	f("moraine", p.moraine);
	f("sea_level", p.sea_level);
	p.iters = (int)d.get("iters", p.iters);
	p.keep_ice = (bool)d.get("keep_ice", false);
	W = w;
	H = h;
	sim.setup(heights.ptr(), w, h, p);
	return true;
}

void TerraGlacier::run(int iters, int threads) {
	(void)threads;
	sim.run(iters);
}

int TerraGlacier::steps_done() const {
	return sim.done();
}

double TerraGlacier::ela() const {
	return sim.ela();
}

PackedFloat32Array TerraGlacier::get_heights() const {
	PackedFloat32Array out;
	out.resize((int64_t)W * H);
	if (W > 0) {
		sim.heights(out.ptrw());
	}
	return out;
}

PackedFloat32Array TerraGlacier::get_flow() const {
	PackedFloat32Array out;
	out.resize((int64_t)W * H);
	if (W > 0) {
		sim.ice(out.ptrw());
	}
	return out;
}
