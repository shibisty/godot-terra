// Хвоя вблизи: настоящие хвоинки геометрией — кисть (побег с хвоинками, как на карточке хвои, но в объёме) на
// MultiMesh, по экземпляру на кисть карточек LOD 0 (то же место, направление, размер). Экземпляр: преобразование —
// оси кисти (вбок, вдоль, нормаль карточки) × длина; INSTANCE_CUSTOM — опора главной ветви (xyz) и её длина;
// COLOR — время появления, фаза, здоровье, затенение в кроне. Ветер, рост, приминание — как у листвы
// (terra_plant.gdshaderinc) в осях растения: MultiMesh — потомок TerraPlant, оси растения — plant_m* / plant_i*.
// Видно только ближе near_cut (по пикселю, с размытой границей): дальше — карточки (у них та же граница наоборот).
// Цвет — как у листвы (те же параметры материала: живой / сухой / мёртвый, разброс, свет и тень кроны).
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, world_vertex_coords;
// 24.11: время ветра/ряби - глобальная униформа (TerraTime), не TIME: шейдер с TIME заставляет редактор перерисовывать
// вид каждый кадр, даже когда всё стоит (замер стенда: 60 кадр/с в простое). TIME * x - как раньше (сек., сброс 3600).
global uniform float terra_time;
#include "res://addons/terra/shaders/terra_cloud_shadow.gdshaderinc"   // CL3: тени облаков
#include "res://addons/terra/shaders/terra_canopy.gdshaderinc"         // FL1 / FL2: свет под пологом

#include "res://addons/terra/shaders/terra_plant.gdshaderinc"
#include "res://addons/terra/shaders/terra_plant_imp_bake.gdshaderinc"   // IM1: запекание импостера

uniform vec3 color_live : source_color = vec3(0.37, 0.5, 0.19);
uniform vec3 color_dry : source_color = vec3(0.77, 0.6, 0.18);
uniform vec3 color_dead : source_color = vec3(0.43, 0.36, 0.25);
uniform vec3 twig_color : source_color = vec3(0.32, 0.24, 0.15);
uniform float translucency = 0.45;
uniform float top_gloss = 0.55;
uniform float hue_var = 0.015;
uniform float sat_var = 0.15;
uniform float val_var = 0.15;
uniform float branch_var = 0.5;
uniform float sun_shade = 0.5;
uniform float near_fade = 0.6;     // м: ширина размытой границы
uniform float albedo_k = 1.0;      // яркость как у карточек (цвет × яркость атласа хвои)
// оси растения (строки аффинной матрицы) и обратные — экземпляр MultiMesh в мире
instance uniform vec4 plant_m0 : instance_index(8) = vec4(1.0, 0.0, 0.0, 0.0);
instance uniform vec4 plant_m1 : instance_index(9) = vec4(0.0, 1.0, 0.0, 0.0);
instance uniform vec4 plant_m2 : instance_index(10) = vec4(0.0, 0.0, 1.0, 0.0);
instance uniform vec4 plant_i0 : instance_index(12) = vec4(1.0, 0.0, 0.0, 0.0);
instance uniform vec4 plant_i1 : instance_index(13) = vec4(0.0, 1.0, 0.0, 0.0);
instance uniform vec4 plant_i2 : instance_index(14) = vec4(0.0, 0.0, 1.0, 0.0);
instance uniform float near_cut : instance_index(11) = 4.0;

varying float v_nhf;     // VOL: доля высоты растения (свет неба сверху)
varying float v_health;
varying float v_ao;
varying vec3 v_tone;
varying float v_twig;
varying float v_var;
varying vec3 v_world;

vec3 to_plant(vec3 w) {
	vec4 p = vec4(w, 1.0);
	return vec3(dot(plant_i0, p), dot(plant_i1, p), dot(plant_i2, p));
}

vec3 to_world(vec3 v) {
	vec4 p = vec4(v, 1.0);
	return vec3(dot(plant_m0, p), dot(plant_m1, p), dot(plant_m2, p));
}

vec3 dir_plant(vec3 w) {
	return vec3(dot(plant_i0.xyz, w), dot(plant_i1.xyz, w), dot(plant_i2.xyz, w));
}

vec3 dir_world(vec3 v) {
	return vec3(dot(plant_m0.xyz, v), dot(plant_m1.xyz, v), dot(plant_m2.xyz, v));
}

void vertex() {
	// VERTEX / NORMAL — уже в мире (экземпляр × узел); основание и ось кисти — из матрицы экземпляра
	vec3 vp = to_plant(VERTEX);
	vec3 np = normalize(dir_plant(NORMAL));
	vec3 base = to_plant(MODEL_MATRIX[3].xyz);
	vec3 tan = normalize(dir_plant(MODEL_MATRIX[0].xyz));
	vec4 col = vec4(max(COLOR.r, 0.02), COLOR.g, COLOR.b, COLOR.a);
	vec4 c0 = INSTANCE_CUSTOM;
	vec4 c1 = vec4(base, COLOR.r);
	v_health = COLOR.b;
	v_ao = COLOR.a;
	v_nhf = VERTEX.y / max(0.05, plant_height);     // VOL: доля высоты растения
	v_twig = UV.x;
	v_var = plant_hash(base);
	float hb = plant_hash(c0.xyz + vec3(7.1));
	float hb2 = plant_hash(floor(base * 1.7) + vec3(3.3));
	vec3 own = vec3(v_var, plant_hash(base + vec3(1.9)), plant_hash(base + vec3(5.3))) * 2.0 - 1.0;
	vec3 br = vec3(hb, hb2, plant_hash(c0.xyz + vec3(2.7))) * 2.0 - 1.0;
	v_tone = mix(own, br, branch_var) * vec3(hue_var, sat_var, val_var);
	plant_deform_rigid(vp, np, tan, 1.0, col, vec2(UV.y, 0.1), c0, c1, terra_time * time_scale);
	VERTEX = to_world(vp);
	NORMAL = normalize(dir_world(np));
	v_world = VERTEX;
}

vec3 rgb2hsv(vec3 c) {
	vec4 K = vec4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
	vec4 p = mix(vec4(c.bg, K.wz), vec4(c.gb, K.xy), step(c.b, c.g));
	vec4 q = mix(vec4(p.xyw, c.r), vec4(c.r, p.yzx), step(p.x, c.r));
	float d = q.x - min(q.w, q.y);
	return vec3(abs(q.z + (q.w - q.y) / (6.0 * d + 1e-10)), d / (q.x + 1e-10), q.x);
}

// с насыщенностью (c.y): было c.z * clamp(p − 1) — листва выходила чистого тона (ель (19, 58, 2) вместо #2b4226)
vec3 hsv2rgb(vec3 c) {
	vec3 p = abs(fract(c.xxx + vec3(1.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0);
	return c.z * mix(vec3(1.0), clamp(p - 1.0, 0.0, 1.0), c.y);
}

void fragment() {
	vec3 imp_a = vec3(0.5);         // IM1: альбедо для запекания импостера
	float imp_leaf = 1.0;
	// дальше near_cut — карточки: размытая граница (шум по экрану), у карточек — та же, наоборот
	float dist = length(v_world - CAMERA_POSITION_WORLD);
	float dz = fract(sin(dot(floor(FRAGCOORD.xy), vec2(12.9898, 78.233))) * 43758.5453);
	if (dist > near_cut + (dz - 0.5) * near_fade) {
		discard;
	}
	vec3 base = mix(color_dead, color_dry, smoothstep(0.0, 0.45, v_health));
	base = mix(base, color_live, smoothstep(0.45, 0.9, v_health));
	base *= 0.92 + 0.16 * v_var;
	vec3 hsv = rgb2hsv(base);
	hsv.x = fract(hsv.x + v_tone.x);
	hsv.y = clamp(hsv.y * (1.0 + v_tone.y), 0.0, 1.0);
	hsv.z *= 1.0 + v_tone.z;
	base = hsv2rgb(hsv);
	base *= mix(vec3(1.0), mix(vec3(0.84, 0.9, 0.93), vec3(1.14, 1.12, 0.9), smoothstep(0.3, 1.0, v_ao)), sun_shade);
	base *= albedo_k;
	vec3 c = mix(base, twig_color * 0.6 * mix(0.7, 1.0, v_health), step(0.5, v_twig));
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	// снег (погода): комьями на верхах лап, внутри кроны — меньше
	float sn = 0.0;
	if (snow_amount > 0.001) {
		// грань карточки (а не «изогнутая» нормаль кроны — та смотрит вбок): снег — на верхней стороне лап и листьев,
		// виден, когда смотрим на неё сверху
		vec3 ng = normalize(cross(dFdx(v_world), dFdy(v_world)));
		if (dot(ng, CAMERA_POSITION_WORLD - v_world) < 0.0) {
			ng = -ng;
		}
		sn = snow_on(snow_amount * 1.2, ng, 0.5, v_world) * smoothstep(0.1, 0.5, v_ao);
		c = mix(c, snow_color.rgb, sn);
	}
	ALBEDO = c;
	imp_a = c;
	imp_leaf = 1.0 - step(0.5, v_twig);
	ALBEDO *= terra_cloud_albedo_view(VERTEX, NORMAL, INV_VIEW_MATRIX) * terra_leaf_tone.rgb;   // CL3: тени облаков; 25.11: тон листвы
	// хвоинка тоньше пикселя уже в паре метров: блик — мельтешащая серая пыль; шероховатее карточек
	ROUGHNESS = mix(v_twig > 0.5 ? 0.85 : mix(0.8, 0.55, top_gloss), 0.62, sn);
	SPECULAR = 0.3 * terra_look_leaf_gloss();      // VOL: в пасмурно - матовее
	{
		// 14.11: мокрая хвоя — темнее и глаже (тонкая: блик не до зеркала)
		float wl = plant_wet_amount((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz) * (1.0 - sn);
		vec3 wc = ALBEDO;
		float wr = ROUGHNESS;
		float ws = SPECULAR;
		plant_wet(wl, 0.2, wc, wr, ws);
		ALBEDO = wc;
		ROUGHNESS = max(wr, 0.32);
		SPECULAR = ws;
	}
	// VOL: тень внутри кроны и свет неба сверху - на окружающий; на прямой - глубина в кроне (как было)
	vec2 la = terra_look_leaf_ao(v_ao, v_nhf, normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz));
	AO = la.x;
	AO_LIGHT_AFFECT = 0.6 * (1.0 - la.y) / max(1e-3, 1.0 - AO);
	BACKLIGHT = v_twig > 0.5 ? vec3(0.0) : c * vec3(1.15, 1.2, 0.6) * translucency * mix(0.4, 1.0, v_ao);
	// FL1 / FL2: под пологом — рассеянный × видимость неба, солнце сквозь кроны дальше карт теней
	{
		vec3 cl = terra_canopy_light(VERTEX, NORMAL, INV_VIEW_MATRIX, MODEL_MATRIX[3].y, CAMERA_POSITION_WORLD, AO, AO_LIGHT_AFFECT, 0.6);
		ALBEDO *= cl.x;
		AO = cl.y;
		AO_LIGHT_AFFECT = cl.z;
	}
	if (imp_bake > 0) {
		EMISSION = imp_bake_emit(imp_a, NORMAL, INV_VIEW_MATRIX, MODEL_MATRIX, v_ao, imp_leaf, v_health);
		ALBEDO = vec3(0.0);
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		AO = 1.0;
		BACKLIGHT = vec3(0.0);
	}
}
