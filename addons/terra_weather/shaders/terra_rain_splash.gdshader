// Брызги удара капли (TerraRain, вторичный излучатель капель и стоков). Разбивается ли капля — по поверхности под
// точкой удара (20.11, решение пользователя):
//   сухой грунт — нет (впитывается); мокрый — слабо: реже, ниже и медленнее (ground_wet — мокрость грунта);
//   лужа — да, «корона» вверх (круги на луже рисует её шейдер);
//   вода (море, озеро ниже уровня воды) — да, ниже и мельче (круги — шейдер воды);
//   твёрдое над грунтом (крыша, навес, скала, камень выше surf_hard м) — да, шире и быстрее.
// Поверхность — карта участка вокруг камеры от луж (TerraPuddles): R — высота грунта, G — 1 там, где лужа
// (оси рельефа: surf_rect = x0, z0, ширина, глубина; мир = оси рельефа + terra_off). Без карты — бьётся везде.
shader_type particles;

uniform sampler2D surf_map : filter_nearest, repeat_disable;
uniform vec4 surf_rect = vec4(0.0);
uniform vec3 terra_off = vec3(0.0);
uniform float water_y = -100000.0;          // уровень моря и водоёмов в мире, м
uniform float surf_hard = 0.25;             // выше грунта на столько — твёрдое
uniform bool have_map = false;
uniform float gravity = 9.8;
uniform float ground_wet = 0.0;

float h11(uint n) {
	n = (n << 13u) ^ n;
	n = n * (n * n * 15731u + 789221u) + 1376312589u;
	return float(n & 0x7fffffffu) / float(0x7fffffff);
}

void start() {
	if (RESTART_POSITION) {
		TRANSFORM = EMISSION_TRANSFORM;
	}
	vec3 p = TRANSFORM[3].xyz;
	int kind = 3;
	if (p.y < water_y + 0.08) {
		kind = 2;
	} else if (have_map) {
		vec2 uv = ((p - terra_off).xz - surf_rect.xy) / surf_rect.zw;
		kind = 0;
		if (all(greaterThanEqual(uv, vec2(0.0))) && all(lessThanEqual(uv, vec2(1.0)))) {
			vec4 s = textureLod(surf_map, uv, 0.0);
			if (p.y > s.r + terra_off.y + surf_hard) {
				kind = 3;
			} else if (s.g > 0.5) {
				kind = 1;
			}
		}
	}
	uint sd = NUMBER * 747796405u + RANDOM_SEED * 2891336453u + INDEX;
	if (kind == 0 && h11(sd + 5u) > 0.6 * ground_wet) {
		ACTIVE = false;
	} else {
		float a = h11(sd) * 6.2831853;
		float r1 = h11(sd + 17u);
		float r2 = h11(sd + 91u);
		// угол от вертикали и скорость — по поверхности
		float tilt = kind == 3 ? mix(0.5, 1.25, r1) : (kind == 1 ? mix(0.15, 0.7, r1) : (kind == 2 ? mix(0.2, 0.9, r1) : mix(0.4, 1.2, r1)));
		float spd = kind == 3 ? mix(1.2, 2.8, r2) : (kind == 1 ? mix(0.8, 1.8, r2) : (kind == 2 ? mix(0.5, 1.2, r2) : mix(0.35, 0.9, r2)));
		vec3 dir = vec3(sin(tilt) * cos(a), cos(tilt), sin(tilt) * sin(a));
		VELOCITY = dir * spd;
		TRANSFORM[3].xyz += vec3(0.0, 0.01, 0.0);
		CUSTOM = vec4(0.0, kind == 3 ? mix(0.6, 1.1, r2) : (kind == 0 ? mix(0.35, 0.6, r2) : mix(0.5, 0.9, r2)), float(kind), 0.0);
	}
}

void process() {
	VELOCITY.y -= gravity * DELTA;
	float s = CUSTOM.y;
	vec3 yv = length(VELOCITY) > 1e-4 ? normalize(VELOCITY) : vec3(0.0, 1.0, 0.0);
	vec3 xv = normalize(cross(yv, abs(yv.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
	vec3 zv = cross(xv, yv);
	TRANSFORM[0].xyz = xv * s;
	TRANSFORM[1].xyz = yv * s;
	TRANSFORM[2].xyz = zv * s;
}
