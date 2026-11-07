shader_type spatial;
// V0.5: предпросмотр объёмного материала (TerraVolume) на сетке с UV: uv_meters — сколько метров в UV 0..1
// (у ствола — окружность × длина). pom = false — только нормаль и AO (сравнение «было / стало»).
render_mode cull_back, depth_draw_opaque;

#include "res://addons/terra/shaders/terra_pom.gdshaderinc"

uniform vec2 uv_meters = vec2(1.0, 1.0);
uniform bool pom = true;
uniform bool horizon_shadow = true;
uniform float peel = 0.0;          // 0 — кора, 1 — местами луб, 2 — местами древесина
uniform float peel_scale = 0.25;   // м, пятна пилинга
uniform float shadow_soft = 0.06;

varying vec2 v_uv;
varying vec3 v_tv;      // касательная (+u) в пространстве вида
varying vec3 v_bv;      // +v
varying float v_sh_on;
varying vec3 v_nv;

float peel_mask(vec2 m) {
	float n = sin(m.x / peel_scale * 3.1) * sin(m.y / peel_scale * 1.3 + sin(m.x / peel_scale * 1.7) * 1.5);
	n += 0.5 * sin(m.x / peel_scale * 7.3 + 1.0) * sin(m.y / peel_scale * 3.1 + 2.0);
	return smoothstep(0.0, 0.08, n + 0.15);   // резкий край: виден уступ коры
}

void fragment() {
	vec2 m = UV * uv_meters;
	vec2 uv0 = m / v_tile;
	vec3 T = normalize(TANGENT);
	vec3 Bv = normalize(-BINORMAL);
	vec3 N0 = normalize(NORMAL);
	vec3 V = normalize(VIEW);
	vec3 vt = vec3(dot(V, T), dot(V, Bv), dot(V, N0));
	float dist = length(VERTEX);
	float pl = peel * peel_mask(m);
	float depth_m;
	vec2 uv = pom ? pom_trace(uv0, vt, dist, pl, depth_m) : uv0;
	if (!pom) {
		depth_m = v_hmax - pom_h(uv0, pl);
	}
	vec3 nt = texture(v_normal, uv).rgb * 2.0 - 1.0;
	vec3 alb = texture(v_albedo, uv).rgb;
	vec3 orm = texture(v_orm, uv).rgb;
	float ao = orm.r;
	float rough = orm.g;
	// раскрыт слой: луб / древесина — свой цвет и нормаль от их высоты
	float hs = texture(v_height, uv).r;
	float hv = pom_h(uv, pl);
	if (hv < hs - 0.0003) {
		float hw = texture(v_h_wood, uv).r;
		bool wood = pl > 1.0 && hv <= hw + 0.0002;
		vec2 tx = 1.0 / vec2(textureSize(v_h_wood, 0));
		float dx, dy;
		if (wood) {
			dx = (texture(v_h_wood, uv + vec2(tx.x, 0)).r - texture(v_h_wood, uv - vec2(tx.x, 0)).r) / (2.0 * tx.x * v_tile.x);
			dy = (texture(v_h_wood, uv + vec2(0, tx.y)).r - texture(v_h_wood, uv - vec2(0, tx.y)).r) / (2.0 * tx.y * v_tile.y);
			alb = v_c_wood.rgb * (0.85 + 0.3 * clamp((hw - texture(v_h_inner, uv).r + 0.004) / 0.002, 0.0, 1.0));
			rough = 0.75;
		} else {
			dx = (texture(v_h_inner, uv + vec2(tx.x, 0)).r - texture(v_h_inner, uv - vec2(tx.x, 0)).r) / (2.0 * tx.x * v_tile.x);
			dy = (texture(v_h_inner, uv + vec2(0, tx.y)).r - texture(v_h_inner, uv - vec2(0, tx.y)).r) / (2.0 * tx.y * v_tile.y);
			alb = v_c_inner.rgb;
			rough = 0.6;
		}
		nt = normalize(vec3(-dx, -dy, 1.0));
		ao = 1.0;
	}
	vec3 n = normalize(T * nt.x + Bv * nt.y + N0 * nt.z);
	NORMAL = n;
	ALBEDO = alb;
	ROUGHNESS = rough;
	AO = ao;
	AO_LIGHT_AFFECT = 0.5;
	v_uv = uv;
	v_tv = T;
	v_bv = Bv;
	v_nv = N0;
	v_sh_on = (horizon_shadow && hv >= hs - 0.0003) ? 1.0 : 0.0;
}

void light() {
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0);
	vec3 lt = vec3(dot(LIGHT, v_tv), dot(LIGHT, v_bv), dot(LIGHT, v_nv));
	float hsh = v_sh_on > 0.5 ? pom_shadow(v_uv, lt, shadow_soft) : 1.0;
	float sh = ATTENUATION * hsh;
	vec3 H = normalize(VIEW + LIGHT);
	float ndh = clamp(dot(NORMAL, H), 0.0, 1.0);
	float ndv = clamp(dot(NORMAL, VIEW), 0.001, 1.0);
	float r = max(ROUGHNESS, 0.03);
	float a2 = r * r * r * r;
	float dd = ndh * ndh * (a2 - 1.0) + 1.0;
	float D = a2 / (PI * dd * dd);
	float kk = r * r * 0.5;
	float G = (ndl / (ndl * (1.0 - kk) + kk)) * (ndv / (ndv * (1.0 - kk) + kk));
	float F = 0.04 + 0.96 * pow(1.0 - clamp(dot(H, VIEW), 0.0, 1.0), 5.0);
	float spec = D * G * F / (4.0 * ndv * max(ndl, 0.001));
	DIFFUSE_LIGHT += ndl * sh * LIGHT_COLOR / PI;
	SPECULAR_LIGHT += spec * ndl * sh * LIGHT_COLOR / PI;
}
