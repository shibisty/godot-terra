#[compute]
#version 450
// CL3: карта теней облаков на земле (план weather_sky_plan «тени облаков на рельеф и воду»; идея - Häggström 2018,
// 3.5: марш к солнцу от земли; здесь - одна 2D-карта сверху вместо марша от каждого пикселя сцены). Тексель - точка
// на уровне моря (x, z мира); от неё луч к солнцу через слои облаков (без детали - форма), выход r - пропускание
// прямого света 0..1. Шейдеры рельефа, растений и воды (terra_cloud_shadow.gdshaderinc) переносят свою точку вдоль
// луча к солнцу на уровень моря и читают карту одной выборкой. Слои и время - те же униформы, что у марша облаков.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler3D shape_tex;
layout(set = 0, binding = 1) uniform sampler3D detail_tex;
layout(r16f, set = 0, binding = 2) uniform restrict writeonly image2D out_img;
layout(set = 0, binding = 3, std140) uniform Params {
	mat4 inv_vp;
	mat4 prev_vp;
	vec4 cam;
	vec4 size;
	vec4 light;        // к светилу xyz, сила
	vec4 misc;         // дымка (м), шагов, время, вес истории
	vec4 hiz;
	vec4 info;         // слоёв, шагов к светилу, дальность (м), 0
	vec4 lay[36];
	vec4 lit[8];
} P;
layout(push_constant, std430) uniform Shadow {
	vec4 rect;         // угол x, z (м, сцена), размер (м), текселей
	vec4 sun;          // к солнцу xyz (норм.), шагов
} S;

#define LAYER(i) P.lay[i]
#define LAYER_COUNT int(P.info.x)
#define LIT(i) P.lit[i]
#define SHAPE_TEX shape_tex
#define DETAIL_TEX detail_tex
#define CL_TIME P.misc.z
// cloud_layers.gdshaderinc: cl3 (метка версии: правка включаемого файла -> переимпорт)
#include "cloud_layers.gdshaderinc"

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	int n = int(S.rect.w);
	if (id.x >= n || id.y >= n) {
		return;
	}
	vec2 xz = S.rect.xy + (vec2(id) + 0.5) / float(n) * S.rect.z;
	vec3 L = normalize(S.sun.xyz);
	float T = 1.0;
	if (L.y > 0.02 && LAYER_COUNT > 0) {
		// толща слоёв по высоте: от нижнего основания до верхнего верха (с волнами основания)
		float y0 = 1e9;
		float y1 = -1e9;
		for (int i = 0; i < LAYER_COUNT; i++) {
			vec4 la = LAYER(i * CL_VEC4);
			vec4 le = LAYER(i * CL_VEC4 + 4);
			y0 = min(y0, la.x - le.x);
			y1 = max(y1, la.y + le.x);
		}
		y0 = max(y0, 0.0);
		float t0 = y0 / L.y;
		float t1 = y1 / L.y;
		int steps = int(S.sun.w);
		float ds = (t1 - t0) / float(steps);
		float od = 0.0;
		for (int k = 0; k < 48; k++) {
			if (k >= steps || od > 12.0) {
				break;
			}
			float t = t0 + (float(k) + 0.5) * ds;
			vec3 p = vec3(xz.x + L.x * t, L.y * t, xz.y + L.z * t);
			float hf;
			float ak;
			float sd;
			od += cl_extinction(p, false, hf, ak, sd) * ds;
		}
		// прямой свет сквозь облако: многократное рассеяние вперёд пропускает больше, чем exp(-od) (тонкие края
		// и Ci-подобные пелены - полутень, плотные Cu - почти полная тень)
		T = exp(-od * 0.6) * 0.85 + 0.15 * exp(-od * 0.08);
	}
	imageStore(out_img, id, vec4(T, 0.0, 0.0, 1.0));
}
