#include "material_lab.h"

#include <algorithm>
#include <queue>
#include <cmath>
#include <cstring>
#include <thread>

namespace terra {

namespace {

constexpr float PI_F = 3.14159265358979f;
constexpr int MARGIN = 32;          // запас вокруг тайла, текселей (≥ поле + AO + сглаживание)

inline uint32_t mix32(uint32_t x) {
	x ^= x >> 16;
	x *= 0x7feb352dU;
	x ^= x >> 15;
	x *= 0x846ca68bU;
	x ^= x >> 16;
	return x;
}

inline uint32_t hcomb(uint32_t a, uint32_t b) {
	return mix32(a ^ (b + 0x9e3779b9U + (a << 6) + (a >> 2)));
}

struct Rng {
	uint64_t s;
	explicit Rng(uint32_t seed) : s(((uint64_t)seed << 32) ^ 0x853c49e6748fea9bULL) {
		next();
		next();
	}
	uint32_t next() {
		s ^= s >> 12;
		s ^= s << 25;
		s ^= s >> 27;
		return (uint32_t)((s * 0x2545F4914F6CDD1DULL) >> 32);
	}
	float uni() { return (next() >> 8) * (1.0f / 16777216.0f); }
	float range(float a, float b) { return a + (b - a) * uni(); }
	float gauss() {
		const float u1 = std::max(1e-7f, uni()), u2 = uni();
		return std::sqrt(-2.0f * std::log(u1)) * std::cos(2.0f * PI_F * u2);
	}
	int poisson(float lambda) {
		if (lambda <= 0) {
			return 0;
		}
		if (lambda > 30) {
			return std::max(0, (int)std::lround(lambda + std::sqrt(lambda) * gauss()));
		}
		const float L = std::exp(-lambda);
		int k = 0;
		float p = 1;
		do {
			k++;
			p *= uni();
		} while (p > L);
		return k - 1;
	}
};

struct Feature {
	float x, z;      // центр, м (координаты тайла)
	float r;         // большая полуось, м
	float aspect;    // большая / малая
	float ca, sa;    // направление большой оси
	float h;         // высота / глубина, м (со знаком для шума)
	float v;         // 0..1 — разброс цвета
	float a2;        // 0..1 — доп. случайное
	float soft = -1; // своя плавность (≥ 0) и крутизна краёв — иначе общие слоя
	float edge = 0;
};

struct Ctx;
struct DetailTrack {
	std::vector<float> rank, cover, base;   // число объекта, покрытие, высота «земли» под ним
};

struct Ctx {
	const MatRecipe *r;
	int tile;
	int res, E, M;
	float T, px;
	uint32_t corner[4];   // цвета углов (0,0) (T,0) (0,T) (T,T)
	DetailTrack *det = nullptr;
};

inline float tex_x(const Ctx &c, int i) {
	return ((float)(i - c.M) + 0.5f) * c.px;
}

// Объекты зон, которые видит тайл (4 угла, 4 ребра, середина) для подслоя с ключом salt.
// rmax — наибольший радиус объекта (вместе с гроздью), W — ширина полосы угла / ребра.
template <typename Gen>
void owned(const Ctx &c, uint32_t salt, float W, float density, float clump, float clump_scale, Gen &&gen,
		std::vector<Feature> &out, bool interior_only = false) {
	const float T = c.T;
	auto emit = [&](uint32_t key, float x0, float z0, float x1, float z1, float ox, float oz, bool swap) {
		// область владельца [x0, x1] × [z0, z1] в его системе; (ox, oz) — его начало в тайле; swap — ребро по z
		Rng rng(hcomb(key, salt));
		const float area = std::max(0.0f, (x1 - x0) * (z1 - z0));
		auto put = [&](float fx, float fz) {
			Feature f = gen(rng);
			f.x = ox + (swap ? fz : fx);
			f.z = oz + (swap ? fx : fz);
			out.push_back(f);
		};
		const int n_free = rng.poisson(density * area * (1.0f - clump));
		for (int k = 0; k < n_free; k++) {
			const float fx = rng.range(x0, x1), fz = rng.range(z0, z1);
			put(fx, fz);
		}
		if (clump > 0) {
			const float kids = 6.0f;
			const int np = rng.poisson(density * area * clump / kids);
			for (int q = 0; q < np; q++) {
				const float px0 = rng.range(x0, x1), pz0 = rng.range(z0, z1);
				const int nk = rng.poisson(kids);
				for (int k = 0; k < nk; k++) {
					float dx = rng.gauss() * clump_scale * 0.45f, dz = rng.gauss() * clump_scale * 0.45f;
					const float l = std::sqrt(dx * dx + dz * dz);
					if (l > clump_scale) {
						dx *= clump_scale / l;
						dz *= clump_scale / l;
					}
					put(px0 + dx, pz0 + dz);
				}
			}
		}
	};
	const uint32_t s = c.r->seed;
	if (interior_only) {
		// редкие приметные объекты (следы): только в середине тайла — на углах и рёбрах их повтор по сетке
		// тайлов был бы заметен; плотность пересчитана на всю площадь
		const float a_in = (T - 2 * W) * (T - 2 * W);
		const float k = a_in > 0 ? T * T / a_in : 0.0f;
		emit(hcomb(hcomb(s, 0x1Du), (uint32_t)c.tile), W, W, T - W, T - W, 0.0f, 0.0f, false);
		(void)k;
		return;
	}
	// углы
	for (int k = 0; k < 4; k++) {
		const float cx = (k & 1) ? T : 0.0f, cz = (k & 2) ? T : 0.0f;
		emit(hcomb(hcomb(s, 0xC0u), c.corner[k]), -W, -W, W, W, cx, cz, false);
	}
	// рёбра: вдоль x (z = 0, T): концы (0, lz), (1, lz); вдоль z (x = 0, T): концы (lx, 0), (lx, 1)
	for (int lz = 0; lz < 2; lz++) {
		const uint32_t ca = c.corner[lz * 2], cb = c.corner[lz * 2 + 1];
		emit(hcomb(hcomb(hcomb(s, 0xE1u), ca), cb), W, -W, T - W, W, 0.0f, lz ? T : 0.0f, false);
	}
	for (int lx = 0; lx < 2; lx++) {
		const uint32_t ca = c.corner[lx], cb = c.corner[lx + 2];
		// своя система: «вдоль» = z, «поперёк» = x
		emit(hcomb(hcomb(hcomb(s, 0xE2u), ca), cb), W, -W, T - W, W, lx ? T : 0.0f, 0.0f, true);
	}
	// середина
	emit(hcomb(hcomb(s, 0x1Du), (uint32_t)c.tile), W, W, T - W, T - W, 0.0f, 0.0f, false);
}

// Хеш тексела, одинаковый у соседних тайлов (по зоне-владельцу и положению в её системе).
inline uint32_t texel_hash(const Ctx &c, int i, int j, float W, uint32_t salt) {
	const float x = tex_x(c, i), z = tex_x(c, j);
	const int lx = x < c.T * 0.5f ? 0 : 1, lz = z < c.T * 0.5f ? 0 : 1;
	const float ox = x - lx * c.T, oz = z - lz * c.T;
	const bool nx = std::fabs(ox) < W, nz = std::fabs(oz) < W;
	// центры текселей — на половинах шага: floor устойчив к погрешности (на целых границах — нет)
	const int qi = (int)std::floor(ox / c.px), qj = (int)std::floor(oz / c.px);
	const uint32_t s = hcomb(c.r->seed, salt);
	if (nx && nz) {
		return hcomb(hcomb(hcomb(s, c.corner[lx + lz * 2]), (uint32_t)(qi + 4096)), (uint32_t)(qj + 4096));
	}
	if (nz) {   // ребро вдоль x на z = lz·T
		const int qa = (int)std::floor(x / c.px);
		return hcomb(hcomb(hcomb(hcomb(hcomb(s, 0xE1u), c.corner[lz * 2]), c.corner[lz * 2 + 1]), (uint32_t)(qa + 4096)),
				(uint32_t)(qj + 4096));
	}
	if (nx) {
		const int qa = (int)std::floor(z / c.px);
		return hcomb(hcomb(hcomb(hcomb(hcomb(s, 0xE2u), c.corner[lx]), c.corner[lx + 2]), (uint32_t)(qa + 4096)),
				(uint32_t)(qi + 4096));
	}
	return hcomb(hcomb(hcomb(s, (uint32_t)c.tile + 77u), (uint32_t)(i + 4096)), (uint32_t)(j + 4096));
}

inline float smooth01(float t) {
	t = std::max(0.0f, std::min(1.0f, t));
	return t * t * (3 - 2 * t);
}

// Профиль формы в нормированных координатах (u — вдоль большой оси, w — поперёк; эллипс — u² + w² ≤ 1).
// Возвращает высоту в долях f.h (≥ 0 для насыпных форм).
float shape_profile(int shape, float u, float w, const Feature &f, float softness, float sink, float edge = 0.0f) {
	const float d2 = u * u + w * w;
	switch (shape) {
		case SH_BUMP: {
			if (d2 >= 1) return 0;
			const float k = 1 - d2;
			return k * k * k;
		}
		case SH_CLOD: {
			const float th = std::atan2(w, u);
			const float wob = 1.0f + 0.18f * std::sin(3 * th + f.a2 * 6.28f) + 0.12f * std::sin(5 * th + f.a2 * 17.0f);
			const float dd = d2 / (wob * wob);
			if (dd >= 1) return 0;
			const float z = (1 - softness) * std::sqrt(1 - dd) + softness * (1 - dd);
			return std::max(0.0f, z - sink);
		}
		case SH_PEBBLE:
		case SH_PIT:    // RK1: пора (вулканический пузырь) — чаша; в слое «scatter» вычитается из высоты
		case SH_GRAIN: {
			if (d2 >= 1) return 0;
			const float z = (1 - softness) * std::sqrt(1 - d2) + softness * (1 - d2);
			return std::max(0.0f, z - sink);
		}
		case SH_LEAF: {
			if (d2 >= 1) return 0;
			const float base = std::pow(1 - d2, 0.3f);
			const float curl = 0.55f + 0.45f * std::fabs(w);
			const float rib = 0.35f * std::exp(-(w * w) / 0.01f) * (1 - std::fabs(u));
			return std::max(0.0f, base * curl - rib);
		}
		case SH_NEEDLE:
		case SH_TWIG: {
			if (std::fabs(u) >= 1 || std::fabs(w) >= 1) return 0;
			const float taper = shape == SH_NEEDLE ? std::pow(1 - u * u, 0.25f) : (1 - 0.35f * std::fabs(u));
			return std::sqrt(1 - w * w) * taper;
		}
		case SH_CHUNK: {
			// угловатый ком (разломанная земля): пирамида из 5 граней со случайными наклонами, срезанная сверху
			// (плоская макушка), softness — скругление рёбер
			if (d2 >= 1.3f) return 0;
			float m = -1e9f;
			for (int k = 0; k < 5; k++) {
				const float a = (k + f.a2 * 0.8f) * 1.2566f + std::sin(f.a2 * 37.0f + k * 2.3f) * 0.45f;
				const float g = 0.8f + 0.4f * std::fabs(std::sin(f.a2 * 53.0f + k * 1.7f));
				m = std::max(m, (u * std::cos(a) + w * std::sin(a)) * g);
			}
			const float r2 = std::sqrt(d2);
			m = (1 - softness * 0.7f) * m + softness * 0.7f * r2;
			float z = 1.0f - m;
			if (z <= 0) return 0;
			const float top = 0.55f + 0.4f * std::fabs(std::sin(f.a2 * 91.0f));
			// крутизна краёв: стенки круче, макушка шире — тень резкая и у крупных комьев
			z = std::min(z * (1.0f + 7.0f * edge), top) / top;
			return std::max(0.0f, z - sink);
		}
		case SH_RIDGE: {
			if (std::fabs(u) >= 1 || std::fabs(w) >= 1) return 0;
			// пологий наветренный склон, крутой подветренный
			const float p = w < 0.4f ? smooth01((w + 1) / 1.4f) : 1 - smooth01((w - 0.4f) / 0.6f);
			return p * std::pow(1 - u * u, 1.5f);
		}
	}
	return 0;
}

// Следы: нормированные координаты (u вдоль, w поперёк), s — «знаковое расстояние» в долях; возвращает глубину
// (0..1) и маску (0..1), rim — валик (0..1) снаружи.
void stamp_profile(int shape, float u, float w, float &depth, float &rim, float &mask, float a2, float plast = 0.0f) {
	auto ell = [](float du, float dw, float ru, float rw) {
		return std::sqrt((du / ru) * (du / ru) + (dw / rw) * (dw / rw)) - 1.0f;
	};
	float s = 1e9f;
	float tread = 0;
	switch (shape) {
		case SH_BOOT: {
			s = std::min(ell(u - 0.32f, w, 0.66f, 1.0f), ell(u + 0.62f, w, 0.38f, 0.78f));
			// протектор: поперечные грунтозацепы и ёлочка
			const float lug = std::sin((u * 9.0f + std::fabs(w) * 2.5f) * PI_F);
			tread = lug > 0.2f ? 0.22f : 0.0f;
			break;
		}
		case SH_HOOF: {
			s = ell(u, w, 1.0f, 0.92f);
			// стрелка копыта — V сзади
			if (u < -0.15f && std::fabs(w) < 0.42f * (-u - 0.1f)) {
				s = std::max(s, 0.02f);
			}
			// стенка глубже
			tread = s > -0.18f ? -0.15f : 0.0f;
			break;
		}
		case SH_PAW: {
			s = ell(u + 0.25f, w, 0.42f, 0.55f);
			const float tx[4] = { 0.42f, 0.42f, 0.30f, 0.30f }, tw[4] = { 0.22f, -0.22f, 0.66f, -0.66f };
			for (int k = 0; k < 4; k++) {
				s = std::min(s, ell(u - tx[k], w - tw[k], 0.2f, 0.2f));
			}
			break;
		}
		default:
			s = ell(u, w, 1, 1);
	}
	(void)a2;
	// вязкость: вход скруглён (плавная «шейка» шириной e), снаружи грязь утянута вниз (sag), валик шире и ниже
	const float p = std::max(0.0f, std::min(1.0f, plast));
	auto sm5 = [](float t) {
		t = std::max(0.0f, std::min(1.0f, t));
		return t * t * t * (t * (t * 6 - 15) + 10);
	};
	if (s < 0) {
		const float e = 0.16f + 0.45f * p;
		depth = sm5(-s / e) * (1.0f - tread * sm5(-s / (e * 0.7f)));
		rim = 0;
		mask = sm5(-s / (e * 0.8f) + 0.35f);
	} else {
		const float ws = 0.12f + 0.35f * p;
		const float sag = s < ws ? 0.28f * p * (1 - s / ws) * (1 - s / ws) : 0.0f;
		const float wr = 0.3f + 0.4f * p;
		rim = s < wr ? std::sin(PI_F * s / wr) * (1.0f - 0.45f * p) : 0.0f;
		depth = sag;
		mask = s < 0.08f ? (1.0f - s / 0.08f) * (1.0f - p * 0.5f) : 0.0f;
	}
}

struct Grid {
	int E;
	std::vector<float> h;
	float &at(int i, int j) { return h[(size_t)j * E + i]; }
	float get(int i, int j) const {
		i = std::max(0, std::min(E - 1, i));
		j = std::max(0, std::min(E - 1, j));
		return h[(size_t)j * E + i];
	}
};

void box_blur(std::vector<float> &a, int E, int r) {
	if (r < 1) {
		return;
	}
	std::vector<float> t(a.size());
	for (int pass = 0; pass < 2; pass++) {
		for (int j = 0; j < E; j++) {
			double s = 0;
			for (int d = -r; d <= r; d++) s += a[(size_t)j * E + std::max(0, std::min(E - 1, d))];
			for (int i = 0; i < E; i++) {
				t[(size_t)j * E + i] = (float)(s / (2 * r + 1));
				s += a[(size_t)j * E + std::min(E - 1, i + r + 1)] - a[(size_t)j * E + std::max(0, i - r)];
			}
		}
		for (int i = 0; i < E; i++) {
			double s = 0;
			for (int d = -r; d <= r; d++) s += t[(size_t)std::max(0, std::min(E - 1, d)) * E + i];
			for (int j = 0; j < E; j++) {
				a[(size_t)j * E + i] = (float)(s / (2 * r + 1));
				s += t[(size_t)std::min(E - 1, j + r + 1) * E + i] - t[(size_t)std::max(0, j - r) * E + i];
			}
		}
	}
}

struct ColorLayer {
	float rgb[3];
	float var;
	float rough, metal;
	std::vector<float> w;   // вес
	std::vector<float> v;   // разброс цвета объекта
};

// наибольшая полоса угла / ребра: обычно T/4; у мелких (по текселям) тайлов — шире, чтобы вместить запас
float W_max(const Ctx &c) {
	return std::min(0.45f * c.T, std::max(0.25f * c.T, (c.M + 1) * c.px + 0.08f * c.T));
}

float W_for(const Ctx &c, float rmax) {
	return std::min(W_max(c), rmax + (c.M + 1) * c.px);
}

float rmax_for(const Ctx &c, float r) {
	return std::max(c.px * 0.5f, std::min(r, W_max(c) - (c.M + 1) * c.px));
}

// Положить объекты в слой: max (насыпь) или сумма (шум, рябь).
void splat(const Ctx &c, const std::vector<Feature> &fs, int shape, float softness, float sink, bool add,
		std::vector<float> &layer, ColorLayer *col, float edge = 0.0f, bool track = false) {
	const int E = c.E;
	for (const Feature &f : fs) {
		const float br = f.r * 1.05f;
		const int i0 = std::max(0, (int)std::floor((f.x - br) / c.px - 0.5f) + c.M);
		const int i1 = std::min(E - 1, (int)std::ceil((f.x + br) / c.px - 0.5f) + c.M);
		const int j0 = std::max(0, (int)std::floor((f.z - br) / c.px - 0.5f) + c.M);
		const int j1 = std::min(E - 1, (int)std::ceil((f.z + br) / c.px - 0.5f) + c.M);
		if (i0 > i1 || j0 > j1) {
			continue;
		}
		// тонкие формы (хвоя, веточки уже тексела): ширина не меньше 0.75 тексела, высота — пропорционально меньше
		// («чернила» сохраняются) — иначе линия рвётся в пунктир по центрам текселей
		const float minor = f.r / f.aspect;
		const float minor_eff = std::max(minor, 0.75f * c.px);
		const float hk = minor / minor_eff;
		const float inv_major = 1.0f / f.r, inv_minor = 1.0f / minor_eff;
		for (int j = j0; j <= j1; j++) {
			const float dz = tex_x(c, j) - f.z;
			for (int i = i0; i <= i1; i++) {
				const float dx = tex_x(c, i) - f.x;
				const float u = (dx * f.ca + dz * f.sa) * inv_major;
				const float w = (-dx * f.sa + dz * f.ca) * inv_minor;
				const float p = shape_profile(shape, u, w, f, f.soft >= 0 ? f.soft : softness, sink, f.soft >= 0 ? f.edge : edge) * hk;
				if (p == 0) {
					continue;
				}
				const size_t k = (size_t)j * E + i;
				const float val = p * f.h;
				if (add) {
					layer[k] += val;
				} else if (val > layer[k]) {
					layer[k] = val;
					if (col) {
						col->v[k] = f.v;
					}
				}
				if (col) {
					col->w[k] = std::max(col->w[k], std::min(1.0f, p * 3.0f));
				}
				if (track && c.det && p > 0.08f) {
					c.det->rank[k] = f.v;
					c.det->cover[k] = std::max(c.det->cover[k], std::min(1.0f, p * 4.0f));
				}
			}
		}
	}
}

Feature make_feature(Rng &rng, float r, float aspect, float angle_deg, float angle_var_deg, float h) {
	Feature f;
	f.r = r;
	f.aspect = std::max(1.0f, aspect);
	const float a = (angle_deg + rng.range(-angle_var_deg, angle_var_deg)) * PI_F / 180.0f;
	f.ca = std::cos(a);
	f.sa = std::sin(a);
	f.h = h;
	f.v = rng.uni();
	f.a2 = rng.uni();
	f.x = f.z = 0;
	return f;
}

// Поле по объектам зон (сумма бугров радиуса r со знаком / без) — значение в любой точке; ведро-сетка для скорости.
// Бесшовность: точку в полосе зоны ширины Wo у края видят оба тайла; бугры в пределах r от неё лежат в полосе
// Wo + r ≤ W поля — их тоже видят оба (так подбираются r и W поля).
struct FieldPts {
	std::vector<Feature> fs;
	float r = 0, x0 = 0, cell = 1;
	int G = 0;
	std::vector<std::vector<int>> grid;
	bool signed_ = true;
	void build(float ext0, float ext1) {
		cell = std::max(r, 1e-4f);
		x0 = ext0 - r;
		G = std::max(1, (int)std::ceil((ext1 - ext0 + 2 * r) / cell));
		grid.assign((size_t)G * G, {});
		for (int q = 0; q < (int)fs.size(); q++) {
			const int gx = (int)std::floor((fs[q].x - x0) / cell), gz = (int)std::floor((fs[q].z - x0) / cell);
			if (gx >= 0 && gz >= 0 && gx < G && gz < G) grid[(size_t)gz * G + gx].push_back(q);
		}
	}
	float eval(float x, float z) const {
		if (G == 0) return 0;
		const int gx = (int)std::floor((x - x0) / cell), gz = (int)std::floor((z - x0) / cell);
		float v = 0;
		for (int dz = -1; dz <= 1; dz++) {
			for (int dx = -1; dx <= 1; dx++) {
				const int ax = gx + dx, az = gz + dz;
				if (ax < 0 || az < 0 || ax >= G || az >= G) continue;
				for (int q : grid[(size_t)az * G + ax]) {
					const Feature &f = fs[q];
					const float rr = signed_ ? f.r : r;
					const float d2 = ((x - f.x) * (x - f.x) + (z - f.z) * (z - f.z)) / (rr * rr);
					if (d2 >= 1) continue;
					const float k = 1 - d2;
					v += (signed_ ? f.h : 1.0f) * k * k * k;
				}
			}
		}
		return v;
	}
};

// Пятна неоднородности для слоя: бугры ±1 радиуса ~patch_scale (не больше Wp − Wo).
bool patch_field(const Ctx &c, uint32_t salt, float patch_scale, float Wo, FieldPts &pf) {
	const float Wp = 0.45f * c.T;   // пятна — широкой полосой (объекты внутри — своей, уже)
	const float rp = std::min(patch_scale, Wp - Wo);
	if (rp < 2.0f * c.px) return false;
	pf.r = rp;
	pf.signed_ = true;
	pf.fs.clear();
	owned(c, salt, Wp, 2.2f / (rp * rp), 0.0f, 0.0f, [&](Rng &rng) {
		return make_feature(rng, rp * rng.range(0.8f, 1.0f), 1.0f, 0, 180, rng.uni() < 0.5f ? -1.0f : 1.0f);
	}, pf.fs);
	pf.build(-Wp, c.T + Wp);
	return true;
}

// Проредить объекты: плотность × exp(1.2·patchiness·поле), рядом с крупными (near) × (1 + 3·cluster); размер в
// густых пятнах мельче. Объекты были созданы с плотностью × boost (см. patch_boost) — после прореживания средняя
// плотность прежняя.
void thin_features(std::vector<Feature> &fs, float patchiness, const FieldPts *pf, float cluster, const FieldPts *near,
		float boost) {
	std::vector<Feature> out;
	out.reserve(fs.size());
	for (Feature f : fs) {
		float m = 1.0f, pv = 0.0f;
		if (pf && patchiness > 0) {
			pv = std::max(-2.0f, std::min(2.0f, pf->eval(f.x, f.z)));
			m *= std::exp(1.2f * patchiness * pv);
		}
		if (near && cluster > 0) {
			m *= 1.0f + 3.0f * cluster * std::min(1.0f, near->eval(f.x, f.z));
		}
		// случайное число объекта — из его же случайных величин (одинаково у соседних тайлов)
		float u = f.v * 7919.0f + f.a2 * 104729.0f;
		u -= std::floor(u);
		if (u * boost >= m) continue;
		if (pf && patchiness > 0) {
			// в густых пятнах мельче (только уменьшение — пределы зон не нарушаются)
			const float k = 1.0f - 0.3f * patchiness * (0.5f + 0.5f * std::tanh(pv));
			f.r *= k;
			f.h *= k;
		}
		out.push_back(f);
	}
	fs.swap(out);
}

// Во сколько раз создать больше объектов, чтобы после thin_features средняя плотность сохранилась.
float patch_boost(float patchiness, float cluster) {
	const float a = 1.2f * patchiness;
	const float mmax = std::exp(a * 2.0f) * (1.0f + 3.0f * cluster);
	const float mean = std::exp(a * a * 0.8f * 0.5f) * (1.0f + 3.0f * cluster * 0.45f);
	return std::max(1.0f, std::min(mmax, 6.0f * mean));
}

float lognormal(Rng &rng, float median, float sigma, float lo, float hi) {
	const float v = median * std::exp(sigma * rng.gauss());
	return std::max(lo, std::min(hi, v));
}

void gradient(const MatRecipe &r, float t, float out[3]) {
	const size_t n = r.stops.size() / 4;
	if (n == 0) {
		out[0] = out[1] = out[2] = 0.5f;
		return;
	}
	t = std::max(0.0f, std::min(1.0f, t));
	if (t <= r.stops[0]) {
		out[0] = r.stops[1];
		out[1] = r.stops[2];
		out[2] = r.stops[3];
		return;
	}
	for (size_t i = 1; i < n; i++) {
		const float t1 = r.stops[i * 4];
		if (t <= t1) {
			const float t0 = r.stops[(i - 1) * 4];
			const float k = t1 > t0 ? (t - t0) / (t1 - t0) : 1.0f;
			for (int q = 0; q < 3; q++) {
				out[q] = r.stops[(i - 1) * 4 + 1 + q] + (r.stops[i * 4 + 1 + q] - r.stops[(i - 1) * 4 + 1 + q]) * k;
			}
			return;
		}
	}
	out[0] = r.stops[(n - 1) * 4 + 1];
	out[1] = r.stops[(n - 1) * 4 + 2];
	out[2] = r.stops[(n - 1) * 4 + 3];
}

inline uint8_t u8(float v) {
	return (uint8_t)std::max(0.0f, std::min(255.0f, v * 255.0f + 0.5f));
}

} // namespace

uint32_t mat_corner_color(int64_t ix, int64_t iz, uint32_t seed) {
	const uint32_t h = hcomb(hcomb(mix32(seed * 0x9E3779B1u + 0x51ED27u), (uint32_t)(ix & 0xffffffff)),
			(uint32_t)(iz & 0xffffffff));
	return (h >> 7) & 1u;
}

int mat_tile_index(int64_t ix, int64_t iz, uint32_t seed) {
	return (int)(mat_corner_color(ix, iz, seed) | (mat_corner_color(ix + 1, iz, seed) << 1) |
			(mat_corner_color(ix, iz + 1, seed) << 2) | (mat_corner_color(ix + 1, iz + 1, seed) << 3));
}

void material_bake_tile(const MatRecipe &r, int tile_index, int gutter, MatTile &out) {
	Ctx c;
	c.r = &r;
	c.tile = tile_index & 15;
	c.res = std::max(16, r.res);
	c.M = MARGIN;
	c.E = c.res + 2 * c.M;
	c.T = std::max(0.1f, r.tile_m);
	c.px = c.T / c.res;
	for (int k = 0; k < 4; k++) {
		c.corner[k] = (uint32_t)((tile_index >> k) & 1);
	}
	const int E = c.E;
	const size_t EE = (size_t)E * E;
	std::vector<float> h(EE, 0.0f);
	std::vector<float> water(EE, 0.0f), glint(EE, 0.0f), rough_add(EE, 0.0f);
	DetailTrack det;
	if (r.detail) {
		det.rank.assign(EE, 0.0f);
		det.cover.assign(EE, 0.0f);
		c.det = &det;
	}
	// детали конструктора: свой цвет по текселю
	std::vector<float> spr_w(EE, 0.0f), spr_c(EE * 3, 0.0f);
	float spr_rough = -1.0f;
	std::vector<ColorLayer> layers;
	std::vector<Feature> fs;
	// консистенция: wf 0 — плотно, 1 — мягко / мокро (0.5 — как без неё)
	std::vector<float> wf(EE, 0.5f);
	std::vector<float> prints(EE, 0.0f);   // маска следов (свет / мокрость по консистенции)
	const float wp = std::max(0.0f, std::min(1.0f, r.wet_patch));
	if (wp > 0) {
		const float rv = rmax_for(c, r.wet_scale);
		const float W = W_for(c, rv);
		std::vector<Feature> wfs;
		owned(c, 0x3E7F1u, W, 2.2f / (rv * rv), 0.0f, 0.0f, [&](Rng &rng) {
			return make_feature(rng, rv * rng.range(0.8f, 1.0f), 1.0f, 0, 180, rng.uni() < 0.5f ? -1.0f : 1.0f);
		}, wfs);
		std::vector<float> v(EE, 0.0f);
		splat(c, wfs, SH_BUMP, 0, 0, true, v, nullptr);
		for (size_t k = 0; k < EE; k++) wf[k] = std::max(0.0f, std::min(1.0f, 0.5f + 0.75f * v[k]));
	}
	// местная мокрость: общая ± пятна консистенции (переходы неравномерные)
	const bool wet_on = r.wetness >= 0;
	const float wg = std::max(0.0f, std::min(1.0f, r.wetness));
	std::vector<float> wl(EE, wg);
	if (wet_on && wp > 0)
		for (size_t k = 0; k < EE; k++) wl[k] = std::max(0.0f, std::min(1.0f, wg + (2.0f * wf[k] - 1.0f) * wp * 0.45f));
	// высота детали радиуса rr по мокрости: мокро — чем мельче, тем ниже; сухо — мелкие комья могут и торчать
	auto size_k = [&](float rr, size_t k) {
		if (!wet_on) return 1.0f;
		const float t = std::min(1.0f, std::max(1e-4f, rr / 0.06f));
		return std::pow(t, 1.4f * wl[k] - 0.15f * (1.0f - wl[k]));
	};
	bool flowed = false;
	// текучесть: мокрая грязь заглаживает мелочь (крупное остаётся) — перед следами и водой
	auto flow = [&]() {
		if (!wet_on || flowed) return;
		flowed = true;
		const int rt = std::max(1, std::min(5, (int)std::lround(0.004f / c.px)));
		std::vector<float> b = h;
		box_blur(b, E, rt);
		box_blur(b, E, rt);
		for (size_t k = 0; k < EE; k++) h[k] += (b[k] - h[k]) * 0.8f * std::pow(wl[k], 1.3f);
	};
	// множитель мелочи (< 2.5 см): мягко — оплывает
	auto fine_k = [&](size_t k) { return 1.0f - 0.8f * wp * std::max(0.0f, 2.0f * wf[k] - 1.0f); };
	// M1a: объём у поверхности (слой «Объём»): плотность = (h − y) + 3D-крошки; верх — первый твёрдый сверху,
	// AO — лучами по объёму (поры, нависающие крошки, подмытые края — то, чего картой высот нет)
	struct VolState {
		bool on = false;
		float y0 = 0, dz = 1;           // низ полосы плотности, шаг (м)
		int nb = 0;                     // слоёв в полосе
		std::vector<float> dens;        // E² × nb
		std::vector<float> base;        // h до объёма: ниже полосы — сплошное
	} vol;
	for (size_t oi = 0; oi < r.ops.size(); oi++) {
		const MatOp &op = r.ops[oi];
		const uint32_t salt = hcomb(op.seed, (uint32_t)oi * 7919u + 13u);
		if (op.type == MOP_STAMP || op.type == MOP_PUDDLES) flow();
		ColorLayer *col = nullptr;
		if (op.has_color || op.rough >= 0 || op.metal > 0) {
			ColorLayer L;
			for (int q = 0; q < 3; q++) L.rgb[q] = op.color[q];
			L.var = op.color_var;
			L.rough = op.rough;
			L.metal = op.metal;
			L.w.assign(EE, 0.0f);
			L.v.assign(EE, 0.5f);
			layers.push_back(std::move(L));
			col = &layers.back();
			if (!op.has_color) {
				col->rgb[0] = -1;   // только шероховатость / металл
			}
		}
		switch (op.type) {
			case MOP_NOISE: {
				for (int o = 0; o < std::max(1, op.octaves); o++) {
					const float ro = rmax_for(c, op.scale / std::pow(std::max(1.01f, op.lacunarity), (float)o));
					if (ro < 1.5f * c.px) {
						break;
					}
					const float ao = op.amp * std::pow(op.gain, (float)o);
					const float W = W_for(c, ro);
					fs.clear();
					const float dens = 2.2f / (ro * ro) * std::max(0.05f, op.density);
					const int sgn = op.sign;
					// неоднородность: бугры гуще пятнами (где-то рябит, где-то гладко)
					FieldPts npf;
					const bool np_on = op.patchiness > 0 && patch_field(c, hcomb(salt, 0x9A7Cu), op.patch_scale, W, npf);
					const float nboost = np_on ? patch_boost(op.patchiness, 0.0f) : 1.0f;
					owned(c, hcomb(salt, (uint32_t)o), W, dens * nboost, 0.0f, 0.0f, [&](Rng &rng) {
						const float s = sgn == 0 ? (rng.uni() < 0.5f ? -1.0f : 1.0f) : (float)sgn;
						return make_feature(rng, ro * rng.range(0.8f, 1.0f), 1.0f, 0, 180, s * ao * rng.range(0.5f, 1.0f));
					}, fs);
					if (np_on) {
						thin_features(fs, op.patchiness, &npf, 0.0f, nullptr, nboost);
						// прореженный шум слабее — вернуть среднюю силу
						const float k = std::sqrt(nboost / std::max(1.0f, nboost * 0.6f));
						for (Feature &f : fs) f.h *= k;
					}
					std::vector<float> L(EE, 0.0f);
					splat(c, fs, SH_BUMP, 0, 0, true, L, nullptr);
					const bool fine = wp > 0 && ro < 0.025f;
					for (size_t k = 0; k < EE; k++) h[k] += (fine ? L[k] * fine_k(k) : L[k]) * size_k(ro, k);
				}
				break;
			}
			case MOP_SCATTER:
			case MOP_GRAIN: {
				// зерно: крупнее 2 текселей — объектами, мельче — статистически (микрорельеф, шероховатость, блёстки)
				float med = op.scale, spread = op.spread, dens = op.density;
				int shape = op.shape;
				float aspect = op.aspect, sink = op.sink, soft = op.softness;
				if (op.type == MOP_GRAIN) {
					shape = SH_GRAIN;
					aspect = 1.25f;
					sink = op.sink;
					soft = 0.3f;
					const float rt = c.px;   // радиус ≥ 1 тексель (диаметр ≥ 2)
					// доля зёрен крупнее порога (логнормальное) + крупная фракция
					const float z = (std::log(rt) - std::log(std::max(1e-6f, med))) / std::max(0.05f, spread);
					const float frac = 0.5f * std::erfc(z / std::sqrt(2.0f));
					const float rm = std::max(med, rt);
					dens = std::min(0.5f / (c.px * c.px), op.density * frac / (PI_F * rm * rm));
					// мелкая фракция — шум по текселю (одинаковый у соседей) и блёстки
					const float fine_amp = std::min(med, c.px) * 0.8f * (1.0f - std::min(1.0f, frac));
					const float Wg = (c.M + 2) * c.px;
					const float gl_p = std::min(1.0f, op.glint * c.px * c.px / (PI_F * med * med + 1e-12f) * 0.02f);
					for (int j = 0; j < E; j++) {
						for (int i = 0; i < E; i++) {
							const uint32_t th = texel_hash(c, i, j, Wg, salt);
							const size_t k = (size_t)j * E + i;
							// мельче тексела: в высоту не идёт (шум «на тексель» дал бы мерцание бликов) — только
							// шероховатость и блёстки; видимые зёрна — объектами ниже и на микроуровне
							(void)fine_amp;
							rough_add[k] += 0.08f * (1.0f - std::min(1.0f, frac)) * (wet_on ? 1.0f - wl[k] : 1.0f);
							if (op.glint > 0 && ((th >> 16) & 0xffff) / 65535.0f < std::max(gl_p, op.glint * 0.02f)) {
								glint[k] = std::max(glint[k], 0.4f + 0.6f * ((th >> 3) & 255) / 255.0f);
							}
						}
					}
					if (dens <= 0.0f) {
						break;
					}
					med = rm;
				}
				const float rmax = rmax_for(c, std::min(op.size_max, med * std::exp(2.0f * spread)) * 1.0f);
				const float reach = rmax + (op.clump > 0 ? op.clump_scale : 0.0f);
				const float W = W_for(c, reach);
				const float cs = std::min(op.clump_scale, std::max(0.0f, W - rmax - (c.M + 1) * c.px));
				fs.clear();
				const float lo = std::max(op.size_min, c.px * 0.75f);
				FieldPts spf;
				const bool sp_on = op.type == MOP_SCATTER && op.patchiness > 0 &&
						patch_field(c, hcomb(salt, 0x9A7Cu), op.patch_scale, W, spf);
				const float sboost = sp_on ? patch_boost(op.patchiness, 0.0f) : 1.0f;
				owned(c, salt, W, dens * sboost, op.clump, cs, [&](Rng &rng) {
					const float rr = lognormal(rng, med, spread, lo, rmax);
					float hh = op.amp * rr / std::max(1e-6f, med) * rng.range(0.7f, 1.0f);
					if (op.type == MOP_GRAIN) {
						hh = rr / aspect * rng.range(0.8f, 1.2f);
					} else if (shape == SH_LEAF || shape == SH_NEEDLE || shape == SH_TWIG) {
						hh = op.amp * rng.range(0.6f, 1.0f);
					}
					return make_feature(rng, rr, aspect * rng.range(0.85f, 1.15f), op.angle, op.angle_var, hh);
				}, fs);
				if (sp_on) thin_features(fs, op.patchiness, &spf, 0.0f, nullptr, sboost);
				std::vector<float> L(EE, 0.0f);
				splat(c, fs, shape, soft, sink, false, L, col, 0.0f, true);
				{
					// камни под слоем грязи остаются выше (корень), комья и прочее — как рыхлая земля
					const bool stone = shape == SH_PEBBLE || shape == SH_GRAIN;
					for (size_t k = 0; k < EE; k++) {
						const float sk = size_k(med, k);
						if (shape == SH_PIT) {
							h[k] -= L[k] * sk;   // поры: чаши вниз (union — самая глубокая)
						} else {
							h[k] += L[k] * (stone ? std::sqrt(sk) : sk);
						}
					}
				}
				break;
			}
			case MOP_CRUMBLE: {
				// рыхлая земля: угловатые комья многих размеров (от scale вниз с шагом lacunarity, октавы), каждый
				// размер покрывает долю density площади; высота кома ~ его размеру (amp — у самого крупного,
				// gain — множитель высоты на октаву); sign: 0 — комья и ямки, 1 — только комья.
				// Естественность: patchiness — пятна гуще / реже (и мельче / крупнее) размером patch_scale; cluster —
				// мелкие липнут к крупным предыдущего размера; clump — гроздья (процесс Томаса).
				float ro = op.scale;
				float ao = op.amp;
				FieldPts prev;            // комья предыдущего размера (для cluster)
				float W_prev = 0;
				for (int o = 0; o < std::max(1, op.octaves); o++) {
					const float rr0 = rmax_for(c, ro);
					if (rr0 < 1.2f * c.px) break;
					// полоса зоны шире, если к этому размеру будут липнуть следующие (кольцо вокруг кома)
					const float ring = op.cluster > 0 ? rr0 * 1.2f : 0.0f;
					const float W = W_for(c, rr0 * 1.15f + ring);
					const float dens = std::max(0.0f, op.density) / (PI_F * rr0 * rr0 * 0.55f);
					// пятна и «липкость» — с радиусами, при которых шов невозможен
					FieldPts pf;
					const bool p_on = op.patchiness > 0 && patch_field(c, hcomb(salt, 0x9A7Cu), op.patch_scale, W, pf);
					bool n_on = false;
					if (op.cluster > 0 && o > 0 && !prev.fs.empty()) {
						const float rho = std::min(prev.r, W_prev - W);
						if (rho > 0.3f * prev.r * 0.5f && rho > 2 * c.px) {
							prev.r = rho;
							prev.signed_ = false;
							prev.build(-W_prev, c.T + W_prev);
							n_on = true;
						}
					}
					const float boost = patch_boost(p_on ? op.patchiness : 0.0f, n_on ? op.cluster : 0.0f);
					fs.clear();
					const float spread = op.spread;
					const float a0 = ao;
					owned(c, hcomb(salt, (uint32_t)o * 31u + 7u), W, dens * boost, op.clump,
							std::min(op.clump_scale, W * 0.3f), [&](Rng &rng) {
						const float rr = lognormal(rng, rr0 * 0.75f, spread, c.px, rr0);
						// высота — своя у каждого кома (не все одного роста): ~ размеру × логнормальный разброс
						const float hh = a0 * rr / rr0 * std::max(0.3f, std::min(2.0f, std::exp(0.45f * rng.gauss())));
						return make_feature(rng, rr, op.aspect * rng.range(0.8f, 1.25f), op.angle, op.angle_var, hh);
					}, fs);
					if (p_on || n_on) thin_features(fs, op.patchiness, p_on ? &pf : nullptr, op.cluster, n_on ? &prev : nullptr,
							boost);
					// угловатость пятнами: где-то острые грани, где-то оплывшие комья (и у каждого кома своя)
					FieldPts sf;
					if (op.soft_var > 0 && patch_field(c, hcomb(salt, 0x50F7u), op.patch_scale, W, sf)) {
						for (Feature &f : fs) {
							float u = f.v * 3571.0f + f.a2 * 7919.0f;
							u -= std::floor(u);
							const float fv = std::max(-1.5f, std::min(1.5f, sf.eval(f.x, f.z)));
							f.soft = std::max(0.0f, std::min(1.0f, op.softness + op.soft_var * (0.55f * fv + 0.6f * (u - 0.5f))));
							f.edge = op.edge * (1.0f - f.soft);
						}
					}
					std::vector<float> L(EE, 0.0f);
					// мокрая — скруглённее и без крутых стенок, сухая — угловатее
					const float soft_w = wet_on ? op.softness + (0.95f - op.softness) * 0.85f * wg : op.softness;
					const float edge_w = wet_on ? op.edge * (1.0f - wg) : op.edge;
					if (wet_on)
						for (Feature &f : fs)
							if (f.soft >= 0) {
								f.soft += (0.95f - f.soft) * 0.85f * wg;
								f.edge *= 1.0f - wg;
							}
					splat(c, fs, SH_CHUNK, soft_w, op.sink, false, L, col, edge_w, true);
					// ближние к крупным — по комьям этого размера (кольцо ~1.6 радиуса)
					prev.fs = fs;
					for (Feature &f : prev.fs) f.r *= 1.6f;
					prev.r = rr0 * 1.6f;
					W_prev = W;
					if (op.sign == 0) {
						// ямки — те же комья вниз (вдвое реже)
						fs.clear();
						owned(c, hcomb(salt, (uint32_t)o * 31u + 19u), W, dens * 0.5f * boost, 0.0f, 0.0f, [&](Rng &rng) {
							const float rr = lognormal(rng, rr0 * 0.7f, spread, c.px, rr0);
							return make_feature(rng, rr, op.aspect, op.angle, op.angle_var, a0 * 0.6f * rr / rr0);
						}, fs);
						if (p_on) thin_features(fs, op.patchiness, &pf, 0.0f, nullptr, boost);
						std::vector<float> P(EE, 0.0f);
						splat(c, fs, SH_CHUNK, op.softness, op.sink, false, P, nullptr, op.edge);
						for (size_t k = 0; k < EE; k++) L[k] -= P[k];
					}
					const bool fine = wp > 0 && rr0 < 0.025f;
					for (size_t k = 0; k < EE; k++) h[k] += (fine ? L[k] * fine_k(k) : L[k]) * size_k(rr0, k);
					ro /= std::max(1.2f, op.lacunarity);
					ao *= std::max(0.05f, op.gain);
				}
				break;
			}
			case MOP_RIPPLES: {
				// рябь: периодическая в тайле волна (волновой вектор — целый на период тайла, поэтому стык совпадает),
				// фаза искажена и амплитуда изменчива — свёрточным шумом зон (одинаков у соседей), повтора не видно
				const float wl = std::max(4.0f * c.px, op.scale);
				const float th = (op.angle + 90.0f) * PI_F / 180.0f;   // направление распространения — по ветру
				const float kx = std::round(c.T / wl * std::cos(th)), kz = std::round(c.T / wl * std::sin(th));
				const float kn = std::max(1.0f, std::sqrt(kx * kx + kz * kz));
				std::vector<float> warp(EE, 0.0f), ampf(EE, 0.0f);
				const float rw = rmax_for(c, wl * 3.0f);
				const float W = W_for(c, rw);
				fs.clear();
				owned(c, salt, W, 2.2f / (rw * rw), 0.0f, 0.0f, [&](Rng &rng) {
					return make_feature(rng, rw * rng.range(0.8f, 1.0f), 1.0f, 0, 180, rng.uni() < 0.5f ? -1.0f : 1.0f);
				}, fs);
				splat(c, fs, SH_BUMP, 0, 0, true, warp, nullptr);
				const float ra = rmax_for(c, wl * 4.0f);
				const float Wa = W_for(c, ra);
				fs.clear();
				owned(c, hcomb(salt, 5u), Wa, 2.2f / (ra * ra), 0.0f, 0.0f, [&](Rng &rng) {
					return make_feature(rng, ra * rng.range(0.8f, 1.0f), 1.0f, 0, 180, rng.uni() < 0.5f ? -1.0f : 1.0f);
				}, fs);
				splat(c, fs, SH_BUMP, 0, 0, true, ampf, nullptr);
				const float wv = std::max(0.0f, op.angle_var) / 30.0f;   // разброс → сила искажения фазы
				for (int j = 0; j < E; j++) {
					const float z = tex_x(c, j);
					for (int i = 0; i < E; i++) {
						const size_t k = (size_t)j * E + i;
						const float x = tex_x(c, i);
						float ph = (kx * x + kz * z) / c.T + 0.35f * wv * warp[k] * kn / 22.0f * 4.0f;
						ph -= std::floor(ph);
						// пологий наветренный склон (0..0.7), крутой подветренный (0.7..1)
						const float p = ph < 0.7f ? smooth01(ph / 0.7f) : 1.0f - smooth01((ph - 0.7f) / 0.3f);
						const float a = std::max(0.0f, 0.65f + 0.45f * ampf[k] * std::max(0.05f, op.density));
						h[k] += op.amp * a * (p - 0.5f);
					}
				}
				break;
			}
			case MOP_STAMP: {
				const float reach_k = 1.35f + 0.45f * std::max(0.0f, std::min(1.0f, op.plasticity));
				// радиус с валиком (reach_k) — в пределах зоны (иначе след у края полосы дал бы шов)
				const float rr0 = std::min(op.scale * 0.5f, rmax_for(c, op.scale * 0.5f * reach_k) / reach_k);
				const float W = W_for(c, rr0 * reach_k);
				fs.clear();
				const float a_in = (c.T - 2 * W) * (c.T - 2 * W);
				const float dens = op.sparse && a_in > 0 ? op.density * c.T * c.T / a_in : op.density;
				if (op.sparse && op.clump > 0) {
					// цепочки шагов (идущий): «ходок» — направление и длина цепочки; следы — шаг clump_scale вдоль пути,
					// попеременно левый / правый, путь слегка поворачивает; только середина тайла (там их и видно —
					// без повтора по сетке), следы за её краем отброшены
					const int avg_steps = 2 + (int)std::lround(op.clump * 6.0f);
					std::vector<Feature> walkers;
					owned(c, salt, W, dens * op.clump / avg_steps + dens * (1.0f - op.clump), 0.0f, 0.0f, [&](Rng &rng) {
						return make_feature(rng, rr0 * rng.range(0.9f, 1.05f), op.aspect, op.angle, op.angle_var,
								op.amp * rng.range(0.75f, 1.0f));
					}, walkers, true);
					const float stride = std::max(op.clump_scale, rr0 * 2.2f);
					for (const Feature &w0 : walkers) {
						Rng wr(hcomb(salt, (uint32_t)(w0.v * 16777216.0f) ^ (uint32_t)(w0.a2 * 8388608.0f)));
						const bool chain = wr.uni() < op.clump;
						const int n = chain ? std::max(1, (int)std::lround(avg_steps * wr.range(0.5f, 1.5f))) : 1;
						float ang = std::atan2(w0.sa, w0.ca), x = w0.x, z = w0.z;
						const float turn = wr.range(-0.12f, 0.12f);
						const float side_w = rr0 / std::max(1.0f, op.aspect) * 1.1f;
						for (int q = 0; q < n; q++) {
							Feature f = w0;
							const float side = (q % 2 == 0 ? 1.0f : -1.0f) * side_w;
							const float a = ang + wr.range(-0.12f, 0.12f);
							f.ca = std::cos(a);
							f.sa = std::sin(a);
							f.x = x - std::sin(ang) * side;
							f.z = z + std::cos(ang) * side;
							f.r = w0.r * wr.range(0.95f, 1.03f);
							f.h = w0.h * wr.range(0.8f, 1.1f);
							f.v = wr.uni();
							f.a2 = wr.uni();
							if (f.x >= W && f.x <= c.T - W && f.z >= W && f.z <= c.T - W) fs.push_back(f);
							x += std::cos(ang) * stride;
							z += std::sin(ang) * stride;
							ang += turn;
						}
					}
				} else {
					owned(c, salt, W, dens, op.clump, std::min(op.clump_scale, W * 0.3f), [&](Rng &rng) {
						return make_feature(rng, rr0 * rng.range(0.9f, 1.05f), op.aspect, op.angle, op.angle_var,
								op.amp * rng.range(0.75f, 1.0f));
					}, fs, op.sparse);
				}
				std::vector<float> neg(EE, 0.0f), pos(EE, 0.0f), msk(EE, 0.0f);
				std::vector<float> hb = h;
				box_blur(hb, E, std::max(2, (int)std::lround(rr0 * 0.5f / c.px)));
				for (const Feature &f : fs) {
					const float br = f.r * reach_k;
					const int i0 = std::max(0, (int)std::floor((f.x - br) / c.px - 0.5f) + c.M);
					const int i1 = std::min(E - 1, (int)std::ceil((f.x + br) / c.px - 0.5f) + c.M);
					const int j0 = std::max(0, (int)std::floor((f.z - br) / c.px - 0.5f) + c.M);
					const int j1 = std::min(E - 1, (int)std::ceil((f.z + br) / c.px - 0.5f) + c.M);
					for (int j = j0; j <= j1; j++) {
						const float dz = tex_x(c, j) - f.z;
						for (int i = i0; i <= i1; i++) {
							const float dx = tex_x(c, i) - f.x;
							const float u = (dx * f.ca + dz * f.sa) / f.r;
							const float w = (-dx * f.sa + dz * f.ca) * f.aspect / f.r;
							float dp, rm, mk;
							stamp_profile(op.shape, u, w, dp, rm, mk, f.a2, op.plasticity);
							const size_t k = (size_t)j * E + i;
							// мягко — глубже, плотно — мельче
							const float dk = 1.0f + wp * (2.0f * wf[k] - 1.0f) * 0.6f;
							neg[k] = std::min(neg[k], -dp * f.h * dk);
							pos[k] = std::max(pos[k], rm * op.rim * f.h);
							msk[k] = std::max(msk[k], mk);
							if (col && mk > col->w[k]) {
								col->w[k] = mk;
								col->v[k] = f.v;
							}
						}
					}
				}
				for (size_t k = 0; k < EE; k++) {
					// примято: к местному сглаженному уровню (а не к нулю — иначе «кольца» по рельефу вокруг)
					h[k] = h[k] + (hb[k] - h[k]) * op.flatten * msk[k] + neg[k] + pos[k] * (1.0f - msk[k]);
					prints[k] = std::max(prints[k], msk[k]);
				}
				break;
			}
			case MOP_CRACKS: {
				const float cell = std::max(4.0f * c.px, op.scale);
				const float reach = rmax_for(c, cell * 2.5f);
				const float W = W_for(c, reach);
				fs.clear();
				owned(c, salt, W, 1.0f / (cell * cell), 0.0f, 0.0f, [&](Rng &rng) {
					return make_feature(rng, cell, 1.0f, 0, 180, 0);
				}, fs);
				// сетка ускорения
				const float ext0 = -(c.M + 1) * c.px - reach, ext1 = c.T + (c.M + 1) * c.px + reach;
				const int G = std::max(1, (int)std::ceil((ext1 - ext0) / cell));
				std::vector<std::vector<int>> grid((size_t)G * G);
				for (int q = 0; q < (int)fs.size(); q++) {
					const int gx = (int)std::floor((fs[q].x - ext0) / cell), gz = (int)std::floor((fs[q].z - ext0) / cell);
					if (gx >= 0 && gz >= 0 && gx < G && gz < G) {
						grid[(size_t)gz * G + gx].push_back(q);
					}
				}
				const float wd = std::max(c.px * 0.7f, op.width);
				for (int j = 0; j < E; j++) {
					const float z = tex_x(c, j);
					const int gz = (int)std::floor((z - ext0) / cell);
					for (int i = 0; i < E; i++) {
						const float x = tex_x(c, i);
						const int gx = (int)std::floor((x - ext0) / cell);
						float f1 = 1e9f, f2 = 1e9f;
						for (int dz = -2; dz <= 2; dz++) {
							for (int dx = -2; dx <= 2; dx++) {
								const int ax = gx + dx, az = gz + dz;
								if (ax < 0 || az < 0 || ax >= G || az >= G) continue;
								for (int q : grid[(size_t)az * G + ax]) {
									const float ddx = x - fs[q].x, ddz = z - fs[q].z;
									const float d = std::sqrt(ddx * ddx + ddz * ddz);
									if (d < f1) {
										f2 = f1;
										f1 = d;
									} else if (d < f2) {
										f2 = d;
									}
								}
							}
						}
						if (f2 > 1e8f) continue;
						const float e = (f2 - f1) * 0.5f;
						const size_t k = (size_t)j * E + i;
						float dv = op.curl * std::exp(-e / (cell * 0.07f));
						if (e < wd) {
							const float t = e / wd;
							dv -= op.amp * (1 - t * t);
							if (col) col->w[k] = std::max(col->w[k], 1 - t);
						}
						h[k] += dv;
					}
				}
				break;
			}
			case MOP_CREASES: {
				// складки кожи: ячейки — объекты зон (как у трещин), расстояние — в вытянутой метрике (ромбы на руке,
				// вытянутые ячейки выделанной кожи); складка — по границе ближайших двух ячеек, своя глубина у каждой
				// пары (крупные и мелкие складки), края неровные (искажение координат — объекты зон), ячейка выпуклая;
				// поры — мелкие ямки (объекты зон)
				const float stretch = std::max(1.0f, op.aspect);
				// ячейка не крупнее, чем позволяет полоса зон (соседи ячейки у шва должны быть общими у тайлов)
				const float cell = std::max(4.0f * c.px, std::min(op.scale, (W_max(c) - (c.M + 1) * c.px) / (2.6f * stretch)));
				const float reach = rmax_for(c, cell * 2.5f * stretch);
				const float W = W_for(c, reach);
				fs.clear();
				owned(c, salt, W, 1.0f / (cell * cell * stretch), 0.0f, 0.0f, [&](Rng &rng) {
					return make_feature(rng, cell, 1.0f, 0, 180, rng.uni());
				}, fs);
				// неровный край: два поля искажения (бугры размером ~ячейки)
				std::vector<float> wx(EE, 0.0f), wz(EE, 0.0f);
				if (op.jag > 0.0f) {
					const float rj = rmax_for(c, cell * 0.9f);
					const float Wj = W_for(c, rj);
					std::vector<Feature> jf;
					owned(c, hcomb(salt, 21u), Wj, 2.5f / (rj * rj), 0.0f, 0.0f, [&](Rng &rng) {
						return make_feature(rng, rj * rng.range(0.7f, 1.0f), 1.0f, 0, 180, rng.uni() < 0.5f ? -1.0f : 1.0f);
					}, jf);
					splat(c, jf, SH_BUMP, 0, 0, true, wx, nullptr);
					jf.clear();
					owned(c, hcomb(salt, 22u), Wj, 2.5f / (rj * rj), 0.0f, 0.0f, [&](Rng &rng) {
						return make_feature(rng, rj * rng.range(0.7f, 1.0f), 1.0f, 0, 180, rng.uni() < 0.5f ? -1.0f : 1.0f);
					}, jf);
					splat(c, jf, SH_BUMP, 0, 0, true, wz, nullptr);
				}
				const float th = op.angle * PI_F / 180.0f, ca = std::cos(th), sa = std::sin(th);
				const float gcell = cell * stretch;
				const float ext0 = -(c.M + 1) * c.px - reach, ext1 = c.T + (c.M + 1) * c.px + reach;
				const int G = std::max(1, (int)std::ceil((ext1 - ext0) / gcell));
				std::vector<std::vector<int>> grid((size_t)G * G);
				for (int q = 0; q < (int)fs.size(); q++) {
					const int gx = (int)std::floor((fs[q].x - ext0) / gcell), gz = (int)std::floor((fs[q].z - ext0) / gcell);
					if (gx >= 0 && gz >= 0 && gx < G && gz < G) grid[(size_t)gz * G + gx].push_back(q);
				}
				const float wd = std::max(c.px * 0.8f, op.width);
				for (int j = 0; j < E; j++) {
					const float z0 = tex_x(c, j);
					for (int i = 0; i < E; i++) {
						const size_t k = (size_t)j * E + i;
						const float x = tex_x(c, i) + wx[k] * op.jag * cell * 0.35f;
						const float z = z0 + wz[k] * op.jag * cell * 0.35f;
						const int gx = (int)std::floor((x - ext0) / gcell), gz = (int)std::floor((z - ext0) / gcell);
						float f1 = 1e9f, f2 = 1e9f;
						int q1 = -1, q2 = -1;
						for (int dz = -2; dz <= 2; dz++)
							for (int dx = -2; dx <= 2; dx++) {
								const int ax = gx + dx, az = gz + dz;
								if (ax < 0 || az < 0 || ax >= G || az >= G) continue;
								for (int q : grid[(size_t)az * G + ax]) {
									const float ddx = x - fs[q].x, ddz = z - fs[q].z;
									// вытянутая метрика: вдоль angle — сжата в stretch раз
									const float u = (ddx * ca + ddz * sa) / stretch, v = -ddx * sa + ddz * ca;
									const float d = std::sqrt(u * u + v * v);
									if (d < f1) {
										f2 = f1;
										q2 = q1;
										f1 = d;
										q1 = q;
									} else if (d < f2) {
										f2 = d;
										q2 = q;
									}
								}
							}
						if (q2 < 0) continue;
						const float e = (f2 - f1) * 0.5f;
						// глубина складки — своя у пары ячеек (порядок пары не важен; по случайному признаку ячейки — он у
						// объекта один во всех тайлах, номер в списке — нет)
						const uint32_t ha = (uint32_t)(fs[q1].h * 16777216.0f), hb = (uint32_t)(fs[q2].h * 16777216.0f);
						const uint32_t pk = hcomb(std::min(ha, hb) * 2654435761u ^ std::max(ha, hb), salt);
						const float dv = 1.0f - op.depth_var * (float)(pk & 0xFFFF) / 65535.0f;
						const float ww = wd * (0.5f + 0.5f * dv);
						float hv = op.dome * smooth01(std::min(1.0f, e / (cell * 0.5f)));
						if (e < ww) {
							const float t = e / ww;
							hv -= op.amp * dv * (1.0f - t * t);
							if (col) col->w[k] = std::max(col->w[k], (1.0f - t) * dv);
						}
						h[k] += hv;
					}
				}
				// поры
				if (op.pores > 0.0f) {
					std::vector<float> P(EE, 0.0f);
					const float pr = rmax_for(c, std::max(c.px * 0.7f, op.pore_r));
					const float Wp = W_for(c, pr);
					fs.clear();
					owned(c, hcomb(salt, 23u), Wp, op.pores, 0.0f, 0.0f, [&](Rng &rng) {
						return make_feature(rng, pr * rng.range(0.7f, 1.2f), 1.0f, 0, 180, -1.0f);
					}, fs);
					splat(c, fs, SH_BUMP, 0, 0, true, P, nullptr);
					for (size_t k = 0; k < EE; k++) h[k] += P[k] * op.pore_d;
				}
				break;
			}
			case MOP_FLOW: {
				// F1 (claude/voxel_detail_plan.md): сток — сети промоин. Объект — круг радиуса R: свой рельеф (наклон в
				// сторону стока + шум по зерну объекта), сток MFD → прорезать → пересчитать (русла углубляются, ручейки
				// сливаются), глубина ∝ ln(сток) выше порога. Объекты принадлежат зонам тайла — бесшовно (Ванг).
				const float R = rmax_for(c, op.scale);
				const float W = W_for(c, R);
				fs.clear();
				owned(c, salt, W, std::max(0.01f, op.density), 0.0f, 0.0f, [&](Rng &rng) {
					return make_feature(rng, R * rng.range(0.85f, 1.0f), 1.0f, op.angle, op.angle_var, op.amp);
				}, fs);
				const float wpx = std::max(c.px, op.width);
				// дно промоины вода заглаживает: в русле рельеф тянется к сглаженному (комья и мелочь смыты), потом врез
				std::vector<float> hb = h;
				{
					const int rb = std::max(1, std::min(8, (int)std::lround(op.width / c.px)));
					box_blur(hb, E, rb);
					box_blur(hb, E, rb);
				}
				for (const Feature &f : fs) {
					const float r = f.r;
					const float cell = std::max(c.px * 0.9f, r / 70.0f);
					const int G = std::max(16, std::min(112, (int)std::ceil(2.0f * r / cell)));
					const float gc = 2.0f * r / G;
					uint32_t os = hcomb((uint32_t)(f.v * 16777216.0f), (uint32_t)(f.a2 * 16777216.0f) ^ 0x51F7u);
					// свой рельеф: наклон вдоль (ca, sa) + шум (решётка значений, 4 октавы) — направление ручейков
					std::vector<float> g((size_t)G * G), acc((size_t)G * G);
					auto lat = [&](int ix, int iz, uint32_t o) {
						return (float)(hcomb(hcomb(os, o), (uint32_t)(ix * 73856093) ^ (uint32_t)(iz * 19349663)) & 0xFFFF) / 65535.0f;
					};
					auto vnoise = [&](float x, float z, float fr, uint32_t o) {
						const float X = x * fr, Z = z * fr;
						const int ix = (int)std::floor(X), iz = (int)std::floor(Z);
						float tx = X - ix, tz = Z - iz;
						tx = tx * tx * (3 - 2 * tx);
						tz = tz * tz * (3 - 2 * tz);
						const float a = lat(ix, iz, o) + (lat(ix + 1, iz, o) - lat(ix, iz, o)) * tx;
						const float b = lat(ix, iz + 1, o) + (lat(ix + 1, iz + 1, o) - lat(ix, iz + 1, o)) * tx;
						return a + (b - a) * tz;
					};
					const float slope = std::max(0.0f, op.gain);
					for (int jz = 0; jz < G; jz++)
						for (int ix = 0; ix < G; ix++) {
							const float u = (ix + 0.5f) * gc - r, v = (jz + 0.5f) * gc - r;
							float n = 0, a = 1, fr = 1.2f / r;
							for (int o = 0; o < 4; o++) {
								n += a * vnoise(u, v, fr, (uint32_t)o);
								a *= 0.5f;
								fr *= 2.1f;
							}
							g[(size_t)jz * G + ix] = n - slope * (u * f.ca + v * f.sa) / r;
						}
					// сток MFD (p = 2) от высокого к низкому; вытекшее за край — теряется
					static const int NX[8] = { -1, 0, 1, -1, 1, -1, 0, 1 }, NZ[8] = { -1, -1, -1, 0, 0, 1, 1, 1 };
					static const float ND[8] = { 1.414f, 1, 1.414f, 1, 1, 1.414f, 1, 1.414f };
					std::vector<int> ord((size_t)G * G);
					// заполнение ям (priority-flood, Barnes 2014): от края внутрь, каждая клетка не ниже соседа, через которого
					// до неё дошли, + ε — вода из любой ямы находит выход к краю (иначе ручейки обрываются в ямках шума)
					std::vector<char> seen((size_t)G * G);
					auto fill = [&]() {
						std::fill(seen.begin(), seen.end(), 0);
						typedef std::pair<float, int> PI;
						std::priority_queue<PI, std::vector<PI>, std::greater<PI>> pq;
						for (int k = 0; k < G; k++) {
							const int e4[4] = { k, (G - 1) * G + k, k * G, k * G + G - 1 };
							for (int q : e4)
								if (!seen[q]) {
									seen[q] = 1;
									pq.push({ g[q], q });
								}
						}
						const float eps = 1e-5f;
						while (!pq.empty()) {
							const PI t = pq.top();
							pq.pop();
							const int ix = t.second % G, jz = t.second / G;
							for (int k = 0; k < 8; k++) {
								const int x2 = ix + NX[k], z2 = jz + NZ[k];
								if (x2 < 0 || z2 < 0 || x2 >= G || z2 >= G) continue;
								const int q2 = z2 * G + x2;
								if (seen[q2]) continue;
								seen[q2] = 1;
								if (g[q2] <= t.first) g[q2] = t.first + eps;
								pq.push({ g[q2], q2 });
							}
						}
					};
					auto route = [&]() {
						fill();
						for (size_t q = 0; q < ord.size(); q++) ord[q] = (int)q;
						std::sort(ord.begin(), ord.end(), [&](int a, int b) { return g[a] > g[b]; });
						std::fill(acc.begin(), acc.end(), 1.0f);
						for (int q : ord) {
							const int ix = q % G, jz = q / G;
							float w[8], s = 0;
							for (int k = 0; k < 8; k++) {
								const int x2 = ix + NX[k], z2 = jz + NZ[k];
								w[k] = 0;
								if (x2 < 0 || z2 < 0 || x2 >= G || z2 >= G) continue;
								const float d = (g[q] - g[(size_t)z2 * G + x2]) / ND[k];
								if (d > 0) {
									w[k] = d * d;
									s += w[k];
								}
							}
							if (s <= 0) continue;
							for (int k = 0; k < 8; k++)
								if (w[k] > 0) acc[(size_t)(jz + NZ[k]) * G + ix + NX[k]] += acc[q] * w[k] / s;
						}
					};
					// прорезать → пересчитать: русла углубляются и собирают соседние ручейки (сеть складывается сама)
					for (int it = 0; it < 6; it++) {
						route();
						if (it == 5) break;
						const float lm = std::log(std::max(2.0f, *std::max_element(acc.begin(), acc.end())));
						for (size_t q = 0; q < g.size(); q++) {
							const float t = std::max(0.0f, std::log(acc[q]) / lm - 0.3f) / 0.7f;
							g[q] -= 0.06f * std::pow(t, 1.3f);
						}
					}
					// глубина: выше порога (доля от наибольшего ln стока; spread — больше ветвей), к устью глубже
					const float L_max = std::log(std::max(2.0f, *std::max_element(acc.begin(), acc.end())));
					const float thr = L_max * (0.3f + 0.45f * (1.0f - std::max(0.0f, std::min(1.0f, op.spread))));
					std::vector<float> d((size_t)G * G, 0.0f);
					for (size_t q = 0; q < d.size(); q++) {
						const float t = (std::log(acc[q]) - thr) / std::max(0.1f, L_max - thr);
						d[q] = t > 0 ? 0.35f + 0.65f * std::pow(std::min(1.0f, t), 0.6f) : 0.0f;   // вершины ручейков — не на нет
					}
					const int br = std::max(1, std::min(6, (int)std::lround(wpx / gc)));
					std::vector<float> db = d;
					box_blur(db, G, br);
					for (size_t q = 0; q < d.size(); q++) d[q] = std::max(d[q] * 0.6f, std::min(1.0f, db[q] * 1.6f));
					// в тайл: билинейно, на краю круга — на нет
					const int i0 = std::max(0, (int)std::floor((f.x - r) / c.px - 0.5f) + c.M);
					const int i1 = std::min(E - 1, (int)std::ceil((f.x + r) / c.px - 0.5f) + c.M);
					const int j0 = std::max(0, (int)std::floor((f.z - r) / c.px - 0.5f) + c.M);
					const int j1 = std::min(E - 1, (int)std::ceil((f.z + r) / c.px - 0.5f) + c.M);
					for (int j = j0; j <= j1; j++) {
						const float z = tex_x(c, j) - f.z;
						for (int i = i0; i <= i1; i++) {
							const float x = tex_x(c, i) - f.x;
							const float rr = std::sqrt(x * x + z * z) / r;
							if (rr >= 1.0f) continue;
							const float win = 1.0f - smooth01((rr - 0.65f) / 0.35f);
							const float gx = (x + r) / gc - 0.5f, gz = (z + r) / gc - 0.5f;
							const int ax = std::max(0, std::min(G - 2, (int)std::floor(gx))), az = std::max(0, std::min(G - 2, (int)std::floor(gz)));
							const float tx = std::max(0.0f, std::min(1.0f, gx - ax)), tz = std::max(0.0f, std::min(1.0f, gz - az));
							const float a0 = d[(size_t)az * G + ax] + (d[(size_t)az * G + ax + 1] - d[(size_t)az * G + ax]) * tx;
							const float a1 = d[(size_t)(az + 1) * G + ax] + (d[(size_t)(az + 1) * G + ax + 1] - d[(size_t)(az + 1) * G + ax]) * tx;
							const float dv = (a0 + (a1 - a0) * tz) * win;
							if (dv <= 0.002f) continue;
							const size_t k = (size_t)j * E + i;
							h[k] += (hb[k] - h[k]) * std::min(1.0f, dv * 1.3f) * 0.85f;
							h[k] -= f.h * std::pow(dv, 1.0f + op.softness);
							if (col) col->w[k] = std::max(col->w[k], std::min(1.0f, dv * 1.5f));
						}
					}
				}
				break;
			}
			case MOP_SMOOTH: {
				const int rt = std::max(1, std::min(4, (int)std::lround(op.radius / c.px)));
				std::vector<float> b = h;
				box_blur(b, E, rt);
				const float s = std::max(0.0f, std::min(1.0f, op.strength));
				for (size_t k = 0; k < EE; k++) {
					// мягкая грязь оплывает сильнее, плотная — меньше
					const float sk = std::max(0.0f, std::min(1.0f, s * (1.0f + wp * (2.0f * wf[k] - 1.0f) * 0.9f)));
					h[k] += (b[k] - h[k]) * sk;
				}
				break;
			}
			case MOP_SPRITES: {
				// конструктор деталей: картинки рецепта (доля — weight), каждая — объект с силуэтом (A), толщиной и
				// изгибом краёв; ложится на землю (высота = земля + толщина), следующие — поверх предыдущих
				if (r.sprites.empty()) break;
				float wsum = 0;
				float smax = 0;
				for (const MatSprite &sp : r.sprites) {
					wsum += std::max(0.0f, sp.weight);
					smax = std::max(smax, sp.size * op.scale);
				}
				if (wsum <= 0) break;
				const float rmax = rmax_for(c, smax * 0.5f * std::exp(1.5f * op.spread));
				const float W = W_for(c, rmax);
				FieldPts spf;
				const bool sp_on = op.patchiness > 0 && patch_field(c, hcomb(salt, 0x9A7Cu), op.patch_scale, W, spf);
				const float sboost = sp_on ? patch_boost(op.patchiness, 0.0f) : 1.0f;
				fs.clear();
				owned(c, salt, W, op.density * sboost, op.clump, std::min(op.clump_scale, W * 0.3f), [&](Rng &rng) {
					return make_feature(rng, 1.0f, 1.0f, op.angle, op.angle_var, rng.uni());
				}, fs);
				if (sp_on) thin_features(fs, op.patchiness, &spf, 0.0f, nullptr, sboost);
				for (const Feature &f : fs) {
					// какая картинка: по доле (f.h — случайное 0..1)
					float acc = 0, pick = f.h * wsum;
					size_t si = 0;
					for (; si + 1 < r.sprites.size(); si++) {
						acc += std::max(0.0f, r.sprites[si].weight);
						if (pick < acc) break;
					}
					const MatSprite &sp = r.sprites[si];
					if (sp.w < 2 || sp.h < 2 || sp.rgba.size() < (size_t)sp.w * sp.h * 4) continue;
					const float len = std::min(rmax * 2.0f, sp.size * op.scale * std::exp(op.spread * (f.a2 * 2 - 1)));
					const float hl = len * 0.5f, hw = hl * (float)sp.h / (float)sp.w;   // полудлина по u (ширина картинки)
					const float br = std::sqrt(hl * hl + hw * hw);
					const int i0 = std::max(0, (int)std::floor((f.x - br) / c.px - 0.5f) + c.M);
					const int i1 = std::min(E - 1, (int)std::ceil((f.x + br) / c.px - 0.5f) + c.M);
					const int j0 = std::max(0, (int)std::floor((f.z - br) / c.px - 0.5f) + c.M);
					const int j1 = std::min(E - 1, (int)std::ceil((f.z + br) / c.px - 0.5f) + c.M);
					const float th = sp.thickness * (op.amp > 0 ? op.amp / 0.002f : 1.0f);
					const float vv = 1.0f + op.color_var * (f.v * 2 - 1);
					for (int j = j0; j <= j1; j++) {
						const float dz = tex_x(c, j) - f.z;
						for (int i = i0; i <= i1; i++) {
							const float dx = tex_x(c, i) - f.x;
							const float u = (dx * f.ca + dz * f.sa) / hl, w = (-dx * f.sa + dz * f.ca) / hw;
							if (std::fabs(u) >= 1 || std::fabs(w) >= 1) continue;
							// билинейно по картинке
							const float sx = (u * 0.5f + 0.5f) * (sp.w - 1), sy = (w * 0.5f + 0.5f) * (sp.h - 1);
							const int x0 = (int)sx, y0 = (int)sy;
							const int x1 = std::min(sp.w - 1, x0 + 1), y1 = std::min(sp.h - 1, y0 + 1);
							const float fx = sx - x0, fy = sy - y0;
							float px4[4];
							for (int q = 0; q < 4; q++) {
								const float a = sp.rgba[((size_t)y0 * sp.w + x0) * 4 + q], b = sp.rgba[((size_t)y0 * sp.w + x1) * 4 + q];
								const float cc = sp.rgba[((size_t)y1 * sp.w + x0) * 4 + q], d = sp.rgba[((size_t)y1 * sp.w + x1) * 4 + q];
								px4[q] = ((a + (b - a) * fx) + ((cc + (d - cc) * fx) - (a + (b - a) * fx)) * fy) / 255.0f;
							}
							const float al = px4[3];
							if (al < 0.04f) continue;
							const size_t k = (size_t)j * E + i;
							// толщина: по силуэту, края подняты (изгиб)
							const float top = h[k] + th * std::sqrt(al) * (1.0f + sp.curl * (u * u + w * w) * 0.8f);
							if (top > h[k]) h[k] = top;
							const float a = std::min(1.0f, al * 1.3f);
							for (int q = 0; q < 3; q++) spr_c[k * 3 + q] += (px4[q] * vv - spr_c[k * 3 + q]) * a;
							spr_w[k] = std::max(spr_w[k], a);
							if (c.det) {
								c.det->rank[k] = f.v;
								c.det->cover[k] = std::max(c.det->cover[k], a);
							}
						}
					}
				}
				if (op.rough >= 0) spr_rough = op.rough;
				break;
			}
			case MOP_STRATA: {
				// слои грунта (срез оврага, обрыв): полосы поперёк оси z тайла (на склоне рельефа — горизонтальные),
				// целое число на тайл (стык совпадает); у слоя своя твёрдость (выступает / вымыт) и тон; граница
				// искажена шумом зон (angle_var — сила), толщина ~ scale
				const float n_b = std::max(1.0f, std::round(c.T / std::max(4.0f * c.px, op.scale)));
				const float th = c.T / n_b;
				std::vector<float> warp(EE, 0.0f);
				const float rw = rmax_for(c, th * 3.0f);
				const float Ww = W_for(c, rw);
				fs.clear();
				owned(c, salt, Ww, 2.2f / (rw * rw), 0.0f, 0.0f, [&](Rng &rng) {
					return make_feature(rng, rw * rng.range(0.8f, 1.0f), 1.0f, 0, 180, rng.uni() < 0.5f ? -1.0f : 1.0f);
				}, fs);
				splat(c, fs, SH_BUMP, 0, 0, true, warp, nullptr);
				const float wk = th * std::max(0.0f, op.angle_var) / 30.0f;
				auto band = [&](int i) {
					const int m = ((i % (int)n_b) + (int)n_b) % (int)n_b;
					return (mix32(hcomb(salt, (uint32_t)m * 2654435761u)) >> 8) * (1.0f / 16777216.0f);
				};
				for (int j = 0; j < E; j++) {
					for (int i = 0; i < E; i++) {
						const size_t k = (size_t)j * E + i;
						const float z = tex_x(c, j) + warp[k] * wk;
						const float b = z / th;
						const int bi = (int)std::floor(b);
						const float f = b - bi;
						const float t = smooth01((f - (1.0f - op.softness * 0.5f)) / std::max(0.02f, op.softness * 0.5f));
						const float v = band(bi) + (band(bi + 1) - band(bi)) * t;
						// твёрдые выступают уступом (ступень ближе к нижней границе слоя)
						h[k] += op.amp * (v - 0.5f) * 2.0f * (0.75f + 0.25f * std::sin(f * PI_F));
						if (col) {
							col->w[k] = std::max(col->w[k], std::max(0.0f, std::min(1.0f, op.density)));
							col->v[k] = v;
						}
					}
				}
				break;
			}
			case MOP_SLABS: {
				// плиты (бетонные дорожные / аэродромные, тротуарные): сетка — целое число плит на тайл, шов по краю
				// тайла; ряды со сдвигом (density 0..1 — доля длины; в сдвинутом ряду у края — «добор»). У каждой плиты
				// своя просадка и наклон (spread, м): у плиты на ребре тайла — по цветам углов этого ребра (у соседа
				// Ванга то же ребро), в углу — по цвету угла, внутри — по всем углам тайла: в поле тайла (у соседей) —
				// та же плита, стыка нет. Шов: ширина width, глубина amp, фаска softness; цвет слоя — грязь в швах.
				const float Lx = std::max(4.0f * c.px, op.scale);
				const float Lz = std::max(4.0f * c.px, op.scale / std::max(0.05f, op.aspect));
				const int nx = std::max(1, (int)std::lround(c.T / Lx)), nz = std::max(1, (int)std::lround(c.T / Lz));
				const float sx = c.T / nx, sz = c.T / nz;
				const float hw = std::max(0.5f * c.px, op.width * 0.5f);
				const float ch = std::max(c.px, op.softness * op.width * 2.0f);
				const float stag = std::max(0.0f, std::min(1.0f, op.density));
				auto u01 = [](uint32_t h) { return (mix32(h) >> 8) * (1.0f / 16777216.0f); };
				// цвет угла в точке (X, Z) ∈ {0, T}² своего тайла
				auto corner_at = [&](float X, float Z) {
					return c.corner[(X > 0.5f * c.T ? 1 : 0) + (Z > 0.5f * c.T ? 2 : 0)];
				};
				const uint32_t tile_key = hcomb(hcomb(c.corner[0], c.corner[1]), hcomb(c.corner[2], c.corner[3]));
				for (int j = 0; j < E; j++) {
					const float z = tex_x(c, j);
					const int tzf = (int)std::floor(z / c.T);
					const float lz = z - tzf * c.T;
					const int iz = std::min(nz - 1, std::max(0, (int)std::floor(lz / sz)));
					const float off = (iz & 1) ? stag * sx : 0.0f;
					for (int i = 0; i < E; i++) {
						const size_t k = (size_t)j * E + i;
						const float x = tex_x(c, i);
						const int txf = (int)std::floor(x / c.T);
						const float lx = x - txf * c.T;
						int ix;
						float x0, x1;
						if (off > 0.0f && lx < off) {
							ix = -1;
							x0 = 0.0f;
							x1 = off;
						} else {
							ix = std::min(nx - 1, (int)std::floor((lx - off) / sx));
							x0 = off + ix * sx;
							x1 = std::min(c.T, x0 + sx);
						}
						const float z0 = iz * sz, z1 = z0 + sz;
						const float d = std::min(std::min(lx - x0, x1 - lx), std::min(lz - z0, z1 - lz));
						// ключ плиты: края кадра плиты в осях своего тайла (0 или T — общие с соседом), иначе — тайл
						const float ex = txf * c.T + (x0 <= 1e-4f ? 0.0f : c.T);   // ребро x, которого касается плита
						const float ez = tzf * c.T + (iz == 0 ? 0.0f : c.T);
						const bool on_x = (x0 <= 1e-4f || x1 >= c.T - 1e-4f) && (ex == 0.0f || ex == c.T);
						const bool on_z = (iz == 0 || iz == nz - 1) && (ez == 0.0f || ez == c.T);
						const float sgx = (x0 <= 1e-4f) ? 1.0f : -1.0f;      // плита справа от ребра (+) / слева (−)
						const float sgz = (iz == 0) ? 1.0f : -1.0f;
						uint32_t key;
						if (on_x && on_z) {
							key = hcomb(hcomb(corner_at(ex, ez), 0xC0u), (uint32_t)((sgx > 0 ? 1 : 0) + (sgz > 0 ? 2 : 0)));
						} else if (on_x) {
							key = hcomb(hcomb(hcomb(corner_at(ex, 0.0f), corner_at(ex, c.T)), 0xE1u),
									(uint32_t)(iz * 2 + (sgx > 0 ? 1 : 0)));
						} else if (on_z) {
							key = hcomb(hcomb(hcomb(corner_at(0.0f, ez), corner_at(c.T, ez)), 0xE2u),
									(uint32_t)((ix + 2) * 2 + (sgz > 0 ? 1 : 0)));
						} else {
							key = hcomb(tile_key, (uint32_t)((ix + 2) * 4099 + iz * 7 + (uint32_t)(txf + 1) * 131u + (uint32_t)(tzf + 1) * 17u));
						}
						key = hcomb(salt, key);
						const float r0 = u01(hcomb(key, 1u)) - 0.5f, gx = u01(hcomb(key, 2u)) - 0.5f, gz = u01(hcomb(key, 3u)) - 0.5f;
						const float u = (lx - 0.5f * (x0 + x1)) / sx, v = (lz - 0.5f * (z0 + z1)) / sz;
						const float top = op.spread * (r0 + 0.8f * (gx * u + gz * v));
						float prof;
						if (d <= hw) prof = -op.amp;
						else if (d <= hw + ch) prof = -op.amp * (1.0f - smooth01((d - hw) / ch));
						else prof = 0.0f;
						h[k] += (d <= hw ? 0.0f : top) + prof;
						if (col) {
							col->w[k] = std::max(col->w[k], d <= hw + 0.5f * ch ? 1.0f : 0.0f);
							col->v[k] = u01(hcomb(key, 4u));
						}
					}
				}
				break;
			}
			case MOP_ROUND: {
				// сглаживание части углов: только выпуклое (верхушки, рёбра) — к размытию сверху, ямки и щели остаются
				// резкими; на мягком (консистенция) сильнее; пятнами (patchiness, patch_scale) — где-то острое
				const int rt = std::max(1, std::min(6, (int)std::lround(op.radius / c.px)));
				std::vector<float> b = h;
				box_blur(b, E, rt);
				box_blur(b, E, std::max(1, rt / 2));
				std::vector<float> pv(EE, 0.0f);
				if (op.patchiness > 0) {
					FieldPts pf;
					if (patch_field(c, hcomb(salt, 0x40D1u), op.patch_scale, (c.M + 1) * c.px, pf)) {
						for (int j = 0; j < E; j++)
							for (int i = 0; i < E; i++) pv[(size_t)j * E + i] = pf.eval(tex_x(c, i), tex_x(c, j));
					}
				}
				const float s0 = std::max(0.0f, std::min(1.0f, op.strength));
				for (size_t k = 0; k < EE; k++) {
					if (b[k] >= h[k]) continue;
					float sk = s0 * (1.0f + wp * (2.0f * wf[k] - 1.0f) * 0.7f);
					sk *= std::exp(op.patchiness * std::max(-2.0f, std::min(2.0f, pv[k])));
					h[k] += (b[k] - h[k]) * std::max(0.0f, std::min(1.0f, sk));
				}
				break;
			}
			case MOP_VOLUME: {
				// крошки многих размеров (октавы): сферы-«пузыри» плотности со знаком у поверхности. Знак: sink — доля
				// пор (вычитают: дыры, подмытые края), остальные — наросты (нависают над соседним рельефом).
				// Центр по высоте — около местной поверхности (её считают и соседние тайлы одинаково — бесшовно).
				const float dz = c.px;
				float A = 0;
				for (int o = 0; o < std::max(1, op.octaves); o++) A += op.amp * std::pow(op.gain, (float)o);
				if (A <= 0) break;
				float hmin = 1e9f, hmax = -1e9f;
				for (size_t k = 0; k < EE; k++) {
					hmin = std::min(hmin, h[k]);
					hmax = std::max(hmax, h[k]);
				}
				vol.on = true;
				vol.dz = dz;
				// слои — на общей сетке по высоте (кратно dz), иначе у соседних тайлов разная дискретизация — шов
				vol.y0 = std::floor((hmin - 1.6f * A) / dz - 1.0f) * dz;
				vol.nb = std::max(2, (int)std::ceil((hmax + 1.6f * A + dz - vol.y0) / dz));
				const int nb = vol.nb;
				vol.base = h;
				vol.dens.assign(EE * nb, 0.0f);
				for (size_t k = 0; k < EE; k++) {
					for (int b = 0; b < nb; b++) vol.dens[k * nb + b] = h[k] - (vol.y0 + (b + 0.5f) * dz);
				}
				FieldPts vpf;
				float ro = op.scale, ao = op.amp;
				for (int o = 0; o < std::max(1, op.octaves); o++) {
					const float rr = rmax_for(c, ro);
					if (rr < 2.0f * c.px) break;   // мельче 2 текселей — рябь по текселю (шум), не крошки
					const float W = W_for(c, rr * 1.05f);
					if (o == 0 && op.patchiness > 0) patch_field(c, hcomb(salt, 0x9A7Cu), op.patch_scale, W, vpf);
					const float dens = 1.4f * std::max(0.0f, op.density) / (rr * rr);
					fs.clear();
					const float a0 = ao;
					owned(c, hcomb(salt, (uint32_t)o * 131u + 3u), W, dens, 0.0f, 0.0f, [&](Rng &rng) {
						const float r1 = rr * rng.range(0.55f, 1.0f);
						const float sg = rng.uni() < op.sink ? -1.0f : 1.0f;
						return make_feature(rng, r1, op.aspect * rng.range(0.85f, 1.2f), op.angle, op.angle_var,
								sg * a0 * rng.range(0.6f, 1.0f));
					}, fs);
					for (const Feature &f : fs) {
						float amp = f.h;
						if (op.patchiness > 0 && !vpf.fs.empty()) {
							amp *= std::exp(op.patchiness * std::max(-2.0f, std::min(2.0f, vpf.eval(f.x, f.z))));
						}
						// высота центра — от поверхности самого столбца (крошки «следуют» рельефу): центр мог лежать за
						// запасом тайла, где h нет, — у соседей вышло бы по-разному
						const float rv = f.r / std::max(1.0f, f.aspect) * 1.2f;   // вертикальная полуось
						const float yo = amp > 0 ? (f.a2 - 0.35f) * rv : -(f.a2 * 0.8f) * rv;
						const int bi0 = std::max(0, (int)std::floor((f.x - f.r) / c.px - 0.5f) + c.M);
						const int bi1 = std::min(E - 1, (int)std::ceil((f.x + f.r) / c.px - 0.5f) + c.M);
						const int bj0 = std::max(0, (int)std::floor((f.z - f.r) / c.px - 0.5f) + c.M);
						const int bj1 = std::min(E - 1, (int)std::ceil((f.z + f.r) / c.px - 0.5f) + c.M);
						for (int j = bj0; j <= bj1; j++) {
							const float dzz = tex_x(c, j) - f.z;
							for (int i = bi0; i <= bi1; i++) {
								const float dxx = tex_x(c, i) - f.x;
								const float u = (dxx * f.ca + dzz * f.sa) / f.r;
								const float w = (-dxx * f.sa + dzz * f.ca) * f.aspect / f.r;
								const float q2 = u * u + w * w;
								if (q2 >= 1) continue;
								const size_t k = (size_t)j * E + i;
								const float yc = vol.base[k] + yo;
								const int b0 = std::max(0, (int)std::floor((yc - rv - vol.y0) / dz));
								const int b1 = std::min(nb - 1, (int)std::ceil((yc + rv - vol.y0) / dz));
								for (int b = b0; b <= b1; b++) {
									const float yy = (vol.y0 + (b + 0.5f) * dz - yc) / rv;
									const float t2 = q2 + yy * yy;
									if (t2 >= 1) continue;
									const float kk = 1 - t2;
									vol.dens[k * nb + b] += amp * kk * kk * kk;
								}
							}
						}
					}
					ro /= std::max(1.2f, op.lacunarity);
					ao *= std::max(0.05f, op.gain);
				}
				// верх — первый твёрдый сверху (между слоями — линейно)
				for (size_t k = 0; k < EE; k++) {
					const float *dd = &vol.dens[k * nb];
					float top = vol.y0;
					for (int b = nb - 1; b >= 0; b--) {
						if (dd[b] > 0) {
							const float above = b + 1 < nb ? dd[b + 1] : -dz;
							const float t = dd[b] / std::max(1e-9f, dd[b] - above);
							top = vol.y0 + (b + 0.5f + std::min(1.0f, t)) * dz;
							break;
						}
					}
					h[k] = top;
				}
				break;
			}
			case MOP_PUDDLES: {
				for (size_t k = 0; k < EE; k++) {
					water[k] = std::max(water[k], op.level - h[k]);
				}
				break;
			}
		}
	}
	flow();
	// --- запекание ---
	// полость: размытие − высота
	std::vector<float> blur = h;
	box_blur(blur, E, std::max(2, (int)std::lround(0.012f / c.px)));
	const float span = std::max(1e-4f, r.h_hi - r.h_lo);
	// пятна цвета (свёрточный шум с масштабом var_scale)
	std::vector<float> var(EE, 0.0f);
	if (r.variation > 0) {
		const float rv = rmax_for(c, r.var_scale);
		const float W = W_for(c, rv);
		fs.clear();
		owned(c, 0xA11CEu, W, 2.2f / (rv * rv), 0.0f, 0.0f, [&](Rng &rng) {
			return make_feature(rng, rv * rng.range(0.8f, 1.0f), 1.0f, 0, 180, rng.uni() < 0.5f ? -1.0f : 1.0f);
		}, fs);
		splat(c, fs, SH_BUMP, 0, 0, true, var, nullptr);
	}
	const int g = std::max(0, std::min(gutter, c.M - 14));
	const int S = c.res + 2 * g;
	out.size = S;
	out.height.assign((size_t)S * S, 0.0f);
	out.albedo.assign((size_t)S * S * 4, 0);
	out.normal.assign((size_t)S * S * 4, 0);
	out.extra.assign((size_t)S * S * 4, 0);
	Grid G{ E, h };
	const int ao_r = 12;
	const float dirs[8][2] = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 }, { 0.7071f, 0.7071f }, { -0.7071f, 0.7071f },
		{ 0.7071f, -0.7071f }, { -0.7071f, -0.7071f } };
	// объём: занятость точки (м, координаты тайла; y — высота) и направления лучей AO
	auto vol_occ = [&](float x, float y, float z) -> bool {
		const int i = std::max(0, std::min(E - 1, (int)std::floor(x / c.px - 0.5f + c.M + 0.5f)));
		const int j = std::max(0, std::min(E - 1, (int)std::floor(z / c.px - 0.5f + c.M + 0.5f)));
		if (y < vol.y0) return true;
		const int b = (int)std::floor((y - vol.y0) / vol.dz);
		if (b >= vol.nb) return false;
		return vol.dens[((size_t)j * E + i) * vol.nb + b] > 0;
	};
	constexpr int NVR = 20;
	float vdirs[NVR * 3];
	for (int q = 0; q < NVR; q++) {
		const float u = (q + 0.5f) / NVR;
		const float ct = std::sqrt(1.0f - u), st = std::sqrt(u);
		const float ph = q * 2.39996323f;
		vdirs[q * 3] = st * std::cos(ph);
		vdirs[q * 3 + 1] = ct;      // вверх — y
		vdirs[q * 3 + 2] = st * std::sin(ph);
	}
	for (int oj = 0; oj < S; oj++) {
		const int j = oj - g + c.M;
		for (int oi = 0; oi < S; oi++) {
			const int i = oi - g + c.M;
			const size_t k = (size_t)j * E + i;
			const size_t o = (size_t)oj * S + oi;
			const float hv = h[k];
			out.height[o] = hv;
			const float dx = (G.get(i + 1, j) - G.get(i - 1, j)) / (2 * c.px);
			const float dz = (G.get(i, j + 1) - G.get(i, j - 1)) / (2 * c.px);
			const float nl = 1.0f / std::sqrt(dx * dx + dz * dz + 1);
			const float nx = -dx * nl, nz = -dz * nl;
			float ao = 0;
			if (vol.on && r.vol_ao) {
				// AO лучами по объёму (косинусное полушарие вокруг нормали): поры, щели под нависанием темнее
				const float ny = nl;
				float ws = 0;
				for (int q = 0; q < NVR; q++) {
					const float dx3 = vdirs[q * 3], dy3 = vdirs[q * 3 + 1], dz3 = vdirs[q * 3 + 2];
					const float wq = dx3 * nx + dy3 * ny + dz3 * nz;
					if (wq <= 0) continue;
					ws += wq;
					float px3 = tex_x(c, i) + nx * 0.5f * c.px, py3 = hv + 0.6f * vol.dz + ny * 0.3f * c.px, pz3 = tex_x(c, j) + nz * 0.5f * c.px;
					float st = 0.7f * c.px, dist = 0;
					bool hit = false;
					while (dist < ao_r * c.px) {
						px3 += dx3 * st;
						py3 += dy3 * st;
						pz3 += dz3 * st;
						dist += st;
						st *= 1.15f;
						if (vol_occ(px3, py3, pz3)) {
							hit = true;
							break;
						}
					}
					if (!hit) ao += wq;
				}
				ao = ws > 0 ? ao / ws : 1.0f;
			} else {
				// AO по горизонту, 8 направлений
				for (auto &d : dirs) {
					float mt = 0;
					for (int s = 1; s <= ao_r; s++) {
						const float hh = G.get(i + (int)std::lround(d[0] * s), j + (int)std::lround(d[1] * s));
						mt = std::max(mt, (hh - hv) / (s * c.px));
					}
					ao += 1.0f - mt / std::sqrt(1 + mt * mt);
				}
				ao /= 8.0f;
			}
			const float cav = blur[k] - hv;
			const float cav_n = std::max(0.0f, std::min(1.0f, cav / (span * 0.15f)));
			float col[3];
			gradient(r, (hv - r.h_lo) / span, col);
			const float vm = 1.0f + r.variation * std::max(-1.5f, std::min(1.5f, var[k]));
			float rough = r.rough_base + r.rough_cavity * cav_n + rough_add[k];
			float metal = r.metal;
			for (int q = 0; q < 3; q++) col[q] *= vm * (1.0f - r.cavity_dark * cav_n);
			for (const ColorLayer &L : layers) {
				const float wv = L.w[k];
				if (wv <= 0) continue;
				if (L.rgb[0] >= 0) {
					const float vv = 1.0f + L.var * (L.v[k] * 2 - 1);
					for (int q = 0; q < 3; q++) col[q] += (L.rgb[q] * vv * (1.0f - 0.5f * r.cavity_dark * cav_n) - col[q]) * wv;
				}
				if (L.rough >= 0) rough += (L.rough - rough) * wv;
				metal += (L.metal - metal) * wv;
			}
			if (spr_w[k] > 0) {
				// детали конструктора — свой цвет картинки
				const float a = spr_w[k];
				for (int q = 0; q < 3; q++) col[q] += (spr_c[k * 3 + q] * (1.0f - 0.3f * r.cavity_dark * cav_n) - col[q]) * a;
				if (spr_rough >= 0) rough += (spr_rough - rough) * a;
			}
			if (wet_on) {
				// мокрая — темнее, насыщеннее и гладкая плёнка (блики); сухая — светлее и шероховатая
				const float w = wl[k];
				const float lum = 0.3f * col[0] + 0.59f * col[1] + 0.11f * col[2];
				for (int q = 0; q < 3; q++) col[q] = (lum + (col[q] - lum) * (1.0f + 0.35f * w)) * (1.0f - 0.38f * w);
				rough = rough * (1.0f - 0.7f * w) + 0.08f * w + 0.1f * (1.0f - w);
			}
			if (wp > 0) {
				const float m = 2.0f * wf[k] - 1.0f;          // −1 плотно … 1 мягко
				// мягко — темнее и глаже (влага), плотно — светлее; следы: на плотном светлые и гладкие (утоптано)
				const float pk = prints[k];
				const float kc = (1.0f - 0.18f * wp * m) * (1.0f + pk * wp * (-m) * 0.22f);
				for (int q = 0; q < 3; q++) col[q] *= kc;
				rough -= wp * (0.22f * std::max(0.0f, m) + pk * 0.15f);
			}
			const float wd = water[k];
			if (wd > 0) {
				const float t = std::min(1.0f, wd / 0.003f);
				for (int q = 0; q < 3; q++) col[q] *= 1.0f - 0.45f * t;
				rough += (r.water_rough - rough) * t;
			}
			uint8_t *a = &out.albedo[o * 4];
			a[0] = u8(col[0]);
			a[1] = u8(col[1]);
			a[2] = u8(col[2]);
			a[3] = u8((hv - r.h_lo) / span);
			uint8_t *n = &out.normal[o * 4];
			n[0] = u8(nx * 0.5f + 0.5f);
			n[1] = u8(nz * 0.5f + 0.5f);
			n[2] = u8(ao);
			n[3] = u8(rough);
			uint8_t *e = &out.extra[o * 4];
			e[0] = u8(wd / 0.02f);
			e[1] = u8(glint[k]);
			if (r.detail) {
				// слой деталей: A — покрытие, R — число объекта (для плотности), G — высота над землёй (0..2 см)
				a[3] = u8(det.cover[k]);
				e[0] = u8(det.cover[k] > 0.01f ? 0.02f + 0.98f * det.rank[k] : 0.0f);
				e[1] = u8(std::max(0.0f, hv) / 0.02f);
			}
			e[2] = u8(cav_n);
			e[3] = u8(metal);
		}
	}
}

void material_bake_all(const MatRecipe &r, int gutter, std::vector<MatTile> &out, int threads) {
	material_bake_all_raw(r, gutter, out, threads);
	// высота в A альбедо (рельеф, POM, 3D): по настоящему размаху всех тайлов — иначе всё выше диапазона цвета
	// срезалось ровной «макушкой» на одной высоте
	float lo = 1e9f, hi = -1e9f;
	for (const MatTile &t : out)
		for (float v : t.height) {
			lo = std::min(lo, v);
			hi = std::max(hi, v);
		}
	if (hi <= lo) {
		lo = r.h_lo;
		hi = r.h_hi;
	}
	const float sp = std::max(1e-5f, hi - lo);
	for (MatTile &t : out) {
		t.a_lo = lo;
		t.a_hi = hi;
		if (r.detail) continue;   // у деталей A — покрытие
		for (size_t k = 0; k < t.height.size(); k++)
			t.albedo[k * 4 + 3] = (uint8_t)std::max(0.0f, std::min(255.0f, (t.height[k] - lo) / sp * 255.0f + 0.5f));
	}
	if (r.normalize_albedo > 0) {
		// микроуровень — модуляция: средняя яркость всех тайлов → normalize_albedo (обычно 0.5)
		double s = 0;
		size_t n = 0;
		for (const MatTile &t : out) {
			for (size_t k = 0; k < t.albedo.size(); k += 4) {
				s += t.albedo[k] + t.albedo[k + 1] + t.albedo[k + 2];
				n += 3;
			}
		}
		const float g = n > 0 && s > 0 ? (float)(r.normalize_albedo * 255.0 * n / s) : 1.0f;
		for (MatTile &t : out) {
			for (size_t k = 0; k < t.albedo.size(); k += 4) {
				for (int q = 0; q < 3; q++) t.albedo[k + q] = (uint8_t)std::min(255.0f, t.albedo[k + q] * g + 0.5f);
			}
		}
	}
}

void material_bake_all_raw(const MatRecipe &r, int gutter, std::vector<MatTile> &out, int threads) {
	out.assign(16, MatTile());
	// по умолчанию не больше 6 потоков: рабочая память запекания растёт с числом тайлов в работе (17.11 — на 12–16
	// потоках запекание атласа 4096 брало гигабайты и роняло стенд по нехватке ОЗУ)
	int nt = threads > 0 ? threads : std::min(6, (int)std::thread::hardware_concurrency());
	nt = std::max(1, std::min(16, nt));
	std::vector<std::thread> pool;
	for (int t = 0; t < nt; t++) {
		pool.emplace_back([&, t]() {
			for (int k = t; k < 16; k += nt) {
				material_bake_tile(r, k, gutter, out[k]);
			}
		});
	}
	for (auto &th : pool) th.join();
}

std::vector<uint8_t> material_compose(const std::vector<MatTile> &tiles, int res, int gutter, int64_t ix0, int64_t iz0,
		int cells_x, int cells_z, int step, uint32_t seed, int mode, float sun_az, float sun_el, int &out_w,
		int &out_h) {
	step = std::max(1, step);
	out_w = cells_x * res / step;
	out_h = cells_z * res / step;
	std::vector<uint8_t> out((size_t)out_w * out_h * 4, 255);
	if (tiles.size() < 16 || out_w <= 0 || out_h <= 0) {
		return out;
	}
	const float az = sun_az * PI_F / 180.0f, el = sun_el * PI_F / 180.0f;
	const float lx = std::sin(az) * std::cos(el), lz = -std::cos(az) * std::cos(el), ly = std::sin(el);
	const int S = res + 2 * gutter;
	if (mode >= 8) {
		// сырые каналы (3D-просмотр): 8 — высота float (м, 4 байта на пиксель), 9 — альбедо RGBA (A — высота),
		// 10 — нормаль RGBA (nx, nz, AO, шероховатость), 11 — extra RGBA (вода, блёстки, полость, металл)
		for (int oy = 0; oy < out_h; oy++) {
			for (int ox = 0; ox < out_w; ox++) {
				float acc[4] = { 0, 0, 0, 0 };
				int cnt = 0;
				for (int sj = 0; sj < step; sj++) {
					for (int si = 0; si < step; si++) {
						const int64_t gx = (int64_t)ox * step + si, gz = (int64_t)oy * step + sj;
						const int ti = mat_tile_index(ix0 + gx / res, iz0 + gz / res, seed);
						const MatTile &t = tiles[ti];
						if (t.size != S) continue;
						const size_t o = (size_t)(gz % res + gutter) * S + (size_t)(gx % res + gutter);
						if (mode == 8) {
							if (t.height.size() == (size_t)S * S) acc[0] += t.height[o];
						} else {
							const uint8_t *b = mode == 9 ? &t.albedo[o * 4] : mode == 10 ? &t.normal[o * 4] : &t.extra[o * 4];
							for (int q = 0; q < 4; q++) acc[q] += b[q];
						}
						cnt++;
					}
				}
				uint8_t *p = &out[((size_t)oy * out_w + ox) * 4];
				if (mode == 8) {
					const float v = cnt ? acc[0] / cnt : 0.0f;
					std::memcpy(p, &v, 4);
				} else {
					for (int q = 0; q < 4; q++) p[q] = (uint8_t)std::lround(cnt ? acc[q] / cnt : 0.0f);
				}
			}
		}
		return out;
	}
	for (int oy = 0; oy < out_h; oy++) {
		for (int ox = 0; ox < out_w; ox++) {
			float acc[3] = { 0, 0, 0 };
			int cnt = 0;
			for (int sj = 0; sj < step; sj++) {
				for (int si = 0; si < step; si++) {
					const int64_t gx = (int64_t)ox * step + si, gz = (int64_t)oy * step + sj;
					const int64_t cx = ix0 + gx / res, cz = iz0 + gz / res;
					const int ti = mat_tile_index(cx, cz, seed);
					const MatTile &t = tiles[ti];
					if (t.size != S) continue;
					const size_t o = (size_t)(gz % res + gutter) * S + (size_t)(gx % res + gutter);
					const uint8_t *a = &t.albedo[o * 4];
					const uint8_t *n = &t.normal[o * 4];
					const uint8_t *e = &t.extra[o * 4];
					float c[3];
					switch (mode) {
						case 0: {
							const float nx = n[0] / 127.5f - 1, nz = n[1] / 127.5f - 1;
							const float ny = std::sqrt(std::max(0.0f, 1 - nx * nx - nz * nz));
							const float dif = std::max(0.0f, nx * lx + ny * ly + nz * lz);
							const float ao = n[2] / 255.0f;
							const float sh = 0.28f * ao + 0.95f * dif * (0.5f + 0.5f * ao);
							// блик воды / блёсток — упрощённо
							const float spec = (e[0] > 0 ? 0.25f : 0.0f) * dif * dif + (e[1] / 255.0f) * 0.6f * dif;
							for (int q = 0; q < 3; q++) c[q] = a[q] / 255.0f * sh + spec;
							break;
						}
						case 1:
							for (int q = 0; q < 3; q++) c[q] = a[q] / 255.0f;
							break;
						case 2:
							c[0] = c[1] = c[2] = a[3] / 255.0f;
							break;
						case 3:
							c[0] = n[0] / 255.0f;
							c[1] = n[1] / 255.0f;
							c[2] = 1.0f;
							break;
						case 4:
							c[0] = c[1] = c[2] = n[2] / 255.0f;
							break;
						case 5:
							c[0] = c[1] = c[2] = n[3] / 255.0f;
							break;
						case 6:
							c[0] = e[1] / 255.0f;
							c[1] = e[1] / 255.0f;
							c[2] = std::min(1.0f, e[0] / 255.0f * 4.0f + e[1] / 255.0f);
							break;
						default: {
							const uint32_t hh = mix32((uint32_t)ti + 99u);
							c[0] = ((hh >> 0) & 255) / 255.0f;
							c[1] = ((hh >> 8) & 255) / 255.0f;
							c[2] = ((hh >> 16) & 255) / 255.0f;
						}
					}
					for (int q = 0; q < 3; q++) acc[q] += c[q];
					cnt++;
				}
			}
			uint8_t *p = &out[((size_t)oy * out_w + ox) * 4];
			for (int q = 0; q < 3; q++) p[q] = u8(cnt ? acc[q] / cnt : 0);
			p[3] = 255;
		}
	}
	return out;
}

namespace {

// mip-уровни середины тайлов (без полей), лениво: уровень k тайла t — среднее блоков 2^k из байтов
struct Mips {
	const MatSet *s = nullptr;
	int levels = 1;
	std::vector<std::vector<std::vector<float>>> lv;   // [tile][level] → size² × 8 (rgb, nx, nz, ao, rough, h)

	void init(const MatSet &set) {
		s = &set;
		levels = 1;
		for (int r = set.res; r > 1; r = (r + 1) / 2) levels++;
		lv.assign(16, std::vector<std::vector<float>>(levels));
	}
	int size(int k) const {
		int r = s->res;
		for (int i = 0; i < k; i++) r = std::max(1, (r + 1) / 2);
		return r;
	}
	const std::vector<float> &get(int t, int k) {
		std::vector<float> &out = lv[t][k];
		if (!out.empty()) return out;
		const int r = size(k), blk = 1 << k, S = s->res + 2 * s->gutter, res = s->res;
		const MatTile &T = (*s->tiles)[t];
		out.assign((size_t)r * r * 8, 0.0f);
		for (int j = 0; j < r; j++) {
			for (int i = 0; i < r; i++) {
				float acc[8] = {};
				int cnt = 0;
				for (int dj = 0; dj < blk; dj++) {
					const int y = std::min(res - 1, j * blk + dj);
					for (int di = 0; di < blk; di++) {
						const int x = std::min(res - 1, i * blk + di);
						const size_t o = (size_t)(y + s->gutter) * S + (x + s->gutter);
						acc[0] += T.albedo[o * 4];
						acc[1] += T.albedo[o * 4 + 1];
						acc[2] += T.albedo[o * 4 + 2];
						acc[3] += T.normal[o * 4];
						acc[4] += T.normal[o * 4 + 1];
						acc[5] += T.normal[o * 4 + 2];
						acc[6] += T.normal[o * 4 + 3];
						acc[7] += T.albedo[o * 4 + 3];
						cnt++;
					}
				}
				float *b = &out[((size_t)j * r + i) * 8];
				const float inv = 1.0f / (cnt * 255.0f);
				b[0] = acc[0] * inv;
				b[1] = acc[1] * inv;
				b[2] = acc[2] * inv;
				b[3] = acc[3] * inv * 2.0f - 1.0f;
				b[4] = acc[4] * inv * 2.0f - 1.0f;
				b[5] = acc[5] * inv;
				b[6] = acc[6] * inv;
				b[7] = acc[7] * inv;
			}
		}
		return out;
	}
};

// значение в мировой точке на уровне lv (билинейно внутри тайла)
void sample_set(const MatSet &s, Mips &m, double x, double z, int lv, float out[8]) {
	const double u = x / s.tile_m, v = z / s.tile_m;
	const int64_t cx = (int64_t)std::floor(u), cz = (int64_t)std::floor(v);
	const int t = mat_tile_index(cx, cz, s.seed);
	lv = std::max(0, std::min(m.levels - 1, lv));
	const int r = m.size(lv);
	const std::vector<float> &a = m.get(t, lv);
	const float fx = (float)((u - cx) * r - 0.5), fz = (float)((v - cz) * r - 0.5);
	const int x0 = std::max(0, std::min(r - 1, (int)std::floor(fx))), z0 = std::max(0, std::min(r - 1, (int)std::floor(fz)));
	const int x1 = std::min(r - 1, x0 + 1), z1 = std::min(r - 1, z0 + 1);
	const float tx = std::max(0.0f, std::min(1.0f, fx - x0)), tz = std::max(0.0f, std::min(1.0f, fz - z0));
	for (int q = 0; q < 8; q++) {
		const float p00 = a[((size_t)z0 * r + x0) * 8 + q], p10 = a[((size_t)z0 * r + x1) * 8 + q];
		const float p01 = a[((size_t)z1 * r + x0) * 8 + q], p11 = a[((size_t)z1 * r + x1) * 8 + q];
		out[q] = (p00 * (1 - tx) + p10 * tx) * (1 - tz) + (p01 * (1 - tx) + p11 * tx) * tz;
	}
}

} // namespace

std::vector<uint8_t> material_view(const MatSet &meso, const MatSet &micro, float micro_strength, double cx, double cz,
		float width_m, int out_px, float cam_dist, float micro_distance, float sun_az, float sun_el, int mode) {
	std::vector<uint8_t> out((size_t)out_px * out_px * 4, 255);
	if (!meso.tiles || meso.tiles->size() < 16 || out_px < 1) {
		return out;
	}
	Mips mm, mu;
	mm.init(meso);
	const bool has_micro = micro.tiles && micro.tiles->size() >= 16 && micro_strength > 0;
	if (has_micro) mu.init(micro);
	const float mpp = width_m / out_px;
	// уровень: текселей на пиксель → log2
	const float tex_meso = meso.tile_m / meso.res;
	const int lv_meso = std::max(0, (int)std::floor(std::log2(std::max(1.0f, mpp / tex_meso)) + 0.5f));
	float mw = 0;
	int lv_micro = 0;
	if (has_micro) {
		const float tex_micro = micro.tile_m / micro.res;
		const float tpp = mpp / tex_micro;
		auto sst = [](float a, float b, float x) {
			const float t = std::max(0.0f, std::min(1.0f, (x - a) / (b - a)));
			return t * t * (3 - 2 * t);
		};
		(void)tpp;
		mw = 1.0f - sst(micro_distance * 0.6f, micro_distance, cam_dist);
		lv_micro = std::max(0, (int)std::floor(std::log2(std::max(1.0f, tpp)) + 0.5f));
	}
	const float az = sun_az * PI_F / 180.0f, el = sun_el * PI_F / 180.0f;
	const float lx = std::sin(az) * std::cos(el), lz = -std::cos(az) * std::cos(el), ly = std::sin(el);
	for (int j = 0; j < out_px; j++) {
		for (int i = 0; i < out_px; i++) {
			const double x = cx + ((i + 0.5) / out_px - 0.5) * width_m;
			const double z = cz + ((j + 0.5) / out_px - 0.5) * width_m;
			float a[8];
			sample_set(meso, mm, x, z, lv_meso, a);
			float col[3] = { a[0], a[1], a[2] };
			float nx = a[3], nz = a[4], ao = a[5], rough = a[6];
			if (has_micro) {
				const float mask = std::max(0.0f, std::min(1.0f, (rough - 0.12f) / 0.18f)) * micro_strength;
				const float k = mw * mask;
				if (k > 0.003f) {
					float b[8];
					sample_set(micro, mu, x, z, lv_micro, b);
					for (int q = 0; q < 3; q++) col[q] *= 1.0f + (b[0] * 2.0f - 1.0f) * k;
					nx += b[3] * 0.5f * k;
					nz += b[4] * 0.5f * k;
					ao *= 1.0f + (b[5] - 1.0f) * k;
				}
			}
			const float ny = std::sqrt(std::max(0.05f, 1.0f - nx * nx - nz * nz));
			const float nl = 1.0f / std::sqrt(nx * nx + ny * ny + nz * nz);
			const float dif = std::max(0.0f, (nx * lx + ny * ly + nz * lz) * nl);
			const float sh = 0.28f * ao + 0.95f * dif * (0.5f + 0.5f * ao);
			uint8_t *o = &out[((size_t)j * out_px + i) * 4];
			float oc[3];
			switch (mode) {
				case 1: oc[0] = col[0]; oc[1] = col[1]; oc[2] = col[2]; break;                       // цвет
				case 2: oc[0] = oc[1] = oc[2] = a[7]; break;                                          // высота
				case 3: oc[0] = nx * 0.5f + 0.5f; oc[1] = nz * 0.5f + 0.5f; oc[2] = 1.0f; break;    // нормаль
				case 4: oc[0] = oc[1] = oc[2] = ao; break;                                            // AO
				case 5: case 6: oc[0] = oc[1] = oc[2] = rough; break;                                 // шероховатость
				case 7: {                                                                              // тайлы
					const int64_t tx = (int64_t)std::floor(x / meso.tile_m), tz = (int64_t)std::floor(z / meso.tile_m);
					const uint32_t hh = mix32((uint32_t)mat_tile_index(tx, tz, meso.seed) + 99u);
					oc[0] = (hh & 255) / 255.0f * sh;
					oc[1] = ((hh >> 8) & 255) / 255.0f * sh;
					oc[2] = ((hh >> 16) & 255) / 255.0f * sh;
					break;
				}
				default: for (int q = 0; q < 3; q++) oc[q] = col[q] * sh;
			}
			for (int q = 0; q < 3; q++) o[q] = u8(oc[q]);
			o[3] = 255;
		}
	}
	return out;
}

} // namespace terra
