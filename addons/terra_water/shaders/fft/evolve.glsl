#[compute]
#version 450
// h(k,t) = h0(k) e^{iwt} + conj(h0(-k)) e^{-iwt}; h0 = гаусс (фиксированный хэш) * A(k) / sqrt2.
// Частоты квантованы по периоду T - фаза не теряет точность на больших t.
// Пары вещественных полей пакуются в одно комплексное (A + iB) - 6 полей на 3 rgba-слоя.
// W23: дисперсия капиллярно-гравитационная ω² = (g k + σ/ρ k³)·tanh(k h); у ряби (c3) слой 0 (смещения, высота,
// скорости) не нужен - пишется нулём и не преобразуется, острота ряби своя (умеренная).
layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;
layout(r32f, set = 0, binding = 0) uniform readonly image2DArray amp_img;
layout(rgba32f, set = 0, binding = 1) uniform writeonly image2DArray fft_img;

layout(push_constant, std430) uniform Params {
	vec4 tile;   // L0, L1, L2, L3
	vec4 p;      // t mod T, omega0 = 2pi/T, chop, seed
	vec4 q;      // глубина (м), W20: добавка остроты среднему и мелкому каскаду, N, W23: σ/ρ (м³/с²)
	vec4 r;      // W23: острота ряби (c3), -, -, -
	vec4 off01;  // WT9: смещение мира в плитке каскадов 0, 1 (доли плитки x, z)
	vec4 off23;  //      каскадов 2, 3
} pc;

const float G = 9.81;
const float PI = 3.14159265;

uint hash(uvec3 v) {
	uint h = v.x * 0x8da6b343u ^ v.y * 0xd8163841u ^ v.z * 0xcb1ab31fu;
	h ^= h >> 16; h *= 0x7feb352du; h ^= h >> 15; h *= 0x846ca68bu; h ^= h >> 16;
	return h;
}

vec2 gauss(ivec3 id) {
	uint s = uint(pc.p.w);
	float u1 = (float(hash(uvec3(id.x, id.y, id.z * 7 + s)) & 0xffffffu) + 1.0) / 16777217.0;
	float u2 = float(hash(uvec3(id.y + 911, id.x + 37, id.z * 13 + s + 1u)) & 0xffffffu) / 16777216.0;
	float r = sqrt(-2.0 * log(u1));
	return vec2(r * cos(2.0 * PI * u2), r * sin(2.0 * PI * u2));
}

vec2 cmul(vec2 a, vec2 b) { return vec2(a.x * b.x - a.y * b.y, a.x * b.y + a.y * b.x); }
vec2 conj2(vec2 a) { return vec2(a.x, -a.y); }
vec2 mul_i(vec2 a, float s) { return vec2(-a.y * s, a.x * s); }   // (i*s) * a
vec2 pack2(vec2 a, vec2 b) { return vec2(a.x - b.y, a.y + b.x); } // a + i*b

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	int N = int(pc.q.z);
	if (id.x >= N || id.y >= N) {
		return;
	}
	int c = id.z;
	float L = pc.tile[c];
	ivec2 n = ivec2(id.x < N / 2 ? id.x : id.x - N, id.y < N / 2 ? id.y : id.y - N);
	vec2 k = vec2(n) * (2.0 * PI / L);
	float kl = length(k);
	vec4 o0 = vec4(0.0), o1 = vec4(0.0), o2 = vec4(0.0);
	if (kl > 1e-6) {
		ivec3 idm = ivec3((N - id.x) % N, (N - id.y) % N, c);
		float a = imageLoad(amp_img, id).r;
		float am = imageLoad(amp_img, idm).r;
		vec2 h0 = gauss(id) * a * 0.35355339;   // E|h|^2 = A^2/2 по паре k, -k
		vec2 h0m = gauss(idm) * am * 0.35355339;
		float w = floor(sqrt((G * kl + pc.q.w * kl * kl * kl) * tanh(min(kl * pc.q.x, 20.0))) / pc.p.y) * pc.p.y;
		float ph = w * pc.p.x;
		vec2 e = vec2(cos(ph), sin(ph));
		vec2 hp = cmul(h0, e);
		vec2 hm = cmul(conj2(h0m), conj2(e));
		// WT9: рисунок привязан к миру (плавающее начало Terra): поле сдвинуто на O - h(k) e^{i k·O}, k·O = 2π n·O/L
		vec2 of = c == 0 ? pc.off01.xy : (c == 1 ? pc.off01.zw : (c == 2 ? pc.off23.xy : pc.off23.zw));
		float sp = 2.0 * PI * fract(float(n.x) * of.x + float(n.y) * of.y);
		vec2 es = vec2(cos(sp), sin(sp));
		hp = cmul(hp, es);
		hm = cmul(hm, es);
		vec2 h = hp + hm;
		vec2 ht = mul_i(hp, w) - mul_i(hm, w);   // dh/dt
		vec2 kn = k / kl;
		// W20: в шторм короткие волны круче - мелкие каскады острее (грани на крупных волнах)
		float ch = c == 3 ? pc.r.x : pc.p.z * (1.0 + pc.q.y * (c == 0 ? 0.0 : (c == 1 ? 0.6 : 1.0)));
		// D = i k/|k| h: точки сходятся к гребню (гребни острее), J < 1 на гребнях
		vec2 Dx = mul_i(h, kn.x * ch);
		vec2 Dz = mul_i(h, kn.y * ch);
		vec2 sx = mul_i(h, k.x);
		vec2 sz = mul_i(h, k.y);
		vec2 dxdx = -h * (k.x * k.x / kl) * ch;
		vec2 dzdz = -h * (k.y * k.y / kl) * ch;
		vec2 dxdz = -h * (k.x * k.y / kl) * ch;
		vec2 vx = mul_i(ht, kn.x * ch);
		vec2 vz = mul_i(ht, kn.y * ch);
		o0 = c == 3 ? vec4(0.0) : vec4(pack2(Dx, h), pack2(Dz, ht));
		o1 = vec4(pack2(sx, sz), pack2(dxdx, dzdz));
		o2 = vec4(pack2(dxdz, vx), pack2(vz, vec2(0.0)));
	}
	imageStore(fft_img, ivec3(id.xy, c * 3 + 0), o0);
	imageStore(fft_img, ivec3(id.xy, c * 3 + 1), o1);
	imageStore(fft_img, ivec3(id.xy, c * 3 + 2), o2);
}
