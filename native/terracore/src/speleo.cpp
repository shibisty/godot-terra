#include "speleo.h"

#include <algorithm>
#include <cmath>

namespace terra {

namespace {

constexpr float kTau = 6.28318530718f;

inline uint32_t sh(uint32_t x) {
	x ^= x >> 16;
	x *= 0x7feb352dU;
	x ^= x >> 15;
	x *= 0x846ca68bU;
	x ^= x >> 16;
	return x;
}

struct R {
	uint32_t s, n = 0;
	R(int32_t a, int32_t b, uint32_t seed) : s(sh((uint32_t)a * 0x9E3779B1u ^ sh((uint32_t)b * 0x85EBCA77u ^ seed))) {}
	float u() { return (sh(s + 0x632BE5ABu * ++n) >> 8) * (1.0f / 16777216.0f); }
	float g() {
		const float a = std::max(1e-6f, u()), b = u();
		return std::sqrt(-2.0f * std::log(a)) * std::cos(kTau * b);
	}
};

// значение шума 2D (сетка 1, гладко)
float vn2(float x, float z, uint32_t seed) {
	const int ix = (int)std::floor(x), iz = (int)std::floor(z);
	float fx = x - ix, fz = z - iz;
	fx = fx * fx * (3 - 2 * fx);
	fz = fz * fz * (3 - 2 * fz);
	auto h = [&](int a, int b) { return (sh((uint32_t)a * 0x9E3779B1u ^ sh((uint32_t)b * 0x85EBCA77u ^ seed)) >> 8) * (1.0f / 16777216.0f); };
	const float a = h(ix, iz), b = h(ix + 1, iz), c = h(ix, iz + 1), d = h(ix + 1, iz + 1);
	return a + (b - a) * fx + (c - a) * fz + (a - b - c + d) * fx * fz;
}

struct Dens {
	const float *d;
	int nx, ny, nz;
	float cell;
	float at(int i, int j, int k) const {
		i = std::clamp(i, 0, nx);
		j = std::clamp(j, 0, ny);
		k = std::clamp(k, 0, nz);
		return d[((size_t)j * (nz + 1) + k) * (nx + 1) + i];
	}
	float sample(float x, float y, float z) const {
		const float fx = std::clamp(x / cell, 0.0f, (float)nx - 1e-3f), fy = std::clamp(y / cell, 0.0f, (float)ny - 1e-3f),
					fz = std::clamp(z / cell, 0.0f, (float)nz - 1e-3f);
		const int i = (int)fx, j = (int)fy, k = (int)fz;
		const float ax = fx - i, ay = fy - j, az = fz - k;
		auto L = [](float a, float b, float t) { return a + (b - a) * t; };
		const float c00 = L(at(i, j, k), at(i + 1, j, k), ax), c10 = L(at(i, j + 1, k), at(i + 1, j + 1, k), ax);
		const float c01 = L(at(i, j, k + 1), at(i + 1, j, k + 1), ax), c11 = L(at(i, j + 1, k + 1), at(i + 1, j + 1, k + 1), ax);
		return L(L(c00, c10, ay), L(c01, c11, ay), az);
	}
	// нормаль в воздух: −∇d
	float ny_air(float x, float y, float z) const {
		const float e = cell * 0.75f;
		const float gx = sample(x + e, y, z) - sample(x - e, y, z), gy = sample(x, y + e, z) - sample(x, y - e, z),
					gz = sample(x, y, z + e) - sample(x, y, z - e);
		const float l = std::sqrt(gx * gx + gy * gy + gz * gz);
		return l > 1e-9f ? -gy / l : 0.0f;
	}
};

// тело вращения вдоль y от y0 до y1 (y1 может быть ниже), радиус rf(t), t: 0 у y0 → 1 у y1; закрыто вершиной на y1,
// если rf(1) ≈ 0, иначе открыто (конец в породе)
template <typename RF>
void spindle(SpeleoMesh &m, float x, float z, float y0, float y1, int rings, RF rf, R &rng, float bump = 0.14f) {
	const int seg = 7;
	const int base = (int)m.pos.size() / 3;
	const float ph = rng.u() * kTau;
	for (int q = 0; q <= rings; q++) {
		const float t = (float)q / rings;
		const float y = y0 + (y1 - y0) * t;
		const float rn = 1.0f + bump * (rng.u() * 2.0f - 1.0f);
		const float r = rf(t) * rn;
		const float ox = (rng.u() - 0.5f) * r * 0.25f, oz = (rng.u() - 0.5f) * r * 0.25f;
		for (int s = 0; s < seg; s++) {
			const float a = ph + kTau * s / seg;
			const float rr = r * (1.0f + 0.08f * (rng.u() * 2.0f - 1.0f));
			m.pos.insert(m.pos.end(), { x + ox + std::cos(a) * rr, y, z + oz + std::sin(a) * rr });
			m.nrm.insert(m.nrm.end(), { 0.0f, 0.0f, 0.0f });
		}
	}
	const bool down = y1 < y0;
	for (int q = 0; q < rings; q++) {
		for (int s = 0; s < seg; s++) {
			const int a = base + q * seg + s, b = base + q * seg + (s + 1) % seg;
			const int c = a + seg, e = b + seg;
			if (!down) {
				m.idx.insert(m.idx.end(), { a, b, c, b, e, c });
			} else {
				m.idx.insert(m.idx.end(), { a, c, b, b, c, e });
			}
		}
	}
	if (rf(1.0f) < 0.01f) {
		// кончик: вершина
		const int tip = (int)m.pos.size() / 3;
		const int last = base + rings * seg;
		float cx = 0, cz = 0;
		for (int s = 0; s < seg; s++) {
			cx += m.pos[(last + s) * 3];
			cz += m.pos[(last + s) * 3 + 2];
		}
		m.pos.insert(m.pos.end(), { cx / seg, y1 + (y1 - y0) * 0.02f, cz / seg });
		m.nrm.insert(m.nrm.end(), { 0.0f, 0.0f, 0.0f });
		for (int s = 0; s < seg; s++) {
			const int a = last + s, b = last + (s + 1) % seg;
			if (!down) {
				m.idx.insert(m.idx.end(), { a, b, tip });
			} else {
				m.idx.insert(m.idx.end(), { a, tip, b });
			}
		}
	}
	m.count++;
}

} // namespace

void speleothems(const float *d, int nx, int ny, int nz, float cell, const float world[3], const SpeleoParams &p,
		SpeleoMesh &out) {
	out = SpeleoMesh();
	if (p.density <= 0.0f) {
		return;
	}
	const Dens D{ d, nx, ny, nz, cell };
	const float sp = 1.0f / std::sqrt(p.density * (p.lava ? 3.0f : 1.0f));
	const int g0x = (int)std::floor(world[0] / sp), g1x = (int)std::ceil((world[0] + p.own_x) / sp);
	const int g0z = (int)std::floor(world[2] / sp), g1z = (int)std::ceil((world[2] + p.own_z) / sp);
	for (int gk = g0z; gk <= g1z; gk++) {
		for (int gi = g0x; gi <= g1x; gi++) {
			R rng(gi, gk, p.seed);
			const float wx = (gi + rng.u()) * sp, wz = (gk + rng.u()) * sp;
			const float x = wx - world[0], z = wz - world[2];
			// натёки — гуще вдоль трещин свода (линии капели): гребни шума
			const float ridge = 1.0f - std::fabs(vn2(wx / 3.5f, wz / 3.5f, p.seed + 11) * 2.0f - 1.0f);
			if (rng.u() > 0.15f + 0.85f * ridge * ridge * ridge) {
				continue;
			}
			if (x < 0.0f || z < 0.0f || x >= p.own_x || z >= p.own_z || x > nx * cell || z > nz * cell) {
				continue;
			}
			// столбец сверху вниз: промежутки воздуха, ограниченные твёрдым сверху и снизу внутри куска
			float prev = D.sample(x, ny * cell, z);
			float ceil_y = -1.0f;
			bool solid_above = prev > 0.0f;
			for (int j = ny - 1; j >= 0; j--) {
				const float y = j * cell;
				const float v = D.sample(x, y, z);
				if (prev > 0.0f && v <= 0.0f) {
					ceil_y = solid_above ? y + cell * (v / (v - prev)) : -1.0f;   // твёрдое → воздух: свод
					if (!solid_above) {
						ceil_y = -1.0f;
					}
				} else if (prev <= 0.0f && v > 0.0f && ceil_y > 0.0f) {
					const float floor_y = y + cell * (v / (v - prev));         // воздух → твёрдое: пол
					const float gap = ceil_y - floor_y;
					const bool c_ok = D.ny_air(x, ceil_y - cell * 0.3f, z) < -0.55f;
					const bool f_ok = D.ny_air(x, floor_y + cell * 0.3f, z) > 0.55f;
					if (gap >= 0.6f) {
						if (p.lava) {
							if (c_ok) {
								const float L = std::clamp(0.08f * std::exp(0.6f * rng.g()), 0.02f, std::min(0.4f, 0.3f * gap));
								const float rb = 0.012f + 0.12f * L;
								spindle(out, x, z, ceil_y + 0.05f, ceil_y - L, 3, [&](float t) { return rb * (1.0f - t) + 0.001f * (t < 1 ? 1 : 0); }, rng);
							}
						} else {
							const float roll = rng.u();
							if (gap < p.column_h && roll < p.column && c_ok && f_ok) {
								const float rc = (0.07f + 0.05f * gap) * (0.6f + 0.8f * rng.u());
								const int rings = std::clamp((int)(gap / 0.25f), 4, 14);
								spindle(out, x, z, floor_y - 0.1f, ceil_y + 0.1f, rings, [&](float t) {
									return rc * (1.0f + 0.9f * std::exp(-t * 7.0f) + 0.9f * std::exp(-(1.0f - t) * 7.0f)); }, rng);
							} else {
								float Lc = 0.0f;
								if (c_ok && roll < p.column + (1.0f - p.column) * 0.75f) {
									Lc = std::clamp(p.len * std::exp(0.7f * rng.g()), 0.06f, std::min(3.0f, 0.45f * gap));
									const float rb = (0.03f + 0.12f * Lc) * (0.7f + 0.6f * rng.u());
									const int rings = std::clamp((int)(Lc / 0.07f), 3, 10);
									spindle(out, x, z, ceil_y + 0.15f, ceil_y - Lc, rings, [&](float t) {
										return t >= 1.0f ? 0.0f : rb * std::pow(1.0f - t, 1.2f) + 0.004f; }, rng);
								}
								const bool mite = (Lc > 0.0f && rng.u() < p.pair) || (Lc == 0.0f && rng.u() < p.stalagmites);
								if (f_ok && mite) {
									const float Lm = std::clamp(p.len * 0.8f * std::exp(0.6f * rng.g()), 0.06f,
											std::max(0.06f, std::min(0.4f * gap, 0.85f * gap - Lc)));
									const float rb = 0.08f + 0.22f * Lm;
									const int rings = std::clamp((int)(Lm / 0.07f), 3, 10);
									spindle(out, x, z, floor_y - 0.15f, floor_y + Lm, rings, [&](float t) {
										return t >= 1.0f ? 0.0f : rb * std::pow(std::max(0.0f, 1.0f - std::pow(t, 2.5f)), 0.5f) * (1.0f + 0.6f * std::exp(-t * 8.0f)); }, rng, 0.05f);
								}
							}
						}
					}
					ceil_y = -1.0f;
				}
				if (v > 0.0f) {
					solid_above = true;
				}
				prev = v;
			}
		}
	}
	// нормали по граням
	const size_t nv = out.pos.size() / 3;
	for (size_t t = 0; t + 2 < out.idx.size(); t += 3) {
		const int a = out.idx[t], b = out.idx[t + 1], c = out.idx[t + 2];
		const float *A = &out.pos[a * 3], *B = &out.pos[b * 3], *C = &out.pos[c * 3];
		const float u[3] = { B[0] - A[0], B[1] - A[1], B[2] - A[2] }, v[3] = { C[0] - A[0], C[1] - A[1], C[2] - A[2] };
		// лицевая сторона в Godot — по часовой стрелке: нормаль наружу = v × u
		const float n[3] = { -(u[1] * v[2] - u[2] * v[1]), -(u[2] * v[0] - u[0] * v[2]), -(u[0] * v[1] - u[1] * v[0]) };
		for (int q : { a, b, c }) {
			out.nrm[q * 3] += n[0];
			out.nrm[q * 3 + 1] += n[1];
			out.nrm[q * 3 + 2] += n[2];
		}
	}
	for (size_t q = 0; q < nv; q++) {
		float *n = &out.nrm[q * 3];
		const float l = std::sqrt(n[0] * n[0] + n[1] * n[1] + n[2] * n[2]);
		if (l > 1e-12f) {
			n[0] /= l;
			n[1] /= l;
			n[2] /= l;
		} else {
			n[1] = 1.0f;
		}
	}
}

} // namespace terra
