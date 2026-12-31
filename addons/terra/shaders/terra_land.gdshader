// T1: рельеф Terra на новой базе — сетка CDLOD из TerraRenderer (узлы — экземпляры MultiMesh: MODEL_MATRIX —
// размер и угол узла, INSTANCE_CUSTOM — уровень, начало и конец морфинга, число ячеек), высоты — массив текстур
// TerraGpuHeights (terra_height.gdshaderinc), кривизна планеты, нормаль пикселя по уровню размера пикселя.
// Вершины и нормали — как в старом terra_terrain.gdshader (ветка old). Материал — слои
// (terra_layers.gdshaderinc, общий с объёмом); без слоёв — временный: трава / сухая трава / скала по уклону / снег по
// высоте, узор привязан к миру.
shader_type spatial;
render_mode world_vertex_coords, cull_back;

#include "res://addons/terra/shaders/terra_layers.gdshaderinc"

uniform float planet_radius = 6371000.0;
uniform bool show_lod = false;
uniform float snowline = 2400.0;
uniform vec3 brush_pos = vec3(0.0, -1.0, 0.0); // курсор кисти: x, z (локальные м), y — радиус (≤ 0 — нет)
uniform vec4 brush_color : source_color = vec4(1.0, 0.85, 0.2, 1.0);
uniform float brush_inner = 0.5;               // внутреннее кольцо — доля радиуса (жёсткость; ≥ 1 — нет)
uniform int overlay_level = -1;                // поле признака (TS5) поверх; < 0 — нет
uniform int overlay_mode = 0;                  // 0 — шкала, 1 — по кругу (экспозиция), 2 — логарифм
uniform vec2 overlay_range = vec2(0.0, 1.0);
uniform float overlay_alpha = 0.75;

varying vec3 v_pos;
varying vec3 v_rel;      // от камеры: узор слоёв
varying float v_valid;
varying float v_level;

float terra_sinc(float x) {
	if (abs(x) < 0.02) {
		float x2 = x * x;
		return 1.0 - x2 / 6.0 + x2 * x2 / 120.0;
	}
	return sin(x) / x;
}

vec3 turbo(float t) {
	t = clamp(t, 0.0, 1.0);
	const vec4 kr = vec4(0.13572138, 4.61539260, -42.66032258, 132.13108234);
	const vec4 kg = vec4(0.09140261, 2.19418839, 4.84296658, -14.18503333);
	const vec4 kb = vec4(0.10667330, 12.64194608, -60.58204836, 110.36276771);
	const vec2 kr2 = vec2(-152.94239396, 59.28637943);
	const vec2 kg2 = vec2(4.27729857, 2.82956604);
	const vec2 kb2 = vec2(-89.90310912, 27.34824973);
	vec4 v4 = vec4(1.0, t, t * t, t * t * t);
	vec2 v2 = v4.zw * v4.z;
	return vec3(dot(v4, kr) + dot(v2, kr2), dot(v4, kg) + dot(v2, kg2), dot(v4, kb) + dot(v2, kb2));
}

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
	v_valid = h > -1.0e29 ? 1.0 : 0.0;
	if (v_valid < 0.5) {
		h = -10000.0;
	}
	float s = cell * (1.0 + m);
	float hx = terra_height(p + vec2(s, 0.0), lv);
	float hz = terra_height(p + vec2(0.0, s), lv);
	if (hx < -1.0e29) { hx = h; }
	if (hz < -1.0e29) { hz = h; }
	NORMAL = normalize(vec3(h - hx, s, h - hz));
	VERTEX = vec3(p.x, h, p.y);
	v_pos = VERTEX;
	v_rel = VERTEX - terra_cam.xyz;
	v_level = float(lv) + m;
	if (planet_radius > 0.0) {
		vec2 dv = p - terra_cam.xz;
		float sd = length(dv);
		if (sd > 1e-3) {
			vec2 dir = dv / sd;
			float th = min(sd / planet_radius, 3.14159);
			float st = sin(th);
			float ct = cos(th);
			float hl = h - terra_cam.y + terra_cam.w;
			// R·sin θ и 2R·sin²(θ/2) — через sinc (малые углы на GPU точны лишь абсолютно)
			float sc = terra_sinc(th);
			float sc2 = terra_sinc(th * 0.5);
			float horiz = (sd + hl * th) * sc;
			float vert = hl * ct - sd * th * 0.5 * sc2 * sc2;
			VERTEX = vec3(terra_cam.x + dir.x * horiz, terra_cam.y - terra_cam.w + vert, terra_cam.z + dir.y * horiz);
			float nd = dot(NORMAL.xz, dir);
			vec2 nperp = NORMAL.xz - dir * nd;
			float nd2 = nd * ct + NORMAL.y * st;
			NORMAL = normalize(vec3(nperp.x + dir.x * nd2, -nd * st + NORMAL.y * ct, nperp.y + dir.y * nd2));
		}
	}
}

void fragment() {
	if (v_valid < 0.5) {
		discard;
	}
	vec2 p = v_pos.xz;
	// V3: ячейка уровня 0, вся в дыре (там рисует кусок объёма) — на любом уровне узла (с проверкой только на уровне 0
	// треугольники на стыке уровней отбрасывались наполовину — «зубцы»)
	if (terra_in_hole(p)) {
		discard;
	}
	// уровень для нормали — по размеру пикселя (освещение не «дышит» при смене LOD сетки)
	float fp = max(length(fwidth(p)), terra_spacing0);
	int lvn = clamp(int(floor(log2(fp / terra_spacing0))), 0, terra_levels - 1);
	float s = terra_spacing0 * exp2(float(lvn));
	float hl = terra_height(p - vec2(s, 0.0), lvn);
	float hr = terra_height(p + vec2(s, 0.0), lvn);
	float hd = terra_height(p - vec2(0.0, s), lvn);
	float hu = terra_height(p + vec2(0.0, s), lvn);
	vec3 n;
	if (hl < -1.0e29 || hr < -1.0e29 || hd < -1.0e29 || hu < -1.0e29) {
		n = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	} else {
		n = normalize(vec3(hl - hr, 2.0 * s, hd - hu));
	}
	float slope = 1.0 - n.y;
	float hw = v_pos.y + origin_y;
	vec2 q = p + terra_origin_mod;
	float n1;
	float n2;
	vec3 col = terra_plain(q, slope, n1, n2);
	float sn = smoothstep(snowline - 60.0, snowline + 60.0, hw + (n1 - 0.5) * 200.0) * (1.0 - smoothstep(0.45, 0.6, slope));
	col = mix(col, vec3(0.92, 0.93, 0.95), sn);
	float rough = mix(0.9, 0.6, sn);
	float ao = 1.0;
	vec3 rx = dFdx(v_rel);
	vec3 ry = dFdy(v_rel);
	float spec = 0.5;
	float mh = 0.5;
	float poro = 0.5;
	vec3 ng = n;
	float px = max(length(rx), length(ry));
	TerraWx wx = terra_wx_at(v_pos.y, 1.0, ng, v_rel, px);
	TerraOwn own = terra_own_none();
	if (terra_layers_on) {
		terra_layers(p, lvn, v_rel, rx, ry, col, rough, ao, n, mh, poro, wx, own);
	}
	terra_states(wx, own, v_rel, px, ng, normalize(-v_rel), mh, poro, col, rough, ao, spec, n);
	ROUGHNESS = rough;
	SPECULAR = spec;
	AO = ao;
	if (show_lod) {
		vec3 lc = 0.5 + 0.5 * cos(6.2831 * (v_level * 0.13 + vec3(0.0, 0.33, 0.67)));
		col = mix(col, lc, 0.6);
	}
	if (overlay_level >= 0) {
		bool ok;
		float v = terra_overlay_level(p, overlay_level, ok);
		if (ok) {
			vec3 oc;
			if (overlay_mode == 1) {
				oc = v < 0.0 ? vec3(0.5) : 0.5 + 0.5 * cos(6.2831 * (v / 360.0 + vec3(0.0, 0.33, 0.67)));
			} else {
				float x = overlay_mode == 2 ? log(max(v, 1e-6)) / log(10.0) : v;
				oc = turbo((x - overlay_range.x) / max(overlay_range.y - overlay_range.x, 1e-9));
			}
			col = mix(col, oc, overlay_alpha);
		}
	}
	if (brush_pos.y > 0.0) {
		float d = length(p - brush_pos.xz);
		float w = max(fwidth(d), 1e-4);
		float ring = 1.0 - smoothstep(w, 2.0 * w, abs(d - brush_pos.y));
		float ri = brush_pos.y * clamp(brush_inner, 0.0, 1.0);
		float ring_i = brush_inner < 0.995 ? (1.0 - smoothstep(w, 2.0 * w, abs(d - ri))) * 0.8 : 0.0;
		float wgt = 1.0 - smoothstep(ri, brush_pos.y, d);
		float glow = wgt * wgt * 0.35;
		col = mix(col, brush_color.rgb, max(max(ring, ring_i), glow));
		col += brush_color.rgb * glow * 0.25;
	}
	ALBEDO = col;
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
}
