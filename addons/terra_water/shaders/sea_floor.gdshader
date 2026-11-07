shader_type spatial;
render_mode cull_disabled;
// Дно моря: высота - рельеф по шуму в мировых координатах (крупные валы и песчаные гряды), цвет - песок с
// галькой и илом в ложбинах; мелкая рябь песка - нормалями. Глубже дно темнее (меньше света доходит).
// Terra (WT9, перенос Mariner shaders/sea_floor.gdshader): дно до горизонта только там, где нет рельефа Terra
// (бесконечное море, за краем мира): карта рельефа у камеры (TerraOceanDepth, land_tex) и дальняя (far_tex, шаг
// крупнее) - где у карты есть рельеф (вес w > 0.5), дно не рисуется: там дно - рельеф Terra (без двойного дна);
// у края рельефа дно по месту поднимается к нему (как у острова T1). Рисунки - в мировых координатах (pat_off).

uniform sampler2D relief_tex : filter_linear_mipmap, repeat_enable;
uniform float depth = 50.0;
uniform float relief = 6.0;
uniform sampler2D land_tex : filter_linear, repeat_disable;   // карта рельефа у камеры: RGF h_i, w
uniform vec4 land_rect = vec4(0.0);                          // начало x, z, размер м, N точек (0 - нет)
uniform sampler2D far_tex : filter_linear, repeat_disable;    // дальняя карта рельефа (шаг крупнее)
uniform vec4 far_rect = vec4(0.0);
uniform bool relief_drawn = true;                            // рельеф карт рисует Terra: там дна нет
uniform vec2 pat_off = vec2(0.0);                            // WT9: мир по модулю 8192 м (плавающее начало)

#include "res://addons/terra_water/shaders/land/land_depth.gdshaderinc"

varying vec3 v_world;
varying float v_h;
varying float v_depth;
varying float v_relief;

float relief_at(vec2 p) {
	p += pat_off;
	float big = texture(relief_tex, p / 2200.0).r;
	float mid = texture(relief_tex, p / 420.0 + vec2(0.31, 0.77)).r;
	float dunes = 0.5 + 0.5 * sin(p.x * 0.035 + p.y * 0.011 + texture(relief_tex, p / 900.0).r * 6.0);
	return (big - 0.5) * 1.6 + (mid - 0.5) * 0.6 + (dunes - 0.5) * 0.25;
}

// (высота дна по картам, вес карт): ближняя карта важнее дальней
vec2 maps_height(vec2 p) {
	vec2 a = land_sample(land_tex, land_rect, p);
	vec2 b = land_sample(far_tex, far_rect, p);
	float hb = mix(-depth, max(b.x, -depth), b.y);
	float h = mix(hb, max(a.x, -depth), a.y);
	return vec2(h, max(a.y, b.y));
}

void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec2 ms = maps_height(w.xz);
	float hl = ms.x;
	float dl = -hl;
	float rel = relief * (1.0 - ms.y);
	float h = relief_at(w.xz) * rel;
	VERTEX.y += (depth - dl) + h;
	v_h = relief_at(w.xz) * (1.0 - ms.y);
	v_depth = dl - h;
	v_relief = ms.y;
	float e = 2.0;
	float hx = relief_at(w.xz + vec2(e, 0.0)) * rel - h;
	float hz = relief_at(w.xz + vec2(0.0, e)) * rel - h;
	if (land_rect.w > 1.5 || far_rect.w > 1.5) {
		float el = 20.0;
		hx += (maps_height(w.xz + vec2(el, 0.0)).x - hl) * e / el;
		hz += (maps_height(w.xz + vec2(0.0, el)).x - hl) * e / el;
	}
	NORMAL = normalize(vec3(-hx / e, 1.0, -hz / e));
	v_world = w;
}

void fragment() {
	vec2 p = v_world.xz;
	if (relief_drawn && v_relief > 0.5) {
		discard;
	}
	vec2 pq = p + pat_off;
	// песчаная рябь (сантиметры) - нормалями
	float r1 = sin(pq.x * 3.1 + sin(pq.y * 0.7) * 1.5);
	float r2 = sin(pq.y * 2.3 + pq.x * 0.9);
	vec3 nr = normalize(vec3(cos(pq.x * 3.1) * 0.08 + r2 * 0.04, 1.0, r1 * 0.03));
	NORMAL = normalize(mix(NORMAL, (VIEW_MATRIX * vec4(nr, 0.0)).xyz, 0.35));
	float n1 = texture(relief_tex, pq / 37.0).r;
	float n2 = texture(relief_tex, pq / 9.0 + vec2(0.5)).r;
	vec3 sand = vec3(0.62, 0.55, 0.42);
	vec3 silt = vec3(0.32, 0.33, 0.27);
	vec3 rock = vec3(0.28, 0.27, 0.26);
	vec3 col = mix(sand, silt, smoothstep(0.15, -0.35, v_h));
	col = mix(col, rock, smoothstep(0.62, 0.78, n1) * 0.7);
	col *= 0.85 + 0.3 * n2;
	ALBEDO = col * mix(1.0, 0.35, clamp(v_depth / 300.0, 0.0, 1.0));
	ROUGHNESS = 0.92;
	SPECULAR = 0.2;
}
