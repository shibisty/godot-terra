#[compute]
#version 450
// VP9 (veg_perf_plan.md): отбор закрытых деревьев (Hi-Z) — каждый кадр, для видимых групп TerraFloraTrees (сетки
// LOD 0–2 и воксели; группы «только тень» не трогаются: тень видна и от закрытых деревьев). Вход — деревья генерации
// (промежуточный буфер группы, terra_flora_gen.glsl: генерация — раз в 2 м / 2.5°), пирамида глубины прошлого кадра
// (HiZEffect: «самая дальняя» глубина блока, обратный Z — дальняя меньше, небо = 0) и камера того кадра
// (перепроекция: шар проверяется там, где он был на экране прошлого кадра). Шар дерева (центр и радиус варианта ×
// размер, × grow + margin) → прямоугольник на экране → уровень пирамиды, где он не больше 2 × 2 текселей → самая
// дальняя глубина в нём; ближайшая точка шара дальше её — дерево закрыто. Шар пересекает плоскость у глаза, за краем
// экрана или пирамиды нет — виден (консервативно). Оставшиеся — в буфер MultiMesh группы подряд, их число — в буфер
// команд (все поверхности) и в vis (сводка). Рабочая группа — одна группа деревьев (256 потоков по кругу: счётчик в
// общей памяти, число — после барьера); пакет — до 8 групп (8 рабочих групп одного вызова: меньше вызовов с ЦП).
// on = 0 — без отбора (камера прыгнула, пирамиды нет): всё как есть.
// IM0 (11.11, замер для импостеров и упрощения закрытых): misc2.z = 1 — разбор закрытости (только замер, occ): у
// каждого дерева видимой группы — доля прямоугольника его шара, закрытая ближе его ближней точки (тексели уровня на 2
// мельче рабочего, до 8 × 8), десятками процентов по представлению (номер — в пакете), отобранные — отдельно, и
// размер дерева на экране (радиус шара, пикс.).

layout(local_size_x = 256, local_size_y = 1, local_size_z = 1) in;

layout(set = 0, binding = 0, std140) uniform Params {
	mat4 vp;         // оси узла деревьев → отсечение кадра пирамиды (проекция Godot: z/w в −1..1)
	vec4 eye;        // глаз кадра пирамиды (оси узла), ближняя плоскость (м)
	vec4 fwd;        // взгляд кадра пирамиды (оси узла, единичный), запас глубины (доля)
	vec4 proj;       // масштаб проекции x, y (|P[0][0]|, |P[1][1]|), знак y (v = 0.5 − знак · 0.5 · y/w), уровней пирамиды
	vec4 size;       // пирамида уровня 0 (тексели ш, в), экран (пикс. ш, в)
	vec4 misc;       // отбор вкл 1/0, шар × grow, + margin (м), глубина: a (raw = a + b · z/w; проекция кадра — с поправкой
	                 // Godot: обратный Z 0..1, a = 0, b = 1)
	vec4 misc2;      // глубина: b; IM0: z — разбор закрытости вкл 1/0; VP10: y — глубина (обратный Z) ближнего заслона: блок, весь ближе этой глубины (заслон у
	                 // самой камеры кадра пирамиды — ствол, крона, сквозь которые идём), не отбирает (камера сдвинулась —
	                 // за ним уже видно), 0, 0
} P;

layout(set = 0, binding = 1) uniform sampler2D hiz;

layout(set = 1, binding = 0, std430) restrict readonly buffer Counts { uint c[]; } counts;
layout(set = 1, binding = 1, std430) restrict readonly buffer Staging { float d[]; } staging;
layout(set = 1, binding = 2, std430) restrict readonly buffer SV { vec4 v[]; } svt;
// пакет: на группу 2 uvec4 — (номер группы, начало в staging, ёмкость, поверхностей), (вариант, есть 1/0, 0, 0)
layout(set = 1, binding = 3, std430) restrict readonly buffer Batch { uvec4 b[]; } batch;
layout(set = 1, binding = 4, std430) restrict buffer Vis { uint c[]; } vis;
layout(set = 1, binding = 5, std430) restrict writeonly buffer O0 { float d[]; } o0;
layout(set = 1, binding = 6, std430) restrict writeonly buffer O1 { float d[]; } o1;
layout(set = 1, binding = 7, std430) restrict writeonly buffer O2 { float d[]; } o2;
layout(set = 1, binding = 8, std430) restrict writeonly buffer O3 { float d[]; } o3;
layout(set = 1, binding = 9, std430) restrict writeonly buffer O4 { float d[]; } o4;
layout(set = 1, binding = 10, std430) restrict writeonly buffer O5 { float d[]; } o5;
layout(set = 1, binding = 11, std430) restrict writeonly buffer O6 { float d[]; } o6;
layout(set = 1, binding = 12, std430) restrict writeonly buffer O7 { float d[]; } o7;
layout(set = 1, binding = 13, std430) restrict buffer C0 { uint c[]; } c0;
layout(set = 1, binding = 14, std430) restrict buffer C1 { uint c[]; } c1;
layout(set = 1, binding = 15, std430) restrict buffer C2 { uint c[]; } c2;
layout(set = 1, binding = 16, std430) restrict buffer C3 { uint c[]; } c3;
layout(set = 1, binding = 17, std430) restrict buffer C4 { uint c[]; } c4;
layout(set = 1, binding = 18, std430) restrict buffer C5 { uint c[]; } c5;
layout(set = 1, binding = 19, std430) restrict buffer C6 { uint c[]; } c6;
layout(set = 1, binding = 20, std430) restrict buffer C7 { uint c[]; } c7;
// IM0: на представление (0..7) — 12 счётчиков: доля закрытости 0–9 (десятки %), 10 — не измерить (у глаза, у края, крупнее
// пирамиды), 11 — отобрано; с 96 — сумма радиусов на экране (пикс.) видимых, с 104 — сумма закрытости видимых (× 1000)
layout(set = 1, binding = 21, std430) restrict buffer Occ { uint c[]; } occ;

layout(push_constant, std430) uniform PC {
	uint batch;
	uint pad0;
	uint pad1;
	uint pad2;
} pc;

const int SVS = 5;
const uint PER = 8u;

shared uint s_n;

void put(uint k, uint i, float m[12]) {
	uint o = i * 12u;
	for (uint j = 0u; j < 12u; j++) {
		switch (k) {
			case 0u: o0.d[o + j] = m[j]; break;
			case 1u: o1.d[o + j] = m[j]; break;
			case 2u: o2.d[o + j] = m[j]; break;
			case 3u: o3.d[o + j] = m[j]; break;
			case 4u: o4.d[o + j] = m[j]; break;
			case 5u: o5.d[o + j] = m[j]; break;
			case 6u: o6.d[o + j] = m[j]; break;
			default: o7.d[o + j] = m[j]; break;
		}
	}
}

void put_count(uint k, uint surfaces, uint n) {
	for (uint s = 0u; s < surfaces; s++) {
		uint a = s * 5u + 1u;
		switch (k) {
			case 0u: c0.c[a] = n; break;
			case 1u: c1.c[a] = n; break;
			case 2u: c2.c[a] = n; break;
			case 3u: c3.c[a] = n; break;
			case 4u: c4.c[a] = n; break;
			case 5u: c5.c[a] = n; break;
			case 6u: c6.c[a] = n; break;
			default: c7.c[a] = n; break;
		}
	}
}

// виден ли шар (центр c, радиус r — оси узла) по пирамиде кадра P
bool visible(vec3 c, float r) {
	vec3 rel = c - P.eye.xyz;
	float zf = dot(rel, P.fwd.xyz);
	if (zf - r <= P.eye.w + 0.05) {
		return true;                 // у глаза или позади
	}
	vec4 cc = P.vp * vec4(c, 1.0);
	if (cc.w <= 1e-4) {
		return true;
	}
	vec2 ndc = cc.xy / cc.w;
	// ближайшая точка шара по глубине — на r ближе по взгляду
	vec4 cn = P.vp * vec4(c - P.fwd.xyz * r, 1.0);
	float dn = P.misc.w + P.misc2.x * (cn.z / cn.w);
	// полуразмер прямоугольника (NDC): по ближней глубине (больше — с запасом)
	float zn = zf - r;
	vec2 ext = abs(vec2(P.proj.x, P.proj.y)) * (r / zn);
	vec2 lo = ndc - ext;
	vec2 hi = ndc + ext;
	if (hi.x < -1.0 || lo.x > 1.0 || hi.y < -1.0 || lo.y > 1.0) {
		return true;                 // за краем экрана прошлого кадра — не знаем
	}
	lo = clamp(lo, vec2(-1.0), vec2(1.0));
	hi = clamp(hi, vec2(-1.0), vec2(1.0));
	// в доли экрана (y экрана — вниз при знаке 1)
	float va = 0.5 - P.proj.z * 0.5 * lo.y;
	float vb = 0.5 - P.proj.z * 0.5 * hi.y;
	vec2 u0 = vec2(lo.x * 0.5 + 0.5, min(va, vb));
	vec2 u1 = vec2(hi.x * 0.5 + 0.5, max(va, vb));
	// пиксели уровня 0 пирамиды: экран / 2 (тексель — блок 2 × 2 пикселя)
	vec2 p0 = u0 * P.size.zw * 0.5;
	vec2 p1 = u1 * P.size.zw * 0.5;
	vec2 sz = max(p1 - p0, vec2(1.0));
	int L = int(ceil(log2(max(sz.x, sz.y))));
	L = max(L, 0);
	int nl = int(P.proj.w);
	for (int it = 0; it < 2; it++) {
		if (L >= nl) {
			return true;             // крупнее грубого уровня — не проверяем
		}
		ivec2 ls = max(ivec2(P.size.xy) >> L, ivec2(1));
		ivec2 t0 = clamp(ivec2(floor(p0 / exp2(float(L)))), ivec2(0), ls - 1);
		ivec2 t1 = clamp(ivec2(floor(p1 / exp2(float(L)))), ivec2(0), ls - 1);
		if (t1.x - t0.x > 1 || t1.y - t0.y > 1) {
			L++;
			continue;
		}
		float far = 1.0;
		for (int y = t0.y; y <= t1.y; y++) {
			for (int x = t0.x; x <= t1.x; x++) {
				far = min(far, texelFetch(hiz, ivec2(x, y), L).r);
			}
		}
		// VP10: блок весь в ближнем заслоне (дальняя точка ближе misc2.y по обратному Z) — не отбираем: при ходе 1 м за
		// кадр ствол или крона у глаза прошлого кадра уже позади, а закрытое им видно (пропало бы на кадр)
		if (far > P.misc2.y) {
			return true;
		}
		// обратный Z: меньше — дальше; шар целиком дальше самой дальней глубины блока — закрыт
		return dn >= far * (1.0 - P.fwd.w);
	}
	return true;
}

// IM0: доля прямоугольника шара (там же, где visible), закрытая ближе ближней точки шара; −1 — не измерить. px — радиус
// шара на экране (пикс.)
float occ_frac(vec3 c, float r, out float px) {
	px = 0.0;
	vec3 rel = c - P.eye.xyz;
	float zf = dot(rel, P.fwd.xyz);
	if (zf - r <= P.eye.w + 0.05) {
		return -1.0;
	}
	vec4 cc = P.vp * vec4(c, 1.0);
	if (cc.w <= 1e-4) {
		return -1.0;
	}
	vec2 ndc = cc.xy / cc.w;
	vec4 cn = P.vp * vec4(c - P.fwd.xyz * r, 1.0);
	float dn = P.misc.w + P.misc2.x * (cn.z / cn.w);
	float zn = zf - r;
	vec2 ext = abs(vec2(P.proj.x, P.proj.y)) * (r / zn);
	px = ext.y * 0.5 * P.size.w;
	vec2 lo = ndc - ext;
	vec2 hi = ndc + ext;
	if (lo.x < -1.0 || hi.x > 1.0 || lo.y < -1.0 || hi.y > 1.0) {
		return -1.0;                 // у края экрана — часть не видна прошлому кадру
	}
	float va = 0.5 - P.proj.z * 0.5 * lo.y;
	float vb = 0.5 - P.proj.z * 0.5 * hi.y;
	vec2 u0 = vec2(lo.x * 0.5 + 0.5, min(va, vb));
	vec2 u1 = vec2(hi.x * 0.5 + 0.5, max(va, vb));
	vec2 p0 = u0 * P.size.zw * 0.5;
	vec2 p1 = u1 * P.size.zw * 0.5;
	vec2 sz = max(p1 - p0, vec2(1.0));
	int L = max(int(ceil(log2(max(sz.x, sz.y)))) - 2, 0);
	int nl = int(P.proj.w);
	if (L >= nl) {
		return -1.0;
	}
	ivec2 ls = max(ivec2(P.size.xy) >> L, ivec2(1));
	ivec2 t0 = clamp(ivec2(floor(p0 / exp2(float(L)))), ivec2(0), ls - 1);
	ivec2 t1 = clamp(ivec2(floor(p1 / exp2(float(L)))), ivec2(0), ls - 1);
	t1 = min(t1, t0 + ivec2(7));
	float n = 0.0;
	float k = 0.0;
	// вписанный круг: углы прямоугольника — не шар
	vec2 cm = (vec2(t0 + t1) + 1.0) * 0.5;
	vec2 rr = max((vec2(t1 - t0) + 1.0) * 0.5, vec2(0.5));
	for (int y = t0.y; y <= t1.y; y++) {
		for (int x = t0.x; x <= t1.x; x++) {
			vec2 q = (vec2(x, y) + 0.5 - cm) / rr;
			if (dot(q, q) > 1.0 && (t1.x > t0.x || t1.y > t0.y)) {
				continue;
			}
			n += 1.0;
			// обратный Z: самая дальняя точка блока ближе ближней точки шара — блок закрывает дерево
			if (texelFetch(hiz, ivec2(x, y), L).r > dn * (1.0 + P.fwd.w)) {
				k += 1.0;
			}
		}
	}
	return n > 0.0 ? k / n : -1.0;
}

void main() {
	uint k = gl_WorkGroupID.x;
	uint li = gl_LocalInvocationIndex;
	uvec4 G = batch.b[(pc.batch * PER + k) * 2u];
	uvec4 G2 = batch.b[(pc.batch * PER + k) * 2u + 1u];
	if (G2.y == 0u) {
		return;                      // пустое место пакета — вся рабочая группа сразу
	}
	uint n = min(counts.c[G.x], G.z);
	if (li == 0u) {
		s_n = 0u;
	}
	barrier();
	vec4 D = svt.v[int(G2.x) * SVS + 3];
	bool on = P.misc.x > 0.5;
	for (uint i = li; i < n; i += 256u) {
		uint si = (G.y + i) * 12u;
		float m[12];
		for (uint j = 0u; j < 12u; j++) {
			m[j] = staging.d[si + j];
		}
		bool keep = true;
		if (on) {
			// ось y экземпляра (наклон по земле × размер) — центр шара на ней; размер — длина оси (ширина — наибольшая)
			vec3 ay = vec3(m[1], m[5], m[9]);
			float sy = length(ay);
			float sx = length(vec3(m[0], m[4], m[8]));
			vec3 c = vec3(m[3], m[7], m[11]) + ay * D.z;
			float r = D.w * max(sx, sy) * P.misc.y + P.misc.z;
			keep = visible(c, r);
			// IM0b (замер): misc2.w > 0 — средние (сетки LOD 0–2, воксели 0–1), закрытые не меньше этой доли, не рисуются:
			// верхняя граница выигрыша любого их удешевления (импостер, грубее LOD)
			if (keep && P.misc2.w > 0.0 && G2.z < 5u) {
				float px2;
				float fr2 = occ_frac(c, r, px2);
				if (fr2 >= P.misc2.w) {
					keep = false;
				}
			}
			// 27.11: misc2.z = 2 — считать только растения в полосах смены LOD (ось x длиннее оси y: terra_flora_gen.glsl)
			if (P.misc2.z > 0.5 && (P.misc2.z < 1.5 || sx > sy * 1.004)) {
				uint sl = min(G2.z, 7u) * 12u;
				if (!keep) {
					atomicAdd(occ.c[sl + 11u], 1u);
				} else {
					float px;
					float fr = occ_frac(c, r, px);
					atomicAdd(occ.c[96u + min(G2.z, 7u)], uint(px + 0.5));
					if (fr < 0.0) {
						atomicAdd(occ.c[sl + 10u], 1u);
					} else {
						atomicAdd(occ.c[sl + min(uint(fr * 10.0), 9u)], 1u);
						atomicAdd(occ.c[104u + min(G2.z, 7u)], uint(fr * 1000.0 + 0.5));
					}
				}
			}
		}
		if (keep) {
			uint o = atomicAdd(s_n, 1u);
			put(k, o, m);
		}
	}
	memoryBarrierShared();
	barrier();
	if (li == 0u) {
		put_count(k, G.w, s_n);
		vis.c[G.x] = s_n;
	}
}
