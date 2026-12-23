// SPH частиц на C++ (GDExtension): тот же расчёт, что BpParticleSph (GDScript, порт particles-sytem/src/sim/SPH.ts),
// операция в операцию в double с хранением в float, - поэтому результат тот же бит в бит, только в десятки раз быстрее.
#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/dictionary.hpp>

namespace godot {

class BpSphNative : public RefCounted {
	GDCLASS(BpSphNative, RefCounted)

	static const int MAXN = 48;

	// настройки (из BpParticleSph.configure)
	bool fire = false;
	double h = 0.12, rho0 = 1.0, poly6 = 0.0, spiky_g = 0.0, visc_l = 0.0;
	double stiffness = 60.0, viscosity = 0.02, gravity = 9.81, cohesion = 0.0, xsph = 0.05, neg_p = 0.0;
	double ambient = 300.0, buoyancy = 6.0, cooling = 0.6, radiative = 0.8, max_temp = 2500.0, diffusion = 0.002;
	double vorticity = 0.6, expansion = 1.0, ignition = 600.0, burn_rate = 1.2, heat_release = 1500.0, air_drag = 0.4, entrainment = 0.0;

	int cap = 0;
	int64_t mask = 0;
	PackedFloat32Array fx, fy, fz, dens, press, temp, fuel, vx, vy, vz, wx, wy, wz, dt_arr;
	PackedInt32Array nbr, nbr_n, keys, sorted, start;
	double avg = 0.0;

	void ensure(int n);
	int64_t hash(int64_t ix, int64_t iy, int64_t iz) const { return ((ix * 73856093) ^ (iy * 19349663) ^ (iz * 83492791)) & mask; }
	void neighbors(const float *px, const float *py, const float *pz, int n);

protected:
	static void _bind_methods();

public:
	void configure(const Dictionary &cfg);
	void compute(const PackedFloat32Array &p_px, const PackedFloat32Array &p_py, const PackedFloat32Array &p_pz,
			const PackedFloat32Array &p_vx, const PackedFloat32Array &p_vy, const PackedFloat32Array &p_vz,
			const PackedFloat32Array &p_temp, const PackedFloat32Array &p_fuel, int n, double dt);
	PackedFloat32Array get_fx() const { return fx; }
	PackedFloat32Array get_fy() const { return fy; }
	PackedFloat32Array get_fz() const { return fz; }
	PackedFloat32Array get_dens() const { return dens; }
	PackedFloat32Array get_press() const { return press; }
	PackedFloat32Array get_temp() const { return temp; }
	PackedFloat32Array get_fuel() const { return fuel; }
	PackedFloat32Array get_vx() const { return vx; }
	PackedFloat32Array get_vy() const { return vy; }
	PackedFloat32Array get_vz() const { return vz; }
	double get_avg_neighbors() const { return avg; }
};

} // namespace godot
