// Поверхность жидкости, проход 4 (на весь экран): преломление сцены за жидкостью, поглощение по толщине, отражение
// неба по Френелю, блик. Порт FLUID_FS веба, вид uSolid = 0 - режим «fluid».
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_always, fog_disabled;

#include "res://addons/blueprints/particles/shaders/bp_fluid_common.gdshaderinc"

uniform sampler2D scene_tex : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D thick_tex : filter_linear, repeat_disable;
uniform vec3 absorb;
uniform vec3 sky_top;
uniform vec3 sky_horizon;

void fragment() {
	FLUID_GEOMETRY
	float thick = texture(thick_tex, SCREEN_UV).r;
	// веб: uv с началом внизу; у Godot - вверху, поэтому y смещения - с обратным знаком
	vec2 ruv = clamp(SCREEN_UV + vec2(n.x, -n.y) * 0.04 * min(thick, 1.5), vec2(0.001), vec2(0.999));
	vec3 refr = texture(scene_tex, ruv).rgb;
	vec3 trans = exp(-absorb * thick * 1.5);
	vec3 Rw = mat3(INV_VIEW_MATRIX) * reflect(-V, n);
	vec3 sky = Rw.y > 0.0 ? mix(sky_horizon, sky_top, pow(Rw.y, 0.5)) : sky_horizon * 0.35;
	float F = 0.02 + 0.98 * pow(1.0 - max(dot(n, V), 0.0), 5.0);
	vec3 H = normalize(L + V);
	float spec = pow(max(dot(n, H), 0.0), 220.0) * 2.5;
	float diff = 0.35 + 0.65 * max(dot(n, L), 0.0);
	float cover = 1.0 - dot(trans, vec3(0.3333));
	vec3 body = refr * trans + fluid * diff * cover * 0.55;
	ALBEDO = mix(body, sky, F) + spec;
}
