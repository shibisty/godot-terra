#[compute]
#version 450
// Накопление облаков по кадрам (WS0, перенос clouds_resolve.glsl Mariner; как DG cs_cresolve): свежий кадр + история, перепроецированная по повороту
// камеры (облака на бесконечности - важен только поворот). История зажимается окрестностью свежих (± k·σ) -
// без шлейфов при повороте и при движении облаков.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D fresh_tex;
layout(set = 0, binding = 1) uniform sampler2D hist_tex;
layout(rgba16f, set = 0, binding = 2) uniform restrict writeonly image2D out_img;
layout(set = 0, binding = 3, std140) uniform Params {
	mat4 inv_vp;
	mat4 prev_vp;
	vec4 cam;
	vec4 size;
	vec4 light;
	vec4 misc;         // дымка, шагов, время, вес истории (начало Params - как в clouds_march.glsl)
} P;

const ivec2 OFFS[4] = ivec2[4](ivec2(0, 0), ivec2(1, 1), ivec2(1, 0), ivec2(0, 1));

// fresh_tex - в половину по каждой оси (шахматка 2x2 из clouds_march): свой пиксель этого кадра берётся точно,
// остальные - из истории, зажатой окрестностью свежих.
void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (px.x >= int(P.size.x) || px.y >= int(P.size.y)) {
		return;
	}
	vec2 uv = (vec2(px) + 0.5) * P.size.zw;
	ivec2 hsz = (ivec2(P.size.xy) + 1) / 2;
	ivec2 hp = px / 2;
	bool own = (px - hp * 2) == OFFS[int(P.cam.w) & 3];
	// окрестность 3x3 свежих (без меток «закрыто судном», альфа < 0): среднее и разброс
	vec4 m1 = vec4(0.0);
	vec4 m2 = vec4(0.0);
	float nv = 0.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec4 c = texelFetch(fresh_tex, clamp(hp + ivec2(x, y), ivec2(0), hsz - 1), 0);
			if (c.a >= 0.0) {
				m1 += c;
				m2 += c * c;
				nv += 1.0;
			}
		}
	}
	vec4 clear = vec4(0.0, 0.0, 0.0, 1.0);
	m1 = nv > 0.0 ? m1 / nv : clear;
	vec4 sig = nv > 0.0 ? sqrt(max(m2 / nv - m1 * m1, vec4(0.0))) : vec4(0.0);
	vec4 cur;
	// есть ли у пикселя свежие облака этого кадра (свои или соседей). Баги Mariner 24.10: если весь блок 3x3 был помечен
	// «закрыто» (Hi-Z прошлого кадра, а камера сдвинулась - силуэт ушёл), бралось «чистое небо» (0,0,0,1) и
	// держалось историей несколько кадров: светлая кайма цвета неба вокруг силуэтов при быстром движении
	// камеры. Теперь такой пиксель берёт перепроецированную историю (облака на месте), без зажатия.
	bool have_cur = nv > 0.0;
	if (own) {
		cur = texelFetch(fresh_tex, hp, 0);
		if (cur.a < 0.0) {
			cur = m1;                     // закрытое - соседними облаками (для истории и краёв силуэта)
		} else {
			have_cur = true;
		}
	} else {
		cur = nv >= 9.0 ? textureLod(fresh_tex, uv, 0.0) : m1;
	}
	// перепроекция: направление этого пикселя -> экран прошлого кадра
	vec4 cd = P.inv_vp * vec4(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0, 1.0, 1.0);
	vec3 rd = normalize(cd.xyz / cd.w);
	vec4 pc = P.prev_vp * vec4(rd, 0.0);
	vec4 res = cur;
	float w = P.misc.w;
	if (pc.w > 1e-4 && w > 0.0) {
		vec2 puv = vec2(pc.x / pc.w * 0.5 + 0.5, 0.5 - pc.y / pc.w * 0.5);
		if (all(greaterThan(puv, vec2(0.0))) && all(lessThan(puv, vec2(1.0)))) {
			vec4 h = textureLod(hist_tex, puv, 0.0);
			if (have_cur) {
				h = clamp(h, m1 - sig * (own ? 1.6 : 2.4), m1 + sig * (own ? 1.6 : 2.4));
				res = mix(cur, h, own ? w : max(w, 0.93));
			} else {
				res = h;
			}
		}
	}
	imageStore(out_img, px, res);
}
