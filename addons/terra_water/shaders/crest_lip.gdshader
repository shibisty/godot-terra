shader_type spatial;
// W13, правка 30.10 (2): язык волны-убийцы - отдельная сетка (CrestLip), а не перехлёст сетки моря. Сетка: срезы
// вдоль гребня (VERTEX.x - поперёк от линии центра, м) x точки языка по дуге (VERTEX.y - номер точки). Точка -
// из записи (tools/ocean/bake_crest_curl.py, язык: кусок поверхности обрушения выше нижней огибающей, концы под
// водой) на время среза (как у воды: начало на линии центра + |поперёк| / скорость обрушения), место - гребень 0
// пакета сейчас. Смещение от профиля пакета - с долей w (сила пакета × фронт × есть ли язык × таяние): w -> 0 -
// язык ложится на профиль пакета и прячется в воде. Нормаль - слева от хода по дуге (наружу), обе стороны.
render_mode world_vertex_coords, cull_disabled, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

uniform vec4 rogue_a = vec4(0.0);       // как в rogue.gdshaderinc: (ход x, z, k, omega)
uniform vec4 rogue_b = vec4(0.0);       // (центр пакета x, z, амплитуда с ростом, фаза)
uniform vec4 rogue_c = vec4(1.0, 1.0, 0.0, 0.0);   // (sigma_l, sigma_c, q, вкл)
uniform vec4 rogue_d = vec4(0.0);       // (начало записи, с игры; время записи на секунду игры; скорость вдоль гребня; сила)
uniform vec4 rogue_e = vec4(1.0, 1.0, 1.0, 0.0);   // (lambda в игре, кадров, шаг кадра, номер гребня)
uniform sampler2D lip_tex : filter_linear, repeat_disable;
uniform float lip_k = 48.0;
uniform float ocean_time = 0.0;
uniform float sea_level = 0.0;
uniform vec3 water_col : source_color = vec3(0.02, 0.09, 0.11);
uniform vec3 foam_col : source_color = vec3(0.86, 0.9, 0.92);
uniform vec3 sss_col : source_color = vec3(0.05, 0.42, 0.38);
uniform vec3 fx_sun_col = vec3(1.0);   // Terra: свет - от TerraOcean.light_params (не глобальная униформа)
uniform vec3 fx_sun_dir = vec3(0.3, 0.6, -0.75);
uniform vec3 fx_amb_col = vec3(0.5, 0.55, 0.6);

uniform sampler2DArray wave_tex : filter_linear_mipmap, repeat_enable;   // наклоны каскадов моря (OceanFFT)
uniform vec4 wave_tile = vec4(23.0, 5.3, 0.0, 0.0);                       // плитки каскадов 2 и 3, м; есть ли они
uniform sampler2D foam_tex : hint_default_black, filter_linear_mipmap, repeat_enable;

varying vec2 v_uv;       // место на листе: вдоль гребня и по дуге, м
varying vec3 v_wn;       // нормаль листа, мир
varying float v_foam;
varying float v_w;

// профиль пакета в осях гребня: высота над средним уровнем в точке x (м от гребня по ходу) при амплитуде a
float g_height(float x, float a, float k, float q) {
	float xi = x;
	for (int i = 0; i < 3; i++) {
		xi = x + q * a * sin(k * xi);          // x = xi - q a sin(k xi) (Герстнер, гребень в 0)
	}
	return a * cos(k * xi) + 0.5 * k * a * a * cos(2.0 * k * xi);
}

// точка языка kk на время записи: (x м от гребня, y м над средним уровнем) с долей w; пена. Амплитуда пакета -
// в своём месте (огибающая вдоль хода от центра пакета: sl0 - гребень от центра, и поперёк)
vec3 lip_point(float kk, float f, float lam, float sl0, float sc, float w, out float foam, out float valid) {
	vec4 s = textureLod(lip_tex, vec2((kk + 0.5) / lip_k, (f + 0.5) / rogue_e.y), 0.0);
	float k = rogue_a.z;
	float x = s.x * lam;
	float sl = sl0 + x;
	float a = rogue_b.z * exp(-0.5 * (sl * sl / (rogue_c.x * rogue_c.x) + sc * sc / (rogue_c.y * rogue_c.y)));
	float y_rec = s.y * lam;
	float a0 = lam / 16.0;                     // запись - волна H = lambda / 8
	float y = g_height(x, a, k, rogue_c.z) + (y_rec - g_height(x, a0, k, rogue_c.z)) * w * s.w;
	foam = s.z;
	valid = s.w;
	return vec3(x, y, 0.0);
}

void vertex() {
	float sc = VERTEX.x;
	float kk = VERTEX.y;
	vec2 dir = rogue_a.xy;
	vec2 perp = vec2(-dir.y, dir.x);
	float tg = ocean_time - rogue_d.x - abs(sc) / max(rogue_d.z, 0.1);
	float tl = tg * rogue_d.y;
	float f = clamp(tl / rogue_e.z, 0.0, rogue_e.y - 1.0);
	float lam = rogue_e.x;
	float rec_end = rogue_e.y * rogue_e.z;
	float w = rogue_d.w * exp(-0.5 * sc * sc / (rogue_c.y * rogue_c.y * 0.36));
	w *= step(0.0, tg) * (1.0 - smoothstep(rec_end - 0.3, rec_end + 1.2, tl));
	float s_crest = (1.5707963 + 6.2831853 * rogue_e.w + rogue_a.w * ocean_time - rogue_b.w) / rogue_a.z;
	float sl0 = s_crest - dot(rogue_b.xy, dir);
	float foam;
	float valid;
	vec3 p = lip_point(kk, f, lam, sl0, sc, w, foam, valid);
	float f0;
	float v0;
	vec3 pm = lip_point(max(kk - 1.0, 0.0), f, lam, sl0, sc, w, f0, v0);
	vec3 pp = lip_point(min(kk + 1.0, lip_k - 1.0), f, lam, sl0, sc, w, f0, v0);
	vec2 t = pp.xy - pm.xy;
	vec2 ns = normalize(vec2(-t.y, t.x) + vec2(0.0, 1e-5));    // слева от хода по дуге - наружу
	vec2 xz = dir * (s_crest + p.x) + perp * (dot(rogue_b.xy, perp) + sc);
	VERTEX = vec3(xz.x, sea_level + p.y, xz.y);
	NORMAL = normalize(vec3(dir.x * ns.x, ns.y, dir.y * ns.x));
	// длина дуги от корня листа - ломаной из 8 отрезков: рисунок не сжимается там, где точки записи гуще
	float arc = 0.0;
	vec3 q0 = lip_point(0.0, f, lam, sl0, sc, w, f0, v0);
	for (int i = 1; i <= 8; i++) {
		vec3 q1 = lip_point(kk * float(i) / 8.0, f, lam, sl0, sc, w, f0, v0);
		arc += length(q1.xy - q0.xy);
		q0 = q1;
	}
	v_uv = vec2(sc, arc);
	v_wn = NORMAL;
	v_foam = foam * w * valid;
	v_w = w * valid;
}

void fragment() {
	float fo = smoothstep(0.15, 0.7, v_foam);
	// Рисунок воды: рябь моря на листе и полосы пены, вытянутые по дуге, - лист тянется вверх вместе с водой (кадр
	// ПК 31.12: лист был гладкий, как стекло). Не выдумка формы: форма - запись, это только мелкий рельеф.
	vec3 al = normalize(vec3(-rogue_a.y, 0.0, rogue_a.x));
	vec3 up = normalize(cross(al, v_wn) + vec3(1e-5));
	if (wave_tile.z > 0.5) {
		vec2 sl = texture(wave_tex, vec3(v_uv * vec2(1.0, 0.5) / wave_tile.x, 2.0)).rg * 1.4
				+ texture(wave_tex, vec3(v_uv * vec2(1.0, 0.6) / wave_tile.y, 3.0)).rg;
		vec3 wn = normalize(normalize(v_wn) - al * sl.x - up * sl.y * 0.6);
		NORMAL = normalize((VIEW_MATRIX * vec4(FRONT_FACING ? wn : -wn, 0.0)).xyz);
	}
	float streak = 0.55 * texture(foam_tex, v_uv * vec2(1.0 / 9.0, 1.0 / 34.0)).r + 0.45 * texture(foam_tex, v_uv * vec2(1.0 / 2.6, 1.0 / 11.0) + vec2(0.3)).r;
	float cov = 0.28 * v_w + 0.6 * v_foam;
	fo = max(fo * smoothstep(0.2, 0.6, streak + v_foam * 0.5), 0.85 * smoothstep(1.0 - cov, 1.18 - cov, streak + 0.1));
	ALBEDO = mix(water_col, foam_col, fo);
	ROUGHNESS = mix(0.06, 0.85, fo);
	SPECULAR = 0.5;
	// на просвет: тонкий язык против солнца светится бирюзой
	vec3 vdir = normalize((INV_VIEW_MATRIX * vec4(VERTEX, 0.0)).xyz);
	float back = pow(max(dot(vdir, normalize(fx_sun_dir)), 0.0), 3.0);
	// и рассеянным светом неба, как язык прибоя (surf_breaker): без него лист был серым, а изнутри трубы чёрным
	EMISSION = sss_col * (fx_sun_col * back * 0.8 + fx_amb_col * 0.35) * (1.0 - fo);
}
