#[compute]
#version 450
// W21 этап 2: шаг пула волновых частиц (WaveParticles). Вход - живые частицы прошлого кадра (счётчик cnt[вход])
// и новые с CPU (кильватер, кольца); выход - выжившие и дети деления, плотно (атомарный счётчик cnt[выход],
// обнулён с CPU до прохода). Частица делится на 3 (δ/3, A/3), когда дуга её фронта длиннее половины радиуса ядра
// (и дети не слабее A_MIN, и пул не почти полон - иначе фронт разрежается и тает); гибнет - слабее A_MIN или старше
// MAX_AGE. Математика - WaveParticleModel.step.
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

layout(set = 0, binding = 0, std430) restrict readonly buffer PIn {
	vec4 pin[];
};
layout(set = 0, binding = 1, std430) restrict writeonly buffer POut {
	vec4 pout[];
};
layout(set = 0, binding = 2, std430) restrict readonly buffer PEmit {
	vec4 pem[];
};
layout(set = 0, binding = 3, std430) restrict buffer Counts {
	uint cnt[];
};

layout(push_constant, std430) uniform Params {
	vec4 f;     // время, глубина, WT9: сдвиг начала x, z (живым частицам - один шаг после сдвига)
	ivec4 i;    // счётчик входа, счётчик выхода, число новых, ёмкость пула
} P;

#include "../wave_events.gdshaderinc"
#include "wp_common.glsl.inc"

void main() {
	uint id = gl_GlobalInvocationID.x;
	uint cap = uint(P.i.w);
	uint n_in = min(cnt[P.i.x], cap);
	vec4 a;
	vec4 b;
	if (id < n_in) {
		a = pin[id * 2u];
		b = pin[id * 2u + 1u];
		a.xy -= P.f.zw;      // WT9: плавающее начало Terra сдвинулось - частицы на тех же местах мира
	} else {
		uint j = id - n_in;
		if (j >= uint(P.i.z)) {
			return;
		}
		a = pem[j * 2u];
		b = pem[j * 2u + 1u];
	}
	float t = P.f.x;
	float h = P.f.y;
	if (!wp_alive(a, b, t, h)) {
		return;
	}
	bool can_split = float(n_in) < float(cap) * WP_SPLIT_FILL;
	// дети слабее A_MIN не рождаются: частица остаётся, её фронт разрежается и тает (wp_amp)
	if (can_split && wp_wants_split(a, b, t, h) && abs(b.x) * exp(-(t - a.z) / WP_DAMP_TAU) / 3.0 >= WP_A_MIN) {
		uint s = atomicAdd(cnt[P.i.y], 3u);
		float d3 = b.z / 3.0;
		for (int c = 0; c < 3; c++) {
			uint o = s + uint(c);
			if (o >= cap) {
				break;
			}
			pout[o * 2u] = vec4(a.xyz, a.w + d3 * float(c - 1));
			pout[o * 2u + 1u] = vec4(b.x / 3.0, b.y, d3, b.w);
		}
	} else {
		uint s = atomicAdd(cnt[P.i.y], 1u);
		if (s < cap) {
			pout[s * 2u] = a;
			pout[s * 2u + 1u] = b;
		}
	}
}
