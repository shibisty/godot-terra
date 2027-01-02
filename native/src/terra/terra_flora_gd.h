// TerraFlora — генераторы растений и камней для GDScript (plant_lab.h, card_shape.h, rock_lab.h).
#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/color.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>

namespace godot {

class TerraFlora : public RefCounted {
	GDCLASS(TerraFlora, RefCounted);

protected:
	static void _bind_methods();

public:
	int version() const;
	// дерево, куст или трава по признакам вида → {bark, leaves, flowers, fruits, stats, root_lines, limb_lines, …}
	Dictionary plant_generate(const Dictionary &params) const;
	// камень → {pos, nrm, col (глубина пор, свежий скол, пятно, открытость), idx, bmin, bmax, cell, grid, ms, …}
	Dictionary rock_generate(const Dictionary &params) const;
	PackedByteArray plant_needle_card(int w, int h, int needles, double spread, int sprays, const Color &color, int seed) const;
	PackedByteArray plant_leaf_card_ex(int w, int h, const Dictionary &shape) const;
	PackedByteArray plant_card_normal(const PackedByteArray &rgba, int w, int h, const Dictionary &params) const;
	Dictionary plant_card_quads(const PackedByteArray &rgba, int w, int h, const Dictionary &params) const;
	PackedByteArray plant_flower_card(int w, int h, const Dictionary &shape) const;
	PackedByteArray plant_sprite_card(int w, int h, const Array &sprites, int cluster, int layout, int seed) const;
};

} // namespace godot
