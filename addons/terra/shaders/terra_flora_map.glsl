#[compute]
#version 450
// VP8 / VP5 (veg_perf_plan.md): карта полога леса для рельефа вдали (TerraFloraTrees) — дальше конца леса деревьев
// нет (M2: полог регионами), рельеф там тонируется по карте: тексель — точка мира, правила флоры (terra_flora.glsl.inc)
// без случайности: вероятности поясов стопки → ожидаемая густота яруса canopy (и немного under) → покрытие
// a = 1 − exp(−k · Σ P(b) · густота(b)); цвет — средний цвет крон видов пояса по весам состава (с пятнами), rgb —
// корень из линейного (шейдер рельефа возводит в квадрат). Высоты — уровень bio_level (нет слота —
// грубее): вдали — грубые слои окна TerraGpuHeights.
// VP9: вторая карта — покров земли под растениями (вблизи и везде, где рельеф виден между травами): цвет — трав и
// цветов яруса herb по весам состава (их листва по времени года) и подстилки (под пологом — листовая / хвойная, на
// открытом — тёмная почва); сила — по густоте трав и полога. Просветы между пучками не читаются голой землёй.
// terra_flora.glsl.inc: v8 (метка версии: правка включаемого файла → сменить, иначе Godot не переимпортирует)

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0, std140) uniform Params {
	vec4 win;        // угол окна x, z (локальные м), шаг текселя (м), текселей на сторону
	vec4 org;        // начало мира x, z, покрытие k, уровней высот
	vec4 misc;       // bio_level, доля подлеска, доля жердняка (VP9), 0
	vec4 litter;     // VP9: подстилка под пологом (линейный цвет), сила покрова
	vec4 soil;       // VP9: почва на открытом (линейный цвет), 0
	vec4 lv_a[24];
	vec4 lv_b[24];
} P;

layout(set = 0, binding = 1) uniform sampler2DArray heights;
layout(set = 0, binding = 2, std430) restrict readonly buffer Rules { vec4 r[]; } rules;
// вид правил → 2 vec4: цвет кроны (линейный, древесные), цвет листвы травы (линейный, травы; a — сила в покрове)
layout(set = 0, binding = 3, std430) restrict readonly buffer Colors { vec4 c[]; } colors;
layout(rgba8, set = 0, binding = 4) uniform restrict writeonly image2D outp;
layout(rgba8, set = 0, binding = 5) uniform restrict writeonly image2D outg;   // VP9: покров земли

#define FL(i) rules.r[i]
// 13.11: срубленные деревья (cuts) — в полянах
#include "terra_flora.glsl.inc"

const int WIN = 3;
const float SLOT = 256.0;

bool slot_ok(int mask, vec2 c) {
	int bit = int(floor(c.y / SLOT)) * WIN + int(floor(c.x / SLOT));
	return ((mask >> bit) & 1) == 1;
}

bool coarse_at(vec2 p, out vec3 hg) {
	int n = int(P.org.w);
	hg = vec3(0.0);
	for (int lv = int(P.misc.x); lv < n; lv++) {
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

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	int N = int(P.win.w);
	if (id.x >= N || id.y >= N) {
		return;
	}
	vec2 q = P.win.xy + (vec2(id) + 0.5) * P.win.z;
	vec3 hg;
	if (!coarse_at(q, hg) || hg.x < FL(1).x + 0.5) {
		imageStore(outp, id, vec4(0.0));
		imageStore(outg, id, vec4(0.0));
		return;
	}
	vec2 qw = q + P.org.xy;
	float inp[FL_INPUTS];
	fl_inputs(qw, hg, inp);
	int nb = int(FL(0).x);
	float rest = 1.0;
	float dens = 0.0;
	vec3 col = vec3(0.0);
	float cw = 0.0;
	vec3 gcol = vec3(0.0);       // покров: травы (по весам и густоте)
	float gh = 0.0;              // густота трав
	float gc = 0.0;              // густота полога (подстилка)
	for (int b = 0; b < nb && rest > 0.002; b++) {
		float m = min(1.0, fl_member(b, inp));
		float pb = rest * m;
		rest *= 1.0 - m;
		if (pb <= 0.0) {
			continue;
		}
		// травы яруса herb: цвет по весам состава (с пятнами), густота
		float dh = fl_density(b, 2);
		if (dh > 0.0) {
			ivec2 eh = fl_layer_entries(b, 2);
			float th = 0.0;
			vec3 ch = vec3(0.0);
			for (int k = 0; k < eh.y; k++) {
				float w = fl_patch(eh.x + k, inp);
				vec4 hc = colors.c[fl_entry_species(eh.x + k) * 2 + 1];
				ch += hc.rgb * w;
				th += w;
			}
			if (th > 0.0) {
				gcol += pb * dh * ch / th;
				gh += pb * dh;
			}
		}
		gc += pb * min(1.0, fl_density(b, 0) + 0.5 * fl_density(b, 3));
		float d = fl_density(b, 0) + P.misc.y * fl_density(b, 1) + P.misc.z * fl_density(b, 3);
		if (d <= 0.0) {
			continue;
		}
		dens += pb * d;
		for (int li = 0; li < 3; li++) {
			int layer = li == 2 ? 3 : li;
			ivec2 en = fl_layer_entries(b, layer);
			float tot = 0.0;
			for (int k = 0; k < en.y; k++) {
				tot += fl_patch(en.x + k, inp);
			}
			if (tot <= 0.0) {
				continue;
			}
			float lw = pb * fl_density(b, layer) * (layer == 0 ? 1.0 : (layer == 1 ? P.misc.y : P.misc.z)) / tot;
			for (int k = 0; k < en.y; k++) {
				float w = fl_patch(en.x + k, inp) * lw;
				col += colors.c[fl_entry_species(en.x + k) * 2].rgb * w;
				cw += w;
			}
		}
	}
	float a = 1.0 - exp(-P.org.z * dens);
	// цвет — корень из линейного (8 бит на канал: тёмная зелень без ступенек), рельеф возводит в квадрат
	imageStore(outp, id, vec4(sqrt(cw > 0.0 ? col / cw : vec3(0.0)), a));
	// покров: травы поверх подстилки (под пологом) или почвы; сила — густота трав и полога
	float tot = 1.0 - rest;
	vec3 under = mix(P.soil.rgb, P.litter.rgb, clamp(gc / max(tot, 1e-3), 0.0, 1.0));
	vec3 herbs = gh > 0.0 ? gcol / gh : under;
	float hk = clamp(gh / max(tot, 1e-3), 0.0, 1.0);
	vec3 g = mix(under, herbs, 0.35 + 0.55 * hk);
	float ga = clamp(tot * (0.35 + 0.65 * max(hk, clamp(gc / max(tot, 1e-3), 0.0, 1.0))), 0.0, 1.0) * P.litter.w;
	imageStore(outg, id, vec4(sqrt(g), ga));
}
