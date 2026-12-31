shader_type spatial;
// W25.1: пелена удара (SpraySheets). Лист растёт из линии контакта (кольца), точка (u, v) - вода, выброшенная в
// v x DUR с от начала, летит по баллистике (как SpraySheets.sheet_point); лист истончается и рвётся дырами (шум с
// зерном листа, порог растёт с «порванностью»), кромка (первая вода, v ~ 0) - белая аэрированная. Свет - вода:
// отражение неба по Френелю, блик светила, преломление кадра сквозь лист, бирюза на просвет; ниже уровня моря - нет.
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, world_vertex_coords;

uniform vec3 fx_sun_col = vec3(1.0);   // Terra: свет - от TerraOcean.light_params (не глобальная униформа)
uniform vec3 fx_sun_dir = vec3(0.3, 0.6, -0.75);
uniform vec3 fx_amb_col = vec3(0.5, 0.55, 0.6);
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform vec4 sh_a[24];      // центр xyz, время с выпуска (< 0 - пусто)
uniform vec4 sh_b[24];      // ось линии xyz, полудлина / радиус
uniform vec4 sh_c[24];      // нормаль наружу xyz, объём м³
uniform vec4 sh_d[48];      // [2i] v вверх, v наружу, длительность выброса, кольцо; [2i+1] ветер xyz, «стена» (0 нет, 1 крыло, 2 фронт;
                            // < 0 - «кожа» поверх тела стены в жидкости MPM: тонкая, полупрозрачная)
uniform float sea_level = 0.0;
uniform vec3 foam_color = vec3(0.86, 0.9, 0.93);
uniform vec3 water_tint = vec3(0.1, 0.42, 0.45);    // бирюза на просвет

const float TEAR = 0.6;
const float G = 9.81;

varying float v_alpha;
varying float v_rim;
varying float v_torn;
varying float v_thin;
varying vec2 v_uv;
varying float v_seed;
varying float v_h;          // высота над линией выброса / высота вершины (стена: белеет и уходит в пыль кверху)
varying float v_wall;
varying float v_skin;       // стена с телом в MPM: лист - только тонкая кожа (объём даёт жидкость)

vec4 sheet_point(int s, float u, float v, float t) {
	vec4 a = sh_a[s];
	vec4 b = sh_b[s];
	vec4 c = sh_c[s];
	vec4 d = sh_d[s * 2];
	vec3 w = sh_d[s * 2 + 1].xyz;
	float tau = t - v * d.z;
	vec3 base;
	vec3 o;
	float shape = 1.0;
	if (d.w > 0.5) {
		float an = 6.2831853 * u;
		vec3 rd = vec3(cos(an), 0.0, sin(an));
		base = a.xyz + rd * b.w;
		o = rd;
	} else {
		base = a.xyz + b.xyz * b.w * (2.0 * u - 1.0);
		o = c.xyz;
		shape = sqrt(max(sin(3.14159265 * u), 0.0));
		float wall = abs(sh_d[s * 2 + 1].w);
		if (wall > 1.5) {
			shape = 1.0 - 0.3 * abs(2.0 * u - 1.0);                      // фронт стены у форштевня
		} else if (wall > 0.5) {
			shape = sqrt(max(sin(3.14159265 * (0.5 + 0.45 * u)), 0.0));   // крыло: от форштевня к корме слабее
		}
	}
	if (tau <= 0.0) {
		return vec4(base, 0.0);
	}
	vec3 v0 = vec3(0.0, 1.0, 0.0) * d.x * (1.0 - 0.35 * v) * mix(0.35, 1.0, shape) + o * d.y * mix(0.5, 1.0, shape);
	vec3 p = base + v0 * tau + vec3(0.0, -0.5 * G * tau * tau, 0.0) + w * 0.08 * tau * tau;
	return vec4(p, 1.0);
}

void vertex() {
	int s = int(VERTEX.z + 0.5);
	float u = VERTEX.x;
	float v = VERTEX.y;
	vec4 a = sh_a[s];
	float t = a.w;
	vec4 d = sh_d[s * 2];
	v_h = 0.0;
	v_wall = 0.0;
	v_skin = 0.0;
	if (t < 0.0) {
		VERTEX = vec3(0.0, -1e4, 0.0);
		v_alpha = 0.0;
	} else {
		vec4 p = sheet_point(s, u, v, t);
		float du = 0.02;
		vec3 pu = sheet_point(s, min(u + du, 1.0), v, t).xyz - sheet_point(s, max(u - du, 0.0), v, t).xyz;
		vec3 pv = sheet_point(s, u, min(v + 0.05, 1.0), t).xyz - sheet_point(s, u, max(v - 0.05, 0.0), t).xyz;
		vec3 n = cross(pu, pv);
		NORMAL = length(n) > 1e-6 ? normalize(n) : vec3(0.0, 1.0, 0.0);
		VERTEX = p.xyz;
		float apex = max(d.x * d.x / (2.0 * G), 0.5);
		v_h = clamp((p.y - sheet_point(s, u, v, -1.0).y) / apex, 0.0, 1.2);
		v_wall = min(abs(sh_d[s * 2 + 1].w), 1.0);
		v_skin = sh_d[s * 2 + 1].w < 0.0 ? 1.0 : 0.0;
		float life = d.z + TEAR;
		v_torn = clamp((t - d.z * 0.6) / (TEAR + d.z * 0.4), 0.0, 1.0);   // SpraySheets.torn
		// площадь растёт с квадратом возраста - лист тоньше
		v_thin = clamp(t / max(life, 0.1), 0.0, 1.0);
		v_alpha = p.w * smoothstep(sea_level - 0.5, sea_level + 0.1, p.y);      // под водой - нет
		v_alpha *= 1.0 - smoothstep(0.8, 1.0, t / life);
	}
	v_rim = 1.0 - smoothstep(0.0, 0.25, v);
	v_uv = vec2(u, v);
	v_seed = float(s) * 0.731;
}

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash12(i), hash12(i + vec2(1, 0)), f.x), mix(hash12(i + vec2(0, 1)), hash12(i + vec2(1, 1)), f.x), f.y);
}

void fragment() {
	if (v_alpha <= 0.001) {
		discard;
	}
	// дыры: рисунок вытянут по ходу выброса (лист рвётся на струи - ligaments), растут с порванностью; кромка
	// рвётся первой на пальцы
	vec2 q = vec2(v_uv.x * 26.0, v_uv.y * 7.0) + vec2(v_seed * 17.0, v_seed * 5.0);
	float n = vnoise(q) * 0.6 + vnoise(q * vec2(2.3, 1.7)) * 0.4;
	float fingers = vnoise(vec2(v_uv.x * 40.0 + v_seed * 3.0, 0.5));
	float thr = v_torn * 1.15 - 0.15 + v_rim * 0.35 * fingers;
	// стена удара носом: вертикальные «перья» (струи вдоль полёта), чем выше - тем рванее; верх - в пыль
	float feather = 0.0;
	if (v_wall > 0.5) {
		vec2 fq = vec2(v_uv.x * 110.0 + v_seed * 7.0, v_h * 2.5 + v_uv.y * 3.0);
		feather = vnoise(fq) * 0.65 + vnoise(fq * vec2(2.7, 1.3)) * 0.35;
		n = mix(n, feather, smoothstep(0.15, 0.6, v_h));
		thr += smoothstep(0.55, 1.0, v_h) * 0.45 - 0.1 * (1.0 - v_h);
	}
	if (n < thr) {
		discard;
	}
	float edge = smoothstep(thr, thr + 0.08, n);       // край дыры - белее (пена на краях струй)
	vec3 V = normalize(CAMERA_POSITION_WORLD - (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz);
	vec3 N = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	if (dot(N, V) < 0.0) {
		N = -N;
	}
	float ndv = clamp(dot(N, V), 0.0, 1.0);
	float fres = 0.02 + 0.98 * pow(1.0 - ndv, 5.0);
	// преломление кадра сквозь лист (сдвиг по нормали в экране)
	vec2 off = (VIEW_MATRIX * vec4(N, 0.0)).xy * 0.03 * (1.0 - v_thin);
	vec3 behind = textureLod(screen_tex, SCREEN_UV + off, 1.0).rgb;
	vec3 sky = fx_amb_col * 1.4;
	vec3 L = normalize(fx_sun_dir);
	vec3 H = normalize(L + V);
	float spec = pow(max(dot(N, H), 0.0), 120.0) * 4.0;
	float back = pow(max(dot(-V, L), 0.0), 4.0);                  // на просвет против солнца
	vec3 col = mix(behind * mix(vec3(1.0), water_tint * 2.0, 0.35), sky, fres) + fx_sun_col * (spec + back * 0.6 * water_tint);
	// белая аэрированная кромка и края дыр; к концу - вся пелена в пузырях (белеет)
	float white = clamp(v_rim * 0.9 + (1.0 - edge) * 0.6 + v_torn * 0.35, 0.0, 1.0);
	// стена: внизу бирюза на просвет (уже с пузырями), выше ~40 % - аэрированная белая вода
	white = max(white, v_wall * mix(0.25, 1.0, smoothstep(0.15, 0.55, v_h)) * (1.0 - 0.5 * v_skin));
	vec3 foam = foam_color * (fx_amb_col * 1.1 + fx_sun_col * (0.3 + 0.5 * back));
	ALBEDO = mix(col, foam, white);
	ALPHA = v_alpha * mix(mix(0.55, 0.85, fres), 0.95, white) * (1.0 - 0.5 * v_thin * (1.0 - white));
	ALPHA = max(ALPHA, v_alpha * v_wall * 0.8 * (1.0 - v_skin));      // аэрированная вода стены непрозрачна
	ALPHA *= 1.0 - 0.55 * v_skin;                                      // кожа поверх жидкости - тонкая
	ALPHA *= 1.0 - v_wall * smoothstep(0.75, 1.05, v_h) * 0.85;      // вершина стены - пылью (частицы, дымка)
}
