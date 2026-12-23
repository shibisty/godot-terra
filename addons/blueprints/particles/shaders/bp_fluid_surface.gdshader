// Поверхность жидкости, проход 4 (на весь экран): нормали из размытой глубины, свет, глубина в буфер.
// Порт FLUID_FS веба, вид uSolid = 1 (непрозрачный материал: воск, глина) - режим «surface».
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_always, fog_disabled;

#include "res://addons/blueprints/particles/shaders/bp_fluid_common.gdshaderinc"

void fragment() {
	FLUID_GEOMETRY
	vec3 albedo = fluid;
	vec3 col = albedo * (0.05 + 0.12 * max(dot(n, L), 0.0));
	if (pl_range > 0.0) {
		vec3 lp = PL - P;
		float dl = length(lp);
		vec3 l = lp / max(dl, 1e-4);
		float att = 1.0 / (1.0 + (dl / pl_range) * (dl / pl_range) * 4.0);
		float wrap = max((dot(n, l) + 0.5) / 1.5, 0.0);
		float sp = pow(max(dot(n, normalize(l + V)), 0.0), 24.0) * 0.15;
		// просвечивание (воск, мыло): свет у пламени рассеивается независимо от нормали
		float sss = att * att * 0.28;
		col += pl_color * att * (albedo * wrap + sp) + pl_color * albedo * albedo * sss;
	} else {
		col = albedo * (0.25 + 0.75 * max(dot(n, L), 0.0));
	}
	ALBEDO = col;
}
