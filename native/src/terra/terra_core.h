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
	PackedByteArray encode_heights(const PackedFloat32Array &h, int n, double quantum) const;
	PackedFloat32Array decode_heights(const PackedByteArray &data, int n, double quantum) const;
	PackedFloat32Array downsample_heights(const Array &children, int n) const;
	PackedInt32Array downsample_u32(const Array &children, int n) const;
	Vector3 min_max(const PackedFloat32Array &h) const;
	PackedFloat32Array cdlod_select(const PackedFloat64Array &params, const PackedFloat32Array &frustum) const;
	// SB1: поле фазы прибоя (эйконал + перенос энергии), surf_phase.h
	Dictionary surf_phase(const PackedFloat32Array &depth, int n, const PackedFloat64Array &params) const;
	Array brush_apply(const Array &tiles, const PackedInt64Array &coords, int n, const PackedFloat64Array &params, const PackedFloat32Array &stamp,
			const Array &locks = Array()) const;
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
	// FL: «Лаборатория растений» — дерево по признакам → {"bark": {...}, "leaves": {...}, "stats": {...}}
	// RK1: камень по признакам (rock_lab.h) → {pos, nrm: PackedVector3Array, col: PackedColorArray (глубина пор, свежий скол,
	// пятно, открытость), idx, bmin, bmax, cell, grid, pores_used, pores_skipped, ms}
	// VP2v: сетка LOD 0 растения (поверхности с атласами карточек) → воксели по уровням (plant_voxels.h)
	// V0: объём материала (кора) → карты: height, h_inner, h_wood (F32), normal (RGB8), ao, cavity, rough, layer (R8),
	// horizon (8 байт / тексель), albedo (RGB8 sRGB); w, h, d, texel, ms_volume, ms_bake, solid
	// V0.4: оси с радиусами [{pts: PackedFloat32Array x,y,z,r, flute_amp, flute_n, twist, r_ref}] → сетка одним SDF
	// {pos, nrm: PackedVector3Array, c0, c1, c2: PackedFloat32Array (по 4 на вершину), idx, blocks, ms}
	// T1b: сетки блоков (voxel_build с block > 0 → blocks) → одна сетка {pos, nrm, idx}
	// V3: воксельный кусок (из ветки old): плотность + правки → сетка; склейка блоков; луч по плотности;
	// столбцы плотности → верх, есть ли воздух под верхом (нависание / пещера)
	Dictionary voxel_build(const Dictionary &params) const;
	Dictionary voxel_merge(const Array &blocks) const;
	Dictionary voxel_raycast(const PackedFloat32Array &density, const Vector3i &cells, double cell, const Vector3 &from,
			const Vector3 &dir, double max_t) const;
	Dictionary voxel_columns(const PackedFloat32Array &density, const Vector3i &cells, double cell, double origin_y,
			const Dictionary &prev = Dictionary(), const Vector2i &rect_lo = Vector2i(), const Vector2i &rect_hi = Vector2i()) const;
	// V4: плотность куска ↔ int16 в полосе ±band (хранение, отмена); полоса перекрытия куска — из ядра соседа
	PackedByteArray voxel_pack(const PackedFloat32Array &density, double band, int64_t layer = 0, int order = 1) const;
	PackedFloat32Array voxel_unpack(const PackedByteArray &bytes, double band, int64_t layer = 0, int order = 1) const;
	Dictionary voxel_surface_mask(const PackedFloat32Array &top, const PackedByteArray &gap, int sx, int sz, int sub, const Vector2i &first,
			double tol, double near_cells, double far_cells, const Vector2i &core_lo, const Vector2i &core_hi) const;
	Dictionary voxel_sheet(const PackedFloat32Array &density, const Vector3i &cells, double cell, double origin_y, int kind, double ref_y,
			double max_dist, int apron) const;
	PackedFloat32Array voxel_sheet_delta(const PackedFloat32Array &sheet, const Vector3i &cells, int apron, const PackedFloat32Array &after) const;
	PackedByteArray voxel_top_dev(const PackedFloat32Array &top, int sx, int sz, int sub, const Vector2i &first, double tol) const;
	Dictionary voxel_tile_lock(const PackedByteArray &vol, int sx, int sz, int sub, const Vector2i &first) const;
	PackedByteArray voxel_lock_write(const PackedByteArray &tile, int n, const Vector2i &tile_g0, const PackedByteArray &tl, const Vector2i &tn,
			const Vector2i &g0) const;
	Dictionary voxel_sync(const Dictionary &params) const;
	PackedFloat32Array voxel_grow(const PackedFloat32Array &density, const Vector3i &cells, int add_lo, int add_hi, double cell,
			double band) const;
	// лист по форме {cluster, aspect, tip, serration, lobes, lobe_depth, leaflets, color, seed}
	// цветы {type 0 цветки / 1 свеча / 2 серёжка, petals, cluster, petal, center, seed}
	// карточка из картинок [{w, h, rgba, weight, scale}]; layout 0 одна / 1 веточка / 2 россыпь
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
	double generate_height(const Dictionary &params, double x, double z) const;
	PackedFloat32Array generate_heights(const Dictionary &params, int64_t gx0, int64_t gz0, int n, double spacing) const;
	Dictionary spectral_field(const Dictionary &params) const;
	PackedFloat32Array micro_relief(const PackedFloat32Array &heights, int w, int h, const Dictionary &params) const;
	PackedFloat32Array snow_cover(const PackedFloat32Array &heights, int w, int h, const Dictionary &params) const;
	PackedFloat32Array fault_apply(const PackedFloat32Array &heights, int w, int h, const Dictionary &params) const;
	PackedFloat32Array volcano_apply(const PackedFloat32Array &heights, int w, int h, const Dictionary &params) const;
};

// ключи spec_* (генератор «spectral», кисть, горы по стоку) → параметры поля спектра
terra::SpectralParams terra_spectral_params(const Dictionary &d);

} // namespace godot
