shader_type spatial;
// Кора дерева — потребитель проекта материала (flora_surface.gdshaderinc). Ствол и корни — тремя проекциями вдоль
// волокон, ветви — развёрткой трубки (целое число плиток на окружность — без шва); у развилки кора ветви плавно
// переходит в кору родителя. Перенесено из старой Terra (terra_plant_bark.gdshader).
// Состояния материала здесь ведут: старая — возраст и высота по стволу, молодая — толщина побега, мёртвая —
// жизненность и сухие ветви, гарь и мох — признаки дерева, погода — TerraWeather.
// UV: x — радиус побега, м, y — длина вдоль, м; CUSTOM2, CUSTOM3 — развёртка трубки и её ось.

render_mode cull_back, depth_draw_opaque;

#include "res://addons/terra_flora/shaders/flora_lod.gdshaderinc"
#include "res://addons/terra_flora/shaders/flora_surface.gdshaderinc"
#include "res://addons/terra_flora/shaders/flora_plant.gdshaderinc"

uniform float trunk_r = 0.3;          // радиус ствола у земли
uniform float tree_age = 0.7;
uniform float old_k = 1.0;            // насколько кора породы трескается к старости (бук — почти нет)
uniform float dead = 0.0;             // дерево мёртвое целиком
uniform float burnt = 0.0;            // нагар: сила и доля высоты
uniform float burnt_h = 0.6;
uniform float moss = 0.15;
uniform vec2 young_r = vec2(0.012, 0.05);              // тоньше — молодая кора, толще — старая
uniform vec3 tint_top : source_color = vec3(1.0);      // оттенок верха ствола (сосна — рыжий)
uniform float top_from = 0.5;
uniform float top_blend = 0.25;
uniform vec3 soil_color : source_color = vec3(0.3, 0.24, 0.17);
// цвета общих формул — для состояний, которых у материала нет; дерево под корой
uniform vec3 young_color : source_color = vec3(0.42, 0.33, 0.26);
uniform vec3 dead_color : source_color = vec3(0.6);
uniform vec3 moss_color : source_color = vec3(0.34, 0.43, 0.17);
uniform vec3 wood_color : source_color = vec3(0.55, 0.45, 0.33);
uniform vec3 fungus_color : source_color = vec3(0.47, 0.34, 0.21);
uniform vec3 fungus_edge : source_color = vec3(0.86, 0.8, 0.66);

varying float v_h;
varying vec4 v_tube;    // доля окружности, длина вдоль, м, доля стыка, окружность у основания, м
varying vec3 v_taxis;   // ось побега; длина 0 — развёртки нет
varying float v_dead;
varying float v_ao;
varying float v_soil;
varying vec3 v_rest;
varying vec3 v_rn;
varying vec3 v_along;
varying float v_r;
varying vec4 v_junc;
varying vec3 v_world;


void vertex() {
	float far = distance(NODE_POSITION_WORLD, MAIN_CAM_INV_VIEW_MATRIX[3].xyz);
	float time = flora_time;
	vec4 hg = vec4(1.0);
	if (herb) {
		hg = herb_grow(NODE_POSITION_WORLD, far, lod_range.y);
		time = herb_time(time, NODE_POSITION_WORLD);
	}
	v_h = VERTEX.y / max(0.5, plant_height);
	v_dead = COLOR.b;
	if (herb && !evergreen) {
		// стебель сохнет вместе с листьями; прошлогодний — сухой, пока не сменится
		float a0 = mix(autumn.x, autumn.y, plant_hash(CUSTOM1.xyz + vec3(NODE_POSITION_WORLD.xz, 0.0)));
		v_dead = max(v_dead, max(smoothstep(a0, a0 + 0.05, season), 1.0 - smoothstep(0.2, 0.7, hg.w)));
	}
	v_ao = COLOR.a;
	v_r = UV.x;
	// корни: CUSTOM0.x — землистость (у ветвей CUSTOM0.w > 0 — опора качания)
	v_soil = herb ? 0.0 : max(CUSTOM0.w == 0.0 ? clamp(CUSTOM0.x, 0.0, 1.0) : 0.0, 1.0 - smoothstep(-0.1, 0.12, VERTEX.y));
	v_rest = VERTEX;
	v_rn = NORMAL;
	bool root = CUSTOM0.w == 0.0 && COLOR.r > 0.01;
	v_junc = root ? vec4(0.0) : vec4(TANGENT, clamp(UV2.x, 0.0, 1.0));
	v_tube = CUSTOM2;
	v_taxis = CUSTOM3.w > 0.5 ? CUSTOM3.xyz : vec3(0.0);
	if (CUSTOM3.w > 0.5) {
		v_junc = vec4(TANGENT, clamp(CUSTOM2.z, 0.0, 1.0));
	}
	// волокна — по точке на оси побега: у ствола вверх, у ветви — от опоры, у корня — от ствола
	vec3 up = vec3(0.0, 1.0, 0.0);
	vec3 axp = VERTEX - NORMAL * v_r;
	if (CUSTOM0.w > 0.0) {
		vec3 rel = axp - CUSTOM0.xyz;
		float L = length(rel);
		v_along = normalize(mix(up, rel / max(L, 1e-4), smoothstep(0.0, 0.9, L)));
	} else if (COLOR.r > 0.01) {
		vec3 hz = vec3(axp.x, 0.0, axp.z);
		float L = length(hz);
		v_along = normalize(mix(up, hz / max(L, 1e-4), smoothstep(trunk_r * 0.8, trunk_r * 2.5, L)));
	} else {
		v_along = up;
	}
	float part = lod_part(lod_share(far, IN_SHADOW_PASS), plant_part(COLOR.g, CUSTOM0.w > 0.0, NODE_POSITION_WORLD));
	VERTEX *= hg.xyz;
	if (!IN_SHADOW_PASS) {
		// побег тоньше пикселя рвался бы в пунктир: он не тоньше пикселя на экране, зато у части главных ветвей такие
		// побеги не рисуются вовсе — столько, чтобы крона закрывала столько же неба, и ни один не висел отдельно
		float thin = far * (herb ? 0.4 : 0.55) / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y * 0.5);
		float twig = v_r < thin && v_dead < 1.5 && v_soil < 0.01 ? thin : v_r;
		if (!herb && CUSTOM0.w > 0.0) {
			float keep = 0.7 * prop_noise3(CUSTOM1.xyz * 1.5 + COLOR.g * 17.0);
			twig *= step(keep * thin, v_r);
		}
		VERTEX += NORMAL * (herb ? max(thin - v_r, 0.0) : twig - v_r);
	}
	plant_deform(VERTEX, NORMAL, plant_wind_dir(MODEL_MATRIX), COLOR, UV2, CUSTOM0, vec4(CUSTOM1.xyz * hg.xyz, CUSTOM1.w), time, plant_lod >= 1 || (IN_SHADOW_PASS && !herb));
	if (herb) {
		VERTEX = CUSTOM0.xyz * hg.xyz + (VERTEX - CUSTOM0.xyz * hg.xyz) * sqrt(part);       // стебель уходит в корень
	} else if (part < 0.5) {
		VERTEX = vec3(0.0);                // ствол или ветвь рисует соседний уровень
	}
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

// проекция: точка и направление волокон в плоскости → координаты в плитках (x — поперёк, y — вдоль)
vec2 bark_uv(vec2 p, vec2 dir) {
	return vec2(dot(p, vec2(dir.y, -dir.x)), dot(p, dir)) / prop_tile;
}

vec2 bark_dir(vec2 a) {
	float l = length(a);
	return l > 0.08 ? a / l : vec2(0.0, 1.0);
}

// три проекции по нормали n вдоль волокон al, всё — с долей k
void bark_tri(vec3 p, vec3 px, vec3 py, vec3 n, vec3 al, float k, vec4 la, vec4 lb, TerraWx x, inout PropSurf s, inout TerraOwn own) {
	vec3 als = al - n * dot(al, n);
	al = length(als) > 0.15 ? normalize(als) : al;
	vec3 w = pow(abs(n), vec3(4.0));
	w /= w.x + w.y + w.z;
	// плоскость, где волокна сжимаются почти в точку, дала бы полосы — её доля гасится
	vec3 w2 = w * mix(vec3(0.2), vec3(1.0), smoothstep(vec3(0.1), vec3(0.45), vec3(length(al.zy), length(al.xz), length(al.xy))));
	w = w2 / max(w2.x + w2.y + w2.z, 1e-4);
	// мелкие доли — к соседним: одна-две проекции вместо трёх
	w = max(w - 0.08, vec3(0.0));
	w *= k / max(w.x + w.y + w.z, 1e-4);
	if (w.x > 0.0) {
		vec2 d = bark_dir(al.zy);
		prop_plane(bark_uv(p.zy, d), bark_uv(px.zy, d), bark_uv(py.zy, d), vec3(0.0, -d.x, d.y), vec3(0.0, d.y, d.x), w.x, la, lb, x, s, own);
	}
	if (w.y > 0.0) {
		vec2 d = bark_dir(al.xz);
		prop_plane(bark_uv(p.xz, d), bark_uv(px.xz, d), bark_uv(py.xz, d), vec3(d.y, 0.0, -d.x), vec3(d.x, 0.0, d.y), w.y, la, lb, x, s, own);
	}
	if (w.z > 0.0) {
		vec2 d = bark_dir(al.xy);
		prop_plane(bark_uv(p.xy, d), bark_uv(px.xy, d), bark_uv(py.xy, d), vec3(d.y, -d.x, 0.0), vec3(d.x, d.y, 0.0), w.z, la, lb, x, s, own);
	}
}

void fragment() {
	vec3 gx = dFdx(v_rest);
	vec3 gy = dFdy(v_rest);
	// развёртка: целое число плиток на окружность
	float around = max(1.0, floor(v_tube.w / max(0.02, prop_tile.x) + 0.5));
	vec2 tuv = vec2(v_tube.x * around, v_tube.y / max(0.02, prop_tile.y));
	vec2 tx = dFdx(tuv);
	vec2 ty = dFdy(tuv);
	vec3 ng = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float px = max(length(gx), length(gy));
	if (v_dead > 1.5) {
		// трутовик: концентрические зоны, светлая кромка (UV.x — от корня полки к кромке)
		ALBEDO = mix(fungus_color * (0.8 + 0.2 * sin(v_r * 26.0)), fungus_edge, smoothstep(0.82, 1.0, v_r));
		ROUGHNESS = 0.85;
		AO = mix(0.5, 1.0, v_ao);
	} else {
		vec3 rn = normalize(v_rn);
		vec3 al = normalize(v_along);
		TerraWx x = prop_weather(v_world, ng, CAMERA_POSITION_WORLD, px);
		// дупло и полая вершина (затенение генератора < 0.45): погоды внутри нет
		float cav = smoothstep(0.03, 0.45, v_ao);
		x.s *= cav;
		float nz = prop_noise3(v_rest * 2.2) * 0.65 + prop_noise3(v_rest * 7.0) * 0.35;
		// состояния жизни
		float young = herb ? 0.0 : 1.0 - smoothstep(young_r.x, young_r.y * mix(1.6, 1.0, tree_age), v_r);
		float old = herb ? 0.0 : old_k * smoothstep(0.45, 1.0, tree_age) * (1.0 - smoothstep(0.02, 0.3, v_h + (nz - 0.5) * 0.12)) * (1.0 - young);
		float died = clamp(max(v_dead, dead), 0.0, 1.0);
		float char_k = burnt * (1.0 - smoothstep(burnt_h - 0.08, burnt_h + 0.06, v_h + (nz - 0.5) * 0.25));
		// мох: сверху, у комля и на корнях, с теневой стороны (север мира — −Z)
		float north = smoothstep(-0.2, 0.7, dot(ng, normalize(vec3(-0.3, 0.0, -1.0))));
		float base = 1.0 - smoothstep(0.0, 0.08 + 0.25 * min(moss, 1.5), v_h);
		float region = max(smoothstep(0.15, 0.75, ng.y) * (0.35 + 0.65 * max(v_soil, 1.0 - smoothstep(0.0, 0.25, v_h))),
			max(base, v_soil) * (0.55 + 0.45 * north));
		region = max(region, north * 0.45 * smoothstep(0.6, 1.6, moss));
		float mossy = moss > 0.001 ? smoothstep(0.25, 0.85, region * (0.4 + nz) * min(1.8, 0.45 + 1.4 * moss)) * cav : 0.0;
		vec4 la = vec4(old, young, died, 0.0);
		vec4 lb = vec4(0.0, 0.0, mossy, char_k);

		vec3 col = young_color;
		float rough = 0.85;
		float ao = 1.0;
		float mh = 0.5;
		float spec = 0.4;
		float poro = prop_on ? prop_poro : 0.6;
		vec3 nd = vec3(0.0);
		TerraOwn own = prop_own_none();
		if (prop_on) {
			PropSurf s = prop_none();
			// стык: у основания ветви — кора родителя (тот же рисунок, что на нём в этой точке), дальше — своя
			float jk = 0.0;
			vec3 ja = al;
			vec3 np = rn;
			if (length(v_junc.xyz) > 0.5 && v_junc.w > 0.001) {
				ja = normalize(v_junc.xyz);
				np = rn - ja * dot(rn, ja);
				float l = length(np);
				jk = smoothstep(0.0, 0.9, v_junc.w) * smoothstep(0.08, 0.3, l);
				np = l > 1e-3 ? np / l : rn;
			}
			if (length(v_taxis) > 0.5) {
				if (jk < 0.99) {
					vec3 A = normalize(v_taxis);
					A = normalize(A - rn * dot(A, rn));
					prop_plane(tuv, tx, ty, cross(A, rn), A, 1.0 - jk, la, lb, x, s, own);
				}
			} else {
				bark_tri(v_rest, gx, gy, rn, al, 1.0 - jk, la, lb, x, s, own);
			}
			if (jk > 0.01) {
				bark_tri(v_rest, gx, gy, np, ja, jk, la, lb, x, s, own);
			}
			prop_own_done(own);
			col = prop_tinted(s);
			rough = s.rough;
			ao = s.ao;
			mh = s.h;
			nd = s.nd;
			// верх ствола другого оттенка — только своя кора
			float topk = smoothstep(top_from - 0.4 * top_blend, top_from + 0.6 * top_blend, v_h) * (1.0 - clamp(s.cov.w + s.cov.y, 0.0, 1.0));
			col *= mix(vec3(1.0), tint_top, topk);
		}
		// общие формулы для состояний, которых у материала нет
		if (!prop_on || prop_st_slot[PROP_YOUNG] < 0) {
			col = mix(col, young_color * (0.9 + 0.2 * nz), young);
			rough = mix(rough, 0.55, young);
			nd *= 1.0 - 0.8 * young;
		}
		if (!prop_on || prop_st_slot[PROP_DEAD] < 0) {
			col = mix(col, mix(vec3(dot(col, vec3(0.2126, 0.7152, 0.0722))), col, 0.4) * dead_color * 1.3, died);
		}
		if (!prop_on || prop_st_slot[PROP_MOSS] < 0) {
			float mk = smoothstep(0.35, 0.65, mossy);
			col = mix(col, moss_color * (0.55 + 0.45 * prop_noise3(v_rest * 30.0)), mk);
			rough = mix(rough, 0.95, mk);
		}
		if (!prop_on || prop_st_slot[PROP_BURNT] < 0) {
			col = mix(col, vec3(0.022, 0.02, 0.018) * (0.5 + 2.0 * dot(col, vec3(0.2126, 0.7152, 0.0722))), char_k);
			rough = mix(rough, 0.6, char_k);
		}
		// земля на корнях и у комля
		col = mix(col, soil_color * (0.8 + 0.4 * nz), v_soil * (1.0 - smoothstep(0.35, 0.65, mossy)) * mix(0.9, 0.45, clamp(ng.y, 0.0, 1.0)));
		// в дупле — волокна, темнеет и при прямом солнце
		vec3 q = v_rest - al * dot(v_rest, al) * 0.93;
		float fib = prop_noise3(q * 60.0) * 0.6 + prop_noise3(q * 160.0) * 0.4;
		vec3 wood = wood_color * mix(1.3, 0.85, tree_age) * (0.75 + 0.45 * fib);
		col = mix(wood * 0.6, col, smoothstep(0.0, 0.6, cav)) * mix(0.08, 1.0, cav);
		nd *= cav;

		// нормаль и снег — из осей растения в мир
		mat3 to_world = mat3(normalize(MODEL_MATRIX[0].xyz), normalize(MODEL_MATRIX[1].xyz), normalize(MODEL_MATRIX[2].xyz));
		own.snd = to_world * own.snd;
		vec3 n = prop_normal(ng, to_world * nd);
		terra_states(x, own, v_world, px, ng, normalize(CAMERA_POSITION_WORLD - v_world), mh, poro, col, rough, ao, spec, n);
		ALBEDO = col;
		ROUGHNESS = mix(1.0, rough, cav);
		SPECULAR = spec * cav;
		AO = ao * mix(0.5, 1.0, v_ao);
		AO_LIGHT_AFFECT = 0.4;
		if (herb) {
			n = normalize(n + vec3(0.0, 0.9, 0.0));        // как у листьев: стебель светится вместе с лугом
		}
		NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	}
}
