#include "bp_sph_native.h"

#include <godot_cpp/core/class_db.hpp>
#include <cmath>
#include <algorithm>
#include <vector>

using namespace godot;

void BpSphNative::_bind_methods() {
	ClassDB::bind_method(D_METHOD("configure", "cfg"), &BpSphNative::configure);
	ClassDB::bind_method(D_METHOD("compute", "px", "py", "pz", "vx", "vy", "vz", "temp", "fuel", "n", "dt"), &BpSphNative::compute);
	ClassDB::bind_method(D_METHOD("get_fx"), &BpSphNative::get_fx);
	ClassDB::bind_method(D_METHOD("get_fy"), &BpSphNative::get_fy);
	ClassDB::bind_method(D_METHOD("get_fz"), &BpSphNative::get_fz);
	ClassDB::bind_method(D_METHOD("get_dens"), &BpSphNative::get_dens);
	ClassDB::bind_method(D_METHOD("get_press"), &BpSphNative::get_press);
	ClassDB::bind_method(D_METHOD("get_temp"), &BpSphNative::get_temp);
	ClassDB::bind_method(D_METHOD("get_fuel"), &BpSphNative::get_fuel);
	ClassDB::bind_method(D_METHOD("get_vx"), &BpSphNative::get_vx);
	ClassDB::bind_method(D_METHOD("get_vy"), &BpSphNative::get_vy);
	ClassDB::bind_method(D_METHOD("get_vz"), &BpSphNative::get_vz);
	ClassDB::bind_method(D_METHOD("get_avg_neighbors"), &BpSphNative::get_avg_neighbors);
}

static double num(const Dictionary &d, const char *k, double def) {
	Variant v = d.get(k, def);
	return (double)v;
}

// Настройки и ядра считает GDScript (BpParticleSph.configure): pow одной и той же библиотеки C.
void BpSphNative::configure(const Dictionary &c) {
	fire = String(c.get("mode", "fluid")) == "fire";
	h = num(c, "h", 0.12);
	rho0 = num(c, "rho0", 1.0);
	poly6 = num(c, "poly6", 0.0);
	spiky_g = num(c, "spiky_g", 0.0);
	visc_l = num(c, "visc_l", 0.0);
	stiffness = num(c, "stiffness", 60.0);
	viscosity = num(c, "viscosity", 0.02);
	gravity = num(c, "gravity", 9.81);
	cohesion = num(c, "cohesion", 0.0);
	xsph = num(c, "xsph", 0.05);
	neg_p = num(c, "negativePressure", 0.0);
	ambient = num(c, "ambient", 300.0);
	buoyancy = num(c, "buoyancy", 6.0);
	cooling = num(c, "cooling", 0.6);
	radiative = num(c, "radiativeCooling", 0.8);
	max_temp = num(c, "maxTemp", 2500.0);
	diffusion = num(c, "diffusion", 0.002);
	vorticity = num(c, "vorticity", 0.6);
	expansion = num(c, "expansion", 1.0);
	ignition = num(c, "ignition", 600.0);
	burn_rate = num(c, "burnRate", 1.2);
	heat_release = num(c, "heatRelease", 1500.0);
	air_drag = num(c, "airDrag", 0.4);
	entrainment = num(c, "entrainment", 0.0);
}

void BpSphNative::ensure(int n) {
	if (n <= cap) {
		return;
	}
	int p2 = 1;
	while (p2 < n) {
		p2 <<= 1;
	}
	cap = std::max(256, p2);
	for (PackedFloat32Array *a : { &fx, &fy, &fz, &wx, &wy, &wz, &dt_arr }) {
		a->resize(cap);
		a->fill(0.0f);
	}
	nbr.resize((int64_t)cap * MAXN);
	nbr_n.resize(cap);
	keys.resize(cap);
	sorted.resize(cap);
	mask = (int64_t)cap * 2 - 1;
	start.resize(mask + 2);
}

void BpSphNative::neighbors(const float *px, const float *py, const float *pz, int N) {
	const double inv = 1.0 / h;
	const double h2 = h * h;
	int32_t *st = start.ptrw();
	int32_t *ks = keys.ptrw();
	int32_t *so = sorted.ptrw();
	int32_t *nb = nbr.ptrw();
	int32_t *nn = nbr_n.ptrw();
	const int64_t S = start.size();
	std::fill(st, st + S, 0);
	for (int i = 0; i < N; i++) {
		int64_t k = hash((int64_t)std::floor(px[i] * inv), (int64_t)std::floor(py[i] * inv), (int64_t)std::floor(pz[i] * inv));
		ks[i] = (int32_t)k;
		st[k + 1]++;
	}
	for (int64_t k = 1; k < S; k++) {
		st[k] += st[k - 1];
	}
	std::vector<int32_t> cursor(st, st + S);
	for (int i = 0; i < N; i++) {
		so[cursor[ks[i]]++] = i;
	}
	int64_t total = 0;
	for (int i = 0; i < N; i++) {
		const int64_t cx = (int64_t)std::floor(px[i] * inv), cy = (int64_t)std::floor(py[i] * inv), cz = (int64_t)std::floor(pz[i] * inv);
		int c = 0;
		const int64_t base = (int64_t)i * MAXN;
		const double xi = px[i], yi = py[i], zi = pz[i];
		for (int dx = -1; dx <= 1 && c < MAXN; dx++) {
			for (int dy = -1; dy <= 1 && c < MAXN; dy++) {
				for (int dz = -1; dz <= 1 && c < MAXN; dz++) {
					const int64_t k = hash(cx + dx, cy + dy, cz + dz);
					for (int32_t s = st[k], e = st[k + 1]; s < e; s++) {
						const int32_t j = so[s];
						if (j == i) {
							continue;
						}
						const double ex = px[j] - xi, ey = py[j] - yi, ez = pz[j] - zi;
						if (ex * ex + ey * ey + ez * ez < h2) {
							nb[base + c++] = j;
							if (c >= MAXN) {
								break;
							}
						}
					}
				}
			}
		}
		nn[i] = c;
		total += c;
	}
	avg = N ? (double)total / N : 0.0;
}

void BpSphNative::compute(const PackedFloat32Array &p_px, const PackedFloat32Array &p_py, const PackedFloat32Array &p_pz,
		const PackedFloat32Array &p_vx, const PackedFloat32Array &p_vy, const PackedFloat32Array &p_vz,
		const PackedFloat32Array &p_temp, const PackedFloat32Array &p_fuel, int N, double dt) {
	// выходы - копии входов (длиной с набор частиц), меняются первые N
	vx = p_vx;
	vy = p_vy;
	vz = p_vz;
	temp = p_temp;
	fuel = p_fuel;
	if (dens.size() != p_px.size()) {
		dens.resize(p_px.size());
		press.resize(p_px.size());
	}
	ensure(N);
	if (!N) {
		return;
	}
	const float *px = p_px.ptr(), *py = p_py.ptr(), *pz = p_pz.ptr();
	neighbors(px, py, pz, N);
	float *VX = vx.ptrw(), *VY = vy.ptrw(), *VZ = vz.ptrw();
	float *T = temp.ptrw(), *FU = fuel.ptrw(), *D = dens.ptrw(), *P = press.ptrw();
	float *FX = fx.ptrw(), *FY = fy.ptrw(), *FZ = fz.ptrw(), *WX = wx.ptrw(), *WY = wy.ptrw(), *WZ = wz.ptrw(), *DT = dt_arr.ptrw();
	const int32_t *nb = nbr.ptr(), *nn = nbr_n.ptr();
	const double h2 = h * h;
	const double t_amb = std::max(1.0, ambient);

	// --- плотность и давление (Тэйт, γ = 1)
	const double self_w = poly6 * h2 * h2 * h2;
	for (int i = 0; i < N; i++) {
		double rho = self_w;
		const double xi = px[i], yi = py[i], zi = pz[i];
		const int64_t b = (int64_t)i * MAXN;
		for (int c = 0; c < nn[i]; c++) {
			const int32_t j = nb[b + c];
			const double ex = px[j] - xi, ey = py[j] - yi, ez = pz[j] - zi;
			const double d = h2 - (ex * ex + ey * ey + ez * ez);
			if (d > 0) {
				rho += poly6 * d * d * d;
			}
		}
		D[i] = (float)rho;
		double r0 = rho0;
		if (fire && expansion > 0) {
			const double Tt = std::max(t_amb, (double)T[i]);
			r0 = rho0 * (1 - expansion + expansion * (t_amb / Tt));
		}
		double p = stiffness * (rho - r0);
		if (p < 0) {
			p *= neg_p;
		}
		P[i] = (float)p;
	}

	// --- силы
	const bool need_vort = fire && vorticity > 0;
	for (int i = 0; i < N; i++) {
		const double xi = px[i], yi = py[i], zi = pz[i];
		const double vxi = VX[i], vyi = VY[i], vzi = VZ[i];
		const double ri = D[i];
		const double pi_ = (double)P[i] / (ri * ri);
		double ax = 0, ay = 0, az = 0, wxs = 0, wys = 0, wzs = 0, dT = 0;
		const int64_t b = (int64_t)i * MAXN;
		for (int c = 0; c < nn[i]; c++) {
			const int32_t j = nb[b + c];
			const double ex = xi - px[j], ey = yi - py[j], ez = zi - pz[j];
			const double r2 = ex * ex + ey * ey + ez * ez;
			if (r2 >= h2) {
				continue;
			}
			double r = std::sqrt(r2);
			if (r == 0) {
				r = 1e-6;
			}
			const double rj = D[j];
			const double hr = h - r;
			const double g = (spiky_g * hr * hr) / r;
			const double gx = g * ex, gy = g * ey, gz = g * ez;
			const double pt = pi_ + (double)P[j] / (rj * rj);
			ax -= pt * gx;
			ay -= pt * gy;
			az -= pt * gz;
			const double lv = (viscosity * visc_l * hr) / rj;
			const double dvx = VX[j] - vxi, dvy = VY[j] - vyi, dvz = VZ[j] - vzi;
			ax += lv * dvx;
			ay += lv * dvy;
			az += lv * dvz;
			if (cohesion > 0) {
				const double q = r / h;
				const double ck = (cohesion * (1 - q) * (0.5 - q) * (0.5 - q) * 30) / (3.141592653589793 * h2 * rho0);
				ax -= (ck * ex) / r;
				ay -= (ck * ey) / r;
				az -= (ck * ez) / r;
			}
			if (fire) {
				if (need_vort) {
					const double s = 1.0 / rj;
					wxs += s * (dvy * gz - dvz * gy);
					wys += s * (dvz * gx - dvx * gz);
					wzs += s * (dvx * gy - dvy * gx);
				}
				if (diffusion > 0) {
					dT += ((diffusion * visc_l * hr) / rj) * ((double)T[j] - (double)T[i]);
				}
			}
		}
		FX[i] = (float)ax;
		FY[i] = (float)(ay - gravity);
		FZ[i] = (float)az;
		if (fire) {
			WX[i] = (float)wxs;
			WY[i] = (float)wys;
			WZ[i] = (float)wzs;
			DT[i] = (float)dT;
		}
	}

	if (!fire) {
		if (xsph > 0) {
			// XSPH: скорость тянется к средней по соседству
			for (int i = 0; i < N; i++) {
				double sx = 0, sy = 0, sz = 0;
				const int64_t b = (int64_t)i * MAXN;
				for (int c = 0; c < nn[i]; c++) {
					const int32_t j = nb[b + c];
					const double ex = (double)px[j] - px[i], ey = (double)py[j] - py[i], ez = (double)pz[j] - pz[i];
					const double d = h2 - (ex * ex + ey * ey + ez * ez);
					if (d <= 0) {
						continue;
					}
					const double w = (poly6 * d * d * d * 2) / ((double)D[i] + D[j]);
					sx += w * ((double)VX[j] - VX[i]);
					sy += w * ((double)VY[j] - VY[i]);
					sz += w * ((double)VZ[j] - VZ[i]);
				}
				WX[i] = (float)sx;
				WY[i] = (float)sy;
				WZ[i] = (float)sz;
			}
			for (int i = 0; i < N; i++) {
				VX[i] = (float)(VX[i] + xsph * WX[i]);
				VY[i] = (float)(VY[i] + xsph * WY[i]);
				VZ[i] = (float)(VZ[i] + xsph * WZ[i]);
			}
		}
		return;
	}

	// --- удержание вихрей
	if (need_vort) {
		for (int i = 0; i < N; i++) {
			double ex = 0, ey = 0, ez = 0;
			const double xi = px[i], yi = py[i], zi = pz[i];
			const int64_t b = (int64_t)i * MAXN;
			const double wi = std::sqrt((double)WX[i] * WX[i] + (double)WY[i] * WY[i] + (double)WZ[i] * WZ[i]);
			for (int c = 0; c < nn[i]; c++) {
				const int32_t j = nb[b + c];
				const double dx = xi - px[j], dy = yi - py[j], dz = zi - pz[j];
				const double r2 = dx * dx + dy * dy + dz * dz;
				if (r2 >= h2) {
					continue;
				}
				double r = std::sqrt(r2);
				if (r == 0) {
					r = 1e-6;
				}
				const double hr = h - r;
				const double g = (spiky_g * hr * hr) / r;
				const double wj = std::sqrt((double)WX[j] * WX[j] + (double)WY[j] * WY[j] + (double)WZ[j] * WZ[j]);
				const double s = (wj - wi) / D[j];
				ex += s * g * dx;
				ey += s * g * dy;
				ez += s * g * dz;
			}
			const double len = std::sqrt(ex * ex + ey * ey + ez * ez);
			if (len > 1e-6) {
				const double nx = ex / len, ny = ey / len, nz = ez / len;
				FX[i] = (float)(FX[i] + vorticity * (ny * WZ[i] - nz * WY[i]));
				FY[i] = (float)(FY[i] + vorticity * (nz * WX[i] - nx * WZ[i]));
				FZ[i] = (float)(FZ[i] + vorticity * (nx * WY[i] - ny * WX[i]));
			}
		}
	}

	// --- плавучесть, сопротивление, тепло
	double mean_rho = 0;
	for (int i = 0; i < N; i++) {
		mean_rho += D[i];
	}
	mean_rho = mean_rho / N;
	if (mean_rho == 0 || std::isnan(mean_rho)) {
		mean_rho = 1.0;
	}
	const double t_max = std::max(t_amb + 1, max_temp);
	for (int i = 0; i < N; i++) {
		const double Tt = std::max(1.0, (double)T[i]);
		FY[i] = (float)(FY[i] + buoyancy * (1 - t_amb / Tt));
		FX[i] = (float)(FX[i] - air_drag * VX[i]);
		FY[i] = (float)(FY[i] - air_drag * VY[i]);
		FZ[i] = (float)(FZ[i] - air_drag * VZ[i]);
		double t = Tt + DT[i] * dt;
		if (FU[i] > 0 && t > ignition) {
			const double burn = std::min((double)FU[i], burn_rate * dt);
			FU[i] = (float)(FU[i] - burn);
			t += heat_release * burn;
		}
		const double x = (t - t_amb) / (t_max - t_amb);
		const double exposed = 1 - std::min(1.0, D[i] / mean_rho);
		t -= ((cooling + entrainment * exposed) * (t - t_amb) + radiative * x * x * x * x * (t_max - t_amb)) * dt;
		T[i] = (float)std::min(t_max * 1.5, std::max(t_amb * 0.5, t));
	}
}
