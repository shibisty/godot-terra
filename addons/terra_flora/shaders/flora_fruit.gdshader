shader_type spatial;
// Плоды дерева — объёмные: яблоко, жёлудь, колючая коробочка, шишка. По окну времени года fruit (завязь, полный размер,
// спелость, опадание) растут, зреют и падают под крону; fruit.x < 0 — всегда (шишки). Из старой Terra
// (terra_plant_fruit.gdshader). ДОПУЩЕНИЕ: цвет — признаки породы, а не проект материала.

render_mode cull_disabled, depth_draw_opaque;

#include "res://addons/terra_flora/shaders/flora_lod.gdshaderinc"
#include "res://addons/terra_flora/shaders/flora_plant.gdshaderinc"

uniform vec4 fruit = vec4(0.38, 0.67, 0.72, 0.85);
uniform float spread = 0.03;
uniform int fruit_type = 1;             // 1 яблоко, 2 жёлудь, 3 коробочка, 4 шишка, 6 пух, 7 початок
uniform vec3 color_unripe : source_color = vec3(0.5, 0.65, 0.2);
uniform vec3 color_ripe : source_color = vec3(0.75, 0.15, 0.1);
uniform vec3 color_cup : source_color = vec3(0.45, 0.36, 0.22);
uniform float blush = 0.6;
uniform float fruit_drop_y = 0.1;       // насколько ниже плодоножки центр плода, м

varying float v_ripe;
varying float v_ground;
varying float v_h;


void vertex() {
	float far = distance(NODE_POSITION_WORLD, MAIN_CAM_INV_VIEW_MATRIX[3].xyz);
	float time = flora_time;
	vec4 hg = vec4(1.0);
	if (herb) {
		hg = herb_grow(NODE_POSITION_WORLD, far, lod_range.y);
		time = herb_time(time, NODE_POSITION_WORLD);
	}
	float h = plant_hash(CUSTOM1.xyz + vec3(7.3));
	v_h = h;
	float s = season - (h - 0.5) * 2.0 * spread;
	float size = 1.0;
	v_ripe = 1.0;
	v_ground = 0.0;
	if (fruit.x >= 0.0) {
		size = s < fruit.x ? 0.0 : mix(0.15, 1.0, smoothstep(fruit.x, fruit.y, s));
		v_ripe = smoothstep(fruit.y - 0.04, fruit.z, s);
		if (s > mix(fruit.z, fruit.w, h)) {
			v_ground = 1.0;
			size *= 1.0 - smoothstep(fruit.w + 0.03, fruit.w + 0.08, s);
		}
	}
	VERTEX = CUSTOM1.xyz + (VERTEX - CUSTOM1.xyz) * size;
	if (fruit_type >= 6 && v_ground > 0.5) {
		v_ground = 0.0;                    // пух разлетелся, колос осыпался — на землю не падают
		VERTEX = CUSTOM1.xyz;
	}
	if (v_ground > 0.5) {
		VERTEX = CUSTOM1.xyz + (VERTEX - CUSTOM1.xyz) * lod_size(lod_share(far, IN_SHADOW_PASS), h);
		VERTEX += vec3(sin(h * 40.0), 0.0, cos(h * 40.0)) * (0.3 + h * 0.8) - vec3(0.0, CUSTOM1.y - fruit_drop_y, 0.0);
	} else {
		VERTEX *= hg.xyz;
		vec3 root = CUSTOM1.xyz * hg.xyz;
		plant_swap(VERTEX, root, CUSTOM0.xyz * hg.xyz, COLOR.g, lod_share(far, IN_SHADOW_PASS), NODE_POSITION_WORLD);
		plant_deform_rigid(VERTEX, NORMAL, plant_wind_dir(MODEL_MATRIX), 0.2, COLOR, UV2, CUSTOM0, vec4(root, CUSTOM1.w), time, plant_lod >= 1 || (IN_SHADOW_PASS && !herb));
	}
}

void fragment() {
	vec3 c = mix(color_unripe, color_ripe, v_ripe);
	float rough = 0.55;
	if (fruit_type == 1) {
		// румянец с одного бока, крапинки
		float side = 0.5 + 0.5 * sin(UV.x * 6.2831 + v_h * 6.2831);
		c = mix(color_unripe, mix(color_cup, color_ripe, smoothstep(1.0 - blush, 1.0, side + 0.15 * sin(UV.y * 40.0))), v_ripe);
		c *= 0.92 + 0.08 * step(0.97, fract(sin(dot(floor(UV * vec2(40.0, 30.0)), vec2(12.9, 78.2))) * 43758.5));
		rough = 0.35;
	} else if (fruit_type == 2) {
		// плюска сверху
		c = UV.y < 0.36 ? color_cup * (0.8 + 0.2 * step(0.5, fract(UV.x * 24.0 + UV.y * 30.0))) : c;
		rough = UV.y < 0.36 ? 0.9 : 0.4;
	} else if (fruit_type == 3) {
		rough = 0.8;
	} else if (fruit_type == 4) {
		c *= 0.75 + 0.25 * step(0.5, fract(UV.y * 9.0 + UV.x * 1.7));
		rough = 0.9;
	} else if (fruit_type == 6) {
		c *= mix(0.8, 1.05, 1.0 - UV.y);
		rough = 0.9;
		BACKLIGHT = c * 0.7;
	} else if (fruit_type == 7) {
		// бархат: мелкая неровность, к концам светлее
		c *= 0.85 + 0.15 * fract(sin(dot(floor(UV * vec2(60.0, 90.0)), vec2(12.9, 78.2))) * 43758.5);
		c = mix(c, color_cup, smoothstep(0.85, 1.0, abs(UV.y * 2.0 - 1.0)) * 0.5);
		rough = 0.95;
	}
	ALBEDO = mix(c, c * vec3(0.55, 0.45, 0.35), v_ground * 0.6);
	ROUGHNESS = rough;
	SPECULAR = 0.4;
	if (fruit_type == 6 && !FRONT_FACING) {
		NORMAL = -NORMAL;
	}
}
