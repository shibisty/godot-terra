// TerraCore — обёртка GDExtension над чистым C++ ядром (tile_codec.*): горячие функции тайлов TS1.
// GDScript получает объект через ClassDB.instantiate("TerraCore") (addons/terra/core/terra_native.gd);
// без библиотеки работает GDScript-версия (terra_codec.gd) — результаты побитово те же.
#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_int64_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/vector3.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>

#include "spectral.h"

namespace godot {

class TerraCore : public RefCounted {
	GDCLASS(TerraCore, RefCounted);

protected:
	static void _bind_methods();

public:
	String version() const;
	// SB1: поле фазы прибоя (эйконал + перенос энергии), surf_phase.h
	Dictionary surf_phase(const PackedFloat32Array &depth, int n, const PackedFloat64Array &params) const;
	PackedByteArray encode_heights(const PackedFloat32Array &h, int n, double quantum) const;
	PackedFloat32Array decode_heights(const PackedByteArray &data, int n, double quantum) const;
	PackedFloat32Array downsample_heights(const Array &children, int n) const;
	PackedInt32Array downsample_u32(const Array &children, int n) const;
	Vector3 min_max(const PackedFloat32Array &h) const;
	PackedFloat32Array cdlod_select(const PackedFloat64Array &params, const PackedFloat32Array &frustum) const;
	Array brush_apply(const Array &tiles, const PackedInt64Array &coords, int n, const PackedFloat64Array &params, const PackedFloat32Array &stamp) const;
	PackedFloat32Array downsample_merge(const Array &children, int n, const PackedFloat32Array &parent) const;
	PackedByteArray gpu_tile(const PackedFloat32Array &h, int n, float sentinel) const;
	Array compute_fields(const Array &tiles, const PackedInt64Array &coords, int n, const PackedInt64Array &out_coords, const PackedFloat64Array &params, const Array &floor_tiles, const PackedInt64Array &floor_coords, int floor_ratio) const;
	PackedByteArray gpu_heights(const PackedFloat32Array &h, float sentinel) const;
	PackedInt32Array downsample_merge_u32(const Array &children, int n, const PackedInt32Array &parent) const;
	PackedFloat32Array polygon_mask(const PackedVector2Array &poly, double feather, int w, int h, int64_t rgx0, int64_t rgz0, double spacing) const;
	PackedFloat32Array blur_region(const PackedFloat32Array &region, int w, int h, int radius) const;
	PackedFloat32Array resample_affine(const PackedFloat32Array &src, int sw, int sh, double sx0, double sz0, double ssp,
			int dw, int dh, double dx0, double dz0, double dsp, const PackedFloat64Array &affine, double k,
			const PackedFloat64Array &plane) const;
	PackedFloat32Array area_blend(const PackedFloat32Array &h, const PackedFloat32Array &src, double value,
			const PackedFloat32Array &mask, double gain, int mode) const;
	PackedByteArray relief_image(const PackedFloat32Array &h, int n, const Dictionary &params, const Dictionary &layers) const;
	Array material_bake(const Dictionary &recipe, int gutter) const;
	Dictionary material_compose(const Array &tiles, int res, int gutter, int64_t ix0, int64_t iz0, int cells_x,
			int cells_z, int step, int seed, int mode, double sun_az, double sun_el) const;
	Dictionary material_view(const Array &meso, const Array &micro, const Dictionary &params) const;
	PackedByteArray rgba_swap_ba(const PackedByteArray &rgba) const;
	PackedByteArray stretch_offsets(const PackedByteArray &rgba, int size, int cells, int gutter, double height_texels, double reach) const;
	Dictionary texture_stats(const Variant &data, int w, int h, const Dictionary &params) const;
	Dictionary material_probe(const Dictionary &recipe, const Dictionary &params) const;
	Array material_probe_batch(const Array &recipes, const Dictionary &params) const;
	// FL: «Лаборатория растений» — дерево по признакам → {"bark": {...}, "leaves": {...}, "stats": {...}}
	Dictionary plant_generate(const Dictionary &params) const;
	// RK1: камень по признакам (rock_lab.h) → {pos, nrm: PackedVector3Array, col: PackedColorArray (глубина пор, свежий скол,
	// пятно, открытость), idx, bmin, bmax, cell, grid, pores_used, pores_skipped, ms}
	Dictionary rock_generate(const Dictionary &params) const;
	// VP2v: сетка LOD 0 растения (поверхности с атласами карточек) → воксели по уровням (plant_voxels.h)
	Dictionary plant_voxelize(const Dictionary &params) const;
	// V0: объём материала (кора) → карты: height, h_inner, h_wood (F32), normal (RGB8), ao, cavity, rough, layer (R8),
	// horizon (8 байт / тексель), albedo (RGB8 sRGB); w, h, d, texel, ms_volume, ms_bake, solid
	Dictionary volume_bake(const Dictionary &params) const;
	// V0.4: оси с радиусами [{pts: PackedFloat32Array x,y,z,r, flute_amp, flute_n, twist, r_ref}] → сетка одним SDF
	// {pos, nrm: PackedVector3Array, c0, c1, c2: PackedFloat32Array (по 4 на вершину), idx, blocks, ms}
	Dictionary sdf_mesh_lines(const Array &lines, const Dictionary &params) const;
	Dictionary voxel_build(const Dictionary &params) const;
	// T1b: сетки блоков (voxel_build с block > 0 → blocks) → одна сетка {pos, nrm, idx}
	Dictionary voxel_merge(const Array &blocks) const;
	Dictionary voxel_raycast(const PackedFloat32Array &density, const Vector3i &cells, double cell, const Vector3 &from,
			const Vector3 &dir, double max_t) const;
	Dictionary mesh_raycast(const PackedVector3Array &pos, const PackedInt32Array &idx, const Vector3 &from, const Vector3 &dir,
			double max_t) const;
	PackedByteArray plant_needle_card(int w, int h, int needles, double spread, int sprays, const Color &color, int seed) const;
	PackedByteArray plant_leaf_card(int w, int h, int cluster, double aspect, double tip, double serration, const Color &color,
			int seed) const;
	// лист по форме {cluster, aspect, tip, serration, lobes, lobe_depth, leaflets, color, seed}
	PackedByteArray plant_leaf_card_ex(int w, int h, const Dictionary &shape) const;
	PackedByteArray plant_card_normal(const PackedByteArray &rgba, int w, int h, const Dictionary &params) const;
	Dictionary plant_card_quads(const PackedByteArray &rgba, int w, int h, const Dictionary &params) const;
	// цветы {type 0 цветки / 1 свеча / 2 серёжка, petals, cluster, petal, center, seed}
	PackedByteArray plant_flower_card(int w, int h, const Dictionary &shape) const;
	// карточка из картинок [{w, h, rgba, weight, scale}]; layout 0 одна / 1 веточка / 2 россыпь
	PackedByteArray plant_sprite_card(int w, int h, const Array &sprites, int cluster, int layout, int seed) const;
	int material_tile_index(int64_t ix, int64_t iz, int seed) const;
	double masked_mean(const PackedFloat32Array &h, const PackedFloat32Array &mask) const;
	PackedFloat32Array inpaint_laplace(const PackedFloat32Array &region, const PackedFloat32Array &mask, int w, int h, int iters) const;
	PackedFloat32Array ridge_sculpt(const PackedFloat32Array &heights, int w, int h, const Dictionary &params) const;
	PackedFloat32Array river_path(const PackedFloat32Array &heights, int w, int h, const PackedFloat32Array &pts,
			const Dictionary &params) const;
	Dictionary river_carve(const PackedFloat32Array &heights, int w, int h, const Dictionary &params) const;
	PackedFloat32Array carve_channels(const PackedFloat32Array &heights, int w, int h, const Dictionary &params) const;
	PackedFloat32Array brush_delta(const PackedFloat32Array &before, const PackedFloat32Array &after, int w, int h, int64_t rgx0, int64_t rgz0, const PackedFloat64Array &params, double gain) const;
	PackedFloat32Array region_gather(const Array &tiles, const PackedInt64Array &coords, int n, int64_t rgx0, int64_t rgz0, int w, int h) const;
	PackedFloat32Array region_add(const PackedFloat32Array &dst, int n, int64_t tgx0, int64_t tgz0, int ratio, const PackedFloat32Array &region, int w, int h, int64_t rgx0, int64_t rgz0) const;
	PackedFloat32Array upsample_add(const PackedFloat32Array &anc, const PackedFloat32Array &anc_gen, const PackedFloat32Array &fine_gen, int n, int shift, int64_t cx, int64_t cz) const;
	PackedFloat32Array sample_grid(const PackedFloat32Array &grid, int gn, double cell, double ox, double oz, double edge_blend, double sea_depth, int64_t gx0, int64_t gz0, int n, double spacing) const;
	Array compute_zones(const Array &jobs, int n, const PackedFloat64Array &params) const;
	Dictionary zones_point(const PackedFloat32Array &vals, double x, double z, const PackedFloat64Array &params, int64_t hint = 0x8080) const;
	Array paint_apply(const Array &tiles, const PackedInt64Array &coords, int n, const PackedFloat64Array &params) const;
	int64_t control_paint(int64_t c, int64_t s, double k) const;
	PackedFloat32Array control_float(const PackedInt32Array &c) const;
	Array surface_texture(int kind, int size, int64_t seed) const;
	PackedByteArray adjust_hsv(const PackedByteArray &rgba, double hue_deg, double sat, double val) const;
	double generate_height(const Dictionary &params, double x, double z) const;
	PackedFloat32Array generate_heights(const Dictionary &params, int64_t gx0, int64_t gz0, int n, double spacing) const;
	Dictionary spectral_field(const Dictionary &params) const;
	PackedFloat32Array micro_relief(const PackedFloat32Array &heights, int w, int h, const Dictionary &params) const;
	PackedFloat32Array snow_cover(const PackedFloat32Array &heights, int w, int h, const Dictionary &params) const;
	PackedFloat32Array fault_apply(const PackedFloat32Array &heights, int w, int h, const Dictionary &params) const;
	PackedFloat32Array volcano_apply(const PackedFloat32Array &heights, int w, int h, const Dictionary &params) const;
	Dictionary karst_surface(const PackedFloat32Array &heights, int w, int h, const Dictionary &params) const;
	Dictionary cave_network(const PackedFloat32Array &heights, int w, int h, const Dictionary &params) const;
	Dictionary lava_tube(const PackedFloat32Array &heights, int w, int h, const Dictionary &params) const;
	Dictionary speleothems(const PackedFloat32Array &density, const Vector3i &cells, double cell, const Dictionary &params) const;
};

// ключи spec_* (генератор «spectral», кисть, горы по стоку) → параметры поля спектра
terra::SpectralParams terra_spectral_params(const Dictionary &d);

} // namespace godot
