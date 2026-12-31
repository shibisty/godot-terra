#include "terra_core.h"

#include "brush.h"
#include "cdlod.h"
#include "fields.h"
#include <array>
#include "zones.h"
#include "areas.h"
#include "relief_image.h"
#include "surf_phase.h"
#include "erosion.h"
#include <atomic>
#include <climits>
#include <chrono>
#include <thread>
#include "terrain_gen.h"
#include "micro.h"
#include "glacier.h"
#include "fault.h"
#include "volcano.h"
#include "tile_codec.h"
#include "voxel_chunk.h"

#include <godot_cpp/core/class_db.hpp>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>
#include <unordered_map>

using namespace godot;

void TerraCore::_bind_methods() {
	ClassDB::bind_method(D_METHOD("version"), &TerraCore::version);
	ClassDB::bind_method(D_METHOD("encode_heights", "heights", "n", "quantum"), &TerraCore::encode_heights);
	ClassDB::bind_method(D_METHOD("decode_heights", "data", "n", "quantum"), &TerraCore::decode_heights);
	ClassDB::bind_method(D_METHOD("downsample_heights", "children", "n"), &TerraCore::downsample_heights);
	ClassDB::bind_method(D_METHOD("downsample_u32", "children", "n"), &TerraCore::downsample_u32);
	ClassDB::bind_method(D_METHOD("min_max", "heights"), &TerraCore::min_max);
	ClassDB::bind_method(D_METHOD("cdlod_select", "params", "frustum"), &TerraCore::cdlod_select);
	ClassDB::bind_method(D_METHOD("brush_apply", "tiles", "coords", "n", "params", "stamp", "locks"), &TerraCore::brush_apply, DEFVAL(Array()));
	ClassDB::bind_method(D_METHOD("downsample_merge", "children", "n", "parent"), &TerraCore::downsample_merge);
	ClassDB::bind_method(D_METHOD("gpu_tile", "heights", "n", "sentinel"), &TerraCore::gpu_tile);
	ClassDB::bind_method(D_METHOD("compute_fields", "tiles", "coords", "n", "out_coords", "params", "floor_tiles", "floor_coords", "floor_ratio"), &TerraCore::compute_fields);
	ClassDB::bind_method(D_METHOD("gpu_heights", "heights", "sentinel"), &TerraCore::gpu_heights);
	ClassDB::bind_method(D_METHOD("generate_height", "params", "x", "z"), &TerraCore::generate_height);
	ClassDB::bind_method(D_METHOD("downsample_merge_u32", "children", "n", "parent"), &TerraCore::downsample_merge_u32);
	ClassDB::bind_method(D_METHOD("polygon_mask", "poly", "feather", "w", "h", "rgx0", "rgz0", "spacing"), &TerraCore::polygon_mask);
	ClassDB::bind_method(D_METHOD("blur_region", "region", "w", "h", "radius"), &TerraCore::blur_region);
	ClassDB::bind_method(D_METHOD("resample_affine", "src", "sw", "sh", "sx0", "sz0", "ssp", "dw", "dh", "dx0", "dz0", "dsp", "affine", "k", "plane"), &TerraCore::resample_affine);
	ClassDB::bind_method(D_METHOD("area_blend", "h", "src", "value", "mask", "gain", "mode"), &TerraCore::area_blend);
	ClassDB::bind_method(D_METHOD("relief_image", "heights", "n", "params", "layers"), &TerraCore::relief_image);
	ClassDB::bind_method(D_METHOD("surf_phase", "depth", "n", "params"), &TerraCore::surf_phase);
	ClassDB::bind_method(D_METHOD("masked_mean", "h", "mask"), &TerraCore::masked_mean);
	ClassDB::bind_method(D_METHOD("inpaint_laplace", "region", "mask", "w", "h", "iters"), &TerraCore::inpaint_laplace);
	ClassDB::bind_method(D_METHOD("carve_channels", "heights", "w", "h", "params"), &TerraCore::carve_channels);
	ClassDB::bind_method(D_METHOD("ridge_sculpt", "heights", "w", "h", "params"), &TerraCore::ridge_sculpt);
	ClassDB::bind_method(D_METHOD("river_carve", "heights", "w", "h", "params"), &TerraCore::river_carve);
	ClassDB::bind_method(D_METHOD("river_path", "heights", "w", "h", "pts", "params"), &TerraCore::river_path);
	ClassDB::bind_method(D_METHOD("brush_delta", "before", "after", "w", "h", "rgx0", "rgz0", "params", "gain"), &TerraCore::brush_delta);
	ClassDB::bind_method(D_METHOD("region_gather", "tiles", "coords", "n", "rgx0", "rgz0", "w", "h"), &TerraCore::region_gather);
	ClassDB::bind_method(D_METHOD("region_add", "dst", "n", "tgx0", "tgz0", "ratio", "region", "w", "h", "rgx0", "rgz0"), &TerraCore::region_add);
	ClassDB::bind_method(D_METHOD("upsample_add", "anc", "anc_gen", "fine_gen", "n", "shift", "cx", "cz"), &TerraCore::upsample_add);
	ClassDB::bind_method(D_METHOD("sample_grid", "grid", "gn", "cell", "ox", "oz", "edge_blend", "sea_depth", "gx0", "gz0", "n", "spacing"), &TerraCore::sample_grid);
	ClassDB::bind_method(D_METHOD("compute_zones", "jobs", "n", "params"), &TerraCore::compute_zones);
	ClassDB::bind_method(D_METHOD("zones_point", "vals", "x", "z", "params", "hint"), &TerraCore::zones_point, DEFVAL(0x8080));
	ClassDB::bind_method(D_METHOD("paint_apply", "tiles", "coords", "n", "params"), &TerraCore::paint_apply);
	ClassDB::bind_method(D_METHOD("control_paint", "control", "surface", "k"), &TerraCore::control_paint);
	ClassDB::bind_method(D_METHOD("control_float", "control"), &TerraCore::control_float);
	ClassDB::bind_method(D_METHOD("generate_heights", "params", "gx0", "gz0", "n", "spacing"), &TerraCore::generate_heights);
	ClassDB::bind_method(D_METHOD("spectral_field", "params"), &TerraCore::spectral_field);
	ClassDB::bind_method(D_METHOD("micro_relief", "heights", "w", "h", "params"), &TerraCore::micro_relief);
	ClassDB::bind_method(D_METHOD("snow_cover", "heights", "w", "h", "params"), &TerraCore::snow_cover);
	ClassDB::bind_method(D_METHOD("fault_apply", "heights", "w", "h", "params"), &TerraCore::fault_apply);
	ClassDB::bind_method(D_METHOD("volcano_apply", "heights", "w", "h", "params"), &TerraCore::volcano_apply);
	ClassDB::bind_method(D_METHOD("voxel_build", "params"), &TerraCore::voxel_build);
	ClassDB::bind_method(D_METHOD("voxel_merge", "blocks"), &TerraCore::voxel_merge);
	ClassDB::bind_method(D_METHOD("voxel_raycast", "density", "cells", "cell", "from", "dir", "max_t"), &TerraCore::voxel_raycast);
	ClassDB::bind_method(D_METHOD("voxel_columns", "density", "cells", "cell", "origin_y", "prev", "rect_lo", "rect_hi"), &TerraCore::voxel_columns,
			DEFVAL(Dictionary()), DEFVAL(Vector2i()), DEFVAL(Vector2i()));
	ClassDB::bind_method(D_METHOD("voxel_pack", "density", "band", "layer", "order"), &TerraCore::voxel_pack, DEFVAL(0), DEFVAL(1));
	ClassDB::bind_method(D_METHOD("voxel_unpack", "bytes", "band", "layer", "order"), &TerraCore::voxel_unpack, DEFVAL(0), DEFVAL(1));
	ClassDB::bind_method(D_METHOD("voxel_sync", "params"), &TerraCore::voxel_sync);
	ClassDB::bind_method(D_METHOD("voxel_surface_mask", "top", "gap", "sx", "sz", "sub", "first", "tol", "near_cells", "far_cells", "core_lo", "core_hi"),
			&TerraCore::voxel_surface_mask);
	ClassDB::bind_method(D_METHOD("voxel_top_dev", "top", "sx", "sz", "sub", "first", "tol"), &TerraCore::voxel_top_dev);
	ClassDB::bind_method(D_METHOD("voxel_sheet", "density", "cells", "cell", "origin_y", "kind", "ref_y", "max_dist", "apron"), &TerraCore::voxel_sheet);
	ClassDB::bind_method(D_METHOD("voxel_sheet_delta", "sheet", "cells", "apron", "after"), &TerraCore::voxel_sheet_delta);
	ClassDB::bind_method(D_METHOD("voxel_tile_lock", "vol", "sx", "sz", "sub", "first"), &TerraCore::voxel_tile_lock);
	ClassDB::bind_method(D_METHOD("voxel_lock_write", "tile", "n", "tile_g0", "tl", "tn", "g0"), &TerraCore::voxel_lock_write);
	ClassDB::bind_method(D_METHOD("voxel_grow", "density", "cells", "add_lo", "add_hi", "cell", "band"), &TerraCore::voxel_grow);
}

String TerraCore::version() const {
	return String::utf8("terracore 0.70 (вода: поле фазы прибоя)");  // String(const char *) — Latin-1
}

PackedByteArray TerraCore::encode_heights(const PackedFloat32Array &h, int n, double quantum) const {
	PackedByteArray out;
	ERR_FAIL_COND_V(n < 2 || h.size() != (int64_t)n * n || quantum <= 0.0, out);
	const std::vector<uint8_t> v = terra::encode_heights(h.ptr(), n, quantum);
	out.resize((int64_t)v.size());
	std::memcpy(out.ptrw(), v.data(), v.size());
	return out;
}

PackedFloat32Array TerraCore::decode_heights(const PackedByteArray &data, int n, double quantum) const {
	PackedFloat32Array out;
	ERR_FAIL_COND_V(n < 2 || quantum <= 0.0, out);
	out.resize((int64_t)n * n);
	if (!terra::decode_heights(data.ptr(), (size_t)data.size(), n, quantum, out.ptrw())) {
		out.clear();
	}
	return out;
}

PackedFloat32Array TerraCore::downsample_heights(const Array &children, int n) const {
	PackedFloat32Array out;
	ERR_FAIL_COND_V(children.size() != 4 || n < 3 || (n - 1) % 2 != 0, out);
	PackedFloat32Array c[4];
	const float *p[4];
	for (int i = 0; i < 4; i++) {
		c[i] = children[i];
		p[i] = c[i].size() == (int64_t)n * n ? c[i].ptr() : nullptr;
	}
	out.resize((int64_t)n * n);
	terra::downsample_heights(p, n, out.ptrw());
	return out;
}

PackedInt32Array TerraCore::downsample_u32(const Array &children, int n) const {
	PackedInt32Array out;
	ERR_FAIL_COND_V(children.size() != 4 || n < 3 || (n - 1) % 2 != 0, out);
	PackedInt32Array c[4];
	const uint32_t *p[4];
	for (int i = 0; i < 4; i++) {
		c[i] = children[i];
		p[i] = c[i].size() == (int64_t)n * n ? reinterpret_cast<const uint32_t *>(c[i].ptr()) : nullptr;
	}
	out.resize((int64_t)n * n);
	terra::downsample_u32(p, n, reinterpret_cast<uint32_t *>(out.ptrw()));
	return out;
}

Vector3 TerraCore::min_max(const PackedFloat32Array &h) const {
	float mn, mx;
	const bool any = terra::min_max(h.ptr(), (size_t)h.size(), mn, mx);
	return Vector3(mn, mx, any ? 1.0f : 0.0f);
}

// ключи spec_* (как у генератора): зерно — spec_seed, иначе seed
terra::SpectralParams godot::terra_spectral_params(const Dictionary &d) {
	terra::SpectralParams p;
	p.seed = (int)d.get("spec_seed", d.get("seed", p.seed));
	p.n = (int)d.get("spec_n", p.n);
	p.period = d.get("spec_period", p.period);
	p.wavelength = d.get("spec_wavelength", p.wavelength);
	// spec_dir — направление хребтов (от +x к +z, °); волны бегут поперёк
	p.dir = ((double)d.get("spec_dir", 0.0) + 90.0) * 3.14159265358979323846 / 180.0;
	p.spread = d.get("spec_spread", p.spread);
	p.cross = d.get("spec_cross", p.cross);
	p.peak = d.get("spec_peak", p.peak);
	p.tail = d.get("spec_tail", p.tail);
	p.split = d.get("spec_split", p.split);
	p.fbm = d.get("spec_fbm", p.fbm);
	p.chop = d.get("spec_chop", p.chop);
	p.time = d.get("spec_time", p.time);
	p.invert = (bool)d.get("spec_invert", false);
	return p;
}

Dictionary TerraCore::spectral_field(const Dictionary &params) const {
	// спектральное поле (кэш общий с генератором): heights n×n 0..1, n, period, mean, lambda, ms (построение)
	Dictionary out;
	auto f = terra::spectral_cached(terra_spectral_params(params));
	PackedFloat32Array h;
	h.resize((int64_t)f->h.size());
	std::memcpy(h.ptrw(), f->h.data(), f->h.size() * sizeof(float));
	out["heights"] = h;
	out["n"] = f->n;
	out["period"] = f->period;
	out["mean"] = f->mean;
	out["lambda"] = f->lambda;
	out["ms"] = f->ms;
	return out;
}

PackedFloat32Array TerraCore::micro_relief(const PackedFloat32Array &heights, int w, int h, const Dictionary &d) const {
	// микрорельеф зон (micro.h): params — cell, origin_x, origin_z, seed, strength, zones (по индексу зоны — массив
	// генераторов {op, density, r: [r0, r1], h: [h0, h1], scale, slope: [s0, s1], step, k, a0, width, amount}),
	// zone_info (float, как info compute_zones), zw, zh, zratio, zoff_x, zoff_z, uniform_zone. Выход — Δ высот.
	PackedFloat32Array out;
	ERR_FAIL_COND_V(w < 2 || h < 2 || heights.size() != (int64_t)w * h, out);
	terra::MicroParams p;
	p.cell = d.get("cell", 1.0);
	p.origin_x = d.get("origin_x", 0.0);
	p.origin_z = d.get("origin_z", 0.0);
	p.seed = (uint32_t)(int64_t)d.get("seed", 1);
	p.strength = (float)(double)d.get("strength", 1.0);
	p.uniform_zone = (int)d.get("uniform_zone", -1);
	const Array zs = d.get("zones", Array());
	for (int64_t z = 0; z < zs.size(); z++) {
		std::vector<terra::MicroOp> ops;
		const Array arr = zs[z];
		for (int64_t k = 0; k < arr.size(); k++) {
			const Dictionary od = arr[k];
			terra::MicroOp o;
			o.op = String(od.get("op", "")).utf8().get_data();
			o.density = (float)(double)od.get("density", o.density);
			if (od.has("r")) {
				const Array r = od["r"];
				o.r0 = (float)(double)r[0];
				o.r1 = (float)(double)r[r.size() > 1 ? 1 : 0];
			}
			if (od.has("h")) {
				const Array r = od["h"];
				o.h0 = (float)(double)r[0];
				o.h1 = (float)(double)r[r.size() > 1 ? 1 : 0];
			}
			if (od.has("slope")) {
				const Array r = od["slope"];
				o.s0 = (float)(double)r[0];
				o.s1 = (float)(double)r[r.size() > 1 ? 1 : 0];
			}
			o.scale = (float)(double)od.get("scale", o.scale);
			o.step = (float)(double)od.get("step", o.step);
			o.k = (float)(double)od.get("k", o.k);
			o.a0 = (float)(double)od.get("a0", o.a0);
			o.width = (float)(double)od.get("width", o.width);
			o.amount = (float)(double)od.get("amount", o.amount);
			ops.push_back(o);
		}
		p.zones.push_back(ops);
	}
	const PackedFloat32Array zi = d.get("zone_info", PackedFloat32Array());
	p.zw = (int)d.get("zw", 0);
	p.zh = (int)d.get("zh", 0);
	if (zi.size() == (int64_t)p.zw * p.zh && p.zw > 0) {
		p.zone_info = zi.ptr();
	}
	p.zratio = (float)(double)d.get("zratio", 1.0);
	p.zoff_x = (float)(double)d.get("zoff_x", 0.0);
	p.zoff_z = (float)(double)d.get("zoff_z", 0.0);
	out.resize((int64_t)w * h);
	terra::micro_relief(heights.ptr(), w, h, p, out.ptrw());
	return out;
}

PackedFloat32Array TerraCore::snow_cover(const PackedFloat32Array &heights, int w, int h, const Dictionary &d) const {
	// снег (glacier.h): cell, snowline, grad, max_depth, shed, concave, wind_dir, drift, drift_dist, cornice,
	// edge_noise, seed → толщина снега W×H, м
	PackedFloat32Array out;
	ERR_FAIL_COND_V(w < 3 || h < 3 || heights.size() != (int64_t)w * h, out);
	terra::SnowParams p;
	auto f = [&](const char *key, float &v) {
		if (d.has(key)) {
			v = (float)(double)d[key];
		}
	};
	p.cell = d.get("cell", p.cell);
	f("snowline", p.snowline);
	f("grad", p.grad);
	f("max_depth", p.max_depth);
	f("shed", p.shed);
	f("concave", p.concave);
	f("wind_dir", p.wind_dir);
	f("drift", p.drift);
	f("drift_dist", p.drift_dist);
	f("cornice", p.cornice);
	f("edge_noise", p.edge_noise);
	p.seed = (uint32_t)(int64_t)d.get("seed", 1);
	out.resize((int64_t)w * h);
	terra::snow_cover(heights.ptr(), w, h, p, out.ptrw());
	return out;
}

PackedFloat32Array TerraCore::fault_apply(const PackedFloat32Array &heights, int w, int h, const Dictionary &d) const {
	// разлом (fault.h): cell, origin_x, origin_z, line (PackedVector2Array, мир м), type (normal, reverse, strike,
	// graben, horst, rift), throw, offset, width, scarp, block, shoulder, trench, trench_w, taper, side → высоты
	PackedFloat32Array out;
	ERR_FAIL_COND_V(w < 2 || h < 2 || heights.size() != (int64_t)w * h, out);
	terra::FaultParams p;
	auto f = [&](const char *key, float &v) {
		if (d.has(key)) {
			v = (float)(double)d[key];
		}
	};
	p.cell = d.get("cell", p.cell);
	p.origin_x = d.get("origin_x", 0.0);
	p.origin_z = d.get("origin_z", 0.0);
	const PackedVector2Array ln = d.get("line", PackedVector2Array());
	for (int64_t i = 0; i < ln.size(); i++) {
		p.line.push_back(ln[i].x);
		p.line.push_back(ln[i].y);
	}
	p.type = String(d.get("type", "normal")).utf8().get_data();
	f("throw", p.throw_m);
	f("offset", p.offset);
	f("width", p.width);
	f("scarp", p.scarp);
	f("block", p.block);
	f("shoulder", p.shoulder);
	f("trench", p.trench);
	f("trench_w", p.trench_w);
	p.taper = (bool)d.get("taper", true);
	p.side = (int)d.get("side", 1);
	out.resize((int64_t)w * h);
	terra::fault_apply(heights.ptr(), w, h, p, out.ptrw());
	return out;
}

PackedFloat32Array TerraCore::volcano_apply(const PackedFloat32Array &heights, int w, int h, const Dictionary &d) const {
	// вулкан (volcano.h): cell, origin_x, origin_z, cx, cz, type (strato, shield, cinder, caldera), height, radius,
	// crater_r, crater_d, caldera_r, caldera_d, breach, breach_dir, gullies, cones, cone_h, flows, lava_volume,
	// lava_yield, seed → высоты (lava_only = true → толщина застывшей лавы)
	PackedFloat32Array out;
	ERR_FAIL_COND_V(w < 2 || h < 2 || heights.size() != (int64_t)w * h, out);
	terra::VolcanoParams p;
	auto f = [&](const char *key, float &v) {
		if (d.has(key)) {
			v = (float)(double)d[key];
		}
	};
	p.cell = d.get("cell", p.cell);
	p.origin_x = d.get("origin_x", 0.0);
	p.origin_z = d.get("origin_z", 0.0);
	p.cx = d.get("cx", 0.0);
	p.cz = d.get("cz", 0.0);
	p.type = String(d.get("type", "strato")).utf8().get_data();
	f("height", p.height);
	f("radius", p.radius);
	f("crater_r", p.crater_r);
	f("crater_d", p.crater_d);
	f("caldera_r", p.caldera_r);
	f("caldera_d", p.caldera_d);
	f("breach", p.breach);
	f("breach_dir", p.breach_dir);
	f("gullies", p.gullies);
	f("concavity", p.concavity);
	f("cone_h", p.cone_h);
	f("lava_volume", p.lava_volume);
	f("lava_yield", p.lava_yield);
	p.cones = (int)d.get("cones", 0);
	p.flows = (int)d.get("flows", 0);
	p.seed = (uint32_t)(int64_t)d.get("seed", 1);
	out.resize((int64_t)w * h);
	if ((bool)d.get("lava_only", false)) {
		std::vector<float> tmp((size_t)w * h);
		terra::volcano_apply(heights.ptr(), w, h, p, tmp.data(), out.ptrw());
	} else {
		terra::volcano_apply(heights.ptr(), w, h, p, out.ptrw());
	}
	return out;
}










static terra::GenParams gen_params(const Dictionary &params) {
	terra::GenParams p;
	p.seed = (int)params.get("seed", p.seed);
	p.base = params.get("base", p.base);
	p.continent_amp = params.get("continent_amp", p.continent_amp);
	p.continent_freq = params.get("continent_freq", p.continent_freq);
	p.mountain_amp = params.get("mountain_amp", p.mountain_amp);
	p.mountain_freq = params.get("mountain_freq", p.mountain_freq);
	p.hills_amp = params.get("hills_amp", p.hills_amp);
	p.hills_freq = params.get("hills_freq", p.hills_freq);
	p.detail_amp = params.get("detail_amp", p.detail_amp);
	p.detail_freq = params.get("detail_freq", p.detail_freq);
	p.spec_amp = params.get("spec_amp", 0.0);
	p.spec_mask = params.get("spec_mask", 0.0);
	if (p.spec_amp != 0.0) {
		p.spec = terra_spectral_params(params);
	}
	return p;
}

double TerraCore::generate_height(const Dictionary &params, double x, double z) const {
	const terra::TerrainGen gen(gen_params(params));
	return gen.height(x, z);
}

PackedFloat32Array TerraCore::generate_heights(const Dictionary &params, int64_t gx0, int64_t gz0, int n, double spacing) const {
	PackedFloat32Array out;
	ERR_FAIL_COND_V(n < 1 || spacing <= 0.0, out);
	const terra::TerrainGen gen(gen_params(params));
	out.resize((int64_t)n * n);
	gen.tile(gx0, gz0, n, spacing, out.ptrw());
	return out;
}

PackedByteArray TerraCore::gpu_heights(const PackedFloat32Array &h, float sentinel) const {
	// байты float32 для текстуры RF; NaN (нет данных) → sentinel (шейдер проверяет порог, isnan ненадёжен)
	PackedByteArray out;
	out.resize(h.size() * 4);
	float *dst = reinterpret_cast<float *>(out.ptrw());
	const float *src = h.ptr();
	for (int64_t i = 0; i < h.size(); i++) {
		const float v = src[i];
		dst[i] = (v != v) ? sentinel : v;
	}
	return out;
}

PackedFloat32Array TerraCore::cdlod_select(const PackedFloat64Array &a, const PackedFloat32Array &frustum) const {
	// a: cam_x, cam_z, cam_h, origin_x, origin_z, h_lo, h_hi, grid, lod_k, morph_frac, spacing, min_level,
	//    max_level, max_nodes; frustum: плоскости по 4 float (nx, ny, nz, d) — как Camera3D.get_frustum()
	PackedFloat32Array out;
	ERR_FAIL_COND_V(a.size() < 14 || frustum.size() % 4 != 0, out);
	terra::CdlodParams p;
	p.cam_x = a[0];
	p.cam_z = a[1];
	p.cam_h = a[2];
	p.origin_x = a[3];
	p.origin_z = a[4];
	p.h_lo = a[5];
	p.h_hi = a[6];
	p.grid = (int)a[7];
	p.lod_k = a[8];
	p.morph_frac = a[9];
	p.spacing = a[10];
	p.min_level = (int)a[11];
	p.max_level = (int)a[12];
	p.max_nodes = (int)a[13];
	std::vector<terra::Plane4> fr;
	for (int64_t i = 0; i + 3 < frustum.size(); i += 4) {
		fr.push_back({ frustum[i], frustum[i + 1], frustum[i + 2], frustum[i + 3] });
	}
	terra::Cdlod c(p, fr);
	c.select();
	std::vector<float> buf;
	c.to_buffer(buf);
	out.resize((int64_t)buf.size());
	if (!buf.empty()) {
		std::memcpy(out.ptrw(), buf.data(), buf.size() * sizeof(float));
	}
	return out;
}

static terra::BrushParams brush_params(const PackedFloat64Array &a);

Array TerraCore::brush_apply(const Array &tiles, const PackedInt64Array &coords, int n, const PackedFloat64Array &a,
		const PackedFloat32Array &stamp, const Array &locks) const {
	// a: op, cx, cz, radius, strength, hardness, spacing, dt, target, noise_freq, noise_seed, stamp_size, stamp_rot,
	//    stamp_height, stamp_mode. Возвращает [изменено отсчётов, PackedInt32Array индексов изменённых тайлов,
	//    новые массивы этих тайлов...] — неизменённые не копируются.
	Array out;
	ERR_FAIL_COND_V(a.size() < 15 || coords.size() != tiles.size() * 2 || n < 3, out);
	const terra::BrushParams p = brush_params(a);
	const size_t cnt = (size_t)tiles.size();
	std::vector<PackedFloat32Array> orig(cnt), copies(cnt);
	std::vector<const float *> src(cnt, nullptr);
	std::vector<float *> dst(cnt, nullptr);
	std::vector<int64_t> tx(cnt), tz(cnt);
	for (size_t i = 0; i < cnt; i++) {
		orig[i] = tiles[(int64_t)i];
		if (orig[i].size() == (int64_t)n * n) {
			src[i] = orig[i].ptr();
			copies[i].resize(orig[i].size());
			std::memcpy(copies[i].ptrw(), src[i], (size_t)orig[i].size() * sizeof(float));
			dst[i] = copies[i].ptrw();
		}
		tx[i] = coords[(int64_t)i * 2];
		tz[i] = coords[(int64_t)i * 2 + 1];
	}
	// locks — по тайлу PackedByteArray n×n (пусто — нет): отсчёты, которые «Сгладить» не меняет (brush.h)
	std::vector<PackedByteArray> lk_keep;
	std::vector<const uint8_t *> lk;
	bool any_lock = false;
	if ((size_t)locks.size() == cnt) {
		lk_keep.resize(cnt);
		lk.assign(cnt, nullptr);
		for (size_t i = 0; i < cnt; i++) {
			if (locks[(int64_t)i].get_type() == Variant::PACKED_BYTE_ARRAY) {
				lk_keep[i] = locks[(int64_t)i];
				if (lk_keep[i].size() == (int64_t)n * n) {
					lk[i] = lk_keep[i].ptr();
					any_lock = true;
				}
			}
		}
	}
	std::vector<int64_t> changed;
	const int64_t total = terra::brush_apply(src, dst, tx, tz, n, p, stamp.size() > 0 ? stamp.ptr() : nullptr, changed,
			any_lock ? &lk : nullptr);
	PackedInt32Array which;
	for (size_t i = 0; i < cnt; i++) {
		if (changed[i] > 0) {
			which.append((int32_t)i);
		}
	}
	out.append(total);
	out.append(which);
	for (int64_t k = 0; k < which.size(); k++) {
		out.append(copies[which[k]]);
	}
	return out;
}

static terra::BrushParams brush_params(const PackedFloat64Array &a) {
	terra::BrushParams p;
	p.op = (int)a[0];
	p.cx = a[1];
	p.cz = a[2];
	p.radius = a[3];
	p.strength = a[4];
	p.hardness = a[5];
	p.spacing = a[6];
	p.dt = a[7];
	p.target = a[8];
	p.noise_freq = a[9];
	p.noise_seed = (int)a[10];
	p.stamp_size = (int)a[11];
	p.stamp_rot = a[12];
	p.stamp_height = a[13];
	p.stamp_mode = (int)a[14];
	if (a.size() > 16) {
		p.surface = (int)a[15];
		p.edge_noise = a[16];
	}
	if (a.size() > 18) {
		p.hint_channel = (int)a[17];
		p.hint_value = a[18];
	}
	if (a.size() > 20) {
		p.falloff = (int)a[19];
		p.power = a[20];
	}
	if (a.size() > 22) {
		p.field_period = a[21];
		p.field_mean = a[22];
	}
	return p;
}

Array TerraCore::paint_apply(const Array &tiles, const PackedInt64Array &coords, int n, const PackedFloat64Array &a) const {
	// tiles — control map (PackedInt32Array n×n; пусто — заполняется CONTROL_DEFAULT). params — как brush_apply +
	// [15] surface, [16] edge_noise. Возвращает [изменено, which, новые control изменённых тайлов...].
	Array out;
	ERR_FAIL_COND_V(a.size() < 17 || coords.size() != tiles.size() * 2 || n < 3, out);
	const terra::BrushParams p = brush_params(a);
	const size_t cnt = (size_t)tiles.size();
	const int64_t nn = (int64_t)n * n;
	std::vector<PackedInt32Array> orig(cnt), copies(cnt);
	std::vector<const uint32_t *> src(cnt, nullptr);
	std::vector<uint32_t *> dst(cnt, nullptr);
	std::vector<int64_t> tx(cnt), tz(cnt);
	for (size_t i = 0; i < cnt; i++) {
		orig[i] = tiles[(int64_t)i];
		if (orig[i].size() != nn) {
			orig[i].resize(nn);
			orig[i].fill((int32_t)(p.hint_channel >= 0 ? terra::HINT_NEUTRAL : terra::CONTROL_DEFAULT));
		}
		copies[i] = orig[i];
		copies[i].resize(nn);    // своя копия (copy-on-write)
		src[i] = reinterpret_cast<const uint32_t *>(orig[i].ptr());
		dst[i] = reinterpret_cast<uint32_t *>(copies[i].ptrw());
		tx[i] = coords[(int64_t)i * 2];
		tz[i] = coords[(int64_t)i * 2 + 1];
	}
	std::vector<int64_t> changed;
	const int64_t total = terra::paint_apply(src, dst, tx, tz, n, p, changed);
	PackedInt32Array which;
	for (size_t i = 0; i < cnt; i++) {
		if (changed[i] > 0) {
			which.append((int32_t)i);
		}
	}
	out.append(total);
	out.append(which);
	for (int64_t k = 0; k < which.size(); k++) {
		out.append(copies[which[k]]);
	}
	return out;
}

PackedInt32Array TerraCore::downsample_merge_u32(const Array &children, int n, const PackedInt32Array &parent) const {
	PackedInt32Array out = parent;
	ERR_FAIL_COND_V(children.size() != 4 || parent.size() != (int64_t)n * n || n < 3 || (n - 1) % 2 != 0, out);
	PackedInt32Array c[4];
	const uint32_t *p[4];
	for (int i = 0; i < 4; i++) {
		c[i] = children[i];
		p[i] = c[i].size() == (int64_t)n * n ? reinterpret_cast<const uint32_t *>(c[i].ptr()) : nullptr;
	}
	std::vector<uint32_t> d((size_t)n * n);
	terra::downsample_u32_empty(p, n, d.data(), 0xFFFFFFFFu);
	int32_t *o = out.ptrw();
	for (size_t i = 0; i < d.size(); i++) {
		if (d[i] != 0xFFFFFFFFu) {
			o[i] = (int32_t)d[i];
		}
	}
	return out;
}

PackedFloat32Array TerraCore::polygon_mask(const PackedVector2Array &poly, double feather, int w, int h, int64_t rgx0,
		int64_t rgz0, double sp) const {
	PackedFloat32Array out;
	ERR_FAIL_COND_V(w < 1 || h < 1, out);
	std::vector<double> pts((size_t)poly.size() * 2);
	for (int64_t i = 0; i < poly.size(); i++) {
		pts[i * 2] = poly[i].x;
		pts[i * 2 + 1] = poly[i].y;
	}
	out.resize((int64_t)w * h);
	terra::polygon_mask(pts.data(), (int)poly.size(), feather, w, h, rgx0, rgz0, sp, out.ptrw());
	return out;
}

PackedFloat32Array TerraCore::blur_region(const PackedFloat32Array &region, int w, int h, int r) const {
	PackedFloat32Array out = region;
	ERR_FAIL_COND_V(region.size() != (int64_t)w * h, out);
	terra::blur_region(out.ptrw(), w, h, r);
	return out;
}

PackedFloat32Array TerraCore::resample_affine(const PackedFloat32Array &src, int sw, int sh, double sx0, double sz0,
		double ssp, int dw, int dh, double dx0, double dz0, double dsp, const PackedFloat64Array &affine, double k,
		const PackedFloat64Array &plane) const {
	PackedFloat32Array out;
	ERR_FAIL_COND_V(sw < 2 || sh < 2 || src.size() != (int64_t)sw * sh || dw < 1 || dh < 1 || affine.size() < 6, out);
	double P[3] = { 0, 0, 0 };
	for (int i = 0; i < 3 && i < plane.size(); i++) {
		P[i] = plane[i];
	}
	out.resize((int64_t)dw * dh);
	terra::resample_affine(src.ptr(), sw, sh, sx0, sz0, ssp, dw, dh, dx0, dz0, dsp, affine.ptr(), k, P, out.ptrw());
	return out;
}

PackedFloat32Array TerraCore::area_blend(const PackedFloat32Array &h, const PackedFloat32Array &src, double value,
		const PackedFloat32Array &mask, double gain, int mode) const {
	PackedFloat32Array out;
	ERR_FAIL_COND_V(mask.size() != h.size() || (!src.is_empty() && src.size() != h.size()), out);
	out.resize(h.size());
	terra::area_blend(h.ptr(), src.is_empty() ? nullptr : src.ptr(), (float)value, mask.ptr(), (float)gain, mode,
			(size_t)h.size(), out.ptrw());
	return out;
}

PackedByteArray TerraCore::relief_image(const PackedFloat32Array &h, int n, const Dictionary &d,
		const Dictionary &layers) const {
	PackedByteArray out;
	ERR_FAIL_COND_V(n < 2 || h.size() != (int64_t)n * n, out);
	terra::ReliefParams p;
	p.mode = (int)d.get("mode", 0);
	p.spacing = (double)d.get("spacing", 1.0);
	p.hmin = (float)(double)d.get("hmin", 0.0);
	p.hmax = (float)(double)d.get("hmax", 1000.0);
	p.water = (float)(double)d.get("water", -1e9);
	p.sun_az = (float)(double)d.get("sun_az", 315.0);
	p.sun_el = (float)(double)d.get("sun_el", 45.0);
	p.exag = (float)(double)d.get("exag", 1.0);
	p.contour = (float)(double)d.get("contour", 0.0);
	p.sed_range = (float)(double)d.get("sed_range", 1.0);
	const int64_t nn = (int64_t)n * n;
	const PackedInt32Array info = layers.get("info", PackedInt32Array());
	const PackedInt32Array control = layers.get("control", PackedInt32Array());
	const PackedInt32Array rules = layers.get("rules", PackedInt32Array());
	const PackedFloat32Array sed = layers.get("sediment", PackedFloat32Array());
	const PackedColorArray zc = layers.get("zone_colors", PackedColorArray());
	const PackedColorArray sc = layers.get("surface_colors", PackedColorArray());
	std::vector<float> zrgb((size_t)zc.size() * 3), srgb((size_t)sc.size() * 3);
	for (int64_t i = 0; i < zc.size(); i++) {
		zrgb[i * 3] = zc[i].r;
		zrgb[i * 3 + 1] = zc[i].g;
		zrgb[i * 3 + 2] = zc[i].b;
	}
	for (int64_t i = 0; i < sc.size(); i++) {
		srgb[i * 3] = sc[i].r;
		srgb[i * 3 + 1] = sc[i].g;
		srgb[i * 3 + 2] = sc[i].b;
	}
	out.resize(nn * 4);
	terra::relief_image(h.ptr(), n, p, info.size() == nn ? info.ptr() : nullptr, zrgb.empty() ? nullptr : zrgb.data(),
			(int)zc.size(), control.size() == nn ? control.ptr() : nullptr, srgb.empty() ? nullptr : srgb.data(),
			(int)sc.size(), sed.size() == nn ? sed.ptr() : nullptr, out.ptrw(), rules.size() == nn ? rules.ptr() : nullptr);
	return out;
}










// Статистика картинки: data — PackedByteArray RGBA8 (w·h·4) или PackedFloat32Array (поле w·h).
// params: mpp, bands (м), delight, nbins.


// Проба рецепта для подбора: запечь один тайл (tile, по умолчанию 6), отрендерить (mode 0 — освещённо с тенями,
// 1 — альбедо; sun_az, sun_el), статистика яркости ("lum"), высот ("height", без нормировки, м) и уклонов
// ("slope", сумма x и z, если slopes); image = true — и картинка RGBA8 res² ("image", "w", "h").



// Несколько проб параллельно (потоки по числу ядер; threads > 0 — своё число).


// Сдвиги координат цвета для параллакса без растяжения на стенках (идея: Zirr, Ritschel «Distortion-free displacement
// mapping», HPG 2019 — поле поправок, выравнивающее плотность текселей по смещённой поверхности; реализация своя).
// rgba — атлас size×size (A — высота 0..1), cells×cells клеток с полем gutter; height_texels — размах высот в текселях.
// В каждой клетке ищется c(u) (2 числа на тексель): разность c на ребре сетки ≈ (A − I)·e, A = I + (√(1+|g|²) − 1)·ĝĝᵀ
// (g — уклон высоты в текселях: вдоль уклона поверхность длиннее в √(1+|g|²) раз), плюс прижим к нулю с длиной reach
// текселей (сдвиг местный: цвет не уезжает от своей формы дальше стенки) — экранированное уравнение Пуассона,
// SOR. На краю клетки и в поле c = 0 (стыки тайлов Ванга не трогаются). Выход — RG8 size×size: (c / 32 + 0.5)·255,
// то есть ±16 текселей.






double TerraCore::masked_mean(const PackedFloat32Array &h, const PackedFloat32Array &mask) const {
	ERR_FAIL_COND_V(mask.size() != h.size(), NAN);
	double s = 0, ws = 0;
	for (int64_t i = 0; i < h.size(); i++) {
		const float m = mask[i], v = h[i];
		if (m > 0 && !std::isnan(v)) {
			s += (double)m * v;
			ws += m;
		}
	}
	return ws > 0 ? s / ws : NAN;
}

PackedFloat32Array TerraCore::inpaint_laplace(const PackedFloat32Array &region, const PackedFloat32Array &mask, int w,
		int h, int iters) const {
	PackedFloat32Array out = region;
	ERR_FAIL_COND_V(region.size() != (int64_t)w * h || mask.size() != region.size(), out);
	terra::inpaint_laplace(out.ptrw(), mask.ptr(), w, h, iters);
	return out;
}

PackedFloat32Array TerraCore::carve_channels(const PackedFloat32Array &heights, int w, int h, const Dictionary &d) const {
	PackedFloat32Array out = heights;
	ERR_FAIL_COND_V(heights.size() != (int64_t)w * h || w < 3 || h < 3, out);
	terra::ChannelParams p;
	if (d.has("cell")) p.cell = (double)d["cell"];
	if (d.has("iters")) p.iters = (int)d["iters"];
	if (d.has("k")) p.k = (float)(double)d["k"];
	if (d.has("a0")) p.a0 = (float)(double)d["a0"];
	if (d.has("kc")) p.kc = (float)(double)d["kc"];
	if (d.has("deposit")) p.deposit = (float)(double)d["deposit"];
	if (d.has("max_cut")) p.max_cut = (float)(double)d["max_cut"];
	if (d.has("widen")) p.widen = (float)(double)d["widen"];
	terra::carve_channels(out.ptrw(), w, h, p);
	return out;
}

PackedFloat32Array TerraCore::ridge_sculpt(const PackedFloat32Array &heights, int w, int h, const Dictionary &d) const {
	PackedFloat32Array out = heights;
	ERR_FAIL_COND_V(heights.size() != (int64_t)w * h || w < 3 || h < 3, out);
	terra::RidgeParams p;
	p.cell = (double)d.get("cell", p.cell);
	p.iters = (int)d.get("iters", p.iters);
	p.uplift = (float)(double)d.get("uplift", p.uplift);
	p.k_ridge = (float)(double)d.get("k_ridge", p.k_ridge);
	p.k_valley = (float)(double)d.get("k_valley", p.k_valley);
	p.a0 = (float)(double)d.get("a0", p.a0);
	p.r0 = (float)(double)d.get("r0", p.r0);
	p.ridge_w = (float)(double)d.get("ridge_w", p.ridge_w);
	p.talus_deg = (float)(double)d.get("talus_deg", p.talus_deg);
	terra::ridge_sculpt(out.ptrw(), w, h, p);
	return out;
}

Dictionary TerraCore::river_carve(const PackedFloat32Array &heights, int w, int h, const Dictionary &d) const {
	Dictionary r;
	ERR_FAIL_COND_V(heights.size() != (int64_t)w * h || w < 3 || h < 3, r);
	PackedFloat32Array out = heights;
	terra::RiverParams p;
	p.cell = (double)d.get("cell", p.cell);
	p.a_river = (float)(double)d.get("a_river", p.a_river);
	p.kw = (float)(double)d.get("kw", p.kw);
	p.w_min = (float)(double)d.get("w_min", p.w_min);
	p.w_max = (float)(double)d.get("w_max", p.w_max);
	p.kd = (float)(double)d.get("kd", p.kd);
	p.d0 = (float)(double)d.get("d0", p.d0);
	p.bank = (float)(double)d.get("bank", p.bank);
	p.flat = (float)(double)d.get("flat", p.flat);
	std::vector<float> lines;
	terra::river_carve(out.ptrw(), w, h, p, lines);
	PackedFloat32Array la;
	la.resize((int64_t)lines.size());
	if (!lines.empty()) std::memcpy(la.ptrw(), lines.data(), lines.size() * sizeof(float));
	r["heights"] = out;
	r["lines"] = la;
	return r;
}

// 24.11: река по пути — изменение высот области (после − до); pts — тройки (x, z — клетки области, дно, м).
PackedFloat32Array TerraCore::river_path(const PackedFloat32Array &heights, int w, int h, const PackedFloat32Array &pts,
		const Dictionary &d) const {
	PackedFloat32Array out;
	ERR_FAIL_COND_V(heights.size() != (int64_t)w * h || w < 1 || h < 1 || pts.size() % 3 != 0, out);
	PackedFloat32Array after = heights;
	terra::river_path(after.ptrw(), w, h, pts.ptr(), (int)(pts.size() / 3), (float)(double)d.get("cell", 1.0),
			(float)(double)d.get("half_bed", 4.0), (float)(double)d.get("bank_slope", 0.5), (float)(double)d.get("reach", 30.0));
	out.resize(heights.size());
	const float *a = heights.ptr(), *b = after.ptr();
	float *o = out.ptrw();
	for (int64_t k = 0; k < out.size(); k++) o[k] = std::isnan(a[k]) ? 0.0f : b[k] - a[k];
	return out;
}

PackedFloat32Array TerraCore::brush_delta(const PackedFloat32Array &before, const PackedFloat32Array &after, int w, int h,
		int64_t rgx0, int64_t rgz0, const PackedFloat64Array &a, double gain) const {
	// Кисть эрозии: (after − before)·вес кисти(расстояние до центра)·gain по области w×h от (rgx0, rgz0); NaN — 0.
	PackedFloat32Array out;
	ERR_FAIL_COND_V(before.size() != (int64_t)w * h || after.size() != before.size() || a.size() < 15, out);
	const terra::BrushParams p = brush_params(a);
	out.resize(before.size());
	const float *b0 = before.ptr();
	const float *b1 = after.ptr();
	float *o = out.ptrw();
	for (int j = 0; j < h; j++) {
		const double dz = (double)(rgz0 + j) * p.spacing - p.cz;
		for (int i = 0; i < w; i++) {
			const double dx = (double)(rgx0 + i) * p.spacing - p.cx;
			const size_t k = (size_t)j * w + i;
			const double wt = terra::brush_weight(p, std::sqrt(dx * dx + dz * dz));
			const float dv = b1[k] - b0[k];
			o[k] = (wt > 0 && !std::isnan(dv)) ? (float)(dv * wt * gain) : 0.0f;
		}
	}
	return out;
}

PackedFloat32Array TerraCore::region_gather(const Array &tiles, const PackedInt64Array &coords, int n, int64_t rgx0,
		int64_t rgz0, int w, int h) const {
	// Область w×h отсчётов одного уровня от глобального отсчёта (rgx0, rgz0) из тайлов (coords — tx, tz парами);
	// где тайла нет — NaN.
	PackedFloat32Array out;
	ERR_FAIL_COND_V(w < 1 || h < 1 || coords.size() != tiles.size() * 2, out);
	out.resize((int64_t)w * h);
	out.fill(std::numeric_limits<float>::quiet_NaN());
	const int m = n - 1;
	float *o = out.ptrw();
	for (int64_t t = 0; t < tiles.size(); t++) {
		const PackedFloat32Array a = tiles[t];
		if (a.size() != (int64_t)n * n) {
			continue;
		}
		const int64_t ox = coords[t * 2] * m - rgx0, oz = coords[t * 2 + 1] * m - rgz0;
		const float *s = a.ptr();
		for (int j = 0; j < n; j++) {
			const int64_t rz = oz + j;
			if (rz < 0 || rz >= h) {
				continue;
			}
			for (int i = 0; i < n; i++) {
				const int64_t rx = ox + i;
				if (rx < 0 || rx >= w) {
					continue;
				}
				o[rz * w + rx] = s[(size_t)j * n + i];
			}
		}
	}
	return out;
}

PackedFloat32Array TerraCore::region_add(const PackedFloat32Array &dst, int n, int64_t tgx0, int64_t tgz0, int ratio,
		const PackedFloat32Array &region, int w, int h, int64_t rgx0, int64_t rgz0) const {
	// К тайлу (первый отсчёт — глобальный (tgx0, tgz0) его уровня) прибавить область уровня в ratio раз грубее
	// (w×h от (rgx0, rgz0) её уровня), билинейно; вне области — 0. Пустой dst — нули.
	PackedFloat32Array out = dst;
	const int64_t nn = (int64_t)n * n;
	ERR_FAIL_COND_V(region.size() != (int64_t)w * h || ratio < 1 || w < 2 || h < 2, out);
	if (out.size() != nn) {
		out.resize(nn);
		out.fill(0.0f);
	}
	const float *r = region.ptr();
	float *o = out.ptrw();
	const double inv = 1.0 / ratio;
	for (int j = 0; j < n; j++) {
		const double v = (double)(tgz0 + j) * inv - (double)rgz0;
		if (v < 0 || v > h - 1) {
			continue;
		}
		const int z0 = std::min((int)v, h - 2);
		const float tz = (float)(v - z0);
		for (int i = 0; i < n; i++) {
			const double u = (double)(tgx0 + i) * inv - (double)rgx0;
			if (u < 0 || u > w - 1) {
				continue;
			}
			const int x0 = std::min((int)u, w - 2);
			const float tx = (float)(u - x0);
			const size_t q = (size_t)z0 * w + x0;
			const float a = r[q], b = r[q + 1], c = r[q + w], d = r[q + w + 1];
			if (std::isnan(a) || std::isnan(b) || std::isnan(c) || std::isnan(d)) {
				continue;
			}
			const float dv = (a * (1 - tx) + b * tx) * (1 - tz) + (c * (1 - tx) + d * tx) * tz;
			float &dsti = o[(size_t)j * n + i];
			if (!std::isnan(dsti)) {
				dsti += dv;
			}
		}
	}
	return out;
}

PackedFloat32Array TerraCore::upsample_add(const PackedFloat32Array &anc, const PackedFloat32Array &anc_gen,
		const PackedFloat32Array &fine_gen, int n, int shift, int64_t cx, int64_t cz) const {
	// Тайл уровня L из предка уровня L + shift: билинейно по предку (anc, n×n) в подквадрате (cx, cz) — номер
	// тайла среди 2^shift × 2^shift внутри предка; если заданы anc_gen и fine_gen — ещё + (fine_gen − up(anc_gen)):
	// мелкие детали генератора поверх изменённого (размытого) грубого рельефа. NaN предка — NaN.
	PackedFloat32Array out;
	const int64_t nn = (int64_t)n * n;
	ERR_FAIL_COND_V(anc.size() != nn || shift < 1 || shift > 20, out);
	const bool detail = anc_gen.size() == nn && fine_gen.size() == nn;
	out.resize(nn);
	const double f = (double)(1 << shift);
	const double bx = (double)cx * (n - 1) / f, bz = (double)cz * (n - 1) / f;
	const float *a = anc.ptr();
	const float *ag = detail ? anc_gen.ptr() : nullptr;
	const float *fg = detail ? fine_gen.ptr() : nullptr;
	float *o = out.ptrw();
	for (int j = 0; j < n; j++) {
		const double v = bz + j / f;
		int z0 = std::min((int)v, n - 2);
		const float tz = (float)(v - z0);
		for (int i = 0; i < n; i++) {
			const double u = bx + i / f;
			int x0 = std::min((int)u, n - 2);
			const float tx = (float)(u - x0);
			const size_t q = (size_t)z0 * n + x0;
			float h = (a[q] * (1 - tx) + a[q + 1] * tx) * (1 - tz) + (a[q + n] * (1 - tx) + a[q + n + 1] * tx) * tz;
			if (detail) {
				const float g = (ag[q] * (1 - tx) + ag[q + 1] * tx) * (1 - tz) + (ag[q + n] * (1 - tx) + ag[q + n + 1] * tx) * tz;
				h += fg[(size_t)j * n + i] - g;
			}
			o[(size_t)j * n + i] = h;
		}
	}
	return out;
}

PackedFloat32Array TerraCore::sample_grid(const PackedFloat32Array &grid, int gn, double cell, double ox, double oz,
		double edge_blend, double sea_depth, int64_t gx0, int64_t gz0, int n, double spacing) const {
	// Остров T1 (как ship-simulator IslandField.height_at): сетка gn×gn с шагом cell от (ox, oz), билинейно;
	// вес острова к краю карты (edge_blend м) → 0, h = mix(−D, max(h_i, −D), w); вне карты — −D.
	PackedFloat32Array out;
	ERR_FAIL_COND_V(grid.size() != (int64_t)gn * gn || gn < 2 || n < 1, out);
	out.resize((int64_t)n * n);
	const float *g = grid.ptr();
	const double size = (gn - 1) * cell;
	float *o = out.ptrw();
	for (int j = 0; j < n; j++) {
		const double lz = (double)(gz0 + j) * spacing - oz;
		for (int i = 0; i < n; i++) {
			const double lx = (double)(gx0 + i) * spacing - ox;
			float h;
			if (lx < 0 || lz < 0 || lx > size || lz > size) {
				h = (float)-sea_depth;
			} else {
				const double fx = std::min(lx / cell, (double)gn - 1), fz = std::min(lz / cell, (double)gn - 1);
				const int x0 = std::min((int)fx, gn - 2), z0 = std::min((int)fz, gn - 2);
				const float tx = (float)(fx - x0), tz = (float)(fz - z0);
				const size_t q = (size_t)z0 * gn + x0;
				const float a = g[q] + (g[q + 1] - g[q]) * tx;
				const float b = g[q + gn] + (g[q + gn + 1] - g[q + gn]) * tx;
				const float hi = a + (b - a) * tz;
				const double e = std::min(std::min(lx, size - lx), std::min(lz, size - lz));
				double t = edge_blend > 0 ? std::max(0.0, std::min(1.0, e / edge_blend)) : 1.0;
				t = t * t * (3 - 2 * t);
				const float D = (float)sea_depth;
				h = -D + (std::max(hi, -D) + D) * (float)t;
			}
			o[(size_t)j * n + i] = h;
		}
	}
	return out;
}

Array TerraCore::compute_zones(const Array &jobs, int n, const PackedFloat64Array &a) const {
	// jobs — Array из [поля 3×3 (Array из 9: Array[12] PackedFloat32Array или пусто), высоты 3×3 (Array из 9
	// PackedFloat32Array или пусто), tx, tz]; соседи — (dz+1)·3 + dx+1. params — TerraZoneSet.pack().
	// Возвращает Array из [control PackedInt32Array n×n, info PackedInt32Array n×n]. Тайлы — параллельно.
	Array out;
	terra::ZoneParams p;
	ERR_FAIL_COND_V_MSG(!p.parse(a.ptr(), a.size()), out, "compute_zones: bad params");
	const int64_t nn = (int64_t)n * n;
	const size_t cnt = (size_t)jobs.size();
	struct Job {
		std::vector<PackedFloat32Array> keep;
		const float *nb[9][terra::ZF_COUNT];
		std::vector<PackedInt32Array> hkeep;
		std::vector<std::vector<float>> awkeep;   // WT1: высота над местной водой 3×3
		const uint32_t *hint[9] = {};
		bool has_hint = false;
		int64_t tx = 0, tz = 0;
		PackedInt32Array control, info;
	};
	std::vector<Job> js(cnt);
	for (size_t q = 0; q < cnt; q++) {
		const Array job = jobs[(int64_t)q];
		Job &J = js[q];
		std::memset(J.nb, 0, sizeof(J.nb));
		if (job.size() < 4) {
			continue;
		}
		const Array f9 = job[0], h9 = job[1];
		J.tx = job[2];
		J.tz = job[3];
		J.keep.reserve(9 * 14);
		for (int k = 0; k < 9 && k < f9.size(); k++) {
			const Array fl = f9[k];
			for (int f = 0; f < 12 && f < fl.size(); f++) {
				PackedFloat32Array arr = fl[f];
				if (arr.size() == nn) {
					J.keep.push_back(arr);
					J.nb[k][f] = J.keep.back().ptr();
				}
			}
		}
		for (int k = 0; k < 9 && k < h9.size(); k++) {
			PackedFloat32Array arr = h9[k];
			if (arr.size() == nn) {
				J.keep.push_back(arr);
				J.nb[k][terra::ZF_HEIGHT] = J.keep.back().ptr();
			}
		}
		if (job.size() > 5) {
			// TS6b: подсказки кисти 3×3 (PackedInt32Array n×n или пусто)
			const Array h9b = job[5];
			J.hkeep.reserve(9);
			for (int k = 0; k < 9 && k < h9b.size(); k++) {
				PackedInt32Array arr = h9b[k];
				if (arr.size() == nn) {
					J.hkeep.push_back(arr);
					J.hint[k] = reinterpret_cast<const uint32_t *>(J.hkeep.back().ptr());
					J.has_hint = true;
				}
			}
		}
		if (job.size() > 4) {
			// TS4: наносы 3×3 (нет — 0, то есть поле не задано)
			const Array s9 = job[4];
			for (int k = 0; k < 9 && k < s9.size(); k++) {
				PackedFloat32Array arr = s9[k];
				if (arr.size() == nn) {
					J.keep.push_back(arr);
					J.nb[k][terra::ZF_SEDIMENT] = J.keep.back().ptr();
				}
			}
		}
		if (job.size() > 6) {
			// WT1 (вода Terra): местный уровень воды 3×3 (карта воды: озёра, реки, лужи; PackedFloat32Array n×n, NaN -
			// воды нет; пусто - тайл без воды) - высота над водой = высота − max(общий уровень, местный)
			const Array w9 = job[6];
			bool any = false;
			for (int k = 0; k < 9 && k < w9.size(); k++) {
				any = any || PackedFloat32Array(w9[k]).size() == nn;
			}
			if (any) {
				J.awkeep.reserve(9);
				const float wl0 = p.water_level;
				for (int k = 0; k < 9; k++) {
					const float *h = J.nb[k][terra::ZF_HEIGHT];
					if (!h) {
						continue;
					}
					PackedFloat32Array wa = k < w9.size() ? PackedFloat32Array(w9[k]) : PackedFloat32Array();
					const float *wl = wa.size() == nn ? wa.ptr() : nullptr;
					J.awkeep.emplace_back((size_t)nn);
					std::vector<float> &aw = J.awkeep.back();
					for (int64_t i = 0; i < nn; i++) {
						const float lw = (wl && !std::isnan(wl[i])) ? std::max(wl0, wl[i]) : wl0;
						aw[(size_t)i] = h[i] - lw;
					}
					J.nb[k][terra::ZF_ABOVE_WATER] = aw.data();
				}
			}
		}
		J.control.resize(nn);
		J.info.resize(nn);
	}
	// указатели на данные keep сняты после reserve (без перевыделения) — ptrw ниже уже на своих копиях
	std::atomic<size_t> next(0);
	auto work = [&]() {
		for (;;) {
			const size_t q = next.fetch_add(1);
			if (q >= cnt) {
				break;
			}
			Job &J = js[q];
			if (J.control.size() != nn) {
				continue;
			}
			terra::compute_zones(J.nb, n, J.tx, J.tz, p, reinterpret_cast<uint32_t *>(J.control.ptrw()),
					reinterpret_cast<uint32_t *>(J.info.ptrw()), J.has_hint ? J.hint : nullptr);
		}
	};
	const unsigned hw = std::max(1u, std::min(16u, std::thread::hardware_concurrency()));
	const unsigned nt = (unsigned)std::min<size_t>(hw, cnt);
	if (nt <= 1) {
		work();
	} else {
		std::vector<std::thread> pool;
		for (unsigned t = 0; t < nt; t++) {
			pool.emplace_back(work);
		}
		for (auto &th : pool) {
			th.join();
		}
	}
	for (size_t q = 0; q < cnt; q++) {
		Array r;
		r.append(js[q].control);
		r.append(js[q].info);
		out.append(r);
	}
	return out;
}

Dictionary TerraCore::zones_point(const PackedFloat32Array &vals, double x, double z, const PackedFloat64Array &a,
		int64_t hint) const {
	Dictionary out;
	terra::ZoneParams p;
	ERR_FAIL_COND_V_MSG(!p.parse(a.ptr(), a.size()), out, "zones_point: bad params");
	float v[terra::ZF_COUNT];
	for (int f = 0; f < terra::ZF_COUNT; f++) {
		v[f] = f < vals.size() ? vals[f] : NAN;
	}
	std::vector<float> zw, lt;
	const uint32_t word = terra::zones_point(v, x, z, p, zw, lt, (uint32_t)hint);
	PackedFloat32Array pz, pl;
	for (float f : zw) {
		pz.append(f);
	}
	for (float f : lt) {
		pl.append(f);
	}
	out["word"] = (int64_t)word;
	out["zones"] = pz;
	out["layers"] = pl;
	return out;
}

int64_t TerraCore::control_paint(int64_t c, int64_t s, double k) const {
	return terra::control_paint((uint32_t)c, (uint32_t)s, k);
}

PackedFloat32Array TerraCore::control_float(const PackedInt32Array &c) const {
	PackedFloat32Array out;
	out.resize(c.size());
	const int32_t *s = c.ptr();
	float *d = out.ptrw();
	for (int64_t i = 0; i < c.size(); i++) {
		d[i] = (float)(s[i] & 0xFFFFFF);
	}
	return out;
}





PackedFloat32Array TerraCore::downsample_merge(const Array &children, int n, const PackedFloat32Array &parent) const {
	PackedFloat32Array out = parent;
	ERR_FAIL_COND_V(children.size() != 4 || parent.size() != (int64_t)n * n, out);
	PackedFloat32Array c[4];
	const float *p[4];
	for (int i = 0; i < 4; i++) {
		c[i] = children[i];
		p[i] = c[i].size() == (int64_t)n * n ? c[i].ptr() : nullptr;
	}
	terra::downsample_merge(p, n, out.ptrw());
	return out;
}

PackedByteArray TerraCore::gpu_tile(const PackedFloat32Array &h, int n, float sentinel) const {
	// (n−1)² первых отсчётов тайла (последние строка/столбец — у соседа) float32, NaN → sentinel
	PackedByteArray out;
	ERR_FAIL_COND_V(h.size() != (int64_t)n * n, out);
	const int m = n - 1;
	out.resize((int64_t)m * m * 4);
	float *dst = reinterpret_cast<float *>(out.ptrw());
	const float *src = h.ptr();
	for (int j = 0; j < m; j++) {
		for (int i = 0; i < m; i++) {
			const float v = src[(size_t)j * n + i];
			dst[(size_t)j * m + i] = (v != v) ? sentinel : v;
		}
	}
	return out;
}

Array TerraCore::compute_fields(const Array &tiles, const PackedInt64Array &coords, int n, const PackedInt64Array &out_coords,
		const PackedFloat64Array &a, const Array &floor_tiles, const PackedInt64Array &floor_coords, int floor_ratio) const {
	// tiles/coords — тайлы области (уровень один; нет — пустой массив = NaN); out_coords — тайлы, для которых вернуть
	// поля; a: spacing, latitude, water_level, lake_depth, t0, lapse, sun_temp, flow_exp, fill_eps.
	// Возвращает Array (по out_coords) из Array[F_COUNT] PackedFloat32Array n×n.
	Array out;
	ERR_FAIL_COND_V(coords.size() != tiles.size() * 2 || n < 3 || a.size() < 9, out);
	const int m = n - 1;
	int64_t tx0 = INT64_MAX, tz0 = INT64_MAX, tx1 = INT64_MIN, tz1 = INT64_MIN;
	for (int64_t i = 0; i < tiles.size(); i++) {
		tx0 = std::min(tx0, coords[i * 2]);
		tx1 = std::max(tx1, coords[i * 2]);
		tz0 = std::min(tz0, coords[i * 2 + 1]);
		tz1 = std::max(tz1, coords[i * 2 + 1]);
	}
	const int W = (int)((tx1 - tx0 + 1) * m + 1), H = (int)((tz1 - tz0 + 1) * m + 1);
	std::vector<float> reg((size_t)W * H, std::numeric_limits<float>::quiet_NaN());
	for (int64_t t = 0; t < tiles.size(); t++) {
		const PackedFloat32Array hs = tiles[t];
		if (hs.size() != (int64_t)n * n) {
			continue;
		}
		const int64_t ox = (coords[t * 2] - tx0) * m, oz = (coords[t * 2 + 1] - tz0) * m;
		const float *src = hs.ptr();
		for (int j = 0; j < n; j++) {
			std::memcpy(&reg[(size_t)((oz + j) * W + ox)], src + (size_t)j * n, (size_t)n * sizeof(float));
		}
	}
	terra::FieldParams p;
	p.spacing = a[0];
	p.latitude = a[1];
	p.water_level = a[2];
	p.lake_depth = a[3];
	p.t0 = a[4];
	p.lapse = a[5];
	p.sun_temp = a[6];
	p.flow_exp = a[7];
	p.fill_eps = a[8];
	// «пол» с грубого уровня (тайлы F_FILLED уровня в floor_ratio раз грубее): билинейно в каждую точку области
	std::vector<float> floor_arr;
	if (floor_ratio > 1 && floor_tiles.size() > 0 && floor_coords.size() == floor_tiles.size() * 2) {
		std::unordered_map<uint64_t, PackedFloat32Array> ft;
		for (int64_t t = 0; t < floor_tiles.size(); t++) {
			const PackedFloat32Array arr = floor_tiles[t];
			if (arr.size() == (int64_t)n * n) {
				const uint64_t key = ((uint64_t)(uint32_t)(int32_t)floor_coords[t * 2] << 32) | (uint32_t)(int32_t)floor_coords[t * 2 + 1];
				ft[key] = arr;
			}
		}
		floor_arr.assign((size_t)W * H, std::numeric_limits<float>::quiet_NaN());
		const double r = floor_ratio;
		for (int j = 0; j < H; j++) {
			const double cz = double(tz0 * m + j) / r;   // глобальный отсчёт грубого уровня
			const int64_t ctz = (int64_t)std::floor(cz / m);
			double lz = cz - double(ctz) * m;
			for (int i = 0; i < W; i++) {
				const double cx = double(tx0 * m + i) / r;
				const int64_t ctx = (int64_t)std::floor(cx / m);
				double lx = cx - double(ctx) * m;
				auto it = ft.find(((uint64_t)(uint32_t)(int32_t)ctx << 32) | (uint32_t)(int32_t)ctz);
				if (it == ft.end()) {
					continue;
				}
				const float *g = it->second.ptr();
				const int i0 = std::min((int)lx, m - 1), j0 = std::min((int)lz, m - 1);
				const double fx = lx - i0, fz = lz - j0;
				const float v00 = g[(size_t)j0 * n + i0], v10 = g[(size_t)j0 * n + i0 + 1];
				const float v01 = g[(size_t)(j0 + 1) * n + i0], v11 = g[(size_t)(j0 + 1) * n + i0 + 1];
				floor_arr[(size_t)j * W + i] = (float)((v00 * (1 - fx) + v10 * fx) * (1 - fz) + (v01 * (1 - fx) + v11 * fx) * fz);
			}
		}
	}
	std::vector<std::vector<float>> f;
	terra::compute_fields(reg.data(), W, H, p, f, floor_arr.empty() ? nullptr : floor_arr.data());
	for (int64_t k = 0; k + 1 < out_coords.size(); k += 2) {
		const int64_t ox = (out_coords[k] - tx0) * m, oz = (out_coords[k + 1] - tz0) * m;
		Array tile_fields;
		for (int fi = 0; fi < terra::F_COUNT; fi++) {
			PackedFloat32Array arr;
			arr.resize((int64_t)n * n);
			float *dst = arr.ptrw();
			for (int j = 0; j < n; j++) {
				std::memcpy(dst + (size_t)j * n, &f[fi][(size_t)((oz + j) * W + ox)], (size_t)n * sizeof(float));
			}
			tile_fields.append(arr);
		}
		out.append(tile_fields);
	}
	return out;
}


// ---------------- FL: растения ----------------












// VP2v: {surfaces: [{pos, nrm, uv, col: PackedFloat32Array, idx: PackedInt32Array, kind 0 кора / 1 листва / 2 цветы /
// 3 плоды, g (тень / площадь), atlas: PackedByteArray RGBA8, aw, ah}], res, levels, spp, cull, cull_leaves, young_r}
// → {origin, levels: [{dims, cell, count, culled, bricks, cover, data (terra::VOX_BYTES = 20 байт на воксель)}], area,
// samples, ms














// T1: воксельный кусок рельефа — плотность (карта высот + правки) → сетка surface nets + маска «верх изменён».
// params: nx, ny, nz (ячеек), cell, origin (Vector3), heights (PackedFloat32Array (nx+1)·(nz+1)), ops (Array of
// {op: 0 выкопать / 1 насыпать / 2 сгладить, shape: 0 сфера / 1 капсула / 2 ящик, a, b: Vector3, r, smooth, rough, rough_scale,
// seed}), mask_tol (м), mask_dilate (ячеек). → {pos, nrm (PackedVector3Array), idx, mask (nx·nz), ms}
// V3 (21.12.2026): перенесено из ветки old (terracore 0.54, voxel_chunk.cpp) без изменений.
Dictionary TerraCore::voxel_build(const Dictionary &q) const {
	const auto t0 = std::chrono::steady_clock::now();
	if (q.has("sharp")) {
		// вид вершин сетки (на весь процесс): 0 — среднее пересечений, 1 — по касательным плоскостям (voxel_chunk.h)
		terra::voxel_sharp = (int)q["sharp"] != 0;
	}
	terra::VoxGrid g;
	g.nx = std::max(1, (int)q.get("nx", 32));
	g.ny = std::max(1, (int)q.get("ny", 32));
	g.nz = std::max(1, (int)q.get("nz", 32));
	g.cell = std::max(0.01f, (float)(double)q.get("cell", 0.5));
	const Vector3 o = q.get("origin", Vector3());
	g.ox = o.x;
	g.oy = o.y;
	g.oz = o.z;
	const Vector3 no = q.get("noise_origin", Vector3());
	g.nx0 = no.x;
	g.ny0 = no.y;
	g.nz0 = no.z;
	const PackedFloat32Array hs = q.get("heights", PackedFloat32Array());
	std::vector<float> heights(hs.ptr(), hs.ptr() + hs.size());
	Dictionary out;
	// приращение: готовая плотность (density) + новые правки — без пересчёта всех прежних. V4: у куска нет основы —
	// с готовой плотностью высоты (heights) не нужны
	const PackedFloat32Array din = q.get("density", PackedFloat32Array());
	const bool incr = (int64_t)din.size() == (int64_t)(g.nx + 1) * (g.ny + 1) * (g.nz + 1);
	if ((int64_t)heights.size() != (int64_t)(g.nx + 1) * (g.nz + 1)) {
		if (!incr) return out;
		heights.clear();
	}
	std::vector<terra::VoxOp> ops;
	const Array oa = q.get("ops", Array());
	for (int i = 0; i < oa.size(); i++) {
		const Dictionary d = oa[i];
		terra::VoxOp op;
		op.op = (int)d.get("op", 0);
		op.shape = (int)d.get("shape", 0);
		const Vector3 a = d.get("a", Vector3()), b = d.get("b", Vector3());
		op.a[0] = a.x;
		op.a[1] = a.y;
		op.a[2] = a.z;
		op.b[0] = b.x;
		op.b[1] = b.y;
		op.b[2] = b.z;
		op.r = (float)(double)d.get("r", 1.0);
		op.r2 = (float)(double)d.get("r2", (double)op.r);
		op.fill = (float)(double)d.get("fill", 0.0);
		op.smooth = (float)(double)d.get("smooth", 0.3);
		op.rough = (float)(double)d.get("rough", 0.0);
		op.rough_scale = (float)(double)d.get("rough_scale", 1.0);
		op.seed = (uint32_t)(int64_t)d.get("seed", (int64_t)1);
		if (op.op == 3 || op.op == 5 || op.op == 2 || op.op == 6) {
			const PackedFloat32Array ff = d.get("field", PackedFloat32Array());
			op.field.assign(ff.ptr(), ff.ptr() + ff.size());
			const Vector3 fo = d.get("fo", Vector3());
			op.fx0 = fo.x;
			op.fz0 = fo.z;
			op.fnx = (int)d.get("fnx", 0);
			op.fnz = (int)d.get("fnz", 0);
			op.fstep = std::max(1, (int)d.get("fstep", 1));
			const PackedFloat32Array fb = d.get("base", PackedFloat32Array());
			op.base.assign(fb.ptr(), fb.ptr() + fb.size());
		}
		ops.push_back(op);
	}
	// T1b: блоки сетки (block > 0): при приращении — только блоки, чьи узлы задела правка (± 1 узел)
	const int B = (int)q.get("block", 0);

	int lo[3] = { INT_MAX, INT_MAX, INT_MAX }, hi[3] = { INT_MIN, INT_MIN, INT_MIN };
	if (incr) {
		g.d.assign(din.ptr(), din.ptr() + din.size());
		for (const terra::VoxOp &op : ops) {
			int a0[3], a1[3];
			if (terra::voxel_op_nodes(op, g, a0, a1)) {
				for (int c = 0; c < 3; c++) {
					lo[c] = std::min(lo[c], a0[c]);
					hi[c] = std::max(hi[c], a1[c]);
				}
			}
			terra::voxel_apply(op, g);
		}
	} else {
		terra::voxel_density(heights, ops, g);
	}
	// V3 (21.12): тонкий козырёк — верхний слой грунта над воздухом тоньше min_lip у края проёма (в 2 узлах есть столбец,
	// чей верх ниже низа этого слоя) — убрать: тоньше ячейки сетка рисует его дырявым («пила» по краю полуоткрытого
	// тоннеля). Тонкую крышу вдали от края не трогать (её делают нарочно, проба 21.12 03:36).
	const float min_lip = (float)(double)q.get("min_lip", 0.0);
	// 22.12: до неподвижной точки (снятый козырёк открывает соседний) — плотность куска держится готовой между правками
	// и проходит эту чистку при каждой: за один проход результат зависел бы от числа сборок
	// 0.67 (22.12): при приращении чистка идёт только у столбцов, которые задела правка (рамка правок ± 3 узла) и
	// дальше — у тех, что изменила сама чистка: готовая плотность уже прошла её до неподвижной точки, вдали от правки
	// менять нечего. Раньше каждый проход обходил всю решётку.
	int rx0 = 0, rx1 = g.nx, rz0 = 0, rz1 = g.nz;      // столбцы, которые могли измениться (правки + чистка)
	{
		const int NX = g.nx + 1, NY = g.ny + 1, NZ = g.nz + 1;
		if (incr) {
			rx0 = std::max(0, lo[0] - 3);
			rx1 = std::min(NX - 1, hi[0] + 3);
			rz0 = std::max(0, lo[2] - 3);
			rz1 = std::min(NZ - 1, hi[2] + 3);
			if (lo[0] > hi[0]) {                  // правок нет — чистить и сравнивать нечего
				rx0 = rz0 = 0;
				rx1 = rz1 = -1;
			}
		}
		const int need = std::max(1, (int)std::ceil(min_lip / g.cell));
		std::vector<int> tj((size_t)NX * NZ, -1), bj((size_t)NX * NZ, -1);   // верх, низ верхнего слоя (−1 — нет)
		for (int lip_pass = 0; min_lip > 0.0f && lip_pass < 16 && rx1 >= rx0 && rz1 >= rz0; lip_pass++) {
			bool lip_any = false;
			const int sx0 = std::max(0, rx0 - 2), sx1 = std::min(NX - 1, rx1 + 2), sz0 = std::max(0, rz0 - 2), sz1 = std::min(NZ - 1, rz1 + 2);
			for (int k = sz0; k <= sz1; k++) {
				for (int i = sx0; i <= sx1; i++) {
					auto at = [&](int j) { return g.d[((size_t)j * NZ + k) * NX + i]; };
					int j = NY - 1;
					while (j >= 0 && !(at(j) > 0.0f)) j--;
					tj[(size_t)k * NX + i] = j;
					bj[(size_t)k * NX + i] = -1;
					if (j < 0 || j == NY - 1) continue;
					int j1 = j;
					while (j1 >= 0 && at(j1) > 0.0f) j1--;
					bj[(size_t)k * NX + i] = j1;      // −1 — под верхом воздуха нет
				}
			}
			int nx0 = NX, nx1 = -1, nz0 = NZ, nz1 = -1;
			for (int k = rz0; k <= rz1; k++) {
				for (int i = rx0; i <= rx1; i++) {
					const size_t c = (size_t)k * NX + i;
					const int j = tj[c], j1 = bj[c];
					if (j1 < 0 || j - j1 >= need) continue;
					bool edge = false;
					for (int dk = -2; dk <= 2 && !edge; dk++) {
						for (int di = -2; di <= 2 && !edge; di++) {
							const int ii = i + di, kk = k + dk;
							if (ii < 0 || kk < 0 || ii >= NX || kk >= NZ) continue;
							if (tj[(size_t)kk * NX + ii] <= j1) edge = true;    // сосед открыт ниже низа слоя
						}
					}
					if (!edge) continue;
					lip_any = true;
					nx0 = std::min(nx0, i);
					nx1 = std::max(nx1, i);
					nz0 = std::min(nz0, k);
					nz1 = std::max(nz1, k);
					for (int jj = j1 + 1; jj <= j; jj++) {
						float &v = g.d[((size_t)jj * NZ + k) * NX + i];
						v = std::min(v, -0.01f * g.cell);
					}
				}
			}
			if (!lip_any) break;
			// следующий проход — ещё и вокруг снятых козырьков
			rx0 = std::max(0, std::min(rx0, nx0 - 3));
			rx1 = std::min(NX - 1, std::max(rx1, nx1 + 3));
			rz0 = std::max(0, std::min(rz0, nz0 - 3));
			rz1 = std::min(NZ - 1, std::max(rz1, nz1 + 3));
		}
	}
	// V4: каноническая плотность — полоса ±band, сетка int16 (то же хранится на диске и в отмене).
	// 0.67: при приращении к сетке приводятся только изменённые узлы (готовая плотность уже на ней), и заодно
	// получается точная рамка изменённых узлов — по ней пересобираются блоки сетки (и её получает вызывающий).
	{
		const float band = (float)(double)q.get("band", 0.0);
		if (incr) {
			const int NX = g.nx + 1, NY = g.ny + 1, NZ = g.nz + 1;
			const float bs = band > 0.0f ? 32767.0f / band : 0.0f, binv = band > 0.0f ? band / 32767.0f : 0.0f;
			const float *src = din.ptr();
			const unsigned nt = std::max(1u, std::min(8u, std::thread::hardware_concurrency()));
			std::vector<std::array<int, 6>> box(nt, std::array<int, 6>{ INT_MAX, INT_MAX, INT_MAX, INT_MIN, INT_MIN, INT_MIN });
			// блоки сетки, в которых правка изменила узлы (узел задевает ячейки вокруг себя: блоки узлов i − 2 … i + 2: вершина
			// считается по градиентам в узлах своей ячейки) —
			// точнее рамки: у ямы рамка правки верха тянется от дна до края, а менялись только блоки у поверхности
			const int nbb[3] = { B > 0 ? terra::voxel_block_count(g.nx, B) : 0, B > 0 ? terra::voxel_block_count(g.ny, B) : 0,
				B > 0 ? terra::voxel_block_count(g.nz, B) : 0 };
			const size_t nball = (size_t)nbb[0] * nbb[1] * nbb[2];
			std::vector<std::vector<uint8_t>> bmark(nt, std::vector<uint8_t>(nball, 0));
			std::vector<std::thread> th;
			// (только столбцы, которые могли измениться: рамка правок и чистки; без правок сравнивать нечего)
			for (unsigned t = 0; t < nt && rx1 >= rx0 && rz1 >= rz0; t++) {
				th.emplace_back([&, t]() {
					std::array<int, 6> &b = box[t];
					uint8_t *bm = nball ? bmark[t].data() : nullptr;
					for (int j = (int)t; j < NY; j += (int)nt) {
						const int bj0 = B > 0 ? std::min(nbb[1] - 1, std::max(0, j - 2) / B) : 0;
						const int bj1 = B > 0 ? std::min(nbb[1] - 1, std::min(g.ny, j + 2) / B) : 0;
						for (int k = rz0; k <= rz1; k++) {
							const int bk0 = B > 0 ? std::min(nbb[2] - 1, std::max(0, k - 2) / B) : 0;
							const int bk1 = B > 0 ? std::min(nbb[2] - 1, std::min(g.nz, k + 2) / B) : 0;
							float *row = g.d.data() + ((size_t)j * NZ + k) * NX;
							const float *old = src + ((size_t)j * NZ + k) * NX;
							for (int i = rx0; i <= rx1; i++) {
								if (row[i] == old[i]) continue;
								if (band > 0.0f) {
									row[i] = (float)std::lround(std::clamp(row[i], -band, band) * bs) * binv;
									if (row[i] == old[i]) continue;
								}
								b[0] = std::min(b[0], i);
								b[1] = std::min(b[1], j);
								b[2] = std::min(b[2], k);
								b[3] = std::max(b[3], i);
								b[4] = std::max(b[4], j);
								b[5] = std::max(b[5], k);
								if (bm) {
									const int bi0 = std::min(nbb[0] - 1, std::max(0, i - 2) / B);
									const int bi1 = std::min(nbb[0] - 1, std::min(g.nx, i + 2) / B);
									for (int bj = bj0; bj <= bj1; bj++)
										for (int bk = bk0; bk <= bk1; bk++)
											for (int bi = bi0; bi <= bi1; bi++) bm[((size_t)bj * nbb[2] + bk) * nbb[0] + bi] = 1;
								}
							}
						}
					}
				});
			}
			for (auto &x : th) x.join();
			if (nball) {
				PackedInt32Array db;
				for (size_t e = 0; e < nball; e++) {
					bool f = false;
					for (unsigned t = 0; t < nt && !f; t++) f = bmark[t][e] != 0;
					if (f) db.push_back((int)e);
				}
				out["dirty_blocks"] = db;
			}
			for (int c = 0; c < 3; c++) {
				lo[c] = INT_MAX;
				hi[c] = INT_MIN;
			}
			for (unsigned t = 0; t < nt; t++) {
				for (int c = 0; c < 3; c++) {
					lo[c] = std::min(lo[c], box[t][c]);
					hi[c] = std::max(hi[c], box[t][c + 3]);
				}
			}
			const bool any = lo[0] <= hi[0];
			out["lo"] = any ? Vector3i(lo[0], lo[1], lo[2]) : Vector3i(1, 1, 1);
			out["hi"] = any ? Vector3i(hi[0], hi[1], hi[2]) : Vector3i(0, 0, 0);
			// блоки сетки — по рамке, которую дал вызывающий (правка была в прошлом вызове, между ними — сверка полос)
			if (q.has("dirty_lo") && q.has("dirty_hi")) {
				const Vector3i dl = q["dirty_lo"], dh = q["dirty_hi"];
				lo[0] = dl.x;
				lo[1] = dl.y;
				lo[2] = dl.z;
				hi[0] = dh.x;
				hi[1] = dh.y;
				hi[2] = dh.z;
			}
		} else {
			terra::voxel_band(g, band);
		}
	}
	terra::VoxMesh m;
	// маска «верх изменён» — до сетки: по ней сетка пропускает верх, совпадающий с картой высот (skip_top)
	std::vector<float> mask;
	if (!heights.empty()) {
		terra::voxel_top_mask(g, heights, (float)(double)q.get("mask_tol", 0.5 * g.cell), (int)q.get("mask_dilate", 1), mask);
	}
	// V3: верх, который рисует рельеф, — свой (top_heights (nx+1)·(nz+1): высоты тайлов после запекания) и маска дыры
	// в рельефе (top_mask nx·nz: 1 — рельеф вырезан, кусок рисует всё); без них — как было (основа и «верх изменён»)
	const PackedFloat32Array th = q.get("top_heights", PackedFloat32Array());
	const PackedFloat32Array tm = q.get("top_mask", PackedFloat32Array());
	std::vector<float> top_h;
	if ((int64_t)th.size() == (int64_t)(g.nx + 1) * (g.nz + 1) && (int64_t)tm.size() == (int64_t)g.nx * g.nz) {
		top_h.assign(th.ptr(), th.ptr() + th.size());
		mask.assign(tm.ptr(), tm.ptr() + tm.size());
	}
	terra::VoxSkipTop skip;
	const bool skip_top = (bool)q.get("skip_top", false) && !mask.empty();
	if (skip_top) {
		skip.heights = top_h.empty() ? heights.data() : top_h.data();
		skip.mask = mask.data();
		skip.tol = (float)(double)q.get("skip_tol", 0.5 * g.cell);
	}
	if ((bool)q.get("no_mesh", false)) {
	} else if (B > 0) {
		const int nb[3] = { terra::voxel_block_count(g.nx, B), terra::voxel_block_count(g.ny, B), terra::voxel_block_count(g.nz, B) };
		int b0[3] = { 0, 0, 0 }, b1[3] = { nb[0] - 1, nb[1] - 1, nb[2] - 1 };
		const bool all_blocks = !incr || (bool)q.get("block_all", false);
		if (!all_blocks) {
			const int N[3] = { g.nx, g.ny, g.nz };
			for (int c = 0; c < 3; c++) {
				if (lo[c] > hi[c]) {
					b0[c] = 0;
					b1[c] = -1;      // правки мимо куска — блоков нет
					continue;
				}
				// узел изменился → ячейки вокруг него (−1..0) → рёбра с основанием −1..+1; с skip_top — ещё на ячейку:
				// маска расширена на ячейку (её смена задевает соседние столбцы)
				const int e = skip_top ? 3 + (int)q.get("mask_dilate", 1) : 2;   // 0.69: вершина зависит от узлов на шаг дальше ячейки
				const int l = std::max(0, lo[c] - e), h = std::min(N[c], hi[c] + e);
				b0[c] = std::min(nb[c] - 1, l / B);
				b1[c] = std::min(nb[c] - 1, h / B);
			}
		}
		std::vector<int> list;
		if (!all_blocks && q.has("dirty_ids")) {
			// номера блоков от вызывающего (dirty_blocks прошлых вызовов и блоки у рамок сверки полос)
			const PackedInt32Array ids = q["dirty_ids"];
			const int total = nb[0] * nb[1] * nb[2];
			for (int e = 0; e < ids.size(); e++) {
				if (ids[e] >= 0 && ids[e] < total) list.push_back(ids[e]);
			}
		} else {
			for (int bj = b0[1]; bj <= b1[1]; bj++)
				for (int bk = b0[2]; bk <= b1[2]; bk++)
					for (int bi = b0[0]; bi <= b1[0]; bi++) list.push_back((bj * nb[2] + bk) * nb[0] + bi);
		}
		std::vector<terra::VoxMesh> bm(list.size());
		const int nt = std::max(1, std::min((int)list.size(), (int)std::thread::hardware_concurrency()));
		std::vector<std::thread> th;
		for (int t = 0; t < nt; t++) {
			th.emplace_back([&, t]() {
				for (size_t e = t; e < list.size(); e += nt) {
					const int id = list[e];
					const int bi = id % nb[0], bk = (id / nb[0]) % nb[2], bj = id / (nb[0] * nb[2]);
					terra::voxel_mesh_block(g, B, bi, bj, bk, bm[e], skip_top ? &skip : nullptr);
				}
			});
		}
		for (auto &x : th) x.join();
		Array blocks;
		for (size_t e = 0; e < list.size(); e++) {
			const terra::VoxMesh &b = bm[e];
			const int nv = (int)b.pos.size() / 3;
			PackedVector3Array bp, bn;
			bp.resize(nv);
			bn.resize(nv);
			for (int i = 0; i < nv; i++) {
				bp.set(i, Vector3(b.pos[i * 3], b.pos[i * 3 + 1], b.pos[i * 3 + 2]));
				bn.set(i, Vector3(b.nrm[i * 3], b.nrm[i * 3 + 1], b.nrm[i * 3 + 2]));
			}
			PackedInt32Array bx;
			bx.resize((int64_t)b.idx.size());
			if (!b.idx.empty()) memcpy(bx.ptrw(), b.idx.data(), b.idx.size() * sizeof(int32_t));
			Array e3;
			e3.push_back(list[e]);
			e3.push_back(bp);
			e3.push_back(bn);
			e3.push_back(bx);
			blocks.push_back(e3);
		}
		out["blocks"] = blocks;
		out["block_full"] = all_blocks;
		out["block_n"] = Vector3i(nb[0], nb[1], nb[2]);
	} else if (skip_top) {
		// V3: одна сетка с пропуском верха — блок на весь кусок
		terra::voxel_mesh_block(g, std::max(g.nx, std::max(g.ny, g.nz)) + 1, 0, 0, 0, m, &skip);
	} else {
		terra::voxel_mesh(g, m);
	}
	const int nv = (int)m.pos.size() / 3;
	PackedVector3Array pos, nrm;
	pos.resize(nv);
	nrm.resize(nv);
	for (int i = 0; i < nv; i++) {
		pos.set(i, Vector3(m.pos[i * 3], m.pos[i * 3 + 1], m.pos[i * 3 + 2]));
		nrm.set(i, Vector3(m.nrm[i * 3], m.nrm[i * 3 + 1], m.nrm[i * 3 + 2]));
	}
	PackedInt32Array idx;
	idx.resize((int64_t)m.idx.size());
	if (!m.idx.empty()) {
		memcpy(idx.ptrw(), m.idx.data(), m.idx.size() * sizeof(int32_t));
	}
	PackedFloat32Array mk;
	mk.resize((int64_t)mask.size());
	if (!mask.empty()) {
		memcpy(mk.ptrw(), mask.data(), mask.size() * sizeof(float));
	}
	out["pos"] = pos;
	out["nrm"] = nrm;
	out["idx"] = idx;
	out["mask"] = mk;
	if ((bool)q.get("return_density", false)) {
		PackedFloat32Array dd;
		dd.resize((int64_t)g.d.size());
		memcpy(dd.ptrw(), g.d.data(), g.d.size() * sizeof(float));
		out["density"] = dd;
	}
	out["ms"] = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
	return out;
}



// O6: луч по полю плотности куска (density — узлы (cells+1)³ как у voxel_build, без копии): {t, point, normal} или пусто.
// T1b: сетки блоков [[id, pos, nrm, idx], …] (или [pos, nrm, idx]) → одна {pos, nrm, idx} (индексы со сдвигом).
Dictionary TerraCore::voxel_merge(const Array &blocks) const {
	int64_t nv = 0, ni = 0;
	for (int b = 0; b < blocks.size(); b++) {
		const Array e = blocks[b];
		const int o = e.size() == 4 ? 1 : 0;
		nv += ((PackedVector3Array)e[o]).size();
		ni += ((PackedInt32Array)e[o + 2]).size();
	}
	PackedVector3Array pos, nrm;
	PackedInt32Array idx;
	pos.resize(nv);
	nrm.resize(nv);
	idx.resize(ni);
	Vector3 *pp = pos.ptrw(), *np = nrm.ptrw();
	int32_t *ip = idx.ptrw();
	int64_t v0 = 0, i0 = 0;
	for (int b = 0; b < blocks.size(); b++) {
		const Array e = blocks[b];
		const int o = e.size() == 4 ? 1 : 0;
		const PackedVector3Array bp = e[o], bn = e[o + 1];
		const PackedInt32Array bx = e[o + 2];
		if (bp.size() > 0) {
			memcpy(pp + v0, bp.ptr(), bp.size() * sizeof(Vector3));
			memcpy(np + v0, bn.ptr(), std::min(bn.size(), bp.size()) * sizeof(Vector3));
		}
		const int32_t *src = bx.ptr();
		for (int64_t i = 0; i < bx.size(); i++) ip[i0 + i] = src[i] + (int32_t)v0;
		v0 += bp.size();
		i0 += bx.size();
	}
	Dictionary out;
	out["pos"] = pos;
	out["nrm"] = nrm;
	out["idx"] = idx;
	return out;
}

Dictionary TerraCore::voxel_raycast(const PackedFloat32Array &density, const Vector3i &cells, double cell, const Vector3 &from,
		const Vector3 &dir, double max_t) const {
	Dictionary out;
	if ((int64_t)density.size() != (int64_t)(cells.x + 1) * (cells.y + 1) * (cells.z + 1) || dir.length_squared() < 1e-20) {
		return out;
	}
	const Vector3 dn = dir.normalized();
	const float f[3] = { from.x, from.y, from.z }, d[3] = { dn.x, dn.y, dn.z };
	float t, n[3];
	if (terra::voxel_raycast(density.ptr(), cells.x, cells.y, cells.z, (float)cell, f, d, (float)max_t, t, n)) {
		out["t"] = t;
		out["point"] = from + dn * t;
		out["normal"] = Vector3(n[0], n[1], n[2]);
	}
	return out;
}

// V3 (21.12.2026): столбцы плотности (узлы (nx+1)·(ny+1)·(nz+1), j — по y, как VoxGrid) → для каждого столбца узлов:
// top — высота первой смены знака сверху (твёрдое > 0 снизу, воздух сверху; линейно между узлами), NaN — столбец весь
// воздух, верх окна — весь твёрдый; gap — 1, если ниже верха есть воздух (нависание, пещера, тоннель); ceil — высота
// верха самого верхнего воздуха под верхом (низ нависания), NaN — нет; floor — пол под этим воздухом (NaN — воздух до
// низа окна). → {top, ceil, floor (PackedFloat32Array), gap (Byte)}
// V4: плотность куска → int16 (младший байт первым) в полосе ±band; обратно — те же числа, что даёт voxel_build с band.
// V4: плотность → int16 в полосе ±band (2 байта на узел, шаг band / 32767). layer > 0 — число узлов в слое по y
// (nx+1)·(nz+1): значения записываются разностью порядка order вдоль столбца (1 — с узлом ниже, 2 — с линейным
// продолжением двух узлов ниже). У поверхности плотность вдоль столбца почти линейна, вдали — постоянна (±band): такие
// разности — почти одни нули, сжимаются (ZSTD) в разы лучше самих значений. Арифметика — по модулю 2¹⁶: без потерь.
PackedByteArray TerraCore::voxel_pack(const PackedFloat32Array &density, double band, int64_t layer, int order) const {
	PackedByteArray out;
	if (!(band > 0.0)) {
		return out;
	}
	const int64_t n = density.size();
	out.resize(n * 2);
	const float b = (float)band, s = 32767.0f / b;
	const float *d = density.ptr();
	uint8_t *w = out.ptrw();
	if (layer <= 0 || order <= 0 || n % layer != 0) {
		for (int64_t i = 0; i < n; i++) {
			const int16_t v = (int16_t)std::lround(std::clamp(d[i], -b, b) * s);
			memcpy(w + i * 2, &v, 2);
		}
		return out;
	}
	auto q = [&](int64_t i) -> uint16_t { return (uint16_t)(int16_t)std::lround(std::clamp(d[i], -b, b) * s); };
	for (int64_t i = 0; i < n; i++) {
		uint16_t v = q(i);
		if (i >= layer) {
			uint16_t pred = q(i - layer);
			if (order >= 2 && i >= 2 * layer) pred = (uint16_t)(2u * pred - q(i - 2 * layer));
			v = (uint16_t)(v - pred);
		}
		memcpy(w + i * 2, &v, 2);
	}
	return out;
}

PackedFloat32Array TerraCore::voxel_unpack(const PackedByteArray &bytes, double band, int64_t layer, int order) const {
	PackedFloat32Array out;
	if (!(band > 0.0)) {
		return out;
	}
	const int64_t n = bytes.size() / 2;
	out.resize(n);
	const float inv = (float)band / 32767.0f;
	const uint8_t *r = bytes.ptr();
	float *d = out.ptrw();
	if (layer <= 0 || order <= 0 || n % layer != 0) {
		for (int64_t i = 0; i < n; i++) {
			int16_t v;
			memcpy(&v, r + i * 2, 2);
			d[i] = (float)v * inv;
		}
		return out;
	}
	std::vector<uint16_t> qv((size_t)n);
	for (int64_t i = 0; i < n; i++) {
		uint16_t v;
		memcpy(&v, r + i * 2, 2);
		if (i >= layer) {
			uint16_t pred = qv[(size_t)(i - layer)];
			if (order >= 2 && i >= 2 * layer) pred = (uint16_t)(2u * pred - qv[(size_t)(i - 2 * layer)]);
			v = (uint16_t)(v + pred);
		}
		qv[(size_t)i] = v;
		d[i] = (float)(int16_t)v * inv;
	}
	return out;
}

// V4: полоса перекрытия куска — из ядра соседа. У соседних кусков узлы полосы общие; операции, которые смотрят на
// соседние узлы (сглаживание, чистка козырьков), у края решётки дают немного разное — вдоль границы клетки оставалась
// тонкая ступенька. Хозяин столбца — кусок, в чьём ядре он лежит: в dst переносятся столбцы src из прямоугольника
// [lo, hi) (номера узлов мировой решётки шага cell). Высоты, которых у src нет: ниже — грунт (+band), выше — воздух.
// {dst, dst_node: Vector3i (номер узла угла по x, y, z), dst_cells, src, src_node, src_cells, lo: Vector2i,
//  hi: Vector2i, band} → {density, changed}
Dictionary TerraCore::voxel_sync(const Dictionary &q) const {
	Dictionary out;
	PackedFloat32Array dst = q.get("dst", PackedFloat32Array());
	const PackedFloat32Array src = q.get("src", PackedFloat32Array());
	const Vector3i dn = q.get("dst_node", Vector3i()), dc = q.get("dst_cells", Vector3i());
	const Vector3i sn = q.get("src_node", Vector3i()), sc = q.get("src_cells", Vector3i());
	const Vector2i lo = q.get("lo", Vector2i()), hi = q.get("hi", Vector2i());
	const float band = (float)(double)q.get("band", 0.0);
	const int DX = dc.x + 1, DY = dc.y + 1, DZ = dc.z + 1, SX = sc.x + 1, SY = sc.y + 1, SZ = sc.z + 1;
	int64_t changed = 0;
	if ((int64_t)dst.size() != (int64_t)DX * DY * DZ || (int64_t)src.size() != (int64_t)SX * SY * SZ) {
		return out;
	}
	const float *s = src.ptr();
	// чтение — по неизменяемому указателю: запись (ptrw) копирует весь массив (на него ссылается и вызывающий), а в
	// большинстве вызовов сверка ничего не меняет
	const float *dr = static_cast<const PackedFloat32Array &>(dst).ptr();
	float *d = nullptr;
	int bl[3] = { INT_MAX, INT_MAX, INT_MAX }, bh[3] = { INT_MIN, INT_MIN, INT_MIN };   // рамка изменённых узлов dst
	for (int k = 0; k < DZ; k++) {
		const int gz = dn.z + k;
		if (gz < lo.y || gz >= hi.y) continue;
		const int sk = gz - sn.z;
		if (sk < 0 || sk >= SZ) continue;
		for (int i = 0; i < DX; i++) {
			const int gx = dn.x + i;
			if (gx < lo.x || gx >= hi.x) continue;
			const int si = gx - sn.x;
			if (si < 0 || si >= SX) continue;
			for (int j = 0; j < DY; j++) {
				const int sj = dn.y + j - sn.y;
				const float v = sj < 0 ? band : (sj >= SY ? -band : s[((size_t)sj * SZ + sk) * SX + si]);
				const size_t id = ((size_t)j * DZ + k) * DX + i;
				if (dr[id] != v) {
					if (d == nullptr) {
						d = dst.ptrw();
						dr = d;
					}
					d[id] = v;
					changed++;
					bl[0] = std::min(bl[0], i);
					bl[1] = std::min(bl[1], j);
					bl[2] = std::min(bl[2], k);
					bh[0] = std::max(bh[0], i);
					bh[1] = std::max(bh[1], j);
					bh[2] = std::max(bh[2], k);
				}
			}
		}
	}
	out["changed"] = changed;
	if (changed > 0) {
		out["density"] = dst;
		out["lo"] = Vector3i(bl[0], bl[1], bl[2]);
		out["hi"] = Vector3i(bh[0], bh[1], bh[2]);
	}
	return out;
}

// 0.67: где объём несёт то, чего нет в высотах тайлов. По столбцам куска (top, gap — voxel_columns; sx·sz узлов):
//  vol[c] = 1 — под верхом воздух (полость, нависание) или верх узла между отсчётами тайлов (шаг sub узлов, отсчёты —
//           узлы, кратные sub от first) уходит от их билинейной поверхности больше чем на tol м (отвесная стенка,
//           уступ); tol < 0 — только полости;
//  mask[c] — вес 0…1 для правки высотами тайлов: 0 ближе near узлов к такому столбцу, 1 дальше far (между — плавно);
//  count — таких столбцов в прямоугольнике [core_lo, core_hi] (узлы, включительно).
Dictionary TerraCore::voxel_surface_mask(const PackedFloat32Array &top, const PackedByteArray &gap, int sx, int sz, int sub,
		const Vector2i &first, double tol, double near_cells, double far_cells, const Vector2i &core_lo, const Vector2i &core_hi) const {
	Dictionary out;
	if (sx < 2 || sz < 2 || (int64_t)top.size() != (int64_t)sx * sz || gap.size() != top.size()) {
		return out;
	}
	const float *t = top.ptr();
	const uint8_t *g = gap.ptr();
	PackedByteArray vol;
	vol.resize((int64_t)sx * sz);
	uint8_t *v = vol.ptrw();
	const float ftol = (float)tol;
	int64_t count = 0;
	for (int k = 0; k < sz; k++) {
		const int kr = sub > 1 ? ((k - first.y) % sub + sub) % sub : 0;
		const int k0 = k - kr, k1 = kr == 0 ? k0 : k0 + sub;
		for (int i = 0; i < sx; i++) {
			const int64_t c = (int64_t)k * sx + i;
			uint8_t f = g[c] != 0 ? 1 : 0;
			if (!f && ftol >= 0.0f && sub > 1) {
				const int ir = ((i - first.x) % sub + sub) % sub;
				const int a0 = i - ir, a1 = ir == 0 ? a0 : a0 + sub;
				if ((ir != 0 || kr != 0) && a0 >= 0 && k0 >= 0 && a1 < sx && k1 < sz) {
					const float tx = (float)ir / sub, tz = (float)kr / sub;
					const float r = (t[(int64_t)k0 * sx + a0] * (1 - tx) + t[(int64_t)k0 * sx + a1] * tx) * (1 - tz) +
							(t[(int64_t)k1 * sx + a0] * (1 - tx) + t[(int64_t)k1 * sx + a1] * tx) * tz;
					if (std::fabs(t[c] - r) > ftol) f = 1;       // NaN — не считается
				}
			} else if (!f && ftol >= 0.0f) {
				// sub = 1: перепад верха между соседними узлами больше 3 ячеек (tol тут — в ячейках не задаётся)
				if ((i + 1 < sx && std::fabs(t[c] - t[c + 1]) > ftol) || (k + 1 < sz && std::fabs(t[c] - t[c + sx]) > ftol)) f = 1;
			}
			v[c] = f;
			if (f && i >= core_lo.x && i <= core_hi.x && k >= core_lo.y && k <= core_hi.y) count++;
		}
	}
	// расстояние до таких столбцов, узлов: два прохода (по стороне 1, по диагонали 1.4)
	std::vector<float> dist((size_t)sx * sz);
	for (int64_t c = 0; c < (int64_t)sx * sz; c++) dist[c] = v[c] ? 0.0f : 1.0e6f;
	for (int k = 0; k < sz; k++) {
		for (int i = 0; i < sx; i++) {
			const size_t c = (size_t)k * sx + i;
			float d = dist[c];
			if (i > 0) d = std::min(d, dist[c - 1] + 1.0f);
			if (k > 0) {
				d = std::min(d, dist[c - sx] + 1.0f);
				if (i > 0) d = std::min(d, dist[c - sx - 1] + 1.4f);
				if (i < sx - 1) d = std::min(d, dist[c - sx + 1] + 1.4f);
			}
			dist[c] = d;
		}
	}
	for (int k = sz - 1; k >= 0; k--) {
		for (int i = sx - 1; i >= 0; i--) {
			const size_t c = (size_t)k * sx + i;
			float d = dist[c];
			if (i < sx - 1) d = std::min(d, dist[c + 1] + 1.0f);
			if (k < sz - 1) {
				d = std::min(d, dist[c + sx] + 1.0f);
				if (i < sx - 1) d = std::min(d, dist[c + sx + 1] + 1.4f);
				if (i > 0) d = std::min(d, dist[c + sx - 1] + 1.4f);
			}
			dist[c] = d;
		}
	}
	PackedFloat32Array mask;
	mask.resize((int64_t)sx * sz);
	float *m = mask.ptrw();
	const float n0 = (float)near_cells, n1 = std::max((float)far_cells, n0 + 1e-3f);
	for (int64_t c = 0; c < (int64_t)sx * sz; c++) {
		const float x = std::clamp((dist[c] - n0) / (n1 - n0), 0.0f, 1.0f);
		m[c] = x * x * (3.0f - 2.0f * x);
	}
	out["vol"] = vol;
	out["mask"] = mask;
	out["count"] = count;
	return out;
}

// Столбцы, чей верх между отсчётами тайлов уходит от их билинейной поверхности больше чем на tol (отсчёт a по x —
// узел решётки first.x + a·sub); при sub = 1 — перепад верха к соседнему узлу (+x, +z) больше tol. Что под верхом
// (полость), не важно: это свойство самой верхней поверхности. → байты sx·sz (1 — такой столбец).
PackedByteArray TerraCore::voxel_top_dev(const PackedFloat32Array &top, int sx, int sz, int sub, const Vector2i &first, double tol) const {
	PackedByteArray out;
	if (sx < 2 || sz < 2 || sub < 1 || (int64_t)top.size() != (int64_t)sx * sz) {
		return out;
	}
	out.resize((int64_t)sx * sz);
	uint8_t *v = out.ptrw();
	const float *t = top.ptr();
	const float ftol = (float)tol;
	for (int k = 0; k < sz; k++) {
		const int kr = ((k - first.y) % sub + sub) % sub;
		const int k0 = k - kr, k1 = kr == 0 ? k0 : k0 + sub;
		for (int i = 0; i < sx; i++) {
			const int64_t c = (int64_t)k * sx + i;
			uint8_t f = 0;
			if (sub > 1) {
				const int ir = ((i - first.x) % sub + sub) % sub;
				const int a0 = i - ir, a1 = ir == 0 ? a0 : a0 + sub;
				if ((ir != 0 || kr != 0) && a0 >= 0 && k0 >= 0 && a1 < sx && k1 < sz) {
					const float tx = (float)ir / sub, tz = (float)kr / sub;
					const float r = (t[(int64_t)k0 * sx + a0] * (1 - tx) + t[(int64_t)k0 * sx + a1] * tx) * (1 - tz) +
							(t[(int64_t)k1 * sx + a0] * (1 - tx) + t[(int64_t)k1 * sx + a1] * tx) * tz;
					if (std::fabs(t[c] - r) > ftol) f = 1;       // NaN — не считается
				}
			} else if ((i + 1 < sx && std::fabs(t[c] - t[c + 1]) > ftol) || (k + 1 < sz && std::fabs(t[c] - t[c + sx]) > ftol)) {
				f = 1;
			}
			v[c] = f;
		}
	}
	return out;
}

// Отсчёты тайлов, закрытые для сглаживания счётом тайлов (кисть «Сгладить», среднее 3×3 отсчётов): отсчёт закрыт,
// если в одном из четырёх его квадратов отсчётов (± sub узлов по x и z) есть столбец vol — тогда между ним и
// соседним отсчётом верх объёма несёт то, чего в высотах нет (отвесная стенка), и среднее через это место —
// не сглаживание, а перенос высоты с другой стороны стенки. vol — из voxel_top_dev.
//  → {tl: байты tnx×tnz (1 — закрыт), tn: Vector2i(tnx, tnz), tidx: номера закрытых отсчётов (b·tnx + a),
//     mask: по узлам решётки 0…1 — билинейно между отсчётами (1 — все отсчёты вокруг открыты), inv: 1 − mask,
//     count: закрытых}.
// Отсчёт a по x — узел решётки first.x + a·sub.
Dictionary TerraCore::voxel_tile_lock(const PackedByteArray &vol, int sx, int sz, int sub, const Vector2i &first) const {
	Dictionary out;
	if (sx < 2 || sz < 2 || sub < 1 || (int64_t)vol.size() != (int64_t)sx * sz || first.x < 0 || first.y < 0 ||
			first.x >= sx || first.y >= sz) {
		return out;
	}
	const uint8_t *v = vol.ptr();
	// сумма по прямоугольнику — таблица накопленных сумм
	std::vector<int32_t> sat((size_t)(sx + 1) * (sz + 1), 0);
	for (int k = 0; k < sz; k++) {
		int32_t row = 0;
		for (int i = 0; i < sx; i++) {
			row += v[(size_t)k * sx + i] ? 1 : 0;
			sat[(size_t)(k + 1) * (sx + 1) + i + 1] = sat[(size_t)k * (sx + 1) + i + 1] + row;
		}
	}
	auto cnt = [&](int i0, int k0, int i1, int k1) -> int32_t {
		i0 = std::max(i0, 0); k0 = std::max(k0, 0); i1 = std::min(i1, sx - 1); k1 = std::min(k1, sz - 1);
		if (i0 > i1 || k0 > k1) return 0;
		return sat[(size_t)(k1 + 1) * (sx + 1) + i1 + 1] - sat[(size_t)k0 * (sx + 1) + i1 + 1] -
				sat[(size_t)(k1 + 1) * (sx + 1) + i0] + sat[(size_t)k0 * (sx + 1) + i0];
	};
	const int tnx = (sx - 1 - first.x) / sub + 1, tnz = (sz - 1 - first.y) / sub + 1;
	PackedByteArray tl;
	tl.resize((int64_t)tnx * tnz);
	uint8_t *l = tl.ptrw();
	PackedInt32Array tidx;
	for (int b = 0; b < tnz; b++) {
		const int k = first.y + b * sub;
		for (int a = 0; a < tnx; a++) {
			const int i = first.x + a * sub;
			const uint8_t f = cnt(i - sub, k - sub, i + sub, k + sub) > 0 ? 1 : 0;
			l[(size_t)b * tnx + a] = f;
			if (f) tidx.push_back(b * tnx + a);
		}
	}
	PackedFloat32Array mask, inv;
	mask.resize((int64_t)sx * sz);
	inv.resize((int64_t)sx * sz);
	float *m = mask.ptrw();
	float *mi = inv.ptrw();
	for (int k = 0; k < sz; k++) {
		const float fb = (float)(k - first.y) / sub;
		const int b0 = std::clamp((int)std::floor(fb), 0, tnz - 1), b1 = std::min(b0 + 1, tnz - 1);
		const float tz = std::clamp(fb - b0, 0.0f, 1.0f);
		for (int i = 0; i < sx; i++) {
			const float fa = (float)(i - first.x) / sub;
			const int a0 = std::clamp((int)std::floor(fa), 0, tnx - 1), a1 = std::min(a0 + 1, tnx - 1);
			const float tx = std::clamp(fa - a0, 0.0f, 1.0f);
			const float w = ((1 - l[(size_t)b0 * tnx + a0]) * (1 - tx) + (1 - l[(size_t)b0 * tnx + a1]) * tx) * (1 - tz) +
					((1 - l[(size_t)b1 * tnx + a0]) * (1 - tx) + (1 - l[(size_t)b1 * tnx + a1]) * tx) * tz;
			m[(size_t)k * sx + i] = w;
			mi[(size_t)k * sx + i] = 1.0f - w;
		}
	}
	out["tl"] = tl;
	out["tn"] = Vector2i(tnx, tnz);
	out["tidx"] = tidx;
	out["mask"] = mask;
	out["inv"] = inv;
	out["count"] = (int64_t)tidx.size();
	return out;
}

// Лист полости — пол (kind 0: грунт снизу, воздух сверху, и над этим воздухом есть грунт — не верх земли) или потолок
// (kind 1: воздух снизу, грунт сверху): на столбец — высота перехода такого вида, ближайшего к ref_y, не дальше
// max_dist (NaN — нет). → {sheet: (nx+1)·(nz+1) высот, core: то же в узлах ядра клетки (apron … cells − apron,
// построчно, (cells.x − 2·apron + 1) в строке), count: столбцов с листом в ядре}.
Dictionary TerraCore::voxel_sheet(const PackedFloat32Array &density, const Vector3i &cells, double cell, double origin_y, int kind,
		double ref_y, double max_dist, int apron) const {
	Dictionary out;
	const int NX = cells.x + 1, NY = cells.y + 1, NZ = cells.z + 1;
	if (cells.x < 1 || cells.y < 1 || cells.z < 1 || (int64_t)density.size() != (int64_t)NX * NY * NZ || apron < 0 ||
			cells.x - 2 * apron < 1 || cells.z - 2 * apron < 1) {
		return out;
	}
	const float *d = density.ptr();
	const float nanv = std::numeric_limits<float>::quiet_NaN();
	PackedFloat32Array sheet;
	sheet.resize((int64_t)NX * NZ);
	float *sh = sheet.ptrw();
	for (int k = 0; k < NZ; k++) {
		for (int i = 0; i < NX; i++) {
			auto D = [&](int j) -> float { return d[((size_t)j * NZ + k) * NX + i]; };
			int jtop = NY - 1;
			while (jtop >= 0 && !(D(jtop) > 0.0f)) jtop--;      // верхний узел грунта столбца
			float best = nanv, bd = (float)max_dist;
			for (int j = 0; j < NY - 1; j++) {
				const float a = D(j), b = D(j + 1);
				const bool fl = a > 0.0f && !(b > 0.0f), ce = !(a > 0.0f) && b > 0.0f;
				if (kind == 0 ? !(fl && j < jtop) : !ce) continue;
				const float y = (float)origin_y + ((float)j + a / (a - b)) * (float)cell;
				const float dist = std::fabs(y - (float)ref_y);
				if (dist <= bd) {
					bd = dist;
					best = y;
				}
			}
			sh[(size_t)k * NX + i] = best;
		}
	}
	const int cw = cells.x - 2 * apron + 1, chh = cells.z - 2 * apron + 1;
	PackedFloat32Array core;
	core.resize((int64_t)cw * chh);
	float *co = core.ptrw();
	int64_t count = 0;
	for (int k = 0; k < chh; k++) {
		for (int i = 0; i < cw; i++) {
			const float v = sh[(size_t)(k + apron) * NX + i + apron];
			co[(size_t)k * cw + i] = v;
			if (v == v) count++;
		}
	}
	out["sheet"] = sheet;
	out["core"] = core;
	out["count"] = count;
	return out;
}

// Разница высот листа после кисти: after — узлы ядра клетки (как core у voxel_sheet), sheet — лист по всей решётке.
// → поле (nx+1)·(nz+1): after − sheet в ядре (меньше 0.1 мм — NaN), вне ядра NaN; в out_range — (min, max, число).
PackedFloat32Array TerraCore::voxel_sheet_delta(const PackedFloat32Array &sheet, const Vector3i &cells, int apron,
		const PackedFloat32Array &after) const {
	PackedFloat32Array out;
	const int NX = cells.x + 1, NZ = cells.z + 1;
	const int cw = cells.x - 2 * apron + 1, chh = cells.z - 2 * apron + 1;
	if (cw < 1 || chh < 1 || (int64_t)sheet.size() != (int64_t)NX * NZ || (int64_t)after.size() != (int64_t)cw * chh) {
		return out;
	}
	out.resize((int64_t)NX * NZ);
	float *o = out.ptrw();
	const float *s = sheet.ptr(), *a = after.ptr();
	const float nanv = std::numeric_limits<float>::quiet_NaN();
	for (int64_t c = 0; c < (int64_t)NX * NZ; c++) o[c] = nanv;
	for (int k = 0; k < chh; k++) {
		for (int i = 0; i < cw; i++) {
			const size_t c = (size_t)(k + apron) * NX + i + apron;
			const float dv = a[(size_t)k * cw + i] - s[c];
			if (dv == dv && std::fabs(dv) > 1.0e-4f) o[c] = dv;
		}
	}
	return out;
}

// Закрытые отсчёты куска (tl, tn — из voxel_tile_lock; g0 — номер первого отсчёта в мире) — в байты тайла n×n,
// у которого первый отсчёт tile_g0 (пустой массив создаётся, если есть что писать). Отсчёт на крае тайла попадает
// во все тайлы, где он есть, — вызывающий перебирает их.
PackedByteArray TerraCore::voxel_lock_write(const PackedByteArray &tile, int n, const Vector2i &tile_g0, const PackedByteArray &tl,
		const Vector2i &tn, const Vector2i &g0) const {
	PackedByteArray out = tile;
	if (n < 2 || tn.x < 1 || tn.y < 1 || (int64_t)tl.size() != (int64_t)tn.x * tn.y ||
			(out.size() != 0 && (int64_t)out.size() != (int64_t)n * n)) {
		return out;
	}
	const uint8_t *l = tl.ptr();
	uint8_t *o = nullptr;
	for (int b = 0; b < tn.y; b++) {
		const int64_t lj = (int64_t)g0.y + b - tile_g0.y;
		if (lj < 0 || lj >= n) continue;
		for (int a = 0; a < tn.x; a++) {
			const int64_t li = (int64_t)g0.x + a - tile_g0.x;
			if (li < 0 || li >= n || !l[(size_t)b * tn.x + a]) continue;
			if (!o) {
				if (out.size() == 0) {
					out.resize((int64_t)n * n);
					std::memset(out.ptrw(), 0, (size_t)n * n);
				}
				o = out.ptrw();
			}
			o[(size_t)lj * n + li] = 1;
		}
	}
	return out;
}

// V4: решётка куска растёт по высоте — add_lo слоёв снизу, add_hi сверху. Столбец продолжается линейно (на ячейку
// дальше от поверхности — на ячейку больше по модулю) до полосы ±band: то же, что дала бы плотность-расстояние.
PackedFloat32Array TerraCore::voxel_grow(const PackedFloat32Array &density, const Vector3i &cells, int add_lo, int add_hi,
		double cell, double band) const {
	const int NX = cells.x + 1, NY = cells.y + 1, NZ = cells.z + 1;
	PackedFloat32Array out;
	if ((int64_t)density.size() != (int64_t)NX * NY * NZ || add_lo < 0 || add_hi < 0) {
		return out;
	}
	const size_t layer = (size_t)NX * NZ;
	out.resize((int64_t)layer * (NY + add_lo + add_hi));
	const float *d = density.ptr();
	float *o = out.ptrw();
	const float h = (float)cell, b = (float)band;
	const float qs = 32767.0f / b, qi = b / 32767.0f;      // на ту же сетку int16, что у voxel_band
	auto ext = [&](float v, float k) -> float {
		const float x = v > 0.0f ? std::min(b, v + k) : std::max(-b, v - k);
		return (float)std::lround(x * qs) * qi;
	};
	memcpy(o + layer * add_lo, d, layer * NY * sizeof(float));
	for (int r = 0; r < add_lo; r++) {
		const float k = (float)(add_lo - r) * h;
		float *row = o + layer * r;
		for (size_t e = 0; e < layer; e++) row[e] = ext(d[e], k);
	}
	const float *top = d + layer * (NY - 1);
	for (int r = 0; r < add_hi; r++) {
		const float k = (float)(r + 1) * h;
		float *row = o + layer * (NY + add_lo + r);
		for (size_t e = 0; e < layer; e++) row[e] = ext(top[e], k);
	}
	return out;
}

Dictionary TerraCore::voxel_columns(const PackedFloat32Array &density, const Vector3i &cells, double cell, double origin_y,
		const Dictionary &prev, const Vector2i &rect_lo, const Vector2i &rect_hi) const {
	Dictionary out;
	const int nx = cells.x, ny = cells.y, nz = cells.z;
	const int64_t sx = nx + 1, sz = nz + 1;
	if (nx < 1 || ny < 1 || nz < 1 || (int64_t)density.size() != sx * (ny + 1) * sz) {
		return out;
	}
	const float *d = density.ptr();
	PackedFloat32Array top, ceil_y, floor_y;
	PackedByteArray gap;
	// 0.67: prev — столбцы прошлой плотности: пересчитываются только столбцы рамки [rect_lo, rect_hi] (узлы x, z),
	// остальные берутся как есть. Полный обход решётки — 5 мс на кусок (замер 22.12), а кисть меняет малую часть.
	int64_t i0 = 0, i1 = sx - 1, k0 = 0, k1 = sz - 1;
	bool partial = false;
	if (prev.has("top") && prev.has("gap")) {
		top = prev["top"];
		ceil_y = prev.get("ceil", PackedFloat32Array());
		floor_y = prev.get("floor", PackedFloat32Array());
		gap = prev["gap"];
		partial = top.size() == sx * sz && ceil_y.size() == sx * sz && floor_y.size() == sx * sz && gap.size() == sx * sz;
	}
	if (partial) {
		i0 = std::max<int64_t>(0, rect_lo.x);
		k0 = std::max<int64_t>(0, rect_lo.y);
		i1 = std::min<int64_t>(sx - 1, rect_hi.x);
		k1 = std::min<int64_t>(sz - 1, rect_hi.y);
	} else {
		top.resize(sx * sz);
		ceil_y.resize(sx * sz);
		floor_y.resize(sx * sz);
		gap.resize(sx * sz);
	}
	const float qnan = std::numeric_limits<float>::quiet_NaN();
	for (int64_t k = k0; k <= k1; k++) {
		for (int64_t i = i0; i <= i1; i++) {
			const int64_t c = k * sx + i;
			auto at = [&](int j) { return d[((int64_t)j * sz + k) * sx + i]; };
			float t = qnan, cy = qnan;
			uint8_t g = 0;
			int j = ny;
			if (at(ny) > 0.0f) {
				t = (float)(origin_y + ny * cell);
			} else {
				while (j > 0 && !(at(j - 1) > 0.0f)) j--;
				if (j > 0) {
					const float a = at(j - 1), b = at(j);   // a > 0 ≥ b
					t = (float)(origin_y + ((j - 1) + a / (a - b)) * cell);
				}
				j = j - 1;
			}
			// под верхом: первый воздух сверху вниз; под ним — пол (первое твёрдое ниже воздуха)
			float fl = qnan;
			if (!std::isnan(t)) {
				for (int jj = j; jj >= 0; jj--) {
					if (!(at(jj) > 0.0f)) {
						g = 1;
						const float a = at(jj + 1 <= ny ? jj + 1 : jj), b = at(jj);
						cy = (a > 0.0f) ? (float)(origin_y + (jj + b / (b - a)) * cell) : (float)(origin_y + jj * cell);
						int q = jj;
						while (q > 0 && !(at(q - 1) > 0.0f)) q--;
						if (q > 0) {
							const float a2 = at(q - 1), b2 = at(q);   // a2 > 0 ≥ b2
							fl = (float)(origin_y + ((q - 1) + a2 / (a2 - b2)) * cell);
						}
						break;
					}
				}
			}
			top.set(c, t);
			ceil_y.set(c, cy);
			floor_y.set(c, fl);
			gap.set(c, g);
		}
	}
	out["top"] = top;
	out["ceil"] = ceil_y;
	out["floor"] = floor_y;
	out["gap"] = gap;
	out["ltop"] = origin_y + cells.y * cell;      // верх решётки, при котором считаны столбцы: top = ltop — столбец залит до верха
	return out;
}





// Луч по треугольной сетке (pos, idx): {t, point, normal} ближайшего попадания или пусто.



// VP10: карточки листвы по форме — атлас 2×2 (RGBA8 w × h, клетки — четверти): {cut (альфа 0..255), margin (доля
// клетки)} → {quad: PackedFloat32Array 32 (вариант × 4 угла s, t), area: 4 (доля площади клетки), cover: 4 (закрыто)}.


// V7 / V8: карта нормалей атласа листьев / хвои (RGBA8 того же размера): {dome, vein, radius}.


// SB1: поле фазы зыби с рефракцией (surf_phase.h); params - SurfPhase.solve: cell, x0, z0, omega, dir x, z, iters,
// p_iters, tol, h_wet, h_min, kr_min, kr_max, blur, h_ref (глубина моря). {s, kr, gx, gz, iters}
Dictionary TerraCore::surf_phase(const PackedFloat32Array &depth, int n, const PackedFloat64Array &params) const {
	Dictionary d;
	ERR_FAIL_COND_V(n < 2 || depth.size() != (int64_t)n * n || params.size() < 15, d);
	const double *a = params.ptr();
	terra::SurfPhaseParams p;
	p.cell = a[0];
	p.x0 = a[1];
	p.z0 = a[2];
	p.omega = a[3];
	p.dx = a[4];
	p.dz = a[5];
	p.iters = (int)a[6];
	p.p_iters = (int)a[7];
	p.tol = a[8];
	p.h_wet = a[9];
	p.h_min = a[10];
	p.kr_min = a[11];
	p.kr_max = a[12];
	p.blur = (int)a[13];
	p.h_ref = a[14];
	terra::SurfPhaseOut o = terra::surf_phase(depth.ptr(), n, p);
	const std::vector<float> *src[4] = { &o.s, &o.kr, &o.gx, &o.gz };
	const char *names[4] = { "s", "kr", "gx", "gz" };
	for (int c = 0; c < 4; c++) {
		PackedFloat32Array arr;
		arr.resize((int64_t)src[c]->size());
		std::memcpy(arr.ptrw(), src[c]->data(), src[c]->size() * sizeof(float));
		d[names[c]] = arr;
	}
	d["iters"] = o.iters;
	return d;
}
