// Кривизна планеты для своих материалов (объекты на рельефе — корабли, деревья, постройки): тот же изгиб вокруг
// камеры, что у рельефа (terra_terrain.gdshader), иначе вдали объекты «висят» над ушедшим за горизонт рельефом.
// Подключить: #include "res://addons/terra/shaders/terra_curvature.gdshaderinc" и в vertex() (render_mode
// world_vertex_coords): VERTEX = terra_curve(VERTEX, NORMAL); параметры — те же, что у рельефа:
// planet_radius (м, 0 — плоско), terra_curve_cam (локальная позиция камеры xyz, w — высота над землёй):
// TerraRenderer.curve_params() → set_shader_parameter.
uniform float planet_radius = 6371000.0;
uniform vec4 terra_curve_cam = vec4(0.0);

vec3 terra_curve(vec3 p, inout vec3 n) {
	if (planet_radius <= 0.0) {
		return p;
	}
	vec2 dv = p.xz - terra_curve_cam.xz;
	float sd = length(dv);
	if (sd < 1e-3) {
		return p;
	}
	vec2 dir = dv / sd;
	float th = min(sd / planet_radius, 3.14159);
	float st = sin(th);
	float ct = cos(th);
	float ground = terra_curve_cam.y - terra_curve_cam.w;
	float hl = p.y - ground;
	// через sinc: sin() малого угла на GPU точен лишь абсолютно — R·sin θ «плавал» бы на метры
	float sc = abs(th) < 0.02 ? 1.0 - th * th / 6.0 + th * th * th * th / 120.0 : sin(th) / th;
	float h2 = th * 0.5;
	float sc2 = abs(h2) < 0.02 ? 1.0 - h2 * h2 / 6.0 + h2 * h2 * h2 * h2 / 120.0 : sin(h2) / h2;
	float horiz = (sd + hl * th) * sc;
	float vert = hl * ct - sd * th * 0.5 * sc2 * sc2;
	float nd = dot(n.xz, dir);
	vec2 np = n.xz - dir * nd;
	float nd2 = nd * ct + n.y * st;
	n = normalize(vec3(np.x + dir.x * nd2, -nd * st + n.y * ct, np.y + dir.y * nd2));
	return vec3(terra_curve_cam.x + dir.x * horiz, ground + vert, terra_curve_cam.z + dir.y * horiz);
}
