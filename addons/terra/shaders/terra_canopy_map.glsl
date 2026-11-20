#[compute]
#version 450
// FL1 (forest_light_plan.md): карта полога у камеры для видимости неба и тени солнца сквозь кроны (TerraFloraTrees,
// terra_canopy.gdshaderinc). Два прохода:
// 1. CELLS — поток на клетку яруса (canopy, under, pole) в окне: те же правила, хеши, вода и поляны, что
//    terra_flora_gen.glsl (дерево есть там же, где его рисуют), → крона дерева: центр xz (локальные м), радиус, низ и
//    верх над землёй (м), листовой индекс кроны (LAI: площадь листьев на площадь проекции кроны, по виду и времени
//    года) — в буфер клеток (2 vec4 на клетку; нет дерева — радиус 0). FL5: во втором vec4 ещё высота земли (локальная
//    y, как у экземпляров terra_flora_gen.glsl) и вариант — заместители деревьев для лучей (TerraRtForest).
// 2. SPLAT — поток на тексель: кроны соседних клеток трёх ярусов — эллипсоид: толщина листвы в столбе ∝ √(1 − (d/R)²),
//    в среднем по проекции — LAI кроны (× 1.5 в центре); низ и верх кроны в столбе — середина ∓ полувысота · √(…).
//    Тексель: r — LAI столба (сумма крон), g — LAI · низ, b — LAI · верх (м над землёй; делится на r после выборки —
//    так мипы и билинейная выборка усредняют правильно), a — LAI подлеска (кусты: низкие, отдельно для трав). Сумма
//    перекрывающихся крон мягко ограничена: L = 7 · (1 − exp(−Σ / 7)).
// Оси — оси узла (локальные м), правила — в мировых (локальные + начало). Мипы — terra_canopy_mip.glsl.
// terra_flora.glsl.inc: v8 (метка версии: правка включаемого файла → сменить, иначе Godot не переимпортирует)

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, std140) uniform Params {
	vec4 win;        // угол окна x, z (локальные м), шаг текселя (м), текселей на сторону
	vec4 org;        // начало мира x, z, origin_y, уровней высот
	vec4 misc;       // bio_level, уровень моря (мир; < −10000 — нет), множитель LAI, 0
	vec4 lk0;        // густота ярусов × (canopy, under, herb, pole) — как в terra_flora_gen.glsl
	vec4 rmax;       // наибольший радиус кроны яруса (canopy, under, 0, pole), м
	ivec4 cells[4];  // клетки яруса (canopy, under, —, pole): первая gx, gz (мир), число nx, nz
	ivec4 coff;      // начало яруса в буфере клеток (клеток): canopy, under, —, pole
	vec4 lv_a[24];
	vec4 lv_b[24];
} P;

layout(set = 0, binding = 1) uniform sampler2DArray heights;
layout(set = 0, binding = 2, std430) restrict readonly buffer Rules { vec4 r[]; } rules;
// вариант → крона при размере 1: радиус (м), низ, верх над основанием (м), LAI (по времени года; 0 — не в карте)
layout(set = 0, binding = 3, std430) restrict readonly buffer Crowns { vec4 c[]; } crowns;
layout(set = 0, binding = 4, std430) restrict readonly buffer SPV { ivec4 s[]; } spv;   // вид правил → (первый вариант, вариантов, 0, 0)
layout(set = 0, binding = 5, std430) restrict buffer Cells { vec4 d[]; } cellbuf;
layout(rgba16f, set = 0, binding = 6) uniform restrict writeonly image2D outp;

layout(push_constant, std430) uniform PC {
	int mode;        // 0 — CELLS, 1 — SPLAT
	int layer;       // CELLS: ярус
	int pad0;
	int pad1;
} pc;

#define FL(i) rules.r[i]
#define FL_LAYER_K(l) ((l) < 4 ? P.lk0[l] : 1.0)
// 13.11: срубленные деревья (cuts) — в полянах
#include "terra_flora.glsl.inc"

const float NONE = -1.0e30;
const float LAI_CAP = 7.0;       // предел LAI столба (густой лес 5–7)
const int WIN = 3;
const float SLOT = 256.0;

bool slot_ok(int mask, vec2 c) {
	int bit = int(floor(c.y / SLOT)) * WIN + int(floor(c.x / SLOT));
	return ((mask >> bit) & 1) == 1;
}

// высота уровня lv (как terra_flora_gen.glsl)
float height_level(vec2 p, int lv, out bool ok, out vec2 g) {
	vec4 a = P.lv_a[lv];
	vec4 b = P.lv_b[lv];
	vec2 u = (p - a.xy) / a.z;
	ok = false;
	g = vec2(0.0);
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
	g = vec2(mix(h10 - h00, h11 - h01, f.y), mix(h01 - h00, h11 - h10, f.x)) / a.z;
	return mix(mix(h00, h10, f.x), mix(h01, h11, f.x), f.y);
}

float height_at(vec2 p) {
	int n = int(P.org.w);
	for (int lv = 0; lv < n; lv++) {
		bool ok;
		vec2 g;
		float h = height_level(p, lv, ok, g);
		if (ok) {
			return h;
		}
	}
	return NONE;
}

bool coarse_at(vec2 p, out vec3 hg) {
	int n = int(P.org.w);
	for (int lv = int(P.misc.x); lv < n; lv++) {
		bool ok;
		vec2 g;
		float h = height_level(p, lv, ok, g);
		if (ok) {
			hg = vec3(h, g);
			return true;
		}
	}
	hg = vec3(0.0);
	return false;
}

// крона дерева клетки (gx, gz) яруса: (x, z локальные, радиус, LAI), (низ, верх над землёй, земля y локальная, вариант);
// нет — радиус 0
void tree_of(int layer, int gx, int gz, out vec4 a, out vec4 b) {
	a = vec4(0.0);
	b = vec4(0.0);
	uint h0;
	vec2 qw = fl_cell_point(layer, gx, gz, h0);
	vec2 q = qw - P.org.xy;
	vec3 hg;
	if (!coarse_at(q, hg)) {
		return;
	}
	float inp[FL_INPUTS];
	fl_inputs(qw, hg, inp);
	int biome;
	int e = fl_plant(layer, qw, h0, inp, biome);
	if (e < 0) {
		return;
	}
	ivec4 sp = spv.s[fl_entry_species(e)];
	if (sp.y <= 0) {
		return;
	}
	int sv = sp.x + min(fl_entry_variant(e, h0), sp.y - 1);
	vec4 C = crowns.c[sv];
	if (C.w <= 0.0 || C.x <= 0.0) {
		return;
	}
	float g = height_at(q);
	if (g < -1.0e29) {
		return;
	}
	// вода — как terra_flora_gen.glsl: дерево не ближе 0.3 м над водой
	float sea = P.misc.y;
	if ((sea > -10000.0 && sea - g > -0.3) || fl_water_depth(qw, g) > -0.3) {
		return;
	}
	float s = fl_entry_scale(e, h0);
	a = vec4(q, C.x * s, C.w * P.misc.z);
	b = vec4(C.y * s, C.z * s, g - P.org.z, float(sv));
}

void splat(int layer, vec2 q, inout vec4 acc, inout float under) {
	float st = FL(5 + layer).x;
	ivec4 cl = P.cells[layer];
	if (cl.z <= 0 || cl.w <= 0) {
		return;
	}
	vec2 qw = q + P.org.xy;
	int k = int(ceil(P.rmax[layer] / st)) + 1;
	k = min(k, 4);
	int cx = int(floor(qw.x / st));
	int cz = int(floor(qw.y / st));
	for (int dz = -k; dz <= k; dz++) {
		for (int dx = -k; dx <= k; dx++) {
			int ix = cx + dx - cl.x;
			int iz = cz + dz - cl.y;
			if (ix < 0 || iz < 0 || ix >= cl.z || iz >= cl.w) {
				continue;
			}
			int ci = (P.coff[layer] + iz * cl.z + ix) * 2;
			vec4 a = cellbuf.d[ci];
			if (a.z <= 0.0) {
				continue;
			}
			float d = distance(q, a.xy);
			if (d >= a.z) {
				continue;
			}
			float t = sqrt(1.0 - (d * d) / (a.z * a.z));
			float l = 1.5 * a.w * t;
			vec4 b = cellbuf.d[ci + 1];
			float mid = 0.5 * (b.x + b.y);
			float hh = 0.5 * (b.y - b.x) * t;
			acc += vec4(l, l * (mid - hh), l * (mid + hh), 0.0);
			if (layer == FL_UNDER) {
				under += l;
			}
		}
	}
}

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	if (pc.mode == 0) {
		ivec4 cl = P.cells[pc.layer];
		if (id.x >= cl.z || id.y >= cl.w) {
			return;
		}
		vec4 a;
		vec4 b;
		tree_of(pc.layer, cl.x + id.x, cl.y + id.y, a, b);
		int ci = (P.coff[pc.layer] + id.y * cl.z + id.x) * 2;
		cellbuf.d[ci] = a;
		cellbuf.d[ci + 1] = b;
		return;
	}
	int N = int(P.win.w);
	if (id.x >= N || id.y >= N) {
		return;
	}
	vec2 q = P.win.xy + (vec2(id) + 0.5) * P.win.z;
	vec4 acc = vec4(0.0);
	float under = 0.0;
	splat(FL_CANOPY, q, acc, under);
	splat(FL_POLE, q, acc, under);
	splat(FL_UNDER, q, acc, under);
	acc.a = under;
	// перекрытие крон соседей: LAI столба мягко ограничен (кроны в лесу не громоздятся одна на другую без предела)
	if (acc.r > 1e-4) {
		float L = LAI_CAP * (1.0 - exp(-acc.r / LAI_CAP));
		acc *= L / acc.r;
	}
	imageStore(outp, id, acc);
}
