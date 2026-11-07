// V0.5: POM по запечённому объёму (TerraVolume): поиск пересечения с картой высот, уточнение делением пополам,
// тень щелей по карте горизонтов (8 направлений; нависания учтены при бейке), раскрытие слоя по глубине
// (кора → луб → древесина: высота, которую трассирует POM, — та, что видна при этом «пилинге»).
// Координаты: uv в метрах / v_tile (период тайла); высота — м от дна блока; глубина рельефа — v_hmax − h.

uniform sampler2D v_height : filter_linear, repeat_enable;
uniform sampler2D v_h_inner : filter_linear, repeat_enable;
uniform sampler2D v_h_wood : filter_linear, repeat_enable;
uniform sampler2D v_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D v_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D v_orm : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D v_horizon0 : filter_linear, repeat_enable;
uniform sampler2D v_horizon1 : filter_linear, repeat_enable;
uniform sampler2D v_layer : filter_nearest, repeat_enable;
uniform vec2 v_tile = vec2(0.3, 0.6);      // м, период тайла
uniform float v_depth = 0.045;             // м, глубина блока
uniform float v_hmax = 0.04;               // м, верх (наибольшая высота)
uniform float v_hmin = 0.0;
uniform int v_steps_min = 12;
uniform int v_steps_max = 64;
uniform float v_pom_far = 6.0;             // м — дальше POM выключается (нормаль и AO остаются)
uniform vec4 v_c_wood : source_color = vec4(0.78, 0.66, 0.48, 1.0);
uniform vec4 v_c_inner : source_color = vec4(0.62, 0.32, 0.18, 1.0);

// пилинг: 0 — кора, 1 — луб, 2 — древесина (дробные — переход); маска на тексель задаётся вызывающим
float pom_h(vec2 uv, float peel) {
	float h = texture(v_height, uv).r;
	if (peel > 0.001) {
		float hi = texture(v_h_inner, uv).r;
		h = mix(h, min(h, hi), clamp(peel, 0.0, 1.0));
		if (peel > 1.0) {
			float hw = texture(v_h_wood, uv).r;
			h = mix(h, min(h, hw), clamp(peel - 1.0, 0.0, 1.0));
		}
	}
	return h;
}

// vt — направление к глазу в касательном пространстве (x — u, y — v, z — наружу), dist — м до глаза.
// Возвращает uv точки пересечения; depth_out — глубина под верхом (м).
vec2 pom_trace(vec2 uv, vec3 vt, float dist, float peel, out float depth_out) {
	depth_out = v_hmax - pom_h(uv, peel);
	float fade = 1.0 - smoothstep(v_pom_far * 0.7, v_pom_far, dist);
	if (fade <= 0.0 || vt.z <= 0.02) {
		return uv;
	}
	// скользящий взгляд: глубину уменьшить (иначе «ступени» поиска и размазывание)
	float range = (v_hmax - v_hmin) * fade * smoothstep(0.04, 0.3, vt.z);
	int n = int(mix(float(v_steps_max), float(v_steps_min), clamp(vt.z, 0.0, 1.0)));
	// сдвиг uv на метр глубины
	vec2 per_m = -(vt.xy / max(vt.z, 0.05)) / v_tile;
	float step_d = range / float(n);
	float d = 0.0;
	float prev_d = 0.0;
	float prev_s = 0.0;
	vec2 cur = uv;
	for (int i = 0; i <= n; i++) {
		cur = uv + per_m * d;
		float s = (v_hmax - pom_h(cur, peel)) * fade;   // глубина поверхности под верхом
		if (s <= d) {
			// пересечение между prev и d: деление пополам
			float lo = prev_d, hi = d;
			for (int k = 0; k < 5; k++) {
				float m = 0.5 * (lo + hi);
				float sm = (v_hmax - pom_h(uv + per_m * m, peel)) * fade;
				if (sm <= m) {
					hi = m;
				} else {
					lo = m;
				}
			}
			depth_out = hi;
			return uv + per_m * hi;
		}
		prev_d = d;
		prev_s = s;
		d += step_d;
	}
	depth_out = d;
	return cur;
}

// sin угла горизонта в направлении a (рад, касательное пространство, от +u против часовой)
float pom_horizon(vec2 uv, float a) {
	float k = mod(a / 0.785398163, 8.0);
	int i0 = int(floor(k));
	int i1 = (i0 + 1) % 8;
	float f = k - floor(k);
	vec4 h0 = texture(v_horizon0, uv);
	vec4 h1 = texture(v_horizon1, uv);
	float hz[8] = float[8](h0.r, h0.g, h0.b, h0.a, h1.r, h1.g, h1.b, h1.a);
	return mix(hz[i0], hz[i1], f);
}

// тень щелей: lt — направление на свет в касательном пространстве
float pom_shadow(vec2 uv, vec3 lt, float softness) {
	if (lt.z <= 0.0) {
		return 0.0;
	}
	float sn = lt.z / max(length(lt), 1e-5);
	float hz = pom_horizon(uv, atan(lt.y, lt.x));
	return smoothstep(hz - softness, hz + softness, sn);
}
