// O2 (claude/terra_perf_plan.md): тень рельефа — отдельная лёгкая сетка CDLOD (TerraRenderer: узлы в пределах
// дальности теней солнца, сетка реже). Только вершины: высота, морфинг и кривизна — как в terra_terrain.gdshader
// (поверхность та же), без нормали, без материала и без фрагмента — проход теней не считает материал рельефа.
// Под дырами воксельных кусков (маска «верх изменён») вершины уходят вниз — тень там даёт сам кусок.
shader_type spatial;
render_mode world_vertex_coords, cull_disabled, unshaded;

#include "res://addons/terra/shaders/terra_height.gdshaderinc"

uniform vec4 terra_cam = vec4(0.0);
uniform float planet_radius = 6371000.0;
uniform int vox_count = 0;
uniform vec4 vox_rect[16];
uniform sampler2D vox_atlas : filter_linear, repeat_disable;

float terra_sinc(float x) {
	if (abs(x) < 0.02) {
		float x2 = x * x;
		return 1.0 - x2 / 6.0 + x2 * x2 / 120.0;
	}
	return sin(x) / x;
}

float vox_mask(vec2 p) {
	for (int i = 0; i < 16; i++) {
		if (i >= vox_count) {
			break;
		}
		vec2 uv = (p - vox_rect[i].xy) * vox_rect[i].zw;
		if (uv.x >= 0.0 && uv.y >= 0.0 && uv.x <= 1.0 && uv.y <= 1.0) {
			vec2 ts = vec2(textureSize(vox_atlas, 0));
			float w = ts.x / 16.0;
			float u = (float(i) * w + clamp(uv.x * w, 0.5, w - 0.5)) / ts.x;
			return textureLod(vox_atlas, vec2(u, uv.y), 0.0).r;
		}
	}
	return 0.0;
}

uniform vec4 detail_hole = vec4(0.0);     // зона плотной сетки (см. terra_terrain.gdshader): тень там даёт она сама
varying vec2 v_sp;

void vertex() {
	int lv = int(INSTANCE_CUSTOM.x + 0.5);
	float node_size = MODEL_MATRIX[0][0];
	vec2 node_o = MODEL_MATRIX[3].xz;
	float cells = max(INSTANCE_CUSTOM.w, 1.0);
	float cell = node_size / cells;
	vec2 g = floor((VERTEX.xz - node_o) / cell + 0.5);
	vec2 p = node_o + g * cell;
	float dxz = length(p - terra_cam.xz);
	float d = length(vec2(dxz, terra_cam.w));
	float m = clamp((d - INSTANCE_CUSTOM.y) / max(INSTANCE_CUSTOM.z - INSTANCE_CUSTOM.y, 1e-3), 0.0, 1.0);
	vec2 odd = mod(g, 2.0);
	p = node_o + (g - odd * m) * cell;
	float h = terra_height(p, lv);
	if (h < -1.0e29) {
		h = -10000.0;
	}
	if (vox_count > 0 && vox_mask(p) >= 0.5) {
		h -= 60.0;
	}
	vec3 v = vec3(p.x, h, p.y);
	if (planet_radius > 0.0) {
		vec2 dv = p - terra_cam.xz;
		float sd = length(dv);
		if (sd > 1e-3) {
			vec2 dir = dv / sd;
			float th = min(sd / planet_radius, 3.14159);
			float hl = h - terra_cam.y + terra_cam.w;
			float sc = terra_sinc(th);
			float sc2 = terra_sinc(th * 0.5);
			float horiz = (sd + hl * th) * sc;
			float vert = hl * cos(th) - sd * th * 0.5 * sc2 * sc2;
			v = vec3(terra_cam.x + dir.x * horiz, terra_cam.y - terra_cam.w + vert, terra_cam.z + dir.y * horiz);
		}
	}
	VERTEX = v;
	v_sp = p;
}

void fragment() {
	if (detail_hole.w > 0.5 && max(abs(v_sp.x - detail_hole.x), abs(v_sp.y - detail_hole.y)) < detail_hole.z) {
		discard;
	}
	ALBEDO = vec3(0.0);
}
