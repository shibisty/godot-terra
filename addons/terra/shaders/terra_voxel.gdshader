shader_type spatial;
// V3, T5 (M3): материал куска объёма (TerraVoxelPiece) — тот же, что у рельефа: слои из terra_layers.gdshaderinc, без
// слоёв — временный (трава по шуму, порода по уклону и снизу: свод нависания, стены пещеры). Узор — по мировым
// координатам (узел куска в мировых м от узла рельефа), как у рельефа. Параметры слоёв пишет TerraRenderer.

render_mode cull_back;

#include "res://addons/terra/shaders/terra_layers.gdshaderinc"

uniform vec4 brush_pos = vec4(0.0, 0.0, 0.0, -1.0);   // курсор кисти: x, y, z (локальные м), w — радиус (≤ 0 — нет)
uniform vec4 brush_color : source_color = vec4(1.0, 0.85, 0.2, 1.0);
uniform float brush_inner = 0.5;
uniform bool brush_3d = false;                         // курсор на объёме: кольцо по расстоянию в пространстве

// кусок рисует ядро клетки + полосу перекрытия: остальное (полоса решётки, замыкающие грани) — отбросить
instance uniform vec3 clip_lo = vec3(-1.0e9);
instance uniform vec3 clip_hi = vec3(1.0e9);

varying vec3 v_world;
varying vec3 v_local;
varying vec3 v_rel;      // от камеры: узор слоёв

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_local = VERTEX;
	v_rel = v_world - terra_cam.xyz;
}

void fragment() {
	if (any(lessThan(v_local, clip_lo)) || any(greaterThanEqual(v_local, clip_hi))) {
		discard;
	}
	vec3 n = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	// узор — точно как у рельефа (terra_land.gdshader): на ровном месте клетка с объёмом не отличается от соседних
	vec2 q = v_world.xz + terra_origin_mod;
	float n1;
	float n2;
	vec3 col = terra_plain(q, 1.0 - n.y, n1, n2);
	float rough = 0.9;
	float ao = 1.0;
	float fp = max(length(fwidth(v_world.xz)), terra_spacing0);
	int lvn = clamp(int(floor(log2(fp / terra_spacing0))), 0, terra_levels - 1);
	vec3 rx = dFdx(v_rel);
	vec3 ry = dFdy(v_rel);
	float spec = 0.5;
	float mh = 0.5;
	float poro = 0.5;
	vec3 ng = n;
	// небо закрыто, если над точкой есть верх объёма (высоты рельефа — его верх). Проба — на шаг наружу от стены: у
	// наружной стены там уже открыто, у стены тоннеля — ещё порода сверху.
	float sky = 1.0;
	if (terra_wx_on) {
		float top = terra_height(v_world.xz + ng.xz * terra_spacing0, 0);
		sky = top < -1.0e29 ? 1.0 : 1.0 - smoothstep(0.5, 1.5, top - v_world.y);
	}
	float px = max(length(rx), length(ry));
	TerraWx wx = terra_wx_at(v_world.y, sky, ng, v_rel, px);
	TerraOwn own = terra_own_none();
	if (terra_layers_on) {
		terra_layers(v_world.xz, lvn, v_rel, rx, ry, col, rough, ao, n, mh, poro, wx, own);
	}
	terra_states(wx, own, v_rel, px, ng, normalize(-v_rel), mh, poro, col, rough, ao, spec, n);
	if (brush_pos.w > 0.0) {
		float d = brush_3d ? length(v_world - brush_pos.xyz) : length(v_world.xz - brush_pos.xz);
		float w = max(fwidth(d), 1e-4);
		float ring = 1.0 - smoothstep(w, 2.0 * w, abs(d - brush_pos.w));
		float ri = brush_pos.w * clamp(brush_inner, 0.0, 1.0);
		float ring_i = brush_inner < 0.995 ? (1.0 - smoothstep(w, 2.0 * w, abs(d - ri))) * 0.8 : 0.0;
		float wgt = 1.0 - smoothstep(ri, brush_pos.w, d);
		float glow = wgt * wgt * 0.35;
		col = mix(col, brush_color.rgb, max(max(ring, ring_i), glow));
		col += brush_color.rgb * glow * 0.25;
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = spec;
	AO = ao;
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
}
