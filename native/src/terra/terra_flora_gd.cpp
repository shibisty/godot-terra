// TerraFlora — обёртка GDExtension над генераторами растений (plant_lab.h, card_shape.h) и камней (rock_lab.h).
// Перенесено из старой Terra (terracore: TerraCore::plant_*, rock_generate). Отдельный класс: рельефу эти методы не нужны.
// Отличие от старого: сетки растения приходят готовыми массивами Mesh (Vector3 / Vector2 / Color), а не голыми числами —
// в GDScript не нужен цикл по вершинам. Методы без состояния, вызывать можно из любого потока.
#include "terra_flora_gd.h"

#include "card_shape.h"
#include "plant_lab.h"
#include "rock_lab.h"

#include <algorithm>
#include <cstring>
#include <vector>

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/basis.hpp>
#include <godot_cpp/variant/packed_color_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>

using namespace godot;

static float dget(const Dictionary &d, const char *k, double def) {
	const Variant v = d.get(k, def);
	return (float)(double)v;
}

void TerraFlora::_bind_methods() {
	ClassDB::bind_method(D_METHOD("version"), &TerraFlora::version);
	ClassDB::bind_method(D_METHOD("plant_generate", "params"), &TerraFlora::plant_generate);
	ClassDB::bind_method(D_METHOD("rock_generate", "params"), &TerraFlora::rock_generate);
	ClassDB::bind_method(D_METHOD("plant_needle_card", "w", "h", "needles", "spread", "sprays", "color", "seed"), &TerraFlora::plant_needle_card);
	ClassDB::bind_method(D_METHOD("plant_leaf_card_ex", "w", "h", "shape"), &TerraFlora::plant_leaf_card_ex);
	ClassDB::bind_method(D_METHOD("plant_card_normal", "rgba", "w", "h", "params"), &TerraFlora::plant_card_normal);
	ClassDB::bind_method(D_METHOD("plant_card_quads", "rgba", "w", "h", "params"), &TerraFlora::plant_card_quads);
	ClassDB::bind_method(D_METHOD("plant_flower_card", "w", "h", "shape"), &TerraFlora::plant_flower_card);
	ClassDB::bind_method(D_METHOD("plant_sprite_card", "w", "h", "sprites", "cluster", "layout", "seed"), &TerraFlora::plant_sprite_card);
}

// Версия генераторов: входит в ключи кэша — подняли, и всё сделанное ими считается заново.
int TerraFlora::version() const {
	return 1;
}

static PackedFloat32Array plant_pf32(const std::vector<float> &v) {
	PackedFloat32Array a;
	a.resize((int64_t)v.size());
	if (!v.empty()) std::memcpy(a.ptrw(), v.data(), v.size() * sizeof(float));
	return a;
}

// Поверхность готовыми массивами Mesh: pos, nrm — Vector3, uv, uv2 — Vector2, col — Color, tan, c0…c3 — по 4 числа.
static Dictionary plant_mesh_dict(const terra::PlantMesh &m) {
	Dictionary d;
	const int64_t n = (int64_t)m.verts();
	PackedVector3Array pos, nrm;
	PackedVector2Array uv, uv2;
	PackedColorArray col;
	pos.resize(n);
	nrm.resize(n);
	uv.resize(n);
	uv2.resize(n);
	col.resize(n);
	Vector3 *wp = pos.ptrw();
	Vector3 *wn = nrm.ptrw();
	Vector2 *wu = uv.ptrw();
	Vector2 *wv = uv2.ptrw();
	Color *wc = col.ptrw();
	for (int64_t i = 0; i < n; i++) {
		wp[i] = Vector3(m.pos[i * 3], m.pos[i * 3 + 1], m.pos[i * 3 + 2]);
		wn[i] = Vector3(m.nrm[i * 3], m.nrm[i * 3 + 1], m.nrm[i * 3 + 2]);
		wu[i] = Vector2(m.uv[i * 2], m.uv[i * 2 + 1]);
		wv[i] = Vector2(m.uv2[i * 2], m.uv2[i * 2 + 1]);
		wc[i] = Color(m.col[i * 4], m.col[i * 4 + 1], m.col[i * 4 + 2], m.col[i * 4 + 3]);
	}
	d["pos"] = pos;
	d["nrm"] = nrm;
	d["uv"] = uv;
	d["uv2"] = uv2;
	d["col"] = col;
	d["tan"] = plant_pf32(m.tan);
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
	d["verts"] = n;
	return d;
}

Dictionary TerraFlora::rock_generate(const Dictionary &q) const {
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

Dictionary TerraFlora::plant_generate(const Dictionary &q) const {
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

PackedByteArray TerraFlora::plant_needle_card(int w, int h, int needles, double spread, int sprays, const Color &color, int seed) const {
	const float rgb[3] = { (float)color.r, (float)color.g, (float)color.b };
	const std::vector<uint8_t> v = terra::plant_needle_card(w, h, needles, (float)spread, sprays, rgb, (uint32_t)seed);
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

PackedByteArray TerraFlora::plant_leaf_card_ex(int w, int h, const Dictionary &q) const {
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

PackedByteArray TerraFlora::plant_flower_card(int w, int h, const Dictionary &q) const {
	const float dp[3] = { 0.95f, 0.92f, 0.9f }, dc[3] = { 0.9f, 0.8f, 0.3f };
	float pc[3], cc[3];
	plant_rgb(q.get("petal", Variant()), pc, dp);
	plant_rgb(q.get("center", Variant()), cc, dc);
	return plant_bytes(terra::plant_flower_card(w, h, (int)q.get("type", 0), (int)q.get("petals", 5), (int)q.get("cluster", 5),
			pc, cc, (uint32_t)(int)q.get("seed", 1)));
}

PackedByteArray TerraFlora::plant_sprite_card(int w, int h, const Array &sprites, int cluster, int layout, int seed) const {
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

Dictionary TerraFlora::plant_card_quads(const PackedByteArray &rgba, int w, int h, const Dictionary &params) const {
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

PackedByteArray TerraFlora::plant_card_normal(const PackedByteArray &rgba, int w, int h, const Dictionary &params) const {
	PackedByteArray out;
	if (w <= 0 || h <= 0 || rgba.size() < (int64_t)w * h * 4) return out;
	const std::vector<uint8_t> r = terra::plant_card_normal(rgba.ptr(), w, h, (float)(double)params.get("dome", 6.0),
			(float)(double)params.get("vein", 3.0), (float)(double)params.get("radius", 3.0));
	out.resize((int64_t)r.size());
	memcpy(out.ptrw(), r.data(), r.size());
	return out;
}
