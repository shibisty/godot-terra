// Общие данные GPU-частиц воды (подключается в emit/update через #include).
#define PN 256
layout(rgba32f, set = 0, binding = 0) uniform image2D pos_img;   // xyz, возраст (< 0 - свободна)
layout(rgba32f, set = 0, binding = 1) uniform image2D vel_img;   // скорость xyz, w = вид * 1000 + размер

struct Req {
	vec4 pos_count;   // точка, сколько
	vec4 vel_spread;  // скорость, разброс (доля)
	vec4 misc;        // размер, вид (0 капли, 1 пыль), начало в кольце, разброс скорости
};
layout(set = 0, binding = 2, std430) buffer Reqs {
	uvec4 header;     // x - число запросов
	Req req[];
} R;

layout(set = 0, binding = 3, std430) buffer Hits {
	uint hit_count;   // число попаданий в стёкла
	uint drop_count;  // W25.5: капель, упавших в воду (записаны первые 128 - с hit[512])
	uint hit_pad1;
	uint hit_pad2;
	vec4 hit[];       // стекло, u, v, скорость; с 512 - упавшие капли: x, z, размер горсти, скорость
} H;

layout(set = 0, binding = 4, std140) uniform Params {
	vec4 sim;        // dt, время, выпуск срыва за кадр, радиус срыва
	vec4 wind;       // скорость ветра xyz, g
	vec4 cam;        // камера xyz, порог пены
	vec4 water;      // уровень моря, FFT вкл, скорость судна x, z
	vec4 tiles;      // плитки каскадов
	vec4 env;        // центр шторма xz, радиус, дальний множитель
	vec4 rogue_a;    // направление, k, omega
	vec4 rogue_b;    // центр, амплитуда с ростом, фаза
	vec4 rogue_c;    // sigma_l, sigma_c, q, вкл
	mat4 ship_inv;
	vec4 ship_info;  // коробок, стёкол, начало кольца срыва, длина кольца срыва
	vec4 light;      // цвет света
	vec4 shift;      // WT9 (Terra): сдвиг плавающего начала xyz - живым частицам один шаг
	vec4 boxes[48];  // min, max (оси корабля): надстройка + бэи
	vec4 panes[48];  // до 12 стёкол: центр+полуширина, ось u+полувысота, ось v, нормаль наружу
} P;

layout(set = 0, binding = 5) uniform sampler2DArray disp_tex;
layout(set = 0, binding = 6) uniform sampler2DArray deriv_tex;

uint hash3(uvec3 v) {
	uint h = v.x * 0x8da6b343u ^ v.y * 0xd8163841u ^ v.z * 0xcb1ab31fu;
	h ^= h >> 16; h *= 0x7feb352du; h ^= h >> 15; h *= 0x846ca68bu; h ^= h >> 16;
	return h;
}
float rnd(uvec3 v) { return float(hash3(v) & 0xffffffu) / 16777216.0; }
vec3 rnd_dir(uvec3 s) {
	float z = rnd(s) * 2.0 - 1.0;
	float a = rnd(s + uvec3(7u, 3u, 1u)) * 6.2831853;
	float r = sqrt(max(1.0 - z * z, 0.0));
	return vec3(r * cos(a), z, r * sin(a));
}

// W25 (как SprayModel): жизнь по виду (0 капли, 1 пыль у корпуса, 2 короткая пыль, 3 срыв с гребней), с
float spray_life(float kind) {
	return kind > 2.5 ? 1.4 : (kind > 1.5 ? 2.5 : (kind > 0.5 ? 9.0 : 5.0));
}

// диаметр капли, мм (зерно 0..1) и установившаяся скорость её падения, м/с
float drop_diam(float seed) {
	return 0.5 + 3.5 * seed * seed;
}

float terminal_speed(float d_mm) {
	return min(4.0 * pow(max(d_mm, 0.05), 0.6), 9.2);
}

float envelope(vec2 p) {
	float d = length(p - P.env.xy);
	return mix(1.0, P.env.w, smoothstep(P.env.z * 0.5, P.env.z, d));
}

// высота воды в точке (без обращения горизонтального смещения - для брызг достаточно)
float water_height(vec2 p) {
	float h = P.water.x;
	if (P.water.y > 0.5) {
		float e = envelope(p);
		for (int c = 0; c < 3; c++) {
			h += textureLod(disp_tex, vec3(fft_dom(p, c) / P.tiles[c], float(c)), 0.0).y * e;
		}
	}
	if (P.rogue_c.w > 0.5) {
		// волна-убийца: метка точки p - обращение горизонтального смещения вдоль хода (Ньютон, с наклоном гребня
		// при обрушении: c.w - 1, Ocean._rogue_eval)
		vec2 d = P.rogue_a.xy;
		float k = P.rogue_a.z;
		float L = max(P.rogue_c.w - 1.0, 0.0);
		vec2 q = p;
		float a = 0.0;
		float th = 0.0;
		for (int it = 0; it < 5; it++) {
			vec2 rel = q - P.rogue_b.xy;
			float sl = dot(rel, d);
			float sc = dot(rel, vec2(-d.y, d.x));
			a = P.rogue_b.z * exp(-0.5 * (sl * sl / (P.rogue_c.x * P.rogue_c.x) + sc * sc / (P.rogue_c.y * P.rogue_c.y)));
			th = k * dot(d, q) - P.rogue_a.w * P.sim.y + P.rogue_b.w;
			if (it == 4) {
				break;
			}
			float co = cos(th);
			float si = sin(th);
			float dx = P.rogue_c.z * a * co + 0.5 * L * a * (1.0 + si);
			float j = 1.0 - k * P.rogue_c.z * a * si + 0.5 * k * L * a * co;
			q -= d * ((dot(q - p, d) + dx) / max(j, 0.2));
		}
		h += a * sin(th) - 0.5 * k * a * a * cos(2.0 * th);
	}
	return h;
}


// Обтекание надстройки (коробка boxes[0..1] в осях судна): потенциальное обтекание сферы в осях,
// нормированных на полуразмеры коробки, + аэродинамическая тень (след) за ней с турбулентностью.
// wind - ветер в мире; поток считается относительно судна (вымпельный), потом возвращается в мир.
vec3 obstacle_wind(vec3 p, vec3 wind) {
	vec3 mn = P.boxes[0].xyz;
	vec3 mx = P.boxes[1].xyz;
	vec3 c = (mn + mx) * 0.5;
	vec3 h = max((mx - mn) * 0.5, vec3(0.5));
	vec3 vs = vec3(P.water.z, 0.0, P.water.w);
	mat3 inv = mat3(P.ship_inv);                    // мир -> оси судна (поворот)
	mat3 rot = transpose(inv);
	vec3 U = inv * (wind - vs);                     // вымпельный поток в осях судна
	vec3 lp = (P.ship_inv * vec4(p, 1.0)).xyz;
	vec3 q0 = (lp - c) / h;
	// «сфера» по норме L8 (почти коробка), чуть больше коробки - поток не задевает рёбра
	vec3 q4 = q0 * q0 * q0 * q0;
	float r = pow(dot(q4, q4), 0.125) / 1.147;
	vec3 q = q0 / max(length(q0), 1e-4) * r;
	if (r > 4.0) {
		return wind;
	}
	vec3 Un = U / h;
	float un = length(Un);
	if (un < 1e-4) {
		return wind;
	}
	vec3 v;
	if (r < 1.0) {
		v = Un * 0.05;
	} else {
		float r3 = r * r * r;
		v = Un * (1.0 + 0.5 / r3) - 1.5 * dot(Un, q) * q / (r3 * r * r);
	}
	// след за надстройкой: поток ослаблен, вихри
	vec3 ud = Un / un;
	float s = dot(q, ud);
	float lat = length(q - s * ud);
	float wake = s > 0.0 ? exp(-lat * lat / 1.1) * exp(-s / 3.5) : 0.0;
	float t = P.sim.y;
	vec3 turb = vec3(sin(q.y * 3.1 + t * 2.3) + sin(q.z * 2.3 - t * 1.7), sin(q.x * 2.7 + t * 1.9), cos(q.x * 3.3 - t * 2.1) + sin(q.y * 1.9 + t)) * 0.35 * un;
	v = mix(v, v * 0.25 + turb, wake);
	return rot * (v * h) + vs;
}
