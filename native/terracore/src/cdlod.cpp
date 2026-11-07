#include "cdlod.h"

#include <cmath>

namespace terra {

static inline int64_t floor_div(double a, double b) {
	return (int64_t)std::floor(a / b);
}

double Cdlod::dist(int q, int64_t ix, int64_t iz) const {
	const double s = node_size(q);
	const double x0 = double(ix) * s, z0 = double(iz) * s;
	const double dx = std::fmax(std::fmax(x0 - p.cam_x, p.cam_x - (x0 + s)), 0.0);
	const double dz = std::fmax(std::fmax(z0 - p.cam_z, p.cam_z - (z0 + s)), 0.0);
	return std::sqrt(dx * dx + dz * dz + p.cam_h * p.cam_h);
}

bool Cdlod::visible(int q, int64_t ix, int64_t iz) const {
	if (fr.empty()) {
		return true;
	}
	const double s = node_size(q);
	const double x0 = double(ix) * s - p.origin_x, z0 = double(iz) * s - p.origin_z;
	for (const Plane4 &pl : fr) {
		const double vx = pl.nx > 0 ? x0 : x0 + s;
		const double vy = pl.ny > 0 ? p.h_lo : p.h_hi;
		const double vz = pl.nz > 0 ? z0 : z0 + s;
		if (pl.nx * vx + pl.ny * vy + pl.nz * vz - pl.d > 0.0) {
			return false;
		}
	}
	return true;
}

void Cdlod::add(int q, double x0, double z0, double s, int cells) {
	if ((int)nodes.size() >= p.max_nodes) {
		return;
	}
	const double r = range_of(q);
	nodes.push_back({ x0, z0, s, q, r * p.morph_frac, r, cells });
}

bool Cdlod::sel(int q, int64_t ix, int64_t iz) {
	visited++;
	const double d = dist(q, ix, iz);
	if (d > range_of(q)) {
		return false;
	}
	if (!visible(q, ix, iz)) {
		return true;
	}
	const double s = node_size(q);
	if (q <= p.min_level || d > range_of(q - 1)) {
		add(q, double(ix) * s, double(iz) * s, s, p.grid);
		return true;
	}
	for (int j = 0; j < 2; j++) {
		for (int i = 0; i < 2; i++) {
			const int64_t cix = ix * 2 + i, ciz = iz * 2 + j;
			if (!sel(q - 1, cix, ciz)) {
				const double cs = node_size(q - 1);
				// четверть дальше R_{q−1} — на уровне родителя q (сетка G/2 по площади ребёнка)
				add(q, double(cix) * cs, double(ciz) * cs, cs, p.grid / 2);
			}
		}
	}
	return true;
}

void Cdlod::select() {
	nodes.clear();
	visited = 0;
	const int top = p.max_level;
	const double s = node_size(top), r = range_of(top);
	const int64_t ix0 = floor_div(p.cam_x - r, s), ix1 = floor_div(p.cam_x + r, s);
	const int64_t iz0 = floor_div(p.cam_z - r, s), iz1 = floor_div(p.cam_z + r, s);
	for (int64_t iz = iz0; iz <= iz1; iz++) {
		for (int64_t ix = ix0; ix <= ix1; ix++) {
			sel(top, ix, iz);
		}
	}
}

void Cdlod::to_buffer(std::vector<float> &out) const {
	out.assign(nodes.size() * 16, 0.0f);
	for (size_t i = 0; i < nodes.size(); i++) {
		const Node &n = nodes[i];
		float *o = out.data() + i * 16;
		o[0] = (float)n.size;
		o[3] = (float)(n.x0 - p.origin_x);
		o[5] = 1.0f;
		o[10] = (float)n.size;
		o[11] = (float)(n.z0 - p.origin_z);
		o[12] = (float)n.level;
		o[13] = (float)n.ms;
		o[14] = (float)n.me;
		o[15] = (float)n.cells;
	}
}

} // namespace terra
