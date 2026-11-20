// VP8 (veg_perf_plan.md): правила флоры мира на GPU — построчная копия вычислителя ЦП (TerraFloraRules: хеш, шум,
// входы точки, стопка поясов, состав яруса с пятнами, вариант, размер). Данные — TerraFloraRules.pack (vec4, раскладка
// там же). Включают: terra_flora_gen.glsl (деревья и кусты), terra_grass_gen.glsl (травы, зона флоры),
// terra_flora_map.glsl (карта полога для рельефа). Правка этого файла → сменить метку версии во включающих (.glsl) —
// иначе Godot не переимпортирует их.
// До включения определить: FL(i) — i-й vec4 упакованных правил; можно FL_LAYER_K(l) — густота древесного яруса l ×
// (качество; по умолчанию 1).
// VP9: ярусы pole (жердняк, подрост) и debris (мёртвая древесина, камни), входы pa, pb (пятна трав, куртины), куртины —
// густота × шум, растения не у стволов (fl_blocked).

#ifndef FL_LAYER_K
#define FL_LAYER_K(l) 1.0
#endif

const int FL_HEADER = 12;
const int FL_BIOME_V4 = 7;
const int FL_ENTRY_V4 = 2;
const int FL_INPUTS = 10;
const int FL_CANOPY = 0;
const int FL_UNDER = 1;
const int FL_HERB = 2;
const int FL_POLE = 3;
const int FL_DEBRIS = 4;

uint fl_hh(uint x) {
	x ^= x >> 16;
	x *= 0x7feb352du;
	x ^= x >> 15;
	x *= 0x846ca68bu;
	x ^= x >> 16;
	return x;
}

float fl_u01(uint h) {
	return float(h >> 8) * (1.0 / 16777216.0);
}

uint fl_cell_hash(int gx, int gz, uint s) {
	return fl_hh(uint(gx) * 0x9e3779b1u ^ fl_hh(uint(gz) * 0x85ebca77u + s * 0xc2b2ae3du + 0x27d4eb2fu));
}

float fl_lat(int ix, int iz, uint s) {
	return fl_u01(fl_hh(uint(ix) * 0x8da6b343u ^ fl_hh(uint(iz) * 0xd8163841u + s)));
}

float fl_vnoise(float x, float z, uint s) {
	float fx = floor(x);
	float fz = floor(z);
	int ix = int(fx);
	int iz = int(fz);
	float u = x - fx;
	float v = z - fz;
	u = u * u * u * (u * (u * 6.0 - 15.0) + 10.0);
	v = v * v * v * (v * (v * 6.0 - 15.0) + 10.0);
	float a = fl_lat(ix, iz, s);
	float b = fl_lat(ix + 1, iz, s);
	float c = fl_lat(ix, iz + 1, s);
	float d = fl_lat(ix + 1, iz + 1, s);
	return mix(mix(a, b, u), mix(c, d, u), v);
}

float fl_noise2(vec2 p, float sc, int i) {
	uint s = uint(FL(1).z) + uint(i + 1) * 0x1000193u;
	float a = fl_vnoise(p.x / sc, p.y / sc, s);
	float b = fl_vnoise((p.x + 517.3) / (sc * 0.43), (p.y - 291.7) / (sc * 0.43), s ^ 0x5bd1e995u);
	return a * 0.62 + b * 0.38;
}

// входы точки мира p: hg — (высота уровня bio_level, ∂h/∂x, ∂h/∂z)
void fl_inputs(vec2 p, vec3 hg, out float inp[FL_INPUTS]) {
	vec4 h1 = FL(1);
	vec4 h2 = FL(2);
	vec4 h3 = FL(3);
	vec4 h4 = FL(4);
	float a0 = hg.x - h1.x;
	inp[0] = a0 + (fl_noise2(p, h2.x, 0) - 0.5) * h1.y * clamp(a0 / 300.0, 0.0, 1.0);   // у моря шум поясов слабее
	inp[1] = degrees(atan(length(hg.yz)));
	inp[2] = fl_noise2(p, h2.y, 2);
	inp[3] = fl_noise2(p, h2.z, 3);
	inp[4] = fl_noise2(p, h2.w, 4);
	inp[5] = 0.5 + (p.x * h4.x + p.y * h4.y) * h4.z + (fl_noise2(p, h3.z, 5) - 0.5) * h4.w;
	inp[6] = fl_noise2(p, h3.x, 6);
	inp[7] = fl_noise2(p, h3.y, 7);
	vec4 h11 = FL(11);
	inp[8] = fl_noise2(p, h11.x, 8);
	inp[9] = fl_noise2(p, h11.y, 9);
}

float fl_member(int b, float inp[FL_INPUTS]) {
	int o = FL_HEADER + b * FL_BIOME_V4;
	int nf = int(FL(o).x);
	float m = 1.0;
	for (int k = 0; k < nf; k++) {
		vec4 c = FL(o + 4 + k);
		float x = inp[int(c.x)];
		m *= smoothstep(c.y - c.w, c.y + c.w, x) * (1.0 - smoothstep(c.z - c.w, c.z + c.w, x));
	}
	return m;
}

// пояс по стопке (−1 — пусто)
int fl_biome(float inp[FL_INPUTS], uint h0) {
	float u = fl_u01(fl_hh(h0 + 0x68e31da4u));
	int nb = int(FL(0).x);
	for (int b = 0; b < nb; b++) {
		float m = fl_member(b, inp);
		if (m >= 0.9999 || u < m) {
			return b;
		}
		u = (u - m) / (1.0 - m);
	}
	return -1;
}

float fl_density(int b, int layer) {
	int o = FL_HEADER + b * FL_BIOME_V4;
	vec4 d = FL(o);
	vec4 d3 = FL(o + 3);
	return layer == 0 ? d.y : (layer == 1 ? d.z : (layer == 2 ? d.w : (layer == 3 ? d3.z : d3.w)));
}

// куртины: множитель густоты яруса (шум pb — чащи и прогалины; полог — наоборот; травы — пятна pa), 0..2.5
// GR1: окна полога (TerraFloraRules.gap_keep): доля FL(11).w площади без деревьев полога, где pb выше порога
float fl_gap_keep(float pb) {
	float g = FL(11).w;
	if (g <= 0.0) {
		return 1.0;
	}
	float t1 = 0.49 + (0.5 - g) * 0.6;
	return 1.0 - smoothstep(t1 - 0.04, t1, pb);
}

// без окон полога: «ствол рядом» (fl_trunk_near) - окно у соседней клетки по входам точки q не считается (иначе
// куст у края окна мог встать в ствол: окно у точки, дерево у клетки)
float fl_clump_raw(int layer, float inp[FL_INPUTS]) {
	vec4 k4 = FL(10);
	float k = layer == 0 ? FL(5).w : (layer == 1 ? k4.x : (layer == 2 ? k4.y : (layer == 3 ? k4.z : k4.w)));
	if (k <= 0.0) {
		return 1.0;
	}
	float n = layer == 2 ? inp[8] : inp[9];
	if (layer == 0) {
		n = 1.0 - n;
	}
	return clamp(1.0 + k * (n - 0.5) * 4.0, 0.0, 2.5);
}

float fl_clump(int layer, float inp[FL_INPUTS]) {
	return fl_clump_raw(layer, inp) * (layer == 0 ? fl_gap_keep(inp[9]) : 1.0);
}

// записи — после поясов стопки и состава водоёмов (если есть)
int fl_entry_base() {
	return FL_HEADER + (int(FL(0).x) + int(FL(1).w)) * FL_BIOME_V4;
}

int fl_species_base() {
	return fl_entry_base() + int(FL(0).z) * FL_ENTRY_V4;
}

int fl_species_habitat(int si) {
	return int(FL(fl_species_base() + si).x);
}

// не ближе к стволу, м (мёртвая древесина — clear вида; 0 — по ярусу)
float fl_species_clear(int si) {
	return FL(fl_species_base() + si).z;
}

// растёт ли место обитания hab (0 суша, 1 берег, 2 под водой, 3 на воде) при глубине воды depth (< −1e8 — воды нет)
bool fl_hab_ok(int hab, float depth) {
	if (depth < -1.0e8) {
		return hab == 0;
	}
	if (hab == 1) {
		return depth < 1.0 && depth > -0.5;
	}
	if (hab == 2) {
		return depth > 0.3;
	}
	if (hab == 3) {
		return depth > 0.2 && depth < 3.0;
	}
	return depth < 0.05;
}

// глубина воды водоёмов (пруды) в точке мира p при земле g; −1e9 — не в водоёме
float fl_water_depth(vec2 p, float g) {
	int n = int(FL(7).w);
	int o = fl_species_base() + int(FL(0).y);
	float d = -1.0e9;
	for (int i = 0; i < n; i++) {
		vec4 w = FL(o + i);
		if (distance(p, w.xy) < w.z) {
			d = max(d, w.w - g);
		}
	}
	return d;
}

float fl_patch(int e, float inp[FL_INPUTS]) {
	int o = fl_entry_base() + e * FL_ENTRY_V4;
	vec4 a = FL(o);
	float w = a.y;
	int pi = int(a.z);
	if (pi >= 0 && w > 0.0) {
		float lo = a.w;
		float hi = FL(o + 1).x;
		float x = inp[pi];
		w *= lo < hi ? smoothstep(lo, hi, x) : 1.0 - smoothstep(hi, lo, x);
	}
	return w;
}

// записи яруса пояса: первая, число
ivec2 fl_layer_entries(int b, int layer) {
	int o = FL_HEADER + b * FL_BIOME_V4;
	vec4 e1 = FL(o + 1);
	vec4 e2 = FL(o + 2);
	vec4 e3 = FL(o + 3);
	return layer == 0 ? ivec2(e1.xy) : (layer == 1 ? ivec2(e1.zw) : (layer == 2 ? ivec2(e2.xy) :
		(layer == 3 ? ivec2(e2.zw) : ivec2(e3.xy))));
}

int fl_entry_species(int e) {
	return int(FL(fl_entry_base() + e * FL_ENTRY_V4).x);
}

// вес записи; depth > −5e8 — только виды, растущие при этой глубине воды (водоёмы)
float fl_entry_w(int e, float inp[FL_INPUTS], float depth) {
	float w = fl_patch(e, inp);
	if (depth > -5.0e8 && !fl_hab_ok(fl_species_habitat(fl_entry_species(e)), depth)) {
		return 0.0;
	}
	return w;
}

int fl_pick(int b, int layer, float inp[FL_INPUTS], uint h0, float depth) {
	ivec2 en = fl_layer_entries(b, layer);
	float tot = 0.0;
	for (int k = 0; k < en.y; k++) {
		tot += fl_entry_w(en.x + k, inp, depth);
	}
	if (tot <= 0.0) {
		return -1;
	}
	float r = fl_u01(fl_hh(h0 + 0x9e3779b9u)) * tot;
	for (int k = 0; k < en.y; k++) {
		r -= fl_entry_w(en.x + k, inp, depth);
		if (r < 0.0) {
			return en.x + k;
		}
	}
	return en.x + en.y - 1;
}

int fl_entry_variant(int e, uint h0) {
	int m = int(FL(fl_entry_base() + e * FL_ENTRY_V4 + 1).y);
	int cnt = bitCount(m);
	if (cnt == 0) {
		return 0;
	}
	int k = int(fl_hh(h0 + 0x2545f491u) % uint(cnt));
	for (int i = 0; i < 8; i++) {
		if (((m >> i) & 1) == 1) {
			if (k == 0) {
				return i;
			}
			k--;
		}
	}
	return 0;
}

float fl_entry_scale(int e, uint h0) {
	vec4 a = FL(fl_entry_base() + e * FL_ENTRY_V4 + 1);
	return mix(a.z, a.w, fl_u01(fl_hh(h0 + 0x7f4a7c15u)));
}

// место кандидата клетки яруса (мир, м) и хеш клетки
vec2 fl_cell_point(int layer, int gx, int gz, out uint h0) {
	vec4 L = FL(5 + layer);
	h0 = fl_cell_hash(gx, gz, uint(L.z));
	float j = L.y;
	return vec2((float(gx) + 0.5 * (1.0 - j) + j * fl_u01(fl_hh(h0 ^ 0xa511e9b3u))) * L.x,
		(float(gz) + 0.5 * (1.0 - j) + j * fl_u01(fl_hh(h0 ^ 0x63d83595u))) * L.x);
}

// поляна в точке мира q (край — вперемешку от 0.7 радиуса)
bool fl_in_clearing(vec2 q, uint h0) {
	int n = int(FL(3).w);
	int o = fl_species_base() + int(FL(0).y) + int(FL(7).w);
	for (int i = 0; i < n; i++) {
		vec4 c = FL(o + i);
		float d = distance(q, c.xy);
		if (c.z < 0.0) {             // 13.11: срубленное дерево (TerraFloraRules.cuts) — точное место кандидата
			if (d < -c.z) {
				return true;
			}
			continue;
		}
		if (d < c.z && fl_u01(fl_hh(h0 + 0x6c8e9cf5u)) < 1.0 - smoothstep(0.7 * c.z, c.z, d)) {
			return true;
		}
	}
	return false;
}

// ствол яруса L ближе r к точке q — клетки вокруг (n = 2: 2×2 ближайших, 3: 3×3); растёт ли дерево клетки — по
// густоте пояса b, куртинам и FL_LAYER_K точки q (как TerraFloraRules._trunk_near)
// GR1: пояс клетки - свой (по её хешу, входы точки q): у широколиственного полог 0.36, у смешанного 0.72 - пояс
// точки q врал на краях поясов (куст вставал в ствол дерева соседнего пояса)
bool fl_trunk_near(int L, vec2 q, int b, float inp[FL_INPUTS], float r, int n) {
	float ck = fl_clump_raw(L, inp) * FL_LAYER_K(L) * 1.05;     // запас: куртины у клетки по входам точки q (±1-2%)
	if (r <= 0.0 || ck <= 0.0) {
		return false;
	}
	float st = FL(5 + L).x;
	int gx = n == 2 ? int(floor(q.x / st - 0.5)) : int(floor(q.x / st)) - 1;
	int gz = n == 2 ? int(floor(q.y / st - 0.5)) : int(floor(q.y / st)) - 1;
	for (int dz = 0; dz < n; dz++) {
		for (int dx = 0; dx < n; dx++) {
			uint hc;
			vec2 qc = fl_cell_point(L, gx + dx, gz + dz, hc);
			if (distance(qc, q) >= r) {
				continue;
			}
			int bc = fl_biome(inp, hc);
			if (bc >= 0 && fl_u01(fl_hh(hc + 0x1b873593u)) < fl_density(bc, L) * ck) {
				return true;
			}
		}
	}
	return false;
}

// не у стволов: подлесок — у дерева canopy и жерди, жердь — у дерева canopy, мёртвая древесина — у обоих
bool fl_blocked(int layer, vec2 q, int b, float inp[FL_INPUTS], int e) {
	float rs = fl_species_clear(fl_entry_species(e));
	if (layer == 1) {
		return fl_trunk_near(0, q, b, inp, max(FL(6).w, rs), 2) || fl_trunk_near(3, q, b, inp, max(FL(11).z, rs), 2);
	}
	if (layer == 3) {
		return fl_trunk_near(0, q, b, inp, max(FL(8).w, rs), 2);
	}
	if (layer == 4) {
		float r = max(FL(9).w, rs);
		int n = r > 0.5 * min(FL(5).x, FL(8).x) ? 3 : 2;
		return fl_trunk_near(0, q, b, inp, r, n) || fl_trunk_near(3, q, b, inp, r, n);
	}
	return false;
}

// растение яруса в точке q (хеш h0, входы inp): номер записи состава или −1
int fl_plant(int layer, vec2 q, uint h0, float inp[FL_INPUTS], out int biome) {
	biome = fl_biome(inp, h0);
	if (biome < 0) {
		return -1;
	}
	uint kc = layer == 2 ? 0x4cf5ad43u : 0x1b873593u;
	float dk = layer == 2 ? 1.0 : FL_LAYER_K(layer);
	if (fl_u01(fl_hh(h0 + kc)) >= fl_density(biome, layer) * fl_clump(layer, inp) * dk) {
		return -1;
	}
	int e = fl_pick(biome, layer, inp, h0, -1.0e9);
	if (e < 0) {
		return -1;
	}
	if (layer != 2 && fl_in_clearing(q, h0)) {
		return -1;
	}
	if (layer != 2 && layer != 0 && fl_blocked(layer, q, biome, inp, e)) {
		return -1;
	}
	return e;
}

// травы: вид в точке мира q (хеш h0, −1 — нет); depth — глубина воды водоёма (fl_water_depth): в водоёме и у самого
// уреза (глубже −0.6 м) — состав водоёмов (только виды, растущие при этой глубине)
int fl_herb(vec2 q, vec3 hg, uint h0, float depth) {
	float inp[FL_INPUTS];
	fl_inputs(q, hg, inp);
	int wi = int(FL(1).w) > 0 ? int(FL(0).x) : -1;
	if (wi >= 0 && depth > -0.6) {
		if (fl_u01(fl_hh(h0 + 0x4cf5ad43u)) >= fl_density(wi, 2)) {
			return -1;
		}
		int ew = fl_pick(wi, 2, inp, h0, depth);
		return ew >= 0 ? fl_entry_species(ew) : -1;
	}
	int b;
	int e = fl_plant(2, q, h0, inp, b);
	return e >= 0 ? fl_entry_species(e) : -1;
}
