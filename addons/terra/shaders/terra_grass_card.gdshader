// 27.11: дёрн карточками (идея — как «детали» травы в играх на X-Ray / CryEngine: кустик — несколько скрещённых
// плоскостей, травинок на плоскости — десятки; код — свой). Травинки на карточке не из текстуры, а считаются здесь:
// карточка делится по ширине на столбцы, в столбце одна травинка (высота, изгиб, ширина, тон — по хешу столбца и
// карточки), сужается к кончику; мимо травинок — прозрачно (ALPHA_SCISSOR). Сетка — TerraGrassCards (UV.x — поперёк
// карточки 0..1, UV.y — высота 0..1, UV2.x — номер-зерно карточки). Числа — допущения, подгонять по снимкам.
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;
global uniform float terra_time;
// 27.11: куртины клевера — те же, что в ковре шейдера рельефа (terra_terrain.gdshader, hc_brd): xy — начало мира
// mod 8192 м (terra_origin_mod), z — порог шума, w — вкл
global uniform vec4 terra_carpet_org;
#include "res://addons/terra/shaders/terra_canopy.gdshaderinc"         // FL1: свет под пологом

uniform vec3 color_live : source_color = vec3(0.306, 0.518, 0.196);
uniform vec3 color_dry : source_color = vec3(0.75, 0.63, 0.31);
uniform float blades = 22.0;          // травинок поперёк карточки (стиль 1 — стеблей)
// 27.11: стиль 1 — зонтичные (борщевик, купырь): в столбце — стебель, внизу крупные лопастные листья, наверху плоский
// зонтик из мелких цветков на лучах. card_size — ширина и высота карточки, м (формы считаются в метрах).
uniform int style = 0;
uniform vec2 card_size = vec2(0.3, 0.25);
uniform vec3 color_flower : source_color = vec3(0.95, 0.95, 0.88);
// клевер в куртинах (стиль 0): лист — три дольки на черешке, у доли clover_bloom — головка цветка выше листьев
uniform vec3 color_clover : source_color = vec3(0.24, 0.5, 0.2);
uniform float clover_bloom = 0.2;
varying flat float v_clover;
uniform float blade_w = 0.30;         // полуширина травинки у основания, доля столбца
uniform float blade_lean = 2.2;       // изгиб кончика, столбцов
// 27.11: кончик загибается — у доли droop_share травинок верх перегибается и свисает на droop (доля высоты травинки)
// в сторону наклона, на droop_w столбцов (фото луга: травинки дугой, а не шилом вверх)
uniform float droop = 0.3;
uniform float droop_w = 1.2;
uniform float droop_share = 0.65;
uniform float dry_k = 0.3;            // доля травинок с сухим кончиком
uniform float wind_m = 0.035;         // качание кончика, м
uniform float up_normal = 0.75;       // нормаль — к вертикали (мягкий свет по кустику)
uniform float backlight_k = 0.8;      // просвет на солнце
varying vec3 v_world;
varying float v_seed;

float gc_hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

// как vnoise в terra_terrain.gdshader (тот же хеш) — куртины совпадают с ковром
float gc_vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(gc_hash(i), gc_hash(i + vec2(1.0, 0.0)), f.x), mix(gc_hash(i + vec2(0.0, 1.0)), gc_hash(i + vec2(1.0)), f.x), f.y);
}

void vertex() {
	vec3 base = MODEL_MATRIX[3].xyz;
	float h = UV.y;
	vec2 w = vec2(sin(terra_time * 1.3 + base.x * 0.35 + UV2.x), cos(terra_time * 1.1 + base.z * 0.31 + UV2.x * 1.7)) * wind_m * h * h;
	VERTEX.xz += w;
	NORMAL = normalize(mix(NORMAL, vec3(0.0, 1.0, 0.0), up_normal));
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_seed = UV2.x + fract(dot(floor(base.xz * 8.0), vec2(0.137, 0.731))) * 37.0;
	v_clover = 0.0;
	if (style == 0 && terra_carpet_org.w > 0.5) {
		vec2 cq = base.xz + terra_carpet_org.xy;
		float cn = gc_vnoise(cq / 7.0 + 23.0) * 0.7 + gc_vnoise(cq / 2.5 + 5.0) * 0.3;
		// у границы куртины кустики вперемешку (по хешу места)
		v_clover = smoothstep(terra_carpet_org.z, terra_carpet_org.z + 0.04, cn) * smoothstep(0.6, 0.85, terra_canopy_sky(base, 0.0)) > gc_hash(floor(cq * 3.0) + 9.0) ? 1.0 : 0.0;
	}
}

void fragment() {
	float x = UV.x * blades;
	float ci = floor(x);
	float a = 0.0;
	float bt = 0.0;
	float br = 0.0;
	float bd = 0.0;
	vec3 ucol = color_live;
	if (style == 1) {
		float cw = card_size.x / max(blades, 1.0);                 // ширина столбца, м
		vec2 pm = vec2(x * cw, UV.y * card_size.y);                 // точка карточки, м
		for (int k = -1; k <= 1; k++) {
			float c = ci + float(k);
			if (c < 0.0 || c >= blades) {
				continue;
			}
			float r1 = gc_hash(vec2(c, v_seed));
			float r2 = gc_hash(vec2(c + 17.3, v_seed));
			float r3 = gc_hash(vec2(c + 41.7, v_seed));
			bool blooms = r3 > 0.55;                                  // цветёт часть стеблей; остальные — куст листьев ниже
			float bh = card_size.y * mix(0.6, 1.0, r1) * (blooms ? 1.0 : 0.62);              // высота стебля
			float t = pm.y / bh;
			if (t > 1.06) {
				continue;
			}
			float lx = (c + 0.5 + (r3 - 0.5) * 0.5) * cw + (r2 - 0.5) * 0.12 * t * t * bh;   // ось стебля на этой высоте
			// листья: три крупных лопастных, по разные стороны стебля
			for (int j = 0; j < 4; j++) {
				float side = mod(float(j) + floor(r1 * 2.0), 2.0) < 0.5 ? -1.0 : 1.0;
				vec2 lc = vec2(lx + side * 0.24, bh * (0.2 + 0.17 * float(j)) + 0.04);
				vec2 dl = (pm - lc) / vec2(0.26, 0.11 * mix(0.8, 1.2, r3));
				float rr = dot(dl, dl);
				float lobes = 0.74 + 0.26 * sin(atan(dl.y, dl.x) * 7.0 + r2 * 6.0);
				if (rr < lobes) {
					a = 1.0;
					ucol = color_live * mix(0.55, 0.95, 1.0 - rr);
				}
			}
			// стебель
			if (t <= (blooms ? 0.9 : 0.8) && abs(pm.x - lx) < mix(0.014, 0.006, t)) {
				a = 1.0;
				ucol = color_live * 0.8;
			}
			// лучи зонтика: от верха стебля веером к шапке
			vec2 rel = pm - vec2(lx, bh * 0.86);
			if (blooms && rel.y > 0.0 && rel.y < bh * 0.08) {
				float sl = rel.x / max(rel.y, 1e-3) / 0.9;
				if (abs(sl) < 2.4 && abs(sl - round(sl)) * rel.y < 0.004) {
					a = 1.0;
					ucol = color_live * 0.9;
				}
			}
			// шапка зонтика: плоский овал из мелких цветков
			vec2 dq = (pm - vec2(lx, bh * 0.94)) / vec2(0.16 * mix(0.7, 1.2, r2), 0.035);
			if (blooms && dot(dq, dq) < 1.0) {
				float fl = gc_hash(floor(pm * 70.0) + vec2(v_seed));
				if (fl > 0.22) {
					a = 1.0;
					ucol = color_flower * mix(0.8, 1.0, fl);
				}
			}
		}
		bt = UV.y;
	} else if (v_clover > 0.5) {
		// клевер: в столбце — черешок и лист из трёх долек; у доли столбцов — головка цветка выше листьев
		float cell_h = card_size.y / max(card_size.x / max(blades, 1.0), 1e-4);   // высота карточки в столбцах
		for (int k = -2; k <= 2; k++) {
			float c = ci + float(k);
			if (c < 0.0 || c >= blades) {
				continue;
			}
			float r1 = gc_hash(vec2(c, v_seed));
			float r2 = gc_hash(vec2(c + 17.3, v_seed));
			float r3 = gc_hash(vec2(c + 41.7, v_seed));
			bool fl = fract(r1 * 13.7) > 1.0 - clover_bloom;
			float bh = fl ? mix(0.6, 0.85, r2) : mix(0.28, 0.55, r1);
			float cx = c + 0.5 + (r3 - 0.5) * 0.8;
			vec2 dl = vec2(x - cx, (UV.y - bh) * cell_h);
			float rr = dot(dl, dl);
			if (UV.y < bh && abs(dl.x) < 0.09) {          // черешок
				a = 1.0;
				ucol = color_clover * 0.7;
			}
			if (fl) {
				if (rr < 0.72) {                           // головка: шарик из мелких цветков
					a = 1.0;
					float sp = gc_hash(floor(vec2(x, UV.y * cell_h) * 3.0) + vec2(v_seed));
					ucol = mix(vec3(0.95, 0.95, 0.9), vec3(0.93, 0.72, 0.78), smoothstep(0.4, 0.9, r3)) * mix(0.75, 1.0, sp);
				}
			} else {
				float lob = 0.95 * (0.78 + 0.22 * cos(3.0 * atan(dl.y, dl.x) + r2 * 6.2832));
				if (rr < lob * lob) {
					a = 1.0;
					ucol = color_clover * mix(0.7, 1.15, r2) * mix(1.0, 0.8, smoothstep(0.0, 0.25, rr) * (1.0 - smoothstep(0.25, 0.6, rr)));
				}
			}
		}
		bt = UV.y;
	} else {
		for (int k = -4; k <= 4; k++) {
			float c = ci + float(k);
			if (c < 0.0 || c >= blades) {
				continue;
			}
			float r1 = gc_hash(vec2(c, v_seed));
			float r2 = gc_hash(vec2(c + 17.3, v_seed));
			float r3 = gc_hash(vec2(c + 41.7, v_seed));
			float bh = mix(0.4, 1.0, r1);                       // высота травинки, доля карточки
			float t = UV.y / bh;
			if (t >= 1.0) {
				continue;
			}
			float cx = c + 0.5 + (r3 - 0.5) * 0.6 + (r2 - 0.5) * 2.0 * blade_lean * t * t;   // ось травинки на этой высоте
			float hw = blade_w * mix(0.6, 1.25, r3) * (1.0 - 0.85 * t);
			float d = abs(x - cx);
			if (d < hw && t > bt - 0.0001) {
				a = 1.0;
				bt = t;
				br = r2;
				bd = r3;
			}
			// загнутый кончик: от вершины вниз и вбок
			float dd = bh * droop * step(1.0 - droop_share, fract(r1 * 7.31));
			if (dd > 0.0 && UV.y > bh - dd) {
				float du = (bh - UV.y) / dd;                    // 0 — вершина дуги, 1 — конец кончика
				float tipx = c + 0.5 + (r3 - 0.5) * 0.6 + (r2 - 0.5) * 2.0 * blade_lean;
				float xt = tipx + sign(r2 - 0.5) * droop_w * mix(0.5, 1.0, r1) * pow(du, 0.8);
				if (abs(x - xt) < blade_w * 0.18 * (1.0 - du) + 0.04) {
					a = 1.0;
					bt = max(bt, 1.0 - 0.25 * du);
					br = r2;
					bd = r3;
				}
			}
		}
	}
	ALPHA = a;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
	vec3 col = mix(color_live, color_dry, smoothstep(0.5, 1.0, bt) * step(1.0 - dry_k, bd) * 0.8);
	col *= mix(0.5, 1.25, bt) * mix(0.7, 1.3, br);
	if (style == 1) {
		col = ucol * mix(0.65, 1.1, UV.y);
	} else if (v_clover > 0.5) {
		col = ucol * mix(0.7, 1.05, UV.y);
	}
	ALBEDO = col;
	ROUGHNESS = 0.7;
	SPECULAR = 0.3;
	BACKLIGHT = col * backlight_k;
	AO = mix(0.65, 1.0, UV.y);                           // у земли темнее
	if (terra_canopy_rect.z > 0.0) {
		AO *= terra_canopy_sky(v_world, 0.1);
	}
	AO_LIGHT_AFFECT = 0.3;
}
