shader_type spatial;
// V1: ствол / толстые ветви / корни из SDF (TerraSdfTree) с корой из объёма (TerraVolume) и POM.
// Развёртки нет: uv коры считается здесь — угол вокруг ближайшей оси (CUSTOM0 — точка оси и длина вдоль линии,
// CUSTOM1 — направление оси и радиус развёртки, CUSTOM2 — нормаль рамки, перенесённая вдоль линии) × целое число
// тайлов по окружности (шов на ветвлении угла невиден), вдоль — длина / период тайла.
render_mode cull_back, depth_draw_opaque;
#include "res://addons/terra/shaders/terra_cloud_shadow.gdshaderinc"   // CL3: тени облаков
// 28.11: z — доля гашения неба пологом у коры при лучах (TerraFloraTrees.bark_canopy_rt; 1 — как было)
global uniform vec4 terra_leaf_fill;
global uniform float terra_bark_dbg;
#include "res://addons/terra/shaders/terra_canopy.gdshaderinc"         // FL1 / FL2: свет под пологом

#include "res://addons/terra/shaders/terra_pom.gdshaderinc"

uniform float wood_relief = 6.0;   // сила волокон сухостоя в нормали
uniform float junction_mix : hint_range(0.0, 1.0) = 1.0;   // стыки: трипланар вместо проекции на ось
uniform float cavity_albedo : hint_range(0.0, 1.0) = 0.6;
uniform bool pom = true;
uniform bool horizon_shadow = true;
uniform float shadow_soft = 0.06;
uniform float ground_y = -1000.0;     // ниже — земля: кора темнее и влажнее (корни в почве)
// сухостой: полосы без коры по спирали вдоль ствола (видна выбеленная древесина — слой h_wood объёма)
uniform float dead_amount = 0.0;      // 0..1 — доля окружности без коры
uniform float dead_bands = 2.0;       // полос по окружности
uniform float dead_twist = 0.6;       // рад / м — спираль
uniform float dead_min_r = 0.06;      // тоньше — без сухостоя

varying vec3 v_pl;      // точка в осях модели
varying vec4 v_c0;
varying vec4 v_c1;
varying vec4 v_c2;
varying float v_jw;
varying vec2 v_uv;
varying vec3 v_tv;
varying vec3 v_bv;
varying vec3 v_nv;
varying float v_sh_on;

void vertex() {
	v_pl = VERTEX;
	v_c0 = CUSTOM0;
	v_c1 = CUSTOM1;
	v_c2 = CUSTOM2;
	v_jw = CUSTOM3.x;
}

void fragment() {
	vec3 ax = normalize(v_c1.xyz);
	vec3 q = v_pl - v_c0.xyz;
	vec3 rad = q - ax * dot(q, ax);
	float rl = length(rad);
	rad = rl > 1e-5 ? rad / rl : normalize(v_c2.xyz);
	vec3 nf = normalize(v_c2.xyz - ax * dot(v_c2.xyz, ax));
	vec3 bf = cross(ax, nf);
	float th = atan(dot(rad, bf), dot(rad, nf));
	float n_around = max(1.0, round(6.2831853 * max(v_c1.w, 0.01) / v_tile.x));
	vec2 uv0 = vec2(th / 6.2831853 * n_around, v_c0.w / v_tile.y);
	// касательная рамка (оси модели): +u — по углу (с учётом сжатия при числе тайлов), +v — вдоль оси
	vec3 Tm = normalize(cross(ax, rad));
	vec3 Nm = normalize((inverse(MODEL_MATRIX) * vec4((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz, 0.0)).xyz);
	vec3 Bm = normalize(ax - Nm * dot(ax, Nm));
	Tm = normalize(Tm - Nm * dot(Tm, Nm));
	vec3 cam_l = (inverse(MODEL_MATRIX) * vec4(CAMERA_POSITION_WORLD, 1.0)).xyz;
	vec3 Vm = normalize(cam_l - v_pl);
	// масштаб uv по u: метр по окружности = n_around / (2π r) тайлов → приведём глубину к метрам тайла
	float ku = (6.2831853 * max(rl, 0.01) / n_around) / v_tile.x;
	vec3 vt = vec3(dot(Vm, Tm) / ku, dot(Vm, Bm), dot(Vm, Nm));
	float dist = length(VERTEX);
	float depth_m;
	// на стыке проекции разных осей не совпадают — POM гасится, кора — трипланарно (в метрах, без сдвига)
	float jw = smoothstep(0.15, 0.85, v_jw) * junction_mix;
	// поверхность поперёк оси (развилка, торец, излом): проекция на ось вырождается в «веер» — тоже трипланар
	jw = max(jw, smoothstep(0.55, 0.85, abs(dot(Nm, normalize(v_c1.xyz)))));
	// маска сухостоя: спиральные полосы с рваным краем (шум вдоль длины)
	float pl = 0.0;
	if (dead_amount > 0.0 && v_c1.w > dead_min_r) {
		float sl = v_c0.w;
		float wob = sin(sl * 3.1 + v_c2.w * 1.7) * 0.5 + sin(sl * 7.3 + th * 2.0) * 0.25 + sin(sl * 17.0 + th * 5.0) * 0.12;
		float band = cos(th * dead_bands + sl * dead_twist + wob + v_c2.w * 2.3);
		float thr = 1.0 - 2.0 * dead_amount;
		pl = 2.0 * smoothstep(thr - 0.04, thr + 0.04, band);
	}
	vec2 uv = (pom && jw < 0.99) ? pom_trace(uv0, vt * vec3(1.0, 1.0, 1.0 / max(1.0 - jw, 0.02)), dist, pl, depth_m) : uv0;
	// мип — по производным исходной uv: у uv после POM производные рвутся (на кромках щелей) — блёстки вдали
	vec2 gx = dFdx(uv0), gy = dFdy(uv0);
	vec3 nt = textureGrad(v_normal, uv, gx, gy).rgb * 2.0 - 1.0;
	vec3 alb = textureGrad(v_albedo, uv, gx, gy).rgb;
	vec3 orm = textureGrad(v_orm, uv, gx, gy).rgb;
	if (jw > 0.01) {
		vec3 an = abs(Nm);
		an = pow(an, vec3(4.0));
		an /= (an.x + an.y + an.z);
		vec2 ux = v_pl.zy / v_tile, uy = v_pl.xz / v_tile, uz = v_pl.xy / v_tile;
		vec3 ta = texture(v_albedo, ux).rgb * an.x + texture(v_albedo, uy).rgb * an.y + texture(v_albedo, uz).rgb * an.z;
		vec3 to = texture(v_orm, ux).rgb * an.x + texture(v_orm, uy).rgb * an.y + texture(v_orm, uz).rgb * an.z;
		alb = mix(alb, ta, jw);
		orm = mix(orm, to, jw);
		nt = normalize(mix(nt, vec3(0.0, 0.0, 1.0), jw * 0.7));
	}
	// сухостой: древесина (выбеленная, волокна — нормаль от h_wood), край коры — уступ, POM его трассирует
	bool wood = false;
	if (pl > 0.01) {
		float hs = texture(v_height, uv).r;
		float hv = pom_h(uv, pl);
		if (hv < hs - 0.0003) {
			vec2 tx = 1.0 / vec2(textureSize(v_h_wood, 0));
			float dx = (texture(v_h_wood, uv + vec2(tx.x, 0)).r - texture(v_h_wood, uv - vec2(tx.x, 0)).r) / (2.0 * tx.x * v_tile.x);
			float dy = (texture(v_h_wood, uv + vec2(0, tx.y)).r - texture(v_h_wood, uv - vec2(0, tx.y)).r) / (2.0 * tx.y * v_tile.y);
			// вдали (тексель h_wood меньше пикселя) волокна гаснут: у h_wood нет мипов — иначе блёстки
			float fp = max(length(gx), length(gy)) * float(textureSize(v_h_wood, 0).x);
			float fade = 1.0 / (1.0 + fp * fp);
			nt = normalize(vec3(-dx * wood_relief * fade, -dy * wood_relief * fade, 1.0));
			// волокна древесины — из самой карты h_wood (выше / ниже местного среднего), без синуса (тот давал муар)
			float hw = texture(v_h_wood, uv).r;
			float hm = 0.25 * (texture(v_h_wood, uv + vec2(4.0 * tx.x, 0)).r + texture(v_h_wood, uv - vec2(4.0 * tx.x, 0)).r +
					texture(v_h_wood, uv + vec2(0, 4.0 * tx.y)).r + texture(v_h_wood, uv - vec2(0, 4.0 * tx.y)).r);
			float grain = clamp((hw - hm) / 0.0015, -1.0, 1.0) * fade;
			alb = v_c_wood.rgb * (0.82 + 0.3 * grain);
			orm = vec3(1.0, 0.7, 0.5);
			wood = true;
		}
	}
	// под землёй / у земли — темнее (почва, влага)
	float wpos_y = (MODEL_MATRIX * vec4(v_pl, 1.0)).y;
	float soil = 1.0 - smoothstep(ground_y - 0.02, ground_y + 0.12, wpos_y);
	alb *= mix(1.0, 0.55, soil);
	// полость в цвете (щели темнее, выступы светлее): в тени, где свет — только небо, рельеф коры иначе пропадает
	alb *= mix(1.0, 0.55 + 0.9 * orm.b, cavity_albedo);
	vec3 n_m = normalize(Tm * nt.x + Bm * nt.y + Nm * nt.z);
	mat3 mv = mat3(VIEW_MATRIX) * mat3(MODEL_MATRIX);
	NORMAL = normalize(mv * n_m);
	ALBEDO = alb;
	ALBEDO *= terra_cloud_albedo_view(VERTEX, NORMAL, INV_VIEW_MATRIX);   // CL3: тени облаков
	ROUGHNESS = mix(orm.g, 0.6, soil);
	AO = orm.r;
	AO_LIGHT_AFFECT = 0.5;
	v_uv = uv;
	v_tv = normalize(mv * Tm);
	v_bv = normalize(mv * Bm);
	v_nv = normalize(mv * Nm);
	// на древесине горизонт коры не годится (она ниже коры — «всегда в тени»): там только тень сцены
	v_sh_on = (horizon_shadow && !wood) ? 1.0 : 0.0;
	// FL1 / FL2: под пологом — рассеянный × видимость неба, солнце сквозь кроны дальше карт теней
	{
		vec3 cl = terra_canopy_light(VERTEX, NORMAL, INV_VIEW_MATRIX, MODEL_MATRIX[3].y, CAMERA_POSITION_WORLD, AO, AO_LIGHT_AFFECT, terra_leaf_fill.z);
		ALBEDO *= cl.x;
		AO = cl.y;
		AO_LIGHT_AFFECT = cl.z;
	}
	// 28.11 (замер чёрных стволов, veg_bench ADV bark_dbg): 1 — серая кора 0.5 без своего AO (чистый свет сцены),
	// 2 — AO шейдера как свечение, 3 — итоговое альбедо как свечение, 4 — какой шейдер рисует (vec3(0.0, 0.0, 1.0))
	if (terra_bark_dbg > 0.5) {
		vec3 dbg_a = ALBEDO;
		float dbg_ao = AO;
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		if (terra_bark_dbg < 1.5) {
			ALBEDO = vec3(0.5);
			AO = 1.0;
			AO_LIGHT_AFFECT = 0.0;
		} else {
			ALBEDO = vec3(0.0);
			AO = 1.0;
			EMISSION = terra_bark_dbg < 2.5 ? vec3(dbg_ao) : (terra_bark_dbg < 3.5 ? dbg_a : vec3(0.0, 0.0, 1.0));
		}
	}
}

void light() {
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0);
	vec3 lt = vec3(dot(LIGHT, v_tv), dot(LIGHT, v_bv), dot(LIGHT, v_nv));
	float hsh = v_sh_on > 0.5 ? pom_shadow(v_uv, lt, shadow_soft) : 1.0;
	float sh = ATTENUATION * hsh;
	vec3 H = normalize(VIEW + LIGHT);
	float ndh = clamp(dot(NORMAL, H), 0.0, 1.0);
	float ndv = clamp(dot(NORMAL, VIEW), 0.001, 1.0);
	float r = max(ROUGHNESS, 0.03);
	float a2 = r * r * r * r;
	float dd = ndh * ndh * (a2 - 1.0) + 1.0;
	float D = a2 / (PI * dd * dd);
	float kk = r * r * 0.5;
	float G = (ndl / (ndl * (1.0 - kk) + kk)) * (ndv / (ndv * (1.0 - kk) + kk));
	float F = 0.04 + 0.96 * pow(1.0 - clamp(dot(H, VIEW), 0.0, 1.0), 5.0);
	float spec = D * G * F / (4.0 * ndv * max(ndl, 0.001));
	DIFFUSE_LIGHT += ndl * sh * LIGHT_COLOR / PI;
	SPECULAR_LIGHT += spec * ndl * sh * LIGHT_COLOR / PI;
}
