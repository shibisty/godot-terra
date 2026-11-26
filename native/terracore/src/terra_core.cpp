#include "terra_core.h"

#include "brush.h"
#include "cdlod.h"
#include "fields.h"
#include "surface_tex.h"
#include "zones.h"
#include "areas.h"
#include "relief_image.h"
#include "material_lab.h"
#include "plant_lab.h"
#include "rock_lab.h"
#include "plant_voxels.h"
#include "card_shape.h"
#include "volume.h"
#include "sdf_mesh.h"
#include "voxel_chunk.h"
#include "texture_stats.h"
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
#include "cave.h"
#include "speleo.h"
#include "tile_codec.h"
#include "surf_phase.h"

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
	ClassDB::bind_method(D_METHOD("brush_apply", "tiles", "coords", "n", "params", "stamp"), &TerraCore::brush_apply);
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
	ClassDB::bind_method(D_METHOD("material_bake", "recipe", "gutter"), &TerraCore::material_bake);
	ClassDB::bind_method(D_METHOD("volume_bake", "params"), &TerraCore::volume_bake);
	ClassDB::bind_method(D_METHOD("sdf_mesh_lines", "lines", "params"), &TerraCore::sdf_mesh_lines);
	ClassDB::bind_method(D_METHOD("voxel_build", "params"), &TerraCore::voxel_build);
	ClassDB::bind_method(D_METHOD("voxel_merge", "blocks"), &TerraCore::voxel_merge);
	ClassDB::bind_method(D_METHOD("mesh_raycast", "pos", "idx", "from", "dir", "max_t"), &TerraCore::mesh_raycast);
	ClassDB::bind_method(D_METHOD("voxel_raycast", "density", "cells", "cell", "from", "dir", "max_t"), &TerraCore::voxel_raycast);
	ClassDB::bind_method(D_METHOD("material_compose", "tiles", "res", "gutter", "ix0", "iz0", "cells_x", "cells_z", "step", "seed", "mode", "sun_az", "sun_el"), &TerraCore::material_compose);
	ClassDB::bind_method(D_METHOD("material_view", "meso", "micro", "params"), &TerraCore::material_view);
	ClassDB::bind_method(D_METHOD("rgba_swap_ba", "rgba"), &TerraCore::rgba_swap_ba);
	ClassDB::bind_method(D_METHOD("stretch_offsets", "rgba", "size", "cells", "gutter", "height_texels", "reach"), &TerraCore::stretch_offsets);
	ClassDB::bind_method(D_METHOD("texture_stats", "data", "w", "h", "params"), &TerraCore::texture_stats);
	ClassDB::bind_method(D_METHOD("material_probe", "recipe", "params"), &TerraCore::material_probe);
	ClassDB::bind_method(D_METHOD("material_probe_batch", "recipes", "params"), &TerraCore::material_probe_batch);
	ClassDB::bind_method(D_METHOD("plant_generate", "params"), &TerraCore::plant_generate);
	ClassDB::bind_method(D_METHOD("rock_generate", "params"), &TerraCore::rock_generate);
	ClassDB::bind_method(D_METHOD("plant_voxelize", "params"), &TerraCore::plant_voxelize);
	ClassDB::bind_method(D_METHOD("plant_needle_card", "w", "h", "needles", "spread", "sprays", "color", "seed"), &TerraCore::plant_needle_card);
	ClassDB::bind_method(D_METHOD("plant_leaf_card", "w", "h", "cluster", "aspect", "tip", "serration", "color", "seed"),
			&TerraCore::plant_leaf_card);
	ClassDB::bind_method(D_METHOD("plant_leaf_card_ex", "w", "h", "shape"), &TerraCore::plant_leaf_card_ex);
	ClassDB::bind_method(D_METHOD("plant_card_normal", "rgba", "w", "h", "params"), &TerraCore::plant_card_normal);
	ClassDB::bind_method(D_METHOD("plant_card_quads", "rgba", "w", "h", "params"), &TerraCore::plant_card_quads);
	ClassDB::bind_method(D_METHOD("plant_flower_card", "w", "h", "shape"), &TerraCore::plant_flower_card);
	ClassDB::bind_method(D_METHOD("plant_sprite_card", "w", "h", "sprites", "cluster", "layout", "seed"),
			&TerraCore::plant_sprite_card);
	ClassDB::bind_method(D_METHOD("material_tile_index", "ix", "iz", "seed"), &TerraCore::material_tile_index);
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
	ClassDB::bind_method(D_METHOD("surface_texture", "kind", "size", "seed"), &TerraCore::surface_texture);
	ClassDB::bind_method(D_METHOD("adjust_hsv", "rgba", "hue_deg", "sat", "val"), &TerraCore::adjust_hsv);
	ClassDB::bind_method(D_METHOD("generate_heights", "params", "gx0", "gz0", "n", "spacing"), &TerraCore::generate_heights);
	ClassDB::bind_method(D_METHOD("spectral_field", "params"), &TerraCore::spectral_field);
	ClassDB::bind_method(D_METHOD("micro_relief", "heights", "w", "h", "params"), &TerraCore::micro_relief);
	ClassDB::bind_method(D_METHOD("snow_cover", "heights", "w", "h", "params"), &TerraCore::snow_cover);
	ClassDB::bind_method(D_METHOD("fault_apply", "heights", "w", "h", "params"), &TerraCore::fault_apply);
	ClassDB::bind_method(D_METHOD("volcano_apply", "heights", "w", "h", "params"), &TerraCore::volcano_apply);
	ClassDB::bind_method(D_METHOD("karst_surface", "heights", "w", "h", "params"), &TerraCore::karst_surface);
	ClassDB::bind_method(D_METHOD("cave_network", "heights", "w", "h", "params"), &TerraCore::cave_network);
	ClassDB::bind_method(D_METHOD("lava_tube", "heights", "w", "h", "params"), &TerraCore::lava_tube);
	ClassDB::bind_method(D_METHOD("speleothems", "density", "cells", "cell", "params"), &TerraCore::speleothems);
	ClassDB::bind_method(D_METHOD("surf_phase", "depth", "n", "params"), &TerraCore::surf_phase);
}

String TerraCore::version() const {
	return "terracore 0.58 (ось побега одна на всех LOD)";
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

static Dictionary cave_dict(const terra::CaveResult &r) {
	// segs: ax, ay, az, bx, by, bz, r, kind; spheres: x, y, z, r, kind
	PackedFloat32Array segs, sph;
	segs.resize((int64_t)r.segs.size() * 8);
	for (size_t i = 0; i < r.segs.size(); i++) {
		const terra::CaveSeg &s = r.segs[i];
		float *o = segs.ptrw() + i * 8;
		o[0] = s.a[0];
		o[1] = s.a[1];
		o[2] = s.a[2];
		o[3] = s.b[0];
		o[4] = s.b[1];
		o[5] = s.b[2];
		o[6] = s.r;
		o[7] = (float)s.kind;
	}
	sph.resize((int64_t)r.spheres.size() * 5);
	for (size_t i = 0; i < r.spheres.size(); i++) {
		const terra::CaveSphere &s = r.spheres[i];
		float *o = sph.ptrw() + i * 5;
		o[0] = s.c[0];
		o[1] = s.c[1];
		o[2] = s.c[2];
		o[3] = s.r;
		o[4] = (float)s.kind;
	}
	Dictionary d;
	d["segs"] = segs;
	d["spheres"] = sph;
	d["base"] = r.base;
	d["spring"] = Vector3(r.spring[0], r.spring[1], r.spring[2]);
	d["length"] = r.length;
	d["inlets"] = r.inlets;
	PackedByteArray lv;
	lv.resize((int64_t)r.seg_level.size());
	for (size_t i = 0; i < r.seg_level.size(); i++) {
		lv.set((int64_t)i, r.seg_level[i]);
	}
	d["seg_level"] = lv;
	PackedFloat32Array bs;
	for (float b : r.bases) {
		bs.push_back(b);
	}
	d["bases"] = bs;
	PackedVector3Array sp;
	for (size_t i = 0; i + 2 < r.springs.size(); i += 3) {
		sp.push_back(Vector3(r.springs[i], r.springs[i + 1], r.springs[i + 2]));
	}
	d["springs"] = sp;
	return d;
}

Dictionary TerraCore::karst_surface(const PackedFloat32Array &heights, int w, int h, const Dictionary &d) const {
	// карст (cave.h): cell, origin_x, origin_z, density (на км²), r_min, r_max, depth_k, uvala, polje_r, polje_x,
	// polje_z, polje_depth, polje_dir, seed, weight (W×H 0..1) → {heights, dolines: x, z, r, глубина …}
	Dictionary out;
	ERR_FAIL_COND_V(w < 3 || h < 3 || heights.size() != (int64_t)w * h, out);
	terra::KarstParams p;
	auto f = [&](const char *key, float &v) {
		if (d.has(key)) {
			v = (float)(double)d[key];
		}
	};
	p.cell = d.get("cell", p.cell);
	p.origin_x = d.get("origin_x", 0.0);
	p.origin_z = d.get("origin_z", 0.0);
	f("density", p.density);
	f("r_min", p.r_min);
	f("r_max", p.r_max);
	f("depth_k", p.depth_k);
	f("uvala", p.uvala);
	f("polje_r", p.polje_r);
	f("polje_x", p.polje_x);
	f("polje_z", p.polje_z);
	f("polje_depth", p.polje_depth);
	f("polje_dir", p.polje_dir);
	p.seed = (uint32_t)(int64_t)d.get("seed", 1);
	const PackedFloat32Array wt = d.get("weight", PackedFloat32Array());
	if (wt.size() == (int64_t)w * h) {
		p.weight = wt.ptr();
	}
	PackedFloat32Array hs;
	hs.resize((int64_t)w * h);
	std::vector<terra::Doline> dl;
	terra::karst_surface(heights.ptr(), w, h, p, hs.ptrw(), dl);
	PackedFloat32Array da;
	da.resize((int64_t)dl.size() * 4);
	for (size_t i = 0; i < dl.size(); i++) {
		da.set((int64_t)i * 4, dl[i].x);
		da.set((int64_t)i * 4 + 1, dl[i].z);
		da.set((int64_t)i * 4 + 2, dl[i].r);
		da.set((int64_t)i * 4 + 3, dl[i].depth);
	}
	out["heights"] = hs;
	out["dolines"] = da;
	return out;
}

Dictionary TerraCore::cave_network(const PackedFloat32Array &heights, int w, int h, const Dictionary &d) const {
	// пещера (cave.h): cell, origin_x, origin_z, type (branch | maze), js, joint_dir, joint_angle, bed, dip, dip_dir,
	// roof, depth, r_min, r_max, chambers, meander, maze_keep, maze_r, levels, level_drop, open_inlets, open_spring, spring (Vector2, мир),
	// inlets (PackedFloat32Array x, z, вес …), auto_inlets, margin, seed → {segs, spheres, base, spring, length, inlets,
	// seg_level (ярус отрезка), bases (уровни воды ярусов), springs (устья)}
	ERR_FAIL_COND_V(w < 3 || h < 3 || heights.size() != (int64_t)w * h, Dictionary());
	terra::CaveParams p;
	auto f = [&](const char *key, float &v) {
		if (d.has(key)) {
			v = (float)(double)d[key];
		}
	};
	p.cell = d.get("cell", p.cell);
	p.origin_x = d.get("origin_x", 0.0);
	p.origin_z = d.get("origin_z", 0.0);
	p.type = String(d.get("type", "branch")).utf8().get_data();
	f("js", p.js);
	f("joint_dir", p.joint_dir);
	f("joint_angle", p.joint_angle);
	f("bed", p.bed);
	f("dip", p.dip);
	f("dip_dir", p.dip_dir);
	f("roof", p.roof);
	f("depth", p.depth);
	f("r_min", p.r_min);
	f("r_max", p.r_max);
	f("chambers", p.chambers);
	f("meander", p.meander);
	f("maze_keep", p.maze_keep);
	f("maze_r", p.maze_r);
	f("margin", p.margin);
	p.open_inlets = (bool)d.get("open_inlets", true);
	p.open_spring = (bool)d.get("open_spring", true);
	if (d.has("spring")) {
		const Vector2 s = d["spring"];
		p.has_spring = true;
		p.spring_x = s.x;
		p.spring_z = s.y;
	}
	const PackedFloat32Array in = d.get("inlets", PackedFloat32Array());
	p.inlets.assign(in.ptr(), in.ptr() + in.size());
	p.auto_inlets = (int)d.get("auto_inlets", 6);
	p.levels = (int)d.get("levels", 1);
	f("level_drop", p.level_drop);
	p.seed = (uint32_t)(int64_t)d.get("seed", 1);
	terra::CaveResult r;
	terra::cave_network(heights.ptr(), w, h, p, r);
	return cave_dict(r);
}

Dictionary TerraCore::lava_tube(const PackedFloat32Array &heights, int w, int h, const Dictionary &d) const {
	// лавовая трубка (cave.h): cell, origin_x, origin_z, x, z (начало, мир), length, r, roof, skylights (на км),
	// sinuosity, seed → {segs, spheres, length, spring = начало}
	ERR_FAIL_COND_V(w < 3 || h < 3 || heights.size() != (int64_t)w * h, Dictionary());
	terra::TubeParams p;
	auto f = [&](const char *key, float &v) {
		if (d.has(key)) {
			v = (float)(double)d[key];
		}
	};
	p.cell = d.get("cell", p.cell);
	p.origin_x = d.get("origin_x", 0.0);
	p.origin_z = d.get("origin_z", 0.0);
	f("x", p.x);
	f("z", p.z);
	f("length", p.length);
	f("r", p.r);
	f("roof", p.roof);
	f("skylights", p.skylights);
	f("sinuosity", p.sinuosity);
	p.seed = (uint32_t)(int64_t)d.get("seed", 1);
	terra::CaveResult r;
	terra::lava_tube(heights.ptr(), w, h, p, r);
	return cave_dict(r);
}

Dictionary TerraCore::speleothems(const PackedFloat32Array &density, const Vector3i &cells, double cell, const Dictionary &d) const {
	// натёки (speleo.h): density — узлы куска (cells+1)³; params: world (Vector3 — угол куска в мире), density
	// (на м²), own (Vector2 — свои столбцы, м), len, pair, stalagmites, column, column_h, lava, seed → {pos, nrm, idx, count}
	Dictionary out;
	ERR_FAIL_COND_V(density.size() != (int64_t)(cells.x + 1) * (cells.y + 1) * (cells.z + 1), out);
	terra::SpeleoParams p;
	auto f = [&](const char *key, float &v) {
		if (d.has(key)) {
			v = (float)(double)d[key];
		}
	};
	f("density", p.density);
	f("len", p.len);
	f("pair", p.pair);
	f("stalagmites", p.stalagmites);
	f("column", p.column);
	f("column_h", p.column_h);
	p.lava = (bool)d.get("lava", false);
	p.seed = (uint32_t)(int64_t)d.get("seed", 1);
	const Vector2 own = d.get("own", Vector2(cells.x * cell, cells.z * cell));
	p.own_x = own.x;
	p.own_z = own.y;
	const Vector3 w = d.get("world", Vector3());
	const float wo[3] = { w.x, w.y, w.z };
	terra::SpeleoMesh m;
	terra::speleothems(density.ptr(), cells.x, cells.y, cells.z, (float)cell, wo, p, m);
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
	out["pos"] = pos;
	out["nrm"] = nrm;
	out["idx"] = idx;
	out["count"] = m.count;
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
		const PackedFloat32Array &stamp) const {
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
	std::vector<int64_t> changed;
	const int64_t total = terra::brush_apply(src, dst, tx, tz, n, p, stamp.size() > 0 ? stamp.ptr() : nullptr, changed);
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

namespace {
float dget(const Dictionary &d, const char *k, double def) {
	const Variant v = d.get(k, def);
	return (float)(double)v;
}

terra::MatRecipe recipe_from(const Dictionary &d) {
	terra::MatRecipe r;
	r.tile_m = dget(d, "tile_m", 2.0);
	r.res = (int)d.get("res", 512);
	r.seed = (uint32_t)(int64_t)d.get("seed", 1);
	r.h_lo = dget(d, "h_lo", -0.02);
	r.h_hi = dget(d, "h_hi", 0.03);
	r.cavity_dark = dget(d, "cavity_dark", 0.35);
	r.variation = dget(d, "variation", 0.12);
	r.wet_patch = dget(d, "wet_patch", 0.0);
	r.wet_scale = dget(d, "wet_scale", 0.4);
	r.wetness = dget(d, "wetness", -1.0);
	r.detail = (bool)d.get("detail", false);
	const Array sps = d.get("sprites", Array());
	for (int64_t i = 0; i < sps.size(); i++) {
		const Dictionary sd = sps[i];
		terra::MatSprite sp;
		sp.w = (int)sd.get("w", 0);
		sp.h = (int)sd.get("h", 0);
		const PackedByteArray px = sd.get("data", PackedByteArray());
		sp.rgba.assign(px.ptr(), px.ptr() + px.size());
		sp.weight = dget(sd, "weight", 1.0);
		sp.size = dget(sd, "size", 0.05);
		sp.thickness = dget(sd, "thickness", 0.002);
		sp.curl = dget(sd, "curl", 0.3);
		r.sprites.push_back(sp);
	}
	r.var_scale = dget(d, "var_scale", 0.25);
	r.rough_base = dget(d, "rough_base", 0.85);
	r.rough_cavity = dget(d, "rough_cavity", 0.1);
	r.water_rough = dget(d, "water_rough", 0.04);
	r.metal = dget(d, "metal", 0.0);
	r.normalize_albedo = dget(d, "normalize_albedo", -1.0);
	const PackedFloat32Array st = d.get("stops", PackedFloat32Array());
	r.stops.assign(st.ptr(), st.ptr() + st.size());
	const Array ops = d.get("ops", Array());
	for (int64_t i = 0; i < ops.size(); i++) {
		const Dictionary o = ops[i];
		terra::MatOp op;
		op.type = (int)o.get("type", 0);
		op.shape = (int)o.get("shape", 1);
		op.seed = (uint32_t)(int64_t)o.get("seed", (int64_t)(i + 1));
		op.scale = dget(o, "scale", op.scale);
		op.spread = dget(o, "spread", op.spread);
		op.size_min = dget(o, "size_min", op.size_min);
		op.size_max = dget(o, "size_max", op.size_max);
		op.density = dget(o, "density", op.density);
		op.amp = dget(o, "amp", op.amp);
		op.octaves = (int)o.get("octaves", op.octaves);
		op.gain = dget(o, "gain", op.gain);
		op.lacunarity = dget(o, "lacunarity", op.lacunarity);
		op.sink = dget(o, "sink", op.sink);
		op.aspect = dget(o, "aspect", op.aspect);
		op.angle = dget(o, "angle", op.angle);
		op.angle_var = dget(o, "angle_var", op.angle_var);
		op.clump = dget(o, "clump", op.clump);
		op.clump_scale = dget(o, "clump_scale", op.clump_scale);
		op.rim = dget(o, "rim", op.rim);
		op.flatten = dget(o, "flatten", op.flatten);
		op.width = dget(o, "width", op.width);
		op.curl = dget(o, "curl", op.curl);
		op.softness = dget(o, "softness", op.softness);
		op.level = dget(o, "level", op.level);
		op.radius = dget(o, "radius", op.radius);
		op.strength = dget(o, "strength", op.strength);
		op.sign = (int)o.get("sign", 0);
		op.color_var = dget(o, "color_var", op.color_var);
		op.rough = dget(o, "rough", op.rough);
		op.metal = dget(o, "metal", op.metal);
		op.coarse = dget(o, "coarse", op.coarse);
		op.glint = dget(o, "glint", op.glint);
		op.sparse = (bool)o.get("sparse", true);
		op.patchiness = dget(o, "patchiness", op.patchiness);
		op.patch_scale = dget(o, "patch_scale", op.patch_scale);
		op.cluster = dget(o, "cluster", op.cluster);
		op.edge = dget(o, "edge", op.edge);
		op.soft_var = dget(o, "soft_var", op.soft_var);
		op.plasticity = dget(o, "plasticity", op.plasticity);
		op.dome = dget(o, "dome", op.dome);
		op.depth_var = dget(o, "depth_var", op.depth_var);
		op.jag = dget(o, "jag", op.jag);
		op.pores = dget(o, "pores", op.pores);
		op.pore_r = dget(o, "pore_r", op.pore_r);
		op.pore_d = dget(o, "pore_d", op.pore_d);
		if (o.has("color")) {
			const Color cc = o["color"];
			op.has_color = true;
			op.color[0] = cc.r;
			op.color[1] = cc.g;
			op.color[2] = cc.b;
		}
		r.ops.push_back(op);
	}
	return r;
}
} // namespace

Array TerraCore::material_bake(const Dictionary &recipe, int gutter) const {
	const terra::MatRecipe r = recipe_from(recipe);
	std::vector<terra::MatTile> tiles;
	terra::material_bake_all(r, gutter, tiles);
	Array out;
	for (const terra::MatTile &t : tiles) {
		Dictionary d;
		d["size"] = t.size;
		PackedFloat32Array h;
		h.resize((int64_t)t.height.size());
		std::memcpy(h.ptrw(), t.height.data(), t.height.size() * sizeof(float));
		d["height"] = h;
		auto bytes = [](const std::vector<uint8_t> &v) {
			PackedByteArray b;
			b.resize((int64_t)v.size());
			std::memcpy(b.ptrw(), v.data(), v.size());
			return b;
		};
		d["albedo"] = bytes(t.albedo);
		d["normal"] = bytes(t.normal);
		d["extra"] = bytes(t.extra);
		d["a_lo"] = t.a_lo;
		d["a_hi"] = t.a_hi;
		out.append(d);
	}
	return out;
}

Dictionary TerraCore::material_compose(const Array &tiles, int res, int gutter, int64_t ix0, int64_t iz0, int cells_x,
		int cells_z, int step, int seed, int mode, double sun_az, double sun_el) const {
	std::vector<terra::MatTile> ts(16);
	for (int64_t i = 0; i < tiles.size() && i < 16; i++) {
		const Dictionary d = tiles[i];
		terra::MatTile &t = ts[i];
		t.size = (int)d.get("size", 0);
		const PackedByteArray a = d.get("albedo", PackedByteArray());
		const PackedByteArray n = d.get("normal", PackedByteArray());
		const PackedByteArray e = d.get("extra", PackedByteArray());
		t.albedo.assign(a.ptr(), a.ptr() + a.size());
		t.normal.assign(n.ptr(), n.ptr() + n.size());
		t.extra.assign(e.ptr(), e.ptr() + e.size());
		if (mode == 8) {
			const PackedFloat32Array hh = d.get("height", PackedFloat32Array());
			t.height.assign(hh.ptr(), hh.ptr() + hh.size());
		}
		if ((int64_t)t.albedo.size() != (int64_t)t.size * t.size * 4 || t.normal.size() != t.albedo.size() ||
				t.extra.size() != t.albedo.size()) {
			t.size = 0;
		}
	}
	int w = 0, h = 0;
	const std::vector<uint8_t> img = terra::material_compose(ts, res, gutter, ix0, iz0, cells_x, cells_z, step,
			(uint32_t)seed, mode, (float)sun_az, (float)sun_el, w, h);
	Dictionary out;
	out["w"] = w;
	out["h"] = h;
	PackedByteArray b;
	b.resize((int64_t)img.size());
	std::memcpy(b.ptrw(), img.data(), img.size());
	out["data"] = b;
	return out;
}

namespace {
std::vector<terra::MatTile> tiles_from(const Array &tiles) {
	std::vector<terra::MatTile> ts;
	if (tiles.size() < 16) {
		return ts;
	}
	ts.resize(16);
	for (int64_t i = 0; i < 16; i++) {
		const Dictionary d = tiles[i];
		terra::MatTile &t = ts[i];
		t.size = (int)d.get("size", 0);
		const PackedByteArray a = d.get("albedo", PackedByteArray());
		const PackedByteArray n = d.get("normal", PackedByteArray());
		t.albedo.assign(a.ptr(), a.ptr() + a.size());
		t.normal.assign(n.ptr(), n.ptr() + n.size());
		if ((int64_t)t.albedo.size() != (int64_t)t.size * t.size * 4 || t.normal.size() != t.albedo.size()) {
			ts.clear();
			return ts;
		}
	}
	return ts;
}
} // namespace

Dictionary TerraCore::material_view(const Array &meso, const Array &micro, const Dictionary &p) const {
	const std::vector<terra::MatTile> a = tiles_from(meso), b = tiles_from(micro);
	terra::MatSet sa, sb;
	const int g = (int)p.get("gutter", 8);
	if (!a.empty()) {
		sa.tiles = &a;
		sa.res = (int)p.get("meso_res", 0);
		sa.gutter = g;
		sa.tile_m = dget(p, "meso_tile", 2.0);
		sa.seed = (uint32_t)(int64_t)p.get("meso_seed", 1);
	}
	if (!b.empty()) {
		sb.tiles = &b;
		sb.res = (int)p.get("micro_res", 0);
		sb.gutter = g;
		sb.tile_m = dget(p, "micro_tile", 0.128);
		sb.seed = (uint32_t)(int64_t)p.get("micro_seed", 1);
	}
	const int px = (int)p.get("px", 512);
	Dictionary out;
	if (a.empty() || sa.res + 2 * g != a[0].size || (!b.empty() && sb.res + 2 * g != b[0].size)) {
		return out;
	}
	const std::vector<uint8_t> img = terra::material_view(sa, sb, dget(p, "micro_strength", 1.0), (double)p.get("cx", 0.0),
			(double)p.get("cz", 0.0), dget(p, "width", 4.0), px, dget(p, "cam_dist", 2.0), dget(p, "micro_distance", 8.0),
			dget(p, "sun_az", 315.0), dget(p, "sun_el", 40.0), (int)p.get("mode", 0));
	out["w"] = px;
	out["h"] = px;
	PackedByteArray bb;
	bb.resize((int64_t)img.size());
	std::memcpy(bb.ptrw(), img.data(), img.size());
	out["data"] = bb;
	return out;
}

namespace {
terra::TexStatsOpt stats_opt(const Dictionary &p) {
	terra::TexStatsOpt o;
	o.mpp = dget(p, "mpp", 0.004);
	const PackedFloat32Array b = p.get("bands", PackedFloat32Array());
	o.bands.assign(b.ptr(), b.ptr() + b.size());
	o.delight = (bool)p.get("delight", true);
	o.nbins = (int)p.get("nbins", 8);
	return o;
}

PackedFloat32Array pf32(const std::vector<float> &v) {
	PackedFloat32Array a;
	a.resize((int64_t)v.size());
	if (!v.empty()) std::memcpy(a.ptrw(), v.data(), v.size() * sizeof(float));
	return a;
}

Dictionary stats_dict(const terra::TexStats &s) {
	Dictionary d;
	d["e"] = pf32(s.e);
	d["k"] = pf32(s.k);
	d["c"] = pf32(s.c);
	d["s"] = pf32(s.s);
	d["lc"] = pf32(s.lc);
	d["x"] = pf32(s.x);
	d["ve"] = pf32(s.ve);
	d["q"] = pf32(std::vector<float>(s.q, s.q + 7));
	d["mean"] = s.mean;
	d["rgb"] = pf32(std::vector<float>(s.rgb, s.rgb + 3));
	d["bins"] = pf32(s.bins);
	d["hi"] = s.hi;
	return d;
}

// энергии двух полей (уклоны x и z) — сумма по полосам
void add_energy(terra::TexStats &a, const terra::TexStats &b) {
	for (size_t i = 0; i < a.e.size() && i < b.e.size(); i++) {
		if (a.e[i] >= 0 && b.e[i] >= 0) {
			a.e[i] += b.e[i];
			a.k[i] = 0.5f * (a.k[i] + b.k[i]);
		}
	}
}
} // namespace

// Статистика картинки: data — PackedByteArray RGBA8 (w·h·4) или PackedFloat32Array (поле w·h).
// params: mpp, bands (м), delight, nbins.
Dictionary TerraCore::texture_stats(const Variant &data, int w, int h, const Dictionary &params) const {
	const terra::TexStatsOpt o = stats_opt(params);
	terra::TexStats s;
	if (data.get_type() == Variant::PACKED_BYTE_ARRAY) {
		const PackedByteArray b = data;
		if (b.size() < (int64_t)w * h * 4) return Dictionary();
		terra::texture_stats_rgba(b.ptr(), w, h, o, s);
	} else if (data.get_type() == Variant::PACKED_FLOAT32_ARRAY) {
		const PackedFloat32Array f = data;
		if (f.size() < (int64_t)w * h) return Dictionary();
		std::vector<float> v(f.ptr(), f.ptr() + (int64_t)w * h);
		terra::texture_stats_field(v, w, h, o, s);
	} else {
		return Dictionary();
	}
	return stats_dict(s);
}

// Проба рецепта для подбора: запечь один тайл (tile, по умолчанию 6), отрендерить (mode 0 — освещённо с тенями,
// 1 — альбедо; sun_az, sun_el), статистика яркости ("lum"), высот ("height", без нормировки, м) и уклонов
// ("slope", сумма x и z, если slopes); image = true — и картинка RGBA8 res² ("image", "w", "h").
namespace {
struct ProbeOut {
	terra::TexStats lum, height, slope;
	bool has_slope = false;
	std::vector<uint8_t> img;
	int res = 0;
};

void probe_run(const terra::MatRecipe &r, int tile, int mode, float az, float el, bool shadows, bool slopes,
		const terra::TexStatsOpt &o0, const float amb[3], const float sun[3], float amb_level, ProbeOut &out) {
	const int gutter = 8;
	terra::MatTile t;
	terra::material_bake_tile(r, tile, gutter, t);
	if (r.normalize_albedo > 0) {
		double s = 0;
		size_t n = 0;
		for (size_t k = 0; k < t.albedo.size(); k += 4) {
			s += t.albedo[k] + t.albedo[k + 1] + t.albedo[k + 2];
			n += 3;
		}
		const float g = n > 0 && s > 0 ? (float)(r.normalize_albedo * 255.0 * n / s) : 1.0f;
		for (size_t k = 0; k < t.albedo.size(); k += 4)
			for (int q = 0; q < 3; q++) t.albedo[k + q] = (uint8_t)std::min(255.0f, t.albedo[k + q] * g + 0.5f);
	}
	const int res = std::max(16, r.res);
	out.res = res;
	terra::TexStatsOpt o = o0;
	o.mpp = r.tile_m / res;
	out.img = terra::material_tile_render(t, res, gutter, r.tile_m, mode, az, el, shadows, amb, sun, amb_level);
	terra::texture_stats_rgba(out.img.data(), res, res, o, out.lum);
	terra::TexStatsOpt oh = o;
	oh.delight = false;
	std::vector<float> hh((size_t)res * res);
	const int S = t.size;
	for (int y = 0; y < res; y++)
		for (int x = 0; x < res; x++) hh[(size_t)y * res + x] = t.height[(size_t)(y + gutter) * S + x + gutter];
	terra::texture_stats_field(hh, res, res, oh, out.height);
	out.has_slope = slopes;
	if (slopes) {
		std::vector<float> sx, sz;
		terra::material_tile_slopes(t, res, gutter, r.tile_m, sx, sz);
		terra::TexStats b;
		terra::texture_stats_field(sx, res, res, oh, out.slope);
		terra::texture_stats_field(sz, res, res, oh, b);
		add_energy(out.slope, b);
	}
}

Dictionary probe_dict(const ProbeOut &p, bool image) {
	Dictionary out;
	out["lum"] = stats_dict(p.lum);
	out["height"] = stats_dict(p.height);
	if (p.has_slope) out["slope"] = stats_dict(p.slope);
	if (image) {
		PackedByteArray b;
		b.resize((int64_t)p.img.size());
		std::memcpy(b.ptrw(), p.img.data(), p.img.size());
		out["image"] = b;
		out["w"] = p.res;
		out["h"] = p.res;
	}
	return out;
}
} // namespace

Dictionary TerraCore::material_probe(const Dictionary &recipe, const Dictionary &params) const {
	Array one;
	one.append(recipe);
	const Array r = material_probe_batch(one, params);
	return r.size() > 0 ? (Dictionary)r[0] : Dictionary();
}

// Несколько проб параллельно (потоки по числу ядер; threads > 0 — своё число).
Array TerraCore::material_probe_batch(const Array &recipes, const Dictionary &params) const {
	const int n = (int)recipes.size();
	std::vector<terra::MatRecipe> rs(n);
	for (int i = 0; i < n; i++) rs[i] = recipe_from(recipes[i]);
	const terra::TexStatsOpt o = stats_opt(params);
	const int tile = (int)params.get("tile", 6), mode = (int)params.get("mode", 0);
	const float az = dget(params, "sun_az", 315.0), el = dget(params, "sun_el", 40.0);
	const bool shadows = (bool)params.get("shadows", true), slopes = (bool)params.get("slopes", false);
	const bool image = (bool)params.get("image", false);
	const Color ac = params.get("amb", Color(1, 1, 1)), sc = params.get("sun", Color(1, 1, 1));
	const float amb[3] = { ac.r, ac.g, ac.b }, sun[3] = { sc.r, sc.g, sc.b };
	const float amb_level = dget(params, "amb_level", 0.22);
	std::vector<ProbeOut> outs(n);
	int nt = (int)params.get("threads", 0);
	if (nt <= 0) nt = (int)std::thread::hardware_concurrency();
	nt = std::max(1, std::min(n, nt));
	std::atomic<int> next{ 0 };
	std::vector<std::thread> pool;
	for (int t = 0; t < nt; t++) {
		pool.emplace_back([&]() {
			for (int i = next++; i < n; i = next++) probe_run(rs[i], tile, mode, az, el, shadows, slopes, o, amb, sun, amb_level, outs[i]);
		});
	}
	for (auto &th : pool) th.join();
	Array res;
	for (int i = 0; i < n; i++) res.append(probe_dict(outs[i], image));
	return res;
}

// Сдвиги координат цвета для параллакса без растяжения на стенках (идея: Zirr, Ritschel «Distortion-free displacement
// mapping», HPG 2019 — поле поправок, выравнивающее плотность текселей по смещённой поверхности; реализация своя).
// rgba — атлас size×size (A — высота 0..1), cells×cells клеток с полем gutter; height_texels — размах высот в текселях.
// В каждой клетке ищется c(u) (2 числа на тексель): разность c на ребре сетки ≈ (A − I)·e, A = I + (√(1+|g|²) − 1)·ĝĝᵀ
// (g — уклон высоты в текселях: вдоль уклона поверхность длиннее в √(1+|g|²) раз), плюс прижим к нулю с длиной reach
// текселей (сдвиг местный: цвет не уезжает от своей формы дальше стенки) — экранированное уравнение Пуассона,
// SOR. На краю клетки и в поле c = 0 (стыки тайлов Ванга не трогаются). Выход — RG8 size×size: (c / 32 + 0.5)·255,
// то есть ±16 текселей.
PackedByteArray TerraCore::stretch_offsets(const PackedByteArray &rgba, int size, int cells, int gutter, double height_texels, double reach) const {
	PackedByteArray out;
	ERR_FAIL_COND_V(size < 8 || cells < 1 || size % cells != 0 || rgba.size() != (int64_t)size * size * 4, out);
	out.resize((int64_t)size * size * 2);
	uint8_t *dst = out.ptrw();
	std::memset(dst, 128, (size_t)size * size * 2);
	const int cs = size / cells;
	if (height_texels <= 0.0 || cs - 2 * gutter < 4) {
		return out;
	}
	const uint8_t *src = rgba.ptr();
	const float lam = (float)(1.0 / std::max(1.0, reach * reach));
	const float ht = (float)height_texels;
	std::atomic<int> next{ 0 };
	const int total = cells * cells;
	auto work = [&]() {
		std::vector<float> H((size_t)cs * cs), bx, by, cx, cy;
		// правые части: на рёбрах по x (bx*: цель разности c по x для обеих компонент), по y
		std::vector<float> ex0((size_t)cs * cs), ex1((size_t)cs * cs), ey0((size_t)cs * cs), ey1((size_t)cs * cs);
		cx.assign((size_t)cs * cs, 0.0f);
		cy.assign((size_t)cs * cs, 0.0f);
		for (;;) {
			const int q = next.fetch_add(1);
			if (q >= total) {
				break;
			}
			const int ox = (q % cells) * cs, oz = (q / cells) * cs;
			for (int j = 0; j < cs; j++) {
				for (int i = 0; i < cs; i++) {
					H[(size_t)j * cs + i] = src[((size_t)(oz + j) * size + ox + i) * 4 + 3] * (ht / 255.0f);
				}
			}
			auto h = [&](int i, int j) {
				i = std::min(std::max(i, 0), cs - 1);
				j = std::min(std::max(j, 0), cs - 1);
				return H[(size_t)j * cs + i];
			};
			for (int j = 0; j < cs; j++) {
				for (int i = 0; i < cs; i++) {
					const size_t k = (size_t)j * cs + i;
					{ // ребро (i, j) → (i + 1, j)
						const float gx = h(i + 1, j) - h(i, j);
						const float gy = 0.25f * (h(i, j + 1) - h(i, j - 1) + h(i + 1, j + 1) - h(i + 1, j - 1));
						const float g2 = gx * gx + gy * gy;
						const float s = g2 > 1e-12f ? (std::sqrt(1.0f + g2) - 1.0f) / g2 : 0.0f;
						ex0[k] = s * gx * gx;
						ex1[k] = s * gx * gy;
					}
					{ // ребро (i, j) → (i, j + 1)
						const float gy = h(i, j + 1) - h(i, j);
						const float gx = 0.25f * (h(i + 1, j) - h(i - 1, j) + h(i + 1, j + 1) - h(i - 1, j + 1));
						const float g2 = gx * gx + gy * gy;
						const float s = g2 > 1e-12f ? (std::sqrt(1.0f + g2) - 1.0f) / g2 : 0.0f;
						ey0[k] = s * gx * gy;
						ey1[k] = s * gy * gy;
					}
				}
			}
			std::fill(cx.begin(), cx.end(), 0.0f);
			std::fill(cy.begin(), cy.end(), 0.0f);
			const int lo = std::max(gutter, 1), hi = cs - std::max(gutter, 1);
			const float om = 1.89f, dinv = 1.0f / (4.0f + lam);
			for (int it = 0; it < 40; it++) {
				for (int pass = 0; pass < 2; pass++) {
					for (int j = lo; j < hi; j++) {
						for (int i = lo + ((j + pass + lo) & 1); i < hi; i += 2) {
							const size_t k = (size_t)j * cs + i;
							// Σ по 4 рёбрам: (c_сосед − c − цель_вдоль_ребра) = 0, минус λc
							const float rx = cx[k - 1] + ex0[k - 1] + cx[k + 1] - ex0[k] + cx[k - cs] + ey0[k - cs] + cx[k + cs] - ey0[k];
							const float ry = cy[k - 1] + ex1[k - 1] + cy[k + 1] - ex1[k] + cy[k - cs] + ey1[k - cs] + cy[k + cs] - ey1[k];
							cx[k] += om * (rx * dinv - cx[k]);
							cy[k] += om * (ry * dinv - cy[k]);
						}
					}
				}
			}
			for (int j = lo; j < hi; j++) {
				for (int i = lo; i < hi; i++) {
					const size_t k = (size_t)j * cs + i;
					uint8_t *d = dst + ((size_t)(oz + j) * size + ox + i) * 2;
					d[0] = (uint8_t)std::lround(std::min(std::max(cx[k] / 32.0f + 0.5f, 0.0f), 1.0f) * 255.0f);
					d[1] = (uint8_t)std::lround(std::min(std::max(cy[k] / 32.0f + 0.5f, 0.0f), 1.0f) * 255.0f);
				}
			}
		}
	};
	// не больше 4 потоков: на поток ~7 массивов клетки (4096 → 28 МБ), а запекание идёт в фоне рядом со сборкой сцены
	const unsigned hw = std::max(1u, std::min(4u, std::thread::hardware_concurrency()));
	const unsigned nt = (unsigned)std::min<int>((int)hw, total);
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
	return out;
}

PackedByteArray TerraCore::rgba_swap_ba(const PackedByteArray &rgba) const {
	PackedByteArray out = rgba;
	uint8_t *o = out.ptrw();
	for (int64_t k = 0; k + 3 < out.size(); k += 4) {
		const uint8_t t = o[k + 2];
		o[k + 2] = o[k + 3];
		o[k + 3] = t;
	}
	return out;
}

int TerraCore::material_tile_index(int64_t ix, int64_t iz, int seed) const {
	return terra::mat_tile_index(ix, iz, (uint32_t)seed);
}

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

Array TerraCore::surface_texture(int kind, int size, int64_t seed) const {
	Array out;
	ERR_FAIL_COND_V(kind < 0 || kind >= terra::SURF_COUNT || size < 8 || size > 4096, out);
	PackedByteArray a, nr;
	a.resize((int64_t)size * size * 4);
	nr.resize((int64_t)size * size * 4);
	terra::make_surface(kind, size, (uint32_t)seed, a.ptrw(), nr.ptrw());
	out.append(a);
	out.append(nr);
	return out;
}

PackedByteArray TerraCore::adjust_hsv(const PackedByteArray &rgba, double hue_deg, double sat, double val) const {
	// TS6b: оттенок (сдвиг, °), насыщенность и яркость (множители) цвета RGBA8 (альфа — высота — не трогается).
	// Цвет — sRGB-байты; HSV считается прямо по ним (как пипетка в редакторе).
	PackedByteArray out = rgba;
	uint8_t *o = out.ptrw();
	const float hs = (float)(hue_deg / 60.0);
	for (int64_t k = 0; k + 3 < out.size(); k += 4) {
		const float r = o[k] / 255.0f, g = o[k + 1] / 255.0f, b = o[k + 2] / 255.0f;
		const float mx = std::max(r, std::max(g, b)), mn = std::min(r, std::min(g, b)), d = mx - mn;
		float h = 0;
		if (d > 1e-6f) {
			if (mx == r) {
				h = std::fmod((g - b) / d, 6.0f);
			} else if (mx == g) {
				h = (b - r) / d + 2.0f;
			} else {
				h = (r - g) / d + 4.0f;
			}
		}
		float s = mx > 1e-6f ? d / mx : 0.0f, v = mx;
		h = std::fmod(h + hs + 12.0f, 6.0f);
		s = std::min(1.0f, std::max(0.0f, s * (float)sat));
		v = std::min(1.0f, std::max(0.0f, v * (float)val));
		const float cc = v * s, x = cc * (1.0f - std::fabs(std::fmod(h, 2.0f) - 1.0f)), m = v - cc;
		float rr = 0, gg = 0, bb = 0;
		const int hi = (int)h;
		switch (hi) {
			case 0: rr = cc; gg = x; break;
			case 1: rr = x; gg = cc; break;
			case 2: gg = cc; bb = x; break;
			case 3: gg = x; bb = cc; break;
			case 4: rr = x; bb = cc; break;
			default: rr = cc; bb = x; break;
		}
		o[k] = (uint8_t)std::lround((rr + m) * 255.0f);
		o[k + 1] = (uint8_t)std::lround((gg + m) * 255.0f);
		o[k + 2] = (uint8_t)std::lround((bb + m) * 255.0f);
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

static PackedFloat32Array plant_pf32(const std::vector<float> &v) {
	PackedFloat32Array a;
	a.resize((int64_t)v.size());
	if (!v.empty()) std::memcpy(a.ptrw(), v.data(), v.size() * sizeof(float));
	return a;
}

static Dictionary plant_mesh_dict(const terra::PlantMesh &m) {
	Dictionary d;
	d["pos"] = plant_pf32(m.pos);
	d["nrm"] = plant_pf32(m.nrm);
	d["tan"] = plant_pf32(m.tan);
	d["uv"] = plant_pf32(m.uv);
	d["uv2"] = plant_pf32(m.uv2);
	d["col"] = plant_pf32(m.col);
	d["c0"] = plant_pf32(m.c0);
	d["c1"] = plant_pf32(m.c1);
	if (!m.c2.empty()) {
		d["c2"] = plant_pf32(m.c2);
		d["c3"] = plant_pf32(m.c3);
	}
	PackedInt32Array ix;
	ix.resize((int64_t)m.idx.size());
	if (!m.idx.empty()) std::memcpy(ix.ptrw(), m.idx.data(), m.idx.size() * sizeof(int32_t));
	d["idx"] = ix;
	d["verts"] = (int64_t)m.verts();
	return d;
}

static void vb_col(const Dictionary &q, const char *k, float *c) {
	if (q.has(k)) {
		const Color col = Color(q[k]).srgb_to_linear();   // цвета панели — sRGB
		c[0] = col.r;
		c[1] = col.g;
		c[2] = col.b;
	}
}

Dictionary TerraCore::volume_bake(const Dictionary &q) const {
	terra::VolumeParams p;
#define VBF(name) p.name = (float)(double)q.get(#name, (double)p.name)
	VBF(size_x); VBF(size_y); VBF(depth); VBF(plate); VBF(aspect); VBF(jitter); VBF(plate_hvar); VBF(dome);
	VBF(plate_noise); VBF(rough_oct); VBF(rough_gain); VBF(flake); VBF(warp); VBF(strands); VBF(ridge); VBF(ribbons); VBF(ribbon_w); VBF(ribbon_len); VBF(ribbon_t); VBF(ribbon_lift); VBF(v_shape); VBF(crumble); VBF(crumble_reach); VBF(micro_contrast); VBF(speckle); VBF(lichen); VBF(moss); VBF(crumble_scale); VBF(crumble_aspect); VBF(flakes); VBF(flake_size); VBF(flake_aspect); VBF(flake_t); VBF(flake_gap); VBF(flake_tilt); VBF(flake_curl); VBF(lamellae); VBF(lamella_step); VBF(pits); VBF(pit_r); VBF(fracture); VBF(f_g0); VBF(f_strain); VBF(f_kf); VBF(f_inglis); VBF(f_jitter); VBF(f_follow); VBF(f_weakness); VBF(f_max_len); VBF(f_speed); VBF(f_ke); VBF(f_open_len); VBF(f_tip); VBF(f_open_aspect); VBF(f_join); VBF(f_smooth); VBF(f_min_w); VBF(f_gap); VBF(f_slant); VBF(f_flow); VBF(f_flow_scale); VBF(block_h); VBF(tilt); VBF(scales); VBF(scale_t); VBF(patches); VBF(lenticels); VBF(lenticel_len); VBF(lenticel_gap); VBF(fibre_contrast); VBF(streak_mix); VBF(weather); VBF(streaks); VBF(sec_depth); VBF(sec_w); VBF(cross); VBF(micro_cracks); VBF(micro_cell); VBF(micro_aspect); VBF(micro_w); VBF(micro_d); VBF(cross_sp); VBF(cross_len); VBF(cross_depth); VBF(cross_w); VBF(cross_h); VBF(cross_tilt); VBF(dome_r); VBF(edge_jag); VBF(jag_scale); VBF(fragment); VBF(flake_step); VBF(fissure_depth); VBF(fissure_w); VBF(undercut); VBF(lip);
	VBF(shoulder); VBF(branch); VBF(bark_t); VBF(inner_t); VBF(fibre); VBF(fibre_scale); VBF(color_var);
	VBF(rough_top); VBF(rough_fissure); VBF(ao_dist); VBF(horizon_dist);
#undef VBF
	p.res = std::clamp((int)q.get("res", p.res), 16, 2048);
	p.seed = (uint32_t)(int64_t)q.get("seed", (int64_t)p.seed);
	p.ao_rays = std::clamp((int)q.get("ao_rays", p.ao_rays), 4, 128);
	p.f_steps = std::clamp((int)q.get("f_steps", p.f_steps), 4, 2000);
	vb_col(q, "c_top", p.c_top);
	vb_col(q, "c_fissure", p.c_fissure);
	vb_col(q, "c_inner", p.c_inner);
	vb_col(q, "c_wood", p.c_wood);
	vb_col(q, "c_streak", p.c_streak);
	vb_col(q, "c_scale", p.c_scale);
	vb_col(q, "c_lichen", p.c_lichen);
	vb_col(q, "c_moss", p.c_moss);
	const terra::VolumeBake b = terra::volume_bake(p);
	Dictionary out;
	auto f32 = [](const std::vector<float> &v) {
		PackedFloat32Array a;
		a.resize((int64_t)v.size());
		if (!v.empty()) {
			memcpy(a.ptrw(), v.data(), v.size() * sizeof(float));
		}
		return a;
	};
	auto u8 = [](const std::vector<uint8_t> &v) {
		PackedByteArray a;
		a.resize((int64_t)v.size());
		if (!v.empty()) {
			memcpy(a.ptrw(), v.data(), v.size());
		}
		return a;
	};
	out["w"] = b.w;
	out["h"] = b.h;
	out["d"] = b.d;
	out["texel"] = b.texel;
	out["height"] = f32(b.height);
	out["h_inner"] = f32(b.h_inner);
	out["h_wood"] = f32(b.h_wood);
	out["normal"] = u8(b.normal);
	out["ao"] = u8(b.ao);
	out["horizon"] = u8(b.horizon);
	out["cavity"] = u8(b.cavity);
	out["albedo"] = u8(b.albedo);
	out["rough"] = u8(b.rough);
	out["layer"] = u8(b.layer);
	out["ms_volume"] = b.ms_volume;
	out["ms_bake"] = b.ms_bake;
	out["solid"] = b.solid;
	if (q.has("render_el")) {
		out["render"] = u8(terra::volume_shade(b, (float)(double)q.get("render_az", 0.0), (float)(double)q["render_el"],
				(float)(double)q.get("render_amb", 0.45)));
	}
	return out;
}

Dictionary TerraCore::sdf_mesh_lines(const Array &lines, const Dictionary &q) const {
	std::vector<terra::SdfLine> ls;
	for (int i = 0; i < lines.size(); i++) {
		const Dictionary d = lines[i];
		terra::SdfLine L;
		const PackedFloat32Array pts = d.get("pts", PackedFloat32Array());
		L.pts.assign(pts.ptr(), pts.ptr() + pts.size());
		L.flute_amp = (float)(double)d.get("flute_amp", 0.0);
		L.flute_n = (int)d.get("flute_n", 0);
		L.twist = (float)(double)d.get("twist", 0.0);
		L.r_ref = (float)(double)d.get("r_ref", 0.0);
		L.broken = (float)(double)d.get("broken", 0.0);
		ls.push_back(L);
	}
	terra::SdfParams p;
	p.cell = (float)(double)q.get("cell", (double)p.cell);
	p.smooth = (float)(double)q.get("smooth", (double)p.smooth);
	p.knobs = (float)(double)q.get("knobs", (double)p.knobs);
	p.knob_scale = (float)(double)q.get("knob_scale", (double)p.knob_scale);
	p.seed = (uint32_t)(int64_t)q.get("seed", (int64_t)1);
	p.cell = std::max(0.002f, p.cell);
	const terra::SdfMesh m = terra::sdf_mesh_lines(ls, p);
	Dictionary out;
	const int nv = (int)m.pos.size() / 3;
	PackedVector3Array pos, nrm;
	pos.resize(nv);
	nrm.resize(nv);
	for (int i = 0; i < nv; i++) {
		pos.set(i, Vector3(m.pos[i * 3], m.pos[i * 3 + 1], m.pos[i * 3 + 2]));
		nrm.set(i, Vector3(m.nrm[i * 3], m.nrm[i * 3 + 1], m.nrm[i * 3 + 2]));
	}
	auto f32 = [](const std::vector<float> &v) {
		PackedFloat32Array a;
		a.resize((int64_t)v.size());
		if (!v.empty()) {
			memcpy(a.ptrw(), v.data(), v.size() * sizeof(float));
		}
		return a;
	};
	PackedInt32Array idx;
	idx.resize((int64_t)m.idx.size());
	if (!m.idx.empty()) {
		memcpy(idx.ptrw(), m.idx.data(), m.idx.size() * sizeof(int32_t));
	}
	out["pos"] = pos;
	out["nrm"] = nrm;
	out["c0"] = f32(m.c0);
	out["c1"] = f32(m.c1);
	out["c2"] = f32(m.c2);
	out["c3"] = f32(m.c3);
	out["idx"] = idx;
	out["blocks"] = m.blocks;
	out["ms"] = m.ms;
	return out;
}

Dictionary TerraCore::rock_generate(const Dictionary &q) const {
	terra::RockParams p;
	p.seed = (uint32_t)(int64_t)q.get("seed", 1);
	p.size = std::max(0.005f, dget(q, "size", p.size));
	if (q.has("axes")) {
		const Array a = q["axes"];
		for (int i = 0; i < 3 && i < a.size(); i++) p.axes[i] = (float)(double)a[i];
	}
	p.axes_var = dget(q, "axes_var", p.axes_var);
	p.disp = dget(q, "disp", p.disp);
	p.disp_scale = dget(q, "disp_scale", p.disp_scale);
	p.disp_oct = std::clamp((int)q.get("disp_oct", p.disp_oct), 1, 8);
	p.disp_gain = dget(q, "disp_gain", p.disp_gain);
	p.ridged = dget(q, "ridged", p.ridged);
	p.cuts = std::clamp((int)q.get("cuts", p.cuts), 0, 24);
	p.cut_k = dget(q, "cut_k", p.cut_k);
	p.cut_min = dget(q, "cut_min", p.cut_min);
	p.cut_max = dget(q, "cut_max", p.cut_max);
	p.cut_flat = dget(q, "cut_flat", p.cut_flat);
	if (q.has("layer_axis")) {
		const Array a = q["layer_axis"];
		for (int i = 0; i < 3 && i < a.size(); i++) p.layer_axis[i] = (float)(double)a[i];
	}
	p.pore_k = dget(q, "pore_k", p.pore_k);
	p.pore_zone = dget(q, "pore_zone", p.pore_zone);
	p.pore_zone_scale = dget(q, "pore_zone_scale", p.pore_zone_scale);
	p.pore_stretch = dget(q, "pore_stretch", p.pore_stretch);
	p.knob_cell = dget(q, "knob_cell", p.knob_cell);
	p.knob_rmin = dget(q, "knob_rmin", p.knob_rmin);
	p.knob_rmax = dget(q, "knob_rmax", p.knob_rmax);
	p.knob_dens = dget(q, "knob_dens", p.knob_dens);
	p.knob_k = dget(q, "knob_k", p.knob_k);
	p.knob_levels = std::clamp((int)q.get("knob_levels", p.knob_levels), 1, 3);
	p.knob_wobble = dget(q, "knob_wobble", p.knob_wobble);
	p.rough_amp = dget(q, "rough_amp", p.rough_amp);
	p.rough_scale = dget(q, "rough_scale", p.rough_scale);
	p.res = std::clamp(dget(q, "res", p.res), 24.0f, 220.0f);
	p.min_pore_cells = dget(q, "min_pore_cells", p.min_pore_cells);
	const Array pores = q.get("pores", Array());
	for (int i = 0; i < pores.size() && i < 6; i++) {
		const Dictionary d = pores[i];
		terra::RockPore r;
		r.cell = std::max(0.0005f, dget(d, "cell", r.cell));
		r.rmin = dget(d, "rmin", r.rmin);
		r.rmax = dget(d, "rmax", r.rmax);
		r.dens = dget(d, "dens", r.dens);
		r.seed = (uint32_t)(int64_t)d.get("seed", (int64_t)(i * 13 + 3));
		p.pores.push_back(r);
	}
	const terra::RockMesh m = terra::rock_generate(p);
	Dictionary out;
	const int nv = (int)m.pos.size() / 3;
	PackedVector3Array pos, nrm;
	PackedColorArray col;
	pos.resize(nv);
	nrm.resize(nv);
	col.resize(nv);
	for (int i = 0; i < nv; i++) {
		pos.set(i, Vector3(m.pos[i * 3], m.pos[i * 3 + 1], m.pos[i * 3 + 2]));
		nrm.set(i, Vector3(m.nrm[i * 3], m.nrm[i * 3 + 1], m.nrm[i * 3 + 2]));
		col.set(i, Color(m.col[i * 4], m.col[i * 4 + 1], m.col[i * 4 + 2], m.col[i * 4 + 3]));
	}
	PackedInt32Array idx;
	idx.resize((int64_t)m.idx.size());
	if (!m.idx.empty()) {
		memcpy(idx.ptrw(), m.idx.data(), m.idx.size() * sizeof(int32_t));
	}
	out["pos"] = pos;
	out["nrm"] = nrm;
	out["col"] = col;
	out["idx"] = idx;
	out["bmin"] = Vector3(m.bmin[0], m.bmin[1], m.bmin[2]);
	out["bmax"] = Vector3(m.bmax[0], m.bmax[1], m.bmax[2]);
	out["cell"] = m.cell;
	out["grid"] = m.grid;
	out["pores_used"] = m.pores_used;
	out["pores_skipped"] = m.pores_skipped;
	out["ms"] = m.ms;
	return out;
}

Dictionary TerraCore::plant_generate(const Dictionary &q) const {
	terra::PlantParams p;
	p.seed = (uint32_t)(int64_t)q.get("seed", 1);
	p.age = dget(q, "age", p.age);
	p.vitality = dget(q, "vitality", p.vitality);
	p.height = dget(q, "height", p.height);
	p.height_var = dget(q, "height_var", p.height_var);
	p.growth_k = dget(q, "growth_k", p.growth_k);
	p.radius = dget(q, "radius", p.radius);
	p.taper = dget(q, "taper", p.taper);
	p.flare = dget(q, "flare", p.flare);
	p.lean = dget(q, "lean", p.lean);
	p.wiggle = dget(q, "wiggle", p.wiggle);
	p.wiggle_freq = dget(q, "wiggle_freq", p.wiggle_freq);
	p.crown_base = dget(q, "crown_base", p.crown_base);
	p.crown_base_young = dget(q, "crown_base_young", p.crown_base_young);
	p.shape = (int)q.get("shape", p.shape);
	p.shape_young = (int)q.get("shape_young", p.shape_young);
	p.split = dget(q, "split", p.split);
	p.split_at = dget(q, "split_at", p.split_at);
	p.levels = (int)q.get("levels", p.levels);
	p.leaf_type = (int)q.get("leaf_type", p.leaf_type);
	p.leaf_size = dget(q, "leaf_size", p.leaf_size);
	p.leaf_aspect = dget(q, "leaf_aspect", p.leaf_aspect);
	p.leaf_density = dget(q, "leaf_density", p.leaf_density);
	p.leaf_start = dget(q, "leaf_start", p.leaf_start);
	p.leaf_angle = dget(q, "leaf_angle", p.leaf_angle);
	p.leaf_up = dget(q, "leaf_up", p.leaf_up);
	p.leaf_levels = (int)q.get("leaf_levels", p.leaf_levels);
	p.leaf_cluster = dget(q, "leaf_cluster", p.leaf_cluster);
	p.leaf_tip_bias = dget(q, "leaf_tip_bias", p.leaf_tip_bias);
	p.leaf_variants = (int)q.get("leaf_variants", p.leaf_variants);
	p.leaf_fold = dget(q, "leaf_fold", p.leaf_fold);
	p.needle_radial = dget(q, "needle_radial", p.needle_radial);
	p.prune = dget(q, "prune", p.prune);
	p.stub_len = dget(q, "stub_len", p.stub_len);
	p.old_irregular = dget(q, "old_irregular", p.old_irregular);
	p.dead_branches = dget(q, "dead_branches", p.dead_branches);
	p.snag = dget(q, "snag", p.snag);
	p.lod = (int)q.get("lod", p.lod);
	p.seg_len = dget(q, "seg_len", p.seg_len);
	p.radial_max = (int)q.get("radial_max", p.radial_max);
	p.bark_tile = dget(q, "bark_tile", p.bark_tile);
	// VP1: бюджет коры (ступени трубок, побеги без трубки), плоды / цветы крупнее, середина укрупнённой карточки, кисти хвои
	p.bark_budget = (int)q.get("bark_budget", p.bark_budget);
	if (q.has("bark_r")) {
		const PackedFloat32Array br = q.get("bark_r", PackedFloat32Array());
		for (int i = 0; i < 3 && i < br.size(); i++) p.bark_r[i] = br[i];
	}
	p.fruit_scale = dget(q, "fruit_scale", p.fruit_scale);
	p.flower_scale = dget(q, "flower_scale", p.flower_scale);
	p.leaf_cluster_ref = dget(q, "leaf_cluster_ref", p.leaf_cluster_ref);
	p.tuft_cluster = dget(q, "tuft_cluster", p.tuft_cluster);
	p.tuft_n = dget(q, "tuft_n", p.tuft_n);
	// VP10: карточки листвы по форме — 4 варианта × 4 угла (s, t) и доли площади (plant_card_quads)
	if (q.has("card_quad")) {
		const PackedFloat32Array cq = q.get("card_quad", PackedFloat32Array());
		const PackedFloat32Array ca = q.get("card_quad_area", PackedFloat32Array());
		if (cq.size() >= 32) {
			for (int v = 0; v < 4; v++) {
				for (int k = 0; k < 8; k++) p.card_quad[v][k] = std::min(1.0f, std::max(0.0f, cq[v * 8 + k]));
				p.card_quad_area[v] = v < ca.size() ? std::min(1.0f, std::max(0.0f, ca[v])) : 1.0f;
			}
			p.card_quad_n = 4;
		}
	}
	const Array lv = q.get("lv", Array());
	for (int i = 0; i < 3 && i < lv.size(); i++) {
		const Dictionary d = lv[i];
		terra::PlantLevel &L = p.lv[i + 1];
		L.count = dget(d, "count", L.count);
		L.whorl = dget(d, "whorl", L.whorl);
		L.whorl_step = dget(d, "whorl_step", L.whorl_step);
		L.rotate = dget(d, "rotate", L.rotate);
		L.angle = dget(d, "angle", L.angle);
		L.angle_end = dget(d, "angle_end", L.angle_end);
		L.angle_var = dget(d, "angle_var", L.angle_var);
		L.length = dget(d, "length", L.length);
		L.length_var = dget(d, "length_var", L.length_var);
		L.curve = dget(d, "curve", L.curve);
		L.curve_var = dget(d, "curve_var", L.curve_var);
		L.droop = dget(d, "droop", L.droop);
		L.radius = dget(d, "radius", L.radius);
		L.start = dget(d, "start", L.start);
		L.stiffness = dget(d, "stiffness", L.stiffness);
		L.tortuosity = dget(d, "tortuosity", L.tortuosity);
		L.flow = dget(d, "flow", L.flow);
	}
	p.flower_type = (int)q.get("flower_type", p.flower_type);
	p.flower_density = dget(q, "flower_density", p.flower_density);
	p.flower_size = dget(q, "flower_size", p.flower_size);
	p.flower_start = dget(q, "flower_start", p.flower_start);
	p.flower_up = dget(q, "flower_up", p.flower_up);
	p.petal_n = (int)q.get("petal_n", p.petal_n);
	p.petal_layers = (int)q.get("petal_layers", p.petal_layers);
	p.petal_len = dget(q, "petal_len", p.petal_len);
	p.petal_w = dget(q, "petal_w", p.petal_w);
	p.petal_cup = dget(q, "petal_cup", p.petal_cup);
	p.petal_layer_cup = dget(q, "petal_layer_cup", p.petal_layer_cup);
	p.petal_curl = dget(q, "petal_curl", p.petal_curl);
	p.head_disc = dget(q, "head_disc", p.head_disc);
	p.head_dome = dget(q, "head_dome", p.head_dome);
	p.head_nod = dget(q, "head_nod", p.head_nod);
	p.herb_heads = (int)q.get("herb_heads", p.herb_heads);
	p.fruit_type = (int)q.get("fruit_type", p.fruit_type);
	p.fruit_density = dget(q, "fruit_density", p.fruit_density);
	p.fruit_size = dget(q, "fruit_size", p.fruit_size);
	p.fruit_aspect = dget(q, "fruit_aspect", p.fruit_aspect);
	p.fruit_hang = dget(q, "fruit_hang", p.fruit_hang);
	p.fruit_start = dget(q, "fruit_start", p.fruit_start);
	p.fruit_age = dget(q, "fruit_age", p.fruit_age);
	p.death = (int)q.get("death", p.death);
	p.hollow = dget(q, "hollow", p.hollow);
	p.hollow_size = dget(q, "hollow_size", p.hollow_size);
	p.root_count = (int)q.get("root_count", p.root_count);
	p.root_length = dget(q, "root_length", p.root_length);
	p.root_radius = dget(q, "root_radius", p.root_radius);
	p.root_depth = dget(q, "root_depth", p.root_depth);
	p.root_surface = dget(q, "root_surface", p.root_surface);
	p.root_peek = dget(q, "root_peek", p.root_peek);
	p.root_branch = dget(q, "root_branch", p.root_branch);
	p.root_sinuous = dget(q, "root_sinuous", p.root_sinuous);
	p.root_exposure = dget(q, "root_exposure", p.root_exposure);
	p.root_tap = dget(q, "root_tap", p.root_tap);
	// F4: изгибы, скелет и его правки
	p.bend_sharp = dget(q, "bend_sharp", p.bend_sharp);
	p.flow_scale = dget(q, "flow_scale", p.flow_scale);
	p.root_flow = dget(q, "root_flow", p.root_flow);
	p.root_merge = dget(q, "root_merge", p.root_merge);
	p.skeleton = (bool)q.get("skeleton", false);
	p.needle_tufts = (bool)q.get("needle_tufts", false);
	{
		const Array ed = q.get("edits", Array());
		for (int64_t i = 0; i < ed.size(); i++) {
			const Dictionary e = ed[i];
			terra::PlantParams::StemEdit se;
			se.key = (uint32_t)(int64_t)e.get("key", 0);
			se.t = (float)(double)e.get("t", 0.0);
			se.kind = (int)e.get("kind", 0);
			const Vector3 dv = e.get("d", Vector3());
			se.d[0] = dv.x;
			se.d[1] = dv.y;
			se.d[2] = dv.z;
			p.edits.push_back(se);
		}
	}
	p.stems = (int)q.get("stems", p.stems);
	p.node_step = dget(q, "node_step", p.node_step);
	p.node_bulge = dget(q, "node_bulge", p.node_bulge);
	p.node_levels = (int)q.get("node_levels", p.node_levels);
	p.leaf_ranks = (int)q.get("leaf_ranks", p.leaf_ranks);
	p.form = (int)q.get("form", p.form);
	p.herb_blades = (int)q.get("herb_blades", p.herb_blades);
	p.herb_len = dget(q, "herb_len", p.herb_len);
	p.herb_len_var = dget(q, "herb_len_var", p.herb_len_var);
	p.herb_width = dget(q, "herb_width", p.herb_width);
	p.herb_tilt = dget(q, "herb_tilt", p.herb_tilt);
	p.herb_tilt_var = dget(q, "herb_tilt_var", p.herb_tilt_var);
	p.herb_curve = dget(q, "herb_curve", p.herb_curve);
	p.herb_droop = dget(q, "herb_droop", p.herb_droop);
	p.herb_twist = dget(q, "herb_twist", p.herb_twist);
	p.herb_spread = dget(q, "herb_spread", p.herb_spread);
	p.herb_fold = dget(q, "herb_fold", p.herb_fold);
	p.herb_stems = (int)q.get("herb_stems", p.herb_stems);
	p.herb_stem_h = dget(q, "herb_stem_h", p.herb_stem_h);
	p.herb_stem_var = dget(q, "herb_stem_var", p.herb_stem_var);
	p.herb_stem_r = dget(q, "herb_stem_r", p.herb_stem_r);
	p.herb_stem_tilt = dget(q, "herb_stem_tilt", p.herb_stem_tilt);
	p.mutation = dget(q, "mutation", p.mutation);
	p.mutation_force = (int)q.get("mutation_force", p.mutation_force);
	p.count_only = (bool)q.get("count_only", false);
	{
		const Array obs = q.get("obstacles", Array());
		for (int i = 0; i < obs.size(); i++) {
			const Dictionary d = obs[i];
			terra::PlantParams::Obstacle o;
			const Vector3 c = d.get("center", Vector3());
			const Vector3 he = d.get("half", Vector3(0.5, 0.5, 0.5));
			const Array ax = d.get("axes", Array());
			o.c[0] = (float)c.x;
			o.c[1] = (float)c.y;
			o.c[2] = (float)c.z;
			o.he[0] = (float)he.x;
			o.he[1] = (float)he.y;
			o.he[2] = (float)he.z;
			for (int k = 0; k < 3 && k < ax.size(); k++) {
				Vector3 a = ax[k];
				a = a.normalized();
				o.ax[k][0] = (float)a.x;
				o.ax[k][1] = (float)a.y;
				o.ax[k][2] = (float)a.z;
			}
			o.mode = (int)d.get("mode", 0);
			p.obstacles.push_back(o);
		}
	}
	{
		const PackedFloat32Array g = q.get("ground", PackedFloat32Array());
		const int gn = (int)q.get("ground_n", 0);
		if (gn >= 2 && g.size() >= (int64_t)gn * gn) {
			p.ground.assign(g.ptr(), g.ptr() + (size_t)gn * gn);
			p.ground_n = gn;
			p.ground_size = dget(q, "ground_size", 0.0);
		}
	}
	terra::PlantMesh bark, leaves, flowers, fruits;
	terra::PlantStats st;
	terra::plant_generate(p, bark, leaves, flowers, fruits, st);
	Dictionary out;
	out["bark"] = plant_mesh_dict(bark);
	out["leaves"] = plant_mesh_dict(leaves);
	out["flowers"] = plant_mesh_dict(flowers);
	out["fruits"] = plant_mesh_dict(fruits);
	Dictionary s;
	s["height"] = st.height;
	s["crown_base"] = st.crown_base;
	s["crown_radius"] = st.crown_radius;
	s["trunk_radius"] = st.trunk_radius;
	Array stems;
	for (int i = 0; i < 4; i++) stems.append(st.stems[i]);
	s["stems"] = stems;
	s["leaves"] = st.leaves;
	s["dead"] = st.dead;
	s["snag"] = st.snag;
	s["hollows"] = st.hollows;
	s["fungi"] = st.fungi;
	s["roots"] = st.roots;
	s["roots_exposed"] = st.roots_exposed;
	s["mutation"] = st.mutation;
	s["engulfed"] = st.engulfed;
	s["deflected"] = st.deflected;
	s["avoided"] = st.avoided;
	s["culled"] = st.culled;
	{
		Array rl;
		for (const auto &l : st.root_lines) rl.append(plant_pf32(l));
		out["root_lines"] = rl;
		Array ll;
		for (const auto &l : st.limb_lines) ll.append(plant_pf32(l));
		out["limb_lines"] = ll;
	}
	if (p.needle_tufts) out["tufts"] = plant_pf32(st.tufts);
	if (p.skeleton) {
		// F4: скелет — [{key, parent, level, root, t_par, r0, frame: Basis (x, y, z), ctrl: PackedFloat32Array (t, x, y, z, флаг)}]
		Array sk;
		for (const auto &k : st.skel) {
			Dictionary d;
			d["key"] = (int64_t)k.key;
			d["parent"] = (int64_t)k.parent;
			d["level"] = k.level;
			d["root"] = k.root;
			d["t_par"] = k.t_par;
			d["r0"] = k.r0;
			d["frame"] = Basis(Vector3(k.frame[0], k.frame[1], k.frame[2]), Vector3(k.frame[3], k.frame[4], k.frame[5]),
					Vector3(k.frame[6], k.frame[7], k.frame[8]));
			d["ctrl"] = plant_pf32(k.ctrl);
			sk.append(d);
		}
		out["skeleton"] = sk;
	}
	s["flowers"] = st.flowers;
	s["fruits"] = st.fruits;
	// VP1: треугольники по поверхностям (count_only — оценка), кора без бюджета, ступени коры, побегов без трубки
	s["tris_bark"] = st.tris_bark;
	s["tris_leaves"] = st.tris_leaves;
	s["tris_flowers"] = st.tris_flowers;
	s["tris_fruits"] = st.tris_fruits;
	s["tris_bark_full"] = st.tris_bark_full;
	{
		PackedFloat32Array br;
		for (int i = 0; i < 3; i++) br.append(st.bark_r[i]);
		s["bark_r"] = br;
	}
	s["ghosts"] = st.ghosts;
	s["ghost_area"] = st.ghost_area;
	s["card_area"] = st.card_area;
	s["card_area_drawn"] = st.card_area_drawn;
	out["stats"] = s;
	return out;
}

// VP2v: {surfaces: [{pos, nrm, uv, col: PackedFloat32Array, idx: PackedInt32Array, kind 0 кора / 1 листва / 2 цветы /
// 3 плоды, g (тень / площадь), atlas: PackedByteArray RGBA8, aw, ah}], res, levels, spp, cull, cull_leaves, young_r}
// → {origin, levels: [{dims, cell, count, culled, bricks, cover, data (terra::VOX_BYTES = 20 байт на воксель)}], area,
// samples, ms
Dictionary TerraCore::plant_voxelize(const Dictionary &q) const {
	const auto t0 = std::chrono::steady_clock::now();
	const Array src = q.get("surfaces", Array());
	std::vector<PackedFloat32Array> fk;
	std::vector<PackedInt32Array> ik;
	std::vector<PackedByteArray> bk;
	fk.reserve((size_t)src.size() * 4);
	ik.reserve((size_t)src.size());
	bk.reserve((size_t)src.size());
	std::vector<terra::VoxSurface> surfs;
	for (int64_t i = 0; i < src.size(); i++) {
		const Dictionary d = src[i];
		terra::VoxSurface s;
		fk.push_back(d.get("pos", PackedFloat32Array()));
		const PackedFloat32Array &pos = fk.back();
		ik.push_back(d.get("idx", PackedInt32Array()));
		const PackedInt32Array &idx = ik.back();
		s.verts = (size_t)pos.size() / 3;
		if (s.verts == 0 || idx.size() < 3) continue;
		s.pos = pos.ptr();
		s.idx = idx.ptr();
		s.nidx = (size_t)idx.size();
		fk.push_back(d.get("nrm", PackedFloat32Array()));
		if ((size_t)fk.back().size() >= s.verts * 3) s.nrm = fk.back().ptr();
		fk.push_back(d.get("uv", PackedFloat32Array()));
		if ((size_t)fk.back().size() >= s.verts * 2) s.uv = fk.back().ptr();
		fk.push_back(d.get("col", PackedFloat32Array()));
		if ((size_t)fk.back().size() >= s.verts * 4) s.col = fk.back().ptr();
		s.kind = (int)d.get("kind", 0);
		s.g = (float)(double)d.get("g", s.kind == 0 || s.kind == 3 ? 0.25 : 0.5);
		bk.push_back(d.get("atlas", PackedByteArray()));
		const int aw = (int)d.get("aw", 0), ah = (int)d.get("ah", 0);
		if (aw > 0 && ah > 0 && bk.back().size() >= (int64_t)aw * ah * 4) {
			s.atlas = bk.back().ptr();
			s.aw = aw;
			s.ah = ah;
		}
		surfs.push_back(s);
	}
	terra::VoxParams p;
	p.res = (int)q.get("res", p.res);
	p.levels = (int)q.get("levels", p.levels);
	p.spp = (float)dget(q, "spp", p.spp);
	p.cull = (float)dget(q, "cull", p.cull);
	p.cull_leaves = (bool)q.get("cull_leaves", p.cull_leaves);
	p.y_min = (float)dget(q, "y_min", p.y_min);
	const Vector2 yr = q.get("young_r", Vector2(p.young_r0, p.young_r1));
	p.young_r0 = yr.x;
	p.young_r1 = yr.y;
	terra::VoxResult r;
	terra::plant_voxelize(surfs, p, r);
	Dictionary out;
	out["origin"] = Vector3(r.origin[0], r.origin[1], r.origin[2]);
	Array lv;
	for (const terra::VoxLevel &L : r.levels) {
		Dictionary d;
		d["dims"] = Vector3i(L.dims[0], L.dims[1], L.dims[2]);
		d["cell"] = L.cell;
		d["count"] = L.count;
		d["culled"] = L.culled;
		d["bricks"] = L.bricks;
		d["cover"] = Vector3((real_t)L.cover[0], (real_t)L.cover[1], (real_t)L.cover[2]);
		PackedByteArray b;
		b.resize((int64_t)L.data.size());
		if (!L.data.empty()) std::memcpy(b.ptrw(), L.data.data(), L.data.size());
		d["data"] = b;
		lv.append(d);
	}
	out["levels"] = lv;
	PackedFloat32Array ar;
	for (int i = 0; i < 4; i++) ar.append((float)r.area[i]);
	out["area"] = ar;
	out["samples"] = (int64_t)r.samples;
	out["ms"] = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
	return out;
}

PackedByteArray TerraCore::plant_needle_card(int w, int h, int needles, double spread, int sprays, const Color &color, int seed) const {
	const float rgb[3] = { (float)color.r, (float)color.g, (float)color.b };
	const std::vector<uint8_t> v = terra::plant_needle_card(w, h, needles, (float)spread, sprays, rgb, (uint32_t)seed);
	PackedByteArray a;
	a.resize((int64_t)v.size());
	if (!v.empty()) std::memcpy(a.ptrw(), v.data(), v.size());
	return a;
}

PackedByteArray TerraCore::plant_leaf_card(int w, int h, int cluster, double aspect, double tip, double serration,
		const Color &color, int seed) const {
	const float rgb[3] = { (float)color.r, (float)color.g, (float)color.b };
	const std::vector<uint8_t> v = terra::plant_leaf_card(w, h, cluster, (float)aspect, (float)tip, (float)serration, rgb,
			(uint32_t)seed);
	PackedByteArray a;
	a.resize((int64_t)v.size());
	if (!v.empty()) std::memcpy(a.ptrw(), v.data(), v.size());
	return a;
}

static PackedByteArray plant_bytes(const std::vector<uint8_t> &v) {
	PackedByteArray a;
	a.resize((int64_t)v.size());
	if (!v.empty()) std::memcpy(a.ptrw(), v.data(), v.size());
	return a;
}

static void plant_rgb(const Variant &v, float out[3], const float def[3]) {
	if (v.get_type() == Variant::COLOR) {
		const Color c = v;
		out[0] = (float)c.r;
		out[1] = (float)c.g;
		out[2] = (float)c.b;
	} else {
		for (int i = 0; i < 3; i++) out[i] = def[i];
	}
}

PackedByteArray TerraCore::plant_leaf_card_ex(int w, int h, const Dictionary &q) const {
	terra::LeafShape s;
	s.cluster = (int)q.get("cluster", s.cluster);
	s.twigs = dget(q, "twigs", s.twigs);
	s.aspect = dget(q, "aspect", s.aspect);
	s.tip = dget(q, "tip", s.tip);
	s.serration = dget(q, "serration", s.serration);
	s.lobes = (int)q.get("lobes", s.lobes);
	s.lobe_depth = dget(q, "lobe_depth", s.lobe_depth);
	s.leaflets = (int)q.get("leaflets", s.leaflets);
	s.veins = dget(q, "veins", s.veins);
	s.vein_slope = dget(q, "vein_slope", s.vein_slope);
	s.vein_noise = dget(q, "vein_noise", s.vein_noise);
	s.vein_detail = dget(q, "vein_detail", s.vein_detail);
	s.vein_pairs = (int)q.get("vein_pairs", s.vein_pairs);
	s.vein_angle = dget(q, "vein_angle", s.vein_angle);
	const float def[3] = { s.rgb[0], s.rgb[1], s.rgb[2] };
	plant_rgb(q.get("color", Variant()), s.rgb, def);
	s.seed = (uint32_t)(int)q.get("seed", 1);
	return plant_bytes(terra::plant_leaf_card_ex(w, h, s));
}

PackedByteArray TerraCore::plant_flower_card(int w, int h, const Dictionary &q) const {
	const float dp[3] = { 0.95f, 0.92f, 0.9f }, dc[3] = { 0.9f, 0.8f, 0.3f };
	float pc[3], cc[3];
	plant_rgb(q.get("petal", Variant()), pc, dp);
	plant_rgb(q.get("center", Variant()), cc, dc);
	return plant_bytes(terra::plant_flower_card(w, h, (int)q.get("type", 0), (int)q.get("petals", 5), (int)q.get("cluster", 5),
			pc, cc, (uint32_t)(int)q.get("seed", 1)));
}

PackedByteArray TerraCore::plant_sprite_card(int w, int h, const Array &sprites, int cluster, int layout, int seed) const {
	std::vector<terra::SpriteImg> v;
	for (int i = 0; i < sprites.size(); i++) {
		const Dictionary d = sprites[i];
		terra::SpriteImg im;
		im.w = (int)d.get("w", 0);
		im.h = (int)d.get("h", 0);
		const PackedByteArray b = d.get("rgba", PackedByteArray());
		if (im.w <= 0 || im.h <= 0 || b.size() < (int64_t)im.w * im.h * 4) continue;
		im.rgba.assign(b.ptr(), b.ptr() + (size_t)im.w * im.h * 4);
		im.weight = dget(d, "weight", 1.0);
		im.scale = dget(d, "scale", 1.0);
		v.push_back(std::move(im));
	}
	return plant_bytes(terra::plant_sprite_card(w, h, v, cluster, layout, (uint32_t)seed));
}

// T1: воксельный кусок рельефа — плотность (карта высот + правки) → сетка surface nets + маска «верх изменён».
// params: nx, ny, nz (ячеек), cell, origin (Vector3), heights (PackedFloat32Array (nx+1)·(nz+1)), ops (Array of
// {op: 0 выкопать / 1 насыпать / 2 сгладить, shape: 0 сфера / 1 капсула / 2 ящик, a, b: Vector3, r, smooth, rough, rough_scale,
// seed}), mask_tol (м), mask_dilate (ячеек). → {pos, nrm (PackedVector3Array), idx, mask (nx·nz), ms}
Dictionary TerraCore::voxel_build(const Dictionary &q) const {
	const auto t0 = std::chrono::steady_clock::now();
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
	if ((int64_t)heights.size() != (int64_t)(g.nx + 1) * (g.nz + 1)) {
		return out;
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
		op.fill = (float)(double)d.get("fill", 0.0);
		op.smooth = (float)(double)d.get("smooth", 0.3);
		op.rough = (float)(double)d.get("rough", 0.0);
		op.rough_scale = (float)(double)d.get("rough_scale", 1.0);
		op.seed = (uint32_t)(int64_t)d.get("seed", (int64_t)1);
		ops.push_back(op);
	}
	// приращение: готовая плотность (density) + новые правки — без пересчёта всех прежних
	const PackedFloat32Array din = q.get("density", PackedFloat32Array());
	const bool incr = (int64_t)din.size() == (int64_t)(g.nx + 1) * (g.ny + 1) * (g.nz + 1);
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
	terra::VoxMesh m;
	// маска «верх изменён» — до сетки: по ней сетка пропускает верх, совпадающий с картой высот (skip_top)
	std::vector<float> mask;
	terra::voxel_top_mask(g, heights, (float)(double)q.get("mask_tol", 0.5 * g.cell), (int)q.get("mask_dilate", 1), mask);
	terra::VoxSkipTop skip;
	const bool skip_top = (bool)q.get("skip_top", false) && !mask.empty();
	if (skip_top) {
		skip.heights = heights.data();
		skip.mask = mask.data();
		skip.tol = (float)(double)q.get("skip_tol", 0.5 * g.cell);
	}
	if (B > 0) {
		const int nb[3] = { terra::voxel_block_count(g.nx, B), terra::voxel_block_count(g.ny, B), terra::voxel_block_count(g.nz, B) };
		int b0[3] = { 0, 0, 0 }, b1[3] = { nb[0] - 1, nb[1] - 1, nb[2] - 1 };
		if (incr) {
			const int N[3] = { g.nx, g.ny, g.nz };
			for (int c = 0; c < 3; c++) {
				if (lo[c] > hi[c]) {
					b0[c] = 0;
					b1[c] = -1;      // правки мимо куска — блоков нет
					continue;
				}
				// узел изменился → ячейки вокруг него (−1..0) → рёбра с основанием −1..+1; с skip_top — ещё на ячейку:
				// маска расширена на ячейку (её смена задевает соседние столбцы)
				const int e = skip_top ? 2 + (int)q.get("mask_dilate", 1) : 1;
				const int l = std::max(0, lo[c] - e), h = std::min(N[c], hi[c] + e);
				b0[c] = std::min(nb[c] - 1, l / B);
				b1[c] = std::min(nb[c] - 1, h / B);
			}
		}
		std::vector<int> list;
		for (int bj = b0[1]; bj <= b1[1]; bj++)
			for (int bk = b0[2]; bk <= b1[2]; bk++)
				for (int bi = b0[0]; bi <= b1[0]; bi++) list.push_back((bj * nb[2] + bk) * nb[0] + bi);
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
		out["block_full"] = !incr;
		out["block_n"] = Vector3i(nb[0], nb[1], nb[2]);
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

// Луч по треугольной сетке (pos, idx): {t, point, normal} ближайшего попадания или пусто.
Dictionary TerraCore::mesh_raycast(const PackedVector3Array &pos, const PackedInt32Array &idx, const Vector3 &from,
		const Vector3 &dir, double max_t) const {
	terra::VoxMesh m;
	m.pos.resize((size_t)pos.size() * 3);
	for (int64_t i = 0; i < pos.size(); i++) {
		const Vector3 v = pos[i];
		m.pos[i * 3] = v.x;
		m.pos[i * 3 + 1] = v.y;
		m.pos[i * 3 + 2] = v.z;
	}
	m.idx.assign(idx.ptr(), idx.ptr() + idx.size());
	const Vector3 dn = dir.normalized();
	const float f[3] = { from.x, from.y, from.z }, d[3] = { dn.x, dn.y, dn.z };
	float t, n[3];
	Dictionary out;
	if (terra::mesh_raycast(m, f, d, (float)max_t, t, n)) {
		out["t"] = t;
		out["point"] = from + dn * t;
		out["normal"] = Vector3(n[0], n[1], n[2]);
	}
	return out;
}


// VP10: карточки листвы по форме — атлас 2×2 (RGBA8 w × h, клетки — четверти): {cut (альфа 0..255), margin (доля
// клетки)} → {quad: PackedFloat32Array 32 (вариант × 4 угла s, t), area: 4 (доля площади клетки), cover: 4 (закрыто)}.
Dictionary TerraCore::plant_card_quads(const PackedByteArray &rgba, int w, int h, const Dictionary &params) const {
	Dictionary out;
	if (w < 4 || h < 4 || rgba.size() < (int64_t)w * h * 4) return out;
	const int cut = (int)params.get("cut", 128);
	const float margin = (float)(double)params.get("margin", 0.03);
	PackedFloat32Array quad, area, cover;
	const int cw = w / 2, ch = h / 2;
	for (int v = 0; v < 4; v++) {
		const terra::CardQuad c = terra::card_quad_fit(rgba.ptr(), w, h, (v % 2) * cw, (v / 2) * ch, cw, ch, cut, margin);
		for (int k = 0; k < 4; k++) {
			quad.append(c.s[k]);
			quad.append(c.t[k]);
		}
		area.append(c.area);
		cover.append(c.cover);
	}
	out["quad"] = quad;
	out["area"] = area;
	out["cover"] = cover;
	return out;
}

// V7 / V8: карта нормалей атласа листьев / хвои (RGBA8 того же размера): {dome, vein, radius}.
PackedByteArray TerraCore::plant_card_normal(const PackedByteArray &rgba, int w, int h, const Dictionary &params) const {
	PackedByteArray out;
	if (w <= 0 || h <= 0 || rgba.size() < (int64_t)w * h * 4) return out;
	const std::vector<uint8_t> r = terra::plant_card_normal(rgba.ptr(), w, h, (float)(double)params.get("dome", 6.0),
			(float)(double)params.get("vein", 3.0), (float)(double)params.get("radius", 3.0));
	out.resize((int64_t)r.size());
	memcpy(out.ptrw(), r.data(), r.size());
	return out;
}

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
