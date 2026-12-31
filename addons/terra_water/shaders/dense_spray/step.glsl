#[compute]
#version 450
// Плотная взвесь (DenseSpray), шаг по времени: перенос плотности и скорости воздуха (полулагранжево, заодно и сдвиг
// окна за событием), сопротивление - скорость тянется к ветру, вихри - curl 3D-шума, таяние, оседание; источники -
// «носители» капель (сферы со скоростью: струи удара, вал; стенд - залп) и цель заливки (дым CS2); в стенах /
// судне - ноль. Без проекции давления: для взвеси в ветре хватает (несжимаемость не видна).

// WATER_SHIP_HULL: сюда игра вставляет обводы судна (hl_inside) и define с этим именем (DenseSpray.step_compiler)

layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;

layout(set = 0, binding = 0) uniform sampler3D dens_in;
layout(set = 0, binding = 1) uniform sampler3D vel_in;
layout(r16f, set = 0, binding = 2) uniform restrict writeonly image3D dens_out;
layout(rgba16f, set = 0, binding = 3) uniform restrict writeonly image3D vel_out;
layout(r8, set = 0, binding = 4) uniform restrict readonly image3D solid;
layout(r16f, set = 0, binding = 5) uniform restrict readonly image3D fill;
layout(set = 0, binding = 6) uniform sampler3D noise_tex;
layout(set = 0, binding = 7, std430) restrict readonly buffer Packets {
	vec4 data[];            // [2i] - центр (мир) xyz, радиус; [2i+1] - скорость xyz, плотность в секунду
} PK;

layout(set = 0, binding = 9, std430) restrict readonly buffer Ship {
	mat4 world_to_ship;     // мир -> оси судна
	ivec4 info;             // x - есть судно, y - коробок надстройки
	vec4 boxes[];           // [2i] - min, [2i+1] - max (оси судна)
} SH;

layout(set = 0, binding = 8, std140) uniform U {
	vec4 origin;            // xyz - угол сетки (мир), w - клетка, м
	ivec4 dim;              // xyz - клеток, w - носителей
	vec4 wind;              // xyz - ветер, м/с, w - dt
	vec4 prm;               // x - таяние, 1/с, y - сопротивление (к ветру), 1/с, z - вихри, м/с, w - оседание, м/с
	vec4 shift;             // xyz - сдвиг окна за кадр (клеток), w - время, с
	vec4 prm2;              // x - сила заливки, y - масштаб вихрей (1/м), z - доля скорости носителя, w - -
} P;

vec3 to_uvw(vec3 cellpos) {
	return (cellpos + 0.5) / vec3(P.dim.xyz);
}

// поле вихрей: ротор векторного потенциала из каналов шума (бездивергентно - клубится, а не «дышит»)
vec3 curl(vec3 wp) {
	float e = 0.6;
	vec3 q = wp * P.prm2.y + vec3(0.0, 0.0, P.shift.w * 0.07);
	vec3 dx = vec3(e * P.prm2.y, 0.0, 0.0);
	vec3 dy = vec3(0.0, e * P.prm2.y, 0.0);
	vec3 dz = vec3(0.0, 0.0, e * P.prm2.y);
	vec4 px0 = texture(noise_tex, q - dx), px1 = texture(noise_tex, q + dx);
	vec4 py0 = texture(noise_tex, q - dy), py1 = texture(noise_tex, q + dy);
	vec4 pz0 = texture(noise_tex, q - dz), pz1 = texture(noise_tex, q + dz);
	// потенциал A = (g, b, a) шума
	float dAz_dy = py1.a - py0.a;
	float dAy_dz = pz1.b - pz0.b;
	float dAx_dz = pz1.g - pz0.g;
	float dAz_dx = px1.a - px0.a;
	float dAy_dx = px1.b - px0.b;
	float dAx_dy = py1.g - py0.g;
	return vec3(dAz_dy - dAy_dz, dAx_dz - dAz_dx, dAy_dx - dAx_dy) / (2.0 * e);
}

// судно: корпус по обводам (с палубой), надстройка - коробки
bool ship_wall(vec3 wp) {
	if (SH.info.x <= 0) {
		return false;
	}
	vec3 lp = (SH.world_to_ship * vec4(wp, 1.0)).xyz;
#ifdef WATER_SHIP_HULL
	if (hl_inside(lp, 0.3)) {
		return true;
	}
#endif
	for (int i = 0; i < SH.info.y; i++) {
		if (all(greaterThan(lp, SH.boxes[2 * i].xyz)) && all(lessThan(lp, SH.boxes[2 * i + 1].xyz))) {
			return true;
		}
	}
	return false;
}

// Носители, которые достают до рабочей группы (блок 4 x 4 x 4 клетки): отбор раз на группу, иначе каждая клетка
// перебирала бы всех (384 носителя x 440 тыс. клеток)
shared uint near_n;
shared uint near_id[384];

void gather() {
	if (gl_LocalInvocationIndex == 0u) {
		near_n = 0u;
	}
	barrier();
	memoryBarrierShared();
	vec3 lo = P.origin.xyz + (vec3(gl_WorkGroupID * gl_WorkGroupSize) + 0.5) * P.origin.w;
	vec3 hi = lo + 3.0 * P.origin.w;
	for (int i = int(gl_LocalInvocationIndex); i < P.dim.w; i += 64) {
		vec4 a = PK.data[2 * i];
		vec3 d = a.xyz - clamp(a.xyz, lo, hi);
		if (dot(d, d) < a.w * a.w) {
			near_id[atomicAdd(near_n, 1u)] = uint(i);
		}
	}
	barrier();
	memoryBarrierShared();
}

void main() {
	gather();
	ivec3 c = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(c, P.dim.xyz))) {
		return;
	}
	float h = P.origin.w;
	float dt = P.wind.w;
	vec3 wp = P.origin.xyz + (vec3(c) + 0.5) * h;
	bool wall = imageLoad(solid, c).r > 0.5;
	// взвесь обтекает рубку и мостик
	wall = wall || ship_wall(wp);
	if (wall) {
		imageStore(dens_out, c, vec4(0.0));
		imageStore(vel_out, c, vec4(0.0));
		return;
	}
	// перенос: откуда пришло (в клетках), с учётом сдвига окна
	vec3 here = vec3(c) + P.shift.xyz;
	vec3 v0 = texture(vel_in, to_uvw(here)).xyz;
	vec3 vt = v0 + curl(wp) * P.prm.z + vec3(0.0, -P.prm.w, 0.0);       // плотность несёт ветер + вихри + оседание
	vec3 back = here - vt * dt / h;
	float d = texture(dens_in, to_uvw(back)).r;
	vec3 v = texture(vel_in, to_uvw(here - v0 * dt / h)).xyz;
	// у краёв окна - к нулю (за окном взвеси нет)
	vec3 e = min(vec3(c), vec3(P.dim.xyz - 1) - vec3(c));
	// мягко и неровно (шум): иначе на виде сбоку облако - коробка окна
	float en = texture(noise_tex, wp * 0.05).r;
	float edge = smoothstep(0.0, 1.0, (min(min(e.x, e.y), e.z) - 1.0) / (4.0 + 8.0 * en));
	d *= edge;
	// таяние, сопротивление: скорость тянется к ветру
	d *= exp(-P.prm.x * dt);
	float k = exp(-P.prm.y * dt);
	v = P.wind.xyz + (v - P.wind.xyz) * k;
	// источники: носители капель
	for (uint q = 0u; q < near_n; q++) {
		uint i = near_id[q];
		vec4 a = PK.data[2u * i];
		vec4 b = PK.data[2u * i + 1u];
		float r = a.w;
		float dist = length(wp - a.xyz);
		if (dist < r) {
			float w = exp(-4.0 * dist * dist / (r * r));      // мягкое ядро: широкий спад - есть что «грызть» клубам
			d += b.w * w * dt;
			v = mix(v, b.xyz, clamp(w * P.prm2.z, 0.0, 1.0));
		}
	}
	// стена впереди по течению (лобовые стёкла, рубка): поток упирается - скорость к стене гасится, растекается
	// вверх и в стороны, взвесь копится у стекла (иначе она уходила бы в стену и пропадала)
	float sp = length(v);
	if (SH.info.x > 0 && sp > 0.5) {
		vec3 n = v / sp;
		float look = max(h * 1.5, sp * dt * 3.0);
		if (ship_wall(wp + n * look)) {
			vec3 side = cross(n, vec3(0.0, 1.0, 0.0));
			float sl = length(side);
			side = sl > 1e-3 ? side / sl : vec3(1.0, 0.0, 0.0);
			float hs = fract(sin(dot(vec3(c), vec3(12.9898, 78.233, 37.719))) * 43758.5453) - 0.5;
			v = v - n * dot(v, n) * 0.9 + (vec3(0.0, 0.5, 0.0) + side * hs) * sp * 0.45;
			d *= exp(-2.5 * dt);      // у стекла вода стекает, капли падают - видно снова через ~1 с
		}
	}
	// цель заливки (дым CS2): не ниже
	d = max(d, imageLoad(fill, c).r * P.prm2.x);
	imageStore(dens_out, c, vec4(clamp(d, 0.0, 4.0)));
	imageStore(vel_out, c, vec4(v, 0.0));
}
