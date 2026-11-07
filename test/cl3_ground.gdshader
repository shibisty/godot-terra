shader_type spatial;
// CL3: земля пробных снимков теней облаков (test/cl_shot.gd, виды shadow_*) - тот же множитель, что у рельефа
#include "res://addons/terra/shaders/terra_cloud_shadow.gdshaderinc"
render_mode diffuse_burley;
varying vec3 v_w;
void vertex() {
	v_w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	vec2 g = floor(v_w.xz / 200.0);
	float chk = mod(g.x + g.y, 2.0);
	ALBEDO = mix(vec3(0.2, 0.24, 0.13), vec3(0.24, 0.27, 0.15), chk);
	ROUGHNESS = 1.0;
	ALBEDO *= terra_cloud_albedo(v_w, vec3(0.0, 1.0, 0.0));
}
