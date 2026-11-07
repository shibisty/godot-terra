// terracore V0: объём материала (кора) и бейк карт. См. volume.h.
#include "volume.h"
#include "bark_fracture.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <atomic>
#include <thread>

namespace terra {

namespace {

inline uint32_t vhash(int32_t a, int32_t b, uint32_t s) {
	uint32_t h = (uint32_t)a * 0x8da6b343u ^ (uint32_t)b * 0xd8163841u ^ s * 0xcb1ab31fu;
	h ^= h >> 15;
	h *= 0x2c1b3c6du;
	h ^= h >> 12;
	h *= 0x297a2d39u;
	h ^= h >> 15;
	return h;
}

inline uint32_t fh_mix(int32_t a, int32_t b) {
	uint32_t h = (uint32_t)a * 0x9e3779b1u + (uint32_t)b * 0x85ebca77u + 0x165667b1u;
	h ^= h >> 15;
	h *= 0x2c1b3c6du;
	h ^= h >> 13;
	return h;
}

inline float h01(int32_t a, int32_t b, uint32_t s) {
	return (vhash(a, b, s) & 0xffffff) / 16777216.0f;
}

inline int pmod(int a, int n) {
	int r = a % n;
	return r < 0 ? r + n : r;
}

inline float smooth5(float t) {
	return t * t * t * (t * (t * 6.0f - 15.0f) + 10.0f);
}

inline float sstep(float a, float b, float x) {
	if (b == a) {
		return x < a ? 0.0f : 1.0f;
	}
	float t = std::clamp((x - a) / (b - a), 0.0f, 1.0f);
	return t * t * (3.0f - 2.0f * t);
}

// периодический шум значений: u, v — в ячейках решётки, период px × py ячеек → [-1, 1]
float pnoise(float u, float v, int px, int py, uint32_t seed) {
	const int iu = (int)std::floor(u), iv = (int)std::floor(v);
	const float fu = smooth5(u - iu), fv = smooth5(v - iv);
	const int u0 = pmod(iu, px), u1 = pmod(iu + 1, px), v0 = pmod(iv, py), v1 = pmod(iv + 1, py);
	const float a = h01(u0, v0, seed), b = h01(u1, v0, seed), c = h01(u0, v1, seed), d = h01(u1, v1, seed);
	return (a + (b - a) * fu + (c - a) * fv + (a - b - c + d) * fu * fv) * 2.0f - 1.0f;
}

// периодический по x, y шум значений в 3D (z — без периода): u, v, w — в ячейках
float pnoise3(float u, float v, float w, int px, int py, uint32_t seed) {
	const int iu = (int)std::floor(u), iv = (int)std::floor(v), iw = (int)std::floor(w);
	const float fu = smooth5(u - iu), fv = smooth5(v - iv), fw = smooth5(w - iw);
	float c[8];
	for (int k = 0; k < 8; k++) {
		const int a = pmod(iu + (k & 1), px), b = pmod(iv + ((k >> 1) & 1), py), z = iw + (k >> 2);
		c[k] = h01(a + z * 7919, b, seed);
	}
	const float x0 = c[0] + (c[1] - c[0]) * fu, x1 = c[2] + (c[3] - c[2]) * fu;
	const float x2 = c[4] + (c[5] - c[4]) * fu, x3 = c[6] + (c[7] - c[6]) * fu;
	const float y0 = x0 + (x1 - x0) * fv, y1 = x2 + (x3 - x2) * fv;
	return (y0 + (y1 - y0) * fw) * 2.0f - 1.0f;
}

// 3D fbm (как плотность рельефа в GPU Gems 3, гл. 1): октавы со сдвигом и поворотом осей, затухание gain
float pfbm3(float x, float y, float z, float sx, float sy, float l, float aspect, int oct, float gain, uint32_t seed) {
	int px = std::max(1, (int)std::lround(sx / l)), py = std::max(1, (int)std::lround(sy / (l * aspect)));
	float amp = 1.0f, sum = 0.0f, norm = 0.0f;
	float lz = l;
	for (int o = 0; o < oct; o++) {
		// сдвиг по z на октаву — нет совпадения узлов решёток октав (без «сетки»)
		sum += amp * pnoise3(x / sx * px, y / sy * py, z / lz + o * 0.37f, px, py, seed + o * 131u);
		norm += amp;
		amp *= gain;
		px *= 2;
		py *= 2;
		lz *= 0.5f;
	}
	return sum / norm;
}

// периодический fbm с затуханием gain (как «Detail / Roughness» шума Blender)
float pfbm_g(float x, float y, float sx, float sy, float lx, float ly, int oct, float gain, uint32_t seed) {
	int px = std::max(1, (int)std::lround(sx / lx)), py = std::max(1, (int)std::lround(sy / ly));
	float amp = 1.0f, sum = 0.0f, norm = 0.0f;
	for (int o = 0; o < oct; o++) {
		sum += amp * pnoise(x / sx * px, y / sy * py, px, py, seed + o * 131u);
		norm += amp;
		amp *= gain;
		px *= 2;
		py *= 2;
	}
	return sum / norm;
}

// периодический fbm: x, y — м; период тайла sx × sy; базовая длина волны lx × ly (подгоняется под период)
float pfbm(float x, float y, float sx, float sy, float lx, float ly, int oct, uint32_t seed) {
	int px = std::max(1, (int)std::lround(sx / lx)), py = std::max(1, (int)std::lround(sy / ly));
	float amp = 1.0f, sum = 0.0f, norm = 0.0f;
	for (int o = 0; o < oct; o++) {
		sum += amp * pnoise(x / sx * px, y / sy * py, px, py, seed + o * 131u);
		norm += amp;
		amp *= 0.5f;
		px *= 2;
		py *= 2;
	}
	return sum / norm;
}

// периодический анизотропный Вороной: ячейки nu × nv на период, вытянуты по y в aspect раз
struct Vor {
	int nu = 1, nv = 1;
	float cu = 0, cv = 0, aspect = 1, jitter = 0.8f, branch = 0;
	bool keep_cross = false;   // вторичные: оставлять поперечные трещины, продольные — перемычки
	uint32_t seed = 1;

	void setup(float sx, float sy, float size, float asp, float jit, float br, uint32_t sd) {
		aspect = asp;
		jitter = jit;
		branch = br;
		seed = sd;
		nu = std::max(1, (int)std::lround(sx / size));
		nv = std::max(1, (int)std::lround(sy / (size * asp)));
		cu = sx / nu;
		cv = sy / nv;
	}

	void pt(int i, int j, float &px, float &py) const {
		const int wi = pmod(i, nu), wj = pmod(j, nv);
		px = (i + 0.5f + (h01(wi, wj, seed) - 0.5f) * jitter) * cu;
		py = (j + 0.5f + (h01(wi, wj, seed + 7u) - 0.5f) * jitter) * cv;
	}

	float rnd(int i, int j, uint32_t k) const {
		return h01(pmod(i, nu), pmod(j, nv), seed + k);
	}

	bool bridged(int i1, int j1, int i2, int j2, float ny) const {
		const int a = pmod(i1, nu) + pmod(j1, nv) * 4099, b = pmod(i2, nu) + pmod(j2, nv) * 4099;
		const float r = h01(std::min(a, b), std::max(a, b), seed + 991u);
		return keep_cross ? r < branch * (1.0f - ny * ny) + (1.0f - branch) * 0.35f : r < branch * ny * ny;
	}

	// b — расстояние до ближайшей (не перемычки) границы, hv — гладкое случайное поле ячеек (−0.5..0.5)
	void eval(float x, float y, float &b, int &oi, int &oj, float &hv) const {
		const float ky = 1.0f / aspect;
		const int ci = (int)std::floor(x / cu), cj = (int)std::floor(y / cv);
		float best = 1e30f;
		int bi = 0, bj = 0;
		float bx = 0, by = 0;
		float pts[25][2];
		int ids[25][2];
		int n = 0;
		for (int dj = -2; dj <= 2; dj++) {
			for (int di = -2; di <= 2; di++) {
				float px, py;
				pt(ci + di, cj + dj, px, py);
				pts[n][0] = px;
				pts[n][1] = py;
				ids[n][0] = ci + di;
				ids[n][1] = cj + dj;
				const float dx = x - px, dy = (y - py) * ky;
				const float d2 = dx * dx + dy * dy;
				if (d2 < best) {
					best = d2;
					bi = ci + di;
					bj = cj + dj;
					bx = px;
					by = py;
				}
				n++;
			}
		}
		float hs = 0, ws = 0;
		const float sig2 = 0.35f * cu * cu;
		b = 1e30f;
		for (int k = 0; k < n; k++) {
			const float dx = x - pts[k][0], dy = (y - pts[k][1]) * ky;
			const float wgt = std::exp(-(dx * dx + dy * dy) / sig2);
			hs += wgt * (rnd(ids[k][0], ids[k][1], 3u) - 0.5f);
			ws += wgt;
			if (ids[k][0] == bi && ids[k][1] == bj) {
				continue;
			}
			float ux = pts[k][0] - bx, uy = (pts[k][1] - by) * ky;
			const float ul = std::sqrt(ux * ux + uy * uy);
			if (ul < 1e-9f) {
				continue;
			}
			ux /= ul;
			uy /= ul;
			const float mx = (pts[k][0] + bx) * 0.5f, my = (pts[k][1] + by) * 0.5f;
			const float dist = -((x - mx) * ux + (y - my) * ky * uy);
			if (dist > b) {
				continue;
			}
			if (branch > 0.0f && bridged(bi, bj, ids[k][0], ids[k][1], uy)) {
				continue;
			}
			b = dist;
		}
		b = std::max(0.0f, b);
		oi = bi;
		oj = bj;
		hv = ws > 0 ? hs / ws : 0.0f;
	}
};

// Иерархия масштабов (как у настоящей коры): гребни (крупные пластины, главные борозды) → пластины внутри
// гребней (вторичные трещины, мельче и не везде) → бороздки и зерно. Область тайла («режим») меняет
// раздробленность: где гребни цельные и длинные, где разбиты на мелкие пластины.
struct Bark {
	VolumeParams p;
	Vor ridge, plate, flk, mic;   // mic — мелкая сетка трещинок на верхах (третий ярус)
	FractureField frac;      // режим «рост и разрывы» (p.fracture > 0): борозды — из симуляции, не из ячеек
	float fvy = 1;
	float cu = 0;   // поперечник гребня
	float z_top0 = 0, z_inner0 = 0, z_wood0 = 0;
	float depth = 0;   // фактическая глубина объёма (м)

	explicit Bark(const VolumeParams &q) : p(q) {
		const float rs = std::max(1.0f, p.ridge);
		ridge.setup(p.size_x, p.size_y, p.plate * rs, p.aspect * (rs > 1.0f ? 1.25f : 1.0f), p.jitter, p.branch, p.seed);
		plate.setup(p.size_x, p.size_y, p.plate, std::max(1.0f, p.aspect * 0.6f), p.jitter, 0.85f, p.seed + 5003u);
		plate.keep_cross = true;
		if (p.micro_cracks > 0.0f) {
			mic.setup(p.size_x, p.size_y, p.micro_cell, p.micro_aspect, 0.9f, 0.45f, p.seed + 9001u);
		}
		if (p.flakes > 0.0f) {
			flk.setup(p.size_x, p.size_y, p.flake_size, p.flake_aspect, 0.9f, 0.0f, p.seed + 7001u);
		}   // внутри гребня — в основном поперечные надломы, часть перемычками
		cu = ridge.cu;
		if (p.fracture > 0.0f) {
			FractureParams fp;
			fp.size_x = p.size_x;
			fp.size_y = p.size_y;
			fp.rows = std::max(16, (int)std::lround(p.size_y / 0.0014f));   // полосы 1.4 мм — не зависят от разрешения бейка
			fp.g0 = p.f_g0;
			fp.steps = p.f_steps;
			fp.strain = p.f_strain;
			fp.kf = p.f_kf;
			fp.inglis = p.f_inglis;
			fp.jitter = p.f_jitter;
			fp.follow = p.f_follow;
			fp.weakness = p.f_weakness;
			fp.max_len = p.f_max_len;
			fp.speed = std::max(1, (int)p.f_speed);
			fp.ke = p.f_ke;
			fp.open_len = p.f_open_len;
			fp.tip = p.f_tip;
			fp.open_aspect = p.f_open_aspect;
			fp.join = p.f_join;
			fp.min_w = p.f_min_w;
			fp.gap = p.f_gap;
			fp.slant = p.f_slant;
			fp.flow = p.f_flow;
			fp.flow_scale = p.f_flow_scale;
			fp.smooth_rows = std::max(0, (int)p.f_smooth);
			fp.seed = p.seed;
			frac = bark_fracture(fp);
			fvy = p.size_y / fp.rows;
			build_segs();
		}
		const float headroom = 1.5f * (p.plate_hvar + p.dome + p.plate_noise) + p.flake_step + p.ribbon_lift + p.ribbon_t + 1.5f * p.block_h + p.tilt * p.plate * p.aspect * 0.7f + p.flake_tilt * p.flake_size * p.flake_aspect + p.flake_curl + 1.6f * p.crumble + p.cross_h + 0.6f * p.cross_tilt * p.cross_sp;
		// глубина объёма — не меньше, чем нужно слоям (иначе дно уходит под z = 0: там «сплошное», тени горизонта
		// и AO врут пятнами)
		depth = std::max(p.depth, headroom + p.bark_t + p.inner_t + 0.25f * p.inner_t + 2.0f * p.fibre + 0.002f);
		z_top0 = depth - headroom;
		z_inner0 = z_top0 - p.bark_t;
		z_wood0 = z_inner0 - p.inner_t;
	}

	// оси трещин — отрезки между соседними полосами (u в долях окружности, ширина на концах): расстояние до
	// борозды считается в 2D до этих отрезков — у конца трещины скруглённый клин, нет ступеней на границах полос
	struct Seg {
		float u0, du, w0, w1;
		int crack;
		bool point;   // трещина в одну полосу
	};
	std::vector<std::vector<Seg>> segs;   // по промежуткам полос: r → r + 1
	float seg_wmax = 0, seg_reach = 0;

	void build_segs() {
		const int R = (int)frac.rows.size();
		segs.assign(R, {});
		for (int r = 0; r < R; r++) {
			const auto &ra = frac.rows[r];
			const auto &rb = frac.rows[(r + 1) % R];
			const auto &rp = frac.rows[(r - 1 + R) % R];
			for (const Fracture &a : ra) {
				seg_wmax = std::max(seg_wmax, a.w);
				const Fracture *m = nullptr;
				for (const Fracture &b : rb) {
					if (b.crack == a.crack) {
						m = &b;
						break;
					}
				}
				if (m) {
					float du = m->u - a.u;
					du -= std::round(du);
					segs[r].push_back({ a.u, du, a.w, m->w, a.crack, false });
				} else {
					bool prev = false;
					for (const Fracture &b : rp) {
						if (b.crack == a.crack) {
							prev = true;
							break;
						}
					}
					if (!prev) {
						segs[r].push_back({ a.u, 0.0f, a.w, a.w, a.crack, true });
					}
				}
			}
		}
		seg_reach = std::max(std::clamp(0.5f * cu, 0.004f, 0.03f), std::min(0.04f, p.dome_r)) + 0.5f * seg_wmax + p.edge_jag;
	}

	// ближайшая к (x, y) кромка трещины: расстояние до оси, полуширина там; false — дальше seg_reach
	bool seg_nearest(float x, float y, float &dist, float &hw) const {
		const int R = (int)segs.size();
		const float fy = y / fvy - 0.5f;
		const int j0 = (int)std::floor(fy);
		const int K = (int)std::ceil(seg_reach / fvy) + 1;
		float best = 1e9f;
		bool any = false;
		for (int g = j0 - K; g <= j0 + K; g++) {
			const float ay = (g + 0.5f) * fvy;
			for (const Seg &sg : segs[pmod(g, R)]) {
				float dx = x - sg.u0 * p.size_x;
				dx -= p.size_x * std::round(dx / p.size_x);
				const float ex = sg.du * p.size_x;
				if (std::fabs(dx) - std::fabs(ex) > seg_reach + 0.5f * seg_wmax) {
					continue;
				}
				const float dy = y - ay;
				float t;
				float ex2 = ex, ey2 = fvy;
				if (sg.point) {
					ex2 = 0.0f;
					ey2 = 0.0f;
					t = 0.0f;
				} else {
					t = std::clamp((dx * ex2 + dy * ey2) / (ex2 * ex2 + ey2 * ey2), 0.0f, 1.0f);
				}
				const float qx = dx - ex2 * t, qy = dy - ey2 * t;
				const float d = std::sqrt(qx * qx + qy * qy);
				const float w = sg.w0 + (sg.w1 - sg.w0) * t;
				const float e = d - 0.5f * w;
				if (e < best) {
					best = e;
					dist = d;
					hw = 0.5f * w;
					any = true;
				}
			}
		}
		return any && best < seg_reach;
	}

	float cell_rand(int i, int j, uint32_t k) const {
		return ridge.rnd(i, j, k);
	}

	struct Sample {
		float top;     // верх пластины в точке (м)
		float b;       // до главной борозды (м)
		float b2;      // до вторичной трещины (м)
		float d2;      // глубина вторичной трещины здесь (м), 0 — нет
		int ci, cj;    // гребень-владелец
		float cross_cv = 0.0f;   // оттенок блока между поперечными надломами (−1..1)
		float b3 = 1e9f, d3 = 0.0f, w3 = 0.0f;   // поперечный надлом: расстояние, глубина, ширина
		float b4 = 1e9f, d4 = 0.0f;   // мелкая трещинка: расстояние, глубина
		float floor_z; // дно главной борозды
		float wmul;    // ширина борозды здесь
		float rlo = 1, rhi = 0; // отслоившаяся лента волокон: низ и верх (rhi ≤ rlo — нет)
		float ftop = 0, fbot = 1;   // чешуйка пробки над этим местом: низ / верх (fbot ≥ ftop — щель между чешуйками)
		float fund = 0;             // верх коры под чешуйками
		float pit_z = 0, pit_r2 = -1, pit_d2 = 0;   // пора: глубина центра, r², квадрат расстояния в плоскости
		float x = 0, y = 0;         // точка (для 3D-шума плотности)
		float scale = 0;        // 1 — сошла чешуйка: виден нижний слой (у сосны — оранжевый)
		float patch = 1;        // берёза: 1 — тёмное пятно старой коры (трещины есть), 0 — гладкая береста
		float lent = 0;         // берёза: чечевичка (тёмный поперечный штрих)
	};

	// раздробленность (0 — цельные гребни, 1 — мелкие пластины), низкая частота по тайлу
	float regime(float x, float y) const {
		const float r = pfbm(x, y, p.size_x, p.size_y, p.size_x * 0.5f, p.size_y * 0.5f, 2, p.seed + 211u);
		return std::clamp(p.fragment + 0.8f * r, 0.0f, 1.0f);
	}

	Sample sample(float x0, float y0) const {
		// искривление: трещины и пластины следуют извилистому течению волокон
		const float wa = p.warp * cu;
		const float x = x0 + wa * pfbm(x0, y0, p.size_x, p.size_y, cu * 1.2f, cu * p.aspect * 0.8f, 3, p.seed + 83u);
		const float y = y0 + wa * p.aspect * 0.5f * pfbm(x0, y0, p.size_x, p.size_y, cu * 1.5f, cu * p.aspect, 2, p.seed + 89u);
		Sample s;
		s.x = x0;
		s.y = y0;
		float hv;
		ridge.eval(x, y, s.b, s.ci, s.cj, hv);
		float frac_hw = -1.0f, frac_piece = cu;
		if (p.fracture > 0.0f && !frac.rows.empty()) {
			// ближайшая трещина в полосе: расстояние до оси трещины, её полуширина; кусок между соседними
			const int R = (int)frac.rows.size();
			// две соседние полосы: трещины по номеру — центр и ширина между ними плавно (без ступенек полос);
			// трещина, которой нет во второй полосе, сходит на нет
			const float fy = y / fvy - 0.5f;
			const int j0 = (int)std::floor(fy);
			const float tj = fy - j0;
			const std::vector<Fracture> &ra = frac.rows[pmod(j0, R)];
			const std::vector<Fracture> &rb = frac.rows[pmod(j0 + 1, R)];
			std::vector<Fracture> row;
			row.reserve(ra.size() + rb.size());
			for (const Fracture &a : ra) {
				const Fracture *m = nullptr;
				for (const Fracture &b : rb) {
					if (b.crack == a.crack) {
						m = &b;
						break;
					}
				}
				if (m) {
					float du = m->u - a.u;
					du -= std::round(du);
					float u = a.u + du * tj;
					u -= std::floor(u);
					row.push_back({ u, a.w + (m->w - a.w) * tj, a.crack, a.age });
				} else {
					row.push_back({ a.u, a.w * (1.0f - tj), a.crack, a.age });
				}
			}
			for (const Fracture &b : rb) {
				bool found = false;
				for (const Fracture &a : ra) {
					if (a.crack == b.crack) {
						found = true;
						break;
					}
				}
				if (!found) {
					row.push_back({ b.u, b.w * tj, b.crack, b.age });
				}
			}
			std::sort(row.begin(), row.end(), [](const Fracture &l, const Fracture &r2) { return l.u < r2.u; });
			if (!row.empty()) {
				const float ux = x / p.size_x;
				float best = 1e9f;
				int bi = 0;
				for (int k = 0; k < (int)row.size(); k++) {
					float d = row[k].u - ux;
					d -= std::round(d);
					const float dm = std::fabs(d) * p.size_x - 0.5f * row[k].w;
					if (dm < best) {
						best = dm;
						bi = k;
					}
				}
				float d = row[bi].u - ux;
				d -= std::round(d);
				s.b = std::fabs(d) * p.size_x;
				frac_hw = 0.5f * row[bi].w;
				const int n = (int)row.size();
				const int left = d > 0 ? (bi - 1 + n) % n : bi, right = d > 0 ? bi : (bi + 1) % n;
				s.ci = row[left].crack;
				s.cj = row[right].crack;
				float span = row[right].u - row[left].u;
				span -= std::floor(span);
				if (n == 1) {
					span = 1.0f;
				}
				frac_piece = span * p.size_x;
				{
					float sd, shw;
					if (seg_nearest(x, y, sd, shw)) {
						// рваная кромка: расстояние до оси с шумом (масштаб ~3 мм) — край борозды не гладкий
						s.b = std::max(0.0f, sd + p.edge_jag * pfbm(x, y, p.size_x, p.size_y, p.jag_scale, p.jag_scale * 1.6f, 3, p.seed + 1401u));
						frac_hw = shw;
					} else {
						s.b = seg_reach + 0.01f;
						frac_hw = 0.0f;
					}
				}
				// высота куска — плавным шумом (номера соседних трещин меняются там, где трещина кончается — без ступеней)
				hv = 0.5f * pfbm(x, y, p.size_x, p.size_y, p.size_x * 0.25f, p.size_y * 0.2f, 2, p.seed + 3u);
			} else {
				s.b = 1e9f;
				frac_hw = 0.0f;
			}
		}
		float b2, hv2;
		int i2, j2;
		plate.eval(x, y, b2, i2, j2, hv2);
		const float reg = regime(x0, y0);
		s.b2 = b2;
		// вторичная трещина: не во всех пластинах (по пластине) и глубже там, где кора раздроблена
		const float on = plate.rnd(i2, j2, 13u) < 0.35f + 0.65f * reg ? 1.0f : 0.0f;
		s.d2 = (p.ridge > 1.0f || p.fracture > 0.0f) ? on * p.fissure_depth * p.sec_depth * (0.4f + 0.9f * reg) : 0.0f;
		float cross_dz = 0.0f;
		if (p.cross > 0.0f && p.fracture > 0.0f) {
			// надломы — неровные линии поперёк, шаг плавно меняется; каждый надлом идёт на ширину ~гребня:
			// «сила» надлома a(x) — плавный шум по x (на концах надлом сужается и мелеет, без обрыва)
			const float sp = p.cross_sp;
			// неровность линии: размах ≤ 3 мм на масштабе не мельче 0,4 шага — иначе линия зигзагом круче 45° и
			// по вертикальному расстоянию рвётся на штрихи
			const float jag = std::min(0.22f * sp, 0.003f) *
					pfbm(x, y, p.size_x, p.size_y, std::max(0.006f, 0.4f * sp), std::max(0.004f, 0.25f * sp), 3, p.seed + 1307u);
			const float tw = 0.35f * pfbm(x, y, p.size_x, p.size_y, 0.05f, 0.08f, 2, p.seed + 1303u);
			const int nkb = std::max(1, (int)std::lround(p.size_y / sp));
			const float thr = 0.35f - 0.7f * p.cross;
			auto act = [&](int k) {
				const int wk = pmod(k, nkb);
				const float n = pfbm(x + 0.37f * sp * h01(wk, 1, p.seed + 1311u), (wk + 0.5f) * sp, p.size_x, p.size_y,
						p.cross_len, sp, 2, p.seed + 1313u + (uint32_t)wk * 7u);
				return sstep(thr - 0.06f, thr + 0.1f, n);
			};
			// надломы — отрезками: по x ячейки ~2 длины надлома, у каждой свой сдвиг полос по y (надломы соседних
			// пластин не на одной высоте — иначе через весь тайл тянется пунктир на одной высоте, а самый глубокий —
			// видимой линией); два слоя ячеек со сдвигом на полъячейки, вес — окно по ячейке (к краю — 0, без ступеней)
			const int ncx = std::max(1, (int)std::lround(p.size_x / std::max(0.01f, 2.0f * p.cross_len)));
			const float cw = p.size_x / ncx;
			float wsum = 0.0f, dz_acc = 0.0f, cv_acc = 0.0f;
			float best_b3 = 1e9f, best_d3 = 0.0f, best_w3 = 0.0f;
			for (int layer = 0; layer < 2; layer++) {
				const float xs = x / cw + 0.5f * layer;
				const int cx = (int)std::floor(xs);
				const float fx = xs - cx;
				const float win = std::sin(3.14159265f * fx);
				const float ww = win * win;
				if (ww < 1e-4f) continue;
				const float oy = (h01(pmod(cx, ncx), 41 + layer, p.seed + 1337u) - 0.5f) * 0.9f;
				const float v = (y + jag) / sp + tw + oy;
				const int kb = (int)std::lround(v);
				const float a = act(kb) * std::sqrt(win);
				if (a > 0.0f) {
					const int wk = pmod(kb, nkb);
					const float b3 = std::fabs(v - kb) * sp;
					const float d3 = a * p.fissure_depth * p.cross_depth * (0.5f + h01(wk, 2, p.seed + 1321u));
					const float w3 = std::sqrt(a) * p.fissure_w * p.cross_w * (0.5f + h01(wk, 3, p.seed + 1323u));
					// ближайший (по краю щели) из двух слоёв
					if (b3 - 0.5f * w3 < best_b3 - 0.5f * best_w3) {
						best_b3 = b3;
						best_d3 = d3;
						best_w3 = w3;
					}
				}
				// уступы: над надломом блок выше / ниже на h_k, к следующему надлому сходит на нет (наклон блока) —
				// непрерывно везде, кроме самих надломов; оттенок блока — так же
				float dz = 0.0f, cv = 0.0f;
				const int k0 = (int)std::floor(v);
				for (int k = k0 - 1; k <= k0; k++) {
					const float t = v - k;
					if (t <= 0.0f || t >= 1.6f) {
						continue;
					}
					const float ak = act(k);
					if (ak <= 0.0f) {
						continue;
					}
					const int wk = pmod(k, nkb);
					const float ramp = 1.0f - t / 1.6f;
					const float hk = (h01(wk, 5, p.seed + 1327u) - 0.5f) * 2.0f;
					dz += ak * ramp * (p.cross_h * hk + p.cross_tilt * sp * 0.5f * (h01(wk, 6, p.seed + 1329u) - 0.3f));
					cv += ak * ramp * (h01(wk, 7, p.seed + 1331u) - 0.5f) * 2.0f;
				}
				dz_acc += ww * dz;
				cv_acc += ww * cv;
				wsum += ww;
			}
			if (best_d3 > 0.0f) {
				s.b3 = best_b3;
				s.d3 = best_d3;
				s.w3 = best_w3;
			}
			if (wsum > 1e-4f) {
				cross_dz += dz_acc / wsum;
				s.cross_cv += cv_acc / wsum;
			}
		}
		if (p.micro_cracks > 0.0f) {
			// третий ярус: сетка трещинок (ячейки ~micro_cell) на верхах гребней, местами — где шум выше порога
			float b4, hv4;
			int i4, j4;
			mic.eval(x, y, b4, i4, j4, hv4);
			const float cov = sstep(0.55f - 1.1f * p.micro_cracks, 0.7f - 1.1f * p.micro_cracks,
					pfbm(x, y, p.size_x, p.size_y, 0.03f, 0.05f, 2, p.seed + 9007u) + 0.5f);
			if (cov > 0.0f) {
				s.b4 = b4;
				s.d4 = cov * p.micro_d * (0.6f + 0.8f * mic.rnd(i4, j4, 3u));
			}
		}
		float top = z_top0 + hv * 2.0f * p.plate_hvar + hv2 * p.plate_hvar * (0.5f + reg) + cross_dz;
		{
			// гребень — выпуклый, пластины внутри — свои малые купола
			// купол — по расстоянию от края борозды, масштаб постоянный (иначе скачки там, где кончается соседняя трещина)
			const float dr = p.dome_r > 0.0f ? p.dome_r : 0.5f * cu;
			const float q = std::clamp((frac_hw >= 0.0f ? s.b - frac_hw : s.b) / dr, 0.0f, 1.0f);
			top += p.dome * (std::sqrt(1.0f - (1.0f - q) * (1.0f - q)) - 0.5f);
			if (s.d2 > 0.0f) {
				const float q2 = std::clamp(b2 / (0.5f * plate.cu), 0.0f, 1.0f);
				top += 0.4f * p.dome * reg * (std::sqrt(1.0f - (1.0f - q2) * (1.0f - q2)) - 0.5f);
			}
		}
		// шероховатость верха: много октав (как шум Blender с Detail 15, Roughness 0.6) — «рваная» поверхность
		top += p.plate_noise * pfbm_g(x, y, p.size_x, p.size_y, p.plate * 0.7f, p.plate * 0.7f * std::max(1.0f, p.aspect * 0.4f),
				std::max(1, (int)p.rough_oct), p.rough_gain, p.seed + 17u);
		if (p.strands > 0.0f) {
			const float sn = pfbm(x, y, p.size_x, p.size_y, p.plate * 0.12f, p.plate * 2.0f, 3, p.seed + 97u);
			top -= p.strands * (1.0f - std::fabs(sn)) * sstep(0.0f, 0.2f * plate.cu, std::min(s.b, b2 + (s.d2 > 0 ? 0.0f : 1.0f)));
		}
		if (p.flake > 0.0f && p.flake_step > 0.0f) {
			const float n2 = pfbm(x, y, p.size_x, p.size_y, p.plate * 0.6f, p.plate * 0.6f * p.aspect, 2, p.seed + 23u);
			const float t = top / p.flake_step + n2 * 1.7f;
			const float st = (std::floor(t) + sstep(0.75f, 1.0f, t - std::floor(t)) - n2 * 1.7f) * p.flake_step;
			top = top + (st - top) * p.flake * (0.4f + 0.6f * reg);
		}
		// блоки: у каждой пластины своя высота и наклон вдоль волокон — уступы на поперечных надломах (дуб, тополь)
		if (p.block_h > 0.0f || p.tilt > 0.0f) {
			float px, py;
			plate.pt(i2, j2, px, py);
			top += p.block_h * ((plate.rnd(i2, j2, 19u) - 0.5f) * 2.0f + 0.5f * (ridge.rnd(s.ci, s.cj, 21u) - 0.5f) * 2.0f);
			top += p.tilt * (y - py) * (plate.rnd(i2, j2, 27u) < 0.5f ? 1.0f : -1.0f);
		}
		// чешуйки сошли: пятна с рваным краем на пластине, ниже на толщину чешуи
		if (p.scales > 0.0f) {
			float n = pfbm(x, y, p.size_x, p.size_y, p.plate * 0.45f, p.plate * 0.6f, 3, p.seed + 431u) +
					(plate.rnd(i2, j2, 23u) - 0.5f) * 0.8f;
			if (p.fracture > 0.0f) {
				// при росте и разрывах слои отходят у кромок пластин (у борозд и надломов) — там и сходят
				const float e = std::min(frac_hw >= 0.0f ? s.b - frac_hw : 1.0f, s.b3);
				n += 0.6f * (1.0f - sstep(0.0f, 0.02f, e)) - 0.2f;
			}
			const float th = 1.0f - 2.0f * p.scales;
			if (n > th) {
				// слоями: где шум выше — сошёл и второй слой (уступы, как у сосны)
				top -= p.scale_t * (n > th + 0.35f ? 2.0f : 1.0f);
				s.scale = 1.0f;
			}
		}
		// берёза: тёмные пятна старой коры (только в них трещины), чечевички — поперечные штрихи
		if (p.patches > 0.0f) {
			// пятна вытянуты вдоль ствола, край рваный (мелкий шум)
			const float pn = pfbm(x0, y0, p.size_x, p.size_y, p.size_x * 0.16f, p.size_y * 0.3f, 3, p.seed + 443u) +
					0.18f * pfbm(x0, y0, p.size_x, p.size_y, p.size_x * 0.025f, p.size_y * 0.02f, 2, p.seed + 447u);
			const float thr = 0.45f - 1.1f * p.patches;   // fbm ≈ ±0.6 — доля площади ≈ patches
			s.patch = sstep(thr - 0.06f, thr + 0.06f, pn);
			top -= 0.6f * p.plate_hvar * (1.0f - s.patch);
		}
		if (p.lenticels > 0.0f) {
			const float rows = std::max(1.0f, std::round(p.size_y / std::max(0.002f, p.lenticel_gap)));
			const float rh = p.size_y / rows;
			const int row = (int)std::floor(y0 / rh);
			const int wr = pmod(row, (int)rows);
			const float yc = (row + 0.5f + (h01(wr, 1, p.seed + 449u) - 0.5f) * 0.6f) * rh;
			const int segs = std::max(1, (int)std::lround(p.size_x / std::max(0.004f, p.lenticel_len * 2.5f)));
			const float sw = p.size_x / segs;
			const float ph = h01(wr, 2, p.seed + 451u) * sw;
			const int sg = (int)std::floor((x0 + ph) / sw);
			const int ws = pmod(sg, segs);
			if (h01(wr, ws, p.seed + 457u) < p.lenticels) {
				const float t = (x0 + ph) / sw - sg;
				const float len = p.lenticel_len / sw * (0.5f + h01(wr, ws, p.seed + 461u));
				const float th = 0.0007f * (0.6f + 0.8f * h01(wr, ws, p.seed + 463u));
				if (t < len && std::fabs(y0 - yc) < th * std::sin(3.14159f * t / len)) {
					s.lent = 1.0f;
					top -= 0.0004f;
				}
			}
		}
		s.top = top;
		s.wmul = 0.55f + 0.9f * (0.5f + 0.5f * pfbm(x, y, p.size_x, p.size_y, cu * 0.6f, cu * 1.2f, 2, p.seed + 101u));
		if (frac_hw >= 0.0f) {
			s.wmul = frac_hw / std::max(1e-6f, p.fissure_w);   // ширина борозды — из симуляции
		}
		const float fv = pfbm(x, y, p.size_x, p.size_y, cu * 0.5f, cu * 1.5f, 2, p.seed + 29u);
		const float zin = z_inner(x0, y0) + 0.0003f;   // те же оси, что у карты h_inner
		s.floor_z = std::max(zin, top - p.fissure_depth * (0.75f + 0.25f * fv) *
				(frac_hw >= 0.0f ? std::clamp(frac_hw / std::max(1e-5f, p.fissure_w), 0.25f, 1.0f) : 1.0f));
		s.d2 = std::min(s.d2, std::max(0.0f, top - zin));   // вторичная трещина не глубже луба
		if (p.ribbons > 0.0f) {
			ribbon(x, y, s);
		}
		if (p.flakes > 0.0f) {
			micro_flake(x, y, s);
		}
		if (p.pits > 0.0f) {
			micro_pit(x0, y0, s);
		}
		return s;
	}

	// мелочь объёмом: чешуйки пробки — слой толщиной flake_t разбит на чешуйки (Вороной flake_size), между ними
	// щели flake_gap; у части чешуек края отходят вверх (curl) — под краем пустота (тень, AO); наклон чешуек свой.
	void micro_flake(float x, float y, Sample &s) const {
		// x, y меняются ниже (искривление) — копии
		float b;
		int fi, fj;
		float hv;
		// неровные края и разный размер чешуек: координаты искривлены шумом масштаба чешуйки
		const float wq = 0.45f * flk.cu;
		const float qx = x + wq * pfbm(x, y, p.size_x, p.size_y, flk.cu * 0.9f, flk.cv * 0.9f, 2, p.seed + 7003u);
		const float qy = y + wq * pfbm(x, y, p.size_x, p.size_y, flk.cu * 0.9f, flk.cv * 0.9f, 2, p.seed + 7007u);
		x = qx;
		y = qy;
		flk.eval(x, y, b, fi, fj, hv);
		if (flk.rnd(fi, fj, 41u) > p.flakes) {
			return;   // здесь чешуйки сошли — поверхность ниже на толщину слоя (виден нижний)
		}
		float cx, cy;
		flk.pt(fi, fj, cx, cy);
		const float tx = (flk.rnd(fi, fj, 43u) - 0.5f) * 2.0f * p.flake_tilt, ty = (flk.rnd(fi, fj, 47u) - 0.5f) * 2.0f * p.flake_tilt;
		const float edge = 1.0f - std::clamp(b / (0.5f * flk.cu), 0.0f, 1.0f);          // 1 — у края чешуйки
		const float curl = p.flake_curl * flk.rnd(fi, fj, 53u) * edge * edge;
		const float lift = tx * (x - cx) + ty * (y - cy) + curl;
		s.fund = s.top - p.flake_t;
		if (b < 0.5f * p.flake_gap) {
			s.fbot = 1;
			s.ftop = 0;     // щель
			return;
		}
		s.fbot = s.fund + std::max(0.0f, lift) * 0.8f + (curl > 0.0f ? curl : 0.0f);
		s.ftop = s.top + lift;
		if (s.ftop < s.fbot + 0.2f * p.flake_t) {
			s.ftop = s.fbot + 0.2f * p.flake_t;
		}
	}

	// поры: полусферы диаметром ~2·pit_r, вдавленные в поверхность (сетка с разбросом)
	void micro_pit(float x, float y, Sample &s) const {
		const float cell = std::max(1e-4f, p.pit_r * 4.0f);
		const int nx = std::max(1, (int)std::lround(p.size_x / cell)), ny = std::max(1, (int)std::lround(p.size_y / cell));
		const float cxs = p.size_x / nx, cys = p.size_y / ny;
		const int ci = (int)std::floor(x / cxs), cj = (int)std::floor(y / cys);
		float best = 1e9f;
		float br = 0;
		for (int dj = -1; dj <= 1; dj++) {
			for (int di = -1; di <= 1; di++) {
				const int i = ci + di, j = cj + dj;
				const int wi = pmod(i, nx), wj = pmod(j, ny);
				if (h01(wi, wj, p.seed + 601u) > p.pits) {
					continue;
				}
				const float px = (i + h01(wi, wj, p.seed + 603u)) * cxs, py = (j + h01(wi, wj, p.seed + 607u)) * cys;
				const float d2 = (x - px) * (x - px) + (y - py) * (y - py) * 0.6f;
				if (d2 < best) {
					best = d2;
					br = p.pit_r * (0.5f + h01(wi, wj, p.seed + 611u));
				}
			}
		}
		if (best < br * br) {
			s.pit_d2 = best;
			s.pit_r2 = br * br;
			s.pit_z = s.top + 0.3f * br;
		}
	}

	// ленты волокон (можжевельник, туя, кипарис): узкие длинные полосы вдоль y лежат на коре, местами
	// отходят — один конец приподнят, под лентой щель (нависание: тень и тёмное AO под ней)
	void ribbon(float x, float y, Sample &s) const {
		const float sp = std::max(p.ribbon_w * 1.6f, 1e-4f);
		const int lanes = std::max(1, (int)std::lround(p.size_x / sp));
		const float lw = p.size_x / lanes;
		const float wander = 0.35f * lw * pfbm(x, y, p.size_x, p.size_y, lw * 3.0f, p.size_y * 0.25f, 2, p.seed + 307u);
		const float xx = x - wander;
		const int lane = (int)std::floor(xx / lw);
		const int wl = pmod(lane, lanes);
		const float cx = (lane + 0.5f + (h01(wl, 7, p.seed + 311u) - 0.5f) * 0.5f) * lw;
		const int segs = std::max(1, (int)std::lround(p.size_y / std::max(0.01f, p.ribbon_len)));
		const float sl = p.size_y / segs;
		const float ph = h01(wl, 3, p.seed + 313u) * sl;
		const float yy = y + ph;
		const int sg = (int)std::floor(yy / sl);
		const int ws = pmod(sg, segs);
		if (h01(wl, ws, p.seed + 317u) >= p.ribbons) {
			return;
		}
		const float t = yy / sl - sg;                           // 0..1 вдоль ленты
		const float len_k = 0.55f + 0.45f * h01(wl, ws, p.seed + 331u);
		if (t > len_k) {
			return;
		}
		const float tt = t / len_k;
		const float hw = 0.5f * p.ribbon_w * (0.6f + 0.8f * h01(wl, ws, p.seed + 337u)) * std::sqrt(std::sin(3.14159265f * tt));
		const float dx = std::fabs(xx - cx);
		if (dx > hw) {
			return;
		}
		// приподнят один конец (отходит, как отслаивающаяся полоса), середина лежит
		const bool up_end = h01(wl, ws, p.seed + 347u) < 0.5f;
		const float e = up_end ? tt : 1.0f - tt;
		const float lift = p.ribbon_lift * h01(wl, ws, p.seed + 349u) * e * e * e;
		const float thick = p.ribbon_t * (1.0f - 0.6f * (dx / std::max(hw, 1e-6f)) * (dx / std::max(hw, 1e-6f)));
		s.rlo = s.top - 0.3f * p.ribbon_t + lift;
		s.rhi = s.rlo + thick;
	}

	float z_inner(float x, float y) const {
		return z_inner0 + 0.25f * p.inner_t * pfbm(x, y, p.size_x, p.size_y, p.plate * 1.3f, p.plate * 2.6f, 2, p.seed + 41u);
	}

	float z_wood(float x, float y) const {
		const float w = z_inner(x, y) - p.inner_t;
		const float f = pfbm(x, y, p.size_x, p.size_y, p.fibre_scale, p.fibre_scale * 24.0f, 3, p.seed + 53u);
		const float g = pfbm(x, y, p.size_x, p.size_y, p.fibre_scale * 0.35f, p.fibre_scale * 12.0f, 2, p.seed + 59u);
		return w + p.fibre * (0.7f * f + 0.3f * g);
	}

	float gap(float t, float z, float floor_z, float fdepth, float wmul) const {
		float w = p.fissure_w * wmul;
		if (t < p.shoulder) {
			const float r = p.shoulder, q = r - t;
			w += r - std::sqrt(std::max(0.0f, r * r - q * q));
		}
		w += p.undercut * sstep(p.lip, p.lip * 2.5f, t);
		// слоистость стенок: пласты пробки по глубине выступают через один — ступеньки и полочки на стенке
		if (p.lamellae > 0.0f) {
			const float ph = t / std::max(1e-5f, p.lamella_step);
			const float f = ph - std::floor(ph);
			w += p.lamellae * (f < 0.5f ? 1.0f : -0.4f) * std::min(1.0f, t / std::max(1e-5f, p.lamella_step));
		}
		// V-образная борозда (дуб, тополь): стенки наклонные, к дну сходятся — освещены частично
		if (p.v_shape > 0.0f) {
			w *= 1.0f + (std::clamp(1.0f - t / std::max(1e-5f, fdepth), 0.0f, 1.0f) - 1.0f) * p.v_shape;
		}
		w *= std::sqrt(std::clamp((z - floor_z) / std::max(1e-5f, 0.3f * fdepth), 0.0f, 1.0f));
		return w;
	}

	// плотность у поверхности: расстояние до поверхности ядра (верх или стенка борозды) + 3D-шум — крошащаяся
	// пробка: поры, наплывы, нависающие крошки (в карте высот так нельзя)
	bool solid_s(const Sample &s, float z) const {
		// у верха и на стенках борозд; у дна (и в узкой щели у дна) шум прогрызал бы чёрные дыры — там нет
		if (p.crumble > 0.0f && s.patch >= 0.5f && s.top - z < p.crumble_reach * p.fissure_depth &&
				(z - s.floor_z > 2.0f * p.crumble || s.b > 2.0f * p.fissure_w * s.wmul)) {
			const float amp = p.crumble;
			const float t = s.top - z;
			float dist = t;                                  // до верха
			if (t > 0.0f && s.top - s.floor_z > 1e-5f && z > s.floor_z) {
				dist = std::min(dist, s.b - gap(t, z, s.floor_z, s.top - s.floor_z, s.wmul));   // до стенки
			} else if (t <= 0.0f && s.top - s.floor_z > 1e-5f) {
				// над бороздой ближайшая кора — кромка, не воображаемый верх (иначе крошки висят мостом над щелью)
				const float g0 = gap(0.0f, s.top, s.floor_z, s.top - s.floor_z, s.wmul);
				if (s.b < g0) {
					dist = std::sqrt(t * t + (g0 - s.b) * (g0 - s.b));
				}
			}
			if (std::fabs(dist) < 1.6f * amp) {
				const float n = pfbm3(s.x, s.y, z, p.size_x, p.size_y, p.crumble_scale, p.crumble_aspect, 4, 0.55f, p.seed + 911u);
				const bool base = solid_base(s, z);
				const float d = (base ? std::fabs(dist) : -std::fabs(dist)) + amp * n;
				return d > 0.0f;
			}
		}
		return solid_base(s, z);
	}

	bool solid_base(const Sample &s, float z) const {
		if (s.rhi > s.rlo && z >= s.rlo && z <= s.rhi) {
			return true;
		}
		if (s.pit_r2 > 0.0f && s.pit_d2 + (z - s.pit_z) * (z - s.pit_z) < s.pit_r2) {
			return false;
		}
		if (p.flakes > 0.0f && s.fund != 0.0f && z > s.fund) {
			// выше нижнего слоя — только тело чешуйки (между её низом и верхом), если здесь кора вообще есть
			if (!(z >= s.fbot && z <= s.ftop)) {
				return false;
			}
			Sample q = s;
			q.top = std::max(s.top, s.ftop);
			return solid_core(q, std::min(z, s.top));
		}
		return solid_core(s, z);
	}

	bool solid_core(const Sample &s, float z) const {
		if (z > s.top) {
			return false;
		}
		if (p.patches > 0.0f && s.patch < 0.5f) {
			return true;   // гладкая береста — без трещин
		}
		const float t = s.top - z;
		// вторичная трещина: мельче и уже, тоже с губой
		if (s.d2 > 0.0f && t < s.d2) {
			const float zf = s.top - s.d2;
			float w2 = p.fissure_w * p.sec_w;
			if (t < p.shoulder * 0.6f) {
				const float r = p.shoulder * 0.6f, q = r - t;
				w2 += r - std::sqrt(std::max(0.0f, r * r - q * q));
			}
			w2 += p.undercut * 0.4f * sstep(p.lip * 0.6f, p.lip * 1.5f, t);
			w2 *= std::sqrt(std::clamp((z - zf) / std::max(1e-5f, 0.35f * s.d2), 0.0f, 1.0f));
			if (s.b2 <= w2) {
				return false;
			}
		}
		if (s.d4 > 0.0f && t < s.d4 && s.b4 <= p.micro_w * (1.0f - 0.7f * t / s.d4)) {
			return false;   // мелкая трещинка
		}
		if (s.d3 > 0.0f && t < s.d3) {
			// поперечный надлом: V-образный, кромка скруглена
			float w3 = s.w3;
			if (t < p.shoulder * 0.5f) {
				const float r = p.shoulder * 0.5f, q = r - t;
				w3 += r - std::sqrt(std::max(0.0f, r * r - q * q));
			}
			w3 *= 1.0f - t / s.d3 * 0.8f;
			if (s.b3 <= w3) {
				return false;
			}
		}
		if (z <= s.floor_z) {
			return true;
		}
		return s.b > gap(t, z, s.floor_z, s.top - s.floor_z, s.wmul);
	}
};

template <typename F>
void parallel_rows(int n, F f) {
	const unsigned hw = std::max(1u, std::min(16u, std::thread::hardware_concurrency()));
	if (hw <= 1 || n < 8) {
		for (int j = 0; j < n; j++) {
			f(j);
		}
		return;
	}
	std::vector<std::thread> pool;
	std::atomic<int> next(0);
	for (unsigned t = 0; t < hw; t++) {
		pool.emplace_back([&]() {
			for (;;) {
				const int j = next.fetch_add(1);
				if (j >= n) {
					break;
				}
				f(j);
			}
		});
	}
	for (auto &th : pool) {
		th.join();
	}
}

inline uint8_t to_srgb8(float c) {
	c = std::clamp(c, 0.0f, 1.0f);
	const float s = c <= 0.0031308f ? c * 12.92f : 1.055f * std::pow(c, 1.0f / 2.4f) - 0.055f;
	return (uint8_t)std::lround(s * 255.0f);
}

} // namespace

void volume_occupancy(const VolumeParams &p, int &w, int &h, int &d, std::vector<uint8_t> &occ) {
	const Bark bk(p);
	const float vx = p.size_x / p.res;
	w = p.res;
	h = std::max(1, (int)std::lround(p.size_y / vx));
	d = std::max(4, (int)std::ceil(bk.depth / vx));
	const float vy = p.size_y / h;
	occ.assign((size_t)w * h * d, 0);
	parallel_rows(h, [&](int j) {
		for (int i = 0; i < w; i++) {
			const Bark::Sample s = bk.sample((i + 0.5f) * vx, (j + 0.5f) * vy);
			for (int k = 0; k < d; k++) {
				occ[((size_t)k * h + j) * w + i] = bk.solid_s(s, (k + 0.5f) * vx) ? 1 : 0;
			}
		}
	});
}

VolumeBake volume_bake(const VolumeParams &p) {
	using clk = std::chrono::steady_clock;
	const auto t0 = clk::now();
	VolumeBake out;
	const Bark bk(p);
	std::vector<uint8_t> occ;
	int w, h, d;
	volume_occupancy(p, w, h, d, occ);
	const float vx = p.size_x / w, vy = p.size_y / h;
	out.w = w;
	out.h = h;
	out.d = d;
	out.texel = vx;
	for (uint8_t v : occ) {
		out.solid += v;
	}
	const auto t1 = clk::now();
	const size_t N = (size_t)w * h;
	out.height.assign(N, 0.0f);
	out.h_inner.assign(N, 0.0f);
	out.h_wood.assign(N, 0.0f);
	std::vector<Bark::Sample> samples(N);
	// видимая поверхность: сверху вниз по столбцу, затем уточнение делением пополам
	parallel_rows(h, [&](int j) {
		for (int i = 0; i < w; i++) {
			const float x = (i + 0.5f) * vx, y = (j + 0.5f) * vy;
			const Bark::Sample s = bk.sample(x, y);
			samples[(size_t)j * w + i] = s;
			const float ztop = std::max(std::max(s.top, s.rhi), s.ftop) + 1e-5f + 1.6f * p.crumble;
			float z = ztop;
			const float step = vx * 0.5f;
			while (z > s.floor_z - 1.6f * p.crumble && !bk.solid_s(s, z)) {
				z -= step;
			}
			z = std::max(z, s.floor_z - 1.6f * p.crumble);
			float lo = z, hi = std::min(ztop, z + step);
			for (int it = 0; it < 8; it++) {
				const float m = 0.5f * (lo + hi);
				if (bk.solid_s(s, m)) {
					lo = m;
				} else {
					hi = m;
				}
			}
			out.height[(size_t)j * w + i] = lo;
			out.h_inner[(size_t)j * w + i] = bk.z_inner(x, y);
			out.h_wood[(size_t)j * w + i] = bk.z_wood(x, y);
		}
	});
	auto H = [&](int i, int j) -> float {
		return out.height[(size_t)pmod(j, h) * w + pmod(i, w)];
	};
	auto occ_at = [&](float x, float y, float z) -> bool {
		if (z < 0.0f) {
			return true;
		}
		const int k = (int)std::floor(z / vx);
		if (k >= d) {
			return false;
		}
		const int i = pmod((int)std::floor(x / vx), w), j = pmod((int)std::floor(y / vy), h);
		return occ[((size_t)k * h + j) * w + i] != 0;
	};
	out.normal.assign(N * 3, 0);
	out.ao.assign(N, 255);
	out.horizon.assign(N * 8, 0);
	out.cavity.assign(N, 128);
	out.albedo.assign(N * 3, 0);
	out.rough.assign(N, 200);
	out.layer.assign(N, 0);
	// направления AO: косинусное полушарие (спираль Фибоначчи)
	const int nr = std::max(4, p.ao_rays);
	std::vector<float> dirs(nr * 3);
	for (int r = 0; r < nr; r++) {
		const float u = (r + 0.5f) / nr;
		const float ct = std::sqrt(1.0f - u), st = std::sqrt(u);
		const float ph = r * 2.39996323f;
		dirs[r * 3] = st * std::cos(ph);
		dirs[r * 3 + 1] = st * std::sin(ph);
		dirs[r * 3 + 2] = ct;
	}
	// размытая высота для полости
	const int br = std::max(1, (int)std::lround(p.plate * 0.25f / vx));
	std::vector<float> blur(N), tmp(N);
	for (int j = 0; j < h; j++) {
		float acc = 0;
		for (int i = -br; i <= br; i++) {
			acc += H(i, j);
		}
		for (int i = 0; i < w; i++) {
			tmp[(size_t)j * w + i] = acc / (2 * br + 1);
			acc += H(i + br + 1, j) - H(i - br, j);
		}
	}
	for (int i = 0; i < w; i++) {
		float acc = 0;
		for (int j = -br; j <= br; j++) {
			acc += tmp[(size_t)pmod(j, h) * w + i];
		}
		for (int j = 0; j < h; j++) {
			blur[(size_t)j * w + i] = acc / (2 * br + 1);
			acc += tmp[(size_t)pmod(j + br + 1, h) * w + i] - tmp[(size_t)pmod(j - br, h) * w + i];
		}
	}
	// мелкая полость (≈ 1.5 мм): щели крошек и чешуек темнее, выступы светлее — контраст на мелком масштабе
	const int br2 = std::max(1, (int)std::lround(0.0015f / vx));
	std::vector<float> blur2(N), tmp2(N);
	for (int j = 0; j < h; j++) {
		float acc = 0;
		for (int i = -br2; i <= br2; i++) {
			acc += H(i, j);
		}
		for (int i = 0; i < w; i++) {
			tmp2[(size_t)j * w + i] = acc / (2 * br2 + 1);
			acc += H(i + br2 + 1, j) - H(i - br2, j);
		}
	}
	for (int i = 0; i < w; i++) {
		float acc = 0;
		for (int j = -br2; j <= br2; j++) {
			acc += tmp2[(size_t)pmod(j, h) * w + i];
		}
		for (int j = 0; j < h; j++) {
			blur2[(size_t)j * w + i] = acc / (2 * br2 + 1);
			acc += tmp2[(size_t)pmod(j + br2 + 1, h) * w + i] - tmp2[(size_t)pmod(j - br2, h) * w + i];
		}
	}
	parallel_rows(h, [&](int j) {
		for (int i = 0; i < w; i++) {
			const size_t id = (size_t)j * w + i;
			const float x = (i + 0.5f) * vx, y = (j + 0.5f) * vy;
			const float z = out.height[id];
			// нормаль (периодические разности)
			const float dx = (H(i + 1, j) - H(i - 1, j)) / (2.0f * vx), dy = (H(i, j + 1) - H(i, j - 1)) / (2.0f * vy);
			float nx = -dx, ny = -dy, nz = 1.0f;
			const float nl = std::sqrt(nx * nx + ny * ny + nz * nz);
			nx /= nl;
			ny /= nl;
			nz /= nl;
			out.normal[id * 3] = (uint8_t)std::lround((nx * 0.5f + 0.5f) * 255.0f);
			out.normal[id * 3 + 1] = (uint8_t)std::lround((ny * 0.5f + 0.5f) * 255.0f);
			out.normal[id * 3 + 2] = (uint8_t)std::lround((nz * 0.5f + 0.5f) * 255.0f);
			// AO лучами по объёму (нависания учитываются), полушарие вокруг нормали
			const float ox = x + nx * vx * 0.75f, oy = y + ny * vx * 0.75f, oz = z + nz * vx * 0.75f;
			float tx = 1, ty = 0, tz = 0;
			if (std::fabs(nx) > 0.9f) {
				tx = 0;
				ty = 1;
			}
			// базис: t ⟂ n
			float dd = tx * nx + ty * ny + tz * nz;
			tx -= dd * nx;
			ty -= dd * ny;
			tz -= dd * nz;
			float tl = std::sqrt(tx * tx + ty * ty + tz * tz);
			tx /= tl;
			ty /= tl;
			tz /= tl;
			const float bx = ny * tz - nz * ty, by = nz * tx - nx * tz, bz = nx * ty - ny * tx;
			const float rot = h01(i, j, p.seed + 77u) * 6.2831853f;
			const float cr = std::cos(rot), sr = std::sin(rot);
			float occl = 0;
			const float st = vx * 0.8f;
			for (int r = 0; r < nr; r++) {
				const float lx = dirs[r * 3] * cr - dirs[r * 3 + 1] * sr, ly = dirs[r * 3] * sr + dirs[r * 3 + 1] * cr;
				const float lz = dirs[r * 3 + 2];
				const float rx = tx * lx + bx * ly + nx * lz, ry = ty * lx + by * ly + ny * lz, rz = tz * lx + bz * ly + nz * lz;
				for (float s = st; s < p.ao_dist; s = s * 1.12f + st * 0.5f) {
					if (occ_at(ox + rx * s, oy + ry * s, oz + rz * s)) {
						occl += 1.0f - 0.5f * s / p.ao_dist;
						break;
					}
				}
			}
			out.ao[id] = (uint8_t)std::lround(std::clamp(1.0f - occl / nr, 0.0f, 1.0f) * 255.0f);
			// горизонт в 8 направлениях: наибольший угол, под которым луч упирается в объём (бисекция по sin)
			for (int k = 0; k < 8; k++) {
				const float a = k * 0.78539816f;
				const float ex = std::cos(a), ey = std::sin(a);
				float lo = 0.0f, hi = 1.0f;
				auto blocked = [&](float sn) -> bool {
					const float cs = std::sqrt(std::max(0.0f, 1.0f - sn * sn));
					for (float s = st; s < p.horizon_dist; s = s * 1.12f + st * 0.5f) {
						if (occ_at(ox + ex * cs * s, oy + ey * cs * s, oz + sn * s)) {
							return true;
						}
					}
					return false;
				};
				if (!blocked(0.0f)) {
					out.horizon[id * 8 + k] = 0;
					continue;
				}
				for (int it = 0; it < 6; it++) {
					const float m = 0.5f * (lo + hi);
					if (blocked(m)) {
						lo = m;
					} else {
						hi = m;
					}
				}
				out.horizon[id * 8 + k] = (uint8_t)std::lround(hi * 255.0f);
			}
			// полость: ниже размытой поверхности — темнее
			const float cav = 0.6f * (z - blur[id]) / std::max(1e-5f, p.fissure_depth * 0.5f) +
					0.4f * std::clamp((z - blur2[id]) / 0.0012f, -1.0f, 1.0f);
			out.cavity[id] = (uint8_t)std::lround(std::clamp(0.5f + 0.5f * cav, 0.0f, 1.0f) * 255.0f);
			// слой и цвет видимой точки
			const Bark::Sample &s = samples[id];
			const float t = s.top - z;
			float c[3];
			float rgh;
			int layer;
			const float pv = (p.fracture > 0.0f ? 0.6f * pfbm(x, y, p.size_x, p.size_y, p.size_x * 0.2f, p.size_y * 0.15f, 2, p.seed + 5u)
					: bk.cell_rand(s.ci, s.cj, 5u) - 0.5f) * 2.0f * p.color_var;
			float pvb = pv;
			if (p.cross > 0.0f) {
				pvb += 0.6f * p.color_var * s.cross_cv;   // у блока свой оттенок (скачком на надломе)
			}
			const float nv = 0.5f * p.color_var * pfbm(x, y, p.size_x, p.size_y, p.plate * 0.2f, p.plate * 0.4f, 3, p.seed + 61u);
			if (p.patches > 0.0f && s.patch < 0.5f) {
				// береста: белая, местами розоватая / серая, чечевички — тёмные
				layer = 0;
				const float bn = 0.5f + 0.5f * pfbm(x, y, p.size_x, p.size_y, p.size_x * 0.2f, p.size_y * 0.05f, 3, p.seed + 467u);
				for (int q = 0; q < 3; q++) {
					c[q] = s.lent > 0.5f ? p.c_fissure[q] * 1.3f : p.c_top[q] * (0.88f + 0.12f * bn) * (1.0f + nv * 0.5f);
				}
				rgh = 0.55f;
			} else if (s.scale > 0.5f && z > out.h_inner[id] + 0.0004f && samples[id].top - z < 0.0015f) {
				// сошедшая чешуйка: нижний слой (у сосны — оранжевый)
				layer = 0;
				for (int q = 0; q < 3; q++) {
					c[q] = p.c_scale[q] * (1.0f + pv * 0.5f + nv);
				}
				rgh = 0.7f;
			} else if (s.rhi > s.rlo && z > s.top + 1e-5f) {
				// лента: выветренная, светлее и серее, с продольной полосатостью
				layer = 0;
				const float st = 0.5f + 0.5f * pfbm(x, y, p.size_x, p.size_y, p.ribbon_w * 0.4f, p.size_y * 0.2f, 2, p.seed + 353u);
				const float lum = 0.299f * p.c_top[0] + 0.587f * p.c_top[1] + 0.114f * p.c_top[2];
				for (int q = 0; q < 3; q++) {
					c[q] = (p.c_top[q] * 0.4f + lum * 0.75f) * (0.85f + 0.3f * st) * (1.0f + pv);
				}
				rgh = p.rough_top;
			} else if (z <= out.h_inner[id] + 0.0004f) {
				layer = 2;
				for (int q = 0; q < 3; q++) {
					c[q] = p.c_inner[q] * (1.0f + nv);
				}
				rgh = 0.7f;
			} else {
				// «щелевость» цвета: глубина от верха, но вне борозды выкрошенные места остаются цветом верха
				// (крошение на тонкой коре давало светлые пятна цвета щели, подогнанного по фото)
				float tc = t;
				if (s.b > bk.gap(0.0f, s.top, s.floor_z, std::max(1e-5f, s.top - s.floor_z), s.wmul)) {
					tc = std::max(0.0f, t - 1.6f * p.crumble);
				}
				const float f = sstep(0.0f, std::max(1e-5f, 0.6f * p.fissure_depth), tc);
				layer = f > 0.5f ? 1 : 0;
				// крупный масштаб цвета (виден издали): выветренные серые участки на верхах гребней, тёмные
				// потёки вдоль волокон, буроватые «свежие» места — пятнами размером в доли тайла
				const float wz = sstep(-0.2f, 0.6f, pfbm(x, y, p.size_x, p.size_y, p.size_x * 0.5f, p.size_y * 0.35f, 3, p.seed + 223u));
				const float streak = sstep(0.25f, 0.8f, pfbm(x, y, p.size_x, p.size_y, p.plate * 1.5f, p.size_y * 0.5f, 2, p.seed + 227u));
				const float grey = p.weather * wz * (1.0f - f);
				const float lum = 0.299f * p.c_top[0] + 0.587f * p.c_top[1] + 0.114f * p.c_top[2];
				// волокна в цвете (тёмные промежутки между тяжами) и цветные полосы вдоль волокон (бурые ↔ серые)
				const float fb = pfbm(x, y, p.size_x, p.size_y, p.plate * 0.09f, p.plate * 3.0f, 3, p.seed + 401u);
				const float fib = 1.0f + p.fibre_contrast * (0.5f - std::fabs(fb)) * 2.0f;
				const float cs = sstep(-0.3f, 0.5f, pfbm(x, y, p.size_x, p.size_y, p.plate * 0.6f, p.size_y * 0.25f, 3, p.seed + 409u));
				for (int q = 0; q < 3; q++) {
					float top_c = p.c_top[q] * (1.0f + pvb);
					top_c = top_c + (p.c_streak[q] - top_c) * cs * p.streak_mix;
					if (p.patches > 0.0f) {
						top_c = p.c_streak[q] * (1.0f + pv);   // берёза: пятно старой коры — тёмное целиком
					}
					top_c = top_c + (lum * 1.25f - top_c) * grey;
					c[q] = (top_c * fib * (1.0f - f) + p.c_fissure[q] * f) * (1.0f + nv) * (1.0f - p.streaks * streak);
				}
				rgh = p.rough_top + (p.rough_fissure - p.rough_top) * f;
			}
			out.layer[id] = (uint8_t)layer;
			// мелкий масштаб цвета: щели темнее, выступы светлее; пятна светлой / тёмной пробки; лишайник точками
			{
				const float cm = std::clamp((z - blur2[id]) / 0.0012f, -1.0f, 1.0f);
				const float k = 1.0f + p.micro_contrast * (cm > 0.0f ? 0.35f * cm : 0.8f * cm);
				const float sp = 1.0f + p.speckle * pfbm(x, y, p.size_x, p.size_y, 0.004f, 0.006f, 3, p.seed + 971u);
				for (int q = 0; q < 3; q++) {
					c[q] *= std::max(0.05f, k * sp);
				}
				if (p.lichen > 0.0f && layer == 0) {
					const float ln = pfbm(x, y, p.size_x, p.size_y, 0.012f, 0.016f, 3, p.seed + 977u) +
							0.5f * pfbm(x, y, p.size_x, p.size_y, 0.002f, 0.002f, 2, p.seed + 983u);
					const float lm = sstep(0.62f - p.lichen, 0.7f - p.lichen, ln) * (cm > -0.3f ? 1.0f : 0.3f);
					for (int q = 0; q < 3; q++) {
						c[q] += (p.c_lichen[q] - c[q]) * lm;
					}
				}
			}
			// мох (ива, тополь в тени): крупные пятна вдоль ствола, больше на склонах гребней и в верхней части борозд,
			// зернистый (подушки), матовый
			if (p.moss > 0.0f && layer < 2) {
				const float big = pfbm(x, y, p.size_x, p.size_y, 0.06f, 0.16f, 3, p.seed + 1501u);
				const float tt = std::clamp(t / std::max(1e-5f, p.fissure_depth), 0.0f, 1.0f);
				const float side = 0.35f + 0.65f * sstep(0.05f, 0.3f, tt) * (1.0f - sstep(0.6f, 0.95f, tt));
				const float grain = pfbm(x, y, p.size_x, p.size_y, 0.0025f, 0.0025f, 2, p.seed + 1503u);
				const float mm = sstep(0.55f - 1.1f * p.moss, 0.75f - 1.1f * p.moss, big * 0.5f + 0.5f + 0.25f * side + 0.15f * grain) * side;
				if (mm > 0.0f) {
					for (int q = 0; q < 3; q++) {
						c[q] += (p.c_moss[q] * (0.8f + 0.4f * (0.5f + 0.5f * grain)) - c[q]) * mm;
					}
					rgh += (0.92f - rgh) * mm;
				}
			}
			for (int q = 0; q < 3; q++) {
				out.albedo[id * 3 + q] = to_srgb8(c[q]);
			}
			out.rough[id] = (uint8_t)std::lround(std::clamp(rgh, 0.0f, 1.0f) * 255.0f);
		}
	});
	const auto t2 = clk::now();
	out.ms_volume = std::chrono::duration<double, std::milli>(t1 - t0).count();
	out.ms_bake = std::chrono::duration<double, std::milli>(t2 - t1).count();
	return out;
}

std::vector<uint8_t> volume_shade(const VolumeBake &b, float az, float el, float amb) {
	const size_t N = (size_t)b.w * b.h;
	std::vector<uint8_t> out(N * 4);
	const float lx = std::cos(el) * std::cos(az), ly = std::cos(el) * std::sin(az), lz = std::sin(el);
	const float sn = std::sin(el);
	const float k = az / 0.78539816f;
	const int i0 = ((int)std::floor(k) % 8 + 8) % 8, i1 = (i0 + 1) % 8;
	const float f = k - std::floor(k);
	auto lin = [](uint8_t v) {
		const float c = v / 255.0f;
		return c <= 0.04045f ? c / 12.92f : std::pow((c + 0.055f) / 1.055f, 2.4f);
	};
	for (size_t i = 0; i < N; i++) {
		const float nx = b.normal[i * 3] / 127.5f - 1.0f, ny = b.normal[i * 3 + 1] / 127.5f - 1.0f,
					nz = b.normal[i * 3 + 2] / 127.5f - 1.0f;
		const float ao = b.ao[i] / 255.0f;
		const float hz = (b.horizon[i * 8 + i0] * (1.0f - f) + b.horizon[i * 8 + i1] * f) / 255.0f;
		const float sh = std::clamp((sn - hz) / 0.06f + 0.5f, 0.0f, 1.0f);
		const float ndl = std::max(0.0f, nx * lx + ny * ly + nz * lz);
		// отражённый свет: стенки и дно щелей освещены светом от соседних стенок (иначе щели чёрные, как на снимке
		// со вспышкой); доля — закрытая часть неба × средняя яркость коры
		const float bounce = (1.0f - ao) * 0.28f * (amb + (1.0f - amb) * 1.6f * sn * 0.5f);
		const float light = amb * ao * (0.6f + 0.4f * nz) + (1.0f - amb) * 1.6f * ndl * sh + bounce;
		for (int q = 0; q < 3; q++) {
			out[i * 4 + q] = to_srgb8(lin(b.albedo[i * 3 + q]) * light);
		}
		out[i * 4 + 3] = 255;
	}
	return out;
}

} // namespace terra
