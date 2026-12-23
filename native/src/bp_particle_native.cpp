#include "bp_particle_native.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/array.hpp>
#include <cmath>
#include <vector>
#include <algorithm>
#include <numeric>

using namespace godot;

void BpParticleNative::_bind_methods() {
	ClassDB::bind_method(D_METHOD("pack", "set", "n", "cap", "scale", "tiles", "cycles", "sheet", "fixed_frame", "sort", "eye", "forward"), &BpParticleNative::pack);
	ClassDB::bind_method(D_METHOD("integrate", "set", "n", "h", "fx", "fy", "fz", "forces", "collision", "bounds"), &BpParticleNative::integrate);
}

static double num(const Dictionary &d, const char *k, double def) {
	return (double)d.get(k, def);
}

PackedInt32Array BpParticleNative::integrate(Object *set, int n, double h, const PackedFloat32Array &fx, const PackedFloat32Array &fy,
		const PackedFloat32Array &fz, bool forces, const Dictionary &collision, const Dictionary &bounds) {
	PackedInt32Array hits_out;
	if (set == nullptr) {
		return hits_out;
	}
	const char *names[] = { "px", "py", "pz", "vx", "vy", "vz", "ax", "ay", "az", "rot", "rotv", "size", "vimp", "hits", "age", "life", "dead" };
	enum { PX, PY, PZ, VX, VY, VZ, AX, AY, AZ, ROT, ROTV, SIZE, VIMP, HITS, AGE, LIFE, DEAD, COUNT };
	PackedFloat32Array a[COUNT];
	for (int k = 0; k < COUNT; k++) {
		a[k] = set->get(names[k]);
	}
	float *px = a[PX].ptrw(), *py = a[PY].ptrw(), *pz = a[PZ].ptrw(), *vx = a[VX].ptrw(), *vy = a[VY].ptrw(), *vz = a[VZ].ptrw();
	float *rt = a[ROT].ptrw(), *vimp = a[VIMP].ptrw(), *hits = a[HITS].ptrw(), *age = a[AGE].ptrw(), *dead = a[DEAD].ptrw();
	const float *ax = a[AX].ptr(), *ay = a[AY].ptr(), *az = a[AZ].ptr(), *rv = a[ROTV].ptr(), *size = a[SIZE].ptr(), *life = a[LIFE].ptr();
	const float *FX = forces ? fx.ptr() : nullptr, *FY = forces ? fy.ptr() : nullptr, *FZ = forces ? fz.ptr() : nullptr;

	const bool ground = (bool)collision.get("ground", false);
	const double gy = num(collision, "groundY", 0.0);
	const double bounce = num(collision, "bounce", 0.4);
	const double friction = num(collision, "friction", 0.1);
	const double life_loss = num(collision, "lifeLoss", 0.0);
	const bool kill = (bool)collision.get("kill", false);
	const double rscale = num(collision, "radiusScale", 0.5);
	const Array spheres = collision.get("spheres", Array());
	const int ns = (int)spheres.size();
	std::vector<double> sx(ns), sy(ns), sz(ns), sr(ns);
	for (int s = 0; s < ns; s++) {
		const Dictionary sp = spheres[s];
		sx[s] = num(sp, "x", 0.0);
		sy[s] = num(sp, "y", 0.0);
		sz[s] = num(sp, "z", 0.0);
		sr[s] = num(sp, "r", 0.0);
	}
	const bool benabled = (bool)bounds.get("enabled", false);
	double lo[3] = { 0, 0, 0 }, hi[3] = { 0, 0, 0 };
	if (benabled) {
		const Array l = bounds.get("min", Array()), u = bounds.get("max", Array());
		for (int q = 0; q < 3; q++) {
			lo[q] = (double)l[q];
			hi[q] = (double)u[q];
		}
	}
	const double keep = 1 - num(bounds, "friction", 0.05);
	const double damp = num(bounds, "damping", 0.3);
	const bool simple = !ground && ns == 0 && !benabled;

	for (int k = 0; k < n; k++) {
		double aax = ax[k], aay = ay[k], aaz = az[k];
		if (forces) {
			aax += FX[k];
			aay += FY[k];
			aaz += FZ[k];
		}
		vx[k] = (float)(vx[k] + aax * h);
		vy[k] = (float)(vy[k] + aay * h);
		vz[k] = (float)(vz[k] + aaz * h);
		px[k] = (float)(px[k] + (double)vx[k] * h);
		py[k] = (float)(py[k] + (double)vy[k] * h);
		pz[k] = (float)(pz[k] + (double)vz[k] * h);
		rt[k] = (float)(rt[k] + (double)rv[k] * h);
		if (simple) {
			continue;
		}
		// --- столкновения (_collide)
		const int i = k;
		bool hit = false;
		const double rad = (double)size[i] * rscale;
		if (ground && py[i] < gy + rad) {
			py[i] = (float)(gy + rad);
			if (vy[i] < 0) {
				vimp[i] = -vy[i];
				vy[i] = (float)(-(double)vy[i] * bounce);
				vx[i] = (float)(vx[i] * (1 - friction));
				vz[i] = (float)(vz[i] * (1 - friction));
				hit = true;
			}
		}
		for (int s = 0; s < ns; s++) {
			const double dx = px[i] - sx[s], dy = py[i] - sy[s], dz = pz[i] - sz[s];
			const double d = std::sqrt(dx * dx + dy * dy + dz * dz);
			const double R = sr[s] + rad;
			if (d < R && d > 1e-6) {
				const double nx = dx / d, ny = dy / d, nz = dz / d;
				px[i] = (float)(sx[s] + nx * R);
				py[i] = (float)(sy[s] + ny * R);
				pz[i] = (float)(sz[s] + nz * R);
				const double vn = (double)vx[i] * nx + (double)vy[i] * ny + (double)vz[i] * nz;
				if (vn < 0) {
					const double fr = 1 - friction;
					vimp[i] = (float)(-vn);
					vx[i] = (float)(vx[i] - (1 + bounce) * vn * nx);
					vy[i] = (float)(vy[i] - (1 + bounce) * vn * ny);
					vz[i] = (float)(vz[i] - (1 + bounce) * vn * nz);
					vx[i] = (float)(vx[i] * fr);
					vy[i] = (float)(vy[i] * fr);
					vz[i] = (float)(vz[i] * fr);
					hit = true;
				}
			}
		}
		if (benabled) {
			float *p[3] = { px, py, pz };
			float *v[3] = { vx, vy, vz };
			for (int q = 0; q < 3; q++) {
				float *o1 = v[(q + 1) % 3], *o2 = v[(q + 2) % 3];
				// порядок как в вебе: x (тянет y, z), y (x, z), z (x, y) - умножения независимы
				if (p[q][i] < lo[q]) {
					p[q][i] = (float)lo[q];
					if (v[q][i] < 0) {
						v[q][i] = (float)(v[q][i] * -damp);
					}
					o1[i] = (float)(o1[i] * keep);
					o2[i] = (float)(o2[i] * keep);
				}
				if (p[q][i] > hi[q]) {
					p[q][i] = (float)hi[q];
					if (v[q][i] > 0) {
						v[q][i] = (float)(v[q][i] * -damp);
					}
					o1[i] = (float)(o1[i] * keep);
					o2[i] = (float)(o2[i] * keep);
				}
			}
		}
		if (hit) {
			hits[i] += 1;
			if (life_loss > 0) {
				age[i] = (float)(age[i] + (double)life[i] * life_loss);
			}
			if (kill) {
				dead[i] = 1;
			}
			hits_out.push_back(i);
		}
	}
	for (int k : { PX, PY, PZ, VX, VY, VZ, ROT, VIMP, HITS, AGE, DEAD }) {
		set->set(names[k], a[k]);
	}
	return hits_out;
}

// Буфер экземпляров MultiMesh (20 float на частицу: столбец 0 базиса - размер, поворот, кадр; начало - позиция; цвет;
// своё - скорость) - как BpParticleRenderer._pack. sheet: 0 нет листа, 1 life, 2 random, 3 fixed, 4 attr.
PackedFloat32Array BpParticleNative::pack(Object *set, int n, int cap, double scale, int tiles, double cycles, int sheet, double fixed_frame,
		bool sort, const Vector3 &eye, const Vector3 &forward) {
	PackedFloat32Array out;
	out.resize((int64_t)cap * 20);
	if (set == nullptr) {
		return out;
	}
	const char *names[] = { "px", "py", "pz", "vx", "vy", "vz", "size", "rot", "r", "g", "b", "a", "age", "life", "seed", "frame" };
	PackedFloat32Array a[16];
	for (int k = 0; k < 16; k++) {
		a[k] = set->get(names[k]);
	}
	const float *px = a[0].ptr(), *py = a[1].ptr(), *pz = a[2].ptr(), *vx = a[3].ptr(), *vy = a[4].ptr(), *vz = a[5].ptr();
	const float *sz = a[6].ptr(), *rt = a[7].ptr(), *cr = a[8].ptr(), *cg = a[9].ptr(), *cb = a[10].ptr(), *ca = a[11].ptr();
	const float *age = a[12].ptr(), *life = a[13].ptr(), *seed = a[14].ptr(), *frame = a[15].ptr();
	std::vector<int> order(n);
	std::iota(order.begin(), order.end(), 0);
	if (sort && n > 1) {
		std::vector<double> key(n);
		for (int i = 0; i < n; i++) {
			key[i] = (px[i] - eye.x) * forward.x + (py[i] - eye.y) * forward.y + (pz[i] - eye.z) * forward.z;
		}
		std::stable_sort(order.begin(), order.end(), [&](int x, int y) { return key[x] > key[y]; });
	}
	float *d = out.ptrw();
	for (int k = 0; k < n; k++) {
		const int i = order[k];
		double f = 0.0;
		if (tiles > 1) {
			switch (sheet) {
				case 1: f = std::fmod(std::floor(((double)age[i] / life[i]) * cycles * tiles), (double)tiles); break;
				case 2: f = std::floor(seed[i] * (double)tiles); break;
				case 3: f = std::fmod(fixed_frame, (double)tiles); break;
				case 4: f = frame[i] >= 0 ? std::fmod(std::floor((double)frame[i]), (double)tiles) : 0.0; break;
				default: break;
			}
		}
		float *o = d + (int64_t)k * 20;
		o[0] = (float)(sz[i] * scale);
		o[3] = px[i];
		o[4] = rt[i];
		o[7] = py[i];
		o[8] = (float)f;
		o[11] = pz[i];
		o[12] = cr[i];
		o[13] = cg[i];
		o[14] = cb[i];
		o[15] = ca[i];
		o[16] = vx[i];
		o[17] = vy[i];
		o[18] = vz[i];
	}
	return out;
}
