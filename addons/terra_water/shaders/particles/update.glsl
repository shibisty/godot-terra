#[compute]
#version 450
// Шаг частиц: тяжесть, сопротивление воздуха к ветру (пыль идёт с ветром, капли - баллистикой),
// гибель в воде, о корпус/груз/надстройку (коробки в осях корабля), попадания в стёкла (запись в Hits).
// Свободные частицы в кольце «срыва» рождаются сами на гребнях с пеной вокруг камеры при сильном ветре.
layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;
#include "../fft_domain.gdshaderinc"
#include "common.glsl.inc"
// WATER_SHIP (Mariner): #include "../hull.gdshaderinc" - обводы судна; в Terra судна нет (include RDShaderFile
// обрабатывается до #ifdef, поэтому строки нет совсем)

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	uint idx = uint(px.y * PN + px.x);
	vec4 pa = imageLoad(pos_img, px);
	vec4 va = imageLoad(vel_img, px);
	if (pa.w >= 0.0) {
		pa.xyz -= P.shift.xyz;       // WT9: плавающее начало Terra сдвинулось - частицы на тех же местах мира
	}
	float dt = P.sim.x;
	if (pa.w < 0.0) {
		// срыв пены с гребней: только в своём участке кольца
		uint cs = uint(P.ship_info.z), cn = uint(P.ship_info.w);
		uint rel = (idx + uint(PN * PN) - cs) % uint(PN * PN);
		if (rel >= cn || P.sim.z <= 0.0) {
			return;
		}
		uvec3 s = uvec3(idx, uint(P.sim.y * 60.0), 99u);
		if (rnd(s) > P.sim.z / float(max(cn, 1u))) {
			return;
		}
		float a = rnd(s + uvec3(1u)) * 6.2831853;
		// SB5 (видео Horizon 06.11: брызги на сжатых гребнях вокруг камеры): ближе к камере гуще (r ~ u^0.75)
		float r = pow(rnd(s + uvec3(2u)), 0.75) * P.sim.w;
		// в шторм часть сорванного уносится высоко (P.light.w - высота, до которой ветер держит пыль);
		// поднятая пыль - не только над пеной: воздух ею полон. Её круг сдвинут на ветер от камеры:
		// всё, что рождается с подветренной стороны, мимо судна уже не пролетит
		float lift = P.light.w * pow(rnd(s + uvec3(6u)), 1.4);
		vec2 wd = length(P.wind.xz) > 0.1 ? normalize(P.wind.xz) : vec2(0.0);
		vec2 xz = P.cam.xz + vec2(cos(a), sin(a)) * r - (lift >= 2.0 ? wd * P.sim.w * 0.6 : vec2(0.0));
		if (lift < 2.0) {
			// гребень с пеной или SB5 - сжатый гребень (якобиан каскадов 0, 1: там, где волна сжимается, срывается вода)
			float foam = 0.0;
			float fold = 0.0;
			for (int c = 0; c < 2; c++) {
				vec4 dv = textureLod(deriv_tex, vec3(fft_dom(xz, c) / P.tiles[c], float(c)), 0.0);
				foam = max(foam, dv.w);
				fold += max(1.0 - dv.z, 0.0);
			}
			if (foam < P.cam.w && fold * envelope(xz) < 0.75) {
				return;
			}
			lift = 0.0;
		}
		float h = water_height(xz);
		vec3 w = P.wind.xyz;
		// W25.4: у гребня - срыв (spindrift): мелкие капли у самой воды, сносит ветром полосами (вид 3), часть -
		// капли покрупнее; поднятая ветром пыль - короткая (вид 2, редеет за 2.5 с), а не 9-секундная стена
		vec4 vw;
		if (lift > 0.0) {
			vec3 v = w * (0.85 + 0.3 * rnd(s + uvec3(3u))) + vec3(0.0, 0.5 * rnd(s + uvec3(4u)), 0.0);
			vw = vec4(v, 2000.0 + 0.6 + 0.6 * rnd(s + uvec3(5u)));
		} else if (rnd(s + uvec3(5u)) < 0.7) {
			vec3 v = w * (0.5 + 0.3 * rnd(s + uvec3(3u))) + vec3(0.0, 0.3 + 0.9 * rnd(s + uvec3(4u)), 0.0);
			vw = vec4(v, 3000.0 + 0.15 + 0.2 * rnd(s + uvec3(6u)));
		} else {
			vec3 v = w * (0.35 + 0.3 * rnd(s + uvec3(3u))) + vec3(0.0, 1.5 + 3.0 * rnd(s + uvec3(4u)), 0.0);
			vw = vec4(v, 0.15);
		}
		imageStore(pos_img, px, vec4(xz.x, h + 0.2 + lift, xz.y, 0.0));
		imageStore(vel_img, px, vw);
		return;
	}
	float kind = floor(va.w / 1000.0);
	float size = va.w - kind * 1000.0;
	vec3 v = va.xyz;
	vec3 p = pa.xyz;
	vec3 p_prev = p;
	float age = pa.w + dt;
	// W25: жизнь по виду (пыль у корпуса - 9 с: ветер доносит её от носа до надстройки; короткая пыль - 2.5 с;
	// срыв с гребня - 1.4 с); сопротивление: капли - по диаметру (зерно слота: 0.5-4 мм, установившаяся скорость
	// падения 3-9 м/с), пыль и срыв почти следуют за воздухом
	float life = spray_life(kind);
	float k;
	float gk = 1.0;
	if (kind < 0.5) {
		k = P.wind.w / terminal_speed(drop_diam(rnd(uvec3(idx, 0u, 77u))));
	} else if (kind > 2.5) {
		k = 6.5;
	} else {
		k = 6.0;
		gk = 0.15;
	}
	vec3 acc = vec3(0.0, -P.wind.w * gk, 0.0) + (obstacle_wind(p, P.wind.xyz) - v) * k;
	v += acc * dt;
	if (kind > 0.5 && kind < 2.5) {
		// турбулентность (порывы): пыль расползается по высоте и в стороны, а не летит слоем
		uvec3 ts = uvec3(idx, uint(P.sim.y * 60.0), 7u);
		v += rnd_dir(ts) * (0.9 + 0.06 * length(P.wind.xyz)) * sqrt(dt) * 3.0;
	}
	p += v * dt;
	bool dead = age > life;
	if (!dead && p.y < water_height(p.xz) - 0.3) {
		dead = true;
		// W25.5: горсть капель упала в воду - на CPU станет кольцом в ближней сетке (SprayModel.drop_rings)
		if (kind < 0.5 && v.y < -1.0) {
			uint di = atomicAdd(H.drop_count, 1u);
			if (di < 128u) {
				H.hit[512u + di] = vec4(p.x, p.z, va.w - kind * 1000.0, length(v));
			}
		}
	}
	if (!dead) {
		vec3 lp = (P.ship_inv * vec4(p, 1.0)).xyz;
		vec3 lv = (P.ship_inv * vec4(v, 0.0)).xyz;
		vec3 lp0 = (P.ship_inv * vec4(p_prev, 1.0)).xyz;
		int np = int(P.ship_info.y);
		for (int i = 0; i < np && !dead; i++) {
			vec4 c = P.panes[i * 4];
			vec4 u = P.panes[i * 4 + 1];
			vec3 vv = P.panes[i * 4 + 2].xyz;
			vec3 n = P.panes[i * 4 + 3].xyz;
			// отрезок за шаг пересёк плоскость стекла снаружи внутрь (быстрые капли не проскакивают)
			float dn0 = dot(lp0 - c.xyz, n);
			float dn1 = dot(lp - c.xyz, n);
			if (dn0 > -0.05 && dn1 < 0.05 && dot(lv, n) < 0.0) {
				float tt = clamp(dn0 / max(dn0 - dn1, 1e-5), 0.0, 1.0);
				vec3 d = mix(lp0, lp, tt) - c.xyz;
				float su = dot(d, u.xyz);
				float sv = dot(d, vv);
				if (abs(su) < c.w && abs(sv) < u.w) {
					uint hi = atomicAdd(H.hit_count, 1u);
					if (hi < 512u) {
						H.hit[hi] = vec4(float(i), 0.5 + su / (2.0 * c.w), 0.5 - sv / (2.0 * u.w), length(lv) * (kind > 0.5 ? 0.3 : 1.0));
					}
					dead = true;
				}
			}
		}
		// корпус - по обводам (у носа и кормы уже коробки), остальное - коробки (надстройка, бэи)
#ifdef WATER_SHIP
		if (hl_inside(lp, 0.0)) {
			dead = true;
		}
#endif
		int nb = int(P.ship_info.x);
		for (int i = 0; i < nb && !dead; i++) {
			vec3 mn = P.boxes[i * 2].xyz;
			vec3 mx = P.boxes[i * 2 + 1].xyz;
			if (all(greaterThan(lp, mn)) && all(lessThan(lp, mx))) {
				dead = true;
			}
		}
	}
	if (dead) {
		imageStore(pos_img, px, vec4(p, -1.0));
		return;
	}
	imageStore(pos_img, px, vec4(p, age));
	imageStore(vel_img, px, vec4(v, va.w));
}
