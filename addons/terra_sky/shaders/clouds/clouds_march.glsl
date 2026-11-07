#[compute]
#version 450
// Объёмные облака (WS0, перенос clouds_march.glsl Mariner; X-Ray DG net549/578): луч из камеры через слои облаков
// (WS1: до 6 слоёв по родам ВМО - общий код cloud_layers.gdshaderinc), шум - запечённый Перлин-Уорли 128^3 и
// Уорли 32^3. Шахматка 2x2: за кадр маршится 1 пиксель из 4, остальное - накопление (clouds_resolve.glsl).
// Выход (в 1/res_div экрана): rgb - свет облаков в цвете (CL: свет - CloudLight.pack, униформы lit), a -
// пропускание; -1 в альфе - пиксель закрыт геометрией (Hi-Z), resolve заполнит соседями.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler3D shape_tex;
layout(set = 0, binding = 1) uniform sampler3D detail_tex;
layout(rgba16f, set = 0, binding = 2) uniform restrict writeonly image2D out_img;
layout(set = 0, binding = 3, std140) uniform Params {
	mat4 inv_vp;       // клип -> направление (только поворот камеры)
	mat4 prev_vp;      // (для resolve и Hi-Z прошлого кадра)
	vec4 cam;          // мир xyz, номер кадра
	vec4 size;         // ширина, высота, 1/ш, 1/в
	vec4 light;        // к светилу xyz, сила
	vec4 misc;         // дымка (м), шагов, время, вес истории
	vec4 hiz;          // Hi-Z прошлого кадра: вкл, уровень, ш, в уровня
	vec4 info;         // слоёв, шагов к светилу, дальность (м), 0
	vec4 lay[36];      // слои (CloudLayers.pack_march)
	vec4 lit[8];       // свет облаков (CloudLight.pack)
} P;
layout(set = 0, binding = 4) uniform sampler2D hiz_tex;

#define LAYER(i) P.lay[i]
#define LAYER_COUNT int(P.info.x)
#define LIT(i) P.lit[i]
#define SHAPE_TEX shape_tex
#define DETAIL_TEX detail_tex
#define CL_TIME P.misc.z
// cloud_layers.gdshaderinc: cl3-shear-boil (метка версии: правка включаемого файла -> переимпорт)
#include "cloud_layers.gdshaderinc"

// весь блок 3x3 текселя Hi-Z прошлого кадра вокруг uv закрыт геометрией
bool covered_at(vec2 uv) {
	ivec2 sz = ivec2(P.hiz.zw);
	ivec2 c = ivec2(uv * P.hiz.zw);
	int lv = int(P.hiz.y);
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			ivec2 q = c + ivec2(x, y);
			if (q.x < 0 || q.y < 0 || q.x >= sz.x || q.y >= sz.y) {
				return false;
			}
			if (texelFetch(hiz_tex, q, lv).r <= 0.0) {
				return false;
			}
		}
	}
	return true;
}

// Закрыто и «по направлению» (поворот камеры), и «по экрану» (камера движется с геометрией) - только тогда не
// маршим; иначе в открывшейся полосе у силуэта было бы чистое небо (баги Mariner 24.10).
bool covered(vec3 rd, vec2 uv_now) {
	if (P.hiz.x < 0.5) {
		return false;
	}
	if (!covered_at(uv_now)) {
		return false;
	}
	vec4 pc = P.prev_vp * vec4(rd, 0.0);
	if (pc.w <= 1e-4) {
		return false;
	}
	vec2 uv = vec2(pc.x / pc.w * 0.5 + 0.5, 0.5 - pc.y / pc.w * 0.5);
	if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
		return false;
	}
	return covered_at(uv);
}

float ign(vec2 px, float frame) {
	px += 5.588238 * mod(frame, 64.0);
	return fract(52.9829189 * fract(0.06711056 * px.x + 0.00583715 * px.y));
}

const ivec2 OFFS[4] = ivec2[4](ivec2(0, 0), ivec2(1, 1), ivec2(1, 0), ivec2(0, 1));

void main() {
	ivec2 hp = ivec2(gl_GlobalInvocationID.xy);
	ivec2 hsz = (ivec2(P.size.xy) + 1) / 2;
	if (hp.x >= hsz.x || hp.y >= hsz.y) {
		return;
	}
	ivec2 px = min(hp * 2 + OFFS[int(P.cam.w) & 3], ivec2(P.size.xy) - 1);
	vec2 uv = (vec2(px) + 0.5) * P.size.zw;
	vec4 cd = P.inv_vp * vec4(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0, 1.0, 1.0);   // строки текстуры - сверху вниз
	vec3 rd = normalize(cd.xyz / cd.w);
	if (covered(rd, uv)) {
		imageStore(out_img, hp, vec4(0.0, 0.0, 0.0, -1.0));
		return;
	}
	// у горизонта луч длиннее - шагов больше (как в Mariner)
	float n_steps = mix(P.misc.y * 1.6, P.misc.y, clamp(abs(rd.y) * 3.0, 0.0, 1.0));
	// CL3 (Häggström 2018, 4.2.2): при малом покрытии шаг короче - мелкие облака без шума и «лесенки»; пустота
	// перешагивается (безопасный шаг), так что цена растёт мало
	float cmax = 0.0;
	for (int i = 0; i < LAYER_COUNT; i++) {
		cmax = max(cmax, LAYER(i * CL_VEC4).w);
	}
	n_steps *= mix(1.5, 1.0, smoothstep(0.15, 0.55, cmax));
	vec4 c = cl_march(P.cam.xyz, rd, normalize(P.light.xyz), n_steps, ign(vec2(px), P.cam.w), int(P.info.y),
		P.misc.x, P.info.z);
	imageStore(out_img, hp, vec4(c.rgb * P.light.w, c.a));
}
