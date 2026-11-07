#include "zones.h"
#include "areas.h"

#include <algorithm>
#include <cmath>
#include <cstring>

namespace terra {

namespace {

inline uint32_t zhash(int64_t x, int64_t z, uint32_t s) {
	uint64_t v = (uint64_t)x * 0x9E3779B97F4A7C15ull ^ ((uint64_t)z + 0x632BE59BD9B4E019ull) * 0xC2B2AE3D27D4EB4Full ^
			(uint64_t)s * 0x165667B19E3779F9ull;
	v ^= v >> 31;
	v *= 0xBF58476D1CE4E5B9ull;
	v ^= v >> 29;
	return (uint32_t)(v >> 32);
}

// value-noise −1..1 в мировых координатах (м), ячейка scale м; 2 октавы
float wnoise(double x, double z, double scale, uint32_t seed) {
	float sum = 0, amp = 0.65f, norm = 0;
	double f = 1.0 / std::max(scale, 1e-3);
	for (int o = 0; o < 2; o++) {
		const double u = x * f, v = z * f;
		const double fu = std::floor(u), fv = std::floor(v);
		const int64_t xi = (int64_t)fu, zi = (int64_t)fv;
		float tx = (float)(u - fu), tz = (float)(v - fv);
		tx = tx * tx * (3 - 2 * tx);
		tz = tz * tz * (3 - 2 * tz);
		auto h = [&](int64_t a, int64_t b) { return (zhash(a, b, seed + o * 7919u) & 0xFFFFFF) / 8388607.5f - 1.0f; };
		const float a = h(xi, zi), b = h(xi + 1, zi), c = h(xi, zi + 1), d = h(xi + 1, zi + 1);
		sum += amp * ((a * (1 - tx) + b * tx) * (1 - tz) + (c * (1 - tx) + d * tx) * tz);
		norm += amp;
		amp *= 0.5f;
		f *= 2.03;
	}
	return sum / norm;
}

inline float sstep(float a, float b, float x) {
	if (b == a) {
		return x < a ? 0.0f : 1.0f;
	}
	float t = (x - a) / (b - a);
	t = t < 0 ? 0 : (t > 1 ? 1 : t);
	return t * t * (3 - 2 * t);
}

// шум на сетке с шагом stride отсчётов поверх прямоугольника [i0, i0+w) × [j0, j0+h) (отсчёты уровня от угла
// тайла) — потом билинейно; шум крупнее шага в разы, разница незаметна, а считать в stride² раз меньше
struct NoiseGrid {
	int i0 = 0, j0 = 0, gw = 0, gh = 0, stride = 1;
	std::vector<float> g;
	void build(int pi0, int pj0, int w, int h, int64_t g0x, int64_t g0z, double sp, double scale, uint32_t seed) {
		// шаг — степень двойки, узлы кратны шагу в глобальных отсчётах: у соседних тайлов узлы совпадают (без швов)
		stride = 1;
		while (stride < 8 && stride * 2 <= scale / sp / 4.0) {
			stride *= 2;
		}
		auto fl = [&](int64_t v) { return (int)(((v % stride) + stride) % stride); };
		i0 = pi0 - fl(g0x + pi0);
		j0 = pj0 - fl(g0z + pj0);
		gw = (w + (pi0 - i0) + stride - 1) / stride + 2;
		gh = (h + (pj0 - j0) + stride - 1) / stride + 2;
		g.resize((size_t)gw * gh);
		for (int b = 0; b < gh; b++) {
			for (int a = 0; a < gw; a++) {
				const double x = (double)(g0x + i0 + a * stride) * sp, z = (double)(g0z + j0 + b * stride) * sp;
				g[(size_t)b * gw + a] = wnoise(x, z, scale, seed);
			}
		}
	}
	float at(int i, int j) const {
		const float u = (float)(i - i0) / stride, v = (float)(j - j0) / stride;
		int a = (int)u, b = (int)v;
		a = std::max(0, std::min(gw - 2, a));
		b = std::max(0, std::min(gh - 2, b));
		const float fu = u - a, fv = v - b;
		const float *r0 = &g[(size_t)b * gw + a];
		const float *r1 = r0 + gw;
		return (r0[0] * (1 - fu) + r0[1] * fu) * (1 - fv) + (r1[0] * (1 - fu) + r1[1] * fu) * fv;
	}
};

struct Nb {
	const float *const (*nb)[ZF_COUNT];
	int n, m;
	// значение поля f в отсчёте (i, j) относительно угла центрального тайла (−m..2m); нет соседа / NaN — край центра
	float at(int f, int i, int j) const {
		const int dx = i < 0 ? -1 : (i > m ? 1 : 0);
		const int dz = j < 0 ? -1 : (j > m ? 1 : 0);
		const float *a = nb[(dz + 1) * 3 + dx + 1][f];
		if (a) {
			const float v = a[(size_t)(j - dz * m) * n + (i - dx * m)];
			if (!std::isnan(v)) {
				return v;
			}
		}
		const float *c = nb[4][f];
		if (!c) {
			return NAN;
		}
		const int ci = std::max(0, std::min(m, i)), cj = std::max(0, std::min(m, j));
		return c[(size_t)cj * n + ci];
	}
	float bilinear(int f, float x, float z) const {
		const int i = (int)std::floor(x), j = (int)std::floor(z);
		const float fx = x - i, fz = z - j;
		if (f == 1) {   // экспозиция — ближайший
			return at(f, i + (fx >= 0.5f), j + (fz >= 0.5f));
		}
		const float a = at(f, i, j), b = at(f, i + 1, j), c = at(f, i, j + 1), d = at(f, i + 1, j + 1);
		if (std::isnan(a) || std::isnan(b) || std::isnan(c) || std::isnan(d)) {
			return at(f, i + (fx >= 0.5f), j + (fz >= 0.5f));
		}
		return (a * (1 - fx) + b * fx) * (1 - fz) + (c * (1 - fx) + d * fx) * fz;
	}
};

// поля области вокруг тайла в непрерывных массивах (одно чтение соседей на отсчёт, дальше — быстрый билинейный)
struct Region {
	int lo = 0, S = 0;
	std::vector<float> a[ZF_COUNT];
	void build(const Nb &F, const bool *use, int p_lo, int p_hi) {
		lo = p_lo;
		S = p_hi - p_lo + 1;
		for (int f = 0; f < ZF_COUNT; f++) {
			if (!use[f]) {
				continue;
			}
			a[f].resize((size_t)S * S);
			for (int j = 0; j < S; j++) {
				for (int i = 0; i < S; i++) {
					a[f][(size_t)j * S + i] = F.at(f, i + lo, j + lo);
				}
			}
		}
	}
	inline float at(int f, int i, int j) const {
		i = std::max(0, std::min(S - 1, i - lo));
		j = std::max(0, std::min(S - 1, j - lo));
		return a[f][(size_t)j * S + i];
	}
	float bilinear(int f, float x, float z) const {
		const int i = (int)std::floor(x), j = (int)std::floor(z);
		const float fx = x - i, fz = z - j;
		if (f == 1 || (fx == 0.0f && fz == 0.0f)) {
			return at(f, i + (fx >= 0.5f), j + (fz >= 0.5f));
		}
		const float va = at(f, i, j), vb = at(f, i + 1, j), vc = at(f, i, j + 1), vd = at(f, i + 1, j + 1);
		if (std::isnan(va) || std::isnan(vb) || std::isnan(vc) || std::isnan(vd)) {
			return at(f, i + (fx >= 0.5f), j + (fz >= 0.5f));
		}
		return (va * (1 - fx) + vb * fx) * (1 - fz) + (vc * (1 - fx) + vd * fx) * fz;
	}
};

float zone_score(const Zone &z, const float *vals) {
	// bias + Σ w·ln(кривая) = bias + ln(Π кривая^w) — один логарифм на зону
	float prod = 1.0f;
	for (const ZoneCurve &c : z.curves) {
		const float v = vals[c.field];
		if (std::isnan(v)) {
			continue;
		}
		const float k = std::max(zone_curve(c, v), 1e-4f);
		prod *= c.weight == 1.0f ? k : std::pow(k, c.weight);
		if (prod < 1e-30f) {
			prod = 1e-30f;
		}
	}
	return z.bias + std::log(prod);
}

float layer_thickness(const ZoneLayer &l, float scale, const float *vals, float noise, float rock) {
	float t = l.thickness * scale;
	const float sed = vals[ZF_SEDIMENT];
	if (!std::isnan(sed) && (l.deposit_k != 0 || l.erode_k != 0)) {
		t += sed > 0 ? l.deposit_k * sed : l.erode_k * sed;
	}
	if (t <= 0) {
		return 0;
	}
	for (const ZoneCurve &c : l.curves) {
		const float v = vals[c.field];
		if (std::isnan(v)) {
			continue;
		}
		const float k = zone_curve(c, v);
		t *= c.weight == 1.0f ? k : std::pow(k, c.weight);
		if (t <= 0) {
			return 0;
		}
	}
	if (rock != 0.0f && l.rock_k != 0.0f) {
		t *= std::max(0.0f, std::min(3.0f, 1.0f - l.rock_k * rock));
	}
	return t * std::max(0.0f, 1.0f + l.noise_amp * noise);
}

inline float hint_wet(uint32_t h) {
	return ((int)(h & 255u) - 128) / 127.0f;
}

inline float hint_rock(uint32_t h) {
	return ((int)((h >> 8) & 255u) - 128) / 127.0f;
}

// колонка слоёв зоны → веса поверхностей (acc[64] += w·…); lt (может быть nullptr) += w·толщина
void column(const ZoneParams &p, const Zone &z, float w, const float *vals, const float *lnoise, float *acc, float *lt,
		float rock = 0.0f) {
	float rem = 1;
	const int L = (int)p.layers.size();
	for (int l = L - 1; l >= 0; l--) {
		const ZoneLayer &ly = p.layers[l];
		const float sc = l < (int)z.lscale.size() ? z.lscale[l] : 1.0f;
		const float t = layer_thickness(ly, sc, vals, lnoise[l], rock);
		if (lt) {
			lt[l] += w * t;
		}
		const float c = l == 0 ? 1.0f : (t <= 0 ? 0.0f : sstep(0, std::max(ly.fade, 1e-4f), t));
		if (c > 0 && rem > 0) {
			int s = l < (int)z.lsurf.size() && z.lsurf[l] >= 0 ? z.lsurf[l] : ly.surface;
			s = std::max(0, std::min(62, s));
			acc[s] += w * rem * c;
			rem *= 1 - c;
		}
		if (rem < 1e-3f && !lt) {
			break;
		}
	}
}

uint32_t pack_word(const float *acc, float wet) {
	int b = -1, o = -1;
	for (int s = 0; s < 63; s++) {
		if (acc[s] <= 0) {
			continue;
		}
		if (b < 0 || acc[s] > acc[b]) {
			o = b;
			b = s;
		} else if (o < 0 || acc[s] > acc[o]) {
			o = s;
		}
	}
	if (b < 0) {
		return 63u | (63u << 6);
	}
	uint32_t bl = 0;
	if (o >= 0 && acc[o] > 0) {
		bl = (uint32_t)std::lround(255.0f * acc[o] / (acc[b] + acc[o]));
	}
	if (bl == 0) {
		o = b;
	}
	const uint32_t wf = (uint32_t)std::lround(std::max(0.0f, std::min(1.0f, wet)) * 15.0f);
	return (uint32_t)b | ((uint32_t)o << 6) | (std::min(bl, 254u) << 12) | (wf << 20);
}

float moisture(const ZoneParams &p, const float *vals) {
	float w = 0;
	if (!std::isnan(vals[6])) {
		w = sstep(p.wet_twi_lo, p.wet_twi_hi, vals[6]);
	}
	if (!std::isnan(vals[7]) && p.wet_depr > 0) {
		w = std::max(w, std::min(1.0f, vals[7] / p.wet_depr));
	}
	return w;
}

void softmax(const ZoneParams &p, float *s, int Z) {
	float mx = -1e30f;
	for (int z = 0; z < Z; z++) {
		if (p.zones[z].enabled) {
			mx = std::max(mx, s[z]);
		}
	}
	float sum = 0;
	for (int z = 0; z < Z; z++) {
		s[z] = p.zones[z].enabled ? std::exp(p.sharpness * (s[z] - mx)) : 0.0f;
		sum += s[z];
	}
	for (int z = 0; z < Z; z++) {
		s[z] = sum > 0 ? s[z] / sum : 0.0f;
	}
}

} // namespace

float zone_curve(const ZoneCurve &c, float v) {
	float up = 1, dn = 1;
	if (c.lo1 > c.lo0) {
		up = sstep(c.lo0, c.lo1, v);
	}
	if (c.hi0 > c.hi1) {
		dn = 1.0f - sstep(c.hi1, c.hi0, v);
	}
	return up * dn;
}

bool ZoneParams::parse(const double *a, int64_t size) {
	int64_t k = 0;
	auto need = [&](int64_t c) { return k + c <= size; };
	const int ver = size > 0 ? (int)a[0] : 0;
	if (!need(16) || ver < 1 || ver > 4) {
		return false;
	}
	const int Z = (int)a[1], L = (int)a[2];
	sharpness = (float)a[3];
	ragged = (float)a[4];
	ragged_scale = (float)a[5];
	sinuosity = (float)a[6];
	sinuosity_scale = (float)a[7];
	min_patch = (float)a[8];
	spacing = a[9];
	seed = (uint32_t)(int64_t)a[10];
	water_level = (float)a[11];
	wet_twi_lo = (float)a[12];
	wet_twi_hi = (float)a[13];
	wet_depr = (float)a[14];
	k = 16;
	if (Z < 0 || Z > 32 || L < 1 || L > 16) {
		return false;
	}
	auto curves = [&](std::vector<ZoneCurve> &out) {
		if (!need(1)) {
			return false;
		}
		const int nc = (int)a[k++];
		if (nc < 0 || nc > 32 || !need((int64_t)nc * 6)) {
			return false;
		}
		for (int i = 0; i < nc; i++) {
			ZoneCurve c;
			c.field = (int)a[k];
			c.lo0 = (float)a[k + 1];
			c.lo1 = (float)a[k + 2];
			c.hi1 = (float)a[k + 3];
			c.hi0 = (float)a[k + 4];
			c.weight = (float)a[k + 5];
			k += 6;
			if (c.field < 0 || c.field >= ZF_COUNT) {
				return false;
			}
			out.push_back(c);
		}
		return true;
	};
	layers.assign(L, ZoneLayer());
	for (int l = 0; l < L; l++) {
		const int lw = ver >= 3 ? 8 : (ver >= 2 ? 7 : 5);
		if (!need(lw)) {
			return false;
		}
		ZoneLayer &ly = layers[l];
		ly.surface = (int)a[k];
		ly.thickness = (float)a[k + 1];
		ly.fade = (float)a[k + 2];
		ly.noise_amp = (float)a[k + 3];
		ly.noise_scale = (float)a[k + 4];
		if (ver >= 2) {
			ly.deposit_k = (float)a[k + 5];
			ly.erode_k = (float)a[k + 6];
		}
		if (ver >= 3) {
			ly.rock_k = (float)a[k + 7];
		}
		k += lw;
		if (!curves(ly.curves)) {
			return false;
		}
	}
	zones.assign(Z, Zone());
	for (int z = 0; z < Z; z++) {
		if (!need(2)) {
			return false;
		}
		Zone &zn = zones[z];
		zn.enabled = a[k] != 0.0;
		zn.bias = (float)a[k + 1];
		k += 2;
		if (!curves(zn.curves) || !need((int64_t)L * 2)) {
			return false;
		}
		zn.lscale.resize(L);
		zn.lsurf.resize(L);
		for (int l = 0; l < L; l++) {
			zn.lscale[l] = (float)a[k++];
			zn.lsurf[l] = (int)a[k++];
		}
	}
	areas.clear();
	if (ver >= 4 && need(1)) {
		const int na = (int)a[k++];
		for (int q = 0; q < na; q++) {
			if (!need(7)) {
				return false;
			}
			ZoneArea ar;
			ar.kind = (int)a[k];
			ar.zone = (int)a[k + 1];
			ar.strength = (float)a[k + 2];
			ar.feather = (float)a[k + 3];
			ar.value = (float)a[k + 4];
			ar.exclusive = a[k + 5] != 0.0;
			const int np = (int)a[k + 6];
			k += 7;
			if (np < 0 || np > 100000 || !need((int64_t)np * 2)) {
				return false;
			}
			ar.poly.assign(a + k, a + k + np * 2);
			k += np * 2;
			ar.x0 = ar.z0 = 1e300;
			ar.x1 = ar.z1 = -1e300;
			for (int i = 0; i < np; i++) {
				ar.x0 = std::min(ar.x0, ar.poly[i * 2]);
				ar.x1 = std::max(ar.x1, ar.poly[i * 2]);
				ar.z0 = std::min(ar.z0, ar.poly[i * 2 + 1]);
				ar.z1 = std::max(ar.z1, ar.poly[i * 2 + 1]);
			}
			areas.push_back(std::move(ar));
		}
	}
	return true;
}

namespace {
inline float area_weight(const ZoneArea &ar, double x, double z) {
	if (x < ar.x0 || x > ar.x1 || z < ar.z0 || z > ar.z1) {
		return 0.0f;
	}
	const double d = polygon_sdist(ar.poly.data(), (int)ar.poly.size() / 2, x, z);
	if (d <= 0) {
		return 0.0f;
	}
	if (ar.feather <= 0) {
		return 1.0f;
	}
	double t = std::min(1.0, d / ar.feather);
	return (float)(t * t * (3 - 2 * t));
}
} // namespace

void compute_zones(const float *const nb[9][ZF_COUNT], int n, int64_t tx, int64_t tz, const ZoneParams &p,
		uint32_t *control, uint32_t *info, const uint32_t *const hint[9]) {
	const int m = n - 1;
	const int Z = (int)p.zones.size(), L = (int)p.layers.size();
	const double sp = p.spacing;
	const int64_t g0x = tx * m, g0z = tz * m;
	Nb F{ nb, n, m };
	if (Z == 0) {
		for (size_t k = 0; k < (size_t)n * n; k++) {
			control[k] = 63u | (63u << 6);
			info[k] = 255u | (255u << 8);
		}
		return;
	}
	// какие поля читают зоны (с искажением) и слои (без)
	bool zf[ZF_COUNT] = {}, lf[ZF_COUNT] = {};
	for (const Zone &z : p.zones) {
		for (const ZoneCurve &c : z.curves) {
			zf[c.field] = true;
		}
	}
	for (const ZoneLayer &l : p.layers) {
		for (const ZoneCurve &c : l.curves) {
			lf[c.field] = true;
		}
	}
	lf[6] = lf[7] = true;   // влажность
	for (const ZoneLayer &l : p.layers) {
		if (l.deposit_k != 0 || l.erode_k != 0) {
			lf[ZF_SEDIMENT] = true;
		}
	}
	// размытие баллов (мин. пятно): гаусс σ = мин. пятно / 4; запас области — 3σ
	const float sigma = p.min_patch / (4.0f * (float)sp);
	const int br = sigma >= 0.3f ? std::min(m / 2, (int)std::ceil(3 * sigma)) : 0;
	const int M = br;
	const int R = n + 2 * M;
	float wamp = (float)(p.sinuosity / sp);
	wamp = std::min(wamp, (float)(m - M - 2));
	std::vector<float> sc((size_t)Z * R * R);
	NoiseGrid wx, wz;
	if (wamp > 0.01f) {
		wx.build(-M, -M, R, R, g0x, g0z, sp, p.sinuosity_scale, p.seed + 1);
		wz.build(-M, -M, R, R, g0x, g0z, sp, p.sinuosity_scale, p.seed + 2);
	}
	// WT1 (вода Terra): высота над водой может прийти готовой (местный уровень водоёмов, карта воды) - тогда она поле
	// как прочие; нет - высота минус общий уровень воды
	const bool aw_given = nb[4][ZF_ABOVE_WATER] != nullptr;
	bool ru[ZF_COUNT];
	for (int f = 0; f < ZF_COUNT; f++) {
		ru[f] = zf[f] && (f != ZF_ABOVE_WATER || aw_given);
	}
	if (zf[ZF_ABOVE_WATER] && !aw_given) {
		ru[ZF_HEIGHT] = true;
	}
	const int pad = M + (int)std::ceil(wamp) + 2;
	Region Rg;
	Rg.build(F, ru, std::max(-m, -pad), std::min(2 * m, m + pad));
	// подсказки кисти: ближайший отсчёт (−m..2m, как Nb); нет тайла — нейтрально
	auto hint_at = [&](int i, int j) -> uint32_t {
		if (!hint) {
			return 0x00008080u;
		}
		const int dx = i < 0 ? -1 : (i > m ? 1 : 0);
		const int dz = j < 0 ? -1 : (j > m ? 1 : 0);
		const uint32_t *a = hint[(dz + 1) * 3 + dx + 1];
		if (!a) {
			return 0x00008080u;
		}
		const int li = std::max(0, std::min(m, i - dx * m)), lj = std::max(0, std::min(m, j - dz * m));
		return a[(size_t)lj * n + li];
	};
	// области, задевающие область расчёта тайла
	std::vector<int> act;
	{
		const double bx0 = (double)(g0x - M) * sp, bx1 = (double)(g0x + m + M) * sp;
		const double bz0 = (double)(g0z - M) * sp, bz1 = (double)(g0z + m + M) * sp;
		for (int ai = 0; ai < (int)p.areas.size(); ai++) {
			const ZoneArea &ar = p.areas[ai];
			if (ar.poly.size() >= 6 && ar.x1 >= bx0 && ar.x0 <= bx1 && ar.z1 >= bz0 && ar.z0 <= bz1) {
				act.push_back(ai);
			}
		}
	}
	std::vector<float> area_wet(act.empty() ? 0 : (size_t)n * n, 0.0f), area_rock(act.empty() ? 0 : (size_t)n * n, 0.0f);
	float vals[ZF_COUNT];
	std::fill(vals, vals + ZF_COUNT, NAN);
	for (int j = -M; j <= m + M; j++) {
		for (int i = -M; i <= m + M; i++) {
			float x = (float)i, z = (float)j;
			if (wamp > 0.01f) {
				x += wamp * wx.at(i, j);
				z += wamp * wz.at(i, j);
			}
			for (int f = 0; f < ZF_COUNT; f++) {
				if (zf[f] && f != ZF_ABOVE_WATER) {
					vals[f] = Rg.bilinear(f, x, z);
				}
			}
			if (zf[ZF_ABOVE_WATER]) {
				vals[ZF_ABOVE_WATER] = aw_given ? Rg.bilinear(ZF_ABOVE_WATER, x, z) : Rg.bilinear(ZF_HEIGHT, x, z) - p.water_level;
			}
			const size_t r = (size_t)(j + M) * R + (i + M);
			const uint32_t hw = hint_at(i, j);
			if (hw != 0x00008080u && !std::isnan(vals[6])) {
				vals[6] += 6.0f * hint_wet(hw);
			}
			// области-маски: вес в точке отсчёта (без искажения — край как нарисован)
			float awet = 0, arock = 0;
			const double wxs = (double)(g0x + i) * sp, wzs = (double)(g0z + j) * sp;
			for (int ai : act) {
				const ZoneArea &ar = p.areas[ai];
				const float aw = area_weight(ar, wxs, wzs);
				if (aw <= 0) {
					continue;
				}
				if (ar.kind == 1) {
					awet += aw * ar.strength * ar.value;
				} else if (ar.kind == 2) {
					arock += aw * ar.strength * ar.value;
				}
			}
			if (awet != 0 && !std::isnan(vals[6])) {
				vals[6] += 6.0f * awet;
			}
			if (!act.empty() && i >= 0 && j >= 0 && i <= m && j <= m) {
				area_wet[(size_t)j * n + i] = awet;
				area_rock[(size_t)j * n + i] = arock;
			}
			for (int q = 0; q < Z; q++) {
				sc[(size_t)q * R * R + r] = p.zones[q].enabled ? zone_score(p.zones[q], vals) : -1e9f;
			}
			for (int ai : act) {
				const ZoneArea &ar = p.areas[ai];
				if (ar.kind != 0 || ar.zone < 0 || ar.zone >= Z) {
					continue;
				}
				const float aw = area_weight(ar, wxs, wzs) * ar.strength;
				if (aw <= 0) {
					continue;
				}
				float &sv = sc[(size_t)ar.zone * R * R + r];
				sv += aw * std::max(0.0f, 2.0f - sv);
				if (ar.exclusive) {
					for (int q = 0; q < Z; q++) {
						if (q != ar.zone) {
							sc[(size_t)q * R * R + r] -= 12.0f * aw;
						}
					}
				}
			}
			const uint32_t hz = (hw >> 16) & 255u;
			if (hz > 0 && (int)hz <= Z) {
				// подсказка зоны: балл тянется к 2 (выше любой «естественной» зоны) с долей силы
				float &sv = sc[(size_t)(hz - 1) * R * R + r];
				sv += (float)(hw >> 24) / 255.0f * std::max(0.0f, 2.0f - sv);
			}
		}
	}
	if (br > 0) {
		std::vector<float> k(2 * br + 1);
		float ks = 0;
		for (int d = -br; d <= br; d++) {
			k[d + br] = std::exp(-0.5f * d * d / (sigma * sigma));
			ks += k[d + br];
		}
		for (float &v : k) {
			v /= ks;
		}
		std::vector<float> tmp((size_t)R * R);
		for (int q = 0; q < Z; q++) {
			float *s = &sc[(size_t)q * R * R];
			// по x (все строки), по z (только строки центра)
			for (int j = 0; j < R; j++) {
				for (int i = 0; i < R; i++) {
					float acc = 0;
					for (int d = -br; d <= br; d++) {
						const int ii = std::max(0, std::min(R - 1, i + d));
						acc += k[d + br] * s[(size_t)j * R + ii];
					}
					tmp[(size_t)j * R + i] = acc;
				}
			}
			for (int j = M; j < M + n; j++) {
				for (int i = M; i < M + n; i++) {
					float acc = 0;
					for (int d = -br; d <= br; d++) {
						const int jj = std::max(0, std::min(R - 1, j + d));
						acc += k[d + br] * tmp[(size_t)jj * R + i];
					}
					s[(size_t)j * R + i] = acc;
				}
			}
		}
	}
	// шумы: рваность по зонам, толщины по слоям
	std::vector<NoiseGrid> zn(Z), ln(L);
	for (int q = 0; q < Z; q++) {
		if (p.ragged > 0 && p.zones[q].enabled) {
			zn[q].build(0, 0, n, n, g0x, g0z, sp, p.ragged_scale, p.seed + 101 + q * 13);
		}
	}
	for (int l = 0; l < L; l++) {
		if (p.layers[l].noise_amp > 0) {
			ln[l].build(0, 0, n, n, g0x, g0z, sp, p.layers[l].noise_scale, p.seed + 501 + l * 17);
		}
	}
	std::vector<float> w(Z), lnoise(L);
	float acc[64];
	for (int j = 0; j < n; j++) {
		for (int i = 0; i < n; i++) {
			const size_t r = (size_t)(j + M) * R + (i + M);
			for (int q = 0; q < Z; q++) {
				w[q] = sc[(size_t)q * R * R + r];
				if (p.ragged > 0 && p.zones[q].enabled) {
					w[q] += p.ragged * zn[q].at(i, j);
				}
			}
			softmax(p, w.data(), Z);
			for (int f = 0; f < ZF_COUNT; f++) {
				if (lf[f] && f != ZF_ABOVE_WATER) {
					const float *a = nb[4][f];
					vals[f] = a ? a[(size_t)j * n + i] : NAN;
				}
			}
			if (lf[ZF_ABOVE_WATER]) {
				const float *h = nb[4][ZF_HEIGHT];
				if (aw_given) {
					vals[ZF_ABOVE_WATER] = nb[4][ZF_ABOVE_WATER][(size_t)j * n + i];
				} else {
					vals[ZF_ABOVE_WATER] = h ? h[(size_t)j * n + i] - p.water_level : NAN;
				}
			}
			for (int l = 0; l < L; l++) {
				lnoise[l] = p.layers[l].noise_amp > 0 ? ln[l].at(i, j) : 0.0f;
			}
			const uint32_t hc = hint_at(i, j);
			if (hc != 0x00008080u && !std::isnan(vals[6])) {
				vals[6] += 6.0f * hint_wet(hc);
			}
			float rock = hint_rock(hc);
			if (!act.empty()) {
				const size_t ka = (size_t)j * n + i;
				if (area_wet[ka] != 0 && !std::isnan(vals[6])) {
					vals[6] += 6.0f * area_wet[ka];
				}
				rock = std::max(-1.0f, std::min(1.0f, rock + area_rock[ka]));
			}
			std::memset(acc, 0, sizeof(acc));
			int z1 = 255, z2 = 255;
			for (int q = 0; q < Z; q++) {
				if (w[q] < 0.003f) {
					continue;
				}
				column(p, p.zones[q], w[q], vals, lnoise.data(), acc, nullptr, rock);
				if (z1 == 255 || w[q] > w[z1]) {
					z2 = z1;
					z1 = q;
				} else if (z2 == 255 || w[q] > w[z2]) {
					z2 = q;
				}
			}
			const size_t k = (size_t)j * n + i;
			control[k] = pack_word(acc, moisture(p, vals));
			const uint32_t w1 = z1 != 255 ? (uint32_t)std::lround(w[z1] * 255.0f) : 0u;
			info[k] = (uint32_t)z1 | ((uint32_t)z2 << 8) | (w1 << 16);
		}
	}
}

uint32_t zones_point(const float *vals_in, double x, double z, const ZoneParams &p, std::vector<float> &zone_w,
		std::vector<float> &layer_t, uint32_t hint) {
	const int Z = (int)p.zones.size(), L = (int)p.layers.size();
	float vals[ZF_COUNT];
	std::memcpy(vals, vals_in, sizeof(vals));
	if (std::isnan(vals[ZF_ABOVE_WATER]) && !std::isnan(vals[ZF_HEIGHT])) {
		vals[ZF_ABOVE_WATER] = vals[ZF_HEIGHT] - p.water_level;
	}
	zone_w.assign(Z, 0.0f);
	layer_t.assign(L, 0.0f);
	if (Z == 0) {
		return 63u | (63u << 6);
	}
	float awet = 0, arock = 0;
	for (const ZoneArea &ar : p.areas) {
		const float aw = ar.poly.size() >= 6 ? area_weight(ar, x, z) : 0.0f;
		if (ar.kind == 1) {
			awet += aw * ar.strength * ar.value;
		} else if (ar.kind == 2) {
			arock += aw * ar.strength * ar.value;
		}
	}
	if (!std::isnan(vals[6])) {
		vals[6] += 6.0f * (hint_wet(hint) + awet);
	}
	const uint32_t hz = (hint >> 16) & 255u;
	for (int q = 0; q < Z; q++) {
		zone_w[q] = p.zones[q].enabled ? zone_score(p.zones[q], vals) : -1e9f;
	}
	for (const ZoneArea &ar : p.areas) {
		if (ar.kind != 0 || ar.zone < 0 || ar.zone >= Z || ar.poly.size() < 6) {
			continue;
		}
		const float aw = area_weight(ar, x, z) * ar.strength;
		if (aw <= 0) {
			continue;
		}
		zone_w[ar.zone] += aw * std::max(0.0f, 2.0f - zone_w[ar.zone]);
		if (ar.exclusive) {
			for (int q = 0; q < Z; q++) {
				if (q != ar.zone) {
					zone_w[q] -= 12.0f * aw;
				}
			}
		}
	}
	for (int q = 0; q < Z; q++) {
		if (hz > 0 && (int)hz == q + 1) {
			zone_w[q] += (float)(hint >> 24) / 255.0f * std::max(0.0f, 2.0f - zone_w[q]);
		}
		if (p.ragged > 0 && p.zones[q].enabled) {
			zone_w[q] += p.ragged * wnoise(x, z, p.ragged_scale, p.seed + 101 + q * 13);
		}
	}
	softmax(p, zone_w.data(), Z);
	std::vector<float> lnoise(L);
	for (int l = 0; l < L; l++) {
		lnoise[l] = p.layers[l].noise_amp > 0 ? wnoise(x, z, p.layers[l].noise_scale, p.seed + 501 + l * 17) : 0.0f;
	}
	float acc[64] = {};
	for (int q = 0; q < Z; q++) {
		if (zone_w[q] > 0.003f) {
			column(p, p.zones[q], zone_w[q], vals, lnoise.data(), acc, layer_t.data(),
					std::max(-1.0f, std::min(1.0f, hint_rock(hint) + arock)));
		}
	}
	return pack_word(acc, moisture(p, vals));
}

} // namespace terra
