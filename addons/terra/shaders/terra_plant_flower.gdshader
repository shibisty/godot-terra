// FL: цветы растения — карточки (атлас 2×2: цветки, свечи, серёжки — генератор или свои картинки). Раскрываются
// и отцветают по окну времени года bloom (начало, полное, увядание, конец), у каждого цветка — свой сдвиг; при
// увядании буреют и опадают. Ветер, рост, слом — terra_plant.gdshaderinc.
shader_type spatial;
#ifdef TERRA_AA1
render_mode cull_disabled, depth_draw_opaque, alpha_fringe;
#else
render_mode cull_disabled, depth_draw_opaque;
#endif
// 24.11: время ветра/ряби - глобальная униформа (TerraTime), не TIME: шейдер с TIME заставляет редактор перерисовывать
// вид каждый кадр, даже когда всё стоит (замер стенда: 60 кадр/с в простое). TIME * x - как раньше (сек., сброс 3600).
global uniform float terra_time;
#include "res://addons/terra/shaders/terra_cloud_shadow.gdshaderinc"   // CL3: тени облаков
#include "res://addons/terra/shaders/terra_canopy.gdshaderinc"         // FL1 / FL2: свет под пологом

#include "res://addons/terra/shaders/terra_plant.gdshaderinc"
#include "res://addons/terra/shaders/terra_plant_imp_bake.gdshaderinc"   // IM1: запекание импостера

// 13.11: упавший кусок у земли (stand_tree_break.gd): плоскость земли и сжатие — plant_ground_press
instance uniform vec4 ground_plane : instance_index(14) = vec4(0.0);
instance uniform vec4 ground_press : instance_index(15) = vec4(0.0);

// 13.11: огонь (stand_tree_fire.gd — у своей копии материала): очаг и фронт (plant_burn_d), b — x: ширина горения, м;
// y: время, с
uniform vec4 burn_a = vec4(0.0);
uniform vec4 burn_b = vec4(2.5, 0.0, 0.0, 0.0);
varying float v_burn;

uniform sampler2D flower_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec4 bloom = vec4(0.3, 0.34, 0.37, 0.4);
uniform float spread = 0.02;            // разброс сроков между цветками
uniform vec3 tint : source_color = vec3(1.0);
uniform vec3 color_faded : source_color = vec3(0.55, 0.45, 0.3);
uniform float alpha_cut = 0.5;
uniform float translucency = 0.6;

varying float v_fade;
varying float v_ao;

void vertex() {
	v_burn = plant_burn_d(CUSTOM1.xyz, burn_a);
	float h = plant_hash(CUSTOM1.xyz + vec3(3.1));
	float j = (h - 0.5) * 2.0 * spread;
	float k = plant_window(bloom, j);
	// раскрытие — от основания; после увядания — опадает
	v_fade = smoothstep(bloom.z, bloom.w, season - j);
	v_ao = COLOR.a;
	VERTEX = CUSTOM1.xyz + (VERTEX - CUSTOM1.xyz) * mix(0.0, 1.0, sqrt(k));
	plant_deform_rigid_lod(VERTEX, NORMAL, vec3(0.0), 0.5, COLOR, UV2, CUSTOM0, CUSTOM1, terra_time * time_scale, plant_lod >= 1 || (IN_SHADOW_PASS && plant_lod >= 0));
	plant_lod_blend(MODEL_MATRIX, CAMERA_POSITION_WORLD, plant_lod, CUSTOM1.xyz, plant_hash(CUSTOM1.xyz + vec3(12.7)), false, VERTEX);   // 27.11: плавная смена LOD
	if (v_burn > 0.0) {      // 13.11: сгорает — к месту крепления
		VERTEX = CUSTOM1.xyz + (VERTEX - CUSTOM1.xyz) * (1.0 - smoothstep(0.0, 0.8, v_burn / max(burn_b.x, 0.1)));
	}
	VERTEX = plant_ground_press(VERTEX, CUSTOM1.xyz, MODEL_MATRIX, ground_plane, ground_press);   // 13.11
	VERTEX = plant_actor_push(VERTEX, MODEL_MATRIX);     // 12.11: актор примиает и раздвигает
}

void fragment() {
	vec3 imp_a = vec3(0.5);         // IM1: альбедо для запекания импостера
	float imp_leaf = 1.0;
	vec4 a = texture(flower_tex, UV);
#ifdef TERRA_AA1
	// 14.11: аналитический край (AA1) — пока маска не сжата; дальше прежний порог (селектор движка выкл.)
	vec2 aa_px = UV * vec2(textureSize(flower_tex, 0));
	float aa_lod = 0.5 * log2(max(max(dot(dFdx(aa_px), dFdx(aa_px)), dot(dFdy(aa_px), dFdy(aa_px))), 1e-8));
	ALPHA = mix(a.a, step(alpha_cut, a.a), smoothstep(0.5, 1.25, aa_lod));
	ALPHA_SCISSOR_THRESHOLD = alpha_cut;
	ALPHA_FRINGE_COORDINATE = aa_px;
	ALPHA_FRINGE_FAR = vec2(0.0);
#else
	if (a.a < alpha_cut) {
		discard;
	}
#endif
	vec3 c = a.rgb * tint;
	c = mix(c, color_faded * (0.6 + 0.4 * dot(a.rgb, vec3(0.33))), v_fade * 0.8);
	ALBEDO = c;
	imp_a = c;
	ALBEDO *= terra_cloud_albedo_view(VERTEX, NORMAL, INV_VIEW_MATRIX);   // CL3: тени облаков
	ROUGHNESS = 0.7;
	SPECULAR = 0.3;
	AO = mix(0.5, 1.0, v_ao);
	BACKLIGHT = c * translucency;
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	// FL1 / FL2: под пологом — рассеянный × видимость неба, солнце сквозь кроны дальше карт теней
	{
		vec3 cl = terra_canopy_light(VERTEX, NORMAL, INV_VIEW_MATRIX, MODEL_MATRIX[3].y, CAMERA_POSITION_WORLD, AO, AO_LIGHT_AFFECT, 0.6);
		ALBEDO *= cl.x;
		AO = cl.y;
		AO_LIGHT_AFFECT = cl.z;
	}
	if (v_burn > -0.5) {     // 13.11: огонь — чернеет
		ALBEDO = mix(ALBEDO, vec3(0.03, 0.02, 0.015), smoothstep(-0.5, 0.4, v_burn));
	}
	if (imp_bake > 0) {
		EMISSION = imp_bake_emit(imp_a, FRONT_FACING ? NORMAL : -NORMAL, INV_VIEW_MATRIX, MODEL_MATRIX, v_ao, 1.0, 1.0);
		ALBEDO = vec3(0.0);
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		AO = 1.0;
		BACKLIGHT = vec3(0.0);
	}
}
