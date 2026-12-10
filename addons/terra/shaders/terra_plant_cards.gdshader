// IM2 (11.11): дерево средней дальности (вместо сетки LOD 1: 140–400 пикс. высоты) — карточки главных ветвей
// (TerraPlantCards): у куста ветви две карточки вдоль его длинной оси, снимки куста в атласе (imp_tex0 — альбедо sRGB,
// домножено на покрытие, и покрытие; imp_tex1 — нормаль в осях растения (октаэдр), затенение, доля листвы), слой на
// ключ времени года (как у импостера LOD 2). Карточка стоит в пространстве и качается ветром вокруг опоры своей ветви
// (CUSTOM0, COLOR.g — фаза); повёрнутая к взгляду ребром — гаснет (её закрывает поперечная). Свет — по нормали атласа.
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;
// 24.11: время ветра/ряби - глобальная униформа (TerraTime), не TIME: шейдер с TIME заставляет редактор перерисовывать
// вид каждый кадр, даже когда всё стоит (замер стенда: 60 кадр/с в простое). TIME * x - как раньше (сек., сброс 3600).
global uniform float terra_time;
#include "res://addons/terra/shaders/terra_cloud_shadow.gdshaderinc"   // CL3: тени облаков
#include "res://addons/terra/shaders/terra_canopy.gdshaderinc"         // FL1 / FL2: свет под пологом

#include "res://addons/terra/shaders/terra_plant.gdshaderinc"

uniform sampler2DArray imp_tex0 : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2DArray imp_tex1 : filter_linear_mipmap, repeat_disable;
uniform vec4 imp_sphere = vec4(0.0, 5.0, 0.0, 5.0);   // не используется (общий материал с импостером LOD 2)
uniform float imp_half = 5.1;
uniform vec4 imp_keys0 = vec4(0.55, 0.0, 0.0, 0.0);
uniform vec4 imp_keys1 = vec4(0.0);
uniform int imp_nkeys = 1;
uniform float imp_cut = 0.5;
uniform float imp_mip_max = 4.0;
// ребром: карточка видна полностью от |cos| = edge.y, гаснет к edge.x
uniform vec2 imp_edge = vec2(0.3, 0.6);
uniform float translucency = 0.45;
uniform float top_gloss = 0.55;

instance uniform float leaf_scale : instance_index(10) = 1.0;
instance uniform float shadow_keep : instance_index(12) = 1.0;
// 14.11: тень сеткой (группы «только тень») — с окнами: в проходе теней клетки мира 0.35 м выпадают (доля shadow_keep
// остаётся) — сквозь крону на землю проходят пятна солнца, как у листовых сеток (там выпадают карточки).
varying flat float v_sh_keep;

varying flat float v_lodk;   // 27.11: доля в полосе смены LOD
varying flat vec3 v_keys;   // слой a, слой b, вес b
varying vec3 v_world;
varying vec3 v_cn;          // нормаль карточки (вид)

float imp_key(int k) {
	return k < 4 ? imp_keys0[k] : imp_keys1[k - 4];
}

vec3 imp_oct_dec(vec2 u) {
	vec2 p = u * 2.0 - 1.0;
	vec3 n = vec3(p.x, 1.0 - abs(p.x) - abs(p.y), p.y);
	if (n.y < 0.0) {
		n.xz = (1.0 - abs(n.zx)) * vec2(n.x >= 0.0 ? 1.0 : -1.0, n.z >= 0.0 ? 1.0 : -1.0);
	}
	return normalize(n);
}

void vertex() {
	v_sh_keep = IN_SHADOW_PASS ? shadow_keep : 1.0;
	// ветер: ветвь — поворот вокруг своей опоры, ствол — наклон (как у сеток)
	VERTEX = plant_move_free(VERTEX, COLOR, vec2(0.0), CUSTOM0, terra_time * time_scale);
	// карточек у дерева десяток-другой: выпадая по одной, они щёлкали бы — доля гасится по пикселям (fragment)
	v_lodk = plant_lod_blend(MODEL_MATRIX, CAMERA_POSITION_WORLD, 1, CUSTOM0.xyz, 0.0, false, VERTEX);   // 27.11: плавная смена LOD
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_cn = normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float s = fract(season);
	int n = max(imp_nkeys, 1);
	int ka = n - 1;
	for (int k = 0; k < n; k++) {
		if (imp_key(k) <= s) {
			ka = k;
		}
	}
	int kb = (ka + 1) % n;
	float sa = imp_key(ka);
	float span = imp_key(kb) - sa;
	span = span <= 0.0 ? span + 1.0 : span;
	float ds = s - sa;
	ds = ds < -1e-4 ? ds + 1.0 : max(ds, 0.0);
	float wb = n > 1 && span > 1e-4 ? smoothstep(0.25, 0.75, clamp(ds / span, 0.0, 1.0)) : 0.0;
	v_keys = vec3(float(ka), float(kb), wb);
}

void fragment() {
	if (v_sh_keep < 1.0) {
		vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
		if (fract(sin(dot(floor(wp / 0.35), vec3(12.9898, 78.233, 37.719))) * 43758.5453) > v_sh_keep) {
			discard;
		}
	}
	vec2 sz = vec2(textureSize(imp_tex0, 0).xy);
	vec2 dx = dFdx(UV * sz);
	vec2 dy = dFdy(UV * sz);
	float lod = clamp(0.5 * log2(max(max(dot(dx, dx), dot(dy, dy)), 1e-8)), 0.0, imp_mip_max);
	vec4 a0 = textureLod(imp_tex0, vec3(UV, v_keys.x), lod);
	vec4 a1 = textureLod(imp_tex1, vec3(UV, v_keys.x), lod);
	if (v_keys.z > 1e-3) {
		vec4 b0 = textureLod(imp_tex0, vec3(UV, v_keys.y), lod);
		vec4 b1 = textureLod(imp_tex1, vec3(UV, v_keys.y), lod);
		a1 = mix(a1 * a0.a, b1 * b0.a, v_keys.z) / max(mix(a0.a, b0.a, v_keys.z), 1e-4);
		a0 = mix(a0, b0, v_keys.z);
	}
	// ребром к взгляду — гаснет (порог покрытия растёт); кора и веточки — случайный порог (как у импостера LOD 2)
	vec3 V = normalize(-VERTEX);
	float face = smoothstep(imp_edge.x, imp_edge.y, abs(dot(normalize(v_cn), V)));
	float thr = imp_cut;
	if (a1.w < 0.5) {
		vec2 fp = floor(FRAGCOORD.xy) + fract(MODEL_MATRIX[3].xz * 0.37) * 97.0;
		thr = mix(0.05, 0.5, fract(sin(dot(fp, vec2(12.9898, 78.233))) * 43758.5453));
	}
	if (a0.a * face < thr) {
		discard;
	}
	float lodk = fract(v_lodk);      // 1.0 → 0: вне полосы
	if (v_lodk != 1.0 && v_lodk != 3.0) {      // в полосе смены LOD — узор точек по пикселю (TAA сглаживает)
		vec2 lp = floor(FRAGCOORD.xy) + fract(MODEL_MATRIX[3].xz * 0.61) * 53.0;
		if (fract(sin(dot(lp, vec2(39.3468, 11.135))) * 43758.5453) > lodk) {
			discard;
		}
	}
	vec3 alb = a0.rgb / max(a0.a, 1e-4);
	vec3 no = imp_oct_dec(a1.xy);
	vec3 nw = normalize(mat3(MODEL_MATRIX) * no);
	vec3 nv = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);
	float ao = a1.z;
	float leaf = a1.w;
	float sn = 0.0;
	if (snow_amount > 0.001) {
		sn = snow_on(snow_amount * 1.15, nw, 0.5, v_world) * smoothstep(0.1, 0.5, ao);
		alb = mix(alb, snow_color.rgb, sn);
	}
	ALBEDO = alb;
	if (terra_lod_dbg > 0.5 && v_lodk != 1.0) {
		ALBEDO = plant_lod_dbg_color(v_lodk);
	}
	ALBEDO *= terra_cloud_albedo_view(VERTEX, nv, INV_VIEW_MATRIX) * terra_leaf_tone.rgb;   // CL3: тени облаков; 25.11: тон листвы
	NORMAL = nv;
	ROUGHNESS = mix(mix(0.9, mix(0.82, 0.6, top_gloss), leaf), 0.62, sn);
	SPECULAR = 0.3 * mix(0.6, 1.0, leaf) * terra_look_leaf_gloss();
	{
		// 14.11: мокрая крона вдали — темнее, с блеском
		float wl = plant_wet_amount((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz) * (1.0 - sn);
		vec3 wc = ALBEDO;
		float wr = ROUGHNESS;
		float ws = SPECULAR;
		plant_wet(wl, mix(0.55, 0.15, leaf), wc, wr, ws);
		ALBEDO = wc;
		ROUGHNESS = max(wr, 0.3);
		SPECULAR = ws;
	}
	AO = mix(0.35, 1.0, ao);
	AO_LIGHT_AFFECT = 0.6;
	BACKLIGHT = alb * vec3(1.15, 1.2, 0.6) * translucency * leaf * mix(0.4, 1.0, ao) * (1.0 - 0.7 * sn);
	{
		vec3 cl = terra_canopy_light(VERTEX, NORMAL, INV_VIEW_MATRIX, MODEL_MATRIX[3].y, CAMERA_POSITION_WORLD, AO, AO_LIGHT_AFFECT, 0.6);
		ALBEDO *= cl.x;
		AO = cl.y;
		AO_LIGHT_AFFECT = cl.z;
	}
}
