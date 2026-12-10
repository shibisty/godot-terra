// FL: плоды растения — объёмные (яблоко, жёлудь, колючая коробочка, шишка) или карточки (свои картинки). По окну
// времени года fruit (завязь, полный размер, спелость, опадание): растут из завязи, зелёный → спелый цвет, затем
// опадают на землю (под крону) и исчезают. fruit.x < 0 — всегда (шишки хвойных). Ветер, рост — terra_plant.gdshaderinc.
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

uniform vec4 fruit = vec4(0.38, 0.67, 0.72, 0.85);
uniform float spread = 0.03;
uniform int fruit_type = 1;             // 1 яблоко, 2 жёлудь, 3 коробочка, 4 шишка, 5 карточка, 6 пух (одуванчик), 7 початок (рогоз)
uniform vec3 color_unripe : source_color = vec3(0.5, 0.65, 0.2);
uniform vec3 color_ripe : source_color = vec3(0.75, 0.15, 0.1);
uniform vec3 color_cup : source_color = vec3(0.45, 0.36, 0.22);   // плюска жёлудя, бок яблока
uniform float blush = 0.6;              // яблоко: доля румянца
uniform float fruit_drop_y = 0.1;       // насколько ниже плодоножки центр плода (для лёжки на земле), м
uniform sampler2D fruit_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float alpha_cut = 0.5;

varying float v_ripe;
varying float v_ground;
varying float v_h;

void vertex() {
	v_burn = plant_burn_d(CUSTOM1.xyz, burn_a);
	float h = plant_hash(CUSTOM1.xyz + vec3(7.3));
	v_h = h;
	float j = (h - 0.5) * 2.0 * spread;
	float s = season - j;
	float size = 1.0;
	v_ripe = 1.0;
	v_ground = 0.0;
	if (fruit.x >= 0.0) {
		size = s < fruit.x ? 0.0 : mix(0.15, 1.0, smoothstep(fruit.x, fruit.y, s));
		v_ripe = smoothstep(fruit.y - 0.04, fruit.z, s);
		// опадание: у каждого плода свой срок между спелостью и концом окна; на земле — ещё немного, потом исчезает
		float drop_t = mix(fruit.z, fruit.w, h);
		if (fruit_type == 6) {
			// пух облетает: шар редеет и исчезает на месте (не падает)
			size *= 1.0 - smoothstep(drop_t, drop_t + 0.025, s);
		} else if (s > drop_t) {
			v_ground = 1.0;
			size *= 1.0 - smoothstep(fruit.w + 0.03, fruit.w + 0.08, s);
		}
	}
	VERTEX = CUSTOM1.xyz + (VERTEX - CUSTOM1.xyz) * size;
	if (v_ground > 0.5) {
		// на землю под точкой крепления, с откатом
		vec3 off = vec3(sin(h * 40.0), 0.0, cos(h * 40.0)) * (0.3 + h * 0.8);
		VERTEX += off - vec3(0.0, CUSTOM1.y - fruit_drop_y, 0.0);
	} else {
		plant_deform_rigid_lod(VERTEX, NORMAL, vec3(0.0), 0.2, COLOR, UV2, CUSTOM0, CUSTOM1, terra_time * time_scale, plant_lod >= 1 || (IN_SHADOW_PASS && plant_lod >= 0));
	}
	plant_lod_blend(MODEL_MATRIX, CAMERA_POSITION_WORLD, plant_lod, CUSTOM1.xyz, plant_hash(CUSTOM1.xyz + vec3(12.7)), false, VERTEX);   // 27.11: плавная смена LOD
	if (v_burn > 0.0) {      // 13.11: сгорает — к месту крепления
		VERTEX = CUSTOM1.xyz + (VERTEX - CUSTOM1.xyz) * (1.0 - smoothstep(0.0, 0.8, v_burn / max(burn_b.x, 0.1)));
	}
	VERTEX = plant_ground_press(VERTEX, CUSTOM1.xyz, MODEL_MATRIX, ground_plane, ground_press);   // 13.11
	VERTEX = plant_actor_push(VERTEX, MODEL_MATRIX);     // 12.11: актор примиает и раздвигает
}

void fragment() {
	vec3 imp_a = vec3(0.5);         // IM1: альбедо для запекания импостера
	float imp_leaf = 0.0;
	vec3 c = mix(color_unripe, color_ripe, v_ripe);
	float rough = 0.55;
	if (fruit_type == 5) {
		vec4 a = texture(fruit_tex, UV);
#ifdef TERRA_AA1
		// 14.11: аналитический край (AA1) — пока маска не сжата; дальше прежний порог (селектор движка выкл.)
		vec2 aa_px = UV * vec2(textureSize(fruit_tex, 0));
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
		c = a.rgb * mix(color_unripe, vec3(1.0), v_ripe);
	} else if (fruit_type == 1) {
		// яблоко: румянец с одного бока, крапинки
		float side = 0.5 + 0.5 * sin(UV.x * 6.2831 + v_h * 6.2831);
		vec3 ripe = mix(color_cup, color_ripe, smoothstep(1.0 - blush, 1.0, side + 0.15 * sin(UV.y * 40.0)));
		c = mix(color_unripe, ripe, v_ripe);
		c *= 0.92 + 0.08 * step(0.97, fract(sin(dot(floor(UV * vec2(40.0, 30.0)), vec2(12.9, 78.2))) * 43758.5));
		rough = 0.35;
	} else if (fruit_type == 2) {
		// жёлудь: плюска сверху
		c = UV.y < 0.36 ? color_cup * (0.8 + 0.2 * step(0.5, fract(UV.x * 24.0 + UV.y * 30.0))) : c;
		rough = UV.y < 0.36 ? 0.9 : 0.4;
	} else if (fruit_type == 3) {
		rough = 0.8;
	} else if (fruit_type == 7) {
		// бархатный початок: мелкая неровность, к концам светлее
		c *= 0.85 + 0.15 * fract(sin(dot(floor(UV * vec2(60.0, 90.0)), vec2(12.9, 78.2))) * 43758.5);
		c = mix(c, color_cup, smoothstep(0.85, 1.0, abs(UV.y * 2.0 - 1.0)) * 0.5);
		rough = 0.95;
	} else if (fruit_type == 6) {
		// хохолки: белые, у основания луча серее, на просвет светятся
		c = mix(color_unripe, color_ripe, v_ripe) * mix(0.8, 1.05, 1.0 - UV.y);
		rough = 0.9;
		BACKLIGHT = c * 0.7;
	} else if (fruit_type == 4) {
		c *= 0.75 + 0.25 * step(0.5, fract(UV.y * 9.0 + UV.x * 1.7));
		rough = 0.9;
	}
	c = mix(c, c * vec3(0.55, 0.45, 0.35), v_ground * 0.6);
	ALBEDO = c;
	imp_a = c;
	ALBEDO *= terra_cloud_albedo_view(VERTEX, NORMAL, INV_VIEW_MATRIX);   // CL3: тени облаков
	ROUGHNESS = rough;
	SPECULAR = 0.4;
	if ((fruit_type == 5 || fruit_type == 6) && !FRONT_FACING) {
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
		EMISSION = imp_bake_emit(imp_a, NORMAL, INV_VIEW_MATRIX, MODEL_MATRIX, 1.0, 0.0, 0.0);
		ALBEDO = vec3(0.0);
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		AO = 1.0;
	}
}
