shader_type spatial;
// V3: материал куска объёма (TerraVoxelPiece) — тот же временный материал, что у рельефа (terra_land.gdshader:
// трава по шуму, порода по уклону), плюс порода снизу (свод нависания, стены пещеры). Слои BpMaterial — T5.
// Узор — по мировым xz (узел куска в мировых м от узла рельефа), как у рельефа.

render_mode cull_back;

uniform vec4 brush_pos = vec4(0.0, 0.0, 0.0, -1.0);   // курсор кисти: x, y, z (локальные м), w — радиус (≤ 0 — нет)
uniform vec4 brush_color : source_color = vec4(1.0, 0.85, 0.2, 1.0);
uniform float brush_inner = 0.5;
uniform vec2 terra_origin_mod = vec2(0.0);              // как у рельефа
uniform bool brush_3d = false;                         // курсор на объёме: кольцо по расстоянию в пространстве

// кусок рисует ядро клетки + полосу перекрытия: остальное (полоса решётки, замыкающие грани) — отбросить
instance uniform vec3 clip_lo = vec3(-1.0e9);
instance uniform vec3 clip_hi = vec3(1.0e9);

varying vec3 v_world;
varying vec3 v_local;

float hash2(vec2 p) {
	uvec2 q = uvec2(ivec2(p));
	uint h = q.x * 1597334677u ^ q.y * 3812015801u;
	h ^= h >> 16u;
	h *= 2246822519u;
	h ^= h >> 13u;
	h *= 3266489917u;
	h ^= h >> 16u;
	return float(h) * (1.0 / 4294967295.0);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash2(i), hash2(i + vec2(1.0, 0.0)), f.x), mix(hash2(i + vec2(0.0, 1.0)), hash2(i + vec2(1.0)), f.x), f.y);
}

float fbm(vec2 p) {
	float a = 0.5;
	float s = 0.0;
	for (int i = 0; i < 4; i++) {
		s += a * vnoise(p);
		p *= 2.03;
		a *= 0.5;
	}
	return s;
}

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_local = VERTEX;
}

void fragment() {
	if (any(lessThan(v_local, clip_lo)) || any(greaterThanEqual(v_local, clip_hi))) {
		discard;
	}
	vec3 n = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	// узор — точно как у рельефа (terra_land.gdshader): на ровном месте клетка с объёмом не отличается от соседних
	vec2 q = v_world.xz + terra_origin_mod;
	float n1 = fbm(q * 0.013);
	float n2 = fbm(q * 0.11);
	vec3 grass = mix(vec3(0.20, 0.30, 0.10), vec3(0.42, 0.38, 0.20), smoothstep(0.35, 0.7, n1));
	grass *= 0.85 + 0.3 * n2;
	vec3 rock = vec3(0.42, 0.40, 0.37) * (0.8 + 0.4 * n2);
	float slope = 1.0 - n.y;
	float rk = smoothstep(0.22, 0.32, slope + (n2 - 0.5) * 0.08);
	vec3 col = mix(grass, rock, rk);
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
	ROUGHNESS = 0.9;
}
