// RK1: камень «Лаборатории камней» — трипланар в осях камня (UV не нужен: без швов развёртки) по тайлу 0 материала
// породы (самостыкующийся: повторять можно). Против повторов — энтропия: у каждого камня своё смещение и поворот
// проекций, второй слой тайла другого масштаба и угла смешивается по низкочастотному шуму, оттенок по зерну.
// Атрибуты вершин (COLOR): r — глубина пор, g — свежий скол (граница плоскости среза), b — пятно (выветривание /
// окисление), a — открытость (AO по полю формы). Свежий скол — тёмный и без корки окисления; корка — на выветренной
// поверхности пятнами; налёт — в глубине пор.
shader_type spatial;
render_mode cull_back, depth_draw_opaque;

uniform sampler2D alb : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D nrm : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float tile_m = 0.3;            // м на тайл материала
uniform float bump = 1.0;
uniform float seed = 0.0;              // камень: смещение и поворот проекций, оттенок
uniform float entropy = 1.0;           // сила второго слоя тайла (0 — выкл.)
uniform vec3 tint : source_color = vec3(1.0);
uniform float hue_var = 0.06;          // разброс оттенка по камню
uniform vec3 oxide_color : source_color = vec3(0.34, 0.15, 0.06);
uniform float oxide = 0.0;             // корка окисления (0..1)
uniform vec3 salt_color : source_color = vec3(0.62, 0.6, 0.56);
uniform float salt = 0.0;              // налёт в порах (0..1)
uniform float pore_dark = 0.5;         // затемнение в глубине пор
uniform float rough_k = 1.0;

varying vec3 v_obj;
varying vec3 v_nobj;
varying vec4 v_attr;
// Камни поверх грунта (TerraStones, 18.11): пыль земли на обращённых вверх гранях и затенение у стыка с землёй.
// ground_k = 0 — выключено (обычные скалы). Уровень земли в осях камня — INSTANCE_CUSTOM.x, высота камня — .y.
uniform float ground_k = 0.0;
uniform vec3 dust_color : source_color = vec3(0.5, 0.45, 0.4);
uniform float dust = 0.0;
uniform float contact = 0.0;
uniform vec4 view_pos = vec4(0.0);     // камера игрока (xyz, w = 1 — задана): расстояния для схода на нет и заглубления
uniform float pom_distance = 0.0;      // дальность параллакса рельефа: заглубление камня (INSTANCE_CUSTOM.z, м) гаснет так же
varying vec2 v_ground;
varying float v_upw;

float h11(float n) { return fract(sin(n * 127.1) * 43758.5453); }
vec3 h31(float n) { return vec3(h11(n), h11(n + 17.3), h11(n + 41.7)); }
float hash3(vec3 p) { return fract(sin(dot(p, vec3(127.1, 311.7, 74.7))) * 43758.5453); }
float vnoise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = mix(mix(hash3(i), hash3(i + vec3(1, 0, 0)), f.x), mix(hash3(i + vec3(0, 1, 0)), hash3(i + vec3(1, 1, 0)), f.x), f.y);
	float b = mix(mix(hash3(i + vec3(0, 0, 1)), hash3(i + vec3(1, 0, 1)), f.x), mix(hash3(i + vec3(0, 1, 1)), hash3(i + vec3(1, 1, 1)), f.x), f.y);
	return mix(a, b, f.z);
}

void vertex() {
	v_obj = VERTEX;
	v_nobj = NORMAL;
	v_attr = COLOR;
	v_ground = INSTANCE_CUSTOM.xy;
	// 19.11: расстояние — до камеры игрока (view_pos ставит TerraStones), а не до камеры прохода: в проходе теней
	// CAMERA_POSITION_WORLD — камера света, и тень камня считалась бы для другого расстояния
	float dcam = distance(MODEL_MATRIX[3].xyz, view_pos.w > 0.5 ? view_pos.xyz : CAMERA_POSITION_WORLD);
	if (ground_k > 0.5 && INSTANCE_CUSTOM.w > 0.0) {
		// 19.11: к краю дальности сеток камень сходит на нет (INSTANCE_CUSTOM.w — дальность его яруса, м). Без этого
		// блок камней появлялся на бегу целиком, квадратом 4–8 м, и край «детальной» земли шёл по границам блоков
		VERTEX *= 1.0 - smoothstep(INSTANCE_CUSTOM.w * 0.65, INSTANCE_CUSTOM.w, dcam);
	}
	if (ground_k > 0.5 && INSTANCE_CUSTOM.z > 0.0 && pom_distance > 0.0) {
		// видимая земля (параллакс с глубиной) лежит ниже сетки рельефа только вблизи: камень опускается вместе с ней
		float f = 1.0 - smoothstep(pom_distance * 0.6, pom_distance, dcam);
		VERTEX += (inverse(MODEL_MATRIX) * vec4(0.0, -INSTANCE_CUSTOM.z * f, 0.0, 0.0)).xyz;
	}
	v_upw = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz).y;
}

// слой тайла: трипланар по осям камня; возвращает цвет, наклон нормали (в осях камня), шероховатость и AO
void tri(vec3 p, vec3 w, mat2 rot, vec3 off, out vec4 a, out vec3 tilt, out vec2 ra) {
	vec3 q = p / tile_m + off;
	vec2 uy = rot * q.xz;
	vec2 ux = rot * q.zy;
	vec2 uz = rot * q.xy;
	vec4 ay = texture(alb, uy);
	vec4 ax = texture(alb, ux);
	vec4 az = texture(alb, uz);
	vec4 ny = texture(nrm, uy);
	vec4 nx = texture(nrm, ux);
	vec4 nz = texture(nrm, uz);
	a = ay * w.y + ax * w.x + az * w.z;
	// наклон: (nx, nz) текстуры — наклон вдоль u, v; поворот rot переводит обратно
	mat2 ri = transpose(rot);
	vec2 ty = ri * (ny.rg * 2.0 - 1.0);
	vec2 tx = ri * (nx.rg * 2.0 - 1.0);
	vec2 tz = ri * (nz.rg * 2.0 - 1.0);
	tilt = vec3(ty.x, 0.0, ty.y) * w.y + vec3(0.0, tx.y, tx.x) * w.x + vec3(tz.x, tz.y, 0.0) * w.z;
	ra = vec2(ny.a * w.y + nx.a * w.x + nz.a * w.z, ny.b * w.y + nx.b * w.x + nz.b * w.z);
}

void fragment() {
	vec3 n = normalize(v_nobj);
	vec3 w = pow(abs(n), vec3(5.0));
	w /= w.x + w.y + w.z;
	vec3 r0 = h31(seed * 1.37 + 3.0);
	float ang0 = r0.x * 6.2831;
	mat2 rot0 = mat2(vec2(cos(ang0), sin(ang0)), vec2(-sin(ang0), cos(ang0)));
	vec4 a;
	vec3 tilt;
	vec2 ra;
	tri(v_obj, w, rot0, r0 * 7.0, a, tilt, ra);
	float mixk = 0.0;
	if (entropy > 0.0) {
		// второй слой: другой масштаб и угол — стыки тайла первого слоя не совпадают с их повтором
		float ang1 = ang0 + 0.5 + r0.y * 1.7;
		mat2 rot1 = mat2(vec2(cos(ang1), sin(ang1)), vec2(-sin(ang1), cos(ang1)));
		vec4 a2;
		vec3 tilt2;
		vec2 ra2;
		tri(v_obj * 0.43, w, rot1, r0.zyx * 9.0, a2, tilt2, ra2);
		mixk = entropy * smoothstep(0.3, 0.7, vnoise(v_obj / tile_m * 0.35 + r0 * 20.0));
		// второй слой мельче по размеру — вклад по контрасту (среднее сохраняется)
		a = mix(a, a2, mixk * 0.6);
		tilt = mix(tilt, tilt2 * 0.7, mixk * 0.6);
		ra = mix(ra, ra2, mixk * 0.6);
	}
	// возмущённая нормаль в осях камня → вид
	vec3 np = normalize(n + (tilt - n * dot(tilt, n)) * bump);
	NORMAL = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(np, 0.0)).xyz);

	float depth = v_attr.r;
	float fresh = v_attr.g;
	float patch = v_attr.b;
	float open = v_attr.a;
	vec3 col = a.rgb * tint;
	col *= 1.0 + hue_var * (vec3(h11(seed * 3.1), h11(seed * 5.7), h11(seed * 9.3)) - 0.5) * 2.0;
	// налёт в порах
	float salt_m = salt * smoothstep(0.25, 0.9, depth) * smoothstep(0.35, 0.65, patch + 0.25 * (vnoise(v_obj * 90.0) - 0.5));
	col = mix(col, salt_color * (0.7 + 0.5 * a.r), clamp(salt_m, 0.0, 1.0) * 0.8);
	// корка окисления: выветренная поверхность пятнами, не на свежем сколе, меньше в порах
	float ox = oxide * smoothstep(0.45, 0.8, patch + 0.35 * (vnoise(v_obj * 25.0 + seed) - 0.5)) * (1.0 - fresh * 0.85) * (1.0 - depth * 0.6);
	col = mix(col, oxide_color * (0.7 + 0.9 * a.r), clamp(ox, 0.0, 1.0) * 0.85);
	col *= 1.0 - pore_dark * depth;
	col *= mix(0.55, 1.0, fresh * 0.0 + 1.0 - fresh * 0.35);
	float seat = 1.0;
	float dusty = 0.0;
	if (ground_k > 0.5) {
		// пыль: больше на гранях, обращённых вверх, и у земли; в порах и на свежих сколах меньше
		float hh = clamp((v_obj.y - v_ground.x) / max(v_ground.y, 1e-4), 0.0, 1.0);        // 0 у земли … 1 на макушке
		// пыль лежит на всём камне (и на боках — иначе тёмная порода боков рядом со светлой землёй «из другого мира»)
		float dk = dust * (0.7 + 0.3 * smoothstep(-0.1, 0.7, v_upw)) * (1.0 - 0.3 * depth);
		col = mix(col, dust_color * (0.85 + 0.3 * a.r), clamp(dk, 0.0, 1.0));
		// стык с землёй: нижняя треть над грунтом темнее (щель под камнем не видит неба)
		seat = mix(1.0 - contact, 1.0, smoothstep(0.0, 0.35, hh));
		col *= mix(0.9, 1.0, seat);
		dusty = clamp(dk, 0.0, 1.0);
	}
	ALBEDO = col;
	ROUGHNESS = mix(clamp(ra.x * rough_k, 0.2, 1.0), 0.92, dusty);      // пыльный камень матовый, как земля: без блика неба
	// под пылью поры и сколы породы не гасят свет неба (иначе в тени камень намного темнее такой же пыльной земли)
	AO = mix(mix(1.0, ra.y * open, 0.85), 1.0, dusty * 0.8) * seat;
	AO_LIGHT_AFFECT = 0.8;
	SPECULAR = 0.35;
}
