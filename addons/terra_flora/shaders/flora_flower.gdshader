shader_type spatial;
// Цветы дерева — карточки (атлас 2×2 генератора: цветки, свечи, серёжки). Раскрываются и отцветают по окну времени года
// bloom (начало, полное, увядание, конец), у каждого цветка — свой сдвиг. Из старой Terra (terra_plant_flower.gdshader).
// ДОПУЩЕНИЕ: цвет цветка — из атласа породы, а не из проекта материала (у лепестков, чашечки и тычинок они разные).

render_mode cull_disabled, depth_draw_opaque;

#include "res://addons/terra_flora/shaders/flora_lod.gdshaderinc"
#include "res://addons/terra_flora/shaders/flora_plant.gdshaderinc"

uniform sampler2D flower_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec4 bloom = vec4(0.3, 0.34, 0.37, 0.4);
uniform float spread = 0.02;
uniform vec3 color_faded : source_color = vec3(0.55, 0.45, 0.3);

varying float v_fade;
varying float v_ao;


void vertex() {
	float far = distance(NODE_POSITION_WORLD, MAIN_CAM_INV_VIEW_MATRIX[3].xyz);
	float time = flora_time;
	vec4 hg = vec4(1.0);
	if (herb) {
		hg = herb_grow(NODE_POSITION_WORLD, far, lod_range.y);
		time = herb_time(time, NODE_POSITION_WORLD);
	}
	float j = (plant_hash(CUSTOM1.xyz + vec3(3.1)) - 0.5) * 2.0 * spread;
	v_fade = smoothstep(bloom.z, bloom.w, season - j);
	v_ao = COLOR.a;
	VERTEX = CUSTOM1.xyz + (VERTEX - CUSTOM1.xyz) * sqrt(plant_window(bloom, j));
	VERTEX *= hg.xyz;
	vec3 root = CUSTOM1.xyz * hg.xyz;
	plant_swap(VERTEX, root, CUSTOM0.xyz * hg.xyz, COLOR.g, lod_share(far, IN_SHADOW_PASS), NODE_POSITION_WORLD);
	plant_deform_rigid(VERTEX, NORMAL, plant_wind_dir(MODEL_MATRIX), 0.5, COLOR, UV2, CUSTOM0, vec4(root, CUSTOM1.w), time, plant_lod >= 1 || (IN_SHADOW_PASS && !herb));
}

void fragment() {
	vec4 a = texture(flower_tex, UV);
	if (a.a < 0.5) {
		discard;
	}
	vec3 c = mix(a.rgb, color_faded * (0.6 + 0.4 * dot(a.rgb, vec3(0.33))), v_fade * 0.8);
	ALBEDO = c;
	ROUGHNESS = 0.7;
	SPECULAR = 0.3;
	AO = mix(0.5, 1.0, v_ao);
	BACKLIGHT = c * 0.6;
	if (herb) {
		vec3 up_v = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
		NORMAL = normalize(NORMAL * (dot(NORMAL, VIEW) < 0.0 ? -1.0 : 1.0) + up_v * 0.7);
	} else if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
}
