// Поверхность дерева или камня из запечённого проекта материала (TerraFloraBake → TerraFloraMap). Как у земли
// (terra_layers.gdshaderinc), только материал один и плитка лежит в осях самого предмета, а не мира: дерево качается,
// камень катится — узор остаётся на месте.
// Порядок: основная карта + мелкие уровни → состояния жизни (стар, молод, мёртв, осень, окись, скол, мох, гарь) →
// погода (мокро, сухо, лёд, снег). Состояний, которых у материала нет, дорисовывают общие формулы: погоду —
// terra_states.gdshaderinc (те же, что у земли), остальное — шейдер поверхности.

// целочисленный хеш клетки — как в terra_layers.gdshaderinc (его здесь нет: он тянет карты высот рельефа)
float hash2(vec2 p) {
	uvec2 q = uvec2(ivec2(p));
	uint h = q.x * 1597334677u ^ q.y * 3812015801u;
	h ^= h >> 16u;
	h *= 2246822519u;
	h ^= h >> 13u;
	h *= 3266489917u;
	h ^= h >> 16u;
	return float(h) * (1.0 / 4294967295.0);
}

uniform float origin_y = 0.0;
const vec3 terra_cam = vec3(0.0);                       // точка r для погоды здесь — сразу мировая

#include "res://addons/terra/shaders/terra_states.gdshaderinc"

uniform bool prop_on = false;
uniform sampler2D prop_a : filter_linear_mipmap_anisotropic, repeat_enable;      // цвет + высота
uniform sampler2D prop_n : filter_linear_mipmap_anisotropic, repeat_enable;      // нормаль xy, шероховатость, затенение
uniform int prop_det_kinds = 0;                        // видов поверхности у мелких уровней; 0 — уровней нет
uniform sampler2DArray prop_det_a : filter_linear_mipmap, repeat_enable;
uniform sampler2DArray prop_det_n : filter_linear_mipmap, repeat_enable;
uniform sampler2D prop_det_m : filter_linear_mipmap, repeat_enable;
uniform sampler2DArray prop_st_a : filter_linear_mipmap, repeat_enable;          // состояния: как terra_st_a, terra_st_n
uniform sampler2DArray prop_st_n : filter_linear_mipmap, repeat_enable;
uniform int prop_st_slot[12];                          // роль (TerraFloraRoles.ALL) → слой, −1 — нет
uniform vec4 prop_st_k[12];
uniform vec2 prop_st_th[12];
uniform float prop_poro = 0.5;
uniform vec2 prop_tile = vec2(1.0);                    // размер плитки, м: поперёк (U) и вдоль (V)
// Оттенок породы поверх материала (линейный множитель): основной, молодое, мёртвое, старое или осеннее
uniform vec3 prop_tint = vec3(1.0);
uniform vec3 prop_tint_young = vec3(1.0);
uniform vec3 prop_tint_dead = vec3(1.0);
uniform vec3 prop_tint_age = vec3(1.0);                 // старая кора или осенний лист

const int PROP_OLD = 0;
const int PROP_YOUNG = 1;
const int PROP_DEAD = 2;
const int PROP_AUTUMN = 3;
const int PROP_OXIDE = 4;
const int PROP_CHIP = 5;
const int PROP_MOSS = 6;
const int PROP_BURNT = 7;
const int PROP_LIFE = 8;                               // дальше — погода
const int PROP_DET_LEVELS = 2;                         // TerraLayerBake.LEVELS
const float PROP_DET_STEP = 8.0;                       // TerraLayerBake.STEP

struct PropSurf {
	vec3 col;       // линейный
	float h;
	float rough;
	float ao;
	vec3 nd;        // отклонение нормали, в осях предмета
	vec4 cov;       // сколько легло: молодое, мёртвое, старое или осень, мох и гарь (для оттенка)
};

vec3 prop_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}

float prop_hash3(vec3 p) {
	return fract(sin(dot(p, vec3(127.1, 311.7, 74.7))) * 43758.5453);
}

float prop_noise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = mix(mix(prop_hash3(i), prop_hash3(i + vec3(1, 0, 0)), f.x), mix(prop_hash3(i + vec3(0, 1, 0)), prop_hash3(i + vec3(1, 1, 0)), f.x), f.y);
	float b = mix(mix(prop_hash3(i + vec3(0, 0, 1)), prop_hash3(i + vec3(1, 0, 1)), f.x), mix(prop_hash3(i + vec3(0, 1, 1)), prop_hash3(i + vec3(1, 1, 1)), f.x), f.y);
	return mix(a, b, f.z);
}

PropSurf prop_none() {
	PropSurf s;
	s.col = vec3(0.0);
	s.h = 0.0;
	s.rough = 0.0;
	s.ao = 0.0;
	s.nd = vec3(0.0);
	s.cov = vec4(0.0);
	return s;
}

TerraOwn prop_own_none() {
	TerraOwn own;
	own.w = vec4(0.0);
	own.snow = vec4(0.0);
	own.snd = vec3(0.0);
	own.srough = 0.0;
	return own;
}

// Состояние st: где наступило раньше, решает его карта (terra_own_state из terra_layers.gdshaderinc без дальней копии).
float prop_state(int st, vec2 uv, vec2 dx, vec2 dy, float amount, float trend, float far, float place, inout vec4 a, inout vec4 nn) {
	vec4 sa = textureGrad(prop_st_a, vec3(uv, float(st)), dx, dy);
	vec4 sn = textureGrad(prop_st_n, vec3(uv, float(st)), dx, dy);
	vec4 k = prop_st_k[st];
	float up = trend * 0.5 + 0.5;
	float th = mix(mix(sn.a, sa.a, up), mix(prop_st_th[st].y, prop_st_th[st].x, up), 0.85 * far) + place * 0.5;
	th = clamp(th, k.w, 1.0 - k.w);
	a.rgb = clamp(a.rgb * k.x + (sa.rgb - 128.0 / 255.0) * 2.0, vec3(0.0), vec3(1.0));
	nn.xyz = clamp(vec3((nn.xy - 0.5) * k.y + 0.5, nn.z * k.z) + (sn.xyz - 128.0 / 255.0) * 2.0, vec3(0.0), vec3(1.0));
	return smoothstep(th - k.w, th + k.w, amount);
}

// Одна проекция с долей v: uv — в плитках (V вверх), dx, dy — производные; U и V — её оси в пространстве предмета;
// la, lb — количества состояний жизни: la — старое, молодое, мёртвое, осень; lb — окись, скол, мох, гарь.
void prop_plane(vec2 uv, vec2 dx, vec2 dy, vec3 U, vec3 V, float v, vec4 la, vec4 lb, TerraWx x, inout PropSurf s, inout TerraOwn own) {
	// строка 0 картинки — V 1
	uv.y = -uv.y;
	dx.y = -dx.y;
	dy.y = -dy.y;
	vec4 a = textureGrad(prop_a, uv, dx, dy);
	vec4 nn = textureGrad(prop_n, uv, dx, dy);
	float px = max(length(dx), length(dy)) * float(textureSize(prop_a, 0).x);
	if (prop_det_kinds > 0 && px <= 1.0) {
		float kind = prop_det_kinds < 2 ? 0.0 : smoothstep(0.35, 0.65, textureLod(prop_det_m, uv, 0.0).r);
		float k = PROP_DET_STEP;
		for (int i = 0; i < PROP_DET_LEVELS && px <= 1.0; i++) {
			vec2 ud = uv * k + vec2(0.13, 0.29) * float(i + 1);
			for (int t = 0; t < prop_det_kinds; t++) {
				float w = t == 0 ? 1.0 - kind : kind;
				if (w > 0.004) {
					float at = float(t * PROP_DET_LEVELS + i);
					a += (textureGrad(prop_det_a, vec3(ud, at), dx * k, dy * k) - 128.0 / 255.0) * w;
					nn += (textureGrad(prop_det_n, vec3(ud, at), dx * k, dy * k) - 128.0 / 255.0) * w;
				}
			}
			k *= PROP_DET_STEP;
			px *= PROP_DET_STEP;
		}
		a = clamp(a, vec4(0.0), vec4(1.0));
		nn = clamp(nn, vec4(0.0), vec4(1.0));
	}
	vec4 cov = vec4(0.0);
	for (int i = 0; i < PROP_LIFE; i++) {
		float amount = i < 4 ? la[i] : lb[i - 4];
		if (prop_st_slot[i] < 0 || amount <= 0.001) {
			continue;
		}
		vec4 a2 = a;
		vec4 n2 = nn;
		float c = prop_state(prop_st_slot[i], uv, dx, dy, amount, 1.0, x.far, 0.0, a2, n2);
		a = mix(a, a2, c);
		nn = mix(nn, n2, c);
		cov *= 1.0 - c;                    // верхнее закрывает нижнее
		if (i == PROP_YOUNG) {
			cov.x = c;
		} else if (i == PROP_DEAD) {
			cov.y = c;
		} else if (i == PROP_AUTUMN || i == PROP_OLD) {
			cov.z = c;
		} else if (i >= PROP_MOSS) {
			cov.w = c;
		}
	}
	if (terra_wx_on) {
		int si = prop_st_slot[PROP_LIFE + 3];
		if (si >= 0 && x.s.w > 0.001) {
			vec4 a2 = a;
			vec4 n2 = nn;
			float c = prop_state(si, uv, dx, dy, x.s.w, terra_wx_trend.w, x.far, x.place, a2, n2) * v;
			own.snow += vec4(prop_linear(a2.rgb) * c, c);
			own.srough += n2.b * c;
			own.snd += (U * (n2.r * 2.0 - 1.0) + V * (n2.g * 2.0 - 1.0)) * c;
		}
		for (int i = 0; i < 3; i++) {
			int st = prop_st_slot[PROP_LIFE + i];
			if (st >= 0 && x.s[i] > 0.001) {
				vec4 a2 = a;
				vec4 n2 = nn;
				float c = prop_state(st, uv, dx, dy, x.s[i], terra_wx_trend[i], x.far, x.place, a2, n2);
				a = mix(a, a2, c);
				nn = mix(nn, n2, c);
			}
		}
	}
	s.col += prop_linear(a.rgb) * v;
	s.h += a.a * v;
	s.rough += nn.b * v;
	s.ao += nn.a * v;
	s.nd += (U * (nn.r * 2.0 - 1.0) + V * (nn.g * 2.0 - 1.0)) * v;
	s.cov += cov * v;
}

// Какие состояния погоды материал рисует сам.
void prop_own_done(inout TerraOwn own) {
	for (int i = 0; i < 4; i++) {
		own.w[i] = prop_st_slot[PROP_LIFE + i] >= 0 ? 1.0 : 0.0;
	}
}

// Оттенок породы: по тому, что лежит сверху; мох и гарь — своего цвета.
vec3 prop_tinted(PropSurf s) {
	float rest = clamp(1.0 - s.cov.x - s.cov.y - s.cov.z - s.cov.w, 0.0, 1.0);
	return s.col * (prop_tint * rest + prop_tint_young * s.cov.x + prop_tint_dead * s.cov.y + prop_tint_age * s.cov.z + s.cov.w);
}

// Нормаль предмета n с отклонением плитки nd.
vec3 prop_normal(vec3 n, vec3 nd) {
	vec3 d = nd - n * dot(nd, n);
	return normalize(d + n * max(sqrt(max(0.0, 1.0 - dot(d, d))), 0.05));
}

// Погода в точке мира w с нормалью n (мир): то же, что у земли в этом месте. Луж на предметах нет.
TerraWx prop_weather(vec3 w, vec3 n, vec3 cam, float px) {
	TerraWx x = terra_wx_at(w.y, 1.0, n, w, px);
	x.pool = vec3(0.0);
	x.far = smoothstep(4.0, 30.0, distance(w, cam));
	return x;
}
