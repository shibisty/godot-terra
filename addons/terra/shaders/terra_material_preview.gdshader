// TS6c: 3D-просмотр материала лаборатории — плоскость участка (size_m), карты из запекания: альбедо, нормаль
// (nx, nz, AO, шероховатость), высота (float, м). Рельеф: POM (параллакс с уточнением делением пополам и
// самозатенением по полю высот) или настоящее смещение сетки. Глубина — как в рельефе: весь диапазон высот
// рецепта (h_lo..h_hi) = pom_depth м; рельеф нормалей × bump.
shader_type spatial;
render_mode cull_back, depth_draw_opaque;

// цвет — без source_color, перевод из sRGB вручную: одинаково во всех рендерерах (в Compatibility подсказка не всегда
// переводит, материал выходил белёсым)
uniform sampler2D alb_tex : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D nrm_tex : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D hgt_tex : filter_linear, repeat_disable;
uniform vec2 size_m = vec2(2.0);
uniform float h_lo = -0.02;
uniform float h_hi = 0.03;
uniform float pom_depth = 0.05;     // м на весь диапазон высот (как в рельефе)
uniform float exaggerate = 1.0;     // только просмотр
uniform float bump = 1.0;           // сила нормалей (как в рельефе)
uniform bool use_pom = true;
uniform int pom_steps = 64;
uniform bool pom_shadow = true;
uniform bool displace = false;
uniform vec3 light_obj = vec3(-0.5, 0.6, -0.5);   // на свет, оси плоскости
uniform int view_mode = 0;
// слой деталей поверх (листья, хвоя, камни): A — покрытие, ext.r — число объекта; видны объекты с числом < плотности
uniform bool det_on = false;
uniform sampler2D det_alb : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D det_nrm : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D det_ext : filter_nearest, repeat_disable;
uniform sampler2D det_hgt : filter_linear, repeat_disable;
uniform float det_density = 0.5;
uniform float det_gradient = 0.0;   // плотность растёт вдоль x (как у опушки): 0 — ровно
uniform float det_h_hi = 0.01;          // 0 освещено, 1 цвет, 2 высота, 3 нормаль, 4 AO, 5 шероховатость

varying vec3 v_obj;
varying vec3 v_cam;
varying float v_shadow;

float hn(vec2 uv) {
	return clamp((textureLod(hgt_tex, uv, 0.0).r - h_lo) / max(h_hi - h_lo, 1e-5), 0.0, 1.0);
}

void vertex() {
	float depth = pom_depth * exaggerate;
	if (displace) {
		VERTEX.y += (hn(UV) - 1.0) * depth;
	}
	v_obj = VERTEX;
	v_cam = (inverse(MODEL_MATRIX) * vec4((INV_VIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz, 1.0)).xyz;
}

void fragment() {
	vec2 uv = UV;
	float depth = pom_depth * exaggerate;
	float d_hit = 0.0;          // глубина точки попадания (доли depth)
	vec3 V = normalize(v_cam - v_obj);
	vec3 L = normalize(light_obj);
	if (use_pom && !displace && depth > 0.0) {
		// луч внутрь: на долю глубины t — сдвиг uv
		vec2 shift = -V.xz / max(V.y, 0.08) * depth / size_m;
		int n = int(mix(float(pom_steps), 10.0, clamp(V.y, 0.0, 1.0)));
		float stp = 1.0 / float(max(n, 1));
		float lo = 0.0;
		float hi = 1.0;
		bool hit = false;
		for (int i = 1; i <= n; i++) {
			float t = float(i) * stp;
			if (1.0 - hn(UV + shift * t) <= t) {
				lo = t - stp;
				hi = t;
				hit = true;
				break;
			}
		}
		if (!hit) {
			lo = 1.0;
			hi = 1.0;
		}
		for (int k = 0; k < 6; k++) {
			float m = (lo + hi) * 0.5;
			if (1.0 - hn(UV + shift * m) <= m) {
				hi = m;
			} else {
				lo = m;
			}
		}
		d_hit = (lo + hi) * 0.5;
		uv = UV + shift * d_hit;
		if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
			discard;
		}
	}
	// самозатенение: от точки к свету по полю высот
	v_shadow = 1.0;
	if (pom_shadow && depth > 0.0 && L.y > 0.02) {
		float h0 = displace ? hn(uv) : 1.0 - d_hit;
		vec2 lshift = L.xz / max(L.y, 0.05) * depth / size_m;
		float sh = 1.0;
		for (int i = 1; i <= 40; i++) {
			float t = (1.0 - h0) * float(i) / 40.0;
			if (t <= 0.0) {
				break;
			}
			float hh = hn(uv + lshift * t);
			float above = hh - (h0 + t);
			if (above > 0.0) {
				sh = min(sh, 1.0 - clamp(above * 40.0, 0.0, 1.0));
			}
		}
		v_shadow = sh;
	}
	vec4 a = texture(alb_tex, uv);
	a.rgb = mix(a.rgb / 12.92, pow((a.rgb + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), a.rgb));
	vec4 nr = texture(nrm_tex, uv);
	vec2 sl = (nr.xy * 2.0 - 1.0);
	float ny = sqrt(max(0.0, 1.0 - dot(sl, sl)));
	float k = bump * exaggerate * pom_depth / max(h_hi - h_lo, 1e-5);
	vec3 n = normalize(vec3(sl.x / max(ny, 0.05) * k, 1.0, sl.y / max(ny, 0.05) * k));
	ALBEDO = a.rgb;
	ROUGHNESS = clamp(nr.a, 0.03, 1.0);
	AO = nr.b;
	if (det_on) {
		vec4 da = texture(det_alb, uv);
		float rk = texture(det_ext, uv).r;
		float dd = clamp(det_density * mix(1.0, uv.x * 2.0, det_gradient), 0.0, 1.0);
		float vis = da.a * clamp((dd - rk) * 25.0, 0.0, 1.0) * step(0.01, rk);
		if (vis > 0.001) {
			vec3 dc = mix(da.rgb / 12.92, pow((da.rgb + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), da.rgb));
			vec4 dn = texture(det_nrm, uv);
			vec2 ds = dn.xy * 2.0 - 1.0;
			float dny = sqrt(max(0.0, 1.0 - dot(ds, ds)));
			vec3 nd2 = normalize(vec3(ds.x / max(dny, 0.05) * exaggerate, 1.0, ds.y / max(dny, 0.05) * exaggerate));
			n = normalize(mix(n, nd2, vis));
			ALBEDO = mix(ALBEDO, dc * mix(1.0, dn.b, 0.5), vis);
			ROUGHNESS = mix(ROUGHNESS, dn.a, vis);
		} else if (da.a > 0.0) {
			// тень от соседних деталей (покрытие вокруг, не видимых здесь) — нет; земля как есть
		}
	}
	NORMAL = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(n, 0.0)).xyz);
	AO_LIGHT_AFFECT = 0.4;
	if (view_mode == 1) {
		ALBEDO = a.rgb;
		v_shadow = 1.0;
	} else if (view_mode == 2) {
		ALBEDO = vec3(hn(uv));
	} else if (view_mode == 3) {
		ALBEDO = n * 0.5 + 0.5;
	} else if (view_mode == 4) {
		ALBEDO = vec3(nr.b);
	} else if (view_mode == 5) {
		ALBEDO = vec3(nr.a);
	}
	if (view_mode >= 2) {
		EMISSION = ALBEDO * 0.7;
		ALBEDO *= 0.3;
	}
}

void light() {
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0);
	float sh = v_shadow * ATTENUATION;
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
