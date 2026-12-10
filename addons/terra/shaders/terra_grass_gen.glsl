#[compute]
#version 450
// VP4 (veg_perf_plan.md): трава ковром на GPU — генерация растений вокруг камеры (TerraGrass, путь GPU).
// Поток — точка мировой сетки зоны (шаг min_dist, сдвиг внутри клетки по хешу точки): одна и та же точка мира при
// любом положении камеры (растения не «плывут»). Отбор, как у клеток ЦП (terra_grass.gd, _build_cell):
//   LOD по расстоянию по горизонтали (как у клеток; граница с разбросом по точке — без кольца) и густота — ранг точки
//   < доли: доля LOD как у клеток (1, ½, ¼ — сетки LOD 1 / 2 рассчитаны на такую густоту: пучок шире) × дальний спад
//   (ближе full — 1, дальше (full / d)^falloff, ширина × спад^−widen) × край радиуса (плавно до 0): камера подходит —
//   точки добавляются, стоящие остаются;
//   окраска зоны (куски 32×32 клеток по 2 м, в осях зоны) → вид по долям состава (остаток — поляна) → тень крон
//   деревьев (под кроной реже, цветы ещё реже) → высота рельефа (TerraGpuHeights, как terra_height.gdshaderinc) →
//   место обитания у воды (TerraForest.habitat_place) → край радиуса по 3D-расстоянию → отсечение по пирамиде
//   видимости (с запасом; все LOD — тень дают не они).
// VP4.1: тень травы — отдельные группы «только тень» (4-я группа варианта): растения ближе shadow_dist по горизонтали
//   с тем же разбросом ±40 % на растение, что у границы LOD (при shadow_dist = near — ровно полоса LOD 0, как у прежней
//   тени), по высоте — не дальше 2 × 1.4 × shadow_dist от камеры; во все стороны (тень сзади падает в кадр), без
//   отсечения по пирамиде; доля растений — shadow_density (подмножество видимых: то же место и поворот), сетка и
//   масштаб — LOD shadow_lod.
// Принятое растение — в промежуточный буфер своей группы (зона × вид × вариант × LOD; atomicAdd, не больше ёмкости).
// Второй проход (terra_grass_scatter.glsl) переносит группы в буферы indirect MultiMesh и пишет число экземпляров.
// Оси — оси леса (узел TerraGrass); высоты — мировые, y = высота − origin_y.
// VP8: зона флоры (Zone.c.y = 1, TerraFloraZone) — без окраски: есть ли растение и вид — по правилам флоры
//   (terra_flora.glsl.inc: пояс точки по грубому уровню высот и шумам, водоёмы — пруды), место обитания — по воде пруда
//   или моря; номер вида — номер вида правил (состав зоны — все виды правил по порядку).
// terra_flora.glsl.inc: v8 (метка версии: правка включаемого файла → сменить, иначе Godot не переимпортирует)

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, std140) uniform Params {
	vec4 cam;        // xyz — камера (оси леса), w — радиус травы
	vec4 band;       // near, mid, falloff, widen
	vec4 misc;       // origin_y, уровень воды (мир; < −10000 — нет), fade (доля радиуса), густота ×
	vec4 shade;      // shade_k, shade_flowers, окно крон: x0, z0 (оси леса)
	vec4 shade2;     // корзина крон (м), корзин на сторону, есть кроны (1/0), 0
	vec4 cullp;      // запас отсечения (м), отсекать (1/0), группы тени есть (1/0), есть высоты (1/0)
	vec4 lvc;        // уровней высот, full (м — начало дальнего спада), 0, 0
	vec4 shadow;     // VP4.1: дальность тени (м, по горизонтали; граница с разбросом ±40 %), доля растений тени, LOD тени,
	                 // предел по высоте от камеры (м)
	vec4 flo;        // VP8: начало мира x, z (правила флоры — в мировых: оси леса + начало), bio_level, есть правила 1/0
	vec4 planes[4];  // пирамида видимости (оси леса, нормали наружу): снаружи, если dot(n, p) − w > r
	vec4 lv_a[24];   // TerraGpuHeights.uniforms: угол окна (локальные м), шаг, сторона слоя
	vec4 lv_b[24];   // сдвиг тора (тексели), маска слотов
} P;

layout(set = 0, binding = 1) uniform sampler2DArray heights;

struct Zone {
	vec4 m;      // оси леса → оси зоны: lx = m.x·x + m.y·z + t.x, lz = m.z·x + m.w·z + t.y
	vec4 t;      // t.x, t.y, шаг сетки (м), max(1, Σ долей)
	ivec4 a;     // куски окраски: первый x, z (куски), кусков по x, по z
	ivec4 b;     // начало таблицы кусков, видов, вариантов, зерно
	ivec4 c;     // начало видов, флора 1/0 (VP8), 0, 0
};
layout(set = 0, binding = 2, std430) restrict readonly buffer Zones { Zone z[]; } zones;

struct Species {
	vec4 f;      // доля, высота растения (м), тень × (shade_k или shade_flowers), 0
	ivec4 i;     // место обитания (0 суша, 1 берег, 2 под водой, 3 на воде), первая группа, 0, 0
};
layout(set = 0, binding = 3, std430) restrict readonly buffer SpeciesBuf { Species s[]; } species;
layout(set = 0, binding = 4, std430) restrict readonly buffer Chunks { int c[]; } chunks;      // кусок → № в cov или −1
layout(set = 0, binding = 5, std430) restrict readonly buffer Cov { uint w[]; } cov;          // куски по 1024 байта
layout(set = 0, binding = 6, std430) restrict readonly buffer Crowns { vec4 c[]; } crowns;    // x, z, r, 0
layout(set = 0, binding = 7, std430) restrict readonly buffer Bins { uint b[]; } bins;        // начала корзин (n² + 1), затем № крон
layout(set = 0, binding = 8, std430) restrict readonly buffer Groups { uvec4 g[]; } groups;   // начало в staging, ёмкость
layout(set = 0, binding = 9, std430) restrict buffer Counts { uint c[]; } counts;
layout(set = 0, binding = 10, std430) restrict writeonly buffer Staging { float d[]; } staging;
layout(set = 0, binding = 11, std430) restrict readonly buffer Rules { vec4 r[]; } rules;   // VP8: TerraFloraRules.pack

layout(push_constant, std430) uniform PC {
	int zone;
	int gx0;
	int gz0;
	int nx;
	int nz;
	int pad0;
	int pad1;
	int pad2;
} pc;

const float NONE = -1.0e30;
const int WIN = 3;
const float SLOT = 256.0;

#define FL(i) rules.r[i]
// 13.11: срубленные деревья (cuts) — в полянах
#include "terra_flora.glsl.inc"

uint hh(uint x) {
	x ^= x >> 16;
	x *= 0x7feb352du;
	x ^= x >> 15;
	x *= 0x846ca68bu;
	x ^= x >> 16;
	return x;
}

float u01(uint h) {
	return float(h >> 8) * (1.0 / 16777216.0);
}

bool slot_ok(int mask, vec2 c) {
	int bit = int(floor(c.y / SLOT)) * WIN + int(floor(c.x / SLOT));
	return ((mask >> bit) & 1) == 1;
}

// как terra_height_level (terra_height.gdshaderinc), выборка — 4 текселя вручную (билинейно, тор)
float height_level(vec2 p, int lv, out bool ok) {
	vec4 a = P.lv_a[lv];
	vec4 b = P.lv_b[lv];
	vec2 u = (p - a.xy) / a.z;
	ok = false;
	if (u.x < 0.0 || u.y < 0.0 || u.x >= a.w - 1.0 || u.y >= a.w - 1.0) {
		return NONE;
	}
	vec2 c0 = floor(u);
	int mask = int(b.z);
	if (!slot_ok(mask, c0) || !slot_ok(mask, c0 + vec2(1.0, 0.0)) || !slot_ok(mask, c0 + vec2(0.0, 1.0)) ||
			!slot_ok(mask, c0 + vec2(1.0))) {
		return NONE;
	}
	int W = int(a.w);
	vec2 t = mod(u + b.xy, a.w);
	ivec2 t0 = ivec2(floor(t)) % W;
	ivec2 t1 = (t0 + 1) % W;
	vec2 f = u - c0;
	float h00 = texelFetch(heights, ivec3(t0.x, t0.y, lv), 0).r;
	float h10 = texelFetch(heights, ivec3(t1.x, t0.y, lv), 0).r;
	float h01 = texelFetch(heights, ivec3(t0.x, t1.y, lv), 0).r;
	float h11 = texelFetch(heights, ivec3(t1.x, t1.y, lv), 0).r;
	if (min(min(h00, h10), min(h01, h11)) < -1.0e29) {
		return NONE;
	}
	ok = true;
	return mix(mix(h00, h10, f.x), mix(h01, h11, f.x), f.y);
}

float height_at(vec2 p) {
	int n = int(P.lvc.x);
	for (int lv = 0; lv < n; lv++) {
		bool ok;
		float h = height_level(p, lv, ok);
		if (ok) {
			return h;
		}
	}
	return NONE;
}

// VP8: высота и уклон уровня bio_level (как TerraFloraRules.coarse_at; нет слота — грубее): билинейно, уклон в ячейке
bool coarse_at(vec2 p, out vec3 hg) {
	int n = int(P.lvc.x);
	hg = vec3(0.0);
	for (int lv = int(P.flo.z); lv < n; lv++) {
		vec4 a = P.lv_a[lv];
		vec4 b = P.lv_b[lv];
		vec2 u = (p - a.xy) / a.z;
		if (u.x < 0.0 || u.y < 0.0 || u.x >= a.w - 1.0 || u.y >= a.w - 1.0) {
			continue;
		}
		vec2 c0 = floor(u);
		int mask = int(b.z);
		if (!slot_ok(mask, c0) || !slot_ok(mask, c0 + vec2(1.0, 0.0)) || !slot_ok(mask, c0 + vec2(0.0, 1.0)) ||
				!slot_ok(mask, c0 + vec2(1.0))) {
			continue;
		}
		int W = int(a.w);
		vec2 t = mod(u + b.xy, a.w);
		ivec2 t0 = ivec2(floor(t)) % W;
		ivec2 t1 = (t0 + 1) % W;
		vec2 f = u - c0;
		float h00 = texelFetch(heights, ivec3(t0.x, t0.y, lv), 0).r;
		float h10 = texelFetch(heights, ivec3(t1.x, t0.y, lv), 0).r;
		float h01 = texelFetch(heights, ivec3(t0.x, t1.y, lv), 0).r;
		float h11 = texelFetch(heights, ivec3(t1.x, t1.y, lv), 0).r;
		if (min(min(h00, h10), min(h01, h11)) < -1.0e29) {
			continue;
		}
		hg = vec3(mix(mix(h00, h10, f.x), mix(h01, h11, f.x), f.y),
			vec2(mix(h10 - h00, h11 - h01, f.y), mix(h01 - h00, h11 - h10, f.x)) / a.z);
		return true;
	}
	return false;
}

// окраска зоны в точке (оси леса) — как TerraPlantZone.covers
bool covered(Zone Z, vec2 p) {
	vec2 l = vec2(dot(Z.m.xy, p), dot(Z.m.zw, p)) + Z.t.xy;
	ivec2 g = ivec2(floor(l / 2.0));
	ivec2 ch = ivec2(floor(vec2(g) / 32.0)) - Z.a.xy;
	if (ch.x < 0 || ch.y < 0 || ch.x >= Z.a.z || ch.y >= Z.a.w) {
		return false;
	}
	int k = chunks.c[Z.b.x + ch.y * Z.a.z + ch.x];
	if (k < 0) {
		return false;
	}
	ivec2 cl = g - (g / 32) * 32;
	cl = ivec2(cl.x < 0 ? cl.x + 32 : cl.x, cl.y < 0 ? cl.y + 32 : cl.y);
	uint byte_i = uint(k) * 1024u + uint(cl.y * 32 + cl.x);
	return ((cov.w[byte_i >> 2] >> ((byte_i & 3u) * 8u)) & 0xffu) != 0u;
}

// тень крон в точке: 0 — открыто, 1 — у ствола (как TerraGrass._shade_at)
float shade_at(vec2 p) {
	if (P.shade2.z < 0.5) {
		return 0.0;
	}
	int nb = int(P.shade2.y);
	ivec2 b = ivec2(floor((p - P.shade.zw) / P.shade2.x));
	if (b.x < 0 || b.y < 0 || b.x >= nb || b.y >= nb) {
		return 0.0;
	}
	int bi = b.y * nb + b.x;
	uint s0 = bins.b[bi];
	uint s1 = bins.b[bi + 1];
	uint base = uint(nb * nb + 1);
	float sh = 0.0;
	for (uint k = s0; k < s1; k++) {
		vec4 c = crowns.c[bins.b[base + k]];
		float d = length(p - c.xy) / c.z;
		if (d < 1.0) {
			sh = max(sh, 1.0 - d * d);
		}
	}
	return sh;
}

// дальний спад густоты на расстоянии d по горизонтали
float far_keep(float d) {
	return d <= P.lvc.y ? 1.0 : pow(P.lvc.y / d, P.band.z);
}

float edge_fade(float d) {
	float R = P.cam.w;
	return 1.0 - smoothstep(R * (1.0 - P.misc.z), R, d);
}

// растение в промежуточный буфер группы gi: Basis(UP, rot) × масштаб (wx, wy, wx) — строки 3×4 (как буфер MultiMesh
// TRANSFORM_3D)
void put(uint gi, vec3 p, float wx, float wy, float cs, float sn) {
	uvec4 G = groups.g[gi];
	uint idx = atomicAdd(counts.c[gi], 1u);
	if (idx >= G.y) {
		return;
	}
	uint o = (G.x + idx) * 12u;
	staging.d[o + 0u] = cs * wx;
	staging.d[o + 1u] = 0.0;
	staging.d[o + 2u] = sn * wx;
	staging.d[o + 3u] = p.x;
	staging.d[o + 4u] = 0.0;
	staging.d[o + 5u] = wy;
	staging.d[o + 6u] = 0.0;
	staging.d[o + 7u] = p.y;
	staging.d[o + 8u] = -sn * wx;
	staging.d[o + 9u] = 0.0;
	staging.d[o + 10u] = cs * wx;
	staging.d[o + 11u] = p.z;
}

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	if (id.x >= pc.nx || id.y >= pc.nz) {
		return;
	}
	Zone Z = zones.z[pc.zone];
	int gx = pc.gx0 + id.x;
	int gz = pc.gz0 + id.y;
	uint seed = uint(Z.b.w);
	uint h0 = hh(uint(gx) * 0x9e3779b1u ^ hh(uint(gz) * 0x85ebca77u + seed * 0xc2b2ae3du + 0x27d4eb2fu));
	float step = Z.t.z;
	// VP9: сдвиг в клетке — доля jitter яруса трав правил флоры (меньше 1 — ровнее, без проплешин случайных скоплений;
	// у зон без правил — вся клетка)
	float jt = (Z.c.y == 1 && P.flo.w > 0.5) ? clamp(FL(5 + FL_HERB).y, 0.0, 1.0) : 1.0;
	vec2 q = vec2((float(gx) + 0.5 * (1.0 - jt) + jt * u01(hh(h0 ^ 0xa511e9b3u))) * step,
		(float(gz) + 0.5 * (1.0 - jt) + jt * u01(hh(h0 ^ 0x63d83595u))) * step);
	float R = P.cam.w;
	float d2 = length(q - P.cam.xz);
	if (d2 > R) {
		return;
	}
	// LOD (граница с разбросом) и доля: LOD × дальний спад; край радиуса по 3D-расстоянию (не меньше
	// горизонтального) — доля по нему не больше: ранний отказ до выборки высоты. Тень (VP4.1) — своя доля ближе
	// shadow_dist (3D-расстояние не меньше горизонтального).
	float lj = 0.6 + 0.8 * u01(hh(h0 + 0x9e3779b9u));       // граница LOD ±40 %: смена плавная, без линии
	int lod = d2 < P.band.x * lj ? 0 : (d2 < P.band.y * lj ? 1 : 2);
	float ff = far_keep(d2);
	float keep = (lod == 0 ? 1.0 : (lod == 1 ? 0.5 : 0.25)) * ff * P.misc.w;
	float SD = P.shadow.x * lj;                              // граница тени — с тем же разбросом, что у LOD
	bool casts = P.cullp.z > 0.5 && d2 < SD;
	float keep_s = casts ? P.shadow.y * ff * P.misc.w : 0.0;
	float rank = u01(h0);
	if (rank >= max(keep * edge_fade(d2), keep_s)) {
		return;
	}
	// 27.11: растение не возникает разом, а вырастает. Половина растений есть только в полосе LOD 0 (ранг ≥ половины
	// доли), четверть — только до конца LOD 1: у своей границы (с её разбросом) такое растение растёт от 0 до полного
	// размера на последних 45 % пути к ней (было 25 %: на бегу рост был виден). Тень — так же у границы тени. Было: трава и её тени «рисовались на
	// глазах» кругами в 14 и 28 м от камеры.
	float kf = ff * P.misc.w;
	float dapp = rank >= 0.5 * kf ? P.band.x * lj : (rank >= 0.25 * kf ? P.band.y * lj : 1.0e9);
	float grow = dapp < 1.0e8 ? 1.0 - smoothstep(dapp * 0.55, dapp, d2) : 1.0;
	float grow_s = min(grow, 1.0 - smoothstep(SD * 0.55, SD, d2));
	bool flora = Z.c.y == 1;
	int si = -1;
	float g = NONE;
	float water = P.misc.y;
	if (flora) {
		// VP8: флора — земля и пояс до вида (водоёмы и место обитания); без высот или правил — нет
		if (P.cullp.w < 0.5 || P.flo.w < 0.5) {
			return;
		}
		g = height_at(q);
		vec3 hg;
		if (g < -1.0e29 || !coarse_at(q, hg)) {
			return;
		}
		vec2 qw = q + P.flo.xy;
		float wd = fl_water_depth(qw, g);      // высоты — мировые
		si = fl_herb(qw, hg, h0, wd);
		if (wd > -1.0e8) {
			water = g + wd;        // пруд: его уровень
		}
	} else {
		if (!covered(Z, q)) {
			return;
		}
		// вид — по долям состава (остаток до 1 — поляна)
		float pick = u01(hh(h0 + 0x68e31da4u)) * Z.t.w;
		for (int k = 0; k < Z.b.y; k++) {
			pick -= max(0.0, species.s[Z.c.x + k].f.x);
			if (pick <= 0.0) {
				si = k;
				break;
			}
		}
	}
	if (si < 0 || si >= Z.b.y) {
		return;
	}
	Species S = species.s[Z.c.x + si];
	if (S.i.y < 0) {
		return;
	}
	// тень деревьев: под кроной реже (цветы — ещё реже)
	float sh = shade_at(q);
	if (sh > 0.0 && u01(hh(h0 + 0x1b873593u)) < sh * S.f.z) {
		return;
	}
	float y = 0.0;
	float hmax = 1.0e30;
	if (P.cullp.w > 0.5) {
		if (!flora) {
			g = height_at(q);
		}
		if (g < -1.0e29) {
			return;
		}
		// FL9: место обитания относительно воды (TerraForest.habitat_place)
		float base = g;
		if (water > -10000.0) {
			float depth = water - g;
			int hab = S.i.x;
			if (hab == 1) {
				if (!(depth < 1.0 && depth > -0.5)) {
					return;
				}
			} else if (hab == 2) {
				if (!(depth > 0.3)) {
					return;
				}
				hmax = depth - 0.1;
			} else if (hab == 3) {
				if (!(depth > 0.2 && depth < 3.0)) {
					return;
				}
				base = water + 0.015;
			} else if (!(depth < 0.05)) {
				return;
			}
		}
		y = base - P.misc.x;
	}
	vec3 p = vec3(q.x, y, q.y);
	float d = distance(p, P.cam.xyz);
	bool vis = d <= R && rank < keep * edge_fade(d);
	// тень: ближе SD по горизонтали (граница с разбросом — без резкого круга), по высоте — в пределе
	// (и только видимые растения: доля — не больше доли их LOD)
	bool shd = casts && abs(p.y - P.cam.y) < P.shadow.w && d <= R && rank < min(keep_s, keep * edge_fade(d));
	if (!vis && !shd) {
		return;
	}
	int vi = int(hh(h0 + 0x2545f491u) % uint(max(1, Z.b.z)));
	float s0 = 0.8 + 0.4 * u01(hh(h0 + 0x7f4a7c15u));
	float rot = u01(hh(h0 + 0x165667b1u)) * 6.2831853;
	float cs = cos(rot);
	float sn = sin(rot);
	// размер: разброс и рост с LOD — как у клеток ЦП; дальний спад — шире (и чуть выше): покрытие то же
	float fw = clamp(pow(ff, -P.band.w), 1.0, 3.0);
	float fh = clamp(pow(ff, -P.band.w * 0.4), 1.0, 1.6);
	if (vis) {
		float sc = s0 * (1.0 + 0.15 * float(lod)) * max(grow, 0.02);
		float wx = sc * fw;
		float wy = sc * fh;
		if (hmax < 1.0e29) {
			float f = min(1.0, hmax / max(0.05, S.f.y) / wy);   // под водой — не выше поверхности
			wx *= f;
			wy *= f;
		}
		// пирамида видимости (с запасом): шар вокруг растения
		if (P.cullp.y > 0.5) {
			float H = max(0.2, S.f.y * wy);
			vec3 c = p + vec3(0.0, H * 0.5, 0.0);
			float r = H * 0.6 + 0.4 * wx + P.cullp.x;
			for (int k = 0; k < 4; k++) {
				if (dot(P.planes[k].xyz, c) - P.planes[k].w > r) {
					vis = false;
					break;
				}
			}
		}
		if (vis) {
			put(uint(S.i.y + vi * 4 + lod), p, wx, wy, cs, sn);
		}
	}
	if (shd) {
		float sc = s0 * (1.0 + 0.15 * P.shadow.z) * max(grow_s, 0.02);
		float wx = sc * fw;
		float wy = sc * fh;
		if (hmax < 1.0e29) {
			float f = min(1.0, hmax / max(0.05, S.f.y) / wy);
			wx *= f;
			wy *= f;
		}
		put(uint(S.i.y + vi * 4 + 3), p, wx, wy, cs, sn);
	}
}
