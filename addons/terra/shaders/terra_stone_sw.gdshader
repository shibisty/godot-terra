// Мелкие камни и комья поверх грунта для программного растеризатора движка (Mariner V5: MultiMesh.software_raster +
// render_mode visibility_resolve). В проходах разрешения vertex() не выполняется и своих varying нет, поэтому всё
// считается во fragment() по VERTEX / NORMAL: трипланар тайла породы в МИРОВЫХ осях (камни стоят на месте).
// Упрощённый вид terra_rock.gdshader: камень на экране — десятки пикселей, поры и сколы не различить.
shader_type spatial;
#ifdef TERRA_V5
render_mode cull_back, depth_draw_opaque, visibility_resolve;
#else
render_mode cull_back, depth_draw_opaque;
#endif

uniform sampler2D alb : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float tile_m = 1.0;
uniform vec3 tint : source_color = vec3(1.0);
uniform vec3 oxide_color : source_color = vec3(0.42, 0.25, 0.16);
uniform float oxide = 0.0;
uniform float rough_k = 1.0;

void fragment() {
	vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vec3 w = abs(wn);
	w = w * w * w * w;
	w /= max(w.x + w.y + w.z, 1e-4);
	vec3 q = wp / tile_m;
	vec3 a = texture(alb, q.xz).rgb * w.y + texture(alb, q.zy).rgb * w.x + texture(alb, q.xy).rgb * w.z;
	vec3 col = a * tint;
	col = mix(col, oxide_color * (0.7 + 0.9 * a.r), clamp(oxide, 0.0, 1.0) * 0.4);
	ALBEDO = col;
	ROUGHNESS = clamp(0.85 * rough_k, 0.2, 1.0);
	// низ камня темнее: он сидит в грунте, сверху открыт небу
	AO = mix(0.55, 1.0, smoothstep(-0.6, 0.5, wn.y));
	AO_LIGHT_AFFECT = 0.6;
	SPECULAR = 0.35;
}
