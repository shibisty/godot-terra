#[compute]
#version 450
// Terra V2: дюны на видеокарте. Модель — та же, что terracore dunes.cpp (клеточный автомат Вернера, Werner 1995:
// плиты песка slab м, тень за гребнем, прыжки по ветру jump клеток, осаждение p_sand / p_bare, в тени — всегда,
// осыпание круче угла откоса). Перенос на видеокарту — по схеме Taylor & Keyser 2023 «Real-Time Sand Dune
// Simulation» (Proc. ACM CGIT 6(1)): клетка — поток, песок — целые плиты с атомарным сложением (у вычислительных
// шейдеров нет атомарного float), снимок «до прохода» (prev) — чтение, атомарные изменения — в s, осыпание — несколько
// проходов за свип: самому крутому соседу круче откоса уходит доля k_c превышения (не меньше плиты).
// Отличия от CPU (V2): попытки клетки за свип — по Пуассону(1) (у CPU — W·H случайных попыток подряд: плита,
// перенесённая в этом свипе, может улететь снова — здесь нет); тень — на 64 клетки против ветра (CPU — вся линия ветра); осыпание — проходами, а не сразу после
// каждого переноса; песок только под маской, плита, улетевшая из-под маски, летит дальше (окно — по кругу).

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, std430) restrict readonly buffer Bed { float bed[]; };
layout(set = 0, binding = 1, std430) restrict buffer Sand { int s[]; };
layout(set = 0, binding = 2, std430) restrict buffer Shade { int shade[]; };
layout(set = 0, binding = 3, std430) restrict readonly buffer Mask { float mask[]; };
layout(set = 0, binding = 4, std430) restrict buffer Out { float outv[]; };
layout(set = 0, binding = 5, std430) restrict buffer Tmp { float tmp[]; };
layout(set = 0, binding = 6, std430) restrict buffer Prev { int prev[]; };

layout(push_constant, std430) uniform Params {
	int nx;
	int ny;
	int pass_id;     // 0 начальный песок, 1 тень, 2 перенос, 3 осыпание, 4 s → prev, 5 сглаживание 1, 6 сглаживание 2
	int seed;
	int sweep;
	int pad_i;
	float wx;
	float wz;
	float cell;
	float slab;
	float jump;
	float p_sand;
	float p_bare;
	float tan_rep;
	float tan_sh;
	float sand;
	float sand_noise;
	float kc;
	float pad0;
	float pad1;
} pc;

const int NI[8] = int[8](1, -1, 0, 0, 1, 1, -1, -1);
const int NJ[8] = int[8](0, 0, 1, -1, 1, -1, 1, -1);
const float NL[8] = float[8](1.0, 1.0, 1.0, 1.0, 1.41421356, 1.41421356, 1.41421356, 1.41421356);

int wrapi(int v, int n) { return ((v % n) + n) % n; }
int idx(int i, int j) { return wrapi(j, pc.ny) * pc.nx + wrapi(i, pc.nx); }
float hgt(int q) { return bed[q] + float(prev[q]) * pc.slab; }

// hash dunes.cpp dvn (тот же разброс начального слоя, что у CPU)
float hh(int a, int b, uint sd) {
	uint v = uint(a) * 0x9E3779B1u ^ uint(b) * 0x85EBCA77u ^ sd;
	v ^= v >> 16;
	v *= 0x7feb352du;
	v ^= v >> 15;
	v *= 0x846ca68bu;
	v ^= v >> 16;
	return float(v >> 8) * (1.0 / 16777216.0);
}

float dvn(float x, float z, uint sd) {
	float fx0 = floor(x), fz0 = floor(z);
	int x0 = int(fx0), z0 = int(fz0);
	float fx = x - fx0, fz = z - fz0;
	fx = fx * fx * (3.0 - 2.0 * fx);
	fz = fz * fz * (3.0 - 2.0 * fz);
	float a = hh(x0, z0, sd), b = hh(x0 + 1, z0, sd), c = hh(x0, z0 + 1, sd), d = hh(x0 + 1, z0 + 1, sd);
	return (a + (b - a) * fx) * (1.0 - fz) + (c + (d - c) * fx) * fz - 0.5;
}

// PCG (O'Neill 2014) — случайное число попытки клетки (детерминированно: клетка, свип, прыжок)
uint pcg(uint v) {
	uint state = v * 747796405u + 2891336453u;
	uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
	return (word >> 22u) ^ word;
}

float rnd(int q, int hop) {
	return float(pcg(uint(q) ^ pcg(uint(pc.sweep) * 1024u + uint(hop) ^ pcg(uint(pc.seed)))) & 0xFFFFFFu) * (1.0 / 16777216.0);
}

void main() {
	int i = int(gl_GlobalInvocationID.x);
	int j = int(gl_GlobalInvocationID.y);
	if (i >= pc.nx || j >= pc.ny) return;
	int q = j * pc.nx + i;
	float m = mask[q];
	if (pc.pass_id == 0) {
		float sc = max(8.0, 40.0 / max(0.5, pc.cell / 4.0));
		uint sd = uint(pc.seed);
		float t = pc.sand * (1.0 + pc.sand_noise * 1.6 * (dvn(float(i) / sc, float(j) / sc, sd)
			+ 0.5 * dvn(float(i) / sc * 2.3, float(j) / sc * 2.3, sd + 1u)));
		t *= max(0.0, m);
		s[q] = max(0, int(round(t / pc.slab)));
		prev[q] = s[q];
		shade[q] = 0;
		return;
	}
	if (pc.pass_id == 4) {
		prev[q] = s[q];
		return;
	}
	if (pc.pass_id == 1) {
		// тень: выше по ветру на k клеток есть рельеф выше на tan(shadow)·(k − 1)·шаг — как Dunes::compute_shadow:
		// там m = max(m − шаг·tan, h) обновляется после проверки клетки, поэтому сосед по ветру в тени при любом
		// перепаде (отсчёт расстояния — от соседа). С плитой ¼ шага именно это собирает редкий песок в барханы
		// (сверка 20.12: при отсчёте от самой клетки редкий песок на CPU-копии и на GPU не собирается)
		float h = hgt(q);
		int sh = 0;
		for (int k = 1; k <= 64; k++) {
			int r = idx(int(round(float(i) - pc.wx * float(k))), int(round(float(j) - pc.wz * float(k))));
			if (hgt(r) - pc.tan_sh * float(k - 1) * pc.cell > h + 1e-4) {
				sh = 1;
				break;
			}
		}
		shade[q] = sh;
		return;
	}
	if (pc.pass_id == 2) {
		if (m <= 0.0 || prev[q] <= 0 || shade[q] != 0) return;
		// попыток за свип — по Пуассону(1): CPU делает W·H попыток в случайных клетках, клетка выбирается 0, 1, 2…
		// раз (P(k) = e⁻¹/k!); на плавном краю маски — × вес маски
		float u = rnd(q, 255) / max(m, 1e-6);
		int tries = u < 0.36788 ? 0 : (u < 0.73576 ? 1 : (u < 0.91970 ? 2 : (u < 0.98101 ? 3 : (u < 0.99634 ? 4 : 5))));
		tries = min(tries, prev[q]);
		for (int t = 0; t < tries; t++) {
			atomicAdd(s[q], -1);
			float x = float(i), z = float(j);
			int dest = q;
			for (int hop = 0; hop < 64; hop++) {
				x += pc.wx * pc.jump;
				z += pc.wz * pc.jump;
				int r = idx(int(round(x)), int(round(z)));
				if (mask[r] <= 0.0) {
					continue;           // над клеткой вне маски — летит дальше
				}
				dest = r;
				// песок под плитой — текущий (атомарное чтение): плиты этого свипа уже ловят следующие, как у CPU
				float pr = shade[r] != 0 ? 1.0 : (atomicAdd(s[r], 0) > 0 ? pc.p_sand : pc.p_bare);
				if (rnd(q, 64 * (t + 1) + hop) < pr) break;
			}
			atomicAdd(s[dest], 1);
		}
		return;
	}
	if (pc.pass_id == 3) {
		int have = prev[q];
		if (m <= 0.0 || have <= 0) return;
		float h = hgt(q);
		int best = -1;
		float bs = 0.0;
		float bex = 0.0;
		for (int d = 0; d < 8; d++) {
			int r = idx(i + NI[d], j + NJ[d]);
			if (mask[r] <= 0.0) continue;    // осыпание — только между клетками под маской
			float dist = NL[d] * pc.cell;
			float sl = (h - hgt(r)) / dist;
			if (sl > pc.tan_rep && sl > bs) {
				bs = sl;
				best = r;
				bex = h - hgt(r) - pc.tan_rep * dist;
			}
		}
		if (best < 0) return;
		int n = clamp(int(pc.kc * bex / pc.slab), 1, have);
		atomicAdd(s[q], -n);
		atomicAdd(s[best], n);
		return;
	}
	// плиты → гладко: 2 прохода 3×3 (как Dunes::heights, края — прижаты)
	float sum = 0.0, wsum = 0.0;
	for (int b = -1; b <= 1; b++) {
		for (int a = -1; a <= 1; a++) {
			int ii = clamp(i + a, 0, pc.nx - 1), jj = clamp(j + b, 0, pc.ny - 1);
			float w = (a == 0 ? 2.0 : 1.0) * (b == 0 ? 2.0 : 1.0);
			int r = jj * pc.nx + ii;
			sum += (pc.pass_id == 5 ? float(s[r]) * pc.slab : tmp[r]) * w;
			wsum += w;
		}
	}
	if (pc.pass_id == 5)
		tmp[q] = sum / wsum;
	else
		outv[q] = sum / wsum;
}
