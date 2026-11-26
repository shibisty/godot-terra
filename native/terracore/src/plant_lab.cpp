#include <queue>
#include <unordered_map>
#include "plant_lab.h"

#include <algorithm>
#include <cmath>
#include <functional>

namespace terra {

namespace {

constexpr float PI_P = 3.14159265358979f;

struct V3 {
	float x = 0, y = 0, z = 0;
	V3() = default;
	V3(float a, float b, float c) : x(a), y(b), z(c) {}
	V3 operator+(const V3 &o) const { return { x + o.x, y + o.y, z + o.z }; }
	V3 operator-(const V3 &o) const { return { x - o.x, y - o.y, z - o.z }; }
	V3 operator*(float k) const { return { x * k, y * k, z * k }; }
	V3 &operator+=(const V3 &o) {
		x += o.x;
		y += o.y;
		z += o.z;
		return *this;
	}
};
inline float dot(const V3 &a, const V3 &b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
inline V3 cross(const V3 &a, const V3 &b) { return { a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x }; }
inline float len(const V3 &a) { return std::sqrt(dot(a, a)); }
inline V3 norm(const V3 &a) {
	const float l = len(a);
	return l > 1e-9f ? a * (1.0f / l) : V3(0, 1, 0);
}
// поворот v вокруг единичной оси k на угол a (Родриг)
inline V3 rot(const V3 &v, const V3 &k, float a) {
	const float c = std::cos(a), s = std::sin(a);
	return v * c + cross(k, v) * s + k * (dot(k, v) * (1.0f - c));
}
inline float clampf(float v, float a, float b) { return std::max(a, std::min(b, v)); }
inline float smooth01(float a, float b, float x) {
	const float t = clampf((x - a) / (b - a), 0.0f, 1.0f);
	return t * t * (3.0f - 2.0f * t);
}

struct Rng {
	uint64_t s;
	explicit Rng(uint64_t seed) : s(seed * 0x9E3779B97F4A7C15ull + 0x632BE59BD9B4E019ull) {}
	uint32_t next() {
		s += 0x9E3779B97F4A7C15ull;
		uint64_t z = s;
		z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ull;
		z = (z ^ (z >> 27)) * 0x94D049BB133111EBull;
		return (uint32_t)((z ^ (z >> 31)) >> 8);
	}
	float uni() { return (next() & 0xFFFFFF) * (1.0f / 16777216.0f); }
	float range(float a, float b) { return a + (b - a) * uni(); }
	float sym(float a) { return range(-a, a); }
};

// F4: зерно побега из зерна родителя и номера (ключ побега для правок скелета — тот же на всех LOD)
inline uint32_t hseed(uint32_t a, uint32_t b) {
	uint64_t z = ((uint64_t)a << 32) ^ ((uint64_t)b * 0x9E3779B1ull) ^ 0x85EBCA77C2B2AE63ull;
	z = (z ^ (z >> 33)) * 0xff51afd7ed558ccdull;
	z = (z ^ (z >> 33)) * 0xc4ceb9fe1a85ec53ull;
	const uint32_t r = (uint32_t)(z ^ (z >> 33));
	return r == 0 ? 1u : r;
}

inline float hash3(int x, int y, int z, uint32_t sd) {
	uint32_t h = sd ^ ((uint32_t)x * 0x8da6b343u) ^ ((uint32_t)y * 0xd8163841u) ^ ((uint32_t)z * 0xcb1ab31fu);
	h ^= h >> 13;
	h *= 0x5bd1e995u;
	h ^= h >> 15;
	return (h & 0xFFFFFF) * (1.0f / 16777216.0f);
}

// гладкий шум значений 3D (0..1)
inline float vnoise3(float x, float y, float z, uint32_t sd) {
	const int ix = (int)std::floor(x), iy = (int)std::floor(y), iz = (int)std::floor(z);
	float fx = x - ix, fy = y - iy, fz = z - iz;
	fx = fx * fx * (3 - 2 * fx);
	fy = fy * fy * (3 - 2 * fy);
	fz = fz * fz * (3 - 2 * fz);
	float v[2][2][2];
	for (int c = 0; c < 2; c++)
		for (int b = 0; b < 2; b++)
			for (int a = 0; a < 2; a++) v[c][b][a] = hash3(ix + a, iy + b, iz + c, sd);
	auto l = [](float a, float b, float t) { return a + (b - a) * t; };
	return l(l(l(v[0][0][0], v[0][0][1], fx), l(v[0][1][0], v[0][1][1], fx), fy),
			l(l(v[1][0][0], v[1][0][1], fx), l(v[1][1][0], v[1][1][1], fx), fy), fz);
}

// огибающая кроны: c — 0 низ кроны, 1 верх
float envelope(int shape, float c) {
	c = clampf(c, 0.0f, 1.0f);
	switch (shape) {
		case 0: return 0.15f + 0.85f * (1.0f - c);                          // конус (ель, молодая сосна)
		case 1: return 0.25f + 0.75f * std::sin(PI_P * c);                  // шар (береза, ива)
		case 2: return 0.25f + 0.75f * std::sin(0.5f * PI_P * (1.0f - c) + 0.35f); // полушар
		case 3: return 1.0f;                                                // цилиндр
		case 4: return 0.5f + 0.5f * (1.0f - c);                            // конус-цилиндр
		case 5: return c < 0.7f ? 0.3f + 0.7f * c / 0.7f : 0.3f + 0.7f * (1.0f - c) / 0.3f; // пламя
		case 6: return 0.25f + 0.75f * c;                                   // обратный конус
		case 7: {                                                           // зонтик (старая сосна)
			const float k = std::sin(PI_P * clampf(c * 0.85f + 0.15f, 0.0f, 1.0f));
			return 0.2f + 0.8f * k * (0.6f + 0.4f * c);
		}
	}
	return 1.0f;
}

struct Gen {
	const PlantParams &p;
	PlantMesh &bark;
	PlantMesh &leaves;
	PlantStats &st;
	Rng rng;
	float H = 1, R0 = 0.01f, cb = 0.3f, age = 0.5f, vit = 1.0f;
	int levels = 3;
	float leaf_k = 1.0f;      // доля листвы (жизненность)
	float dead_p = 0.0f;      // вероятность сухой ветви
	float twig_keep = 1.0f;   // доля побегов последнего уровня
	float broken_p = 0.0f;    // вероятность обломанного конца
	float split_t = 0.0f;     // развилка ствола (доля его длины), 0 — нет
	float leader_len = 0.0f;  // длина вершин после развилки
	std::vector<V3> leaf_pos; // для затенения кроны
	std::vector<size_t> leaf_v0;
	std::vector<uint8_t> leaf_nv;
	std::vector<size_t> tuft_leaf;   // хвоя вблизи: номер карточки кисти (затенение в кроне)
	uint32_t rank_flip = 0;   // вершин у листа (4 — карточка, 6 — сложенный по жилке)

	PlantMesh *flowers = nullptr;
	PlantMesh *fruits = nullptr;
	float bloom_k = 0.0f;     // доля цветов / плодов (возраст, жизненность)

	Rng orng;                 // своё зерно цветов и плодов: дерево то же, есть они или нет
	Rng xrng;                 // своё зерно дупел, корней, грибов
	float kill = 0.0f;        // сила вида смерти (сгоревшее, трухлявое): 0 — живое … 1 — мёртвое
	float char_h = 0.0f;      // сгоревшее: высота нагара, доля высоты
	float fungi_k = 0.0f;     // трутовики на стволе и толстых ветвях
	int mut = 0;              // мутация (PlantParams.mutation_force)
	float wig_mul = 1.0f, freq_mul = 1.0f, up_bias = 0.08f, broom_t = -1.0f;
	int fork_k = 0;           // стволов после развилки (0 — 2–3 случайно)
	bool stem_spread = false; // многоствольное от земли
	std::vector<char> engulf_hit;
	// сетка отрезков толстых побегов: чужие ветви отталкивают растущий побег, листья внутри ветки не ставятся
	struct Seg { V3 a, b; float ra, rb; int stem; };
	std::vector<Seg> segs;
	std::unordered_map<int64_t, std::vector<int>> grid;
	int stem_counter = 0;
	// F4: правки скелета по ключу побега; оси главных корней (слияние в жгуты)
	std::unordered_map<uint32_t, std::vector<const PlantParams::StemEdit *>> edit_map;
	std::vector<std::vector<V3>> root_P, root_D;
	std::vector<std::vector<float>> root_R;
	uint32_t trunk_key = 0;
	static constexpr float GCELL = 0.7f;
	static int64_t gkey(int x, int y, int z) { return ((int64_t)(x + 100000) << 40) ^ ((int64_t)(y + 100000) << 20) ^ (int64_t)(z + 100000); }
	void add_stem_segs(int id, const std::vector<V3> &P, const std::vector<float> &R) {
		for (size_t i = 0; i + 1 < P.size(); i++) {
			const float rr = std::max(R[i], R[i + 1]);
			if (rr < 0.012f) continue;
			const int si = (int)segs.size();
			segs.push_back({ P[i], P[i + 1], R[i], R[i + 1], id });
			const V3 lo(std::min(P[i].x, P[i + 1].x) - rr, std::min(P[i].y, P[i + 1].y) - rr, std::min(P[i].z, P[i + 1].z) - rr);
			const V3 hi(std::max(P[i].x, P[i + 1].x) + rr, std::max(P[i].y, P[i + 1].y) + rr, std::max(P[i].z, P[i + 1].z) + rr);
			for (int z = (int)std::floor(lo.z / GCELL); z <= (int)std::floor(hi.z / GCELL); z++)
				for (int y = (int)std::floor(lo.y / GCELL); y <= (int)std::floor(hi.y / GCELL); y++)
					for (int x = (int)std::floor(lo.x / GCELL); x <= (int)std::floor(hi.x / GCELL); x++) grid[gkey(x, y, z)].push_back(si);
		}
	}
	// ближайший чужой отрезок к q (в пределах reach): расстояние до поверхности, направление наружу
	bool nearest_seg(const V3 &q, float reach, int self, int skip1, int skip2, float &gap, V3 &out_n, float &seg_r) const {
		bool found = false;
		gap = 1e9f;
		const int cx = (int)std::floor(q.x / GCELL), cy = (int)std::floor(q.y / GCELL), cz = (int)std::floor(q.z / GCELL);
		for (int z = cz - 1; z <= cz + 1; z++)
			for (int y = cy - 1; y <= cy + 1; y++)
				for (int x = cx - 1; x <= cx + 1; x++) {
					auto it = grid.find(gkey(x, y, z));
					if (it == grid.end()) continue;
					for (int si : it->second) {
						const Seg &g = segs[si];
						if (g.stem == self || g.stem == skip1 || g.stem == skip2) continue;
						const V3 e = g.b - g.a;
						const float t = clampf(dot(q - g.a, e) / std::max(1e-8f, dot(e, e)), 0.0f, 1.0f);
						const V3 cp = g.a + e * t;
						const float r = g.ra + (g.rb - g.ra) * t;
						const float dd = len(q - cp);
						if (dd - r < gap && dd - r < reach) {
							gap = dd - r;
							out_n = dd > 1e-5f ? (q - cp) * (1.0f / dd) : V3(0, 1, 0);
							seg_r = r;
							found = true;
						}
					}
				}
		return found;
	}
	// точка органа (лист, цветок, плод) внутри толстой ветки (не своей)
	bool inside_branch(int self, const V3 &q, float margin) const {
		if (segs.empty()) return false;
		float gap, r;
		V3 n;
		return nearest_seg(q, margin, self, -2, -2, gap, n, r) && gap < margin;
	}
	const std::vector<float> *ring_soil = nullptr;   // корень: землистость по кольцам (CUSTOM0.x)
	const std::vector<float> *ring_free = nullptr;   // корень: длина свободно висящей части, м (UV2.x — ветер)
	// VP1: ступени трубок коры по толщине побега (PlantParams::bark_r): толще tess_r[0] — ступень 0, толще tess_r[1] —
	// 1, толще tess_r[2] — 2, тоньше — без трубки. Счёт цены трубок по ступеням — для подбора под бюджет.
	float tess_r[3] = { 0.0f, 0.0f, 0.0f };
	struct StemCost {
		float r0 = 0;
		bool keep = false;    // ствол, корни — всегда строятся (ступень 0)
		float c[3] = { 0, 0, 0 };
		float area = 0.0f;    // сбоку: 2·r·длина, м²
	};
	std::vector<StemCost> *cost_log = nullptr;
	int tier_of(float r0, bool keep) const {
		if (keep) return 0;
		return r0 >= tess_r[0] ? 0 : (r0 >= tess_r[1] ? 1 : 2);
	}
	// сегментов вдоль побега на ступени: реже на 1, 2
	static float tier_seg(int tier) { return tier == 0 ? 1.0f : (tier == 1 ? 1.5f : 2.2f); }
	// конус на конце — только у толстых концов (тонкий открытый конец не виден)
	float tip_r(int tier) const {
		static const float T[3][3] = { { 0.003f, 0.006f, 0.01f }, { 0.008f, 0.012f, 0.02f }, { 0.02f, 0.03f, 0.05f } };
		return T[std::min(2, std::max(0, p.lod))][tier];
	}

	Gen(const PlantParams &pp, PlantMesh &b, PlantMesh &l, PlantStats &s) :
			p(pp), bark(b), leaves(l), st(s), rng(pp.seed), orng(pp.seed * 2654435761u + 977u),
			xrng(pp.seed * 2246822519u + 3266489917u) {
		for (const auto &e : pp.edits) edit_map[e.key].push_back(&e);
	}

	// F4: поле стока для изгибов — спуск по гладкому шуму (общий для всего дерева: соседние ветви гнутся
	// согласованно) + к свету (наружу от оси и вверх): направление, куда побег «стекает»
	V3 flow_dir(const V3 &q) const {
		const float sc = std::max(0.3f, p.flow_scale * H);
		const uint32_t sd = (uint32_t)p.seed * 747796405u + 2891336453u;
		auto phi = [&](float x, float y, float z) {
			return vnoise3(x / sc, y / sc, z / sc, sd) + 0.5f * vnoise3(x / (sc * 0.5f), y / (sc * 0.5f), z / (sc * 0.5f), sd ^ 0x9e37u);
		};
		const float e = sc * 0.15f;
		const V3 g((phi(q.x + e, q.y, q.z) - phi(q.x - e, q.y, q.z)), (phi(q.x, q.y + e, q.z) - phi(q.x, q.y - e, q.z)),
				(phi(q.x, q.y, q.z + e) - phi(q.x, q.y, q.z - e)));
		V3 f = len(g) > 1e-6f ? norm(g * -1.0f) : V3(0, 0, 0);
		const V3 out(q.x, 0, q.z);
		if (len(out) > 1e-3f) f = f + norm(out) * 0.5f;
		return norm(f + V3(0, 0.3f, 0));
	}

	// F4: правки скелета побега (ключ key): точки изгиба — через равные доли длины (K отрезков, с основанием и
	// концом); сдвиг точки — в рамке основания (ось dir0); между точками сдвиг — по прямой (колено) или сплайном
	// Катмулла — Рома (плавно), смесь — bend_sharp; убранная точка — на прямую между соседями. Основание не двигается.
	// sk — скелет (точки после правок).
	void deform(uint32_t key, const V3 &dir0, int K, std::vector<V3> &P, std::vector<V3> &D, PlantStats::SkelStem *sk) {
		const size_t n = P.size();
		if (n < 2 || K < 1) return;
		auto sample = [&](float t) {
			const float f = clampf(t, 0.0f, 1.0f) * (n - 1);
			const size_t i = std::min(n - 2, (size_t)f);
			const float u = f - i;
			return P[i] * (1 - u) + P[i + 1] * u;
		};
		const V3 z = norm(dir0);
		V3 x = cross(V3(0, 1, 0), z);
		x = len(x) < 1e-3f ? V3(1, 0, 0) : norm(x);
		const V3 y = cross(z, x);
		struct C { float t; V3 o, d; int flag; bool del; };
		std::vector<C> c;
		for (int k = 0; k <= K; k++) {
			const float t = (float)k / K;
			c.push_back({ t, sample(t), V3(0, 0, 0), 0, false });
		}
		bool any = false;
		auto it = edit_map.find(key);
		if (it != edit_map.end()) {
			for (const auto *e : it->second) {
				const V3 dw = x * e->d[0] + y * e->d[1] + z * e->d[2];
				if (e->kind == 1) {
					const float t = clampf(e->t, 0.002f, 1.0f);
					c.push_back({ t, sample(t), dw, 2, false });
					any = true;
					continue;
				}
				int best = -1;
				float bd = 1e9f;
				for (size_t q = 1; q < c.size(); q++) {
					if (c[q].flag == 2) continue;
					const float dd = std::fabs(c[q].t - e->t);
					if (dd < bd) { bd = dd; best = (int)q; }
				}
				if (best < 1 || bd > 0.5f / K) continue;
				if (e->kind == 0) {
					c[best].d = dw;
					c[best].flag = 1;
				} else if (best < (int)c.size() && c[best].t < 0.999f) {
					c[best].del = true;   // конец не убирается
				}
				any = true;
			}
			std::sort(c.begin(), c.end(), [](const C &a, const C &b) { return a.t < b.t; });
		}
		if (any) {
			for (size_t q = 0; q < c.size(); q++) {
				if (!c[q].del) continue;
				int a = (int)q - 1, b = (int)q + 1;
				while (a > 0 && c[a].del) a--;
				while (b < (int)c.size() - 1 && c[b].del) b++;
				const V3 fa = c[a].o + c[a].d, fb = c[b].o + c[b].d;
				const float u = (c[q].t - c[a].t) / std::max(1e-4f, c[b].t - c[a].t);
				c[q].d = fa + (fb - fa) * u - c[q].o;
			}
			// 24.11 (0.56): правки пользователя — всегда гладко. Было: смесь прямой (bend_sharp вида, у части видов
			// 0,7–0,85) и Катмулла — Рома с равным шагом по точкам — у вставленных точек (шаг неравный) скачок
			// касательной; ствол ломался коленом (снимок 24.11: «деревья не могут давать такой угол»). Теперь — кубический
			// сплайн Эрмита по долям длины t (неравномерный Катмулл — Ром: касательная в точке — разность соседей,
			// делённая на их расстояние по t; на концах — односторонняя), C1 по длине побега: изломов нет.
			// Catmull, Rom 1974; базис Эрмита h00..h11 — стандартный.
			const size_t m = c.size();
			std::vector<C> cc;
			cc.reserve(m);
			for (const C &q : c) {
				if (cc.empty() || q.t - cc.back().t > 1e-4f) cc.push_back(q);
				else cc.back() = q;      // совпали по t — последняя правка
			}
			const size_t mc = cc.size();
			std::vector<V3> tg(mc, V3(0, 0, 0));
			for (size_t k = 0; k < mc; k++) {
				const size_t a = k > 0 ? k - 1 : k, b = k + 1 < mc ? k + 1 : k;
				const float dt = cc[b].t - cc[a].t;
				if (dt > 1e-5f) tg[k] = (cc[b].d - cc[a].d) * (1.0f / dt);
			}
			size_t j = 0;
			for (size_t i = 0; i < n; i++) {
				const float t = (float)i / (n - 1);
				while (j + 2 < mc && cc[j + 1].t < t) j++;
				const size_t j1 = std::min(mc - 1, j + 1);
				const float dt = std::max(1e-4f, cc[j1].t - cc[j].t);
				const float u = clampf((t - cc[j].t) / dt, 0.0f, 1.0f);
				const float u2 = u * u, u3 = u2 * u;
				const float h00 = 2 * u3 - 3 * u2 + 1, h10 = u3 - 2 * u2 + u, h01 = -2 * u3 + 3 * u2, h11 = u3 - u2;
				const V3 off = cc[j].d * h00 + tg[j] * (h10 * dt) + cc[j1].d * h01 + tg[j1] * (h11 * dt);
				P[i] = P[i] + (j1 == j ? cc[j].d : off);
			}
			for (size_t i = 0; i < n; i++) {
				const V3 dd = P[std::min(n - 1, i + 1)] - P[i > 0 ? i - 1 : 0];
				if (len(dd) > 1e-6f) D[i] = norm(dd);
			}
		}
		if (sk) {
			const V3 fr[3] = { x, y, z };
			for (int a = 0; a < 3; a++) {
				sk->frame[a * 3] = fr[a].x;
				sk->frame[a * 3 + 1] = fr[a].y;
				sk->frame[a * 3 + 2] = fr[a].z;
			}
			for (const C &q : c) {
				if (q.del) continue;
				const V3 f = q.o + q.d;
				sk->ctrl.insert(sk->ctrl.end(), { q.t, f.x, f.y, f.z, (float)q.flag });
			}
		}
	}

	float ground_at(float x, float z) const {
		const int n = p.ground_n;
		if (n < 2 || p.ground_size <= 0.0f || p.ground.size() < (size_t)n * n) return 0.0f;
		const float fx = clampf((x / p.ground_size + 0.5f) * (n - 1), 0.0f, n - 1.001f);
		const float fz = clampf((z / p.ground_size + 0.5f) * (n - 1), 0.0f, n - 1.001f);
		const int ix = (int)fx, iz = (int)fz;
		const float tx = fx - ix, tz = fz - iz;
		const float *g = p.ground.data();
		const float a = g[iz * n + ix] * (1 - tx) + g[iz * n + ix + 1] * tx;
		const float b = g[(iz + 1) * n + ix] * (1 - tx) + g[(iz + 1) * n + ix + 1] * tx;
		return a * (1 - tz) + b * tz;
	}

	V3 vpos(const PlantMesh &m, int32_t i) const { return V3(m.pos[i * 3], m.pos[i * 3 + 1], m.pos[i * 3 + 2]); }

	// ---------------- препятствия ----------------
	static V3 oax(const PlantParams::Obstacle &o, int k) { return V3(o.ax[k][0], o.ax[k][1], o.ax[k][2]); }
	float obb_sd(const PlantParams::Obstacle &o, const V3 &q) const {
		const V3 d = q - V3(o.c[0], o.c[1], o.c[2]);
		float out = 0.0f, in = -1e9f;
		for (int k = 0; k < 3; k++) {
			const float e = std::fabs(dot(d, oax(o, k))) - o.he[k];
			out += std::max(e, 0.0f) * std::max(e, 0.0f);
			in = std::max(in, e);
		}
		return std::sqrt(out) + std::min(in, 0.0f);
	}
	V3 obb_n(const PlantParams::Obstacle &o, const V3 &q) const {
		const float e = 0.01f;
		V3 g(obb_sd(o, q + V3(e, 0, 0)) - obb_sd(o, q - V3(e, 0, 0)), obb_sd(o, q + V3(0, e, 0)) - obb_sd(o, q - V3(0, e, 0)),
				obb_sd(o, q + V3(0, 0, e)) - obb_sd(o, q - V3(0, 0, e)));
		return len(g) > 1e-6f ? norm(g) : V3(0, 1, 0);
	}
	static bool engulfs(const PlantParams::Obstacle &o) {
		return o.mode == 2 || (o.mode == 0 && std::min(o.he[0], std::min(o.he[1], o.he[2])) < 0.03f);
	}
	// в лоб в препятствие: к ближнему краю по осям, не параллельным нормали; не туда, где другое препятствие (угол)
	V3 exit_dir(const PlantParams::Obstacle &o, const V3 &q, const V3 &n) const {
		const V3 d = q - V3(o.c[0], o.c[1], o.c[2]);
		struct C { float rem; V3 dir; };
		std::vector<C> cs;
		for (int k = 0; k < 3; k++) {
			const V3 a = oax(o, k);
			if (std::fabs(dot(a, n)) > 0.5f) continue;
			const float qk = dot(d, a);
			for (int sg = -1; sg <= 1; sg += 2) cs.push_back({ o.he[k] - qk * sg, a * (float)sg });
		}
		std::sort(cs.begin(), cs.end(), [](const C &x, const C &y) { return x.rem < y.rem; });
		for (const C &c : cs) {
			const V3 probe = q + n * 0.05f + c.dir * 0.35f;
			bool blocked = false;
			for (const auto &o2 : p.obstacles)
				if (&o2 != &o && !engulfs(o2) && obb_sd(o2, probe) < 0.05f) blocked = true;
			if (!blocked) return c.dir;
		}
		return cs.empty() ? V3(1, 0, 0) : cs[0].dir;
	}
	V3 slide(const V3 &d, const PlantParams::Obstacle &o, const V3 &q) const {
		const V3 n = obb_n(o, q);
		const float dn = dot(d, n);
		if (dn >= 0.0f) return d;
		V3 t = d - n * dn;
		if (len(t) < 0.2f) t = exit_dir(o, q, n);
		return norm(t);
	}
	const PlantParams::Obstacle *hit_at(const V3 &q, float r) const {
		for (const auto &o : p.obstacles)
			if (!engulfs(o) && obb_sd(o, q) < r + 0.03f) return &o;
		return nullptr;
	}
	// побег / корень упирается в крупное препятствие — скользит вдоль него (под аркой — по потолку), остаток шага —
	// вдоль; точку — наружу. from — начало шага (шаг длиннее толщины препятствия проверяется по пути)
	bool deflect(V3 &xn, V3 &d, float r, const V3 *from = nullptr) {
		bool hit = false;
		if (from) {
			// путь шага: до первого касания, остаток — вдоль препятствия (и снова проверить путь, до 4 раз)
			V3 a = *from;
			float L = len(xn - a);
			for (int it = 0; it < 4 && L > 1e-4f; it++) {
				const int k = std::max(1, (int)std::ceil(L / 0.06f));
				V3 last = a;
				bool found = false;
				for (int q = 1; q <= k; q++) {
					const V3 pt = a + (xn - a) * ((float)q / k);
					const PlantParams::Obstacle *o = hit_at(pt, r);
					if (o) {
						hit = found = true;
						d = slide(d, *o, pt);
						L = L * (1.0f - (float)(q - 1) / k);
						a = last;
						xn = a + d * L;
						break;
					}
					last = pt;
				}
				if (!found) break;
			}
		}
		for (const auto &o : p.obstacles) {
			if (engulfs(o)) continue;
			const float sd = obb_sd(o, xn);
			if (sd >= r + 0.03f) continue;
			hit = true;
			const V3 n = obb_n(o, xn);
			d = slide(d, o, xn);
			xn = xn + n * (r + 0.03f - sd);
		}
		return hit;
	}

	// треугольник лицом в сторону n (Godot: лицевая — по часовой, произведение рёбер — против нормали)
	void tri(PlantMesh &m, int32_t a, int32_t b, int32_t c, const V3 &n) {
		if (dot(cross(vpos(m, b) - vpos(m, a), vpos(m, c) - vpos(m, a)), n) > 0.0f) std::swap(b, c);
		m.idx.insert(m.idx.end(), { a, b, c });
	}

	V3 cur_tan{ 1, 0, 0 };    // касательная следующих вершин (кора — вокруг оси, у стыка — ось ветви; лист — поперёк)
	float cur_c2[4] = { 0, 0, 0, 0 };   // развёртка коры следующих вершин (PlantMesh::c2), 0 — нет
	float cur_c3[4] = { 0, 0, 0, 0 };

	void push(PlantMesh &m, const V3 &pos, const V3 &n, float u, float v, float u2, float v2, const float col[4],
			const V3 &c0, float c0w, const V3 &c1, float c1w) {
		m.pos.insert(m.pos.end(), { pos.x, pos.y, pos.z });
		m.nrm.insert(m.nrm.end(), { n.x, n.y, n.z });
		m.tan.insert(m.tan.end(), { cur_tan.x, cur_tan.y, cur_tan.z, 1.0f });
		m.uv.insert(m.uv.end(), { u, v });
		m.uv2.insert(m.uv2.end(), { u2, v2 });
		m.col.insert(m.col.end(), { col[0], col[1], col[2], col[3] });
		m.c0.insert(m.c0.end(), { c0.x, c0.y, c0.z, c0w });
		m.c1.insert(m.c1.end(), { c1.x, c1.y, c1.z, c1w });
		if (&m == &bark) {
			m.c2.insert(m.c2.end(), { cur_c2[0], cur_c2[1], cur_c2[2], cur_c2[3] });
			m.c3.insert(m.c3.end(), { cur_c3[0], cur_c3[1], cur_c3[2], cur_c3[3] });
		}
	}

	struct Stem {
		int level = 0;
		V3 base, dir;
		float length = 1, r0 = 0.01f;
		float birth = 0;
		V3 main_pivot;            // основание главной ветви (уровень 1), у ствола — корень
		float main_len = 0;
		float phase = 0;
		bool dead = false;
		bool stub = false;        // сучок (очищенный ствол)
		int leader = 0;           // ствол после развилки (1, 2, 3)
		float taper_k = 1.0f;     // доля общего сужения (ствол до развилки сужается не до точки)
		float parent_len = 0;
		// дупло: место (доля длины, угол в рамке побега), полуразмеры (доля длины, рад), глубина 0..1 (0 — нет)
		float hol_t = 0, hol_a = 0, hol_hh = 0, hol_ha = 0, hol_d = 0;
		bool hol_top = false;     // обломанная вершина полая (трухлявое)
		bool root = false;        // корень: жёсткий, без ветра ветвей
		bool broom = false;       // мутация «ведьмина метла»: густой пучок мелких побегов
		// кап (мутация): наплыв на стволе — как дупло, но наружу
		float bur_t = 0, bur_a = 0, bur_hh = 0, bur_ha = 0, bur_k = 0;
		int id = 0, parent = -1, gparent = -1;
		uint32_t seed = 1, pkey = 0;   // F4: зерно (оно же ключ побега) и ключ родителя
		float t_par = 0;              // доля длины родителя у основания
		// стык с родителем: точка и ось родителя у основания, его радиус (0 — нет: ствол, корни)
		V3 par_pos, par_dir{ 0, 1, 0 };
		float par_r = 0;
	};

	float seg_len(int level, float length, int tier = 0) const {
		float s = p.seg_len > 0 ? p.seg_len : 0.0f;
		if (s <= 0) {
			const float k = level == 0 ? 18.0f : (level == 1 ? 8.0f : (level == 2 ? 4.0f : 2.0f));
			s = length / k;
		}
		s *= (p.lod == 0 ? 1.0f : (p.lod == 1 ? 1.8f : 3.0f)) * tier_seg(tier);
		return std::max(0.02f, s);
	}

	// VP1: ствол всегда строится ступенью 0; стебли с узлами (бамбук) — по бюджету (узлы — только на ступени 0)
	bool keep_stem(const Stem &s) const { return s.level == 0 && !s.root && !(p.node_step > 0.0f && p.node_levels > 0); }
	// VP1: толщина побега для бюджета коры: корни — в земле и у земли, видны меньше ветви той же толщины
	static float eff_r(const Stem &s) { return s.root ? s.r0 * 0.3f : s.r0; }
	// побег без трубки (тоньше порога бюджета): листва, цветы, плоды и дочерние — на месте
	bool ghost(const Stem &s) const { return s.level >= 1 && eff_r(s) < tess_r[2]; }

	// сегментов вдоль побега (без узлов стебля): на ступенях 1, 2 — реже, меньше наименьшее
	int seg_count(const Stem &s, int tier) const {
		const int mn = s.level == 0 ? 3 : (s.level == 1 ? (tier == 0 ? 3 : 2) : (s.level == 2 ? 3 - tier : (tier == 0 ? 2 : 1)));
		return std::max(mn, (int)std::ceil(s.length / seg_len(s.level, s.length, tier)));
	}

	// 26.11 (0.58): сегментов оси побега на LOD 0, ступени 0 — шаг, с которым ось растится на ЛЮБОМ LOD и ступени
	// (centerline): дальние LOD и тонкие побеги только прореживают готовую ось. Раньше ось растилась заново с шагом
	// × 1.8 (LOD 1) / × 3 (LOD 2): изгибы и волна ствола интегрировались иначе, ствол и крепления ветвей расходились
	// с LOD 0 (снимок lodcmp 26.11: S-образный ствол на LOD 1 почти прямой) — растение при смене LOD меняло форму.
	int seg_count_ref(const Stem &s) const {
		float sl = p.seg_len > 0 ? p.seg_len : 0.0f;
		if (sl <= 0) sl = s.length / (s.level == 0 ? 18.0f : (s.level == 1 ? 8.0f : (s.level == 2 ? 4.0f : 2.0f)));
		sl = std::max(0.02f, sl);
		const int mn = s.level >= 3 ? 2 : 3;
		return std::max(mn, (int)std::ceil(s.length / sl));
	}

	int radial(int level, float r0, int tier = 0) const {
		int m = (int)std::lround(5.0f + r0 * 90.0f);
		if (level >= 2) m = r0 < 0.012f ? 3 : 4;   // тонкое — трёхгранное (издали не отличить)
		if (level >= 3) m = 3;
		const int mx = p.lod == 0 ? p.radial_max : (p.lod == 1 ? std::min(p.radial_max, 6) : 4);
		m = std::max(3, std::min(mx, m));
		if (tier == 1) m = std::max(3, (int)std::lround(m * 0.75f));
		else if (tier == 2) m = std::max(3, (int)std::lround(m * 0.55f));
		return m;
	}

	// ось побега: точки, направления, радиусы
	void centerline(const Stem &s, std::vector<V3> &P, std::vector<V3> &D, std::vector<float> &R) {
		const PlantLevel &L = p.lv[std::min(3, std::max(1, s.level))];
		const int tier = tier_of(s.r0, keep_stem(s));
		int n = seg_count(s, tier);
		// 24.11 (0.56): побег с правками скелета — колец не меньше 6 на отрезок между точками изгиба (у ствола 8
		// отрезков): правка гладкая, но считается в кольцах трубки; у молодого дерева их 3–6 на весь ствол — гладкая
		// кривая превращалась в ломаную (снимок 24.11). 6 — наш выбор; форма от числа колец не зависит (изгибы — по
		// долям длины, см. KE ниже).
		if (!edit_map.empty() && edit_map.count(s.seed)) {
			const int K = s.level == 0 ? 8 : (s.stub ? 2 : (s.level == 1 ? 8 : (s.level == 2 ? 4 : 2)));
			n = std::max(n, std::min(200, 6 * K));
		}
		// узлы стебля (бамбук, тростник): вблизи — чаще кольца, чтобы утолщение узла было видно
		const bool nodes = p.node_step > 0.0f && s.level < p.node_levels && !s.root && p.lod == 0 && tier < 2;
		if (nodes) n = std::max(n, std::min(900, (int)std::ceil(s.length / (p.node_step / (tier == 0 ? 12.0f : 4.0f)))));
		// 0.58: ось — с шагом LOD 0 (seg_count_ref), колец на выходе — n_out (прореживание в конце)
		const int n_out = n;
		n = std::max(n, seg_count_ref(s));
		V3 d = norm(s.dir);
		V3 x = s.base;
		const float curve = s.level == 0 ? 0.0f : (L.curve + rng.sym(L.curve_var)) * PI_P / 180.0f;
		// плакучесть — от веса листвы: сухой / голый побег почти не свисает (иначе висят «нити»)
		const float droop = s.level == 0 ? 0.0f : L.droop * (s.dead || p.leaf_type == 0 ? 0.2f : 0.3f + 0.7f * leaf_k);
		const float wig = s.level == 0 ? p.wiggle * wig_mul * H * (1.0f + p.old_irregular * smooth01(0.6f, 1.0f, age)) : 0.0f;
		const float wf = p.wiggle_freq * freq_mul;
		float seek = 0.0f;
		const float wph = rng.uni() * 6.28f, wph2 = rng.uni() * 6.28f;
		V3 side = norm(cross(d, std::fabs(d.y) > 0.95f ? V3(1, 0, 0) : V3(0, 1, 0)));
		const float rand_bend = (s.level == 0 ? 0.02f : 0.12f) * (1.0f + p.old_irregular * smooth01(0.6f, 1.0f, age));
		// извилистость: изломы с откатом к общему направлению (коленчатые ветви дуба, яблони)
		const float tort = s.level == 0 || s.stub ? 0.0f : L.tortuosity * (0.6f + 0.4f * smooth01(0.3f, 0.9f, age));
		const V3 d0 = d;
		const bool avoid = s.level >= 1 && !s.root && !segs.empty();
		float travelled = 0.0f;
		// F4: случайные изгибы, изломы и изгиб по полю стока — в точках изгиба через равные доли длины (их число —
		// от уровня, не от LOD: тот же побег вблизи и вдали); резкость — окно, по которому поворот размазан
		const int KE = s.stub ? 2 : (s.level == 0 ? 18 : (s.level == 1 ? 8 : (s.level == 2 ? 4 : 2)));
		const float ev = s.length / KE;
		struct Ev { V3 r1; float a1; V3 r2; float a2; };
		std::vector<Ev> evs(KE);
		for (int k = 1; k < KE; k++) {
			evs[k].r1 = norm(V3(rng.sym(1), rng.sym(1), rng.sym(1)) + V3(1e-4f, 0, 0));
			evs[k].a1 = rng.sym(1.0f);
			evs[k].r2 = V3(rng.sym(1), rng.sym(1), rng.sym(1));
			evs[k].a2 = rng.range(0.25f, 0.75f);
		}
		const float flow_k = s.level == 0 || s.stub ? 0.0f : L.flow;
		const float win = ev * (1.0f - clampf(p.bend_sharp, 0.0f, 1.0f)) * 0.95f;
		const float ref_step = s.length / (s.level == 0 ? 18.0f : (s.level == 1 ? 8.0f : (s.level == 2 ? 4.0f : 2.0f)));
		for (int i = 0; i <= n; i++) {
			const float t = (float)i / n;
			P.push_back(x);
			D.push_back(d);
			float r = s.r0 * (1.0f - p.taper * t * s.taper_k * (s.level == 0 ? 1.0f : 0.92f));
			// воротник у основания ветви: толще у родителя, плавно (стык без ступеньки)
			// (не толще 0.75 радиуса родителя: иначе основание вылезает из родителя по бокам плоским срезом)
			if (s.par_r > 0.0f)
				r = std::min(r * (1.0f + 0.7f * std::exp(-travelled / std::max(0.02f, s.par_r * 0.8f))), std::max(r, s.par_r * 0.75f));
			if (s.level == 0) r *= 1.0f + p.flare * std::pow(std::max(0.0f, 1.0f - t * H / std::max(0.3f, 0.08f * H)), 2.0f);
			if (s.stub) r = s.r0 * (1.0f - 0.7f * t);
			if (nodes) {
				const float ph = travelled / p.node_step;
				const float dn = std::fabs(ph - std::round(ph)) * p.node_step;
				const float wn = p.node_step * 0.07f + 0.004f;
				if (std::round(ph) >= 1.0f) r *= 1.0f + p.node_bulge * std::exp(-(dn * dn) / (wn * wn));
			}
			// не тоньше, чем видно на своём LOD (тоньше — «пунктир» вместо ветки)
			R.push_back(std::max(r, s.level == 0 ? 0.004f : (p.lod == 0 ? 0.0022f : (p.lod == 1 ? 0.004f : 0.007f))));
			if (i == n) break;
			const float step = s.length / n;
			// изгиб в вертикальной плоскости побега (+ вверх), свисание, случайный изгиб
			V3 ax = cross(d, V3(0, 1, 0));
			if (len(ax) > 1e-4f) {
				ax = norm(ax);
				d = rot(d, ax, -curve / n);
			}
			if (droop > 0) d = norm(d + V3(0, -1, 0) * (droop * 2.2f * step / std::max(0.2f, s.length)) * (0.3f + t));
			const float sk = step / std::max(1e-4f, ref_step);   // доля «шага LOD 0» (поправки на шаг — те же на всех LOD)
			for (int k = 1; k < KE; k++) {
				const float e = k * ev;
				float fr;
				if (win < step) {
					// колено: поворот в шаге, где точка изгиба, — на долю шага после неё, остаток — в следующем
					// (точка изгиба на месте при любом шаге LOD)
					const float f0 = (e - travelled) / step;
					fr = (f0 >= -1e-5f && f0 < 1.0f - 1e-5f) ? 1.0f - std::max(0.0f, f0) : ((f0 >= -1.0f - 1e-5f && f0 < -1e-5f) ? f0 + 1.0f : 0.0f);
				}
				else fr = std::max(0.0f, std::min(e + win * 0.5f, travelled + step) - std::max(e - win * 0.5f, travelled)) / win;
				if (fr <= 0.0f) continue;
				const Ev &E = evs[k];
				d = norm(rot(d, E.r1, rand_bend * E.a1 * std::sqrt(ev) * fr));
				if (tort > 0.0f) {
					const V3 kax = cross(d, E.r2);
					if (len(kax) > 1e-3f) d = norm(rot(d, norm(kax), tort * E.a2 * fr));
				}
				if (flow_k > 0.0f) {
					const V3 f = flow_dir(x);
					const V3 fp = f - d * dot(f, d);
					const float m = len(fp);
					if (m > 1e-3f) d = norm(rot(d, norm(cross(d, fp)), flow_k * 0.7f * m * fr));
				}
			}
			if (tort > 0.0f && i > 0) d = norm(d + d0 * (0.25f * tort * sk));   // ветвь в целом держит направление
			if (s.level == 0) {
				// ствол тянется вверх (апикальное доминирование), извилистость — волной
				// после обхода препятствия — сильнее к свету: вышел из-под арки — сразу вверх
				d = norm(d + V3(0, 1, 0) * ((up_bias + 0.5f * seek) * sk));
				seek *= 0.8f;
				// волны — по метрам (у обломанного ствола те же, а не сжатые)
				const float tm = t * s.length / std::max(0.5f, H), tm2 = (t + step / s.length) * s.length / std::max(0.5f, H);
				const float w = wig * (std::sin(tm * wf * 6.28f + wph) * 0.7f + std::sin(tm * wf * 2.1f * 6.28f + wph2) * 0.3f);
				const float w2 = wig * (std::sin(tm2 * wf * 6.28f + wph) * 0.7f + std::sin(tm2 * wf * 2.1f * 6.28f + wph2) * 0.3f);
				x = x + d * step + side * ((w2 - w) * 0.8f);
			} else {
				x = x + d * step;
			}
			if (!p.obstacles.empty() && deflect(x, d, R.back(), &P.back())) {
				st.deflected++;
				seek = 1.0f;
			}
			travelled += step;
			if (avoid && travelled > s.par_r * 2.0f + 0.05f) {
				// чужие толстые ветви: отойти на зазор и отвернуть (родитель — не мешает; дед — только у основания)
				const float rr = R.back();
				const float clear = rr + 0.04f;
				float gap, sr;
				V3 nn;
				const int skip2 = travelled < s.par_r * 4.0f + 0.4f ? s.gparent : -2;
				if (nearest_seg(x, clear, s.id, s.parent, skip2, gap, nn, sr) && gap < clear) {
					x = x + nn * (clear - gap);
					d = norm(d + nn * (0.7f * std::min(1.0f, sk)));
					st.avoided++;
				}
			}
		}
		// F4: правки скелета, скелет (точки изгиба: у ствола — через 1/8, у ветвей — точки изгиба)
		PlantStats::SkelStem *sk = nullptr;
		if (p.skeleton && !s.stub) {
			st.skel.emplace_back();
			sk = &st.skel.back();
			sk->key = s.seed;
			sk->parent = s.pkey;
			sk->level = s.level;
			sk->t_par = s.t_par;
			sk->r0 = s.r0;
		}
		if (sk || (!edit_map.empty() && edit_map.count(s.seed))) deform(s.seed, s.dir, s.level == 0 ? 8 : KE, P, D, sk);
		// 0.58: прореживание оси до n_out сегментов — точки на той же ломаной через равные доли длины
		if (n_out < n && (int)P.size() == n + 1) {
			std::vector<V3> P2, D2;
			std::vector<float> R2;
			P2.reserve(n_out + 1);
			D2.reserve(n_out + 1);
			R2.reserve(n_out + 1);
			for (int i = 0; i <= n_out; i++) {
				const float f = (float)i * n / n_out;
				const int a = std::min((int)f, n - 1);
				const float w = f - a;
				P2.push_back(P[a] + (P[a + 1] - P[a]) * w);
				D2.push_back(norm(D[a] * (1.0f - w) + D[a + 1] * w));
				R2.push_back(R[a] * (1.0f - w) + R[a + 1] * w);
			}
			P.swap(P2);
			D.swap(D2);
			R.swap(R2);
		}
	}

	static float angdiff(float a, float b) {
		float d = std::fmod(a - b, 2.0f * PI_P);
		if (d > PI_P) d -= 2.0f * PI_P;
		if (d < -PI_P) d += 2.0f * PI_P;
		return d;
	}

	// граней трубки побега на ступени (корни — свои)
	int tube_sides(const Stem &s, int tier) const {
		if (!s.root) return radial(s.level, s.r0, tier);
		int m = std::max(p.lod == 0 ? 6 : (p.lod == 1 ? 5 : 4), std::min(p.lod == 0 ? 12 : 7, (int)std::lround(4.0f + s.r0 * 110.0f)));
		if (tier == 1) m = std::max(4, (int)std::lround(m * 0.75f));
		else if (tier == 2) m = std::max(3, (int)std::lround(m * 0.55f));
		return m;
	}

	// VP1: цена трубки (треугольников) на ступенях 0..2 — в журнал подбора бюджета и в счёт
	void tube_cost(const Stem &s, size_t rings, float r_end, float area) {
		const bool keep = keep_stem(s);
		StemCost c;
		c.area = area;
		c.r0 = eff_r(s);
		c.keep = keep;
		const bool nodes = p.node_step > 0.0f && s.level < p.node_levels && !s.root && p.lod == 0;
		for (int t = 0; t < 3; t++) {
			const int m = tube_sides(s, t);
			int n;
			if (s.root || ring_soil) n = std::max(1, (int)std::ceil((float)(rings - 1) / tier_seg(t)));
			else if (nodes && t == 0) n = (int)rings - 1;
			else if (nodes && t == 1) n = std::max(seg_count(s, t), std::min(900, (int)std::ceil(s.length / (p.node_step / 4.0f))));
			else n = seg_count(s, t);
			const bool tip = s.level == 0 || s.root || r_end >= tip_r(t);
			c.c[t] = (float)(n * m * 2 + (tip ? m : 0));
		}
		const int t = tier_of(c.r0, keep);
		st.tris_bark_full += (int)c.c[0];
		if (!ghost(s)) st.tris_bark += (int)c.c[t];
		else st.ghost_area += area;
		if (cost_log) cost_log->push_back(c);
	}

	void tube(const Stem &s, const std::vector<V3> &P0, const std::vector<V3> &D0, const std::vector<float> &R0v) {
		float area = 0.0f;
		for (size_t i = 0; i + 1 < P0.size(); i++) {
			const float r0 = i < R0v.size() ? R0v[i] : s.r0, r1 = i + 1 < R0v.size() ? R0v[i + 1] : r0;
			area += (r0 + r1) * len(P0[i + 1] - P0[i]);
		}
		if (p.count_only) {
			tube_cost(s, P0.size(), R0v.empty() ? s.r0 : R0v.back(), area);
			if (ghost(s)) st.ghosts++;
			return;   // подбор бюджета: только счёт, без сетки
		}
		tube_cost(s, P0.size(), R0v.empty() ? s.r0 : R0v.back(), area);   // кора без бюджета — в счёт (tris_bark — по сетке)
		if (ghost(s)) {
			st.ghosts++;
			return;
		}
		const int tier = tier_of(eff_r(s), keep_stem(s));
		std::vector<V3> P = P0, D = D0;
		std::vector<float> R = R0v, T;
		for (size_t i = 0; i < P.size(); i++) T.push_back(P.size() > 1 ? (float)i / (P.size() - 1) : 0.0f);
		int m = tube_sides(s, tier);
		const bool hollow = s.hol_d > 0.0f && p.lod < 2 && !ring_soil;
		const bool burl = s.bur_k > 0.0f && p.lod < 2 && !ring_soil;
		// вросшие препятствия рядом с осью этого побега
		std::vector<int> eng;
		if (!p.obstacles.empty() && s.level <= 2) {
			for (size_t k = 0; k < p.obstacles.size(); k++) {
				if (!engulfs(p.obstacles[k])) continue;
				for (size_t i = 0; i < P.size(); i++)
					if (obb_sd(p.obstacles[k], P[i]) < R[i] * 1.3f + 0.05f) {
						eng.push_back((int)k);
						break;
					}
			}
		}
		if (hollow || burl || !eng.empty()) {
			// дупло / кап / вросший предмет: кольца чаще вокруг, по окружности — мельче
			std::vector<int> sub(P.size() > 1 ? P.size() - 1 : 0, 1);
			for (size_t i = 0; i + 1 < P.size(); i++) {
				auto range = [&](float tc, float hh, float div) {
					const float t0 = tc - hh * 1.7f, t1 = tc + hh * 1.7f;
					if (T[i + 1] < t0 || T[i] > t1) return;
					const float dt = hh * 2.0f / (p.lod == 0 ? div : div * 0.5f);
					sub[i] = std::max(sub[i], std::min(40, (int)std::ceil((T[i + 1] - T[i]) / std::max(1e-4f, dt))));
				};
				if (hollow) range(s.hol_t, s.hol_hh, 12.0f);
				if (burl) range(s.bur_t, s.bur_hh, 10.0f);
				for (int k : eng) {
					const auto &o = p.obstacles[k];
					if (obb_sd(o, P[i]) < R[i] * 1.5f + 0.1f || obb_sd(o, P[i + 1]) < R[i + 1] * 1.5f + 0.1f)
						sub[i] = std::max(sub[i], std::min(40, (int)std::ceil(len(P[i + 1] - P[i]) / (p.lod == 0 ? 0.03f : 0.07f))));
				}
			}
			std::vector<V3> P2, D2;
			std::vector<float> R2, T2;
			for (size_t i = 0; i + 1 < P.size(); i++) {
				P2.push_back(P[i]);
				D2.push_back(D[i]);
				R2.push_back(R[i]);
				T2.push_back(T[i]);
				const int k = sub[i];
				for (int q = 1; q < k; q++) {
					const float u = (float)q / k;
					P2.push_back(P[i] * (1 - u) + P[i + 1] * u);
					D2.push_back(norm(D[i] * (1 - u) + D[i + 1] * u));
					R2.push_back(R[i] * (1 - u) + R[i + 1] * u);
					T2.push_back(T[i] * (1 - u) + T[i + 1] * u);
				}
			}
			P2.push_back(P.back());
			D2.push_back(D.back());
			R2.push_back(R.back());
			T2.push_back(T.back());
			P.swap(P2);
			D.swap(D2);
			R.swap(R2);
			T.swap(T2);
			if (hollow) m = std::max(m, std::min(p.lod == 0 ? 40 : 20, (int)std::ceil(2.0f * PI_P / (s.hol_ha / (p.lod == 0 ? 6.0f : 3.0f)))));
			if (burl) m = std::max(m, p.lod == 0 ? 28 : 14);
			if (!eng.empty()) m = std::max(m, p.lod == 0 ? 32 : 14);
			for (int k : eng) {
				if (engulf_hit.size() < p.obstacles.size()) engulf_hit.resize(p.obstacles.size(), 0);
				if (!engulf_hit[k]) {
					engulf_hit[k] = 1;
					st.engulfed++;
				}
			}
		}
		const size_t v0 = bark.verts();
		// UV: x — радиус кольца, y — длина вдоль, м (кора — трипланарно в шейдере)
		V3 N = norm(cross(D[0], std::fabs(D[0].y) > 0.95f ? V3(1, 0, 0) : V3(0, 1, 0)));
		float arc = 0;
		const float stiff = s.root ? 1.0f :
				clampf(p.lv[std::min(3, std::max(1, s.level))].stiffness * (s.level == 0 ? 2.0f : 1.0f), 0.0f, 1.0f);
		const float dead_c = s.dead ? 1.0f : 0.0f;
		std::vector<float> ring_r;   // радиус кольца с дуплом (для полой вершины)
		// развёртка коры — у ветвей и корней (поле волокон у них поворачивает — трипланарная кора размазывалась);
		// окружность — у основания побега (по ней — целое число тайлов вокруг, без шва)
		const bool tube_map = s.level > 0 || s.root;
		const float circ = 2.0f * PI_P * std::max(0.002f, R.empty() ? s.r0 : R[0]);
		for (size_t i = 0; i < P.size(); i++) {
			if (i > 0) {
				// параллельный перенос рамки
				const V3 a = D[i - 1], b = D[i];
				const V3 ax = cross(a, b);
				const float sl = len(ax);
				if (sl > 1e-6f) N = rot(N, ax * (1.0f / sl), std::asin(clampf(sl, -1.0f, 1.0f)));
				N = norm(N - b * dot(N, b));
				arc += len(P[i] - P[i - 1]);
			}
			const V3 Tn = D[i];
			const V3 B = cross(Tn, N);
			const float t = T[i];
			const float h = P[i].y / std::max(0.1f, H);
			const float ao = s.level == 0 ? 0.75f + 0.25f * smooth01(0.0f, 0.4f, h) : 0.65f;
			const V3 c0v = ring_soil ? V3((*ring_soil)[i], 0, 0) : s.main_pivot;
			const float c0w = ring_soil ? 0.0f : s.main_len;
			for (int j = 0; j <= m; j++) {
				const float a = 2.0f * PI_P * j / m;
				const V3 n = N * std::cos(a) + B * std::sin(a);
				float rr = R[i];
				float aok = 1.0f;
				V3 nv = n;
				cur_tan = N * -std::sin(a) + B * std::cos(a);   // вокруг оси; бинормаль = n × tan = вдоль
				if (s.hol_d > 0.0f) {
					float du = (t - s.hol_t) / std::max(1e-4f, s.hol_hh);
					if (du > 0.0f) du *= 0.85f;    // вверху — острее
					const float da = angdiff(a, s.hol_a) / std::max(0.05f, s.hol_ha);
					const float d = std::sqrt(du * du + da * da);
					if (d < 1.0f) {
						rr *= 1.0f - s.hol_d * smooth01(1.0f, 0.72f, d);
						aok = 0.04f + 0.96f * smooth01(0.93f, 1.0f, d);
						// стенки полости смотрят к её середине
						const float wall = smooth01(0.7f, 0.95f, d);
						const float sg = da > 0.0f ? -1.0f : 1.0f;
						nv = norm(n * (1.0f - 0.8f * wall) + cur_tan * (sg * 0.9f * wall * std::fabs(da) / std::max(0.2f, d)));
					}
					rr *= 1.0f + 0.12f * std::exp(-(d - 1.06f) * (d - 1.06f) / (0.13f * 0.13f));   // наплыв по краю
				}
				if (s.bur_k > 0.0f) {
					// кап: бугристый наплыв
					const float du = (t - s.bur_t) / std::max(1e-4f, s.bur_hh);
					const float da = angdiff(a, s.bur_a) / std::max(0.05f, s.bur_ha);
					const float d2 = du * du + da * da;
					const float bump = 0.75f + 0.25f * std::sin(a * 23.0f + t * 211.0f) * std::sin(a * 11.0f - t * 157.0f);
					rr *= 1.0f + s.bur_k * std::exp(-d2 * 1.6f) * bump;
				}
				for (int k : eng) {
					// вросший предмет: кора наплывает валиком вокруг места, где предмет входит в ствол
					const float sd = obb_sd(p.obstacles[k], P[i] + n * R[i]);
					const float wl = 0.02f + R[i] * 0.12f;
					rr *= 1.0f + 0.28f * std::exp(-(sd * sd) / (wl * wl));
				}
				const float col[4] = { s.level / 3.0f, s.phase, dead_c, ao * aok };
				float ub = R[i];
				// стык: насколько вершина вышла из родителя (по расстоянию до его оси, а не по длине побега: ветвь под
				// острым углом выходит из родителя далеко от своего основания — иначе переход кончался ещё внутри)
				float outd = 1e9f;
				V3 nr(0, 0, 0);
				if (s.par_r > 0.0f) {
					const V3 q = P[i] + n * rr - s.par_pos;
					nr = q - s.par_dir * dot(q, s.par_dir);
					outd = std::max(0.0f, len(nr) - s.par_r);
				}
				if (s.par_r > 0.0f) {
					// кора как у родителя (молодая / старая по его радиусу), нормали — к его поверхности: на линии стыка —
					// нормаль родителя (та же проекция коры и тот же свет по обе стороны шва), дальше — своя
					const float w = std::exp(-outd / std::max(0.02f, std::min(s.r0 * 1.2f, s.par_r * 0.6f)));
					ub = std::max(ub, s.par_r * w);
					if (len(nr) > 1e-5f) nv = norm(nv * (1.0f - w) + norm(nr) * w);
				}
				// стык (кора — UV2.x доля стыка, касательная — ось ветви): от пересечения с родителем плавно к своей коре
				float jw = 0.0f;
				if (s.par_r > 0.03f && s.r0 > 0.015f) {
					// короче перехода нормалей: пока кора — родителя (трипланарно по его оси), нормаль ещё почти его,
					// иначе на верху / низу ветви проекция по оси родителя вырождается (разводы)
					jw = std::exp(-outd / std::max(0.02f, std::min(s.r0 * 0.7f, s.par_r * 0.35f)));
					// ось волокон родителя: у пересечения ветвь берёт его рисунок коры — один и тот же по обе стороны шва
					if (jw > 0.004f) cur_tan = s.par_dir;
				}
				// развёртка коры (ветви, корни): по окружности — доля (растёт по n × ось), вдоль — длина; у ствола — нет
				if (tube_map) {
					cur_c2[0] = (float)(m - j) / m;
					cur_c2[1] = arc;
					cur_c2[2] = jw;
					cur_c2[3] = circ;
					cur_c3[0] = Tn.x;
					cur_c3[1] = Tn.y;
					cur_c3[2] = Tn.z;
					cur_c3[3] = 1.0f;
				}
				push(bark, P[i] + n * rr, nv, ub, arc, ring_free ? (*ring_free)[i] : jw, stiff,
						col, c0v, c0w, s.base, s.birth);
				cur_c2[0] = cur_c2[1] = cur_c2[2] = cur_c2[3] = 0.0f;
				cur_c3[0] = cur_c3[1] = cur_c3[2] = cur_c3[3] = 0.0f;
			}
		}
		const int stride = m + 1;
		for (size_t i = 0; i + 1 < P.size(); i++) {
			for (int j = 0; j < m; j++) {
				const int32_t a = (int32_t)(v0 + i * stride + j), b = a + 1, c = a + stride, d = c + 1;
				// лицом наружу: в Godot лицевая — обход по часовой (снаружи)
				bark.idx.insert(bark.idx.end(), { a, c, b, b, c, d });
			}
		}
		const size_t last = v0 + (P.size() - 1) * stride;
		const V3 Te = D.back();
		const V3 c0e = ring_soil ? V3(ring_soil->back(), 0, 0) : s.main_pivot;
		const float c0we = ring_soil ? 0.0f : s.main_len;
		if (s.hol_top && !(s.level == 0 && s.leader == 0 && split_t > 0.0f)) {
			// полая обломанная вершина: кромка, стенки внутрь, дно
			const float Re = R.back();
			const float dep = std::min(0.8f, std::max(0.15f, s.length * 0.12f));
			const V3 Be = cross(Te, N);
			const size_t rim = bark.verts();
			for (int ring = 0; ring < 3; ring++) {
				const float rr = ring == 0 ? Re * 0.68f : (ring == 1 ? Re * 0.68f : Re * 0.5f);
				const V3 off = ring == 2 ? Te * -dep : V3(0, 0, 0);
				const float col[4] = { 0.0f, s.phase, 1.0f, ring == 0 ? 0.5f : (ring == 1 ? 0.3f : 0.05f) };
				for (int j = 0; j <= m; j++) {
					const float a = 2.0f * PI_P * j / m;
					const V3 n = N * std::cos(a) + Be * std::sin(a);
					cur_tan = N * -std::sin(a) + Be * std::cos(a);
					push(bark, P.back() + n * rr + off, ring == 0 ? Te : n * -1.0f, rr, arc - (ring == 2 ? dep : 0),
							0.0f, stiff, col, c0e, c0we, s.base, s.birth);
				}
			}
			const float colb[4] = { 0.0f, s.phase, 1.0f, 0.03f };
			push(bark, P.back() - Te * (dep * 1.1f), Te, Re * 0.4f, arc, 0.0f, stiff, colb, c0e, c0we,
					s.base, s.birth);
			const int32_t bot = (int32_t)bark.verts() - 1;
			for (int j = 0; j < m; j++) {
				const int32_t o0 = (int32_t)(last + j), o1 = o0 + 1;
				const int32_t i0 = (int32_t)(rim + j), i1 = i0 + 1;
				tri(bark, o0, o1, i1, Te);
				tri(bark, o0, i1, i0, Te);
				const V3 nin = (vpos(bark, (int32_t)(rim + j)) - P.back()) * -1.0f;
				const int32_t w0 = (int32_t)(rim + stride + j), w1 = w0 + 1, d0 = (int32_t)(rim + 2 * stride + j), d1 = d0 + 1;
				tri(bark, w0, w1, d1, nin);
				tri(bark, w0, d1, d0, nin);
				tri(bark, d0, d1, bot, Te);
			}
			return;
		}
		// вершина — конус (тонкий конец — открытый: не виден)
		if (!(s.level == 0 || s.root) && R.back() < tip_r(tier)) return;
		const size_t tip = bark.verts();
		{
			const float col[4] = { s.level / 3.0f, s.phase, dead_c, 0.7f };
			cur_tan = N;
			push(bark, P.back() + Te * (R.back() * 1.5f), Te, R.back() * 0.5f, arc + R.back(),
					ring_free ? ring_free->back() : 0.0f, stiff, col, c0e, c0we, s.base, s.birth);
		}
		for (int j = 0; j < m; j++) {
			bark.idx.insert(bark.idx.end(), { (int32_t)(last + j), (int32_t)tip, (int32_t)(last + j + 1) });
		}
	}

	// трутовик: полка-полукруг на поверхности (c — точка коры, out — наружу), COLOR.b = 2 — гриб в шейдере коры
	void fungus(const Stem &s, const V3 &c, const V3 &out_n, float size) {
		if (p.count_only) {
			st.fungi++;
			return;
		}
		const V3 up(0, 1, 0);
		V3 side = cross(up, out_n);
		if (len(side) < 1e-3f) return;
		side = norm(side);
		const V3 out = norm(cross(side, up));
		const float th = size * 0.22f;
		const int segs = p.lod == 0 ? 8 : 5;
		const float col[4] = { s.level / 3.0f, s.phase, 2.0f, 0.85f };
		const V3 tc = c + up * (th * 0.5f) - out * (size * 0.1f), bc = c - up * (th * 0.5f) - out * (size * 0.1f);
		std::vector<V3> topr, botr, dirs;
		for (int k = 0; k <= segs; k++) {
			const float a = -PI_P * 0.5f + PI_P * k / segs;
			const V3 d = out * std::cos(a) + side * std::sin(a);
			const float rad = size * (0.75f + 0.25f * std::cos(a)) * xrng.range(0.92f, 1.05f);
			topr.push_back(tc + d * rad - up * (th * 0.35f));
			botr.push_back(bc + d * (rad * 0.94f));
			dirs.push_back(d);
		}
		auto P1 = [&](const V3 &q, const V3 &n, float u, float v) {
			cur_tan = side;
			push(bark, q, n, u, v, 0.0f, 1.0f, col, s.main_pivot, s.main_len, s.base, s.birth);
			return (int32_t)bark.verts() - 1;
		};
		const int32_t ct = P1(tc, up, 0.0f, 0.0f), cb2 = P1(bc, up * -1.0f, 0.0f, 0.0f);
		std::vector<int32_t> ti, bi, et, eb;
		for (int k = 0; k <= segs; k++) {
			ti.push_back(P1(topr[k], norm(up + dirs[k] * 0.35f), 1.0f, (float)k / segs));
			bi.push_back(P1(botr[k], up * -1.0f, 1.0f, (float)k / segs));
			et.push_back(P1(topr[k], dirs[k], 1.0f, (float)k / segs));
			eb.push_back(P1(botr[k], dirs[k], 1.05f, (float)k / segs));
		}
		for (int k = 0; k < segs; k++) {
			tri(bark, ct, ti[k], ti[k + 1], up);
			tri(bark, cb2, bi[k], bi[k + 1], up * -1.0f);
			const V3 dn = norm(dirs[k] + dirs[k + 1]);
			tri(bark, et[k], et[k + 1], eb[k + 1], dn);
			tri(bark, et[k], eb[k + 1], eb[k], dn);
		}
		st.fungi++;
	}

	// корень: от точки x по направлению d, длина L, толщина r0; следует за землёй (ground_at) на своей глубине,
	// стелющийся — по поверхности; волна «выглядывает — ныряет»; где земля уходит из-под корня (обрыв, овраг) —
	// корень остаётся в воздухе и свисает. Под землёй целиком — не строится.
	void root(Stem s, V3 x, V3 d, float L, float r0, bool creep, float depth, int lvl) {
		std::vector<V3> P, D;
		std::vector<float> R, soil, line, freel;
		float free_len = 0.0f;
		// F4: своя случайность корня (от его ключа) — тот же корень на всех LOD
		Rng rr(s.seed);
		const V3 dir0 = d;
		const float lk = (p.lod == 0 ? 1.0f : (p.lod == 1 ? 1.8f : 3.0f)) * tier_seg(tier_of(r0 * 0.3f, false));
		const int n = std::max(3, std::min(160, (int)std::ceil(L / (clampf(r0 * 1.1f, 0.06f, 0.3f) * lk))));
		const float step = L / n;
		const float ph = rr.uni() * 6.28f, freq = 2.0f * PI_P / rr.range(1.4f, 3.2f);
		// извилистость — повороты в точках через ~0.35 м (не на каждом шаге: шаг зависит от LOD), плавно
		const int KE = std::max(3, std::min(48, (int)std::lround(L / 0.35f)));
		const float ev = L / KE;
		std::vector<float> eva(KE);
		for (int k = 1; k < KE; k++) eva[k] = rr.sym(p.root_sinuous * 0.9f) * std::sqrt(ev);
		const float step_k = step / 0.3f;
		float hang = 0.0f;
		const V3 up(0, 1, 0);
		for (int i = 0; i <= n; i++) {
			const float t = (float)i / n;
			const float dist = t * L;
			float r = r0 * std::pow(1.0f - t * 0.9f, 1.3f);
			if (lvl == 1) r *= 1.0f + 0.6f * std::exp(-dist / std::max(0.1f, R0 * 1.6f));   // контрфорс у комля
			r = std::max(r, 0.004f);
			const float g = ground_at(x.x, x.z);
			P.push_back(x);
			D.push_back(d);
			R.push_back(r);
			soil.push_back(clampf(1.0f - (x.y - r - g) / 0.35f, 0.0f, 1.0f) * 0.85f);
			freel.push_back(free_len);
			line.insert(line.end(), { x.x, x.y, x.z, r, g - x.y });   // + глубина оси под землёй
			const bool air = x.y - r > g + 0.03f;
			if (i == n) break;
			if (air) st.roots_exposed += step;
			// свободно висящая часть: от последнего касания земли (не у комля — там корень держит ствол)
			free_len = (air && dist > R0 * 2.0f) ? free_len + step : 0.0f;
			// желаемая высота над землёй
			// главный уходит вглубь не сразу: у комля — по поверхности (контрфорс), дальше полого вниз
			const float dive = creep ? 0.0f : smooth01(0.15f * L, 0.7f * L, dist);
			const float shallow = 1.0f - dive;
			float off = -depth * dive - r * 0.4f;
			off += r * 0.8f * p.root_peek * std::sin(dist * freq + ph) * shallow;
			off += p.root_exposure * (r * 1.3f + 0.12f * (1.0f - t));
			V3 hd = V3(d.x, 0, d.z);
			hd = len(hd) < 1e-3f ? norm(V3(x.x, 0, x.z) + V3(1e-3f, 0, 0)) : norm(hd);
			for (int k = 1; k < KE; k++) {
				const float fr = std::max(0.0f, std::min(k * ev + ev * 0.5f, dist + step) - std::max(k * ev - ev * 0.5f, dist)) / ev;
				if (fr > 0.0f) hd = norm(rot(hd, up, eva[k] * fr));
			}
			// F4: на склоне — вниз по стоку земли (сильнее, где круче)
			if (p.root_flow > 0.0f) {
				const float e = 0.25f;
				const V3 dn(-(ground_at(x.x + e, x.z) - ground_at(x.x - e, x.z)) / (2 * e), 0,
						-(ground_at(x.x, x.z + e) - ground_at(x.x, x.z - e)) / (2 * e));
				const float sl = len(dn);
				if (sl > 1e-3f) hd = norm(hd + dn * (1.0f / sl) * std::min(1.5f, p.root_flow * clampf(sl * 2.0f, 0.0f, 1.0f) * step_k));
			}
			// F4: жгуты — к ближнему соседнему корню и вдоль него (как ручьи сливаются в русло)
			if (p.root_merge > 0.0f && lvl == 1 && dist > R0 * 2.0f && !root_P.empty()) {
				const float mr = 0.4f + R0 * 3.0f;
				float bd = mr;
				V3 bq, bdir;
				float brr = 0;
				for (size_t a = 0; a < root_P.size(); a++)
					for (size_t q = 0; q < root_P[a].size(); q++) {
						const V3 dq = root_P[a][q] - x;
						const float dl = std::sqrt(dq.x * dq.x + dq.z * dq.z);
						if (dl < bd) { bd = dl; bq = root_P[a][q]; bdir = root_D[a][q]; brr = root_R[a][q]; }
					}
				if (bd < mr) {
					const float w = p.root_merge * (1.0f - bd / mr) * std::min(1.0f, step_k);
					const V3 to(bq.x - x.x, 0, bq.z - x.z);
					if (bd > (r + brr) * 1.05f && len(to) > 1e-4f) hd = norm(hd + norm(to) * w);
					const V3 al(bdir.x, 0, bdir.z);
					if (len(al) > 1e-4f && dot(al, hd) > 0.0f) hd = norm(hd + norm(al) * w);
				}
			}
			const V3 xn = x + hd * step;
			const float target = ground_at(xn.x, xn.z) + off;
			hang = air ? hang + step : std::max(0.0f, hang - step);
			// в земле корень идёт полого; в воздухе — свисает всё круче
			const float down_max = step * (air ? clampf(0.5f + hang * 0.7f, 0.5f, 0.97f) : 0.35f);
			float dy = clampf(target - x.y, -down_max, step * (air ? 0.55f : 0.3f));
			const float hs = std::sqrt(std::max(0.0f, step * step - dy * dy));
			V3 nx = x + hd * hs + up * dy;
			if (!p.obstacles.empty()) {
				V3 dd = norm(nx - x);
				if (deflect(nx, dd, r, &x)) st.deflected++;
			}
			d = norm(nx - x);
			x = nx;
		}
		// F4: правки скелета корня, скелет
		PlantStats::SkelStem *sk = nullptr;
		if (p.skeleton) {
			st.skel.emplace_back();
			sk = &st.skel.back();
			sk->key = s.seed;
			sk->parent = s.pkey;
			sk->level = lvl;
			sk->root = true;
			sk->t_par = s.t_par;
			sk->r0 = r0;
		}
		if (sk || edit_map.count(s.seed)) {
			const bool ed = edit_map.count(s.seed) > 0;
			deform(s.seed, dir0, std::max(3, std::min(12, (int)std::lround(L / 0.8f))), P, D, sk);
			if (ed) {
				line.clear();
				for (size_t q = 0; q < P.size(); q++) {
					const float g = ground_at(P[q].x, P[q].z);
					soil[q] = clampf(1.0f - (P[q].y - R[q] - g) / 0.35f, 0.0f, 1.0f) * 0.85f;
					line.insert(line.end(), { P[q].x, P[q].y, P[q].z, R[q], g - P[q].y });
				}
			}
		}
		if (lvl == 1) {
			root_P.push_back(P);
			root_D.push_back(D);
			root_R.push_back(R);
		}
		st.root_lines.push_back(line);
		// боковые корни
		if (lvl == 1 && p.lod < 2 && p.root_branch > 0.0f) {
			// число боковых — одно на всех LOD (дальний строит половину — те же, через один)
			const int nb = (int)std::lround(p.root_branch * L);
			for (int b = 0; b < nb; b++) {
				const float tr = rr.range(0.12f, 0.85f);
				const float sg = rr.uni() < 0.5f ? -1.0f : 1.0f, ar = rr.range(0.5f, 1.3f);
				const float lr = rr.range(0.3f, 0.65f), rk = rr.range(0.4f, 0.6f);
				if (p.lod != 0 && (b & 1)) continue;
				const int k = std::min(n - 1, std::max(1, (int)(n * tr)));
				const float tk = (float)k / n;
				const V3 hd = norm(V3(D[k].x, 0, D[k].z) + V3(1e-4f, 0, 0));
				const V3 bd = norm(rot(hd, up, sg * ar) + V3(0, -0.15f, 0));
				Stem s2 = s;
				s2.level = 2;
				s2.seed = hseed(s.seed, 100u + b);
				s2.pkey = s.seed;
				s2.t_par = tk;
				s2.par_pos = P[k];
				s2.par_dir = D[k];
				s2.par_r = R[k];
				root(s2, P[k], bd, L * (1.0f - tk) * lr, R[k] * rk, creep, depth * 0.6f, 2);
			}
		}
		// строится только то, что не целиком в земле (с запасом в одну точку)
		std::vector<char> vis(P.size(), 0);
		for (size_t i = 0; i < P.size(); i++) vis[i] = P[i].y + R[i] * 1.05f > ground_at(P[i].x, P[i].z) ? 1 : 0;
		size_t i = 0;
		while (i < P.size()) {
			if (!vis[i]) {
				i++;
				continue;
			}
			size_t a = i > 0 ? i - 1 : 0, b = i;
			while (b + 1 < P.size() && vis[b + 1]) b++;
			b = std::min(P.size() - 1, b + 1);
			if (b > a) {
				std::vector<V3> Ps(P.begin() + a, P.begin() + b + 1), Ds(D.begin() + a, D.begin() + b + 1);
				std::vector<float> Rs(R.begin() + a, R.begin() + b + 1), Ss(soil.begin() + a, soil.begin() + b + 1);
				std::vector<float> Fs(freel.begin() + a, freel.begin() + b + 1);
				Stem ss = s;
				ss.base = Ps[0];
				ss.r0 = Rs[0];
				ss.length = L * (float)(b - a) / n;
				ring_soil = &Ss;
				ring_free = &Fs;
				tube(ss, Ps, Ds, Rs);
				ring_soil = nullptr;
				ring_free = nullptr;
			}
			i = b + 1;
		}
	}

	void roots(bool dead) {
		if (p.root_count <= 0) return;
		Rng xrng(hseed((uint32_t)p.seed, 0x600Du));   // F4: свой поток (не зависит от LOD: дупла, грибы — до корней)
		const int n = std::max(1, (int)std::lround(p.root_count * (0.5f + 0.5f * smooth01(0.0f, 0.6f, age))));
		const float az0 = xrng.uni() * 6.28f;
		Stem s;
		s.level = 1;
		s.root = true;
		s.dead = dead;
		s.main_len = 0;
		s.birth = 0;
		for (int i = 0; i < n; i++) {
			const float az = az0 + 6.28f * i / n + xrng.sym(0.35f * 6.28f / n);
			const V3 out(std::cos(az), 0, std::sin(az));
			V3 x = out * (R0 * 0.35f);
			x.y = ground_at(x.x, x.z) + R0 * 0.3f;
			const float L = std::max(0.3f, p.root_length * H * (0.4f + 0.6f * smooth01(0.0f, 0.8f, age)) * xrng.range(0.65f, 1.25f));
			const float r0 = std::max(0.006f, R0 * p.root_radius * xrng.range(0.7f, 1.15f));
			const bool creep = xrng.uni() < p.root_surface;
			s.phase = xrng.uni();
			s.base = x;
			s.r0 = r0;
			s.seed = hseed((uint32_t)p.seed ^ 0xA5A5u, 5000u + i);
			s.pkey = trunk_key;
			s.t_par = 0.0f;
			// стык с комлем: нормали у ствола — как у ствола (свет и кора без шва)
			s.par_pos = V3(0, 0, 0);
			s.par_dir = V3(0, 1, 0);
			s.par_r = R0 * (1.0f + 0.5f * p.flare);
			root(s, x, norm(out + V3(0, -0.2f, 0)), L, r0, creep, p.root_depth * xrng.range(0.6f, 1.3f), 1);
			st.roots++;
		}
		if (p.root_tap > 0.0f) {
			// стержневой: вниз (виден только у обрыва)
			Stem t = s;
			const float L = p.root_tap * H;
			std::vector<V3> P, D;
			std::vector<float> R, soil;
			const int k = 6;
			for (int i = 0; i <= k; i++) {
				const float u = (float)i / k;
				const V3 q(xrng.sym(0.05f) * u, ground_at(0, 0) - 0.1f - L * u, xrng.sym(0.05f) * u);
				P.push_back(q);
				D.push_back(V3(0, -1, 0));
				R.push_back(std::max(0.005f, R0 * 0.6f * (1.0f - 0.85f * u)));
				soil.push_back(0.85f);
			}
			bool any = false;
			for (size_t i = 0; i < P.size(); i++) any = any || P[i].y + R[i] > ground_at(P[i].x + R[i], P[i].z) - 0.0f;
			if (any) {
				t.base = P[0];
				t.r0 = R[0];
				t.length = L;
				ring_soil = &soil;
				tube(t, P, D, R);
				ring_soil = nullptr;
			}
		}
	}

	void leaf(const Stem &s, const V3 &at, const V3 &sdir, float t) {
		const bool needle = p.leaf_type == 2;
		const float k = std::max(1.0f, p.leaf_cluster);
		const float size = p.leaf_size * std::sqrt(k) * rng.range(0.8f, 1.2f) * (0.6f + 0.4f * smooth01(0.0f, 0.3f, age));
		const float w = size * p.leaf_aspect;
		V3 d;
		V3 n0;
		if (needle) {
			// кисть хвои — вдоль побега, чуть в сторону
			d = norm(rot(sdir, norm(cross(sdir, V3(rng.sym(1), rng.sym(1), rng.sym(1)))), rng.sym(0.25f)));
			n0 = norm(cross(d, V3(0, 1, 0)));
			if (len(cross(d, V3(0, 1, 0))) < 1e-3f) n0 = V3(1, 0, 0);
		} else {
			const V3 perp = norm(cross(sdir, std::fabs(sdir.y) > 0.95f ? V3(1, 0, 0) : V3(0, 1, 0)));
			V3 az = rot(perp, sdir, rng.uni() * 6.28f);
			if (p.leaf_ranks == 2) {
				// в два ряда: в «плоскости листа» побега (горизонталь поперёк побега), слегка вверх — желобок перистого листа
				V3 hz = cross(sdir, V3(0, 1, 0));
				hz = len(hz) > 1e-3f ? norm(hz) : perp;
				const float sg = (rank_flip++ & 1) ? 1.0f : -1.0f;
				az = norm(hz * sg + V3(0, 1, 0) * (0.3f + rng.sym(0.1f)));
			}
			const float a = (p.leaf_angle + rng.sym(15.0f)) * PI_P / 180.0f;
			d = norm(sdir * std::cos(a) + az * std::sin(a));
			d = norm(d + V3(0, -1, 0) * (0.25f * rng.uni()));   // черешок прогибается
			V3 side = norm(cross(d, V3(0, 1, 0)));
			if (len(cross(d, V3(0, 1, 0))) < 1e-3f) side = perp;
			n0 = norm(cross(side, d));
			if (n0.y < 0) n0 = n0 * -1.0f;
			n0 = norm(n0 * (1.0f - p.leaf_up) + V3(0, 1, 0) * p.leaf_up + V3(rng.sym(0.3f), 0, rng.sym(0.3f)));
		}
		const V3 side = norm(cross(n0, d));
		// VP1: карточка крупнее карточки вида (бюджет LOD) — середина там же, где у карточки вида: крона не распухает
		// (сдвиг назад, к побегу, на половину прироста длины)
		V3 at0 = at;
		if (p.leaf_cluster_ref > 0.0f && k > p.leaf_cluster_ref * 1.05f)
			at0 = at - d * (size * (1.0f - std::sqrt(p.leaf_cluster_ref / k)) * 0.5f);
		const int var = std::max(1, std::min(4, p.leaf_variants));
		const int vi = (int)(rng.next() % (uint32_t)var);
		const float u0 = (vi % 2) * 0.5f, v0 = (vi / 2) * 0.5f;
		// здоровье листа (цвет — в шейдере: зелёный → сухой → мёртвый), разброс по листьям
		float health = clampf(vit + rng.sym(0.25f) * (1.0f - vit) + rng.sym(0.06f), 0.0f, 1.0f);
		// сгоревшее (низовой пожар): листва ниже нагара обожжена
		if (p.death == 1 && kill > 0.0f) health *= smooth01(char_h * H * 0.75f, char_h * H * 1.15f + 0.5f, at.y);
		const float col[4] = { s.level / 3.0f, s.phase, health, 1.0f };
		const float stiff = 0.1f;
		const float birth = std::min(0.97f, s.birth + 0.08f + 0.1f * t);
		const float fold = needle ? 0.0f : (p.lod == 0 ? p.leaf_fold : 0.0f);
		// VP10: карточка по форме варианта (не сложенная по жилке): углы четырёхугольника вместо углов квадрата
		const bool shaped = p.card_quad_n == 4 && fold <= 1e-4f;
		auto quad = [&](const V3 &sd, const V3 &nn) {
			st.card_area += w * size;
			st.card_area_drawn += w * size * (shaped ? p.card_quad_area[vi] : 1.0f);
			if (p.count_only) {
				st.tris_leaves += fold > 1e-4f ? 4 : 2;
				return;
			}
			const size_t b0 = leaves.verts();
			const V3 base = at0;
			cur_tan = sd;
			if (fold > 1e-4f) {
				// V7: лист сложен по средней жилке — середина ниже краёв (желобок вдоль d); нормали половин наклонены
				const V3 dn = nn * (-fold * w);
				const V3 c[6] = { base - sd * (w * 0.5f), base + dn, base + sd * (w * 0.5f),
					base + sd * (w * 0.5f) + d * size, base + dn + d * size, base - sd * (w * 0.5f) + d * size };
				const float uvs[6][2] = { { u0, v0 + 0.5f }, { u0 + 0.25f, v0 + 0.5f }, { u0 + 0.5f, v0 + 0.5f },
					{ u0 + 0.5f, v0 }, { u0 + 0.25f, v0 }, { u0, v0 } };
				const float along[6] = { 0.0f, 0.0f, 0.0f, 1.0f, 1.0f, 1.0f };
				const float tilt = std::atan(fold * 2.0f);
				const V3 nl = norm(nn * std::cos(tilt) + sd * std::sin(tilt));      // левая половина смотрит к середине
				const V3 nr = norm(nn * std::cos(tilt) - sd * std::sin(tilt));
				const V3 ns[6] = { nl, nn, nr, nr, nn, nl };
				for (int q = 0; q < 6; q++) {
					push(leaves, c[q], ns[q], uvs[q][0], uvs[q][1], along[q], stiff, col, s.main_pivot, s.main_len, at, birth);
				}
				const int32_t a = (int32_t)b0;
				// 0 1 2 — низ (лево, середина, право), 5 4 3 — верх; две полосы
				leaves.idx.insert(leaves.idx.end(), { a, a + 4, a + 1, a, a + 5, a + 4, a + 1, a + 3, a + 2, a + 1, a + 4, a + 3 });
			} else {
				V3 c[4] = { base - sd * (w * 0.5f), base + sd * (w * 0.5f), base + sd * (w * 0.5f) + d * size,
					base - sd * (w * 0.5f) + d * size };
				float uvs[4][2] = { { u0, v0 + 0.5f }, { u0 + 0.5f, v0 + 0.5f }, { u0 + 0.5f, v0 }, { u0, v0 } };
				float along[4] = { 0.0f, 0.0f, 1.0f, 1.0f };
				if (shaped) {
					// угол (s, t): поперёк — от −w/2 до w/2, вдоль — от основания до кончика; UV — то же место в клетке
					for (int q = 0; q < 4; q++) {
						const float qs = p.card_quad[vi][2 * q], qt = p.card_quad[vi][2 * q + 1];
						c[q] = base + sd * (w * (qs - 0.5f)) + d * (size * qt);
						uvs[q][0] = u0 + 0.5f * qs;
						uvs[q][1] = v0 + 0.5f * (1.0f - qt);
						along[q] = qt;
					}
				}
				for (int q = 0; q < 4; q++) {
					V3 nq = nn;
					if (needle && p.needle_radial > 0.0f) {
						// V8: кисть хвои — объём вокруг побега: нормаль края карточки — наружу от оси
						const V3 off = c[q] - base - d * dot(c[q] - base, d);
						const float lo = len(off);
						if (lo > 1e-5f) nq = norm(nn * (1.0f - p.needle_radial) + off * (p.needle_radial / lo));
					}
					push(leaves, c[q], nq, uvs[q][0], uvs[q][1], along[q], stiff, col, s.main_pivot, s.main_len, at, birth);
				}
				const int32_t a = (int32_t)b0;
				leaves.idx.insert(leaves.idx.end(), { a, a + 2, a + 1, a, a + 3, a + 2 });
			}
			leaf_pos.push_back(at0 + d * (size * 0.5f));
			leaf_v0.push_back(b0);
			leaf_nv.push_back((uint8_t)(leaves.verts() - b0));
		};
		// лист внутри чужой толстой ветки (у её основания, где побег отходит) — не ставить
		if (inside_branch(s.id, at + d * (size * 0.5f), size * 0.18f + 0.01f)) {
			st.culled++;
			return;
		}
		if (needle && p.needle_tufts && !p.count_only) {
			// хвоя вблизи: кисть — геометрией в шейдере / MultiMesh (затенение — после расчёта кроны). VP1: карточка
			// крупнее кисти (бюджет LOD 0) — кисти прежнего размера сеткой по площади карточки
			// число кистей на карточку — tuft_n (дробное: по зерну), размер — как у карточки с tuft_cluster листьями
			int mt = 1;
			float ts = size, tw = w;
			if (p.tuft_cluster > 0.0f) {
				const float tn = std::max(0.0f, p.tuft_n);
				mt = (int)tn + (hash3((int)leaf_pos.size(), 3, 1, 0x5EEDu) < tn - (int)tn ? 1 : 0);
				ts = size * std::sqrt(p.tuft_cluster / k);
				tw = ts * p.leaf_aspect;
			}
			for (int a = 0; a < mt; a++) {
				// по площади карточки: вдоль — равными долями, поперёк — по зерну
				const float u = mt > 1 ? (a + hash3(a, (int)leaf_pos.size(), 7, 0x7F7Fu)) / mt : 0.0f;
				const float jx = mt > 1 ? (hash3(a, (int)leaf_pos.size(), 9, 0x7F7Fu) - 0.5f) * std::max(0.0f, w - tw) : 0.0f;
				const V3 q = at0 + d * (std::max(0.0f, size - ts) * u) + side * jx;
				const int vq = mt > 1 ? (int)((vi + a) % var) : vi;
				tuft_leaf.push_back(leaf_pos.size());
				st.tufts.insert(st.tufts.end(), { q.x, q.y, q.z, d.x, d.y, d.z, n0.x, n0.y, n0.z, ts, tw, health, s.phase,
					s.main_pivot.x, s.main_pivot.y, s.main_pivot.z, s.main_len, birth, (float)vq, 1.0f, 0.0f });
			}
		}
		quad(side, n0);
		if (needle) quad(n0, side * -1.0f);   // крест: хвоя со всех сторон
		st.leaves++;
	}

	// 3D-головка: диск (купол) и ряды лепестков-полосок (3 сегмента: чашевидность, загиб кончика). axis — куда смотрит.
	void head3d(const Stem &s, const V3 &at, const V3 &axis0, float t) {
		PlantMesh &m = *flowers;
		if (p.count_only) {
			// счёт треугольников: диск + лепестки по рядам
			const int layers = std::max(1, std::min(6, p.petal_layers));
			int tr = p.lod == 0 ? 10 : 6;
			for (int L = 0; L < layers; L++) tr += std::max(1, p.petal_n + (layers > 1 ? L : 0)) * (p.lod == 0 ? 3 : 1) * 2;
			st.tris_flowers += tr;
			st.flowers++;
			return;
		}
		const float sc = orng.range(0.85f, 1.15f);
		V3 A = norm(axis0);
		if (std::fabs(p.head_nod) > 0.1f) {
			V3 side = cross(A, V3(0, 1, 0));
			if (len(side) < 1e-3f) side = V3(orng.sym(1), 0, orng.sym(1));
			A = norm(rot(A, norm(side), p.head_nod * PI_P / 180.0f * orng.range(0.85f, 1.1f)));
		}
		const V3 U = norm(cross(A, std::fabs(A.y) > 0.95f ? V3(1, 0, 0) : V3(0, 1, 0)));
		const V3 V = cross(A, U);
		const float col[4] = { s.level / 3.0f, s.phase, orng.uni(), 1.0f };
		const float birth = std::min(0.97f, s.birth + 0.1f + 0.1f * t);
		const float disc = p.head_disc * sc, dome = p.head_dome * sc;
		const V3 c = at + A * (disc * 0.2f);
		// диск: веер, середина приподнята
		{
			const int segs = p.lod == 0 ? 10 : 6;
			const size_t b0 = m.verts();
			cur_tan = U;
			push(m, c + A * dome, A, 0.75f, 0.25f, 0.3f, 0.2f, col, s.main_pivot, s.main_len, at, birth);
			for (int k = 0; k <= segs; k++) {
				const float a = 6.2831853f * k / segs;
				const V3 r = U * std::cos(a) + V * std::sin(a);
				const V3 nn = norm(A + r * 0.6f);
				push(m, c + r * disc, nn, 0.75f + 0.24f * std::cos(a), 0.25f + 0.24f * std::sin(a), 0.3f, 0.2f, col,
						s.main_pivot, s.main_len, at, birth);
			}
			for (int k = 0; k < segs; k++) {
				const int32_t a0 = (int32_t)b0;
				m.idx.insert(m.idx.end(), { a0, a0 + 1 + k, a0 + 2 + k });
			}
		}
		// лепестки
		const int layers = std::max(1, std::min(6, p.petal_layers));
		const int nseg = p.lod == 0 ? 3 : 1;
		for (int L = 0; L < layers; L++) {
			const int n = std::max(1, p.petal_n + (layers > 1 ? L : 0));
			const float lk = 1.0f - 0.18f * L;                    // внутренние ряды короче
			const float cup = (p.petal_cup + p.petal_layer_cup * L) * PI_P / 180.0f;
			const float off = orng.uni() * 6.28f;
			for (int k = 0; k < n; k++) {
				const float a = off + 6.2831853f * (k + orng.sym(0.15f)) / n;
				const V3 R = U * std::cos(a) + V * std::sin(a);
				const V3 S = norm(cross(A, R));
				const float len = p.petal_len * sc * lk * orng.range(0.9f, 1.1f);
				const float wd = p.petal_w * sc * lk * orng.range(0.9f, 1.1f);
				const float cp = cup + orng.sym(0.12f);
				const V3 dir = norm(R * std::cos(cp) + A * std::sin(cp));
				const V3 b = c + R * (disc * (0.75f - 0.25f * L / std::max(1, layers - 1))) + A * (dome * 0.2f * L);
				const float u0 = (k % 3 == 2) ? 0.0f : 0.0f, v0 = (k % 3 == 2) ? 0.5f : 0.0f;   // 0 — лепесток, 2 — вариант
				const size_t b0 = m.verts();
				cur_tan = S;
				for (int q = 0; q <= nseg; q++) {
					const float tt = (float)q / nseg;
					// загиб кончика: вдоль оси головки
					const V3 pos = b + dir * (len * tt) + A * (p.petal_curl * len * tt * tt);
					const V3 tan = norm(dir + A * (2.0f * p.petal_curl * tt));
					V3 nn = norm(cross(S, tan));
					if (dot(nn, A) < 0.0f) nn = nn * -1.0f;
					const float v = v0 + 0.5f - 0.5f * tt;
					push(m, pos - S * (wd * 0.5f), nn, u0, v, 0.3f + 0.3f * tt, 0.2f, col, s.main_pivot, s.main_len, at, birth);
					push(m, pos + S * (wd * 0.5f), nn, u0 + 0.5f, v, 0.3f + 0.3f * tt, 0.2f, col, s.main_pivot, s.main_len, at, birth);
				}
				for (int q = 0; q < nseg; q++) {
					const int32_t a0 = (int32_t)(b0 + q * 2);
					m.idx.insert(m.idx.end(), { a0, a0 + 2, a0 + 1, a0 + 1, a0 + 2, a0 + 3 });
				}
			}
		}
		st.flowers++;
	}

	// цветок / соцветие — карточка (атлас 2×2): цветки — по центру, наружу от кроны; свеча — вверх; серёжка — вниз
	void flower(const Stem &s, const V3 &at, const V3 &sdir, float t) {
		PlantMesh &m = *flowers;
		if (inside_branch(s.id, at, p.flower_size * 0.3f + 0.01f)) {
			st.culled++;
			return;
		}
		if (p.flower_type == 2) {
			// 3D-головка: на дереве / кусте — наружу и к небу, на стебле травы — по оси стебля
			const V3 out = norm(V3(at.x, 0.0f, at.z) + V3(orng.sym(0.3f), 0, orng.sym(0.3f)));
			head3d(s, at, s.level == 0 && p.form == 1 ? sdir : norm(sdir * 0.5f + V3(0, 0.8f, 0) + out * 0.4f), t);
			return;
		}
		const bool anchored = std::fabs(p.flower_up) > 0.5f;
		if (p.count_only) {
			st.tris_flowers += anchored ? 4 : 2;
			st.flowers++;
			return;
		}
		// VP1: реже, но крупнее (бюджет LOD) — flower_scale
		const float size = p.flower_size * std::max(0.1f, p.flower_scale) * orng.range(0.8f, 1.2f);
		V3 d;
		if (p.flower_up > 0.5f) d = norm(V3(0, 1, 0) + sdir * 0.25f + V3(orng.sym(0.2f), 0, orng.sym(0.2f)));
		else if (p.flower_up < -0.5f) d = norm(V3(0, -1, 0) + sdir * 0.15f + V3(orng.sym(0.15f), 0, orng.sym(0.15f)));
		else d = norm(sdir + V3(0, 0.4f, 0));
		const V3 out = norm(V3(at.x, 0.3f, at.z) + V3(orng.sym(0.4f), orng.sym(0.3f), orng.sym(0.4f)));
		V3 nn = anchored ? norm(cross(d, cross(out, d))) : norm(out + V3(0, 0.5f, 0));
		if (len(nn) < 1e-3f) nn = V3(1, 0, 0);
		V3 up = anchored ? d : norm(cross(nn, norm(cross(V3(0, 1, 0), nn) + V3(1e-4f, 0, 0))));
		if (!anchored) up = norm(rot(up, nn, orng.uni() * 6.28f));
		const V3 side = norm(cross(nn, up));
		const int vi = (int)(orng.next() % 4u);
		const float u0 = (vi % 2) * 0.5f, v0 = (vi / 2) * 0.5f;
		const float col[4] = { s.level / 3.0f, s.phase, orng.uni(), 1.0f };
		const float birth = std::min(0.97f, s.birth + 0.1f + 0.1f * t);
		auto quad = [&](const V3 &sd, const V3 &n2) {
			const size_t b0 = m.verts();
			// свеча стоит над листвой конца побега (иначе её закрывают крупные листья)
			const V3 base = anchored ? (p.flower_up > 0.5f ? at + up * (size * 0.3f) + out * (size * 0.2f) : at) : at - up * (size * 0.5f);
			const V3 c[4] = { base - sd * (size * 0.5f), base + sd * (size * 0.5f), base + sd * (size * 0.5f) + up * size,
				base - sd * (size * 0.5f) + up * size };
			const float uvs[4][2] = { { u0, v0 + 0.5f }, { u0 + 0.5f, v0 + 0.5f }, { u0 + 0.5f, v0 }, { u0, v0 } };
			const float along[4] = { 0.0f, 0.0f, 1.0f, 1.0f };
			cur_tan = sd;
			for (int q = 0; q < 4; q++)
				push(m, c[q], n2, uvs[q][0], uvs[q][1], anchored ? along[q] : 0.3f, 0.2f, col, s.main_pivot, s.main_len, at, birth);
			const int32_t a = (int32_t)b0;
			m.idx.insert(m.idx.end(), { a, a + 2, a + 1, a, a + 3, a + 2 });
		};
		quad(side, nn);
		if (anchored) quad(nn, side * -1.0f);   // свеча / серёжка — крестом
		st.flowers++;
	}

	// плод: объёмный (яблоко, жёлудь, колючая коробочка, шишка) или карточка; висит на плодоножке
	void fruit(const Stem &s, const V3 &at, const V3 &sdir, float t) {
		PlantMesh &m = *fruits;
		if (inside_branch(s.id, at + V3(0, -p.fruit_hang - p.fruit_size * 0.5f, 0), p.fruit_size * 0.5f + 0.005f)) {
			st.culled++;
			return;
		}
		if (p.count_only) {
			st.tris_fruits += fruit_tris();
			st.fruits++;
			return;
		}
		// VP1: реже, но крупнее (бюджет LOD 1) — fruit_scale
		const float dia = p.fruit_size * std::max(0.1f, p.fruit_scale) * orng.range(0.85f, 1.15f);
		const float hgt = dia * std::max(0.3f, p.fruit_aspect);
		const V3 down = p.fruit_type == 4 ? norm(V3(0, -1, 0) + sdir * 0.6f) : norm(V3(orng.sym(0.25f), -1, orng.sym(0.25f)));
		const V3 top = at + down * p.fruit_hang;
		const V3 c = top + down * (hgt * 0.5f);
		const float col[4] = { s.level / 3.0f, s.phase, orng.uni(), 1.0f };
		const float birth = std::min(0.97f, s.birth + 0.12f + 0.1f * t);
		const size_t v0 = m.verts();
		if (p.fruit_type == 7) {
			// початок (рогоз): бархатный цилиндр по оси стебля чуть ниже верха; над ним — тонкая «стрелка»
			const V3 A = norm(sdir);
			const float L = hgt, R = dia * 0.5f;
			const V3 b = at - A * (L * 1.25f);
			const V3 U = norm(cross(A, std::fabs(A.y) > 0.95f ? V3(1, 0, 0) : V3(0, 1, 0)));
			const V3 Vv = cross(A, U);
			const int sides = p.lod == 0 ? 10 : 6, rings = p.lod == 0 ? 6 : 3;
			for (int j = 0; j <= rings; j++) {
				const float t2 = (float)j / rings;
				const float rr = R * (0.55f + 0.45f * std::sin(PI_P * std::min(1.0f, 0.08f + t2 * 0.92f)));
				for (int k = 0; k <= sides; k++) {
					const float a2 = 6.2831853f * k / sides;
					const V3 n = U * std::cos(a2) + Vv * std::sin(a2);
					cur_tan = A;
					push(m, b + A * (L * t2) + n * rr, n, (float)k / sides, t2, 0.0f, 0.3f, col, s.main_pivot, s.main_len, at, birth);
				}
			}
			for (int j = 0; j < rings; j++)
				for (int k = 0; k < sides; k++) {
					const int32_t a0 = (int32_t)(v0 + j * (sides + 1) + k), a1 = a0 + sides + 1;
					m.idx.insert(m.idx.end(), { a0, a1, a0 + 1, a0 + 1, a1, a1 + 1 });
				}
			st.fruits++;
			return;
		}
		if (p.fruit_type == 6) {
			// пушистый шар семян (одуванчик): лучи-хохолки от середины во все стороны, кроме низа (стебель), на концах —
			// «зонтики»; облетает (шейдер), а не падает
			const float R = dia * 0.5f;
			const V3 A = norm(sdir);
			const V3 cc = at + A * (R * 0.35f);
			const int nr = p.lod == 0 ? 70 : (p.lod == 1 ? 28 : 12);
			for (int i = 0; i < nr; i++) {
				// равномерно по сфере (спираль), низ (где стебель) — пропустить
				const float zz = 1.0f - 1.75f * (i + 0.5f) / nr;
				const float rr = std::sqrt(std::max(0.0f, 1.0f - zz * zz));
				const float ph = i * 2.39996f;
				const V3 U = norm(cross(A, std::fabs(A.y) > 0.95f ? V3(1, 0, 0) : V3(0, 1, 0)));
				const V3 Vv = cross(A, U);
				const V3 d = norm(A * zz + U * (rr * std::cos(ph)) + Vv * (rr * std::sin(ph)));
				const float L = R * orng.range(0.85f, 1.0f);
				const float w = std::max(0.0006f, R * 0.035f);
				const V3 s1 = norm(cross(d, std::fabs(d.y) > 0.95f ? V3(1, 0, 0) : V3(0, 1, 0)));
				const V3 s2 = cross(d, s1);
				for (int k = 0; k < 2; k++) {
					const V3 sd = k == 0 ? s1 : s2;
					const size_t b0 = m.verts();
					cur_tan = sd;
					const V3 q[4] = { cc + d * (R * 0.12f) - sd * w, cc + d * (R * 0.12f) + sd * w, cc + d * L + sd * w, cc + d * L - sd * w };
					const float uvs[4][2] = { { 0, 1 }, { 1, 1 }, { 1, 0 }, { 0, 0 } };
					for (int q4 = 0; q4 < 4; q4++) push(m, q[q4], d, uvs[q4][0], uvs[q4][1], 0.0f, 0.3f, col, s.main_pivot, s.main_len, at, birth);
					const int32_t a0 = (int32_t)b0;
					m.idx.insert(m.idx.end(), { a0, a0 + 1, a0 + 2, a0, a0 + 2, a0 + 3 });
				}
				// зонтик-хохолок на конце: маленький веер к наружи
				if (p.lod < 2) {
					const size_t b0 = m.verts();
					const float hw = R * 0.16f;
					const V3 tip = cc + d * L;
					cur_tan = s1;
					const V3 q[4] = { tip - s1 * hw - s2 * hw, tip + s1 * hw - s2 * hw, tip + s1 * hw + s2 * hw, tip - s1 * hw + s2 * hw };
					const float uvs[4][2] = { { 0, 0.05f }, { 1, 0.05f }, { 1, 0 }, { 0, 0 } };
					for (int q4 = 0; q4 < 4; q4++) push(m, q[q4], d, uvs[q4][0], uvs[q4][1], 0.0f, 0.3f, col, s.main_pivot, s.main_len, at, birth);
					const int32_t a0 = (int32_t)b0;
					m.idx.insert(m.idx.end(), { a0, a0 + 1, a0 + 2, a0, a0 + 2, a0 + 3 });
				}
			}
			st.fruits++;
			return;
		}
		if (p.fruit_type == 5) {
			// карточка (свои картинки плодов) — крестом
			const V3 sd = norm(cross(down, V3(orng.sym(1), 0, orng.sym(1)) + V3(0.01f, 0, 0)));
			const V3 sd2 = norm(cross(down, sd));
			for (int k = 0; k < 2; k++) {
				const V3 a = k == 0 ? sd : sd2;
				const V3 n2 = norm(cross(a, down));
				const size_t b0 = m.verts();
				const V3 q[4] = { top + down * hgt - a * (dia * 0.5f), top + down * hgt + a * (dia * 0.5f), top + a * (dia * 0.5f),
					top - a * (dia * 0.5f) };
				const float uvs[4][2] = { { 0, 1 }, { 1, 1 }, { 1, 0 }, { 0, 0 } };
				cur_tan = a;
				for (int i = 0; i < 4; i++) push(m, q[i], n2, uvs[i][0], uvs[i][1], 0.0f, 0.3f, col, s.main_pivot, s.main_len, at, birth);
				const int32_t b = (int32_t)b0;
				m.idx.insert(m.idx.end(), { b, b + 2, b + 1, b, b + 3, b + 2 });
			}
			st.fruits++;
			return;
		}
		int rings, segs;
		fruit_res(rings, segs);
		const V3 ax = norm(cross(down, V3(0.3f, 0.1f, 0.7f)));
		const V3 bx = cross(down, ax);
		const float spin = orng.uni() * 6.28f;
		for (int i = 0; i <= rings; i++) {
			const float v = (float)i / rings;              // 0 — верх (у плодоножки), 1 — низ
			const float th = v * PI_P;
			for (int j = 0; j <= segs; j++) {
				const float a = 2.0f * PI_P * j / segs + spin;
				float r = std::sin(th) * 0.5f * dia;
				float y = -std::cos(th) * 0.5f * hgt;      // вдоль down: − к плодоножке
				if (p.fruit_type == 1) {
					r *= 1.0f + 0.05f * std::sin(a * 5.0f);    // яблоко: чуть рёбрами, ямка у плодоножки
					y += 0.16f * hgt * std::exp(-th * th / 0.12f);
				} else if (p.fruit_type == 2) {
					if (v < 0.36f) r *= 1.12f;                  // жёлудь: плюска шире
					if (v > 0.9f) r *= 0.6f;
				} else if (p.fruit_type == 3) {
					if ((i + j) % 2 == 0 && i > 0 && i < rings && segs >= 6) r *= 1.32f;   // коробочка: шипы
				} else if (p.fruit_type == 4) {
					if (rings >= 6) r *= 1.0f + 0.14f * std::sin(v * PI_P * 9.0f + j * 1.7f);   // шишка: чешуи (крупно — шейдер)
				}
				const V3 radial = ax * std::cos(a) + bx * std::sin(a);
				const V3 pos = c + radial * r + down * y;
				const V3 n = norm(radial * (0.5f * hgt) + down * (-std::cos(th) * 0.5f * dia + 1e-4f));
				cur_tan = norm(cross(down, radial));
				push(m, pos, n, (float)j / segs, v, 0.0f, 0.3f, col, s.main_pivot, s.main_len, at, birth);
			}
		}
		const int stride = segs + 1;
		for (int i = 0; i < rings; i++)
			for (int j = 0; j < segs; j++) {
				const int32_t a = (int32_t)(v0 + i * stride + j), b = a + 1, cc = a + stride, d = cc + 1;
				// лицом наружу (Godot: по часовой); у полюсов — веером (вырожденные треугольники не нужны)
				if (i > 0) m.idx.insert(m.idx.end(), { a, cc, b });
				if (i < rings - 1) m.idx.insert(m.idx.end(), { b, cc, d });
			}
		st.fruits++;
	}

	// VP1: колец и граней объёмного плода — по LOD и размеру (мелкий плод — грубее: вблизи он всё равно в пару десятков
	// пикселей); LOD 1 — восьмигранник
	void fruit_res(int &rings, int &segs) const {
		const float dia = p.fruit_size * std::max(0.1f, p.fruit_scale);
		const float asp = std::max(0.3f, p.fruit_aspect);
		if (p.lod == 0) {
			segs = std::max(5, std::min(8, (int)std::lround(dia * 100.0f)));
			rings = std::max(3, std::min(6, (int)std::lround(segs * 0.45f * std::sqrt(asp))));
		} else if (p.lod == 1) {
			segs = 4;
			rings = 2;
		} else {
			segs = 4;
			rings = 2;
		}
	}

	int fruit_tris() const {
		if (p.fruit_type == 7) return p.lod == 0 ? 120 : 36;
		if (p.fruit_type == 6) {
			const int nr = p.lod == 0 ? 70 : (p.lod == 1 ? 28 : 12);
			return nr * (p.lod < 2 ? 6 : 4);
		}
		if (p.fruit_type == 5) return 4;
		int rings, segs;
		fruit_res(rings, segs);
		return 2 * segs * (rings - 1);
	}

	void grow(const Stem &s) {
		std::vector<V3> P, D;
		std::vector<float> R;
		// F4: случайность побега — своя (от зерна): ось, листья, ветви — каждое своим потоком, одинаково на всех LOD
		rng = Rng(s.seed);
		centerline(s, P, D, R);
		tube(s, P, D, R);
		// чужие толстые побеги для обхода — только ствол и главные ветви (на всех LOD одинаково: обход у мелких
		// зависел от шага сетки — ветви на LOD расходились)
		if (!s.root && s.level <= 1) add_stem_segs(s.id, P, R);
		st.stems[std::min(3, s.level)]++;
		// оси побегов — для коллизии (ствол, главные ветви, всё толще 1.2 см)
		if (!s.root && !R.empty() && (s.level <= 1 || R[0] > 0.012f)) {
			std::vector<float> line;
			for (size_t i = 0; i < P.size(); i++) line.insert(line.end(), { P[i].x, P[i].y, P[i].z, R[i] });
			st.limb_lines.push_back(line);
		}
		// трутовики на стволе и толстых ветвях (трухлявое, старое)
		if (fungi_k > 0.0f && s.level <= 1 && !s.stub && s.r0 > 0.04f && p.lod < 2) {
			const float nf = fungi_k * s.length * (s.level == 0 ? 0.5f : 0.2f);
			int n = (int)nf;
			if (xrng.uni() < nf - n) n++;
			for (int i = 0; i < n; i++) {
				const float tt = s.level == 0 ? xrng.range(0.04f, 0.55f) : xrng.range(0.1f, 0.7f);
				const float f = clampf(tt, 0.0f, 1.0f) * (P.size() - 1);
				const int k = std::min((int)P.size() - 2, (int)f);
				const float u = f - k;
				const V3 pos = P[k] * (1 - u) + P[k + 1] * u, dir = norm(D[k] * (1 - u) + D[k + 1] * u);
				const float r = R[k] * (1 - u) + R[k + 1] * u;
				const V3 perp0 = norm(cross(dir, std::fabs(dir.y) > 0.95f ? V3(1, 0, 0) : V3(0, 1, 0)));
				const V3 perp = rot(perp0, dir, xrng.uni() * 6.28f);
				const float size = clampf(r * 0.6f, 0.07f, 0.3f) * xrng.range(0.75f, 1.2f);
				const int tiers = 1 + (int)(xrng.uni() * 3.0f);
				for (int q = 0; q < tiers; q++)
					fungus(s, pos + perp * (r * 0.95f) + V3(0, 1, 0) * (q * size * 0.7f), perp, size * (1.0f - 0.2f * q));
			}
		}
		if (s.dead) st.dead++;
		auto at = [&](float t, V3 &pos, V3 &dir, float &r) {
			const float f = clampf(t, 0.0f, 1.0f) * (P.size() - 1);
			const int i = std::min((int)P.size() - 2, (int)f);
			const float u = f - i;
			pos = P[i] * (1 - u) + P[i + 1] * u;
			dir = norm(D[i] * (1 - u) + D[i + 1] * u);
			r = R[i] * (1 - u) + R[i + 1] * u;
		};
		// листья
		rng = Rng(hseed(s.seed, 0x1EAFu));
		const bool leafy_level = s.level >= std::max(1, levels - p.leaf_levels + 1) || (levels <= 1 && s.level == 0 && age < 0.15f);
		if (p.leaf_type > 0 && leafy_level && !s.dead && !s.stub) {
			const float n_leaf = p.leaf_density / std::max(1.0f, p.leaf_cluster) * s.length * leaf_k;
			int n = (int)n_leaf;
			if (rng.uni() < n_leaf - n) n++;
			if (p.count_only) {
				// счёт (подбор бюджета): число карточек и их треугольников без расстановки (быстро при густой листве)
				st.leaves += n;
				st.tris_leaves += n * (p.leaf_type == 2 || (p.lod == 0 && p.leaf_fold > 1e-4f) ? 4 : 2);
				n = 0;
			}
			for (int i = 0; i < n; i++) {
				const float u = rng.uni();
				const float t = p.leaf_start + (1.0f - p.leaf_start) * (1.0f - std::pow(1.0f - u, std::max(0.2f, p.leaf_tip_bias)));
				V3 pos, dir;
				float r;
				at(t, pos, dir, r);
				leaf(s, pos, dir, t);
			}
		}
		if (leafy_level && !s.dead && !s.stub && bloom_k > 0.0f) {
			auto place = [&](float density, float start, int kind) {
				const float nf = density * s.length * bloom_k;
				int n = (int)nf;
				if (orng.uni() < nf - n) n++;
				if (p.count_only && !(kind == 0 && p.flower_type == 2)) {
					// счёт: без расстановки (цветы-карточки, плоды)
					if (kind == 0) {
						st.flowers += n;
						st.tris_flowers += n * (std::fabs(p.flower_up) > 0.5f ? 4 : 2);
					} else {
						st.fruits += n;
						st.tris_fruits += n * fruit_tris();
					}
					return;
				}
				for (int i = 0; i < n; i++) {
					const float u = orng.uni();
					const float t = start + (1.0f - start) * (1.0f - std::pow(1.0f - u, 1.6f));
					V3 pos, dir;
					float r;
					at(t, pos, dir, r);
					// предохранитель: бюджеты задаёт вызывающий, но сетка не должна разрастись до гигабайт
					if (kind == 0 && st.flowers >= 60000) return;
					if (kind == 1 && st.fruits >= 20000) return;
					if (kind == 0) flower(s, pos, dir, t);
					else fruit(s, pos, dir, t);
				}
			};
			if (p.flower_type > 0 && flowers) place(p.flower_density, p.flower_start, 0);
			// VP1: на дальнем LOD у деревьев и кустов плодов нет (меньше пикселя; цвет кроны — листва и цветы)
			if (p.fruit_type > 0 && fruits && !(p.lod >= 2 && p.form == 0)) place(p.fruit_density, p.fruit_start, 1);
		}
		if (s.level >= levels || s.stub) return;
		rng = Rng(hseed(s.seed, 0xC41Du));
		uint32_t child_no = 0;
		const PlantLevel &L = p.lv[s.level + 1];
		const float age_irr = p.old_irregular * smooth01(0.6f, 1.0f, age);
		auto child = [&](float t, float azim, float len_k, bool stub) {
			const uint32_t cseed = hseed(s.seed, ++child_no);
			V3 pos, dir;
			float r;
			at(t, pos, dir, r);
			const float ang = (L.angle + (L.angle_end - L.angle) * t + rng.sym(L.angle_var * (1.0f + age_irr))) * PI_P / 180.0f;
			const V3 perp0 = norm(cross(dir, std::fabs(dir.y) > 0.95f ? V3(1, 0, 0) : V3(0, 1, 0)));
			const V3 perp = rot(perp0, dir, azim);
			Stem c;
			c.level = s.level + 1;
			c.dir = norm(dir * std::cos(ang) + perp * std::sin(ang));
			float clen;
			if (s.level == 0) {
				const float cc = (pos.y / std::max(0.1f, H) - cb) / std::max(0.05f, 1.0f - cb);
				float env = envelope(p.shape, cc);
				if (p.shape_young >= 0) env = envelope(p.shape_young, cc) + (env - envelope(p.shape_young, cc)) * smooth01(0.3f, 0.75f, age);
				clen = L.length * H * env;
			} else {
				clen = L.length * (s.length - 0.6f * t * s.length) + 0.15f * L.length * s.length;
			}
			clen *= std::max(0.15f, 1.0f + rng.sym(L.length_var)) * len_k;
			c.length = std::max(0.02f, clen);
			c.r0 = std::min(r * 0.85f, std::max(0.0012f, r * L.radius * std::sqrt(clampf(c.length / std::max(0.05f, s.length), 0.02f, 1.0f))));
			c.base = pos - c.dir * (r * 0.7f);   // основание — внутри родителя
			c.parent_len = s.length;
			c.id = ++stem_counter;
			c.parent = s.id;
			c.gparent = s.parent;
			c.seed = cseed;
			c.pkey = s.seed;
			c.t_par = t;
			c.par_pos = pos;
			c.par_dir = dir;
			c.par_r = stub ? 0.0f : r;
			c.stub = stub;
			c.broom = s.broom || (s.level == 0 && broom_t > 0.0f && std::fabs(t * s.length + s.base.y - broom_t * H) < 0.5f && !stub);
			if (c.broom && s.level == 0) broom_t = -1.0f;   // одна метла
			if (s.broom) {
				c.length *= 0.35f;
				c.r0 = std::max(c.r0, 0.004f);
			}
			c.dead = s.dead || stub || rng.uni() < dead_p * (s.level == 0 ? (0.4f + 0.6f * (1.0f - t)) : 0.6f);
			if (kill > 0.0f && !stub) {
				if (p.death == 1) {
					// сгоревшее: тонкие ветви сгорели, оставшиеся короче
					if (c.level >= 2 && rng.uni() < kill * 0.55f) return;
					if (c.level >= 2) c.length *= 1.0f - 0.35f * kill;
				} else if (p.death == 2) {
					// трухлявое: ветви опали, от толстых — обломки
					if (c.level >= 2 && rng.uni() < kill * 0.6f) return;
					if (c.level == 1 && rng.uni() < kill * 0.4f) {
						c.length *= rng.range(0.06f, 0.2f);
						c.stub = true;
						c.dead = true;
					}
				}
			}
			if (s.level == 0) {
				c.main_pivot = c.base;
				c.main_len = c.length;
				c.phase = rng.uni();
				// появляется, когда ствол уже дорос до этого места (иначе ветка висит в воздухе)
				c.birth = clampf(std::max(0.05f + 0.7f * (pos.y / std::max(0.1f, H)), s.birth + 0.12f * t + 0.03f), 0.0f, 0.9f);
			} else {
				c.main_pivot = s.main_pivot;
				c.main_len = s.main_len;
				c.phase = s.phase;
				c.birth = std::min(0.95f, s.birth + 0.12f + 0.08f * t);
			}
			// обломанный конец (старость, сухость)
			if (!stub && rng.uni() < broken_p * (c.level == 1 ? 1.0f : 0.5f)) c.length *= rng.range(0.3f, 0.7f);
			const float keep_r = rng.uni();   // всегда (число вызовов — одно на всех LOD)
			if (c.level == levels && keep_r > twig_keep) return;
			const Rng keep = rng;
			grow(c);
			rng = keep;
		};
		if (s.level == 0 && s.leader == 0 && split_t > 0.0f) {
			// развилка: ствол кончается на split_t, дальше 2–3 вершины (у ветлы, старой березы, дуба)
			V3 pos, dir;
			float r;
			at(split_t, pos, dir, r);
			const int k0 = 2 + (rng.uni() < 0.35f ? 1 : 0);
			const int k = fork_k > 0 ? fork_k : k0;
			const float az0 = rng.uni() * 6.28f;
			for (int j = 0; j < k; j++) {
				Stem c = s;
				c.leader = j + 1;
				c.id = ++stem_counter;
				c.parent = s.id;
				c.gparent = s.parent;
				c.birth = std::min(0.9f, s.birth + 0.12f * split_t + 0.02f);
				c.hol_d = 0.0f;
				c.bur_k = 0.0f;
				const V3 perp0 = norm(cross(dir, std::fabs(dir.y) > 0.95f ? V3(1, 0, 0) : V3(0, 1, 0)));
				const V3 perp = rot(perp0, dir, az0 + 6.28f * j / k + rng.sym(0.4f));
				const float ang = (stem_spread ? rng.range(9.0f, 24.0f) : rng.range(18.0f, 34.0f)) * PI_P / 180.0f;
				c.dir = norm(dir * std::cos(ang) + perp * std::sin(ang));
				c.base = pos - c.dir * (r * 0.3f);
				c.length = leader_len * rng.range(0.85f, 1.0f);
				c.r0 = r * rng.range(0.62f, 0.75f);
				c.taper_k = 1.0f;
				c.seed = hseed(s.seed, 1000u + j);
				c.pkey = s.seed;
				c.t_par = split_t;
				const Rng keep = rng;
				grow(c);
				rng = keep;
			}
		}
		if (s.level == 0) {
			const float ta = s.leader == 0 ? cb : std::max(0.0f, (cb * H - s.base.y) / std::max(0.1f, s.length));
			const float tb = (s.leader == 0 && split_t > 0.0f) ? split_t : 0.985f;
			const float crown_len = std::max(0.05f, (tb - ta) * s.length);
			if (L.whorl > 0.5f) {
				const float step = std::max(0.08f, L.whorl_step * (0.35f + 0.65f * smooth01(0.0f, 0.5f, age)));
				float off = rng.uni() * 6.28f;
				for (float t = tb; t >= ta; t -= step / s.length) {
					const int k = std::max(1, (int)std::lround(L.whorl + rng.sym(1.2f)));
					off += 0.7f + rng.sym(0.4f);
					for (int j = 0; j < k; j++) child(t + rng.sym(0.01f), off + 6.28f * j / k + rng.sym(0.3f), 1.0f, false);
				}
			} else {
				const int n = std::max(1, (int)std::lround(L.count * crown_len));
				float azim = rng.uni() * 6.28f;
				for (int i = 0; i < n; i++) {
					const float t = ta + (tb - ta) * ((i + 0.5f + rng.sym(0.35f)) / n);
					azim += L.rotate * PI_P / 180.0f + rng.sym(0.3f);
					child(t, azim, 1.0f, false);
				}
			}
			// очищенный ствол ниже кроны — сучки (старше — больше)
			if (p.prune > 0 && age > 0.3f && s.leader == 0) {
				const float t0 = 0.12f, t1 = cb;
				const int n = (int)std::lround(L.count * 0.35f * p.prune * (t1 - t0) * s.length * smooth01(0.3f, 0.8f, age));
				for (int i = 0; i < n; i++) child(rng.range(t0, t1), rng.uni() * 6.28f, p.stub_len, true);
			}
		} else {
			const float ta = L.start, tb = 0.97f;
			const int n = std::max(0, (int)std::lround(L.count * s.length * (tb - ta) * (s.broom ? 5.0f : 1.0f)));
			float azim = rng.uni() * 6.28f;
			for (int i = 0; i < n; i++) {
				const float t = ta + (tb - ta) * ((i + 0.5f + rng.sym(0.4f)) / std::max(1, n));
				azim += L.rotate * PI_P / 180.0f + rng.sym(0.4f);
				child(t, azim, 1.0f, false);
			}
		}
	}

	// FL5: трава — пучок лент от земли (+ стебли с листьями и соцветием). Ленты — в листве (атлас «лента»), стебли — в коре.
	void herb() {
		age = clampf(p.age, 0.0f, 1.0f);
		vit = clampf(p.vitality, 0.0f, 1.0f);
		const float gk = std::max(0.3f, p.growth_k);
		const float g = (1.0f - std::exp(-gk * age)) / (1.0f - std::exp(-gk));
		const float gs = std::max(0.05f, g) * (1.0f + rng.sym(p.height_var));
		H = std::max(0.05f, p.height * gs);
		const float lk = p.lod == 0 ? 1.0f : (p.lod == 1 ? 0.55f : 0.28f);
		const int nb = std::max(3, (int)std::lround(p.herb_blades * lk * (0.5f + 0.5f * age)));
		const float wk = 1.0f / std::sqrt(lk);
		const int segs_n = p.lod == 0 ? 6 : (p.lod == 1 ? 3 : 2);
		const int var = std::max(1, std::min(4, p.leaf_variants));
		float reach = 0.0f, top = 0.0f;
		for (int b = 0; b < nb; b++) {
			const float az = rng.uni() * 6.2831853f;
			const V3 out(std::cos(az), 0.0f, std::sin(az));
			const float rr = p.herb_spread * std::sqrt(rng.uni());
			V3 x = out * rr + V3(0, b * 0.0015f * (1.0f - p.herb_tilt_var), 0);   // лежащие листья — не друг в друге
			const float tilt = p.herb_tilt * PI_P / 180.0f * (1.0f - p.herb_tilt_var + p.herb_tilt_var * std::sqrt(rng.uni()));
			V3 dir = norm(V3(0, 1, 0) * std::cos(tilt) + out * std::sin(tilt));
			const float L = std::max(0.02f, p.herb_len * gs * (1.0f + rng.sym(p.herb_len_var)));
			const float w = p.herb_width * (0.7f + 0.6f * rng.uni()) * wk * (0.6f + 0.4f * age);
			const float tw = rng.sym(p.herb_twist) * PI_P / 180.0f;
			V3 side = rot(norm(cross(dir, out) + V3(1e-4f, 0, 0)), dir, tw);
			const int vi = (int)(rng.next() % (uint32_t)var);
			const float u0 = (vi % 2) * 0.5f, v0 = (vi / 2) * 0.5f;
			// старые ленты у основания сухие; при малой жизненности — больше сухих
			float health = clampf(vit + rng.sym(0.2f) * (1.0f - vit) + rng.sym(0.06f), 0.0f, 1.0f);
			if (rng.uni() < 0.08f + 0.3f * (1.0f - vit)) health *= 0.3f;
			const float phase = rng.uni();
			const float col0[4] = { 1.0f, phase, health, 1.0f };
			const size_t b0 = leaves.verts();
			const float step = L / segs_n;
			const float bend = p.herb_curve * PI_P / 180.0f / segs_n * (0.6f + 0.8f * rng.uni());
			const V3 base = x;
			// VP10c: широкие травы (вайи, широкие листья) на LOD 0 — сечение «галочкой»: середина (стержень) ниже краёв
			// на fold · ширины, нормали половин наклонены к середине. У плоской ленты граница «видна нижняя сторона /
			// видна верхняя» на перегибе — прямая поперёк всей вайи; у сложенной — своя у каждой половины.
			const float fold = p.lod == 0 ? std::max(0.0f, p.herb_fold) : 0.0f;
			const bool folded = fold > 1e-4f;
			const float ftilt = std::atan(fold * 2.0f);
			V3 prev_n(0, 1, 0);
			for (int k = 0; k <= segs_n; k++) {
				const float t = (float)k / segs_n;
				const float ww = w * (1.0f - 0.25f * t);
				V3 nn = norm(cross(side, dir));
				// нормаль одной стороны ленты по всей длине: у основания — вверх, дальше — без скачка к соседнему ряду.
				// VP10c: раньше «вверх» выбиралась в каждом ряду — где лента проходит вертикаль (вайя, травинка), нормаль
				// переворачивалась на другую сторону посреди ленты: прямая граница света поперёк (разбор F7, 04.11)
				if (k == 0 ? nn.y < 0.0f : dot(nn, prev_n) < 0.0f) nn = nn * -1.0f;
				prev_n = nn;
				cur_tan = side;
				float col[4] = { col0[0], col0[1], col0[2], 0.45f + 0.55f * t };
				if (!p.count_only) {
					const float vv = v0 + 0.5f - 0.5f * t;
					if (folded) {
						const V3 nl = norm(nn * std::cos(ftilt) + side * std::sin(ftilt));    // левая половина — к середине
						const V3 nr = norm(nn * std::cos(ftilt) - side * std::sin(ftilt));
						push(leaves, x - side * (ww * 0.5f), nl, u0, vv, t, 0.04f, col, V3(0, 0, 0), L, base, 0.0f);
						push(leaves, x - nn * (fold * ww), nn, u0 + 0.25f, vv, t, 0.04f, col, V3(0, 0, 0), L, base, 0.0f);
						push(leaves, x + side * (ww * 0.5f), nr, u0 + 0.5f, vv, t, 0.04f, col, V3(0, 0, 0), L, base, 0.0f);
					} else {
						push(leaves, x - side * (ww * 0.5f), nn, u0, vv, t, 0.04f, col, V3(0, 0, 0), L, base, 0.0f);
						push(leaves, x + side * (ww * 0.5f), nn, u0 + 0.5f, vv, t, 0.04f, col, V3(0, 0, 0), L, base, 0.0f);
					}
				}
				if (k == segs_n) break;
				x = x + dir * step;
				// изгиб наружу и провисание к концу
				const V3 ax = norm(cross(dir, out) + V3(1e-4f, 0, 0));
				dir = norm(rot(dir, ax, -bend));
				dir = norm(dir + V3(0, -1, 0) * (p.herb_droop * t * 1.5f / segs_n));
				reach = std::max(reach, std::sqrt(x.x * x.x + x.z * x.z));
				top = std::max(top, x.y);
			}
			if (!p.count_only) {
				for (int k = 0; k < segs_n; k++) {
					if (folded) {
						// ряд: 0 — левый край, 1 — середина, 2 — правый; следующий ряд — +3; две полосы, обход как у плоской
						const int32_t a = (int32_t)(b0 + k * 3);
						leaves.idx.insert(leaves.idx.end(), { a, a + 3, a + 1, a + 1, a + 3, a + 4,
							a + 1, a + 4, a + 2, a + 2, a + 4, a + 5 });
					} else {
						const int32_t a0 = (int32_t)(b0 + k * 2);
						leaves.idx.insert(leaves.idx.end(), { a0, a0 + 2, a0 + 1, a0 + 1, a0 + 2, a0 + 3 });
					}
				}
			}
			st.leaves++;
		}
		// стебли: тонкая трубка с узлами, листья по узлам (в два ряда — leaf_ranks), соцветие на верху
		const int ns = std::max(0, (int)std::lround(p.herb_stems * (0.3f + 0.7f * age) * (p.lod == 2 ? 0.6f : 1.0f)));
		for (int si = 0; si < ns; si++) {
			Stem s;
			s.level = 0;
			const float az = rng.uni() * 6.2831853f;
			const V3 out(std::cos(az), 0.0f, std::sin(az));
			s.base = out * (p.herb_spread * 0.7f * std::sqrt(rng.uni())) + V3(0, -0.02f, 0);
			const float tl = rng.uni() * p.herb_stem_tilt * PI_P / 180.0f;
			s.dir = norm(V3(0, 1, 0) * std::cos(tl) + out * std::sin(tl));
			s.length = std::max(0.05f, p.herb_stem_h * gs * (1.0f + rng.sym(p.herb_stem_var)));
			s.r0 = std::max(0.0012f, p.herb_stem_r * (0.7f + 0.3f * age));
			s.main_pivot = s.base;
			s.main_len = s.length;
			s.phase = rng.uni();
			s.id = ++stem_counter;
			s.dead = vit < 0.05f;
			s.taper_k = 0.5f;
			std::vector<V3> P, D;
			std::vector<float> R;
			const int n = std::max(3, (int)std::ceil(s.length / (p.node_step > 0.0f && p.lod == 0 ? p.node_step / 8.0f : 0.15f)));
			V3 x = s.base, d = s.dir;
			const float sag = rng.range(0.02f, 0.08f);
			for (int k = 0; k <= n; k++) {
				const float t = (float)k / n;
				P.push_back(x);
				D.push_back(d);
				float r = s.r0 * (1.0f - 0.45f * t);
				if (p.node_step > 0.0f && p.lod == 0) {
					const float ph = t * s.length / p.node_step;
					const float dn = std::fabs(ph - std::round(ph)) * p.node_step;
					const float wn = p.node_step * 0.07f + 0.002f;
					if (std::round(ph) >= 1.0f) r *= 1.0f + p.node_bulge * std::exp(-(dn * dn) / (wn * wn));
				}
				R.push_back(r);
				if (k == n) break;
				x = x + d * (s.length / n);
				d = norm(d + out * (sag / n) + V3(0, -sag * t / n, 0));
			}
			if (!p.count_only) tube(s, P, D, R);
			top = std::max(top, P.back().y);
			// листья по стеблю: у основания каждого узла (или равномерно)
			if (p.leaf_type > 0 && p.leaf_density > 0.0f) {
				const int nl = std::max(1, (int)std::lround(p.leaf_density * s.length * (p.lod == 0 ? 1.0f : 0.6f)));
				for (int q = 0; q < nl; q++) {
					const float t = p.leaf_start + (0.92f - p.leaf_start) * (q + 0.5f) / nl;
					const int k = std::min(n - 1, (int)(t * n));
					leaf(s, P[k], D[k], t);
				}
			}
			if (p.fruit_type > 0 && fruits && age > 0.2f) fruit(s, P.back(), D.back(), 1.0f);
			if (p.flower_type > 0 && flowers && age > 0.2f) {
				flower(s, P.back(), D.back(), 1.0f);
				// боковые цветоножки сверху стебля: тонкая трубка и головка на конце (василёк, ромашка, иван-чай)
				for (int hi = 1; hi < std::max(1, p.herb_heads); hi++) {
					const float tt = rng.range(0.55f, 0.9f);
					const int k = std::min(n - 1, (int)(tt * n));
					const float az = rng.uni() * 6.2831853f;
					const V3 dd = D[k];
					const V3 pr = norm(cross(dd, std::fabs(dd.y) > 0.95f ? V3(1, 0, 0) : V3(0, 1, 0)));
					const V3 side = rot(pr, dd, az);
					Stem ps = s;
					ps.id = ++stem_counter;
					ps.base = P[k];
					ps.dir = norm(dd * 0.6f + side * 0.8f);
					ps.length = s.length * rng.range(0.15f, 0.3f);
					ps.r0 = std::max(0.0008f, R[k] * 0.55f);
					std::vector<V3> P2, D2;
					std::vector<float> R2;
					V3 x2 = ps.base, d2 = ps.dir;
					for (int q = 0; q <= 4; q++) {
						P2.push_back(x2);
						D2.push_back(d2);
						R2.push_back(ps.r0 * (1.0f - 0.3f * q / 4.0f));
						if (q == 4) break;
						x2 = x2 + d2 * (ps.length / 4);
						d2 = norm(d2 + V3(0, 0.35f, 0));
					}
					if (!p.count_only) tube(ps, P2, D2, R2);
					flower(ps, P2.back(), D2.back(), 1.0f);
				}
			}
		}
		st.height = std::max(top, 0.05f);
		st.crown_radius = std::max(reach, p.herb_spread);
		st.crown_base = 0.0f;
		st.trunk_radius = p.herb_stem_r;
	}

	void run() {
		age = clampf(p.age, 0.0f, 1.0f);
		vit = clampf(p.vitality, 0.0f, 1.0f);
		const float gk = std::max(0.3f, p.growth_k);
		const float g = (1.0f - std::exp(-gk * age)) / (1.0f - std::exp(-gk));
		H = std::max(0.25f, p.height * (1.0f + rng.sym(p.height_var)) * std::max(0.02f, g));
		R0 = std::max(0.004f, p.radius * H * (0.75f + 0.5f * age));
		// мутация — своё зерно: редкое отклонение от обычного роста
		Rng mrng(p.seed * 3266489917u + 668265263u);
		mut = p.mutation_force >= 0 ? p.mutation_force : (mrng.uni() < p.mutation ? 1 + (int)(mrng.uni() * 6.999f) : 0);
		if (age < 0.15f && mut != 7) mut = 0;   // у ростка не видно
		st.mutation = mut;
		if (mut == 2) {
			wig_mul = 3.0f;
			freq_mul = 1.6f;
		} else if (mut == 3) {
			up_bias = 0.32f;
		} else if (mut == 6) {
			H *= 0.55f;
			R0 *= 0.8f;
		}
		cb = p.crown_base_young + (p.crown_base - p.crown_base_young) * smooth01(0.1f, 0.85f, age);
		levels = std::max(1, std::min(3, p.levels));
		if (age < 0.06f) levels = std::min(levels, 1);
		else if (age < 0.22f) levels = std::min(levels, 2);
		// VP1: побеги — те же на всех LOD (тонкие — без трубки по бюджету коры): листва дальних LOD — по тому же
		// скелету, что у LOD 0 (иначе низ кроны пустел: у коротких нижних ветвей дочерних не оставалось)
		// VP1: листвы на всех LOD столько же (по площади): бюджет LOD — карточки крупнее и реже, а не крона реже
		leaf_k = smooth01(0.12f, 0.7f, vit);
		dead_p = p.dead_branches * smooth01(0.4f, 1.0f, age) + (1.0f - vit) * 0.75f;
		twig_keep = clampf(0.25f + vit * 1.2f, 0.0f, 1.0f);
		broken_p = p.old_irregular * 0.35f * smooth01(0.7f, 1.0f, age) + (1.0f - vit) * 0.5f;
		kill = p.death > 0 ? 1.0f - smooth01(0.0f, 0.7f, vit) : 0.0f;
		if (p.death == 1) {
			twig_keep *= 1.0f - 0.9f * kill;
			broken_p += 0.5f * kill;
			char_h = kill > 0.0f ? 0.2f + 0.8f * kill : 0.0f;
		} else if (p.death == 2) {
			twig_keep *= 1.0f - 0.8f * kill;
			broken_p += 0.6f * kill;
			fungi_k = 2.5f * kill;
		}
		if (p.death != 1) fungi_k += p.old_irregular * 0.12f * smooth01(0.85f, 1.0f, age) * (1.0f - vit);
		bloom_k = smooth01(p.fruit_age, p.fruit_age + 0.15f, age) * smooth01(0.3f, 0.8f, vit);
		if (p.split > 0.0f && age > 0.3f && rng.uni() < p.split) split_t = clampf(p.split_at + rng.sym(0.08f), 0.15f, 0.85f);
		if (mut == 1) {
			split_t = mrng.range(0.25f, 0.55f);
			fork_k = 3;
		}
		if (p.stems > 1 && age > 0.12f) {
			// многоствольное: стволы от самой земли
			split_t = 0.04f;
			fork_k = std::min(6, p.stems);
			stem_spread = true;
		}
		if (mut == 4) broom_t = mrng.range(std::min(0.9f, cb + 0.05f), 0.92f);
		Stem t;
		t.level = 0;
		t.base = V3(0, -0.15f, 0);
		float lean = (p.lean + rng.sym(p.lean * 0.5f)) * PI_P / 180.0f;
		if (mut == 3) lean = mrng.range(55.0f, 72.0f) * PI_P / 180.0f;   // сабля: лёг и поднялся
		t.dir = rot(V3(0, 1, 0), norm(V3(rng.sym(1), 0, rng.sym(1))), lean);
		t.length = H + 0.15f;
		t.r0 = R0;
		t.main_pivot = V3(0, 0, 0);
		t.main_len = 0;
		t.phase = rng.uni();
		t.id = ++stem_counter;
		t.seed = trunk_key = hseed((uint32_t)p.seed, 0x7A0Cu);
		t.dead = vit < 0.05f;
		// мёртвое: обломанная вершина
		const float snag_p = p.death == 2 ? std::max(p.snag, 0.85f) : (p.death == 1 ? std::min(1.0f, p.snag + 0.25f) : p.snag);
		if (vit < 0.12f && rng.uni() < snag_p) {
			t.length *= p.death == 2 ? rng.range(0.3f, 0.7f) : rng.range(0.5f, 0.85f);
			st.snag = true;
			t.hol_top = p.death == 2 && p.lod < 2;
		}
		// на склоне комель уходит в землю с верхней стороны (нижний край — по самой низкой земле у ствола)
		float gmin = ground_at(0, 0);
		for (int k = 0; k < 8; k++) {
			const float a = 6.28f * k / 8;
			gmin = std::min(gmin, ground_at(std::cos(a) * R0 * 1.5f, std::sin(a) * R0 * 1.5f));
		}
		if (gmin < 0.0f) {
			t.base.y = gmin - 0.15f;
			t.length += -gmin;
		}
		st.height = t.length - 0.15f;
		st.crown_base = cb * H;
		st.trunk_radius = R0;
		if (split_t > 0.0f) {
			// ствол — до развилки, дальше вершины (их длина — остаток высоты)
			leader_len = t.length * (1.0f - split_t);
			t.taper_k = split_t * 0.8f;
			t.length *= split_t;
			split_t = 0.97f;
		}
		// дупло: у старых, у ослабленных и трухлявых чаще; у сгоревших — выгоревшая полость у комля
		const float hp = p.hollow * smooth01(0.45f, 0.95f, age) * (1.0f + (1.0f - vit)) * (p.death == 2 ? 1.0f + kill : 1.0f);
		if (hp > 0.0f && xrng.uni() < hp) {
			const float hm = xrng.range(1.0f, std::max(1.3f, std::min(cb * H, 0.45f * H)));
			const float ht = (hm - t.base.y) / std::max(0.1f, t.length);
			if (ht < 0.85f && R0 > 0.05f) {
				t.hol_t = ht;
				t.hol_a = xrng.uni() * 6.28f;
				t.hol_ha = clampf(p.hollow_size * PI_P, 0.25f, 1.2f);
				t.hol_hh = R0 * p.hollow_size * 2.6f * xrng.range(0.8f, 1.25f) / std::max(0.1f, t.length);
				t.hol_d = 0.8f;
				st.hollows++;
			}
		}
		if (mut == 5) {
			t.bur_t = mrng.range(0.08f, 0.35f) * H / std::max(0.1f, t.length);
			t.bur_a = mrng.uni() * 6.28f;
			t.bur_ha = mrng.range(0.6f, 1.2f);
			t.bur_hh = R0 * mrng.range(1.4f, 2.4f) / std::max(0.1f, t.length);
			t.bur_k = mrng.range(0.35f, 0.6f);
			if (t.bur_t > 0.9f) t.bur_k = 0.0f;
		}
		if (t.hol_d <= 0.0f && p.death == 1 && kill > 0.3f && R0 > 0.05f && xrng.uni() < 0.75f) {
			t.hol_t = (0.55f - t.base.y) / std::max(0.1f, t.length);
			t.hol_a = xrng.uni() * 6.28f;
			t.hol_ha = 0.8f;
			t.hol_hh = 0.6f / std::max(0.1f, t.length);
			t.hol_d = 0.55f;
			st.hollows++;
		}
		grow(t);
		roots(t.dead);
		// затенение листвы в кроне: ближе к оси на своей высоте — темнее
		float rmax[12] = {};
		for (const V3 &q : leaf_pos) {
			const int b = std::min(11, std::max(0, (int)(q.y / std::max(0.1f, H) * 12.0f)));
			rmax[b] = std::max(rmax[b], std::sqrt(q.x * q.x + q.z * q.z));
		}
		float crown_r = 0;
		for (float v : rmax) crown_r = std::max(crown_r, v);
		st.crown_radius = crown_r;
		for (size_t ti = 0; ti < tuft_leaf.size(); ti++) {
			const size_t li = tuft_leaf[ti];
			if (li >= leaf_pos.size()) continue;
			const V3 &q = leaf_pos[li];
			const int b = std::min(11, std::max(0, (int)(q.y / std::max(0.1f, H) * 12.0f)));
			const float rr = std::max(0.05f, std::max(rmax[b], 0.3f * crown_r));
			const float dd = std::sqrt(q.x * q.x + q.z * q.z) / rr;
			const float top = smooth01(0.6f, 1.0f, q.y / std::max(0.1f, H));
			st.tufts[ti * 21 + 19] = clampf(0.3f + 0.7f * std::max(dd, top), 0.25f, 1.0f);
		}
		for (size_t i = 0; i < leaf_pos.size(); i++) {
			const V3 &q = leaf_pos[i];
			const int b = std::min(11, std::max(0, (int)(q.y / std::max(0.1f, H) * 12.0f)));
			const float rr = std::max(0.05f, std::max(rmax[b], 0.3f * crown_r));
			const float dd = std::sqrt(q.x * q.x + q.z * q.z) / rr;
			const float top = smooth01(0.6f, 1.0f, q.y / std::max(0.1f, H));
			const float ao = clampf(0.3f + 0.7f * std::max(dd, top), 0.25f, 1.0f);
			const size_t nv = leaf_nv[i];
			for (size_t q4 = 0; q4 < nv; q4++) leaves.col[(leaf_v0[i] + q4) * 4 + 3] = ao;
			// нормали листьев — наружу от оси кроны (мягкий свет кроны, а не плоские карточки)
			const V3 out = norm(V3(q.x, (q.y - H * (0.5f + 0.5f * cb)) * 0.6f, q.z));
			for (size_t q4 = 0; q4 < nv; q4++) {
				float *n = &leaves.nrm[(leaf_v0[i] + q4) * 3];
				const V3 nn = norm(V3(n[0], n[1], n[2]) * 0.45f + out * 0.55f + V3(0, 0.15f, 0));
				n[0] = nn.x;
				n[1] = nn.y;
				n[2] = nn.z;
			}
		}
	}
};

} // namespace

// VP1: радиусы ступеней коры под бюджет (журнал цен трубок): сначала ступень 2 у всех побегов толще gr (тоньше gr на
// этом LOD почти не видно; не влезает — без трубки и часть толще), затем толстые — к ступени 1, тонкие (тоньше gr) —
// обратно трубками, толстые — к ступени 0. → out: толще out[0] — ступень 0, out[1] — 1, out[2] — 2, тоньше — без трубки.
static void pick_bark(std::vector<Gen::StemCost> &log, int budget, int lod, float out[3]) {
	out[0] = out[1] = out[2] = 0.0f;
	float fixed = 0.0f;
	std::vector<const Gen::StemCost *> v;
	for (const auto &c : log) {
		if (c.keep) fixed += c.c[0];
		else v.push_back(&c);
	}
	std::sort(v.begin(), v.end(), [](const Gen::StemCost *a, const Gen::StemCost *b) { return a->r0 > b->r0; });
	const size_t n = v.size();
	std::vector<double> P0(n + 1, 0.0), P1(n + 1, 0.0), P2(n + 1, 0.0);
	for (size_t i = 0; i < n; i++) {
		P0[i + 1] = P0[i] + v[i]->c[0];
		P1[i + 1] = P1[i] + v[i]->c[1];
		P2[i + 1] = P2[i] + v[i]->c[2];
	}
	const double B = budget;
	if (fixed + P0[n] <= B) return;   // всё — ступенью 0
	auto cost = [&](size_t i0, size_t i1, size_t i2) { return fixed + P0[i0] + (P1[i1] - P1[i0]) + (P2[i2] - P2[i1]); };
	const float gr = lod == 0 ? 0.0035f : (lod == 1 ? 0.012f : 0.035f);
	size_t g = 0;
	while (g < n && v[g]->r0 >= gr) g++;
	size_t i0 = 0, i1 = 0, i2 = g;
	while (i2 > 0 && cost(0, 0, i2) > B) i2--;
	if (i2 == g) {
		while (i1 < i2 && cost(0, i1 + 1, i2) <= B) i1++;
		while (i2 < n && cost(0, i1, i2 + 1) <= B) i2++;
		while (i0 < i1 && cost(i0 + 1, i1, i2) <= B) i0++;
	}
	auto thr = [&](size_t i) { return i >= n ? 0.0f : v[i]->r0 * 1.0001f + 1e-7f; };
	out[0] = thr(i0);
	out[1] = thr(i1);
	out[2] = thr(i2);
}

static void finish_stats(PlantMesh &bark, PlantMesh &leaves, PlantMesh &flowers, PlantMesh &fruits, PlantStats &st) {
	st.tris_bark = (int)(bark.idx.size() / 3);
	st.tris_leaves = (int)(leaves.idx.size() / 3);
	st.tris_flowers = (int)(flowers.idx.size() / 3);
	st.tris_fruits = (int)(fruits.idx.size() / 3);
}

void plant_generate(const PlantParams &p, PlantMesh &bark, PlantMesh &leaves, PlantMesh &flowers, PlantMesh &fruits,
		PlantStats &st) {
	bark = PlantMesh();
	leaves = PlantMesh();
	flowers = PlantMesh();
	fruits = PlantMesh();
	st = PlantStats();
	float br[3] = { 0.0f, 0.0f, 0.0f };
	const bool budget = p.form == 0 && p.bark_budget > 0;
	if (budget && p.bark_r[0] >= 0.0f) {
		for (int i = 0; i < 3; i++) br[i] = std::max(0.0f, p.bark_r[i]);
	} else if (budget) {
		// подбор: счёт побегов с ценами трубок (без сетки), потом — радиусы ступеней
		PlantParams q = p;
		q.count_only = true;
		q.skeleton = false;
		q.needle_tufts = false;
		PlantMesh b2, l2, f2, r2;
		PlantStats s2;
		std::vector<Gen::StemCost> log;
		Gen g0(q, b2, l2, s2);
		g0.flowers = &f2;
		g0.fruits = &r2;
		g0.cost_log = &log;
		g0.run();
		pick_bark(log, p.bark_budget, p.lod, br);
		if (p.count_only) {
			// счёт с бюджетом: те же побеги — цены по выбранным ступеням без второго прохода
			st = s2;
			st.tris_bark = 0;
			st.ghosts = 0;
			st.ghost_area = 0.0f;
			for (const auto &c : log) {
				Gen::StemCost cc = c;
				const int t = c.keep ? 0 : (c.r0 >= br[0] ? 0 : (c.r0 >= br[1] ? 1 : 2));
				if (!c.keep && c.r0 < br[2]) {
					st.ghosts++;
					st.ghost_area += c.area;
				} else st.tris_bark += (int)cc.c[t];
			}
			for (int i = 0; i < 3; i++) st.bark_r[i] = br[i];
			return;
		}
	}
	Gen g(p, bark, leaves, st);
	g.flowers = &flowers;
	g.fruits = &fruits;
	for (int i = 0; i < 3; i++) g.tess_r[i] = br[i];
	if (p.form == 1) g.herb();
	else g.run();
	for (int i = 0; i < 3; i++) st.bark_r[i] = br[i];
	if (!p.count_only) finish_stats(bark, leaves, flowers, fruits, st);
}

std::vector<uint8_t> plant_needle_card(int w, int h, int needles, float spread, int sprays, const float rgb[3], uint32_t seed) {
	w = std::max(8, w);
	h = std::max(8, h);
	std::vector<float> a((size_t)w * h, 0.0f), c((size_t)w * h * 3, 0.0f);
	Rng rng(seed);
	auto seg = [&](float x0, float y0, float x1, float y1, float wid, const float col[3]) {
		const int bx0 = std::max(0, (int)std::floor(std::min(x0, x1) - wid - 1)), bx1 = std::min(w - 1, (int)std::ceil(std::max(x0, x1) + wid + 1));
		const int by0 = std::max(0, (int)std::floor(std::min(y0, y1) - wid - 1)), by1 = std::min(h - 1, (int)std::ceil(std::max(y0, y1) + wid + 1));
		const float dx = x1 - x0, dy = y1 - y0, l2 = std::max(1e-6f, dx * dx + dy * dy);
		for (int y = by0; y <= by1; y++)
			for (int x = bx0; x <= bx1; x++) {
				const float px = x + 0.5f, py = y + 0.5f;
				const float t = clampf(((px - x0) * dx + (py - y0) * dy) / l2, 0.0f, 1.0f);
				const float ex = px - (x0 + dx * t), ey = py - (y0 + dy * t);
				const float d = std::sqrt(ex * ex + ey * ey);
				const float wt = wid * (1.0f - 0.55f * t);
				const float cov = clampf(wt + 0.5f - d, 0.0f, 1.0f);
				if (cov <= 0) continue;
				const size_t k = (size_t)y * w + x;
				const float na = a[k] + cov * (1.0f - a[k]);
				for (int q = 0; q < 3; q++) c[k * 3 + q] = (c[k * 3 + q] * a[k] * (1.0f - cov) + col[q] * cov) / std::max(1e-5f, na);
				a[k] = na;
			}
	};
	const float twig[3] = { rgb[0] * 0.55f + 0.18f, rgb[1] * 0.45f + 0.12f, rgb[2] * 0.4f + 0.06f };
	const float nw = std::max(0.9f, w * 0.009f);
	// побег (x0, y0) → (x1, y1) с хвоинками в обе стороны
	auto shoot = [&](float x0, float y0, float x1, float y1, int n, float L0) {
		seg(x0, y0, x1, y1, std::max(1.0f, w * 0.011f), twig);
		const float dx = x1 - x0, dy = y1 - y0;
		const float ln = std::max(1.0f, std::sqrt(dx * dx + dy * dy));
		const float ux = dx / ln, uy = dy / ln;
		for (int i = 0; i < n; i++) {
			const float t = rng.range(0.03f, 0.98f);
			const float px = x0 + dx * t, py = y0 + dy * t;
			const float side = (i % 2) ? 1.0f : -1.0f;
			const float ang = (spread + rng.sym(14.0f)) * PI_P / 180.0f;
			// повернуть ось побега на ang в сторону side
			const float cs = std::cos(ang), sn = std::sin(ang) * side;
			const float vx = ux * cs - uy * sn, vy = ux * sn + uy * cs;
			const float L = L0 * rng.range(0.75f, 1.15f) * (0.7f + 0.3f * std::sin(PI_P * clampf(t * 1.05f, 0.0f, 1.0f)));
			const float k = rng.range(0.78f, 1.12f);
			const float col[3] = { clampf(rgb[0] * k, 0.0f, 1.0f), clampf(rgb[1] * k, 0.0f, 1.0f), clampf(rgb[2] * k, 0.0f, 1.0f) };
			seg(px, py, px + vx * L, py + vy * L, nw, col);
		}
	};
	const float cx = w * 0.5f;
	const float top = h * 0.03f, bot = h * 0.98f;
	if (sprays <= 0) {
		shoot(cx, bot, cx + rng.sym(w * 0.03f), top, needles, h * 0.22f);
	} else {
		// лапка: главный побег и боковые веточки поочерёдно, к вершине короче
		const float L0 = h * 0.13f;
		shoot(cx, bot, cx + rng.sym(w * 0.02f), top, needles / 2, L0);
		for (int i = 0; i < sprays; i++) {
			const float t = (i + 0.6f) / (sprays + 0.4f);
			const float y = bot + (top - bot) * t * 0.92f;
			const float side = (i % 2) ? 1.0f : -1.0f;
			const float len = (w * 0.46f) * (1.0f - 0.55f * t) * rng.range(0.8f, 1.05f);
			const float ex = cx + side * len * 0.85f, ey = y - len * 0.55f;
			shoot(cx, y, ex, ey, std::max(4, needles / 2), L0 * 0.8f);
		}
	}
	std::vector<uint8_t> out((size_t)w * h * 4);
	for (size_t k = 0; k < (size_t)w * h; k++) {
		for (int q = 0; q < 3; q++) out[k * 4 + q] = (uint8_t)std::lround(clampf(c[k * 3 + q], 0.0f, 1.0f) * 255.0f);
		out[k * 4 + 3] = (uint8_t)std::lround(clampf(a[k], 0.0f, 1.0f) * 255.0f);
	}
	return out;
}

std::vector<uint8_t> plant_leaf_card(int w, int h, int cluster, float aspect, float tip, float serration,
		const float rgb[3], uint32_t seed) {
	w = std::max(8, w);
	h = std::max(8, h);
	std::vector<float> a((size_t)w * h, 0.0f), c((size_t)w * h * 3, 0.0f);
	Rng rng(seed);
	cluster = std::max(1, std::min(120, cluster));
	// лист в своей системе: ось от черешка (t = 0) к кончику (t = 1), полуширина half(t)
	auto draw_leaf = [&](float bx, float by, float ang, float L, float k) {
		const float ca = std::cos(ang), sa = std::sin(ang);
		const float W = L * aspect * 0.5f;
		const float pet = 0.12f;   // черешок — доля длины
		const int x0 = std::max(0, (int)(bx - L - 2)), x1 = std::min(w - 1, (int)(bx + L + 2));
		const int y0 = std::max(0, (int)(by - L - 2)), y1 = std::min(h - 1, (int)(by + L + 2));
		const float leaf_rgb[3] = { clampf(rgb[0] * k, 0, 1), clampf(rgb[1] * k, 0, 1), clampf(rgb[2] * k, 0, 1) };
		for (int y = y0; y <= y1; y++)
			for (int x = x0; x <= x1; x++) {
				const float dx = x + 0.5f - bx, dy = y + 0.5f - by;
				// в осях листа: вдоль — вверх по картинке при ang = 0
				const float along = (dx * sa - dy * ca) / L;
				const float across = (dx * ca + dy * sa);
				float cov = 0.0f;
				float shade = 1.0f;
				if (along >= 0.0f && along <= pet) {
					cov = clampf(1.2f - std::fabs(across), 0.0f, 1.0f);   // черешок
					shade = 0.65f;
				} else if (along > pet && along <= 1.0f) {
					const float t = (along - pet) / (1.0f - pet);
					float half = W * std::pow(std::sin(PI_P * std::pow(t, 0.75f)), 0.65f + tip * 0.9f);
					half *= 1.0f - serration * 0.18f * (0.5f + 0.5f * std::sin(t * 60.0f));
					cov = clampf(half + 0.5f - std::fabs(across), 0.0f, 1.0f);
					const float rib = std::exp(-across * across / 1.2f);
					const float vein = 0.5f + 0.5f * std::cos((t * 14.0f - std::fabs(across) / std::max(1.0f, W) * 4.0f) * PI_P);
					shade = (0.82f + 0.18f * (1.0f - t * 0.5f)) * (1.0f - 0.22f * rib) * (1.0f - 0.06f * vein * (1 - rib));
				}
				if (cov <= 0) continue;
				const size_t i = (size_t)y * w + x;
				const float na = a[i] + cov * (1.0f - a[i]);
				for (int q = 0; q < 3; q++) c[i * 3 + q] = (c[i * 3 + q] * a[i] * (1.0f - cov) + leaf_rgb[q] * shade * cov) / std::max(1e-5f, na);
				a[i] = na;
			}
	};
	if (cluster == 1) {
		draw_leaf(w * 0.5f, h * 0.97f, rng.sym(0.08f), h * 0.94f, rng.range(0.9f, 1.08f));
	} else if (cluster > 8) {
		// веточка с боковыми побегами, на каждом — листья поочерёдно (карточка за много листьев: дальние LOD, бюджет)
		const float cx = w * 0.5f;
		const int sides = std::max(2, (int)std::lround(std::sqrt((float)cluster) * 0.9f));
		const int per = std::max(2, (int)std::lround((float)cluster / (sides + 1)));
		const float L = h * 0.62f / std::sqrt((float)cluster) * 1.7f;
		auto branch = [&](float x0, float y0, float x1, float y1, int n) {
			const float dx = x1 - x0, dy = y1 - y0;
			for (int i = 0; i < n; i++) {
				const float t = (i + 0.5f) / n;
				const float side = (i % 2) ? 1.0f : -1.0f;
				const float ang = std::atan2(dx, -dy) + side * rng.range(0.5f, 0.9f);
				draw_leaf(x0 + dx * t, y0 + dy * t, ang, L * rng.range(0.8f, 1.1f) * (1.0f - 0.3f * t), rng.range(0.85f, 1.1f));
			}
		};
		branch(cx, h * 0.98f, cx, h * 0.05f, per);
		for (int j = 0; j < sides; j++) {
			const float t = (j + 0.7f) / (sides + 0.5f);
			const float y = h * (0.95f - 0.85f * t);
			const float side = (j % 2) ? 1.0f : -1.0f;
			const float len = w * 0.44f * (1.0f - 0.5f * t);
			branch(cx, y, cx + side * len, y - len * 0.6f, per);
		}
	} else {
		// веточка с листьями поочерёдно
		const float twig[3] = { 0.35f, 0.27f, 0.18f };
		const float cx = w * 0.5f;
		for (int y = (int)(h * 0.15f); y < h; y++)
			for (int dx = -1; dx <= 1; dx++) {
				const int x = (int)cx + dx;
				const size_t i = (size_t)y * w + x;
				const float cov = dx == 0 ? 1.0f : 0.4f;
				for (int q = 0; q < 3; q++) c[i * 3 + q] = twig[q];
				a[i] = std::max(a[i], cov);
			}
		const float L = h * 0.55f / std::sqrt((float)cluster) * 1.3f;
		for (int i = 0; i < cluster; i++) {
			const float t = (i + 0.5f) / cluster;
			const float side = (i % 2) ? 1.0f : -1.0f;
			const float by = h * (0.95f - 0.8f * t);
			draw_leaf(cx, by, side * rng.range(0.5f, 0.9f), L * rng.range(0.85f, 1.1f), rng.range(0.85f, 1.1f));
		}
		draw_leaf(cx, h * 0.18f, rng.sym(0.15f), L * 0.9f, 1.0f);
	}
	std::vector<uint8_t> out((size_t)w * h * 4);
	for (size_t i = 0; i < (size_t)w * h; i++) {
		for (int q = 0; q < 3; q++) out[i * 4 + q] = (uint8_t)std::lround(clampf(c[i * 3 + q], 0.0f, 1.0f) * 255.0f);
		out[i * 4 + 3] = (uint8_t)std::lround(clampf(a[i], 0.0f, 1.0f) * 255.0f);
	}
	return out;
}

namespace {

struct Canvas {
	int w, h;
	std::vector<float> a, c;
	Canvas(int ww, int hh) : w(std::max(8, ww)), h(std::max(8, hh)), a((size_t)w * h, 0.0f), c((size_t)w * h * 3, 0.0f) {}
	void put(int x, int y, float cov, const float rgb[3]) {
		if (x < 0 || y < 0 || x >= w || y >= h || cov <= 0.0f) return;
		cov = std::min(1.0f, cov);
		const size_t i = (size_t)y * w + x;
		const float na = a[i] + cov * (1.0f - a[i]);
		for (int q = 0; q < 3; q++) c[i * 3 + q] = (c[i * 3 + q] * a[i] * (1.0f - cov) + rgb[q] * cov) / std::max(1e-5f, na);
		a[i] = na;
	}
	void seg(float x0, float y0, float x1, float y1, float wid, const float col[3]) {
		const int bx0 = std::max(0, (int)std::floor(std::min(x0, x1) - wid - 1)), bx1 = std::min(w - 1, (int)std::ceil(std::max(x0, x1) + wid + 1));
		const int by0 = std::max(0, (int)std::floor(std::min(y0, y1) - wid - 1)), by1 = std::min(h - 1, (int)std::ceil(std::max(y0, y1) + wid + 1));
		const float dx = x1 - x0, dy = y1 - y0, l2 = std::max(1e-6f, dx * dx + dy * dy);
		for (int y = by0; y <= by1; y++)
			for (int x = bx0; x <= bx1; x++) {
				const float px = x + 0.5f, py = y + 0.5f;
				const float t = clampf(((px - x0) * dx + (py - y0) * dy) / l2, 0.0f, 1.0f);
				const float ex = px - (x0 + dx * t), ey = py - (y0 + dy * t);
				put(x, y, clampf(wid + 0.5f - std::sqrt(ex * ex + ey * ey), 0.0f, 1.0f), col);
			}
	}
	// эллипс с центром (cx, cy), полуоси rx (вдоль ang), ry; shade — затемнение к краю
	void ellipse(float cx, float cy, float rx, float ry, float ang, const float col[3], float edge_dark = 0.2f) {
		const float R = std::max(rx, ry) + 2.0f;
		const float ca = std::cos(ang), sa = std::sin(ang);
		for (int y = std::max(0, (int)(cy - R)); y <= std::min(h - 1, (int)(cy + R)); y++)
			for (int x = std::max(0, (int)(cx - R)); x <= std::min(w - 1, (int)(cx + R)); x++) {
				const float dx = x + 0.5f - cx, dy = y + 0.5f - cy;
				const float u = (dx * ca + dy * sa) / std::max(0.5f, rx), v = (-dx * sa + dy * ca) / std::max(0.5f, ry);
				const float d = std::sqrt(u * u + v * v);
				const float cov = clampf((1.0f - d) * std::min(rx, ry) + 0.5f, 0.0f, 1.0f);
				if (cov <= 0) continue;
				const float k = 1.0f - edge_dark * d * d;
				const float cc[3] = { col[0] * k, col[1] * k, col[2] * k };
				put(x, y, cov, cc);
			}
	}
	std::vector<uint8_t> rgba() const {
		std::vector<uint8_t> out((size_t)w * h * 4);
		for (size_t i = 0; i < (size_t)w * h; i++) {
			for (int q = 0; q < 3; q++) out[i * 4 + q] = (uint8_t)std::lround(clampf(c[i * 3 + q], 0.0f, 1.0f) * 255.0f);
			out[i * 4 + 3] = (uint8_t)std::lround(clampf(a[i], 0.0f, 1.0f) * 255.0f);
		}
		return out;
	}
};

// полуширина листа на доле длины t (0 — у черешка, 1 — кончик), px
float leaf_half(const LeafShape &s, float W, float t) {
	float half = W * std::pow(std::sin(PI_P * std::pow(clampf(t, 0.0f, 1.0f), 0.75f)), 0.65f + s.tip * 0.9f);
	half *= 1.0f - s.serration * 0.18f * (0.5f + 0.5f * std::sin(t * 60.0f));
	if (s.lobes > 0 && s.lobe_depth > 0.0f) {
		// лопасти: округлые выступы, вырезы между ними (к основанию и кончику мельче)
		const float ph = t * s.lobes + 0.25f;
		const float bump = std::pow(std::fabs(std::sin(PI_P * ph)), 0.55f);
		const float env = smooth01(0.0f, 0.15f, t) * (1.0f - 0.5f * smooth01(0.8f, 1.0f, t));
		half *= 1.0f - s.lobe_depth * 0.75f * (1.0f - bump) * env;
	}
	return half;
}

// F3: жилки по стоку на силуэте листа. Сетка в осях листа (t — вдоль, u — поперёк, −1..1); рельеф: вдоль к черешку,
// поперёк — к средней жилке круче (vein_slope), плюс шум (vein_noise) — сеть растёт заливкой от черешка (дерево путей
// наименьшей высоты), водосбор по дереву; жилка — где водосбор велик: средняя — до кончика, боковые — к краю под
// углом, мелкие — между ними (vein_detail). Ширина — от водосбора. Пусто — мелкий лист (прежний рисунок).
struct VeinMap {
	int nt = 0, nu = 0;
	std::vector<float> v;
	float at(float t, float u) const {
		if (nt == 0) return 0.0f;
		const float ft = clampf(t * nt - 0.5f, 0.0f, nt - 1.001f), fu = clampf((u + 1.0f) * 0.5f * nu - 0.5f, 0.0f, nu - 1.001f);
		const int i = (int)ft, j = (int)fu;
		const float a = ft - i, b = fu - j;
		auto g = [&](int ii, int jj) { return v[(size_t)ii * nu + jj]; };
		return (g(i, j) * (1 - b) + g(i, j + 1) * b) * (1 - a) + (g(i + 1, j) * (1 - b) + g(i + 1, j + 1) * b) * a;
	}
};

VeinMap leaf_vein_map(const LeafShape &s, float L, uint32_t sd) {
	VeinMap vm;
	if (s.veins <= 0.0f || L < 28.0f) return vm;
	const float W = L * s.aspect * 0.5f;
	const int nt = std::max(20, std::min(160, (int)(L / 1.4f)));
	const int nu = std::max(8, std::min(140, (int)(2.0f * W / 1.4f)));
	const size_t N = (size_t)nt * nu;
	std::vector<char> in(N, 0);
	std::vector<float> h(N, 0.0f);
	const int pairs = s.vein_pairs > 0 ? s.vein_pairs : (s.lobes > 0 ? s.lobes : (int)std::lround(5.0f + 4.0f * clampf(s.aspect, 0.2f, 1.2f)));
	const float spacing = L / (pairs + 0.8f);
	const float cot_a = 1.0f / std::tan(clampf(s.vein_angle, 15.0f, 85.0f) * PI_P / 180.0f);
	// у лопастного — долина у края (y ≈ 0.85 W) приходится на середину лопасти: t = (k + 0.25) / lobes
	const float ph0 = s.lobes > 0 ? -((0.25f / s.lobes) * L - 0.85f * W * cot_a) / spacing : 0.3f;
	const float fq = 1.0f / std::max(2.0f, spacing * 0.45f);
	for (int i = 0; i < nt; i++) {
		const float t = (i + 0.5f) / nt;
		const float hw = leaf_half(s, W, t);
		for (int j = 0; j < nu; j++) {
			const float u = -1.0f + (j + 0.5f) * 2.0f / nu;
			const size_t k = (size_t)i * nu + j;
			in[k] = std::fabs(u) * W <= hw - 0.4f ? 1 : 0;
			const float x = t * L, y = std::fabs(u) * W;
			// боковые жилки — долины вдоль линий под углом к средней (x = x0 + y·ctg θ), через равные шаги; у
			// лопастного листа — по жилке в лопасть (долина выходит к краю у середины лопасти); шум — неровность и
			// мелкая сеть между ними
			const float ph = (x - y * cot_a) / spacing + ph0;
			const float valley = 0.5f - 0.5f * std::cos(2.0f * PI_P * ph);
			const float nz = vnoise3(x * fq, y * fq, 0.0f, sd) * 0.6f + vnoise3(x * fq * 2.7f, y * fq * 2.7f, 3.0f, sd) * 0.4f;
			h[k] = x * 0.35f + y * s.vein_slope + valley * spacing * 0.9f * smooth01(0.0f, W * 0.25f, y) +
					(nz - 0.5f) * s.vein_noise * spacing * 1.2f;
		}
	}
	// заливка от черешка: ячейки средней жилки у основания
	typedef std::pair<float, int> PI;
	std::priority_queue<PI, std::vector<PI>, std::greater<PI>> pq;
	std::vector<int> par(N, -2);
	std::vector<int> order;
	order.reserve(N);
	for (int j = 0; j < nu; j++) {
		const size_t k = (size_t)j;
		const float u = -1.0f + (j + 0.5f) * 2.0f / nu;
		if (in[k] && std::fabs(u) * W < 1.2f) { par[k] = -1; pq.push({ h[k], (int)k }); }
	}
	if (pq.empty()) {
		// кончик основания уже узкий — ближайшая к оси ячейка первой строки, где лист есть
		for (int i = 0; i < nt && pq.empty(); i++)
			for (int j = 0; j < nu; j++) {
				const size_t k = (size_t)i * nu + j;
				if (in[k] && std::abs(2 * j + 1 - nu) <= 2) { par[k] = -1; pq.push({ h[k], (int)k }); }
			}
	}
	static const int DI[8] = { -1, 1, 0, 0, -1, -1, 1, 1 }, DJ[8] = { 0, 0, -1, 1, -1, 1, -1, 1 };
	std::vector<float> fh = h;
	while (!pq.empty()) {
		const PI q = pq.top();
		pq.pop();
		order.push_back(q.second);
		const int i = q.second / nu, j = q.second % nu;
		for (int d = 0; d < 8; d++) {
			const int ii = i + DI[d], jj = j + DJ[d];
			if (ii < 0 || jj < 0 || ii >= nt || jj >= nu) continue;
			const size_t k = (size_t)ii * nu + jj;
			if (!in[k] || par[k] != -2) continue;
			par[k] = q.second;
			fh[k] = std::max(h[k], q.first + 1e-3f);
			pq.push({ fh[k], (int)k });
		}
	}
	std::vector<float> A(N, 0.0f);
	for (int k : order) A[k] += 1.0f;
	for (size_t q = order.size(); q-- > 0;) {
		const int k = order[q];
		if (par[k] >= 0) A[par[k]] += A[k];
	}
	float amax = 1.0f;
	for (float a : A) amax = std::max(amax, a);
	const float la = std::log(amax);
	// видно жилки с водосбора выше порога (vein_detail — ниже порог, больше мелких)
	const float thr = 0.62f - 0.42f * clampf(s.vein_detail, 0.0f, 1.0f);
	std::vector<float> lv(N, 0.0f);
	for (size_t k = 0; k < N; k++)
		if (A[k] > 1.5f) lv[k] = clampf((std::log(A[k]) / la - thr) / (1.0f - thr), 0.0f, 1.0f);
	// ширина по водосбору: средняя — до ~2.5 клетки, мелкие — тоньше клетки (мягко)
	vm.nt = nt;
	vm.nu = nu;
	vm.v.assign(N, 0.0f);
	for (int i = 0; i < nt; i++)
		for (int j = 0; j < nu; j++) {
			const size_t k = (size_t)i * nu + j;
			if (lv[k] <= 0.0f) continue;
			const float r = 0.45f + 2.2f * lv[k] * lv[k];
			const int R = (int)std::ceil(r);
			for (int di = -R; di <= R; di++)
				for (int dj = -R; dj <= R; dj++) {
					const int ii = i + di, jj = j + dj;
					if (ii < 0 || jj < 0 || ii >= nt || jj >= nu) continue;
					const float dd = std::sqrt((float)(di * di + dj * dj));
					const float w = clampf(1.0f - dd / (r + 0.5f), 0.0f, 1.0f);
					const size_t k2 = (size_t)ii * nu + jj;
					vm.v[k2] = std::max(vm.v[k2], w * (0.35f + 0.65f * lv[k]));
				}
		}
	return vm;
}

// лист: черешок у (bx, by), кончик — по ang (0 — вверх по картинке), длина L
void leaf_shape(Canvas &cv, const LeafShape &s, float bx, float by, float ang, float L, float k, float pet = 0.12f) {
	const float ca = std::cos(ang), sa = std::sin(ang);
	const float W = L * s.aspect * 0.5f;
	const int x0 = std::max(0, (int)(bx - L - 2)), x1 = std::min(cv.w - 1, (int)(bx + L + 2));
	const int y0 = std::max(0, (int)(by - L - 2)), y1 = std::min(cv.h - 1, (int)(by + L + 2));
	const float rgb[3] = { clampf(s.rgb[0] * k, 0, 1), clampf(s.rgb[1] * k, 0, 1), clampf(s.rgb[2] * k, 0, 1) };
	// F3: жилки по стоку (у крупных листьев на карточке), своё зерно — по месту листа
	const uint32_t vsd = s.seed * 2654435761u ^ (uint32_t)(bx * 131.0f) ^ ((uint32_t)(by * 977.0f) << 8);
	const VeinMap vm = leaf_vein_map(s, L * (1.0f - pet), vsd);
	for (int y = y0; y <= y1; y++)
		for (int x = x0; x <= x1; x++) {
			const float dx = x + 0.5f - bx, dy = y + 0.5f - by;
			const float along = (dx * sa - dy * ca) / L;
			const float across = dx * ca + dy * sa;
			float cov = 0.0f, shade = 1.0f;
			if (along >= 0.0f && along <= pet) {
				cov = clampf(1.2f - std::fabs(across), 0.0f, 1.0f);
				shade = 0.65f;
			} else if (along > pet && along <= 1.0f) {
				const float t = (along - pet) / (1.0f - pet);
				const float half = leaf_half(s, W, t);
				cov = clampf(half + 0.5f - std::fabs(across), 0.0f, 1.0f);
				if (vm.nt > 0) {
					// жилки светлее пластинки (на нормалях — бороздки), к кончику лист светлее
					const float vv = vm.at(t, across / std::max(1.0f, W)) * s.veins;
					shade = (0.82f + 0.18f * (1.0f - t * 0.5f)) * (1.0f + 0.2f * vv) * (1.0f - 0.05f * (1.0f - vv));
				} else {
					const float rib = std::exp(-across * across / 1.2f);
					const float vein = 0.5f + 0.5f * std::cos((t * 14.0f - std::fabs(across) / std::max(1.0f, W) * 4.0f) * PI_P);
					shade = (0.82f + 0.18f * (1.0f - t * 0.5f)) * (1.0f - 0.22f * rib) * (1.0f - 0.06f * vein * (1 - rib));
				}
			}
			if (cov <= 0) continue;
			const float cc[3] = { rgb[0] * shade, rgb[1] * shade, rgb[2] * shade };
			cv.put(x, y, cov, cc);
		}
}

// простой или пальчатый лист целиком
void leaf_any(Canvas &cv, const LeafShape &s, Rng &rng, float bx, float by, float ang, float L, float k) {
	if (s.leaflets <= 1) {
		leaf_shape(cv, s, bx, by, ang, L, k);
		return;
	}
	// пальчатый: длинный черешок, листочки веером из одной точки, средний — самый длинный
	const float pl = L * 0.3f;
	const float hx = bx + std::sin(ang) * pl, hy = by - std::cos(ang) * pl;
	const float pc[3] = { s.rgb[0] * 0.7f, s.rgb[1] * 0.7f, s.rgb[2] * 0.55f };
	cv.seg(bx, by, hx, hy, std::max(0.8f, L * 0.012f), pc);
	LeafShape ls = s;
	ls.leaflets = 0;
	const int n = s.leaflets;
	const float fan = 0.9f + 0.12f * n;   // половина веера, рад
	for (int i = 0; i < n; i++) {
		const float u = n == 1 ? 0.0f : (float)i / (n - 1) * 2.0f - 1.0f;
		const float a = ang + u * fan + rng.sym(0.06f);
		const float ll = L * 0.72f * (1.0f - 0.38f * u * u) * rng.range(0.92f, 1.05f);
		leaf_shape(cv, ls, hx, hy, a, ll, k * rng.range(0.93f, 1.06f), 0.05f);
	}
}

} // namespace

std::vector<uint8_t> plant_leaf_card_ex(int w, int h, const LeafShape &s) {
	Canvas cv(w, h);
	w = cv.w;
	h = cv.h;
	Rng rng(s.seed);
	const int cluster = std::max(1, std::min(400, s.cluster));
	// сложный лист крупнее и шире — меньше листьев на карточке
	const float big = s.leaflets > 1 ? 1.25f : 1.0f;
	if (s.twigs > 0.0f) {
		// VP1: голая веточка (зима, дальние LOD: карточка листвы → веточки) — ветвление от низа к краям карточки, чем
		// больше листьев на карточке, тем гуще; цвет — оттенок шейдера (серый)
		const float twig[3] = { 0.6f, 0.6f, 0.6f };
		const int depth = cluster > 8 ? 3 : 2;
		std::function<void(float, float, float, float, int, float)> br = [&](float x0, float y0, float ang, float L, int d, float wd) {
			const float x1 = x0 + std::sin(ang) * L, y1 = y0 - std::cos(ang) * L;
			cv.seg(x0, y0, x1, y1, wd, twig);
			if (d <= 0) return;
			const int nk = d >= 2 ? 3 : 2;   // реже к концам: веточек на карточке немного, карточек с ними — больше
			for (int i = 0; i < nk; i++) {
				const float t = (i + 0.6f + rng.sym(0.2f)) / (nk + 0.3f);
				const float sg = (i % 2) ? 1.0f : -1.0f;
				br(x0 + (x1 - x0) * t, y0 + (y1 - y0) * t, ang + sg * rng.range(0.45f, 0.9f), L * rng.range(0.42f, 0.58f) * (1.0f - 0.35f * t),
						d - 1, std::max(0.55f, wd * 0.7f));
			}
		};
		br(w * 0.5f, h * 0.99f, rng.sym(0.08f), h * 0.92f, depth, std::max(0.8f, s.twigs * w / 256.0f));
		return cv.rgba();
	}
	if (cluster == 1) {
		leaf_any(cv, s, rng, w * 0.5f, h * 0.97f, rng.sym(0.08f), h * (s.leaflets > 1 ? 0.62f : 0.94f), rng.range(0.9f, 1.08f));
	} else if (cluster > 8) {
		const float cx = w * 0.5f;
		const int sides = std::max(2, (int)std::lround(std::sqrt((float)cluster) * 0.9f));
		const int per = std::max(2, (int)std::lround((float)cluster / (sides + 1)));
		const float L = h * 0.62f / std::sqrt((float)cluster) * 1.7f * big;
		auto branch = [&](float x0, float y0, float x1, float y1, int n) {
			const float dx = x1 - x0, dy = y1 - y0;
			for (int i = 0; i < n; i++) {
				const float t = (i + 0.5f) / n;
				const float side = (i % 2) ? 1.0f : -1.0f;
				const float ang = std::atan2(dx, -dy) + side * rng.range(0.5f, 0.9f);
				leaf_any(cv, s, rng, x0 + dx * t, y0 + dy * t, ang, L * rng.range(0.8f, 1.1f) * (1.0f - 0.3f * t), rng.range(0.85f, 1.1f));
			}
		};
		branch(cx, h * 0.98f, cx, h * 0.05f, per);
		for (int j = 0; j < sides; j++) {
			const float t = (j + 0.7f) / (sides + 0.5f);
			const float y = h * (0.95f - 0.85f * t);
			const float side = (j % 2) ? 1.0f : -1.0f;
			const float len = w * 0.44f * (1.0f - 0.5f * t);
			branch(cx, y, cx + side * len, y - len * 0.6f, per);
		}
	} else {
		const float twig[3] = { 0.35f, 0.27f, 0.18f };
		const float cx = w * 0.5f;
		const float L = h * 0.55f / std::sqrt((float)cluster) * 1.3f * big;
		if (s.lobes > 0) {
			// дуб: листья пучком у конца побега (веером вверх и в стороны)
			cv.seg(cx, h * 0.99f, cx, h * 0.6f, 1.0f, twig);
			for (int i = 0; i < cluster; i++) {
				const float u = cluster == 1 ? 0.0f : (float)i / (cluster - 1) * 2.0f - 1.0f;
				const float ll = h * 0.56f * (1.0f - 0.25f * u * u) * rng.range(0.88f, 1.05f);
				leaf_any(cv, s, rng, cx, h * 0.6f, u * 1.15f + rng.sym(0.08f), ll, rng.range(0.85f, 1.1f));
			}
		} else {
			cv.seg(cx, h * 0.99f, cx, h * 0.15f, 1.0f, twig);
			for (int i = 0; i < cluster; i++) {
				const float t = (i + 0.5f) / cluster;
				const float side = (i % 2) ? 1.0f : -1.0f;
				leaf_any(cv, s, rng, cx, h * (0.95f - 0.8f * t), side * rng.range(0.5f, 0.9f), L * rng.range(0.85f, 1.1f), rng.range(0.85f, 1.1f));
			}
			leaf_any(cv, s, rng, cx, h * 0.18f, rng.sym(0.15f), L * 0.9f, 1.0f);
		}
	}
	return cv.rgba();
}

std::vector<uint8_t> plant_flower_card(int w, int h, int type, int petals, int cluster, const float petal[3],
		const float center[3], uint32_t seed) {
	Canvas cv(w, h);
	w = cv.w;
	h = cv.h;
	Rng rng(seed);
	cluster = std::max(1, std::min(60, cluster));
	const float stalk[3] = { 0.36f, 0.42f, 0.2f };
	if (type == 0) {
		// щиток: цветоножки из одной точки внизу, цветки — венчики с лепестками
		const float bx = w * 0.5f, by = h * 0.98f;
		const float R = (cluster == 1 ? 0.42f : 0.5f / std::sqrt((float)cluster) * 0.85f) * w;
		petals = std::max(3, std::min(12, petals));
		struct F { float x, y, tilt; };
		std::vector<F> fl;
		if (cluster <= 12) {
			for (int i = 0; i < cluster; i++) {
				const float a = cluster == 1 ? 0.0f : ((float)i / (cluster - 1) * 2.0f - 1.0f) * 0.9f + rng.sym(0.12f);
				const float L = cluster == 1 ? h * 0.5f : h * rng.range(0.45f, 0.62f);
				fl.push_back({ bx + std::sin(a) * L, by - std::cos(a) * L, rng.range(0.55f, 1.0f) });
			}
			for (auto &f : fl) cv.seg(bx, by, f.x, f.y, std::max(0.7f, w * 0.008f), stalk);
		} else {
			// VP1: много цветков на карточке (дальние LOD — карточки крупнее): щитками по веточке, без длинных
			// цветоножек от одной точки (иначе карточка — веер зелёных стеблей)
			const int groups = std::max(2, cluster / 6);
			for (int g = 0; g < groups; g++) {
				const float rr = std::sqrt(rng.uni()) * 0.36f, aa = rng.uni() * 6.2831853f;
				const float gx = w * (0.5f + std::cos(aa) * rr), gy = h * (0.52f + std::sin(aa) * rr);
				const int nf = cluster / groups + (g < cluster % groups ? 1 : 0);
				for (int i = 0; i < nf; i++) {
					const float a = rng.uni() * 6.2831853f, l = std::sqrt(rng.uni()) * R * 1.4f;
					fl.push_back({ gx + std::cos(a) * l, gy + std::sin(a) * l, rng.range(0.55f, 1.0f) });
				}
			}
		}
		for (auto &f : fl) {
			const float r = R * rng.range(0.8f, 1.1f);
			const float rot = rng.uni() * 6.28f;
			for (int k = 0; k < petals; k++) {
				const float a = rot + 2.0f * PI_P * k / petals;
				// наклон цветка — сжатие по y
				const float px = f.x + std::cos(a) * r * 0.5f, py = f.y + std::sin(a) * r * 0.5f * f.tilt;
				const float kk = rng.range(0.92f, 1.05f);
				const float pc[3] = { clampf(petal[0] * kk, 0, 1), clampf(petal[1] * kk, 0, 1), clampf(petal[2] * kk, 0, 1) };
				cv.ellipse(px, py, r * 0.52f, r * 0.36f * (0.6f + 0.4f * f.tilt), a, pc, 0.25f);
			}
			cv.ellipse(f.x, f.y, r * 0.2f, r * 0.2f * f.tilt, 0.0f, center, 0.1f);
		}
	} else if (type == 1) {
		// свеча-метёлка: конус мелких цветков снизу вверх
		const float cx = w * 0.5f;
		const float y0 = h * 0.98f, y1 = h * 0.04f;
		cv.seg(cx, y0, cx, y1 + h * 0.05f, std::max(0.8f, w * 0.012f), stalk);
		const int n = std::max(30, cluster * 10);
		for (int i = 0; i < n; i++) {
			const float t = std::pow(rng.uni(), 0.85f);
			const float y = y0 + (y1 - y0) * (0.1f + 0.9f * t);
			const float halfw = w * 0.4f * std::pow(1.0f - t, 0.8f) * (0.65f + 0.35f * std::sin(PI_P * std::min(1.0f, t * 3.0f)));
			const float x = cx + rng.sym(1.0f) * halfw;
			const float r = w * rng.range(0.05f, 0.075f);
			const bool spot = rng.uni() < 0.25f;
			const float kk = rng.range(0.9f, 1.05f);
			const float pc[3] = { clampf(petal[0] * kk, 0, 1), clampf(petal[1] * kk, 0, 1), clampf(petal[2] * kk, 0, 1) };
			cv.ellipse(x, y, r, r * 0.8f, rng.uni() * 3.0f, pc, 0.3f);
			if (spot) cv.ellipse(x, y, r * 0.35f, r * 0.35f, 0.0f, center, 0.0f);
		}
	} else {
		// серёжка: цепочка чешуек от основания (низ картинки) к кончику, к концу тоньше
		const int n = std::max(1, std::min(5, cluster));
		for (int j = 0; j < n; j++) {
			const float bx = w * (0.5f + (n == 1 ? 0.0f : ((float)j / (n - 1) - 0.5f) * 0.6f));
			const float L = h * rng.range(0.75f, 0.95f);
			const float curve = rng.sym(0.12f) * w;
			const float wid = w * (n == 1 ? 0.12f : 0.08f);
			const int segs = 18;
			for (int i = 0; i < segs; i++) {
				const float t = (i + 0.5f) / segs;
				const float x = bx + curve * t * t, y = h * 0.98f - L * t;
				const float r = wid * (1.0f - 0.45f * t);
				const float kk = (i % 2) ? 0.85f : 1.0f;
				const float pc[3] = { petal[0] * kk, petal[1] * kk, petal[2] * kk };
				cv.ellipse(x, y, r, r * 0.9f, 0.0f, pc, 0.35f);
				if (i % 3 == 1) cv.ellipse(x + rng.sym(r * 0.4f), y, r * 0.3f, r * 0.3f, 0.0f, center, 0.0f);
			}
		}
	}
	return cv.rgba();
}

std::vector<uint8_t> plant_sprite_card(int w, int h, const std::vector<SpriteImg> &sprites, int cluster, int layout,
		uint32_t seed) {
	Canvas cv(w, h);
	w = cv.w;
	h = cv.h;
	Rng rng(seed);
	std::vector<const SpriteImg *> pool;
	float wsum = 0.0f;
	for (auto &sp : sprites)
		if (sp.w > 0 && sp.h > 0 && sp.rgba.size() >= (size_t)sp.w * sp.h * 4 && sp.weight > 0.0f) {
			pool.push_back(&sp);
			wsum += sp.weight;
		}
	if (pool.empty()) return cv.rgba();
	auto pick = [&]() -> const SpriteImg & {
		float r = rng.uni() * wsum;
		for (auto *sp : pool) {
			r -= sp->weight;
			if (r <= 0.0f) return *sp;
		}
		return *pool.back();
	};
	// картинка: низ (основание / черешок) — в (bx, by), верх — по ang; высота L по картинке
	auto stamp = [&](const SpriteImg &sp, float bx, float by, float ang, float L, float k) {
		L *= sp.scale;
		const float W = L * sp.w / (float)sp.h;
		const float ca = std::cos(ang), sa = std::sin(ang);
		const float R = std::sqrt(L * L + W * W) + 2.0f;
		for (int y = std::max(0, (int)(by - R)); y <= std::min(h - 1, (int)(by + R)); y++)
			for (int x = std::max(0, (int)(bx - R)); x <= std::min(w - 1, (int)(bx + R)); x++) {
				const float dx = x + 0.5f - bx, dy = y + 0.5f - by;
				const float along = (dx * sa - dy * ca) / L;          // 0 — низ картинки, 1 — верх
				const float across = (dx * ca + dy * sa) / W + 0.5f;  // 0..1 слева направо
				if (along < 0.0f || along > 1.0f || across < 0.0f || across > 1.0f) continue;
				// билинейная выборка
				const float fx = across * sp.w - 0.5f, fy = (1.0f - along) * sp.h - 0.5f;
				const int ix = (int)std::floor(fx), iy = (int)std::floor(fy);
				const float tx = fx - ix, ty = fy - iy;
				float acc[4] = { 0, 0, 0, 0 };
				for (int q = 0; q < 4; q++) {
					const int sx = std::max(0, std::min(sp.w - 1, ix + (q & 1))), sy = std::max(0, std::min(sp.h - 1, iy + (q >> 1)));
					const float wq = ((q & 1) ? tx : 1.0f - tx) * ((q >> 1) ? ty : 1.0f - ty);
					const uint8_t *px = &sp.rgba[((size_t)sy * sp.w + sx) * 4];
					const float al = px[3] / 255.0f * wq;
					for (int z = 0; z < 3; z++) acc[z] += px[z] / 255.0f * al;
					acc[3] += al;
				}
				if (acc[3] <= 1e-4f) continue;
				const float col[3] = { clampf(acc[0] / acc[3] * k, 0, 1), clampf(acc[1] / acc[3] * k, 0, 1), clampf(acc[2] / acc[3] * k, 0, 1) };
				cv.put(x, y, acc[3], col);
			}
	};
	cluster = std::max(1, std::min(80, cluster));
	if (layout == 0 || cluster == 1) {
		stamp(pick(), w * 0.5f, h * 0.98f, rng.sym(0.05f), h * 0.95f, 1.0f);
	} else if (layout == 1) {
		const float twig[3] = { 0.35f, 0.27f, 0.18f };
		const float cx = w * 0.5f;
		cv.seg(cx, h * 0.99f, cx, h * 0.12f, std::max(0.8f, w * 0.008f), twig);
		const float L = h * 0.55f / std::sqrt((float)cluster) * 1.3f;
		for (int i = 0; i < cluster; i++) {
			const float t = (i + 0.5f) / cluster;
			const float side = (i % 2) ? 1.0f : -1.0f;
			stamp(pick(), cx, h * (0.95f - 0.8f * t), side * rng.range(0.5f, 0.9f), L * rng.range(0.85f, 1.1f), rng.range(0.88f, 1.08f));
		}
		stamp(pick(), cx, h * 0.16f, rng.sym(0.15f), L * 0.9f, 1.0f);
	} else {
		const float L = h * 0.7f / std::sqrt((float)cluster);
		for (int i = 0; i < cluster; i++) {
			const float x = w * rng.range(0.15f, 0.85f), y = h * rng.range(0.3f, 0.98f);
			stamp(pick(), x, y, rng.sym(PI_P), L * rng.range(0.8f, 1.15f), rng.range(0.88f, 1.08f));
		}
	}
	return cv.rgba();
}

} // namespace terra


// V7 / V8: карта нормалей карточки по силуэту и рисунку.
namespace terra {
static void box_blur(std::vector<float> &a, int w, int h, int r) {
	if (r < 1) return;
	std::vector<float> t((size_t)w * h);
	for (int y = 0; y < h; y++) {
		float s = 0;
		int n = 0;
		for (int x = -r; x <= r; x++) {
			if (x >= 0 && x < w) { s += a[(size_t)y * w + x]; n++; }
		}
		for (int x = 0; x < w; x++) {
			t[(size_t)y * w + x] = s / std::max(1, n);
			const int xo = x - r, xi = x + r + 1;
			if (xo >= 0) { s -= a[(size_t)y * w + xo]; n--; }
			if (xi < w) { s += a[(size_t)y * w + xi]; n++; }
		}
	}
	for (int x = 0; x < w; x++) {
		float s = 0;
		int n = 0;
		for (int y = -r; y <= r; y++) {
			if (y >= 0 && y < h) { s += t[(size_t)y * w + x]; n++; }
		}
		for (int y = 0; y < h; y++) {
			a[(size_t)y * w + x] = s / std::max(1, n);
			const int yo = y - r, yi = y + r + 1;
			if (yo >= 0) { s -= t[(size_t)yo * w + x]; n--; }
			if (yi < h) { s += t[(size_t)yi * w + x]; n++; }
		}
	}
}

std::vector<uint8_t> plant_card_normal(const uint8_t *rgba, int w, int h, float dome, float vein, float radius) {
	const size_t N = (size_t)w * h;
	std::vector<float> a(N), L(N), bl(N);
	for (size_t i = 0; i < N; i++) {
		a[i] = rgba[i * 4 + 3] / 255.0f;
		L[i] = (0.3f * rgba[i * 4] + 0.55f * rgba[i * 4 + 1] + 0.15f * rgba[i * 4 + 2]) / 255.0f * (a[i] > 0.5f ? 1.0f : 0.0f);
	}
	// тело: дважды размытое покрытие (≈ расстояние до края) — выпуклость к середине листа / цилиндр хвоинки
	std::vector<float> d1 = a, d2 = a;
	const int r1 = std::max(1, (int)std::lround(radius)), r2 = std::max(1, (int)std::lround(radius * 2.5f));
	box_blur(d1, w, h, r1);
	box_blur(d1, w, h, r1);
	box_blur(d2, w, h, r2);
	box_blur(d2, w, h, r2);
	// жилки: рисунок тоньше тела (яркость минус размытая яркость)
	bl = L;
	box_blur(bl, w, h, 2);
	std::vector<float> hh(N);
	for (size_t i = 0; i < N; i++) {
		const float body = std::sqrt(std::max(0.0f, 0.5f * d1[i] + 0.5f * d2[i]));
		hh[i] = a[i] > 0.5f ? body * dome - (L[i] - bl[i]) * vein : 0.0f;
	}
	std::vector<uint8_t> out(N * 4);
	for (int y = 0; y < h; y++) {
		for (int x = 0; x < w; x++) {
			const size_t i = (size_t)y * w + x;
			const float hl = hh[(size_t)y * w + std::max(0, x - 1)], hr = hh[(size_t)y * w + std::min(w - 1, x + 1)];
			const float hu = hh[(size_t)std::max(0, y - 1) * w + x], hd = hh[(size_t)std::min(h - 1, y + 1) * w + x];
			// x — вправо (u), y — вверх по картинке (строки вниз — минус)
			float nx = -(hr - hl) * 0.5f, ny = (hd - hu) * 0.5f, nz = 1.0f;
			const float l = std::sqrt(nx * nx + ny * ny + nz * nz);
			nx /= l;
			ny /= l;
			nz /= l;
			out[i * 4] = (uint8_t)std::lround(clampf(nx * 0.5f + 0.5f, 0.0f, 1.0f) * 255.0f);
			out[i * 4 + 1] = (uint8_t)std::lround(clampf(ny * 0.5f + 0.5f, 0.0f, 1.0f) * 255.0f);
			out[i * 4 + 2] = (uint8_t)std::lround(clampf(nz * 0.5f + 0.5f, 0.0f, 1.0f) * 255.0f);
			out[i * 4 + 3] = (uint8_t)std::lround(clampf(std::sqrt(std::max(0.0f, d2[i])), 0.0f, 1.0f) * 255.0f);
		}
	}
	return out;
}
} // namespace terra
