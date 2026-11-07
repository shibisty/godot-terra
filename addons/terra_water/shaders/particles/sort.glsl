#[compute]
#version 450
// W25.5: сортировка частиц по дальности от камеры (дальние - первыми: смешивание «поверх» без ошибок порядка -
// капли перед облачком пыли не тонут в нём, дальний штрих не ложится поверх ближнего). Битоническая сортировка
// пар (ключ, номер) по убыванию ключа: ключ - биты дальности (у положительных float порядок битов = порядок
// чисел), мёртвые - 0 (в конец). Шаги (push constant mode):
//   0 - ключи из текстуры позиций и номера;
//   1 - в общей памяти группы (1024 пары): все k от 2 до 1024 (начальная сортировка блоков);
//   2 - в общей памяти: для данного k все j от 512 до 1 (хвост шага k > 1024);
//   3 - глобальный обмен (k, j) для j >= 1024;
//   4 - номера в порядке отрисовки -> текстура order (экземпляр i рисует частицу order[i]).
// Копия на GDScript - ParticleSort (тест).
layout(local_size_x = 512, local_size_y = 1, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D pos_tex;                     // позиция xyz, возраст (< 0 - мертва)
layout(set = 0, binding = 1, std430) restrict buffer Keys { uvec2 kv[]; };  // (ключ, номер)
layout(r32f, set = 0, binding = 2) uniform restrict writeonly image2D order_img;

layout(push_constant, std430) uniform PC {
	vec4 cam;      // камера xyz, -
	uvec4 st;      // mode, k, j, PN (сторона текстуры)
} pc;

shared uvec2 sh[1024];

// пара a должна стоять раньше b (по убыванию ключа; при равных - по номеру, порядок устойчив кадр к кадру)
bool before(uvec2 a, uvec2 b) {
	return a.x > b.x || (a.x == b.x && a.y < b.y);
}

void cmp_shared(uint t, uint k, uint j) {
	// t - номер потока 0..511: пара (i, i ^ j) с i < (i ^ j)
	uint i = 2u * t - (t & (j - 1u));
	uint l = i + j;
	uint gi = gl_WorkGroupID.x * 1024u + i;
	bool desc = (gi & k) == 0u;      // в блоке k: первая половина - по убыванию, вторая - по возрастанию
	uvec2 a = sh[i];
	uvec2 b = sh[l];
	if (desc ? before(b, a) : before(a, b)) {
		sh[i] = b;
		sh[l] = a;
	}
}

void main() {
	uint mode = pc.st.x;
	uint PN = pc.st.w;
	uint n = PN * PN;
	uint t = gl_LocalInvocationID.x;
	if (mode == 0u) {
		uint id = gl_GlobalInvocationID.x;
		if (id >= n) {
			return;
		}
		vec4 pa = texelFetch(pos_tex, ivec2(id % PN, id / PN), 0);
		uint key = pa.w < 0.0 ? 0u : floatBitsToUint(max(length(pa.xyz - pc.cam.xyz), 1e-3));
		kv[id] = uvec2(key, id);
		return;
	}
	if (mode == 1u || mode == 2u) {
		uint base = gl_WorkGroupID.x * 1024u;
		sh[t] = kv[base + t];
		sh[t + 512u] = kv[base + t + 512u];
		barrier();
		if (mode == 1u) {
			for (uint k = 2u; k <= 1024u; k <<= 1u) {
				for (uint j = k >> 1u; j > 0u; j >>= 1u) {
					cmp_shared(t, k, j);
					barrier();
				}
			}
		} else {
			for (uint j = 512u; j > 0u; j >>= 1u) {
				cmp_shared(t, pc.st.y, j);
				barrier();
			}
		}
		kv[base + t] = sh[t];
		kv[base + t + 512u] = sh[t + 512u];
		return;
	}
	if (mode == 3u) {
		uint tg = gl_GlobalInvocationID.x;      // пар n / 2
		uint j = pc.st.z;
		uint k = pc.st.y;
		uint i = 2u * tg - (tg & (j - 1u));
		uint l = i + j;
		if (l >= n) {
			return;
		}
		bool desc = (i & k) == 0u;
		uvec2 a = kv[i];
		uvec2 b = kv[l];
		if (desc ? before(b, a) : before(a, b)) {
			kv[i] = b;
			kv[l] = a;
		}
		return;
	}
	// mode 4
	uint id = gl_GlobalInvocationID.x;
	if (id < n) {
		imageStore(order_img, ivec2(id % PN, id / PN), vec4(float(kv[id].y), 0.0, 0.0, 0.0));
	}
}
