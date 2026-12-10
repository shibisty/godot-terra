#[compute]
#version 450
// VP8 / VP3 (veg_perf_plan.md): деревья и кусты по правилам флоры на GPU (TerraFloraTrees). Поток — клетка сетки
// яруса (canopy / under) в мире: кандидат клетки (сдвиг по хешу), ранний отказ — дальше радиуса и вне пирамиды
// видимости (отрезок по высоте; для теней — пирамида шире на shadow_margin), затем правила (terra_flora.glsl.inc:
// пояс по высоте и уклону грубого уровня высот, шумам и теплу → густота, вид, вариант, размер) → высота земли
// (TerraGpuHeights, самый подробный уровень) → вода (море и пруды: дерево — не ближе 0.3 м над водой) → представление
// по высоте дерева на экране (px = H · масштаб · vk / d, граница — с разбросом ±jitter на дерево): сетка LOD 0 / 1 / 2
// (пороги LOD 0–1 × lod_scale), дальше — воксели (уровень — по размеру вокселя на экране ≥ voxel_px, не подробнее
// первого уровня варианта), за порогом конца — ничего (M2: полог регионами). Тень — отдельные группы «только тень»:
// деревья ближе shadow_dist в пирамиде шире на shadow_margin — сеткой LOD 2 (крупные на экране, ≥ shadow_mesh_px) или
// вокселями уровня тени. Принятое — в промежуточный буфер группы (вариант × представление; atomicAdd, не больше
// ёмкости; счётчик растёт и сверх — ёмкость подбирается по нему); перенос в indirect MultiMesh —
// terra_grass_scatter.glsl. Оси — оси узла (локальные м рельефа); правила — в мировых (локальные + начало).
// VP9: ярусы canopy, under, pole (жердняк, подрост), debris (мёртвая древесина, камни); густота яруса × lk (качество);
// у варианта — шар отсечения (центр по высоте, радиус), опускание (м и на уклон), наклон по земле (валежник, ветки,
// камни), множитель конца леса (мелкие — раньше). Отбор Hi-Z — отдельным проходом каждый кадр (terra_flora_hiz.glsl).
// terra_flora.glsl.inc: v8 (метка версии: правка включаемого файла → сменить, иначе Godot не переимпортирует)

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, std140) uniform Params {
	vec4 cam;        // xyz — камера (локальные м), w — наибольший радиус
	vec4 camw;       // начало мира x, z (мир = локальные + начало), origin_y, уровень моря (мир; < −10000 — нет)
	vec4 view;       // vk (пикс. на м высоты / м дальности), voxel_px, lod_scale, разброс границ (доля)
	vec4 px;         // пороги высоты дерева на экране: LOD 0 → 1, LOD 1 → 2, начало вокселей (наименьшее), конец леса
	vec4 shadow;     // дальность теней деревьев (м, по горизонтали), порог сетки тени (пикс.), запас пирамиды тени (м), тени 1/0
	vec4 cull;       // запас отсечения (м), отсекать 1/0, есть высоты 1/0, уровней высот
	vec4 misc;       // опускание вдали (м на м), его предел (м), bio_level, воксели вкл 1/0
	vec4 yr;         // высота камеры над землёй (м), y низа и верха отрезка раннего отбора (локальные м), 0
	vec4 thin;       // прореживание дальних (воксели): ниже этой высоты на экране (пикс.; 0 — нет) доля (px / x)^z, не
	                 // меньше y; оставшиеся — шире на 1 / √доли (покрытие то же); w — VP10: уровень вокселей вдали — по
	                 // вокселю × w ниже x, плавно до × 1 к 3x (TerraFloraTrees.far_coarse)
	vec4 occl;       // заслон рельефом: дальше этого (м) — проверка луча глаз → верх дерева по высотам, выборок, запас (м), вкл 1/0
	vec4 lk0;        // VP9: густота ярусов × (canopy, under, herb, pole)
	vec4 lk1;        // VP9: debris; VP10: y — начало вокселей (клетка первого уровня — y · voxel_px на экране), 0, 0
	vec4 planes[4];  // пирамида видимости (локальные оси, нормали наружу): снаружи, если dot(n, p) − w > r
	vec4 lv_a[24];   // TerraGpuHeights.uniforms: угол окна (локальные м), шаг, сторона слоя
	vec4 lv_b[24];   // сдвиг тора (тексели), маска слотов
} P;

layout(set = 0, binding = 1) uniform sampler2DArray heights;
layout(set = 0, binding = 2, std430) restrict readonly buffer Rules { vec4 r[]; } rules;
// вариант (вид × вариант правил): A = (высота H, LOD_K, SH_MESH_K вида, VP10: готов > 0 — множитель начала вокселей
// вида VOX_START_K, 0 — сетки строятся),
// B = (клетка вокселей уровней 0..3, м; 0 — уровня нет), C = (клетка уровня 4, первый уровень (−1 — вокселей нет),
// уровень тени, уровней), D = (вид правил, вариант, центр шара по высоте, радиус шара — при размере 1),
// E = (опускание, м; опускание на уклон, м; наклон по земле 0..1; множитель конца леса)
layout(set = 0, binding = 3, std430) restrict readonly buffer SV { vec4 v[]; } svt;
layout(set = 0, binding = 4, std430) restrict readonly buffer SPV { ivec4 s[]; } spv;   // вид правил → (первый вариант, вариантов, 0, 0)
layout(set = 0, binding = 5, std430) restrict readonly buffer Groups { uvec4 g[]; } groups;   // начало в staging, ёмкость
layout(set = 0, binding = 6, std430) restrict buffer Counts { uint c[]; } counts;
layout(set = 0, binding = 7, std430) restrict writeonly buffer Staging { float d[]; } staging;

layout(push_constant, std430) uniform PC {
	int layer;
	int gx0;
	int gz0;
	int nx;
	int nz;
	int pad0;
	int pad1;
	int pad2;
} pc;

#define FL(i) rules.r[i]
#define FL_LAYER_K(l) ((l) < 4 ? P.lk0[l] : P.lk1.x)
// 13.11: срубленные деревья (cuts) — в полянах
#include "terra_flora.glsl.inc"

const float NONE = -1.0e30;
const int WIN = 3;
const float SLOT = 256.0;
const int SLOTS = 10;            // представлений на вариант: LOD 0, 1, 2, воксели 0..4, тень сеткой, тень вокселями
const int SH_MESH = 8;
const int SH_VOX = 9;
const int SVS = 5;               // vec4 на вариант

bool slot_ok(int mask, vec2 c) {
	int bit = int(floor(c.y / SLOT)) * WIN + int(floor(c.x / SLOT));
	return ((mask >> bit) & 1) == 1;
}

// высота уровня lv (как terra_height.gdshaderinc): билинейно по 4 текселям; g — ∂h/∂x, ∂h/∂z в ячейке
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

// самый подробный уровень с данными
float height_at(vec2 p) {
	int n = int(P.cull.w);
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

// высота и уклон уровня bio_level (как TerraFloraRules.coarse_at; нет слота — грубее)
bool coarse_at(vec2 p, out vec3 hg) {
	int n = int(P.cull.w);
	for (int lv = int(P.misc.z); lv < n; lv++) {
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

// отрезок по высоте [y0, y1] в точке q (шар радиуса r по краям) — в пирамиде (с запасом m)
bool column_in(vec2 q, float y0, float y1, float m) {
	for (int k = 0; k < 4; k++) {
		vec4 pl = P.planes[k];
		float a = dot(pl.xyz, vec3(q.x, y0, q.y)) - pl.w;
		float b = dot(pl.xyz, vec3(q.x, y1, q.y)) - pl.w;
		if (min(a, b) > m) {
			return false;
		}
	}
	return true;
}

// заслон рельефом: луч от глаза к верху дерева (точки чаще у глаза — ближние гребни заслоняют больше); рельеф выше луча
// на запас — дерево не видно (Hi-Z и заслон кронами — M2)
bool terrain_hides(vec3 top) {
	int n = int(P.occl.y);
	vec3 a = P.cam.xyz;
	for (int i = 1; i <= n; i++) {
		float t = float(i) / float(n + 1);
		t *= t;
		vec3 c = mix(a, top, t);
		float g = height_at(c.xz);
		if (g > -1.0e29 && g - P.camw.z > c.y + P.occl.z) {
			return true;
		}
	}
	return false;
}

bool sphere_in(vec3 c, float r) {
	for (int k = 0; k < 4; k++) {
		if (dot(P.planes[k].xyz, c) - P.planes[k].w > r) {
			return false;
		}
	}
	return true;
}

// дерево в промежуточный буфер группы: T · Basis(UP, rot) × (sw, s, sw) — строки 3×4 (как буфер MultiMesh
// TRANSFORM_3D); T — наклон по земле (VP9: валежник, ветки, камни; без наклона — единичный)
void put(int gi, vec3 p, float s, float sw, float cs, float sn, mat3 T) {
	uvec4 G = groups.g[gi];
	uint idx = atomicAdd(counts.c[gi], 1u);
	if (idx >= G.y) {
		return;
	}
	mat3 B = T * mat3(vec3(cs * sw, 0.0, -sn * sw), vec3(0.0, s, 0.0), vec3(sn * sw, 0.0, cs * sw));
	uint o = (G.x + idx) * 12u;
	staging.d[o + 0u] = B[0].x;
	staging.d[o + 1u] = B[1].x;
	staging.d[o + 2u] = B[2].x;
	staging.d[o + 3u] = p.x;
	staging.d[o + 4u] = B[0].y;
	staging.d[o + 5u] = B[1].y;
	staging.d[o + 6u] = B[2].y;
	staging.d[o + 7u] = p.y;
	staging.d[o + 8u] = B[0].z;
	staging.d[o + 9u] = B[1].z;
	staging.d[o + 10u] = B[2].z;
	staging.d[o + 11u] = p.z;
}

float vox_cell(int sv, int lv) {
	vec4 b = svt.v[sv * SVS + 1];
	return lv == 0 ? b.x : (lv == 1 ? b.y : (lv == 2 ? b.z : (lv == 3 ? b.w : svt.v[sv * SVS + 2].x)));
}

// наклон по земле: поворот UP → нормаль (доля k), нормаль — по высотам подробного уровня ±1 м (как TerraFloraTrees.tilt_basis)
mat3 tilt_basis(vec2 q, float k) {
	if (k <= 0.0) {
		return mat3(1.0);
	}
	float hx0 = height_at(q - vec2(1.0, 0.0));
	float hx1 = height_at(q + vec2(1.0, 0.0));
	float hz0 = height_at(q - vec2(0.0, 1.0));
	float hz1 = height_at(q + vec2(0.0, 1.0));
	if (min(min(hx0, hx1), min(hz0, hz1)) < -1.0e29) {
		return mat3(1.0);
	}
	vec3 n = normalize(vec3(-(hx1 - hx0) * 0.5 * k, 1.0, -(hz1 - hz0) * 0.5 * k));
	vec3 ax = cross(vec3(0.0, 1.0, 0.0), n);
	float sa = length(ax);
	if (sa < 1e-5) {
		return mat3(1.0);
	}
	ax /= sa;
	float ca = n.y;
	// Родриг: R = I·c + (1 − c)·a·aᵀ + s·[a]×
	mat3 K = mat3(vec3(0.0, ax.z, -ax.y), vec3(-ax.z, 0.0, ax.x), vec3(ax.y, -ax.x, 0.0));
	return mat3(ca) + (1.0 - ca) * outerProduct(ax, ax) + sa * K;
}

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	if (id.x >= pc.nx || id.y >= pc.nz) {
		return;
	}
	int layer = pc.layer;
	uint h0;
	vec2 qw = fl_cell_point(layer, pc.gx0 + id.x, pc.gz0 + id.y, h0);
	vec2 q = qw - P.camw.xy;
	float dh = length(q - P.cam.xz);
	if (dh > P.cam.w) {
		return;
	}
	// ранний отбор: столб от низа до верха (земля неизвестна) в пирамиде; тень — ближе shadow_dist, пирамида шире
	bool cull = P.cull.y > 0.5;
	bool may_vis = !cull || column_in(q, P.yr.y, P.yr.z, 40.0 + P.cull.x);
	bool may_sh = P.shadow.w > 0.5 && dh < P.shadow.x && (!cull || column_in(q, P.yr.y, P.yr.z, 40.0 + P.shadow.z));
	if (!may_vis && !may_sh) {
		return;
	}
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
	vec4 A = svt.v[sv * SVS];
	if (A.w < 0.5) {
		return;                  // сетки варианта ещё строятся
	}
	vec4 C = svt.v[sv * SVS + 2];
	vec4 D = svt.v[sv * SVS + 3];
	vec4 E = svt.v[sv * SVS + 4];
	float s = fl_entry_scale(e, h0);
	float H = A.x * s;
	float vk = P.view.x;
	float jit = 1.0 + P.view.w * (2.0 * fl_u01(fl_hh(h0 + 0x3c6ef372u)) - 1.0);
	bool vox = P.misc.w > 0.5 && C.y >= 0.0;
	// начало вокселей: клетка первого уровня — lk1.y · voxel_px на экране (VP10: 2.5, было 2; не меньше порога px.z);
	// без вокселей — конец леса там
	float pv = vox ? max(P.px.z, P.lk1.y * A.w * P.view.y * A.x / max(vox_cell(sv, int(C.y)), 1e-3)) : P.px.z;
	// VP9: мелкие (жердняк, подрост, кусты, мёртвая древесина) кончаются раньше: конец леса × E.w (не раньше начала
	// вокселей)
	float pend = vox ? min(P.px.w * E.w, pv) : pv;
	// дальше конца леса (по горизонтали — оценка сверху) и дальше тени — нет
	if (H * vk / max(dh, 0.1) * jit < pend && !may_sh) {
		return;
	}
	float g = height_at(q);
	if (g < -1.0e29) {
		return;
	}
	// вода: море и пруды — дерево не ближе 0.3 м над водой (высоты — мировые)
	float sea = P.camw.w;
	if ((sea > -10000.0 && sea - g > -0.3) || fl_water_depth(qw, g) > -0.3) {
		return;
	}
	vec3 p = vec3(q.x, g - P.camw.z, q.y);
	// опускание: своё варианта (мёртвая древесина, камни) и на уклоне (нижний край ствола), вдали (рельеф грубее)
	p.y -= (E.x + E.y * length(hg.yz)) * s;
	float d = max(distance(p + vec3(0.0, 0.5 * H, 0.0), P.cam.xyz), 0.1);
	p.y -= min(P.misc.y, d * P.misc.x);
	float hk = H * vk / d * jit;
	float rot = fl_u01(fl_hh(h0 + 0x165667b1u)) * 6.2831853;
	float cs = cos(rot);
	float sn = sin(rot);
	mat3 T = tilt_basis(q, E.z);
	float R = D.w * s;
	vec3 c = p + T[1] * (D.z * s);
	float ls = P.view.z * A.y;          // VP9: дальности сеток LOD 0–1 × по виду (A.y = LOD_K)
	// 27.11: подробнее по взгляду. Вектор (yr.w, lk1.w) — направление взгляда по горизонтали × прибавка k: в конусе
	// ±23° от взгляда пороги сеток и импостера считаются как для дерева в (1 + k) раз выше на экране (LOD 0 — дальше),
	// к ±57° — плавно до × 0.8 (по бокам и за спиной — грубее); ближе 4–10 м — как в конусе (у ног не переключать
	// поворотом головы). На конец леса, воксели и тени не действует.
	float lsv = ls;
	vec2 fv = vec2(P.yr.w, P.lk1.w);
	float fk = length(fv);
	vec2 td = p.xz - P.cam.xz;
	float tl = length(td);
	// 27.11: вблизи — подробнее: пороги сеток × (1 + 2 · (1 − smoothstep(8, 30, дальность))). Мелкие растения (куст 3 м
	// менял сетку в 8.6 м, а запаса окна плавной смены на ход камеры между размещениями там не хватало — щелчок прямо
	// перед лицом) меняют её не ближе ~18 м. Тот же множитель — в terra_plant.gdshaderinc (plant_lod_near).
	if (P.lk1.z > 0.0) {
		lsv *= 1.0 + 2.0 * (1.0 - smoothstep(8.0, 30.0, tl));
	}
	if (fk > 1e-3) {
		float ca = tl > 1e-3 ? dot(td / tl, fv / fk) : 1.0;
		float w = max(smoothstep(0.55, 0.92, ca), 1.0 - smoothstep(10.0, 30.0, tl));
		lsv *= mix(0.8, 1.0 + fk, w);
	}
	if (may_vis && hk >= pend && (!cull || sphere_in(c, R + P.cull.x))) {
		int slot = -1;
		// 27.11: плавная смена LOD. У порогов сеток (px.x: LOD 0 ↔ 1, px.y: LOD 1 ↔ 2) дерево идёт в оба представления;
		// ширина экземпляра несёт uA / uB — высоту на экране к порогу (terra_plant.gdshaderinc: plant_lod_blend считает
		// по ней долю каждый кадр). Окно шире полосы lk1.z на запас хода камеры между размещениями (2.5 м), не шире 1.6.
		float uA = hk * lsv / max(P.px.x, 1e-3);
		float uB = hk * lsv / max(P.px.y, 1e-3);
		float win = P.lk1.z > 0.0 ? min((1.0 + P.lk1.z) * (1.0 + 2.5 / max(d - 2.5, 1.0)), 1.6) : 1.0;
		int pair = 0;
		if (win > 1.0 && uA > 1.0 / win && uA < win) {
			slot = 0;
			pair = 1;
		} else if (uA >= 1.0) {
			slot = 0;
		} else if (win > 1.0 && hk >= pv && uB > 1.0 / win && uB < win) {
			slot = 1;
			pair = 2;
		} else if (uB >= 1.0) {
			slot = 1;
		} else if (hk >= pv) {
			slot = 2;
		} else if (vox) {
			// уровень вокселей: самый подробный (не подробнее первого), чей воксель на экране не мельче voxel_px
			int nl = int(C.w);
			int lv = int(C.y);
			// VP10: вдали — грубее (TerraFloraTrees._vpx)
			float vpx = P.view.y;
			if (P.thin.w > 1.0 && P.thin.x > 0.0) {
				vpx *= mix(P.thin.w, 1.0, smoothstep(P.thin.x, 3.0 * P.thin.x, hk));
			}
			while (lv < nl - 1 && vox_cell(sv, lv) * s * vk / d < vpx) {
				lv++;
			}
			slot = 3 + lv;
		}
		if (slot >= 0 && cull && P.occl.w > 0.5 && d > P.occl.x && terrain_hides(c + vec3(0.0, R, 0.0))) {
			slot = -1;
		}
		float sw = s;
		if (slot >= 3 && P.thin.x > 0.0 && hk < P.thin.x * E.w) {
			// дальние мелкие на экране — реже и шире (полог тот же, вершин меньше)
			float keep = clamp(pow(hk / (P.thin.x * E.w), P.thin.z), P.thin.y, 1.0);
			if (fl_u01(fl_hh(h0 + 0x51ed27aau)) >= keep) {
				slot = -1;
			}
			sw = s * min(1.6, inversesqrt(keep));
		}
		if (slot >= 0 && pair == 1) {
			float ew = s * (1.01 + 0.48 * clamp(log(uA) / (2.0 * log(1.6)) + 0.5, 0.0, 1.0));
			put(sv * SLOTS + 0, p, s, ew, cs, sn, T);
			put(sv * SLOTS + 1, p, s, ew, cs, sn, T);
		} else if (slot >= 0 && pair == 2) {
			float ew = s * (1.52 + 0.48 * clamp(log(uB) / (2.0 * log(1.6)) + 0.5, 0.0, 1.0));
			put(sv * SLOTS + 1, p, s, ew, cs, sn, T);
			put(sv * SLOTS + 2, p, s, ew, cs, sn, T);
		} else if (slot >= 0) {
			put(sv * SLOTS + slot, p, s, sw, cs, sn, T);
		}
	}
	// тень — ближе shadow_dist × доля вида (D.x: жердняк, кусты, мёртвая древесина — ближе)
	if (may_sh && length(p.xz - P.cam.xz) < P.shadow.x * D.x && (!cull || sphere_in(c, R + P.shadow.z))) {
		bool mesh = !vox || C.z < 0.0 || hk * ls >= P.shadow.y * A.z;     // A.z — порог тени сеткой × по виду
		// 27.11: тень не возникает разом на границе своей дальности (кусты — 30 м, жердняк — 75 м): растение-тень
		// вырастает от 0 на последних 20 % пути к границе
		float sg = s * max(1.0 - smoothstep(0.8, 1.0, length(p.xz - P.cam.xz) / max(P.shadow.x * D.x, 1.0)), 0.02);
		put(sv * SLOTS + (mesh ? SH_MESH : SH_VOX), p, sg, sg, cs, sn, T);
	}
}
