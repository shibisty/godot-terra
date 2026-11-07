// FL: цветы растения — карточки (атлас 2×2: цветки, свечи, серёжки — генератор или свои картинки). Раскрываются
// и отцветают по окну времени года bloom (начало, полное, увядание, конец), у каждого цветка — свой сдвиг; при
// увядании буреют и опадают. Ветер, рост, слом — terra_plant.gdshaderinc.
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;
#include "res://addons/terra/shaders/terra_cloud_shadow.gdshaderinc"   // CL3: тени облаков
#include "res://addons/terra/shaders/terra_canopy.gdshaderinc"         // FL1 / FL2: свет под пологом

#include "res://addons/terra/shaders/terra_plant.gdshaderinc"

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
	float h = plant_hash(CUSTOM1.xyz + vec3(3.1));
	float j = (h - 0.5) * 2.0 * spread;
	float k = plant_window(bloom, j);
	// раскрытие — от основания; после увядания — опадает
	v_fade = smoothstep(bloom.z, bloom.w, season - j);
	v_ao = COLOR.a;
	VERTEX = CUSTOM1.xyz + (VERTEX - CUSTOM1.xyz) * mix(0.0, 1.0, sqrt(k));
	plant_deform_rigid_lod(VERTEX, NORMAL, vec3(0.0), 0.5, COLOR, UV2, CUSTOM0, CUSTOM1, TIME * time_scale, plant_lod >= 1 || (IN_SHADOW_PASS && plant_lod >= 0));
}

void fragment() {
	vec4 a = texture(flower_tex, UV);
	if (a.a < alpha_cut) {
		discard;
	}
	vec3 c = a.rgb * tint;
	c = mix(c, color_faded * (0.6 + 0.4 * dot(a.rgb, vec3(0.33))), v_fade * 0.8);
	ALBEDO = c;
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
}
