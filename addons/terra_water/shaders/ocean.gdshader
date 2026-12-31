// Океан: волны Герстнера (тот же банк, что в Ocean.gd - физика и картинка совпадают),
// сетка до горизонта - кольца по экрану (W8, ocean_grid.gdshaderinc), пена по сжатию поверхности (якобиан), пенные прожилки
// по ветру, подсветка гребней на просвет, пена у корпуса и кильватер, «сухой объём» надстройки.
// Из X-Ray (water.ps, net480/net666) перенесены: Френель воды F0 0.02, цвет толщи и рассеяние.
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

#define WAVE_COUNT 20   // = Ocean.TOTAL_WAVES
#define PHYS_WAVES 12   // = Ocean.WAVE_COUNT - их видит и физика

uniform vec4 waves[WAVE_COUNT];    // dir.x, dir.y, k, amp
uniform vec4 waves2[WAVE_COUNT];   // omega, phase, q, lambda
uniform float ocean_time;
uniform vec3 env_params = vec3(0.0, 0.0, 2500.0); // центр шторма xz, радиус
uniform float env_far = 0.55;
#include "res://addons/terra_water/shaders/ocean_grid.gdshaderinc"   // W8: кольца по экрану (общий меш с FFT-вариантами)
uniform float amp_sum = 4.0;

uniform vec3 deep_color : source_color = vec3(0.0, 0.03, 0.085);
uniform vec3 scatter_color : source_color = vec3(0.0, 0.2, 0.34);
uniform vec3 foam_color : source_color = vec3(0.82, 0.87, 0.9);
uniform vec3 under_tint = vec3(0.05, 0.3, 0.33);   // (не используется в Герстнере; общий набор параметров воды)
uniform float water_roughness = 0.07;
uniform sampler2D detail_normal_a : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D detail_normal_b : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D foam_noise : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec2 wind_dir = vec2(0.0, 1.0);
uniform float storm = 0.5;
uniform float detail_strength = 0.5;
uniform float foam_amount = 1.0;
uniform vec3 sun_dir = vec3(0.3, 0.5, -0.8); // на солнце
uniform vec3 sun_color = vec3(1.0);

// Terra: судно - только в Mariner (WATER_SHIP)
#ifdef WATER_SHIP
uniform mat4 ship_inv;             // мир -> корабль
uniform bool ship_enabled = false;
uniform float ship_skin = 0.0;     // камера в помещении судна: вырез моря шире обводов на столько метров
uniform vec3 dry_min = vec3(-5.2, 3.4, -15.8);
uniform vec3 dry_max = vec3(5.2, 12.4, -3.8);
// #include "res://shaders/hull.gdshaderinc"   (Mariner)
uniform float hull_mask_above = 1.5;   // над палубой вода внутри обвода не рисуется до этой высоты
uniform vec2 hull_half = vec2(6.5, 30.0);
// сухие объёмы помещений в корпусе (машинное отделение, румпельное): вода внутри не рисуется
uniform vec3 dry2_min = vec3(0.0);
uniform vec3 dry2_max = vec3(0.0);
uniform vec3 dry3_min = vec3(0.0);
uniform vec3 dry3_max = vec3(0.0);
uniform float ship_speed = 0.0;
#endif
uniform int debug_view = 0;      // 1 - высота волн серым

#include "res://addons/terra_water/shaders/rogue.gdshaderinc"

varying vec2 v_p;       // невозмущённая точка xz (мир)
varying vec3 v_world;
varying float v_height;

float envelope(vec2 p) {
	float d = length(p - env_params.xy);
	return mix(1.0, env_far, smoothstep(env_params.z * 0.5, env_params.z, d));
}

void vertex() {
	float spacing;
	float g_lod;
	vec3 g_bary;
	vec2 pq = grid_place(VERTEX, spacing, g_lod, g_bary);
	vec3 model_o = MODEL_MATRIX[3].xyz;
	VERTEX = vec3((grid_origin.x - model_o.x) + pq.x * grid_s_min, 0.0, (grid_origin.y - model_o.z) + pq.y * grid_s_min);
	vec3 world = model_o + VERTEX;
	vec2 p = world.xz;
	float env = envelope(p);
	vec3 disp = vec3(0.0);
	for (int i = 0; i < WAVE_COUNT; i++) {
		vec4 w = waves[i];
		vec4 w2 = waves2[i];
		// волна короче ~3 шагов сетки не смещает вершины (иначе «плывёт»), её дорисуют нормали
		float lod = smoothstep(2.5, 5.0, w2.w / spacing);
		float a = w.w * env * lod;
		float th = w.z * dot(w.xy, p) - w2.x * ocean_time + w2.y;
		float c = cos(th);
		disp.x += w2.z * a * w.x * c;
		disp.z += w2.z * a * w.y * c;
		disp.y += a * sin(th);
	}
	vec2 r_sl;
	float r_fold;
	disp += rogue_disp(p, ocean_time, r_sl, r_fold);
	VERTEX += disp;
	v_p = p;
	v_height = disp.y;
	v_world = world + disp;
}

float sd_box2(vec2 p, vec2 b) {
	vec2 d = abs(p) - b;
	return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0);
}

void fragment() {
	vec2 p = v_p;
	float env = envelope(p);
	float fp = max(length(fwidth(p)), 0.01);
	// Нормаль и якобиан по всем волнам (GPU Gems 1, гл. 1)
	float nx = 0.0, nz = 0.0, ny = 1.0;
	float jxx = 1.0, jzz = 1.0, jxz = 0.0;
	float dist = length(v_world - CAMERA_POSITION_WORLD);
	for (int i = 0; i < WAVE_COUNT; i++) {
		vec4 w = waves[i];
		vec4 w2 = waves2[i];
		float fade = smoothstep(2.0, 8.0, w2.w / fp);
		if (i >= PHYS_WAVES) {
			fade *= exp(-dist / 300.0);   // короткая рябь вдали не нужна и мерцает
		}
		float a = w.w * env * fade;
		float th = w.z * dot(w.xy, p) - w2.x * ocean_time + w2.y;
		float c = cos(th);
		float s = sin(th);
		float wa = w.z * a;
		nx -= w.x * wa * c;
		nz -= w.y * wa * c;
		ny -= w2.z * wa * s;
		if (i < PHYS_WAVES) {   // пена - по сжатию крупных волн (рябь даёт «сетку»)
			jxx -= w2.z * w.x * w.x * wa * s;
			jzz -= w2.z * w.y * w.y * wa * s;
			jxz -= w2.z * w.x * w.y * wa * s;
		}
	}
	vec2 r_sl;
	float r_fold;
	rogue_disp(p, ocean_time, r_sl, r_fold);
	nx -= r_sl.x;
	nz -= r_sl.y;
	float jac = jxx * jzz - jxz * jxz - max(r_fold, 0.0);
	vec3 N = normalize(vec3(nx, ny, nz));
	N = normalize(N + rogue_curl_normal_fix(r_sl, r_fold));     // W13: язык волны-убийцы

	// Мелкая рябь: две бегущие карты нормалей, гаснут вдали (иначе мерцание)
	vec2 wd = normalize(wind_dir);
	float t = ocean_time;
	vec2 uva = p / 23.0 + wd * t * 0.035;
	vec2 uvb = p / 7.3 + vec2(-wd.y, wd.x) * t * 0.02 + wd * t * 0.06;
	vec3 da = texture(detail_normal_a, uva).xyz * 2.0 - 1.0;
	vec3 db = texture(detail_normal_b, uvb).xyz * 2.0 - 1.0;
	float dfade = exp(-dist / 250.0) * detail_strength * (0.35 + 0.65 * storm);
	vec2 dn = (da.xy + db.xy * 0.6) * dfade;
	N = normalize(N + vec3(dn.x, 0.0, dn.y));

	// Пена: барашки на гребнях (сжатие поверхности), кружево вокруг них, прожилки вдоль ветра
	float crest = clamp(v_height / max(amp_sum * 0.45, 0.1) * 0.5 + 0.5, 0.0, 1.0);
	float fold = 1.0 - jac;
	float pat = texture(foam_noise, p / 9.0 + wd * t * 0.05).r;
	float pat2 = texture(foam_noise, p / 31.0 - wd * t * 0.02).r;
	float thr = mix(0.6, 0.18, storm);   // сильнее шторм - ниже порог, больше барашков
	float cap = smoothstep(thr, thr + 0.3, fold);
	float whitecap = cap * mix(1.0, smoothstep(0.15, 0.55, pat * 0.6 + pat2 * 0.6), 0.6);
	vec2 q = vec2(dot(p, wd), dot(p, vec2(-wd.y, wd.x)));
	float streak_n = texture(foam_noise, vec2(q.x / 140.0, q.y / 9.0) + vec2(t * 0.004, 0.0)).r;
	float streak_m = texture(foam_noise, vec2(q.x / 40.0, q.y / 2.2)).r;
	float streak_b = texture(foam_noise, p / 57.0 + vec2(0.3, 0.7)).r;
	float streak = smoothstep(0.55, 0.85, streak_n) * smoothstep(0.3, 0.75, streak_m) * smoothstep(0.3, 0.6, streak_b) * storm * storm;
	// кружево: остатки пены за гребнем, рвётся шумом
	float lace = smoothstep(0.55, 0.75, pat2 + pat * 0.4) * storm * 0.5 * smoothstep(thr - 0.25, thr, fold);
	float foam = clamp(whitecap * 1.3 + streak * 0.6 + lace, 0.0, 1.0);

	// обрушение гребня волны-убийцы: белая стена на сжатой стороне гребня
	vec2 r_sl0;
	float r_fold0;
	rogue_disp_k(p, ocean_time, 0.0, r_sl0, r_fold0);       // сжатие без наклона обрушения - для пены
	float r_break = max(smoothstep(0.3, 0.45, r_fold0) * 0.6, rogue_spill_foam(p, ocean_time)) * mix(0.75, 1.0, pat);
	foam = max(foam, r_break);
	foam = max(foam, rogue_curl_foam(p, ocean_time));     // W13

#ifdef WATER_SHIP
	// Корабль: сухой объём надстройки, пена у борта и кильватер
	if (ship_enabled) {
		vec3 lp = (ship_inv * vec4(v_world, 1.0)).xyz;
		if (all(greaterThan(lp, dry_min)) && all(lessThan(lp, dry_max))) {
			discard;
		}
		if (all(greaterThan(lp, dry2_min)) && all(lessThan(lp, dry2_max))) {
			discard;
		}
		if (all(greaterThan(lp, dry3_min)) && all(lessThan(lp, dry3_max))) {
			discard;
		}
		// судно вытесняет воду: внутри обвода корпуса поверхности моря нет
		if (hl_inside(lp + ship_skin * vec3(-sign(lp.x), 1.0, -sign(lp.z)), hull_mask_above)) {
			discard;
		}
		// расстояние до ватерлинии по обводам (не коробкой: у носа и кормы корпус сужается)
		float hd = max(abs(lp.x) - hl_half_beam(lp.z), abs(lp.z) - hull_half.y);
		float rim = (1.0 - smoothstep(0.0, 2.5 + 3.0 * storm, hd)) * step(-1.0, hd);
		float spd = clamp(ship_speed / 6.0, 0.0, 1.5);
		float behind = lp.z - hull_half.y;
		float wake = 0.0;
		if (behind > 0.0) {
			float half_w = 4.0 + behind * 0.12;
			wake = (1.0 - smoothstep(half_w * 0.6, half_w, abs(lp.x))) * exp(-behind / 120.0) * spd;
		}
		float hn = texture(foam_noise, p / 4.0 + t * 0.15).r;
		foam = max(foam, clamp((rim * (0.5 + spd * 0.6) + wake * 0.8) * smoothstep(0.25, 0.65, hn), 0.0, 1.0));
	}
#endif
	foam *= foam_amount;

	// Цвет толщи: впадины - тёмно-синие, гребни светлее (рассеяние на просвет, сильнее против солнца)
	vec3 V = normalize(CAMERA_POSITION_WORLD - v_world);
	vec3 L = normalize(sun_dir);
	float back = pow(clamp(dot(-V, L), 0.0, 1.0), 3.0);
	float thin = clamp(1.0 - N.y, 0.0, 1.0);
	float c2 = crest * crest;
	float sss = c2 * (0.35 + back * 2.0) * (0.5 + thin * 2.0);
	vec3 water = mix(deep_color, scatter_color * 0.55, c2 * 0.6);

	vec3 Nv = (VIEW_MATRIX * vec4(N, 0.0)).xyz;
	NORMAL = normalize(Nv);
	ALBEDO = mix(water, foam_color, foam);
	ROUGHNESS = mix(water_roughness, 0.85, foam);
	SPECULAR = sqrt(mix(0.02, 0.04, foam) / 0.16);   // F0 воды 0.02; у Godot F0 = 0.16 * SPECULAR²
	METALLIC = 0.0;
	EMISSION = scatter_color * (0.05 + c2 * 0.25 + sss * 0.6) * sun_color * (1.0 - foam);
	if (debug_view == 1) {
		ALBEDO = vec3(0.0);
		EMISSION = vec3(clamp(v_height * 0.1 + 0.5, 0.0, 1.0));
	}
}
