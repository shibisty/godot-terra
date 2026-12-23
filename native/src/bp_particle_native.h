// Шаг физики частиц на C++ (GDExtension): интегрирование и столкновения (земля, сферы, ящик) - то же, что подшаг
// BpParticleEmitter.step / _collide (порт particles-sytem/src/sim/Emitter.ts), операция в операцию.
// Обработчики «При столкновении» зовёт GDScript по списку ударов (по порядку частиц, как в вебе).
#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/vector3.hpp>

namespace godot {

class BpParticleNative : public RefCounted {
	GDCLASS(BpParticleNative, RefCounted)

protected:
	static void _bind_methods();

public:
	PackedInt32Array integrate(Object *set, int n, double h, const PackedFloat32Array &fx, const PackedFloat32Array &fy,
			const PackedFloat32Array &fz, bool forces, const Dictionary &collision, const Dictionary &bounds);
	PackedFloat32Array pack(Object *set, int n, int cap, double scale, int tiles, double cycles, int sheet, double fixed_frame,
			bool sort, const Vector3 &eye, const Vector3 &forward);
};

} // namespace godot
