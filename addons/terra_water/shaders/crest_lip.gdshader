shader_type spatial;
// W13, правка 30.10 (2): язык волны-убийцы - отдельная сетка (CrestLip), а не перехлёст сетки моря. Сетка: срезы
// вдоль гребня (VERTEX.x - поперёк от линии центра, м) x точки языка по дуге (VERTEX.y - номер точки). Точка -
// из записи (tools/ocean/bake_crest_curl.py, язык: кусок поверхности обрушения выше нижней огибающей, концы под
// водой) на время среза (как у воды: начало на линии центра + |поперёк| / скорость обрушения), место - гребень 0
// пакета сейчас. Смещение от профиля пакета - с долей w (сила пакета × фронт × есть ли язык × таяние): w -> 0 -
// язык ложится на профиль пакета и прячется в воде. Нормаль - слева от хода по дуге (наружу), обе стороны.
render_mode world_vertex_coords, cull_disabled, depth_draw_always, diffuse_burley, specular_schlick_ggx;

#include "res://addons/terra_water/shaders/fft_domain.gdshaderinc"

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
uniform vec3 sss_col : source_color = vec3(0.06, 0.25, 0.29);     // свет моря на просвет (WaterOptics.transmit)
const float SSS_K = 2.8;                // ДОПУЩЕНИЕ: яркость тонкого листа (подобрана под прежний цвет на Атлантике)
const float LIGHT_K = 0.4;              // ДОПУЩЕНИЕ: доля света толщи у тонкого листа (яркость - как у моря рядом)
uniform vec3 fx_sun_col = vec3(1.0);   // Terra: свет - от TerraOcean.light_params (не глобальная униформа)
uniform vec3 fx_sun_dir = vec3(0.3, 0.6, -0.75);
uniform vec3 fx_amb_col = vec3(0.5, 0.55, 0.6);

uniform sampler2DArray wave_tex : filter_linear_mipmap, repeat_enable;   // наклоны каскадов моря (OceanFFT)
uniform vec4 wave_tile = vec4(23.0, 5.3, 0.0, 0.0);                       // плитки каскадов 2 и 3, м; есть ли они
uniform sampler2D foam_tex : hint_default_black, filter_linear_mipmap, repeat_enable;

uniform sampler2D curl_tex : filter_linear, repeat_disable;               // вода под языком (rogue.gdshaderinc: rogue_curl_tex)
uniform sampler2DArray disp_tex : filter_linear_mipmap, repeat_enable;   // смещения каскадов моря: язык качается на той же воде
uniform vec3 disp_tile = vec3(631.0, 113.0, 23.0);
uniform bool disp_on = false;

varying float v_up;      // м: язык над водой под ним (0 - лежит на ней)
varying float v_valid;   // точка - язык (1) или спрятана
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

// вода под точкой x (м от гребня): профиль пакета и подъём записи - как у сетки моря
float sea_profile(float x, float a, float f, float lam, float w) {
	float k = rogue_a.z;
	float xi = x;
	for (int i = 0; i < 3; i++) {
		xi = x + rogue_c.z * a * sin(k * xi);
	}
	float v = clamp((f + 0.5) / rogue_e.y, 0.5 / rogue_e.y, 1.0 - 0.5 / rogue_e.y);
	return g_height(x, a, k, rogue_c.z) + textureLod(curl_tex, vec2(xi / lam + 0.5, v), 0.0).g * lam * w;
}

// высота ветровых волн моря в точке мира (каскады 0-2; сетка моря сдвинута по горизонтали - ищем, чья вода здесь)
float sea_waves(vec2 xz, float spacing) {
	vec2 q = xz;
	float y = 0.0;
	for (int it = 0; it < 3; it++) {
		vec3 d = vec3(0.0);
		for (int c = 0; c < 3; c++) {
			vec3 s = textureLod(disp_tex, vec3(fft_dom(q, c) / disp_tile[c], float(c)), max(log2(spacing * 256.0 / disp_tile[c]), 0.0)).xyz;
			s.xz = fft_back(s.xz, c);
			d += s;
		}
		q = xz - d.xz;
		y = d.y;
	}
	return y;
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
	float a_here = rogue_b.z * exp(-0.5 * ((sl0 + p.x) * (sl0 + p.x) / (rogue_c.x * rogue_c.x) + sc * sc / (rogue_c.y * rogue_c.y)));
	v_up = p.y - sea_profile(p.x, a_here, f, lam, w);
	v_valid = valid;
	// язык был гладким поверх взволнованной воды: она то закрывала его край, то открывала - рваный стык (кадр ПК 01.01)
	float wy = disp_on ? sea_waves(xz, max(lam / 96.0, 0.5)) : 0.0;
	VERTEX = vec3(xz.x, sea_level + p.y + wy, xz.y);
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
	// у воды язык сходит в неё, а не кончается резом
	ALPHA = smoothstep(0.0005, 0.008, v_up / rogue_e.x) * smoothstep(0.5, 0.95, v_valid);
	// вершина струи рвётся в пену и брызги: ровный обрез листа читался плитой (ДОПУЩЕНИЕ: порог по рисунку пены)
	float torn = 0.5 * texture(foam_tex, v_uv / 7.0).r + 0.5 * texture(foam_tex, v_uv / 2.3 + vec2(0.41, 0.17)).r;
	ALPHA *= mix(1.0, smoothstep(0.32, 0.55, torn), smoothstep(0.3, 0.8, v_foam));
	ALPHA *= 1.0 - smoothstep(0.62, 0.86, abs(v_uv.x) / rogue_c.y);      // концы сетки вдоль гребня (0.9 ширины фронта) - не столбиком
	if (ALPHA < 0.01) {
		discard;
	}
	// на просвет: тонкий язык против солнца светится бирюзой
	vec3 vdir = normalize((INV_VIEW_MATRIX * vec4(VERTEX, 0.0)).xyz);
	float back = pow(max(dot(vdir, normalize(fx_sun_dir)), 0.0), 3.0);
	// и рассеянным светом неба, как язык прибоя (surf_breaker): без него лист был серым, а изнутри трубы чёрным
	// свет толщи - как у моря (ocean_fft.gdshaderinc: небо 1.2 + солнце 0.9 по высоте): от одного неба лист был синее воды рядом
	vec3 light_in = fx_amb_col * 1.2 + fx_sun_col * clamp(normalize(fx_sun_dir).y, 0.0, 1.0) * 0.9;
	EMISSION = sss_col * SSS_K * (fx_sun_col * back * 0.8 + light_in * LIGHT_K) * (1.0 - fo);
}
